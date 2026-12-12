#!/usr/bin/env bash
# Usage: tests/picks/run_picks_test.sh <XM_GOLD_M5.csv>   (needs swiftc + python3 + numpy)
# 4.0.0 Backtest Picks: Swift NewStrategies.evaluate vs an independent numpy reference (tests/picks/ref.py) on the same candles.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
cp "$HERE/main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/picks" "$T/main.swift" "$ROOT/tests/classic/BarData.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift" "$ROOT/Sources/SniperRules.swift" "$ROOT/Sources/SmallTrend.swift" \
  "$ROOT/Sources/BreakoutDonchian.swift" "$ROOT/Sources/ProStrategies.swift" "$ROOT/Sources/SetupLock.swift" "$ROOT/Sources/Confirmation.swift" \
  "$ROOT/Sources/NewStrategies.swift" "$ROOT/Sources/BacktestEngine.swift" "$ROOT/Sources/WatchOnly.swift" "$ROOT/Sources/StructStrategies.swift" "$ROOT/Sources/GoldR.swift"
"$T/picks" "$1" "$T"
python3 "$HERE/ref.py" "$T"
