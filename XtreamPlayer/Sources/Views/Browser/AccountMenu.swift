import AppKit
import SwiftUI

/// Profile row at the bottom of the sidebar. It only owns the trigger; the
/// panel is presented by `MainView`, outside the sidebar's rounded card, so it
/// can sit over the content instead of being clipped at the card edge.
struct AccountMenu: View {
    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.12)) {
                state.accountMenuPresented.toggle()
            }
        } label: {
            ProfileRow(
                name: state.session?.username ?? "Account",
                highlighted: hovering || state.accountMenuPresented
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Account")
        .accessibilityLabel("Account")
        .accessibilityHint("Opens the account menu")
    }
}

/// Floating account menu. Mirrors an Apple popover: a profile header, grouped
/// actions separated by hairlines, and one destructive row in system red.
struct AccountMenuPanel: View {
    @EnvironmentObject private var state: AppState
    @AppStorage("livePreviewAutoplay") private var livePreviewAutoplay = true
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            DropdownSeparator()

            DropdownRow(title: "Switch Sources…", icon: "network") {
                dismiss()
                state.openSources()
            }
            DropdownRow(title: "Manage Categories…", icon: "slider.horizontal.3") {
                dismiss()
                state.categorySettingsSection = state.section
            }

            DropdownSeparator()

            DropdownToggleRow(title: "Sign in automatically", isOn: $state.staySignedIn)
            DropdownToggleRow(title: "Auto-play live preview", isOn: $livePreviewAutoplay)

            DropdownSeparator()

            DropdownRow(
                title: "Sign Out",
                icon: "rectangle.portrait.and.arrow.right",
                shortcut: "⇧⌘Q",
                destructive: true
            ) {
                dismiss()
                state.signOutConfirmationPresented = true
            }
        }
        .padding(Theme.Space.sm)
        .frame(width: 268, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .fill(Theme.menuSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .stroke(Theme.menuStroke, lineWidth: 0.5)
        )
        .themeShadow(.dropdown)
        .onAppear(perform: installMonitor)
        .onDisappear(perform: removeMonitor)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Account menu")
    }

    /// One fact per line. A joined string wrapped and then clipped in the
    /// 268 pt panel, which hid the last section's age.
    private var header: some View {
        HStack(alignment: .top, spacing: Theme.Space.mdPlus) {
            ProfileAvatar(size: 30)

            VStack(alignment: .leading, spacing: Theme.Space.tinyPlus) {
                Text(state.session?.username ?? "Account")
                    .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                if let session = state.session {
                    if session.sourceKind == .m3u {
                        Text("M3U playlist")
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(Theme.textSecondary)
                        Text(session.host)
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("Expires \(session.expiry)")
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        Text("Connections \(session.activeConnections) / \(session.maxConnections)")
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }

                    ForEach(listRows, id: \.label) { row in
                        HStack(spacing: Theme.Space.xsPlus) {
                            Text(row.label)
                                .foregroundStyle(Theme.textTertiary)
                            Text("·")
                                .foregroundStyle(Theme.textTertiary.opacity(0.6))
                            Text(row.age)
                                .foregroundStyle(row.isStored ? Theme.textSecondary : Theme.textTertiary)
                                .monospacedDigit()
                        }
                        .font(.system(size: Theme.TextSize.meta))
                        .lineLimit(1)
                    }
                    .padding(.top, Theme.Space.tiny)
                }
            }
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.top, Theme.Space.smPlus)
        .padding(.bottom, Theme.Space.md)
    }

    /// Which listings are stored on disk and how old they are, one line per
    /// supported section. Sections that were never opened say so instead of
    /// disappearing, so the header does not change shape between sessions.
    private var listRows: [(label: String, age: String, isStored: Bool)] {
        AppState.Section.allCases.compactMap { section in
            guard state.supports(section) else { return nil }
            guard let date = state.catalogUpdatedAt[section] else {
                return (section.shortTitle, "not loaded", false)
            }
            return (section.shortTitle, Self.ageLabel(date), true)
        }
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

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.12)) {
            state.accountMenuPresented = false
        }
    }

    /// Escape closes the menu even though it is not a key window of its own.
    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            dismiss()
            return nil
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}

/// Bottom-of-sidebar profile trigger: light avatar disc, source name, quiet
/// Finder-style hover. The provider's source name is kept as-is.
private struct ProfileRow: View {
    let name: String
    let highlighted: Bool

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            ProfileAvatar(size: 30)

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

private struct ProfileAvatar: View {
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.72))
            Image(systemName: "person.fill")
                .font(.system(size: size * 0.5, weight: .medium))
                .foregroundStyle(.white)
                .offset(y: 1)
        }
        .frame(width: size, height: size)
    }
}
