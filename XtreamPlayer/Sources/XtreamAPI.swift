import Foundation

enum APIError: LocalizedError {
    case badURL
    case http(Int)
    case auth(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "The server URL is not valid."
        case .http(let code): return "The server returned HTTP \(code)."
        case .auth(let message): return message.isEmpty ? "Login failed. Check your credentials." : message
        case .decoding(let detail): return "Unexpected response from the server. \(detail)"
        }
    }
}

struct XtreamAPI {
    let baseURL: URL
    let username: String
    let password: String

    init?(server: String, username: String, password: String) {
        var raw = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "http://" + raw
        }
        if !raw.hasSuffix("/") { raw += "/" }
        guard let url = URL(string: raw), url.host != nil else { return nil }
        self.baseURL = url
        self.username = username
        self.password = password
    }

    private func endpoint(action: String?, extra: [URLQueryItem]) -> URL? {
        var comps = URLComponents(url: baseURL.appendingPathComponent("player_api.php"),
                                  resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password)
        ]
        if let action { items.append(URLQueryItem(name: "action", value: action)) }
        items.append(contentsOf: extra)
        comps?.queryItems = items
        return comps?.url
    }

    /// Listing responses are 4–11 MB. In Swift 5 mode a nonisolated async
    /// method called from the main actor still inherits main-actor execution,
    /// so decoding here would block every view for hundreds of milliseconds.
    /// Decode on a detached task explicitly; only the network wait stays here.
    func get<T: Decodable>(action: String? = nil, extra: [URLQueryItem] = []) async throws -> T {
        guard let url = endpoint(action: action, extra: extra) else { throw APIError.badURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.http(http.statusCode)
        }
        return try await Self.decode(T.self, from: data)
    }

    private static func decode<T: Decodable>(
        _ type: T.Type, from data: Data
    ) async throws -> T {
        try await Task.detached(priority: .utility) {
            do { return try JSONDecoder().decode(type, from: data) }
            catch { throw APIError.decoding(error.localizedDescription) }
        }.value
    }

    func account() async throws -> Account {
        let account: Account = try await get()
        guard account.user.auth == 1 else {
            throw APIError.auth(account.user.status)
        }
        return account
    }

    // MARK: Catalog

    func liveCategories() async throws -> [Category] { try await get(action: "get_live_categories") }
    func liveStreams() async throws -> [LiveStream] { try await get(action: "get_live_streams") }

    func vodCategories() async throws -> [Category] { try await get(action: "get_vod_categories") }
    func vodStreams() async throws -> [VODStream] { try await get(action: "get_vod_streams") }

    func seriesCategories() async throws -> [Category] { try await get(action: "get_series_categories") }
    func seriesList() async throws -> [SeriesItem] { try await get(action: "get_series") }

    func seriesInfo(id: String) async throws -> SeriesDetail {
        try await get(action: "get_series_info", extra: [URLQueryItem(name: "series_id", value: id)])
    }

    func movieInfo(id: String) async throws -> MovieDetail {
        try await get(action: "get_vod_info", extra: [URLQueryItem(name: "vod_id", value: id)])
    }

    // MARK: Streams

    enum StreamKind { case live, movie, series }

    func streamURL(_ kind: StreamKind, id: String, ext: String = "mp4") -> URL? {
        let u = enc(username)
        let p = enc(password)
        let s = enc(id)
        let path: String
        switch kind {
        case .live:
            path = "live/\(u)/\(p)/\(s).m3u8"
        case .movie:
            path = "movie/\(u)/\(p)/\(s).\(enc(ext))"
        case .series:
            path = "series/\(u)/\(p)/\(s).\(enc(ext))"
        }
        return URL(string: path, relativeTo: baseURL)
    }

    private func enc(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
