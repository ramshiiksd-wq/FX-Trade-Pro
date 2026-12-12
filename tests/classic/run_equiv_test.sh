#!/usr/bin/env bash
# Usage: tests/classic/run_equiv_test.sh <XM_GOLD_M5.csv> [histdata_m1.csv]   (needs python3 + swiftc + git history with cb0fdd0)
# Proves that the 3.2.34 Normal / Bounce / Scalping wrappers + ClassicRules behave exactly like the old inline code.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
if ! git -C "$ROOT" cat-file -e cb0fdd0 2>/dev/null; then
  # 4.1.0: this repository started fresh, so the 3.2.34 commit with the old inline Normal / Bounce / Scalping code is not in its history.
  # The equivalence was proven in the original repository (tests/classic, 0 differences); Normal and Bounce were removed in 3.2.39.
  echo "SKIPPED: needs commit cb0fdd0 of the original repository (old inline code). Not in this repository's history."
  exit 0
fi
git -C "$ROOT" show cb0fdd0:Sources/XAUGoldProApp.swift > "$T/old_app.swift"
python3 "$HERE/extract_engine.py" "$T/old_app.swift" OldEngine "$T/Old.swift"
python3 "$HERE/extract_engine.py" "$ROOT/Sources/XAUGoldProApp.swift" NewEngine "$T/New.swift"
cp "$HERE/equiv_main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/equiv" "$T/main.swift" "$HERE/BarData.swift" "$T/Old.swift" "$T/New.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift"
"$T/equiv" "$@"
