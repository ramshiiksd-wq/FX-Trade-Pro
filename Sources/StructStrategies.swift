import Foundation

// MARK: - Five structure / trend strategies (app 3.2.38). PURE: no UI, no network, no orders.
// Ported from the win-rate study (/workspace/winrate-study: STRUCTURE.md section 5 + struct_lib.py, RESULTS.md section 4 / 7 +
// strats2.py, study_lib.run). Signals on CLOSED candles of XM MT5 bars, entry at the next candle open, one position at a time.
//   1 Structure D1+H1   D1 trend from 3-bar fractals (HH+HL up, LH+LL down; day rolls 17:00 New York) + H1 break of the last
//                       confirmed 3-bar fractal swing high (BUY) / low (SELL). Stop = last H1 swing low - 0.1 ATR14 (SELL mirror),
//                       skip if the stop is < 0.5 or > 8 ATR away, target 2R. (study pick: PF 1.88 spot 2025-26, 2.02 on XM)
//   2 Structure 30M     M30 own-trend BOS + EMA200, ATR zigzag 1.0 swings, target 2R (STRUCTURE.md section 3, the M30 cell
//                       shown: grid median 1.36 / worst 1.05, 100% of cells PF > 1).
//   3 Structure D1>M15  D1 trend (ATR zigzag 1.5) + M15 BOS (ATR zigzag 1.5), exit when a candle closes beyond the latest
//                       opposite M15 swing (STRUCT), original stop kept (section 4 cell: grid median 1.22 / worst 1.01, 100%).
//   4 PSAR + EMA200 H4  SAR(0.02, 0.2) flips below price with close > EMA200 = BUY (mirror SELL); exit on the SAR flip back,
//                       safety stop 3 x ATR14, no target.
//   5 Supertrend H4     Supertrend(10, 3) flip = entry, reverse on the next flip. The study has no stop at all; live orders carry a
//                       3 x ATR14 safety stop (the in-app backtest includes it; the parity test runs both).
// H4 = UTC-aligned 4-hour buckets (as the study), built from H1 bars, not the broker-aligned MT5 H4 bars.

