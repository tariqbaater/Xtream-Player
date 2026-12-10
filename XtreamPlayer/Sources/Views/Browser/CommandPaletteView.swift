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

/// Searchable, keyboard-driven command overlay. Navigation uses SwiftUI's
/// focus system (`onMoveCommand` for arrows, `onKeyPress` for typing and
/// actions) rather than an NSEvent monitor: a monitor is unreliable once the
/// text field's AppKit field editor owns the key event. Nothing here touches
/// the in-app dropdowns.
struct CommandPaletteView: View {
    @EnvironmentObject private var state: AppState
    @Binding var isPresented: Bool

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var panelFocused: Bool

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
        add("favorites", "Favorites", "Saved items in this section", "heart.fill",
            "Navigate", "⇧⌘F", "favorites favourites saved liked") { state.showFavorites() }
        // The browser's search field is gone while the full-screen player is
        // up, so don't offer a command that can't do anything.
        if state.playerItem == nil {
            add("search", "Search", "Find in this section", "magnifyingglass",
                "Navigate", "⌘F", "search find filter lookup catalog") {
                state.focusCatalogSearch()
            }
        }
        if state.section != .live {
            add("continue", "Continue Watching", "Resume unfinished items", "play.circle",
                "Navigate", "⇧⌘C", "continue watching resume unfinished") {
                state.showContinueWatching()
            }
        }
        if state.browsingTitle(for: state.section) != nil {
            add("back", "Back to Categories", "Leave the current folder", "chevron.left",
                "Navigate", nil, "back categories folders up") { state.goBack() }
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
            state.openSources()
        }
        add("collections", "Movie Collections", "Find sequels and trilogies in your movie library", "rectangle.stack.fill",
            "Library", nil, "collections sequels trilogies franchise movies tmdb") {
            state.showCollections()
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

    private var selectedIndex: Int {
        min(max(selection, 0), max(filtered.count - 1, 0))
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
            .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
            .themeShadow(.modal)
            .accessibilityLabel("Commands")
            .focusable()
            .focused($panelFocused)
            // The panel must hold focus for key handling, but the system's
            // blue focus ring around the whole dialog is not part of the design.
            .focusEffectDisabled(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            // Focus has to be claimed after the view enters the hierarchy.
            DispatchQueue.main.async { panelFocused = true }
        }
        .onChange(of: query) { selection = 0 }
        .onChange(of: state.session == nil) { signedOut in
            if signedOut { isPresented = false }
        }
        // Apple's recommended API for arrow-key navigation. Returning
        // `.ignored` from onKeyPress below lets arrows reach this modifier.
        .onMoveCommand { direction in
            switch direction {
            case .down: move(1)
            case .up: move(-1)
            default: break
            }
        }
        .onKeyPress { press in
            handle(press)
        }
    }

    /// A search field look-alike. The panel itself holds focus, so typing is
    /// handled in `handle(_:)`, where arrow keys cannot be swallowed by an
    /// AppKit field editor.
    private var header: some View {
        HStack(spacing: Theme.Space.md) {
            Image(systemName: "command")
                .font(.system(size: Theme.TextSize.title, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)

            HStack(spacing: Theme.Space.sm) {
                if query.isEmpty {
                    Text("Search commands…")
                        .foregroundStyle(Theme.textTertiary)
                } else {
                    Text(query)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                }
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 1, height: 15)
                    .opacity(panelFocused ? 1 : 0)
                Spacer(minLength: 0)
            }
            .font(.system(size: Theme.TextSize.subhead))
            .accessibilityLabel("Search commands")
            .accessibilityValue(query.isEmpty ? "Empty" : query)
            .contentShape(Rectangle())
            .onTapGesture { panelFocused = true }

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
                    .foregroundStyle(isSelected ? Theme.onAccent : Theme.textSecondary)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                    Text(command.title)
                        .font(.system(size: Theme.TextSize.control, weight: .semibold))
                        .foregroundStyle(isSelected ? Theme.onAccent : Theme.textPrimary)
                    Text(command.subtitle)
                        .font(.system(size: Theme.TextSize.microPlus))
                        .foregroundStyle(isSelected ? Theme.onAccent.opacity(0.72) : Theme.textTertiary)
                }

                Spacer()

                if let shortcut = command.shortcut {
                    Text(shortcut)
                        .font(.system(size: Theme.TextSize.micro, weight: .medium))
                        .foregroundStyle(isSelected ? Theme.onAccent.opacity(0.72) : Theme.textTertiary)
                }
            }
            .padding(.horizontal, Theme.Space.lg)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                    .fill(isSelected ? Theme.accent : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(command.title). \(command.subtitle)")
        .accessibilityHint("Press Return to run")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var footer: some View {
        HStack(spacing: Theme.Space.xl) {
            keyHint("↑↓", "navigate")
            keyHint("↵", "run")
            keyHint("esc", "close")
            Spacer()
            Text("\(filtered.count) command\(filtered.count == 1 ? "" : "s")")
                .font(.system(size: Theme.TextSize.micro))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.md)
    }

    /// Key cap plus its verb, the way macOS hints read in a search field footer.
    private func keyHint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Text(keys)
                .font(.system(size: Theme.TextSize.micro, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Space.sm)
                .frame(height: 16)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous)
                        .fill(Theme.fillControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous)
                        .stroke(Theme.stroke, lineWidth: 0.5)
                )
            Text(label)
                .font(.system(size: Theme.TextSize.micro))
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private func run(_ command: PaletteCommand) {
        isPresented = false
        command.action()
    }

    private func move(_ delta: Int) {
        guard !filtered.isEmpty else { return }
        selection = (selectedIndex + delta + filtered.count) % filtered.count
    }

    @discardableResult
    private func handle(_ press: KeyPress) -> KeyPress.Result {
        if press.key == .return {
            if let selectedCommand { run(selectedCommand) }
            return .handled
        }
        if press.key == .escape {
            isPresented = false
            return .handled
        }
        // SwiftUI's KeyEquivalent.delete is U+0008, but macOS backspace key
        // events often arrive as U+007F. Handle both, otherwise the control
        // character falls through to the typing branch and gets appended.
        let isBackspace = press.key == .delete
            || press.characters == "\u{7F}"
            || press.characters == "\u{8}"
        if isBackspace {
            if !query.isEmpty { query.removeLast() }
            return .handled
        }
        if press.modifiers.contains(.command) {
            switch press.characters.lowercased() {
            case "v":
                if let pasted = NSPasteboard.general.string(forType: .string) {
                    query += pasted
                }
                return .handled
            case "f":
                // Usually AppKit's menu key equivalent wins and runs
                // `focusCatalogSearch()` itself. This path still matters when
                // that menu item is disabled (e.g. during playback) — consume
                // the key so a stray "f" is not appended to the palette query.
                if state.playerItem == nil { state.focusCatalogSearch() }
                return .handled
            case "a":
                query = ""
                return .handled
            default:
                return .ignored
            }
        }
        // Arrow presses have no characters; leave them for onMoveCommand.
        // Never append control characters — an unrecognised delete variant
        // must not put invisible junk in the search text.
        guard !press.characters.isEmpty,
              press.modifiers.isEmpty,
              press.characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return .ignored }
        query += press.characters
        return .handled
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
