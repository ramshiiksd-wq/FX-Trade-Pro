#!/usr/bin/env python3
# Updated for app 3.2.30: stop = 3 x ATR(14) (was 2) capped at 28 x sqrt(tf/5) (was 14). Entry logic and the 11:00-21:59 Dubai session are unchanged.
"""Offline reference for Sources/SmallTrend.swift. Writes bars_5/15.csv and ref_<tf>.csv (RAW signals: before the 1H/30M filter and the cooldown).
Same rules as xauusd-backtest/small-trend-2026-12-04/standalone.py (EMA20/50 on 5M and 15M agree, ADX>=25 + DI, 10-bar swing break,
Dubai 11-21 session, NY gold pause skipped; stop = clamp(2*ATR, 4.5, 14*sqrt(tf/5)))."""
import sys, math, numpy as np, pandas as pd
src, out = sys.argv[1], sys.argv[2]
m1 = pd.read_csv(src, parse_dates=["time_utc"]); m1["time_utc"] = pd.to_datetime(m1["time_utc"], utc=True); m1 = m1.set_index("time_utc")
def bars(tf):
    d = m1.resample(f"{tf}min", label="left", closed="left").agg({"open": "first", "high": "max", "low": "min", "close": "last"}).dropna()
    d.index.name = "t"; return d
def ema(x, p):
    k = 2.0/(p+1); o = np.empty(len(x)); o[0] = x[0]
    for i in range(1, len(x)): o[i] = x[i]*k + o[i-1]*(1-k)
    return o
def atr14(h, l, c, p=14):
    n = len(c); tr = np.empty(n); tr[0] = h[0]-l[0]
    for i in range(1, n): tr[i] = max(h[i]-l[i], abs(h[i]-c[i-1]), abs(l[i]-c[i-1]))
    a = np.full(n, np.nan); a[p] = tr[1:p+1].mean()
    for i in range(p+1, n): a[i] = (a[i-1]*(p-1)+tr[i])/p
    return a
def adx14(h, l, c, p=14):
    n = len(c); adx = np.full(n, np.nan); plus = np.full(n, np.nan); minus = np.full(n, np.nan)
    tr = np.zeros(n); pdm = np.zeros(n); mdm = np.zeros(n)
    for i in range(1, n):
        up = h[i]-h[i-1]; dn = l[i-1]-l[i]
        pdm[i] = up if (up > dn and up > 0) else 0.0
        mdm[i] = dn if (dn > up and dn > 0) else 0.0
        tr[i] = max(h[i]-l[i], abs(h[i]-c[i-1]), abs(l[i]-c[i-1]))
    sT, sP, sM = tr[1:p+1].sum(), pdm[1:p+1].sum(), mdm[1:p+1].sum(); dxs = []
    def push(i):
        if sT <= 0: dxs.append(0.0); return
        pd_, md_ = 100*sP/sT, 100*sM/sT; plus[i] = pd_; minus[i] = md_
        s = pd_+md_; dxs.append(100*abs(pd_-md_)/s if s > 0 else 0.0)
    push(p)
    for i in range(p+1, n):
        sT = sT - sT/p + tr[i]; sP = sP - sP/p + pdm[i]; sM = sM - sM/p + mdm[i]; push(i)
    a = sum(dxs[:p])/p; adx[2*p-1] = a
    for k in range(p, len(dxs)):
        a = (a*(p-1)+dxs[k])/p; adx[p+k] = a
    return adx, plus, minus
def halt(close_idx):
    loc = close_idx.tz_convert("America/New_York"); wd = loc.weekday.to_numpy(); hr = loc.hour.to_numpy()
    return (wd == 5) | ((wd == 4) & (hr >= 17)) | ((wd == 6) & (hr < 18)) | (hr == 17)
def bias(d, mins, base, base_min):
    c = d.close.to_numpy(); a, b = ema(c, 20), ema(c, 50)
    bi = np.where((a > b) & (c > a), 1.0, np.where((a < b) & (c < a), -1.0, 0.0))
    avail = (d.index + pd.Timedelta(minutes=mins)); bc = base.index + pd.Timedelta(minutes=base_min)
    pos = avail.searchsorted(bc, side="right") - 1; o = np.full(len(base), np.nan); ok = pos >= 0; o[ok] = bi[pos[ok]]; return o
b5d, b15d = bars(5), bars(15)
for tf in (5, 15):
    d = b5d if tf == 5 else b15d
    h, l, c = d.high.to_numpy(), d.low.to_numpy(), d.close.to_numpy()
    atr = atr14(h, l, c); adx, pl, mi = adx14(h, l, c)
    s5 = bias(b5d, 5, d, tf); s15 = bias(b15d, 15, d, tf)
    hz = halt(d.index + pd.Timedelta(minutes=tf)); hour = (d.index + pd.Timedelta(minutes=tf)).tz_convert("Asia/Dubai").hour.to_numpy()
    cap = 28.0*math.sqrt(tf/5.0)   # 3.2.30: the app doubled the stop cap (5M $28, 15M $48.5); was 14
    rows = []
    for i in range(210, len(d)):
        if hz[i] or not np.isfinite(adx[i]) or not np.isfinite(atr[i]) or atr[i] <= 0: continue
        if not (11 <= hour[i] <= 21): continue
        a5 = int(s5[i]) if np.isfinite(s5[i]) else 0; a15 = int(s15[i]) if np.isfinite(s15[i]) else 0
        if a5 == 0 or a5 != a15: continue
        dd = a5
        if adx[i] < 25 or not ((pl[i] > mi[i]) if dd > 0 else (mi[i] > pl[i])): continue
        brk = (c[i] > h[i-10:i].max()) if dd > 0 else (c[i] < l[i-10:i].min())
        if not brk: continue
        rows.append((int(d.index[i].timestamp()), dd, atr[i], min(max(atr[i]*3.0, 4.5), cap)))
    with open(f"{out}/bars_{tf}.csv", "w") as f:
        for t, r in zip(d.index, d.itertuples()): f.write(f"{int(t.timestamp())},{r.open},{r.high},{r.low},{r.close}\n")
    with open(f"{out}/ref_{tf}.csv", "w") as f:
        for r in rows: f.write(f"{r[0]},{r[1]},{r[2]:.6f},{r[3]:.6f}\n")
    print(tf, "bars", len(d), "ref raw signals", len(rows))
