import Foundation
import Combine

// MARK: - Display model

/// A single row in the grid, normalised across Live / Movies / Series.
struct CatalogItem: Identifiable, Hashable, Codable {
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

    /// Short stable tag for cache keys and task identities.
    var cacheTag: String {
        switch self {
        case .all: return "*"
        case .category(let id): return id
        case .genre(let key): return "genre:\(key)"
        case .favorites: return "fav"
        case .continueWatching: return "resume"
        case .suggested: return "suggested"
        }
    }
}

/// A movie or series the user wants to read about before deciding to play it.
/// The catalog row only carries the panel's summary, so the details sheet
/// fetches `get_vod_info` / `get_series_info` for the full metadata.
struct InfoTarget: Identifiable {
    let id = UUID()
    let kind: CatalogItem.Kind
    let itemID: String
    let title: String
    let subtitle: String?
    let artwork: URL?
    let url: URL?
    let ext: String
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
private struct TransientSourceData {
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
            case .live: return "dot.radiowaves.left.and.right"
            case .movies: return "film.fill"
            case .series: return "rectangle.stack.fill"
            }
        }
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
    @Published private(set) var categorySelection: [Section: CategorySelection] = [:]
    @Published private(set) var categories: [Section: [Category]] = [:]
    @Published private(set) var categoryCounts: [Section: [String: Int]] = [:]
    /// Provider folders the user chose not to show. Persisted per account and
    /// section, since category ids are provider-specific.
    @Published private(set) var hiddenCategories: [Section: Set<String>] = [:]
    @Published private(set) var catalog: [Section: [CatalogItem]] = [:]
    @Published private(set) var loading: Set<Section> = []
    @Published private(set) var errors: [Section: String] = [:]

    // Presentation
    @Published var playerItem: PlayerItem?
    @Published var seriesTarget: CatalogItem?
    /// Movie/series card that the user asked to inspect before playing.
    @Published var infoTarget: InfoTarget?
    /// Section whose category settings sheet is open, or nil when it is closed.
    @Published var categorySettingsSection: Section?
    /// Presented from the account menu to change provider without signing out.
    @Published var sourcePickerPresented = false
    /// Saved-source list for switching, renaming and adding connections.
    @Published var sourcesViewPresented = false
    /// ⌘K command palette. Kept here so it can be opened from any view,
    /// including the full-screen player where the top bar is not present.
    @Published var commandPalettePresented = false
    /// Incremented when a command asks the catalog search field to take focus.
    /// TopBarView observes this, so neither the palette nor the app menu needs
    /// to own the field's `FocusState`.
    @Published var focusSearchRequest = 0

    /// Close the palette (if open) before asking the catalog field for focus.
    /// ⌘F is a menu key equivalent, so AppKit can fire it before the palette's
    /// own key handling; closing here keeps both paths consistent.
    func focusCatalogSearch() {
        commandPalettePresented = false
        focusSearchRequest += 1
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
            genreItemsCache.removeAll()
            return
        }
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !Task.isCancelled else { return }
            guard self.activeSearchQuery != query else { return }
            self.activeSearchQuery = query
            self.itemsCache.removeAll()
            self.genreItemsCache.removeAll()
        }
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

    /// Reads cached feeds when every one is still fresh, otherwise fetches the
    /// configured XMLTV sources. Called when the Live pane appears and when the
    /// feed list changes.
    func loadEPGIfNeeded() async {
        let sources = normalizedEPGSourceURLs
        guard !sources.isEmpty else {
            epgGuide = nil
            epgWarning = nil
            epgError = "Add an XMLTV feed URL in Sources → EPG."
            return
        }
        let cached = sources.compactMap { EPGCache.load(source: $0) }
        guard cached.count == sources.count else {
            await reloadEPG()
            return
        }
        let guide = EPGGuide(feeds: cached)
        if epgGuide?.sourceURLs != guide.sourceURLs || epgGuide?.fetchedAt != guide.fetchedAt {
            epgGuide = guide
        }
        adoptGuideForPreview()
        epgError = nil
        epgWarning = nil
    }

    /// Manual refresh: bypasses the disk cache. Feeds download concurrently;
    /// a failed feed falls back to its cached guide when one exists. The token
    /// prevents a slow response for an old feed list from overwriting newer
    /// state.
    func reloadEPG() async {
        let sources = normalizedEPGSourceURLs
        guard !sources.isEmpty else {
            epgGuide = nil
            epgWarning = nil
            epgError = "Add an XMLTV feed URL in Sources → EPG."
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
            for (index, source) in sources.enumerated() {
                guard let url = Self.epgURL(from: source) else { continue }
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

        var feeds: [EPGFeed] = []
        var failures: [String] = []
        for (index, source) in sources.enumerated() {
            let host = URL(string: source)?.host ?? source
            guard let result = results[index] else {
                failures.append("\(host): not a valid http(s) URL")
                continue
            }
            switch result {
            case .success(let feed):
                feeds.append(feed)
                EPGCache.save(feed)
            case .failure(let error):
                if let cached = EPGCache.load(source: source, maxAge: .infinity) {
                    feeds.append(cached)
                    failures.append("\(host): \(error.localizedDescription) — using the cached guide")
                } else {
                    failures.append("\(host): \(error.localizedDescription)")
                }
            }
        }

        guard !feeds.isEmpty else {
            epgError = failures.joined(separator: "\n")
            return
        }
        epgGuide = EPGGuide(feeds: feeds)
        adoptGuideForPreview()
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
    /// "For You" samples randomly. Keep the sample stable until the catalog,
    /// favorites, finished history or hidden folders actually change.
    private var suggestionsCache: [Section: (signature: String, items: [CatalogItem])] = [:]
    /// Item totals after hidden categories are removed, rebuilt when either the
    /// catalog or the hidden set changes.
    private var visibleItemCountCache: [Section: Int] = [:]
    /// Filtered live channels are read several times per view pass, so keep the
    /// last result until one of its inputs actually changes.
    private var liveChannelsCache: (signature: String, channels: [CatalogItem])?
    private var liveCatalogRevision = 0
    private var searchDebounceTask: Task<Void, Never>?
    /// Credentials/playlist inputs for sources added with Remember off.
    private var transientSources: [String: TransientSourceData] = [:]

    /// Synthetic folder for streams the panel shipped without a category.
    static let uncategorizedID = "xtream:uncategorized"

    private let defaults = UserDefaults.standard
    private var libraryObserver: AnyCancellable?
    private let yearsFileURL: URL
    private var genresFileURL: URL
    /// Legacy single-playlist cache, migrated to a per-source file on launch.
    private let m3uFileURL: URL
    private let sourcesFileURL: URL
    private var metadataTask: Task<Void, Never>?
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
            self.objectWillChange.send()
        }
    }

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

            await load(.live)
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
            await load(.live, force: true)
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
                await load(.live, force: true)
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

    /// Swap in a connected source and throw away everything derived from the
    /// previous one. Catalog state is scoped by `accountID`, so no stale rows
    /// can leak in after a source change.
    private func install(_ newSession: Session) {
        sessionGeneration += 1
        liveCatalogRevision += 1
        liveChannelsCache = nil
        session = newSession
        Task { await ArtworkLoader.shared.cancelPending() }
        // A playing stream or open detail sheet belongs to the previous source.
        playerItem = nil
        seriesTarget = nil
        infoTarget = nil
        livePreviewID = nil
        liveQueue = []
        section = .live
        resetSearch()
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
        sourcePickerPresented = false
        sourcesViewPresented = false
        sourceKindBeforePicker = nil
        categorySettingsSection = nil
        metadataTask?.cancel()
        metadataLookup = nil
        movieGenres = [:]
        genreRows = [:]
        genreItemsCache.removeAll()

        hiddenCategories = Self.loadHiddenCategories(for: catalogAccount)
        genresFileURL = Self.metadataFileURL(
            for: catalogAccount,
            in: yearsFileURL.deletingLastPathComponent()
        )
        loadMovieGenres()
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
        seriesTarget = nil
        infoTarget = nil
        livePreviewID = nil
        liveQueue = []
        resetSearch()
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
        loading = []
        errors = [:]
        itemsCache.removeAll()
        visibleItemCountCache.removeAll()
        suggestionsCache.removeAll()
        categorySettingsSection = nil
        sourcePickerPresented = false
        sourcesViewPresented = false
        sourceKindBeforePicker = nil
        hiddenCategories = [:]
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
        guard supports(section), self.section != section else { return }
        self.section = section
        searchText = ""
        // Sections open on their provider folders.
        categorySelection.removeValue(forKey: section)
        resetLivePreview()
        if catalog[section] == nil && errors[section] == nil {
            Task { await load(section) }
        }
    }

    /// Open a provider folder.
    func openCategory(_ id: String) {
        categorySelection[section] = .category(id)
        itemsCache.removeAll()
        searchText = ""
        resetLivePreview()
    }

    /// Show every item in the section, ignoring folders.
    func showAllItems() {
        categorySelection[section] = .all
        itemsCache.removeAll()
        searchText = ""
        resetLivePreview()
    }

    /// Back to the folder grid.
    func backToCategories() {
        categorySelection.removeValue(forKey: section)
        itemsCache.removeAll()
        searchText = ""
        resetLivePreview()
    }

    func showFavorites() {
        categorySelection[section] = .favorites
        itemsCache.removeAll()
        searchText = ""
        resetLivePreview()
    }

    /// A different channel list means a different preview channel: drop the
    /// explicit choice so the pane falls back to the list's first row.
    private func resetLivePreview() {
        if section == .live { livePreviewID = nil }
    }

    func showContinueWatching() {
        categorySelection[section] = .continueWatching
        itemsCache.removeAll()
        searchText = ""
    }

    func showSuggested() {
        categorySelection[section] = .suggested
        itemsCache.removeAll()
        searchText = ""
    }

    /// Open the full poster grid for one provider-derived genre.
    func showGenre(_ key: String) {
        categorySelection[section] = .genre(key)
        itemsCache.removeAll()
        searchText = ""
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
        }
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
    /// titles teach us which genres the user likes; the actual suggestions are
    /// sampled from every visible title, then ordered by the section's sort.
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

        // Favorites are a stronger signal than something merely finished.
        var taste: [String: Int] = [:]
        for favorite in favorites {
            let item = all.first { $0.id == favorite.itemID } ?? favorite.catalogItem
            for key in genres(for: item, in: section) { taste[key, default: 0] += 2 }
        }
        for entry in watched {
            let item = all.first { $0.id == entry.itemID } ?? entry.catalogItem
            for key in genres(for: item, in: section) { taste[key, default: 0] += 1 }
        }

        var picks: [CatalogItem] = []
        if taste.isEmpty {
            // Some panels ship no usable genres. Starred folders are still a
            // better hint than picking blindly, but sample them at random too.
            let categories = library.favoriteCategories(for: section)
                .filter { isCategoryVisible($0, in: section) }
            let pool = visible.filter { item in
                guard let category = item.categoryID, categories.contains(category) else { return false }
                return !excludedIDs.contains(item.id)
            }
            picks = Array(pool.shuffled().prefix(60))
        } else {
            let scored = visible.compactMap { item -> (item: CatalogItem, score: Int)? in
                guard !excludedIDs.contains(item.id) else { return nil }
                let score = genres(for: item, in: section).reduce(0) { $0 + (taste[$1] ?? 0) }
                return score > 0 ? (item, score) : nil
            }
            // Keep the strongest matches, then randomise inside that pool so
            // the shelf changes without drifting away from the user's taste.
            let ranked = scored.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.id < rhs.item.id
            }
            let shortlist = Array(ranked.prefix(max(60, ranked.count / 4)))
            picks = shortlist.shuffled().prefix(60).map(\.item)
        }

        let result = sorted(picks, for: section)
        suggestionsCache[section] = (signature, result)
        return result
    }

    private func suggestionsSignature(for section: Section, library: LibraryStore) -> String {
        let stamp = catalogUpdatedAt[section]?.timeIntervalSince1970 ?? 0
        let hidden = (hiddenCategories[section] ?? []).sorted().map { String($0) }.joined(separator: ",")
        let favorites = library.favorites(for: section).map(\.id).joined(separator: ",")
        let watched = library.watched(for: section).map(\.id).joined(separator: ",")
        let genreStamp = section == .movies ? "\(movieGenres.count)" : "0"
        return "\(stamp)|\(sortOrder(for: section).rawValue)|\(hidden)|\(genreStamp)|\(favorites)|\(watched)"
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
        let all = catalog[section] ?? []
        let result: [CatalogItem]
        if id == Self.uncategorizedID {
            result = all.filter { isUncategorized($0) }
        } else {
            result = all.filter { $0.categoryID == id }
        }
        return Array(sorted(result, for: section).prefix(limit))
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

    /// Rebuilds the genre shelves from the current catalog. This is cheap
    /// enough to run when a batch of movie details arrives — it only walks the
    /// two VOD catalogs and the small hidden-folder set.
    private func rebuildGenreRows() {
        genreItemsCache.removeAll()
        var next: [Section: [GenreRowData]] = [:]
        for section in [Section.movies, .series] {
            var counts: [String: Int] = [:]
            var labels: [String: String] = [:]
            for item in catalog[section] ?? [] {
                guard isItemVisible(item, in: section) else { continue }
                for raw in rawGenres(for: item, in: section) {
                    guard let key = GenreCatalog.key(for: raw) else { continue }
                    counts[key, default: 0] += 1
                    if labels[key] == nil {
                        labels[key] = GenreCatalog.displayName(for: key, raw: raw)
                    }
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
    }

    func clearFilters() {
        searchText = ""
        categorySelection.removeValue(forKey: section)
    }

    func reloadCurrentSection() {
        Task { await load(section, force: true) }
    }

    // MARK: Loading

    func load(_ section: Section, force: Bool = false) async {
        guard let session else { return }
        guard !loading.contains(section) else { return }
        if !force, catalog[section] != nil { return }

        // First visit in this run: put the saved listing on screen straight
        // away. It is only refetched once it ages past the section's lifetime,
        // which keeps a relaunch from pulling ~22 MB of listings again.
        if !force, catalog[section] == nil, let savedAt = await restoreCatalog(section),
           Date().timeIntervalSince(savedAt) < catalogLifetime(section) {
            return
        }

        let generation = sessionGeneration
        loading.insert(section)
        errors[section] = nil
        // Don't compete with a detail pass for the panel's single connection
        // while a fresh catalog is being downloaded.
        if section == .movies {
            metadataTask?.cancel()
            metadataLookup = nil
        }
        // A stale request must not clear the new source's in-flight flag.
        defer {
            if generation == sessionGeneration { loading.remove(section) }
        }

        do {
            switch section {
            case .live:
                if let playlist = session.m3uPlaylist {
                    // M3U already contains the final URLs and group names.
                    // Prefix ids so they can't collide with Xtream's numeric
                    // stream ids in favorites or hidden-folder settings.
                    let groups = playlist.groups
                    categories[.live] = groups.map { Category(id: "m3u:\($0)", name: $0) }
                    catalog[.live] = playlist.channels.map { channel in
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
                    }
                } else if let api = session.api {
                    async let categoriesTask = api.liveCategories()
                    async let streamsTask = api.liveStreams()
                    let (cats, streams) = try await (categoriesTask, streamsTask)
                    guard generation == sessionGeneration else { return }
                    categories[.live] = cats
                    catalog[.live] = streams.map { stream in
                        CatalogItem(
                            id: stream.id,
                            kind: .live,
                            title: stream.name,
                            subtitle: nil,
                            image: mediaURL(stream.icon),
                            categoryID: stream.categoryID,
                            ext: "m3u8",
                            epgChannelID: stream.epgChannelID
                        )
                    }
                } else {
                    throw APIError.auth("No source is connected.")
                }

            case .movies:
                guard let api = session.api else {
                    categories[.movies] = []
                    catalog[.movies] = []
                    break
                }
                async let categoriesTask = api.vodCategories()
                async let streamsTask = api.vodStreams()
                let (cats, streams) = try await (categoriesTask, streamsTask)
                guard generation == sessionGeneration else { return }
                categories[.movies] = cats
                catalog[.movies] = streams.map { stream in
                    CatalogItem(
                        id: stream.id,
                        kind: .movie,
                        title: stream.name,
                        subtitle: stream.rating,
                        image: mediaURL(stream.icon),
                        categoryID: stream.categoryID,
                        ext: stream.containerExtension,
                        rating: Self.ratingValue(stream.rating),
                        year: Self.year(in: stream.name),
                        addedAt: Self.timestamp(stream.added)
                    )
                }

            case .series:
                guard let api = session.api else {
                    categories[.series] = []
                    catalog[.series] = []
                    break
                }
                async let categoriesTask = api.seriesCategories()
                async let streamsTask = api.seriesList()
                let (cats, list) = try await (categoriesTask, streamsTask)
                guard generation == sessionGeneration else { return }
                categories[.series] = cats
                catalog[.series] = list.map { series in
                    CatalogItem(
                        id: series.id,
                        kind: .series,
                        title: series.name,
                        subtitle: series.genre ?? series.rating,
                        image: mediaURL(series.cover),
                        categoryID: series.categoryID,
                        ext: "mp4",
                        rating: Self.ratingValue(series.rating),
                        year: Self.year(in: series.releaseDate),
                        addedAt: Self.timestamp(series.lastModified),
                        trailerID: Trailer.videoID(from: series.youtubeTrailer)
                    )
                }
            }

            // Folders the provider actually fills. Empty ones are dropped so the
            // grid is never a list of dead ends; streams without a category are
            // collected into a single folder at the end.
            var counts: [String: Int] = [:]
            var uncategorized = 0
            for item in catalog[section] ?? [] {
                if let id = item.categoryID, !id.isEmpty, id != "0" {
                    counts[id, default: 0] += 1
                } else {
                    uncategorized += 1
                }
            }

            var seen = Set<String>()
            var filled = (categories[section] ?? []).filter { category in
                guard (counts[category.id] ?? 0) > 0, !seen.contains(category.id) else { return false }
                seen.insert(category.id)
                return true
            }
            if uncategorized > 0 {
                counts[Self.uncategorizedID] = uncategorized
                filled.append(Category(id: Self.uncategorizedID, name: "Uncategorized"))
            }

            categories[section] = filled
            categoryCounts[section] = counts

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
    var artworkCacheScope: String {
        M3USource.fingerprint(catalogAccount)
    }

    /// Identifies whose cached catalog and folder preferences these are. Kept
    /// identical to the old `server|username` value for Xtream so existing data
    /// survives the source abstraction.
    private var catalogAccount: String {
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
        if isUncategorized(item) { return !hidden.contains(Self.uncategorizedID) }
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
        defaults.set(hidden.sorted(), forKey: Key.hiddenCategories(section, account: catalogAccount))
        visibleItemCountCache.removeValue(forKey: section)
        itemsCache.removeAll()
        rebuildGenreRows()
        // A folder that was open when it got hidden goes back to the overview.
        if case .category(let selected) = categorySelection[section], hidden.contains(selected) {
            categorySelection.removeValue(forKey: section)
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
        let query = activeSearchQuery
        let matchesQuery: (CatalogItem) -> Bool = { item in
            query.isEmpty || item.title.lowercased().contains(query)
        }

        switch categorySelection[section] {
        case .favorites:
            return LibraryStore.shared.favorites(for: section)
                .map(\.catalogItem)
                .filter { isItemVisible($0, in: section) && matchesQuery($0) }
        case .continueWatching:
            return LibraryStore.shared.resumeEntries(for: section)
                .map(\.catalogItem)
                .filter { isItemVisible($0, in: section) && matchesQuery($0) }
        case .suggested:
            return suggestions(for: section).filter(matchesQuery)
        case .genre(let key):
            return items(inGenre: key, for: section, limit: Int.max)
                .filter(matchesQuery)
        default:
            break
        }

        let key = cacheKey(for: section)
        if let cached = itemsCache[key] { return cached }

        let all = catalog[section] ?? []
        let result: [CatalogItem]
        switch categorySelection[section] {
        case .none:
            // Folder overview shows folders, unless the user is searching. If the
            // panel shipped no categories at all, fall back to a flat list.
            if !query.isEmpty {
                result = all.filter(matchesQuery)
            } else {
                result = hasFolders(section) ? [] : all
            }
        case .all:
            result = all.filter(matchesQuery)
        case .category(let id):
            if id == Self.uncategorizedID {
                result = all.filter { isUncategorized($0) && matchesQuery($0) }
            } else {
                result = all.filter { $0.categoryID == id && matchesQuery($0) }
            }
        case .favorites, .continueWatching, .suggested, .genre:
            result = []
        }

        if itemsCache.count > 12 { itemsCache.removeAll() }
        let ordered = sorted(visibleOnly(result, in: section), for: section)
        itemsCache[key] = ordered
        return ordered
    }

    /// Drops titles that belong to a hidden provider folder.
    private func visibleOnly(_ items: [CatalogItem], in section: Section) -> [CatalogItem] {
        guard let hidden = hiddenCategories[section], !hidden.isEmpty else { return items }
        return items.filter { isItemVisible($0, in: section) }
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
        case .favorites, .continueWatching:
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
        objectWillChange.send()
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

        /// Titles the provider didn't rate or date sink below the rest instead
        /// of ranking as zero.
        func ranked<T: Comparable>(_ value: (CatalogItem) -> T?, ascending: Bool) -> [CatalogItem] {
            items.sorted { lhs, rhs in
                switch (value(lhs), value(rhs)) {
                case let (left?, right?):
                    if left != right { return ascending ? left < right : left > right }
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                case (nil, nil):
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                case (nil, _):
                    return false
                case (_, nil):
                    return true
                }
            }
        }

        switch order {
        case .provider:
            return items
        case .nameAscending:
            return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .nameDescending:
            return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedDescending }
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

        guard section == .movies else { metadataLookup = nil; return }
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
        guard let detail = try? await api.movieInfo(id: id) else { return (nil, "") }
        let year = year(in: detail.info?.year) ?? year(in: detail.info?.releaseDate)
        let genres = detail.info?.genre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (year, genres)
    }

    private func loadMovieGenres() {
        guard let data = try? Data(contentsOf: genresFileURL),
              let stored = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        movieGenres = stored
    }

    private func saveMovieGenres() {
        guard let data = try? JSONEncoder().encode(movieGenres) else { return }
        try? data.write(to: genresFileURL, options: .atomic)
    }

    private func saveMovieYears() {
        guard let data = try? JSONEncoder().encode(movieYears) else { return }
        try? data.write(to: yearsFileURL, options: .atomic)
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

    private func isUncategorized(_ item: CatalogItem) -> Bool {
        guard let id = item.categoryID else { return true }
        return id.isEmpty || id == "0"
    }

    // MARK: Live browsing

    /// Channels for the live pane. Unlike the VOD sections there is no folder
    /// grid here — the sidebar categories are the folders — so an explicit
    /// "no selection" means every channel rather than nothing.
    func liveChannels() -> [CatalogItem] {
        let selection = String(describing: categorySelection[.live])
        let hidden = (hiddenCategories[.live] ?? []).sorted().joined(separator: ",")
        let favorites = LibraryStore.shared.favorites(for: .live).map(\.id).joined(separator: ",")
        let signature = "\(liveCatalogRevision)|\(favorites)|\(activeSearchQuery)|\(selection)|\(hidden)"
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
                channels = all.filter { isUncategorized($0) && matches($0) }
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
            guide.channel(epgID: item.epgChannelID, title: item.title)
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
        }
        return "\(section.rawValue)|\(selection)|\(sortOrder(for: section).rawValue)|\(activeSearchQuery)"
    }

    func categoryName(for id: String?, in section: Section) -> String? {
        guard let id else { return nil }
        return categoryList(for: section).first { $0.id == id }?.name
    }

    // MARK: Playback

    func activate(_ item: CatalogItem) {
        switch item.kind {
        case .live:
            playLive(item)
        case .movie:
            play(.movie, item: item, subtitle: item.subtitle)
        case .series:
            // Continue-watching rows replay the episode directly; catalog rows
            // open the season picker.
            if item.startAt != nil,
               let entry = LibraryStore.shared.resumeEntry(kind: .series, itemID: item.id) {
                playResume(entry)
            } else {
                seriesTarget = item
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

    /// Open the details sheet for a card without starting playback.
    func showInfo(for item: CatalogItem) {
        guard item.kind != .live else { return }
        infoTarget = InfoTarget(
            kind: item.kind,
            itemID: item.id,
            title: item.title,
            subtitle: item.subtitle,
            artwork: item.image,
            url: streamURL(for: item),
            ext: item.ext
        )
    }

    private func playResume(_ entry: ResumeEntry) {
        guard let api = session?.api else { return }
        let kind: XtreamAPI.StreamKind = entry.kind == .series ? .series : .movie
        guard let url = api.streamURL(kind, id: entry.itemID, ext: entry.ext) else { return }
        playerItem = PlayerItem(
            kind: entry.kind,
            itemID: entry.itemID,
            title: entry.title,
            subtitle: entry.subtitle,
            url: url,
            artwork: entry.image.flatMap(URL.init(string:)),
            ext: entry.ext,
            seriesID: entry.seriesID,
            seriesTitle: entry.playerSubtitle,
            season: entry.season,
            episodeNum: entry.episodeNum,
            startAt: entry.position
        )
    }

    func playEpisode(_ episode: Episode, seriesTitle: String, seriesID: String?, artwork: URL?) {
        guard let api = session?.api,
              let url = api.streamURL(.series, id: episode.id, ext: episode.containerExtension) else { return }
        seriesTarget = nil
        infoTarget = nil
        let resume = LibraryStore.shared.resumeEntry(kind: .series, itemID: episode.id)
        let label = "S\(episode.season) · E\(episode.episodeNum)"
        playerItem = PlayerItem(
            kind: .series,
            itemID: episode.id,
            title: episode.title,
            subtitle: seriesTitle.isEmpty ? label : "\(seriesTitle) — \(label)",
            url: url,
            artwork: artwork,
            ext: episode.containerExtension,
            seriesID: seriesID,
            seriesTitle: seriesTitle,
            season: episode.season,
            episodeNum: episode.episodeNum,
            startAt: resume?.position
        )
    }

    private func play(_ kind: CatalogItem.Kind, item: CatalogItem, subtitle: String?) {
        guard let url = streamURL(for: item) else { return }
        let resume = LibraryStore.shared.resumeEntry(kind: item.kind, itemID: item.id)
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
            startAt: resume?.position ?? item.startAt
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

    /// Trailer id the listing already carries. Series ship one in `get_series`;
    /// movies only in `get_vod_info`.
    func catalogTrailerID(for kind: CatalogItem.Kind, itemID: String) -> String? {
        let section: Section = kind == .series ? .series : .movies
        return catalog[section]?.first { $0.id == itemID }?.trailerID
    }

    // MARK: Helpers

    func mediaURL(_ raw: String?) -> URL? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        // Panels are sloppy: quotes, escaped slashes and stray spaces are common.
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        value = value.replacingOccurrences(of: "\\/", with: "/")
        guard value.lowercased() != "null", !value.isEmpty else { return nil }

        if value.hasPrefix("//"), let base = session?.baseURL {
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

        guard let base = session?.baseURL else { return nil }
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
