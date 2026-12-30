#!/bin/bash
# Checks, tests and builds the Blood disk helper into Vendor/blood/pkscan.
# Needs Blood 0.0.26: https://blood-lang.org
set -euo pipefail
cd "$(dirname "$0")/../Blood"
BLOOD="${BLOOD:-$(command -v blood || echo "$HOME/.blood/bin/blood")}"
[ -x "$BLOOD" ] || { echo "Blood isn't installed. The app still works: it falls back to its Swift scanner."; exit 0; }
"$BLOOD" check
"$BLOOD" test
mkdir -p ../Vendor/blood/licenses
"$BLOOD" build pkscan.main -o ../Vendor/blood/pkscan
ROOT="$(cd "$(dirname "$BLOOD")" && pwd)/../default"
if [ -f "$ROOT/LICENSE" ]; then cp "$ROOT/LICENSE" ../Vendor/blood/licenses/Blood-MIT.txt; fi
