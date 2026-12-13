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
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var pager = HeroPager()
    @FocusState private var focusedControl: HeroControl?
    @Environment(\.heroHeight) private var heroHeight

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
                            .padding(.leading, BrowserLayout.heroChevronInset)
                            .padding(.trailing, 24)
                            .frame(width: geo.size.width, height: geo.size.height)

                            controls
                                .frame(
                                    width: geo.size.width,
                                    height: geo.size.height,
                                    alignment: .bottom
                                )
                                // Center the dots on the visible hero beside the
                                // floating panel, not on the window.
                                .offset(x: BrowserLayout.sidebarWidth / 2)
                        }
                    }
                }
                .frame(height: heroHeight)
                .clipped()
                .accessibilityElement(children: .contain)
                .onHover { pager.setPause(.hover, active: $0) }
                .animation(animation, value: pager.index)
                .task(id: itemIDs) { pager.configure(count: items.count) }
                // A new shortlist, a stop from outside the hero, and the end of
                // playback or of a detail sheet must each restart the lookups.
                // Movies get their summary, genre and year only from them.
                .task(id: "\(itemIDs)|\(state.heroRequestID)") {
                    state.requestHeroMetadata(for: items)
                    state.requestHeroLogos(for: items)
                }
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
            // Movies and series share one full-bleed path. The old series
            // fallback overlaid a fitted poster on the right, which read as a
            // weird extension beside the blurred cover.
            if let backdrop = details.backdrop ?? item.heroBackdrop ?? item.image {
                RemoteImage(url: backdrop, contentMode: .fill, alignment: .top, showsProgress: false, cacheScope: state.artworkCacheScope)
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
                    Color.black.opacity(0.62),
                    Color.black.opacity(0.26),
                    Color.black.opacity(0.02)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                colors: [.clear, .clear, Theme.background.opacity(0.82)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func metadata(for item: CatalogItem, details: HeroDetails) -> some View {
        let progress = resumeProgress(for: item)
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            HeroTitle(
                title: item.title,
                logo: details.logo,
                cacheScope: state.artworkCacheScope,
                animation: animation
            )

            MediaMetaRow(
                year: details.year ?? item.year,
                rating: details.rating ?? item.rating,
                runtime: RuntimeText.label(details.runtime),
                genres: GenreText.summary(details.genres ?? item.heroGenres),
                foreground: .white.opacity(0.92)
            )

            if let plot = details.plot?.nonEmpty ?? item.heroPlot?.nonEmpty {
                ExpandablePlot(
                    text: plot,
                    foreground: .white.opacity(0.88),
                    collapsedLines: 3,
                    maxWidth: 620
                )
            }

            HStack(spacing: Theme.Space.md) {
                Button {
                    state.activate(item)
                } label: {
                    MediaActionLabel(
                        icon: "play.fill",
                        title: progress == nil ? "Play" : "Resume",
                        prominent: true
                    )
                }
                .buttonStyle(.plain)
                .focused($focusedControl, equals: .play)
                .accessibilityLabel(progress == nil ? "Play \(item.title)" : "Resume \(item.title)")
                .help(item.kind == .series ? "Choose an episode" : "Play this movie")

                Button {
                    state.showInfo(for: item)
                } label: {
                    MediaActionLabel(icon: "info.circle", title: "More Info")
                }
                .buttonStyle(.plain)
                .focused($focusedControl, equals: .info)
                .accessibilityLabel("More information about \(item.title)")

                FavoriteButton(item: item, isFavorite: library.isFavorite(item), revealed: true, size: 36)
            }

            if let progress {
                WatchedProgress(progress: progress, foreground: .white.opacity(0.82))
            }
        }
        .padding(.leading, BrowserLayout.heroContentInset)
        // Leave room for the dots and pause control at the very bottom, and
        // for the row spacing below the hero, so the Play/Info buttons are
        // never clipped or overlaid. The block sits a little lower so a tall
        // plot does not crowd the previous/next chevrons.
        .padding(.bottom, 84)
        .transition(.opacity)
        .id("copy:\(item.id)")
    }

    /// Continue-watching percentage for this title, if it was started.
    private func resumeProgress(for item: CatalogItem) -> Double? {
        guard let entry = library.resumeEntry(forCatalogItem: item) else { return nil }
        let progress = entry.progress
        return progress > 0 ? progress : nil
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
}

/// The hero's title: TMDb title-treatment artwork over the typed title.
///
/// The logo's URL is often known before its bytes are. Swapping the typed
/// title for an empty image placeholder left a blank box over the backdrop
/// while the logo downloaded, so the typed title stays until the logo has
/// decoded and the two cross-fade.
struct HeroTitle: View {
    let title: String
    let logo: URL?
    let cacheScope: String
    /// nil under Reduce Motion, when the swap should be immediate.
    let animation: Animation?

    @State private var logoReady = false

    private var typedTitle: some View {
        Text(title)
            .font(.system(size: 38, weight: .bold))
            .foregroundStyle(Theme.Cinematic.textOnArtwork)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
    }

    var body: some View {
        // A logo already in memory is shown from the first frame. Otherwise
        // the typed title stays until `onImage` reports the decode, and it
        // stays for good when the logo fails to load.
        let ready = logoReady
            || logo.map { ArtworkLoader.cachedImage(inMemory: $0, scope: cacheScope) != nil } == true

        ZStack(alignment: .bottomLeading) {
            typedTitle
                .opacity(ready ? 0 : 1)
            if let logo {
                RemoteImage(
                    url: logo,
                    contentMode: .fit,
                    alignment: .bottomLeading,
                    showsProgress: false,
                    cacheScope: cacheScope,
                    onImage: { image in logoReady = image != nil }
                )
                .frame(maxWidth: 560, maxHeight: 96, alignment: .bottomLeading)
                .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                .opacity(ready ? 1 : 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .animation(animation, value: ready)
    }
}
