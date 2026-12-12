import Foundation

// MARK: - Flexible decoding
// Xtream servers are inconsistent: IDs and numbers arrive as strings or ints.

/// Panels send ids, ratings and counts as strings, ints, doubles or bools —
/// sometimes inconsistently within the same response. Reading the JSON token
/// once avoids up to four throwing `decode` attempts per field; a 20k-row
/// listing decodes hundreds of thousands of these fields.
private struct FlexibleValue: Decodable {
    let text: String?
    let number: Double?
    let integer: Int?
    let boolean: Bool?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            text = nil; number = nil; integer = nil; boolean = nil
        } else if let value = try? container.decode(String.self) {
            text = value
            integer = Int(value)
            number = Double(value)
            boolean = nil
        } else if let value = try? container.decode(Bool.self) {
            boolean = value
            text = nil; number = nil; integer = nil
        } else if let value = try? container.decode(Int.self) {
            integer = value
            number = Double(value)
            text = nil; boolean = nil
        } else if let value = try? container.decode(Double.self) {
            number = value
            integer = Int(value)
            text = nil; boolean = nil
        } else {
            throw DecodingError.typeMismatch(
                FlexibleValue.self,
                .init(codingPath: decoder.codingPath, debugDescription: "Expected a scalar")
            )
        }
    }
}

extension KeyedDecodingContainer {
    func flexString(_ key: Key) -> String? {
        guard let value = try? decodeIfPresent(FlexibleValue.self, forKey: key) else { return nil }
        if let text = value.text { return text }
        if let integer = value.integer { return String(integer) }
        if let number = value.number { return String(number) }
        return value.boolean.map { $0 ? "1" : "0" }
    }

    func flexInt(_ key: Key) -> Int? {
        guard let value = try? decodeIfPresent(FlexibleValue.self, forKey: key) else { return nil }
        if let integer = value.integer { return integer }
        if let text = value.text { return Int(text) ?? Int(Double(text) ?? 0) }
        if let number = value.number { return Int(number) }
        return nil
    }
}

// MARK: - Account

struct Account: Decodable {
    let user: UserInfo
    let server: ServerInfo?

    enum CodingKeys: String, CodingKey {
        case user = "user_info"
        case server = "server_info"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        user = try c.decode(UserInfo.self, forKey: .user)
        server = try? c.decode(ServerInfo.self, forKey: .server)
    }
}

struct UserInfo: Decodable {
    let username: String
    let auth: Int
    let status: String
    let expDate: String?
    let isTrial: String?
    let activeCons: String?
    let maxConnections: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case username, auth, status
        case expDate = "exp_date"
        case isTrial = "is_trial"
        case activeCons = "active_cons"
        case maxConnections = "max_connections"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        username = c.flexString(.username) ?? ""
        auth = c.flexInt(.auth) ?? 0
        status = c.flexString(.status) ?? ""
        expDate = c.flexString(.expDate)
        isTrial = c.flexString(.isTrial)
        activeCons = c.flexString(.activeCons)
        maxConnections = c.flexString(.maxConnections)
        createdAt = c.flexString(.createdAt)
    }

    var expiryLabel: String {
        guard let raw = expDate, let seconds = Double(raw), seconds > 0 else { return "No expiry" }
        let date = Date(timeIntervalSince1970: seconds)
        let f = DateFormatter()
        f.dateStyle = .medium
        return f.string(from: date)
    }
}

struct ServerInfo: Decodable {
    let url: String?
    let port: String?
    let httpsPort: String?
    let protocolName: String?
    let timezone: String?

    enum CodingKeys: String, CodingKey {
        case url, port, timezone
        case httpsPort = "https_port"
        case protocolName = "server_protocol"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = c.flexString(.url)
        port = c.flexString(.port)
        httpsPort = c.flexString(.httpsPort)
        protocolName = c.flexString(.protocolName)
        timezone = c.flexString(.timezone)
    }
}

// MARK: - Catalog

struct Category: Codable, Identifiable, Hashable {
    let id: String
    let name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    enum CodingKeys: String, CodingKey {
        case id = "category_id"
        case name = "category_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id) ?? UUID().uuidString
        name = c.flexString(.name) ?? "Uncategorized"
    }
}

