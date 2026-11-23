import SwiftUI
import Combine

/// The Live TV pane.
///
/// There is no folder grid here: the sidebar categories are the folders, so the
/// right side is a preview player plus the channel list of the selected
/// category. Clicking the preview (or Watch) hands the channel to the full
/// player; while that player is open the preview is torn down so only one
/// provider connection is in use.
struct LiveBrowserView: View {
    @EnvironmentObject private var state: AppState

    /// Muted previews are a preference, not per-channel state.
    @AppStorage("livePreviewMuted") private var muted = false
    /// Collapses the channel list so the preview can fill the pane.
    @AppStorage("liveListCollapsed") private var listCollapsed = false
    /// A preview is a full stream, so playing one on arrival is optional.
    @AppStorage("livePreviewAutoplay") private var autoplay = true
    /// Set by "Play preview" when autoplay is off.
    @State private var manualPreview = false
    /// Streaming behind another app or a minimised window is pure data.
    @State private var hostVisible = true

    private var channels: [CatalogItem] { state.liveChannels() }
    private var preview: CatalogItem? { state.livePreview }
    private var previewURL: URL? { preview.flatMap(state.streamURL(for:)) }
    private var title: String { state.browsingTitle(for: .live) ?? "All live" }

    private var isStreaming: Bool {
        hostVisible && (autoplay || manualPreview) && preview != nil && state.playerItem == nil
    }

    private var previewPosition: (index: Int, count: Int)? {
        guard let id = preview?.id, let index = channels.firstIndex(where: { $0.id == id }) else { return nil }
        return (index + 1, channels.count)
    }

