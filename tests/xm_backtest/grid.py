import sys; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
from bt import *
import warnings; warnings.filterwarnings('ignore')
m15=load('/mnt/user-data/uploads/GOLD_M15_202301030100_202611250315.csv')
rs=lambda df,r: df.resample(r).agg({'open':'first','high':'max','low':'min','close':'last','tickvol':'sum','spread':'last'}).dropna()
TF={'M15':m15,'M30':rs(m15,'30min'),'H1':rs(m15,'1h')}
split=pd.Timestamp('2025-07-01')
def adx(df,n=14):
    up=df.high.diff(); dn=-df.low.diff()
    pdm=np.where((up>dn)&(up>0),up,0.0); mdm=np.where((dn>up)&(dn>0),dn,0.0)
    tr=pd.concat([df.high-df.low,(df.high-df.close.shift()).abs(),(df.low-df.close.shift()).abs()],axis=1).max(axis=1)
    a=tr.ewm(alpha=1/n,adjust=False).mean()
    pdi=100*pd.Series(pdm,df.index).ewm(alpha=1/n,adjust=False).mean()/a
    mdi=100*pd.Series(mdm,df.index).ewm(alpha=1/n,adjust=False).mean()/a
    dx=100*(pdi-mdi).abs()/(pdi+mdi); return dx.ewm(alpha=1/n,adjust=False).mean(),pdi,mdi
def smalltrend(df):
    c=df.close; e20,e50=ema(c,20),ema(c,50); ax,pdi,mdi=adx(df)
    hi=df.high.rolling(10).max().shift(); lo=df.low.rolling(10).min().shift()
    up=(e20>e50)&(c>e20)&(ax>=25)&(pdi>mdi)&(c>hi); dn=(e20<e50)&(c<e20)&(ax>=25)&(mdi>pdi)&(c<lo)
    return up.astype(int)-dn.astype(int)
def donch(df,n=20):
    hi=df.high.rolling(n).max().shift(); lo=df.low.rolling(n).min().shift()
    return (df.close>hi).astype(int)-(df.close<lo).astype(int)
def levelbounce(df,k=5):
    # swing-level bounce: low within $2 of a recent swing low (k bars each side), closes back above, bullish w/ lower wick>=40%
    h,l,c,o=df.high,df.low,df.close,df.open
    swl=l.where(l==l.rolling(2*k+1,center=True).min()).shift(k).ffill()
    swh=h.where(h==h.rolling(2*k+1,center=True).max()).shift(k).ffill()
    rng=(h-l).replace(0,np.nan)
    up=(l<=swl+0.5)&(l>=swl-2)&(c>swl)&(c>o)&((np.minimum(o,c)-l)/rng>=.4)
    dn=(h>=swh-0.5)&(h<=swh+2)&(c<swh)&(c<o)&((h-np.maximum(o,c))/rng>=.4)
    return up.astype(int)-dn.astype(int)
def sniper(df):
    c=df.close; e50=ema(c,50); t=np.sign(ema(c,50)-ema(c,200))
    up=(t>0)&(df.low<=e50)&(c>e50)&(c>df.open); dn=(t<0)&(df.high>=e50)&(c<e50)&(c<df.open)
    return up.astype(int)-dn.astype(int)
def normal(df):
    t=np.sign(ema(df.close,50)-ema(df.close,200)); r=rsi(df.close,14)
    return ((t>0)&(r.shift()<45)&(r>=45)).astype(int)-((t<0)&(r.shift()>55)&(r<=55)).astype(int)
def scalp(df):
    return S_scalp(df)
import engine.strategies as S
S_scalp=S.scalping
def trendf(sig,df,mode):
    if mode=='none': return sig
    c=df.close
    t=np.sign(ema(c,50)-ema(c,200))
    return sig.where(sig==t,0)
STRATS={'smalltrend':smalltrend,'levelbounce':levelbounce,'sniper':sniper,'normal':normal,'scalping':scalp,'breakout20':donch}
rows=[]
for tf,df in TF.items():
    a=atr(df,14)
    for sn,f in STRATS.items():
        base=f(df)
        for tfm in ['none','ema50_200']:
            sig=trendf(base,df,tfm)
            for ms in [1.5,2,3]:
                for rr in [1.5,2,3]:
                    r=sim(df,sig,a*ms,a*ms*rr,hold=60)
                    i,o=stats(r[r.index<split]),stats(r[r.index>=split])
                    if i['n']<40 or o['n']<25: continue
                    rows.append(dict(tf=tf,s=sn,trend=tfm,sl=ms,rr=rr,inN=i['n'],inPF=i['pf'],inNet=i['net'],ooN=o['n'],ooPF=o['pf'],ooNet=o['net'],ooDD=o['dd']))
R=pd.DataFrame(rows); R.to_csv('grid_results.csv',index=False)
good=R[(R.inPF>=1.05)&(R.ooPF>=1.10)].sort_values('ooPF',ascending=False)
print('configs positive in BOTH periods:',len(good),'of',len(R))
print(good.groupby(['s']).head(4).to_string(index=False))
print('\nNO config positive in both for:',sorted(set(STRATS)-set(good.s)))
print('\nbest per strategy (by min(inPF,ooPF)):')
R['m']=R[['inPF','ooPF']].min(axis=1)
print(R.sort_values('m',ascending=False).groupby('s').head(1).to_string(index=False))
