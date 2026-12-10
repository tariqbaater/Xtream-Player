import Foundation

/// Optional TMDb access. The key is kept in the Keychain; nothing here is
/// written to UserDefaults or to a plain-text file.
struct TMDbCredential: Codable, Hashable, Sendable {
    enum Style: String, Codable, Hashable, Sendable {
        case bearer
        case query
    }

    let value: String
    let style: Style

    /// Stable, non-reversible identity for cache refreshes. Never show the key
    /// itself — or a slice of it — in UI or logs.
    var fingerprint: String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in "\(style.rawValue):\(value)".utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        let hex = String(hash, radix: 16).padding(toLength: 16, withPad: "0", startingAt: 0)
        return "\(style.rawValue):\(hex)"
    }
}

enum TMDbError: LocalizedError, Sendable {
    case emptyKey
    case unauthorized
    case http(Int)
    case decoding(String)
    case keychain
    case transport(String)
    case superseded

    var errorDescription: String? {
        switch self {
        case .emptyKey: return "Enter a TMDb API key."
        case .unauthorized: return "TMDb rejected that key. Check the API read access token or legacy API key."
        case .http(let code): return "TMDb returned HTTP \(code)."
        case .decoding(let detail): return "TMDb returned an unexpected response. \(detail)"
        case .keychain: return "The key could not be saved to the Keychain."
        case .transport(let detail): return "Couldn't reach TMDb. \(detail)"
        case .superseded: return "That key change was superseded. Try again."
        }
    }

    var isAuthenticationError: Bool {
        if case .unauthorized = self { return true }
        return false
    }
}

// MARK: - TMDb responses

private struct TMDbSearchResponse: Decodable {
    let results: [TMDbMovieResult]
}

struct TMDbMovieResult: Decodable, Sendable {
    let id: Int
    let title: String
    let originalTitle: String?
    let releaseDate: String?
    let voteCount: Int

    enum CodingKeys: String, CodingKey {
        case id, title
        case originalTitle = "original_title"
        case releaseDate = "release_date"
        case voteCount = "vote_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        originalTitle = try? c.decode(String.self, forKey: .originalTitle)
        releaseDate = try? c.decode(String.self, forKey: .releaseDate)
        voteCount = (try? c.decode(Int.self, forKey: .voteCount)) ?? 0
    }
}

private struct TMDbCollectionStub: Decodable {
    let id: Int
    let name: String?
}

struct TMDbMovieDetails: Decodable, Sendable {
    let id: Int
    let title: String
    let originalTitle: String?
    let releaseDate: String?
    let posterPath: String?
    let backdropPath: String?
    let collectionID: Int?
    let collectionName: String?

    enum CodingKeys: String, CodingKey {
        case id, title
        case originalTitle = "original_title"
        case releaseDate = "release_date"
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case collectionID = "belongs_to_collection"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        originalTitle = try? c.decode(String.self, forKey: .originalTitle)
        releaseDate = try? c.decode(String.self, forKey: .releaseDate)
        posterPath = try? c.decode(String.self, forKey: .posterPath)
        backdropPath = try? c.decode(String.self, forKey: .backdropPath)
        let collection = try? c.decode(TMDbCollectionStub.self, forKey: .collectionID)
        collectionID = collection?.id
        collectionName = collection?.name
    }
}

struct TMDbCollectionPart: Codable, Hashable, Sendable {
    let id: Int
    let title: String
    let releaseDate: String?
    let posterPath: String?

    enum CodingKeys: String, CodingKey {
        case id, title
        case releaseDate = "release_date"
        case posterPath = "poster_path"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        releaseDate = try? c.decode(String.self, forKey: .releaseDate)
        posterPath = try? c.decode(String.self, forKey: .posterPath)
    }
}

struct TMDbCollectionDetails: Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let posterPath: String?
    let backdropPath: String?
    let parts: [TMDbCollectionPart]

    enum CodingKeys: String, CodingKey {
        case id, name, parts
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Collection"
        posterPath = try? c.decode(String.self, forKey: .posterPath)
        backdropPath = try? c.decode(String.self, forKey: .backdropPath)
        parts = (try? c.decode([TMDbCollectionPart].self, forKey: .parts)) ?? []
    }
}

