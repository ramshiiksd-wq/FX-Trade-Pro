"""Strategy definitions. Each builder returns a spec dict with arrays aligned to bars:
sig (+1 buy / -1 sell / 0) decided on bar close, sl/tp/trail as $ distances."""
import numpy as np
from engine import TF_MIN


def _dir(long_c, short_c):
    s = np.zeros(len(long_c), np.int8)
    s[long_c] = 1
    s[short_c & ~long_c] = -1
    return s


def green(D): return D.c > D.o
def red(D): return D.c < D.o
def prev(x, k=1):
    y = np.roll(x, k)
    if y.dtype == bool: y[:k] = False
    else: y[:k] = np.nan
    return y


# 1 ---------------- Scalping
def scalp_ema_pullback(D, tp_m, sl_m):
    e21, e50, a = D.ema(21), D.ema(50), D.atr()
    up = (e21 > e50) & (D.c > e50); dn = (e21 < e50) & (D.c < e50)
    L = up & (D.l <= e21) & (D.c > e21) & green(D)
    S = dn & (D.h >= e21) & (D.c < e21) & red(D)
    return dict(sig=_dir(L, S), sl=sl_m * a, tp=tp_m * a, max_hold=30)


def scalp_bb_reversal(D, k, sl_m):
    m, sd, a = D.sma(20), D.std(20), D.atr()
    lo, hi = m - k * sd, m + k * sd
    L = (prev(D.c) < prev(lo)) & (D.c > lo) & green(D)
    S = (prev(D.c) > prev(hi)) & (D.c < hi) & red(D)
    tp = np.abs(m - D.c)
    tp = np.where(tp < 0.3 * a, 0.3 * a, tp)
    return dict(sig=_dir(L, S), sl=sl_m * a, tp=tp, max_hold=30)


# 2 ---------------- Small trend
def small_trend(D, fast, slow, trail_m):
    f, s, a = D.ema(fast), D.ema(slow), D.atr()
    L = (f > s) & (prev(f) <= prev(s)); S = (f < s) & (prev(f) >= prev(s))
    return dict(sig=_dir(L, S), sl=trail_m * a, trail=trail_m * a, exit_opp=1)


# 3 ---------------- $30-$50 trend move
def move_30_50(D, n_break, tp_usd, sl_usd):
    e50, e200 = D.ema(50), D.ema(200)
    up = (e50 > e200) & (D.c > e50); dn = (e50 < e200) & (D.c < e50)
    L = up & (D.c > D.hh(n_break)); S = dn & (D.c < D.ll(n_break))
    hold = int(5 * 24 * 60 / TF_MIN[D.tf])    # give it up to 5 days
    return dict(sig=_dir(L, S), sl=float(sl_usd), tp=float(tp_usd), max_hold=hold)


# 4 ---------------- Gambling scalp at support / resistance
def gamble_sr(D, mode, k, r):
    lsh, psh, lsl, psl, _, _ = D.swings(k)
    a = D.atr()
    if mode == 'bounce':
        L = (D.l <= lsl + 0.1 * a) & (D.c > lsl) & green(D)
        S = (D.h >= lsh - 0.1 * a) & (D.c < lsh) & red(D)
        sl = np.where(L, D.c - (lsl - 0.25 * a), np.where(S, (lsh + 0.25 * a) - D.c, np.nan))
    else:  # breakout
        L = (D.c > lsh) & (prev(D.c) <= prev(lsh))
        S = (D.c < lsl) & (prev(D.c) >= prev(lsl))
        sl = 1.0 * a
    sl = np.maximum(sl, 0.3 * a)
    return dict(sig=_dir(L, S), sl=sl, tp=r * sl, max_hold=40)


# 5 ---------------- Candle patterns
def candle(D, pat, trend, r):
    o, h, l, c, a = D.o, D.h, D.l, D.c, D.atr()
    body = np.abs(c - o); rng = h - l
    po, pc = prev(o), prev(c)
    if pat == 'engulfing':
        L = (pc < po) & (c > o) & (o <= pc) & (c >= po) & (body > np.abs(pc - po))
        S = (pc > po) & (c < o) & (o >= pc) & (c <= po) & (body > np.abs(pc - po))
    elif pat == 'pinbar':
        lw = np.minimum(o, c) - l; uw = h - np.maximum(o, c)
        L = (lw >= 2 * body) & (lw >= 0.6 * rng) & (rng > 0.5 * a)
        S = (uw >= 2 * body) & (uw >= 0.6 * rng) & (rng > 0.5 * a)
    else:  # inside bar breakout
        ph, pl, pph, ppl = prev(h), prev(l), prev(h, 2), prev(l, 2)
        inside = (ph < pph) & (pl > ppl)
        L = inside & (c > ph); S = inside & (c < pl)
    if trend:
        e50 = D.ema(50)
        L = L & (c > e50); S = S & (c < e50)
    sl = np.where(L, c - l + 0.1 * a, np.where(S, h - c + 0.1 * a, np.nan))
    sl = np.maximum(sl, 0.3 * a)
    return dict(sig=_dir(L, S), sl=sl, tp=r * sl, max_hold=40)


