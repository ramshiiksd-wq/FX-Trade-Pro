import sys, pickle, time
from lib import *; from sim import *; import strats
m5=load_m5(); sim=Sim(m5)
h1=rs(m5,'1h'); h4=rs(m5,'4h'); d1=rs(m5,'1D')
months=(m5.index[-1]-m5.index[0]).days/30.4
ctxs={15:strats.Ctx(rs(m5,'15min'),15,h1,h4,d1), 60:strats.Ctx(h1,60,h1,h4,d1)}
res={}
only=sys.argv[1:] 
for name,(f,grp,tfs) in sorted(strats.REG.items()):
    if only and not any(o in name for o in only): continue
    for tf in tfs:
        t=time.time()
        try:
            sg=f(ctxs[tf]); d=sim.run(sg,ctxs[tf].T,tf)
            s=summarize(d,months)
        except Exception as e:
            print('ERR',name,tf,e); continue
        res[(name,tf)]=(grp,s,d)
        if s: print(f"{name[:40]:40s} {tf:3d}m n={s['n']:5d} win={s['win']:3.0f}% PF={s['pf']:.2f} net={s['net']:8.0f} pf1={s['pf1']:.2f} pf2={s['pf2']:.2f} ({time.time()-t:.0f}s)",flush=True)
        else: print(f"{name[:40]:40s} {tf:3d}m too few ({len(d)})",flush=True)
pickle.dump(res,open('res_'+('_'.join(only) if only else 'all')+'.pkl','wb'))
