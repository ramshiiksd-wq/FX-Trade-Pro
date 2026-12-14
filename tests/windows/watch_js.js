// windows/watch.js vs tests/watchonly/ref.py: writes m5.csv + swift_trades.csv (same format as tests/watchonly/main.swift). Usage: node watch_js.js <out_dir>
globalThis.window = globalThis; const W = require('path').join(__dirname, '../../windows/');
for (const f of ['engine', 'backtest', 'watch']) require(W + f + '.js');
const fs = require('fs'); const s = fs.readFileSync(W + 'seed.js', 'utf8'); const b64 = s.slice(s.indexOf('"') + 1, s.lastIndexOf('"'));
const B = globalThis.FXB, WO = globalThis.FXW; const h = B.build(b64, []); const out = process.argv[2];
const m5 = []; const sp = []; for (let i = 0; i < h.n; i++) { m5.push({ t: h.t[i], o: h.o[i], h: h.h[i], l: h.l[i], c: h.c[i], v: h.v[i] }); sp.push(h.sp[i]); }
fs.writeFileSync(out + '/m5.csv', 't,o,h,l,c,sp\n' + m5.map((b, i) => `${b.t},${b.o},${b.h},${b.l},${b.c},${sp[i]}`).join('\n') + '\n');
const h1 = WO.h1From(m5); const rows = ['setup,tf,side,entryTime,entry,sl,tp,exitTime,exit,reason'];
for (const w of WO.LIST) for (const tf of WO.CFG.tfs) { const r = WO.run(w.id, tf, m5, h1, (k) => k < sp.length ? sp[k] : 0.30);
  for (const t of r.trades) rows.push(`${w.id},${tf},${t.side},${t.entryTime},${t.entry},${t.sl},${t.tp},${t.exitTime},${t.exit},${t.reason}`);
  if (r.open) rows.push(`${w.id},${tf},${r.open.side},${r.open.entryTime},${r.open.entry},${r.open.sl},${r.open.tp},,,OPEN`); }
fs.writeFileSync(out + '/swift_trades.csv', rows.join('\n') + '\n'); console.log('JS morning trades:', rows.length - 1);
