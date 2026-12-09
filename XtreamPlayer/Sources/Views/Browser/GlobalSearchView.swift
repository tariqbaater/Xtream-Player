import SwiftUI

/// Apple TV-style Search pane. A single centred field searches Movies and
/// Series together; before typing it shows a Browse grid of the library's
/// genres. Results keep the normal poster cards, so details, playback and
/// favorites work exactly as they do inside a section.
struct GlobalSearchView: View {
    @EnvironmentObject private var state: AppState
    @FocusState private var fieldFocused: Bool
    @State private var draft = ""
    @State private var commitTask: Task<Void, Never>?

    private var trimmed: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                searchField
                    .padding(.top, 12)
                    .padding(.bottom, Theme.Space.xxxlPlus)

                if trimmed.isEmpty {
                    browse
                } else {
                    resultsSection
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, Theme.Space.xxxlPlus)
        }
        .onAppear {
            draft = state.searchText
            DispatchQueue.main.async { fieldFocused = true }
        }
        .onChange(of: state.focusSearchRequest) { _ in
            DispatchQueue.main.async { fieldFocused = true }
        }
        // Source changes and section navigation clear the shared query; keep
        // the local field in sync without fighting the committed text.
        .onChange(of: state.searchText) { text in
            if text.isEmpty, !draft.isEmpty, state.activeSearchQuery.isEmpty {
                commitTask?.cancel()
                draft = ""
            }
        }
    }

    // MARK: Field

    private var searchField: some View {
        HStack(spacing: Theme.Space.smPlus) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                .foregroundStyle(fieldFocused ? Theme.textSecondary : Theme.textTertiary)

            TextField("Search movies, series, actors", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: Theme.TextSize.displaySmall, weight: .regular))
                .foregroundStyle(Theme.textPrimary)
                .focused($fieldFocused)
                .onSubmit {
                    commitTask?.cancel()
                    state.commitSearch(draft)
                }
                .onChange(of: draft) { text in
                    scheduleCommit(text)
                }

            if !draft.isEmpty {
                Button {
                    commitTask?.cancel()
                    draft = ""
                    state.commitSearch("")
                    fieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Theme.TextSize.control))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.Space.xl)
        .frame(width: 460, height: 46)
        .background {
            Capsule().fill(Color.white.opacity(0.055))
            Capsule().strokeBorder(
                fieldFocused ? Theme.accentSoft : Theme.overlayStrong,
                lineWidth: fieldFocused ? 1.5 : 1
            )
        }
    }

    private func scheduleCommit(_ text: String) {
        commitTask?.cancel()
        // Clearing (including deleting back to empty) must land immediately;
        // there is no expensive query to protect against.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state.commitSearch("")
            return
        }
        commitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            state.commitSearch(text)
        }
    }

    // MARK: Browse

    @ViewBuilder
    private var browse: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            Text("Browse")
                .font(.system(size: Theme.TextSize.displayWide, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, Theme.Space.xxxlPlus)

            if state.isLoading(.movies) || state.isLoading(.series) {
                loadingRow
            } else if state.browseGenres().isEmpty {
                Text("Genres appear here once your library finishes loading.")
                    .font(.system(size: Theme.TextSize.control))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, Theme.Space.xxxlPlus)
                    .padding(.top, Theme.Space.xs)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 148, maximum: 180), spacing: Theme.Space.xxlPlus)],
                    alignment: .leading,
                    spacing: Theme.Space.xxlPlus
                ) {
                    ForEach(state.browseGenres()) { genre in
                        browseCard(genre)
                    }
                }
                .padding(.horizontal, Theme.Space.xxxlPlus)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func browseCard(_ genre: AppState.BrowseGenreTile) -> some View {
        Button {
            state.showGenre(genre.id, in: genre.section)
        } label: {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(Theme.Cinematic.tile)

                RemoteImage(
                    url: genre.image,
                    contentMode: .fill,
                    cacheScope: state.artworkCacheScope
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                LinearGradient(
                    colors: [.black.opacity(0.02), .black.opacity(0.78)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(genre.name)
                        .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text("\(genre.count) title\(genre.count == 1 ? "" : "s")")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(Color.white.opacity(0.75))
                }
                .padding(Theme.Space.md)
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Browse \(genre.name)")
        .accessibilityLabel("Browse \(genre.name)")
    }

    // MARK: Results

    private var resultItems: [CatalogItem] {
        state.globalSearchResults()
    }

    @ViewBuilder
    private var resultsGrid: some View {
        if resultItems.isEmpty {
            if state.isLoading(.movies) || state.isLoading(.series) {
                loadingRow
            } else {
                VStack(spacing: Theme.Space.smPlus) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: Theme.TextSize.hero, weight: .light))
                        .foregroundStyle(Theme.textTertiary)
                    Text("No titles found for “\(trimmed)”")
                        .font(.system(size: Theme.TextSize.control, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Text("Movies and series are both searched.")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 120)
            }
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 148, maximum: 180), spacing: Theme.Space.xxlPlus)],
                alignment: .leading,
                spacing: Theme.Space.xxlPlus
            ) {
                ForEach(resultItems) { item in
                    PosterCard(
                        item: item,
                        cacheScope: state.artworkCacheScope,
                        onShowInfo: { state.showInfo(for: item) },
                        onOpen: { state.activate(item) },
                        genreKeys: state.genres(for: item, in: item.kind == .movie ? .movies : .series)
                    )
                    .environmentObject(state)
                }
            }
            .padding(.horizontal, Theme.Space.xxxlPlus)
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            Text("Top Results")
                .font(.system(size: Theme.TextSize.displayWide, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, Theme.Space.xxxlPlus)

            resultsGrid
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var loadingRow: some View {
        HStack(spacing: Theme.Space.smPlus) {
            ProgressView().controlSize(.small)
            Text("Searching your libraries…")
                .font(.system(size: Theme.TextSize.control))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, Theme.Space.xxxlPlus)
        .padding(.top, Theme.Space.sm)
    }
}
