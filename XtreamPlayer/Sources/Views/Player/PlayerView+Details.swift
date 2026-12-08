import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Details

    var infoOverlay: some View {
        ZStack {
            Theme.scrimStrong
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showInfo = false }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Space.lg) {
                    Text("Details")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button { showInfo = false } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: Theme.TextSize.meta, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .themeGlass(.control, shape: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, Theme.Space.xxlPlus)
                .padding(.vertical, Theme.Space.xl)

                Divider().overlay(.white.opacity(0.1))

                ScrollView {
                    MediaInfoCard(
                        title: item.title,
                        subtitle: item.subtitle,
                        info: meta,
                        isLoading: metaLoading || (isSeriesEpisode && seriesLoading),
                        streamURL: item.url,
                        isLive: isLiveItem,
                        durationFallback: isLiveItem ? nil : timeLabel(model.duration),
                        onTrailerVisibilityChange: { visible in
                            // Two streams at once is wasteful; the viewer can
                            // resume with the play button after the trailer.
                            if visible, model.isPlaying { model.togglePlayPause() }
                        }
                    )
                    .padding(Theme.Space.xxlPlus)
                }
            }
            .frame(width: 600, height: 520)
            .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                    .stroke(Theme.overlayStrong)
            )
            .themeShadow(.modal)
        }
        .transition(.opacity)
    }
}
