import sys; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
from eval_pro import *
from engine.indicators import ema
AGG={'open':'first','high':'max','low':'min','close':'last','tickvol':'sum','spread':'last'}
def bias_array(df,rule,minutes):
    # sign(ema50-ema200) of resampled bars, available only after the bar closed
    h=df.resample(rule).agg(AGG).dropna(); s=np.sign(ema(h.close,50)-ema(h.close,200))
    avail=s.copy(); avail.index=avail.index+pd.Timedelta(minutes=minutes)
    step=(df.index[1]-df.index[0])
    T=df.index+step
    out=pd.merge_asof(pd.DataFrame({'T':T}),pd.DataFrame({'T':avail.index,'v':avail.values}),on='T')
    return out['v'].fillna(0).values
B={}
def filt_factory(kind):
    def f(df,N,d):
        key=(id(df),kind)
        if key not in B: B[key]=bias_array(df,'1h' if kind=='h1' else '4h',60 if kind=='h1' else 240)
        v=B[key][N]; return (v>0)==(d=='BUY') and v!=0
    return f
rows=[]
for nm in NAMES:
    for kind in ['none','h1','h4']:
        for R in [1.5,2,3]:
            i,o,tf=run(nm,R,30,filt=None if kind=='none' else filt_factory(kind))
            rows.append(dict(s=NAMES[nm],trend=kind,R=R,inN=i.get('n',0),inPF=i.get('pf',0),inNet=i.get('net',0),ooN=o.get('n',0),ooPF=o.get('pf',0),ooNet=o.get('net',0)))
D=pd.DataFrame(rows); pd.set_option('display.width',200); D.to_csv('pro_filter_results.csv',index=False)
print(D[D.R==2].to_string(index=False))
