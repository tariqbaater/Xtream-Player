#!/bin/bash
# Builds XtreamPlayer.app with the Command Line Tools only (no Xcode),
# ad-hoc signs it, and launches it.
#
#   ./build.sh              build + launch
#   ./build.sh --no-launch  build only
set -euo pipefail
cd "$(dirname "$0")"

APP="build/XtreamPlayer.app"
BIN="$APP/Contents/MacOS/XtreamPlayer"
SDK="$(xcrun --show-sdk-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -parse-as-library -O \
    -swift-version 5 \
    -target arm64-apple-macos14.0 \
    -sdk "$SDK" \
    -framework SwiftUI -framework AppKit -framework AVKit -framework AVFoundation \
    Sources/*.swift \
    -o "$BIN"

cp Info.plist "$APP/Contents/Info.plist"

codesign --force --sign - --timestamp=none "$APP"

echo "Built: $APP"

if [ "${1:-}" != "--no-launch" ]; then
    open "$APP"
fi