/// One billed cast member. The person ID is the stable key: names repeat and
/// change, so cast-to-title links and search hits are always keyed by `id`.
struct TMDbCastMember: Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let character: String?
    let profilePath: String?
    let order: Int

    enum CodingKeys: String, CodingKey {
        case id, name, character, order
        case profilePath = "profile_path"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        character = try? c.decode(String.self, forKey: .character)
        profilePath = try? c.decode(String.self, forKey: .profilePath)
        order = (try? c.decode(Int.self, forKey: .order)) ?? Int.max
    }
}

/// Cast for one TMDb title, cached by TMDb ID rather than by provider title so
/// two panels carrying the same title share a single entry.
struct TMDbCreditsRecord: Codable, Hashable, Sendable {
    let tmdbID: Int
    let cast: [TMDbCastMember]
    let fetchedAt: Date
}

private struct TMDbCreditsResponse: Decodable {
    let cast: [TMDbCastMember]
}

private struct TMDbTVSearchResponse: Decodable {
    let results: [TMDbTVResult]
}

struct TMDbTVResult: Decodable, Sendable {
    let id: Int
    let name: String
    let originalName: String?
    let firstAirDate: String?
    let voteCount: Int

    enum CodingKeys: String, CodingKey {
        case id, name
        case originalName = "original_name"
        case firstAirDate = "first_air_date"
        case voteCount = "vote_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        originalName = try? c.decode(String.self, forKey: .originalName)
        firstAirDate = try? c.decode(String.self, forKey: .firstAirDate)
        voteCount = (try? c.decode(Int.self, forKey: .voteCount)) ?? 0
    }
}

/// One episode of a TMDb season. Fields are optional because TMDb leaves
/// older or foreign episodes sparse.
struct TMDbSeasonEpisode: Codable, Hashable, Sendable, Identifiable {
    let episodeNumber: Int
    let name: String
    let overview: String?
    let stillPath: String?
    let runtime: Int?
    let voteAverage: Double?
    let airDate: String?

    var id: Int { episodeNumber }

    enum CodingKeys: String, CodingKey {
        case name, overview, runtime
        case episodeNumber = "episode_number"
        case stillPath = "still_path"
        case voteAverage = "vote_average"
        case airDate = "air_date"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        episodeNumber = (try? c.decode(Int.self, forKey: .episodeNumber)) ?? 0
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        overview = try? c.decodeIfPresent(String.self, forKey: .overview)
        stillPath = try? c.decodeIfPresent(String.self, forKey: .stillPath)
        runtime = try? c.decodeIfPresent(Int.self, forKey: .runtime)
        voteAverage = try? c.decodeIfPresent(Double.self, forKey: .voteAverage)
        airDate = try? c.decodeIfPresent(String.self, forKey: .airDate)
    }

    init(episodeNumber: Int, name: String, overview: String?, stillPath: String?,
         runtime: Int?, voteAverage: Double?, airDate: String?) {
        self.episodeNumber = episodeNumber
        self.name = name
        self.overview = overview
        self.stillPath = stillPath
        self.runtime = runtime
        self.voteAverage = voteAverage
        self.airDate = airDate
    }
}

struct TMDbSeason: Codable, Hashable, Sendable {
    let seasonNumber: Int
    let episodes: [TMDbSeasonEpisode]

    enum CodingKeys: String, CodingKey {
        case episodes
        case seasonNumber = "season_number"
    }

    init(seasonNumber: Int, episodes: [TMDbSeasonEpisode]) {
        self.seasonNumber = seasonNumber
        self.episodes = episodes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seasonNumber = (try? c.decode(Int.self, forKey: .seasonNumber)) ?? 0
        episodes = (try? c.decode([TMDbSeasonEpisode].self, forKey: .episodes)) ?? []
    }
}

struct TMDbContentRatings: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let iso3166: String
        let rating: String

        enum CodingKeys: String, CodingKey {
            case rating
            case iso3166 = "iso_3166_1"
        }
    }

    let results: [Entry]
}

