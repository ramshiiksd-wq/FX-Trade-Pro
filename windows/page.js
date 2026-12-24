'use strict';
// The FX Trade window: loads the core, keeps its data (IndexedDB), shows its screens, passes taps on. No trading rule lives here.
const $ = s => document.querySelector(s), CFG = window.FX_CONFIG || {};
let db, main, bt, module, mode = 'view', ready = false, drawAt = 0, redrawT = 0;
const webs = {}, frames = {}, store = { defaults: {}, files: {} };
const say = t => { $('#boot').textContent = t; };

// ---------- saved data ----------
const openDB = () => new Promise((ok, no) => { const r = indexedDB.open('fxtrade', 1); r.onupgradeneeded = () => { r.result.createObjectStore('def'); r.result.createObjectStore('file'); }; r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error); });
const readAll = n => new Promise((ok, no) => { const o = {}, c = db.transaction(n).objectStore(n).openCursor(); c.onsuccess = () => { const x = c.result; if (!x) return ok(o); o[x.key] = x.value; x.continue(); }; c.onerror = () => no(c.error); });
let pend = { def: {}, file: {} }, flushT = 0;
function flush() {
  flushT = 0; const p = pend; pend = { def: {}, file: {} };
  const tx = db.transaction(['def', 'file'], 'readwrite');
  for (const n of ['def', 'file']) for (const k in p[n]) p[n][k] === null ? tx.objectStore(n).delete(k) : tx.objectStore(n).put(p[n][k], k);
  tx.onerror = tx.onabort = () => toast('Could not save on this PC', String(tx.error || 'disk full?'));
}
function keep(n, k, v) { pend[n][k] = v; if (!flushT) flushT = setTimeout(flush, 300); const m = n === 'def' ? store.defaults : store.files; v === null ? delete m[k] : m[k] = v; }
addEventListener('pagehide', flush);

/** First start of this version: settings of the older Windows app -> the phone's keys. It starts on VIEW ONLY with Auto Trade OFF. */
function migrate() {
  const D = {}, get = k => { try { return JSON.parse(localStorage.getItem('fx_' + k)) || {}; } catch (e) { return {}; } };
  const S = get('settings'), M = get('methods'), s = (k, v) => { if (v) D[k] = { s: String(v) }; }, b = (k, v) => { D[k] = { b: !!v }; };
  s('mt5_webhook_url', S.webhook || CFG.webhook); s('mt5_webhook_secret', S.secret || CFG.secret); s('ntfy_access_token', S.token || CFG.token);
  s('mt5_login', S.login); s('mt5_server', S.server); s('mt5_symbol', S.symbol);
  if (S.accountType) s('mt5_account_type', S.accountType);
  if (S.lot > 0) D.mt5_lot_size = { d: S.lot };
  for (const id in M) if (M[id] && !/^(m_|normal|bounce|sniper)/.test(id)) { if (M[id].on) b(id + '_on', true); if (M[id].tf) D[id + '_tf'] = { i: M[id].tf }; if (M[id].variant) D[id + '_variant'] = { i: M[id].variant }; }
  for (const g of S.gateOff || []) b('bt_gate_' + g, false);
  return D;
}

// ---------- workers ----------
const workerCode = kind => `${window.FXCORE_SRC}
let mode='view',hook='',key='';
const HELP=/^https:\\/\\/(www\\.fxstreet\\.com|www\\.investing\\.com|feeds\\.bbci\\.co\\.uk|www\\.federalreserve\\.gov|query[12]\\.finance\\.yahoo\\.com|forex-data-feed\\.swissquote\\.com)\\//;
const READ=['ANALYZE','BTHIST','TRADEHIST'];
const run=new FXCoreRunner({now:()=>Date.now(),log:t=>postMessage({t:'log',text:t}),post:m=>postMessage(m),
 fetch:async(u,o)=>{
  if(HELP.test(u))return fetch('http://localhost:48231/?u='+encodeURIComponent(u),{signal:o.signal,cache:'no-store'});
  if(o.method!=='GET'&&mode!=='trade'&&!/api\\.github\\.com/.test(u)){let a='';try{a=JSON.parse(o.body).action||'';}catch(e){}if(!READ.includes(a))throw new Error('this PC is on VIEW: nothing is sent');}
  if(o.method==='POST'&&!/api\\.github\\.com/.test(u)){const T=x=>(x||'').trim().replace(/\\/+$/,'').split('/').pop();if(T(u)!==T(hook))throw new Error('the webhook address on the Connect tab ('+T(u).length+' letters) is not the one in config.js ('+T(hook).length+' letters)');const h=Object.assign({},o.headers,{'X-FX':key});delete h.Authorization;try{return await fetch('http://localhost:48233/send',{method:'POST',headers:h,body:o.body,signal:o.signal,cache:'no-store'});}catch(e){throw new Error('the order helper is not running: close FX Trade and open it with Start FX Trade.bat');}}
  return fetch(u,o);}});
onmessage=async e=>{const m=e.data;
 if(m.op==='module'){await run.start(m.module);postMessage({t:'ready'});}
 else if(m.op==='mode'){mode=m.mode;hook=m.hook;key=m.key;}
 else run.call(m);};`;
