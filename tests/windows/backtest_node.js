// Runs the one-year backtest in the Windows core and saves the rows. Usage: node backtest_node.js core.wasm out.json
const fs = require('fs'), path = require('path'); const { FXCoreRunner } = require('../../windows/fxcore.js');
(async () => {
  let rows = [], got, parts = 1, crash = ''; const r = new FXCoreRunner({ now: () => Date.now(), log: t => console.log(t), fetch: async () => { throw new Error('off'); }, post: m => { if (m.t === 'btdone') got = m; if (m.t === 'crash') crash = m.text; } });
  await r.start(await WebAssembly.compile(fs.readFileSync(process.argv[2])));
  r.call({ op: 'boot', defaults: {}, files: { '/bundle/xm_gold_m5_seed.bin': fs.readFileSync(path.join(__dirname, '../../BacktestData/xm_gold_m5_seed.bin')).toString('base64') } });
  const t0 = Date.now(); let max = 0;
  for (let i = 0; i < parts; i++) { const t = Date.now(); r.call({ op: 'bt', id: 1, kind: 'run', part: i }); if (crash || got.fail) { console.log('FAILED', crash || got); process.exit(1); } parts = got.parts; rows = rows.concat(JSON.parse(got.rows)); max = Math.max(max, Date.now() - t); }
  console.log(`backtest: ${rows.length} rows in ${((Date.now() - t0) / 1000).toFixed(0)} s, longest step ${(max / 1000).toFixed(0)} s`); fs.writeFileSync(process.argv[3], JSON.stringify(rows)); process.exit(0);
})();
