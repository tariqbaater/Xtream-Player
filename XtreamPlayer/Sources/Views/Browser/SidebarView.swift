import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var state: AppState
    @AppStorage("sidebarCategoriesExpanded") private var categoriesExpanded = true
    @AppStorage("sidebarGenresExpanded") private var genresExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            // The card reaches up into the titlebar so the traffic lights sit
            // inside it. This spacer keeps the Search row and the first header
            // below the lights and outside the titlebar's hit zone.
            Color.clear.frame(height: 56)

            FinderSidebarRow(
                title: "Search",
                icon: "magnifyingglass",
                selected: state.isGlobalSearchActive
            ) {
                state.showGlobalSearch()
            }
            .padding(.horizontal, Theme.Space.sm)
            .padding(.bottom, Theme.Space.xs)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SidebarGroupHeader(title: "Library")

                    ForEach(AppState.Section.allCases.filter { state.supports($0) }) { section in
                        FinderSidebarRow(
                            title: section.title,
                            icon: section.icon.replacingOccurrences(of: ".fill", with: ""),
                            selected: !state.isGlobalSearchActive && state.section == section,
                            onReload: { state.reload(section) },
                            isReloading: state.isLoading(section)
                        ) {
                            state.select(section)
                        }
                    }

                    SidebarGroupHeader(title: "Favorites")
                    favoritesRows

                    SidebarGroupHeader(
                        title: "Categories",
                        isExpanded: $categoriesExpanded,
                        actionHelp: "Choose which \(state.section.shortTitle.lowercased()) categories to show"
                    ) {
                        state.categorySettingsSection = state.section
                    }

                    if categoriesExpanded {
                        categoryRows
                    }

                    if !state.genres(for: state.section).isEmpty {
                        SidebarGroupHeader(title: "Genres", isExpanded: $genresExpanded)

                        if genresExpanded {
                            ForEach(state.genres(for: state.section)) { genre in
                                FinderSidebarRow(
                                    title: genre.name,
                                    icon: genre.icon ?? "tag",
                                    selected: !state.isGlobalSearchActive && state.selection(for: state.section) == .genre(genre.id)
                                ) {
                                    state.showGenre(genre.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.sm)
                .padding(.bottom, Theme.Space.xl)
            }
            Divider().overlay(Theme.stroke)
            footer
        }
        .frame(width: BrowserLayout.sidebarCardWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .clipShape(cardShape)
        .background {
            ZStack {
                // Floating glass panel. Keep it translucent so hero/content
                // breathes through, with just enough tint for label contrast.
                cardShape.fill(.ultraThinMaterial)
                cardShape.fill(Color.black.opacity(0.08))
                cardShape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.08), Color.white.opacity(0.015)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay {
                cardShape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.20), radius: 20, x: 0, y: 8)
        }
        // Float the panel like a Finder sidebar. Small uniform inset keeps the
        // traffic lights inside the card while leaving a soft reveal around it.
        .padding(BrowserLayout.sidebarEdgeInset)
        .frame(width: BrowserLayout.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    @ViewBuilder
    private var favoritesRows: some View {
        FinderSidebarRow(
            title: "Favorites",
            icon: "heart",
            selected: !state.isGlobalSearchActive && state.selection(for: state.section) == .favorites
        ) {
            state.showFavorites()
        }

        if state.section == .movies && state.hasTMDbKey {
            FinderSidebarRow(
                title: "Collections",
                icon: "square.grid.2x2",
                selected: !state.isGlobalSearchActive && state.selection(for: state.section) == .collections
            ) {
                state.showCollections()
            }
        }

        if state.section != .live {
            if state.resumeCount(for: state.section) > 0 {
                FinderSidebarRow(
                    title: "Continue Watching",
                    icon: "clock.arrow.circlepath",
                    selected: !state.isGlobalSearchActive && state.selection(for: state.section) == .continueWatching
                ) {
                    state.showContinueWatching()
                }
            }

            if state.suggestionCount(for: state.section) > 0 {
                FinderSidebarRow(
                    title: "For You",
                    icon: "star",
                    selected: !state.isGlobalSearchActive && state.selection(for: state.section) == .suggested
                ) {
                    state.showSuggested()
                }
            }
        }
    }

    @ViewBuilder
    private var categoryRows: some View {
        FinderSidebarRow(
            title: "All \(state.section.shortTitle.lowercased())",
            icon: "square.grid.2x2",
            selected: !state.isGlobalSearchActive && state.selection(for: state.section) == .all
        ) {
            state.showAllItems()
        }

        ForEach(state.categoryList(for: state.section)) { category in
            FinderSidebarRow(
                title: category.name,
                icon: "folder",
                selected: !state.isGlobalSearchActive && state.selection(for: state.section) == .category(category.id)
            ) {
                state.openCategory(category.id)
            }
        }
    }

    private var footer: some View {
        AccountMenu()
            .padding(.horizontal, Theme.Space.sm)
            .padding(.vertical, Theme.Space.sm)
    }
}

// MARK: - Sidebar rows

/// Finder-style section label. Headers are quiet by default; hover reveals the
/// disclosure chevron and an optional action so the panel stays uncluttered.

struct SidebarGroupHeader: View {
    let title: String
    var isExpanded: Binding<Bool>?
    var actionHelp: String?
    var action: (() -> Void)?

    @State private var hovering = false

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            if let isExpanded {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isExpanded.wrappedValue.toggle()
                    }
                } label: {
                    headerLabel(expanded: isExpanded.wrappedValue)
                }
                .buttonStyle(.plain)
            } else {
                headerLabel(expanded: true)
            }

            if let action {
                Button(action: action) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                        .foregroundStyle(hovering ? Theme.textSecondary : Theme.textTertiary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Keep the action faintly visible and always hit-testable.
                // Hover-only visibility made it vanish while pointer crossed
                // empty header space on the way to the button.
                .opacity(hovering ? 1 : 0.45)
                .help(actionHelp ?? title)
                .accessibilityLabel(actionHelp ?? title)
            }
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.top, Theme.Space.xxlPlus)
        .padding(.bottom, Theme.Space.xsPlus)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private func headerLabel(expanded: Bool) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Text(title)
                .font(.system(size: Theme.TextSize.body, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
            Spacer(minLength: 0)

            if isExpanded != nil {
                Image(systemName: "chevron.down")
                    .font(.system(size: Theme.TextSize.micro, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                    .rotationEffect(.degrees(expanded ? 0 : -90))
                    .opacity(hovering ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Shared Finder row. Selection is a soft grey fill with a blue glyph, not an
/// accent bar. Counts live in the content pane so the sidebar stays calm.

struct FinderSidebarRow: View {
    let title: String
    let icon: String
    let selected: Bool
    /// Sections get a hover-revealed reload control; plain rows leave it nil.
    var onReload: (() -> Void)? = nil
    /// Swaps the reload glyph for a spinner while a provider fetch is running.
    var isReloading = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: Theme.Space.md) {
                    Image(systemName: icon)
                        .font(.system(size: Theme.TextSize.subhead, weight: .regular))
                        .foregroundStyle(selected ? Theme.accentSoft : Theme.textTertiary)
                        .frame(width: 18)
                    Text(title)
                        .font(.system(size: Theme.TextSize.subhead, weight: selected ? .medium : .regular))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? [.isSelected] : [])

            if let onReload {
                Button(action: onReload) {
                    Group {
                        if isReloading {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(Theme.textSecondary)
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                                .foregroundStyle(hovering ? Theme.textSecondary : Theme.textTertiary)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isReloading)
                .opacity(isReloading || hovering ? 1 : 0.4)
                .help(isReloading ? "Reloading \(title)" : "Reload \(title)")
                .accessibilityLabel(isReloading ? "Reloading \(title)" : "Reload \(title)")
            }
        }
        .padding(.horizontal, Theme.Space.md)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(selected ? Theme.sidebarSelection
                      : (hovering ? Theme.sidebarHover : .clear))
        )
        .onHover { hovering = $0 }
    }
}

// MARK: - Browser layout

/// Shared geometry for the floating sidebar and the hero behind it. Matches the
/// Apple TV app: a narrow panel inset from the window edge, with the hero
/// painting edge-to-edge underneath it.
enum BrowserLayout {
    static let sidebarCardWidth: CGFloat = 216
    static let sidebarEdgeInset: CGFloat = 6
    static var sidebarWidth: CGFloat { sidebarCardWidth + sidebarEdgeInset * 2 }
    /// Hero copy starts clear of the floating panel.
    static let heroContentInset: CGFloat = sidebarWidth + 32
    /// Chevrons hug the panel edge instead of sitting in the copy column.
    static let heroChevronInset: CGFloat = sidebarWidth + 12

    /// Proportional hero, tall like Apple TV's shelf instead of a fixed slice.
    static func heroHeight(for windowHeight: CGFloat) -> CGFloat {
        min(max(windowHeight * 0.78, 420), 720)
    }
}

struct HeroHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 600
}

extension EnvironmentValues {
    var heroHeight: CGFloat {
        get { self[HeroHeightKey.self] }
        set { self[HeroHeightKey.self] = newValue }
    }
}
