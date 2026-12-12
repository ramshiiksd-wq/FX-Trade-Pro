"""Python mirror of the Swift rules exactly as the app evaluates them: only the last 300 closed bars are visible,
EMAs are seeded at the first bar of that window (GoldMath.emaSeries), ATR is Wilder seeded with an SMA (SmallTrend.atrSeries)."""
import numpy as np, pandas as pd, sys
sys.path.insert(0, '.')
from engine import Data, run, metrics
W = 300
def wema(x, p, W=W):
    k = 2 / (p + 1); m = np.arange(W - 1)
    w = np.r_[k * (1 - k) ** m, (1 - k) ** (W - 1)]       # weights for x[i], x[i-1], ..., x[i-W+1]
    out = np.convolve(x, w)[:len(x)]
    out[:W - 1] = np.nan
    return out
def atr_wilder(D, p=14):
    pc = np.r_[D.c[0], D.c[:-1]]
    tr = np.maximum(D.h - D.l, np.maximum(abs(D.h - pc), abs(D.l - pc))); tr[0] = D.h[0] - D.l[0]
    a = np.full(D.n, np.nan); v = tr[1:p + 1].mean(); a[p] = v
    for i in range(p + 1, D.n): v = (v * (p - 1) + tr[i]) / p; a[i] = v
    return a
def swings_window(D, k):
    # pivot confirmation is identical inside any window that contains j-k..j+k, so the global series is exact
    return D.swings(k)
def res(D, spec, name):
    out = {}
    for part, (a, b) in {'train': (0, D.split), 'test': (D.split, D.n)}.items():
        ei, xi, dr, pn = run(D, spec, a, b); m = metrics(D, ei, xi, pn, a, b)
        out[part] = f"n={m['trades']} pf={m['pf']:.2f} net={m['net']:.0f}"
    print(f"{name:40s} {D.tf:4s} TRAIN {out['train']:28s} TEST {out['test']}")

def trend_move(D, N, tp, sl, win=True):
    e50 = wema(D.c, 50) if win else D.ema(50); e200 = wema(D.c, 200) if win else D.ema(200)
    hh = D.hh(N); ll = D.ll(N)
    L = (e50 > e200) & (D.c > e50) & (D.c > hh); S = (e50 < e200) & (D.c < e50) & (D.c < ll)
    sig = np.where(L, 1, np.where(S, -1, 0)).astype(np.int8)
    return dict(sig=sig, sl=float(sl), tp=float(tp), max_hold=int(24 * 60 / {'M15':15,'M30':30,'H1':60,'H4':240}[D.tf]))  # app: 24 h setup expiry
for tf, (N, tp, sl) in {'M15': (50, 40, 20), 'M30': (50, 40, 20), 'H1': (50, 40, 20), 'H4': (50, 40, 20)}.items():
    D = Data(tf)
    res(D, trend_move(D, N, tp, sl, win=False), 'trend move full-history EMA, 24h hold')
    res(D, trend_move(D, N, tp, sl, win=True), 'trend move 300-bar EMA (app), 24h hold')
