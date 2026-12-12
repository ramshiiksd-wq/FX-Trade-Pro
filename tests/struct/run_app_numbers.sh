#!/usr/bin/env bash
# Usage: tests/struct/run_app_numbers.sh <XM_GOLD_M5.csv>   in-app Backtest-tab numbers of the 5 structure / trend strategies
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
cp "$HERE/app_main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/sa" "$T/main.swift" "$ROOT/tests/classic/BarData.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift" "$ROOT/Sources/SniperRules.swift" "$ROOT/Sources/SmallTrend.swift" \
  "$ROOT/Sources/BreakoutDonchian.swift" "$ROOT/Sources/ProStrategies.swift" "$ROOT/Sources/SetupLock.swift" "$ROOT/Sources/Confirmation.swift" \
  "$ROOT/Sources/NewStrategies.swift" "$ROOT/Sources/BacktestEngine.swift" "$ROOT/Sources/WatchOnly.swift" "$ROOT/Sources/BacktestHistory.swift" "$ROOT/Sources/StructStrategies.swift" "$ROOT/Sources/GoldR.swift"
"$T/sa" "$@"
