import SwiftUI
import AVKit
import Combine
import UniformTypeIdentifiers

struct PlayerView: View {
    let item: PlayerItem
    var onClose: () -> Void

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    @StateObject private var model: PlayerModel
    @State private var showInfo = false
    @State private var showEpisodes = false
    @State private var showCollection = false
    @State private var showSubtitles = false
    @State private var showSubtitleImporter = false
    /// Online subtitle search is scoped to this player item; the panel's text
    /// field overrides the first preferred language for a single search.
    @State private var onlineLanguage = "en"
    @State private var onlineResults: [OSSubtitleResult] = []
    @State private var onlineSearching = false
    @State private var onlineStatus: String?
    @State private var onlineStatusIsError = false
    @State private var downloadingSubtitleID: String?
    /// The result currently attached to VLC, so the top-matches list can show
    /// which one is active and offer the rest as one-tap alternatives.
    @State private var activeSubtitleID: String?
    @State private var onlineSearchTask: Task<Void, Never>?
    @State private var series: SeriesDetail?
    /// Flattened once when the detail response arrives. The player body is
    /// re-evaluated at the engine's tick rate, so re-sorting every season there
    /// would build hundreds of episode arrays per second.
    @State private var orderedEpisodes: [Episode] = []
    @State private var currentEpisodeIndex: Int?
    /// Snapshot of the TMDb collection queue. The player body re-evaluates at
    /// the engine's tick rate, so the list is read once instead of per frame.
    @State private var collectionItems: [CatalogItem] = []
    @State private var seriesError: String?
    @State private var seriesLoading = false
    @State private var season: Int?
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    /// Set when the viewer cancels the "Up Next" offer for this episode.
    @State private var upNextDismissed = false
    /// Guards against starting the same next episode twice (clicking Play Now
    /// just as the stream ends).
    @State private var advancedToNext = false
    @State private var meta: MediaInfo?
    @State private var metaLoading = false

    /// Channels stay browsable during playback, so the panel outlives channel
    /// switches (which rebuild this view) in AppStorage.
    @AppStorage("playerChannelsOpen") private var showChannels = false
    /// The panel's own query, separate from the browser's `state.searchText` so
    /// searching while playing does not filter the preview behind the player.
    @AppStorage("playerChannelSearch") private var channelSearch = ""
    /// Volume survives closing the player and relaunching the app.
    @AppStorage("playerVolume") private var savedVolume = 1.0
    /// Top bar and transport hide themselves while a stream plays untouched.
    @State private var chromeVisible = true
    @State private var lastActivity = Date()
    @State private var pointerInChrome = false
    @State private var chromeTask: Task<Void, Never>?
    @State private var mouseMonitor: Any?
    @State private var volumeHUDVisible = false
    @State private var volumeHUDTask: Task<Void, Never>?
    /// Sync and style changes need visible feedback when the menu is closed.
    @State private var subtitleToastVisible = false
    @State private var subtitleToastMessage = ""
    @State private var subtitleToastTask: Task<Void, Never>?
    /// AirPlay runs in a separate AVFoundation session so this player can stay
    /// on VLCKit — required for the 4K HEVC live tier.
    @State private var showAirPlay = false
    @State private var resumeAfterCast = false
    /// Drives the programme strip above the transport bar for live channels.
    @State private var epgNow = Date()
    @State private var epgClock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    init(item: PlayerItem, onClose: @escaping () -> Void) {
        self.item = item
        self.onClose = onClose
        // libVLC decodes every container and codec the panels serve, including
        // the HEVC-in-TS 4K live tier that AVFoundation renders as audio only.
        // AirPlay is handled by a separate opt-in session (AirPlayCastView).
        _model = StateObject(wrappedValue: PlayerModel(
            url: item.url,
            startAt: item.startAt,
            preferredEngine: PlayerEnginePicker.mainPlayerEngine(for: item.url)
        ))
    }

    private var isSeriesEpisode: Bool { item.seriesID != nil }
    private var isCollectionMovie: Bool { item.collectionID != nil }

