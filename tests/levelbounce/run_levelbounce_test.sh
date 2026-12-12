#!/usr/bin/env bash
# Usage: tests/levelbounce/run_levelbounce_test.sh <xauusd_m1.csv>   (needs python3 + pandas + numpy + a C++17 compiler (CXX=clang++ ok))
# Compiles the Level Bounce core straight out of XAUGoldPro_Bridge_v3.mq5 and compares every signal with the Python reference,
# for 5M+15M / 5M / 15M, trend filter on / off, structural / fixed exits.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; T="$(mktemp -d)"
python3 "$HERE/extract_core.py" "$HERE/../../XAUGoldPro_Bridge_v3.mq5" "$T/lbcore.hpp"
"${CXX:-c++}" -O2 -std=c++17 -fno-exceptions -fno-rtti -nostdlib++ -I"$T" -o "$T/lbtest" "$HERE/main.cpp" -lm  # any C++17 compiler; no C++ standard library needed
python3 "$HERE/make_ref.py" "${1:?path to XAUUSD M1 csv}" "$T"
rc=0
for tf in 0 5 15; do for trend in 1 0; do for ex in 0 1; do
  "$T/lbtest" "$T" $tf $trend $ex "$T/mql_${tf}_${trend}_${ex}.csv" > /dev/null
  python3 "$HERE/compare.py" "$T/ref_${tf}_${trend}_${ex}.csv" "$T/mql_${tf}_${trend}_${ex}.csv" "tf=$tf trend=$trend exit=$ex" || rc=1
done; done; done
# --- v3.38 limit entry (InpLevelBounceLimitEntry): limit at the level, 4-bar expiry, cancel at the original target, structural / fixed stop from the limit
"${CXX:-c++}" -O2 -std=c++17 -fno-exceptions -fno-rtti -nostdlib++ -I"$T" -o "$T/limit_test" "$HERE/limit_main.cpp" -lm
python3 "$HERE/limit_ref.py" m1 "$1" "$T"
for tf in 0 5 15; do for trend in 1 0; do for ex in 0 1; do
  "$T/limit_test" G "$T" "$T/mql_${tf}_${trend}_${ex}.csv" "$T/limG_core_${tf}_${trend}_${ex}.csv" $ex > /dev/null
  python3 "$HERE/limit_ref.py" G "$T" "$T/mql_${tf}_${trend}_${ex}.csv" "$T/limG_ref_${tf}_${trend}_${ex}.csv" $ex
  python3 "$HERE/limit_compare.py" "$T/limG_ref_${tf}_${trend}_${ex}.csv" "$T/limG_core_${tf}_${trend}_${ex}.csv" "limit G tf=$tf trend=$trend exit=$ex" || rc=1
done; done; done
exit $rc
