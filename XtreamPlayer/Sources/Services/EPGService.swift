import Foundation
import zlib

enum EPGError: LocalizedError {
    case invalidURL
    case http(Int)
    case compression(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "That EPG source URL isn’t valid."
        case .http(let code): return "The EPG server returned HTTP \(code)."
        case .compression(let detail): return "Couldn’t decompress the EPG feed. \(detail)"
        case .parse(let detail): return "Couldn’t read the XMLTV feed. \(detail)"
        }
    }
}

/// Fetches and parses an XMLTV feed. Both plain and gzip URLs from Open-EPG
/// are accepted; gzip is detected from the magic bytes, not the extension, so
/// a URL that redirects to either form behaves the same.
enum EPGService {
    static func load(from url: URL) async throws -> EPGFeed {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("application/xml, text/xml, application/gzip", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw EPGError.http(http.statusCode)
        }

        // Inflating a 100+ MB gzip feed is pure CPU. Do it off the caller's
        // actor so the Live pane stays responsive while a refresh runs.
        let payload = try await Task.detached(priority: .utility) {
            try Self.decompressIfNeeded(data)
        }.value
        // The expanded XML can be hundreds of MB. Remove the scratch file after
        // parsing, including when the parse fails or the task is cancelled.
        defer {
            if case .file(let fileURL) = payload {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }

        let sourceURL = url.absoluteString
        // 14k programmes is enough work that the Live pane should stay live
        // while it is indexed.
        return try await Task.detached(priority: .utility) {
            switch payload {
            case .data(let xml):
                return try XMLTVParser.parse(xml, sourceURL: sourceURL)
            case .file(let fileURL):
                return try XMLTVParser.parse(contentsOf: fileURL, sourceURL: sourceURL)
            }
        }.value
    }

    // MARK: Gzip

    private enum EPGPayload: Sendable {
        case data(Data)
        case file(URL)
    }

    private static let gzipMagic: [UInt8] = [0x1f, 0x8b]
    /// Guard against a broken or malicious stream, not against real feeds:
    /// some providers expand to several hundred MB.
    private static let maxDecompressedBytes = 2 * 1024 * 1024 * 1024

    private static func decompressIfNeeded(_ data: Data) throws -> EPGPayload {
        guard data.count >= gzipMagic.count,
              Array(data.prefix(gzipMagic.count)) == gzipMagic else { return .data(data) }
        guard data.count <= Int(UInt32.max) else {
            throw EPGError.compression("The feed is too large.")
        }

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("xtream-epg-\(UUID().uuidString).xml")
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<Bytef>.allocate(capacity: chunk)
        defer { buffer.deallocate() }

        do {
            try Data().write(to: fileURL)
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }

            try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let base = raw.baseAddress else {
                    throw EPGError.compression("The feed was empty.")
                }

                var stream = z_stream()
                stream.zalloc = nil
                stream.zfree = nil
                stream.opaque = nil
                stream.next_in = UnsafeMutablePointer(mutating: base.assumingMemoryBound(to: Bytef.self))
                stream.avail_in = uInt(data.count)

                let initStatus = inflateInit2_(
                    &stream,
                    MAX_WBITS + 16, // gzip wrapper, not zlib's
                    ZLIB_VERSION,
                    Int32(MemoryLayout<z_stream>.size)
                )
                guard initStatus == Z_OK else {
                    throw EPGError.compression("zlib rejected the stream (\(initStatus)).")
                }
                defer { inflateEnd(&stream) }

                var written = 0
                // One syscall per 64 KB chunk made large feeds spend most of
                // their time in the kernel. Coalesce into 1 MB writes.
                let flushSize = 1024 * 1024
                var pending = Data()
                pending.reserveCapacity(flushSize)
                func flush() throws {
                    guard !pending.isEmpty else { return }
                    try handle.write(contentsOf: pending)
                    pending.removeAll(keepingCapacity: true)
                }
                while true {
                    stream.next_out = buffer
                    stream.avail_out = uInt(chunk)
                    let status = inflate(&stream, Z_NO_FLUSH)
                    let produced = chunk - Int(stream.avail_out)
                    if produced > 0 {
                        pending.append(buffer, count: produced)
                        written += produced
                        if pending.count >= flushSize { try flush() }
                    }
                    if written > maxDecompressedBytes {
                        throw EPGError.compression(
                            "The feed expanded past \(maxDecompressedBytes / 1024 / 1024) MB."
                        )
                    }
                    if status == Z_STREAM_END {
                        try flush()
                        return
                    }
                    if status != Z_OK {
                        let message = stream.msg.map { String(cString: $0) } ?? "unknown error"
                        throw EPGError.compression(message)
                    }
                    if stream.avail_in == 0 && produced == 0 {
                        throw EPGError.compression("The stream ended early.")
                    }
                }
            }
            return .file(fileURL)
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            throw error
        }
    }
}

// MARK: - XMLTV parsing

private final class XMLTVParser: NSObject, XMLParserDelegate {
    private struct ProgramDraft {
        let channelID: String
        let start: Date
        let end: Date
        var title = ""
        var subtitle: String?
        var summary: String?
        var category: String?
        var image: URL?
    }

    private let sourceURL: String
    private var channels: [EPGChannel] = []
    private var programs: [EPGProgram] = []
    private var error: Error?

    private var currentElement = ""
    private var text = ""
    private var channelID: String?
    private var channelName: String?
    private var channelImage: URL?
    private var program: ProgramDraft?

    private init(sourceURL: String) {
        self.sourceURL = sourceURL
        super.init()
    }

