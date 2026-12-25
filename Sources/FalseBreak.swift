import Foundation

// 4.21.0: two FALSE BREAK methods (Analyze tab + Analyze Trade only, both start OFF). PURE: closed candles in, signal out.
// Price goes beyond a session high / low and the SAME candle closes back inside, against the break = trade back. Only the first one per side and day.
//   NY False Break 30M (tag NF): candles that close 08:31-11:00 New York; levels = the Asia range (00:00-07:00 London) and the London range (08:00 London
//     to 08:30 New York); only with the 4H trend (last closed 4H candle vs EMA50); target 3R.
//   Gold Fix False Break 15M (tag GF): candles 15:00-16:30 London (the 15:00 LBMA gold price auction); level = the 4 hours before; no trend filter; target 2R.
// Stop = beyond the wick + 0.1 ATR(14), 0.3 to 5 ATR, at least $1.
// XM GOLD M5 Jul 2025 - Nov 2026, spread $0.40 (picked from 3,280 settings, so expect less): NF PF 1.60 older (67 trades) / 1.48 newest (53), random entries
// at the same hours with the trend 1.22. GF PF 1.44 (92) / 1.69 (61), every quarter but the first positive, random entries 0.92.
enum FalseBreak {
    struct Signal { let side: Int, entry: Double, sl: Double, tp: Double, text: String }
    private static func cal(_ z: String) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: z)!; return c }
    private static let uk = cal("Europe/London"), ny = cal("America/New_York")
    /// Minutes after midnight and the date there.
    private static func at(_ c: Calendar, _ d: Date) -> (min: Int, day: Int) {
        let x = c.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return ((x.hour ?? 0) * 60 + (x.minute ?? 0), (x.year ?? 0) * 10000 + (x.month ?? 0) * 100 + (x.day ?? 0))
    }
    private static func broke(_ b: GoldCandle, _ hi: Double, _ lo: Double) -> Int {
        guard b.close < hi, b.close > lo else { return 0 }
        if b.high > hi, b.close < b.open { return -1 }
        return b.low < lo && b.close > b.open ? 1 : 0
    }
    /// The last candle of `b`: its side when it is the FIRST false break of that side among the window candles `win` (indices, the last one = the last candle).
    private static func first(_ b: [GoldCandle], win: [Int], level: [Int], min n: Int) -> (side: Int, level: Double)? {
        guard level.count >= n, let i = win.last else { return nil }
        let hi = level.map { b[$0].high }.max()!, lo = level.map { b[$0].low }.min()!
        let s = broke(b[i], hi, lo)
        guard s != 0, !win.dropLast().contains(where: { broke(b[$0], hi, lo) == s }) else { return nil }
        return (s, s < 0 ? hi : lo)
    }
    private static func make(_ b: [GoldCandle], _ s: Int, _ level: Double, rr: Double, _ name: String) -> Signal? {
        guard let c = b.last, let a = Top6ATR.last(b), a > 0 else { return nil }
        let wick = s < 0 ? c.high - c.close : c.close - c.low, r = min(max(wick + 0.1 * a, 0.3 * a, 1), 5 * a), up = Double(s)
        return Signal(side: s, entry: c.close, sl: c.close - up * r, tp: c.close + up * rr * r,
                      text: String(format: "%@ %@ %.2f, closed back inside · stop $%.1f · %.0fR", name, s < 0 ? "false break above" : "false break below", level, r, rr))
    }

    static func newYork(_ series: [GoldCandle], h4Side: () -> Int) -> (Signal?, String) {
        let b = Array(series.suffix(200))
        guard b.count >= 60, let last = b.last else { return (nil, "Needs more candles") }
        let n = at(ny, last.time)
        guard n.min >= 510, n.min + 30 <= 660 else { return (nil, "Trades 08:30-11:00 New York time (17:30-20:00 Dubai in winter, 16:30-19:00 in summer)") }
        let day = at(uk, last.time).day
        var win: [Int] = [], asia: [Int] = [], lon: [Int] = []
        for i in b.indices.suffix(60) {
            let u = at(uk, b[i].time); guard u.day == day else { continue }
            let y = at(ny, b[i].time).min
            if u.min < 420 { asia.append(i) } else if u.min >= 480, y < 510 { lon.append(i) } else if y >= 510, y + 30 <= 660 { win.append(i) }
        }
        guard let f = first(b, win: win, level: lon, min: 4) ?? first(b, win: win, level: asia, min: 7) else { return (nil, "No false break of the Asia or London high / low") }
        let t = h4Side()
        guard t == f.side else { return (nil, t == 0 ? "False break, but the 4H candles are not there yet" : "False break, but against the 4H trend") }
        return (make(b, f.side, f.level, rr: 3, "[NF]"), "")
    }
    static func goldFix(_ series: [GoldCandle]) -> (Signal?, String) {
        let b = Array(series.suffix(200))
        guard b.count >= 60, let last = b.last else { return (nil, "Needs more candles") }
        let n = at(uk, last.time)
        guard n.min >= 900, n.min < 990 else { return (nil, "Trades 15:00-16:30 London time (19:00-20:30 Dubai in winter, 18:00-19:30 in summer)") }
        var win: [Int] = [], before: [Int] = []
        for i in b.indices.suffix(40) {
            let u = at(uk, b[i].time); guard u.day == n.day else { continue }
            if u.min >= 660, u.min < 900 { before.append(i) } else if u.min >= 900, u.min < 990 { win.append(i) }
        }
        guard let f = first(b, win: win, level: before, min: 10) else { return (nil, "No false break of the last 4 hours' high / low") }
        return (make(b, f.side, f.level, rr: 2, "[GF]"), "")
    }
}
/// Wilder ATR(14) of the last candle.
enum Top6ATR {
    static func last(_ b: [GoldCandle]) -> Double? {
        guard let f = b.first else { return nil }
        var a = f.high - f.low, pc = f.close
        for c in b.dropFirst() { a += (max(c.high, pc) - min(c.low, pc) - a) / 14; pc = c.close }
        return a
    }
}
