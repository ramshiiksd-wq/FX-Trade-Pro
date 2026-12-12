#!/usr/bin/env python3
"""Python reference for the v3.38 limit entry / breakeven paths, written after xauusd-backtest/small-trend-limit-2026-12-06
(limit_entry.try_fill / run_trade, bounce_limit.try_fill_b / exits_from_fill): M1 walk from the signal close, fill rules, missed-move cancel at the
original target, expiry at the close of bar i+N, NY-gold-halt M1 bars skipped.
Usage:
  limit_ref.py m1  <xauusd_m1.csv> <dir>                      -> <dir>/m1_path.csv (open epoch,o,h,l,c,halt)
  limit_ref.py G   <dir> <signals.csv> <out.csv> <exit 0|1>   Level Bounce limit results (signals = the EA core's own output)
  limit_ref.py E   <dir> <signals.csv> <out.csv> <tf> <atrMult> <bars>
  limit_ref.py B   <dir> <signals.csv> <out.csv> <tf> <atrMult> <bars> <limit 0|1> <be 0|1>"""
import sys, math, numpy as np, pandas as pd

def halt(close_idx):
    loc = close_idx.tz_convert("America/New_York"); wd = loc.weekday.to_numpy(); hr = loc.hour.to_numpy()
    return (wd == 5) | ((wd == 4) & (hr >= 17)) | ((wd == 6) & (hr < 18)) | (hr == 17)

