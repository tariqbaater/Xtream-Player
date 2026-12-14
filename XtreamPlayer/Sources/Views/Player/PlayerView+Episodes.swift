import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Episode stepping

    var allEpisodes: [Episode] { orderedEpisodes }

    var previousEpisode: Episode? {
        guard let index = currentEpisodeIndex, index > 0 else { return nil }
        return orderedEpisodes[index - 1]
    }

    var nextEpisode: Episode? {
        guard let index = currentEpisodeIndex, index + 1 < orderedEpisodes.count else { return nil }
        return orderedEpisodes[index + 1]
    }

    var currentCollectionIndex: Int? {
        collectionItems.firstIndex { $0.id == item.itemID }
    }

    var previousCollectionItem: CatalogItem? {
        guard let index = currentCollectionIndex, index > 0 else { return nil }
        return collectionItems[index - 1]
    }

    var nextCollectionItem: CatalogItem? {
        guard let index = currentCollectionIndex, index + 1 < collectionItems.count else { return nil }
        return collectionItems[index + 1]
    }

    /// A finished episode's or movie's slot is replaced by its successor, so
    /// Continue Watching still points at the right place on return.
    var nextUpEntry: ResumeEntry? {
        if isCollectionMovie, let next = nextCollectionItem {
            return ResumeEntry(
                kind: .movie,
                itemID: next.id,
                title: next.title,
                subtitle: "Up Next · \(next.title)",
                image: next.image?.absoluteString,
                ext: next.ext,
                seriesID: nil,
                season: nil,
                episodeNum: nil,
                position: 0,
                duration: 1,
                collectionID: item.collectionID,
                collectionTitle: item.collectionTitle
            )
        }
        guard let next = nextEpisode else { return nil }
        let series = item.seriesTitle?.showTitle ?? ""
        let label = "S\(next.season) · E\(next.episodeNum)"
        return ResumeEntry(
            kind: .series,
            itemID: next.id,
            title: next.title,
            subtitle: series.isEmpty ? "Up Next · \(label)" : "Up Next · \(series) — \(label)",
            image: item.artwork?.absoluteString,
            ext: next.containerExtension,
            seriesID: item.seriesID,
            season: next.season,
            episodeNum: next.episodeNum,
            position: 0,
            duration: 1
        )
    }

    var currentEpisode: Episode? {
        guard let index = currentEpisodeIndex else { return nil }
        return orderedEpisodes[index]
    }

    func play(_ episode: Episode, automatic: Bool = false) {
        state.playEpisode(
            episode,
            seriesTitle: item.seriesTitle ?? "",
            seriesID: item.seriesID,
            artwork: item.artwork,
            automatic: automatic
        )
    }

    /// Switch to the offered episode once the autoplay countdown runs out.
    /// Autoplay adds to the chain; an explicit **Play Now** (see `playNow`)
    /// starts a fresh one.
    func playNext(_ episode: Episode) {
        guard !advancedToNext else { return }
        advancedToNext = true
        state.advanceAutoplayChain()
        play(episode, automatic: true)
    }

    func playNow(_ episode: Episode) {
        guard !advancedToNext else { return }
        advancedToNext = true
        state.resetAutoplayChain()
        play(episode)
    }

    func play(_ movie: CatalogItem, automatic: Bool = false) {
        guard let collectionID = item.collectionID else { return }
        state.playCollectionItem(collectionID: collectionID, itemID: movie.id, automatic: automatic)
    }

    func playNext(_ movie: CatalogItem) {
        guard !advancedToNext else { return }
        advancedToNext = true
        state.advanceAutoplayChain()
        play(movie, automatic: true)
    }

    func playNow(_ movie: CatalogItem) {
        guard !advancedToNext else { return }
        advancedToNext = true
        state.resetAutoplayChain()
        play(movie)
    }

    /// Auto-advance when the countdown reaches zero, even if VLC never emits a
    /// finish/end event (some streams stall at the last frame).
    func autoAdvanceUpNextIfNeeded() {
        guard shouldOfferUpNext, !needsStillWatchingCheck, remainingTime <= 0.5, !advancedToNext else { return }
        if isCollectionMovie, let next = nextCollectionItem {
            playNext(next)
        } else if let next = nextEpisode {
            playNext(next)
        }
    }
}
