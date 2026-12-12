import Combine
import Foundation

// MARK: - Favorites

/// A title the user favorited. Stored with enough metadata to render it without
/// waiting for the provider catalog to load.
struct FavoriteItem: Codable, Identifiable, Hashable {
    let id: String          // "movie:1234"
    let kind: CatalogItem.Kind
    let itemID: String
    let title: String
    let subtitle: String?
    let image: String?
    let categoryID: String?
    let ext: String
    var added: Date

    var catalogItem: CatalogItem {
        CatalogItem(
            id: itemID,
            kind: kind,
            title: title,
            subtitle: subtitle,
            image: image.flatMap(URL.init(string:)),
            categoryID: categoryID,
            ext: ext
        )
    }
}

// MARK: - Continue watching

struct ResumeEntry: Codable, Identifiable, Hashable {
    let id: String          // "series:44" or "movie:1234"
    let kind: CatalogItem.Kind
    let itemID: String      // playable id (episode id for series)
    let title: String
    let subtitle: String?
    let image: String?
    let ext: String
    let seriesID: String?
    let season: Int?
    let episodeNum: Int?
    var position: Double
    var duration: Double
    var updated: Date
    /// TMDb collection this movie was playing as part of. Older rows decode
    /// these as nil and are recovered from the TMDb cache when resumed.
    var collectionID: String?
    var collectionTitle: String?

    var progress: Double {
        guard duration > 1 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    var isFinished: Bool {
        duration > 1 && position / duration >= 0.95
    }

    /// The shelf badge is "Up Next · ...", but once that successor is playing
    /// the player should show its ordinary label. Applies to both episodes and
    /// the next movie in a collection.
    var playerSubtitle: String? {
        guard let subtitle else { return nil }
        let prefix = "Up Next · "
        return subtitle.hasPrefix(prefix) ? String(subtitle.dropFirst(prefix.count)) : subtitle
    }

    static func key(kind: CatalogItem.Kind, itemID: String) -> String {
        "\(kind.rawValue):\(itemID)"
    }

    init(
        kind: CatalogItem.Kind,
        itemID: String,
        title: String,
        subtitle: String?,
        image: String?,
        ext: String,
        seriesID: String?,
        season: Int?,
        episodeNum: Int?,
        position: Double,
        duration: Double,
        updated: Date = Date(),
        collectionID: String? = nil,
        collectionTitle: String? = nil
    ) {
        self.id = Self.key(kind: kind, itemID: itemID)
        self.kind = kind
        self.itemID = itemID
        self.title = title
        self.subtitle = subtitle
        self.image = image
        self.ext = ext
        self.seriesID = seriesID
        self.season = season
        self.episodeNum = episodeNum
        self.position = position
        self.duration = duration
        self.updated = updated
        self.collectionID = collectionID
        self.collectionTitle = collectionTitle
    }

    var catalogItem: CatalogItem {
        CatalogItem(
            id: itemID,
            kind: kind,
            title: title,
            subtitle: subtitle,
            image: image.flatMap(URL.init(string:)),
            categoryID: nil,
            ext: ext,
            progress: progress,
            startAt: position
        )
    }
}

// MARK: - Finished titles

/// A title the user finished watching. Kept separately from `ResumeEntry` so
/// Continue Watching stays short while "For You" can still learn the genres
/// the user actually completes.
struct WatchedItem: Codable, Identifiable, Hashable {
    let id: String          // "series:<series id>" or "movie:<stream id>"
    let kind: CatalogItem.Kind
    /// Series id for episodes, stream id for movies — matches the catalog row.
    let itemID: String
    let title: String
    let subtitle: String?
    let image: String?
    let ext: String
    var finishedAt: Date

    var catalogItem: CatalogItem {
        CatalogItem(
            id: itemID,
            kind: kind,
            title: subtitle ?? title,
            subtitle: subtitle,
            image: image.flatMap(URL.init(string:)),
            categoryID: nil,
            ext: ext
        )
    }
}

// MARK: - Store

/// Favorites, playback progress and finished titles, persisted locally.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var favorites: [FavoriteItem] = []
    /// Not `@Published`: playback records progress every 10 seconds, and a
    /// position-only refresh changes nothing the UI displays about the shelf.
    /// Publishing it would also make `AppState` discard both catalog caches and
    /// re-render the whole grid. Membership changes send `objectWillChange`
    /// explicitly instead.
    private(set) var resume: [ResumeEntry] = []
    @Published private(set) var completed: [WatchedItem] = []

