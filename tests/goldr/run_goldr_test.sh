#!/usr/bin/env bash
# Usage: tests/goldr/run_goldr_test.sh <XM_GOLD_M5.csv>   (swiftc + python3; no network, no broker / ntfy contact)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
cp "$HERE/main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/gr" "$T/main.swift" "$ROOT/tests/classic/BarData.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift" "$ROOT/Sources/SniperRules.swift" "$ROOT/Sources/SmallTrend.swift" \
  "$ROOT/Sources/BreakoutDonchian.swift" "$ROOT/Sources/ProStrategies.swift" "$ROOT/Sources/SetupLock.swift" "$ROOT/Sources/Confirmation.swift" \
  "$ROOT/Sources/NewStrategies.swift" "$ROOT/Sources/BacktestEngine.swift" "$ROOT/Sources/WatchOnly.swift" "$ROOT/Sources/StructStrategies.swift" "$ROOT/Sources/GoldR.swift"
"$T/gr" "$1" "$T"
python3 "$HERE/ref.py" "$T"
