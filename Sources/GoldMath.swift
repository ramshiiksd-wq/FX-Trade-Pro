import Foundation

// 3.2.34: pure gold math shared by the live engine, the Analyze tab and the daily backtest.
// Moved here VERBATIM from RealtimeGoldEngine (XAUGoldProApp.swift); the engine keeps one-line forwarders with the old
// names, so every existing call (Self.ema, E.ema, RealtimeGoldEngine.atr ...) is unchanged. No UI, no network, no clock
// (dubaiKillzoneStatus takes the time as a parameter). tests/classic compiles this file on Linux.

struct GoldCandle: Identifiable {
    let id = UUID()
    let time: Date
    var open: Double
    var high: Double
    var low: Double
    var close: Double
    var volume: Double
}

struct IndicatorVote: Identifiable {
    let id: String
    let name: String
    let timeframeTag: String
    let value: String
    let vote: String
    let isEnabled: Bool
}

enum GoldMath {
    static func ema(_ data: [Double], period: Int) -> Double {
        guard !data.isEmpty else { return 0 }
        let k = 2.0 / Double(period + 1)
        var val = data[0]
        for x in data.dropFirst() { val = x * k + val * (1.0 - k) }
        return val
    }

    static func emaSeries(_ data: [Double], period: Int) -> [Double] {
        guard let first = data.first else { return [] }
        let k = 2.0 / Double(period + 1)
        var out: [Double] = [first]
        var val = first
        for x in data.dropFirst() {
            val = x * k + val * (1.0 - k)
            out.append(val)
        }
        return out
    }

    static func rsi(_ data: [Double], period: Int) -> Double {
        guard data.count > period else { return 50 }
        var avgGain = 0.0, avgLoss = 0.0
        for i in 1...period {
            let d = data[i] - data[i - 1]
            if d >= 0 { avgGain += d } else { avgLoss -= d }
        }
        avgGain /= Double(period)
        avgLoss /= Double(period)
        for i in (period + 1)..<data.count {
            let d = data[i] - data[i - 1]
            let g = d > 0 ? d : 0
            let l = d < 0 ? -d : 0
            avgGain = (avgGain * Double(period - 1) + g) / Double(period)
            avgLoss = (avgLoss * Double(period - 1) + l) / Double(period)
        }
        if avgLoss == 0 { return avgGain == 0 ? 50 : 100 }
        return 100.0 - (100.0 / (1.0 + avgGain / avgLoss))
    }

    static func atr(_ bars: [GoldCandle], period: Int) -> Double {
        guard bars.count > period + 1 else { return 3.0 }
        var trs: [Double] = []
        for i in 1..<bars.count {
            trs.append(max(bars[i].high - bars[i].low, abs(bars[i].high - bars[i - 1].close), abs(bars[i].low - bars[i - 1].close)))
        }
        var a = trs.prefix(period).reduce(0, +) / Double(period)
        for tr in trs.dropFirst(period) {
            a = (a * Double(period - 1) + tr) / Double(period)
        }
        return a
    }

    static func adxFull(_ bars: [GoldCandle], period: Int) -> (adx: Double, plus: Double, minus: Double)? {
        guard bars.count > period * 2 + 1 else { return nil }
        var tr: [Double] = []
        var pdm: [Double] = []
        var mdm: [Double] = []
        for i in 1..<bars.count {
            let up = bars[i].high - bars[i - 1].high
            let down = bars[i - 1].low - bars[i].low
            pdm.append((up > down && up > 0) ? up : 0)
            mdm.append((down > up && down > 0) ? down : 0)
            tr.append(max(bars[i].high - bars[i].low, abs(bars[i].high - bars[i - 1].close), abs(bars[i].low - bars[i - 1].close)))
        }
        func dxValues(_ t: Double, _ p: Double, _ m: Double) -> (dx: Double, pdi: Double, mdi: Double) {
            guard t > 0 else { return (0, 0, 0) }
            let pdi = 100.0 * p / t
            let mdi = 100.0 * m / t
            let sum = pdi + mdi
            return (sum > 0 ? 100.0 * abs(pdi - mdi) / sum : 0, pdi, mdi)
        }
        var sTR = tr.prefix(period).reduce(0, +)
        var sP = pdm.prefix(period).reduce(0, +)
        var sM = mdm.prefix(period).reduce(0, +)
        var dxs: [Double] = []
        var latest = dxValues(sTR, sP, sM)
        dxs.append(latest.dx)
        for i in period..<tr.count {
            sTR = sTR - sTR / Double(period) + tr[i]
            sP = sP - sP / Double(period) + pdm[i]
            sM = sM - sM / Double(period) + mdm[i]
            latest = dxValues(sTR, sP, sM)
            dxs.append(latest.dx)
        }
        guard dxs.count >= period else { return nil }
        var adx = dxs.prefix(period).reduce(0, +) / Double(period)
        for v in dxs.dropFirst(period) {
            adx = (adx * Double(period - 1) + v) / Double(period)
        }
        return (adx, latest.pdi, latest.mdi)
    }

