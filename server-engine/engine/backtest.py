import numpy as np, pandas as pd
from .config import MODES, SYMBOLS, SESSION_START_MIN, SESSION_END_MIN, CRYPTO_PREFIXES
from .indicators import atr
from .strategies import STRATEGIES

_TF_RULE = {"1min": "1min", "5min": "5min", "15min": "15min", "1h": "1h", "4h": "4h", "1D": "1D"}

def load_csv(path):
    df = pd.read_csv(path)
    if "time" not in df.columns and "time_utc" in df.columns:
        df = df.rename(columns={"time_utc": "time"})
    df["time"] = pd.to_datetime(df["time"])
    return df.set_index("time").sort_index()[["open", "high", "low", "close"]]

def resample(df, tf):
    if tf == "1min":
        return df
    rule = _TF_RULE.get(tf, tf)
    agg = dict(open="first", high="max", low="min", close="last")
    try:
        return df.resample(rule).agg(agg).dropna()
    except ValueError:
        alt = {"1h": "1H", "4h": "4H", "1D": "1D"}.get(rule, rule)
        return df.resample(alt).agg(agg).dropna()

def _is_crypto(symbol):
    u = str(symbol).upper()
    return any(p in u for p in CRYPTO_PREFIXES)

def in_session_index(ts, symbol):
    """True if ts (UTC-naive or tz-aware) is inside the Dubai session for this symbol."""
    if _is_crypto(symbol):
        return True
    t = pd.Timestamp(ts)
    if t.tzinfo is None:
        t = t.tz_localize("UTC")
    dubai = t.tz_convert("Asia/Dubai")
    minutes = dubai.hour * 60 + dubai.minute
    return SESSION_START_MIN <= minutes <= SESSION_END_MIN

def run(df, mode, symbol, risk_pct=1.0, session_filter=True):
    """Entry next bar open; SL/TP as ATR multiples; SL checked first (conservative)."""
    sig, a = STRATEGIES[mode](df), atr(df)
    m, spread = MODES[mode], SYMBOLS[symbol]["spread"]
    o, h, l = df.open.values, df.high.values, df.low.values
    sg, av = sig.values, a.values
    idx = df.index
    trades, i, n = [], 0, len(df)
    while i < n - 2:
        s = sg[i]
        if s == 0 or np.isnan(av[i]):
            i += 1
            continue
        if session_filter and not in_session_index(idx[i + 1], symbol):
            i += 1
            continue
        entry = o[i+1] + s * spread / 2
        sl_d, tp_d = m["sl"] * av[i], m["tp"] * av[i]
        sl, tp = entry - s * sl_d, entry + s * tp_d
        r, j = None, i + 1
        while j < n:
            hit_sl = l[j] <= sl if s > 0 else h[j] >= sl
            hit_tp = h[j] >= tp if s > 0 else l[j] <= tp
            if hit_sl: r = -1.0; break
            if hit_tp: r = tp_d / sl_d; break
            j += 1
        if r is None: break
        trades.append(r - (spread / sl_d))   # R-multiples net of spread
        i = j + 1                            # one position at a time
    return trades

def stats(trades):
    if not trades: return dict(trades=0, win=0, pf=0, exp_R=0, max_dd_R=0, net_R=0)
    t = np.array(trades); eq = t.cumsum()
    gp, gl = t[t > 0].sum(), -t[t < 0].sum()
    return dict(trades=len(t), win=round((t > 0).mean() * 100, 1),
                pf=round(gp / gl, 2) if gl else 99.0, exp_R=round(t.mean(), 3),
                max_dd_R=round((np.maximum.accumulate(eq) - eq).max(), 1), net_R=round(eq[-1], 1))

def sweep(df_1m, symbol, tfs, min_trades=30, session_filter=True):
    rows = []
    for tf in tfs:
        d = resample(df_1m, tf)
        for mode in MODES:
            s = stats(run(d, mode, symbol, session_filter=session_filter))
            rows.append(dict(symbol=symbol, tf=tf, mode=mode, **s))
    out = pd.DataFrame(rows)
    out["reliable"] = out.trades >= min_trades
    return out.sort_values(["reliable", "exp_R"], ascending=False)
