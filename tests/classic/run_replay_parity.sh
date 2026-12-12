#!/usr/bin/env bash
# Swift backtest replay (Sources/BacktestEngine.swift + ClassicRules) vs the independent Python reference
# (tests/classic/classic_ref.py) for Normal / Bounce / Scalping on 5M / 15M / 30M. Requires 0 differing trades.
# Usage: tests/classic/run_replay_parity.sh <XM_GOLD_M5.csv> [days]
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"; DAYS="${2:-30}"
cp "$ROOT/tests/backtest/main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/bt" "$T/main.swift" "$HERE/BarData.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift" "$ROOT/Sources/SniperRules.swift" "$ROOT/Sources/SmallTrend.swift" \
  "$ROOT/Sources/BreakoutDonchian.swift" "$ROOT/Sources/ProStrategies.swift" "$ROOT/Sources/SetupLock.swift" "$ROOT/Sources/Confirmation.swift" "$ROOT/Sources/NewStrategies.swift" "$ROOT/Sources/BacktestEngine.swift" "$ROOT/Sources/WatchOnly.swift" "$ROOT/Sources/StructStrategies.swift" "$ROOT/Sources/GoldR.swift"
fail=0; total=0
for kind in normal bounce scalp; do
  for tf in 5 15 30; do
    "$T/bt" "$1" dump "$kind" "$tf" "$DAYS" | grep -v '^XM M5' > "$T/swift_${kind}_${tf}.txt" &
    python3 "$HERE/classic_ref.py" "$1" "$kind" "$tf" "$DAYS" > "$T/py_${kind}_${tf}.txt" &
  done
done
wait
for kind in normal bounce scalp; do
  for tf in 5 15 30; do
    a="$T/swift_${kind}_${tf}.txt"; b="$T/py_${kind}_${tf}.txt"
    n=$(wc -l < "$a"); d=$(diff "$a" "$b" | grep -c '^[<>]' || true)
    total=$((total + n))
    echo "$kind ${tf}M: swift $n trades, python $(wc -l < "$b") trades, $d differing lines"
    if [ "$d" != "0" ]; then fail=1; diff "$a" "$b" | head -6; fi
  done
done
if [ "$fail" = 0 ]; then echo "REPLAY PARITY: 0 differences ($total trades)"; else echo "REPLAY PARITY FAILED"; exit 1; fi
