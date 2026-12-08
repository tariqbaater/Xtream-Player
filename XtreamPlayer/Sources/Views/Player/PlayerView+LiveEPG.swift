import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Live EPG

    /// Programmes for the channel in the player, in start order. `EPGGuide`
    /// already limits the window to the current programme plus the next hours.
    var liveSchedule: [EPGProgram] {
        guard isLiveItem, let guide = state.epgGuide else { return [] }
        return guide.programs(epgID: nil, title: item.title, now: epgNow)
            .sorted { $0.start < $1.start }
    }

    var liveNowProgram: EPGProgram? {
        liveSchedule.first { $0.isLive(at: epgNow) }
    }

    var liveNextProgram: EPGProgram? {
        liveSchedule.first { $0.start > epgNow && $0.id != liveNowProgram?.id }
    }

    /// What is on now and what follows, drawn straight over the video just
    /// above the transport bar. No panel or card: the strip stays transparent
    /// so the channel keeps the screen.
    @ViewBuilder
    var liveEPGStrip: some View {
        if let program = liveNowProgram {
            HStack(spacing: Theme.Space.smPlus) {
                Text("ON NOW")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                    .tracking(0.6)
                    .foregroundStyle(Theme.accentSoft)

                Text(program.title)
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)

                Text(EPGFormat.timeRange(program))
                    .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)

                ProgramProgressBar(program: program, now: epgNow)
                    .frame(width: 72)

                Text(EPGFormat.remaining(program, at: epgNow))
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)

                Spacer(minLength: Theme.Space.lg)

                if let next = liveNextProgram {
                    Text("NEXT")
                        .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(.white.opacity(0.4))

                    Text(next.title)
                        .font(.system(size: Theme.TextSize.captionPlus, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)

                    Text(EPGFormat.clock.string(from: next.start))
                        .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("On now: \(program.title), \(EPGFormat.timeRange(program))")
        }
    }
}
