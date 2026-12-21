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
    static let exempt: Set<String> = ["2", "Z", "U", "1", "3", "4", "5", "R", "F", "J", "K", "Q"]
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
/// The good ones were picked by looking at both periods, so expect live results to be weaker than these numbers.
enum TestedEdge {
    enum Grade: String { case good = "GOOD", weak = "WEAK", loses = "LOSES" }
    static let table: [String: (old: Double, new: Double, n: Int)] = [
        "asiaSweep|5": (1.11, 0.93, 371), "asiaSweep|15": (0.90, 1.09, 300), "asiaSweep|30": (1.59, 1.16, 265),
        "asiaSweep|60": (1.47, 1.71, 210), "breakout|5": (1.19, 0.96, 1066), "breakout|15": (1.53, 1.10, 215),
        "breakout|30": (2.15, 1.31, 104), "breakout|60": (1.60, 1.76, 116), "breakout|240": (3.12, 9.90, 15),
        "ema9|5": (0.89, 1.15, 370), "ema9|15": (1.23, 0.82, 116), "ema9|30": (0.88, 2.64, 53),
        "ema9|60": (2.44, 1.80, 36), "ema9|240": (1.13, 0.60, 22), "engulfing|5": (0.99, 0.98, 2038),
        "engulfing|15": (1.16, 1.20, 395), "engulfing|30": (1.02, 0.88, 518), "engulfing|60": (1.29, 1.08, 283),
        "engulfing|240": (1.38, 0.97, 116), "hlLh|5": (1.19, 0.89, 1095), "hlLh|15": (1.39, 0.97, 474),
        "hlLh|30": (1.10, 1.22, 254), "hlLh|60": (2.49, 1.11, 147), "hlLh|240": (2.14, 1.80, 85),
        "insideBar|5": (1.01, 0.88, 1717), "insideBar|15": (1.05, 0.87, 717), "insideBar|30": (1.35, 1.13, 374),
        "insideBar|60": (1.88, 1.70, 133), "insideBar|240": (1.00, 1.18, 108), "momThrust|5": (1.16, 1.11, 813),
        "momThrust|15": (1.06, 1.42, 399), "momThrust|30": (1.68, 1.89, 118), "momThrust|60": (2.29, 1.47, 76),
        "momThrust|240": (2.32, 1.11, 57), "momentum|5": (0.74, 1.09, 154), "momentum|15": (1.42, 0.76, 157),
        "momentum|30": (1.34, 1.45, 77), "momentum|60": (2.87, 2.93, 83), "momentum|240": (2.43, 1.37, 53),
        "orderBlock|5": (1.23, 0.91, 286), "orderBlock|15": (1.56, 1.00, 122), "orderBlock|30": (2.00, 1.15, 69),
        "orderBlock|60": (1.28, 1.85, 41), "orderBlock|240": (1.12, 0.00, 12), "pullScalp|5": (1.03, 0.94, 2229),
        "pullScalp|15": (0.91, 0.96, 920), "pullScalp|30": (0.90, 0.93, 485), "pullScalp|60": (1.12, 0.70, 289),
        "pullScalp|240": (0.73, 1.30, 99), "rsiFade|5": (0.75, 0.77, 121), "rsiFade|15": (1.42, 0.60, 41),
        "rsiFade|30": (1.32, 0.92, 24), "rsiFade|60": (1.95, 9.90, 12), "rsiFade|240": (9.90, 9.90, 3),
        "scalp|5": (1.39, 0.87, 147), "scalp|15": (0.85, 1.15, 105), "scalp|30": (0.97, 1.49, 40),
        "scalp|60": (0.74, 1.99, 26), "scalp|240": (0.00, 0.00, 15), "simpleBreakout|5": (0.90, 1.10, 914),
        "simpleBreakout|15": (1.33, 1.21, 159), "simpleBreakout|30": (1.98, 1.58, 107), "simpleBreakout|60": (1.49, 1.11, 116),
        "simpleBreakout|240": (1.95, 1.86, 44), "smallTrend|5": (1.23, 1.00, 283), "smallTrend|15": (1.52, 1.67, 107),
        "smallTrend|30": (1.47, 1.21, 113), "smallTrend|60": (1.60, 1.87, 71), "smallTrend|240": (1.24, 0.95, 35),
        "srBounce|5": (0.98, 0.84, 1332), "srBounce|15": (0.79, 0.78, 435), "srBounce|30": (1.24, 1.15, 190),
        "srBounce|60": (0.91, 0.74, 53), "srBounce|240": (1.74, 2.35, 54), "stretch|5": (1.39, 0.52, 273),
        "stretch|15": (1.20, 0.59, 117), "stretch|30": (0.54, 0.54, 63), "stretch|60": (2.51, 0.79, 31),
        "stretch|240": (0.63, 1.48, 16), "trendEMA|5": (1.02, 0.84, 234), "trendEMA|15": (1.59, 1.18, 74),
        "trendEMA|30": (1.87, 1.33, 53), "trendEMA|60": (2.52, 1.11, 42), "trendEMA|240": (1.12, 3.99, 14),
        "trendMove|5": (1.26, 1.14, 477), "trendMove|15": (1.36, 1.46, 283), "trendMove|30": (1.49, 1.24, 149),
        "trendMove|60": (1.48, 1.41, 182), "trendMove|240": (2.44, 2.14, 83), "volumeSpike|5": (1.07, 0.86, 241),
        "volumeSpike|15": (1.05, 1.77, 112), "volumeSpike|30": (1.28, 2.88, 53), "volumeSpike|60": (2.83, 1.10, 35),
        "volumeSpike|240": (0.54, 1.31, 16), "breakRetest|5": (1.09, 1.01, 2036), "trend4hEma|5": (0.98, 1.15, 1300),
        "londonORB|5": (0.72, 1.14, 121), "fvgCE|5": (1.13, 1.02, 2103), "triangleBO|5": (1.20, 0.93, 916),
        "donchian96|5": (1.12, 1.01, 1277), "breakRetest|15": (1.15, 0.94, 704), "trend4hEma|15": (1.03, 0.95, 414),
        "londonORB|15": (1.19, 1.52, 156), "nyORB|15": (1.73, 1.41, 127), "fvgCE|15": (1.39, 1.57, 653),
        "triangleBO|15": (1.00, 1.37, 323), "donchian96|15": (1.36, 1.18, 494), "breakRetest|30": (1.13, 1.08, 384),
        "trend4hEma|30": (0.98, 1.07, 194), "fvgCE|30": (1.71, 0.92, 315), "triangleBO|30": (1.17, 0.93, 181),
        "donchian96|30": (1.43, 1.19, 294), "breakRetest|60": (1.49, 1.77, 197), "trend4hEma|60": (1.23, 1.60, 99),
        "fvgCE|60": (1.19, 0.82, 138), "triangleBO|60": (1.18, 0.78, 94), "donchian96|60": (1.75, 1.80, 174),
        "breakRetest|240": (0.92, 0.81, 82), "trend4hEma|240": (0.99, 2.93, 32), "fvgCE|240": (0.76, 0.87, 29),
        "triangleBO|240": (1.29, 0.95, 45), "donchian96|240": (2.99, 1.72, 50), "flagBreakout|5": (1.00, 1.22, 1012), "flagBreakout|15": (1.33, 1.38, 350), "flagBreakout|30": (1.30, 2.33, 221), "flagBreakout|60": (1.32, 0.87, 138),
        "aiWatcher|5": (1.01, 1.03, 6513), "aiWatcher|15": (1.01, 0.98, 2483), "aiWatcher|30": (1.03, 0.98, 1301), "aiWatcher|60": (1.09, 0.96, 537), "aiWatcher|240": (1.35, 1.27, 185),
        "ssD1H1|60": (2.05, 2.39, 56), "ssD1M15|15": (1.71, 2.00, 198), "ssPSAR|240": (2.64, 2.19, 62),
        "ssST|240": (2.98, 0.98, 32), "goldRSniper|240": (1.39, 1.14, 120), "goldRBreakout|60": (1.42, 1.40, 108)
    ]
    static func grade(_ method: String, _ tf: Int) -> Grade? {
        guard let x = table["\(method)|\(tf)"] else { return nil }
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