struct TMDbTVDetails: Decodable, Sendable {
    let id: Int
    let name: String
    let originalName: String?
    let firstAirDate: String?
    let posterPath: String?
    let backdropPath: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case originalName = "original_name"
        case firstAirDate = "first_air_date"
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        originalName = try? c.decode(String.self, forKey: .originalName)
        firstAirDate = try? c.decode(String.self, forKey: .firstAirDate)
        posterPath = try? c.decode(String.self, forKey: .posterPath)
        backdropPath = try? c.decode(String.self, forKey: .backdropPath)
    }
}

// MARK: - Title matching

enum TMDbText {
    /// Provider titles carry quality tags, language markers and years. TMDb
    /// search works best on the bare title, with the year sent separately.
    static func searchQuery(from raw: String) -> String {
        strippingTrailingYear(from: baseQuery(from: raw))
    }

    /// The title before release-year cleanup. Exact-title checks keep this
    /// form too, so "Blade Runner 2049" stays distinct from "Blade Runner".
    private static func baseQuery(from raw: String) -> String {
        var text = raw
        if let regex = try? NSRegularExpression(pattern: #"[\(\[][^)\]]*[\)\]]"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: " ")
        }
        if let regex = try? NSRegularExpression(
            pattern: #"\b(4k|uhd|hdr10|hdr|2160p|1080p|720p|480p|bluray|blu-ray|web-?dl|webrip|h264|h265|x264|x265|hevc|aac|ac3)\b"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: " ")
        }
        return text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Many providers append a bare release year: "The Bourne Identity 2002".
    /// TMDb often returns no search results for that phrase, and its own title
    /// has no year suffix to compare against. The year is still sent as its
    /// own query parameter, so stripping here does not lose disambiguation.
    private static func strippingTrailingYear(from text: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"\s+[-–—:]*\s*((?:19|20)\d{2})\s*$"#
        ) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let stripped = regex.stringByReplacingMatches(
            in: text, options: [], range: range, withTemplate: ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        // A title that is only a year ("1917") must not be emptied.
        return stripped.isEmpty ? text : stripped
    }

    static func normalized(_ raw: String) -> String {
        var output = ""
        for character in baseQuery(from: raw) {
            if character.isLetter || character.isNumber {
                output += String(character).lowercased()
            } else if character.isWhitespace {
                output.append(" ")
            }
        }
        return output.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// All acceptable comparison forms. The full form preserves titles that
    /// really contain a year; the stripped form matches provider rows that
    /// merely appended it.
    static func matchKeys(for raw: String) -> Set<String> {
        let full = normalized(raw)
        let stripped = normalized(searchQuery(from: raw))
        var keys: Set<String> = []
        if !full.isEmpty { keys.insert(full) }
        if !stripped.isEmpty { keys.insert(stripped) }
        return keys
    }

    /// Cache identity. This uses the stripped form so rows cached before the
    /// trailing-year fix are retried once instead of waiting out their TTL.
    static func matchIdentity(_ raw: String) -> String {
        normalized(searchQuery(from: raw))
    }

    private static func trailingYear(in raw: String) -> Int? {
        let text = baseQuery(from: raw)
        guard let regex = try? NSRegularExpression(
            pattern: #"\s+[-–—:]*\s*((?:19|20)\d{2})\s*$"#
        ), let match = regex.firstMatch(
            in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text)
        ), let yearRange = Range(match.range(at: 1), in: text) else { return nil }
        return Int(String(text[yearRange]))
    }

    static func year(from date: String?) -> Int? {
        guard let date, date.count >= 4 else { return nil }
        return Int(date.prefix(4))
    }

    /// A stripped-year match is only safe when the year the provider appended
    /// agrees with TMDb's release date. Otherwise "Blade Runner 2049" could be
    /// mistaken for the 1982 "Blade Runner".
    private static func matchesExactly(
        _ candidate: String,
        releaseDate: String?,
        for item: CatalogItem
    ) -> Bool {
        let wanted = matchKeys(for: item.title)
        let actual = matchKeys(for: candidate)
        guard !wanted.isDisjoint(with: actual) else { return false }
        if actual.contains(normalized(item.title)) { return true }
        guard let suffix = trailingYear(in: item.title),
              let release = year(from: releaseDate),
              abs(suffix - release) <= 1 else { return false }
        return true
    }

    /// Only exact normalized titles are accepted. A wrong match is worse than
    /// a missing collection, so ambiguous search results are silently skipped.
    static func bestMatch(
        in results: [TMDbMovieResult],
        for item: CatalogItem
    ) -> TMDbMovieResult? {
        let desired = matchKeys(for: item.title)
        guard !desired.isEmpty else { return nil }
        let full = normalized(item.title)

        func candidates(in result: TMDbMovieResult) -> Set<String> {
            matchKeys(for: result.title).union(matchKeys(for: result.originalTitle ?? ""))
        }

        func ranked(_ matches: [TMDbMovieResult]) -> TMDbMovieResult? {
            matches.max { left, right in
                let leftExact = candidates(in: left).contains(full)
                let rightExact = candidates(in: right).contains(full)
                if leftExact != rightExact { return !leftExact }
                return left.voteCount < right.voteCount
            }
        }

        let exact = results.filter {
            matchesExactly($0.title, releaseDate: $0.releaseDate, for: item)
                || matchesExactly($0.originalTitle ?? "", releaseDate: $0.releaseDate, for: item)
        }
        guard !exact.isEmpty else { return nil }

        if let wanted = item.year {
            let yearMatched = exact.filter {
                guard let year = year(from: $0.releaseDate) else { return false }
                return abs(year - wanted) <= 1
            }
            if let ranked = ranked(yearMatched) { return ranked }
        }
        return ranked(exact)
    }

    /// A wrong match is worse than a missing collection: require an exact
    /// normalized title, allowing the provider's bare year suffix to be
    /// absent from TMDb's title. `bestMatch` uses the year only to rank exact
    /// candidates; a bad provider year must never override an exact match.
    static func isPlausibleMatch(_ details: TMDbMovieDetails, for item: CatalogItem) -> Bool {
        guard !matchKeys(for: item.title).isEmpty else { return false }
        return matchesExactly(details.title, releaseDate: details.releaseDate, for: item)
            || matchesExactly(details.originalTitle ?? "", releaseDate: details.releaseDate, for: item)
    }

    static func bestTVMatch(
        in results: [TMDbTVResult],
        for item: CatalogItem
    ) -> TMDbTVResult? {
        let desired = matchKeys(for: item.title)
        guard !desired.isEmpty else { return nil }
        let full = normalized(item.title)

        func candidates(in result: TMDbTVResult) -> Set<String> {
            matchKeys(for: result.name).union(matchKeys(for: result.originalName ?? ""))
        }

        func ranked(_ matches: [TMDbTVResult]) -> TMDbTVResult? {
            matches.max { left, right in
                let leftExact = candidates(in: left).contains(full)
                let rightExact = candidates(in: right).contains(full)
                if leftExact != rightExact { return !leftExact }
                return left.voteCount < right.voteCount
            }
        }

        let exact = results.filter {
            matchesExactly($0.name, releaseDate: $0.firstAirDate, for: item)
                || matchesExactly($0.originalName ?? "", releaseDate: $0.firstAirDate, for: item)
        }
        guard !exact.isEmpty else { return nil }

        if let wanted = item.year {
            let yearMatched = exact.filter {
                guard let year = year(from: $0.firstAirDate) else { return false }
                return abs(year - wanted) <= 1
            }
            if let ranked = ranked(yearMatched) { return ranked }
        }
        return ranked(exact)
    }

    static func isPlausibleTVMatch(_ details: TMDbTVDetails, for item: CatalogItem) -> Bool {
        guard !matchKeys(for: item.title).isEmpty else { return false }
        return matchesExactly(details.name, releaseDate: details.firstAirDate, for: item)
            || matchesExactly(details.originalName ?? "", releaseDate: details.firstAirDate, for: item)
    }
}

// MARK: - API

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

struct TMDbMovieResolution: Sendable {
    enum State: String, Codable, Hashable, Sendable {
        case matched
        case noCollection
        case unmatched
        case failed
    }

