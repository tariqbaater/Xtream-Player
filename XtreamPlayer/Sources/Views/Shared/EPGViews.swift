import SwiftUI

/// Small presentation helpers shared by the live guide, the preview and the
/// full player's EPG strip. The guide and the player both read the same
/// `EPGProgram` values, so the labels must match exactly.
enum EPGFormat {
    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    static func timeRange(_ program: EPGProgram) -> String {
        clock.string(from: program.start) + " – " + clock.string(from: program.end)
    }

    static func remaining(_ program: EPGProgram, at now: Date) -> String {
        let minutes = max(0, Int(program.end.timeIntervalSince(now) / 60))
        return minutes < 1 ? "ending now" : "\(minutes) min left"
    }
}

/// Progress through the programme currently on air. Used by the preview's
/// "on now" panel and the transparent strip above the player's transport bar.
struct ProgramProgressBar: View {
    let program: EPGProgram
    let now: Date

    private var progress: Double {
        guard program.duration > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(program.start) / program.duration))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.overlayStrong)
                Capsule().fill(Theme.accentGradient)
                    .frame(width: max(2, geo.size.width * progress))
            }
        }
        .frame(height: 3)
        .accessibilityLabel("Programme progress")
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}
