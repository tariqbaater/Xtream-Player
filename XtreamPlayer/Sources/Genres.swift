import Foundation

/// One genre row on the Movies/Series landing page and in the sidebar.
struct GenreRowData: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let count: Int

    var icon: String? { GenreCatalog.icon(for: id) }
}

private struct GenreDefinition {
    let key: String
    let title: String
    let icon: String
    /// Provider spellings after `GenreCatalog.normalize` has folded case,
    /// diacritics, Arabic presentation forms and punctuation.
    let terms: [String]
}

/// Turns the free-text genre field from `get_series` / `get_vod_info` into a
/// small set of stable, English-labelled buckets. Provider panels mix English,
/// Arabic and presentation-form Arabic in the same field, so matching happens
/// on a folded form of the raw value.
enum GenreCatalog {
    private static let definitions: [GenreDefinition] = [
        GenreDefinition(
            key: "action-adventure", title: "Action & Adventure", icon: "bolt.fill",
            terms: ["action and adventure", "action adventure", "action", "adventure",
                    "اكشن", "مغامره", "مغامرات", "حركه", "حركة"]
        ),
        GenreDefinition(
            key: "animation", title: "Animation", icon: "play.rectangle.fill",
            terms: ["animation", "anime", "انيميشن", "رسوم متحركه", "رسوم متحركة",
                    "انمي", "أنمي", "كرتون", "كارتون"]
        ),
        GenreDefinition(
            key: "comedy", title: "Comedy", icon: "theatermasks.fill",
            terms: ["comedy", "كوميديا", "كوميدي"]
        ),
        GenreDefinition(
            key: "crime", title: "Crime", icon: "building.columns.fill",
            terms: ["crime", "جريمه", "جريمة", "جرائم"]
        ),
        GenreDefinition(
            key: "documentary", title: "Documentary", icon: "book.fill",
            terms: ["documentary", "وثائقي", "وثايقي", "وثائيه", "وثايقيه", "وثائقية"]
        ),
        GenreDefinition(
            key: "drama", title: "Drama", icon: "waveform.path.ecg",
            terms: ["drama", "دراما"]
        ),
        GenreDefinition(
            key: "family", title: "Family", icon: "person.2.fill",
            terms: ["family", "عائلي", "عايلي", "عائله", "عايليه", "عائلة"]
        ),
        GenreDefinition(
            key: "sci-fi-fantasy", title: "Sci-Fi & Fantasy", icon: "sparkles",
            terms: ["sci fi and fantasy", "sci fi fantasy", "science fiction", "sci fi",
                    "خيال علمي", "خيال العلمي", "الخيال العلمي", "خيال علمى"]
        ),
        GenreDefinition(
            key: "fantasy", title: "Fantasy", icon: "wand.and.stars",
            terms: ["fantasy", "فانتازيا", "خيال"]
        ),
        GenreDefinition(
            key: "history", title: "History", icon: "hourglass",
            terms: ["history", "historical", "تاريخي", "تاريخيه"]
        ),
        GenreDefinition(
            key: "horror", title: "Horror", icon: "scope",
            terms: ["horror", "رعب"]
        ),
        GenreDefinition(
            key: "kids", title: "Kids", icon: "star.fill",
            terms: ["kids", "children", "child", "اطفال", "أطفال", "طفولي"]
        ),
        GenreDefinition(
            key: "music", title: "Music", icon: "music.note",
            terms: ["music", "musical", "موسيقى", "موسيقي", "موسيقيه"]
        ),
        GenreDefinition(
            key: "mystery", title: "Mystery", icon: "magnifyingglass",
            terms: ["mystery", "غموض"]
        ),
        GenreDefinition(
            key: "news", title: "News", icon: "newspaper.fill",
            terms: ["news", "اخبار", "أخبار"]
        ),
        GenreDefinition(
            key: "reality", title: "Reality", icon: "eye.fill",
            terms: ["reality", "واقعي", "واقعيه", "واقعية"]
        ),
        GenreDefinition(
            key: "romance", title: "Romance", icon: "heart.fill",
            terms: ["romance", "رومانسي", "رومانسيه", "رومانسية"]
        ),
        GenreDefinition(
            key: "sport", title: "Sport", icon: "trophy.fill",
            terms: ["sport", "sports", "رياضي", "رياضه", "رياضة"]
        ),
        GenreDefinition(
            key: "talk", title: "Talk", icon: "bubble.left.and.bubble.right.fill",
            terms: ["talk", "حوارات", "حوار"]
        ),
        GenreDefinition(
            key: "thriller", title: "Thriller", icon: "bolt.triangle.fill",
            terms: ["thriller", "تشويق", "اثاره", "إثارة"]
        ),
        GenreDefinition(
            key: "war", title: "War & Politics", icon: "flag.fill",
            terms: ["war and politics", "war", "حرب", "سياسي", "سياسيه"]
        ),
        GenreDefinition(
            key: "western", title: "Western", icon: "scope",
            terms: ["western", "غربي", "غربيه"]
        ),
    ]

