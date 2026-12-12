#!/usr/bin/env bash
# Usage: tests/smallsl/run_parity.sh <XM_GOLD_M5.csv>
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
cp "$HERE/parity.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/parity" "$T/main.swift" "$ROOT/tests/classic/BarData.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift" "$ROOT/Sources/SniperRules.swift" "$ROOT/Sources/SmallTrend.swift" \
  "$ROOT/Sources/BreakoutDonchian.swift" "$ROOT/Sources/ProStrategies.swift" "$ROOT/Sources/SetupLock.swift" "$ROOT/Sources/Confirmation.swift" "$ROOT/Sources/NewStrategies.swift" "$ROOT/Sources/BacktestEngine.swift" "$ROOT/Sources/WatchOnly.swift" "$ROOT/Sources/StructStrategies.swift" "$ROOT/Sources/GoldR.swift" "$ROOT/Sources/BacktestGate.swift" "$ROOT/Sources/AutoTimeframe.swift" "$ROOT/Sources/SmallSL.swift"
"$T/parity" "$@"
