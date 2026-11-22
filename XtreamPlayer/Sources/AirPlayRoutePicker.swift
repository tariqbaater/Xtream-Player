import AppKit
import AVKit
import SwiftUI

/// Apple's native AirPlay / external-output button for macOS.
///
/// The route picker has to be bound to the `AVPlayer` whose media should be
/// handed to the TV, so it is only shown for HLS/MP4 streams (see
/// `PlayerEnginePicker`). VLCKit has no AirPlay output module, so containers it
/// alone can decode stay on the local VLC surface.
struct AirPlayRoutePicker: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = player
        view.isRoutePickerButtonBordered = false
        view.toolTip = "AirPlay"
        applyColors(to: view)
        view.setFrameSize(NSSize(width: 26, height: 26))
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
        applyColors(to: view)
    }

    private func applyColors(to view: AVRoutePickerView) {
        view.setRoutePickerButtonColor(
            NSColor.white.withAlphaComponent(0.85), for: .normal
        )
        view.setRoutePickerButtonColor(.white, for: .normalHighlighted)
        view.setRoutePickerButtonColor(
            NSColor(red: 0.30, green: 0.85, blue: 0.50, alpha: 1), for: .active
        )
        view.setRoutePickerButtonColor(
            NSColor(red: 0.30, green: 0.85, blue: 0.50, alpha: 1), for: .activeHighlighted
        )
    }
}
