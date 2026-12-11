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
            .padding(Theme.Space.xxxlPlus)
        }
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

