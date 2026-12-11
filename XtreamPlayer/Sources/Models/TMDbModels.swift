import Foundation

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


struct TMDbCollectionStub: Decodable {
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

/// One title-treatment logo from TMDb's image set. This is the artwork
/// libraries such as Jellyfin show in place of a typed title.
struct TMDbLogo: Decodable, Sendable {
    let filePath: String
    let aspectRatio: Double
    let language: String?
    let voteAverage: Double

    enum CodingKeys: String, CodingKey {
        case aspectRatio = "aspect_ratio"
        case filePath = "file_path"
        case language = "iso_639_1"
        case voteAverage = "vote_average"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filePath = (try? c.decode(String.self, forKey: .filePath)) ?? ""
        aspectRatio = (try? c.decode(Double.self, forKey: .aspectRatio)) ?? 0
        language = try? c.decodeIfPresent(String.self, forKey: .language)
        voteAverage = (try? c.decode(Double.self, forKey: .voteAverage)) ?? 0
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

struct MovieCollection: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let posterURL: URL?
    let backdropURL: URL?
    let movies: [CatalogItem]
}
