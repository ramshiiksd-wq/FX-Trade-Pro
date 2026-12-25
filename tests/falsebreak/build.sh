#!/usr/bin/env bash
# 4.21.0: builds the false-break replay (see main.swift). Usage: build.sh <output binary>
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; R="$HERE/../../Sources"; T="$(mktemp -d)"
sed -n "/^cat > \"\$T\/Stubs.swift\"/,/^S$/p" "$HERE/../guards/run_guards_test.sh" | sed '1d;$d' > "$T/Stubs.swift"
swiftc -O -swift-version 5 -o "$1" "$HERE/main.swift" "$T/Stubs.swift" "$R/FalseBreak.swift" "$R/SetupLock.swift" "$R/Confirmation.swift" "$R/TradeGuards.swift" "$R/NewsCalendar.swift" "$R/NewsFeed.swift" "$R/SignalJournal.swift" "$R/GoldMath.swift" "$R/NewStrategies.swift" "$R/SmallTrend.swift"