struct LiveStream: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String?
    let categoryID: String?
    let epgChannelID: String?

    enum CodingKeys: String, CodingKey {
        case id = "stream_id"
        case name
        case icon = "stream_icon"
        case categoryID = "category_id"
        case epgChannelID = "epg_channel_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id) ?? UUID().uuidString
        name = c.flexString(.name) ?? "Channel"
        icon = c.flexString(.icon)
        categoryID = c.flexString(.categoryID)
        epgChannelID = c.flexString(.epgChannelID)
    }
}

struct VODStream: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String?
    let categoryID: String?
    let rating: String?
    let added: String?
    let containerExtension: String
    /// Some panels ship external ids in the listing. Used by Collections and
    /// by OpenSubtitles matching; ignored when blank or invalid.
    let tmdbID: String?
    let imdbID: String?

    enum CodingKeys: String, CodingKey {
        case id = "stream_id"
        case name
        case icon = "stream_icon"
        case categoryID = "category_id"
        case rating
        case added
        case containerExtension = "container_extension"
        case tmdbID = "tmdb_id"
        case imdbID = "imdb_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id) ?? UUID().uuidString
        name = c.flexString(.name) ?? "Movie"
        icon = c.flexString(.icon)
        categoryID = c.flexString(.categoryID)
        rating = c.flexString(.rating)
        added = c.flexString(.added)
        containerExtension = c.flexString(.containerExtension) ?? "mp4"
        tmdbID = c.flexString(.tmdbID)
        imdbID = c.flexString(.imdbID)
    }
}

struct SeriesItem: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let cover: String?
    let plot: String?
    let genre: String?
    let rating: String?
    let categoryID: String?
    let backdropPath: String?
    let episodeRunTime: String?
    let releaseDate: String?
    let lastModified: String?
    /// YouTube id, often with a search-result tail the tidy-up strips.
    let youtubeTrailer: String?
    /// Optional external ids shipped by some panels, used for subtitle matching.
    let tmdbID: String?
    let imdbID: String?

    enum CodingKeys: String, CodingKey {
        case id = "series_id"
        case name, cover, plot, genre, rating
        case categoryID = "category_id"
        case backdropPath = "backdrop_path"
        case episodeRunTime = "episode_run_time"
        case releaseDate
        case lastModified = "last_modified"
        case youtubeTrailer = "youtube_trailer"
        case tmdbID = "tmdb_id"
        case imdbID = "imdb_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id) ?? UUID().uuidString
        name = c.flexString(.name) ?? "Series"
        cover = c.flexString(.cover)
        plot = c.flexString(.plot)
        genre = c.flexString(.genre)
        rating = c.flexString(.rating)
        categoryID = c.flexString(.categoryID)
        backdropPath = c.flexString(.backdropPath)
        episodeRunTime = c.flexString(.episodeRunTime)
        releaseDate = c.flexString(.releaseDate)
        lastModified = c.flexString(.lastModified)
        youtubeTrailer = c.flexString(.youtubeTrailer)
        tmdbID = c.flexString(.tmdbID)
        imdbID = c.flexString(.imdbID)
    }
}

// MARK: - Series detail

struct SeriesMeta: Decodable {
    let name: String?
    let cover: String?
    let plot: String?
    let cast: String?
    let genre: String?
    let releaseDate: String?
    let rating: String?
    let backdropPath: String?
    let youtubeTrailer: String?
    let tmdbID: String?
    let imdbID: String?

    enum CodingKeys: String, CodingKey {
        case name, cover, plot, cast, genre, rating
        case releaseDate = "releaseDate"
        case backdropPath = "backdrop_path"
        case youtubeTrailer = "youtube_trailer"
        case tmdbID = "tmdb_id"
        case imdbID = "imdb_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.flexString(.name)
        cover = c.flexString(.cover)
        plot = c.flexString(.plot)
        cast = c.flexString(.cast)
        genre = c.flexString(.genre)
        releaseDate = c.flexString(.releaseDate)
        rating = c.flexString(.rating)
        backdropPath = c.flexString(.backdropPath)
        youtubeTrailer = c.flexString(.youtubeTrailer)
        tmdbID = c.flexString(.tmdbID)
        imdbID = c.flexString(.imdbID)
    }
}

struct EpisodeInfo: Decodable {
    let duration: String?
    let plot: String?
    let image: String?

    enum CodingKeys: String, CodingKey {
        case duration, plot
        case image = "movie_image"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        duration = c.flexString(.duration)
        plot = c.flexString(.plot)
        image = c.flexString(.image)
    }
}

