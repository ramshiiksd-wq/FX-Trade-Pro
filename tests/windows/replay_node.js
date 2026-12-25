// Fast-forward test of the REAL order path in the Windows core: real XM candles, a simulated clock, every Analyze method ON, TRADE. Checks each order's signature.
// Usage: node replay_node.js core.wasm xm.csv "2026-11-16T02:00:00Z" hours
const fs = require('fs'), crypto = require('crypto'); const [,, WASM, CSV, FROM, HOURS] = process.argv;
let now = Date.parse(FROM); const end = now + HOURS * 3600e3, realNow = Date.now, timers = []; let tid = 0;
globalThis.setTimeout = (f, ms = 0) => { timers.push({ at: now + ms, f, id: ++tid }); return tid; }; globalThis.clearTimeout = id => { const i = timers.findIndex(t => t.id === id); if (i >= 0) timers.splice(i, 1); };
const { FXCoreRunner } = require('../../windows/fxcore.js');
const ny = new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', timeZoneName: 'longOffset' }), off = {};
const rows = fs.readFileSync(CSV, 'utf8').split('\n').slice(1).filter(Boolean).map(l => { const c = l.split('\t'), d = c[0].replace(/\./g, '-'); if (off[d] === undefined) off[d] = +/GMT-0?(\d+)/.exec(ny.format(new Date(d + 'T17:00Z')))[1]; return [Date.parse(d + 'T' + c[1] + 'Z') / 1000 - 7 * 3600 + off[d] * 3600, +c[2], +c[3], +c[4], +c[5]]; });
const upto = t => { let a = 0, b = rows.length; while (a < b) { const m = a + b >> 1; rows[m][0] + 300 <= t ? a = m + 1 : b = m; } return a; };
function bars(tf) { const k = upto(now / 1000), o = []; for (const r of rows.slice(Math.max(0, k - 420 * tf / 5), k)) { const b = r[0] - r[0] % (tf * 60), x = o[o.length - 1]; if (x && x[0] === b) { x[2] = Math.max(x[2], r[2]); x[3] = Math.min(x[3], r[3]); x[4] = r[4]; } else o.push([b, r[1], r[2], r[3], r[4]]); } return o.filter(x => x[0] + tf * 60 <= now / 1000).slice(-400); }
function enc(tf) { const w = bars(tf), q = [], g = []; let p = 0; w.forEach((b, i) => { const [O, H, L, C] = b.slice(1).map(x => Math.round(x * 100)); if (i) { const s = Math.round((b[0] - w[i - 1][0]) / tf / 60); if (s !== 1) g.push(i, s); } q.push(i ? O - p : 0, H - O, O - L, C - O); p = C; }); return { tf, t0: w[0][0], p0: Math.round(w[0][1] * 100), u: 1, q, g }; }
const msgs = [], orders = [], cfg = []; let seq = 0, lease = 0, crash = '';
const pub = m => msgs.push({ id: 'm' + ++seq, line: JSON.stringify({ id: 'm' + seq, time: Math.floor(now / 1000), event: 'message', topic: 't', message: JSON.stringify(m) }) });
const push = tfs => { for (const tf of tfs) { const px = rows[upto(now / 1000) - 1][4]; pub({ source: 'MT5', type: 'ABARS', symbol: 'GOLD', t: Math.floor(now / 1000), bid: px, ask: px + 0.3, s: [enc(tf)] }); } };
const TF = [5, 15, 30, 60, 240];
(async () => {
  const kv = {}; const r = new FXCoreRunner({ now: () => now, log: () => {}, post: m => { if (m.t === 'def') kv[m.k] = m.v; if (m.t === 'crash') crash = m.text; }, fetch: async (u, o) => {
    let text = '', code = 200;
    if (!u.includes('ntfy.test')) code = 404;
    else if (o.method === 'POST') { const b = JSON.parse(o.body); if (b.action === 'ANALYZE') push(TF.filter((t, i) => b.mask >> i & 1)); if (b.action === 'LIVEBARS') lease = b.mask; if (b.action === 'BUY' || b.action === 'SELL') orders.push(Object.assign({ at: new Date(now).toISOString() }, b)); if (b.action === 'AI_CONFIG') cfg.push(b); }
    else { const s = u.split('since=')[1], k = msgs.findIndex(m => m.id === s); text = msgs.slice(k + 1).slice(-60).map(m => m.line).join('\n'); }
    return { status: code, text: async () => text, headers: { forEach() {} } };
  } });
  await r.start(await WebAssembly.compile(fs.readFileSync(WASM)));
  const D = { fx_cfg_webhook: { s: 'https://ntfy.test/topic' }, fx_cfg_token: { s: 'tk' }, fx_cfg_secret: { s: 'sec' }, mt5_is_signed_in: { b: true }, master_power_on: { b: true }, mt5_auto_trade_active: { b: true }, mt5_symbol: { s: 'GOLD' }, mt5_lot_size: { d: 0.01 }, mt5_account_type: { s: 'DEMO' }, at_on: { b: true }, migr_3217_autotrade_off: { b: true }, migr_3220_defaults: { b: true }, migr_3230_ai_trades: { b: true } };
  for (const m of ['scalp', 'smallTrend', 'breakout', 'aiWatcher', 'volumeSpike', 'momentum', 'simpleBreakout', 'ema9', 'trendMove', 'donchian96', 'flagBreakout', 'breakRetest', 'trend4hEma', 'londonORB', 'nyORB', 'nyFalse', 'fixFalse', 'fvgCE', 'triangleBO', 'hlLh', 'asiaSweep', 'insideBar', 'engulfing', 'orderBlock', 'stretch', 'srBounce', 'trendEMA', 'rsiFade', 'pullScalp', 'momThrust', 'ssD1H1', 'ssD1M15', 'ssPSAR', 'ssST', 'goldRSniper', 'goldRBreakout', 'amdFvg']) for (const t of TF) D[`at_allow_${m}_${t}`] = { b: true };
  // AGAINST=swap / mirror: the Against tab trades instead of Analyze Trade. NOGUARD: 4H trend guard off. OUT: where the orders go
  if (process.env.FAIL) { D.ag_fail_on = { b: true }; for (const k of Object.keys(D)) if (k.startsWith('at_allow_')) D[k.replace('at_allow_', 'ag_fail_')] = { b: true }; }      // After failure: every method + timeframe
  if (process.env.NOW) { D.ag_now_on = { b: true }; for (const k of Object.keys(D)) if (k.startsWith('at_allow_')) D[k.replace('at_allow_', 'ag_now_')] = { b: true }; }      // Same time against: every method + timeframe
  if (process.env.AGAINST) { delete D.at_on; D.ag_on = { b: true }; D.ag_mirror = { b: process.env.AGAINST === 'mirror' }; } if (process.env.WIDE) D.at_wide = { b: true }; if (process.env.NOGUARD) D.guard_h4_on = { b: false };
  if (process.env.CARDS) { delete D.at_on; for (const m of ['ns_move', 'ns_hllh', 'ns_engulf', 'ns_pullscalp', 'ns_thrust', 'ns_inside', 'ns_srbounce']) { D[m + '_on'] = { b: true }; D[m + '_tf'] = { i: 5 }; D['auto_tf_on_' + m] = { b: false }; } D.auto_tf_global = { b: false }; D.breakout_mode_enabled = { b: true }; D.breakout_tf_min = { i: 5 }; D.small_trend_enabled = { b: true }; for (const m of ['trendMove', 'hlLh', 'engulfing', 'pullScalp', 'momThrust', 'insideBar', 'srBounce', 'breakout', 'smallTrend']) D['bt_gate_' + m] = { b: false }; }
  D.near_tp_lock = { b: !!process.env.LOCK }; if (process.env.LOCK) Object.assign(D, { early_lock: { b: true }, early_lock_pct: { i: 50 }, early_lock_rise: { b: process.env.LOCK === 'rise' }, early_lock_since: { d: 1 } });      // LOCK=1 / rise: near-TP + Early lock counted in the results
  r.call({ op: 'boot', defaults: D, files: {} }); r.call({ op: 'start' });
  const t0 = realNow(); let nextBar = Math.ceil(now / 300e3) * 300e3 + 3000;
  while (now < end && !crash) {
    timers.sort((a, b) => a.at - b.at); const t = timers[0], at = Math.min(t ? t.at : Infinity, nextBar);
    now = Math.max(now, at);
    if (nextBar <= at) { const c = Math.floor(now / 1000 / 300) * 300, k = upto(now / 1000); if (rows[k - 1][0] + 300 === c) push(TF.filter(tf => c % (tf * 60) === 0)); nextBar += 300e3; }
    else { timers.shift(); t.f(); }
    for (let i = 0; i < 12; i++) await null; await new Promise(f => setImmediate(f));
  }
  console.log('longest settings message', Math.max(0, ...cfg.map(c => JSON.stringify(c).length)));
  const by = {}; let badSig = 0, badLv = 0;
  for (const o of orders) { const can = [o.id, o.action, o.symbol, o.volume.toFixed(2), o.entry.toFixed(2), o.stopLoss.toFixed(2), o.takeProfit.toFixed(2), o.accountType, o.ts].join('|') + (o.entryType === 'LIMIT' ? '|ELIMIT' : ''); if (crypto.createHmac('sha256', 'sec').update(can).digest('hex') !== o.sig) badSig++; const b = o.action === 'BUY' ? 1 : -1; if (b * (o.entry - o.stopLoss) <= 0 || b * (o.takeProfit - o.entry) <= 0 || o.volume !== 0.01) badLv++; by[o.tag + ' ' + o.timeframe] = (by[o.tag + ' ' + o.timeframe] || 0) + 1; }
  console.log(`${HOURS} h in ${((realNow() - t0) / 1000).toFixed(0)} s · orders ${orders.length} · wrong signature ${badSig} · wrong levels ${badLv} · config ${cfg.length} · live bars asked ${lease}`); console.log(by); console.log(orders[0]);
  fs.writeFileSync(process.env.OUT || '/tmp/replay_orders.json', JSON.stringify(orders)); if (process.env.AGAINST) fs.writeFileSync((process.env.OUT || '/tmp/replay_orders.json') + '.log', JSON.stringify(kv.against_log_v1 || null)); if (crash) console.log('CRASH', crash.slice(0, 1500));
  const log = kv.at_log && kv.at_log.j; if (log) console.log(log.slice(0, 6)); process.exit(crash || badSig || badLv || !orders.length ? 1 : 0);
})();
