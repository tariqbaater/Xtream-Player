import SwiftUI

enum SourcesTab: String, CaseIterable, Identifiable {
    case sources = "Sources"
    case epg = "EPG"
    case tmdb = "TMDb"
    case subtitles = "Subtitles"

    var id: String { rawValue }
}

/// The saved-source list, EPG feed editor and optional TMDb key. Selecting a
/// name reconnects instantly; adding, renaming and removing are all available
/// here without signing out.
struct SourcesView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var tab: SourcesTab
    @State private var showingAddSheet = false
    @State private var showingAddFeedSheet = false
    @State private var renameTarget: SavedSource?
    @State private var renameText = ""
    @State private var removeTarget: SavedSource?
    @State private var tmdbKeyDraft = ""
    @State private var tmdbStatus: String?
    @State private var tmdbStatusIsError = false
    @State private var tmdbBusy = false

    @State private var osKeyDraft = ""
    @State private var osUsernameDraft = ""
    @State private var osPasswordDraft = ""
    @State private var osLanguagesDraft = "en"
    @State private var osIncludeHI = true
    @State private var osIncludeAI = true
    @State private var osTrustedOnly = false
    @State private var osAutoFetch = false
    @State private var osStatus: String?
    @State private var osStatusIsError = false
    @State private var osBusy = false

    init(initialTab: SourcesTab = .sources) {
        _tab = State(initialValue: initialTab)
    }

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
                Divider().overlay(Theme.stroke)
                epgFooter
            case .tmdb:
                tmdbContent
                Divider().overlay(Theme.stroke)
                tmdbFooter
            case .subtitles:
                subtitlesContent
                Divider().overlay(Theme.stroke)
                subtitlesFooter
            }
        }
        .frame(width: 480, height: 540)
        .themeGlass(.panel, shape: Rectangle())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingAddSheet) {
            LoginView {
                state.cancelSourcePicker()
                showingAddSheet = false
            }
            .environmentObject(state)
            .frame(minWidth: 500, minHeight: 640)
        }
        .sheet(isPresented: $showingAddFeedSheet) {
            EPGSourceView()
                .environmentObject(state)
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
        .onAppear {
            tmdbKeyDraft = state.tmdbCredential?.value ?? ""
            loadSubtitleDrafts()
        }
        .onChange(of: state.tmdbCredential?.value) { _, newValue in
            tmdbKeyDraft = newValue ?? ""
        }
        .onChange(of: state.openSubtitlesCredential?.apiKey) { _, newValue in
            if let newValue { osKeyDraft = newValue }
        }
    }

    private var tabPicker: some View {
        Picker("Manage", selection: $tab) {
            ForEach(SourcesTab.allCases) { tab in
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
            VStack(spacing: Theme.Space.md) {
                if state.epgSourceURLs.isEmpty {
                    StateView(
                        icon: "calendar.badge.clock",
                        title: "No EPG feeds",
                        message: "Add an XMLTV feed URL or pick a preset to fill the live guide."
                    )
                } else {
                    ForEach(Array(state.epgSourceURLs.enumerated()), id: \.element) { entry in
                        epgFeedRow(index: entry.offset, url: entry.element)
                    }
                }
            }
            .padding(Theme.Space.xxl)
        }
    }

    private var epgFooter: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text("\(state.epgSourceURLs.count) EPG \(state.epgSourceURLs.count == 1 ? "feed" : "feeds")")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textTertiary)
                Text(epgStatusText)
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(epgStatusColor)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                showingAddFeedSheet = true
            } label: {
                HStack(spacing: Theme.Space.xsPlus) {
                    Image(systemName: "plus")
                        .font(.system(size: Theme.TextSize.meta, weight: .bold))
                    Text("Add Feed")
                        .font(.system(size: Theme.TextSize.row, weight: .semibold))
                }
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, Theme.Space.lgPlus)
                .padding(.vertical, Theme.Space.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                        .fill(Theme.accentGradient)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Add another XMLTV feed")
        }
        .padding(.horizontal, Theme.Space.xxxl)
        .padding(.vertical, Theme.Space.xl)
    }

    private var tmdbContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lgPlus) {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("TMDb API key")
                        .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                    SecureField("API read access token or legacy API key", text: $tmdbKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: Theme.TextSize.control, design: .monospaced))
                        .disableAutocorrection(true)
                        .accessibilityLabel("TMDb API key")
                        .onSubmit(saveTMDbKey)
                }

                Text("Add a key for TMDb-powered features: movie collections, cast matching, and higher-quality hero artwork. The key is stored in the Keychain and is never written to a settings file.")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if state.hasTMDbKey {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("Hero artwork")
                            .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                            .foregroundStyle(Theme.textTertiary)
                        Text("Pull TMDb backdrops for movies and series. Use this if hero images look cropped badly or provider artwork is low quality.")
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let refreshed = state.tmdbArtworkLastRefreshed {
                            Text("Last refreshed \(refreshed.formatted(date: .abbreviated, time: .shortened))")
                                .font(.system(size: Theme.TextSize.meta))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }

                if let tmdbStatus {
                    Text(tmdbStatus)
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(tmdbStatusIsError ? Theme.danger : Theme.success)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let artworkStatus = state.tmdbArtworkStatus {
                    Text(artworkStatus)
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.Space.xxl)
        }
    }

    private var tmdbFooter: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text(state.hasTMDbKey ? "TMDb enabled" : "TMDb disabled")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(state.hasTMDbKey ? Theme.success : Theme.textTertiary)
                Text(state.hasTMDbKey
                     ? "Stored in Keychain · not shown here"
                     : "Collections are hidden until a key is saved")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer()
            if state.hasTMDbKey {
                Button {
                    Task { await state.refreshTMDbArtwork(force: true) }
                } label: {
                    HStack(spacing: Theme.Space.xsPlus) {
                        if state.isRefreshingTMDbArtwork { ProgressView().controlSize(.small) }
                        Text(state.isRefreshingTMDbArtwork ? "Refreshing…" : "Refresh Artwork")
                            .font(.system(size: Theme.TextSize.row, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .padding(.trailing, Theme.Space.md)
                .disabled(tmdbBusy || state.isRefreshingTMDbArtwork)
                .opacity(tmdbBusy || state.isRefreshingTMDbArtwork ? 0.45 : 1)

                Button("Remove") { removeTMDbKey() }
                    .buttonStyle(.plain)
                    .font(.system(size: Theme.TextSize.row, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.trailing, Theme.Space.md)
                    .disabled(tmdbBusy || state.isRefreshingTMDbArtwork)
                    .opacity(tmdbBusy || state.isRefreshingTMDbArtwork ? 0.45 : 1)
            }
            Button { saveTMDbKey() } label: {
                HStack(spacing: Theme.Space.xsPlus) {
                    if tmdbBusy { ProgressView().controlSize(.small) }
                    Text(tmdbBusy ? "Checking…" : "Save Key")
                        .font(.system(size: Theme.TextSize.row, weight: .semibold))
                }
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, Theme.Space.lgPlus)
                .padding(.vertical, Theme.Space.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                        .fill(Theme.accentGradient)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(tmdbBusy || tmdbKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(tmdbBusy || tmdbKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, Theme.Space.xxxl)
        .padding(.vertical, Theme.Space.xl)
    }

    private func saveTMDbKey() {
        let key = tmdbKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !tmdbBusy else { return }
        tmdbBusy = true
        tmdbStatus = nil
        Task {
            do {
                try await state.saveTMDbAPIKey(key)
                await MainActor.run {
                    tmdbStatus = "Key saved. Movie Collections is available in the Movies sidebar."
                    tmdbStatusIsError = false
                    tmdbBusy = false
                }
            } catch {
                await MainActor.run {
                    tmdbStatus = error.localizedDescription
                    tmdbStatusIsError = true
                    tmdbBusy = false
                }
            }
        }
    }

    private func removeTMDbKey() {
        guard state.removeTMDbAPIKey() else {
            tmdbStatus = "The key could not be removed from the Keychain. Try again."
            tmdbStatusIsError = true
            return
        }
        tmdbKeyDraft = ""
        tmdbStatus = "Key removed from the Keychain."
        tmdbStatusIsError = false
    }

    // MARK: Subtitles

    private var subtitlesContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lgPlus) {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("OpenSubtitles API key")
                        .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                    SecureField("API key", text: $osKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: Theme.TextSize.control, design: .monospaced))
                        .disableAutocorrection(true)
                        .accessibilityLabel("OpenSubtitles API key")
                        .onSubmit(saveSubtitles)
                }

                Text("Create an API consumer key in your OpenSubtitles account. It is stored in the Keychain, never in a settings file or log. You need your own key — the app does not ship a shared one.")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("Account (optional)")
                        .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                    TextField("OpenSubtitles username", text: $osUsernameDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: Theme.TextSize.control))
                        .disableAutocorrection(true)
                        .accessibilityLabel("OpenSubtitles username")
                    SecureField("Password", text: $osPasswordDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: Theme.TextSize.control))
                        .accessibilityLabel("OpenSubtitles password")
                        .onSubmit(saveSubtitles)
                }

                Text("Signing in raises the daily download allowance and may be required to download. Leave both fields empty to use anonymous downloads.")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("Preferred languages")
                        .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                    TextField("en,es,fr", text: $osLanguagesDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: Theme.TextSize.control, design: .monospaced))
                        .disableAutocorrection(true)
                        .accessibilityLabel("Preferred subtitle languages")
                    Text("Comma-separated language codes, e.g. en,pt-BR,zh-Hans. The player's Online subtitles panel can override the first language for one search.")
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: Theme.Space.xsPlus) {
                    Toggle("Include hearing-impaired subtitles", isOn: $osIncludeHI)
                    Toggle("Include AI-translated subtitles", isOn: $osIncludeAI)
                    Toggle("Trusted sources only", isOn: $osTrustedOnly)
                    Toggle("Auto-load the best match", isOn: $osAutoFetch)
                }
                .font(.system(size: Theme.TextSize.row))
                .foregroundStyle(Theme.textHover)

                Text("With auto-load on, the top ranked result for each movie or episode is downloaded and attached automatically. Verified ID and file-hash matches rank ahead of title-only matches. Downloads are cached locally, so replaying a title does not spend another from your daily allowance.")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(state.subtitlePreferences.autoFetch
                     ? "Auto-load is on — the top match is applied when a stream starts."
                     : "Auto-load is off — starting a stream leaves the choice to you.")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(state.subtitlePreferences.autoFetch ? Theme.success : Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                if let osStatus {
                    Text(osStatus)
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(osStatusIsError ? Theme.danger : Theme.success)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.Space.xxl)
            // Preferences take effect as soon as they change; only the API key
            // needs the Save button, which validates it against the service.
            .onChange(of: osLanguagesDraft) { _, _ in persistSubtitleDrafts() }
            .onChange(of: osIncludeHI) { _, _ in persistSubtitleDrafts() }
            .onChange(of: osIncludeAI) { _, _ in persistSubtitleDrafts() }
            .onChange(of: osTrustedOnly) { _, _ in persistSubtitleDrafts() }
            .onChange(of: osAutoFetch) { _, _ in persistSubtitleDrafts() }
        }
    }

    private var subtitlesFooter: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text(state.hasOpenSubtitlesKey ? "Subtitles enabled" : "Subtitles disabled")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(state.hasOpenSubtitlesKey ? Theme.success : Theme.textTertiary)
                Text(state.hasOpenSubtitlesKey
                     ? "Stored in Keychain · not shown here"
                     : "Add a key to search OpenSubtitles in the player")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer()
            if state.hasOpenSubtitlesKey {
                Button("Remove") { removeSubtitles() }
                    .buttonStyle(.plain)
                    .font(.system(size: Theme.TextSize.row, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.trailing, Theme.Space.md)
                    .disabled(osBusy)
                    .opacity(osBusy ? 0.45 : 1)
            }
            Button { saveSubtitles() } label: {
                HStack(spacing: Theme.Space.xsPlus) {
                    if osBusy { ProgressView().controlSize(.small) }
                    Text(osBusy ? "Checking…" : "Save")
                        .font(.system(size: Theme.TextSize.row, weight: .semibold))
                }
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, Theme.Space.lgPlus)
                .padding(.vertical, Theme.Space.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                        .fill(Theme.accentGradient)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(osBusy || osKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(osBusy || osKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, Theme.Space.xxxl)
        .padding(.vertical, Theme.Space.xl)
    }

    private func loadSubtitleDrafts() {
        osKeyDraft = state.openSubtitlesCredential?.apiKey ?? ""
        osUsernameDraft = state.openSubtitlesCredential?.username ?? ""
        osPasswordDraft = state.openSubtitlesCredential?.password ?? ""
        let preferences = state.subtitlePreferences
        osLanguagesDraft = preferences.languages.joined(separator: ",")
        osIncludeHI = preferences.includeHearingImpaired
        osIncludeAI = preferences.includeAI
        osTrustedOnly = preferences.trustedOnly
        osAutoFetch = preferences.autoFetch
    }

    /// Non-secret subtitle settings are saved the moment they change. The
    /// player reads them when a stream starts, so no Save step is needed here.
    private func persistSubtitleDrafts() {
        var preferences = state.subtitlePreferences
        preferences.languages = osLanguagesDraft.split(separator: ",").map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }.filter { !$0.isEmpty }
        if preferences.languages.isEmpty { preferences.languages = ["en"] }
        preferences.includeHearingImpaired = osIncludeHI
        preferences.includeAI = osIncludeAI
        preferences.trustedOnly = osTrustedOnly
        preferences.autoFetch = osAutoFetch
        state.updateSubtitlePreferences(preferences)
    }

    private func saveSubtitles() {
        let key = osKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !osBusy else { return }
        let name = osUsernameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = osPasswordDraft
        let hasName = !name.isEmpty
        let hasPassword = !password.isEmpty
        guard hasName == hasPassword else {
            osStatus = "Enter both an OpenSubtitles username and password, or leave both empty."
            osStatusIsError = true
            return
        }
        persistSubtitleDrafts()

        osBusy = true
        osStatus = nil
        Task {
            do {
                try await state.saveOpenSubtitlesCredential(
                    apiKey: key,
                    username: hasName ? name : nil,
                    password: hasPassword ? password : nil
                )
                await MainActor.run {
                    osStatus = hasName
                        ? "API key saved and signed in. Online subtitles are available in the player."
                        : "API key saved. Online subtitles are available in the player."
                    osStatusIsError = false
                    osBusy = false
                }
            } catch {
                await MainActor.run {
                    osStatus = error.localizedDescription
                    osStatusIsError = true
                    osBusy = false
                }
            }
        }
    }

    private func removeSubtitles() {
        guard state.removeOpenSubtitlesCredential() else {
            osStatus = "The credential could not be removed from the Keychain. Try again."
            osStatusIsError = true
            return
        }
        osKeyDraft = ""
        osUsernameDraft = ""
        osPasswordDraft = ""
        osStatus = "Credential removed from the Keychain."
        osStatusIsError = false
    }

    private func epgFeedRow(index: Int, url: String) -> some View {
        let primary = index == 0
        let host = URL(string: url)?.host ?? url
        return VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.lg) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    .foregroundStyle(primary ? Theme.accentSoft : Theme.textSecondary)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    HStack(spacing: Theme.Space.xsPlus) {
                        Text(host)
                            .font(.system(size: Theme.TextSize.control, weight: primary ? .semibold : .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if primary {
                            Text("PRIMARY")
                                .font(.system(size: Theme.TextSize.micro, weight: .bold))
                                .foregroundStyle(Theme.accentSoft)
                        }
                    }
                    Text(url)
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                if !primary {
                    Button {
                        state.makeEPGSourcePrimary(url)
                        Task { await state.loadEPGIfNeeded() }
                    } label: {
                        Text("Primary")
                            .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Check this feed first")
                }

                Button {
                    Task { await state.reloadEPG() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: Theme.TextSize.metaPlus))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Refresh \(host)")
                .accessibilityLabel("Refresh \(host)")

                Button {
                    state.removeEPGSource(url)
                    Task { await state.reloadEPG() }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: Theme.TextSize.metaPlus))
                        .foregroundStyle(Theme.accent.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help("Remove \(host)")
                .accessibilityLabel("Remove \(host)")
            }

            epgTimeRow(url: url)

            if let hint = epgOffsetHint(url: url) {
                Text(hint)
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20 + Theme.Space.lg)
            }
        }
        .padding(.horizontal, Theme.Space.lgPlus)
        .padding(.vertical, Theme.Space.mdPlus)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                .fill(primary ? Theme.fillHoverQuiet : Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                .stroke(primary ? Theme.accent.opacity(0.45) : Theme.stroke)
        )
        .contentShape(Rectangle())
    }

    /// Time anchor for one feed. Ripper feeds frequently stamp a single offset
    /// for every channel, which puts the guide hours away from the real
    /// schedule; this lets the printed clock be read in another zone. Controls
    /// are inline rather than a popup so they cannot open off the sheet.
    private func epgTimeRow(url: String) -> some View {
        let mode = state.epgTimeMode(for: url)
        let shift = state.epgShiftMinutes(for: url)
        return HStack(spacing: Theme.Space.xs) {
            timeChip(EPGTimeMode.feed.title, selected: mode == .feed, help: EPGTimeMode.feed.help) {
                state.setEPGTimeMode(.feed, for: url)
            }
            timeChip("\(EPGTimeMode.local.title) · \(localZoneLabel)",
                     selected: mode == .local,
                     help: EPGTimeMode.local.help) {
                state.setEPGTimeMode(.local, for: url)
            }

            Spacer(minLength: Theme.Space.sm)

            shiftButton("minus", help: "Show the schedule 30 minutes earlier") {
                state.adjustEPGShift(by: -30, for: url)
            }
            Text(shift == 0 ? "No shift" : shiftLabel(shift))
                .font(.system(size: Theme.TextSize.caption, weight: shift == 0 ? .regular : .semibold))
                .foregroundStyle(shift == 0 ? Theme.textTertiary : Theme.accentSoft)
                .monospacedDigit()
                .frame(minWidth: 54)
            shiftButton("plus", help: "Show the schedule 30 minutes later") {
                state.adjustEPGShift(by: 30, for: url)
            }
        }
        .padding(.leading, 20 + Theme.Space.lg)
    }

    private func timeChip(_ title: String,
                          selected: Bool,
                          help: String,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: Theme.TextSize.meta, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.accentSoft : Theme.textSecondary)
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, Theme.Space.tiny)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .fill(selected ? Theme.fillHoverQuiet : Theme.fillControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .stroke(selected ? Theme.accent.opacity(0.45) : .clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func shiftButton(_ icon: String,
                             help: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: Theme.TextSize.micro, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 20, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Theme.fillControl)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func shiftLabel(_ minutes: Int) -> String {
        let magnitude = abs(minutes)
        let hours = magnitude / 60
        let remainder = magnitude % 60
        let value = hours == 0
            ? "\(remainder) min"
            : (remainder == 0 ? "\(hours) h" : "\(hours) h \(remainder) m")
        return minutes > 0 ? "+ \(value)" : "− \(value)"
    }

    /// Explains a suspected offset before the user has to work it out: a feed
    /// that stamps one zone while the Mac sits in another is the usual reason a
    /// guide reads hours late. Hidden once the feed is re-anchored.
    private func epgOffsetHint(url: String) -> String? {
        guard state.epgTimeMode(for: url) == .feed,
              let declared = state.epgDeclaredOffset(for: url) else { return nil }
        let local = TimeZone.current.secondsFromGMT()
        guard declared != local else { return nil }
        return "Feed times are stamped \(gmtLabel(declared)); this Mac is \(gmtLabel(local)). Switch to My time if the guide is hours off."
    }

    private func gmtLabel(_ seconds: Int) -> String {
        let sign = seconds < 0 ? "−" : "+"
        let magnitude = abs(seconds)
        let hours = magnitude / 3600
        let minutes = (magnitude % 3600) / 60
        return minutes == 0
            ? "GMT\(sign)\(hours)"
            : "GMT\(sign)\(hours):\(String(format: "%02d", minutes))"
    }

    /// Short GMT label for the current zone, used in the picker and the chip.
    private var localZoneLabel: String {
        gmtLabel(TimeZone.current.secondsFromGMT())
    }

    private var epgStatusText: String {
        if state.epgLoading { return "Loading guide…" }
        if let error = state.epgError { return error }
        if let warning = state.epgWarning { return warning }
        guard let guide = state.epgGuide else { return "No guide loaded" }
        return "\(guide.channels.count) channels · \(guide.programs.count) programmes · \(epgAgeText(guide.fetchedAt))"
    }

    private var epgStatusColor: Color {
        if state.epgError != nil { return Theme.danger }
        if state.epgWarning != nil { return Theme.warning }
        return Theme.textTertiary
    }

    private func epgAgeText(_ fetched: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(fetched) / 60))
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        return "\(minutes / 60) h ago"
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Space.tinyPlus) {
                Text("Sources")
                    .font(.system(size: Theme.TextSize.title, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(tab == .sources
                     ? "Click a name to switch without signing out"
                     : tab == .epg
                        ? "Configure XMLTV guide feeds"
                        : "Optional movie collections, powered by TMDb")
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
                .foregroundStyle(Theme.onAccent)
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