enum StructStrategy: String, CaseIterable, Identifiable {
    case d1h1 = "ss_d1h1"
    case m30 = "ss_m30"
    case d1m15 = "ss_d1m15"
    case psar = "ss_psar"
    case supertrend = "ss_st"
    // 3.2.39: Structure 30M (tag 2) removed: not listed, not polled, never traded.
    static var allCases: [StructStrategy] { [.d1h1, .d1m15, .psar, .supertrend] }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .d1h1: return "Structure D1+H1"
        case .m30: return "Structure 30M"
        case .d1m15: return "Structure D1>M15"
        case .psar: return "PSAR + EMA200 H4"
        case .supertrend: return "Supertrend H4"
        }
    }

    /// MT5 order tag (comment XAUGoldPro-<tag>). Digits: no clash with the letter tags (N S B P E G H A X L F R I V M D T C) or AI keys.
    var tag: String {
        switch self {
        case .d1h1: return "1"
        case .m30: return "2"
        case .d1m15: return "3"
        case .psar: return "4"
        case .supertrend: return "5"
        }
    }

    /// Entry timeframe (minutes).
    var tf: Int {
        switch self {
        case .d1h1: return 60
        case .m30: return 30
        case .d1m15: return 15
        case .psar, .supertrend: return 240
        }
    }

    var usesD1: Bool { self == .d1h1 || self == .d1m15 }

    enum ExitRule: Equatable { case fixedR(Double), structure, sarFlip, stFlip }
    var exitRule: ExitRule {
        switch self {
        case .d1h1, .m30: return .fixedR(2.0)
        case .d1m15: return .structure
        case .psar: return .sarFlip
        case .supertrend: return .stFlip
        }
    }
    /// The exit is a close command (CLOSE_TAG, bridge v3.44) sent by the app, not a broker TP.
    var dynamicExit: Bool { if case .fixedR = exitRule { return false }; return true }

    var tpText: String {
        switch exitRule {
        case .fixedR(let r): return String(format: "%.0fR", r)
        case .structure: return "structure break"
        case .sarFlip: return "trail (SAR)"
        case .stFlip: return "trail (Supertrend)"
        }
    }

    var summary: String {
        switch self {
        case .d1h1: return "D1 trend from 3-bar fractal swings (HH + HL = up, LH + LL = down, else no trade; day rolls 17:00 New York). BUY on the first H1 close above the last confirmed H1 fractal swing high while D1 is up (SELL mirror). Stop = last H1 swing low − 0.1 ATR (skip if < 0.5 or > 8 ATR), target 2R."
        case .m30: return "M30 structure trend (ATR zigzag 1.0 swings: HH + HL up, LH + LL down). BUY on the first close above the last swing high in an uptrend with the close above EMA200 (SELL mirror). Stop = last swing low − 0.1 ATR (0.5-8 ATR), target 2R."
        case .d1m15: return "D1 trend (ATR zigzag 1.5) + M15 break of structure (ATR zigzag 1.5). Stop = last M15 swing − 0.1 ATR (0.5-8 ATR). Exit at the next open after a candle closes beyond the latest opposite M15 swing; the stop stays."
        case .psar: return "Parabolic SAR (0.02, 0.2) on closed UTC 4-hour candles. BUY when the SAR flips below price and the close is above EMA200 (SELL mirror). Exit when the SAR flips back; safety stop 3 x ATR(14); no target."
        case .supertrend: return "Supertrend (10, 3) on closed UTC 4-hour candles: BUY when it flips up, SELL when it flips down, reverse on the next flip. Safety stop 3 x ATR(14) on the order (the study has none)."
        }
    }

    /// Study result (per 0.01 lot, after costs) shown on the card.
    var studyLine: String {
        switch self {
        case .d1h1: return "Study: XM Jul 2025-Dec 2026 71 trades · PF 2.02 · +$2349 (spot 2025-26 PF 1.88, 2023-24 PF 1.55)"
        case .m30: return "Study: spot 2025-26 292 trades · 42.5% win · PF 1.56 · +$2960 (2023-24 PF 0.90)"
        case .d1m15: return "Study: spot 2025-26 408 trades · 38.7% win · PF 1.50 · +$1968 (2023-24 PF 0.77)"
        case .psar: return "Study: spot 2025-26 113 trades · 54% win · PF 2.11 · +$2435 (2023-24 PF 1.22)"
        case .supertrend: return "Study: spot 2025-26 70 trades · 50% win · PF 2.41 · +$2993 (last 30% PF 1.19)"
        }
    }

    // UserDefaults keys
    var onKey: String { rawValue + "_on" }        // auto-trade OFF by default
    var lotKey: String { rawValue + "_lot" }      // 0 = the Connect lot

    static func of(tag: String) -> StructStrategy? { allCases.first { $0.tag == tag } }
}

struct SSSignal {
    var i: Int                // index of the signal candle (closed)
    var side: Int             // +1 BUY, -1 SELL
    var sl: Double?           // stop level used by the study (nil = none: Supertrend)
    var safetySL: Double      // stop level sent with the order (= sl, or 3 ATR for Supertrend)
    var ref: Double           // signal candle close
    var reason: String
}

struct SSTrade {
    var side: Int
    var signalOpen: TimeInterval      // open time of the signal candle
    var entryTime: TimeInterval       // open time of the entry candle
    var entry: Double
    var sl: Double?
    var tp: Double?
    var exitTime: TimeInterval? = nil // open time of the candle the exit happened in
    var exit: Double? = nil
    var reason = "open"               // SL / TP / SIG (flip, structure break) / END
    var why = ""
    var pnl: Double? { exit.map { Double(side) * ($0 - entry) } }
}

struct SSRun {
    var trades: [SSTrade] = []        // closed, oldest first
    var open: SSTrade? = nil          // position still open after the last closed candle
    var pendingEntry: SSSignal? = nil // signal on the last closed candle: enter at the next open
    var pendingExit = false           // the open position must be closed at the next open
    var pendingExitWhy = ""
    var signals: [SSSignal] = []
    var lastTime: TimeInterval = 0
}

