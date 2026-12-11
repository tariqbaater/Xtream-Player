import Combine
import Foundation

/// Owns all EPG state: feed list, time anchors, download/cache lifecycle and
/// channel matching. `AppState` composes it and forwards its changes, so views
/// keep reading `state.epg*` while the logic lives in one place.
@MainActor
final class EPGStore: ObservableObject {

    /// Parsed XMLTV guide merged from every configured feed. The Live pane
    /// reads this directly so switching preview channels never refetches.
    @Published private(set) var guide: EPGGuide?
    @Published private(set) var loading = false
    @Published private(set) var errorText: String?
    /// Set when at least one feed failed but the remaining feeds still built a
    /// guide, so the UI can warn without hiding the schedule.
    @Published private(set) var warningText: String?
    /// Per-feed time anchor, keyed by feed URL. Ripper feeds often stamp one
    /// fixed offset for every channel, so the printed offset cannot always be
    /// trusted; the choice is persisted and applied when the guide is built.
    @Published private(set) var timeModes: [String: EPGTimeMode] = [:]
    @Published private(set) var timeShifts: [String: Int] = [:]
    /// Feed URLs in priority order, persisted so the next launch keeps the same
    /// guide. Feeds are merged; the first one that matches a channel wins.
    @Published var sourceURLs: [String] {
        didSet {
            defaults.set(sourceURLs, forKey: Key.sourceURLs)
            loadToken = nil
            guide = nil
            errorText = nil
            warningText = nil
            loading = false
        }
    }
    private var loadToken: String?
    /// Resolving a provider channel into the guide normalises names four ways.
    /// Live rows ask for the same channels on every redraw, so memoise the
    /// answer until the guide or the channel list changes.
    private var matchCache: [String: EPGChannel?] = [:]
    private let defaults: UserDefaults