    /// O(1) membership test. Cards ask about favorites several times per
    /// render; a linear scan over the array made large grids expensive.
    private var favoriteIDs: Set<String> = []
    /// Cheap cache key for derived live-channel lists. Joining every favorite
    /// id on each `liveChannels()` call made a cache hit almost as costly as a
    /// full filter.
    private(set) var favoritesRevision = 0
    /// Section slices are read by the sidebar, shelves and catalog query alike.
    /// Rebuild only when the underlying arrays actually change.
    private var favoritesBySection: [AppState.Section: [FavoriteItem]] = [:]
    private var resumeBySection: [AppState.Section: [ResumeEntry]] = [:]

    private struct Snapshot: Codable {
        var favorites: [FavoriteItem]
        var resume: [ResumeEntry]
        var completed: [WatchedItem]

        enum CodingKeys: String, CodingKey {
            case favorites, resume, completed
        }

        init(favorites: [FavoriteItem], resume: [ResumeEntry], completed: [WatchedItem]) {
            self.favorites = favorites
            self.resume = resume
            self.completed = completed
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            favorites = try values.decode([FavoriteItem].self, forKey: .favorites)
            resume = try values.decode([ResumeEntry].self, forKey: .resume)
            // Older libraries have no finished-title history.
            completed = try values.decodeIfPresent([WatchedItem].self, forKey: .completed) ?? []
        }
    }

    private let fileURL: URL
    private var saveSoon: DispatchWorkItem?

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = support.appendingPathComponent("XtreamPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("library.json")
        load()
    }

    // MARK: Favorites

    func isFavorite(kind: CatalogItem.Kind, itemID: String) -> Bool {
        favoriteIDs.contains(Self.key(kind: kind, itemID: itemID))
    }

    func isFavorite(_ item: CatalogItem) -> Bool {
        isFavorite(kind: item.kind, itemID: item.id)
    }

    func toggleFavorite(_ item: CatalogItem) {
        if isFavorite(item) {
            favorites.removeAll { $0.kind == item.kind && $0.itemID == item.id }
            favoriteIDs.remove(Self.key(kind: item.kind, itemID: item.id))
        } else {
            favorites.insert(
                FavoriteItem(
                    id: Self.key(kind: item.kind, itemID: item.id),
                    kind: item.kind,
                    itemID: item.id,
                    title: item.title,
                    subtitle: item.subtitle,
                    image: item.image?.absoluteString,
                    categoryID: item.categoryID,
                    ext: item.ext,
                    added: Date()
                ),
                at: 0
            )
            favoriteIDs.insert(Self.key(kind: item.kind, itemID: item.id))
        }
        favoritesBySection.removeAll()
        favoritesRevision += 1
        scheduleSave()
    }

    func favorites(for section: AppState.Section) -> [FavoriteItem] {
        if let cached = favoritesBySection[section] { return cached }
        let result = favorites.filter { $0.kind == section.kind }
        favoritesBySection[section] = result
        return result
    }

    func favoriteCount(for section: AppState.Section) -> Int {
        favorites(for: section).count
    }

    /// Categories the user has favorited titles in — used for suggestions.
    func favoriteCategories(for section: AppState.Section) -> Set<String> {
        Set(favorites(for: section).compactMap { $0.categoryID }.filter { !$0.isEmpty })
    }

    // MARK: Resume

    func resumeEntry(kind: CatalogItem.Kind, itemID: String) -> ResumeEntry? {
        resume.first { $0.kind == kind && $0.itemID == itemID }
    }

    /// Resume state for a catalog row. Episodes are stored under their own
    /// stream id, so a series row has to match on `seriesID` instead.
    func resumeEntry(forCatalogItem item: CatalogItem) -> ResumeEntry? {
        switch item.kind {
        case .movie:
            return resume.first { $0.kind == .movie && $0.itemID == item.id && !$0.isFinished }
        case .series:
            return resume.first { $0.kind == .series && $0.seriesID == item.id && !$0.isFinished }
        case .live:
            return nil
        }
    }

