#!/usr/bin/env python3
"""Independent Python replica of the IN-APP backtest of the Backtest Picks (BacktestEngine.replay -> BTNewRunner + BTSim):
  - XM M5 CSV (server time = New York + 7 h) -> UTC, tf candles built from M5 like BTMarket.build
  - at every tf close T: the last 300 closed candles, signal = tests/picks/ref.py evaluate (proven equal to NewStrategies.evaluate),
    instant confirmation with the one-setup-at-a-time lock (Confirmation.step + SetupLock, 24 h expiry, judged on tf candles),
    skipped when the market is closed 10 min after the close
  - order fills at the first M5 open >= T + 10 min (BUY at the ask = open + spread), dropped if more than 30 min late,
    stop / target at the signal's distances from that open, one position per pick, stop first, gaps fill at the open,
    break-even (Higher-Low / Lower-High +1R), 14-day max hold, open trades closed at the end
Usage:
  sim_ref.py <XM_GOLD_M5.csv> report <days> [pick,...]       numbers like the app's Backtest card (1y = 365 days)
  sim_ref.py <XM_GOLD_M5.csv> compare <dir> <days>           compare with the Swift trades in <dir>/swift_trades.csv (CI)"""
import sys, os, math, csv
from datetime import datetime, timezone
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ref                                     # evaluate / params / market_closed / NY

LIVE_DELAY = 600
MAX_HOLD = 14 * 86400
EXPIRY = 24 * 3600
BE_R = {'ns_hllh': 1.0}                        # NewStrategy.defaults beR
TAGS = {'ns_move': '6', 'ns_hllh': '7', 'ns_asiasweep': '2', 'ns_inside': '8', 'ns_ema50100': '0', 'ns_ob': 'O', 'ns_stretch': 'Z',
        'ns_thrust': 'I', 'ns_pullscalp': 'T', 'ns_engulf': '9', 'ns_rsifade': 'U', 'ns_srbounce': 'Y'}
PICKS = list(TAGS)

def r2(x):                                     # Swift ((x * 100).rounded()) / 100: half away from zero
    y = x * 100
    return (math.floor(y + 0.5) if y >= 0 else -math.floor(-y + 0.5)) / 100

def load_mt5(path):
    t, o, h, l, c, sp = [], [], [], [], [], []
    for line in open(path):
        if not line.strip() or line.startswith('<'): continue
        f = line.strip().split('\t')
        if len(f) < 7: continue
        st = datetime.strptime(f[0] + ' ' + f[1], '%Y.%m.%d %H:%M:%S').replace(tzinfo=timezone.utc).timestamp()
        ny = datetime.fromtimestamp(st - 7200, timezone.utc).astimezone(ref.NY).utcoffset().total_seconds() / 3600
        t.append(st - (ny + 7) * 3600)
        o.append(float(f[2])); h.append(float(f[3])); l.append(float(f[4])); c.append(float(f[5]))
        sp.append((float(f[8]) if len(f) >= 9 else 0.0) * 0.01)
    return tuple(np.array(x) for x in (t, o, h, l, c, sp))

def build(m5, tf):                             # BTMarket.build
    t5, o5, h5, l5, c5 = m5[:5]
    sec = tf * 60
    bt, bo, bh, bl, bc = [], [], [], [], []
    cur = None
    for j in range(len(t5)):
        b = math.floor(t5[j] / sec) * sec
        if b != cur:
            bt.append(b); bo.append(o5[j]); bh.append(h5[j]); bl.append(l5[j]); bc.append(c5[j]); cur = b
        else:
            bh[-1] = max(bh[-1], h5[j]); bl[-1] = min(bl[-1], l5[j]); bc[-1] = c5[j]
    return tuple(np.array(x) for x in (bt, bo, bh, bl, bc))