function spawn(kind, on) {
  const w = new Worker(URL.createObjectURL(new Blob([workerCode(kind)], { type: 'text/javascript' })));
  w.onmessage = e => on(e.data); w.onerror = e => crash(e.message); return w;
}
function crash(t) { console.error(t); say('The core stopped. It restarts in 5 s.\n\n' + String(t).slice(0, 700)); $('#boot').hidden = false; flush(); if (!window.FX_TEST) setTimeout(() => location.reload(), 5000); }

const onMain = m => {
  switch (m.t) {
    case 'ready': main.postMessage({ op: 'boot', defaults: store.defaults, files: store.files }); main.postMessage(modeMsg()); main.postMessage({ op: 'start' }); ready = true; draw(true); break;
    case 'html': show(m.h); next(m.redraw); break;
    case 'same': next(m.redraw); break;
    case 'def': keep('def', m.k, m.v); break;
    case 'file': keep('file', m.p, m.x); break;
    case 'notify': notify(m); break;
    case 'save': download(m.name, m.text); break;
    case 'open': window.open(m.url, '_blank', 'noopener'); break;
    case 'web': webs[m.w] = m.html !== undefined ? { html: m.html } : { file: m.file }; if (frames[m.w]) { frames[m.w].remove(); delete frames[m.w]; } mount(); break;
    case 'js': { const f = frames[m.w]; if (f && f.isConnected && webs[m.w].file) f.contentWindow.postMessage({ fxjs: m.s }, '*'); break; }
    case 'pickfile': { const i = document.createElement('input'); i.type = 'file'; i.accept = '.csv,.txt'; i.onchange = async () => { if (i.files[0]) { const b = await i.files[0].arrayBuffer(), u = new Uint8Array(b); main.postMessage({ op: 'tap', k: m.id, v: new TextDecoder(u[0] === 255 ? 'utf-16le' : 'utf-8').decode(b) }); } }; i.click(); break; }
    case 'bt': btJobs.push(m); btNext(); break;
    case 'settings': toast('Settings copied from the phone', m.n + ' settings. Starting again with them…'); setTimeout(() => { flush(); setTimeout(() => location.reload(), 800); }, 1500); break;
    case 'log': console.log(m.text); break;
    case 'chart': setTimeout(() => { const f = [...document.querySelectorAll('iframe')].find(x => x.offsetParent && x.offsetHeight > 200); if (f) f.scrollIntoView({ block: 'center', behavior: 'smooth' }); }, 250); break;
    case 'crash': crash(m.text); break;
  }
};
// the backtest copy of the core: started for a run, closed when idle so it uses no memory
const btJobs = []; let btBusy = null, btIdle = 0;
function btNext() {
  if (btBusy || !btJobs.length) return;
  btBusy = btJobs.shift(); clearTimeout(btIdle);
  const go = () => bt.postMessage({ op: 'bt', id: btBusy.id, kind: btBusy.kind, part: btBusy.part, days: btBusy.days });
  if (bt && bt.fxReady) return go();
  bt = spawn('bt', m => {
    if (m.t === 'ready') { bt.fxReady = true; bt.postMessage({ op: 'boot', defaults: store.defaults, files: store.files }); go(); }
    else if (m.t === 'btdone') { btBusy = null; main.postMessage(Object.assign({ op: 'btdone' }, m)); btIdle = setTimeout(() => { bt.terminate(); bt = null; }, 20000); btNext(); }
    else if (m.t === 'crash') { console.error(m.text); const id = btBusy && btBusy.id; btBusy = null; bt.terminate(); bt = null; if (id) main.postMessage({ op: 'btdone', id, fail: true }); btNext(); }
  });
  bt.postMessage({ op: 'module', module });
}

