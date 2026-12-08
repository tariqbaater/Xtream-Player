import Foundation

// MARK: - Credential and preferences

/// OpenSubtitles uses two credentials: the app's API key and, optionally, a
/// user token from `/login`. Both are secrets and live only in the Keychain.
struct OpenSubtitlesCredential: Codable, Hashable, Sendable {
    let apiKey: String
    var username: String?
    var password: String?
    /// JWT from `/login`. Temporary; refreshed on demand when it expires.
    var token: String?
    /// Host returned by `/login` (`api` or `vip-api`).
    var baseURL: String?

    /// Non-reversible identity for caches. Never show the key itself in UI or logs.
    var fingerprint: String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in apiKey.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        let hex = String(hash, radix: 16).padding(toLength: 16, withPad: "0", startingAt: 0)
        return hex
    }

    var hasAccount: Bool {
        guard let username, let password else { return false }
        return !username.isEmpty && !password.isEmpty
    }
}

/// Non-secret subtitle defaults. These are preferences, not credentials, so
/// `UserDefaults` is appropriate here.
struct SubtitlePreferences: Codable, Hashable, Sendable {
    var languages: [String] = ["en"]
    var includeHearingImpaired = true
    var includeAI = true
    var trustedOnly = false
    /// Off by default: downloading subtitles spends the user's daily allowance.
    var autoFetch = false

    private enum Key {
        static let languages = "subtitleLanguages"
        static let hearingImpaired = "subtitleIncludeHearingImpaired"
        static let ai = "subtitleIncludeAI"
        static let trusted = "subtitleTrustedOnly"
        static let autoFetch = "subtitleAutoFetch"
    }

    static func load() -> SubtitlePreferences {
        let defaults = UserDefaults.standard
        var value = SubtitlePreferences()
        if let raw = defaults.string(forKey: Key.languages) {
            let parsed = raw.split(separator: ",").map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }.filter { !$0.isEmpty }
            if !parsed.isEmpty { value.languages = parsed }
        }
        if let flag = defaults.object(forKey: Key.hearingImpaired) as? Bool {
            value.includeHearingImpaired = flag
        }
        if let flag = defaults.object(forKey: Key.ai) as? Bool {
            value.includeAI = flag
        }
        if let flag = defaults.object(forKey: Key.trusted) as? Bool {
            value.trustedOnly = flag
        }
        if let flag = defaults.object(forKey: Key.autoFetch) as? Bool {
            value.autoFetch = flag
        }
        return value
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(languages.joined(separator: ","), forKey: Key.languages)
        defaults.set(includeHearingImpaired, forKey: Key.hearingImpaired)
        defaults.set(includeAI, forKey: Key.ai)
        defaults.set(trustedOnly, forKey: Key.trusted)
        defaults.set(autoFetch, forKey: Key.autoFetch)
    }
}

// MARK: - Errors

enum OpenSubtitlesError: LocalizedError, Sendable {
    case emptyKey
    case invalidKey
    case unauthorized
    case loginRequired
    case keychain
    case quotaExceeded(String?)
    case rateLimited
    case http(Int)
    case transport(String)
    case decoding(String)
    case noSubtitleFile
    case emptyResult

    var errorDescription: String? {
        switch self {
        case .emptyKey:
            return "Enter an OpenSubtitles API key first."
        case .invalidKey:
            return "OpenSubtitles rejected that API key. Check it and try again."
        case .unauthorized:
            return "OpenSubtitles denied access. Check the API key or sign in with your OpenSubtitles account."
        case .loginRequired:
            return "Sign in with your OpenSubtitles account in Settings to download subtitles."
        case .keychain:
            return "The Keychain could not save that OpenSubtitles credential. Try again."
        case .quotaExceeded(let reset):
            if let reset, !reset.isEmpty {
                return "Today's OpenSubtitles download limit is reached. It resets \(reset)."
            }
            return "Today's OpenSubtitles download limit is reached. Try again tomorrow."
        case .rateLimited:
            return "OpenSubtitles is rate-limiting requests. Wait a moment before searching again."
        case .http(let code):
            return "OpenSubtitles returned HTTP \(code)."
        case .transport(let detail):
            return "Couldn't reach OpenSubtitles: \(detail)"
        case .decoding(let detail):
            return "Couldn't read the OpenSubtitles response: \(detail)"
        case .noSubtitleFile:
            return "That subtitle has no downloadable file."
        case .emptyResult:
            return "OpenSubtitles returned no subtitle file."
        }
    }
}