# 6 ---------------- Higher-Low buy / Lower-High sell (market structure)
def structure(D, k, need_hh, r):
    lsh, psh, lsl, psl, new_sh, new_sl = D.swings(k)
    a = D.atr()
    L = new_sl & (lsl > psl); S = new_sh & (lsh < psh)
    if need_hh:
        L = L & (lsh > psh); S = S & (lsl < psl)
    sl = np.where(L, D.c - lsl + 0.2 * a, np.where(S, lsh - D.c + 0.2 * a, np.nan))
    sl = np.clip(sl, 0.3 * a, 4 * a)
    return dict(sig=_dir(L, S), sl=sl, tp=r * sl, max_hold=int(3 * 24 * 60 / TF_MIN[D.tf]))


# 7 ---------------- Momentum
def momentum(D, kind, sl_m, r):
    a, e50 = D.atr(), D.ema(50)
    if kind == 'rsi':
        x = D.rsi(14)
        L = (x > 60) & (prev(x) <= 60) & (D.c > e50)
        S = (x < 40) & (prev(x) >= 40) & (D.c < e50)
    else:  # rate of change burst: 10-bar move bigger than 2 ATR, closing strong
        roc = D.c - prev(D.c, 10)
        L = (roc > 2 * a) & green(D) & (D.c > e50)
        S = (roc < -2 * a) & red(D) & (D.c < e50)
    return dict(sig=_dir(L, S), sl=sl_m * a, tp=r * sl_m * a, max_hold=100)


# 8 ---------------- EMA 9
def ema9(D, mode, p1, p2):
    e9, e21, a = D.ema(9), D.ema(21), D.atr()
    if mode == 'cross':     # p1 = trail ATR mult, p2 = trend filter on/off
        L = (D.c > e9) & (prev(D.c) <= prev(e9)) & (e9 > prev(e9))
        S = (D.c < e9) & (prev(D.c) >= prev(e9)) & (e9 < prev(e9))
        if p2:
            e50 = D.ema(50); L = L & (D.c > e50); S = S & (D.c < e50)
        return dict(sig=_dir(L, S), sl=p1 * a, trail=p1 * a, exit_opp=1)
    # pullback to EMA9 inside a 9>21 trend: p1 = SL ATR mult, p2 = reward:risk
    L = (e9 > e21) & (D.l <= e9) & (D.c > e9) & green(D)
    S = (e9 < e21) & (D.h >= e9) & (D.c < e9) & red(D)
    return dict(sig=_dir(L, S), sl=p1 * a, tp=p2 * p1 * a, max_hold=50)


# 9 ---------------- Stretch (price stretched far from EMA20 -> snap back)
def stretch(D, s, sl_m, tp_mode):
    e20, a = D.ema(20), D.atr()
    z = (D.c - e20) / a
    L = (z < -s) & green(D); S = (z > s) & red(D)
    dist = np.abs(D.c - e20)
    tp = dist if tp_mode == 'mean' else 0.5 * dist
    return dict(sig=_dir(L, S), sl=sl_m * a, tp=np.maximum(tp, 0.3 * a), max_hold=20)


G = lambda **kw: [dict(zip(kw, v)) for v in __import__('itertools').product(*kw.values())]

