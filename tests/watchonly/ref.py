# Independent reference for the three MORNING setups (WatchOnly.swift): Morning Fade 3h, Tokyo 30-min follow, Stretch fade from 00:00,
# written from the spec (winrate-study/MORNING_0400_1100.md) in plain Python, on the M5 candles the Swift test dumped (m5.csv: UTC open time,
# o, h, l, c, spread $). H1 = UTC-epoch hour buckets of those M5 candles (closed ones only); M15 / M30 = epoch-aligned buckets of the M5 candles.
# Compares every trade of every setup on every timeframe (5 / 15 / 30 / 60) with swift_trades.csv: side, entry time, entry, SL, TP line, exit
# time, exit, reason. Prints the number of differences. No network, no broker, no ntfy.
import csv, sys, math
d = sys.argv[1]
M5 = [(int(r["t"]), float(r["o"]), float(r["h"]), float(r["l"]), float(r["c"]), float(r["sp"])) for r in csv.DictReader(open(d + "/m5.csv"))]
T = [x[0] for x in M5]
END_T = T[-1] + 300
TFS = [5, 15, 30, 60]

def dub(t): return t + 4 * 3600
def dday(t): return dub(t) // 86400
def dmin(t): return (dub(t) % 86400) // 60
def day_start(day): return day * 86400 - 4 * 3600

def bucket(sec):
    out = []; cur = None
    for t, o, h, l, c, sp in M5:
        b = t - t % sec
        if b != cur:
            if cur is not None and cur + sec <= END_T + 0.5: out.append(list(row))
            row = [b, o, h, l, c]; cur = b
        else:
            row[2] = max(row[2], h); row[3] = min(row[3], l); row[4] = c
    if cur is not None and cur + sec <= END_T + 0.5: out.append(list(row))
    return out
H1 = bucket(3600)
SB = {5: [[x[0], x[1], x[2], x[3], x[4]] for x in M5], 15: bucket(900), 30: bucket(1800), 60: H1}

def atr(rows, gap):
    out = []; a = None
    for i, r in enumerate(rows):
        hi, lo = r[2], r[3]
        if i == 0: a = hi - lo
        else:
            pc = rows[i - 1][4]
            tr = max(hi - lo, abs(hi - pc), abs(lo - pc))
            if gap is not None and r[0] - rows[i - 1][0] > gap: tr = hi - lo
            a = (1.0 / 14.0) * tr + (1 - 1.0 / 14.0) * a
        out.append(a)
    return out
a1 = atr(H1, None)
a5 = atr(SB[5], 1800)

def ema(x, span):
    al = 2.0 / (span + 1); o = [x[0]]
    for v in x[1:]: o.append(al * v + (1 - al) * o[-1])
    return o
c1 = [x[4] for x in H1]
eF, eS = ema(c1, 50), ema(c1, 200)

def r2(x):
    y = x * 100
    y = math.floor(y + 0.5) if y >= 0 else -math.floor(-y + 0.5)
    return y / 100.0

def first_idx_of(times, t):
    lo, hi = 0, len(times)
    while lo < hi:
        m = (lo + hi) // 2
        if times[m] < t: lo = m + 1
        else: hi = m
    return lo
def first_idx(t): return first_idx_of(T, t)
H1T = [x[0] for x in H1]
def h1_index(t): return first_idx_of(H1T, t - 3600 + 1) - 1

def sim(e, side, sl, endt):
    for j in range(e, len(M5)):
        t, o, h, l, c, sp = M5[j]
        if t >= endt: return (t, o if side > 0 else o + sp, "TIME")
        if (l <= sl) if side > 0 else (h + sp >= sl): return (t + 300, sl, "SL")
    return None

trades = []   # (setup, tf, side, entry_t, entry, sl, tp_line, exit_t, exit, reason)
class St: pass

def finish(name, tf, side, T0, dist, end_hint, hold, state):
    """Entry candle = first M5 at/after the signal candle's close; trade or (when still open) the open trade. Pending signals are not trades."""
    e = first_idx(T0)
    if e >= len(M5): return
    et = M5[e][0]
    if et - T0 > 600 or state.busy or et < state.last_exit or not dist > 0: return
    raw = M5[e][1]
    entry = raw + (M5[e][5] if side > 0 else 0)
    sl = r2(raw - side * dist); tp = r2(raw + side * 2.0 * dist)
    endt = min(et + hold * 60, end_hint) if hold > 0 else end_hint
    x = sim(e, side, sl, endt)
    if x is None:
        trades.append((name, tf, side, et, entry, sl, tp, None, None, "OPEN")); state.busy = True
    else:
        trades.append((name, tf, side, et, entry, sl, tp, x[0], x[1], x[2])); state.last_exit = x[0]

