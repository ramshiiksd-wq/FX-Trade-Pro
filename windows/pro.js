// FX Trade for Windows: PRO setups (order tag X). Line-by-line port of Sources/ProStrategies.swift (ProDetectors) and the live /
// backtest wrapper (evaluateProStrategies / BTProRunner): M5 stack of the last 1499 closed M5 candles, M15 / H1 resampled from it,
// H4 trend filter, stop cap $30, min $2, target proRR x risk (default 2R), one signal per setup key.
'use strict';
(function (root) {
  const P = root.FXP = {};
  P.LIST = [
    { id: 'pro_silver_bullet', title: 'ICT Silver Bullet', ai: 'I', tf: 5 }, { id: 'pro_unicorn', title: 'ICT Unicorn', ai: 'U', tf: 5 },
    { id: 'pro_turtle_soup', title: 'Turtle Soup', ai: 'T', tf: 5 }, { id: 'pro_amd', title: 'AMD Model (ICT)', ai: 'D', tf: 5 },
    { id: 'pro_wyckoff', title: 'Wyckoff', ai: 'W', tf: 15 }, { id: 'pro_qm', title: 'QM Pattern (Quasimodo)', ai: 'M', tf: 15 },
    { id: 'pro_smc', title: 'SMC', ai: 'C', tf: 5 }];
  const nyF = new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric' });
  const cache = new Map();
  function ny(t) {                         // {day: yyyymmdd, minute} in New York
    let v = cache.get(t); if (v) return v; const p = {}; for (const x of nyF.formatToParts(new Date(t * 1000))) p[x.type] = x.value;
    v = { day: +p.year * 10000 + +p.month * 100 + +p.day, minute: (+p.hour % 24) * 60 + +p.minute }; if (cache.size > 200000) cache.clear(); cache.set(t, v); return v;
  }
  const tradingDayId = (t) => ny(t + 7 * 3600).day;
  function atr(b, p = 14) { if (b.length <= p) return 0; let s = 0; for (let i = b.length - p; i < b.length; i++) { const pc = b[i - 1].c; s += Math.max(b[i].h - b[i].l, Math.abs(b[i].h - pc), Math.abs(b[i].l - pc)); } return s / p; }
  function emaLast(v, p) { if (!v.length) return 0; const k = 2 / (p + 1); let e = v[0]; for (let i = 1; i < v.length; i++) e = v[i] * k + e * (1 - k); return e; }
  function swings(b, L, R) { const out = []; if (b.length <= L + R) return out;
    for (let i = L; i < b.length - R; i++) { let isH = true, isL = true;
      for (let k = 1; k <= L; k++) { if (b[i - k].h >= b[i].h) isH = false; if (b[i - k].l <= b[i].l) isL = false; }
      for (let k = 1; k <= R; k++) { if (b[i + k].h > b[i].h) isH = false; if (b[i + k].l < b[i].l) isL = false; }
      if (isH) out.push({ idx: i, price: b[i].h, isHigh: true }); if (isL) out.push({ idx: i, price: b[i].l, isHigh: false }); }
    return out; }
  function zigzag(s) { const out = []; for (const w of s) { const l = out[out.length - 1];
    if (l && l.isHigh === w.isHigh) { if ((w.isHigh && w.price > l.price) || (!w.isHigh && w.price < l.price)) out[out.length - 1] = w; } else out.push(w); } return out; }
  function gap(b, j, min) { if (j < 2 || j >= b.length) return null; const a = b[j - 2], c = b[j];
    if (c.l - a.h >= min) return { idx: j, bullish: true, lo: a.h, hi: c.l }; if (a.l - c.h >= min) return { idx: j, bullish: false, lo: c.h, hi: a.l }; return null; }
  function ext(b, from, to, low) { let v = low ? Number.MAX_VALUE : -Number.MAX_VALUE; for (let i = from; i <= to; i++) v = low ? Math.min(v, b[i].l) : Math.max(v, b[i].h); return v; }
  function clusters(idxs, g) { let c = 0, last = -1000; for (const i of [...idxs].sort((a, z) => a - z)) { if (i - last >= g) c++; last = i; } return c; }
  const lastWhere = (arr, f) => { for (let i = arr.length - 1; i >= 0; i--) if (f(arr[i])) return arr[i]; return null; };
  const sig = (id, dir, b, stop, key, reason, target) => ({ id, direction: dir, refPrice: b[b.length - 1].c, stop, barTime: b[b.length - 1].t, key, reason, target: target === undefined ? null : target });
  const f2 = (x) => x.toFixed(2);

  function silverBullet(m) {
    const b = m.m5, n = b.length; if (n < 90) return null; const last = b[n - 1]; const mi = ny(last.t).minute;
    if (!((mi >= 180 && mi < 240) || (mi >= 600 && mi < 660) || (mi >= 840 && mi < 900))) return null;
    const a = atr(b); if (!(a > 0)) return null; const sw = swings(b, 3, 3); const minGap = Math.max(0.15 * a, 0.2);
    for (const buy of [true, false]) for (let k = Math.max(10, n - 18); k < n - 2; k++) {
      const liq = lastWhere(sw, (s) => s.isHigh !== buy && s.idx + 3 <= k && s.idx >= k - 90); if (!liq) continue;
      if (!(buy ? b[k].l < liq.price - 0.05 * a : b[k].h > liq.price + 0.05 * a)) continue;
      let rec = false; for (let r = k; r <= Math.min(k + 2, n - 1); r++) if (buy ? b[r].c > liq.price : b[r].c < liq.price) { rec = true; break; } if (!rec) continue;
      for (let j = k + 1; j < n - 1; j++) {
        if (!(j - 2 >= k)) continue; const g = gap(b, j, minGap); if (!g || g.bullish !== buy) continue;
        const d = b[j - 1]; if (!(Math.abs(d.c - d.o) >= 0.6 * a && (d.c > d.o) === buy)) continue;
        let clean = true; for (let t = j + 1; t < n - 1; t++) if (buy ? b[t].l <= g.hi : b[t].h >= g.lo) { clean = false; break; } if (!clean) continue;
        if (!(buy ? (last.l <= g.hi && last.c > g.lo) : (last.h >= g.lo && last.c < g.hi))) continue;
        const e = ext(b, k, n - 1, buy); const stop = buy ? Math.min(e, g.lo) - 0.1 * a : Math.max(e, g.hi) + 0.1 * a; const dir = buy ? 'BUY' : 'SELL';
        return sig('pro_silver_bullet', dir, b, stop, `SB|${dir}|${b[j].t}`, `${buy ? 'sell-side' : 'buy-side'} swept ${f2(liq.price)}, FVG ${f2(g.lo)}-${f2(g.hi)} retested`);
      } }
    return null;
  }
  function unicorn(m) {
    const b = m.m5, n = b.length; if (n < 90) return null; const a = atr(b); if (!(a > 0)) return null; const last = b[n - 1]; const sw = swings(b, 3, 3); const minGap = Math.max(0.15 * a, 0.2);
    for (const buy of [true, false]) for (let s = Math.max(12, n - 34); s < n - 4; s++) {
      const liq = lastWhere(sw, (x) => x.isHigh !== buy && x.idx + 3 <= s && x.idx >= s - 90); if (!liq) continue;
      if (!(buy ? b[s].l < liq.price - 0.05 * a : b[s].h > liq.price + 0.05 * a)) continue;
      const pivot = lastWhere(sw, (x) => x.isHigh === buy && x.idx + 3 <= s && x.idx >= s - 60); if (!pivot) continue;
      let mss = -1; for (let q = s + 1; q < n; q++) if (buy ? b[q].c > pivot.price : b[q].c < pivot.price) { mss = q; break; } if (mss < 0 || mss - s > 16) continue;
      let bi = null; for (let x = s - 1; x >= Math.max(pivot.idx - 2, 0); x--) { const same = buy ? b[x].c > b[x].o : b[x].c < b[x].o;
        if (same) { let failed = false; for (let q = x + 1; q <= s; q++) if (buy ? b[q].c < b[x].l : b[q].c > b[x].h) { failed = true; break; } if (failed) { bi = x; break; } } }
      if (bi === null) continue; const zl = b[bi].l, zh = b[bi].h; let oLo = 0, oHi = 0, gi = -1;
      for (let j = s + 2; j <= Math.min(mss + 1, n - 1); j++) { const g = gap(b, j, minGap); if (!g || g.bullish !== buy) continue; const lo = Math.max(g.lo, zl), hi = Math.min(g.hi, zh); if (hi > lo) { oLo = lo; oHi = hi; gi = j; break; } }
      if (gi < 0 || !(n - 1 > gi)) continue;
      let clean = true; for (let t = gi + 1; t < n - 1; t++) { if (buy ? b[t].l <= oHi : b[t].h >= oLo) { clean = false; break; } if (buy ? b[t].c < zl : b[t].c > zh) { clean = false; break; } } if (!clean) continue;
      if (!(buy ? (last.l <= oHi && last.c > oLo && last.c > zl) : (last.h >= oLo && last.c < oHi && last.c < zh))) continue;
      const e = ext(b, s, n - 1, buy); const stop = buy ? Math.min(e, oLo) - 0.1 * a : Math.max(e, oHi) + 0.1 * a; const dir = buy ? 'BUY' : 'SELL';
      return sig('pro_unicorn', dir, b, stop, `UNI|${dir}|${b[s].t}`, `sweep of ${f2(liq.price)}, structure shift, breaker ${f2(zl)}-${f2(zh)} overlaps FVG (${f2(oLo)}-${f2(oHi)})`);
    }
    return null;
  }
  function asianRange(b) {
    const n = b.length; if (n <= 40) return null; const cur = ny(b[n - 1].t); if (!(cur.minute < 630)) return null;
    let hi = -Number.MAX_VALUE, lo = Number.MAX_VALUE, cnt = 0, endIdx = -1, prevDay = null;
    for (let i = n - 1; i >= 0; i--) { const p = ny(b[i].t); if (p.day === cur.day) continue; if (prevDay === null) prevDay = p.day; if (p.day !== prevDay) break;
      if (p.minute >= 1200) { hi = Math.max(hi, b[i].h); lo = Math.min(lo, b[i].l); cnt++; if (endIdx < 0) endIdx = i; } else if (cnt > 0) break; }
    if (cnt < 30 || endIdx < 0) return null; return { hi, lo, endIdx, day: cur.day };
  }
  function turtleSoup(m) {
    const b = m.m5, n = b.length; if (n < 150) return null; const a = atr(b); if (!(a > 0)) return null;
    const ids = b.map((x) => tradingDayId(x.t)); const curDay = ids[n - 1]; const lv = [];
    let pd = null; for (let i = ids.length - 1; i >= 0; i--) if (ids[i] < curDay) { pd = ids[i]; break; }
    if (pd !== null) { let hi = -Number.MAX_VALUE, lo = Number.MAX_VALUE, cnt = 0; for (let i = 0; i < n; i++) if (ids[i] === pd) { hi = Math.max(hi, b[i].h); lo = Math.min(lo, b[i].l); cnt++; }
      if (cnt >= 100) { lv.push(['prior-day high', hi, true]); lv.push(['prior-day low', lo, false]); } }
    const as = asianRange(b); if (as) { lv.push(['Asian high', as.hi, true]); lv.push(['Asian low', as.lo, false]); }
    if (m.h1.length >= 30) { const ref = m.h1.slice(m.h1.length - 24, m.h1.length - 3); lv.push(['20-bar H1 high', Math.max(...ref.map((x) => x.h)), true]); lv.push(['20-bar H1 low', Math.min(...ref.map((x) => x.l)), false]); }
    for (const [name, L, isHigh] of lv) { if (!(L > 0)) continue;
      for (let w = Math.max(8, n - 10); w < n; w++) {
        if (!(isHigh ? b[w].h > L + 0.05 * a : b[w].l < L - 0.05 * a)) continue;
        let fresh = true; for (let q = w - 6; q < w; q++) if (!(isHigh ? b[q].h <= L : b[q].l >= L)) { fresh = false; break; } if (!fresh) continue;
        let r = -1; for (let q = w; q < n; q++) if (isHigh ? b[q].c < L : b[q].c > L) { r = q; break; } if (r !== n - 1 || r - w > 6) continue;
        const e = ext(b, w, r, !isHigh); if (!(Math.abs(e - L) <= 2.5 * a)) continue;
        const dir = isHigh ? 'SELL' : 'BUY'; const stop = isHigh ? e + 0.1 * a : e - 0.1 * a;
        return sig('pro_turtle_soup', dir, b, stop, `TS|${dir}|${name}|${curDay}`, `false break of ${name} ${f2(L)} (extreme ${f2(e)}) reclaimed`);
      } }
    return null;
  }
  function amd(m) {
    const b = m.m5, n = b.length; if (n < 150) return null; const r = asianRange(b); if (!r) return null; const a = atr(b); if (!(a > 0)) return null;
    const a15 = m.m15.length > 20 ? atr(m.m15) : a * 1.7; const rng = r.hi - r.lo; if (!(rng >= 0.5 * a15 && rng <= 4.5 * a15)) return null;
    const mid = (r.hi + r.lo) / 2; const last = b[n - 1]; if (!(r.endIdx + 1 < n - 1)) return null;
    for (const buy of [true, false]) for (let k = Math.max(r.endIdx + 1, n - 48); k < n - 1; k++) {
      const mi = ny(b[k].t).minute; if (!((mi >= 120 && mi < 300) || (mi >= 420 && mi < 600))) continue;
      if (!(buy ? b[k].l < r.lo - 0.1 * a : b[k].h > r.hi + 0.1 * a)) continue;
      if (r.endIdx + 1 < k) { let opp = false; for (let q = r.endIdx + 1; q < k; q++) if (buy ? b[q].h > r.hi + 0.1 * a : b[q].l < r.lo - 0.1 * a) { opp = true; break; } if (opp) continue; }
      const e = ext(b, k, n - 1, buy); if (!(Math.abs(e - (buy ? r.lo : r.hi)) <= 4 * a)) continue; if (n - 1 - k > 36) continue;
      if (!(buy ? (last.c > mid && last.c > last.o) : (last.c < mid && last.c < last.o)) || !(Math.abs(last.c - last.o) >= 0.5 * a)) continue;
      let earlier = false; for (let q = k; q < n - 1; q++) if (buy ? b[q].c > mid : b[q].c < mid) { earlier = true; break; } if (earlier) continue;
      const dir = buy ? 'BUY' : 'SELL'; const stop = buy ? e - 0.1 * a : e + 0.1 * a;
      return sig('pro_amd', dir, b, stop, `AMD|${dir}|${r.day}`, `Asian range ${f2(r.lo)}-${f2(r.hi)}, ${buy ? 'low' : 'high'} side swept in killzone, distribution through ${f2(mid)}`, buy ? r.hi : r.lo);
    }
    return null;
  }
  function wyckoff(m) {
    const b = m.m15, n = b.length; if (n < 70) return null; const a = atr(b); if (!(a > 0)) return null; const last = b[n - 1];
    for (const buy of [true, false]) for (let s = Math.max(50, n - 10); s < n - 1; s++) {
      const win = b.slice(s - 48, s); const sup = Math.min(...win.map((x) => x.l)), res = Math.max(...win.map((x) => x.h)); const R = res - sup;
      if (!(R >= 1.5 * a && R <= 7 * a)) continue; if (!(Math.abs(b[s - 1].c - b[s - 48].c) <= 0.6 * R)) continue;
      const st = [], rt = []; win.forEach((c, i) => { if (c.l <= sup + 0.3 * a) st.push(i); if (c.h >= res - 0.3 * a) rt.push(i); });
      if (!(clusters(st, 3) >= 2 && clusters(rt, 3) >= 2)) continue; const test = b[s];
      if (buy) { if (!(test.l < sup - 0.05 * a && test.c > sup && sup - test.l <= 1.5 * a)) continue; } else { if (!(test.h > res + 0.05 * a && test.c < res && test.h - res <= 1.5 * a)) continue; }
      let bad = false; for (let q = s + 1; q < n; q++) if (buy ? b[q].c < sup : b[q].c > res) { bad = true; break; } if (bad) continue;
      const thr = buy ? sup + 0.6 * R : res - 0.6 * R;
      if (!(buy ? (last.c > thr && last.c > last.o) : (last.c < thr && last.c < last.o)) || !(Math.abs(last.c - last.o) >= 0.8 * a)) continue;
      let early = false; for (let q = s + 1; q < n - 1; q++) if (buy ? b[q].c > thr : b[q].c < thr) { early = true; break; } if (early) continue;
      const e = ext(b, s, n - 1, buy); const stop = buy ? e - 0.1 * a : e + 0.1 * a; const dir = buy ? 'BUY' : 'SELL';
      return sig('pro_wyckoff', dir, b, stop, `WY|${dir}|${b[s].t}`, `range ${f2(sup)}-${f2(res)}, ${buy ? 'spring' : 'upthrust'}, ${buy ? 'SOS' : 'SOW'} through ${f2(thr)}`, buy ? res : sup);
    }
    return null;
  }
  function qm(m) {
    const b = m.m15, n = b.length; if (n < 60) return null; const a = atr(b); if (!(a > 0)) return null; const zz = zigzag(swings(b, 2, 2)); if (zz.length < 5) return null;
    const last = b[n - 1], prev = b[n - 2];
    for (const bear of [true, false]) {
      let rp = -1; for (let i = zz.length - 1; i >= 0; i--) if (zz[i].isHigh === bear) { rp = i; break; } if (rp < 4) continue;
      const rs = zz[rp], n2 = zz[rp - 1], head = zz[rp - 2], n1 = zz[rp - 3], ls = zz[rp - 4];
      if (bear) { if (!(head.price > ls.price + 0.1 * a && n2.price < n1.price - 0.1 * a && rs.price < head.price - 0.25 * a && rs.price > n1.price && rs.price - n2.price >= 0.8 * a)) continue; }
      else { if (!(head.price < ls.price - 0.1 * a && n2.price > n1.price + 0.1 * a && rs.price > head.price + 0.25 * a && rs.price < n1.price && n2.price - rs.price >= 0.8 * a)) continue; }
      if (!(n - 1 - rs.idx <= 16 && head.idx - ls.idx <= 40)) continue;
      if (!(bear ? (last.c < n2.price - 0.02 * a && prev.c >= n2.price) : (last.c > n2.price + 0.02 * a && prev.c <= n2.price))) continue;
      let bad = false; for (let q = rs.idx + 1; q < n - 1; q++) if (bear ? b[q].c < n2.price : b[q].c > n2.price) { bad = true; break; } if (bad) continue;
      const dir = bear ? 'SELL' : 'BUY'; const stop = bear ? head.price + 0.1 * a : head.price - 0.1 * a;
      return sig('pro_qm', dir, b, stop, `QM|${dir}|${b[head.idx].t}`, `LS ${f2(ls.price)}, head ${f2(head.price)}, neck ${f2(n2.price)}, RS ${f2(rs.price)}, neck broken`);
    }
    return null;
  }
  function smc(m) {
    const b = m.m5, n = b.length; if (n < 120) return null; const a = atr(b); if (!(a > 0)) return null; const last = b[n - 1]; const sw = swings(b, 3, 3); const minGap = Math.max(0.15 * a, 0.2);
    let htfBull = null; if (m.m15.length >= 60) { const cl = m.m15.map((x) => x.c); htfBull = emaLast(cl, 21) > emaLast(cl, 50); }
    for (const buy of [true, false]) for (let j = n - 2; j >= Math.max(n - 24, 20); j--) {
      const S = lastWhere(sw, (x) => x.isHigh === buy && x.idx + 3 <= j && x.idx >= j - 60); if (!S) continue;
      if (!(buy ? b[j].c > S.price : b[j].c < S.price)) continue; if (!(Math.abs(b[j].c - b[j].o) >= 0.6 * a)) continue;
      let before = false; for (let q = S.idx + 1; q < j; q++) if (buy ? b[q].c > S.price : b[q].c < S.price) { before = true; break; } if (before) continue;
      const opp = sw.filter((x) => x.isHigh !== buy && x.idx < S.idx); if (opp.length < 2) continue;
      const l1 = opp[opp.length - 1], l2 = opp[opp.length - 2]; const kind = (buy ? l1.price > l2.price : l1.price < l2.price) ? 'BOS' : 'CHoCH';
      const from = Math.max(0, j - 24); let oi = from; for (let i = from; i <= j; i++) if (buy ? b[i].l < b[oi].l : b[i].h > b[oi].h) oi = i; if (!(oi < j)) continue;
      let sweep = false; const liq = lastWhere(sw, (x) => x.isHigh !== buy && x.idx + 3 <= oi && x.idx >= oi - 60); if (liq) sweep = buy ? b[oi].l < liq.price - 0.05 * a : b[oi].h > liq.price + 0.05 * a;
      let ob = null; for (let x = Math.min(oi + 2, j - 1); x >= Math.max(oi - 3, 0); x--) if (buy ? b[x].c < b[x].o : b[x].c > b[x].o) { ob = { lo: b[x].l, hi: b[x].h }; break; }
      let fv = null; if (oi + 1 <= j) for (let jj = Math.max(oi + 1, 2); jj <= j; jj++) { const g = gap(b, jj, minGap); if (g && g.bullish === buy) { fv = g; break; } }
      const zones = []; if (ob) zones.push(ob); if (fv) zones.push({ lo: fv.lo, hi: fv.hi }); if (!zones.length || !(n - 1 > j)) continue;
      const touches = (bar, z) => buy ? bar.l <= z.hi : bar.h >= z.lo;
      const hit = zones.find((z) => touches(last, z) && (buy ? last.c > z.lo : last.c < z.hi)); if (!hit) continue;
      let first = true; for (let t = j + 1; t < n - 1; t++) if (zones.some((z) => touches(b[t], z))) { first = false; break; } if (!first) continue;
      const oe = buy ? b[oi].l : b[oi].h; let broke = false; for (let q = oi + 1; q < n; q++) if (buy ? b[q].c < oe : b[q].c > oe) { broke = true; break; } if (broke) continue;
      const htf = htfBull === null ? false : htfBull === buy; const score = 1 + (sweep ? 1 : 0) + (ob ? 1 : 0) + (fv ? 1 : 0) + (htf ? 1 : 0);
      if (!(sweep && score >= 4)) continue;
      const dir = buy ? 'BUY' : 'SELL'; const stop = buy ? Math.min(oe, hit.lo) - 0.1 * a : Math.max(oe, hit.hi) + 0.1 * a;
      return sig('pro_smc', dir, b, stop, `SMC|${dir}|${b[S.idx].t}|${b[j].t}`, `${kind} ✓ sweep ${sweep ? '✓' : '–'} OB ${ob ? '✓' : '–'} FVG ${fv ? '✓' : '–'} M15 trend ${htf ? '✓' : '–'} (${score}/5)`);
    }
    return null;
  }
  const FN = { pro_silver_bullet: silverBullet, pro_unicorn: unicorn, pro_turtle_soup: turtleSoup, pro_amd: amd, pro_wyckoff: wyckoff, pro_qm: qm, pro_smc: smc };
  P.evaluate = (id, m) => FN[id](m);
  /** ProDetectors.resample: closed buckets only (the last bucket is kept when its last M5 bar closes it). */
  P.resample = function (bars, minutes) {
    const sec = minutes * 60; const out = []; let cur = null, cb = -1;
    for (const x of bars) { const bk = Math.floor(x.t / sec) * sec; if (bk !== cb) { if (cur) out.push(cur); cur = { t: bk, o: x.o, h: x.h, l: x.l, c: x.c, v: x.v }; cb = bk; } else { cur.h = Math.max(cur.h, x.h); cur.l = Math.min(cur.l, x.l); cur.c = x.c; cur.v += x.v; } }
    const lb = bars[bars.length - 1]; if (cur && lb && lb.t + 300 >= cb + sec - 0.5) out.push(cur); return out;
  };
  P.market = (m5) => ({ m5, m15: P.resample(m5, 15), h1: P.resample(m5, 60) });
  /** One closed M5 candle for one Pro setup (evaluateProStrategies). state = {fired:[...]}. h4 = H4 trend int. Returns an order or {skip}. */
  P.step = function (id, st, mk, live, h4, rr, now) {
    const meta = P.LIST.find((x) => x.id === id); const n = mk.m5.length; if (n < 130) return null;
    const stamp = mk.m5[n - 1].t; if (meta.tf === 15 && (stamp + 300) % 900 >= 1) return null;
    const s = P.evaluate(id, mk); if (!s || st.fired.includes(s.key)) return null;
    const late = now - (stamp + 300); if (late > Math.max(45, Math.min(300 * 0.3, 180))) return null;
    if (h4 !== 0 && (h4 > 0) !== (s.direction === 'BUY')) return { skip: `${s.direction} setup skipped: H4 trend is against it` };
    st.fired.push(s.key); if (st.fired.length > 300) st.fired = [];
    const buy = s.direction === 'BUY'; const entry = live > 2000 ? live : s.refPrice;
    if (!(buy ? s.stop < entry : s.stop > entry)) return { skip: `${s.direction} setup skipped (price already beyond the stop)` };
    let risk = Math.abs(entry - s.stop); if (risk > 30) return { skip: `${s.direction} setup skipped (stop $${risk.toFixed(1)} is wider than $30)` }; if (risk < 2) risk = 2;
    return { side: buy ? 1 : -1, entry, sl: Math.round((buy ? entry - risk : entry + risk) * 100) / 100, tp: Math.round((buy ? entry + risk * rr : entry - risk * rr) * 100) / 100, risk, reason: s.reason };
  };
})(typeof window !== 'undefined' ? window : globalThis);
