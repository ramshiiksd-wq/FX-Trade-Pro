import sys; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
import io,contextlib
with contextlib.redirect_stdout(io.StringIO()):
    from grid import adx as adx_fn
    from pro_filter import bias_array
from bt import *
import warnings; warnings.filterwarnings('ignore')
AGG={'open':'first','high':'max','low':'min','close':'last','tickvol':'sum','spread':'last'}
M15=load('/mnt/user-data/uploads/GOLD_M15_202301030100_202611250315.csv')
def bias(df,rule,minutes):  # sign(ema50-ema200) of the higher timeframe from closed bars
    return bias_array(df,rule,minutes)
def normal_votes(df,pullback=True,pct=65,use_h1=True,adxmin=20):
    c,o,h,l,v=df.close,df.open,df.high,df.low,df.tickvol
    e20,e50,e200=ema(c,20),ema(c,50),ema(c,200); r=rsi(c,14)
    macd=ema(c,12)-ema(c,26); hist=macd-ema(macd,9)
    a=atr(df,14); ax,pdi,mdi=adx_fn(df)
    tp=(h+l+c)/3; vw=(tp*v).rolling(72).sum()/v.rolling(72).sum()
    h1=bias(df,'1h',60); m30=bias(df,'30min',30)
    n=len(df); lo=l.shift(); 
    pl=l.rolling(20).min().shift(1); ph=h.rolling(20).max().shift(1)
    bs=((l<pl)&(c>pl)).rolling(3).max()>0; ss=((h>ph)&(c<ph)).rolling(3).max()>0
    # FVG in last 8 bars
    bf=pd.Series(False,df.index); sf=bf.copy()
    for k in range(0,8):
        a_h=h.shift(k+2); c_l=l.shift(k); a_l=l.shift(k+2); c_h=h.shift(k)
        bf|=((c_l-a_h)>=a*.3)&(c>a_h); sf|=((a_l-c_h)>=a*.3)&(c<a_l)
    smc_b=(bs&~ss)|(~bs&~ss&bf&~sf); smc_s=(ss&~bs)|(~bs&~ss&sf&~bf)
    buys=(h1>0).astype(int)+(m30>0)+(e50>e200)+(c>e50)+(c>e200)+(c>vw)+((r>50)&(r<70))+(hist>0)+((ax>=20)&(pdi>mdi))+smc_b
    sells=(h1<0).astype(int)+(m30<0)+(e50<e200)+(c<e50)+(c<e200)+(c<vw)+((r<50)&(r>30))+(hist<0)+((ax>=20)&(mdi>pdi))+smc_s
    need=int(np.ceil(10*pct/100))
    zhi=np.maximum(e20,e50)+a*.35; zlo=np.minimum(e20,e50)-a*.35
    bpull=((l<=zhi).rolling(3).max()>0)&(c>o)&(c>=e20); spull=((h>=zlo).rolling(3).max()>0)&(c<o)&(c<=e20)
    bok=((c-e20)<=a*1.25)&(bpull|(smc_b&(c>o))); sok=((e20-c)<=a*1.25)&(spull|(smc_s&(c<o)))
    if not pullback: bok=sok=True
    hb=(h1>=0) if use_h1 else True; hs=(h1<=0) if use_h1 else True
    buy=(buys>=need)&(buys>sells)&hb&(ax>=adxmin)&bok; sell=(sells>=need)&(sells>buys)&hs&(ax>=adxmin)&sok
    sig=buy.astype(int)-sell.astype(int)
    return sig,a,l.rolling(8).min(),h.rolling(8).max()
def sl_tp(df,sig,a,rl,rh,mult=2.0,cap=14,minr=4.0,rr=3.0):
    c=df.close.values; n=len(df); sl=np.full(n,np.nan); tp=np.full(n,np.nan)
    for i in np.where(sig.values!=0)[0]:
        if np.isnan(a.values[i]): continue
        sd=min(max(a.values[i]*mult,4.0),cap)
        if sig.values[i]>0: sw=max(c[i]-sd,min(rl.values[i]-1.2,c[i]-minr)); risk=max(c[i]-sw,minr)
        else: sw=min(c[i]+sd,max(rh.values[i]+1.2,c[i]+minr)); risk=max(sw-c[i],minr)
        sl[i]=risk; tp[i]=risk*rr
    return sl,tp
if __name__=='__main__':
    split=pd.Timestamp('2025-07-01'); rows=[]
    b4=bias(M15,'4h',240)
    for pull in [True,False]:
      for pct in [65,50,80]:
        sig,a,rl,rh=normal_votes(M15,pullback=pull,pct=pct)
        for h4 in [False,True]:
            s2=sig.where(sig.values==b4,0) if h4 else sig
            for mult,cap,rr in [(2,14,3),(2,14,1.5),(3,40,2),(3,40,3),(2,30,2)]:
                sl,tp=sl_tp(M15,s2,a,rl,rh,mult,cap,4.0,rr)
                r=sim(M15,s2,sl,tp,hold=96); i,o=stats(r[r.index<split]),stats(r[r.index>=split])
                rows.append(dict(pull=pull,pct=pct,h4=h4,mult=mult,cap=cap,rr=rr,inN=i.get('n',0),inPF=i.get('pf',0),ooN=o.get('n',0),ooPF=o.get('pf',0),ooNet=o.get('net',0),ooDD=o.get('dd',0)))
    D=pd.DataFrame(rows); pd.set_option('display.width',200); D.to_csv('normal_results.csv',index=False)
    print(D[(D.pull==True)&(D.pct==65)].to_string(index=False)); 
    D['m']=D[['inPF','ooPF']].min(axis=1); print(D[(D.inN>=60)&(D.ooN>=40)].sort_values('m',ascending=False).head(10).to_string(index=False))
