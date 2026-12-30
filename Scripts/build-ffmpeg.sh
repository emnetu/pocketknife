#!/bin/bash
# Builds the FFmpeg helper that ships inside the app, from official source, as LGPL v2.1+.
# No GPL or nonfree component is enabled. Output: Vendor/ffmpeg/bin/{ffmpeg,ffprobe}
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
# FFmpeg writes the folder it was built in into the program, so this one says nothing about whose Mac it was.
WORK="${POCKETKNIFE_FFMPEG_WORK:-/private/tmp/pocketknife-ffmpeg}"
SRC="$ROOT/.build/ffmpeg/src"
PREFIX="$WORK/prefix"
OUT="$ROOT/Vendor/ffmpeg"
JOBS="$(sysctl -n hw.ncpu)"
export MACOSX_DEPLOYMENT_TARGET=15.0
export CFLAGS="-O2 -arch arm64 -mmacosx-version-min=15.0" LDFLAGS="-arch arm64 -mmacosx-version-min=15.0"

FFMPEG=9.0.3 LAME=3.100 WEBP=1.6.0 OPUS=1.5.2 VPX=1.16.0
mkdir -p "$SRC" "$PREFIX" "$OUT/bin"
SUMS="$ROOT/Scripts/ffmpeg-sources.sha256"

fetch() { # file url
  [ -f "$SRC/$1" ] || curl -fsSL --retry 3 -o "$SRC/$1" "$2"
  if [ "${POCKETKNIFE_RECORD_SUMS:-}" = 1 ]; then (cd "$SRC" && shasum -a 256 "$1" >> "$SUMS")
  else (cd "$SRC" && grep "  $1\$" "$SUMS" | shasum -a 256 -c -); fi
}
unpack() { rm -rf "$WORK/$2"; mkdir -p "$WORK/$2"; tar xf "$SRC/$1" -C "$WORK/$2" --strip-components 1; }

fetch "ffmpeg-$FFMPEG.tar.xz" "https://ffmpeg.org/releases/ffmpeg-$FFMPEG.tar.xz"
fetch "lame-$LAME.tar.gz" "https://downloads.sourceforge.net/project/lame/lame/$LAME/lame-$LAME.tar.gz"
fetch "libwebp-$WEBP.tar.gz" "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-$WEBP.tar.gz"
fetch "opus-$OPUS.tar.gz" "https://downloads.xiph.org/releases/opus/opus-$OPUS.tar.gz"
fetch "libvpx-$VPX.tar.gz" "https://github.com/webmproject/libvpx/archive/refs/tags/v$VPX.tar.gz"
[ "${1:-}" = "--fetch-only" ] && exit 0

build_lame() {
  unpack "lame-$LAME.tar.gz" lame; cd "$WORK/lame"
  sed -i '' '/lame_init_old/d' include/libmp3lame.sym
  ./configure --host=aarch64-apple-darwin --prefix="$PREFIX" --disable-shared --enable-static --disable-frontend --disable-decoder
  make -j"$JOBS" && make install
}
build_webp() {
  unpack "libwebp-$WEBP.tar.gz" webp; cd "$WORK/webp"
  ./configure --prefix="$PREFIX" --disable-shared --enable-static --enable-libwebpmux --disable-png --disable-jpeg --disable-tiff --disable-gif --disable-gl --disable-sdl --disable-wic
  make -j"$JOBS" && make install
}
build_opus() {
  unpack "opus-$OPUS.tar.gz" opus; cd "$WORK/opus"
  ./configure --prefix="$PREFIX" --disable-shared --enable-static --disable-doc --disable-extra-programs
  make -j"$JOBS" && make install
}
build_vpx() {
  unpack "libvpx-$VPX.tar.gz" vpx; cd "$WORK/vpx"
  env -u CFLAGS -u LDFLAGS ./configure --target=arm64-darwin24-gcc --prefix="$PREFIX" --disable-shared --enable-static --disable-examples --disable-tools --disable-docs --disable-unit-tests --enable-vp9-highbitdepth
  make -j"$JOBS" && make install
}
pids=()
if [ -z "${POCKETKNIFE_SKIP_LIBS:-}" ]; then
for lib in lame webp opus vpx; do ( "build_$lib" ) > "$WORK/$lib.log" 2>&1 & pids+=("$!:$lib"); done
for p in "${pids[@]}"; do wait "${p%%:*}" || { echo "failed: ${p##*:}"; tail -20 "$WORK/${p##*:}.log"; exit 1; }; done
fi

