// Port of scripts/pro_detectors_test/main.swift for windows/pro.js: same synthetic scenarios, same expectations.
globalThis.window = globalThis; require(require('path').join(__dirname, '../../windows/pro.js')); const P = globalThis.FXP;
const iso = (s) => Date.parse(s) / 1000;
const candles = (raw, end, step) => raw.map((b, i) => ({ t: end - (raw.length - 1 - i) * step, o: b[0], h: b[1], l: b[2], c: b[3], v: 1 }));
const mirror = (raw) => raw.map((b) => [8000 - b[0], 8000 - b[2], 8000 - b[1], 8000 - b[3]]);
function path(wp, wick = 0.4) { const out = []; let prev = wp[0][1];
  for (let s = 1; s < wp.length; s++) { const [i0, p0] = wp[s - 1], [i1, p1] = wp[s];
    for (let i = i0 + 1; i <= i1; i++) { const c = p0 + (p1 - p0) * (i - i0) / (i1 - i0); out.push([prev, Math.max(prev, c) + wick, Math.min(prev, c) - wick, c]); prev = c; } } return out; }
let lcg = 12345n; const M64 = (1n << 64n) - 1n;
const rnd = () => { lcg = (lcg * 6364136223846793005n + 1442695040888963407n) & M64; return Number((lcg >> 33n) % 10000n) / 10000; };
let failures = 0;
function check(name, s, expect) { const got = s ? s.direction : null; const ok = got === expect; if (!ok) failures++;
  console.log(ok ? 'PASS' : 'FAIL', name, '->', got || 'none', s ? `stop ${s.stop.toFixed(2)} | ${s.reason}` : '', ok ? '' : `(expected ${expect || 'none'})`); }
const market5 = (raw, end) => { const m5 = candles(raw, end, 300); return { m5, m15: P.resample(m5, 15), h1: P.resample(m5, 60) }; };
const market15 = (raw) => ({ m5: [], m15: candles(raw, iso('2026-12-01T12:00:00Z'), 900), h1: [] });
// 1 Silver Bullet
function sb() { let r = path([[0, 4020], [80, 3997.5]]); r = r.concat([[3997.2, 3997.5, 3996.0, 3996.8], [3996.8, 3997.6, 3996.5, 3997.4], [3997.4, 3998.0, 3997.0, 3997.8], [3997.8, 3998.3, 3997.5, 3998.1],
  [3998.1, 3998.4, 3997.6, 3997.9], [3997.9, 3998.0, 3995.2, 3997.0], [3997.0, 3998.0, 3996.8, 3997.8], [3997.8, 4001.5, 3997.6, 4001.3], [4001.3, 4002.5, 3999.9, 4002.2],
  [4002.2, 4003.0, 4000.8, 4002.5], [4002.5, 4003.2, 4001.0, 4002.0], [4002.0, 4002.4, 4000.5, 4001.0], [4001.0, 4001.4, 3999.5, 4000.8]]); return r; }
const sbEnd = iso('2026-11-30T15:25:00Z');
check('SilverBullet BUY', P.evaluate('pro_silver_bullet', market5(sb(), sbEnd)), 'BUY');
check('SilverBullet SELL (mirror)', P.evaluate('pro_silver_bullet', market5(mirror(sb()), sbEnd)), 'SELL');
check('SilverBullet outside window', P.evaluate('pro_silver_bullet', market5(sb(), iso('2026-11-30T12:25:00Z'))), null);
// 2 Unicorn
function uni() { let r = path([[0, 4030], [80, 4005]]); r.push([4005.0, 4005.3, 4004.0, 4004.5]); r = r.concat(path([[0, 4004.5], [6, 4011.0]], 0.3)); r.push([4010.8, 4012.0, 4010.4, 4010.9]);
  r = r.concat(path([[0, 4010.9], [4, 4007.3]], 0.3)); r = r.concat([[4006.9, 4007.9, 4006.6, 4007.7], [4007.5, 4007.8, 4005.4, 4005.6], [4005.6, 4005.7, 4003.2, 4004.8], [4004.8, 4006.9, 4004.5, 4006.5],
  [4006.5, 4012.6, 4006.4, 4012.4], [4012.4, 4013.0, 4009.0, 4012.8], [4012.8, 4013.5, 4010.5, 4013.0], [4013.0, 4013.4, 4010.2, 4012.0], [4012.0, 4012.5, 4010.0, 4011.0], [4011.0, 4011.2, 4007.8, 4009.5]]); return r; }
const anyEnd = iso('2026-11-30T12:00:00Z');
check('Unicorn BUY', P.evaluate('pro_unicorn', market5(uni(), anyEnd)), 'BUY');
check('Unicorn SELL (mirror)', P.evaluate('pro_unicorn', market5(mirror(uni()), anyEnd)), 'SELL');
// 3 Turtle Soup
function ts(n) { const r = []; let p = 4042; for (let i = 0; i < n; i++) { const tg = 4042 + 2.5 * Math.sin(i / 9); const o = p; const c = tg + (rnd() - 0.5) * 0.4; r.push([o, Math.min(Math.max(o, c) + 0.4, 4047), Math.min(o, c) - 0.4, c]); p = c; }
  const si = n - 150; r[si] = [r[si][0], 4050, r[si][2], r[si][3]]; r[n - 2] = [4047.5, 4051.2, 4047.3, 4050.6]; r[n - 1] = [4050.6, 4051.0, 4048.2, 4049.2]; return r; }
