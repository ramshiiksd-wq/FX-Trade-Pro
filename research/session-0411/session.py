"""Dubai 04:00-11:00 session backtest: every family from strategies.py plus liquidity-sweep setups.
Entries only when the entry bar opens between 04:00 and 11:00 Dubai. Two exit modes:
  hold  = normal SL / TP / trailing / max hold (trade may run past 11:00)
  flat  = same, but closed at the close of the bar that ends at or after 11:00 Dubai.
XM server time = New York + 7 h (gold reopens 01:00 server all year), so Dubai = server + 1 h (US summer) or + 2 h (winter).
Settings picked on the first 70% by t-stat (>= 30 trades), reported on the unseen last 30%."""
import ctypes, os, json, sys, numpy as np, pandas as pd
from engine import Data, metrics, TF_MIN
from strategies import FAMILIES, G, _dir, green, red

lib = ctypes.CDLL(os.path.abspath('libsim2.so'))
_d = np.ctypeslib.ndpointer(dtype=np.float64, flags='C'); _i = np.ctypeslib.ndpointer(dtype=np.int32, flags='C')
_b = np.ctypeslib.ndpointer(dtype=np.int8, flags='C')
lib.simulate2.argtypes = [ctypes.c_int, _d, _d, _d, _d, _d, _b, _d, _d, _d, ctypes.c_int, ctypes.c_int, ctypes.c_int,
                          ctypes.c_int, ctypes.c_double, _b, _i, _i, _b, _d, ctypes.c_int]
lib.simulate2.restype = ctypes.c_int
SLIP = 0.30
H0, H1 = 4, 11


def dubai(dt):
    ny = (pd.DatetimeIndex(dt) - pd.Timedelta(hours=7)).tz_localize('America/New_York', ambiguous=False,
                                                                      nonexistent='shift_forward')
    return ny.tz_convert('Asia/Dubai').tz_localize(None)


def session_arrays(D):
    tf = pd.Timedelta(minutes=TF_MIN[D.tf])
    start = dubai(D.dt)                     # bar open, Dubai
    end = start + tf                        # bar close, Dubai
    mins = lambda t: t.hour * 60 + t.minute
    so, eo = mins(start), mins(end)
    # signal on bar i -> entry at open of bar i+1 (= close of bar i, normally)
    entry_ok = (eo >= H0 * 60) & (eo < H1 * 60)
    # flat at close of bar j when that close is at/after 11:00 (and the bar opened before 11:00), or bar is outside the window
    flat = ~((so >= H0 * 60) & (so < H1 * 60) & (eo <= H1 * 60) & (eo > H0 * 60)) | (eo >= H1 * 60)
    return np.asarray(entry_ok), np.ascontiguousarray(np.asarray(flat).astype(np.int8)), start


def run2(D, spec, start, end, flat):
    n = D.n
    sig = np.ascontiguousarray(np.nan_to_num(spec['sig']).astype(np.int8))
    full = lambda x: np.ascontiguousarray(np.broadcast_to(np.nan_to_num(np.asarray(x, dtype=np.float64), nan=0.0), (n,)).astype(np.float64))
    sl = full(spec['sl']); tp = full(spec.get('tp', 0.0)); tr = full(spec.get('trail', 0.0))
    m = n // 2 + 10
    ei = np.zeros(m, np.int32); xi = np.zeros(m, np.int32); dr = np.zeros(m, np.int8); pn = np.zeros(m, np.float64)
    nt = lib.simulate2(n, D.o, D.h, D.l, D.c, D.spr, sig, sl, tp, tr, int(spec.get('max_hold', 10 ** 9)),
                       int(spec.get('exit_opp', 0)), int(start), int(end), float(spec.get('be_r', 0.0)), flat, ei, xi, dr, pn, m)
    return ei[:nt].copy(), xi[:nt].copy(), dr[:nt].copy(), pn[:nt].copy()


