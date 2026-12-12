// One-position-at-a-time bar simulator.
// Signal at bar i close -> entry at open of bar i+1.
// sl/tp/trail are price distances ($). tp<=0 => no TP. trail<=0 => no trailing.
// exit_opp: close at bar close when an opposite signal appears.
// Conservative intrabar rule: if SL and TP both touched in one bar, SL wins.
// Gaps: if a bar opens beyond the stop/target, fill at the open.
// Cost: spread (in $) of the entry bar is charged once per round trip.
#include <math.h>
int simulate2(int n, const double *O, const double *H, const double *L, const double *C,
             const double *spr, const signed char *sig, const double *sl, const double *tp,
             const double *trail, int max_hold, int exit_opp, int start, int end, double be_r, const signed char *flat,
             int *e_i, int *x_i, signed char *dirs, double *pnl, int maxtr)
{
    int nt = 0;
    int i = start;
    if (end > n - 1) end = n - 1;
    while (i < end && nt < maxtr) {
        signed char s = sig[i];
        if (s == 0 || !(sl[i] > 0)) { i++; continue; }
        int ei = i + 1;
        if (ei >= end) break;
        double entry = O[ei];
        double stop = entry - s * sl[i];
        double target = tp[i] > 0 ? entry + s * tp[i] : NAN;
        double tr = trail[i];
        double best = entry; double risk = sl[i]; int be_done = 0;
        double exitp = NAN; int xi = -1;
        for (int j = ei; j < end; j++) {
            // gap fills at open
            if (j > ei) {
                if (s > 0 && O[j] <= stop) { exitp = O[j]; xi = j; break; }
                if (s < 0 && O[j] >= stop) { exitp = O[j]; xi = j; break; }
                if (!isnan(target)) {
                    if (s > 0 && O[j] >= target) { exitp = O[j]; xi = j; break; }
                    if (s < 0 && O[j] <= target) { exitp = O[j]; xi = j; break; }
                }
            }
            int hitsl = s > 0 ? (L[j] <= stop) : (H[j] >= stop);
            int hittp = !isnan(target) && (s > 0 ? (H[j] >= target) : (L[j] <= target));
            if (hitsl) { exitp = stop; xi = j; break; }
            if (hittp) { exitp = target; xi = j; break; }
            // trailing stop updated on close of bar (used from next bar)
            if (tr > 0) {
                if (s > 0) { if (H[j] > best) best = H[j]; double ns = best - tr; if (ns > stop) stop = ns; }
                else { if (L[j] < best) best = L[j]; double ns = best + tr; if (ns < stop) stop = ns; }
            }
            // break-even: once price has moved be_r x risk in favour, stop goes to entry + spread
            if (be_r > 0 && !be_done) {
                double fav = s > 0 ? H[j] - entry : entry - L[j];
                if (fav >= be_r * risk) { double bs = entry + s * spr[ei]; if (s > 0 ? bs > stop : bs < stop) stop = bs; be_done = 1; }
            }
            if (exit_opp && sig[j] == -s) { exitp = C[j]; xi = j; break; }
            if (j - ei + 1 >= max_hold) { exitp = C[j]; xi = j; break; }
            if (flat[j]) { exitp = C[j]; xi = j; break; }   // session end: flat at this bar close
        }
        if (xi < 0) { xi = end - 1; exitp = C[xi]; }
        e_i[nt] = ei; x_i[nt] = xi; dirs[nt] = s;
        pnl[nt] = s * (exitp - entry) - spr[ei];
        nt++;
        i = xi;  // flat by exit bar close: a signal on that close may enter next open
    }
    return nt;
}