    /// Splits a provider genre field. Series listings ship it directly; movie
    /// listings do not, so it is read from the cached `get_vod_info` answer.
    static func parse(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        let stripped = raw.replacingOccurrences(
            of: "<[^>]+>", with: " ", options: .regularExpression
        )
        let separators = CharacterSet(charactersIn: ",،;/|")
        return stripped.components(separatedBy: separators).compactMap { part in
            let value = part.trimmingCharacters(in: .whitespacesAndNewlines)
            return isValid(value) ? value : nil
        }
    }

    /// Stable bucket for one raw genre value. Unknown but plausible values keep
    /// their own bucket so a provider-specific genre is not silently dropped.
    static func key(for raw: String) -> String? {
        let text = normalize(raw)
        guard !text.isEmpty else { return nil }
        for definition in definitions {
            if definition.terms.contains(where: { text.contains($0) }) {
                return definition.key
            }
        }
        let scalars = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard scalars.count >= 3 else { return nil }
        let slug = text
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "and-", with: "")
        return "other:\(slug)"
    }

    static func displayName(for key: String, raw: String? = nil) -> String {
        if let definition = definitions.first(where: { $0.key == key }) {
            return definition.title
        }
        if let raw, !raw.isEmpty, key.hasPrefix("other:") { return raw }
        return key.replacingOccurrences(of: "other:", with: "")
            .replacingOccurrences(of: "-", with: " ")
            .capitalized
    }

    static func icon(for key: String) -> String? {
        definitions.first(where: { $0.key == key })?.icon
    }

    /// Folded form used for matching. Compatibility mapping turns Arabic
    /// presentation forms (ﺩﺭاﻣﺎ) into ordinary characters before the rest.
    static func normalize(_ raw: String) -> String {
        var text = raw.decomposedStringWithCompatibilityMapping
        text = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil
        )
        text = text.replacingOccurrences(of: "ـ", with: "")
        let variants: [(String, String)] = [
            ("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ى", "ي"),
            ("ؤ", "و"), ("ئ", "ي"), ("ة", "ه")
        ]
        for (from, to) in variants {
            text = text.replacingOccurrences(of: from, with: to)
        }
        let punctuations: [(String, String)] = [
            ("&", " and "), ("/", " "), ("-", " "), ("_", " "), (".", " ")
        ]
        for (from, to) in punctuations {
            text = text.replacingOccurrences(of: from, with: to)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "  ", with: " ")
    }

    /// Ratings, "N/A" and scraped blobs sometimes land in the subtitle field;
    /// none of them are genres.
    private static func isValid(_ value: String) -> Bool {
        guard value.count >= 3, value.count <= 40 else { return false }
        let letters = value.filter { $0.isLetter }
        guard letters.count >= 2 else { return false }
        let digits = value.filter { $0.isNumber }.count
        guard digits <= 1 else {
            // "Movies 2024" is not a genre, but "PG-13" should not pass either.
            return false
        }
        let folded = normalize(value)
        guard folded != "n a", folded != "na" else { return false }
        let junk = ["http", "javascript", "googletag", "nbsp", "impl",
                    "تقييم", "افلام", "فيلم", "المزيد", "الرئيسيه"]
        return !junk.contains { folded.contains($0) }
    }
}
