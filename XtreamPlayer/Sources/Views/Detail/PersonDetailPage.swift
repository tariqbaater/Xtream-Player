import SwiftUI

struct PersonDetailPage: View {
    let target: PersonTarget

    @EnvironmentObject private var state: AppState

    private var person: CastIndex.Person? { state.person(withID: target.id) }
    private var movies: [CatalogItem] { state.items(featuring: target.id, kind: .movie) }
    private var series: [CatalogItem] { state.items(featuring: target.id, kind: .series) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
                HStack(spacing: Theme.Space.xl) {
                    CastPortrait(id: target.id, name: person?.name ?? target.name, profilePath: person?.profilePath, size: 96)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(person?.name ?? target.name)
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(movies.count + series.count) titles in your library")
                            .font(.system(size: Theme.TextSize.body))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                }

                titleRow("Movies", items: movies)
                titleRow("Series", items: series)
            }
            // Extra top room so the floating back control never overlaps the
            // portrait row, as on Apple TV's cast page.
            .padding(.top, Theme.Space.hugePlus)
            .padding(.horizontal, Theme.Space.xxxlPlus)
            .padding(.bottom, Theme.Space.xxxlPlus)
        }
        .overlay(alignment: .topLeading) {
            backButton
        }
    }

    /// Floating circular back control, matching the title detail page. The
    /// toolbar's section title and breadcrumb are not used here.
    private var backButton: some View {
        Button {
            state.closeDetailPage()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                .foregroundStyle(Theme.Cinematic.textOnArtwork)
                .frame(width: 42, height: 42)
                .themeGlass(.panel, shape: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.leading, Theme.Space.xxxlPlus)
        .padding(.top, Theme.Space.xl)
        .help("Back to browsing")
        .accessibilityLabel("Back to browsing")
    }

    @ViewBuilder
    private func titleRow(_ title: String, items: [CatalogItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                Text(title)
                    .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 132, maximum: 160), spacing: Theme.Space.lg, alignment: .top)],
                    alignment: .leading,
                    spacing: Theme.Space.xl
                ) {
                    ForEach(items) { item in
                        Button { state.showDetail(kind: item.kind, id: item.id) } label: {
                            RelatedPosterCard(item: item, cacheScope: state.artworkCacheScope)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