    /// Called after a guide is installed so the owner can adopt a preview
    /// channel. Kept as a closure so the store stays independent of AppState.
    var onGuideInstalled: (() -> Void)?
    /// Live catalog revision, used only as a match-cache key.
    var catalogRevision: () -> Int = { 0 }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let stored = defaults.stringArray(forKey: Key.sourceURLs) {
            sourceURLs = stored
        } else if let legacy = defaults.string(forKey: Key.legacySourceURL),
                  !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sourceURLs = [legacy]
        } else {
            sourceURLs = [AppState.defaultEPGSourceURL]
        }
        if let storedModes = defaults.dictionary(forKey: Key.timeModes) as? [String: String] {
            timeModes = storedModes.compactMapValues(EPGTimeMode.init(rawValue:))
        }
        if let storedShifts = defaults.dictionary(forKey: Key.timeShifts) as? [String: Int] {
            timeShifts = storedShifts
        }
    }

    private enum Key {
        static let legacySourceURL = "epgSourceURL"
        static let sourceURLs = "sourceURLs"
        static let timeModes = "timeModes"
        static let timeShifts = "timeShifts"
    }

    /// Trimmed, de-duplicated feeds in the order the user added them.
    private var normalizedSources: [String] {
        var seen = Set<String>()
        return sourceURLs.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return nil }
            return trimmed
        }
    }

    static func url(from value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }

    // MARK: EPG time alignment

    func timeMode(for url: String) -> EPGTimeMode {
        timeModes[url] ?? .feed
    }

    func shiftMinutes(for url: String) -> Int {
        timeShifts[url] ?? 0
    }

    /// Offset the feed itself printed, when it used only one.
    func declaredOffset(for url: String) -> Int? {
        guide?.declaredOffset(for: url)
    }

    /// Changing the anchor rebuilds the merged guide from the cached feeds, so
    /// no download is repeated and the correction lands immediately.
    func setTimeMode(_ mode: EPGTimeMode, for url: String) {
        guard timeMode(for: url) != mode else { return }
        timeModes[url] = mode == .feed ? nil : mode
        defaults.set(timeModes.mapValues(\.rawValue), forKey: Key.timeModes)
        rebuildEPGFromCache()
    }

    func setShift(minutes: Int, for url: String) {
        let clamped = min(12 * 60, max(-12 * 60, minutes))
        guard shiftMinutes(for: url) != clamped else { return }
        timeShifts[url] = clamped == 0 ? nil : clamped
        defaults.set(timeShifts, forKey: Key.timeShifts)
        rebuildEPGFromCache()
    }

    func adjustShift(by minutes: Int, for url: String) {
        setShift(minutes: shiftMinutes(for: url) + minutes, for: url)
    }

    /// Rebuild the guide after a time-anchor change without touching the
    /// network. A refresh already in flight owns the guide and wins.
    private func rebuildEPGFromCache() {
        guard !loading else { return }
        let sources = normalizedSources
        guard !sources.isEmpty else { return }
        Task {
            let cached = await cachedFeeds(sources, maxAge: .infinity)
            let feeds = cached.compactMap { $0 }
            guard !feeds.isEmpty, !loading else { return }
            await install(feeds)
        }
    }

    func addSource(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.url(from: trimmed) != nil,
              !sourceURLs.contains(trimmed) else { return }
        sourceURLs.append(trimmed)
    }

    func removeSource(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        sourceURLs.removeAll { $0 == trimmed }
        EPGCache.remove(source: trimmed)
    }

    /// Moves a feed to the front so its channels win when another feed carries
    /// the same channel id or name.
    func makeSourcePrimary(_ value: String) {
        guard let index = sourceURLs.firstIndex(of: value), index > 0 else { return }
        let url = sourceURLs.remove(at: index)
        sourceURLs.insert(url, at: 0)
    }

    /// Cache reads decode a whole guide, so they run in parallel off the main
    /// actor. Index order matches the source list, which is feed priority order.
    private func cachedFeeds(_ sources: [String],
                                maxAge: TimeInterval = EPGCache.maxAge) async -> [EPGFeed?] {
        await withTaskGroup(of: (Int, EPGFeed?).self) { group in
            for (index, source) in sources.enumerated() {
                group.addTask {
                    (index, await EPGCache.loadAsync(source: source, maxAge: maxAge))
                }
            }
            var result = [EPGFeed?](repeating: nil, count: sources.count)
            for await (index, feed) in group { result[index] = feed }
            return result
        }
    }

    /// Publish one guide and reset lookups that were resolved against the old
    /// one. All other state changes stay with the caller.
    private func install(_ feeds: [EPGFeed]) async {
        AppLog.epg.info("installing feeds=\(feeds.count, privacy: .public)")
        // Anchors are read on the main actor, then applied with the merge so
        // cached feeds never need to be downloaded again.
        let modes = timeModes
        let shifts = timeShifts
        // Merging feeds copies and reindexes the programme arrays. Keep that
        // off the main actor; only the published assignment needs isolation.
        let builtGuide = await Task.detached(priority: .utility) {
            let anchored = feeds.map { feed in
                feed.reanchored(
                    mode: modes[feed.sourceURL] ?? .feed,
                    shiftMinutes: shifts[feed.sourceURL] ?? 0
                )
            }
            return EPGGuide(feeds: anchored)
        }.value
        matchCache.removeAll()
        guide = builtGuide
        onGuideInstalled?()
    }

    /// Resolves a provider channel once per guide/list combination. The live
    /// sidebar redraws these rows on a timer; without this cache every row
    /// re-normalised its name on each tick.
    func channel(for item: CatalogItem) -> EPGChannel? {
        guard let guide = guide else { return nil }
        let key = "\(catalogRevision())|\(item.epgChannelID ?? "")|\(item.title)"
        if let cached = matchCache[key] { return cached }
        let match = guide.channel(epgID: item.epgChannelID, title: item.title)
        if matchCache.count > 4_000 { matchCache.removeAll() }
        matchCache[key] = match
        return match
    }

    /// Reads cached feeds when every one is still fresh, otherwise fetches only
    /// the stale sources. Called when the Live pane appears and when the feed
    /// list changes.
    func loadIfNeeded() async {
        let sources = normalizedSources
        guard !sources.isEmpty else {
            guide = nil
            warningText = nil
            errorText = "Add an XMLTV feed URL in Sources → EPG."
            return
        }
        let cached = await self.cachedFeeds(sources)
        if cached.allSatisfy({ $0 != nil }) {
            let feeds = cached.compactMap { $0 }
            if guide?.sourceURLs != sources || guide?.fetchedAt != feeds.map(\.fetchedAt).min() {
                await install(feeds)
            }
            errorText = nil
            warningText = nil
            return
        }
        await reload(bypassCache: false, cachedFeeds: cached)
    }

    /// Manual refresh: bypasses the disk cache. Feeds download concurrently;
    /// a failed feed falls back to its cached guide when one exists. The token
    /// prevents a slow response for an old feed list from overwriting newer
    /// state.
    func reload(bypassCache: Bool = true,
                   cachedFeeds: [EPGFeed?]? = nil) async {
        let sources = normalizedSources
        guard !sources.isEmpty else {
            guide = nil
            warningText = nil
            errorText = "Add an XMLTV feed URL in Sources → EPG."
            return
        }

        // A stale feed must not force a fresh download of every other feed.
        var cachedByIndex: [Int: EPGFeed] = [:]
        if !bypassCache {
            let cached: [EPGFeed?]
            if let provided = cachedFeeds { cached = provided }
            else { cached = await self.cachedFeeds(sources) }
            for (index, feed) in cached.enumerated() where feed != nil {
                cachedByIndex[index] = feed
            }
        }
        let staleIndices = sources.indices.filter { cachedByIndex[$0] == nil }
        if staleIndices.isEmpty {
            await install(sources.indices.compactMap { cachedByIndex[$0] })
            errorText = nil
            warningText = nil
            return
        }
        guard !loading else { return }

        let token = sources.joined(separator: "\n")
        loadToken = token
        loading = true
        errorText = nil
        warningText = nil
        defer {
            if loadToken == token { loading = false }
        }

        let results = await withTaskGroup(of: (Int, Result<EPGFeed, Error>).self) { group in
            for index in staleIndices {
                guard let url = Self.url(from: sources[index]) else { continue }
                group.addTask {
                    do {
                        return (index, .success(try await EPGService.load(from: url)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var collected: [Int: Result<EPGFeed, Error>] = [:]
            for await (index, result) in group { collected[index] = result }
            return collected
        }

        guard loadToken == token else { return }

        var feedsByIndex: [Int: EPGFeed] = cachedByIndex
        var failures: [String] = []
        for index in staleIndices {
            let source = sources[index]
            let host = URL(string: source)?.host ?? source
            guard let result = results[index] else {
                failures.append("\(host): not a valid http(s) URL")
                continue
            }
            switch result {
            case .success(let feed):
                feedsByIndex[index] = feed
                EPGCache.save(feed)
            case .failure(let error):
                if let cached = await EPGCache.loadAsync(source: source, maxAge: .infinity) {
                    feedsByIndex[index] = cached
                    failures.append("\(host): \(error.localizedDescription) — using the cached guide")
                } else {
                    failures.append("\(host): \(error.localizedDescription)")
                }
            }
        }

        let feeds = sources.indices.compactMap { feedsByIndex[$0] }
        if !failures.isEmpty {
            AppLog.epg.error("feed failures=\(failures.count, privacy: .public)")
        }
        guard !feeds.isEmpty else {
            errorText = failures.joined(separator: "\n")
            return
        }
        await install(feeds)
        warningText = failures.isEmpty ? nil : failures.joined(separator: "\n")
    }
}
