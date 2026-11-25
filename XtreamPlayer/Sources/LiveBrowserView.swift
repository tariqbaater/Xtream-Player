import SwiftUI
import Combine

/// The Live TV pane.
///
/// The sidebar categories are the folders, so this pane is the channel browser
/// plus a preview. The preview and its "on now" panel sit above a time-based
/// guide: one row per channel in the current folder, programmes laid out on a
/// shared three-hour window with a live now-line. Clicking a row previews that
/// channel; the Watch button (or the preview itself) hands it to the full
/// player, which tears the preview down so only one provider connection is in
/// use.
struct LiveBrowserView: View {
    @EnvironmentObject private var state: AppState

    /// Muted previews are a preference, not per-channel state.
    @AppStorage("livePreviewMuted") private var muted = false
    /// Collapses the channel list so the guide can use the whole pane.
    @AppStorage("liveListCollapsed") private var listCollapsed = false
    /// A preview is a full stream, so playing one on arrival is optional.
    @AppStorage("livePreviewAutoplay") private var autoplay = true
    /// Set by "Play preview" when autoplay is off.
    @State private var manualPreview = false
    /// Streaming behind another app or a minimised window is pure data.
    @State private var hostVisible = true
    /// Drives the now-line, progress bars and the rolling guide window.
    @State private var epgNow = Date()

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
                let listWidth: CGFloat = listCollapsed ? 0 : 301
                let rightWidth = max(0, proxy.size.width - listWidth)
                HStack(spacing: 0) {
                    if !listCollapsed {
                        channelList
                            .frame(width: 300)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Divider().overlay(Theme.stroke)
                    }
                    rightPane(width: rightWidth)
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    previewHeader(compact: true)
                    if !listCollapsed {
                        Divider().overlay(Theme.stroke)
                        channelList
                            .frame(maxHeight: 240)
                            .transition(.opacity)
                    }
                }
            }
        }
        .background(Theme.background)
        .task(id: state.epgSourceURL) { await state.loadEPGIfNeeded() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { epgNow = $0 }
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

    // MARK: Right pane

    private func rightPane(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            previewHeader(compact: width < 560)
            Divider().overlay(Theme.stroke)
            guidePanel
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Preview

    /// Preview on the left, what's on now on the right. Below 560 pt the two
    /// stack so the programme title never collapses to one character.
    private func previewHeader(compact: Bool) -> some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    previewStage
                    nowPlayingInfo
                }
            } else {
                HStack(alignment: .top, spacing: Theme.Space.xxxlPlus) {
                    previewStage
                        .frame(minWidth: 300, maxWidth: 520)
                    nowPlayingInfo
                        .frame(minWidth: 250, maxWidth: .infinity, alignment: .leading)
                }
            }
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

            // Transparent click target: the video surface swallows mouse events.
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

    // MARK: On now

    private var nowPlayingInfo: some View {
        VStack(alignment: .leading, spacing: Theme.Space.mdPlus) {
            HStack(spacing: Theme.Space.sm) {
                Circle()
                    .fill(liveProgram == nil ? Theme.textTertiary : Theme.accent)
                    .frame(width: 5, height: 5)
                Text("ON NOW")
                    .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                    .tracking(0.6)
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 4)
                Text(previewCaption)
                    .font(.system(size: Theme.TextSize.caption))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Text(liveProgram?.title ?? "No information")
                .font(.system(size: Theme.TextSize.displayLarge, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let program = liveProgram {
                HStack(spacing: Theme.Space.lg) {
                    Text(timeRange(program))
                        .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)

                    ProgramProgressBar(program: program, now: epgNow)
                        .frame(width: 96)

                    Text(remainingText(program))
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            } else if let message = guideStatusMessage {
                Text(message)
                    .font(.system(size: Theme.TextSize.meta))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let program = liveProgram,
               let detail = program.subtitle ?? program.summary ?? program.category,
               !detail.isEmpty {
                Text(detail)
                    .font(.system(size: Theme.TextSize.body))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: Theme.Space.xs)

            HStack(spacing: Theme.Space.md) {
                watchButton
                previewControls
                Spacer(minLength: 4)
                Button {
                    Task { await state.reloadEPG() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Refresh the guide")
                .accessibilityLabel("Refresh the guide")
                .focusEffectDisabled(true)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var watchButton: some View {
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
        .accessibilityLabel("Watch \(preview?.title ?? "channel")")
    }

    private var previewCaption: String {
        guard let preview else { return "No channel selected" }
        return preview.title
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
        .focusEffectDisabled(true)
    }

    // MARK: Guide

    /// Rolling three-hour window anchored to the current half-hour, so the
    /// guide doesn't shuffle every time the 30-second clock ticks.
    private var guideWindow: DateInterval {
        let calendar = Calendar.current
        var components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: epgNow
        )
        components.minute = ((components.minute ?? 0) / 30) * 30
        components.second = 0
        let start = calendar.date(from: components) ?? epgNow
        return DateInterval(start: start, duration: 3 * 60 * 60)
    }

    private var guidePanel: some View {
        let channels = self.channels
        return VStack(spacing: 0) {
            guideHeader
            Divider().overlay(Theme.stroke)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(channels.indices, id: \.self) { index in
                            let channel = channels[index]
                            LiveGuideRow(
                                channel: channel,
                                index: index,
                                guide: state.epgGuide,
                                window: guideWindow,
                                now: epgNow,
                                selected: channel.id == preview?.id,
                                onSelect: { state.selectLiveChannel(channel) },
                                onPlay: { state.playLive(channel) }
                            )
                            .id(channel.id)
                            Divider().overlay(Theme.stroke)
                        }
                    }
                }
                .onAppear { scrollGuide(proxy, animated: false) }
                .onChange(of: preview?.id) { _, _ in scrollGuide(proxy) }
            }
        }
    }

    private func scrollGuide(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard let id = preview?.id else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo(id, anchor: .center)
            }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    private var guideHeader: some View {
        HStack(spacing: 0) {
            HStack(spacing: Theme.Space.sm) {
                VStack(alignment: .leading, spacing: Theme.Space.hairline) {
                    Text(guideDateText)
                        .font(.system(size: Theme.TextSize.captionPlus, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(guideStatusText)
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                guideToolButton("gearshape", help: "Change EPG source") {
                    state.epgSourcePresented = true
                }
            }
            .padding(.horizontal, Theme.Space.lg)
            .frame(width: GuideMetrics.channelWidth, height: GuideMetrics.headerHeight,
                   alignment: .leading)

            GeometryReader { geo in
                let tickStep = geo.size.width < 460 ? 2 : 1
                ZStack(alignment: .topLeading) {
                    ForEach(0..<GuideMetrics.tickCount, id: \.self) { tick in
                        if tick.isMultiple(of: tickStep) {
                            Text(tickLabel(tick))
                                .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize()
                                .offset(x: geo.size.width * CGFloat(tick) / CGFloat(GuideMetrics.tickCount) + 2,
                                        y: 13)
                        }
                    }

                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 6, height: 6)
                        .offset(x: max(0, nowFraction * geo.size.width - 3), y: 5)
                }
            }
            .frame(height: GuideMetrics.headerHeight)
        }
    }

    private func guideToolButton(_ symbol: String, help: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .focusEffectDisabled(true)
    }

    private var guideDateText: String {
        GuideFormat.header.string(from: epgNow)
    }

    private var guideStatusText: String {
        if state.epgLoading {
            return state.epgGuide == nil ? "Loading guide…" : "Refreshing…"
        }
        if let error = state.epgError { return error }
        guard state.epgGuide != nil else { return "No guide loaded" }
        let updated = "Updated \(guideAge)"
        guard let preview,
              let guide = state.epgGuide,
              guide.channel(epgID: preview.epgChannelID, title: preview.title) != nil else {
            return "\(updated) · preview unmatched"
        }
        return updated
    }

    private var guideStatusMessage: String? {
        if state.epgLoading && state.epgGuide == nil { return "Loading the guide…" }
        if let error = state.epgError { return error }
        guard let guide = state.epgGuide else {
            return "No guide loaded. Choose an EPG source from the menu."
        }
        guard let preview else { return nil }
        if guide.channel(epgID: preview.epgChannelID, title: preview.title) == nil {
            return "The guide has no channel matching “\(preview.title)”."
        }
        return nil
    }

    private var guideAge: String {
        guard let fetched = state.epgGuide?.fetchedAt else { return "" }
        let minutes = max(0, Int(epgNow.timeIntervalSince(fetched) / 60))
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        return "\(minutes / 60) h ago"
    }

    private var nowFraction: Double {
        let window = guideWindow
        guard window.duration > 0 else { return 0 }
        return min(1, max(0, epgNow.timeIntervalSince(window.start) / window.duration))
    }

    private func tickLabel(_ index: Int) -> String {
        let date = guideWindow.start.addingTimeInterval(Double(index) * 30 * 60)
        return GuideFormat.clock.string(from: date)
    }

    // MARK: Programme lookup

    private var liveProgram: EPGProgram? {
        guard let preview,
              let guide = state.epgGuide,
              let channel = guide.channel(epgID: preview.epgChannelID, title: preview.title) else {
            return nil
        }
        return guide.programs(channelID: channel.id,
                              from: epgNow.addingTimeInterval(-12 * 60 * 60),
                              to: epgNow.addingTimeInterval(1))
            .first { $0.isLive(at: epgNow) }
    }

    private func timeRange(_ program: EPGProgram) -> String {
        GuideFormat.clock.string(from: program.start)
            + " – " + GuideFormat.clock.string(from: program.end)
    }

    private func remainingText(_ program: EPGProgram) -> String {
        let minutes = max(0, Int(program.end.timeIntervalSince(epgNow) / 60))
        return minutes < 1 ? "ending now" : "\(minutes) min left"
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
                .focusEffectDisabled(true)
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

// MARK: - Guide metrics and formatting

private enum GuideMetrics {
    static let channelWidth: CGFloat = 230
    static let rowHeight: CGFloat = 54
    static let headerHeight: CGFloat = 38
    /// Six half-hour ticks in the three-hour window.
    static let tickCount = 6
}

private enum GuideFormat {
    static let blockTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    static let header: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d, h:mm a"
        return formatter
    }()
}

/// One piece of a guide row: a programme, or the "No information" gap between
/// two programmes. Segments always cover the whole window so every row reads
/// as a continuous timeline.
private struct GuideSegment: Identifiable {
    let id: String
    let start: Date
    let end: Date
    let program: EPGProgram?
}

private struct ProgramProgressBar: View {
    let program: EPGProgram
    let now: Date

    private var progress: Double {
        guard program.duration > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(program.start) / program.duration))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.overlayStrong)
                Capsule().fill(Theme.accentGradient)
                    .frame(width: max(2, geo.size.width * progress))
            }
        }
        .frame(height: 3)
        .accessibilityLabel("Programme progress")
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}

// MARK: - Guide row

private struct LiveGuideRow: View {
    let channel: CatalogItem
    let index: Int
    let guide: EPGGuide?
    let window: DateInterval
    let now: Date
    let selected: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void

    @State private var hover = false

    private var segments: [GuideSegment] {
        guard let guide,
              let epgChannel = guide.channel(epgID: channel.epgChannelID, title: channel.title) else {
            return [GuideSegment(id: "\(channel.id)-none",
                                 start: window.start, end: window.end, program: nil)]
        }

        let programmes = guide.programs(channelID: epgChannel.id,
                                        from: window.start, to: window.end)
        var result: [GuideSegment] = []
        var cursor = window.start

        for program in programmes {
            let start = max(program.start, window.start)
            let end = min(program.end, window.end)
            guard end > start else { continue }
            if start > cursor {
                result.append(gap(from: cursor, to: start))
            }
            result.append(GuideSegment(id: program.id, start: start, end: end, program: program))
            cursor = max(cursor, end)
        }

        if cursor < window.end {
            result.append(gap(from: cursor, to: window.end))
        }
        return result
    }

    private var liveTitle: String? {
        segments.compactMap(\.program).first { $0.isLive(at: now) }?.title
    }

    var body: some View {
        HStack(spacing: 0) {
            channelCell
                .frame(width: GuideMetrics.channelWidth, height: GuideMetrics.rowHeight)
                .background(rowBackground)

            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    ForEach(segments) { segment in
                        let x = geo.size.width * fraction(segment.start)
                        let width = max(1, geo.size.width * fraction(segment.end) - x)
                        programCell(segment, width: width)
                            .offset(x: x, y: 3)
                    }

                    Rectangle()
                        .fill(Theme.accent.opacity(0.55))
                        .frame(width: 1, height: GuideMetrics.rowHeight)
                        .offset(x: max(0, nowFraction * geo.size.width))
                        .allowsHitTesting(false)
                }
            }
            .frame(height: GuideMetrics.rowHeight)
            .background(rowBackground)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { hover = hovering }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var channelCell: some View {
        HStack(spacing: Theme.Space.sm) {
            Text("\(index + 1)")
                .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 20, alignment: .trailing)

            Text("TV")
                .font(.system(size: Theme.TextSize.microPlus, weight: .heavy))
                .foregroundStyle(selected ? .white : Theme.textSecondary)
                .padding(.horizontal, Theme.Space.xsPlus)
                .padding(.vertical, Theme.Space.tiny)
                .background(selected ? Theme.accent : Theme.surfaceRaised,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous))

            Text(channel.title)
                .font(.system(size: Theme.TextSize.row, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(1)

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
                .help("Watch \(channel.title)")
                .accessibilityLabel("Watch \(channel.title)")
                .focusEffectDisabled(true)
            }
        }
        .padding(.horizontal, Theme.Space.lg)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: Theme.Radius.xxs)
                .fill(Theme.accent)
                .frame(width: 2.5, height: 18)
                .padding(.leading, Theme.Space.hairline)
                .opacity(selected ? 1 : 0)
        }
        .contentShape(Rectangle())
    }

    private var rowBackground: Color {
        if selected { return Theme.accent.opacity(0.10) }
        if hover { return Theme.fillQuiet }
        return index.isMultiple(of: 2) ? Theme.fillSubtle : .clear
    }

    private func programCell(_ segment: GuideSegment, width: CGFloat) -> some View {
        let live = segment.program?.isLive(at: now) ?? false
        let showDetail = width >= 150

        return VStack(alignment: .leading, spacing: Theme.Space.hairline) {
            if let program = segment.program {
                HStack(spacing: Theme.Space.xsPlus) {
                    Text(GuideFormat.blockTime.string(from: program.start))
                        .font(.system(size: Theme.TextSize.caption, design: .monospaced))
                        .foregroundStyle(live ? .white.opacity(0.8) : Theme.textTertiary)
                    Text(program.title)
                        .font(.system(size: Theme.TextSize.row, weight: live ? .semibold : .regular))
                        .foregroundStyle(live ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                }

                if showDetail, let detail = program.subtitle ?? program.category, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            } else {
                Text("No information")
                    .font(.system(size: Theme.TextSize.row))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if live, width >= 60 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.overlayStrong)
                        Capsule().fill(Theme.accentGradient)
                            .frame(width: max(2, geo.size.width * progress(segment)))
                    }
                }
                .frame(height: 2)
            }
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.xsPlus)
        .frame(width: max(2, width - 2), height: GuideMetrics.rowHeight - 6, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(live ? Theme.accent.opacity(0.16) : Theme.fillQuiet)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .stroke(live ? Theme.accent.opacity(0.5) : Theme.stroke)
        )
        .clipped()
        .help(segment.program?.title ?? "No information")
    }

    private func fraction(_ date: Date) -> Double {
        guard window.duration > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(window.start) / window.duration))
    }

    private var nowFraction: Double {
        fraction(now)
    }

    private func progress(_ segment: GuideSegment) -> Double {
        guard let program = segment.program, program.duration > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(program.start) / program.duration))
    }

    private func gap(from start: Date, to end: Date) -> GuideSegment {
        GuideSegment(id: "\(channel.id)-gap-\(start.timeIntervalSince1970)",
                     start: start, end: end, program: nil)
    }

    private var accessibilityLabel: String {
        var parts = ["Channel \(index + 1)", channel.title]
        if let liveTitle {
            parts.append("now \(liveTitle)")
        } else {
            parts.append("no information")
        }
        return parts.joined(separator: ", ")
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
                .focusEffectDisabled(true)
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
