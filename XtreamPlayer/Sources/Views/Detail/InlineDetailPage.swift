import SwiftUI

struct InlineDetailPage: View {
    let target: DetailTarget

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    @State private var info: MediaInfo?
    @State private var detailError: String?
    @State private var isLoading = true
    @State private var seriesDetail: SeriesDetail?
    @State private var selectedSeason: Int?
    @State private var related: [CatalogItem] = []
    @State private var trailerOpen = false
    @Environment(\.heroHeight) private var heroHeight

    private var catalogItem: CatalogItem? {
        state.catalogItem(kind: target.kind, id: target.itemID)
    }

    private var currentSeason: Int? {
        selectedSeason ?? seriesDetail?.sortedSeasons.first
    }

    private var episodes: [Episode] {
        guard let seriesDetail, let currentSeason else { return [] }
        return seriesDetail.episodes(in: currentSeason)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.jumboPlus) {
                if let item = catalogItem {
                    hero(for: item)

                    VStack(alignment: .leading, spacing: Theme.Space.jumboPlus) {
                        if item.kind == .series { seriesEpisodes(for: item) }
                        relatedRow(for: item)
                        castRow(for: item)
                        directorRow
                        if let detailError {
                            Text(detailError)
                                .font(.system(size: Theme.TextSize.metaPlus))
                                .foregroundStyle(Theme.danger)
                        }
                    }
                    // Shelves start at the floating panel's trailing edge, the
                    // same gutter the landing-page rows use.
                    .padding(.leading, BrowserLayout.sidebarWidth + Theme.Space.xxxlPlus)
                    .padding(.trailing, Theme.Space.xxxlPlus)
                } else {
                    StateView(
                        icon: "questionmark.square.dashed",
                        title: "Title unavailable",
                        message: "This title is no longer in your catalog."
                    )
                    .padding(.leading, BrowserLayout.sidebarWidth)
                    .padding(.top, Theme.Space.huge)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if catalogItem != nil {
                backButton
            }
        }
        .task(id: "\(target.kind.rawValue):\(target.itemID)") { await load() }
    }