    static func keyLevels(_ bars: [GoldCandle], tolerance: Double) -> [Double] {
        let data = Array(bars.suffix(200))
        let w = 3
        guard data.count >= 20 else { return [] }
        var pivots: [Double] = []
        for i in w..<(data.count - w) {
            let hi = data[i].high
            let lo = data[i].low
            var isHigh = true
            var isLow = true
            for k in 1...w {
                if data[i - k].high >= hi || data[i + k].high >= hi { isHigh = false }
                if data[i - k].low <= lo || data[i + k].low <= lo { isLow = false }
            }
            if isHigh { pivots.append(hi) }
            if isLow { pivots.append(lo) }
        }
        var levels: [Double] = []
        var group: [Double] = []
        for pv in pivots.sorted() {
            if let first = group.first, pv - first > tolerance {
                if group.count >= 2 { levels.append(group.reduce(0, +) / Double(group.count)) }
                group = [pv]
            } else {
                group.append(pv)
            }
        }
        if group.count >= 2 { levels.append(group.reduce(0, +) / Double(group.count)) }
        return levels
    }

    static func smcVote(_ bars: [GoldCandle], atr: Double) -> (vote: String, label: String) {
        guard bars.count >= 30 else { return ("NEUTRAL", "NONE") }
        let n = bars.count
        let lookback = bars[(n - 23)..<(n - 3)]
        let priorLow = lookback.map { $0.low }.min() ?? 0
        let priorHigh = lookback.map { $0.high }.max() ?? 0

        var bullSweep = false
        var bearSweep = false
        for b in bars.suffix(3) {
            if b.low < priorLow && b.close > priorLow { bullSweep = true }
            if b.high > priorHigh && b.close < priorHigh { bearSweep = true }
        }
        if bullSweep != bearSweep {
            return bullSweep ? ("BUY", "SWEEP LOW") : ("SELL", "SWEEP HIGH")
        }

        var bullFVG = false
        var bearFVG = false
        let minGap = atr * 0.3
        let lastClose = bars[n - 1].close
        for i in (n - 8)..<n {
            let a = bars[i - 2]
            let c = bars[i]
            if c.low - a.high >= minGap && lastClose > a.high { bullFVG = true }
            if a.low - c.high >= minGap && lastClose < a.low { bearFVG = true }
        }
        if bullFVG != bearFVG {
            return bullFVG ? ("BUY", "FVG UP") : ("SELL", "FVG DOWN")
        }
        return ("NEUTRAL", "NONE")
    }

    static func vwap(_ bars: ArraySlice<GoldCandle>) -> Double {
        var pvSum = 0.0
        var volSum = 0.0
        for b in bars {
            let typical = (b.high + b.low + b.close) / 3.0
            pvSum += typical * b.volume
            volSum += b.volume
        }
        return volSum > 0 ? (pvSum / volSum) : (bars.last?.close ?? 0)
    }

    static func consensusVotesNeeded(_ active: Int, pct: Int) -> Int {
        let p = min(max(pct, 50), 100)
        return max(1, Int(ceil(Double(max(active, 1)) * Double(p) / 100.0)))
    }

    static func dubaiKillzoneStatus(at date: Date) -> (String, Bool) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        let hour = cal.component(.hour, from: date)
        if hour >= 16 && hour <= 21 {
            return ("NY KILLZONE", true)
        } else if hour >= 11 && hour <= 15 {
            return ("LONDON OPEN", true)
        } else {
            return ("ASIAN RANGE", false)
        }
    }

    // A signal is tradable shortly after its candle closed (moved verbatim from RealtimeGoldEngine.isFreshBar; `now` = unix s).
    static func isFreshBar(_ barOpen: TimeInterval, barSeconds: Double, now: TimeInterval) -> Bool {
        // A signal is only valid shortly after its candle closed: 45 s for 1M, 90 s for 5M, 300 s for 15M and longer
        // (15M entries are slow, so a late background wake-up can still take them).
        let lateBy = now - (barOpen + barSeconds)
        let window = barSeconds >= 900 ? 300.0 : max(45.0, min(barSeconds * 0.3, 180.0))
        return lateBy <= window
    }

    // Gold spot/futures hours (moved verbatim from RealtimeGoldEngine in 3.2.34).
    static func goldMarketScheduledClosed(_ date: Date = Date()) -> Bool {
        guard let ny = TimeZone(identifier: "America/New_York") else { return false }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = ny
        let wd = cal.component(.weekday, from: date)   // 1 = Sunday ... 7 = Saturday
        let h = cal.component(.hour, from: date)
        if wd == 7 { return true }
        if wd == 6 { return h >= 17 }
        if wd == 1 { return h < 18 }
        return h == 17
    }
}

