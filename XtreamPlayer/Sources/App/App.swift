import SwiftUI
import AppKit

@main
struct XtreamPlayerApp: App {
    @StateObject private var state = AppState()
    @StateObject private var library = LibraryStore.shared

    init() {
        // Single-window app: no window tabbing, so macOS drops the tab items
        // ("Show Tab Bar", "Show All Tabs") from the View menu.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup("Xtream Player") {
            RootView()
                .environmentObject(state)
                .environmentObject(library)
        }
        .defaultSize(width: 1280, height: 860)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}

            CommandMenu("Playback") {
                Button("Commands…") { state.commandPalettePresented = true }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(state.playerItem != nil || state.session == nil)
                Button("Find…") { state.focusCatalogSearch() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(state.playerItem != nil || state.session == nil)
                Divider()
                Button("Live TV") { state.select(.live) }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Movies") { state.select(.movies) }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Series") { state.select(.series) }
                    .keyboardShortcut("3", modifiers: .command)
                Divider()
                Button("Reload Section") { state.reloadCurrentSection() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Favorites") { state.showFavorites() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Continue Watching") { state.showContinueWatching() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(state.section == .live)
                Button("Close Player") { state.playerItem = nil }
                    .keyboardShortcut("w", modifiers: .command)
                    .disabled(state.playerItem == nil)
                Divider()
                Button("Sign Out") { state.logout() }
                    .keyboardShortcut("q", modifiers: [.command, .shift])
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ZStack {
            Theme.background
                .ignoresSafeArea()

            if state.session != nil {
                MainView()
                    .transition(.opacity)
            } else if state.isRestoringSession {
                RestoringView()
                    .transition(.opacity)
            } else {
                LoginView()
                    .transition(.opacity)
            }
        }
        .frame(minWidth: 960, minHeight: 620)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.22), value: state.session == nil)
        .background(WindowChromeConfigurator())
        .overlay(alignment: .topLeading) {
            if state.playerItem == nil {
                TrafficLightsOverlay()
                    // The browser chrome runs under the titlebar; keep the controls
                    // on that same line instead of below SwiftUI's top safe area.
                    .ignoresSafeArea(edges: .top)
            }
        }
        .overlay {
            if state.commandPalettePresented, state.session != nil, state.playerItem == nil {
                CommandPaletteView(isPresented: $state.commandPalettePresented)
                    .environmentObject(state)
            }
        }
        .onChange(of: state.playerItem != nil) { _, streaming in
            if streaming {
                state.commandPalettePresented = false
            }
        }
        // Saved credentials are checked once per launch; Sign Out turns this
        // off, so the form still appears when the user asks for it.
        .task { await state.restoreSessionIfPossible() }
    }
}

/// Rex-style window controls. The controls sit bare on the sidebar panel
/// surface, so they read as part of the sidebar header.
private struct TrafficLightsOverlay: View {
    var body: some View {
        lights
            .padding(.leading, 11)
            .padding(.top, 11)
            .accessibilityElement(children: .contain)
    }

    private var lights: some View {
        HStack(spacing: 0) {
            light(
                color: Color(red: 1.00, green: 0.37, blue: 0.34),
                label: "Close",
                action: closeWindow
            )
            light(
                color: Color(red: 0.99, green: 0.74, blue: 0.18),
                label: "Minimize",
                action: minimizeWindow
            )
            light(
                color: Color(red: 0.16, green: 0.78, blue: 0.25),
                label: "Full Screen",
                action: toggleFullScreen
            )
        }
        // Keep the light positions stable across window states.
        .padding(.horizontal, 8)
        .frame(height: 36)
    }

    private func light(color: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 13, height: 13)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5))
                .padding(4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }

    private func closeWindow() {
        NSApp.keyWindow?.performClose(nil)
    }

    private func minimizeWindow() {
        NSApp.keyWindow?.miniaturize(nil)
    }

    private func toggleFullScreen() {
        guard let window = NSApp.keyWindow else { return }
        if NSEvent.modifierFlags.contains(.option) {
            window.performZoom(nil)
        } else {
            window.toggleFullScreen(nil)
        }
    }
}

private struct WindowChromeConfigurator: NSViewRepresentable {
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            context.coordinator.attach(to: window)
            context.coordinator.applyWindowStyle()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject {
        weak var window: NSWindow?

        func attach(to window: NSWindow) {
            // SwiftUI calls updateNSView on every layout pass. Re-registering
            // the observers each time would stack duplicates.
            guard self.window !== window else { return }
            detach()
            self.window = window
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidBecomeKey),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidResize),
                name: NSWindow.didResizeNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidChangeFullScreen),
                name: NSWindow.didEnterFullScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidChangeFullScreen),
                name: NSWindow.didExitFullScreenNotification,
                object: window
            )
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func windowDidBecomeKey() {
            applyWindowStyle()
        }

        @objc private func windowDidResize() {
            applyWindowStyle()
        }

        @objc private func windowDidChangeFullScreen() {
            applyWindowStyle()
        }

        func applyWindowStyle() {
            guard let window else { return }
            window.toolbar = nil
            if !window.styleMask.contains(.titled) { window.styleMask.insert(.titled) }
            // Keep fullSizeContentView permanently. Toggling it fights SwiftUI's
            // window layout and leaves top-row content under the titlebar hit zone.
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = false
            hideStandardTrafficLights()
        }

        /// The custom SwiftUI pill owns the visuals and the hit targets; the
        /// AppKit buttons stay hidden so two sets never overlap.
        private func hideStandardTrafficLights() {
            guard let window else { return }
            let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            for button in buttons {
                window.standardWindowButton(button)?.isHidden = true
            }
        }

        deinit { detach() }
    }
}

/// Shown while the saved sign-in is checked, so the login form doesn't flash.
private struct RestoringView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: Theme.Space.xxxl) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.xxxl, style: .continuous)
                    .fill(Theme.accentGradient)
                    .frame(width: 60, height: 60)
                    .themeShadow(.accentGlow)
                Image(systemName: "play.tv.fill")
                    .font(.system(size: Theme.TextSize.hero, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
            }

            VStack(spacing: Theme.Space.sm) {
                Text("Xtream Player")
                    .font(.system(size: Theme.TextSize.display, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(state.username.isEmpty ? "Signing in…" : "Signing in as \(state.username)…")
                    .font(.system(size: Theme.TextSize.control))
                    .foregroundStyle(Theme.textSecondary)
            }

            ProgressView()
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
