import pandas as pd, numpy as np, glob, os
M = {'M1':'GOLD_M1_','M5':'GOLD_M5_','M15':'GOLD_M15_','M30':'GOLD_M30_','H1':'GOLD_H1_','H4':'GOLD_H4_'}
for tf,key in M.items():
    f=[p for p in glob.glob('/mnt/user-data/uploads/*.csv') if key in p][0]
    d=pd.read_csv(f,sep='\t')
    d.columns=[c.strip('<>').lower() for c in d.columns]
    d['dt']=pd.to_datetime(d['date']+' '+d['time'],format='%Y.%m.%d %H:%M:%S')
    d=d.drop_duplicates('dt').sort_values('dt').reset_index(drop=True)
    d=d[['dt','open','high','low','close','tickvol','spread']]
    bad=((d.high<d[['open','close']].max(axis=1))|(d.low>d[['open','close']].min(axis=1))).sum()
    print(tf,len(d),d.dt.iloc[0],d.dt.iloc[-1],'bad',bad,'spread pts med',d.spread.median(),
          'close range',d.close.min(),d.close.max(),'medrange',(d.high-d.low).median().round(2))
    d.to_pickle(f'data/{tf}.pkl')
