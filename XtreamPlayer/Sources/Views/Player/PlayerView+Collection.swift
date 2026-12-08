import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Collection movies

    @ViewBuilder
    var collectionPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(item.collectionTitle ?? "Collection")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(collectionItems.count) movies · release order")
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Button { showCollection = false } label: {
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

            if collectionItems.isEmpty {
                StateView(
                    icon: "tray",
                    title: "No movies in this collection",
                    message: "The collection queue was rebuilt while this player was open."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: Theme.Space.tiny) {
                        ForEach(Array(collectionItems.enumerated()), id: \.element.id) { index, movie in
                            collectionRow(index: index + 1, movie: movie)
                        }
                    }
                    .padding(.vertical, Theme.Space.sm)
                }
            }
        }
        .themeGlass(.panel, shape: Rectangle())
    }

    func collectionRow(index: Int, movie: CatalogItem) -> some View {
        let active = movie.id == item.itemID
        let resume = library.resumeEntry(kind: .movie, itemID: movie.id)
        return Button {
            play(movie)
            showCollection = false
        } label: {
            HStack(alignment: .top, spacing: Theme.Space.lg) {
                Text(String(format: "%02d", index))
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold, design: .monospaced))
                    .foregroundStyle(active ? Theme.accentSoft : .white.opacity(0.4))
                    .frame(width: 22, alignment: .trailing)

                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(movie.title)
                        .font(.system(size: Theme.TextSize.row, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .white : Theme.textHover)
                        .lineLimit(1)
                    HStack(spacing: Theme.Space.xsPlus) {
                        if let year = movie.year {
                            Text(String(year))
                        }
                        if active {
                            Text("Playing").foregroundStyle(Theme.accentSoft)
                        } else if let resume, !resume.isFinished, resume.position > 0 {
                            Text("Resume \(timeLabel(resume.position))").foregroundStyle(.white.opacity(0.45))
                        } else if library.isFavorite(movie) {
                            Text("Favorite").foregroundStyle(Theme.favorite)
                        }
                    }
                    .font(.system(size: Theme.TextSize.captionPlus))
                    .foregroundStyle(.white.opacity(0.5))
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
}
