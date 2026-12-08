import SwiftUI

/// Source profile row plus the account popover. Lives at the bottom of the
/// sidebar, so the panel opens upward and stays inside the card's clipped
/// bounds instead of running off the window.
struct AccountMenu: View {
    @EnvironmentObject private var state: AppState
    @AppStorage("livePreviewAutoplay") private var livePreviewAutoplay = true
    @State private var confirmingSignOut = false

    var body: some View {
        DropdownMenu(
            alignment: .bottomLeading,
            panelBottomOffset: 44
        ) { hovering, open in
            ProfileRow(
                name: state.session?.username ?? "Account",
                highlighted: hovering || open
            )
        } content: { close in
            VStack(alignment: .leading, spacing: 0) {
                if let session = state.session {
                    DropdownHeader(
                        title: session.username,
                        detail: session.sourceKind == .m3u
                            ? "M3U source · \(session.host)"
                                + (catalogStatus.isEmpty ? "" : "\nLists: \(catalogStatus)")
                            : "Expires \(session.expiry) · \(session.activeConnections)/\(session.maxConnections) connections"
                                + (catalogStatus.isEmpty ? "" : "\nLists: \(catalogStatus)")
                    )
                    DropdownSeparator()
                }
                DropdownRow(title: "Switch Sources…", icon: "network") {
                    close()
                    state.openSources()
                }
                DropdownRow(
                    title: state.hasTMDbKey ? "Movie Collections…" : "Movie Collections (TMDb)…",
                    icon: "rectangle.stack.fill"
                ) {
                    close()
                    if state.hasTMDbKey {
                        state.showCollections()
                    } else {
                        state.openSources(tab: .tmdb)
                    }
                }
                DropdownRow(title: "Manage Categories…", icon: "slider.horizontal.3") {
                    close()
                    state.categorySettingsSection = state.section
                }
                DropdownRow(title: "Reload Section", icon: "arrow.clockwise") {
                    close()
                    state.reloadCurrentSection()
                }
                DropdownSeparator()
                DropdownToggleRow(title: "Sign in automatically", isOn: $state.staySignedIn)
                DropdownToggleRow(title: "Auto-play live preview", isOn: $livePreviewAutoplay)
                DropdownSeparator()
                DropdownRow(
                    title: "Sign Out",
                    icon: "rectangle.portrait.and.arrow.right",
                    destructive: true
                ) {
                    close()
                    confirmingSignOut = true
                }
            }
            .frame(width: 232, alignment: .leading)
        }
        .help("Account")
        .accessibilityLabel("Account")
        .confirmationDialog(
            "Sign out of Xtream Player?",
            isPresented: $confirmingSignOut,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) { state.logout() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(state.session?.sourceKind == .m3u
                 ? "All saved sources and their cached listings will be removed from this Mac. You'll need to add them again."
                 : "All saved sources and credentials will be removed from this Mac. You'll need to sign in again.")
        }
    }

    /// "Live 2 h ago · Movies 1 d ago" — which listings are stored on disk and
    /// how old they are, so a stale grid is never a mystery.
    private var catalogStatus: String {
        AppState.Section.allCases.compactMap { section -> String? in
            guard let date = state.catalogUpdatedAt[section] else { return nil }
            return "\(section.shortTitle) \(Self.ageLabel(date))"
        }
        .joined(separator: " · ")
    }

    private static func ageLabel(_ date: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 90 { return "just now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = Int(seconds / 3600)
        if hours < 24 { return "\(hours) h ago" }
        return "\(hours / 24) d ago"
    }
}

/// Bottom-of-sidebar profile trigger: light avatar disc, source name, quiet
/// Finder-style hover. The provider's source name is kept as-is.
private struct ProfileRow: View {
    let name: String
    let highlighted: Bool

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            ZStack {
                Circle().fill(Color(white: 0.72))
                Image(systemName: "person.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .offset(y: 1)
            }
            .frame(width: 30, height: 30)

            Text(name)
                .font(.system(size: Theme.TextSize.subhead, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.sm)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(highlighted ? Theme.sidebarHover : .clear)
        )
        .contentShape(Rectangle())
    }
}
