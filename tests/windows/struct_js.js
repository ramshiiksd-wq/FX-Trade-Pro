// windows/struct.js on the bundled XM seed with the study costs (spread 0.35, slip 0.10), for comparison with tests/struct/RESULT.txt.
globalThis.window = globalThis; const W = require('path').join(__dirname, '../../windows/');
for (const f of ['engine', 'struct', 'backtest']) require(W + f + '.js');
const fs = require('fs'); const s = fs.readFileSync(W + 'seed.js', 'utf8'); const b64 = s.slice(s.indexOf('"') + 1, s.lastIndexOf('"'));
const B = globalThis.FXB, SS = globalThis.FXS; const h = B.build(b64, []);
const m5 = []; for (let i = 0; i < h.n; i++) m5.push({ t: h.t[i], o: h.o[i], h: h.h[i], l: h.l[i], c: h.c[i], v: h.v[i] });
const series = { 15: SS.resample(m5, 900), 60: SS.resample(m5, 3600) };
const inp = SS.inputs(series);
for (const x of SS.LIST) { const i = inp[x.id]; if (!i) { console.log(x.title, 'no input'); continue; }
  const r = SS.run(x, i.bars, i.d1, { spread: () => 0.35, slip: 0.10 }, x.id === 'ss_st' ? false : true);
  const tr = r.trades.slice(); if (r.open) { const l = i.bars[i.bars.length - 1]; tr.push(Object.assign({}, r.open, { exit: r.open.side > 0 ? l.c - 0.1 : l.c + 0.35 + 0.1 })); }
  let w = 0, gw = 0, gl = 0; for (const t of tr) { const p = t.side * (t.exit - t.entry); if (p > 0) { w++; gw += p; } else gl -= p; }
  console.log(x.title.padEnd(20), tr.length, 'trades win', (w * 100 / tr.length).toFixed(1) + '%', 'PF', (gw / gl).toFixed(2), 'net', (gw - gl).toFixed(1)); }
