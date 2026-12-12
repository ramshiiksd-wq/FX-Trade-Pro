"""Usage: python run_backtest.py data/GOLD_1m.csv GOLD
CSV columns: time,open,high,low,close  (export 1-minute bars from MT5)"""
import sys, pandas as pd
from engine.backtest import load_csv, sweep
from engine.config import TIMEFRAMES
pd.set_option("display.width", 200)
path, sym = sys.argv[1], sys.argv[2]
res = sweep(load_csv(path), sym, TIMEFRAMES)
print(res.head(10).to_string(index=False))
res.to_csv(f"backtest_{sym}.csv", index=False)
