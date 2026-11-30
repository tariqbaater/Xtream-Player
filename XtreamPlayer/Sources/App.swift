import SwiftUI

@main
struct XtreamPlayerApp: App {
    @StateObject private var state = AppState()
    @StateObject private var library = LibraryStore.shared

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
