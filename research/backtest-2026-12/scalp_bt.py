import ctypes, numpy as np, pandas as pd, itertools, json, sys
lib = ctypes.CDLL('./libscalp.so')
d_ = np.ctypeslib.ndpointer(dtype=np.float64, flags='C'); i_ = np.ctypeslib.ndpointer(dtype=np.int32, flags='C'); b_ = np.ctypeslib.ndpointer(dtype=np.int8, flags='C')
lib.scalp.argtypes = [ctypes.c_int, d_, d_, d_, d_, d_, d_, d_, d_, ctypes.c_double, ctypes.c_double, ctypes.c_double, ctypes.c_double,
                      ctypes.c_int, ctypes.c_int, ctypes.c_int, i_, i_, b_, d_, ctypes.c_int]
PATH = sys.argv[1] if len(sys.argv) > 1 else 'M1'
d = pd.read_pickle(f'data/{PATH}.pkl').reset_index(drop=True)
base_min = 1 if PATH == 'M1' else 5
O, H, L, C = [d[c].values.astype(np.float64).copy() for c in ['open', 'high', 'low', 'close']]
SP = (d.spread.values * 0.01).astype(np.float64).copy()
n = len(d); T = d.dt.values

def levels_for(rule, k=2, navg=24):
    """Per base bar: nearest unbroken confirmed swing high above / low below the previous close, and the level TF's avg range."""
    g = d.set_index('dt').resample(rule, label='left', closed='left').agg({'high': 'max', 'low': 'min', 'open': 'first', 'close': 'last'}).dropna()
    gh, gl = g.high.values, g.low.values
    # confirmation time of a pivot at j = close of bar j+k = open of bar j+k+1
    opens = g.index.values
    step = pd.Timedelta(rule).to_timedelta64()
    piv = []
    for j in range(k, len(g) - k):
        w = slice(j - k, j + k + 1)
        conf = opens[j + k] + step
        if gh[j] >= gh[w].max(): piv.append((conf, 1, gh[j]))
        if gl[j] <= gl[w].min(): piv.append((conf, -1, gl[j]))
    piv.sort(key=lambda x: x[0])
    rng = pd.Series(gh - gl, index=g.index).rolling(navg).mean()
    rng_known = pd.Series(rng.values, index=g.index + step)        # known once the bar closed
    R = pd.Series(rng_known).reindex(pd.DatetimeIndex(T), method='ffill').values
    buy = np.full(n, np.nan); sell = np.full(n, np.nan)
    highs, lows = [], []
    p = 0
    for i in range(1, n):
        t = T[i]
        while p < len(piv) and piv[p][0] <= t:
            _, s, v = piv[p]
            (highs if s > 0 else lows).append(v); p += 1
        # remove broken levels (traded through on the previous bar)
        ph, pl = H[i - 1], L[i - 1]
        if highs: highs = [v for v in highs if v > ph][-60:]
        if lows: lows = [v for v in lows if v < pl][-60:]
        pc = C[i - 1]
        above = [v for v in highs if v > pc]; below = [v for v in lows if v < pc]
        if above: buy[i] = min(above)
        if below: sell[i] = max(below)
    return buy, sell, R

def mix(*ls):
    b = np.fmin.reduce([x[0] for x in ls]); s = np.fmax.reduce([x[1] for x in ls])
    return b, s, ls[1][2]       # range of the middle (1H) timeframe

def run(buy, sell, R, a, b, c, maxhold, start, end, minsl=0.5):
    mt = n
    ei = np.zeros(mt, np.int32); xi = np.zeros(mt, np.int32); dr = np.zeros(mt, np.int8); pn = np.zeros(mt)
    nt = lib.scalp(n, O, H, L, C, SP, buy, sell, R, a, b, c, minsl, maxhold, start, end, ei, xi, dr, pn, mt)
    return ei[:nt], xi[:nt], dr[:nt], pn[:nt]

