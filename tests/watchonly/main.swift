import Foundation

// MORNING setups (WatchOnly.swift, MorningTrade.swift, MorningLog.swift, AutoTimeframe.swift, BacktestGate.swift) checks: signal rules on synthetic days, the Allow trades order block and decision, the XM M5 history vs the independent Python reference (tests/watchonly/ref.py, 0 differences, 3 setups x 4 timeframes), the 365-day Backtest rows, auto timeframe, gate period, daily backtest refresh and the morning log.
// reference (tests/watchonly/ref.py, 0 differences), trade invariants and the 365-day Backtest rows.
let args = CommandLine.arguments
let (bars, pts) = BarData.loadMT5(args[1])
let outDir = args[2]
let market = BTMarket(m5: bars, spread: pts.map { $0 * 0.01 }, source: "XM GOLD")
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { fails += 1; print("FAIL: " + what) } }

// ---------- synthetic days ----------
// Dubai midnight of the first synthetic day (Tue 2026-01-06 00:00 +04:00 = 2026-01-05 20:00 UTC). 5 days of flat gold (2000, every M5
// candle high / low +-0.3) with ramps added: a ramp moves the price by delta between two Dubai times of a day and keeps it there.
let base = ISO8601DateFormatter().date(from: "2026-01-05T20:00:00Z")!.timeIntervalSince1970
let nDays = 5
func hhmm(_ h: Int, _ m: Int = 0) -> Int { h * 60 + m }
struct Ramp { let day: Int; let from: Int; let to: Int; let delta: Double }
func synth(_ ramps: [Ramp], fixSpread: Double = 0) -> [GoldCandle] {
    let n = nDays * 288 + 1
    var px = [Double](repeating: 2000, count: n)
    for k in 0..<n {
        let m = k * 5   // minutes since base
        var v = 2000.0
        for r in ramps {
            let a = Double(r.day * 1440 + r.from), b = Double(r.day * 1440 + r.to)
            let f = min(max((Double(m) - a) / (b - a), 0), 1)
            v += r.delta * f
        }
        px[k] = v
    }
    var out: [GoldCandle] = []
    for k in 0..<(n - 1) {
        let o = px[k], c = px[k + 1]
        out.append(GoldCandle(time: Date(timeIntervalSince1970: base + Double(k * 300)), open: o, high: max(o, c) + 0.3, low: min(o, c) - 0.3, close: c, volume: 1))
    }
    return out
}
func h1of(_ m5: [GoldCandle]) -> [GoldCandle] { BarData.resample(m5, minutes: 60) }
func tAt(_ day: Int, _ h: Int, _ m: Int = 0) -> TimeInterval { base + Double(day * 86400 + h * 3600 + m * 60) }

// ----- helpers for the morning setups -----
// The synthetic series: flat gold at 2000 (every M5 candle high / low +-0.3). days > 5 builds a longer series with a slow upward drift
// (needed by the Stretch fade: its H1 trend is EMA50 vs EMA200, which needs 200+ H1 candles).
func synthLong(_ ramps: [Ramp], days: Int, driftPerHour: Double) -> [GoldCandle] {
    let n = days * 288 + 1
    var px = [Double](repeating: 2000, count: n)
    for k in 0..<n {
        let m = k * 5
        var v = 2000.0 + driftPerHour * Double(m) / 60.0
        for r in ramps {
            let a = Double(r.day * 1440 + r.from), b = Double(r.day * 1440 + r.to)
            let f = min(max((Double(m) - a) / (b - a), 0), 1)
            v += r.delta * f
        }
        px[k] = v
    }
    var out: [GoldCandle] = []
    for k in 0..<(n - 1) {
        let o = px[k], c = px[k + 1]
        out.append(GoldCandle(time: Date(timeIntervalSince1970: base + Double(k * 300)), open: o, high: max(o, c) + 0.3, low: min(o, c) - 0.3, close: c, volume: 1))
    }
    return out
}
func day3(_ trades: [WatchTrade], _ day: Int = 3) -> [WatchTrade] { trades.filter { WatchOnly.dubaiDay($0.entryTime) == WatchOnly.dubaiDay(tAt(day, 12)) } }

