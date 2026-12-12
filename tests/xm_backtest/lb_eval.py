import sys; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
import numpy as np, pandas as pd
from load import load
from bt import sim, stats
M5=load('/mnt/user-data/uploads/GOLD_M5_202507030555_202611250320.csv')
ny=(M5.index-pd.Timedelta(hours=7)).tz_localize('America/New_York',ambiguous='NaT',nonexistent='NaT')
utc=ny.tz_convert('UTC'); pos=pd.Series(np.arange(len(M5)),index=utc[utc.notna()])
def load_ref(path):
    r=pd.read_csv(path,header=None,names=['now','tf','side','lv','risk']); return r
def run(path,exit_mode,sl_fixed=4,tp_fixed=6,rr=2.0,hold=96,sp=pd.Timestamp('2026-02-15')):
    r=load_ref(path); n=len(M5); sig=np.zeros(n,int); sl=np.full(n,np.nan); tp=np.full(n,np.nan)
    ts=pd.to_datetime(r.now,unit='s',utc=True)
    for t,(i,row) in zip(ts,r.iterrows()):
        k=pos.index.searchsorted(t)   # M5 bar whose OPEN equals signal close time -> entry bar; signal bar = previous
        if k>=len(pos) or k<1: continue
        N=int(pos.iloc[k-1])
        sig[N]=int(row.side)
        if exit_mode==0: sl[N]=row.risk; tp[N]=row.risk*rr
        else: sl[N]=sl_fixed; tp[N]=tp_fixed
    res=sim(M5,pd.Series(sig,M5.index),sl,tp,one_at_a_time=False,hold=hold)
    return stats(res[res.index<sp]),stats(res[res.index>=sp])
if __name__=='__main__':
    rows=[]
    for k in [1,2]:
        for tfm in [0,5,15]:
            for trend in [1,0]:
                for ex in [0,1]:
                    i,o=run(f'lb/out{k}/ref_{tfm}_{trend}_{ex}.csv',ex)
                    rows.append(dict(cap=k,tf=tfm or 'both',trend=trend,exit='struct2R' if ex==0 else 'fixed4/6',inN=i.get('n',0),inPF=i.get('pf',0),ooN=o.get('n',0),ooPF=o.get('pf',0),ooNet=o.get('net',0)))
    D=pd.DataFrame(rows); pd.set_option('display.width',200); print(D.to_string(index=False)); D.to_csv('lb_results.csv',index=False)
