// FX Trade for Windows: STRUCTURE / TREND strategies (tags 1 3 4 5). Line-by-line port of Sources/StructStrategies.swift
// (StructEngine: fractal / zigzag swings, structure, D1 New York days, PSAR, Supertrend, BOS signals, single-position simulator).
// Structure 30M (tag 2) was removed in the phone app (tag 2 = Asia Sweep), so it is not offered here either.
'use strict';
(function (root) {
  const E = root.FXE;
  const SS = root.FXS = {};
  SS.LIST = [
    { id: 'ss_d1h1', title: 'Structure D1+H1', tag: '1', tf: 60, exit: { fixedR: 2 }, d1: true, minBars: 200 },
    { id: 'ss_d1m15', title: 'Structure D1>M15', tag: '3', tf: 15, exit: 'structure', d1: true, minBars: 200 },
    { id: 'ss_psar', title: 'PSAR + EMA200 H4', tag: '4', tf: 240, exit: 'sar', d1: false, minBars: 400 },
    { id: 'ss_st', title: 'Supertrend H4', tag: '5', tf: 240, exit: 'st', d1: false, minBars: 100 },
  ];
  const BUF = 0.1, MINR = 0.5, MAXR = 8.0; const NAN = NaN; const fin = (x) => typeof x === 'number' && isFinite(x);
  function atr(b, n = 14) { const out = new Array(b.length).fill(NAN); if (!b.length) return out; let a = b[0].h - b[0].l; out[0] = a; const al = 1 / n;
    for (let i = 1; i < b.length; i++) { const pc = b[i - 1].c; const tr = Math.max(b[i].h - b[i].l, Math.abs(b[i].h - pc), Math.abs(b[i].l - pc)); a = a + al * (tr - a); out[i] = a; } return out; }
  function fractal(H, L, N) { const n = H.length; const ev = []; if (n <= 2 * N) return ev;
    for (let p = N; p < n - N; p++) { let hi = true, lo = true;
      for (let k = 1; k <= N; k++) { if (!(H[p] > H[p - k] && H[p] >= H[p + k])) hi = false; if (!(L[p] < L[p - k] && L[p] <= L[p + k])) lo = false; if (!hi && !lo) break; }
      if (hi) ev.push([p + N, 1, H[p]]); if (lo) ev.push([p + N, -1, L[p]]); }
    ev.sort((a, b) => a[0] !== b[0] ? a[0] - b[0] : b[1] - a[1]); return ev; }
  function zigzag(H, L, A, k) { const n = H.length; const ev = []; if (n <= 1) return ev; let d = 0, hi = H[0], lo = L[0];
    for (let i = 1; i < n; i++) { const a = A[i]; if (isNaN(a)) continue; const th = k * a;
      if (d === 0) { if (H[i] > hi) hi = H[i]; if (L[i] < lo) lo = L[i]; if (H[i] - lo >= th) { ev.push([i, -1, lo]); d = 1; hi = H[i]; } else if (hi - L[i] >= th) { ev.push([i, 1, hi]); d = -1; lo = L[i]; } }
      else if (d === 1) { if (H[i] > hi) hi = H[i]; else if (hi - L[i] >= th) { ev.push([i, 1, hi]); d = -1; lo = L[i]; } }
      else { if (L[i] < lo) lo = L[i]; else if (H[i] - lo >= th) { ev.push([i, -1, lo]); d = 1; hi = H[i]; } } }
    return ev; }
  function build(n, ev) {
    const side = (t) => { const e = ev.filter((x) => x[1] === t); const a1 = new Array(n).fill(NAN), a0 = new Array(n).fill(NAN), kk = new Array(n).fill(-1); let k = -1;
      for (let i = 0; i < n; i++) { while (k + 1 < e.length && e[k + 1][0] <= i) k++; kk[i] = k; if (k >= 0) a1[i] = e[k][2]; if (k >= 1) a0[i] = e[k - 1][2]; } return [a1, a0, kk]; };
    const [h1, h0, kh] = side(1), [l1, l0, kl] = side(-1); const tr = new Array(n).fill(0);
    for (let i = 0; i < n; i++) { if (h1[i] > h0[i] && l1[i] > l0[i]) tr[i] = 1; else if (h1[i] < h0[i] && l1[i] < l0[i]) tr[i] = -1; }
    return { h1, h0, l1, l0, kh, kl, trend: tr }; }
  SS.resample = function (bars, sec) { const out = []; let cur = -1;
    for (const b of bars) { const bk = Math.floor(b.t / sec) * sec; if (bk !== cur) { out.push({ t: bk, o: b.o, h: b.h, l: b.l, c: b.c, v: b.v }); cur = bk; }
      else { const k = out[out.length - 1]; k.h = Math.max(k.h, b.h); k.l = Math.min(k.l, b.l); k.c = b.c; k.v += b.v; } } return out; };
  const nyOff = (t) => { const p = {}; for (const x of new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', timeZoneName: 'shortOffset' }).formatToParts(new Date(t * 1000))) p[x.type] = x.value;
    const s = (p.timeZoneName || 'GMT-5').replace('GMT', ''); const [hh, mm] = s.split(':'); return (+hh || 0) * 3600 + (hh && hh.startsWith('-') ? -1 : 1) * (+mm || 0) * 60; };
  const offCache = new Map(); const nyOffC = (t) => { const k = Math.floor(t / 3600); let v = offCache.get(k); if (v === undefined) { v = nyOff(k * 3600); offCache.set(k, v); } return v; };
  SS.dailyNY = function (bars, barSec, minCount) {
    const out = [], ends = [], counts = [], keys = []; let cur = -Infinity;
    for (const b of bars) { const t = b.t; const sh = t - 17 * 3600; const local = sh + nyOffC(sh); const key = Math.floor(local / 86400);
      if (key !== cur) { out.push({ t, o: b.o, h: b.h, l: b.l, c: b.c, v: b.v }); ends.push(t + barSec); counts.push(1); keys.push(key); cur = key; }
      else { const k = out.length - 1; out[k].h = Math.max(out[k].h, b.h); out[k].l = Math.min(out[k].l, b.l); out[k].c = b.c; out[k].v += b.v; ends[k] = t + barSec; counts[k]++; } }
    if (keys.length) { const lastKey = keys[keys.length - 1], lastEnd = ends[ends.length - 1]; const mw = (lastKey + 1) * 86400; const approx = mw - nyOffC(mw) + 17 * 3600;
      if (lastEnd < approx - 0.5) { out.pop(); ends.pop(); counts.pop(); keys.pop(); } }
    const b2 = [], e2 = []; for (let k = 0; k < out.length; k++) if (counts[k] >= minCount) { b2.push(out[k]); e2.push(ends[k]); } return { bars: b2, end: e2 }; };
  function htfTrend(bars, sec, end, tr) { const out = new Array(bars.length).fill(0); let k = -1;
    for (let i = 0; i < bars.length; i++) { const e = bars[i].t + sec; while (k + 1 < end.length && end[k + 1] <= e + 0.5) k++; out[i] = k >= 0 ? tr[k] : 0; } return out; }
  function psarDir(b, af = 0.02, afMax = 0.2) { const n = b.length; const d = new Array(n).fill(1); if (n <= 1) return d; let sar = b[0].l, ep = b[0].h, a = af;
    for (let i = 1; i < n; i++) { let s = sar + a * (ep - sar);
      if (d[i - 1] === 1) { s = Math.min(s, b[i - 1].l, i > 1 ? b[i - 2].l : b[i - 1].l); if (b[i].l < s) { d[i] = -1; s = ep; ep = b[i].l; a = af; } else { d[i] = 1; if (b[i].h > ep) { ep = b[i].h; a = Math.min(a + af, afMax); } } }
      else { s = Math.max(s, b[i - 1].h, i > 1 ? b[i - 2].h : b[i - 1].h); if (b[i].h > s) { d[i] = 1; s = ep; ep = b[i].h; a = af; } else { d[i] = -1; if (b[i].l < ep) { ep = b[i].l; a = Math.min(a + af, afMax); } } }
      sar = s; } return d; }
  function supertrend(b, per = 10, mult = 3) { const n = b.length; const A = atr(b, per); const d = new Array(n).fill(1), st = new Array(n).fill(NAN); if (n <= 1) return { d, st };
    let fu = (b[0].h + b[0].l) / 2 + mult * A[0], fl = (b[0].h + b[0].l) / 2 - mult * A[0];
    for (let i = 1; i < n; i++) { const hl2 = (b[i].h + b[i].l) / 2; const ub = hl2 + mult * A[i], lb = hl2 - mult * A[i]; const pc = b[i - 1].c;
      const nfu = (ub < fu || pc > fu) ? ub : fu, nfl = (lb > fl || pc < fl) ? lb : fl; fu = nfu; fl = nfl;
      d[i] = d[i - 1] === 1 ? (b[i].c < fl ? -1 : 1) : (b[i].c > fu ? 1 : -1); st[i] = d[i] === 1 ? fl : fu; } return { d, st }; }
  function firstBy(idx, g) { const seen = new Set(); const out = []; for (const i of idx) { const k = g(i); if (!seen.has(k)) { seen.add(k); out.push(i); } } return out; }
  function bos(b, S, A, trendH, label) {
    const n = b.length; if (n <= 1) return []; const mb = [], ms = [];
    for (let i = 1; i < n; i++) { const p = i - 1; const up = trendH ? trendH[i] === 1 : S.trend[p] === 1, dn = trendH ? trendH[i] === -1 : S.trend[p] === -1; const c = b[i].c;
      if (up && fin(S.h1[p]) && c > S.h1[p]) mb.push(i); if (dn && fin(S.l1[p]) && c < S.l1[p]) ms.push(i); }
    const out = [];
    for (const i of firstBy(mb, (i) => S.kh[i - 1])) { const sl = S.l1[i - 1] - BUF * A[i]; out.push({ i, side: 1, sl, safetySL: sl, ref: b[i].c, reason: `${label} up · close ${b[i].c.toFixed(2)} above the swing high ${S.h1[i - 1].toFixed(2)}` }); }
    for (const i of firstBy(ms, (i) => S.kl[i - 1])) { const sl = S.h1[i - 1] + BUF * A[i]; out.push({ i, side: -1, sl, safetySL: sl, ref: b[i].c, reason: `${label} down · close ${b[i].c.toFixed(2)} below the swing low ${S.l1[i - 1].toFixed(2)}` }); }
    out.sort((x, y) => x.i !== y.i ? x.i - y.i : (x.side > 0 ? 0 : 1) - (y.side > 0 ? 0 : 1));
    return out.filter((s) => { if (!fin(s.sl)) return false; const r = Math.abs(s.ref - s.sl), a = A[s.i]; return r >= MINR * a && r <= MAXR * a && s.side * (s.ref - s.sl) > 0; });
  }
  function prepare(x, b, d1) {
    const n = b.length; const H = b.map((q) => q.h), L = b.map((q) => q.l), C = b.map((q) => q.c); const A = atr(b);
    if (x.id === 'ss_d1h1' || x.id === 'ss_d1m15') {
      const zz = x.id === 'ss_d1m15'; const S = build(n, zz ? zigzag(H, L, A, 1.5) : fractal(H, L, 3));
      if (!d1 || d1.bars.length <= 5) return { signals: [], structure: S };
      const dH = d1.bars.map((q) => q.h), dL = d1.bars.map((q) => q.l); const Sd = build(d1.bars.length, zz ? zigzag(dH, dL, atr(d1.bars), 1.5) : fractal(dH, dL, 3));
      return { signals: bos(b, S, A, htfTrend(b, x.tf * 60, d1.end, Sd.trend), 'D1 trend'), structure: S };
    }
    if (x.id === 'ss_psar') { const d = psarDir(b), e = E.ema(C, 200); const out = [];
      for (let i = 202; i < n; i++) { if (d[i] === d[i - 1] || !fin(A[i])) continue;
        if (d[i] === 1 && C[i] > e[i]) { const sl = C[i] - 3 * A[i]; out.push({ i, side: 1, sl, safetySL: sl, ref: C[i], reason: `SAR flipped below price, close ${C[i].toFixed(2)} > EMA200 ${e[i].toFixed(2)}` }); }
        else if (d[i] === -1 && C[i] < e[i]) { const sl = C[i] + 3 * A[i]; out.push({ i, side: -1, sl, safetySL: sl, ref: C[i], reason: `SAR flipped above price, close ${C[i].toFixed(2)} < EMA200 ${e[i].toFixed(2)}` }); } }
      return { signals: out, sarDir: d }; }
    const { d, st } = supertrend(b); const out = [];
    for (let i = 12; i < n; i++) if (d[i] !== d[i - 1] && fin(st[i])) out.push({ i, side: d[i], sl: null, safetySL: C[i] - d[i] * 3 * A[i], ref: C[i], reason: `Supertrend(10,3) flipped ${d[i] > 0 ? 'up' : 'down'} (line ${st[i].toFixed(2)})` });
    return { signals: out };
  }
  /** StructEngine.run: single position, market fills at the next open, stop first, signalled exits at the next open. */
  SS.run = function (x, b, d1, costs, safetyStop = true) {
    const prep = prepare(x, b, d1); const res = { trades: [], open: null, pendingEntry: null, pendingExit: false, pendingExitWhy: '', signals: prep.signals };
    const n = b.length; if (n <= 1) return res; const sigs = prep.signals; let k = 0, pos = null, pend = null, pendExit = false, pendWhy = '';
    const flip = x.exit === 'st'; const slip = costs.slip;
    const close = (p, i, px, reason, why) => res.trades.push(Object.assign({}, p, { exitTime: b[i].t, exit: px, reason, why }));
    const tryExits = (p, i) => { const sp = costs.spread(i), o = b[i].o;
      if (p.side > 0) { if (p.sl !== null && b[i].l <= p.sl) return [Math.min(p.sl, o) - slip, 'SL']; if (p.tp !== null && b[i].h >= p.tp) return [p.tp, 'TP']; }
      else { if (p.sl !== null && b[i].h + sp >= p.sl) return [Math.max(p.sl, o + sp) + slip, 'SL']; if (p.tp !== null && b[i].l + sp <= p.tp) return [p.tp, 'TP']; }
      return null; };
    for (let i = 0; i < n; i++) {
      const sp = costs.spread(i), o = b[i].o;
      if (pos && pendExit) { close(pos, i, pos.side > 0 ? o - slip : o + sp + slip, 'SIG', pendWhy); pos = null; }
      pendExit = false;
      if (pos) { const r = tryExits(pos, i); if (r) { close(pos, i, r[0], r[1], r[1] === 'SL' ? 'stop' : 'target'); pos = null; } }
      if (!pos && pend) { const s = pend; const ent = s.side > 0 ? o + sp + slip : o - slip; let tp = null;
        if (x.exit && x.exit.fixedR && s.sl !== null) tp = s.ref + s.side * x.exit.fixedR * Math.abs(s.ref - s.sl);
        const sl = s.sl !== null ? s.sl : (safetyStop ? s.safetySL : null); pend = null;
        const p = { side: s.side, signalOpen: b[s.i].t, entryTime: b[i].t, entry: ent, sl, tp }; const r = tryExits(p, i); if (r) close(p, i, r[0], r[1], r[1] === 'SL' ? 'stop' : 'target'); else pos = p; }
      while (k < sigs.length && sigs[k].i < i) k++;
      while (k < sigs.length && sigs[k].i === i) { const s = sigs[k++]; if (pos) { if (flip && s.side !== pos.side) { pendExit = true; pendWhy = 'Supertrend flip'; pend = s; } } else if (!pend) pend = s; }
      if (pos && !pendExit) {
        if (x.exit === 'sar' && prep.sarDir) { const d = prep.sarDir; if ((pos.side > 0 && d[i] === -1) || (pos.side < 0 && d[i] === 1)) { pendExit = true; pendWhy = 'SAR flip'; } }
        if (x.exit === 'structure' && prep.structure) { const S = prep.structure;
          if (pos.side > 0 && fin(S.l1[i]) && b[i].c < S.l1[i]) { pendExit = true; pendWhy = `close below the swing low ${S.l1[i].toFixed(2)}`; }
          if (pos.side < 0 && fin(S.h1[i]) && b[i].c > S.h1[i]) { pendExit = true; pendWhy = `close above the swing high ${S.h1[i].toFixed(2)}`; } }
      }
    }
    res.open = pos; res.pendingEntry = pend; res.pendingExit = pendExit && pos !== null; res.pendingExitWhy = pendWhy; return res;
  };
  /** Inputs from closed 15M / 1H series (StructEngine.inputs): H4 = UTC 4h buckets of 1H (forming one dropped), D1 = New York days of 1H. */
  SS.inputs = function (series) {
    const h1 = series[60] || []; let h4 = [];
    if (h1.length) { h4 = SS.resample(h1, 14400); const l = h4[h4.length - 1]; if (l && l.t + 14400 > h1[h1.length - 1].t + 3600 + 0.5) h4.pop(); }
    const d1 = h1.length > 200 ? SS.dailyNY(h1, 3600, 5) : null; const out = {};
    for (const x of SS.LIST) { const bars = x.tf === 240 ? h4 : (series[x.tf] || []); if (bars.length < x.minBars) continue;
      if (x.d1 && !(d1 && d1.bars.length >= 30)) continue; out[x.id] = { bars, d1: x.d1 ? d1 : null }; }
    return out;
  };
  SS.orderTP = (side, entry, sl, x) => { const r = Math.abs(entry - sl); return x.exit && x.exit.fixedR ? entry + side * x.exit.fixedR * r : entry + side * 10 * r; };
  /** Merge older (history) and newer (EA) candles of one timeframe; null when they are more than 4 days apart. */
  SS.merge = function (base, recent) { if (!recent.length) return base.length ? base : null; const cut = recent[0].t; const older = base.filter((q) => q.t < cut - 0.5);
    if (older.length && cut - older[older.length - 1].t > 4 * 86400) return null; return older.concat(recent); };
})(typeof window !== 'undefined' ? window : globalThis);