// MARK: - 3.2.41 global "Max SL ($)" cap. PURE. A signal whose stop is farther than the cap from entry is NOT ordered (the SL is never
// shrunk); the signal is still shown and logged as "SKIPPED: SL $X > max $Y". 0 = off. Default $50, range $5-$200.
enum MaxSL {
    static let key = "max_sl_usd"
    static let defaultUSD = 50.0
    static let minUSD = 5.0
    static let maxUSD = 200.0
    static func clamp(_ v: Double) -> Double { v <= 0 ? 0 : min(max(v, minUSD), maxUSD) }
    /// Stored cap (unset = default $50).
    static func current(_ d: UserDefaults = .standard) -> Double {
        guard d.object(forKey: key) != nil else { return defaultUSD }
        return clamp(d.double(forKey: key))
    }
    static func distance(entry: Double, sl: Double) -> Double { abs(entry - sl) }
    static func exceeds(entry: Double, sl: Double, cap: Double) -> Bool {
        cap > 0 && entry > 0 && sl > 0 && distance(entry: entry, sl: sl) > cap + 1e-9
    }
    static func skipText(entry: Double, sl: Double, cap: Double) -> String {
        String(format: "SKIPPED: SL $%.1f > max $%.0f", distance(entry: entry, sl: sl), cap)
    }
}


// MARK: - 3.2.42 "Small SL" variants. PURE, shared by the live order paths, Analyze and the backtest (parity).
// A variant changes only the stop distance of a method's own signal: k x the method's stop, then a $ cap. Shrink mode: a stop wider
// than the cap is set to the cap and the target distance is scaled by the same factor (R stays the same). Skip mode: a stop wider
// than the cap is not traded. Exits that are close commands (trailing / structure / time) are unchanged.
struct SLVariant: Equatable, Codable, Hashable {
    var k: Double = 1.0
    var cap: Double = 0
    var skip: Bool = false
    static let none = SLVariant()
    var isNone: Bool { k == 1.0 && cap == 0 }
    var label: String {
        if isNone { return "as designed" }
        var parts: [String] = []
        if k != 1.0 { parts.append(String(format: "%.2g x stop", k)) }
        if cap > 0 { parts.append(skip ? String(format: "skip SL > $%.0f", cap) : String(format: "SL max $%.0f (TP scaled, same R)", cap)) }
        return parts.joined(separator: ", ")
    }
    /// Smallest stop a variant may produce (the app refuses stops under $1 / the spread anyway).
    static let floorUSD = 1.0
    /// New (stop distance, target distance); nil = skip this signal.
    func apply(slDist d: Double, tpDist t: Double) -> (sl: Double, tp: Double)? {
        guard !isNone, d > 0 else { return (d, t) }
        var nd = d * k
        if cap > 0 && nd > cap + 1e-9 {
            if skip { return nil }
            nd = cap
        }
        if nd < SLVariant.floorUSD && d >= SLVariant.floorUSD { nd = SLVariant.floorUSD }
        let f = nd / d
        return (nd, t * f)
    }
    /// Absolute levels from the entry reference (rounded to cents); nil = skip. tp <= 0 is kept as is (no fixed target).
    func levels(side: Int, entry: Double, sl: Double, tp: Double) -> (sl: Double, tp: Double)? {
        guard !isNone else { return (sl, tp) }
        let d = abs(entry - sl), t = tp > 0 ? abs(tp - entry) : 0
        guard let r = apply(slDist: d, tpDist: t) else { return nil }
        let nsl = ((entry - Double(side) * r.sl) * 100).rounded() / 100
        let ntp = tp > 0 ? ((entry + Double(side) * r.tp) * 100).rounded() / 100 : tp
        return (nsl, ntp)
    }
}
