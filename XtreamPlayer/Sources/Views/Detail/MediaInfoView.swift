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
