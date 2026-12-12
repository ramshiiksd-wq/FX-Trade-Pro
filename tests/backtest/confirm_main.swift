import Foundation
// Linux test for WATCHING -> CONFIRMED (Sources/Confirmation.swift, SetupLock.swift, NewStrategies.confirm).
// Feeds closed candles ONE AT A TIME (as a live feed would) and asserts:
//  (a) one signal per break: a sustained move that keeps closing outside the 20-bar channel issues ONE signal, not one per candle;
//  (b) a signal appears only on the candle AFTER its trigger, and only if that candle confirms; entry = that candle's close;
//  (c) the setup's entry / SL / TP never change while it is active, and no second signal is issued while it is active;
//  (d) on real XM data, the same holds for every one of the six new strategies on every timeframe (last 120 days).
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } }
func bar(_ i: Int, _ o: Double, _ h: Double, _ l: Double, _ c: Double) -> GoldCandle {
    GoldCandle(time: Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * 300), open: o, high: h, low: l, close: c, volume: 100)
}

// ---- synthetic: range, then a long down move that closes below the 20-bar low on many candles in a row ----
var bars: [GoldCandle] = []
var px = 2000.0
for i in 0..<80 { let o = px, c = px + (i % 2 == 0 ? 0.6 : -0.6); bars.append(bar(i, o, max(o, c) + 0.4, min(o, c) - 0.4, c)); px = c }
for i in 80..<110 { let o = px, c = px - 2.5; bars.append(bar(i, o, o + 0.3, c - 0.3, c)); px = c }      // 30 candles, each a new low
func runSustained(riskScale: Double) -> (raw: Int, issued: [Int]) {
    var mem = ConfirmMemory()
    var issuedAt: [Int] = [], triggersRaw = 0
    var snapshot: LockedSetup? = nil
    for n in 1...bars.count {
        let seen = Array(bars[0..<n])
        var trig: PendingTrigger? = nil
        if n >= 22, let s = BreakoutDonchian.signal(bars: seen, timeframeMinutes: 5, isGoldPause: { _ in false }) {
            triggersRaw += 1
            let risk = max(s.riskDistance, 2.0) * riskScale
            trig = PendingTrigger(side: s.side, barOpen: s.barOpen.timeIntervalSince1970, close: s.close, riskDist: risk, tpDist: 2 * risk,
                                  kind: "hold", level: s.side > 0 ? s.channelHigh : s.channelLow, note: "break")
        }
        let before = mem.setup
        let sig = Confirmation.step(&mem, bars: seen, barSec: 300, key: "t|5", expirySec: 12 * 3600, newTrigger: trig)
        if let sig = sig {
            issuedAt.append(n - 1)
            check(abs(sig.entry - seen.last!.close) < 1e-9, "entry is the confirmation candle's close")
            // a second signal may only follow once the first one has hit TP / SL (or expired)
            check(before == nil || SetupLock.resolve(before!, bars: seen).active == false, "no second signal while the first is active")
            snapshot = mem.setup
        }
        if let s = snapshot, let m = mem.setup, SetupLock.resolve(m, bars: seen).active {
            check(m.entry == s.entry && m.sl == s.sl && m.tp == s.tp && m.signalOpen == s.signalOpen, "setup values never change while active (candle \(n))")
        }
    }
    return (triggersRaw, issuedAt)
}
// normal stops: the steep move reaches TP, so a new signal may follow, but never while one is active, and far fewer than break candles
let normal = runSustained(riskScale: 1)
print("synthetic (normal stops): raw break candles \(normal.raw), signals issued \(normal.issued.count) at candles \(normal.issued)")
check(normal.raw >= 25, "the down move produced many raw break candles")
check(normal.issued.count * 4 <= normal.raw, "far fewer signals than break candles (\(normal.issued.count) of \(normal.raw))")
// stops too far to be reached in this move: the whole sustained break is ONE signal
let far = runSustained(riskScale: 100)
print("synthetic (far stops): raw break candles \(far.raw), signals issued \(far.issued.count)")
check(far.issued.count == 1, "one signal for the whole sustained break (got \(far.issued.count))")
check((far.issued.first ?? 0) >= 1, "signal is on a later candle than the trigger")

