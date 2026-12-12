import Foundation

struct GoldCandle: Identifiable {
    let id = UUID()
    let time: Date
    var open: Double
    var high: Double
    var low: Double
    var close: Double
    var volume: Double
}

typealias B = (o: Double, h: Double, l: Double, c: Double)

func iso(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

func candles(_ raw: [B], endOpen: Date, step: Double) -> [GoldCandle] {
    let n = raw.count
    return raw.enumerated().map { (i, b) in
        GoldCandle(time: endOpen.addingTimeInterval(-Double(n - 1 - i) * step), open: b.o, high: b.h, low: b.l, close: b.c, volume: 1)
    }
}

func mirror(_ raw: [B]) -> [B] { raw.map { (o: 8000 - $0.o, h: 8000 - $0.l, l: 8000 - $0.h, c: 8000 - $0.c) } }

/// piecewise-linear closes through waypoints (index -> close); o = previous close; wick = w
func path(_ wp: [(Int, Double)], wick: Double = 0.4) -> [B] {
    var out: [B] = []
    var prev = wp[0].1
    for seg in 1..<wp.count {
        let (i0, p0) = wp[seg - 1]
        let (i1, p1) = wp[seg]
        for i in (i0 + 1)...i1 {
            let c = p0 + (p1 - p0) * Double(i - i0) / Double(i1 - i0)
            out.append((o: prev, h: max(prev, c) + wick, l: min(prev, c) - wick, c: c))
            prev = c
        }
    }
    return out
}

var lcg: UInt64 = 12345
func rnd() -> Double { lcg = lcg &* 6364136223846793005 &+ 1442695040888963407; return Double((lcg >> 33) % 10000) / 10000.0 }

var failures = 0
func check(_ name: String, _ sig: ProSignal?, expect: String?) {
    let got = sig?.direction
    let ok = got == expect
    if !ok { failures += 1 }
    print((ok ? "PASS" : "FAIL"), name, "->", got ?? "none", sig.map { String(format: "stop %.2f ref %.2f | %@", $0.stop, $0.refPrice, $0.reason) } ?? "", ok ? "" : "(expected \(expect ?? "none"))")
}

// ---------- 1. Silver Bullet (BUY) ----------
func sbSeries() -> [B] {
    var raw = path([(0, 4020.0), (80, 3997.5)])
    raw += [
        (3997.2, 3997.5, 3996.0, 3996.8),   // swing low (liquidity)
        (3996.8, 3997.6, 3996.5, 3997.4),
        (3997.4, 3998.0, 3997.0, 3997.8),
        (3997.8, 3998.3, 3997.5, 3998.1),
        (3998.1, 3998.4, 3997.6, 3997.9),
        (3997.9, 3998.0, 3995.2, 3997.0),   // k: sweep + reclaim
        (3997.0, 3998.0, 3996.8, 3997.8),
        (3997.8, 4001.5, 3997.6, 4001.3),   // displacement
        (4001.3, 4002.5, 3999.9, 4002.2),   // FVG (3998.0 - 3999.9)
        (4002.2, 4003.0, 4000.8, 4002.5),
        (4002.5, 4003.2, 4001.0, 4002.0),
        (4002.0, 4002.4, 4000.5, 4001.0),
        (4001.0, 4001.4, 3999.5, 4000.8),   // first retest of the gap
    ]
    return raw
}
let sbEnd = iso("2026-11-30T15:25:00Z")   // 10:25 New York (EST)
func market5(_ raw: [B], end: Date) -> ProMarket {
    let m5 = candles(raw, endOpen: end, step: 300)
    return ProMarket(m5: m5, m15: ProDetectors.resample(m5, minutes: 15), h1: ProDetectors.resample(m5, minutes: 60))
}
check("SilverBullet BUY", ProDetectors.evaluate(.silverBullet, market5(sbSeries(), end: sbEnd)), expect: "BUY")
check("SilverBullet SELL (mirror)", ProDetectors.evaluate(.silverBullet, market5(mirror(sbSeries()), end: sbEnd)), expect: "SELL")
check("SilverBullet outside window", ProDetectors.evaluate(.silverBullet, market5(sbSeries(), end: iso("2026-11-30T12:25:00Z"))), expect: nil)

// ---------- 2. Unicorn (BUY) ----------
func uniSeries() -> [B] {
    var raw = path([(0, 4030.0), (80, 4005.0)])
    raw += [(4005.0, 4005.3, 4004.0, 4004.5)]                       // liquidity swing low
    raw += path([(0, 4004.5), (6, 4011.0)], wick: 0.3)               // rise
    raw += [(4010.8, 4012.0, 4010.4, 4010.9)]                       // pivot high
    raw += path([(0, 4010.9), (4, 4007.3)], wick: 0.3)              // decline
    raw += [
        (4006.9, 4007.9, 4006.6, 4007.7),   // breaker (up candle)
        (4007.5, 4007.8, 4005.4, 4005.6),   // closes through the breaker
        (4005.6, 4005.7, 4003.2, 4004.8),   // s: sweep of 4004.0
        (4004.8, 4006.9, 4004.5, 4006.5),
        (4006.5, 4012.6, 4006.4, 4012.4),   // displacement, closes above the pivot
        (4012.4, 4013.0, 4009.0, 4012.8),   // FVG 4006.9 - 4009.0
        (4012.8, 4013.5, 4010.5, 4013.0),
        (4013.0, 4013.4, 4010.2, 4012.0),
        (4012.0, 4012.5, 4010.0, 4011.0),
        (4011.0, 4011.2, 4007.8, 4009.5),   // retest of the overlap
    ]
    return raw
}
let anyEnd = iso("2026-11-30T12:00:00Z")
check("Unicorn BUY", ProDetectors.evaluate(.unicorn, market5(uniSeries(), end: anyEnd)), expect: "BUY")
check("Unicorn SELL (mirror)", ProDetectors.evaluate(.unicorn, market5(mirror(uniSeries()), end: anyEnd)), expect: "SELL")

// ---------- 3. Turtle Soup (SELL: false break of the prior-day high) ----------
func tsSeries(end: Date, n: Int) -> [B] {
    var raw: [B] = []
    var p = 4042.0
    for i in 0..<n {
        let target = 4042.0 + 2.5 * sin(Double(i) / 9.0)
        let o = p
        let c = target + (rnd() - 0.5) * 0.4
        raw.append((o: o, h: min(max(o, c) + 0.4, 4047.0), l: min(o, c) - 0.4, c: c))
        p = c
    }
    // prior-day high spike (Monday midday)
    let spikeIdx = n - 150
    raw[spikeIdx] = (o: raw[spikeIdx].o, h: 4050.0, l: raw[spikeIdx].l, c: raw[spikeIdx].c)
    // false break on the last two bars
    raw[n - 2] = (o: 4047.5, h: 4051.2, l: 4047.3, c: 4050.6)
    raw[n - 1] = (o: 4050.6, h: 4051.0, l: 4048.2, c: 4049.2)
    return raw
}
let tsEnd = iso("2026-12-01T14:00:00Z")   // 09:00 New York
check("TurtleSoup SELL", ProDetectors.evaluate(.turtleSoup, market5(tsSeries(end: tsEnd, n: 400), end: tsEnd)), expect: "SELL")
check("TurtleSoup BUY (mirror)", ProDetectors.evaluate(.turtleSoup, market5(mirror(tsSeries(end: tsEnd, n: 400)), end: tsEnd)), expect: "BUY")

// ---------- 4. AMD (BUY: Asian range, low swept in the London killzone, distribution up) ----------
func amdSeries(n: Int) -> [B] {
    // last bar = Tue 03:30 NY; Asian window Mon 20:00-24:00 NY = bars from (n-1-?) ...
    var raw: [B] = []
    var p = 4042.0
    for i in 0..<n {
        let t = 4042.0 + 1.5 * sin(Double(i) / 5.0)
        let o = p
        let c = min(max(t + (rnd() - 0.5) * 0.4, 4040.6), 4043.4)
        raw.append((o: o, h: min(max(o, c) + 0.3, 4043.9), l: max(min(o, c) - 0.3, 4040.2), c: c))
        p = c
    }
    return raw
}
do {
    let n = 400
    let end = iso("2026-12-01T08:30:00Z")        // 03:30 New York
    var raw = amdSeries(n: n)
    let first = end.addingTimeInterval(-Double(n - 1) * 300)
    func idxFor(_ iso8601: String) -> Int { Int((iso(iso8601).timeIntervalSince(first)) / 300) }
    // Asian extremes (Mon 20:30 and 22:00 NY = 01:30 and 03:00 UTC Tue)
    let lowIdx = idxFor("2026-12-01T01:30:00Z"), highIdx = idxFor("2026-12-01T03:00:00Z")
    raw[lowIdx] = (o: raw[lowIdx].o, h: raw[lowIdx].h, l: 4040.0, c: raw[lowIdx].c)
    raw[highIdx] = (o: raw[highIdx].o, h: 4044.0, l: raw[highIdx].l, c: raw[highIdx].c)
    // sweep at 02:30 NY (07:30 UTC), then closes below the middle (4042) until the last bar
    let k = idxFor("2026-12-01T07:30:00Z")
    raw[k] = (o: 4040.9, h: 4041.1, l: 4039.0, c: 4040.8)
    for i in (k + 1)..<(n - 1) {
        let c = 4040.6 + 0.6 * sin(Double(i))
        raw[i] = (o: i == k + 1 ? 4040.8 : raw[i - 1].c, h: max(raw[i - 1].c, c) + 0.3, l: min(raw[i - 1].c, c) - 0.3, c: c)
        if raw[i].l < 4039.0 { raw[i].l = 4039.1 }
        if raw[i].h > 4042.3 { raw[i].h = 4042.3 }
    }
    raw[n - 1] = (o: 4041.4, h: 4043.3, l: 4041.1, c: 4043.0)
    check("AMD BUY", ProDetectors.evaluate(.amd, market5(raw, end: end)), expect: "BUY")
    check("AMD SELL (mirror)", ProDetectors.evaluate(.amd, market5(mirror(raw), end: end)), expect: "SELL")
    // outside the killzone: shift the whole series 3 hours later -> no sweep in a killzone
    check("AMD none without killzone sweep", ProDetectors.evaluate(.amd, market5(raw, end: iso("2026-12-01T11:30:00Z"))), expect: nil)
}

// ---------- 5. Wyckoff (BUY: spring + SOS) on M15 ----------
func wySeries() -> [B] {
    var raw: [B] = []
    var prev = 4006.0
    for t in 0..<75 {
        let c = 4006.0 + 5.2 * sin(2 * Double.pi * Double(t) / 16.0)
        raw.append((o: prev, h: max(prev, c) + 0.6, l: min(prev, c) - 0.6, c: c))
        prev = c
    }
    let win = Array(raw[27..<75])
    let sup = win.map { $0.l }.min()!, res = win.map { $0.h }.max()!
    let R = res - sup
    let thr = sup + 0.6 * R
    // spring
    raw.append((o: sup + 1.5, h: sup + 2.0, l: sup - 1.0, c: sup + 1.8))
    // hold bars: closes between sup and thr
    var c = sup + 1.8
    for i in 0..<5 { let nc = sup + 2.5 + Double(i) * 0.8; raw.append((o: c, h: nc + 0.5, l: min(c, nc) - 0.5, c: nc)); c = nc }
    // SOS
    raw.append((o: thr - 2.0, h: thr + 2.0, l: thr - 2.2, c: thr + 1.6))
    return raw
}
func market15(_ raw: [B]) -> ProMarket {
    let m15 = candles(raw, endOpen: iso("2026-12-01T12:00:00Z"), step: 900)
    return ProMarket(m5: [], m15: m15, h1: [])
}
check("Wyckoff BUY", ProDetectors.evaluate(.wyckoff, market15(wySeries())), expect: "BUY")
check("Wyckoff SELL (mirror)", ProDetectors.evaluate(.wyckoff, market15(mirror(wySeries()))), expect: "SELL")

// ---------- 6. QM (SELL) on M15 ----------
func qmSeries() -> [B] {
    var raw = path([(0, 4010.0), (10, 4010.0), (30, 4020.0), (38, 4012.0), (46, 4025.0), (54, 4008.0), (60, 4016.0), (64, 4009.5)])
    raw.append((o: 4009.5, h: 4009.9, l: 4005.5, c: 4006.0))
    return raw
}
check("QM SELL", ProDetectors.evaluate(.qm, market15(qmSeries())), expect: "SELL")
check("QM BUY (mirror)", ProDetectors.evaluate(.qm, market15(mirror(qmSeries()))), expect: "BUY")

// ---------- 7. SMC (BUY: CHoCH + sweep + OB + FVG retest) ----------
func smcSeries() -> [B] {
    var raw = path([(0, 4050.0), (20, 4050.0), (36, 4036.0), (48, 4044.0), (64, 4024.0), (82, 4034.0), (100, 4012.0), (110, 4019.0), (118, 4011.4)])
    raw += [
        (4011.4, 4011.6, 4010.2, 4011.0),   // origin: sweeps the low at 4011.6, bearish candle = order block
        (4011.0, 4013.2, 4010.8, 4012.9),
        (4012.9, 4021.5, 4012.7, 4021.2),   // displacement: closes above the lower high (CHoCH), FVG 4011.6-4012.7
        (4021.2, 4022.5, 4018.9, 4022.0),
        (4022.0, 4022.4, 4019.0, 4020.0),
        (4020.0, 4020.4, 4016.5, 4017.0),
        (4017.0, 4017.4, 4014.8, 4015.0),
        (4015.0, 4015.3, 4013.4, 4013.8),
        (4013.8, 4014.0, 4012.4, 4013.2),   // first retest of the gap
    ]
    return raw
}
check("SMC BUY", ProDetectors.evaluate(.smc, market5(smcSeries(), end: anyEnd)), expect: "BUY")
check("SMC SELL (mirror)", ProDetectors.evaluate(.smc, market5(mirror(smcSeries()), end: anyEnd)), expect: "SELL")

// ---------- noise: random walk should rarely fire ----------
func walk(n: Int) -> [B] {
    var raw: [B] = []
    var p = 4000.0
    for _ in 0..<n {
        let o = p
        let c = o + (rnd() - 0.5) * 1.6
        raw.append((o: o, h: max(o, c) + rnd() * 0.5, l: min(o, c) - rnd() * 0.5, c: c))
        p = c
    }
    return raw
}
var fired: [String: Int] = [:]
var keys: [String: Set<String>] = [:]
let walkRaw = walk(n: 2200)
let walkEnd = iso("2026-12-02T20:00:00Z")
let fullM5 = candles(walkRaw, endOpen: walkEnd, step: 300)
var evals = 0
for end in stride(from: 700, to: 2200, by: 1) {
    let slice = Array(fullM5[0..<end])
    let m = ProMarket(m5: slice, m15: ProDetectors.resample(slice, minutes: 15), h1: ProDetectors.resample(slice, minutes: 60))
    evals += 1
    for s in ProStrategy.allCases {
        if s.needsM15Close && ((slice.last!.time.timeIntervalSince1970 + 300).truncatingRemainder(dividingBy: 900)) >= 1 { continue }
        if let sg = ProDetectors.evaluate(s, m) { fired[s.rawValue, default: 0] += 1; keys[s.rawValue, default: []].insert(sg.key) }
    }
}
print("noise: \(evals) bars, signals per strategy:", fired.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
print("unique setups:", keys.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.count)" }.joined(separator: " "))
print(failures == 0 ? "ALL SCENARIOS PASS" : "FAILURES: \(failures)")
