#!/usr/bin/env python3
"""Compare two limit result CSVs row by row (text fields exact, numbers within 1e-5). Usage: limit_compare.py <ref> <core> <label>"""
import sys
a = open(sys.argv[1]).read().split(); b = open(sys.argv[2]).read().split(); bad = 0; counts = {}; pnl = 0.0
for x, y in zip(a, b):
    p, q = x.split(","), y.split(","); ok = len(p) == len(q)
    for u, v in zip(p, q):
        try: ok = ok and abs(float(u) - float(v)) < 1e-5
        except ValueError: ok = ok and u == v
    if not ok:
        bad += 1
        if bad <= 5: print("DIFF ref:", x, "core:", y)
    key = p[2] if len(p) == 9 else (p[3] if len(p) in (5, 10) and (len(p) == 10 or p[2] == "F") else p[2]); counts[key] = counts.get(key, 0) + 1
    if len(p) == 5 and p[2] == "F": pnl += float(p[4])
print(f"{sys.argv[3]}: rows ref={len(a)} core={len(b)} diffs={bad + abs(len(a) - len(b))} outcomes={dict(sorted(counts.items()))}" + (f" gross pnl ${pnl:.2f}/oz" if pnl else ""))
sys.exit(1 if bad or len(a) != len(b) else 0)
