import numpy as np, pandas as pd
from lib import *
class Ctx:
    def __init__(s, df, tfmin, h1, h4, d1):
        s.df=df; s.tf=tfmin
        s.O,s.H,s.L,s.C,s.V=[df[k].values for k in 'o h l c v'.split()]
        s.T=df.index.values; s.N=len(s.C)
        s.atr=atr(s.H,s.L,s.C,14); s.e20=ema(s.C,20); s.e50=ema(s.C,50); s.e200=ema(s.C,200)
        s.rsi=rsi(s.C,14)
        idx=df.index
        s.dub=(idx+pd.Timedelta(hours=4))
        s.dh=s.dub.hour.values; s.dm=s.dub.minute.values
        ny=idx.tz_localize('UTC').tz_convert('America/New_York'); s.nyh=ny.hour.values; s.nym=ny.minute.values
        s.nyday=np.array(ny.date)
        ld=idx.tz_localize('UTC').tz_convert('Europe/London'); s.ldh=ld.hour.values
        s.wd=s.dub.weekday.values
        # higher TF trend (EMA50 vs 200) known at close
        def mapb(hdf,hours):
            b=pd.Series(np.sign(ema(hdf.c.values,50)-ema(hdf.c.values,200)),index=hdf.index+pd.Timedelta(hours=hours))
            return b.reindex(idx+pd.Timedelta(minutes=tfmin),method='ffill').fillna(0).values
        s.h1b=mapb(h1,1); s.h4b=mapb(h4,4)
        # previous day (server day ~ UTC) high/low/close + pivots
        d=d1.copy(); pd_=d.shift(1)
        m=pd_.reindex(idx.floor('D')).values
        s.pdh=m[:,1]; s.pdl=m[:,2]; s.pdc=m[:,3]
        s.piv=(s.pdh+s.pdl+s.pdc)/3; s.r1=2*s.piv-s.pdl; s.s1=2*s.piv-s.pdh
        s.dayo=d.o.reindex(idx.floor('D')).values
        # daily VWAP (tick volume) reset each UTC day
        tp=(s.H+s.L+s.C)/3; day=idx.floor('D')
        pv=pd.Series(tp*s.V).groupby(day).cumsum().values; vv=pd.Series(s.V).groupby(day).cumsum().values
        s.vwap=pv/np.where(vv==0,1,vv)
        # fractal swings (2 each side) - confirmed 2 bars later
        H,L=s.H,s.L
        s.swh=np.zeros(s.N,bool); s.swl=np.zeros(s.N,bool)
        for i in range(2,s.N-2):
            if H[i]>=H[i-2:i+3].max(): s.swh[i]=True
            if L[i]<=L[i-2:i+3].min(): s.swl[i]=True
def S(i,side,sl,tp=None,rr=2.0,C=None,**kw):
    e=C[i]
    if tp is None: tp=e+side*rr*abs(e-sl)
    d=dict(i=i,side=side,sl=sl,tp=tp); d.update(kw); return d
def atrsl(x,i,side,m=1.5,rr=2.0):
    return S(i,side,x.C[i]-side*m*x.atr[i],rr=rr,C=x.C)
def last_swings(x,i,kind,count=2,minage=2):
    arr=x.swh if kind=='h' else x.swl
    js=[]; j=i-minage
    while j>=max(2,i-200) and len(js)<count:
        if arr[j]: js.append(j)
        j-=1
    return js
REG={}
def strat(name,group,tfs=(15,60)):
    def w(f): REG[name]=(f,group,tfs); return f
    return w
