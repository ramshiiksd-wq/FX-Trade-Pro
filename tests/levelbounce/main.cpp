// Offline check of the EA's Level Bounce core. Usage: lbtest <dir with bars_5/15/30/60.csv> <tf 0|5|15> <trend 0|1> <exit 0|1> <out.csv>
// Walks the 5M closes like the EA's timer: rebuild levels, evaluate the closed 15M bar (if it closed now), then the closed 5M bar.
#include <stdio.h>
#include <string.h>
#include "lbcore.hpp"
struct Bars { long* t = nullptr; double *o = nullptr, *h = nullptr, *l = nullptr, *c = nullptr; long n = 0, cap = 0; };
static void load(const char* dir, const char* name, Bars& b) {
    char path[1024]; snprintf(path, sizeof path, "%s/%s", dir, name);
    FILE* f = fopen(path, "r"); if (!f) { fprintf(stderr, "cannot read %s\n", path); exit(2); }
    long t; double o, h, l, c;
    while (fscanf(f, "%ld,%lf,%lf,%lf,%lf", &t, &o, &h, &l, &c) == 5) {
        if (b.n == b.cap) { b.cap = b.cap ? b.cap * 2 : 4096;
            b.t = (long*)realloc(b.t, b.cap * sizeof(long)); b.o = (double*)realloc(b.o, b.cap * sizeof(double));
            b.h = (double*)realloc(b.h, b.cap * sizeof(double)); b.l = (double*)realloc(b.l, b.cap * sizeof(double));
            b.c = (double*)realloc(b.c, b.cap * sizeof(double)); }
        b.t[b.n] = t; b.o[b.n] = o; b.h[b.n] = h; b.l[b.n] = l; b.c[b.n] = c; b.n++;
    }
    fclose(f);
}
// last `win` bars of b with index < end (all closed at `now`), oldest first, like CopyRates of closed bars
static void window(const Bars& b, long end, int win, MArr<double>& h, MArr<double>& l, MArr<long>& t, MArr<double>& c) {
    long s = end - win; if (s < 0) s = 0; int n = (int)(end - s);
    ArrayResize(h, n); ArrayResize(l, n); ArrayResize(t, n); ArrayResize(c, n);
    for (int i = 0; i < n; i++) { h[i] = b.h[s + i]; l[i] = b.l[s + i]; t[i] = b.t[s + i]; c[i] = b.c[s + i]; }
}
int main(int argc, char** argv) {
    if (argc < 6) { fprintf(stderr, "usage\n"); return 2; }
    const char* d = argv[1]; int tfMode = atoi(argv[2]); bool trend = atoi(argv[3]) != 0; int exitMode = atoi(argv[4]);
    Bars b5, b15, b30, b60;
    load(d, "bars_5.csv", b5); load(d, "bars_15.csv", b15); load(d, "bars_30.csv", b30); load(d, "bars_60.csv", b60);
    FILE* out = fopen(argv[5], "w");
    LbResetState();
    long j15 = 0, j30 = 0, j60 = 0; int nsig = 0;
    MArr<double> h5, l5, c5, h15, l15, c15, hh, ll, c30, c60, lv; MArr<long> t5, t15, tt;
    for (long i = 0; i < b5.n; i++) {
        long now = b5.t[i] + 300;
        while (j15 < b15.n && b15.t[j15] + 900 <= now) j15++;
        while (j30 < b30.n && b30.t[j30] + 1800 <= now) j30++;
        while (j60 < b60.n && b60.t[j60] + 3600 <= now) j60++;
        window(b5, i + 1, 400, h5, l5, t5, c5);
        window(b15, j15, 200, h15, l15, t15, c15);
        window(b30, j30, 1000, hh, ll, tt, c30);
        window(b60, j60, 1000, hh, ll, tt, c60);
        int nl = LbBuildLevels(h5, l5, t5, ArraySize(h5), h15, l15, t15, ArraySize(h15), now, lv);
        int h1 = LbBiasH1(c60, ArraySize(c60)), m30 = LbBiasM30(c30, ArraySize(c30));
        for (int pass = 0; pass < 2; pass++) {
            int tf = pass == 0 ? 15 : 5;
            if (tfMode != 0 && tfMode != tf) continue;
            const Bars& b = tf == 15 ? b15 : b5;
            long k;
            if (tf == 15) { if (j15 == 0 || b15.t[j15 - 1] + 900 != now) continue; k = j15 - 1; } else k = i;
            double level = 0, risk = 0; int why = 0;
            int side = LbBarSide(lv, nl, b.o[k], b.h[k], b.l[k], b.c[k], level);
            if (side == 0) continue;
            int acc = LbDecide(side, level, b.h[k], b.l[k], b.c[k], now, tf, h1, m30, trend, exitMode, risk, why);
            if (acc == 0) continue;
            fprintf(out, "%ld,%d,%d,%.6f,%.6f\n", now, tf, acc, level, risk); nsig++;
        }
    }
    fclose(out); printf("mql-core signals: %d\n", nsig); return 0;
}
