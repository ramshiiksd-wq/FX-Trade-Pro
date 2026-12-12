import Foundation
// 4.0.0 Backtest Picks: runs NewStrategies.evaluate exactly as the app does (last 300 closed candles, every pick, every version) over the
// last 120 days of the XM M5 file aggregated to 15M / 30M / 1H, and writes the candles and the signals for ref.py to compare.
// Usage: picks <XM_GOLD_M5.csv> <out_dir>
let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: picks <XM_GOLD_M5.csv> <out_dir>"); exit(2) }
let (m5, pts) = BarData.loadMT5(args[1])
let market = BTMarket(m5: m5, spread: pts.map { $0 * 0.01 }, source: "XM GOLD")
let out = args[2]
let endT = m5.last!.time.timeIntervalSince1970 + 300
var sigLines = ["pick,variant,tf,open,side,risk,tp"]
var total = 0
for tf in [15, 30, 60] {
    let all = market.bars(tf)
    var barLines = ["open,o,h,l,c"]
    for b in all { barLines.append(String(format: "%.0f,%.2f,%.2f,%.2f,%.2f", b.time.timeIntervalSince1970, b.open, b.high, b.low, b.close)) }
    try! barLines.joined(separator: "\n").write(toFile: "\(out)/bars_\(tf).csv", atomically: true, encoding: .utf8)
    let from = max(300, all.firstIndex { $0.time.timeIntervalSince1970 >= endT - 120 * 86400 } ?? 0)
    for st in NewStrategy.picks {
        for v in 0..<max(1, st.variants.count) {
            UserDefaults.standard.set(v, forKey: st.variantKey)
            let prm = st.liveParams
            precondition(prm.variant == v, "liveParams must carry the version")
            for k in from..<all.count {
                let win = Array(all[(k - 299)...k])
                let now = Date(timeIntervalSince1970: win.last!.time.timeIntervalSince1970 + Double(tf * 60))
                guard let s = NewStrategies.evaluate(st, bars: win, tf: tf, params: prm, now: now) else { continue }
                precondition(s.risk > 0 && s.risk.isFinite, "\(st.title): risk must be positive")
                let lv = NewStrategies.levels(side: s.side, entry: s.close, risk: s.risk, params: prm, tpDist: s.tpDist)
                precondition((lv.tp - s.close) * Double(s.side) > 0 && (s.close - lv.sl) * Double(s.side) > 0, "\(st.title): TP / SL on the right sides")
                sigLines.append(String(format: "%@,%d,%d,%.0f,%d,%.4f,%.4f", st.rawValue, v, tf, win.last!.time.timeIntervalSince1970, s.side, s.risk, abs(lv.tp - s.close)))
                total += 1
            }
        }
        UserDefaults.standard.removeObject(forKey: st.variantKey)
    }
}
try! sigLines.joined(separator: "\n").write(toFile: "\(out)/swift_signals.csv", atomically: true, encoding: .utf8)
print("Backtest Picks: \(total) signals written (\(NewStrategy.picks.count) picks, all versions, 15M / 30M / 1H, last 120 days)")
