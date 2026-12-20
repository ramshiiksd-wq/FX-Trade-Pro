import Foundation

// 4.14.0: the six methods that passed the 2026-12-20 backtest report (XM GOLD M5 Jul 2025 - Nov 2026, spread included, 2R targets).
// Analyze tab + Analyze Trade only (each timeframe has its own ON / OFF in the Analyze Trade grid; nothing trades until switched ON).
// Same rules as the test scripts (research/backtest-2026-12-20/strats.py). Each looks only at closed candles.
//   Break & Retest (1H)        PF 1.39, 287 trades     4H Trend + EMA 9/21 (1H)   PF 1.41, 152 trades
//   London open range (15M)    PF 1.35, 290 trades     NY opening range (15M)     PF 1.30, 199 trades
//   FVG 50% + 4H trend (15M)   PF 1.32, 954 trades     Triangle / pennant (15M)   PF 1.25, 518 trades
enum Top6 {
    // MARK: helpers (Wilder ATR 14, EMA, 2-bar fractal swings, 4H EMA 50/200 bias)
    static func atrSeries(_ b: [GoldCandle], _ p: Int = 14) -> [Double] {
        var out = [Double](repeating: 0, count: b.count)
        guard !b.isEmpty else { return out }
        var a = b[0].high - b[0].low
        out[0] = a
        for i in 1..<b.count {
            let tr = max(b[i].high, b[i - 1].close) - min(b[i].low, b[i - 1].close)
            a += (tr - a) / Double(p)
            out[i] = a
        }
        return out
    }
    static func ema(_ x: [Double], _ p: Int) -> [Double] {
        guard let f = x.first else { return [] }
        var e = f, out: [Double] = []
        out.reserveCapacity(x.count)
        let k = 2.0 / Double(p + 1)
        for v in x { e += k * (v - e); out.append(e) }
        return out
    }
    /// Swing high at j (needs j+2 <= last): high >= the 2 candles on each side.
    static func swingHigh(_ b: [GoldCandle], _ j: Int) -> Bool {
        guard j >= 2, j + 2 < b.count else { return false }
        let h = b[j].high
        return h >= b[j - 2].high && h >= b[j - 1].high && h >= b[j + 1].high && h >= b[j + 2].high
    }
    static func swingLow(_ b: [GoldCandle], _ j: Int) -> Bool {
        guard j >= 2, j + 2 < b.count else { return false }
        let l = b[j].low
        return l <= b[j - 2].low && l <= b[j - 1].low && l <= b[j + 1].low && l <= b[j + 2].low
    }
    /// The last `count` swing highs / lows confirmed by candle i (newest first).
    static func swings(_ b: [GoldCandle], before i: Int, high: Bool, count: Int) -> [Int] {
        var out: [Int] = []
        var j = i - 2
        let sub = Array(b[0...i])
        while j >= max(2, i - 200) && out.count < count {
            if high ? swingHigh(sub, j) : swingLow(sub, j) { out.append(j) }
            j -= 1
        }
        return out
    }
    static func h4Bias(_ h4: [GoldCandle]) -> Int {
        let c = h4.suffix(600).map(\.close)
        guard c.count >= 250 else { return 0 }
        let a = ema(c, 50).last ?? 0, b = ema(c, 200).last ?? 0
        return a > b ? 1 : (a < b ? -1 : 0)
    }
    static func dubai(_ d: Date) -> DateComponents {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai")!
        return cal.dateComponents([.year, .month, .day, .hour, .minute], from: d)
    }
    static func newYork(_ d: Date) -> DateComponents {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal.dateComponents([.year, .month, .day, .hour, .minute], from: d)
    }
    static func sig(_ side: Int, entry: Double, sl: Double, rr: Double = 2, tag: String, _ text: String) -> AnalyzeCall {
        let risk = abs(entry - sl)
        return .signal(side, entry: entry, sl: sl, tp: entry + Double(side) * rr * risk,
                       reason: String(format: "[%@] %@ · stop $%.1f · %.0fR", tag, text, risk, rr))
    }

    // MARK: 1. Break & retest of a swing level (1H)
    /// A close breaks the last swing high (low); within 20 candles price comes back to that level (low <= level + 0.1 ATR),
    /// closes back above it as a green candle = BUY. Dropped when a close goes 0.7 ATR through the level first.
    /// SL 0.7 ATR beyond the level, TP 2R.
    static func breakRetest(_ series: [GoldCandle], tf: Int) -> AnalyzeCall {
        let b = Array(series.suffix(400)), n = b.count
        guard n >= 60 else { return .wait("Needs more \(AnalyzeTF.label(tf)) candles (\(n) of 60)") }
        let atr = atrSeries(b), i = n - 1
        for j in stride(from: i - 2, through: max(3, i - 20), by: -1) {
            for side in [1, -1] {
                guard let p = swings(b, before: j, high: side > 0, count: 1).first else { continue }
                let lvl = side > 0 ? b[p].high : b[p].low
                let broke = side > 0 ? (b[j].close > lvl && b[j - 1].close <= lvl) : (b[j].close < lvl && b[j - 1].close >= lvl)
                guard broke else { continue }
                var done = false
                for k in (j + 2)...i {
                    let a = atr[k], c = b[k]
                    let trig = side > 0 ? (c.low <= lvl + 0.1 * a && c.close > lvl && c.close > c.open)
                                        : (c.high >= lvl - 0.1 * a && c.close < lvl && c.close < c.open)
                    if trig {
                        if k == i {
                            return sig(side, entry: c.close, sl: lvl - Double(side) * 0.7 * a, tag: "BR",
                                       String(format: "retest of the broken swing %@ %.2f", side > 0 ? "high" : "low", lvl))
                        }
                        done = true; break
                    }
                    if side > 0 ? c.close < lvl - 0.7 * a : c.close > lvl + 0.7 * a { done = true; break }
                }
                if done { continue }
            }
        }
        return .wait("No retest of a broken swing level on the last closed candle")
    }