def write_m1(src, d):
    m1 = pd.read_csv(src, parse_dates=["time_utc"]); m1["time_utc"] = pd.to_datetime(m1["time_utc"], utc=True); m1 = m1.set_index("time_utc")
    hz = halt(m1.index + pd.Timedelta(minutes=1))
    t = (m1.index.asi8 // 10**9) if m1.index.unit == "ns" else m1.index.as_unit("s").asi8
    with open(f"{d}/m1_path.csv", "w") as f:
        for i in range(len(m1)):
            r = m1.iloc[i]; f.write(f"{int(t[i])},{r.open},{r.high},{r.low},{r.close},{int(hz[i])}\n")

class M1:
    def __init__(self, d):
        a = np.loadtxt(f"{d}/m1_path.csv", delimiter=",")
        self.t = a[:, 0].astype(np.int64); self.o, self.h, self.l, self.c = a[:, 1], a[:, 2], a[:, 3], a[:, 4]; self.hz = a[:, 5] > 0
        self.n = len(self.t)

def bars(d, tf):
    a = np.loadtxt(f"{d}/bars_{tf}.csv", delimiter=","); return a[:, 0].astype(np.int64), a[:, 1], a[:, 2], a[:, 3], a[:, 4]

def walk(m, d, lim, cancel, start_t, exp_t):
    s = int(np.searchsorted(m.t, start_t, "left")); e = int(np.searchsorted(m.t, exp_t, "left"))
    if s >= m.n or e <= s: return "W", 0, 0.0, -1
    for j in range(s, min(e, m.n)):
        if m.hz[j]: continue
        o, h, l = m.o[j], m.h[j], m.l[j]
        if d > 0:
            if o <= lim: return "F", int(m.t[j]), float(o), j
            if o >= cancel or h >= cancel: return "C", int(m.t[j]), 0.0, j
            if l <= lim: return "F", int(m.t[j]), float(lim), j
        else:
            if o >= lim: return "F", int(m.t[j]), float(o), j
            if o <= cancel or l <= cancel: return "C", int(m.t[j]), 0.0, j
            if h >= lim: return "F", int(m.t[j]), float(lim), j
    return "X", 0, 0.0, -1

def trade(m, j0, mid, d, e, sl, tp, be, trig, buf, max_bars):
    cur, armed = sl, False
    if mid and ((m.l[j0] <= cur) if d > 0 else (m.h[j0] >= cur)): return "S", (cur - e) * d
    k0 = j0 + 1 if mid else j0; end = min(j0 + max_bars, m.n)
    for k in range(k0, end):
        if m.hz[k]: continue
        o, h, l = m.o[k], m.h[k], m.l[k]
        if (o <= cur) if d > 0 else (o >= cur): return ("B" if armed else "S"), (o - e) * d
        if (l <= cur) if d > 0 else (h >= cur): return ("B" if armed else "S"), (cur - e) * d
        if (h >= tp) if d > 0 else (l <= tp): return "T", (tp - e) * d
        if be and not armed:
            profit = (h - e) if d > 0 else (e - l)
            if profit >= trig: cur = e + d * buf; armed = True
    return "E", (m.c[end - 1] - e) * d

def main():
    mode = sys.argv[1]
    if mode == "m1": write_m1(sys.argv[2], sys.argv[3]); return
    d, sig, out = sys.argv[2], sys.argv[3], sys.argv[4]; m = M1(d); rows = []
    if mode == "G":
        ex = int(sys.argv[5]); B = {tf: bars(d, tf) for tf in (5, 15)}
        for ln in open(sig):
            now, tf, side, level, risk = ln.split(","); now, tf, side, level, risk = int(now), int(tf), int(side), float(level), float(risk)
            bt, bo, bh, bl, bc = B[tf]; k = int(np.searchsorted(bt, now - tf * 60)); assert bt[k] == now - tf * 60
            close = bc[k]; lim = level + side * 0.0; st, fT, fPx, sl, tp, cancel = "P", 0, 0.0, 0.0, 0.0, 0.0
            if (close - lim) * side > 0:
                if ex == 0:
                    ext = min(level, bl[k]) if side > 0 else max(level, bh[k])
                    lr = (lim - (ext - 2.0)) if side > 0 else ((ext + 2.0) - lim); lr = max(lr, 2.0)
                    ok = lr <= max(6.0, 14.0 * math.sqrt(tf / 5.0)); lsl, ltp, ctp = lr, 2.0 * lr, 2.0 * risk
                else: ok, lsl, ltp, ctp = True, 4.0, 6.0, 6.0
                cancel = close + side * ctp
                if not ok: st = "V"
                else:
                    st, fT, fPx, _ = walk(m, side, lim, cancel, now, now + 4 * tf * 60)
                    if st == "F": sl, tp = lim - side * lsl, lim + side * ltp
            rows.append(f"{now},{tf},{side},{st},{fT},{fPx:.6f},{sl:.6f},{tp:.6f},{cancel:.6f},{lim:.6f}")
    else:
        tf = int(sys.argv[5]); mult = float(sys.argv[6]); nb = int(sys.argv[7]); use_limit = int(sys.argv[8]) if mode == "B" else 1; be = int(sys.argv[9]) if mode == "B" else 0
        bt, bo, bh, bl, bc = bars(d, tf)
        for ln in open(sig):
            t0, side, atr, risk = ln.split(","); t0, side, atr, risk = int(t0), int(side), float(atr), float(risk)
            k = int(np.searchsorted(bt, t0)); assert bt[k] == t0
            close = bc[k]; now = t0 + tf * 60; lim = close - side * mult * atr; cancel = close + side * 2.0 * risk
            st, fT, fPx, j, sl, tp = "P", 0, 0.0, -1, 0.0, 0.0
            if use_limit:
                if (close - lim) * side > 0:
                    st, fT, fPx, j = walk(m, side, lim, cancel, now, now + nb * tf * 60)
                    if st == "F": sl, tp = fPx - side * risk, fPx + side * 2.0 * risk
            else:
                j = int(np.searchsorted(m.t, now, "left")); st = "F" if j < m.n else "W"; fT = int(m.t[j]) if j < m.n else 0; fPx = close
                sl, tp = close - side * risk, close + side * 2.0 * risk
            if mode == "E": rows.append(f"{t0},{side},{st},{fT},{fPx:.6f},{sl:.6f},{tp:.6f},{cancel:.6f},{lim:.6f}"); continue
            if st != "F": rows.append(f"{t0},{side},{st},0,0.000000"); continue
            mid = bool(use_limit) and fPx != m.o[j]
            why, pnl = trade(m, j, mid, side, fPx, sl, tp, bool(be), risk, 0.3, 12 * 60)
            rows.append(f"{t0},{side},F,{why},{pnl:.6f}")
    open(out, "w").write("\n".join(rows) + "\n")
main()
