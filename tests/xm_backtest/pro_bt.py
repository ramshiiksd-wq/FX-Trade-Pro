"""Faithful Python port of Sources/ProStrategies.swift (7 detectors). Signals are produced bar by bar exactly like the app
(closed bars, one signal per key). Broker server time is NY + 7 h (XM)."""
import sys, bisect; sys.path.insert(0,'.')
import numpy as np, pandas as pd
from load import load

class Bars:
    def __init__(s, df, minutes):
        s.df=df; s.m=minutes; s.o=df.open.values; s.h=df.high.values; s.l=df.low.values; s.c=df.close.values
        s.n=len(df); ny=df.index-pd.Timedelta(hours=7)
        s.min_ny=(ny.hour*60+ny.minute).values; s.day_ny=(ny.year*10000+ny.month*100+ny.day).values
        td=ny+pd.Timedelta(hours=7); s.tday=(td.year*10000+td.month*100+td.day).values   # tradingDayId = NY + 7h
        pc=np.concatenate([[s.c[0]],s.c[:-1]])
        tr=np.maximum(s.h-s.l,np.maximum(abs(s.h-pc),abs(s.l-pc)))
        cs=np.concatenate([[0],np.cumsum(tr)]); s.cs=cs
        s.t=df.index.values
        s.sw={}
    def atr(s,N,p=14):  # mean of TR over last p bars ending at N (inclusive)
        return (s.cs[N+1]-s.cs[N+1-p])/p if N>=p else 0.0
    def swings(s,left,right):
        key=(left,right)
        if key in s.sw: return s.sw[key]
        h,l,n=s.h,s.l,s.n; H=[];L=[]
        from numpy.lib.stride_tricks import sliding_window_view as sv
        for i in range(left,n-right):
            isH=True;isL=True
            for k in range(1,left+1):
                if h[i-k]>=h[i]: isH=False
                if l[i-k]<=l[i]: isL=False
            for k in range(1,right+1):
                if h[i+k]>h[i]: isH=False
                if l[i+k]<l[i]: isL=False
            if isH: H.append(i)
            if isL: L.append(i)
        s.sw[key]=(np.array(H),np.array(L)); return s.sw[key]
    def last_swing(s,left,right,high,lo_idx,hi_idx):
        """last swing of type high/low with lo_idx<=idx<=hi_idx -> idx or None"""
        arr=s.swings(left,right)[0 if high else 1]
        p=bisect.bisect_right(arr,hi_idx)-1
        if p>=0 and arr[p]>=lo_idx: return int(arr[p])
        return None
    def gap(s,j,minsize):
        if j<2: return None
        a_h,a_l,c_l,c_h=s.h[j-2],s.l[j-2],s.l[j],s.h[j]
        if c_l-a_h>=minsize: return (True,a_h,c_l)
        if a_l-c_h>=minsize: return (False,c_h,a_l)
        return None

def sb(b,N):
    n=N+1
    if n<90: return None
    m=b.min_ny[N]
    if not ((180<=m<240) or (600<=m<660) or (840<=m<900)): return None
    a=b.atr(N); 
    if a<=0: return None
    minGap=max(.15*a,.2)
    for buy in (True,False):
        for k in range(max(10,n-18),n-2):
            li=b.last_swing(3,3,not buy,k-90,k-3)   # isHigh != buy
            if li is None: continue
            P=b.l[li] if buy else b.h[li]
            if buy: sw=b.l[k]<P-.05*a
            else: sw=b.h[k]>P+.05*a
            if not sw: continue
            rec=any((b.c[r]>P) if buy else (b.c[r]<P) for r in range(k,min(k+2,n-1)+1))
            if not rec: continue
            for j in range(k+1,n-1):
                if j-2<k: continue
                g=b.gap(j,minGap)
                if g is None or g[0]!=buy: continue
                d=j-1
                if abs(b.c[d]-b.o[d])<.6*a or (b.c[d]>b.o[d])!=buy: continue
                clean=True
                for t in range(j+1,n-1):
                    if (b.l[t]<=g[2]) if buy else (b.h[t]>=g[1]): clean=False;break
                if not clean: continue
                touch=(b.l[N]<=g[2] and b.c[N]>g[1]) if buy else (b.h[N]>=g[1] and b.c[N]<g[2])
                if not touch: continue
                ext=b.l[k:n].min() if buy else b.h[k:n].max()
                stop=min(ext,g[1])-.1*a if buy else max(ext,g[2])+.1*a
                return ('BUY' if buy else 'SELL',stop,f"SB{buy}{j}")
    return None

