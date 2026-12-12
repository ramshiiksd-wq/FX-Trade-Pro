#!/usr/bin/env bash
# Usage: tests/analyze/run_analyze_test.sh <XM_GOLD_M5.csv>   (swiftc + python3; no network, no broker / ntfy contact)
# 3.2.40: signals stay visible when a method's trading is off / held; morning setups on every timeframe; the chart's setup selector.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
cp "$HERE/main.swift" "$T/main.swift"
python3 "$HERE/make_shim.py" "$ROOT/Sources/XAUGoldProApp.swift" "$T/Shim.swift"
swiftc -O -swift-version 5 -o "$T/an" "$T/main.swift" "$T/Shim.swift" "$ROOT/tests/classic/BarData.swift" \
  $(ls "$ROOT"/Sources/*.swift | grep -E '/(AnalyzeStrategies|AnalyzeResultLog|AutoTimeframe|BacktestEngine|BacktestGate|BarGaps|BreakoutDonchian|ClassicRules|Confirmation|GoldMath|GoldR|LevelBounce|MorningLog|MorningTrade|NewStrategies|ProStrategies|SetupLock|SmallTrend|SniperRules|StructStrategies|WatchOnly)\.swift$')
"$T/an" "$1"
