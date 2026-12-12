#!/usr/bin/env python3
"""Python reference for the EA's Level Bounce (tag G). Writes bars_<5|15|30|60>.csv and ref_<tf>_<trend>_<exit>.csv.
Rules = xauusd-backtest/sr-levels-2026-12-05 (sr_filter.merged_levels + sr_strategy.bounce_cands with tol $0.5 / pierce $2 /
wick 40%, finish(): halt, Dubai 11-21, H1/M30 block, cooldown, 60 min same-level lockout, structural 2R stop) with the app's
choices: 30 min cooldown on both timeframes, one shared cooldown when 5M and 15M both run (15M bar evaluated first),
fixed-$ mode has no stop-width skip. Usage: make_ref.py <xauusd_m1.csv> <outdir>"""
import os
CAPK=float(os.environ.get("CAPK","1"))
import sys, math, numpy as np, pandas as pd
from numpy.lib.stride_tricks import sliding_window_view as swv
src, out = sys.argv[1], sys.argv[2]
m1 = pd.read_csv(src, parse_dates=["time_utc"]); m1["time_utc"] = pd.to_datetime(m1["time_utc"], utc=True); m1 = m1.set_index("time_utc")
def bars(tf):
    d = m1.resample(f"{tf}min", label="left", closed="left").agg({"open": "first", "high": "max", "low": "min", "close": "last"}).dropna()
    return d
B = {tf: bars(tf) for tf in (5, 15, 30, 60)}
for tf, d in B.items():
    with open(f"{out}/bars_{tf}.csv", "w") as f:
        for t, r in zip(d.index, d.itertuples()): f.write(f"{int(t.timestamp())},{r.open},{r.high},{r.low},{r.close}\n")
