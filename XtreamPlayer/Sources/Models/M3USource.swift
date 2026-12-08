import Foundation

/// Kind of source supplying the app's catalog.
enum SourceKind: String, Codable, CaseIterable, Identifiable {
    case xtream
    case m3u

    var id: String { rawValue }

    var title: String {
        switch self {
        case .xtream: return "Xtream"
        case .m3u: return "M3U"
        }
    }

    var supportsVOD: Bool { self == .xtream }
}

enum M3UError: LocalizedError {
    case empty
    case noChannels
    case badURL

    var errorDescription: String? {
        switch self {
        case .empty: return "Paste an M3U playlist or enter a playlist URL."
        case .noChannels: return "No playable channels were found in that M3U playlist."
        case .badURL: return "That M3U address doesn't look like a valid URL."
        }
    }
}

/// One channel from an IPTV M3U playlist. The stream URL is final — unlike an
/// Xtream stream there is nothing to rebuild at playback time.
struct M3UChannel: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let group: String
    let logoURL: URL?
    let streamURL: URL
}

/// Parsed playlist plus a stable identity used to scope caches.
struct M3UPlaylist: Codable {
    let sourceID: String
    let name: String
    let host: String
    let channels: [M3UChannel]

    var groups: [String] {
        let unique = Set(channels.map(\.group))
        return unique.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Minimal, dependency-free parser for `extinf` channel lists.
enum M3USource {
    static func load(url string: String) async throws -> M3UPlaylist {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw M3UError.empty }
        guard let url = URL(string: trimmed), url.scheme?.lowercased().hasPrefix("http") == true else {
            throw M3UError.badURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("text/plain,application/vnd.apple.mpegurl,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.http(http.statusCode)
        }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(decoding: data, as: UTF8.self)
        let label = url.host ?? "M3U Playlist"
        // A URL playlist can be tens of thousands of lines; tokenising it on
        // the caller's actor would freeze the sign-in sheet.
        return try await parseAsync(text, baseURL: url, name: label, host: label)
    }

    /// Parsing a large pasted playlist (10k+ channels) is CPU-bound tokenizing
    /// that would freeze the sign-in UI if run on the main actor.
    static func parseAsync(
        _ text: String,
        baseURL: URL? = nil,
        name: String? = nil,
        host: String? = nil
    ) async throws -> M3UPlaylist {
        try await Task.detached(priority: .userInitiated) {
            try parse(text, baseURL: baseURL, name: name, host: host)
        }.value
    }

    static func parse(
        _ text: String,
        baseURL: URL? = nil,
        name: String? = nil,
        host: String? = nil
    ) throws -> M3UPlaylist {
        // One EXTINF + URL pair is roughly 100 bytes; preallocating avoids
        // repeated array growth when a playlist has tens of thousands of rows.
        var channels: [M3UChannel] = []
        channels.reserveCapacity(text.utf8.count / 100)
        var seenURLs = Set<String>()
        var seenIDs = Set<String>()
        var pendingName: String?
        var pendingAttributes: [String: String] = [:]
        var pendingGroup: String?

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTINF:") {
                let info = String(line.dropFirst("#EXTINF:".count))
                let parts = splitInfo(info)
                pendingAttributes = attributes(in: parts.attributes)
                // The name after the comma is what providers show in their
                // own guides; tvg-name is often a technical id and is only a
                // fallback when the display name is missing.
                pendingName = [parts.name, pendingAttributes["tvg-name"]?
                    .trimmingCharacters(in: .whitespacesAndNewlines)]
                    .compactMap { $0 }
                    .first { !$0.isEmpty }
                continue
            }
            if line.hasPrefix("#EXTGRP:") {
                pendingGroup = String(line.dropFirst("#EXTGRP:".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            if line.hasPrefix("#") { continue }

            // VLC handles far more than HTTP (rtmp, udp, rtsp, file, ...), so
            // keep any absolute URL instead of silently dropping channels.
            guard let streamURL = resolvedURL(line, baseURL: baseURL),
                  streamURL.scheme != nil else { continue }
            let key = streamURL.absoluteString
            guard seenURLs.insert(key).inserted else { continue }

            let title = pendingName ?? streamURL.deletingPathExtension().lastPathComponent
            let group = pendingAttributes["group-title"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty
                ?? pendingGroup?.nilIfEmpty
                ?? "Uncategorized"
            let logo = pendingAttributes["tvg-logo"].flatMap {
                resolvedURL($0.trimmingCharacters(in: .whitespacesAndNewlines), baseURL: baseURL)
            }
            // Some providers reuse a tvg-id for regional / alternative feeds.
            // Disambiguate instead of dropping those real channels.
            let baseID = pendingAttributes["tvg-id"]?.nilIfEmpty
                ?? fingerprint("\(key)|\(title)")
            var identity = baseID
            var suffix = 2
            while seenIDs.contains(identity) {
                identity = "\(baseID)-\(suffix)"
                suffix += 1
            }
            seenIDs.insert(identity)

            channels.append(
                M3UChannel(
                    id: identity,
                    title: title,
                    group: group,
                    logoURL: logo,
                    streamURL: streamURL
                )
            )
            pendingName = nil
            pendingAttributes = [:]
            pendingGroup = nil
        }

        guard !channels.isEmpty else { throw M3UError.noChannels }
        let sourceText = baseURL?.absoluteString ?? text
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "M3U Playlist"
        return M3UPlaylist(
            sourceID: fingerprint(sourceText),
            name: label,
            host: host?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? label,
            channels: channels
        )
    }

    /// Stable account/cache id for either a URL or pasted playlist text.
    static func fingerprint(_ value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(format: "%016llx", hash)
    }

    // MARK: Parsing helpers

    private static func resolvedURL(_ value: String, baseURL: URL?) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let absolute = URL(string: trimmed), absolute.scheme != nil { return absolute }
        guard let baseURL else { return nil }
        return URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
    }

    private static func splitInfo(_ text: String) -> (attributes: String, name: String) {
        var quote: Character?
        for index in text.indices {
            let character = text[index]
            if let quoteCharacter = quote {
                if character == quoteCharacter { quote = nil }
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
            } else if character == "," {
                return (
                    String(text[..<index]),
                    String(text[text.index(after: index)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
        }
        return (text, "")
    }

    private static func attributes(in text: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var readingValue = false
        var quote: Character?

        func flush() {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                result[trimmedKey.lowercased()] = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            key = ""
            value = ""
            readingValue = false
        }

        for character in text {
            if let quoteCharacter = quote {
                if character == quoteCharacter { quote = nil } else { value.append(character) }
                continue
            }
            switch character {
            case "\"", "'":
                quote = character
            case "=":
                readingValue = true
            case " ", "\t":
                if readingValue || !key.isEmpty { flush() }
            default:
                if readingValue { value.append(character) } else { key.append(character) }
            }
        }
        flush()
        return result
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