// ---------- drawing ----------
function draw(force) { if (ready) { clearTimeout(drawAt); drawAt = setTimeout(() => main.postMessage({ op: 'draw' }), force ? 0 : 60); } }
function next(redraw) { clearTimeout(redrawT); redrawT = setTimeout(() => main.postMessage({ op: 'draw' }), 400); }
const tpl = document.createElement('template');
function show(h) { if (!$('#boot').hidden) $('#boot').hidden = true; tpl.innerHTML = h; morph($('#app'), tpl.content); mount(); }
function morph(a, b) {
  let x = a.firstChild; const y = [...b.childNodes];
  for (const n of y) {
    if (!x) { a.appendChild(n); continue; }
    const nx = x.nextSibling;
    if (x.nodeType !== n.nodeType || x.nodeName !== n.nodeName || (n.nodeType === 1 && (x.id !== n.id || x.dataset.w !== n.dataset.w))) { a.replaceChild(n, x); }
    else if (n.nodeType === 3) { if (x.data !== n.data) x.data = n.data; }
    else {
      for (const t of n.attributes) if (x.getAttribute(t.name) !== t.value) {
        if (t.name === 'class' && x.classList.contains('open')) { x.className = t.value + ' open'; continue; }
        x.setAttribute(t.name, t.value); if (t.name === 'value' && x.tagName === 'INPUT' && document.activeElement !== x) x.value = t.value;
      }
      for (const t of [...x.attributes]) if (!n.hasAttribute(t.name)) x.removeAttribute(t.name);
      if (x.tagName === 'SELECT') { if (document.activeElement !== x || x.length !== n.length) { morph(x, n); const i = [...x.options].findIndex(o => o.hasAttribute('selected')); if (i >= 0) x.selectedIndex = i; } }
      else if (!x.dataset.w) morph(x, n);
    }
    x = nx;
  }
  while (x) { const nx = x.nextSibling; x.remove(); x = nx; }
}
function mount() {
  document.querySelectorAll('[data-w]').forEach(d => {
    const w = d.dataset.w, src = webs[w]; if (!src || (d.firstChild && d.firstChild === frames[w])) return;
    const f = document.createElement('iframe'); f.dataset.fw = w; frames[w] = f;
    if (src.file) f.src = 'ChartWeb/' + src.file; else f.srcdoc = src.html;
    d.replaceChildren(f);
  });
}
addEventListener('message', e => { const w = Object.keys(frames).find(k => frames[k].contentWindow === e.source); if (w && e.data && e.data.fxmsg) { main.postMessage({ op: 'web', id: +w, m: e.data.fxmsg }); draw(); } });

// ---------- taps and typing ----------
const tap = (k, v) => { main.postMessage({ op: 'tap', k, v: v || '' }); draw(true); };
let typeT = 0;
document.addEventListener('click', e => {
  const menu = e.target.closest('[data-menu]'); document.querySelectorAll('.menu.open').forEach(m => { if (!menu || m !== menu.parentNode) m.classList.remove('open'); });
  if (menu) { menu.parentNode.classList.toggle('open'); return; }
  const b = e.target.closest('[data-t]'); if (b && !b.closest('.dis')) { if (typeT) { clearTimeout(typeT); typeT = 0; sendField(document.querySelector('input[data-dirty]')); } tap(b.dataset.t); }
});
document.addEventListener('dblclick', e => { const b = e.target.closest('[data-t2]'); if (b) tap(b.dataset.t2); });
const sendField = (i, enter) => { if (i) { delete i.dataset.dirty; tap(i.dataset.c, (enter ? '\u0001' : '') + i.value); } };
document.addEventListener('input', e => { const i = e.target; if (i.tagName === 'INPUT' && i.dataset.c) { i.dataset.dirty = 1; clearTimeout(typeT); typeT = setTimeout(() => { typeT = 0; sendField(i); }, 500); } });
document.addEventListener('change', e => { const i = e.target; if (i.dataset.c) { clearTimeout(typeT); typeT = 0; if (i.tagName === 'SELECT') { tap(i.dataset.c, i.value); i.blur(); } else sendField(i); } });
document.addEventListener('keydown', e => { if (e.key === 'Enter' && e.target.dataset.c) { clearTimeout(typeT); typeT = 0; sendField(e.target, true); } });
document.addEventListener('visibilitychange', () => { if (!document.hidden && ready) { main.postMessage({ op: 'shown' }); draw(); } });

// ---------- alerts, files ----------
function toast(title, body) { const d = document.createElement('div'); d.className = 'toast'; const b = document.createElement('b'); b.textContent = title; d.append(b, document.createTextNode(body)); $('#toasts').prepend(d); setTimeout(() => d.remove(), 12000); while ($('#toasts').children.length > 4) $('#toasts').lastChild.remove(); }
function notify(m) { toast(m.title, m.body); if ('Notification' in window && Notification.permission === 'granted') try { new Notification(m.title, { body: m.body, tag: m.id }); } catch (e) {} beep(); }
let ac; function beep() { try { ac = ac || new AudioContext(); const o = ac.createOscillator(), g = ac.createGain(); o.frequency.value = 880; g.gain.setValueAtTime(0.08, ac.currentTime); g.gain.exponentialRampToValueAtTime(0.0001, ac.currentTime + 0.35); o.connect(g).connect(ac.destination); o.start(); o.stop(ac.currentTime + 0.36); } catch (e) {} }
function download(name, text) { const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([/\.csv$/.test(name) ? '\ufeff' + text : text], { type: 'text/plain' })); a.download = name; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 5000); }

