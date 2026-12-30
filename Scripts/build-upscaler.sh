#!/bin/bash
# Builds the upscaling helper and fetches the two files that ship with it: the bundled Fast model, and
# MLX's compiled GPU programs, cut from 153 MB down to the 2 MB the helper uses.
# Output: Vendor/upscaler/{pkupscale,mlx.metallib,fast.safetensors}
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD" SRC="$PWD/.build/upscaler" OUT="$PWD/Vendor/upscaler"
SUMS="$ROOT/Scripts/upscaler-sources.sha256"
mkdir -p "$SRC" "$OUT/licenses"

fetch() { # file url
  [ -f "$SRC/$1" ] || { curl -fsSL --retry 3 -o "$SRC/$1.part" "$2"; mv "$SRC/$1.part" "$SRC/$1"; }
  (cd "$SRC" && grep "  $1\$" "$SUMS" | shasum -a 256 -c -) || { rm -f "$SRC/$1"; exit 1; }
}
# The same MLX version that mlx-swift 0.33.1 is built from. It is Apple's own build, from PyPI.
fetch mlx_metal-0.32.5-py3-none-macosx_15_0_arm64.whl https://files.pythonhosted.org/packages/28/1a/7c90ef75e831b9cc8ce01b8461d04b05ce9579318c77723131e1097ddfc6/mlx_metal-0.32.5-py3-none-macosx_15_0_arm64.whl
fetch 4xNomosWebPhoto_RealPLKSR.safetensors https://huggingface.co/Phips/4xNomosWebPhoto_RealPLKSR/resolve/49d5da19489e645e870eb076ea84815471f27ef4/4xNomosWebPhoto_RealPLKSR.safetensors
[ "${1:-}" = "--fetch-only" ] && exit 0

unzip -p "$SRC/mlx_metal-0.32.5-py3-none-macosx_15_0_arm64.whl" mlx/lib/mlx.metallib > "$SRC/mlx.metallib"
python3 -I Scripts/slim-metallib.py "$SRC/mlx.metallib" "$OUT/mlx.metallib"
rm "$SRC/mlx.metallib"
cp "$SRC/4xNomosWebPhoto_RealPLKSR.safetensors" "$OUT/fast.safetensors"

# SwiftPM's older build system: the newer one compiles MLX's Metal files too, which needs a separate download from Apple.
cd Upscaler
# Without the maps, MLX's own error messages carry the path of the folder it was built in, and so whose Mac it was.
map="$ROOT=."
build=(swift build -Xcc "-ffile-prefix-map=$map" -Xcxx "-ffile-prefix-map=$map" -Xswiftc -file-prefix-map -Xswiftc "$map" -c release --build-system native -j "${POCKETKNIFE_JOBS:-$(sysctl -n hw.perflevel0.logicalcpu)}")
"${build[@]}"
cp "$("${build[@]}" --show-bin-path)/pkupscale" "$OUT/pkupscale"
strip -x "$OUT/pkupscale"
cp -f .build/checkouts/mlx-swift/LICENSE "$OUT/licenses/mlx-swift-MIT.txt"
cp -f .build/checkouts/swift-numerics/LICENSE.txt "$OUT/licenses/swift-numerics-Apache-2.0.txt"
cp -f .build/checkouts/mlx-swift/Source/Cmlx/mlx/LICENSE "$OUT/licenses/mlx-MIT.txt"
cp -f .build/checkouts/mlx-swift/Source/Cmlx/mlx-c/LICENSE "$OUT/licenses/mlx-c-MIT.txt"
cp -f .build/checkouts/mlx-swift/Source/Cmlx/fmt/LICENSE "$OUT/licenses/fmt-MIT.txt"
cp -f .build/checkouts/mlx-swift/Source/Cmlx/json/LICENSE.MIT "$OUT/licenses/nlohmann-json-MIT.txt"
cp -f .build/checkouts/mlx-swift/Source/Cmlx/metal-cpp/LICENSE.txt "$OUT/licenses/metal-cpp-Apache-2.0.txt"
cp -f "$ROOT/Upscaler/licenses/"*.txt "$OUT/licenses/"
ls -la "$OUT"
