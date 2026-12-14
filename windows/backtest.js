// FX Trade for Windows: BACKTEST + GATE (port of Sources/BacktestEngine.swift BTSim / BTNewRunner / stats and BacktestGate.swift).
// History = the XM GOLD M5 seed bundled with the app (seed.js) + the newer M5 bars the EA sends (BTHIST), kept on this PC.
// Fills: an order is seen NewStrategies.liveDelay (10 min) after the candle close and fills at the first M5 open at or after that
// (BUY at the ask = open + spread, max 30 min late). Exits on the M5 path, stop before target, break-even at +beR x stop, 14-day max hold.
// $ = price move per 0.01 lot (1 oz), spread included. Green = 10+ trades, PF >= 1.0, net > 0 on the gate period (default 1 year).
'use strict';
(function (root) {
  const E = root.FXE;
  const BT = root.FXB = {};
  const LIVE_DELAY = 600, MAX_HOLD = 14 * 86400;
  BT.LOOKBACKS = [1, 3, 7, 10, 30, 90, 365];

  // ---------- history ----------
  BT.h = null;   // {t: Float64Array open time s, o,h,l,c, sp ($)}
  function fromSeed(b64) {
    const bin = typeof atob === 'function' ? atob(b64) : Buffer.from(b64, 'base64').toString('binary');
    const u8 = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) u8[i] = bin.charCodeAt(i);
    const dv = new DataView(u8.buffer); const n = dv.getUint32(4, true);
    const h = { t: new Float64Array(n), o: new Float64Array(n), h: new Float64Array(n), l: new Float64Array(n), c: new Float64Array(n), v: new Float64Array(n), sp: new Float64Array(n), n };
    for (let k = 0; k < n; k++) { const p = 12 + 26 * k;
      h.t[k] = dv.getUint32(p, true) * 60; h.o[k] = dv.getInt32(p + 4, true) / 100; h.h[k] = dv.getInt32(p + 8, true) / 100; h.l[k] = dv.getInt32(p + 12, true) / 100;
      h.c[k] = dv.getInt32(p + 16, true) / 100; h.v[k] = dv.getUint32(p + 20, true); h.sp[k] = dv.getUint16(p + 24, true) / 100; }
    return h;
  }
  /** BTHIST message -> rows [t, o, h, l, c, v, sp] (BacktestHistory.decodeBTHIST). */
  BT.decodeBTHIST = function (m) {
    const t0 = +m.t0, p0 = +m.p0, d = m.d; if (!isFinite(t0) || !isFinite(p0) || typeof d !== 'string') return null;
    let t = Math.floor(t0 / 60) - 5, prev = p0; const rows = [];
    const num = (x) => x === '' ? 0 : parseInt(x, 36);
    for (const item of d.split(';')) { if (!item) continue; const f = item.split(','); if (f.length < 7) return null;
      const [g, o, hh, ll, c, v, s] = f.slice(0, 7).map(num); if ([g, o, hh, ll, c, v, s].some((x) => !isFinite(x)) || g < 0) return null;
      t += 5 * (1 + g); const op = prev + o, cl = op + c;
      rows.push([t * 60, op / 100, (Math.max(op, cl) + hh) / 100, (Math.min(op, cl) - ll) / 100, cl / 100, v, Math.min(s, 65535) / 100]); prev = cl; }
    return rows;
  };
  /** Builds the history: seed + extra rows (by time, extra rows replace the seed at the same time). */
  BT.build = function (seedB64, extra) {
    const s = fromSeed(seedB64); const map = new Map();
    for (let k = 0; k < s.n; k++) map.set(s.t[k], [s.t[k], s.o[k], s.h[k], s.l[k], s.c[k], s.v[k], s.sp[k]]);
    for (const r of extra || []) map.set(r[0], r);
    const keys = [...map.keys()].sort((a, b) => a - b); const n = keys.length;
    const h = { t: new Float64Array(n), o: new Float64Array(n), h: new Float64Array(n), l: new Float64Array(n), c: new Float64Array(n), v: new Float64Array(n), sp: new Float64Array(n), n };
    keys.forEach((k, i) => { const r = map.get(k); h.t[i] = r[0]; h.o[i] = r[1]; h.h[i] = r[2]; h.l[i] = r[3]; h.c[i] = r[4]; h.v[i] = r[5]; h.sp[i] = r[6] > 0 ? r[6] : 0.30; });
    BT.h = h; return h;
  };

  // ---------- market (BTMarket) ----------
  function market(h, from) {
    const tf = {}; const ends = {};
    for (const T of [15, 30, 60, 240]) {
      const sec = T * 60; const out = []; const en = []; let cur = -1;
      for (let j = from; j < h.n; j++) { const t = h.t[j]; const bucket = Math.floor(t / sec) * sec;
        if (bucket !== cur) { out.push({ t: bucket, o: h.o[j], h: h.h[j], l: h.l[j], c: h.c[j], v: h.v[j] }); en.push(-1); cur = bucket; }
        else { const b = out[out.length - 1]; b.h = Math.max(b.h, h.h[j]); b.l = Math.min(b.l, h.l[j]); b.c = h.c[j]; b.v += h.v[j]; }
        if (Math.abs(t + 300 - (bucket + sec)) < 1) en[out.length - 1] = j; }
      tf[T] = out; ends[T] = en; }
    const m5 = []; for (let j = from; j < h.n; j++) m5.push({ t: h.t[j], o: h.o[j], h: h.h[j], l: h.l[j], c: h.c[j], v: h.v[j] });
    tf[5] = m5;
    return { tf, from };
  }

  function closedCloses(mk, tf, T, days) { const b = mk.tf[tf]; const sec = tf * 60; const out = [];
    let lo = 0, hi = b.length; while (lo < hi) { const mid = (lo + hi) >> 1; if (b[mid].t + sec <= T + 0.5) lo = mid + 1; else hi = mid; }
    for (let i = lo - 1; i >= 0 && b[i].t >= T - days * 86400; i--) out.push(b[i].c); return out.reverse(); }
  function biasAt(mk, T) { return E.biases(closedCloses(mk, 60, T, 92), closedCloses(mk, 30, T, 31)); }
  function closedBars(mk, tf, T, count) { const b = mk.tf[tf]; const sec = tf * 60;
    let lo = 0, hi = b.length; while (lo < hi) { const mid = (lo + hi) >> 1; if (b[mid].t + sec <= T + 0.5) lo = mid + 1; else hi = mid; }
    return b.slice(Math.max(0, lo - count), lo); }
  function ctxAt(mk, T) { const x = biasAt(mk, T); x.closed = (tf, T2) => closedBars(mk, tf, T2, 300); return x; }
  // ---------- simulation of one method on one timeframe (BTSim + BTNewRunner) ----------
  function replay(h, mk, id, tf, p, from, to, maxPos) {
    const bars = mk.tf[tf]; const sec = tf * 60; const mem = E.newMemory();
    let open = [], delayed = []; const trades = [];
    let k = 0;   // number of tf bars closed so far
    for (let j = from; j < to - 1; j++) {
      const t0 = h.t[j], sp = h.sp[j];
      // process bar j: delayed fills, exits, break-even
      if (delayed.length) { const rest = [];
        for (const o of delayed) { if (t0 >= o.notBefore) { if (t0 - o.notBefore > 1800) continue;
            const ref = h.o[j]; const fill = o.side > 0 ? ref + sp : ref;
            open.push({ side: o.side, entryTime: t0, entry: fill, sl: Math.round((ref - o.side * o.slDist) * 100) / 100, tp: Math.round((ref + o.side * o.tpDist) * 100) / 100, beR: o.beR, beMoved: false });
          } else rest.push(o); }
        delayed = rest; }
      const still = [];
      for (const q of open) {
        const bidLo = h.l[j], bidHi = h.h[j], askLo = h.l[j] + sp, askHi = h.h[j] + sp;
        const hitSL = q.side > 0 ? bidLo <= q.sl : askHi >= q.sl, hitTP = q.side > 0 ? bidHi >= q.tp : askLo <= q.tp;
        if (hitSL) { const px = q.side > 0 ? Math.min(q.sl, h.o[j]) : Math.max(q.sl, h.o[j] + sp); trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0, exit: px, reason: q.beMoved ? 'BE' : 'SL' }); continue; }
        if (hitTP) { const px = q.side > 0 ? Math.max(q.tp, h.o[j]) : Math.min(q.tp, h.o[j] + sp); trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0, exit: px, reason: 'TP' }); continue; }
        if (t0 + 300 - q.entryTime > MAX_HOLD) { trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0 + 300, exit: q.side > 0 ? h.c[j] : h.c[j] + sp, reason: 'END' }); continue; }
        if (!q.beMoved && q.beR > 0) { const best = q.side > 0 ? bidHi - q.entry : q.entry - askLo; if (best >= q.beR * Math.abs(q.entry - q.sl)) { q.beMoved = true; q.sl = q.entry; } }
        still.push(q);
      }
      open = still;
      // close of bar j
      const T = t0 + 300;
      if (T % sec >= 1) continue;
      while (k < bars.length && bars[k].t + sec <= T + 0.5) k++;
      if (k < 60) continue;
      const seenAt = T + LIVE_DELAY;
      if (E.marketClosed(p.noDelay ? T + 1 : seenAt)) continue;
      const win = bars.slice(Math.max(0, k - 300), k);
      const sig = E.confirm(id, win, tf, p, mem, (id === 'breakout' || id === 'smalltrend') ? ctxAt(mk, T) : null);
      if (!sig) continue;
      if (open.length + delayed.length >= maxPos) continue;
      delayed.push({ side: sig.side, notBefore: p.noDelay ? T : seenAt, slDist: Math.abs(sig.entry - sig.sl), tpDist: Math.abs(sig.tp - sig.entry), beR: p.beR || 0 });
    }
    return trades;
  }
  // ---------- Normal / Bounce / Scalping (BTClassicRunner + BTBiases.at, tests/classic/classic_ref.py) ----------
  function windowBars(mk, tf, T, days) { const b = mk.tf[tf]; const sec = tf * 60;
    let lo = 0, hi = b.length; while (lo < hi) { const mid = (lo + hi) >> 1; if (b[mid].t + sec <= T + 0.5) lo = mid + 1; else hi = mid; }
    const n = lo; const from = T - days * 86400; let a = 0, z = n; while (a < z) { const mid = (a + z) >> 1; if (b[mid].t < from) a = mid + 1; else z = mid; }
    return b.slice(a, n); }
  function resampleHours(h1, hours) { const bk = hours * 3600; const out = []; let cur = -1;
    for (const x of h1) { const st = Math.floor(x.t / bk) * bk; if (st === cur && out.length) { const k = out[out.length - 1]; k.h = Math.max(k.h, x.h); k.l = Math.min(k.l, x.l); k.c = x.c; k.v += x.v; }
      else { out.push({ t: st, o: x.o, h: x.h, l: x.l, c: x.c, v: x.v }); cur = st; } } return out; }
  function classicBiases(mk, T) {
    const days = { 60: 92, 30: 31, 15: 10, 5: 5 };
    const z = root.FXC.biases((tf) => tf === 240 ? [] : windowBars(mk, tf, T, days[tf]));
    const h4 = resampleHours(windowBars(mk, 60, T, 92), 4);
    if (h4.length >= 120) { const cl = h4.map((x) => x.c); const a = E.ema(cl, 50), b = E.ema(cl, 200); z.h4 = a[a.length - 1] > b[b.length - 1] ? 1 : (a[a.length - 1] < b[b.length - 1] ? -1 : 0); } else z.h4 = 0;
    return z;
  }
  BT.replayClassic = function (h, mk, meth, tf, cfg, from, to, maxPos) {
    const C = root.FXC; const sec = tf * 60; const st = C.newState(); let open = [], queued = []; const trades = [];
    const end = Math.min(to, h.n - 1);
    for (let j = from; j < end; j++) {
      const t0 = h.t[j], sp = h.sp[j], T = t0 + 300;
      const live = Math.abs(h.t[j + 1] - T) < 1 ? h.o[j + 1] : 0;
      for (const o of queued) open.push({ side: o.side, entryTime: t0, entry: o.side > 0 ? h.o[j] + sp : h.o[j], sl: o.sl, tp: o.tp, bt: o.be, beMoved: false, until: t0 + o.age, track: true });
      queued = [];
      const still = [];
      for (const q of open) {
        const bl = h.l[j], bh = h.h[j], al = h.l[j] + sp, ah = h.h[j] + sp;
        const hsl = q.side > 0 ? bl <= q.sl : ah >= q.sl, htp = q.side > 0 ? bh >= q.tp : al <= q.tp;
        if (hsl) { trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0, exit: q.side > 0 ? Math.min(q.sl, h.o[j]) : Math.max(q.sl, h.o[j] + sp), reason: q.beMoved ? 'BE' : 'SL' }); continue; }
        if (htp) { trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0, exit: q.side > 0 ? Math.max(q.tp, h.o[j]) : Math.min(q.tp, h.o[j] + sp), reason: 'TP' }); continue; }
        if (t0 + 300 - q.entryTime > MAX_HOLD) { trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0 + 300, exit: q.side > 0 ? h.c[j] : h.c[j] + sp, reason: 'END' }); continue; }
        if (q.track && t0 + 300 > q.until) q.track = false;
        if (!q.beMoved) { const best = q.side > 0 ? bh - q.entry : q.entry - al; if (q.bt > 0 && best >= q.bt) { q.beMoved = true; q.sl = q.entry; } }
        still.push(q);
      }
      open = still;
      C.release(meth, st, { t: t0, h: h.h[j], l: h.l[j] }, cfg);
      if (T % sec < 1 && !E.marketClosed(T + 1)) {
        const closed = (function () { const b = mk.tf[tf]; let lo = 0, hi = b.length; while (lo < hi) { const mid = (lo + hi) >> 1; if (b[mid].t + sec <= T + 0.5) lo = mid + 1; else hi = mid; } return b.slice(Math.max(0, lo - 319), lo); })();
        const o = { closed, live, tf, now: T + 1, cfg, bias: classicBiases(mk, T) };
        cfg.ruleOn = (id) => !(cfg.off || []).includes(id);
        const r = C[meth.id](Object.assign({}, o, { lock: st.lock, mem: st.mem }));
        if (r && !r.locked && r.fire) {
          st.mem.lastBarStamp = r.barStamp; st.mem.lastAlertTimestamp = T + 1; st.mem.lastAlertPrice = r.entryRef;
          st.lock = { dir: r.direction, entry: r.entry, sl: r.sl, tp1: r.tp1, tp2: r.tp2 };
          const openCount = open.filter((p) => p.track && T <= p.until).length + queued.length;
          if (openCount < maxPos) {
            const be = cfg.beEnabled ? (meth.id === 'normal' ? cfg.beN : (meth.id === 'bounce' ? cfg.beB : cfg.beS)) : 0;
            queued.push({ side: r.direction === 'BUY' ? 1 : -1, sl: r.sl, tp: cfg.tpMode === 'TP2' ? r.tp2 : r.tp1, be, age: meth.track });
          }
        }
      }
      if (live === 0) queued = [];
    }
    for (const q of open) trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: h.t[end - 1] + 300, exit: q.side > 0 ? h.c[end - 1] : h.c[end - 1] + h.sp[end - 1], reason: 'END' });
    return trades;
  };
  BT.market = market;

  // ---------- Pro setups (BTProRunner: last 1499 closed M5, M15 / H1 of the same window, H4 filter, $30 cap, proRR, BE at +1R) ----------
  BT.replayPro = function (h, mk, id, cfg, from, to, maxPos) {
    const P = root.FXP; const m5 = mk.tf[5], m15 = mk.tf[15], h1 = mk.tf[60]; const off = mk.from;
    const st = { fired: [] }; let open = [], queued = []; const trades = []; const end = Math.min(to, h.n - 1);
    const meta = P.LIST.find((x) => x.id === id);
    let i15 = 0, i60 = 0, h4Key = -1, h4 = 0;
    for (let j = from; j < end; j++) {
      const t0 = h.t[j], sp = h.sp[j], T = t0 + 300; const live = Math.abs(h.t[j + 1] - T) < 1 ? h.o[j + 1] : 0;
      for (const o of queued) open.push({ side: o.side, entryTime: t0, entry: o.side > 0 ? h.o[j] + sp : h.o[j], sl: o.sl, tp: o.tp, bt: o.be, beMoved: false, until: t0 + o.age, track: true });
      queued = []; const still = [];
      for (const q of open) {
        const bl = h.l[j], bh = h.h[j], al = h.l[j] + sp, ah = h.h[j] + sp; const hsl = q.side > 0 ? bl <= q.sl : ah >= q.sl, htp = q.side > 0 ? bh >= q.tp : al <= q.tp;
        if (hsl) { trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0, exit: q.side > 0 ? Math.min(q.sl, h.o[j]) : Math.max(q.sl, h.o[j] + sp), reason: q.beMoved ? 'BE' : 'SL' }); continue; }
        if (htp) { trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0, exit: q.side > 0 ? Math.max(q.tp, h.o[j]) : Math.min(q.tp, h.o[j] + sp), reason: 'TP' }); continue; }
        if (t0 + 300 - q.entryTime > MAX_HOLD) { trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: t0 + 300, exit: q.side > 0 ? h.c[j] : h.c[j] + sp, reason: 'END' }); continue; }
        if (q.track && t0 + 300 > q.until) q.track = false;
        if (!q.beMoved) { const best = q.side > 0 ? bh - q.entry : q.entry - al; if (q.bt > 0 && best >= q.bt) { q.beMoved = true; q.sl = q.entry; } }
        still.push(q);
      }
      open = still;
      if (!E.marketClosed(T + 1) && !(meta.tf === 15 && T % 900 >= 1)) {
        const k = j - off + 1; const w5 = m5.slice(Math.max(0, k - 1499), k);
        if (w5.length >= 130) {
          const first = w5[0].t;
          while (i15 < m15.length && m15[i15].t + 900 <= T + 0.5) i15++; while (i60 < h1.length && h1[i60].t + 3600 <= T + 0.5) i60++;
          const s15 = m15.slice(Math.max(0, i15 - 520), i15).filter((x) => x.t >= first - 0.5);
          const s60 = h1.slice(Math.max(0, i60 - 140), i60).filter((x) => x.t >= first - 0.5);
          const hk = Math.floor(T / 3600); if (hk !== h4Key) { h4Key = hk; h4 = classicBiases(mk, T).h4; }   // H4 bias changes at most once an hour
          const r = P.step(id, st, { m5: w5, m15: s15, h1: s60 }, live, h4, cfg.proRR || 2, T + 1);
          if (r && !r.skip) {
            const openCount = open.filter((p) => p.track && T <= p.until).length + queued.length;
            if (openCount < maxPos) queued.push({ side: r.side, sl: r.sl, tp: r.tp, be: cfg.beEnabled ? r.risk : 0, age: 8 * 3600 });
          }
        }
      }
      if (live === 0) queued = [];
    }
    for (const q of open) trades.push({ side: q.side, entryTime: q.entryTime, entry: q.entry, exitTime: h.t[end - 1] + 300, exit: q.side > 0 ? h.c[end - 1] : h.c[end - 1] + h.sp[end - 1], reason: 'END' });
    return trades;
  };

  function stats(trades, endT) {
    const out = {};
    for (const L of BT.LOOKBACKS) { const from = endT - L * 86400; const s = { trades: 0, wins: 0, gw: 0, gl: 0 };
      for (const t of trades) if (t.entryTime >= from) { const pnl = t.side > 0 ? t.exit - t.entry : t.entry - t.exit; s.trades++; if (pnl > 0) { s.wins++; s.gw += pnl; } else s.gl += -pnl; }
      s.net = s.gw - s.gl; s.winPct = s.trades ? s.wins * 100 / s.trades : 0; s.pf = s.gl > 0 ? s.gw / s.gl : (s.gw > 0 ? Infinity : 0);
      s.green = s.trades >= 10 && s.pf >= 1 && s.net > 0; out[L] = s; }
    return out;
  }

  /** Runs every method on every timeframe over the last `days` (+3 warm-up). variantOf(id) = the version picked. */
  BT.runAll = async function (variantOf, days, progress, opts) {
    const h = BT.h; if (!h || h.n < 1000) return null;
    const endT = h.t[h.n - 1] + 300;
    let from = 0; while (from < h.n && h.t[from] < endT - (days + 3 + 40) * 86400) from++;   // 40 days warm-up for EMAs
    const mk = market(h, from);
    let start = from; while (start < h.n && h.t[start] < endT - (days + 3) * 86400) start++;
    const rows = []; let done = 0; const total = E.STRATS.length * E.TIMEFRAMES.length;
    for (const tf of E.TIMEFRAMES) for (const s of E.STRATS) {
      if (!s.tfs.includes(tf)) { done++; continue; }
      const p = E.liveParams(s.id, variantOf(s.id));
      const tr = replay(h, mk, s.id, tf, p, start, h.n, 1);
      rows.push({ m: s.id, tf, by: stats(tr, endT), trades: tr.length });
      done++; progress && progress(done / total); await new Promise((r) => setTimeout(r, 0));
    }
    if (root.FXC && opts && opts.classic) {
      let cfrom = 0; while (cfrom < h.n && h.t[cfrom] < endT - (days + 3 + 100) * 86400) cfrom++;   // 100 days for the 1H / 4H biases
      const cmk = market(h, cfrom);
      for (const meth of root.FXC.METHODS) for (const tf of meth.tfs) {
        const tr = BT.replayClassic(h, cmk, meth, tf, opts.classic, start, h.n, 1);
        rows.push({ m: meth.id, tf, by: stats(tr, endT), trades: tr.length }); await new Promise((r) => setTimeout(r, 0));
      }
    }
    if (root.FXS && opts && opts.struct) {     // structure methods on the whole history (their own simulator, each M5 bar's spread, no slip)
      const SS = root.FXS; const m5 = []; for (let i = 0; i < h.n; i++) m5.push({ t: h.t[i], o: h.o[i], h: h.h[i], l: h.l[i], c: h.c[i], v: h.v[i] });
      const inp = SS.inputs({ 15: SS.resample(m5, 900), 60: SS.resample(m5, 3600) });
      for (const x of SS.LIST) { const i = inp[x.id]; if (!i) continue;
        const spAt = (bars) => (k) => { const t = bars[k].t; let lo = 0, hi = h.n; while (lo < hi) { const mid = (lo + hi) >> 1; if (h.t[mid] < t) lo = mid + 1; else hi = mid; } return lo < h.n ? h.sp[lo] : 0.3; };
        const r = SS.run(x, i.bars, i.d1, { spread: spAt(i.bars), slip: 0 }, true);
        const tr = r.trades.map((t) => ({ side: t.side, entryTime: t.entryTime, entry: t.entry, exitTime: t.exitTime, exit: t.exit, reason: t.reason }));
        rows.push({ m: x.id, tf: x.tf, by: stats(tr, endT), trades: tr.length }); }
    }
    if (root.FXW && opts && opts.morning) {   // morning setups on every timeframe (WatchOnly.backtestTrades: M5 path, each bar's spread)
      const WO = root.FXW; const m5 = []; for (let i = 0; i < h.n; i++) m5.push({ t: h.t[i], o: h.o[i], h: h.h[i], l: h.l[i], c: h.c[i], v: h.v[i] });
      const h1 = WO.h1From(m5);
      for (const w of WO.LIST) for (const tf of WO.CFG.tfs) { const r = WO.run(w.id, tf, m5, h1, (k) => k < h.n ? h.sp[k] : 0.30);
        const tr = r.trades.map((t) => ({ side: t.side, entryTime: t.entryTime, entry: t.entry, exitTime: t.exitTime, exit: t.exit, reason: t.reason }));
        rows.push({ m: 'm_' + w.id, tf, by: stats(tr, endT), trades: tr.length }); }
    }
    if (root.FXP && opts && opts.pro) {
      let cfrom = 0; while (cfrom < h.n && h.t[cfrom] < endT - (days + 3 + 100) * 86400) cfrom++;
      const cmk = market(h, cfrom);
      for (const meta of root.FXP.LIST) {
        if (opts.proOnly && !opts.proOnly.includes(meta.id)) continue;
        const tr = BT.replayPro(h, cmk, meta.id, opts.pro, start, h.n, 1);
        rows.push({ m: meta.id, tf: meta.tf, by: stats(tr, endT), trades: tr.length }); progress && progress(1); await new Promise((r) => setTimeout(r, 0));
      }
    }
    return { runAt: Date.now() / 1000, dataEnd: endT, rows };
  };

  /** BacktestGate.verdict for one method + timeframe. */
  BT.verdict = function (res, id, tf, lookback, now) {
    if (!res || !res.runAt) return { ok: false, why: 'Backtest gate: no backtest result yet (Backtest tab)' };
    if (now - res.runAt > 36 * 3600) return { ok: false, why: `Backtest gate: result is ${((now - res.runAt) / 3600).toFixed(1)} h old (max 36 h)` };
    if (now - res.dataEnd > 4 * 86400) return { ok: false, why: `Backtest gate: price history ends ${((now - res.dataEnd) / 86400).toFixed(1)} days ago (max 4)` };
    const row = res.rows.find((r) => r.m === id && r.tf === tf); const st = row && row.by[lookback];
    if (!st) return { ok: false, why: `Backtest gate: no ${E.tfLabel(tf)} backtest` };
    if (!st.green) { const why = []; if (st.trades < 10) why.push(`${st.trades} trades < 10`); if (!(st.pf >= 1)) why.push(`PF ${isFinite(st.pf) ? st.pf.toFixed(2) : 'inf'} < 1.0`); if (!(st.net > 0)) why.push(`net $${st.net.toFixed(0)}`);
      return { ok: false, why: `Backtest gate: ${E.tfLabel(tf)} is red (${why.join(', ')})` }; }
    return { ok: true, why: 'Backtest gate: green' };
  };
  BT.periodLabel = (L) => L === 365 ? '1y' : L + 'd';
})(typeof window !== 'undefined' ? window : globalThis);
