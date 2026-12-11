import SwiftUI
import AppKit

struct RelatedPosterCard: View {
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



struct CastPortrait: View {
    let id: Int
    let name: String
    let profilePath: String?
    let character: String?
    var size: CGFloat = 96

    init(member: TMDbCastMember, size: CGFloat = 96) {
        id = member.id
        name = member.name
        profilePath = member.profilePath
        character = member.character
        self.size = size
    }

    init(id: Int, name: String, profilePath: String?, character: String? = nil, size: CGFloat = 96) {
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
                .font(.system(size: Theme.TextSize.control, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .frame(width: size + 24)

            if let character, !character.isEmpty {
                Text(character)
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .frame(width: size + 24)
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

/// Horizontal shelf card: the still fills the card and the copy sits on a scrim
/// at the bottom, the way Apple TV presents episodes.
struct EpisodeShelfCard: View {
    let episode: Episode
    let guide: TMDbSeasonEpisode?
    let playing: Bool
    let seriesTitle: String
    let seriesID: String
    let artwork: URL?

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    private var resume: ResumeEntry? {
        library.resumeEntry(kind: .series, itemID: episode.id)
    }

    private var title: String {
        guide?.name.nonEmpty ?? episode.title
    }

    private var synopsis: String? {
        guide?.overview?.nonEmpty ?? episode.info?.plot?.nonEmpty
    }

    private var runtime: String? {
        if let minutes = guide?.runtime { return "\(minutes)m" }
        return RuntimeText.label(episode.info?.duration)
    }

    private var stillURL: URL? {
        TMDbService.imageURL(path: guide?.stillPath, size: "w500")
            ?? episode.info?.image.flatMap(URL.init(string:))
    }

    var body: some View {
        Button {
            state.playEpisode(episode, seriesTitle: seriesTitle, seriesID: seriesID, artwork: artwork)
        } label: {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(url: stillURL, contentMode: .fill, showsProgress: false, cacheScope: state.artworkCacheScope)
                    .frame(width: 292, height: 300)

                LinearGradient(
                    colors: [.clear, .black.opacity(0.35), .black.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text("EPISODE \(episode.episodeNum)")
                        .font(.system(size: Theme.TextSize.micro, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.55))

                    Text(title)
                        .font(.system(size: Theme.TextSize.title, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if let synopsis {
                        Text(synopsis)
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "play.fill")
                            .font(.system(size: Theme.TextSize.micro, weight: .bold))
                        Text(runtime ?? "—")
                            .monospacedDigit()

                        if playing {
                            Text("· Playing").foregroundStyle(Theme.accentSoft)
                        } else if resume?.isFinished == true {
                            Text("· Watched").foregroundStyle(Theme.accentSoft)
                        } else if let resume, resume.position > 0 {
                            Text("· \(Int(resume.progress * 100))%").foregroundStyle(Theme.accentSoft)
                        }
                    }
                    .font(.system(size: Theme.TextSize.meta, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.top, Theme.Space.hairline)
                }
                .padding(Theme.Space.lgPlus)
            }
            .frame(width: 292, height: 300)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                    .stroke(playing ? Theme.accent : Theme.stroke, lineWidth: playing ? 1.5 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title). Episode \(episode.episodeNum). \(synopsis ?? "")")
    }
}
