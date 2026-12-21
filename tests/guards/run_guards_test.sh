#!/usr/bin/env bash
# 4.16.0: limit fills, 4H trend guard, tested grades, news calendar, signal log. No arguments, no network.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; R="$HERE/../../Sources"; T="$(mktemp -d)"
cat > "$T/Stubs.swift" <<'S'
import Foundation
struct AnalyzeLogEntry { var id = "", title = "", tf = 0, sideText = "", entry = 0.0, sl = 0.0, tp = 0.0, signalOpen = 0.0, outcome = "", endedAt = 0.0, pnl = 0.0, blocked = false; var wide: Bool? = nil }
enum AnalyzeTF { static func label(_ t: Int) -> String { "\(t)" } }
enum TradeHistoryStore { static func dubai(_ t: TimeInterval) -> String { "\(Int(t))" } }
S
swiftc -O -swift-version 5 -o "$T/g" "$HERE/main.swift" "$T/Stubs.swift" "$R/SetupLock.swift" "$R/Confirmation.swift" "$R/TradeGuards.swift" "$R/NewsCalendar.swift" "$R/NewsFeed.swift" \
  "$R/SignalJournal.swift" "$R/GoldMath.swift" "$R/NewStrategies.swift" "$R/SmallTrend.swift"
"$T/g"
