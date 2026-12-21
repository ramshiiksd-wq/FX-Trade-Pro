// FX Trade for Windows, stage 2: ANALYZE + AUTO PICK (same rules as the iPhone app 4.6.x).
// Analyze: every method on every timeframe (5M 15M 30M 1H 4H) runs on paper with its own memory; each setup's TP / SL / expired
// result is counted per method + timeframe. "Fill from candles" replays the candles already received for a quick start.
// Auto Pick: per timeframe, the methods with the highest TP rate (Min results, Min TP rate, net > 0 over Look back) are switched ON on
// that timeframe and trade; Auto Pick switches them OFF when they stop qualifying. A method you switched ON yourself is never changed.
'use strict';
(function () {
  const E = window.FXE;
  const AN = window.FXA = {};
  const LS = window.localStorage;
  const save = (k, v) => { try { LS.setItem('fx_' + k, JSON.stringify(v)); } catch (e) {} };
  const load = (k, d) => { try { const v = LS.getItem('fx_' + k); return v === null ? d : JSON.parse(v); } catch (e) { return d; } };
  const now = () => Date.now() / 1000;

  AN.rows = load('an_rows', []);          // {id, m, tf, o: TP/SL/Expired, pnl, t}
  AN.mem = load('an_mem', {});            // "id|tf" -> memory (paper)
  AN.ap = Object.assign({ on: false, source: 0, minN: 3, minTP: 60, days: 30, perTF: 1, owned: [], allow: {}, log: [] }, load('ap', {}));
  const persist = () => { save('an_rows', AN.rows.slice(-8000)); save('an_mem', AN.mem); save('ap', AN.ap); };
  AN.persist = persist;
  const note = (s) => { AN.ap.log.unshift(E.dubaiHM(now()) + ' · ' + s); AN.ap.log = AN.ap.log.slice(0, 40); };

  function record(id, m, tf, setup) {
    if (AN.rows.some((r) => r.id === id)) return;
    const o = setup.status === 'TP hit' ? 'TP' : setup.status === 'SL hit' ? 'SL' : 'Expired';
    let pnl = o === 'TP' ? Math.abs(setup.tp - setup.entry) : o === 'SL' ? -Math.abs(setup.entry - setup.sl) : 0;
    if (o === 'Expired') pnl = setup.side * ((setup.exitPx || setup.entry) - setup.entry);
    pnl -= 0.40;   // 4.16.0: spread, as a real trade pays
    AN.rows.push({ id, m, tf, o, pnl: Math.round(pnl * 100) / 100, t: setup.endedAt || now() });
  }

  /** One live Analyze step for every method x timeframe on the newest closed candle. Returns active setups for the UI. */
  AN.step = function (series) {
    const active = [];
    for (const s of E.STRATS) for (const tf of E.TIMEFRAMES) {
      if (!s.tfs.includes(tf)) continue;
      const bars = series[tf] || []; if (bars.length < 60) continue;
      const p = E.liveParams(s.id, AN.variant ? AN.variant(s.id) : 0);
      const key = s.id + '|' + tf; const mem = AN.mem[key] || (AN.mem[key] = E.newMemory());
      if (!mem.processed) mem.processed = bars[bars.length - 2].t;
      const startIdx = bars.findIndex((b) => b.t > mem.processed);
      for (let k = startIdx < 0 ? bars.length : Math.max(startIdx, bars.length - 3); k < bars.length; k++)
        E.confirm(s.id, bars.slice(Math.max(0, k - 299), k + 1), tf, p, mem, AN.ctx ? AN.ctx(bars[k].t + tf * 60) : null);
      if (mem.setup) {
        const r = E.resolveSetup(mem.setup, bars);
        if (r.status !== 'active') {
          const lastIn = bars.filter((b) => b.t + tf * 60 <= r.expiresAt + 0.5).pop();
          r.exitPx = lastIn ? lastIn.c : r.entry;
          record('live|' + key + '|' + r.signalOpen + '|' + r.side, s.id, tf, r);
        } else active.push({ s, tf, setup: r });
      }
    }
    persist();
    return active;
  };

  /** Replays the candles already held (up to 400 per timeframe) for every method x timeframe; replaces the old fill. */
  AN.fill = async function (series, progress) {
    const out = []; let done = 0; const total = E.STRATS.length * E.TIMEFRAMES.length;
    for (const s of E.STRATS) for (const tf of E.TIMEFRAMES) {
      const bars = series[tf] || []; done++;
      if (bars.length < 80 || !s.tfs.includes(tf)) continue;
      const p = E.liveParams(s.id, AN.variant ? AN.variant(s.id) : 0); const mem = E.newMemory();
      for (let k = 60; k < bars.length; k++) {
        const win = bars.slice(Math.max(0, k - 299), k + 1);
        E.confirm(s.id, win, tf, p, mem, AN.ctx ? AN.ctx(win[win.length - 1].t + tf * 60) : null);
        if (mem.setup && !mem.setup.recorded) {
          const r = E.resolveSetup(mem.setup, win);
          if (r.status !== 'active') {
            const lastIn = win.filter((b) => b.t + tf * 60 <= r.expiresAt + 0.5).pop(); r.exitPx = lastIn ? lastIn.c : r.entry;
            const o = r.status === 'TP hit' ? 'TP' : r.status === 'SL hit' ? 'SL' : 'Expired';
            const pnl = (o === 'TP' ? Math.abs(r.tp - r.entry) : o === 'SL' ? -Math.abs(r.entry - r.sl) : r.side * (r.exitPx - r.entry)) - 0.40;
            out.push({ id: 'fill|' + s.id + '|' + tf + '|' + r.signalOpen + '|' + r.side, m: s.id, tf, o, pnl: Math.round(pnl * 100) / 100, t: r.endedAt || now() });
            mem.setup.recorded = true;
          }
        }
      }
      if (done % 5 === 0) { progress && progress(done / total); await new Promise((r) => setTimeout(r, 0)); }
    }
    AN.rows = AN.rows.filter((r) => !r.id.startsWith('fill|')).concat(out).sort((a, b) => a.t - b.t);
    persist();
    return out.length;
  };

  /** method -> tf -> {tp, sl, net, n, tpPct}. Expired counts as TP when it ended in profit, else SL (as the phone). */
  AN.stats = function (days) {
    const cut = now() - days * 86400; const o = {};
    for (const r of AN.rows) {
      if (r.t < cut) continue;
      const x = ((o[r.m] = o[r.m] || {})[r.tf] = o[r.m][r.tf] || { tp: 0, sl: 0, net: 0 });
      if (r.o === 'TP' || (r.o !== 'SL' && r.pnl > 0)) x.tp++; else x.sl++;
      x.net += r.pnl;
    }
    for (const m in o) for (const tf in o[m]) { const x = o[m][tf]; x.n = x.tp + x.sl; x.tpPct = x.n ? x.tp * 100 / x.n : 0; }
    return o;
  };
  const qualifies = (x) => x && x.n >= AN.ap.minN && x.tpPct >= AN.ap.minTP && x.net > 0;
  AN.qualifies = qualifies;
  AN.allowed = (id) => AN.ap.allow[id] !== false;

  /** The picks (4.6.4 rules): per timeframe up to perTF methods with the best TP rate; one timeframe per method; +5 for the current one. */
  AN.plan = function (stats, current, skip) {
    const c = [];
    for (const s of E.STRATS) { if (skip.has(s.id)) continue;
      for (const tf of s.tfs) { const x = (stats[s.id] || {})[tf]; if (!qualifies(x)) continue;
        c.push({ id: s.id, tf, x, score: x.tpPct + (current[s.id] === tf ? 5 : 0) }); } }
    c.sort((a, b) => a.score !== b.score ? b.score - a.score : b.x.net - a.x.net);
    const out = {}; const used = {};
    for (const k of c) { if (out[k.id] || (used[k.tf] || 0) >= AN.ap.perTF) continue; out[k.id] = k; used[k.tf] = (used[k.tf] || 0) + 1; }
    return out;
  };
  AN.leaders = function (tf, stats, top = 3) {
    return E.STRATS.map((s) => ({ s, x: (stats[s.id] || {})[tf] })).filter((z) => z.x && z.x.n > 0)
      .sort((a, b) => a.x.tpPct !== b.x.tpPct ? b.x.tpPct - a.x.tpPct : b.x.n - a.x.n).slice(0, top);
  };

  /** Applies Auto Pick to the method switches M (id -> {on, tf, ...}). Only methods Auto Pick switched ON are ever changed. */
  AN.apply = function (M) {
    const ap = AN.ap; const owned = new Set(ap.owned); const skip = new Set(); const current = {};
    for (const s of E.STRATS) {
      const mine = owned.has(s.id);
      if (!ap.on || !AN.allowed(s.id)) {
        if (mine) { M[s.id].on = false; owned.delete(s.id); note(`${s.title} OFF (Auto Pick ${ap.on ? 'not allowed' : 'OFF'})`); }
        skip.add(s.id); continue;
      }
      if (M[s.id].on && !mine) { skip.add(s.id); continue; }
      if (mine) current[s.id] = M[s.id].tf;
    }
    const picks = AN.plan(AN.stats(ap.days), current, skip);
    for (const s of E.STRATS) {
      if (skip.has(s.id)) continue;
      const mine = owned.has(s.id); const b = picks[s.id];
      if (b) {
        if (M[s.id].tf !== b.tf) { M[s.id].tf = b.tf; if (mine) note(`${s.title} moved to ${E.tfLabel(b.tf)}`); }
        if (!M[s.id].on) { M[s.id].on = true; owned.add(s.id); note(`${s.title} ON ${E.tfLabel(b.tf)}: ${b.x.tp} TP / ${b.x.sl} SL (${Math.round(b.x.tpPct)}%)`); }
      } else if (mine) { M[s.id].on = false; owned.delete(s.id); note(`${s.title} OFF: not a top TP method on any timeframe any more`); }
    }
    ap.owned = [...owned]; persist();
  };
  AN.isOwned = (id) => AN.ap.on && AN.ap.owned.includes(id);
  AN.analyzeOnly = () => AN.ap.on && AN.ap.source === 1;

  AN.csv = function () {
    const out = ['Ended (Dubai),Method,Timeframe,Result,Price move $,Source'];
    for (const r of [...AN.rows].sort((a, b) => b.t - a.t)) out.push([new Date(r.t * 1000).toLocaleString('en-GB', { timeZone: 'Asia/Dubai' }).replace(',', ''),
      '"' + (E.byId[r.m] ? E.byId[r.m].title : r.m) + '"', E.tfLabel(r.tf), r.o, r.pnl.toFixed(2), r.id.startsWith('fill|') ? 'candle replay' : 'live'].join(','));
    return out.join('\n') + '\n\nAUTO PICK LOG\n' + AN.ap.log.join('\n') + '\n';
  };
})();