// ---- a trigger the next candle does NOT confirm never becomes a signal ----
var mem2 = ConfirmMemory()
var b2 = Array(bars[0..<80])
b2.append(bar(80, 1990, 1990.2, 1985, 1986))                    // breakout candle: closes far below the channel
var t2 = BreakoutDonchian.signal(bars: b2, timeframeMinutes: 5, isGoldPause: { _ in false })
check(t2 != nil, "synthetic break detected")
let s2 = t2!
_ = Confirmation.step(&mem2, bars: b2, barSec: 300, key: "t|5", expirySec: 3600,
                      newTrigger: PendingTrigger(side: s2.side, barOpen: s2.barOpen.timeIntervalSince1970, close: s2.close, riskDist: 5, tpDist: 10, kind: "hold", level: s2.channelLow, note: ""))
check(mem2.pending != nil, "watching after the break candle")
b2.append(bar(81, 1986, 1996, 1985.5, 1995))                    // next candle closes back inside the channel: fails to hold
let sig2 = Confirmation.step(&mem2, bars: b2, barSec: 300, key: "t|5", expirySec: 3600, newTrigger: nil)
check(sig2 == nil && mem2.pending == nil && mem2.setup == nil, "failed hold = no signal, watching dropped")

// ---- 3.2.39: the live poll repeats the same closed candle every ~1.5 s: the trigger must survive to the next candle ----
var mem3 = ConfirmMemory()
var b3 = Array(bars[0..<80])
b3.append(bar(80, 1990, 1990.2, 1985, 1986))
let t3 = BreakoutDonchian.signal(bars: b3, timeframeMinutes: 5, isGoldPause: { _ in false })!
let trig3 = PendingTrigger(side: t3.side, barOpen: t3.barOpen.timeIntervalSince1970, close: t3.close, riskDist: 5, tpDist: 10, kind: "follow", note: "")
for _ in 0..<5 {      // same candle, same trigger, cooldown 3 bars (the old code dropped the trigger on the 2nd call)
    _ = Confirmation.step(&mem3, bars: b3, barSec: 300, key: "r|5", expirySec: 3600, cooldownBars: 3, newTrigger: trig3)
}
check(mem3.pending != nil, "repeat polls of the trigger candle keep the pending trigger")
b3.append(bar(81, 1986, 1986.2, 1980, 1981))                    // next candle follows through (SELL)
var issued3 = 0
for _ in 0..<5 { if Confirmation.step(&mem3, bars: b3, barSec: 300, key: "r|5", expirySec: 3600, cooldownBars: 3, newTrigger: nil) != nil { issued3 += 1 } }
check(issued3 == 1, "the confirmation candle issues exactly one signal across repeat polls (got \(issued3))")
print("repeat-poll: trigger kept across 5 polls of its candle, \(issued3) signal on the next candle")

// ---- real data: the six new strategies, one candle at a time ----
let args = CommandLine.arguments
let (m5, pts) = BarData.loadMT5(args[1])
let market = BTMarket(m5: m5, spread: pts.map { $0 * 0.01 }, source: "XM GOLD")
let endT = m5.last!.time.timeIntervalSince1970 + 300
var totalIssued = 0
for st in NewStrategy.allCases {
    for tf in [5, 15, 30, 60, 240] {
        let all = market.bars(tf)
        let from = all.firstIndex { $0.time.timeIntervalSince1970 >= endT - 120 * 86400 } ?? 0
        var mem = ConfirmMemory()
        var snap: LockedSetup? = nil
        var lastIssueOpen = 0.0
        var issued = 0
        let sec = Double(tf * 60)
        for k in from..<all.count {
            let seen = Array(all[max(0, k - 299)...k])
            // closed candles only: the candle k closed before this step
            guard let sig = Optional(NewStrategies.confirm(st, bars: seen, tf: tf, params: st.defaults, now: Date(timeIntervalSince1970: seen.last!.time.timeIntervalSince1970 + sec), mem: &mem)) else { continue }
            let open = seen.last!.time.timeIntervalSince1970
            if let s = sig {
                issued += 1
                if let prev = snap, SetupLock.resolve(prev, bars: seen).active { check(false, "\(st.title) \(tf)M: second signal while the first is active") }
                check(abs(s.close - seen.last!.close) < 1e-9, "\(st.title) \(tf)M: entry = confirmation candle close")
                check(open > lastIssueOpen, "\(st.title) \(tf)M: signals in order")
                lastIssueOpen = open
                snap = mem.setup
            }
            if let sn = snap, let cur = mem.setup, SetupLock.resolve(cur, bars: seen).active {
                check(cur.entry == sn.entry && cur.sl == sn.sl && cur.tp == sn.tp, "\(st.title) \(tf)M: setup values changed while active")
            }
        }
        totalIssued += issued
    }
}
print("real data (120 days, 6 strategies x 5 timeframes): \(totalIssued) confirmed signals issued one candle at a time")

