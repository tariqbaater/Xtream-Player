import Foundation

private struct TMDbSearchResponse: Decodable {
    let results: [TMDbMovieResult]
}


private struct TMDbCreditsResponse: Decodable {
    let cast: [TMDbCastMember]
}

private struct TMDbTVSearchResponse: Decodable {
    let results: [TMDbTVResult]
}

private struct TMDbImagesResponse: Decodable {
    let logos: [TMDbLogo]
}

enum TMDbService {
    private static let baseURL = URL(string: "https://api.themoviedb.org/3")!
    private static let imageBase = "https://image.tmdb.org/t/p/"

    static func imageURL(path: String?, size: String = "w500") -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return URL(string: imageBase + size + path)
    }

    /// Works with both the current read access token (Bearer) and legacy v3
    /// API keys (query parameter). Verification picks the style once so later
    /// calls never need to guess.
    static func validate(_ rawKey: String) async throws -> TMDbCredential {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw TMDbError.emptyKey }

        let candidates: [TMDbCredential]
        if key.hasPrefix("eyJ") || key.contains(".") {
            candidates = [TMDbCredential(value: key, style: .bearer)]
        } else {
            candidates = [
                TMDbCredential(value: key, style: .query),
                TMDbCredential(value: key, style: .bearer)
            ]
        }

        var lastAuthError: TMDbError?
        for candidate in candidates {
            do {
                _ = try await decode(
                    TMDbSearchResponse.self,
                    path: "search/movie",
                    query: [URLQueryItem(name: "query", value: "matrix")],
                    credential: candidate
                )
                return candidate
            } catch let error as TMDbError where error.isAuthenticationError {
                lastAuthError = error
            }
        }
        throw lastAuthError ?? TMDbError.unauthorized
    }

    static func searchMovie(for item: CatalogItem, credential: TMDbCredential) async throws -> TMDbMovieResult? {
        let query = TMDbText.searchQuery(from: item.title)
        guard !query.isEmpty else { return nil }
        var items = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "language", value: "en-US"),
            URLQueryItem(name: "page", value: "1")
        ]
        if let year = item.year {
            items.append(URLQueryItem(name: "year", value: String(year)))
        }
        let response: TMDbSearchResponse = try await decode(
            TMDbSearchResponse.self,
            path: "search/movie",
            query: items,
            credential: credential
        )
        return TMDbText.bestMatch(in: response.results, for: item)
    }

    static func movieDetails(id: Int, credential: TMDbCredential) async throws -> TMDbMovieDetails {
        try await decode(
            TMDbMovieDetails.self,
            path: "movie/\(id)",
            query: [URLQueryItem(name: "language", value: "en-US")],
            credential: credential
        )
    }

    static func collectionDetails(id: Int, credential: TMDbCredential) async throws -> TMDbCollectionDetails {
        try await decode(
            TMDbCollectionDetails.self,
            path: "collection/\(id)",
            query: [URLQueryItem(name: "language", value: "en-US")],
            credential: credential
        )
    }

    /// Top-billed cast for an already resolved movie. Called once per TMDb ID,
    /// then cached; only names that can be clicked need to be kept.
    static func credits(for tmdbID: Int, credential: TMDbCredential) async throws -> [TMDbCastMember] {
        let response: TMDbCreditsResponse = try await decode(
            TMDbCreditsResponse.self,
            path: "movie/\(tmdbID)/credits",
            query: [URLQueryItem(name: "language", value: "en-US")],
            credential: credential
        )
        return Array(response.cast.sorted { $0.order < $1.order }.prefix(12))
    }

    static func tvCredits(for tmdbID: Int, credential: TMDbCredential) async throws -> [TMDbCastMember] {
        let response: TMDbCreditsResponse = try await decode(
            TMDbCreditsResponse.self,
            path: "tv/\(tmdbID)/credits",
            query: [URLQueryItem(name: "language", value: "en-US")],
            credential: credential
        )
        return Array(response.cast.sorted { $0.order < $1.order }.prefix(12))
    }

    static func searchTV(for item: CatalogItem, credential: TMDbCredential) async throws -> TMDbTVResult? {
        let query = TMDbText.searchQuery(from: item.title)
        guard !query.isEmpty else { return nil }
        var items = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "language", value: "en-US"),
            URLQueryItem(name: "page", value: "1")
        ]
        if let year = item.year {
            items.append(URLQueryItem(name: "first_air_date_year", value: String(year)))
        }
        let response: TMDbTVSearchResponse = try await decode(
            TMDbTVSearchResponse.self,
            path: "search/tv",
            query: items,
            credential: credential
        )
        return TMDbText.bestTVMatch(in: response.results, for: item)
    }

    /// One season, including every episode's still, synopsis, runtime and TMDb
    /// score. One request per season, so an 8-episode season is a single call.
    static func season(seriesID: Int, number: Int, credential: TMDbCredential) async throws -> TMDbSeason {
        try await decode(
            TMDbSeason.self,
            path: "tv/\(seriesID)/season/\(number)",
            query: [URLQueryItem(name: "language", value: "en-US")],
            credential: credential
        )
    }

    /// US/GB content rating such as TV-14. TMDb carries it per show, not per
    /// episode.
    static func contentRating(seriesID: Int, credential: TMDbCredential) async throws -> String? {
        let response = try await decode(
            TMDbContentRatings.self,
            path: "tv/\(seriesID)/content_ratings",
            query: [],
            credential: credential
        )
        let preferred = ["US", "GB", "CA", "AU"]
        for region in preferred {
            if let rating = response.results.first(where: { $0.iso3166 == region })?.rating, !rating.isEmpty {
                return rating
            }
        }
        return response.results.first?.rating
    }

    /// Title-treatment logos for a movie or show, English first. One request
    /// returns every uploaded variant; picking is the caller's job.
    static func logos(media: TMDbMedia, id: Int, credential: TMDbCredential) async throws -> [TMDbLogo] {
        let response = try await decode(
            TMDbImagesResponse.self,
            path: "\(media.rawValue)/\(id)/images",
            query: [URLQueryItem(name: "include_image_language", value: "en,null")],
            credential: credential
        )
        return response.logos.filter { !$0.filePath.isEmpty }
    }

    static func tvDetails(id: Int, credential: TMDbCredential) async throws -> TMDbTVDetails {
        try await decode(
            TMDbTVDetails.self,
            path: "tv/\(id)",
            query: [URLQueryItem(name: "language", value: "en-US")],
            credential: credential
        )
    }

    /// One provider series -> one TMDb TV show. A wrong match is worse than no
    /// cast, so the provider-supplied id is accepted only when the title agrees.
    static func resolveTV(
        item: CatalogItem,
        key: String,
        fingerprint: String,
        credential: TMDbCredential
    ) async -> TMDbMovieResolution {
        func result(
            _ state: TMDbMovieResolution.State,
            tmdbID: Int? = nil,
            posterPath: String? = nil,
            backdropPath: String? = nil
        ) -> TMDbMovieResolution {
            TMDbMovieResolution(
                key: key,
                movieID: item.id,
                fingerprint: fingerprint,
                state: state,
                tmdbID: tmdbID,
                collectionID: nil,
                posterPath: posterPath,
                backdropPath: backdropPath
            )
        }

        let providerID = item.tmdbID.flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        do {
            if let providerID {
                do {
                    let details = try await tvDetails(id: providerID, credential: credential)
                    if TMDbText.isPlausibleTVMatch(details, for: item) {
                        return result(.noCollection, tmdbID: providerID, posterPath: details.posterPath, backdropPath: details.backdropPath)
                    }
                } catch {
                    // Fall through to exact search.
                }
            }
            guard let tmdbID = try await searchTV(for: item, credential: credential).map(\.id)
            else { return result(.unmatched) }
            let details = try await tvDetails(id: tmdbID, credential: credential)
            guard TMDbText.isPlausibleTVMatch(details, for: item) else { return result(.unmatched) }
            return result(.noCollection, tmdbID: tmdbID, posterPath: details.posterPath, backdropPath: details.backdropPath)
        } catch {
            return result(.failed)
        }
    }

    private static func decode<T: Decodable>(
        _ type: T.Type,
        path: String,
        query: [URLQueryItem],
        credential: TMDbCredential
    ) async throws -> T {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else { throw TMDbError.decoding("Invalid request URL.") }

        var items = query
        if credential.style == .query {
            items.append(URLQueryItem(name: "api_key", value: credential.value))
        }
        components.queryItems = items
        guard let url = components.url else { throw TMDbError.decoding("Invalid request URL.") }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "accept")
        if credential.style == .bearer {
            request.setValue("Bearer \(credential.value)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw TMDbError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw TMDbError.transport("No HTTP response.")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw TMDbError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw TMDbError.http(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw TMDbError.decoding(error.localizedDescription)
        }
    }

    /// One provider movie → one TMDb movie → optional collection id. A panel
    /// id is accepted only when TMDb's title agrees; otherwise an exact title
    /// search decides, so a wrong id cannot invent a collection.
    static func resolveMovie(
        item: CatalogItem,
        key: String,
        fingerprint: String,
        credential: TMDbCredential
    ) async -> TMDbMovieResolution {
        func result(
            _ state: TMDbMovieResolution.State,
            tmdbID: Int? = nil,
            collectionID: Int? = nil,
            posterPath: String? = nil,
            backdropPath: String? = nil
        ) -> TMDbMovieResolution {
            TMDbMovieResolution(
                key: key,
                movieID: item.id,
                fingerprint: fingerprint,
                state: state,
                tmdbID: tmdbID,
                collectionID: collectionID,
                posterPath: posterPath,
                backdropPath: backdropPath
            )
        }

        func resolution(for details: TMDbMovieDetails, id: Int) -> TMDbMovieResolution {
            if let collectionID = details.collectionID {
                return result(.matched, tmdbID: id, collectionID: collectionID, posterPath: details.posterPath, backdropPath: details.backdropPath)
            }
            return result(.noCollection, tmdbID: id, posterPath: details.posterPath, backdropPath: details.backdropPath)
        }

        let providerID = item.tmdbID.flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }

        do {
            if let providerID {
                // A stale or invalid panel id must not hide a movie that exact
                // title search can find, so lookup failures fall through too.
                do {
                    let details = try await movieDetails(id: providerID, credential: credential)
                    if TMDbText.isPlausibleMatch(details, for: item) {
                        return resolution(for: details, id: providerID)
                    }
                } catch {
                    // Fall through to exact search.
                }
            }
            guard let movieID = try await searchMovie(for: item, credential: credential).map(\.id)
            else { return result(.unmatched) }
            let details = try await movieDetails(id: movieID, credential: credential)
            guard TMDbText.isPlausibleMatch(details, for: item) else { return result(.unmatched) }
            return resolution(for: details, id: movieID)
        } catch {
            return result(.failed)
        }
    }
}

// MARK: - Resolution and cache

