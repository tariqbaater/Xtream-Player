import AVFoundation
import AVKit
import Combine
import SwiftUI
import VLCKit

/// Which engine is driving playback.
///
/// The full player requests `.vlc`: libVLC decodes every container and codec
/// the panels serve, including the HEVC-in-TS 4K live tier that AVFoundation
/// renders as audio only. AVFoundation is still available for callers that
/// need it (AirPlay casting uses its own session in `AirPlayCastView`), and
/// `PlayerEnginePicker` picks an engine for that session's URLs.
enum PlaybackEngine {
    case av
    case vlc
}

enum PlayerEnginePicker {
    /// Containers AVFoundation cannot open, but libVLC can.
    private static let vlcExtensions: Set<String> = [
        "mkv", "mk3d", "ts", "m2ts", "mts", "avi", "wmv", "asf", "flv",
        "mpg", "mpeg", "m2v", "vob", "divx", "ogm", "rm", "rmvb", "webm"
    ]

    static func engine(for url: URL) -> PlaybackEngine {
        let ext = url.pathExtension.lowercased()
        if vlcExtensions.contains(ext) { return .vlc }
        // HLS and progressive MP4/MOV are native.
        return .av
    }

    /// The full player must always use libVLC: it decodes the HEVC-in-TS 4K
    /// live tier that AVFoundation renders as audio only. AirPlay is handled by
    /// a separate AVFoundation session so this choice is never overridden.
    static func mainPlayerEngine(for url: URL) -> PlaybackEngine { .vlc }
}

/// One playback session, backed by either AVPlayer or VLCMediaPlayer.
final class PlayerModel: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    let engine: PlaybackEngine
    let avPlayer: AVPlayer?
    let vlcPlayer: VLCMediaPlayer?

    @Published var error: String?
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var isPlaying: Bool = false
    @Published var isMuted: Bool = false
    /// Normalised 0…1 output level. VLCKit uses 0…100 internally; AVPlayer 0…1.
    @Published private(set) var volume: Double = 1
    /// Set once the stream reaches its natural end, so the player can offer the
    /// next episode. Not set by an explicit `stop()`.
    @Published var didFinish: Bool = false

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

    init(url: URL, startAt: Double?, preferredEngine: PlaybackEngine? = nil) {
        self.url = url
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
            let playing = player.rate > 0
            if self.isPlaying != playing { self.isPlaying = playing }
        }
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
        player.media = VLCMedia(url: url)
        // Keep network streams from dying on slow starts.
        player.media?.addOption(":network-caching=1500")
        player.media?.addOption(":live-caching=1500")
        player.audio?.volume = Int32((volume * 100).rounded())
    }

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        guard let player = vlcPlayer else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch player.state {
            case .playing:
                if !self.isPlaying { self.isPlaying = true }
                // The audio output may only exist once playback starts.
                self.applyVolume()
                self.applyVLCResumeIfNeeded()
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
            self.isPlaying = player.isPlaying
            self.applyVLCResumeIfNeeded()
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
        position = 0
        duration = 0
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
            media.addOption(":network-caching=1500")
            media.addOption(":live-caching=1500")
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
    }
}

// MARK: - Surfaces

struct AVPlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    /// Native AVKit chrome. Off for the live preview, which has its own overlay.
    var showsControls: Bool = true

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = showsControls ? .floating : .none
        view.videoGravity = .resizeAspect
        view.allowsPictureInPicturePlayback = true
        view.showsFullScreenToggleButton = showsControls
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        let style: AVPlayerViewControlsStyle = showsControls ? .floating : .none
        if nsView.controlsStyle != style {
            nsView.controlsStyle = style
        }
    }
}

/// Plain NSView the VLC engine draws into.
private final class VLCDrawableView: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        dirtyRect.fill()
    }
}

struct VLCVideoSurface: NSViewRepresentable {
    let player: VLCMediaPlayer

    func makeNSView(context: Context) -> NSView {
        let view = VLCDrawableView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        player.drawable = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if (player.drawable as? NSView) !== nsView {
            player.drawable = nsView
        }
    }
}
