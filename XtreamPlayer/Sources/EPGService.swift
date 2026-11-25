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
    static func load(from url: URL) async throws -> EPGGuide {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("application/xml, text/xml, application/gzip", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw EPGError.http(http.statusCode)
        }

        let xml = try decompressIfNeeded(data)
        let sourceURL = url.absoluteString
        // 14k programmes is enough work that the Live pane should stay live
        // while it is indexed.
        return try await Task.detached(priority: .utility) {
            try XMLTVParser.parse(xml, sourceURL: sourceURL)
        }.value
    }

    // MARK: Gzip

    private static let gzipMagic: [UInt8] = [0x1f, 0x8b]
    private static let maxDecompressedBytes = 32 * 1024 * 1024

    private static func decompressIfNeeded(_ data: Data) throws -> Data {
        guard data.count >= gzipMagic.count,
              Array(data.prefix(gzipMagic.count)) == gzipMagic else { return data }
        guard data.count <= Int(UInt32.max) else {
            throw EPGError.compression("The feed is too large.")
        }

        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<Bytef>.allocate(capacity: chunk)
        defer { buffer.deallocate() }

        return try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data in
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

            var output = Data()
            while true {
                stream.next_out = buffer
                stream.avail_out = uInt(chunk)
                let status = inflate(&stream, Z_NO_FLUSH)
                let produced = chunk - Int(stream.avail_out)
                if produced > 0 { output.append(buffer, count: produced) }
                if output.count > maxDecompressedBytes {
                    throw EPGError.compression("The feed expanded past 32 MB.")
                }
                if status == Z_STREAM_END { return output }
                if status != Z_OK {
                    let message = stream.msg.map { String(cString: $0) } ?? "unknown error"
                    throw EPGError.compression(message)
                }
                if stream.avail_in == 0 && produced == 0 {
                    throw EPGError.compression("The stream ended early.")
                }
            }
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
    private let dateFormatter: DateFormatter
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
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMddHHmmss Z"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter = formatter
        super.init()
    }

    static func parse(_ data: Data, sourceURL: String) throws -> EPGGuide {
        let delegate = XMLTVParser(sourceURL: sourceURL)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), delegate.error == nil else {
            throw delegate.error ?? EPGError.parse("XMLParser stopped without a reason.")
        }
        return EPGGuide(sourceURL: sourceURL, fetchedAt: Date(),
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
                  let start = dateFormatter.date(from: attributeDict["start"] ?? ""),
                  let end = dateFormatter.date(from: attributeDict["stop"] ?? ""),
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
        let value = clean(text)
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
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
    }
}
