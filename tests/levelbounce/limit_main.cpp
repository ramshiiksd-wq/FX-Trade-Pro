// Offline check of the v3.38 limit-entry / breakeven core in the EA (the Eg* functions inside LB_CORE).
//   limit_main G <dir> <mql_signals.csv> <out.csv> <exit 0|1> <bars 0|1>   Level Bounce signals (now,tf,side,level,risk) -> limit fill result
//   limit_main E <dir> <signals.csv> <out.csv> <tf> <atrMult> <expiryBars> Small Trend raw signals (barOpen,side,atr,risk) -> limit fill result
//   limit_main B <dir> <signals.csv> <out.csv> <tf> <atrMult> <expiryBars> <limit 0|1> <be 0|1>   trade path with / without breakeven
// <dir> holds m1_path.csv (open epoch,o,h,l,c,halt) and bars_<tf>.csv (open epoch,o,h,l,c).
#include <stdio.h>
#include <string.h>
#include "lbcore.hpp"
struct Bars { long* t = nullptr; double *o = nullptr, *h = nullptr, *l = nullptr, *c = nullptr; int* halt = nullptr; long n = 0, cap = 0; };
static void load(const char* dir, const char* name, Bars& b, bool hasHalt) {
    char path[1024]; snprintf(path, sizeof path, "%s/%s", dir, name);
    FILE* f = fopen(path, "r"); if (!f) { fprintf(stderr, "cannot read %s\n", path); exit(2); }
    long t; double o, h, l, c; int hz = 0;
    for (;;) {
        int r = hasHalt ? fscanf(f, "%ld,%lf,%lf,%lf,%lf,%d", &t, &o, &h, &l, &c, &hz) : fscanf(f, "%ld,%lf,%lf,%lf,%lf", &t, &o, &h, &l, &c);
        if (r != (hasHalt ? 6 : 5)) break;
        if (b.n == b.cap) { b.cap = b.cap ? b.cap * 2 : 4096;
            b.t = (long*)realloc(b.t, b.cap * sizeof(long)); b.o = (double*)realloc(b.o, b.cap * sizeof(double));
            b.h = (double*)realloc(b.h, b.cap * sizeof(double)); b.l = (double*)realloc(b.l, b.cap * sizeof(double));
            b.c = (double*)realloc(b.c, b.cap * sizeof(double)); b.halt = (int*)realloc(b.halt, b.cap * sizeof(int)); }
        b.t[b.n] = t; b.o[b.n] = o; b.h[b.n] = h; b.l[b.n] = l; b.c[b.n] = c; b.halt[b.n] = hz; b.n++;
    }
    fclose(f);
}
static long firstAtOrAfter(const Bars& b, long t) { long lo = 0, hi = b.n; while (lo < hi) { long m = (lo + hi) / 2; if (b.t[m] < t) lo = m + 1; else hi = m; } return lo; }
static long indexOf(const Bars& b, long t) { long i = firstAtOrAfter(b, t); return (i < b.n && b.t[i] == t) ? i : -1; }

