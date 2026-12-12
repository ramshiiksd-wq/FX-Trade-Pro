import numpy as np, pandas as pd, pickle, json
from engine import Data

best = pd.read_csv('best.csv')
curves = pickle.load(open('curves.pkl', 'rb'))
TFS = ['M1', 'M5', 'M15', 'M30', 'H1', 'H4']
COMMON = np.datetime64('2026-08-21')
SLIP = 0.30   # extra $ per trade stress test (slippage/commission)

def pf(p):
    g = p[p > 0].sum(); l = -p[p < 0].sum()
    return float(g / l) if l > 0 else (float('inf') if g > 0 else float('nan'))

out = []
for _, b in best.iterrows():
    c = curves[(b.family, b.variant, b.tf)]
    t = pd.to_datetime(c['t']); pn = c['pn']; dr = c['dirs']
    test = t >= pd.Timestamp(c['split'])
    tp = pn[test]
    r = dict(b)
    r['test_long_n'] = int((dr[test] > 0).sum()); r['test_long_net'] = float(tp[dr[test] > 0].sum())
    r['test_short_n'] = int((dr[test] < 0).sum()); r['test_short_net'] = float(tp[dr[test] < 0].sum())
    r['test_pf_slip'] = pf(tp - SLIP); r['test_net_slip'] = float((tp - SLIP).sum())
    yrs = {}
    for y in sorted(set(t.year)):
        m = t.year == y
        yrs[str(y)] = dict(n=int(m.sum()), net=round(float(pn[m].sum()), 1), pf=round(pf(pn[m]), 2))
    r['years'] = json.dumps(yrs)
    r['years_profitable'] = sum(v['net'] > 0 for v in yrs.values()); r['years_total'] = len(yrs)
    cm = t >= pd.Timestamp(COMMON)
    r['last3m_n'] = int(cm.sum()); r['last3m_net'] = float(pn[cm].sum()); r['last3m_pf'] = pf(pn[cm])
    # grade
    tpf, tn, gp = b.test_pf, b.test_trades, b.grid_test_profitable_pct
    trpf = b.train_pf
    if tpf >= 1.2 and tn >= 100 and gp >= 75 and r['test_pf_slip'] > 1.1 and trpf >= 1.1 \
            and r['years_profitable'] >= r['years_total'] - 1:
        g = 'A  Strong'
    elif tpf >= 1.08 and gp >= 50 and r['test_pf_slip'] > 1.0 and tn >= 50 and trpf >= 0.95:
        g = 'B  Promising'
    elif tpf >= 0.97 and tn >= 30:
        g = 'C  Coin-flip'
    else:
        g = 'D  Loses'
    r['grade'] = g
    out.append(r)
res = pd.DataFrame(out).sort_values(['grade', 'test_pf'], ascending=[True, False])
res.to_csv('results_graded.csv', index=False)
cols = ['grade', 'family', 'variant', 'tf', 'params', 'test_trades', 'test_win', 'test_pf', 'test_net', 'test_maxdd',
        'test_pf_slip', 'grid_test_profitable_pct', 'test_long_net', 'test_short_net', 'years_profitable', 'years_total',
        'last3m_n', 'last3m_pf']
pd.set_option('display.width', 250); pd.set_option('display.max_columns', 30); pd.set_option('display.max_colwidth', 45)
print(res[cols].round(2).to_string(index=False))
