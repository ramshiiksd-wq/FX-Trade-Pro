import sys
def rd(p): return {int(r.split(",")[0]): (int(r.split(",")[1]), float(r.split(",")[2]), float(r.split(",")[3])) for r in open(p) if r.strip()}
ref, got = rd(sys.argv[1]), rd(sys.argv[2])
miss = [t for t in ref if t not in got]; extra = [t for t in got if t not in ref]
side_bad = [t for t in ref if t in got and ref[t][0] != got[t][0]]
risk_bad = [t for t in ref if t in got and abs(ref[t][2] - got[t][2]) > 0.02 * ref[t][2] + 0.01]
print(f"ref={len(ref)} swift={len(got)} missing={len(miss)} extra={len(extra)} side_mismatch={len(side_bad)} risk_mismatch={len(risk_bad)}")
sys.exit(0 if not (miss or extra or side_bad or risk_bad) else 1)