struct SSCosts {
    var spread: (Int) -> Double       // $ ask - bid at the open of candle i
    var slip: Double
    static let study = SSCosts(spread: { _ in 0.35 }, slip: 0.10)
}

enum StructEngine {
    static let bufATR = 0.1, minRiskATR = 0.5, maxRiskATR = 8.0

    // MARK: indicators (pandas ewm adjust=False, as study_lib)
    static func atr(_ b: [GoldCandle], _ n: Int = 14) -> [Double] {
        var out = [Double](repeating: .nan, count: b.count)
        guard !b.isEmpty else { return out }
        var a = b[0].high - b[0].low
        out[0] = a
        let al = 1.0 / Double(n)
        if b.count > 1 {
            for i in 1..<b.count {
                let pc = b[i - 1].close
                let tr = max(b[i].high - b[i].low, abs(b[i].high - pc), abs(b[i].low - pc))
                a = a + al * (tr - a)
                out[i] = a
            }
        }
        return out
    }
    static func ema(_ c: [Double], _ n: Int) -> [Double] { GoldMath.emaSeries(c, period: n) }

    // MARK: swings: (confirmation index, +1 high / -1 low, price)
    typealias Swing = (conf: Int, type: Int, price: Double)
    static func fractal(_ H: [Double], _ L: [Double], _ N: Int) -> [Swing] {
        let n = H.count
        var ev: [Swing] = []
        guard n > 2 * N else { return ev }
        for p in N..<(n - N) {
            var hi = true, lo = true
            for k in 1...N {
                if !(H[p] > H[p - k] && H[p] >= H[p + k]) { hi = false }
                if !(L[p] < L[p - k] && L[p] <= L[p + k]) { lo = false }
                if !hi && !lo { break }
            }
            if hi { ev.append((p + N, 1, H[p])) }
            if lo { ev.append((p + N, -1, L[p])) }
        }
        ev.sort { $0.conf != $1.conf ? $0.conf < $1.conf : $0.type > $1.type }
        return ev
    }
    static func zigzag(_ H: [Double], _ L: [Double], _ A: [Double], _ k: Double) -> [Swing] {
        let n = H.count
        var ev: [Swing] = []
        guard n > 1 else { return ev }
        var d = 0, hi = H[0], lo = L[0]
        for i in 1..<n {
            let a = A[i]
            if a.isNaN { continue }
            let th = k * a
            if d == 0 {
                if H[i] > hi { hi = H[i] }
                if L[i] < lo { lo = L[i] }
                if H[i] - lo >= th { ev.append((i, -1, lo)); d = 1; hi = H[i] }
                else if hi - L[i] >= th { ev.append((i, 1, hi)); d = -1; lo = L[i] }
            } else if d == 1 {
                if H[i] > hi { hi = H[i] }
                else if hi - L[i] >= th { ev.append((i, 1, hi)); d = -1; lo = L[i] }
            } else {
                if L[i] < lo { lo = L[i] }
                else if H[i] - lo >= th { ev.append((i, -1, lo)); d = 1; hi = H[i] }
            }
        }
        return ev
    }

    struct Structure {
        var h1: [Double], h0: [Double], l1: [Double], l0: [Double]
        var kh: [Int], kl: [Int]
        var trend: [Int]
    }
    static func build(_ n: Int, _ ev: [Swing]) -> Structure {
        func side(_ t: Int) -> ([Double], [Double], [Int]) {
            let e = ev.filter { $0.type == t }
            var a1 = [Double](repeating: .nan, count: n), a0 = a1
            var kk = [Int](repeating: -1, count: n)
            var k = -1
            for i in 0..<n {
                while k + 1 < e.count && e[k + 1].conf <= i { k += 1 }
                kk[i] = k
                if k >= 0 { a1[i] = e[k].price }
                if k >= 1 { a0[i] = e[k - 1].price }
            }
            return (a1, a0, kk)
        }
        let (h1, h0, kh) = side(1), (l1, l0, kl) = side(-1)
        var tr = [Int](repeating: 0, count: n)
        for i in 0..<n {
            if h1[i] > h0[i] && l1[i] > l0[i] { tr[i] = 1 } else if h1[i] < h0[i] && l1[i] < l0[i] { tr[i] = -1 }
        }
        return Structure(h1: h1, h0: h0, l1: l1, l0: l0, kh: kh, kl: kl, trend: tr)
    }