def fade(tf):
    sb = SB[tf]; sec = tf * 60
    a = atr(sb, 1800 if tf == 5 else None)
    c = [x[4] for x in sb]
    def cond(i):
        if i < 3 or not a[i] > 0: return 0
        dd = c[i] - c[i - 3]
        return (1 if dd > 0 else -1) if abs(dd) >= 1.5 * a[i] else 0
    st = St(); st.busy = False; st.last_exit = 0.0
    for i in range(18, len(sb)):
        T0 = sb[i][0] + sec
        dm = dmin(T0)
        if not (240 <= dm <= 420): continue
        mv = cond(i)
        if mv == 0 or cond(i - 1) != 0: continue
        e = first_idx(T0)
        dist = (2.0 * a5[e - 1] if e >= 15 else 0) if e < len(M5) else 2.0 * a5[-1]
        endt = T0 - dm * 60 + 450 * 60
        finish("fade", tf, -mv, T0, dist, endt, 0, st)

def tokyo(tf):
    sb = SB[tf]; sbT = [x[0] for x in sb]
    sig_min = ((270 + tf - 1) // tf) * tf
    st = St(); st.busy = False; st.last_exit = 0.0
    days = {}
    for k, r in enumerate(M5): days.setdefault(dday(r[0]), []).append(k)
    for day in sorted(days):
        ds = day_start(day); j = days[day][-1] + 1
        o4 = first_idx(ds + 240 * 60)
        sT = ds + (sig_min - tf) * 60
        si = first_idx_of(sbT, sT)
        T0 = ds + sig_min * 60
        if not (o4 < j and M5[o4][0] == ds + 240 * 60 and si < len(sb) and sb[si][0] == sT): continue
        hi = h1_index(T0 - 300)
        if hi < 0 or not a1[hi] > 0: continue
        mv = sb[si][4] - M5[o4][1]
        if abs(mv) >= 0.5 * a1[hi]:
            finish("tokyo", tf, 1 if mv > 0 else -1, T0, 5.0, ds + 660 * 60, 0, st)

def stretch(tf):
    sb = SB[tf]; sbT = [x[0] for x in sb]; sec = tf * 60
    st = St(); st.busy = False; st.last_exit = 0.0
    def trend(t):
        k = h1_index(t)
        if k < 200: return 0
        return 1 if eF[k] > eS[k] else (-1 if eF[k] < eS[k] else 0)
    days = {}
    for k, r in enumerate(M5): days.setdefault(dday(r[0]), []).append(k)
    for day in sorted(days):
        ds = day_start(day); j = days[day][-1] + 1
        b0 = first_idx(ds)
        if not (b0 < j and M5[b0][0] == ds): continue
        base = M5[b0][1]
        done = {1: False, -1: False}
        k = first_idx_of(sbT, ds + 270 * 60)
        while k < len(sb):
            T0 = sb[k][0] + sec
            dmT = int(round((T0 - ds) / 60))
            if dmT > 645: break
            hi = h1_index(T0 - 300)
            kk = k; k += 1
            if hi < 0 or not a1[hi] > 0: continue
            dd = sb[kk][4] - base
            if abs(dd) < 2.0 * a1[hi]: continue
            sg = 1 if dd > 0 else -1
            if done[sg]: continue
            done[sg] = True
            side = -sg
            if dmT < 420 or trend(T0) != side: continue
            e = first_idx(T0)
            dist = (3.0 * a5[e - 1] if e >= 15 else 0) if e < len(M5) else 3.0 * a5[-1]
            finish("stretch", tf, side, T0, dist, ds + 660 * 60, 60, st)
            break

for tf in TFS:
    fade(tf); tokyo(tf); stretch(tf)

sw = {}
for r in csv.DictReader(open(d + "/swift_trades.csv")):
    sw.setdefault((r["setup"], int(r["tf"])), []).append(r)
diffs = 0
def eq(a, b): return abs(float(a) - float(b)) < 1e-6
total = 0
for name in ("fade", "tokyo", "stretch"):
    for tf in TFS:
        py = sorted([t for t in trades if t[0] == name and t[1] == tf], key=lambda t: t[3])
        sx = sorted(sw.get((name, tf), []), key=lambda r: int(r["entryTime"]))
        total += len(py)
        if len(py) != len(sx):
            print("DIFF %s %dM: python %d trades, swift %d trades" % (name, tf, len(py), len(sx))); diffs += abs(len(py) - len(sx))
        for p, s in zip(py, sx):
            ok = (p[2] == int(s["side"]) and p[3] == int(s["entryTime"]) and eq(p[4], s["entry"]) and eq(p[5], s["sl"]) and eq(p[6], s["tp"]) and p[9] == s["reason"]
                  and (p[7] is None or (p[7] == int(s["exitTime"]) and eq(p[8], s["exit"]))))
            if not ok:
                diffs += 1
                if diffs < 10: print("DIFF", name, tf, p, dict(s))
        print("%-8s %2dM  python %4d trades | swift %4d trades" % (name, tf, len(py), len(sx)))
print("MORNING SETUPS PYTHON PARITY: %d differences over %d trades (3 setups x 4 timeframes)" % (diffs, total))
sys.exit(0 if diffs == 0 else 1)
