import Foundation

// 3.2.23 Small Trend (order tag "E"): follow a small trend that 5M and 15M agree on, only while 1H / 30M do not disagree.
// Rules (identical to /workspace/xauusd-backtest/small-trend-2026-12-04/standalone.py, subset "with", e20_50, 2R):
//   - 5M and 15M "EMA 20/50 bias" agree: BUY if EMA20 > EMA50 and close > EMA20, SELL if EMA20 < EMA50 and close < EMA20
//   - ADX(14) of the entry timeframe >= 25 and the +DI / -DI in that direction
//   - the close breaks the previous 10-bar swing (close > highest high of the previous 10 bars, or < lowest low)
//   - entry session: bar close between 11:00 and 21:59 Dubai; 17:00-18:00 New York gold pause skipped
//   - the app (not this file) skips the signal when the 1H or 30M trend is AGAINST it (agree / neutral is fine)
//   - SL = max(2 x ATR(14), $4.5) capped at 14 x sqrt(tf / 5), TP = 2R
// Pure functions only (no engine state) so the same file is compiled and checked offline against HistData bars.

struct SmallTrendSignal {
    let side: Int          // +1 BUY, -1 SELL
    let atr: Double
    let adx: Double
    let close: Double
    let barOpen: Date      // open time of the signal bar (entry timeframe)
    let riskDistance: Double
    var buy: Bool { side > 0 }
}

enum SmallTrend {
    static let allowedTimeframes = [5, 15]
    static let defaultTimeframe = 15
    static let adxMin = 25.0
    static let swingBars = 10
    static let slAtrMultiple = 3.0   // 3.2.30: was 2.0; XM walk-forward 15M OOS PF 1.02 -> 1.26, 5M both halves > 1.1
    static let minRisk = 4.5
    static let rewardToRisk = 2.0
    /// Entry-timeframe bars wanted before trusting EMA / ADX / ATR (Wilder smoothing needs a warm-up).
    static let minBarsForLive = 150

    /// Hard stop cap in $ for a timeframe: 28 x sqrt(tf / 5) (5M $28, 15M $48.5).
    static func riskCap(timeframeMinutes tf: Int) -> Double { 28.0 * (Double(tf) / 5.0).squareRoot() }   // 3.2.30: doubled (5M $28, 15M $48.5)
    /// Cooldown between two signals, in bars of the entry timeframe (900 s).
    static func cooldownBars(timeframeMinutes tf: Int) -> Int { max(1, Int((900.0 / (Double(tf) * 60.0)).rounded(.up))) }

    static func emaSeries(_ x: [Double], period: Int) -> [Double] {
        guard let first = x.first else { return [] }
        let k = 2.0 / Double(period + 1)
        var out = [Double](repeating: first, count: x.count)
        for i in 1..<max(x.count, 1) { out[i] = x[i] * k + out[i - 1] * (1.0 - k) }
        return out
    }

    /// Wilder ATR series, NaN before index `period` (same as the harness: first value = mean of TR[1...period]).
    static func atrSeries(_ bars: [GoldCandle], period: Int = 14) -> [Double] {
        let n = bars.count
        var atr = [Double](repeating: .nan, count: n)
        guard n > period else { return atr }
        var tr = [Double](repeating: 0, count: n)
        tr[0] = bars[0].high - bars[0].low
        for i in 1..<n {
            tr[i] = max(bars[i].high - bars[i].low, abs(bars[i].high - bars[i - 1].close), abs(bars[i].low - bars[i - 1].close))
        }
        var a = 0.0
        for i in 1...period { a += tr[i] }
        a /= Double(period)
        atr[period] = a
        if n > period + 1 { for i in (period + 1)..<n { a = (a * Double(period - 1) + tr[i]) / Double(period); atr[i] = a } }
        return atr
    }

    /// ADX and +DI / -DI series (Wilder). NaN where not yet defined (ADX from bar 2*period-1, DI from bar `period`).
    static func adxSeries(_ bars: [GoldCandle], period: Int = 14) -> (adx: [Double], plus: [Double], minus: [Double]) {
        let n = bars.count
        var adx = [Double](repeating: .nan, count: n)
        var plus = [Double](repeating: .nan, count: n)
        var minus = [Double](repeating: .nan, count: n)
        guard n > period * 2 + 1 else { return (adx, plus, minus) }
        var tr = [Double](repeating: 0, count: n), pdm = [Double](repeating: 0, count: n), mdm = [Double](repeating: 0, count: n)
        for i in 1..<n {
            let up = bars[i].high - bars[i - 1].high
            let dn = bars[i - 1].low - bars[i].low
            pdm[i] = (up > dn && up > 0) ? up : 0
            mdm[i] = (dn > up && dn > 0) ? dn : 0
            tr[i] = max(bars[i].high - bars[i].low, abs(bars[i].high - bars[i - 1].close), abs(bars[i].low - bars[i - 1].close))
        }
        var sTR = 0.0, sP = 0.0, sM = 0.0
        for i in 1...period { sTR += tr[i]; sP += pdm[i]; sM += mdm[i] }
        var dxs: [Double] = []
        func push(_ bar: Int) {
            if sTR <= 0 { dxs.append(0); return }
            let pdi = 100.0 * sP / sTR, mdi = 100.0 * sM / sTR
            plus[bar] = pdi; minus[bar] = mdi
            let s = pdi + mdi
            dxs.append(s > 0 ? 100.0 * abs(pdi - mdi) / s : 0)
        }
        push(period)
        for i in (period + 1)..<n {
            sTR = sTR - sTR / Double(period) + tr[i]
            sP = sP - sP / Double(period) + pdm[i]
            sM = sM - sM / Double(period) + mdm[i]
            push(i)
        }
        guard dxs.count >= period else { return (adx, plus, minus) }
        var a = dxs.prefix(period).reduce(0, +) / Double(period)
        adx[2 * period - 1] = a
        if dxs.count > period { for k in period..<dxs.count { a = (a * Double(period - 1) + dxs[k]) / Double(period); adx[period + k] = a } }
        return (adx, plus, minus)
    }

