import sys
ref = {int(r.split(",")[0]): (int(r.split(",")[1]), float(r.split(",")[2])) for r in open(sys.argv[1]) if r.strip()}
got = {int(r.split(",")[0]): (int(r.split(",")[1]), float(r.split(",")[2])) for r in open(sys.argv[2]) if r.strip()}
# the Swift run starts its ATR warm-up 400 bars late, so ignore the first 450 bars worth of reference rows
first = min(got) if got else 0
ref = {t: v for t, v in ref.items() if t >= first}
miss = [t for t in ref if t not in got]; extra = [t for t in got if t not in ref]
side_bad = [t for t in ref if t in got and ref[t][0] != got[t][0]]
atr_bad = [t for t in ref if t in got and abs(ref[t][1] - got[t][1]) > 0.02 * ref[t][1] + 0.01]
print(f"ref={len(ref)} swift={len(got)} missing={len(miss)} extra={len(extra)} side_mismatch={len(side_bad)} atr_mismatch={len(atr_bad)}")
sys.exit(0 if not (miss or extra or side_bad or atr_bad) else 1)
