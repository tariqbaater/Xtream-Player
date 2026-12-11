import Foundation

/// Which engine is driving playback.
///
/// The full player requests `.vlc`: libVLC decodes every container and codec
/// the panels serve, including the HEVC-in-TS 4K live tier that AVFoundation
/// renders as audio only. AVFoundation is still available for callers that
/// need it (AirPlay casting uses its own session in `AirPlayCastView`), and
/// `PlayerEnginePicker` picks an engine for that session's URLs.
enum PlaybackEngine {
    case av
    case vlc
}

enum PlayerEnginePicker {
    /// Containers AVFoundation cannot open, but libVLC can.
    private static let vlcExtensions: Set<String> = [
        "mkv", "mk3d", "ts", "m2ts", "mts", "avi", "wmv", "asf", "flv",
        "mpg", "mpeg", "m2v", "vob", "divx", "ogm", "rm", "rmvb", "webm"
    ]

    static func engine(for url: URL) -> PlaybackEngine {
        let ext = url.pathExtension.lowercased()
        if vlcExtensions.contains(ext) { return .vlc }
        // HLS and progressive MP4/MOV are native.
        return .av
    }

    /// The full player must always use libVLC: it decodes the HEVC-in-TS 4K
    /// live tier that AVFoundation renders as audio only. AirPlay is handled by
    /// a separate AVFoundation session so this choice is never overridden.
    static func mainPlayerEngine(for url: URL) -> PlaybackEngine { .vlc }
}

