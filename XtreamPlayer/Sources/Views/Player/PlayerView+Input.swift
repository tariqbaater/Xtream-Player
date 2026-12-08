import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Keyboard and trackpad

    /// Local event monitor body. Returning true means the player used the event
    /// and it should not reach the rest of the app.
    func handlePlayerEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown:
            return handleKey(event)
        case .scrollWheel:
            return handleVolumeSwipe(event)
        default:
            return false
        }
    }

    /// Don't steal keys while a sheet (trailer, details) is up. The app uses a
    /// single window, so the key window is the player whenever it is visible.
    var playerHasKeyboardFocus: Bool {
        guard let key = NSApp.keyWindow else { return false }
        return key.sheetParent == nil && key.attachedSheet == nil
    }

    /// SwiftUI's TextField is an NSTextField on macOS. While one is editing,
    /// every plain key — including Space, arrows, M, F and C — belongs to the
    /// text field, not to the player's global shortcuts.
    var textInputHasFocus: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        return responder is NSTextField || responder is NSTextView || responder is NSSearchField
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard playerHasKeyboardFocus, !textInputHasFocus else { return false }
        // Leave menu shortcuts and other modifier chords alone.
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }

        let code = event.keyCode
        let typed = event.characters?.first?.lowercased()
        // Space, M, F and C are toggles; holding them down shouldn't flap.
        if event.isARepeat, code == 49 || code == 46 || code == 3 || typed == "c" {
            return true
        }

        // Match C by character so it works on non-US keyboard layouts.
        if typed == "c" {
            guard !isLiveItem, model.engine == .vlc else { return false }
            if let enabled = model.toggleSubtitleTrack() {
                flashSubtitleToast(enabled ? "Subtitles on" : "Subtitles off")
            } else {
                flashSubtitleToast("No subtitle tracks available")
            }
            return true
        }

        // Subtitle sync by character, so it works on non-US keyboard layouts.
        if let character = event.characters?.first, character == "[" || character == "]" {
            guard !showSubtitles else { return false }
            model.adjustSubtitleDelay(by: character == "[" ? -0.25 : 0.25)
            flashSubtitleToast("Subtitles \(subtitleDelayLabel)")
            return true
        }

        switch code {
        case 49: // Space
            model.togglePlayPause()
            return true
        case 123: // Left arrow
            guard !isLiveItem, !showInfo else { return false }
            model.skip(by: -10)
            return true
        case 124: // Right arrow
            guard !isLiveItem, !showInfo else { return false }
            model.skip(by: 10)
            return true
        case 125: // Down arrow
            guard !showInfo else { return false }
            adjustVolume(by: -0.05)
            return true
        case 126: // Up arrow
            guard !showInfo else { return false }
            adjustVolume(by: 0.05)
            return true
        case 46: // M
            model.toggleMute()
            flashVolumeHUD()
            return true
        case 3: // F
            NSApp.keyWindow?.toggleFullScreen(nil)
            return true
        default:
            return false
        }
    }

    /// A vertical two-finger trackpad swipe changes the volume. Standard mouse
    /// wheels (non-precise deltas) keep their normal behaviour.
    func handleVolumeSwipe(_ event: NSEvent) -> Bool {
        guard playerHasKeyboardFocus, event.hasPreciseScrollingDeltas else { return false }
        // Every overlay has its own scroll view. The local monitor runs before
        // SwiftUI hit-testing, so returning true here would swallow the gesture
        // and turn a scroll in the panel into a volume change instead.
        guard !showInfo, !showEpisodes, !showCollection, !showSubtitles else { return false }
        // Live channel panel open: keep swipe-scroll on list, volume on video.
        if isLiveItem, showChannels, pointerIsOverLiveChannelPanel(event) {
            return false
        }
        // Let momentum coast to a stop instead of running the volume away.
        guard event.momentumPhase.isEmpty else { return false }

        let dx = abs(event.scrollingDeltaX)
        let dy = abs(event.scrollingDeltaY)
        guard dy > dx, dy > 0 else { return false }

        // Normalise so "fingers up" is always positive, even with natural
        // scrolling enabled.
        let physical = event.isDirectionInvertedFromDevice
            ? -event.scrollingDeltaY
            : event.scrollingDeltaY
        adjustVolume(by: Double(physical) / 300)
        return true
    }

    func pointerIsOverLiveChannelPanel(_ event: NSEvent) -> Bool {
        guard let window = event.window ?? NSApp.keyWindow,
              let contentView = window.contentView else { return true }
        let point = contentView.convert(event.locationInWindow, from: nil)
        return point.x <= 340
    }

    func adjustVolume(by delta: Double) {
        model.adjustVolume(by: delta)
        flashVolumeHUD()
    }

    func flashVolumeHUD() {
        volumeHUDTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) { volumeHUDVisible = true }
        volumeHUDTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            // Persist once the gesture settles rather than on every event.
            savedVolume = model.volume
            withAnimation(.easeOut(duration: 0.2)) { volumeHUDVisible = false }
        }
    }

    func flashSubtitleToast(_ message: String) {
        subtitleToastTask?.cancel()
        subtitleToastMessage = message
        withAnimation(.easeOut(duration: 0.12)) { subtitleToastVisible = true }
        subtitleToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { subtitleToastVisible = false }
        }
    }

    var subtitleToast: some View {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: "captions.bubble")
                .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                .foregroundStyle(.white)
            Text(subtitleToastMessage)
                .font(.system(size: Theme.TextSize.body, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.textHover)
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.lg)
        .themeGlass(.control, shape: Capsule())
        .overlay(Capsule().stroke(Theme.overlayStrong))
        .themeShadow(.card)
    }

    var volumeSymbol: String {
        if model.isMuted || model.volume <= 0.001 { return "speaker.slash.fill" }
        if model.volume < 0.34 { return "speaker.wave.1.fill" }
        if model.volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var volumeHUD: some View {
        HStack(spacing: Theme.Space.lg) {
            Image(systemName: volumeSymbol)
                .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(width: 120, height: 5)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(3, 120 * model.volume), height: 5)
            }

            Text(model.isMuted ? "Muted" : "\(Int((model.volume * 100).rounded()))%")
                .font(.system(size: Theme.TextSize.body, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.textHover)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, Theme.Space.xxlPlus)
        .padding(.vertical, Theme.Space.lg)
        .themeGlass(.control, shape: Capsule())
        .overlay(Capsule().stroke(Theme.overlayStrong))
        .themeShadow(.card)
    }
}
