#!/bin/bash
# Regression guard for the Series player header.
#
# Older resume rows stored the player's display subtitle ("Severance — S1 · E6")
# as the show title. Resuming rebuilt the label from that value, so every
# episode change appended another " — S1 · E7" to the line under the title.
# The player must keep the show title and episode label separate and heal the
# labels older rows already saved.
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat > "$TMP/main.swift" <<'EOF'
import Foundation

// Minimal stand-in for the AppState-owned type so Models.swift compiles
// without SwiftUI.
enum CatalogItem {
    enum Kind: String, Codable, Hashable, Sendable { case live, movie, series }
}

var failures = 0
func check(_ label: String, _ condition: Bool) {
    print("\(condition ? "PASS" : "FAIL"): \(label)")
    if !condition { failures += 1 }
}

check("a plain show title is unchanged", "Severance".showTitle == "Severance")
check(
    "one saved episode label is stripped",
    "Severance — S1 · E9".showTitle == "Severance"
)
check(
    "the Continue Watching prefix is stripped",
    "Up Next · Severance — S1 · E9".showTitle == "Severance"
)
check(
    "stacked episode labels collapse to the show",
    "Severance — S1 · E6 — S1 · E7 — S1 · E7 — S1 · E9".showTitle == "Severance"
)
check(
    "prefix and stacked labels both collapse",
    "Up Next · Severance — S1 · E6 — S1 · E7".showTitle == "Severance"
)
check(
    "a dash that is not an episode label is kept",
    "The Show — Part 2".showTitle == "The Show — Part 2"
)
check("a blank resume title has no show title", "   ".showTitle == nil)

if failures > 0 {
    print("\(failures) check(s) failed")
    exit(1)
}
EOF

swiftc -target arm64-apple-macos14.0 \
    Sources/Models/Models.swift "$TMP/main.swift" \
    -o "$TMP/bin/check"
"$TMP/bin/check"

failures=0
check() {
    local label="$1" pattern="$2" source="$3"
    if grep -Fq "$pattern" "$source"; then
        printf 'PASS: %s\n' "$label"
    else
        printf 'FAIL: %s\n' "$label"
        failures=$((failures + 1))
    fi
}
check_absent() {
    local label="$1" pattern="$2" source="$3"
    if grep -Fq "$pattern" "$source"; then
        printf 'FAIL: %s\n' "$label"
        failures=$((failures + 1))
    else
        printf 'PASS: %s\n' "$label"
    fi
}

APPSTATE="Sources/State/AppState.swift"
PLAYER="Sources/Views/Player/PlayerView+Episodes.swift"

check "resume resolves the show from the catalog, not the display subtitle" \
    'resolvedSeriesTitle(for: resolved.seriesID, fallback: resolved.subtitle)' "$APPSTATE"
check "resume rebuilds the header from the episode numbers" \
    'Self.seriesSubtitle(' "$APPSTATE"
check "episode stepping cleans a polluted series title" \
    'let showTitle = seriesTitle.showTitle' "$APPSTATE"
check_absent "the series title is never the whole display subtitle" \
    'seriesTitle: resolved.playerSubtitle' "$APPSTATE"
check_absent "episode labels are not appended to a raw series title" \
    'seriesTitle.isEmpty ? label : "\(seriesTitle) — \(label)"' "$APPSTATE"
check "up next labels use the cleaned show title" \
    'let series = item.seriesTitle?.showTitle ?? ""' "$PLAYER"

if [ "$failures" -gt 0 ]; then
    printf '%s header check(s) failed\n' "$failures"
    exit 1
fi
printf 'PASS: the series header shows the show and current episode once\n'
