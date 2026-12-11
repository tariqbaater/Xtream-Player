import SwiftUI

/// One configured XMLTV feed: priority, refresh/remove, and its time
/// anchor. Extracted from SourcesView so the sheet stays manageable.
struct EPGFeedRowView: View {
    let index: Int
    let url: String

    @EnvironmentObject private var state: AppState

var body: some View {
    let primary = index == 0
    let host = URL(string: url)?.host ?? url
    return VStack(alignment: .leading, spacing: Theme.Space.sm) {
        HStack(spacing: Theme.Space.lg) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                .foregroundStyle(primary ? Theme.accentSoft : Theme.textSecondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                HStack(spacing: Theme.Space.xsPlus) {
                    Text(host)
                        .font(.system(size: Theme.TextSize.control, weight: primary ? .semibold : .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if primary {
                        Text("PRIMARY")
                            .font(.system(size: Theme.TextSize.micro, weight: .bold))
                            .foregroundStyle(Theme.accentSoft)
                    }
                }
                Text(url)
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if !primary {
                Button {
                    state.makeEPGSourcePrimary(url)
                    Task { await state.loadEPGIfNeeded() }
                } label: {
                    Text("Primary")
                        .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Check this feed first")
            }

            Button {
                Task { await state.reloadEPG() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .help("Refresh \(host)")
            .accessibilityLabel("Refresh \(host)")

            Button {
                state.removeEPGSource(url)
                Task { await state.reloadEPG() }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.accent.opacity(0.85))
            }
            .buttonStyle(.plain)
            .help("Remove \(host)")
            .accessibilityLabel("Remove \(host)")
        }

        epgTimeRow(url: url)

        if let hint = epgOffsetHint(url: url) {
            Text(hint)
                .font(.system(size: Theme.TextSize.caption))
                .foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20 + Theme.Space.lg)
        }
    }
    .padding(.horizontal, Theme.Space.lgPlus)
    .padding(.vertical, Theme.Space.mdPlus)
    .background(
        RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
            .fill(primary ? Theme.fillHoverQuiet : Theme.surface)
    )
    .overlay(
        RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
            .stroke(primary ? Theme.accent.opacity(0.45) : Theme.stroke)
    )
    .contentShape(Rectangle())
}

/// Time anchor for one feed. Ripper feeds frequently stamp a single offset
/// for every channel, which puts the guide hours away from the real
/// schedule; this lets the printed clock be read in another zone. Controls
/// are inline rather than a popup so they cannot open off the sheet.
private func epgTimeRow(url: String) -> some View {
    let mode = state.epgTimeMode(for: url)
    let shift = state.epgShiftMinutes(for: url)
    return HStack(spacing: Theme.Space.xs) {
        timeChip(EPGTimeMode.feed.title, selected: mode == .feed, help: EPGTimeMode.feed.help) {
            state.setEPGTimeMode(.feed, for: url)
        }
        timeChip("\(EPGTimeMode.local.title) · \(localZoneLabel)",
                 selected: mode == .local,
                 help: EPGTimeMode.local.help) {
            state.setEPGTimeMode(.local, for: url)
        }

        Spacer(minLength: Theme.Space.sm)

        shiftButton("minus", help: "Show the schedule 30 minutes earlier") {
            state.adjustEPGShift(by: -30, for: url)
        }
        Text(shift == 0 ? "No shift" : shiftLabel(shift))
            .font(.system(size: Theme.TextSize.caption, weight: shift == 0 ? .regular : .semibold))
            .foregroundStyle(shift == 0 ? Theme.textTertiary : Theme.accentSoft)
            .monospacedDigit()
            .frame(minWidth: 54)
        shiftButton("plus", help: "Show the schedule 30 minutes later") {
            state.adjustEPGShift(by: 30, for: url)
        }
    }
    .padding(.leading, 20 + Theme.Space.lg)
}

private func timeChip(_ title: String,
                      selected: Bool,
                      help: String,
                      action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title)
            .font(.system(size: Theme.TextSize.meta, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? Theme.accentSoft : Theme.textSecondary)
            .padding(.horizontal, Theme.Space.md)
            .padding(.vertical, Theme.Space.tiny)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .fill(selected ? Theme.fillHoverQuiet : Theme.fillControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .stroke(selected ? Theme.accent.opacity(0.45) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(help)
    .accessibilityAddTraits(selected ? [.isSelected] : [])
}

private func shiftButton(_ icon: String,
                         help: String,
                         action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: icon)
            .font(.system(size: Theme.TextSize.micro, weight: .bold))
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 20, height: 18)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Theme.fillControl)
            )
            .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(help)
}

private func shiftLabel(_ minutes: Int) -> String {
    let magnitude = abs(minutes)
    let hours = magnitude / 60
    let remainder = magnitude % 60
    let value = hours == 0
        ? "\(remainder) min"
        : (remainder == 0 ? "\(hours) h" : "\(hours) h \(remainder) m")
    return minutes > 0 ? "+ \(value)" : "− \(value)"
}

/// Explains a suspected offset before the user has to work it out: a feed
/// that stamps one zone while the Mac sits in another is the usual reason a
/// guide reads hours late. Hidden once the feed is re-anchored.
private func epgOffsetHint(url: String) -> String? {
    guard state.epgTimeMode(for: url) == .feed,
          let declared = state.epgDeclaredOffset(for: url) else { return nil }
    let local = TimeZone.current.secondsFromGMT()
    guard declared != local else { return nil }
    return "Feed times are stamped \(gmtLabel(declared)); this Mac is \(gmtLabel(local)). Switch to My time if the guide is hours off."
}

private func gmtLabel(_ seconds: Int) -> String {
    let sign = seconds < 0 ? "−" : "+"
    let magnitude = abs(seconds)
    let hours = magnitude / 3600
    let minutes = (magnitude % 3600) / 60
    return minutes == 0
        ? "GMT\(sign)\(hours)"
        : "GMT\(sign)\(hours):\(String(format: "%02d", minutes))"
}

/// Short GMT label for the current zone, used in the picker and the chip.
private var localZoneLabel: String {
    gmtLabel(TimeZone.current.secondsFromGMT())
}
}
