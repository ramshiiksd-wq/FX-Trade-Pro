#!/usr/bin/env bash
# Usage: tests/watchonly/run_watchonly_test.sh <XM_GOLD_M5.csv>   (swiftc + python3; no network, no broker / ntfy contact)
# Morning setups (tags J K Q), auto timeframe, gate period, daily backtest refresh, morning log:
# 1) source guards: the order path refuses the morning tags FIRST (before Power / Auto Trade / gate / cap), the pure files stay pure, the EA whitelists J K Q
# 2) Swift rule checks on synthetic days + trades on the XM history, 3) the same trades (3 setups x 4 timeframes) from the independent Python reference
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."; T="$(mktemp -d)"
APP="$ROOT/Sources/XAUGoldProApp.swift"; EA="$ROOT/XAUGoldPro_Bridge_v3.mq5"
L_BLOCK=$(grep -n 'MorningTrade.orderBlock(tag: strategyTag)' "$APP" | head -1 | cut -d: -f1)
L_POWER=$(grep -n 'guard masterPowerOn else { noteOrderAttempt("Order NOT sent: Power is OFF")' "$APP" | head -1 | cut -d: -f1)
L_FUNC=$(grep -n 'func executeMT5Trade(' "$APP" | head -1 | cut -d: -f1)
if [ -z "$L_BLOCK" ] || [ -z "$L_POWER" ] || [ -z "$L_FUNC" ] || [ "$L_BLOCK" -le "$L_FUNC" ] || [ "$L_BLOCK" -ge "$L_POWER" ]; then
  echo "FAIL: executeMT5Trade must call MorningTrade.orderBlock before the power / Auto Trade / gate checks (func $L_FUNC, block $L_BLOCK, power $L_POWER)"; exit 1
fi
if ! grep -n 'MorningTrade.setup(forTag: tag)' "$APP" | grep -q 'allowTrades'; then echo "FAIL: methodSwitchOn must follow the Allow trades switch of the morning tags"; exit 1; fi
for f in WatchOnly MorningTrade MorningLog AutoTimeframe; do
  if sed 's@//.*@@' "$ROOT/Sources/$f.swift" | grep -n -i 'URLSession\|URLRequest\|executeMT5Trade\|ntfy\|webhook\|sendCloseTag\|sendBreakeven\|scheduleBridgeConfigPush\|isAutoTradeEnabled\|masterPowerOn'; then
    echo "FAIL: $f.swift must stay pure (no network, no orders, no Auto Trade / Power access)"; exit 1
  fi
done
# the morning trade code never switches Auto Trade or Power
MB=$(awk '/MARK: 3.2.40 Morning setups \(tags J K Q\)/{f=1} /Accounts the open position of this tag went to/{f=0} f' "$APP")
if echo "$MB" | grep -n 'isAutoTradeEnabled *=\|masterPowerOn *=\|setAutoTrade\|setMasterPower'; then echo "FAIL: the morning code must never toggle Auto Trade / Power"; exit 1; fi
# EA: v3.46 whitelists J K Q (not W), HandleCloseTag accepts them, poll interval 12
grep -q '#property version   "3.55"' "$EA" || { echo "FAIL: EA version must be 3.55"; exit 1; }
grep -q 'tag == "J" || tag == "K" || tag == "Q") return tag;' "$EA" || { echo "FAIL: CleanTag must whitelist J K Q"; exit 1; }
grep -q 'tag == "5" || tag == "J" || tag == "K" || tag == "Q"))' "$EA" || { echo "FAIL: HandleCloseTag must accept J K Q"; exit 1; }
if grep -n 'tag == "W' "$EA"; then echo "FAIL: the EA must not whitelist W tags"; exit 1; fi
grep -q 'InpPollSeconds         = 12;' "$EA" || { echo "FAIL: InpPollSeconds must be 12"; exit 1; }
python3 "$HERE/ea_static_check.py" "$EA"
python3 "$HERE/mq5_lint.py" "$EA"   # strict MQL5 lexical/symbol scan (catches lost string escaping like ""key":)
echo "source guards OK (order block at line $L_BLOCK, before power check at line $L_POWER; EA v3.46 whitelists J K Q)"
cp "$HERE/main.swift" "$T/main.swift"
swiftc -O -swift-version 5 -o "$T/wo" "$T/main.swift" "$ROOT/tests/classic/BarData.swift" \
  "$ROOT/Sources/GoldMath.swift" "$ROOT/Sources/ClassicRules.swift" "$ROOT/Sources/SniperRules.swift" "$ROOT/Sources/SmallTrend.swift" \
  "$ROOT/Sources/BreakoutDonchian.swift" "$ROOT/Sources/ProStrategies.swift" "$ROOT/Sources/SetupLock.swift" "$ROOT/Sources/Confirmation.swift" \
  "$ROOT/Sources/NewStrategies.swift" "$ROOT/Sources/BacktestEngine.swift" "$ROOT/Sources/StructStrategies.swift" "$ROOT/Sources/GoldR.swift" \
  "$ROOT/Sources/WatchOnly.swift" "$ROOT/Sources/AutoTimeframe.swift" "$ROOT/Sources/BacktestGate.swift" "$ROOT/Sources/MorningLog.swift" "$ROOT/Sources/MorningTrade.swift"
"$T/wo" "$1" "$T"
python3 "$HERE/ref.py" "$T"
