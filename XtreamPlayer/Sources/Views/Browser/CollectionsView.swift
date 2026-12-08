import SwiftUI

/// Movies-only view of TMDb collections. Collections with fewer than two of
/// the provider's movies are hidden: a single movie is not a sequel set.
struct CollectionsView: View {
    @EnvironmentObject private var state: AppState
    @FocusState private var focusedCollectionID: String?
    /// The restored card keeps keyboard focus without drawing SwiftUI's blue
    /// ring. The ring comes back on the first focus change the user makes.
    @State private var suppressFocusRing = true
    @State private var awaitingRestore = true

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: Theme.Space.xxlPlus)]
    }

    private var visibleCollections: [MovieCollection] {
        state.filteredCollections()
    }

    var body: some View {
        Group {
            if visibleCollections.isEmpty {
                emptyState
            } else {
                JumpToTopScrollView(restoreAnchorID: state.lastFocusedCollectionID) {
                    VStack(alignment: .leading, spacing: Theme.Space.lgPlus) {
                        if let error = state.collectionError {
                            collectionWarning(error)
                        }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.xxlPlus) {
                            ForEach(visibleCollections) { collection in
                                CollectionCard(collection: collection) {
                                    state.openCollection(collection.id)
                                }
                                .id(collection.id)
                                .focused($focusedCollectionID, equals: collection.id)
                                .focusEffectDisabled(suppressFocusRing)
                            }
                        }
                    }
                    .padding(Theme.Space.xxxlPlus)
                }
            }
        }
        .onAppear {
            let restoredID = state.lastFocusedCollectionID
            suppressFocusRing = restoredID != nil
            awaitingRestore = restoredID != nil
            focusedCollectionID = restoredID
        }
        .onChange(of: focusedCollectionID) { _, id in
            if awaitingRestore {
                awaitingRestore = false
            } else {
                suppressFocusRing = false
            }
            state.rememberCollectionFocus(id)
        }
    }

    @ViewBuilder
    private func collectionWarning(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.sm) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.danger)
            Text(message)
                .font(.system(size: Theme.TextSize.metaPlus))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Space.sm)
            Button("Retry") { state.startCollectionsRefresh() }
                .buttonStyle(.plain)
                .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Button("Settings") { state.openSources(tab: .tmdb) }
                .buttonStyle(.plain)
                .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(Theme.Space.md)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                .fill(Theme.surfaceRaised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                .stroke(Theme.stroke, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var emptyState: some View {
        if !state.activeSearchQuery.isEmpty && !state.collections.isEmpty {
            StateView(
                icon: "magnifyingglass",
                title: "No matching collections",
                message: "No collection name, movie title or release year matches “\(state.activeSearchQuery)”.",
                actionTitle: "Clear Search"
            ) {
                state.clearSearch()
            }
        } else if let error = state.collectionError {
            StateView(
                icon: "exclamationmark.triangle",
                title: "Couldn't check TMDb",
                message: error,
                actionTitle: "TMDb Settings"
            ) {
                state.openSources(tab: .tmdb)
            }
        } else if let progress = state.collectionBuild, !progress.isComplete {
            StateView(
                icon: nil,
                title: "Finding collections…",
                message: "Checked \(progress.done) of \(progress.total) movies. Cached matches are reused on later visits.",
                spinner: true
            )
        } else if state.isLoading(.movies) {
            StateView(
                icon: nil,
                title: "Loading movies…",
                message: "Fetching the movie catalog from your provider.",
                spinner: true
            )
        } else if let error = state.error(for: .movies) {
            StateView(
                icon: "wifi.exclamationmark",
                title: "Couldn't load movies",
                message: error,
                actionTitle: "Try Again"
            ) {
                Task { await state.load(.movies, force: true) }
            }
        } else {
            StateView(
                icon: "rectangle.stack",
                title: "No collections found",
                message: "TMDb groups movies into sequels and trilogies. None of your provider's movies matched a collection with at least two titles.",
                actionTitle: "Reload Movies"
            ) {
                Task { await state.load(.movies, force: true) }
            }
        }
    }
}

private struct CollectionCard: View {
    @EnvironmentObject private var state: AppState
    let collection: MovieCollection
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Theme.Space.smPlus) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .fill(Theme.Cinematic.tile)
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .overlay {
                            RemoteImage(url: collection.posterURL ?? collection.backdropURL, contentMode: .fill, cacheScope: state.artworkCacheScope)
                        }
                        .themeArtworkScrim(.card)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                        .overlay(alignment: .bottomLeading) {
                            Text("\(collection.movies.count) movies")
                                .font(.system(size: Theme.TextSize.caption, weight: .bold))
                                .foregroundStyle(Theme.Cinematic.textOnArtwork)
                                .padding(.horizontal, Theme.Space.smPlus)
                                .padding(.vertical, Theme.Space.tiny)
                                .themeGlass(.control, shape: Capsule())
                                .padding(Theme.Space.sm)
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                                .stroke(hover ? Theme.Cinematic.focusStroke : Theme.stroke,
                                        lineWidth: hover ? 2 : 1)
                        )
                        .themeShadow(hover ? .focus : .cardRest)
                        .scaleEffect(hover ? Theme.Cinematic.focusScale : 1)
                }

                Text(collection.name)
                    .font(.system(size: Theme.TextSize.row, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let first = collection.movies.first?.title {
                    Text(first)
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { hover = hovering }
        }
        .help("\(collection.name) · \(collection.movies.count) movies")
        .accessibilityLabel("\(collection.name), \(collection.movies.count) movies")
    }
}