    // MARK: candles
    /// UTC-aligned buckets of `sec` seconds from shorter candles (oldest first).
    static func resample(_ bars: [GoldCandle], sec: Double) -> [GoldCandle] {
        var out: [GoldCandle] = []
        var cur = -1.0
        for b in bars {
            let bk = (b.time.timeIntervalSince1970 / sec).rounded(.down) * sec
            if bk != cur {
                out.append(GoldCandle(time: Date(timeIntervalSince1970: bk), open: b.open, high: b.high, low: b.low, close: b.close, volume: b.volume))
                cur = bk
            } else {
                let k = out.count - 1
                out[k].high = max(out[k].high, b.high); out[k].low = min(out[k].low, b.low)
                out[k].close = b.close; out[k].volume += b.volume
            }
        }
        return out
    }

    struct Daily { var bars: [GoldCandle]; var end: [TimeInterval] }
    private static let ny = TimeZone(identifier: "America/New_York")!
    /// D1 candles, the day rolls at 17:00 New York (study: key = NY time - 17 h, days with at least `minCount` source candles).
    /// end = close of the day's last source candle. A last day that is not complete (its 17:00 NY close is after the last
    /// source candle's close) is dropped: only closed days.
    static func dailyNY(_ bars: [GoldCandle], barSec: Double, minCount: Int) -> Daily {
        var out: [GoldCandle] = []
        var ends: [TimeInterval] = []
        var counts: [Int] = []
        var keys: [Int] = []
        var curKey = Int.min
        for b in bars {
            let t = b.time.timeIntervalSince1970
            let shifted = t - 17 * 3600                         // as pandas: (NY time - 17 h) in absolute time, then the NY date
            let local = shifted + Double(ny.secondsFromGMT(for: Date(timeIntervalSince1970: shifted)))
            let key = Int((local / 86400).rounded(.down))
            if key != curKey {
                out.append(GoldCandle(time: b.time, open: b.open, high: b.high, low: b.low, close: b.close, volume: b.volume))
                ends.append(t + barSec); counts.append(1); keys.append(key)
                curKey = key
            } else {
                let k = out.count - 1
                out[k].high = max(out[k].high, b.high); out[k].low = min(out[k].low, b.low)
                out[k].close = b.close; out[k].volume += b.volume
                ends[k] = t + barSec; counts[k] += 1
            }
        }
        // drop the forming last day: its nominal close (next 17:00 NY) is later than the last source candle's close
        if let lastKey = keys.last, let lastEnd = ends.last {
            let midnightWall = Double(lastKey + 1) * 86400                      // next NY midnight of the shifted clock
            let approxUTC = midnightWall - Double(ny.secondsFromGMT(for: Date(timeIntervalSince1970: midnightWall))) + 17 * 3600
            if lastEnd < approxUTC - 0.5 { out.removeLast(); ends.removeLast(); counts.removeLast(); keys.removeLast() }
        }
        var b2: [GoldCandle] = [], e2: [TimeInterval] = []
        for k in 0..<out.count where counts[k] >= minCount { b2.append(out[k]); e2.append(ends[k]) }
        return Daily(bars: b2, end: e2)
    }

    /// Higher-timeframe trend for each entry candle: the trend at the last HTF candle closed by the entry candle's close.
    static func htfTrend(_ bars: [GoldCandle], sec: Double, htfEnd: [TimeInterval], htfTrend tr: [Int]) -> [Int] {
        var out = [Int](repeating: 0, count: bars.count)
        var k = -1
        for i in 0..<bars.count {
            let e = bars[i].time.timeIntervalSince1970 + sec
            while k + 1 < htfEnd.count && htfEnd[k + 1] <= e + 0.5 { k += 1 }
            out[i] = k >= 0 ? tr[k] : 0
        }
        return out
    }

