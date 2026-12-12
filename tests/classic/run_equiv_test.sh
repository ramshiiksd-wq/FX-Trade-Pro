#!/usr/bin/env bash
# Usage: tests/classic/run_equiv_test.sh <XM_GOLD_M5.csv> [histdata_m1.csv]   (needs python3 + swiftc + git history with cb0fdd0)
# Proves that the 3.2.34 Normal / Bounce / Scalping wrappers + ClassicRules behave exactly like the old inline code.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
git -C "$ROOT" show cb0fdd0:Sources/XAUGoldProApp.swift > "$T/old_app.swift"
python3 "$HERE/extract_engine.py" "$T/old_app.swift" OldEngine "$T/Old.swift"
python3 "$HERE/extract_engine.py" "$ROOT/Sources/XAUGoldProApp.swift" NewEngine "$T/New.swift"
cp "$HERE/equiv_main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/equiv" "$T/main.swift" "$HERE/BarData.swift" "$T/Old.swift" "$T/New.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift"
"$T/equiv" "$@"
