#!/bin/bash
# Builds everything from a fresh copy: the helpers that aren't there yet, then build/Pocketknife.app.
# Pocketknife.xcodeproj runs this too. Nothing is needed beyond Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -x Vendor/ffmpeg/bin/ffprobe ] || Scripts/build-ffmpeg.sh
[ -x Vendor/upscaler/pkupscale ] || Scripts/build-upscaler.sh
Scripts/build-app.sh release
