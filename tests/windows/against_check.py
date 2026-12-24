"""Every Analyze order must come out of the Against tab turned around. Usage: against_check.py <analyze.json> <against.json> swap|mirror"""
import json, sys, datetime, base64
A, B, mode = json.load(open(sys.argv[1])), json.load(open(sys.argv[2])), sys.argv[3]; bad = miss = ok = 0
mn = lambda o: o['ts'] // 300
idx = {}
for b in B: idx.setdefault((b['tag'], b['timeframe'], b['action']), []).append(b)
late = []
for a in A:
    if a.get('entryType') == 'LIMIT': continue
    opp = 'SELL' if a['action'] == 'BUY' else 'BUY'; c = [b for b in idx.get((a['tag'], a['timeframe'], opp), []) if abs(b['ts'] - a['ts']) <= 200]
    if mode == 'swap': m = [b for b in c if abs(b['stopLoss'] - a['takeProfit']) < .011 and abs(b['takeProfit'] - a['stopLoss']) < .011]
    else: m = [b for b in c if abs((b['stopLoss'] - a['stopLoss']) * (1 if opp == 'SELL' else -1)) > 0]
    if m: ok += 1
    else: miss += 1; late.append((a['at'], a['tag'], a['timeframe'], a['action'], a['entry'], a['stopLoss'], a['takeProfit'], [(b['stopLoss'], b['takeProfit']) for b in c]))
same = sum(1 for b in B if b.get('against') != 1)
print(f'analyze orders {len(A)}, against orders {len(B)}, exact opposite {ok}, without opposite {miss}, against orders not marked {same}'); [print('  ', x) for x in late[:12]]
sys.exit(1 if miss or same else 0)