// ---------- VIEW / TRADE ----------
// config.js first; if it did not load, the connection the app already has
const saved = k => ((store.defaults[k] || {}).s || '').trim();
const conn = () => ({ hook: ((CFG.webhook || '').trim() || saved('mt5_webhook_url')).replace(/\/+$/, ''), key: (CFG.secret || '').trim() || saved('mt5_webhook_secret') });
const modeMsg = () => Object.assign({ op: 'mode', mode }, conn());
/** The order helper must answer, or nothing can leave this PC: shown in red at once, with the reason. */
async function checkHelper() {
  let why = '';
  try { const r = await fetch('http://localhost:48233/ping', { method: 'POST', headers: { 'X-FX': conn().key }, cache: 'no-store' }); if (!r.ok) why = r.status === 403 ? 'the secret in the app and in config.js are different (code 403)' : 'code ' + r.status; }
  catch (e) { why = 'no answer. Close this window, then double-click "Start FX Trade.bat" in Documents > FXTrade (not the taskbar icon)'; }
  if (!window.FX_CONFIG) why = 'config.js is missing: this is a copy. Open FX Trade from Documents > FXTrade';
  $('#helper').hidden = !why; $('#helper').textContent = 'ORDERS CANNOT BE SENT: ' + why; if (why && !checkHelper.told && mode === 'trade') toast('Orders cannot leave this PC', why); checkHelper.told = !!why;
}
setTimeout(checkHelper, 6000); setInterval(checkHelper, 20000);
// the choice is kept with the other settings: localStorage of a local file can come back old after a reload, and the PC then silently went to VIEW ONLY
function setMode(m, ask) {
  if (m === 'trade' && ask && !confirm('Let THIS PC send orders?\n\nThe phone must have Power OFF first. If both have Power ON, every signal is sent twice.')) return;
  mode = m; if (ask) { localStorage.setItem('fx_core_mode', m); store.defaults.fx_core_mode = { s: m }; keep('def', 'fx_core_mode', { s: m }); flush(); }
  $('#mode').textContent = m === 'trade' ? 'THIS PC: TRADE' : 'THIS PC: VIEW ONLY'; $('#mode').className = m; $('#modeNote').textContent = m === 'trade' ? 'Orders and settings go to the EA from this PC. Keep Power OFF on the phone.' : 'Nothing is sent to the EA from here: orders and settings come from the phone.';
  if (main) main.postMessage(modeMsg());
}
// ---------- start ----------
(async () => {
  try {
    setMode('view');
    $('#mode').onclick = () => { setMode(mode === 'trade' ? 'view' : 'trade', true); if ('Notification' in window && Notification.permission === 'default') Notification.requestPermission(); };
    db = await openDB(); store.defaults = await readAll('def'); store.files = await readAll('file');
    if (!store.defaults.fx_core_mode) { store.defaults.fx_core_mode = { s: localStorage.getItem('fx_core_mode') || 'view' }; keep('def', 'fx_core_mode', store.defaults.fx_core_mode); }
    setMode(store.defaults.fx_core_mode.s === 'trade' ? 'trade' : 'view');
    if (!store.defaults.fx_core_seen) {
      Object.assign(store.defaults, migrate(), { fx_core_seen: { b: true }, master_power_on: { b: true }, mt5_auto_trade_active: { b: false }, mt5_is_signed_in: { b: true }, ai_alerts_only: store.defaults.ai_alerts_only || { b: false },
        migr_3220_defaults: { b: true }, migr_3220_note_seen: { b: true }, migr_3230_ai_trades: { b: true }, migr_3217_autotrade_off: { b: true } });
      for (const k in store.defaults) keep('def', k, store.defaults[k]);
    }
    for (const [k, v] of [['fx_cfg_webhook', CFG.webhook], ['fx_cfg_token', CFG.token], ['fx_cfg_secret', CFG.secret]]) if (v) store.defaults[k] = { s: v };
    if (window.FX_SEED) { store.files['/bundle/xm_gold_m5_seed.bin'] = window.FX_SEED; window.FX_SEED = null; }
    say('Starting…');
    const bin = Uint8Array.from(atob(window.FX_CORE_GZ), c => c.charCodeAt(0)); window.FX_CORE_GZ = null;
    module = await WebAssembly.compile(await new Response(new Blob([bin]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer());
    main = spawn('main', onMain); main.postMessage({ op: 'module', module });
  } catch (e) { crash(e && e.stack || e); }
})();
