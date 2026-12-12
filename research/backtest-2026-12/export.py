import pandas as pd, numpy as np, json, pickle
r = pd.read_csv('results_graded.csv')
curves = pickle.load(open('curves.pkl','rb'))
TFN={'M1':'1m','M5':'5m','M15':'15m','M30':'30m','H1':'1h','H4':'4h'}
def ptxt(p):
    p=json.loads(p); m={'tp_m':'TP {}×ATR','sl_m':'SL {}×ATR','k':'swing {} bars','r':'reward {}R','trail_m':'trail {}×ATR',
      'n_break':'{}-bar breakout','tp_usd':'TP ${}','sl_usd':'SL ${}','s':'stretch > {} ATR','fast':'EMA{}','slow':'EMA{}'}
    out=[]
    for k,v in p.items():
        if k=='trend': out.append('EMA50 trend filter' if v else 'no trend filter')
        elif k=='need_hh': out.append('needs HH+HL' if v else 'HL only')
        elif k=='filt': out.append('EMA50 filter' if v else 'no filter')
        elif k=='tp_mode': out.append('TP at EMA20' if v=='mean' else 'TP halfway to EMA20')
        elif k=='k' and 'Bollinger' in str(p): out.append(f'bands {v}σ')
        else: out.append(m.get(k,k+' {}').format(v))
    return ', '.join(out)
VC={'EMA21 pullback scalp':'scalp-ema','Bollinger snap-back scalp':'scalp-bb','EMA cross + ATR trailing stop':'trend-cross',
 'Trend breakout, fixed $ target':'move3050','Support/resistance bounce':'sr-bounce','Support/resistance breakout':'sr-break',
 'Engulfing':'candle-engulf','Pin bar':'candle-pin','Inside-bar breakout':'candle-inside','Higher-low buy, lower-high sell':'hl-lh',
 'RSI 60/40 thrust':'mom-rsi','10-bar burst > 2 ATR':'mom-burst','Close crosses EMA9 + trail':'ema9-cross','Pullback to EMA9 in trend':'ema9-pull',
 'Stretched from EMA20, snap back':'stretch','Buy-side / sell-side OB retest':'ob'}
r['key']=[f"{VC[v]}-{t.lower()}" for v,t in zip(r.variant,r.tf)]
r['timeframe']=r.tf.map(TFN)
r['settings']=[ptxt(p) if 'Bollinger' not in v else ptxt(p).replace('swing','bands').replace(' bars','σ') for p,v in zip(r.params,r.variant)]
r['grade_letter']=r.grade.str[0]; r['grade_label']=r.grade.str[3:].str.strip()
order={'Scalping':1,'Small trend':2,'$30-$50 move':3,'Gambling S/R scalp':4,'Candle':5,'High-Low / Low-High':6,'Momentum':7,'EMA9':8,'Stretch':9,'Order block':10}
r['family_order']=r.family.map(order)
keep=['key','family','family_order','variant','timeframe','tf','settings','grade_letter','grade_label','train_trades','train_pf','test_from','test_trades','test_win','test_pf',
      'test_net','test_maxdd','test_avg','test_pf_slip','grid_test_profitable_pct','grid_size','test_long_net','test_short_net','years_profitable','years_total','last3m_n','last3m_pf','period']
out=r[keep].copy()
for c in out.columns:
    if out[c].dtype==float: out[c]=out[c].replace([np.inf,-np.inf],np.nan).round(2)
rows=json.loads(out.to_json(orient='records'))
meta=[dict(label='sim.c (trade simulator)',value=open('sim.c').read(),type='code',lang='c'),
      dict(label='engine.py (indicators, metrics)',value=open('engine.py').read(),type='code',lang='python'),
      dict(label='strategies.py (rules + parameter grids)',value=open('strategies.py').read(),type='code',lang='python'),
      dict(label='runall.py (train/test runner)',value=open('runall.py').read(),type='code',lang='python'),
      dict(label='analyze.py (grading)',value=open('analyze.py').read(),type='code',lang='python'),
      dict(label='Input',value='GOLD M1/M5/M15/M30/H1/H4 MT5 exports (bid OHLC + spread in points)')]
json.dump(dict(rows=rows,meta=meta),open('out/ranking.json','w'))
# equity for A/B grades
eq=[]
for _,b in r.iterrows():
    c=curves[(b.family,b.variant,b.tf)]
    t=pd.to_datetime(c['t']); e=c['eq']
    idx=np.unique(np.linspace(0,len(e)-1,min(len(e),150)).astype(int))
    for i in idx:
        eq.append(dict(key=b.key,date=str(t[i])[:10],equity=round(float(e[i]),1),phase='test' if t[i]>=pd.Timestamp(c['split']) else 'train'))
pd.DataFrame(eq).to_csv('out/equity.csv',index=False)
a=pd.read_csv('all_runs.csv'); m=a[a.family=='$30-$50 move'].copy()
g=[]
for _,x in m.iterrows():
    p=json.loads(x.params)
    g.append(dict(timeframe=TFN[x.tf],tf=x.tf,breakout=p['n_break'],tp_usd=p['tp_usd'],sl_usd=p['sl_usd'],
                  train_pf=round(x.train_pf,2),test_pf=round(x.test_pf,2),test_trades=int(x.test_trades),test_net=round(x.test_net,0),test_win=round(x.test_win,1)))
pd.DataFrame(g).to_csv('out/move_grid.csv',index=False)
print(len(rows),len(eq),len(g)); import os; print({f:os.path.getsize('out/'+f) for f in os.listdir('out')})
print(out[out.grade_letter.isin(['A','B'])][['key','settings']].to_string())