    // MARK: PSAR / Supertrend direction series (strats2.py)
    static func psarDir(_ b: [GoldCandle], af: Double = 0.02, afMax: Double = 0.2) -> [Int] {
        let n = b.count
        var d = [Int](repeating: 1, count: n)
        guard n > 1 else { return d }
        var sar = b[0].low, ep = b[0].high, a = af
        for i in 1..<n {
            var s = sar + a * (ep - sar)
            if d[i - 1] == 1 {
                s = min(s, b[i - 1].low, i > 1 ? b[i - 2].low : b[i - 1].low)
                if b[i].low < s { d[i] = -1; s = ep; ep = b[i].low; a = af }
                else { d[i] = 1; if b[i].high > ep { ep = b[i].high; a = min(a + af, afMax) } }
            } else {
                s = max(s, b[i - 1].high, i > 1 ? b[i - 2].high : b[i - 1].high)
                if b[i].high > s { d[i] = 1; s = ep; ep = b[i].high; a = af }
                else { d[i] = -1; if b[i].low < ep { ep = b[i].low; a = min(a + af, afMax) } }
            }
            sar = s
        }
        return d
    }
    static func supertrend(_ b: [GoldCandle], n per: Int = 10, mult: Double = 3) -> (dir: [Int], line: [Double]) {
        let n = b.count
        let A = atr(b, per)
        var d = [Int](repeating: 1, count: n), st = [Double](repeating: .nan, count: n)
        guard n > 1 else { return (d, st) }
        var fu = (b[0].high + b[0].low) / 2 + mult * A[0], fl = (b[0].high + b[0].low) / 2 - mult * A[0]
        for i in 1..<n {
            let hl2 = (b[i].high + b[i].low) / 2
            let ub = hl2 + mult * A[i], lb = hl2 - mult * A[i]
            let pc = b[i - 1].close
            let nfu = (ub < fu || pc > fu) ? ub : fu
            let nfl = (lb > fl || pc < fl) ? lb : fl
            fu = nfu; fl = nfl
            if d[i - 1] == 1 { d[i] = b[i].close < fl ? -1 : 1 } else { d[i] = b[i].close > fu ? 1 : -1 }
            st[i] = d[i] == 1 ? fl : fu
        }
        return (d, st)
    }

    // MARK: signals
    struct Prepared {
        var signals: [SSSignal]
        var structure: Structure?     // entry-timeframe swings (STRUCT exit)
        var sarDir: [Int]?
    }

    static func first(_ idx: [Int], group: (Int) -> Int) -> [Int] {
        var seen = Set<Int>()
        var out: [Int] = []
        for i in idx { let g = group(i); if !seen.contains(g) { seen.insert(g); out.append(i) } }
        return out
    }

    /// BOS continuation (struct_lib.make_signals 'bos'): in an uptrend the first close above the last swing high (once per level),
    /// stop = last swing low - 0.1 ATR; 0.5-8 ATR. trendH nil = the entry timeframe's own trend at the previous candle.
    static func bos(_ b: [GoldCandle], _ S: Structure, _ A: [Double], trendH: [Int]?, label: String) -> [SSSignal] {
        let n = b.count
        guard n > 1 else { return [] }
        var mb: [Int] = [], ms: [Int] = []
        for i in 1..<n {
            let p = i - 1
            let up = trendH.map { $0[i] == 1 } ?? (S.trend[p] == 1)
            let dn = trendH.map { $0[i] == -1 } ?? (S.trend[p] == -1)
            let c = b[i].close
            if up && S.h1[p].isFinite && c > S.h1[p] { mb.append(i) }
            if dn && S.l1[p].isFinite && c < S.l1[p] { ms.append(i) }
        }
        let ib = first(mb) { S.kh[$0 - 1] }, isl = first(ms) { S.kl[$0 - 1] }
        var out: [SSSignal] = []
        for i in ib {
            let lvl = S.l1[i - 1], sl = lvl - bufATR * A[i]
            out.append(SSSignal(i: i, side: 1, sl: sl, safetySL: sl, ref: b[i].close,
                                reason: String(format: "%@ up · close %.2f above the swing high %.2f", label, b[i].close, S.h1[i - 1])))
        }
        for i in isl {
            let lvl = S.h1[i - 1], sl = lvl + bufATR * A[i]
            out.append(SSSignal(i: i, side: -1, sl: sl, safetySL: sl, ref: b[i].close,
                                reason: String(format: "%@ down · close %.2f below the swing low %.2f", label, b[i].close, S.l1[i - 1])))
        }
        out.sort { ($0.i, $0.side > 0 ? 0 : 1) < ($1.i, $1.side > 0 ? 0 : 1) }    // buys first on a tie (numpy stable sort of buys + sells)
        return out.filter { s in
            guard let sl = s.sl, sl.isFinite else { return false }
            let risk = abs(s.ref - sl), a = A[s.i]
            return risk >= minRiskATR * a && risk <= maxRiskATR * a && Double(s.side) * (s.ref - sl) > 0
        }
    }

