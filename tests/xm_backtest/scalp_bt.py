import sys; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
import io,contextlib
with contextlib.redirect_stdout(io.StringIO()):
    from grid import adx as adx_fn
    from pro_filter import bias_array
from bt import *
import warnings; warnings.filterwarnings('ignore')
M1=load('/mnt/user-data/uploads/GOLD_M1_202608200431_202611250322.csv')
M5=load('/mnt/user-data/uploads/GOLD_M5_202507030555_202611250320.csv')
def sg(df,minv=6,chop=18,ext=1.5):
    c,o,h,l=df.close,df.open,df.high,df.low
    minutes=int((df.index[1]-df.index[0]).total_seconds()//60)
    b15=bias_array(df,'15min',15); 
    # 5M confirm: EMA20/50 of 5M bars
    b5=bias_array_ema(df,'5min',5)
    e9,e21=ema(c,9),ema(c,21); r=rsi(c,14); macd=ema(c,12)-ema(c,26); hist=macd-ema(macd,9)
    a=atr(df,14); ax,_,_=adx_fn(df)
    p3h=h.shift().rolling(3).max(); p3l=l.shift().rolling(3).min()
    buys=(b15>0).astype(int)+(b5>0)+(e9>e21)+((r>52)&(r<75))+(hist>0)+(c>p3h)
    sells=(b15<0).astype(int)+(b5<0)+(e9<e21)+((r<48)&(r>25))+(hist<0)+(c<p3l)
    notext=(c-e21).abs()<=a*ext
    buy=(buys>=minv)&(buys>sells)&(ax>=chop)&notext&(r<=70)&(b15>=0)&(b5>=0)
    sell=(sells>=minv)&(sells>buys)&(ax>=chop)&notext&(r>=30)&(b15<=0)&(b5<=0)
    return buy.astype(int)-sell.astype(int),a
def bias_array_ema(df,rule,minutes,fast=20,slow=50):
    AGG={'open':'first','high':'max','low':'min','close':'last','tickvol':'sum','spread':'last'}
    h=df.resample(rule).agg(AGG).dropna(); s=np.sign(ema(h.close,fast)-ema(h.close,slow))
    av=s.copy(); av.index=av.index+pd.Timedelta(minutes=minutes)
    step=df.index[1]-df.index[0]; T=df.index+step
    out=pd.merge_asof(pd.DataFrame({'T':T}),pd.DataFrame({'T':av.index,'v':av.values}),on='T'); return out['v'].fillna(0).values
if __name__=='__main__':
    rows=[]
    for name,df,sp in [('M1',M1,pd.Timestamp('2026-10-08')),('M5',M5,pd.Timestamp('2026-02-15'))]:
        b4=bias_array(df,'4h',240); b1=bias_array(df,'1h',60)
        for minv in [6,5]:
            sig,a=sg(df,minv)
            for flt,t in [('none',None),('h1',b1),('h4',b4)]:
                s2=sig if t is None else sig.where(sig.values==t,0)
                for mult,lo,hi,rr in [(3,6,24,3),(3,6,24,2),(2,4,24,2),(4,8,40,2),(4,8,40,3)]:
                    sl=np.clip(a.values*mult,lo,hi)
                    r=sim(df,s2,sl,sl*rr,hold=240)
                    i,o=stats(r[r.index<sp]),stats(r[r.index>=sp])
                    rows.append(dict(tf=name,votes=minv,trend=flt,sl=f'{mult}xATR[{lo},{hi}]',rr=rr,inN=i.get('n',0),inPF=i.get('pf',0),ooN=o.get('n',0),ooPF=o.get('pf',0),ooNet=o.get('net',0)))
    D=pd.DataFrame(rows); D.to_csv('scalp_results.csv',index=False); pd.set_option('display.width',200)
    print(D[(D.sl=='3xATR[6,24]')&(D.rr==3)].to_string(index=False))
    D['m']=D[['inPF','ooPF']].min(axis=1); print(D[(D.inN>=30)&(D.ooN>=25)].sort_values('m',ascending=False).head(8).to_string(index=False))
