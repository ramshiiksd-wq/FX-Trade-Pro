import Foundation

// ANALYZE (AnalyzeStrategies.swift, pure): 3.2.40 checks
//  1. a setup of a method whose trading is OFF (switch / Auto Trade / Power) or HELD by the backtest gate is still drawn: same state / entry / SL / TP,
//     marked NOT TRADING / WATCH; no setup disappears when trading is switched off;
//  2. the morning setups show their entry / SL / reference TP on every timeframe, WATCH ONLY unless Allow trades is ON;
//  3. the chart's setup selector (AnalyzeSetupPick): default first setup, All, remembered pick, fallback.
let args = CommandLine.arguments
let (bars, pts) = BarData.loadMT5(args[1])
let spread = pts.map { $0 * 0.01 }
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { fails += 1; print("FAIL: " + what) } }
func has(_ a: String, _ b: String) -> Bool { a.range(of: b) != nil }

// ---------- 3. the selector ----------
do {
    let ids = ["watchFade", "sniper", "smallTrend"]
    check(AnalyzeSetupPick.effective(stored: "", ids: ids) == "watchFade", "pick: default = the first setup, not All")
    check(AnalyzeSetupPick.effective(stored: "all", ids: ids) == "all", "pick: All is remembered")
    check(AnalyzeSetupPick.effective(stored: "sniper", ids: ids) == "sniper", "pick: the last choice is remembered")
    check(AnalyzeSetupPick.effective(stored: "breakout", ids: ids) == "watchFade", "pick: a setup that is gone falls back to the first")
    check(AnalyzeSetupPick.effective(stored: "sniper", ids: []) == "all", "pick: no setups = All (nothing to pick)")
    check(AnalyzeSetupPick.visible(ids, pick: "sniper") == ["sniper"] && AnalyzeSetupPick.visible(ids, pick: "all") == ids, "pick: one setup or all on the chart")
    check(AnalyzeSetupPick.chip(1, "Fade 3h", watch: false) == "1 Fade 3h" && AnalyzeSetupPick.chip(2, "Sniper", watch: true) == "2 Sniper · watch", "pick: chip labels")
    check(AnalyzeStrategy.watchFade.chipName == "Fade 3h" || AnalyzeStrategy.watchFade.chipName.contains("Fade"), "pick: chip name of a morning setup \(AnalyzeStrategy.watchFade.chipName)")
}