const tsEnd = iso('2026-12-01T14:00:00Z');
check('TurtleSoup SELL', P.evaluate('pro_turtle_soup', market5(ts(400), tsEnd)), 'SELL');
check('TurtleSoup BUY (mirror)', P.evaluate('pro_turtle_soup', market5(mirror(ts(400)), tsEnd)), 'BUY');
// 4 AMD
{ const n = 400; const end = iso('2026-12-01T08:30:00Z'); const r = []; let p = 4042;
  for (let i = 0; i < n; i++) { const t = 4042 + 1.5 * Math.sin(i / 5); const o = p; const c = Math.min(Math.max(t + (rnd() - 0.5) * 0.4, 4040.6), 4043.4); r.push([o, Math.min(Math.max(o, c) + 0.3, 4043.9), Math.max(Math.min(o, c) - 0.3, 4040.2), c]); p = c; }
  const first = end - (n - 1) * 300; const idx = (s) => Math.trunc((iso(s) - first) / 300);
  const lo = idx('2026-12-01T01:30:00Z'), hi = idx('2026-12-01T03:00:00Z'); r[lo] = [r[lo][0], r[lo][1], 4040.0, r[lo][3]]; r[hi] = [r[hi][0], 4044.0, r[hi][2], r[hi][3]];
  const k = idx('2026-12-01T07:30:00Z'); r[k] = [4040.9, 4041.1, 4039.0, 4040.8];
  for (let i = k + 1; i < n - 1; i++) { const c = 4040.6 + 0.6 * Math.sin(i); r[i] = [i === k + 1 ? 4040.8 : r[i - 1][3], Math.max(r[i - 1][3], c) + 0.3, Math.min(r[i - 1][3], c) - 0.3, c]; if (r[i][2] < 4039.0) r[i][2] = 4039.1; if (r[i][1] > 4042.3) r[i][1] = 4042.3; }
  r[n - 1] = [4041.4, 4043.3, 4041.1, 4043.0];
  check('AMD BUY', P.evaluate('pro_amd', market5(r, end)), 'BUY'); check('AMD SELL (mirror)', P.evaluate('pro_amd', market5(mirror(r), end)), 'SELL');
  check('AMD none without killzone sweep', P.evaluate('pro_amd', market5(r, iso('2026-12-01T11:30:00Z'))), null); }
// 5 Wyckoff
function wy() { const r = []; let prev = 4006; for (let t = 0; t < 75; t++) { const c = 4006 + 5.2 * Math.sin(2 * Math.PI * t / 16); r.push([prev, Math.max(prev, c) + 0.6, Math.min(prev, c) - 0.6, c]); prev = c; }
  const win = r.slice(27, 75); const sup = Math.min(...win.map((x) => x[2])), res = Math.max(...win.map((x) => x[1])); const R = res - sup; const thr = sup + 0.6 * R;
  r.push([sup + 1.5, sup + 2.0, sup - 1.0, sup + 1.8]); let c = sup + 1.8; for (let i = 0; i < 5; i++) { const nc = sup + 2.5 + i * 0.8; r.push([c, nc + 0.5, Math.min(c, nc) - 0.5, nc]); c = nc; }
  r.push([thr - 2.0, thr + 2.0, thr - 2.2, thr + 1.6]); return r; }
check('Wyckoff BUY', P.evaluate('pro_wyckoff', market15(wy())), 'BUY'); check('Wyckoff SELL (mirror)', P.evaluate('pro_wyckoff', market15(mirror(wy()))), 'SELL');
// 6 QM
function qmS() { const r = path([[0, 4010], [10, 4010], [30, 4020], [38, 4012], [46, 4025], [54, 4008], [60, 4016], [64, 4009.5]]); r.push([4009.5, 4009.9, 4005.5, 4006.0]); return r; }
check('QM SELL', P.evaluate('pro_qm', market15(qmS())), 'SELL'); check('QM BUY (mirror)', P.evaluate('pro_qm', market15(mirror(qmS()))), 'BUY');
// 7 SMC
function smcS() { let r = path([[0, 4050], [20, 4050], [36, 4036], [48, 4044], [64, 4024], [82, 4034], [100, 4012], [110, 4019], [118, 4011.4]]);
  r = r.concat([[4011.4, 4011.6, 4010.2, 4011.0], [4011.0, 4013.2, 4010.8, 4012.9], [4012.9, 4021.5, 4012.7, 4021.2], [4021.2, 4022.5, 4018.9, 4022.0], [4022.0, 4022.4, 4019.0, 4020.0],
  [4020.0, 4020.4, 4016.5, 4017.0], [4017.0, 4017.4, 4014.8, 4015.0], [4015.0, 4015.3, 4013.4, 4013.8], [4013.8, 4014.0, 4012.4, 4013.2]]); return r; }
check('SMC BUY', P.evaluate('pro_smc', market5(smcS(), anyEnd)), 'BUY'); check('SMC SELL (mirror)', P.evaluate('pro_smc', market5(mirror(smcS()), anyEnd)), 'SELL');
console.log(failures === 0 ? 'ALL SCENARIOS PASS' : 'FAILURES: ' + failures); process.exit(failures ? 1 : 0);
