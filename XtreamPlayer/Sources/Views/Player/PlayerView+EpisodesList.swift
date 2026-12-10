import SwiftUI

/// The in-player episode picker. Two panes: a season strip and episode list on
/// the left, the selected episode's still, facts and synopsis on the right.
/// Stills, canonical titles, runtimes and scores come from TMDb when a key is
/// set; provider data fills every gap.
struct EpisodePickerPanel: View {
    let series: SeriesDetail?
    let seriesTitle: String
    let seriesID: String?
    let currentEpisodeID: String
    let artwork: URL?
    let loading: Bool
    let error: String?
    let onPlay: (Episode) -> Void
    let onClose: () -> Void
    let onRetry: () -> Void

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    @State private var season: Int?
    @State private var selection: String?

    private var episodes: [Episode] {
        guard let series, let season else { return [] }
        return series.episodes(in: season)
    }

    private var selectedEpisode: Episode? {
        episodes.first { $0.id == selection } ?? episodes.first
    }

    private var catalogItem: CatalogItem? {
        guard let seriesID else { return nil }
        return state.catalogItem(kind: .series, id: seriesID)
    }

    private var guide: TMDbSeason? {
        guard let seriesID, let season else { return nil }
        return state.tmdbSeason(seriesID: seriesID, season: season)
    }

    private func guideEpisode(_ episode: Episode) -> TMDbSeasonEpisode? {
        guide?.episodes.first { $0.episodeNumber == episode.episodeNum }
    }

    private var certification: String? {
        guard let seriesID else { return nil }
        return state.tmdbCertification(seriesID: seriesID)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.stroke)