    /// Backfill collection identity recovered from the TMDb cache, so the next
    /// resume of an older row starts in the collection without another lookup.
    func updateResumeCollection(
        kind: CatalogItem.Kind,
        itemID: String,
        collectionID: String,
        collectionTitle: String?
    ) {
        guard let index = resume.firstIndex(where: { $0.kind == kind && $0.itemID == itemID }) else {
            return
        }
        let existing = resume[index]
        guard existing.collectionID != collectionID || existing.collectionTitle != collectionTitle else {
            return
        }
        resume[index].collectionID = collectionID
        resume[index].collectionTitle = collectionTitle
        resumeBySection.removeAll()
        scheduleSave()
    }

    func resumeEntries(for section: AppState.Section) -> [ResumeEntry] {
        if let cached = resumeBySection[section] { return cached }
        let result = resume
            .filter { $0.kind == section.kind && !$0.isFinished }
            .sorted { $0.updated > $1.updated }
        resumeBySection[section] = result
        return result
    }

    func record(
        kind: CatalogItem.Kind,
        itemID: String,
        title: String,
        subtitle: String?,
        image: String?,
        ext: String,
        seriesID: String?,
        season: Int?,
        episodeNum: Int?,
        position: Double,
        duration: Double,
        collectionID: String? = nil,
        collectionTitle: String? = nil,
        /// When an episode or collection movie finishes, its resume slot is
        /// replaced by this entry so the shelf still knows what comes next.
        next: ResumeEntry? = nil
    ) {
        guard position.isFinite, position >= 0 else { return }
        let key = ResumeEntry.key(kind: kind, itemID: itemID)

        if duration > 1 && position / duration >= 0.98 {
            let before = Set(resume.map(\.id))
            resume.removeAll { $0.id == key }
            markCompleted(
                kind: kind,
                itemID: itemID,
                seriesID: seriesID,
                title: title,
                subtitle: subtitle,
                image: image,
                ext: ext
            )
            if let next {
                // Keep any partial progress the viewer already has in the
                // successor; only the "Up Next" label and recency change.
                let successor = resume.first { $0.id == next.id }.map { existing in
                    ResumeEntry(
                        kind: existing.kind,
                        itemID: existing.itemID,
                        title: existing.title,
                        subtitle: next.subtitle,
                        image: existing.image,
                        ext: existing.ext,
                        seriesID: existing.seriesID,
                        season: existing.season,
                        episodeNum: existing.episodeNum,
                        position: existing.position,
                        duration: existing.duration,
                        collectionID: next.collectionID ?? existing.collectionID,
                        collectionTitle: next.collectionTitle ?? existing.collectionTitle
                    )
                } ?? next
                resume.removeAll { $0.id == next.id }
                resume.insert(successor, at: 0)
            }
            trimResume()
            resumeBySection.removeAll()
            if Set(resume.map(\.id)) != before { objectWillChange.send() }
            scheduleSave()
            return
        }
        // Don't clutter the shelf with intros.
        guard position > 20 else { return }

        let entry = ResumeEntry(
            kind: kind,
            itemID: itemID,
            title: title,
            subtitle: subtitle,
            image: image,
            ext: ext,
            seriesID: seriesID,
            season: season,
            episodeNum: episodeNum,
            position: position,
            duration: duration,
            collectionID: collectionID,
            collectionTitle: collectionTitle
        )
        var updated = resume
        if let index = updated.firstIndex(where: { $0.id == key }) {
            // Position-only refresh: keep the latest value in memory and on
            // disk, but don't publish it. The shelf isn't on screen during
            // playback and re-reads this on return.
            updated[index] = entry
        } else {
            updated.insert(entry, at: 0)
        }

        // Keep the shelf short and tidy.
        Self.trim(&updated)

        if Set(updated.map(\.id)) != Set(resume.map(\.id)) { objectWillChange.send() }
        resume = updated
        resumeBySection.removeAll()
        scheduleSave()
    }

    /// Remember the series (not the episode) or movie the user just finished.
    private func markCompleted(
        kind: CatalogItem.Kind,
        itemID: String,
        seriesID: String?,
        title: String,
        subtitle: String?,
        image: String?,
        ext: String
    ) {
        let canonicalID = Self.tasteID(kind: kind, itemID: itemID, seriesID: seriesID)
        let key = ResumeEntry.key(kind: kind, itemID: canonicalID)
        completed.removeAll { $0.id == key }
        completed.insert(
            WatchedItem(
                id: key,
                kind: kind,
                itemID: canonicalID,
                title: title,
                subtitle: subtitle,
                image: image,
                ext: ext,
                finishedAt: Date()
            ),
            at: 0
        )
        if completed.count > 200 { completed.removeLast(completed.count - 200) }
        let cutoff = Date().addingTimeInterval(-365 * 24 * 60 * 60)
        completed.removeAll { $0.finishedAt < cutoff }
    }

