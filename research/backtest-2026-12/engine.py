import ctypes, numpy as np, pandas as pd, itertools, os

_lib = ctypes.CDLL(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'libsim.so'))
_d = np.ctypeslib.ndpointer(dtype=np.float64, flags='C')
_i = np.ctypeslib.ndpointer(dtype=np.int32, flags='C')
_b = np.ctypeslib.ndpointer(dtype=np.int8, flags='C')
_lib.simulate.argtypes = [ctypes.c_int, _d, _d, _d, _d, _d, _b, _d, _d, _d,
                          ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_double,
                          _i, _i, _b, _d, ctypes.c_int]
_lib.simulate.restype = ctypes.c_int

TF_MIN = {'M1': 1, 'M5': 5, 'M15': 15, 'M30': 30, 'H1': 60, 'H4': 240}


class Data:
    def __init__(self, tf):
        d = pd.read_pickle(f'./data/{tf}.pkl')
        self.tf = tf
        self.dt = d.dt.values
        self.o = d.open.values.astype(np.float64).copy()
        self.h = d.high.values.astype(np.float64).copy()
        self.l = d.low.values.astype(np.float64).copy()
        self.c = d.close.values.astype(np.float64).copy()
        self.spr = (d.spread.values * 0.01).astype(np.float64).copy()   # points -> $
        self.n = len(d)
        self.split = int(self.n * 0.7)
        self._cache = {}
        s = pd.Series(self.c)
        self.cs = s

    # --- indicators (all causal: value at i uses bars <= i) ---
    def ema(self, p):
        k = ('ema', p)
        if k not in self._cache:
            self._cache[k] = self.cs.ewm(span=p, adjust=False).mean().values
        return self._cache[k]

    def atr(self, p=14):
        k = ('atr', p)
        if k not in self._cache:
            pc = np.r_[self.c[0], self.c[:-1]]
            tr = np.maximum(self.h - self.l, np.maximum(abs(self.h - pc), abs(self.l - pc)))
            self._cache[k] = pd.Series(tr).ewm(alpha=1 / p, adjust=False).mean().values
        return self._cache[k]

    def rsi(self, p=14):
        k = ('rsi', p)
        if k not in self._cache:
            dd = np.diff(self.c, prepend=self.c[0])
            up = pd.Series(np.clip(dd, 0, None)).ewm(alpha=1 / p, adjust=False).mean()
            dn = pd.Series(np.clip(-dd, 0, None)).ewm(alpha=1 / p, adjust=False).mean()
            self._cache[k] = (100 - 100 / (1 + up / dn.replace(0, np.nan))).fillna(50).values
        return self._cache[k]

    def sma(self, p):
        k = ('sma', p)
        if k not in self._cache:
            self._cache[k] = self.cs.rolling(p).mean().values
        return self._cache[k]

    def std(self, p):
        k = ('std', p)
        if k not in self._cache:
            self._cache[k] = self.cs.rolling(p).std().values
        return self._cache[k]

    def hh(self, p):  # highest high of previous p bars (excluding current)
        k = ('hh', p)
        if k not in self._cache:
            self._cache[k] = pd.Series(self.h).rolling(p).max().shift(1).values
        return self._cache[k]

    def ll(self, p):
        k = ('ll', p)
        if k not in self._cache:
            self._cache[k] = pd.Series(self.l).rolling(p).min().shift(1).values
        return self._cache[k]

    def swings(self, k):
        """Fractal swings with k bars each side. A swing at bar j is only known at bar j+k.
        Returns arrays (at each bar i, causal): last_sh, prev_sh, last_sl, prev_sl,
        new_sh (bool: a swing high got confirmed at i), new_sl."""
        key = ('sw', k)
        if key in self._cache:
            return self._cache[key]
        n = self.n
        hs = pd.Series(self.h); ls = pd.Series(self.l)
        w = 2 * k + 1
        is_sh = (hs.rolling(w, center=True).max() == hs).values
        is_sl = (ls.rolling(w, center=True).min() == ls).values
        new_sh = np.zeros(n, bool); new_sl = np.zeros(n, bool)
        val_sh = np.full(n, np.nan); val_sl = np.full(n, np.nan)
        idx = np.where(is_sh)[0]; idx = idx[idx + k < n]
        new_sh[idx + k] = True; val_sh[idx + k] = self.h[idx]
        idx = np.where(is_sl)[0]; idx = idx[idx + k < n]
        new_sl[idx + k] = True; val_sl[idx + k] = self.l[idx]

        def last_prev(vals, new):
            last = pd.Series(vals).ffill().values
            # previous swing value: shift the sequence of confirmed values by one event
            ev = np.where(new)[0]
            prev = np.full(n, np.nan)
            if len(ev) > 1:
                pv = np.full(n, np.nan)
                pv[ev[1:]] = vals[ev[:-1]]
                prev = pd.Series(pv).ffill().values
            return last, prev
        lsh, psh = last_prev(val_sh, new_sh)
        lsl, psl = last_prev(val_sl, new_sl)
        r = (lsh, psh, lsl, psl, new_sh, new_sl)
        self._cache[key] = r
        return r


def run(D, spec, start, end):
    n = D.n
    sig = np.ascontiguousarray(np.nan_to_num(spec['sig']).astype(np.int8))
    full = lambda x: np.ascontiguousarray(np.broadcast_to(np.nan_to_num(np.asarray(x, dtype=np.float64), nan=0.0), (n,)).astype(np.float64))
    sl = full(spec['sl']); tp = full(spec.get('tp', 0.0)); tr = full(spec.get('trail', 0.0))
    maxtr = n // 2 + 10
    ei = np.zeros(maxtr, np.int32); xi = np.zeros(maxtr, np.int32)
    dr = np.zeros(maxtr, np.int8); pn = np.zeros(maxtr, np.float64)
    nt = _lib.simulate(n, D.o, D.h, D.l, D.c, D.spr, sig, sl, tp, tr,
                       int(spec.get('max_hold', 10 ** 9)), int(spec.get('exit_opp', 0)),
                       int(start), int(end), float(spec.get('be_r', 0.0)), ei, xi, dr, pn, maxtr)
    return ei[:nt].copy(), xi[:nt].copy(), dr[:nt].copy(), pn[:nt].copy()


def metrics(D, ei, xi, pn, start, end):
    nt = len(pn)
    days = (D.dt[min(end, D.n - 1)] - D.dt[start]) / np.timedelta64(1, 'D')
    if nt == 0:
        return dict(trades=0, win=np.nan, pf=np.nan, net=0.0, avg=np.nan, maxdd=0.0, tstat=np.nan,
                    per_day=0.0, avg_bars=np.nan, avgwin=np.nan, avgloss=np.nan)
    eq = np.cumsum(pn)
    dd = np.max(np.maximum.accumulate(np.r_[0, eq]) - np.r_[0, eq])
    g = pn[pn > 0].sum(); lo = -pn[pn < 0].sum()
    sd = pn.std(ddof=1) if nt > 1 else np.nan
    return dict(trades=nt, win=(pn > 0).mean() * 100, pf=(g / lo if lo > 0 else np.inf),
                net=eq[-1], avg=pn.mean(), maxdd=dd,
                tstat=(pn.mean() / sd * np.sqrt(nt) if sd and sd > 0 else np.nan),
                per_day=nt / max(days, 1), avg_bars=float(np.mean(xi - ei + 1)),
                avgwin=pn[pn > 0].mean() if (pn > 0).any() else 0.0,
                avgloss=pn[pn < 0].mean() if (pn < 0).any() else 0.0)
