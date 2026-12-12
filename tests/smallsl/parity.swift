import Foundation
// 3.2.42 Small SL parity + Auto TF Max SL filter tests. Usage: parity <XM_GOLD_M5.csv>
var fails = 0
func chk(_ c: Bool, _ s: String) { if !c { print("FAIL", s); fails += 1 } else { print("ok  ", s) } }
func near(_ a: Double, _ b: Double, _ e: Double = 0.011) -> Bool { abs(a - b) <= e }

// pure variant math (the live order path calls exactly these)
let shrink = SLVariant(k: 1, cap: 15, skip: false)
let a = shrink.apply(slDist: 30, tpDist: 60)!
chk(near(a.sl, 15) && near(a.tp, 30), "shrink to cap keeps R (30/60 -> 15/30)")
chk(shrink.apply(slDist: 10, tpDist: 20)! == (sl: 10, tp: 20), "stop under the cap unchanged")
chk(SLVariant(k: 1, cap: 15, skip: true).apply(slDist: 16, tpDist: 32) == nil, "skip mode drops a $16 stop at cap $15")
let k = SLVariant(k: 0.5, cap: 20, skip: false).apply(slDist: 60, tpDist: 120)!
chk(near(k.sl, 20) && near(k.tp, 40), "k 0.5 then cap 20: 60 -> 20, TP 40")
chk(near(SLVariant(k: 0.25, cap: 20, skip: false).apply(slDist: 2, tpDist: 4)!.sl, 1.0), "floor $1")
let lv = shrink.levels(side: 1, entry: 4000, sl: 3970, tp: 4060)!
chk(near(lv.sl, 3985) && near(lv.tp, 4030), "BUY levels from entry")
let ls = shrink.levels(side: -1, entry: 4000, sl: 4030, tp: 3940)!
chk(near(ls.sl, 4015) && near(ls.tp, 3970), "SELL levels from entry")
chk(SLVariant.none.levels(side: 1, entry: 4000, sl: 3900, tp: 4200)! == (sl: 3900, tp: 4200), "OFF = unchanged")

// table rules: every switchable variant has max SL <= $20, PF >= 1 and OOS PF >= 1
for (m, r) in SmallSL.best { chk(r.maxSL <= 20.05 && r.pf >= 1 && r.oosPF >= 1 && r.trades >= 10 && (r.variant.cap > 0 && r.variant.cap <= 20), "table \(m.rawValue) \(r.name)") }
chk(SmallSL.best[.ssPSAR] == nil && SmallSL.cardText(.ssPSAR) == "Small SL tested: not profitable", "PSAR: not profitable, no switch")
chk(!SmallSL.available(.goldRSniper) && (SmallSL.cardText(.goldRSniper) ?? "").contains("EA"), "Gold R: EA-side, not switchable")
chk(SmallSL.cardText(.aiWatcher) == nil, "EA Watcher not researched")
let ud = UserDefaults(suiteName: "smallsl_test")!; ud.removePersistentDomain(forName: "smallsl_test")
chk(SmallSL.variant(.scalp, ud).isNone, "default OFF")
SmallSL.set(.scalp, true, ud); chk(SmallSL.variant(.scalp, ud) == SmallSL.best[.scalp]!.variant, "ON uses the table variant")
SmallSL.set(.ssPSAR, true, ud); chk(!SmallSL.on(.ssPSAR, ud), "no switch where nothing passed")
chk(SmallSL.method(forTag: "S") == .scalp && SmallSL.method(forTag: "E") == .smallTrend && SmallSL.method(forTag: "H") == .breakout, "tag map S E H")
chk(SmallSL.method(forTag: "X") == nil && SmallSL.method(forTag: "R") == nil && SmallSL.method(forTag: "") == nil, "ambiguous / EA tags not mapped")
for n in NewStrategy.allCases where BTMethod.allCases.contains(BTMethod.of(n)) { chk(SmallSL.method(forTag: n.tag) == BTMethod.of(n), "tag map \(n.tag)") }
for x in StructStrategy.allCases where BTMethod.allCases.contains(BTMethod.of(x)) { chk(SmallSL.method(forTag: x.tag) == BTMethod.of(x), "tag map \(x.tag)") }

