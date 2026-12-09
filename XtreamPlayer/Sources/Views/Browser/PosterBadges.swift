import SwiftUI

/// A quiet completed marker that owns the top-left corner on its own.
struct PosterWatchedBadge: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
            .foregroundStyle(Theme.success)
            .frame(width: 22, height: 22)
            .background(Theme.Cinematic.scrimControl, in: Circle())
            .overlay(Circle().stroke(Theme.success.opacity(0.45), lineWidth: 1))
            .help("Watched")
            .accessibilityLabel("Watched")
    }
}

/// Shared compact text badge for artwork metadata (rating, release year).
struct PosterTextBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: Theme.TextSize.microPlus, weight: .semibold))
            .foregroundStyle(Theme.Cinematic.textOnArtwork)
            .monospacedDigit()
            .padding(.horizontal, Theme.Space.xs)
            .frame(minWidth: 22, minHeight: 22)
            .background(Theme.Cinematic.scrimControl, in: Capsule())
            .overlay(Capsule().stroke(Theme.overlayStrong, lineWidth: 1))
    }
}

/// Vertical stack of poster metadata badges. Year/rating and genre marks stay
/// together on the trailing edge, clear of the top-left completed marker.
struct PosterStatusStack: View {
    var badgeText: String? = nil
    var genreKeys: [String] = []
    var maxGenres = 3

    var body: some View {
        VStack(alignment: .trailing, spacing: Theme.Space.xs) {
            if let badgeText {
                PosterTextBadge(text: badgeText)
            }

            ForEach(Array(genreKeys.prefix(maxGenres)), id: \.self) { key in
                Image(systemName: GenreCatalog.icon(for: key) ?? "tag.fill")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .semibold))
                    .foregroundStyle(Theme.Cinematic.textOnArtwork)
                    .frame(width: 22, height: 22)
                    .background(Theme.Cinematic.scrimControl, in: Circle())
                    .overlay(Circle().stroke(Theme.overlayStrong, lineWidth: 1))
                    .help(GenreCatalog.displayName(for: key))
                    .accessibilityLabel(GenreCatalog.displayName(for: key))
            }
        }
    }
}