    var body: some View {
        GeometryReader { proxy in
            if channels.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if proxy.size.width >= 900 {
                HStack(spacing: 0) {
                    if !listCollapsed {
                        channelList
                            .frame(width: 338)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Divider().overlay(Theme.stroke)
                    }
                    previewColumn
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    previewColumn
                    if !listCollapsed {
                        Divider().overlay(Theme.stroke)
                        channelList
                            .frame(maxHeight: 260)
                            .transition(.opacity)
                    }
                }
            }
        }
        .background(Theme.background)
        // A muted preview nobody can see is still a full stream on the wire.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
            hostVisible = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)) { _ in
            hostVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in
            hostVisible = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { _ in
            hostVisible = true
        }
    }

    // MARK: Preview

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            previewStage

            HStack(alignment: .center, spacing: Theme.Space.xl) {
                VStack(alignment: .leading, spacing: Theme.Space.tinyPlus) {
                    Text(preview?.title ?? "No channel selected")
                        .font(.system(size: Theme.TextSize.titleSmall, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(previewCaption)
                        .font(.system(size: Theme.TextSize.metaPlus))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                previewControls

                Button {
                    watch()
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "play.fill")
                            .font(.system(size: Theme.TextSize.caption, weight: .bold))
                        Text("Watch")
                            .font(.system(size: Theme.TextSize.row, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, Theme.Space.xlPlus)
                    .padding(.vertical, Theme.Space.smPlus)
                    .background(Theme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Open this channel in the player")
            }

            Spacer(minLength: 0)
        }
        .padding(Theme.Space.xxxlPlus)
    }

    private var previewStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .fill(Color.black)

            if isStreaming, let preview, let url = previewURL {
                // Keyed on the channel so a container change (AV ↔ VLC) gets a
                // fresh engine; same-container changes reuse it via `load`.
                LivePreviewSurface(url: url, muted: muted, engine: .vlc)
                    .id(preview.id)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous))
            } else if state.playerItem != nil {
                // Full player is on top: releasing the preview frees the single
                // provider connection for it.
                VStack(spacing: Theme.Space.md) {
                    Image(systemName: "play.rectangle.on.rectangle")
                        .font(.system(size: Theme.TextSize.hero))
                        .foregroundStyle(.white.opacity(0.3))
                    Text("Playing in the player")
                        .font(.system(size: Theme.TextSize.body))
                        .foregroundStyle(.white.opacity(0.45))
                }
            } else if let preview {
                // Not streaming: show the channel's artwork instead of paying
                // for a stream the user didn't ask for.
                idlePreview(preview)
            } else {
                Text("Pick a channel")
                    .font(.system(size: Theme.TextSize.control))
                    .foregroundStyle(.white.opacity(0.4))
            }

            // Transparent click target: AVPlayerView swallows mouse events.
            Theme.fillInvisible
                .contentShape(Rectangle())
                .onTapGesture {
                    if isStreaming {
                        watch()
                    } else {
                        manualPreview = true
                    }
                }

            LinearGradient(
                colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.65)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack {
                HStack(spacing: Theme.Space.md) {
                    HStack(spacing: Theme.Space.xs) {
                        Circle().fill(Theme.accent).frame(width: 5, height: 5)
                        Text("LIVE")
                            .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                            .tracking(0.6)
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, Theme.Space.smPlus)
                    .padding(.vertical, Theme.Space.tinyPlus)
                    .background(.black.opacity(0.55), in: Capsule())

                    if let position = previewPosition {
                        Text("\(position.index) / \(position.count)")
                            .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                    }

                    Spacer()

                    previewToolButton("list.bullet",
                                      help: listCollapsed ? "Show channels" : "Hide channels",
                                      active: !listCollapsed) {
                        withAnimation(.easeInOut(duration: 0.2)) { listCollapsed.toggle() }
                    }

                    previewToolButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                      help: muted ? "Unmute preview" : "Mute preview") {
                        muted.toggle()
                    }

                    previewToolButton("arrow.up.left.and.arrow.down.right",
                                      help: "Watch full screen") {
                        watch()
                    }
                }

                Spacer()
            }
            .padding(Theme.Space.xl)
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                .stroke(Theme.stroke)
        )
        .themeShadow(.card)
        .help(isStreaming ? "Click to watch this channel" : "Click to start the preview")
    }

    /// Autoplay off, or the app is in the background: the channel's logo stands
    /// in for the stream, and a click starts it.
    private func idlePreview(_ channel: CatalogItem) -> some View {
        VStack(spacing: Theme.Space.lg) {
            RemoteImage(url: channel.image, contentMode: .fit, showsProgress: false)
                .frame(maxWidth: 150, maxHeight: 110)
                .opacity(0.9)

            Text(hostVisible ? "Preview paused" : "Paused in the background")
                .font(.system(size: Theme.TextSize.body))
                .foregroundStyle(.white.opacity(0.55))

            HStack(spacing: Theme.Space.xsPlus) {
                Image(systemName: "play.fill")
                    .font(.system(size: Theme.TextSize.micro, weight: .bold))
                Text("Play preview")
                    .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Theme.Space.lgPlus)
            .padding(.vertical, Theme.Space.sm)
            .background(Theme.accentGradient, in: Capsule())
            .allowsHitTesting(false)
        }
        .padding(Theme.Space.xxlPlus)
    }

    private var previewCaption: String {
        var parts: [String] = []
        parts.append(title)
        if let position = previewPosition {
            parts.append("channel \(position.index) of \(position.count)")
        }
        return parts.joined(separator: " · ")
    }

    private var previewControls: some View {
        HStack(spacing: Theme.Space.xs) {
            previewToolButton("backward.end.fill", help: "Previous channel") {
                state.stepLivePreview(by: -1)
            }
            previewToolButton("playpause.fill", help: isStreaming ? "Watch this channel" : "Start the preview") {
                if isStreaming {
                    watch()
                } else {
                    manualPreview = true
                }
            }
            previewToolButton("forward.end.fill", help: "Next channel") {
                state.stepLivePreview(by: 1)
            }
        }
        .padding(Theme.Space.tinyPlus)
        .background(Theme.surfaceRaised, in: Capsule())
    }

    private func previewToolButton(_ symbol: String, help: String,
                                   active: Bool = false,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                .foregroundStyle(active ? Theme.accentSoft : .white.opacity(0.9))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: Channel list

    private var channelList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(title)
                        .font(.system(size: Theme.TextSize.control, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text("\(channels.count) channel\(channels.count == 1 ? "" : "s")")
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { listCollapsed = true }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: Theme.TextSize.meta, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(Theme.surfaceRaised, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Hide channels")
                .accessibilityLabel("Hide channels")
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.top, Theme.Space.xxl)
            .padding(.bottom, Theme.Space.lg)

            Divider().overlay(Theme.stroke)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Theme.Space.tiny) {
                        ForEach(channels) { channel in
                            LiveChannelRow(
                                channel: channel,
                                selected: channel.id == preview?.id,
                                onSelect: { state.selectLiveChannel(channel) },
                                onPlay: { state.playLive(channel) }
                            )
                            .id(channel.id)
                        }
                    }
                    .padding(Theme.Space.md)
                }
                .onChange(of: preview?.id) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
        .background(Theme.surface.opacity(0.35))
    }

    // MARK: Empty

    private var emptyState: some View {
        Group {
            if state.isLoading(.live) {
                StateView(
                    icon: nil,
                    title: "Loading live TV…",
                    message: "Fetching channels from your provider.",
                    spinner: true
                )
            } else if let error = state.error(for: .live) {
                StateView(
                    icon: "wifi.exclamationmark",
                    title: "Couldn't load Live TV",
                    message: error,
                    actionTitle: "Try Again"
                ) {
                    state.reloadCurrentSection()
                }
            } else if !state.searchText.isEmpty {
                StateView(
                    icon: "magnifyingglass",
                    title: "No matches",
                    message: "No channel in this folder matches “\(state.searchText)”.",
                    actionTitle: "Clear Search"
                ) {
                    state.searchText = ""
                }
            } else {
                StateView(
                    icon: "dot.radiowaves.left.and.right",
                    title: "No channels here",
                    message: "Pick another folder on the left, or reload the section.",
                    actionTitle: "Reload"
                ) {
                    state.reloadCurrentSection()
                }
            }
        }
    }

    private func watch() {
        guard let preview else { return }
        state.playLive(preview)
    }
}

