#!/bin/bash
# Makes the download: a release build in a disk image, with its checksum.
#   Scripts/package.sh
# With SIGN_IDENTITY set to a Developer ID and NOTARY_PROFILE to a saved notarytool profile, it's also
# signed and notarized. Without them it still builds, but macOS blocks it on other people's Macs.
# The steps are in docs/releasing.md.
set -euo pipefail
cd "$(dirname "$0")/.."
info() { sed -n "s/.*static let $1 = \"\(.*\)\"/\1/p" Sources/Registry/AppInfo.swift | head -1; }
NAME="$(info name)"; VERSION="$(info version)"; APP="build/$NAME.app"; IMAGE="build/$NAME-$VERSION.dmg"

# A download without its helpers would quietly do less than it says.
for helper in Vendor/ffmpeg/bin/ffmpeg Vendor/ffmpeg/bin/ffprobe Vendor/blood/pkscan Vendor/upscaler/pkupscale; do
  [ -x "$helper" ] || { echo "Missing $helper. Run Scripts/build-ffmpeg.sh, Scripts/build-blood.sh and Scripts/build-upscaler.sh first."; exit 1; }
  if [ "$(strings "$helper" | grep -c "/Users/")" != 0 ]; then echo "$helper has a home folder's path inside. Build it again with its script in Scripts."; exit 1; fi
done
Scripts/build-app.sh release
if grep -aqr "$HOME" "$APP"; then echo "$APP has your home folder's path inside:"; grep -alr "$HOME" "$APP"; exit 1; fi

notarize() { xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait; }
if [ -n "${NOTARY_PROFILE:-}" ]; then
  [ -n "${SIGN_IDENTITY:-}" ] || { echo "Notarizing needs SIGN_IDENTITY too."; exit 1; }
  ditto -c -k --keepParent "$APP" "build/$NAME.zip"; notarize "build/$NAME.zip"; rm "build/$NAME.zip"
  xcrun stapler staple "$APP"
fi

ROOM="$(mktemp -d)"; trap 'rm -rf "$ROOM"' EXIT
ditto "$APP" "$ROOM/$NAME.app"; ln -s /Applications "$ROOM/Applications"
hdiutil create -quiet -volname "$NAME" -srcfolder "$ROOM" -format UDZO -ov "$IMAGE"
if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --force --sign "$SIGN_IDENTITY" --timestamp "$IMAGE"; fi
if [ -n "${NOTARY_PROFILE:-}" ]; then notarize "$IMAGE"; xcrun stapler staple "$IMAGE"; fi
(cd build && shasum -a 256 "$(basename "$IMAGE")" | tee "$(basename "$IMAGE").sha256")
[ -n "${NOTARY_PROFILE:-}" ] || echo "Not notarized: fine for this Mac, but not ready to share."