def uni(b,N):
    n=N+1
    if n<90: return None
    a=b.atr(N)
    if a<=0: return None
    minGap=max(.15*a,.2)
    for buy in (True,False):
        for s in range(max(12,n-34),n-4):
            li=b.last_swing(3,3,not buy,s-90,s-3)
            if li is None: continue
            P=b.l[li] if buy else b.h[li]
            if not ((b.l[s]<P-.05*a) if buy else (b.h[s]>P+.05*a)): continue
            pi=b.last_swing(3,3,buy,s-60,s-3)
            if pi is None: continue
            pv=b.h[pi] if buy else b.l[pi]
            mss=None
            for x in range(s+1,n):
                if (b.c[x]>pv) if buy else (b.c[x]<pv): mss=x;break
            if mss is None or mss-s>16: continue
            br=None; x=s-1
            while x>=max(pi-2,0):
                same=(b.c[x]>b.o[x]) if buy else (b.c[x]<b.o[x])
                if same:
                    failed=any((b.c[q]<b.l[x]) if buy else (b.c[q]>b.h[x]) for q in range(x+1,s+1))
                    if failed: br=x;break
                x-=1
            if br is None: continue
            zl,zh=b.l[br],b.h[br]; olo=ohi=0;gi=-1
            for j in range(s+2,min(mss+1,n-1)+1):
                g=b.gap(j,minGap)
                if g is None or g[0]!=buy: continue
                lo=max(g[1],zl);hi=min(g[2],zh)
                if hi>lo: olo,ohi,gi=lo,hi,j;break
            if gi<0 or n-1<=gi: continue
            clean=True
            for t in range(gi+1,n-1):
                if (b.l[t]<=ohi) if buy else (b.h[t]>=olo): clean=False;break
                if (b.c[t]<zl) if buy else (b.c[t]>zh): clean=False;break
            if not clean: continue
            touch=(b.l[N]<=ohi and b.c[N]>olo and b.c[N]>zl) if buy else (b.h[N]>=olo and b.c[N]<ohi and b.c[N]<zh)
            if not touch: continue
            ext=b.l[s:n].min() if buy else b.h[s:n].max()
            stop=min(ext,olo)-.1*a if buy else max(ext,ohi)+.1*a
            return ('BUY' if buy else 'SELL',stop,f"UNI{buy}{s}")
    return None

def asian(b,N):
    n=N+1
    if n<=40: return None
    cur_min=b.min_ny[N]; cur_day=b.day_ny[N]
    if cur_min>=630: return None
    hi=-1e18;lo=1e18;cnt=0;end=-1;prev=None;i=N
    while i>=0:
        d=b.day_ny[i]
        if d==cur_day: i-=1;continue
        if prev is None: prev=d
        if d!=prev: break
        if b.min_ny[i]>=1200:
            hi=max(hi,b.h[i]);lo=min(lo,b.l[i]);cnt+=1
            if end<0: end=i
        elif cnt>0: break
        i-=1
    if cnt<30 or end<0: return None
    return hi,lo,end,cur_day

def ts(b,N,h1):
    n=N+1
    if n<150: return None
    a=b.atr(N)
    if a<=0: return None
    cd=b.tday[N]; lv=[]
    # prior trading day
    i=N
    while i>=0 and b.tday[i]>=cd: i-=1
    if i>=0:
        pd_=b.tday[i]; j=i
        while j>=0 and b.tday[j]==pd_: j-=1
        seg=slice(j+1,i+1)
        if i-j>=100: lv+= [('pdh',b.h[seg].max(),True),('pdl',b.l[seg].min(),False)]
    ar=asian(b,N)
    if ar: lv+=[('ah',ar[0],True),('al',ar[1],False)]
    hc=h1(N)
    if hc is not None: lv+=[('h1h',hc[0],True),('h1l',hc[1],False)]
    for name,L,isH in lv:
        for w in range(max(8,n-10),n):
            broke=(b.h[w]>L+.05*a) if isH else (b.l[w]<L-.05*a)
            if not broke: continue
            if not all((b.h[q]<=L) if isH else (b.l[q]>=L) for q in range(w-6,w)): continue
            r=None
            for q in range(w,n):
                if (b.c[q]<L) if isH else (b.c[q]>L): r=q;break
            if r is None or r!=n-1 or r-w>6: continue
            ext=b.h[w:r+1].max() if isH else b.l[w:r+1].min()
            if abs(ext-L)>2.5*a: continue
            return ('SELL' if isH else 'BUY',(ext+.1*a) if isH else (ext-.1*a),f"TS{name}{cd}")
    return None