// MARK: - Search query

struct OSSearchQuery: Hashable, Sendable {
    enum MediaKind: String, Hashable, Sendable { case movie, episode }

    var kind: MediaKind
    /// Movie title or episode title.
    var title: String
    var year: Int?
    var tmdbID: Int?
    var imdbID: Int?
    /// Series title for episodes; used as the text query.
    var parentTitle: String?
    var parentTMDbID: Int?
    var parentIMDbID: Int?
    var season: Int?
    var episode: Int?
    var moviehash: String?
    var movieByteSize: Int?
    var languages: [String] = ["en"]
    var includeHearingImpaired = true
    var includeAI = true
    var trustedOnly = false

    mutating func apply(_ preferences: SubtitlePreferences) {
        if !preferences.languages.isEmpty { languages = preferences.languages }
        includeHearingImpaired = preferences.includeHearingImpaired
        includeAI = preferences.includeAI
        trustedOnly = preferences.trustedOnly
    }

    /// Text sent to `/subtitles`. Series episodes are found by the show's title
    /// plus season/episode, not by the often generic episode title.
    var queryText: String {
        let raw = kind == .episode ? (parentTitle ?? title) : title
        return Self.cleanedTitle(raw).lowercased()
    }

    var cacheKey: String {
        let parts = [
            kind.rawValue, queryText,
            "y=\(year.map(String.init) ?? "-")",
            "tmdb=\(tmdbID.map(String.init) ?? "-")",
            "imdb=\(imdbID.map(String.init) ?? "-")",
            "pt=\((parentTitle ?? "").lowercased())",
            "ptmdb=\(parentTMDbID.map(String.init) ?? "-")",
            "pimdb=\(parentIMDbID.map(String.init) ?? "-")",
            "s=\(season.map(String.init) ?? "-")",
            "e=\(episode.map(String.init) ?? "-")",
            "hash=\(moviehash ?? "-")",
            "langs=\(normalizedLanguages.joined(separator: ","))",
            "hi=\(includeHearingImpaired)",
            "ai=\(includeAI)",
            "trusted=\(trustedOnly)"
        ]
        return parts.sorted().joined(separator: "|")
    }

    /// OpenSubtitles caches on the exact query string: send sorted keys, no
    /// default values, and lower-case text so redirects are avoided.
    func parameters() -> [String: String] {
        var result: [String: String] = [:]
        if let tmdbID { result["tmdb_id"] = String(tmdbID) }
        if let imdbID { result["imdb_id"] = String(imdbID) }
        if let season, season > 0 { result["season_number"] = String(season) }
        if let episode, episode > 0 { result["episode_number"] = String(episode) }
        if let parentTMDbID { result["parent_tmdb_id"] = String(parentTMDbID) }
        if let parentIMDbID { result["parent_imdb_id"] = String(parentIMDbID) }
        if kind == .movie, let year { result["year"] = String(year) }
        if let moviehash { result["moviehash"] = moviehash }
        if let movieByteSize, movieByteSize > 0 { result["moviebytesize"] = String(movieByteSize) }
        let text = queryText
        if !text.isEmpty { result["query"] = text }
        if !normalizedLanguages.isEmpty { result["languages"] = normalizedLanguages.joined(separator: ",") }
        // These are the API defaults; sending them only lowers cache hit rates.
        if !includeHearingImpaired { result["hearing_impaired"] = "exclude" }
        if !includeAI { result["ai_translated"] = "exclude" }
        if trustedOnly { result["trusted_sources"] = "only" }
        return result
    }

    private var normalizedLanguages: [String] {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        return languages
            .map { raw in
                raw.lowercased().filter { character in
                    character.unicodeScalars.allSatisfy { allowed.contains($0) }
                }
            }
            .filter { !$0.isEmpty }
            .sorted()
    }

