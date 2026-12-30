#!/bin/bash
# Builds build/<Name>.app with its Finder extension and helpers.
#   Scripts/build-app.sh [debug|release]
# Set SIGN_IDENTITY to a Developer ID to sign for distribution. Without it the app gets a plain
# ad-hoc signature that runs on this Mac only. macOS ties permissions to the signature, so it can
# ask for them again after a rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"

info() { sed -n "s/.*static let $1 = \"\(.*\)\"/\1/p" Sources/Registry/AppInfo.swift | head -1; }
NAME="$(info name)"; ID="$(info bundleID)"; SCHEME="$(info urlScheme)"; VERSION="$(info version)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
IDENTITY="${SIGN_IDENTITY:--}"

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"
APP="build/$NAME.app"
STAGE="build/stage/$NAME.app"
rm -rf build/stage; mkdir -p "$STAGE/Contents/"{MacOS,Resources,Helpers,PlugIns}
EXT="$STAGE/Contents/PlugIns/$NAME Finder.appex"
mkdir -p "$EXT/Contents/MacOS"

# swift build records the oldest macOS we support as the SDK too, and macOS then draws the app in that
# older style. This records the SDK it was really built with. The oldest supported macOS stays the same.
stamp() { vtool -set-build-version macos 15.0 "$(xcrun --show-sdk-version)" -replace -output "$2" "$1" 2> >(grep -v "code signature" >&2); }
stamp "$BIN/Pocketknife" "$STAGE/Contents/MacOS/$NAME"
stamp "$BIN/FinderExtension" "$EXT/Contents/MacOS/$NAME Finder"
stamp "$BIN/pocketknife-mcp" "$STAGE/Contents/Helpers/pocketknife-mcp"
# The notes for the debugger name every file by its full path, home folder included.
if [ "$CONFIG" = release ]; then strip -S "$STAGE/Contents/MacOS/$NAME" "$EXT/Contents/MacOS/$NAME Finder" "$STAGE/Contents/Helpers/pocketknife-mcp"; fi
chmod +x "$STAGE/Contents/Helpers/pocketknife-mcp" "$STAGE/Contents/MacOS/$NAME" "$EXT/Contents/MacOS/$NAME Finder"
cp -R Resources/. "$STAGE/Contents/Resources/"
if [ -x Vendor/ffmpeg/bin/ffprobe ]; then cp Vendor/ffmpeg/bin/* "$STAGE/Contents/Helpers/"; fi
if [ -x Vendor/blood/pkscan ]; then cp Vendor/blood/pkscan "$STAGE/Contents/Helpers/"; fi
if [ -x Vendor/upscaler/pkupscale ]; then mkdir "$STAGE/Contents/Resources/Upscaler"; cp Vendor/upscaler/{pkupscale,mlx.metallib,fast.safetensors} "$STAGE/Contents/Resources/Upscaler/"; fi
LIC="$STAGE/Contents/Resources/Licenses"; mkdir -p "$LIC"
cp LICENSE "$LIC/$NAME-MIT.txt"
for d in Vendor/ffmpeg/licenses Vendor/blood/licenses Vendor/upscaler/licenses; do if [ -d "$d" ]; then cp "$d"/* "$LIC/"; fi; done
if [ -f THIRD_PARTY.md ]; then cp THIRD_PARTY.md "$LIC/"; fi

fill() { sed -e "s/@NAME@/$NAME/g" -e "s/@ID@/$ID/g" -e "s/@SCHEME@/$SCHEME/g" -e "s/@VERSION@/$VERSION/g" -e "s/@BUILD@/$BUILD/g" "$1"; }
fill Config/App-Info.plist > "$STAGE/Contents/Info.plist"
fill Config/Finder-Info.plist > "$EXT/Contents/Info.plist"
plutil -lint -s "$STAGE/Contents/Info.plist" "$EXT/Contents/Info.plist"

sign() { # path identifier [entitlements]
  local args=(--force --sign "$IDENTITY" --identifier "$2")
  if [ -n "${3:-}" ]; then args+=(--entitlements "$3"); fi
  if [ "$IDENTITY" != "-" ]; then args+=(--options runtime --timestamp); fi
  codesign "${args[@]}" "$1"
}
for h in "$STAGE/Contents/Helpers/"*; do if [ -f "$h" ]; then sign "$h" "$ID.helper.$(basename "$h")"; fi; done
if [ -f "$STAGE/Contents/Resources/Upscaler/pkupscale" ]; then sign "$STAGE/Contents/Resources/Upscaler/pkupscale" "$ID.helper.pkupscale"; fi
sign "$EXT" "$ID.finder" Config/Finder.entitlements
sign "$STAGE" "$ID" Config/App.entitlements
codesign --verify --deep --strict "$STAGE"

rm -rf "$APP"; mv "$STAGE" "$APP"; rmdir build/stage
echo "Built $APP"