    var body: some View {
        ZStack {
            Color.black

            switch model.engine {
            case .av:
                if let player = model.avPlayer {
                    // Keep AVKit's QuickTime-style bar out of the player even if
                    // this engine is ever selected again; the app's transport
                    // below is the single source of controls.
                    AVPlayerSurface(player: player, showsControls: false)
                }
            case .vlc:
                if let player = model.vlcPlayer {
                    VLCVideoSurface(player: player)
                }
            }

            chrome
                .opacity(chromeVisible ? 1 : 0)
                .allowsHitTesting(chromeVisible)
                // Opacity zero is still in the accessibility tree unless hidden.
                .accessibilityHidden(!chromeVisible)
                .animation(.easeInOut(duration: 0.22), value: chromeVisible)

            if isLiveItem, showChannels {
                liveChannelPanel
            }

            if shouldOfferUpNext {
                if isCollectionMovie, let next = nextCollectionItem {
                    upNextOverlay(next)
                } else if let next = nextEpisode {
                    upNextOverlay(next)
                }
            }

            if volumeHUDVisible {
                volumeHUD
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            if subtitleToastVisible {
                subtitleToast
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            if showInfo {
                infoOverlay
            }
        }
        .onAppear {
            model.onProgress = recordProgress
            model.setVolume(savedVolume)
            onlineLanguage = state.subtitlePreferences.languages.first ?? "en"
            model.start()
            // Live channels have no fixed media identity or meaningful timing,
            // so online subtitles are never searched or attached for them.
            if !isLiveItem, state.hasOpenSubtitlesKey {
                refreshOnlineSubtitles(autoAttach: state.subtitlePreferences.autoFetch)
            }
            if isSeriesEpisode { Task { await loadSeries() } }
            if let collectionID = item.collectionID {
                collectionItems = state.collectionQueue(for: collectionID)
            }
            if item.kind == .movie { Task { await loadMovieInfo() } }
            if isLiveItem { Task { await state.loadEPGIfNeeded() } }
            startChromeTracking()
        }
        .onDisappear {
            savedVolume = model.volume
            model.stop()
            stopChromeTracking()
            volumeHUDTask?.cancel()
            subtitleToastTask?.cancel()
            onlineSearchTask?.cancel()
        }
        .onChange(of: model.didFinish) { _, finished in
            guard finished, !upNextDismissed else { return }
            if isCollectionMovie, let next = nextCollectionItem {
                playNext(next)
            } else if let next = nextEpisode {
                playNext(next)
            }
        }
        .onChange(of: model.position) { _, _ in
            autoAdvanceUpNextIfNeeded()
        }
        .onChange(of: showChannels) { _, open in
            if !open { channelSearch = "" }
        }
        .onReceive(epgClock) { epgNow = $0 }
        .onExitCommand(perform: onClose)
        .sheet(isPresented: $showAirPlay, onDismiss: {
            if resumeAfterCast { model.resume() }
            resumeAfterCast = false
        }) {
            AirPlayCastView(url: item.url, title: item.title)
        }
        .fileImporter(
            isPresented: $showSubtitleImporter,
            allowedContentTypes: subtitleContentTypes,
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                activeSubtitleID = nil
                _ = model.importSubtitle(from: url)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let dropped: URL?
                if let data = item as? Data {
                    dropped = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    dropped = item as? URL
                }
                guard let dropped else { return }
                DispatchQueue.main.async {
                    activeSubtitleID = nil
                    _ = model.importSubtitle(from: dropped)
                }
            }
            return true
        }
        .animation(.easeInOut(duration: 0.2), value: showEpisodes)
        .animation(.easeInOut(duration: 0.2), value: showCollection)
        .animation(.easeInOut(duration: 0.2), value: showSubtitles)
        .animation(.easeInOut(duration: 0.2), value: showChannels)
        .animation(.easeInOut(duration: 0.16), value: showInfo)
        .animation(.easeInOut(duration: 0.22), value: shouldOfferUpNext)
    }

    /// Everything that floats over the video, grouped so it can fade as a unit.
    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
                .trackingChromePointer($pointerInChrome, lastActivity: $lastActivity)
            Spacer()
            if let error = model.error {
                errorCard(error)
            }
            Spacer()
            if model.error == nil {
                transportBar
                    .trackingChromePointer($pointerInChrome, lastActivity: $lastActivity)
            }
        }
        // Keep the bars clear of the live channel sidebar so its controls stay usable.
        .padding(.leading, sidePanelWidth)
    }

    private var sidePanelWidth: CGFloat {
        isLiveItem && showChannels ? 340 : 0
    }

    // MARK: Chrome auto-hide

    /// Hide the bars once a stream has played undisturbed for a couple of
    /// seconds: pointer movement, a click or a key brings them back. The channel
    /// panel and the details overlay keep their own chrome, so they don't pin
    /// the bars in place.
    private var shouldAutoHideChrome: Bool {
        model.error == nil
            && model.isPlaying
            && !pointerInChrome
            && !showInfo && !showEpisodes && !showCollection && !showSubtitles
    }

    private func startChromeTracking() {
        NSApp.keyWindow?.acceptsMouseMovedEvents = true
        lastActivity = Date()
        mouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        ) { event in
            noteActivity()
            return handlePlayerEvent(event) ? nil : event
        }
        chromeTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                if chromeVisible, shouldAutoHideChrome,
                   Date().timeIntervalSince(lastActivity) > 2.5 {
                    withAnimation(.easeInOut(duration: 0.25)) { chromeVisible = false }
                }
            }
        }
    }

    private func stopChromeTracking() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        chromeTask?.cancel()
        chromeTask = nil
    }

    private func noteActivity() {
        let now = Date()
        let shouldReveal = !chromeVisible
        // Mouse-move events arrive far faster than the UI needs; only publish a
        // new timestamp when revealing the bars or after a short pause.
        if shouldReveal || now.timeIntervalSince(lastActivity) > 0.4 {
            lastActivity = now
        }
        if shouldReveal {
            withAnimation(.easeInOut(duration: 0.2)) { chromeVisible = true }
        }
    }

    // MARK: Keyboard and trackpad

    /// Local event monitor body. Returning true means the player used the event
    /// and it should not reach the rest of the app.
    private func handlePlayerEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown:
            return handleKey(event)
        case .scrollWheel:
            return handleVolumeSwipe(event)
        default:
            return false
        }
    }

    /// Don't steal keys while a sheet (trailer, details) is up. The app uses a
    /// single window, so the key window is the player whenever it is visible.
    private var playerHasKeyboardFocus: Bool {
        guard let key = NSApp.keyWindow else { return false }
        return key.sheetParent == nil && key.attachedSheet == nil
    }

    /// SwiftUI's TextField is an NSTextField on macOS. While one is editing,
    /// every plain key — including Space, arrows, M, F and C — belongs to the
    /// text field, not to the player's global shortcuts.
    private var textInputHasFocus: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        return responder is NSTextField || responder is NSTextView || responder is NSSearchField
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard playerHasKeyboardFocus, !textInputHasFocus else { return false }
        // Leave menu shortcuts and other modifier chords alone.
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }

        let code = event.keyCode
        let typed = event.characters?.first?.lowercased()
        // Space, M, F and C are toggles; holding them down shouldn't flap.
        if event.isARepeat, code == 49 || code == 46 || code == 3 || typed == "c" {
            return true
        }

        // Match C by character so it works on non-US keyboard layouts.
        if typed == "c" {
            guard !isLiveItem, model.engine == .vlc else { return false }
            if let enabled = model.toggleSubtitleTrack() {
                flashSubtitleToast(enabled ? "Subtitles on" : "Subtitles off")
            } else {
                flashSubtitleToast("No subtitle tracks available")
            }
            return true
        }

        // Subtitle sync by character, so it works on non-US keyboard layouts.
        if let character = event.characters?.first, character == "[" || character == "]" {
            guard !showSubtitles else { return false }
            model.adjustSubtitleDelay(by: character == "[" ? -0.25 : 0.25)
            flashSubtitleToast("Subtitles \(subtitleDelayLabel)")
            return true
        }

        switch code {
        case 49: // Space
            model.togglePlayPause()
            return true
        case 123: // Left arrow
            guard !isLiveItem, !showInfo else { return false }
            model.skip(by: -10)
            return true
        case 124: // Right arrow
            guard !isLiveItem, !showInfo else { return false }
            model.skip(by: 10)
            return true
        case 125: // Down arrow
            guard !showInfo else { return false }
            adjustVolume(by: -0.05)
            return true
        case 126: // Up arrow
            guard !showInfo else { return false }
            adjustVolume(by: 0.05)
            return true
        case 46: // M
            model.toggleMute()
            flashVolumeHUD()
            return true
        case 3: // F
            NSApp.keyWindow?.toggleFullScreen(nil)
            return true
        default:
            return false
        }
    }

    /// A vertical two-finger trackpad swipe changes the volume. Standard mouse
    /// wheels (non-precise deltas) keep their normal behaviour.
    private func handleVolumeSwipe(_ event: NSEvent) -> Bool {
        guard playerHasKeyboardFocus, event.hasPreciseScrollingDeltas else { return false }
        // Every overlay has its own scroll view. The local monitor runs before
        // SwiftUI hit-testing, so returning true here would swallow the gesture
        // and turn a scroll in the panel into a volume change instead.
        guard !showInfo, !showEpisodes, !showCollection, !showSubtitles else { return false }
        // Live channel panel open: keep swipe-scroll on list, volume on video.
        if isLiveItem, showChannels, pointerIsOverLiveChannelPanel(event) {
            return false
        }
        // Let momentum coast to a stop instead of running the volume away.
        guard event.momentumPhase.isEmpty else { return false }

        let dx = abs(event.scrollingDeltaX)
        let dy = abs(event.scrollingDeltaY)
        guard dy > dx, dy > 0 else { return false }

        // Normalise so "fingers up" is always positive, even with natural
        // scrolling enabled.
        let physical = event.isDirectionInvertedFromDevice
            ? -event.scrollingDeltaY
            : event.scrollingDeltaY
        adjustVolume(by: Double(physical) / 300)
        return true
    }

    private func pointerIsOverLiveChannelPanel(_ event: NSEvent) -> Bool {
        guard let window = event.window ?? NSApp.keyWindow,
              let contentView = window.contentView else { return true }
        let point = contentView.convert(event.locationInWindow, from: nil)
        return point.x <= 340
    }

    private func adjustVolume(by delta: Double) {
        model.adjustVolume(by: delta)
        flashVolumeHUD()
    }

    private func flashVolumeHUD() {
        volumeHUDTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) { volumeHUDVisible = true }
        volumeHUDTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            // Persist once the gesture settles rather than on every event.
            savedVolume = model.volume
            withAnimation(.easeOut(duration: 0.2)) { volumeHUDVisible = false }
        }
    }

    private func flashSubtitleToast(_ message: String) {
        subtitleToastTask?.cancel()
        subtitleToastMessage = message
        withAnimation(.easeOut(duration: 0.12)) { subtitleToastVisible = true }
        subtitleToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { subtitleToastVisible = false }
        }
    }

    private var subtitleToast: some View {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: "captions.bubble")
                .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                .foregroundStyle(.white)
            Text(subtitleToastMessage)
                .font(.system(size: Theme.TextSize.body, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.textHover)
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.lg)
        .themeGlass(.control, shape: Capsule())
        .overlay(Capsule().stroke(Theme.overlayStrong))
        .themeShadow(.card)
    }

    private var volumeSymbol: String {
        if model.isMuted || model.volume <= 0.001 { return "speaker.slash.fill" }
        if model.volume < 0.34 { return "speaker.wave.1.fill" }
        if model.volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var volumeHUD: some View {
        HStack(spacing: Theme.Space.lg) {
            Image(systemName: volumeSymbol)
                .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(width: 120, height: 5)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(3, 120 * model.volume), height: 5)
            }

            Text(model.isMuted ? "Muted" : "\(Int((model.volume * 100).rounded()))%")
                .font(.system(size: Theme.TextSize.body, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.textHover)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, Theme.Space.xxlPlus)
        .padding(.vertical, Theme.Space.lg)
        .themeGlass(.control, shape: Capsule())
        .overlay(Capsule().stroke(Theme.overlayStrong))
        .themeShadow(.card)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: Theme.Space.lg) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: Theme.TextSize.body, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .themeGlass(.control, shape: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close player (Esc)")
            .accessibilityLabel("Close player")
            .accessibilityHint("Press Escape to close the player")

            VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                Text(item.title)
                    .font(.system(size: Theme.TextSize.displaySmall, weight: .semibold))
                    .foregroundStyle(Theme.Cinematic.textOnArtwork)
                    .lineLimit(1)
                    .accessibilityLabel(item.title)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(RatingText.whole(subtitle) ?? subtitle)
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if !isLiveItem {
                Button {
                    library.toggleFavorite(
                        CatalogItem(
                            id: item.itemID,
                            kind: item.kind,
                            title: item.title,
                            subtitle: item.subtitle,
                            image: item.artwork,
                            categoryID: state.catalogCategoryID(
                                kind: item.kind,
                                itemID: item.itemID
                            ),
                            ext: item.ext
                        )
                    )
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: Theme.TextSize.control, weight: .semibold))
                        .foregroundStyle(isFavorite ? Theme.favorite : Theme.textHover)
                        .frame(width: 26, height: 26)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "Remove from favorites" : "Add to favorites")
                .accessibilityLabel(isFavorite ? "Remove \(item.title) from favorites" : "Add \(item.title) to favorites")
            }

            if isLiveItem {
                Button {
                    showChannels.toggle()
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: Theme.TextSize.control, weight: .semibold))
                        .foregroundStyle(Theme.textHover)
                        .frame(width: 26, height: 26)
                        .themeGlass(.control, shape: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(showChannels ? "Hide channels" : "Show channels")
                .accessibilityLabel(showChannels ? "Hide channels" : "Show channels")
            }

            Button {
                showInfo.toggle()
            } label: {
                Image(systemName: showInfo ? "info.circle.fill" : "info.circle")
                    .font(.system(size: Theme.TextSize.control, weight: .semibold))
                    .foregroundStyle(Theme.textHover)
                    .frame(width: 26, height: 26)
                    .themeGlass(.control, shape: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Details")
            .accessibilityLabel(showInfo ? "Hide details" : "Show details")
        }
        .padding(.horizontal, Theme.Space.xxl)
        .padding(.top, Theme.Space.xl)
        .padding(.bottom, Theme.Space.jumboPlus)
        .background(Theme.Cinematic.Scrim.playerTop.gradient)
        .themeGlass(.subtle, shape: Rectangle())
    }

    private var isLiveItem: Bool { item.kind == .live }

    private var isFavorite: Bool {
        library.isFavorite(kind: item.kind, itemID: item.itemID)
    }

    // MARK: Live EPG

    /// Programmes for the channel in the player, in start order. `EPGGuide`
    /// already limits the window to the current programme plus the next hours.
    private var liveSchedule: [EPGProgram] {
        guard isLiveItem, let guide = state.epgGuide else { return [] }
        return guide.programs(epgID: nil, title: item.title, now: epgNow)
            .sorted { $0.start < $1.start }
    }

    private var liveNowProgram: EPGProgram? {
        liveSchedule.first { $0.isLive(at: epgNow) }
    }

    private var liveNextProgram: EPGProgram? {
        liveSchedule.first { $0.start > epgNow && $0.id != liveNowProgram?.id }
    }

    /// What is on now and what follows, drawn straight over the video just
    /// above the transport bar. No panel or card: the strip stays transparent
    /// so the channel keeps the screen.
    @ViewBuilder
    private var liveEPGStrip: some View {
        if let program = liveNowProgram {
            HStack(spacing: Theme.Space.smPlus) {
                Text("ON NOW")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                    .tracking(0.6)
                    .foregroundStyle(Theme.accentSoft)

                Text(program.title)
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)

                Text(EPGFormat.timeRange(program))
                    .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)

                ProgramProgressBar(program: program, now: epgNow)
                    .frame(width: 72)

                Text(EPGFormat.remaining(program, at: epgNow))
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)

                Spacer(minLength: Theme.Space.lg)

                if let next = liveNextProgram {
                    Text("NEXT")
                        .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(.white.opacity(0.4))

                    Text(next.title)
                        .font(.system(size: Theme.TextSize.captionPlus, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)

                    Text(EPGFormat.clock.string(from: next.start))
                        .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("On now: \(program.title), \(EPGFormat.timeRange(program))")
        }
    }

    // MARK: VLC transport

    /// libVLC has no built-in control bar, so the VLC engine gets its own.
    /// Skip, episode stepping and full screen are here because VLC provides no
    /// native equivalents when it draws into a plain NSView.
    private var transportBar: some View {
        VStack(spacing: Theme.Space.sm) {
            if isLiveItem {
                liveEPGStrip
            }

            if model.duration > 1, !isLiveItem {
                GeometryReader { geo in
                    Slider(
                        value: Binding(
                            get: { scrubbing ? scrubPosition : model.position },
                            set: { scrubPosition = $0 }
                        ),
                        in: 0...max(model.duration, 1),
                        onEditingChanged: { editing in
                            if editing { scrubPosition = model.position }
                            scrubbing = editing
                            if !editing {
                                model.seek(to: scrubPosition)
                            }
                        }
                    )
                    .tint(Theme.accent)
                    .accessibilityLabel("Playback position")
                    .accessibilityValue(timeLabel(scrubPosition))
                    // Follow the thumb with a live mm:ss readout. The slider
                    // itself doesn't expose its knob frame, so match AppKit's
                    // ~8px inset and clamp the bubble inside the track.
                    .overlay(alignment: .top) {
                        if scrubbing {
                            let progress = min(max(scrubPosition / max(model.duration, 1), 0), 1)
                            let thumbX = 8 + (geo.size.width - 16) * progress
                            let centerX = min(max(thumbX, 32), max(geo.size.width - 32, 32))
                            Text(timeLabel(scrubPosition))
                                .font(.system(size: Theme.TextSize.captionPlus,
                                              weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, Theme.Space.sm)
                                .padding(.vertical, Theme.Space.tiny)
                                .themeGlass(.control, shape: Capsule())
                                .overlay(Capsule().stroke(Theme.overlayStrong))
                                .fixedSize()
                                .offset(x: centerX - geo.size.width / 2, y: -20)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .frame(height: 20)
            }

            HStack(spacing: Theme.Space.sm) {
                // Left cluster: stepping and play/pause. Equal flexible frames
                // either side of the fixed time block keep it centred.
                HStack(spacing: Theme.Space.sm) {
                    if isLiveItem {
                        transportButton("backward.end.fill", help: "Previous channel",
                                        enabled: state.canStepLive(by: -1)) {
                            state.stepLive(by: -1)
                        }
                    }

                    if isSeriesEpisode {
                        transportButton("backward.end.fill", help: "Previous episode",
                                        enabled: previousEpisode != nil) {
                            if let episode = previousEpisode { play(episode) }
                        }
                    }

                    if isCollectionMovie {
                        transportButton("backward.end.fill", help: "Previous movie",
                                        enabled: previousCollectionItem != nil) {
                            if let movie = previousCollectionItem { play(movie) }
                        }
                    }

                    if !isLiveItem {
                        transportButton("gobackward.10", help: "Back 10 seconds (←)") {
                            model.skip(by: -10)
                        }
                    }

                    Button {
                        model.togglePlayPause()
                    } label: {
                        Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: Theme.TextSize.subhead, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .themeGlass(.control, shape: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(model.isPlaying ? "Pause (Space)" : "Play (Space)")
                    .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

                    if !isLiveItem {
                        transportButton("goforward.10", help: "Forward 10 seconds (→)") {
                            model.skip(by: 10)
                        }
                    }

                    if isLiveItem {
                        transportButton("forward.end.fill", help: "Next channel",
                                        enabled: state.canStepLive(by: 1)) {
                            state.stepLive(by: 1)
                        }
                    }

                    if isSeriesEpisode {
                        transportButton("forward.end.fill", help: "Next episode",
                                        enabled: nextEpisode != nil) {
                            if let episode = nextEpisode { play(episode) }
                        }
                    }

                    if isCollectionMovie {
                        transportButton("forward.end.fill", help: "Next movie",
                                        enabled: nextCollectionItem != nil) {
                            if let movie = nextCollectionItem { play(movie) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Centre: elapsed / duration plus the local end estimate.
                HStack(spacing: Theme.Space.xsPlus) {
                    if !isLiveItem {
                        Text(timeLabel(scrubbing ? scrubPosition : model.position))
                            .font(.system(size: Theme.TextSize.metaPlus, design: .monospaced))
                            .foregroundStyle(Theme.textHover)
                        Text("/")
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(.white.opacity(0.35))
                        Text(timeLabel(model.duration))
                            .font(.system(size: Theme.TextSize.metaPlus, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                        if let end = endTimeLabel {
                            Text("Ends \(end)")
                                .font(.system(size: Theme.TextSize.captionPlus))
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(.leading, Theme.Space.sm)
                        }
                    } else {
                        HStack(spacing: Theme.Space.xs) {
                            Circle().fill(Theme.live).frame(width: 5, height: 5)
                            Text("LIVE")
                                .font(.system(size: Theme.TextSize.captionPlus, weight: .heavy))
                                .tracking(0.6)
                                .foregroundStyle(Theme.textHover)
                        }

                        if let position = state.livePosition(), position.count > 1 {
                            Text("\(position.index) / \(position.count)")
                                .font(.system(size: Theme.TextSize.captionPlus, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(.leading, Theme.Space.tiny)
                        }
                    }
                }
                .fixedSize()

                // Right cluster: picker first, then the window/system controls.
                HStack(spacing: Theme.Space.sm) {
                    if isSeriesEpisode {
                        // Anchored to its button so the list opens right where
                        // the viewer clicked, not over the video.
                        Button {
                            showEpisodes.toggle()
                        } label: {
                            Image(systemName: "rectangle.stack")
                                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                                .foregroundStyle(Theme.textHover)
                                .frame(width: 26, height: 26)
                                .themeGlass(.control, shape: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Episodes")
                        .accessibilityLabel(showEpisodes ? "Hide episodes" : "Show episodes")
                        .popover(isPresented: $showEpisodes,
                                 attachmentAnchor: .point(.top),
                                 arrowEdge: .bottom) {
                            episodePanel
                                .frame(width: 380, height: 520)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                                        .stroke(Theme.overlayStrong)
                                )
                        }
                    }

                    if isCollectionMovie {
                        Button {
                            showCollection.toggle()
                        } label: {
                            Image(systemName: "rectangle.stack")
                                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                                .foregroundStyle(Theme.textHover)
                                .frame(width: 26, height: 26)
                                .themeGlass(.control, shape: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Movies in this collection")
                        .accessibilityLabel(showCollection ? "Hide collection movies" : "Show collection movies")
                        .popover(isPresented: $showCollection,
                                 attachmentAnchor: .point(.top),
                                 arrowEdge: .bottom) {
                            collectionPanel
                                .frame(width: 380, height: 520)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                                        .stroke(Theme.overlayStrong)
                                )
                        }
                    }

                    if !isLiveItem, model.engine == .vlc {
                        Button {
                            showSubtitles.toggle()
                        } label: {
                            Image(systemName: model.selectedSubtitleTrackID == nil
                                  && model.externalSubtitleName == nil
                                  ? "captions.bubble" : "captions.bubble.fill")
                                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                                .foregroundStyle(Theme.textHover)
                                .frame(width: 26, height: 26)
                                .themeGlass(.control, shape: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Subtitles and timing (C)")
                        .accessibilityLabel(showSubtitles ? "Hide subtitles" : "Show subtitles")
                        .popover(isPresented: $showSubtitles,
                                 attachmentAnchor: .point(.top),
                                 arrowEdge: .bottom) {
                            subtitlePanel
                                .frame(width: 340)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                                        .stroke(Theme.overlayStrong)
                                )
                        }
                    }

                    transportButton("airplay.video", help: "Play on an AirPlay TV or home box") {
                        resumeAfterCast = model.isPlaying
                        model.pause()
                        showAirPlay = true
                    }

                    transportButton("arrow.up.left.and.arrow.down.right", help: "Full screen (F)") {
                        NSApp.keyWindow?.toggleFullScreen(nil)
                    }

                    transportButton(
                        volumeSymbol,
                        help: model.isMuted ? "Unmute (M)" : "Mute (M)"
                    ) {
                        model.toggleMute()
                        flashVolumeHUD()
                    }

                    Text(model.engine == .vlc ? "VLC" : "HLS")
                        .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(.white.opacity(0.35))
                        .padding(.leading, Theme.Space.tiny)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, Theme.Space.xxxl)
        .padding(.top, Theme.Space.xxxl)
        .padding(.bottom, Theme.Space.xxl)
        .background(Theme.Cinematic.Scrim.playerBottom.gradient)
        .themeGlass(.subtle, shape: Rectangle())
    }

    private func transportButton(
        _ symbol: String,
        help: String,
        size: CGFloat = 12,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.85 : 0.28))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: Live channels

    /// The list the player is stepping through, so another channel can be picked
    /// without leaving playback. Tapping a row switches the stream in place.
    private var liveChannelPanel: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Space.mdPlus) {
                    VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                        Text(state.liveQueueTitle)
                            .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(channelCountLabel)
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    channelSearchField

                    Button { showChannels = false } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: Theme.TextSize.meta, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .themeGlass(.control, shape: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Hide channels")
                    .accessibilityLabel("Hide channels")
                }
                .padding(Theme.Space.xxl)

                Divider().overlay(.white.opacity(0.1))

                ScrollViewReader { proxy in
                    ScrollView {
                        if filteredChannels.isEmpty && !channelSearch.isEmpty {
                            emptyChannelSearch
                        } else {
                            LazyVStack(spacing: Theme.Space.tiny) {
                                ForEach(filteredChannels) { channel in
                                    LiveChannelRow(
                                        channel: channel,
                                        selected: channel.id == item.itemID,
                                        selectedLabel: "Playing",
                                        onSelect: { state.playLive(channel) },
                                        onPlay: { state.playLive(channel) }
                                    )
                                    .id(channel.id)
                                }
                            }
                            .padding(Theme.Space.md)
                        }
                    }
                    .task {
                        // One tick for the lazy stack to exist before scrolling.
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        proxy.scrollTo(item.itemID, anchor: .center)
                    }
                }
            }
            .frame(width: 340)
            .themeGlass(.panel, shape: Rectangle())
            .overlay(alignment: .trailing) { Divider().overlay(.white.opacity(0.1)) }
            .transition(.move(edge: .leading))
            Spacer()
        }
    }

    private var filteredChannels: [CatalogItem] {
        let query = channelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return state.liveQueue }
        return state.liveQueue.filter { $0.title.lowercased().contains(query) }
    }

    private var channelCountLabel: String {
        let total = state.liveQueue.count
        guard !channelSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "\(total) channel\(total == 1 ? "" : "s")"
        }
        return "\(filteredChannels.count) of \(total) channels"
    }

    private var channelSearchField: some View {
        HStack(spacing: Theme.Space.xsPlus) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))

            TextField("Search", text: $channelSearch)
                .textFieldStyle(.plain)
                .font(.system(size: Theme.TextSize.meta))
                .foregroundStyle(.white)
                .accessibilityLabel("Search channels")

            if !channelSearch.isEmpty {
                Button { channelSearch = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear channel search")
            }
        }
        .padding(.horizontal, Theme.Space.smPlus)
        .padding(.vertical, Theme.Space.xsPlus)
        .frame(width: 150)
        .themeGlass(.control, shape: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .stroke(Theme.stroke)
        )
    }

    private var emptyChannelSearch: some View {
        VStack(spacing: Theme.Space.smPlus) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.TextSize.title, weight: .light))
                .foregroundStyle(.white.opacity(0.45))
            Text("No channel matches “\(channelSearch)”")
                .font(.system(size: Theme.TextSize.metaPlus))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
            Button("Clear Search") { channelSearch = "" }
                .buttonStyle(.plain)
                .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                .foregroundStyle(Theme.accentSoft)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Space.huge)
        .padding(.horizontal, Theme.Space.xl)
    }

    // MARK: Episode stepping

    private var allEpisodes: [Episode] { orderedEpisodes }

    private var previousEpisode: Episode? {
        guard let index = currentEpisodeIndex, index > 0 else { return nil }
        return orderedEpisodes[index - 1]
    }

    private var nextEpisode: Episode? {
        guard let index = currentEpisodeIndex, index + 1 < orderedEpisodes.count else { return nil }
        return orderedEpisodes[index + 1]
    }

    private var currentCollectionIndex: Int? {
        collectionItems.firstIndex { $0.id == item.itemID }
    }

    private var previousCollectionItem: CatalogItem? {
        guard let index = currentCollectionIndex, index > 0 else { return nil }
        return collectionItems[index - 1]
    }

    private var nextCollectionItem: CatalogItem? {
        guard let index = currentCollectionIndex, index + 1 < collectionItems.count else { return nil }
        return collectionItems[index + 1]
    }

    /// A finished episode's or movie's slot is replaced by its successor, so
    /// Continue Watching still points at the right place on return.
    private var nextUpEntry: ResumeEntry? {
        if isCollectionMovie, let next = nextCollectionItem {
            return ResumeEntry(
                kind: .movie,
                itemID: next.id,
                title: next.title,
                subtitle: "Up Next · \(next.title)",
                image: next.image?.absoluteString,
                ext: next.ext,
                seriesID: nil,
                season: nil,
                episodeNum: nil,
                position: 0,
                duration: 1,
                collectionID: item.collectionID,
                collectionTitle: item.collectionTitle
            )
        }
        guard let next = nextEpisode else { return nil }
        let series = item.seriesTitle?.showTitle ?? ""
        let label = "S\(next.season) · E\(next.episodeNum)"
        return ResumeEntry(
            kind: .series,
            itemID: next.id,
            title: next.title,
            subtitle: series.isEmpty ? "Up Next · \(label)" : "Up Next · \(series) — \(label)",
            image: item.artwork?.absoluteString,
            ext: next.containerExtension,
            seriesID: item.seriesID,
            season: next.season,
            episodeNum: next.episodeNum,
            position: 0,
            duration: 1
        )
    }

    private var currentEpisode: Episode? {
        guard let index = currentEpisodeIndex else { return nil }
        return orderedEpisodes[index]
    }

    private func play(_ episode: Episode) {
        state.playEpisode(
            episode,
            seriesTitle: item.seriesTitle ?? "",
            seriesID: item.seriesID,
            artwork: item.artwork
        )
    }

    /// Switch to the offered episode once, whether the countdown ran out or
    /// the viewer pressed **Play Now**.
    private func playNext(_ episode: Episode) {
        guard !advancedToNext else { return }
        advancedToNext = true
        play(episode)
    }

    private func play(_ movie: CatalogItem) {
        guard let collectionID = item.collectionID else { return }
        state.playCollectionItem(collectionID: collectionID, itemID: movie.id)
    }

    private func playNext(_ movie: CatalogItem) {
        guard !advancedToNext else { return }
        advancedToNext = true
        play(movie)
    }

    /// Auto-advance when the countdown reaches zero, even if VLC never emits a
    /// finish/end event (some streams stall at the last frame).
    private func autoAdvanceUpNextIfNeeded() {
        guard shouldOfferUpNext, remainingTime <= 0.5, !advancedToNext else { return }
        if isCollectionMovie, let next = nextCollectionItem {
            playNext(next)
        } else if let next = nextEpisode {
            playNext(next)
        }
    }

    // MARK: Up next

    /// Seconds left in the current stream, or infinity while its length is
    /// still unknown (some live-ish VOD streams never report one).
    private var remainingTime: Double {
        guard model.duration > 1 else { return .infinity }
        return max(0, model.duration - model.position)
    }

    private var upNextCountdown: Int {
        Int(ceil(remainingTime))
    }

    /// Offered for the final 25 seconds of an episode or collection movie.
    /// Cancelling hides it and disables the automatic switch for this title only.
    private var shouldOfferUpNext: Bool {
        (isSeriesEpisode || isCollectionMovie)
            && (isCollectionMovie ? nextCollectionItem != nil : nextEpisode != nil)
            && !upNextDismissed
            && model.error == nil
            && model.duration > 1
            && model.position > 0
            && remainingTime <= 25
    }

    private func upNextOverlay(_ episode: Episode) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                upNextCard(episode)
            }
        }
        .padding(.leading, 22 + sidePanelWidth)
        .padding(.trailing, Theme.Space.jumbo)
        .padding(.bottom, Theme.Space.massive)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func upNextCard(_ episode: Episode) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.mdPlus) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
                    .foregroundStyle(Theme.accentSoft)
                Text("UP NEXT")
                    .font(.system(size: Theme.TextSize.caption, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(Theme.accentSoft)
                Spacer()
                Text(upNextCountdown > 0 ? "Playing in \(upNextCountdown)s" : "Starting…")
                    .font(.system(size: Theme.TextSize.meta, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
            }

            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text(episode.title)
                    .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("S\(episode.season) · E\(episode.episodeNum)")
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(spacing: Theme.Space.md) {
                Button {
                    playNext(episode)
                } label: {
                    Text("Play Now")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.Space.xxl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Play the next episode now")

                Button {
                    upNextDismissed = true
                } label: {
                    Text("Cancel")
                        .font(.system(size: Theme.TextSize.body, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, Theme.Space.xl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.overlayStrong, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Stay on this episode")
            }
        }
        .padding(Theme.Space.xxl)
        .frame(width: 300, alignment: .leading)
        .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .stroke(Theme.overlayStronger)
        )
        .themeShadow(.floating)
    }

    private func upNextOverlay(_ movie: CatalogItem) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                upNextCard(movie)
            }
        }
        .padding(.leading, 22 + sidePanelWidth)
        .padding(.trailing, Theme.Space.jumbo)
        .padding(.bottom, Theme.Space.massive)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func upNextCard(_ movie: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.mdPlus) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .bold))
                    .foregroundStyle(Theme.accentSoft)
                Text("UP NEXT")
                    .font(.system(size: Theme.TextSize.caption, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(Theme.accentSoft)
                Spacer()
                Text(upNextCountdown > 0 ? "Playing in \(upNextCountdown)s" : "Starting…")
                    .font(.system(size: Theme.TextSize.meta, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
            }

            VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                Text(movie.title)
                    .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(collectionPositionLabel(for: movie))
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(spacing: Theme.Space.md) {
                Button {
                    playNext(movie)
                } label: {
                    Text("Play Now")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.Space.xxl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Play the next movie now")

                Button {
                    upNextDismissed = true
                } label: {
                    Text("Cancel")
                        .font(.system(size: Theme.TextSize.body, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, Theme.Space.xl)
                        .padding(.vertical, Theme.Space.sm)
                        .background(Theme.overlayStrong, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Stay on this movie")
            }
        }
        .padding(Theme.Space.xxl)
        .frame(width: 300, alignment: .leading)
        .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .stroke(Theme.overlayStrong)
        )
        .themeShadow(.floating)
    }

    private func collectionPositionLabel(for movie: CatalogItem) -> String {
        var parts: [String] = []
        if let index = collectionItems.firstIndex(where: { $0.id == movie.id }) {
            parts.append("\(index + 1) of \(collectionItems.count)")
        }
        if let year = movie.year { parts.append(String(year)) }
        return parts.isEmpty ? (item.collectionTitle ?? "Collection") : parts.joined(separator: " · ")
    }

    // MARK: Details

    private var infoOverlay: some View {
        ZStack {
            Theme.scrimStrong
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showInfo = false }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Space.lg) {
                    Text("Details")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button { showInfo = false } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: Theme.TextSize.meta, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .themeGlass(.control, shape: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, Theme.Space.xxlPlus)
                .padding(.vertical, Theme.Space.xl)

                Divider().overlay(.white.opacity(0.1))

                ScrollView {
                    MediaInfoCard(
                        title: item.title,
                        subtitle: item.subtitle,
                        info: meta,
                        isLoading: metaLoading || (isSeriesEpisode && seriesLoading),
                        streamURL: item.url,
                        isLive: isLiveItem,
                        durationFallback: isLiveItem ? nil : timeLabel(model.duration),
                        onTrailerVisibilityChange: { visible in
                            // Two streams at once is wasteful; the viewer can
                            // resume with the play button after the trailer.
                            if visible, model.isPlaying { model.togglePlayPause() }
                        }
                    )
                    .padding(Theme.Space.xxlPlus)
                }
            }
            .frame(width: 600, height: 520)
            .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                    .stroke(Theme.overlayStrong)
            )
            .themeShadow(.modal)
        }
        .transition(.opacity)
    }

    // MARK: Subtitles

    private var subtitleContentTypes: [UTType] {
        ["srt", "vtt", "ass", "ssa", "sub"].compactMap { UTType(filenameExtension: $0) }
    }

    private var subtitleDelayLabel: String {
        let value = model.subtitleDelay
        return String(format: "%@%.2fs", value >= 0 ? "+" : "-", abs(value))
    }

    @ViewBuilder
    private var subtitlePanel: some View {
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
    private var onlineSubtitleSection: some View {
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

    private func onlineSubtitleRow(_ result: OSSubtitleResult, rank: Int) -> some View {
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
    private func refreshOnlineSubtitles(languageOverride: String? = nil, autoAttach: Bool) {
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
    private func attachOnlineSubtitle(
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

    private func useOnlineSubtitle(_ result: OSSubtitleResult) async {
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

    private func subtitleColor(_ hex: Int) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    private func subtitleSectionLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: Theme.TextSize.captionPlus, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.45))
    }

    private func subtitleStepButton(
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

    private func subtitleTrackRow(_ track: SubtitleTrack) -> some View {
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

    private var subtitleOffRow: some View {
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

    // MARK: Collection movies

    @ViewBuilder
    private var collectionPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(item.collectionTitle ?? "Collection")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(collectionItems.count) movies · release order")
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Button { showCollection = false } label: {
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

            if collectionItems.isEmpty {
                StateView(
                    icon: "tray",
                    title: "No movies in this collection",
                    message: "The collection queue was rebuilt while this player was open."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: Theme.Space.tiny) {
                        ForEach(Array(collectionItems.enumerated()), id: \.element.id) { index, movie in
                            collectionRow(index: index + 1, movie: movie)
                        }
                    }
                    .padding(.vertical, Theme.Space.sm)
                }
            }
        }
        .themeGlass(.panel, shape: Rectangle())
    }

    private func collectionRow(index: Int, movie: CatalogItem) -> some View {
        let active = movie.id == item.itemID
        let resume = library.resumeEntry(kind: .movie, itemID: movie.id)
        return Button {
            play(movie)
            showCollection = false
        } label: {
            HStack(alignment: .top, spacing: Theme.Space.lg) {
                Text(String(format: "%02d", index))
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold, design: .monospaced))
                    .foregroundStyle(active ? Theme.accentSoft : .white.opacity(0.4))
                    .frame(width: 22, alignment: .trailing)

                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(movie.title)
                        .font(.system(size: Theme.TextSize.row, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .white : Theme.textHover)
                        .lineLimit(1)
                    HStack(spacing: Theme.Space.xsPlus) {
                        if let year = movie.year {
                            Text(String(year))
                        }
                        if active {
                            Text("Playing").foregroundStyle(Theme.accentSoft)
                        } else if let resume, !resume.isFinished, resume.position > 0 {
                            Text("Resume \(timeLabel(resume.position))").foregroundStyle(.white.opacity(0.45))
                        } else if library.isFavorite(movie) {
                            Text("Favorite").foregroundStyle(Theme.favorite)
                        }
                    }
                    .font(.system(size: Theme.TextSize.captionPlus))
                    .foregroundStyle(.white.opacity(0.5))
                }

                Spacer(minLength: 0)

                if active {
                    Image(systemName: "play.fill")
                        .font(.system(size: Theme.TextSize.micro))
                        .foregroundStyle(Theme.accentSoft)
                        .padding(.top, Theme.Space.tinyPlus)
                }
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.smPlus)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                    .fill(active ? Theme.fillHover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Space.sm)
    }

    // MARK: Episodes

    @ViewBuilder
    private var episodePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(item.seriesTitle ?? "Episodes")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let series, !series.sortedSeasons.isEmpty {
                        Text("\(series.sortedSeasons.count) season\(series.sortedSeasons.count == 1 ? "" : "s")")
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                Spacer()
                Button { showEpisodes = false } label: {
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

            if seriesLoading {
                StateView(
                    icon: nil,
                    title: "Loading episodes…",
                    message: "Fetching seasons from your provider.",
                    spinner: true
                )
            } else if let seriesError {
                StateView(
                    icon: "exclamationmark.triangle",
                    title: "Couldn't load episodes",
                    message: seriesError,
                    actionTitle: "Try Again"
                ) {
                    Task { await loadSeries() }
                }
            } else if let series, !series.sortedSeasons.isEmpty {
                seasonBar(series)
                Divider().overlay(.white.opacity(0.1))
                ScrollView {
                    LazyVStack(spacing: Theme.Space.tiny) {
                        ForEach(series.episodes(in: currentSeason(series))) { episode in
                            episodeRow(episode)
                        }
                    }
                    .padding(.vertical, Theme.Space.sm)
                }
            } else {
                StateView(
                    icon: "tray",
                    title: "No episodes",
                    message: "This provider didn't return episodes for this series."
                )
            }
        }
        .themeGlass(.panel, shape: Rectangle())
    }

    private func currentSeason(_ series: SeriesDetail) -> Int {
        if let season, series.sortedSeasons.contains(season) { return season }
        if let itemSeason = item.season, series.sortedSeasons.contains(itemSeason) { return itemSeason }
        return series.sortedSeasons.first ?? 1
    }

    private func seasonBar(_ series: SeriesDetail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.smPlus) {
                ForEach(series.sortedSeasons, id: \.self) { value in
                    let active = currentSeason(series) == value
                    Button { season = value } label: {
                        Text("S\(value)")
                            .font(.system(size: Theme.TextSize.body, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .black : .white.opacity(0.75))
                            .padding(.horizontal, Theme.Space.lg)
                            .padding(.vertical, Theme.Space.xs)
                            .background(active ? Color.white : Theme.fillSelected, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.lg)
        }
    }

    private func episodeRow(_ episode: Episode) -> some View {
        let active = episode.id == item.itemID
        let resume = library.resumeEntry(kind: .series, itemID: episode.id)
        return Button {
            state.playEpisode(
                episode,
                seriesTitle: item.seriesTitle ?? "",
                seriesID: item.seriesID,
                artwork: item.artwork
            )
            showEpisodes = false
        } label: {
            HStack(alignment: .top, spacing: Theme.Space.lg) {
                Text(String(format: "%02d", episode.episodeNum))
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold, design: .monospaced))
                    .foregroundStyle(active ? Theme.accentSoft : .white.opacity(0.4))
                    .frame(width: 22, alignment: .trailing)

                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(episode.title)
                        .font(.system(size: Theme.TextSize.row, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .white : Theme.textHover)
                        .lineLimit(1)
                    HStack(spacing: Theme.Space.xsPlus) {
                        Text("S\(episode.season) · E\(episode.episodeNum)")
                            .foregroundStyle(.white.opacity(0.5))
                        if active {
                            Text("Playing").foregroundStyle(Theme.accentSoft)
                        } else if let resume, !resume.isFinished, resume.position > 0 {
                            Text("Resume \(timeLabel(resume.position))").foregroundStyle(.white.opacity(0.45))
                        } else if let duration = episode.info?.duration, !duration.isEmpty {
                            Text(duration).foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .font(.system(size: Theme.TextSize.captionPlus))

                    if let plot = episode.info?.plot?.nonEmpty {
                        Text(plot)
                            .font(.system(size: Theme.TextSize.captionPlus))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Theme.Space.tiny)
                            .accessibilityLabel("Summary: \(plot)")
                    }
                }

                Spacer(minLength: 0)

                if active {
                    Image(systemName: "play.fill")
                        .font(.system(size: Theme.TextSize.micro))
                        .foregroundStyle(Theme.accentSoft)
                        .padding(.top, Theme.Space.tinyPlus)
                }
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.smPlus)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                    .fill(active ? Theme.fillHover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Space.sm)
    }

    /// Cached once: the transport bar re-renders at the engine's tick rate.
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    /// Local wall-clock time at which the remaining stream should finish.
    /// Follows the drag target while scrubbing so the estimate tracks the bubble.
    private var endTimeLabel: String? {
        guard !isLiveItem, model.duration > 1 else { return nil }
        let position = scrubbing ? scrubPosition : model.position
        let remaining = max(model.duration - position, 0)
        return Self.clockFormatter.string(from: Date().addingTimeInterval(remaining))
    }

    private func timeLabel(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    private func loadSeries() async {
        guard let id = item.seriesID else { return }
        seriesLoading = true
        seriesError = nil
        defer { seriesLoading = false }
        do {
            let detail = try await state.seriesDetail(id: id)
            let episodes = detail.sortedSeasons.flatMap { detail.episodes(in: $0) }
            orderedEpisodes = episodes
            currentEpisodeIndex = episodes.firstIndex { $0.id == item.itemID }
            series = detail
            meta = MediaInfo(series: detail.info, episode: currentEpisode, fallbackArtwork: item.artwork)
        } catch {
            seriesError = state.message(for: error)
        }
    }

    private func loadMovieInfo() async {
        metaLoading = true
        defer { metaLoading = false }
        do {
            let detail = try await state.movieDetail(id: item.itemID)
            meta = MediaInfo(movie: detail.info, fallbackArtwork: item.artwork)
        } catch {
            // Details are a nicety: playback must not depend on them.
            meta = MediaInfo(movie: nil, fallbackArtwork: item.artwork)
        }
    }

    // MARK: Progress

    private func recordProgress(_ position: Double, _ duration: Double) {
        guard item.kind != .live else { return }
        library.record(
            kind: item.kind,
            itemID: item.itemID,
            title: item.title,
            subtitle: item.seriesTitle ?? item.subtitle,
            image: item.artwork?.absoluteString,
            ext: item.ext,
            seriesID: item.seriesID,
            season: item.season,
            episodeNum: item.episodeNum,
            position: position,
            duration: duration,
            collectionID: item.collectionID,
            collectionTitle: item.collectionTitle,
            next: nextUpEntry
        )
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: Theme.Space.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: Theme.TextSize.displayLarge))
                .foregroundStyle(Theme.warning)
            Text("This stream won't play")
                .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: Theme.TextSize.row))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Text("The stream may be offline, or your provider may already be using your one allowed connection.")
                .font(.system(size: Theme.TextSize.metaPlus))
                .foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
        }
        .padding(Theme.Space.jumbo)
        .themeGlass(.panel, shape: RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xxl, style: .continuous)
                .stroke(Theme.overlayStrong)
        )
    }
}

/// Marks the pointer as resting on a control bar, which holds the auto-hide
/// off. Applied per bar rather than to the whole overlay: a container that
/// fills the player would report "hovering" everywhere.
private struct ChromePointerTracking: ViewModifier {
    @Binding var hovering: Bool
    @Binding var lastActivity: Date

    func body(content: Content) -> some View {
        content.onHover { inside in
            hovering = inside
            if inside { lastActivity = Date() }
        }
    }
}

private extension View {
    func trackingChromePointer(
        _ hovering: Binding<Bool>,
        lastActivity: Binding<Date>
    ) -> some View {
        modifier(ChromePointerTracking(hovering: hovering, lastActivity: lastActivity))
    }
}
