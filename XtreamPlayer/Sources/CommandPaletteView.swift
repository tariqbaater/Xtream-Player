import AppKit
import SwiftUI

/// A command for the ⌘K palette. Commands are rebuilt from current state each
/// time the palette opens, so unavailable targets (e.g. VOD on an M3U source)
/// simply aren't offered.
private struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let group: String
    let shortcut: String?
    let keywords: String
    let action: () -> Void
}

/// Searchable, keyboard-driven command overlay. It is deliberately independent
/// of the in-app dropdowns: arrow-key handling is installed only while this
/// overlay is on screen, via a local event monitor, so keys reach it even when
/// the search field holds focus.
struct CommandPaletteView: View {
    @EnvironmentObject private var state: AppState
    @Binding var isPresented: Bool

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var searchFocused: Bool
    @State private var keyMonitor: Any?

    private var commands: [PaletteCommand] {
        var result: [PaletteCommand] = []

        func add(
            _ id: String,
            _ title: String,
            _ subtitle: String,
            _ symbol: String,
            _ group: String,
            _ shortcut: String? = nil,
            _ keywords: String,
            _ action: @escaping () -> Void
        ) {
            result.append(
                PaletteCommand(
                    id: id, title: title, subtitle: subtitle, symbol: symbol,
                    group: group, shortcut: shortcut, keywords: keywords,
                    action: action
                )
            )
        }

        // Navigation
        add("live", "Live TV", "Browse channels", "dot.radiowaves.left.and.right",
            "Navigate", "⌘1", "live tv channels guide") { state.select(.live) }
        if state.supports(.movies) {
            add("movies", "Movies", "Browse the movie catalog", "film.fill",
                "Navigate", "⌘2", "movies films catalog") { state.select(.movies) }
        }
        if state.supports(.series) {
            add("series", "Series", "Browse shows and seasons", "rectangle.stack.fill",
                "Navigate", "⌘3", "series shows tv seasons") { state.select(.series) }
        }
        add("favorites", "Favorites", "Saved items in this section", "star.fill",
            "Navigate", "⌘D", "favorites favourites saved liked") { state.showFavorites() }
        if state.section != .live {
            add("continue", "Continue Watching", "Resume unfinished items", "play.circle",
                "Navigate", "⇧⌘L", "continue watching resume unfinished") {
                state.showContinueWatching()
            }
        }
        if state.browsingTitle(for: state.section) != nil {
            add("back", "Back to Categories", "Leave the current folder", "chevron.left",
                "Navigate", nil, "back categories folders up") { state.backToCategories() }
        }

        // Library
        add("reload", "Reload Section", "Refresh from the provider", "arrow.clockwise",
            "Library", "⌘R", "reload refresh update provider") {
            state.reloadCurrentSection()
        }
        add("category-settings", "Category Settings", "Choose visible folders", "square.grid.2x2",
            "Library", nil, "category settings folders hidden organize") {
            state.categorySettingsSection = state.section
        }
        add("sources", "Manage Sources", "Switch, rename or remove connections", "server.rack",
            "Library", nil, "sources connections servers manage switch rename") {
            state.sourcesViewPresented = true
        }
        add("add-source", "Add Source", "Connect another provider or playlist", "plus",
            "Library", nil, "add source connect provider playlist login") {
            state.sourcePickerPresented = true
        }

        // Player
        if state.playerItem != nil {
            add("close-player", "Close Player", "Return to the browser", "xmark.rectangle",
                "Player", "⌘W", "close player stop return browser") {
                state.playerItem = nil
            }
        }

        // Session
        add("sign-out", "Sign Out", "End this session", "rectangle.portrait.and.arrow.right",
            "Session", "⇧⌘Q", "sign out logout quit end session") {
            state.logout()
        }

        return result
    }