# ---------------- liquidity sweeps
def sweep_swing(D, k, trend, r):
    """Wick takes out the last confirmed swing high, candle closes back below it (red) -> SELL. Mirror at swing lows.
    Stop beyond the sweep wick + 0.1 ATR, target r x stop. Each swing is swept once."""
    lsh, psh, lsl, psl, _, _ = D.swings(k)
    a, e50, e200 = D.atr(), D.ema(50), D.ema(200)
    ph, pl = np.r_[np.nan, lsh[:-1]], np.r_[np.nan, lsl[:-1]]          # level known before this bar
    S = (D.h > ph) & (D.c < ph) & red(D)
    L = (D.l < pl) & (D.c > pl) & green(D)
    # only the first sweep of each level
    S &= ~np.r_[False, (S[:-1]) & (ph[1:] == ph[:-1])]
    L &= ~np.r_[False, (L[:-1]) & (pl[1:] == pl[:-1])]
    if trend:
        S &= e50 < e200; L &= e50 > e200
    sl = np.where(S, D.h - D.c, np.where(L, D.c - D.l, np.nan)) + 0.1 * a
    sl = np.clip(sl, 0.3 * a, 5 * a)
    return dict(sig=_dir(L, S), sl=sl, tp=r * sl, max_hold=int(24 * 60 / TF_MIN[D.tf]))


def sweep_level(D, kind, r):
    """kind 'pd'  : previous day high / low (server day = New York day, the real daily candle)
       kind 'asia': today's range from the gold open (01:00 server) until the 04:00 Dubai start.
    A wick beyond the level with the close back inside -> trade back into the range. Once per level per day."""
    n = D.n
    day = pd.DatetimeIndex(D.dt).normalize()
    a = D.atr()
    _, _, dstart = session_arrays(D)
    dmins = dstart.hour * 60 + dstart.minute
    hi_lv = np.full(n, np.nan); lo_lv = np.full(n, np.nan)
    df = pd.DataFrame({'day': day, 'h': D.h, 'l': D.l})
    if kind == 'pd':
        dh = df.groupby('day').h.max(); dl = df.groupby('day').l.min()
        prev_h = dh.shift(1); prev_l = dl.shift(1)
        hi_lv = prev_h.reindex(day).values; lo_lv = prev_l.reindex(day).values
    else:
        pre = np.asarray(dmins < H0 * 60) & np.asarray(dmins >= 0)
        # bars of the server day before 04:00 Dubai
        # bars of the server day before 04:00 Dubai (server hour < 12 so the late-evening bars of the same server day,
        # which are 00:00-02:00 Dubai of the NEXT Dubai day, are never used: no look-ahead)
        df['pre'] = pre & (np.asarray(dstart.hour) < H0) & (pd.DatetimeIndex(D.dt).hour < 12)
        ah = df[df.pre].groupby('day').h.max(); al = df[df.pre].groupby('day').l.min()
        hi_lv = ah.reindex(day).values; lo_lv = al.reindex(day).values
        # only usable once the range is complete
        hi_lv = np.where(np.asarray(dstart.hour) >= H0, hi_lv, np.nan); lo_lv = np.where(np.asarray(dstart.hour) >= H0, lo_lv, np.nan)
    S = (D.h > hi_lv) & (D.c < hi_lv) & red(D)
    L = (D.l < lo_lv) & (D.c > lo_lv) & green(D)
    # once per day each side
    dS = pd.Series(S).groupby(day).cumsum().values; dL = pd.Series(L).groupby(day).cumsum().values
    S &= dS == 1; L &= dL == 1
    sl = np.where(S, D.h - D.c, np.where(L, D.c - D.l, np.nan)) + 0.1 * a
    sl = np.clip(sl, 0.3 * a, 5 * a)
    return dict(sig=_dir(L, S), sl=sl, tp=r * sl, max_hold=int(24 * 60 / TF_MIN[D.tf]))