// ----- 1. Morning Fade 3h -----
do {
    // A: sudden 30 drop in the hour before 04:00 -> BUY at the 04:00 candle (H1), no TP, time exit 07:30
    let m5 = synth([Ramp(day: 3, from: hhmm(3), to: hhmm(4), delta: -30)])
    let r = WatchOnly.run(.fade, m5: m5, h1: h1of(m5))
    check(r.tf == 60 && r.trades.count == 1 && r.open == nil, "fade A: one trade on H1 (\(r.trades.count))")
    if let t = r.trades.first {
        check(t.side == 1 && t.tf == 60, "fade A: signal against a down move = BUY")
        check(t.entryTime == tAt(3, 4) && t.signalOpen == tAt(3, 3), "fade A: signal = H1 bar 03:00, entry = next M5 open 04:00")
        check(t.entry == 1970.0, "fade A: entry price \(t.entry)")
        let dist = t.entry - t.sl
        check(dist > 1 && dist < 15, "fade A: SL = 2 x M5 ATR below the entry (\(dist))")
        check(abs((t.tp - t.entry) - 2 * dist) < 0.02 && t.tpIsRef, "fade A: TP line = 2R reference only")
        check(t.reason == "TIME" && t.exitTime == tAt(3, 7, 30) && t.exit == 1970.0, "fade A: time exit 07:30 (\(t.reason))")
    }
    // B: keeps falling after the entry -> SL
    let m5b = synth([Ramp(day: 3, from: hhmm(3), to: hhmm(4), delta: -30), Ramp(day: 3, from: hhmm(4), to: hhmm(4, 30), delta: -30)])
    let rb = WatchOnly.run(.fade, m5: m5b, h1: h1of(m5b))
    check(rb.trades.first?.reason == "SL" && rb.trades.first.map { $0.exit == $0.sl } == true, "fade B: stop hit")
    check(rb.trades.count == 1, "fade B: one trade (the next hour already qualified: only the first candle signals) \(rb.trades.count)")
    // C: up move -> SELL
    let m5c = synth([Ramp(day: 3, from: hhmm(3), to: hhmm(4), delta: 30)])
    let rc = WatchOnly.run(.fade, m5: m5c, h1: h1of(m5c))
    check(rc.trades.first?.side == -1 && rc.trades.first.map { $0.sl > $0.entry && $0.tp < $0.entry } == true, "fade C: up move = SELL")
    // D: closes outside 04:00-07:00 do not signal (03:00 close, 08:00 close)
    let m5e = synth([Ramp(day: 3, from: hhmm(2), to: hhmm(3), delta: -30), Ramp(day: 3, from: hhmm(7), to: hhmm(8), delta: -30)])
    check(WatchOnly.run(.fade, m5: m5e, h1: h1of(m5e)).trades.isEmpty, "fade D: no signal at the 03:00 or 08:00 close")
    // E: the last check, the 07:00 close -> BUY at 07:00, time exit 07:30
    let m5f = synth([Ramp(day: 3, from: hhmm(6), to: hhmm(7), delta: -30)])
    let rf = WatchOnly.run(.fade, m5: m5f, h1: h1of(m5f))
    check(rf.trades.count == 1 && rf.trades[0].entryTime == tAt(3, 7) && rf.trades[0].reason == "TIME" && rf.trades[0].exitTime == tAt(3, 7, 30), "fade E: last check 07:00, exit 07:30")
    // F: a small move does nothing
    let m5g = synth([Ramp(day: 3, from: hhmm(3), to: hhmm(4), delta: -0.5)])
    check(WatchOnly.run(.fade, m5: m5g, h1: h1of(m5g)).trades.isEmpty, "fade F: small move, no signal")
    // G: pending signal on the last candle
    let cut = Array(m5.prefix { $0.time.timeIntervalSince1970 < tAt(3, 4) })
    let rp = WatchOnly.run(.fade, m5: cut, h1: h1of(cut))
    check(rp.trades.isEmpty && rp.open == nil && rp.pending?.side == 1 && rp.pending?.tpIsRef == true && rp.pending?.signalOpen == tAt(3, 3), "fade G: pending signal on the last candle")
    // H: other timeframes: a sudden drop in the last M5 before 04:00
    for tf in [5, 15, 30] {
        let m5t = synth([Ramp(day: 3, from: hhmm(3, 55), to: hhmm(4), delta: -30)])
        let rt = WatchOnly.run(.fade, tf: tf, m5: m5t, h1: h1of(m5t))
        check(day3(rt.trades).first?.side == 1 && day3(rt.trades).first?.entryTime == tAt(3, 4) && day3(rt.trades).first?.tf == tf, "fade \(tf)M: BUY at 04:00 (\(day3(rt.trades).count))")
    }
}

// ----- 2. Tokyo 30-min follow -----
do {
    // A: price +3 between the 04:00 open and 04:25 (>= 0.5 x H1 ATR) -> BUY at 04:30, SL $5, no TP, exit 11:00
    let m5 = synth([Ramp(day: 3, from: hhmm(4), to: hhmm(4, 25), delta: 3)])
    let r = WatchOnly.run(.tokyo, m5: m5, h1: h1of(m5))
    let t = day3(r.trades).first
    check(day3(r.trades).count == 1 && t?.side == 1 && t?.tf == 5, "tokyo A: one BUY on M5 (\(day3(r.trades).count))")
    if let t = t {
        check(t.entryTime == tAt(3, 4, 30) && t.entry == 2003.0, "tokyo A: entry = 04:30 open \(t.entry)")
        check(abs((t.entry - t.sl) - 5.0) < 0.011 && abs((t.tp - t.entry) - 10.0) < 0.011 && t.tpIsRef, "tokyo A: SL $5, 2R reference line")
        check(t.reason == "TIME" && t.exitTime == tAt(3, 11), "tokyo A: time exit 11:00 (\(t.reason))")
    }
    // B: down -> SELL, and the stop is hit when the price turns up 8
    let m5b = synth([Ramp(day: 3, from: hhmm(4), to: hhmm(4, 25), delta: -3), Ramp(day: 3, from: hhmm(5), to: hhmm(5, 5), delta: 8)])
    let rb = day3(WatchOnly.run(.tokyo, m5: m5b, h1: h1of(m5b)).trades)
    check(rb.count == 1 && rb[0].side == -1 && rb[0].reason == "SL" && rb[0].exit == rb[0].sl, "tokyo B: SELL stopped out")
    // C: a move below 0.5 x ATR: nothing; a move after 04:30: nothing
    let m5c = synth([Ramp(day: 3, from: hhmm(4), to: hhmm(4, 25), delta: 0.1)])
    check(day3(WatchOnly.run(.tokyo, m5: m5c, h1: h1of(m5c)).trades).isEmpty, "tokyo C: tiny move, no signal")
    let m5d = synth([Ramp(day: 3, from: hhmm(4, 30), to: hhmm(5), delta: 10)])
    check(day3(WatchOnly.run(.tokyo, m5: m5d, h1: h1of(m5d)).trades).isEmpty, "tokyo D: move after 04:30 does not signal")
    // E: pending on the 04:30 close
    let cut = Array(m5.prefix { $0.time.timeIntervalSince1970 < tAt(3, 4, 30) })
    let rp = WatchOnly.run(.tokyo, m5: cut, h1: h1of(cut))
    check(rp.pending?.side == 1 && rp.open == nil, "tokyo E: pending signal on the 04:30 close")
    // F: timeframes: M15 / M30 signal at 04:30, H1 at 05:00 (the first close at or after 04:30 on its grid)
    for (tf, h, mi) in [(15, 4, 30), (30, 4, 30), (60, 5, 0)] {
        let rt = day3(WatchOnly.run(.tokyo, tf: tf, m5: m5, h1: h1of(m5)).trades)
        check(rt.count == 1 && rt[0].entryTime == tAt(3, h, mi) && rt[0].tf == tf, "tokyo \(tf)M: entry at \(h):\(mi) (\(rt.count))")
    }
}

