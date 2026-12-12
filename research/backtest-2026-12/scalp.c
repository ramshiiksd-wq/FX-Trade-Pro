// Level-stop scalper on 1M bars (bid OHLC + spread $), with an intrabar price path:
// green bar O -> L -> H -> C, red bar O -> H -> L -> C (standard OHLC path assumption). Each leg is monotone.
// Flat: buy-stop at buyLv[i] - off (ask) and sell-stop at sellLv[i] + off (bid) work during bar i (placed only if away from the open).
// In a trade: stop sl from the fill, trailing tr behind the best price, updated continuously along the path (like a 0.5 s trail).
// Exit after maxHold bars at the close. One position at a time; after an exit the next entry can only come from the next bar.
#include <math.h>
int scalp(int n, const double *O, const double *H, const double *L, const double *C, const double *spr,
          const double *buyLv, const double *sellLv, const double *R,
          double aOff, double bSL, double cTrail, double minSL, int maxHold, int start, int end,
          int *ei, int *xi, signed char *dir, double *pnl, int maxtr)
{
    int nt = 0;
    int pos = 0;            // 0 flat, +1 long, -1 short
    double entry = 0, stop = 0, best = 0, tr = 0;
    int eBar = 0;
    for (int i = start; i < end && nt < maxtr; i++) {
        double sp = spr[i];
        double pts[4];
        pts[0] = O[i];
        if (C[i] >= O[i]) { pts[1] = L[i]; pts[2] = H[i]; } else { pts[1] = H[i]; pts[2] = L[i]; }
        pts[3] = C[i];
        double B = NAN, S = NAN;
        if (pos == 0) {
            double r = R[i];
            if (r > 0) {
                double off = aOff * r, sl0 = bSL * r; tr = cTrail * r;
                if (sl0 < minSL) sl0 = minSL;
                if (tr < minSL) tr = minSL;
                if (!isnan(buyLv[i])) { B = buyLv[i] - off; if (O[i] + sp >= B) B = NAN; }
                if (!isnan(sellLv[i])) { S = sellLv[i] + off; if (O[i] <= S) S = NAN; }
                // remember the stop size for a fill in this bar
                stop = sl0;
            }
        }
        int exited = 0;
        for (int k = 0; k < 3; k++) {
            double a = pts[k], b = pts[k + 1];
            if (pos == 0) {
                if (exited) break;
                if (b > a && !isnan(B) && b + sp >= B) {           // up leg reaches the buy-stop (ask)
                    pos = 1; entry = (a + sp >= B) ? a + sp : B; double sl0 = stop;
                    stop = entry - sl0; best = b; double ns = best - tr; if (ns > stop) stop = ns;
                    eBar = i;
                } else if (b < a && !isnan(S) && b <= S) {        // down leg reaches the sell-stop (bid)
                    pos = -1; entry = (a <= S) ? a : S; double sl0 = stop;
                    stop = entry + sl0; best = b + sp; double ns = best + tr; if (ns < stop) stop = ns;
                    eBar = i;
                }
                continue;
            }
            if (pos > 0) {
                if (b > a) { if (b > best) best = b; double ns = best - tr; if (ns > stop) stop = ns; }
                else if (b <= stop) {
                    double px = (a <= stop) ? a : stop;
                    ei[nt] = eBar; xi[nt] = i; dir[nt] = 1; pnl[nt] = px - entry; nt++; pos = 0; exited = 1;
                }
            } else {
                double aa = a + sp, bb = b + sp;                  // short side lives on the ask
                if (b < a) { if (bb < best) best = bb; double ns = best + tr; if (ns < stop) stop = ns; }
                else if (bb >= stop) {
                    double px = (aa >= stop) ? aa : stop;
                    ei[nt] = eBar; xi[nt] = i; dir[nt] = -1; pnl[nt] = entry - px; nt++; pos = 0; exited = 1;
                }
            }
            if (nt >= maxtr) break;
        }
        if (pos != 0 && i - eBar >= maxHold) {
            double px = (pos > 0) ? C[i] : C[i] + sp;
            ei[nt] = eBar; xi[nt] = i; dir[nt] = pos; pnl[nt] = (pos > 0) ? px - entry : entry - px; nt++; pos = 0;
        }
    }
    return nt;
}
