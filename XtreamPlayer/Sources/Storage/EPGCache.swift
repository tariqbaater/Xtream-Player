import Foundation

/// XMLTV feeds are large and change a few times a day, not every screen tap.
/// Keep the last parsed guide per source URL in the same support folder the
/// catalog snapshots use, so an offline launch still has a schedule.
enum EPGCache {
    static let folder = CatalogCache.folder
    /// Open-EPG ships several days of rows; a six-hour-old cache is still
    /// useful, and a manual refresh always bypasses it.
    static let maxAge: TimeInterval = 6 * 60 * 60

    private final class Box {
        let feed: EPGFeed
        init(_ feed: EPGFeed) { self.feed = feed }
    }

    /// Decoding a guide rebuilds every alias and per-channel programme index.
    /// NSCache is thread-safe and evicts under pressure, so repeated Live-pane
    /// visits don't pay that cost again while the app is running.
    private static let memory = NSCache<NSString, Box>()

    static func url(for source: String) -> URL {
        folder.appendingPathComponent("epg-\(M3USource.fingerprint(source)).json")
    }

    /// Async entry point for the main actor. Never decode a guide on the UI
    /// thread: a large feed can take seconds just to rebuild its indexes.
    static func loadAsync(source: String, maxAge: TimeInterval = EPGCache.maxAge,
                          now: Date = Date()) async -> EPGFeed? {
        await Task.detached(priority: .utility) {
            load(source: source, maxAge: maxAge, now: now)
        }.value
    }

    static func load(source: String, maxAge: TimeInterval = EPGCache.maxAge,
                     now: Date = Date()) -> EPGFeed? {
        let key = source as NSString
        if let box = memory.object(forKey: key), maxAge > 0,
           now.timeIntervalSince(box.feed.fetchedAt) < maxAge {
            return box.feed
        }
        guard let data = try? Data(contentsOf: url(for: source)),
              let guide = try? JSONDecoder().decode(EPGFeed.self, from: data),
              guide.sourceURL == source else { return nil }
        memory.setObject(Box(guide), forKey: key)
        guard maxAge <= 0 || now.timeIntervalSince(guide.fetchedAt) < maxAge else { return nil }
        return guide
    }

    static func save(_ guide: EPGFeed) {
        memory.setObject(Box(guide), forKey: guide.sourceURL as NSString)
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(guide) else { return }
            try? data.write(to: url(for: guide.sourceURL), options: .atomic)
        }
    }

    /// Removing a feed must remove its parsed copy too. A large guide can be
    /// hundreds of MB, so leaving it behind wastes disk after the URL is gone.
    static func remove(source: String) {
        memory.removeObject(forKey: source as NSString)
        let file = url(for: source)
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func clear() {
        memory.removeAllObjects()
        Task.detached(priority: .utility) {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil
            ) else { return }
            for file in files where file.lastPathComponent.hasPrefix("epg-")
                    && file.pathExtension == "json" {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
