"""Near-TP + Early lock (50%, rising with a third argument) in the Against results, recalculated from the 5M candles. Usage: lock_check.py <orders.json> <xm.csv> [rise]"""
import json, sys, csv, datetime, base64, bisect, math
from zoneinfo import ZoneInfo
from collections import Counter
L = json.load(open(sys.argv[1] + '.log')); k = next(iter(L)); rows = json.loads(L[k]) if k == 'u' else json.loads(base64.b64decode(L[k])); rise = len(sys.argv) > 3
R = [((datetime.datetime.strptime(r[0] + r[1], '%Y.%m.%d%H:%M:%S') - datetime.timedelta(hours=7)).replace(tzinfo=ZoneInfo('America/New_York')).timestamp(), *map(float, r[2:6])) for r in csv.reader(open(sys.argv[2]), delimiter='\t') if r[0][:1].isdigit() and r[0] > '2026.10']
T = [r[0] for r in R]; last = max(r['endedAt'] for r in rows); n = Counter(); bad = 0
for f in rows:
    if f['state'] not in ('OPEN', 'TP', 'SL', 'LOCK') or f['method'] == 'fvgCE': continue
    s = f['side']; e = f['entry']; way = abs(f['tp'] - e); kp = 0; x = 'OPEN'; pnl = 0; j = bisect.bisect_left(T, f['startAt'] - 1); first = True
    while j < len(R) and T[j] + 300 <= last + 1:
        t, o, h, l, c = R[j]; j += 1; stop = e + s * kp * way if kp else f['sl']
        if (l <= stop if s > 0 else h >= stop): px = o if s * (o - stop) < 0 and not first else stop; x = 'LOCK' if kp else 'SL'; pnl = s * (px - e) - .4; break
        if (h >= f['tp'] if s > 0 else l <= f['tp']): x = 'TP'; pnl = way - .4; break
        fr = ((h - e) if s > 0 else (e - l)) / way; first = False
        if fr >= .5 - 1e-9: kp = max(kp, .25 + (math.floor((fr - .5) / .1 + 1e-6) * .1 if rise else 0))
        if fr >= .9 - 1e-9: kp = max(kp, .5)
    n[x] += 1
    if x != f['state'] or (x != 'OPEN' and abs(pnl - f['pnl']) > .02) or (x == 'OPEN' and abs((f.get('lockF') or 0) - kp) > 1e-6): bad += 1; print('DIFF', x, round(pnl, 2), kp, f) if bad < 6 else None
print(dict(n), '| differences', bad); sys.exit(1 if bad or not n['LOCK'] else 0)
