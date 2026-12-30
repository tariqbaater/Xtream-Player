#!/bin/bash
# Builds XtreamPlayer.app with the Command Line Tools only (no Xcode),
# ad-hoc signs it, wraps it in a drag-to-Applications DMG and launches it.
#
#   ./build.sh              build + launch
#   ./build.sh --no-launch  build only
#
# Outputs:
#   build/XtreamPlayer.app   the bundle
#   build/XtreamPlayer.dmg   installer (app + Applications shortcut)
#
# Playback uses the bundled VLCKit framework for every stream, so the app's
# transport (episode stepping, skip, mute, full screen) is always the one shown.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/XtreamPlayer.app"
BIN="$APP/Contents/MacOS/XtreamPlayer"
DMG="build/XtreamPlayer.dmg"
# Pin the 26.5 SDK when present. The 27.3 SDK declares @State/@FocusState as
# SwiftUIMacros plugin macros, and the Command Line Tools toolchain ships no
# libSwiftUIMacros.dylib plugin, so builds against it fail. Fall back to the
# default SDK on machines with a full Xcode toolchain.
SDK="$(xcrun --sdk macosx26.5 --show-sdk-path 2>/dev/null || xcrun --show-sdk-path)"
FRAMEWORK="Vendor/VLCKit.framework"
ICON="Assets/AppIcon.png"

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

# Collect sources across domain folders.
SOURCES=()
while IFS= read -r -d '' file; do
    SOURCES+=("$file")
done < <(find Sources -type f -name '*.swift' -print0 | sort -z)

swiftc -parse-as-library -O \
    -swift-version 5 \
    -target arm64-apple-macos14.0 \
    -sdk "$SDK" \
    -F Vendor -framework VLCKit \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -framework SwiftUI -framework AppKit -framework AVKit -framework AVFoundation \
    -framework WebKit -lz \
    "${SOURCES[@]}" \
    -o "$BIN"

cp Info.plist "$APP/Contents/Info.plist"

# App icon. The 1024 px source is committed; render it again only if missing.
# sips and iconutil ship with macOS, so this needs no extra tooling.
if [ ! -f "$ICON" ]; then
    echo "Rendering $ICON"
    swift Tools/make-icon.swift "$ICON"
fi

ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for spec in 16:16x16 32:16x16@2x 32:32x32 64:32x32@2x \
            128:128x128 256:128x128@2x 256:256x256 512:256x256@2x \
            512:512x512 1024:512x512@2x; do
    pixels="${spec%%:*}"
    name="${spec#*:}"
    sips -z "$pixels" "$pixels" "$ICON" --out "$ICONSET/icon_${name}.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# Embed and sign the playback engine before the app itself.
ditto "$FRAMEWORK" "$APP/Contents/Frameworks/VLCKit.framework"

# Normalize the embedded VLCKit copy to a standard versioned layout. The
# Vendor copy is a flat+versioned hybrid (root binary/headers plus
# Versions/A and a copied Versions/Current dir), which codesign 27.x
# rejects as ambiguous. Runtime loading only needs Versions/A.
VLCKIT_EMBEDDED="$APP/Contents/Frameworks/VLCKit.framework"
rm -f "$VLCKIT_EMBEDDED/VLCKit"
rm -rf "$VLCKIT_EMBEDDED/Headers" "$VLCKIT_EMBEDDED/Modules" \
    "$VLCKIT_EMBEDDED/PrivateHeaders" "$VLCKIT_EMBEDDED/Resources" \
    "$VLCKIT_EMBEDDED/Versions/Current"
ln -s A "$VLCKIT_EMBEDDED/Versions/Current"

# Ad-hoc signing gives every build a new identity, so macOS treats it as a
# different app and asks for the login password whenever the Keychain items
# saved by the previous build are read. A stable Apple Development identity
# keeps the app's designated requirement the same across rebuilds. Override
# with CODESIGN_IDENTITY, or fall back to ad-hoc when no certificate exists.
SIGN_IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)}"
if [ -z "$SIGN_IDENTITY" ]; then
    SIGN_IDENTITY="-"
    echo "No Apple Development identity found; signing ad-hoc."
    echo "Keychain may ask for your login password after each rebuild."
fi

codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP/Contents/Frameworks/VLCKit.framework"

codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"

echo "Built: $APP"

# Drag-to-Applications disk image. The symlink is what makes the mounted image
# an installer rather than a folder with an app in it.
rm -rf "build/dmg" "$DMG"
mkdir -p "build/dmg"
ditto "$APP" "build/dmg/XtreamPlayer.app"
ln -s /Applications "build/dmg/Applications"
hdiutil create -quiet -volname "Xtream Player" \
    -srcfolder "build/dmg" -ov -format UDZO "$DMG"
rm -rf "build/dmg"

echo "Built: $DMG"

if [ "${1:-}" != "--no-launch" ]; then
    open "$APP"
fi
