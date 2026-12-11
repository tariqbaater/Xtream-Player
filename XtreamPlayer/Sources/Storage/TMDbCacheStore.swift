import Foundation

enum TMDbCacheStore {
    private static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = support.appendingPathComponent("XtreamPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("tmdb-collections.json")
    }

    static func load() -> TMDbCache {
        guard let data = try? Data(contentsOf: fileURL),
              let cache = try? JSONDecoder().decode(TMDbCache.self, from: data) else {
            return TMDbCache()
        }
        return cache
    }

    @discardableResult
    static func save(_ cache: TMDbCache) -> Bool {
        guard let data = try? JSONEncoder().encode(cache) else { return false }
        let destination = fileURL
        let temporary = destination.appendingPathExtension("tmp")
        guard (try? data.write(to: temporary, options: .atomic)) != nil else { return false }
        if FileManager.default.fileExists(atPath: destination.path) {
            return (try? FileManager.default.replaceItemAt(destination, withItemAt: temporary)) != nil
        }
        return (try? FileManager.default.moveItem(at: temporary, to: destination)) != nil
    }

    @discardableResult
    static func remove(account: String) -> Bool {
        var cache = load()
        cache.movies = cache.movies.filter { $0.value.account != account }
        cache.series = cache.series.filter { $0.value.account != account }
        return save(cache)
    }
}

/// A TMDb collection that has at least two movies in the current provider
/// catalog. Artwork paths are resolved when the collection is rebuilt so the
/// cache stays independent of image size preferences.
