#!/bin/bash
# Builds once, then runs the test suites side by side.
set -uo pipefail
cd "$(dirname "$0")/.."
swift build --build-tests 2>&1 | grep -E "error|Build complete" | sort -u
[ "${PIPESTATUS[0]}" -eq 0 ] || exit 1
BUNDLE="$(swift build --show-bin-path)/PocketknifePackageTests.xctest"
RUN="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper"
PLATFORM="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer"
export DYLD_FRAMEWORK_PATH="$PLATFORM/Library/Frameworks" DYLD_LIBRARY_PATH="$PLATFORM/usr/lib"
LOGS="$(mktemp -d)"; pids=(); suites=(RegistryTests CoreTests MediaToolTests PictureToolTests DocumentToolTests)
for s in "${suites[@]}"; do
  skip=(); [ "$s" = CoreTests ] && skip=(--skip ToolTests)
  "$RUN" --test-bundle-path "$BUNDLE/Contents/MacOS/PocketknifePackageTests" --filter "$s" ${skip[@]+"${skip[@]}"} "$BUNDLE/Contents/MacOS/PocketknifePackageTests" --testing-library swift-testing > "$LOGS/$s" 2>&1 & pids+=($!)
done
failed=0
for i in "${!pids[@]}"; do
  wait "${pids[$i]}" || failed=1
  grep -E "✘|LIVE|recorded an issue|Test run|rror:" "$LOGS/${suites[$i]}" || { echo "${suites[$i]}: no result"; tail -5 "$LOGS/${suites[$i]}"; failed=1; }
done
exit $failed
