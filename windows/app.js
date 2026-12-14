// FX Trade for Windows (stage 1). Live XM gold candles from the EA (ABARS over ntfy), the 16 methods with ON / OFF + timeframe,
// Power + Auto Trade, signed orders to the same EA, Signal log (sent / blocked + why, TP / SL result) with CSV export.
// Only ONE device should have Power ON (phone or this PC): both ON = every signal sent twice.
'use strict';
const E = window.FXE;
const $ = (s) => document.querySelector(s);
const LS = window.localStorage;
const now = () => Date.now() / 1000;
const save = (k, v) => { try { LS.setItem('fx_' + k, JSON.stringify(v)); } catch (e) {} };
const load = (k, d) => { try { const v = LS.getItem('fx_' + k); return v === null ? d : JSON.parse(v); } catch (e) { return d; } };
const uuid = () => (crypto.randomUUID ? crypto.randomUUID() : String(Date.now()) + Math.random()).toUpperCase();

// ---------- settings ----------
const CFG = window.FX_CONFIG || {};
const S = Object.assign({
  webhook: CFG.webhook || '', token: CFG.token || '', secret: CFG.secret || '',
  login: '', server: '', accountType: 'REAL', symbol: 'GOLDmicro', lot: 0.10, maxSL: 50,
  power: false, autoTrade: false, chartTF: 15,
}, load('settings', {}));
['webhook', 'token', 'secret'].forEach((k) => { if (!S[k] && CFG[k]) S[k] = CFG[k]; });
const CL = window.FXC;
const PR = window.FXP; const SX = window.FXS; const WO = window.FXW;
const ALL = E.STRATS.concat(CL.METHODS.map((c) => ({ id: c.id, title: c.title, tag: c.tag, tfs: c.tfs, variants: [], defaults: { defaultTF: c.defTF }, classic: c })))
  .concat(PR.LIST.map((p) => ({ id: p.id, title: 'Pro · ' + p.title, tag: 'X', tfs: [p.tf], variants: [], defaults: { defaultTF: p.tf }, pro: p })))
  .concat(SX.LIST.map((x) => ({ id: x.id, title: x.title, tag: x.tag, tfs: [x.tf], variants: [], defaults: { defaultTF: x.tf }, struct: x })))
  .concat(WO.LIST.map((w) => ({ id: 'm_' + w.id, title: 'Morning · ' + w.title, tag: w.tag, tfs: WO.CFG.tfs, variants: [], defaults: { defaultTF: w.tf }, morning: w })));
const M = load('methods', {});                      // id -> {on, tf, variant, maxPos}
for (const s of ALL) M[s.id] = Object.assign({ on: false, tf: s.defaults.defaultTF, variant: 0, maxPos: 1, status: '', hours: s.tag === '2' ? 1 : 0, hStart: 240, hEnd: 660 }, M[s.id] || {});
const MEM = load('mem', {});
const CS = Object.assign(CL.defaults(), { proRR: 2.0 }, load('classic', {}));            // Normal / Bounce / Scalp settings (phone defaults)
const CST = load('cst', {});                                             // their lock + memory                        // "id|tf" -> confirmation memory
let LOG = load('log', []);                          // signal log
const st = { series: {}, recvAt: {}, bid: 0, bidAt: 0, cursor: load('cursor', ''), lastReq: {}, lastAnyReq: 0, reqDay: 0, reqToday: 0,
  lastPoll: 0, lastEA: 0, lastOrderAt: 0, sending: false, events: load('events', []) };
const saveAll = () => { save('classic', CS); save('cst', CST); save('settings', S); save('methods', M); save('mem', MEM); save('log', LOG.slice(-3000)); save('cursor', st.cursor); save('events', st.events.slice(-100)); };
function event(text) { st.events.push({ t: now(), text }); if (st.events.length > 100) st.events.shift(); renderEvents(); }

// ---------- ntfy ----------
function authHeaders(h = {}) { if (S.token.trim()) h.Authorization = 'Bearer ' + S.token.trim(); return h; }
async function poll() {
  if (!S.webhook) return;
  const since = st.cursor || '12h';
  let text;
  try {
    const r = await fetch(S.webhook.replace(/\/$/, '') + '/json?poll=1&since=' + encodeURIComponent(since), { headers: authHeaders(), cache: 'no-store' });
    if (r.status === 429) { event('ntfy rate limit (429): waiting'); st.lastPoll = now() + 60; return; }
    if (!r.ok) { event('ntfy answered HTTP ' + r.status); return; }
    text = await r.text();
  } catch (e) { setStatus('Cannot reach ntfy (' + e.message + ')'); return; }
  st.lastPoll = now();
  for (const line of text.split('\n')) {
    if (!line.trim()) continue;
    let obj; try { obj = JSON.parse(line); } catch (e) { continue; }
    if (obj.event !== 'message') continue;
    if (obj.id) st.cursor = obj.id;
    let m; try { m = JSON.parse(obj.message); } catch (e) { continue; }
    if (!m || m.source !== 'MT5') continue;
    st.lastEA = Math.max(st.lastEA, obj.time || 0);
    if (m.type === 'ABARS') ingestABARS(m);
    else if (m.type === 'BTHIST') ingestBTHIST(m);
    else if (m.type === 'TRADEHIST') ingestTradeHist(m);
    else if (m.type === 'ACK' && m.status === 'FILL') { if ((obj.time || 0) > now() - 3600) event(`EA FILL: ${m.detail || ''} (tag ${m.tag || '-'})`); }
    else if (m.status === 'REJECT') { if ((obj.time || 0) > now() - 3600) { event('EA REFUSED: ' + (m.detail || '')); markReject(m.detail || ''); } }
  }
  save('cursor', st.cursor);
}
function ingestABARS(m) {
  const t = Math.min(+m.t || 0, now()); const inc = (+m.inc || 0) === 1;
  for (const item of m.s || []) {
    const d = E.decodeSeries(item); if (!d || !E.TIMEFRAMES.includes(d.tf)) continue;
    const cur = st.series[d.tf] || [];
    if (inc) {
      if (cur.length < 60 || t < (st.recvAt[d.tf] || 0)) continue;
      const have = new Set(cur.slice(-12).map((b) => b.t));
      if (!d.bars.slice(0, -1).some((b) => have.has(b.t))) continue;
      const first = d.bars[0].t;
      st.series[d.tf] = cur.filter((b) => b.t < first).concat(d.bars).slice(-400);
      st.recvAt[d.tf] = t;
    } else if (t >= (st.recvAt[d.tf] || 0)) { st.series[d.tf] = d.bars; st.recvAt[d.tf] = t; }
  }
  if ((+m.bid || 0) > 0 && t >= st.bidAt) { st.bid = +m.bid; st.bidAt = t; }
}
// ---------- Trade History (EA TRADEHIST, same rows as the phone; merged by MT5 position id) ----------
let TRADES = load('trades', []); let lastTHReq = load('th_req', 0);
const tagName = (tag, magic) => tag === '' ? (+magic === 0 ? 'MANUAL' : 'EA (no tag)') : tag === 'MANUAL' ? 'MANUAL' : tag === 'A' ? 'EA WATCHER' : tag === 'R' ? 'GOLD R' :
  ({ N: 'NORMAL', S: 'SCALP', B: 'BOUNCE', L: 'LAYERS', F: 'FAST LAYERS', P: 'LEVEL SCALPER', X: 'PRO', H: 'BREAKOUT', E: 'SMALL TREND', G: 'LEVEL BOUNCE' }[tag] ||
   ((ALL.find((x) => x.tag === tag) || {}).title || tag).toUpperCase());
