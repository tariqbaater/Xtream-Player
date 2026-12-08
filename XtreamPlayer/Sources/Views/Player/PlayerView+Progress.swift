import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Progress

    func recordProgress(_ position: Double, _ duration: Double) {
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
            duration: duration,
            collectionID: item.collectionID,
            collectionTitle: item.collectionTitle,
            next: nextUpEntry
        )
    }

    func errorCard(_ message: String) -> some View {
        VStack(spacing: Theme.Space.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: Theme.TextSize.displayLarge))
                .foregroundStyle(Theme.warning)
            Text("This stream won't play")
                .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: Theme.TextSize.row))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Text("The stream may be offline, or your provider may already be using your one allowed connection.")
                .font(.system(size: Theme.TextSize.metaPlus))
                .foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
        }
        .padding(Theme.Space.jumbo)
        .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                .stroke(Theme.overlayStrong)
        )
    }
}
