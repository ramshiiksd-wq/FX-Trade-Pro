import Foundation

// MARK: - Watching -> Confirmed (app 3.2.34). PURE: shared by the Analyze tab, the six new strategies (live) and the backtest.
// Step 1 WATCHING: a strategy's own rule fires on a CLOSED candle (the "trigger"). Nothing is traded or drawn as a signal.
// Step 2 CONFIRMED: the NEXT closed candle must confirm it (rules below, per strategy). Only then one signal is issued, with
//   entry = that confirmation candle's close and SL / TP = the trigger's own stop and target distances from that entry.
// If the next candle does not confirm, the trigger is dropped. While an issued signal is unresolved (TP / SL / expiry) no new
// trigger is accepted (SetupLock). Candles are closed candles only; the forming candle never counts.

struct PendingTrigger: Codable, Equatable {
    var side: Int
    var barOpen: TimeInterval     // open time of the trigger candle
    var close: Double
    var riskDist: Double          // trigger's |entry - SL|
    var tpDist: Double            // trigger's |TP - entry|
    var kind: String              // "hold" | "follow" | "rsi" | "roc" | "ema" | "instant" (4.0.0: issued on the trigger candle)
    var p1 = 0.0                  // rsi period / roc length / fast EMA
    var p2 = 0.0                  // rsi low level / roc threshold % / slow EMA
    var level = 0.0               // hold: the channel level that was broken
    var note = ""                 // "close below the 40-candle low 3762.15"
    var wide: Bool? = nil         // 4.17.0: Wide SL / TP

    /// 4.17.0 Wide SL / TP: stop 2x the method's own stop, target 3x that new stop. Tested 2026-12-22 on every method and timeframe
    /// (XM M5, Jul 2025 - Nov 2026): better than the normal levels in all 7 test periods, for BUY and SELL, on every timeframe.
    mutating func widen() {
        guard wide != true else { return }
        riskDist *= WideSL.slFactor
        tpDist = riskDist * WideSL.rr
        wide = true
    }
}

enum WideSL {
    static let slFactor = 2.0, rr = 3.0
    /// Wide setups need more time. Kept inside the 400 candles per timeframe the app holds, so a result can not be missed.
    static func expiry(tf: Int) -> TimeInterval { (tf <= 5 ? 24.0 : (tf <= 15 ? 72.0 : 120.0)) * 3600 }
}

struct ConfirmMemory: Codable, Equatable {
    var pending: PendingTrigger? = nil
    var setup: LockedSetup? = nil
    var lastTrigger: TimeInterval = 0     // cooldown reference (open time of the last accepted trigger)
    var processed: TimeInterval = 0       // open time of the last candle already stepped (Analyze + Confirmation.step, 3.2.39)
}

enum Confirmation {
    /// EMA50 of the same timeframe agrees: close on the right side of it and its slope over the last 3 candles points the same way.
    static func trendOK(_ bars: [GoldCandle], side: Int) -> Bool {
        let n = bars.count
        guard n >= 55 else { return false }
        let e = GoldMath.emaSeries(bars.map(\.close), period: 50)
        let c = bars[n - 1].close
        return side > 0 ? (c > e[n - 1] && e[n - 1] > e[n - 4]) : (c < e[n - 1] && e[n - 1] < e[n - 4])
    }

