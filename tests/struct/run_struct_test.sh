#!/usr/bin/env bash
# Usage: tests/struct/run_struct_test.sh <outdir>   (needs the win-rate study at /workspace/winrate-study and swiftc on PATH)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; OUT="${1:-$(mktemp -d)}"; mkdir -p "$OUT"
T="$(mktemp -d)"
swiftc -O -swift-version 5 -o "$T/st" "$HERE/main.swift" "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/StructStrategies.swift"
for src in long xm; do
  [ -f "$OUT/ref_$src.csv" ] || python3 "$HERE/ref_struct.py" "$src" "$OUT"
  "$T/st" "$OUT/m5_$src.csv" "$OUT/ref_$src.csv" "$src"
done
