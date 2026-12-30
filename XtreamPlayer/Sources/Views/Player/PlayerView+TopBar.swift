import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Top bar

    var topBar: some View {
        HStack(spacing: Theme.Space.lg) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: Theme.TextSize.meta, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .themeGlass(.control, shape: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close player (Esc)")
            .accessibilityLabel("Close player")
            .accessibilityHint("Press Escape to close the player")

            Text(item.title)
                .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                .foregroundStyle(Theme.Cinematic.textOnArtwork)
                .lineLimit(1)
                .accessibilityLabel(item.title)

            Spacer()

            if isLiveItem {
                Button {
                    showChannels.toggle()
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .foregroundStyle(Theme.textHover)
                        .frame(width: 24, height: 24)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(showChannels ? "Hide channels" : "Show channels")
                .accessibilityLabel(showChannels ? "Hide channels" : "Show channels")
            }

        }
        .padding(.horizontal, Theme.Space.xxl)
        // The player covers the window's titlebar line, so the bar carries that
        // strip itself. Keeping it in the bar's own padding means the scrim
        // starts at the window edge instead of leaving an empty black band.
        .padding(.top, PlayerView.titlebarStrip + Theme.Space.xsPlus)
        .padding(.bottom, Theme.Space.md)
        .background(Theme.Cinematic.Scrim.playerTop.gradient)
        .themeGlass(.subtle, shape: Rectangle())
    }

    var isLiveItem: Bool { item.kind == .live }

    var isFavorite: Bool {
        library.isFavorite(kind: item.kind, itemID: item.itemID)
    }
}
