import Foundation

// MARK: - Gold strategy R (app 3.2.39 / bridge v3.45). PURE port of the EA's own gold strategy (PairsTick / PairsEvalClosed),
// so the Analyze tab and the Backtest tab can show it. LIVE orders stay in the EA (tag R); nothing here sends anything.
// Only two modes remain:
//   Sniper 4H  : 7-vote consensus on closed H4 candles (EMA50/200, price vs EMA50 / EMA200, RSI14 50-70 / 30-50, MACD hist,
//                ADX14 >= 20 with +DI/-DI, 20-bar liquidity sweep), votes needed = ceil(7 x consensus %) (app setting, default 65 %),
//                H1 EMA50/200 bias must not disagree. Stop 1.0 x ATR14, target 3.0 x ATR14.
//   Breakout 1H: Donchian 20 on closed H1 candles (close above the previous 20-bar high = BUY, below the low = SELL).
//                Stop 3.0 x ATR14, target 6.0 x ATR14.
// Indicators are exactly the EA's (EMA seeded with the first bar of the window, Wilder RSI / ATR from bar 1, ADX Wilder sums),
// on the same windows (H4: 259 closed bars, H1 bias: 259, H1 breakout: 119). One position at a time (InpGoldStratMax = 1).
// Bars: the EA uses broker (XM, New York + 7 h) H4 candles; the Backtest tab builds the same server-aligned H4 from H1.

enum GoldRMode: String, CaseIterable, Identifiable {
    case sniper, breakout
    var id: String { rawValue }
    var tf: Int { self == .breakout ? 60 : 240 }
    var tfLabel: String { self == .breakout ? "1H" : "4H" }
    var title: String { self == .breakout ? "Gold strategy R · Breakout 1H" : "Gold strategy R · Sniper 4H" }
    var slMul: Double { self == .breakout ? 3.0 : 1.0 }
    var tpMul: Double { self == .breakout ? 6.0 : 3.0 }
    var window: Int { self == .breakout ? 119 : 259 }
    var minBars: Int { self == .breakout ? 36 : 211 }
    var summary: String {
        self == .breakout
            ? "Donchian 20 on closed 1H candles: BUY above the 20-bar high, SELL below the low. SL 3 x ATR14, TP 6 x ATR14."
            : "7-rule consensus on closed 4H candles (EMA50/200, price vs EMAs, RSI, MACD, ADX, liquidity sweep) with the H1 EMA50/200 bias. SL 1 x ATR14, TP 3 x ATR14."
    }
}

struct GoldRTrade { let side: Int; let signalOpen: TimeInterval; let entryTime: TimeInterval; let entry: Double; let sl: Double; let tp: Double
                    var exitTime: TimeInterval? = nil; var exit: Double? = nil; var reason = "" }
struct GoldRPending { let side: Int; let ref: Double; let sl: Double; let tp: Double; let reason: String }
struct GoldRRun { var trades: [GoldRTrade] = []; var open: GoldRTrade? = nil; var pending: GoldRPending? = nil; var lastNote = "" }