    let key: String
    let movieID: String
    let fingerprint: String
    let state: State
    let tmdbID: Int?
    let collectionID: Int?
    let posterPath: String?
    let backdropPath: String?
}

struct TMDbMovieRecord: Codable, Hashable, Sendable {
    let account: String
    let movieID: String
    let fingerprint: String
    let state: TMDbMovieResolution.State
    let tmdbID: Int?
    let collectionID: Int?
    let checkedAt: Date
    var posterPath: String? = nil
    var backdropPath: String? = nil
    var artworkCheckedAt: Date? = nil

    func needsRefresh(currentFingerprint: String, now: Date = Date()) -> Bool {
        if fingerprint != currentFingerprint { return true }
        let age = max(0, now.timeIntervalSince(checkedAt))
        switch state {
        case .matched, .noCollection:
            return false
        case .unmatched:
            return age > 7 * 24 * 60 * 60
        case .failed:
            return age > 24 * 60 * 60
        }
    }
}

struct TMDbCollectionRecord: Codable, Hashable, Sendable {
    let details: TMDbCollectionDetails
    let fetchedAt: Date
}

struct TMDbCache: Codable, Sendable {
    var version: Int
    var movies: [String: TMDbMovieRecord]
    var collections: [String: TMDbCollectionRecord]
    /// Keyed by namespaced TMDb ID (`movie:<id>` / `tv:<id>`). Older caches
    /// decode with un-namespaced movie IDs and are read compatibly.
    var credits: [String: TMDbCreditsRecord]
    /// Series resolution records, keyed like movie records.
    var series: [String: TMDbMovieRecord]
    /// Parsed seasons, keyed by "<provider series id>:<season>". One request
    /// fills a whole season, so this stays small.
    var seasons: [String: TMDbSeason] = [:]
    /// Content rating per provider series id ("TV-14").
    var contentRatings: [String: String] = [:]
    var artworkRefreshedAt: Date? = nil