    // MARK: 2. 4H trend + EMA 9/21 cross (1H)
    /// EMA 9 crosses EMA 21 in the direction of the 4H trend (EMA 50 vs 200). SL 1.5 ATR, TP 2R.
    static func trend4hEma(_ series: [GoldCandle], tf: Int, h4: [GoldCandle]) -> AnalyzeCall {
        let b = Array(series.suffix(400)), n = b.count
        guard n >= 60 else { return .wait("Needs more \(AnalyzeTF.label(tf)) candles (\(n) of 60)") }
        let c = b.map(\.close), e9 = ema(c, 9), e21 = ema(c, 21), a = atrSeries(b)[n - 1], i = n - 1
        let bias = h4Bias(h4)
        guard bias != 0 else { return .wait("4H trend not ready (needs 250 closed 4H candles)") }
        if e9[i] > e21[i] && e9[i - 1] <= e21[i - 1] {
            return bias > 0 ? sig(1, entry: c[i], sl: c[i] - 1.5 * a, tag: "TE", "EMA 9 crossed above EMA 21 · 4H trend up")
                            : .wait("EMA 9 crossed up, but the 4H trend is down")
        }
        if e9[i] < e21[i] && e9[i - 1] >= e21[i - 1] {
            return bias < 0 ? sig(-1, entry: c[i], sl: c[i] + 1.5 * a, tag: "TE", "EMA 9 crossed below EMA 21 · 4H trend down")
                            : .wait("EMA 9 crossed down, but the 4H trend is up")
        }
        return .wait("No EMA 9/21 cross on the last closed candle (4H trend " + (bias > 0 ? "up" : "down") + ")")
    }

    // MARK: 3. London open range breakout (15M)
    /// Range = the 10:00-10:59 Dubai candles. First close above / below it between 11:00 and 13:59 Dubai = the trade (once a day).
    /// SL at the other side of the range (skipped when wider than 4 ATR), TP 2R.
    static func londonORB(_ series: [GoldCandle], tf: Int) -> AnalyzeCall {
        guard tf <= 30 else { return .wait("London range breakout trades on 5M / 15M / 30M") }
        let b = Array(series.suffix(200)), n = b.count
        guard n >= 40 else { return .wait("Needs more candles") }
        let i = n - 1, now = dubai(b[i].time)
        guard let h = now.hour, (11...13).contains(h) else { return .wait("Trades 11:00-13:59 Dubai (range 10:00-10:59)") }
        let sameDay = { (d: DateComponents) in d.year == now.year && d.month == now.month && d.day == now.day }
        let rangeIdx = (0..<i).filter { let d = dubai(b[$0].time); return sameDay(d) && d.hour == 10 }
        guard rangeIdx.count * tf >= 45, let first = rangeIdx.first, let last = rangeIdx.last else { return .wait("No full 10:00 Dubai range today") }
        let hi = b[first...last].map(\.high).max()!, lo = b[first...last].map(\.low).min()!
        for k in (last + 1)..<i where b[k].close > hi || b[k].close < lo { return .wait("Today's London range already broke") }
        let a = atrSeries(b)[i], c = b[i].close
        if c > hi {
            return c - lo <= 4 * a ? sig(1, entry: c, sl: lo, tag: "LO", String(format: "close above the 10:00 Dubai range %.2f-%.2f", lo, hi))
                                   : .wait("London range too wide for the stop (over 4 ATR)")
        }
        if c < lo {
            return hi - c <= 4 * a ? sig(-1, entry: c, sl: hi, tag: "LO", String(format: "close below the 10:00 Dubai range %.2f-%.2f", lo, hi))
                                   : .wait("London range too wide for the stop (over 4 ATR)")
        }
        return .wait(String(format: "Inside the London range %.2f-%.2f", lo, hi))
    }