    static func prepare(_ st: StructStrategy, bars b: [GoldCandle], d1: Daily?) -> Prepared {
        let n = b.count
        let H = b.map(\.high), L = b.map(\.low), C = b.map(\.close)
        let A = atr(b)
        let sec = Double(st.tf * 60)
        switch st {
        case .d1h1, .d1m15:
            let zz = st == .d1m15
            let S = build(n, zz ? zigzag(H, L, A, 1.5) : fractal(H, L, 3))
            guard let d = d1, d.bars.count > 5 else { return Prepared(signals: [], structure: S, sarDir: nil) }
            let dH = d.bars.map(\.high), dL = d.bars.map(\.low)
            let Sd = build(d.bars.count, zz ? zigzag(dH, dL, atr(d.bars), 1.5) : fractal(dH, dL, 3))
            let trH = htfTrend(b, sec: sec, htfEnd: d.end, htfTrend: Sd.trend)
            return Prepared(signals: bos(b, S, A, trendH: trH, label: "D1 trend"), structure: S, sarDir: nil)
        case .m30:
            let S = build(n, zigzag(H, L, A, 1.0))
            let e = ema(C, 200)
            let sig = bos(b, S, A, trendH: nil, label: "M30 structure").filter { s in
                (s.side > 0 && s.ref > e[s.i]) || (s.side < 0 && s.ref < e[s.i])
            }
            return Prepared(signals: sig, structure: S, sarDir: nil)
        case .psar:
            let d = psarDir(b), e = ema(C, 200)
            var out: [SSSignal] = []
            if n > 202 {
                for i in 202..<n where d[i] != d[i - 1] && A[i].isFinite {
                    if d[i] == 1 && C[i] > e[i] {
                        let sl = C[i] - 3 * A[i]
                        out.append(SSSignal(i: i, side: 1, sl: sl, safetySL: sl, ref: C[i], reason: String(format: "SAR flipped below price, close %.2f > EMA200 %.2f", C[i], e[i])))
                    } else if d[i] == -1 && C[i] < e[i] {
                        let sl = C[i] + 3 * A[i]
                        out.append(SSSignal(i: i, side: -1, sl: sl, safetySL: sl, ref: C[i], reason: String(format: "SAR flipped above price, close %.2f < EMA200 %.2f", C[i], e[i])))
                    }
                }
            }
            return Prepared(signals: out, structure: nil, sarDir: d)
        case .supertrend:
            let (d, line) = supertrend(b)
            var out: [SSSignal] = []
            if n > 12 {
                for i in 12..<n where d[i] != d[i - 1] && line[i].isFinite {
                    out.append(SSSignal(i: i, side: d[i], sl: nil, safetySL: C[i] - Double(d[i]) * 3 * A[i], ref: C[i],
                                        reason: String(format: "Supertrend(10,3) flipped %@ (line %.2f)", d[i] > 0 ? "up" : "down", line[i])))
                }
            }
            return Prepared(signals: out, structure: nil, sarDir: nil)
        }
    }

