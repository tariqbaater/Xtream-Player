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
                if let subtitle = topBarSubtitle {
                    Text(subtitle)
                        .font(.system(size: Theme.TextSize.captionPlus))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }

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

    /// Grey line under the title. Episodes show their own name; everything
    /// else keeps the provider subtitle (rating for movies).
    var topBarSubtitle: String? {
        if let episodeName = episodeDisplayName { return episodeName }
        guard let subtitle = item.subtitle, !subtitle.isEmpty else { return nil }
        return RatingText.whole(subtitle) ?? subtitle
    }

    /// TMDb's canonical episode name when the season has loaded, otherwise the
    /// provider's episode title.
    var episodeDisplayName: String? {
        guard let episode = currentEpisode else { return nil }
        let guide = item.seriesID.flatMap { seriesID in
            state.tmdbSeason(seriesID: seriesID, season: episode.season)
        }
        let tmdbName = guide?.episodes.first { $0.episodeNumber == episode.episodeNum }?.name
        return tmdbName?.nonEmpty ?? episode.title.nonEmpty
    }

    var isLiveItem: Bool { item.kind == .live }

    var isFavorite: Bool {
        library.isFavorite(kind: item.kind, itemID: item.itemID)
    }
}
