// FX Trade for Windows: MORNING SETUPS (tags J K Q): Morning Fade 3h, Tokyo 30-min follow, Stretch fade from 00:00.
// Line-by-line port of Sources/WatchOnly.swift (WatchOnly.run) + the trade rules of Sources/MorningTrade.swift (watch only until
// "Allow trades" is ON; SL with the order, far backstop TP = 10 x stop, time exit by signed CLOSE_TAG retried each minute for 1 h).
'use strict';
(function (root) {
  const WO = root.FXW = {};
  const CFG = { fadeFirst: 240, fadeLast: 420, fadeExit: 450, fadeL: 3, fadeATR: 1.5, fadeStop: 2.0, fadeFirstIdx: 18,
    tokyoOpen: 240, tokyoSignal: 270, tokyoATR: 0.5, tokyoStop: 5.0, tokyoExit: 660,
    stretchBase: 0, stretchScan: 270, stretchFirst: 420, stretchLast: 645, stretchATR: 2.0, stretchStop: 3.0, stretchHold: 60, stretchExit: 660, eF: 50, eS: 200,
    refR: 2.0, backstopR: 10.0, tfs: [5, 15, 30, 60] };
  WO.CFG = CFG;
  WO.LIST = [{ id: 'fade', title: 'Morning Fade 3h', tag: 'J', tf: 60 }, { id: 'tokyo', title: 'Tokyo 30-min follow', tag: 'K', tf: 5 }, { id: 'stretch', title: 'Stretch fade from 00:00', tag: 'Q', tf: 15 }];
  const OFF = 4 * 3600;
  const dday = (t) => Math.floor((t + OFF) / 86400); const dstart = (d) => d * 86400 - OFF;
  const dmin = (t) => { const s = t + OFF; const d = Math.floor(s / 86400); return Math.floor((s - d * 86400) / 60); };
  WO.dubaiMinute = dmin;
  const r2 = (x) => Math.round(x * 100) / 100; const f2 = (x) => x.toFixed(2);
  const hm = (m) => String(Math.floor(m / 60)).padStart(2, '0') + ':' + String(m % 60).padStart(2, '0');
  const tfL = (tf) => tf === 60 ? '1H' : (tf === 240 ? '4H' : tf + 'M');
  function atr(r, gap) { const o = new Array(r.length).fill(0); if (!r.length) return o; const al = 1 / 14; let a = r[0].h - r[0].l; o[0] = a;
    for (let i = 1; i < r.length; i++) { let tr = Math.max(r[i].h - r[i].l, Math.max(Math.abs(r[i].h - r[i - 1].c), Math.abs(r[i].l - r[i - 1].c)));
      if (gap !== null && r[i].t - r[i - 1].t > gap) tr = r[i].h - r[i].l; a = al * tr + (1 - al) * a; o[i] = a; } return o; }
  function ema(x, span) { const o = new Array(x.length).fill(0); if (!x.length) return o; const al = 2 / (span + 1); o[0] = x[0]; for (let i = 1; i < x.length; i++) o[i] = al * x[i] + (1 - al) * o[i - 1]; return o; }
  function firstIndex(b, t) { let lo = 0, hi = b.length; while (lo < hi) { const m = (lo + hi) >> 1; if (b[m].t < t) lo = m + 1; else hi = m; } return lo; }
  const h1Index = (h1, t) => firstIndex(h1, t - 3600 + 1) - 1;
  function signalBars(tf, m5, h1) {
    if (tf === 5) return m5; if (tf === 60) return h1; if (!(tf > 5) || !m5.length) return [];
    const sec = tf * 60; const endAll = m5[m5.length - 1].t + 300; const out = []; let cur = null;
    for (const b of m5) { const s = Math.floor(b.t / sec) * sec;
      if (cur && cur.start === s) { cur.c.h = Math.max(cur.c.h, b.h); cur.c.l = Math.min(cur.c.l, b.l); cur.c.c = b.c; cur.c.v += b.v; }
      else { if (cur && cur.start + sec <= endAll + 0.5) out.push(cur.c); cur = { start: s, c: { t: s, o: b.o, h: b.h, l: b.l, c: b.c, v: b.v } }; } }
    if (cur && cur.start + sec <= endAll + 0.5) out.push(cur.c); return out;
  }
  function simulate(m5, e, side, sl, endT, spread) {
    for (let j = e; j < m5.length; j++) { const b = m5[j]; const sp = spread(j);
      if (b.t >= endT) return { time: b.t, price: side > 0 ? b.o : b.o + sp, reason: 'TIME' };
      if (side > 0 ? b.l <= sl : b.h + sp >= sl) return { time: b.t + 300, price: sl, reason: 'SL' }; }
    return null;
  }
  function finish(w, tf, side, signalOpen, T, dist, endHint, holdMin, note, m5, isLast, S, out, spread) {
    const e = firstIndex(m5, T);
    if (e >= m5.length) { if (isLast && !S.busy && dist > 0 && m5.length) { const ref = m5[m5.length - 1].c; const endT = holdMin > 0 ? Math.min(T + holdMin * 60, endHint) : endHint;
        out.pending = { side, ref, sl: r2(ref - side * dist), tp: r2(ref + side * CFG.refR * dist), note, endTime: endT, signalOpen, dist }; } return; }
    const et = m5[e].t; if (!(et - T <= 600 && !S.busy && et >= S.lastExit && dist > 0)) return;
    const raw = m5[e].o; const entry = raw + (side > 0 ? spread(e) : 0); const endT = holdMin > 0 ? Math.min(et + holdMin * 60, endHint) : endHint;
    const t = { setup: w, tf, side, signalOpen, entryTime: et, entry, sl: r2(raw - side * dist), tp: r2(raw + side * CFG.refR * dist), endTime: endT, note };
    const x = simulate(m5, e, side, t.sl, endT, spread);
    if (x) { t.exitTime = x.time; t.exit = x.price; t.reason = x.reason; S.lastExit = x.time; out.trades.push(t); } else { out.open = t; S.busy = true; }
  }
  function runFade(tf, m5, h1, spread) {
    const out = { trades: [], open: null, pending: null, watching: '', tf }; const sb = signalBars(tf, m5, h1);
    if (!(sb.length > 30 && m5.length > 30)) { out.watching = `Waiting for ${tfL(tf)} / M5 candles`; return out; }
    const a = atr(sb, tf === 5 ? 1800 : null), a5 = atr(m5, 1800); const c = sb.map((x) => x.c); const sec = tf * 60; const L = CFG.fadeL;
    const cond = (i) => { if (!(i >= L && a[i] > 0)) return 0; const d = c[i] - c[i - L]; return Math.abs(d) >= CFG.fadeATR * a[i] ? (d > 0 ? 1 : -1) : 0; };
    const S = { busy: false, lastExit: 0 };
    for (let i = CFG.fadeFirstIdx; i < sb.length; i++) {
      const T = sb[i].t + sec; const dm = dmin(T); if (!(dm >= CFG.fadeFirst && dm <= CFG.fadeLast)) continue;
      const mv = cond(i); if (!(mv !== 0 && cond(i - 1) === 0)) continue; const side = -mv;
      const e = firstIndex(m5, T); const dist = e < m5.length ? (e >= 15 ? CFG.fadeStop * a5[e - 1] : 0) : CFG.fadeStop * a5[m5.length - 1];
      const endT = T - dm * 60 + CFG.fadeExit * 60;
      const note = `${mv > 0 ? 'up' : 'down'} 3-bar move ${f2(c[i] - c[i - L])} = ${(Math.abs(c[i] - c[i - L]) / a[i]).toFixed(1)} x ${tfL(tf)} ATR ${f2(a[i])}, closed ${hm(dm)} Dubai`;
      finish('fade', tf, side, sb[i].t, T, dist, endT, 0, note, m5, i === sb.length - 1, S, out, spread);
    }
    const dm = dmin(m5[m5.length - 1].t + 300); out.watching = `Watching · closes checked ${hm(CFG.fadeFirst)}–${hm(CFG.fadeLast)} Dubai on ${tfL(tf)}` + (dm > CFG.fadeLast ? ' (window over for today)' : '');
    return out;
  }
  function runTokyo(tf, m5, h1, spread) {
    const out = { trades: [], open: null, pending: null, watching: '', tf }; const sb = signalBars(tf, m5, h1);
    if (!(m5.length > 60 && h1.length > 20 && sb.length > 5)) { out.watching = `Waiting for ${tfL(tf)} / H1 / M5 candles`; return out; }
    const a1 = atr(h1, null); const sigMin = Math.floor((CFG.tokyoSignal + tf - 1) / tf) * tf; const S = { busy: false, lastExit: 0 };
    let i = 0, lastDay = -1, lastFired = false;
    while (i < m5.length) {
      const day = dday(m5[i].t); let j = i; while (j < m5.length && dday(m5[j].t) === day) j++; const ds = dstart(day); let fired = false;
      const o4 = firstIndex(m5, ds + CFG.tokyoOpen * 60); const sT = ds + (sigMin - tf) * 60; const si = firstIndex(sb, sT); const T = ds + sigMin * 60;
      if (o4 < j && m5[o4].t === ds + CFG.tokyoOpen * 60 && si < sb.length && sb[si].t === sT) {
        const hi = h1Index(h1, T - 300);
        if (hi >= 0 && a1[hi] > 0) { const mv = sb[si].c - m5[o4].o;
          if (Math.abs(mv) >= CFG.tokyoATR * a1[hi]) { fired = true; const side = mv > 0 ? 1 : -1;
            const note = `${mv > 0 ? 'up ' : 'down '}${f2(Math.abs(mv))} since the ${hm(CFG.tokyoOpen)} open = ${(Math.abs(mv) / a1[hi]).toFixed(2)} x H1 ATR ${f2(a1[hi])}, follow at ${hm(sigMin)} Dubai`;
            const e = firstIndex(m5, T);
            finish('tokyo', tf, side, sT, T, CFG.tokyoStop, ds + CFG.tokyoExit * 60, 0, note, m5, si === sb.length - 1 && e >= m5.length, S, out, spread); } } }
      lastDay = day; lastFired = fired; i = j;
    }
    const lb = m5[m5.length - 1]; const dm = dmin(lb.t + 300);
    out.watching = lastDay === dday(lb.t) && lastFired ? "Watching · today's signal already given (one per day)" : (dm < sigMin ? `Watching · waiting for the ${hm(sigMin)} Dubai close of the ${tfL(tf)} candle` : `Watching · no signal today (move below 0.5 x H1 ATR at ${hm(sigMin)})`);
    return out;
  }
  function runStretch(tf, m5, h1, spread) {
    const out = { trades: [], open: null, pending: null, watching: '', tf }; const sb = signalBars(tf, m5, h1);
    if (!(m5.length > 60 && h1.length > 20 && sb.length > 5)) { out.watching = `Waiting for ${tfL(tf)} / H1 / M5 candles`; return out; }
    const a1 = atr(h1, null), a5 = atr(m5, 1800); const c1 = h1.map((x) => x.c); const eF = ema(c1, CFG.eF), eS = ema(c1, CFG.eS);
    const trend = (T) => { const k = h1Index(h1, T); if (!(k >= CFG.eS)) return 0; return eF[k] > eS[k] ? 1 : (eF[k] < eS[k] ? -1 : 0); };
    const sec = tf * 60; const S = { busy: false, lastExit: 0 }; let i = 0, lastDay = -1, lastTrig = false;
    while (i < m5.length) {
      const day = dday(m5[i].t); let j = i; while (j < m5.length && dday(m5[j].t) === day) j++; const ds = dstart(day);
      const done = { 1: false, '-1': false }; let trig = false;
      const b0 = firstIndex(m5, ds + CFG.stretchBase * 60);
      if (b0 < j && m5[b0].t === ds + CFG.stretchBase * 60) { const base = m5[b0].o; let k = firstIndex(sb, ds + CFG.stretchScan * 60);
        while (k < sb.length) { const T = sb[k].t + sec; const dmT = Math.round((T - ds) / 60); if (dmT > CFG.stretchLast) break;
          const kk = k; k++;
          const hi = h1Index(h1, T - 300); if (!(hi >= 0 && a1[hi] > 0)) continue;
          const d = sb[kk].c - base; if (!(Math.abs(d) >= CFG.stretchATR * a1[hi])) continue;
          const sg = d > 0 ? 1 : -1; if (done[sg]) continue; done[sg] = true; const side = -sg;
          if (!(dmT >= CFG.stretchFirst && trend(T) === side)) continue; trig = true;
          const e = firstIndex(m5, T); const dist = e < m5.length ? (e >= 15 ? CFG.stretchStop * a5[e - 1] : 0) : CFG.stretchStop * a5[m5.length - 1];
          const note = `${d > 0 ? 'up ' : 'down '}${f2(Math.abs(d))} from the 00:00 open ${f2(base)} = ${(Math.abs(d) / a1[hi]).toFixed(1)} x H1 ATR ${f2(a1[hi])}, back toward it (H1 trend agrees), closed ${hm(dmT)} Dubai`;
          finish('stretch', tf, side, sb[kk].t, T, dist, ds + CFG.stretchExit * 60, CFG.stretchHold, note, m5, kk === sb.length - 1, S, out, spread);
          break; } }
      lastDay = day; lastTrig = trig; i = j;
    }
    const lb = m5[m5.length - 1]; const dm = dmin(lb.t + 300);
    out.watching = lastDay === dday(lb.t) && lastTrig ? "Watching · today's signal already given (one per day)" : (dm < CFG.stretchFirst ? `Watching · trades only from ${hm(CFG.stretchFirst)} Dubai` : (dm > CFG.stretchLast ? 'Watching · window over for today' : `Watching · waiting for a ${tfL(tf)} close 2 x H1 ATR away from the 00:00 open, with the H1 trend`));
    return out;
  }
  WO.run = (id, tf, m5, h1, spread = () => 0) => (id === 'fade' ? runFade : id === 'tokyo' ? runTokyo : runStretch)(tf, m5, h1, spread);
  /** H1 = UTC hour buckets of the M5 candles, closed ones only (as the Swift test / Backtest tab). */
  WO.h1From = function (m5) { if (!m5.length) return []; const endT = m5[m5.length - 1].t + 300; const out = []; let cur = null;
    for (const b of m5) { const s = Math.floor(b.t / 3600) * 3600; if (cur && cur.t === s) { cur.h = Math.max(cur.h, b.h); cur.l = Math.min(cur.l, b.l); cur.c = b.c; cur.v += b.v; }
      else { if (cur) out.push(cur); cur = { t: s, o: b.o, h: b.h, l: b.l, c: b.c, v: b.v }; } }
    if (cur) out.push(cur); return out.filter((x) => x.t + 3600 <= endT + 0.5); };
})(typeof window !== 'undefined' ? window : globalThis);
