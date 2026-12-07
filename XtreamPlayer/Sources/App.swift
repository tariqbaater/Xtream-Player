import SwiftUI
import AppKit

@main
struct XtreamPlayerApp: App {
    @StateObject private var state = AppState()
    @StateObject private var library = LibraryStore.shared
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false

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

            CommandGroup(after: .sidebar) {
                Button(sidebarCollapsed ? "Show Sidebar" : "Hide Sidebar") {
                    withAnimation(.easeInOut(duration: 0.2)) { sidebarCollapsed.toggle() }
                }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(state.playerItem != nil)
            }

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
                    .keyboardShortcut("d", modifiers: .command)
                Button("Continue Watching") { state.showContinueWatching() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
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
        .overlay {
            if state.commandPalettePresented, state.session != nil, state.playerItem == nil {
                CommandPaletteView(isPresented: $state.commandPalettePresented)
                    .environmentObject(state)
            }
        }
        .onChange(of: state.playerItem != nil) { _, streaming in
            if streaming { state.commandPalettePresented = false }
        }
        // Saved credentials are checked once per launch; Sign Out turns this
        // off, so the form still appears when the user asks for it.
        .task { await state.restoreSessionIfPossible() }
    }
}

/// Finder-style chrome: no visible title bar, content extends to the top and
/// the standard traffic lights sit over the sidebar. They stay visible; only
/// the title text and separator are removed.
private struct WindowChromeConfigurator: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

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
                selector: #selector(windowDidBecomeKey),
                name: NSWindow.didResizeNotification,
                object: window
            )
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func windowDidBecomeKey() {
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
            showTrafficLights()
        }

        /// AppKit can reset alpha after the window changes key or resizes.
        /// Re-apply instead of hiding the controls on hover.
        private func showTrafficLights() {
            guard let window else { return }
            let buttons: [NSView] = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
            let views = ([buttons.first?.superview].compactMap { $0 }) + buttons
            for view in views {
                view.isHidden = false
                view.alphaValue = 1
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