    /// Provider titles often ship as release names
    /// (`Dune.Part.Two.2024.1080p.WEB-DL.DDP5.1.Atmos.HDR.H.265-GROUP`).
    /// Sending that whole string to OpenSubtitles makes matching worse, not
    /// better, so strip the technical tokens and keep the human title.
    private static let releaseNoisePatterns: [String] = [
        #"(?i)\b(?:19|20)\d{2}\b"#,                                  // year
        #"(?i)\b\d{3,4}p\b"#,                                        // resolution
        #"(?i)\buhd\b|\b4k\b|\bhdr10plus\b|\bhdr10\b|\bhdr\b|\bdv\b|\bdolby\s?vision\b"#,
        #"(?i)\bweb[-_. ]?dl\b|\bwebrip\b|\bbluray\b|\bblueray\b|\bbdrip\b|\bbrrip\b|\bdvdrip\b|\bdvd\b|\bhdtv\b|\bremux\b|\bcam\b"#,
        #"(?i)\bx264\b|\bx265\b|\bh264\b|\bh265\b|\bhevc\b|\bavc\b|\bh[._-]?26[45]\b|\bxvid\b|\bdivx\b"#,
        #"(?i)\bddp?5[._-]?1\b|\bac3\b|\beac3\b|\bdts\b|\batmos\b|\btruehd\b|\bflac\b|\baac\b|\bdd\b"#,
        #"(?i)\bs\d{1,2}e\d{1,3}\b|\b\d{1,2}x\d{2,3}\b"#,          // season / episode
        #"(?i)\bproper\b|\brepack\b|\binternal\b|\blimited\b|\bextended\b|\bunrated\b|\bdirectors?[._-]?cut\b|\btheatrical\b"#,
        #"-[A-Z0-9]{2,12}$"#                                         // trailing release group
    ]

