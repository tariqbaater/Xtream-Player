import SwiftUI

/// XMLTV feed editor. Lives as the EPG tab of the manage-sources sheet so the
/// guide is configured from the same place as the provider sources.
struct EPGSourceView: View {
    @EnvironmentObject private var state: AppState

    @State private var urlText = ""

    private var trimmedURL: String {
        urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validURL: URL? {
        guard let url = URL(string: trimmedURL),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("XMLTV Guide")
                    .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Paste an XMLTV feed URL. The guide matches channels by the provider’s EPG id, then by channel name.")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textSecondary)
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

            status

            HStack(spacing: Theme.Space.md) {
                Button {
                    Task { await state.reloadEPG() }
                } label: {
                    HStack(spacing: Theme.Space.xsPlus) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        Text("Refresh Now")
                            .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.lg)
                    .padding(.vertical, Theme.Space.sm)
                    .background(Theme.surfaceRaised, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(state.epgLoading)
                .opacity(state.epgLoading ? 0.5 : 1)
                .focusEffectDisabled(true)

                Spacer(minLength: 4)

                Button("Save") { save() }
                    .buttonStyle(.plain)
                    .font(.system(size: Theme.TextSize.row, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, Theme.Space.xlPlus)
                    .padding(.vertical, Theme.Space.sm)
                    .background(Theme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
                    .disabled(validURL == nil)
                    .opacity(validURL == nil ? 0.45 : 1)
                    .keyboardShortcut(.defaultAction)
                    .focusEffectDisabled(true)
            }
        }
        .onAppear { urlText = state.epgSourceURL }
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
            HStack(alignment: .top, spacing: Theme.Space.sm) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: Theme.TextSize.meta))
                Text(error)
                    .font(.system(size: Theme.TextSize.meta))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.danger)
        } else if let guide = state.epgGuide {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.success)
                Text("\(guide.channels.count) channels · \(guide.programs.count) programmes · \(ageText(guide.fetchedAt))")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
        } else {
            Text("No guide loaded yet. Save a URL to fetch one.")
                .font(.system(size: Theme.TextSize.meta))
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private func presetButton(_ title: String, url: String) -> some View {
        Button {
            urlText = url
        } label: {
            Text(title)
                .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, Theme.Space.xsPlus)
                .background(Theme.surfaceRaised, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled(true)
    }

    private func ageText(_ fetched: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(fetched) / 60))
        if minutes < 1 { return "updated just now" }
        if minutes < 60 { return "updated \(minutes) min ago" }
        return "updated \(minutes / 60) h ago"
    }

    private func save() {
        guard validURL != nil else { return }
        if trimmedURL != state.epgSourceURL {
            state.epgSourceURL = trimmedURL
        }
        Task { await state.reloadEPG() }
    }
}