enum GoldR {
    static func ema(_ s: [Double], _ p: Int) -> [Double] {
        guard !s.isEmpty, p > 0 else { return [Double](repeating: 0, count: s.count) }
        let a = 2.0 / (Double(p) + 1.0)
        var o = [Double](repeating: 0, count: s.count)
        o[0] = s[0]
        if s.count > 1 { for i in 1..<s.count { o[i] = a * s[i] + (1 - a) * o[i - 1] } }
        return o
    }
    static func rsi(_ c: [Double], _ p: Int) -> [Double] {
        var o = [Double](repeating: 0, count: c.count)
        guard c.count >= 2, p > 0 else { return o }
        let al = 1.0 / Double(p)
        var up = 0.0, dn = 0.0
        if c[1] > c[0] { up = c[1] - c[0] } else { dn = c[0] - c[1] }
        for i in 1..<c.count {
            let d = c[i] - c[i - 1]
            up = al * max(d, 0) + (1 - al) * up
            dn = al * max(-d, 0) + (1 - al) * dn
            o[i] = dn <= 0 ? (up > 0 ? 100 : 50) : 100 - 100 / (1 + up / dn)
        }
        return o
    }
    static func atr(_ r: [GoldCandle], _ p: Int) -> [Double] {
        var o = [Double](repeating: 0, count: r.count)
        guard r.count >= 2, p > 0 else { return o }
        let al = 1.0 / Double(p)
        func tr(_ i: Int) -> Double { max(r[i].high - r[i].low, max(abs(r[i].high - r[i - 1].close), abs(r[i].low - r[i - 1].close))) }
        var a = tr(1)
        o[1] = a
        if r.count > 2 { for i in 2..<r.count { a = al * tr(i) + (1 - al) * a; o[i] = a } }
        return o
    }
    static func adx(_ r: [GoldCandle], _ p: Int) -> (adx: [Double], pdi: [Double], mdi: [Double]) {
        let n = r.count
        var adx = [Double](repeating: 0, count: n), pdi = adx, mdi = adx
        guard n >= p + 2 else { return (adx, pdi, mdi) }
        var tr = adx, pdm = adx, mdm = adx
        for i in 1..<n {
            let up = r[i].high - r[i - 1].high, dn = r[i - 1].low - r[i].low
            pdm[i] = (up > dn && up > 0) ? up : 0
            mdm[i] = (dn > up && dn > 0) ? dn : 0
            tr[i] = max(r[i].high - r[i].low, max(abs(r[i].high - r[i - 1].close), abs(r[i].low - r[i - 1].close)))
        }
        var atrv = 0.0, ps = 0.0, ms = 0.0
        for i in 1...p { atrv += tr[i]; ps += pdm[i]; ms += mdm[i] }
        if atrv > 0 { pdi[p] = 100 * ps / atrv; mdi[p] = 100 * ms / atrv }
        var dxsum = 0.0, dxn = 0
        for i in (p + 1)..<n {
            atrv = atrv - atrv / Double(p) + tr[i]
            ps = ps - ps / Double(p) + pdm[i]
            ms = ms - ms / Double(p) + mdm[i]
            if atrv > 0 { pdi[i] = 100 * ps / atrv; mdi[i] = 100 * ms / atrv }
            let den = pdi[i] + mdi[i]
            let dx = den > 0 ? 100 * abs(pdi[i] - mdi[i]) / den : 0
            if dxn < p { dxsum += dx; dxn += 1; if dxn == p { adx[i] = dxsum / Double(p) } }
            else { adx[i] = (adx[i - 1] * Double(p - 1) + dx) / Double(p) }
        }
        return (adx, pdi, mdi)
    }
    static func votesNeeded(_ active: Int, pct: Int) -> Int {
        let p = min(max(pct, 50), 100)
        return max(1, Int(ceil(Double(max(active, 1)) * Double(p) / 100.0)))
    }

    /// EA PairsH1Bias: EMA50 vs EMA200 on the closed H1 window (needs more than 200 bars, else 0 = no filter).
    static func h1Bias(_ h1: ArraySlice<GoldCandle>) -> Int {
        let w = Array(h1.suffix(259))
        guard w.count > 200 else { return 0 }
        let c = w.map(\.close)
        let e50 = ema(c, 50), e200 = ema(c, 200)
        let k = w.count - 1
        if e50[k] == 0 || e200[k] == 0 { return 0 }
        return e50[k] > e200[k] ? 1 : (e50[k] < e200[k] ? -1 : 0)
    }

