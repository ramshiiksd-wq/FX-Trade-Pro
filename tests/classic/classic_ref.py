#!/usr/bin/env python3
"""Independent Python reference for the 3.2.34 Normal / Bounce / Scalping backtest.

Copied line by line from the Swift sources (GoldMath.swift, ClassicRules.swift, BacktestEngine.swift: BTMarket, BTBiases,
BTSim, BTClassicRunner, BacktestEngine.replayMany) so that tests/classic/run_replay_parity.sh can require 0 differences
between the trades of the Swift replay and the trades of this file. Same order of floating point operations.

Usage: classic_ref.py <XM_GOLD_M5.csv> <method normal|bounce|scalp> <tf> <days>   -> prints one line per trade
"""
import sys, math
from datetime import datetime, timezone, timedelta
from zoneinfo import ZoneInfo

NY = ZoneInfo("America/New_York")

class C:
    __slots__ = ("t", "o", "h", "l", "c", "v")
    def __init__(s, t, o, h, l, c, v): s.t, s.o, s.h, s.l, s.c, s.v = t, o, h, l, c, v

# ---------- BarData.loadMT5 ----------
def ny_offset_hours(utc_ts):
    return int(datetime.fromtimestamp(utc_ts, NY).utcoffset().total_seconds() // 3600)

def load_mt5(path):
    bars, sp = [], []
    with open(path, encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("<"): continue
            p = line.split("\t")
            if len(p) < 7: continue
            d = datetime.strptime(p[0] + " " + p[1], "%Y.%m.%d %H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
            off = ny_offset_hours(d - 2 * 3600) + 7
            bars.append(C(d - off * 3600.0, float(p[2]), float(p[3]), float(p[4]), float(p[5]), float(p[6])))
            sp.append(float(p[8]) if len(p) >= 9 else 0.0)
    return bars, sp

# ---------- GoldMath ----------
def ema(data, period):
    if not data: return 0.0
    k = 2.0 / float(period + 1)
    val = data[0]
    for x in data[1:]: val = x * k + val * (1.0 - k)
    return val

def ema_series(data, period):
    if not data: return []
    k = 2.0 / float(period + 1)
    out = [data[0]]; val = data[0]
    for x in data[1:]:
        val = x * k + val * (1.0 - k); out.append(val)
    return out

def rsi(data, period):
    if not len(data) > period: return 50.0
    g = 0.0; l = 0.0
    for i in range(1, period + 1):
        d = data[i] - data[i - 1]
        if d >= 0: g += d
        else: l -= d
    g /= float(period); l /= float(period)
    for i in range(period + 1, len(data)):
        d = data[i] - data[i - 1]
        gg = d if d > 0 else 0.0
        ll = -d if d < 0 else 0.0
        g = (g * float(period - 1) + gg) / float(period)
        l = (l * float(period - 1) + ll) / float(period)
    if l == 0: return 50.0 if g == 0 else 100.0
    return 100.0 - (100.0 / (1.0 + g / l))

def ssum(xs):
    s = 0.0
    for x in xs: s += x
    return s

def atr(bars, period):
    if not len(bars) > period + 1: return 3.0
    trs = [max(bars[i].h - bars[i].l, abs(bars[i].h - bars[i - 1].c), abs(bars[i].l - bars[i - 1].c)) for i in range(1, len(bars))]
    a = ssum(trs[:period]) / float(period)
    for tr in trs[period:]: a = (a * float(period - 1) + tr) / float(period)
    return a

def adx_full(bars, period):
    if not len(bars) > period * 2 + 1: return None
    tr, pdm, mdm = [], [], []
    for i in range(1, len(bars)):
        up = bars[i].h - bars[i - 1].h
        dn = bars[i - 1].l - bars[i].l
        pdm.append(up if (up > dn and up > 0) else 0.0)
        mdm.append(dn if (dn > up and dn > 0) else 0.0)
        tr.append(max(bars[i].h - bars[i].l, abs(bars[i].h - bars[i - 1].c), abs(bars[i].l - bars[i - 1].c)))
    def dxv(t, p, m):
        if not t > 0: return (0.0, 0.0, 0.0)
        pdi = 100.0 * p / t; mdi = 100.0 * m / t; s = pdi + mdi
        return ((100.0 * abs(pdi - mdi) / s) if s > 0 else 0.0, pdi, mdi)
    sTR = ssum(tr[:period]); sP = ssum(pdm[:period]); sM = ssum(mdm[:period])
    dxs = []
    latest = dxv(sTR, sP, sM); dxs.append(latest[0])
    for i in range(period, len(tr)):
        sTR = sTR - sTR / float(period) + tr[i]
        sP = sP - sP / float(period) + pdm[i]
        sM = sM - sM / float(period) + mdm[i]
        latest = dxv(sTR, sP, sM); dxs.append(latest[0])
    if len(dxs) < period: return None
    a = ssum(dxs[:period]) / float(period)
    for v in dxs[period:]: a = (a * float(period - 1) + v) / float(period)
    return (a, latest[1], latest[2])

def key_levels(bars, tol):
    data = bars[-200:]
    w = 3
    if len(data) < 20: return []
    piv = []
    for i in range(w, len(data) - w):
        hi = data[i].h; lo = data[i].l
        isH = True; isL = True
        for k in range(1, w + 1):
            if data[i - k].h >= hi or data[i + k].h >= hi: isH = False
            if data[i - k].l <= lo or data[i + k].l <= lo: isL = False
        if isH: piv.append(hi)
        if isL: piv.append(lo)
    levels = []; group = []
    for pv in sorted(piv):
        if group and pv - group[0] > tol:
            if len(group) >= 2: levels.append(ssum(group) / float(len(group)))
            group = [pv]
        else:
            group.append(pv)
    if len(group) >= 2: levels.append(ssum(group) / float(len(group)))
    return levels

def smc_vote(bars, a):
    if len(bars) < 30: return ("NEUTRAL", "NONE")
    n = len(bars)
    lb = bars[n - 23:n - 3]
    pl = min(b.l for b in lb); ph = max(b.h for b in lb)
    bs = False; brs = False
    for b in bars[-3:]:
        if b.l < pl and b.c > pl: bs = True
        if b.h > ph and b.c < ph: brs = True
    if bs != brs: return ("BUY", "SWEEP LOW") if bs else ("SELL", "SWEEP HIGH")
    bf = False; brf = False
    mg = a * 0.3
    lc = bars[n - 1].c
    for i in range(n - 8, n):
        x = bars[i - 2]; c = bars[i]
        if c.l - x.h >= mg and lc > x.h: bf = True
        if x.l - c.h >= mg and lc < x.l: brf = True
    if bf != brf: return ("BUY", "FVG UP") if bf else ("SELL", "FVG DOWN")
    return ("NEUTRAL", "NONE")

def vwap(bars):
    pv = 0.0; vs = 0.0
    for b in bars:
        typ = (b.h + b.l + b.c) / 3.0
        pv += typ * b.v; vs += b.v
    return (pv / vs) if vs > 0 else (bars[-1].c if bars else 0.0)

def votes_needed(active, pct):
    p = min(max(pct, 50), 100)
    return max(1, int(math.ceil(float(max(active, 1)) * float(p) / 100.0)))

def dubai_hour(ts): return datetime.fromtimestamp(ts, timezone(timedelta(hours=4))).hour

def killzone(ts):
    h = dubai_hour(ts)
    if 16 <= h <= 21: return ("NY KILLZONE", True)
    if 11 <= h <= 15: return ("LONDON OPEN", True)
    return ("ASIAN RANGE", False)

def fresh(bar_open, bar_sec, now):
    late = now - (bar_open + bar_sec)
    window = 300.0 if bar_sec >= 900 else max(45.0, min(bar_sec * 0.3, 180.0))
    return late <= window

def gold_closed(ts):
    d = datetime.fromtimestamp(ts, NY)
    wd = (d.isoweekday() % 7) + 1     # 1 = Sunday ... 7 = Saturday
    h = d.hour
    if wd == 7: return True
    if wd == 6: return h >= 17
    if wd == 1: return h < 18
    return h == 17

# ---------- ClassicRules (decision fields) ----------
class R:
    def __init__(s): s.locked = False; s.fire = False; s.direction = "WAIT"; s.entry = s.sl = s.tp1 = s.tp2 = 0.0; s.entryRef = 0.0; s.barStamp = 0.0; s.signal = ""

def macd_hist_last(closes):
    ml = [a - b for a, b in zip(ema_series(closes, 12), ema_series(closes, 26))]
    sl = ema_series(ml, 9)
    return (ml[-1] if ml else 0.0) - (sl[-1] if sl else 0.0)

def normal(closed, live, tf_label, bar_sec, now, flags, pct, pullback, session, h1b, m30b, h4, lock, mem):
    closes = [b.c for b in closed]
    if len(closes) < 205: return None
    cp = closes[-1]
    r = R()
    e20 = ema(closes, 20); e50 = ema(closes, 50); e200 = ema(closes, 200)
    rs = rsi(closes, 14)
    mh = macd_hist_last(closes)
    a = atr(closed, 14)
    vw = vwap(closed[-72:])
    ai = adx_full(closed, 14)
    adx = ai[0] if ai else 0.0
    _, inKZ = killzone(now)
    buys = sells = total = 0
    votes = {}
    def add(i, on, raw):
        nonlocal buys, sells, total
        v = raw if on else "OFF"
        if on:
            total += 1
            if v == "BUY": buys += 1
            elif v == "SELL": sells += 1
        votes[i] = v
    add("h1", flags["h1"], "BUY" if h1b == "BULLISH" else ("SELL" if h1b == "BEARISH" else "NEUTRAL"))
    add("m15", flags["m15"], "BUY" if m30b == "BULLISH" else ("SELL" if m30b == "BEARISH" else "NEUTRAL"))
    add("ema20", flags["ema20"], "BUY" if e50 > e200 else "SELL")
    add("ema50", flags["ema50"], "BUY" if cp > e50 else "SELL")
    add("ema200", flags["ema200"], "BUY" if cp > e200 else "SELL")
    add("vwap", flags["vwap"], "BUY" if cp > vw else "SELL")
    add("rsi", flags["rsi"], "BUY" if (rs > 50 and rs < 70) else ("SELL" if (rs < 50 and rs > 30) else "NEUTRAL"))
    add("macd", flags["macd"], "BUY" if mh > 0 else ("SELL" if mh < 0 else "NEUTRAL"))
    strong = adx >= 20.0
    rawAdx = "CHOP"
    if ai is not None and strong: rawAdx = "BUY" if ai[1] > ai[2] else "SELL"
    add("adx", flags["adx"], rawAdx)
    smc = smc_vote(closed, a)
    add("breakout", flags["breakout"], smc[0])
    needed = votes_needed(max(total, 1), max(pct, 80))
    if lock is not None:
        r.locked = True; r.signal = lock["signal"]; return r
    entryRef = live if live > 2000 else cp
    swl = 8 if pullback else 15
    rh = max(b.h for b in closed[-swl:]); rl = min(b.l for b in closed[-swl:])
    stopDist = min(max(a * 3.0, 4.0), 40.0) if pullback else min(max(a * 1.8, 4.5), 14.0)
    minRisk = 4.0 if pullback else 4.5
    t1m = 3.0 if pullback else 1.5
    t2m = 4.5 if pullback else 2.5
    bull = buys >= sells
    r.entry = entryRef
    if bull:
        swingSL = max(entryRef - stopDist, min(rl - 1.2, entryRef - minRisk))
        risk = max(entryRef - swingSL, minRisk)
        r.sl = entryRef - risk; r.tp1 = entryRef + (risk * t1m); r.tp2 = entryRef + (risk * t2m)
    else:
        swingSL = min(entryRef + stopDist, max(rh + 1.2, entryRef + minRisk))
        risk = max(swingSL - entryRef, minRisk)
        r.sl = entryRef + risk; r.tp1 = entryRef - (risk * t1m); r.tp2 = entryRef - (risk * t2m)
    allowB = ((not flags["h1"]) or h1b != "BEARISH") and h4 >= 0
    allowS = ((not flags["h1"]) or h1b != "BULLISH") and h4 <= 0
    htfReady = (not flags["h1"]) or h1b != "SYNCING"
    barStamp = closed[-1].t
    last = closed[-1]
    pb = closed[-3:]
    hiZ = max(e20, e50) + a * 0.35
    loZ = min(e20, e50) - a * 0.35
    bNE = (cp - e20) <= a * 1.25
    sNE = (e20 - cp) <= a * 1.25
    bPB = any(b.l <= hiZ for b in pb) and last.c > last.o and last.c >= e20
    sPB = any(b.h >= loZ for b in pb) and last.c < last.o and last.c <= e20
    bOK = (not pullback) or (bNE and (bPB or (smc[0] == "BUY" and last.c > last.o)))
    sOK = (not pullback) or (sNE and (sPB or (smc[0] == "SELL" and last.c < last.o)))
    off = session and not inKZ
    d = "WAIT"; sig = "SCANNING"
    if total == 0: pass
    elif flags["adx"] and not strong: pass
    elif off: pass
    elif buys >= needed and buys > sells and allowB:
        if bOK: d = "BUY"; sig = "BUY SIGNAL"
    elif sells >= needed and sells > buys and allowS:
        if sOK: d = "SELL"; sig = "SELL SIGNAL"
    r.signal = sig; r.direction = d; r.entryRef = entryRef; r.barStamp = barStamp
    cool = (now - mem["ts"]) >= 900
    moved = abs(entryRef - mem["px"]) >= 3.0 or mem["px"] == 0
    r.fire = d != "WAIT" and htfReady and barStamp != mem["bar"] and cool and moved and fresh(barStamp, bar_sec, now)
    return r

def bounce(closed, live, tf_label, bar_sec, now, rule_on, pct, tp1, tp2, lock, mem):
    closes = [b.c for b in closed]
    if len(closes) < 60: return None
    last = closed[-1]; prev = closed[-2]
    r = R()
    cp = last.c
    e21 = ema(closes, 21)
    a = max(atr(closed, 14), 0.01)
    rn = rsi(closes, 14)
    rmin = rn; rmax = rn
    for k in (1, 2):
        x = rsi(closes[:-k], 14); rmin = min(rmin, x); rmax = max(rmax, x)
    bw = closes[-20:]
    mean = ssum(bw) / 20.0
    var = ssum([(v - mean) * (v - mean) for v in bw]) / 20.0
    sd = math.sqrt(var)
    up = mean + 2.0 * sd; lo = mean - 2.0 * sd
    r2 = closed[-2:]
    tL = any(b.l <= lo for b in r2); tU = any(b.h >= up for b in r2)
    ml = [x - y for x, y in zip(ema_series(closes, 12), ema_series(closes, 26))]
    sl_ = ema_series(ml, 9)
    hist = [x - y for x, y in zip(ml, sl_)]
    h0 = hist[-1]; h1 = hist[-2]
    smc = smc_vote(closed, a)
    buys = sells = total = 0
    votes = {}
    def add(i, raw):
        nonlocal buys, sells, total
        on = rule_on(i)
        v = raw if on else "OFF"
        if on:
            total += 1
            if v == "BUY": buys += 1
            elif v == "SELL": sells += 1
        votes[i] = v
    st = (cp - e21) / a
    add("b_ext", "BUY" if st <= -2.0 else ("SELL" if st >= 2.0 else "NEUTRAL"))
    add("b_rsi", "BUY" if rmin <= 30 else ("SELL" if rmax >= 70 else "NEUTRAL"))
    add("b_bb", "BUY" if tL else ("SELL" if tU else "NEUTRAL"))
    bt = last.c > last.o and last.c > prev.c
    brt = last.c < last.o and last.c < prev.c
    add("b_turn", "BUY" if bt else ("SELL" if brt else "NEUTRAL"))
    add("b_macd", "BUY" if (h0 > h1 and h0 < 0) else ("SELL" if (h0 < h1 and h0 > 0) else "NEUTRAL"))
    add("b_sweep", "BUY" if smc[1] == "SWEEP LOW" else ("SELL" if smc[1] == "SWEEP HIGH" else "NEUTRAL"))
    tol = max(a * 0.8, 1.5)
    lv = key_levels(closed, tol)
    rl = min(b.l for b in closed[-2:]); rh = max(b.h for b in closed[-2:])
    sup = [x for x in lv if abs(x - rl) <= tol]
    res = [x for x in lv if abs(x - rh) <= tol]
    lvote = "NEUTRAL"
    if sup and not res: lvote = "BUY"
    elif res and not sup: lvote = "SELL"
    add("b_level", lvote)
    needed = votes_needed(max(total, 1), pct)
    if lock is not None:
        r.locked = True; r.signal = lock["signal"]; return r
    entryRef = live if live > 2000 else cp
    sd2 = min(max(a * 1.5, 4.0), 8.0)
    bull = buys >= sells
    r.entry = entryRef
    if bull: r.sl = entryRef - sd2; r.tp1 = entryRef + tp1; r.tp2 = entryRef + tp2
    else: r.sl = entryRef + sd2; r.tp1 = entryRef - tp1; r.tp2 = entryRef - tp2
    def core(i, want):
        if not rule_on(i): return True
        return votes.get(i) == want
    bc = core("b_level", "BUY") and core("b_ext", "BUY") and core("b_rsi", "BUY") and core("b_turn", "BUY")
    sc = core("b_level", "SELL") and core("b_ext", "SELL") and core("b_rsi", "SELL") and core("b_turn", "SELL")
    d = "WAIT"; sig = "SCANNING"
    if total == 0: pass
    elif buys >= needed and buys > sells and bc: d = "BUY"; sig = "BUY SIGNAL"
    elif sells >= needed and sells > buys and sc: d = "SELL"; sig = "SELL SIGNAL"
    r.signal = sig; r.direction = d; r.entryRef = entryRef
    bs = closed[-1].t; r.barStamp = bs
    cool = (now - mem["ts"]) >= 300
    moved = abs(entryRef - mem["px"]) >= 2.0 or mem["px"] == 0
    r.fire = d != "WAIT" and bs != mem["bar"] and cool and moved and fresh(bs, bar_sec, now)
    return r

def scalp(closed, live, tf_label, bar_sec, now, rule_on, trend_on, b15, b5, min_votes, small, small_sl, small_tp, session, lock, mem):
    closes = [b.c for b in closed]
    if len(closes) < 60: return None
    cp = closes[-1]
    r = R()
    e9 = ema(closes, 9); e21 = ema(closes, 21)
    rs = rsi(closes, 14)
    mh = macd_hist_last(closes)
    a = atr(closed, 14)
    ai = adx_full(closed, 14)
    adx = ai[0] if ai else 0.0
    _, inKZ = killzone(now)
    buys = sells = total = 0
    def add(i, raw):
        nonlocal buys, sells, total
        on = trend_on(i) if i in ("s_15", "s_5") else rule_on(i)
        v = raw if on else "OFF"
        if on:
            total += 1
            if v == "BUY": buys += 1
            elif v == "SELL": sells += 1
    add("s_15", "BUY" if b15 == "BULLISH" else ("SELL" if b15 == "BEARISH" else "NEUTRAL"))
    add("s_5", "BUY" if b5 == "BULLISH" else ("SELL" if b5 == "BEARISH" else "NEUTRAL"))
    add("s_ema", "BUY" if e9 > e21 else "SELL")
    add("s_rsi", "BUY" if (rs > 52 and rs < 75) else ("SELL" if (rs < 48 and rs > 25) else "NEUTRAL"))
    add("s_macd", "BUY" if mh > 0 else ("SELL" if mh < 0 else "NEUTRAL"))
    p3 = closed[:-1][-3:]
    p3h = max(b.h for b in p3) if p3 else cp
    p3l = min(b.l for b in p3) if p3 else cp
    add("s_break", "BUY" if cp > p3h else ("SELL" if cp < p3l else "INSIDE"))
    needed = min(max(1, total), min(max(min_votes, 3), 6))
    if lock is not None:
        r.locked = True; r.signal = lock["signal"]; return r
    entryRef = live if live > 2000 else cp
    risk = min(max(small_sl, 1.5), 20.0) if small else min(max(a * 3.0, 6.0), 24.0)
    t1 = min(max(small_tp, 1.5), 20.0) if small else risk * 3.0
    t2 = t1 + 1.0 if small else risk * 4.5
    bull = buys >= sells
    r.entry = entryRef
    if bull: r.sl = entryRef - risk; r.tp1 = entryRef + t1; r.tp2 = entryRef + t2
    else: r.sl = entryRef + risk; r.tp1 = entryRef - t1; r.tp2 = entryRef - t2
    allowB = ((not trend_on("s_15")) or b15 != "BEARISH") and ((not trend_on("s_5")) or b5 != "BEARISH")
    allowS = ((not trend_on("s_15")) or b15 != "BULLISH") and ((not trend_on("s_5")) or b5 != "BULLISH")
    htf = ((not trend_on("s_15")) or b15 != "SYNCING") and ((not trend_on("s_5")) or b5 != "SYNCING")
    choppy = ai is not None and adx < 18.0
    ext = abs(cp - e21) > a * 1.5
    off = session and not inKZ
    d = "WAIT"; sig = "SCANNING"
    if total == 0: pass
    elif choppy: pass
    elif off: pass
    elif (buys >= needed and buys > sells and allowB) or (sells >= needed and sells > buys and allowS):
        isB = buys > sells
        if ext: pass
        elif isB and rs > 70: pass
        elif (not isB) and rs < 30: pass
        elif isB: d = "BUY"; sig = "BUY SIGNAL"
        else: d = "SELL"; sig = "SELL SIGNAL"
    r.signal = sig; r.direction = d; r.entryRef = entryRef
    bs = closed[-1].t; r.barStamp = bs
    cool = (now - mem["ts"]) >= 180
    moved = abs(entryRef - mem["px"]) >= 0.8 or mem["px"] == 0
    r.fire = d != "WAIT" and htf and bs != mem["bar"] and cool and moved and fresh(bs, bar_sec, now)
    return r

# ---------- BTMarket ----------
class Market:
    def __init__(s, m5, spread):
        s.m5 = m5; s.spread = spread
        s.close = [b.t + 300 for b in m5]
        s.bars = {5: m5}
        for tf in (15, 30, 60, 240): s.bars[tf] = s.build(tf)
        s.bias_cache = {}
    def build(s, tf):
        sec = float(tf * 60); out = []; cur = -1.0
        for b in s.m5:
            bucket = math.floor(b.t / sec) * sec
            if bucket != cur:
                out.append(C(bucket, b.o, b.h, b.l, b.c, b.v)); cur = bucket
            else:
                k = out[-1]; k.h = max(k.h, b.h); k.l = min(k.l, b.l); k.c = b.c; k.v += b.v
        return out
    def closed_count(s, tf, T):
        b = s.bars[tf]; sec = float(tf * 60); lo, hi = 0, len(b)
        while lo < hi:
            mid = (lo + hi) // 2
            if b[mid].t + sec <= T + 0.5: lo = mid + 1
            else: hi = mid
        return lo
    def closed_window(s, tf, T, days, max_bars=None):
        n = s.closed_count(tf, T); b = s.bars[tf]; frm = T - days * 86400
        lo, hi = 0, n
        while lo < hi:
            mid = (lo + hi) // 2
            if b[mid].t < frm: lo = mid + 1
            else: hi = mid
        start = lo if max_bars is None else max(lo, n - max_bars)
        return b[start:n]
    def closed_last(s, tf, T, count):
        n = s.closed_count(tf, T); return s.bars[tf][max(0, n - count):n]

def resample_hours(h1, hours):
    bucket = float(hours * 3600); out = []; cur = -1.0
    for b in h1:
        st = math.floor(b.t / bucket) * bucket
        if st == cur and out:
            k = out[-1]; k.h = max(k.h, b.h); k.l = min(k.l, b.l); k.c = b.c; k.v += b.v
        else:
            out.append(C(st, b.o, b.h, b.l, b.c, b.v)); cur = st
    return out

def biases(m, j):
    if j in m.bias_cache: return m.bias_cache[j]
    T = m.close[j]
    b = {"h1": "SYNCING", "m30": "SYNCING", "s15": "SYNCING", "s5": "SYNCING", "h4": 0}
    h1c = [x.c for x in m.closed_window(60, T, 92)]
    if len(h1c) >= 205:
        e50 = ema(h1c, 50); e200 = ema(h1c, 200); last = h1c[-1]
        b["h1"] = "BULLISH" if (e50 > e200 and last > e50) else ("BEARISH" if (e50 < e200 and last < e50) else "NEUTRAL")
    m30c = [x.c for x in m.closed_window(30, T, 31)]
    if len(m30c) >= 205: b["m30"] = "BULLISH" if ema(m30c, 50) > ema(m30c, 200) else "BEARISH"
    c15 = [x.c for x in m.closed_window(15, T, 10)]
    if len(c15) >= 205:
        e50 = ema(c15, 50); e200 = ema(c15, 200); last = c15[-1]
        b["s15"] = "BULLISH" if (e50 > e200 and last > e50) else ("BEARISH" if (e50 < e200 and last < e50) else "NEUTRAL")
    c5 = [x.c for x in m.closed_window(5, T, 5)]
    if len(c5) >= 60:
        e20 = ema(c5, 20); e50 = ema(c5, 50); last = c5[-1]
        b["s5"] = "BULLISH" if (e20 > e50 and last > e20) else ("BEARISH" if (e20 < e50 and last < e20) else "NEUTRAL")
    h4 = resample_hours([C(x.t, x.o, x.h, x.l, x.c, x.v) for x in m.closed_window(60, T, 92)], 4)
    if len(h4) >= 120:
        cl = [x.c for x in h4]
        a = ema_series(cl, 50)[-1]; c = ema_series(cl, 200)[-1]
        b["h4"] = 1 if a > c else (-1 if a < c else 0)
    m.bias_cache[j] = b
    return b

# ---------- BTSim ----------
class Sim:
    def __init__(s, m): s.m = m; s.open = []; s.trades = []; s.queued = []; s.max_hold = 14 * 86400.0
    def open_count(s, T):
        return len([p for p in s.open if p["ea"] or (p["track"] and T <= p["until"])]) + len(s.queued)
    def process(s, j):
        b = s.m.m5[j]; sp = s.m.spread[j]; t0 = b.t
        for o in s.queued:
            fill = b.o + sp if o["side"] > 0 else b.o
            s.open.append({"side": o["side"], "et": t0, "e": fill, "sl": o["sl"], "tp": o["tp"], "bt": o["be"], "bo": 0.0,
                           "be": False, "until": t0 + o["age"], "ea": False, "track": True})
        s.queued = []
        still = []
        for p in s.open:
            bl, bh, al, ah = b.l, b.h, b.l + sp, b.h + sp
            hsl = bl <= p["sl"] if p["side"] > 0 else ah >= p["sl"]
            htp = bh >= p["tp"] if p["side"] > 0 else al <= p["tp"]
            if hsl:
                px = min(p["sl"], b.o) if p["side"] > 0 else max(p["sl"], b.o + sp)
                s.trades.append((p["side"], p["et"], p["e"], t0, px, "BE" if p["be"] else "SL")); continue
            if htp:
                px = max(p["tp"], b.o) if p["side"] > 0 else min(p["tp"], b.o + sp)
                s.trades.append((p["side"], p["et"], p["e"], t0, px, "TP")); continue
            if t0 + 300 - p["et"] > s.max_hold:
                px = b.c if p["side"] > 0 else b.c + sp
                s.trades.append((p["side"], p["et"], p["e"], t0 + 300, px, "END")); continue
            if p["track"] and t0 + 300 > p["until"]: p["track"] = False
            if not p["be"]:
                best = bh - p["e"] if p["side"] > 0 else p["e"] - al
                if p["bt"] > 0 and best >= p["bt"]:
                    p["be"] = True; p["sl"] = p["e"] + float(p["side"]) * p["bo"]
            still.append(p)
        s.open = still
    def close_all(s, j):
        b = s.m.m5[j]; sp = s.m.spread[j]
        for p in s.open:
            s.trades.append((p["side"], p["et"], p["e"], b.t + 300, b.c if p["side"] > 0 else b.c + sp, "END"))
        s.open = []

def tf_label(tf): return "1H" if tf == 60 else ("4H" if tf == 240 else "%dM" % tf)

FLAGS = {k: True for k in ("h1", "m15", "ema20", "ema50", "ema200", "vwap", "rsi", "macd", "adx", "breakout")}
def rule_on(i):
    if i in FLAGS: return FLAGS[i]
    return True

def replay(m, kind, tf, frm, to):
    sim = Sim(m)
    lock = None; mem = {"ts": 0.0, "px": 0.0, "bar": 0.0}
    sec = float(tf * 60); label = tf_label(tf)
    max_age = 900.0 if kind == "normal" else (300.0 if kind == "scalp" else 600.0)
    end = min(to, len(m.m5) - 1)
    for j in range(frm, end):
        T = m.close[j]
        tfc = math.fmod(T, sec) < 1
        nb = m.m5[j + 1]
        live = nb.o if abs(nb.t - T) < 1 else 0.0
        sim.process(j)
        # onBar: lock release (checkOneLock on the bar's ticks, TP1 mode)
        if lock is not None:
            b = m.m5[j]
            el = b.t + 300 - mem["ts"]
            if lock["signal"].startswith("BUY"):
                if b.l <= lock["sl"] or b.h >= lock["tp1"] or el > max_age: lock = None
            elif lock["signal"].startswith("SELL"):
                if b.h >= lock["sl"] or b.l <= lock["tp1"] or el > max_age: lock = None
        if tfc and not gold_closed(T + 1):
            closed = m.closed_last(tf, T, 319)
            now = T + 1
            bi = biases(m, j)
            if kind == "normal":
                r = normal(closed, live, label, sec, now, FLAGS, 65, True, True, bi["h1"], bi["m30"], bi["h4"], lock, mem)
            elif kind == "bounce":
                r = bounce(closed, live, label, sec, now, rule_on, 65, 5.0, 6.0, lock, mem)
            else:
                r = scalp(closed, live, label, sec, now, rule_on, rule_on, bi["s15"], bi["s5"], 6, False, 4.0, 3.0, True, lock, mem)
            if r is not None and not r.locked and r.fire:
                mem["bar"] = r.barStamp; mem["ts"] = T + 1; mem["px"] = r.entryRef
                lock = {"signal": r.signal, "sl": r.sl, "tp1": r.tp1}
                if sim.open_count(T) < 1:
                    side = 1 if r.direction == "BUY" else -1
                    be = 4.5 if kind == "normal" else (3.0 if kind == "bounce" else 10.0)
                    age = 12 * 3600.0 if kind == "normal" else (1800.0 if kind == "bounce" else 6 * 3600.0)
                    sim.queued.append({"side": side, "sl": r.sl, "tp": r.tp1, "be": be, "age": age})
        if live == 0: sim.queued = []
    sim.close_all(end - 1)
    return sim.trades

if __name__ == "__main__":
    path, kind, tf, days = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
    bars, pts = load_mt5(path)
    m = Market(bars, [p * 0.01 for p in pts])
    endT = bars[-1].t
    frm = 0
    lo, hi = 0, len(bars)
    target = endT - days * 86400.0
    while lo < hi:
        mid = (lo + hi) // 2
        if bars[mid].t < target: lo = mid + 1
        else: hi = mid
    for t in replay(m, kind, tf, lo, len(bars)):
        print("%d %d %.6f %d %.6f %s" % (t[0], int(t[1]), t[2], int(t[3]), t[4], t[5]))
