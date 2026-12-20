import numpy as np, pandas as pd
class Sim:
    def __init__(s,m5):
        s.t=m5.index.values; s.o=m5.o.values; s.h=m5.h.values; s.l=m5.l.values; s.c=m5.c.values; s.sp=m5.sp.values
    def run(s, sigs, T, tfmin, maxhold_bars=864, limit_exp=48):
        """sigs: list of dict(i, side, sl, tp, [limit]); T: bar open times of signal TF.
        Market entry at next bar open; limit: wait limit_exp M5 bars for touch."""
        out=[]; busy=np.datetime64('1970-01-01')
        step=np.timedelta64(tfmin,'m')
        for g in sorted(sigs,key=lambda x:x['i']):
            t0=T[g['i']]+step
            if t0<busy: continue
            k=np.searchsorted(s.t,t0)
            if k>=len(s.o)-2: continue
            side=g['side']; sl=g['sl']; tp=g['tp']
            if 'limit' in g:
                lim=g['limit']; e=min(k+limit_exp,len(s.o))
                hit=(s.l[k:e]<=lim) if side>0 else (s.h[k:e]>=lim)
                # cancel if invalidation (price runs to tp side first) handled by caller via 'cancel' level
                if 'cancel' in g:
                    cz=(s.h[k:e]>=g['cancel']) if side>0 else (s.l[k:e]<=g['cancel'])
                    ci=np.argmax(cz) if cz.any() else 10**9
                else: ci=10**9
                if not hit.any(): continue
                hi=np.argmax(hit)
                if ci<hi: continue
                k=k+hi; entry=min(lim,s.o[k]) if side>0 else max(lim,s.o[k])
            else:
                entry=s.o[k]
            risk=(entry-sl)*side
            if risk<=0.3 or (tp-entry)*side<=0: continue
            e=min(k+maxhold_bars,len(s.o))
            if side>0: sh=s.l[k:e]<=sl; th=s.h[k:e]>=tp
            else: sh=s.h[k:e]>=sl; th=s.l[k:e]<=tp
            if 'limit' in g: th=th.copy(); th[0]=False   # fill bar: TP may have come before the fill
            si=np.argmax(sh) if sh.any() else 10**9; ti=np.argmax(th) if th.any() else 10**9
            if si==10**9 and ti==10**9: j=e-1; px=s.c[j]; res='T'
            elif si<=ti: j=k+si; px=sl; res='SL'
            else: j=k+ti; px=tp; res='TP'
            pnl=(px-entry)*side - max(s.sp[k],0.2)
            out.append((s.t[k],side,risk,pnl,res))
            busy=s.t[j]
        d=pd.DataFrame(out,columns=['t','side','risk','pnl','res'])
        return d
def sess(h):
    if 4<=h<11: return 'Asia 04-11'
    if 11<=h<16: return 'London 11-16'
    if 16<=h<21: return 'NY 16-21'
    return 'Late 21-04'
def pf(x):
    gw=x[x>0].sum(); gl=-x[x<0].sum(); return gw/gl if gl>0 else (99 if gw>0 else 0)
def summarize(d, months):
    if len(d)<5: return None
    d=d.copy(); d['hr']=(pd.to_datetime(d.t)+pd.Timedelta(hours=4)).dt.hour; d['ss']=d.hr.map(sess)
    med=d.t.iloc[len(d)//2]
    a=d[d.t<med]; b=d[d.t>=med]
    eq=d.pnl.cumsum().values; dd=(np.maximum.accumulate(eq)-eq).max()
    best=None
    for s_,g in d.groupby('ss'):
        if len(g)>=15:
            v=pf(g.pnl)
            if best is None or v>best[1]: best=(s_,v,len(g),g.pnl.sum())
    return dict(n=len(d),perm=len(d)/months,win=(d.pnl>0).mean()*100,pf=pf(d.pnl),net=d.pnl.sum(),dd=dd,
                pf1=pf(a.pnl),pf2=pf(b.pnl),buy=pf(d[d.side>0].pnl),sell=pf(d[d.side<0].pnl),
                best=best, sessions={s_:(len(g),pf(g.pnl),g.pnl.sum()) for s_,g in d.groupby('ss')})
