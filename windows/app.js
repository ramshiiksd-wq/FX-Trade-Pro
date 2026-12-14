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
const M = load('methods', {});                      // id -> {on, tf, variant, maxPos}
for (const s of E.STRATS) M[s.id] = Object.assign({ on: false, tf: s.defaults.defaultTF, variant: 0, maxPos: 1, status: '' }, M[s.id] || {});
const MEM = load('mem', {});                        // "id|tf" -> confirmation memory
let LOG = load('log', []);                          // signal log
const st = { series: {}, recvAt: {}, bid: 0, bidAt: 0, cursor: load('cursor', ''), lastReq: {}, lastAnyReq: 0, reqDay: 0, reqToday: 0,
  lastPoll: 0, lastEA: 0, lastOrderAt: 0, sending: false, events: load('events', []) };
const saveAll = () => { save('settings', S); save('methods', M); save('mem', MEM); save('log', LOG.slice(-3000)); save('cursor', st.cursor); save('events', st.events.slice(-100)); };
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
// Ask the EA for closed bars (same rules as the phone: refresh per timeframe, max 60 requests a day). Skipped when fresh bars
// already arrive (e.g. the phone asked), so both devices together do not use more of the EA's budget.
async function requestBars() {
  if (!S.power || !S.webhook) return;
  const t = now(); if (t - st.lastAnyReq < 120) return;
  const day = Math.floor(t / 86400); if (day !== st.reqDay) { st.reqDay = day; st.reqToday = 0; }
  if (st.reqToday >= 60) return;
  const wantTF = new Set([S.chartTF, 15, 60, ...E.STRATS.filter((s) => M[s.id].on).map((s) => M[s.id].tf)]);
  let mask = 0;
  E.TIMEFRAMES.forEach((tf, i) => {
    const have = (st.series[tf] || []).length >= 60; const age = t - (st.recvAt[tf] || 0); const since = t - (st.lastReq[tf] || 0);
    const refresh = Math.max(tf * 60, 600); const maxAge = Math.max(tf * 60 * 3, 7200);
    const wanted = wantTF.has(tf) || age >= maxAge * 0.6;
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
      const sig = E.confirm(s.id, win, m.tf, p, mem);
      const isNewest = k === bars.length - 1;
      if (sig) onSignal(s, m, sig, win[win.length - 1], isNewest);
    }
    if (mem.setup) {
      const r = E.resolveSetup(mem.setup, bars);
      m.status = r.status === 'active' ? `${r.side > 0 ? 'BUY' : 'SELL'} active · entry ${r.entry} SL ${r.sl} TP ${r.tp}` : 'last: ' + r.status;
    } else m.status = 'watching';
  }
  updateResults();
}
function logSignal(rec) { LOG.push(rec); if (LOG.length > 3000) LOG = LOG.slice(-3000); renderLog(); }
async function onSignal(s, m, sig, bar, isNewest) {
  const rec = { id: uuid(), t: bar.t + m.tf * 60, method: s.title, tag: s.tag, tf: E.tfLabel(m.tf), side: sig.side > 0 ? 'BUY' : 'SELL',
    entry: sig.entry, sl: sig.sl, tp: sig.tp, reason: sig.reason, status: '', why: '', result: 'OPEN', key: s.id + '|' + m.tf + '|' + m.variant, signalOpen: bar.t };
  const block = orderBlock(rec, isNewest);
  if (block) { rec.status = 'BLOCKED'; rec.why = block; logSignal(rec); return; }
  rec.status = 'SENDING'; logSignal(rec);
  const ok = await sendOrder(rec, s, m);
  rec.status = ok.ok ? 'SENT' : 'BLOCKED'; rec.why = ok.why; renderLog(); saveAll();
}
function orderBlock(rec, isNewest) {
  if (!isNewest) return 'old candle (app was closed)';
  if (now() - rec.t > 15 * 60) return 'signal older than 15 min';
  if (!S.power) return 'Power is OFF (view only)';
  if (!S.autoTrade) return 'Auto Trade is OFF';
  if (!S.webhook) return 'no ntfy webhook set';
  const isBuy = rec.side === 'BUY';
  if (!(isBuy ? rec.sl < rec.entry && rec.tp > rec.entry : rec.sl > rec.entry && rec.tp < rec.entry)) return 'invalid SL / TP';
  if (Math.abs(rec.entry - rec.sl) < 1 || Math.abs(rec.tp - rec.entry) < 1) return 'stop or target closer than $1';
  if (S.maxSL > 0 && Math.abs(rec.entry - rec.sl) > S.maxSL + 0.0001) return `SL $${Math.abs(rec.entry - rec.sl).toFixed(2)} > Max SL $${S.maxSL}`;
  if (!(S.lot >= 0.01)) return 'lot not set';
  if (S.accountType === 'REAL' && !S.secret.trim()) return 'webhook secret empty (needed for REAL)';
  return '';
}
async function sendOrder(rec, s, m) {
  while (st.sending || now() - st.lastOrderAt < 5) await new Promise((r) => setTimeout(r, 500));
  st.sending = true; st.lastOrderAt = now();
  try {
    const p = E.liveParams(s.id, m.variant);
    const body = await E.orderBody({ id: uuid(), login: S.login, server: S.server, timeframe: m.tf + 'M', side: rec.side, symbol: S.symbol,
      volume: Math.round(S.lot * 100) / 100, entry: rec.entry, sl: rec.sl, tp: rec.tp, accountType: S.accountType, tag: s.tag,
      maxPositions: m.maxPos || 1, secret: S.secret, ts: Math.floor(now()) });
    if (s.id !== 'ns_volume' && s.id !== 'ns_momentum' && s.id !== 'ns_breakout' && s.id !== 'ns_ema9') body.beR = p.beR || 0;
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

// ---------- UI ----------
let chart, candles, lines = [];
function setStatus(t) { $('#status').textContent = t; }
function initChart() {
  const LWC = window.LightweightCharts;
  chart = LWC.createChart($('#chart'), { layout: { background: { color: '#0b0e14' }, textColor: '#c9d1d9' }, grid: { vertLines: { color: '#1b2230' }, horzLines: { color: '#1b2230' } },
    timeScale: { timeVisible: true, secondsVisible: false }, autoSize: true });
  candles = chart.addSeries(LWC.CandlestickSeries, { upColor: '#26a69a', downColor: '#ef5350', wickUpColor: '#26a69a', wickDownColor: '#ef5350', borderVisible: false });
}
function renderChart() {
  const bars = st.series[S.chartTF] || [];
  candles.setData(bars.map((b) => ({ time: b.t + 4 * 3600, open: b.o, high: b.h, low: b.l, close: b.c })));
  lines.forEach((l) => candles.removePriceLine(l)); lines = [];
  for (const s of E.STRATS) {
    const m = M[s.id]; if (!m.on || m.tf !== S.chartTF) continue;
    const mem = MEM[s.id + '|' + m.tf + '|' + m.variant]; if (!mem || !mem.setup) continue;
    const r = E.resolveSetup(mem.setup, bars); if (r.status !== 'active') continue;
    lines.push(candles.createPriceLine({ price: r.entry, color: '#f5c75c', lineWidth: 1, title: s.tag + ' entry' }));
    lines.push(candles.createPriceLine({ price: r.tp, color: '#26a69a', lineWidth: 1, title: s.tag + ' TP' }));
    lines.push(candles.createPriceLine({ price: r.sl, color: '#ef5350', lineWidth: 1, title: s.tag + ' SL' }));
  }
}
function renderTop() {
  $('#price').textContent = st.bid ? st.bid.toFixed(2) : '—';
  $('#power').checked = S.power; $('#auto').checked = S.autoTrade;
  $('#powerLbl').textContent = S.power ? 'POWER ON · this PC trades' : 'POWER OFF · view only';
  $('#powerLbl').className = S.power ? 'on' : 'off';
  const ea = st.lastEA ? Math.round((now() - st.lastEA) / 60) + ' min ago' : 'no message yet';
  const ages = E.TIMEFRAMES.map((tf) => E.tfLabel(tf) + ' ' + ((st.series[tf] || []).length ? Math.round((now() - (st.recvAt[tf] || 0)) / 60) + 'm' : '—')).join(' · ');
  setStatus(`EA last message ${ea} · bars age ${ages}${E.marketClosed(now()) ? ' · market closed' : ''}`);
  document.querySelectorAll('#tfs button').forEach((b) => b.classList.toggle('sel', +b.dataset.tf === S.chartTF));
}
function renderMethods() {
  const box = $('#methods'); box.innerHTML = '';
  for (const s of E.STRATS) {
    const m = M[s.id];
    const row = document.createElement('div'); row.className = 'method' + (m.on ? ' isOn' : '');
    const vsel = s.variants.length ? `<select data-k="variant">${s.variants.map((v, i) => `<option value="${i}" ${i === m.variant ? 'selected' : ''}>${v}</option>`).join('')}</select>` : '';
    row.dataset.id = s.id;
    row.innerHTML = `<label class="sw"><input type="checkbox" data-k="on" ${m.on ? 'checked' : ''}><span></span></label>
      <div class="mname"><b>${s.title}</b> <small>tag ${s.tag}</small><div class="mstat">${m.on ? (m.status || '') : 'OFF'}</div></div>
      <select data-k="tf">${E.TIMEFRAMES.map((tf) => `<option value="${tf}" ${tf === m.tf ? 'selected' : ''}>${E.tfLabel(tf)}</option>`).join('')}</select>
      ${vsel}<label class="mp">max <input type="number" min="1" max="10" data-k="maxPos" value="${m.maxPos}"></label>`;
    row.querySelectorAll('[data-k]').forEach((el) => el.addEventListener('change', () => {
      const k = el.dataset.k; m[k] = el.type === 'checkbox' ? el.checked : +el.value;
      if (k === 'tf' || k === 'variant') m.status = '';
      saveAll(); renderMethods(); tick();
    }));
    box.appendChild(row);
  }
}
function renderMethodStatus() {
  document.querySelectorAll('.method').forEach((row) => { const m = M[row.dataset.id]; const el = row.querySelector('.mstat'); if (m && el) el.textContent = m.on ? (m.status || '') : 'OFF'; });
}
function renderLog() {
  const tb = $('#logBody'); if (!tb) return;
  const rows = LOG.slice(-200).reverse();
  tb.innerHTML = rows.map((r) => `<tr class="${r.status === 'SENT' ? 'sent' : (r.status.startsWith('BLOCK') || r.status === 'EA REJECT' ? 'blk' : '')}">
    <td>${new Date(r.t * 1000).toLocaleString('en-GB', { timeZone: 'Asia/Dubai', day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' })}</td>
    <td>${r.method}</td><td>${r.tf}</td><td class="${r.side === 'BUY' ? 'buy' : 'sell'}">${r.side}</td><td>${r.entry}</td><td>${r.sl}</td><td>${r.tp}</td>
    <td>${r.status}</td><td>${r.why || ''}</td><td class="res${r.result}">${r.result}</td></tr>`).join('');
  const done = LOG.filter((r) => r.result === 'TP' || r.result === 'SL'); const tp = done.filter((r) => r.result === 'TP').length;
  $('#logSum').textContent = `${LOG.length} signals · ${tp} TP / ${done.length - tp} SL${done.length ? ` (${Math.round(tp * 100 / done.length)}% TP)` : ''}`;
}
function renderEvents() { const e = $('#events'); if (!e) return; e.innerHTML = st.events.slice(-30).reverse().map((x) => `<div>${E.dubaiHM(x.t)} · ${x.text}</div>`).join(''); }
function exportCSV() {
  const q = (s) => /[",]/.test(String(s)) ? '"' + String(s).replace(/"/g, '""') + '"' : String(s);
  const out = ['Signal time (Dubai),Source,Method,Timeframe,Side,Entry,SL,TP,Status,Why blocked / note,Result,Ended (Dubai)'];
  for (const r of [...LOG].reverse()) out.push([new Date(r.t * 1000).toLocaleString('en-GB', { timeZone: 'Asia/Dubai' }), 'Windows', r.method, r.tf, r.side, r.entry, r.sl, r.tp,
    r.status, r.why || '', r.result, r.ended ? new Date(r.ended * 1000).toLocaleString('en-GB', { timeZone: 'Asia/Dubai' }) : ''].map(q).join(','));
  const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([out.join('\n') + '\n'], { type: 'text/csv' }));
  a.download = 'Signals_Windows_' + new Date().toISOString().slice(0, 16).replace(/[:T]/g, '-') + '.csv'; a.click();
}
function initSettings() {
  const f = $('#settings');
  for (const k of ['webhook', 'token', 'secret', 'login', 'server', 'symbol', 'lot', 'maxSL', 'accountType']) {
    const el = f.querySelector(`[name=${k}]`); el.value = S[k];
    el.addEventListener('change', () => { S[k] = el.type === 'number' ? +el.value : el.value.trim(); saveAll(); });
  }
}
function bind() {
  $('#power').addEventListener('change', (e) => {
    if (e.target.checked && !confirm('Turn Power ON on this PC?\n\nMake sure Power is OFF on your phone, or every signal is sent twice.')) { e.target.checked = false; return; }
    S.power = e.target.checked; saveAll(); renderTop(); event('Power ' + (S.power ? 'ON' : 'OFF')); tick();
  });
  $('#auto').addEventListener('change', (e) => { S.autoTrade = e.target.checked; saveAll(); renderTop(); event('Auto Trade ' + (S.autoTrade ? 'ON' : 'OFF')); });
  document.querySelectorAll('#tfs button').forEach((b) => b.addEventListener('click', () => { S.chartTF = +b.dataset.tf; saveAll(); renderTop(); renderChart(); }));
  document.querySelectorAll('nav button').forEach((b) => b.addEventListener('click', () => {
    document.querySelectorAll('nav button').forEach((x) => x.classList.toggle('sel', x === b));
    document.querySelectorAll('.page').forEach((p) => p.hidden = p.id !== b.dataset.page);
    if (b.dataset.page === 'trade') chart && chart.timeScale().fitContent();
  }));
  $('#export').addEventListener('click', exportCSV);
}

let busy = false;
async function tick() {
  if (busy) return; busy = true;
  try {
    await poll();
    await requestBars();
    runMethods();
    renderTop(); renderChart(); renderMethodStatus(); saveAll();
  } catch (e) { event('Error: ' + e.message); }
  busy = false;
}
window.addEventListener('load', () => {
  initChart(); bind(); initSettings(); renderMethods(); renderLog(); renderEvents(); renderTop();
  if (!S.webhook) { document.querySelector('nav [data-page=settings]').click(); setStatus('Set the ntfy webhook URL in Settings first'); }
  tick(); setInterval(tick, 15000);
});
