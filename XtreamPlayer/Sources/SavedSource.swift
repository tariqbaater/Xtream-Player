import Foundation

/// A saved connection. The live `Session` is rebuilt from one of these when the
/// user switches sources, so the whole list fits in a single small JSON file.
struct SavedSource: Codable, Identifiable, Hashable {
    /// Stable account key, kept identical to the pre-multi-source value so
    /// cached catalogs, hidden folders and genre files keep working.
    let id: String
    /// User-defined label shown in the source picker and sidebar.
    var name: String
    let kind: SourceKind

    // Xtream
    var server: String?
    var username: String?
    var password: String?

    // M3U
    var m3uURL: String?
    /// Only used for pasted playlists. Large pasted text is normally cached as
    /// a parsed playlist instead; this is a fallback when that cache is lost.
    var m3uText: String?

    /// Last known display details, refreshed on each successful connection.
    var host: String?
    var expiry: String?
    /// Only remembered sources are written to disk. The rest stay available
    /// until Sign Out so switching still works within the current session.
    var remember: Bool

    var icon: String {
        kind == .m3u ? "rectangle.stack.badge.play" : "server.rack"
    }

    var subtitle: String {
        switch kind {
        case .xtream:
            return [username, host].compactMap { $0 }.joined(separator: " · ")
        case .m3u:
            return host ?? "M3U playlist"
        }
    }
}
