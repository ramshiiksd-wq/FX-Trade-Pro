#!/usr/bin/env python3
"""Writes the bundled XM GOLD M5 seed (BacktestData/xm_gold_m5_seed.bin, XMB1) back out as an MT5 / XM export CSV
(tab separated, server time = New York + 7 h) so CI can run the parity tests without the private export file.
Usage: seed_to_csv.py <seed.bin> <out.csv>"""
import sys, struct
from datetime import datetime, timezone
from zoneinfo import ZoneInfo
NY = ZoneInfo("America/New_York")
data = open(sys.argv[1], "rb").read()
assert data[:4] == b"XMB1"
n, flags = struct.unpack_from("<II", data, 4)
with open(sys.argv[2], "w", newline="") as f:
    f.write("<DATE>\t<TIME>\t<OPEN>\t<HIGH>\t<LOW>\t<CLOSE>\t<TICKVOL>\t<VOL>\t<SPREAD>\r\n")
    for k in range(n):
        t, o, h, l, c, v, s = struct.unpack_from("<IiiiiIH", data, 12 + 26 * k)
        utc = t * 60
        off = int(datetime.fromtimestamp(utc, NY).utcoffset().total_seconds() // 3600) + 7
        d = datetime.fromtimestamp(utc + off * 3600, timezone.utc)
        f.write("%s\t%s\t%.2f\t%.2f\t%.2f\t%.2f\t%d\t0\t%d\r\n" % (d.strftime("%Y.%m.%d"), d.strftime("%H:%M:%S"), o / 100, h / 100, l / 100, c / 100, v, s))
print("bars", n)