    init(
        version: Int = 4,
        movies: [String: TMDbMovieRecord] = [:],
        collections: [String: TMDbCollectionRecord] = [:],
        credits: [String: TMDbCreditsRecord] = [:],
        series: [String: TMDbMovieRecord] = [:],
        seasons: [String: TMDbSeason] = [:],
        contentRatings: [String: String] = [:],
        artworkRefreshedAt: Date? = nil
    ) {
        self.version = version
        self.movies = movies
        self.collections = collections
        self.credits = credits
        self.series = series
        self.seasons = seasons
        self.contentRatings = contentRatings
        self.artworkRefreshedAt = artworkRefreshedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        movies = (try? c.decode([String: TMDbMovieRecord].self, forKey: .movies)) ?? [:]
        collections = (try? c.decode([String: TMDbCollectionRecord].self, forKey: .collections)) ?? [:]
        credits = (try? c.decode([String: TMDbCreditsRecord].self, forKey: .credits)) ?? [:]
        series = (try? c.decode([String: TMDbMovieRecord].self, forKey: .series)) ?? [:]
        seasons = (try? c.decode([String: TMDbSeason].self, forKey: .seasons)) ?? [:]
        contentRatings = (try? c.decode([String: String].self, forKey: .contentRatings)) ?? [:]
        artworkRefreshedAt = try? c.decode(Date.self, forKey: .artworkRefreshedAt)
    }

    func credits(for tmdbID: Int, media: TMDbMedia) -> TMDbCreditsRecord? {
        credits["\(media.rawValue):\(tmdbID)"] ?? (media == .movie ? credits[String(tmdbID)] : nil)
    }

    mutating func setCredits(_ record: TMDbCreditsRecord, media: TMDbMedia) {
        credits["\(media.rawValue):\(record.tmdbID)"] = record
    }
}

enum TMDbMedia: String, Codable, Sendable {
    case movie
    case tv
}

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
struct MovieCollection: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let posterURL: URL?
    let backdropURL: URL?
    let movies: [CatalogItem]
}
