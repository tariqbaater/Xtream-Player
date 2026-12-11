#!/bin/bash
# Regression guard: every stream in the full player must use VLCKit.
#
# AVFoundation renders the HEVC-in-TS 4K live tier as audio only, so routing
# HLS/MP4 through it "to get AirPlay" silently breaks those channels. AirPlay
# uses its own opt-in AVFoundation session instead (AirPlayCastView).
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/Frameworks"
ln -s "$PWD/Vendor/VLCKit.framework" "$TMP/Frameworks/VLCKit.framework"

cat > "$TMP/main.swift" <<'EOF'
import Foundation

let cases = [
    "http://panel.example/live/user/pass/422342.m3u8",  // beIN 4k UHD (HEVC-TS)
    "http://panel.example/live/user/pass/101.m3u8",     // ordinary HLS live
    "http://panel.example/movie/user/pass/201.mp4",    // VOD
    "http://panel.example/live/user/pass/x.ts",        // MPEG-TS
]
var failed = 0
for raw in cases {
    let engine = PlayerEnginePicker.mainPlayerEngine(for: URL(string: raw)!)
    if engine != .vlc {
        failed += 1
        print("FAIL \(raw) -> \(engine == .av ? "av" : "vlc") (expected vlc)")
    }
}
if failed == 0 {
    print("PASS: full player stays on VLCKit for all \(cases.count) stream types")
}
exit(Int32(failed))
EOF

swiftc -target arm64-apple-macos14.0 \
    -F Vendor -framework VLCKit \
    -framework AVFoundation -framework AVKit -framework SwiftUI \
    Sources/App/AppLog.swift Sources/Services/PlaybackEngine.swift Sources/Services/Playback.swift Sources/Services/SubtitleStyle.swift "$TMP/main.swift" -o "$TMP/bin/check"
"$TMP/bin/check"