            if loading && series == nil {
                StateView(
                    icon: nil,
                    title: "Loading episodes…",
                    message: "Fetching seasons from your provider.",
                    spinner: true
                )
            } else if let error {
                StateView(
                    icon: "exclamationmark.triangle",
                    title: "Couldn't load episodes",
                    message: error,
                    actionTitle: "Try Again"
                ) {
                    onRetry()
                }
            } else if let series, !series.sortedSeasons.isEmpty {
                seasonStrip(series)
                Divider().overlay(Theme.stroke)

                HStack(spacing: 0) {
                    episodeList
                        .frame(width: 364)

                    Divider().overlay(Theme.stroke)

                    selectedPane
                        .frame(maxWidth: .infinity)
                }
            } else {
                StateView(
                    icon: "tray",
                    title: "No episodes",
                    message: "This provider didn't return episodes for this series."
                )
            }
        }
        .themeGlass(.panel, shape: Rectangle())
        .onAppear(perform: prepare)
        .onChange(of: series?.sortedSeasons) { _, _ in prepare() }
        .task(id: guideTaskID) {
            guard let catalogItem, let season else { return }
            state.loadSeasonIfNeeded(catalogItem, season: season)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Theme.Space.mdPlus) {
            Image(systemName: "play.rectangle")
                .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                .foregroundStyle(Theme.accentSoft)

            VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                Text("Select Episode")
                    .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                    .foregroundStyle(.white)
                Text(seriesTitle.showTitle ?? seriesTitle)
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }

            Spacer()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: Theme.TextSize.body, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 26, height: 26)
                    .themeGlass(.control, shape: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled(true)
            .help("Close")
            .accessibilityLabel("Close episode picker")
        }
        .padding(.horizontal, Theme.Space.xxlPlus)
        .padding(.vertical, Theme.Space.mdPlus)
    }

    // MARK: Seasons

    private func seasonStrip(_ series: SeriesDetail) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.sm) {
                    ForEach(series.sortedSeasons, id: \.self) { value in
                        let active = season == value
                        Button {
                            season = value
                            selection = nil
                        } label: {
                            Text("S\(value)")
                                .font(.system(size: Theme.TextSize.control, weight: active ? .semibold : .regular))
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(active ? Theme.onAccent : .white.opacity(0.75))
                                .padding(.horizontal, Theme.Space.lg)
                                .frame(height: 26)
                                .background(
                                    Capsule().fill(active ? Theme.accent : Theme.fillSelected)
                                )
                        }
                        .buttonStyle(.plain)
                        .id(value)
                    }
                }
                .padding(.horizontal, Theme.Space.xxlPlus)
                .padding(.vertical, Theme.Space.sm)
            }
            .onAppear {
                if let season { proxy.scrollTo(season, anchor: .center) }
            }
            .onChange(of: season) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeOut(duration: 0.16)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }

    // MARK: List

    private var episodeList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Theme.Space.xs) {
                    ForEach(episodes) { episode in
                        row(episode)
                            .id(episode.id)
                    }
                }
                .padding(Theme.Space.sm)
            }
            .onAppear {
                if let selectedEpisode {
                    proxy.scrollTo(selectedEpisode.id, anchor: .center)
                }
            }
        }
    }

    private func row(_ episode: Episode) -> some View {
        let isPlaying = episode.id == currentEpisodeID
        let isSelected = (selectedEpisode?.id ?? currentEpisodeID) == episode.id
        let item = guideEpisode(episode)
        let resume = library.resumeEntry(kind: .series, itemID: episode.id)

        return Button {
            selection = episode.id
        } label: {
            HStack(alignment: .center, spacing: Theme.Space.mdPlus) {
                still(for: episode, width: 76, height: 43)

                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text("\(String(format: "%02d", episode.episodeNum)). \(episodeName(episode, guide: item))")
                        .font(.system(size: Theme.TextSize.control, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    HStack(spacing: Theme.Space.xsPlus) {
                        Image(systemName: "clock")
                        Text(runtime(episode, guide: item))
                            .monospacedDigit()
                        if isPlaying {
                            Text("· Playing").foregroundStyle(Theme.accentSoft)
                        } else if let resume, resume.isFinished {
                            Text("· Watched").foregroundStyle(Theme.accentSoft)
                        } else if let resume, resume.position > 0 {
                            Text("· \(Int(resume.progress * 100))%").foregroundStyle(Theme.accentSoft)
                        }
                    }
                    .font(.system(size: Theme.TextSize.captionPlus))
                    .foregroundStyle(.white.opacity(0.45))

                    if let synopsis = synopsis(episode, guide: item) {
                        Text(synopsis)
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(.white.opacity(0.4))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: Theme.Space.xs)

                Button {
                    onPlay(episode)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Theme.accent))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled(true)
                .help("Play episode \(episode.episodeNum)")
                .accessibilityLabel("Play episode \(episode.episodeNum)")
            }
            .padding(Theme.Space.smPlus)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(isSelected ? Theme.fillQuiet : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .stroke(isSelected ? Theme.accent.opacity(0.8) : .clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: Selected episode

    @ViewBuilder
    private var selectedPane: some View {
        if let episode = selectedEpisode {
            let item = guideEpisode(episode)
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                still(for: episode, width: nil, height: 132)

                Text("\(episode.episodeNum). \(episodeName(episode, guide: item))")
                    .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: Theme.Space.md) {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: "clock")
                        Text(runtime(episode, guide: item)).monospacedDigit()
                    }
                    if let rating = item?.voteAverage, rating > 0 {
                        HStack(spacing: Theme.Space.xs) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(Theme.rating)
                            Text(String(format: "%.1f", rating)).monospacedDigit()
                        }
                    }
                    if let certification {
                        Text(certification)
                            .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                            .padding(.horizontal, Theme.Space.xsPlus)
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.xxs, style: .continuous)
                                    .stroke(.white.opacity(0.35), lineWidth: 1)
                            )
                    }
                }
                .font(.system(size: Theme.TextSize.metaPlus, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))

                if let synopsis = synopsis(episode, guide: item) {
                    Text(synopsis)
                        .font(.system(size: Theme.TextSize.metaPlus))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button {
                    onPlay(episode)
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "play.fill")
                            .font(.system(size: Theme.TextSize.body, weight: .bold))
                        Text(episode.id == currentEpisodeID ? "Playing" : "Play Episode")
                            .font(.system(size: Theme.TextSize.body, weight: .semibold))
                    }
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                            .fill(Theme.accent)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled(true)
            }
            .padding(Theme.Space.mdPlus)
        }
    }

    // MARK: Pieces

    private func still(for episode: Episode, width: CGFloat?, height: CGFloat) -> some View {
        let url = TMDbService.imageURL(path: guideEpisode(episode)?.stillPath, size: "w300")
            ?? episode.info?.image.flatMap(URL.init(string:))

        return RemoteImage(url: url, contentMode: .fill, showsProgress: false, cacheScope: state.artworkCacheScope)
            .frame(maxWidth: width ?? .infinity, maxHeight: height)
            .frame(height: height)
            .background(Theme.Cinematic.tile)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .stroke(Theme.stroke, lineWidth: 0.5)
            )
    }

    private func episodeName(_ episode: Episode, guide: TMDbSeasonEpisode?) -> String {
        guide?.name.nonEmpty ?? episode.title
    }

    private func synopsis(_ episode: Episode, guide: TMDbSeasonEpisode?) -> String? {
        guide?.overview?.nonEmpty ?? episode.info?.plot?.nonEmpty
    }

    private func runtime(_ episode: Episode, guide: TMDbSeasonEpisode?) -> String {
        if let minutes = guide?.runtime { return "\(minutes) min" }
        return RuntimeText.label(episode.info?.duration) ?? "—"
    }

    private var guideTaskID: String {
        "\(seriesID ?? "-")|\(season ?? 0)"
    }

    private func prepare() {
        guard let series else { return }
        if season == nil {
            season = series.sortedSeasons.first { $0 == itemSeason } ?? series.sortedSeasons.first
        }
        if selection == nil {
            let current = series.sortedSeasons
                .flatMap { series.episodes(in: $0) }
                .first { $0.id == currentEpisodeID }
            season = current.map(\.season) ?? season
            selection = currentEpisodeID
        }
    }

    /// Season of the episode that is currently playing, when the picker opens.
    private var itemSeason: Int? {
        series?.sortedSeasons.first { seasonNumber in
            series?.episodes(in: seasonNumber).contains { $0.id == currentEpisodeID } ?? false
        }
    }
}