function ingestTradeHist(m) {
  const cur = m.cur || 'USD'; const byId = new Map(TRADES.map((t) => [t.id, t])); let added = 0;
  for (const row of String(m.rows || '').split(';')) { const f = row.split(','); if (f.length < 18 || !(+f[0] > 0)) continue;
    const d = (i) => +f[i] || 0; const o = (i) => i < f.length && f[i] !== '' ? +f[i] : null;
    const t = { id: f[0], tag: f[1], symbol: f[2], side: f[3], lot: d(4), openUtc: d(5), openPx: d(6), closeUtc: d(7), closePx: d(8), sl0: d(9), tp0: d(10), slEnd: d(11), tpEnd: d(12),
      profit: d(13), swap: d(14), commission: d(15), reason: f[16], magic: f[17], maxUp: o(18), maxDown: o(19), currency: cur };
    const old = byId.get(t.id); if (!old) added++; if (t.maxUp === null && old) { t.maxUp = old.maxUp; t.maxDown = old.maxDown; } byId.set(t.id, t); }
  TRADES = [...byId.values()].sort((a, b) => a.closeUtc - b.closeUtc); save('trades', TRADES); if (added) event(`Trade history: ${added} new closed trades`); renderTrades();
}
async function requestTrades(from, manual) {
  if (!S.webhook) return; if (!manual && now() - lastTHReq < 1800) return;
  lastTHReq = now(); save('th_req', lastTHReq);
  try { await fetch(S.webhook, { method: 'POST', headers: authHeaders({ 'Content-Type': 'application/json', Priority: 'min', Firebase: 'no' }),
    body: JSON.stringify({ action: 'TRADEHIST', source: 'APP', from: Math.floor(Math.max(0, from)), ts: Math.floor(now()) }) }); if (manual) event('Asked the EA for closed trades'); }
  catch (e) { event('Trade history request failed: ' + e.message); }
}
function tradesCSV() {
  const q = (v) => /[",]/.test(String(v)) ? '"' + String(v).replace(/"/g, '""') + '"' : String(v); const n = (v, dp = 2) => (+v).toFixed(dp);
  const dub = (t) => t > 0 ? new Date(t * 1000).toLocaleString('sv-SE', { timeZone: 'Asia/Dubai' }) : '';
  const out = ['Position,Strategy tag,Strategy,Symbol,Side,Lot,Open time (Dubai),Open price,Close time (Dubai),Close price,Minutes open,Initial SL,Initial TP,SL at close,TP at close,Closed by,Price move $,Profit,Swap,Commission,Net,Result,Best move $,Worst move $,Open hour (Dubai),Weekday,Currency'];
  for (const t of TRADES) { const net = t.profit + t.swap + t.commission; const mv = t.openPx > 0 ? (t.side === 'BUY' ? t.closePx - t.openPx : t.openPx - t.closePx) : 0;
    out.push([t.id, t.tag, q(tagName(t.tag, t.magic)), t.symbol, t.side, n(t.lot), dub(t.openUtc), n(t.openPx, 3), dub(t.closeUtc), n(t.closePx, 3), n(t.openUtc > 0 ? (t.closeUtc - t.openUtc) / 60 : 0, 1),
      t.sl0 > 0 ? n(t.sl0, 3) : '', t.tp0 > 0 ? n(t.tp0, 3) : '', t.slEnd > 0 ? n(t.slEnd, 3) : '', t.tpEnd > 0 ? n(t.tpEnd, 3) : '', t.reason, n(mv), n(t.profit), n(t.swap), n(t.commission), n(net),
      net > 0 ? 'WIN' : (net < 0 ? 'LOSS' : 'FLAT'), t.maxUp !== null ? n(t.maxUp) : '', t.maxDown !== null ? n(t.maxDown) : '', dub(t.openUtc).slice(11, 13),
      t.openUtc > 0 ? new Date(t.openUtc * 1000).toLocaleDateString('en-US', { timeZone: 'Asia/Dubai', weekday: 'short' }) : '', t.currency].join(',')); }
  return out.join('\n') + '\n';
}
function renderTrades() {
  const box = $('#tradeList'); if (!box) return;
  const w = TRADES.filter((t) => t.profit + t.swap + t.commission > 0).length; const net = TRADES.reduce((a, t) => a + t.profit + t.swap + t.commission, 0);
  $('#tradeSum').innerHTML = `<span>${TRADES.length} trades</span><span class="pos">${w} wins</span><span>${TRADES.length ? Math.round(w * 100 / TRADES.length) : 0}% win</span><span class="${net >= 0 ? 'pos' : 'neg'}">Net ${money(net)}</span>`;
  box.innerHTML = TRADES.slice(-100).reverse().map((t) => { const net = t.profit + t.swap + t.commission;
    return resRow(t.reason === 'TP' ? 'TP' : t.reason === 'SL' ? 'SL' : 'Expired ' + t.reason, `<b>${tagName(t.tag, t.magic)}</b> <span class="${t.side === 'BUY' ? 'buy' : 'sell'}">${t.side}</span> <span class="mut">${(+t.lot).toFixed(2)} lot</span>`,
      `${t.openPx} → ${t.closePx}`, money(net), net >= 0 ? 'pos' : 'neg', fmtT(t.closeUtc)); }).join('') || '<div class="mut">No trades yet. Tap "Get past trades".</div>';
}

// ---------- daily learning upload (same files as the phone's 4.8.0 card, as windows_*.csv) ----------
async function learningUpload(manual) {
  if (!S.ghToken || (!manual && (!S.luOn || now() - (S.luLast || 0) < 6 * 3600))) return;
  const repo = S.ghRepo || 'ramshiiksd-wq/FX-Trade-Pro';
  const files = [['learning-data/windows_signals.csv', signalsCSV()], ['learning-data/windows_trades.csv', tradesCSV()], ['learning-data/windows_analyze_results.csv', window.FXA.csv()]];
  let ok = 0, err = '';
  for (const [path, text] of files) {
    const url = `https://api.github.com/repos/${repo}/contents/${path}`; const h = { Authorization: 'Bearer ' + S.ghToken, Accept: 'application/vnd.github+json' };
    try { let sha; const g = await fetch(url, { headers: h }); if (g.ok) sha = (await g.json()).sha;
      const body = { message: 'learning data (Windows) ' + fmtT(now()), content: btoa(unescape(encodeURIComponent(text))), branch: 'main' }; if (sha) body.sha = sha;
      const r = await fetch(url, { method: 'PUT', headers: Object.assign({ 'Content-Type': 'application/json' }, h), body: JSON.stringify(body) });
      if (r.ok) ok++; else err = r.status === 401 ? 'token wrong or expired' : 'GitHub ' + r.status; } catch (e) { err = e.message; } }
  S.luStatus = ok === files.length ? 'Uploaded ' + fmtT(now()) : `Upload failed (${ok}/${files.length}): ${err}`; if (ok === files.length) S.luLast = now(); saveAll();
  const e = $('#luStatus'); if (e) e.textContent = S.luStatus;
}

// ---------- backtest history + gate ----------
const B = window.FXB;
let BTX = load('bt_extra', []);              // M5 rows newer than the bundled seed: [t, o, h, l, c, v, sp]
let BTRES = load('bt_res', null);
let btDirty = false, btRunning = false, lastHistReq = load('bt_histreq', 0);
function ingestBTHIST(m) {
  const rows = B.decodeBTHIST(m); if (!rows || !rows.length) return;
  const have = new Map(BTX.map((r) => [r[0], r])); for (const r of rows) have.set(r[0], r);
  BTX = [...have.values()].sort((a, b) => a[0] - b[0]).slice(-40000); btDirty = true;
}
function histEnd() { const ext = BTX.length ? BTX[BTX.length - 1][0] : 0; return Math.max(ext, B.h ? B.h.t[B.h.n - 1] : 0); }
async function requestHistory() {               // asks the EA for the M5 bars after the newest one held (read-only, like the phone)
  if (!S.webhook || now() - lastHistReq < 6 * 3600) return;
  const end = histEnd(); if (!end || now() - end < 3 * 3600) return;
  lastHistReq = now(); save('bt_histreq', lastHistReq);
  try { await fetch(S.webhook, { method: 'POST', headers: authHeaders({ 'Content-Type': 'application/json', Priority: 'min', Firebase: 'no' }),
    body: JSON.stringify({ action: 'BTHIST', source: 'APP', from: Math.floor(end + 300), ts: Math.floor(now()) }) }); event('Asked the EA for M5 history since ' + fmtT(end)); }
  catch (e) { event('History request failed: ' + e.message); }
}
async function runBacktest(manual) {
  if (btRunning) return; btRunning = true;
  try {
    if (btDirty || !B.h) { B.build(window.FX_SEED, BTX); btDirty = false; save('bt_extra', BTX); }
    const r = await B.runAll((id) => M[id].variant, 365, (f) => { const e = $('#btProg'); if (e) e.textContent = 'Running… ' + Math.round(f * 100) + '%'; }, { classic: CS, pro: CS, struct: true, morning: true });
    if (r) { BTRES = r; save('bt_res', BTRES); event(`Backtest done: history to ${fmtT(r.dataEnd)}`); }
  } catch (e) { event('Backtest error: ' + e.message); }
  btRunning = false; renderBacktest();
}
const gateOn = (id) => S.gateOff ? !S.gateOff.includes(id) : true;
function gateBlock(id, tf) {
  if (!gateOn(id) || (window.FXA && window.FXA.isOwned(id))) return '';
  const v = B.verdict(BTRES, id, tf, S.gatePeriod || 365, now()); return v.ok ? '' : v.why;
}

// Ask the EA for closed bars (same rules as the phone: refresh per timeframe, max 60 requests a day). Skipped when fresh bars
// already arrive (e.g. the phone asked), so both devices together do not use more of the EA's budget.
async function requestBars() {
  if (!S.webhook) return;   // read-only request: also with Power OFF, so the charts / Analyze fill on this PC
  const t = now(); if (t - st.lastAnyReq < 120) return;
  const day = Math.floor(t / 86400); if (day !== st.reqDay) { st.reqDay = day; st.reqToday = 0; }
  if (st.reqToday >= 60) return;
  const wantTF = new Set([S.chartTF, 15, 60, ...ALL.filter((s) => M[s.id].on).map((s) => M[s.id].tf)]);
  let mask = 0;
  E.TIMEFRAMES.forEach((tf, i) => {
    const have = (st.series[tf] || []).length >= 60; const age = t - (st.recvAt[tf] || 0); const since = t - (st.lastReq[tf] || 0);
    const refresh = Math.max(tf * 60, 600); const maxAge = Math.max(tf * 60 * 3, 7200);
    const wanted = wantTF.has(tf) || (A.ap.on && tf === aTF) || age >= maxAge * 0.6;
    const due = have ? (!E.marketClosed(t) && wanted && age >= refresh && since >= refresh) : since >= 600;
    if (due) mask |= (1 << i);
  });
  if (!mask) return;
  st.lastAnyReq = t; st.reqToday++;
  E.TIMEFRAMES.forEach((tf, i) => { if (mask & (1 << i)) st.lastReq[tf] = t; });
  try {
    await fetch(S.webhook, { method: 'POST', headers: authHeaders({ 'Content-Type': 'application/json', Priority: 'min', Firebase: 'no' }),
      body: JSON.stringify({ action: 'ANALYZE', source: 'APP', mask, ts: Math.floor(t) }) });
  } catch (e) { event('Bars request failed: ' + e.message); }
}

// ---------- methods ----------
/** 1H / 30M trend biases from the EA's closed candles at time T (for Breakout's trend filter). */
function liveCtx(T) {
  const closed = (tf, T2) => (st.series[tf] || []).filter((b) => b.t + tf * 60 <= T2 + 0.5);
  const x = E.biases(closed(60, T).map((b) => b.c), closed(30, T).map((b) => b.c)); x.closed = closed; return x;
}
/** Trading hours of a method (Dubai minutes). 0 = all day, 1 = 04:00-11:00, 2 = custom (over midnight allowed). */
function hoursOK(m, t) {
  if (!m.hours) return true;
  const s0 = m.hours === 1 ? 240 : m.hStart, e0 = m.hours === 1 ? 660 : m.hEnd;
  const mins = Math.floor(((((t + 4 * 3600) % 86400) + 86400) % 86400) / 60);
  return s0 <= e0 ? (mins >= s0 && mins < e0) : (mins >= s0 || mins < e0);
}
const hm = (v) => String(Math.floor(v / 60)).padStart(2, '0') + ':' + String(v % 60).padStart(2, '0');
function runMethods() {
  for (const s of E.STRATS) {
    const m = M[s.id]; if (!m.on) continue;
    const bars = st.series[m.tf] || [];
    const fresh = now() - (st.recvAt[m.tf] || 0) < Math.max(m.tf * 60 * 3, 7200);
    if (bars.length < 60 || !fresh) { m.status = 'waiting for ' + E.tfLabel(m.tf) + ' bars'; continue; }
    const key = s.id + '|' + m.tf + '|' + m.variant;
    const mem = MEM[key] || (MEM[key] = E.newMemory());
    const p = E.liveParams(s.id, m.variant);
    // step every closed candle not yet stepped (normally just the newest one)
    if (!mem.processed) mem.processed = bars[bars.length - 2].t;      // first start: only candles that close from now on
    const startIdx = bars.findIndex((b) => b.t > mem.processed);
    for (let k = startIdx < 0 ? bars.length : Math.max(startIdx, bars.length - 3); k < bars.length; k++) {
      const win = bars.slice(Math.max(0, k - 299), k + 1);
      const sig = E.confirm(s.id, win, m.tf, p, mem, liveCtx(win[win.length - 1].t + m.tf * 60));
      const isNewest = k === bars.length - 1;
      if (sig) onSignal(s, m, sig, win[win.length - 1], isNewest);
    }
    if (mem.setup) {
      const r = E.resolveSetup(mem.setup, bars);
      m.status = r.status === 'active' ? `${r.side > 0 ? 'BUY' : 'SELL'} active · entry ${r.entry} SL ${r.sl} TP ${r.tp}` : 'last: ' + r.status;
    } else m.status = 'watching';
  }
  runClassic();
  runPro();
  runStruct();
  runMorning();
  updateResults();
}
/** M5 candles for the Pro setups: the stored M5 history (seed + EA BTHIST) followed by the EA's live 5M candles, last 1499. */
function m5Long() {
  const live = st.series[5] || []; if (!B.h || !live.length) return live;
  const first = live[0].t; const h = B.h; const out = [];
  let k = h.n - 1; while (k >= 0 && h.t[k] >= first) k--;
  for (let i = Math.max(0, k - 1500); i <= k; i++) out.push({ t: h.t[i], o: h.o[i], h: h.h[i], l: h.l[i], c: h.c[i], v: h.v[i] });
  return out.concat(live).slice(-1499);
}
/** Closed 15M / 1H candles for the structure methods: the stored M5 history aggregated, then the EA's own candles (StructEngine.merge). */
let structBase = null, structBaseN = -1;
function structSeries() {
  if (B.h && B.h.n !== structBaseN) { const m5 = []; for (let i = 0; i < B.h.n; i++) m5.push({ t: B.h.t[i], o: B.h.o[i], h: B.h.h[i], l: B.h.l[i], c: B.h.c[i], v: B.h.v[i] });
    structBase = { 15: SX.resample(m5, 900), 60: SX.resample(m5, 3600) }; structBaseN = B.h.n; }
  const out = {}; const t = now();
  for (const tf of [15, 60]) { const recent = (st.series[tf] || []).filter((x) => x.t + tf * 60 <= t + 5); const base = structBase ? structBase[tf].slice(0, -1) : [];
    const m = SX.merge(base, recent); if (m) out[tf] = m; }
  return out;
}
async function closeTag(tag, side) {   // signed CLOSE_TAG (bridge v3.44): closes this strategy's open trade in MT5
  const id = uuid(), ts = Math.floor(now()); const sideL = side > 0 ? 'BUY' : 'SELL';
  const body = { id, login: S.login, server: S.server, action: 'CLOSE_TAG', side: sideL, symbol: S.symbol, accountType: S.accountType, tag, ts };
  if (S.secret.trim()) body.sig = await E.hmacHex(S.secret.trim(), [id, 'CLOSE_TAG', sideL, S.symbol, S.accountType, String(ts)].join('|'));
  try { const r = await fetch(S.webhook, { method: 'POST', headers: authHeaders({ 'Content-Type': 'application/json', Title: 'XAU Gold Pro Strategy Exit', Priority: 'high' }), body: JSON.stringify(body) }); return r.ok; }
  catch (e) { return false; }
}
let structBusy = false;
async function runStruct() {
  const on = ALL.filter((x) => x.struct && M[x.id].on); if (!on.length || structBusy) return; structBusy = true;
  try {
    const inputs = SX.inputs(structSeries()); const T = now(); const STS = CST.__struct || (CST.__struct = {});
    for (const s of on) {
      const x = s.struct; const m = M[x.id]; const inp = inputs[x.id]; const ss = STS[x.tag] || (STS[x.tag] = { sent: '', closed: '', alerted: '', closeFirst: 0, closeLast: 0 });
      if (!inp) { m.status = 'waiting for enough 15M / 1H candles (history + EA)'; continue; }
      const r = SX.run(x, inp.bars, inp.d1, { spread: () => 0, slip: 0 }, true); const last = inp.bars[inp.bars.length - 1]; const sec = x.tf * 60;
      // 1) dynamic exit of the position this PC opened (flip / structure break): CLOSE_TAG, retried once a minute for up to 1 h
      if (x.exit !== null && !(x.exit && x.exit.fixedR) && ss.sent && ss.closed !== ss.sent && S.power) {
        const [so, sd] = ss.sent.split('|').map(Number); let why = null;
        if (r.open && Math.abs(r.open.signalOpen - so) < 1 && r.open.side === sd) { if (r.pendingExit) why = r.pendingExitWhy; }
        else { const t = [...r.trades].reverse().find((q) => Math.abs(q.signalOpen - so) < 1 && q.side === sd); if (t && t.reason === 'SIG') why = t.why + ' (late)'; }
        if (why && T - ss.closeLast >= 60) {
          if (!ss.closeFirst) ss.closeFirst = T; ss.closeLast = T; const ok = await closeTag(x.tag, sd);
          if (ok || T - ss.closeFirst >= 3600) { ss.closed = ss.sent; ss.closeFirst = 0; }
          event(`${x.title} EXIT ${sd > 0 ? 'BUY' : 'SELL'} · ${why} · CLOSE_TAG ${ok ? 'sent' : 'failed (retry in 1 min)'}`);
        }
      }
      // 2) new entry on the last closed candle
      if (r.pendingEntry) {
        const sg = r.pendingEntry; const key = `${last.t}|${sg.side}`;
        if (ss.sent !== key && ss.alerted !== key && T - (last.t + sec) <= 2400) {
          ss.alerted = key; const live = st.bid; const sl = sg.sl !== null ? sg.sl : sg.safetySL; const risk = Math.abs(sg.ref - sl);
          if (!(live > 0)) { m.status = 'no XM price yet'; continue; }
          if (!(sg.side * (live - sl) > 0 && Math.abs(live - sg.ref) <= Math.max(risk, 6))) { m.status = `skipped: price ${live.toFixed(2)} too far from the signal close ${sg.ref.toFixed(2)}`; continue; }
          const slR = Math.round(sl * 100) / 100; let tp = x.exit && x.exit.fixedR ? sg.ref + sg.side * x.exit.fixedR * risk : SX.orderTP(sg.side, live, slR, x); tp = Math.round(tp * 100) / 100;
          if (!(sg.side * (tp - live) > 0)) { m.status = 'skipped: price already beyond the target'; continue; }
          const ok = await onSignal(s, m, { side: sg.side, entry: Math.round(live * 100) / 100, sl: slR, tp, reason: sg.reason }, last, true, 2400);
          if (ok) { ss.sent = key; ss.closed = ''; }
          m.status = `${sg.side > 0 ? 'BUY' : 'SELL'} signal · ${ok ? 'sent' : 'not sent (see Signal log)'}`; continue;
        }
      }
      m.status = r.open ? `in a ${r.open.side > 0 ? 'BUY' : 'SELL'} since ${E.dubaiHM(r.open.signalOpen + sec)}${r.pendingExit ? ' · exit at the next open' : ''}` : `watching ${E.tfLabel(x.tf)} · last candle ${E.dubaiHM(last.t + sec)}`;
    }
  } finally { structBusy = false; }
}
// Morning setups J K Q: ON = "Allow trades" (OFF by default = watch only, the status still shows the signal). No TP (far backstop 10 x stop);
// the time exit is a signed CLOSE_TAG at the setup's exit time, retried once a minute for up to 1 hour.
let morningBusy = false;
async function runMorning() {
  if (morningBusy) return; morningBusy = true;
  try {
    const T = now(); const MS = CST.__morning || (CST.__morning = {});
    for (const s of ALL.filter((x) => x.morning)) {            // 1) time exits of positions this PC opened
      const p = MS[s.tag]; if (!p || !p.pos || p.pos.closed || T < p.pos.exitTime) continue;
      if (p.try && T - p.try.last < 60) continue; const first = p.try ? p.try.first : T; p.try = { first, last: T };
      const ok = await closeTag(s.tag, p.pos.side);
      if (ok || T - first >= 3600) { p.pos.closed = true; p.try = null; }
      event(`${s.title} time exit · CLOSE_TAG ${ok ? 'sent' : (T - first >= 3600 ? 'GAVE UP after 1 h: close it in MT5 yourself' : 'failed, retry in 1 min')}`);
    }
    const m5 = (st.series[5] || []).filter((x) => x.t + 300 <= T + 5); const h1all = (structSeries()[60]) || (st.series[60] || []);
    const h1 = h1all.filter((x) => x.t + 3600 <= T + 5);
    for (const s of ALL.filter((x) => x.morning)) {
      const m = M[s.id]; const w = s.morning;
      if (m5.length <= 40 || h1.length <= 20) { m.status = 'waiting for XM M5 / H1 candles'; continue; }
      const r = WO.run(w.id, m.tf, m5, h1); let sig = null;
      if (r.pending) sig = { side: r.pending.side, ref: r.pending.ref, sl: r.pending.sl, so: r.pending.signalOpen, endT: r.pending.endTime, note: r.pending.note };
      else if (r.open) sig = { side: r.open.side, ref: r.open.entry, sl: r.open.sl, so: r.open.signalOpen, endT: r.open.endTime, note: r.open.note };
      if (!sig) { m.status = r.watching; continue; }
      const key = `${w.id}|${m.tf}|${sig.so}|${sig.side}`; const p = MS[s.tag] || (MS[s.tag] = {});
      const at = sig.so + m.tf * 60;
      if (p.sent === key || p.alerted === key || T - at > 900 || T >= sig.endT) { m.status = r.watching; continue; }
      p.alerted = key;
      const dir = sig.side > 0 ? 'BUY' : 'SELL';
      if (!m.on) { m.status = `WATCH ONLY: ${dir} signal (${sig.note}) · switch ON to allow trades`; logSignal({ id: uuid(), t: at, method: s.title, tag: s.tag, tf: E.tfLabel(m.tf), side: dir, entry: sig.ref, sl: sig.sl,
        tp: Math.round((sig.ref + sig.side * 2 * Math.abs(sig.ref - sig.sl)) * 100) / 100, reason: sig.note, status: 'BLOCKED', why: "WATCH ONLY (Allow trades is OFF)", result: 'OPEN', mid: s.id, tfMin: m.tf }); continue; }
      const live = st.bid; const risk = Math.abs(sig.ref - sig.sl);
      if (!(live > 0) || !(sig.side * (live - sig.sl) > 0 && Math.abs(live - sig.ref) <= Math.max(risk, 6))) { m.status = `skipped: price ${live.toFixed(2)} too far from the signal price ${sig.ref.toFixed(2)}`; continue; }
      const slR = Math.round(sig.sl * 100) / 100; const tp = Math.round((live + sig.side * WO.CFG.backstopR * Math.abs(live - slR)) * 100) / 100;
      const ok = await onSignal(s, m, { side: sig.side, entry: Math.round(live * 100) / 100, sl: slR, tp, reason: sig.note + ' · time exit' }, { t: sig.so }, true, 900);
      if (ok) { p.sent = key; p.pos = { side: sig.side, exitTime: sig.endT, closed: false }; p.try = null; }
      m.status = `${dir} · ${ok ? 'sent, time exit ' + E.dubaiHM(sig.endT) : 'not sent (see Signal log)'}`;
    }
  } finally { morningBusy = false; }
}
function runPro() {
  const on = ALL.filter((x) => x.pro && M[x.id].on); if (!on.length) return;
  const live5 = st.series[5] || []; if (!live5.length) { on.forEach((x) => { M[x.id].status = 'waiting for 5M bars'; }); return; }
  const last = live5[live5.length - 1]; const T = last.t + 300;
  const prs = CST.__pro || (CST.__pro = { stamp: last.t - 300, st: {} }); if (last.t <= prs.stamp) return; prs.stamp = last.t;
  const m5 = m5Long(); const mk = PR.market(m5);
  const h4 = CL.biases((tf) => (st.series[tf] || []).filter((x) => x.t + tf * 60 <= T + 0.5)).h4;
  for (const s of on) {
    const ps = prs.st[s.id] || (prs.st[s.id] = { fired: [] });
    const r = PR.step(s.id, ps, mk, st.bid, h4, CS.proRR || 2, now());
    M[s.id].status = r && r.skip ? r.skip : (m5.length < 130 ? `syncing M5 history ${m5.length}/130` : 'no setup · checked ' + E.dubaiHM(T));
    if (r && !r.skip) onSignal(s, M[s.id], { side: r.side, entry: Math.round(r.entry * 100) / 100, sl: r.sl, tp: r.tp, reason: r.reason }, last, true);
  }
}
function runClassic() {
  for (const s of ALL.filter((x) => x.classic)) {
    const m = M[s.id]; if (!m.on) continue;
    const bars = st.series[m.tf] || []; const fresh = now() - (st.recvAt[m.tf] || 0) < Math.max(m.tf * 60 * 3, 7200);
    if (bars.length < 60 || !fresh) { m.status = 'waiting for ' + E.tfLabel(m.tf) + ' bars'; continue; }
    const cs = CST[s.id] || (CST[s.id] = Object.assign(CL.newState(), { proc: bars[bars.length - 2].t, rel: 0 }));
    for (const b5 of (st.series[5] || []).filter((x) => x.t > cs.rel)) { CL.release(s.classic, cs, b5, CS); cs.rel = b5.t; }
    const last = bars[bars.length - 1]; if (last.t <= cs.proc) continue; cs.proc = last.t;
    const T = last.t + m.tf * 60;
    const closedAt = (tf) => (st.series[tf] || []).filter((x) => x.t + tf * 60 <= T + 0.5);
    const sig = CL.step(s.classic, cs, { closed: bars.slice(-319), live: st.bid, tf: m.tf, now: now(), cfg: CS, bias: CL.biases(closedAt) });
    m.status = cs.lock ? `${cs.lock.dir} locked · entry ${cs.lock.entry.toFixed(2)}` : 'scanning · ' + E.tfLabel(m.tf) + ' closed ' + E.dubaiHM(T);
    if (sig) onSignal(s, m, { side: sig.side, entry: sig.entry, sl: sig.sl, tp: sig.tp, reason: sig.reason }, last, true);
  }
}
function logSignal(rec) { LOG.push(rec); if (LOG.length > 3000) LOG = LOG.slice(-3000); renderLog(); }
async function onSignal(s, m, sig, bar, isNewest, maxLate) {
  const rec = { id: uuid(), t: bar.t + m.tf * 60, method: s.title, tag: s.tag, tf: E.tfLabel(m.tf), side: sig.side > 0 ? 'BUY' : 'SELL',
    entry: sig.entry, sl: sig.sl, tp: sig.tp, reason: sig.reason, status: '', why: '', result: 'OPEN', mid: s.id, tfMin: m.tf, key: s.id + '|' + m.tf + '|' + m.variant, signalOpen: bar.t, maxLate: maxLate || 900 };
  const block = orderBlock(rec, isNewest);
  if (block) { rec.status = 'BLOCKED'; rec.why = block; logSignal(rec); return false; }
  rec.status = 'SENDING'; logSignal(rec);
  const ok = await sendOrder(rec, s, m);
  rec.status = ok.ok ? 'SENT' : 'BLOCKED'; rec.why = ok.why; renderLog(); saveAll(); return ok.ok;
}
function orderBlock(rec, isNewest) {
  if (!isNewest) return 'old candle (app was closed)';
  if (now() - rec.t > (rec.maxLate || 900)) return `signal older than ${Math.round((rec.maxLate || 900) / 60)} min`;
  if (!S.power) return 'Power is OFF (view only)';
  if (!S.autoTrade) return 'Auto Trade is OFF';
  if (window.FXA.analyzeOnly() && !window.FXA.isOwned(rec.mid)) return 'Analyze only: only Auto Pick methods trade';
  if (!S.webhook) return 'no ntfy webhook set';
  const isBuy = rec.side === 'BUY';
  if (!(isBuy ? rec.sl < rec.entry && rec.tp > rec.entry : rec.sl > rec.entry && rec.tp < rec.entry)) return 'invalid SL / TP';
  if (Math.abs(rec.entry - rec.sl) < 1 || Math.abs(rec.tp - rec.entry) < 1) return 'stop or target closer than $1';
  { const m = M[rec.mid]; if (m && !hoursOK(m, now())) return `outside its trading hours ${m.hours === 1 ? '04:00-11:00' : hm(m.hStart) + '-' + hm(m.hEnd)} Dubai`; }
  { const g = gateBlock(rec.mid, rec.tfMin); if (g) return g; }
  if (S.maxSL > 0 && Math.abs(rec.entry - rec.sl) > S.maxSL + 0.0001) return `SL $${Math.abs(rec.entry - rec.sl).toFixed(2)} > Max SL $${S.maxSL}`;
  if (!(S.lot >= 0.01)) return 'lot not set';
  if (S.accountType === 'REAL' && !S.secret.trim()) return 'webhook secret empty (needed for REAL)';
  return '';
}
async function sendOrder(rec, s, m) {
  while (st.sending || now() - st.lastOrderAt < 5) await new Promise((r) => setTimeout(r, 500));
  st.sending = true; st.lastOrderAt = now();
  try {
    const p = s.classic ? {} : E.liveParams(s.id, m.variant);
    const body = await E.orderBody({ id: uuid(), login: S.login, server: S.server, timeframe: m.tf + 'M', side: rec.side, symbol: S.symbol,
      volume: Math.round(S.lot * 100) / 100, entry: rec.entry, sl: rec.sl, tp: rec.tp, accountType: S.accountType, tag: s.tag,
      maxPositions: m.maxPos || 1, secret: S.secret, ts: Math.floor(now()) });
    if (s.id.startsWith('ns_') && !['ns_volume', 'ns_momentum', 'ns_breakout', 'ns_ema9'].includes(s.id)) body.beR = p.beR || 0;
    const r = await fetch(S.webhook, { method: 'POST', headers: authHeaders({ 'Content-Type': 'application/json', Title: `XAU Gold Pro Order (${m.tf}M)`, Priority: 'high' }),
      body: JSON.stringify(body) });
    if (r.ok) { event(`${rec.side} ${s.title} ${E.tfLabel(m.tf)} sent to the EA (entry ${rec.entry}, SL ${rec.sl}, TP ${rec.tp})`); return { ok: true, why: 'order sent to MT5' }; }
    return { ok: false, why: 'ntfy answered HTTP ' + r.status };
  } catch (e) { return { ok: false, why: 'not delivered: ' + e.message }; }
  finally { st.sending = false; }
}
function markReject(detail) {
  const r = [...LOG].reverse().find((x) => x.status === 'SENT' && now() - x.t < 600);
  if (r) { r.status = 'EA REJECT'; r.why = detail; renderLog(); }
}
function updateResults() {          // TP / SL / expired from the same candles (setup memory)
  let changed = false;
  for (const r of LOG) {
    if (r.result !== 'OPEN') continue;
    const tf = { '5M': 5, '15M': 15, '30M': 30, '1H': 60, '4H': 240 }[r.tf];
    const bars = st.series[5] && st.series[5].length ? st.series[5] : (st.series[tf] || []);
    const res = E.resolveSetup({ side: r.side === 'BUY' ? 1 : -1, entry: r.entry, sl: r.sl, tp: r.tp, signalOpen: r.t - 1, barSec: bars === st.series[5] ? 300 : tf * 60,
      expiresAt: r.t + 24 * 3600, status: 'active' }, bars);
    if (res.status !== 'active') { r.result = res.status === 'TP hit' ? 'TP' : res.status === 'SL hit' ? 'SL' : 'Expired'; r.ended = res.endedAt; changed = true; }
  }
  if (changed) renderLog();
}

// ---------- UI (same layout as the iPhone app: 7 tabs in a floating pill bar) ----------
const A = window.FXA;
A.variant = (id) => M[id].variant;
A.ctx = (T) => liveCtx(T);
let chart, candles, lines = [], achart, acandles, alines = [], aTF = load('aTF', 15), activeSetups = [];
const fmtT = (t) => new Date(t * 1000).toLocaleString('en-GB', { timeZone: 'Asia/Dubai', day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' });
const money = (v) => (v < 0 ? '−$' : '+$') + Math.abs(v).toFixed(2);
function setStatus(t) { const e = $('#status'); if (e) e.textContent = t; }
function mkChart(el) {
  const LWC = window.LightweightCharts;
  const c = LWC.createChart(el, { layout: { background: { color: 'transparent' }, textColor: '#c9d1e3', attributionLogo: true },
    grid: { vertLines: { color: 'rgba(255,255,255,.06)' }, horzLines: { color: 'rgba(255,255,255,.06)' } },
    timeScale: { timeVisible: true, secondsVisible: false, borderColor: 'rgba(255,255,255,.1)' }, rightPriceScale: { borderColor: 'rgba(255,255,255,.1)' }, autoSize: true });
  const s = c.addSeries(LWC.CandlestickSeries, { upColor: '#2ee6a6', downColor: '#ff5c73', wickUpColor: '#2ee6a6', wickDownColor: '#ff5c73', borderVisible: false });
  return [c, s];
}
function initChart() { [chart, candles] = mkChart($('#chart')); [achart, acandles] = mkChart($('#achart')); }
const toLW = (bars) => bars.map((b) => ({ time: b.t + 4 * 3600, open: b.o, high: b.h, low: b.l, close: b.c }));
function setLines(series, store, setups) {
  store.forEach((l) => series.removePriceLine(l)); store.length = 0;
  for (const x of setups) {
    store.push(series.createPriceLine({ price: x.entry, color: '#f5c75c', lineWidth: 1, title: x.label + ' entry' }));
    store.push(series.createPriceLine({ price: x.tp, color: '#2ee6a6', lineWidth: 1, title: x.label + ' TP' }));
    store.push(series.createPriceLine({ price: x.sl, color: '#ff5c73', lineWidth: 1, title: x.label + ' SL' }));
  }
}
function renderChart() {
  const bars = st.series[S.chartTF] || []; candles.setData(toLW(bars));
  for (const [id, tf, n] of [['#chartWait', S.chartTF, bars.length], ['#achartWait', aTF, (st.series[aTF] || []).length]]) {
    const e = $(id); if (e) { e.hidden = n > 0; e.textContent = `Waiting for ${E.tfLabel(tf)} candles from the EA… (asked automatically, up to a few minutes)`; } }
  const ups = [];
  for (const s of E.STRATS) { const m = M[s.id]; if (!m.on || m.tf !== S.chartTF) continue;
    const mem = MEM[s.id + '|' + m.tf + '|' + m.variant]; if (!mem || !mem.setup) continue;
    const r = E.resolveSetup(mem.setup, bars); if (r.status === 'active') ups.push({ label: s.tag, entry: r.entry, tp: r.tp, sl: r.sl }); }
  setLines(candles, lines, ups);
  const ab = st.series[aTF] || []; acandles.setData(toLW(ab));
  setLines(acandles, alines, activeSetups.filter((x) => x.tf === aTF).map((x) => ({ label: '#' + x.s.tag, entry: x.setup.entry, tp: x.setup.tp, sl: x.setup.sl })));
}
function renderTop() {
  const px = st.bid ? st.bid.toFixed(2) : '—'; $('#price').textContent = px; $('#aprice').textContent = px;
  $('#power').checked = S.power; $('#auto').checked = S.autoTrade;
  $('#powerLbl').textContent = S.power ? 'POWER ON · this PC trades' : 'POWER OFF · view only';
  $('#powerLbl').style.color = S.power ? 'var(--green)' : '#fff';
  const eaAge = st.lastEA ? Math.round((now() - st.lastEA) / 60) : null;
  $('#feedPill').textContent = eaAge === null ? 'Waiting for the EA…' : (eaAge <= 20 ? `EA live · last message ${eaAge} min ago` : `EA quiet · last message ${eaAge} min ago`);
  $('#symLine').textContent = 'XM MT5 · ' + S.symbol + ' · ' + S.accountType + ' · lot ' + S.lot;
  const ages = E.TIMEFRAMES.map((tf) => E.tfLabel(tf) + ' ' + ((st.series[tf] || []).length ? Math.round((now() - (st.recvAt[tf] || 0)) / 60) + 'm' : '—')).join(' · ');
  setStatus('Bars age ' + ages + (E.marketClosed(now()) ? ' · market closed' : ''));
  $('#aclosed').textContent = 'Closed candles: ' + E.TIMEFRAMES.map((tf) => E.tfLabel(tf) + ' ' + (st.series[tf] || []).length).join(' · ') + ' · ' + E.dubaiHM(now()) + ' Dubai';
  document.querySelectorAll('#tfs button').forEach((b) => b.classList.toggle('sel', +b.dataset.tf === S.chartTF));
  document.querySelectorAll('#atfs button').forEach((b) => b.classList.toggle('sel', +b.dataset.tf === aTF));
  const today = LOG.filter((r) => fmtT(r.t).slice(0, 6) === fmtT(now()).slice(0, 6));
  const tp = today.filter((r) => r.result === 'TP').length, sl = today.filter((r) => r.result === 'SL').length, sent = today.filter((r) => r.status === 'SENT').length;
  $('#todaySum').innerHTML = `<span>${today.length} signals</span><span style="color:var(--accent)">${sent} sent</span><span class="pos">${tp} TP</span><span class="neg">${sl} SL</span>`;
  const on = ALL.filter((s) => M[s.id].on);
  $('#onList').innerHTML = on.length ? on.map((s) => `<div>${s.title} · ${E.tfLabel(M[s.id].tf)}${A.isOwned(s.id) ? ' <span style="color:var(--green);font-weight:700">AUTO</span>' : ''}</div>`).join('') : 'None. Switch methods ON in Signals, or turn Auto Pick ON in Analyze.';
}
function renderMethods() {
  const box = $('#methods'); box.innerHTML = '';
  for (const s of ALL) {
    const m = M[s.id]; const row = document.createElement('div'); row.className = 'm' + (m.on ? ' on' : ''); row.dataset.id = s.id;
    const vsel = s.variants.length ? `<select data-k="variant">${s.variants.map((v, i) => `<option value="${i}" ${i === m.variant ? 'selected' : ''}>${v}</option>`).join('')}</select>` : '';
    row.innerHTML = `<label class="sw sm"><input type="checkbox" data-k="on" ${m.on ? 'checked' : ''}><span></span></label>
      <div class="nm"><b>${s.title}</b><span class="tag">tag ${s.tag}</span>${A.isOwned(s.id) ? '<span class="auto">AUTO PICK</span>' : ''}<div class="st">${m.on ? (m.status || '') : 'OFF'}</div></div>
      <select data-k="tf">${s.tfs.map((tf) => `<option value="${tf}" ${tf === m.tf ? 'selected' : ''}>${E.tfLabel(tf)}</option>`).join('')}</select>
      ${vsel}<label class="mx">max <input type="number" min="1" max="10" data-k="maxPos" value="${m.maxPos}"></label>
      <select data-k="hours" title="Trading hours (Dubai)"><option value="0" ${m.hours === 0 ? 'selected' : ''}>All day</option><option value="1" ${m.hours === 1 ? 'selected' : ''}>04:00-11:00</option><option value="2" ${m.hours === 2 ? 'selected' : ''}>Custom</option></select>
      ${m.hours === 2 ? `<select data-k="hStart">${Array.from({ length: 48 }, (_, i) => `<option value="${i * 30}" ${i * 30 === m.hStart ? 'selected' : ''}>${hm(i * 30)}</option>`).join('')}</select>–<select data-k="hEnd">${Array.from({ length: 48 }, (_, i) => `<option value="${i * 30}" ${i * 30 === m.hEnd ? 'selected' : ''}>${hm(i * 30)}</option>`).join('')}</select>` : ''}`;
    row.querySelectorAll('[data-k]').forEach((el) => el.addEventListener('change', () => {
      const k = el.dataset.k; m[k] = el.type === 'checkbox' ? el.checked : +el.value;
      if (k === 'on' && A.isOwned(s.id)) { A.ap.owned = A.ap.owned.filter((x) => x !== s.id); A.persist(); }   // your switch takes over
      if (k === 'tf' || k === 'variant') m.status = '';
      saveAll(); renderMethods(); tick();
    }));
    box.appendChild(row);
  }
}
function renderMethodStatus() {
  document.querySelectorAll('.m').forEach((row) => { const m = M[row.dataset.id]; const el = row.querySelector('.st'); if (m && el) el.textContent = m.on ? (m.status || '') : 'OFF'; });
}
function resRow(badge, title, line2, right, rightCls, when) {
  return `<div class="res"><span class="badge ${badge.split(' ')[0]}">${badge}</span><div class="bd"><div>${title}</div><div class="l2">${line2}</div></div>
    <div style="text-align:right"><div class="${rightCls}">${right}</div><div class="l2 mut small">${when}</div></div></div>`;
}
function renderLog() {
  const list = $('#logList'); if (!list) return;
  list.innerHTML = LOG.slice(-150).reverse().map((r) => resRow(r.result !== 'OPEN' ? r.result : (r.status === 'SENT' ? 'SENT' : (r.status === 'EA REJECT' ? 'EA' : 'BLOCKED')),
    `<b>${r.method}</b> <span class="mut">${r.tf}</span> <span class="${r.side === 'BUY' ? 'buy' : 'sell'}">${r.side}</span> <span class="mut small">${r.status}</span>`,
    `Entry ${r.entry} · SL ${r.sl} · TP ${r.tp}${r.why ? ' · ' + r.why : ''}`, r.result === 'TP' ? money(Math.abs(r.tp - r.entry)) : r.result === 'SL' ? money(-Math.abs(r.entry - r.sl)) : '',
    r.result === 'TP' ? 'pos' : 'neg', fmtT(r.t))).join('') || '<div class="mut">No signals yet.</div>';
  const done = LOG.filter((r) => r.result === 'TP' || r.result === 'SL'); const tp = done.filter((r) => r.result === 'TP').length;
  $('#logSum').innerHTML = `<span>${LOG.length} signals</span><span class="pos">${tp} TP</span><span class="neg">${done.length - tp} SL</span>${done.length ? `<span>${Math.round(tp * 100 / done.length)}% win</span>` : ''}`;
}
function renderEvents() { const e = $('#events'); if (!e) return; e.innerHTML = st.events.slice(-30).reverse().map((x) => `<div>${E.dubaiHM(x.t)} · ${x.text}</div>`).join('') || 'Nothing yet.'; }
function renderAnalyze() {
  const ap = A.ap; const stats = A.stats(ap.days);
  $('#apOn').checked = ap.on; $('#apTitle').textContent = 'AUTO PICK TP METHODS ' + (ap.on ? 'ON' : 'OFF'); $('#apTitle').style.color = ap.on ? 'var(--green)' : '#fff';
  document.querySelectorAll('.seg [data-src]').forEach((b) => b.classList.toggle('sel', +b.dataset.src === ap.source));
  $('#srcNote').textContent = ap.source === 1 ? 'Analyze only: only the methods Auto Pick switched ON take trades on this PC.' : 'Both: Auto Pick methods trade AND every other method you switched ON keeps trading as before.';
  for (const k of ['minN', 'minTP', 'days', 'perTF']) $('#v-' + k).textContent = k === 'minTP' ? ap[k] + '%' : k === 'days' ? ap[k] + ' days' : ap[k];
  $('#apMethods').textContent = `Methods (${ap.owned.length} ON by Auto Pick)`;
  $('#leaders').innerHTML = '<div class="cap" style="margin-top:6px">TP leaders · last ' + ap.days + ' days</div>' + E.TIMEFRAMES.map((tf) => {
    const top = A.leaders(tf, stats);
    return `<div class="lead"><b>${E.tfLabel(tf)}</b><span class="${top.length && A.qualifies(top[0].x) ? 'q' : 'mut'}">${top.length ? top.map((z) => `${z.s.title} ${Math.round(z.x.tpPct)}% (${z.x.tp}/${z.x.n})`).join(' · ') : 'no results yet'}</span></div>`;
  }).join('') + `<div class="mut small">A method turns ON when it leads a timeframe with ${ap.minTP}%+ TP on ${ap.minN}+ results and a profit.</div>`;
  $('#apLast').textContent = ap.log[0] ? 'Last: ' + ap.log[0] : '';
  const rows = [...A.rows].filter((r) => r.tf === aTF || $('#aAll')).sort((a, b) => b.t - a.t);
  const all = A.rows.filter((r) => r.t > now() - ap.days * 86400);
  const tp = all.filter((r) => r.o === 'TP').length, sl = all.filter((r) => r.o === 'SL').length, ex = all.length - tp - sl, net = all.reduce((a, r) => a + r.pnl, 0);
  $('#aSum').innerHTML = `<span class="pos">${tp} TP</span><span class="neg">${sl} SL</span><span class="mut">${ex} expired</span><span>${tp + sl ? Math.round(tp * 100 / (tp + sl)) : 0}% win</span><span class="${net >= 0 ? 'pos' : 'neg'}">Net ${money(net)}</span>`;
  $('#aList').innerHTML = rows.slice(0, 60).map((r) => resRow(r.o, `<b>${E.byId[r.m] ? E.byId[r.m].title : r.m}</b> <span class="mut">${E.tfLabel(r.tf)}</span>`,
    r.id.startsWith('fill|') ? 'candle replay' : 'live', money(r.pnl), r.pnl >= 0 ? 'pos' : 'neg', fmtT(r.t))).join('') || '<div class="mut">No results on ' + E.tfLabel(aTF) + ' yet. Tap "Fill from candles".</div>';
  $('#acap').textContent = E.tfLabel(aTF) + ' chart · ' + activeSetups.filter((x) => x.tf === aTF).length + ' setups';
  $('#asetups').innerHTML = activeSetups.filter((x) => x.tf === aTF).map((x) => `<div class="res"><span class="badge SENT">${x.s.tag}</span><div class="bd"><div><b>${x.s.title}</b> <span class="${x.setup.side > 0 ? 'buy' : 'sell'}">${x.setup.side > 0 ? 'LONG' : 'SHORT'}</span> ${M[x.s.id].on && M[x.s.id].tf === aTF ? '<span style="color:var(--green);font-weight:700">TRADING</span>' : '<span class="mut">NOT TRADING</span>'}</div>
    <div class="l2">entry ${x.setup.entry} · SL ${x.setup.sl} · TP ${x.setup.tp}</div></div><div class="mut small">${x.setup.reason}</div></div>`).join('') || 'No active setups on this timeframe.';
}
function renderClassic() {
  const box = $('#classicSet'); if (!box) return;
  const num = (k, label, step, min, max) => `<div class="step"><span class="sp">${label}</span><input type="number" data-cs="${k}" value="${CS[k]}" step="${step}" min="${min}" max="${max}" style="width:110px"></div>`;
  const sw = (k, label) => `<div class="step"><span class="sp">${label}</span><label class="sw sm"><input type="checkbox" data-cs="${k}" ${CS[k] ? 'checked' : ''}><span></span></label></div>`;
  box.innerHTML = num('consensusPct', 'Consensus % (Bounce; Normal min 80)', 5, 50, 100) + sw('pullbackOnly', 'Normal: pullback entries only') + sw('sessionOnly', 'Normal: London / NY session only') +
    num('bounceTP1', 'Bounce TP1 ($)', 0.5, 1, 30) + num('bounceTP2', 'Bounce TP2 ($)', 0.5, 1, 30) + sw('scalpCounterTrend', 'Scalp: both directions (trend rules off)') +
    num('scalpMinVotes', 'Scalp: votes needed (3-6)', 1, 3, 6) + sw('scalpSmallMode', 'Scalp: fixed small SL / TP') + num('scalpSmallSL', 'Scalp small SL ($)', 0.5, 1.5, 20) +
    num('scalpSmallTP', 'Scalp small TP ($)', 0.5, 1.5, 20) + sw('scalpSessionOnly', 'Scalp: London / NY session only') +
    `<div class="step"><span class="sp">Target</span><select data-cs="tpMode"><option ${CS.tpMode === 'TP1' ? 'selected' : ''}>TP1</option><option ${CS.tpMode === 'TP2' ? 'selected' : ''}>TP2</option></select></div>` +
    num('proRR', 'Pro setups: target (R)', 0.5, 1, 6) + sw('beEnabled', 'Break-even (backtest; the EA moves the stop live)') + num('beN', 'Break-even after $ (Normal)', 0.5, 0, 50) + num('beB', 'Break-even after $ (Bounce)', 0.5, 0, 50) + num('beS', 'Break-even after $ (Scalp)', 0.5, 0, 50);
  box.querySelectorAll('[data-cs]').forEach((el) => el.addEventListener('change', () => { const k = el.dataset.cs;
    CS[k] = el.type === 'checkbox' ? el.checked : (el.tagName === 'SELECT' ? el.value : +el.value); saveAll(); }));
  const rules = [['h1', 'Normal · 1H trend'], ['m15', 'Normal · 30M confirm'], ['ema20', 'Normal · EMA 50/200'], ['ema50', 'Normal · price vs EMA 50'], ['ema200', 'Normal · price vs EMA 200'],
    ['vwap', 'Normal · VWAP'], ['rsi', 'Normal · RSI'], ['macd', 'Normal · MACD'], ['adx', 'Normal · ADX'], ['breakout', 'Normal · sweep / FVG'],
    ['b_ext', 'Bounce · stretch'], ['b_rsi', 'Bounce · RSI extreme'], ['b_bb', 'Bounce · Bollinger'], ['b_turn', 'Bounce · reversal candle'], ['b_macd', 'Bounce · MACD turn'], ['b_sweep', 'Bounce · sweep'], ['b_level', 'Bounce · S/R level'],
    ['s_15', 'Scalp · 15M trend'], ['s_5', 'Scalp · 5M confirm'], ['s_ema', 'Scalp · EMA 9/21'], ['s_rsi', 'Scalp · RSI'], ['s_macd', 'Scalp · MACD'], ['s_break', 'Scalp · 3-bar breakout']];
  $('#classicRules').innerHTML = rules.map(([id, label]) => { const on = CS.flags[id] !== undefined ? CS.flags[id] : !CS.off.includes(id);
    return `<div class="step"><span class="sp">${label}</span><label class="sw sm"><input type="checkbox" data-rule="${id}" ${on ? 'checked' : ''}><span></span></label></div>`; }).join('');
  $('#classicRules').querySelectorAll('[data-rule]').forEach((el) => el.addEventListener('change', () => { const id = el.dataset.rule;
    if (CS.flags[id] !== undefined) CS.flags[id] = el.checked; else { CS.off = CS.off.filter((x) => x !== id); if (!el.checked) CS.off.push(id); } saveAll(); }));
}
function renderBacktest() {
  const box = $('#btBody'); if (!box) return;
  const L = S.gatePeriod || 365;
  $('#btInfo').textContent = BTRES ? `Last run ${fmtT(BTRES.runAt)} · history to ${fmtT(BTRES.dataEnd)} · ${B.h ? B.h.n.toLocaleString() : '?'} M5 bars` : 'No run yet.';
  if (!btRunning && $('#btProg')) $('#btProg').textContent = '';
  document.querySelectorAll('#btPeriod button').forEach((b) => b.classList.toggle('sel', +b.dataset.l === L));
  box.innerHTML = !BTRES ? '' : ALL.map((s) => {
    const cells = E.TIMEFRAMES.map((tf) => { const r = BTRES.rows.find((x) => x.m === s.id && x.tf === tf); const st = r && r.by[L];
      if (!st || !st.trades) return '<td class="mut">—</td>';
      return `<td><span class="${st.green ? 'pos' : 'neg'}">${st.green ? '●' : '○'}</span> ${st.trades} · ${st.winPct.toFixed(0)}% · PF ${isFinite(st.pf) ? st.pf.toFixed(2) : 'inf'}<div class="${st.net >= 0 ? 'pos' : 'neg'} small">${money(st.net)}</div></td>`; }).join('');
    return `<tr><td><label class="sw sm"><input type="checkbox" data-gate="${s.id}" ${gateOn(s.id) ? 'checked' : ''}><span></span></label></td><td><b>${s.title}</b><div class="mut small">live ${E.tfLabel(M[s.id].tf)}${M[s.id].on ? ' · ON' : ''}</div></td>${cells}</tr>`;
  }).join('');
  box.querySelectorAll('[data-gate]').forEach((el) => el.addEventListener('change', () => {
    const id = el.dataset.gate; S.gateOff = (S.gateOff || []).filter((x) => x !== id); if (!el.checked) S.gateOff.push(id); saveAll(); }));
}
function exportFile(name, text) { const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([text], { type: 'text/csv' })); a.download = name; a.click(); }
function signalsCSV() {
  const q = (s) => /[",]/.test(String(s)) ? '"' + String(s).replace(/"/g, '""') + '"' : String(s);
  const out = ['Signal time (Dubai),Source,Method,Timeframe,Side,Entry,SL,TP,Status,Why blocked / note,Result,Ended (Dubai)'];
  for (const r of [...LOG].reverse()) out.push([fmtT(r.t), 'Windows', r.method, r.tf, r.side, r.entry, r.sl, r.tp, r.status, r.why || '', r.result, r.ended ? fmtT(r.ended) : ''].map(q).join(','));
  return out.join('\n') + '\n';
}
function exportCSV() { exportFile('Signals_Windows_' + new Date().toISOString().slice(0, 16).replace(/[:T]/g, '-') + '.csv', signalsCSV()); }
function initSettings() {
  const f = $('#settings');
  for (const k of ['webhook', 'token', 'secret', 'login', 'server', 'symbol', 'lot', 'maxSL', 'accountType']) {
    const el = f.querySelector(`[name=${k}]`); el.value = S[k];
    el.addEventListener('change', () => { S[k] = el.type === 'number' ? +el.value : el.value.trim(); saveAll(); renderTop(); });
  }
}
function showPage(p) {
  document.querySelectorAll('#tabbar button').forEach((x) => x.classList.toggle('sel', x.dataset.p === p));
  document.querySelectorAll('.page').forEach((x) => x.hidden = x.id !== 'p-' + p);
  save('page', p); window.scrollTo(0, 0);
}
function bind() {
  $('#power').addEventListener('change', (e) => {
    if (e.target.checked && !confirm('Turn Power ON on this PC?\n\nMake sure Power is OFF on your phone, or every signal is sent twice.')) { e.target.checked = false; return; }
    S.power = e.target.checked; saveAll(); renderTop(); event('Power ' + (S.power ? 'ON' : 'OFF')); tick();
  });
  $('#auto').addEventListener('change', (e) => { S.autoTrade = e.target.checked; saveAll(); renderTop(); event('Auto Trade ' + (S.autoTrade ? 'ON' : 'OFF')); });
  document.querySelectorAll('#tfs button').forEach((b) => b.addEventListener('click', () => { S.chartTF = +b.dataset.tf; saveAll(); renderTop(); renderChart(); chart.timeScale().fitContent(); }));
  document.querySelectorAll('#atfs button').forEach((b) => b.addEventListener('click', () => { aTF = +b.dataset.tf; save('aTF', aTF); renderTop(); renderChart(); renderAnalyze(); achart.timeScale().fitContent(); }));
  document.querySelectorAll('#tabbar button').forEach((b) => b.addEventListener('click', () => showPage(b.dataset.p)));
  const pages = ['market', 'chart', 'signals', 'connect', 'pro', 'analyze', 'backtest'];
  window.addEventListener('keydown', (e) => { if (e.target.tagName === 'INPUT' || e.target.tagName === 'SELECT') return; const i = +e.key; if (i >= 1 && i <= 7) showPage(pages[i - 1]); });   // keys 1-7 = tabs
  $('#export').addEventListener('click', exportCSV);
  $('#aexport').addEventListener('click', () => exportFile('AnalyzeResults_Windows_' + new Date().toISOString().slice(0, 10) + '.csv', A.csv()));
  $('#apOn').addEventListener('change', (e) => { A.ap.on = e.target.checked; A.apply(M); saveAll(); renderMethods(); renderAnalyze(); renderTop(); });
  document.querySelectorAll('.seg [data-src]').forEach((b) => b.addEventListener('click', () => { A.ap.source = +b.dataset.src; A.persist(); renderAnalyze(); }));
  const lim = { minN: [3, 50], minTP: [30, 95], days: [3, 90], perTF: [1, 3] };
  document.querySelectorAll('[data-st]').forEach((b) => b.addEventListener('click', () => {
    const k = b.dataset.st; A.ap[k] = Math.min(lim[k][1], Math.max(lim[k][0], A.ap[k] + +b.dataset.d)); A.apply(M); saveAll(); renderAnalyze(); renderMethods(); renderTop();
  }));
  $('#btRun').addEventListener('click', () => runBacktest(true));
  $('#thGet').addEventListener('click', () => requestTrades(0, true));
  $('#thExport').addEventListener('click', () => exportFile('TradeHistory_Windows_' + new Date().toISOString().slice(0, 10) + '.csv', tradesCSV()));
  $('#luNow').addEventListener('click', () => { S.ghToken = $('#luToken').value.trim() || S.ghToken; S.ghRepo = $('#luRepo').value.trim(); saveAll(); learningUpload(true); });
  $('#luOn').checked = !!S.luOn; $('#luOn').addEventListener('change', (e) => { S.luOn = e.target.checked; saveAll(); });
  $('#luRepo').value = S.ghRepo || 'ramshiiksd-wq/FX-Trade-Pro'; $('#luStatus').textContent = S.luStatus || '';
  document.querySelectorAll('#btPeriod button').forEach((b) => b.addEventListener('click', () => { S.gatePeriod = +b.dataset.l; saveAll(); renderBacktest(); }));
  $('#fill').addEventListener('click', async () => {
    $('#fill').disabled = true; $('#fillNote').textContent = 'Replaying the candles…';
    const n = await A.fill(st.series, (f) => { $('#fillNote').textContent = 'Replaying the candles… ' + Math.round(f * 100) + '%'; });
    $('#fillNote').textContent = n ? `Added ${n} results from the candles on this PC. Live results add on top.` : 'Not enough candles yet: wait for the EA bars (Power ON asks for them).';
    $('#fill').disabled = false; A.apply(M); saveAll(); renderAnalyze(); renderMethods();
  });
}
let busy = false;
async function tick() {
  if (busy) return; busy = true;
  try {
    await poll();
    await requestBars();
    await requestHistory();
    await requestTrades(TRADES.length ? TRADES[TRADES.length - 1].closeUtc + 1 : 0, false);
    await learningUpload(false);
    if (!btRunning && (!BTRES || now() - BTRES.runAt > 20 * 3600 || (btDirty && now() - BTRES.runAt > 3600))) setTimeout(() => runBacktest(false), 3000);
    activeSetups = A.step(st.series);
    A.apply(M);
    runMethods();
    renderTop(); renderChart(); renderMethodStatus(); renderAnalyze(); saveAll();
  } catch (e) { event('Error: ' + e.message); }
  busy = false;
}
window.addEventListener('load', () => {
  try { B.build(window.FX_SEED, BTX); } catch (e) { event('History load failed: ' + e.message); }
  initChart(); bind(); initSettings(); renderMethods(); renderLog(); renderEvents(); renderTop(); renderAnalyze(); renderBacktest(); renderClassic(); renderTrades();
  showPage(load('page', 'market'));
  if (!S.webhook) { showPage('connect'); setStatus('Set the ntfy webhook URL first'); }
  tick(); setInterval(tick, 15000);
});
