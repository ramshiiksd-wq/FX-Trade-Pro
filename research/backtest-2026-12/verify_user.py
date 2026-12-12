import sys; sys.path.insert(0,'.'); import numpy as np
from engine import Data, run, metrics
from strategies import _dir, prev, green, red
def rep(D, spec, name):
    s=[]
    for a,b in [(0,D.split),(D.split,D.n)]:
        ei,xi,dr,pn=run(D,spec,a,b); m=metrics(D,ei,xi,pn,a,b); s.append(f"n={m['trades']:5d} win={m['win']:4.0f}% pf={m['pf']:.2f}")
    print(f"{name:44s} {D.tf:4s} TRAIN {s[0]} | TEST {s[1]}")
def ema_cross(D,f,s,m,mode):
    F,S_,a=D.ema(f),D.ema(s),D.atr(); L=(F>S_)&(prev(F)<=prev(S_)); Sh=(F<S_)&(prev(F)>=prev(S_))
    if mode=='trail': return dict(sig=_dir(L,Sh),sl=m*a,trail=m*a,exit_opp=1)
    return dict(sig=_dir(L,Sh),sl=m*a,tp=3*m*a,max_hold=10**6)
def roc(D,N,m,mode):
    r=D.c-prev(D.c,N); L=(r>0)&(prev(r)<=0); S=(r<0)&(prev(r)>=0); a=D.atr()
    if mode=='trail': return dict(sig=_dir(L,S),sl=m*a,trail=m*a,exit_opp=1)
    return dict(sig=_dir(L,S),sl=m*a,tp=2*m*a,max_hold=10**6)
def donch(D,N,m,mode):
    L=(D.c>D.hh(N))&(prev(D.c)<=prev(D.hh(N))); S=(D.c<D.ll(N))&(prev(D.c)>=prev(D.ll(N))); a=D.atr()
    if mode=='trail': return dict(sig=_dir(L,S),sl=m*a,trail=m*a)
    return dict(sig=_dir(L,S),sl=m*a,tp=2*m*a,max_hold=10**6)
def rsi_mr(D,p,lvl,tp,sl):
    r=D.rsi(p); a=D.atr(); L=r<lvl; S=r>100-lvl
    return dict(sig=_dir(L,S),sl=sl*a,tp=tp*a,max_hold=100)
for tf in ['H1','M30','M15','M5']:
    D=Data(tf)
    rep(D,ema_cross(D,50,100,2.5,'trail'),'Trend EMA50/100 cross, 2.5ATR trail')
    rep(D,ema_cross(D,50,200,2.5,'trail'),'Trend EMA50/200 cross, 2.5ATR trail')
    rep(D,ema_cross(D,50,100,2.5,'fixed'),'Trend EMA50/100 cross, SL2.5ATR TP3R')
    rep(D,roc(D,20 if tf=='H1' else 50,2.5,'trail'),'Momentum ROC20/50 zero-cross, 2.5ATR trail')
    rep(D,donch(D,20 if tf in('H1','M30') else 50,2.5 if tf=='H1' else 3,'trail'),'High-Low Donchian N20/50 breakout, ATR trail')
    rep(D,ema_cross(D,9,50,2.5,'trail'),'Small trend EMA9/50, 2.5ATR trail')
    rep(D,ema_cross(D,9,21,2.5,'trail'),'EMA9/21 cross, 2.5ATR trail')
for tf,p,l,tp,sl in [('M1',14,20,0.5,3),('M15',7,15,0.5,3),('M1',14,15,1,3),('M5',14,15,1,2),('M15',14,15,1,2)]:
    D=Data(tf); rep(D,rsi_mr(D,p,l,tp,sl),f'RSI{p}<{l} fade, TP {tp} / SL {sl} ATR')