FAMILIES = [
    ('Scalping', 'EMA21 pullback scalp', scalp_ema_pullback,
     G(tp_m=[0.5, 0.75, 1.0, 1.5], sl_m=[0.5, 1.0, 1.5]), ['M1', 'M5', 'M15', 'M30']),
    ('Scalping', 'Bollinger snap-back scalp', scalp_bb_reversal,
     G(k=[2.0, 2.5], sl_m=[0.75, 1.0, 1.5]), ['M1', 'M5', 'M15', 'M30']),
    ('Small trend', 'EMA cross + ATR trailing stop', small_trend,
     [dict(fast=f, slow=sl, trail_m=t) for f, sl in [(9, 21), (9, 50), (20, 50)] for t in [1.5, 2.0, 3.0]],
     ['M5', 'M15', 'M30', 'H1']),
    ('$30-$50 move', 'Trend breakout, fixed $ target', move_30_50,
     G(n_break=[20, 50], tp_usd=[30, 40, 50], sl_usd=[15, 20, 30]), ['M15', 'M30', 'H1', 'H4']),
    ('Gambling S/R scalp', 'Support/resistance bounce', lambda D, k, r: gamble_sr(D, 'bounce', k, r),
     G(k=[3, 5, 10], r=[1.0, 1.5, 2.0]), ['M1', 'M5', 'M15']),
    ('Gambling S/R scalp', 'Support/resistance breakout', lambda D, k, r: gamble_sr(D, 'breakout', k, r),
     G(k=[3, 5, 10], r=[1.0, 1.5, 2.0]), ['M1', 'M5', 'M15']),
    ('Candle', 'Engulfing', lambda D, trend, r: candle(D, 'engulfing', trend, r),
     G(trend=[0, 1], r=[1.0, 1.5, 2.0]), ['M1', 'M5', 'M15', 'M30']),
    ('Candle', 'Pin bar', lambda D, trend, r: candle(D, 'pinbar', trend, r),
     G(trend=[0, 1], r=[1.0, 1.5, 2.0]), ['M1', 'M5', 'M15', 'M30']),
    ('Candle', 'Inside-bar breakout', lambda D, trend, r: candle(D, 'inside', trend, r),
     G(trend=[0, 1], r=[1.0, 1.5, 2.0]), ['M1', 'M5', 'M15', 'M30']),
    ('High-Low / Low-High', 'Higher-low buy, lower-high sell', structure,
     G(k=[2, 3, 5], need_hh=[0, 1], r=[1.0, 1.5, 2.0, 3.0]), ['M5', 'M15', 'M30', 'H1']),
    ('Momentum', 'RSI 60/40 thrust', lambda D, sl_m, r: momentum(D, 'rsi', sl_m, r),
     G(sl_m=[1.0, 1.5, 2.0], r=[1.0, 1.5, 2.5]), ['M5', 'M15', 'M30', 'H1']),
    ('Momentum', '10-bar burst > 2 ATR', lambda D, sl_m, r: momentum(D, 'roc', sl_m, r),
     G(sl_m=[1.0, 1.5, 2.0], r=[1.0, 1.5, 2.5]), ['M5', 'M15', 'M30', 'H1']),
    ('EMA9', 'Close crosses EMA9 + trail', lambda D, trail_m, filt: ema9(D, 'cross', trail_m, filt),
     G(trail_m=[1.0, 1.5, 2.5], filt=[0, 1]), ['M5', 'M15', 'M30', 'H1']),
    ('EMA9', 'Pullback to EMA9 in trend', lambda D, sl_m, r: ema9(D, 'pullback', sl_m, r),
     G(sl_m=[0.75, 1.0, 1.5], r=[1.0, 1.5, 2.0]), ['M5', 'M15', 'M30', 'H1']),
    ('Stretch', 'Stretched from EMA20, snap back', stretch,
     G(s=[2.0, 2.5, 3.0, 3.5], sl_m=[1.0, 1.5, 2.0], tp_mode=['mean', 'half']), ['M5', 'M15', 'M30', 'H1']),
]


# 10 ---------------- Order blocks (buy-side / sell-side)
def order_block(D, k, trend, r, valid=100, impulse=1.5):
    """Bullish OB: the last bearish candle (within 5 bars) before a strong bullish candle
    (body > impulse x ATR) that closes above the last confirmed swing high (break of structure).
    Buy when price later trades back into the OB zone and closes above its low. Mirror for sells.
    Each OB is used once and dies after `valid` bars or a close beyond it."""
    o, h, l, c, a = D.o, D.h, D.l, D.c, D.atr()
    lsh, psh, lsl, psl, _, _ = D.swings(k)
    e50 = D.ema(50)
    n = D.n
    sig = np.zeros(n, np.int8); sl = np.full(n, np.nan)
    bull = None; bear = None   # (zone_lo, zone_hi, born)
    body = np.abs(c - o)
    for i in range(6, n):
        # retest of existing zones first (zone must be older than this bar)
        if bull is not None:
            lo, hi, born = bull
            if i - born > valid or c[i] < lo: bull = None
            elif i > born and l[i] <= hi and c[i] > lo and (not trend or c[i] > e50[i]):
                sig[i] = 1; sl[i] = c[i] - lo + 0.2 * a[i]; bull = None
        if bear is not None and sig[i] == 0:
            lo, hi, born = bear
            if i - born > valid or c[i] > hi: bear = None
            elif i > born and h[i] >= lo and c[i] < hi and (not trend or c[i] < e50[i]):
                sig[i] = -1; sl[i] = hi - c[i] + 0.2 * a[i]; bear = None
        # new zones
        if c[i] > o[i] and body[i] > impulse * a[i] and c[i] > lsh[i - 1]:
            for j in range(i - 1, i - 6, -1):
                if c[j] < o[j]: bull = (l[j], h[j], i); break
        if c[i] < o[i] and body[i] > impulse * a[i] and c[i] < lsl[i - 1]:
            for j in range(i - 1, i - 6, -1):
                if c[j] > o[j]: bear = (l[j], h[j], i); break
    sl = np.clip(sl, 0.3 * a, 5 * a)
    return dict(sig=sig, sl=sl, tp=r * sl, max_hold=int(2 * 24 * 60 / TF_MIN[D.tf]))

FAMILIES.append(('Order block', 'Buy-side / sell-side OB retest', order_block,
                 G(k=[3, 5], trend=[0, 1], r=[1.5, 2.0, 3.0]), ['M5', 'M15', 'M30', 'H1']))
