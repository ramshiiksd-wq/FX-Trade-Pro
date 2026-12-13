#!/usr/bin/env python3
"""Independent numpy reference for the 4.0.0 Backtest Picks (Sources/NewStrategies.swift, evaluate on the last closed candle).
Reads the candles and the Swift signals that tests/picks/main.swift wrote, recomputes every signal on the same 300-candle windows,
and fails if they disagree. Usage: ref.py <dir with bars_<tf>.csv and swift_signals.csv>"""
import sys, csv, math
from datetime import datetime, timezone
from zoneinfo import ZoneInfo
import numpy as np

NY = ZoneInfo("America/New_York")
MIN_RISK = 2.0
def risk_cap(tf): return 30 if tf < 10 else 50 if tf < 20 else 80 if tf < 45 else 120 if tf < 120 else 200

def market_closed(t):                       # GoldMath.goldMarketScheduledClosed
    d = datetime.fromtimestamp(t, timezone.utc).astimezone(NY)
    wd, h = d.isoweekday(), d.hour        # 1 = Monday ... 7 = Sunday
    if wd == 6: return True               # Saturday
    if wd == 5: return h >= 17            # Friday
    if wd == 7: return h < 18             # Sunday
    return h == 17

def smooth(x, alpha, s0, seed):
    """y[s0] = seed, y[i] = y[i-1] * (1 - alpha) + alpha * x[i] for i > s0 (closed form, vectorised). y[:s0] = nan."""
    n = len(x); out = np.full(n, np.nan)
    q = 1.0 - alpha
    m = np.arange(n - s0, dtype=float)                    # 0 .. n-s0-1
    w = q ** (-m[1:])                                     # (1-alpha)^-(j-s0)
    acc = np.concatenate(([0.0], np.cumsum(alpha * x[s0 + 1:] * w)))
    out[s0:] = q ** m * (seed + acc)
    return out

def ema(x, p):                              # GoldMath.emaSeries: seeded with the first value
    return smooth(x, 2.0 / (p + 1), 0, x[0])

def atr_series(h, l, c, p=14):              # SmallTrend.atrSeries
    n = len(c); out = np.full(n, np.nan)
    tr = np.empty(n); tr[0] = h[0] - l[0]
    tr[1:] = np.maximum(h[1:] - l[1:], np.maximum(abs(h[1:] - c[:-1]), abs(l[1:] - c[:-1])))
    return smooth(tr, 1.0 / p, p, tr[1:p + 1].sum() / p)

def rsi_series(c, p):                       # NewStrategies.rsiSeries
    d = np.diff(c, prepend=c[0])
    up, dn = np.clip(d, 0, None), np.clip(-d, 0, None)
    G = smooth(up, 1.0 / p, p, up[1:p + 1].sum() / p); L = smooth(dn, 1.0 / p, p, dn[1:p + 1].sum() / p)
    with np.errstate(divide='ignore', invalid='ignore'):
        out = 100 - 100 / (1 + G / L)
    out = np.where(L == 0, np.where(G == 0, 50.0, 100.0), out)
    out[:p] = np.nan
    return out

from numpy.lib.stride_tricks import sliding_window_view as swv
def swings(h, l, k):                        # NewStrategies.swingSeries (vectorised)
    n = len(h)
    NH = np.zeros(n, bool); NL = np.zeros(n, bool)
    if n > 2 * k:
        js = np.arange(k, n - k)                              # pivot candidates j (confirmed at j + k)
        NH[js + k] = h[js] >= swv(h, 2 * k + 1).max(axis=1)
        NL[js + k] = l[js] <= swv(l, 2 * k + 1).min(axis=1)
    def lastprev(vals, new):
        idx = np.where(new)[0]
        last = np.full(n, np.nan); prev = np.full(n, np.nan)
        if len(idx):
            v = vals[idx - k]
            pos = np.searchsorted(idx, np.arange(n), side='right') - 1   # last event at or before i
            ok = pos >= 0; last[ok] = v[pos[ok]]
            ok2 = pos >= 1; prev[ok2] = v[pos[ok2] - 1]
        return last, prev
    LH, PH = lastprev(h, NH); LL, PL = lastprev(l, NL)
    return LH, PH, LL, PL, NH, NL