FAM = [f for f in FAMILIES]
FAM += [
    ('Sweep', 'Swing high/low sweep + reclaim', sweep_swing, G(k=[3, 5], trend=[0, 1], r=[1.0, 1.5, 2.0, 3.0]),
     ['M1', 'M5', 'M15', 'M30']),
    ('Sweep', 'Previous-day high/low sweep', lambda D, r: sweep_level(D, 'pd', r), G(r=[1.0, 1.5, 2.0, 3.0]),
     ['M1', 'M5', 'M15', 'M30']),
    ('Sweep', 'Early-Asia range sweep (open to 04:00)', lambda D, r: sweep_level(D, 'asia', r), G(r=[1.0, 1.5, 2.0, 3.0]),
     ['M1', 'M5', 'M15', 'M30']),
]


def pf(p):
    g = p[p > 0].sum(); lo = -p[p < 0].sum()
    return float(g / lo) if lo > 0 else (float('inf') if g > 0 else float('nan'))


datas = {tf: Data(tf) for tf in ['M1', 'M5', 'M15', 'M30', 'H1']}
sess = {tf: session_arrays(D) for tf, D in datas.items()}
NOFLAT = {tf: np.zeros(D.n, np.int8) for tf, D in datas.items()}
rows = []
for fam, var, fn, grid, tfs in FAM:
    for tf in tfs:
        if tf not in datas: continue
        D = datas[tf]; entry_ok, flat, _ = sess[tf]
        for mode in ('hold', 'flat'):
            fl = flat if mode == 'flat' else NOFLAT[tf]
            cand = []
            for p in grid:
                spec = dict(fn(D, **p))
                spec['sig'] = np.where(entry_ok, np.nan_to_num(spec['sig']), 0).astype(np.int8)
                ei, xi, dr, pn = run2(D, spec, 0, D.n - 1, fl)
                te = ei >= D.split
                trm = metrics(D, ei[~te], xi[~te], pn[~te], 0, D.split)
                tem = metrics(D, ei[te], xi[te], pn[te], D.split, D.n - 1)
                yrs = pd.DatetimeIndex(D.dt[ei]).year
                cand.append(dict(p=p, trm=trm, tem=tem, pslip=pf(pn[te] - SLIP),
                                 yp=sum(pn[yrs == y].sum() > 0 for y in set(yrs)), yn=len(set(yrs))))
            gp = 100 * np.mean([c['tem']['net'] > 0 for c in cand])
            ok = [c for c in cand if c['trm']['trades'] >= 30 and np.isfinite(c['trm']['tstat'])]
            b = max(ok or cand, key=lambda c: np.nan_to_num(c['trm']['tstat'], nan=-99))
            tr, t = b['trm'], b['tem']
            if t['pf'] >= 1.2 and t['trades'] >= 100 and gp >= 75 and b['pslip'] > 1.1 and tr['pf'] >= 1.1 and b['yp'] >= b['yn'] - 1: g = 'A'
            elif t['pf'] >= 1.08 and gp >= 50 and b['pslip'] > 1.0 and t['trades'] >= 50 and tr['pf'] >= 0.95: g = 'B'
            elif t['pf'] >= 0.97 and t['trades'] >= 30: g = 'C'
            else: g = 'D'
            rows.append(dict(family=fam, variant=var, tf=tf, mode=mode, grade=g, params=json.dumps(b['p']),
                             train_n=tr['trades'], train_pf=tr['pf'], test_n=t['trades'], test_win=t['win'], test_pf=t['pf'],
                             test_pf_slip=b['pslip'], test_net=t['net'], test_dd=t['maxdd'], per_day=t['per_day'],
                             grid_prof=gp, years=f"{b['yp']}/{b['yn']}", test_from=str(D.dt[D.split])[:10]))
        print(fam, var, tf, 'done', file=sys.stderr, flush=True)

R = pd.DataFrame(rows)
R.to_csv('out/session_0411.csv', index=False)
pd.set_option('display.width', 260); pd.set_option('display.max_columns', 30); pd.set_option('display.max_colwidth', 40)
print(R.sort_values(['grade', 'test_pf'], ascending=[True, False]).round(2).to_string(index=False))
