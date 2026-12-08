import SwiftUI

enum BrowserChrome {
    /// 32 pt title row on the traffic-light line plus the 52 pt control row.
    static let height: CGFloat = 84

    /// Movies/Series open on a hero. Only then can the catalogue run under the
    /// toolbar; every other pane starts below it.
    @MainActor
    static func showsHero(in state: AppState) -> Bool {
        state.detailTarget == nil
            && state.personTarget == nil
            && state.section != .live
            && state.isCategoryOverview(state.section)
            && state.searchText.isEmpty
            && state.hasFolders(state.section)
            && !state.suggestions(for: state.section).isEmpty
    }
}

/// Finder-style content toolbar. Compact height, plain glyph buttons, a quiet
/// title and a search pill on the trailing side. The sidebar owns the traffic
/// lights, so this row starts inside the content column.

struct BrowserToolbar: View {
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
        VStack(spacing: 0) {
            // The sidebar toggle sits on the traffic-light line. The 32 pt
            // strip matches the titlebar height, so the control row below
            // stays exactly where it was.
            HStack(spacing: Theme.Space.smPlus) {
                BrowserToolbarButton(
                    systemName: "sidebar.left",
                    help: sidebarCollapsed ? "Show sidebar" : "Hide sidebar",
                    // The titlebar overlay can swallow the outer edge of the
                    // strip. Give the button the full 32 pt height so the
                    // centre stays clickable like the traffic lights.
                    hitHeight: 32
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) { sidebarCollapsed.toggle() }
                }

                Spacer(minLength: 0)
            }
            .padding(.leading, toolbarLeadingInset)
            .padding(.trailing, Theme.Space.xxlPlus)
            .frame(maxWidth: .infinity)
            .frame(height: 32)