def stats(pn, days):
    if len(pn) == 0: return dict(n=0, win=0, pf=float('nan'), net=0, dd=0, perday=0)
    eq = np.cumsum(pn); dd = np.max(np.maximum.accumulate(np.r_[0, eq]) - np.r_[0, eq])
    g, l = pn[pn > 0].sum(), -pn[pn < 0].sum()
    return dict(n=len(pn), win=(pn > 0).mean() * 100, pf=g / l if l > 0 else float('inf'), net=eq[-1], dd=dd, perday=len(pn) / max(days, 1))

def gate(pn, N, pf_min):
    """Self-check: a trade is taken for real only if the last N virtual trades before it had PF >= pf_min."""
    out = []
    for k in range(len(pn)):
        if k < N: continue
        w = pn[k - N:k]; g, l = w[w > 0].sum(), -w[w < 0].sum()
        if (g / l if l > 0 else 9) >= pf_min: out.append(pn[k])
    return np.array(out)

if __name__ == '__main__':
    split = int(n * 0.7)
    days_tr = (T[split] - T[0]) / np.timedelta64(1, 'D'); days_te = (T[-1] - T[split]) / np.timedelta64(1, 'D')
    tfs = {'5M': '5min', '15M': '15min', '30M': '30min', '1H': '1h', '4H': '4h', 'D': '1D'}
    if PATH != 'M1': tfs = {k: v for k, v in tfs.items() if k in ('30M', '1H', '4H', 'D')}
    LV = {k: levels_for(v, navg=20 if k == 'D' else 24) for k, v in tfs.items()}
    if PATH == 'M1': LV['Mixed'] = mix(LV['15M'], LV['1H'], LV['4H'])
    grid = list(itertools.product([0.02, 0.05, 0.10], [0.05, 0.10, 0.20], [0.05, 0.10, 0.20], [60 // base_min if base_min == 1 else 12, 240 // base_min]))
    rows = []
    for name, (buy, sell, R) in LV.items():
        res = []
        for a, b, c, mh in grid:
            tr = run(buy, sell, R, a, b, c, mh, 1, split)[3]; te = run(buy, sell, R, a, b, c, mh, split, n)[3]
            s1, s2 = stats(tr, days_tr), stats(te, days_te)
            t1 = tr.mean() / tr.std() * np.sqrt(len(tr)) if len(tr) > 30 and tr.std() > 0 else -99
            res.append((t1, (a, b, c, mh), s1, s2, tr, te))
        best = max(res, key=lambda x: x[0])
        prof = np.mean([r[3]['net'] > 0 for r in res]) * 100
        g_te = gate(np.r_[best[4], best[5]], 200 if len(best[4]) > 400 else 50, 1.5)[-len(best[5]):] if len(best[4]) > 60 else np.array([])
        sg = stats(g_te, days_te)
        a, b, c, mh = best[1]
        Rmed = np.nanmedian(R[split:])
        print(f"{name:5s} R~${Rmed:5.1f} best entry {a}R sl {b}R trail {c}R hold {mh*base_min}m | TRAIN n={best[2]['n']:5d} pf={best[2]['pf']:.2f} net=${best[2]['net']:7.0f} "
              f"| TEST n={best[3]['n']:5d} ({best[3]['perday']:.1f}/day) win={best[3]['win']:.0f}% pf={best[3]['pf']:.2f} net=${best[3]['net']:6.0f} dd=${best[3]['dd']:5.0f} "
              f"| grid green {prof:3.0f}% | with self-check: n={sg['n']} pf={sg['pf']:.2f} net=${sg['net']:.0f}")
        rows.append(dict(level=name, path=PATH, entry=a, sl=b, trail=c, hold_min=mh * base_min, R_median=round(Rmed, 2),
                         **{f'train_{k}': v for k, v in best[2].items()}, **{f'test_{k}': v for k, v in best[3].items()},
                         grid_test_green_pct=prof, gate_test_n=sg['n'], gate_test_pf=sg['pf'], gate_test_net=sg['net']))
    pd.DataFrame(rows).to_csv(f'scalp_results_{PATH}.csv', index=False)