    // MARK: 4. NY opening range breakout (15M)
    /// Range = the 9:30-9:59 New York candles (17:30 / 18:30 Dubai, summer / winter). First close beyond it from 10:00 to 10:59 NY
    /// = the trade (once a day). SL at the other side (skipped when wider than 4 ATR), TP 2R.
    static func nyORB(_ series: [GoldCandle], tf: Int) -> AnalyzeCall {
        guard tf <= 15 else { return .wait("NY opening range breakout trades on 5M / 15M") }
        let b = Array(series.suffix(200)), n = b.count
        guard n >= 40 else { return .wait("Needs more candles") }
        let i = n - 1, now = newYork(b[i].time)
        guard now.hour == 10 else { return .wait("Trades 10:00-10:59 New York time (range 9:30-9:59)") }
        let sameDay = { (d: DateComponents) in d.year == now.year && d.month == now.month && d.day == now.day }
        let rangeIdx = (0..<i).filter { let d = newYork(b[$0].time); return sameDay(d) && d.hour == 9 && (d.minute ?? 0) >= 30 }
        guard rangeIdx.count * tf >= 30, let first = rangeIdx.first, let last = rangeIdx.last else { return .wait("No full 9:30 NY range today") }
        let hi = b[first...last].map(\.high).max()!, lo = b[first...last].map(\.low).min()!
        for k in (last + 1)..<i where b[k].close > hi || b[k].close < lo { return .wait("Today's NY range already broke") }
        let a = atrSeries(b)[i], c = b[i].close
        if c > hi {
            return c - lo <= 4 * a ? sig(1, entry: c, sl: lo, tag: "NO", String(format: "close above the NY opening range %.2f-%.2f", lo, hi))
                                   : .wait("NY range too wide for the stop (over 4 ATR)")
        }
        if c < lo {
            return hi - c <= 4 * a ? sig(-1, entry: c, sl: hi, tag: "NO", String(format: "close below the NY opening range %.2f-%.2f", lo, hi))
                                   : .wait("NY range too wide for the stop (over 4 ATR)")
        }
        return .wait(String(format: "Inside the NY opening range %.2f-%.2f", lo, hi))
    }

    // MARK: 5. FVG 50% (consequent encroachment) with the 4H trend (15M) - LIMIT order
    /// A new Fair Value Gap of at least 0.3 ATR in the 4H trend direction: a LIMIT order at the middle of the gap (expires after
    /// 4 hours, cancelled if price runs 3 ATR away first). SL 0.5 ATR beyond the gap, TP 2R from the limit price.
    static func fvgCE(_ series: [GoldCandle], tf: Int, h4: [GoldCandle]) -> AnalyzeCall {
        let b = Array(series.suffix(300)), n = b.count
        guard n >= 30 else { return .wait("Needs more candles") }
        let i = n - 1, a = atrSeries(b)[i]
        let bias = h4Bias(h4)
        guard bias != 0 else { return .wait("4H trend not ready (needs 250 closed 4H candles)") }
        if bias > 0, b[i].low > b[i - 2].high, b[i].low - b[i - 2].high >= 0.3 * a {
            let lo = b[i - 2].high, hi = b[i].low, mid = (lo + hi) / 2
            return sig(1, entry: mid, sl: lo - 0.5 * a, tag: "CE", String(format: "bullish gap %.2f-%.2f · BUY LIMIT at its middle %.2f · 4H trend up", lo, hi, mid))
        }
        if bias < 0, b[i].high < b[i - 2].low, b[i - 2].low - b[i].high >= 0.3 * a {
            let lo = b[i].high, hi = b[i - 2].low, mid = (lo + hi) / 2
            return sig(-1, entry: mid, sl: hi + 0.5 * a, tag: "CE", String(format: "bearish gap %.2f-%.2f · SELL LIMIT at its middle %.2f · 4H trend down", lo, hi, mid))
        }
        return .wait("No new Fair Value Gap with the 4H trend (" + (bias > 0 ? "up" : "down") + ") on the last closed candle")
    }

    // MARK: 6. Triangle / pennant breakout (15M)
    /// Last two swing highs falling and last two swing lows rising, with the triangle no wider than 2.5 ATR: a close above the last
    /// swing high = BUY (SL 0.1 ATR under the last swing low), below the last swing low = SELL. TP 2R.
    static func triangle(_ series: [GoldCandle], tf: Int) -> AnalyzeCall {
        let b = Array(series.suffix(300)), n = b.count
        guard n >= 60 else { return .wait("Needs more candles") }
        let i = n - 1, a = atrSeries(b)[i]
        let hs = swings(b, before: i, high: true, count: 2), ls = swings(b, before: i, high: false, count: 2)
        guard hs.count == 2, ls.count == 2 else { return .wait("Not enough swing points") }
        let h0 = b[hs[0]].high, h1 = b[hs[1]].high, l0 = b[ls[0]].low, l1 = b[ls[1]].low
        guard h0 < h1, l0 > l1, h0 - l0 <= 2.5 * a else { return .wait("No triangle (lower highs + higher lows) right now") }
        if b[i].close > h0 && b[i - 1].close <= h0 {
            return sig(1, entry: b[i].close, sl: l0 - 0.1 * a, tag: "TR", String(format: "close above the triangle %.2f-%.2f", l0, h0))
        }
        if b[i].close < l0 && b[i - 1].close >= l0 {
            return sig(-1, entry: b[i].close, sl: h0 + 0.1 * a, tag: "TR", String(format: "close below the triangle %.2f-%.2f", l0, h0))
        }
        return .wait(String(format: "Inside the triangle %.2f-%.2f", l0, h0))
    }
}