def fin(x): return x == x and not math.isinf(x)

def order_block(o, h, l, c, atrs, k, impulse, buf, trend):
    n = len(c); LH, PH, LL, PL, NH, NL = swings(h, l, k); e50 = ema(c, 50)
    bull = bear = None
    for i in range(6, n):
        a = atrs[i]; sig = 0; risk = 0.0
        if bull:
            lo, hi, born = bull
            if i - born > 100 or c[i] < lo: bull = None
            elif i > born and l[i] <= hi and c[i] > lo and (not trend or c[i] > e50[i]): sig = 1; risk = c[i] - lo + buf * a; bull = None
        if sig == 0 and bear:
            lo, hi, born = bear
            if i - born > 100 or c[i] > hi: bear = None
            elif i > born and h[i] >= lo and c[i] < hi and (not trend or c[i] < e50[i]): sig = -1; risk = hi - c[i] + buf * a; bear = None
        if i == n - 1: return (sig, risk) if sig != 0 and fin(risk) else None
        if not (fin(a) and a > 0): continue
        body = abs(c[i] - o[i]); psh, psl = LH[i - 1], LL[i - 1]
        if c[i] > o[i] and body > impulse * a and fin(psh) and c[i] > psh:
            for j in range(i - 1, i - 6, -1):
                if c[j] < o[j]: bull = (l[j], h[j], i); break
        if c[i] < o[i] and body > impulse * a and fin(psl) and c[i] < psl:
            for j in range(i - 1, i - 6, -1):
                if c[j] > o[j]: bear = (l[j], h[j], i); break
    return None

# defaults + versions (NewStrategy.defaults / liveParams)
BASE = {
 'ns_move': dict(p1=50, p2=20, sl=0, rr=2.0), 'ns_hllh': dict(p1=3, p2=1, sl=0.2, rr=3.0),
 'ns_inside': dict(p1=0, p2=0, sl=0.1, rr=2.0, trend=True), 'ns_engulf': dict(p1=0, p2=0, sl=0.1, rr=2.0, trend=True),
 'ns_ob': dict(p1=5, p2=1.5, sl=0.2, rr=3.0, trend=True), 'ns_stretch': dict(p1=3.0, p2=0, sl=1.5, rr=0),
 'ns_srbounce': dict(p1=10, p2=0, sl=0.25, rr=2.0), 'ns_ema50100': dict(p1=50, p2=100, sl=2.5, rr=3.0),
 'ns_rsifade': dict(p1=14, p2=15, sl=2.0, rr=0.5), 'ns_pullscalp': dict(p1=0, p2=0, sl=1.5, rr=1.0), 'ns_thrust': dict(p1=0, p2=0, sl=2.0, rr=2.5),
 'ns_asiasweep': dict(p1=0, p2=0, sl=0.1, rr=3.0)}
