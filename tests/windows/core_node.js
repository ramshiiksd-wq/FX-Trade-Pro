// Starts the Windows core in node with a fake network and prints what the first screens look like. Usage: node core_node.js core.wasm
const fs = require('fs'); const { FXCoreRunner } = require('../../windows/fxcore.js');
(async () => {
  const seen = {}; let html = '', urls = {};
  const r = new FXCoreRunner({ now: () => Date.now(), log: t => console.log('LOG', t.slice(0, 600)), post: m => { seen[m.t] = (seen[m.t] || 0) + 1; if (m.t === 'html') html = m.h; if (m.t === 'crash') console.log('CRASH', m.text.slice(0, 3000)); },
    fetch: async (u, o) => { urls[(o.method || 'GET') + ' ' + new URL(u).host] = (urls[(o.method || 'GET') + ' ' + new URL(u).host] || 0) + 1; return { status: 200, text: async () => '', headers: { forEach() {} } }; } });
  let t = Date.now(); const mod = await WebAssembly.compile(fs.readFileSync(process.argv[2])); console.log('compile', Date.now() - t, 'ms');
  t = Date.now(); await r.start(mod); console.log('init', Date.now() - t);
  t = Date.now(); r.call({ op: 'boot', defaults: { fx_cfg_webhook: { s: 'https://ntfy.test/topic' }, fx_cfg_token: { s: 'tok' }, fx_cfg_secret: { s: 'sec' } }, files: {} }); r.call({ op: 'start' }); console.log('start', Date.now() - t);
  t = Date.now(); r.call({ op: 'draw' }); console.log('draw', Date.now() - t, 'ms, html', html.length);
  await new Promise(f => setTimeout(f, 4000));
  for (let i = 0; i < 8; i++) {
    const ids = [...html.matchAll(/<button[^>]*title="(Market|Chart|Signals|Connect|Pro|Analyze|Backtest|News)"[^>]*>/g)].map(m => [m[1], /data-t="([^"]*)"/.exec(m[0])]);
    if (!ids[i] || !ids[i][1]) { console.log('no tab', i, ids.length); break; }
    r.call({ op: 'tap', k: ids[i][1][1] }); t = Date.now(); r.call({ op: 'draw' }); const ms = Date.now() - t; r.call({ op: 'draw' });
    console.log(ids[i][0], 'draw', ms, 'ms html', html.length, 'buttons', (html.match(/<button/g) || []).length, 'texts', (html.match(/class="t/g) || []).length);
    fs.writeFileSync('/tmp/tab_' + ids[i][0] + '.html', html);
  }
  console.log(seen, urls); process.exit(0);
})();
