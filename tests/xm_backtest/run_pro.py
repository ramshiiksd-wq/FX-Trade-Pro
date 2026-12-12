import sys, time, pickle; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
import numpy as np, pandas as pd
from pro_bt import *
from bt import sim, stats
import warnings; warnings.filterwarnings('ignore')
AGG={'open':'first','high':'max','low':'min','close':'last','tickvol':'sum','spread':'last'}
M5=load('/mnt/user-data/uploads/GOLD_M5_202507030555_202611250320.csv')
M15F=load('/mnt/user-data/uploads/GOLD_M15_202301030100_202611250315.csv')
M15=M5.resample('15min').agg(AGG).dropna()
b5=Bars(M5,5); b15=Bars(M15,15); bF=Bars(M15F,15)
H1=M5.resample('1h').agg(AGG).dropna()
# availability maps
t5=M5.index.values
def closed_idx(df,minutes):
    avail=(df.index+pd.Timedelta(minutes=minutes)).values
    T=(M5.index+pd.Timedelta(minutes=5)).values
    return np.searchsorted(avail,T,side='right')-1     # last closed bar index at each M5 bar close
c15=closed_idx(M15,15); c1h=closed_idx(H1,60)
h1h,h1l=H1.high.values,H1.low.values
def h1f(N):
    k=c1h[N]
    if k+1<30: return None
    seg=slice(k+1-24,k+1-3)
    return h1h[seg].max(),h1l[seg].min()
cl15=M15.close.values
def ema_series(x,p):
    k=2/(p+1);e=np.empty(len(x));e[0]=x[0]
    for i in range(1,len(x)): e[i]=x[i]*k+e[i-1]*(1-k)
    return e
e21,e50=ema_series(cl15,21),ema_series(cl15,50)
def m15bull(N):
    k=c15[N]
    if k+1<60: return None
    return bool(e21[k]>e50[k])
def a15f(N):
    k=c15[N]
    if k+1<=20: return None
    return b15.atr(k)
def collect(name):
    sigs=[]; seen=set(); t0=time.time()
    if name in ('wy','qm'):
        b=bF; fn=wy if name=='wy' else qm; rng=range(70,b.n)
        for N in rng:
            r=fn(b,N)
            if r and r[2] not in seen: seen.add(r[2]); sigs.append((N,)+r)
        return name,sigs,'M15F'
    b=b5
    for N in range(150,b.n):
        if name=='sb': r=sb(b,N)
        elif name=='uni': r=uni(b,N)
        elif name=='ts': r=ts(b,N,h1f)
        elif name=='amd': r=amd(b,N,a15f)
        elif name=='smc': r=smc(b,N,m15bull)
        if r and r[2] not in seen: seen.add(r[2]); sigs.append((N,)+r)
    return name,sigs,'M5'
if __name__=='__main__':
    from multiprocessing import Pool
    names=sys.argv[1:] or ['sb','uni','ts','amd','smc','wy','qm']
    t=time.time()
    with Pool(len(names)) as p: res=p.map(collect,names)
    out={n:(s,tf) for n,s,tf in res}
    pickle.dump(out,open('pro_signals.pkl','wb'))
    print({n:len(s) for n,(s,tf) in out.items()},round(time.time()-t),'s')
