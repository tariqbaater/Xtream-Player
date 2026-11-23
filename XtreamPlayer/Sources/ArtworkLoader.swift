import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Provider artwork loader.
///
/// Panels serve logos, posters and covers from cheap boxes and occasionally
/// with broken URLs (https on a plain-HTTP port, spaces in filenames, duplicate
/// requests for the same image). This loads each image at most once, keeps a
/// memory cache for scrolling and a disk cache across launches, and retries an
/// https URL over http when the host doesn't speak TLS.
actor ArtworkLoader {
    static let shared = ArtworkLoader()

    /// Failed URLs are remembered briefly so a grid of broken covers doesn't
    /// reissue a 20–40s request every time its cell scrolls back into view.
    private static let negativeCacheTTL: TimeInterval = 5 * 60

    private let session: URLSession
    private let memory = NSCache<NSURL, NSImage>()
    private var inFlight: [URL: Task<NSImage?, Never>] = [:]
    private var failedAt: [URL: Date] = [:]

    private init() {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(
            memoryCapacity: 32 << 20,
            diskCapacity: 512 << 20,
            diskPath: "XtreamArtwork"
        )
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.httpMaximumConnectionsPerHost = 6
        config.httpAdditionalHeaders = [
            "User-Agent": "XtreamPlayer/1.0 (macOS)",
            "Accept": "image/avif,image/webp,image/*,*/*;q=0.8"
        ]
        session = URLSession(configuration: config)

        memory.countLimit = 1200
        memory.totalCostLimit = 192 << 20
    }

    func cachedImage(for url: URL) -> NSImage? {
        memory.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> NSImage? {
        if let cached = memory.object(forKey: url as NSURL) { return cached }

        if let failure = failedAt[url], Date().timeIntervalSince(failure) < Self.negativeCacheTTL {
            return nil
        }

        if let pending = inFlight[url] { return await pending.value }

        let task = Task<NSImage?, Never> { [session] in
            await Self.fetch(url, session: session)
        }
        inFlight[url] = task

        let image = await task.value
        inFlight[url] = nil

        if let image {
            memory.setObject(image, forKey: url as NSURL, cost: Self.cost(of: image))
            failedAt[url] = nil
        } else {
            failedAt[url] = Date()
            // Bound the map across long sessions with several large catalogs.
            if failedAt.count > 4_000 {
                let cutoff = Date().addingTimeInterval(-Self.negativeCacheTTL)
                failedAt = failedAt.filter { $0.value > cutoff }
            }
        }
        return image
    }

    /// Drop everything (used when the user signs out or switches provider).
    func clear() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        failedAt.removeAll()
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    private static func fetch(_ url: URL, session: URLSession) async -> NSImage? {
        if let image = await download(url, session: session) { return image }

        // Some panels hand out https URLs on a port that only serves plain
        // HTTP. Only downgrade in that specific case; a genuine https endpoint
        // on 443 must never be fetched in the clear.
        if url.scheme?.lowercased() == "https", let port = url.port, port != 443 {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.scheme = "http"
            if let fallback = comps?.url, let image = await download(fallback, session: session) {
                return image
            }
        }
        return nil
    }

    private static func download(_ url: URL, session: URLSession) async -> NSImage? {
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard data.count > 128 else { return nil }
            return decode(data)
        } catch {
            return nil
        }
    }

    /// Providers often serve multi-megabyte posters that are drawn at 40–300
    /// points. Draw a bounded CGImage once so a full grid doesn't keep dozens
    /// of full-size bitmaps alive or re-scale them on every scroll.
    private static func decode(_ data: Data, maxPixelSize: Int = 1400) -> NSImage? {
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
}

// MARK: - View

/// Cached remote image with a calm placeholder. Unlike `AsyncImage` this keeps
/// the decoded bitmap around, so scrolling a large catalog doesn't re-download.
struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var showsProgress = true

    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder
            }
        }
        .clipped()
        .task(id: url) { await load() }
        .animation(.easeOut(duration: 0.2), value: image != nil)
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

    private func load() async {
        guard let url else {
            image = nil
            failed = true
            return
        }

        if let cached = await ArtworkLoader.shared.cachedImage(for: url) {
            self.image = cached
            self.failed = false
            return
        }

        self.image = nil
        self.failed = false

        let loaded = await ArtworkLoader.shared.image(for: url)
        guard !Task.isCancelled else { return }
        self.image = loaded
        self.failed = loaded == nil
    }
}
