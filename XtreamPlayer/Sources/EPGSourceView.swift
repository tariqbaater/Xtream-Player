import SwiftUI

/// Small sheet for testing XMLTV feeds without editing defaults or rebuilding.
/// The schedule parser accepts plain XML and gzip, so both Open-EPG URLs are
/// offered as presets alongside any pasted URL.
struct EPGSourceView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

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
                Text("EPG Source")
                    .font(.system(size: Theme.TextSize.title, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Paste an XMLTV feed URL. The schedule matches channels by the provider’s EPG id, then by channel name.")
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

            if let error = state.epgError {
                HStack(spacing: Theme.Space.sm) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: Theme.TextSize.meta))
                    Text(error)
                        .font(.system(size: Theme.TextSize.meta))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.danger)
            }

            HStack(spacing: Theme.Space.md) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .focusEffectDisabled(true)
                Button("Use Source") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(validURL == nil)
                    .focusEffectDisabled(true)
            }
        }
        .padding(Theme.Space.xxxlPlus)
        .frame(width: 560, alignment: .leading)
        .background(Theme.background)
        .onAppear { urlText = state.epgSourceURL }
    }

    private func presetButton(_ title: String, url: String) -> some View {
        Button {
            urlText = url
        } label: {
            Text(title)
                .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, Theme.Space.xsPlus)
                .background(Theme.surfaceRaised, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled(true)
    }

    private func save() {
        guard validURL != nil else { return }
        state.epgSourceURL = trimmedURL
        dismiss()
        Task { await state.reloadEPG() }
    }
}