    static func cleanedTitle(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Movie (2021)" and "Movie 2021" both ship in provider catalogs.
        if text.hasSuffix(")"), let open = text.lastIndex(of: "(") {
            let inside = String(text[text.index(after: open)..<text.index(before: text.endIndex)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if inside.count == 4, inside.allSatisfy(\.isNumber) {
                text = String(text[..<open])
            }
        }
        for pattern in Self.releaseNoisePatterns {
            text = text.replacingOccurrences(
                of: pattern, with: " ", options: [.regularExpression, .caseInsensitive]
            )
        }
        let separators = CharacterSet(charactersIn: "._- ")
        let words = text.components(separatedBy: separators).filter { !$0.isEmpty }
        let cleaned = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        // A film can be named after a year ("1917"). Never send an empty query.
        return cleaned.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    }

    /// Title comparison ignores case, punctuation and leading articles. Both
    /// sides are already release-noise-free after `cleanedTitle`.
    fileprivate static func normalizedTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = cleanedTitle(raw).lowercased()
        var words: [String] = []
        var current = ""
        for character in cleaned {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        let meaningful = words.filter { word in
            word != "the" && word != "a" && word != "an"
        }
        let text = meaningful.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// Enough token overlap to treat two titles as the same feature. One token
    /// in common out of three ("Dune" vs "Dune Part Two") is deliberately too
    /// little: that is a different film, not a formatting difference.
    fileprivate static func titlesAgree(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs || lhs.contains(rhs) || rhs.contains(lhs) { return true }
        let left = Set(lhs.split(separator: " ").map(String.init))
        let right = Set(rhs.split(separator: " ").map(String.init))
        guard !left.isEmpty, !right.isEmpty else { return false }
        let overlap = Double(left.intersection(right).count)
        return overlap / Double(max(left.count, right.count)) >= 0.5
    }

    static func normalizedIMDbID(_ raw: String?) -> Int? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if text.lowercased().hasPrefix("tt") { text = String(text.dropFirst(2)) }
        text = text.filter(\.isNumber)
        while text.count > 1, text.first == "0" { text.removeFirst() }
        return Int(text)
    }
}

// MARK: - Result

struct OSSubtitleResult: Identifiable, Hashable, Sendable {
    let fileID: Int
    let subtitleID: String
    let fileName: String
    let language: String
    let release: String
    let downloadCount: Int
    let rating: Double?
    let hearingImpaired: Bool
    let aiTranslated: Bool
    let trusted: Bool
    let moviehashMatch: Bool
    let featureTitle: String?
    let featureYear: Int?
    let featureIMDbID: Int?
    let featureTMDbID: Int?
    let parentIMDbID: Int?
    let parentTMDbID: Int?
    let season: Int?
    let episode: Int?

    var id: String { "\(fileID)" }

    /// `/download` converts to SRT via `sub_format: "srt"`, so the temporary
    /// file VLC opens must carry that extension regardless of the source name.
    var srtFileName: String {
        ((fileName as NSString).deletingPathExtension as NSString).appendingPathExtension("srt")
            ?? "subtitle.srt"
    }

    var badgeText: String {
        var badges: [String] = []
        if moviehashMatch { badges.append("Exact file match") }
        if trusted { badges.append("Trusted") }
        if hearingImpaired { badges.append("HI") }
        if aiTranslated { badges.append("AI") }
        return badges.joined(separator: " · ")
    }

    /// How well a result agrees with the stream being played. Missing metadata
    /// stays neutral: OpenSubtitles often omits `feature_details` fields, so we
    /// only call a conflict when the API explicitly says something different.
    enum MatchVerdict {
        case conflict
        case plausible
        case confirmed
    }

    func matchVerdict(for query: OSSearchQuery) -> MatchVerdict {
        // A movie hash is authoritative only when OpenSubtitles confirms it.
        if query.moviehash != nil {
            return moviehashMatch ? .confirmed : .plausible
        }

        var conflict = false
        var confirmed = false

        // Explicit identifier disagreements are the strongest wrong-title
        // evidence. A missing echoed id is unknown, not a disagreement.
        if let wanted = query.tmdbID, let got = featureTMDbID, wanted != got { conflict = true }
        if let wanted = query.imdbID, let got = featureIMDbID, wanted != got { conflict = true }
        if let wanted = query.parentTMDbID, let got = parentTMDbID, wanted != got { conflict = true }
        if let wanted = query.parentIMDbID, let got = parentIMDbID, wanted != got { conflict = true }

        if query.kind == .episode {
            if let wanted = query.season, let got = season, wanted != got { conflict = true }
            if let wanted = query.episode, let got = episode, wanted != got { conflict = true }
            // Episode titles are named inconsistently across providers, so a
            // title mismatch alone never condemns an otherwise valid hit.
            if let wanted = query.parentTMDbID, parentTMDbID == wanted { confirmed = true }
            if let wanted = query.parentIMDbID, parentIMDbID == wanted { confirmed = true }
            if let wantedSeason = query.season, let gotSeason = season,
               wantedSeason == gotSeason,
               let wantedEpisode = query.episode, let gotEpisode = episode,
               wantedEpisode == gotEpisode {
                confirmed = true
            }
        } else {
            if let wanted = query.year, let got = featureYear, wanted != got { conflict = true }
            let wantedTitle = OSSearchQuery.normalizedTitle(query.title)
            let gotTitle = OSSearchQuery.normalizedTitle(featureTitle)
            if let wantedTitle, let gotTitle {
                if OSSearchQuery.titlesAgree(wantedTitle, gotTitle) {
                    if query.year == nil || featureYear == query.year { confirmed = true }
                } else {
                    conflict = true
                }
            }
            if let wanted = query.tmdbID, featureTMDbID == wanted { confirmed = true }
            if let wanted = query.imdbID, featureIMDbID == wanted { confirmed = true }
        }

        return conflict ? .conflict : (confirmed ? .confirmed : .plausible)
    }

    /// Ranking behind the "Top matches" list and the auto-pick. A result that
    /// disagrees with the stream is pushed below every plausible hit no matter
    /// how popular it is; confirmed matches sort first. Within each group we
    /// blend trust, user rating, popularity and the viewer's language order.
    func rankScore(for query: OSSearchQuery) -> Double {
        let verdict = matchVerdict(for: query)
        var score: Double
        switch verdict {
        case .conflict: score = -2_000
        case .plausible: score = 0
        case .confirmed: score = 1_000
        }
        if moviehashMatch { score += 500 }
        if trusted { score += 200 }
        score += (rating ?? 0) * 20
        score += log10(Double(max(downloadCount, 0) + 1)) * 12
        let language = self.language.lowercased()
        if let index = query.languages.firstIndex(of: language) {
            score += Double(max(0, 60 - index * 12))
        }
        if hearingImpaired && !query.includeHearingImpaired { score -= 40 }
        if aiTranslated && !query.includeAI { score -= 40 }
        return score
    }
}

struct OSDownloadedSubtitle: Sendable {
    let data: Data
    let fileName: String
    let remaining: Int?

    var pathExtension: String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["srt", "vtt", "ass", "ssa", "sub"].contains(ext) ? ext : "srt"
    }
}

// MARK: - Wire decoding

private struct OSValue: Decodable {
    let text: String?
    let number: Double?
    let boolean: Bool?

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            text = nil; number = nil; boolean = nil
        } else if let value = try? c.decode(String.self) {
            text = value; number = Double(value); boolean = nil
        } else if let value = try? c.decode(Bool.self) {
            text = nil; number = nil; boolean = value
        } else if let value = try? c.decode(Double.self) {
            text = nil; number = value; boolean = nil
        } else {
            throw DecodingError.typeMismatch(OSValue.self, .init(
                codingPath: decoder.codingPath, debugDescription: "Expected a scalar"
            ))
        }
    }
}

