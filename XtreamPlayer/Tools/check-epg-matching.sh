#!/bin/bash
# Regression guard: IPTV playlists append display resolution to channel names,
# but XMLTV feeds do not. A loaded guide is useless if `(720p)` / `(1080p)`
# stops the preview from matching its channel.
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat > "$TMP/main.swift" <<'EOF'
import Foundation

let now = Date()
let feed = EPGFeed(
    sourceURL: "https://example.test/guide.xml.gz",
    channels: [
        EPGChannel(id: "AlArabiyaEn.sa", name: "Al Arabiya English.sa", image: nil),
        EPGChannel(id: "CartoonNetworkAr.sa", name: "Cartoon Network Arabic.sa", image: nil),
        EPGChannel(id: "BBCWorldEn.sa", name: "BBC World English.sa", image: nil),
    ],
    programs: [
        EPGProgram(id: "live", channelID: "AlArabiyaEn.sa", title: "Live News",
                   subtitle: nil, summary: nil, category: nil, image: nil,
                   start: now.addingTimeInterval(-15 * 60),
                   end: now.addingTimeInterval(15 * 60)),
    ]
)
let guide = EPGGuide(feeds: [feed])

let cases: [(String, Bool)] = [
    ("Al Arabiya English (1080p)", true),
    ("Cartoon Network Arabic HD (720p)", true),
    ("BBC World (1080p)", true),
    ("00s Replay", false),
]

var failed = 0
for (title, expected) in cases {
    let matched = guide.channel(epgID: nil, title: title) != nil
    if matched != expected {
        failed += 1
        print("FAIL \(title): matched=\(matched), expected=\(expected)")
    }
}

if let channel = guide.channel(epgID: nil, title: "Al Arabiya English (1080p)") {
    let live = guide.programs(channelID: channel.id,
                              from: now.addingTimeInterval(-12 * 60 * 60),
                              to: now.addingTimeInterval(1))
        .first { $0.isLive(at: now) }
    if live?.title != "Live News" {
        failed += 1
        print("FAIL live programme for \(channel.id): \(live?.title ?? "none")")
    }
} else {
    failed += 1
    print("FAIL live programme: preview channel did not match")
}

if failed == 0 {
    print("PASS: playlist resolution suffixes do not hide the EPG schedule")
}
exit(Int32(failed))
EOF

swiftc -target arm64-apple-macos14.0 \
    Sources/Models/EPGModels.swift "$TMP/main.swift" -o "$TMP/bin/check"
"$TMP/bin/check"