    // MARK: single-position simulator (study_lib.run / struct_lib.simulate)
    /// Market fills at the next candle open (BUY at ask = open + spread + slip), BUY stops / targets on the bid (low / high), SELL on
    /// the ask; a candle touching both counts the stop first; a signalled exit (flip, structure break) closes at the next open.
    /// safetyStop: Supertrend positions also carry the 3 ATR stop of the live order (the study has none).
    static func run(_ st: StructStrategy, bars b: [GoldCandle], d1: Daily?, costs: SSCosts = .study, safetyStop: Bool = true, variant: SLVariant = .none) -> SSRun {
        let prep = prepare(st, bars: b, d1: d1)
        var res = SSRun()
        res.signals = prep.signals
        let n = b.count
        guard n > 1 else { return res }
        res.lastTime = b[n - 1].time.timeIntervalSince1970
        let sigs = prep.signals
        var k = 0
        var pos: SSTrade? = nil
        var pend: SSSignal? = nil
        var pendExit = false, pendWhy = ""
        let flip = st.exitRule == .stFlip
        let slip = costs.slip
        func close(_ p: SSTrade, _ i: Int, _ px: Double, _ reason: String, _ why: String) {
            var t = p
            t.exitTime = b[i].time.timeIntervalSince1970; t.exit = px; t.reason = reason; t.why = why
            res.trades.append(t)
        }
        func tryExits(_ p: SSTrade, _ i: Int) -> (Double, String)? {
            let sp = costs.spread(i), o = b[i].open
            if p.side > 0 {
                if let sl = p.sl, b[i].low <= sl { return (min(sl, o) - slip, "SL") }
                if let tp = p.tp, b[i].high >= tp { return (tp, "TP") }
            } else {
                if let sl = p.sl, b[i].high + sp >= sl { return (max(sl, o + sp) + slip, "SL") }
                if let tp = p.tp, b[i].low + sp <= tp { return (tp, "TP") }
            }
            return nil
        }
        for i in 0..<n {
            let sp = costs.spread(i), o = b[i].open
            if let p = pos, pendExit {
                close(p, i, p.side > 0 ? o - slip : o + sp + slip, "SIG", pendWhy); pos = nil
            }
            pendExit = false
            if let p = pos, let r = tryExits(p, i) { close(p, i, r.0, r.1, r.1 == "SL" ? "stop" : "target"); pos = nil }
            if pos == nil, let s = pend {
                let ent = s.side > 0 ? o + sp + slip : o - slip
                var tp: Double? = nil
                if case .fixedR(let m) = st.exitRule, let sl = s.sl { tp = s.ref + Double(s.side) * m * abs(s.ref - sl) }
                var sl = s.sl ?? (safetyStop ? s.safetySL : nil)
                var skipped = false
                if !variant.isNone, let sl0 = sl {                 // 3.2.42 Small SL: distances from the signal close, re-based on the fill (live: the order's entry price)
                    if let lv = variant.levels(side: s.side, entry: s.ref, sl: sl0, tp: tp ?? 0).map({ (sl: ent - (s.ref - $0.sl), tp: ent + ($0.tp - s.ref)) }) { sl = lv.sl; if tp != nil { tp = lv.tp } }
                    else { skipped = true }
                }
                pend = nil
                if !skipped {
                    let p = SSTrade(side: s.side, signalOpen: b[s.i].time.timeIntervalSince1970, entryTime: b[i].time.timeIntervalSince1970,
                                    entry: ent, sl: sl, tp: tp)
                    if let r = tryExits(p, i) { close(p, i, r.0, r.1, r.1 == "SL" ? "stop" : "target") } else { pos = p }
                }
            }
            while k < sigs.count && sigs[k].i < i { k += 1 }
            while k < sigs.count && sigs[k].i == i {
                let s = sigs[k]; k += 1
                if let p = pos {
                    if flip && s.side != p.side { pendExit = true; pendWhy = "Supertrend flip"; pend = s }
                } else if pend == nil { pend = s }
            }
            if let p = pos, !pendExit {
                switch st.exitRule {
                case .sarFlip:
                    if let d = prep.sarDir, (p.side > 0 && d[i] == -1) || (p.side < 0 && d[i] == 1) { pendExit = true; pendWhy = "SAR flip" }
                case .structure:
                    if let S = prep.structure {
                        if p.side > 0, S.l1[i].isFinite, b[i].close < S.l1[i] { pendExit = true; pendWhy = String(format: "close below the swing low %.2f", S.l1[i]) }
                        if p.side < 0, S.h1[i].isFinite, b[i].close > S.h1[i] { pendExit = true; pendWhy = String(format: "close above the swing high %.2f", S.h1[i]) }
                    }
                default: break
                }
            }
        }
        res.open = pos
        res.pendingEntry = pend
        res.pendingExit = pendExit && pos != nil
        res.pendingExitWhy = pendWhy
        return res
    }

