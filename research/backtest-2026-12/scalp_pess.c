// pessimistic variant: same as scalp.c but the fill bar's adverse extreme counts AFTER the fill, and trailing waits for the bar close
#include <math.h>
int scalp(int n, const double *O, const double *H, const double *L, const double *C, const double *spr,
          const double *buyLv, const double *sellLv, const double *R,
          double aOff, double bSL, double cTrail, double minSL, int maxHold, int start, int end,
          int *ei, int *xi, signed char *dir, double *pnl, int maxtr)
{
    int nt = 0; int i = start;
    while (i < end && nt < maxtr) {
        double r = R[i]; if (!(r > 0)) { i++; continue; }
        double off = aOff * r, sl = bSL * r, tr = cTrail * r; if (sl < minSL) sl = minSL; if (tr < minSL) tr = minSL;
        double sp = spr[i];
        double B = isnan(buyLv[i]) ? NAN : buyLv[i] - off, S = isnan(sellLv[i]) ? NAN : sellLv[i] + off;
        if (!isnan(B) && O[i] + sp >= B) B = NAN; if (!isnan(S) && O[i] <= S) S = NAN;
        int hb = !isnan(B) && H[i] + sp >= B, hs = !isnan(S) && L[i] <= S;
        if (!hb && !hs) { i++; continue; }
        int s = hb ? 1 : -1; double e = s > 0 ? B : S, st = e - s * sl;
        if (hb && hs) { ei[nt]=i; xi[nt]=i; dir[nt]=s; pnl[nt]=-sl; nt++; i++; continue; }
        if ((s > 0 && L[i] <= st) || (s < 0 && H[i] + sp >= st)) { ei[nt]=i; xi[nt]=i; dir[nt]=s; pnl[nt]=-sl; nt++; i++; continue; }
        double best = s > 0 ? H[i] : L[i] + sp; int j = i + 1, done = 0;
        for (; j < end && j - i <= maxHold; j++) {
            if (s > 0) { if (O[j] <= st) { pnl[nt]=O[j]-e; done=1; break; } if (L[j] <= st) { pnl[nt]=st-e; done=1; break; }
                         if (H[j] > best) best = H[j]; if (best - tr > st) st = best - tr; }
            else { if (O[j]+spr[j] >= st) { pnl[nt]=e-O[j]-spr[j]; done=1; break; } if (H[j]+spr[j] >= st) { pnl[nt]=e-st; done=1; break; }
                   if (L[j]+spr[j] < best) best = L[j]+spr[j]; if (best + tr < st) st = best + tr; }
        }
        if (!done) { if (j >= end) j = end - 1; if (j - i > maxHold) j = i + maxHold; pnl[nt] = s > 0 ? C[j]-e : e-C[j]-spr[j]; }
        ei[nt]=i; xi[nt]=j; dir[nt]=s; nt++; i = j + 1;
    }
    return nt;
}
