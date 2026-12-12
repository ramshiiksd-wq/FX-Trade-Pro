import sys; sys.path.insert(0,'../../server-engine')
import numpy as np, pandas as pd
from load import load
from engine.indicators import ema, rsi, atr
import engine.strategies as S

def sim(df, sig, sl, tp, hold=48, one_at_a_time=True, spread_col=True, sess=None):
    """sig: +1/-1 at bar close i; enter at open i+1 with spread; sl/tp in $ (arrays or scalars). SL first if both."""
    o,h,l,c=df.open.values,df.high.values,df.low.values,df.close.values
    sp=(df.spread.values*0.01) if spread_col else np.full(len(df),0.45)
    n=len(df); idx=np.where(sig.values!=0)[0]
    slv=np.broadcast_to(np.asarray(sl,float),n); tpv=np.broadcast_to(np.asarray(tp,float),n)
    res=[]; busy=-1
    for i in idx:
        if i+1>=n or (one_at_a_time and i<=busy): continue
        d=int(sig.values[i]); e=o[i+1]+(sp[i+1] if d>0 else 0)  # buy at ask; sell at bid (high/low are bids)
        if d<0: e=o[i+1]
        s,t=slv[i],tpv[i]
        if not np.isfinite(s) or not np.isfinite(t) or s<=0: continue
        out=None
        for j in range(i+1,min(n,i+1+hold)):
            if d>0:
                lo,hi=l[j],h[j]; slp,tpp=e-s,e+t
                if lo<=slp: out=-s;break
                if hi>=tpp: out=t;break
            else:
                lo,hi=l[j]+sp[j],h[j]+sp[j]; slp,tpp=e+s,e-t   # ask = bid+spread
                if hi>=slp: out=-s;break
                if lo<=tpp: out=t;break
        if out is None:
            j=min(n-1,i+hold); out=(c[j]-e) if d>0 else (e-(c[j]+sp[j]))
        busy=j
        res.append((df.index[i],d,out))
    return pd.DataFrame(res,columns=['t','d','pnl']).set_index('t')

def stats(r):
    if len(r)==0: return dict(n=0)
    w=r.pnl[r.pnl>0].sum(); lo=-r.pnl[r.pnl<0].sum()
    eq=r.pnl.cumsum(); dd=(eq.cummax()-eq).max()
    return dict(n=len(r),wr=round((r.pnl>0).mean()*100,1),pf=round(w/lo,2) if lo>0 else 9,net=round(r.pnl.sum(),1),exp=round(r.pnl.mean(),3),dd=round(dd,1))
