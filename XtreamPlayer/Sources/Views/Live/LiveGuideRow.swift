import SwiftUI

enum GuideMetrics {
    static let channelWidth: CGFloat = 230
    static let rowHeight: CGFloat = 54
    static let headerHeight: CGFloat = 38
    /// Six half-hour ticks in the three-hour window.
    static let tickCount = 6
}

enum GuideFormat {
    static let blockTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    static let header: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d, h:mm a"
        return formatter
    }()
}

/// One piece of a guide row: a programme, or the "No information" gap between
/// two programmes. Segments always cover the whole window so every row reads
/// as a continuous timeline.
struct GuideSegment: Identifiable {
    let id: String
    let start: Date
    let end: Date
    let program: EPGProgram?
}

// MARK: - Guide row

struct LiveGuideRow: View {
    let channel: CatalogItem
    /// Resolved once by `AppState` and reused across redraws: matching a
    /// provider channel into the guide normalises several name variants.
    let epgChannel: EPGChannel?
    let index: Int
    let guide: EPGGuide?
    let window: DateInterval
    let now: Date
    let selected: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void

    @State private var hover = false

    private var segments: [GuideSegment] {
        guard let guide, let epgChannel else {
            return [GuideSegment(id: "\(channel.id)-none",
                                 start: window.start, end: window.end, program: nil)]
        }

        let programmes = guide.programs(channelID: epgChannel.id,
                                        from: window.start, to: window.end)
        var result: [GuideSegment] = []
        var cursor = window.start

        for program in programmes {
            let start = max(program.start, window.start)
            let end = min(program.end, window.end)
            guard end > start else { continue }
            if start > cursor {
                result.append(gap(from: cursor, to: start))
            }
            result.append(GuideSegment(id: program.id, start: start, end: end, program: program))
            cursor = max(cursor, end)
        }

        if cursor < window.end {
            result.append(gap(from: cursor, to: window.end))
        }
        return result
    }

    private func liveTitle(in segments: [GuideSegment]) -> String? {
        segments.compactMap(\.program).first { $0.isLive(at: now) }?.title
    }

    var body: some View {
        // Building the timeline searched and sorted programme arrays; the old
        // body did it three times per row (segments, live title, accessibility).
        let rowSegments = segments
        let liveTitle = liveTitle(in: rowSegments)
        HStack(spacing: 0) {
            channelCell
                .frame(width: GuideMetrics.channelWidth, height: GuideMetrics.rowHeight)
                .background(rowBackground)

            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    ForEach(rowSegments) { segment in
                        let x = geo.size.width * fraction(segment.start)
                        let width = max(1, geo.size.width * fraction(segment.end) - x)
                        programCell(segment, width: width)
                            .offset(x: x, y: 3)
                    }

                    Rectangle()
                        .fill(Theme.live.opacity(0.55))
                        .frame(width: 1, height: GuideMetrics.rowHeight)
                        .offset(x: max(0, nowFraction * geo.size.width))
                        .allowsHitTesting(false)
                }
            }
            .frame(height: GuideMetrics.rowHeight)
            .background(rowBackground)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { hover = hovering }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(liveTitle: liveTitle))
    }

    private var channelCell: some View {
        HStack(spacing: Theme.Space.sm) {
            Text("\(index + 1)")
                .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 20, alignment: .trailing)

            Text("TV")
                .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                .foregroundStyle(selected ? .white : Theme.textSecondary)
                .padding(.horizontal, Theme.Space.xsPlus)
                .padding(.vertical, Theme.Space.tiny)
                .background(selected ? Theme.accent : Theme.surfaceRaised,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous))

            Text(channel.title)
                .font(.system(size: Theme.TextSize.row, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(1)

            Spacer(minLength: 2)

            if hover || selected {
                Button(action: onPlay) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: Theme.TextSize.subhead))
                        .foregroundStyle(Theme.textHover)
                        .frame(width: 20, height: 20)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Watch \(channel.title)")
                .accessibilityLabel("Watch \(channel.title)")
                .focusEffectDisabled(true)
            }
        }
        .padding(.horizontal, Theme.Space.lg)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: Theme.Radius.xxs)
                .fill(Theme.accent)
                .frame(width: 2.5, height: 18)
                .padding(.leading, Theme.Space.hairline)
                .opacity(selected ? 1 : 0)
        }
        .contentShape(Rectangle())
    }

    private var rowBackground: Color {
        if selected { return Theme.accent.opacity(0.10) }
        if hover { return Theme.fillQuiet }
        return index.isMultiple(of: 2) ? Theme.fillSubtle : .clear
    }

    private func programCell(_ segment: GuideSegment, width: CGFloat) -> some View {
        let live = segment.program?.isLive(at: now) ?? false
        let showDetail = width >= 150

        return VStack(alignment: .leading, spacing: Theme.Space.hairline) {
            if let program = segment.program {
                HStack(spacing: Theme.Space.xsPlus) {
                    Text(GuideFormat.blockTime.string(from: program.start))
                        .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                        .foregroundStyle(live ? .white.opacity(0.8) : Theme.textTertiary)
                    Text(program.title)
                        .font(.system(size: Theme.TextSize.row, weight: live ? .semibold : .regular))
                        .foregroundStyle(live ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                }

                if showDetail, let detail = program.subtitle ?? program.category, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            } else {
                Text("No information")
                    .font(.system(size: Theme.TextSize.row))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if live, width >= 60 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.overlayStrong)
                        Capsule().fill(Theme.accentGradient)
                            .frame(width: max(2, geo.size.width * progress(segment)))
                    }
                }
                .frame(height: 2)
            }
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.xsPlus)
        .frame(width: max(2, width - 2), height: GuideMetrics.rowHeight - 6, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(live ? Theme.live.opacity(0.14) : Theme.fillQuiet)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .stroke(live ? Theme.live.opacity(0.42) : Theme.stroke)
        )
        .clipped()
        .help(segment.program?.title ?? "No information")
    }

    private func fraction(_ date: Date) -> Double {
        guard window.duration > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(window.start) / window.duration))
    }

    private var nowFraction: Double {
        fraction(now)
    }

    private func progress(_ segment: GuideSegment) -> Double {
        guard let program = segment.program, program.duration > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(program.start) / program.duration))
    }

    private func gap(from start: Date, to end: Date) -> GuideSegment {
        GuideSegment(id: "\(channel.id)-gap-\(start.timeIntervalSince1970)",
                     start: start, end: end, program: nil)
    }

    private func accessibilityLabel(liveTitle: String?) -> String {
        var parts = ["Channel \(index + 1)", channel.title]
        if let liveTitle {
            parts.append("now \(liveTitle)")
        } else {
            parts.append("no information")
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Preview surface

/// Owns a player for the previewed channel. Channel changes reuse the engine;
/// only a change of container (AV ↔ VLC) rebuilds the view via `.id`.
