#!/usr/bin/env python3
"""Resample the HistData/Dukascopy XAUUSD M1 sample to 5/15/30M and write bars_<tf>.csv + ref_<tf>.csv
(reference Donchian20 signals, same formula as the backtest harness signals_donchian)."""
import sys, numpy as np, pandas as pd
src = sys.argv[1]; out = sys.argv[2]
m1 = pd.read_csv(src, parse_dates=["time_utc"]); m1["time_utc"] = pd.to_datetime(m1["time_utc"], utc=True)
m1 = m1.set_index("time_utc")
def wilder_atr(h, l, c, p=14):
    n = len(c); tr = np.empty(n); tr[0] = h[0]-l[0]
    for i in range(1, n): tr[i] = max(h[i]-l[i], abs(h[i]-c[i-1]), abs(l[i]-c[i-1]))
    a = np.full(n, np.nan)
    if n <= p: return a
    a[p] = tr[1:p+1].mean()
    for i in range(p+1, n): a[i] = (a[i-1]*(p-1)+tr[i])/p
    return a
def halt(close_idx):
    loc = close_idx.tz_convert("America/New_York"); wd = loc.weekday.to_numpy(); hr = loc.hour.to_numpy()
    return (wd == 5) | ((wd == 4) & (hr >= 17)) | ((wd == 6) & (hr < 18)) | (hr == 17)
for tf in (5, 15, 30):
    d = m1.resample(f"{tf}min", label="left", closed="left").agg(
        {"open": "first", "high": "max", "low": "min", "close": "last"}).dropna()
    d.index.name = "t"
    h, l, c = d.high.to_numpy(), d.low.to_numpy(), d.close.to_numpy()
    atr = wilder_atr(h, l, c); hz = halt(d.index + pd.Timedelta(minutes=tf))
    rows = []
    for i in range(21, len(d)):
        if hz[i] or not np.isfinite(atr[i]) or atr[i] <= 0: continue
        hi, lo = h[i-20:i].max(), l[i-20:i].min()
        side = 1 if c[i] > hi else (-1 if c[i] < lo else 0)
        if side: rows.append((int(d.index[i].timestamp()), side, atr[i]))
    with open(f"{out}/bars_{tf}.csv", "w") as f:
        for t, r in zip(d.index, d.itertuples()): f.write(f"{int(t.timestamp())},{r.open},{r.high},{r.low},{r.close}\n")
    with open(f"{out}/ref_{tf}.csv", "w") as f:
        for r in rows: f.write(f"{r[0]},{r[1]},{r[2]:.6f}\n")
    print(tf, "bars", len(d), "ref signals", len(rows))
