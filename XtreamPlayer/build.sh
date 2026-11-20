#!/bin/bash
# Builds XtreamPlayer.app with the Command Line Tools only (no Xcode),
# ad-hoc signs it, and launches it.
#
#   ./build.sh              build + launch
#   ./build.sh --no-launch  build only
#
# Playback uses AVFoundation for HLS/MP4 and the bundled VLCKit framework for
# MKV/MPEG-TS and everything else IPTV panels serve.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/XtreamPlayer.app"
BIN="$APP/Contents/MacOS/XtreamPlayer"
SDK="$(xcrun --show-sdk-path)"
FRAMEWORK="Vendor/VLCKit.framework"

if [ ! -d "$FRAMEWORK" ]; then
    echo "Missing $FRAMEWORK" >&2
    echo "Download VLCKit-3.7.3 from https://download.videolan.org/pub/cocoapods/prod/" >&2
    echo "and place its VLCKit.framework in Vendor/ — see README, 'VLCKit (required)'." >&2
    exit 1
fi

# Quit a running copy first: `open` would only re-activate it, and it would keep
# running from the bundle this script is about to delete. That copy then loses
# its embedded VLCKit and can't open MKV/TS streams until it is restarted.
pkill -f "XtreamPlayer.app/Contents/MacOS/XtreamPlayer" 2>/dev/null || true

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

swiftc -parse-as-library -O \
    -swift-version 5 \
    -target arm64-apple-macos14.0 \
    -sdk "$SDK" \
    -F Vendor -framework VLCKit \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -framework SwiftUI -framework AppKit -framework AVKit -framework AVFoundation \
    -framework WebKit \
    Sources/*.swift \
    -o "$BIN"

cp Info.plist "$APP/Contents/Info.plist"

# Embed and sign the playback engine before the app itself.
ditto "$FRAMEWORK" "$APP/Contents/Frameworks/VLCKit.framework"
codesign --force --sign - --timestamp=none "$APP/Contents/Frameworks/VLCKit.framework"

codesign --force --sign - --timestamp=none "$APP"

echo "Built: $APP"

if [ "${1:-}" != "--no-launch" ]; then
    open "$APP"
fi
