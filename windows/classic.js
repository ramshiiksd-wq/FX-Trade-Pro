// FX Trade for Windows: NORMAL (N), BOUNCE (B), SCALPING (S). Line-by-line port of Sources/ClassicRules.swift and the GoldMath
// helpers it uses, plus the live / backtest runner (BTClassicRunner: lock until SL / TP / max age, cooldown, price-moved check).
'use strict';
(function (root) {
  const E = root.FXE;
  const C = root.FXC = {};
  const emaLast = (d, p) => { if (!d.length) return 0; const k = 2 / (p + 1); let v = d[0]; for (let i = 1; i < d.length; i++) v = d[i] * k + v * (1 - k); return v; };
  function rsi(d, p) {
    if (d.length <= p) return 50; let g = 0, l = 0;
    for (let i = 1; i <= p; i++) { const x = d[i] - d[i - 1]; if (x >= 0) g += x; else l -= x; } g /= p; l /= p;
    for (let i = p + 1; i < d.length; i++) { const x = d[i] - d[i - 1]; g = (g * (p - 1) + (x > 0 ? x : 0)) / p; l = (l * (p - 1) + (x < 0 ? -x : 0)) / p; }
    if (l === 0) return g === 0 ? 50 : 100; return 100 - 100 / (1 + g / l);
  }
  function atr(b, p) {
    if (b.length <= p + 1) return 3.0; const trs = [];
    for (let i = 1; i < b.length; i++) trs.push(Math.max(b[i].h - b[i].l, Math.abs(b[i].h - b[i - 1].c), Math.abs(b[i].l - b[i - 1].c)));
    let a = 0; for (let i = 0; i < p; i++) a += trs[i]; a /= p; for (let i = p; i < trs.length; i++) a = (a * (p - 1) + trs[i]) / p; return a;
  }
  function adxFull(b, p) {
    if (b.length <= p * 2 + 1) return null; const tr = [], pdm = [], mdm = [];
    for (let i = 1; i < b.length; i++) { const up = b[i].h - b[i - 1].h, dn = b[i - 1].l - b[i].l;
      pdm.push(up > dn && up > 0 ? up : 0); mdm.push(dn > up && dn > 0 ? dn : 0);
      tr.push(Math.max(b[i].h - b[i].l, Math.abs(b[i].h - b[i - 1].c), Math.abs(b[i].l - b[i - 1].c))); }
    const dxv = (t, pp, m) => { if (!(t > 0)) return { dx: 0, pdi: 0, mdi: 0 }; const pdi = 100 * pp / t, mdi = 100 * m / t, s = pdi + mdi; return { dx: s > 0 ? 100 * Math.abs(pdi - mdi) / s : 0, pdi, mdi }; };
    let sTR = 0, sP = 0, sM = 0; for (let i = 0; i < p; i++) { sTR += tr[i]; sP += pdm[i]; sM += mdm[i]; }
    const dxs = []; let latest = dxv(sTR, sP, sM); dxs.push(latest.dx);
    for (let i = p; i < tr.length; i++) { sTR = sTR - sTR / p + tr[i]; sP = sP - sP / p + pdm[i]; sM = sM - sM / p + mdm[i]; latest = dxv(sTR, sP, sM); dxs.push(latest.dx); }
    if (dxs.length < p) return null; let a = 0; for (let i = 0; i < p; i++) a += dxs[i]; a /= p; for (let i = p; i < dxs.length; i++) a = (a * (p - 1) + dxs[i]) / p;
    return { adx: a, plus: latest.pdi, minus: latest.mdi };
  }
  function keyLevels(bars, tol) {
    const d = bars.slice(-200); const w = 3; if (d.length < 20) return []; const piv = [];
    for (let i = w; i < d.length - w; i++) { const hi = d[i].h, lo = d[i].l; let isH = true, isL = true;
      for (let k = 1; k <= w; k++) { if (d[i - k].h >= hi || d[i + k].h >= hi) isH = false; if (d[i - k].l <= lo || d[i + k].l <= lo) isL = false; }
      if (isH) piv.push(hi); if (isL) piv.push(lo); }
    const lv = []; let g = [];
    for (const pv of piv.sort((a, b) => a - b)) { if (g.length && pv - g[0] > tol) { if (g.length >= 2) lv.push(g.reduce((a, b) => a + b, 0) / g.length); g = [pv]; } else g.push(pv); }
    if (g.length >= 2) lv.push(g.reduce((a, b) => a + b, 0) / g.length); return lv;
  }
  function smcVote(b, a) {
    if (b.length < 30) return { vote: 'NEUTRAL', label: 'NONE' }; const n = b.length;
    let pl = Infinity, ph = -Infinity; for (let i = n - 23; i < n - 3; i++) { pl = Math.min(pl, b[i].l); ph = Math.max(ph, b[i].h); }
    let bs = false, ss = false; for (let i = n - 3; i < n; i++) { if (b[i].l < pl && b[i].c > pl) bs = true; if (b[i].h > ph && b[i].c < ph) ss = true; }
    if (bs !== ss) return bs ? { vote: 'BUY', label: 'SWEEP LOW' } : { vote: 'SELL', label: 'SWEEP HIGH' };
    let bf = false, sf = false; const gap = a * 0.3, lc = b[n - 1].c;
    for (let i = n - 8; i < n; i++) { const x = b[i - 2], z = b[i]; if (z.l - x.h >= gap && lc > x.h) bf = true; if (x.l - z.h >= gap && lc < x.l) sf = true; }
    if (bf !== sf) return bf ? { vote: 'BUY', label: 'FVG UP' } : { vote: 'SELL', label: 'FVG DOWN' };
    return { vote: 'NEUTRAL', label: 'NONE' };
  }
  function vwap(b) { let pv = 0, v = 0; for (const x of b) { pv += (x.h + x.l + x.c) / 3 * x.v; v += x.v; } return v > 0 ? pv / v : (b.length ? b[b.length - 1].c : 0); }
  const needed = (active, pct) => Math.max(1, Math.ceil(Math.max(active, 1) * Math.min(Math.max(pct, 50), 100) / 100));
  function killzone(t) { const h = E.dubaiHour(t); return h >= 16 && h <= 21 ? ['NY KILLZONE', true] : (h >= 11 && h <= 15 ? ['LONDON OPEN', true] : ['ASIAN RANGE', false]); }
  function isFresh(barOpen, sec, now) { const late = now - (barOpen + sec); const w = sec >= 900 ? 300 : Math.max(45, Math.min(sec * 0.3, 180)); return late <= w; }
  const macdHistSeries = (c) => { const a = E.ema(c, 12), b = E.ema(c, 26); const m = a.map((x, i) => x - b[i]); const s = E.ema(m, 9); return { m, s }; };

  /** ClassicRules.normal. o = {closed, live, tf, now, cfg, bias:{h1,m30,h4}, lock, mem}. Returns null or {fire, direction, entry, sl, tp1, tp2, signal, entryRef, barStamp}. */
  C.normal = function (o) {
    const b = o.closed, c = b.map((x) => x.c); if (c.length < 205) return null; const cp = c[c.length - 1]; const f = o.cfg.flags;
    const e20 = emaLast(c, 20), e50 = emaLast(c, 50), e200 = emaLast(c, 200), r = rsi(c, 14);
    const md = macdHistSeries(c); const mh = md.m[md.m.length - 1] - md.s[md.s.length - 1];
    const a = atr(b, 14), vw = vwap(b.slice(-72)), ax = adxFull(b, 14), adx = ax ? ax.adx : 0; const [sess, inKZ] = killzone(o.now);
    let buys = 0, sells = 0, tot = 0;
    const vote = (raw, en) => { if (!en) return; tot++; if (raw === 'BUY') buys++; else if (raw === 'SELL') sells++; };
    vote(o.bias.h1 === 'BULLISH' ? 'BUY' : (o.bias.h1 === 'BEARISH' ? 'SELL' : 'NEUTRAL'), f.h1);
    vote(o.bias.m30 === 'BULLISH' ? 'BUY' : (o.bias.m30 === 'BEARISH' ? 'SELL' : 'NEUTRAL'), f.m15);
    vote(e50 > e200 ? 'BUY' : 'SELL', f.ema20); vote(cp > e50 ? 'BUY' : 'SELL', f.ema50); vote(cp > e200 ? 'BUY' : 'SELL', f.ema200); vote(cp > vw ? 'BUY' : 'SELL', f.vwap);
    vote(r > 50 && r < 70 ? 'BUY' : (r < 50 && r > 30 ? 'SELL' : 'NEUTRAL'), f.rsi); vote(mh > 0 ? 'BUY' : (mh < 0 ? 'SELL' : 'NEUTRAL'), f.macd);
    const strong = adx >= 20; vote(ax && strong ? (ax.plus > ax.minus ? 'BUY' : 'SELL') : 'CHOP', f.adx);
    const smc = smcVote(b, a); vote(smc.vote, f.breakout);
    const need = needed(Math.max(tot, 1), Math.max(o.cfg.consensusPct, 80));
    if (o.lock) return { locked: true };
    const pb = o.cfg.pullbackOnly; const ref = o.live > 2000 ? o.live : cp; const look = pb ? 8 : 15;
    const tail = b.slice(-look); const rh = Math.max(...tail.map((x) => x.h)), rl = Math.min(...tail.map((x) => x.l));
    const stop = pb ? Math.min(Math.max(a * 3, 4), 40) : Math.min(Math.max(a * 1.8, 4.5), 14); const minR = pb ? 4 : 4.5; const t1 = pb ? 3 : 1.5, t2 = pb ? 4.5 : 2.5;
    const bull = buys >= sells; let sl, tp1, tp2;
    if (bull) { const ssl = Math.max(ref - stop, Math.min(rl - 1.2, ref - minR)); const risk = Math.max(ref - ssl, minR); sl = ref - risk; tp1 = ref + risk * t1; tp2 = ref + risk * t2; }
    else { const ssl = Math.min(ref + stop, Math.max(rh + 1.2, ref + minR)); const risk = Math.max(ssl - ref, minR); sl = ref + risk; tp1 = ref - risk * t1; tp2 = ref - risk * t2; }
    const allowB = (!f.h1 || o.bias.h1 !== 'BEARISH') && o.bias.h4 >= 0, allowS = (!f.h1 || o.bias.h1 !== 'BULLISH') && o.bias.h4 <= 0;
    const ready = !f.h1 || o.bias.h1 !== 'SYNCING'; const stamp = b[b.length - 1].t; const lb = b[b.length - 1];
    const pbars = b.slice(-3); const hiZ = Math.max(e20, e50) + a * 0.35, loZ = Math.min(e20, e50) - a * 0.35;
    const bNE = (cp - e20) <= a * 1.25, sNE = (e20 - cp) <= a * 1.25;
    const bPB = pbars.some((x) => x.l <= hiZ) && lb.c > lb.o && lb.c >= e20, sPB = pbars.some((x) => x.h >= loZ) && lb.c < lb.o && lb.c <= e20;
    const bOK = !pb || (bNE && (bPB || (smc.vote === 'BUY' && lb.c > lb.o))), sOK = !pb || (sNE && (sPB || (smc.vote === 'SELL' && lb.c < lb.o)));
    const off = o.cfg.sessionOnly && !inKZ;
    let sig = `SCANNING (${buys}B / ${sells}S)`, dir = 'WAIT';
    if (tot === 0) sig = 'ALL RULES OFF'; else if (f.adx && !strong) sig = `CHOPPY (ADX ${Math.trunc(adx)})`; else if (off) sig = `OFF-SESSION (${sess})`;
    else if (buys >= need && buys > sells && allowB) { if (!bOK) sig = bNE ? 'WAIT: PULLBACK TO EMA 20/50' : 'WAIT: EXTENDED ABOVE EMA 20'; else { sig = `BUY SIGNAL (${buys}/${tot})`; dir = 'BUY'; } }
    else if (sells >= need && sells > buys && allowS) { if (!sOK) sig = sNE ? 'WAIT: PULLBACK TO EMA 20/50' : 'WAIT: EXTENDED BELOW EMA 20'; else { sig = `SELL SIGNAL (${sells}/${tot})`; dir = 'SELL'; } }
    const m = o.mem; const fire = dir !== 'WAIT' && ready && stamp !== m.lastBarStamp && (o.now - m.lastAlertTimestamp) >= 900 && (Math.abs(ref - m.lastAlertPrice) >= 3 || m.lastAlertPrice === 0) && isFresh(stamp, o.tf * 60, o.now);
    return { fire, direction: dir, entry: ref, sl, tp1, tp2, signal: sig, entryRef: ref, barStamp: stamp, reason: `Normal ${sig} · ${sess}` };
  };

  C.bounce = function (o) {
    const b = o.closed, c = b.map((x) => x.c); if (c.length < 60) return null; const last = b[b.length - 1], prev = b[b.length - 2]; const cp = last.c; const on = o.cfg.ruleOn;
    const e21 = emaLast(c, 21), a = Math.max(atr(b, 14), 0.01), rNow = rsi(c, 14); let rMin = rNow, rMax = rNow;
    for (let k = 1; k <= 2; k++) { const x = rsi(c.slice(0, c.length - k), 14); rMin = Math.min(rMin, x); rMax = Math.max(rMax, x); }
    const w = c.slice(-20); const mean = w.reduce((p, q) => p + q, 0) / 20; const sd = Math.sqrt(w.reduce((p, q) => p + (q - mean) * (q - mean), 0) / 20);
    const up = mean + 2 * sd, lo = mean - 2 * sd; const r2 = b.slice(-2); const tLo = r2.some((x) => x.l <= lo), tUp = r2.some((x) => x.h >= up);
    const md = macdHistSeries(c); const hist = md.m.map((x, i) => x - md.s[i]); const h0 = hist[hist.length - 1], h1 = hist[hist.length - 2];
    const smc = smcVote(b, a); const [sess] = killzone(o.now);
    let buys = 0, sells = 0, tot = 0; const votes = {};
    const vote = (id, raw) => { const en = on(id); votes[id] = en ? raw : 'OFF'; if (!en) return; tot++; if (raw === 'BUY') buys++; else if (raw === 'SELL') sells++; };
    const st = (cp - e21) / a; vote('b_ext', st <= -2 ? 'BUY' : (st >= 2 ? 'SELL' : 'NEUTRAL'));
    vote('b_rsi', rMin <= 30 ? 'BUY' : (rMax >= 70 ? 'SELL' : 'NEUTRAL'));
    vote('b_bb', tLo ? 'BUY' : (tUp ? 'SELL' : 'NEUTRAL'));
    const bt = last.c > last.o && last.c > prev.c, brt = last.c < last.o && last.c < prev.c; vote('b_turn', bt ? 'BUY' : (brt ? 'SELL' : 'NEUTRAL'));
    vote('b_macd', h0 > h1 && h0 < 0 ? 'BUY' : (h0 < h1 && h0 > 0 ? 'SELL' : 'NEUTRAL'));
    vote('b_sweep', smc.label === 'SWEEP LOW' ? 'BUY' : (smc.label === 'SWEEP HIGH' ? 'SELL' : 'NEUTRAL'));
    const tol = Math.max(a * 0.8, 1.5); const lv = keyLevels(b, tol); const rl = Math.min(...b.slice(-2).map((x) => x.l)), rh = Math.max(...b.slice(-2).map((x) => x.h));
    const near = (ref) => { const z = lv.filter((x) => Math.abs(x - ref) <= tol); return z.length ? z.reduce((p, q) => Math.abs(q - ref) < Math.abs(p - ref) ? q : p) : null; };
    const sup = near(rl), res = near(rh); vote('b_level', sup !== null && res === null ? 'BUY' : (res !== null && sup === null ? 'SELL' : 'NEUTRAL'));
    const need = needed(Math.max(tot, 1), o.cfg.consensusPct);
    if (o.lock) return { locked: true };
    const ref = o.live > 2000 ? o.live : cp; const sld = Math.min(Math.max(a * 1.5, 4), 8); const bull = buys >= sells;
    const sl = bull ? ref - sld : ref + sld, tp1 = bull ? ref + o.cfg.bounceTP1 : ref - o.cfg.bounceTP1, tp2 = bull ? ref + o.cfg.bounceTP2 : ref - o.cfg.bounceTP2;
    const core = (id, want) => !on(id) || votes[id] === want;
    const bc = core('b_level', 'BUY') && core('b_ext', 'BUY') && core('b_rsi', 'BUY') && core('b_turn', 'BUY');
    const sc = core('b_level', 'SELL') && core('b_ext', 'SELL') && core('b_rsi', 'SELL') && core('b_turn', 'SELL');
    let sig = `SCANNING (${buys}B / ${sells}S)`, dir = 'WAIT';
    if (tot === 0) sig = 'ALL RULES OFF'; else if (buys >= need && buys > sells && bc) { sig = `BUY SIGNAL (${buys}/${tot})`; dir = 'BUY'; } else if (sells >= need && sells > buys && sc) { sig = `SELL SIGNAL (${sells}/${tot})`; dir = 'SELL'; }
    const stamp = last.t; const m = o.mem;
    const fire = dir !== 'WAIT' && stamp !== m.lastBarStamp && (o.now - m.lastAlertTimestamp) >= 300 && (Math.abs(ref - m.lastAlertPrice) >= 2 || m.lastAlertPrice === 0) && isFresh(stamp, o.tf * 60, o.now);
    return { fire, direction: dir, entry: ref, sl, tp1, tp2, signal: sig, entryRef: ref, barStamp: stamp, reason: `Bounce ${sig} · ${sess}` };
  };

  C.scalp = function (o) {
    const b = o.closed, c = b.map((x) => x.c); if (c.length < 60) return null; const cp = c[c.length - 1]; const cf = o.cfg; const on = cf.ruleOn;
    const trendOn = (id) => on(id) && !cf.scalpCounterTrend;
    const e9 = emaLast(c, 9), e21 = emaLast(c, 21), r = rsi(c, 14); const md = macdHistSeries(c); const mh = md.m[md.m.length - 1] - md.s[md.s.length - 1];
    const a = atr(b, 14), ax = adxFull(b, 14), adx = ax ? ax.adx : 0; const [sess, inKZ] = killzone(o.now);
    let buys = 0, sells = 0, tot = 0;
    const vote = (id, raw) => { const en = (id === 's_15' || id === 's_5') ? trendOn(id) : on(id); if (!en) return; tot++; if (raw === 'BUY') buys++; else if (raw === 'SELL') sells++; };
    const s15 = o.bias.s15, s5 = o.bias.s5;
    vote('s_15', s15 === 'BULLISH' ? 'BUY' : (s15 === 'BEARISH' ? 'SELL' : 'NEUTRAL')); vote('s_5', s5 === 'BULLISH' ? 'BUY' : (s5 === 'BEARISH' ? 'SELL' : 'NEUTRAL'));
    vote('s_ema', e9 > e21 ? 'BUY' : 'SELL'); vote('s_rsi', r > 52 && r < 75 ? 'BUY' : (r < 48 && r > 25 ? 'SELL' : 'NEUTRAL')); vote('s_macd', mh > 0 ? 'BUY' : (mh < 0 ? 'SELL' : 'NEUTRAL'));
    const p3 = b.slice(-4, -1); const ph = p3.length ? Math.max(...p3.map((x) => x.h)) : cp, pl = p3.length ? Math.min(...p3.map((x) => x.l)) : cp;
    vote('s_break', cp > ph ? 'BUY' : (cp < pl ? 'SELL' : 'INSIDE'));
    const need = Math.min(Math.max(1, tot), Math.min(Math.max(cf.scalpMinVotes, 3), 6));
    if (o.lock) return { locked: true };
    const ref = o.live > 2000 ? o.live : cp;
    const risk = cf.scalpSmallMode ? Math.min(Math.max(cf.scalpSmallSL, 1.5), 20) : Math.min(Math.max(a * 3, 6), 24);
    const t1 = cf.scalpSmallMode ? Math.min(Math.max(cf.scalpSmallTP, 1.5), 20) : risk * 3, t2 = cf.scalpSmallMode ? t1 + 1 : risk * 4.5;
    const bull = buys >= sells; const sl = bull ? ref - risk : ref + risk, tp1 = bull ? ref + t1 : ref - t1, tp2 = bull ? ref + t2 : ref - t2;
    const allowB = (!trendOn('s_15') || s15 !== 'BEARISH') && (!trendOn('s_5') || s5 !== 'BEARISH');
    const allowS = (!trendOn('s_15') || s15 !== 'BULLISH') && (!trendOn('s_5') || s5 !== 'BULLISH');
    const ready = (!trendOn('s_15') || s15 !== 'SYNCING') && (!trendOn('s_5') || s5 !== 'SYNCING');
    const choppy = ax !== null && adx < 18; const ext = Math.abs(cp - e21) > a * 1.5; const off = cf.scalpSessionOnly && !inKZ;
    let sig = `SCANNING (${buys}B / ${sells}S)`, dir = 'WAIT';
    if (tot === 0) sig = 'ALL RULES OFF'; else if (choppy) sig = `CHOPPY (ADX ${Math.trunc(adx)})`; else if (off) sig = `OFF-SESSION (${sess})`;
    else if ((buys >= need && buys > sells && allowB) || (sells >= need && sells > buys && allowS)) {
      const isB = buys > sells;
      if (ext) sig = 'WAIT: PRICE EXTENDED'; else if (isB && r > 70) sig = `WAIT: OVERBOUGHT (RSI ${Math.trunc(r)})`; else if (!isB && r < 30) sig = `WAIT: OVERSOLD (RSI ${Math.trunc(r)})`;
      else if (isB) { sig = `BUY SIGNAL (${buys}/${tot})`; dir = 'BUY'; } else { sig = `SELL SIGNAL (${sells}/${tot})`; dir = 'SELL'; } }
    const stamp = b[b.length - 1].t; const m = o.mem;
    const fire = dir !== 'WAIT' && ready && stamp !== m.lastBarStamp && (o.now - m.lastAlertTimestamp) >= 180 && (Math.abs(ref - m.lastAlertPrice) >= 0.8 || m.lastAlertPrice === 0) && isFresh(stamp, o.tf * 60, o.now);
    return { fire, direction: dir, entry: ref, sl, tp1, tp2, signal: sig, entryRef: ref, barStamp: stamp, reason: `Scalp ${sig} · ${sess}` };
  };

  /** Biases as the phone reads them (BTBiases.at): strings BULLISH / BEARISH / NEUTRAL / SYNCING + h4 int. closed(tf) = closed bars. */
  C.biases = function (closed) {
    const z = { h1: 'SYNCING', m30: 'SYNCING', s15: 'SYNCING', s5: 'SYNCING', h4: 0 };
    const h1 = closed(60).map((x) => x.c); if (h1.length >= 205) { const a = emaLast(h1, 50), b = emaLast(h1, 200), l = h1[h1.length - 1]; z.h1 = a > b && l > a ? 'BULLISH' : (a < b && l < a ? 'BEARISH' : 'NEUTRAL'); }
    const m30 = closed(30).map((x) => x.c); if (m30.length >= 205) z.m30 = emaLast(m30, 50) > emaLast(m30, 200) ? 'BULLISH' : 'BEARISH';
    const c15 = closed(15).map((x) => x.c); if (c15.length >= 205) { const a = emaLast(c15, 50), b = emaLast(c15, 200), l = c15[c15.length - 1]; z.s15 = a > b && l > a ? 'BULLISH' : (a < b && l < a ? 'BEARISH' : 'NEUTRAL'); }
    const c5 = closed(5).map((x) => x.c); if (c5.length >= 60) { const a = emaLast(c5, 20), b = emaLast(c5, 50), l = c5[c5.length - 1]; z.s5 = a > b && l > a ? 'BULLISH' : (a < b && l < a ? 'BEARISH' : 'NEUTRAL'); }
    const h4 = closed(240).map((x) => x.c); if (h4.length >= 120) { const a = E.ema(h4, 50), b = E.ema(h4, 200); z.h4 = a[a.length - 1] > b[b.length - 1] ? 1 : (a[a.length - 1] < b[b.length - 1] ? -1 : 0); }
    return z;
  };

  C.METHODS = [
    { id: 'normal', title: 'Normal', tag: 'N', tfs: [5, 15, 30], defTF: 15, maxAge: 900, track: 12 * 3600 },
    { id: 'bounce', title: 'Bounce', tag: 'B', tfs: [5, 15, 30], defTF: 15, maxAge: 600, track: 1800 },
    { id: 'scalp', title: 'Scalping', tag: 'S', tfs: [5], defTF: 5, maxAge: 300, track: 6 * 3600 },
  ];
  C.defaults = () => ({ flags: { h1: true, m15: true, ema20: true, ema50: true, ema200: true, vwap: true, rsi: true, macd: true, adx: true, breakout: true },
    consensusPct: 65, pullbackOnly: true, sessionOnly: true, bounceTP1: 5, bounceTP2: 6, scalpCounterTrend: false, scalpMinVotes: 6,
    scalpSmallMode: false, scalpSmallSL: 4, scalpSmallTP: 3, scalpSessionOnly: true, tpMode: 'TP1', beEnabled: true, beN: 4.5, beS: 10, beB: 3, off: [] });
  C.newState = () => ({ lock: null, mem: { lastAlertTimestamp: 0, lastAlertPrice: 0, lastBarStamp: 0 } });

  /** Releases the lock on a closed M5 bar (BTClassicRunner.onBar). */
  C.release = function (meth, st, bar, cfg) {
    const l = st.lock; if (!l) return; const rel = cfg.tpMode === 'TP2' ? l.tp2 : l.tp1; const el = bar.t + 300 - st.mem.lastAlertTimestamp;
    if (l.dir === 'BUY' ? (bar.l <= l.sl || bar.h >= rel || el > meth.maxAge) : (bar.h >= l.sl || bar.l <= rel || el > meth.maxAge)) st.lock = null;
  };
  /** One closed candle of the method's timeframe. Returns a signal {side, entry, sl, tp, reason} when it fires. */
  C.step = function (meth, st, o) {
    o.cfg.ruleOn = (id) => !(o.cfg.off || []).includes(id);
    const r = C[meth.id](Object.assign({}, o, { lock: st.lock, mem: st.mem })); if (!r || r.locked || !r.fire) return null;
    st.mem.lastBarStamp = r.barStamp; st.mem.lastAlertTimestamp = o.now; st.mem.lastAlertPrice = r.entryRef;
    st.lock = { dir: r.direction, entry: r.entry, sl: r.sl, tp1: r.tp1, tp2: r.tp2 };
    const side = r.direction === 'BUY' ? 1 : -1; const tp = o.cfg.tpMode === 'TP2' ? r.tp2 : r.tp1;
    const be = o.cfg.beEnabled ? (meth.id === 'normal' ? o.cfg.beN : (meth.id === 'bounce' ? o.cfg.beB : o.cfg.beS)) : 0;
    return { side, entry: Math.round(r.entry * 100) / 100, sl: Math.round(r.sl * 100) / 100, tp: Math.round(tp * 100) / 100, reason: r.reason, beTrigger: be };
  };
})(typeof window !== 'undefined' ? window : globalThis);
