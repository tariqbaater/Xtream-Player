import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Up next

    /// Seconds left in the current stream, or infinity while its length is
    /// still unknown (some live-ish VOD streams never report one).
    var remainingTime: Double {
        guard model.duration > 1 else { return .infinity }
        return max(0, model.duration - model.position)
    }

    var upNextCountdown: Int {
        Int(ceil(remainingTime))
    }

    /// Offered for the final 25 seconds of an episode or collection movie.
    /// Cancelling hides it and disables the automatic switch for this title only.
    var shouldOfferUpNext: Bool {
        (isSeriesEpisode || isCollectionMovie)
            && (isCollectionMovie ? nextCollectionItem != nil : nextEpisode != nil)
            && !upNextDismissed
            && model.error == nil
            && model.duration > 1
            && model.position > 0
            && remainingTime <= 25
    }

    /// Once the viewer has been carried through three titles without choosing
    /// one, the countdown is replaced by a confirmation. Ignoring it leaves the
    /// player on the finished title instead of starting a fourth.
    var needsStillWatchingCheck: Bool {
        shouldOfferUpNext
            && state.autoplayChainLength >= AppState.autoplayConfirmationLimit
    }

    func upNextOverlay(_ episode: Episode) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                upNextCard(episode)
            }
        }
        .padding(.leading, 22 + sidePanelWidth)
        .padding(.trailing, Theme.Space.jumbo)
        .padding(.bottom, Theme.Space.massive)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    func upNextCard(_ episode: Episode) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.mdPlus) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
                    .foregroundStyle(Theme.accentSoft)
                Text("UP NEXT")
                    .font(.system(size: Theme.TextSize.caption, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(Theme.accentSoft)
                Spacer()
                Text(upNextCountdown > 0 ? "Playing in \(upNextCountdown)s" : "Starting…")
                    .font(.system(size: Theme.TextSize.meta, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
            }

            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text(episode.title)
                    .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("S\(episode.season) · E\(episode.episodeNum)")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(spacing: Theme.Space.md) {
                Button {
                    playNow(episode)
                } label: {
                    Text("Play Now")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.Space.xxl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Play the next episode now")

                Button {
                    upNextDismissed = true
                } label: {
                    Text("Cancel")
                        .font(.system(size: Theme.TextSize.body, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, Theme.Space.xl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.overlayStrong, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Stay on this episode")
            }
        }
        .padding(Theme.Space.xxl)
        .frame(width: 300, alignment: .leading)
        .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .stroke(Theme.overlayStronger)
        )
        .themeShadow(.floating)
    }

    func upNextOverlay(_ movie: CatalogItem) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                upNextCard(movie)
            }
        }
        .padding(.leading, 22 + sidePanelWidth)
        .padding(.trailing, Theme.Space.jumbo)
        .padding(.bottom, Theme.Space.massive)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    func upNextCard(_ movie: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.mdPlus) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
                    .foregroundStyle(Theme.accentSoft)
                Text("UP NEXT")
                    .font(.system(size: Theme.TextSize.caption, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(Theme.accentSoft)
                Spacer()
                Text(upNextCountdown > 0 ? "Playing in \(upNextCountdown)s" : "Starting…")
                    .font(.system(size: Theme.TextSize.meta, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
            }

            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text(movie.title)
                    .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(collectionPositionLabel(for: movie))
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(spacing: Theme.Space.md) {
                Button {
                    playNow(movie)
                } label: {
                    Text("Play Now")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.Space.xxl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Play the next movie now")

                Button {
                    upNextDismissed = true
                } label: {
                    Text("Cancel")
                        .font(.system(size: Theme.TextSize.body, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, Theme.Space.xl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.overlayStrong, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Stay on this movie")
            }
        }
        .padding(Theme.Space.xxl)
        .frame(width: 300, alignment: .leading)
        .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .stroke(Theme.overlayStrong)
        )
        .themeShadow(.floating)
    }

    func collectionPositionLabel(for movie: CatalogItem) -> String {
        var parts: [String] = []
        if let index = collectionItems.firstIndex(where: { $0.id == movie.id }) {
            parts.append("\(index + 1) of \(collectionItems.count)")
        }
        if let year = movie.year { parts.append(String(year)) }
        return parts.isEmpty ? (item.collectionTitle ?? "Collection") : parts.joined(separator: " · ")
    }

    // MARK: Still watching

    /// Shown in place of the Up Next countdown once the autoplay chain reaches
    /// its limit. No automatic switch happens without a click, so a sleeping
    /// viewer does not wake up several episodes or sequels later.
    func stillWatchingOverlay(
        title: String,
        subtitle: String,
        play: @escaping () -> Void
    ) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                stillWatchingCard(title: title, subtitle: subtitle, play: play)
            }
        }
        .padding(.leading, 22 + sidePanelWidth)
        .padding(.trailing, Theme.Space.jumbo)
        .padding(.bottom, Theme.Space.massive)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    func stillWatchingCard(
        title: String,
        subtitle: String,
        play: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.mdPlus) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
                    .foregroundStyle(Theme.accentSoft)
                Text("ARE YOU STILL WATCHING?")
                    .font(.system(size: Theme.TextSize.caption, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(Theme.accentSoft)
            }

            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text("Up next: \(title)")
                    .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(spacing: Theme.Space.md) {
                Button(action: play) {
                    Text("Keep Watching")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.Space.xxl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Continue to the next title")

                Button(action: onClose) {
                    Text("Stop")
                        .font(.system(size: Theme.TextSize.body, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, Theme.Space.xl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.overlayStrong, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Stop watching")
            }
        }
        .padding(Theme.Space.xxl)
        .frame(width: 300, alignment: .leading)
        .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .stroke(Theme.overlayStrong)
        )
        .themeShadow(.floating)
    }
}
