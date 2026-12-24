"""Same time against, recalculated from the candles on its own. Usage: now_check.py <orders.json> (its .log beside it) <xm.csv>"""
import json, sys, csv, datetime, base64, bisect
from zoneinfo import ZoneInfo
from collections import Counter
L = json.load(open(sys.argv[1] + '.log')); k = next(iter(L)); rows = json.loads(L[k]) if k == 'u' else json.loads(base64.b64decode(L[k])); O = json.load(open(sys.argv[1]))
R = [((datetime.datetime.strptime(r[0] + r[1], '%Y.%m.%d%H:%M:%S') - datetime.timedelta(hours=7)).replace(tzinfo=ZoneInfo('America/New_York')).timestamp(), *map(float, r[2:6])) for r in csv.reader(open(sys.argv[2]), delimiter='\t') if r[0][:1].isdigit() and r[0] > '2026.03']
T = [r[0] for r in R]; B = {}
for tf in (5, 15, 30, 60, 240):
    w = []
    for t, o, h, l, c in R:
        b = t - t % (tf * 60)
        if w and w[-1][0] == b: x = w[-1]; x[2] = max(x[2], h); x[3] = min(x[3], l); x[4] = c
        else: w.append([b, o, h, l, c])
    a = w[0][2] - w[0][3]; e = w[0][4]; A = [a]; E = [e]
    for p, x in zip(w, w[1:]): a += (max(x[2], p[4]) - min(x[3], p[4]) - a) / 14; e += 2 / 51 * (x[4] - e); A.append(a); E.append(e)
    B[tf] = (w, [x[0] + tf * 60 for x in w], A, E)
def at(tf, t): return bisect.bisect_right(B[tf][1], t + 1) - 1
opp = {r['id']: r for r in rows if not r.get('fail') and not r.get('now')}; N = {r['id'][2:]: r for r in rows if r.get('now')}; bad = 0; n = Counter(); last = max(r['endedAt'] for r in rows)
miss = [i for i in opp if i not in N]
for i, f in N.items():
    if i not in opp: bad += 1; print('no opposite row', i); continue
    o = opp[i]; s = f['side']; tf = f['tf']; k = at(tf, f['at']); w, _, A, E = B[tf]; h = at(240, f['at']); tr = 1 if B[240][0][h][4] > B[240][3][h] else -1
    if s != o['side'] or f['entry'] != o['entry'] or f['at'] != o['at']: bad += 1; print('SIDE / TIME', f)
    base = abs(o['tp'] - o['entry']);      # fully opposite: its TP is Analyze's SL
    d = w[k - 9:k + 1]; far = max(x[2] for x in d) - f['entry'] if s < 0 else f['entry'] - min(x[3] for x in d); risk = max(min(max(far + A[k] / 10, .75 * base), 1.5 * base), 1)
    if abs(f['sl'] - (f['entry'] - s * risk)) > .03 or abs(f['tp'] - (f['entry'] + s * 2 * risk)) > .05: bad += 1; print('LEVEL', f, risk); continue
    if (tr != s) != (f['order'] == 'the 4H trend is not on this side'): bad += 1; print('TREND', f, tr); continue
    if tr != s: n['trend not with it'] += 1; continue
    if f['method'] == 'fvgCE': n['fvg ' + f['state']] += 1; continue
    x = 'OPEN'; j = bisect.bisect_left(T, f['startAt'] - 1)
    while j < len(R) and T[j] + 300 <= last + 1:
        t, op, hi, lo, c = R[j]; j += 1
        if (lo <= f['sl'] if s > 0 else hi >= f['sl']): x = 'SL'; break
        if (hi >= f['tp'] if s > 0 else lo <= f['tp']): x = 'TP'; break
    if x != f['state']: bad += 1; print('RESULT', x, f)
    n[x] += 1
    if f['order'] != 'SENT': print('  order:', f['order'], f['id'])
sent = [f for f in N.values() if f['order'] == 'SENT']; m = sum(1 for f in sent if any(b['tag'] == f['tag'] and abs(b['stopLoss'] - f['sl']) < .011 and abs(b['takeProfit'] - f['tp']) < .011 and (b['action'] == 'BUY') == (f['side'] > 0) and 0 <= b['ts'] - f['at'] < (330 if f['method'] != 'fvgCE' else 5 * 3600) for b in O))
print('signals', len(opp), 'same-time rows', len(N), 'missing', len(miss), miss[:5], dict(n), '| sent', len(sent), 'matching orders', m, 'all orders', len(O), '| differences', bad); sys.exit(1 if bad or miss or m != len(sent) else 0)
