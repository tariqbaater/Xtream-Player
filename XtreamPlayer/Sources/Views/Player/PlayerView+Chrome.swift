import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Chrome auto-hide

    /// Hide the bars once a stream has played undisturbed for a couple of
    /// seconds: pointer movement, a click or a key brings them back. The channel
    /// panel and the details overlay keep their own chrome, so they don't pin
    /// the bars in place.
    var shouldAutoHideChrome: Bool {
        model.error == nil
            && model.isPlaying
            && !pointerInChrome
            && !showInfo && !showEpisodes && !showCollection && !showSubtitles
    }

    func startChromeTracking() {
        NSApp.keyWindow?.acceptsMouseMovedEvents = true
        lastActivity = Date()
        mouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        ) { event in
            noteActivity()
            return handlePlayerEvent(event) ? nil : event
        }
        chromeTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                if chromeVisible, shouldAutoHideChrome,
                   Date().timeIntervalSince(lastActivity) > 2.5 {
                    withAnimation(.easeInOut(duration: 0.25)) { chromeVisible = false }
                }
            }
        }
    }

    func stopChromeTracking() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        chromeTask?.cancel()
        chromeTask = nil
    }

    func noteActivity() {
        let now = Date()
        let shouldReveal = !chromeVisible
        // Mouse-move events arrive far faster than the UI needs; only publish a
        // new timestamp when revealing the bars or after a short pause.
        if shouldReveal || now.timeIntervalSince(lastActivity) > 0.4 {
            lastActivity = now
        }
        if shouldReveal {
            withAnimation(.easeInOut(duration: 0.2)) { chromeVisible = true }
        }
    }
}
