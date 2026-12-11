import Foundation

/// Network side of TMDb series enrichment: resolve the show once, then fetch a
/// season and its content rating. Persistence stays with the caller, which owns
/// the cache and the published state the views observe.
enum TMDbMetadataEnricher {
    struct SeasonResult {
        let season: TMDbSeason
        let rating: String?
        let resolution: TMDbMovieResolution?
    }

    static func loadSeason(
        item: CatalogItem,
        season number: Int,
        credential: TMDbCredential,
        knownTMDBID: Int?,
        cacheKey: String,
        fingerprint: String,
        includeRating: Bool
    ) async -> SeasonResult? {
        var resolution: TMDbMovieResolution?
        var tmdbID = knownTMDBID

        if tmdbID == nil {
            resolution = await TMDbService.resolveTV(
                item: item,
                key: cacheKey,
                fingerprint: fingerprint,
                credential: credential
            )
            tmdbID = resolution?.tmdbID
        }
        guard let tmdbID else { return nil }

        guard let season = try? await TMDbService.season(
            seriesID: tmdbID, number: number, credential: credential
        ) else {
            AppLog.tmdb.error("season fetch failed show=\\(tmdbID, privacy: .public) season=\\(number, privacy: .public)")
            return nil
        }

        let rating = includeRating
            ? try? await TMDbService.contentRating(seriesID: tmdbID, credential: credential)
            : nil

        AppLog.tmdb.info(
            "season loaded show=\\(tmdbID, privacy: .public) season=\\(number, privacy: .public) episodes=\\(season.episodes.count, privacy: .public)"
        )
        return SeasonResult(season: season, rating: rating, resolution: resolution)
    }
}
