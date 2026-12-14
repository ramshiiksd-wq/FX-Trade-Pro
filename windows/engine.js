// FX Trade for Windows: trading engine (pure). A line-by-line port of the iPhone app's Swift rules:
//   Sources/GoldMath.swift (emaSeries, goldMarketScheduledClosed), Sources/SmallTrend.swift (atrSeries),
//   Sources/NewStrategies.swift (evaluate, swingSeries, orderBlockSignal, asiaSweepSignal, levels, pendingTrigger),
//   Sources/Confirmation.swift (check, step), Sources/SetupLock.swift (resolve, blocks, make),
//   XAUGoldProApp.swift BridgeStream.decodeSeries and the signed ntfy order (executeMT5TradeCore).
// Same file runs in the browser (window.FXE) and in Node (tests/windows parity test against tests/picks/ref.py).
// A candle is {t: open time unix seconds, o, h, l, c, v}.
(function (root) {
  'use strict';
  const NAN = NaN;
  const fin = (x) => typeof x === 'number' && isFinite(x);
  const r2 = (x) => Math.round(x * 100) / 100;

  // ---------- time ----------
  const nyFmt = new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', hourCycle: 'h23', weekday: 'short', hour: 'numeric',
    year: 'numeric', month: 'numeric', day: 'numeric', minute: 'numeric', second: 'numeric' });
  function nyParts(t) {
    const p = {}; for (const x of nyFmt.formatToParts(new Date(t * 1000))) p[x.type] = x.value; return p;
  }
  function nyOffsetSec(t) {         // seconds from GMT of New York at t (e.g. -18000)
    const p = nyParts(t);
    const asUTC = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour % 24, +p.minute, +p.second) / 1000;
    return Math.round((asUTC - Math.floor(t)) / 60) * 60;
  }
  function marketClosed(t) {        // GoldMath.goldMarketScheduledClosed
    const p = nyParts(t); const h = +p.hour % 24; const wd = p.weekday;
    if (wd === 'Sat') return true;
    if (wd === 'Fri') return h >= 17;
    if (wd === 'Sun') return h < 18;
    return h === 17;
  }
  const dubaiHour = (t) => Math.floor((((t + 4 * 3600) % 86400) + 86400) % 86400 / 3600);
  function dubaiHM(t) { const m = Math.floor(((((Math.floor(t) + 4 * 3600) % 86400) + 86400) % 86400) / 60);
    return String(Math.floor(m / 60)).padStart(2, '0') + ':' + String(m % 60).padStart(2, '0'); }
  const tfLabel = (tf) => tf === 60 ? '1H' : (tf === 240 ? '4H' : tf + 'M');

  // ---------- indicators ----------
  function ema(data, period) {
    if (!data.length) return [];
    const k = 2 / (period + 1); const out = [data[0]]; let v = data[0];
    for (let i = 1; i < data.length; i++) { v = data[i] * k + v * (1 - k); out.push(v); }
    return out;
  }
  function atrSeries(b, period = 14) {
    const n = b.length; const atr = new Array(n).fill(NAN);
    if (n <= period) return atr;
    const tr = new Array(n); tr[0] = b[0].h - b[0].l;
    for (let i = 1; i < n; i++) tr[i] = Math.max(b[i].h - b[i].l, Math.abs(b[i].h - b[i - 1].c), Math.abs(b[i].l - b[i - 1].c));
    let a = 0; for (let i = 1; i <= period; i++) a += tr[i]; a /= period; atr[period] = a;
    for (let i = period + 1; i < n; i++) { a = (a * (period - 1) + tr[i]) / period; atr[i] = a; }
    return atr;
  }
  function rsiSeries(c, period) {
    const n = c.length; const out = new Array(n).fill(NAN);
    if (n <= period) return out;
    let g = 0, l = 0;
    for (let i = 1; i <= period; i++) { const d = c[i] - c[i - 1]; if (d >= 0) g += d; else l -= d; }
    g /= period; l /= period;
    out[period] = l === 0 ? (g === 0 ? 50 : 100) : 100 - 100 / (1 + g / l);
    for (let i = period + 1; i < n; i++) {
      const d = c[i] - c[i - 1];
      g = (g * (period - 1) + Math.max(d, 0)) / period; l = (l * (period - 1) + Math.max(-d, 0)) / period;
      out[i] = l === 0 ? (g === 0 ? 50 : 100) : 100 - 100 / (1 + g / l);
    }
    return out;
  }
  function adxSeries(b, period = 14) {     // SmallTrend.adxSeries (Wilder)
    const n = b.length; const adx = new Array(n).fill(NAN), plus = new Array(n).fill(NAN), minus = new Array(n).fill(NAN);
    if (n <= period * 2 + 1) return { adx, plus, minus };
    const tr = new Array(n).fill(0), pdm = new Array(n).fill(0), mdm = new Array(n).fill(0);
    for (let i = 1; i < n; i++) { const up = b[i].h - b[i - 1].h, dn = b[i - 1].l - b[i].l;
      pdm[i] = (up > dn && up > 0) ? up : 0; mdm[i] = (dn > up && dn > 0) ? dn : 0;
      tr[i] = Math.max(b[i].h - b[i].l, Math.abs(b[i].h - b[i - 1].c), Math.abs(b[i].l - b[i - 1].c)); }
    let sTR = 0, sP = 0, sM = 0; for (let i = 1; i <= period; i++) { sTR += tr[i]; sP += pdm[i]; sM += mdm[i]; }
    const dxs = [];
    const push = (bar) => { if (sTR <= 0) { dxs.push(0); return; } const pdi = 100 * sP / sTR, mdi = 100 * sM / sTR; plus[bar] = pdi; minus[bar] = mdi; const z = pdi + mdi; dxs.push(z > 0 ? 100 * Math.abs(pdi - mdi) / z : 0); };
    push(period);
    for (let i = period + 1; i < n; i++) { sTR = sTR - sTR / period + tr[i]; sP = sP - sP / period + pdm[i]; sM = sM - sM / period + mdm[i]; push(i); }
    if (dxs.length < period) return { adx, plus, minus };
    let a = 0; for (let k = 0; k < period; k++) a += dxs[k]; a /= period; adx[2 * period - 1] = a;
    for (let k = period; k < dxs.length; k++) { a = (a * (period - 1) + dxs[k]) / period; adx[period + k] = a; }
    return { adx, plus, minus };
  }
  function stBias(bars) {                  // SmallTrend.bias: EMA20/50 + close side; null under 60 bars
    if (!bars || bars.length < 60) return null; const c = bars.map((x) => x.c); const n = c.length;
    const e20 = ema(c, 20)[n - 1], e50 = ema(c, 50)[n - 1]; const l = c[n - 1];
    return e20 > e50 && l > e20 ? 1 : (e20 < e50 && l < e20 ? -1 : 0);
  }
  function swingSeries(b, k) {
    const n = b.length;
    const o = { lastHigh: new Array(n).fill(NAN), prevHigh: new Array(n).fill(NAN), lastLow: new Array(n).fill(NAN), prevLow: new Array(n).fill(NAN),
      newHigh: new Array(n).fill(false), newLow: new Array(n).fill(false) };
    if (n <= 2 * k) return o;
    let lh = NAN, ph = NAN, ll = NAN, pl = NAN;
    for (let i = 0; i < n; i++) {
      const j = i - k;
      if (j >= k) {
        let isH = true, isL = true;
        for (let t = j - k; t <= j + k; t++) { if (b[t].h > b[j].h) isH = false; if (b[t].l < b[j].l) isL = false; }
        if (isH) { ph = lh; lh = b[j].h; o.newHigh[i] = true; }
        if (isL) { pl = ll; ll = b[j].l; o.newLow[i] = true; }
      }
      o.lastHigh[i] = lh; o.prevHigh[i] = ph; o.lastLow[i] = ll; o.prevLow[i] = pl;
    }
    return o;
  }
  const maxOf = (b, from, to, f) => { let m = -Infinity; for (let i = from; i < to; i++) m = Math.max(m, f(b[i])); return m; };
  const minOf = (b, from, to, f) => { let m = Infinity; for (let i = from; i < to; i++) m = Math.min(m, f(b[i])); return m; };

  // ---------- strategies (NewStrategies.swift) ----------
  const P = (p1, p2, slATR, rr, cooldownBars, sessionOnly, defaultTF, extra = {}) =>
    Object.assign({ p1, p2, slATR, rr, cooldownBars, sessionOnly, defaultTF, beR: 0, confirm: true, transitionOnly: true, instant: false, trendFilter: false, variant: 0 }, extra);
  const STRATS = [
    // id, title, tag, defaults, variants
    ['ns_volume', 'Volume', 'V', P(1.8, 0.5, 2.5, 3.0, 3, false, 60), []],
    ['ns_momentum', 'Momentum', 'M', P(10, 0.6, 2.5, 1.5, 3, false, 60), []],
    ['ns_breakout', 'Simple Breakout', 'D', P(40, 0, 1.5, 2.0, 3, false, 30), []],
    ['ns_ema9', 'EMA 9 Cross', 'C', P(9, 21, 2.5, 3.0, 3, false, 60), []],
    ['ns_move', '$30-$50 Trend Move', '6', P(50, 20, 0, 2.0, 1, false, 60, { instant: true }), []],
    ['ns_hllh', 'Higher-Low / Lower-High', '7', P(3, 1, 0.2, 3.0, 1, false, 60, { beR: 1.0, instant: true }), []],
    ['ns_asiasweep', 'Asia Sweep (04:00-11:00 Dubai)', '2', P(0, 0, 0.1, 3.0, 1, false, 30, { instant: true }), []],
    ['ns_inside', 'Inside-Bar Breakout', '8', P(0, 0, 0.1, 2.0, 1, false, 30, { instant: true, trendFilter: true }), []],
    ['ns_ema50100', 'Trend EMA 50/100', '0', P(50, 100, 2.5, 3.0, 1, false, 60, { instant: true }), ['EMA 50/100', 'EMA 50/200', 'EMA 20/50', 'EMA 9/50', 'EMA 9/21']],
    ['ns_ob', 'Order Block (BSL / SSL)', 'O', P(5, 1.5, 0.2, 3.0, 1, false, 15, { instant: true, trendFilter: true }), []],
    ['ns_stretch', 'Market Stretch', 'Z', P(3.0, 0, 1.5, 0, 1, false, 15, { instant: true }), ['Target EMA20', 'Target halfway']],
    ['ns_thrust', 'Momentum Thrust', 'I', P(0, 0, 2.0, 2.5, 1, false, 30, { instant: true }), ['RSI 60/40', '10-candle burst']],
    ['ns_pullscalp', 'Pullback Scalp', 'T', P(0, 0, 1.5, 1.0, 1, false, 15, { instant: true }), ['EMA21 pullback', 'Bollinger snap-back', 'EMA9 pullback']],
    ['ns_engulf', 'Engulfing Candle', '9', P(0, 0, 0.1, 2.0, 1, false, 15, { instant: true, trendFilter: true }), ['Engulfing', 'Pin bar']],
    ['ns_rsifade', 'RSI Fade (high win rate)', 'U', P(14, 15, 2.0, 0.5, 1, false, 15, { instant: true }), []],
    ['ns_srbounce', 'S/R Bounce Scalp', 'Y', P(10, 0, 0.25, 2.0, 1, false, 15, { instant: true }), ['Bounce', 'Breakout']],
    ['breakout', 'Breakout (Donchian 20)', 'H', P(20, 0, 3.0, 2.0, 0, false, 30, { instant: true, noDelay: true }), [], [5, 15, 30]],
    ['smalltrend', 'Small Trend', 'E', P(10, 25, 3.0, 2.0, 0, true, 15, { instant: true, noDelay: true }), [], [5, 15]],
  ].map(([id, title, tag, defaults, variants, tfs]) => ({ id, title, tag, defaults, variants, tfs: tfs || [5, 15, 30, 60, 240] }));
  const byId = Object.fromEntries(STRATS.map((s) => [s.id, s]));

  function liveParams(id, variant) {          // NewStrategy.liveParams
    const s = byId[id]; const p = Object.assign({}, s.defaults);
    p.variant = variant >= 0 && variant < Math.max(1, s.variants.length) ? variant : 0;
    const v = p.variant;
    if (id === 'ns_ema50100') { if (v === 1) { p.p1 = 50; p.p2 = 200; } else if (v === 2) { p.p1 = 20; p.p2 = 50; } else if (v === 3) { p.p1 = 9; p.p2 = 50; } else if (v === 4) { p.p1 = 9; p.p2 = 21; } }
    if (id === 'ns_stretch' && v === 1) p.p2 = 1;
    if (id === 'ns_srbounce' && v === 1) { p.slATR = 1.0; p.rr = 2.0; }
    if (id === 'ns_pullscalp' && v === 1) { p.p1 = 2.5; p.slATR = 1.5; p.rr = 0; }
    if (id === 'ns_pullscalp' && v === 2) { p.slATR = 1.5; p.rr = 2.0; }
    if (id === 'ns_thrust' && v === 1) { p.slATR = 2.0; p.rr = 2.5; }
    return p;
  }
  const MIN_RISK = 2.0;
  const riskCap = (tf) => tf < 10 ? 30 : tf < 20 ? 50 : tf < 45 ? 80 : tf < 120 ? 120 : 200;

  function orderBlockSignal(b, atrs, k, impulse, buffer, trend) {
    const n = b.length; if (n <= 20) return null;
    const sw = swingSeries(b, k); const e50 = ema(b.map((x) => x.c), 50);
    let bull = null, bear = null; const valid = 100;
    for (let i = 6; i < n; i++) {
      const x = b[i], a = atrs[i]; let sig = 0, risk = 0, zlo = 0, zhi = 0;
      if (bull) {
        if (i - bull.born > valid || x.c < bull.lo) bull = null;
        else if (i > bull.born && x.l <= bull.hi && x.c > bull.lo && (!trend || x.c > e50[i])) { sig = 1; risk = x.c - bull.lo + buffer * a; zlo = bull.lo; zhi = bull.hi; bull = null; }
      }
      if (sig === 0 && bear) {
        if (i - bear.born > valid || x.c > bear.hi) bear = null;
        else if (i > bear.born && x.h >= bear.lo && x.c < bear.hi && (!trend || x.c < e50[i])) { sig = -1; risk = bear.hi - x.c + buffer * a; zlo = bear.lo; zhi = bear.hi; bear = null; }
      }
      if (i === n - 1) return sig !== 0 && fin(risk) ? { side: sig, risk, lo: zlo, hi: zhi } : null;
      if (!(fin(a) && a > 0)) continue;
      const body = Math.abs(x.c - x.o); const psh = sw.lastHigh[i - 1], psl = sw.lastLow[i - 1];
      if (x.c > x.o && body > impulse * a && fin(psh) && x.c > psh) {
        for (let j = i - 1; j >= i - 5; j--) if (b[j].c < b[j].o) { bull = { lo: b[j].l, hi: b[j].h, born: i }; break; }
      }
      if (x.c < x.o && body > impulse * a && fin(psl) && x.c < psl) {
        for (let j = i - 1; j >= i - 5; j--) if (b[j].c > b[j].o) { bear = { lo: b[j].l, hi: b[j].h, born: i }; break; }
      }
    }
    return null;
  }

  function asiaSweepSignal(b, tf, atr, buffer) {
    if (tf > 60 || b.length <= 2) return null;
    const last = b[b.length - 1];
    const serverLocal = (t) => t + nyOffsetSec(t) + 7 * 3600;
    const dubaiMin = (t) => Math.floor(((((t + 4 * 3600) % 86400) + 86400) % 86400) / 60);
    const t0 = last.t; const open0 = dubaiMin(t0);
    if (!(open0 >= 240 && open0 + tf < 660)) return null;
    const day = Math.floor(serverLocal(t0) / 86400);
    let hi = -Infinity, lo = Infinity; const same = [];
    for (let j = 0; j < b.length; j++) {
      const t = b[j].t; const sl = serverLocal(t);
      if (Math.floor(sl / 86400) !== day) continue;
      const srvHour = Math.floor((sl % 86400) / 3600); const dm = dubaiMin(t);
      if (dm < 240 && srvHour < 12) { hi = Math.max(hi, b[j].h); lo = Math.min(lo, b[j].l); }
      else if (dm >= 240) same.push(j);
    }
    if (!(fin(hi) && fin(lo) && hi > lo)) return null;
    const sellAt = (x) => x.h > hi && x.c < hi && x.c < x.o;
    const buyAt = (x) => x.l < lo && x.c > lo && x.c > x.o;
    const n = b.length; const earlier = same.filter((j) => j < n - 1);
    if (buyAt(last) && !earlier.some((j) => buyAt(b[j]))) return { side: 1, risk: last.c - last.l + buffer * atr, lo, hi };
    if (sellAt(last) && !earlier.some((j) => sellAt(b[j]))) return { side: -1, risk: last.h - last.c + buffer * atr, lo, hi };
    return null;
  }

  /** NewStrategies.evaluate: the LAST closed candle of `b` (timeframe tf). null = no signal. */
  function evaluate(id, b, tf, p, ctx) {
    const n = b.length; if (n < 60) return null;
    const last = b[n - 1]; const closeTime = last.t + tf * 60;
    if (marketClosed(closeTime)) return null;
    if (p.sessionOnly) { const h = dubaiHour(closeTime); if (!(h >= 11 && h <= 21)) return null; }
    const atrs = atrSeries(b); const atr = atrs[n - 1];
    if (!(fin(atr) && atr > 0)) return null;
    const c = b.map((x) => x.c);
    let side = 0, reason = '', level = 0, riskO = null, tpO = null;
    const isGreen = last.c > last.o, isRed = last.c < last.o;
    const f2 = (x) => x.toFixed(2);
    switch (id) {
      case 'ns_volume': {
        const v = b.map((x) => x.v); let avg = 0; for (let i = n - 21; i < n - 1; i++) avg += v[i]; avg /= 20;
        const rng = last.h - last.l; if (!(avg > 0 && rng > 0)) return null;
        const body = Math.abs(last.c - last.o);
        if (last.v >= p.p1 * avg && body >= p.p2 * rng) {
          side = last.c > last.o ? 1 : (last.c < last.o ? -1 : 0);
          reason = `volume ${(last.v / avg).toFixed(1)}x the 20-candle average, body ${(body / rng * 100).toFixed(0)}% of the range`;
          const pv = b[n - 2]; let pavg = 0; for (let i = n - 22; i < n - 2; i++) pavg += v[i]; pavg /= 20; const prng = pv.h - pv.l;
          if (p.transitionOnly && pavg > 0 && prng > 0 && pv.v >= p.p1 * pavg && Math.abs(pv.c - pv.o) >= p.p2 * prng &&
              (pv.c > pv.o ? 1 : (pv.c < pv.o ? -1 : 0)) === side) side = 0;
        }
        break;
      }
      case 'ns_momentum': {
        const L = Math.max(1, Math.trunc(p.p1)); if (!(n > L + 1)) return null;
        const roc = (c[n - 1] - c[n - 1 - L]) / c[n - 1 - L] * 100, prev = (c[n - 2] - c[n - 2 - L]) / c[n - 2 - L] * 100;
        if ((!p.transitionOnly || prev < p.p2) && roc >= p.p2) side = 1; else if ((!p.transitionOnly || prev > -p.p2) && roc <= -p.p2) side = -1;
        reason = `${L}-candle rate of change ${roc >= 0 ? '+' : ''}${roc.toFixed(2)}% (threshold ${p.p2.toFixed(2)}%)`;
        break;
      }
      case 'ns_breakout': {
        const N = Math.max(2, Math.trunc(p.p1)); if (!(n > N + 2)) return null;
        const hi = maxOf(b, n - 1 - N, n - 1, (x) => x.h), lo = minOf(b, n - 1 - N, n - 1, (x) => x.l);
        const phi = maxOf(b, n - 2 - N, n - 2, (x) => x.h), plo = minOf(b, n - 2 - N, n - 2, (x) => x.l);
        if (last.c > hi && (!p.transitionOnly || c[n - 2] <= phi)) { side = 1; level = hi; reason = `close above the ${N}-candle high ${f2(hi)}`; }
        else if (last.c < lo && (!p.transitionOnly || c[n - 2] >= plo)) { side = -1; level = lo; reason = `close below the ${N}-candle low ${f2(lo)}`; }
        break;
      }
      case 'ns_ema9': {
        const f = ema(c, Math.max(1, Math.trunc(p.p1))), s = ema(c, Math.max(2, Math.trunc(p.p2)));
        const up = f[n - 2] <= s[n - 2] && f[n - 1] > s[n - 1], dn = f[n - 2] >= s[n - 2] && f[n - 1] < s[n - 1];
        if (up) side = 1; else if (dn) side = -1;
        reason = `EMA ${Math.trunc(p.p1)} crossed ${up ? 'above' : 'below'} EMA ${Math.trunc(p.p2)}`;
        break;
      }
      case 'ns_move': {
        const N = Math.max(5, Math.trunc(p.p1)); if (!(n > N + 2)) return null;
        const e50 = ema(c, 50), e200 = ema(c, 200);
        const hi = maxOf(b, n - 1 - N, n - 1, (x) => x.h), lo = minOf(b, n - 1 - N, n - 1, (x) => x.l);
        const up = e50[n - 1] > e200[n - 1] && last.c > e50[n - 1], dn = e50[n - 1] < e200[n - 1] && last.c < e50[n - 1];
        if (up && last.c > hi) { side = 1; reason = `close above the ${N}-candle high ${f2(hi)}, EMA50 > EMA200`; }
        else if (dn && last.c < lo) { side = -1; reason = `close below the ${N}-candle low ${f2(lo)}, EMA50 < EMA200`; }
        riskO = Math.max(1, p.p2); tpO = Math.max(1, p.p2) * Math.max(0.5, p.rr);
        break;
      }
      case 'ns_hllh': {
        const sw = swingSeries(b, Math.max(1, Math.trunc(p.p1))); const i = n - 1;
        const lsh = sw.lastHigh[i], psh = sw.prevHigh[i], lsl = sw.lastLow[i], psl = sw.prevLow[i];
        let L = sw.newLow[i] && fin(lsl) && fin(psl) && lsl > psl;
        let S = sw.newHigh[i] && fin(lsh) && fin(psh) && lsh < psh;
        if (p.p2 > 0.5) { L = L && fin(lsh) && fin(psh) && lsh > psh; S = S && fin(lsl) && fin(psl) && lsl < psl; }
        if (L) { side = 1; riskO = last.c - lsl + p.slATR * atr; reason = `higher low ${f2(lsl)} confirmed (previous ${f2(psl)}), higher high`; }
        else if (S) { side = -1; riskO = lsh - last.c + p.slATR * atr; reason = `lower high ${f2(lsh)} confirmed (previous ${f2(psh)}), lower low`; }
        if (riskO !== null) riskO = Math.min(Math.max(riskO, 0.3 * atr), 4 * atr);
        break;
      }
      case 'ns_inside': {
        const m = b[n - 3], ib = b[n - 2]; const inside = ib.h < m.h && ib.l > m.l;
        let L = inside && last.c > ib.h, S = inside && last.c < ib.l;
        if (p.trendFilter) { const e50 = ema(c, 50); L = L && last.c > e50[n - 1]; S = S && last.c < e50[n - 1]; }
        if (L) { side = 1; riskO = last.c - last.l + p.slATR * atr; reason = `inside-bar breakout above ${f2(ib.h)}`; }
        else if (S) { side = -1; riskO = last.h - last.c + p.slATR * atr; reason = `inside-bar breakout below ${f2(ib.l)}`; }
        if (riskO !== null) riskO = Math.max(riskO, 0.3 * atr);
        break;
      }
      case 'ns_engulf': {
        const pv = b[n - 2]; const body = Math.abs(last.c - last.o), pbody = Math.abs(pv.c - pv.o);
        let L = pv.c < pv.o && isGreen && last.o <= pv.c && last.c >= pv.o && body > pbody;
        let S = pv.c > pv.o && isRed && last.o >= pv.c && last.c <= pv.o && body > pbody;
        if (p.variant === 1) {
          const rng = last.h - last.l; const lw = Math.min(last.o, last.c) - last.l, uw = last.h - Math.max(last.o, last.c);
          L = lw >= 2 * body && lw >= 0.6 * rng && rng > 0.5 * atr; S = uw >= 2 * body && uw >= 0.6 * rng && rng > 0.5 * atr;
        }
        if (p.trendFilter) { const e50 = ema(c, 50); L = L && last.c > e50[n - 1]; S = S && last.c < e50[n - 1]; }
        const pat = p.variant === 1 ? 'pin bar' : 'engulfing';
        if (L) { side = 1; riskO = last.c - last.l + p.slATR * atr; reason = `bullish ${pat} with the EMA50 trend`; }
        else if (S) { side = -1; riskO = last.h - last.c + p.slATR * atr; reason = `bearish ${pat} with the EMA50 trend`; }
        if (riskO !== null) riskO = Math.max(riskO, 0.3 * atr);
        break;
      }
      case 'ns_ob': {
        const ob = orderBlockSignal(b, atrs, Math.max(1, Math.trunc(p.p1)), p.p2, p.slATR, p.trendFilter);
        if (!ob) break;
        side = ob.side; riskO = Math.min(Math.max(ob.risk, 0.3 * atr), 5 * atr);
        reason = `${ob.side > 0 ? 'buy-side' : 'sell-side'} order block retest ${f2(ob.lo)}-${f2(ob.hi)}`;
        break;
      }
      case 'ns_stretch': {
        const e20 = ema(c, 20); const z = (last.c - e20[n - 1]) / atr;
        if (z < -p.p1 && isGreen) side = 1; else if (z > p.p1 && isRed) side = -1;
        if (side !== 0) {
          const d = Math.abs(last.c - e20[n - 1]);
          tpO = p.p2 > 0.5 ? Math.max(0.5 * d, 0.3 * atr) : Math.max(d, 0.3 * atr);
          reason = `stretched ${Math.abs(z).toFixed(1)} ATR from EMA20 ${f2(e20[n - 1])}, ${side > 0 ? 'green' : 'red'} candle`;
        }
        break;
      }
      case 'ns_srbounce': {
        const sw = swingSeries(b, Math.max(1, Math.trunc(p.p1))); const i = n - 1;
        const sup = sw.lastLow[i], res = sw.lastHigh[i];
        if (p.variant === 1) {
          const pres = sw.lastHigh[i - 1], psup = sw.lastLow[i - 1];
          if (fin(res) && fin(pres) && last.c > res && c[n - 2] <= pres) { side = 1; reason = `breakout above resistance ${f2(res)}`; }
          else if (fin(sup) && fin(psup) && last.c < sup && c[n - 2] >= psup) { side = -1; reason = `breakdown below support ${f2(sup)}`; }
          if (side !== 0) riskO = Math.max(p.slATR * atr, 0.3 * atr);
          break;
        }
        const L = fin(sup) && last.l <= sup + 0.1 * atr && last.c > sup && isGreen;
        const S = fin(res) && last.h >= res - 0.1 * atr && last.c < res && isRed;
        if (L) { side = 1; riskO = last.c - (sup - p.slATR * atr); reason = `bounce off support ${f2(sup)}`; }
        else if (S) { side = -1; riskO = (res + p.slATR * atr) - last.c; reason = `rejected at resistance ${f2(res)}`; }
        if (riskO !== null) riskO = Math.max(riskO, 0.3 * atr);
        break;
      }
      case 'ns_ema50100': {
        const f = ema(c, Math.max(2, Math.trunc(p.p1))), s2 = ema(c, Math.max(3, Math.trunc(p.p2)));
        if (f[n - 2] <= s2[n - 2] && f[n - 1] > s2[n - 1]) side = 1; else if (f[n - 2] >= s2[n - 2] && f[n - 1] < s2[n - 1]) side = -1;
        reason = `EMA ${Math.trunc(p.p1)} crossed ${side > 0 ? 'above' : 'below'} EMA ${Math.trunc(p.p2)}`;
        break;
      }
      case 'ns_pullscalp': {
        if (p.variant === 1) {
          if (!(n > 22)) return null;
          const band = (end) => { let m = 0; for (let i = end - 19; i <= end; i++) m += c[i]; m /= 20;
            let v = 0; for (let i = end - 19; i <= end; i++) v += (c[i] - m) * (c[i] - m); v /= 19; return { m, sd: Math.sqrt(v) }; };
          const k = p.p1 > 0 ? p.p1 : 2.5; const b1 = band(n - 1), b0 = band(n - 2);
          if (c[n - 2] < b0.m - k * b0.sd && last.c > b1.m - k * b1.sd && isGreen) side = 1;
          else if (c[n - 2] > b0.m + k * b0.sd && last.c < b1.m + k * b1.sd && isRed) side = -1;
          if (side !== 0) { tpO = Math.max(Math.abs(b1.m - last.c), 0.3 * atr); reason = `close back inside the ${k.toFixed(1)}-sigma Bollinger band, target the middle ${f2(b1.m)}`; }
        } else {
          const fast = ema(c, p.variant === 2 ? 9 : 21), slow = ema(c, p.variant === 2 ? 21 : 50);
          const f = fast[n - 1], sl = slow[n - 1];
          const up = f > sl && (p.variant === 2 || last.c > sl), dn = f < sl && (p.variant === 2 || last.c < sl);
          if (up && last.l <= f && last.c > f && isGreen) side = 1; else if (dn && last.h >= f && last.c < f && isRed) side = -1;
          reason = `pullback to EMA${p.variant === 2 ? 9 : 21} ${f2(f)} in the trend`;
        }
        break;
      }
      case 'ns_thrust': {
        const e50 = ema(c, 50);
        if (p.variant === 1) {
          if (!(n > 12)) return null;
          const roc = last.c - c[n - 11];
          if (roc > 2 * atr && isGreen && last.c > e50[n - 1]) side = 1; else if (roc < -2 * atr && isRed && last.c < e50[n - 1]) side = -1;
          reason = `10-candle move ${roc >= 0 ? '+' : ''}${roc.toFixed(2)} (> 2 ATR)`;
        } else {
          const r = rsiSeries(c, 14); const a = r[n - 2], bb = r[n - 1]; if (!(fin(a) && fin(bb))) return null;
          if (bb > 60 && a <= 60 && last.c > e50[n - 1]) side = 1; else if (bb < 40 && a >= 40 && last.c < e50[n - 1]) side = -1;
          reason = `RSI(14) ${a.toFixed(0)} -> ${bb.toFixed(0)} with the EMA50 side`;
        }
        break;
      }
      case 'ns_asiasweep': {
        const sw = asiaSweepSignal(b, tf, atr, p.slATR); if (!sw) break;
        side = sw.side; riskO = Math.min(Math.max(sw.risk, 0.3 * atr), 5 * atr);
        reason = `${sw.side > 0 ? 'swept below' : 'swept above'} the early-Asia range ${sw.side > 0 ? 'low' : 'high'} ${f2(sw.side > 0 ? sw.lo : sw.hi)}, closed back inside`;
        break;
      }
      case 'ns_rsifade': {
        const r = rsiSeries(c, Math.max(2, Math.trunc(p.p1)))[n - 1]; if (!fin(r)) return null;
        if (r < p.p2) side = 1; else if (r > 100 - p.p2) side = -1;
        reason = `RSI(${Math.trunc(p.p1)}) ${r.toFixed(0)}, fading the extreme`;
        break;
      }
      case 'breakout': {          // BreakoutDonchian.swift + the 1H / 30M EMA50/200 trend filter (SmallTrend.trendBlocks)
        const N = 20; const hi = maxOf(b, n - 1 - N, n - 1, (x) => x.h), lo = minOf(b, n - 1 - N, n - 1, (x) => x.l);
        if (last.c > hi) { side = 1; reason = `close above the 20-bar high ${f2(hi)}`; }
        else if (last.c < lo) { side = -1; reason = `close below the 20-bar low ${f2(lo)}`; }
        const h1 = ctx ? ctx.h1 : 0, m30 = ctx ? ctx.m30 : 0;
        if ((side > 0 && (h1 < 0 || m30 < 0)) || (side < 0 && (h1 > 0 || m30 > 0))) side = 0;
        riskO = Math.max(3 * atr, 2.0);
        break;
      }
      case 'smalltrend': {        // SmallTrend.evaluate (3 ATR stop, min $4.5, cap 28 x sqrt(tf/5), 2R) + 1H / 30M "not against" filter
        if (n < 150) return null;
        const h = dubaiHour(closeTime); if (!(h >= 11 && h <= 21)) return null;
        if (!ctx || !ctx.closed) return null;
        const b5 = stBias(ctx.closed(5, closeTime)), b15 = stBias(ctx.closed(15, closeTime));
        if (b5 === null || b15 === null || b5 === 0 || b5 !== b15) return null;
        const d = b5; const ax = adxSeries(b); const i = n - 1;
        if (!(fin(ax.adx[i]) && fin(ax.plus[i]) && fin(ax.minus[i])) || ax.adx[i] < 25) return null;
        if (!(d > 0 ? ax.plus[i] > ax.minus[i] : ax.minus[i] > ax.plus[i])) return null;
        const hi = maxOf(b, n - 11, n - 1, (x) => x.h), lo = minOf(b, n - 11, n - 1, (x) => x.l);
        if (d > 0 ? !(last.c > hi) : !(last.c < lo)) return null;
        if ((d > 0 && (ctx.h1 < 0 || ctx.m30 < 0)) || (d < 0 && (ctx.h1 > 0 || ctx.m30 > 0))) return null;
        side = d; riskO = Math.min(Math.max(atr * 3, 4.5), 28 * Math.sqrt(tf / 5));
        reason = `5M + 15M trend ${d > 0 ? 'up' : 'down'}, ADX ${ax.adx[i].toFixed(0)}, close beyond the 10-bar ${d > 0 ? 'high' : 'low'}`;
        break;
      }
      default: return null;
    }
    if (side === 0) return null;
    let risk = riskO !== null ? riskO : atr * p.slATR;
    if (!fin(risk)) return null;
    if (risk < MIN_RISK) risk = MIN_RISK;
    if (risk > riskCap(tf)) return null;
    const tpd = tpO !== null && fin(tpO) && tpO > 0 ? tpO : 0;
    return { side, close: last.c, barOpen: last.t, atr, risk, reason, level, tpDist: tpd };
  }

  function levels(side, entry, risk, p, tpDist = 0) {
    const td = tpDist > 0 ? tpDist : risk * (p.rr > 0 ? p.rr : 1);
    return { sl: r2(entry - side * risk), tp: r2(entry + side * td) };
  }

  // ---------- confirmation + setup lock (Confirmation.swift / SetupLock.swift) ----------
  function trendOK(b, side) {
    const n = b.length; if (n < 55) return false;
    const e = ema(b.map((x) => x.c), 50); const c = b[n - 1].c;
    return side > 0 ? (c > e[n - 1] && e[n - 1] > e[n - 4]) : (c < e[n - 1] && e[n - 1] < e[n - 4]);
  }
  function check(t, b) {
    const n = b.length; if (n < 3) return false;
    const c = b[n - 1], p = b[n - 2], side = t.side;
    const body = side > 0 ? c.c > c.o : c.c < c.o, beyond = side > 0 ? c.c > p.c : c.c < p.c;
    switch (t.kind) {
      case 'hold': return (side > 0 ? c.c > t.level : c.c < t.level) && body && trendOK(b, side);
      case 'rsi': { const r = rsiSeries(b.map((x) => x.c), Math.max(2, Math.trunc(t.p1)))[n - 1]; if (!fin(r)) return false;
        return (side > 0 ? r >= t.p2 : r <= 100 - t.p2) && body && beyond; }
      case 'roc': { const L = Math.max(1, Math.trunc(t.p1)); if (!(n > L + 1)) return false; const cl = b.map((x) => x.c);
        const roc = (cl[n - 1] - cl[n - 1 - L]) / cl[n - 1 - L] * 100; return (side > 0 ? roc >= t.p2 : roc <= -t.p2) && body; }
      case 'ema': { const cl = b.map((x) => x.c); const f = ema(cl, Math.max(1, Math.trunc(t.p1))), s = ema(cl, Math.max(2, Math.trunc(t.p2)));
        return (side > 0 ? f[n - 1] > s[n - 1] : f[n - 1] < s[n - 1]) && beyond; }
      default: return beyond && body;
    }
  }
  function resolveSetup(s0, b) {
    const s = Object.assign({}, s0); if (s.status !== 'active') return s;
    for (const x of b) {
      const open = x.t; if (!(open > s.signalOpen + 0.5)) continue;
      if (open + s.barSec > s.expiresAt + 0.5) { s.status = 'expired'; s.resumeOpen = open; s.endedAt = s.expiresAt; return s; }
      const hitSL = s.side > 0 ? x.l <= s.sl : x.h >= s.sl, hitTP = s.side > 0 ? x.h >= s.tp : x.l <= s.tp;
      if (hitSL) { s.status = 'SL hit'; s.resumeOpen = open + s.barSec; s.endedAt = open; return s; }
      if (hitTP) { s.status = 'TP hit'; s.resumeOpen = open + s.barSec; s.endedAt = open; return s; }
    }
    return s;
  }
  function blocks(s, b, barOpen) { if (!s) return false; const r = resolveSetup(s, b); if (r.status === 'active') return true; return barOpen + 0.5 < r.resumeOpen; }
  const makeSetup = (key, sig, bar, barSec, expirySec) => ({ key, side: sig.side, entry: sig.entry, sl: sig.sl, tp: sig.tp, signalOpen: bar.t, barSec,
    expiresAt: bar.t + barSec + expirySec, reason: sig.reason, status: 'active', resumeOpen: 0, endedAt: null });

  function step(mem, b, barSec, key, expirySec, cooldownBars, trig) {
    const c = b[b.length - 1]; if (!c) return null; const open = c.t;
    if (mem.processed > 0 && open <= mem.processed + 0.5) return null;
    mem.processed = open; let issued = null;
    if (mem.pending) {
      const p = mem.pending; mem.pending = null;
      if (Math.abs(p.barOpen + barSec - open) < 1 && check(p, b)) {
        const sig = { side: p.side, entry: c.c, sl: r2(c.c - p.side * p.riskDist), tp: r2(c.c + p.side * p.tpDist), reason: 'confirmed · ' + p.note };
        mem.setup = makeSetup(key, sig, c, barSec, expirySec); issued = sig;
      }
    }
    if (!issued && trig && trig.barOpen === open) {
      const cool = mem.lastTrigger > 0 && (open - mem.lastTrigger) / barSec < Math.max(0, cooldownBars) - 0.001;
      if (!cool && !blocks(mem.setup, b, open)) {
        mem.lastTrigger = open;
        if (trig.kind === 'instant') {
          const sig = { side: trig.side, entry: c.c, sl: r2(c.c - trig.side * trig.riskDist), tp: r2(c.c + trig.side * trig.tpDist), reason: trig.note };
          mem.setup = makeSetup(key, sig, c, barSec, expirySec); issued = sig;
        } else mem.pending = trig;
      }
    }
    return issued;
  }
  function pendingTrigger(id, sig, p) {
    const tpDist = sig.tpDist > 0 ? sig.tpDist : sig.risk * (p.rr > 0 ? p.rr : 1);
    const t = { side: sig.side, barOpen: sig.barOpen, close: sig.close, riskDist: sig.risk, tpDist, kind: 'follow', p1: 0, p2: 0, level: 0, note: sig.reason };
    if (id === 'ns_momentum') { t.kind = 'roc'; t.p1 = p.p1; t.p2 = p.p2; }
    else if (id === 'ns_breakout') { t.kind = 'hold'; t.level = sig.level; }
    else if (id === 'ns_ema9') { t.kind = 'ema'; t.p1 = p.p1; t.p2 = p.p2; }
    else if (id === 'ns_volume') t.kind = 'follow';
    else t.kind = p.instant ? 'instant' : 'follow';
    return t;
  }
  const SETUP_EXPIRY = 24 * 3600;
  /** NewStrategies.confirm: one call per closed candle. Returns {side, entry, sl, tp, reason} when a signal is issued on b's last candle. */
  function confirm(id, b, tf, p, mem, ctx) {
    const last = b[b.length - 1]; if (!last) return null;
    const sig = evaluate(id, b, tf, p, ctx);
    if (!p.confirm) {
      if (!sig || !(last.t > mem.lastTrigger)) return null;
      if (mem.lastTrigger > 0 && (last.t - mem.lastTrigger) / (tf * 60) < Math.max(1, p.cooldownBars) - 0.001) return null;
      mem.lastTrigger = last.t; const lv = levels(sig.side, sig.close, sig.risk, p, sig.tpDist);
      return { side: sig.side, entry: sig.close, sl: lv.sl, tp: lv.tp, reason: sig.reason };
    }
    const trig = sig ? pendingTrigger(id, sig, p) : null;
    return step(mem, b, tf * 60, id + '|' + tf, SETUP_EXPIRY, p.cooldownBars, trig);
  }
  const newMemory = () => ({ pending: null, setup: null, lastTrigger: 0, processed: 0 });

  // ---------- bridge messages (XAUGoldProApp.swift BridgeStream) ----------
  function decodeSeries(s) {
    const tf = +s.tf, t0 = +s.t0, p0 = +s.p0, q = s.q; if (!(tf > 0) || !fin(t0) || !fin(p0) || !Array.isArray(q) || q.length < 4) return null;
    const g = s.g || []; const unit = Math.max(+s.u || 1, 1); const steps = {};
    for (let i = 0; i + 1 < g.length; i += 2) steps[g[i]] = +g[i + 1];
    const out = []; let t = t0, prev = p0;
    for (let k = 0; k < Math.floor(q.length / 4); k++) {
      if (k > 0) t += tf * 60 * (steps[k] !== undefined ? steps[k] : 1);
      const o = k === 0 ? p0 : prev + q[4 * k]; const h = o + q[4 * k + 1], l = o - q[4 * k + 2], c = o + q[4 * k + 3];
      out.push({ t, o: o * unit / 100, h: h * unit / 100, l: l * unit / 100, c: c * unit / 100, v: 1 });
      prev = c;
    }
    return out.length ? { tf, bars: out } : null;
  }

  // ---------- signed order body (executeMT5TradeCore, MARKET orders, 1 layer) ----------
  async function hmacHex(secret, text) {
    const subtle = (root.crypto && root.crypto.subtle) || (typeof require === 'function' ? require('crypto').webcrypto.subtle : null);
    const enc = new TextEncoder();
    const key = await subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
    const sig = new Uint8Array(await subtle.sign('HMAC', key, enc.encode(text)));
    return Array.from(sig).map((x) => x.toString(16).padStart(2, '0')).join('');
  }
  async function orderBody(o) {
    // o: {id, login, server, timeframe, side 'BUY'/'SELL', symbol, volume, entry, sl, tp, accountType, tag, maxPositions, secret, ts}
    const entry = r2(o.entry), sl = r2(o.sl), tp = r2(o.tp);
    const body = { id: o.id, login: o.login, server: o.server, timeframe: o.timeframe, action: o.side, symbol: o.symbol, volume: o.volume,
      entry, stopLoss: sl, takeProfit: tp, accountType: o.accountType, entryType: 'MARKET', ts: o.ts };
    if (o.tag) { body.tag = o.tag; if (o.maxPositions) body.maxPositions = o.maxPositions; }
    const secret = (o.secret || '').trim();
    if (secret) {
      const canonical = [o.id, o.side, o.symbol, o.volume.toFixed(2), entry.toFixed(2), sl.toFixed(2), tp.toFixed(2), o.accountType, String(o.ts)].join('|');
      body.sig = await hmacHex(secret, canonical);
    }
    return body;
  }

  /** 1H bias: EMA50 > EMA200 and close > EMA50 = +1 (mirror -1, else 0); 30M: EMA50 vs EMA200. Needs 205 closed bars, else 0. */
  function biases(h1c, m30c) {
    let h1 = 0, m30 = 0;
    if (h1c && h1c.length >= 205) { const a = ema(h1c, 50), z = ema(h1c, 200), n = h1c.length, l = h1c[n - 1];
      h1 = (a[n - 1] > z[n - 1] && l > a[n - 1]) ? 1 : ((a[n - 1] < z[n - 1] && l < a[n - 1]) ? -1 : 0); }
    if (m30c && m30c.length >= 205) { const a = ema(m30c, 50), z = ema(m30c, 200), n = m30c.length; m30 = a[n - 1] > z[n - 1] ? 1 : -1; }
    return { h1, m30 };
  }
  root.FXE = { biases, adxSeries, STRATS, byId, liveParams, evaluate, levels, confirm, newMemory, resolveSetup, decodeSeries, orderBody, hmacHex,
    ema, atrSeries, rsiSeries, swingSeries, marketClosed, dubaiHM, dubaiHour, tfLabel, riskCap, TIMEFRAMES: [5, 15, 30, 60, 240] };
})(typeof window !== 'undefined' ? window : globalThis);