def replay(name, v, tf, m5, B, frm, to):
    t5, o5, h5, l5, c5, sp5 = m5
    bt, bo, bh, bl, bc = B
    sec = tf * 60
    closes = bt + sec
    p = ref.params(name, v)
    beR = BE_R.get(name, 0.0)
    openp, delayed, trades = [], [], []
    processed = 0.0; last_trig = 0.0; setup = None
    end = min(to, len(t5) - 1)

    def blocks(s, lo, k, bar_open):
        if s is None: return False
        status = 'active'; resume = 0.0
        for i in range(lo, k):
            op = bt[i]
            if not (op > s['open'] + 0.5): continue
            if op + sec > s['exp'] + 0.5: status = 'expired'; resume = op; break
            hit_sl = bl[i] <= s['sl'] if s['side'] > 0 else bh[i] >= s['sl']
            hit_tp = bh[i] >= s['tp'] if s['side'] > 0 else bl[i] <= s['tp']
            if hit_sl or hit_tp: status = 'ended'; resume = op + sec; break
        if status == 'active': return True
        return bar_open + 0.5 < resume

    for j in range(frm, end):
        t0, op, hi, lo, cl, sp = t5[j], o5[j], h5[j], l5[j], c5[j], sp5[j]
        # --- BTSim.process: delayed fills, then stops / targets / max hold / break-even
        keep = []
        for d in delayed:
            if t0 >= d['nb']:
                if t0 - d['nb'] > 1800: continue
                fill = op + sp if d['side'] > 0 else op
                openp.append(dict(side=d['side'], et=t0, entry=fill, sl=r2(op - d['side'] * d['sld']), tp=r2(op + d['side'] * d['tpd']), be=False))
            else: keep.append(d)
        delayed = keep
        still = []
        for q in openp:
            s = q['side']
            hit_sl = lo <= q['sl'] if s > 0 else hi + sp >= q['sl']
            hit_tp = hi >= q['tp'] if s > 0 else lo + sp <= q['tp']
            if hit_sl:
                px = min(q['sl'], op) if s > 0 else max(q['sl'], op + sp)
                trades.append((s, q['et'], q['entry'], t0, px, 'BE' if q['be'] else 'SL')); continue
            if hit_tp:
                px = max(q['tp'], op) if s > 0 else min(q['tp'], op + sp)
                trades.append((s, q['et'], q['entry'], t0, px, 'TP')); continue
            if t0 + 300 - q['et'] > MAX_HOLD:
                trades.append((s, q['et'], q['entry'], t0 + 300, cl if s > 0 else cl + sp, 'END')); continue
            if not q['be'] and beR > 0:
                best = hi - q['entry'] if s > 0 else q['entry'] - (lo + sp)
                if best >= beR * abs(q['entry'] - q['sl']):
                    q['be'] = True; q['sl'] = q['entry']
            still.append(q)
        openp = still
        # --- BTNewRunner.onClose at a tf close
        T = t0 + 300
        if math.fmod(T, sec) >= 1: continue
        seen = T + LIVE_DELAY
        if ref.market_closed(seen): continue
        k = int(np.searchsorted(closes, T + 0.5, side='right'))
        lo_i = max(0, k - 300)
        if k - lo_i < 1: continue
        bar_open = bt[k - 1]
        sig = None
        if k - lo_i >= 60:
            W = (bt[lo_i:k], bo[lo_i:k], bh[lo_i:k], bl[lo_i:k], bc[lo_i:k])
            sig = ref.evaluate(name, p, W, tf)
        if processed > 0 and bar_open <= processed + 0.5: continue
        processed = bar_open
        if sig is None: continue
        side, risk, tpd = sig
        cool = last_trig > 0 and (bar_open - last_trig) / sec < 1 - 0.001
        if cool or blocks(setup, lo_i, k, bar_open): continue
        last_trig = bar_open
        c = bc[k - 1]
        sl = r2(c - side * risk); tp = r2(c + side * tpd)
        setup = dict(side=side, sl=sl, tp=tp, open=bar_open, exp=bar_open + sec + EXPIRY)
        if len(openp) + len(delayed) < 1:
            delayed.append(dict(side=side, nb=seen, sld=abs(c - sl), tpd=abs(tp - c)))
    j = end - 1
    for q in openp:
        trades.append((q['side'], q['et'], q['entry'], t5[j] + 300, c5[j] if q['side'] > 0 else c5[j] + sp5[j], 'END'))
    return trades