    private var filtered: [PaletteCommand] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return commands }
        return commands.filter { command in
            "\(command.title) \(command.subtitle) \(command.group) \(command.keywords)"
                .lowercased().contains(needle)
        }
    }

    private var grouped: [(group: String, items: [PaletteCommand])] {
        let grouped = Dictionary(grouping: filtered, by: \.group)
        return commands.map(\.group).uniqued.compactMap { group in
            guard let items = grouped[group] else { return nil }
            return (group, items)
        }
    }

    private var selectedCommand: PaletteCommand? {
        guard !filtered.isEmpty else { return nil }
        return filtered[min(max(selection, 0), filtered.count - 1)]
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Theme.scrimStrong)
                .contentShape(Rectangle())
                .onTapGesture { isPresented = false }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                header
                Divider().overlay(Theme.stroke)

                if filtered.isEmpty {
                    StateView(
                        icon: "magnifyingglass",
                        title: "No Commands",
                        message: "Nothing matches “\(query)”. Try a shorter phrase."
                    )
                    .frame(height: 260)
                } else {
                    results
                }

                Divider().overlay(Theme.stroke)
                footer
            }
            .frame(width: 620)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                    .stroke(Theme.stroke)
            )
            .themeShadow(.modal)
            .accessibilityLabel("Commands")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            searchFocused = true
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: query) { selection = 0 }
        .onChange(of: state.session == nil) { signedOut in
            if signedOut { isPresented = false }
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Space.md) {
            Image(systemName: "command")
                .font(.system(size: Theme.TextSize.title, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)

            TextField("Search commands…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: Theme.TextSize.subhead))
                .foregroundStyle(Theme.textPrimary)
                .focused($searchFocused)
                .accessibilityLabel("Search commands")
                .accessibilityHint("Type to filter, then press Return to run a command")

            Text("esc")
                .font(.system(size: Theme.TextSize.micro, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, Theme.Space.sm)
                .padding(.vertical, Theme.Space.tiny)
                .background(Theme.fillCapsule, in: Capsule())
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.lg)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.tiny, pinnedViews: .sectionHeaders) {
                    ForEach(grouped, id: \.group) { section in
                        Section {
                            ForEach(section.items) { command in
                                commandRow(command)
                                    .id(command.id)
                            }
                        } header: {
                            Text(section.group.uppercased())
                                .font(.system(size: Theme.TextSize.micro, weight: .bold))
                                .foregroundStyle(Theme.textTertiary)
                                .padding(.horizontal, Theme.Space.lg)
                                .padding(.vertical, Theme.Space.sm)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.surface)
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.sm)
                .padding(.vertical, Theme.Space.sm)
            }
            .frame(maxHeight: 420)
            // A nil anchor scrolls only when the row is off screen, so arrow
            // keys never leave the selection hidden below the fold.
            .onChange(of: selectedCommand?.id) { id in
                guard let id else { return }
                proxy.scrollTo(id, anchor: nil)
            }
        }
    }

    private func commandRow(_ command: PaletteCommand) -> some View {
        let index = filtered.firstIndex(where: { $0.id == command.id }) ?? 0
        let isSelected = index == selectedIndex

        return Button {
            run(command)
        } label: {
            HStack(spacing: Theme.Space.md) {
                Image(systemName: command.symbol)
                    .font(.system(size: Theme.TextSize.body, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.accentSoft : Theme.textSecondary)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                    Text(command.title)
                        .font(.system(size: Theme.TextSize.control, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(command.subtitle)
                        .font(.system(size: Theme.TextSize.microPlus))
                        .foregroundStyle(Theme.textTertiary)
                }

                Spacer()

                if let shortcut = command.shortcut {
                    Text(shortcut)
                        .font(.system(size: Theme.TextSize.micro))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, Theme.Space.lg)
            .padding(.vertical, Theme.Space.sm)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                    .fill(isSelected ? Theme.fillSelected : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(command.title). \(command.subtitle)")
        .accessibilityHint("Press Return to run")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var footer: some View {
        HStack(spacing: Theme.Space.lg) {
            Text("↑↓ navigate")
            Text("↵ run")
            Text("esc close")
            Spacer()
            Text("\(filtered.count) commands")
        }
        .font(.system(size: Theme.TextSize.micro))
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.md)
    }

    private var selectedIndex: Int {
        min(max(selection, 0), max(filtered.count - 1, 0))
    }

    private func run(_ command: PaletteCommand) {
        isPresented = false
        command.action()
    }

    private func move(_ delta: Int) {
        guard !filtered.isEmpty else { return }
        selection = (selectedIndex + delta + filtered.count) % filtered.count
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty else {
                return event
            }
            // While an input method is composing text, Return belongs to the
            // IME — letting it confirm a candidate instead of running a command.
            if let field = NSApp.keyWindow?.firstResponder as? NSTextView,
               field.markedRange().length > 0 {
                return event
            }
            switch Int(event.keyCode) {
            case 125: // down arrow
                move(1)
                return nil
            case 126: // up arrow
                move(-1)
                return nil
            case 36: // return
                if let selectedCommand { run(selectedCommand) }
                return nil
            case 53: // escape
                isPresented = false
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

private extension Array where Element: Hashable {
    /// Stable de-duplication — SwiftUI's section headers must keep a single
    /// ordering even though commands are grouped into a dictionary.
    var uniqued: [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
