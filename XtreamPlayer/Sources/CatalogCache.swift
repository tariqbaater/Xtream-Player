import Foundation

/// A section's catalog as it was last fetched from the provider.
///
/// The list endpoints are large — Live is ~4 MB, Movies ~6.7 MB and Series
/// ~11 MB — and the panel allows one connection, so downloading all of them on
/// every launch is slow and expensive. Each section is written to its own file
/// so refreshing Live doesn't rewrite Series, and the copy is only replaced
/// after a successful fetch, so a provider outage still leaves a usable grid.
struct CatalogSnapshot: Codable {
    /// Server + username the rows belong to, so another provider's cache is
    /// never shown after editing the login form.
    var account: String
    var savedAt: Date
    var categories: [Category]
    var counts: [String: Int]
    var items: [CatalogItem]
}

enum CatalogCache {
    /// `~/Library/Application Support/XtreamPlayer`
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = base.appendingPathComponent("XtreamPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func url(for section: AppState.Section) -> URL {
        folder.appendingPathComponent("catalog-\(section.rawValue).json")
    }

    static func load(_ section: AppState.Section, account: String) -> CatalogSnapshot? {
        let file = url(for: section)
        guard let data = try? Data(contentsOf: file),
              let snapshot = try? JSONDecoder().decode(CatalogSnapshot.self, from: data),
              snapshot.account == account else { return nil }
        return snapshot
    }

    /// Encodes off the main actor: a section can be tens of thousands of rows.
    static func save(_ snapshot: CatalogSnapshot, for section: AppState.Section) {
        let file = url(for: section)
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    static func clear() {
        for section in AppState.Section.allCases {
            try? FileManager.default.removeItem(at: url(for: section))
        }
    }
}