    /// XMLTV timestamps are a fixed `yyyyMMddHHmmss ±HHMM` shape. DateFormatter
    /// is general-purpose and costs orders of magnitude more per call; a large
    /// feed parses two of these for every programme, so read the digits directly.
    private static func parseDate(_ text: String) -> Date? {
        let b = Array(text.utf8)
        guard b.count >= 14 else { return nil }
        func number(_ at: Int, _ count: Int) -> Int? {
            guard at + count <= b.count else { return nil }
            var value = 0
            for index in at..<(at + count) {
                let digit = Int(b[index] - 48)
                guard digit >= 0, digit <= 9 else { return nil }
                value = value * 10 + digit
            }
            return value
        }
        guard let year = number(0, 4), let month = number(4, 2),
              let day = number(6, 2), let hour = number(8, 2),
              let minute = number(10, 2), let second = number(12, 2),
              (1...12).contains(month), (1...31).contains(day),
              hour <= 23, minute <= 59, second <= 59 else { return nil }

        // Days from 1970-01-01 (Howard Hinnant's civil-date algorithm).
        let adjustedYear = year - (month <= 2 ? 1 : 0)
        let era = (adjustedYear >= 0 ? adjustedYear : adjustedYear - 399) / 400
        let yearOfEra = adjustedYear - era * 400
        let monthPrime = month + (month > 2 ? -3 : 9)
        let dayOfYear = (153 * monthPrime + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        var epoch = days * 86_400 + hour * 3_600 + minute * 60 + second

        if b.count >= 20, b[14] == 0x20 {
            let sign = b[15] == 0x2d ? -1 : 1 // '-'
            guard let offsetHour = number(16, 2), let offsetMinute = number(18, 2),
                  offsetHour <= 23, offsetMinute <= 59 else { return nil }
            epoch -= sign * (offsetHour * 3_600 + offsetMinute * 60)
        }
        return Date(timeIntervalSince1970: Double(epoch))
    }

    static func parse(_ data: Data, sourceURL: String) throws -> EPGFeed {
        try parse(XMLParser(data: data), sourceURL: sourceURL)
    }

    /// Parses an expanded feed from disk so a multi-hundred-MB guide never has
    /// to be held in memory as one Data value.
    static func parse(contentsOf url: URL, sourceURL: String) throws -> EPGFeed {
        guard let parser = XMLParser(contentsOf: url) else {
            throw EPGError.parse("Couldn't open the EPG file.")
        }
        return try parse(parser, sourceURL: sourceURL)
    }

    private static func parse(_ parser: XMLParser, sourceURL: String) throws -> EPGFeed {
        let delegate = XMLTVParser(sourceURL: sourceURL)
        parser.delegate = delegate
        guard parser.parse(), delegate.error == nil else {
            throw delegate.error ?? EPGError.parse("XMLParser stopped without a reason.")
        }
        return EPGFeed(sourceURL: sourceURL, fetchedAt: Date(),
                       channels: delegate.channels, programs: delegate.programs)
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        text = ""

        switch elementName {
        case "channel":
            channelID = attributeDict["id"]
            channelName = nil
            channelImage = nil
        case "programme":
            guard let channel = attributeDict["channel"],
                  let start = attributeDict["start"].flatMap(Self.parseDate),
                  let end = attributeDict["stop"].flatMap(Self.parseDate),
                  end > start else { break }
            program = ProgramDraft(channelID: channel, start: start, end: end)
        case "icon":
            guard let src = attributeDict["src"], let url = URL(string: src) else { break }
            if program != nil {
                program?.image = url
            } else if channelID != nil {
                channelImage = url
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        switch currentElement {
        case "display-name", "title", "sub-title", "desc", "category":
            text += string
        default:
            break
        }
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        // Trimming and newline replacement happened for every closing tag in
        // a multi-million-element feed, including tags whose text is ignored.
        let value: String
        switch elementName {
        case "display-name", "title", "sub-title", "desc", "category":
            value = clean(text)
        default:
            value = ""
        }
        switch elementName {
        case "display-name":
            if channelName == nil { channelName = value }
        case "title":
            if program?.title.isEmpty == true { program?.title = value }
        case "sub-title":
            if program?.subtitle == nil, !value.isEmpty { program?.subtitle = value }
        case "desc":
            if program?.summary == nil, !value.isEmpty { program?.summary = value }
        case "category":
            if program?.category == nil, !value.isEmpty { program?.category = value }
        case "channel":
            if let id = channelID, !id.isEmpty {
                channels.append(EPGChannel(id: id,
                                            name: channelName ?? id,
                                            image: channelImage))
            }
            channelID = nil
            channelName = nil
            channelImage = nil
        case "programme":
            if let draft = program, !draft.channelID.isEmpty, !draft.title.isEmpty {
                let id = "\(draft.channelID)|\(draft.start.timeIntervalSince1970)|\(draft.title)"
                programs.append(EPGProgram(id: id,
                                            channelID: draft.channelID,
                                            title: draft.title,
                                            subtitle: draft.subtitle,
                                            summary: draft.summary,
                                            category: draft.category,
                                            image: draft.image,
                                            start: draft.start,
                                            end: draft.end))
            }
            program = nil
        default:
            break
        }
        currentElement = ""
        text = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        error = EPGError.parse(parseError.localizedDescription)
    }

    private func clean(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // Most XMLTV text has no embedded newline; skip the full replacement
        // pass (and its allocations) in that common case.
        guard trimmed.contains("\n") else { return trimmed }
        return trimmed.replacingOccurrences(of: "\n", with: " ")
    }
}
