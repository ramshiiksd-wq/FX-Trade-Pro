import Foundation

// 3.2.20 Breakout mode (order tag "H"): Donchian 20 on a closed 5M / 15M / 30M bar.
// Rule (matches the backtest in multi-tf-2026-11-30): on each closed bar of the chosen timeframe
//   BUY  if close > highest high of the previous 20 bars,
//   SELL if close < lowest low of the previous 20 bars,
//   SL = 3 x Wilder ATR(14) of that timeframe, TP = 2R (6 x ATR), no breakeven, no layers, one position at a time.
// Pure functions only (no engine state), so the same file is compiled and tested offline against HistData bars.

struct DonchianSignal {
    let side: Int            // +1 BUY, -1 SELL
    let atr: Double          // Wilder ATR(14) on the chosen timeframe
    let channelHigh: Double  // highest high of the previous 20 bars
    let channelLow: Double   // lowest low of the previous 20 bars
    let close: Double        // close of the signal bar
    let barOpen: Date        // open time of the signal bar
    var riskDistance: Double { 3.0 * atr }
    var buy: Bool { side > 0 }
}

enum BreakoutDonchian {
    static let lookback = 20
    static let atrPeriod = 14
    static let slAtrMultiple = 3.0
    static let rewardToRisk = 2.0
    static let allowedTimeframes = [5, 15, 30]
    static let defaultTimeframe = 30
    /// Bars of the chosen timeframe the app wants before it trusts the ATR (Wilder smoothing needs a warm-up).
    static let minBarsForLive = 60

    /// Largest stop distance ($) accepted for this timeframe (5M $30, 15M $50, 30M $80). Wider = skipped.
    /// 3.2.30: doubled. Gold's 3 x ATR stop on 30M was about $34 in late 2026 and above $45 in H1 2026, so the old
    /// $15 / $25 / $40 caps silently skipped 20-76 % of all breakout signals.
    static func riskCap(timeframeMinutes tf: Int) -> Double {
        switch tf {
        case ..<10: return 30
        case ..<20: return 50
        default: return 80
        }
    }

    /// Wilder ATR over the whole series, last value (same smoothing as the backtest harness and the app engine ATR).
    static func wilderATR(highs: [Double], lows: [Double], closes: [Double], period: Int = atrPeriod) -> Double {
        let n = closes.count
        guard n > period + 1 else { return 0 }
        var trs: [Double] = []
        trs.reserveCapacity(n - 1)
        for i in 1..<n {
            trs.append(max(highs[i] - lows[i], abs(highs[i] - closes[i - 1]), abs(lows[i] - closes[i - 1])))
        }
        var a = trs.prefix(period).reduce(0, +) / Double(period)
        for tr in trs.dropFirst(period) { a = (a * Double(period - 1) + tr) / Double(period) }
        return a
    }

    /// Evaluates the LAST bar of `bars` (a fully closed bar of the chosen timeframe). `closeTime` of that bar is
    /// barOpen + timeframe; `isGoldPause` receives it and returns true inside the 17:00-18:00 New York gold pause.
    static func signal(bars: [GoldCandle], timeframeMinutes tf: Int, isGoldPause: (Date) -> Bool) -> DonchianSignal? {
        let n = bars.count
        guard n >= lookback + 2, let last = bars.last else { return nil }
        let closeTime = last.time.addingTimeInterval(Double(tf) * 60.0)
        if isGoldPause(closeTime) { return nil }
        let highs = bars.map { $0.high }, lows = bars.map { $0.low }, closes = bars.map { $0.close }
        let atr = wilderATR(highs: highs, lows: lows, closes: closes)
        guard atr.isFinite, atr > 0 else { return nil }
        let prev = (n - 1 - lookback)..<(n - 1)
        let hi = prev.map { highs[$0] }.max() ?? 0
        let lo = prev.map { lows[$0] }.min() ?? 0
        let c = closes[n - 1]
        let side: Int
        if c > hi { side = 1 } else if c < lo { side = -1 } else { return nil }
        return DonchianSignal(side: side, atr: atr, channelHigh: hi, channelLow: lo, close: c, barOpen: last.time)
    }
}