# ---------------- smart money ----------------
@strat('02 FVG 50% (CE) with trend','SMC')
def ce(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        if x.L[i]>x.H[i-2] and x.L[i]-x.H[i-2]>=0.3*a and x.h4b[i]>0:
            lo,hi=x.H[i-2],x.L[i]; mid=(lo+hi)/2
            out.append(dict(i=i,side=1,limit=mid,sl=lo-0.5*a,tp=mid+2*(mid-(lo-0.5*a)),cancel=x.C[i]+3*a))
        if x.H[i]<x.L[i-2] and x.L[i-2]-x.H[i]>=0.3*a and x.h4b[i]<0:
            lo,hi=x.H[i],x.L[i-2]; mid=(lo+hi)/2
            out.append(dict(i=i,side=-1,limit=mid,sl=hi+0.5*a,tp=mid-2*((hi+0.5*a)-mid),cancel=x.C[i]-3*a))
    return out
@strat('03 Balanced Price Range','SMC')
def bpr(x):
    out=[]; bull=[]; bear=[]
    for i in range(210,x.N):
        a=x.atr[i]
        if x.L[i]>x.H[i-2]: bull.append((i,x.H[i-2],x.L[i]))
        if x.H[i]<x.L[i-2]: bear.append((i,x.H[i],x.L[i-2]))
        bull=[g for g in bull if i-g[0]<=20]; bear=[g for g in bear if i-g[0]<=20]
        # new bearish gap overlapping an earlier bullish gap -> sell retest of overlap
        if bear and bear[-1][0]==i:
            for g in bull:
                lo=max(g[1],bear[-1][1]); hi=min(g[2],bear[-1][2])
                if hi>lo and g[0]<i:
                    out.append(dict(i=i,side=-1,limit=lo,sl=hi+0.5*a,tp=lo-2*(hi+0.5*a-lo),cancel=x.C[i]-3*a)); break
        if bull and bull[-1][0]==i:
            for g in bear:
                lo=max(g[1],bull[-1][1]); hi=min(g[2],bull[-1][2])
                if hi>lo and g[0]<i:
                    out.append(dict(i=i,side=1,limit=hi,sl=lo-0.5*a,tp=hi+2*(hi-(lo-0.5*a)),cancel=x.C[i]+3*a)); break
    return out
@strat('04 Premium/Discount 0.5 + BOS','SMC')
def pdisc(x):
    out=[]
    for i in range(210,x.N):
        hs=last_swings(x,i,'h',1); ls=last_swings(x,i,'l',1)
        if not hs or not ls: continue
        hi,lo=x.H[hs[0]],x.L[ls[0]]; mid=(hi+lo)/2
        # bullish BOS: close breaks last swing high while we were in discount within last 10 bars
        if x.C[i]>hi and x.C[i-1]<=hi and x.L[i-10:i].min()<mid and x.h1b[i]>0:
            out.append(S(i,1,lo-0.2*x.atr[i],C=x.C))
        if x.C[i]<lo and x.C[i-1]>=lo and x.H[i-10:i].max()>mid and x.h1b[i]<0:
            out.append(S(i,-1,hi+0.2*x.atr[i],C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=4*x.atr[o['i']]]
@strat('08 Prev-day high/low sweep','SMC')
def pdsweep(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        if np.isnan(x.pdh[i]): continue
        if x.H[i]>x.pdh[i]+0.1*a and x.C[i]<x.pdh[i] and x.C[i]<x.O[i]: out.append(S(i,-1,x.H[i]+0.2*a,C=x.C))
        if x.L[i]<x.pdl[i]-0.1*a and x.C[i]>x.pdl[i] and x.C[i]>x.O[i]: out.append(S(i,1,x.L[i]-0.2*a,C=x.C))
    return out
@strat('09 Turtle Soup (20-bar false break)','SMC')
def turtle(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]; hh=x.H[i-20:i].max(); ll=x.L[i-20:i].min()
        if x.H[i]>hh and x.C[i]<hh: out.append(S(i,-1,x.H[i]+0.2*a,C=x.C))
        if x.L[i]<ll and x.C[i]>ll: out.append(S(i,1,x.L[i]-0.2*a,C=x.C))
    return out
@strat('10 Equal highs/lows grab','SMC')
def eqhl(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',2)
        if len(hs)==2 and abs(x.H[hs[0]]-x.H[hs[1]])<=0.15*a:
            lvl=max(x.H[hs[0]],x.H[hs[1]])
            if x.H[i]>lvl and x.C[i]<lvl: out.append(S(i,-1,x.H[i]+0.2*a,C=x.C))
        ls=last_swings(x,i,'l',2)
        if len(ls)==2 and abs(x.L[ls[0]]-x.L[ls[1]])<=0.15*a:
            lvl=min(x.L[ls[0]],x.L[ls[1]])
            if x.L[i]<lvl and x.C[i]>lvl: out.append(S(i,1,x.L[i]-0.2*a,C=x.C))
    return out
@strat('11 Judas swing (London/NY open fade)','SMC',(15,))
def judas(x):
    out=[]; 
    for i in range(210,x.N):
        # at 30 min after London open (08:00 London) / NY open (09:30 NY): if first move took prior Asia high/low and reversed
        if (x.ldh[i]==8 and x.dm[i]==15) or (x.nyh[i]==9 and x.nym[i]==45):
            a=x.atr[i]; w=x.H[i-24:i-2]; wl=x.L[i-24:i-2]
            hh,ll=w.max(),wl.min()
            seg_h=x.H[i-2:i+1].max(); seg_l=x.L[i-2:i+1].min()
            if seg_h>hh and x.C[i]<hh: out.append(S(i,-1,seg_h+0.2*a,C=x.C))
            elif seg_l<ll and x.C[i]>ll: out.append(S(i,1,seg_l-0.2*a,C=x.C))
    return out
@strat('12 Sweep + MSS + FVG','SMC')
def mss(x):
    out=[]; st={}
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',1); ls=last_swings(x,i,'l',1)
        if not hs or not ls: continue
        # bearish: in last 12 bars a sweep of a swing high, then close below the most recent swing low (MSS) with a bearish FVG
        sh=x.H[hs[0]]; sl_=x.L[ls[0]]
        if x.C[i]<sl_ and x.C[i-1]>=sl_:
            k=i-12+int(np.argmax(x.H[i-12:i+1])); top=x.H[k]
            prior=x.H[max(0,k-40):k-2].max() if k-2>max(0,k-40) else 1e9
            if top>prior:
                for j in range(i,k+1,-1):
                    if x.H[j]<x.L[j-2]:
                        lo,hi=x.H[j],x.L[j-2]; out.append(dict(i=i,side=-1,limit=lo,sl=top+0.2*a,tp=lo-2*(top+0.2*a-lo),cancel=x.C[i]-3*a)); break
        if x.C[i]>sh and x.C[i-1]<=sh:
            k=i-12+int(np.argmin(x.L[i-12:i+1])); bot=x.L[k]
            prior=x.L[max(0,k-40):k-2].min() if k-2>max(0,k-40) else -1e9
            if bot<prior:
                for j in range(i,k+1,-1):
                    if x.L[j]>x.H[j-2]:
                        lo,hi=x.H[j-2],x.L[j]; out.append(dict(i=i,side=1,limit=hi,sl=bot-0.2*a,tp=hi+2*(hi-(bot-0.2*a)),cancel=x.C[i]+3*a)); break
    return [o for o in out if abs(o['limit']-o['sl'])<=5*x.atr[o['i']]]
@strat('13 CHoCH + Order Block','SMC')
def choch(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',2); ls=last_swings(x,i,'l',2)
        if len(hs)<2 or len(ls)<2: continue
        downtrend=x.H[hs[0]]<x.H[hs[1]] and x.L[ls[0]]<x.L[ls[1]]
        uptrend=x.H[hs[0]]>x.H[hs[1]] and x.L[ls[0]]>x.L[ls[1]]
        if downtrend and x.C[i]>x.H[hs[0]] and x.C[i-1]<=x.H[hs[0]]:
            # OB = last bearish candle before the up-move
            for j in range(i-1,max(i-15,1),-1):
                if x.C[j]<x.O[j]:
                    out.append(dict(i=i,side=1,limit=x.H[j],sl=x.L[j]-0.2*a,tp=x.H[j]+2*(x.H[j]-x.L[j]+0.2*a),cancel=x.C[i]+3*a)); break
        if uptrend and x.C[i]<x.L[ls[0]] and x.C[i-1]>=x.L[ls[0]]:
            for j in range(i-1,max(i-15,1),-1):
                if x.C[j]>x.O[j]:
                    out.append(dict(i=i,side=-1,limit=x.L[j],sl=x.H[j]+0.2*a,tp=x.L[j]-2*(x.H[j]+0.2*a-x.L[j]),cancel=x.C[i]-3*a)); break
    return [o for o in out if 0.3*x.atr[o['i']]<=abs(o['limit']-o['sl'])<=4*x.atr[o['i']]]
@strat('15 Breaker block retest','SMC')
def breaker(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',1); ls=last_swings(x,i,'l',1)
        if not hs or not ls: continue
        # bullish breaker: price swept a low (ls) then broke swing high (hs) that was after; the last up-candle before the sweep low = breaker
        if x.C[i]>x.H[hs[0]] and x.C[i-1]<=x.H[hs[0]] and ls[0]<hs[0]:
            for j in range(ls[0]-1,max(ls[0]-10,1),-1):
                if x.C[j]>x.O[j]:
                    out.append(dict(i=i,side=1,limit=x.H[j],sl=x.L[ls[0]]-0.2*a,tp=x.H[j]+2*(x.H[j]-x.L[ls[0]]+0.2*a),cancel=x.C[i]+3*a)); break
        if x.C[i]<x.L[ls[0]] and x.C[i-1]>=x.L[ls[0]] and hs[0]<ls[0]:
            for j in range(hs[0]-1,max(hs[0]-10,1),-1):
                if x.C[j]<x.O[j]:
                    out.append(dict(i=i,side=-1,limit=x.L[j],sl=x.H[hs[0]]+0.2*a,tp=x.L[j]-2*(x.H[hs[0]]+0.2*a-x.L[j]),cancel=x.C[i]-3*a)); break
    return [o for o in out if 0.3*x.atr[o['i']]<=abs(o['limit']-o['sl'])<=5*x.atr[o['i']] and (o['limit']-x.C[o['i']])*o['side']<0]
@strat('16 Unicorn (breaker + FVG)','SMC')
def unicorn(x):
    br=breaker(x); out=[]
    for o in br:
        i=o['i']; side=o['side']
        for j in range(i,i-8,-1):
            if side>0 and x.L[j]>x.H[j-2] and x.H[j-2]<=o['limit']<=x.L[j]+x.atr[i]: out.append(o); break
            if side<0 and x.H[j]<x.L[j-2] and x.H[j]-x.atr[i]<=o['limit']<=x.L[j-2]: out.append(o); break
    return out
@strat('18 ICT Silver Bullet','SMC',(15,))
def silver(x):
    out=[]
    for i in range(210,x.N):
        win=(x.nyh[i]==3) or (x.nyh[i]==10) or (x.nyh[i]==14)
        if not win: continue
        a=x.atr[i]
        if x.L[i]>x.H[i-2] and x.L[i]-x.H[i-2]>=0.2*a and x.h1b[i]>0:
            out.append(dict(i=i,side=1,limit=x.L[i],sl=x.L[i-2]-0.2*a,tp=x.L[i]+2*(x.L[i]-x.L[i-2]+0.2*a),cancel=x.C[i]+3*a))
        if x.H[i]<x.L[i-2] and x.L[i-2]-x.H[i]>=0.2*a and x.h1b[i]<0:
            out.append(dict(i=i,side=-1,limit=x.H[i],sl=x.H[i-2]+0.2*a,tp=x.H[i]-2*(x.H[i-2]+0.2*a-x.H[i]),cancel=x.C[i]-3*a))
    return out
@strat('19 NY opening range breakout (30m)','Session',(15,))
def nyorb(x):
    out=[]; done=set()
    for i in range(210,x.N):
        if x.nyh[i]==10 and x.nym[i]>=0 and x.nym[i]<=45:
            day=x.nyday[i]
            if day in done: continue
            # opening range = bars starting 9:30 and 9:45
            k=i-1
            while k>i-4 and not (x.nyh[k]==9 and x.nym[k]==30): k-=1
            if not (x.nyh[k]==9 and x.nym[k]==30): continue
            hi=x.H[k:k+2].max(); lo=x.L[k:k+2].min()
            if x.C[i]>hi: out.append(S(i,1,lo,C=x.C)); done.add(day)
            elif x.C[i]<lo: out.append(S(i,-1,hi,C=x.C)); done.add(day)
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=4*x.atr[o['i']]]
@strat('20 Midnight-open bias','Session',(15,))
def midnight(x):
    out=[]; mo=None; done=set()
    for i in range(210,x.N):
        if x.nyh[i]==0 and x.nym[i]==0: mo=x.O[i]
        if mo is None: continue
        if 8<=x.nyh[i]<=11 and x.nyday[i] not in done:
            a=x.atr[i]
            if x.h1b[i]>0 and x.L[i]<mo and x.C[i]>mo: out.append(S(i,1,x.L[i]-0.3*a,C=x.C)); done.add(x.nyday[i])
            elif x.h1b[i]<0 and x.H[i]>mo and x.C[i]<mo: out.append(S(i,-1,x.H[i]+0.3*a,C=x.C)); done.add(x.nyday[i])
    return out
@strat('01 OTE Fib 0.61-0.79 + FVG (confirm)','SMC')
def ote(x):
    out=[]
    for p in range(230,x.N-3):
        a=x.atr[p]
        for side in (1,-1):
            if side>0:
                if not x.swh[p]: continue
                q=p-30+int(np.argmin(x.L[p-30:p+1])); top=x.H[p]; size=top-x.L[q]
            else:
                if not x.swl[p]: continue
                q=p-30+int(np.argmax(x.H[p-30:p+1])); top=x.L[p]; size=x.H[q]-top
            if q>=p or size<3*a: continue
            z61=top-side*0.61*size; z79=top-side*0.79*size
            fv=None
            for j in range(q+2,p+1):
                if side>0 and x.L[j]>x.H[j-2] and x.L[j]>=z79 and x.H[j-2]<=z61: fv=(x.H[j-2],x.L[j]);break
                if side<0 and x.H[j]<x.L[j-2] and x.H[j]<=z79 and x.L[j-2]>=z61: fv=(x.H[j],x.L[j-2]);break
            if fv is None: continue
            sl=(min(z79,fv[0]) if side>0 else max(z79,fv[1]))-side*0.1*a
            for i in range(p+3,min(p+3+48,x.N)):
                if (side>0 and x.H[i]>top) or (side<0 and x.L[i]<top): break
                if (side>0 and x.C[i]<sl) or (side<0 and x.C[i]>sl): break
                if (side>0 and x.L[i]<=z61 and x.C[i]>z61 and x.C[i]>x.O[i]) or (side<0 and x.H[i]>=z61 and x.C[i]<z61 and x.C[i]<x.O[i]):
                    out.append(S(i,side,sl,C=x.C)); break
    return out
# ---------------- price action ----------------
def body(x,i): return abs(x.C[i]-x.O[i])
def rng(x,i): return x.H[i]-x.L[i]
@strat('23 Pin bar at swing level','Price action')
def pinbar(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]; r=rng(x,i)
        if r<0.8*a: continue
        up=x.H[i]-max(x.O[i],x.C[i]); dn=min(x.O[i],x.C[i])-x.L[i]
        ll=x.L[i-20:i].min(); hh=x.H[i-20:i].max()
        if dn>=0.6*r and body(x,i)<=0.3*r and x.L[i]<=ll+0.2*a: out.append(S(i,1,x.L[i]-0.1*a,C=x.C))
        if up>=0.6*r and body(x,i)<=0.3*r and x.H[i]>=hh-0.2*a: out.append(S(i,-1,x.H[i]+0.1*a,C=x.C))
    return out
@strat('24 Morning / evening star','Price action')
def star(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        if body(x,i-2)>=0.8*a and x.C[i-2]<x.O[i-2] and body(x,i-1)<=0.3*a and x.C[i]>x.O[i] and x.C[i]>(x.O[i-2]+x.C[i-2])/2:
            out.append(S(i,1,min(x.L[i-2:i+1])-0.1*a,C=x.C))
        if body(x,i-2)>=0.8*a and x.C[i-2]>x.O[i-2] and body(x,i-1)<=0.3*a and x.C[i]<x.O[i] and x.C[i]<(x.O[i-2]+x.C[i-2])/2:
            out.append(S(i,-1,max(x.H[i-2:i+1])+0.1*a,C=x.C))
    return out
@strat('25 Three soldiers / crows','Price action')
def soldiers(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        if all(x.C[j]>x.O[j] and body(x,j)>=0.5*a and x.C[j]>x.C[j-1] for j in (i-2,i-1,i)) and x.h1b[i]>0: out.append(atrsl(x,i,1))
        if all(x.C[j]<x.O[j] and body(x,j)>=0.5*a and x.C[j]<x.C[j-1] for j in (i-2,i-1,i)) and x.h1b[i]<0: out.append(atrsl(x,i,-1))
    return out
@strat('26 Outside bar reversal','Price action')
def outside(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        if x.H[i]>x.H[i-1] and x.L[i]<x.L[i-1] and rng(x,i)>=1.2*a:
            if x.C[i]>x.H[i-1] and x.C[i-3]>x.C[i-1]: out.append(S(i,1,x.L[i]-0.1*a,C=x.C))
            if x.C[i]<x.L[i-1] and x.C[i-3]<x.C[i-1]: out.append(S(i,-1,x.H[i]+0.1*a,C=x.C))
    return out
@strat('28 Tweezer top / bottom','Price action')
def tweezer(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        if abs(x.L[i]-x.L[i-1])<=0.1*a and x.C[i-1]<x.O[i-1] and x.C[i]>x.O[i] and x.L[i]<=x.L[i-20:i-1].min()+0.2*a: out.append(S(i,1,min(x.L[i],x.L[i-1])-0.1*a,C=x.C))
        if abs(x.H[i]-x.H[i-1])<=0.1*a and x.C[i-1]>x.O[i-1] and x.C[i]<x.O[i] and x.H[i]>=x.H[i-20:i-1].max()-0.2*a: out.append(S(i,-1,max(x.H[i],x.H[i-1])+0.1*a,C=x.C))
    return out
# ---------------- patterns ----------------
@strat('32 Double top / bottom (neckline break)','Patterns')
def dbl(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',2)
        if len(hs)==2 and abs(x.H[hs[0]]-x.H[hs[1]])<=0.3*a and hs[0]-hs[1]>=5:
            neck=x.L[hs[1]:hs[0]+1].min()
            if x.C[i]<neck and x.C[i-1]>=neck: out.append(S(i,-1,max(x.H[hs[0]],x.H[hs[1]])+0.1*a,C=x.C))
        ls=last_swings(x,i,'l',2)
        if len(ls)==2 and abs(x.L[ls[0]]-x.L[ls[1]])<=0.3*a and ls[0]-ls[1]>=5:
            neck=x.H[ls[1]:ls[0]+1].max()
            if x.C[i]>neck and x.C[i-1]<=neck: out.append(S(i,1,min(x.L[ls[0]],x.L[ls[1]])-0.1*a,C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=5*x.atr[o['i']]]
@strat('33 Head & shoulders (neckline)','Patterns')
def hns(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',3)
        if len(hs)==3:
            r,hd,l_=x.H[hs[0]],x.H[hs[1]],x.H[hs[2]]
            if hd>r+0.5*a and hd>l_+0.5*a and abs(r-l_)<=1.0*a:
                neck=min(x.L[hs[2]:hs[1]+1].min(),x.L[hs[1]:hs[0]+1].min())
                if x.C[i]<neck and x.C[i-1]>=neck: out.append(S(i,-1,r+0.2*a,C=x.C))
        ls=last_swings(x,i,'l',3)
        if len(ls)==3:
            r,hd,l_=x.L[ls[0]],x.L[ls[1]],x.L[ls[2]]
            if hd<r-0.5*a and hd<l_-0.5*a and abs(r-l_)<=1.0*a:
                neck=max(x.H[ls[2]:ls[1]+1].max(),x.H[ls[1]:ls[0]+1].max())
                if x.C[i]>neck and x.C[i-1]<=neck: out.append(S(i,1,r-0.2*a,C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=5*x.atr[o['i']]]
@strat('30 Triangle / pennant breakout','Patterns')
def tri(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',2); ls=last_swings(x,i,'l',2)
        if len(hs)<2 or len(ls)<2: continue
        if x.H[hs[0]]<x.H[hs[1]] and x.L[ls[0]]>x.L[ls[1]] and (x.H[hs[0]]-x.L[ls[0]])<=2.5*a:
            if x.C[i]>x.H[hs[0]] and x.C[i-1]<=x.H[hs[0]]: out.append(S(i,1,x.L[ls[0]]-0.1*a,C=x.C))
            if x.C[i]<x.L[ls[0]] and x.C[i-1]>=x.L[ls[0]]: out.append(S(i,-1,x.H[hs[0]]+0.1*a,C=x.C))
    return out
@strat('31 Ascending / descending triangle','Patterns')
def asctri(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',2); ls=last_swings(x,i,'l',2)
        if len(hs)<2 or len(ls)<2: continue
        if abs(x.H[hs[0]]-x.H[hs[1]])<=0.25*a and x.L[ls[0]]>x.L[ls[1]]+0.3*a:
            lvl=max(x.H[hs[0]],x.H[hs[1]])
            if x.C[i]>lvl and x.C[i-1]<=lvl: out.append(S(i,1,x.L[ls[0]]-0.1*a,C=x.C))
        if abs(x.L[ls[0]]-x.L[ls[1]])<=0.25*a and x.H[hs[0]]<x.H[hs[1]]-0.3*a:
            lvl=min(x.L[ls[0]],x.L[ls[1]])
            if x.C[i]<lvl and x.C[i-1]>=lvl: out.append(S(i,-1,x.H[hs[0]]+0.1*a,C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=5*x.atr[o['i']]]
@strat('34 Rising / falling wedge','Patterns')
def wedge(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',2); ls=last_swings(x,i,'l',2)
        if len(hs)<2 or len(ls)<2: continue
        dh=x.H[hs[0]]-x.H[hs[1]]; dl=x.L[ls[0]]-x.L[ls[1]]
        if dh>0 and dl>0 and dl>dh*1.3:   # rising wedge -> break down
            if x.C[i]<x.L[ls[0]] and x.C[i-1]>=x.L[ls[0]]: out.append(S(i,-1,x.H[hs[0]]+0.1*a,C=x.C))
        if dh<0 and dl<0 and -dh>-dl*1.3:  # falling wedge -> break up
            if x.C[i]>x.H[hs[0]] and x.C[i-1]<=x.H[hs[0]]: out.append(S(i,1,x.L[ls[0]]-0.1*a,C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=5*x.atr[o['i']]]
@strat('35 Cup & handle (approx.)','Patterns')
def cup(x):
    out=[]
    for i in range(260,x.N):
        a=x.atr[i]; w=x.H[i-50:i-5]; rim=w.max(); k=i-50+int(np.argmax(w))
        if k>i-30: continue
        bottom=x.L[k:i-5].min()
        if rim-bottom<3*a: continue
        handle=x.L[i-5:i].min()
        if handle>bottom+0.6*(rim-bottom) and x.C[i]>rim and x.C[i-1]<=rim and x.h1b[i]>0: out.append(S(i,1,handle-0.1*a,C=x.C))
        w2=x.L[i-50:i-5]; rim2=w2.min(); k2=i-50+int(np.argmin(w2))
        if k2>i-30: continue
        top=x.H[k2:i-5].max()
        if top-rim2<3*a: continue
        h2=x.H[i-5:i].max()
        if h2<top-0.6*(top-rim2) and x.C[i]<rim2 and x.C[i-1]>=rim2 and x.h1b[i]<0: out.append(S(i,-1,h2+0.1*a,C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=5*x.atr[o['i']]]
@strat('36 Rectangle range breakout','Breakout')
def rect(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]; hh=x.H[i-24:i].max(); ll=x.L[i-24:i].min()
        if hh-ll<=3*a:
            if x.C[i]>hh: out.append(S(i,1,(hh+ll)/2,C=x.C))
            if x.C[i]<ll: out.append(S(i,-1,(hh+ll)/2,C=x.C))
    return out
# ---------------- breakout ----------------
@strat('39 London open range breakout','Breakout',(15,))
def ldnorb(x):
    out=[]; done=set()
    for i in range(210,x.N):
        if x.dh[i] in (11,12,13) and x.dub[i].date() not in done:
            # range 10:00-11:00 Dubai
            k=[j for j in range(i-12,i) if x.dh[j]==10]
            if len(k)<3: continue
            hi=x.H[k].max(); lo=x.L[k].min()
            if x.C[i]>hi: out.append(S(i,1,lo,C=x.C)); done.add(x.dub[i].date())
            elif x.C[i]<lo: out.append(S(i,-1,hi,C=x.C)); done.add(x.dub[i].date())
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=4*x.atr[o['i']]]
@strat('40 Prev-day high/low breakout','Breakout')
def pdbo(x):
    out=[]
    for i in range(210,x.N):
        if np.isnan(x.pdh[i]): continue
        if x.C[i]>x.pdh[i] and x.C[i-1]<=x.pdh[i]: out.append(atrsl(x,i,1))
        if x.C[i]<x.pdl[i] and x.C[i-1]>=x.pdl[i]: out.append(atrsl(x,i,-1))
    return out
@strat('41 Monday range breakout','Breakout',(15,60))
def monday(x):
    out=[]
    wk=pd.Series(x.dub).dt.isocalendar().week.values
    mh={};ml={}
    for i in range(x.N):
        if x.wd[i]==0: k=wk[i]; mh[k]=max(mh.get(k,-1e9),x.H[i]); ml[k]=min(ml.get(k,1e9),x.L[i])
    done=set()
    for i in range(210,x.N):
        if x.wd[i] in (1,2,3) and wk[i] in mh and wk[i] not in done:
            if x.C[i]>mh[wk[i]]: out.append(atrsl(x,i,1,2.0)); done.add(wk[i])
            elif x.C[i]<ml[wk[i]]: out.append(atrsl(x,i,-1,2.0)); done.add(wk[i])
    return out
@strat('42 NR7 breakout','Breakout')
def nr7(x):
    out=[]; r=x.H-x.L
    for i in range(210,x.N-1):
        if r[i-1]<=r[i-7:i-1].min():
            if x.C[i]>x.H[i-1]: out.append(S(i,1,x.L[i-1],C=x.C))
            elif x.C[i]<x.L[i-1]: out.append(S(i,-1,x.H[i-1],C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])>=0.3*x.atr[o['i']]]
@strat('43 Bollinger squeeze breakout','Breakout')
def bbsq(x):
    out=[]; m=sma(x.C,20); sd=std(x.C,20); w=4*sd/m; wq=pd.Series(w).rolling(120).quantile(0.15).values
    for i in range(210,x.N):
        if w[i-1]<=wq[i-1]:
            if x.C[i]>m[i]+2*sd[i]: out.append(atrsl(x,i,1))
            elif x.C[i]<m[i]-2*sd[i]: out.append(atrsl(x,i,-1))
    return out
@strat('44 ATR contraction -> expansion','Breakout')
def atrexp(x):
    out=[]; a5=sma(x.H-x.L,5); a50=sma(x.H-x.L,50)
    for i in range(210,x.N):
        if a5[i-1]<0.6*a50[i-1] and (x.H[i]-x.L[i])>1.5*a50[i]:
            if x.C[i]>x.O[i]: out.append(S(i,1,x.L[i],C=x.C))
            else: out.append(S(i,-1,x.H[i],C=x.C))
    return out
# ---------------- trend ----------------
@strat('48 MACD cross with trend','Trend')
def macd(x):
    out=[]; m=ema(x.C,12)-ema(x.C,26); s_=ema(m,9)
    for i in range(210,x.N):
        if m[i]>s_[i] and m[i-1]<=s_[i-1] and m[i]<0 and x.C[i]>x.e200[i]: out.append(atrsl(x,i,1))
        if m[i]<s_[i] and m[i-1]>=s_[i-1] and m[i]>0 and x.C[i]<x.e200[i]: out.append(atrsl(x,i,-1))
    return out
@strat('49 ADX > 25 + DI cross','Trend')
def adx(x):
    out=[]; up=np.diff(x.H,prepend=x.H[0]); dn=-np.diff(x.L,prepend=x.L[0])
    pdm=np.where((up>dn)&(up>0),up,0); mdm=np.where((dn>up)&(dn>0),dn,0)
    tr=np.r_[0,np.maximum(x.H[1:],x.C[:-1])-np.minimum(x.L[1:],x.C[:-1])]
    a=rma(tr,14); pdi=100*rma(pdm,14)/a; mdi=100*rma(mdm,14)/a
    dx=100*abs(pdi-mdi)/np.where(pdi+mdi==0,1,pdi+mdi); ad=rma(dx,14)
    for i in range(210,x.N):
        if ad[i]>25 and pdi[i]>mdi[i] and pdi[i-1]<=mdi[i-1]: out.append(atrsl(x,i,1))
        if ad[i]>25 and mdi[i]>pdi[i] and mdi[i-1]<=pdi[i-1]: out.append(atrsl(x,i,-1))
    return out
@strat('50 Ichimoku cloud breakout','Trend')
def ichi(x):
    out=[]
    hh=lambda p: pd.Series(x.H).rolling(p).max().values; ll=lambda p: pd.Series(x.L).rolling(p).min().values
    ten=(hh(9)+ll(9))/2; kij=(hh(26)+ll(26))/2
    sa=np.r_[np.full(26,np.nan),((ten+kij)/2)[:-26]]; sb=np.r_[np.full(26,np.nan),((hh(52)+ll(52))/2)[:-26]]
    top=np.fmax(sa,sb); bot=np.fmin(sa,sb)
    for i in range(210,x.N):
        if x.C[i]>top[i] and x.C[i-1]<=top[i-1] and ten[i]>kij[i]: out.append(atrsl(x,i,1))
        if x.C[i]<bot[i] and x.C[i-1]>=bot[i-1] and ten[i]<kij[i]: out.append(atrsl(x,i,-1))
    return out
@strat('51 EMA20 first pullback in trend','Trend')
def e20pb(x):
    out=[]; last=-100
    for i in range(210,x.N):
        up=x.e20[i]>x.e50[i]>x.e200[i]; dn=x.e20[i]<x.e50[i]<x.e200[i]
        if up and x.L[i]<=x.e20[i] and x.C[i]>x.e20[i] and x.C[i]>x.O[i] and x.L[i-5:i].min()>x.e20[i-5:i].min(): out.append(S(i,1,min(x.L[i],x.e50[i])-0.2*x.atr[i],C=x.C))
        if dn and x.H[i]>=x.e20[i] and x.C[i]<x.e20[i] and x.C[i]<x.O[i] and x.H[i-5:i].max()<x.e20[i-5:i].max(): out.append(S(i,-1,max(x.H[i],x.e50[i])+0.2*x.atr[i],C=x.C))
    return [o for o in out if 0.3*x.atr[o['i']]<=abs(x.C[o['i']]-o['sl'])<=4*x.atr[o['i']]]
@strat('52 Keltner channel ride','Trend')
def kelt(x):
    out=[]; up=x.e20+2*x.atr; dn=x.e20-2*x.atr
    for i in range(210,x.N):
        if x.C[i]>up[i] and x.C[i-1]<=up[i-1] and x.h1b[i]>0: out.append(S(i,1,x.e20[i],C=x.C))
        if x.C[i]<dn[i] and x.C[i-1]>=dn[i-1] and x.h1b[i]<0: out.append(S(i,-1,x.e20[i],C=x.C))
    return out
@strat('77 4H trend + 15M EMA9/21 cross','Trend')
def mtf(x):
    out=[]; e9=ema(x.C,9); e21=ema(x.C,21)
    for i in range(210,x.N):
        if e9[i]>e21[i] and e9[i-1]<=e21[i-1] and x.h4b[i]>0: out.append(atrsl(x,i,1))
        if e9[i]<e21[i] and e9[i-1]>=e21[i-1] and x.h4b[i]<0: out.append(atrsl(x,i,-1))
    return out
@strat('78 Heikin-Ashi colour change + trend','Trend')
def ha(x):
    out=[]; hc=(x.O+x.H+x.L+x.C)/4; ho=np.empty(x.N); ho[0]=x.O[0]
    for i in range(1,x.N): ho[i]=(ho[i-1]+hc[i-1])/2
    g=hc>ho
    for i in range(210,x.N):
        if g[i] and not g[i-1] and not g[i-2] and x.h1b[i]>0: out.append(atrsl(x,i,1))
        if not g[i] and g[i-1] and g[i-2] and x.h1b[i]<0: out.append(atrsl(x,i,-1))
    return out
# ---------------- mean reversion ----------------
@strat('56 Bollinger touch + close back inside','Mean reversion')
def bbrev(x):
    out=[]; m=sma(x.C,20); sd=std(x.C,20)
    for i in range(210,x.N):
        if x.L[i-1]<m[i-1]-2*sd[i-1] and x.C[i]>m[i]-2*sd[i] and x.C[i]>x.O[i]: out.append(S(i,1,min(x.L[i-1],x.L[i])-0.2*x.atr[i],tp=m[i],C=x.C))
        if x.H[i-1]>m[i-1]+2*sd[i-1] and x.C[i]<m[i]+2*sd[i] and x.C[i]<x.O[i]: out.append(S(i,-1,max(x.H[i-1],x.H[i])+0.2*x.atr[i],tp=m[i],C=x.C))
    return out
@strat('57 VWAP reversion (2.5 ATR away)','Mean reversion')
def vwrev(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        if x.C[i]<x.vwap[i]-2.5*a and x.C[i]>x.O[i]: out.append(S(i,1,x.L[i]-0.5*a,tp=x.vwap[i],C=x.C))
        if x.C[i]>x.vwap[i]+2.5*a and x.C[i]<x.O[i]: out.append(S(i,-1,x.H[i]+0.5*a,tp=x.vwap[i],C=x.C))
    return out
@strat('58 Stochastic OB/OS cross','Mean reversion')
def stoch(x):
    out=[]; ll=pd.Series(x.L).rolling(14).min().values; hh=pd.Series(x.H).rolling(14).max().values
    k=100*(x.C-ll)/np.where(hh-ll==0,1,hh-ll); k=sma(k,3); d=sma(k,3)
    for i in range(210,x.N):
        if k[i]>d[i] and k[i-1]<=d[i-1] and k[i-1]<20 and x.h1b[i]>0: out.append(atrsl(x,i,1))
        if k[i]<d[i] and k[i-1]>=d[i-1] and k[i-1]>80 and x.h1b[i]<0: out.append(atrsl(x,i,-1))
    return out
@strat('59 RSI divergence at swing','Mean reversion')
def rsidiv(x):
    out=[]
    for i in range(210,x.N):
        ls=last_swings(x,i,'l',2,minage=2)
        if len(ls)==2 and ls[0]==i-2 and x.L[ls[0]]<x.L[ls[1]] and x.rsi[ls[0]]>x.rsi[ls[1]]+3 and x.rsi[ls[1]]<35:
            out.append(S(i,1,x.L[ls[0]]-0.2*x.atr[i],C=x.C))
        hs=last_swings(x,i,'h',2,minage=2)
        if len(hs)==2 and hs[0]==i-2 and x.H[hs[0]]>x.H[hs[1]] and x.rsi[hs[0]]<x.rsi[hs[1]]-3 and x.rsi[hs[1]]>65:
            out.append(S(i,-1,x.H[hs[0]]+0.2*x.atr[i],C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=4*x.atr[o['i']]]
@strat('60 Z-score reversion (2.5 sd)','Mean reversion')
def zs(x):
    out=[]; m=sma(x.C,50); sd=std(x.C,50); z=(x.C-m)/sd
    for i in range(210,x.N):
        if z[i-1]<-2.5 and z[i]>z[i-1]: out.append(S(i,1,x.L[i]-1.0*x.atr[i],tp=m[i],C=x.C))
        if z[i-1]>2.5 and z[i]<z[i-1]: out.append(S(i,-1,x.H[i]+1.0*x.atr[i],tp=m[i],C=x.C))
    return out
# ---------------- volume ----------------
@strat('62 VWAP bounce in trend','Volume')
def vwb(x):
    out=[]
    for i in range(210,x.N):
        if x.h1b[i]>0 and x.L[i]<=x.vwap[i] and x.C[i]>x.vwap[i] and x.C[i]>x.O[i] and x.C[i-3]>x.vwap[i-3]: out.append(S(i,1,x.L[i]-0.3*x.atr[i],C=x.C))
        if x.h1b[i]<0 and x.H[i]>=x.vwap[i] and x.C[i]<x.vwap[i] and x.C[i]<x.O[i] and x.C[i-3]<x.vwap[i-3]: out.append(S(i,-1,x.H[i]+0.3*x.atr[i],C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])>=0.3*x.atr[o['i']]]
@strat('64 Climax volume reversal','Volume')
def climax(x):
    out=[]; vm=sma(x.V,50)
    for i in range(210,x.N):
        a=x.atr[i]
        if x.V[i-1]>3*vm[i-1] and rng(x,i-1)>2*a:
            if x.C[i-1]<x.O[i-1] and x.C[i]>x.O[i]: out.append(S(i,1,x.L[i-1]-0.1*a,C=x.C))
            if x.C[i-1]>x.O[i-1] and x.C[i]<x.O[i]: out.append(S(i,-1,x.H[i-1]+0.1*a,C=x.C))
    return out
@strat('65 OBV divergence','Volume')
def obv(x):
    out=[]; ob=np.cumsum(np.sign(np.diff(x.C,prepend=x.C[0]))*x.V)
    for i in range(210,x.N):
        ls=last_swings(x,i,'l',2)
        if len(ls)==2 and ls[0]==i-2 and x.L[ls[0]]<x.L[ls[1]] and ob[ls[0]]>ob[ls[1]]: out.append(S(i,1,x.L[ls[0]]-0.2*x.atr[i],C=x.C))
        hs=last_swings(x,i,'h',2)
        if len(hs)==2 and hs[0]==i-2 and x.H[hs[0]]>x.H[hs[1]] and ob[hs[0]]<ob[hs[1]]: out.append(S(i,-1,x.H[hs[0]]+0.2*x.atr[i],C=x.C))
    return [o for o in out if abs(x.C[o['i']]-o['sl'])<=4*x.atr[o['i']]]
@strat('63 Prev-day POC rejection (vol profile)','Volume',(15,))
def poc(x):
    out=[]; day=pd.Series(x.dub.normalize())
    tp=(x.H+x.L+x.C)/3
    df=pd.DataFrame({'d':pd.Series(x.T).dt.floor('D').values,'p':np.round(tp),'v':x.V})
    g=df.groupby(['d','p']).v.sum().reset_index()
    pocs=g.loc[g.groupby('d').v.idxmax()].set_index('d').p
    pocs.index=pocs.index+pd.Timedelta(days=1)
    pp=pocs.reindex(pd.Series(x.T).dt.floor('D').values).values
    for i in range(210,x.N):
        if np.isnan(pp[i]): continue
        a=x.atr[i]
        if x.L[i]<=pp[i] and x.C[i]>pp[i]+0.2*a and x.C[i]>x.O[i] and x.h1b[i]>0: out.append(S(i,1,x.L[i]-0.2*a,C=x.C))
        if x.H[i]>=pp[i] and x.C[i]<pp[i]-0.2*a and x.C[i]<x.O[i] and x.h1b[i]<0: out.append(S(i,-1,x.H[i]+0.2*a,C=x.C))
    return out
# ---------------- levels ----------------
@strat('67 Round number ($10) reaction','Levels')
def rnd(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]; lvl=round(x.C[i]/10)*10
        if x.L[i]<=lvl<x.C[i] and x.C[i]-lvl>=0.2*a and x.C[i]>x.O[i] and x.C[i-1]>lvl: out.append(S(i,1,lvl-0.5*a,C=x.C))
        if x.H[i]>=lvl>x.C[i] and lvl-x.C[i]>=0.2*a and x.C[i]<x.O[i] and x.C[i-1]<lvl: out.append(S(i,-1,lvl+0.5*a,C=x.C))
    return out
@strat('68 Daily pivot S1/R1 bounce','Levels')
def pivots(x):
    out=[]
    for i in range(210,x.N):
        if np.isnan(x.s1[i]): continue
        a=x.atr[i]
        if x.L[i]<=x.s1[i] and x.C[i]>x.s1[i] and x.C[i]>x.O[i]: out.append(S(i,1,x.L[i]-0.3*a,tp=x.piv[i],C=x.C))
        if x.H[i]>=x.r1[i] and x.C[i]<x.r1[i] and x.C[i]<x.O[i]: out.append(S(i,-1,x.H[i]+0.3*a,tp=x.piv[i],C=x.C))
    return [o for o in out if (o['tp']-x.C[o['i']])*o['side']>0.5*abs(x.C[o['i']]-o['sl'])]
@strat('69 Plain Fib 61.8 pullback (no FVG)','Levels')
def fib618(x):
    out=[]
    for p in range(230,x.N-3):
        a=x.atr[p]
        for side in (1,-1):
            if side>0:
                if not x.swh[p]: continue
                q=p-30+int(np.argmin(x.L[p-30:p+1])); top=x.H[p]; size=top-x.L[q]; base=x.L[q]
            else:
                if not x.swl[p]: continue
                q=p-30+int(np.argmax(x.H[p-30:p+1])); top=x.L[p]; size=x.H[q]-top; base=x.H[q]
            if q>=p or size<3*a: continue
            z=top-side*0.618*size; sl=base-side*0.1*a
            for i in range(p+3,min(p+51,x.N)):
                if (side>0 and x.H[i]>top) or (side<0 and x.L[i]<top): break
                if (side>0 and x.L[i]<=z and x.C[i]>z and x.C[i]>x.O[i]) or (side<0 and x.H[i]>=z and x.C[i]<z and x.C[i]<x.O[i]):
                    out.append(S(i,side,sl,tp=top,C=x.C)); break
    return out
@strat('70 Supply/demand zone retest','Levels')
def sd(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        # base = small candle followed by big impulse candle (>=2 ATR), zone retest within 30 bars
        for j in range(i-30,i-2):
            if body(x,j)<=0.4*a and x.C[j+1]-x.O[j+1]>=2*a:
                if x.L[i]<=x.H[j] and x.C[i]>x.H[j] and x.L[j+2:i].min()>x.H[j]: out.append(S(i,1,x.L[j]-0.2*a,C=x.C)); break
            if body(x,j)<=0.4*a and x.O[j+1]-x.C[j+1]>=2*a:
                if x.H[i]>=x.L[j] and x.C[i]<x.L[j] and x.H[j+2:i].max()<x.L[j]: out.append(S(i,-1,x.H[j]+0.2*a,C=x.C)); break
    return [o for o in out if 0.3*x.atr[o['i']]<=abs(x.C[o['i']]-o['sl'])<=4*x.atr[o['i']]]
@strat('71 Break & retest of swing level','Levels')
def brt(x):
    out=[]; pend=[]
    for i in range(210,x.N):
        a=x.atr[i]
        hs=last_swings(x,i,'h',1); ls=last_swings(x,i,'l',1)
        if hs and x.C[i]>x.H[hs[0]] and x.C[i-1]<=x.H[hs[0]]: pend.append((i,1,x.H[hs[0]]))
        if ls and x.C[i]<x.L[ls[0]] and x.C[i-1]>=x.L[ls[0]]: pend.append((i,-1,x.L[ls[0]]))
        keep=[]
        for (j,side,lvl) in pend:
            if i-j>20: continue
            if i>j+1:
                if side>0 and x.L[i]<=lvl+0.1*a and x.C[i]>lvl and x.C[i]>x.O[i]: out.append(S(i,1,lvl-0.7*a,C=x.C)); continue
                if side<0 and x.H[i]>=lvl-0.1*a and x.C[i]<lvl and x.C[i]<x.O[i]: out.append(S(i,-1,lvl+0.7*a,C=x.C)); continue
                if (side>0 and x.C[i]<lvl-0.7*a) or (side<0 and x.C[i]>lvl+0.7*a): continue
            keep.append((j,side,lvl))
        pend=keep
    return out
# ---------------- session ----------------
@strat('73 London-NY overlap momentum','Session',(15,))
def overlap(x):
    out=[]; done=set()
    for i in range(210,x.N):
        if x.dh[i]==17 and x.dm[i]==0 and x.dub[i].date() not in done:
            a=x.atr[i]; mv=x.C[i]-x.C[i-6]
            if mv>1.5*a and x.h1b[i]>0: out.append(atrsl(x,i,1)); done.add(x.dub[i].date())
            elif mv<-1.5*a and x.h1b[i]<0: out.append(atrsl(x,i,-1)); done.add(x.dub[i].date())
    return out
@strat('74 Friday-afternoon reversal','Session',(15,))
def friday(x):
    out=[]; done=set()
    for i in range(210,x.N):
        if x.wd[i]==4 and x.dh[i]==20 and x.dm[i]==0:
            wk_open=x.C[i-4*24*4] if i>4*96 else x.C[i]
            a=x.atr[i]; mv=x.C[i]-wk_open
            if mv>6*a: out.append(atrsl(x,i,-1,2.0,1.5))
            elif mv<-6*a: out.append(atrsl(x,i,1,2.0,1.5))
    return out
@strat('75 London PM fix fade (19:00 Dubai)','Session',(15,))
def fix(x):
    out=[]
    for i in range(210,x.N):
        if x.ldh[i]==15 and x.dm[i] in (0,) :
            a=x.atr[i]; mv=x.C[i]-x.C[i-4]
            if mv>1.5*a: out.append(atrsl(x,i,-1,1.5,1.5))
            elif mv<-1.5*a: out.append(atrsl(x,i,1,1.5,1.5))
    return out
@strat('82 Monday gap fill','Session',(15,))
def gap(x):
    out=[]
    for i in range(210,x.N):
        if (x.T[i]-x.T[i-1])>np.timedelta64(24,'h'):
            g=x.O[i]-x.C[i-1]; a=x.atr[i]
            if g>1.0*a: out.append(dict(i=i-1+0,side=-1,sl=x.O[i]+1.5*a,tp=x.C[i-1],limit=x.O[i]))
            elif g<-1.0*a: out.append(dict(i=i-1+0,side=1,sl=x.O[i]-1.5*a,tp=x.C[i-1],limit=x.O[i]))
    return out
# ---------------- remaining from first list ----------------
@strat('69b Fib 50% + Fib extension TP -0.27','Levels')
def fibext(x):
    out=[]
    for p in range(230,x.N-3):
        a=x.atr[p]
        for side in (1,-1):
            if side>0:
                if not x.swh[p]: continue
                q=p-30+int(np.argmin(x.L[p-30:p+1])); top=x.H[p]; size=top-x.L[q]; base=x.L[q]
            else:
                if not x.swl[p]: continue
                q=p-30+int(np.argmax(x.H[p-30:p+1])); top=x.L[p]; size=x.H[q]-top; base=x.H[q]
            if q>=p or size<3*a: continue
            z=top-side*0.5*size; sl=top-side*0.79*size-side*0.1*a; tp=top+side*0.27*size
            for i in range(p+3,min(p+51,x.N)):
                if (side>0 and x.H[i]>top) or (side<0 and x.L[i]<top): break
                if (side>0 and x.L[i]<=z and x.C[i]>z and x.C[i]>x.O[i]) or (side<0 and x.H[i]>=z and x.C[i]<z and x.C[i]<x.O[i]):
                    out.append(S(i,side,sl,tp=tp,C=x.C)); break
    return out
@strat('02c FVG 50% touch + close (market)','SMC',(15,))
def ce2(x):
    out=[]
    for i in range(210,x.N):
        a=x.atr[i]
        for j in range(i-16,i):
            if x.L[j]>x.H[j-2] and x.L[j]-x.H[j-2]>=0.3*x.atr[j] and x.h4b[i]>0:
                lo,hi=x.H[j-2],x.L[j]; mid=(lo+hi)/2
                if x.L[j+1:i].min(initial=1e9)<=mid: continue   # already touched
                if x.L[i]<=mid and x.C[i]>mid: out.append(S(i,1,lo-0.5*x.atr[j],C=x.C)); break
            if x.H[j]<x.L[j-2] and x.L[j-2]-x.H[j]>=0.3*x.atr[j] and x.h4b[i]<0:
                lo,hi=x.H[j],x.L[j-2]; mid=(lo+hi)/2
                if x.H[j+1:i].max(initial=-1e9)>=mid: continue
                if x.H[i]>=mid and x.C[i]<mid: out.append(S(i,-1,hi+0.5*x.atr[j],C=x.C)); break
    return [o for o in out if (x.C[o['i']]-o['sl'])*o['side']>0]
