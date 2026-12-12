import Foundation

// MARK: - Pro strategies (app 3.2.16)
// Seven classic price-action setups on real gold candles (closed bars only, oldest first). Pure functions: no network,
// no UI, no orders. The engine decides what to do with a signal (analysis only, or auto-entry when every gate is on).
// The detectors never invent a fill price: they return the structural stop from real candles and the close of the
// trigger bar as a reference; the app uses the live price for the order and derives TP from the chosen R:R.

enum ProStrategy: String, CaseIterable, Identifiable {
    case silverBullet = "pro_silver_bullet"
    case unicorn = "pro_unicorn"
    case turtleSoup = "pro_turtle_soup"
    case amd = "pro_amd"
    case wyckoff = "pro_wyckoff"
    case qm = "pro_qm"
    case smc = "pro_smc"
    // 3.2.39: all seven Pro patterns removed (Silver Bullet, Unicorn, Turtle Soup, AMD, Wyckoff, QM, SMC): none listed or traded.
    static var allCases: [ProStrategy] { [] }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .silverBullet: return "ICT Silver Bullet"
        case .unicorn: return "ICT Unicorn"
        case .turtleSoup: return "Turtle Soup"
        case .amd: return "AMD Model (ICT)"
        case .wyckoff: return "Wyckoff"
        case .qm: return "QM Pattern (Quasimodo)"
        case .smc: return "SMC"
        }
    }

    var logName: String {
        switch self {
        case .silverBullet: return "ICT SILVER BULLET"
        case .unicorn: return "ICT UNICORN"
        case .turtleSoup: return "TURTLE SOUP"
        case .amd: return "AMD"
        case .wyckoff: return "WYCKOFF"
        case .qm: return "QM"
        case .smc: return "SMC"
        }
    }

    /// Timeframe the pattern is read on.
    var timeframe: String {
        switch self {
        case .wyckoff, .qm: return "M15"
        default: return "M5"
        }
    }

    /// XM GOLD backtest (2025-26 for M5 setups, 2023-26 for the M15 ones), with the H4 trend filter and 2R. See tests/xm_backtest.
    var backtestWorks: Bool {
        switch self {
        case .turtleSoup, .amd: return false
        default: return true
        }
    }

    var backtestNote: String {
        switch self {
        case .silverBullet: return "Backtest (XM, H4 trend on): profit factor 1.54 train / 1.17 test."
        case .unicorn: return "Backtest (XM, H4 trend on): profit factor 1.42 train / 1.22 test. Best Pro setup."
        case .turtleSoup: return "Backtest (XM): lost money in the test period (PF 0.90), keep OFF."
        case .amd: return "Backtest (XM): only 20 trades and a loss in the test period, keep OFF."
        case .wyckoff: return "Backtest (XM, 2023-26): profitable but rare (about 24 trades in 3.9 years)."
        case .qm: return "Backtest (XM, H4 trend on): PF 1.11 train / 1.76 test, about break-even without the filter."
        case .smc: return "Backtest (XM, H4 trend on): PF 1.17 train / 1.08 test. Weak without the filter."
        }
    }

    /// M15 patterns are only evaluated when an M15 candle has just closed.
    var needsM15Close: Bool { timeframe == "M15" }

    var summary: String {
        switch self {
        case .silverBullet:
            return "Inside a London / NY AM / NY PM Silver Bullet hour (03-04, 10-11, 14-15 New York time): a sweep of a recent swing high or low, a displacement that leaves a Fair Value Gap, then the first retest of that gap in the direction of the displacement."
        case .unicorn:
            return "Liquidity sweep, then a market-structure shift, where the Fair Value Gap of the shift overlaps a breaker block (the failed order block before the sweep). Entry is the first retest of the overlap."
        case .turtleSoup:
            return "A false break of the prior-day high or low, the Asian-session high or low, or the 20-bar H1 extreme, that closes back inside on the same few bars. Trades the reclaim against the failed break."
        case .amd:
            return "ICT Power of 3: an Asian-range accumulation (20:00-24:00 New York), a manipulation sweep of one side during the London or NY AM killzone, then distribution back through the middle of the range in the opposite direction."
        case .wyckoff:
            return "On M15: a sideways trading range with at least two touches of each edge, a spring (undercut of support that closes back inside) or upthrust, then a Sign of Strength / Weakness bar that closes through 60% of the range."
        case .qm:
            return "On M15: left shoulder, a head that takes liquidity beyond it, a lower low (or higher high) that shifts structure, a right shoulder lower than the head, then entry on the close through the neck."
        case .smc:
            return "A checklist on M5: break of structure or change of character, plus a retest of the order block or Fair Value Gap that caused it, scored with liquidity sweep and M15 trend alignment (needs 4 of 5)."
        }
    }
}

