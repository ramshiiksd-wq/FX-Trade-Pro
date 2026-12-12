#!/usr/bin/env bash
# Usage: tests/smalltrend/run_smalltrend_test.sh <xauusd_m1.csv>   (needs python3 + pandas + numpy + swiftc + a C++17 compiler (CXX=clang++ ok))
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; T="$(mktemp -d)"
python3 "$HERE/make_ref.py" "${1:?path to XAUUSD M1 csv}" "$T"
swiftc -O -o "$T/sttest" "$HERE/main.swift" "$HERE/../../Sources/SmallTrend.swift"
rc=0
for tf in 5 15; do
  "$T/sttest" "$T/bars_5.csv" "$T/bars_15.csv" $tf "$T/swift_$tf.csv"
  python3 "$HERE/compare.py" "$T/ref_$tf.csv" "$T/swift_$tf.csv" || rc=1
done
# --- v3.38 switches ---------------------------------------------------------------------------------------------------------
# (1) trend filter on / off + cooldown (Sources/SmallTrend.swift) vs the research scripts' kept-signal lists (needs the research folder, else skipped)
if python3 "$HERE/make_ref_trend.py" "$T"; then
  for tf in 5 15; do for on in 1 0; do
    "$T/sttest" filter "$T/trend_$tf.csv" $tf $on "$T/swift_keep_${tf}_$on.csv"
    name=$([ $on = 1 ] && echo on || echo off)
    if cmp -s "$T/keep_${tf}_$name.csv" "$T/swift_keep_${tf}_$on.csv"; then echo "trend filter $name tf=$tf: kept lists identical ($(wc -l < "$T/keep_${tf}_$name.csv") signals)"; else echo "trend filter $name tf=$tf: DIFFERENT"; rc=1; fi
  done; done
fi
# (2) limit entry (0.5 x ATR, 8 bars, stop from the fill) and breakeven (+1R -> entry +$0.30): the EA's own core functions vs the Python reference
LB="$HERE/../levelbounce"
python3 "$LB/extract_core.py" "$HERE/../../XAUGoldPro_Bridge_v3.mq5" "$T/lbcore.hpp"
"${CXX:-c++}" -O2 -std=c++17 -fno-exceptions -fno-rtti -nostdlib++ -I"$T" -o "$T/limit_test" "$LB/limit_main.cpp" -lm
python3 "$LB/limit_ref.py" m1 "$1" "$T"
for tf in 5 15; do
  "$T/limit_test" E "$T" "$T/ref_$tf.csv" "$T/limE_core_$tf.csv" $tf 0.5 8 > /dev/null
  python3 "$LB/limit_ref.py" E "$T" "$T/ref_$tf.csv" "$T/limE_ref_$tf.csv" $tf 0.5 8
  python3 "$LB/limit_compare.py" "$T/limE_ref_$tf.csv" "$T/limE_core_$tf.csv" "limit entry tf=$tf" || rc=1
  for lim in 0 1; do for be in 0 1; do
    "$T/limit_test" B "$T" "$T/ref_$tf.csv" "$T/limB_core_${tf}_${lim}_${be}.csv" $tf 0.5 8 $lim $be > /dev/null
    python3 "$LB/limit_ref.py" B "$T" "$T/ref_$tf.csv" "$T/limB_ref_${tf}_${lim}_${be}.csv" $tf 0.5 8 $lim $be
    python3 "$LB/limit_compare.py" "$T/limB_ref_${tf}_${lim}_${be}.csv" "$T/limB_core_${tf}_${lim}_${be}.csv" "trade path tf=$tf limit=$lim breakeven=$be" || rc=1
  done; done
done
exit $rc
