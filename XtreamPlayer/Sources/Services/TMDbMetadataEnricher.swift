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

    struct LogoResult {
        let logo: URL?
        let resolution: TMDbMovieResolution?
        /// False when TMDb could not answer (a failed lookup or a failed
        /// image request). The caller must then not remember "no logo".
        let isDefinitive: Bool
    }

    /// Resolves the title (when needed) and picks the best logo: English
    /// first, then the highest-rated upload. Returns nil logo when TMDb has
    /// none, so the caller can fall back to typed title text.
    static func loadLogo(
        item: CatalogItem,
        credential: TMDbCredential,
        knownTMDBID: Int?,
        cacheKey: String,
        fingerprint: String
    ) async -> LogoResult? {
        var resolution: TMDbMovieResolution?
        var tmdbID = knownTMDBID

        if tmdbID == nil {
            switch item.kind {
            case .movie:
                resolution = await TMDbService.resolveMovie(
                    item: item, key: cacheKey, fingerprint: fingerprint, credential: credential
                )
            case .series:
                resolution = await TMDbService.resolveTV(
                    item: item, key: cacheKey, fingerprint: fingerprint, credential: credential
                )
            case .live:
                return nil
            }
            tmdbID = resolution?.tmdbID
        }
        guard let tmdbID else {
            return LogoResult(
                logo: nil,
                resolution: resolution,
                isDefinitive: resolution?.state != .failed
            )
        }

        let media: TMDbMedia = item.kind == .movie ? .movie : .tv
        let logos: [TMDbLogo]
        do {
            logos = try await TMDbService.logos(media: media, id: tmdbID, credential: credential)
        } catch {
            return LogoResult(logo: nil, resolution: resolution, isDefinitive: false)
        }
        guard let best = bestLogo(in: logos) else {
            return LogoResult(logo: nil, resolution: resolution, isDefinitive: true)
        }

        AppLog.tmdb.info("logo loaded media=\(media.rawValue, privacy: .public) id=\(tmdbID, privacy: .public)")
        return LogoResult(
            logo: TMDbService.imageURL(path: best.filePath, size: HeroLogoRules.tmdbLogoSize(aspectRatio: best.aspectRatio)),
            resolution: resolution,
            isDefinitive: true
        )
    }

    private static func bestLogo(in logos: [TMDbLogo]) -> TMDbLogo? {
        let english = logos.filter { $0.language == "en" }
        let pool = english.isEmpty ? logos : english
        return pool.sorted {
            if $0.voteAverage != $1.voteAverage { return $0.voteAverage > $1.voteAverage }
            return $0.aspectRatio > $1.aspectRatio
        }.first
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