// ---- 3.2.35: the entry is the XM confirmation-candle close; a setup made from other prices is rejected ----
var xmChecked = 0, foreignChecked = 0
func shiftedBars(_ b: [GoldCandle], by d: Double) -> [GoldCandle] {
    b.map { GoldCandle(time: $0.time, open: $0.open + d, high: $0.high + d, low: $0.low + d, close: $0.close + d, volume: $0.volume) }
}
for st in NewStrategy.allCases {
    for tf in [15, 30, 60] {
        let all = market.bars(tf)
        let from = all.firstIndex { $0.time.timeIntervalSince1970 >= endT - 120 * 86400 } ?? 0
        let sec = Double(tf * 60)
        let fut = shiftedBars(all, by: 22.0)                     // futures-like feed: about $22 above the XM price level
        var memXM = ConfirmMemory(), memFut = ConfirmMemory()
        var gotFut = false
        for k in from..<all.count {
            let seen = Array(all[max(0, k - 299)...k]), seenF = Array(fut[max(0, k - 299)...k])
            let now = Date(timeIntervalSince1970: seen.last!.time.timeIntervalSince1970 + sec)
            if let s = NewStrategies.confirm(st, bars: seen, tf: tf, params: st.defaults, now: now, mem: &memXM) {
                xmChecked += 1
                // entry == the XM close of the confirmation candle (the candle that opened at mem.setup.signalOpen)
                let c = seen.first { abs($0.time.timeIntervalSince1970 - memXM.setup!.signalOpen) < 0.5 }!
                check(abs(memXM.setup!.entry - c.close) < 1e-9 && abs(s.close - c.close) < 1e-9, "\(st.title) \(tf)M: entry is the XM confirmation close")
                check(SourceGuard.consistent(memXM, bars: seen), "\(st.title) \(tf)M: XM setup is consistent with XM bars")
            }
            if !gotFut, NewStrategies.confirm(st, bars: seenF, tf: tf, params: st.defaults, now: now, mem: &memFut) != nil {
                gotFut = true
                foreignChecked += 1
                check(SourceGuard.consistent(memFut, bars: seenF), "\(st.title) \(tf)M: futures setup matches futures bars")
                check(!SourceGuard.consistent(memFut, bars: seen), "\(st.title) \(tf)M: a setup made on futures prices is rejected on XM bars")
            }
        }
    }
}
check(xmChecked > 50 && foreignChecked >= 6, "enough signals to test source guard (\(xmChecked), \(foreignChecked))")
// the reported case: SELL 3775.40 confirmed on a futures candle; the XM candle at that time closed 3762.40
do {
    var m = ConfirmMemory()
    m.setup = LockedSetup(key: "x|30", side: -1, entry: 3775.40, sl: 3791.07, tp: 3744.07, signalOpen: 1_700_000_000, barSec: 1800, expiresAt: 1_700_090_000, reason: "")
    let xm = [GoldCandle(time: Date(timeIntervalSince1970: 1_700_000_000), open: 3764, high: 3765, low: 3760.8, close: 3762.40, volume: 1)]
    check(!SourceGuard.consistent(m, bars: xm), "the 3775.40 setup is dropped when the XM candle closed 3762.40")
    check(SourceGuard.consistent(m, bars: []), "nothing to compare against = not rejected")
}
print("source guard: \(xmChecked) XM signals have entry == XM confirmation close; \(foreignChecked) futures-price setups rejected on XM bars")
print(failures == 0 ? "CONFIRMATION TESTS: all passed" : "CONFIRMATION TESTS FAILED: \(failures)")
exit(failures == 0 ? 0 : 1)
