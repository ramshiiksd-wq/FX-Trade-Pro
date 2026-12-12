import Foundation

// MARK: - MORNING SETUPS (app 3.2.40): the pure rules. No UI, no network, no ntfy, no EA, no orders in this file.
// Three setups from the 04:00-11:00 Dubai study (/workspace/winrate-study/MORNING_0400_1100.md, code in mor2/): they are shown in the Analyze
// tab (entry / SL / TP line / status on every timeframe), logged in the Morning watch log and backtested. They are WATCH ONLY by default:
// an order for their tags (J K Q) is refused unless the card's "Allow trades" switch is ON (MorningTrade.swift, order path). All times are
// Dubai (UTC+4, no daylight saving). Bars carry UTC open times (the same XM candles the other methods use).
//
//   1. Morning Fade 3h (tag J)  at the closes of the chosen timeframe from 04:00 to 07:00 (default H1: 04:00 05:00 06:00 07:00): if the
//                               close moved at least 1.5 x ATR(14) of that timeframe in 3 bars and the previous bar did not already
//                               qualify, signal AGAINST the move. Entry = open of the next M5 candle, SL = 2 x M5 ATR(14) (ATR of the last
//                               closed M5 candle), no TP (a 2R line is a reference), time exit 07:30. One position at a time.
//   2. Tokyo 30-min follow (K)  at the close of the first signal bar at / after 04:30 (default M5: 04:30): if |close - the 04:00 open| >= 0.5 x
//                               H1 ATR(14), trade WITH it. Entry = that M5 open, SL = $5, no TP (2R reference), time exit 11:00. One per day.
//   3. Stretch fade (Q)         the first close per side (looked for from 04:30, like the study) of the chosen timeframe (default M15) that is
//                               at least 2 x H1 ATR(14) away from the 00:00 Dubai open; only a trigger that comes 07:00-10:45 trades:
//                               back toward the 00:00 price, only when that agrees with the H1 trend (EMA50 vs EMA200 of H1 closes).
//                               SL = 3 x M5 ATR(14), no TP (2R reference), time exit 60 minutes after entry and never later than 11:00.
// H1 ATR(14) is known at the open of the last M5 candle of the signal bar (the study's rule, no look-ahead).
// Fills: BUY at the ask (open + spread), SELL at the bid; a BUY stop is hit by the bid (low), a SELL stop by the ask (high + spread);
// SL / TP levels are measured from the raw M5 open of the entry candle; a candle touching both counts the stop first.

enum WatchConfig {
    // 1. Morning Fade 3h
    static let fadeFirstCheckMin = 240          // first close checked (Dubai minutes after midnight): 04:00
    static let fadeLastCheckMin = 420           // last close checked: 07:00
    static let fadeExitMin = 450                // time exit 07:30
    static let fadeLookback = 3
    static let fadeATRMult = 1.5
    static let fadeStopATR = 2.0
    static let fadeFirstIndex = 18              // the study ignores the first bars of the series (N + 15)
    // 2. Tokyo 30-min follow
    static let tokyoOpenMin = 240               // the 04:00 open
    static let tokyoSignalMin = 270             // 04:30
    static let tokyoATRMult = 0.5
    static let tokyoStop = 5.0
    static let tokyoExitMin = 660               // time exit 11:00
    // 3. Stretch fade from 00:00
    static let stretchBaseMin = 0               // the 00:00 Dubai open
    static let stretchScanFromMin = 270         // the study looks for the first trigger per side from 04:30; only 07:00-10:45 ones trade
    static let stretchFirstTradeMin = 420       // 07:00
    static let stretchLastEntryMin = 645        // 10:45
    static let stretchATRMult = 2.0
    static let stretchStopATR = 3.0
    static let stretchHoldMin = 60              // time exit after 60 min (the study's hold), never later than stretchExitMin; 0 = hold to the cap
    static let stretchExitMin = 660             // 11:00 cap
    static let stretchEMAFast = 50, stretchEMASlow = 200
    // shared
    static let refR = 2.0                       // the 2R reference line (display only)
    static let backstopR = 10.0                 // far TP the EA needs on an order (it has no real TP): 10 x the stop distance
    static let timeframes = [5, 15, 30, 60]
}

