import pandas as pd, numpy as np
def load(p):
    d=pd.read_csv(p,sep='\t')
    d.columns=[c.strip('<>').lower() for c in d.columns]
    d['t']=pd.to_datetime(d['date']+' '+d['time'],format='%Y.%m.%d %H:%M:%S')
    return d.set_index('t')[['open','high','low','close','tickvol','spread']]
