import SwiftUI
import AVKit
import Combine

struct PlayerView: View {
    let item: PlayerItem
    var onClose: () -> Void

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    @StateObject private var model: PlayerModel
    @State private var showInfo = false
    @State private var showEpisodes = false
    @State private var series: SeriesDetail?
    @State private var seriesError: String?
    @State private var seriesLoading = false
    @State private var season: Int?
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var meta: Meta?
    @State private var metaLoading = false

    init(item: PlayerItem, onClose: @escaping () -> Void) {
        self.item = item
        self.onClose = onClose
        _model = StateObject(wrappedValue: PlayerModel(url: item.url, startAt: item.startAt))
    }

    private var isSeriesEpisode: Bool { item.seriesID != nil }

    var body: some View {
        ZStack {
            Color.black

            switch model.engine {
            case .av:
                if let player = model.avPlayer {
                    AVPlayerSurface(player: player)
                }
            case .vlc:
                if let player = model.vlcPlayer {
                    VLCVideoSurface(player: player)
                }
            }

            VStack(spacing: 0) {
                topBar
                Spacer()
                if let error = model.error {
                    errorCard(error)
                }
                Spacer()
                if model.engine == .vlc, model.error == nil {
                    transportBar
                }
            }

            if showEpisodes {
                HStack(spacing: 0) {
                    Spacer()
                    episodePanel
                        .frame(width: 340)
                        .background(.black.opacity(0.92))
                        .overlay(alignment: .leading) { Divider().overlay(.white.opacity(0.1)) }
                        .transition(.move(edge: .trailing))
                }
            }

            if showInfo {
                infoOverlay
            }
        }
        .onAppear {
            model.onProgress = recordProgress
            model.start()
            if isSeriesEpisode { Task { await loadSeries() } }
            if item.kind == .movie { Task { await loadMovieInfo() } }
        }
        .onDisappear { model.stop() }
        .onExitCommand(perform: onClose)
        .animation(.easeInOut(duration: 0.2), value: showEpisodes)
        .animation(.easeInOut(duration: 0.16), value: showInfo)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.14), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close player (Esc)")

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }

            Spacer()

            if !isLiveItem {
                Button {
                    library.toggleFavorite(
                        CatalogItem(
                            id: item.itemID,
                            kind: item.kind,
                            title: item.title,
                            subtitle: item.subtitle,
                            image: item.artwork,
                            categoryID: nil,
                            ext: item.ext
                        )
                    )
                } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isFavorite ? Color(red: 0.98, green: 0.82, blue: 0.31) : .white.opacity(0.85))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.14), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "Remove from favorites" : "Add to favorites")
            }

            if isSeriesEpisode {
                Button {
                    showEpisodes.toggle()
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(showEpisodes ? 0.28 : 0.14), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Episodes")
            }

            Button {
                showInfo.toggle()
            } label: {
                Image(systemName: showInfo ? "info.circle.fill" : "info.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(showInfo ? 0.28 : 0.14), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Details")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 26)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.8), .black.opacity(0.0)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var isLiveItem: Bool { item.kind == .live }

    private var isFavorite: Bool {
        library.isFavorite(kind: item.kind, itemID: item.itemID)
    }

    // MARK: VLC transport

    /// libVLC has no built-in control bar, so the VLC engine gets its own.
    /// Skip, episode stepping and full screen are here because VLC provides no
    /// native equivalents when it draws into a plain NSView.
    private var transportBar: some View {
        VStack(spacing: 6) {
            if model.duration > 1, !isLiveItem {
                Slider(
                    value: Binding(
                        get: { scrubbing ? scrubPosition : model.position },
                        set: { scrubPosition = $0 }
                    ),
                    in: 0...max(model.duration, 1),
                    onEditingChanged: { editing in
                        scrubbing = editing
                        if !editing {
                            model.seek(to: scrubPosition)
                        }
                    }
                )
                .tint(Theme.accent)
            }

            HStack(spacing: 6) {
                if isSeriesEpisode {
                    transportButton("backward.end.fill", help: "Previous episode",
                                    enabled: previousEpisode != nil) {
                        if let episode = previousEpisode { play(episode) }
                    }
                }

                if !isLiveItem {
                    transportButton("gobackward.10", help: "Back 10 seconds") {
                        model.skip(by: -10)
                    }
                }

                Button {
                    model.togglePlayPause()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.14), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(model.isPlaying ? "Pause" : "Play")
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

                if !isLiveItem {
                    transportButton("goforward.10", help: "Forward 10 seconds") {
                        model.skip(by: 10)
                    }
                }

                if isSeriesEpisode {
                    transportButton("forward.end.fill", help: "Next episode",
                                    enabled: nextEpisode != nil) {
                        if let episode = nextEpisode { play(episode) }
                    }
                }

                if !isLiveItem {
                    Text(timeLabel(scrubbing ? scrubPosition : model.position))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.leading, 6)
                    Text("/")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.35))
                    Text(timeLabel(model.duration))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                } else {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.accent).frame(width: 5, height: 5)
                        Text("LIVE")
                            .font(.system(size: 9.5, weight: .heavy))
                            .tracking(0.6)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.leading, 8)
                }

                Spacer()

                transportButton("arrow.up.left.and.arrow.down.right", help: "Full screen") {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                }

                transportButton(
                    model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    help: model.isMuted ? "Unmute" : "Mute"
                ) {
                    model.toggleMute()
                }

                Text("VLC")
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.0), .black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func transportButton(
        _ symbol: String,
        help: String,
        size: CGFloat = 12,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.85 : 0.28))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: Episode stepping

    /// Every episode of the series, in season/episode order.
    private var allEpisodes: [Episode] {
        guard let series else { return [] }
        return series.sortedSeasons.flatMap { series.episodes(in: $0) }
    }

    private var episodeIndex: Int? {
        allEpisodes.firstIndex { $0.id == item.itemID }
    }

    private var previousEpisode: Episode? {
        guard let index = episodeIndex, index > 0 else { return nil }
        return allEpisodes[index - 1]
    }

    private var nextEpisode: Episode? {
        guard let index = episodeIndex, index + 1 < allEpisodes.count else { return nil }
        return allEpisodes[index + 1]
    }

    private var currentEpisode: Episode? {
        guard let index = episodeIndex else { return nil }
        return allEpisodes[index]
    }

    private func play(_ episode: Episode) {
        state.playEpisode(
            episode,
            seriesTitle: item.seriesTitle ?? "",
            seriesID: item.seriesID,
            artwork: item.artwork
        )
    }

    // MARK: Details

    /// Normalised description shown by the ⓘ panel. Series, movies and live
    /// channels all land in this shape so the panel has one code path.
    private struct Meta {
        var plot: String?
        var genres: String?
        var cast: String?
        var director: String?
        var year: String?
        var released: String?
        var rating: String?
        var duration: String?
        var poster: URL?

        init(series: SeriesMeta?, episode: Episode?, fallbackArtwork: URL?) {
            plot = episode?.info?.plot?.nonEmpty ?? series?.plot?.nonEmpty
            genres = series?.genre?.nonEmpty
            cast = series?.cast?.nonEmpty
            released = series?.releaseDate?.nonEmpty
            rating = series?.rating?.nonEmpty
            year = Self.year(from: series?.releaseDate)
            duration = episode?.info?.duration?.nonEmpty
            poster = (series?.cover ?? series?.backdropPath).flatMap(URL.init(string:)) ?? fallbackArtwork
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
            poster = (movie?.poster).flatMap(URL.init(string:)) ?? fallbackArtwork
        }

        init() {}

        private static func year(from date: String?) -> String? {
            guard let date, date.count >= 4 else { return nil }
            let prefix = date.prefix(4)
            return prefix.allSatisfy(\.isNumber) ? String(prefix) : nil
        }
    }

    private var infoOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showInfo = false }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("Details")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button { showInfo = false } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .background(.white.opacity(0.12), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().overlay(.white.opacity(0.1))

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 14) {
                            poster

                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .fixedSize(horizontal: false, vertical: true)

                                if let subtitle = item.subtitle, !subtitle.isEmpty,
                                   subtitle != item.title {
                                    Text(subtitle)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.white.opacity(0.5))
                                        .fixedSize(horizontal: false, vertical: true)
                                }

                                HStack(spacing: 8) {
                                    if let year = meta?.year { chip(year) }
                                    if let rating = meta?.rating, let value = Double(rating) {
                                        HStack(spacing: 3) {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 8))
                                                .foregroundStyle(Color(red: 0.98, green: 0.82, blue: 0.31))
                                            Text(String(format: "%.1f", value))
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.85))
                                        }
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(.white.opacity(0.1), in: Capsule())
                                    }
                                    if let duration = meta?.duration?.nonEmpty ?? (isLiveItem ? nil : timeLabel(model.duration)) {
                                        chip(duration)
                                    }
                                    if isLiveItem { chip("LIVE") }
                                }

                                if let genres = meta?.genres {
                                    Text(genres)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Theme.accentSoft)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            Spacer(minLength: 0)
                        }

                        if (metaLoading || (isSeriesEpisode && seriesLoading)) && meta == nil {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small).tint(.white)
                                Text("Loading details…")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        } else if let plot = meta?.plot {
                            Text(plot)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Your provider didn't include a description for this title.")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.45))
                        }

                        if let cast = meta?.cast, !cast.isEmpty {
                            detailRow("Cast", cast)
                        }
                        if let director = meta?.director, !director.isEmpty {
                            detailRow("Director", director)
                        }
                        if let released = meta?.released, !released.isEmpty {
                            detailRow("Released", released)
                        }

                        detailRow("Stream", item.url.absoluteString, monospaced: true)
                    }
                    .padding(16)
                }
            }
            .frame(width: 600, height: 520)
            .background(Theme.background.opacity(0.98), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(.white.opacity(0.12))
            )
            .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
        }
        .transition(.opacity)
    }

    @ViewBuilder
    private var poster: some View {
        if let url = meta?.poster {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    posterPlaceholder
                }
            }
            .frame(width: 130, height: 195)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        } else {
            posterPlaceholder
                .frame(width: 130, height: 195)
        }
    }

    private var posterPlaceholder: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(.white.opacity(0.07))
            .overlay {
                Image(systemName: "film")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.25))
            }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.white.opacity(0.1), in: Capsule())
    }

    private func detailRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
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

    // MARK: Episodes

    @ViewBuilder
    private var episodePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.seriesTitle ?? "Episodes")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let series, !series.sortedSeasons.isEmpty {
                        Text("\(series.sortedSeasons.count) season\(series.sortedSeasons.count == 1 ? "" : "s")")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                Spacer()
                Button { showEpisodes = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 22, height: 22)
                        .background(.white.opacity(0.12), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(14)

            Divider().overlay(.white.opacity(0.1))

            if seriesLoading {
                StateView(
                    icon: nil,
                    title: "Loading episodes…",
                    message: "Fetching seasons from your provider.",
                    spinner: true
                )
            } else if let seriesError {
                StateView(
                    icon: "exclamationmark.triangle",
                    title: "Couldn't load episodes",
                    message: seriesError,
                    actionTitle: "Try Again"
                ) {
                    Task { await loadSeries() }
                }
            } else if let series, !series.sortedSeasons.isEmpty {
                seasonBar(series)
                Divider().overlay(.white.opacity(0.1))
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(series.episodes(in: currentSeason(series))) { episode in
                            episodeRow(episode)
                        }
                    }
                    .padding(.vertical, 6)
                }
            } else {
                StateView(
                    icon: "tray",
                    title: "No episodes",
                    message: "This provider didn't return episodes for this series."
                )
            }
        }
        .background(Theme.background.opacity(0.96))
    }

    private func currentSeason(_ series: SeriesDetail) -> Int {
        if let season, series.sortedSeasons.contains(season) { return season }
        if let itemSeason = item.season, series.sortedSeasons.contains(itemSeason) { return itemSeason }
        return series.sortedSeasons.first ?? 1
    }

    private func seasonBar(_ series: SeriesDetail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(series.sortedSeasons, id: \.self) { value in
                    let active = currentSeason(series) == value
                    Button { season = value } label: {
                        Text("S\(value)")
                            .font(.system(size: 11, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .black : .white.opacity(0.75))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(active ? Color.white : Color.white.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func episodeRow(_ episode: Episode) -> some View {
        let active = episode.id == item.itemID
        let resume = library.resumeEntry(kind: .series, itemID: episode.id)
        return Button {
            state.playEpisode(
                episode,
                seriesTitle: item.seriesTitle ?? "",
                seriesID: item.seriesID,
                artwork: item.artwork
            )
            showEpisodes = false
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(String(format: "%02d", episode.episodeNum))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(active ? Theme.accentSoft : .white.opacity(0.4))
                    .frame(width: 22, alignment: .trailing)

                VStack(alignment: .leading, spacing: 2) {
                    Text(episode.title)
                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .white : .white.opacity(0.85))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        if active {
                            Text("Playing").foregroundStyle(Theme.accentSoft)
                        } else if let resume, !resume.isFinished {
                            Text("Resume \(timeLabel(resume.position))").foregroundStyle(.white.opacity(0.45))
                        } else if let duration = episode.info?.duration, !duration.isEmpty {
                            Text(duration).foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .font(.system(size: 9.5))
                }

                Spacer(minLength: 0)

                if active {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.accentSoft)
                        .padding(.top, 3)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? Color.white.opacity(0.09) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }

    private func timeLabel(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    private func loadSeries() async {
        guard let id = item.seriesID else { return }
        seriesLoading = true
        seriesError = nil
        defer { seriesLoading = false }
        do {
            let detail = try await state.seriesDetail(id: id)
            series = detail
            meta = Meta(series: detail.info, episode: currentEpisode, fallbackArtwork: item.artwork)
        } catch {
            seriesError = state.message(for: error)
        }
    }

    private func loadMovieInfo() async {
        metaLoading = true
        defer { metaLoading = false }
        do {
            let detail = try await state.movieDetail(id: item.itemID)
            meta = Meta(movie: detail.info, fallbackArtwork: item.artwork)
        } catch {
            // Details are a nicety: playback must not depend on them.
            meta = Meta(movie: nil, fallbackArtwork: item.artwork)
        }
    }

    // MARK: Progress

    private func recordProgress(_ position: Double, _ duration: Double) {
        guard item.kind != .live else { return }
        library.record(
            kind: item.kind,
            itemID: item.itemID,
            title: item.title,
            subtitle: item.seriesTitle ?? item.subtitle,
            image: item.artwork?.absoluteString,
            ext: item.ext,
            seriesID: item.seriesID,
            season: item.season,
            episodeNum: item.episodeNum,
            position: position,
            duration: duration
        )
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Theme.accentSoft)
            Text("This stream won't play")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Text("The stream may be offline, or your provider may already be using your one allowed connection.")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
        }
        .padding(22)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.white.opacity(0.12))
        )
    }
}