            HStack(spacing: Theme.Space.smPlus) {
                if state.detailTarget != nil || state.personTarget != nil {
                    BrowserToolbarButton(systemName: "chevron.left", help: "Back to browsing") {
                        state.closeDetailPage()
                    }
                } else if state.section != .live, state.browsingTitle(for: state.section) != nil {
                    BrowserToolbarButton(systemName: "chevron.left", help: "Back to categories") {
                        state.goBack()
                    }
                }

                // Library name stays on the search row, even while a detail
                // page is open. It names the current library instead of the
                // title being browsed.
                Text(topBarTitle)
                    .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(topBarSubtitle)

                Spacer(minLength: Theme.Space.xs)

                progressIndicators

                if state.isViewingCollectionDetail,
                   let collectionID = state.viewedCollectionID,
                   !state.collectionQueue(for: collectionID).isEmpty {
                    Button {
                        state.playCollection(collectionID)
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            Image(systemName: "play.fill")
                                .font(.system(size: Theme.TextSize.micro, weight: .bold))
                            Text("Play All")
                                .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        }
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, Theme.Space.md)
                        .frame(height: 26)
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

                overflowMenu

                accountMenu
            }
            .padding(.leading, Theme.Space.xxlPlus)
            .padding(.trailing, Theme.Space.xxlPlus)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
        }
        .background {
            Group {
                if showsHeroUnderChrome {
                    // Artwork runs edge-to-edge under this chrome. The gradient
                    // keeps title/controls legible and blends into the hero.
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.58),
                            Color.black.opacity(0.22),
                            .clear,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    // Non-hero panes use the same translucent chrome so the
                    // floating sidebar never sits on a mismatched block.
                    ZStack {
                        Theme.browserSurface.opacity(0.92)
                        Rectangle().fill(.ultraThinMaterial).opacity(0.35)
                        LinearGradient(
                            colors: [Color.white.opacity(0.03), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(showsHeroUnderChrome ? 0.05 : 0.08))
                .frame(height: 0.5)
        }
        // ⌘F is registered in the Playback menu. Both it and the command
        // palette request focus through `focusSearchRequest`. The async hop
        // lets the palette leave the hierarchy before search claims focus.
        .onChange(of: state.focusSearchRequest) { _ in
            DispatchQueue.main.async { searchFocused = true }
        }
    }

    private var showsHeroUnderChrome: Bool {
        BrowserChrome.showsHero(in: state)
    }

    /// Collapsed sidebar leaves traffic lights over the top strip. Only the
    /// titlebar row needs the extra inset; the control row sits below the
    /// lights and keeps the normal content inset.
    private var toolbarLeadingInset: CGFloat {
        if sidebarCollapsed { return 78 }
        return Theme.Space.xxlPlus
    }

    @ViewBuilder
    private var progressIndicators: some View {
        if let lookup = state.metadataLookup {
            toolbarStatus("Genres \(lookup.done)/\(lookup.total)")
                .help("Reading genres and release years from your provider. Rows fill in as they arrive.")
        }

        if state.isBrowsingCollections,
           let build = state.collectionBuild,
           !build.isComplete {
            toolbarStatus("Collections \(build.done)/\(build.total)")
                .help("Matching your movies against TMDb. Cached matches are reused, so this only runs once per title.")
        }

        if state.section == .movies,
           let build = state.castBuild,
           !build.isComplete {
            toolbarStatus("Cast \(build.done)/\(build.total)")
                .help("Reading cast lists so actor names become searchable. Cached results are reused.")
        }
    }

    private func toolbarStatus(_ text: String) -> some View {
        HStack(spacing: Theme.Space.xsPlus) {
            ProgressView()
                .controlSize(.mini)
            Text(text)
                .font(.system(size: Theme.TextSize.caption, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .fixedSize()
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
                    .font(.system(size: Theme.TextSize.micro, weight: .semibold))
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
            .padding(.horizontal, Theme.Space.md)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .fill(hovering || open ? Theme.fillHoverQuiet : Theme.fillControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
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

    private var overflowMenu: some View {
        DropdownMenu { hovering, open in
            Image(systemName: "ellipsis")
                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                .foregroundStyle(hovering || open ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .fill(hovering || open ? Theme.fillHoverQuiet : .clear)
                )
                .contentShape(Rectangle())
        } content: { close in
            VStack(alignment: .leading, spacing: 0) {
                DropdownRow(title: "Commands…", icon: "command") {
                    close()
                    state.commandPalettePresented = true
                }
                DropdownRow(title: "Reload Section", icon: "arrow.clockwise") {
                    close()
                    state.reloadCurrentSection()
                }
            }
            .frame(width: 220, alignment: .leading)
        }
        .fixedSize()
        .help("More actions")
        .accessibilityLabel("More actions")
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
        // Name the library itself: Live TV, Movies or Series. Detail pages
        // keep the library name here; the item's own title is in the page.
        state.section.title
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
        HStack(spacing: Theme.Space.xsPlus) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.TextSize.body, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)

            TextField(searchPlaceholder, text: $searchDraft)
                .textFieldStyle(.plain)
                .font(.system(size: Theme.TextSize.body))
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
        .padding(.horizontal, Theme.Space.smPlus)
        .frame(width: 200, height: 28)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(Color.black.opacity(0.18))
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .stroke(searchFocused ? Theme.Cinematic.focusStroke : .clear, lineWidth: 0.5)
        )
    }

    private var accountMenu: some View {
        DropdownMenu { hovering, open in
            Image(systemName: "person.crop.circle")
                .font(.system(size: Theme.TextSize.titleLarge, weight: .regular))
                .foregroundStyle(hovering || open ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .fill(hovering || open ? Theme.fillHoverQuiet : .clear)
                )
                .contentShape(Rectangle())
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

struct BrowserToolbarButton: View {
    let systemName: String
    let help: String
    var hitHeight: CGFloat = 26
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .fill(hovering ? Theme.fillHoverQuiet : .clear)
                )
                .frame(width: 26, height: hitHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Content
