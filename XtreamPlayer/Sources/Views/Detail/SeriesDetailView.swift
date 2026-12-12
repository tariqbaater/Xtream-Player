import SwiftUI

struct SeriesDetailView: View {
    let item: CatalogItem
    /// Embedded inside the info dialog, the header offers a way back to the
    /// details instead of only closing the sheet.
    var embedded = false
    var onBack: (() -> Void)?

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var detail: SeriesDetail?
    @State private var error: String?
    @State private var isLoading = true
    @State private var season: Int?

    private var title: String {
        detail?.info?.name ?? item.title
    }

    private var currentSeason: Int? {
        if let season { return season }
        return detail?.sortedSeasons.first
    }

    private var episodes: [Episode] {
        guard let detail, let currentSeason else { return [] }
        return detail.episodes(in: currentSeason)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.stroke)
            content
        }
        .frame(width: embedded ? nil : Theme.Dialog.width,
               height: embedded ? nil : Theme.Dialog.height)
        .themeGlass(.panel, shape: Rectangle())
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: Theme.Space.xxxl) {
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Theme.Cinematic.tile)
                .frame(width: 116, height: 174)
                .overlay {
                    RemoteImage(url: item.image, contentMode: .fill)
                }
                .themeArtworkScrim(.card)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .stroke(Theme.stroke)
                )

            VStack(alignment: .leading, spacing: Theme.Space.md) {
                Text(title)
                    .font(.system(size: Theme.TextSize.displayWide, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)

                HStack(spacing: Theme.Space.sm) {
                    if let rating = detail?.info?.rating ?? item.subtitle, !rating.isEmpty {
                        chip("star.fill", RatingText.whole(rating) ?? rating)
                    }
                    if let genre = detail?.info?.genre, !genre.isEmpty {
                        chip(nil, genre)
                    }
                    if let release = detail?.info?.releaseDate, !release.isEmpty {
                        chip(nil, String(release.prefix(4)))
                    }
                    if let seasons = detail?.sortedSeasons.count, seasons > 0 {
                        chip(nil, "\(seasons) season\(seasons == 1 ? "" : "s")")
                    }
                }

                ScrollView {
                    Text(plotText)
                        .font(.system(size: Theme.TextSize.row))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 76)

                Spacer(minLength: 0)
            }

            Button {
                library.toggleFavorite(item)
            } label: {
                Image(systemName: library.isFavorite(item) ? "heart.fill" : "heart")
                    .font(.system(size: Theme.TextSize.body, weight: .bold))
                    .foregroundStyle(library.isFavorite(item)
                                     ? Theme.favorite
                                     : Theme.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(Theme.surfaceRaised, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(library.isFavorite(item) ? "Remove from favorites" : "Add to favorites")

            let watched = library.isWatched(item)
            Button {
                library.toggleWatched(item)
            } label: {
                Image(systemName: watched ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.system(size: Theme.TextSize.body, weight: .bold))
                    .foregroundStyle(watched ? Theme.success : Theme.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(Theme.surfaceRaised, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(watched ? "Mark as unwatched" : "Mark as watched")
            .accessibilityLabel(watched ? "Mark \(item.title) as unwatched" : "Mark \(item.title) as watched")

            if let onBack {
                Button(action: onBack) {
                    HStack(spacing: Theme.Space.xsPlus) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: Theme.TextSize.caption, weight: .bold))
                        Text("Details")
                            .font(.system(size: Theme.TextSize.body, weight: .medium))
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.mdPlus)
                    .padding(.vertical, Theme.Space.xsPlus)
                    .background(Theme.surfaceRaised, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Back to details")
            } else {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: Theme.TextSize.body, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(Theme.surfaceRaised, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }
        }
        .padding(Theme.Space.xxxlPlus)
    }

    private var plotText: String {
        if let plot = detail?.info?.plot, !plot.isEmpty { return plot }
        return "No description available for this series."
    }

    private func chip(_ icon: String?, _ text: String) -> some View {
        HStack(spacing: Theme.Space.xs) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: Theme.TextSize.micro, weight: .bold))
                    .foregroundStyle(Theme.accentSoft)
            }
            Text(text)
                .font(.system(size: Theme.TextSize.meta, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, Theme.Space.smPlus)
        .padding(.vertical, Theme.Space.tinyPlus)
        .background(Theme.fillCapsule, in: Capsule())
    }

    // MARK: Body

    @ViewBuilder
    private var content: some View {
        if isLoading {
            StateView(
                icon: nil,
                title: "Loading series…",
                message: "Fetching seasons and episodes.",
                spinner: true
            )
        } else if let error {
            StateView(
                icon: "exclamationmark.triangle",
                title: "Couldn't load episodes",
                message: error,
                actionTitle: "Try Again"
            ) {
                Task { await load() }
            }
        } else if let detail, !detail.sortedSeasons.isEmpty {
            VStack(spacing: 0) {
                seasonPicker(detail)
                Divider().overlay(Theme.stroke)
                episodeList
            }
        } else {
            StateView(
                icon: "tray",
                title: "No episodes",
                message: "This provider didn't return any episodes for this series."
            )
        }
    }

    private func seasonPicker(_ detail: SeriesDetail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.smPlus) {
                ForEach(detail.sortedSeasons, id: \.self) { value in
                    let selected = currentSeason == value
                    Button {
                        season = value
                    } label: {
                        Text("Season \(value)")
                            .font(.system(size: Theme.TextSize.row, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .white : Theme.textSecondary)
                            .padding(.horizontal, Theme.Space.lgPlus)
                            .padding(.vertical, Theme.Space.xsPlus)
                            .background(
                                Capsule()
                                    .fill(selected ? AnyShapeStyle(Theme.accentGradient)
                                                   : AnyShapeStyle(Theme.fillCapsule))
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Theme.Space.xxxlPlus)
            .padding(.vertical, Theme.Space.xl)
        }
    }

    private var episodeList: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Space.xs) {
                ForEach(episodes) { episode in
                    episodeRow(episode)
                }
            }
            .padding(.horizontal, Theme.Space.xxlPlus)
            .padding(.vertical, Theme.Space.xl)
        }
    }

    private func episodeRow(_ episode: Episode) -> some View {
        Button {
            state.playEpisode(episode, seriesTitle: title, seriesID: item.id, artwork: item.image)
            dismiss()
        } label: {
            HStack(spacing: Theme.Space.xl) {
                Text(String(format: "%02d", episode.episodeNum))
                    .font(.system(size: Theme.TextSize.body, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 24, alignment: .trailing)

                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(episode.title)
                        .font(.system(size: Theme.TextSize.control, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let plot = episode.info?.plot, !plot.isEmpty {
                        Text(plot)
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if let resume = library.resumeEntry(kind: .series, itemID: episode.id),
                   !resume.isFinished, resume.position > 0 {
                    Text("\(Int(resume.progress * 100))%")
                        .font(.system(size: Theme.TextSize.captionPlus, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.accentSoft)
                }

                if let duration = episode.info?.duration, !duration.isEmpty {
                    Text(duration)
                        .font(.system(size: Theme.TextSize.meta, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }

                Image(systemName: "play.circle.fill")
                    .font(.system(size: Theme.TextSize.title))
                    .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, Theme.Space.lg)
            .padding(.vertical, Theme.Space.smPlus)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                    .fill(Theme.fillSubtle)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Loading

    private func load() async {
        isLoading = true
        error = nil
        do {
            let result = try await state.seriesDetail(id: item.id)
            detail = result
            season = result.sortedSeasons.first
        } catch {
            self.error = state.message(for: error)
        }
        isLoading = false
    }
}
