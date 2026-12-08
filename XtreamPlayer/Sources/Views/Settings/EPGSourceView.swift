import SwiftUI

/// Sheet for adding one XMLTV feed to the EPG tab. Multiple feeds from
/// different sites are merged in the order they were added.
struct EPGSourceView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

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

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            VStack(alignment: .leading, spacing: Theme.Space.tinyPlus) {
                Text("Add EPG Feed")
                    .font(.system(size: Theme.TextSize.title, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("Paste an XMLTV feed URL or pick a preset. Feeds are merged in the order they are added; the first one with a channel supplies its schedule.")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                Text("URL")
                    .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                TextField("https://example.com/guide.xml.gz", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: Theme.TextSize.control, design: .monospaced))
                    .disableAutocorrection(true)
                    .accessibilityLabel("XMLTV source URL")
                    .onSubmit(addFeed)
            }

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

            if let addMessage {
                Text(addMessage)
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.danger)
            } else if isDuplicate {
                Text("That feed is already in the list.")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.warning)
            }

            status

            HStack(spacing: Theme.Space.md) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .focusEffectDisabled(true)
                Button("Add Feed") { addFeed() }
                    .buttonStyle(.plain)
                    .font(.system(size: Theme.TextSize.row, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, Theme.Space.xlPlus)
                    .padding(.vertical, Theme.Space.sm)
                    .background(Theme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
                    .disabled(validURL == nil || isDuplicate)
                    .opacity(validURL == nil || isDuplicate ? 0.45 : 1)
                    .keyboardShortcut(.defaultAction)
                    .focusEffectDisabled(true)
            }
        }
        .padding(Theme.Space.xxxlPlus)
        .frame(width: 520, alignment: .leading)
        .themeGlass(.panel, shape: Rectangle())
        .preferredColorScheme(.dark)
        .onChange(of: urlText) { _, _ in addMessage = nil }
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
        } else if let error = state.epgError {
            statusLine(error, icon: "exclamationmark.triangle", color: Theme.danger)
        } else if let warning = state.epgWarning {
            statusLine(warning, icon: "exclamationmark.triangle", color: Theme.warning)
        } else if let guide = state.epgGuide {
            statusLine("\(guide.feedCount) \(guide.feedCount == 1 ? "feed" : "feeds") · \(guide.channels.count) channels · \(guide.programs.count) programmes · \(ageText(guide.fetchedAt))",
                       icon: "checkmark.circle.fill", color: Theme.success)
        } else {
            statusLine("No guide loaded yet.", icon: "calendar.badge.clock", color: Theme.textTertiary)
        }
    }

    private func statusLine(_ text: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.sm) {
            Image(systemName: icon)
                .font(.system(size: Theme.TextSize.meta))
            Text(text)
                .font(.system(size: Theme.TextSize.meta))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
    }

    private func presetButton(_ title: String, url: String) -> some View {
        let added = state.epgSourceURLs.contains(url)
        return Button {
            guard !added else { return }
            addMessage = nil
            urlText = url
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
        .help(added ? "Already added" : "Use \(title)")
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
        dismiss()
        Task { await state.reloadEPG() }
    }

    private func ageText(_ fetched: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(fetched) / 60))
        if minutes < 1 { return "updated just now" }
        if minutes < 60 { return "updated \(minutes) min ago" }
        return "updated \(minutes / 60) h ago"
    }
}