    /// Backtest view: an open position at the end is closed at the last close (END), as the study.
    static func closedAtEnd(_ r: SSRun, bars b: [GoldCandle], costs: SSCosts = .study) -> [SSTrade] {
        var t = r.trades
        if var p = r.open, let last = b.last {
            let sp = costs.spread(b.count - 1)
            p.exitTime = last.time.timeIntervalSince1970
            p.exit = p.side > 0 ? last.close - costs.slip : last.close + sp + costs.slip
            p.reason = "END"
            t.append(p)
        }
        return t
    }

    /// 3.2.41: what the user sees as the TP of a strategy whose real exit is a close command (the order carries a far broker TP only because the EA needs one).
    static func exitLabel(_ x: StructStrategy) -> String {
        switch x.exitRule {
        case .stFlip: return "trailing (Supertrend line)"
        case .sarFlip: return "trailing (Parabolic SAR)"
        case .structure: return "structure break (close command)"
        case .fixedR: return x.tpText
        }
    }

    /// Far backstop target for orders of strategies whose real exit is a close command (the EA needs a TP): 10 x the stop distance.
    static func orderTP(side: Int, entry: Double, sl: Double, rule: StructStrategy.ExitRule, ref: Double) -> Double {
        let risk = abs(entry - sl)
        if case .fixedR(let m) = rule { return entry + Double(side) * m * risk }
        return entry + Double(side) * 10 * risk
    }

    // MARK: live feed: long XM history + recent ABARS
    /// Older candles from the stored XM M5 history (aggregated), newer ones from the EA's ABARS series of the same timeframe.
    /// Returns nil when the two do not meet (a hole longer than `maxHole`).
    static func merge(base: [GoldCandle], recent: [GoldCandle], maxHole: TimeInterval = 4 * 86400) -> [GoldCandle]? {
        guard let r0 = recent.first else { return base.isEmpty ? nil : base }
        let cut = r0.time.timeIntervalSince1970
        let older = base.filter { $0.time.timeIntervalSince1970 < cut - 0.5 }
        if let lastOld = older.last, cut - lastOld.time.timeIntervalSince1970 > maxHole { return nil }
        return older + recent
    }

    /// Inputs per strategy from merged CLOSED XM series of 15M / 30M / 1H (oldest first). H4 = UTC 4-hour buckets of the 1H bars
    /// (a bucket that is not complete yet is dropped), D1 = New York 17:00 days of the 1H bars (at least 5 hours; forming day dropped).
    static func inputs(series: [Int: [GoldCandle]]) -> [StructStrategy: SSInput] {
        var out: [StructStrategy: SSInput] = [:]
        let h1 = series[60] ?? []
        var h4: [GoldCandle] = []
        if let lastH1 = h1.last {
            h4 = resample(h1, sec: 14400)
            if let l = h4.last, l.time.timeIntervalSince1970 + 14400 > lastH1.time.timeIntervalSince1970 + 3600 + 0.5 { h4.removeLast() }
        }
        let d1: Daily? = h1.count > 200 ? dailyNY(h1, barSec: 3600, minCount: 5) : nil
        for x in StructStrategy.allCases {
            let bars: [GoldCandle]
            switch x.tf {
            case 240: bars = h4
            default: bars = series[x.tf] ?? []
            }
            guard bars.count >= minBars(x) else { continue }
            if x.usesD1 { guard let d = d1, d.bars.count >= 30 else { continue } }
            out[x] = SSInput(bars: bars, d1: x.usesD1 ? d1 : nil)
        }
        return out
    }
    /// Fewest candles a strategy needs (EMA200 / swing warm-up).
    static func minBars(_ x: StructStrategy) -> Int {
        switch x {
        case .psar, .m30: return 400
        case .supertrend: return 100
        case .d1h1, .d1m15: return 200
        }
    }
}

struct SSInput {
    var bars: [GoldCandle]
    var d1: StructEngine.Daily?
}
