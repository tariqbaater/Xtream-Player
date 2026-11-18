import Foundation
import Combine

// MARK: - Display model

/// A single row in the grid, normalised across Live / Movies / Series.
struct CatalogItem: Identifiable, Hashable {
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
    @Published private(set) var catalog: [Section: [CatalogItem]] = [:]
    @Published private(set) var loading: Set<Section> = []
    @Published private(set) var errors: [Section: String] = [:]

    // Presentation
    @Published var playerItem: PlayerItem?
    @Published var seriesTarget: CatalogItem?
    /// Movie/series card that the user asked to inspect before playing.
    @Published var infoTarget: InfoTarget?

    // Live browsing
    /// Channel shown in the right-pane preview. nil falls back to the first row.
    @Published var livePreviewID: String?
    /// Channels the running live player was started from, for channel stepping.
    @Published private(set) var liveQueue: [CatalogItem] = []
    @Published private(set) var liveQueueTitle = "All live"

    /// Filtered rows are recomputed per body pass otherwise; large panels ship
    /// tens of thousands of titles, so cache by section + folder + query.
    private var itemsCache: [String: [CatalogItem]] = [:]

    /// Synthetic folder for streams the panel shipped without a category.
    static let uncategorizedID = "xtream:uncategorized"

    private let defaults = UserDefaults.standard
    private var libraryObserver: AnyCancellable?

    private enum Key {
        static let server = "server"
        static let username = "username"
        static let password = "password"
        static let remember = "rememberPassword"
    }

    init() {
        server = UserDefaults.standard.string(forKey: Key.server) ?? ""
        username = UserDefaults.standard.string(forKey: Key.username) ?? ""
        password = UserDefaults.standard.string(forKey: Key.password) ?? ""
        rememberPassword = UserDefaults.standard.object(forKey: Key.remember) as? Bool ?? true

        // Favorites and resume entries live in LibraryStore, but the sidebar,
        // folder grid and suggestions are driven by AppState — mirror changes.
        libraryObserver = LibraryStore.shared.objectWillChange.sink { [weak self] _ in
            guard let self else { return }
            self.itemsCache.removeAll()
            self.objectWillChange.send()
        }
    }

    // MARK: Login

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

            // Fresh catalog for the new session.
            section = .live
            searchText = ""
            categorySelection = [:]
            categoryCounts = [:]
            categories = [:]
            catalog = [:]
            errors = [:]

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
        loading = []
        errors = [:]
        itemsCache.removeAll()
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
        LibraryStore.shared.favoriteCount(for: section)
    }

    func resumeCount(for section: Section) -> Int {
        LibraryStore.shared.resumeEntries(for: section).count
    }

    func suggestionCount(for section: Section) -> Int {
        suggestions(for: section).count
    }

    /// Titles from the folder the user starred something in. Entirely local, so
    /// it works even when the panel returns no genre or rating metadata.
    func suggestions(for section: Section) -> [CatalogItem] {
        let library = LibraryStore.shared
        let categories = library.favoriteCategories(for: section)
        guard !categories.isEmpty else { return [] }
        let all = catalog[section] ?? []
        var picks: [CatalogItem] = []
        picks.reserveCapacity(60)
        for item in all {
            guard picks.count < 60 else { break }
            guard let category = item.categoryID, categories.contains(category) else { continue }
            guard !library.isFavorite(item) else { continue }
            if library.resumeEntry(kind: item.kind, itemID: item.id)?.isFinished == true { continue }
            picks.append(item)
        }
        return picks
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
                        ext: stream.containerExtension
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
                        ext: "mp4"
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

            // A folder can disappear after a reload; don't strand the user in it.
            if case .category(let id) = categorySelection[section],
               !filled.contains(where: { $0.id == id }) {
                categorySelection.removeValue(forKey: section)
            }

            itemsCache.removeAll()
        } catch {
            errors[section] = message(for: error)
        }
    }

    // MARK: Queries

    func categoryList(for section: Section) -> [Category] {
        categories[section] ?? []
    }

    func isLoading(_ section: Section) -> Bool {
        loading.contains(section)
    }

    func error(for section: Section) -> String? {
        errors[section]
    }

    func itemCount(for section: Section) -> Int {
        catalog[section]?.count ?? 0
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
                .filter(matchesQuery)
        case .continueWatching:
            return LibraryStore.shared.resumeEntries(for: section)
                .map(\.catalogItem)
                .filter(matchesQuery)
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
        itemsCache[key] = result
        return result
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
                .filter(matches)
        case .category(let id):
            if id == Self.uncategorizedID {
                return all.filter { isUncategorized($0) && matches($0) }
            }
            return all.filter { $0.categoryID == id && matches($0) }
        default:
            return all.filter(matches)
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
        return "\(section.rawValue)|\(selection)|\(searchText)"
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
