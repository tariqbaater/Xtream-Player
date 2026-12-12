import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Decoded images held in memory. It lives outside the loader actor's
/// isolation so a view can paint an already-cached image in its first frame
/// without an await. NSCache and the lock keep that safe while the loader
/// writes from the actor.
private final class ArtworkMemoryCache: @unchecked Sendable {
    private let cache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var keys: Set<String> = []

    init() {
        cache.countLimit = 2000
        cache.totalCostLimit = 320 << 20
    }

    func image(named key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: NSImage, named key: String, cost: Int) {
        cache.setObject(image, forKey: key as NSString, cost: cost)
        lock.lock()
        defer { lock.unlock() }
        if keys.count > 8_000 { keys.removeAll() }
        keys.insert(key)
    }

    func removeKeys(withPrefix prefix: String) {
        lock.lock()
        let matches = keys.filter { $0.hasPrefix(prefix) }
        keys.subtract(matches)
        lock.unlock()
        for key in matches { cache.removeObject(forKey: key as NSString) }
    }

    func removeAll() {
        lock.lock()
        keys.removeAll()
        lock.unlock()
        cache.removeAllObjects()
    }
}

/// Provider artwork loader.
///
/// Panels serve logos, posters and covers from cheap boxes and occasionally
/// with broken URLs (https on a plain-HTTP port, spaces in filenames, duplicate
/// requests for the same image). This loads each image once per account, keeps
/// a decoded-memory cache for scrolling and an app-owned disk cache for
/// launches and offline browsing, and retries an https URL over http when the
/// host doesn't speak TLS. Provider cache headers are not trusted: many panels
/// send none, which made artwork disappear offline.
actor ArtworkLoader {
    static let shared = ArtworkLoader()

    /// Failed URLs are remembered briefly so a grid of broken covers doesn't
    /// reissue a 20–40s request every time its cell scrolls back into view.
    private static let negativeCacheTTL: TimeInterval = 5 * 60
    /// Original response bodies are stored on disk (already compressed by the
    /// provider), so the cap is generous but bounded. Oldest files are trimmed.
    private static let diskCapacity: Int64 = 768 << 20
    /// Cards draw at 40–300 points; 1000 px covers even a 3x display without
    /// keeping multi-megabyte bitmaps in memory.
    private static let maxPixelSize = 1000

    private static let memoryCache = ArtworkMemoryCache()

    private static let diskFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = base.appendingPathComponent("XtreamPlayer/Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private let session: URLSession
    private var inFlight: [ArtworkKey: Task<Downloaded?, Never>] = [:]
    private var failedAt: [ArtworkKey: Date] = [:]
    private var writesSinceTrim = 0

    private init() {
        let config = URLSessionConfiguration.default
        // The app-owned disk cache is authoritative; a second URLCache stored
        // the same bytes under provider-controlled headers and often refused to
        // keep them at all.
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.httpMaximumConnectionsPerHost = 6
        config.httpAdditionalHeaders = [
            "User-Agent": "XtreamPlayer/1.0 (macOS)",
            "Accept": "image/avif,image/webp,image/*,*/*;q=0.8"
        ]
        session = URLSession(configuration: config)

        Task.detached(priority: .utility) { Self.trimDiskCache() }
    }

    private struct ArtworkKey: Hashable {
        let scope: String
        let url: URL
    }

    private struct Downloaded {
        let data: Data
        let image: NSImage
    }

    /// Memory and disk lookup in one call, so a recycled cell can show the
    /// cached image before deciding whether a network request is needed.
    func cachedImage(for url: URL, scope: String) async -> NSImage? {
        let key = ArtworkKey(scope: scope, url: url)
        if let cached = Self.memoryCache.image(named: Self.memoryKey(key)) { return cached }
        guard let disk = await Task.detached(priority: .utility,
                                             operation: { Self.loadDiskImage(key) }).value else {
            return nil
        }
        // A recycled cell calls `cachedImage` then `image`. Remembering the
        // decode here prevents the same file being read and decoded twice.
        remember(disk, for: key)
        return disk
    }

    func image(for url: URL, scope: String) async -> NSImage? {
        await load(ArtworkKey(scope: scope, url: url), rememberFailure: true)
    }

    /// Shared by `image` and `prefetch`. `rememberFailure` is false for
    /// prefetching: a download that fails ahead of time must not stop the
    /// view that later shows the image from retrying.
    private func load(_ key: ArtworkKey, rememberFailure: Bool) async -> NSImage? {
        if let cached = Self.memoryCache.image(named: Self.memoryKey(key)) { return cached }

        // Check in-flight work before disk so a grid of uncached cells doesn't
        // queue hundreds of redundant file reads before dedupe kicks in.
        if let pending = inFlight[key] {
            return await sharedImage(pending, for: key)
        }

        if let disk = await Task.detached(priority: .utility,
                                          operation: { Self.loadDiskImage(key) }).value {
            remember(disk, for: key)
            return disk
        }

        if let failure = failedAt[key], Date().timeIntervalSince(failure) < Self.negativeCacheTTL {
            return nil
        }

        // The disk read above suspends. A prefetch and the slide that shows
        // the same image can both reach it before either registers a
        // download, so look again before starting a second one.
        if let pending = inFlight[key] {
            return await sharedImage(pending, for: key)
        }

        let task = Task<Downloaded?, Never> { [session] in
            await Self.fetch(key.url, session: session)
        }
        inFlight[key] = task

        let downloaded = await task.value
        inFlight[key] = nil

        guard let downloaded else {
            if rememberFailure {
                failedAt[key] = Date()
                // Bound the map across long sessions with several large catalogs.
                if failedAt.count > 4_000 {
                    let cutoff = Date().addingTimeInterval(-Self.negativeCacheTTL)
                    failedAt = failedAt.filter { $0.value > cutoff }
                }
            }
            return nil
        }

        remember(downloaded.image, for: key)
        failedAt[key] = nil

        writesSinceTrim += 1
        let shouldTrim = writesSinceTrim >= 256
        if shouldTrim { writesSinceTrim = 0 }
        let data = downloaded.data
        Task.detached(priority: .utility) {
            Self.storeOnDisk(data, for: key)
            if shouldTrim { Self.trimDiskCache() }
        }
        return downloaded.image
    }

    /// Waits for a download another caller started and returns its image.
    private func sharedImage(_ pending: Task<Downloaded?, Never>, for key: ArtworkKey) async -> NSImage? {
        if let image = await pending.value?.image {
            remember(image, for: key)
            return image
        }
        return nil
    }

    /// Source switches must not let an old provider's downloads finish against
    /// the new account, but the cached files themselves stay on disk.
    func cancelPending() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        failedAt.removeAll()
    }

    /// Used only when a saved source is explicitly deleted. Signing out keeps
    /// account-scoped artwork so signing back in is instant.
    func clear(scope: String? = nil) {
        cancelPending()
        if let scope {
            Self.memoryCache.removeKeys(withPrefix: Self.scopePrefix(scope))
            Task.detached(priority: .utility) { Self.removeDiskCache(scope: scope) }
        } else {
            Self.memoryCache.removeAll()
            Task.detached(priority: .utility) { Self.removeDiskCache(scope: nil) }
        }
    }

    private func remember(_ image: NSImage, for key: ArtworkKey) {
        Self.memoryCache.store(image, named: Self.memoryKey(key), cost: Self.cost(of: image))
    }

    /// Synchronous memory lookup for views that must not flash a placeholder
    /// on their first frame, such as the hero logo when the carousel moves to
    /// an already-loaded slide.
    nonisolated static func cachedImage(inMemory url: URL, scope: String) -> NSImage? {
        memoryCache.image(named: memoryKey(ArtworkKey(scope: scope, url: url)))
    }

    /// Warms memory and disk for artwork that is about to be shown, in the
    /// given order and a few at a time, so the hero's later slides paint in
    /// their first frame. Work already in flight is shared with `image`. A
    /// failed prefetch is not remembered: the view that shows the image
    /// should still be allowed to retry.
    func prefetch(urls: [URL], scope: String) async {
        var seen: Set<ArtworkKey> = []
        let keys = urls.map { ArtworkKey(scope: scope, url: $0) }.filter { seen.insert($0).inserted }
        guard !keys.isEmpty else { return }

        await withTaskGroup(of: Void.self) { group in
            var iterator = keys.makeIterator()
            var inFlight = 0
            while inFlight < 3, let key = iterator.next() {
                group.addTask { await self.load(key, rememberFailure: false) }
                inFlight += 1
            }
            while inFlight > 0, await group.next() != nil {
                inFlight -= 1
                if let key = iterator.next() {
                    group.addTask { await self.load(key, rememberFailure: false) }
                    inFlight += 1
                }
            }
        }
    }

    private static func fetch(_ url: URL, session: URLSession) async -> Downloaded? {
        if let downloaded = await download(url, session: session) { return downloaded }

        // Some panels hand out https URLs on a port that only serves plain
        // HTTP. Only downgrade in that specific case; a genuine https endpoint
        // on 443 must never be fetched in the clear.
        if url.scheme?.lowercased() == "https", let port = url.port, port != 443 {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.scheme = "http"
            if let fallback = comps?.url, let downloaded = await download(fallback, session: session) {
                return downloaded
            }
        }
        return nil
    }

    private static func download(_ url: URL, session: URLSession) async -> Downloaded? {
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard data.count > 128, let image = decode(data) else { return nil }
            return Downloaded(data: data, image: image)
        } catch {
            return nil
        }
    }

    /// Providers often serve multi-megabyte posters that are drawn at 40–300
    /// points. Draw a bounded CGImage once so a full grid doesn't keep dozens
    /// of full-size bitmaps alive or re-scale them on every scroll.
    private static func decode(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return NSImage(data: data)
        }
        // Downsampling would flatten an animated GIF to its first frame.
        if let type = CGImageSourceGetType(source), type == UTType.gif.identifier as CFString {
            return NSImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(data: data)
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private static func cost(of image: NSImage) -> Int {
        let rep = image.representations.first
        let width = rep?.pixelsWide ?? Int(image.size.width)
        let height = rep?.pixelsHigh ?? Int(image.size.height)
        return max(width * height * 4, 1)
    }

    // MARK: Disk cache

    private static func memoryKey(_ key: ArtworkKey) -> String {
        fileID(key)
    }

    private static func scopePrefix(_ scope: String) -> String {
        "\(M3USource.fingerprint(scope))|"
    }

    private static func fileID(_ key: ArtworkKey) -> String {
        "\(scopePrefix(key.scope))\(M3USource.fingerprint(key.url.absoluteString))"
    }

    private static func diskURL(_ key: ArtworkKey) -> URL {
        diskFolder.appendingPathComponent("\(fileID(key)).img")
    }

    private static func loadDiskImage(_ key: ArtworkKey) -> NSImage? {
        let file = diskURL(key)
        guard let data = try? Data(contentsOf: file) else { return nil }
        // Modification time is the LRU stamp, but rewriting it on every cell
        // reuse costs a metadata syscall per scrolled row. Refresh at most once
        // an hour; that is precise enough for cache trimming.
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        if let stamp = attributes?[.modificationDate] as? Date,
           Date().timeIntervalSince(stamp) > 3600 {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        }
        return decode(data)
    }

    private static func storeOnDisk(_ data: Data, for key: ArtworkKey) {
        let file = diskURL(key)
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    private static func trimDiskCache() {
        let files = FileManager.default
        guard let urls = try? files.contentsOfDirectory(
            at: diskFolder,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }

        var entries: [(url: URL, date: Date, size: Int64)] = []
        var total: Int64 = 0
        for url in urls where url.pathExtension == "img" {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let size = Int64(values?.fileSize ?? 0)
            guard size > 0 else { continue }
            let date = values?.contentModificationDate ?? .distantPast
            entries.append((url, date, size))
            total += size
        }
        guard total > diskCapacity else { return }

        let target = diskCapacity * 4 / 5
        for entry in entries.sorted(by: { $0.date < $1.date }) where total > target {
            guard files.fileExists(atPath: entry.url.path) else { continue }
            try? files.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    private static func removeDiskCache(scope: String?) {
        let files = FileManager.default
        guard let urls = try? files.contentsOfDirectory(at: diskFolder, includingPropertiesForKeys: nil) else {
            return
        }
        let prefix = scope.map { scopePrefix($0) }
        for url in urls where url.pathExtension == "img" {
            if let prefix, !url.lastPathComponent.hasPrefix(prefix) { continue }
            try? files.removeItem(at: url)
        }
    }
}

// MARK: - View

/// Cached remote image with a calm placeholder. Unlike `AsyncImage` this keeps
/// the decoded bitmap around, so scrolling a large catalog doesn't re-download.
///
/// `cacheScope` defaults to the app's current artwork scope, but callers in
/// fast-scrolling grids pass it explicitly so each cell does not observe the
/// entire `AppState` (56 @Published properties) just to read one string.
struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var alignment: Alignment = .center
    var showsProgress = true
    var cacheScope: String? = nil

    /// Reports the outcome of a load for the current URL: the decoded image,
    /// or nil when it failed. Called on the main actor from `load`, once per
    /// completed attempt, after the view's own state is updated.
    var onImage: ((NSImage?) -> Void)? = nil

    @EnvironmentObject private var state: AppState

    @State private var image: NSImage?
    @State private var failed = false
    @State private var loadTask: Task<Void, Never>?

    private var resolvedScope: String { cacheScope ?? state.artworkCacheScope }
    private var taskID: String { "\(resolvedScope)|\(url?.absoluteString ?? "")" }

    var body: some View {
        ZStack {
            if let shown = image ?? url.flatMap({ ArtworkLoader.cachedImage(inMemory: $0, scope: resolvedScope) }) {
                Image(nsImage: shown)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            } else {
                placeholder
            }
        }
        .clipped()
        // `.task` fires as soon as the lazy cell is created — with a LazyVGrid
        // that can be many screens ahead. `.onAppear` only runs once the cell is
        // actually on screen, so fast scrolling loads what the user sees.
        .onAppear { startLoad() }
        .onChange(of: taskID) { _, _ in startLoad() }
        .onDisappear { loadTask?.cancel(); loadTask = nil }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.surfaceRaised, Theme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if failed {
                Image(systemName: "photo")
                    .font(.system(size: Theme.TextSize.display, weight: .light))
                    .foregroundStyle(Theme.textTertiary)
            } else if showsProgress {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.textTertiary)
            }
        }
    }

    private func startLoad() {
        loadTask?.cancel()
        guard let url else {
            image = nil
            failed = true
            return
        }
        let scope = resolvedScope
        loadTask = Task { await load(url: url, scope: scope) }
    }

    private func load(url: URL, scope: String) async {
        // Check memory and the app-owned disk cache before clearing the cell.
        // A recycled card then keeps showing its artwork instead of flashing a
        // placeholder while an already-downloaded image is read back.
        if let cached = await ArtworkLoader.shared.cachedImage(for: url, scope: scope) {
            guard !Task.isCancelled else { return }
            self.image = cached
            self.failed = false
            onImage?(cached)
            return
        }

        image = nil
        failed = false

        let loaded = await ArtworkLoader.shared.image(for: url, scope: scope)
        guard !Task.isCancelled else { return }
        self.image = loaded
        self.failed = loaded == nil
        onImage?(loaded)
    }
}
