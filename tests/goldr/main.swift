import Foundation

// Gold strategy R (GoldR.swift) checks: indicators, server-aligned H4, signals vs the independent Python reference
// (tests/goldr/ref.py, a line-by-line port of the EA functions), trade invariants and the 365-day backtest rows.
let args = CommandLine.arguments
let (bars, pts) = BarData.loadMT5(args[1])
let outDir = args[2]
let market = BTMarket(m5: bars, spread: pts.map { $0 * 0.01 }, source: "XM GOLD")
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { fails += 1; print("FAIL: " + what) } }

// 1) indicators on simple series
let flat = [Double](repeating: 2000, count: 300)
check(GoldR.ema(flat, 50).allSatisfy { abs($0 - 2000) < 1e-9 }, "EMA of a flat series")
let up = (0..<100).map { 2000 + Double($0) }
check(GoldR.rsi(up, 14).last == 100, "RSI of a rising series = 100")
check(GoldR.votesNeeded(7, pct: 65) == 5 && GoldR.votesNeeded(7, pct: 50) == 4 && GoldR.votesNeeded(7, pct: 100) == 7, "votes needed")

// 2) server-aligned H4 (New York + 7 h): every bucket starts at server 00/04/08/12/16/20
let h1 = market.bars(60)
let h4 = GoldR.serverH4(h1)
let ny = TimeZone(identifier: "America/New_York")!
check(h4.allSatisfy { b in
    let t = b.time.timeIntervalSince1970 + Double(ny.secondsFromGMT(for: b.time)) + 7 * 3600
    return Int(t.truncatingRemainder(dividingBy: 14400)) == 0
}, "H4 buckets aligned to the server day")
check(h4.count > 2000, "H4 count \(h4.count)")

// 3) dump H1 + signals on every closed bar (no position filter) for the Python reference
var csv = "t,o,h,l,c\n"
for b in h1 { csv += "\(Int(b.time.timeIntervalSince1970)),\(b.open),\(b.high),\(b.low),\(b.close)\n" }
try! csv.write(toFile: outDir + "/h1.csv", atomically: true, encoding: .utf8)
var sig = "mode,t,side,atr\n"
for mode in GoldRMode.allCases {
    let tb = mode == .breakout ? h1 : h4
    let sec = Double(mode.tf * 60)
    var hj = 0
    for i in (mode.minBars - 1)..<tb.count where i >= tb.count - 1500 {
        let closeT = tb[i].time.timeIntervalSince1970 + sec
        var bias = 0
        if mode == .sniper {
            while hj < h1.count && h1[hj].time.timeIntervalSince1970 + 3600 <= closeT + 0.5 { hj += 1 }
            bias = GoldR.h1Bias(h1[0..<hj])
        }
        let e = GoldR.eval(mode, window: Array(tb[max(0, i + 1 - mode.window)...i]), h1Bias: bias, pct: 65)
        if e.side != 0 { sig += "\(mode.rawValue),\(Int(tb[i].time.timeIntervalSince1970)),\(e.side),\(String(format: "%.4f", e.atr))\n" }
    }
}
try! sig.write(toFile: outDir + "/swift_signals.csv", atomically: true, encoding: .utf8)

// 4) trades: SL / TP distances, exits, one position at a time; 5) 365-day rows from runAll
for mode in GoldRMode.allCases {
    let tr = GoldR.backtestTrades(mode, market: market, pct: 65)
    check(tr.count > 5, "\(mode) trades \(tr.count)")
    var lastExit = 0.0
    for t in tr {
        check(t.entryTime >= lastExit - 0.5, "\(mode) overlapping positions at \(t.entryTime)")
        lastExit = t.exitTime
        check(["SL", "TP", "END"].contains(t.reason), "\(mode) exit reason \(t.reason)")
    }
    let L = 365
    let st = BacktestEngine.stats(tr, endTime: (bars.last!.time.timeIntervalSince1970 + 300), lookbacks: [L])[L]!
    print(String(format: "%@  365d: %d trades  win %.0f%%  PF %.2f  net $%.2f", mode.title, st.trades, st.winPct, st.pf, st.net))
}
let rows = BacktestEngine.runAll(market: market, settings: BTSettings(), methods: [.goldRSniper, .goldRBreakout], maxDays: 365)
check(rows.count == 2 && rows.contains { $0.method == "goldRSniper" && $0.tf == 240 } && rows.contains { $0.method == "goldRBreakout" && $0.tf == 60 }, "runAll rows \(rows.map { "\($0.method)/\($0.tf)" })")
check(rows.allSatisfy { $0.byLookback[365] != nil }, "365-day lookback present")
check(BTMethod.allCases.contains(.goldRSniper) && BTMethod.goldRSniper.tag == "R" && BTMethod.goldRBreakout.supports(60) && !BTMethod.goldRBreakout.supports(240), "BTMethod wiring")
print(fails == 0 ? "GOLD R SWIFT CHECKS PASS" : "GOLD R SWIFT CHECKS: \(fails) FAILED")
exit(fails == 0 ? 0 : 1)