struct ProSignal {
    let strategy: ProStrategy
    let direction: String        // "BUY" or "SELL"
    let refPrice: Double         // close of the trigger bar (reference only, never used as a fill price)
    let stop: Double             // structural stop from real candles (buffer included)
    let barTime: TimeInterval    // OPEN time of the trigger bar
    let key: String              // de-duplication key: one signal per setup
    let reason: String
    let targetHint: Double?      // optional structural target (shown in the plan, never traded)
}

struct ProMarket {
    let m5: [GoldCandle]         // closed M5 bars
    let m15: [GoldCandle]        // closed M15 bars (resampled from M5)
    let h1: [GoldCandle]         // closed H1 bars (resampled from M5)
}

enum ProDetectors {
    // MARK: Entry point
    static func evaluate(_ s: ProStrategy, _ m: ProMarket) -> ProSignal? {
        switch s {
        case .silverBullet: return silverBullet(m)
        case .unicorn: return unicorn(m)
        case .turtleSoup: return turtleSoup(m)
        case .amd: return amd(m)
        case .wyckoff: return wyckoff(m)
        case .qm: return qm(m)
        case .smc: return smc(m)
        }
    }

    // MARK: Helpers
    struct Swing { let idx: Int; let price: Double; let isHigh: Bool }
    struct Gap { let idx: Int; let bullish: Bool; let lo: Double; let hi: Double }