private extension KeyedDecodingContainer {
    func osString(_ key: Key) -> String? {
        guard let value = try? decodeIfPresent(OSValue.self, forKey: key) else { return nil }
        return value.text
    }

    func osInt(_ key: Key) -> Int? {
        guard let value = try? decodeIfPresent(OSValue.self, forKey: key) else { return nil }
        if let number = value.number { return Int(number) }
        if let text = value.text { return Int(text) ?? Int(Double(text) ?? 0) }
        return nil
    }

    func osDouble(_ key: Key) -> Double? {
        guard let value = try? decodeIfPresent(OSValue.self, forKey: key) else { return nil }
        return value.number ?? value.text.flatMap(Double.init)
    }

    func osBool(_ key: Key) -> Bool {
        guard let value = try? decodeIfPresent(OSValue.self, forKey: key) else { return false }
        if let boolean = value.boolean { return boolean }
        if let number = value.number { return number != 0 }
        if let text = value.text { return text == "1" || text.lowercased() == "true" }
        return false
    }
}

private struct OSSearchResponse: Decodable {
    let data: [OSSubtitleEntry]
    enum CodingKeys: String, CodingKey { case data }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = (try? c.decode([OSSubtitleEntry].self, forKey: .data)) ?? []
    }
}

private struct OSSubtitleEntry: Decodable {
    let id: String
    let attributes: OSAttributes
}

private struct OSAttributes: Decodable {
    let subtitleID: String?
    let language: String?
    let downloadCount: Int?
    let ratings: Double?
    let hearingImpaired: Bool
    let aiTranslated: Bool
    let fromTrusted: Bool
    let moviehashMatch: Bool
    let release: String?
    let feature: OSFeatureDetails?
    let files: [OSFile]

    enum CodingKeys: String, CodingKey {
        case subtitleID = "subtitle_id"
        case language
        case downloadCount = "download_count"
        case ratings
        case hearingImpaired = "hearing_impaired"
        case aiTranslated = "ai_translated"
        case fromTrusted = "from_trusted"
        case moviehashMatch = "moviehash_match"
        case release
        case feature = "feature_details"
        case files
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subtitleID = c.osString(.subtitleID)
        language = c.osString(.language)
        downloadCount = c.osInt(.downloadCount)
        ratings = c.osDouble(.ratings)
        hearingImpaired = c.osBool(.hearingImpaired)
        aiTranslated = c.osBool(.aiTranslated)
        fromTrusted = c.osBool(.fromTrusted)
        moviehashMatch = c.osBool(.moviehashMatch)
        release = c.osString(.release)
        feature = try? c.decode(OSFeatureDetails.self, forKey: .feature)
        files = (try? c.decode([OSFile].self, forKey: .files)) ?? []
    }
}

private struct OSFeatureDetails: Decodable {
    let title: String?
    let year: Int?
    let imdbID: Int?
    let tmdbID: Int?
    let parentIMDbID: Int?
    let parentTMDbID: Int?
    let season: Int?
    let episode: Int?

    enum CodingKeys: String, CodingKey {
        case title, year
        case season = "season_number"
        case imdbID = "imdb_id"
        case tmdbID = "tmdb_id"
        case parentIMDbID = "parent_imdb_id"
        case parentTMDbID = "parent_tmdb_id"
        case episode = "episode_number"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.osString(.title)
        year = c.osInt(.year)
        imdbID = c.osInt(.imdbID)
        tmdbID = c.osInt(.tmdbID)
        parentIMDbID = c.osInt(.parentIMDbID)
        parentTMDbID = c.osInt(.parentTMDbID)
        season = c.osInt(.season)
        episode = c.osInt(.episode)
    }
}

private struct OSFile: Decodable {
    let fileID: Int
    let fileName: String
    let cdNumber: Int?

    enum CodingKeys: String, CodingKey {
        case fileID = "file_id"
        case fileName = "file_name"
        case cdNumber = "cd_number"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = c.osInt(.fileID), id > 0 else {
            throw DecodingError.keyNotFound(CodingKeys.fileID, .init(
                codingPath: decoder.codingPath, debugDescription: "Missing file_id"
            ))
        }
        fileID = id
        fileName = c.osString(.fileName) ?? "subtitle.srt"
        cdNumber = c.osInt(.cdNumber)
    }
}

private struct OSDownloadResponse: Decodable {
    let link: String?
    let fileName: String?
    let remaining: Int?

