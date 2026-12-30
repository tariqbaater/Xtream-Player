import AVFoundation
import AVKit
import Combine
import SwiftUI
import VLCKit

/// One playback session, backed by either AVPlayer or VLCMediaPlayer.
final class PlayerModel: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    let engine: PlaybackEngine
    let avPlayer: AVPlayer?
    let vlcPlayer: VLCMediaPlayer?

    @Published var error: String?
    @Published var position: Double = 0
    @Published var duration: Double = 0
    /// End of the buffered range containing the playhead, in seconds. AV
    /// reports real loaded ranges; VLC estimates from media statistics.
    @Published private(set) var bufferedEnd: Double = 0
    @Published var isPlaying: Bool = false
    @Published var isMuted: Bool = false
    /// Normalised 0…1 output level. VLCKit uses 0…100 internally; AVPlayer 0…1.
    @Published private(set) var volume: Double = 1
    /// Set once the stream reaches its natural end, so the player can offer the
    /// next episode. Not set by an explicit `stop()`.
    @Published var didFinish: Bool = false

    // MARK: Subtitles

    /// Tracks libVLC found in the current media. Empty until the demuxer has
    /// parsed the stream, and again after `load(url:)` swaps the stream.
    @Published private(set) var subtitleTracks: [SubtitleTrack] = []
    @Published private(set) var selectedSubtitleTrackID: Int32? = nil
    /// Last caption track the viewer chose. The C shortcut turns captions off
    /// and back on without losing that choice.
    private var lastEnabledSubtitleTrackID: Int32? = nil
    /// Seconds. libVLC stores the offset in microseconds; positive values show
    /// captions later, which is what viewers normally need to fix A/V sync.
    @Published private(set) var subtitleDelay: Double = 0
    /// What libVLC reports back after a set. Surfaced in the panel so a silently
    /// dropped offset is visible instead of looking like a broken button.
    @Published private(set) var appliedSubtitleDelay: Double = 0
    @Published private(set) var externalSubtitleName: String? = nil
    @Published var subtitleError: String? = nil
    /// Persisted across streams; applied to each new libVLC input.
    @Published private(set) var subtitleStyle: SubtitleStyle = .default

    var onProgress: ((Double, Double) -> Void)?

    private let url: URL

    private var statusObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    /// Item the observers above are attached to, so `load(url:)` can move them.
    private var observedItem: AVPlayerItem?
    private var progressTimer: Timer?
    /// Where to jump once the engine can actually seek. Held until the demuxer
    /// reports a duration; seeking earlier is silently ignored by libVLC.
    private var pendingResume: Double?
    private var resumeAttempts = 0
    private var lastPosition: Double = 0
    private var lastDuration: Double = 0
    private var stopped = false

    /// libVLC only accepts an input slave once a media item exists. Imports made
    /// before playback starts (or before a stream switch) wait here.
    private var pendingSubtitleURL: URL?
    /// Track lists are populated asynchronously. Poll briefly after playback
    /// starts instead of assuming they are ready on the first state callback.
    private var trackRefreshAttempts = 0
    private var lastTrackRefresh = Date.distantPast
    /// EMA of demuxed bytes/sec, measured from successive statistics
    /// samples. `VLCMedia.Stats` bitrate units are unreliable across
    /// containers, so the VLC buffer estimate derives its own rate.
    private var demuxRateEMA: Double = 0
    private var lastDemuxReadBytes: Int32 = 0
    private var lastDemuxSampleTime = Date.distantPast
    /// Guards the deferred "slave attached" refresh against a stream switch
    /// (Up Next, collection autoplay, live channel) happening in the meantime.
    private var subtitleGeneration = 0
    /// Imported files are copied into our temp directory so security-scoped
    /// URLs from the file importer and drag-and-drop stay readable without
    /// keeping Finder scopes open. Removed when this player goes away.
    private var importedSubtitleURLs: [URL] = []

    init(url: URL, startAt: Double?, preferredEngine: PlaybackEngine? = nil) {
        self.url = url
        let initialStyle = SubtitleStyle.load()
        self.subtitleStyle = initialStyle
        self.pendingResume = (startAt ?? 0) > 20 ? startAt : nil

        if (preferredEngine ?? PlayerEnginePicker.engine(for: url)) == .vlc {
            engine = .vlc
            avPlayer = nil
            vlcPlayer = VLCMediaPlayer()
        } else {
            engine = .av
            let asset = AVURLAsset(url: url)
            let item = AVPlayerItem(asset: asset)
            avPlayer = AVPlayer(playerItem: item)
            vlcPlayer = nil
        }

        super.init()

        switch engine {
        case .av:
            configureAV()
        case .vlc:
            if let player = vlcPlayer {
                initialStyle.apply(to: player)
            }
            configureVLC()
        }
    }

    // MARK: AVFoundation

    private func configureAV() {
        guard let player = avPlayer, let item = player.currentItem else { return }
        player.allowsExternalPlayback = true
        player.volume = Float(volume)
        observeAVItem(item)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self, let player = self.avPlayer else { return }
            let position = time.seconds
            let duration = player.currentItem?.duration.seconds ?? 0
            guard position.isFinite, position > 0 else { return }
            // These are @Published; a redundant assignment still re-renders
            // every observing view, so only publish real changes.
            if self.position != position { self.position = position }
            self.lastPosition = position
            if duration.isFinite, duration > 1 {
                if self.duration != duration { self.duration = duration }
                self.lastDuration = duration
            }
            let buffered = self.avBufferedEnd(position: position, item: player.currentItem)
            if buffered.isFinite, abs(buffered - self.bufferedEnd) >= 0.25 {
                self.bufferedEnd = buffered
            }
            let playing = player.rate > 0
            if self.isPlaying != playing { self.isPlaying = playing }
        }
    }

    /// End of the loaded range holding the playhead; the playhead itself
    /// when nothing covering it is loaded yet.
    private func avBufferedEnd(position: Double, item: AVPlayerItem?) -> Double {
        guard let item else { return position }
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = range.end.seconds
            guard start.isFinite, end.isFinite else { continue }
            if position >= start, position <= end { return end }
        }
        return position
    }

    /// (Re)attach the status and end observers to the item currently played.
    /// `load(url:)` replaces the item, which invalidates observers on the old one.
    private func observeAVItem(_ item: AVPlayerItem) {
        statusObservation?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        observedItem = item

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    self.applyAVResumeIfNeeded()
                case .failed:
                    let description = item.error?.localizedDescription ?? "The player could not open this stream."
                    self.error = description
                default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let duration = self.avPlayer?.currentItem?.duration.seconds ?? self.lastDuration
            self.isPlaying = false
            self.onProgress?(duration.isFinite ? duration : self.lastPosition, duration)
            self.didFinish = true
        }
    }

    // MARK: VLC

    private func configureVLC() {
        guard let player = vlcPlayer else { return }
        player.delegate = self
        let media = VLCMedia(url: url)
        applyMediaOptions(to: media)
        player.media = media
        player.audio?.volume = Int32((volume * 100).rounded())
    }

    /// Caching keeps network streams alive on slow starts. Renderer options
    /// give each new input the saved style before its first subtitle frame.
    private func applyMediaOptions(to media: VLCMedia) {
        media.addOption(":network-caching=1500")
        media.addOption(":live-caching=1500")
        for option in subtitleStyle.mediaOptions { media.addOption(option) }
    }

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        guard let player = vlcPlayer else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch player.state {
            case .playing:
                if !self.isPlaying { self.isPlaying = true }
                self.applySubtitleDelay()
                // The audio output may only exist once playback starts.
                self.applyVolume()
                self.applyVLCResumeIfNeeded()
                self.refreshSubtitleTracks()
                if let pending = self.pendingSubtitleURL {
                    self.pendingSubtitleURL = nil
                    self.attachSubtitle(at: pending)
                }
            case .paused, .stopped, .ended:
                self.isPlaying = false
                if player.state == .ended {
                    self.onProgress?(self.lastDuration > 1 ? self.lastDuration : self.lastPosition,
                                     self.lastDuration)
                    self.didFinish = true
                }
            case .error:
                self.error = "VLC couldn't open this stream. It may be offline, or the provider may already be using this connection."
            default:
                break
            }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        guard let player = vlcPlayer else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let milliseconds = Double(player.time.intValue)
            if milliseconds >= 0 {
                self.position = milliseconds / 1000
                self.lastPosition = self.position
            }
            let length = Double(player.media?.length.intValue ?? 0)
            if length > 0 {
                self.duration = length / 1000
                self.lastDuration = self.duration
            }
            // libVLC exposes no buffered-range API. Bytes the input has read
            // but the demuxer has not consumed, at the measured demux rate,
            // estimates buffered-ahead time.
            if let stats = player.media?.statistics {
                // Sample the demux rate over 1s windows with a slow EMA:
                // per-tick samples are too jittery and made the buffered
                // edge hunt back and forth.
                let now = Date()
                let dt = now.timeIntervalSince(self.lastDemuxSampleTime)
                let delta = Double(stats.demuxReadBytes - self.lastDemuxReadBytes)
                if dt >= 1, delta > 0 {
                    let rate = delta / dt
                    self.demuxRateEMA = self.demuxRateEMA == 0 ? rate : self.demuxRateEMA * 0.85 + rate * 0.15
                    self.lastDemuxReadBytes = stats.demuxReadBytes
                    self.lastDemuxSampleTime = now
                }
                let aheadBytes = Double(stats.readBytes - stats.demuxReadBytes)
                if aheadBytes > 0, self.demuxRateEMA > 0 {
                    let ahead = aheadBytes / self.demuxRateEMA
                    var end = self.position + ahead
                    if self.duration > 1 { end = min(end, self.duration) }
                    end = max(end, self.position)
                    if abs(end - self.bufferedEnd) >= 2 { self.bufferedEnd = end }
                }
            }
            self.isPlaying = player.isPlaying
            self.applyVLCResumeIfNeeded()
            self.pollSubtitleTracksIfNeeded()
            // Self-heal the caption offset: libVLC resets it after attaching a
            // slave or switching tracks, so a user-set delay can silently be 0.
            if self.subtitleDelay != 0 { self.applySubtitleDelay() }
        }
    }

    /// libVLC drops seeks issued before the demuxer knows the media length, so
    /// retry on each time tick until the jump actually lands.
    private func applyVLCResumeIfNeeded() {
        guard let target = pendingResume, let player = vlcPlayer else { return }
        // Stop once playback is at (or past) the saved spot.
        if position > target - 5 {
            pendingResume = nil
            return
        }
        let length = player.media?.length.intValue ?? 0
        guard length > 0, player.isSeekable, resumeAttempts < 20 else { return }
        resumeAttempts += 1
        player.time = VLCTime(int: Int32(target * 1000))
    }

    private func applyAVResumeIfNeeded() {
        guard let target = pendingResume, let player = avPlayer else { return }
        pendingResume = nil
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    // MARK: Subtitles

    /// Track IDs come from libVLC itself; the array position is only used for
    /// naming. The fake "Disable" entry (id -1) is replaced by our own Off row.
    func refreshSubtitleTracks() {
        guard let player = vlcPlayer else { return }
        let names = player.videoSubTitlesNames
        let ids = player.videoSubTitlesIndexes
        var tracks: [SubtitleTrack] = []
        for index in 0..<min(names.count, ids.count) {
            let id: Int32
            if let number = ids[index] as? NSNumber {
                id = number.int32Value
            } else if let text = ids[index] as? String, let parsed = Int32(text) {
                id = parsed
            } else {
                continue
            }
            guard id >= 0 else { continue }
            let rawName = "\(names[index])".trimmingCharacters(in: .whitespacesAndNewlines)
            tracks.append(SubtitleTrack(id: id, name: rawName.isEmpty ? "Track \(index)" : rawName))
        }
        if tracks != subtitleTracks { subtitleTracks = tracks; applySubtitleDelay() }
        if let selected = selectedSubtitleTrackID,
           !tracks.contains(where: { $0.id == selected }) {
            selectedSubtitleTrackID = nil
        }
    }

    /// libVLC fills the track list asynchronously. Poll briefly after playback
    /// starts, then stop — a stream with no text tracks shouldn't be polled for
    /// the whole session.
    private func pollSubtitleTracksIfNeeded() {
        guard vlcPlayer != nil, subtitleTracks.isEmpty else { return }
        guard trackRefreshAttempts < 40 else { return }
        guard Date().timeIntervalSince(lastTrackRefresh) >= 0.5 else { return }
        lastTrackRefresh = Date()
        trackRefreshAttempts += 1
        refreshSubtitleTracks()
    }

    func selectSubtitleTrack(_ id: Int32?) {
        if let id { lastEnabledSubtitleTrackID = id }
        selectedSubtitleTrackID = id
        vlcPlayer?.currentVideoSubTitleIndex = id ?? -1
        // Selecting a track resets libVLC's SPU delay on some builds.
        applySubtitleDelay()
        AppLog.subtitles.info(
            "track selected=\(id.map(String.init) ?? "off", privacy: .public) delay=\(self.appliedSubtitleDelay, privacy: .public)s"
        )
    }

    /// Toggles captions with the C shortcut. `nil` means there was no track to
    /// turn on, so the caller can explain why nothing happened.
    @discardableResult
    func toggleSubtitleTrack() -> Bool? {
        if selectedSubtitleTrackID != nil {
            selectSubtitleTrack(nil)
            return false
        }
        refreshSubtitleTracks()
        let trackID = subtitleTracks.first(where: { $0.id == lastEnabledSubtitleTrackID })?.id
            ?? subtitleTracks.first?.id
        guard let trackID else { return nil }
        selectSubtitleTrack(trackID)
        return true
    }

    /// libVLC's offset is in microseconds; positive shows captions later.
    func setSubtitleDelay(_ seconds: Double) {
        let clamped = min(max(seconds, -60), 60)
        subtitleDelay = clamped
        applySubtitleDelay()
        let track = selectedSubtitleTrackID.map(String.init) ?? "none"
        if abs(appliedSubtitleDelay - clamped) > 0.02 {
            AppLog.subtitles.warning(
                "delay drift requested=\(clamped, privacy: .public)s applied=\(self.appliedSubtitleDelay, privacy: .public)s track=\(track, privacy: .public)"
            )
        } else {
            AppLog.subtitles.info(
                "delay requested=\(clamped, privacy: .public)s applied=\(self.appliedSubtitleDelay, privacy: .public)s track=\(track, privacy: .public)"
            )
        }
    }

    /// Pushes the stored offset to libVLC. Called again from the time observer
    /// because libVLC drops the value when a slave is attached late, when the
    /// track changes, and on some seeks — which is why a −1 s setting could
    /// look like it did nothing.
    func applySubtitleDelay() {
        guard let player = vlcPlayer else { return }
        let microseconds = Int((subtitleDelay * 1_000_000).rounded())
        if player.currentVideoSubTitleDelay != microseconds {
            player.currentVideoSubTitleDelay = microseconds
            // libVLC only re-times subpictures it renders again. Re-selecting
            // the active track forces that on paused video and on streams that
            // were already showing a caption when the offset changed.
            nudgeSubtitleTrack(player)
            player.currentVideoSubTitleDelay = microseconds
        }
        let applied = Double(player.currentVideoSubTitleDelay) / 1_000_000
        if abs(applied - appliedSubtitleDelay) > 0.0005 { appliedSubtitleDelay = applied }
    }

    /// Off/on a fraction of a second apart so the subpicture channel rebuilds.
    private func nudgeSubtitleTrack(_ player: VLCMediaPlayer) {
        let selected = player.currentVideoSubTitleIndex
        guard selected >= 0 else { return }
        player.currentVideoSubTitleIndex = -1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak player] in
            guard let player else { return }
            player.currentVideoSubTitleIndex = selected
            player.currentVideoSubTitleDelay = Int((self.subtitleDelay * 1_000_000).rounded())
        }
    }

    func adjustSubtitleDelay(by delta: Double) { setSubtitleDelay(subtitleDelay + delta) }
    func resetSubtitleDelay() { setSubtitleDelay(0) }

    /// Applies size and colour directly to the running text renderer. No
    /// restart, seek, or subtitle reattachment needed.
    func applySubtitleStyle(_ style: SubtitleStyle) {
        guard engine == .vlc, let player = vlcPlayer, style != subtitleStyle else { return }
        subtitleStyle = style
        style.save()
        style.apply(to: player)
    }

    /// Copies an imported file into our temp directory so security-scoped URLs
    /// from the file panel or Finder stay readable without holding scopes open.
    @discardableResult
    func importSubtitle(from url: URL) -> Bool {
        subtitleError = nil
        let ext = url.pathExtension.lowercased()
        guard ["srt", "vtt", "ass", "ssa", "sub"].contains(ext) else {
            subtitleError = "Choose an .srt or .vtt subtitle file."
            return false
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("xtream-subtitle-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.copyItem(at: url, to: local)
        } catch {
            subtitleError = "Couldn't read that subtitle file."
            return false
        }
        guard attachSubtitle(at: local) else {
            try? FileManager.default.removeItem(at: local)
            return false
        }
        importedSubtitleURLs.append(local)
        externalSubtitleName = url.lastPathComponent
        return true
    }

    /// Attaches a subtitle downloaded from a service. The bytes are copied to
    /// the same temp directory as imported files, so they are cleaned up with
    /// the player and never need a security scope.
    @discardableResult
    func importSubtitle(data: Data, fileName: String) -> Bool {
        subtitleError = nil
        let name = (fileName as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        guard ["srt", "vtt", "ass", "ssa", "sub"].contains(ext) else {
            subtitleError = "OpenSubtitles returned an unsupported subtitle format."
            return false
        }
        guard !data.isEmpty else {
            subtitleError = "OpenSubtitles returned an empty subtitle file."
            return false
        }
        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("xtream-subtitle-\(UUID().uuidString).\(ext)")
        do {
            try data.write(to: local, options: .atomic)
        } catch {
            subtitleError = "Couldn't save the downloaded subtitle."
            return false
        }
        guard attachSubtitle(at: local) else {
            try? FileManager.default.removeItem(at: local)
            return false
        }
        importedSubtitleURLs.append(local)
        externalSubtitleName = name
        return true
    }

    /// libVLC only accepts an input slave once a media item exists. Returns
    /// false only for a real load failure; a missing media item is queued.
    @discardableResult
    private func attachSubtitle(at url: URL) -> Bool {
        guard let player = vlcPlayer, player.media != nil else {
            pendingSubtitleURL = url
            return true
        }
        let status = player.addPlaybackSlave(url, type: .subtitle, enforce: true)
        guard status == 0 else {
            subtitleError = "VLC couldn't load that subtitle file."
            return false
        }
        trackRefreshAttempts = 0
        lastTrackRefresh = .distantPast
        let generation = subtitleGeneration
        // The slave shows up as a new track after the demuxer catches up. Adopt
        // libVLC's selection so the checkmark matches what's on screen, and
        // reapply the viewer's sync offset (adding a slave can reset it).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, let player = self.vlcPlayer else { return }
            guard self.subtitleGeneration == generation else { return }
            self.applySubtitleDelay()
            self.refreshSubtitleTracks()
            let current = player.currentVideoSubTitleIndex
            if current >= 0, self.subtitleTracks.contains(where: { $0.id == current }) {
                self.selectedSubtitleTrackID = current
            }
        }
        return true
    }

    private func clearSubtitleState() {
        pendingSubtitleURL = nil
        subtitleTracks = []
        selectedSubtitleTrackID = nil
        lastEnabledSubtitleTrackID = nil
        subtitleDelay = 0
        appliedSubtitleDelay = 0
        externalSubtitleName = nil
        subtitleError = nil
        trackRefreshAttempts = 0
        lastTrackRefresh = .distantPast
        subtitleGeneration += 1
        importedSubtitleURLs.forEach { try? FileManager.default.removeItem(at: $0) }
        importedSubtitleURLs.removeAll()
    }

    // MARK: Transport

    func start() {
        error = nil
        didFinish = false
        stopped = false

        switch engine {
        case .av:
            guard let player = avPlayer else { return }
            player.play()
            isPlaying = true
        case .vlc:
            vlcPlayer?.play()
        }

        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self, !self.stopped else { return }
            self.emitProgressIfUseful()
        }
    }

    func stop() {
        stopped = true
        progressTimer?.invalidate()
        progressTimer = nil
        clearSubtitleState()

        switch engine {
        case .av:
            guard let player = avPlayer else { return }
            player.pause()
            emitProgressIfUseful()
            if let timeObserver {
                player.removeTimeObserver(timeObserver)
                self.timeObserver = nil
            }
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            statusObservation?.invalidate()
            statusObservation = nil
            player.replaceCurrentItem(with: nil)
        case .vlc:
            emitProgressIfUseful()
            vlcPlayer?.stop()
            vlcPlayer?.delegate = nil
            vlcPlayer?.drawable = nil
        }
    }

    /// Swap the stream without rebuilding the engine — used by the live preview
    /// when the user moves through channels. The engine class must match the
    /// new container; callers key the view on `PlayerEnginePicker.engine(for:)`
    /// so a switch between AV and VLC gets a fresh model instead.
    func load(url: URL) {
        error = nil
        didFinish = false
        pendingResume = nil
        resumeAttempts = 0
        // A subtitle belongs to the stream it was imported for. Channel
        // switches reuse this model, so never carry tracks or offsets over.
        clearSubtitleState()
        position = 0
        duration = 0
        bufferedEnd = 0
        demuxRateEMA = 0
        lastDemuxReadBytes = 0
        lastDemuxSampleTime = .distantPast
        lastPosition = 0
        lastDuration = 0

        switch engine {
        case .av:
            guard let player = avPlayer else { return }
            let item = AVPlayerItem(asset: AVURLAsset(url: url))
            player.replaceCurrentItem(with: item)
            observeAVItem(item)
            player.isMuted = isMuted
            player.volume = Float(volume)
            player.play()
            isPlaying = true
        case .vlc:
            guard let player = vlcPlayer else { return }
            player.stop()
            let media = VLCMedia(url: url)
            applyMediaOptions(to: media)
            player.media = media
            player.audio?.isMuted = isMuted
            player.audio?.volume = Int32((volume * 100).rounded())
            player.play()
        }
    }

    private func emitProgressIfUseful() {
        guard lastPosition > 0 else { return }
        onProgress?(lastPosition, lastDuration)
    }

    /// Explicit transport control used while an AirPlay sheet owns playback.
    func pause() {
        switch engine {
        case .av: avPlayer?.pause()
        case .vlc: vlcPlayer?.pause()
        }
        isPlaying = false
    }

    func resume() {
        switch engine {
        case .av: avPlayer?.play()
        case .vlc: vlcPlayer?.play()
        }
        isPlaying = true
    }

    func togglePlayPause() {
        switch engine {
        case .av:
            guard let player = avPlayer else { return }
            if player.rate > 0 {
                player.pause()
                isPlaying = false
            } else {
                player.play()
                isPlaying = true
            }
        case .vlc:
            guard let player = vlcPlayer else { return }
            if player.isPlaying {
                player.pause()
                isPlaying = false
            } else {
                player.play()
                isPlaying = true
            }
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        switch engine {
        case .av:
            avPlayer?.seek(
                to: CMTime(seconds: clamped, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        case .vlc:
            vlcPlayer?.time = VLCTime(int: Int32(clamped * 1000))
        }
        position = clamped
        lastPosition = clamped
        // Buffered ranges belong to the old playhead; the next time tick
        // reports what the new position actually has loaded.
        bufferedEnd = clamped
        lastDemuxReadBytes = 0
        lastDemuxSampleTime = .distantPast
    }

    /// Relative seek used by the skip buttons. Clamps at both ends.
    func skip(by delta: Double) {
        var target = position + delta
        if delta > 0, duration > 1 {
            target = min(target, max(0, duration - 2))
        }
        seek(to: target)
    }

    func toggleMute() { setMuted(!isMuted) }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        switch engine {
        case .av:
            avPlayer?.isMuted = muted
        case .vlc:
            vlcPlayer?.audio?.isMuted = muted
        }
    }

    func setVolume(_ value: Double) {
        volume = min(max(value, 0), 1)
        applyVolume()
        // Raising the level is an implicit unmute, like most desktop players.
        if volume > 0, isMuted {
            setMuted(false)
        }
    }

    func adjustVolume(by delta: Double) {
        setVolume(volume + delta)
    }

    private func applyVolume() {
        switch engine {
        case .av:
            avPlayer?.volume = Float(volume)
        case .vlc:
            vlcPlayer?.audio?.volume = Int32((volume * 100).rounded())
        }
    }

    deinit {
        statusObservation?.invalidate()
        progressTimer?.invalidate()
        if let timeObserver { avPlayer?.removeTimeObserver(timeObserver) }
        avPlayer?.pause()
        vlcPlayer?.stop()
        vlcPlayer?.drawable = nil
        importedSubtitleURLs.forEach { try? FileManager.default.removeItem(at: $0) }
    }
}

// MARK: - Surfaces

