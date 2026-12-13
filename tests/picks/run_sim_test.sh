#!/usr/bin/env bash
# Usage: tests/picks/run_sim_test.sh <XM_GOLD_M5.csv> [days]   (needs swiftc + python3 + numpy)
# 4.4.1: the app's own backtest of the Backtest Picks (trades, card numbers, trading-hours filter) vs an independent Python replica.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
cp "$HERE/sim_main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/picksim" "$T/main.swift" "$ROOT/tests/classic/BarData.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift" "$ROOT/Sources/SniperRules.swift" "$ROOT/Sources/SmallTrend.swift" \
  "$ROOT/Sources/BreakoutDonchian.swift" "$ROOT/Sources/ProStrategies.swift" "$ROOT/Sources/SetupLock.swift" "$ROOT/Sources/Confirmation.swift" \
  "$ROOT/Sources/NewStrategies.swift" "$ROOT/Sources/BacktestEngine.swift" "$ROOT/Sources/WatchOnly.swift" "$ROOT/Sources/StructStrategies.swift" "$ROOT/Sources/GoldR.swift"
DAYS="${2:-365}"
"$T/picksim" "$1" "$T" "$DAYS"
python3 "$HERE/sim_ref.py" "$1" compare "$T" "$DAYS"