    enum CodingKeys: String, CodingKey {
        case link, fileName = "file_name", remaining
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        link = c.osString(.link)
        fileName = c.osString(.fileName)
        remaining = c.osInt(.remaining)
    }
}

private struct OSLoginResponse: Decodable {
    let token: String?
    let baseURL: String?
    enum CodingKeys: String, CodingKey {
        case token
        case baseURL = "base_url"
    }
}

private struct OSErrorResponse: Decodable {
    let message: String?
    let status: String?
    enum CodingKeys: String, CodingKey { case message, status }
}

// MARK: - Service

enum OpenSubtitlesService {
    private static let userAgent = "XtreamPlayer v1.0"
    private static let defaultHost = "api.opensubtitles.com"

    /// Search results are cheap but still rate-limited; a short in-memory cache
    /// keeps repeated panel opens from issuing the same request.
    private final class SearchCache: @unchecked Sendable {
        struct Entry { let date: Date; let results: [OSSubtitleResult] }
        private let lock = NSLock()
        private var entries: [String: Entry] = [:]

        func value(for key: String) -> [OSSubtitleResult]? {
            lock.lock(); defer { lock.unlock() }
            guard let entry = entries[key],
                  Date().timeIntervalSince(entry.date) < 10 * 60 else { return nil }
            return entry.results
        }

        func store(_ results: [OSSubtitleResult], for key: String) {
            lock.lock(); defer { lock.unlock() }
            // Drop stale entries before adding a new one.
            entries = entries.filter { Date().timeIntervalSince($0.value.date) < 10 * 60 }
            entries[key] = Entry(date: Date(), results: results)
        }

        func removeAll() {
            lock.lock(); defer { lock.unlock() }
            entries.removeAll()
        }
    }

    private static let searchCache = SearchCache()

