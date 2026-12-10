import SwiftUI

struct MainView: View {
    @EnvironmentObject private var state: AppState
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false

    var body: some View {
        ZStack {
            if let item = state.playerItem {
                // The player replaces the browser rather than covering it: the
                // provider allows one connection, and a covered-but-alive
                // preview would keep it busy (and leak its controls into the
                // accessibility tree).
                PlayerView(item: item) {
                    state.playerItem = nil
                }
                .id(item.id)
                .transition(.opacity)
                // Cover the window's titlebar line as well. Without this the
                // player starts one titlebar below the edge and leaves a black
                // strip above the video until full screen.
                .ignoresSafeArea()
            } else {
                HStack(spacing: 0) {
                    if !sidebarCollapsed {
                        SidebarView()
                            .transition(.move(edge: .leading).combined(with: .opacity))
                            .zIndex(2)
                    }
                    ZStack(alignment: .top) {
                        CatalogContentView()
                        if !state.isGlobalSearchActive
                            || state.detailTarget != nil
                            || state.personTarget != nil {
                            BrowserToolbar()
                                // Dropdown panels extend below the toolbar. Without
                                // this they are painted under CatalogContentView,
                                // so the cards hide the lower part of the menu.
                                .zIndex(100)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Toolbar floats over this column so a hero can run under
                    // it. Sidebar stays a separate column beside the content.
                    .ignoresSafeArea(edges: .top)
                    .background(Theme.browserSurface)
                }
            }
        }
        .background(Theme.browserSurface)
        // The account menu floats here rather than inside the sidebar: the
        // sidebar card clips its own corners, which cut the panel's right edge.
        .overlay {
            if state.accountMenuPresented, state.playerItem == nil {
                ZStack(alignment: .bottomLeading) {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.12)) {
                                state.accountMenuPresented = false
                            }
                        }
                        .accessibilityHidden(true)

                    AccountMenuPanel()
                        .padding(.leading, Theme.Space.xxxlPlus)
                        .padding(.bottom, 58)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .bottomLeading)))
                }
                .zIndex(300)
            }
        }
        .animation(.easeOut(duration: 0.12), value: state.accountMenuPresented)
        .preferredColorScheme(.dark)
        // Details are rendered inline in CatalogContentView.
        .sheet(item: $state.categorySettingsSection) { section in
            CategorySettingsView(initialSection: section)
                .environmentObject(state)
        }
        .sheet(isPresented: $state.sourcePickerPresented) {
            LoginView { state.cancelSourcePicker() }
                .environmentObject(state)
                .frame(minWidth: 500, minHeight: 660)
        }
        .sheet(isPresented: $state.sourcesViewPresented) {
            SourcesView(initialTab: state.sourcesInitialTab)
                .environmentObject(state)
        }
        .appAlert(
            "Sign out of Xtream Player?",
            message: state.session?.sourceKind == .m3u
                ? "All saved sources and their cached listings will be removed from this Mac. You’ll need to add them again."
                : "All saved sources and credentials will be removed from this Mac. You’ll need to sign in again.",
            isPresented: $state.signOutConfirmationPresented,
            primaryTitle: "Sign Out",
            role: .destructive
        ) {
            state.logout()
        }
        .animation(.easeInOut(duration: 0.18), value: state.playerItem?.id)
    }
}

// MARK: - Sidebar
