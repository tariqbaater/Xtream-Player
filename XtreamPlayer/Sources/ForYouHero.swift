import SwiftUI

/// The Apple TV-style first shelf on Movies and Series. One suggestion fills
/// the frame; chevrons, dots and a gentle timer move through the shortlist.
private enum HeroControl: Hashable {
    case previous
    case next
    case play
    case pause
    case info
    case dot(Int)
}

struct ForYouHero: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var pager = HeroPager()
    @FocusState private var focusedControl: HeroControl?

    let items: [CatalogItem]

    private var animation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.45)
    }

    private var current: CatalogItem? {
        items.indices.contains(pager.index) ? items[pager.index] : nil
    }

    private var itemIDs: String {
        items.map(\.id).joined(separator: "|")
    }

    var body: some View {
        Group {
            if let item = current {
                let details = state.heroDetails(for: item)

                // Explicit, measured frames matter here. A portrait series
                // poster has a tall intrinsic size; with `maxHeight: .infinity`
                // it grew the ZStack and pushed the copy below the clipped
                // hero frame, so the title and buttons vanished. Pin every
                // layer to the size the frame actually proposes.
                GeometryReader { geo in
                    ZStack {
                        backdrop(for: item, details: details)
                            .frame(width: geo.size.width, height: geo.size.height)

                        scrims
                            .frame(width: geo.size.width, height: geo.size.height)

                        metadata(for: item, details: details)
                            .frame(
                                width: geo.size.width,
                                height: geo.size.height,
                                alignment: .bottomLeading
                            )

                        if items.count > 1 {
                            // Spacers keep the hit area to the buttons
                            // themselves; the rest opens the details sheet.
                            HStack {
                                chevron(
                                    systemName: "chevron.left",
                                    label: "Previous title",
                                    control: .previous
                                ) { pager.move(by: -1) }

                                Spacer()

                                chevron(
                                    systemName: "chevron.right",
                                    label: "Next title",
                                    control: .next
                                ) { pager.move(by: 1) }
                            }
                            .padding(.horizontal, 24)
                            .frame(width: geo.size.width, height: geo.size.height)

                            controls
                                .frame(
                                    width: geo.size.width,
                                    height: geo.size.height,
                                    alignment: .bottom
                                )
                        }
                    }
                }
                .frame(height: 600)
                .clipped()
                .accessibilityElement(children: .contain)
                .onHover { pager.setPause(.hover, active: $0) }
                .animation(animation, value: pager.index)
                .task(id: itemIDs) { pager.configure(count: items.count) }
                .task(id: itemIDs) { state.requestHeroMetadata(for: items) }
                .onDisappear { pager.stop() }
                .onChange(of: focusedControl != nil) { _, newValue in
                    pager.setPause(.focus, active: newValue)
                }
                .onChange(of: state.playerItem != nil) { _, newValue in
                    pager.setPause(.playback, active: newValue)
                }
                .onChange(of: state.detailTarget != nil) { _, newValue in
                    pager.setPause(.sheet, active: newValue)
                }
            }
        }
    }

    // MARK: Layers

    @ViewBuilder
    private func backdrop(for item: CatalogItem, details: HeroDetails) -> some View {
        ZStack {
            if let backdrop = details.backdrop {
                RemoteImage(url: backdrop, contentMode: .fill, alignment: .top, showsProgress: false, cacheScope: state.artworkCacheScope)
            } else if let poster = item.image {
                // Panels without a landscape still deserve a full-bleed hero.
                // A blurred cover fills the frame; a quiet copy on the right
                // keeps the title recognisable without fighting the metadata.
                RemoteImage(url: poster, contentMode: .fill, alignment: .top, showsProgress: false, cacheScope: state.artworkCacheScope)
                    .blur(radius: 30)
                    .scaleEffect(1.14)
                RemoteImage(url: poster, contentMode: .fit, showsProgress: false, cacheScope: state.artworkCacheScope)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 72)
                    .opacity(0.32)
            } else {
                LinearGradient(
                    colors: [Theme.surfaceRaised, Theme.background],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        // The caller pins this layer to the hero's measured size; an
        // unbounded frame here would let a tall poster grow the ZStack again.
        .contentShape(Rectangle())
        .onTapGesture { state.showInfo(for: item) }
        .transition(.opacity)
        .id(item.id)
    }

    private var scrims: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.black.opacity(0.88),
                    Color.black.opacity(0.46),
                    Color.black.opacity(0.06)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                colors: [.clear, .clear, Theme.background.opacity(0.94)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func metadata(for item: CatalogItem, details: HeroDetails) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            Text(item.kind == .series ? "SERIES · FOR YOU" : "MOVIE · FOR YOU")
                .font(.system(size: Theme.TextSize.metaPlus, weight: .bold))
                .foregroundStyle(Theme.accentSoft)
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, Theme.Space.xs)
                .background(Theme.fillCapsule, in: Capsule())

            Text(item.title)
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(Theme.Cinematic.textOnArtwork)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

            Text(metaLine(for: item, details: details))
                .font(.system(size: Theme.TextSize.controlPlus, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)

            Text(details.plot?.nonEmpty ?? item.heroPlot?.nonEmpty ?? item.subtitle ?? "")
                .font(.system(size: Theme.TextSize.row))
                .foregroundStyle(Theme.Cinematic.textOnArtwork.opacity(0.88))
                .lineLimit(4)
                .frame(maxWidth: 620, alignment: .leading)

            HStack(spacing: Theme.Space.md) {
                Button {
                    state.activate(item)
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "play.fill")
                            .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        Text(item.progress == nil ? "Play" : "Resume")
                            .font(.system(size: Theme.TextSize.control, weight: .semibold))
                    }
                    .foregroundStyle(Color.black.opacity(0.88))
                    .padding(.horizontal, Theme.Space.xlPlus)
                    .padding(.vertical, Theme.Space.smPlus)
                    .background(Color.white, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focused($focusedControl, equals: .play)
                .accessibilityLabel(item.progress == nil ? "Play \(item.title)" : "Resume \(item.title)")
                .help(item.kind == .series ? "Choose an episode" : "Play this movie")

                Button {
                    state.showInfo(for: item)
                } label: {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: "info.circle")
                            .font(.system(size: Theme.TextSize.control))
                        Text("More Info")
                            .font(.system(size: Theme.TextSize.control, weight: .medium))
                    }
                    .foregroundStyle(Theme.Cinematic.textOnArtwork)
                    .padding(.horizontal, Theme.Space.lg)
                    .padding(.vertical, Theme.Space.smPlus)
                    .themeGlass(.control, shape: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focused($focusedControl, equals: .info)
                .accessibilityLabel("More information about \(item.title)")

                FavoriteButton(item: item, isFavorite: LibraryStore.shared.isFavorite(item), revealed: true)
            }
        }
        .padding(.leading, 56)
        // Leave room for the dots and pause control at the very bottom, and
        // for the row spacing below the hero, so the Play/Info buttons are
        // never clipped or overlaid.
        .padding(.bottom, 104)
        .transition(.opacity)
        .id("copy:\(item.id)")
    }

    @ViewBuilder
    private func chevron(
        systemName: String,
        label: String,
        control: HeroControl,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: Theme.TextSize.subhead, weight: .bold))
                .foregroundStyle(Theme.Cinematic.textOnArtwork)
                .frame(width: 38, height: 38)
                .themeGlass(.panel, shape: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focused($focusedControl, equals: control)
        .accessibilityLabel(label)
        .help(label)
    }

    private var controls: some View {
        HStack(spacing: Theme.Space.md) {
            ForEach(items.indices, id: \.self) { position in
                Button {
                    pager.jump(to: position)
                } label: {
                    Capsule()
                        .fill(
                            position == pager.index
                                ? Theme.Cinematic.textOnArtwork
                                : Theme.Cinematic.textOnArtwork.opacity(0.38)
                        )
                        .frame(width: position == pager.index ? 22 : 6, height: 6)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focused($focusedControl, equals: .dot(position))
                .accessibilityLabel("Show title \(position + 1) of \(items.count)")
            }

            Button {
                pager.toggleManualPause()
            } label: {
                Image(systemName: pager.isManualPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
                    .foregroundStyle(Theme.Cinematic.textOnArtwork)
                    .frame(width: 24, height: 24)
                    .themeGlass(.control, shape: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focused($focusedControl, equals: .pause)
            .accessibilityLabel(pager.isManualPaused ? "Resume auto-advance" : "Pause auto-advance")
            .help(pager.isManualPaused ? "Resume auto-advance" : "Pause auto-advance")
        }
        .padding(.bottom, Theme.Space.lg)
    }

    // MARK: Copy helpers

    private func metaLine(for item: CatalogItem, details: HeroDetails) -> String {
        var parts: [String] = []
        if let year = details.year { parts.append(String(year)) }
        if let genres = genreSummary(details.genres) { parts.append(genres) }
        if let rating = details.rating, rating > 0 {
            parts.append(String(format: "%.0f ★", rating))
        }
        if let runtime = runtimeLabel(details.runtime) { parts.append(runtime) }
        if parts.isEmpty, let subtitle = item.subtitle?.nonEmpty { parts.append(subtitle) }
        return parts.joined(separator: "  ·  ")
    }

    private func genreSummary(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let names = raw
            .split(whereSeparator: { $0 == "," || $0 == "|" })
            .compactMap { String($0).nonEmpty }
        guard !names.isEmpty else { return nil }
        return names.prefix(2).joined(separator: ", ")
    }

    private func runtimeLabel(_ raw: String?) -> String? {
        guard let trimmed = raw?.nonEmpty else { return nil }
        return trimmed.allSatisfy(\.isNumber) ? "\(trimmed) min" : trimmed
    }
}
