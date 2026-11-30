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

/// The body of the details panel: artwork, rating, plot, credits and the stream.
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
    /// Told when the trailer opens and closes, so a playing stream can pause
    /// rather than download alongside it.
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
                                    .foregroundStyle(Theme.favorite)
                                Text(String(format: "%.1f", value))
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

            if let cast = info?.cast, !cast.isEmpty {
                detailRow("Cast", cast)
            }
            if let director = info?.director, !director.isEmpty {
                detailRow("Director", director)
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

/// Details sheet opened from a movie/series card, so the metadata can be read
/// before committing to a stream.
struct MediaInfoSheet: View {
    let target: InfoTarget

    private enum Page {
        case details
        case episodes
    }

    @EnvironmentObject private var state: AppState
    @State private var info: MediaInfo?
    @State private var isLoading = true
    @State private var error: String?
    @State private var page: Page = .details

    private var catalogItem: CatalogItem {
        CatalogItem(
            id: target.itemID,
            kind: target.kind,
            title: target.title,
            subtitle: target.subtitle,
            image: target.artwork,
            categoryID: nil,
            ext: target.ext
        )
    }

    var body: some View {
        Group {
            if page == .episodes {
                SeriesDetailView(
                    item: catalogItem,
                    embedded: true,
                    onBack: {
                        withAnimation(.easeInOut(duration: 0.18)) { page = .details }
                    }
                )
            } else {
                details
            }
        }
        .frame(width: Theme.Dialog.width, height: Theme.Dialog.height)
        .themeGlass(.panel, shape: Rectangle())
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    private var details: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.lg) {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text("Details")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(Theme.textTertiary)
                    Text(target.title)
                        .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                }
                Spacer()
                FavoriteButton(item: catalogItem, revealed: true)
                Button("Close") { state.infoTarget = nil }
                    .buttonStyle(.plain)
                    .font(.system(size: Theme.TextSize.body, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.lg)
                    .padding(.vertical, Theme.Space.xsPlus)
                    .background(Theme.surfaceRaised, in: Capsule())
            }
            .padding(.horizontal, Theme.Space.xxlPlus)
            .padding(.vertical, Theme.Space.xl)

            Divider().overlay(Theme.stroke)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    MediaInfoCard(
                        title: target.title,
                        subtitle: target.subtitle,
                        info: info,
                        isLoading: isLoading,
                        streamURL: target.url
                    )

                    if let error {
                        Text(error)
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(Theme.danger)
                    }
                }
                .padding(Theme.Space.xxlPlus)
            }

            Divider().overlay(Theme.stroke)

            HStack(spacing: Theme.Space.lg) {
                Text(target.kind == .series ? "Opens the season list" : "Starts the stream")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Button {
                    switch target.kind {
                    case .series:
                        // Keep the details sheet alive and swap its content, so
                        // the episode chooser has somewhere to go back to.
                        withAnimation(.easeInOut(duration: 0.18)) { page = .episodes }
                    case .movie:
                        state.infoTarget = nil
                        state.activate(catalogItem)
                    case .live:
                        break
                    }
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "play.fill")
                            .font(.system(size: Theme.TextSize.caption, weight: .bold))
                        Text(target.kind == .series ? "Choose Episode" : "Play")
                            .font(.system(size: Theme.TextSize.row, weight: .semibold))
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, Theme.Space.xxl)
                    .padding(.vertical, Theme.Space.smPlus)
                    .background(Theme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.Space.xxlPlus)
            .padding(.vertical, Theme.Space.lgPlus)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }

        // The series listing already carries the trailer, so it can be offered
        // while the detail request is still in flight.
        var seeded = MediaInfo()
        if target.kind != .live {
            seeded.trailerID = state.catalogTrailerID(for: target.kind, itemID: target.itemID)
        }
        if seeded.trailerID != nil { info = seeded }

        do {
            switch target.kind {
            case .movie:
                let detail = try await state.movieDetail(id: target.itemID)
                info = MediaInfo(movie: detail.info, fallbackArtwork: target.artwork)
            case .series:
                let detail = try await state.seriesDetail(id: target.itemID)
                info = MediaInfo(series: detail.info, episode: nil, fallbackArtwork: target.artwork)
            case .live:
                info = MediaInfo()
            }
        } catch let failure {
            error = state.message(for: failure)
            info = seeded
        }
    }
}
