import Foundation

/// One XMLTV channel. `id` is the feed's own compact identifier; `name` is
/// usually the value the IPTV panel also puts in `epg_channel_id`.
struct EPGChannel: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let image: URL?
}

/// One scheduled programme. The id is derived from the feed fields so it stays
/// stable across reloads (needed for `ScrollViewReader` and SwiftUI diffs).
struct EPGProgram: Codable, Hashable, Identifiable {
    let id: String
    let channelID: String
    let title: String
    let subtitle: String?
    let summary: String?
    let category: String?
    let image: URL?
    let start: Date
    let end: Date

    func isLive(at date: Date) -> Bool {
        date >= start && date < end
    }

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// A parsed XMLTV guide plus the indexes needed to map an IPTV channel onto
/// one of the guide's channels. Cached as JSON between launches.
struct EPGFeed: Codable {
    let sourceURL: String
    let fetchedAt: Date
    let channels: [EPGChannel]
    let programs: [EPGProgram]

    /// Four lookup tiers, most confident first: punctuation-insensitive exact
    /// names, region/quality-stripped names, then two semantic forms for feeds
    /// like epgshare01 that use `beIN_SPORTS1_DIGITAL_Mono_AR.bein` instead of
    /// `beIN SPORTS 1.qa`. Keeping them separate stops a later `DIGITAL` row
    /// from stealing `beIN SPORTS 1`.
    private let exactAliases: [String: String]
    private let looseAliases: [String: String]
    private let semanticAliases: [String: String]
    private let semanticNoLanguageAliases: [String: String]
    private let channelsByID: [String: EPGChannel]
    /// Programmes indexed by feed channel. The guide draws one row per provider
    /// channel, so scanning the full feed for every row would repeat the same
    /// O(programmes) filter dozens of times per redraw.
    private let programsByChannel: [String: [EPGProgram]]

    private enum CodingKeys: String, CodingKey {
        case sourceURL, fetchedAt, channels, programs
    }

    init(sourceURL: String, fetchedAt: Date = Date(),
         channels: [EPGChannel], programs: [EPGProgram]) {
        self.sourceURL = sourceURL
        self.fetchedAt = fetchedAt
        self.channels = channels
        self.programs = programs

        var exact: [String: String] = [:]
        var loose: [String: String] = [:]
        var semantic: [String: String] = [:]
        var semanticNoLanguage: [String: String] = [:]
        var byID: [String: EPGChannel] = [:]
        for channel in channels {
            byID[channel.id] = channel
            for candidate in [channel.id, channel.name] {
                let raw = Self.normalizedRaw(candidate)
                let relaxed = Self.normalizedLoose(candidate)
                let smart = Self.normalizedSemantic(candidate)
                if !raw.isEmpty, exact[raw] == nil { exact[raw] = channel.id }
                if !relaxed.isEmpty, loose[relaxed] == nil { loose[relaxed] = channel.id }
                if !smart.full.isEmpty, semantic[smart.full] == nil { semantic[smart.full] = channel.id }
                if !smart.noLanguage.isEmpty,
                   semanticNoLanguage[smart.noLanguage] == nil {
                    semanticNoLanguage[smart.noLanguage] = channel.id
                }
            }
        }
        exactAliases = exact
        looseAliases = loose
        semanticAliases = semantic
        semanticNoLanguageAliases = semanticNoLanguage
        channelsByID = byID
        programsByChannel = Dictionary(grouping: programs, by: \.channelID)
            .mapValues { $0.sorted { $0.start < $1.start } }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let sourceURL = try c.decode(String.self, forKey: .sourceURL)
        let fetchedAt = try c.decode(Date.self, forKey: .fetchedAt)
        let channels = try c.decode([EPGChannel].self, forKey: .channels)
        let programs = try c.decode([EPGProgram].self, forKey: .programs)
        self.init(sourceURL: sourceURL, fetchedAt: fetchedAt,
                  channels: channels, programs: programs)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sourceURL, forKey: .sourceURL)
        try c.encode(fetchedAt, forKey: .fetchedAt)
        try c.encode(channels, forKey: .channels)
        try c.encode(programs, forKey: .programs)
    }