_TC = {}
def tinfo(x):                                # (server day, server hour, Dubai minute) of a candle open; XM server = New York + 7 h
    r = _TC.get(x)
    if r is None:
        off = datetime.fromtimestamp(x, timezone.utc).astimezone(NY).utcoffset().total_seconds()
        sl = x + off + 7 * 3600
        r = (math.floor(sl / 86400), int((sl % 86400) // 3600), int(((x + 4 * 3600) % 86400) // 60))
        _TC[x] = r
    return r

def asia_sweep(t, o, h, l, c, tf, atr, buf):  # NewStrategies.asiaSweepSignal
    if tf > 60: return None
    n = len(c)
    day0, _, o0 = tinfo(float(t[-1]))
    if not (o0 >= 240 and o0 + tf < 660): return None
    hi, lo = -math.inf, math.inf; same = []
    for j in range(n - 1, -1, -1):
        d, sh, dm = tinfo(float(t[j]))
        if d != day0: break
        if dm < 240 and sh < 12: hi = max(hi, h[j]); lo = min(lo, l[j])
        elif dm >= 240: same.append(j)
    if not (fin(hi) and fin(lo) and hi > lo): return None
    sell = lambda j: h[j] > hi and c[j] < hi and c[j] < o[j]
    buy = lambda j: l[j] < lo and c[j] > lo and c[j] > o[j]
    earlier = [j for j in same if j < n - 1]
    if buy(n - 1) and not any(buy(j) for j in earlier): return 1, c[-1] - l[-1] + buf * atr
    if sell(n - 1) and not any(sell(j) for j in earlier): return -1, h[-1] - c[-1] + buf * atr
    return None

def params(name, v):
    p = dict(BASE[name]); p.setdefault('trend', False); p['v'] = v
    if name == 'ns_ema50100': p['p1'], p['p2'] = [(50, 100), (50, 200), (20, 50), (9, 50), (9, 21)][v]
    if name == 'ns_stretch' and v == 1: p['p2'] = 1
    if name == 'ns_srbounce' and v == 1: p['sl'] = 1.0; p['rr'] = 2.0
    if name == 'ns_pullscalp' and v == 1: p['p1'] = 2.5; p['sl'] = 1.5; p['rr'] = 0
    if name == 'ns_pullscalp' and v == 2: p['sl'] = 1.5; p['rr'] = 2.0
    if name == 'ns_thrust' and v == 1: p['sl'] = 2.0; p['rr'] = 2.5
    return p

def evaluate(name, p, W, tf):
    t, o, h, l, c = W
    n = len(c)
    if market_closed(t[-1] + tf * 60): return None
    atrs = atr_series(h, l, c); atr = atrs[-1]
    if not (fin(atr) and atr > 0): return None
    side = 0; risk = None; tpo = None
    green, red = c[-1] > o[-1], c[-1] < o[-1]
    v = p['v']
    if name == 'ns_move':
        N = max(5, int(p['p1'])); e50, e200 = ema(c, 50), ema(c, 200)
        hi, lo = h[n - 1 - N:n - 1].max(), l[n - 1 - N:n - 1].min()
        if e50[-1] > e200[-1] and c[-1] > e50[-1] and c[-1] > hi: side = 1
        elif e50[-1] < e200[-1] and c[-1] < e50[-1] and c[-1] < lo: side = -1
        risk = max(1, p['p2']); tpo = max(1, p['p2']) * max(0.5, p['rr'])
    elif name == 'ns_hllh':
        LH, PH, LL, PL, NH, NL = swings(h, l, int(p['p1'])); i = n - 1
        lsh, psh, lsl, psl = LH[i], PH[i], LL[i], PL[i]
        L = NL[i] and fin(lsl) and fin(psl) and lsl > psl; S = NH[i] and fin(lsh) and fin(psh) and lsh < psh
        if p['p2'] > 0.5:
            L = L and fin(lsh) and fin(psh) and lsh > psh; S = S and fin(lsl) and fin(psl) and lsl < psl
        if L: side = 1; risk = c[-1] - lsl + p['sl'] * atr
        elif S: side = -1; risk = lsh - c[-1] + p['sl'] * atr
        if risk is not None: risk = min(max(risk, 0.3 * atr), 4 * atr)
    elif name == 'ns_inside':
        inside = h[-2] < h[-3] and l[-2] > l[-3]
        L, S = inside and c[-1] > h[-2], inside and c[-1] < l[-2]
        if p['trend']: e50 = ema(c, 50); L = L and c[-1] > e50[-1]; S = S and c[-1] < e50[-1]
        if L: side = 1; risk = c[-1] - l[-1] + p['sl'] * atr
        elif S: side = -1; risk = h[-1] - c[-1] + p['sl'] * atr
        if risk is not None: risk = max(risk, 0.3 * atr)
    elif name == 'ns_engulf':
        body, pbody = abs(c[-1] - o[-1]), abs(c[-2] - o[-2])
        L = c[-2] < o[-2] and green and o[-1] <= c[-2] and c[-1] >= o[-2] and body > pbody
        S = c[-2] > o[-2] and red and o[-1] >= c[-2] and c[-1] <= o[-2] and body > pbody
        if v == 1:
            rng = h[-1] - l[-1]; lw = min(o[-1], c[-1]) - l[-1]; uw = h[-1] - max(o[-1], c[-1])
            L = lw >= 2 * body and lw >= 0.6 * rng and rng > 0.5 * atr; S = uw >= 2 * body and uw >= 0.6 * rng and rng > 0.5 * atr
        if p['trend']: e50 = ema(c, 50); L = L and c[-1] > e50[-1]; S = S and c[-1] < e50[-1]
        if L: side = 1; risk = c[-1] - l[-1] + p['sl'] * atr
        elif S: side = -1; risk = h[-1] - c[-1] + p['sl'] * atr
        if risk is not None: risk = max(risk, 0.3 * atr)
    elif name == 'ns_ob':
        r = order_block(o, h, l, c, atrs, int(p['p1']), p['p2'], p['sl'], p['trend'])
        if r: side = r[0]; risk = min(max(r[1], 0.3 * atr), 5 * atr)
    elif name == 'ns_stretch':
        e20 = ema(c, 20); z = (c[-1] - e20[-1]) / atr
        if z < -p['p1'] and green: side = 1
        elif z > p['p1'] and red: side = -1
        if side: d = abs(c[-1] - e20[-1]); tpo = max(0.5 * d, 0.3 * atr) if p['p2'] > 0.5 else max(d, 0.3 * atr)
    elif name == 'ns_srbounce':
        LH, PH, LL, PL, NH, NL = swings(h, l, int(p['p1'])); i = n - 1
        sup, res = LL[i], LH[i]
        if v == 1:
            pres, psup = LH[i - 1], LL[i - 1]
            if fin(res) and fin(pres) and c[-1] > res and c[-2] <= pres: side = 1
            elif fin(sup) and fin(psup) and c[-1] < sup and c[-2] >= psup: side = -1
            if side: risk = max(p['sl'] * atr, 0.3 * atr)
        else:
            L = fin(sup) and l[-1] <= sup + 0.1 * atr and c[-1] > sup and green
            S = fin(res) and h[-1] >= res - 0.1 * atr and c[-1] < res and red
            if L: side = 1; risk = c[-1] - (sup - p['sl'] * atr)
            elif S: side = -1; risk = (res + p['sl'] * atr) - c[-1]
            if risk is not None: risk = max(risk, 0.3 * atr)
    elif name == 'ns_ema50100':
        f, s = ema(c, max(2, int(p['p1']))), ema(c, max(3, int(p['p2'])))
        if f[-2] <= s[-2] and f[-1] > s[-1]: side = 1
        elif f[-2] >= s[-2] and f[-1] < s[-1]: side = -1
    elif name == 'ns_pullscalp':
        if v == 1:
            def band(end):
                w = c[end - 19:end + 1]; m = w.sum() / 20; return m, math.sqrt(((w - m) ** 2).sum() / 19)
            k = p['p1'] if p['p1'] > 0 else 2.5
            m1, s1 = band(n - 1); m0, s0 = band(n - 2)
            if c[-2] < m0 - k * s0 and c[-1] > m1 - k * s1 and green: side = 1
            elif c[-2] > m0 + k * s0 and c[-1] < m1 + k * s1 and red: side = -1
            if side: tpo = max(abs(m1 - c[-1]), 0.3 * atr)
        else:
            fa, sa = ema(c, 9 if v == 2 else 21), ema(c, 21 if v == 2 else 50)
            f, s = fa[-1], sa[-1]
            up = f > s and (v == 2 or c[-1] > s); dn = f < s and (v == 2 or c[-1] < s)
            if up and l[-1] <= f and c[-1] > f and green: side = 1
            elif dn and h[-1] >= f and c[-1] < f and red: side = -1
    elif name == 'ns_thrust':
        e50 = ema(c, 50)
        if v == 1:
            roc = c[-1] - c[n - 11]
            if roc > 2 * atr and green and c[-1] > e50[-1]: side = 1
            elif roc < -2 * atr and red and c[-1] < e50[-1]: side = -1
        else:
            r = rsi_series(c, 14); a, b = r[-2], r[-1]
            if not (fin(a) and fin(b)): return None
            if b > 60 and a <= 60 and c[-1] > e50[-1]: side = 1
            elif b < 40 and a >= 40 and c[-1] < e50[-1]: side = -1
    elif name == 'ns_asiasweep':
        r = asia_sweep(t, o, h, l, c, tf, atr, p['sl'])
        if r: side = r[0]; risk = min(max(r[1], 0.3 * atr), 5 * atr)
    elif name == 'ns_rsifade':
        r = rsi_series(c, max(2, int(p['p1'])))[-1]
        if not fin(r): return None
        if r < p['p2']: side = 1
        elif r > 100 - p['p2']: side = -1
    if side == 0: return None
    rk = risk if risk is not None else atr * p['sl']
    if not fin(rk): return None
    rk = max(rk, MIN_RISK)
    if rk > risk_cap(tf): return None
    tp = tpo if (tpo is not None and fin(tpo) and tpo > 0) else rk * (p['rr'] if p['rr'] > 0 else 1)
    return side, rk, tp

def main(D):
    swift = {}
    for r in csv.DictReader(open(f"{D}/swift_signals.csv")):
        swift[(r['pick'], int(r['variant']), int(r['tf']), int(float(r['open'])))] = (int(r['side']), float(r['risk']), float(r['tp']))
    configs = sorted({(k[0], k[1]) for k in swift} | {(n, v) for n in BASE for v in range({'ns_ema50100': 5, 'ns_stretch': 2, 'ns_engulf': 2, 'ns_srbounce': 2, 'ns_pullscalp': 3, 'ns_thrust': 2}.get(n, 1))})
    fails = 0; checked = 0
    for tf in [15, 30, 60]:
        rows = list(csv.DictReader(open(f"{D}/bars_{tf}.csv")))
        t = np.array([float(r['open']) for r in rows]); o = np.array([float(r['o']) for r in rows])
        h = np.array([float(r['h']) for r in rows]); l = np.array([float(r['l']) for r in rows]); c = np.array([float(r['c']) for r in rows])
        keys = [k for k in swift if k[2] == tf]
        first = min((k[3] for k in keys), default=None)
        end = t[-1] + 300
        start = max(300, int(np.searchsorted(t, end - 120 * 86400)))
        for name, v in configs:
            p = params(name, v)
            ref = {}
            for k in range(start, len(c)):
                W = (t[k - 299:k + 1], o[k - 299:k + 1], h[k - 299:k + 1], l[k - 299:k + 1], c[k - 299:k + 1])
                s = evaluate(name, p, W, tf)
                if s: ref[int(t[k])] = s
            sw = {k[3]: val for k, val in swift.items() if k[0] == name and k[1] == v and k[2] == tf}
            both = set(ref) & set(sw)
            miss = set(ref) ^ set(sw)
            bad = [x for x in both if ref[x][0] != sw[x][0] or abs(ref[x][1] - sw[x][1]) > 0.011 or abs(ref[x][2] - sw[x][2]) > 0.011]
            checked += len(both)
            status = "OK" if not miss and not bad else "DIFF"
            if status != "OK": fails += 1
            print(f"{name:14s} v{v} {tf:3d}M  swift {len(sw):4d}  ref {len(ref):4d}  only-one-side {len(miss):3d}  value diffs {len(bad):3d}  {status}")
    print(f"compared {checked} signals; {fails} configurations differ")
    sys.exit(1 if fails else 0)

if __name__ == '__main__':
    main(sys.argv[1])
