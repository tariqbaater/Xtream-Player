import SwiftUI

/// XMLTV feed list. Lives as the EPG tab of the manage-sources sheet so the
/// guide can combine feeds from more than one provider site.
struct EPGSourceView: View {
    @EnvironmentObject private var state: AppState

    @State private var urlText = ""
    @State private var addMessage: String?

    private var trimmedURL: String {
        urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validURL: URL? {
        AppState.epgURL(from: trimmedURL)
    }

    private var isDuplicate: Bool {
        !trimmedURL.isEmpty && state.epgSourceURLs.contains(trimmedURL)
    }

    private var canSubmit: Bool {
        !trimmedURL.isEmpty && !isDuplicate
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("XMLTV Guides")
                    .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Add feeds from one or more sites. Feeds are checked top to bottom; the first one that has a channel supplies its schedule.")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            feedList
            addRow
            presets
            status

            HStack(spacing: Theme.Space.md) {
                Button {
                    Task { await state.reloadEPG() }
                } label: {
                    HStack(spacing: Theme.Space.xsPlus) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        Text("Refresh All")
                            .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.lg)
                    .padding(.vertical, Theme.Space.sm)
                    .background(Theme.surfaceRaised, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(state.epgLoading || state.epgSourceURLs.isEmpty)
                .opacity(state.epgLoading || state.epgSourceURLs.isEmpty ? 0.5 : 1)
                .focusEffectDisabled(true)

                Spacer(minLength: 4)
            }
        }
        .onChange(of: urlText) { _, _ in addMessage = nil }
    }

    private var feedList: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack {
                Text("Feeds")
                    .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Text("\(state.epgSourceURLs.count)")
                    .font(.system(size: Theme.TextSize.caption, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }

            if state.epgSourceURLs.isEmpty {
                Text("No feeds yet. Add a URL below or pick a preset.")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Space.mdPlus)
                    .padding(.vertical, Theme.Space.md)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                            .fill(Theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                            .stroke(Theme.stroke)
                    )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(state.epgSourceURLs.enumerated()), id: \.element) { entry in
                        feedRow(index: entry.offset, source: entry.element)
                        if entry.offset < state.epgSourceURLs.count - 1 {
                            Divider().overlay(Theme.stroke)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                        .fill(Theme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                        .stroke(Theme.stroke)
                )
            }
        }
    }

    private func feedRow(index: Int, source: String) -> some View {
        HStack(spacing: Theme.Space.md) {
            Text("\(index + 1)")
                .font(.system(size: Theme.TextSize.caption, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 16, alignment: .trailing)

            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text(URL(string: source)?.host ?? source)
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(source)
                    .font(.system(size: Theme.TextSize.meta, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Button {
                state.removeEPGSource(source)
                Task { await state.reloadEPG() }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.accent.opacity(0.85))
            }
            .buttonStyle(.plain)
            .help("Remove this feed")
            .accessibilityLabel("Remove \(URL(string: source)?.host ?? source)")
        }
        .padding(.horizontal, Theme.Space.mdPlus)
        .padding(.vertical, Theme.Space.md)
    }

    private var addRow: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            Text("Add a feed")
                .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)

            HStack(spacing: Theme.Space.sm) {
                TextField("https://example.com/guide.xml.gz", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: Theme.TextSize.control, design: .monospaced))
                    .disableAutocorrection(true)
                    .accessibilityLabel("XMLTV feed URL")
                    .onSubmit(addFeed)

                Button("Add") { addFeed() }
                    .buttonStyle(.plain)
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, Theme.Space.lgPlus)
                    .padding(.vertical, Theme.Space.sm)
                    .background(Theme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.45)
                    .focusEffectDisabled(true)
            }

            if let addMessage {
                Text(addMessage)
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.accentSoft)
            } else if isDuplicate {
                Text("That feed is already in the list.")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            Text("Presets")
                .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
            HStack(spacing: Theme.Space.sm) {
                presetButton("epgshare beIN", url: AppState.defaultEPGSourceURL)
                presetButton("Open-EPG (gzip)", url: AppState.openEPGSourceURL)
                presetButton("Open-EPG (XML)", url: AppState.openEPGPlainSourceURL)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if state.epgLoading {
            HStack(spacing: Theme.Space.sm) {
                ProgressView()
                    .controlSize(.small)
                Text(state.epgGuide == nil ? "Loading guide…" : "Refreshing guide…")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textSecondary)
            }
        }

        if let error = state.epgError {
            HStack(alignment: .top, spacing: Theme.Space.sm) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: Theme.TextSize.meta))
                Text(error)
                    .font(.system(size: Theme.TextSize.meta))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.danger)
        } else if let warning = state.epgWarning {
            HStack(alignment: .top, spacing: Theme.Space.sm) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: Theme.TextSize.meta))
                Text(warning)
                    .font(.system(size: Theme.TextSize.meta))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.accentSoft)
        }

        if let guide = state.epgGuide {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.success)
                Text("\(guide.feedCount) \(guide.feedCount == 1 ? "feed" : "feeds") · \(guide.channels.count) channels · \(guide.programs.count) programmes · \(ageText(guide.fetchedAt))")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
        } else if !state.epgLoading && state.epgError == nil {
            Text("No guide loaded yet. Add a feed to fetch one.")
                .font(.system(size: Theme.TextSize.meta))
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private func presetButton(_ title: String, url: String) -> some View {
        let added = state.epgSourceURLs.contains(url)
        return Button {
            guard !added else { return }
            addMessage = nil
            state.addEPGSource(url)
            Task { await state.reloadEPG() }
        } label: {
            HStack(spacing: Theme.Space.xs) {
                if added {
                    Image(systemName: "checkmark")
                        .font(.system(size: Theme.TextSize.micro, weight: .bold))
                }
                Text(title)
            }
            .font(.system(size: Theme.TextSize.meta, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.Space.md)
            .padding(.vertical, Theme.Space.xsPlus)
            .background(Theme.surfaceRaised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(added)
        .opacity(added ? 0.55 : 1)
        .help(added ? "Already added" : "Add \(title)")
        .focusEffectDisabled(true)
    }

    private func addFeed() {
        guard validURL != nil else {
            addMessage = "Enter a valid http(s) XMLTV URL."
            return
        }
        guard !isDuplicate else {
            addMessage = "That feed is already in the list."
            return
        }
        state.addEPGSource(trimmedURL)
        urlText = ""
        addMessage = nil
        Task { await state.reloadEPG() }
    }

    private func ageText(_ fetched: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(fetched) / 60))
        if minutes < 1 { return "updated just now" }
        if minutes < 60 { return "updated \(minutes) min ago" }
        return "updated \(minutes / 60) h ago"
    }
}
