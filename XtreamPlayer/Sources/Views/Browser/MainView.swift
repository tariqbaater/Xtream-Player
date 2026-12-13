import SwiftUI

struct MainView: View {
    @EnvironmentObject private var state: AppState

    /// Only the artwork-led panes paint under the floating sidebar. Detail
    /// pages do; a cast page opened on top of one, or the Search pane, do not.
    private var contentBleedsUnderSidebar: Bool {
        if state.personTarget != nil { return false }
        if state.detailTarget != nil { return true }
        return BrowserChrome.showsHero(in: state)
    }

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
                // The browser fills the window and the sidebar floats above it.
                // That lets the hero paint under the panel (Apple TV's layout)
                // while every other pane is inset past the panel's width.
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        ZStack(alignment: .top) {
                            CatalogContentView()
                                .padding(.leading, contentBleedsUnderSidebar ? 0 : BrowserLayout.sidebarWidth)
                            // Detail and cast pages carry their own floating back
                            // button, so their section title and toolbar are not
                            // shown. Browsing and search keep the normal chrome.
                            if state.detailTarget == nil,
                               state.personTarget == nil,
                               !state.isGlobalSearchActive {
                                BrowserToolbar()
                                    // Dropdown panels extend below the toolbar. Without
                                    // this they are painted under CatalogContentView,
                                    // so the cards hide the lower part of the menu.
                                    .zIndex(100)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // Toolbar floats over this column so a hero can run under
                        // it. Sidebar floats over both.
                        .ignoresSafeArea(edges: .top)
                        .background(Theme.browserSurface)

                        SidebarView()
                            .zIndex(50)
                    }
                    .environment(\.heroHeight, BrowserLayout.heroHeight(for: geo.size.height))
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
                        .padding(.leading, BrowserLayout.sidebarWidth + Theme.Space.sm)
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