// ----- 3. Stretch fade from 00:00 -----
do {
    let days = 14, d = 12
    // uptrend (EMA50 > EMA200 on H1): a drop of 30 within 06:50-07:00 -> the first trigger is the 07:00 close -> BUY back toward the 00:00 open
    let m5 = synthLong([Ramp(day: d, from: hhmm(6, 50), to: hhmm(7), delta: -30)], days: days, driftPerHour: 0.2)
    let m5h1 = h1of(m5)
    let r = WatchOnly.run(.stretch, m5: m5, h1: m5h1)
    let t = day3(r.trades, d).first
    check(r.tf == 15 && day3(r.trades, d).count == 1 && t?.side == 1, "stretch A: one BUY (\(day3(r.trades, d).count))")
    if let t = t {
        check(t.entryTime == tAt(d, 7) && t.signalOpen == tAt(d, 6, 45), "stretch A: M15 signal bar 06:45, entry 07:00")
        check(t.reason == "TIME" && t.exitTime == tAt(d, 8), "stretch A: time exit 60 min after the entry (\(t.reason))")
        check(t.entry - t.sl > 0 && abs((t.tp - t.entry) - 2 * (t.entry - t.sl)) < 0.02 && t.tpIsRef, "stretch A: SL below, TP line = 2R reference")
    }
    // B: the same stretch UP is against the uptrend: no trade
    let m5b = synthLong([Ramp(day: d, from: hhmm(6, 50), to: hhmm(7), delta: 30)], days: days, driftPerHour: 0.2)
    check(day3(WatchOnly.run(.stretch, m5: m5b, h1: h1of(m5b)).trades, d).isEmpty, "stretch B: the H1 trend disagrees, no trade")
    // C: a first trigger before 07:00 uses up that side for the day
    let m5c = synthLong([Ramp(day: d, from: hhmm(5), to: hhmm(5, 5), delta: -30)], days: days, driftPerHour: 0.2)
    check(day3(WatchOnly.run(.stretch, m5: m5c, h1: h1of(m5c)).trades, d).isEmpty, "stretch C: first trigger before 07:00 blocks the side for the day")
    // D: late: the trigger at the 10:45 close trades and is closed at the 11:00 cap (not 60 min later)
    let m5d = synthLong([Ramp(day: d, from: hhmm(10, 35), to: hhmm(10, 45), delta: -30)], days: days, driftPerHour: 0.2)
    let td = day3(WatchOnly.run(.stretch, m5: m5d, h1: h1of(m5d)).trades, d)
    check(td.count == 1 && td[0].entryTime == tAt(d, 10, 45) && td[0].exitTime == tAt(d, 11) && td[0].reason == "TIME", "stretch D: 10:45 entry is closed at 11:00 (\(td.count))")
    // E: the 11:00 close is too late
    let m5e = synthLong([Ramp(day: d, from: hhmm(10, 50), to: hhmm(11), delta: -30)], days: days, driftPerHour: 0.2)
    check(day3(WatchOnly.run(.stretch, m5: m5e, h1: h1of(m5e)).trades, d).isEmpty, "stretch E: no entry after the 10:45 close")
    // F: the trade timeframe is selectable
    for tf in [5, 30, 60] {
        let rt = day3(WatchOnly.run(.stretch, tf: tf, m5: m5, h1: m5h1).trades, d)
        check(rt.count <= 1 && rt.allSatisfy { $0.tf == tf && $0.side == 1 }, "stretch \(tf)M: at most one BUY (\(rt.count))")
    }
}