// ---------- 2. morning setups on a synthetic day ----------
let base = ISO8601DateFormatter().date(from: "2026-01-05T20:00:00Z")!.timeIntervalSince1970   // Tue 2026-01-06 00:00 Dubai
func tAt(_ day: Int, _ h: Int, _ m: Int = 0) -> TimeInterval { base + Double(day * 86400 + h * 3600 + m * 60) }
func synth(days: Int, ramps: [(day: Int, from: Int, to: Int, delta: Double)]) -> [GoldCandle] {
    let n = days * 288 + 1
    var px = [Double](repeating: 2000, count: n)
    for k in 0..<n {
        let m = Double(k * 5)
        var v = 2000.0
        for r in ramps { let a = Double(r.day * 1440 + r.from), b = Double(r.day * 1440 + r.to); v += r.delta * min(max((m - a) / (b - a), 0), 1) }
        px[k] = v
    }
    return (0..<(n - 1)).map { k in
        let o = px[k], c = px[k + 1]
        return GoldCandle(time: Date(timeIntervalSince1970: base + Double(k * 300)), open: o, high: max(o, c) + 0.3, low: min(o, c) - 0.3, close: c, volume: 1)
    }
}
func market(from m5: [GoldCandle]) -> AnalyzeMarket {
    let bm = BTMarket(m5: m5, spread: [Double](repeating: 0, count: m5.count), source: "XM GOLD")
    var b: [Int: [GoldCandle]] = [:]
    for tf in [5, 15, 30, 60, 240] { b[tf] = bm.bars(tf) }
    return AnalyzeMarket(bars: b)
}
do {
    let m5 = synth(days: 5, ramps: [(3, 4 * 60, 4 * 60 + 25, 3)])    // +3 between the 04:00 open and 04:25: the Tokyo setup BUYs at 04:30
    let now = tAt(3, 5, 0)
    var s = AnalyzeSettings()
    s.watchTF = ["tokyo": 5]
    let mk = market(from: m5)
    let on = AnalyzeCalc.analyzeAll(mk, s, now: now)
    let r5 = on["watchTokyo|\(5)"]
    check(r5 != nil && r5!.state == 1 && r5!.hasBox && r5!.entry > 0 && r5!.sl > 0 && r5!.tp > 0, "morning: Tokyo setup drawn with entry / SL / reference TP")
    check(r5?.watchOnly == true && r5?.tradesAllowed == false && r5?.isWatchLike == true && r5!.boxLabel.uppercased().contains("WATCH"), "morning: WATCH ONLY while Allow trades is OFF (\(r5?.boxLabel ?? ""))")
    for tf in AnalyzeTF.all {
        let r = on["watchTokyo|\(tf)"]
        check(r != nil && r!.state == 1 && r!.hasBox, "morning: the Tokyo setup is drawn on timeframe \(tf)M too")
    }
    s.watchTrade = ["tokyo"]
    let al = AnalyzeCalc.analyzeAll(mk, s, now: now)["watchTokyo|\(5)"]!
    check(al.tradesAllowed && !al.isWatchLike && al.state == 1 && al.entry == r5!.entry && al.sl == r5!.sl, "morning: Allow trades ON = trading, same levels (\(al.modeText))")
    s.tradeOff = ["watchTokyo": "Auto Trade OFF"]
    let off = AnalyzeCalc.analyzeAll(mk, s, now: now)["watchTokyo|\(5)"]!
    check(off.state == 1 && off.hasBox && off.notTrading == "Auto Trade OFF" && off.isWatchLike && off.boxLabel.uppercased().contains("NOT TRADING"), "morning: Allow ON but Auto Trade OFF = still drawn, NOT TRADING (\(off.boxLabel))")
    s.watchOff = ["tokyo"]
    let hid = AnalyzeCalc.analyzeAll(mk, s, now: now)["watchTokyo|\(5)"]!
    check(hid.state == 0 && hid.watchStatus == "Off", "morning: the Pro tab display switch OFF hides it")
}

// ---------- 1. every method on the XM history: trading off changes nothing but the label ----------
do {
    let hist = BTMarket(m5: bars, spread: spread, source: "XM GOLD")
    let endT = bars.last!.time.timeIntervalSince1970
    var sampled = 0, withSignal = 0, heldBoxes = 0, watchBoxes = 0
    var tradeOffAll: [String: String] = [:]
    for st in AnalyzeStrategy.allCases { tradeOffAll[st.rawValue] = "Power OFF" }
    // 40 sample moments across the last ~200 days, 05:30 .. 10:30 Dubai (inside the morning window)
    for k in 0..<40 {
        let dayT = endT - Double(k) * 5 * 86400 - 3 * 86400
        let day = floor((dayT + 4 * 3600) / 86400)
        let now = day * 86400 - 4 * 3600 + Double(5 * 3600 + 30 * 60 + (k % 6) * 1800)
        guard let i0 = bars.lastIndex(where: { $0.time.timeIntervalSince1970 + 300 <= now }), i0 > 3000 else { continue }
        let slice = Array(bars[(i0 - 2600)...i0])
        _ = hist
        let mk = market(from: slice)
        var s = AnalyzeSettings()
        s.watchTF = [:]
        let a = AnalyzeCalc.analyzeAll(mk, s, now: now)
        var s2 = s; s2.tradeOff = tradeOffAll
        let b = AnalyzeCalc.analyzeAll(mk, s2, now: now)
        sampled += 1
        for (id, ra) in a {
            guard let rb = b[id] else { check(false, "missing \(id)"); continue }
            check(ra.state == rb.state && ra.entry == rb.entry && ra.sl == rb.sl && ra.tp == rb.tp, "trading off must not change the setup of \(id)")
            if ra.state != 0 {
                withSignal += 1
                check(ra.hasBox, "setup of \(id) has entry / SL / TP")
                check(rb.notTrading == "Power OFF" && rb.isWatchLike && rb.boxLabel.uppercased().contains(rb.watchOnly ? "WATCH" : "NOT TRADING"), "trading off marks \(id) (\(rb.boxLabel))")
                if ra.held != nil { heldBoxes += 1; check(ra.boxLabel.uppercased().contains("NOT TRADING"), "held setup \(id) is labelled NOT TRADING (\(ra.boxLabel))") }
                if ra.watchOnly { watchBoxes += 1 }
            } else { check(rb.notTrading == nil, "no setup, no label (\(id))") }
        }
    }
    print("analyze replay: \(sampled) moments, \(withSignal) setups drawn (held by the gate: \(heldBoxes), morning: \(watchBoxes))")
    check(sampled >= 20 && withSignal > 0, "analyze replay found setups to check")
}