    /// Does the candle `bars.last` confirm the trigger on `bars[n-2]`?
    static func check(_ t: PendingTrigger, bars: [GoldCandle]) -> Bool {
        let n = bars.count
        guard n >= 3 else { return false }
        let c = bars[n - 1], p = bars[n - 2]
        let side = t.side
        let body = side > 0 ? c.close > c.open : c.close < c.open
        let beyond = side > 0 ? c.close > p.close : c.close < p.close
        switch t.kind {
        case "hold":      // breakout: the next candle closes still beyond the broken level, in the direction, and the trend agrees
            let held = side > 0 ? c.close > t.level : c.close < t.level
            return held && body && trendOK(bars, side: side)
        case "rsi":       // cross back + a confirming candle: RSI still on the right side of the level and a candle in the direction
            let r = NewStrategies.rsiSeries(bars.map(\.close), max(2, Int(t.p1)))[n - 1]
            guard r.isFinite else { return false }
            let ok = side > 0 ? r >= t.p2 : r <= 100 - t.p2
            return ok && body && beyond
        case "roc":       // momentum still beyond the threshold and a candle in the direction
            let L = max(1, Int(t.p1))
            guard n > L + 1 else { return false }
            let cl = bars.map(\.close)
            let roc = (cl[n - 1] - cl[n - 1 - L]) / cl[n - 1 - L] * 100
            return (side > 0 ? roc >= t.p2 : roc <= -t.p2) && body
        case "ema":       // cross holds: fast still on the right side of slow, and a close beyond the cross candle's close
            let cl = bars.map(\.close)
            let f = GoldMath.emaSeries(cl, period: max(1, Int(t.p1))), s = GoldMath.emaSeries(cl, period: max(2, Int(t.p2)))
            return (side > 0 ? f[n - 1] > s[n - 1] : f[n - 1] < s[n - 1]) && beyond
        default:          // follow-through: the next candle closes beyond the trigger candle's close, in the direction
            return beyond && body
        }
    }

    /// One step at the close of the candle `bars.last`. `newTrigger` = what the strategy's own rule says on that candle
    /// (nil = nothing). Returns the CONFIRMED signal issued on this candle, if any (also stored in mem.setup).
    static func step(_ mem: inout ConfirmMemory, bars: [GoldCandle], barSec: Double, key: String, expirySec: Double,
                     cooldownBars: Int = 0, newTrigger: PendingTrigger?) -> LockSignal? {
        guard let c = bars.last else { return nil }
        let open = c.time.timeIntervalSince1970
        // 3.2.39: the live engine polls every ~1.5 s, so the same closed candle arrives many times. Stepping a candle that was
        // already stepped is a no-op (before, the 2nd poll dropped the pending trigger, so the next candle had nothing to confirm).
        if mem.processed > 0 && open <= mem.processed + 0.5 { return nil }
        mem.processed = open
        var issued: LockSignal? = nil
        if let p = mem.pending {
            mem.pending = nil
            if abs(p.barOpen + barSec - open) < 1, check(p, bars: bars) {
                let sl = ((c.close - Double(p.side) * p.riskDist) * 100).rounded() / 100
                let tp = ((c.close + Double(p.side) * p.tpDist) * 100).rounded() / 100
                let sig = LockSignal(side: p.side, entry: c.close, sl: sl, tp: tp, reason: "confirmed · " + p.note)
                mem.setup = SetupLock.make(key: key, sig: sig, bar: c, barSec: barSec, expirySec: expirySec)
                mem.setup?.wide = p.wide
                issued = sig
            }
        }
        if issued == nil, let t = newTrigger, t.barOpen == open {
            let cool = mem.lastTrigger > 0 && (open - mem.lastTrigger) / barSec < Double(max(0, cooldownBars)) - 0.001
            if !cool && !SetupLock.blocks(mem.setup, bars: bars, barOpen: open) {
                mem.lastTrigger = open
                if t.kind == "instant" || t.kind == "limit" {
                    // 4.0.0 Backtest Picks: no confirmation candle. The signal is issued on the trigger candle itself (entry = its close),
                    // exactly like the backtest; still one setup at a time until its SL / TP / expiry (SetupLock).
                    let e0 = t.kind == "limit" ? t.close : c.close        // 4.14.0 "limit": the entry is the limit price, not the close
                    let sl = ((e0 - Double(t.side) * t.riskDist) * 100).rounded() / 100
                    let tp = ((e0 + Double(t.side) * t.tpDist) * 100).rounded() / 100
                    let sig = LockSignal(side: t.side, entry: e0, sl: sl, tp: tp, reason: t.note)
                    mem.setup = SetupLock.make(key: key, sig: sig, bar: c, barSec: barSec, expirySec: expirySec)
                    mem.setup?.wide = t.wide
                    if t.kind == "limit" {      // 4.16.0: same rules as the order: 4 h to fill, cancelled when price runs 2 x the stop distance away
                        mem.setup?.limit = true
                        mem.setup?.cancelPx = e0 + Double(t.side) * min(max(t.riskDist / (t.wide == true ? WideSL.slFactor : 1) * 2, 2), 50)      // the method's own stop
                        mem.setup?.fillBy = open + barSec + 4 * 3600
                    }
                    issued = sig
                } else {
                    mem.pending = t
                }
            }
        }
        return issued
    }
}