enum WatchSetup: String, CaseIterable, Identifiable {
    case fade, tokyo, stretch
    var id: String { rawValue }
    /// Order tag (EA bridge v3.46): J / K / Q.
    var tag: String { self == .fade ? "J" : (self == .tokyo ? "K" : "Q") }
    /// Researched timeframe of the signal bars.
    var defaultTF: Int { self == .fade ? 60 : (self == .tokyo ? 5 : 15) }
    /// End of the window (time exit, or the latest one) in Dubai minutes.
    var exitMin: Int { self == .fade ? WatchConfig.fadeExitMin : (self == .tokyo ? WatchConfig.tokyoExitMin : WatchConfig.stretchExitMin) }
    var endText: String { String(format: "%02d:%02d", exitMin / 60, exitMin % 60) }
    var exitText: String {
        self == .stretch ? (WatchConfig.stretchHoldMin > 0 ? "\(WatchConfig.stretchHoldMin) min after entry, never later than " + endText : endText) : endText
    }
    var name: String { self == .fade ? "Morning Fade 3h" : (self == .tokyo ? "Tokyo 30-min follow" : "Stretch fade from 00:00") }
    var title: String { "Morning · " + name }
    var onKey: String { "watch_only_on_" + rawValue }          // display / analysis switch (default ON)
    var tradeKey: String { "morning_trade_on_" + rawValue }    // "Allow trades" (default OFF)
    var tfKey: String { "morning_tf_" + rawValue }
    var lotKey: String { "morning_lot_" + rawValue }
    var summary: String {
        switch self {
        case .fade:
            return "At the closes from 04:00 to 07:00 Dubai: if gold moved at least 1.5 x ATR(14) in 3 bars (and the bar before did not), the setup goes AGAINST the move. Entry at the next M5 open, SL 2 x M5 ATR, no TP (a 2R line is drawn as a reference), time exit 07:30."
        case .tokyo:
            return "At 04:30 Dubai: if gold is at least 0.5 x H1 ATR away from the 04:00 open, the setup goes WITH it. SL $5, no TP (2R reference line), time exit 11:00, one per day."
        case .stretch:
            return "From 07:00 to 10:45 Dubai: if gold is at least 2 x H1 ATR away from the 00:00 open, the setup goes back toward it, only when that agrees with the H1 EMA50/200 trend. SL 3 x M5 ATR, no TP (2R reference line), time exit 60 min after entry and never later than 11:00, one per day."
        }
    }
}

struct WatchTrade {
    let setup: WatchSetup
    let tf: Int
    let side: Int
    let signalOpen: TimeInterval     // open time of the signal bar (the bar whose close gave the signal)
    let entryTime: TimeInterval      // open time of the entry M5 candle
    let entry: Double
    let sl: Double
    let tp: Double                   // the 2R reference line (there is no real TP)
    let tpIsRef: Bool
    let endTime: TimeInterval        // time exit
    let note: String
    var exitTime: TimeInterval? = nil
    var exit: Double? = nil
    var reason = ""                  // SL / TIME
}
struct WatchPending { let side: Int; let ref: Double; let sl: Double; let tp: Double; let tpIsRef: Bool; let note: String; let endTime: TimeInterval; let signalOpen: TimeInterval }
struct WatchRun { var trades: [WatchTrade] = []; var open: WatchTrade? = nil; var pending: WatchPending? = nil; var watching = ""; var tf = 0 }

