#!/bin/bash
# Redraws Resources/AppIcon.icns from the app's own drawing code. Build the app first.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"; mkdir "$T/AppIcon.iconset"
build/Pocketknife.app/Contents/MacOS/Pocketknife --snapshots "$T"
for s in 16 32 128 256 512; do
  sips -z $s $s "$T/icon.png" --out "$T/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$T/icon.png" --out "$T/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
mkdir -p Resources
iconutil -c icns "$T/AppIcon.iconset" -o Resources/AppIcon.icns
echo "Screens and icon drawn in $T"
