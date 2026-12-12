import Foundation

// 3.2.34: moved verbatim from XAUGoldProApp.swift (only change: evaluate takes `now`, default Date() = old behaviour).
// SNIPER-RULES-BEGIN
// MTF SNIPER PULLBACK (H4 + H1 + M15 + M5)
struct SniperSignal {
    let direction: String      // "BUY" or "SELL"
    let slDistance: Double     // 3.0 x M15 ATR(14), clamped to $5.00 ... $30.00
    let tpDistance: Double     // 3.0 x SL (3R target)
    let beDistance: Double     // sl * 10: breakeven effectively off
    let m15ATR: Double
    let m15ADX: Double
    let h1ADX: Double
    let m5RSI: Double
}

enum SniperRules {
    static let minM5Bars = 65
    static let minM15Bars = 65
    static let minH1Bars = 205
    static let minH4Bars = 60

    static func ema(_ data: [Double], period: Int) -> Double {
        guard let first = data.first else { return 0 }
        let k = 2.0 / Double(period + 1)
        var v = first
        for x in data.dropFirst() { v = x * k + v * (1.0 - k) }
        return v
    }

    static func atr(_ bars: [GoldCandle], period: Int) -> Double {
        guard bars.count > period + 1 else { return 0 }
        var trs: [Double] = []
        for i in 1..<bars.count {
            trs.append(max(bars[i].high - bars[i].low,
                           abs(bars[i].high - bars[i - 1].close),
                           abs(bars[i].low - bars[i - 1].close)))
        }
        var a = trs.prefix(period).reduce(0, +) / Double(period)
        for tr in trs.dropFirst(period) { a = (a * Double(period - 1) + tr) / Double(period) }
        return a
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

    static func adx(_ bars: [GoldCandle], period: Int) -> Double {
        guard bars.count > period * 2 + 1 else { return 0 }
        var tr: [Double] = [], pdm: [Double] = [], mdm: [Double] = []
        for i in 1..<bars.count {
            let up = bars[i].high - bars[i - 1].high
            let dn = bars[i - 1].low - bars[i].low
            pdm.append((up > dn && up > 0) ? up : 0)
            mdm.append((dn > up && dn > 0) ? dn : 0)
            tr.append(max(bars[i].high - bars[i].low,
                          abs(bars[i].high - bars[i - 1].close),
                          abs(bars[i].low - bars[i - 1].close)))
        }
        var sTR = tr.prefix(period).reduce(0, +)
        var sP = pdm.prefix(period).reduce(0, +)
        var sM = mdm.prefix(period).reduce(0, +)
        var dxs: [Double] = []
        func pushDX() {
            guard sTR > 0 else { dxs.append(0); return }
            let pdi = 100.0 * sP / sTR
            let mdi = 100.0 * sM / sTR
            let sum = pdi + mdi
            dxs.append(sum > 0 ? 100.0 * abs(pdi - mdi) / sum : 0)
        }
        pushDX()
        for i in period..<tr.count {
            sTR = sTR - sTR / Double(period) + tr[i]
            sP = sP - sP / Double(period) + pdm[i]
            sM = sM - sM / Double(period) + mdm[i]
            pushDX()
        }
        guard dxs.count >= period else { return 0 }
        var val = dxs.prefix(period).reduce(0, +) / Double(period)
        for v in dxs.dropFirst(period) { val = (val * Double(period - 1) + v) / Double(period) }
        return val
    }

    static func inDubaiSession(_ date: Date = Date()) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        let hour = cal.component(.hour, from: date)
        return hour >= 12 && hour <= 21
    }