    /// Signal on the LAST candle of the closed window (EA PairsEvalClosed). Returns side (0 = none), ATR14 and a short reason.
    static func eval(_ mode: GoldRMode, window w: [GoldCandle], h1Bias: Int, pct: Int) -> (side: Int, atr: Double, reason: String) {
        let c = w.count - 1
        if mode == .breakout {
            guard c >= 35 else { return (0, 0, "") }
            let a = atr(w, 14)[c]
            guard a > 0 else { return (0, 0, "") }
            var hi = w[c - 20].high, lo = w[c - 20].low
            for i in (c - 19)...(c - 1) { hi = max(hi, w[i].high); lo = min(lo, w[i].low) }
            if w[c].close > hi { return (1, a, String(format: "close %.2f above the 20-bar high %.2f", w[c].close, hi)) }
            if w[c].close < lo { return (-1, a, String(format: "close %.2f below the 20-bar low %.2f", w[c].close, lo)) }
            return (0, a, String(format: "close inside the 20-bar range %.2f - %.2f", lo, hi))
        }
        guard c >= 210 else { return (0, 0, "") }
        let cl = w.map(\.close)
        let e50 = ema(cl, 50), e200 = ema(cl, 200), r = rsi(cl, 14), a = atr(w, 14)
        let e12 = ema(cl, 12), e26 = ema(cl, 26)
        let line = zip(e12, e26).map { $0 - $1 }
        let sig = ema(line, 9)
        let macd = line[c] - sig[c]
        let d = adx(w, 14)
        var v = [Int](repeating: 0, count: 7)
        v[0] = e50[c] > e200[c] ? 1 : (e50[c] < e200[c] ? -1 : 0)
        v[1] = w[c].close > e50[c] ? 1 : (w[c].close < e50[c] ? -1 : 0)
        v[2] = w[c].close > e200[c] ? 1 : (w[c].close < e200[c] ? -1 : 0)
        v[3] = (r[c] > 50 && r[c] < 70) ? 1 : ((r[c] < 50 && r[c] > 30) ? -1 : 0)
        v[4] = macd > 0 ? 1 : (macd < 0 ? -1 : 0)
        v[5] = d.adx[c] >= 20 ? (d.pdi[c] > d.mdi[c] ? 1 : -1) : 0
        if c >= 21 {
            var hi = w[c - 20].high, lo = w[c - 20].low
            for i in (c - 19)...(c - 1) { hi = max(hi, w[i].high); lo = min(lo, w[i].low) }
            if w[c].low < lo && w[c].close > lo { v[6] = 1 }
            if w[c].high > hi && w[c].close < hi { v[6] = -1 }
        }
        let buys = v.filter { $0 > 0 }.count, sells = v.filter { $0 < 0 }.count
        let need = votesNeeded(7, pct: pct)
        let note = "\(buys) buy / \(sells) sell of 7 (need \(need)) · H1 bias " + (h1Bias > 0 ? "up" : (h1Bias < 0 ? "down" : "none"))
        if buys >= need && buys > sells && h1Bias >= 0 { return (1, a[c], note) }
        if sells >= need && sells > buys && h1Bias <= 0 { return (-1, a[c], note) }
        return (0, a[c], note)
    }

    /// Server-aligned (New York + 7 h, XM) H4 candles from H1 candles: buckets start at server 00/04/08/12/16/20.
    static func serverH4(_ h1: [GoldCandle]) -> [GoldCandle] {
        guard let ny = TimeZone(identifier: "America/New_York") else { return [] }
        var out: [GoldCandle] = []
        var cur = -1.0
        for b in h1 {
            let t = b.time.timeIntervalSince1970
            let off = Double(ny.secondsFromGMT(for: b.time)) + 7 * 3600
            let key = ((t + off) / 14400).rounded(.down) * 14400 - off
            if key != cur {
                out.append(GoldCandle(time: Date(timeIntervalSince1970: key), open: b.open, high: b.high, low: b.low, close: b.close, volume: b.volume))
                cur = key
            } else {
                let k = out.count - 1
                out[k].high = max(out[k].high, b.high); out[k].low = min(out[k].low, b.low)
                out[k].close = b.close; out[k].volume += b.volume
            }
        }
        return out
    }