T = {tf: (B[tf].index.as_unit("s").asi8 if hasattr(B[tf].index, "as_unit") else B[tf].index.asi8 // 10**9) for tf in B}
def pivots(tf, N=5):
    d = B[tf]; h, l = d.high.to_numpy(), d.low.to_numpy(); idx = T[tf]; cf, pt, pr = [], [], []
    for arr, hi in ((h, True), (l, False)):
        W = swv(arr, 2*N+1); c = W[:, N]; left, right = W[:, :N], W[:, N+1:]
        ok = ((c > left.max(1)) & (c >= right.max(1))) if hi else ((c < left.min(1)) & (c <= right.min(1)))
        p = np.nonzero(ok)[0] + N
        pt.append(idx[p]); pr.append(arr[p]); cf.append(idx[p+N] + tf*60)
    return np.concatenate(cf), np.concatenate(pt), np.concatenate(pr)
parts = [pivots(5), pivots(15)]
CF = np.concatenate([p[0] for p in parts]); PT = np.concatenate([p[1] for p in parts]); PR = np.concatenate([p[2] for p in parts])
o_ = np.argsort(CF, kind="stable"); CF, PT, PR = CF[o_], PT[o_], PR[o_]
def levels(t):
    lo = np.searchsorted(CF, t - 86400, "left"); hi = np.searchsorted(CF, t, "right")
    p = PR[lo:hi][PT[lo:hi] >= t - 86400]
    if len(p) == 0: return p
    p = np.sort(p); brk = np.nonzero(np.diff(p) > 1.5)[0] + 1
    return np.array([g.mean() for g in np.split(p, brk)])
def ema(x, n):
    k = 2.0/(n+1); o = np.empty(len(x)); o[0] = x[0]
    for i in range(1, len(x)): o[i] = x[i]*k + o[i-1]*(1-k)
    return o
c60, c30 = B[60].close.to_numpy(), B[30].close.to_numpy()
e50h, e200h, e50m, e200m = ema(c60, 50), ema(c60, 200), ema(c30, 50), ema(c30, 200)
H1 = np.where((e50h > e200h) & (c60 > e50h), 1, np.where((e50h < e200h) & (c60 < e50h), -1, 0))
M30 = np.where(e50m > e200m, 1, np.where(e50m < e200m, -1, 0))
def htf(t):
    i = np.searchsorted(T[60] + 3600, t, "right") - 1; j = np.searchsorted(T[30] + 1800, t, "right") - 1
    return (int(H1[i]) if i >= 0 else 0), (int(M30[j]) if j >= 0 else 0)
NY = "America/New_York"
def halt(t):
    x = pd.Timestamp(t, unit="s", tz="UTC").tz_convert(NY); wd, hr = x.weekday(), x.hour
    return wd == 5 or (wd == 4 and hr >= 17) or (wd == 6 and hr < 18) or hr == 17
def bar_side(L, o, h, l, c):
    if len(L) == 0 or not (h - l > 0): return 0, None
    rng = h - l
    if c > o:
        k = np.searchsorted(L, l, "left"); La = L[k] if k < len(L) else None; Lb = L[k-1] if k > 0 else None
        okA = La is not None and La - l <= 2.0 and c > La; okB = Lb is not None and l - Lb <= 0.5 and c > Lb
        pickA = okA and (not okB or (La - l) <= (l - Lb))
        if not (pickA or okB) or not ((min(o, c) - l) / rng >= 0.4): return 0, None
        return 1, (La if pickA else Lb)
    if c < o:
        k = np.searchsorted(L, h, "right"); Ha = L[k-1] if k > 0 else None; Hb = L[k] if k < len(L) else None
        okA = Ha is not None and h - Ha <= 2.0 and c < Ha; okB = Hb is not None and Hb - h <= 0.5 and c < Hb
        pickA = okA and (not okB or (h - Ha) <= (Hb - h))
        if not (pickA or okB) or not ((h - max(o, c)) / rng >= 0.4): return 0, None
        return -1, (Ha if pickA else Hb)
    return 0, None
# raw candidates (filters applied later per setting)
cands = []   # (close, tf, side, L, h, l, c)
t15close = dict(zip(T[15] + 900, range(len(T[15]))))
for i, t0 in enumerate(T[5]):
    now = int(t0) + 300; L = None
    for tf in (15, 5):
        if tf == 15:
            k = t15close.get(now)
            if k is None: continue
            d = B[15]
        else: k = i; d = B[5]
        o, h, l, c = d.open.iat[k], d.high.iat[k], d.low.iat[k], d.close.iat[k]
        if not (h - l > 0) or c == o: continue
        if L is None: L = levels(now)
        s, lv = bar_side(L, o, h, l, c)
        if s: cands.append((now, tf, s, lv, h, l, c))
print("raw candidates", len(cands))
for tfMode in (0, 5, 15):
    for trend in (1, 0):
        for ex in (0, 1):
            last = -1; rec = []; rows = []
            for now, tf, s, lv, h, l, c in cands:
                if tfMode and tf != tfMode: continue
                if halt(now): continue
                hr = pd.Timestamp(now, unit="s", tz="UTC").tz_convert("Asia/Dubai").hour
                if not (11 <= hr <= 21): continue
                if trend:
                    h1, m30 = htf(now)
                    if (s > 0 and (h1 < 0 or m30 < 0)) or (s < 0 and (h1 > 0 or m30 > 0)): continue
                if last >= 0 and now - last < 1800: continue
                if any(abs(lv - x) < 1.5 and now - tr < 3600 for tr, x in rec): continue
                risk = 0.0
                if ex == 0:
                    ext = min(lv, l) if s > 0 else max(lv, h)
                    risk = max((c - (ext - 2.0)) if s > 0 else ((ext + 2.0) - c), 2.0)
                    if risk > CAPK*max(6.0, 14.0*math.sqrt(tf/5.0)): continue
                rows.append((now, tf, s, lv, risk)); last = now; rec = [(tr, x) for tr, x in rec if now - tr < 3600] + [(now, lv)]
            with open(f"{out}/ref_{tfMode}_{trend}_{ex}.csv", "w") as f:
                for r in rows: f.write(f"{r[0]},{r[1]},{r[2]},{r[3]:.6f},{r[4]:.6f}\n")
            print(f"tf={tfMode or 'both'} trend={trend} exit={ex}: ref signals {len(rows)}")