# FFmpeg asks pkg-config where the four libraries are. macOS doesn't have it, and the answer is always the folder above.
cat > "$WORK/pkg-config" <<'ASK'
#!/bin/bash
here="$(cd "$(dirname "$0")" && pwd)/prefix"
libs() { case "$1" in opus) echo -lopus -lm ;; vpx) echo -lvpx -lm ;; libwebp) echo -lwebp -lsharpyuv -lm ;; libwebpmux) echo -lwebpmux -lwebp -lsharpyuv -lm ;; esac; }
for a in "$@"; do a="${a%% *}"; case "$a" in
  --version) echo 1.0; exit ;;
  --exists|--cflags|--libs|--variable=includedir) want="$a" ;;
  opus|vpx|libwebp|libwebpmux) lib="$a" ;;
esac; done
[ -n "${lib:-}" ] && [ -f "$here/lib/pkgconfig/$lib.pc" ] || exit 1
case "${want:-}" in --cflags) echo "-I$here/include -I$here/include/opus" ;; --libs) echo "-L$here/lib $(libs "$lib")" ;; --variable*) echo "$here/include" ;; esac
ASK
chmod +x "$WORK/pkg-config"

unpack "ffmpeg-$FFMPEG.tar.xz" ffmpeg; cd "$WORK/ffmpeg"
./configure \
  --prefix="$WORK/install" --pkg-config="$WORK/pkg-config" \
  --extra-cflags="-I$PREFIX/include $CFLAGS" --extra-ldflags="-L$PREFIX/lib $LDFLAGS" --extra-libs=-liconv \
  --disable-autodetect --disable-shared --enable-static --disable-debug --disable-doc --disable-ffplay --disable-network \
  --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-bzlib --enable-iconv \
  --enable-libmp3lame --enable-libwebp --enable-libopus --enable-libvpx > "$WORK/ffmpeg-configure.log" 2>&1 || { tail -20 "$WORK/ffmpeg-configure.log"; exit 1; }
grep -E "^License" "$WORK/ffmpeg-configure.log"
make -j"$JOBS" > "$WORK/ffmpeg.log" 2>&1 || { tail -30 "$WORK/ffmpeg.log"; exit 1; }
make install >> "$WORK/ffmpeg.log" 2>&1
strip -x "$WORK/install/bin/ffmpeg" "$WORK/install/bin/ffprobe" -o /dev/null 2>/dev/null || true
cp "$WORK/install/bin/ffmpeg" "$WORK/install/bin/ffprobe" "$OUT/bin/"
strip "$OUT/bin/ffmpeg" "$OUT/bin/ffprobe"
mkdir -p "$OUT/licenses"
cp "$WORK/ffmpeg/COPYING.LGPLv2.1" "$OUT/licenses/FFmpeg-LGPLv2.1.txt"
cp "$WORK/lame/COPYING" "$OUT/licenses/LAME-LGPL.txt"
cp "$WORK/webp/COPYING" "$OUT/licenses/libwebp-BSD.txt"
cp "$WORK/opus/COPYING" "$OUT/licenses/opus-BSD.txt"
cp "$WORK/vpx/LICENSE" "$OUT/licenses/libvpx-BSD.txt"
ls -la "$OUT/bin"