    /// Resolve a provider channel to the feed channel it should read.
    ///
    /// Open-EPG compacts ids (`beINSPORTS1.qa`) while the panel supplies
    /// display names (`beIN SPORTS 1.qa`), so compare normalised aliases of
    /// both. `epg_channel_id` wins; the visible title is the fallback for
    /// panels that leave that field empty.
    func channel(epgID: String?, title: String?) -> EPGChannel? {
        let candidates = [epgID, title].compactMap { $0 }.filter { !$0.isEmpty }
        for candidate in candidates {
            if let id = exactAliases[Self.normalizedRaw(candidate)],
               let channel = channelsByID[id] { return channel }
        }
        for candidate in candidates {
            if let id = looseAliases[Self.normalizedLoose(candidate)],
               let channel = channelsByID[id] { return channel }
        }
        for candidate in candidates {
            let keys = Self.normalizedSemantic(candidate)
            if let id = semanticAliases[keys.full],
               let channel = channelsByID[id] { return channel }
            if let id = semanticNoLanguageAliases[keys.noLanguage],
               let channel = channelsByID[id] { return channel }
        }
        return nil
    }

    /// Upcoming programmes for one provider channel, from 30 minutes before
    /// `now` through the next six hours. That keeps the current programme in
    /// the strip without paging through days of past XMLTV rows.
    func programs(epgID: String?, title: String?, now: Date = Date()) -> [EPGProgram] {
        guard let channel = channel(epgID: epgID, title: title) else { return [] }
        let from = now.addingTimeInterval(-30 * 60)
        let to = now.addingTimeInterval(6 * 60 * 60)
        // Use the per-channel index. Scanning the entire multi-day feed here
        // cost O(all programmes) for every channel row in the live sidebar.
        return (programsByChannel[channel.id] ?? []).filter {
            $0.end > from && $0.start < to
        }
    }

    /// Programmes for one feed channel inside a guide window. Rows draw only
    /// what intersects the visible window, so a multi-day feed stays cheap.
    func programs(channelID: String, from start: Date, to end: Date) -> [EPGProgram] {
        (programsByChannel[channelID] ?? []).filter { $0.end > start && $0.start < end }
    }

    func hasChannel(_ id: String) -> Bool { channelsByID[id] != nil }

    /// IPTV playlists append display resolution to the visible name
    /// (`Al Arabiya English (1080p)`) while XMLTV feeds leave it out. It is a
    /// presentation detail, not part of the channel identity, so both fuzzy
    /// lookup tiers ignore it.
    private static let qualityTokens: Set<String> = [
        "240p", "360p", "480p", "540p", "576p", "720p", "1080i", "1080p",
        "1440p", "2160p", "4320p", "4k", "8k", "sd", "hd", "fhd", "uhd"
    ]

    /// Punctuation- and case-insensitive, but keeps every word. This is the
    /// high-confidence tier: both sources often spell the same channel id
    /// differently only in spacing/casing.
    static func normalizedRaw(_ value: String) -> String {
        fold(value).filter { $0.isLetter || $0.isNumber }
    }

