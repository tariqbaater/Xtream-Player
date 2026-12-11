import Foundation

/// One catalog row prepared for searching: the item plus its already-folded
/// title, so a keystroke is a string scan instead of 20k `lowercased()` calls.
struct SearchIndexEntry {
    let item: CatalogItem
    let title: String
}

/// Pure ranking for the cross-library search pane. Exact title first, then
/// prefix, substring, and cast-only matches; ties break on rating, year and
/// title. Kept out of `AppState` so the ordering is testable without a session.
enum CatalogSearch {
    static func rankedItems(
        query: String,
        groups: [(entries: [SearchIndexEntry], actorIDs: Set<String>)],
        limit: Int
    ) -> [CatalogItem] {
        struct Ranked {
            let item: CatalogItem
            let title: String
            let tier: Int
            let rating: Double
            let year: Int
        }

        var ranked: [Ranked] = []
        for group in groups {
            for entry in group.entries {
                let titleHit = entry.title.contains(query)
                guard titleHit || group.actorIDs.contains(entry.item.id) else { continue }

                let tier: Int
                if entry.title == query {
                    tier = 0
                } else if entry.title.hasPrefix(query) {
                    tier = 1
                } else if titleHit {
                    tier = 2
                } else {
                    tier = 3
                }

                ranked.append(Ranked(
                    item: entry.item,
                    title: entry.title,
                    tier: tier,
                    rating: entry.item.rating ?? 0,
                    year: entry.item.year ?? 0
                ))
            }
        }

        ranked.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.rating != rhs.rating { return lhs.rating > rhs.rating }
            if lhs.year != rhs.year { return lhs.year > rhs.year }
            return lhs.title < rhs.title
        }

        return ranked.prefix(limit).map(\.item)
    }
}
