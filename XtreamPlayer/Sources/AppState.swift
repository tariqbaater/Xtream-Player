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
    case favorites
    case continueWatching
    case suggested

    /// Short stable tag for cache keys and task identities.
    var cacheTag: String {
        switch self {
        case .all: return "*"
        case .category(let id): return id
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

struct Session {
    let api: XtreamAPI
    let username: String
    let status: String
    let expiry: String
    let maxConnections: String
    let activeConnections: String
    let host: String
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
    @Published var server: String
    @Published var username: String
    @Published var password: String
    @Published var rememberPassword: Bool

    /// Reuse the saved sign-in on the next launch. Sign Out clears it, as does
    /// turning it off here.
    @Published var staySignedIn: Bool {
        didSet { UserDefaults.standard.set(staySignedIn, forKey: Key.staySignedIn) }
    }

    @Published private(set) var isLoggingIn = false
    @Published private(set) var loginError: String?

    // Session
    @Published private(set) var session: Session?

    // Browsing
    @Published var section: Section = .live
    @Published var searchText = "" {
        didSet { itemsCache.removeAll() }
    }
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

    // Sorting
    @Published private(set) var sortOrders: [Section: SortOrder] = [:]
    /// Release years read from `get_vod_info`, keyed by stream id. The catalog
    /// list endpoint doesn't carry a year for movies.
    @Published private(set) var movieYears: [String: Int] = [:]
    /// Non-nil while a movie listing is still being annotated with years.
    @Published private(set) var yearLookup: YearLookup?

    // Live browsing
    /// Channel shown in the right-pane preview. nil falls back to the first row.
    @Published var livePreviewID: String?
    /// Channels the running live player was started from, for channel stepping.
    @Published private(set) var liveQueue: [CatalogItem] = []
    @Published private(set) var liveQueueTitle = "All live"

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
    /// Item totals after hidden categories are removed, rebuilt when either the
    /// catalog or the hidden set changes.
    private var visibleItemCountCache: [Section: Int] = [:]

    /// Synthetic folder for streams the panel shipped without a category.
    static let uncategorizedID = "xtream:uncategorized"

    private let defaults = UserDefaults.standard
    private var libraryObserver: AnyCancellable?
    private let yearsFileURL: URL
    private var yearTask: Task<Void, Never>?

    private enum Key {
        static let server = "server"
        static let username = "username"
        static let password = "password"
        static let remember = "rememberPassword"
        /// Cleared by Sign Out, so the saved credentials are not reused.
        static let staySignedIn = "staySignedIn"
        static func sort(_ section: Section) -> String { "sort.\(section.rawValue)" }
        static func hiddenCategories(_ section: Section, account: String) -> String {
            "hiddenCategories.\(account).\(section.rawValue)"
        }
        /// The account-agnostic key used before choices were scoped per account.
        static func legacyHiddenCategories(_ section: Section) -> String {
            "hiddenCategories.\(section.rawValue)"
        }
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

    init() {
        server = UserDefaults.standard.string(forKey: Key.server) ?? ""
        username = UserDefaults.standard.string(forKey: Key.username) ?? ""
        password = UserDefaults.standard.string(forKey: Key.password) ?? ""
        rememberPassword = UserDefaults.standard.object(forKey: Key.remember) as? Bool ?? true
        staySignedIn = UserDefaults.standard.object(forKey: Key.staySignedIn) as? Bool ?? true

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = support.appendingPathComponent("XtreamPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        yearsFileURL = folder.appendingPathComponent("movie-years.json")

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

        // Favorites and resume entries live in LibraryStore, but the sidebar,
        // folder grid and suggestions are driven by AppState — mirror changes.
        libraryObserver = LibraryStore.shared.objectWillChange.sink { [weak self] _ in
            guard let self else { return }
            self.itemsCache.removeAll()
            self.objectWillChange.send()
        }
    }

    // MARK: Login

    /// Reuses the saved sign-in on launch. The panel has no long-lived token —
    /// every `player_api.php` call carries the credentials — so "stay signed
    /// in" means checking them once at startup instead of asking again.
    func restoreSessionIfPossible() async {
        guard !didAttemptRestore else { return }
        didAttemptRestore = true

        guard session == nil,
              !isLoggingIn,
              staySignedIn,
              rememberPassword,
              !username.trimmingCharacters(in: .whitespaces).isEmpty,
              !password.isEmpty else { return }

        isRestoringSession = true
        defer { isRestoringSession = false }
        await login()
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

            session = Session(
                api: api,
                username: user.username.isEmpty ? trimmedUser : user.username,
                status: user.status,
                expiry: user.expiryLabel,
                maxConnections: user.maxConnections ?? "—",
                activeConnections: user.activeCons ?? "—",
                host: api.baseURL.host ?? trimmedServer
            )

            defaults.set(trimmedServer, forKey: Key.server)
            defaults.set(trimmedUser, forKey: Key.username)
            defaults.set(rememberPassword, forKey: Key.remember)
            if rememberPassword {
                defaults.set(password, forKey: Key.password)
            } else {
                defaults.removeObject(forKey: Key.password)
            }
            staySignedIn = rememberPassword

            // Fresh catalog for the new session.
            section = .live
            searchText = ""
            categorySelection = [:]
            categoryCounts = [:]
            categories = [:]
            catalog = [:]
            errors = [:]
            catalogUpdatedAt = [:]
            itemsCache.removeAll()
            visibleItemCountCache.removeAll()
            categorySettingsSection = nil
            // Account-scoped: a different panel gets its own show/hide choices.
            hiddenCategories = Self.loadHiddenCategories(for: catalogAccount)

            await load(.live)
        } catch {
            loginError = message(for: error)
        }
    }

    func logout() {
        session = nil
        playerItem = nil
        seriesTarget = nil
        infoTarget = nil
        livePreviewID = nil
        liveQueue = []
        searchText = ""
        categorySelection = [:]
        categoryCounts = [:]
        categories = [:]
        catalog = [:]
        catalogUpdatedAt = [:]
        loading = []
        errors = [:]
        itemsCache.removeAll()
        visibleItemCountCache.removeAll()
        categorySettingsSection = nil
        // The choice stays on disk for this account; the next sign-in reloads
        // whichever account's set applies.
        hiddenCategories = [:]

        // Signing out means the next launch asks again.
        staySignedIn = false
        defaults.removeObject(forKey: Key.password)

        CatalogCache.clear()
        Task { await ArtworkLoader.shared.clear() }
    }

    // MARK: Navigation

    func select(_ section: Section) {
        guard self.section != section else { return }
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

    /// Titles from the folder the user starred something in. Entirely local, so
    /// it works even when the panel returns no genre or rating metadata.
    func suggestions(for section: Section) -> [CatalogItem] {
        let library = LibraryStore.shared
        let categories = library.favoriteCategories(for: section)
            .filter { isCategoryVisible($0, in: section) }
        guard !categories.isEmpty else { return [] }
        let all = catalog[section] ?? []
        var picks: [CatalogItem] = []
        picks.reserveCapacity(60)
        for item in all {
            guard picks.count < 60 else { break }
            guard let category = item.categoryID, categories.contains(category) else { continue }
            guard isItemVisible(item, in: section) else { continue }
            guard !library.isFavorite(item) else { continue }
            if library.resumeEntry(kind: item.kind, itemID: item.id)?.isFinished == true { continue }
            picks.append(item)
        }
        return sorted(picks, for: section)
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
        if !force, catalog[section] == nil, let savedAt = restoreCatalog(section),
           Date().timeIntervalSince(savedAt) < catalogLifetime(section) {
            return
        }

        loading.insert(section)
        errors[section] = nil
        defer { loading.remove(section) }

        let api = session.api

        do {
            switch section {
            case .live:
                async let categoriesTask = api.liveCategories()
                async let streamsTask = api.liveStreams()
                let (cats, streams) = try await (categoriesTask, streamsTask)
                categories[.live] = cats
                catalog[.live] = streams.map { stream in
                    CatalogItem(
                        id: stream.id,
                        kind: .live,
                        title: stream.name,
                        subtitle: nil,
                        image: mediaURL(stream.icon),
                        categoryID: stream.categoryID,
                        ext: "m3u8"
                    )
                }

            case .movies:
                async let categoriesTask = api.vodCategories()
                async let streamsTask = api.vodStreams()
                let (cats, streams) = try await (categoriesTask, streamsTask)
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
                async let categoriesTask = api.seriesCategories()
                async let streamsTask = api.seriesList()
                let (cats, list) = try await (categoriesTask, streamsTask)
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

            // A folder can disappear after a reload, or be hidden in settings;
            // don't strand the user in it.
            if case .category(let id) = categorySelection[section],
               !filled.contains(where: { $0.id == id }) || !isCategoryVisible(id, in: section) {
                categorySelection.removeValue(forKey: section)
            }

            itemsCache.removeAll()
            visibleItemCountCache.removeValue(forKey: section)
        } catch {
            // A saved listing is still usable (playback goes straight to the
            // panel), so only report the failure when there is nothing to show.
            if catalog[section] == nil {
                errors[section] = message(for: error)
            }
        }
    }

    // MARK: Catalog cache

    /// Server + account the cached rows belong to.
    private var catalogAccount: String {
        let host = server.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(host)|\(user)"
    }

    /// How long a saved listing stays current. Live lists churn as matches come
    /// and go; a VOD catalog changes slowly, so it can live for a day.
    private func catalogLifetime(_ section: Section) -> TimeInterval {
        switch section {
        case .live: return 6 * 60 * 60
        case .movies, .series: return 24 * 60 * 60
        }
    }

    /// Loads a section's disk copy into memory and returns when it was written.
    private func restoreCatalog(_ section: Section) -> Date? {
        guard let snapshot = CatalogCache.load(section, account: catalogAccount) else { return nil }
        catalog[section] = snapshot.items
        categories[section] = snapshot.categories
        categoryCounts[section] = snapshot.counts
        catalogUpdatedAt[section] = snapshot.savedAt
        itemsCache.removeAll()
        visibleItemCountCache.removeValue(forKey: section)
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
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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
        case .favorites, .continueWatching, .suggested:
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

    /// Non-nil while a movie listing is being annotated with release years.
    struct YearLookup: Equatable {
        var done: Int
        var total: Int

        var isComplete: Bool { done >= total }
    }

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
        case .none, .all, .category, .suggested:
            return true
        }
    }

    func setSort(_ order: SortOrder, for section: Section) {
        guard sortOrder(for: section) != order else { return }
        sortOrders[section] = order
        defaults.set(order.rawValue, forKey: Key.sort(section))
        itemsCache.removeAll()
        objectWillChange.send()
    }

    /// Release year for an item, preferring what the provider's detail endpoint
    /// returned for movies.
    func year(for item: CatalogItem) -> Int? {
        if item.kind == .movie, let known = movieYears[item.id] { return known }
        return item.year
    }

    /// Identity for the current listing so a `.task` can restart the year
    /// lookup when the user changes folder, search or sort.
    var yearLookupTrigger: String {
        "\(section.rawValue)|\(sortOrder(for: .movies).rawValue)|\(categorySelection[.movies]?.cacheTag ?? "-")|\(searchText)"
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

    // MARK: Movie years

    /// The catalog list endpoint has no year for movies, so a year sort asks
    /// `get_vod_info` item by item. That is slow, so it runs in the background
    /// for the visible listing only, four at a time, and the answers are cached
    /// on disk. Cancelled as soon as the user leaves the listing or plays
    /// something (the panel's single connection belongs to playback).
    func prepareMovieYears() async {
        guard section == .movies, sortOrder(for: .movies).needsYears else {
            yearLookup = nil
            return
        }
        guard let api = session?.api else { yearLookup = nil; return }

        let pending = items(for: .movies)
            .map(\.id)
            .filter { movieYears[$0] == nil }
            .prefix(2000)
        guard !pending.isEmpty else { yearLookup = nil; return }

        let total = pending.count
        var done = 0
        var batch: [String: Int] = [:]
        yearLookup = YearLookup(done: 0, total: total)

        await withTaskGroup(of: (String, Int?).self) { group in
            let concurrency = 4
            var iterator = pending.makeIterator()
            var inFlight = 0
            while inFlight < concurrency, let id = iterator.next() {
                group.addTask { (id, await Self.fetchYear(api: api, id: id)) }
                inFlight += 1
            }

            while inFlight > 0, let (id, year) = await group.next() {
                inFlight -= 1
                if Task.isCancelled { group.cancelAll(); break }
                done += 1
                if let year { batch[id] = year }

                if batch.count >= 12 {
                    movieYears.merge(batch) { _, new in new }
                    batch.removeAll()
                    itemsCache.removeAll()
                    yearLookup = YearLookup(done: done, total: total)
                }
                if done % 120 == 0 { saveMovieYears() }

                if playerItem != nil { group.cancelAll(); break }

                if let next = iterator.next() {
                    group.addTask { (next, await Self.fetchYear(api: api, id: next)) }
                    inFlight += 1
                }
            }
        }

        if !batch.isEmpty {
            movieYears.merge(batch) { _, new in new }
            itemsCache.removeAll()
        }
        yearLookup = nil
        saveMovieYears()
    }

    private nonisolated static func fetchYear(api: XtreamAPI, id: String) async -> Int? {
        guard let detail = try? await api.movieInfo(id: id) else { return nil }
        return year(in: detail.info?.year) ?? year(in: detail.info?.releaseDate)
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
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches: (CatalogItem) -> Bool = { item in
            query.isEmpty || item.title.lowercased().contains(query)
        }
        let all = catalog[.live] ?? []

        switch categorySelection[.live] {
        case .favorites:
            return LibraryStore.shared.favorites(for: .live)
                .map(\.catalogItem)
                .filter { isItemVisible($0, in: .live) && matches($0) }
        case .category(let id):
            if id == Self.uncategorizedID {
                return all.filter { isUncategorized($0) && matches($0) }
            }
            return all.filter { $0.categoryID == id && matches($0) }
        default:
            return all.filter { isItemVisible($0, in: .live) && matches($0) }
        }
    }

    /// Channel shown in the preview: the explicit choice, else the list's head.
    var livePreview: CatalogItem? {
        let channels = liveChannels()
        return channels.first { $0.id == livePreviewID } ?? channels.first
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
        case .favorites: selection = "fav"
        case .continueWatching: selection = "resume"
        case .suggested: selection = "suggested"
        }
        return "\(section.rawValue)|\(selection)|\(sortOrder(for: section).rawValue)|\(searchText)"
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
            seriesTitle: entry.kind == .series ? entry.subtitle : nil,
            season: entry.season,
            episodeNum: entry.episodeNum,
            startAt: entry.position
        )
    }

    func playEpisode(_ episode: Episode, seriesTitle: String, seriesID: String?, artwork: URL?) {
        guard let api = session?.api,
              let url = api.streamURL(.series, id: episode.id, ext: episode.containerExtension) else { return }
        seriesTarget = nil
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

    private func play(_ kind: XtreamAPI.StreamKind, item: CatalogItem, subtitle: String?) {
        guard let api = session?.api,
              let url = api.streamURL(kind, id: item.id, ext: item.ext) else { return }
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

        if value.hasPrefix("//"), let base = session?.api.baseURL {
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

        guard let base = session?.api.baseURL else { return nil }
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
