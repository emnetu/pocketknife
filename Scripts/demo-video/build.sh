#!/bin/bash
# Builds the film maker into $DEMO, the folder that also holds takes/. Then: DEMO=… $DEMO/demo
set -e; cd "$(dirname "$0")"; D="${DEMO:-$(git rev-parse --show-toplevel)/build/demo-video}"; mkdir -p "$D"; swiftc -O -swift-version 5 Engine.swift Cut.swift main.swift -o "$D/demo" 2>&1 | grep -E "error:" || true
