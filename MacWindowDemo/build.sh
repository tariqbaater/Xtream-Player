#!/bin/bash
# Builds MacWindowDemo.app with the Command Line Tools (no Xcode required),
# ad-hoc signs it, and launches it.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/MacWindowDemo.app"
SDK="$(xcrun --show-sdk-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -parse-as-library -O \
    -target arm64-apple-macos14.0 \
    -sdk "$SDK" \
    -framework SwiftUI -framework AppKit \
    Sources/App.swift Sources/ContentView.swift \
    -o "$APP/Contents/MacOS/MacWindowDemo"

cp Info.plist "$APP/Contents/Info.plist"

codesign --force --sign - --timestamp=none "$APP"

echo "Built: $APP"
open "$APP"
