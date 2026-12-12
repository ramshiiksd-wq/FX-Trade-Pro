#!/usr/bin/env python3
"""Builds BacktestData/xm_gold_m5_seed.bin (bundled in the app) from an MT5 / XM M5 export.

Input: MT5 "Export bars" file, tab separated, <DATE> <TIME> <OPEN> <HIGH> <LOW> <CLOSE> <TICKVOL> <VOL> <SPREAD>, server time
(XM: New York + 7 h; converted to UTC: minus 2 h in New York winter, minus 3 h in New York summer).
Output format "XMB1" (little endian), read by BacktestHistory.decode:
  magic "XMB1", UInt32 count, UInt32 flags (1 = XM GOLD, 2 = spot not XM), then per bar:
  UInt32 open time (UTC minutes since 1970), Int32 open / high / low / close (cents), UInt32 tick volume, UInt16 spread (points)
Usage: make_seed.py <export.csv> <out.bin> [days]   (days = keep only the last N days; default all)"""
import sys, struct
from datetime import datetime, timezone
from zoneinfo import ZoneInfo
NY = ZoneInfo("America/New_York")
src, out = sys.argv[1], sys.argv[2]
days = int(sys.argv[3]) if len(sys.argv) > 3 else 0
rows = []
for raw in open(src, encoding="utf-8"):
    line = raw.strip()
    if not line or line.startswith("<"): continue
    p = line.split("\t")
    d = datetime.strptime(p[0] + " " + p[1], "%Y.%m.%d %H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
    off = int(datetime.fromtimestamp(d - 7200, NY).utcoffset().total_seconds() // 3600) + 7
    t = int(d - off * 3600)
    rows.append((t // 60, *[int(round(float(x) * 100)) for x in p[2:6]], int(p[6]), int(p[8]) if len(p) > 8 else 0))
rows.sort()
if days:
    last = rows[-1][0]
    rows = [r for r in rows if r[0] >= last - days * 1440]
with open(out, "wb") as f:
    f.write(b"XMB1"); f.write(struct.pack("<II", len(rows), 1))
    for r in rows: f.write(struct.pack("<IiiiiIH", r[0], r[1], r[2], r[3], r[4], min(r[5], 2**32 - 1), min(max(r[6], 0), 65535)))
print("bars", len(rows), "bytes", 12 + 26 * len(rows))
