import sys; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
import io,contextlib
with contextlib.redirect_stdout(io.StringIO()):
    from grid import *
from pro_filter import bias_array
import numpy as np
m15=M15=TF['M15']
b4=bias_array(m15,'4h',240); b1=bias_array(m15,'1h',60)
rows=[]
for sn,f in [('levelbounce',levelbounce),('sniper',sniper),('normal',normal),('smalltrend',smalltrend),('scalping',scalp)]:
    base=f(m15); a=atr(m15,14)
    for nm,t in [('none',None),('h1',b1),('h4',b4)]:
        sig=base if t is None else base.where(base.values==t,0)
        for ms,rr in [(2,2),(3,2),(3,3)]:
            r=sim(m15,sig,a*ms,a*ms*rr,hold=60); i,o=stats(r[r.index<split]),stats(r[r.index>=split])
            rows.append(dict(s=sn,trend=nm,sl=ms,rr=rr,inN=i['n'],inPF=i['pf'],ooN=o['n'],ooPF=o['pf'],ooNet=o['net']))
D=pd.DataFrame(rows); pd.set_option('display.width',200); D.to_csv('h4_modes.csv',index=False)
print(D[D.sl==3][D.rr==2].to_string(index=False))
