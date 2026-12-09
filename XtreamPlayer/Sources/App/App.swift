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
    @State private var showsTrafficLights = false
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false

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
        .background(WindowChromeConfigurator { visible in
            // Playback owns the frame; window chrome must not fade in over the
            // video while the pointer crosses the top-left corner.
            guard state.playerItem == nil else { return }
            showsTrafficLights = visible
        })
        .overlay(alignment: .topLeading) {
            if state.playerItem == nil {
                TrafficLightsOverlay(isVisible: showsTrafficLights, isPinned: !sidebarCollapsed)
                    .allowsHitTesting(!sidebarCollapsed || showsTrafficLights)
                    // The browser chrome runs under the titlebar; keep the pill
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
                showsTrafficLights = false
            }
        }
        // Saved credentials are checked once per launch; Sign Out turns this
        // off, so the form still appears when the user asks for it.
        .task { await state.restoreSessionIfPossible() }
    }
}

/// Rex-style window controls. Collapsed sidebar: a dark pill with three large
/// hit targets plus a circular sidebar toggle, revealed on hover. Expanded
/// sidebar: the pill background drops away and the same controls sit bare on
/// the panel surface, so they read as part of the sidebar header.
private struct TrafficLightsOverlay: View {
    let isVisible: Bool
    let isPinned: Bool
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false
    @State private var collapseHovered = false

    private var shown: Bool { isPinned || isVisible }

    var body: some View {
        HStack(spacing: 11) {
            lights
            collapseButton
        }
        .padding(.leading, 11)
        .padding(.top, 11)
        .opacity(shown ? 1 : 0)
        .animation(.easeInOut(duration: 0.16), value: shown)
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
        // Keep the light positions identical in both modes; only the pill
        // background comes and goes.
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background {
            if !isPinned {
                Capsule()
                    .fill(Color(white: 0.16))
                    .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
            }
        }
        .compositingGroup()
    }

    private var collapseButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { sidebarCollapsed.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.white.opacity(isPinned ? 0.62 : 0.82))
                .frame(width: 36, height: 36)
                .background {
                    if !isPinned {
                        Circle()
                            .fill(Color(white: collapseHovered ? 0.23 : 0.16))
                            .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { collapseHovered = $0 }
        .accessibilityLabel(sidebarCollapsed ? "Show sidebar" : "Hide sidebar")
        .help(sidebarCollapsed ? "Show sidebar" : "Hide sidebar")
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
    var onHoverChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onHoverChange: onHoverChange)
    }

    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onHoverChange = onHoverChange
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
        var onHoverChange: (Bool) -> Void
        private var mouseMonitor: Any?
        private var lightsVisible = false

        init(onHoverChange: @escaping (Bool) -> Void) {
            self.onHoverChange = onHoverChange
        }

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
                selector: #selector(windowDidResignKey),
                name: NSWindow.didResignKeyNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidBecomeKey),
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
            // A window only receives mouseMoved events when it opts in. A
            // local monitor is more reliable here than a tracking area: it sees
            // every move delivered to the app regardless of which subview is
            // under the pointer.
            window.acceptsMouseMovedEvents = true
            mouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .mouseExited]
            ) { [weak self] event in
                self?.handlePointer(event)
                return event
            }
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            if let mouseMonitor {
                NSEvent.removeMonitor(mouseMonitor)
            }
            mouseMonitor = nil
        }

        @objc private func windowDidBecomeKey() {
            applyWindowStyle()
            // Clicking the window while the pointer already rests in the strip
            // should reveal the controls, not wait for another mouse move.
            syncWithPointer()
        }

        @objc private func windowDidResignKey() {
            reveal(false)
        }

        @objc private func windowDidChangeFullScreen() {
            reveal(false)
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
            // SwiftUI occasionally resets this flag when it rebuilds the host
            // view; keep it on so mouseMoved reaches the local monitor.
            window.acceptsMouseMovedEvents = true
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

        /// Transparent hover strip at the top-left of the content view.
        private func chromeHoverZone(in view: NSView) -> NSRect {
            let size = NSSize(width: 180, height: 80)
            let y = view.isFlipped ? 0 : view.bounds.height - size.height
            return NSRect(origin: NSPoint(x: 0, y: y), size: size)
        }

        private func handlePointer(_ event: NSEvent) {
            guard let window, event.window === window, window.isKeyWindow else { return }
            if window.styleMask.contains(.fullScreen) {
                reveal(false)
                return
            }
            if event.type == .mouseExited {
                reveal(false)
                return
            }
            guard let content = window.contentView else { return }
            let point = content.convert(event.locationInWindow, from: nil)
            reveal(chromeHoverZone(in: content).contains(point))
        }

        private func syncWithPointer() {
            guard let window, let content = window.contentView else { return }
            guard !window.styleMask.contains(.fullScreen) else {
                reveal(false)
                return
            }
            let point = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            reveal(chromeHoverZone(in: content).contains(point))
        }

        private func reveal(_ visible: Bool) {
            guard visible != lightsVisible else { return }
            lightsVisible = visible
            onHoverChange(visible)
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
