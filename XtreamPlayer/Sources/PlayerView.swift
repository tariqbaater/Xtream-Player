import SwiftUI
import AVKit
import Combine

struct PlayerView: View {
    let item: PlayerItem
    var onClose: () -> Void

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    @StateObject private var model: PlayerModel
    @State private var showURL = false
    @State private var showEpisodes = false
    @State private var series: SeriesDetail?
    @State private var seriesError: String?
    @State private var seriesLoading = false
    @State private var season: Int?

    init(item: PlayerItem, onClose: @escaping () -> Void) {
        self.item = item
        self.onClose = onClose
        _model = StateObject(wrappedValue: PlayerModel(url: item.url, startAt: item.startAt))
    }

    private var isSeriesEpisode: Bool { item.seriesID != nil }

    var body: some View {
        ZStack {
            Color.black

            PlayerSurface(player: model.player)

            VStack(spacing: 0) {
                topBar
                Spacer()
                if let error = model.error {
                    errorCard(error)
                }
                Spacer()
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
        }
        .onAppear {
            model.onProgress = recordProgress
            model.start()
            if isSeriesEpisode { Task { await loadSeries() } }
        }
        .onDisappear { model.stop() }
        .onExitCommand(perform: onClose)
        .animation(.easeInOut(duration: 0.2), value: showEpisodes)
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
                showURL.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.14), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Stream URL")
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
        .overlay(alignment: .bottom) {
            if showURL {
                Text(item.url.absoluteString)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
            }
        }
    }

    private var isLiveItem: Bool { item.kind == .live }

    private var isFavorite: Bool {
        library.isFavorite(kind: item.kind, itemID: item.itemID)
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
            series = try await state.seriesDetail(id: id)
        } catch {
            seriesError = state.message(for: error)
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
            Text("AVFoundation plays HLS and MP4. Streams in MPEG-TS or MKV need a VLC-based player.")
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

// MARK: - AVPlayer hosting

private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        view.allowsPictureInPicturePlayback = true
        view.showsFullScreenToggleButton = true
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

// MARK: - Playback model

final class PlayerModel: ObservableObject {
    let player: AVPlayer
    @Published var error: String?
    var onProgress: ((Double, Double) -> Void)?

    private var statusObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var lastPosition: Double = 0
    private var lastDuration: Double = 0
    private let startAt: Double?

    init(url: URL, startAt: Double?) {
        self.startAt = startAt
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        player = AVPlayer(playerItem: item)

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let description = item.error?.localizedDescription ?? "The player could not open this stream."
            DispatchQueue.main.async {
                self?.error = description
            }
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 10, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            let position = time.seconds
            let duration = self.player.currentItem?.duration.seconds ?? 0
            guard position.isFinite, position > 0 else { return }
            self.lastPosition = position
            if duration.isFinite, duration > 1 { self.lastDuration = duration }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let duration = self.player.currentItem?.duration.seconds ?? self.lastDuration
            self.onProgress?(duration.isFinite ? duration : self.lastPosition, duration)
        }
    }

    func start() {
        error = nil
        if let startAt, startAt > 20 {
            player.seek(
                to: CMTime(seconds: startAt, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        }
        player.play()
    }

    func stop() {
        player.pause()
        if lastPosition > 0 {
            onProgress?(lastPosition, lastDuration)
        }
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player.replaceCurrentItem(with: nil)
    }

    deinit {
        statusObservation?.invalidate()
    }
}