/// Conflict handling (3.2.34): confirmed signals of DIFFERENT methods on the same timeframe that point in opposite directions inside
/// an overlapping window (a signal counts as open for 6 candles of its timeframe) must not trade: both are "Conflict · no trade".
/// Live: the first one may already have been sent before the second one appears; the second (and any later one) is skipped and
/// logged "conflict". The Analyze tab shows a single conflict card instead of boxes.
final class SignalBoard {
    static let shared = SignalBoard()
    private let lock = NSLock()
    private var entries: [(method: String, tf: Int, side: Int, at: TimeInterval)] = []
    static let windowBars = 6

    /// Records this signal and returns the conflict text when another method has an opposite signal open on the same timeframe.
    func check(method: String, title: String, tf: Int, side: Int, now: TimeInterval, titles: [String: String] = [:]) -> String? {
        lock.lock(); defer { lock.unlock() }
        let win = Double(tf) * 60 * Double(Self.windowBars)
        entries.removeAll { now - $0.at > 6 * 3600 }
        let other = entries.filter { $0.method != method && $0.tf == tf && $0.side == -side && now - $0.at <= win }
        entries.removeAll { $0.method == method && $0.tf == tf }
        entries.append((method, tf, side, now))
        guard let o = other.first else { return nil }
        let name = titles[o.method] ?? o.method
        return "conflict: \(title) \(side > 0 ? "LONG" : "SHORT") vs \(name) \(o.side > 0 ? "LONG" : "SHORT") on \(tf == 60 ? "1H" : (tf == 240 ? "4H" : "\(tf)M")), no trade"
    }
}

/// 3.2.35: a stored setup / pending trigger must agree with the candles it is judged against. The entry of a confirmed signal is the
/// CLOSE of its confirmation candle, so the candle that opened at `signalOpen` has to close at that price. A memory made from another
/// price source (e.g. futures bars that were not XM prices) fails this and is dropped, never shown or traded.
enum SourceGuard {
    static func consistent(_ m: ConfirmMemory, bars: [GoldCandle], tol: Double = 0.30) -> Bool {
        func closeAt(_ open: TimeInterval) -> Double? {
            var lo = 0, hi = bars.count - 1
            while lo <= hi {                       // bars are sorted by time
                let mid = (lo + hi) / 2
                let t = bars[mid].time.timeIntervalSince1970
                if abs(t - open) < 0.5 { return bars[mid].close }
                if t < open { lo = mid + 1 } else { hi = mid - 1 }
            }
            return nil                             // not in this window: nothing to compare
        }
        // 4.17.0: a LIMIT setup's entry is the limit price, not that candle's close (FVG 50% was dropped here on every refresh, so its
        // setup and result were lost once the signal was more than 12 candles old)
        if let s = m.setup, s.limit != true, let c = closeAt(s.signalOpen), abs(c - s.entry) > tol { return false }
        if let p = m.pending, let c = closeAt(p.barOpen), abs(c - p.close) > tol { return false }
        return true
    }
}
