#!/bin/bash
# Regression guard for the For You carousel: chevron navigation must wrap and
# page-dot jumps must clamp even when the shortlist is empty or rebuilt.
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat > "$TMP/main.swift" <<'EOF'
import Foundation

var failures = 0
func check(_ label: String, _ condition: Bool) {
    print("\(condition ? "PASS" : "FAIL"): \(label)")
    if !condition { failures += 1 }
}

check("next from the last slide wraps to the first",
      HeroPagerMath.wrappedIndex(from: 7, delta: 1, count: 8) == 0)
check("previous from the first slide wraps to the last",
      HeroPagerMath.wrappedIndex(from: 0, delta: -1, count: 8) == 7)
check("a jump past the last slide wraps",
      HeroPagerMath.wrappedIndex(from: 6, delta: 3, count: 8) == 1)
check("a jump before the first slide wraps",
      HeroPagerMath.wrappedIndex(from: 1, delta: -4, count: 8) == 5)
check("an empty shortlist stays on slide zero",
      HeroPagerMath.wrappedIndex(from: 3, delta: 1, count: 0) == 0)
check("a single-slide shortlist never moves",
      HeroPagerMath.wrappedIndex(from: 0, delta: 1, count: 1) == 0)
check("out-of-range page dots clamp to the last slide",
      HeroPagerMath.clampedIndex(99, count: 8) == 7)
check("negative page dots clamp to the first slide",
      HeroPagerMath.clampedIndex(-2, count: 8) == 0)

if failures > 0 {
    print("\(failures) check(s) failed")
    exit(1)
}
print("PASS: For You carousel wraps and clamps every navigation")
EOF

swiftc -target arm64-apple-macos14.0 \
    -sdk "$(xcrun --show-sdk-path)" \
    Sources/Views/Browser/HeroPager.swift "$TMP/main.swift" \
    -o "$TMP/bin/check"
"$TMP/bin/check"
