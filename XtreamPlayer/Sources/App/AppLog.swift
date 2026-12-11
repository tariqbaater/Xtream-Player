import OSLog

/// Structured logging categories. Log hosts, counts and durations — never
/// credentials, passwords, tokens or full URLs (they carry usernames).
enum AppLog {
    static let catalog = Logger(subsystem: "com.tariq.XtreamPlayer", category: "catalog")
    static let epg = Logger(subsystem: "com.tariq.XtreamPlayer", category: "epg")
    static let playback = Logger(subsystem: "com.tariq.XtreamPlayer", category: "playback")
    static let tmdb = Logger(subsystem: "com.tariq.XtreamPlayer", category: "tmdb")
    static let subtitles = Logger(subsystem: "com.tariq.XtreamPlayer", category: "subtitles")
}
