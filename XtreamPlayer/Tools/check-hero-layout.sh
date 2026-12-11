#!/bin/bash
# Regression guard for the For You hero layout.
#
# A portrait series poster has a huge intrinsic size. With an unbounded
# `maxHeight: .infinity` frame it grew the ZStack and pushed the title and
# buttons below `.clipped()`, so the Series hero looked empty. Every hero
# layer must be pinned to the size the GeometryReader actually measures.
set -euo pipefail
cd "$(dirname "$0")/.."

SOURCE="Sources/Views/Browser/ForYouHero.swift"
failures=0

check() {
    local label="$1" pattern="$2"
    if grep -Fq "$pattern" "$SOURCE"; then
        print_result PASS "$label"
    else
        print_result FAIL "$label"
        failures=$((failures + 1))
    fi
}

check_absent() {
    local label="$1" pattern="$2"
    if grep -Fq "$pattern" "$SOURCE"; then
        print_result FAIL "$label"
        failures=$((failures + 1))
    else
        print_result PASS "$label"
    fi
}

print_result() {
    printf '%s: %s\n' "$1" "$2"
}

check "hero measures its own frame" 'GeometryReader { geo in'
check "backdrop is pinned to the measured size" \
    'backdrop(for: item, details: details)
                            .frame(width: geo.size.width, height: geo.size.height)'
check "scrims are pinned to the measured size" \
    'scrims
                            .frame(width: geo.size.width, height: geo.size.height)'
check "copy is bottom-pinned inside the measured frame" 'alignment: .bottomLeading'
check "page dots sit at the bottom of the measured frame" 'alignment: .bottom'
check "hero keeps four lines of summary plus controls" '.frame(height: 600)'
# Behaviour, not a magic number: the copy must clear the dots row (24 pt
# control + 10 pt bottom padding) and the row spacing below the hero.
bottom_padding="$(grep -F '.padding(.bottom,' "$SOURCE" | head -1 | tr -cd '0-9')"
if [ -n "$bottom_padding" ] && [ "$bottom_padding" -ge 56 ]; then
    print_result PASS "copy clears the dots and pause control (${bottom_padding}pt)"
else
    print_result FAIL "copy clears the dots and pause control (found: ${bottom_padding:-none})"
    failures=$((failures + 1))
fi
check "chevrons are inset from the edges" '.padding(.horizontal, 24)'
check_absent "no unbounded backdrop frame can push the copy out" \
    '.frame(maxWidth: .infinity, maxHeight: .infinity)'

if [ "$failures" -gt 0 ]; then
    printf '%s layout check(s) failed\n' "$failures"
    exit 1
fi
printf 'PASS: hero layers stay inside the frame and copy is not clipped\n'
