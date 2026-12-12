import numpy as np, pandas as pd, json, time, pickle
from engine import Data, run, metrics
from strategies import FAMILIES

TFS = ['M1', 'M5', 'M15', 'M30', 'H1', 'H4']
datas = {tf: Data(tf) for tf in TFS}
rows, best_rows, curves = [], [], {}
t0 = time.time()
for fam, var, fn, grid, tfs in FAMILIES:
    for tf in tfs:
        D = datas[tf]
        cand = []
        for p in grid:
            spec = fn(D, **p)
            r = {}
            for part, (a, b) in {'train': (0, D.split), 'test': (D.split, D.n), 'full': (0, D.n)}.items():
                ei, xi, dr, pn = run(D, spec, a, b)
                m = metrics(D, ei, xi, pn, a, b)
                r[part] = m
                if part == 'full':
                    r['_trades'] = (ei, xi, dr, pn)
            row = dict(family=fam, variant=var, tf=tf, params=json.dumps(p))
            for part in ('train', 'test', 'full'):
                for k, v in r[part].items():
                    row[f'{part}_{k}'] = v
            rows.append(row)
            cand.append((p, r, row))
        ok = [c for c in cand if c[1]['train']['trades'] >= 30 and np.isfinite(c[1]['train']['tstat'])]
        pool = ok if ok else cand
        p, r, row = max(pool, key=lambda c: (np.nan_to_num(c[1]['train']['tstat'], nan=-99)))
        b = dict(row)
        b['grid_size'] = len(cand)
        b['grid_test_profitable_pct'] = 100 * np.mean([c[1]['test']['net'] > 0 for c in cand])
        b['period'] = f"{str(D.dt[0])[:10]} to {str(D.dt[-1])[:10]}"
        b['test_from'] = str(D.dt[D.split])[:10]
        best_rows.append(b)
        ei, xi, dr, pn = r['_trades']
        curves[(fam, var, tf)] = dict(t=D.dt[xi], eq=np.cumsum(pn), split=D.dt[D.split], dirs=dr, pn=pn, ei=ei, xi=xi)
        print(f"{fam:20s} {var:34s} {tf:4s} best {p} | train n={r['train']['trades']} pf={r['train']['pf']:.2f} "
              f"| TEST n={r['test']['trades']} pf={r['test']['pf']:.2f} net=${r['test']['net']:.0f} win={r['test']['win']:.0f}% "
              f"| grid profitable on test {b['grid_test_profitable_pct']:.0f}%", flush=True)
print('time', time.time() - t0)
pd.DataFrame(rows).to_csv('all_runs.csv', index=False)
pd.DataFrame(best_rows).to_csv('best.csv', index=False)
pickle.dump(curves, open('curves.pkl', 'wb'))