    // Evaluates closed M5, M15, H1, H4 bars (oldest first).
    static func evaluate(m5: [GoldCandle], m15: [GoldCandle], h1: [GoldCandle], h4: [GoldCandle],
                         strictV3: Bool, sessionOnly: Bool, now: Date = Date()) -> (signal: SniperSignal?, status: String, biasText: String) {
        guard m5.count >= minM5Bars, m15.count >= minM15Bars, h1.count >= minH1Bars, h4.count >= minH4Bars,
              let lastM5 = m5.last, let prevM5 = m5.dropLast().last,
              let lastM15 = m15.last, let lastH1 = h1.last, let lastH4 = h4.last else {
            return (nil, "SYNCING H4 + H1 + M15 + M5 DATA…", "SYNCING")
        }

        // 3.2.30: ADX gates relaxed (XM backtest of this exact rule set: 22/18 -> PF 1.16 train / 1.02 test; 18/15 -> 1.34 / 1.23).
        let adxM15Req = strictV3 ? 22.0 : 18.0
        let adxH1Req  = strictV3 ? 18.0 : 15.0

        let h4Closes = Array(h4.suffix(220)).map(\.close)
        let h4E50 = ema(h4Closes, period: 50)
        let h4Bull = lastH4.close > h4E50
        let h4Bear = lastH4.close < h4E50

        let h1Win = Array(h1.suffix(260))
        let h1Closes = h1Win.map(\.close)
        let h1E50 = ema(h1Closes, period: 50)
        let h1E200 = ema(h1Closes, period: 200)
        let h1ADX = adx(h1Win, period: 14)
        let h1Bull = (h1E50 > h1E200) && (lastH1.close > h1E50)
        let h1Bear = (h1E50 < h1E200) && (lastH1.close < h1E50)

        let m15Win = Array(m15.suffix(160))
        let m15Closes = m15Win.map(\.close)
        let m15E20 = ema(m15Closes, period: 20)
        let m15E50 = ema(m15Closes, period: 50)
        let m15ATR = atr(m15Win, period: 14)
        let m15ADX = adx(m15Win, period: 14)
        let m15Bull = (m15E20 > m15E50) && (lastM15.close > m15E20)
        let m15Bear = (m15E20 < m15E50) && (lastM15.close < m15E20)

        let biasText = "H4:\(h4Bull ? "BULL" : "BEAR") · H1:\(h1Bull ? "BULL" : (h1Bear ? "BEAR" : "MIX")) · M15:\(m15Bull ? "BULL" : (m15Bear ? "BEAR" : "MIX"))"

        if sessionOnly && !inDubaiSession(now) {   // 3.2.34: `now` (default Date(), as before) so the backtest can pass the bar time
            return (nil, "OFF-SESSION · waits for 12:00–21:59 Dubai (ADX \(Int(m15ADX)))", biasText)
        }
        guard m15ATR > 0.2 else {
            return (nil, "WAITING · low M15 volatility", biasText)
        }
        guard m15ADX >= adxM15Req && h1ADX >= adxH1Req else {
            return (nil, String(format: "CHOP FILTER · M15 ADX %.1f (needs %.0f) · H1 ADX %.1f (needs %.0f)", m15ADX, adxM15Req, h1ADX, adxH1Req), biasText)
        }

        let bullMacro = h4Bull && h1Bull && m15Bull
        let bearMacro = h4Bear && h1Bear && m15Bear
        guard bullMacro || bearMacro else {
            return (nil, "WAITING ALIGNMENT · \(biasText) · ADX \(Int(m15ADX))", biasText)
        }

        let m5Win = Array(m5.suffix(120))
        let m5Closes = m5Win.map(\.close)
        let m5E20 = ema(m5Closes, period: 20)
        let m5E21 = ema(m5Closes, period: 21)
        let prevM5E21 = ema(Array(m5Closes.dropLast()), period: 21)
        let m5ATR = atr(m5Win, period: 14)
        let m5RSI = rsi(m5Closes, period: 14)
        let m5Body = abs(lastM5.close - lastM5.open)
        let sl = min(max(3.0 * m15ATR, 5.0), 30.0)   // 3.2.30: 3 x M15 ATR (was 2 x, capped at $14); 3 x / 3R tested best
        let tp = sl * 3.0      // backtest: 3R target beat 2R
        let be = sl * 10.0     // breakeven effectively off: it cut winners in the backtest (0 would fall back to the default trigger)

        if bullMacro {
            let dipped = (lastM5.low <= m5E21 + 0.15 * m15ATR) || (prevM5.low <= prevM5E21 + 0.15 * m15ATR)
            let ok = dipped && (lastM5.close > lastM5.open) && (lastM5.close > m5E20)
                     && (m5Body >= 0.35 * m5ATR) && (m5RSI >= 45.0 && m5RSI <= 68.0)
            if ok {
                return (SniperSignal(direction: "BUY", slDistance: sl, tpDistance: tp, beDistance: be,
                                     m15ATR: m15ATR, m15ADX: m15ADX, h1ADX: h1ADX, m5RSI: m5RSI),
                        String(format: "SNIPER BUY · ADX %.1f · SL $%.2f · TP $%.2f", m15ADX, sl, tp), biasText)
            }
            return (nil, String(format: "BULLISH READY (ADX %.1f) · waiting M5 pullback to EMA21 ($%.2f)", m15ADX, m5E21), biasText)
        } else {
            let rallied = (lastM5.high >= m5E21 - 0.15 * m15ATR) || (prevM5.high >= prevM5E21 - 0.15 * m15ATR)
            let ok = rallied && (lastM5.close < lastM5.open) && (lastM5.close < m5E20)
                     && (m5Body >= 0.35 * m5ATR) && (m5RSI >= 32.0 && m5RSI <= 55.0)
            if ok {
                return (SniperSignal(direction: "SELL", slDistance: sl, tpDistance: tp, beDistance: be,
                                     m15ATR: m15ATR, m15ADX: m15ADX, h1ADX: h1ADX, m5RSI: m5RSI),
                        String(format: "SNIPER SELL · ADX %.1f · SL $%.2f · TP $%.2f", m15ADX, sl, tp), biasText)
            }
            return (nil, String(format: "BEARISH READY (ADX %.1f) · waiting M5 pullback to EMA21 ($%.2f)", m15ADX, m5E21), biasText)
        }
    }
}
// SNIPER-RULES-END