    /// Floating circular back control over the artwork, as in the Apple TV app.
    /// The toolbar's section title and breadcrumb are not used on this page.
    private var backButton: some View {
        Button {
            state.closeDetailPage()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                .foregroundStyle(Theme.Cinematic.textOnArtwork)
                .frame(width: 42, height: 42)
                .themeGlass(.panel, shape: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.leading, BrowserLayout.sidebarWidth + Theme.Space.xxxlPlus)
        .padding(.top, Theme.Space.jumboPlus)
        .help("Back to browsing")
        .accessibilityLabel("Back to browsing")
    }

    private func hero(for item: CatalogItem) -> some View {
        let details = state.heroDetails(for: item)
        return ZStack(alignment: .bottomLeading) {
            Group {
                if let backdrop = details.backdrop ?? item.heroBackdrop ?? item.image {
                    RemoteImage(
                        url: backdrop,
                        contentMode: .fill,
                        alignment: .top,
                        showsProgress: false,
                        cacheScope: state.artworkCacheScope
                    )
                } else {
                    Theme.surfaceRaised
                }
            }
            // Standard hero height lives on the artwork layer. Applying it to
            // the outer ZStack moved the bottom-aligned copy after layout.
            .frame(maxWidth: .infinity)
            .frame(height: heroHeight)
            .clipped()
            .overlay {
                LinearGradient(
                    colors: [.black.opacity(0.15), .black.opacity(0.30), Theme.background.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            VStack(alignment: .leading, spacing: Theme.Space.md) {
                HeroTitle(
                    title: item.title,
                    logo: details.logo,
                    cacheScope: state.artworkCacheScope,
                    animation: .easeInOut(duration: 0.2)
                )

                MediaMetaRow(
                    year: Int(info?.year ?? "") ?? item.year,
                    rating: Double(info?.rating ?? "") ?? item.rating,
                    runtime: RuntimeText.label(info?.duration),
                    certification: state.tmdbCertification(seriesID: item.id),
                    genres: GenreText.summary(info?.genres ?? item.heroGenres),
                    foreground: .white.opacity(0.92)
                )

                if let plot = info?.plot?.nonEmpty ?? item.heroPlot?.nonEmpty {
                    ExpandablePlot(
                        text: plot,
                        foreground: .white.opacity(0.88),
                        collapsedLines: 3,
                        maxWidth: 760
                    )
                }

                HStack(spacing: Theme.Space.md) {
                    Button {
                        if item.kind == .series, let first = episodes.first {
                            state.playEpisode(first, seriesTitle: item.title, seriesID: item.id, artwork: info?.poster ?? item.image)
                        } else {
                            state.activate(item)
                        }
                    } label: {
                        MediaActionLabel(
                            icon: "play.fill",
                            title: playTitle(for: item),
                            prominent: true
                        )
                    }
                    .buttonStyle(.plain)

                    // Series carry the trailer in the listing, so offer it
                    // before the detail response lands (and when that response
                    // omits it).
                    if let trailerID = info?.trailerID ?? item.trailerID {
                        Button { trailerOpen = true } label: {
                            MediaActionLabel(icon: "film", title: "Trailer")
                        }
                        .buttonStyle(.plain)
                        .help("Watch trailer")
                        .accessibilityLabel("Watch trailer")
                        .sheet(isPresented: $trailerOpen) {
                            TrailerSheet(videoID: trailerID, title: item.title)
                        }
                    }

                    FavoriteButton(item: item, isFavorite: library.isFavorite(item), revealed: true, size: 36)
                    WatchedButton(item: item, isWatched: library.isWatched(item), revealed: true, size: 36)
                }

                if let progress = resumeProgress(for: item) {
                    WatchedProgress(progress: progress, foreground: .white.opacity(0.82))
                }
            }
            // Copy clears the floating sidebar and sits on the artwork, like
            // the landing hero. The artwork itself runs edge to edge.
            .padding(.leading, BrowserLayout.heroContentInset)
            .padding(.trailing, Theme.Space.huge)
            .padding(.bottom, Theme.Space.xxxlPlus)
        }
    }

    private func relatedRow(for item: CatalogItem) -> some View {
        Group {
            if !related.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    sectionTitle(item.kind == .movie ? "Related Movies" : "Related Series")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: Theme.Space.lg) {
                            ForEach(related) { relatedItem in
                                Button { state.showDetail(kind: relatedItem.kind, id: relatedItem.id) } label: {
                                    RelatedPosterCard(item: relatedItem, cacheScope: state.artworkCacheScope)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func castRow(for item: CatalogItem) -> some View {
        let members = state.cast(for: item)
        return VStack(alignment: .leading, spacing: Theme.Space.lg) {
            sectionTitle("Cast")
            if !members.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Theme.Space.lg) {
                        ForEach(members, id: \.id) { member in
                            Button { state.openPerson(id: member.id, name: member.name) } label: {
                                CastPortrait(member: member, size: 96)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if state.isCastLoading(for: item) {
                HStack(spacing: Theme.Space.sm) {
                    ProgressView().controlSize(.small).tint(Theme.textSecondary)
                    Text("Loading cast…")
                        .font(.system(size: Theme.TextSize.body))
                        .foregroundStyle(Theme.textTertiary)
                }
            } else {
                Text(state.hasTMDbKey ? "No cast available for this title." : "Add a TMDb key in Sources to load cast.")
                    .font(.system(size: Theme.TextSize.body))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    @ViewBuilder
    private var directorRow: some View {
        if let director = info?.director?.nonEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                sectionTitle("Director")
                Text(director)
                    .font(.system(size: Theme.TextSize.body))
                    .foregroundStyle(Theme.textPrimary)
            }
        }
    }

    @ViewBuilder
    private func seriesEpisodes(for item: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(alignment: .center, spacing: Theme.Space.md) {
                if let seriesDetail {
                    seasonMenu(seriesDetail, item: item)
                }

                Spacer()

                if let seriesDetail, let season = currentSeason {
                    let list = seriesDetail.episodes(in: season)
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: Theme.TextSize.body, weight: .medium))
                        Text("\(list.count) Episode\(list.count == 1 ? "" : "s")")
                        Text("·")
                        Image(systemName: "clock")
                            .font(.system(size: Theme.TextSize.body, weight: .medium))
                        Text(averageRuntimeLabel(for: list, item: item))
                    }
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                }
            }

            if isLoading && seriesDetail == nil {
                ProgressView().controlSize(.small).tint(Theme.textSecondary)
            } else if seriesDetail != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Theme.Space.xxlPlus) {
                        ForEach(episodes) { episode in
                            EpisodeShelfCard(
                                episode: episode,
                                guide: seasonGuide?.episodes.first { $0.episodeNumber == episode.episodeNum },
                                playing: episode.id == state.playerItem?.itemID,
                                seriesTitle: item.title,
                                seriesID: item.id,
                                artwork: info?.poster ?? item.image
                            )
                        }
                    }
                    .padding(.vertical, Theme.Space.xs)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    /// Apple TV-style season picker: the current season as a title with a
    /// popup, instead of a row of chips.
    private func seasonMenu(_ seriesDetail: SeriesDetail, item: CatalogItem) -> some View {
        Menu {
            // One level only: a Picker inside a Menu adds a "Season" submenu on
            // macOS, so the seasons are listed as checkable items directly.
            ForEach(seriesDetail.sortedSeasons, id: \.self) { season in
                Toggle(isOn: Binding(
                    get: { currentSeason == season },
                    set: { _ in
                        selectedSeason = season
                        state.loadSeasonIfNeeded(item, season: season)
                    }
                )) {
                    Text("Season \(season)")
                }
            }
        } label: {
            HStack(spacing: Theme.Space.sm) {
                Text("Season \(currentSeason ?? 1)")
                    .font(.system(size: Theme.TextSize.displaySmall, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: Theme.TextSize.meta, weight: .bold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose a season")
        .accessibilityLabel("Season picker")
    }

    /// The TMDb season for the chips above, once it has loaded.
    private var seasonGuide: TMDbSeason? {
        guard let item = catalogItem, let season = currentSeason else { return nil }
        return state.tmdbSeason(seriesID: item.id, season: season)
    }

    /// Average runtime for the open season. TMDb fills the gaps the provider
    /// leaves; both are minutes.
    private func averageRuntimeLabel(for list: [Episode], item: CatalogItem) -> String {
        var minutes: [Int] = []
        for episode in list {
            if let runtime = seasonGuide?.episodes
                .first(where: { $0.episodeNumber == episode.episodeNum })?.runtime {
                minutes.append(runtime)
            } else if let raw = episode.info?.duration?.nonEmpty,
                      let value = Int(raw) {
                minutes.append(value)
            }
        }
        guard !minutes.isEmpty else { return "Runtime unknown" }
        let average = minutes.reduce(0, +) / minutes.count
        return "~\(average) min avg."
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: Theme.TextSize.headline, weight: .semibold))
            .foregroundStyle(Theme.textPrimary)
    }

    private func playTitle(for item: CatalogItem) -> String {
        if resumeProgress(for: item) != nil { return "Resume" }
        return item.kind == .series ? "Play Episode" : "Play"
    }

    /// Continue-watching percentage, when this title has been started.
    private func resumeProgress(for item: CatalogItem) -> Double? {
        guard let entry = library.resumeEntry(forCatalogItem: item) else { return nil }
        let progress = entry.progress
        return progress > 0 ? progress : nil
    }

    private func load() async {
        isLoading = true
        detailError = nil
        seriesDetail = nil
        selectedSeason = nil
        related = []
        defer { isLoading = false }
        guard let item = catalogItem else { return }

        var seeded = MediaInfo()
        seeded.trailerID = state.catalogTrailerID(for: item.kind, itemID: item.id)
        if seeded.trailerID != nil { info = seeded }
        related = state.relatedItems(for: item)

        do {
            switch item.kind {
            case .movie:
                let detail = try await state.movieDetail(id: item.id)
                info = MediaInfo(movie: detail.info, fallbackArtwork: item.image)
            case .series:
                let detail = try await state.seriesDetail(id: item.id)
                seriesDetail = detail
                selectedSeason = detail.sortedSeasons.first
                info = MediaInfo(series: detail.info, episode: nil, fallbackArtwork: item.image)
                if let season = selectedSeason {
                    state.loadSeasonIfNeeded(item, season: season)
                }
            case .live:
                break
            }
        } catch {
            detailError = state.message(for: error)
            info = seeded
        }
    }
}