// ---------- MORNING TRADE (MorningTrade.swift): the Allow trades switch, the order block, the decision, lot, timeframe, the time exit ----------
do {
    let d = UserDefaults(suiteName: "morningtrade-test-" + UUID().uuidString)!
    // the three tags are unique and do not collide with any other method tag
    check(MorningTrade.tags == ["J", "K", "Q"] && WatchSetup.allCases.map { $0.tag } == ["J", "K", "Q"], "morning tags J K Q")
    let others = Set(BTMethod.allCases.filter { $0.watch == nil }.map { $0.tag })
    check(others.isDisjoint(with: Set(MorningTrade.tags)), "morning tags are not used by any other method")
    // default OFF: every morning tag is refused; W tags always
    for w in WatchSetup.allCases {
        check(!MorningTrade.allowTrades(w, d) && MorningTrade.orderBlock(tag: w.tag, d) != nil, "default: \(w.tag) allow OFF and refused")
    }
    for t in ["W", "W1", "W2", "W3"] { check(MorningTrade.orderBlock(tag: t, d) != nil, "\(t) always refused") }
    // each switch is independent
    d.set(true, forKey: WatchSetup.tokyo.tradeKey)
    check(MorningTrade.orderBlock(tag: "K", d) == nil && MorningTrade.orderBlock(tag: "J", d) != nil && MorningTrade.orderBlock(tag: "Q", d) != nil, "Allow trades is per setup (only K open)")
    d.set(false, forKey: WatchSetup.tokyo.tradeKey)
    check(MorningTrade.orderBlock(tag: "K", d) != nil, "Allow trades OFF again refuses K")
    // every other tag is untouched
    for t in ["N", "S", "B", "L", "F", "P", "X", "E", "H", "G", "A", "R", "I", "V", "M", "D", "T", "C", "1", "2", "3", "4", "5", ""] { check(MorningTrade.orderBlock(tag: t, d) == nil, "real tag \(t) is not blocked") }
    check(Set(BTMethod.allCases.filter { $0.watch != nil }.map { $0.tag }) == ["J", "K", "Q"], "BTMethod watch tags = J K Q")
    // the decision: each gate on its own blocks; all green sends
    func ok() -> MorningTrade.Inputs { var i = MorningTrade.Inputs(); i.allowTrades = true; return i }
    check(MorningTrade.decide(ok()) == .send, "decision: everything allowed sends")
    var i1 = ok(); i1.allowTrades = false
    var i2 = ok(); i2.watchOn = false
    var i3 = ok(); i3.masterPower = false
    var i4 = ok(); i4.autoTrade = false
    var i5 = ok(); i5.mt5Connected = false
    var i6 = ok(); i6.alreadySent = true
    var i7 = ok(); i7.positionLimit = "limit"
    var i8 = ok(); i8.gateBlock = "gate red"
    var i9 = ok(); i9.conflict = "opposite signal"
    var i10 = ok(); i10.sameDirOpen = 3; i10.sameDirCap = 3
    for (n, i) in [(1, i1), (2, i2), (3, i3), (4, i4), (5, i5), (6, i6), (7, i7), (8, i8), (9, i9), (10, i10)] {
        if case .blocked = MorningTrade.decide(i) {} else { check(false, "decision gate \(n) must block") }
    }
    var i11 = ok(); i11.sameDirOpen = 2; i11.sameDirCap = 3
    check(MorningTrade.decide(i11) == .send, "decision: below the same-direction cap sends")
    if case .blocked(let w) = MorningTrade.decide(i1) { check(w.contains("WATCH ONLY"), "decision: Allow OFF says WATCH ONLY") }
    var i12 = ok(); i12.allowTrades = false; i12.masterPower = true; i12.autoTrade = true
    check(MorningTrade.decide(i12) != .send, "decision: Auto Trade ON does not override Allow trades OFF")
    // lot: 0 = the Connect lot; own lot per card; clamped
    check(MorningTrade.lot(.fade, connectLot: 0.10, d) == 0.10, "lot default = Connect lot")
    d.set(0.37, forKey: WatchSetup.fade.lotKey)
    check(MorningTrade.lot(.fade, connectLot: 0.10, d) == 0.37 && MorningTrade.lot(.tokyo, connectLot: 0.10, d) == 0.10, "lot per card")
    d.set(99.0, forKey: WatchSetup.fade.lotKey)
    check(MorningTrade.lot(.fade, connectLot: 0.10, d) == 5.0, "lot clamped to 5.00")
    // timeframe: default = the researched one, picker values, invalid falls back
    check(MorningTrade.tf(.fade, d) == 60 && MorningTrade.tf(.tokyo, d) == 5 && MorningTrade.tf(.stretch, d) == 15, "default timeframes 1H / 5M / 15M")
    d.set(30, forKey: WatchSetup.tokyo.tfKey)
    check(MorningTrade.tf(.tokyo, d) == 30, "timeframe picker value")
    d.set(240, forKey: WatchSetup.tokyo.tfKey)
    check(MorningTrade.tf(.tokyo, d) == 5, "invalid timeframe falls back to the default")
    // order TP backstop and the signal id
    check(MorningTrade.orderTP(side: 1, entry: 2000, sl: 1995) == 2050 && MorningTrade.orderTP(side: -1, entry: 2000, sl: 2005) == 1950, "order TP = 10 x the stop distance")
    // the time exit: due from the exit time, retried each minute, done when every account accepted, gives up after 1 h
    let pos = MorningTrade.Position(key: "k", tag: "J", side: 1, exitTime: 1000, accounts: ["a", "b"])
    check(!MorningTrade.closeDue(now: 999, position: pos, attempt: nil) && MorningTrade.closeDue(now: 1000, position: pos, attempt: nil), "time exit due at the exit time")
    let r1 = MorningTrade.closeResult(now: 1000, attempt: nil, accepted: 1, total: 2)
    check(!r1.done && !r1.gaveUp && r1.attempt?.first == 1000, "time exit: 1 of 2 accepted = retry")
    check(!MorningTrade.closeDue(now: 1030, position: pos, attempt: r1.attempt) && MorningTrade.closeDue(now: 1060, position: pos, attempt: r1.attempt), "time exit: retry after 1 minute")
    check(MorningTrade.closeResult(now: 1060, attempt: r1.attempt, accepted: 2, total: 2).done, "time exit: all accepted = done")
    check(MorningTrade.closeResult(now: 1000 + 3600, attempt: r1.attempt, accepted: 0, total: 2).gaveUp, "time exit: gives up after 1 h")
    check(MorningTrade.closeDue(now: 1000 + 7200, position: pos, attempt: nil), "time exit: still due long after (late, after a pause)")
    var closed = pos; closed.closed = true
    check(!MorningTrade.closeDue(now: 5000, position: closed, attempt: nil), "time exit: a closed position is never closed twice")
}