    /// EMA 20/50 bias of the LAST bar: +1 (EMA20 > EMA50 and close > EMA20), -1 (mirror), else 0. nil if too few bars.
    static func bias(_ bars: [GoldCandle]) -> Int? {
        guard bars.count >= 60 else { return nil }
        let closes = bars.map { $0.close }
        let e20 = emaSeries(closes, period: 20).last!, e50 = emaSeries(closes, period: 50).last!
        let c = closes.last!
        if e20 > e50 && c > e20 { return 1 }
        if e20 < e50 && c < e20 { return -1 }
        return 0
    }

    /// 1H / 30M filter (the app applies it, the EA double-checks it): a BUY is blocked when the 1H or 30M bias is -1, a SELL when either is +1.
    /// 1H bias is 0 when neutral; 30M is never 0. filterOn == false: nothing is blocked (the 5M/15M alignment still applies).
    static func trendBlocks(side: Int, h1: Int, m30: Int, filterOn: Bool) -> Bool {
        guard filterOn else { return false }
        return (side > 0 && (h1 < 0 || m30 < 0)) || (side < 0 && (h1 > 0 || m30 > 0))
    }

    /// Cooldown after an accepted signal: `max(1, ceil(900 / tf seconds))` bars of the entry timeframe.
    static func cooldownBlocked(barOpen: TimeInterval, lastSignalBarOpen: TimeInterval, timeframeMinutes tf: Int) -> Bool {
        guard lastSignalBarOpen > 0 else { return false }
        return (barOpen - lastSignalBarOpen) / (Double(tf) * 60.0) < Double(cooldownBars(timeframeMinutes: tf)) - 0.001
    }

    static func dubaiHour(_ date: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai")!
        return cal.component(.hour, from: date)
    }

    /// Evaluates the LAST bar of `entry` (a fully closed bar of the chosen timeframe). `m5` / `m15` are closed bars; only the
    /// ones already closed at the entry bar's close are used (a still-forming bucket is ignored). nil = no setup.
    /// The 1H / 30M filter is NOT applied here.
    static func evaluate(entry: [GoldCandle], timeframeMinutes tf: Int, m5: [GoldCandle], m15: [GoldCandle],
                         isGoldPause: (Date) -> Bool) -> SmallTrendSignal? {
        let n = entry.count
        guard n >= minBarsForLive, let last = entry.last else { return nil }
        let closeTime = last.time.addingTimeInterval(Double(tf) * 60.0)
        if isGoldPause(closeTime) { return nil }
        let hour = dubaiHour(closeTime)
        guard hour >= 11 && hour <= 21 else { return nil }
        let m5c = m5.filter { $0.time.addingTimeInterval(300) <= closeTime }
        let m15c = m15.filter { $0.time.addingTimeInterval(900) <= closeTime }
        guard let b5 = bias(m5c), let b15 = bias(m15c), b5 != 0, b5 == b15 else { return nil }
        let d = b5
        let atrs = atrSeries(entry)
        let (adxs, plus, minus) = adxSeries(entry)
        let i = n - 1
        guard atrs[i].isFinite, atrs[i] > 0, adxs[i].isFinite, plus[i].isFinite, minus[i].isFinite else { return nil }
        guard adxs[i] >= adxMin, d > 0 ? plus[i] > minus[i] : minus[i] > plus[i] else { return nil }
        let prev = entry[(n - 1 - swingBars)..<(n - 1)]
        let c = last.close
        if d > 0 { guard c > (prev.map { $0.high }.max() ?? .infinity) else { return nil } }
        else { guard c < (prev.map { $0.low }.min() ?? -.infinity) else { return nil } }
        let risk = min(max(atrs[i] * slAtrMultiple, minRisk), riskCap(timeframeMinutes: tf))
        return SmallTrendSignal(side: d, atr: atrs[i], adx: adxs[i], close: c, barOpen: last.time, riskDistance: risk)
    }
}
