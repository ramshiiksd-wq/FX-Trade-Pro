import struct, numpy as np, pandas as pd
def load_m5():
    b=open('/home/claude/fx-trade-pro/BacktestData/xm_gold_m5_seed.bin','rb').read()
    n,_=struct.unpack_from('<II',b,4)
    dt=np.dtype([('t','<u4'),('o','<i4'),('h','<i4'),('l','<i4'),('c','<i4'),('v','<u4'),('s','<u2')])
    a=np.frombuffer(b,dtype=dt,count=n,offset=12)
    return pd.DataFrame({'t':pd.to_datetime(a['t'].astype('int64')*60,unit='s'),'o':a['o']/100,'h':a['h']/100,'l':a['l']/100,'c':a['c']/100,'v':a['v'].astype(float),'sp':a['s']*0.01}).set_index('t')
def rs(df,rule):
    return df.resample(rule,label='left',closed='left').agg({'o':'first','h':'max','l':'min','c':'last','v':'sum','sp':'median'}).dropna()
def ema(x,p):
    x=np.asarray(x,float); k=2/(p+1); out=np.empty(len(x)); e=x[0]
    for i,v in enumerate(x): e+=k*(v-e); out[i]=e
    return out
def sma(x,p): return pd.Series(x).rolling(p).mean().values
def std(x,p): return pd.Series(x).rolling(p).std().values
def rma(x,p): return pd.Series(x).ewm(alpha=1/p,adjust=False).mean().values
def atr(h,l,c,p=14):
    tr=np.r_[h[0]-l[0],np.maximum(h[1:],c[:-1])-np.minimum(l[1:],c[:-1])]; return rma(tr,p)
def rsi(c,p=14):
    d=np.diff(c,prepend=c[0]); up=rma(np.maximum(d,0),p); dn=rma(np.maximum(-d,0),p)
    return 100-100/(1+up/np.where(dn==0,1e-9,dn))
