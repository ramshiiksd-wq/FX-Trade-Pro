"""After failure, recalculated from the candles on its own. Usage: fail_check.py <orders.json> (its .log beside it) <xm.csv>"""
import json, sys, csv, datetime, base64, bisect
from zoneinfo import ZoneInfo
from collections import Counter
L = json.load(open(sys.argv[1] + '.log')); k = next(iter(L)); rows = json.loads(L[k]) if k == 'u' else json.loads(base64.b64decode(L[k])); O = json.load(open(sys.argv[1]))
R = [((datetime.datetime.strptime(r[0] + r[1], '%Y.%m.%d%H:%M:%S') - datetime.timedelta(hours=7)).replace(tzinfo=ZoneInfo('America/New_York')).timestamp(), *map(float, r[2:6])) for r in csv.reader(open(sys.argv[2]), delimiter='\t') if r[0][:1].isdigit() and r[0] > '2026.07']
T = [r[0] for r in R]; H = []
for t, o, h, l, c in R:
    b = t - t % 14400
    if H and H[-1][0] == b: H[-1][1] = c
    else: H.append([b, c])
E = []; e = H[0][1]
for b, c in H: e += 2 / 51 * (c - e); E.append(e)
def trend(t): i = bisect.bisect_right([h[0] for h in H], t - 14400) - 1; return 1 if H[i][1] > E[i] else -1
opp = {r['id']: r for r in rows if not r.get('fail')}; F = [r for r in rows if r.get('fail')]; end = max(r['startAt'] for r in rows); bad = 0; n = Counter(); fails = 0
last = max([r['endedAt'] for r in rows])
for f in F:
    if f['id'][2:] not in opp: print('no opposite row', f['id']); bad += 1; continue
    o = opp[f['id'][2:]]; s = -f['side']; e0 = o['entry'] if f['method'] != 'fvgCE' else None
    if e0 is None: n['fvg'] += 1; continue
    sl0, tp0 = o['tp'], o['sl']; st = 'WATCH'; i = bisect.bisect_left(T, int(int(f['id'].split('|')[3]) // 300) * 300); i = max(i, bisect.bisect_left(T, o['startAt'] - 1)); res = None
    while i < len(R) and T[i] + 300 <= last + 1:
        t, op, h, l, c = R[i]; i += 1
        if (l <= sl0 if s > 0 else h >= sl0): st = 'FAIL'; break
        if (h >= tp0 if s > 0 else l <= tp0): st = 'WON'; break
    if st == 'WON' and f['state'] != 'CANCEL' or st == 'WATCH' and f['state'] != 'WATCH': bad += 1; print('DIFF', st, f); continue
    if st == 'FAIL':
        fails += 1; tr = trend(t + 300)
        if tr != f['side']: 
            if f['state'] != 'CANCEL': bad += 1; print('TREND', f)
            n['failed, trend not with it'] += 1; continue
        risk = f['risk']; sl = c - f['side'] * risk; tp = c + f['side'] * 2 * risk
        if abs(f['entry'] - c) > .011 or abs(f['sl'] - sl) > .02 or abs(f['tp'] - tp) > .02: bad += 1; print('LEVEL', f, c); continue
        x = 'OPEN'
        while i < len(R) and T[i] + 300 <= last + 1:
            t, op, h, l, c = R[i]; i += 1
            if (l <= f['sl'] if f['side'] > 0 else h >= f['sl']): x = 'SL'; break
            if (h >= f['tp'] if f['side'] > 0 else l <= f['tp']): x = 'TP'; break
        if x != f['state']: bad += 1; print('RESULT', x, f)
        n[x] += 1
        if 'NOT' in f['order'] and 'past' not in f['order'] or not f['order']: print('  order:', f['order'], f['id'])
    else: n[st] += 1
sent = [f for f in F if f['order'] == 'SENT']; m = sum(1 for f in sent if any(b['tag'] == f['tag'] and abs(b['stopLoss'] - f['sl']) < .011 and abs(b['takeProfit'] - f['tp']) < .011 and (b['action'] == 'BUY') == (f['side'] > 0) and 0 <= b['ts'] - f['at'] < 330 for b in O))
print('watched', len(F), dict(n), 'failures', fails, '| sent', len(sent), 'matching orders', m, 'all orders', len(O), '| differences', bad); sys.exit(1 if bad or m != len(sent) else 0)