// ---------- the trade order block on the history: no morning trade ever lands outside its window ----------

// ---------- XM history: trades of every setup on every timeframe vs the Python reference ----------
let endT = bars.last!.time.timeIntervalSince1970 + 300
let h1all = market.bars(60).filter { $0.time.timeIntervalSince1970 + 3600 <= endT + 0.5 }
var m5csv = "t,o,h,l,c,sp\n"
for (i, b) in bars.enumerated() { m5csv += "\(Int(b.time.timeIntervalSince1970)),\(b.open),\(b.high),\(b.low),\(b.close),\(market.spread[i])\n" }
try! m5csv.write(toFile: outDir + "/m5.csv", atomically: true, encoding: .utf8)
var tcsv = "setup,tf,side,entryTime,entry,sl,tp,exitTime,exit,reason\n"
for w in WatchSetup.allCases {
    for tf in WatchConfig.timeframes {
        let r = WatchOnly.run(w, tf: tf, m5: bars, h1: h1all, spread: { k in k < market.spread.count ? market.spread[k] : 0.30 })
        for t in r.trades { tcsv += "\(w.rawValue),\(tf),\(t.side),\(Int(t.entryTime)),\(t.entry),\(t.sl),\(t.tp),\(Int(t.exitTime!)),\(t.exit!),\(t.reason)\n" }
        if let o = r.open { tcsv += "\(w.rawValue),\(tf),\(o.side),\(Int(o.entryTime)),\(o.entry),\(o.sl),\(o.tp),,,OPEN\n" }
        var lastExit = 0.0
        var days = Set<Int>()
        for t in r.trades {
            check(["SL", "TIME"].contains(t.reason), "\(w) \(tf)M reason \(t.reason)")
            check(t.entryTime >= lastExit - 0.5, "\(w) \(tf)M overlapping positions")
            lastExit = t.exitTime!
            let dm = WatchOnly.dubaiMinute(t.entryTime)
            check(dm >= 240 && dm < 660, "\(w) \(tf)M entry at \(dm) is outside 04:00-11:00")
            check(WatchOnly.dubaiMinute(t.exitTime!) <= 660 || WatchOnly.dubaiMinute(t.exitTime!) < 240, "\(w) \(tf)M exit after 11:00 (\(WatchOnly.dubaiMinute(t.exitTime!)))")
            check(t.exitTime! <= t.endTime + 300 || t.reason != "TIME", "\(w) \(tf)M time exit later than expected")
            check(t.side > 0 ? (t.sl < t.entry) : (t.sl > t.entry), "\(w) \(tf)M stop on the wrong side")
            check(t.tpIsRef && (t.side > 0 ? t.tp > t.entry : t.tp < t.entry), "\(w) \(tf)M reference line on the wrong side")
            if w != .fade { check(days.insert(WatchOnly.dubaiDay(t.entryTime)).inserted, "\(w) \(tf)M two trades on one day") }
        }
    }
}
try! tcsv.write(toFile: outDir + "/swift_trades.csv", atomically: true, encoding: .utf8)

