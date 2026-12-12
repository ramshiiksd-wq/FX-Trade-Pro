import Foundation
// In-app numbers (3.2.38): BacktestEngine.structTrades (what the Backtest tab shows) on an XM MT5 M5 export, with each M5 bar's
// spread, no slippage, Supertrend with the live 3 ATR safety stop. Usage: struct_app <XM_GOLD_M5.csv (MT5 export)>
let text = (try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)) ?? (try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf16)) ?? ""
let h = BTHistory.parseMT5CSV(text)
let market = h.market()
let endT = (market.m5.last?.time.timeIntervalSince1970 ?? 0) + 300
let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"; df.timeZone = TimeZone(identifier: "UTC")
print("XM M5 bars \(market.m5.count): \(df.string(from: market.m5.first!.time)) .. \(df.string(from: market.m5.last!.time)) UTC")
func line(_ t: [BTTrade]) -> String {
    var s = BTStats(); for x in t { s.add(x.pnl) }
    return String(format: "%4d trades  win %5.1f%%  PF %5.2f  net %+8.1f", s.trades, s.winPct, s.pf.isInfinite ? 99.0 : s.pf, s.net)
}
for x in StructStrategy.allCases {
    let m = BTMethod.of(x)
    let t = BacktestEngine.structTrades(x, market: market)
    print("\(m.title.padding(toLength: 18, withPad: " ", startingAt: 0)) \(BTConfig.tfLabel(x.tf))  all " + line(t))
    for L in [30, 90] { print("      last \(L)d " + line(t.filter { $0.entryTime >= endT - Double(L) * 86400 })) }
}
