# Independent reference for Gold strategy R: a line-by-line port of the EA (PairsEma / PairsRsi / PairsAtr / PairsMacd / PairsAdx /
# PairsConsensusSignal / PairsDonchianSignal / PairsH1Bias) in plain Python, on the H1 bars the Swift test dumped. H4 is built here
# from H1 with zoneinfo (New York + 7 h). Compares the signal list with swift_signals.csv. No network.
import csv, math, sys
from datetime import datetime, timezone
from zoneinfo import ZoneInfo
d = sys.argv[1]
NY = ZoneInfo("America/New_York")
h1 = [(int(r["t"]), float(r["o"]), float(r["h"]), float(r["l"]), float(r["c"])) for r in csv.DictReader(open(d + "/h1.csv"))]

def h4_from(h1):
    out = []; cur = None
    for t, o, h, l, c in h1:
        off = NY.utcoffset(datetime.fromtimestamp(t, timezone.utc).replace(tzinfo=None)).total_seconds() + 7 * 3600
        key = int(math.floor((t + off) / 14400) * 14400 - off)
        if key != cur:
            out.append([key, o, h, l, c]); cur = key
        else:
            b = out[-1]; b[2] = max(b[2], h); b[3] = min(b[3], l); b[4] = c
    return [tuple(b) for b in out]

def ema(src, p):
    a = 2.0 / (p + 1.0); out = [0.0] * len(src)
    if not src: return out
    out[0] = src[0]
    for i in range(1, len(src)): out[i] = a * src[i] + (1 - a) * out[i - 1]
    return out
def rsi(c, p):
    out = [0.0] * len(c); al = 1.0 / p; up = dn = 0.0
    if c[1] > c[0]: up = c[1] - c[0]
    else: dn = c[0] - c[1]
    for i in range(1, len(c)):
        dd = c[i] - c[i - 1]
        up = al * (dd if dd > 0 else 0) + (1 - al) * up
        dn = al * (-dd if dd < 0 else 0) + (1 - al) * dn
        out[i] = (100 if up > 0 else 50) if dn <= 0 else 100 - 100 / (1 + up / dn)
    return out
def trv(r, i): return max(r[i][2] - r[i][3], abs(r[i][2] - r[i - 1][4]), abs(r[i][3] - r[i - 1][4]))
def atr(r, p):
    out = [0.0] * len(r); al = 1.0 / p; a = trv(r, 1); out[1] = a
    for i in range(2, len(r)): a = al * trv(r, i) + (1 - al) * a; out[i] = a
    return out
def adx(r, p):
    n = len(r); A = [0.0] * n; P = [0.0] * n; M = [0.0] * n
    tr = [0.0] * n; pdm = [0.0] * n; mdm = [0.0] * n
    for i in range(1, n):
        u = r[i][2] - r[i - 1][2]; dn = r[i - 1][3] - r[i][3]
        pdm[i] = u if (u > dn and u > 0) else 0
        mdm[i] = dn if (dn > u and dn > 0) else 0
        tr[i] = trv(r, i)
    s = sum(tr[1:p + 1]); ps = sum(pdm[1:p + 1]); ms = sum(mdm[1:p + 1])
    if s > 0: P[p] = 100 * ps / s; M[p] = 100 * ms / s
    dxs = 0.0; dxn = 0
    for i in range(p + 1, n):
        s = s - s / p + tr[i]; ps = ps - ps / p + pdm[i]; ms = ms - ms / p + mdm[i]
        if s > 0: P[i] = 100 * ps / s; M[i] = 100 * ms / s
        den = P[i] + M[i]; dx = 100 * abs(P[i] - M[i]) / den if den > 0 else 0
        if dxn < p:
            dxs += dx; dxn += 1
            if dxn == p: A[i] = dxs / p
        else: A[i] = (A[i - 1] * (p - 1) + dx) / p
    return A, P, M
def needed(active, pct):
    pct = min(max(pct, 50), 100); return max(1, int(math.ceil(active * pct / 100.0)))