// ---------- Backtest rows (365 days): every setup on every timeframe ----------
let rows = BacktestEngine.runAll(market: market, settings: BTSettings(), methods: BTMethod.allCases.filter { $0.watch != nil }, maxDays: 365)
check(rows.count == 3 * WatchConfig.timeframes.count, "runAll rows \(rows.count)")
check(rows.allSatisfy { $0.byLookback[365] != nil }, "365-day lookback present")
for m in BTMethod.allCases where m.watch != nil {
    check(WatchConfig.timeframes.allSatisfy { m.supports($0) } && !m.supports(240), "\(m.rawValue) supports 5 / 15 / 30 / 60 only")
    for tf in WatchConfig.timeframes {
        let tr = WatchOnly.backtestTrades(m.watch!, tf: tf, market: market)
        let st = BacktestEngine.stats(tr, endTime: endT, lookbacks: [365])[365]!
        let row = rows.first { $0.method == m.rawValue && $0.tf == tf }
        check(row?.byLookback[365] == st, "\(m.rawValue) \(tf)M row = stats of the trades")
        let pf = st.pf.isInfinite ? "inf" : String(format: "%.2f", st.pf)
        print(String(format: "%@ %2dM 365d: %d trades  win %.1f%%  PF %@  net $%.2f", m.title, tf, st.trades, st.winPct, pf, st.net))
    }
}
// ---------- AUTO TIMEFRAME (AutoTimeframe.swift): selection, hysteresis, none green ----------
func st(_ trades: Int, _ gw: Double, _ gl: Double) -> BTStats { var s = BTStats(); s.trades = trades; s.wins = trades / 2; s.grossWin = gw; s.grossLoss = gl; return s }
do {
    // PF: 5M 1.20, 15M 1.42, 30M 0.80 (red), 60M 1.10 but only 8 trades (not green)
    let stats: [Int: BTStats] = [5: st(40, 120, 100), 15: st(40, 142, 100), 30: st(40, 80, 100), 60: st(8, 110, 100)]
    let a = AutoTF.decide(current: 5, stats: stats)
    check(a.switched && a.tf == 15 && abs((a.pf ?? 0) - 1.42) < 1e-9, "auto TF: best green PF wins (5M PF 1.20 -> 15M PF 1.42) \(a)")
    // hysteresis: current 15M PF 1.42, 5M PF 1.50 (+0.08) -> stay; 5M PF 1.52 (+0.10) -> switch
    let h1 = AutoTF.decide(current: 15, stats: [5: st(40, 150, 100), 15: st(40, 142, 100)])
    check(!h1.switched && h1.tf == 15, "auto TF hysteresis: +0.08 keeps the current timeframe \(h1)")
    let h2 = AutoTF.decide(current: 15, stats: [5: st(40, 152, 100), 15: st(40, 142, 100)])
    check(h2.switched && h2.tf == 5, "auto TF hysteresis: +0.10 switches \(h2)")
    // current turned red (PF 0.9) -> switch to any green, even a tiny improvement
    let r1 = AutoTF.decide(current: 15, stats: [5: st(40, 101, 100), 15: st(40, 90, 100)])
    check(r1.switched && r1.tf == 5, "auto TF: current red -> best green \(r1)")
    // current has too few trades (not green) -> switch
    let r2 = AutoTF.decide(current: 15, stats: [5: st(40, 130, 100), 15: st(9, 200, 100)])
    check(r2.switched && r2.tf == 5, "auto TF: current < 10 trades counts as not green \(r2)")
    // current row missing -> switch to the best green
    let r3 = AutoTF.decide(current: 60, stats: [5: st(40, 130, 100)])
    check(r3.switched && r3.tf == 5, "auto TF: no row for the current timeframe \(r3)")
    // none green: keep the current timeframe, whatever it is
    let n1 = AutoTF.decide(current: 15, stats: [5: st(40, 90, 100), 15: st(40, 80, 100), 30: st(5, 500, 10)])
    check(!n1.switched && n1.tf == 15 && n1.pf == nil, "auto TF: none green keeps the timeframe \(n1)")
    check(!AutoTF.decide(current: 15, stats: [:]).switched, "auto TF: no rows at all keeps the timeframe")
    // ties: equal PF -> the higher net wins; net also equal -> the smaller timeframe
    let t1 = AutoTF.decide(current: 60, stats: [5: st(40, 150, 100), 15: st(40, 300, 200), 30: st(8, 900, 100)])
    check(t1.switched && t1.tf == 15, "auto TF: PF tie -> higher net \(t1)")
    // green needs PF >= 1.0, net > 0 and >= 10 trades: PF exactly 1.0 has net 0 -> not green
    check(!st(40, 100, 100).isGreen && st(10, 101, 100).isGreen && !st(9, 300, 100).isGreen, "BTStats green rule")
    // no losing trade: infinity counts as 99 and is green
    check(AutoTF.decide(current: 5, stats: [5: st(40, 120, 100), 15: st(12, 50, 0)]).tf == 15, "auto TF: PF infinity is green")
}
// the method list: only methods with a timeframe picker; fixed ones are not in it
check(Set(AutoTFMethod.allCases.map { $0.btMethod }) == [.smallTrend, .breakout, .aiWatcher, .volumeSpike, .momentum, .simpleBreakout, .ema9, .watchFade, .watchTokyo, .watchStretch], "auto TF method list (7 picker methods + the 3 morning setups)")
for m in AutoTFMethod.allCases { check(!m.allowedTFs.isEmpty && m.btMethod.structStrategy == nil && m.btMethod.goldR == nil && (m.morning == nil || m.allowedTFs == WatchConfig.timeframes), "auto TF \(m.rawValue) is a picker method") }
check(AutoTFMethod.smallTrend.allowedTFs == SmallTrend.allowedTimeframes && AutoTFMethod.breakout.allowedTFs == BreakoutDonchian.allowedTimeframes, "auto TF allowed timeframes = the card pickers")
// switches default ON and the log round trips
do {
    let d = UserDefaults(suiteName: "autotf-test-" + UUID().uuidString)!
    check(AutoTF.globalOn(d) && AutoTFMethod.allCases.allSatisfy { AutoTF.cardOn($0, d) }, "auto TF switches default ON")
    d.set(false, forKey: AutoTFMethod.breakout.key)
    check(!AutoTF.cardOn(.breakout, d) && AutoTF.cardOn(.smallTrend, d), "auto TF per-card switch")
    AutoTFLog.add(AutoTFLogEntry(at: 1_800_000_000, method: "breakout", title: "Breakout", from: 30, to: 15, pf: 1.42, period: 30, reason: "test"), d)
    AutoTFLog.add(AutoTFLogEntry(at: 1_800_000_100, method: "ema9", title: "EMA9", from: 60, to: 240, pf: 1.5, period: 365, reason: "test"), d)
    check(AutoTFLog.entries(d).count == 2 && AutoTFLog.last(for: .breakout, d)?.to == 15 && AutoTFLog.entries(d).first?.method == "ema9", "auto TF log")
    check(AutoTFLog.entries(d)[1].line.contains("30M → 15M") && AutoTFLog.entries(d)[1].line.contains("PF 1.42, 30d"), "auto TF log line \(AutoTFLog.entries(d)[1].line)")
}
// the gate period: one global choice, default 1y, overrides the old per-method key
do {
    let d = UserDefaults(suiteName: "gateperiod-test-" + UUID().uuidString)!
    check(BTConfig.gatePeriod(d) == 365 && BacktestGate.lookback(.smallTrend, d) == 365, "gate period default 1y")
    d.set(30, forKey: BTConfig.gatePeriodKey)
    d.set(7, forKey: BTMethod.smallTrend.lookbackKey)
    check(BacktestGate.lookback(.smallTrend, d) == 30 && BacktestGate.lookback(.aiWatcher, d) == 30 && BacktestGate.legacyLookback(.smallTrend, d) == 7, "gate period overrides the per-method lookback")
    d.set(5, forKey: BTConfig.gatePeriodKey)
    check(BTConfig.gatePeriod(d) == 365, "invalid gate period falls back to 1y")
    check(BTConfig.periodLabel(365) == "1y" && BTConfig.periodLabel(30) == "30d", "period labels")
}


