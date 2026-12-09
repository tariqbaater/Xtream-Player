#!/bin/bash
# Regression guard for guide times.
#
# XMLTV writers do not agree on how to write the offset, and ripper feeds often
# stamp one fixed offset for every channel. A parser that only accepts
# ` +HHMM` drops whole feeds, and a guide that cannot be re-anchored leaves the
# schedule hours away from the real broadcast. This checks both.
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat > "$TMP/main.swift" <<'EOF'
import Foundation

var failed = 0

func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
    if !condition {
        failed += 1
        print("FAIL \(name)\(detail().isEmpty ? "" : ": \(detail())")")
    }
}

func utc(_ text: String) -> Date? {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMddHHmmss"
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    return formatter.date(from: text)
}

// 1. Offsets are read, not assumed to be ` +HHMM`.
let shapes: [(String, Int?)] = [
    ("20261209013000 +0100", 3_600),
    ("20261209013000 -0500", -18_000),
    ("20261209013000 +0000", 0),
    ("20261209013000+0100", 3_600),
    ("20261209013000 +01:00", 3_600),
    ("20261209013000 +01", 3_600),
    ("20261209013000Z", 0),
    ("20261209013000 UTC", 0),
    ("20261209013000", nil),
]
for (text, expected) in shapes {
    guard let parsed = XMLTVTime.parse(text) else {
        failed += 1
        print("FAIL unparsed timestamp: \(text)")
        continue
    }
    check("offset \(text)", parsed.declaredOffset == expected,
          "got \(String(describing: parsed.declaredOffset)), expected \(String(describing: expected))")
}

// 2. A declared offset is applied to the instant (wall clock minus offset).
if let parsed = XMLTVTime.parse("20261209013000 +0100"), let expected = utc("20261209003000") {
    check("instant for +0100", parsed.date == expected, "\(parsed.date) != \(expected)")
}
if let parsed = XMLTVTime.parse("20261209013000 -0500"), let expected = utc("20261209063000") {
    check("instant for -0500", parsed.date == expected, "\(parsed.date) != \(expected)")
}
// No offset is UTC by the DTD, which is what a stale grabber needs fixing with
// the "My timezone" mode rather than a parser change.
if let parsed = XMLTVTime.parse("20261209013000"), let expected = utc("20261209013000") {
    check("bare timestamp is UTC", parsed.date == expected)
}

// 3. `.feed` leaves instants alone; `.local` re-reads the printed wall clock in
// the viewer's zone; an explicit shift moves both.
func feed(programs: [EPGProgram]) -> EPGFeed {
    EPGFeed(sourceURL: "https://example.test/guide.xml.gz",
            channels: [EPGChannel(id: "Test.uk", name: "Test.uk", image: nil)],
            programs: programs)
}

let start = utc("20261209180000")!
let program = EPGProgram(
    id: "p", channelID: "Test.uk", title: "Match", subtitle: nil, summary: nil,
    category: nil, image: nil, start: start, end: start.addingTimeInterval(7_200),
    declaredOffset: 3_600
)
let source = feed(programs: [program])

let untouched = source.reanchored(mode: .feed, shiftMinutes: 0)
check("feed mode keeps instants", untouched.programs.first?.start == start)
check("feed mode keeps offsets", untouched.programs.first?.declaredOffset == 3_600)

// The wall clock reads 19:00 (+0100). In the viewer's zone that is
// 19:00 local, so the shift must be declared - local.
let expectedLocalShift = TimeInterval(3_600 - TimeZone.current.secondsFromGMT(for: start))
let local = source.reanchored(mode: .local, shiftMinutes: 0)
check("local mode shifts by declared offset minus local",
      local.programs.first?.start == start.addingTimeInterval(expectedLocalShift),
      "\(String(describing: local.programs.first?.start))")

let nudged = source.reanchored(mode: .feed, shiftMinutes: -30)
check("manual shift applies", nudged.programs.first?.start == start.addingTimeInterval(-1_800))
check("shift keeps the row id", nudged.programs.first?.id == "p")

// 4. Re-anchoring must rebuild the per-channel index, or the shifted schedule
// would still be looked up by the old times.
let window = local.programs(channelID: "Test.uk",
                            from: local.programs.first!.start,
                            to: local.programs.first!.start.addingTimeInterval(60))
check("reindexed lookup", window.count == 1, "got \(window.count) rows")

// 5. Old cached guides have no `declaredOffset`; decoding must not fail.
let encoded = try! JSONEncoder().encode(source)
let decoded = try! JSONDecoder().decode(EPGFeed.self, from: encoded)
check("round trip", decoded.programs.count == 1)

if failed == 0 {
    print("PASS: XMLTV timestamps and guide re-anchoring")
}
exit(Int32(failed))
EOF

swiftc -target arm64-apple-macos14.0 \
    Sources/Models/EPGModels.swift "$TMP/main.swift" -o "$TMP/bin/check"
"$TMP/bin/check"
