import Foundation
// 3.2.42 Small SL research. Every kept method x timeframe x SL variant over the last 365 days of XM GOLD M5 data.
// Costs: constant 0.80 per trade (0.60 round-trip spread + 0.10 slippage per side); structure methods: spread 0.60 + slip 0.10 per side.
// OOS = trades opened in the last 30% of the window. Output: TSV rows on stdout (method, tf, variant, trades, pf, net, oosN, oosPF, oosNet, medSL, maxSL, isPF).
// Usage: smallsl <XM_GOLD_M5.csv> [methodFilter]
let args = CommandLine.arguments
let (bars, _) = BarData.loadMT5(args[1])
let filter = args.count > 2 ? args[2] : ""
let market = BTMarket(m5: bars, spread: [Double](repeating: 0.80, count: bars.count), source: "XM GOLD")
let endT = market.m5.last!.time.timeIntervalSince1970 + 300
let startT = endT - 365 * 86400
let oosT = startT + 0.7 * 365 * 86400
let from = BacktestEngine.index(market, atOrAfter: startT - 3 * 86400)

let variants: [(String, SLVariant)] = [
    ("base", .none),
    ("shrink50", SLVariant(k: 1, cap: 50, skip: false)), ("skip50", SLVariant(k: 1, cap: 50, skip: true)),
    ("shrink20", SLVariant(k: 1, cap: 20, skip: false)), ("shrink15", SLVariant(k: 1, cap: 15, skip: false)),
    ("shrink10", SLVariant(k: 1, cap: 10, skip: false)), ("shrink5", SLVariant(k: 1, cap: 5, skip: false)),
    ("skip20", SLVariant(k: 1, cap: 20, skip: true)), ("skip15", SLVariant(k: 1, cap: 15, skip: true)),
    ("skip10", SLVariant(k: 1, cap: 10, skip: true)), ("skip5", SLVariant(k: 1, cap: 5, skip: true)),
    ("k0.75cap20", SLVariant(k: 0.75, cap: 20, skip: false)), ("k0.5cap20", SLVariant(k: 0.5, cap: 20, skip: false)),
    ("k0.5cap10", SLVariant(k: 0.5, cap: 10, skip: false)), ("k0.33cap20", SLVariant(k: 0.33, cap: 20, skip: false)),
    ("k0.25cap20", SLVariant(k: 0.25, cap: 20, skip: false)), ("k0.5skip20", SLVariant(k: 0.5, cap: 20, skip: true)),
]

struct Job { let m: BTMethod; let tf: Int; let vn: String; let v: SLVariant }
var jobs: [Job] = []
for m in BTMethod.allCases where !m.runsInEA && (filter.isEmpty || m.rawValue == filter) {
    var tfs: [Int] = []
    if m.structStrategy != nil || m.goldR != nil { tfs = [0] }
    else { for tf in BTConfig.timeframes where m.supports(tf) && (m.watch == nil || WatchConfig.timeframes.contains(tf)) { tfs.append(tf) } }
    for tf in tfs { for (n, v) in variants { jobs.append(Job(m: m, tf: tf, vn: n, v: v)) } }
}
func median(_ a: [Double]) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : (s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2) }
func pf(_ t: [BTTrade]) -> Double {
    let w = t.filter { $0.pnl > 0 }.reduce(0) { $0 + $1.pnl }, l = -t.filter { $0.pnl < 0 }.reduce(0) { $0 + $1.pnl }
    return l > 0 ? w / l : (w > 0 ? 99 : 0)
}
var out = [String](repeating: "", count: jobs.count)
let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: jobs.count) { k in
    let j = jobs[k]
    var s = BTSettings(); s.slVariant[j.m] = j.v
    let all: [BTTrade]
    if let x = j.m.structStrategy { all = BacktestEngine.structTrades(x, market: market, variant: j.v, slip: 0.10, fixedSpread: 0.60) }
    else if let g = j.m.goldR { all = GoldR.backtestTrades(g, market: market, pct: s.consensusPct, variant: j.v, fixedSpread: 0.80) }
    else if let w = j.m.watch { all = WatchOnly.backtestTrades(w, tf: j.tf, market: market) }
    else { all = BacktestEngine.replay(j.m, tf: j.tf, market: market, settings: s, from: from, to: market.m5.count) }
    let t = all.filter { $0.entryTime >= startT }
    let oos = t.filter { $0.entryTime >= oosT }, ins = t.filter { $0.entryTime < oosT }
    let sls = t.filter { $0.sl > 0 }.map { abs($0.entry - $0.sl) }
    let tfL = j.tf == 0 ? BTConfig.tfLabel(j.m.structStrategy?.tf ?? (j.m.goldR == .sniper ? 240 : 60)) : BTConfig.tfLabel(j.tf)
    let row = String(format: "%@\t%@\t%@\t%d\t%.3f\t%.2f\t%d\t%.3f\t%.2f\t%.2f\t%.2f\t%.3f", j.m.rawValue, tfL, j.vn, t.count, pf(t),
                     t.reduce(0) { $0 + $1.pnl }, oos.count, pf(oos), oos.reduce(0) { $0 + $1.pnl }, median(sls), sls.max() ?? 0, pf(ins))
    lock.lock(); out[k] = row; lock.unlock()
}
print("method\ttf\tvariant\ttrades\tpf\tnet\toosN\toosPF\toosNet\tmedSL\tmaxSL\tisPF")
for r in out { print(r) }
