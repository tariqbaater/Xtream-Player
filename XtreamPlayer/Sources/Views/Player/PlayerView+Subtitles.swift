import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Subtitles

    var subtitleDelayLabel: String {
        let value = model.subtitleDelay
        return String(format: "%@%.2fs", value >= 0 ? "+" : "-", abs(value))
    }

    @ViewBuilder
    var subtitlePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.md) {
                VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                    Text("Subtitles")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(.white)
                    if let name = model.externalSubtitleName ?? activeTrackName {
                        Text(name)
                            .font(.system(size: Theme.TextSize.caption))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                Button { showSubtitles = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: Theme.TextSize.caption, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 22, height: 22)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled(true)
                .help("Close")
                .accessibilityLabel("Close subtitles")
            }
            .padding(.horizontal, Theme.Space.xxlPlus)
            .padding(.vertical, Theme.Space.mdPlus)

            Divider().overlay(.white.opacity(0.1))

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.mdPlus) {
                    trackBlock
                    Divider().overlay(.white.opacity(0.08))
                    delayRow
                    Divider().overlay(.white.opacity(0.08))
                    appearanceBlock
                    Divider().overlay(.white.opacity(0.08))
                    onlineSubtitleSection

                    if let message = model.subtitleError {
                        Text(message)
                            .font(.system(size: Theme.TextSize.caption))
                            .foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, Theme.Space.xxlPlus)
                .padding(.vertical, Theme.Space.md)
            }
            .frame(maxHeight: 340)
        }
        .themeGlass(.panel, shape: Rectangle())
    }

    private var activeTrackName: String? {
        guard let id = model.selectedSubtitleTrackID else { return nil }
        return model.subtitleTracks.first { $0.id == id }?.name
    }

    /// Tracks collapse to a single row when a stream carries one subtitle.
    @ViewBuilder
    private var trackBlock: some View {
        if model.subtitleTracks.isEmpty {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "captions.bubble")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.35))
                Text("No subtitle tracks in this stream")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.45))
            }
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                ForEach(model.subtitleTracks) { track in
                    subtitleTrackRow(track)
                }
                subtitleOffRow
            }
        }
    }

    private var delayRow: some View {
        VStack(spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                Text("Delay")
                    .font(.system(size: Theme.TextSize.meta, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))

                Spacer()

                Text(subtitleDelayLabel)
                    .font(.system(size: Theme.TextSize.body, weight: .semibold, design: .monospaced))
                    .foregroundStyle(model.subtitleDelay == 0 ? .white.opacity(0.6) : Theme.accentSoft)
                    .frame(minWidth: 62, alignment: .trailing)
                    .help(delayReadback)

                Button("Reset") { model.resetSubtitleDelay() }
                    .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                    .foregroundStyle(Theme.accentSoft)
                    .buttonStyle(.plain)
                    .disabled(model.subtitleDelay == 0)
                    .opacity(model.subtitleDelay == 0 ? 0.35 : 1)
            }

            HStack(spacing: Theme.Space.sm) {
                delayChip("-1 s", help: "Captions 1 second earlier") {
                    model.setSubtitleDelay(model.subtitleDelay - 1)
                }
                delayChip("-0.1", help: "Captions 0.1 second earlier") {
                    model.setSubtitleDelay(model.subtitleDelay - 0.1)
                }
                delayChip("+0.1", help: "Captions 0.1 second later") {
                    model.setSubtitleDelay(model.subtitleDelay + 0.1)
                }
                delayChip("+1 s", help: "Captions 1 second later") {
                    model.setSubtitleDelay(model.subtitleDelay + 1)
                }
            }

            if delayDrifted {
                Text("The engine applied \(appliedDelayLabel) instead — this stream may not accept a subtitle offset.")
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var appliedDelayLabel: String {
        String(format: "%+.2fs", model.appliedSubtitleDelay)
    }

    /// True when libVLC did not keep the requested offset.
    private var delayDrifted: Bool {
        abs(model.appliedSubtitleDelay - model.subtitleDelay) > 0.02
    }

    private var delayReadback: String {
        delayDrifted
            ? "The player reports \(appliedDelayLabel)"
            : "Negative values show captions earlier"
    }

    /// One-tap offsets. A whole second is what people reach for when captions
    /// run a beat ahead; the 0.1 chips trim the rest.
    private func delayChip(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .fill(Theme.fillControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .stroke(Theme.stroke, lineWidth: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private var appearanceBlock: some View {
        VStack(spacing: Theme.Space.sm) {
            HStack {
                Text("Size")
                    .font(.system(size: Theme.TextSize.meta, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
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
                .frame(width: 104)
            }

            HStack(spacing: Theme.Space.sm) {
                Text("Color")
                    .font(.system(size: Theme.TextSize.meta, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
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
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle().stroke(
                                    .white.opacity(selected ? 1 : 0.22),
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
        }
    }

    @ViewBuilder
    var onlineSubtitleSection: some View {
        if !state.hasOpenSubtitlesKey {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "globe")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.35))
                Text("Add an OpenSubtitles key in Settings to search online.")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: Theme.Space.sm) {
                TextField("en", text: $onlineLanguage)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: Theme.TextSize.control, design: .monospaced))
                    .frame(width: 64)
                    .accessibilityLabel("Subtitle language code")
                    .onSubmit { refreshOnlineSubtitles(languageOverride: onlineLanguage, autoAttach: false) }

                Button {
                    refreshOnlineSubtitles(languageOverride: onlineLanguage, autoAttach: false)
                } label: {
                    HStack(spacing: Theme.Space.xsPlus) {
                        if onlineSearching { ProgressView().controlSize(.mini) }
                        Text(onlineSearching ? "Searching…" : "Search online")
                    }
                    .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                    .foregroundStyle(Theme.accentSoft)
                }
                .buttonStyle(.plain)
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
                    ProgressView().controlSize(.mini)
                    Text("Searching…")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.45))
                }
            } else if !onlineResults.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    ForEach(Array(onlineResults.enumerated()), id: \.element.id) { index, result in
                        onlineSubtitleRow(result, rank: index + 1)
                    }
                }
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
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, Theme.Space.xsPlus)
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
