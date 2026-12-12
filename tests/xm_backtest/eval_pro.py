import sys,pickle; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
import numpy as np, pandas as pd
from load import load
from bt import sim, stats
import warnings; warnings.filterwarnings('ignore')
M5=load('/mnt/user-data/uploads/GOLD_M5_202507030555_202611250320.csv')
M15F=load('/mnt/user-data/uploads/GOLD_M15_202301030100_202611250315.csv')
data=pickle.load(open('pro_signals.pkl','rb'))
NAMES={'sb':'Silver Bullet','uni':'Unicorn','ts':'Turtle Soup','amd':'AMD','smc':'SMC','wy':'Wyckoff','qm':'QM'}
def run(name,R,cap=30,minrisk=2.0,filt=None):
    sigs,tf=data[name]; df=M5 if tf=='M5' else M15F
    n=len(df); sig=np.zeros(n,int); sl=np.full(n,np.nan); tp=np.full(n,np.nan)
    c=df.close.values
    for (N,d,stop,key) in sigs:
        risk=max(abs(c[N]-stop),minrisk)
        if risk>cap: continue
        if filt is not None and not filt(df,N,d): continue
        sig[N]=1 if d=='BUY' else -1; sl[N]=risk; tp[N]=risk*R
    r=sim(df,pd.Series(sig,df.index),sl,tp,hold=288 if tf=='M5' else 96)
    split=pd.Timestamp('2026-02-15') if tf=='M5' else pd.Timestamp('2025-07-01')
    return stats(r[r.index<split]),stats(r[r.index>=split]),tf
if __name__=='__main__':
    rows=[]
    for nm in NAMES:
        for R in [1,1.5,2,3,4]:
            for cap in [15,30,60]:
                i,o,tf=run(nm,R,cap)
                rows.append(dict(s=NAMES[nm],R=R,cap=cap,tf=tf,inN=i.get('n',0),inPF=i.get('pf',0),inNet=i.get('net',0),ooN=o.get('n',0),ooPF=o.get('pf',0),ooNet=o.get('net',0),ooDD=o.get('dd',0)))
    D=pd.DataFrame(rows); D.to_csv('pro_results.csv',index=False); pd.set_option('display.width',220)
    print('CURRENT app default cap 30 (was 15), by R'); print(D[D.cap==30].to_string(index=False))
