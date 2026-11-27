import Foundation

/// A section's catalog as it was last fetched from a source.
///
/// The list endpoints are large — Live is ~4 MB, Movies ~6.7 MB and Series
/// ~11 MB — and the panel allows one connection, so downloading all of them on
/// every launch or source switch is slow and expensive. Each source keeps its
/// own set of files, so switching back is instantaneous and a refresh of one
/// source never overwrites another's copy. A copy is only replaced after a
/// successful fetch, so a provider outage still leaves a usable grid.
struct CatalogSnapshot: Codable {
    /// Source id the rows belong to, so another provider's cache is never shown
    /// after switching sources or editing the login form.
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

    /// Per-source file. The legacy unsuffixed name is still read as a fallback
    /// so existing caches survive the upgrade.
    static func url(for section: AppState.Section, account: String? = nil) -> URL {
        let name: String
        if let account {
            name = "catalog-\(M3USource.fingerprint(account))-\(section.rawValue).json"
        } else {
            name = "catalog-\(section.rawValue).json"
        }
        return folder.appendingPathComponent(name)
    }

    static func load(_ section: AppState.Section, account: String) -> CatalogSnapshot? {
        for file in [url(for: section, account: account), url(for: section)] {
            guard let data = try? Data(contentsOf: file),
                  let snapshot = try? JSONDecoder().decode(CatalogSnapshot.self, from: data),
                  snapshot.account == account else { continue }
            return snapshot
        }
        return nil
    }

    /// Encodes off the main actor: a section can be tens of thousands of rows.
    static func save(_ snapshot: CatalogSnapshot, for section: AppState.Section) {
        let file = url(for: section, account: snapshot.account)
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    /// Remove every snapshot, or only one account's, when that source is
    /// explicitly deleted. Signing out keeps the account-scoped files so the
    /// next sign-in restores the grid instead of pulling it again.
    static func clear(account: String? = nil) {
        // Filenames already carry the account fingerprint. Decoding a 10 MB
        // snapshot just to read its `account` field stalled sign-out for
        // seconds, so match the prefix instead.
        let prefix = account.map { "catalog-\(M3USource.fingerprint($0))-" }
        Task.detached(priority: .utility) {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil
            ) else { return }
            for file in files where file.lastPathComponent.hasPrefix("catalog-")
                    && file.pathExtension == "json" {
                if let prefix, !file.lastPathComponent.hasPrefix(prefix) { continue }
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