// replay parity: with the switch's variant every backtest trade's stop is within cap + entry spread
let (bars, _) = BarData.loadMT5(CommandLine.arguments[1])
let market = BTMarket(m5: bars, spread: [Double](repeating: 0.30, count: bars.count), source: "XM GOLD")
let endT = market.m5.last!.time.timeIntervalSince1970 + 300
let from = BacktestEngine.index(market, atOrAfter: endT - 90 * 86400)
for m in [BTMethod.scalp, .smallTrend, .breakout, .simpleBreakout] {
    guard let r = SmallSL.best[m] else { continue }
    var s = BTSettings(); s.slVariant[m] = r.variant
    let t = BacktestEngine.replay(m, tf: r.tf, market: market, settings: s, from: from, to: market.m5.count)
    let base = BacktestEngine.replay(m, tf: r.tf, market: market, settings: BTSettings(), from: from, to: market.m5.count)
    let worst = t.filter { $0.sl > 0 }.map { abs($0.entry - $0.sl) }.max() ?? 0
    chk(worst <= r.variant.cap + 0.31 + 0.011, "replay \(m.rawValue) \(BTConfig.tfLabel(r.tf)): max SL $\(String(format: "%.2f", worst)) <= cap $\(Int(r.variant.cap)) (+spread); \(t.count) vs base \(base.count) trades")
    // runAll uses the same settings path as the gate
    let rows = BacktestEngine.runAll(market: market, settings: s, maxDays: 90) { _ in }
    if let row = rows.first(where: { $0.method == m.rawValue && $0.tf == r.tf }) { chk((row.medianSL ?? 0) <= r.variant.cap + 0.32, "runAll row \(m.rawValue) median SL within cap") }
}
for x in [StructStrategy.d1m15] {
    let v = SmallSL.best[BTMethod.of(x)]!.variant
    let t = BacktestEngine.structTrades(x, market: market, variant: v)
    let worst = t.filter { $0.sl > 0 && $0.reason != "END" }.map { abs($0.entry - $0.sl) }.max() ?? 0
    chk(worst <= v.cap + 0.011, "struct \(x.title): max SL $\(String(format: "%.2f", worst)) <= $\(Int(v.cap))")
}

// Auto TF: only timeframes whose median SL <= Max SL
func st(_ n: Int, _ w: Double, _ l: Double) -> BTStats { var s = BTStats(); s.trades = n; s.wins = n / 2; s.grossWin = w; s.grossLoss = l; return s }
let stats = [15: st(40, 300, 200), 60: st(40, 600, 200)]
chk(AutoTF.decide(current: 15, stats: stats).tf == 60, "no cap: 1H (best PF)")
chk(AutoTF.decide(current: 15, stats: stats, maxSL: 20, medianSL: [15: 12, 60: 35]).tf == 15, "cap $20: 1H median $35 excluded, keep 15M")
chk(AutoTF.decide(current: 60, stats: stats, maxSL: 20, medianSL: [15: 12, 60: 35]).tf == 15, "cap $20: current 1H over cap, switch to 15M")
let d0 = AutoTF.decide(current: 30, stats: stats, maxSL: 10, medianSL: [15: 12, 60: 35])
chk(d0.tf == 30 && !d0.switched && d0.reason.contains("median SL"), "none qualifies: keep current (" + d0.reason + ")")
chk(AutoTF.decide(current: 15, stats: stats, maxSL: 0, medianSL: [15: 12, 60: 35]).tf == 60, "Max SL off: no filter")
chk(AutoTF.decide(current: 60, stats: [15: st(40, 300, 200), 60: st(40, 320, 200)], maxSL: 50, medianSL: [15: 12, 60: 35]).tf == 60, "hysteresis kept among qualifying")
print(fails == 0 ? "SMALL SL PARITY: all passed" : "SMALL SL PARITY: \(fails) FAILED")
exit(fails == 0 ? 0 : 1)
