#!/usr/bin/env python3
"""Reference for the Small Trend trend-filter switch (v3.38). Uses the research scripts (xauusd-backtest/small-trend-limit-2026-12-06/limit_entry.py,
which loads the same M1 data) for the 1H / 30M biases and for the kept-signal lists with the filter on and off.
Needs the research folder: BACKTEST_DIR (default /workspace/xauusd-backtest). Writes trend_<tf>.csv (raw signals + biases) and keep_<tf>_<on|off>.csv.
Usage: make_ref_trend.py <outdir>   (outdir already holds ref_<tf>.csv from make_ref.py). Exit 3 when the research folder is missing (test skipped)."""
import os, sys
out = sys.argv[1]; root = os.environ.get("BACKTEST_DIR", "/workspace/xauusd-backtest")
lim = os.path.join(root, "small-trend-limit-2026-12-06")
if not os.path.exists(os.path.join(lim, "limit_entry.py")): print("SKIPPED: research folder not found:", lim); sys.exit(3)
sys.path.insert(0, lim); sys.argv = ["x"]
import numpy as np, pandas as pd, limit_entry as LE
M = LE.M
for tf in (5, 15):
    df = LE.dfs[tf]
    h1 = M.htf_bias_series(LE.dfs[60], 60, df, tf, True); m30 = M.htf_bias_series(LE.dfs[30], 30, df, tf, False)
    pos = {int(t.timestamp()): i for i, t in enumerate(df.index)}
    with open(f"{out}/trend_{tf}.csv", "w") as f:
        for ln in open(f"{out}/ref_{tf}.csv"):
            t, side = ln.split(",")[:2]; i = pos[int(t)]
            f.write(f"{t},{side},{int(h1[i]) if np.isfinite(h1[i]) else 0},{int(m30[i]) if np.isfinite(m30[i]) else 0}\n")
    for name, on in (("on", True), ("off", False)):
        sigs, _, _ = LE.make_signals(tf, trend=on)
        with open(f"{out}/keep_{tf}_{name}.csv", "w") as f:
            for s in sigs: f.write(f"{int(s['entry_ts'].timestamp()) - tf * 60},{s['side']}\n")
        print(f"python make_signals tf={tf} trend={name}: {len(sigs)}")