// walk M1 bars of a waiting limit exactly like the EA's pending order: 'F' fill, 'C' cancel (missed move), 'X' expired, 'W' no window
static char walk(const Bars& m1, int side, double lim, double cancelPx, long startT, long expT, long& fillT, double& fillPx, long& endJ) {
    long s = firstAtOrAfter(m1, startT), e = firstAtOrAfter(m1, expT);
    if (s >= m1.n || e <= s) return 'W';
    for (long j = s; j < e && j < m1.n; j++) {
        if (m1.halt[j]) continue;
        double px = 0; int r = EgM1Step(side, lim, cancelPx, m1.o[j], m1.h[j], m1.l[j], px);
        if (r == 1) { fillT = m1.t[j]; fillPx = px; endJ = j; return 'F'; }
        if (r == 2) { fillT = m1.t[j]; endJ = j; return 'C'; }
    }
    return 'X';
}
// trade path after a fill (or a market entry at e): stop is checked first, then the target, then breakeven arms for the NEXT bar
// (a mid-bar fill can only be stopped on its own bar). Returns pnl per 1 oz; reason 'S' stop, 'T' target, 'B' breakeven stop, 'E' time
static double trade(const Bars& m1, long j0, bool midbar, int side, double e, double sl, double tp, bool be, double trigDist, double buf, long maxBars, char& why) {
    double cur = sl; bool armed = false; long k0 = midbar ? j0 + 1 : j0;
    if (midbar && (side > 0 ? m1.l[j0] <= cur : m1.h[j0] >= cur)) { why = 'S'; return (cur - e) * side; }
    long end = j0 + maxBars; if (end > m1.n) end = m1.n;
    for (long k = k0; k < end; k++) {
        if (m1.halt[k]) continue;
        if (side > 0 ? m1.o[k] <= cur : m1.o[k] >= cur) { why = armed ? 'B' : 'S'; return (m1.o[k] - e) * side; }
        if (side > 0 ? m1.l[k] <= cur : m1.h[k] >= cur) { why = armed ? 'B' : 'S'; return (cur - e) * side; }
        if (side > 0 ? m1.h[k] >= tp : m1.l[k] <= tp) { why = 'T'; return (tp - e) * side; }
        if (be && !armed) {
            double bid = side > 0 ? m1.h[k] : 0, ask = side < 0 ? m1.l[k] : 0;     // the best price this bar offered
            double ns = EgBeNewSL(side, e, cur, bid, ask, trigDist, buf);
            if (ns != 0) { cur = ns; armed = true; }
        }
    }
    why = 'E'; return (m1.c[end - 1] - e) * side;
}
int main(int argc, char** argv) {
    if (argc < 5) { fprintf(stderr, "usage\n"); return 2; }
    char mode = argv[1][0]; const char* d = argv[2];
    Bars m1; load(d, "m1_path.csv", m1, true);
    FILE* in = fopen(argv[3], "r"); FILE* out = fopen(argv[4], "w"); if (!in || !out) { fprintf(stderr, "io\n"); return 2; }
    int n = 0;
    if (mode == 'G') {
        int exitMode = atoi(argv[5]); Bars b5, b15; load(d, "bars_5.csv", b5, false); load(d, "bars_15.csv", b15, false);
        long now; int tf, side; double level, risk;
        while (fscanf(in, "%ld,%d,%d,%lf,%lf", &now, &tf, &side, &level, &risk) == 5) {
            const Bars& b = tf == 15 ? b15 : b5; long k = indexOf(b, now - tf * 60); if (k < 0) { fprintf(stderr, "no bar\n"); return 2; }
            double sigClose = b.c[k], offset = 0.0, lim = EgLimitPriceG(side, level, offset);
            char st = 'P'; long fT = 0, endJ = 0; double fPx = 0, sl = 0, tp = 0, cancelPx = 0; long expT = EgExpiryUtc(now, tf, 4);
            if (EgPullbackOk(side, sigClose, lim)) {
                double lr = 0, cTP = 0, lTP = 0, lSL = 0;
                bool ok = true;
                if (exitMode == 0) { ok = EgStructRiskFrom(side, lim, level, b.h[k], b.l[k], tf, lr); lSL = lr; lTP = 2.0 * lr; cTP = 2.0 * risk; }
                else { lSL = 4.0; lTP = 6.0; cTP = 6.0; }
                cancelPx = EgCancelPx(side, sigClose, cTP);
                if (!ok) st = 'V';   // stop from the limit would be wider than the cap: signal skipped
                else {
                    st = walk(m1, side, lim, cancelPx, now, expT, fT, fPx, endJ);
                    if (st == 'F') { sl = lim - side * lSL; tp = lim + side * lTP; }
                }
            }
            fprintf(out, "%ld,%d,%d,%c,%ld,%.6f,%.6f,%.6f,%.6f,%.6f\n", now, tf, side, st, fT, fPx, sl, tp, cancelPx, lim); n++;
        }
    } else {
        int tf = atoi(argv[5]); double mult = atof(argv[6]); int bars = atoi(argv[7]);
        int useLimit = mode == 'B' ? atoi(argv[8]) : 1, be = mode == 'B' ? atoi(argv[9]) : 0;
        Bars bt; load(d, tf == 15 ? "bars_15.csv" : "bars_5.csv", bt, false);
        long bo; int side; double atr, risk;
        while (fscanf(in, "%ld,%d,%lf,%lf", &bo, &side, &atr, &risk) == 4) {
            long k = indexOf(bt, bo); if (k < 0) { fprintf(stderr, "no bar\n"); return 2; }
            double sigClose = bt.c[k]; long now = bo + tf * 60;
            double lim = EgLimitPriceE(side, sigClose, atr, mult), cancelPx = EgCancelPx(side, sigClose, 2.0 * risk);
            char st = 'P'; long fT = 0, endJ = 0; double fPx = 0, sl = 0, tp = 0; long expT = EgExpiryUtc(now, tf, bars);
            if (useLimit) {
                if (EgPullbackOk(side, sigClose, lim)) {
                    st = walk(m1, side, lim, cancelPx, now, expT, fT, fPx, endJ);
                    if (st == 'F') { sl = EgSlFromFill(side, fPx, risk); tp = EgTpFromFill(side, fPx, 2.0 * risk); }
                }
            } else {
                long j = firstAtOrAfter(m1, now); st = (j < m1.n) ? 'F' : 'W'; fT = (j < m1.n) ? m1.t[j] : 0; fPx = sigClose; endJ = j;
                sl = EgSlFromFill(side, sigClose, risk); tp = EgTpFromFill(side, sigClose, 2.0 * risk);
            }
            if (mode == 'E') { fprintf(out, "%ld,%d,%c,%ld,%.6f,%.6f,%.6f,%.6f,%.6f\n", bo, side, st, fT, fPx, sl, tp, cancelPx, lim); n++; continue; }
            if (st != 'F') { fprintf(out, "%ld,%d,%c,0,0.000000\n", bo, side, st); n++; continue; }
            // limit fills land mid-bar (or at the open when the bar gapped through); a market entry starts on the next M1 bar
            bool mid = useLimit && fPx != m1.o[endJ];
            char why = 'E'; double pnl = trade(m1, endJ, mid, side, fPx, sl, tp, be != 0, risk, 0.3, 12 * 60, why);
            fprintf(out, "%ld,%d,F,%c,%.6f\n", bo, side, why, pnl); n++;
        }
    }
    fclose(out); printf("limit core rows: %d\n", n); return 0;
}