// MARK: - Preview surface

/// Owns a player for the previewed channel. Channel changes reuse the engine;
/// only a change of container (AV ↔ VLC) rebuilds the view via `.id`.
private struct LivePreviewSurface: View {
    let url: URL
    let muted: Bool
    let engine: PlaybackEngine

    @StateObject private var model: PlayerModel

    init(url: URL, muted: Bool, engine: PlaybackEngine) {
        self.url = url
        self.muted = muted
        self.engine = engine
        _model = StateObject(wrappedValue: PlayerModel(url: url, startAt: nil, preferredEngine: engine))
    }

    var body: some View {
        ZStack {
            switch model.engine {
            case .av:
                if let player = model.avPlayer {
                    AVPlayerSurface(player: player, showsControls: false)
                }
            case .vlc:
                if let player = model.vlcPlayer {
                    VLCVideoSurface(player: player)
                }
            }

            if let error = model.error {
                VStack(spacing: Theme.Space.sm) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: Theme.TextSize.displaySmall))
                        .foregroundStyle(.white.opacity(0.5))
                    Text(error)
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Space.xxxlPlus)
                }
            }
        }
        .onAppear {
            model.setMuted(muted)
            model.start()
        }
        .onDisappear { model.stop() }
        .onChange(of: muted) { _, value in model.setMuted(value) }
        .onChange(of: url) { _, value in model.load(url: value) }
    }
}

// MARK: - Channel row

struct LiveChannelRow: View {
    let channel: CatalogItem
    let selected: Bool
    /// Caption under the title while the row is the active channel. The browser
    /// previews, the full player is already playing, so each says its own thing.
    var selectedLabel: String = "Previewing"
    var onSelect: () -> Void
    var onPlay: () -> Void

    @EnvironmentObject private var library: LibraryStore
    @State private var hover = false

    var body: some View {
        HStack(spacing: Theme.Space.mdPlus) {
            RemoteImage(url: channel.image, contentMode: .fit)
                .padding(Theme.Space.tinyPlus)
                .frame(width: 52, height: 34)
                .background(Theme.scrim, in: RoundedRectangle(cornerRadius: Theme.Radius.xsPlus, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xsPlus, style: .continuous))

            VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                Text(channel.title)
                    .font(.system(size: Theme.TextSize.row, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                if selected {
                    Text(selectedLabel)
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(Theme.accentSoft)
                }
            }

            Spacer(minLength: 2)

            if hover || selected {
                Button(action: onPlay) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: Theme.TextSize.subhead))
                        .foregroundStyle(Theme.textHover)
                        .frame(width: 20, height: 20)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Watch in the player")
                .accessibilityLabel("Watch \(channel.title)")
            }

            FavoriteButton(item: channel, revealed: hover || library.isFavorite(channel))
        }
        .padding(.horizontal, Theme.Space.smPlus)
        .padding(.vertical, Theme.Space.xsPlus)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                .fill(selected ? Theme.accent.opacity(0.18)
                               : (hover ? Theme.fillQuiet : .clear))
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: Theme.Radius.xxs)
                .fill(Theme.accent)
                .frame(width: 2.5, height: 16)
                .padding(.leading, Theme.Space.hairline)
                .opacity(selected ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { hover = hovering }
        }
        .help(channel.title)
    }
}