    static func validateAPIKey(_ raw: String) async throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenSubtitlesError.emptyKey }
        let credential = OpenSubtitlesCredential(apiKey: key)
        _ = try await perform(
            url: endpoint("infos/languages", credential: credential),
            credential: credential,
            includeToken: false
        )
        searchCache.removeAll()
    }

    static func login(
        apiKey rawKey: String,
        username rawUsername: String,
        password rawPassword: String
    ) async throws -> OpenSubtitlesCredential {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = rawPassword
        guard !key.isEmpty, !username.isEmpty, !password.isEmpty else {
            throw OpenSubtitlesError.emptyKey
        }
        let credential = OpenSubtitlesCredential(apiKey: key, username: username, password: password)
        let body: [String: String] = ["username": username, "password": password]
        let payload = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await perform(
            url: endpoint("login", credential: credential),
            credential: credential,
            method: "POST",
            body: payload,
            includeToken: false
        )
        let decoded = try decode(OSLoginResponse.self, from: data)
        guard let token = decoded.token?.nonEmpty else {
            throw OpenSubtitlesError.unauthorized
        }
        searchCache.removeAll()
        return OpenSubtitlesCredential(
            apiKey: key,
            username: username,
            password: password,
            token: token,
            baseURL: decoded.baseURL
        )
    }

    static func search(
        query: OSSearchQuery,
        credential: OpenSubtitlesCredential
    ) async throws -> [OSSubtitleResult] {
        guard !credential.apiKey.isEmpty else { throw OpenSubtitlesError.emptyKey }
        let cacheKey = "\(credential.fingerprint)|\(query.cacheKey)"
        if let cached = searchCache.value(for: cacheKey) { return cached }

        let parameters = query.parameters()
        let data = try await searchData(parameters: parameters, credential: credential, includeToken: true)
        let response = try decode(OSSearchResponse.self, from: data)
        let results = response.data.compactMap { entry -> OSSubtitleResult? in
            // Multi-CD releases reference the same subtitle id; prefer part 1.
            let file = entry.attributes.files.min {
                ($0.cdNumber ?? Int.max) < ($1.cdNumber ?? Int.max)
            } ?? entry.attributes.files.first
            guard let file else { return nil }
            let feature = entry.attributes.feature
            return OSSubtitleResult(
                fileID: file.fileID,
                subtitleID: entry.attributes.subtitleID ?? entry.id,
                fileName: file.fileName,
                language: entry.attributes.language ?? "?",
                release: entry.attributes.release?.nonEmpty ?? file.fileName,
                downloadCount: entry.attributes.downloadCount ?? 0,
                rating: entry.attributes.ratings,
                hearingImpaired: entry.attributes.hearingImpaired,
                aiTranslated: entry.attributes.aiTranslated,
                trusted: entry.attributes.fromTrusted,
                moviehashMatch: entry.attributes.moviehashMatch,
                featureTitle: feature?.title,
                featureYear: feature?.year,
                featureIMDbID: feature?.imdbID,
                featureTMDbID: feature?.tmdbID,
                parentIMDbID: feature?.parentIMDbID,
                parentTMDbID: feature?.parentTMDbID,
                season: feature?.season,
                episode: feature?.episode
            )
        }
        searchCache.store(results, for: cacheKey)
        return results
    }

    static func download(
        _ result: OSSubtitleResult,
        credential: OpenSubtitlesCredential
    ) async throws -> OSDownloadedSubtitle {
        guard !credential.apiKey.isEmpty else { throw OpenSubtitlesError.emptyKey }
        let body: [String: Any] = [
            "file_id": result.fileID,
            "file_name": result.fileName,
            "sub_format": "srt"
        ]
        let payload: Data
        do {
            payload = try JSONSerialization.data(withJSONObject: body)
        } catch {
            throw OpenSubtitlesError.decoding("Couldn't build the download request")
        }
        let data: Data
        do {
            let (responseData, _) = try await perform(
                url: endpoint("download", credential: credential),
                credential: credential,
                method: "POST",
                body: payload
            )
            data = responseData
        } catch OpenSubtitlesError.unauthorized where credential.hasAccount {
            // A JWT can expire while the app is open. Log in once and retry.
            let refreshed = try await login(
                apiKey: credential.apiKey,
                username: credential.username ?? "",
                password: credential.password ?? ""
            )
            let (responseData, _) = try await perform(
                url: endpoint("download", credential: refreshed),
                credential: refreshed,
                method: "POST",
                body: payload
            )
            data = responseData
        } catch OpenSubtitlesError.unauthorized {
            throw OpenSubtitlesError.loginRequired
        }

        let response = try decode(OSDownloadResponse.self, from: data)
        guard let linkText = response.link?.nonEmpty, let link = URL(string: linkText) else {
            throw OpenSubtitlesError.emptyResult
        }
        let (fileData, _) = try await perform(
            url: link,
            credential: credential,
            acceptJSON: false
        )
        guard !fileData.isEmpty else { throw OpenSubtitlesError.emptyResult }
        return OSDownloadedSubtitle(
            data: fileData,
            fileName: response.fileName?.nonEmpty ?? result.fileName,
            remaining: response.remaining
        )
    }

    // MARK: Internals

    private static func searchData(
        parameters: [String: String],
        credential: OpenSubtitlesCredential,
        includeToken: Bool
    ) async throws -> Data {
        guard var components = URLComponents(
            url: endpoint("subtitles", credential: credential),
            resolvingAgainstBaseURL: false
        ) else {
            throw OpenSubtitlesError.transport("Invalid search URL")
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        components.percentEncodedQuery = parameters.keys.sorted().compactMap { key in
            guard let value = parameters[key] else { return nil }
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
        guard let url = components.url else {
            throw OpenSubtitlesError.transport("Invalid search URL")
        }
        do {
            let (data, _) = try await perform(url: url, credential: credential, includeToken: includeToken)
            return data
        } catch OpenSubtitlesError.unauthorized where includeToken && credential.token != nil {
            // VIP hosts require the token for search; the public host does not.
            // If it has expired, a key-only request still works on the public host.
            guard let fallback = URL(string: endpoint("subtitles", credential: credential).absoluteString
                                        + "?" + (components.percentEncodedQuery ?? "")) else {
                throw OpenSubtitlesError.transport("Invalid search URL")
            }
            let (data, _) = try await perform(
                url: fallback,
                credential: credential,
                includeToken: false
            )
            return data
        }
    }

    private static func endpoint(_ path: String, credential: OpenSubtitlesCredential) -> URL {
        let raw = credential.baseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? defaultHost
        let host = raw
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .components(separatedBy: "/").first ?? defaultHost
        // Only hosts OpenSubtitles itself can return are accepted.
        let safeHost = host == "vip-api.opensubtitles.com" ? host : defaultHost
        return URL(string: "https://\(safeHost)/api/v1/\(path)")!
    }

    private static func perform(
        url: URL,
        credential: OpenSubtitlesCredential,
        method: String = "GET",
        body: Data? = nil,
        includeToken: Bool = true,
        acceptJSON: Bool = true,
        allowsRetry: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(credential.apiKey, forHTTPHeaderField: "Api-Key")
        if acceptJSON { request.setValue("application/json", forHTTPHeaderField: "Accept") }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if includeToken, let token = credential.token?.nonEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw OpenSubtitlesError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw OpenSubtitlesError.transport("Unexpected response")
        }
        // 520 is Cloudflare's "origin returned nothing" error. OpenSubtitles
        // intermittently emits it on login/download; one short retry recovers
        // most cases without touching the viewer's daily allowance.
        if allowsRetry, (500..<600).contains(http.statusCode),
           http.statusCode != 501, http.statusCode != 505 {
            try await Task.sleep(nanoseconds: 400_000_000)
            return try await perform(
                url: url,
                credential: credential,
                method: method,
                body: body,
                includeToken: includeToken,
                acceptJSON: acceptJSON,
                allowsRetry: false
            )
        }
        guard (200..<300).contains(http.statusCode) else {
            throw statusError(http.statusCode, data: data)
        }
        return (data, http)
    }

    private static func statusError(_ code: Int, data: Data) -> OpenSubtitlesError {
        let message = (try? decode(OSErrorResponse.self, from: data))?.message?.nonEmpty
        switch code {
        case 401, 403:
            return .unauthorized
        case 429:
            return .rateLimited
        case 400, 402, 406:
            let lower = message?.lowercased() ?? ""
            if lower.contains("download") || lower.contains("limit") {
                return .quotaExceeded(message)
            }
            return .http(code)
        default:
            return .http(code)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw OpenSubtitlesError.decoding(error.localizedDescription)
        }
    }
}

