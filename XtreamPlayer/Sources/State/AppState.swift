import Foundation
import Combine

// MARK: - Display model

/// A single row in the grid, normalised across Live / Movies / Series.
struct CatalogItem: Identifiable, Hashable, Codable, Sendable {
    enum Kind: String, Codable, Hashable { case live, movie, series }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String?
    let image: URL?
    let categoryID: String?
    let ext: String
    /// 0…1 for continue-watching rows.
    var progress: Double? = nil
    /// Where playback should resume, in seconds.
    var startAt: Double? = nil
    /// Provider rating on the usual 0…10 scale, when the panel ships one.
    var rating: Double? = nil
    /// Release year: parsed from `releaseDate` for series, from the title (and
    /// later `get_vod_info`) for movies.
    var year: Int? = nil
    /// Provider "added"/"last modified" stamp, for recently-added ordering.
    var addedAt: TimeInterval? = nil
    /// YouTube trailer id, when the listing endpoint shipped one (series do).
    var trailerID: String? = nil
    /// Final stream URL for sources that ship one in the listing (M3U). When
    /// set, playback uses it directly instead of rebuilding an Xtream URL.
    var streamURL: URL? = nil
    /// Xtream's own EPG channel id, when the listing supplies one. Used to
    /// match live channels against the XMLTV guide.
    var epgChannelID: String? = nil
    /// TMDb id some panels ship in their movie listing. Used by the optional
    /// Collections view so exact matches need no title search.
    var tmdbID: String? = nil
    /// IMDb id when the panel ships one (`tt…` or bare digits).
    var imdbID: String? = nil
    /// Hero fields present in a series listing. Movies get the same values
    /// from a small `get_vod_info` pass, cached by AppState.
    var heroPlot: String? = nil
    var heroGenres: String? = nil
    var heroBackdrop: URL? = nil
}

/// Persisted answer from the small hero detail pass. `checkedAt` is stored
/// even when a panel returns nothing, so an empty result is not retried on
/// every launch.
struct HeroMetadata: Codable, Hashable, Sendable {
    var plot: String? = nil
    var genres: String? = nil
    var backdrop: URL? = nil
    var runtime: String? = nil
    var year: Int? = nil
    var rating: Double? = nil
    var checkedAt: Date = Date()
}

// MARK: - Sorting

/// Order applied to a VOD listing. Live channels keep the provider's order:
/// they are browsed by folder, not ranked by anything.
enum SortOrder: String, CaseIterable, Identifiable {
    case provider
    case nameAscending
    case nameDescending
    case ratingDescending
    case ratingAscending
    case yearDescending
    case yearAscending
    case recentlyAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .provider: return "Provider Order"
        case .nameAscending: return "Name A–Z"
        case .nameDescending: return "Name Z–A"
        case .ratingDescending: return "Rating: High to Low"
        case .ratingAscending: return "Rating: Low to High"
        case .yearDescending: return "Year: Newest First"
        case .yearAscending: return "Year: Oldest First"
        case .recentlyAdded: return "Recently Added"
        }
    }

    var needsYears: Bool { self == .yearAscending || self == .yearDescending }

    /// Compact label for the top-bar chip.
    var chipTitle: String {
        switch self {
        case .provider: return "Sort"
        case .nameAscending, .nameDescending: return "Name"
        case .ratingDescending, .ratingAscending: return "Rating"
        case .yearDescending, .yearAscending: return "Year"
        case .recentlyAdded: return "Recent"
        }
    }
}

// MARK: - Category selection

/// Provider categories behave like folders: the section opens on the folder
/// grid, and a category is entered explicitly.
enum CategorySelection: Hashable {
    case all
    case category(String)
    case genre(String)
    case favorites
    case continueWatching
    case suggested
    case collections
    case collection(String)

    /// Short stable tag for cache keys and task identities.
    var cacheTag: String {
        switch self {
        case .all: return "*"
        case .category(let id): return id
        case .genre(let key): return "genre:\(key)"
        case .favorites: return "fav"
        case .continueWatching: return "resume"
        case .suggested: return "suggested"
        case .collections: return "collections"
        case .collection(let id): return "collection:\(id)"
        }
    }
}

/// Inline details page target, rendered in the main content area.
struct DetailTarget: Hashable, Sendable {
    let kind: CatalogItem.Kind
    let itemID: String
}

/// A cast person drill-in shown in the main content area.
struct PersonTarget: Hashable, Sendable {
    let id: Int
    let name: String
}

/// Progress of the optional TMDb collection pass. Counts are provider movies,
/// not TMDb requests, so the number on screen matches the user's library.
struct CollectionBuildProgress: Equatable, Sendable {
    var done: Int
    var total: Int
    var found: Int

    var isComplete: Bool { done >= total }
}

/// Inverted cast index built from the TMDb cache. Both directions are derived
/// from the same records, so a person's titles and a title's cast can never
/// disagree. Keyed by provider title ID — the ID the grids and player use.
struct CastIndex: Sendable {
    struct TitleRef: Hashable, Sendable {
        let kind: CatalogItem.Kind
        let id: String
    }

    struct Person: Sendable {
        let id: Int
        let name: String
        let titleRefs: Set<TitleRef>
        let profilePath: String?

        var movieIDs: Set<String> {
            Set(titleRefs.compactMap { $0.kind == .movie ? $0.id : nil })
        }

        var seriesIDs: Set<String> {
            Set(titleRefs.compactMap { $0.kind == .series ? $0.id : nil })
        }

        func ids(for kind: CatalogItem.Kind) -> Set<String> {
            Set(titleRefs.compactMap { $0.kind == kind ? $0.id : nil })
        }
    }

    var castByTitle: [TitleRef: [TMDbCastMember]] = [:]
    var people: [Int: Person] = [:]
    var nameToPeople: [String: [Int]] = [:]
    /// Bumped on every rebuild so grid caches and `cacheKey` see the change.
    var generation = 0

    func cast(for itemID: String, kind: CatalogItem.Kind) -> [TMDbCastMember] {
        castByTitle[TitleRef(kind: kind, id: itemID)] ?? []
    }

    func person(withID id: Int) -> Person? {
        people[id]
    }

    func names(matching query: String) -> [Int] {
        guard !query.isEmpty else { return people.keys.sorted() }
        return nameToPeople
            .filter { $0.key.contains(query) }
            .flatMap(\.value)
            .sorted()
    }

    func itemIDs(matching query: String, kind: CatalogItem.Kind) -> Set<String> {
        // One-letter queries match almost every actor; wait for a useful term.
        guard query.count >= 2 else { return [] }
        var hits: Set<String> = []
        for id in names(matching: query) {
            hits.formUnion(people[id]?.ids(for: kind) ?? [])
        }
        return hits
    }
}

// MARK: - Session

/// The connected source. Xtream still uses the provider API for catalogs and
/// playback; an M3U playlist carries its own final stream URLs and only fills
/// Live TV. Keeping both behind one session lets the rest of the app stay
/// source-agnostic.
struct Session {
    let sourceKind: SourceKind
    /// Stable identity used to scope cached catalogs and folder preferences.
    let sourceID: String
    /// nil for M3U sources.
    let api: XtreamAPI?
    /// nil for Xtream sources.
    let m3uPlaylist: M3UPlaylist?
    /// Display label; mutable so renaming a source updates the live UI.
    var username: String
    let status: String
    let expiry: String
    let maxConnections: String
    let activeConnections: String
    let host: String

    /// Same value the pre-source build used as its account key, so existing
    /// Xtream caches, hidden folders and genre files keep working.
    var accountID: String { sourceID }

    var baseURL: URL? { api?.baseURL }
    var supportsVOD: Bool { sourceKind.supportsVOD }
}

/// Inputs for a source the user chose not to remember. Held only for the
/// current session so switching away and back still works, and never written
/// to disk — `SavedSource` intentionally omits these fields.
struct TransientSourceData {
    var password: String?
    var m3uURL: String?
    var m3uText: String?
    var playlist: M3UPlaylist?
}

// MARK: - App state

@MainActor
final class AppState: ObservableObject {

    enum Section: String, CaseIterable, Identifiable, Hashable {
        case live, movies, series

        var id: String { rawValue }

        var title: String {
            switch self {
            case .live: return "Live TV"
            case .movies: return "Movies"
            case .series: return "Series"
            }
        }

        var shortTitle: String {
            switch self {
            case .live: return "Live"
            case .movies: return "Movies"
            case .series: return "Series"
            }
        }

        var icon: String {
            switch self {
            case .live: return "tv"
            case .movies: return "film"
            case .series: return "movieclapper"
            }
        }
    }

    /// One genre card in the Search pane's Browse grid, merged across the two
    /// VOD libraries and backed by real library artwork.
    struct BrowseGenreTile: Identifiable, Hashable {
        let id: String
        let name: String
        let section: Section
        let count: Int
        let image: URL?
    }

    // Login form
    @Published var sourceKind: SourceKind
    /// User-defined label for the connection being added.
    @Published var sourceName = ""
    @Published var server: String
    @Published var username: String
    @Published var password: String
    @Published var rememberPassword: Bool
    /// Raw M3U inputs. Only the chosen one is used when connecting.
    @Published var m3uURL = ""
    @Published var m3uText = ""

    /// Reuse the saved sign-in on the next launch. Sign Out clears it, as does
    /// turning it off here.
    @Published var staySignedIn: Bool {
        didSet { UserDefaults.standard.set(staySignedIn, forKey: Key.staySignedIn) }
    }

    @Published private(set) var isLoggingIn = false
    @Published private(set) var loginError: String?

    // Session
    @Published private(set) var session: Session?
    /// All saved connections, switchable without signing out.
    @Published private(set) var savedSources: [SavedSource] = []

    // Browsing
    @Published var section: Section = .live
    /// Raw text field value. Results follow `activeSearchQuery`, which is
    /// debounced so typing doesn't re-filter and re-sort a 20k-item catalog on
    /// every keystroke.
    @Published var searchText = "" {
        didSet { scheduleSearchDebounce() }
    }
    @Published private(set) var activeSearchQuery = ""
    /// Apple TV-style Search pane, independent of the three library sections.
    @Published private(set) var isGlobalSearchActive = false
    @Published private(set) var categorySelection: [Section: CategorySelection] = [:]
    @Published private(set) var categories: [Section: [Category]] = [:]
    @Published private(set) var categoryCounts: [Section: [String: Int]] = [:]
    /// Provider folders the user chose not to show. Persisted per account and
    /// section, since category ids are provider-specific.
    @Published private(set) var hiddenCategories: [Section: Set<String>] = [:]
    @Published private(set) var catalog: [Section: [CatalogItem]] = [:]
    @Published private(set) var loading: Set<Section> = []
    @Published private(set) var errors: [Section: String] = [:]

    // Optional movie collections (TMDb)
    /// Loaded from the Keychain. Non-nil is the single switch that exposes the
    /// Collections entry and starts the matching pass.
    @Published private(set) var tmdbCredential: TMDbCredential?
    @Published private(set) var isRefreshingTMDbArtwork = false
    @Published private(set) var tmdbArtworkStatus: String?
    /// Optional OpenSubtitles access. The API key and account token never
    /// leave the Keychain; only their presence is published to the UI.
    @Published private(set) var openSubtitlesCredential: OpenSubtitlesCredential?
    /// Non-secret subtitle defaults (languages and result filters).
    @Published private(set) var subtitlePreferences: SubtitlePreferences = .load()
    @Published private(set) var collections: [MovieCollection] = []
    @Published private(set) var collectionMovies: [String: [CatalogItem]] = [:]
    @Published private(set) var collectionBuild: CollectionBuildProgress?
    @Published private(set) var collectionError: String?
    /// Collection card the user last opened or focused. In-memory only: it
    /// lets the list restore its scroll position and focus after a drill-down.
    private(set) var lastFocusedCollectionID: String?

    // Presentation
    @Published var playerItem: PlayerItem?
    /// Selected movie/series shown as an inline details page.
    @Published var detailTarget: DetailTarget?
    /// Cast person drill-in shown as an inline page.
    @Published var personTarget: PersonTarget?
    /// Section whose category settings sheet is open, or nil when it is closed.
    @Published var categorySettingsSection: Section?
    /// Presented from the account menu to change provider without signing out.
    @Published var sourcePickerPresented = false
    /// Saved-source list for switching, renaming and adding connections.
    @Published var sourcesViewPresented = false
    /// Window-level confirmation, shown as the app's own alert rather than the
    /// system dialog so it keeps the dark material.
    @Published var signOutConfirmationPresented = false
    /// Presented by `MainView` so the panel can float over the content instead
    /// of being clipped by the sidebar card.
    @Published var accountMenuPresented = false
    /// Which tab the Sources sheet should open on.
    @Published var sourcesInitialTab: SourcesTab = .sources
    /// ⌘K command palette. Kept here so it can be opened from any view,
    /// including the full-screen player where the top bar is not present.
    @Published var commandPalettePresented = false
    /// Incremented when a command asks the catalog search field to take focus.
    /// BrowserToolbar observes this, so neither the palette nor the app menu
    /// needs to own the field's `FocusState`.
    @Published var focusSearchRequest = 0

    /// Close the palette (if open) before asking the catalog field for focus.
    /// ⌘F is a menu key equivalent, so AppKit can fire it before the palette's
    /// own key handling; closing here keeps both paths consistent.
    func focusCatalogSearch() {
        commandPalettePresented = false
        // Landing pages hide the inline field; ⌘F opens the cross-library
        // search pane there instead of focusing a view that is not mounted.
        if !isGlobalSearchActive, section != .live, isCategoryOverview(section) {
            showGlobalSearch()
            return
        }
        focusSearchRequest += 1
    }

    func openSources(tab: SourcesTab = .sources) {
        sourcesInitialTab = tab
        sourcesViewPresented = true
    }

    /// Source selected when the picker opened, restored if the user cancels.
    var sourceKindBeforePicker: SourceKind?

    /// Dismiss the account-menu picker without changing the connected source.
    func cancelSourcePicker() {
        if let original = sourceKindBeforePicker { sourceKind = original }
        sourceKindBeforePicker = nil
        sourcePickerPresented = false
    }