extension PlayerView {
    /// Popover content: the two-pane picker, wired to the player's own season
    /// load and playback.
    @ViewBuilder
    var episodePanel: some View {
        EpisodePickerPanel(
            series: series,
            seriesTitle: item.seriesTitle ?? "Episodes",
            seriesID: item.seriesID,
            currentEpisodeID: item.itemID,
            artwork: item.artwork,
            loading: seriesLoading,
            error: seriesError,
            onPlay: { episode in
                play(episode)
                showEpisodes = false
            },
            onClose: { showEpisodes = false },
            onRetry: { Task { await loadSeries() } }
        )
    }

    /// Season/episode list for the picker and for episode stepping. Loaded once
    /// per player item; the body re-evaluates at the engine's tick rate, so the
    /// flattened order is cached in `orderedEpisodes`.
    func loadSeries() async {
        guard let id = item.seriesID else { return }
        seriesLoading = true
        seriesError = nil
        defer { seriesLoading = false }
        do {
            let detail = try await state.seriesDetail(id: id)
            let episodes = detail.sortedSeasons.flatMap { detail.episodes(in: $0) }
            orderedEpisodes = episodes
            currentEpisodeIndex = episodes.firstIndex { $0.id == item.itemID }
            series = detail
            meta = MediaInfo(series: detail.info, episode: currentEpisode, fallbackArtwork: item.artwork)
            // The top bar shows the episode's own name; TMDb is the only source
            // for a human-readable one when the provider repeats the show name.
            if let catalog = item.seriesID.flatMap({ state.catalogItem(kind: .series, id: $0) }),
               let episode = currentEpisode {
                state.loadSeasonIfNeeded(catalog, season: episode.season)
            }
        } catch {
            seriesError = state.message(for: error)
        }
    }

    func loadMovieInfo() async {
        metaLoading = true
        defer { metaLoading = false }
        do {
            let detail = try await state.movieDetail(id: item.itemID)
            meta = MediaInfo(movie: detail.info, fallbackArtwork: item.artwork)
        } catch {
            // Details are a nicety: playback must not depend on them.
            meta = MediaInfo(movie: nil, fallbackArtwork: item.artwork)
        }
    }

    /// Cached once: the transport bar re-renders at the engine's tick rate.
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    /// Local wall-clock time at which the remaining stream should finish.
    /// Follows the drag target while scrubbing so the estimate tracks the bubble.
    var endTimeLabel: String? {
        guard !isLiveItem, model.duration > 1 else { return nil }
        let position = scrubbing ? scrubPosition : model.position
        let remaining = max(model.duration - position, 0)
        return Self.clockFormatter.string(from: Date().addingTimeInterval(remaining))
    }

    func timeLabel(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
