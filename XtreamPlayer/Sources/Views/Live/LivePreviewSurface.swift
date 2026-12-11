import SwiftUI

struct LivePreviewSurface: View {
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

