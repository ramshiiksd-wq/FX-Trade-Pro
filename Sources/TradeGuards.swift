import Foundation

// 4.16.0: two guards against too many SL, both from the 2026-12-22 check of every method (43,439 replayed trades, XM GOLD M5,
// Jul 2025 - Nov 2026, spread included). PURE: no UI, no network, no orders.

/// 4H trend guard: trade only on the side of the last CLOSED 4H candle vs its EMA 50.
/// With the 4H trend: PF 1.27 (Jul 2025 - Apr 2026) and 1.11 (May - Nov 2026). Against it: 0.92 and 0.91 (loses in both periods).
/// Not used for 4H signals (no gain there) and for methods that trade against the move or have their own trend rules.
final class TrendGuard {
    static let shared = TrendGuard()
    static let key = "guard_h4_on"
    static var on: Bool {
        get { UserDefaults.standard.object(forKey: key) == nil ? true : UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    /// Asia Sweep, Market Stretch, RSI Fade (counter-moves); structure / trend R; AMD (own filter); the three morning setups.
    static let exempt: Set<String> = ["2", "Z", "U", "1", "3", "4", "5", "R", "F", "J", "K", "Q", "GF"]
    private let lock = NSLock()
    private var side = 0
    private var barClose: TimeInterval = 0

    /// +1 up, -1 down, 0 unknown. `h4` = 4H candles, oldest first; a candle still forming at `now` is ignored.
    static func bias(_ h4: [GoldCandle], now: TimeInterval) -> (side: Int, close: TimeInterval) {
        let c = h4.filter { $0.time.timeIntervalSince1970 + 14400 <= now + 1 }
        guard c.count >= 60, let last = c.last else { return (0, 0) }
        var e = c[0].close
        let k = 2.0 / 51.0
        for b in c { e += k * (b.close - e) }
        return (last.close > e ? 1 : (last.close < e ? -1 : 0), last.time.timeIntervalSince1970 + 14400)
    }
    func update(_ h4: [GoldCandle], now: TimeInterval) {
        let b = Self.bias(h4, now: now)
        guard b.side != 0 else { return }
        lock.lock(); side = b.side; barClose = b.close; lock.unlock()
    }
    /// The trend in use now (0 = unknown or older than 3 days, e.g. after a long time offline; a weekend is fine).
    func current(now: TimeInterval) -> Int {
        lock.lock(); defer { lock.unlock() }
        return now - barClose <= 3 * 86400 ? side : 0
    }
    static func is4H(_ timeframe: String) -> Bool { let t = timeframe.uppercased(); return t.contains("4H") || t.contains("H4") || t.contains("240") }
    /// Why an order must not go out (nil = allowed). An unknown trend never blocks.
    func block(isBuy: Bool, tag: String, timeframe: String, now: TimeInterval) -> String? {
        guard Self.on, !Self.exempt.contains(tag), !Self.is4H(timeframe) else { return nil }
        let s = current(now: now)
        guard s != 0, s != (isBuy ? 1 : -1) else { return nil }
        return "against the 4H trend (" + (s > 0 ? "UP" : "DOWN") + "), 4H trend guard ON"
    }
}

/// How each method + timeframe did in the test: PF older data, PF newest data, trades (with the 4H guard where it applies).
/// GOOD = PF 1.15+ in BOTH periods and 60+ trades. LOSES = below 1.00 in one of them. WEAK = in between.
/// 4.17.0: retested 2026-12-22 with overnight fees. Each number is the LOWEST of four runs (with / without break-even + profit lock, one
/// trade at a time / a new one after the setup expires), so a grade does not hang on one setting. Structure and Gold R: old numbers.
/// In a single run, random trades with the same filters got about 20 GOOD too: a grade is a hint, not a proof.
/// The good ones were picked by looking at both periods, so expect live results to be weaker than these numbers.
enum TestedEdge {
    enum Grade: String { case good = "GOOD", weak = "WEAK", loses = "LOSES" }
    static let table: [String: (old: Double, new: Double, n: Int)] = [
        "aiWatcher|5": (0.97, 0.95, 3970), "aiWatcher|15": (0.97, 0.90, 1733), "aiWatcher|30": (1.03, 1.06, 949),
        "aiWatcher|60": (1.22, 0.95, 447), "aiWatcher|240": (1.04, 1.18, 207), "asiaSweep|5": (1.03, 0.80, 385),
        "asiaSweep|15": (0.82, 0.92, 314), "asiaSweep|30": (1.28, 1.13, 285), "asiaSweep|60": (1.33, 1.36, 244),
        "breakRetest|5": (1.02, 0.99, 2000), "breakRetest|15": (1.08, 0.86, 720), "breakRetest|30": (1.06, 1.00, 391),
        "breakRetest|60": (1.30, 1.52, 214), "breakRetest|240": (0.80, 0.59, 90), "breakout|5": (1.18, 1.02, 1030),
        "breakout|15": (1.34, 0.98, 233), "breakout|30": (1.70, 1.42, 134), "breakout|60": (1.74, 1.09, 156),
        "breakout|240": (1.87, 2.10, 12), "donchian96|5": (0.96, 0.91, 1210), "donchian96|15": (1.24, 1.14, 485),
        "donchian96|30": (1.40, 1.05, 293), "donchian96|60": (1.64, 1.65, 186), "donchian96|240": (2.78, 1.74, 54),
        "ema9|5": (0.91, 1.06, 770), "ema9|15": (1.14, 0.83, 254), "ema9|30": (1.27, 1.50, 137),
        "ema9|60": (1.74, 0.97, 77), "ema9|240": (1.76, 0.37, 32), "engulfing|5": (0.89, 0.88, 2738),
        "engulfing|15": (1.08, 1.12, 478), "engulfing|30": (0.90, 1.01, 616), "engulfing|60": (1.04, 0.77, 343),
        "engulfing|240": (1.39, 0.88, 138), "flagBreakout|5": (0.93, 1.06, 1016), "flagBreakout|15": (1.29, 1.14, 359),
        "flagBreakout|30": (1.25, 1.47, 233), "flagBreakout|60": (1.09, 0.79, 157), "fvgCE|5": (0.87, 0.85, 1433),
        "fvgCE|15": (1.01, 0.97, 428), "fvgCE|30": (1.61, 0.76, 204), "fvgCE|60": (1.24, 0.74, 97),
        "fvgCE|240": (0.82, 0.74, 19), "hlLh|5": (0.93, 0.97, 1531), "hlLh|15": (1.16, 1.24, 627),
        "hlLh|30": (1.16, 1.12, 335), "hlLh|60": (2.06, 0.81, 201), "hlLh|240": (1.21, 1.25, 106),
        "insideBar|5": (0.86, 1.05, 2121), "insideBar|15": (0.88, 0.91, 834), "insideBar|30": (1.14, 0.95, 437),
        "insideBar|60": (1.56, 1.25, 150), "insideBar|240": (1.01, 1.25, 115), "londonORB|5": (0.71, 1.29, 85),
        "londonORB|15": (1.02, 1.47, 163), "momThrust|5": (0.96, 0.96, 1413), "momThrust|15": (1.09, 1.07, 605),
        "momThrust|30": (1.54, 1.55, 234), "momThrust|60": (1.84, 1.28, 148), "momThrust|240": (1.53, 0.93, 117),
        "momentum|5": (0.94, 1.04, 160), "momentum|15": (1.01, 0.87, 207), "momentum|30": (1.09, 1.14, 113),
        "momentum|60": (1.70, 1.87, 138), "momentum|240": (2.11, 1.31, 89), "nyORB|15": (1.41, 1.07, 156),
        "orderBlock|5": (0.92, 1.04, 313), "orderBlock|15": (1.22, 0.79, 130), "orderBlock|30": (1.80, 0.85, 72),
        "orderBlock|60": (1.30, 1.66, 40), "orderBlock|240": (0.27, 0.00, 10), "pullScalp|5": (0.91, 0.87, 2864),
        "pullScalp|15": (0.95, 1.06, 1118), "pullScalp|30": (0.92, 0.88, 583), "pullScalp|60": (1.03, 0.80, 336),
        "pullScalp|240": (0.96, 1.21, 126), "rsiFade|5": (0.79, 1.17, 162), "rsiFade|15": (1.43, 1.24, 49),
        "rsiFade|30": (0.44, 1.05, 30), "rsiFade|60": (2.84, 9.90, 15), "rsiFade|240": (9.90, 9.90, 4),
        "scalp|5": (1.02, 1.25, 77), "scalp|15": (1.31, 0.70, 49), "scalp|30": (1.62, 1.15, 19),
        "scalp|60": (1.71, 0.00, 15), "scalp|240": (0.00, 0.93, 5), "simpleBreakout|5": (0.97, 0.99, 1135),
        "simpleBreakout|15": (0.97, 1.01, 202), "simpleBreakout|30": (2.06, 1.25, 133), "simpleBreakout|60": (1.28, 1.09, 152),
        "simpleBreakout|240": (1.18, 1.32, 48), "smallTrend|5": (1.03, 0.84, 203), "smallTrend|15": (1.63, 1.13, 76),
        "smallTrend|30": (1.14, 1.02, 74), "smallTrend|60": (1.57, 1.49, 57), "smallTrend|240": (1.52, 0.41, 26),
        "srBounce|5": (0.87, 0.82, 1973), "srBounce|15": (0.81, 0.82, 605), "srBounce|30": (0.92, 0.76, 257),
        "srBounce|60": (1.00, 0.87, 91), "srBounce|240": (0.96, 1.81, 68), "stretch|5": (0.99, 0.63, 313),
        "stretch|15": (0.78, 0.89, 123), "stretch|30": (0.65, 0.90, 66), "stretch|60": (2.42, 0.27, 30),
        "stretch|240": (0.60, 1.25, 12), "trend4hEma|5": (0.98, 1.11, 1172), "trend4hEma|15": (0.97, 0.84, 387),
        "trend4hEma|30": (0.87, 1.03, 194), "trend4hEma|60": (1.09, 1.56, 96), "trend4hEma|240": (0.82, 2.28, 34),
        "trendEMA|5": (0.86, 0.94, 335), "trendEMA|15": (1.41, 1.52, 98), "trendEMA|30": (1.64, 1.03, 65),
        "trendEMA|60": (1.14, 1.46, 44), "trendEMA|240": (1.61, 3.52, 9), "trendMove|5": (1.30, 1.07, 675),
        "trendMove|15": (1.42, 1.13, 363), "trendMove|30": (1.43, 1.15, 222), "trendMove|60": (1.66, 1.21, 227),
        "trendMove|240": (1.80, 1.89, 102), "triangleBO|5": (1.07, 0.86, 934), "triangleBO|15": (0.93, 1.22, 338),
        "triangleBO|30": (0.97, 0.84, 200), "triangleBO|60": (1.20, 0.77, 106), "triangleBO|240": (1.55, 1.19, 51),
        "volumeSpike|5": (1.23, 0.98, 336), "volumeSpike|15": (1.06, 1.31, 174), "volumeSpike|30": (1.05, 1.34, 89),
        "volumeSpike|60": (2.20, 1.26, 54), "volumeSpike|240": (0.87, 1.29, 17),
        "ssD1H1|60": (2.05, 2.39, 56), "ssD1M15|15": (1.71, 2.00, 198), "ssPSAR|240": (2.64, 2.19, 62),
        "ssST|240": (2.98, 0.98, 32), "goldRSniper|240": (1.39, 1.14, 120), "goldRBreakout|60": (1.42, 1.40, 108)
    ]
    /// 4.17.0: the same test with Wide SL / TP.
    static let wideTable: [String: (old: Double, new: Double, n: Int)] = [
        "aiWatcher|5": (1.06, 0.97, 1210), "aiWatcher|15": (1.08, 0.84, 535), "aiWatcher|30": (1.03, 1.09, 282),
        "aiWatcher|60": (1.36, 1.00, 138), "aiWatcher|240": (1.44, 1.61, 71), "asiaSweep|5": (1.18, 0.74, 351),
        "asiaSweep|15": (1.22, 0.93, 259), "asiaSweep|30": (1.45, 1.01, 206), "asiaSweep|60": (1.38, 1.24, 145),
        "breakRetest|5": (1.13, 0.97, 1078), "breakRetest|15": (1.53, 1.20, 398), "breakRetest|30": (1.23, 1.08, 207),
        "breakRetest|60": (1.47, 0.86, 115), "breakRetest|240": (0.52, 0.82, 58), "breakout|5": (1.39, 1.19, 473),
        "breakout|15": (1.59, 0.88, 122), "breakout|30": (2.29, 1.33, 75), "breakout|60": (2.25, 1.46, 71),
        "breakout|240": (9.90, 0.00, 9), "donchian96|5": (1.03, 1.05, 633), "donchian96|15": (1.32, 1.22, 236),
        "donchian96|30": (1.34, 1.29, 140), "donchian96|60": (1.43, 1.43, 86), "donchian96|240": (1.35, 1.20, 29),
        "ema9|5": (1.04, 1.04, 484), "ema9|15": (1.90, 0.89, 156), "ema9|30": (1.26, 1.07, 77),
        "ema9|60": (1.25, 1.07, 60), "ema9|240": (1.63, 0.14, 26), "engulfing|5": (0.95, 1.03, 1303),
        "engulfing|15": (1.52, 1.13, 283), "engulfing|30": (1.19, 0.98, 314), "engulfing|60": (1.48, 1.51, 171),
        "engulfing|240": (1.93, 1.38, 76), "flagBreakout|5": (1.00, 0.97, 659), "flagBreakout|15": (1.29, 1.44, 235),
        "flagBreakout|30": (1.38, 1.44, 143), "flagBreakout|60": (1.44, 1.20, 101), "fvgCE|5": (1.07, 0.99, 964),
        "fvgCE|15": (1.41, 1.02, 295), "fvgCE|30": (1.82, 1.25, 157), "fvgCE|60": (1.20, 0.98, 78),
        "fvgCE|240": (9.90, 0.99, 16), "hlLh|5": (1.06, 1.05, 911), "hlLh|15": (1.09, 1.08, 363),
        "hlLh|30": (1.24, 0.86, 177), "hlLh|60": (1.17, 0.78, 107), "hlLh|240": (1.28, 1.25, 65),
        "insideBar|5": (1.23, 0.97, 1174), "insideBar|15": (1.35, 1.02, 460), "insideBar|30": (1.60, 0.79, 248),
        "insideBar|60": (1.43, 1.54, 98), "insideBar|240": (0.92, 1.06, 74), "londonORB|5": (0.74, 1.58, 80),
        "londonORB|15": (1.02, 1.11, 128), "momThrust|5": (1.39, 0.89, 652), "momThrust|15": (1.32, 1.08, 263),
        "momThrust|30": (1.55, 1.93, 119), "momThrust|60": (1.43, 1.64, 84), "momThrust|240": (1.82, 0.93, 58),
        "momentum|5": (0.99, 0.69, 133), "momentum|15": (1.35, 0.85, 127), "momentum|30": (1.78, 1.40, 65),
        "momentum|60": (1.13, 2.17, 69), "momentum|240": (0.92, 1.86, 53), "nyORB|15": (1.62, 1.62, 111),
        "orderBlock|5": (0.91, 1.08, 275), "orderBlock|15": (1.90, 0.61, 114), "orderBlock|30": (1.92, 1.27, 62),
        "orderBlock|60": (1.04, 0.97, 36), "orderBlock|240": (5.62, 1.41, 10), "pullScalp|5": (1.17, 1.06, 816),
        "pullScalp|15": (1.22, 1.13, 338), "pullScalp|30": (1.18, 1.22, 170), "pullScalp|60": (1.28, 1.19, 120),
        "pullScalp|240": (0.95, 1.34, 58), "rsiFade|5": (0.83, 1.16, 118), "rsiFade|15": (0.52, 0.47, 35),
        "rsiFade|30": (1.01, 0.64, 23), "rsiFade|60": (1.50, 0.00, 11), "rsiFade|240": (9.90, 0.00, 2),
        "scalp|5": (1.45, 1.53, 67), "scalp|15": (1.94, 0.68, 46), "scalp|30": (1.61, 0.94, 18),
        "scalp|60": (0.00, 0.36, 14), "scalp|240": (0.00, 0.96, 5), "simpleBreakout|5": (1.20, 1.07, 666),
        "simpleBreakout|15": (0.76, 1.17, 146), "simpleBreakout|30": (2.82, 1.47, 81), "simpleBreakout|60": (1.60, 0.97, 88),
        "simpleBreakout|240": (0.94, 0.79, 30), "smallTrend|5": (1.65, 1.17, 146), "smallTrend|15": (2.05, 1.55, 56),
        "smallTrend|30": (1.49, 0.61, 56), "smallTrend|60": (1.36, 1.49, 41), "smallTrend|240": (0.77, 0.55, 22),
        "srBounce|5": (0.85, 0.83, 1199), "srBounce|15": (1.00, 0.65, 373), "srBounce|30": (0.61, 0.91, 163),
        "srBounce|60": (0.95, 0.71, 64), "srBounce|240": (1.53, 2.36, 42), "stretch|5": (1.11, 0.75, 272),
        "stretch|15": (1.49, 0.45, 98), "stretch|30": (1.13, 0.44, 56), "stretch|60": (2.48, 0.21, 27),
        "stretch|240": (1.30, 1.38, 12), "trend4hEma|5": (1.27, 1.18, 561), "trend4hEma|15": (1.33, 0.87, 196),
        "trend4hEma|30": (1.66, 1.10, 105), "trend4hEma|60": (1.96, 1.26, 64), "trend4hEma|240": (1.99, 1.94, 28),
        "trendEMA|5": (1.32, 1.29, 268), "trendEMA|15": (1.55, 0.85, 78), "trendEMA|30": (1.72, 1.34, 50),
        "trendEMA|60": (1.76, 0.91, 35), "trendEMA|240": (1.69, 3.36, 8), "trendMove|5": (1.47, 0.98, 357),
        "trendMove|15": (1.90, 1.39, 163), "trendMove|30": (2.14, 1.29, 115), "trendMove|60": (1.84, 1.09, 116),
        "trendMove|240": (2.20, 3.05, 52), "triangleBO|5": (1.22, 1.06, 598), "triangleBO|15": (1.24, 1.02, 197),
        "triangleBO|30": (0.86, 0.99, 113), "triangleBO|60": (0.77, 1.31, 69), "triangleBO|240": (1.33, 0.91, 37),
        "volumeSpike|5": (1.27, 0.96, 268), "volumeSpike|15": (0.95, 1.35, 122), "volumeSpike|30": (1.62, 1.47, 64),
        "volumeSpike|60": (2.00, 1.29, 38), "volumeSpike|240": (0.83, 0.55, 16)
    ]
    static func grade(_ method: String, _ tf: Int, wide: Bool = false) -> Grade? {
        guard let x = (wide ? wideTable : table)["\(method)|\(tf)"] else { return nil }
        if x.old < 1 || x.new < 1 { return .loses }
        return x.old >= 1.15 && x.new >= 1.15 && x.n >= 60 ? .good : .weak
    }
}

/// 4.16.0 one extra rule per method + timeframe, only where it held in ALL three test periods (Jul 2025 - Feb 2026, Mar - Jul 15 2026,
/// Jul 15 - Nov 2026). 73 method + timeframe pairs x 17 rules were tried, so part of the gain is luck: watch the live results.
/// It mostly halves the number of SL at about the same total profit. Follows the 4H trend guard switch. Unknown data never blocks.
enum MethodRule { case highVol, calm, strong, trend1H, morning
    var text: String {
        switch self {
        case .highVol: return "only when the market moves more than normal (ATR above its 200-candle average)"
        case .calm: return "not in an already strong run (ADX below 25)"
        case .strong: return "only in a strong trend (ADX 25 or more)"
        case .trend1H: return "1H trend must agree too (EMA 50 vs 200)"
        case .morning: return "only 04:00-15:59 Dubai"
        }
    }
}
final class MethodRules {
    static let shared = MethodRules()
    static let table: [String: MethodRule] = [        // order tag | minutes
        "H|15": .highVol,
        "H|30": .calm,
        "9|15": .highVol,
        "8|60": .strong,
        "I|5": .trend1H,
        "I|30": .calm,
        "I|60": .calm,
        "M|30": .calm,
        "M|60": .trend1H,
        "D|15": .morning,
        "D|30": .highVol,
        "E|15": .highVol,
        "0|15": .trend1H,
        "6|15": .trend1H,
        "6|30": .highVol
    ]
    private let lock = NSLock()
    private var bars: [Int: [GoldCandle]] = [:]
    func update(_ b: [Int: [GoldCandle]]) { lock.lock(); bars = b; lock.unlock() }

    static func minutes(_ timeframe: String) -> Int {
        let t = timeframe.uppercased(), n = Int(t.filter(\.isNumber)) ?? 0
        return t.contains("H") ? n * 60 : n
    }
    /// ADX(14) and ATR(14) / its 200-candle average on the last closed candle (Wilder, as in the test). nil = not enough candles.
    static func state(_ b: [GoldCandle]) -> (adx: Double, vol: Double)? {
        guard b.count >= 100 else { return nil }
        var a = b[0].high - b[0].low, p = 0.0, m = 0.0, x = 0.0, atrs = [a]
        let k = 1.0 / 14
        for i in 1..<b.count {
            let up = b[i].high - b[i - 1].high, dn = b[i - 1].low - b[i].low
            a += k * (max(b[i].high, b[i - 1].close) - min(b[i].low, b[i - 1].close) - a)
            p += k * ((up > dn && up > 0 ? up : 0) - p)
            m += k * ((dn > up && dn > 0 ? dn : 0) - m)
            x += k * ((p + m > 0 ? 100 * abs(p - m) / (p + m) : 0) - x)
            atrs.append(a)
        }
        let w = atrs.suffix(200), avg = w.reduce(0, +) / Double(w.count)
        return avg > 0 ? (x, a / avg) : nil
    }
    func block(isBuy: Bool, tag: String, timeframe: String, now: TimeInterval) -> String? {
        let tf = Self.minutes(timeframe)
        guard TrendGuard.on, let r = Self.table["\(tag)|\(tf)"] else { return nil }
        lock.lock(); let all = bars; lock.unlock()
        func closed(_ t: Int) -> [GoldCandle] { (all[t] ?? []).filter { $0.time.timeIntervalSince1970 + Double(t * 60) <= now + 1 } }
        let ok: Bool
        switch r {
        case .morning:
            let h = (Int(now) / 3600 + 4) % 24
            ok = h >= 4 && h < 16
        case .trend1H:
            let c = closed(60)
            guard c.count >= 200 else { return nil }
            var e50 = c[0].close, e200 = c[0].close
            for b in c { e50 += 2.0 / 51 * (b.close - e50); e200 += 2.0 / 201 * (b.close - e200) }
            ok = isBuy ? e50 > e200 : e50 < e200
        case .highVol, .calm, .strong:
            let c = closed(tf)
            guard let l = c.last, now - l.time.timeIntervalSince1970 < Double(tf * 60) * 3, let s = Self.state(c) else { return nil }   // old candles: no opinion
            ok = r == .highVol ? s.vol >= 1 : (r == .calm ? s.adx < 25 : s.adx >= 25)
        }
        return ok ? nil : "method rule: " + r.text
    }
}
