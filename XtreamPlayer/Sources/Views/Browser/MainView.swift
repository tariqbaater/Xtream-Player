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
        .animation(.easeInOut(duration: 0.18), value: state.playerItem?.id)
    }
}

// MARK: - Sidebar
