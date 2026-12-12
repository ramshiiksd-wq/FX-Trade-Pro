import sys
def rd(p): return {(int(r.split(",")[0]), int(r.split(",")[1])): tuple(float(x) for x in r.split(",")[2:]) for r in open(p) if r.strip()}
ref, got = rd(sys.argv[1]), rd(sys.argv[2])
miss = [k for k in ref if k not in got]; extra = [k for k in got if k not in ref]
bad = [k for k in ref if k in got and (ref[k][0] != got[k][0] or abs(ref[k][1] - got[k][1]) > 1e-4 or abs(ref[k][2] - got[k][2]) > 1e-4)]
print(f"{sys.argv[3]}: ref={len(ref)} mql={len(got)} missing={len(miss)} extra={len(extra)} side/level/risk_mismatch={len(bad)}")
for k in (miss + extra + bad)[:5]: print("   diff at", k, ref.get(k), got.get(k))
sys.exit(0 if not (miss or extra or bad) else 1)
