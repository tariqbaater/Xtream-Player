import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension PlayerView {
    // MARK: Subtitles

    var subtitleContentTypes: [UTType] {
        ["srt", "vtt", "ass", "ssa", "sub"].compactMap { UTType(filenameExtension: $0) }
    }

    var subtitleDelayLabel: String {
        let value = model.subtitleDelay
        return String(format: "%@%.2fs", value >= 0 ? "+" : "-", abs(value))
    }

    @ViewBuilder
    var subtitlePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text("Subtitles")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(model.externalSubtitleName ?? item.title)
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer()
                Button { showSubtitles = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 22, height: 22)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled(true)
            }
            .padding(Theme.Space.xxl)

            Divider().overlay(.white.opacity(0.1))

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    subtitleSectionLabel("Tracks")

                    if model.subtitleTracks.isEmpty {
                        Text("No subtitle tracks found in this stream.")
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(.white.opacity(0.5))
                    } else {
                        ForEach(model.subtitleTracks) { track in
                            subtitleTrackRow(track)
                        }
                    }
                    subtitleOffRow

                    Divider().overlay(.white.opacity(0.1))

                    subtitleSectionLabel("Timing")
                    HStack(spacing: Theme.Space.sm) {
                        subtitleStepButton("minus", help: "Show captions earlier") {
                            model.adjustSubtitleDelay(by: -0.25)
                        }
                        Text(subtitleDelayLabel)
                            .font(.system(size: Theme.TextSize.body, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .frame(minWidth: 68)
                        subtitleStepButton("plus", help: "Show captions later") {
                            model.adjustSubtitleDelay(by: 0.25)
                        }
                        Spacer()
                        Button("Reset") { model.resetSubtitleDelay() }
                            .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                            .foregroundStyle(Theme.accentSoft)
                            .buttonStyle(.plain)
                    }
                    Text("Positive delay holds captions longer. Shortcuts: C toggles captions, [ and ] shift timing.")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.4))

                    Divider().overlay(.white.opacity(0.1))

                    subtitleSectionLabel("Appearance")
                    HStack {
                        Text("Font size")
                            .font(.system(size: Theme.TextSize.row, weight: .medium))
                            .foregroundStyle(Theme.textHover)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { model.subtitleStyle.fontSize },
                            set: { size in
                                let style = SubtitleStyle(
                                    fontSize: size,
                                    colorHex: model.subtitleStyle.colorHex
                                )
                                model.applySubtitleStyle(style)
                                flashSubtitleToast("Size: \(style.sizeLabel)")
                            }
                        )) {
                            ForEach(Array(SubtitleStyle.sizes.enumerated()), id: \.offset) { index, size in
                                Text(SubtitleStyle.sizeLabels[index]).tag(size)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 112)
                    }
                    HStack(spacing: Theme.Space.sm) {
                        Text("Text color")
                            .font(.system(size: Theme.TextSize.row, weight: .medium))
                            .foregroundStyle(Theme.textHover)
                        Spacer()
                        ForEach(SubtitleStyle.palette.indices, id: \.self) { index in
                            let option = SubtitleStyle.palette[index]
                            let selected = model.subtitleStyle.colorHex == option.hex
                            Button {
                                let style = SubtitleStyle(
                                    fontSize: model.subtitleStyle.fontSize,
                                    colorHex: option.hex
                                )
                                model.applySubtitleStyle(style)
                                flashSubtitleToast("Color: \(option.name)")
                            } label: {
                                Circle()
                                    .fill(subtitleColor(option.hex))
                                    .frame(width: 18, height: 18)
                                    .overlay(
                                        Circle().stroke(
                                            .white.opacity(selected ? 1 : 0.25),
                                            lineWidth: selected ? 2 : 1
                                        )
                                    )
                                    .padding(2)
                                    .background(selected ? Theme.overlayStrong : .clear, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help(option.name)
                            .accessibilityLabel(option.name)
                        }
                    }
                    Text("Size and color apply immediately; the next stream uses them too.")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.4))

                    Divider().overlay(.white.opacity(0.1))

                    subtitleSectionLabel("External subtitles")
                    Button {
                        showSubtitleImporter = true
                    } label: {
                        HStack(spacing: Theme.Space.sm) {
                            Image(systemName: "folder")
                                .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                            Text("Choose .srt or .vtt file…")
                                .font(.system(size: Theme.TextSize.row, weight: .medium))
                        }
                        .foregroundStyle(Theme.textHover)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text("Or drop a subtitle file onto the player. Imported captions apply to this stream only.")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.4))

                    Divider().overlay(.white.opacity(0.1))

                    subtitleSectionLabel("Online subtitles")
                    onlineSubtitleSection

                    if let message = model.subtitleError {
                        Text(message)
                            .font(.system(size: Theme.TextSize.caption))
                            .foregroundStyle(Theme.warning)
                    }
                }
                .padding(.horizontal, Theme.Space.xxl)
                .padding(.vertical, Theme.Space.md)
            }
            .frame(maxHeight: 420)
        }
        .themeGlass(.panel, shape: Rectangle())
    }

    @ViewBuilder
    var onlineSubtitleSection: some View {
        if !state.hasOpenSubtitlesKey {
            Text("Add an OpenSubtitles API key in Settings → Sources → Subtitles to search online.")
                .font(.system(size: Theme.TextSize.meta))
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: Theme.Space.sm) {
                TextField("Language", text: $onlineLanguage)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: Theme.TextSize.control, design: .monospaced))
                    .frame(width: 96)
                    .accessibilityLabel("Subtitle language code")
                    .onSubmit { refreshOnlineSubtitles(languageOverride: onlineLanguage, autoAttach: false) }
                Button {
                    refreshOnlineSubtitles(languageOverride: onlineLanguage, autoAttach: false)
                } label: {
                    HStack(spacing: Theme.Space.xsPlus) {
                        if onlineSearching { ProgressView().controlSize(.small) }
                        Text(onlineSearching ? "Searching…" : "Search")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: Theme.TextSize.row, weight: .semibold))
                .foregroundStyle(Theme.accentSoft)
                .disabled(onlineSearching)
                .opacity(onlineSearching ? 0.6 : 1)
                Spacer()
            }

            if let onlineStatus {
                Text(onlineStatus)
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(onlineStatusIsError ? Theme.warning : Theme.success)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if onlineSearching {
                HStack(spacing: Theme.Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Finding the best matches…")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.5))
                }
            } else if onlineResults.isEmpty {
                Text("No subtitles found for this \(item.kind == .series ? "episode" : "movie") and language.")
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(.white.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: Theme.Space.sm) {
                    subtitleSectionLabel("Top matches")
                    Spacer()
                    Text(activeSubtitleID == nil ? "Tap Use to switch" : "✓ = in use")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.35))
                }

                ForEach(Array(onlineResults.enumerated()), id: \.element.id) { index, result in
                    onlineSubtitleRow(result, rank: index + 1)
                }

                Text("With auto-load on, the first match is downloaded and attached automatically. The rest are listed from search metadata and only download when you choose one.")
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(.white.opacity(0.35))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func onlineSubtitleRow(_ result: OSSubtitleResult, rank: Int) -> some View {
        let busy = downloadingSubtitleID == result.id
        let isActive = activeSubtitleID == result.id
        return VStack(alignment: .leading, spacing: Theme.Space.tiny) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.sm) {
                Text("\(rank).")
                    .font(.system(size: Theme.TextSize.caption, weight: .bold, design: .monospaced))
                    .foregroundStyle(isActive ? Theme.success : .white.opacity(0.35))
                    .frame(width: 18, alignment: .leading)
                Text(result.release)
                    .font(.system(size: Theme.TextSize.row, weight: .medium))
                    .foregroundStyle(Theme.textHover)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if isActive {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                        .foregroundStyle(Theme.success)
                } else {
                    Button {
                        Task { await useOnlineSubtitle(result) }
                    } label: {
                        if busy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Use")
                                .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                                .foregroundStyle(Theme.accentSoft)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityLabel("Use subtitle \(result.release)")
                }
            }

            HStack(spacing: Theme.Space.sm) {
                Text(result.language.uppercased())
                    .font(.system(size: Theme.TextSize.caption, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                Text("\(result.downloadCount.formatted()) downloads")
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(.white.opacity(0.45))
                if let rating = result.rating, rating > 0 {
                    Text(String(format: "%.1f", rating))
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }

            if !result.badgeText.isEmpty {
                Text(result.badgeText)
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(Theme.accentSoft.opacity(0.85))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Theme.Space.smPlus)
        .padding(.vertical, Theme.Space.sm)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(isActive ? Theme.success.opacity(0.12) : Theme.fillHover.opacity(0.55))
        )
        .contentShape(Rectangle())
    }

    /// Loads the compact, ranked "Top matches" list. Search is cheap; only a
    /// chosen or auto-picked subtitle is downloaded, so listing options never
    /// spends the user's daily allowance.
    func refreshOnlineSubtitles(languageOverride: String? = nil, autoAttach: Bool) {
        guard !isLiveItem else {
            onlineStatus = "Live channels don't use online subtitles."
            onlineStatusIsError = false
            return
        }
        guard let credential = state.openSubtitlesCredential else {
            onlineStatus = "Add an OpenSubtitles API key in Settings first."
            onlineStatusIsError = true
            return
        }
        let override = languageOverride?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let override, override.isEmpty {
            onlineStatus = "Enter a language code such as en or pt-BR."
            onlineStatusIsError = true
            return
        }

        var query = item.subtitleSearchQuery
        query.apply(state.subtitlePreferences)
        if let override { query.languages = [override] }

        onlineSearchTask?.cancel()
        onlineSearchTask = Task {
            await MainActor.run {
                onlineSearching = true
                onlineStatus = autoAttach ? "Auto-load: finding the best match…" : nil
                onlineStatusIsError = false
                onlineResults = []
            }
            do {
                let results = try await OpenSubtitlesService.search(query: query, credential: credential)
                try Task.checkCancellation()
                let ranked = results.sorted { $0.rankScore(for: query) > $1.rankScore(for: query) }
                // A result that names a different movie, year or episode must
                // never auto-attach, however popular it is on OpenSubtitles.
                let matching = ranked.filter { $0.matchVerdict(for: query) != .conflict }
                await MainActor.run {
                    onlineResults = Array(matching.prefix(5))
                    onlineSearching = false
                    if autoAttach, matching.isEmpty {
                        onlineStatus = results.isEmpty
                            ? "Auto-load: no matches found for this title."
                            : "Auto-load: no result matched this title closely enough."
                    }
                }
                guard autoAttach, let best = matching.first else { return }
                await MainActor.run {
                    downloadingSubtitleID = best.id
                    onlineStatus = "Auto-load: downloading \(best.language.uppercased()) subtitles…"
                }
                try await attachOnlineSubtitle(best, credential: credential, isAuto: true)
            } catch is CancellationError {
                // A newer search or a stream switch owns the panel now.
                await MainActor.run { downloadingSubtitleID = nil }
            } catch {
                await MainActor.run {
                    downloadingSubtitleID = nil
                    onlineSearching = false
                    onlineStatus = "Auto-load failed: \(error.localizedDescription)"
                    onlineStatusIsError = true
                    flashSubtitleToast("Auto-load failed — see Subtitles panel")
                }
            }
        }
    }

    /// Downloads (or reads from cache) one result and attaches it. VLC enforces
    /// the newly added slave, so switching is just adding the chosen subtitle.
    func attachOnlineSubtitle(
        _ result: OSSubtitleResult,
        credential: OpenSubtitlesCredential,
        isAuto: Bool
    ) async throws {
        let data: Data
        let fromCache: Bool
        if let cached = SubtitleCache.data(for: result, fingerprint: credential.fingerprint) {
            data = cached
            fromCache = true
        } else {
            let downloaded = try await OpenSubtitlesService.download(result, credential: credential)
            SubtitleCache.store(downloaded.data, for: result, fingerprint: credential.fingerprint)
            data = downloaded.data
            fromCache = false
        }
        try Task.checkCancellation()
        await MainActor.run {
            downloadingSubtitleID = nil
            guard model.importSubtitle(data: data, fileName: result.srtFileName) else {
                let message = model.subtitleError ?? "VLC couldn't load that subtitle."
                onlineStatus = isAuto ? "Auto-load failed: \(message)" : message
                onlineStatusIsError = true
                if isAuto { flashSubtitleToast("Auto-load failed — see Subtitles panel") }
                return
            }
            activeSubtitleID = result.id
            let code = result.language.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            flashSubtitleToast("\(code.isEmpty ? "ONLINE" : code) Subtitles Loaded")
            let source = fromCache ? "from cache" : "downloaded"
            let prefix = isAuto ? "Auto-loaded" : "Loaded"
            onlineStatus = "\(prefix) \(result.fileName) (\(source)). Use Timing to adjust if needed."
            onlineStatusIsError = false
        }
    }

    func useOnlineSubtitle(_ result: OSSubtitleResult) async {
        guard let credential = state.openSubtitlesCredential else { return }
        // A manual pick supersedes an in-flight auto-load.
        onlineSearchTask?.cancel()
        await MainActor.run {
            downloadingSubtitleID = result.id
            onlineStatus = nil
            onlineStatusIsError = false
        }
        do {
            try await attachOnlineSubtitle(result, credential: credential, isAuto: false)
        } catch is CancellationError {
            await MainActor.run { downloadingSubtitleID = nil }
        } catch {
            await MainActor.run {
                downloadingSubtitleID = nil
                onlineStatus = error.localizedDescription
                onlineStatusIsError = true
            }
        }
    }

    func subtitleColor(_ hex: Int) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    func subtitleSectionLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: Theme.TextSize.captionPlus, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.45))
    }

    func subtitleStepButton(
        _ symbol: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Theme.TextSize.meta, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 26, height: 26)
                .background(Theme.overlayStrong, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    func subtitleTrackRow(_ track: SubtitleTrack) -> some View {
        let selected = model.selectedSubtitleTrackID == track.id
        return Button { model.selectSubtitleTrack(track.id) } label: {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(selected ? Theme.accent : .white.opacity(0.35))
                Text(track.name)
                    .font(.system(size: Theme.TextSize.row, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .white : Theme.textHover)
                    .lineLimit(1)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var subtitleOffRow: some View {
        let selected = model.selectedSubtitleTrackID == nil
        return Button { model.selectSubtitleTrack(nil) } label: {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(selected ? Theme.accent : .white.opacity(0.35))
                Text("Off")
                    .font(.system(size: Theme.TextSize.row, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .white : Theme.textHover)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
