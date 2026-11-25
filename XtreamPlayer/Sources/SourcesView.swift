import SwiftUI

/// The saved-source list and EPG feed editor. Selecting a name reconnects
/// instantly; adding, renaming and removing are all available here without
/// signing out, and the EPG tab merges one or more XMLTV feeds.
struct SourcesView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    private enum Tab: String, CaseIterable, Identifiable {
        case sources = "Sources"
        case epg = "EPG"

        var id: String { rawValue }
    }

    @State private var tab: Tab = .sources
    @State private var showingAddSheet = false
    @State private var renameTarget: SavedSource?
    @State private var renameText = ""
    @State private var removeTarget: SavedSource?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabPicker
            Divider().overlay(Theme.stroke)

            switch tab {
            case .sources:
                sourcesContent
                Divider().overlay(Theme.stroke)
                footer
            case .epg:
                epgContent
            }
        }
        .frame(width: 480, height: 540)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingAddSheet) {
            LoginView {
                state.cancelSourcePicker()
                showingAddSheet = false
            }
            .environmentObject(state)
            .frame(minWidth: 500, minHeight: 640)
        }
        .alert("Rename Source", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("Source name", text: $renameText)
            Button("Cancel", role: .cancel) { renameTarget = nil }
            Button("Rename") {
                if let target = renameTarget { state.renameSavedSource(target, to: renameText) }
                renameTarget = nil
            }
        } message: {
            Text("This name appears in the sidebar and the source picker.")
        }
        .alert("Remove source?", isPresented: Binding(
            get: { removeTarget != nil },
            set: { if !$0 { removeTarget = nil } }
        )) {
            Button("Remove", role: .destructive) {
                if let target = removeTarget { state.removeSavedSource(target) }
                removeTarget = nil
            }
            Button("Cancel", role: .cancel) { removeTarget = nil }
        } message: {
            Text(removeMessage)
        }
    }

    private var tabPicker: some View {
        Picker("Manage", selection: $tab) {
            ForEach(Tab.allCases) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, Theme.Space.xxxl)
        .padding(.bottom, Theme.Space.xxl)
    }

    private var sourcesContent: some View {
        ScrollView {
            VStack(spacing: Theme.Space.md) {
                if state.savedSources.isEmpty {
                    StateView(
                        icon: "server.rack",
                        title: "No saved sources",
                        message: "Add an Xtream server or an M3U playlist to switch between them here."
                    )
                } else {
                    ForEach(state.savedSources) { source in
                        sourceRow(source)
                    }
                }
            }
            .padding(Theme.Space.xxl)
        }
    }

    private var epgContent: some View {
        ScrollView {
            EPGSourceView()
                .padding(Theme.Space.xxl)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Space.tinyPlus) {
                Text("Sources")
                    .font(.system(size: Theme.TextSize.title, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(tab == .sources
                     ? "Click a name to switch without signing out"
                     : "Configure XMLTV guide feeds")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: Theme.TextSize.titleSmall))
                    .foregroundStyle(Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled(true)
            .help("Close")
            .accessibilityLabel("Close sources")
        }
        .padding(.horizontal, Theme.Space.xxxl)
        .padding(.top, Theme.Space.xxl)
        .padding(.bottom, Theme.Space.md)
    }

    private var footer: some View {
        HStack {
            Text("\(state.savedSources.count) saved \(state.savedSources.count == 1 ? "source" : "sources")")
                .font(.system(size: Theme.TextSize.metaPlus))
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            Button {
                state.sourceKindBeforePicker = state.session?.sourceKind
                state.sourceName = ""
                showingAddSheet = true
            } label: {
                HStack(spacing: Theme.Space.xsPlus) {
                    Image(systemName: "plus")
                        .font(.system(size: Theme.TextSize.meta, weight: .bold))
                    Text("Add Source")
                        .font(.system(size: Theme.TextSize.row, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, Theme.Space.lgPlus)
                .padding(.vertical, Theme.Space.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                        .fill(Theme.accentGradient)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Add another Xtream server or M3U playlist")
        }
        .padding(.horizontal, Theme.Space.xxxl)
        .padding(.vertical, Theme.Space.xl)
    }

    private func sourceRow(_ source: SavedSource) -> some View {
        let active = source.id == state.session?.sourceID
        return HStack(spacing: Theme.Space.lg) {
            Image(systemName: source.icon)
                .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                .foregroundStyle(active ? Theme.accentSoft : Theme.textSecondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                HStack(spacing: Theme.Space.xsPlus) {
                    Text(source.name)
                        .font(.system(size: Theme.TextSize.control, weight: active ? .semibold : .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if active {
                        Text("ACTIVE")
                            .font(.system(size: Theme.TextSize.micro, weight: .bold))
                            .foregroundStyle(Theme.accentSoft)
                    }
                }
                Text(source.subtitle)
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if !active {
                Button {
                    Task { await state.connectToSavedSource(source) }
                    dismiss()
                } label: {
                    Text("Switch")
                        .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Switch to \(source.name)")
            }

            Button {
                renameText = source.name
                renameTarget = source
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .help("Rename \(source.name)")
            .accessibilityLabel("Rename \(source.name)")

            Button {
                removeTarget = source
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.accent.opacity(0.85))
            }
            .buttonStyle(.plain)
            .help("Remove \(source.name)")
            .accessibilityLabel("Remove \(source.name)")
        }
        .padding(.horizontal, Theme.Space.lgPlus)
        .padding(.vertical, Theme.Space.mdPlus)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                .fill(active ? Theme.fillHoverQuiet : Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                .stroke(active ? Theme.accent.opacity(0.45) : Theme.stroke)
        )
        .contentShape(Rectangle())
    }

    private var removeMessage: String {
        guard let target = removeTarget else { return "" }
        if target.id == state.session?.sourceID {
            return "\(target.name) will be forgotten and the next saved source will be connected. Cached listings for it will be deleted."
        }
        return "\(target.name) and its cached listings will be removed from this Mac."
    }
}
