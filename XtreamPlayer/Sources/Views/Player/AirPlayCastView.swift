import AVFoundation
import AVKit
import SwiftUI

/// A separate AVFoundation playback session used only for AirPlay.
///
/// The main player stays on VLCKit so 4K HEVC live channels keep working —
/// libVLC decodes them while AVFoundation renders them as audio only. Casting
/// is opt-in: this window plays the same stream with AVFoundation and passes it
/// to the TV through Apple's native route picker. Closing the window returns
/// control to the VLC player.
struct AirPlayCastView: View {
    let url: URL
    let title: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: CastSession

    init(url: URL, title: String) {
        self.url = url
        self.title = title
        _session = StateObject(wrappedValue: CastSession(url: url))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            HStack {
                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text("AirPlay")
                        .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                    Text(title)
                        .font(.system(size: Theme.TextSize.body))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            AVPlayerSurface(player: session.player, showsControls: true)
                .frame(minHeight: 260)
                .background(Color.black)
                .cornerRadius(Theme.Radius.md)

            HStack(spacing: Theme.Space.lg) {
                AirPlayRoutePicker(player: session.player)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                    Text(session.isAirPlayActive
                         ? "Playing on your AirPlay device"
                         : "Choose a TV or home box, then press play")
                        .font(.system(size: Theme.TextSize.body, weight: .semibold))
                    Text("4K HEVC channels may not cast. Close this window to return to VLC playback.")
                        .font(.system(size: Theme.TextSize.meta))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(Theme.Space.xxlPlus)
        .frame(minWidth: 680, minHeight: 460)
        .onAppear { session.start() }
        .onDisappear { session.stop() }
    }
}

/// Owns the AVPlayer used for a single cast attempt.
final class CastSession: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var isAirPlayActive = false

    private var observation: NSKeyValueObservation?

    init(url: URL) {
        player.allowsExternalPlayback = true
        player.replaceCurrentItem(with: AVPlayerItem(asset: AVURLAsset(url: url)))
        observation = player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) {
            [weak self] player, _ in
            DispatchQueue.main.async {
                self?.isAirPlayActive = player.isExternalPlaybackActive
            }
        }
    }

    func start() {
        player.play()
    }

    func stop() {
        player.pause()
        observation?.invalidate()
        observation = nil
        player.replaceCurrentItem(with: nil)
        isAirPlayActive = false
    }

    deinit {
        observation?.invalidate()
        player.pause()
    }
}