    /// Steps along closed candles of the mode's timeframe; entry at the next candle's open (+ spread for a BUY), exits on the
    /// candles' high / low (SL first when both are inside one candle), one position at a time. h1 = closed H1 candles (sniper bias).
    static func run(_ mode: GoldRMode, bars: [GoldCandle], h1: [GoldCandle], pct: Int, spread: (Int) -> Double = { _ in 0 }, variant: SLVariant = .none) -> GoldRRun {
        var out = GoldRRun()
        let sec = Double(mode.tf * 60)
        guard bars.count >= mode.minBars else { return out }
        var hj = 0
        var pos: GoldRTrade? = nil
        for i in (mode.minBars - 1)..<bars.count {
            if var p = pos, bars[i].time.timeIntervalSince1970 >= p.entryTime {
                let sp = spread(i)
                let hitSL = p.side > 0 ? bars[i].low <= p.sl : bars[i].high + sp >= p.sl
                let hitTP = p.side > 0 ? bars[i].high >= p.tp : bars[i].low + sp <= p.tp
                if hitSL || hitTP {
                    p.exit = hitSL ? p.sl : p.tp
                    p.exitTime = bars[i].time.timeIntervalSince1970 + sec
                    p.reason = hitSL ? "SL" : "TP"
                    out.trades.append(p)
                    pos = nil
                }
            }
            let closeT = bars[i].time.timeIntervalSince1970 + sec
            var bias = 0
            if mode == .sniper {
                while hj < h1.count && h1[hj].time.timeIntervalSince1970 + 3600 <= closeT + 0.5 { hj += 1 }
            }
            guard pos == nil else { continue }
            if mode == .sniper { bias = h1Bias(h1[0..<hj]) }
            let e = eval(mode, window: Array(bars[max(0, i + 1 - mode.window)...i]), h1Bias: bias, pct: pct)
            if i == bars.count - 1 { out.lastNote = e.reason }
            guard e.side != 0, e.atr > 0 else { continue }
            // 3.2.42 Small SL: the variant's stop / target distances (nil = skipped)
            guard let dist = variant.apply(slDist: mode.slMul * e.atr, tpDist: mode.tpMul * e.atr) else { continue }
            if i + 1 < bars.count {
                let sp = spread(i + 1)
                let entry = bars[i + 1].open + (e.side > 0 ? sp : 0)
                pos = GoldRTrade(side: e.side, signalOpen: bars[i].time.timeIntervalSince1970, entryTime: bars[i + 1].time.timeIntervalSince1970,
                                 entry: entry, sl: ((entry - Double(e.side) * dist.sl) * 100).rounded() / 100,
                                 tp: ((entry + Double(e.side) * dist.tp) * 100).rounded() / 100, reason: e.reason)
            } else {
                let ref = bars[i].close
                out.pending = GoldRPending(side: e.side, ref: ref, sl: ((ref - Double(e.side) * dist.sl) * 100).rounded() / 100,
                                           tp: ((ref + Double(e.side) * dist.tp) * 100).rounded() / 100, reason: e.reason)
            }
        }
        out.open = pos
        return out
    }

    /// Backtest tab: closed trades (the one still open at the end is closed at the last close, reason END).
    static func backtestTrades(_ mode: GoldRMode, market: BTMarket, pct: Int, variant: SLVariant = .none, fixedSpread: Double? = nil) -> [BTTrade] {
        let h1all = market.bars(60)
        guard let lastM5 = market.m5.last else { return [] }
        let endT = lastM5.time.timeIntervalSince1970 + 300
        let h1 = h1all.filter { $0.time.timeIntervalSince1970 + 3600 <= endT + 0.5 }
        let tfBars: [GoldCandle] = (mode == .breakout ? h1 : serverH4(h1)).filter { $0.time.timeIntervalSince1970 + Double(mode.tf * 60) <= endT + 0.5 }
        var sp = [Double](repeating: 0.30, count: tfBars.count)
        var j = 0
        for (k, b) in tfBars.enumerated() {
            let t = b.time.timeIntervalSince1970
            while j < market.m5.count - 1 && market.m5[j].time.timeIntervalSince1970 < t { j += 1 }
            if j < market.spread.count { sp[k] = market.spread[j] }
        }
        if let f = fixedSpread { sp = [Double](repeating: f, count: tfBars.count) }
        let r = run(mode, bars: tfBars, h1: h1, pct: pct, spread: { k in k < sp.count ? sp[k] : 0.30 }, variant: variant)
        var out = r.trades.compactMap { t -> BTTrade? in
            guard let xt = t.exitTime, let px = t.exit else { return nil }
            var bt = BTTrade(side: t.side, entryTime: t.entryTime, entry: t.entry, exitTime: xt, exit: px, reason: t.reason)
            bt.sl = t.sl; bt.tp = t.tp          // 3.2.41 audit
            return bt
        }
        if let o = r.open, let last = tfBars.last {
            let px = last.close + (o.side < 0 ? (sp.last ?? 0.30) : 0)
            var bt = BTTrade(side: o.side, entryTime: o.entryTime, entry: o.entry, exitTime: endT, exit: px, reason: "END")
            bt.sl = o.sl; bt.tp = o.tp          // 3.2.41 audit
            out.append(bt)
        }
        return out
    }
}