struct Episode: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let season: Int
    let episodeNum: Int
    let containerExtension: String
    let info: EpisodeInfo?

    enum CodingKeys: String, CodingKey {
        case id, title, season, info
        case episodeNum = "episode_num"
        case containerExtension = "container_extension"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id) ?? UUID().uuidString
        title = c.flexString(.title) ?? "Episode"
        season = c.flexInt(.season) ?? 1
        episodeNum = c.flexInt(.episodeNum) ?? 0
        containerExtension = c.flexString(.containerExtension) ?? "mp4"
        info = try? c.decode(EpisodeInfo.self, forKey: .info)
    }

    static func == (lhs: Episode, rhs: Episode) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct SeriesDetail: Decodable {
    let info: SeriesMeta?
    let episodes: [String: [Episode]]

    enum CodingKeys: String, CodingKey { case info, episodes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        info = try? c.decode(SeriesMeta.self, forKey: .info)
        episodes = (try? c.decode([String: [Episode]].self, forKey: .episodes)) ?? [:]
    }

    var sortedSeasons: [Int] {
        episodes.keys.compactMap(Int.init).sorted()
    }

    func episodes(in season: Int) -> [Episode] {
        (episodes[String(season)] ?? []).sorted { $0.episodeNum < $1.episodeNum }
    }
}

// MARK: - Movie detail

/// Metadata block returned by `get_vod_info` for movies. Panels are
/// inconsistent here, so every field is optional and several aliases are read.
struct MovieMeta: Decodable {
    let name: String?
    let plot: String?
    let cast: String?
    let director: String?
    let genre: String?
    let releaseDate: String?
    let year: String?
    let rating: String?
    let duration: String?
    let poster: String?
    /// Landscape artwork when the panel ships `backdrop_path`. `poster` falls
    /// back to it, but the hero needs the raw value so it can prefer a real
    /// poster for the sharp card and the backdrop for the full-bleed image.
    let backdrop: String?
    let youtubeTrailer: String?
    let tmdbID: String?
    let imdbID: String?

    enum CodingKeys: String, CodingKey {
        case name, plot, cast, director, genre, year, rating, duration
        case poster = "movie_image"
        case coverBig = "cover_big"
        case released = "releasedate"
        case releaseDateCamel = "releaseDate"
        case backdrop = "backdrop_path"
        case youtubeTrailer = "youtube_trailer"
        case tmdbID = "tmdb_id"
        case imdbID = "imdb_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.flexString(.name)
        plot = c.flexString(.plot)
        cast = c.flexString(.cast)
        director = c.flexString(.director)
        genre = c.flexString(.genre)
        year = c.flexString(.year)
        rating = c.flexString(.rating)
        duration = c.flexString(.duration)
        youtubeTrailer = c.flexString(.youtubeTrailer)
        tmdbID = c.flexString(.tmdbID)
        imdbID = c.flexString(.imdbID)
        let primaryPoster = c.flexString(.poster) ?? c.flexString(.coverBig)
        releaseDate = c.flexString(.released) ?? c.flexString(.releaseDateCamel)
        // `backdrop_path` is a string on some panels and an array on others.
        var rawBackdrop = c.flexString(.backdrop)
        if rawBackdrop == nil, let array = try? c.decode([String].self, forKey: .backdrop) {
            rawBackdrop = array.first
        }
        backdrop = rawBackdrop
        poster = primaryPoster ?? rawBackdrop
    }
}

struct MovieDetail: Decodable {
    let info: MovieMeta?

    enum CodingKeys: String, CodingKey { case info }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        info = try? c.decode(MovieMeta.self, forKey: .info)
    }
}

/// Everything the For You hero needs to render one slide. A series listing
/// carries these fields directly; movies get them from a small cached detail
/// pass. Missing values degrade to the poster and the catalog subtitle.
struct HeroDetails: Hashable, Sendable {
    /// TMDb title-treatment artwork, when available. Heroes show this in
    /// place of typed title text.
    var logo: URL? = nil
    var plot: String? = nil
    var genres: String? = nil
    var backdrop: URL? = nil
    var runtime: String? = nil
    var year: Int? = nil
    var rating: Double? = nil
}