def stats(trades, end_t, days, hours=None):
    frm = end_t - days * 86400
    n = w = 0; gw = gl = 0.0
    for s, et, en, xt, ex, why in trades:
        if et < frm: continue
        if hours and not (hours[0] <= int(((et + 14400) % 86400) // 60) < hours[1]): continue
        pnl = (ex - en) if s > 0 else (en - ex)
        n += 1
        if pnl > 0: w += 1; gw += pnl
        else: gl += -pnl
    pf = gw / gl if gl > 0 else (math.inf if gw > 0 else 0.0)
    return n, w, gw, gl, pf, gw - gl

def first_index(t5, t):
    return int(np.searchsorted(t5, t, side='left'))

if __name__ == '__main__':
    m5 = load_mt5(sys.argv[1])
    mode = sys.argv[2]
    end_t = m5[0][-1] + 300
    if mode == 'report':
        days = int(sys.argv[3])
        picks = sys.argv[4].split(',') if len(sys.argv) > 4 else PICKS
        frm = first_index(m5[0], end_t - (days + 3) * 86400)
        for tf in (15, 30, 60):
            B = build(m5, tf)
            for name in picks:
                tr = replay(name, 0, tf, m5, B, frm, len(m5[0]))
                n, w, gw, gl, pf, net = stats(tr, end_t, days)
                green = n >= 10 and pf >= 1.0 and net > 0
                print(f"{name:14s} {tf:3d}M  {days}d: {n:4d} trades  {100 * w / max(n, 1):5.1f}% wins  PF {pf:5.2f}  ${net:8.1f}  {'GREEN' if green else 'red'}")
    else:
        D, days = sys.argv[3], int(sys.argv[4])
        sw = {}
        for r in csv.DictReader(open(f"{D}/swift_trades.csv")):
            sw.setdefault((r['pick'], int(r['tf'])), []).append(
                (int(r['side']), float(r['et']), float(r['entry']), float(r['xt']), float(r['exit']), r['why']))
        sstats = {}
        for r in csv.DictReader(open(f"{D}/swift_stats.csv")):
            sstats[(r['pick'], int(r['tf']), r['hours'])] = (int(r['n']), int(r['w']), float(r['net']))
        frm = first_index(m5[0], end_t - days * 86400)
        fails = 0; total = 0
        for tf in (15, 30, 60):
            B = build(m5, tf)
            for name in PICKS:
                mine = replay(name, 0, tf, m5, B, frm, len(m5[0]))
                theirs = sw.get((name, tf), [])
                bad = len(mine) != len(theirs)
                if not bad:
                    for a, b in zip(mine, theirs):
                        if a[0] != b[0] or abs(a[1] - b[1]) > 0.5 or abs(a[2] - b[2]) > 0.006 or abs(a[3] - b[3]) > 0.5 \
                                or abs(a[4] - b[4]) > 0.006 or a[5] != b[5]:
                            bad = True
                            print("   first difference:", a, "vs swift", b); break
                for hrs_key, hrs in (('all', None), ('0411', (240, 660))):
                    n, w, gw, gl, pf, net = stats(mine, end_t, days, hrs)
                    s = sstats.get((name, tf, hrs_key))
                    if s is None or s[0] != n or s[1] != w or abs(s[2] - net) > 0.05:
                        bad = True; print(f"   stats {hrs_key}: python {n} {w} {net:.2f} vs swift {s}")
                total += len(mine)
                fails += bad
                n, w, gw, gl, pf, net = stats(mine, end_t, days)
                print(f"{name:14s} {tf:3d}M  python {len(mine):4d}  swift {len(theirs):4d} trades  PF {pf:5.2f} ${net:8.1f}  {'DIFF' if bad else 'OK'}")
        print(f"in-app backtest replica: {total} trades compared, {fails} configurations differ")
        sys.exit(1 if fails else 0)
