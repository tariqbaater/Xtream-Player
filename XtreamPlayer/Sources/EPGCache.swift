import Foundation

/// XMLTV feeds are large and change a few times a day, not every screen tap.
/// Keep the last parsed guide per source URL in the same support folder the
/// catalog snapshots use, so an offline launch still has a schedule.
enum EPGCache {
    static let folder = CatalogCache.folder
    /// Open-EPG ships several days of rows; a six-hour-old cache is still
    /// useful, and a manual refresh always bypasses it.
    static let maxAge: TimeInterval = 6 * 60 * 60

    static func url(for source: String) -> URL {
        folder.appendingPathComponent("epg-\(M3USource.fingerprint(source)).json")
    }

    static func load(source: String, maxAge: TimeInterval = EPGCache.maxAge,
                     now: Date = Date()) -> EPGFeed? {
        guard let data = try? Data(contentsOf: url(for: source)),
              let guide = try? JSONDecoder().decode(EPGFeed.self, from: data),
              guide.sourceURL == source,
              now.timeIntervalSince(guide.fetchedAt) < maxAge else { return nil }
        return guide
    }

    static func save(_ guide: EPGFeed) {
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(guide) else { return }
            try? data.write(to: url(for: guide.sourceURL), options: .atomic)
        }
    }

    /// Removing a feed must remove its parsed copy too. A large guide can be
    /// hundreds of MB, so leaving it behind wastes disk after the URL is gone.
    static func remove(source: String) {
        try? FileManager.default.removeItem(at: url(for: source))
    }

    static func clear() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil
        ) else { return }
        for file in files where file.lastPathComponent.hasPrefix("epg-")
                && file.pathExtension == "json" {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
