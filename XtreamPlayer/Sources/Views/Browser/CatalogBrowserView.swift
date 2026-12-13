import SwiftUI

enum JumpToTopScroll {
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

struct CatalogContentView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    private var columns: [GridItem] {
        if state.section == .live {
            return [GridItem(.adaptive(minimum: 200, maximum: 340), spacing: Theme.Space.xxlPlus)]
        }
        return [GridItem(.adaptive(minimum: 148, maximum: 180), spacing: Theme.Space.xxlPlus)]
    }

    /// Sections open on a recommendation feed, until a folder is entered.
    /// Live is excluded: its pane is the preview browser instead.
    private var showsRecommendations: Bool {
        state.section != .live
            && state.isCategoryOverview(state.section)
            && state.searchText.isEmpty
            && state.hasFolders(state.section)
    }

    private var showsHeroUnderChrome: Bool {
        BrowserChrome.showsHero(in: state)
    }

    private var showsSearchPane: Bool {
        state.isGlobalSearchActive && !showsInlineDetail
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
            } else if state.isGlobalSearchActive {
                GlobalSearchView()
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
        .padding(.top, (showsHeroUnderChrome || showsSearchPane || showsInlineDetail) ? 0 : BrowserChrome.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.browserSurface)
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
                    icon: "clock.arrow.circlepath",
                    title: "Nothing in progress",
                    message: "Start a movie or episode and you can pick it up from here.",
                    actionTitle: "Browse \(state.section.title)"
                ) {
                    state.showAllItems()
                }
            } else if state.selection(for: state.section) == .suggested {
                StateView(
                    icon: "star",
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
                    icon: "square.grid.2x2",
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

struct RecommendationFeed: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        // These were recomputed for the empty-state check, the row condition
        // and the row content on every invalidation, including every favorite
        // toggle and metadata batch.
        let resume = resumeItems
        let recommended = picks
        let categories = state.categoryList(for: state.section)
        // The hero is full-bleed under the floating sidebar; the shelves below
        // start at the panel's trailing edge, like Apple TV.
        let shelfInset = BrowserChrome.showsHero(in: state) ? BrowserLayout.sidebarWidth : 0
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
                        .padding(.leading, shelfInset)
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
                        .padding(.leading, shelfInset)
                    }

                    ForEach(categories) { category in
                        GenreRecommendationRow(category: category)
                            .padding(.leading, shelfInset)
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
        state.heroPicks(for: state.section)
    }
}

/// A single genre row. The catalog is filtered lazily so opening a section with
/// many folders does not build every row up front.

struct GenreRecommendationRow: View {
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

struct RecommendationRow: View {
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
                .padding(.horizontal, Theme.Space.jumboPlus)

                ScrollView(.horizontal, showsIndicators: false) {
                    // A plain HStack, not LazyHStack. Rows live inside the
                    // feed's LazyVStack; nesting a lazy stack in a lazy parent
                    // sometimes collapsed the shelf to zero height when it was
                    // realised by scrolling, leaving only the header on screen.
                    // Row inputs are capped at 24 titles, so eager layout is cheap.
                    HStack(alignment: .top, spacing: Theme.Space.jumbo) {
                        ForEach(items.prefix(24)) { item in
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
                    .padding(.horizontal, Theme.Space.jumboPlus)
                    .padding(.vertical, Theme.Space.xxlPlus)
                }
            }
        }
    }
}

// MARK: - Cards

struct PosterCard: View {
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
        // Release years live in the leading corner on collection cards, away
        // from the genre icon stack.
        if yearBadge != nil { return nil }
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
                .themeArtworkScrim(.card)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: Theme.Space.xs) {
                        if let yearBadge {
                            PosterTextBadge(text: String(yearBadge))
                        }
                        if library.isWatched(item) && onRemoveFromResume == nil {
                            PosterWatchedBadge()
                        }
                    }
                    .padding(Theme.Space.sm)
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

struct LiveCard: View {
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
    /// Poster overlays use the small default; hero and detail actions pass the
    /// same height as their Play and Trailer buttons.
    var size: CGFloat = 21

    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let active = isFavorite ?? library.isFavorite(item)
        Button {
            library.toggleFavorite(item)
        } label: {
            Image(systemName: active ? "heart.fill" : "heart")
                .font(.system(size: size * (size > 30 ? 0.42 : 0.5), weight: .semibold))
                .foregroundStyle(active ? Theme.favorite : Theme.Cinematic.textOnArtwork)
                .frame(width: size, height: size)
                .background(Theme.Cinematic.scrimControl, in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(size > 30 ? 0.14 : 0.10), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(revealed || active ? 1 : 0.45)
        .help(active ? "Remove from favorites" : "Add to favorites")
        .accessibilityLabel(active ? "Remove \(item.title) from favorites" : "Add \(item.title) to favorites")
    }
}

struct WatchedButton: View {
    let item: CatalogItem
    var isWatched: Bool? = nil
    let revealed: Bool
    var size: CGFloat = 21

    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let active = isWatched ?? library.isWatched(item)
        Button {
            library.toggleWatched(item)
        } label: {
            Image(systemName: active ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: size * (size > 30 ? 0.44 : 0.56), weight: .semibold))
                .foregroundStyle(active ? Theme.success : Theme.Cinematic.textOnArtwork)
                .frame(width: size, height: size)
                .background(Theme.Cinematic.scrimControl, in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(size > 30 ? 0.14 : 0.10), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(revealed || active ? 1 : 0.45)
        .help(active ? "Mark as unwatched" : "Mark as watched")
        .accessibilityLabel(active ? "Mark \(item.title) as unwatched" : "Mark \(item.title) as watched")
    }
}

struct ProgressBar: View {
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