def amd(b,N,b15):
    n=N+1
    r=asian(b,N)
    if n<150 or r is None: return None
    a=b.atr(N)
    if a<=0: return None
    a15=b15(N) or a*1.7
    hi,lo,end,day=r; rng=hi-lo
    if rng<.5*a15 or rng>4.5*a15: return None
    mid=(hi+lo)/2
    if end+1>=n-1: return None
    for buy in (True,False):
        for k in range(max(end+1,n-48),n-1):
            m=b.min_ny[k]
            if not ((120<=m<300) or (420<=m<600)): continue
            sw=(b.l[k]<lo-.1*a) if buy else (b.h[k]>hi+.1*a)
            if not sw: continue
            if end+1<k:
                opp=any((b.h[q]>hi+.1*a) if buy else (b.l[q]<lo-.1*a) for q in range(end+1,k))
                if opp: continue
            ext=b.l[k:n].min() if buy else b.h[k:n].max()
            if abs(ext-(lo if buy else hi))>4*a: continue
            if n-1-k>36: continue
            trig=(b.c[N]>mid and b.c[N]>b.o[N]) if buy else (b.c[N]<mid and b.c[N]<b.o[N])
            if not trig or abs(b.c[N]-b.o[N])<.5*a: continue
            if any((b.c[q]>mid) if buy else (b.c[q]<mid) for q in range(k,n-1)): continue
            return ('BUY' if buy else 'SELL',(ext-.1*a) if buy else (ext+.1*a),f"AMD{day}{buy}")
    return None

def clusters(idxs,gap):
    c=0;last=-1000
    for i in sorted(idxs):
        if i-last>=gap: c+=1
        last=i
    return c

def wy(b,N):
    n=N+1
    if n<70: return None
    a=b.atr(N)
    if a<=0: return None
    for buy in (True,False):
        for s in range(max(50,n-10),n-1):
            sup=b.l[s-48:s].min(); res=b.h[s-48:s].max(); R=res-sup
            if R<1.5*a or R>7*a: continue
            if abs(b.c[s-1]-b.c[s-48])>.6*R: continue
            st=[i for i in range(48) if b.l[s-48+i]<=sup+.3*a]; rt=[i for i in range(48) if b.h[s-48+i]>=res-.3*a]
            if clusters(st,3)<2 or clusters(rt,3)<2: continue
            if buy:
                if not (b.l[s]<sup-.05*a and b.c[s]>sup and sup-b.l[s]<=1.5*a): continue
            else:
                if not (b.h[s]>res+.05*a and b.c[s]<res and b.h[s]-res<=1.5*a): continue
            if any((b.c[q]<sup) if buy else (b.c[q]>res) for q in range(s+1,n)): continue
            thr=sup+.6*R if buy else res-.6*R
            strong=(b.c[N]>thr and b.c[N]>b.o[N]) if buy else (b.c[N]<thr and b.c[N]<b.o[N])
            if not strong or abs(b.c[N]-b.o[N])<.8*a: continue
            if any((b.c[q]>thr) if buy else (b.c[q]<thr) for q in range(s+1,n-1)): continue
            ext=b.l[s:n].min() if buy else b.h[s:n].max()
            return ('BUY' if buy else 'SELL',(ext-.1*a) if buy else (ext+.1*a),f"WY{buy}{s}")
    return None

def zigzag(idx_h,idx_l,b):
    allsw=sorted([(i,True,b.h[i]) for i in idx_h]+[(i,False,b.l[i]) for i in idx_l],key=lambda x:(x[0],not x[1]))
    out=[]
    for sw in allsw:
        if out and out[-1][1]==sw[1]:
            if (sw[1] and sw[2]>out[-1][2]) or (not sw[1] and sw[2]<out[-1][2]): out[-1]=sw
        else: out.append(sw)
    return out

