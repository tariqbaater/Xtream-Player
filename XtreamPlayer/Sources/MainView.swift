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
                        Divider().overlay(Theme.stroke)
                        CatalogContentView()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .sheet(item: $state.seriesTarget) { item in
            SeriesDetailView(item: item)
                .environmentObject(state)
        }
        .sheet(item: $state.infoTarget) { target in
            MediaInfoSheet(target: target)
                .environmentObject(state)
                .environmentObject(LibraryStore.shared)
        }
        .animation(.easeInOut(duration: 0.18), value: state.playerItem?.id)
    }
}

// MARK: - Sidebar

private struct SidebarView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
            accountCard
            sectionList
            categoriesHeader
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    libraryRows

                    Divider()
                        .overlay(Theme.stroke)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 7)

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
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            Divider().overlay(Theme.stroke)
            footer
        }
        .frame(width: 240)
        .background(Theme.surface)
    }

    private var brand: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.accentGradient)
                    .frame(width: 30, height: 30)
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
            Text("Xtream Player")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(red: 0.30, green: 0.85, blue: 0.50))
                    .frame(width: 6, height: 6)
                Text(state.session?.username ?? "—")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Text("expires \(state.session?.expiry ?? "—")")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textSecondary)
            Text(state.session?.host ?? "")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.surfaceRaised)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 16)
    }

    private var sectionList: some View {
        VStack(spacing: 2) {
            ForEach(AppState.Section.allCases) { section in
                sectionRow(section)
            }
        }
        .padding(.horizontal, 8)
    }

    private func sectionRow(_ section: AppState.Section) -> some View {
        let selected = state.section == section
        return Button {
            state.select(section)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: section.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
                Text(section.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                Spacer()
                if state.isLoading(section) {
                    ProgressView().controlSize(.mini)
                } else if state.itemCount(for: section) > 0 {
                    Text("\(state.itemCount(for: section))")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.10) : .clear)
            )
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.accentGradient)
                    .frame(width: 2.5, height: 14)
                    .opacity(selected ? 1 : 0)
                    .padding(.leading, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var categoriesHeader: some View {
        HStack {
            Text("CATEGORIES")
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            if state.isLoading(state.section) {
                Text("loading")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 7)
    }

    private var libraryRows: some View {
        VStack(alignment: .leading, spacing: 1) {
            selectionRow(
                title: "Favorites",
                icon: "star.fill",
                selection: .favorites,
                count: state.favoriteCount(for: state.section)
            ) {
                state.showFavorites()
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
        let selected = state.selection(for: state.section) == selection
        return Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 9))
                        .foregroundStyle(icon == "star.fill" ? Theme.accentSoft.opacity(0.9) : Theme.textTertiary)
                        .frame(width: 12)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.09) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                state.logout()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Sign out")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Text("v1.0")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

// MARK: - Top bar

private struct TopBarView: View {
    @EnvironmentObject private var state: AppState
    @FocusState private var searchFocused: Bool
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false
    @AppStorage("livePreviewAutoplay") private var livePreviewAutoplay = true

    var body: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { sidebarCollapsed.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(sidebarCollapsed ? Theme.textTertiary : Theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(Theme.surfaceRaised, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(sidebarCollapsed ? "Show sidebar" : "Hide sidebar")
            .accessibilityLabel(sidebarCollapsed ? "Show sidebar" : "Hide sidebar")

            if state.section != .live, state.browsingTitle(for: state.section) != nil {
                Button {
                    state.backToCategories()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(Theme.surfaceRaised, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Back to categories")
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(state.browsingTitle(for: state.section) ?? state.section.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            if let lookup = state.yearLookup {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Years \(lookup.done)/\(lookup.total)")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                }
                .help("Reading release years from your provider. Sorting settles as they arrive.")
            }

            if canSort {
                sortMenu
            }

            searchField

            Button {
                state.reloadCurrentSection()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 30, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Theme.surfaceRaised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Theme.stroke)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Reload this section")

            accountMenu
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .background(Theme.background)
        .background {
            // ⌘F focuses the search field (invisible, keyboard-only).
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var canSort: Bool {
        state.supportsSorting(state.section)
            && !(state.isCategoryOverview(state.section) && state.searchText.isEmpty)
    }

    private var sortMenu: some View {
        Menu {
            sortOption(.provider)
            Divider()
            sortOption(.nameAscending)
            sortOption(.nameDescending)
            Divider()
            sortOption(.ratingDescending)
            sortOption(.ratingAscending)
            Divider()
            sortOption(.yearDescending)
            sortOption(.yearAscending)
            Divider()
            sortOption(.recentlyAdded)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                Text(state.sortOrder(for: state.section).chipTitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(
                state.sortOrder(for: state.section) == .provider
                    ? Theme.textSecondary
                    : Theme.accentSoft
            )
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Theme.stroke)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sort \(state.section.title.lowercased())")
        .accessibilityLabel("Sort by \(state.sortOrder(for: state.section).title)")
    }

    private func sortOption(_ order: SortOrder) -> some View {
        Button {
            state.setSort(order, for: state.section)
        } label: {
            if state.sortOrder(for: state.section) == order {
                Label(order.title, systemImage: "checkmark")
            } else {
                Text(order.title)
            }
        }
    }

    private var subtitle: String {
        if state.section == .live {
            let count = state.liveChannels().count
            if !state.searchText.isEmpty {
                return "\(count) result\(count == 1 ? "" : "s")"
            }
            return "\(count) channel\(count == 1 ? "" : "s") · click the preview to watch"
        }

        if !state.searchText.isEmpty {
            let count = state.items(for: state.section).count
            return "\(count) result\(count == 1 ? "" : "s")"
        }

        switch state.selection(for: state.section) {
        case .favorites, .continueWatching, .suggested:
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

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)

            TextField("Search \(state.section.shortTitle.lowercased())", text: $state.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .focused($searchFocused)
                .onSubmit { searchFocused = false }

            if !state.searchText.isEmpty {
                Button {
                    state.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(width: 230)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.surfaceRaised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.stroke)
        )
    }

    private var accountMenu: some View {
        Menu {
            if let session = state.session {
                Text("\(session.username) — expires \(session.expiry)")
                Text("Connections: \(session.activeConnections) / \(session.maxConnections)")
                if !catalogStatus.isEmpty {
                    Text("Lists: \(catalogStatus)")
                }
                Divider()
            }
            Button("Reload Section") { state.reloadCurrentSection() }
            Toggle("Sign in automatically", isOn: $state.staySignedIn)
            Toggle("Auto-play live preview", isOn: $livePreviewAutoplay)
            Divider()
            Button("Sign Out") { state.logout() }
        } label: {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Theme.textSecondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Account")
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

private struct CatalogContentView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    private var columns: [GridItem] {
        if state.section == .live {
            return [GridItem(.adaptive(minimum: 200, maximum: 340), spacing: 16)]
        }
        return [GridItem(.adaptive(minimum: 148, maximum: 220), spacing: 16)]
    }

    private var folderColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 205, maximum: 330), spacing: 16)]
    }

    /// Sections open on their provider folders, until a folder is entered.
    /// Live is excluded: its pane is the preview browser instead.
    private var showsFolders: Bool {
        state.section != .live
            && state.isCategoryOverview(state.section)
            && state.searchText.isEmpty
            && !state.categoryList(for: state.section).isEmpty
    }

    private var items: [CatalogItem] {
        state.items(for: state.section)
    }

    private var unit: String {
        state.section == .live ? "channel" : "title"
    }

    var body: some View {
        ZStack {
            if state.section == .live {
                LiveBrowserView()
            } else if showsFolders {
                folderGrid
            } else {
                itemArea
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        // Year sorting needs `get_vod_info` per movie; the task restarts when
        // the listing, search or sort changes, and cancels when it does.
        .task(id: state.yearLookupTrigger) {
            await state.prepareMovieYears()
        }
    }

    // MARK: Provider folders

    private var folderGrid: some View {
        ScrollView {
            LazyVGrid(columns: folderColumns, alignment: .leading, spacing: 16) {
                Button {
                    state.showAllItems()
                } label: {
                    FolderCard(
                        title: "All \(state.section.shortTitle.lowercased())",
                        count: state.itemCount(for: state.section),
                        unit: unit,
                        symbol: "square.grid.2x2.fill",
                        colors: [Theme.surfaceRaised, Theme.surface]
                    )
                }
                .buttonStyle(.plain)

                if state.favoriteCount(for: state.section) > 0 {
                    Button {
                        state.showFavorites()
                    } label: {
                        FolderCard(
                            title: "Favorites",
                            count: state.favoriteCount(for: state.section),
                            unit: unit,
                            symbol: "star.fill",
                            colors: [
                                Color(red: 0.84, green: 0.63, blue: 0.14),
                                Color(red: 0.97, green: 0.82, blue: 0.31)
                            ]
                        )
                    }
                    .buttonStyle(.plain)
                }

                if state.section != .live, state.resumeCount(for: state.section) > 0 {
                    Button {
                        state.showContinueWatching()
                    } label: {
                        FolderCard(
                            title: "Continue Watching",
                            count: state.resumeCount(for: state.section),
                            unit: unit,
                            symbol: "play.circle.fill",
                            colors: [Theme.accent, Theme.accentSoft]
                        )
                    }
                    .buttonStyle(.plain)
                }

                if state.section != .live, state.suggestionCount(for: state.section) > 0 {
                    Button {
                        state.showSuggested()
                    } label: {
                        FolderCard(
                            title: "For You",
                            count: state.suggestionCount(for: state.section),
                            unit: unit,
                            symbol: "sparkles",
                            colors: [
                                Color(red: 0.38, green: 0.24, blue: 0.72),
                                Color(red: 0.60, green: 0.40, blue: 0.92)
                            ]
                        )
                    }
                    .buttonStyle(.plain)
                }

                ForEach(Array(state.categoryList(for: state.section).enumerated()), id: \.element.id) { index, category in
                    Button {
                        state.openCategory(category.id)
                    } label: {
                        FolderCard(
                            title: category.name,
                            count: state.categoryCount(for: category.id, in: state.section),
                            unit: unit,
                            symbol: "folder.fill",
                            colors: FolderCard.palette(for: category.name, offset: index)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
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
                    icon: "star",
                    title: "No favorites yet",
                    message: "Hover any channel, movie or series and click the star to keep it here.",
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
                    message: "Favorite a few \(state.section.shortTitle.lowercased()) and picks from those folders show up here.",
                    actionTitle: "Back to Folders"
                ) {
                    state.backToCategories()
                }
            } else if let title = state.browsingTitle(for: state.section) {
                StateView(
                    icon: "tray",
                    title: "\(title) is empty",
                    message: "Your provider returned no \(unit)s in this folder.",
                    actionTitle: "Back to Folders"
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
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(items) { item in
                        let canRemove = state.selection(for: state.section) == .continueWatching
                        if state.section == .live {
                            Button {
                                state.activate(item)
                            } label: {
                                LiveCard(item: item)
                            }
                            .buttonStyle(.plain)
                        } else {
                            // A plain tap gesture instead of a Button wrapper: the
                            // star and ✕ controls live inside the card, and nested
                            // buttons inside a Button label never receive clicks.
                            PosterCard(
                                item: item,
                                onRemoveFromResume: canRemove ? { removeFromResume(item) } : nil,
                                onShowInfo: { state.showInfo(for: item) },
                                onOpen: { state.activate(item) }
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
                .padding(20)
            }
        }
    }

    private func removeFromResume(_ item: CatalogItem) {
        library.removeResume(id: "\(item.kind.rawValue):\(item.id)")
    }
}

// MARK: - Folder card

private struct FolderCard: View {
    let title: String
    let count: Int
    let unit: String
    let symbol: String
    let colors: [Color]

    @State private var hover = false

    private static let palettes: [[Color]] = [
        [Color(red: 0.85, green: 0.25, blue: 0.24), Color(red: 0.96, green: 0.53, blue: 0.28)],
        [Color(red: 0.19, green: 0.40, blue: 0.84), Color(red: 0.33, green: 0.70, blue: 0.93)],
        [Color(red: 0.11, green: 0.57, blue: 0.43), Color(red: 0.36, green: 0.82, blue: 0.58)],
        [Color(red: 0.52, green: 0.27, blue: 0.74), Color(red: 0.81, green: 0.44, blue: 0.83)],
        [Color(red: 0.82, green: 0.49, blue: 0.10), Color(red: 0.97, green: 0.74, blue: 0.22)],
        [Color(red: 0.12, green: 0.50, blue: 0.61), Color(red: 0.32, green: 0.78, blue: 0.75)],
        [Color(red: 0.70, green: 0.26, blue: 0.42), Color(red: 0.93, green: 0.48, blue: 0.52)]
    ]

    static func palette(for name: String, offset: Int = 0) -> [Color] {
        let hash = name.unicodeScalars.reduce(0) { partial, scalar in
            (partial &* 31 &+ Int(scalar.value)) & 0xFFFFFF
        }
        return palettes[(hash &+ offset) % palettes.count]
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay(alignment: .trailing) {
                Image(systemName: symbol)
                    .font(.system(size: 68, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.14))
                    .offset(x: 26)
            }
            .overlay(alignment: .topLeading) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(12)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("\(count) \(unit)\(count == 1 ? "" : "s")")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(colors: [.black.opacity(0.45), .clear],
                                   startPoint: .bottom, endPoint: .top)
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(hover ? Color.white.opacity(0.55) : Color.white.opacity(0.10),
                            lineWidth: hover ? 1.5 : 1)
            )
            .shadow(color: .black.opacity(hover ? 0.4 : 0.18), radius: hover ? 12 : 5, y: hover ? 6 : 3)
            .scaleEffect(hover ? 1.015 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.15)) { hover = hovering }
            }
            .help("\(title) — \(count) \(unit)\(count == 1 ? "" : "s")")
    }
}

// MARK: - Cards

private struct PosterCard: View {
    let item: CatalogItem
    /// Set only on Continue Watching cards: shows a ✕ to drop the entry.
    var onRemoveFromResume: (() -> Void)? = nil
    /// Opens the details sheet so the metadata can be read before playing.
    var onShowInfo: (() -> Void)? = nil
    /// Plays the title. The poster is the tap target; the hover controls are
    /// siblings above it, so pressing ⓘ or ★ never also starts playback.
    var onOpen: (() -> Void)? = nil
    @EnvironmentObject private var library: LibraryStore
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                poster
                controls
                    .padding(6)
            }

            Text(item.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { onOpen?() }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { hover = hovering }
        }
        .help(item.title)
    }

    private var poster: some View {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.surfaceRaised)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    RemoteImage(url: item.image, contentMode: .fill)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if let subtitle = item.subtitle, !subtitle.isEmpty, subtitle != "0" {
                        Text(subtitle)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 4))
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottom) {
                    ProgressBar(progress: item.progress)
                }
                .overlay(alignment: .center) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.45), in: Circle())
                        .opacity(hover ? 1 : 0)
                        .scaleEffect(hover ? 1 : 0.8)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(hover ? Theme.accent.opacity(0.85) : Theme.stroke,
                                lineWidth: hover ? 1.5 : 1)
                )
                .shadow(color: .black.opacity(hover ? 0.5 : 0.2), radius: hover ? 12 : 5, y: hover ? 6 : 3)
                .scaleEffect(hover ? 1.015 : 1)
                .contentShape(Rectangle())
                .onTapGesture { onOpen?() }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            if let onRemoveFromResume, hover {
                Button(action: onRemoveFromResume) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.62), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Remove from Continue Watching")
                .accessibilityLabel("Remove from Continue Watching")
            }
            if let onShowInfo, hover {
                Button(action: onShowInfo) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.62), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Details")
                .accessibilityLabel("Details for \(item.title)")
            }
            FavoriteButton(item: item, revealed: hover || library.isFavorite(item))
        }
    }
}

private struct LiveCard: View {
    let item: CatalogItem
    @EnvironmentObject private var library: LibraryStore
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.surfaceRaised)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    RemoteImage(url: item.image, contentMode: .fit)
                        .padding(18)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 5, height: 5)
                        Text("LIVE")
                            .font(.system(size: 8.5, weight: .heavy))
                            .tracking(0.6)
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(7)
                }
                .overlay(alignment: .topTrailing) {
                    FavoriteButton(item: item, revealed: hover || library.isFavorite(item))
                        .padding(7)
                }
                .overlay(alignment: .center) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(11)
                        .background(.black.opacity(0.45), in: Circle())
                        .opacity(hover ? 1 : 0)
                        .scaleEffect(hover ? 1 : 0.8)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(hover ? Theme.accent.opacity(0.85) : Theme.stroke,
                                lineWidth: hover ? 1.5 : 1)
                )
                .shadow(color: .black.opacity(hover ? 0.5 : 0.2), radius: hover ? 12 : 5, y: hover ? 6 : 3)
                .scaleEffect(hover ? 1.015 : 1)

            Text(item.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { hover = hovering }
        }
        .help(item.title)
    }
}

// MARK: - Card accessories

struct FavoriteButton: View {
    let item: CatalogItem
    let revealed: Bool

    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let active = library.isFavorite(item)
        Button {
            library.toggleFavorite(item)
        } label: {
            Image(systemName: active ? "star.fill" : "star")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(active ? Color(red: 0.98, green: 0.82, blue: 0.31) : .white.opacity(0.95))
                .frame(width: 21, height: 21)
                .background(.black.opacity(0.55), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(revealed ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: revealed)
        .help(active ? "Remove from favorites" : "Add to favorites")
    }
}

private struct ProgressBar: View {
    let progress: Double?

    var body: some View {
        if let progress, progress > 0.01 {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule().fill(Theme.accent)
                        .frame(width: max(2, geo.size.width * min(progress, 1)))
                }
            }
            .frame(height: 3)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
    }
}
