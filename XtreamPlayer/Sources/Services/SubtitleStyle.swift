import Foundation
import ObjectiveC
import VLCKit

/// The bundled VLCKit includes VLC's patched text-renderer API, but its Swift
/// module map only exposes the Objective-C headers. These are the C functions
/// from `vlc/libvlc_media_player.h` in that same framework.
@_silgen_name("libvlc_video_set_textrenderer_int")
private func libvlc_video_set_textrenderer_int(
    _ player: UnsafeMutableRawPointer?, _ option: UInt32, _ value: Int32
)

/// A subtitle track exposed by libVLC. `id` is the value libVLC expects in
/// `currentVideoSubTitleIndex`, not the track's position in the list.
struct SubtitleTrack: Identifiable, Hashable {
    /// libVLC's track index type is Int32.
    let id: Int32
    let name: String
}

/// Text-renderer settings for libVLC, applied live through VLCKit's
/// `libvlc_video_set_textrenderer_int` API.
struct SubtitleStyle: Equatable {
    /// VLC's `freetype-rel-fontsize` values, smallest text to largest. The
    /// renderer divides the video height by this number, so bigger = smaller.
    var fontSize: Int
    /// `freetype-color` takes an 0xRRGGBB integer.
    var colorHex: Int

    static let sizes = [20, 18, 16, 12, 6]
    static let sizeLabels = ["Smaller", "Small", "Normal", "Large", "Larger"]
    static let `default` = SubtitleStyle(fontSize: 12, colorHex: 0xFFFFFF)
    static let palette: [(name: String, hex: Int)] = [
        ("White", 0xFFFFFF), ("Yellow", 0xFFFF00), ("Cyan", 0x00FFFF),
        ("Green", 0x00FF00), ("Orange", 0xFFA500)
    ]

    private enum Key {
        static let fontSize = "subtitleFontSize"
        static let colorHex = "subtitleColorHex"
    }

    static func load() -> SubtitleStyle {
        let defaults = UserDefaults.standard
        let savedSize = defaults.object(forKey: Key.fontSize) as? Int ?? Self.default.fontSize
        // Earlier builds saved a 0…4 picker index, not VLC's actual value.
        let legacy = [20, 18, 12, 12, 6]
        let size = Self.sizes.contains(savedSize)
            ? savedSize
            : ((0..<legacy.count).contains(savedSize) ? legacy[savedSize] : Self.default.fontSize)
        let color = defaults.object(forKey: Key.colorHex) as? Int ?? Self.default.colorHex
        return SubtitleStyle(
            fontSize: size,
            colorHex: (0...0xFFFFFF).contains(color) ? color : Self.default.colorHex
        )
    }

    func save() {
        UserDefaults.standard.set(fontSize, forKey: Key.fontSize)
        UserDefaults.standard.set(colorHex, forKey: Key.colorHex)
    }

    var sizeLabel: String {
        let index = Self.sizes.firstIndex(of: fontSize) ?? 2
        return Self.sizeLabels[index]
    }

    var mediaOptions: [String] {
        [":freetype-rel-fontsize=\(fontSize)", ":freetype-color=\(colorHex)"]
    }
    var colorName: String { Self.palette.first { $0.hex == colorHex }?.name ?? "Custom" }

    /// VLCKit's text-renderer option IDs, from `libvlc_media_player.h`.
    private enum RendererOption {
        static let fontSize: UInt32 = 1 // libvlc_textrender_fontsize
        static let fontColor: UInt32 = 2 // libvlc_textrender_fontcolor
    }

    /// Applies directly to a running player — no media restart required.
    func apply(to player: VLCMediaPlayer) {
        guard let instance = SubtitleStyle.playerHandle(for: player) else { return }
        libvlc_video_set_textrenderer_int(instance, RendererOption.fontSize, Int32(fontSize))
        libvlc_video_set_textrenderer_int(instance, RendererOption.fontColor, Int32(colorHex))
    }

    /// VLCKit does not expose the `libvlc_media_player_t *` publicly, but the
    /// bundled build includes VLC's text-renderer API which needs it. Read the
    /// private `_playerInstance` ivar by offset rather than calling a private
    /// Objective-C setter that could change between VLCKit releases.
    private static func playerHandle(for player: VLCMediaPlayer) -> UnsafeMutableRawPointer? {
        guard let ivar = class_getInstanceVariable(VLCMediaPlayer.self, "_playerInstance") else {
            return nil
        }
        let base = Unmanaged.passUnretained(player).toOpaque()
        let slot = base.advanced(by: ivar_getOffset(ivar))
        return slot.assumingMemoryBound(to: UnsafeMutableRawPointer.self).pointee
    }
}

