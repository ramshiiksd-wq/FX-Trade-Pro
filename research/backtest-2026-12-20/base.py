import pickle, numpy as np
from lib import *; from sim import *; import strats
m5=load_m5(); sim=Sim(m5); h1=rs(m5,'1h'); h4=rs(m5,'4h'); d1=rs(m5,'1D')
months=(m5.index[-1]-m5.index[0]).days/30.4
print('price',m5.c.iloc[0],'->',m5.c.iloc[-1])
for tf,df in ((15,rs(m5,'15min')),(60,h1)):
    x=strats.Ctx(df,tf,h1,h4,d1); rng=np.random.default_rng(1)
    for nm,side_fn in (('random BUY',lambda i:1),('random SELL',lambda i:-1),('random with 4H trend',lambda i:int(x.h4b[i]) or 1)):
        pfs=[]
        for rep in range(5):
            idx=sorted(rng.choice(np.arange(210,x.N),size=x.N//10,replace=False))
            sg=[strats.atrsl(x,i,side_fn(i)) for i in idx]
            d=sim.run(sg,x.T,tf); pfs.append(pf(d.pnl))
        print(tf,nm,'PF avg %.2f'%np.mean(pfs), ['%.2f'%p for p in pfs])