    static let nyCal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600)!
        return c
    }()

    /// New York calendar day id (yyyymmdd) and minutes since New York midnight.
    static func ny(_ t: Date) -> (day: Int, minute: Int) {
        let c = nyCal.dateComponents([.year, .month, .day, .hour, .minute], from: t)
        return ((c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0), (c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    /// Trading day id: the FX / gold day rolls at 17:00 New York.
    static func tradingDayId(_ t: Date) -> Int {
        let c = nyCal.dateComponents([.year, .month, .day], from: t.addingTimeInterval(7 * 3600))
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    static func atr(_ b: [GoldCandle], _ period: Int = 14) -> Double {
        guard b.count > period else { return 0 }
        var sum = 0.0
        for i in (b.count - period)..<b.count {
            let pc = b[i - 1].close
            sum += max(b[i].high - b[i].low, abs(b[i].high - pc), abs(b[i].low - pc))
        }
        return sum / Double(period)
    }

    static func emaLast(_ values: [Double], _ period: Int) -> Double {
        guard let first = values.first else { return 0 }
        let k = 2.0 / Double(period + 1)
        var e = first
        for v in values.dropFirst() { e = v * k + e * (1 - k) }
        return e
    }

    /// Confirmed fractal swings: `left` bars before and `right` bars after are lower (highs) / higher (lows).
    static func swings(_ b: [GoldCandle], left: Int, right: Int) -> [Swing] {
        var out: [Swing] = []
        guard b.count > left + right else { return out }
        for i in left..<(b.count - right) {
            var isH = true
            var isL = true
            for k in 1...left {
                if b[i - k].high >= b[i].high { isH = false }
                if b[i - k].low <= b[i].low { isL = false }
            }
            for k in 1...right {
                if b[i + k].high > b[i].high { isH = false }
                if b[i + k].low < b[i].low { isL = false }
            }
            if isH { out.append(Swing(idx: i, price: b[i].high, isHigh: true)) }
            if isL { out.append(Swing(idx: i, price: b[i].low, isHigh: false)) }
        }
        return out
    }

    /// Alternating high / low sequence (consecutive same-type swings keep the more extreme one).
    static func zigzag(_ s: [Swing]) -> [Swing] {
        var out: [Swing] = []
        for sw in s {
            if let l = out.last, l.isHigh == sw.isHigh {
                if (sw.isHigh && sw.price > l.price) || (!sw.isHigh && sw.price < l.price) { out[out.count - 1] = sw }
            } else {
                out.append(sw)
            }
        }
        return out
    }

    /// Fair Value Gap made by bars j-2, j-1, j (the gap is between bar j-2 and bar j).
    static func gap(_ b: [GoldCandle], at j: Int, minSize: Double) -> Gap? {
        guard j >= 2, j < b.count else { return nil }
        let a = b[j - 2]
        let c = b[j]
        if c.low - a.high >= minSize { return Gap(idx: j, bullish: true, lo: a.high, hi: c.low) }
        if a.low - c.high >= minSize { return Gap(idx: j, bullish: false, lo: c.high, hi: a.low) }
        return nil
    }

    static func minValue(_ b: [GoldCandle], _ r: ClosedRange<Int>, low: Bool) -> Double {
        var v = low ? Double.greatestFiniteMagnitude : -Double.greatestFiniteMagnitude
        for i in r { v = low ? min(v, b[i].low) : max(v, b[i].high) }
        return v
    }

    static func clusters(_ idxs: [Int], gap: Int) -> Int {
        var count = 0
        var lastIdx = -1000
        for i in idxs.sorted() {
            if i - lastIdx >= gap { count += 1 }
            lastIdx = i
        }
        return count
    }

    static func signal(_ s: ProStrategy, _ dir: String, _ b: [GoldCandle], stop: Double, key: String, reason: String, target: Double? = nil) -> ProSignal {
        let last = b[b.count - 1]
        return ProSignal(strategy: s, direction: dir, refPrice: last.close, stop: stop,
                         barTime: last.time.timeIntervalSince1970, key: key, reason: reason, targetHint: target)
    }

    static func stamp(_ b: [GoldCandle], _ i: Int) -> Int { Int(b[i].time.timeIntervalSince1970) }

    // MARK: 1. ICT Silver Bullet
    static func silverBullet(_ m: ProMarket) -> ProSignal? {
        let b = m.m5
        let n = b.count
        guard n >= 90 else { return nil }
        let last = b[n - 1]
        let minute = ny(last.time).minute
        let inWindow = (minute >= 180 && minute < 240) || (minute >= 600 && minute < 660) || (minute >= 840 && minute < 900)
        guard inWindow else { return nil }
        let a = atr(b)
        guard a > 0 else { return nil }
        let sw = swings(b, left: 3, right: 3)
        let minGap = max(0.15 * a, 0.2)

        for buy in [true, false] {
            for k in max(10, n - 18)..<(n - 2) {
                guard let liq = sw.last(where: { $0.isHigh != buy && $0.idx + 3 <= k && $0.idx >= k - 90 }) else { continue }
                let swept = buy ? (b[k].low < liq.price - 0.05 * a) : (b[k].high > liq.price + 0.05 * a)
                guard swept else { continue }
                var reclaimed = false
                for r in k...min(k + 2, n - 1) where buy ? (b[r].close > liq.price) : (b[r].close < liq.price) {
                    reclaimed = true
                    break
                }
                guard reclaimed else { continue }
                for j in (k + 1)..<(n - 1) {
                    guard j - 2 >= k, let g = gap(b, at: j, minSize: minGap), g.bullish == buy else { continue }
                    let disp = b[j - 1]
                    guard abs(disp.close - disp.open) >= 0.6 * a, (disp.close > disp.open) == buy else { continue }
                    var clean = true
                    for t in (j + 1)..<(n - 1) {
                        if buy ? (b[t].low <= g.hi) : (b[t].high >= g.lo) { clean = false; break }
                    }
                    guard clean else { continue }
                    let touch = buy ? (last.low <= g.hi && last.close > g.lo) : (last.high >= g.lo && last.close < g.hi)
                    guard touch else { continue }
                    let ext = minValue(b, k...(n - 1), low: buy)
                    let stop = buy ? min(ext, g.lo) - 0.1 * a : max(ext, g.hi) + 0.1 * a
                    let dir = buy ? "BUY" : "SELL"
                    let why = String(format: "%@ side swept %.2f, FVG %.2f-%.2f retested", buy ? "sell-side" : "buy-side", liq.price, g.lo, g.hi)
                    return signal(.silverBullet, dir, b, stop: stop, key: "SB|\(dir)|\(stamp(b, j))", reason: why)
                }
            }
        }
        return nil
    }

    // MARK: 2. ICT Unicorn (breaker block overlapping a Fair Value Gap)
    static func unicorn(_ m: ProMarket) -> ProSignal? {
        let b = m.m5
        let n = b.count
        guard n >= 90 else { return nil }
        let a = atr(b)
        guard a > 0 else { return nil }
        let last = b[n - 1]
        let sw = swings(b, left: 3, right: 3)
        let minGap = max(0.15 * a, 0.2)

        for buy in [true, false] {
            for s in max(12, n - 34)..<(n - 4) {
                guard let liq = sw.last(where: { $0.isHigh != buy && $0.idx + 3 <= s && $0.idx >= s - 90 }) else { continue }
                guard buy ? (b[s].low < liq.price - 0.05 * a) : (b[s].high > liq.price + 0.05 * a) else { continue }
                guard let pivot = sw.last(where: { $0.isHigh == buy && $0.idx + 3 <= s && $0.idx >= s - 60 }) else { continue }
                guard let mss = ((s + 1)..<n).first(where: { buy ? (b[$0].close > pivot.price) : (b[$0].close < pivot.price) }),
                      mss - s <= 16 else { continue }
                // breaker: the last candle in the direction of the trade before the sweep that was then closed through
                var breaker: Int? = nil
                var x = s - 1
                while x >= max(pivot.idx - 2, 0) {
                    let sameDir = buy ? (b[x].close > b[x].open) : (b[x].close < b[x].open)
                    if sameDir {
                        let failed = ((x + 1)...s).contains(where: { buy ? (b[$0].close < b[x].low) : (b[$0].close > b[x].high) })
                        if failed { breaker = x; break }
                    }
                    x -= 1
                }
                guard let bi = breaker else { continue }
                let zl = b[bi].low
                let zh = b[bi].high
                var overlapLo = 0.0
                var overlapHi = 0.0
                var gapIdx = -1
                for j in (s + 2)...min(mss + 1, n - 1) {
                    guard let g = gap(b, at: j, minSize: minGap), g.bullish == buy else { continue }
                    let lo = max(g.lo, zl)
                    let hi = min(g.hi, zh)
                    if hi > lo { overlapLo = lo; overlapHi = hi; gapIdx = j; break }
                }
                guard gapIdx >= 0, n - 1 > gapIdx else { continue }
                var clean = true
                for t in (gapIdx + 1)..<(n - 1) {
                    if buy ? (b[t].low <= overlapHi) : (b[t].high >= overlapLo) { clean = false; break }
                    if buy ? (b[t].close < zl) : (b[t].close > zh) { clean = false; break }
                }
                guard clean else { continue }
                let touch = buy ? (last.low <= overlapHi && last.close > overlapLo && last.close > zl)
                                : (last.high >= overlapLo && last.close < overlapHi && last.close < zh)
                guard touch else { continue }
                let ext = minValue(b, s...(n - 1), low: buy)
                let stop = buy ? min(ext, overlapLo) - 0.1 * a : max(ext, overlapHi) + 0.1 * a
                let dir = buy ? "BUY" : "SELL"
                let why = String(format: "sweep of %.2f, structure shift, breaker %.2f-%.2f overlaps FVG (%.2f-%.2f)", liq.price, zl, zh, overlapLo, overlapHi)
                return signal(.unicorn, dir, b, stop: stop, key: "UNI|\(dir)|\(stamp(b, s))", reason: why)
            }
        }
        return nil
    }

    // MARK: Asian range (20:00-24:00 New York) shared by Turtle Soup and AMD
    static func asianRange(_ b: [GoldCandle]) -> (hi: Double, lo: Double, endIdx: Int, day: Int)? {
        let n = b.count
        guard n > 40 else { return nil }
        let cur = ny(b[n - 1].time)
        guard cur.minute < 630 else { return nil }          // evaluated from midnight until 10:30 New York
        var hi = -Double.greatestFiniteMagnitude
        var lo = Double.greatestFiniteMagnitude
        var cnt = 0
        var endIdx = -1
        var prevDay: Int? = nil
        var i = n - 1
        while i >= 0 {
            let p = ny(b[i].time)
            if p.day == cur.day { i -= 1; continue }
            if prevDay == nil { prevDay = p.day }
            if p.day != prevDay { break }
            if p.minute >= 1200 {
                hi = max(hi, b[i].high)
                lo = min(lo, b[i].low)
                cnt += 1
                if endIdx < 0 { endIdx = i }
            } else if cnt > 0 {
                break
            }
            i -= 1
        }
        guard cnt >= 30, endIdx >= 0 else { return nil }
        return (hi, lo, endIdx, cur.day)
    }

    // MARK: 3. Turtle Soup
    static func turtleSoup(_ m: ProMarket) -> ProSignal? {
        let b = m.m5
        let n = b.count
        guard n >= 150 else { return nil }
        let a = atr(b)
        guard a > 0 else { return nil }
        let ids = b.map { tradingDayId($0.time) }
        let curDay = ids[n - 1]
        var levels: [(name: String, price: Double, isHigh: Bool)] = []
        if let pd = ids.last(where: { $0 < curDay }) {
            var hi = -Double.greatestFiniteMagnitude
            var lo = Double.greatestFiniteMagnitude
            var cnt = 0
            for i in 0..<n where ids[i] == pd {
                hi = max(hi, b[i].high)
                lo = min(lo, b[i].low)
                cnt += 1
            }
            if cnt >= 100 {
                levels.append(("prior-day high", hi, true))
                levels.append(("prior-day low", lo, false))
            }
        }
        if let asia = asianRange(b) {
            levels.append(("Asian high", asia.hi, true))
            levels.append(("Asian low", asia.lo, false))
        }
        if m.h1.count >= 30 {
            let ref = Array(m.h1[(m.h1.count - 24)..<(m.h1.count - 3)])
            levels.append(("20-bar H1 high", ref.map { $0.high }.max() ?? 0, true))
            levels.append(("20-bar H1 low", ref.map { $0.low }.min() ?? 0, false))
        }
        for lv in levels where lv.price > 0 {
            let L = lv.price
            for w in max(8, n - 10)..<n {
                let broke = lv.isHigh ? (b[w].high > L + 0.05 * a) : (b[w].low < L - 0.05 * a)
                guard broke else { continue }
                let freshBefore = ((w - 6)..<w).allSatisfy { lv.isHigh ? (b[$0].high <= L) : (b[$0].low >= L) }
                guard freshBefore else { continue }
                guard let r = (w..<n).first(where: { lv.isHigh ? (b[$0].close < L) : (b[$0].close > L) }),
                      r == n - 1, r - w <= 6 else { continue }
                let ext = minValue(b, w...r, low: !lv.isHigh)
                guard abs(ext - L) <= 2.5 * a else { continue }
                let dir = lv.isHigh ? "SELL" : "BUY"
                let stop = lv.isHigh ? ext + 0.1 * a : ext - 0.1 * a
                let why = String(format: "false break of %@ %.2f (extreme %.2f) reclaimed", lv.name, L, ext)
                return signal(.turtleSoup, dir, b, stop: stop, key: "TS|\(dir)|\(lv.name)|\(curDay)", reason: why)
            }
        }
        return nil
    }

    // MARK: 4. AMD model (Accumulation / Manipulation / Distribution)
    static func amd(_ m: ProMarket) -> ProSignal? {
        let b = m.m5
        let n = b.count
        guard n >= 150, let r = asianRange(b) else { return nil }
        let a = atr(b)
        guard a > 0 else { return nil }
        let a15 = m.m15.count > 20 ? atr(m.m15) : a * 1.7
        let rng = r.hi - r.lo
        guard rng >= 0.5 * a15, rng <= 4.5 * a15 else { return nil }
        let mid = (r.hi + r.lo) / 2
        let last = b[n - 1]
        guard r.endIdx + 1 < n - 1 else { return nil }

        for buy in [true, false] {
            for k in max(r.endIdx + 1, n - 48)..<(n - 1) {
                let minute = ny(b[k].time).minute
                guard (minute >= 120 && minute < 300) || (minute >= 420 && minute < 600) else { continue }
                let sweep = buy ? (b[k].low < r.lo - 0.1 * a) : (b[k].high > r.hi + 0.1 * a)
                guard sweep else { continue }
                if r.endIdx + 1 < k {
                    let oppTaken = ((r.endIdx + 1)..<k).contains(where: { buy ? (b[$0].high > r.hi + 0.1 * a) : (b[$0].low < r.lo - 0.1 * a) })
                    guard !oppTaken else { continue }
                }
                let ext = minValue(b, k...(n - 1), low: buy)
                guard abs(ext - (buy ? r.lo : r.hi)) <= 4 * a else { continue }
                guard n - 1 - k <= 36 else { continue }
                let trigger = buy ? (last.close > mid && last.close > last.open) : (last.close < mid && last.close < last.open)
                guard trigger, abs(last.close - last.open) >= 0.5 * a else { continue }
                let earlier = (k..<(n - 1)).contains(where: { buy ? (b[$0].close > mid) : (b[$0].close < mid) })
                guard !earlier else { continue }
                let dir = buy ? "BUY" : "SELL"
                let stop = buy ? ext - 0.1 * a : ext + 0.1 * a
                let why = String(format: "Asian range %.2f-%.2f, %@ side swept in killzone, distribution through %.2f", r.lo, r.hi, buy ? "low" : "high", mid)
                return signal(.amd, dir, b, stop: stop, key: "AMD|\(dir)|\(r.day)", reason: why, target: buy ? r.hi : r.lo)
            }
        }
        return nil
    }

    // MARK: 5. Wyckoff (spring / upthrust + SOS / SOW) on M15
    static func wyckoff(_ m: ProMarket) -> ProSignal? {
        let b = m.m15
        let n = b.count
        guard n >= 70 else { return nil }
        let a = atr(b)
        guard a > 0 else { return nil }
        let last = b[n - 1]
        for buy in [true, false] {
            for s in max(50, n - 10)..<(n - 1) {
                let win = Array(b[(s - 48)..<s])
                let sup = win.map { $0.low }.min() ?? 0
                let res = win.map { $0.high }.max() ?? 0
                let R = res - sup
                guard R >= 1.5 * a, R <= 7 * a else { continue }
                guard abs(b[s - 1].close - b[s - 48].close) <= 0.6 * R else { continue }
                var supTouch: [Int] = []
                var resTouch: [Int] = []
                for (i, c) in win.enumerated() {
                    if c.low <= sup + 0.3 * a { supTouch.append(i) }
                    if c.high >= res - 0.3 * a { resTouch.append(i) }
                }
                guard clusters(supTouch, gap: 3) >= 2, clusters(resTouch, gap: 3) >= 2 else { continue }
                let test = b[s]
                if buy {
                    guard test.low < sup - 0.05 * a, test.close > sup, sup - test.low <= 1.5 * a else { continue }
                } else {
                    guard test.high > res + 0.05 * a, test.close < res, test.high - res <= 1.5 * a else { continue }
                }
                guard !((s + 1)..<n).contains(where: { buy ? (b[$0].close < sup) : (b[$0].close > res) }) else { continue }
                let thr = buy ? sup + 0.6 * R : res - 0.6 * R
                let strong = buy ? (last.close > thr && last.close > last.open) : (last.close < thr && last.close < last.open)
                guard strong, abs(last.close - last.open) >= 0.8 * a else { continue }
                guard !((s + 1)..<(n - 1)).contains(where: { buy ? (b[$0].close > thr) : (b[$0].close < thr) }) else { continue }
                let ext = minValue(b, s...(n - 1), low: buy)
                let stop = buy ? ext - 0.1 * a : ext + 0.1 * a
                let dir = buy ? "BUY" : "SELL"
                let why = String(format: "range %.2f-%.2f, %@, %@ through %.2f", sup, res, buy ? "spring" : "upthrust", buy ? "SOS" : "SOW", thr)
                return signal(.wyckoff, dir, b, stop: stop, key: "WY|\(dir)|\(stamp(b, s))", reason: why, target: buy ? res : sup)
            }
        }
        return nil
    }

    // MARK: 6. QM / Quasimodo on M15
    static func qm(_ m: ProMarket) -> ProSignal? {
        let b = m.m15
        let n = b.count
        guard n >= 60 else { return nil }
        let a = atr(b)
        guard a > 0 else { return nil }
        let zz = zigzag(swings(b, left: 2, right: 2))
        guard zz.count >= 5 else { return nil }
        let last = b[n - 1]
        let prev = b[n - 2]
        for bear in [true, false] {
            guard let rsPos = zz.lastIndex(where: { $0.isHigh == bear }), rsPos >= 4 else { continue }
            let rs = zz[rsPos]
            let n2 = zz[rsPos - 1]
            let head = zz[rsPos - 2]
            let n1 = zz[rsPos - 3]
            let ls = zz[rsPos - 4]
            if bear {
                guard head.price > ls.price + 0.1 * a, n2.price < n1.price - 0.1 * a,
                      rs.price < head.price - 0.25 * a, rs.price > n1.price, rs.price - n2.price >= 0.8 * a else { continue }
            } else {
                guard head.price < ls.price - 0.1 * a, n2.price > n1.price + 0.1 * a,
                      rs.price > head.price + 0.25 * a, rs.price < n1.price, n2.price - rs.price >= 0.8 * a else { continue }
            }
            guard n - 1 - rs.idx <= 16, head.idx - ls.idx <= 40 else { continue }
            let broke = bear ? (last.close < n2.price - 0.02 * a && prev.close >= n2.price)
                             : (last.close > n2.price + 0.02 * a && prev.close <= n2.price)
            guard broke else { continue }
            guard !((rs.idx + 1)..<(n - 1)).contains(where: { bear ? (b[$0].close < n2.price) : (b[$0].close > n2.price) }) else { continue }
            let dir = bear ? "SELL" : "BUY"
            let stop = bear ? head.price + 0.1 * a : head.price - 0.1 * a
            let why = String(format: "LS %.2f, head %.2f, neck %.2f, RS %.2f, neck broken", ls.price, head.price, n2.price, rs.price)
            return signal(.qm, dir, b, stop: stop, key: "QM|\(dir)|\(stamp(b, head.idx))", reason: why)
        }
        return nil
    }

    // MARK: 7. SMC checklist on M5
    static func smc(_ m: ProMarket) -> ProSignal? {
        let b = m.m5
        let n = b.count
        guard n >= 120 else { return nil }
        let a = atr(b)
        guard a > 0 else { return nil }
        let last = b[n - 1]
        let sw = swings(b, left: 3, right: 3)
        let minGap = max(0.15 * a, 0.2)
        var htfBull: Bool? = nil
        if m.m15.count >= 60 {
            let closes = m.m15.map { $0.close }
            htfBull = emaLast(closes, 21) > emaLast(closes, 50)
        }

        for buy in [true, false] {
            var j = n - 2
            while j >= max(n - 24, 20) {
                defer { j -= 1 }
                guard let S = sw.last(where: { $0.isHigh == buy && $0.idx + 3 <= j && $0.idx >= j - 60 }) else { continue }
                guard buy ? (b[j].close > S.price) : (b[j].close < S.price) else { continue }
                guard abs(b[j].close - b[j].open) >= 0.6 * a else { continue }   // the break must be a displacement candle
                guard !((S.idx + 1)..<j).contains(where: { buy ? (b[$0].close > S.price) : (b[$0].close < S.price) }) else { continue }
                let opp = sw.filter { $0.isHigh != buy && $0.idx < S.idx }
                guard opp.count >= 2 else { continue }
                let l1 = opp[opp.count - 1]
                let l2 = opp[opp.count - 2]
                let continuation = buy ? (l1.price > l2.price) : (l1.price < l2.price)
                let kind = continuation ? "BOS" : "CHoCH"

                let from = max(0, j - 24)
                var originIdx = from
                for i in from...j where buy ? (b[i].low < b[originIdx].low) : (b[i].high > b[originIdx].high) { originIdx = i }
                guard originIdx < j else { continue }

                var sweep = false
                if let liq = sw.last(where: { $0.isHigh != buy && $0.idx + 3 <= originIdx && $0.idx >= originIdx - 60 }) {
                    sweep = buy ? (b[originIdx].low < liq.price - 0.05 * a) : (b[originIdx].high > liq.price + 0.05 * a)
                }
                // order block: the last opposite-colour candle at or just before the origin of the impulse
                var ob: (lo: Double, hi: Double)? = nil
                var x = min(originIdx + 2, j - 1)
                while x >= max(originIdx - 3, 0) {
                    let opposite = buy ? (b[x].close < b[x].open) : (b[x].close > b[x].open)
                    if opposite { ob = (b[x].low, b[x].high); break }
                    x -= 1
                }
                // fair value gap created by the impulse
                var fv: Gap? = nil
                if originIdx + 1 <= j {
                    for jj in max(originIdx + 1, 2)...j {
                        if let g = gap(b, at: jj, minSize: minGap), g.bullish == buy { fv = g; break }
                    }
                }
                var zones: [(lo: Double, hi: Double)] = []
                if let o = ob { zones.append(o) }
                if let g = fv { zones.append((g.lo, g.hi)) }
                guard !zones.isEmpty, n - 1 > j else { continue }

                func touches(_ bar: GoldCandle, _ z: (lo: Double, hi: Double)) -> Bool {
                    buy ? (bar.low <= z.hi) : (bar.high >= z.lo)
                }
                guard let hit = zones.first(where: { touches(last, $0) && (buy ? last.close > $0.lo : last.close < $0.hi) }) else { continue }
                var firstRetest = true
                for t in (j + 1)..<(n - 1) where zones.contains(where: { touches(b[t], $0) }) { firstRetest = false; break }
                guard firstRetest else { continue }
                let originExt = buy ? b[originIdx].low : b[originIdx].high
                guard !((originIdx + 1)..<n).contains(where: { buy ? (b[$0].close < originExt) : (b[$0].close > originExt) }) else { continue }

                let htf = htfBull.map { $0 == buy } ?? false
                let score = 1 + (sweep ? 1 : 0) + (ob != nil ? 1 : 0) + (fv != nil ? 1 : 0) + (htf ? 1 : 0)
                guard sweep, score >= 4 else { continue }
                let dir = buy ? "BUY" : "SELL"
                let stop = buy ? min(originExt, hit.lo) - 0.1 * a : max(originExt, hit.hi) + 0.1 * a
                let why = "\(kind) ✓ sweep \(sweep ? "✓" : "–") OB \(ob != nil ? "✓" : "–") FVG \(fv != nil ? "✓" : "–") M15 trend \(htf ? "✓" : "–") (\(score)/5)"
                return signal(.smc, dir, b, stop: stop, key: "SMC|\(dir)|\(stamp(b, S.idx))|\(stamp(b, j))", reason: why)
            }
        }
        return nil
    }

    // MARK: Resampling (closed buckets only)
    static func resample(_ bars: [GoldCandle], minutes: Int, barSeconds: Double = 300) -> [GoldCandle] {
        let sec = Double(minutes * 60)
        var out: [GoldCandle] = []
        var cur: GoldCandle? = nil
        var curBucket = -1.0
        for bar in bars {
            let t = bar.time.timeIntervalSince1970
            let bucket = (t / sec).rounded(.down) * sec
            if bucket != curBucket {
                if let c = cur { out.append(c) }
                cur = GoldCandle(time: Date(timeIntervalSince1970: bucket), open: bar.open, high: bar.high, low: bar.low, close: bar.close, volume: bar.volume)
                curBucket = bucket
            } else if var c = cur {
                c.high = max(c.high, bar.high)
                c.low = min(c.low, bar.low)
                c.close = bar.close
                c.volume += bar.volume
                cur = c
            }
        }
        if let c = cur, let lastBar = bars.last, lastBar.time.timeIntervalSince1970 + barSeconds >= curBucket + sec - 0.5 {
            out.append(c)
        }
        return out
    }
}

/// One line of the Pro tab's signal list.
struct ProSignalRecord: Identifiable {
    let id = UUID()
    let time: String
    let strategy: ProStrategy
    let direction: String
    let entry: Double
    let stop: Double
    let target: Double
    let reason: String
    var outcome: String
}

extension ProStrategy {
    /// One-letter tag the AI watcher (Gemini) and the EA use for this setup. Order tag for all Pro orders is "X".
    var aiTag: String {
        switch self {
        case .silverBullet: return "I"
        case .unicorn: return "U"
        case .turtleSoup: return "T"
        case .amd: return "D"
        case .wyckoff: return "W"
        case .qm: return "M"
        case .smc: return "C"
        }
    }
}