def qm(b,N,zzcache={}):
    n=N+1
    if n<60: return None
    a=b.atr(N)
    if a<=0: return None
    H,L=b.swings(2,2)
    ph=H[H<=N-2]; pl=L[L<=N-2]
    ph=ph[ph>=N-120]; pl=pl[pl>=N-120]
    zz=zigzag(ph,pl,b)
    if len(zz)<5: return None
    for bear in (True,False):
        pos=None
        for p in range(len(zz)-1,-1,-1):
            if zz[p][1]==bear: pos=p;break
        if pos is None or pos<4: continue
        rs,n2,head,n1,ls=zz[pos],zz[pos-1],zz[pos-2],zz[pos-3],zz[pos-4]
        if bear:
            if not (head[2]>ls[2]+.1*a and n2[2]<n1[2]-.1*a and rs[2]<head[2]-.25*a and rs[2]>n1[2] and rs[2]-n2[2]>=.8*a): continue
        else:
            if not (head[2]<ls[2]-.1*a and n2[2]>n1[2]+.1*a and rs[2]>head[2]+.25*a and rs[2]<n1[2] and n2[2]-rs[2]>=.8*a): continue
        if n-1-rs[0]>16 or head[0]-ls[0]>40: continue
        nk=n2[2]
        broke=(b.c[N]<nk-.02*a and b.c[N-1]>=nk) if bear else (b.c[N]>nk+.02*a and b.c[N-1]<=nk)
        if not broke: continue
        if any((b.c[q]<nk) if bear else (b.c[q]>nk) for q in range(rs[0]+1,n-1)): continue
        return ('SELL' if bear else 'BUY',(head[2]+.1*a) if bear else (head[2]-.1*a),f"QM{bear}{head[0]}")
    return None

def smc(b,N,m15bull):
    n=N+1
    if n<120: return None
    a=b.atr(N)
    if a<=0: return None
    minGap=max(.15*a,.2)
    htfBull=m15bull(N)
    for buy in (True,False):
        j=n-2
        while j>=max(n-24,20):
            jj=j; j-=1
            Si=b.last_swing(3,3,buy,jj-60,jj-3)
            if Si is None: continue
            Sp=b.h[Si] if buy else b.l[Si]
            if not ((b.c[jj]>Sp) if buy else (b.c[jj]<Sp)): continue
            if abs(b.c[jj]-b.o[jj])<.6*a: continue
            if any((b.c[q]>Sp) if buy else (b.c[q]<Sp) for q in range(Si+1,jj)): continue
            arr=b.swings(3,3)[1 if buy else 0]   # opposite type (isHigh != buy)
            opp=arr[arr<Si]
            if len(opp)<2: continue
            l1=(b.l if buy else b.h)[opp[-1]]; l2=(b.l if buy else b.h)[opp[-2]]
            cont=(l1>l2) if buy else (l1<l2)
            frm=max(0,jj-24); oi=frm
            for i in range(frm,jj+1):
                if (b.l[i]<b.l[oi]) if buy else (b.h[i]>b.h[oi]): oi=i
            if oi>=jj: continue
            sweep=False
            li=b.last_swing(3,3,not buy,oi-60,oi-3)
            if li is not None:
                P=b.l[li] if buy else b.h[li]
                sweep=(b.l[oi]<P-.05*a) if buy else (b.h[oi]>P+.05*a)
            ob=None; x=min(oi+2,jj-1)
            while x>=max(oi-3,0):
                if (b.c[x]<b.o[x]) if buy else (b.c[x]>b.o[x]): ob=(b.l[x],b.h[x]);break
                x-=1
            fv=None
            if oi+1<=jj:
                for q in range(max(oi+1,2),jj+1):
                    g=b.gap(q,minGap)
                    if g is not None and g[0]==buy: fv=(g[1],g[2]);break
            zones=[z for z in (ob,fv) if z is not None]
            if not zones or n-1<=jj: continue
            def touches(t,z): return (b.l[t]<=z[1]) if buy else (b.h[t]>=z[0])
            hit=None
            for z in zones:
                if touches(N,z) and ((b.c[N]>z[0]) if buy else (b.c[N]<z[1])): hit=z;break
            if hit is None: continue
            if any(any(touches(t,z) for z in zones) for t in range(jj+1,n-1)): continue
            oext=b.l[oi] if buy else b.h[oi]
            if any((b.c[q]<oext) if buy else (b.c[q]>oext) for q in range(oi+1,n)): continue
            htf=(htfBull is not None and htfBull==buy)
            score=1+int(sweep)+int(ob is not None)+int(fv is not None)+int(htf)
            if not sweep or score<4: continue
            stop=(min(oext,hit[0])-.1*a) if buy else (max(oext,hit[1])+.1*a)
            return ('BUY' if buy else 'SELL',stop,f"SMC{buy}{Si}{jj}")
    return None