    /// Finished titles for one section, newest first. Used as recommendation
    /// taste along with favorites.
    func watched(for section: AppState.Section) -> [WatchedItem] {
        completed.filter { $0.kind == section.kind }
    }

    func isWatched(kind: CatalogItem.Kind, itemID: String, seriesID: String? = nil) -> Bool {
        let canonicalID = Self.tasteID(kind: kind, itemID: itemID, seriesID: seriesID)
        let key = ResumeEntry.key(kind: kind, itemID: canonicalID)
        return completed.contains { $0.id == key }
    }

    func isWatched(_ item: CatalogItem) -> Bool {
        isWatched(kind: item.kind, itemID: item.id)
    }

    /// Manual "I've seen this" toggle from the details page. Watched titles
    /// are hidden from For You and the hero; unmarking brings them back.
    func toggleWatched(_ item: CatalogItem) {
        guard item.kind != .live else { return }
        let canonicalID = Self.tasteID(kind: item.kind, itemID: item.id, seriesID: nil)
        let key = ResumeEntry.key(kind: item.kind, itemID: canonicalID)
        if completed.contains(where: { $0.id == key }) {
            completed.removeAll { $0.id == key }
        } else {
            markCompleted(
                kind: item.kind,
                itemID: item.id,
                seriesID: nil,
                title: item.title,
                subtitle: item.subtitle,
                image: item.image?.absoluteString,
                ext: item.ext
            )
            let resumeKey = ResumeEntry.key(kind: item.kind, itemID: item.id)
            if resume.contains(where: { $0.id == resumeKey }) {
                objectWillChange.send()
                resume.removeAll { $0.id == resumeKey }
                resumeBySection.removeAll()
            }
        }
        scheduleSave()
    }

    func removeResume(id: String) {
        guard resume.contains(where: { $0.id == id }) else { return }
        objectWillChange.send()
        resume.removeAll { $0.id == id }
        resumeBySection.removeAll()
        scheduleSave()
    }

    func clearAllResume() {
        guard !resume.isEmpty else { return }
        objectWillChange.send()
        resume.removeAll()
        resumeBySection.removeAll()
        scheduleSave()
    }

    // MARK: Persistence

    private static func key(kind: CatalogItem.Kind, itemID: String) -> String {
        ResumeEntry.key(kind: kind, itemID: itemID)
    }

    private func trimResume() {
        Self.trim(&resume)
    }

    private static func trim(_ entries: inout [ResumeEntry]) {
        if entries.count > 40 { entries.removeLast(entries.count - 40) }
        let cutoff = Date().addingTimeInterval(-90 * 24 * 60 * 60)
        entries.removeAll { $0.updated < cutoff }
    }

    /// Episodes are keyed by their series so a watched episode teaches us
    /// about the series' genres, not the episode's.
    private static func tasteID(kind: CatalogItem.Kind, itemID: String, seriesID: String?) -> String {
        guard kind == .series, let seriesID, !seriesID.isEmpty else { return itemID }
        return seriesID
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(Snapshot.self, from: data) else { return }
        favorites = snapshot.favorites
        favoritesRevision += 1
        favoriteIDs = Set(favorites.map(\.id))
        resume = snapshot.resume
        completed = snapshot.completed
        favoritesBySection.removeAll()
        resumeBySection.removeAll()
    }

    private func scheduleSave() {
        saveSoon?.cancel()
        // Snapshot on the actor, then encode and write off it: pretty-printing
        // a library with hundreds of entries can hitch a scroll on the main
        // thread, and the 0.4 s debounce must not become a visible stall.
        let snapshot = Snapshot(favorites: favorites, resume: resume, completed: completed)
        let file = fileURL
        let work = DispatchWorkItem {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: file, options: .atomic)
        }
        saveSoon = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

// MARK: - Section bridge

extension AppState.Section {
    var kind: CatalogItem.Kind {
        switch self {
        case .live: return .live
        case .movies: return .movie
        case .series: return .series
        }
    }
}