// MARK: - Downloaded file cache

/// Downloaded subtitle files are cached by file id so replaying a title does
/// not spend another item from the user's daily quota. Temporary download URLs
/// are never cached — only the file bytes are.
enum SubtitleCache {
    private static let directory: URL = {
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return root.appendingPathComponent("XtreamPlayer/Subtitles", isDirectory: true)
    }()

    private static func fileURL(for result: OSSubtitleResult, fingerprint: String) -> URL {
        var hash: UInt64 = 14_695_981_039_346_656_037
        let key = "\(fingerprint)|\(result.fileID)|\(result.language.lowercased())"
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        let name = String(hash, radix: 16).padding(toLength: 16, withPad: "0", startingAt: 0)
        let ext = (result.fileName as NSString).pathExtension.lowercased()
        let safeExt = ["srt", "vtt", "ass", "ssa", "sub"].contains(ext) ? ext : "srt"
        return directory.appendingPathComponent("\(name).\(safeExt)")
    }

    static func data(for result: OSSubtitleResult, fingerprint: String) -> Data? {
        try? Data(contentsOf: fileURL(for: result, fingerprint: fingerprint))
    }

    @discardableResult
    static func store(_ data: Data, for result: OSSubtitleResult, fingerprint: String) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(for: result, fingerprint: fingerprint), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Keeps the cache from growing without bound across many watched titles.
    static func prune() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey],
            options: .skipsHiddenFiles
        )) ?? []
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        for file in files {
            let date = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate
            if let date, date < cutoff {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

// MARK: - PlayerItem bridge

extension PlayerItem {
    /// Metadata carried from the catalog into the player, normalised for the
    /// OpenSubtitles query shape. Episodes are identified by their show's ids.
    var subtitleSearchQuery: OSSearchQuery {
        let isEpisode = kind == .series && season != nil
        let showTitle = (seriesTitle ?? subtitle ?? "").showTitle ?? ""
        return OSSearchQuery(
            kind: isEpisode ? .episode : .movie,
            title: title,
            year: year,
            tmdbID: OSSearchQuery.normalizedTMDBID(tmdbID),
            imdbID: OSSearchQuery.normalizedIMDbID(imdbID),
            parentTitle: isEpisode ? showTitle : nil,
            parentTMDbID: isEpisode
                ? (OSSearchQuery.normalizedTMDBID(seriesTMDBID) ?? OSSearchQuery.normalizedTMDBID(tmdbID))
                : nil,
            parentIMDbID: isEpisode
                ? (OSSearchQuery.normalizedIMDbID(seriesIMDbID) ?? OSSearchQuery.normalizedIMDbID(imdbID))
                : nil,
            season: season,
            episode: episodeNum
        )
    }
}

extension OSSearchQuery {
    static func normalizedTMDBID(_ raw: String?) -> Int? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        let digits = text.filter(\.isNumber)
        return Int(digits)
    }
}
