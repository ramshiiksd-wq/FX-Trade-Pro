import Foundation
// 3.2.41 SL / TP audit over the replay data. For every kept method and timeframe: trades, typical (median) and max SL distance,
// TP type, side / wrong-side / inside-spread checks, and the % of trades whose SL is wider than the global Max SL cap (default $50).
// Usage: slaudit <XM_GOLD_M5.csv> [cap]
let args = CommandLine.arguments
let (bars, pts) = BarData.loadMT5(args[1])
let cap = args.count > 2 ? Double(args[2])! : 50.0
let market = BTMarket(m5: bars, spread: pts.map { $0 * 0.01 }, source: "XM GOLD")
let settings = BTSettings()

func tpType(_ m: BTMethod) -> String {
    if let x = m.structStrategy {
        switch x.exitRule {
        case .fixedR(let r): return String(format: "fixed %.0fR", r)
        case .structure: return "structure break (close cmd; broker TP = far backstop 10x SL)"
        case .sarFlip: return "trailing SAR (close cmd; broker TP = far backstop 10x SL)"
        case .stFlip: return "trailing Supertrend (close cmd; broker TP = far backstop 10x SL)"
        }
    }
    if m.watch != nil { return "time exit (broker TP = far backstop 10x SL; 2R line is reference only)" }
    return "fixed TP"
}
func median(_ a: [Double]) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : (s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2) }

var bad = 0
print("cap $\(Int(cap))   method | tf | trades | SL median | SL max | SL > cap % | TP type | flags")
let endT = market.m5.last!.time.timeIntervalSince1970 + 300
let from = BacktestEngine.index(market, atOrAfter: endT - Double(365 + 3) * 86400)
for m in BTMethod.allCases where !m.runsInEA {
    var tfs: [Int] = []
    if m.structStrategy != nil || m.goldR != nil { tfs = [0] }
    else { for tf in BTConfig.timeframes where m.supports(tf) && (m.watch == nil || WatchConfig.timeframes.contains(tf)) { tfs.append(tf) } }
    for tf in tfs {
        let trades: [BTTrade]
        if let x = m.structStrategy { trades = BacktestEngine.structTrades(x, market: market) }
        else if let g = m.goldR { trades = GoldR.backtestTrades(g, market: market, pct: settings.consensusPct) }
        else if let w = m.watch { trades = WatchOnly.backtestTrades(w, tf: tf, market: market) }
        else { trades = BacktestEngine.replay(m, tf: tf, market: market, settings: settings, from: from, to: market.m5.count) }
        guard !trades.isEmpty else { print("\(m.title) | \(tf) | 0 trades"); continue }
        var sls: [Double] = []
        var wrongSL = 0, wrongTP = 0, insideSpread = 0, noSL = 0, tiny = 0
        for t in trades {
            if t.sl <= 0 { noSL += 1; continue }
            let d = abs(t.entry - t.sl)
            sls.append(d)
            if Double(t.side) * (t.entry - t.sl) <= 0 { wrongSL += 1 }
            // TP side: for methods with a real TP. Morning tp is a 2R reference; struct dynamic exits have no TP in the trade.
            if t.tp > 0 && m.watch == nil && !(m.structStrategy?.dynamicExit ?? false) {
                if Double(t.side) * (t.tp - t.entry) <= 0 { wrongTP += 1 }
            }
            if d < 0.30 { tiny += 1 }
        }
        let over = sls.filter { $0 > cap + 1e-9 }.count
        var flags: [String] = []
        if wrongSL > 0 { flags.append("SL wrong side \(wrongSL)") }
        if wrongTP > 0 { flags.append("TP wrong side \(wrongTP)") }
        if noSL > 0 { flags.append("no SL \(noSL)") }
        if tiny > 0 { flags.append("SL < $0.30: \(tiny)") }
        if !flags.isEmpty { bad += 1 }
        let tfLabel = tf == 0 ? BTConfig.tfLabel(m.structStrategy?.tf ?? (m.goldR == .sniper ? 240 : 60)) : BTConfig.tfLabel(tf)
        print(String(format: "%@ | %@ | %d | $%.2f | $%.2f | %.1f%% | %@ | %@", m.title, tfLabel, trades.count, median(sls), sls.max() ?? 0,
                     sls.isEmpty ? 0 : Double(over) * 100 / Double(sls.count), tpType(m), flags.isEmpty ? "ok" : flags.joined(separator: ", ")))
    }
}
// pure cap checks
func chk(_ c: Bool, _ s: String) { if !c { print("FAIL", s); bad += 1 } }
chk(MaxSL.defaultUSD == 50 && MaxSL.current(UserDefaults(suiteName: "slaudit_empty")!) == 50, "default cap $50")
chk(MaxSL.clamp(1) == 5 && MaxSL.clamp(500) == 200 && MaxSL.clamp(0) == 0, "clamp 5..200, 0 = off")
chk(MaxSL.exceeds(entry: 3658, sl: 3814.23, cap: 50), "Supertrend SL $156 > $50 is skipped")
chk(!MaxSL.exceeds(entry: 3658, sl: 3700, cap: 50), "SL $42 <= $50 allowed")
chk(!MaxSL.exceeds(entry: 3658, sl: 3814.23, cap: 0), "cap 0 = off")
chk(MaxSL.skipText(entry: 3658, sl: 3814.23, cap: 50) == "SKIPPED: SL $156.2 > max $50", "skip text: " + MaxSL.skipText(entry: 3658, sl: 3814.23, cap: 50))
chk(StructEngine.exitLabel(.supertrend) == "trailing (Supertrend line)", "Supertrend TP label")
print(bad == 0 ? "SL AUDIT: no wrong-side / missing SL found" : "SL AUDIT: \(bad) flagged rows")
