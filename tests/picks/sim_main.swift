import Foundation
// 4.4.1: dumps the IN-APP backtest of every Backtest Pick (BacktestEngine.replay, default settings, version 0) on 15M / 30M / 1H
// for the last <days>, plus the card numbers (BacktestEngine.stats) all day and with 04:00-11:00 trading hours (TradeHours.filter),
// for tests/picks/sim_ref.py to replay independently. Usage: picksim <XM_GOLD_M5.csv> <out_dir> <days>
let args = CommandLine.arguments
guard args.count >= 4 else { print("usage: picksim <csv> <out_dir> <days>"); exit(2) }
let (m5, pts) = BarData.loadMT5(args[1])
let market = BTMarket(m5: m5, spread: pts.map { $0 * 0.01 }, source: "XM GOLD")
let out = args[2], days = Double(args[3])!
let endT = m5.last!.time.timeIntervalSince1970 + 300
let from = BacktestEngine.index(market, atOrAfter: endT - days * 86400)
var tl = ["pick,tf,side,et,entry,xt,exit,why"], sl = ["pick,tf,hours,n,w,net"]
var total = 0
for tf in [15, 30, 60] {
    for st in NewStrategy.picks {
        let m = BTMethod.of(st)
        let trades = BacktestEngine.replay(m, tf: tf, market: market, settings: BTSettings(), from: from, to: m5.count)
        for t in trades {
            tl.append(String(format: "%@,%d,%d,%.0f,%.4f,%.0f,%.4f,%@", st.rawValue, tf, t.side, t.entryTime, t.entry, t.exitTime, t.exit, t.reason))
        }
        total += trades.count
        let L = Int(days)
        let all = BacktestEngine.stats(trades, endTime: endT, lookbacks: [L])[L]!
        sl.append(String(format: "%@,%d,all,%d,%d,%.4f", st.rawValue, tf, all.trades, all.wins, all.net))
        UserDefaults.standard.set(1, forKey: TradeHours.modeKey(st.tag))
        let kept = TradeHours.filter(trades, tag: st.tag)
        UserDefaults.standard.removeObject(forKey: TradeHours.modeKey(st.tag))
        let mh = BacktestEngine.stats(kept, endTime: endT, lookbacks: [L])[L]!
        sl.append(String(format: "%@,%d,0411,%d,%d,%.4f", st.rawValue, tf, mh.trades, mh.wins, mh.net))
    }
}
try! tl.joined(separator: "\n").write(toFile: "\(out)/swift_trades.csv", atomically: true, encoding: .utf8)
try! sl.joined(separator: "\n").write(toFile: "\(out)/swift_stats.csv", atomically: true, encoding: .utf8)
print("In-app backtest: \(total) trades written (\(NewStrategy.picks.count) picks, 15M / 30M / 1H, last \(Int(days)) days)")
