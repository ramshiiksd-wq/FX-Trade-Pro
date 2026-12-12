# Reference trades from the study code (struct_lib.py, strats2.py, study_lib.run) for the 5 app strategies (3.2.38).
# Usage: python3 ref_struct.py <long|xm> <outdir>   -> <outdir>/m5_<src>.csv (epoch,o,h,l,c,v) + <outdir>/ref_<src>.csv
import sys, numpy as np, pandas as pd
sys.path.insert(0, '/workspace/winrate-study')
import struct_lib as S
import strats2 as ST
from study_lib import run
src, out = sys.argv[1], sys.argv[2]
m5 = S.load_m5(src)
pd.DataFrame({'t': m5.index.values.astype('datetime64[s]').astype('int64'), 'o': m5.open.values, 'h': m5.high.values,
              'l': m5.low.values, 'c': m5.close.values, 'v': m5.volume.values}).to_csv(out + '/m5_%s.csv' % src, index=False, header=False)
rows = []
def add(name, tr):
    for t in tr:
        if isinstance(t, dict): rows.append((name, t['side'], t['entry_t'], round(t['entry'], 4), t['exit_t'], round(t['exit'], 4), t['reason']))
        else: rows.append((name, t[0], t[1], round(t[2], 4), t[3], round(t[4], 4), ''))
def mtf(htf, ltf, hs, ls, mode, m=0.0, variant='bos'):
    dh = S.bars(htf, src); dl = S.bars(ltf, src)
    Sh = S.get_struct(htf, hs, src); Sl = S.get_struct(ltf, ls, src)
    k = np.searchsorted(S.tend(dh), S.tend(dl), side='right') - 1; trH = np.where(k >= 0, Sh.trend[np.maximum(k, 0)], 0)
    sig = S.make_signals(dl, ltf, Sl, variant, trendH=trH, src=src)
    return S.simulate(dl, ltf, Sl, sig, mode, m, src=src)
add('ss_d1h1', mtf('D1', 'H1', ('f', 3), ('f', 3), 'R', 2.0))
add('ss_d1m15', mtf('D1', 'M15', ('z', 1.5), ('z', 1.5), 'STRUCT'))
df = S.bars('M30', src); Sm = S.get_struct('M30', ('z', 1.0), src)
sig = S.make_signals(df, 'M30', Sm, 'bos', src=src); sig = S.apply_filter(df, 'M30', *sig, 'ema', src=src)
add('ss_m30', S.simulate(df, 'M30', Sm, sig, 'R', 2.0, src=src))
h4 = S.bars('H4', src)[['open', 'high', 'low', 'close', 'volume']]
s, el, es, fl = ST.psar_ema(h4, 'H4'); add('ss_psar', run(h4, s, el, es, fl))
s, el, es, fl = ST.supertrend(h4, 'H4'); add('ss_st', run(h4, s, el, es, fl))
pd.DataFrame(rows, columns=['m', 'side', 'et', 'entry', 'xt', 'exit', 'reason']).to_csv(out + '/ref_%s.csv' % src, index=False)
print('ok', len(rows))