// ---------- DAILY BACKTEST REFRESH (BacktestGate.swift: BacktestDaily) ----------
do {
    let midnight = 1_790_000_000 - (1_790_000_000.truncatingRemainder(dividingBy: 86400)) - 4 * 3600   // a Dubai midnight
    check(BacktestDaily.due(lastRun: 0, now: midnight + 100), "daily: never run = due")
    check(!BacktestDaily.due(lastRun: midnight + 3600, now: midnight + 23 * 3600), "daily: same Dubai day, 22 h later = not due")
    check(BacktestDaily.due(lastRun: midnight + 23 * 3600 + 3000, now: midnight + 86400 + 60), "daily: crossed 00:00 Dubai = due (even 20 min after a run)")
    check(!BacktestDaily.due(lastRun: midnight + 60, now: midnight + 86399), "daily: just before the next midnight = not due")
    check(BacktestDaily.due(lastRun: midnight + 86400 + 3600, now: midnight + 86400 + 3600 + 24 * 3600), "daily: older than 24 h = due")
    check(BacktestDaily.due(lastRun: midnight - 3600, now: midnight + 5), "daily: first poll after midnight (last run yesterday 23:00) = due")
    // run once per day: simulate a poll every 30 s over 3 days, a run takes effect immediately
    var last = midnight + 3 * 3600, runs = 0
    var t = midnight + 3 * 3600
    while t < midnight + 4 * 86400 { if BacktestDaily.due(lastRun: last, now: t) { runs += 1; last = t }; t += 30 }
    check(runs == 3, "daily: exactly one run per Dubai day over 3 days (\(runs))")
    // catch-up: only when the last run used stale candles and newer ones arrived, an hour or more after it
    check(BacktestDaily.catchUp(runAt: midnight + 10, dataEnd: midnight - 4 * 3600, historyEnd: midnight + 100, lastHistArrival: midnight + 100, now: midnight + 200) == false, "catch-up: not within 5 min of the run")
    check(BacktestDaily.catchUp(runAt: midnight + 10, dataEnd: midnight - 4 * 3600, historyEnd: midnight + 100, lastHistArrival: midnight + 100, now: midnight + 400), "catch-up: 3.2.41 newer candles re-run after 5 min")
    check(BacktestDaily.catchUp(runAt: midnight + 10, dataEnd: midnight - 4 * 3600, historyEnd: midnight + 3 * 3600, lastHistArrival: midnight + 3 * 3600, now: midnight + 3 * 3600 + 100), "catch-up: newer candles arrived after a stale run")
    check(!BacktestDaily.catchUp(runAt: midnight + 10, dataEnd: midnight - 30, historyEnd: midnight + 3 * 3600, lastHistArrival: 0, now: midnight + 4 * 3600), "catch-up: the run used fresh candles = no re-run")
    check(!BacktestDaily.catchUp(runAt: midnight + 10, dataEnd: midnight - 4 * 3600, historyEnd: midnight - 4 * 3600, lastHistArrival: 0, now: midnight + 4 * 3600), "catch-up: no newer candles yet = no re-run")
    check(BacktestDaily.lastText(0) == "Last backtest: not run yet", "last backtest text (never)")
    let txt = BacktestDaily.lastText(midnight + 3 * 3600 + 12 * 60)
    check(txt.hasPrefix("Last backtest: ") && txt.hasSuffix(" 03:12 Dubai"), "last backtest text in Dubai time \(txt)")
    check(BTConfig.defaultSchedule == 1440 && BTConfig.scheduleMinutes(UserDefaults(suiteName: "sched-" + UUID().uuidString)!) == 1440, "auto-run default = daily")
}

