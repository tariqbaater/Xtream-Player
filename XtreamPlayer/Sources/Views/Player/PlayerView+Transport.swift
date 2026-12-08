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
                    Slider(
                        value: Binding(
                            get: { scrubbing ? scrubPosition : model.position },
                            set: { scrubPosition = $0 }
                        ),
                        in: 0...max(model.duration, 1),
                        onEditingChanged: { editing in
                            if editing { scrubPosition = model.position }
                            scrubbing = editing
                            if !editing {
                                model.seek(to: scrubPosition)
                            }
                        }
                    )
                    .tint(Theme.accent)
                    .accessibilityLabel("Playback position")
                    .accessibilityValue(timeLabel(scrubPosition))
                    // Follow the thumb with a live mm:ss readout. The slider
                    // itself doesn't expose its knob frame, so match AppKit's
                    // ~8px inset and clamp the bubble inside the track.
                    .overlay(alignment: .top) {
                        if scrubbing {
                            let progress = min(max(scrubPosition / max(model.duration, 1), 0), 1)
                            let thumbX = 8 + (geo.size.width - 16) * progress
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
                                .frame(width: 380, height: 520)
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
