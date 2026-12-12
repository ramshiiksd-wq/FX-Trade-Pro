"""Each strategy returns a Series: +1 buy, -1 sell, 0 none (decided on bar close)."""
import numpy as np, pandas as pd
from .indicators import ema, rsi, atr

def _trend(df): return np.sign(ema(df.close, 50) - ema(df.close, 200))

def scalping(df):
    e9, e21, r = ema(df.close, 9), ema(df.close, 21), rsi(df.close, 7)
    up = (e9 > e21) & (e9.shift() <= e21.shift()) & (r > 50)
    dn = (e9 < e21) & (e9.shift() >= e21.shift()) & (r < 50)
    return up.astype(int) - dn.astype(int)

def normal(df):
    t, r = _trend(df), rsi(df.close, 14)
    up = (t > 0) & (r.shift() < 45) & (r >= 45)
    dn = (t < 0) & (r.shift() > 55) & (r <= 55)
    return up.astype(int) - dn.astype(int)

def sniper(df):  # trend + deep pullback to EMA50 + rejection candle
    t, e50 = _trend(df), ema(df.close, 50)
    up = (t > 0) & (df.low <= e50) & (df.close > e50) & (df.close > df.open)
    dn = (t < 0) & (df.high >= e50) & (df.close < e50) & (df.close < df.open)
    return up.astype(int) - dn.astype(int)

def spike(df):  # momentum candle >2x ATR with volume-like range expansion
    a = atr(df); body = df.close - df.open
    up = (body > 2 * a.shift()) & (df.close > df.high.shift())
    dn = (body < -2 * a.shift()) & (df.close < df.low.shift())
    return up.astype(int) - dn.astype(int)

def liquidity(df, n=20):  # sweep of recent high/low then close back inside
    hi, lo = df.high.rolling(n).max().shift(), df.low.rolling(n).min().shift()
    up = (df.low < lo) & (df.close > lo)       # swept lows -> buy
    dn = (df.high > hi) & (df.close < hi)      # swept highs -> sell
    return up.astype(int) - dn.astype(int)

STRATEGIES = dict(scalping=scalping, normal=normal, sniper=sniper, spike=spike, liquidity=liquidity)