    /// Fallback tier for provider labels that append region or quality markers
    /// the XMLTV feed doesn't use (`BEIN SPORTS 1 4K`, `MBC 1 HD.sa`). `DIGITAL`
    /// is kept because the feed has genuinely separate digital variants.
    static func normalizedLoose(_ value: String) -> String {
        let ignored = qualityTokens.union(["qa", "sa", "ae", "uk", "us"])
        let tokens = fold(value)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !ignored.contains($0) }
        return tokens.joined()
    }

    /// epgshare01 names channels `beIN_SPORTS1_DIGITAL_Mono_AR.bein` while the
    /// panel says `beIN SPORTS 1.qa`. Strip feed/panel decoration (`bein`,
    /// `digital`, `mono`, `qa`, `logos`, …), fold language words to ar/en/fr,
    /// and split glued tokens like `SPORTS1`. Returns a language-aware key and
    /// a language-free key; the latter lets a plain provider channel find the
    /// feed's generic variant while `EN`/`FR` channels still find theirs.
    private static func normalizedSemantic(_ value: String) -> (full: String, noLanguage: String) {
        var folded = fold(value)
        let namedLanguage = folded.contains("english")
            || folded.contains("french")
            || folded.contains("arabic")
        folded = folded
            .replacingOccurrences(of: "english", with: " en ")
            .replacingOccurrences(of: "french", with: " fr ")
            .replacingOccurrences(of: "arabic", with: " ar ")
            .replacingOccurrences(of: "bein", with: " ")

        let decoration = qualityTokens.union([
            "bein", "qa", "sa", "ae", "uk", "us",
            "digital", "mono", "new", "logo", "logos", "hdr", "com", "www", "d",
            "x", "copy", "200"
        ])
        var tokens: [String] = []
        for raw in folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let chunk = String(raw)
            if decoration.contains(chunk) { continue }
            for part in splitLettersAndNumbers(chunk) {
                if decoration.contains(part) { continue }
                if part.allSatisfy(\.isNumber) {
                    tokens.append(String(Int(part) ?? 0))
                } else {
                    tokens.append(part)
                }
            }
        }

        // `Mono-d-1` is a feed artefact, not channel 1 on top of channel 6.
        if tokens.filter({ $0.allSatisfy(\.isNumber) }).count > 1,
           let strayOne = tokens.firstIndex(of: "1") {
            tokens.remove(at: strayOne)
        }
        // A feed row spelled ENGLISH/FRENCH has already chosen its language;
        // a trailing AR/EN on it is just an audio variant.
        if namedLanguage { tokens.removeAll { $0 == "ar" || $0 == "en" } }
        // The panel says "SPORT NEWS"; the feed says just "NEWS".
        if tokens.contains("news") { tokens.removeAll { $0 == "sports" } }

        let unique = Array(Set(tokens)).sorted()
        let languages: Set<String> = ["ar", "en", "fr"]
        return (unique.joined(), unique.filter { !languages.contains($0) }.joined())
    }

    /// `SPORTS1` → `["sports", "1"]` so the number can be normalised and
    /// sorted independently of the word it was glued to.
    private static func splitLettersAndNumbers(_ value: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var currentIsNumber: Bool?
        for character in value {
            let isNumber = character.isNumber
            if let previous = currentIsNumber, previous != isNumber {
                parts.append(current)
                current = ""
            }
            current.append(character)
            currentIsNumber = isNumber
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
    }
}

/// A guide assembled from one or more XMLTV feeds. Feeds are consulted in the
/// order they were added, so the first feed that defines a channel owns its
/// schedule; later feeds fill in channels the earlier ones do not carry.
struct EPGGuide {
    let sourceURLs: [String]
    let fetchedAt: Date
    /// Counts only — lookups go straight to the owning feed below.
    let channels: [EPGChannel]
    let programs: [EPGProgram]
    /// Feeds keep their own prebuilt indexes. Rebuilding one merged `EPGFeed`
    /// re-normalised every channel alias and regrouped every programme on each
    /// guide load, which was the slowest part of switching to Live with two
    /// or more sources.
    private let feeds: [EPGFeed]

    init(feeds: [EPGFeed]) {
        self.feeds = feeds
        sourceURLs = feeds.map(\.sourceURL)
        fetchedAt = feeds.map(\.fetchedAt).min() ?? Date()
        if feeds.count == 1, let only = feeds.first {
            channels = only.channels
            programs = only.programs
            return
        }

        var mergedChannels: [EPGChannel] = []
        var ownerByChannelID: [String: Int] = [:]
        for (index, source) in feeds.enumerated() {
            for channel in source.channels where ownerByChannelID[channel.id] == nil {
                ownerByChannelID[channel.id] = index
                mergedChannels.append(channel)
            }
        }
        var mergedPrograms: [EPGProgram] = []
        for (index, source) in feeds.enumerated() {
            mergedPrograms.append(contentsOf: source.programs.filter {
                ownerByChannelID[$0.channelID] == index
            })
        }
        channels = mergedChannels
        programs = mergedPrograms
    }

    var feedCount: Int { sourceURLs.count }

    func channel(epgID: String?, title: String?) -> EPGChannel? {
        for feed in feeds {
            if let channel = feed.channel(epgID: epgID, title: title) { return channel }
        }
        return nil
    }

    func programs(epgID: String?, title: String?, now: Date = Date()) -> [EPGProgram] {
        for feed in feeds {
            // `channel` may match a later feed after an earlier one failed;
            // reuse the same resolver so both paths agree on the owner.
            if let channel = feed.channel(epgID: epgID, title: title),
               feed.hasChannel(channel.id) {
                return feed.programs(channelID: channel.id, from: now - 30 * 60,
                                      to: now + 6 * 60 * 60)
            }
        }
        return []
    }

    func programs(channelID: String, from start: Date, to end: Date) -> [EPGProgram] {
        for feed in feeds where feed.hasChannel(channelID) {
            return feed.programs(channelID: channelID, from: start, to: end)
        }
        return []
    }
}
