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

            VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                Text(item.title)
                    .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                    .foregroundStyle(Theme.Cinematic.textOnArtwork)
                    .lineLimit(1)
                    .accessibilityLabel(item.title)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(RatingText.whole(subtitle) ?? subtitle)
                        .font(.system(size: Theme.TextSize.captionPlus))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if !isLiveItem {
                Button {
                    library.toggleFavorite(
                        CatalogItem(
                            id: item.itemID,
                            kind: item.kind,
                            title: item.title,
                            subtitle: item.subtitle,
                            image: item.artwork,
                            categoryID: state.catalogCategoryID(
                                kind: item.kind,
                                itemID: item.itemID
                            ),
                            ext: item.ext
                        )
                    )
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .foregroundStyle(isFavorite ? Theme.favorite : Theme.textHover)
                        .frame(width: 24, height: 24)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "Remove from favorites" : "Add to favorites")
                .accessibilityLabel(isFavorite ? "Remove \(item.title) from favorites" : "Add \(item.title) to favorites")
            }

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

            Button {
                showInfo.toggle()
            } label: {
                Image(systemName: showInfo ? "info.circle.fill" : "info.circle")
                    .font(.system(size: Theme.TextSize.body, weight: .semibold))
                    .foregroundStyle(Theme.textHover)
                    .frame(width: 24, height: 24)
                    .themeGlass(.control, shape: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Details")
            .accessibilityLabel(showInfo ? "Hide details" : "Show details")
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
