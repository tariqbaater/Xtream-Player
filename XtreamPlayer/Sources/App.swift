import SwiftUI
import AppKit

@main
struct XtreamPlayerApp: App {
    @StateObject private var state = AppState()
    @StateObject private var library = LibraryStore.shared
    @AppStorage("showTitleBar") private var showTitleBar = true
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false

    var body: some Scene {
        WindowGroup("Xtream Player") {
            RootView()
                .environmentObject(state)
                .environmentObject(library)
        }
        .defaultSize(width: 1280, height: 860)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}

            CommandGroup(after: .sidebar) {
                Button(sidebarCollapsed ? "Show Sidebar" : "Hide Sidebar") {
                    withAnimation(.easeInOut(duration: 0.2)) { sidebarCollapsed.toggle() }
                }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(state.playerItem != nil)
                Toggle("Show Title Bar", isOn: $showTitleBar)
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
    @AppStorage("showTitleBar") private var showTitleBar = true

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
        .background(WindowChromeConfigurator(showTitleBar: showTitleBar))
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

/// Apple TV-style chrome: no visible title bar, content extends to top,
/// traffic lights reveal when pointer near top-left.
private struct WindowChromeConfigurator: NSViewRepresentable {
    let showTitleBar: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.showTitleBar = showTitleBar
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
        var showTitleBar = true
        var hovered = false
        private var mouseMonitor: Any?

        func attach(to window: NSWindow) {
            if self.window !== window {
                detach()
                self.window = window
            }
            guard mouseMonitor == nil else { return }
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .flagsChanged]) { [weak self] event in
                self?.updateHover()
                return event
            }
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didResizeNotification, object: window)
        }

        func detach() {
            if let mouseMonitor {
                NSEvent.removeMonitor(mouseMonitor)
                self.mouseMonitor = nil
            }
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func windowDidBecomeKey() {
            applyWindowStyle()
        }

        func applyWindowStyle() {
            guard let window else { return }
            window.toolbar = nil
            if !window.styleMask.contains(.titled) { window.styleMask.insert(.titled) }
            // Keep fullSizeContentView in both modes. Removing it fights SwiftUI's
            // window management and can leave content under the titlebar hit zone,
            // which makes top-row buttons only clickable in their middle.
            window.styleMask.insert(.fullSizeContentView)
            if showTitleBar {
                window.titleVisibility = .visible
                window.titlebarAppearsTransparent = false
                window.titlebarSeparatorStyle = .automatic
                window.isMovableByWindowBackground = false
                setControlsVisible(true, animated: false)
            } else {
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.titlebarSeparatorStyle = .none
                window.isMovableByWindowBackground = false
                updateHover()
            }
        }

        func updateHover() {
            guard let window else { return }
            guard !showTitleBar else {
                setControlsVisible(true, animated: false)
                return
            }
            guard let contentView = window.contentView else { return }
            let location = window.mouseLocationOutsideOfEventStream
            let point = contentView.convert(location, from: nil)
            let bounds = contentView.bounds
            let hoverRect = NSRect(x: 0, y: max(0, bounds.height - 64), width: 120, height: 64)
            let inside = hoverRect.contains(point)
            if inside != hovered {
                hovered = inside
                setControlsVisible(inside, animated: true)
            } else {
                // Re-apply; AppKit can reset alpha.
                setControlsVisible(inside, animated: false)
            }
        }

        private func setControlsVisible(_ visible: Bool, animated: Bool) {
            guard let window else { return }
            let buttons: [NSView] = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
            let views = ([buttons.first?.superview].compactMap { $0 }) + buttons
            for view in views {
                view.isHidden = false
                if animated {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.14
                        context.allowsImplicitAnimation = true
                        view.animator().alphaValue = visible ? 1 : 0
                    }
                } else {
                    view.alphaValue = visible ? 1 : 0
                }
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
