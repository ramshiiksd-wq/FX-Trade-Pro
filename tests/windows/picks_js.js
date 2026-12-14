// Windows app engine (windows/engine.js) vs the numpy reference tests/picks/ref.py: writes bars_<tf>.csv + swift_signals.csv
// (same format as tests/picks/main.swift) so ref.py can compare. Usage: node picks_js.js <XM_GOLD_M5.csv> <out_dir>
require('../../windows/engine.js');
const fs = require('fs'); const E = globalThis.FXE;
const [csvPath, out] = process.argv.slice(2);
const lines = fs.readFileSync(csvPath, 'utf8').split('\n').slice(1).filter(Boolean);
function toUTC(d, tm) {                       // XM server time = New York + 7 h
  const [Y, M, D] = d.split('.').map(Number); const [h, m, s] = tm.split(':').map(Number);
  const local = Date.UTC(Y, M - 1, D, h, m, s) / 1000;
  let t = local - 7 * 3600 + 5 * 3600;        // guess EST
  for (let i = 0; i < 3; i++) { const off = new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', timeZoneName: 'shortOffset' })
    .formatToParts(new Date(t * 1000)).find((x) => x.type === 'timeZoneName').value; const hrs = +(off.replace('GMT', '') || 0);
    t = local - 7 * 3600 - hrs * 3600; }
  return t;
}
const m5 = lines.map((l) => { const f = l.split('\t'); return { t: toUTC(f[0], f[1]), o: +f[2], h: +f[3], l: +f[4], c: +f[5], v: +f[6] }; });
function agg(tf) { const s = tf * 60; const out = []; let cur = null;
  for (const b of m5) { const k = Math.floor(b.t / s) * s;
    if (!cur || cur.t !== k) { cur && out.push(cur); cur = { t: k, o: b.o, h: b.h, l: b.l, c: b.c, v: b.v }; }
    else { cur.h = Math.max(cur.h, b.h); cur.l = Math.min(cur.l, b.l); cur.c = b.c; cur.v += b.v; } }
  cur && out.push(cur); return out; }
const sig = ['pick,variant,tf,open,side,risk,tp']; let total = 0;
const picks = E.STRATS.slice(4).filter((s) => s.id.startsWith('ns_'));
for (const tf of [15, 30, 60]) {
  const all = agg(tf);
  fs.writeFileSync(`${out}/bars_${tf}.csv`, ['open,o,h,l,c', ...all.map((b) => `${b.t},${b.o.toFixed(2)},${b.h.toFixed(2)},${b.l.toFixed(2)},${b.c.toFixed(2)}`)].join('\n'));
  const R = all.map((b) => ({ t: b.t, o: +b.o.toFixed(2), h: +b.h.toFixed(2), l: +b.l.toFixed(2), c: +b.c.toFixed(2), v: b.v }));
  const end = R[R.length - 1].t + 300; let from = R.findIndex((b) => b.t >= end - 120 * 86400); from = Math.max(300, from);
  for (const st of picks) for (let v = 0; v < Math.max(1, st.variants.length); v++) {
    const p = E.liveParams(st.id, v);
    for (let k = from; k < R.length; k++) {
      const s = E.evaluate(st.id, R.slice(k - 299, k + 1), tf, p); if (!s) continue;
      const lv = E.levels(s.side, s.close, s.risk, p, s.tpDist);
      sig.push(`${st.id},${v},${tf},${R[k].t},${s.side},${s.risk.toFixed(4)},${Math.abs(lv.tp - s.close).toFixed(4)}`); total++;
    }
  }
}
fs.writeFileSync(`${out}/swift_signals.csv`, sig.join('\n'));
console.log(`JS engine: ${total} signals`);