def bias(w):
    w = w[-259:]
    if len(w) <= 200: return 0
    c = [b[4] for b in w]; e5 = ema(c, 50); e2 = ema(c, 200); k = len(w) - 1
    if e5[k] == 0 or e2[k] == 0: return 0
    return 1 if e5[k] > e2[k] else (-1 if e5[k] < e2[k] else 0)
def consensus(r, pct, hb):
    c = len(r) - 1
    if c < 210: return 0, 0
    cl = [b[4] for b in r]
    e5 = ema(cl, 50); e2 = ema(cl, 200); rs = rsi(cl, 14); at = atr(r, 14)
    e12 = ema(cl, 12); e26 = ema(cl, 26); line = [a - b for a, b in zip(e12, e26)]; sg = ema(line, 9); mh = line[c] - sg[c]
    A, P, M = adx(r, 14)
    v = [0] * 7
    v[0] = 1 if e5[c] > e2[c] else (-1 if e5[c] < e2[c] else 0)
    v[1] = 1 if r[c][4] > e5[c] else (-1 if r[c][4] < e5[c] else 0)
    v[2] = 1 if r[c][4] > e2[c] else (-1 if r[c][4] < e2[c] else 0)
    v[3] = 1 if 50 < rs[c] < 70 else (-1 if 30 < rs[c] < 50 else 0)
    v[4] = 1 if mh > 0 else (-1 if mh < 0 else 0)
    v[5] = (1 if P[c] > M[c] else -1) if A[c] >= 20 else 0
    if c >= 21:
        hi = max(b[2] for b in r[c - 20:c]); lo = min(b[3] for b in r[c - 20:c])
        if r[c][3] < lo and r[c][4] > lo: v[6] = 1
        if r[c][2] > hi and r[c][4] < hi: v[6] = -1
    b = sum(1 for x in v if x > 0); s = sum(1 for x in v if x < 0); nd = needed(7, pct)
    if b >= nd and b > s and hb >= 0: return 1, at[c]
    if s >= nd and s > b and hb <= 0: return -1, at[c]
    return 0, at[c]
def donchian(r):
    c = len(r) - 1
    if c < 35: return 0, 0
    a = atr(r, 14)[c]
    if a <= 0: return 0, 0
    hi = max(b[2] for b in r[c - 20:c]); lo = min(b[3] for b in r[c - 20:c])
    if r[c][4] > hi: return 1, a
    if r[c][4] < lo: return -1, a
    return 0, a

h4 = h4_from(h1)
mine = {}
for mode, tb, sec, win, minb in (("sniper", h4, 14400, 259, 211), ("breakout", h1, 3600, 119, 36)):
    hj = 0
    start = max(minb - 1, len(tb) - 1500)
    for i in range(start, len(tb)):
        closeT = tb[i][0] + sec
        w = tb[max(0, i + 1 - win):i + 1]
        if mode == "sniper":
            while hj < len(h1) and h1[hj][0] + 3600 <= closeT + 0.5: hj += 1
            sd, a = consensus(w, 65, bias(h1[:hj]))
        else:
            sd, a = donchian(w)
        if sd != 0: mine[(mode, tb[i][0], sd)] = a
sw = {}
for r in csv.DictReader(open(d + "/swift_signals.csv")):
    sw[(r["mode"], int(r["t"]), int(r["side"]))] = float(r["atr"])
only_py = set(mine) - set(sw); only_sw = set(sw) - set(mine)
atr_bad = [k for k in set(mine) & set(sw) if abs(mine[k] - sw[k]) > 0.001]
print("signals python %d swift %d · only python %d · only swift %d · ATR mismatches %d" % (len(mine), len(sw), len(only_py), len(only_sw), len(atr_bad)))
for x in sorted(only_py)[:5]: print("  only python", x)
for x in sorted(only_sw)[:5]: print("  only swift", x)
ok = not only_py and not only_sw and not atr_bad and len(mine) > 0
print("GOLD R PARITY PASS" if ok else "GOLD R PARITY FAIL")
sys.exit(0 if ok else 1)
