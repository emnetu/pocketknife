#!/bin/bash
# Takes the README pictures again, off screen, on a made-up Mac. Needs Scripts/build-app.sh debug first.
set -euo pipefail
cd "$(dirname "$0")/.."
# A release build has no picture mode. It would open as the real app, on real files.
if ! grep -aq -- --shots build/Pocketknife.app/Contents/MacOS/Pocketknife; then echo "build/Pocketknife.app is a release build. Run Scripts/build-app.sh debug first." >&2; exit 1; fi
work="$PWD/build/ReadmePictures"; mac="$work/Mac"; samples="$work/samples"; ffmpeg=Vendor/ffmpeg/bin/ffmpeg
rm -rf "$work"; mkdir -p "$samples" "$work/raw" "$mac"/{Desktop,Downloads,Pictures,Movies,Documents,Music}
app="$work/Pocketknife.app"; cp -R build/Pocketknife.app "$app"   # A copy, so the app can be rebuilt meanwhile.
swiftc -O Scripts/readme-samples.swift -o "$work/draw"
"$work/draw" "$samples"
for n in 2041 2042; do sips -s format heic -s formatOptions 80 "$samples/IMG_$n.png" --out "$samples/IMG_$n.heic" >/dev/null; rm "$samples/IMG_$n.png"; done
film() { "$ffmpeg" -v error -y -loop 1 -i "$1" -t "$2" -r 25 -vf scale=1280:720 -c:v h264_videotoolbox -b:v 5M -pix_fmt yuv420p "$3"; }
hills="$samples/Hills at dusk.png"
cp "$hills" "$mac/Pictures/"
film "$hills" 4 "$mac/Desktop/Screen Recording 2026-12-29 at 17.20.03.mov"
cp "$samples/Lease 2026.pdf" "$mac/Downloads/"
(cd "$samples" && zip -q "$mac/Downloads/Holiday photos.zip" *.jpg)
film "$samples/slide.png" 6 "$mac/Downloads/Conference talk.mov"
sleep 1.2; cp "$samples/pass.png" "$mac/Desktop/Screenshot 2026-12-29 at 18.42.10.png"
mv "$samples/pass.png" "$samples/slide.png" "$samples/Lease 2026.pdf" "$work/"
take() { PK_FIXTURE="$mac" perl -e 'alarm 170; exec @ARGV' "$app/Contents/MacOS/Pocketknife" --shots "$work/raw" "$1"; }
for only in home category tool-single review done-redact editor rules organize settings-ai-on; do take "$only"; done
[ -s "$work/raw/settings-ai-on-light.png" ]
keep() { sips -Z 1500 "$work/raw/$1.png" --out "docs/pictures/$2.png" >/dev/null; }
keep home-light home; keep category-light images; keep tool-single-after-light convert; keep review-light clean-up; keep editor-dark recorder; keep done-redact-dark redact; keep rules-list-light rules; keep organize-plan-light organize; keep settings-ai-on-light ai
echo "Look at every picture in docs/pictures before you commit."
