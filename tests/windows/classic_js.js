globalThis.window = globalThis; const W=require('path').join(__dirname,'../../windows/');
require(W+'engine.js'); require(W+'classic.js'); require(W+'backtest.js');
const fs=require('fs'); const s=fs.readFileSync(W+'seed.js','utf8'); const b64=s.slice(s.indexOf('"')+1, s.lastIndexOf('"'));
const B=globalThis.FXB, C=globalThis.FXC; const h=B.build(b64,[]);
const [kind, tf, days] = [process.argv[2], +process.argv[3], +process.argv[4]];
const endT=h.t[h.n-1]; let lo=0; while (h.t[lo] < endT-days*86400) lo++;
const mk=B.market(h,0); const meth=C.METHODS.find(m=>m.id===kind); const cfg=C.defaults();
for (const t of B.replayClassic(h, mk, meth, tf, cfg, lo, h.n, 1)) console.log(`${t.side} ${t.entryTime} ${t.entry.toFixed(6)} ${t.exitTime} ${t.exit.toFixed(6)} ${t.reason}`);
