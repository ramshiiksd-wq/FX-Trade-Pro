#!/usr/bin/env bash
# Usage: tests/donchian/run_donchian_test.sh <xauusd_m1.csv>   (needs python3 + pandas + swiftc)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; T="$(mktemp -d)"
python3 "$HERE/make_bars.py" "${1:?path to XAUUSD M1 csv}" "$T"
swiftc -O -o "$T/dtest" "$HERE/main.swift" "$HERE/../../Sources/BreakoutDonchian.swift"
rc=0
for tf in 5 15 30; do
  "$T/dtest" "$T/bars_$tf.csv" $tf "$T/swift_$tf.csv"
  python3 "$HERE/compare.py" "$T/ref_$tf.csv" "$T/swift_$tf.csv" || rc=1
done
exit $rc