enum WatchOnly {
    // MARK: Dubai time
    static let dubaiOffset: TimeInterval = 4 * 3600
    static func dubaiDay(_ t: TimeInterval) -> Int { Int(((t + dubaiOffset) / 86400).rounded(.down)) }
    static func dayStart(_ day: Int) -> TimeInterval { Double(day) * 86400 - dubaiOffset }
    static func dubaiMinute(_ t: TimeInterval) -> Int {
        let s = t + dubaiOffset
        let d = (s / 86400).rounded(.down)
        return Int(((s - d * 86400) / 60).rounded(.down))
    }
    static func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }
    static func hm(_ min: Int) -> String { String(format: "%02d:%02d", min / 60, min % 60) }
    static func f2(_ x: Double) -> String { String(format: "%.2f", x) }

    /// Wilder ATR(14) (alpha 1/14) seeded with the first true range; with gap set, the true range after a hole longer than gap seconds is high - low.
    static func atr(_ r: [GoldCandle], gap: TimeInterval?) -> [Double] {
        var o = [Double](repeating: 0, count: r.count)
        guard !r.isEmpty else { return o }
        let al = 1.0 / 14.0
        var a = r[0].high - r[0].low
        o[0] = a
        if r.count > 1 {
            for i in 1..<r.count {
                var tr = max(r[i].high - r[i].low, max(abs(r[i].high - r[i - 1].close), abs(r[i].low - r[i - 1].close)))
                if let g = gap, r[i].time.timeIntervalSince1970 - r[i - 1].time.timeIntervalSince1970 > g { tr = r[i].high - r[i].low }
                a = al * tr + (1 - al) * a
                o[i] = a
            }
        }
        return o
    }
    static func ema(_ x: [Double], span: Int) -> [Double] {
        var o = [Double](repeating: 0, count: x.count)
        guard !x.isEmpty else { return o }
        let al = 2.0 / (Double(span) + 1)
        o[0] = x[0]
        if x.count > 1 { for i in 1..<x.count { o[i] = al * x[i] + (1 - al) * o[i - 1] } }
        return o
    }

    /// First index with time >= t (bars.count when none).
    static func firstIndex(_ b: [GoldCandle], atOrAfter t: TimeInterval) -> Int {
        var lo = 0, hi = b.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if b[mid].time.timeIntervalSince1970 < t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
    /// Index of the last H1 bar that has closed by time t (bar open + 1 h <= t); -1 when none.
    static func h1Index(_ h1: [GoldCandle], endingBy t: TimeInterval) -> Int { firstIndex(h1, atOrAfter: t - 3600 + 1) - 1 }

    /// Closed candles of the signal timeframe: M5 and H1 as given, M15 / M30 built from the M5 candles (epoch-aligned buckets; the bucket
    /// that has not finished yet is dropped).
    static func signalBars(_ tf: Int, m5: [GoldCandle], h1: [GoldCandle]) -> [GoldCandle] {
        if tf == 5 { return m5 }
        if tf == 60 { return h1 }
        guard tf > 5, let last = m5.last else { return [] }
        let sec = Double(tf * 60)
        let endAll = last.time.timeIntervalSince1970 + 300
        var out: [GoldCandle] = []
        var cur: (start: Double, c: GoldCandle)? = nil
        for b in m5 {
            let t = b.time.timeIntervalSince1970
            let s = (t / sec).rounded(.down) * sec
            if var c = cur, c.start == s {
                c.c.high = max(c.c.high, b.high); c.c.low = min(c.c.low, b.low); c.c.close = b.close; c.c.volume += b.volume
                cur = c
            } else {
                if let c = cur, c.start + sec <= endAll + 0.5 { out.append(c.c) }
                cur = (s, GoldCandle(time: Date(timeIntervalSince1970: s), open: b.open, high: b.high, low: b.low, close: b.close, volume: b.volume))
            }
        }
        if let c = cur, c.start + sec <= endAll + 0.5 { out.append(c.c) }
        return out
    }

    /// Walks the M5 candles from the entry candle: the stop (the target only when real), then the time exit at the first candle open >= endT.
    private static func simulate(m5: [GoldCandle], from e: Int, side: Int, sl: Double, tp: Double?, endT: TimeInterval,
                                 spread: (Int) -> Double) -> (time: TimeInterval, price: Double, reason: String)? {
        var j = e
        while j < m5.count {
            let b = m5[j]
            let tj = b.time.timeIntervalSince1970
            let sp = spread(j)
            if tj >= endT { return (tj, side > 0 ? b.open : b.open + sp, "TIME") }
            let hitSL = side > 0 ? b.low <= sl : b.high + sp >= sl
            if hitSL { return (tj + 300, sl, "SL") }
            if let t = tp {
                let hitTP = side > 0 ? b.high >= t : b.low + sp <= t
                if hitTP { return (tj + 300, t, "TP") }
            }
            j += 1
        }
        return nil
    }

    static func run(_ w: WatchSetup, tf: Int? = nil, m5: [GoldCandle], h1: [GoldCandle], spread: (Int) -> Double = { _ in 0 }) -> WatchRun {
        let t = tf ?? w.defaultTF
        switch w {
        case .fade: return runFade(tf: t, m5: m5, h1: h1, spread: spread)
        case .tokyo: return runTokyo(tf: t, m5: m5, h1: h1, spread: spread)
        case .stretch: return runStretch(tf: t, m5: m5, h1: h1, spread: spread)
        }
    }

    /// Closes a signal into a trade (or the open one / a pending signal on the last candle).
    private static func finish(_ w: WatchSetup, tf: Int, side: Int, signalOpen: TimeInterval, T: TimeInterval, dist: Double, endHint: TimeInterval,
                               holdMin: Int, note: String, m5: [GoldCandle], isLastSignal: Bool, busy: inout Bool, lastExit: inout TimeInterval,
                               out: inout WatchRun, spread: (Int) -> Double) {
        let e = firstIndex(m5, atOrAfter: T)
        if e >= m5.count {
            if isLastSignal, !busy, dist > 0, let lastBar = m5.last {
                let ref = lastBar.close
                let endT = holdMin > 0 ? min(T + Double(holdMin * 60), endHint) : endHint
                out.pending = WatchPending(side: side, ref: ref, sl: r2(ref - Double(side) * dist), tp: r2(ref + Double(side) * WatchConfig.refR * dist),
                                           tpIsRef: true, note: note, endTime: endT, signalOpen: signalOpen)
            }
            return
        }
        let et = m5[e].time.timeIntervalSince1970
        guard et - T <= 600, !busy, et >= lastExit, dist > 0 else { return }
        let raw = m5[e].open
        let entry = raw + (side > 0 ? spread(e) : 0)
        let endT = holdMin > 0 ? min(et + Double(holdMin * 60), endHint) : endHint
        var t = WatchTrade(setup: w, tf: tf, side: side, signalOpen: signalOpen, entryTime: et, entry: entry, sl: r2(raw - Double(side) * dist),
                           tp: r2(raw + Double(side) * WatchConfig.refR * dist), tpIsRef: true, endTime: endT, note: note)
        if let x = simulate(m5: m5, from: e, side: side, sl: t.sl, tp: nil, endT: endT, spread: spread) {
            t.exitTime = x.time; t.exit = x.price; t.reason = x.reason
            lastExit = x.time
            out.trades.append(t)
        } else {
            out.open = t
            busy = true
        }
    }

    // MARK: 1. Morning Fade 3h
    static func runFade(tf: Int, m5: [GoldCandle], h1: [GoldCandle], spread: (Int) -> Double) -> WatchRun {
        var out = WatchRun(); out.tf = tf
        let sb = signalBars(tf, m5: m5, h1: h1)
        guard sb.count > 30, m5.count > 30 else { out.watching = "Waiting for \(BTConfig.tfLabel(tf)) / M5 candles"; return out }
        let a = atr(sb, gap: tf == 5 ? 1800 : nil), a5 = atr(m5, gap: 1800)
        let c = sb.map(\.close)
        let sec = Double(tf * 60)
        let L = WatchConfig.fadeLookback
        func cond(_ i: Int) -> Int {
            guard i >= L, a[i] > 0 else { return 0 }
            let d = c[i] - c[i - L]
            return abs(d) >= WatchConfig.fadeATRMult * a[i] ? (d > 0 ? 1 : -1) : 0
        }
        var busy = false
        var lastExit = 0.0
        for i in WatchConfig.fadeFirstIndex..<sb.count {
            let T = sb[i].time.timeIntervalSince1970 + sec
            let dm = dubaiMinute(T)
            guard dm >= WatchConfig.fadeFirstCheckMin, dm <= WatchConfig.fadeLastCheckMin else { continue }
            let mv = cond(i)
            guard mv != 0, cond(i - 1) == 0 else { continue }
            let side = -mv
            let e = firstIndex(m5, atOrAfter: T)
            let dist = e < m5.count ? (e >= 15 ? WatchConfig.fadeStopATR * a5[e - 1] : 0) : WatchConfig.fadeStopATR * a5[m5.count - 1]
            let endT = T - Double(dm * 60) + Double(WatchConfig.fadeExitMin * 60)
            let note = (mv > 0 ? "up" : "down") + " 3-bar move " + f2(c[i] - c[i - L]) + " = " + String(format: "%.1f", abs(c[i] - c[i - L]) / a[i]) + " x " + BTConfig.tfLabel(tf) + " ATR " + f2(a[i]) + ", closed " + hm(dm) + " Dubai"
            finish(.fade, tf: tf, side: side, signalOpen: sb[i].time.timeIntervalSince1970, T: T, dist: dist, endHint: endT, holdMin: 0, note: note, m5: m5,
                   isLastSignal: i == sb.count - 1, busy: &busy, lastExit: &lastExit, out: &out, spread: spread)
        }
        if let lb = m5.last {
            let dm = dubaiMinute(lb.time.timeIntervalSince1970 + 300)
            out.watching = "Watching · closes checked \(hm(WatchConfig.fadeFirstCheckMin))–\(hm(WatchConfig.fadeLastCheckMin)) Dubai on \(BTConfig.tfLabel(tf))" + (dm > WatchConfig.fadeLastCheckMin ? " (window over for today)" : "")
        }
        return out
    }

    // MARK: 2. Tokyo 30-min follow
    static func runTokyo(tf: Int, m5: [GoldCandle], h1: [GoldCandle], spread: (Int) -> Double) -> WatchRun {
        var out = WatchRun(); out.tf = tf
        let sb = signalBars(tf, m5: m5, h1: h1)
        guard m5.count > 60, h1.count > 20, sb.count > 5 else { out.watching = "Waiting for \(BTConfig.tfLabel(tf)) / H1 / M5 candles"; return out }
        let a1 = atr(h1, gap: nil), a5 = atr(m5, gap: 1800)
        let sigMin = ((WatchConfig.tokyoSignalMin + tf - 1) / tf) * tf
        var busy = false
        var lastExit = 0.0
        var i = 0
        var lastDay = -1, lastFired = false
        while i < m5.count {
            let day = dubaiDay(m5[i].time.timeIntervalSince1970)
            var j = i
            while j < m5.count && dubaiDay(m5[j].time.timeIntervalSince1970) == day { j += 1 }
            let ds = dayStart(day)
            var fired = false
            let o4 = firstIndex(m5, atOrAfter: ds + Double(WatchConfig.tokyoOpenMin * 60))
            let sT = ds + Double((sigMin - tf) * 60)
            let si = firstIndex(sb, atOrAfter: sT)
            let T = ds + Double(sigMin * 60)
            if o4 < j, m5[o4].time.timeIntervalSince1970 == ds + Double(WatchConfig.tokyoOpenMin * 60), si < sb.count, sb[si].time.timeIntervalSince1970 == sT {
                let hi = h1Index(h1, endingBy: T - 300)
                if hi >= 0, a1[hi] > 0 {
                    let mv = sb[si].close - m5[o4].open
                    if abs(mv) >= WatchConfig.tokyoATRMult * a1[hi] {
                        fired = true
                        let side = mv > 0 ? 1 : -1
                        let note = (mv > 0 ? "up " : "down ") + f2(abs(mv)) + " since the " + hm(WatchConfig.tokyoOpenMin) + " open = " + String(format: "%.2f", abs(mv) / a1[hi]) + " x H1 ATR " + f2(a1[hi]) + ", follow at " + hm(sigMin) + " Dubai"
                        let e = firstIndex(m5, atOrAfter: T)
                        let dist = WatchConfig.tokyoStop
                        _ = a5
                        finish(.tokyo, tf: tf, side: side, signalOpen: sT, T: T, dist: dist, endHint: ds + Double(WatchConfig.tokyoExitMin * 60), holdMin: 0, note: note,
                               m5: m5, isLastSignal: si == sb.count - 1 && e >= m5.count, busy: &busy, lastExit: &lastExit, out: &out, spread: spread)
                    }
                }
            }
            lastDay = day; lastFired = fired
            i = j
        }
        if let lb = m5.last {
            let dm = dubaiMinute(lb.time.timeIntervalSince1970 + 300)
            if lastDay == dubaiDay(lb.time.timeIntervalSince1970), lastFired { out.watching = "Watching · today's signal already given (one per day)" }
            else if dm < sigMin { out.watching = "Watching · waiting for the \(hm(sigMin)) Dubai close of the \(BTConfig.tfLabel(tf)) candle" }
            else { out.watching = "Watching · no signal today (move below 0.5 x H1 ATR at \(hm(sigMin))); next day from \(hm(WatchConfig.tokyoOpenMin))" }
        }
        return out
    }

    // MARK: 3. Stretch fade from 00:00
    static func runStretch(tf: Int, m5: [GoldCandle], h1: [GoldCandle], spread: (Int) -> Double) -> WatchRun {
        var out = WatchRun(); out.tf = tf
        let sb = signalBars(tf, m5: m5, h1: h1)
        guard m5.count > 60, h1.count > 20, sb.count > 5 else { out.watching = "Waiting for \(BTConfig.tfLabel(tf)) / H1 / M5 candles"; return out }
        let a1 = atr(h1, gap: nil), a5 = atr(m5, gap: 1800)
        let c1 = h1.map(\.close)
        let eF = ema(c1, span: WatchConfig.stretchEMAFast), eS = ema(c1, span: WatchConfig.stretchEMASlow)
        func trend(_ T: TimeInterval) -> Int {
            let k = h1Index(h1, endingBy: T)
            guard k >= WatchConfig.stretchEMASlow else { return 0 }
            return eF[k] > eS[k] ? 1 : (eF[k] < eS[k] ? -1 : 0)
        }
        let sec = Double(tf * 60)
        var busy = false
        var lastExit = 0.0
        var i = 0
        var lastDay = -1, lastTriggered = false
        while i < m5.count {
            let day = dubaiDay(m5[i].time.timeIntervalSince1970)
            var j = i
            while j < m5.count && dubaiDay(m5[j].time.timeIntervalSince1970) == day { j += 1 }
            let ds = dayStart(day)
            var done: [Int: Bool] = [1: false, -1: false]
            var triggered = false
            let b0 = firstIndex(m5, atOrAfter: ds + Double(WatchConfig.stretchBaseMin * 60))
            if b0 < j, m5[b0].time.timeIntervalSince1970 == ds + Double(WatchConfig.stretchBaseMin * 60) {
                let base = m5[b0].open
                var k = firstIndex(sb, atOrAfter: ds + Double(WatchConfig.stretchScanFromMin * 60))
                while k < sb.count {
                    let T = sb[k].time.timeIntervalSince1970 + sec
                    let dmT = Int(((T - ds) / 60).rounded())
                    if dmT > WatchConfig.stretchLastEntryMin { break }
                    defer { k += 1 }
                    let hi = h1Index(h1, endingBy: T - 300)
                    guard hi >= 0, a1[hi] > 0 else { continue }
                    let d = sb[k].close - base
                    guard abs(d) >= WatchConfig.stretchATRMult * a1[hi] else { continue }
                    let sg = d > 0 ? 1 : -1
                    if done[sg] == true { continue }
                    done[sg] = true
                    let side = -sg
                    guard dmT >= WatchConfig.stretchFirstTradeMin, trend(T) == side else { continue }
                    triggered = true
                    let e = firstIndex(m5, atOrAfter: T)
                    let dist = e < m5.count ? (e >= 15 ? WatchConfig.stretchStopATR * a5[e - 1] : 0) : WatchConfig.stretchStopATR * a5[m5.count - 1]
                    let note = (d > 0 ? "up " : "down ") + f2(abs(d)) + " from the 00:00 open " + f2(base) + " = " + String(format: "%.1f", abs(d) / a1[hi]) + " x H1 ATR " + f2(a1[hi]) + ", back toward it (H1 trend agrees), closed " + hm(dmT) + " Dubai"
                    finish(.stretch, tf: tf, side: side, signalOpen: sb[k].time.timeIntervalSince1970, T: T, dist: dist, endHint: ds + Double(WatchConfig.stretchExitMin * 60),
                           holdMin: WatchConfig.stretchHoldMin, note: note, m5: m5, isLastSignal: k == sb.count - 1, busy: &busy, lastExit: &lastExit, out: &out, spread: spread)
                    break      // one per day
                }
            }
            lastDay = day; lastTriggered = triggered
            i = j
        }
        if let lb = m5.last {
            let dm = dubaiMinute(lb.time.timeIntervalSince1970 + 300)
            if lastDay == dubaiDay(lb.time.timeIntervalSince1970), lastTriggered { out.watching = "Watching · today's signal already given (one per day)" }
            else if dm < WatchConfig.stretchFirstTradeMin { out.watching = "Watching · trades only from \(hm(WatchConfig.stretchFirstTradeMin)) Dubai" }
            else if dm > WatchConfig.stretchLastEntryMin { out.watching = "Watching · window over for today (last entry \(hm(WatchConfig.stretchLastEntryMin)))" }
            else { out.watching = "Watching · waiting for a \(BTConfig.tfLabel(tf)) close 2 x H1 ATR away from the 00:00 open, with the H1 trend" }
        }
        return out
    }

    // MARK: Backtest tab
    /// Closed trades of the whole M5 history (the one still open at the end is closed at the last close, reason END).
    static func backtestTrades(_ w: WatchSetup, tf: Int? = nil, market: BTMarket) -> [BTTrade] {
        guard let lastM5 = market.m5.last else { return [] }
        let endT = lastM5.time.timeIntervalSince1970 + 300
        let h1 = market.bars(60).filter { $0.time.timeIntervalSince1970 + 3600 <= endT + 0.5 }
        let sp = market.spread
        let r = run(w, tf: tf, m5: market.m5, h1: h1, spread: { k in k < sp.count ? sp[k] : 0.30 })
        var out = r.trades.compactMap { t -> BTTrade? in
            guard let xt = t.exitTime, let px = t.exit else { return nil }
            var bt = BTTrade(side: t.side, entryTime: t.entryTime, entry: t.entry, exitTime: xt, exit: px, reason: t.reason)
            bt.sl = t.sl; bt.tp = t.tp          // 3.2.41 audit
            return bt
        }
        if let o = r.open {
            let px = lastM5.close + (o.side < 0 ? (sp.last ?? 0.30) : 0)
            var bt = BTTrade(side: o.side, entryTime: o.entryTime, entry: o.entry, exitTime: endT, exit: px, reason: "END")
            bt.sl = o.sl; bt.tp = o.tp          // 3.2.41 audit
            out.append(bt)
        }
        return out
    }
}
