import Foundation
import SwiftUI
import WebKit
import Network

/// YouTube trailers as the panel reports them.
///
/// `youtube_trailer` is either a bare 11-character video id or a mangled watch
/// URL — roughly a third of series carry `<id>\\\\u0026pp=…`, the tail of a
/// YouTube search result. Both reduce to the id, and only the id is kept: the
/// panel's own links are not trusted and the embed player needs nothing else.
enum Trailer {
    /// Extracts a video id from whatever the panel put in `youtube_trailer`.
    static func videoID(from raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }

        // A watch URL: keep what follows `v=` up to the next parameter.
        if let range = value.range(of: "v=") {
            value = String(value[range.upperBound...])
            if let stop = value.firstIndex(where: { $0 == "&" || $0 == "?" || $0 == "\\" || $0 == "#" }) {
                value = String(value[..<stop])
            }
        }

        // Escaped separators arrive as literal backslashes after JSON decoding.
        if let stop = value.firstIndex(of: "\\") {
            value = String(value[..<stop])
        }

        let id = value.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard id.count == 11 else { return nil }
        return String(id)
    }

    static func embedURL(_ id: String) -> URL? {
        URL(string: "https://www.youtube.com/embed/\(id)?autoplay=1&rel=0&playsinline=1")
    }

    static func watchURL(_ id: String) -> URL? {
        URL(string: "https://www.youtube.com/watch?v=\(id)")
    }
}

/// Serves the embed page from `http://127.0.0.1:<port>/`.
///
/// YouTube refuses a player that has no `Referer` — a WebView document loaded
/// from a string, `file://` or a bare embed URL has none, which surfaces as
/// "Error 152/153". An ordinary `http://` page has one, so the app hosts a
/// one-page site on the loopback interface and points the WebView at it. That
/// is enough for YouTube to see `http://127.0.0.1/...` as the referer, and no
/// traffic leaves the machine to serve it.
final class TrailerServer {
    static let shared = TrailerServer()

    private var listener: NWListener?
    private var pending: [(UInt16) -> Void] = []

    /// Calls back on the main thread with a page for the video, once the
    /// listener has a port. `nil` means the page could not be served.
    func url(for videoID: String, completion: @escaping (URL?) -> Void) {
        let safe = videoID.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard safe, !videoID.isEmpty else { completion(nil); return }

        if let port = listener?.port?.rawValue {
            completion(Self.pageURL(port: port, videoID: videoID))
            return
        }

        pending.append { port in
            completion(port == 0 ? nil : Self.pageURL(port: port, videoID: videoID))
        }
        startIfNeeded()
    }

    private static func pageURL(port: UInt16, videoID: String) -> URL? {
        URL(string: "http://127.0.0.1:\(port)/embed/\(videoID)")
    }

    private func startIfNeeded() {
        guard listener == nil else { return }

        let parameters = NWParameters.tcp
        // Bind the loopback address itself; a wildcard listener would accept
        // connections from the network, which this has no reason to do.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        guard let listener = try? NWListener(using: parameters, on: .any) else {
            failPending()
            return
        }

        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard let port = listener?.port?.rawValue else { return }
                let waiting = self.pending
                self.pending = []
                waiting.forEach { $0(port) }
            case .failed, .cancelled:
                self.failPending()
                self.listener = nil
            default:
                break
            }
        }

        listener.newConnectionHandler = { connection in
            connection.start(queue: .global(qos: .userInitiated))
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                let id = path.split(separator: "/").last.map(String.init) ?? ""
                let body = Data(Self.page(videoID: id).utf8)

                let header = "HTTP/1.1 200 OK\r\n"
                    + "Content-Type: text/html; charset=utf-8\r\n"
                    + "Content-Length: \(body.count)\r\n"
                    + "Cache-Control: no-store\r\n"
                    + "Connection: close\r\n\r\n"
                var response = Data(header.utf8)
                response.append(body)
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }

        self.listener = listener
        listener.start(queue: .main)
    }

    private func failPending() {
        let waiting = pending
        pending = []
        waiting.forEach { $0(0) }
    }

    private static func page(videoID: String) -> String {
        let safe = videoID.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard safe, !videoID.isEmpty else { return "<!doctype html><title>Not found</title>" }

        let source = "https://www.youtube.com/embed/\(videoID)?autoplay=1&rel=0&playsinline=1"
        return """
        <!doctype html>
        <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}
        iframe{display:block;border:0;width:100%;height:100%}</style></head>
        <body><iframe src="\(source)" allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
        allowfullscreen webkitallowfullscreen mozallowfullscreen></iframe></body></html>
        """
    }
}

/// A trailer in its own panel, so it never interferes with the stream behind it.
struct TrailerSheet: View {
    let videoID: String
    var title: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.lg) {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text("Trailer")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(Theme.textTertiary)
                    Text(title?.nonEmpty ?? "YouTube")
                        .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                }

                Spacer()

                if let watch = Trailer.watchURL(videoID) {
                    Link(destination: watch) {
                        HStack(spacing: Theme.Space.xsPlus) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                            Text("Open in YouTube")
                                .font(.system(size: Theme.TextSize.body, weight: .medium))
                        }
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, Theme.Space.lg)
                        .padding(.vertical, Theme.Space.xsPlus)
                        .background(Theme.surfaceRaised, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(Theme.surfaceRaised, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close trailer")
            }
            .padding(.horizontal, Theme.Space.xxlPlus)
            .padding(.vertical, Theme.Space.lgPlus)

            Divider().overlay(Theme.stroke)

            TrailerWebView(videoID: videoID)
        }
        .frame(width: Theme.Dialog.width, height: Theme.Dialog.height)
        .themeGlass(.panel, shape: Rectangle())
        .preferredColorScheme(.dark)
    }
}

/// The YouTube embed, pointed at the loopback page above.
private struct TrailerWebView: NSViewRepresentable {
    let videoID: String

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true
        // Without this WebKit rejects the YouTube player's fullscreen request,
        // leaving the control greyed out in an embedded WKWebView.
        if #available(macOS 12.3, *) {
            configuration.preferences.isElementFullscreenEnabled = true
        }

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.underPageBackgroundColor = .black

        TrailerServer.shared.url(for: videoID) { url in
            if let url {
                view.load(URLRequest(url: url))
            } else if let fallback = Trailer.embedURL(videoID) {
                // The loopback page failed; the embed at least explains itself.
                view.load(URLRequest(url: fallback))
            }
        }
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}
