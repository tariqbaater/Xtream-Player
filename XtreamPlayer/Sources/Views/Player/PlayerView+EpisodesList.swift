import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Episodes

    @ViewBuilder
    var episodePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(item.seriesTitle ?? "Episodes")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let series, !series.sortedSeasons.isEmpty {
                        Text("\(series.sortedSeasons.count) season\(series.sortedSeasons.count == 1 ? "" : "s")")
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                Spacer()
                Button { showEpisodes = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 22, height: 22)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled(true)
            }
            .padding(Theme.Space.xxl)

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
                    LazyVStack(spacing: Theme.Space.tiny) {
                        ForEach(series.episodes(in: currentSeason(series))) { episode in
                            episodeRow(episode)
                        }
                    }
                    .padding(.vertical, Theme.Space.sm)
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
    }

    func currentSeason(_ series: SeriesDetail) -> Int {
        if let season, series.sortedSeasons.contains(season) { return season }
        if let itemSeason = item.season, series.sortedSeasons.contains(itemSeason) { return itemSeason }
        return series.sortedSeasons.first ?? 1
    }

    func seasonBar(_ series: SeriesDetail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.smPlus) {
                ForEach(series.sortedSeasons, id: \.self) { value in
                    let active = currentSeason(series) == value
                    Button { season = value } label: {
                        Text("S\(value)")
                            .font(.system(size: Theme.TextSize.body, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .black : .white.opacity(0.75))
                            .padding(.horizontal, Theme.Space.lg)
                            .padding(.vertical, Theme.Space.xs)
                            .background(active ? Color.white : Theme.fillSelected, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.lg)
        }
    }

    func episodeRow(_ episode: Episode) -> some View {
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
            HStack(alignment: .top, spacing: Theme.Space.lg) {
                Text(String(format: "%02d", episode.episodeNum))
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold, design: .monospaced))
                    .foregroundStyle(active ? Theme.accentSoft : .white.opacity(0.4))
                    .frame(width: 22, alignment: .trailing)

                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(episode.title)
                        .font(.system(size: Theme.TextSize.row, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .white : Theme.textHover)
                        .lineLimit(1)
                    HStack(spacing: Theme.Space.xsPlus) {
                        Text("S\(episode.season) · E\(episode.episodeNum)")
                            .foregroundStyle(.white.opacity(0.5))
                        if active {
                            Text("Playing").foregroundStyle(Theme.accentSoft)
                        } else if let resume, !resume.isFinished, resume.position > 0 {
                            Text("Resume \(timeLabel(resume.position))").foregroundStyle(.white.opacity(0.45))
                        } else if let duration = episode.info?.duration, !duration.isEmpty {
                            Text(duration).foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .font(.system(size: Theme.TextSize.captionPlus))

                    if let plot = episode.info?.plot?.nonEmpty {
                        Text(plot)
                            .font(.system(size: Theme.TextSize.captionPlus))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Theme.Space.tiny)
                            .accessibilityLabel("Summary: \(plot)")
                    }
                }

                Spacer(minLength: 0)

                if active {
                    Image(systemName: "play.fill")
                        .font(.system(size: Theme.TextSize.micro))
                        .foregroundStyle(Theme.accentSoft)
                        .padding(.top, Theme.Space.tinyPlus)
                }
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.smPlus)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                    .fill(active ? Theme.fillHover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Space.sm)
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
}
