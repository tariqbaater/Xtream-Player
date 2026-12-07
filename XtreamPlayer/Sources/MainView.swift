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
            } else {
                HStack(spacing: 0) {
                    if !sidebarCollapsed {
                        SidebarView()
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Divider().overlay(Theme.stroke)
                    }
                    VStack(spacing: 0) {
                        TopBarView()
                            // Dropdown panels extend below the toolbar. Without
                            // this they are painted under CatalogContentView,
                            // so the cards hide the lower part of the menu.
                            .zIndex(100)
                        CatalogContentView()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Theme.background)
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

private struct SidebarView: View {
    @EnvironmentObject private var state: AppState
    @AppStorage("sidebarCategoriesExpanded") private var categoriesExpanded = true
    @AppStorage("sidebarGenresExpanded") private var genresExpanded = true
    @State private var signOutHovering = false
    @State private var showingSignOutConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
            accountCard
            sectionList
            categoriesHeader
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                    if categoriesExpanded {
                        libraryRows

                        Divider()
                            .overlay(Theme.stroke)
                            .padding(.horizontal, Theme.Space.sm)
                            .padding(.vertical, Theme.Space.smPlus)

                        selectionRow(
                            title: "All \(state.section.shortTitle.lowercased())",
                            icon: "square.grid.2x2.fill",
                            selection: .all,
                            count: state.itemCount(for: state.section)
                        ) {
                            state.showAllItems()
                        }

                        ForEach(state.categoryList(for: state.section)) { category in
                            selectionRow(
                                title: category.name,
                                icon: nil,
                                selection: .category(category.id),
                                count: state.categoryCount(for: category.id, in: state.section)
                            ) {
                                state.openCategory(category.id)
                            }
                        }
                    }

                    if !state.genres(for: state.section).isEmpty {
                        Divider()
                            .overlay(Theme.stroke)
                            .padding(.horizontal, Theme.Space.sm)
                            .padding(.vertical, Theme.Space.smPlus)

                        HStack(spacing: Theme.Space.xs) {
                            SidebarIconButton(
                                systemName: genresExpanded ? "chevron.down" : "chevron.right",
                                pointSize: 8.5,
                                width: 14,
                                help: genresExpanded ? "Collapse genres" : "Expand genres"
                            ) {
                                withAnimation(.easeInOut(duration: 0.15)) { genresExpanded.toggle() }
                            }

                            Text("GENRES")
                                .font(.system(size: Theme.TextSize.captionPlus, weight: .semibold))
                                .tracking(1.1)
                                .foregroundStyle(Theme.textTertiary)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.Space.lg)
                        .padding(.bottom, Theme.Space.xs)

                        if genresExpanded {
                            ForEach(state.genres(for: state.section)) { genre in
                                selectionRow(
                                    title: genre.name,
                                    icon: genre.icon,
                                    selection: .genre(genre.id),
                                    count: genre.count
                                ) {
                                    state.showGenre(genre.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.md)
                .padding(.bottom, Theme.Space.xl)
            }
            Divider().overlay(Theme.stroke)
            footer
        }
        .frame(width: 240)
        .background {
            ZStack {
                Rectangle().fill(Theme.surface)
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(Color.white.opacity(0.025))
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.06), .clear],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
            }
            .ignoresSafeArea(edges: .top)
        }
    }

    private var brand: some View {
        HStack(spacing: Theme.Space.lg) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(Theme.accentGradient)
                    .frame(width: 30, height: 30)
                Image(systemName: "play.tv.fill")
                    .font(.system(size: Theme.TextSize.subhead, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
            }
            Text("Xtream Player")
                .font(.system(size: Theme.TextSize.headline, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
        }
        .padding(.horizontal, Theme.Space.xxlPlus)
        .padding(.top, Theme.Space.xxxl)
        .padding(.bottom, Theme.Space.xxl)
    }

    /// Clicking the active source name opens the other saved sources for an
    /// instant switch — no sign-out and no credential prompt.
    private var accountCard: some View {
        DropdownMenu(alignment: .topLeading, panelTopOffset: 74) { hovering, open in
            accountCardLabel(hovering: hovering, open: open)
        } content: { close in
            VStack(alignment: .leading, spacing: 0) {
                DropdownHeader(
                    title: "Sources",
                    detail: "Click a name to switch without signing out"
                )
                DropdownSeparator()
                ForEach(state.savedSources) { source in
                    DropdownRow(
                        title: source.name,
                        icon: source.icon,
                        selected: source.id == state.session?.sourceID
                    ) {
                        close()
                        Task { await state.connectToSavedSource(source) }
                    }
                }
                DropdownSeparator()
                DropdownRow(title: "Manage Sources…", icon: "gearshape") {
                    close()
                    state.openSources()
                }
            }
            .frame(width: 260, alignment: .leading)
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.bottom, Theme.Space.xxlPlus)
        .help("Switch source")
    }

    private func accountCardLabel(hovering: Bool, open: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xsPlus) {
            HStack(spacing: Theme.Space.sm) {
                Circle()
                    .fill(Theme.success)
                    .frame(width: 6, height: 6)
                Text(state.session?.username ?? "—")
                    .font(.system(size: Theme.TextSize.control, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: Theme.TextSize.micro, weight: .bold))
                    .foregroundStyle(hovering || open ? Theme.textPrimary : Theme.textTertiary)
            }
            Text(state.session?.sourceKind == .m3u
                 ? "M3U playlist" : "expires \(state.session?.expiry ?? "—")")
                .font(.system(size: Theme.TextSize.meta))
                .foregroundStyle(Theme.textSecondary)
            Text(state.session?.host ?? "")
                .font(.system(size: Theme.TextSize.meta))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
        }
        .padding(Theme.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeGlass(.control, shape: RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                .fill(hovering || open ? Theme.fillHover : .clear)
        )
        .contentShape(Rectangle())
    }

    private var sectionList: some View {
        VStack(spacing: Theme.Space.tiny) {
            ForEach(AppState.Section.allCases.filter { state.supports($0) }) { section in
                sectionRow(section)
            }
        }
        .padding(.horizontal, Theme.Space.md)
    }

    private func sectionRow(_ section: AppState.Section) -> some View {
        SidebarSectionRow(section: section)
    }

    private var categoriesHeader: some View {
        HStack(spacing: Theme.Space.tiny) {
            SidebarIconButton(
                systemName: categoriesExpanded ? "chevron.down" : "chevron.right",
                pointSize: 8.5,
                width: 14,
                help: categoriesExpanded ? "Collapse categories" : "Expand categories"
            ) {
                withAnimation(.easeInOut(duration: 0.15)) { categoriesExpanded.toggle() }
            }

            Text("CATEGORIES")
                .font(.system(size: Theme.TextSize.captionPlus, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            if state.isLoading(state.section) {
                Text("loading")
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(Theme.textTertiary)
            }
            SidebarIconButton(
                systemName: "slider.horizontal.3",
                help: "Choose which \(state.section.shortTitle.lowercased()) categories to show"
            ) {
                state.categorySettingsSection = state.section
            }
        }
        .padding(.horizontal, Theme.Space.xxl)
        .padding(.top, Theme.Space.xxlPlus)
        .padding(.bottom, Theme.Space.smPlus)
    }

    private var libraryRows: some View {
        VStack(alignment: .leading, spacing: Theme.Space.hairline) {
            selectionRow(
                title: "Favorites",
                icon: "heart.fill",
                selection: .favorites,
                count: state.favoriteCount(for: state.section)
            ) {
                state.showFavorites()
            }

            if state.section == .movies && state.hasTMDbKey {
                selectionRow(
                    title: "Collections",
                    icon: "rectangle.stack.fill",
                    selection: .collections,
                    count: state.collections.count
                ) {
                    state.showCollections()
                }
            }

            if state.section != .live {
                let resume = state.resumeCount(for: state.section)
                if resume > 0 {
                    selectionRow(
                        title: "Continue Watching",
                        icon: "play.circle.fill",
                        selection: .continueWatching,
                        count: resume
                    ) {
                        state.showContinueWatching()
                    }
                }

                let picks = state.suggestionCount(for: state.section)
                if picks > 0 {
                    selectionRow(
                        title: "For You",
                        icon: "sparkles",
                        selection: .suggested,
                        count: picks
                    ) {
                        state.showSuggested()
                    }
                }
            }
        }
    }

    private func selectionRow(
        title: String,
        icon: String?,
        selection: CategorySelection,
        count: Int,
        action: @escaping () -> Void
    ) -> some View {
        SidebarSelectionRow(
            title: title,
            icon: icon,
            selection: selection,
            count: count,
            action: action
        )
    }

    private var footer: some View {
        HStack(spacing: Theme.Space.lg) {
            Button {
                showingSignOutConfirmation = true
            } label: {
                HStack(spacing: Theme.Space.xsPlus) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                    Text("Sign out")
                        .font(.system(size: Theme.TextSize.body, weight: .medium))
                }
                .foregroundStyle(signOutHovering
                    ? Theme.accentPressed
                    : Theme.accent)
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, Theme.Space.xsPlus)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .fill(signOutHovering ? Theme.fillHoverQuiet : .clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { signOutHovering = $0 }
            .help("Sign out of the current source")
            .confirmationDialog(
                "Sign out of Xtream Player?",
                isPresented: $showingSignOutConfirmation,
                titleVisibility: .visible
            ) {
                Button("Sign Out", role: .destructive) { state.logout() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(state.session?.sourceKind == .m3u
                     ? "All saved sources and their cached listings will be removed from this Mac. You'll need to add them again."
                     : "All saved sources and credentials will be removed from this Mac. You'll need to sign in again.")
            }

            Spacer()

            Text("v1.0")
                .font(.system(size: Theme.TextSize.captionPlus, design: .monospaced))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, Theme.Space.xxl)
        .padding(.vertical, Theme.Space.mdPlus)
    }
}

// MARK: - Sidebar rows

/// Sidebar buttons share one hover treatment so sections, folders and genres
/// all respond the same way to the mouse. Selected rows keep their accent bar.
private struct SidebarSectionRow: View {
    let section: AppState.Section
    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    var body: some View {
        let selected = state.section == section
        Button {
            state.select(section)
        } label: {
            HStack(spacing: Theme.Space.lg) {
                Image(systemName: section.icon)
                    .font(.system(size: Theme.TextSize.control, weight: .semibold))
                    .frame(width: 18)
                Text(section.title)
                    .font(.system(size: Theme.TextSize.controlPlus, weight: selected ? .semibold : .medium))
                Spacer()
                if state.isLoading(section) {
                    ProgressView().controlSize(.mini)
                } else if state.itemCount(for: section) > 0 {
                    Text("\(state.itemCount(for: section))")
                        .font(.system(size: Theme.TextSize.meta, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .foregroundStyle(selected ? Theme.textPrimary : (hovering ? Theme.textHover : Theme.textSecondary))
            .padding(.horizontal, Theme.Space.lg)
            .padding(.vertical, Theme.Space.smPlus)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                    .fill(selected ? Theme.fillSelected
                          : (hovering ? Theme.fillControl : .clear))
            )
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: Theme.Radius.xxs)
                    .fill(Theme.accentGradient)
                    .frame(width: 2.5, height: 14)
                    .opacity(selected ? 1 : 0)
                    .padding(.leading, Theme.Space.tiny)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

private struct SidebarSelectionRow: View {
    let title: String
    let icon: String?
    let selection: CategorySelection
    let count: Int
    let action: () -> Void

    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    var body: some View {
        let selected = state.selection(for: state.section) == selection
        Button(action: action) {
            HStack(spacing: Theme.Space.md) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(icon == "heart.fill" ? Theme.favorite.opacity(0.9) : Theme.textTertiary)
                        .frame(width: 12)
                }
                Text(title)
                    .font(.system(size: Theme.TextSize.row, weight: selected || hovering ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: Theme.TextSize.captionPlus, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .foregroundStyle(selected || hovering ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.Space.mdPlus)
            .padding(.vertical, Theme.Space.xsPlus)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .fill(selected ? Theme.fillHover
                          : (hovering ? Theme.fillControl : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(count > 0 ? "\(title), \(count)" : title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

private struct SidebarIconButton: View {
    let systemName: String
    var pointSize: CGFloat = 9.5
    var width: CGFloat = 18
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: pointSize, weight: .semibold))
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textTertiary)
                .frame(width: width, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.xsPlus, style: .continuous)
                        .fill(hovering ? Theme.fillHover : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Top bar

private struct TopBarView: View {
    @EnvironmentObject private var state: AppState
    @FocusState private var searchFocused: Bool
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false
    @AppStorage("livePreviewAutoplay") private var livePreviewAutoplay = true
    /// Raw keystrokes stay in this leaf view. Writing every character into
    /// `AppState.searchText` broadcast `objectWillChange` to the whole app —
    /// sidebar, live guide and every visible card rebuilt before the debounce
    /// could even filter anything.
    @State private var searchDraft = ""
    @State private var searchCommitTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: Theme.Space.xl) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { sidebarCollapsed.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: Theme.TextSize.body, weight: .semibold))
                    .foregroundStyle(sidebarCollapsed ? Theme.textTertiary : Theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .themeGlass(.control, shape: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(sidebarCollapsed ? "Show sidebar" : "Hide sidebar")
            .accessibilityLabel(sidebarCollapsed ? "Show sidebar" : "Hide sidebar")

            if state.detailTarget != nil || state.personTarget != nil {
                Button {
                    state.closeDetailPage()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: Theme.TextSize.body, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 28, height: 28)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Back to browsing")
                .accessibilityLabel("Back to browsing")
            } else if state.section != .live, state.browsingTitle(for: state.section) != nil {
                Button {
                    state.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: Theme.TextSize.body, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 28, height: 28)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Back to categories")
                .accessibilityLabel("Back to categories")
            }

            VStack(alignment: .leading, spacing: Theme.Space.tinyPlus) {
                Text(topBarTitle)
                    .font(.system(size: Theme.TextSize.display, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(topBarSubtitle)
                    .font(.system(size: Theme.TextSize.body))
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            if let lookup = state.metadataLookup {
                HStack(spacing: Theme.Space.sm) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Genres \(lookup.done)/\(lookup.total)")
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                }
                .help("Reading genres and release years from your provider. Rows fill in as they arrive.")
            }

            if state.isBrowsingCollections,
               let build = state.collectionBuild,
               !build.isComplete {
                HStack(spacing: Theme.Space.sm) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Collections \(build.done)/\(build.total)")
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                }
                .help("Matching your movies against TMDb. Cached matches are reused, so this only runs once per title.")
            }

            if state.section == .movies,
               let build = state.castBuild,
               !build.isComplete {
                HStack(spacing: Theme.Space.sm) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Cast \(build.done)/\(build.total)")
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                }
                .help("Reading cast lists so actor names become searchable. Cached results are reused.")
            }

            if state.isViewingCollectionDetail,
               let collectionID = state.viewedCollectionID,
               !state.collectionQueue(for: collectionID).isEmpty {
                Button {
                    state.playCollection(collectionID)
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "play.fill")
                            .font(.system(size: Theme.TextSize.caption, weight: .bold))
                        Text("Play All")
                            .font(.system(size: Theme.TextSize.body, weight: .semibold))
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, Theme.Space.lg)
                    .padding(.vertical, Theme.Space.xsPlus)
                    .background(Theme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Play every movie in this collection, in release order")
                .accessibilityLabel("Play all movies in this collection")
            }

            if canSort {
                sortMenu
            }

            searchField

            Button {
                state.commandPalettePresented = true
            } label: {
                Image(systemName: "command")
                    .font(.system(size: Theme.TextSize.control, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 30, height: 26)
                    .themeGlass(.control, shape: RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Commands (⌘K)")
            .accessibilityLabel("Commands")

            Button {
                state.reloadCurrentSection()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: Theme.TextSize.control, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 30, height: 26)
                    .themeGlass(.control, shape: RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Reload this section")
            .accessibilityLabel("Reload this section")

            accountMenu
        }
        .padding(.horizontal, Theme.Space.xxxlPlus)
        .padding(.vertical, Theme.Space.xlPlus)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(Color.white.opacity(0.035))
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.08), .clear],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
            }
            .ignoresSafeArea(edges: .top)
        }
        // ⌘F is now registered in the Playback menu. Both it and the command
        // palette request focus through `focusSearchRequest`. The async hop
        // lets the palette leave the hierarchy before search claims focus.
        .onChange(of: state.focusSearchRequest) { _ in
            DispatchQueue.main.async { searchFocused = true }
        }
    }

    private var canSort: Bool {
        state.supportsSorting(state.section)
            && !(state.isCategoryOverview(state.section) && searchDraft.isEmpty)
    }

    private var sortMenu: some View {
        let current = state.sortOrder(for: state.section)
        return DropdownMenu { hovering, open in
            HStack(spacing: Theme.Space.xsPlus) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                Text(current.chipTitle)
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: Theme.TextSize.micro, weight: .bold))
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .foregroundStyle(
                current == .provider
                    ? (hovering || open ? Theme.textPrimary : Theme.textSecondary)
                    : Theme.accentSoft
            )
            .padding(.horizontal, Theme.Space.mdPlus)
            .frame(height: 26)
            .themeGlass(.control, shape: RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                    .stroke(hovering || open ? Theme.Cinematic.focusStroke : .clear, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        } content: { close in
            VStack(alignment: .leading, spacing: 0) {
                sortOption(.provider, close: close)
                DropdownSeparator()
                sortOption(.nameAscending, close: close)
                sortOption(.nameDescending, close: close)
                DropdownSeparator()
                sortOption(.ratingDescending, close: close)
                sortOption(.ratingAscending, close: close)
                DropdownSeparator()
                sortOption(.yearDescending, close: close)
                sortOption(.yearAscending, close: close)
                DropdownSeparator()
                sortOption(.recentlyAdded, close: close)
            }
            .frame(width: 190, alignment: .leading)
        }
        .fixedSize()
        .help("Sort \(state.section.title.lowercased())")
        .accessibilityLabel("Sort by \(current.title)")
    }

    private func sortOption(_ order: SortOrder, close: @escaping () -> Void) -> some View {
        DropdownRow(
            title: order.title,
            selected: state.sortOrder(for: state.section) == order
        ) {
            close()
            state.setSort(order, for: state.section)
        }
    }

    private var subtitle: String {
        if state.section == .live {
            let count = state.liveChannels().count
            if !state.activeSearchQuery.isEmpty {
                return "\(count) result\(count == 1 ? "" : "s")"
            }
            return "\(count) channel\(count == 1 ? "" : "s") · click the preview to watch"
        }

        if state.section == .movies, case .collections = state.selection(for: .movies) {
            let count = state.filteredCollections().count
            if !state.activeSearchQuery.isEmpty {
                return "\(count) collection result\(count == 1 ? "" : "s")"
            }
            return "\(count) collection\(count == 1 ? "" : "s") · sequels and trilogies"
        }

        if !state.activeSearchQuery.isEmpty {
            let count = state.items(for: state.section).count
            return "\(count) result\(count == 1 ? "" : "s")"
        }

        switch state.selection(for: state.section) {
        case .favorites, .continueWatching, .suggested, .genre:
            let count = state.items(for: state.section).count
            return "\(count) item\(count == 1 ? "" : "s")"
        default:
            break
        }

        if state.isCategoryOverview(state.section) {
            let folders = state.categoryList(for: state.section).count
            let total = state.itemCount(for: state.section)
            if folders > 0 {
                return "\(folders) folder\(folders == 1 ? "" : "s") · \(total) item\(total == 1 ? "" : "s")"
            }
            return "\(total) item\(total == 1 ? "" : "s")"
        }

        let count = state.items(for: state.section).count
        let total = state.itemCount(for: state.section)
        var text = "\(count) item\(count == 1 ? "" : "s")"
        if count != total {
            text += " of \(total)"
        }
        return text
    }

    private var topBarTitle: String {
        if let person = state.personTarget { return person.name }
        if let detail = state.detailTarget,
           let item = state.catalogItem(kind: detail.kind, id: detail.itemID) {
            return item.title
        }
        return state.browsingTitle(for: state.section) ?? state.section.title
    }

    private var topBarSubtitle: String {
        if state.personTarget != nil { return "Cast" }
        if let detail = state.detailTarget {
            return detail.kind == .series ? "Series details" : "Movie details"
        }
        return subtitle
    }

    private var searchPlaceholder: String {
        if state.detailTarget != nil || state.personTarget != nil {
            return "Search \(state.section.shortTitle.lowercased()) or actors"
        }
        if state.section == .movies, case .collections = state.selection(for: .movies) {
            return "Search collections"
        }
        if state.section == .movies || state.section == .series {
            return "Search \(state.section.shortTitle.lowercased()) or actors"
        }
        return "Search \(state.section.shortTitle.lowercased())"
    }

    private var searchField: some View {
        HStack(spacing: Theme.Space.smPlus) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.TextSize.body, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)

            TextField(searchPlaceholder, text: $searchDraft)
                .textFieldStyle(.plain)
                .font(.system(size: Theme.TextSize.control))
                .foregroundStyle(Theme.textPrimary)
                .focused($searchFocused)
                .onSubmit {
                    searchFocused = false
                    searchCommitTask?.cancel()
                    state.commitSearch(searchDraft)
                }
                .onChange(of: searchDraft) { text in
                    searchCommitTask?.cancel()
                    searchCommitTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 180_000_000)
                        guard !Task.isCancelled else { return }
                        state.commitSearch(text)
                    }
                }
                // Clearing from a card's empty state or a source switch must
                // also empty the field, not just the committed query.
                .onChange(of: state.searchText) { text in
                    if text.isEmpty && !searchDraft.isEmpty {
                        searchCommitTask?.cancel()
                        searchDraft = ""
                    }
                }

            if !searchDraft.isEmpty {
                Button {
                    searchCommitTask?.cancel()
                    searchDraft = ""
                    state.commitSearch("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Theme.TextSize.body))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Theme.Space.mdPlus)
        .padding(.vertical, Theme.Space.smPlus)
        .frame(width: 230)
        .themeGlass(.control, shape: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }

    private var accountMenu: some View {
        DropdownMenu { hovering, open in
            Image(systemName: "person.crop.circle")
                .font(.system(size: Theme.TextSize.titleLarge, weight: .regular))
                .foregroundStyle(hovering || open ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(hovering || open ? Theme.fillSelected : .clear)
                )
                .contentShape(Circle())
        } content: { close in
            VStack(alignment: .leading, spacing: 0) {
                if let session = state.session {
                    DropdownHeader(
                        title: session.username,
                        detail: session.sourceKind == .m3u
                            ? "M3U source · \(session.host)"
                                + (catalogStatus.isEmpty ? "" : "\nLists: \(catalogStatus)")
                            : "Expires \(session.expiry) · \(session.activeConnections)/\(session.maxConnections) connections"
                                + (catalogStatus.isEmpty ? "" : "\nLists: \(catalogStatus)")
                    )
                    DropdownSeparator()
                }
                DropdownRow(title: "Switch Sources…", icon: "network") {
                    close()
                    state.openSources()
                }
                DropdownRow(
                    title: state.hasTMDbKey ? "Movie Collections…" : "Movie Collections (TMDb)…",
                    icon: "rectangle.stack.fill"
                ) {
                    close()
                    if state.hasTMDbKey {
                        state.showCollections()
                    } else {
                        state.openSources(tab: .tmdb)
                    }
                }
                DropdownRow(title: "Manage Categories…", icon: "slider.horizontal.3") {
                    close()
                    state.categorySettingsSection = state.section
                }
                DropdownRow(title: "Reload Section", icon: "arrow.clockwise") {
                    close()
                    state.reloadCurrentSection()
                }
                DropdownSeparator()
                DropdownToggleRow(title: "Sign in automatically", isOn: $state.staySignedIn)
                DropdownToggleRow(title: "Auto-play live preview", isOn: $livePreviewAutoplay)
                DropdownSeparator()
                DropdownRow(
                    title: "Sign Out",
                    icon: "rectangle.portrait.and.arrow.right",
                    destructive: true
                ) {
                    close()
                    state.logout()
                }
            }
            .frame(width: 290, alignment: .leading)
        }
        .fixedSize()
        .help("Account")
        .accessibilityLabel("Account")
    }

    /// "Live 2 h ago · Movies 1 d ago" — which listings are stored on disk and
    /// how old they are, so a stale grid is never a mystery.
    private var catalogStatus: String {
        AppState.Section.allCases.compactMap { section -> String? in
            guard let date = state.catalogUpdatedAt[section] else { return nil }
            return "\(section.shortTitle) \(Self.ageLabel(date))"
        }
        .joined(separator: " · ")
    }

    private static func ageLabel(_ date: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 90 { return "just now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = Int(seconds / 3600)
        if hours < 24 { return "\(hours) h ago" }
        return "\(hours / 24) d ago"
    }
}

// MARK: - Content

private enum JumpToTopScroll {
    static let topAnchorID = "catalog-top"
}

/// Vertical scroll container for the catalogue panes. The floating button is
/// deliberately outside the scroll view so it stays pinned while artwork
/// moves underneath it. It stays visible so it is easy to discover.
struct JumpToTopScrollView<Content: View>: View {
    private let content: () -> Content
    /// Card to bring back into view when this pane is rebuilt (for example
    /// after returning from a collection detail). A nil anchor scrolls only
    /// when the card is off screen, so an already-visible position is kept.
    private let restoreAnchorID: String?

    init(restoreAnchorID: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.restoreAnchorID = restoreAnchorID
        self.content = content
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: Theme.Space.hairline)
                        .id(JumpToTopScroll.topAnchorID)

                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear {
                guard let id = restoreAnchorID else { return }
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(id, anchor: nil)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                jumpToTopButton {
                    withAnimation(.easeOut(duration: 0.24)) {
                        proxy.scrollTo(JumpToTopScroll.topAnchorID, anchor: .top)
                    }
                }
            }
        }
    }

    private func jumpToTopButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "arrow.up")
                .font(.system(size: Theme.TextSize.control, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 38, height: 38)
                .background(Theme.surfaceRaised.opacity(0.92), in: Circle())
                .overlay(
                    Circle()
                        .stroke(Theme.overlayEmphasis, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help("Scroll to top")
        .accessibilityLabel("Scroll to top")
        .padding(.trailing, Theme.Space.xxlPlus)
        .padding(.bottom, Theme.Space.xxlPlus)
        .themeShadow(.floating)
    }
}

private struct CatalogContentView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    private var columns: [GridItem] {
        if state.section == .live {
            return [GridItem(.adaptive(minimum: 200, maximum: 340), spacing: Theme.Space.xxlPlus)]
        }
        return [GridItem(.adaptive(minimum: 148, maximum: 220), spacing: Theme.Space.xxlPlus)]
    }

    /// Sections open on a recommendation feed, until a folder is entered.
    /// Live is excluded: its pane is the preview browser instead.
    private var showsRecommendations: Bool {
        state.section != .live
            && state.isCategoryOverview(state.section)
            && state.searchText.isEmpty
            && state.hasFolders(state.section)
    }

    private var showsInlineDetail: Bool { state.detailTarget != nil || state.personTarget != nil }

    private var items: [CatalogItem] {
        state.items(for: state.section)
    }

    private var unit: String {
        state.section == .live ? "channel" : "title"
    }

    var body: some View {
        ZStack {
            if let person = state.personTarget {
                PersonDetailPage(target: person)
            } else if let detail = state.detailTarget {
                InlineDetailPage(target: detail)
            } else if state.section == .live {
                LiveBrowserView()
            } else if state.section == .movies, case .collections = state.selection(for: .movies) {
                CollectionsView()
            } else if showsRecommendations {
                RecommendationFeed()
            } else {
                itemArea
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .task(id: state.movieMetadataTrigger) {
            state.startMovieMetadataRefresh()
        }
        .task(id: state.collectionRefreshTrigger) {
            state.startCollectionsRefresh()
        }
        .task(id: state.castRefreshTrigger) {
            state.startCastRefresh()
        }
    }

    // MARK: Items

    @ViewBuilder
    private var itemArea: some View {
        if items.isEmpty {
            if let error = state.error(for: state.section) {
                StateView(
                    icon: "wifi.exclamationmark",
                    title: "Couldn't load \(state.section.title)",
                    message: error,
                    actionTitle: "Try Again"
                ) {
                    state.reloadCurrentSection()
                }
            } else if state.isLoading(state.section) {
                StateView(
                    icon: nil,
                    title: "Loading \(state.section.title)…",
                    message: "Fetching categories and streams from your provider.",
                    spinner: true
                )
            } else if !state.searchText.isEmpty {
                StateView(
                    icon: "magnifyingglass",
                    title: "No matches",
                    message: "Nothing in this section matches “\(state.searchText)”.",
                    actionTitle: "Clear Search"
                ) {
                    state.searchText = ""
                }
            } else if state.selection(for: state.section) == .favorites {
                StateView(
                    icon: "heart",
                    title: "No favorites yet",
                    message: "Hover any channel, movie or series and click the heart to keep it here.",
                    actionTitle: "Browse \(state.section.title)"
                ) {
                    state.showAllItems()
                }
            } else if state.selection(for: state.section) == .continueWatching {
                StateView(
                    icon: "play.circle",
                    title: "Nothing in progress",
                    message: "Start a movie or episode and you can pick it up from here.",
                    actionTitle: "Browse \(state.section.title)"
                ) {
                    state.showAllItems()
                }
            } else if state.selection(for: state.section) == .suggested {
                StateView(
                    icon: "sparkles",
                    title: "Nothing to suggest yet",
                    message: "Favorite or finish a few \(state.section.shortTitle.lowercased()) and picks from the same genres show up here.",
                    actionTitle: "Back to \(state.section.title)"
                ) {
                    state.backToCategories()
                }
            } else if case .genre = state.selection(for: state.section) {
                StateView(
                    icon: "sparkles",
                    title: "No titles in this genre yet",
                    message: "Genre details are still being read from your provider. Check back once the rows fill in.",
                    actionTitle: "Back to \(state.section.title)"
                ) {
                    state.backToCategories()
                }
            } else if state.section == .movies, case .collection = state.selection(for: .movies) {
                StateView(
                    icon: "rectangle.stack",
                    title: "No movies in this collection",
                    message: "None of your provider's movies matched this TMDb collection.",
                    actionTitle: "Back to Collections"
                ) {
                    state.showCollections()
                }
            } else if let title = state.browsingTitle(for: state.section) {
                StateView(
                    icon: "tray",
                    title: "\(title) is empty",
                    message: "Your provider returned no \(unit)s in this folder.",
                    actionTitle: "Back to \(state.section.title)"
                ) {
                    state.backToCategories()
                }
            } else {
                StateView(
                    icon: "tray",
                    title: "Nothing here yet",
                    message: "Your provider returned no \(state.section.shortTitle.lowercased()).",
                    actionTitle: "Reload"
                ) {
                    state.reloadCurrentSection()
                }
            }
        } else {
            JumpToTopScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.xxlPlus) {
                    ForEach(items) { item in
                        let canRemove = state.selection(for: state.section) == .continueWatching
                        if state.section == .live {
                            Button {
                                state.activate(item)
                            } label: {
                                LiveCard(item: item, cacheScope: state.artworkCacheScope)
                            }
                            .buttonStyle(.plain)
                        } else {
                            // A plain tap gesture instead of a Button wrapper: the
                            // heart and ✕ controls live inside the card, and nested
                            // buttons inside a Button label never receive clicks.
                            PosterCard(
                                item: item,
                                yearBadge: state.isViewingCollectionDetail ? item.year : nil,
                                cacheScope: state.artworkCacheScope,
                                onRemoveFromResume: canRemove ? { removeFromResume(item) } : nil,
                                onShowInfo: canRemove ? nil : { state.showInfo(for: item) },
                                onOpen: { state.activate(item) },
                                showsFavoriteButton: !canRemove,
                                genreKeys: canRemove ? [] : state.genres(for: item, in: state.section)
                            )
                            .accessibilityElement(children: .contain)
                            .contextMenu {
                                if canRemove {
                                    Button("Remove from Continue Watching", role: .destructive) {
                                        removeFromResume(item)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(Theme.Space.xxxlPlus)
            }
        }
    }

    private func removeFromResume(_ item: CatalogItem) {
        library.removeResume(id: "\(item.kind.rawValue):\(item.id)")
    }
}

private struct RecommendationFeed: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        // These were recomputed for the empty-state check, the row condition
        // and the row content on every invalidation, including every favorite
        // toggle and metadata batch.
        let resume = resumeItems
        let recommended = picks
        let categories = state.categoryList(for: state.section)
        JumpToTopScrollView {
            if resume.isEmpty && recommended.isEmpty && categories.isEmpty {
                StateView(
                    icon: "line.3.horizontal.decrease.circle",
                    title: "All categories are hidden",
                    message: "Choose which \(state.section.shortTitle.lowercased()) folders you want to see.",
                    actionTitle: "Manage Categories"
                ) {
                    state.categorySettingsSection = state.section
                }
                .padding(.top, Theme.Space.huge)
            } else {
                LazyVStack(alignment: .leading, spacing: Theme.Space.jumboPlus) {
                    // The For You shelf is the hero: a full-bleed carousel at
                    // the very top, before Continue Watching and the genres.
                    // The sidebar entry still opens the whole shortlist.
                    if !recommended.isEmpty {
                        ForYouHero(items: Array(recommended.prefix(8)))
                    }

                    if !resume.isEmpty {
                        RecommendationRow(
                            title: "Continue Watching",
                            subtitle: nil,
                            items: resume,
                            onSeeAll: { state.showContinueWatching() }
                        )
                    }

                    // Genres come from the panel's own metadata: the series
                    // listing carries them directly, movies use a cached
                    // get_vod_info pass. Hidden folders are already excluded.
                    ForEach(state.genres(for: state.section)) { genre in
                        RecommendationRow(
                            title: genre.name,
                            subtitle: "\(genre.count) titles",
                            items: state.items(inGenre: genre.id, for: state.section),
                            onSeeAll: { state.showGenre(genre.id) }
                        )
                    }

                    ForEach(categories) { category in
                        GenreRecommendationRow(category: category)
                    }
                }
                .padding(.top, recommended.isEmpty ? Theme.Space.xxxlPlus : 0)
                .padding(.bottom, Theme.Space.xxxlPlus)
            }
        }
    }

    private var resumeItems: [CatalogItem] {
        library.resumeEntries(for: state.section)
            .map(\.catalogItem)
            .filter { state.isItemVisible($0, in: state.section) }
    }

    private var picks: [CatalogItem] {
        state.suggestions(for: state.section)
    }
}

/// A single genre row. The catalog is filtered lazily so opening a section with
/// many folders does not build every row up front.
private struct GenreRecommendationRow: View {
    @EnvironmentObject private var state: AppState

    let category: Category

    var body: some View {
        RecommendationRow(
            title: category.name,
            subtitle: "\(state.categoryCount(for: category.id, in: state.section)) titles",
            items: state.items(inCategory: category.id, for: state.section),
            onSeeAll: { state.openCategory(category.id) }
        )
    }
}

private struct RecommendationRow: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    let title: String
    let subtitle: String?
    let items: [CatalogItem]
    var onSeeAll: (() -> Void)? = nil

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.md) {
                    Text(title)
                        .font(.system(size: Theme.TextSize.displayWide, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)

                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: Theme.TextSize.control))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if let onSeeAll {
                        Button(action: onSeeAll) {
                            HStack(spacing: Theme.Space.tinyPlus) {
                                Text("See All")
                                Image(systemName: "chevron.right")
                                    .font(.system(size: Theme.TextSize.micro, weight: .bold))
                            }
                            .font(.system(size: Theme.TextSize.metaPlus, weight: .medium))
                            .foregroundStyle(Theme.accentSoft)
                            .padding(.horizontal, Theme.Space.md)
                            .padding(.vertical, Theme.Space.xs)
                            .background(Theme.fillCapsule, in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.Space.xxxlPlus)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Theme.Space.jumbo) {
                        ForEach(items) { item in
                            let isContinueWatching = title == "Continue Watching"
                            PosterCard(
                                item: item,
                                cacheScope: state.artworkCacheScope,
                                onRemoveFromResume: isContinueWatching ? { library.removeResume(id: ResumeEntry.key(kind: item.kind, itemID: item.id)) } : nil,
                                onShowInfo: isContinueWatching ? nil : { state.showInfo(for: item) },
                                onOpen: { state.activate(item) },
                                showsFavoriteButton: !isContinueWatching,
                                genreKeys: isContinueWatching ? [] : state.genres(for: item, in: state.section)
                            )
                            .frame(width: 148)
                        }
                    }
                    // The hover scale and shadow are drawn outside the card's
                    // layout bounds; without vertical room the horizontal
                    // scroll view clips the top of every poster.
                    .padding(.horizontal, Theme.Space.xxxlPlus)
                    .padding(.vertical, Theme.Space.xxlPlus)
                }
            }
        }
    }
}

// MARK: - Cards

private struct PosterCard: View {
    let item: CatalogItem
    /// Collection cards show the TMDb release year instead of the provider
    /// rating, so a series can be read in playback order at a glance.
    var yearBadge: Int? = nil
    /// Passed explicitly so a grid of cards does not observe all of AppState.
    var cacheScope: String = ""
    /// Set only on Continue Watching cards: shows a ✕ to drop the entry.
    var onRemoveFromResume: (() -> Void)? = nil
    /// Opens the details sheet so the metadata can be read before playing.
    var onShowInfo: (() -> Void)? = nil
    /// Plays the title. Only the centred play control uses this; the rest of
    /// the card opens details so a stray click never starts a stream.
    var onOpen: (() -> Void)? = nil
    var showsFavoriteButton = true
    /// Stable genre buckets, already resolved by the catalog. A series listing
    /// carries the raw genre in `subtitle`; showing it as icons keeps the poster
    /// from turning into a row of competing text tags.
    var genreKeys: [String] = []
    @EnvironmentObject private var library: LibraryStore
    @State private var hover = false

    private var badgeText: String? {
        // Continue Watching stays clean: the title under the poster already
        // identifies the entry, so the "Up Next · S1E6" shelf text (and the
        // provider subtitle on movies) is noise inside the artwork.
        guard onRemoveFromResume == nil else { return nil }
        if let yearBadge { return String(yearBadge) }
        // Genres are rendered as icon badges for series. Only fall back to the
        // raw subtitle when there is no mapped genre icon to show.
        if item.kind == .series, !genreKeys.isEmpty { return nil }
        // Movie listings put the provider rating in `subtitle` ("7.532000");
        // show one whole number, matching the rounded star rating in details.
        if let rating = RatingText.whole(item.subtitle) { return rating }
        guard let subtitle = item.subtitle, !subtitle.isEmpty, subtitle != "0" else { return nil }
        return subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.smPlus) {
            ZStack(alignment: .topTrailing) {
                poster
                trailingOverlay
            }

            Text(item.title)
                .font(.system(size: Theme.TextSize.row, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { onShowInfo?() ?? onOpen?() }
        }
        .onHover { hover = $0 }
        .help(yearBadge.map { "\(item.title) (\($0))" } ?? item.title)
    }

    private var poster: some View {
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Theme.Cinematic.tile)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    RemoteImage(url: item.image, contentMode: .fill, cacheScope: cacheScope)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                .themeArtworkScrim(.card)
                .overlay(alignment: .topLeading) {
                    if library.isWatched(item) && onRemoveFromResume == nil {
                        PosterWatchedBadge()
                            .padding(Theme.Space.sm)
                    }
                }
                .overlay(alignment: .bottom) {
                    ProgressBar(progress: item.progress)
                }
                .overlay(alignment: .center) {
                    Button { onOpen?() } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: Theme.TextSize.displayCompact, weight: .bold))
                            .foregroundStyle(Theme.Cinematic.textOnArtwork)
                            .padding(Theme.Space.xl)
                            .themeGlass(.control, shape: Circle())
                    }
                    .buttonStyle(.plain)
                    .opacity(hover ? 1 : 0)
                    .scaleEffect(hover ? 1 : 0.8)
                    .contentShape(Circle())
                    // Invisible when not hovered; do not swallow card taps.
                    .allowsHitTesting(hover)
                    .help("Play \(item.title)")
                    .accessibilityLabel("Play \(item.title)")
                }
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .stroke(hover ? Theme.Cinematic.focusStroke : Theme.stroke,
                                lineWidth: hover ? 2 : 1)
                )
                .shadow(
                    color: hover ? Theme.Shadow.focus.color : Theme.Shadow.cardRest.color,
                    radius: hover ? Theme.Shadow.focus.radius : Theme.Shadow.cardRest.radius,
                    y: hover ? Theme.Shadow.focus.y : Theme.Shadow.cardRest.y
                )
                .scaleEffect(hover ? Theme.Cinematic.focusScale : 1)
        .animation(.easeOut(duration: 0.15), value: hover)
        .contentShape(Rectangle())
        .onTapGesture { onShowInfo?() ?? onOpen?() }
    }

    private var trailingOverlay: some View {
        VStack(alignment: .trailing, spacing: Theme.Space.xs) {
            controls
            PosterStatusStack(
                badgeText: badgeText,
                genreKeys: genreKeys
            )
        }
        .padding(Theme.Space.sm)
    }

    private var controls: some View {
        VStack(alignment: .trailing, spacing: Theme.Space.xs) {
            if let onRemoveFromResume, hover {
                Button(action: onRemoveFromResume) {
                    Image(systemName: "xmark")
                        .font(.system(size: Theme.TextSize.caption, weight: .bold))
                        .foregroundStyle(Theme.Cinematic.textOnArtwork)
                        .frame(width: 22, height: 22)
                        .background(Theme.Cinematic.scrimControl, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Remove from Continue Watching")
                .accessibilityLabel("Remove from Continue Watching")
            }
            if let onShowInfo, hover {
                Button(action: onShowInfo) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        .foregroundStyle(Theme.Cinematic.textOnArtwork)
                        .frame(width: 22, height: 22)
                        .background(Theme.Cinematic.scrimControl, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Details")
                .accessibilityLabel("Details for \(item.title)")
            }
            if showsFavoriteButton {
                FavoriteButton(item: item, isFavorite: library.isFavorite(item), revealed: hover)
            }
        }
    }
}

private struct LiveCard: View {
    let item: CatalogItem
    var cacheScope: String = ""
    @EnvironmentObject private var library: LibraryStore
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.smPlus) {
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Theme.Cinematic.tileDeep)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    RemoteImage(url: item.image, contentMode: .fit, cacheScope: cacheScope)
                        .padding(Theme.Space.xxxl)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: Theme.Space.xs) {
                        Circle()
                            .fill(Theme.live)
                            .frame(width: 5, height: 5)
                        Text("LIVE")
                            .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                            .tracking(0.6)
                            .foregroundStyle(Theme.Cinematic.textOnArtwork)
                    }
                    .padding(.horizontal, Theme.Space.sm)
                    .padding(.vertical, Theme.Space.tinyPlus)
                    .themeGlass(.control, shape: Capsule())
                    .padding(Theme.Space.smPlus)
                }
                .overlay(alignment: .topTrailing) {
                    FavoriteButton(item: item, isFavorite: library.isFavorite(item), revealed: hover)
                        .padding(Theme.Space.smPlus)
                }
                .overlay(alignment: .center) {
                    Image(systemName: "play.fill")
                        .font(.system(size: Theme.TextSize.titleLarge, weight: .bold))
                        .foregroundStyle(Theme.Cinematic.textOnArtwork)
                        .padding(Theme.Space.lgPlus)
                        .themeGlass(.control, shape: Circle())
                        .opacity(hover ? 1 : 0)
                        .scaleEffect(hover ? 1 : 0.8)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .stroke(hover ? Theme.Cinematic.focusStroke : Theme.stroke,
                                lineWidth: hover ? 2 : 1)
                )
                .shadow(
                    color: hover ? Theme.Shadow.focus.color : Theme.Shadow.cardRest.color,
                    radius: hover ? Theme.Shadow.focus.radius : Theme.Shadow.cardRest.radius,
                    y: hover ? Theme.Shadow.focus.y : Theme.Shadow.cardRest.y
                )
                .scaleEffect(hover ? Theme.Cinematic.focusScale : 1)
                .animation(.easeOut(duration: 0.15), value: hover)

            Text(item.title)
                .font(.system(size: Theme.TextSize.row, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onHover { hover = $0 }
        .help(item.title)
    }
}

// MARK: - Card accessories

struct FavoriteButton: View {
    let item: CatalogItem
    /// Pass the known state from a view that already observes the store to
    /// avoid a second `@EnvironmentObject` observation per card.
    var isFavorite: Bool? = nil
    let revealed: Bool

    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let active = isFavorite ?? library.isFavorite(item)
        Button {
            library.toggleFavorite(item)
        } label: {
            Image(systemName: active ? "heart.fill" : "heart")
                .font(.system(size: Theme.TextSize.meta, weight: .bold))
                .foregroundStyle(active ? Theme.favorite : Theme.Cinematic.textOnArtwork)
                .frame(width: 21, height: 21)
                .background(Theme.Cinematic.scrimControl, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(revealed || active ? 1 : 0.45)
        .help(active ? "Remove from favorites" : "Add to favorites")
        .accessibilityLabel(active ? "Remove \(item.title) from favorites" : "Add \(item.title) to favorites")
    }
}

private struct ProgressBar: View {
    let progress: Double?

    var body: some View {
        if let progress, progress > 0.01 {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.progressTrack)
                    Capsule().fill(Theme.accent)
                        .frame(width: max(2, geo.size.width * min(progress, 1)))
                }
            }
            .frame(height: 3)
            .padding(.horizontal, Theme.Space.md)
            .padding(.bottom, Theme.Space.md)
            .accessibilityLabel("Playback progress")
            .accessibilityValue("\(Int(min(progress, 1) * 100)) percent")
        }
    }
}
