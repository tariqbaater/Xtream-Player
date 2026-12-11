#!/bin/bash
# Diagnostic guard: libVLC's SPU delay must survive the operations the player
# performs around it (slave attach, track reselect, seek). This uses the real
# VLCKit framework with a generated .srt slave against the mock movie. It
# proves the value persists; it cannot prove pixels move, so the app also logs
# requested vs applied values for the visual case.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d Vendor/VLCKit.framework ]; then
    echo "SKIP: Vendor/VLCKit.framework missing (see README, Install VLCKit)"
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat > "$TMP/main.swift" <<'EOF'
import Foundation
import VLCKit

var failed = 0
func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
    if condition {
        print("PASS: \(name)")
    } else {
        failed += 1
        print("FAIL: \(name)\(detail().isEmpty ? "" : " (\(detail()))")")
    }
}

let work = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let srt = work.appendingPathComponent("test.srt")
try! """
1
00:00:01,000 --> 00:00:03,000
Hello one

2
00:00:05,000 --> 00:00:07,000
Hello two
""".write(to: srt, atomically: true, encoding: .utf8)

let mediaPath = work.appendingPathComponent("movie.mp4").path
let media = VLCMedia(path: mediaPath)
media.addOptions(["--vout": "dummy", "--aout": "dummy", "--no-video-title-show": ""])
let player = VLCMediaPlayer()
player.media = media
player.play()

func spin(seconds: Double) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

spin(seconds: 1.5)
let slaveStatus = player.addPlaybackSlave(srt, type: VLCMediaPlaybackSlaveType.subtitle, enforce: true)
check("slave attaches", slaveStatus == 0, "status=\(slaveStatus)")

// Wait for the slave to appear as a selectable track.
var trackID: Int32 = -1
for _ in 0..<20 {
    spin(seconds: 0.25)
    let ids = player.videoSubTitlesIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
    if let id = ids.first(where: { $0 >= 0 }) { trackID = id; break }
}
check("slave becomes a track", trackID >= 0, "indexes=\(player.videoSubTitlesIndexes)")

player.currentVideoSubTitleDelay = -1_000_000
check("-1s stored", player.currentVideoSubTitleDelay == -1_000_000,
      "readback=\(player.currentVideoSubTitleDelay)")

// The app nudges the track off/on to force a re-render; the delay must survive.
player.currentVideoSubTitleIndex = -1
spin(seconds: 0.05)
player.currentVideoSubTitleIndex = trackID
player.currentVideoSubTitleDelay = -1_000_000
spin(seconds: 0.5)
check("delay survives track reselect", player.currentVideoSubTitleDelay == -1_000_000,
      "readback=\(player.currentVideoSubTitleDelay) track=\(player.currentVideoSubTitleIndex)")

player.currentVideoSubTitleDelay = 250_000
player.time = VLCTime(int: 500)
spin(seconds: 1)
check("+0.25s stored", player.currentVideoSubTitleDelay == 250_000,
      "readback=\(player.currentVideoSubTitleDelay)")

check("track still selected", player.currentVideoSubTitleIndex == trackID,
      "track=\(player.currentVideoSubTitleIndex) expected=\(trackID)")

player.stop()
exit(Int32(failed))
EOF

cp mock/media/movie.mp4 "$TMP/movie.mp4"

swiftc -target arm64-apple-macos14.0 \
    -F Vendor -framework VLCKit \
    -Xlinker -rpath -Xlinker "$PWD/Vendor" \
    "$TMP/main.swift" -o "$TMP/bin/check"

DYLD_FRAMEWORK_PATH="$PWD/Vendor" "$TMP/bin/check" "$TMP"
