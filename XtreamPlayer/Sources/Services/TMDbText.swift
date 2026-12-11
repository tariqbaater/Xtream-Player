import Foundation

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

