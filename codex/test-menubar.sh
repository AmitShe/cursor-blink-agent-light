#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
CLI="$ROOT/bin/blink-status"
if [ ! -f "$CLI" ]; then CLI="$ROOT/../bin/blink-status"; fi
for TEST in ControlTests VirtualTests EfficiencyTests ToastTests; do
  /usr/bin/xcrun swiftc -swift-version 5 -warnings-as-errors \
    -module-cache-path "$BUILD/cache" \
    "$ROOT/menubar/CodexMonitor.swift" "$ROOT/menubar/LampControl.swift" "$ROOT/menubar/NativeBlinkReader.swift" "$ROOT/menubar/LampUpdates.swift" "$ROOT/menubar/StatusToasts.swift" \
    "$ROOT/menubar/tests/$TEST.swift" -lsqlite3 -framework IOKit -o "$BUILD/$TEST"
  "$BUILD/$TEST" "$CLI"
done
