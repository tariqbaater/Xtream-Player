import SwiftUI

/// Normalised description of a title.
///
/// The panel's VOD, series and live payloads all differ, so every field is
/// optional and the views render whatever made it through. Shared by the
/// in-player ⓘ panel and the details sheet on movie/series cards.
struct MediaInfo {
    var plot: String?
    var genres: String?
    var cast: String?
    var director: String?
    var year: String?
    var released: String?
    var rating: String?
    var duration: String?
    var poster: URL?
    /// YouTube id for a trailer, when the panel shipped one.
    var trailerID: String?

    init() {}

    init(series: SeriesMeta?, episode: Episode?, fallbackArtwork: URL?) {
        // An episode's own plot is more useful than the series blurb.
        plot = episode?.info?.plot?.nonEmpty ?? series?.plot?.nonEmpty
        genres = series?.genre?.nonEmpty
        cast = series?.cast?.nonEmpty
        released = series?.releaseDate?.nonEmpty
        rating = series?.rating?.nonEmpty
        year = Self.year(from: series?.releaseDate)
        duration = episode?.info?.duration?.nonEmpty
        poster = (series?.cover ?? series?.backdropPath).flatMap(URL.init(string:)) ?? fallbackArtwork
        trailerID = Trailer.videoID(from: series?.youtubeTrailer)
    }

    init(movie: MovieMeta?, fallbackArtwork: URL?) {
        plot = movie?.plot?.nonEmpty
        genres = movie?.genre?.nonEmpty
        cast = movie?.cast?.nonEmpty
        director = movie?.director?.nonEmpty
        released = movie?.releaseDate?.nonEmpty
        rating = movie?.rating?.nonEmpty
        year = movie?.year?.nonEmpty ?? Self.year(from: movie?.releaseDate)
        duration = movie?.duration?.nonEmpty
        poster = movie?.poster.flatMap(URL.init(string:)) ?? fallbackArtwork
        trailerID = Trailer.videoID(from: movie?.youtubeTrailer)
    }

    private static func year(from date: String?) -> String? {
        guard let date, date.count >= 4 else { return nil }
        let prefix = date.prefix(4)
        return prefix.allSatisfy(\.isNumber) ? String(prefix) : nil
    }
}

/// The body of the details panel: artwork, rating, plot, and stream.
/// Cast/director are rendered by dedicated profile-image rows in detail pages.
struct MediaInfoCard: View {
    let title: String
    var subtitle: String?
    var info: MediaInfo?
    var isLoading = false
    var streamURL: URL?
    var isLive = false
    /// Shown when the panel sent no runtime and playback knows the real length.
    var durationFallback: String?
    var posterPlaceholderSymbol = "film"
    var onTrailerVisibilityChange: ((Bool) -> Void)?

    @State private var trailerOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            HStack(alignment: .top, spacing: Theme.Space.xxl) {
                poster

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text(title)
                        .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)