    /// Wait for a short pause in typing before publishing a new query. The
    /// catalog query functions read `activeSearchQuery`, so the expensive
    /// filter/sort work happens once per pause instead of per keystroke.
    private func scheduleSearchDebounce() {
        searchDebounceTask?.cancel()
        let raw = searchText
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Clearing a search should clear results immediately, not after the
        // typing pause; only non-empty input is worth debouncing.
        if query.isEmpty || query == activeSearchQuery {
            guard query != activeSearchQuery else { return }
            activeSearchQuery = query
            itemsCache.removeAll()
            return
        }
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard let self, !Task.isCancelled else { return }
            guard self.activeSearchQuery != query else { return }
            self.activeSearchQuery = query
            self.itemsCache.removeAll()
        }
    }

    /// The search field keeps its raw text locally so keystrokes don't
    /// invalidate every view observing `AppState`. It commits once after a
    /// pause; publishing the query here avoids a second debounce hop.
    func commitSearch(_ text: String) {
        searchDebounceTask?.cancel()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if activeSearchQuery != query {
            activeSearchQuery = query
            // Genre slices are query-independent, so keep them warm; only the
            // section listings carry the query in their cache key.
            itemsCache.removeAll()
        }
        // Assign last: `searchText`'s didSet then sees the query already
        // applied and skips scheduling a duplicate debounce task.
        searchText = text
    }

    /// Clear the query from an empty-state action without leaving a stale
    /// debounce task behind.
    func clearSearch() {
        resetSearch()
    }

    /// Source changes must drop the current query immediately, without waiting
    /// for the debounce timer to fire.
    private func resetSearch() {
        searchText = ""
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
        activeSearchQuery = ""
        itemsCache.removeAll()
    }

    // Sorting
    @Published private(set) var sortOrders: [Section: SortOrder] = [:]
    /// Release years read from `get_vod_info`, keyed by stream id. The catalog
    /// list endpoint doesn't carry a year for movies.
    @Published private(set) var movieYears: [String: Int] = [:]
    /// Raw genre strings from `get_vod_info`, keyed by movie id. The movie list
    /// endpoint carries no genre, so these are filled in by a cached background
    /// pass. Series genres come straight from the listing's `genre` field.
    @Published private(set) var movieGenres: [String: String] = [:]
    /// Top genres for each VOD section, rebuilt from the catalog + hidden folders.
    @Published private(set) var genreRows: [Section: [GenreRowData]] = [:]
    /// Non-nil while movie details are being read for genres and years.
    @Published private(set) var metadataLookup: MetadataLookup?
    /// Detail answers for the handful of titles in the For You hero, keyed by
    /// `kind:id`. Persisted so a relaunch doesn't repeat eight panel calls.
    @Published private(set) var heroMetadata: [String: HeroMetadata] = [:]

    // Live browsing
    /// Channel shown in the right-pane preview. nil falls back to the first row.
    @Published var livePreviewID: String?
    /// Channels the running live player was started from, for channel stepping.
    @Published private(set) var liveQueue: [CatalogItem] = []
    @Published private(set) var liveQueueTitle = "All live"

    // EPG
    /// Parsed XMLTV guide merged from every configured feed. The Live pane
    /// reads this directly so switching preview channels never refetches.
    @Published private(set) var epgGuide: EPGGuide?
    @Published private(set) var epgLoading = false
    @Published private(set) var epgError: String?
    /// Set when at least one feed failed but the remaining feeds still built a
    /// guide, so the UI can warn without hiding the schedule.
    @Published private(set) var epgWarning: String?
    /// Per-feed time anchor, keyed by feed URL. Ripper feeds often stamp one
    /// fixed offset for every channel, so the printed offset cannot always be
    /// trusted; the choice is persisted and applied when the guide is built.
    @Published private(set) var epgTimeModes: [String: EPGTimeMode] = [:]
    @Published private(set) var epgTimeShifts: [String: Int] = [:]
    /// Feed URLs in priority order, persisted so the next launch keeps the same
    /// guide. Feeds are merged; the first one that matches a channel wins.
    @Published var epgSourceURLs: [String] {
        didSet {
            defaults.set(epgSourceURLs, forKey: Key.epgSourceURLs)
            epgLoadToken = nil
            epgGuide = nil
            epgError = nil
            epgWarning = nil
            epgLoading = false
        }
    }
    private var epgLoadToken: String?
    /// Resolving a provider channel into the guide normalises names four ways.
    /// Live rows ask for the same channels on every redraw, so memoise the
    /// answer until the guide or the channel list changes.
    private var epgMatchCache: [String: EPGChannel?] = [:]

    /// Trimmed, de-duplicated feeds in the order the user added them.
    private var normalizedEPGSourceURLs: [String] {
        var seen = Set<String>()
        return epgSourceURLs.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return nil }
            return trimmed
        }
    }

    static func epgURL(from value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }

    // MARK: EPG time alignment

    func epgTimeMode(for url: String) -> EPGTimeMode {
        epgTimeModes[url] ?? .feed
    }

    func epgShiftMinutes(for url: String) -> Int {
        epgTimeShifts[url] ?? 0
    }

    /// Offset the feed itself printed, when it used only one.
    func epgDeclaredOffset(for url: String) -> Int? {
        epgGuide?.declaredOffset(for: url)
    }

    /// Changing the anchor rebuilds the merged guide from the cached feeds, so
    /// no download is repeated and the correction lands immediately.
    func setEPGTimeMode(_ mode: EPGTimeMode, for url: String) {
        guard epgTimeMode(for: url) != mode else { return }
        epgTimeModes[url] = mode == .feed ? nil : mode
        defaults.set(epgTimeModes.mapValues(\.rawValue), forKey: Key.epgTimeModes)
        rebuildEPGFromCache()
    }

    func setEPGShift(minutes: Int, for url: String) {
        let clamped = min(12 * 60, max(-12 * 60, minutes))
        guard epgShiftMinutes(for: url) != clamped else { return }
        epgTimeShifts[url] = clamped == 0 ? nil : clamped
        defaults.set(epgTimeShifts, forKey: Key.epgTimeShifts)
        rebuildEPGFromCache()
    }

    func adjustEPGShift(by minutes: Int, for url: String) {
        setEPGShift(minutes: epgShiftMinutes(for: url) + minutes, for: url)
    }

    /// Rebuild the guide after a time-anchor change without touching the
    /// network. A refresh already in flight owns the guide and wins.
    private func rebuildEPGFromCache() {
        guard !epgLoading else { return }
        let sources = normalizedEPGSourceURLs
        guard !sources.isEmpty else { return }
        Task {
            let cached = await cachedEPGFeeds(sources, maxAge: .infinity)
            let feeds = cached.compactMap { $0 }
            guard !feeds.isEmpty, !epgLoading else { return }
            await install(feeds)
        }
    }

    func addEPGSource(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.epgURL(from: trimmed) != nil,
              !epgSourceURLs.contains(trimmed) else { return }
        epgSourceURLs.append(trimmed)
    }

    func removeEPGSource(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        epgSourceURLs.removeAll { $0 == trimmed }
        EPGCache.remove(source: trimmed)
    }

    /// Moves a feed to the front so its channels win when another feed carries
    /// the same channel id or name.
    func makeEPGSourcePrimary(_ value: String) {
        guard let index = epgSourceURLs.firstIndex(of: value), index > 0 else { return }
        let url = epgSourceURLs.remove(at: index)
        epgSourceURLs.insert(url, at: 0)
    }

    /// Cache reads decode a whole guide, so they run in parallel off the main
    /// actor. Index order matches the source list, which is feed priority order.
    private func cachedEPGFeeds(_ sources: [String],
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
        // Anchors are read on the main actor, then applied with the merge so
        // cached feeds never need to be downloaded again.
        let modes = epgTimeModes
        let shifts = epgTimeShifts
        // Merging feeds copies and reindexes the programme arrays. Keep that
        // off the main actor; only the published assignment needs isolation.
        let guide = await Task.detached(priority: .utility) {
            let anchored = feeds.map { feed in
                feed.reanchored(
                    mode: modes[feed.sourceURL] ?? .feed,
                    shiftMinutes: shifts[feed.sourceURL] ?? 0
                )
            }
            return EPGGuide(feeds: anchored)
        }.value
        epgMatchCache.removeAll()
        epgGuide = guide
        adoptGuideForPreview()
    }

    /// Resolves a provider channel once per guide/list combination. The live
    /// sidebar redraws these rows on a timer; without this cache every row
    /// re-normalised its name on each tick.
    func epgChannel(for item: CatalogItem) -> EPGChannel? {
        guard let guide = epgGuide else { return nil }
        let key = "\(liveCatalogRevision)|\(item.epgChannelID ?? "")|\(item.title)"
        if let cached = epgMatchCache[key] { return cached }
        let match = guide.channel(epgID: item.epgChannelID, title: item.title)
        if epgMatchCache.count > 4_000 { epgMatchCache.removeAll() }
        epgMatchCache[key] = match
        return match
    }

    /// Reads cached feeds when every one is still fresh, otherwise fetches only
    /// the stale sources. Called when the Live pane appears and when the feed
    /// list changes.
    func loadEPGIfNeeded() async {
        let sources = normalizedEPGSourceURLs
        guard !sources.isEmpty else {
            epgGuide = nil
            epgWarning = nil
            epgError = "Add an XMLTV feed URL in Sources → EPG."
            return
        }
        let cached = await cachedEPGFeeds(sources)
        if cached.allSatisfy({ $0 != nil }) {
            let feeds = cached.compactMap { $0 }
            if epgGuide?.sourceURLs != sources || epgGuide?.fetchedAt != feeds.map(\.fetchedAt).min() {
                await install(feeds)
            }
            epgError = nil
            epgWarning = nil
            return
        }
        await reloadEPG(bypassCache: false, cachedFeeds: cached)
    }

    /// Manual refresh: bypasses the disk cache. Feeds download concurrently;
    /// a failed feed falls back to its cached guide when one exists. The token
    /// prevents a slow response for an old feed list from overwriting newer
    /// state.
    func reloadEPG(bypassCache: Bool = true,
                   cachedFeeds: [EPGFeed?]? = nil) async {
        let sources = normalizedEPGSourceURLs
        guard !sources.isEmpty else {
            epgGuide = nil
            epgWarning = nil
            epgError = "Add an XMLTV feed URL in Sources → EPG."
            return
        }

        // A stale feed must not force a fresh download of every other feed.
        var cachedByIndex: [Int: EPGFeed] = [:]
        if !bypassCache {
            let cached: [EPGFeed?]
            if let provided = cachedFeeds { cached = provided }
            else { cached = await cachedEPGFeeds(sources) }
            for (index, feed) in cached.enumerated() where feed != nil {
                cachedByIndex[index] = feed
            }
        }
        let staleIndices = sources.indices.filter { cachedByIndex[$0] == nil }
        if staleIndices.isEmpty {
            await install(sources.indices.compactMap { cachedByIndex[$0] })
            epgError = nil
            epgWarning = nil
            return
        }
        guard !epgLoading else { return }

        let token = sources.joined(separator: "\n")
        epgLoadToken = token
        epgLoading = true
        epgError = nil
        epgWarning = nil
        defer {
            if epgLoadToken == token { epgLoading = false }
        }

        let results = await withTaskGroup(of: (Int, Result<EPGFeed, Error>).self) { group in
            for index in staleIndices {
                guard let url = Self.epgURL(from: sources[index]) else { continue }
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

        guard epgLoadToken == token else { return }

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
        guard !feeds.isEmpty else {
            epgError = failures.joined(separator: "\n")
            return
        }
        await install(feeds)
        epgWarning = failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    // Session restore
    /// True while a saved sign-in is being checked against the provider, so the
    /// login form doesn't flash on every launch.
    @Published private(set) var isRestoringSession = false
    private var didAttemptRestore = false

    /// When each section's listing was last fetched. Drives the age shown in
    /// the account menu and the staleness check in `load`.
    @Published private(set) var catalogUpdatedAt: [Section: Date] = [:]

    /// Filtered rows are recomputed per body pass otherwise; large panels ship
    /// tens of thousands of titles, so cache by section + folder + query.
    private var itemsCache: [String: [CatalogItem]] = [:]
    /// Genre rows ask for filtered slices repeatedly; parsing every poster on
    /// each body pass would be wasteful on a 20k-title catalog.
    private var genreItemsCache: [String: [CatalogItem]] = [:]
    /// "For You" picks stay stable while a section is open, but rotate when the
    /// user enters it again so switching sections does not show the same shelf.
    private var suggestionsCache: [Section: (signature: String, items: [CatalogItem])] = [:]
    private var suggestionsRotation: [Section: UInt64] = [:]
    /// The hero shelf draws from the whole visible catalog instead of the
    /// taste-based shortlist. It reshuffles on each visit to the section.
    private var heroCache: [Section: (signature: String, items: [CatalogItem])] = [:]
    /// Lower-cased titles per section, rebuilt only when that catalog or the
    /// hidden-folder set changes. Searching then avoids re-folding 20k titles
    /// on every keystroke.
    private struct SearchIndexEntry {
        let item: CatalogItem
        let title: String
    }
    private var searchIndexCache: [Section: (signature: String, entries: [SearchIndexEntry])] = [:]
    /// Cross-library results, keyed by the exact query so deleting characters
    /// back to a previous query is an immediate dictionary hit.
    private var globalSearchResultsCache: [String: (signature: String, items: [CatalogItem])] = [:]
    /// Browse tiles for the Search pane. They depend on the library, not the
    /// query, so typing never rebuilds them.
    private var browseGenreCache: [BrowseGenreTile]?
    private let suggestionsSessionSeed = UInt64.random(in: 0 ... .max)
    /// Item totals after hidden categories are removed, rebuilt when either the
    /// catalog or the hidden set changes.
    private var visibleItemCountCache: [Section: Int] = [:]
    /// Filtered live channels are read several times per view pass, so keep the
    /// last result until one of its inputs actually changes.
    private var liveChannelsCache: (signature: String, channels: [CatalogItem])?
    private var liveCatalogRevision = 0
    private var hiddenCategoriesRevision = 0
    private var searchDebounceTask: Task<Void, Never>?
    /// Credentials/playlist inputs for sources added with Remember off.
    private var transientSources: [String: TransientSourceData] = [:]

    /// Synthetic folder for streams the panel shipped without a category.
    /// `nonisolated` because the detached normaliser builds this folder too.
    nonisolated static let uncategorizedID = "xtream:uncategorized"
    /// Upper bound for the Search pane's result grid.
    nonisolated static let maxGlobalSearchResults = 180

    private let defaults = UserDefaults.standard
    private var libraryObserver: AnyCancellable?
    private let yearsFileURL: URL
    private var genresFileURL: URL
    private var heroMetadataFileURL: URL
    /// Legacy single-playlist cache, migrated to a per-source file on launch.
    private let m3uFileURL: URL
    private let sourcesFileURL: URL
    private var metadataTask: Task<Void, Never>?
    private var heroMetadataTask: Task<Void, Never>?
    private var heroMetadataTaskID: UUID?
    private var tmdbCache = TMDbCache()
    /// Derived from `tmdbCache` after each cast pass; never persisted itself.
    @Published private(set) var castIndex = CastIndex()
    /// Progress of the one-time cast backfill, shown next to the collection
    /// pass so a first run does not look like a dead search box.
    @Published private(set) var castBuild: CollectionBuildProgress?
    private var collectionTask: Task<Void, Never>?
    private var collectionTaskID: String?
    /// Cast discovery is independent of the collections view: actor search has
    /// to work in the plain Movies grid too. Cached resolutions are shared with
    /// the collections pass, so neither repeats TMDb calls.
    private var castTask: Task<Void, Never>?
    private var castTaskID: String?
    /// Invalidates a key validation that finishes after the user removes it.
    private var tmdbSaveGeneration: UInt64 = 0
    /// Incremented whenever the source changes, so an in-flight catalog fetch
    /// from the old source cannot write into the new one.
    private var sessionGeneration = 0

    /// epgshare01's beIN feed is a compact gzip download that covers the beIN
    /// channels in this provider, including the 8/9 and English/French
    /// variants. It is only the initial feed: add more URLs in Sources → EPG
    /// to cover channels another site carries (e.g. MBC).
    static let defaultEPGSourceURL = "https://epgshare01.online/epgshare01/epg_ripper_BEIN1.xml.gz"
    static let openEPGSourceURL = "https://www.open-epg.com/generate/SafJsQYYtU.xml.gz"
    static let openEPGPlainSourceURL = "https://www.open-epg.com/generate/SafJsQYYtU.xml"

    private enum Key {
        /// Legacy single-feed URL, migrated into `epgSourceURLs` on launch.
        static let epgSourceURL = "epgSourceURL"
        static let epgSourceURLs = "epgSourceURLs"
        static let epgTimeModes = "epgTimeModes"
        static let epgTimeShifts = "epgTimeShifts"
        static let sourceKind = "sourceKind"
        static let server = "server"
        static let username = "username"
        static let password = "password"
        static let m3uURL = "m3uURL"
        static let activeSourceID = "activeSourceID"
        static let remember = "rememberPassword"
        /// Cleared by Sign Out, so the saved credentials are not reused.
        static let staySignedIn = "staySignedIn"
        static func sort(_ section: Section) -> String { "sort.\(section.rawValue)" }
        static func hiddenCategories(_ section: Section, account: String) -> String {
            "hiddenCategories.\(account).\(section.rawValue)"
        }
        /// Catalog stamp for which the bounded movie-detail pass was last
        /// started. Prevents a restored catalog from restarting it on launch.
        static func movieMetadataPass(_ account: String) -> String {
            "movieMetadataPass.\(account)"
        }
        /// The account-agnostic key used before choices were scoped per account.
        static func legacyHiddenCategories(_ section: Section) -> String {
            "hiddenCategories.\(section.rawValue)"
        }
    }

    /// Genre lookups are account-scoped: a different panel has different ids.
    private static func metadataFileURL(for account: String, in folder: URL) -> URL {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in account.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return folder.appendingPathComponent(String(format: "movie-genres-%016llx.json", hash))
    }

    /// Hero details use the same account hash as genre data but a separate
    /// file, so clearing one cache never has to rewrite the other.
    private static func heroMetadataFileURL(for account: String, in folder: URL) -> URL {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in account.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return folder.appendingPathComponent(String(format: "hero-metadata-%016llx.json", hash))
    }

    /// Reads the saved show/hide choices for one account. The first time this
    /// build runs for an account, the old global choice is adopted and the
    /// legacy key is removed.
    private static func loadHiddenCategories(
        for account: String,
        from defaults: UserDefaults = .standard
    ) -> [Section: Set<String>] {
        // `catalogAccount` is "host|user"; "|" means nothing is saved yet.
        guard account != "|" else { return [:] }

        var hidden: [Section: Set<String>] = [:]
        for section in Section.allCases {
            let key = Key.hiddenCategories(section, account: account)
            if let ids = defaults.stringArray(forKey: key) {
                hidden[section] = Set(ids)
                continue
            }

            let legacy = Key.legacyHiddenCategories(section)
            guard let ids = defaults.stringArray(forKey: legacy) else { continue }
            hidden[section] = Set(ids)
            defaults.set(ids, forKey: key)
            defaults.removeObject(forKey: legacy)
        }
        return hidden
    }

    // MARK: Saved sources

    /// On-disk shape of a saved source. Deliberately leaves out `password`,
    /// `m3uURL` and `m3uText`: those go to the Keychain keyed by source id, so
    /// `sources.json` only ever holds non-secret metadata.
    private struct StoredSource: Codable {
        let id: String
        var name: String
        let kind: SourceKind
        var server: String?
        var username: String?
        var host: String?
        var expiry: String?
        var remember: Bool

        init(_ source: SavedSource) {
            id = source.id
            name = source.name
            kind = source.kind
            server = source.server
            username = source.username
            host = source.host
            expiry = source.expiry
            remember = source.remember
        }
    }

    /// Decodes the source list, moving any secrets left in an older plaintext
    /// `sources.json` into the Keychain. The file is rewritten without them
    /// only once the Keychain copy is known to be in place.
    private static func loadSources(from url: URL) -> [SavedSource] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([SavedSource].self, from: data) else { return [] }

        var needsScrub = false
        let sources: [SavedSource] = decoded.map { source in
            guard source.remember else { return source }
            let hadPlaintext = source.password != nil || source.m3uURL != nil || source.m3uText != nil
            // An empty Keychain item is not a valid replacement for plaintext
            // still in the file — fall through and re-save from the file.
            if let stored = KeychainStore.load(for: source.id), !stored.isEmpty || !hadPlaintext {
                if hadPlaintext { needsScrub = true }
                var resolved = source
                resolved.password = stored.password
                resolved.m3uURL = stored.m3uURL
                resolved.m3uText = stored.m3uText
                return resolved
            }
            if hadPlaintext {
                let secrets = SourceSecrets(
                    password: source.password, m3uURL: source.m3uURL, m3uText: source.m3uText
                )
                if KeychainStore.save(secrets, for: source.id) { needsScrub = true }
            }
            return source
        }
        if needsScrub {
            let scrubbed = sources.map(StoredSource.init)
            if let data = try? JSONEncoder().encode(scrubbed) {
                try? data.write(to: url, options: .atomic)
            }
        }
        return sources
    }

    private func persistSources() {
        // Sources added with "Remember" off live only in memory. Never write
        // their credentials to disk, even when other sources are remembered.
        let persistent = savedSources.filter(\.remember).map(StoredSource.init)
        guard !persistent.isEmpty else {
            try? FileManager.default.removeItem(at: sourcesFileURL)
            return
        }
        guard let data = try? JSONEncoder().encode(persistent) else { return }
        try? data.write(to: sourcesFileURL, options: .atomic)
    }

    /// One-time upgrade from the pre-multi-source single saved connection.
    private func migrateLegacySource() {
        var source: SavedSource?
        if sourceKind == .m3u, let playlist = loadSavedM3UPlaylist() {
            source = SavedSource(
                id: playlist.sourceID,
                name: playlist.name,
                kind: .m3u,
                server: nil,
                username: nil,
                password: nil,
                m3uURL: m3uURL.isEmpty ? nil : m3uURL,
                m3uText: nil,
                host: playlist.host,
                expiry: nil,
                remember: true
            )
            let legacy = m3uFileURL
            let target = m3uFileURL(for: playlist.sourceID)
            try? FileManager.default.moveItem(at: legacy, to: target)
        } else if !username.trimmingCharacters(in: .whitespaces).isEmpty {
            let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = "\(trimmedServer.lowercased())|\(trimmedUser.lowercased())"
            source = SavedSource(
                id: id,
                name: trimmedUser,
                kind: .xtream,
                server: server,
                username: username,
                password: password.isEmpty ? nil : password,
                m3uURL: nil,
                m3uText: nil,
                host: trimmedServer,
                expiry: nil,
                remember: rememberPassword
            )
        }
        guard let source else { return }
        var keychainReady = true
        if source.remember {
            let secrets = SourceSecrets(
                password: source.password, m3uURL: source.m3uURL, m3uText: source.m3uText
            )
            if !secrets.isEmpty { keychainReady = KeychainStore.save(secrets, for: source.id) }
        }
        // The old single-source credentials were plaintext in UserDefaults.
        // Keep them as a fallback if the Keychain write failed.
        if keychainReady {
            defaults.removeObject(forKey: Key.password)
            defaults.removeObject(forKey: Key.m3uURL)
        }
        savedSources = [source]
        defaults.set(source.id, forKey: Key.activeSourceID)
        persistSources()
    }

    init() {
        let defaults = UserDefaults.standard
        sourceKind = SourceKind(rawValue: defaults.string(forKey: Key.sourceKind) ?? "") ?? .xtream
        server = defaults.string(forKey: Key.server) ?? ""
        username = defaults.string(forKey: Key.username) ?? ""
        password = defaults.string(forKey: Key.password) ?? ""
        m3uURL = defaults.string(forKey: Key.m3uURL) ?? ""
        rememberPassword = defaults.object(forKey: Key.remember) as? Bool ?? true
        staySignedIn = defaults.object(forKey: Key.staySignedIn) as? Bool ?? true
        if let stored = defaults.stringArray(forKey: Key.epgSourceURLs) {
            epgSourceURLs = stored
        } else if let legacy = defaults.string(forKey: Key.epgSourceURL),
                  !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            epgSourceURLs = [legacy]
        } else {
            epgSourceURLs = [Self.defaultEPGSourceURL]
        }
        if let storedModes = defaults.dictionary(forKey: Key.epgTimeModes) as? [String: String] {
            epgTimeModes = storedModes.compactMapValues(EPGTimeMode.init(rawValue:))
        }
        if let storedShifts = defaults.dictionary(forKey: Key.epgTimeShifts) as? [String: Int] {
            epgTimeShifts = storedShifts
        }

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = support.appendingPathComponent("XtreamPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        yearsFileURL = folder.appendingPathComponent("movie-years.json")
        m3uFileURL = folder.appendingPathComponent("m3u-playlist.json")
        sourcesFileURL = folder.appendingPathComponent("sources.json")
        let initialServer = UserDefaults.standard.string(forKey: Key.server) ?? ""
        let initialUser = UserDefaults.standard.string(forKey: Key.username) ?? ""
        let initialAccount = "\(initialServer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|"
            + initialUser.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        genresFileURL = Self.metadataFileURL(for: initialAccount, in: folder)
        heroMetadataFileURL = Self.heroMetadataFileURL(for: initialAccount, in: folder)

        var orders: [Section: SortOrder] = [:]
        for section in Section.allCases {
            if let raw = UserDefaults.standard.string(forKey: Key.sort(section)),
               let order = SortOrder(rawValue: raw) {
                orders[section] = order
            }
        }
        sortOrders = orders

        hiddenCategories = Self.loadHiddenCategories(for: catalogAccount)

        if let data = try? Data(contentsOf: yearsFileURL),
           let stored = try? JSONDecoder().decode([String: Int].self, from: data) {
            movieYears = stored
        }
        loadMovieGenres()
        loadHeroMetadata()
        savedSources = Self.loadSources(from: sourcesFileURL)
        if savedSources.isEmpty {
            migrateLegacySource()
        } else {
            // Scrub the old plaintext keys only after every remembered source
            // has a Keychain copy; otherwise leave them as a recovery path.
            let allSecured = savedSources.filter(\.remember).allSatisfy { source in
                let secrets = SourceSecrets(
                    password: source.password, m3uURL: source.m3uURL, m3uText: source.m3uText
                )
                return secrets.isEmpty || KeychainStore.load(for: source.id) != nil
            }
            if allSecured {
                defaults.removeObject(forKey: Key.password)
                defaults.removeObject(forKey: Key.m3uURL)
            }
        }

        // Favorites and resume entries live in LibraryStore, but the sidebar,
        // folder grid and suggestions are driven by AppState — mirror changes.
        libraryObserver = LibraryStore.shared.objectWillChange.sink { [weak self] _ in
            guard let self else { return }
            self.itemsCache.removeAll()
            self.suggestionsCache.removeAll()
            self.heroCache.removeAll()
            self.objectWillChange.send()
        }

        tmdbCredential = KeychainStore.loadTMDbCredential()
        openSubtitlesCredential = KeychainStore.loadOpenSubtitlesCredential()
        SubtitleCache.prune()
        tmdbCache = TMDbCacheStore.load()
    }

    var hasTMDbKey: Bool { tmdbCredential != nil }
    var hasOpenSubtitlesKey: Bool { openSubtitlesCredential != nil }

    // MARK: Login

    /// Reuses the saved source on launch. Xtream has no long-lived token, so
    /// "stay signed in" means checking the credentials once at startup; an M3U
    /// playlist is already local and can be restored without any network call.
    func restoreSessionIfPossible() async {
        guard !didAttemptRestore else { return }
        didAttemptRestore = true

        guard session == nil, !isLoggingIn, staySignedIn, rememberPassword else { return }
        let activeID = defaults.string(forKey: Key.activeSourceID)
        guard let source = savedSources.first(where: { $0.id == activeID })
                ?? savedSources.first else { return }

        isRestoringSession = true
        defer { isRestoringSession = false }
        await connectToSavedSource(source)
    }

    func login() async {
        guard !isLoggingIn else { return }
        loginError = nil

        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedUser.isEmpty else {
            loginError = "Enter the username your provider gave you."
            return
        }
        guard let api = XtreamAPI(server: trimmedServer, username: trimmedUser, password: password) else {
            loginError = "That server address doesn't look valid. Try something like http://example.com:8080"
            return
        }

        isLoggingIn = true
        defer { isLoggingIn = false }

        do {
            let account = try await api.account()
            let user = account.user

            let sourceID = "\(trimmedServer.lowercased())|\(trimmedUser.lowercased())"
            let displayName = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = displayName.isEmpty ? (user.username.isEmpty ? trimmedUser : user.username) : displayName

            defaults.set(SourceKind.xtream.rawValue, forKey: Key.sourceKind)
            defaults.set(trimmedServer, forKey: Key.server)
            defaults.set(trimmedUser, forKey: Key.username)
            defaults.set(rememberPassword, forKey: Key.remember)
            // saveSource puts the password in the Keychain; never a plist.
            defaults.removeObject(forKey: Key.password)
            staySignedIn = rememberPassword

            let session = Session(
                sourceKind: .xtream,
                sourceID: sourceID,
                api: api,
                m3uPlaylist: nil,
                username: resolvedName,
                status: user.status,
                expiry: user.expiryLabel,
                maxConnections: user.maxConnections ?? "—",
                activeConnections: user.activeCons ?? "—",
                host: api.baseURL.host ?? trimmedServer
            )
            install(session)
            saveSource(from: session, name: resolvedName, server: trimmedServer,
                       username: trimmedUser, password: password,
                       m3uURL: nil, m3uText: nil, remember: rememberPassword)

            await load(section)
        } catch {
            loginError = message(for: error)
        }
    }

    /// Connect to an IPTV M3U playlist by URL or by pasting its contents. M3U
    /// sources fill Live TV only — VOD needs provider detail endpoints.
    func loginM3U(url: String, text: String) async {
        guard !isLoggingIn else { return }
        loginError = nil

        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty || !trimmedText.isEmpty else {
            loginError = M3UError.empty.errorDescription
            return
        }

        isLoggingIn = true
        defer { isLoggingIn = false }

        do {
            let playlist: M3UPlaylist
            if !trimmedURL.isEmpty {
                playlist = try await M3USource.load(url: trimmedURL)
            } else {
                playlist = try await M3USource.parseAsync(trimmedText, host: "Pasted playlist")
            }

            let displayName = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = displayName.isEmpty ? playlist.name : displayName

            defaults.set(SourceKind.m3u.rawValue, forKey: Key.sourceKind)
            defaults.set(rememberPassword, forKey: Key.remember)
            // The playlist URL is a credential too; saveSource puts it in the Keychain.
            defaults.removeObject(forKey: Key.m3uURL)
            if rememberPassword {
                await persistM3UPlaylist(playlist)
            } else {
                try? FileManager.default.removeItem(at: m3uFileURL(for: playlist.sourceID))
            }
            staySignedIn = rememberPassword

            let session = makeM3USession(from: playlist, name: resolvedName)
            install(session)
            saveSource(from: session, name: resolvedName, server: nil,
                       username: nil, password: nil,
                       m3uURL: trimmedURL, m3uText: trimmedText,
                       remember: rememberPassword, playlist: playlist)
            // Reconnecting to the same URL must pick up edits to the playlist
            // even when an older cache snapshot is still within its lifetime.
            await load(section, force: true)
        } catch {
            loginError = message(for: error)
        }
    }

    private func makeM3USession(from playlist: M3UPlaylist, name: String? = nil) -> Session {
        Session(
            sourceKind: .m3u,
            sourceID: playlist.sourceID,
            api: nil,
            m3uPlaylist: playlist,
            username: name ?? playlist.name,
            status: "Connected",
            expiry: "No expiry",
            maxConnections: "—",
            activeConnections: "—",
            host: playlist.host
        )
    }

    /// One playlist cache per source, so switching between M3U lists never
    /// mixes channels. The filename is a stable hash of the source id.
    private func m3uFileURL(for account: String) -> URL {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in account.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return m3uFileURL.deletingLastPathComponent()
            .appendingPathComponent(String(format: "m3u-playlist-%016llx.json", hash))
    }

    /// Encoding a large playlist is enough JSON work to stall the sign-in
    /// spinner, so it runs on a detached task.
    private func persistM3UPlaylist(_ playlist: M3UPlaylist) async {
        let url = m3uFileURL(for: playlist.sourceID)
        await Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(playlist) else { return }
            try? data.write(to: url, options: .atomic)
        }.value
    }

    private func loadSavedM3UPlaylist() -> M3UPlaylist? {
        guard let data = try? Data(contentsOf: m3uFileURL) else { return nil }
        return try? JSONDecoder().decode(M3UPlaylist.self, from: data)
    }

    /// Switching back to a remembered M3U source decodes its saved channel
    /// list; that's the same size of work as parsing pasted text, off main too.
    private func loadSavedM3UPlaylistAsync(for account: String) async -> M3UPlaylist? {
        let url = m3uFileURL(for: account)
        return await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(M3UPlaylist.self, from: data)
        }.value
    }

    /// Add or update a saved connection and make it the active one.
    private func saveSource(
        from session: Session,
        name: String,
        server: String?,
        username: String?,
        password: String?,
        m3uURL: String?,
        m3uText: String?,
        remember: Bool,
        playlist: M3UPlaylist? = nil
    ) {
        let source = SavedSource(
            id: session.sourceID,
            name: name,
            kind: session.sourceKind,
            server: server,
            username: username,
            // Raw inputs are only ever written for remembered sources.
            password: remember ? password : nil,
            m3uURL: remember ? m3uURL : nil,
            m3uText: remember ? m3uText : nil,
            host: session.host,
            expiry: session.expiry,
            remember: remember
        )
        savedSources.removeAll { $0.id == source.id }
        savedSources.append(source)
        if remember {
            let secrets = SourceSecrets(password: password, m3uURL: m3uURL, m3uText: m3uText)
            if !secrets.isEmpty { KeychainStore.save(secrets, for: source.id) }
            transientSources.removeValue(forKey: source.id)
        } else {
            // Re-adding with "Remember" off must discard any older Keychain item.
            KeychainStore.delete(for: source.id)
            // Keep switching possible for this launch, but never on disk.
            transientSources[source.id] = TransientSourceData(
                password: password,
                m3uURL: m3uURL,
                m3uText: m3uText,
                playlist: playlist
            )
        }
        defaults.set(source.id, forKey: Key.activeSourceID)
        persistSources()
    }

    /// Reconnect to a previously saved source without going through the form.
    /// The catalogs are rebuilt by the same `install` path as a fresh login, so
    /// no state from the previous source can leak in.
    func connectToSavedSource(_ source: SavedSource) async {
        guard source.id != session?.sourceID else { return }
        guard !isLoggingIn else { return }

        loginError = nil
        // Switching must not change the user's auto-sign-in preference; the
        // login helpers set it from the "Remember" checkbox on their own.
        let previousStaySignedIn = staySignedIn
        let transient = transientSources[source.id]
        // Playlist decoding is async now; don't install a session for a source
        // the user has already navigated away from while it was in flight.
        let generation = sessionGeneration
        sourceKind = source.kind
        sourceName = source.name
        rememberPassword = source.remember

        switch source.kind {
        case .xtream:
            guard let server = source.server,
                  let username = source.username,
                  let password = source.password ?? transient?.password else {
                loginError = "This source's saved credentials are missing. Please add it again."
                return
            }
            self.server = server
            self.username = username
            self.password = password
            self.m3uURL = ""
            self.m3uText = ""
            await login()

        case .m3u:
            self.server = ""
            self.username = ""
            self.password = ""
            self.m3uURL = source.m3uURL ?? transient?.m3uURL ?? ""
            self.m3uText = source.m3uText ?? transient?.m3uText ?? ""
            let playlist: M3UPlaylist?
            if let inMemory = transient?.playlist {
                playlist = inMemory
            } else {
                playlist = await loadSavedM3UPlaylistAsync(for: source.id)
            }
            if let playlist {
                guard generation == sessionGeneration else { return }
                isLoggingIn = true
                defer { isLoggingIn = false }
                install(makeM3USession(from: playlist, name: source.name))
                await load(section, force: true)
            } else {
                await loginM3U(url: self.m3uURL, text: self.m3uText)
            }
        }

        staySignedIn = previousStaySignedIn
        if session?.sourceID == source.id {
            defaults.set(source.id, forKey: Key.activeSourceID)
        }
    }

    /// Rename a saved source. The active session's label changes with it.
    func renameSavedSource(_ source: SavedSource, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard let index = savedSources.firstIndex(where: { $0.id == source.id }) else { return }
        savedSources[index].name = name
        sourceName = name
        if var active = session, active.sourceID == source.id {
            active.username = name
            session = active
        }
        persistSources()
    }

    /// Forget one saved connection. If it was active, the next saved source is
    /// connected automatically; the user never lands on the login form while
    /// other sources are still available.
    func removeSavedSource(_ source: SavedSource) {
        let wasActive = session?.sourceID == source.id
        savedSources.removeAll { $0.id == source.id }
        transientSources.removeValue(forKey: source.id)
        KeychainStore.delete(for: source.id)
        try? FileManager.default.removeItem(at: m3uFileURL(for: source.id))
        CatalogCache.clear(account: source.id)
        TMDbCacheStore.remove(account: source.id)
        Task { await ArtworkLoader.shared.clear(scope: M3USource.fingerprint(source.id)) }
        persistSources()

        if wasActive {
            if let next = savedSources.first {
                Task { await connectToSavedSource(next) }
            } else {
                logout(clearSources: false)
            }
        } else if defaults.string(forKey: Key.activeSourceID) == source.id {
            defaults.set(savedSources.first?.id, forKey: Key.activeSourceID)
        }
    }

    /// Where a freshly connected source lands. Movies is what most people open
    /// first; M3U playlists carry Live TV only, so they keep the old landing.
    private func landingSection(for session: Session?) -> Section {
        guard let session, session.supportsVOD else { return .live }
        return .movies
    }

    /// Swap in a connected source and throw away everything derived from the
    /// previous one. Catalog state is scoped by `accountID`, so no stale rows
    /// can leak in after a source change.
    private func install(_ newSession: Session) {
        sessionGeneration += 1
        liveCatalogRevision += 1
        liveChannelsCache = nil
        session = newSession
        Task { await ArtworkLoader.shared.cancelPending() }
        // A playing stream or open detail page belongs to the previous source.
        playerItem = nil
        detailTarget = nil
        personTarget = nil
        livePreviewID = nil
        liveQueue = []
        section = landingSection(for: newSession)
        isGlobalSearchActive = false
        resetSearch()
        searchIndexCache.removeAll()
        globalSearchResultsCache.removeAll()
        browseGenreCache = nil
        categorySelection = [:]
        categoryCounts = [:]
        categories = [:]
        catalog = [:]
        errors = [:]
        catalogUpdatedAt = [:]
        loading = []
        itemsCache.removeAll()
        visibleItemCountCache.removeAll()
        suggestionsCache.removeAll()
        heroCache.removeAll()
        suggestionsRotation.removeAll()
        tmdbSeasons.removeAll()
        tmdbCertifications.removeAll()
        seasonTasks.removeAll()
        sourcePickerPresented = false
        sourcesViewPresented = false
        signOutConfirmationPresented = false
        accountMenuPresented = false
        sourceKindBeforePicker = nil
        categorySettingsSection = nil
        metadataTask?.cancel()
        metadataLookup = nil
        movieGenres = [:]
        genreRows = [:]
        genreItemsCache.removeAll()
        cancelCollectionWork()
        lastFocusedCollectionID = nil

        hiddenCategories = Self.loadHiddenCategories(for: catalogAccount)
        genresFileURL = Self.metadataFileURL(
            for: catalogAccount,
            in: yearsFileURL.deletingLastPathComponent()
        )
        loadMovieGenres()
        cancelHeroMetadataWork()
        heroMetadata = [:]
        heroMetadataFileURL = Self.heroMetadataFileURL(
            for: catalogAccount,
            in: genresFileURL.deletingLastPathComponent()
        )
        loadHeroMetadata()
    }

    /// `clearSources` is false only when the active saved source is removed and
    /// there are no other sources to connect; the list itself survives.
    func logout(clearSources: Bool = true) {
        let previousAccount = catalogAccount
        let currentSourceID = session?.sourceID
        sessionGeneration += 1
        liveCatalogRevision += 1
        liveChannelsCache = nil
        // In-memory credentials for "Remember off" sources die with the session.
        transientSources.removeAll()
        session = nil
        playerItem = nil
        detailTarget = nil
        personTarget = nil
        livePreviewID = nil
        liveQueue = []
        isGlobalSearchActive = false
        resetSearch()
        searchIndexCache.removeAll()
        globalSearchResultsCache.removeAll()
        browseGenreCache = nil
        categorySelection = [:]
        categoryCounts = [:]
        categories = [:]
        catalog = [:]
        catalogUpdatedAt = [:]
        metadataTask?.cancel()
        metadataLookup = nil
        movieGenres = [:]
        genreRows = [:]
        genreItemsCache.removeAll()
        cancelCollectionWork()
        lastFocusedCollectionID = nil
        loading = []
        errors = [:]
        itemsCache.removeAll()
        visibleItemCountCache.removeAll()
        suggestionsCache.removeAll()
        heroCache.removeAll()
        suggestionsRotation.removeAll()
        categorySettingsSection = nil
        sourcePickerPresented = false
        sourcesViewPresented = false
        sourceKindBeforePicker = nil
        hiddenCategories = [:]
        cancelHeroMetadataWork()
        heroMetadata = [:]
        if clearSources { try? FileManager.default.removeItem(at: heroMetadataFileURL) }
        defaults.removeObject(forKey: Key.movieMetadataPass(previousAccount))

        staySignedIn = false
        defaults.removeObject(forKey: Key.password)
        defaults.removeObject(forKey: Key.m3uURL)
        defaults.removeObject(forKey: Key.activeSourceID)
        if let currentSourceID {
            try? FileManager.default.removeItem(at: m3uFileURL(for: currentSourceID))
        }
        try? FileManager.default.removeItem(at: m3uFileURL)

        if clearSources {
            KeychainStore.deleteAll()
            for source in savedSources where source.kind == .m3u {
                try? FileManager.default.removeItem(at: m3uFileURL(for: source.id))
            }
            savedSources = []
            try? FileManager.default.removeItem(at: sourcesFileURL)
        }

        // Catalog and artwork files are account-scoped. Keep them for the next
        // sign-in; only deleting the source itself clears them.
        Task { await ArtworkLoader.shared.cancelPending() }
    }

    // MARK: Navigation

    /// M3U playlists describe live channels only; Movies and Series stay
    /// Xtream-only and are hidden from the sidebar for those sources.
    func supports(_ section: Section) -> Bool {
        section == .live || (session?.supportsVOD ?? true)
    }

    func select(_ section: Section) {
        guard supports(section) else { return }
        if isGlobalSearchActive {
            if self.section == section {
                isGlobalSearchActive = false
                resetSearch()
                detailTarget = nil
                personTarget = nil
                return
            }
            isGlobalSearchActive = false
        }
        guard self.section != section else { return }
        cancelHeroMetadataWork()
        // Entering a section again is a new visit: let For You reshuffle its
        // pool instead of restoring the previous shortlist. The first visit
        // starts at zero so the opening shelf still leads with its best picks.
        if suggestionsRotation[section] == nil {
            suggestionsRotation[section] = 0
        } else {
            suggestionsRotation[section, default: 0] &+= 1
        }
        suggestionsCache.removeValue(forKey: section)
        heroCache.removeValue(forKey: section)
        self.section = section
        searchText = ""
        detailTarget = nil
        personTarget = nil
        // Sections open on their provider folders.
        categorySelection.removeValue(forKey: section)
        resetLivePreview()
        if catalog[section] == nil && errors[section] == nil {
            loading.insert(section)
            Task { await load(section, loadingPreinserted: true) }
        }
    }

    /// Open a provider folder.
    func openCategory(_ id: String) {
        isGlobalSearchActive = false
        categorySelection[section] = .category(id)
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
        resetLivePreview()
    }

    /// Show every item in the section, ignoring folders.
    func showAllItems() {
        isGlobalSearchActive = false
        categorySelection[section] = .all
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
        resetLivePreview()
    }

    /// Back to the folder grid.
    func backToCategories() {
        isGlobalSearchActive = false
        categorySelection.removeValue(forKey: section)
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
        resetLivePreview()
    }

    func showFavorites() {
        isGlobalSearchActive = false
        categorySelection[section] = .favorites
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
        resetLivePreview()
    }

    /// A different channel list means a different preview channel: drop the
    /// explicit choice so the pane falls back to the list's first row.
    private func resetLivePreview() {
        if section == .live { livePreviewID = nil }
    }

    func showContinueWatching() {
        isGlobalSearchActive = false
        categorySelection[section] = .continueWatching
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
    }

    func showSuggested() {
        isGlobalSearchActive = false
        categorySelection[section] = .suggested
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
    }

    /// Open the dedicated cross-library search pane. Both VOD catalogs are
    /// needed, so kick off any missing loads and focus the field.
    func showGlobalSearch() {
        if isGlobalSearchActive {
            // Returning from a title opened out of search: drop the detail page
            // first, then put the cursor back in the field.
            detailTarget = nil
            personTarget = nil
            focusSearchRequest += 1
            return
        }
        cancelHeroMetadataWork()
        isGlobalSearchActive = true
        detailTarget = nil
        personTarget = nil
        resetSearch()
        resetLivePreview()
        for section in [Section.movies, .series] where supports(section) {
            if catalog[section] == nil, errors[section] == nil, !loading.contains(section) {
                Task { await load(section) }
            }
        }
        focusSearchRequest += 1
    }

    /// Open a genre from the search pane's Browse grid, switching into the
    /// library that owns it.
    func showGenre(_ key: String, in section: Section) {
        guard section != .live, supports(section) else { return }
        isGlobalSearchActive = false
        if self.section != section { select(section) }
        categorySelection[section] = .genre(key)
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
        resetLivePreview()
    }

    /// Remember the collection the user was on so returning from its detail
    /// view can put both focus and scroll back where they left off.
    func rememberCollectionFocus(_ id: String?) {
        guard let id else { return }
        lastFocusedCollectionID = id
    }

    /// Movies-only collection view. Without a key it opens the TMDb settings
    /// tab instead of showing an empty feature.
    func showCollections() {
        isGlobalSearchActive = false
        guard supports(.movies) else { return }
        guard hasTMDbKey else {
            openSources(tab: .tmdb)
            return
        }
        // Coming back from a detail view reuses the remembered card; entering
        // Collections from elsewhere starts at the top as before.
        if !isViewingCollectionDetail { lastFocusedCollectionID = nil }
        // `select` already schedules the first movie load. Doing it here as
        // well could issue two panel requests before either sets `loading`.
        if section != .movies { select(.movies) }
        categorySelection[.movies] = .collections
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
    }

    func openCollection(_ id: String) {
        isGlobalSearchActive = false
        guard section == .movies else { return }
        lastFocusedCollectionID = id
        categorySelection[.movies] = .collection(id)
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
    }

    /// Movies-only cast browser, built from the same TMDb cache as collections.
    /// Opens one actor's titles from the inline details cast row.
    func openPerson(id: Int, name: String? = nil) {
        guard let person = castIndex.person(withID: id) ?? name.map({
            CastIndex.Person(id: id, name: $0, titleRefs: [], profilePath: nil)
        }) else { return }
        personTarget = PersonTarget(id: id, name: person.name)
    }

    /// Back from collection drill-in goes to the collection list.
    func goBack() {
        if section == .movies, case .collection = categorySelection[.movies] {
            showCollections()
        } else {
            backToCategories()
        }
    }

    /// Open the full poster grid for one provider-derived genre.
    func showGenre(_ key: String) {
        isGlobalSearchActive = false
        categorySelection[section] = .genre(key)
        itemsCache.removeAll()
        searchText = ""
        detailTarget = nil
        personTarget = nil
        resetLivePreview()
    }

    func selection(for section: Section) -> CategorySelection? {
        categorySelection[section]
    }

    func isCategoryOverview(_ section: Section) -> Bool {
        categorySelection[section] == nil
    }

    /// Sections with at least one populated provider folder.
    func hasFolders(_ section: Section) -> Bool {
        !(categories[section] ?? []).isEmpty
    }

    func selectedCategoryID(for section: Section) -> String? {
        if case .category(let id) = categorySelection[section] { return id }
        return nil
    }

    /// Title for the content header: the folder name, or nil in the overview.
    func browsingTitle(for section: Section) -> String? {
        switch categorySelection[section] {
        case .none:
            return nil
        case .all:
            return "All \(section.shortTitle.lowercased())"
        case .category(let id):
            return categoryName(for: id, in: section) ?? "Category"
        case .favorites:
            return "Favorites"
        case .continueWatching:
            return "Continue Watching"
        case .suggested:
            return "For You"
        case .genre(let key):
            return genreRows[section]?.first { $0.id == key }?.name
                ?? GenreCatalog.displayName(for: key)
        case .collections:
            return "Movie Collections"
        case .collection(let id):
            return collections.first { $0.id == id }?.name ?? "Collection"
        }
    }

    /// True while either level of the optional collections view is open.
    var isBrowsingCollections: Bool {
        guard section == .movies else { return false }
        switch categorySelection[.movies] {
        case .collections, .collection: return true
        default: return false
        }
    }

    /// True while the inline details page is active.
    var isShowingDetailPage: Bool { detailTarget != nil }

    /// Only the drilled-down movie grid shows release-year badges and keeps
    /// TMDb's chronological order; the collection list has its own ordering.
    var isViewingCollectionDetail: Bool {
        guard section == .movies else { return false }
        if case .collection = categorySelection[.movies] { return true }
        return false
    }

    var viewedCollectionID: String? {
        guard section == .movies, case .collection(let id) = categorySelection[.movies] else {
            return nil
        }
        return id
    }

    func categoryCount(for id: String, in section: Section) -> Int {
        categoryCounts[section]?[id] ?? 0
    }

    func favoriteCount(for section: Section) -> Int {
        LibraryStore.shared.favorites(for: section)
            .map(\.catalogItem)
            .filter { isItemVisible($0, in: section) }
            .count
    }

    func resumeCount(for section: Section) -> Int {
        LibraryStore.shared.resumeEntries(for: section)
            .map(\.catalogItem)
            .filter { isItemVisible($0, in: section) }
            .count
    }

    func suggestionCount(for section: Section) -> Int {
        suggestions(for: section).count
    }

    /// Genre-based picks from the whole visible library. Favorites and finished
    /// titles teach us which genres the user likes. Picks stay relevant, but are
    /// diversified and rotate between visits to the section.
    func suggestions(for section: Section) -> [CatalogItem] {
        let library = LibraryStore.shared
        let all = catalog[section] ?? []
        guard !all.isEmpty else { return [] }

        let signature = suggestionsSignature(for: section, library: library)
        if let cached = suggestionsCache[section], cached.signature == signature {
            return cached.items
        }

        let favorites = library.favorites(for: section)
        let watched = library.watched(for: section)
        let excludedIDs = Set(favorites.map(\.itemID) + watched.map(\.itemID))
        let visible = all.filter { isItemVisible($0, in: section) }

        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rotation = suggestionsRotation[section, default: 0]

        func stableJitter(_ id: String) -> Double {
            var hash: UInt64 = 1469598103934665603
            hash ^= suggestionsSessionSeed
            hash &*= 1099511628211
            hash ^= rotation
            hash &*= 1099511628211
            for byte in id.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1099511628211
            }
            return Double(hash % 10_000) / 10_000.0
        }

        var taste: [String: Int] = [:]
        for favorite in favorites {
            let item = byID[favorite.itemID] ?? favorite.catalogItem
            for key in genres(for: item, in: section) { taste[key, default: 0] += 3 }
        }
        for entry in watched.suffix(80) {
            let item = byID[entry.itemID] ?? entry.catalogItem
            for key in genres(for: item, in: section) { taste[key, default: 0] += 1 }
        }
        let maxTaste = max(taste.values.max() ?? 1, 1)

        struct ScoredPick {
            let item: CatalogItem
            let score: Double
            let primaryGenre: String
        }

        var picks: [CatalogItem] = []
        if taste.isEmpty {
            let categories = library.favoriteCategories(for: section)
                .filter { isCategoryVisible($0, in: section) }
            let pool = visible.filter { item in
                guard !excludedIDs.contains(item.id) else { return false }
                guard let category = item.categoryID else { return false }
                return categories.contains(category)
            }
            let ranked = pool.map { item in
                ScoredPick(
                    item: item,
                    score: (item.rating ?? 0) * 0.08 + stableJitter(item.id),
                    primaryGenre: item.categoryID ?? "other"
                )
            }.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.id < rhs.item.id
            }
            picks = diversifiedSuggestions(from: ranked.map { ($0.item, $0.score, $0.primaryGenre) }, limit: 60)
        } else {
            let ranked = visible.compactMap { item -> ScoredPick? in
                guard !excludedIDs.contains(item.id) else { return nil }
                let itemGenres = genres(for: item, in: section)
                let genreScore = itemGenres.reduce(0) { $0 + (taste[$1] ?? 0) }
                guard genreScore > 0 else { return nil }

                let primaryGenre = itemGenres.max { (taste[$0] ?? 0) < (taste[$1] ?? 0) } ?? itemGenres[0]
                let normalizedGenre = Double(genreScore) / Double(maxTaste * max(itemGenres.count, 1))
                let rating = min(max((item.rating ?? 0) / 10.0, 0), 1)
                let recency: Double
                if let added = item.addedAt {
                    let ageDays = max(0, Date().timeIntervalSince1970 - added) / 86_400
                    recency = max(0, 1 - (ageDays / 365))
                } else {
                    recency = 0
                }
                let yearBonus = item.year.map { max(0, min(1, Double($0 - 1990) / 35.0)) } ?? 0
                let score = normalizedGenre * 10
                    + rating * 1.25
                    + recency * 0.75
                    + yearBonus * 0.25
                    + stableJitter(item.id) * 1.4

                return ScoredPick(item: item, score: score, primaryGenre: primaryGenre)
            }.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.id < rhs.item.id
            }

            let shortlist = Array(ranked.prefix(min(180, max(60, ranked.count / 3))))
            picks = diversifiedSuggestions(from: shortlist.map { ($0.item, $0.score, $0.primaryGenre) }, limit: 60)
        }

        // The shortlist changes with the visit seed above, but keep the hero
        // visibly fresh even when the same titles survive the rescore. A
        // visit-specific offset moves a different group of picks to the front.
        if picks.count > 1 {
            let count = UInt64(picks.count)
            var step: UInt64 = 13
            while step % count == 0 { step &+= 1 }
            let offset = Int((rotation &* step) % count)
            if offset > 0 {
                picks = Array(picks[offset...]) + Array(picks[..<offset])
            }
        }

        suggestionsCache[section] = (signature, picks)
        return picks
    }

    /// Hero shelf source: the whole visible library, not the taste shortlist.
    /// A per-visit deterministic shuffle keeps the opening frame fresh while
    /// staying stable for every render until the section is entered again.
    func heroPicks(for section: Section, limit: Int = 8) -> [CatalogItem] {
        let all = catalog[section] ?? []
        guard !all.isEmpty else { return [] }

        let rotation = suggestionsRotation[section, default: 0]
        let hidden = (hiddenCategories[section] ?? []).sorted().map { String($0) }.joined(separator: ",")
        let stamp = catalogUpdatedAt[section]?.timeIntervalSince1970 ?? 0
        let signature = "\(stamp)|\(sortOrder(for: section).rawValue)|\(hidden)|\(suggestionsSessionSeed)|\(rotation)|\(all.count)"
        if let cached = heroCache[section], cached.signature == signature {
            return cached.items
        }

        let seed = suggestionsSessionSeed &* 31 &+ rotation &* 1_000_003
        func stableOrder(_ id: String) -> UInt64 {
            var hash = seed
            hash ^= 1469598103934665603
            hash &*= 1099511628211
            for byte in id.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1099511628211
            }
            return hash
        }

        let shuffled = all
            .filter { isItemVisible($0, in: section) }
            .sorted { lhs, rhs in
                let left = stableOrder(lhs.id)
                let right = stableOrder(rhs.id)
                if left != right { return left < right }
                return lhs.id < rhs.id
            }

        let picks = Array(shuffled.prefix(limit))
        heroCache[section] = (signature, picks)
        return picks
    }

    private func diversifiedSuggestions(from ranked: [(item: CatalogItem, score: Double, primaryGenre: String)], limit: Int) -> [CatalogItem] {
        var remaining = ranked.map { (item: $0.item, score: $0.score, primaryGenre: $0.primaryGenre) }
        var result: [CatalogItem] = []
        var genreCounts: [String: Int] = [:]
        let genreCap = 12

        while result.count < limit && !remaining.isEmpty {
            var bestIndex: Int?
            var bestScore = -Double.infinity
            for index in remaining.indices {
                let candidate = remaining[index]
                let repeats = genreCounts[candidate.primaryGenre, default: 0]
                let penalty = Double(repeats) * 1.35 + (repeats >= genreCap ? 100 : 0)
                let adjusted = candidate.score - penalty
                if adjusted > bestScore {
                    bestScore = adjusted
                    bestIndex = index
                }
            }
            guard let chosen = bestIndex else { break }
            let pick = remaining.remove(at: chosen)
            result.append(pick.item)
            genreCounts[pick.primaryGenre, default: 0] += 1
        }

        return result
    }

    private func suggestionsSignature(for section: Section, library: LibraryStore) -> String {
        let stamp = catalogUpdatedAt[section]?.timeIntervalSince1970 ?? 0
        let hidden = (hiddenCategories[section] ?? []).sorted().map { String($0) }.joined(separator: ",")
        let favorites = library.favorites(for: section).map(\.id).joined(separator: ",")
        let watched = library.watched(for: section).map(\.id).joined(separator: ",")
        let genreStamp = section == .movies ? "\(movieGenres.count)" : "0"
        let rotation = suggestionsRotation[section, default: 0]
        return "\(stamp)|\(sortOrder(for: section).rawValue)|\(hidden)|\(genreStamp)|\(favorites)|\(watched)|\(suggestionsSessionSeed)|\(rotation)"
    }

    /// Provider folder for a catalog title, used when a favorite is toggled from
    /// the player rather than from a card.
    func catalogCategoryID(kind: CatalogItem.Kind, itemID: String) -> String? {
        let section: Section
        switch kind {
        case .live: section = .live
        case .movie: section = .movies
        case .series: section = .series
        }
        return catalog[section]?.first { $0.id == itemID }?.categoryID
    }

    /// Titles from one provider folder, independent of the current selection.
    /// The recommendation feed on a section's landing page uses it to build a
    /// row per genre without disturbing the folder the user is browsing.
    func items(inCategory id: String, for section: Section, limit: Int = 24) -> [CatalogItem] {
        guard isCategoryVisible(id, in: section) else { return [] }
        // One shelf per folder on the landing page: without a cache each
        // visible row rescanned and resorted the whole catalog on every render.
        let cacheKey = "category:\(section.rawValue)|\(id)|\(sortOrder(for: section).rawValue)|\(limit)"
        if let cached = genreItemsCache[cacheKey] { return cached }
        let all = catalog[section] ?? []
        let result: [CatalogItem]
        if id == Self.uncategorizedID {
            result = all.filter { Self.isUncategorized($0) }
        } else {
            result = all.filter { $0.categoryID == id }
        }
        let ordered = Array(sorted(result, for: section).prefix(limit))
        if genreItemsCache.count > 40 { genreItemsCache.removeAll() }
        genreItemsCache[cacheKey] = ordered
        return ordered
    }

    /// Stable genre buckets for one title. Movies read the cached detail
    /// metadata; series already ship the genre in their listing row.
    func genres(for item: CatalogItem, in section: Section) -> [String] {
        var seen = Set<String>()
        return rawGenres(for: item, in: section).compactMap { value in
            guard let key = GenreCatalog.key(for: value), seen.insert(key).inserted else { return nil }
            return key
        }
    }

    private func rawGenres(for item: CatalogItem, in section: Section) -> [String] {
        switch section {
        case .movies:
            return GenreCatalog.parse(movieGenres[item.id] ?? item.subtitle)
        case .series:
            return GenreCatalog.parse(item.subtitle)
        case .live:
            return []
        }
    }

    /// Titles from one genre, with hidden provider folders removed.
    func items(inGenre key: String, for section: Section, limit: Int = 24) -> [CatalogItem] {
        guard section != .live else { return [] }
        let cacheKey = "\(section.rawValue)|\(key)|\(sortOrder(for: section).rawValue)|\(limit)"
        if let cached = genreItemsCache[cacheKey] { return cached }
        let matches = (catalog[section] ?? []).filter { item in
            isItemVisible(item, in: section) && genres(for: item, in: section).contains(key)
        }
        let result = Array(sorted(matches, for: section).prefix(limit))
        if genreItemsCache.count > 40 { genreItemsCache.removeAll() }
        genreItemsCache[cacheKey] = result
        return result
    }

    func genreCount(for key: String, in section: Section) -> Int {
        genreRows[section]?.first { $0.id == key }?.count ?? 0
    }

    func genres(for section: Section) -> [GenreRowData] {
        genreRows[section] ?? []
    }

    /// Search pane Browse tiles. Built once per catalog/genre rebuild, so
    /// opening Search does not rescan every genre over the whole library.
    func browseGenres() -> [BrowseGenreTile] {
        if let cached = browseGenreCache { return cached }

        var order: [String] = []
        var names: [String: String] = [:]
        var movieCounts: [String: Int] = [:]
        var seriesCounts: [String: Int] = [:]

        for section in [Section.movies, .series] {
            for row in genres(for: section) {
                if names[row.id] == nil {
                    names[row.id] = row.name
                    order.append(row.id)
                }
                if section == .movies {
                    movieCounts[row.id, default: 0] += row.count
                } else {
                    seriesCounts[row.id, default: 0] += row.count
                }
            }
        }

        let tiles = order.map { id -> BrowseGenreTile in
            let movies = movieCounts[id, default: 0]
            let series = seriesCounts[id, default: 0]
            let preferred: Section = movies >= series ? .movies : .series
            return BrowseGenreTile(
                id: id,
                name: names[id] ?? id,
                section: preferred,
                count: movies + series,
                image: genrePreviewArtwork(for: id, preferred: preferred)
            )
        }
        browseGenreCache = tiles
        return tiles
    }

    /// First title with artwork in the genre. Scans unsorted and stops early:
    /// the Browse grid only needs a recognisable poster, not a ranked slice.
    private func genrePreviewArtwork(for key: String, preferred: Section) -> URL? {
        let fallback: Section = preferred == .movies ? .series : .movies
        for candidate in [preferred, fallback] {
            for item in catalog[candidate] ?? [] where item.image != nil {
                guard isItemVisible(item, in: candidate) else { continue }
                if genres(for: item, in: candidate).contains(key) {
                    return item.image
                }
            }
        }
        return nil
    }

    /// Rebuilds the genre shelves from the current catalog. This is cheap
    /// enough to run when a batch of movie details arrives — it only walks the
    /// two VOD catalogs and the small hidden-folder set.
    private func rebuildGenreRows() {
        genreItemsCache.removeAll()
        browseGenreCache = nil
        var next: [Section: [GenreRowData]] = [:]
        for section in [Section.movies, .series] {
            // `GenreCatalog.key(for:)` folds each string and scans every genre
            // definition. Doing that once per title (20k+) dominated this pass.
            // Count the raw strings first — there are only a few dozen distinct
            // values — then normalise each one exactly once. `rawOrder` keeps
            // first-seen order so the chosen display name stays deterministic.
            var rawCounts: [String: Int] = [:]
            var rawOrder: [String] = []
            let movieGenresByID = section == .movies ? movieGenres : [:]
            for item in catalog[section] ?? [] {
                guard isItemVisible(item, in: section) else { continue }
                let raws = section == .movies
                    ? GenreCatalog.parse(movieGenresByID[item.id] ?? item.subtitle)
                    : GenreCatalog.parse(item.subtitle)
                for raw in raws {
                    if rawCounts[raw] == nil { rawOrder.append(raw) }
                    rawCounts[raw, default: 0] += 1
                }
            }
            var counts: [String: Int] = [:]
            var labels: [String: String] = [:]
            for raw in rawOrder {
                guard let key = GenreCatalog.key(for: raw) else { continue }
                counts[key, default: 0] += rawCounts[raw] ?? 0
                if labels[key] == nil {
                    labels[key] = GenreCatalog.displayName(for: key, raw: raw)
                }
            }
            // A genre with two titles is noise, especially while the movie
            // detail pass is still working through the catalog.
            let ranked = counts
                .filter { $0.value >= 3 }
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value > rhs.value }
                    return lhs.key < rhs.key
                }
                .prefix(10)
            next[section] = ranked.map {
                GenreRowData(id: $0.key, name: labels[$0.key] ?? $0.key, count: $0.value)
            }
        }
        genreRows = next
        // Fold the titles now, while the catalog pass is already running, so
        // the first keystroke in Search is a pure scan. The signature check
        // makes this a no-op on later metadata batches.
        for section in [Section.movies, .series] {
            _ = searchIndex(for: section)
        }
    }

    func clearFilters() {
        searchText = ""
        categorySelection.removeValue(forKey: section)
    }

    func reloadCurrentSection() {
        reload(section)
    }

    func reload(_ section: Section) {
        Task { await load(section, force: true) }
    }

    // MARK: Loading

    func load(_ section: Section, force: Bool = false, loadingPreinserted: Bool = false) async {
        let generation = sessionGeneration
        guard let session else {
            if loadingPreinserted, generation == sessionGeneration { loading.remove(section) }
            return
        }
        guard loadingPreinserted || !loading.contains(section) else { return }
        if !force, catalog[section] != nil {
            if loadingPreinserted, generation == sessionGeneration { loading.remove(section) }
            return
        }

        if !loadingPreinserted { loading.insert(section) }
        errors[section] = nil
        // A stale request must not clear the new source's in-flight flag.
        // Placed before any await so a disk-cache hit or early return never
        // leaves the section stuck in the loading state.
        defer {
            if generation == sessionGeneration { loading.remove(section) }
        }

        // First visit in this run: put the saved listing on screen straight
        // away. It is only refetched once it ages past the section's lifetime,
        // which keeps a relaunch from pulling ~22 MB of listings again.
        if !force, catalog[section] == nil, let savedAt = await restoreCatalog(section),
           Date().timeIntervalSince(savedAt) < catalogLifetime(section) {
            return
        }

        // Don't compete with a detail pass for the panel's single connection
        // while a fresh catalog is being downloaded.
        if section == .movies {
            metadataTask?.cancel()
            metadataLookup = nil
        }
        cancelHeroMetadataWork()

        do {
            // Raw provider payloads. Listing arrays are large, so normalising
            // them (URLs, dates, trailers, folder counts) happens in one
            // detached pass below instead of on the main actor.
            enum Payload: Sendable {
                case m3u([M3UChannel], [Category])
                case live([LiveStream], [Category])
                case movies([VODStream], [Category])
                case series([SeriesItem], [Category])
                case empty
            }
            let baseURL = session.baseURL
            let payload: Payload
            switch section {
            case .live:
                if let playlist = session.m3uPlaylist {
                    // M3U already contains the final URLs and group names.
                    // Prefix ids so they can't collide with Xtream's numeric
                    // stream ids in favorites or hidden-folder settings.
                    let groups = playlist.groups.map { Category(id: "m3u:\($0)", name: $0) }
                    payload = .m3u(playlist.channels, groups)
                } else if let api = session.api {
                    async let categoriesTask = api.liveCategories()
                    async let streamsTask = api.liveStreams()
                    let (cats, streams) = try await (categoriesTask, streamsTask)
                    payload = .live(streams, cats)
                } else {
                    throw APIError.auth("No source is connected.")
                }

            case .movies:
                guard let api = session.api else {
                    payload = .empty
                    break
                }
                async let categoriesTask = api.vodCategories()
                async let streamsTask = api.vodStreams()
                let (cats, streams) = try await (categoriesTask, streamsTask)
                payload = .movies(streams, cats)

            case .series:
                guard let api = session.api else {
                    payload = .empty
                    break
                }
                async let categoriesTask = api.seriesCategories()
                async let streamsTask = api.seriesList()
                let (cats, list) = try await (categoriesTask, streamsTask)
                payload = .series(list, cats)
            }
            guard generation == sessionGeneration else { return }

            let normalized = await Task.detached(priority: .utility) {
                () -> (items: [CatalogItem], categories: [Category], counts: [String: Int]) in
                let items: [CatalogItem]
                let providerCategories: [Category]
                switch payload {
                case .m3u(let channels, let cats):
                    items = Self.normalizedItems(channels)
                    providerCategories = cats
                case .live(let streams, let cats):
                    items = Self.normalizedItems(streams, baseURL: baseURL)
                    providerCategories = cats
                case .movies(let streams, let cats):
                    items = Self.normalizedItems(streams, baseURL: baseURL)
                    providerCategories = cats
                case .series(let list, let cats):
                    items = Self.normalizedItems(list, baseURL: baseURL)
                    providerCategories = cats
                case .empty:
                    items = []
                    providerCategories = []
                }
                // Drop empty folders and fold category-less rows into one.
                let organized = Self.organizedCategories(providerCategories, items: items)
                return (items, organized.categories, organized.counts)
            }.value

            guard generation == sessionGeneration else { return }
            catalog[section] = normalized.items
            categories[section] = normalized.categories
            categoryCounts[section] = normalized.counts

            let filled = normalized.categories
            let counts = normalized.counts

            let fetchedAt = Date()
            catalogUpdatedAt[section] = fetchedAt
            CatalogCache.save(
                CatalogSnapshot(
                    account: catalogAccount,
                    savedAt: fetchedAt,
                    categories: filled,
                    counts: counts,
                    items: catalog[section] ?? []
                ),
                for: section
            )

            if section == .live { liveCatalogRevision += 1 }

            // A folder can disappear after a reload, or be hidden in settings;
            // don't strand the user in it.
            if case .category(let id) = categorySelection[section],
               !filled.contains(where: { $0.id == id }) || !isCategoryVisible(id, in: section) {
                categorySelection.removeValue(forKey: section)
            }

            itemsCache.removeAll()
            visibleItemCountCache.removeValue(forKey: section)
            rebuildGenreRows()
            if section == .movies {
                rebuildCastIndex()
                rebuildCollections()
            }
            if section == .movies || section == .series { scheduleTMDbArtworkRefreshIfNeeded() }
        } catch {
            guard generation == sessionGeneration else { return }
            // A saved listing is still usable (playback goes straight to the
            // panel), so only report the failure when there is nothing to show.
            if catalog[section] == nil {
                errors[section] = message(for: error)
            }
        }
    }

    // MARK: Catalog cache

    /// Filename-safe scope for cached artwork. Public images are shared per
    /// source, never merged across providers, and signing out leaves them in
    /// place so the next sign-in has artwork offline from the first frame.
    private var artworkScopeCache: String?
    var artworkCacheScope: String {
        if let scope = artworkScopeCache { return scope }
        let scope = M3USource.fingerprint(catalogAccount)
        artworkScopeCache = scope
        return scope
    }

    /// Identifies whose cached catalog and folder preferences these are. Kept
    /// identical to the old `server|username` value for Xtream so existing data
    /// survives the source abstraction. The value is read from every artwork
    /// cell, so compute it once per session instead of re-decoding a playlist
    /// for each card.
    private var catalogAccount: String {
        if let accountCache, accountCacheGeneration == sessionGeneration { return accountCache }
        let account = resolvedCatalogAccount()
        accountCache = account
        accountCacheGeneration = sessionGeneration
        artworkScopeCache = nil
        return account
    }

    private var accountCache: String?
    private var accountCacheGeneration = -1

    private func resolvedCatalogAccount() -> String {
        if let session { return session.accountID }
        let activeID = defaults.string(forKey: Key.activeSourceID)
        if let source = savedSources.first(where: { $0.id == activeID }) ?? savedSources.first {
            return source.id
        }
        if sourceKind == .m3u,
           let playlist = loadSavedM3UPlaylist() {
            return playlist.sourceID
        }
        let host = server.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(host)|\(user)"
    }

    /// How long a saved listing stays current. Live lists churn as matches come
    /// and go; a VOD catalog changes slowly, so a weekly refresh is plenty.
    private func catalogLifetime(_ section: Section) -> TimeInterval {
        switch section {
        case .live: return 12 * 60 * 60
        // VOD lists are large (18 MB together) and change slowly. Reload is
        // always available for an explicit refresh; a normal relaunch should
        // not pull every list again and restart the metadata pass.
        case .movies, .series: return 7 * 24 * 60 * 60
        }
    }

    /// Loads a section's disk copy into memory and returns when it was written.
    /// Decoding a 4–11 MB snapshot is off-main work: doing it on the main actor
    /// froze the UI on every launch and source switch.
    private func restoreCatalog(_ section: Section) async -> Date? {
        let account = catalogAccount
        let generation = sessionGeneration
        let snapshot = await Task.detached(priority: .utility) {
            CatalogCache.load(section, account: account)
        }.value
        guard generation == sessionGeneration, let snapshot else { return nil }
        liveCatalogRevision += 1
        catalog[section] = snapshot.items
        categories[section] = snapshot.categories
        categoryCounts[section] = snapshot.counts
        catalogUpdatedAt[section] = snapshot.savedAt
        itemsCache.removeAll()
        visibleItemCountCache.removeValue(forKey: section)
        rebuildGenreRows()
        if section == .movies {
            rebuildCastIndex()
            rebuildCollections()
        }
        return snapshot.savedAt
    }

    // MARK: Queries

    /// Every folder the provider returned, including hidden ones. The settings
    /// sheet needs this; the browsing UI uses `categoryList` instead.
    func allCategories(for section: Section) -> [Category] {
        categories[section] ?? []
    }

    func categoryList(for section: Section) -> [Category] {
        let hidden = hiddenCategories[section] ?? []
        guard !hidden.isEmpty else { return allCategories(for: section) }
        return allCategories(for: section).filter { !hidden.contains($0.id) }
    }

    func isCategoryVisible(_ id: String, in section: Section) -> Bool {
        !(hiddenCategories[section]?.contains(id) ?? false)
    }

    /// Hidden folders disappear everywhere: the sidebar, the recommendation
    /// feed, search, favorites and Continue Watching.
    func isItemVisible(_ item: CatalogItem, in section: Section) -> Bool {
        let hidden = hiddenCategories[section] ?? []
        guard !hidden.isEmpty else { return true }
        if Self.isUncategorized(item) { return !hidden.contains(Self.uncategorizedID) }
        guard let id = item.categoryID, !id.isEmpty, id != "0" else { return true }
        return !hidden.contains(id)
    }

    /// Show or hide one provider folder. The choice is persisted and the sheet
    /// updates immediately.
    func setCategory(_ id: String, visible: Bool, in section: Section) {
        var hidden = hiddenCategories[section] ?? []
        if visible {
            hidden.remove(id)
        } else {
            hidden.insert(id)
        }
        applyHiddenCategories(hidden, in: section)
    }

    func showAllCategories(in section: Section) {
        applyHiddenCategories([], in: section)
    }

    func hideAllCategories(in section: Section) {
        applyHiddenCategories(Set(allCategories(for: section).map(\.id)), in: section)
    }

    func hiddenCategoryCount(for section: Section) -> Int {
        hiddenCategories[section]?.count ?? 0
    }

    private func applyHiddenCategories(_ hidden: Set<String>, in section: Section) {
        guard hiddenCategories[section] != hidden else { return }
        hiddenCategories[section] = hidden
        hiddenCategoriesRevision += 1
        defaults.set(hidden.sorted(), forKey: Key.hiddenCategories(section, account: catalogAccount))
        visibleItemCountCache.removeValue(forKey: section)
        itemsCache.removeAll()
        rebuildGenreRows()
        // A folder that was open when it got hidden goes back to the overview.
        if case .category(let selected) = categorySelection[section], hidden.contains(selected) {
            categorySelection.removeValue(forKey: section)
        }
        // Collection/cast membership are filtered views of the catalogs, so
        // hiding a folder must remove titles immediately.
        if hasTMDbKey {
            rebuildCollections()
            if section == .movies || section == .series { rebuildCastIndex() }
        }
    }

    func isLoading(_ section: Section) -> Bool {
        loading.contains(section)
    }

    func error(for section: Section) -> String? {
        errors[section]
    }

    func itemCount(for section: Section) -> Int {
        if let cached = visibleItemCountCache[section] { return cached }
        let hidden = hiddenCategories[section] ?? []
        let count: Int
        if hidden.isEmpty {
            count = catalog[section]?.count ?? 0
        } else {
            count = (catalog[section] ?? []).reduce(0) { total, item in
                total + (isItemVisible(item, in: section) ? 1 : 0)
            }
        }
        visibleItemCountCache[section] = count
        return count
    }

    func items(for section: Section) -> [CatalogItem] {
        // Every one of these selections is read by the grid, the sidebar count
        // and the top bar on the same render pass. Cache them all — library
        // changes already clear `itemsCache` via `libraryObserver`.
        let key = cacheKey(for: section)
        if let cached = itemsCache[key] { return cached }

        let query = activeSearchQuery
        let actorIDs = (section == .movies || section == .series)
            ? castIndex.itemIDs(matching: query, kind: section == .movies ? .movie : .series)
            : []
        let matchesQuery: (CatalogItem) -> Bool = { item in
            query.isEmpty
                || item.title.lowercased().contains(query)
                || actorIDs.contains(item.id)
        }

        let result: [CatalogItem]
        switch categorySelection[section] {
        case .favorites:
            result = LibraryStore.shared.favorites(for: section)
                .map(\.catalogItem)
                .filter { isItemVisible($0, in: section) && matchesQuery($0) }
        case .continueWatching:
            result = LibraryStore.shared.resumeEntries(for: section)
                .map(\.catalogItem)
                .filter { isItemVisible($0, in: section) && matchesQuery($0) }
        case .suggested:
            result = suggestions(for: section).filter(matchesQuery)
        case .genre(let genreKey):
            result = items(inGenre: genreKey, for: section, limit: Int.max)
                .filter(matchesQuery)
        case .collections:
            result = []
        case .collection(let id):
            result = collectionItems(for: id)
        default:
            let all = catalog[section] ?? []
            switch categorySelection[section] {
            case .none:
                // Folder overview shows folders, unless the user is searching.
                // If the panel shipped no categories, fall back to a flat list.
                if !query.isEmpty {
                    result = all.filter(matchesQuery)
                } else {
                    result = hasFolders(section) ? [] : all
                }
            case .all:
                result = all.filter(matchesQuery)
            case .category(let id):
                if id == Self.uncategorizedID {
                    result = all.filter { Self.isUncategorized($0) && matchesQuery($0) }
                } else {
                    result = all.filter { $0.categoryID == id && matchesQuery($0) }
                }
            case .favorites, .continueWatching, .suggested, .genre, .collections, .collection:
                result = []
            }
        }

        if itemsCache.count > 12 { itemsCache.removeAll() }
        // Favorites and progress carry their own meaningful order.
        let ordered = supportsSorting(section)
            ? sorted(visibleOnly(result, in: section), for: section)
            : result
        itemsCache[key] = ordered
        return ordered
    }

    /// Drops titles that belong to a hidden provider folder.
    private func visibleOnly(_ items: [CatalogItem], in section: Section) -> [CatalogItem] {
        guard let hidden = hiddenCategories[section], !hidden.isEmpty else { return items }
        return items.filter { isItemVisible($0, in: section) }
    }

    /// Lower-cased, visibility-filtered titles for one section. Rebuilt only
    /// when the catalog or hidden-folder set changes, so a keystroke is a
    /// string scan instead of 20k `lowercased()` calls plus folder checks.
    private func searchIndex(for section: Section) -> [SearchIndexEntry] {
        let stamp = catalogUpdatedAt[section]?.timeIntervalSince1970 ?? 0
        let signature = "\(catalog[section]?.count ?? 0)|\(stamp)|\(hiddenCategoriesRevision)"
        if let cached = searchIndexCache[section], cached.signature == signature {
            return cached.entries
        }
        let entries = (catalog[section] ?? []).compactMap { item -> SearchIndexEntry? in
            guard isItemVisible(item, in: section) else { return nil }
            return SearchIndexEntry(item: item, title: item.title.lowercased())
        }
        searchIndexCache[section] = (signature, entries)
        return entries
    }

    /// Cross-library search for the Search pane. Movies and Series are matched
    /// together against title and cast, whose folder visibility still applies.
    /// Title matches rank above cast-only matches; ties use rating and year.
    func globalSearchResults() -> [CatalogItem] {
        let query = activeSearchQuery
        guard !query.isEmpty else { return [] }
        let sections: [Section] = [.movies, .series].filter { supports($0) }

        let hiddenStamp = String(hiddenCategoriesRevision)
        let movieStamp = catalogUpdatedAt[.movies]?.timeIntervalSince1970 ?? 0
        let seriesStamp = catalogUpdatedAt[.series]?.timeIntervalSince1970 ?? 0
        let signature = "\(query)|\(hiddenStamp)|\(castIndex.generation)|\(catalog[.movies]?.count ?? 0)|\(catalog[.series]?.count ?? 0)|\(movieStamp)|\(seriesStamp)"
        if let cached = globalSearchResultsCache[query], cached.signature == signature {
            return cached.items
        }

        struct Ranked {
            let item: CatalogItem
            let title: String
            let tier: Int
            let rating: Double
            let year: Int
        }

        var ranked: [Ranked] = []
        for section in sections {
            let kind: CatalogItem.Kind = section == .movies ? .movie : .series
            let actorIDs = castIndex.itemIDs(matching: query, kind: kind)
            for entry in searchIndex(for: section) {
                let titleHit = entry.title.contains(query)
                guard titleHit || actorIDs.contains(entry.item.id) else { continue }
                let tier: Int
                if entry.title == query {
                    tier = 0
                } else if entry.title.hasPrefix(query) {
                    tier = 1
                } else if titleHit {
                    tier = 2
                } else {
                    tier = 3
                }
                ranked.append(Ranked(
                    item: entry.item,
                    title: entry.title,
                    tier: tier,
                    rating: entry.item.rating ?? 0,
                    year: entry.item.year ?? 0
                ))
            }
        }

        ranked.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.rating != rhs.rating { return lhs.rating > rhs.rating }
            if lhs.year != rhs.year { return lhs.year > rhs.year }
            return lhs.title < rhs.title
        }

        // The pane is a "Top Results" shelf, not a full catalog dump. Keeping
        // the list bounded keeps rebuilds cheap on broad queries.
        let items = ranked.prefix(Self.maxGlobalSearchResults).map(\.item)
        if globalSearchResultsCache.count > 12 { globalSearchResultsCache.removeAll() }
        globalSearchResultsCache[query] = (signature, items)
        return items
    }

    // MARK: Sorting

    func sortOrder(for section: Section) -> SortOrder {
        sortOrders[section] ?? .provider
    }

    /// Sorting is for browsable catalog listings. Favorites and Continue
    /// Watching carry their own meaningful order, and live is folder-driven.
    func supportsSorting(_ section: Section) -> Bool {
        guard section != .live else { return false }
        switch categorySelection[section] {
        case .favorites, .continueWatching, .collections, .collection:
            return false
        case .none, .all, .category, .genre, .suggested:
            return true
        }
    }

    func setSort(_ order: SortOrder, for section: Section) {
        guard sortOrder(for: section) != order else { return }
        sortOrders[section] = order
        defaults.set(order.rawValue, forKey: Key.sort(section))
        itemsCache.removeAll()
        genreItemsCache.removeAll()
        // `sortOrders` is `@Published`; SwiftUI already receives the change.
    }

    /// Release year for an item, preferring what the provider's detail endpoint
    /// returned for movies.
    func year(for item: CatalogItem) -> Int? {
        if item.kind == .movie, let known = movieYears[item.id] { return known }
        return item.year
    }

    private func sorted(_ items: [CatalogItem], for section: Section) -> [CatalogItem] {
        let order = sortOrder(for: section)
        guard order != .provider else { return items }

        // `localizedStandardCompare` used to run inside every comparison —
        // ~280k locale-aware scans for a 20k-title catalog. Fold once per row
        // and compare the prepared keys instead. The id tiebreaker keeps the
        // order stable for duplicate titles.
        let titleKeys = items.map {
            $0.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        func titleBefore(_ i: Int, _ j: Int) -> Bool {
            if titleKeys[i] == titleKeys[j] { return items[i].id < items[j].id }
            return titleKeys[i] < titleKeys[j]
        }

        /// Titles the provider didn't rate or date sink below the rest instead
        /// of ranking as zero. Values are read once, not on every comparison.
        func ranked<T: Comparable>(_ value: (CatalogItem) -> T?, ascending: Bool) -> [CatalogItem] {
            let values = items.map(value)
            let order = items.indices.sorted { i, j in
                switch (values[i], values[j]) {
                case let (left?, right?):
                    if left != right { return ascending ? left < right : left > right }
                    return titleBefore(i, j)
                case (nil, nil):
                    return titleBefore(i, j)
                case (nil, _):
                    return false
                case (_, nil):
                    return true
                }
            }
            return order.map { items[$0] }
        }

        switch order {
        case .provider:
            return items
        case .nameAscending:
            return items.indices.sorted(by: titleBefore).map { items[$0] }
        case .nameDescending:
            return items.indices.sorted { titleBefore($1, $0) }.map { items[$0] }
        case .ratingDescending:
            return ranked({ $0.rating }, ascending: false)
        case .ratingAscending:
            return ranked({ $0.rating }, ascending: true)
        case .yearDescending:
            return ranked({ self.year(for: $0) }, ascending: false)
        case .yearAscending:
            return ranked({ self.year(for: $0) }, ascending: true)
        case .recentlyAdded:
            return ranked({ $0.addedAt }, ascending: false)
        }
    }

    // MARK: Movie collections (optional TMDb)

    func saveTMDbAPIKey(_ raw: String) async throws {
        let generation = tmdbSaveGeneration &+ 1
        tmdbSaveGeneration = generation
        let credential: TMDbCredential
        do {
            credential = try await TMDbService.validate(raw)
        } catch {
            guard generation == tmdbSaveGeneration else { throw TMDbError.superseded }
            throw error
        }
        guard generation == tmdbSaveGeneration else { throw TMDbError.superseded }
        guard KeychainStore.saveTMDbCredential(credential) else { throw TMDbError.keychain }
        tmdbCredential = credential
        collectionError = nil
        collectionTaskID = nil
        collectionBuild = nil
        castTaskID = nil
        rebuildCollections()
        scheduleTMDbArtworkRefreshIfNeeded()
    }

    @discardableResult
    func removeTMDbAPIKey() -> Bool {
        tmdbSaveGeneration &+= 1
        guard KeychainStore.deleteTMDbCredential() else { return false }
        tmdbCredential = nil
        tmdbArtworkStatus = nil
        isRefreshingTMDbArtwork = false
        cancelCollectionWork()
        lastFocusedCollectionID = nil
        if case .collections = categorySelection[.movies] {
            categorySelection.removeValue(forKey: .movies)
        }
        if case .collection = categorySelection[.movies] {
            categorySelection.removeValue(forKey: .movies)
        }
        detailTarget = nil
        personTarget = nil
        return true
    }

    var tmdbArtworkLastRefreshed: Date? { tmdbCache.artworkRefreshedAt }

    func scheduleTMDbArtworkRefreshIfNeeded() {
        guard hasTMDbKey, !isRefreshingTMDbArtwork else { return }
        let staleAfter: TimeInterval = 7 * 24 * 60 * 60
        let last = tmdbCache.artworkRefreshedAt
        if let last, Date().timeIntervalSince(last) < staleAfter { return }
        Task { await refreshTMDbArtwork(force: false) }
    }

    func refreshTMDbArtwork(force: Bool = false) async {
        guard let credential = tmdbCredential, !isRefreshingTMDbArtwork else { return }
        let account = catalogAccount
        guard !account.isEmpty else { return }
        isRefreshingTMDbArtwork = true
        tmdbArtworkStatus = "Refreshing TMDb artwork…"
        defer { isRefreshingTMDbArtwork = false }

        let movieItems = catalog[.movies] ?? []
        let seriesItems = catalog[.series] ?? []
        let total = movieItems.count + seriesItems.count
        guard total > 0 else {
            tmdbArtworkStatus = "No movies or series loaded yet."
            return
        }
        _ = total

        let now = Date()
        let staleAfter: TimeInterval = 7 * 24 * 60 * 60
        var updated = 0
        var resolved = 0
        var failed = 0

        struct Job {
            let media: TMDbMedia
            let item: CatalogItem
            let key: String
            let fingerprint: String
            let record: TMDbMovieRecord?
        }

        func makeJobs(items: [CatalogItem], media: TMDbMedia) -> [Job] {
            items.map { item in
                // Resolution, cast and collection code all key records through
                // `movieCacheKey`. Artwork must read the same key, or a filled
                // series record is invisible to the hero.
                let key = movieCacheKey(item)
                let legacyKey = "\(account)|\(item.id)"
                let fp = credential.fingerprint
                let records = media == .movie ? tmdbCache.movies : tmdbCache.series
                let record = records[key] ?? records[legacyKey]
                return Job(media: media, item: item, key: key, fingerprint: fp, record: record)
            }
        }

        var jobs = makeJobs(items: movieItems, media: .movie) + makeJobs(items: seriesItems, media: .tv)
        if !force {
            jobs = jobs.filter { job in
                guard let record = job.record, record.account == account else { return true }
                guard [.matched, .noCollection].contains(record.state), record.tmdbID != nil else { return true }
                guard let checked = record.artworkCheckedAt else { return true }
                return now.timeIntervalSince(checked) > staleAfter || (record.posterPath == nil && record.backdropPath == nil)
            }
        }

        guard !jobs.isEmpty else {
            tmdbArtworkStatus = "Artwork is up to date."
            tmdbCache.artworkRefreshedAt = now
            TMDbCacheStore.save(tmdbCache)
            return
        }

        await withTaskGroup(of: (Job, TMDbMovieRecord?).self) { group in
            let concurrency = 4
            var iterator = jobs.makeIterator()
            var inFlight = 0

            func submit(_ job: Job) {
                group.addTask {
                    let current = job.record
                    let hasFreshResolved = current?.account == account
                        && current?.fingerprint == job.fingerprint
                        && (current.map { [.matched, .noCollection].contains($0.state) } ?? false)
                        && current?.tmdbID != nil
                        && !force
                        && (current?.artworkCheckedAt.map { now.timeIntervalSince($0) <= staleAfter } ?? false)
                        && (current?.posterPath != nil || current?.backdropPath != nil)
                    if hasFreshResolved { return (job, nil) }

                    let resolution: TMDbMovieResolution
                    if let current, current.account == account, current.fingerprint == job.fingerprint,
                       [.matched, .noCollection].contains(current.state), let tmdbID = current.tmdbID {
                        do {
                            if job.media == .movie {
                                let details = try await TMDbService.movieDetails(id: tmdbID, credential: credential)
                                resolution = TMDbMovieResolution(key: job.key, movieID: job.item.id, fingerprint: job.fingerprint, state: .noCollection, tmdbID: tmdbID, collectionID: details.collectionID, posterPath: details.posterPath, backdropPath: details.backdropPath)
                            } else {
                                let details = try await TMDbService.tvDetails(id: tmdbID, credential: credential)
                                resolution = TMDbMovieResolution(key: job.key, movieID: job.item.id, fingerprint: job.fingerprint, state: .noCollection, tmdbID: tmdbID, collectionID: nil, posterPath: details.posterPath, backdropPath: details.backdropPath)
                            }
                        } catch {
                            resolution = TMDbMovieResolution(key: job.key, movieID: job.item.id, fingerprint: job.fingerprint, state: .failed, tmdbID: current.tmdbID, collectionID: current.collectionID, posterPath: current.posterPath, backdropPath: current.backdropPath)
                        }
                    } else if job.media == .movie {
                        resolution = await TMDbService.resolveMovie(item: job.item, key: job.key, fingerprint: job.fingerprint, credential: credential)
                    } else {
                        resolution = await TMDbService.resolveTV(item: job.item, key: job.key, fingerprint: job.fingerprint, credential: credential)
                    }

                    let previous = job.record
                    let state = resolution.state
                    let tmdbID = resolution.tmdbID ?? previous?.tmdbID
                    let collectionID = job.media == .movie ? (resolution.collectionID ?? previous?.collectionID) : nil
                    let posterPath = resolution.posterPath ?? previous?.posterPath
                    let backdropPath = resolution.backdropPath ?? previous?.backdropPath
                    let record = TMDbMovieRecord(
                        account: account,
                        movieID: job.item.id,
                        fingerprint: job.fingerprint,
                        state: state,
                        tmdbID: tmdbID,
                        collectionID: collectionID,
                        checkedAt: Date(),
                        posterPath: posterPath,
                        backdropPath: backdropPath,
                        artworkCheckedAt: Date()
                    )
                    return (job, record)
                }
                inFlight += 1
            }

            for _ in 0..<concurrency {
                guard let job = iterator.next() else { break }
                submit(job)
            }

            while inFlight > 0, let (job, record) = await group.next() {
                inFlight -= 1
                if let next = iterator.next() { submit(next) }
                guard let record else { continue }
                if job.media == .movie { tmdbCache.movies[job.key] = record } else { tmdbCache.series[job.key] = record }
                if record.state == .failed { failed += 1 }
                else if record.tmdbID != nil { resolved += 1 }
                if record.posterPath != nil || record.backdropPath != nil { updated += 1 }
                if (resolved + failed) % 20 == 0 { TMDbCacheStore.save(tmdbCache) }
            }
        }

        tmdbCache.artworkRefreshedAt = Date()
        TMDbCacheStore.save(tmdbCache)
        await ArtworkLoader.shared.clear(scope: artworkCacheScope)
        objectWillChange.send()
        tmdbArtworkStatus = "Artwork refreshed: \(updated) titles with TMDb art, \(resolved) matched, \(failed) failed."
    }

    // MARK: OpenSubtitles subtitles

    /// Validates the key (and signs in when an account is supplied), then
    /// stores the credential in the Keychain. Nothing is written to settings.
    func saveOpenSubtitlesCredential(
        apiKey rawKey: String,
        username rawUsername: String?,
        password: String?
    ) async throws {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenSubtitlesError.emptyKey }
        let name = rawUsername?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let secret = password ?? ""
        let credential: OpenSubtitlesCredential
        if !name.isEmpty && !secret.isEmpty {
            credential = try await OpenSubtitlesService.login(
                apiKey: key, username: name, password: secret
            )
        } else {
            try await OpenSubtitlesService.validateAPIKey(key)
            credential = OpenSubtitlesCredential(apiKey: key)
        }
        guard KeychainStore.saveOpenSubtitlesCredential(credential) else {
            throw OpenSubtitlesError.keychain
        }
        openSubtitlesCredential = credential
    }

    /// Refreshes the user token when it has expired. The service also retries
    /// internally; published state is updated here so settings can show status.
    func refreshOpenSubtitlesLogin() async throws {
        guard let current = openSubtitlesCredential, current.hasAccount else { return }
        let refreshed = try await OpenSubtitlesService.login(
            apiKey: current.apiKey,
            username: current.username ?? "",
            password: current.password ?? ""
        )
        guard KeychainStore.saveOpenSubtitlesCredential(refreshed) else {
            throw OpenSubtitlesError.keychain
        }
        openSubtitlesCredential = refreshed
    }

    @discardableResult
    func removeOpenSubtitlesCredential() -> Bool {
        guard KeychainStore.deleteOpenSubtitlesCredential() else { return false }
        openSubtitlesCredential = nil
        return true
    }

    func updateSubtitlePreferences(_ preferences: SubtitlePreferences) {
        subtitlePreferences = preferences
        preferences.save()
    }

    private func cancelCollectionWork() {
        collectionTask?.cancel()
        collectionTask = nil
        collectionTaskID = nil
        collectionBuild = nil
        collectionError = nil
        collections = []
        collectionMovies = [:]
        cancelCastWork()
        itemsCache.removeAll()
    }

    /// Identity for the background pass. It changes only when the underlying
    /// matching inputs change, not when the user moves between the collection
    /// list and a collection's movie grid.
    var collectionRefreshTrigger: String {
        let stamp = catalogUpdatedAt[.movies]?.timeIntervalSince1970 ?? 0
        let hidden = hiddenCategories[.movies]?.sorted().joined(separator: ",") ?? ""
        return "\(catalogAccount)|\(stamp)|\(hidden)|\(tmdbCredential?.fingerprint ?? "-")|\(isBrowsingCollections ? "on" : "off")"
    }

    /// `.task` entry point from the catalog pane. Cached matches make repeat
    /// visits instant; only new or uncertain titles reach TMDb again.
    func startCollectionsRefresh() {
        guard hasTMDbKey else {
            collectionTask?.cancel()
            collectionTask = nil
            return
        }
        guard isBrowsingCollections else {
            // Leaving the view stops the pass, but keeps the cached matches so
            // returning later does not repeat TMDb requests.
            collectionTask?.cancel()
            collectionTask = nil
            collectionTaskID = nil
            return
        }
        guard catalog[.movies] != nil || errors[.movies] != nil else { return }
        let trigger = collectionRefreshTrigger
        if collectionTaskID == trigger && collectionTask != nil { return }
        collectionTask?.cancel()
        collectionTaskID = trigger
        collectionTask = Task { [weak self] in
            await self?.prepareCollections(trigger: trigger)
        }
    }

    /// Derives both cast directions from resolved TMDb records. Only titles
    /// still in the current catalog are indexed, so a cast hit always points at
    /// a playable provider title.
    private func rebuildCastIndex() {
        var index = CastIndex()

        func ingest(records: [TMDbMovieRecord], kind: CatalogItem.Kind, media: TMDbMedia) {
            let section: Section = kind == .movie ? .movies : .series
            let allowed = Set((catalog[section] ?? []).filter { isItemVisible($0, in: section) }.map(\.id))
            var listedPeople: Set<Int> = []

            for record in records where record.account == catalogAccount {
                guard let tmdbID = record.tmdbID,
                      allowed.contains(record.movieID),
                      let cached = tmdbCache.credits(for: tmdbID, media: media) else { continue }
                let members = Array(cached.cast.sorted { $0.order < $1.order }.prefix(12))
                guard !members.isEmpty else { continue }
                let ref = CastIndex.TitleRef(kind: kind, id: record.movieID)
                index.castByTitle[ref] = members

                for member in members where !member.name.isEmpty {
                    let previous = index.people[member.id]
                    index.people[member.id] = CastIndex.Person(
                        id: member.id,
                        name: member.name,
                        titleRefs: (previous?.titleRefs ?? []).union([ref]),
                        profilePath: previous?.profilePath ?? member.profilePath
                    )
                    if !listedPeople.contains(member.id) {
                        index.nameToPeople[member.name.lowercased(), default: []].append(member.id)
                        listedPeople.insert(member.id)
                    }
                }
            }
        }

        ingest(records: Array(tmdbCache.movies.values), kind: .movie, media: .movie)
        ingest(records: Array(tmdbCache.series.values), kind: .series, media: .tv)
        index.generation = castIndex.generation + 1
        castIndex = index
        itemsCache.removeAll()
    }

    func cast(for item: CatalogItem) -> [TMDbCastMember] {
        castIndex.cast(for: item.id, kind: item.kind)
    }

    func isCastLoading(for item: CatalogItem) -> Bool {
        guard hasTMDbKey else { return false }
        let key = movieCacheKey(item)
        let record = item.kind == .movie ? tmdbCache.movies[key] : tmdbCache.series[key]
        guard let record, let tmdbID = record.tmdbID else {
            return castTask != nil
        }
        let media: TMDbMedia = item.kind == .movie ? .movie : .tv
        return tmdbCache.credits(for: tmdbID, media: media) == nil && castTask != nil
    }

    func person(withID id: Int) -> CastIndex.Person? {
        castIndex.person(withID: id)
    }

    /// Only provider-owned titles: every result here is directly playable.
    func items(featuring personID: Int, kind: CatalogItem.Kind) -> [CatalogItem] {
        let section: Section = kind == .movie ? .movies : .series
        guard let ids = castIndex.person(withID: personID)?.ids(for: kind), !ids.isEmpty else { return [] }
        return (catalog[section] ?? []).filter { ids.contains($0.id) && isItemVisible($0, in: section) }
    }

    func allItems(featuring personID: Int) -> [CatalogItem] {
        items(featuring: personID, kind: .movie) + items(featuring: personID, kind: .series)
    }

    func seriesItems(relatedTo itemID: String) -> [CatalogItem] {
        guard let target = (catalog[.series] ?? []).first(where: { $0.id == itemID }) else { return [] }
        let targetGenres = Set(GenreCatalog.parse(target.heroGenres ?? target.subtitle).compactMap(GenreCatalog.key(for:)))
        let scored = (catalog[.series] ?? [])
            .filter { $0.id != itemID && isItemVisible($0, in: .series) }
            .compactMap { item -> (CatalogItem, Int)? in
                let genres = Set(GenreCatalog.parse(item.heroGenres ?? item.subtitle).compactMap(GenreCatalog.key(for:)))
                let overlap = genres.intersection(targetGenres).count
                guard overlap > 0 else { return nil }
                return (item, overlap)
            }
        return scored
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.0.title.localizedCaseInsensitiveCompare(rhs.0.title) == .orderedAscending
            }
            .map(\.0)
    }

    private func movieCacheKey(_ item: CatalogItem) -> String {
        "\(catalogAccount)|movie|\(item.id)"
    }

    private func movieFingerprint(_ item: CatalogItem) -> String {
        let title = TMDbText.matchIdentity(item.title)
        let year = item.year.map(String.init) ?? ""
        let providerID = item.tmdbID ?? ""
        return "\(title)|\(year)|\(providerID)"
    }

    /// Collections search matches the collection name and every contained
    /// movie's title or release year, so a franchise can be found by a sequel
    /// or by the year shown on its card.
    func filteredCollections(for query: String? = nil) -> [MovieCollection] {
        let text = (query ?? activeSearchQuery)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !text.isEmpty else { return collections }
        return collections.filter { collection in
            collection.name.lowercased().contains(text)
                || collection.movies.contains { matchesCollectionQuery(text, in: $0) }
        }
    }

    private func matchesCollectionQuery(_ query: String, in item: CatalogItem) -> Bool {
        if item.title.lowercased().contains(query) { return true }
        guard let year = item.year else { return false }
        return String(year).hasPrefix(query)
    }

    private func collectionItems(for id: String) -> [CatalogItem] {
        let query = activeSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let items = collectionMovies[id] ?? []
        guard !query.isEmpty else { return items }
        return items.filter { matchesCollectionQuery(query, in: $0) }
    }

    private func prepareCollections(trigger: String) async {
        defer {
            if collectionTaskID == trigger {
                collectionTask = nil
                collectionTaskID = nil
            }
        }
        guard trigger == collectionRefreshTrigger, isBrowsingCollections else { return }
        guard let credential = tmdbCredential else { return }

        let account = catalogAccount
        let movies = (catalog[.movies] ?? []).filter { isItemVisible($0, in: .movies) }
        guard !movies.isEmpty else {
            collectionBuild = nil
            collectionError = nil
            rebuildCollections()
            return
        }

        struct PendingMovie {
            let key: String
            let item: CatalogItem
            let fingerprint: String
        }

        var pending: [PendingMovie] = []
        for item in movies {
            let key = movieCacheKey(item)
            let fingerprint = movieFingerprint(item)
            let record = tmdbCache.movies[key]
            let existsForAccount = record?.account == account
            let needsRefresh = record == nil || !existsForAccount
                || record!.needsRefresh(currentFingerprint: fingerprint)
            if needsRefresh {
                pending.append(PendingMovie(key: key, item: item, fingerprint: fingerprint))
            }
        }

        var done = movies.count - pending.count
        var saveCount = 0
        collectionError = nil

        // Show cached collections immediately. If every movie already has a
        // fresh TMDb resolution and every matched collection detail is cached,
        // skip the "Finding collections…" pass entirely.
        rebuildCollections()
        let pendingCollectionIDs = Set<Int>(tmdbCache.movies.values.compactMap { record in
            guard record.account == account, record.state == .matched else { return nil }
            return record.collectionID
        })
        let missingCollectionIDs = pendingCollectionIDs.filter { tmdbCache.collections[String($0)] == nil }
        guard !pending.isEmpty || !missingCollectionIDs.isEmpty else {
            collectionBuild = nil
            return
        }

        collectionBuild = CollectionBuildProgress(done: done, total: movies.count, found: collections.count)

        await withTaskGroup(of: TMDbMovieResolution.self) { group in
            let concurrency = 4
            var iterator = pending.makeIterator()
            var inFlight = 0

            func fill() {
                while inFlight < concurrency, let next = iterator.next() {
                    let item = next.item
                    let key = next.key
                    let fingerprint = next.fingerprint
                    group.addTask {
                        await TMDbService.resolveMovie(
                            item: item,
                            key: key,
                            fingerprint: fingerprint,
                            credential: credential
                        )
                    }
                    inFlight += 1
                }
            }

            fill()
            while inFlight > 0, let resolution = await group.next() {
                inFlight -= 1
                fill()
                if Task.isCancelled || trigger != collectionRefreshTrigger {
                    group.cancelAll()
                    break
                }
                done += 1
                tmdbCache.movies[resolution.key] = TMDbMovieRecord(
                    account: account,
                    movieID: resolution.movieID,
                    fingerprint: resolution.fingerprint,
                    state: resolution.state,
                    tmdbID: resolution.tmdbID,
                    collectionID: resolution.collectionID,
                    checkedAt: Date()
                )
                saveCount += 1
                if saveCount % 20 == 0 { TMDbCacheStore.save(tmdbCache) }
                collectionBuild = CollectionBuildProgress(done: done, total: movies.count, found: collections.count)
            }
        }
        TMDbCacheStore.save(tmdbCache)

        // A cancelled or superseded pass must not refill state that another
        // view (or key removal) has already cleared.
        guard !Task.isCancelled, trigger == collectionRefreshTrigger else { return }

        let collectionIDs = Set<Int>(tmdbCache.movies.values.compactMap { record in
            guard record.account == account, record.state == .matched else { return nil }
            return record.collectionID
        })
        let missing = collectionIDs.filter { tmdbCache.collections[String($0)] == nil }
        var failedCollectionIDs: Set<String> = []
        if !missing.isEmpty {
            await withTaskGroup(of: (String, TMDbCollectionDetails?).self) { group in
                let concurrency = 3
                var iterator = missing.makeIterator()
                var inFlight = 0

                func fill() {
                    while inFlight < concurrency, let id = iterator.next() {
                        group.addTask {
                            let details = try? await TMDbService.collectionDetails(
                                id: id,
                                credential: credential
                            )
                            return (String(id), details)
                        }
                        inFlight += 1
                    }
                }

                fill()
                while inFlight > 0, let (id, details) = await group.next() {
                    inFlight -= 1
                    fill()
                    if Task.isCancelled || trigger != collectionRefreshTrigger {
                        group.cancelAll()
                        break
                    }
                    if let details {
                        tmdbCache.collections[id] = TMDbCollectionRecord(
                            details: details,
                            fetchedAt: Date()
                        )
                    } else {
                        // Not cached, so a later visit retries these ids.
                        failedCollectionIDs.insert(id)
                    }
                }
            }
            TMDbCacheStore.save(tmdbCache)
        }

        // A cancelled or superseded pass must not refill state that another
        // view (or key removal) has already cleared.
        guard !Task.isCancelled, trigger == collectionRefreshTrigger else { return }

        let failedCount = tmdbCache.movies.values.reduce(0) { total, record in
            guard record.account == account, record.state == .failed else { return total }
            return total + 1
        }
        rebuildCollections()
        let failureMessage: String?
        if !failedCollectionIDs.isEmpty {
            failureMessage = "TMDb couldn't load \(failedCollectionIDs.count) collection details. Check the key or try again later."
        } else if failedCount > 0 {
            failureMessage = "TMDb could not be reached for \(failedCount) movies. Check the key or try again later."
        } else {
            failureMessage = nil
        }
        // Keep this visible as a non-blocking notice when some collections
        // succeeded, so a partial TMDb outage is not silently hidden.
        collectionError = failureMessage
        if !Task.isCancelled {
            collectionBuild = CollectionBuildProgress(done: movies.count, total: movies.count, found: collections.count)
        }
    }

    /// Identity for the cast backfill. Actor search must work across movies
    /// and series, so this includes both catalogs.
    var castRefreshTrigger: String {
        let movieStamp = catalogUpdatedAt[.movies]?.timeIntervalSince1970 ?? 0
        let seriesStamp = catalogUpdatedAt[.series]?.timeIntervalSince1970 ?? 0
        let hiddenMovies = hiddenCategories[.movies]?.sorted().joined(separator: ",") ?? ""
        let hiddenSeries = hiddenCategories[.series]?.sorted().joined(separator: ",") ?? ""
        return "\(catalogAccount)|\(movieStamp)|\(seriesStamp)|\(hiddenMovies)|\(hiddenSeries)|\(tmdbCredential?.fingerprint ?? "-")"
    }

    /// Called from the catalog view's `.task(id:)`. Resolutions and cast lists
    /// are cached by TMDb ID, so this only does network work the first time.
    func startCastRefresh() {
        guard hasTMDbKey else {
            cancelCastWork()
            return
        }
        guard catalog[.movies] != nil || catalog[.series] != nil
                || errors[.movies] != nil || errors[.series] != nil else { return }
        let trigger = castRefreshTrigger
        if castTaskID == trigger, castTask != nil { return }
        castTask?.cancel()
        castTaskID = trigger
        castTask = Task { [weak self] in
            await self?.prepareCast(trigger: trigger)
        }
    }

    private func cancelCastWork() {
        castTask?.cancel()
        castTask = nil
        castTaskID = nil
        castBuild = nil
        castIndex = CastIndex()
        itemsCache.removeAll()
    }

    /// Resolves titles that have no cached TMDb match, then fills cast.
    /// Covers movies and series so actor search/drill-in works in both sections.
    /// Cached matches and cast lists are reused; only new, changed or failed
    /// titles are fetched again.
    private func prepareCast(trigger: String) async {
        defer {
            if castTaskID == trigger {
                castTask = nil
                castTaskID = nil
            }
        }
        guard trigger == castRefreshTrigger, let credential = tmdbCredential else { return }

        let account = catalogAccount
        let movies = (catalog[.movies] ?? []).filter { isItemVisible($0, in: .movies) }
        let series = (catalog[.series] ?? []).filter { isItemVisible($0, in: .series) }
        let total = movies.count + series.count
        guard total > 0 else {
            castBuild = nil
            rebuildCastIndex()
            return
        }

        // Show cached cast immediately. Only titles missing a fresh TMDb
        // resolution or missing cast credits need network work.
        rebuildCastIndex()

        struct PendingTitle {
            let key: String
            let item: CatalogItem
            let fingerprint: String
            let media: TMDbMedia
        }

        func pendingResolutions(items: [CatalogItem], media: TMDbMedia) -> [PendingTitle] {
            items.compactMap { item in
                let key = movieCacheKey(item)
                let fingerprint = movieFingerprint(item)
                let record = media == .movie ? tmdbCache.movies[key] : tmdbCache.series[key]
                let needsRefresh = record == nil || record?.account != account
                    || record!.needsRefresh(currentFingerprint: fingerprint)
                return needsRefresh ? PendingTitle(key: key, item: item, fingerprint: fingerprint, media: media) : nil
            }
        }

        struct MissingCredit: Hashable {
            let media: TMDbMedia
            let tmdbID: Int
        }

        func missingCredits(items: [CatalogItem], media: TMDbMedia) -> [MissingCredit] {
            let allowed = Set(items.map(\.id))
            let records = media == .movie ? Array(tmdbCache.movies.values) : Array(tmdbCache.series.values)
            return records.compactMap { record in
                guard record.account == account, allowed.contains(record.movieID),
                      [.matched, .noCollection].contains(record.state),
                      let tmdbID = record.tmdbID,
                      tmdbCache.credits(for: tmdbID, media: media) == nil else { return nil }
                return MissingCredit(media: media, tmdbID: tmdbID)
            }
        }

        if let running = collectionTask { await running.value }
        guard !Task.isCancelled, trigger == castRefreshTrigger else { return }

        let pending = pendingResolutions(items: movies, media: .movie) + pendingResolutions(items: series, media: .tv)
        let alreadyResolved = total - pending.count
        let initialMissing = Array(Set(missingCredits(items: movies, media: .movie) + missingCredits(items: series, media: .tv)))

        guard !pending.isEmpty || !initialMissing.isEmpty else {
            castBuild = nil
            rebuildCastIndex()
            return
        }

        var done = alreadyResolved
        castBuild = CollectionBuildProgress(done: done, total: total, found: castIndex.people.count)

        if !pending.isEmpty {
            await withTaskGroup(of: (TMDbMedia, TMDbMovieResolution).self) { group in
                let concurrency = 4
                var iterator = pending.makeIterator()
                var inFlight = 0
                var saved = 0

                func fill() {
                    while inFlight < concurrency, let next = iterator.next() {
                        group.addTask {
                            let resolution: TMDbMovieResolution
                            if next.media == .movie {
                                resolution = await TMDbService.resolveMovie(
                                    item: next.item, key: next.key, fingerprint: next.fingerprint, credential: credential
                                )
                            } else {
                                resolution = await TMDbService.resolveTV(
                                    item: next.item, key: next.key, fingerprint: next.fingerprint, credential: credential
                                )
                            }
                            return (next.media, resolution)
                        }
                        inFlight += 1
                    }
                }

                fill()
                while inFlight > 0, let (media, resolution) = await group.next() {
                    inFlight -= 1
                    fill()
                    if Task.isCancelled || trigger != castRefreshTrigger {
                        group.cancelAll()
                        break
                    }
                    let previous = media == .movie ? tmdbCache.movies[resolution.key] : tmdbCache.series[resolution.key]
                    let posterPath = resolution.posterPath ?? previous?.posterPath
                    let backdropPath = resolution.backdropPath ?? previous?.backdropPath
                    let artworkCheckedAt = (resolution.posterPath != nil || resolution.backdropPath != nil) ? Date() : previous?.artworkCheckedAt
                    let record = TMDbMovieRecord(
                        account: account,
                        movieID: resolution.movieID,
                        fingerprint: resolution.fingerprint,
                        state: resolution.state,
                        tmdbID: resolution.tmdbID,
                        collectionID: resolution.collectionID,
                        checkedAt: Date(),
                        posterPath: posterPath,
                        backdropPath: backdropPath,
                        artworkCheckedAt: artworkCheckedAt
                    )
                    if media == .movie {
                        tmdbCache.movies[resolution.key] = record
                    } else {
                        tmdbCache.series[resolution.key] = record
                    }
                    done += 1
                    saved += 1
                    if saved % 20 == 0 { TMDbCacheStore.save(tmdbCache) }
                    castBuild = CollectionBuildProgress(done: done, total: total, found: castIndex.people.count)
                }
            }
            TMDbCacheStore.save(tmdbCache)
        }

        guard !Task.isCancelled, trigger == castRefreshTrigger else { return }

        let missing = Array(Set(missingCredits(items: movies, media: .movie) + missingCredits(items: series, media: .tv)))
            .sorted { lhs, rhs in
                if lhs.media.rawValue != rhs.media.rawValue { return lhs.media.rawValue < rhs.media.rawValue }
                return lhs.tmdbID < rhs.tmdbID
            }

        if !missing.isEmpty {
            // Resolutions are done; cast credits are the remaining work.
            castBuild = CollectionBuildProgress(done: total, total: total, found: castIndex.people.count)
            await withTaskGroup(of: (TMDbMedia, Int, [TMDbCastMember]).self) { group in
                let concurrency = 4
                var iterator = missing.makeIterator()
                var inFlight = 0
                var saved = 0

                func fill() {
                    while inFlight < concurrency, let next = iterator.next() {
                        group.addTask {
                            let members: [TMDbCastMember]
                            if next.media == .movie {
                                members = (try? await TMDbService.credits(for: next.tmdbID, credential: credential)) ?? []
                            } else {
                                members = (try? await TMDbService.tvCredits(for: next.tmdbID, credential: credential)) ?? []
                            }
                            return (next.media, next.tmdbID, members)
                        }
                        inFlight += 1
                    }
                }

                fill()
                while inFlight > 0, let (media, id, members) = await group.next() {
                    inFlight -= 1
                    fill()
                    if Task.isCancelled || trigger != castRefreshTrigger {
                        group.cancelAll()
                        break
                    }
                    tmdbCache.setCredits(TMDbCreditsRecord(tmdbID: id, cast: members, fetchedAt: Date()), media: media)
                    saved += 1
                    if saved % 10 == 0 {
                        rebuildCastIndex()
                        TMDbCacheStore.save(tmdbCache)
                    }
                    castBuild = CollectionBuildProgress(done: total, total: total, found: castIndex.people.count)
                }
            }
            TMDbCacheStore.save(tmdbCache)
        }

        guard !Task.isCancelled, trigger == castRefreshTrigger else { return }
        rebuildCastIndex()
        castBuild = nil
    }

    /// Turns cached movie matches into collections with at least two provider
    /// movies. Movies are ordered by TMDb release year, then collection part
    /// order, so the grid can be played as a chronological series.
    private func rebuildCollections() {
        struct CollectionEntry {
            let order: Int
            let item: CatalogItem
            let tmdbID: Int
            let year: Int?
        }

        let account = catalogAccount
        let itemsByID = Dictionary(
            (catalog[.movies] ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var grouped: [String: [CollectionEntry]] = [:]
        var seenTMDbIDs = Set<Int>()

        for record in tmdbCache.movies.values {
            guard record.account == account,
                  record.state == .matched,
                  let collectionID = record.collectionID,
                  let tmdbID = record.tmdbID,
                  let item = itemsByID[record.movieID],
                  isItemVisible(item, in: .movies),
                  seenTMDbIDs.insert(tmdbID).inserted else { continue }
            let key = String(collectionID)
            let parts = tmdbCache.collections[key]?.details.parts ?? []
            let partIndex = parts.firstIndex { $0.id == tmdbID }
            let part = partIndex.map { parts[$0] }
            var releaseYear: Int?
            if let date = part?.releaseDate,
               let parsed = TMDbText.year(from: date), parsed > 0 {
                releaseYear = parsed
            } else if let providerYear = item.year, providerYear > 0 {
                releaseYear = providerYear
            }
            grouped[key, default: []].append(
                CollectionEntry(
                    order: partIndex ?? Int.max,
                    item: item,
                    tmdbID: tmdbID,
                    year: releaseYear
                )
            )
        }

        var rebuilt: [MovieCollection] = []
        var moviesByCollection: [String: [CatalogItem]] = [:]
        for (id, entries) in grouped where entries.count >= 2 {
            guard let details = tmdbCache.collections[id]?.details else { continue }
            let ordered = entries.sorted { left, right in
                let leftYear = left.year ?? Int.max
                let rightYear = right.year ?? Int.max
                if leftYear != rightYear { return leftYear < rightYear }
                if left.order != right.order { return left.order < right.order }
                return left.item.title.localizedStandardCompare(right.item.title) == .orderedAscending
            }.map { entry -> CatalogItem in
                var item = entry.item
                if let year = entry.year { item.year = year }
                return item
            }
            rebuilt.append(
                MovieCollection(
                    id: id,
                    name: details.name,
                    posterURL: TMDbService.imageURL(path: details.posterPath),
                    backdropURL: TMDbService.imageURL(path: details.backdropPath, size: "w780"),
                    movies: ordered
                )
            )
            moviesByCollection[id] = ordered
        }
        rebuilt.sort { left, right in
            if left.movies.count != right.movies.count { return left.movies.count > right.movies.count }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }

        collections = rebuilt
        collectionMovies = moviesByCollection
        itemsCache.removeAll()
    }

    // MARK: Movie metadata (genres + years)

    /// Non-nil while movie details are being read. The same `get_vod_info`
    /// call supplies the release year used by sorting and the genre used by
    /// the recommendation rows, so one background pass fills both caches.
    struct MetadataLookup: Equatable {
        var done: Int
        var total: Int

        var isComplete: Bool { done >= total }
    }

    /// Identity for the metadata pass. Browsing, search and sort changes do
    /// not change what a movie's provider metadata is, so they must not
    /// restart it. Only leaving Movies or getting a new catalog should.
    var movieMetadataTrigger: String {
        let stamp = catalogUpdatedAt[.movies]?.timeIntervalSince1970 ?? 0
        return "\(section.rawValue)|\(catalogAccount)|\(stamp)"
    }

    /// Called from the catalog view's `.task(id:)`. The handle lets sign-out
    /// cancel an in-flight pass, and a changed trigger replaces it cleanly.
    func startMovieMetadataRefresh() {
        metadataTask?.cancel()
        guard section == .movies,
              !isBrowsingCollections,
              let stamp = catalogUpdatedAt[.movies] else {
            metadataTask = nil
            metadataLookup = nil
            return
        }

        // A restored listing still has its old stamp. If this catalog already
        // had its pass, do nothing: otherwise every launch would fire another
        // bounded sweep of get_vod_info calls and burn the CPU. Record the
        // stamp before starting so quitting mid-pass cannot restart it later.
        let passKey = Key.movieMetadataPass(catalogAccount)
        if defaults.double(forKey: passKey) == stamp.timeIntervalSince1970,
           !movieGenres.isEmpty {
            metadataTask = nil
            metadataLookup = nil
            return
        }
        defaults.set(stamp.timeIntervalSince1970, forKey: passKey)

        metadataTask = Task { [weak self] in
            await self?.prepareMovieMetadata()
        }
    }

    /// The movie list endpoint has neither a year nor a genre. Reading every
    /// title would be far too slow, so this walks a bounded slice in the
    /// background and persists each answer. The caller records the catalog
    /// stamp before starting, so a relaunch never repeats the pass.
    private func prepareMovieMetadata() async {
        defer { metadataTask = nil }

        guard section == .movies, !isBrowsingCollections else { metadataLookup = nil; return }
        guard let api = session?.api else { metadataLookup = nil; return }

        let visible = (catalog[.movies] ?? []).filter { isItemVisible($0, in: .movies) }
        let visibleIDs = visible.map(\.id)
        var ordered: [String] = []
        var seen = Set<String>()
        func append(_ id: String) {
            guard seen.insert(id).inserted else { return }
            ordered.append(id)
        }
        // Year sorts need the current listing first; genre rows benefit from
        // spreading the pass across every visible movie.
        if sortOrder(for: .movies).needsYears {
            for id in items(for: .movies).map(\.id) where movieYears[id] == nil { append(id) }
        }
        for id in visibleIDs where movieGenres[id] == nil { append(id) }

        let pending = Array(ordered.prefix(1000))
        guard !pending.isEmpty else {
            metadataLookup = nil
            return
        }

        let total = pending.count
        var done = 0
        // Rebuilding every genre row is O(catalog); do it a few times per
        // pass instead of once per small batch.
        var yearBatch: [String: Int] = [:]
        /// Empty strings are intentional: a title with no genre is marked as
        /// checked so later passes don't keep asking the panel for it.
        var genreBatch: [String: String] = [:]
        metadataLookup = MetadataLookup(done: 0, total: total)

        func commit() {
            guard !yearBatch.isEmpty || !genreBatch.isEmpty else { return }
            movieYears.merge(yearBatch) { _, new in new }
            movieGenres.merge(genreBatch) { _, new in new }
            yearBatch.removeAll()
            genreBatch.removeAll()
            itemsCache.removeAll()
            rebuildGenreRows()
        }

        await withTaskGroup(of: (String, Int?, String).self) { group in
            // The panel only allows one connection; a smaller fan-out keeps
            // the app responsive while the detail pass is running.
            let concurrency = 3
            var iterator = pending.makeIterator()
            var inFlight = 0
            while inFlight < concurrency, let id = iterator.next() {
                group.addTask {
                    let detail = await Self.fetchMovieMetadata(api: api, id: id)
                    return (id, detail.year, detail.genres)
                }
                inFlight += 1
            }

            while inFlight > 0, let (id, year, genres) = await group.next() {
                inFlight -= 1
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                done += 1
                if let year { yearBatch[id] = year }
                genreBatch[id] = genres

                if yearBatch.count + genreBatch.count >= 250 {
                    commit()
                    metadataLookup = MetadataLookup(done: done, total: total)
                }
                if done % 250 == 0 {
                    saveMovieYears()
                    saveMovieGenres()
                }
                if playerItem != nil {
                    group.cancelAll()
                    break
                }

                if let next = iterator.next() {
                    group.addTask {
                        let detail = await Self.fetchMovieMetadata(api: api, id: next)
                        return (next, detail.year, detail.genres)
                    }
                    inFlight += 1
                }
            }
        }

        // install() cancels this task when the source changes. Don't merge a
        // cancelled pass's leftovers into the new source's genre/year files.
        guard !Task.isCancelled else { return }
        commit()
        metadataLookup = nil
        saveMovieYears()
        saveMovieGenres()
    }

    private nonisolated static func fetchMovieMetadata(
        api: XtreamAPI,
        id: String
    ) async -> (year: Int?, genres: String) {
        // Sign-out or a playing video cancels the pass; don't keep issuing
        // detail requests for a catalog that is no longer on screen.
        guard !Task.isCancelled else { return (nil, "") }
        guard let detail = try? await api.movieInfo(id: id) else { return (nil, "") }
        let year = year(in: detail.info?.year) ?? year(in: detail.info?.releaseDate)
        let genres = detail.info?.genre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (year, genres)
    }

    // MARK: Hero metadata
    //
    // Only the eight titles in the hero are fetched. The genre/year sweep above
    // covers thousands of movies, so reusing it would make the first slide wait
    // behind a long queue. These answers are cached per account on disk.

    private nonisolated static func heroKey(_ item: CatalogItem) -> String {
        "\(item.kind.rawValue):\(item.id)"
    }

    private func cancelHeroMetadataWork() {
        heroMetadataTask?.cancel()
        heroMetadataTask = nil
        heroMetadataTaskID = nil
    }

    /// Listing fields first, then TMDb artwork (when available), then cached
    /// provider detail metadata. Returning a value with nil fields is fine: the
    /// hero falls back to the poster and subtitle.
    func heroDetails(for item: CatalogItem) -> HeroDetails {
        let cached = heroMetadata[Self.heroKey(item)]
        let tmdb = tmdbArtwork(for: item)
        return HeroDetails(
            plot: item.heroPlot?.nonEmpty ?? cached?.plot?.nonEmpty,
            genres: item.heroGenres?.nonEmpty ?? cached?.genres?.nonEmpty,
            backdrop: tmdb.backdrop ?? item.heroBackdrop ?? cached?.backdrop,
            runtime: cached?.runtime?.nonEmpty,
            year: cached?.year ?? item.year,
            rating: cached?.rating ?? item.rating
        )
    }

    private func tmdbArtwork(for item: CatalogItem) -> (backdrop: URL?, poster: URL?) {
        let key = movieCacheKey(item)
        let legacyKey = "\(catalogAccount)|\(item.id)"
        let record: TMDbMovieRecord?
        switch item.kind {
        case .movie: record = tmdbCache.movies[key] ?? tmdbCache.movies[legacyKey]
        case .series: record = tmdbCache.series[key] ?? tmdbCache.series[legacyKey]
        case .live: record = nil
        }
        guard let record, record.account == catalogAccount else { return (nil, nil) }
        // Prefer a wide TMDb backdrop for heroes; keep poster as secondary option.
        let backdrop = TMDbService.imageURL(path: record.backdropPath, size: "w1280")
            ?? TMDbService.imageURL(path: record.posterPath, size: "w780")
        let poster = TMDbService.imageURL(path: record.posterPath, size: "w500")
        return (backdrop, poster)
    }

    func requestHeroMetadata(for picks: [CatalogItem]) {
        cancelHeroMetadataWork()
        guard playerItem == nil, detailTarget == nil,
              let api = session?.api else { return }

        let pending = Array(picks.filter { needsHeroDetails($0) }.prefix(8))
        guard !pending.isEmpty else { return }

        let token = UUID()
        heroMetadataTaskID = token
        let baseURL = session?.baseURL
        heroMetadataTask = Task { [weak self] in
            await self?.prepareHeroMetadata(
                for: pending, api: api, baseURL: baseURL, token: token
            )
        }
    }

    private func needsHeroDetails(_ item: CatalogItem) -> Bool {
        guard item.kind != .live else { return false }
        // A completed attempt is authoritative even when the panel sent nothing.
        guard heroMetadata[Self.heroKey(item)] == nil else { return false }
        let details = heroDetails(for: item)
        return details.backdrop == nil || details.plot == nil || details.genres == nil
    }

    private func prepareHeroMetadata(
        for pending: [CatalogItem],
        api: XtreamAPI,
        baseURL: URL?,
        token: UUID
    ) async {
        defer {
            if heroMetadataTaskID == token {
                heroMetadataTask = nil
                heroMetadataTaskID = nil
            }
        }

        await withTaskGroup(of: (String, HeroMetadata?).self) { group in
            var iterator = pending.makeIterator()
            var inFlight = 0
            // The panel allows one connection; two small requests keep the
            // first slide quick without competing with the catalog loader.
            let concurrency = 2
            while inFlight < concurrency, let item = iterator.next() {
                let key = Self.heroKey(item)
                group.addTask {
                    let metadata = await Self.fetchHeroMetadata(
                        api: api, item: item, baseURL: baseURL
                    )
                    return (key, metadata)
                }
                inFlight += 1
            }

            while inFlight > 0, let (key, metadata) = await group.next() {
                inFlight -= 1
                guard !Task.isCancelled, heroMetadataTaskID == token else {
                    group.cancelAll()
                    break
                }
                guard playerItem == nil, detailTarget == nil else {
                    group.cancelAll()
                    break
                }
                heroMetadata[key] = metadata ?? HeroMetadata(checkedAt: Date())

                if let next = iterator.next() {
                    group.addTask {
                        let metadata = await Self.fetchHeroMetadata(
                            api: api, item: next, baseURL: baseURL
                        )
                        return (Self.heroKey(next), metadata)
                    }
                    inFlight += 1
                }
            }
        }

        guard !Task.isCancelled, heroMetadataTaskID == token else { return }
        // The hero only cycles a handful of titles, but a long session can
        // browse several sources. Keep the persisted cache bounded.
        if heroMetadata.count > 240 {
            let oldest = heroMetadata
                .sorted { $0.value.checkedAt < $1.value.checkedAt }
                .prefix(heroMetadata.count - 200)
                .map(\.key)
            for key in oldest { heroMetadata.removeValue(forKey: key) }
        }
        saveHeroMetadata()
    }

    private nonisolated static func fetchHeroMetadata(
        api: XtreamAPI,
        item: CatalogItem,
        baseURL: URL?
    ) async -> HeroMetadata? {
        guard !Task.isCancelled else { return nil }
        switch item.kind {
        case .live:
            return nil
        case .movie:
            guard let detail = try? await api.movieInfo(id: item.id) else {
                return HeroMetadata(checkedAt: Date())
            }
            let info = detail.info
            return HeroMetadata(
                plot: info?.plot?.nonEmpty,
                genres: info?.genre?.nonEmpty,
                backdrop: mediaURL(info?.backdrop, baseURL: baseURL),
                runtime: info?.duration?.nonEmpty,
                year: year(in: info?.year) ?? year(in: info?.releaseDate) ?? item.year,
                rating: ratingValue(info?.rating) ?? item.rating,
                checkedAt: Date()
            )
        case .series:
            guard let detail = try? await api.seriesInfo(id: item.id) else {
                return HeroMetadata(checkedAt: Date())
            }
            let info = detail.info
            return HeroMetadata(
                plot: info?.plot?.nonEmpty,
                genres: info?.genre?.nonEmpty,
                backdrop: mediaURL(info?.backdropPath, baseURL: baseURL),
                runtime: nil,
                year: item.year,
                rating: item.rating,
                checkedAt: Date()
            )
        }
    }

    private func loadHeroMetadata() {
        guard let data = try? Data(contentsOf: heroMetadataFileURL),
              let stored = try? JSONDecoder().decode([String: HeroMetadata].self, from: data)
        else { return }
        heroMetadata = stored
    }

    private func saveHeroMetadata() {
        let snapshot = heroMetadata
        let file = heroMetadataFileURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    private func loadMovieGenres() {
        guard let data = try? Data(contentsOf: genresFileURL),
              let stored = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        movieGenres = stored
    }

    private func saveMovieGenres() {
        // Encoding a dictionary of a thousand titles and writing it atomically
        // used to run on the main actor mid-scroll. Snapshot, then write on a
        // utility task; the in-memory value is already published.
        let snapshot = movieGenres
        let file = genresFileURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    private func saveMovieYears() {
        let snapshot = movieYears
        let file = yearsFileURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    // MARK: Parsing

    nonisolated static func ratingValue(_ raw: String?) -> Double? {
        guard let text = raw?.trimmingCharacters(in: .whitespaces),
              let value = Double(text), value > 0 else { return nil }
        return value
    }

    /// First plausible year in a string: "Dune (2021)", "2021-10-22", "Show 2019".
    nonisolated static func year(in text: String?) -> Int? {
        guard let text, !text.isEmpty else { return nil }
        var digits = ""
        for character in text {
            if character.isNumber {
                digits.append(character)
            } else {
                if digits.count == 4, let value = Int(digits), (1900...2100).contains(value) {
                    return value
                }
                digits = ""
            }
        }
        if digits.count == 4, let value = Int(digits), (1900...2100).contains(value) {
            return value
        }
        return nil
    }

    nonisolated static func timestamp(_ raw: String?) -> TimeInterval? {
        guard let text = raw?.trimmingCharacters(in: .whitespaces),
              let value = TimeInterval(text), value > 0 else { return nil }
        return value
    }

    nonisolated static func isUncategorized(_ item: CatalogItem) -> Bool {
        guard let id = item.categoryID else { return true }
        return id.isEmpty || id == "0"
    }

    // MARK: Detached catalog normalisation
    //
    // Listing responses can hold tens of thousands of rows. Building URLs,
    // scanning release dates and parsing trailers is pure value work; doing it
    // on the main actor after each fetch resumed was a visible stall when a
    // section finished loading.

    nonisolated static func normalizedItems(_ channels: [M3UChannel]) -> [CatalogItem] {
        var result = [CatalogItem]()
        result.reserveCapacity(channels.count)
        for channel in channels {
            result.append(
                CatalogItem(
                    id: "m3u:\(channel.id)",
                    kind: .live,
                    title: channel.title,
                    subtitle: nil,
                    image: channel.logoURL,
                    categoryID: "m3u:\(channel.group)",
                    ext: "m3u8",
                    streamURL: channel.streamURL
                )
            )
        }
        return result
    }

    nonisolated static func normalizedItems(_ streams: [LiveStream], baseURL: URL?) -> [CatalogItem] {
        var result = [CatalogItem]()
        result.reserveCapacity(streams.count)
        for stream in streams {
            result.append(
                CatalogItem(
                    id: stream.id,
                    kind: .live,
                    title: stream.name,
                    subtitle: nil,
                    image: mediaURL(stream.icon, baseURL: baseURL),
                    categoryID: stream.categoryID,
                    ext: "m3u8",
                    epgChannelID: stream.epgChannelID
                )
            )
        }
        return result
    }

    nonisolated static func normalizedItems(_ streams: [VODStream], baseURL: URL?) -> [CatalogItem] {
        var result = [CatalogItem]()
        result.reserveCapacity(streams.count)
        for stream in streams {
            result.append(
                CatalogItem(
                    id: stream.id,
                    kind: .movie,
                    title: stream.name,
                    subtitle: stream.rating,
                    image: mediaURL(stream.icon, baseURL: baseURL),
                    categoryID: stream.categoryID,
                    ext: stream.containerExtension,
                    rating: ratingValue(stream.rating),
                    year: year(in: stream.name),
                    addedAt: timestamp(stream.added),
                    tmdbID: stream.tmdbID,
                    imdbID: stream.imdbID
                )
            )
        }
        return result
    }

    nonisolated static func normalizedItems(_ list: [SeriesItem], baseURL: URL?) -> [CatalogItem] {
        var result = [CatalogItem]()
        result.reserveCapacity(list.count)
        for series in list {
            result.append(
                CatalogItem(
                    id: series.id,
                    kind: .series,
                    title: series.name,
                    subtitle: series.genre ?? series.rating,
                    image: mediaURL(series.cover, baseURL: baseURL),
                    categoryID: series.categoryID,
                    ext: "mp4",
                    rating: ratingValue(series.rating),
                    year: year(in: series.releaseDate),
                    addedAt: timestamp(series.lastModified),
                    trailerID: Trailer.videoID(from: series.youtubeTrailer),
                    tmdbID: series.tmdbID,
                    imdbID: series.imdbID,
                    heroPlot: series.plot?.nonEmpty,
                    heroGenres: series.genre?.nonEmpty,
                    heroBackdrop: mediaURL(series.backdropPath, baseURL: baseURL)
                )
            )
        }
        return result
    }

    /// Drops empty provider folders and folds category-less rows into one folder.
    nonisolated static func organizedCategories(
        _ providerCategories: [Category], items: [CatalogItem]
    ) -> (categories: [Category], counts: [String: Int]) {
        var counts: [String: Int] = [:]
        var uncategorized = 0
        for item in items {
            if let id = item.categoryID, !id.isEmpty, id != "0" {
                counts[id, default: 0] += 1
            } else {
                uncategorized += 1
            }
        }
        var seen = Set<String>()
        var filled = providerCategories.filter { category in
            guard (counts[category.id] ?? 0) > 0, !seen.contains(category.id) else { return false }
            seen.insert(category.id)
            return true
        }
        if uncategorized > 0 {
            counts[Self.uncategorizedID] = uncategorized
            filled.append(Category(id: Self.uncategorizedID, name: "Uncategorized"))
        }
        return (filled, counts)
    }

    // MARK: Live browsing

    /// Channels for the live pane. Unlike the VOD sections there is no folder
    /// grid here — the sidebar categories are the folders — so an explicit
    /// "no selection" means every channel rather than nothing.
    func liveChannels() -> [CatalogItem] {
        let selection = String(describing: categorySelection[.live])
        // Revision counters keep a cache hit cheap. Sorting and joining the
        // favorite/hidden lists on every call cost more than the filter itself.
        let signature = "\(liveCatalogRevision)|\(LibraryStore.shared.favoritesRevision)|\(activeSearchQuery)|\(selection)|\(hiddenCategoriesRevision)"
        if let cached = liveChannelsCache, cached.signature == signature { return cached.channels }

        let query = activeSearchQuery
        let matches: (CatalogItem) -> Bool = { item in
            query.isEmpty || item.title.lowercased().contains(query)
        }
        let all = catalog[.live] ?? []

        let channels: [CatalogItem]
        switch categorySelection[.live] {
        case .favorites:
            channels = LibraryStore.shared.favorites(for: .live)
                .map(\.catalogItem)
                .filter { isItemVisible($0, in: .live) && matches($0) }
        case .category(let id):
            if id == Self.uncategorizedID {
                channels = all.filter { Self.isUncategorized($0) && matches($0) }
            } else {
                channels = all.filter { $0.categoryID == id && matches($0) }
            }
        default:
            channels = all.filter { isItemVisible($0, in: .live) && matches($0) }
        }
        liveChannelsCache = (signature, channels)
        return channels
    }

    /// Channel shown in the preview: the explicit choice, else the list's head.
    var livePreview: CatalogItem? {
        let channels = liveChannels()
        return channels.first { $0.id == livePreviewID } ?? channels.first
    }

    /// A freshly loaded feed can cover only part of a large M3U list. When the
    /// viewer has not picked a channel, start on one the guide can describe —
    /// otherwise the default head row looks like EPG failed even though the
    /// feed loaded. An explicit choice is never overridden.
    private func adoptGuideForPreview() {
        guard livePreviewID == nil, playerItem == nil, let guide = epgGuide else { return }
        let channels = liveChannels()
        let now = Date()
        let liveWindow = (from: now.addingTimeInterval(-12 * 60 * 60),
                          to: now.addingTimeInterval(1))

        func guideChannel(for item: CatalogItem) -> EPGChannel? {
            epgChannel(for: item)
        }

        let withLiveProgram = channels.first { item in
            guard let channel = guideChannel(for: item) else { return false }
            return guide.programs(channelID: channel.id,
                                  from: liveWindow.from, to: liveWindow.to)
                .contains { $0.isLive(at: now) }
        }
        let matched = withLiveProgram ?? channels.first { guideChannel(for: $0) != nil }
        if let matched { livePreviewID = matched.id }
    }

    func selectLiveChannel(_ item: CatalogItem) {
        livePreviewID = item.id
    }

    /// Move the preview by `delta` rows inside the current channel list.
    func stepLivePreview(by delta: Int) {
        let channels = liveChannels()
        let currentID = livePreview?.id
        guard let index = channels.firstIndex(where: { $0.id == currentID }) else { return }
        let target = index + delta
        guard channels.indices.contains(target) else { return }
        livePreviewID = channels[target].id
    }

    func canStepLivePreview(by delta: Int) -> Bool {
        let channels = liveChannels()
        let currentID = livePreview?.id
        guard let index = channels.firstIndex(where: { $0.id == currentID }) else { return false }
        return channels.indices.contains(index + delta)
    }

    private func cacheKey(for section: Section) -> String {
        let selection: String
        switch categorySelection[section] {
        case .none: selection = "~"
        case .all: selection = "*"
        case .category(let id): selection = id
        case .genre(let key): selection = "genre:\(key)"
        case .favorites: selection = "fav"
        case .continueWatching: selection = "resume"
        case .suggested: selection = "suggested"
        case .collections: selection = "collections"
        case .collection(let id): selection = "collection:\(id)"
        }
        let castStamp = section == .movies ? castIndex.generation : 0
        return "\(section.rawValue)|\(selection)|\(sortOrder(for: section).rawValue)|\(activeSearchQuery)|\(castStamp)"
    }

    func categoryName(for id: String?, in section: Section) -> String? {
        guard let id else { return nil }
        return categoryList(for: section).first { $0.id == id }?.name
    }

    // MARK: Playback

    func activate(_ item: CatalogItem) {
        cancelHeroMetadataWork()
        if item.kind == .movie,
           let collectionID = viewedCollectionID,
           collectionQueue(for: collectionID).contains(where: { $0.id == item.id }) {
            playCollectionItem(collectionID: collectionID, itemID: item.id)
            return
        }
        switch item.kind {
        case .live:
            playLive(item)
        case .movie:
            play(.movie, item: item, subtitle: item.subtitle)
        case .series:
            if item.startAt != nil,
               let entry = LibraryStore.shared.resumeEntry(kind: .series, itemID: item.id) {
                playResume(entry)
            } else {
                showInfo(for: item)
            }
        }
    }

    /// Start a live channel with the list it was chosen from, so the player's
    /// previous/next buttons walk the same category.
    func playLive(_ item: CatalogItem) {
        liveQueue = liveChannels()
        liveQueueTitle = browsingTitle(for: .live) ?? "All live"
        livePreviewID = item.id
        play(.live, item: item, subtitle: liveQueueTitle)
    }

    func stepLive(by delta: Int) {
        guard let playing = playerItem?.itemID,
              let index = liveQueue.firstIndex(where: { $0.id == playing }) else { return }
        let target = index + delta
        guard liveQueue.indices.contains(target) else { return }
        playLive(liveQueue[target])
    }

    func canStepLive(by delta: Int) -> Bool {
        guard let playing = playerItem?.itemID,
              let index = liveQueue.firstIndex(where: { $0.id == playing }) else { return false }
        return liveQueue.indices.contains(index + delta)
    }

    /// 1-based position of the playing channel inside its list, for "12 / 81".
    func livePosition() -> (index: Int, count: Int)? {
        guard let playing = playerItem?.itemID,
              let index = liveQueue.firstIndex(where: { $0.id == playing }) else { return nil }
        return (index + 1, liveQueue.count)
    }

    func streamURL(for item: CatalogItem) -> URL? {
        if let direct = item.streamURL { return direct }
        guard let api = session?.api else { return nil }
        switch item.kind {
        case .live: return api.streamURL(.live, id: item.id)
        case .movie: return api.streamURL(.movie, id: item.id, ext: item.ext)
        case .series: return api.streamURL(.series, id: item.id, ext: item.ext)
        }
    }

    /// Open the inline details page for a card without starting playback.
    func showInfo(for item: CatalogItem) {
        guard item.kind != .live else { return }
        personTarget = nil
        detailTarget = DetailTarget(kind: item.kind, itemID: item.id)
    }

    func showDetail(kind: CatalogItem.Kind, id: String) {
        guard kind != .live else { return }
        personTarget = nil
        detailTarget = DetailTarget(kind: kind, itemID: id)
    }

    func closeDetailPage() {
        detailTarget = nil
        personTarget = nil
    }

    func catalogItem(kind: CatalogItem.Kind, id: String) -> CatalogItem? {
        let section: Section = kind == .movie ? .movies : .series
        return catalog[section]?.first { $0.id == id }
    }

    func relatedItems(for item: CatalogItem, limit: Int = 12) -> [CatalogItem] {
        switch item.kind {
        case .movie:
            if let collectionID = collectionContext(forResumeItemID: item.id)?.id {
                return collectionQueue(for: collectionID).filter { $0.id != item.id }
            }
            let targetGenres = Set(GenreCatalog.parse(item.heroGenres ?? item.subtitle).compactMap(GenreCatalog.key(for:)))
            let scored = (catalog[.movies] ?? [])
                .filter { $0.id != item.id && isItemVisible($0, in: .movies) }
                .compactMap { candidate -> (CatalogItem, Int, Int)? in
                    let genres = Set(GenreCatalog.parse(candidate.heroGenres ?? candidate.subtitle).compactMap(GenreCatalog.key(for:)))
                    let overlap = genres.intersection(targetGenres).count
                    let sameCategory = (item.categoryID != nil && item.categoryID == candidate.categoryID) ? 1 : 0
                    let score = overlap * 10 + sameCategory
                    guard score > 0 else { return nil }
                    return (candidate, score, candidate.year ?? 0)
                }
            return scored
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
                    return lhs.0.title.localizedCaseInsensitiveCompare(rhs.0.title) == .orderedAscending
                }
                .prefix(limit)
                .map(\.0)
        case .series:
            return Array(seriesItems(relatedTo: item.id).prefix(limit))
        case .live:
            return []
        }
    }

    /// Older resume rows have no collection fields. Recover them from the TMDb
    /// cache so Continue Watching still opens the sequel picker and autoplay.
    private func resolvedResumeEntry(_ entry: ResumeEntry) -> ResumeEntry {
        guard entry.kind == .movie, entry.collectionID == nil else { return entry }
        guard let context = collectionContext(forResumeItemID: entry.itemID) else { return entry }
        var resolved = entry
        resolved.collectionID = context.id
        resolved.collectionTitle = context.title
        LibraryStore.shared.updateResumeCollection(
            kind: entry.kind,
            itemID: entry.itemID,
            collectionID: context.id,
            collectionTitle: context.title
        )
        return resolved
    }

    private func collectionContext(forResumeItemID itemID: String) -> (id: String, title: String?)? {
        func title(for id: Int) -> String? {
            tmdbCache.collections[String(id)]?.details.name
                ?? collections.first { $0.id == String(id) }?.name
        }

        let key = "\(catalogAccount)|movie|\(itemID)"
        if let id = tmdbCache.movies[key]?.collectionID {
            return (String(id), title(for: id))
        }
        // Account-agnostic keys from earlier cache versions. Prefer a record
        // for this account; provider ids can overlap across sources.
        if let id = tmdbCache.movies.values.first(where: {
            $0.movieID == itemID && $0.account == catalogAccount
        })?.collectionID {
            return (String(id), title(for: id))
        }
        if let id = tmdbCache.movies.values.first(where: { $0.movieID == itemID })?.collectionID {
            return (String(id), title(for: id))
        }
        // Last resort when the cache was cleared but Collections is still open.
        if let pair = collectionMovies.first(where: { $0.value.contains { $0.id == itemID } }) {
            return (pair.key, collections.first { $0.id == pair.key }?.name)
        }
        return nil
    }

    /// Catalog metadata captured when playback starts. OpenSubtitles matching
    /// is far more reliable with an external id than with a title alone.
    private func subtitleMetadata(
        for itemID: String,
        kind: CatalogItem.Kind
    ) -> (year: Int?, tmdbID: String?, imdbID: String?) {
        let section: Section = kind == .series ? .series : .movies
        guard let item = catalog[section]?.first(where: { $0.id == itemID }) else {
            return (nil, nil, nil)
        }
        return (item.year, item.tmdbID, item.imdbID)
    }

    private func seriesSubtitleIDs(for seriesID: String?) -> (tmdbID: String?, imdbID: String?) {
        guard let seriesID, let item = catalog[.series]?.first(where: { $0.id == seriesID }) else {
            return (nil, nil)
        }
        return (item.tmdbID, item.imdbID)
    }

    private func playResume(_ entry: ResumeEntry) {
        cancelHeroMetadataWork()
        guard let api = session?.api else { return }
        let resolved = resolvedResumeEntry(entry)
        let kind: XtreamAPI.StreamKind = resolved.kind == .series ? .series : .movie
        guard let url = api.streamURL(kind, id: resolved.itemID, ext: resolved.ext) else { return }
        let metadata = subtitleMetadata(for: resolved.itemID, kind: resolved.kind)
        let seriesIDs = seriesSubtitleIDs(for: resolved.seriesID)
        let seriesTitle = resolved.kind == .series
            ? resolvedSeriesTitle(for: resolved.seriesID, fallback: resolved.subtitle)
            : nil
        let subtitle: String?
        if resolved.kind == .series {
            // Rebuild the header from the show and episode numbers. Older
            // resume rows have the display subtitle in the title slot, and
            // reusing it would stack " — S1 · E7" on every resume.
            subtitle = Self.seriesSubtitle(
                title: seriesTitle,
                season: resolved.season,
                episodeNum: resolved.episodeNum
            ) ?? resolved.playerSubtitle
        } else {
            subtitle = resolved.playerSubtitle
        }
        playerItem = PlayerItem(
            kind: resolved.kind,
            itemID: resolved.itemID,
            title: resolved.title,
            subtitle: subtitle,
            url: url,
            artwork: resolved.image.flatMap(URL.init(string:)),
            ext: resolved.ext,
            seriesID: resolved.seriesID,
            seriesTitle: seriesTitle,
            season: resolved.season,
            episodeNum: resolved.episodeNum,
            startAt: resolved.position,
            year: metadata.year,
            tmdbID: metadata.tmdbID,
            imdbID: metadata.imdbID,
            seriesTMDBID: seriesIDs.tmdbID,
            seriesIMDbID: seriesIDs.imdbID,
            collectionID: resolved.collectionID,
            collectionTitle: resolved.collectionTitle
        )
    }

    /// The show's own title, never the episode-labelled display subtitle. The
    /// catalog is authoritative; older resume rows fall back to stripping the
    /// label they baked into the title.
    private func resolvedSeriesTitle(for seriesID: String?, fallback: String?) -> String? {
        if let seriesID,
           let item = catalog[.series]?.first(where: { $0.id == seriesID }),
           let title = item.title.nonEmpty {
            return title
        }
        return fallback?.showTitle
    }

    /// "Severance — S1 · E7", or just the part that is known.
    private static func seriesSubtitle(title: String?, season: Int?, episodeNum: Int?) -> String? {
        let label: String?
        if let season, let episodeNum {
            label = "S\(season) · E\(episodeNum)"
        } else {
            label = nil
        }
        switch (title?.nonEmpty, label) {
        case let (title?, label?): return "\(title) — \(label)"
        case let (title?, nil): return title
        case let (nil, label?): return label
        case (nil, nil): return nil
        }
    }

    func playEpisode(_ episode: Episode, seriesTitle: String, seriesID: String?, artwork: URL?) {
        cancelHeroMetadataWork()
        guard let api = session?.api,
              let url = api.streamURL(.series, id: episode.id, ext: episode.containerExtension) else { return }
        detailTarget = nil
        personTarget = nil
        let resume = LibraryStore.shared.resumeEntry(kind: .series, itemID: episode.id)
        let label = "S\(episode.season) · E\(episode.episodeNum)"
        // Stepping through episodes passes the current player's seriesTitle,
        // which older builds may have polluted with episode labels.
        let showTitle = seriesTitle.showTitle
        let seriesIDs = seriesSubtitleIDs(for: seriesID)
        playerItem = PlayerItem(
            kind: .series,
            itemID: episode.id,
            title: episode.title,
            subtitle: Self.seriesSubtitle(
                title: showTitle,
                season: episode.season,
                episodeNum: episode.episodeNum
            ) ?? label,
            url: url,
            artwork: artwork,
            ext: episode.containerExtension,
            seriesID: seriesID,
            seriesTitle: showTitle,
            season: episode.season,
            episodeNum: episode.episodeNum,
            startAt: resume?.position,
            seriesTMDBID: seriesIDs.tmdbID,
            seriesIMDbID: seriesIDs.imdbID
        )
    }

    /// Provider movies in this TMDb collection, already ordered by release year.
    /// Used both by the browser's Play All button and by the player's sequel list.
    func collectionQueue(for id: String) -> [CatalogItem] {
        if collectionMovies[id] == nil, !tmdbCache.movies.isEmpty {
            rebuildCollections()
        }
        return collectionMovies[id] ?? []
    }

    func playCollection(_ id: String) {
        guard let first = collectionQueue(for: id).first else { return }
        playCollectionItem(collectionID: id, itemID: first.id)
    }

    func playCollectionItem(collectionID: String, itemID: String) {
        cancelHeroMetadataWork()
        guard let item = collectionQueue(for: collectionID).first(where: { $0.id == itemID }),
              let url = streamURL(for: item) else { return }
        detailTarget = nil
        personTarget = nil
        let resume = LibraryStore.shared.resumeEntry(kind: .movie, itemID: item.id)
        let collectionTitle = collections.first { $0.id == collectionID }?.name
        playerItem = PlayerItem(
            kind: .movie,
            itemID: item.id,
            title: item.title,
            subtitle: collectionTitle ?? item.subtitle,
            url: url,
            artwork: item.image,
            ext: item.ext,
            seriesID: nil,
            seriesTitle: nil,
            season: nil,
            episodeNum: nil,
            startAt: resume?.position ?? item.startAt,
            year: item.year,
            tmdbID: item.tmdbID,
            imdbID: item.imdbID,
            collectionID: collectionID,
            collectionTitle: collectionTitle
        )
    }

    private func play(_ kind: CatalogItem.Kind, item: CatalogItem, subtitle: String?) {
        cancelHeroMetadataWork()
        guard let url = streamURL(for: item) else { return }
        if kind == .movie,
           let resume = LibraryStore.shared.resumeEntry(kind: item.kind, itemID: item.id) {
            playResume(resume)
            return
        }
        playerItem = PlayerItem(
            kind: item.kind,
            itemID: item.id,
            title: item.title,
            subtitle: subtitle,
            url: url,
            artwork: item.image,
            ext: item.ext,
            seriesID: nil,
            seriesTitle: nil,
            season: nil,
            episodeNum: nil,
            startAt: item.startAt,
            year: item.year,
            tmdbID: item.tmdbID,
            imdbID: item.imdbID
        )
    }

    func seriesDetail(id: String) async throws -> SeriesDetail {
        guard let api = session?.api else { throw APIError.auth("You're not signed in.") }
        return try await api.seriesInfo(id: id)
    }

    func movieDetail(id: String) async throws -> MovieDetail {
        guard let api = session?.api else { throw APIError.auth("You're not signed in.") }
        return try await api.movieInfo(id: id)
    }

    // MARK: TMDb seasons

    /// Episode metadata pulled from TMDb, keyed "<provider series id>|<season>".
    /// One request fills a whole season, so this stays small.
    @Published private(set) var tmdbSeasons: [String: TMDbSeason] = [:]
    /// Content rating per provider series id ("TV-14").
    @Published private(set) var tmdbCertifications: [String: String] = [:]
    private var seasonTasks: [String: Task<Void, Never>] = [:]

    func tmdbSeason(seriesID: String, season: Int) -> TMDbSeason? {
        tmdbSeasons["\(seriesID)|\(season)"]
    }

    func tmdbCertification(seriesID: String) -> String? {
        tmdbCertifications[seriesID]
    }

    func isSeasonLoading(seriesID: String, season: Int) -> Bool {
        seasonTasks["\(seriesID)|\(season)"] != nil
    }

    /// Resolve the series once, then fetch its season. Cached on disk, so
    /// reopening a show costs nothing until the cache is cleared.
    func loadSeasonIfNeeded(_ item: CatalogItem, season: Int) {
        guard hasTMDbKey, item.kind == .series, let credential = tmdbCredential else { return }
        let key = "\(item.id)|\(season)"
        guard tmdbSeasons[key] == nil, seasonTasks[key] == nil else { return }

        if let cached = tmdbCache.seasons[key] {
            tmdbSeasons[key] = cached
            if let rating = tmdbCache.contentRatings[item.id] {
                tmdbCertifications[item.id] = rating
            }
            return
        }

        seasonTasks[key] = Task { [weak self] in
            guard let self else { return }
            defer { self.seasonTasks[key] = nil }

            let cacheKey = self.movieCacheKey(item)
            var tmdbID = self.tmdbCache.series[cacheKey]?.tmdbID
            if tmdbID == nil {
                let resolution = await TMDbService.resolveTV(
                    item: item,
                    key: cacheKey,
                    fingerprint: self.movieFingerprint(item),
                    credential: credential
                )
                self.storeTVResolution(resolution)
                tmdbID = resolution.tmdbID
            }
            guard let tmdbID else { return }

            guard let loaded = try? await TMDbService.season(
                seriesID: tmdbID, number: season, credential: credential
            ) else { return }

            self.tmdbSeasons[key] = loaded
            self.tmdbCache.seasons[key] = loaded

            if self.tmdbCertifications[item.id] == nil {
                if let rating = try? await TMDbService.contentRating(seriesID: tmdbID, credential: credential) {
                    self.tmdbCertifications[item.id] = rating
                    self.tmdbCache.contentRatings[item.id] = rating
                }
            }
            TMDbCacheStore.save(self.tmdbCache)
        }
    }

    private func storeTVResolution(_ resolution: TMDbMovieResolution) {
        let previous = tmdbCache.series[resolution.key]
        let record = TMDbMovieRecord(
            account: catalogAccount,
            movieID: resolution.movieID,
            fingerprint: resolution.fingerprint,
            state: resolution.state,
            tmdbID: resolution.tmdbID,
            collectionID: nil,
            checkedAt: Date(),
            posterPath: resolution.posterPath ?? previous?.posterPath,
            backdropPath: resolution.backdropPath ?? previous?.backdropPath,
            artworkCheckedAt: resolution.posterPath != nil ? Date() : previous?.artworkCheckedAt
        )
        tmdbCache.series[resolution.key] = record
        TMDbCacheStore.save(tmdbCache)
    }

    /// Trailer id the listing already carries. Series ship one in `get_series`;
    /// movies only in `get_vod_info`.
    func catalogTrailerID(for kind: CatalogItem.Kind, itemID: String) -> String? {
        let section: Section = kind == .series ? .series : .movies
        return catalog[section]?.first { $0.id == itemID }?.trailerID
    }

    // MARK: Helpers

    func mediaURL(_ raw: String?) -> URL? {
        Self.mediaURL(raw, baseURL: session?.baseURL)
    }

    /// Pure form used by the detached catalog normaliser.
    nonisolated static func mediaURL(_ raw: String?, baseURL: URL?) -> URL? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        // Panels are sloppy: quotes, escaped slashes and stray spaces are common.
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        value = value.replacingOccurrences(of: "\\/", with: "/")
        guard value.lowercased() != "null", !value.isEmpty else { return nil }

        if value.hasPrefix("//"), let base = baseURL {
            value = "\(base.scheme ?? "http"):\(value)"
        }

        if let url = URL(string: value), let host = url.host, !host.isEmpty, url.scheme != nil {
            return url
        }

        // Filenames with spaces or non-ASCII characters break URL(string:).
        let allowed = CharacterSet(charactersIn: ":/?#[]@!$&'()*+,;=%")
            .union(.alphanumerics).union(CharacterSet(charactersIn: "-._~"))
        if let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed),
           let url = URL(string: encoded), let host = url.host, !host.isEmpty {
            return url
        }

        guard let base = baseURL else { return nil }
        if value.hasPrefix("/") {
            var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
            comps?.path = value
            comps?.query = nil
            return comps?.url
        }
        return URL(string: value, relativeTo: base)?.absoluteURL
    }

    func message(for error: Error) -> String {
        if let apiError = error as? APIError, let description = apiError.errorDescription {
            return description
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                return "Couldn't reach the server. Check the address and that you're on the same network."
            case NSURLErrorTimedOut:
                return "The server took too long to respond."
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return "No internet connection."
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                return "The server requires a secure connection this build doesn't allow."
            default:
                break
            }
        }
        return error.localizedDescription
    }
}