/// Persisted answer from the small hero detail pass. `checkedAt` is stored
/// even when a panel returns nothing, so an empty result is not retried on
/// every launch.
struct HeroMetadata: Codable, Hashable, Sendable {
    /// TMDb logo artwork URL. nil with a `logoCheckedAt` means TMDb has none.
    var logo: URL? = nil
    var logoCheckedAt: Date? = nil
    /// When the provider last answered for this title. nil means the hero has
    /// not asked yet, so the entry may hold nothing but a logo. Files saved
    /// before this field existed decode it as nil; those titles are asked
    /// once more and then stamped.
    var providerCheckedAt: Date? = nil
    var plot: String? = nil
    var genres: String? = nil
    var backdrop: URL? = nil
    var runtime: String? = nil
    var year: Int? = nil
    var rating: Double? = nil
    var checkedAt: Date = Date()
}

extension HeroMetadata {
    /// True once the provider has answered, even if it sent nothing.
    var hasProviderDetails: Bool { providerCheckedAt != nil }

    /// Provider details are one half of an entry; the TMDb logo pass writes
    /// the other half and may finish first. Take the provider fields from
    /// `details` and keep whatever the logo pass already stored. A nil
    /// `details` is a request that failed: keep the entry as it is and leave
    /// the provider pass unmarked, so the title is asked again later.
    func mergingProviderDetails(_ details: HeroMetadata?) -> HeroMetadata {
        guard let details else { return self }
        var merged = details
        merged.logo = logo ?? details.logo
        merged.logoCheckedAt = logoCheckedAt ?? details.logoCheckedAt
        merged.providerCheckedAt = Date()
        return merged
    }
}

/// Pure rules for the hero's TMDb title logo. No SwiftUI and no app state,
/// so a shell guard can verify them without launching the app.
enum HeroLogoRules {
    /// TMDb renders logos in fixed widths. The hero draws a logo at most
    /// 96 pt tall, which is 192 px on a 2x display, so it needs at most
    /// `192 x aspect` px of width. Pick the smallest render that still
    /// fills that box, so the first slide downloads less. An unknown aspect
    /// falls back to the largest size instead of risking a blurry logo.
    static func tmdbLogoSize(aspectRatio: Double) -> String {
        guard aspectRatio > 0, aspectRatio.isFinite else { return "w780" }
        let neededWidth = 192 * aspectRatio
        if neededWidth <= 300 { return "w300" }
        if neededWidth <= 500 { return "w500" }
        return "w780"
    }
}

// MARK: - Playback

struct PlayerItem: Identifiable {
    let id = UUID()
    let kind: CatalogItem.Kind
    let itemID: String
    let title: String
    let subtitle: String?
    let url: URL
    let artwork: URL?
    let ext: String
    let seriesID: String?
    let seriesTitle: String?
    let season: Int?
    let episodeNum: Int?
    let startAt: Double?
    /// Optional external ids used by OpenSubtitles matching. Defaults keep
    /// every existing PlayerItem call site unchanged.
    var year: Int? = nil
    var tmdbID: String? = nil
    var imdbID: String? = nil
    /// Series parent ids for episodes (the series, not the individual episode).
    var seriesTMDBID: String? = nil
    var seriesIMDbID: String? = nil
    /// Set for movies opened from a TMDb collection. It lets the player offer
    /// the next film and list sequels without leaving playback.
    var collectionID: String? = nil
    var collectionTitle: String? = nil
}

extension String {
    /// The trimmed value, or `nil` when the provider sent only whitespace.
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Older resume rows stored the player's whole subtitle ("Severance —
    /// S1 · E6") as the show title. Drop the "Up Next · " shelf prefix and
    /// every trailing episode label so a resumed episode shows the show once.
    var showTitle: String? {
        var text = self
        let shelfPrefix = "Up Next · "
        while text.hasPrefix(shelfPrefix) {
            text.removeFirst(shelfPrefix.count)
        }
        while let label = text.range(of: #" — S\d+ · E\d+$"#, options: .regularExpression) {
            text.removeSubrange(label)
        }
        return text.nonEmpty
    }
}

/// Provider listings ship ratings as free text, often with long decimal tails
/// ("7.532000"). Cards and detail chips show a single whole number instead.
enum RatingText {
    /// The whole-number label for a numeric rating, or `nil` when the text is
    /// not a positive number so genres and other subtitles pass through.
    static func whole(_ raw: String?) -> String? {
        guard let text = raw?.nonEmpty, let value = Double(text), value > 0 else {
            return nil
        }
        return String(format: "%.0f", value)
    }

    static func whole(_ value: Double) -> String {
        String(format: "%.0f", value)
    }
}
