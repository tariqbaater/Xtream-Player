import SwiftUI
import AVKit
import Combine
import UniformTypeIdentifiers

struct PlayerView: View {
    let item: PlayerItem
    var onClose: () -> Void

    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    @StateObject var model: PlayerModel
    @State var showInfo = false
    @State var showEpisodes = false
    @State var showCollection = false
    @State var showSubtitles = false
    @State var showSubtitleImporter = false
    /// Online subtitle search is scoped to this player item; the panel's text
    /// field overrides the first preferred language for a single search.
    @State var onlineLanguage = "en"
    @State var onlineResults: [OSSubtitleResult] = []
    @State var onlineSearching = false
    @State var onlineStatus: String?
    @State var onlineStatusIsError = false
    @State var downloadingSubtitleID: String?
    /// The result currently attached to VLC, so the top-matches list can show
    /// which one is active and offer the rest as one-tap alternatives.
    @State var activeSubtitleID: String?
    @State var onlineSearchTask: Task<Void, Never>?
    @State var series: SeriesDetail?
    /// Flattened once when the detail response arrives. The player body is
    /// re-evaluated at the engine's tick rate, so re-sorting every season there
    /// would build hundreds of episode arrays per second.
    @State var orderedEpisodes: [Episode] = []
    @State var currentEpisodeIndex: Int?
    /// Snapshot of the TMDb collection queue. The player body re-evaluates at
    /// the engine's tick rate, so the list is read once instead of per frame.
    @State var collectionItems: [CatalogItem] = []
    @State var seriesError: String?
    @State var seriesLoading = false
    @State var season: Int?
    @State var scrubbing = false
    @State var scrubPosition: Double = 0
    /// Set when the viewer cancels the "Up Next" offer for this episode.
    @State var upNextDismissed = false
    /// Guards against starting the same next episode twice (clicking Play Now
    /// just as the stream ends).
    @State var advancedToNext = false
    @State var meta: MediaInfo?
    @State var metaLoading = false

    /// Channels stay browsable during playback, so the panel outlives channel
    /// switches (which rebuild this view) in AppStorage.
    @AppStorage("playerChannelsOpen") var showChannels = false
    /// The panel's own query, separate from the browser's `state.searchText` so
    /// searching while playing does not filter the preview behind the player.
    @AppStorage("playerChannelSearch") var channelSearch = ""
    /// Volume survives closing the player and relaunching the app.
    @AppStorage("playerVolume") var savedVolume = 1.0
    /// Top bar and transport hide themselves while a stream plays untouched.
    @State var chromeVisible = true
    @State var lastActivity = Date()
    @State var pointerInChrome = false
    @State var chromeTask: Task<Void, Never>?
    @State var mouseMonitor: Any?
    @State var volumeHUDVisible = false
    @State var volumeHUDTask: Task<Void, Never>?
    /// Sync and style changes need visible feedback when the menu is closed.
    @State var subtitleToastVisible = false
    @State var subtitleToastMessage = ""
    @State var subtitleToastTask: Task<Void, Never>?
    /// AirPlay runs in a separate AVFoundation session so this player can stay
    /// on VLCKit — required for the 4K HEVC live tier.
    @State var showAirPlay = false
    @State var resumeAfterCast = false
    /// Drives the programme strip above the transport bar for live channels.
    @State var epgNow = Date()
    @State var epgClock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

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

    /// Height of the window's titlebar line. The window keeps
    /// `fullSizeContentView`, so the player draws over it and the top bar adds
    /// this back as padding to keep its controls clear of the edge.
    static let titlebarStrip: CGFloat = 28

    var isSeriesEpisode: Bool { item.seriesID != nil }
    var isCollectionMovie: Bool { item.collectionID != nil }

    var body: some View {
        ZStack {
            Color.black

            // The window uses `fullSizeContentView`, so the titlebar line still
            // belongs to the content. Without ignoring it here the player starts
            // one titlebar below the window edge and leaves a black strip above
            // the video until full screen. Chrome keeps its own inset.
            videoSurface
                .ignoresSafeArea()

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

    /// The engine's drawable, edge to edge. Chrome is laid out separately so
    /// the video can run under the titlebar without moving the controls.
    @ViewBuilder
    private var videoSurface: some View {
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

    var sidePanelWidth: CGFloat {
        isLiveItem && showChannels ? 340 : 0
    }

}