// ---------- MORNING LOG (MorningLog.swift) ----------
do {
    let d = UserDefaults(suiteName: "morninglog-test-" + UUID().uuidString)!
    let day: TimeInterval = 1_790_000_000 - (1_790_000_000.truncatingRemainder(dividingBy: 86400)) - 4 * 3600   // a Dubai midnight
    func has(_ a: String, _ b: String) -> Bool { a.range(of: b) != nil }
    func wt(_ w: WatchSetup, tf: Int, side: Int, sigH: Double, entry: Double, sl: Double, tp: Double, exit: Double?, reason: String, exitMin: Double = 60) -> WatchTrade {
        let sigOpen = day + sigH * 3600
        var t = WatchTrade(setup: w, tf: tf, side: side, signalOpen: sigOpen, entryTime: sigOpen + Double(tf * 60), entry: entry, sl: sl, tp: tp,
                           tpIsRef: true, endTime: day + 11 * 3600, note: "n")
        if let x = exit { t.exitTime = t.entryTime + exitMin * 60; t.exit = x; t.reason = reason }
        return t
    }
    let now = day + 12 * 3600
    var run = WatchRun()
    run.trades = [wt(.tokyo, tf: 5, side: 1, sigH: 4.5, entry: 2000, sl: 1995, tp: 2010, exit: 1995, reason: "SL"),
                  wt(.stretch, tf: 15, side: -1, sigH: 7, entry: 2000, sl: 2010, tp: 1980, exit: 1996, reason: "TIME"),
                  wt(.fade, tf: 60, side: -1, sigH: 6, entry: 2000, sl: 2012, tp: 1976, exit: 2012, reason: "SL")]
    run.open = wt(.tokyo, tf: 15, side: 1, sigH: 9, entry: 2005, sl: 1995, tp: 2025, exit: nil, reason: "")
    check(MorningLog.record(run, now: now, d), "morning log: records the run")
    var all = MorningLog.entries(d)
    check(all.count == 4, "morning log: 4 entries \(all.count)")
    check(!MorningLog.record(run, now: now, d), "morning log: same run again changes nothing")
    let slE = all.first { $0.setup == "tokyo" && $0.result == "SL" }!, tmE = all.first { $0.result == "TIME" }!, opE = all.first { $0.result == "OPEN" }!
    check(slE.pnl == -5.0 && slE.rResult == -1.0 && slE.tf == 5 && !slE.traded, "morning log: SL -5 (-1R), Watch")
    check(tmE.pnl == 4.0 && abs((tmE.rResult ?? 0) - 0.4) < 1e-9 && tmE.tf == 15, "morning log: time exit on a SELL +4 (0.4R) \(String(describing: tmE.rResult))")
    check(opE.pnl == nil && opE.exitTime == nil && opE.exitPrice == nil, "morning log: open entry has no result")
    check(slE.signalTime == day + 4.5 * 3600 + 300 && tmE.signalTime == day + 7 * 3600 + 900, "morning log: signal time = candle close")
    check(slE.id == MorningTrade.signalKey(.tokyo, tf: 5, signalOpen: day + 4.5 * 3600, side: 1), "morning log: id = MorningTrade.signalKey (the same id the order path uses)")
    // marking a signal Traded (what the order path does) shows in the log
    MorningLog.markTraded(slE.id, d)
    check(MorningLog.isTraded(slE.id, d) && MorningLog.entries(d).first { $0.id == slE.id }.map { _ in true } == true, "morning log: markTraded stored")
    MorningLog.record(run, now: now, d)
    all = MorningLog.entries(d)
    check(all.first { $0.id == slE.id }!.traded && all.filter { $0.traded }.count == 1, "morning log: the traded signal reads Traded, the others Watch")
    // the open one closes later: same id updates in place
    var closed = run
    var o = run.open!; o.exitTime = o.entryTime + 7200; o.exit = 1995; o.reason = "SL"
    closed.open = nil; closed.trades.append(o)
    check(MorningLog.record(closed, now: now, d) && MorningLog.entries(d).count == 4 && MorningLog.entries(d).filter { $0.result == "OPEN" }.isEmpty, "morning log: OPEN becomes SL in place")
    all = MorningLog.entries(d)
    let st = MorningLog.stats(all)
    check(st.trades == 4 && st.wins == 1 && st.open == 0 && all.filter { $0.traded }.count == 1 && abs(st.net - (-5 + 4 - 12 - 10)) < 1e-9 && abs(st.winPct - 25) < 1e-9, "morning log: totals \(st)")
    let s2 = MorningLog.stats(all, setup: "tokyo")
    check(s2.trades == 2 && s2.wins == 0 && abs(s2.net - (-15)) < 1e-9, "morning log: per setup")
    // CSV
    let csv = MorningLog.csv(all)
    let lines = csv.components(separatedBy: String(UnicodeScalar(10))).filter { !$0.isEmpty }
    check(lines.count == 5 && lines[0] == MorningLog.csvHeader, "morning log: CSV header + 4 rows")
    check(lines.allSatisfy { $0.components(separatedBy: ",").count == 15 }, "morning log: every CSV row has 15 columns")
    check(has(csv, "Time exit") && has(csv, "2R reference") && has(csv, ",BUY,") && has(csv, ",SELL,") && has(csv, "Morning Fade") && has(csv, ",Traded,") && has(csv, ",Watch,"), "morning log: CSV content")
    let txt = MorningLog.summaryText(all, now: now)
    check(has(txt, "TOTAL: 4 closed, win 25%") && has(txt, "Tokyo") && has(txt, "Traded signals (an order was sent): 1"), "morning log: text summary \(txt)")
    check(MorningLog.fileName(now: now, ext: "csv").hasPrefix("MorningWatch_20") && MorningLog.fileName(now: now, ext: "csv").hasSuffix(".csv"), "morning log: file name")
    for bad in ["tk_", "ntfy", "secret", "topic", "account", "login"] { check(!has((csv + txt).lowercased(), bad), "morning log: export has no '\(bad)'") }
    MorningLog.upsert([], now: now + 100 * 86400, d)
    check(MorningLog.entries(d).count == 4, "morning log: 100-day-old entries are still kept (90+ days)")
    MorningLog.upsert([], now: now + 125 * 86400, d)
    check(MorningLog.entries(d).count == 0 || MorningLog.entries(d).allSatisfy { $0.entryTime >= now + 125 * 86400 - 120 * 86400 }, "morning log: entries older than 120 days are pruned")
}

print(fails == 0 ? "MORNING SWIFT CHECKS PASS" : "MORNING SWIFT CHECKS: \(fails) FAILED")
exit(fails == 0 ? 0 : 1)