// ---------- 4. 4.17.0 Wide SL / TP through the real Analyze scan ----------
do {
    let hist = BTMarket(m5: bars, spread: spread, source: "XM GOLD")
    let H = [5: 400, 15: 400, 30: 400, 60: 400, 240: 400]
    var wideN = 0, same = 0, limitKept = 0
    for st in AnalyzeStrategy.allCases where st.watch == nil && st.structStrategy == nil && st.goldR == nil {
        for tf in [15, 60] {
            let store = SetupLockStore(defaults: UserDefaults(suiteName: "t417")!, key: "t417_\(st.rawValue)_\(tf)_\(UUID().uuidString)")
            let store2 = SetupLockStore(defaults: UserDefaults(suiteName: "t417")!, key: "t417b_\(st.rawValue)_\(tf)_\(UUID().uuidString)")
            var sN = AnalyzeSettings(), sW = AnalyzeSettings(); sN.wide = false; sW.wide = true
            let S = hist.bars(tf), sec = Double(tf * 60), a = S.count - 900
            var firstDone = false
            for i in a..<(a + (tf == 15 ? 500 : 300)) {
                let T = S[i].time.timeIntervalSince1970 + sec
                var b: [Int: [GoldCandle]] = [:]
                for (t, k) in H { b[t] = Array(hist.closedLast(t, at: T, count: k)) }
                let mk = AnalyzeMarket(bars: b)
                _ = AnalyzeCalc.analyze(st, tf: tf, market: mk, settings: sN, lookback: 12, store: store, now: T)
                let rw = AnalyzeCalc.analyze(st, tf: tf, market: mk, settings: sW, lookback: 12, store: store2, now: T)
                let key = "\(st.rawValue)|\(tf)"
                if let w = store2.get(key).setup, w.active, w.signalOpen == S[i].time.timeIntervalSince1970 {
                    let r = abs(w.entry - w.sl)
                    if st.canWide {
                        wideN += 1
                        check(w.wide == true && abs(abs(w.tp - w.entry) - 3 * r) < 0.03, "wide \(key): TP = 3 x SL")
                        check(rw.sl == w.sl && rw.tp == w.tp && rw.entry == w.entry && rw.boxLabel.uppercased().contains("WIDE"), "wide \(key): the box shows the same levels (\(rw.boxLabel))")
                    } else { check(w.wide != true, "\(key) must keep its own SL / TP") }
                    if !firstDone, let n = store.get(key).setup, n.signalOpen == w.signalOpen {
                        firstDone = true; same += 1
                        if st.canWide { check(abs(r - 2 * abs(n.entry - n.sl)) < 0.03 && n.entry == w.entry, "wide \(key): SL = 2 x normal") }
                        // switching Wide OFF must not change the open wide setup
                        _ = AnalyzeCalc.analyze(st, tf: tf, market: mk, settings: sN, lookback: 12, store: store2, now: T)
                        check(store2.get(key).setup?.sl == w.sl && store2.get(key).setup?.tp == w.tp, "switching keeps the open setup \(key)")
                    }
                }
                if st == .fvgCE, let w = store2.get(key).setup, w.active, S[i].time.timeIntervalSince1970 - w.signalOpen > 13 * sec { limitKept += 1 }
            }
        }
    }
    print("wide: \(wideN) wide setups checked, \(same) compared with the normal levels, FVG 50% setups older than 12 candles seen \(limitKept) times")
    check(wideN > 100 && same >= 20 && limitKept > 0, "wide checks found setups")
}

print(fails == 0 ? "ANALYZE CHECKS PASS" : "ANALYZE CHECKS: \(fails) FAILED")
exit(fails == 0 ? 0 : 1)
