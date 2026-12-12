#!/usr/bin/env bash
# Usage: tests/backtest/run_history_test.sh <XM_GOLD_M5.csv> <seed.bin>
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
cp "$HERE/history_main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/hist" "$T/main.swift" "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift" \
  "$ROOT/Sources/SniperRules.swift" "$ROOT/Sources/SmallTrend.swift" "$ROOT/Sources/BreakoutDonchian.swift" "$ROOT/Sources/ProStrategies.swift" \
  "$ROOT/Sources/SetupLock.swift" "$ROOT/Sources/Confirmation.swift" "$ROOT/Sources/NewStrategies.swift" "$ROOT/Sources/BacktestEngine.swift" "$ROOT/Sources/WatchOnly.swift" "$ROOT/Sources/StructStrategies.swift" "$ROOT/Sources/GoldR.swift" "$ROOT/Sources/BacktestHistory.swift" "$ROOT/Sources/BacktestGate.swift"
"$T/hist" "$1" "$2"
