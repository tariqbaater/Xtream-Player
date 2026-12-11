import Foundation

/// Provider payload for one catalog section, before normalisation.
enum CatalogPayload: Sendable {
    case m3u([M3UChannel], [Category])
    case live([LiveStream], [Category])
    case movies([VODStream], [Category])
    case series([SeriesItem], [Category])
    case empty
}

/// Fetches and normalises one section's listing. Split out of
/// `AppState.load(_:)` so the network shape of each section lives in one place;
/// session/generation bookkeeping stays with the caller.
enum CatalogRepository {
    static func fetch(section: AppState.Section, session: Session) async throws -> CatalogPayload {
        switch section {
        case .live:
            if let playlist = session.m3uPlaylist {
                // M3U already contains the final URLs and group names.
                // Prefix ids so they can't collide with Xtream's numeric
                // stream ids in favorites or hidden-folder settings.
                let groups = playlist.groups.map { Category(id: "m3u:\($0)", name: $0) }
                return .m3u(playlist.channels, groups)
            } else if let api = session.api {
                async let categoriesTask = api.liveCategories()
                async let streamsTask = api.liveStreams()
                let (cats, streams) = try await (categoriesTask, streamsTask)
                return .live(streams, cats)
            } else {
                throw APIError.auth("No source is connected.")
            }

        case .movies:
            guard let api = session.api else { return .empty }
            async let categoriesTask = api.vodCategories()
            async let streamsTask = api.vodStreams()
            let (cats, streams) = try await (categoriesTask, streamsTask)
            return .movies(streams, cats)

        case .series:
            guard let api = session.api else { return .empty }
            async let categoriesTask = api.seriesCategories()
            async let streamsTask = api.seriesList()
            let (cats, list) = try await (categoriesTask, streamsTask)
            return .series(list, cats)
        }
    }

    /// Normalises a payload into display items plus organised folders. Runs in
    /// the caller's detached pass; the work itself is pure.
    static func normalize(
        _ payload: CatalogPayload,
        baseURL: URL?
    ) -> (items: [CatalogItem], categories: [Category], counts: [String: Int]) {
        let items: [CatalogItem]
        let providerCategories: [Category]
        switch payload {
        case .m3u(let channels, let cats):
            items = AppState.normalizedItems(channels)
            providerCategories = cats
        case .live(let streams, let cats):
            items = AppState.normalizedItems(streams, baseURL: baseURL)
            providerCategories = cats
        case .movies(let streams, let cats):
            items = AppState.normalizedItems(streams, baseURL: baseURL)
            providerCategories = cats
        case .series(let list, let cats):
            items = AppState.normalizedItems(list, baseURL: baseURL)
            providerCategories = cats
        case .empty:
            items = []
            providerCategories = []
        }
        // Drop empty folders and fold category-less rows into one.
        let organized = AppState.organizedCategories(providerCategories, items: items)
        return (items, organized.categories, organized.counts)
    }
}
