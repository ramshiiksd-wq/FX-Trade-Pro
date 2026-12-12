import sys; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
import io,contextlib
with contextlib.redirect_stdout(io.StringIO()):
    from grid import adx as adx_fn
from bt import *
import warnings; warnings.filterwarnings('ignore')
AGG={'open':'first','high':'max','low':'min','close':'last','tickvol':'sum','spread':'last'}
M5=load('/mnt/user-data/uploads/GOLD_M5_202507030555_202611250320.csv')
def avail(df,rule,minutes):
    h=df.resample(rule).agg(AGG).dropna(); h=h.copy(); h['avail']=h.index+pd.Timedelta(minutes=minutes); return h
def asof(h,col_series,T):
    d=pd.DataFrame({'T':h['avail'].values,'v':col_series.values})
    out=pd.merge_asof(pd.DataFrame({'T':T}),d,on='T'); return out['v'].values
T=(M5.index+pd.Timedelta(minutes=5)).values
H4,H1,M15=avail(M5,'4h',240),avail(M5,'1h',60),avail(M5,'15min',15)
def feat():
    f={}
    f['h4bull']=asof(H4,H4.close>ema(H4.close,50),T)==1; f['h4bear']=asof(H4,H4.close<ema(H4.close,50),T)==1
    e50,e200=ema(H1.close,50),ema(H1.close,200); ax1,_,_=adx_fn(H1)
    f['h1bull']=asof(H1,(e50>e200)&(H1.close>e50),T)==1; f['h1bear']=asof(H1,(e50<e200)&(H1.close<e50),T)==1; f['h1adx']=asof(H1,ax1,T)
    e20,e50m=ema(M15.close,20),ema(M15.close,50); ax,_,_=adx_fn(M15)
    f['m15bull']=asof(M15,(e20>e50m)&(M15.close>e20),T)==1; f['m15bear']=asof(M15,(e20<e50m)&(M15.close<e20),T)==1
    f['m15adx']=asof(M15,ax,T); f['m15atr']=asof(M15,atr(M15,14),T)
    return f
F=feat()
c,o,h,l=M5.close,M5.open,M5.high,M5.low
e21,e20=ema(c,21),ema(c,20); a5=atr(M5,14); r5=rsi(c,14); body=(c-o).abs(); m15atr=pd.Series(F['m15atr'],M5.index)
def sniper(adx15=22,adx1=18,pull=0.15,bodyk=0.35):
    ok=(F['m15atr']>0.2)&(F['m15adx']>=adx15)&(F['h1adx']>=adx1)
    bull=ok&F['h4bull']&F['h1bull']&F['m15bull']; bear=ok&F['h4bear']&F['h1bear']&F['m15bear']
    dip=(l<=e21+pull*m15atr)|(l.shift()<=e21.shift()+pull*m15atr)
    ral=(h>=e21-pull*m15atr)|(h.shift()>=e21.shift()-pull*m15atr)
    b=bull&dip&(c>o)&(c>e20)&(body>=bodyk*a5)&(r5>=45)&(r5<=68)
    s=bear&ral&(c<o)&(c<e20)&(body>=bodyk*a5)&(r5>=32)&(r5<=55)
    return b.astype(int)-s.astype(int)
if __name__=='__main__':
    sp=pd.Timestamp('2026-02-15'); rows=[]
    for adx15,adx1 in [(22,18),(24,20),(18,15),(28,22)]:
        sig=sniper(adx15,adx1)
        for mult,rr in [(2,3),(2,2),(3,2),(3,3),(1.5,3)]:
            sl=np.clip(mult*m15atr.values,5,30); 
            r=sim(M5,sig,sl,sl*rr,hold=288)
            i,o_=stats(r[r.index<sp]),stats(r[r.index>=sp])
            rows.append(dict(adx15=adx15,adx1=adx1,mult=mult,rr=rr,inN=i.get('n',0),inPF=i.get('pf',0),inNet=i.get('net',0),ooN=o_.get('n',0),ooPF=o_.get('pf',0),ooNet=o_.get('net',0)))
    D=pd.DataFrame(rows); pd.set_option('display.width',200); print(D.to_string(index=False)); D.to_csv('sniper_results.csv',index=False)