                    if let subtitle, !subtitle.isEmpty, subtitle != title {
                        Text(subtitle)
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(.white.opacity(0.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: Theme.Space.md) {
                        if let year = info?.year { chip(year) }
                        if let rating = info?.rating, let value = Double(rating) {
                            HStack(spacing: Theme.Space.tinyPlus) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: Theme.TextSize.micro))
                                    .foregroundStyle(Theme.rating)
                                Text(String(format: "%.0f", value))
                                    .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                                    .foregroundStyle(Theme.textHover)
                            }
                            .padding(.horizontal, Theme.Space.smPlus)
                            .padding(.vertical, Theme.Space.tinyPlus)
                            .background(.white.opacity(0.1), in: Capsule())
                        }
                        if let duration = info?.duration?.nonEmpty ?? durationFallback {
                            chip(duration)
                        }
                        if isLive { chip("LIVE") }
                    }

                    if let genres = info?.genres {
                        Text(genres)
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(Theme.accentSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let trailerID = info?.trailerID {
                        trailerButton(id: trailerID)
                            .padding(.top, Theme.Space.tiny)
                    }
                }

                Spacer(minLength: 0)
            }

            if isLoading && info == nil {
                HStack(spacing: Theme.Space.md) {
                    ProgressView().controlSize(.small).tint(.white)
                    Text("Loading details…")
                        .font(.system(size: Theme.TextSize.body))
                        .foregroundStyle(.white.opacity(0.55))
                }
            } else if let plot = info?.plot {
                Text(plot)
                    .font(.system(size: Theme.TextSize.row))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Your provider didn't include a description for this title.")
                    .font(.system(size: Theme.TextSize.body))
                    .foregroundStyle(.white.opacity(0.45))
            }

            if let released = info?.released, !released.isEmpty {
                detailRow("Released", released)
            }
            if let streamURL {
                detailRow("Stream", streamURL.absoluteString, monospaced: true)
            }
        }
    }

    private func trailerButton(id: String) -> some View {
        Button {
            onTrailerVisibilityChange?(true)
            trailerOpen = true
        } label: {
            HStack(spacing: Theme.Space.xsPlus) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                Text("Trailer")
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, Theme.Space.mdPlus)
            .padding(.vertical, Theme.Space.xs)
            .background(Theme.overlayStrong, in: Capsule())
            .overlay(Capsule().stroke(Theme.overlayStronger))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Watch the trailer")
        .sheet(isPresented: $trailerOpen, onDismiss: { onTrailerVisibilityChange?(false) }) {
            TrailerSheet(videoID: id, title: title)
        }
    }

    @ViewBuilder
    private var poster: some View {
        if let url = info?.poster {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    posterPlaceholder
                }
            }
            .frame(width: 130, height: 195)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous))
        } else {
            posterPlaceholder
                .frame(width: 130, height: 195)
        }
    }

    private var posterPlaceholder: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
            .fill(.white.opacity(0.07))
            .overlay {
                Image(systemName: posterPlaceholderSymbol)
                    .font(.system(size: Theme.TextSize.display))
                    .foregroundStyle(.white.opacity(0.25))
            }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: Theme.TextSize.meta, weight: .medium))
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, Theme.Space.smPlus)
            .padding(.vertical, Theme.Space.tinyPlus)
            .background(.white.opacity(0.1), in: Capsule())
    }

    private func detailRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.tinyPlus) {
            Text(label.uppercased())
                .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.35))
            Text(value)
                .font(monospaced
                      ? .system(size: 9.5, design: .monospaced)
                      : .system(size: 11))
                .foregroundStyle(.white.opacity(0.75))
                .textSelection(.enabled)
                .lineLimit(monospaced ? 2 : nil)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Inline detail page rendered in the main content area.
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
            VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
                if let item = catalogItem {
                    hero(for: item)
                    relatedRow(for: item)
                    castRow(for: item)
                    directorRow
                    if item.kind == .series { seriesEpisodes(for: item) }
                    if let detailError {
                        Text(detailError)
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(Theme.danger)
                    }
                } else {
                    StateView(
                        icon: "questionmark.square.dashed",
                        title: "Title unavailable",
                        message: "This title is no longer in your catalog."
                    )
                    .padding(.top, Theme.Space.huge)
                }
            }
            .padding(Theme.Space.xxxlPlus)
        }
        .task(id: "\(target.kind.rawValue):\(target.itemID)") { await load() }
    }

    private func hero(for item: CatalogItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let backdrop = state.heroDetails(for: item).backdrop ?? item.heroBackdrop ?? item.image {
                    AsyncImage(url: backdrop) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().aspectRatio(contentMode: .fill)
                        default:
                            Theme.surfaceRaised
                        }
                    }
                } else {
                    Theme.surfaceRaised
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay {
                LinearGradient(
                    colors: [.black.opacity(0.15), .black.opacity(0.35), Theme.background.opacity(0.95)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            VStack(alignment: .leading, spacing: Theme.Space.md) {
                HStack(spacing: Theme.Space.sm) {
                    if let year = info?.year ?? item.year.map(String.init) { metaChip(year) }
                    if let rating = info?.rating, let value = Double(rating) {
                        metaChip(String(format: "★ %.0f", value))
                    }
                    if let duration = info?.duration?.nonEmpty { metaChip(duration) }
                }

                Text(item.title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if let genres = info?.genres?.nonEmpty ?? item.heroGenres?.nonEmpty {
                    Text(genres)
                        .font(.system(size: Theme.TextSize.body))
                        .foregroundStyle(Theme.accentSoft)
                }

                if let plot = info?.plot?.nonEmpty ?? item.heroPlot?.nonEmpty {
                    Text(plot)
                        .font(.system(size: Theme.TextSize.row))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(4)
                        .frame(maxWidth: 760, alignment: .leading)
                }

                HStack(spacing: Theme.Space.md) {
                    Button {
                        if item.kind == .series, let first = episodes.first {
                            state.playEpisode(first, seriesTitle: item.title, seriesID: item.id, artwork: info?.poster ?? item.image)
                        } else {
                            state.activate(item)
                        }
                    } label: {
                        Label(item.kind == .series ? "Play Episode" : "Play", systemImage: "play.fill")
                            .font(.system(size: Theme.TextSize.body, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, Theme.Space.xl)
                            .padding(.vertical, Theme.Space.smPlus)
                            .background(Theme.accentGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if let trailerID = info?.trailerID {
                        Button { trailerOpen = true } label: {
                            Image(systemName: "film")
                                .font(.system(size: Theme.TextSize.body, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, Theme.Space.lg)
                                .padding(.vertical, Theme.Space.smPlus)
                                .background(.white.opacity(0.12), in: Capsule())
                                .overlay(Capsule().stroke(.white.opacity(0.16)))
                        }
                        .buttonStyle(.plain)
                        .help("Watch trailer")
                        .accessibilityLabel("Watch trailer")
                        .sheet(isPresented: $trailerOpen) {
                            TrailerSheet(videoID: trailerID, title: item.title)
                        }
                    }

                    FavoriteButton(item: item, isFavorite: library.isFavorite(item), revealed: true)
                }
            }
            .padding(Theme.Space.xxxlPlus)
        }
        // Keep one standard hero height for every title. Aspect-ratio sizing
        // let unusually large artwork dictate a taller card.
        .frame(height: 480)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .stroke(Theme.stroke)
        )
    }

    private func relatedRow(for item: CatalogItem) -> some View {
        Group {
            if !related.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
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
        return VStack(alignment: .leading, spacing: Theme.Space.md) {
            sectionTitle("Cast")
            if !members.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Theme.Space.lg) {
                        ForEach(members, id: \.id) { member in
                            Button { state.openPerson(id: member.id, name: member.name) } label: {
                                CastPortrait(member: member)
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
            sectionTitle("Episodes")
            if isLoading && seriesDetail == nil {
                ProgressView().controlSize(.small).tint(Theme.textSecondary)
            } else if let seriesDetail {
                HStack(spacing: Theme.Space.sm) {
                    ForEach(seriesDetail.sortedSeasons, id: \.self) { season in
                        Button("Season \(season)") {
                            selectedSeason = season
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                        .foregroundStyle(currentSeason == season ? Theme.onAccent : Theme.textSecondary)
                        .padding(.horizontal, Theme.Space.md)
                        .padding(.vertical, Theme.Space.xs)
                        .background(currentSeason == season ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.surfaceRaised), in: Capsule())
                    }
                }
                VStack(spacing: Theme.Space.sm) {
                    ForEach(episodes) { episode in
                        EpisodeRow(
                            episode: episode,
                            seriesTitle: item.title,
                            seriesID: item.id,
                            artwork: info?.poster ?? item.image
                        )
                    }
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: Theme.TextSize.headline, weight: .semibold))
            .foregroundStyle(Theme.textPrimary)
    }

    private func metaChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: Theme.TextSize.meta, weight: .medium))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, Theme.Space.smPlus)
            .padding(.vertical, Theme.Space.tinyPlus)
            .background(.white.opacity(0.12), in: Capsule())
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
            case .live:
                break
            }
        } catch {
            detailError = state.message(for: error)
            info = seeded
        }
    }
}

struct PersonDetailPage: View {
    let target: PersonTarget

    @EnvironmentObject private var state: AppState

    private var person: CastIndex.Person? { state.person(withID: target.id) }
    private var movies: [CatalogItem] { state.items(featuring: target.id, kind: .movie) }
    private var series: [CatalogItem] { state.items(featuring: target.id, kind: .series) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
                HStack(spacing: Theme.Space.xl) {
                    CastPortrait(id: target.id, name: person?.name ?? target.name, profilePath: person?.profilePath, size: 96)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(person?.name ?? target.name)
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(movies.count + series.count) titles in your library")
                            .font(.system(size: Theme.TextSize.body))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                }

                titleRow("Movies", items: movies)
                titleRow("Series", items: series)
            }
            .padding(Theme.Space.xxxlPlus)
        }
    }

    @ViewBuilder
    private func titleRow(_ title: String, items: [CatalogItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                Text(title)
                    .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 132, maximum: 160), spacing: Theme.Space.lg, alignment: .top)],
                    alignment: .leading,
                    spacing: Theme.Space.xl
                ) {
                    ForEach(items) { item in
                        Button { state.showDetail(kind: item.kind, id: item.id) } label: {
                            RelatedPosterCard(item: item, cacheScope: state.artworkCacheScope)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct RelatedPosterCard: View {
    let item: CatalogItem
    let cacheScope: String
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            RemoteImage(url: item.image, contentMode: .fill, cacheScope: cacheScope)
                .frame(width: 132, height: 198)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if library.isWatched(item) {
                        PosterWatchedBadge()
                            .padding(Theme.Space.xsPlus)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    PosterStatusStack(
                        genreKeys: state.genres(
                            for: item,
                            in: item.kind == .series ? .series : .movies
                        )
                    )
                    .padding(Theme.Space.xsPlus)
                }
            Text(item.title)
                .font(.system(size: Theme.TextSize.meta, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .frame(width: 132, alignment: .leading)
        }
    }
}



private struct CastPortrait: View {
    let id: Int
    let name: String
    let profilePath: String?
    let character: String?
    var size: CGFloat = 72

    init(member: TMDbCastMember, size: CGFloat = 72) {
        id = member.id
        name = member.name
        profilePath = member.profilePath
        character = member.character
        self.size = size
    }

    init(id: Int, name: String, profilePath: String?, character: String? = nil, size: CGFloat = 72) {
        self.id = id
        self.name = name
        self.profilePath = profilePath
        self.character = character
        self.size = size
    }

    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            Group {
                if let url = TMDbService.imageURL(path: profilePath, size: "w185") {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())

            Text(name)
                .font(.system(size: Theme.TextSize.meta, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .frame(width: max(78, size))

            if let character, !character.isEmpty {
                Text(character)
                    .font(.system(size: Theme.TextSize.micro))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .frame(width: max(78, size))
            }
        }
    }

    private var placeholder: some View {
        Circle()
            .fill(.white.opacity(0.08))
            .overlay {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.34))
                    .foregroundStyle(.white.opacity(0.28))
            }
    }
}

private struct EpisodeRow: View {
    let episode: Episode
    let seriesTitle: String
    let seriesID: String
    let artwork: URL?

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let resume = library.resumeEntry(kind: .series, itemID: episode.id)
        Button {
            state.playEpisode(episode, seriesTitle: seriesTitle, seriesID: seriesID, artwork: artwork)
        } label: {
            HStack(spacing: Theme.Space.lg) {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text("E\(episode.episodeNum) · \(episode.title)")
                        .font(.system(size: Theme.TextSize.body, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let plot = episode.info?.plot?.nonEmpty {
                        Text(plot)
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                if let resume, !resume.isFinished, resume.position > 0 {
                    Text("\(Int(resume.progress * 100))%")
                        .font(.system(size: Theme.TextSize.meta, design: .monospaced))
                        .foregroundStyle(Theme.accentSoft)
                }
                Image(systemName: "play.circle.fill")
                    .foregroundStyle(Theme.accent)
            }
            .padding(Theme.Space.lg)
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
