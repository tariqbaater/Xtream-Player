import SwiftUI
import AppKit

extension PlayerView {
    // MARK: VLC transport

    /// libVLC has no built-in control bar, so the VLC engine gets its own.
    /// Skip, episode stepping and full screen are here because VLC provides no
    /// native equivalents when it draws into a plain NSView.
    var transportBar: some View {
        VStack(spacing: Theme.Space.sm) {
            if isLiveItem {
                liveEPGStrip
            }

            if model.duration > 1, !isLiveItem {
                GeometryReader { geo in
                    // Custom scrubber so the buffered range can draw under the
                    // played portion. Thumb travel is inset 8px each side,
                    // matching where a system slider knob would sit.
                    let inset: CGFloat = 8
                    let travel = max(geo.size.width - inset * 2, 1)
                    let total = max(model.duration, 1)
                    let shown = scrubbing ? scrubPosition : model.position
                    let playFraction = min(max(shown / total, 0), 1)
                    let bufferedFraction = min(max(model.bufferedEnd / total, playFraction), 1)
                    let thumbSize: CGFloat = scrubbing ? 16 : 13

                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                            .frame(width: travel, height: 4)
                        Capsule().fill(.white.opacity(0.38))
                            .frame(width: travel * bufferedFraction, height: 4)
                        Capsule().fill(Theme.accent)
                            .frame(width: travel * playFraction, height: 4)
                        Circle().fill(.white)
                            .frame(width: thumbSize, height: thumbSize)
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .offset(x: travel * playFraction - thumbSize / 2)
                    }
                    .padding(.leading, inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 20)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let fraction = min(max((value.location.x - inset) / travel, 0), 1)
                                scrubPosition = fraction * total
                                scrubbing = true
                            }
                            .onEnded { _ in
                                scrubbing = false
                                model.seek(to: scrubPosition)
                            }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Playback position")
                    .accessibilityValue(timeLabel(shown))
                    .accessibilityAdjustableAction { direction in
                        let delta: Double = direction == .increment ? 10 : -10
                        scrubPosition = min(max(shown + delta, 0), total)
                        model.seek(to: scrubPosition)
                    }
                    // Follow the thumb with a live mm:ss readout, clamped
                    // inside the track.
                    .overlay(alignment: .top) {
                        if scrubbing {
                            let progress = min(max(scrubPosition / total, 0), 1)
                            let thumbX = inset + travel * progress
                            let centerX = min(max(thumbX, 32), max(geo.size.width - 32, 32))
                            Text(timeLabel(scrubPosition))
                                .font(.system(size: Theme.TextSize.captionPlus,
                                              weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, Theme.Space.sm)
                                .padding(.vertical, Theme.Space.tiny)
                                .themeGlass(.control, shape: Capsule())
                                .overlay(Capsule().stroke(Theme.overlayStrong))
                                .fixedSize()
                                .offset(x: centerX - geo.size.width / 2, y: -20)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .frame(height: 20)
            }

            HStack(spacing: Theme.Space.sm) {
                // Left cluster: stepping and play/pause. Equal flexible frames
                // either side of the fixed time block keep it centred.
                HStack(spacing: Theme.Space.sm) {
                    if isLiveItem {
                        transportButton("backward.end.fill", help: "Previous channel",
                                        enabled: state.canStepLive(by: -1)) {
                            state.stepLive(by: -1)
                        }
                    }

                    if isSeriesEpisode {
                        transportButton("backward.end.fill", help: "Previous episode",
                                        enabled: previousEpisode != nil) {
                            if let episode = previousEpisode { play(episode) }
                        }
                    }

                    if isCollectionMovie {
                        transportButton("backward.end.fill", help: "Previous movie",
                                        enabled: previousCollectionItem != nil) {
                            if let movie = previousCollectionItem { play(movie) }
                        }
                    }

                    if !isLiveItem {
                        transportButton("gobackward.10", help: "Back 10 seconds (←)") {
                            model.skip(by: -10)
                        }
                    }

                    Button {
                        model.togglePlayPause()
                    } label: {
                        Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: Theme.TextSize.subhead, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .themeGlass(.control, shape: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(model.isPlaying ? "Pause (Space)" : "Play (Space)")
                    .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

                    if !isLiveItem {
                        transportButton("goforward.10", help: "Forward 10 seconds (→)") {
                            model.skip(by: 10)
                        }
                    }

                    if isLiveItem {
                        transportButton("forward.end.fill", help: "Next channel",
                                        enabled: state.canStepLive(by: 1)) {
                            state.stepLive(by: 1)
                        }
                    }

                    if isSeriesEpisode {
                        transportButton("forward.end.fill", help: "Next episode",
                                        enabled: nextEpisode != nil) {
                            if let episode = nextEpisode { play(episode) }
                        }
                    }

                    if isCollectionMovie {
                        transportButton("forward.end.fill", help: "Next movie",
                                        enabled: nextCollectionItem != nil) {
                            if let movie = nextCollectionItem { play(movie) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Centre: elapsed / duration plus the local end estimate.
                HStack(spacing: Theme.Space.xsPlus) {
                    if !isLiveItem {
                        Text(timeLabel(scrubbing ? scrubPosition : model.position))
                            .font(.system(size: Theme.TextSize.metaPlus, design: .monospaced))
                            .foregroundStyle(Theme.textHover)
                        Text("/")
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(.white.opacity(0.35))
                        Text(timeLabel(model.duration))
                            .font(.system(size: Theme.TextSize.metaPlus, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                        if let end = endTimeLabel {
                            Text("Ends \(end)")
                                .font(.system(size: Theme.TextSize.captionPlus))
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(.leading, Theme.Space.sm)
                        }
                    } else {
                        HStack(spacing: Theme.Space.xs) {
                            Circle().fill(Theme.live).frame(width: 5, height: 5)
                            Text("LIVE")
                                .font(.system(size: Theme.TextSize.captionPlus, weight: .heavy))
                                .tracking(0.6)
                                .foregroundStyle(Theme.textHover)
                        }

                        if let position = state.livePosition(), position.count > 1 {
                            Text("\(position.index) / \(position.count)")
                                .font(.system(size: Theme.TextSize.captionPlus, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(.leading, Theme.Space.tiny)
                        }
                    }
                }
                .fixedSize()

                // Right cluster: picker first, then the window/system controls.
                HStack(spacing: Theme.Space.sm) {
                    if isSeriesEpisode {
                        // Anchored to its button so the list opens right where
                        // the viewer clicked, not over the video.
                        Button {
                            showEpisodes.toggle()
                        } label: {
                            Image(systemName: "rectangle.stack")
                                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                                .foregroundStyle(Theme.textHover)
                                .frame(width: 26, height: 26)
                                .themeGlass(.control, shape: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Episodes")
                        .accessibilityLabel(showEpisodes ? "Hide episodes" : "Show episodes")
                        .popover(isPresented: $showEpisodes,
                                 attachmentAnchor: .point(.top),
                                 arrowEdge: .bottom) {
                            episodePanel
                                .frame(width: 640, height: 470)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                                        .stroke(Theme.overlayStrong)
                                )
                        }
                    }

                    if isCollectionMovie {
                        Button {
                            showCollection.toggle()
                        } label: {
                            Image(systemName: "rectangle.stack")
                                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                                .foregroundStyle(Theme.textHover)
                                .frame(width: 26, height: 26)
                                .themeGlass(.control, shape: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Movies in this collection")
                        .accessibilityLabel(showCollection ? "Hide collection movies" : "Show collection movies")
                        .popover(isPresented: $showCollection,
                                 attachmentAnchor: .point(.top),
                                 arrowEdge: .bottom) {
                            collectionPanel
                                .frame(width: 380, height: 520)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                                        .stroke(Theme.overlayStrong)
                                )
                        }
                    }

                    if !isLiveItem, model.engine == .vlc {
                        Button {
                            showSubtitles.toggle()
                        } label: {
                            Image(systemName: model.selectedSubtitleTrackID == nil
                                  && model.externalSubtitleName == nil
                                  ? "captions.bubble" : "captions.bubble.fill")
                                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                                .foregroundStyle(Theme.textHover)
                                .frame(width: 26, height: 26)
                                .themeGlass(.control, shape: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Subtitles and timing (C)")
                        .accessibilityLabel(showSubtitles ? "Hide subtitles" : "Show subtitles")
                        .popover(isPresented: $showSubtitles,
                                 attachmentAnchor: .point(.top),
                                 arrowEdge: .bottom) {
                            subtitlePanel
                                .frame(width: 340)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                                        .stroke(Theme.overlayStrong)
                                )
                        }
                    }

                    transportButton("airplay.video", help: "Play on an AirPlay TV or home box") {
                        resumeAfterCast = model.isPlaying
                        model.pause()
                        showAirPlay = true
                    }

                    transportButton("arrow.up.left.and.arrow.down.right", help: "Full screen (F)") {
                        NSApp.keyWindow?.toggleFullScreen(nil)
                    }

                    transportButton(
                        volumeSymbol,
                        help: model.isMuted ? "Unmute (M)" : "Mute (M)"
                    ) {
                        model.toggleMute()
                        flashVolumeHUD()
                    }

                    Text(model.engine == .vlc ? "VLC" : "HLS")
                        .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(.white.opacity(0.35))
                        .padding(.leading, Theme.Space.tiny)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, Theme.Space.xxxl)
        .padding(.top, Theme.Space.xxxl)
        .padding(.bottom, Theme.Space.xxl)
        .background(Theme.Cinematic.Scrim.playerBottom.gradient)
        .themeGlass(.subtle, shape: Rectangle())
    }

    func transportButton(
        _ symbol: String,
        help: String,
        size: CGFloat = 12,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.85 : 0.28))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(help)
    }
}
