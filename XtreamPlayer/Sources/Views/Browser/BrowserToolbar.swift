import AppKit
import SwiftUI

enum BrowserChrome {
    /// Height of the control row. Only panes that draw a hero put artwork
    /// under the chrome; every other pane starts directly at this row, with no
    /// empty window-controls strip above it.
    static let height: CGFloat = 52
    /// Window-controls strip used by the hero, which runs under the toolbar.
    static let heroStrip: CGFloat = 56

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
            && !state.heroPicks(for: state.section).isEmpty
    }
}

/// Finder-style content toolbar. Compact height, plain glyph buttons, a quiet
/// title and a search pill on the trailing side. Window controls (traffic
/// lights and sidebar toggle) float above the first strip from RootView.

struct BrowserToolbar: View {
    @EnvironmentObject private var state: AppState
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false
    @FocusState private var searchFocused: Bool
    /// Raw keystrokes stay in this leaf view. Writing every character into
    /// `AppState.searchText` broadcast `objectWillChange` to the whole app —
    /// sidebar, live guide and every visible card rebuilt before the debounce
    /// could even filter anything.
    @State private var searchDraft = ""
    @State private var searchCommitTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            // Only the hero needs the window-controls line reserved: its
            // artwork runs edge-to-edge beneath the chrome. Other panes start
            // at the control row, so no dead strip sits above the content.
            if showsHeroUnderChrome {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: BrowserChrome.heroStrip)
            }

            HStack(spacing: Theme.Space.smPlus) {
                if state.detailTarget != nil || state.personTarget != nil {
                    BrowserToolbarButton(
                        systemName: "chevron.left",
                        help: state.isGlobalSearchActive ? "Back to search" : "Back to browsing"
                    ) {
                        state.closeDetailPage()
                    }
                } else if state.section != .live, state.browsingTitle(for: state.section) != nil {
                    BrowserToolbarButton(systemName: "chevron.left", help: "Back to categories") {
                        state.goBack()
                    }
                }

                // Library name stays on the search row, even while a detail
                // page is open. It names the current library instead of the
                // title being browsed. The hero owns its own title, so avoid
                // repeating the section name above it.
                if !showsHeroUnderChrome {
                    Text(topBarTitle)
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(topBarSubtitle)
                }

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

                if !showsHeroUnderChrome,
                   !state.isGlobalSearchActive,
                   state.detailTarget == nil,
                   state.personTarget == nil {
                    BrowserToolbarButton(systemName: "command", help: "Commands") {
                        state.commandPalettePresented = true
                    }

                    searchField
                }
            }
            .padding(.leading, controlRowLeadingPadding)
            // Clear the overlay scrollbar that hugs the content edge.
            .padding(.trailing, Theme.Space.jumboPlus)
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

    /// The collapsed sidebar leaves the traffic-light pill floating over the
    /// content column. Keep the first control clear of its hit area.
    private var controlRowLeadingPadding: CGFloat {
        guard sidebarCollapsed, !showsHeroUnderChrome else { return Theme.Space.xxlPlus }
        return 164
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
        // A title opened from the Search pane returns there, not to the
        // library section it happens to belong to.
        if state.isGlobalSearchActive { return "Search" }
        // Name the library itself: Live TV, Movies or Series. Detail pages
        // keep the library name here; the item's own title is in the page.
        return state.section.title
    }

    private var topBarSubtitle: String {
        if state.isGlobalSearchActive { return "Search results" }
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

    /// Width tracks the prompt instead of a fixed 200 pt slab: the field
    /// should end where the placeholder does, not run to the window edge.
    private var searchFieldWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: Theme.TextSize.body)
        let text = (searchPlaceholder as NSString).size(withAttributes: [.font: font]).width
        // Glyph + gap + horizontal padding, plus a little slack.
        return ceil(text) + 11 + Theme.Space.xsPlus + Theme.Space.smPlus * 2 + 6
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
        .frame(width: searchFieldWidth, height: 28)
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
