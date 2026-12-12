"""Python port of the EA's AI watcher (v3.33+): setups B/Q/N/K, vote fallback, ADX>=20, higher-TF trend agreement, AiTrendAllows."""
import sys; sys.path.insert(0,'.'); sys.path.insert(0,'../../server-engine')
from bt import *
import warnings; warnings.filterwarnings('ignore')
from grid import adx as adx_fn
M5=load('/mnt/user-data/uploads/GOLD_M5_202507030555_202611250320.csv')
M15=load('/mnt/user-data/uploads/GOLD_M15_202301030100_202611250315.csv')
AGG={'open':'first','high':'max','low':'min','close':'last','tickvol':'sum','spread':'last'}
rs=lambda df,r: df.resample(r).agg(AGG).dropna()
MIN={'M5':5,'M15':15,'M30':30,'H1':60,'H4':240}
def frame(tf):
    if tf=='M5': return M5
    if tf=='M15': return M15
    return rs(M15,{'M30':'30min','H1':'1h','H4':'4h'}[tf])
def htf_bias(base,tf,trend_tf):
    """EMA50>200 sign of the higher TF, only from completed bars (no look-ahead)"""
    h=frame(trend_tf) if trend_tf!='M5' else M5
    s=np.sign(ema(h.close,50)-ema(h.close,200))
    avail=s.copy(); avail.index=avail.index+pd.Timedelta(minutes=MIN[trend_tf])
    T=base.index+pd.Timedelta(minutes=MIN[tf])
    out=pd.merge_asof(pd.DataFrame({'T':T}).sort_values('T'),pd.DataFrame({'T':avail.index,'v':avail.values}),on='T')
    return pd.Series(out['v'].values,index=base.index).fillna(0)
NEXT={'M5':'M15','M15':'M30','M30':'H1','H1':'H4','H4':'H4'}
def ai_signal(tf,vote=True,votepct=7,adxmin=20,trend_agree=True,use_allows=True,setups='BQNK'):
    df=frame(tf); c,o,h,l=df.close,df.open,df.high,df.low
    e50,e200=ema(c,50),ema(c,200); r=rsi(c,14)
    hi20=h.rolling(20).max().shift(); lo20=l.rolling(20).min().shift()
    # B bounce, Q liquidity sweep, N swing, K breakout
    B_b=(l<=e50)&(c>e50)&(c>o); B_s=(h>=e50)&(c<e50)&(c<o)
    Q_b=(l<lo20)&(c>lo20)&(c>o)&(c>h.shift()); Q_s=(h>hi20)&(c<hi20)&(c<o)&(c<l.shift())
    N_b=(e50>e200)&(r.shift()<45)&(r>=45); N_s=(e50<e200)&(r.shift()>55)&(r<=55)
    K_b=(c>hi20)&(c>o); K_s=(c<lo20)&(c<o)
    buy=pd.Series(False,df.index); sell=buy.copy()
    for k,(b,s) in {'B':(B_b,B_s),'Q':(Q_b,Q_s),'N':(N_b,N_s),'K':(K_b,K_s)}.items():
        if k in setups: buy|=b; sell|=s
    ax,pdi,mdi=adx_fn(df)
    # vote fallback when both/none
    if vote:
        e9,e21=ema(c,9),ema(c,21); macd=ema(c,12)-ema(c,26); hist=macd-ema(macd,9)
        tb=htf_bias(df,tf,NEXT[tf]); hh=h.rolling(3).max().shift(); ll=l.rolling(3).min().shift()
        vb=((tb>0).astype(int)+(e50>e200)+(c>e50)+(c>e200)+(e9>e21)+((r>50)&(r<72))+(hist>0)+(pdi>mdi)+(c>o)+(c>hh)).astype(int)
        vs=((tb<0).astype(int)+(e50<e200)+(c<e50)+(c<e200)+(e9<e21)+((r<50)&(r>28))+(hist<0)+(mdi>pdi)+(c<o)+(c<ll)).astype(int)
        vbuy=(vb>=votepct)&(vb>vs)&(r<75); vsell=(vs>=votepct)&(vs>vb)&(r>25)
        amb=(buy==sell)
        buy2=np.where(amb,vbuy,buy&~sell); sell2=np.where(amb,vsell,sell&~buy)
        buy=pd.Series(buy2,df.index); sell=pd.Series(sell2,df.index)
    else:
        buy,sell=buy&~sell,sell&~buy
    sig=buy.astype(int)-sell.astype(int)
    sig=sig.where(ax>=adxmin,0)
    if trend_agree:
        tb=htf_bias(df,tf,NEXT[tf]); sig=sig.where(sig==tb,0)
    if use_allows:
        t30=htf_bias(df,tf,'M30') if tf in('M5','M15') else None
        t1=htf_bias(df,tf,'H1') if tf!='H4' else htf_bias(df,tf,'H4')
        down=(t1<0)&((t30<0) if t30 is not None else True); up=(t1>0)&((t30>0) if t30 is not None else True)
        sweepb=(Q_b if 'Q' in setups else Q_b)|False; sweeps=Q_s
        sig=sig.where(~((sig>0)&down&~sweepb),0); sig=sig.where(~((sig<0)&up&~sweeps),0)
        a=atr(df,14); net=c-c.shift(5)
        sig=sig.where(~((sig>0)&(net<-2*a)&~sweepb),0); sig=sig.where(~((sig<0)&(net>2*a)&~sweeps),0)
    return df,sig
if __name__=='__main__':
    split=pd.Timestamp('2025-07-01'); rows=[]
    for tf in ['M5','M15','M30','H1','H4']:
        for vote in [False,True]:
            df,sig=ai_signal(tf,vote=vote); a=atr(df,14)
            for sl,tp in [(1.2,2.0),(2,2),(2,4),(3,3),(3,6),(1.5,3)]:
                r=sim(df,sig,a*sl,a*tp,hold=60)
                if tf=='M5': i,o=stats(r[r.index<pd.Timestamp('2026-02-15')]),stats(r[r.index>=pd.Timestamp('2026-02-15')])
                else: i,o=stats(r[r.index<split]),stats(r[r.index>=split])
                if i.get('n',0)<20 or o.get('n',0)<15: continue
                rows.append(dict(tf=tf,vote=vote,sl=sl,tp=tp,inN=i['n'],inPF=i['pf'],inNet=i['net'],ooN=o['n'],ooPF=o['pf'],ooNet=o['net'],ooDD=o['dd']))
    R=pd.DataFrame(rows); R.to_csv('ai_results.csv',index=False); pd.set_option('display.width',200)
    print('CURRENT EA setting (sl1.2 tp2.0, vote on/off):'); print(R[(R.sl==1.2)].to_string(index=False))
    R['m']=R[['inPF','ooPF']].min(axis=1)
    print('\nBEST by min(inPF,ooPF):'); print(R.sort_values('m',ascending=False).head(12).to_string(index=False))
