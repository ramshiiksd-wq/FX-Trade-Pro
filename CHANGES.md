# Changes (untested on a device: no Xcode/MT5 available when written)







## 4.21.0 (80) / Bridge v3.64: two false-break methods (both start OFF)
- **NY False Break 30M** (tag NF): 08:30-11:00 New York, false break of the Asia or London high / low, with the 4H trend, 3R.
- **Gold Fix False Break 15M** (tag GF): 15:00-16:30 London, false break of the 4 hours before, 2R.
- Analyze tab only: one timeframe each, never in the Against tab, no Wide SL / TP. Test numbers are in FalseBreak.swift. The EA needs v3.64 to know the two tags.

## 4.20.0 (79) / Bridge v3.63: Early lock for all tabs
- **Early lock** (default OFF, one switch shown on Analyze, Against, Signals, Pro and News): when price made N% of the way to TP (25% to 100%, default 50%)
  the EA moves the SL to half of that. **Rising lock**: another 10% for every further 10% of the way. Never loosens a stop. Not for manual trades and the Level Scalper.
- Shown on the Analyze and Against charts: the price that starts the lock, the new SL, and the locked SL. Analyze and Against results count it as LOCK.
- Against results now also count the near-TP lock.

## 4.19.1 (78): Against tab chart shows one trade at a time
- As on the Analyze tab: one trade is drawn (the newest at first), the others are numbered buttons above the chart, "All" shows them together.
  The numbered list, the BUY / Stop loss / Take profit boxes and the "Now" line look as on the Analyze tab. A tap on any open or closed trade shows it on the chart. The timeframe buttons show how many are open.
- Chart labels (Analyze and Against) are drawn last and never cover each other.

- **Windows:** the PC could go from TRADE to VIEW ONLY by itself after a reload; the choice is now kept with the other settings.

## 4.19.0 (77): the Against tab, now also on the phone (Bridge stays v3.62)
- **Against tab**, one shared file for the phone and Windows. Three switches, all OFF at first; turning one ON switches Analyze Trade OFF, and while one is ON
  only this tab trades (Signals, Pro, Auto Pick, News and the EA's own methods send nothing).
  Opposite = every Analyze signal turned around. After failure = the other way once Analyze hit its SL. Same time against = at the signal, with its own SL and TP.
- Per method and timeframe ON / OFF, break-even, near-TP lock, Wide, 4H trend switches, chart, results, day by day with opened / TP / SL setup by setup.
- Turning "Analyze Trade only" ON or OFF now reaches the EA at once, also within 3 minutes of the last settings message.
- "Copy settings to PC" also copies the Against tab's switches. Only one device should trade: keep Power OFF on the other one.

## 4.18.0 (76): the whole phone app on Windows, news alert, smaller releases (Bridge stays v3.62)
- **Windows app = the phone app.** It now runs the phone's own Swift code (every tab, card, method, setting, order check, backtest and alert), compiled to
  WebAssembly (`windows/core`). Nothing is ported by hand any more, so a phone update reaches Windows by building it again. Starts as **VIEW ONLY**: nothing is
  sent to the EA until you click "THIS PC: TRADE". Not on a PC: Dynamic Island, the app icon choice, running while the window is closed.
- **Windows orders go out through a small helper on the PC.** Since December 2026 ntfy.sh refuses every message a web page publishes (HTTP 403, seen as "Failed to fetch"),
  also with a token; its docs advise publishing from your own backend. `Start FX Trade.bat` starts it (localhost:48232, your secret needed, only the address in config.js).
  A red bar shows when it is not running.
- **Copy settings to PC** (Connect tab): signed with your secret. Power, Auto Trade, passwords and keys are never sent.
- **News tab:** alert 15 minutes before NFP, CPI, FOMC and PCE (default ON); smaller US releases listed for reading (PPI, retail sales, ISM, jobless claims).
- **Headline filter:** Middle East words added (Gaza, Lebanon, Houthi, Yemen, Red Sea, Iraq, Syria, Saudi, Qatar, UAE, "Middle East" and more).

## 4.17.0 (75) / Bridge v3.62: Wide SL / TP in the Analyze tab, NEWS fixes
Deep test of 131 method + timeframe pairs (XM M5, Jul 2025 - Nov 2026, spread + overnight fee). Main reason for the SLs: the stop is too tight.
- **Wide SL / TP** switch on the Analyze Trade card (default OFF): SL 2x the method's own stop, TP 3x that new stop, for every NEW Analyze signal:
  chart box ("BUY WIDE"), MT5 order, results log ("WIDE") and the TP / SL counts (kept apart from the normal ones). Open setups and trades keep their levels.
  Better than the normal levels in all 7 test periods, for BUY and SELL and on every timeframe. About 3 of 10 trades win. PF on the newest data,
  normal levels -> wide (wide with break-even + profit lock): methods graded LOSES 0.95 -> 1.04, WEAK 0.98 -> 1.04, GOOD 1.26 -> 1.36.
  Not for AMD + iFVG, Gold R, structure / trend and the morning setups (not tested). The Signals tab is unchanged. A wide setup may run 24 h (5M),
  72 h (15M) or 5 days (30M - 4H) in the Analyze results. Auto Pick gets no new results while Wide is ON.
- **Loss per SL in account $** for your lot on the card. **Grades retested**, with separate grades for Wide; each uses the lowest of four runs, so there are
  fewer GOOD ones with the normal levels (18 of 131; Wide: 33).
- **FVG 50% fix:** its setup was dropped on every refresh (the entry is a limit price, not a candle close), so results later than 12 candles were lost.
- **GOLDmicro lot value corrected** in the texts: 0.10 lot = $0.10 per $1 move (checked on 2,222 real trades).
- **NEWS (EA v3.62):** when one side fills AND closes before the next check, the other order is now removed too. The app message said "alert only, no order"
  even when orders were placed; it now says placed / filled / closed. The News tab shows the loss per SL. The dates were checked again with bls.gov,
  federalreserve.gov and bea.gov.
- **Headlines:** Investing.com and BBC Business added (FXStreet can refuse apps); a feed that answers with another page is shown as not loaded.
- The Windows app does not have Wide SL / TP yet.

## 4.16.0 (74) / Bridge v3.61: fewer bad SL, honest results, NEWS tab
All methods were replayed (43,439 trades, XM M5, Jul 2025 - Nov 2026, spread included; older data to Apr 2026 / newest data May - Nov 2026).
- **FVG 50% results fixed.** It is a limit order, but Analyze counted a TP even when price never came back to fill it.
  Replay: 5M 68% -> 32% TP, 15M 73% -> 37% TP. Now "not filled" after 4 h or when price runs away. Old FVG 50% counts are cleared once.
- **4H trend guard** (Analyze Trade card, default ON): orders on 5M-1H go out only with the 4H trend (last closed 4H candle vs EMA 50).
  With it PF 1.27 / 1.11, against it 0.92 / 0.91. Not for 4H, Asia Sweep, Market Stretch, RSI Fade, structure, R, AMD, morning setups.
- **One extra rule for 15 method + timeframe pairs** (shown under the method; follows the 4H trend guard switch). Kept only where it held in all three
  test periods. Examples, SL before -> after: Breakout 30M 117 -> 55, Inside-Bar 1H 145 -> 79, Momentum Thrust 30M 133 -> 68, $30-$50 30M 156 -> 87.
- EA Watcher and Flag Breakout tested on history: EA Watcher earns nothing on 5M-1H (PF 0.96-1.03 on the newest data); Flag 15M / 30M are GOOD.
- **Test grade on every Analyze Trade button** (GOOD / WEAK / LOSES) and one button that switches ON only the GOOD ones.
- **Near-TP profit lock** (default ON, EA + Analyze results): at 90% of the way to TP the SL moves to +50% of the target. Result "LOCK".
  Net almost unchanged (46,291 -> 45,598); moving the TP $1-$3 closer earned less.
- **Break-even default +1.5R** (was +1R, which cost 25% of the tested net). A value you set yourself is kept.
- Analyze results now pay the spread ($0.40 each), in the Windows app too.
- SENT orders get their real TP / SL in the signal log (from closed candles). The EA keeps the two-letter tags (BR TE LO NO CE TR DN FL):
  before, those trades were logged as MANUAL / no tag.
- **NEWS tab + card in Analyze** (default OFF, demo only): NFP, CPI, FOMC, PCE dates, countdown, what can happen, two-sided order setup.
  The EA (tag NW) places BUY STOP / SELL STOP 5 s before the release, checks every 10 ms, removes the other side on a fill,
  unfilled orders after 15 min, open trades after 4 h. Test ($5 away, SL $8, 2R, $3 cost): NFP PF 4.73 (15), CPI 1.97 (16), FOMC 0.51 (10, OFF).
- **World news feed** (News tab and Analyze): FXStreet + Federal Reserve headlines by topic (Trump, Fed, tariff, war, US data, dollar, oil, gold)
  with a simple "often up / often down" label. For reading only: headlines never open or stop a trade.
- AMD + iFVG and break-even switches reach the EA at once (before: up to 20 minutes).
- Not compiled in Xcode or MetaEditor here. Tests: tests/guards, tests/news (EA block against a simulated broker).

## 4.15.0 / Bridge v3.60: break-even at +1R for app + Analyze trades
- Analyze Trade card: **Break-even at +1R** (default ON, 0.5-3R). The EA moves the SL to entry + $0.30 once a trade is that many R
  in profit (R = its own stop distance), every 0.5 s, phone asleep or not. Covers every EA-magic position except Level Scalper (P),
  Small Trend (E) and Backtest Picks with their own beR. Manual trades are never touched. EA inputs InpBeAllOn / InpBeAllR.
- Why: in Dec, 6 of 16 app SL trades were +0.5R or more in profit first (3 reached +1R) before falling back to the full stop.

## 4.14.0: the six backtest-report winners in the Analyze tab
- New Analyze strategies (rows in the Analyze Trade grid, every timeframe its own ON / OFF, default OFF, no backtest gate):
  Break & Retest (1H), 4H Trend + EMA 9/21 Cross (1H), London Open Range Breakout (15M), NY Opening Range Breakout (15M),
  FVG 50% (CE) + 4H Trend (15M, LIMIT order at the gap middle, 4 h expiry), Triangle / Pennant Breakout (15M).
  Rules = research/backtest-2026-12-20 (report 2026-12-20: PF 1.25-1.41, 150+ trades each, profitable in both halves).
- Order tags BR / TE / LO / NO / CE / TR (Analyze Trade orders, the EA's caps and hours are not applied to them).
- Confirmation kind "limit": the setup's entry is the limit price, not the candle close.

## 4.13.0 / Bridge v3.59: AMD + iFVG trend filter timeframe
- Card: Trend filter switch + picker **1H / 15M / 15M + 1H** (EMA 50 vs 200; "15M + 1H" = both must agree). EA input InpAfTrendTf.
  The Analyze tab uses the same choice.

## 4.12.0: AMD + iFVG in the Analyze tab
- AMD + iFVG is an Analyze strategy (same rules as the EA's tag F, card settings: TP R, Max SL, H1 trend switch): boxes on the chart,
  results in the Results log, a row in the Analyze Trade grid (5M-4H, default 15M). Analyze Trade orders go out with tag F
  (shares the EA's F position limit, so the EA and Analyze can't both open the same setup beyond that limit). No backtest gate.

## 4.11.0 / Bridge v3.58: AMD + iFVG only mode + demo / live switch
- **Only AMD + iFVG trades** (default OFF): the app and the EA refuse every other entry (any tag but F, Level Scalper pending orders).
- **Demo / live mode** (default DEMO only): on a real account the EA blocks AMD entries until "LIVE allowed" is ON.
- EA inputs InpAfOnly / InpAfAllowLive; the app's card overrides them.

## 4.10.0 / Bridge v3.57: AMD + iFVG (tag F, runs in the EA)
- New Signals card **AMD + iFVG** (default OFF), EA-side so it trades while the phone sleeps. Once per closed 15M bar the EA looks for:
  Accumulation (16 bars sideways, 0.8-3.5 ATR) -> Manipulation (sweep above the high / below the low by 0.1 ATR, no new extreme since)
  -> Distribution (close through the range middle) -> iFVG (the Fair Value Gap of the push into the sweep is closed through)
  -> FIRST retest of that gap closing away from it = market entry. Optional H1 trend filter (EMA 50 vs 200, default ON).
  SL beyond the sweep + 0.1 ATR (skipped when wider than Max SL, default $20), TP = RR x risk (default 2R). Each sweep trades once.
  Lot, max positions (1-4) and trading hours on the card. Taken and blocked signals go to the app with the reason.
- Follows Analyze only / Analyze Trade: switched off in the EA while those are active.

## 4.9.1 (67): Flag Breakout + 4H trend filter
- Flag Breakout now trades only with the 4H trend (last closed H4 candle vs its EMA50): BUY flags above it, SELL flags below.
  XM test 2026-12-17 on 30M: older data PF 1.33 -> 1.35, newest data PF 1.45 -> 1.84, biggest drop $294 -> $223, fewer trades (95 -> 66).
  Needs 60 closed 4H candles (else it waits). App only, EA unchanged.
- Analyze Trade: **4H buttons** added (default OFF). XM test (test Jun-Nov 2026): Donchian 96 4H PF 3.14 (12 trades; older data 2.27),
  $30-$50 Trend Move 4H PF 1.93 (24; older 1.71), Flag 4H lost on the older data (0.83).

## 4.9.0 (66): Analyze Trade 15M / 30M / 1H (Analyze tab, default OFF)
- New card **ANALYZE TRADE 15M · 30M · 1H** above Auto Pick. Each method has its own 15M / 30M / 1H ON/OFF chip (with its
  TP / SL count of the last 14 days). A switched-ON method + timeframe sends EVERY confirmed Analyze signal to MT5 at once,
  also when "blocked by backtest", with the Analyze SL / TP. 5M and 4H never trade from here.
- These orders skip: backtest gate, Max SL, Small SL, the method card switch, the app's max positions per method, the app's
  trading hours, "Analyze only", the 5-s spacing (they queue ~1 s apart). Still need Power, Auto Trade, MT5, valid SL / TP.
- The EA (unchanged) still applies its own max positions per direction (all strategies), max spread, its trading hours per tag,
  and fixed caps for tags H / E / G / A. A signal is sent once; old signals (older than one candle) or price already past SL / TP are skipped.
- New Analyze method **Donchian 96 Breakout** (tag DN): first close beyond the 96-candle high / low, stop 1.5 ATR, target 2R,
  no backtest gate. XM test 2026-12-17: 1H passed (test PF 1.47, 50 trades, every setting profitable); 15M / 30M lost. Trades only through
  Analyze Trade (its own 5M / 15M / 30M / 1H buttons).
- Signal log: Analyze Trade orders are logged as source **Analyze Trade** with the method name and timeframe, SENT or BLOCKED
  with why (Auto Trade OFF, MT5 not connected, price already past SL / TP, ...), followed to TP / SL like every app signal. EA refusals
  come in as EA REJECT as before. No manual trades in the Signal log.
- Analyze Trade card: **Analyze Trade only** switch (default OFF): while the card is ON, only Analyze Trade orders go out; every other
  app method is refused ("Analyze Trade only is ON") and the EA's own methods (EA Watcher orders, Gold R, Level Bounce, Level Scalper) stop.
- **Bridge EA v3.56** (install it): Analyze Trade orders (flag analyzeTrade) skip the EA's global Max SL, the Breakout / Small Trend
  stop caps, the per-method position caps, the method trading hours and the entry-gap check (InpMaxEntryDeviation): they fill
  at the broker price unless that price is already past the signal's SL / TP. Still checked: SL / TP sanity, max spread, max positions per
  direction (app setting, EA input InpMaxSameDirTotal = ceiling, 0 = off). Every other order is unchanged.
- Trade History: **Export app trades only** button: the trade CSV / summary without manual trades (+ the Signal log files).
- New Analyze method **Flag Breakout (bull / bear flag)** (tag FL): 2 ATR move over 10 candles, 2-candle pause (< 50% pullback), close
  beyond the pause with the EMA50 side; stop beyond the pause + 0.1 ATR, target 3R. Test: 30M PF 1.45 (95 trades); 5M / 15M / 1H about flat.
- Analyze Trade: **5M buttons back** (default OFF). 4H still never trades from there.
- Analyze **Results log is now one trading day per page** (arrows for older / newer days). The day rolls at 17:00 New York
  (= XM server midnight: 02:00 Dubai in winter, 01:00 in US summer time); the header shows that day's open / close time in Dubai and its
  own TP / SL / win % / net. Kept 21 days (was the last 50 rows). Filter buttons All / TP only / SL only.
- Smoother scrolling, every tab: only the open tab is built now (all 7 tabs were kept hidden on screen and redrawn on every
  1.5 s price update). A tab opens fresh when you switch to it. The Analyze scan keeps running on every new XM bar in the engine.
- Also: shared date formatters (lists made a new one per row on every 1.5 s refresh), Auto Pick / Analyze Trade
  stats cached until new results, the Analyze chart's missing-candle scan runs only when candles change.
- Scans on every new XM closed bar and every 60 s while the app is open (5 min in the background). Auto Pick unchanged.

## 4.8.0 (65): Daily learning upload (for the daily Claude learning run)
- Signals tab, under Trade History: **DAILY LEARNING UPLOAD** (default OFF). Every 6 h it saves learning-data/signals.csv,
  signals_summary.txt, trades.csv and analyze_results.csv to your private GitHub repo. Needs a fine-grained GitHub token
  (only this repo, Contents: Read and write), typed in the app, never in the code. "Save token + upload now" tests it.
- LEARNINGS.md: the learning run's long-term notes (market behaviour, method results, new method ideas, proposals).

## 4.7.0 (64): Signal log (every signal, sent or blocked, with why and TP / SL result)
- Every method's signal is logged: **SENT** (order went to MT5) or **BLOCKED** + the reason (gate red, Auto Trade OFF, max positions,
  Max SL, conflict, Sniper / Layers rules, …), plus orders the **EA refused** (EA REJECT + reason) and every **Analyze** tab setup.
- Each app signal is followed with the live price until TP or SL is touched (24 h = Expired), so blocked signals show if they would have won.
- Trade History → **Export CSV** now also shares Signals_<date>.csv (time, source, method, timeframe, side, entry, SL, TP, status,
  why blocked, result, ended, price move) and Signals_<date>.txt (TP / SL / TP % per method + status). Kept 120 days.
- Analyze tab: methods Auto Pick switched ON show as trading (no "blocked by backtest"), same as the order path.
- App only, EA unchanged (v3.55).

## 4.6.4 (63): Auto Pick picks the TP leaders per timeframe and takes the trades
- For each timeframe (5M, 15M, 30M, 1H, 4H) Auto Pick now switches ON the method(s) with the highest TP rate there
  (Min results, Min TP rate, net > 0), sets that timeframe on the card itself. New: **Methods per timeframe** (1-3, default 1).
- Methods Auto Pick switched ON skip the 1-year backtest gate (they were "blocked"); their recent TP rate is the check.
  Your own (manual) ON methods are unchanged and still use the gate.
- Min TP rate can go down to 30% (was 50%).
- New **TP LEADERS** list on the card: top 3 methods per timeframe with TP %, green when it qualifies.

## 4.6.3 (62): Auto Pick starts from the backtest
- Auto Pick card: **Fill from backtest (last N days)** replays the Auto Pick methods on every timeframe over the Look back period of
  the stored XM M5 history and adds the results to the Auto Pick counts, so methods can qualify at once after a fresh install.
  Runs by itself the first time the card opens with Auto Pick ON. Live Analyze results add on top; a new fill replaces the old one.

## 4.6.2 (61): battery (automatic, no setting)
- Screen stays on with Auto Trade only while charging; on battery it locks normally (trading keeps running in the background).
- Poll cycle: 1.5 s open (3 s in Low Power Mode), 8 s in the background / locked (12 s Low Power). Was 1.5 s always.
- Auto Pick background scan every 15 min instead of 5 when the app is not on screen.

## 4.6.1 (60): Auto Pick "Trades from" picker (Analyze only / Both)
- Analyze tab, Auto Pick card: **Analyze only** = while Auto Pick is ON only the methods it switched ON send orders; every other
  option is refused in the order path, and the EA-side Level Scalper, Level Bounce and Gold R are switched off in AI_CONFIG
  (EA Watcher = alerts only). Switching Auto Pick OFF or picking **Both** puts everything back as you set it.

## 4.6.0 (59): Analyze Auto Pick (TP methods) + Analyze results export
- Analyze tab, under the chart: **AUTO PICK TP METHODS** (default OFF). Counts the Analyze paper results per method + timeframe
  (kept 90 days, not only the last 50) and, for methods whose best timeframe has Min results (5) with Min TP rate (60%) and net > 0
  over Look back (14 days), switches the method ON on its card and sets that timeframe. It switches them OFF when they stop qualifying.
  Each method has its own Allow switch. A method you switched ON yourself is never changed. Covers the Backtest Picks + Volume spike,
  Momentum, Simple Breakout, EMA 9 cross. While ON, the Analyze scan also runs every 5 min with the tab closed (app open).
  Orders still go through the normal path (Power, Auto Trade, MT5, max positions, backtest gate, trading hours).
- **Export Analyze results (CSV)**: every logged Analyze result (time, method, timeframe, TP / SL, side, $ move) + the Auto Pick log.

## 4.5.0 (58) / Bridge v3.54: trade history export (past + future trades)
- Signals tab, under the Level Scalper: **TRADE HISTORY** card.
  - **Get past trades** (7 / 30 / 90 days / 1 year / All): the EA reads MT5's deal history and sends every closed trade of this EA
    (plus manual gold trades) in TRADEHIST messages (~20 trades each, read-only, max 80 messages a day: InpTradeHistDailyMax).
  - **Keep adding new trades** (default ON): every 30 min while the app is open it asks for the trades closed since the newest stored one.
  - **Export CSV**: shares TradeHistory_<date>.csv + a summary .txt (by strategy, by how it closed, by open hour, by side).
    Columns: position, strategy tag + name, symbol, side, lot, open / close time (Dubai) and price, minutes open, initial SL / TP,
    SL / TP at close, closed by (SL / TP / EA / MANUAL / STOPOUT), price move, profit, swap, commission, net, WIN / LOSS,
    best / worst move while open, open hour, weekday.
  - Best / worst move is recorded by EA v3.54 for trades opened from now on (older trades leave those columns empty).
- Stored on the phone (merged by MT5 position id); "Clear stored history" deletes only the phone copy.

## 4.4.1 (57): your own ntfy topic, NEW webhook secret, paid ntfy token and Gemini key are in the code (repository is private)
- App: topic, the new webhook secret and the paid ntfy access token are the defaults. An app that still has a placeholder or the OLD
  secret saved switches to the new secret on start; an empty ntfy token is filled in. Your own typed values are otherwise kept.
- EA (still v3.53): InpSecret = the new secret, InpNtfyToken = your paid token, InpGeminiApiKey = your Gemini key.
  App and EA must use the same secret: install both.

## 4.4.0 (56) / Bridge v3.53: trading hours per method, Asia Sweep, morning preset
- **Trading hours on every method card** (next to "Only trade when backtest is green"): All day (default, as before) / 04:00-11:00 /
  Custom (30-minute steps, over midnight allowed), Dubai time, plus **"Close trades at the end time"**.
  - The app sends no order of that method outside its hours; the EA (v3.53) refuses every order of that tag outside them too
    (app methods, EA Watcher A, Gold R, Level Bounce), and the Level Scalper keeps no pending orders outside its hours.
  - Close at end: once the time is outside the window the EA closes that method's open trades and deletes its pending orders
    (checked every 2 s, a failed close is retried every 15 s). Dubai = UTC+4 all year, from the MT5 GMT clock.
  - The in-app backtest keeps only the trades that opened inside each method's hours, so the green / red gate judges the hours you
    trade; it re-runs 4 s after a change. (EA Watcher's own EA replay is not filtered.) The morning setups keep their fixed times.
  - Gold R Sniper and Gold R Breakout share one EA tag (R), so they share one hours setting.
- **New pick: Asia Sweep (tag 2)**, from the 04:00-11:00 Dubai backtest (research/session-0411): range = high / low from the gold
  open to 04:00 Dubai; from 04:00 to 11:00 a candle wicks beyond it and closes back inside (red at the high = SELL, green at the low =
  BUY), first sweep per side per day, stop beyond the wick + 0.1 ATR, target 3R, default 30M, 04:00-11:00 with close at 11:00.
  30M unseen data: PF 1.30 closing at 11:00 (245 trades) / 1.39 holding (240), all 4 years profitable; 15M lost. Tag 2 is reused
  from Structure 30M (removed in 3.2.39); the EA's break-even works for it. Checked: the numpy reference reproduces the research
  signals exactly (M15 86/86, M30 136/136) and the picks parity test now covers it.
- **Morning preset** (Backtest Picks): one tap sets 04:00-11:00 and the tested timeframe on $30-$50 Trend Move 1H, Inside Bar 30M*,
  Higher-Low / Lower-High 5M*, Momentum Thrust RSI 60/40 5M, Pullback Scalp EMA21 5M*, Asia Sweep 30M* (* = close at 11:00). It does
  not switch anything ON. "All day for all" puts every method back to all day (Asia Sweep stays 04:00-11:00).

## 4.3.0 (55) / Bridge v3.52: early cancel for unfilled limit orders (each ON / OFF)
- Connect tab, under Limit Entry, "Early cancel":
  - **Cancel if price runs away** (default OFF, $0.50-50, default $3): a BUY limit is deleted when the ask rises $X above it, a SELL
    limit when the bid falls $X below it, without filling. Checked by the EA every tick.
  - **Cancel on opposite signal** (default OFF): when the SAME method (same order tag) sends an order the other way, the EA deletes that
    method's unfilled limits first, even if it then rejects the new order (max positions etc.). Other methods' limits are not touched.
    It acts when the opposite order reaches the EA: a signal the app does not send (backtest gate red, NOT TRADING) cancels nothing.
- Both are stored per order in the EA (kept after a restart) and apply to limits placed after they are switched on. The expiry timer
  and "price reached TP before the entry filled" still apply. Level Scalper orders are not affected (they follow their level).
- The EA cleans each order's stored limit settings once the order fills or is deleted.

## 4.2.0 (54) / Bridge v3.51: Limit entry per method, Level Scalper Stop or Limit, GOLDmicro lots in 0.10 steps
- **Limit entry on every method card** (under "Only trade when backtest is green"): Scalping, Small Trend, Breakout, the simple
  strategies, all Backtest Picks, Structure / PSAR / Supertrend and the morning setups. ON = pending LIMIT order at the signal price
  (pullback / expiry from the Connect tab, BUY limits on the ask side as in v3.50); OFF = market order. A method you never touched
  follows the Connect-tab switch, now called **"Limit Entry: all methods"**: flipping it sets every method at once (and clears the
  per-method choices). EA Watcher and Gold R place their own orders inside the EA, so they keep the EA's own setting.
- **Level Scalper order type** (bridge v3.51, its own card): **Stop (breakout, default)** = buy-stop a little below the nearest unbroken
  high, sell-stop a little above the nearest unbroken low, as before. **Limit (fade)** = buy-limit a little ABOVE the nearest unbroken
  low, sell-limit a little BELOW the nearest unbroken high (bets that the level holds). Same stop distance, trailing, max hold, news
  pause, spread cap and paper gate (the paper gate simulates the chosen order type). Switching mode deletes the other type's orders.
- **GOLDmicro lots:** the Level Scalper lot steps 0.10 at a time on GOLDmicro (0.10 lot is about $1 per $1 move; the card shows it), 0.01
  on GOLD / XAUUSD. Same for the Structure and morning-setup lot steppers and quick buttons. The EA still rounds every lot to the
  broker's minimum / step (GOLDmicro minimum 0.10), so a lower lot can never be sent.

## 4.1.2 (53) / Bridge v3.50: BUY limit orders fixed, limit pullback + expiry from the app
- **Bug fixed (bridge):** with "Limit Entry" ON, the app sends the entry as a BID-level price (XM bid / mid), but the EA placed the BUY
  limit exactly there. A buy limit fills on the ASK, a full spread ($0.40-0.55) higher, so every BUY limit needed price to dip a whole
  spread below the signal within 15 minutes; after a momentum signal that rarely happens and the order expired unfilled. SELL limits were
  fine. Bridge v3.50 places the BUY limit at entry + the live spread when the order says "entryRef":"BID" (app 4.1.2 always does).
  If the price is already at or better than the signal price, it still fills at market (unchanged rule).
- **App (Connect tab, under Limit Entry):** "Pullback before entry" ($ better than the signal price, 0-20, default 0) and "Delete unfilled
  limit after" (5-1440 min, default 15). Sent unsigned with each LIMIT order (limitOffset / limitExpiryMin); the EA keeps each order's own
  expiry (also after a restart). The bridge input LimitExpiryMinutes stays the default for older apps.

## 4.1.1 (52), app only (Bridge stays v3.49): backtest gate on / off for all methods at once, all tests green
- Every method already had its own "Only trade when backtest is green" switch on its card (Scalping, Small Trend, Breakout, EA Watcher,
  the simple strategies, all Backtest Picks, Structure / PSAR / Supertrend, Gold R, the morning setups) and in the Backtest tab.
  New: **All gates ON / All gates OFF** in the Backtest tab (with an "N/M ON" count) and **Picks gate ON / OFF** in the Backtest Picks
  section. Same storage as the card switches (bt_gate_<method>); the EA Watcher gets it with the next config message.
  Gate ON = a red / stale / missing backtest blocks that method's orders (the signal still shows as NOT TRADING); OFF = it trades on every signal.
- CI: the 3.2.34 equivalence step skips when the old commit is not in the history (fresh repository); the backtest grid harness knows the
  picks; EA version checks expect 3.49. Both jobs (parity + picks) pass, and the strict MQL5 lint reports 0 errors.

## 4.1.0 (51) / Bridge v3.49: LEVEL SCALPER (tag P, runs inside the EA, own card in the app)
- **How it works (EA, every 250 ms):** finds the nearest UNBROKEN swing high above and swing low below price on the chosen level timeframe
  (fractal 2 + 2, closed candles; "unbroken" = no later candle traded beyond it), places a buy-stop a little below the high and a sell-stop a
  little above the low, puts a tight stop on the fill and trails it. Distances are multiples of R = the level timeframe's 24-candle average
  range (defaults: order 0.10 R before the level, stop 0.10 R, trail 0.10 R, never under $1.00), max hold 60 min, max spread $0.60, no
  orders in the 17:00 New York pause or 15 min around high-impact USD news. Pending orders move at most every 5 s.
- **Level timeframes:** 5M, 15M, 30M (default), 1H, 4H, Daily, Mixed (15M + 1H + 4H).
- **Self-check (ON by default):** the EA paper-trades the same orders on live ticks (results kept in MQL5/Files/XAUGoldPro_scalp_paper.txt,
  last 300) and sends real orders only while the last 50 paper trades have PF >= 1.30. Self-check OFF = real orders at once (demo / tester only).
- **App:** new Level Scalper card on the Signals tab (ON/OFF, level timeframe, lot, max positions 1-4, the three R distances, minimum
  stop, max spread, max hold, news filter, self-check N + PF, alerts). Sent on AI_CONFIG as unsigned sc* fields (like lb* / st*); Power OFF
  sends scOn = false. Fill alerts (SIGNAL, tag P) and close alerts (CLOSED with P/L) from the EA. Tag P is shown as LEVEL SCALPER.
- **Bridge v3.49:** the EA timer now ticks every 250 ms; the old work (ntfy poll, strategies, streams) still runs every InpPollSeconds.
  New inputs InpScalp* (start state OFF). Scalper stop orders are excluded from the LIMIT expiry / cleanup. Open scalper positions keep
  trailing after the switch goes OFF. In the Strategy Tester it uses the tested symbol and only the inputs (no app, no alerts).
- **Research (research/backtest-2026-12/scalp_bt.py):** on 1-minute candles the result depends on the unknown path inside each candle:
  every level timeframe loses with the pessimistic path (PF 0.1-0.6) and wins hugely with the optimistic one (PF 2-17); with $2-5 stops both
  give about PF 0.6-1.4. Not decidable on candles: test with MT5 "Every tick based on real ticks" and on demo.

## 4.0.0 (50) / Bridge v3.48: BACKTEST PICKS (11 new strategies, every one with its own switch), EA break-even per pick, Gemini fix + test button
- **Backtest Picks** (Signals tab, new section above Simple Strategies; Analyze; Backtest tab rows; results log): 11 strategies from the fresh
  2023-2026 XM backtest (BACKTEST_PICKS.md): $30-$50 Trend Move [6], Higher-Low / Lower-High [7], Inside-Bar [8], Trend EMA cross [0]
  (50/100, 50/200, 20/50, 9/50, 9/21), Order Block BSL/SSL [O], Market Stretch [Z], Momentum Thrust [I] (RSI 60/40, burst), Pullback Scalp [T]
  (EMA21, Bollinger, EMA9), Candle [9] (engulfing, pin bar), RSI Fade [U], S/R Scalp [Y] (bounce, breakout). Losing ones are included on purpose
  (grade shown on each card) so they can be tested; the backtest gate (ON by default) keeps a red one from trading.
- Each card: ON/OFF (all OFF by default), grade + study numbers, stop / target text, timeframe picker, version picker (where a pick has versions),
  **break-even switch** (+1R by default; ON by default only for Higher-Low / Lower-High, where it helped), backtest line and gate switch.
  "All picks ON" / "All OFF" buttons (only the switches; Power / Auto Trade / gate / caps still decide).
- **Same code everywhere** (Sources/NewStrategies.swift): the live engine, Analyze and the phone backtest call one `evaluate` on the last
  300 closed XM candles. Picks fire on the signal candle itself (new Confirmation kind "instant", no confirmation candle, like the research
  backtest), then one setup at a time until SL / TP / 24 h (SetupLock). Fixed $ and EMA20 targets travel as `tpDist`.
- **Orders**: same path as the simple strategies (tag, cap 1, Connect lot, global Limit Entry, Max SL, conflict check). New unsigned order
  field `beR` (break-even trigger in R); the EA moves the stop to entry + $0.30. No daily loss limit anywhere (as requested).
- **Gemini (bridge v3.48)**: the API key now goes in the `x-goog-api-key` header (not the URL), 20 s timeout (8 s can be too short for Gemini 3.x and then fails closed),
  `maxOutputTokens` raised (a thinking model can use 80 tokens before answering), the agree / confidence answer is parsed tolerantly
  (spaces, 0-1 confidence), and every failure now prints the reason (HTTP code + Google's message + what to fix).
  New **"Test Gemini on the EA"** button on the EA Watcher card: the EA makes one tiny call and posts "Gold GEMINI_TEST: OK / FAILED: why".
- **Bridge v3.48**: tags 0 6 7 8 9 O Z Y U whitelisted (I T already were), `PkManageBE()` (timer + tick), `GEMINI_TEST` command, version line.
  Inputs, magic number, topic, secret and signature are unchanged. Recompile with F7 and re-attach.
- Tests: tests/picks (Swift `evaluate` for every pick and version vs an independent numpy reference on the bundled XM seed) as its own
  GitHub Actions job; tests/backtest/run_confirm_test.sh now also runs the picks. Version 4.0.0 (50) for the app and the widget.

## 3.2.42 (49) / Bridge v3.47 unchanged: Small SL switches, Auto TF limited by Max SL, full WHY NO TRADE list
- **Small SL research** (tests/smallsl, report /workspace/winrate-study/SMALL_SL.md): every method x timeframe x 17 stop variants (cap $5/$10/$15/$20 shrink or skip, 0.75/0.5/0.33/0.25 x stop under $20), 365 days XM, 0.60 spread + 0.10 slip per side, 70/30 out-of-sample. Pass = max SL <= $20, green, OOS PF >= 1.0 (>= 5 OOS trades).
- **Small SL switch** (default OFF) on the card of every method with a passing variant (Scalping, Small Trend, Breakout, Volume, Momentum, Simple Breakout, EMA 9, Structure D1+H1, D1>M15, Supertrend). The same SLVariant is used by the live order (from the entry, TP scaled = same R), the backtest replay and the gate; switching re-runs the backtest. PSAR: "Small SL tested: not profitable". Gold R passed but runs in the EA: shown, not switchable (EA unchanged).
- **Auto TF** picks only timeframes whose median backtest SL <= Max SL (Max SL > 0); none qualifies = keep the current one. Hysteresis unchanged.
- **WHY NO TRADE?** lists every enabled method with its blocker: Auto Trade off, gate red, Max SL skip (median SL > cap), session hours, Allow trades off, cap full, or ready.
- Scalping card text updated (Normal / Bounce were removed).

## 3.2.40 (47) / Bridge v3.46: three MORNING setups (watch only, optional trading), one gate period, auto timeframe, daily backtest, Analyze selector
- **Three morning setups** (Sources/WatchOnly.swift, pure; tags J K Q), all times Dubai (UTC+4), window 04:00-11:00. Default: **WATCH ONLY**, they never trade until the card's "Allow trades" switch is ON.
  - **Morning Fade 3h (J), default 1H:** at the closes 04:00-07:00, if |close - close 3 bars earlier| >= 1.5 x H1 ATR(14) and the previous bar did not qualify, trade AGAINST the move. Entry = next M5 open, SL = 2 x M5 ATR(14), no TP (2R reference line only), time exit 07:30.
  - **Tokyo 30-min follow (K), default 5M:** at 04:30, if |price - the 04:00 open| >= 0.5 x H1 ATR(14), trade WITH the move. Entry = 04:30 open, SL $5, no TP (2R reference line), time exit 11:00, one per day.
  - **Stretch fade from 00:00 (Q), default 15M:** closes 07:00-10:45, if |close - the 00:00 open| >= 2 x H1 ATR(14) (first trigger per side from 04:30 only counts if it is at 07:00 or later) and it agrees with the H1 trend (EMA50 vs EMA200), trade back toward the 00:00 price. SL = 3 x M5 ATR, time exit 60 min after entry, never later than 11:00.
  - Each card has: watch switch, **Allow trades** (default OFF), a timeframe picker (5M / 15M / 30M / 1H, default = the researched one), Auto timeframe row, its own lot (default = the Connect lot), the backtest gate switch, 365-day numbers of the chosen timeframe.
  - **Allow trades OFF (default):** executeMT5Trade refuses J / K / Q as its FIRST check (MorningTrade.orderBlock, before Power / Auto Trade / gate / cap, test orders included). Tags starting with "W" stay refused for good.
  - **Allow trades ON:** the order uses the normal path: Master Power, Auto Trade (the app never switches it), MT5 connected, the position limit, the card's backtest gate, the conflict check, the combined same-direction cap (also enforced by the EA) and the card's lot. The SL goes with the order; there is no TP, so a far backstop TP (10 x the stop distance) is sent because the EA needs one. The time exit is the existing signed CLOSE_TAG, retried once a minute until every account accepted it (gives up after 1 h and says so).
  - **Bridge v3.46:** CleanTag whitelists J K Q (own slots, no breakeven) and HandleCloseTag accepts them; InpPollSeconds stays 12. (The AI Watcher's internal setup letters Q / K are a different thing: those orders still carry tag A.)
  - Backtest tab: three rows marked WATCH, **every timeframe is its own run** (5M / 15M / 30M / 1H). 365-day XM numbers (per 0.01 lot, XM spread): Fade 1H 112 trades PF 1.74 net +$428; Tokyo 5M 74 trades PF 2.53 net +$424; Stretch 15M 21 trades PF 2.02 net +$39 (few trades: paper trade first).
- **Signals stay visible when trading is off (all methods):** if a method's switch is OFF, Auto Trade is OFF, Power is OFF or the backtest gate is red / stale, its setup is still drawn in the Analyze tab with entry / SL / TP and a status, marked **NOT TRADING** (held by the gate) or **WATCH** (morning setups with Allow trades OFF); orders are still blocked. Such setups never count as a conflict.
- **Analyze chart:** the "N setups" counter counts every active setup (watch / not trading included). Each is numbered 1, 2, 3 on the chart and in the list below it; watch / not-trading setups use dashed lines. **Setup selector** (chips above the chart): "All" plus "1 Fade 3h", "2 Supertrend H4" ..., watch ones marked "watch". Picking one shows ONLY that setup's entry / SL / TP lines and label. Default = the first setup (not All); the last pick is remembered (key analyze_setup_pick); a pick that is gone falls back to the first.
- **One backtest period for the gate:** the period picker of the Backtest tab (1d / 3d / 7d / 10d / 30d / 90d / 1y, key bt_gate_period_days, default 1y) is the lookback of the "Only trade when backtest is green" switch of EVERY method (it overrides the old per-method periods). Warning under the picker: "Gate uses this period. Short periods (under 30d) often have fewer than 10 trades, so the method stays red and won't trade."
- **Daily backtest refresh:** the whole backtest (all methods, the three morning setups) re-runs by itself once per new Dubai day: on the first poll / foreground after 00:00 Dubai (the poll loop also crosses midnight while the app stays open) and on app open when the last run is 24 h old or more. One catch-up run is allowed when the run used candles that ended more than 2 h before it and newer ones arrived (at most once an hour). Auto-run default is now Daily (1 h / 4 h still selectable). The gate (green / red) and Auto timeframe read the fresh rows right after the run. The Backtest tab shows "Last backtest: <date time> Dubai".
- **Tests:** tests/watchonly (source guards, EA static check, synthetic rules, MorningTrade decision / lot / timeframe / time exit, daily refresh, auto timeframe, gate period, morning log, 12-timeframe-setup parity with an independent Python reference), tests/analyze (signals visible when trading off, selector). The older suites' scripts now also compile WatchOnly.swift.

### Morning watch log (3.2.40)
- Pro tab, under the watch-only cards: "Morning watch log 04:00–11:00". It records every signal of the three watch-only setups (and only those): date, setup, signal timeframe, mode (Watch = no order, Traded = an order was sent), direction, signal time (Dubai), entry, SL, TP (the fade's TP is a 2R reference), result (TP / SL / Time exit 11:00 / Open), exit time, exit price, $ per 0.01 lot and R.
- Summary rows per setup and total: trades, win%, PF, net. Persisted on the phone (UserDefaults), 120 days kept (at least 90).
- Signals are recorded whenever the Analyze tab refreshes (history is replayed, so a morning you did not watch is still logged) and when you tap Update.
- Export button: share sheet with MorningWatch_YYYY-MM-DD.csv and MorningWatch_YYYY-MM-DD.txt (summary). No account number, topic or secret is in the log or the files. No order, config or message is sent.
- Tests: tests/watchonly/main.swift (record / update OPEN to closed, TP / SL / time exit, R, stats, CSV columns, text summary, no secrets, retention).

### Auto timeframe (3.2.40)
- After every backtest run (and every EA backtest result) the app backtests every allowed timeframe of each method that has a timeframe picker, over the chosen period: Small Trend, Breakout, EA Watcher, Volume spike, Momentum, Simple Breakout, EMA9 Cross.
- It picks the highest PF among the GREEN timeframes (PF >= 1.0, net > 0, >= 10 trades) and switches the card timeframe, which also updates the timeframe sent to the EA. Ties: higher net, then the smaller timeframe.
- Hysteresis: it switches only if the new PF beats the current one by 0.10 or more, or if the current timeframe is no longer green. If no timeframe is green it keeps the current one (the gate blocks as usual).
- Fixed methods stay fixed: Structure D1+H1 and D1>M15, PSAR+EMA200 H4, Supertrend H4, Gold R Sniper 4H / Breakout 1H, Scalping (15M trend / 5M entry, no picker) (the three morning setups have their own picker).
- Open positions keep their original tag and timeframe; only new signals use the new timeframe.
- A global "Auto timeframe" switch in the Backtest tab (default ON) and an "Auto TF" switch on each card (default ON). Tapping a timeframe by hand turns that card's Auto TF off.
- Each card shows "Auto: 15M (PF 1.42, 30d)" and the time of the last switch. Every switch is written to a persisted in-app log (shown in the Backtest tab, last 60).
- Tests: tests/watchonly/main.swift (selection, hysteresis boundary 0.10, current red, none green, ties, infinity PF, log, gate period).

## 3.2.39 (46) / Bridge v3.45: fewer methods, one same-direction cap, 12-month backtest gate
- **Removed** (app UI, live engine, Analyze, Backtest tab, Pro tab): Normal (and Layers / Fast Layers), Bounce, Sniper, Level Bounce, the seven Pro patterns (Silver Bullet, Unicorn, Turtle Soup, AMD, Wyckoff, QM, SMC), EMA Trend [T], RSI cross [I], Structure 30M [2].
  - Their saved switches are ignored: the engine switches are constant OFF (the old "normal_mode_enabled", "layers_mode_enabled", "fast_layers_enabled", "bounce_mode_enabled", "sniper_mode_enabled", "level_bounce_enabled" and "pro_*" keys are never read), the removed cases are left out of every strategy list (NewStrategy / StructStrategy / ProStrategy / AnalyzeStrategy / BTMethod, so they are not polled, analyzed or backtested), and the order path refuses the tags N B P L F X G I T 2 even if something still asks ("NOT sent: this strategy was removed in 3.2.39"). Manual TEST orders are not affected. Auto Trade is not touched.
  - The enum cases and the pure rule files stay (old saved data; Scalping shares the classic rule code), so the tests and the EA protocol are unchanged.
- **Level Bounce in the EA:** disabled (LbEvaluate returns at once; the app's lbOn is ignored; its backtest replay is skipped). The inputs and AI_CONFIG fields stay, so older apps still parse.
- **Kept:** Scalping, Breakout, Small Trend, EA Watcher (+ Gemini confirm), Momentum, Volume spike, Simple Breakout, EMA9 cross, Structure D1+H1, Structure D1>M15, PSAR + EMA200 H4, Supertrend H4, Gold strategy R (Sniper 4H / Breakout 1H).
- **Tabs (UI move only; same switches, settings keys, tags, saved values and logic):**
  - **Pro tab:** Structure D1+H1, Structure D1>M15, PSAR + EMA200 H4, Supertrend H4 and a new **Gold strategy R** card (switch = the existing gold_strategy_enabled, mode picker Sniper 4H / Breakout 1H = gold_strategy_mode_v2, backtest-gate switch, status). The old Pro readiness / order settings / recent Pro signals sections are gone (no Pro patterns left).
  - **Signals tab:** Small Trend, Breakout, Scalping, EA Watcher (+ Gemini switch) as before, plus the four simple methods (Momentum, Volume spike, Simple Breakout, EMA9 cross) moved here from the Pro tab.
- **Analyze + Backtest tabs match the method list:** removed methods are gone; every kept method has its Analyze setups / SL-TP results and its own Backtest row (12-month gate), including the new **Gold R · Sniper 4H** (4H column) and **Gold R · Breakout 1H** (1H column).
  - Gold R in the app is a pure port of the EA rules (Sources/GoldR.swift): same indicators (EMA seeded with the first bar, Wilder RSI / ATR / ADX), same windows (259 closed H4 / 259 H1 for the bias / 119 H1), same votes (consensus % from the Signals tab), stops 1 / 3 x ATR (sniper) and 3 / 6 x ATR (breakout), one position at a time. 4H = broker-aligned buckets (New York + 7 h, as XM) built from XM H1; Analyze uses the stored XM history + ABARS bars.
  - **Gold R follows the backtest gate** like every method: with its gate ON (default) and the row for the selected mode red / missing / stale, the EA gets goldStrategy = OFF (the card says why). On the XM export (365 d, XM spread): Sniper 4H 120 trades, win 33 %, PF 1.39, +$1357; Breakout 1H 108 trades, win 41 %, PF 1.42, +$1814.
  - New test tests/goldr/run_goldr_test.sh: indicator checks, H4 alignment, trade invariants, 365-day rows, and signal parity with an independent Python port of the EA functions (940 signals, 0 differences).
- **EA gold strategy (tag R):** only **Sniper on 4H** and **Breakout on 1H** remain. The app no longer derives the R mode from the Signals-tab modes (Normal / Scalping / Bounce / Sniper switches): it sends "sniper" + "4h" (setting gold_strategy_mode_v2, "breakout" = 1H). R still runs only when the gold strategy switch is ON (no UI switch in the app; default OFF). The EA itself refuses the modes normal / scalping / spike / liquidity / bounce (logs "mode was removed in v3.45", no entry) and forces Sniper to H4.
- **One combined cap (bridge v3.45):** at most N open gold positions + pending orders of this EA in the same direction, counting **every** tag (app orders and the EA's own trades: EA Watcher A, Small Trend E, strategy R, ...), any gold symbol, by magic + XAUGoldPro comment. A layered batch must fit as a whole. App setting **"Max gold positions per direction"** (Signals tab, Max open positions card, stepper 1-10, **default 3**), sent as AI_CONFIG "sameDirMax" (unsigned like goldLot, survives an EA restart). New EA input **InpMaxSameDirTotal = 10** is the ceiling: the EA uses the app value when it is lower, InpMaxSameDirTotal until the app has sent one, 0 = cap off. The per-strategy caps still apply on top.
- **Backtest gate lookback default 30 days -> 12 months (365 days)** for every gated method (app and EA). New "1y" choice in every lookback picker (1 / 3 / 7 / 10 / 30 / 90 days / 1 year). A lookback you picked yourself is kept.
  - App: the Backtest tab now replays 365 days (+ warm-up) of the stored XM M5 history (about 510-525 days: the bundled seed from 2025-07-03 plus the EA's BTHIST bars), so the full year is covered.
  - EA (EA Watcher replay): loads 367 days of M5 / M15 / M30 / H1 from the terminal (was 92). A year of gold is about 72,000 M5 bars, under MT5's default "Max bars in chart" (100,000). If the terminal has less M5 history, the 1y row uses what is there and the Experts log says how many days it had.
- **Audit fixes (Batch 1, checked against this code):**
  - App: **Simple confirmation** - the ~1.5 s live poll stepped the same closed candle again and dropped the waiting trigger (with a cooldown the trigger was never re-armed), so Simple methods with confirmation ON almost never confirmed. Stepping a candle twice is now a no-op (Confirmation.step, mem.processed); new test in tests/backtest/confirm_main.swift.
  - App: **central gold gate** - Simple (V M D C) and structure (1 3 4 5) orders were refused unless Gold Strategy was ON, and Gold Strategy ON let any tag through. The gate now asks the method's own switch (methodSwitchOn: A / X / H / E / R / simple / structure / Signals modes); Gold Strategy no longer bypasses it.
  - App: **Master Power OFF** now sends the EA a config with EA Watcher / Gold Strategy / Level Bounce / gold trading OFF (directly, up to 3 tries; the normal publish path skips while power is OFF). Open trades are not closed; offline or an ntfy 429 pause = the EA keeps its last config.
  - App: **structure CLOSE_TAG** (PSAR / Supertrend flip, D1>M15 structure exit) is marked done and the tracking dropped only after every account accepted it; otherwise "will retry in 1 min", for at most 1 h ("GAVE UP: close it in MT5 yourself").
  - EA: market order **no blind retry** - the retry without SL/TP runs only for an invalid-stops rejection with no fill evidence; a "not OK" result with a deal / filled volume / DONE is treated as filled and never sent again; other failures = "ORDER FAILED (no retry)".
  - EA: **partial fills** are logged loudly, the fill ack reports the real filled volume and the remaining layers are not sent.
  - EA: **wrong-position fallback removed** - the "newest EA position on this symbol" guess is gone; only the position identified by its deal / order ticket gets SL/TP and tag (else a loud "check MT5 now" warning).
  - EA: **unsigned CLOSE / CLOSE_ALL disabled** regardless of InpAllowRemoteClose (logged). Signed CLOSE_TAG and BREAKEVEN still work.
  - EA: **EA Watcher** - missing H1 / M30 EMA trend data now blocks (was: allowed); the vote runs only when no setup fires, both sides = no trade (live and replay).
  - EA: **Level Bounce limit TP** = InpLevelBounceRR x the limit stop (was a hidden 2R); the log shows the real RR (code fixed, but Level Bounce itself is disabled in v3.45).
  - EA: **Gold Strategy (R)** - stale-bar guard (only a bar closed less than min(1 bar, 30 min) ago may trade, e.g. not right after a restart); cooldown / daily cap count only placed orders and the app hears "traded" only then (else "blocked: order rejected").
- **Analyze tab showed only 5M (bridge v3.42):** since 3.2.35 the Analyze request refreshed only the SELECTED timeframe and left the others to bridge v3.43 LIVEBARS pushes. With bridge v3.42 (no LIVEBARS) the other timeframes went stale, were dropped after max(3 candles, 2 h), and because almost every strategy also needs XM 15M + 1H bars, results and candles showed only where fresh bars still arrived (5M). Now each Analyze request (ANALYZE, available since v3.41, so v3.42 works) also covers 15M, 1H and any timeframe close to going stale; app cap 60 requests a day (was 30), still at least 2 min apart.
  - Not changed on purpose: the ntfy topic / secret defaults (kept exactly as they were), Batch 2 items (risk %, Keychain, full signing), config-hash and direction-parsing items.
- Bridge: version 3.45. InpPollSeconds stays 12, the WebRequest list is unchanged.
- Tests (Linux): history, confirmation (+ repeat-poll test), backtest table (30 d and 365 d), classic replay parity, classic equivalence, structure parity, in-app numbers and Gold R (parity with the Python port of the EA) all pass.

## 3.2.38 (45) / Bridge v3.44: five structure / trend strategies (tags 1-5), own lot per method, strategy exits by close command
- **Five new strategies** from the win-rate study (Pro tab, below the six simple strategies; Analyze; Backtest tab rows; results log). Each card: auto-trade switch (**OFF by default**), its own **lot** (stepper + chips 0.01 / 0.05 / 0.10 / 0.20 / 0.50 / 1.00 / Connect; saved per method; 0.01-5.00, the EA still refuses anything above `InpMaxLot`), "Only trade when backtest is green" (**ON by default**, default lookback **90 days** for these five because they trade a few times a month), study numbers, status line.
  - **Structure D1+H1** [1] (1H): D1 trend from 3-bar fractals (HH + HL up, LH + LL down, else none; day rolls 17:00 New York, closed days only); BUY on the first H1 close above the last confirmed H1 fractal swing high while D1 is up (SELL mirror), entry next H1 open, stop = last H1 swing low − 0.1 ATR14 (skip < 0.5 or > 8 ATR), TP 2R, one position.
  - **Structure 30M** [2] (30M): own-trend BOS + EMA200, ATR zigzag 1.0 swings, 2R (the study's M30 cell; grid median PF 1.36, worst 1.05).
  - **Structure D1>M15** [3] (15M): D1 trend + M15 BOS, ATR zigzag 1.5 on both, structure exit (a close beyond the latest opposite M15 swing closes at the next open; original stop kept) (the study's cell; grid median 1.22, worst 1.01, 100 % of cells PF > 1).
  - **PSAR + EMA200 H4** [4]: SAR(0.02, 0.2) on closed UTC 4-hour candles, BUY = flip below price with close > EMA200 (SELL mirror), exit on the SAR flip back, safety stop 3 x ATR14, no target ("TP: trail (SAR)").
  - **Supertrend H4** [5]: Supertrend(10, 3) flip = entry, reverse on the next flip. The study has no stop; live orders carry a 3 x ATR14 safety stop (included in the in-app backtest).
- **Same code everywhere:** `Sources/StructStrategies.swift` (pure) is called by the live engine, Analyze and the Backtest tab. It reproduces the study's Python code trade for trade: 1,948 spot trades (2023-26) and 729 XM trades, 0 differences (`tests/struct/run_struct_test.sh`, `tests/struct/RESULT.txt`).
- **Bars:** XM only. 15M / 30M / 1H = the stored XM M5 history (last 200 days, aggregated) joined to the EA's ABARS bars; 4H = UTC 4-hour buckets of 1H (as the study; MT5's own H4 is broker-aligned); D1 = New York 17:00 days of 1H. No history / no fresh ABARS / a hole in the recent bars = no signal ("Waiting for ..."). The LIVEBARS lease now covers the simple and the structure strategies together.
- **Exits that are not a fixed SL/TP** (PSAR flip, Supertrend flip, D1>M15 structure break): the app sends a signed **CLOSE_TAG** (bridge v3.44) for exactly that tag and side when the exit candle closes (also late, when the app comes back from the background and the exit already happened). Their order carries the safety / structure stop and a far backstop TP (10 x the stop distance, the EA needs a TP); the card and Analyze show the TP as "trail (SAR)" / "trail (Supertrend)" / "structure break". If the app is not running when the flip happens, the position keeps its stop until the app is back.
- **Results log:** structure positions closed in the last 3 days are logged with outcome SL / TP / **Exit** (flip or structure exit, counted as a win or loss by its P/L).
- **Bridge v3.44:** order tags 1 2 3 4 5 accepted (own slots, cap 1 from the order), new signed action **CLOSE_TAG** (closes only this EA's gold positions with that exact tag 1-5 and side; untagged / other strategies / other symbols are never touched; uses the ticket-to-tag memory if the broker rewrote the comment), new input `InpAllowStrategyExit` (true). `InpPollSeconds` stays 12, the WebRequest list is unchanged. Not compiled here: F7 in MetaEditor. **Needed** for the five strategies: an older bridge turns tag 1-5 orders into untagged orders and ignores CLOSE_TAG.
- In-app Backtest-tab numbers on the XM export (Jul 2025 - 10 Dec 2026, XM spread, no slip): D1+H1 71 trades PF 2.03 +$2359; 30M 221 PF 1.57 +$2546; D1>M15 304 PF 1.66 +$2050; PSAR 84 PF 2.29 +$2151; Supertrend 49 PF 2.83 +$2715. Last 90 days: 13 / 36 / 62 / 20 / 11 trades, PF 3.42 / 0.98 / 1.84 / 1.38 / 0.95, so Structure 30M and Supertrend are currently **red** and their gate blocks orders.

## 3.2.37 (44), app only (Bridge stays v3.43): results log below the Analyze chart
- **Results log** under the chart card in Analyze: every closed confirmed setup (SL / TP / expired), newest first, last 50, saved across restarts. Each row: outcome badge (SL red, TP green, EXP grey), method, timeframe, BUY/SELL, entry / SL / TP, P/L in $ (price distance; expired = unrealised at the expiry close), Dubai date + time. A setup that was "Blocked by backtest" is listed with a small "blocked" tag.
- **Summary** at the top of the log: TP count, SL count, expired count, win % (TP / (TP + SL)), net $. Chip "5M only / All timeframes": by default the log shows the chart's timeframe.
- **Tap a row** to draw that closed setup (entry / SL / TP box, label with outcome) on the chart; it switches to the row's timeframe if needed. Tap again to hide.
- Replaces the single 12 h "Last:" lines under the chart header (3.2.36). The six new strategies (RSI, Volume, Momentum, Simple Breakout, Trend, EMA9) are included, since Analyze runs them through the same confirmation engine. A setup replaced by a newer one inside one refresh is logged too. The live XM price reaching SL / TP is logged right away.

## 3.2.36 (43), app only (Bridge stays v3.43): finished setups leave the chart, no candle across missing bars, red backtest = "Blocked"
- **Finished setups are removed.** When a confirmed setup reaches its SL or TP (by a closed candle after the signal, or by the live XM price before that candle closes) or expires, its SL/TP boxes, the SELL/BUY label and the SELL/BUY + Stop loss / Take profit card disappear. Only a small grey line stays under the chart: "Scalping · Last: SL hit −$14.00 at 05:50" (12 h). The next closed candle frees the slot for a fresh confirmed setup (unchanged rule). Same code for Analyze and the six new strategies (RSI, Volume, Momentum, Simple Breakout, Trend, EMA9); the Signals-tab status of the six no longer says "active" after the SL / TP.
- **Holes in the XM bars.** `BarGaps` finds missing candles inside the XM MT5 series while the market was scheduled open (weekend and the daily break are ignored). On a hole, on a LIVEBARS push that does not connect to the bars we hold, and when the app returns from the background with bars older than 2 candles, the app re-requests the FULL series (ANALYZE, read-only; at most one message per 45 s, 4 asks per hole, 80 a day, same publish gate) instead of only appending the latest bars. While a recent hole (last 150 bars) is unfilled no Analyze setup and no live signal of the six strategies is made from that timeframe ("Waiting for missing XM MT5 candles"); a stored setup keeps its memory and is resolved (SL / TP) as soon as the backfilled bars arrive. A hole the EA cannot fill (asked twice, full series arrived, still missing: broker holiday) stops blocking. The chart draws a hole as empty slots and the forming candle starts at the live price when candles are missing, so a candle is never stretched across a gap (this was the two giant 3744 -> 3781 candles).
- **Analyze: red backtest = grey "Blocked by backtest" card** (red = PF < 1.0, net <= 0 or fewer than 10 trades; also stale / no result) instead of a SELL / BUY card with boxes. It applies in Analyze even when the trade switch of that method is OFF (Analyze is view-only); the switch still controls auto-trading.

## 3.2.35 (42) / Bridge v3.43: XM prices only, signal at the candle close, full-screen chart, backtest switch on every method card
- **Bug fixed: Analyze showed a SELL "confirmed 04:00" at 3775.40 that the XM chart never reached.** 3775.40 is exactly the Yahoo GC=F (futures) 30M close of the 03:30 candle (open 03:30, close 04:00 Dubai); futures sit about $10-25 above XM spot (Yahoo 05:19 = 3776.80 vs XM 3754). The Analyze fallback feed (used while the EA's MT5 bars had not arrived, or when the live spot was 0 so nothing shifted it) produced the setup, and the stored "one signal until resolved" memory then kept it while the chart switched to MT5 bars. Now: Analyze makes setups only from XM MT5 candles (any other feed = "Waiting for XM MT5 candles", no setup), every stored setup is checked against the candles it is judged on (its entry must equal that XM candle's close, otherwise it is dropped), and the old stored memory is discarded (new keys).
- **The six new strategies read XM MT5 candles live** (before: Yahoo futures candles, about 10 minutes late and $10-25 above XM, so the rules fired at futures levels). No XM bars = no signal. Orders are priced from the XM bid (SL/TP = XM price +/- the strategy's distances); an order is skipped when the XM price is more than max(1.5 x stop, $6) away from the confirmation candle's close.
- **Bridge v3.43 LIVEBARS:** the app asks (70 min lease, renewed every 50 min while a strategy is ON) and the EA pushes the last 4 closed bars of the strategies' timeframes within about a second of every candle close, one message per close moment (max `InpLiveBarsDailyMax` = 100/day, inside the publish budget). The app evaluates the instant they arrive. Older bridges ignore the request: the app then asks with ANALYZE 25 s after the close (slower, max 120/day). Order delivery still goes through the EA's 12 s order poll.
- **Analyze chart:** taller (Tall 560 / Compact 400, menu), edge to edge, the latest candle sits just left of the price scale, the box runs from the signal candle to a few bars past the last candle (lighter, behind the candles), the box label can never be clipped, the zoom is only reset on a timeframe change. **Full screen** (portrait): arrows button in the chart header or double tap on the chart; pinch / pan; entry / SL / TP / stats overlay; X to close. Single tap still focuses a setup box.
- **"Only trade when backtest is green"** is now on every method card (Normal, Scalping, Bounce, Breakout, Small Trend, Level Bounce, EA Watcher, Sniper, the seven Pro cards, the six new cards) with a status line (green / red / stale + PF). Same storage as the Backtest tab; Level Bounce / EA Watcher still sync to the bridge.
- Tests: `tests/backtest/run_confirm_test.sh` now also asserts entry == XM confirmation close for every signal of the six strategies (954 signals) and that setups made on futures-level prices are rejected.

## 3.2.34 (41) / Bridge v3.42: backtest on the phone, backtest gate, six new strategies 
- **New Backtest tab (7th tab).** Replays every method with the same rule functions live trading uses (Normal, Scalping, Bounce, Sniper, Small Trend, Breakout, the 7 Pro strategies, the six new strategies) on 5M / 15M / 30M / 1H / 4H over 1 / 3 / 7 / 10 / 30 / 90 days: trades, win %, profit factor, net $. Level Bounce and the EA Watcher are replayed inside the EA (bridge v3.42) and shown from its BTRES message. Rows marked "not a live timeframe" cannot be traded on that timeframe.
- **Auto-run schedule picker:** "Every 1 hour", "Every 4 hours" (default) or "Daily". The choice is sent to the EA (AI_CONFIG `btPushMin`), which pushes the new closed M5 bars at that interval; the app re-runs the replay when they arrive (and at least once per interval). Manual Refresh stays, max 6 taps a day (Dubai day).
- **Green** = PF >= 1.0, net > 0 and at least 10 trades. **Per-strategy switch "Only trade when backtest is green"** (ON by default for every strategy; you can switch it off per strategy; the app never flips it for you): checks the row for the live timeframe at the chosen lookback (default 30 days). Fail closed with the reason shown: no result, a result older than 2 x the interval (Daily: 36 h; Level Bounce / EA Watcher: 2 x max(interval, 4 h), because the EA sends BTRES at most every 4 h), history ending more than 4 days ago, or no row. Level Bounce on 5M + 15M: each signal is checked against its own timeframe's row.
- **History:** bundled seed from your XM GOLD M5 export (2025-07-03 .. 2026-11-25, real spread, `BacktestData/`), the gap filled once by the EA (BTHIST, up to 30 days back, about 14 days), then the new bars at the chosen interval. Other timeframes are built from M5. "Import XM M5 CSV" replaces the seed with a newer MT5 export.
- **Six new strategies** (Pro tab, after the Pro cards, all OFF by default, own TF picker 5M-4H, ATR stop + R:R target, own gate switch, Analyze entries and chart boxes): RSI [I], Volume [V], Momentum [M], Simple Breakout [D], Trend EMA20/50 [T], EMA 9 Cross [C]. Defaults chosen on the first 2/3 of the data and checked on the last 1/3 (`tests/backtest/RESULT.txt`). RSI did not stay profitable in the check period: keep it OFF. Orders go through the same risk checks and execute path as Small Trend (max positions, lot, Auto Trade master switch).
- **Normal / Scalping / Bounce / Sniper rules moved to pure files** (`GoldMath.swift`, `ClassicRules.swift`, `SniperRules.swift`) with 0 differences vs the old inline code (`tests/classic/run_equiv_test.sh`) and vs an independent Python reference (`tests/classic/run_replay_parity.sh`). New Ubuntu CI job `backtest-parity.yml` runs these on branch pushes (it never builds the iOS app).
- **Bridge v3.42:** inputs `InpBacktestReplay` (true), `InpBtHistSend` (true), `InpBtPushMinutes` (240; 60 / 240 / 1440, the app's choice overrides), `InpBtHistDailyMax` (40). BTHIST sender (on request + only the bars new since the last push, max 1 message per 10 s, inside the publish budget / 429 pause), time-sliced replay of Level Bounce (5M + 15M) and the EA Watcher rules (live timeframe) with a `shift` parameter on the rule helpers (0 = unchanged live behaviour), BTRES at most every 4 h, backtest gates for Level Bounce and the EA Watcher from AI_CONFIG, order tags I V M D T C accepted. `InpPollSeconds` 12 and the WebRequest list unchanged. Not compiled here: F7 in MetaEditor.
- **Analyze: proper confirmation, no repainting.** Every method now goes WATCHING (small chip, no box) -> CONFIRMED on a later closed candle -> backtest check -> signal. Entry = close of the confirmation candle, SL/TP from the trigger's own risk/reward, computed once and labelled "Confirmed HH:MM Dubai". No new signal for the same setup until it resolves (SL first, then TP, or expiry); never from the forming candle. Old behaviour: level-type rules (close beyond the 20-bar channel, EMA/RSI state) stayed true and Analyze re-scanned every candle, so the setup moved each candle.
- **Backtest on every confirmed signal.** A signal that passes the gate shows its backtest stats (win %, PF, $) on the card/box. Failed or stale = "Held back - backtest red/stale", no tradeable box, auto-trade skips it and logs the reason (fail closed).
- **Conflict handling.** Confirmed + backtest-passed signals in opposite directions on the same timeframe within 6 candles = one "Conflict - no trade" card listing the methods; auto-trade skips the later one and logs "conflict" (the earlier one may already have traded).
- **The six new strategies use the confirmation rules live and in the backtest** (new defaults: RSI 1H 14/30, Volume 1H, Momentum 1H ROC10 0.6%, Simple Breakout 30M, Trend EMA20/50 15M session, EMA9 1H). Existing strategies' live auto-trade is unchanged (no "Require confirmation" switch in the app yet; the confirmed rules are tested in the backtest engine and shown in Analyze).
- **Not done in the EA:** Level Bounce and the EA Watcher run their own rules in the EA with no confirmation step and no conflict check; the EA only gets the gate default ON.
- Not exact in the replay: Gemini confirm / alerts only / layers are not replayed; account state and app-side tracking; the new strategies run live on Yahoo bars (10 min delay) but are replayed on XM bars; fills at the next M5 open, break-even at M5 resolution; Level Bounce limit entry replayed as a market entry; spread per M5 bar is an approximation.

## 3.2.33 (40) / Bridge v3.41: Analyze chart = TradingView Lightweight Charts, candles from MT5
- Analyze chart labels (same 3.2.33 (40), unreleased): no strategy names inside the plot any more. Only the focused setup shows labels: "Entry <price> · BUY/SELL" (yellow) on the entry line, "TP <price>" with "+$x" and "SL <price>" with "−$x" (two lines, inside the green / red zone). The TP amount is always shown as a profit (+) and the SL amount as a loss (−), for longs and shorts (the old "TP −$57.21" on a short is gone). The amounts are price distances, as on the old chart. The right price scale tags of the focused setup read "Entry", "TP" and "SL" with the price, in yellow, green and red. Labels are drawn above the candles. Above the chart there is a line with the focused setup ("Level Bounce · SHORT · R:R 2.0 · 6 bars ago", in the strategy's colour) plus tappable "+ name" chips for the other setups on the chart.
- Analyze chart simplified (same 3.2.33 (40), unreleased): only the focused setup's box is drawn (solid yellow entry line, thin green TP and red SL lines, faint box sides); the other setups' boxes and all in-plot price labels are removed. The chips in the name line above the chart still switch setups. The right axis shows exactly four tags: "SL <price>" (red), "Entry <price>" (yellow), "Live <price>" with the countdown under it (candle colour) and "TP <price>" (green). Overlapping tags are nudged apart vertically, keeping their price order; if the axis is too crowded the words are dropped and only prices are shown. New SwiftUI summary between the name line and the chart: "SELL at <entry>" / "BUY at <entry>" (red / green), then "Stop loss <sl> · −$x" and "Take profit <tp> · +$y", then "Now <live> · ±$z in profit / in loss" (sign correct for longs and shorts), or "Take profit hit" / "Stop loss hit" when a later candle or the live price reached that level.
- **New Analyze chart:** TradingView Lightweight Charts™ v5.3.0 (Apache-2.0), bundled in `ChartWeb/` (no CDN), in a WKWebView. Dark TradingView theme (#131722, green #26a69a / red #ef5350), pinch zoom and pan, crosshair with price / time labels, price scale on the right, dotted last-price line, last-price label coloured by the candle with a candle countdown under it (every second), header "XAUUSD · GOLD (XM MT5)" with live price and change / % vs the previous day's close (17:00 New York). TradingView logo + attribution line on the chart; `ChartWeb/LWC-LICENSE.txt` and `LWC-NOTICE.txt` ship in the app.
- **Position boxes like TradingView's long / short tool:** green entry-to-TP and red entry-to-SL rectangles from the signal candle to the right edge, entry line, label "Strategy · LONG/SHORT · R:R", Target / Stop amounts and axis labels for the focused box; other boxes are faded. Drawn by a series primitive, so they stay aligned while zooming and panning. Tap a box to focus it; Edit SL/TP drags the focused box's red / green edge. The zoom menu still sets the visible candles. The old Canvas chart code is kept (unused).
- Swift -> JS via `evaluateJavaScript` + JSON: full candle set only when the timeframe or the closed candles change; the forming bar with `series.update` on each live price; boxes / focus / edits separately.
- **Candles from MT5 (bridge v3.41):** the Analyze tab asks the EA (`ANALYZE`, unsigned, read-only) for closed M5 / M15 / M30 / H1 / H4 bars of YOUR gold symbol (e.g. GOLDmicro). The EA answers one `ABARS` message per timeframe (230-300 bars, same compact format as TFB). Only while the tab is open: the first time all 5, then only the selected timeframe when its bars are older than max(its length, 10 min); app cap 30 requests/day, 2 min apart, none while ntfy publishing is paused or the market is closed; EA cap `InpAnalyzeDailyMax` 40/day (20 on free ntfy.sh), 1 message per 10 s, same timeframe at most once per 2 min, inside the existing publish budget / 429 pause. Replies arrive through the normal topic poll (no extra polling; `InpPollSeconds` stays 12). Needs Power ON.
- Per timeframe the chart shows "Source: MT5 GOLDmicro · bars HH:mm Dubai" or "Source: fallback (...)" (the old GOLD24-7 / Yahoo history) when MT5 bars are missing or older than max(3 bars, 2 h). Times are MT5 bar open times shown in Dubai time. XM's 4H bars follow the broker server day, so their boundaries can differ from TradingView's.
- Live price: the MT5 bid from the newest ABARS message; between messages the app's live price plus the MT5 offset measured then (no extra traffic); otherwise the old source. The header shows which one.
- AI card text: "The EA decides with these fixed rules." (Gemini confirm OFF) / "The EA rules find the trade; Gemini must agree before an order is placed." (ON).
- Bridge v3.41 (from v3.40): new inputs `InpAnalyzeBars` (true) and `InpAnalyzeDailyMax` (40), `ANALYZE` command, `AnaTick()` on the timer. Nothing else changed (orders, AI, Gemini confirm, polling). Not compiled here: F7 in MetaEditor.

## 3.2.32 (39): "AI Watcher" renamed "EA Watcher" in the app (display only)
- The user-facing name of the AI watcher now follows the "AI + Gemini confirm" switch: OFF shows **EA Watcher 24/7**, ON shows **EA Watcher + Gemini**.
- Card header: "AI WATCHER 24/7 ON/OFF" is now "EA WATCHER 24/7 ON/OFF" or "EA WATCHER + GEMINI ON/OFF".
- Same naming in the status line on the AI card ("EA Watcher … ON and allowed to trade"), the Market tab "Gold trading is OFF" note, the Signals / Pro tab helper texts, the Level Bounce note, the Analyze tab strategy name and notes, the trade-plan text and the "NOT sent" order-attempt log line.
- UI strings only: internal names (`aiWatcherEnabled`, `ai_watcher_enabled`), AI_CONFIG fields and tag A are unchanged, as is the EA (still bridge v3.40).

## 3.2.31 (38) / Bridge v3.40: AI + Gemini confirm
- **New switch "AI + Gemini confirm"** on the AI Watcher card (default OFF, pushed as `aiGeminiConfirm` in AI_CONFIG). The tested rules still find the trade; with the switch ON the EA asks Gemini (last 30 closed candles of the AI timeframe, EMA20/50/200, RSI14, ATR14, H1/H4 trend, the proposed action, SL and TP) and places the order only if Gemini agrees with at least `InpAiGeminiMinConf` (default 60 %).
- **Fail safe:** Gemini disagreeing, low confidence, no key, an HTTP error, a timeout or an unreadable answer = no order; the signal still alerts as "blocked: Gemini ...". At most one Gemini call per closed AI bar. With "AI alerts only" ON, Gemini's view is added to the alert.
- EA: new inputs `InpAiGeminiConfirm` (false) and `InpAiGeminiMinConf` (60), persisted in GlobalVariable `XAUGoldPro_AiGeminiConfirm`. Everything else (3 x / 6 x ATR, vote mode, alerts only, Auto Trade, other strategies) is unchanged. Needs `InpGeminiApiKey` and generativelanguage.googleapis.com in the WebRequest list. Not compiled here: press F7 in MetaEditor.

## 3.2.30 (37) / Bridge v3.39: stop caps for 2026 volatility, Breakout trend filter, AI trades by default
Based on `tests/xm_backtest` (your XM GOLD M5/M15 exports with real spread).
- **Stop caps were too tight.** Gold volatility doubled in 2026, so Breakout's built-in caps ($15 / $25 / $40) skipped 17-76 % of signals ("ORDER SKIPPED"). Now 5M $30, 15M $50, 30M $80; stepper up to $150; EA `InpBreakoutMaxRisk` 40 -> 80. Pro strategies' structural stop cap $15 -> $30. A wider cap means more dollars at risk per trade at the same lot: lower the lot if needed.
- **Breakout trend filter (always on):** a breakout against the 1H or 30M EMA50/200 bias is skipped (same helper Small Trend uses; neutral / syncing does not block). Walk-forward 30M: OOS profit factor 1.13 -> 1.41, in-sample 1.08 -> 1.12.
- **AI Watcher now trades by default:** `ai_alerts_only` default OFF, one-time migration for existing installs (`migr_3230_ai_trades`), EA `InpAiAlertsOnly` false. Auto Trade / Start Trade is still the master switch for every order. Turn "AI alerts only" back ON on the AI card if you want alerts only.
- **Small Trend [E]:** stop 2 x ATR -> 3 x ATR (target stays 2R, so the EA's limit-entry path still matches), caps doubled (5M $28, 15M $48.5), EA `InpSmallTrendMaxRisk` 25 -> 50. XM walk-forward: 15M out-of-sample PF 1.02 -> 1.26; 5M first / second half PF 1.32 / 1.10 (2 ATR: 1.03 / 0.96). `tests/smalltrend` offline test compares the old 2 ATR numbers and must be re-based before it is used again.
- **AI Watcher (EA):** ported the EA's rules (setups B/Q/N/K, vote mode, ADX >= 20, higher-timeframe trend, impulse block) to Python and backtested M5 / M15 / M30 / H1 / H4 (`tests/xm_backtest/ai_bt.py`, `ai_results.csv`). The old stop 1.2 x ATR / target 2.0 x ATR lost on M5, M15 and M30 (PF 0.84-0.97). 3 x ATR / 6 x ATR (2R) was the best or near-best on every timeframe (H4 PF 1.46 train / 1.99 test with few trades, H1 1.14 / 1.13, M15 1.08 / 1.08, M5 1.11 / 1.03 with vote on). EA defaults now `InpAiSlAtr` 3.0, `InpAiTpAtr` 6.0, per-timeframe stop/target caps doubled, `InpAiVoteEnabled` true. Default AI timeframe stays H4 (best). M5 / M15 "every candle" works but is only about break-even.
- **Pro tab:** ported all 7 detectors to Python (`tests/xm_backtest/pro_bt.py`) and backtested them on your XM M5/M15 data. New in the app: an H4 EMA50/200 trend filter for every Pro setup (Silver Bullet PF 0.96/1.01 -> 1.54/1.17, Unicorn 1.16/1.08 -> 1.42/1.22, SMC test 0.96 -> 1.08, QM test 0.93 -> 1.76), refreshed every 10 min from the 60m feed (`proH4Bias`); an unknown bias does not block. Each strategy card now shows its backtest result in green/orange. Turtle Soup and AMD lost money in the test period: keep OFF. Text updated: stop cap $30.
- **Sniper MTF (exact rules ported):** ADX gates 22/18 -> 18/15 (strict 24/20 -> 22/18) and stop 2 x -> 3 x M15 ATR (cap $14 -> $30), target stays 3R. XM backtest: PF 1.16 train / 1.02 test -> 1.34 / 1.23.
- **Normal (exact rules ported):** the old setup lost (PF 0.96 / 0.97). Now: stop 3 x ATR (cap $40, was 2 x and $14), H4 EMA50/200 trend must agree (unknown does not block), and at least 80 % of the rules must agree for Normal only (Bounce still uses your consensus setting). PF 1.17 train / 1.14 test. Pullback-only stays ON.
- **Level Bounce (exact reference rules from tests/levelbounce on XM data):** only 15M + trend filter + structural stop earns. Target 2R -> 3R (new EA input `InpLevelBounceRR`, PF 1.09 / 1.10 -> 1.25 / 1.13). 5M and 5M+15M lose, so use 15M. The stop-width cap hardly matters, unchanged.
- **Scalping (exact rules ported):** profitable as it is on XM data (M1: PF 1.28 train / 1.12 test, M5: 1.01 / 1.17 and 1.10 / 1.53 with the 1H trend). Earlier crude copies of it lost, the real rules do not. Only the stop clamp was raised ($6-$14 -> $6-$24). The small fixed $2-3 stop option still loses: do not use it.
- Full numbers: `tests/xm_backtest`.
- **No daily loss limit** exists in the app or the EA (checked: no such code), nothing added.
- Versions: app 3.2.30 (37), bridge v3.39. Not compiled here (no Xcode / MetaEditor): let GitHub Actions build the app and compile the EA with F7 (expect 0 errors).

## 3.2.29 (36): new Analyze tab (view only, manual trading)
New sixth tab "Analyze" (gold only). It draws a candlestick chart from the app's own candle feed (GOLD24-7 bridge candles, or the spot-shifted futures history the Signals tab already uses) with a 5M / 15M / 30M / 1H / 4H selector. Every strategy is checked on every timeframe: Normal, Layers, Scalping, Bounce, Sniper, Small Trend, Level Bounce, Breakout, AI Watcher and the 7 Pro patterns (Sniper and Pro only on their own M5 / M15 stack). Each one gives LONG / SHORT / WAIT with its reason (including "outside session", low ADX and trend-against). A strategy with a setup gets a TradingView-style Long / Short position box (green entry-to-TP, red entry-to-SL, from the signal candle to the right) labelled with entry, SL, TP, the $ distances and R:R. Strategies can be shown or hidden, tapped to focus, and SL / TP can be dragged to plan a manual trade with live R:R. A summary grid shows strategy x timeframe. App rules are reused from the existing Swift code; the AI Watcher rules and Level Bounce entries were ported from the EA for display only. The tab never places, sends or queues an order, has no ntfy publish and no new network endpoint, and does not touch Auto Trade or any strategy setting. The tab bar buttons are slightly smaller so six fit. EA unchanged (v3.38).

## 3.2.28 (35): App Icon picker has 7 icons, smaller IPA
The Connect-tab App Icon picker now has seven icons, in this order: Liquid Glass (the default), Glass Dark, Gold Bars, Classic, Gold Bubble, Gold Silhouette and Gold Line. The other seven designs were removed. The 1024 px icons were compressed hard (64-colour quantisation, no dither, then saved again as RGB PNG with no alpha, which iPhone requires) so the app file stays under 10 MB. icon-source.PNG and the 180 px picker thumbnails were compressed the same way. No trading, settings or bridge changes; the bridge stays at v3.38.

## 3.2.27 (34): new default icon + in-app App Icon picker
New default home-screen icon "Liquid Glass" (gold glass with a full-bleed photo, scaled up a little so every corner is filled). Added an APP ICON section on the Connect tab (between the live positions and the auto-execution log) with a grid of 14 icons: Liquid Glass plus 13 alternates (Classic, Gold Coin, Black Gold Chart, Gold Bars, Gold Silhouette, Glass Coin, Glass Waves, Glass Droplet, Gold Line, Gold Bubble, Mono Gold, Glass Light, Glass Dark). Tapping one calls iOS alternate app icons; the current one has a checkmark. iPhone shows a short "icon changed" notice, which is normal. No trading, settings or bridge changes; the bridge stays at v3.38.

## 3.2.26 (33): new app icon
Replaced the home-screen icon with a new full-bleed photo in a gold/glass frame. The black corners of the source image were cropped out so iOS rounding does not show them. No trading, settings or bridge changes; the bridge stays at v3.38.

## 3.2.25 (32) / Bridge v3.38: on/off switches for Small Trend [E] and Level Bounce [G] (limit entry, breakeven, trend filter)
Backed by `xauusd-backtest/small-trend-limit-2026-12-06/RESULTS.md`. **Every new switch defaults to the v3.37 behaviour** (limit OFF, breakeven OFF, Small Trend trend filter ON), so with the defaults nothing changes. Settings travel on the existing AI_CONFIG message (unsigned, like `lb*`) and the EA persists them in terminal GlobalVariables like the other `lb*` fields; the EA inputs are the start values.
- **Small Trend limit entry** (`InpSmallTrendLimitEntry`, default OFF; app toggle in the Small Trend card): after the signal bar closes the EA places a real MT5 pending limit at signal close -0.5 x ATR14 for a BUY (+ for a SELL). `InpSmallTrendLimitATR` 0.5 (app stepper 0.25-1.0), `InpSmallTrendLimitExpiryBars` 8 (app stepper 2-8, from the close of the signal bar). The stop distance is the market version's dollar distance measured from the FILL price, TP = 2R from the fill. The EA deletes the order when it expires, or when price reaches the ORIGINAL 2R target (signal close +/- 2R) before the fill (missed move). Pending orders count toward the Small Trend position cap (the existing tag count already includes them). If price is already at / through the limit, or too close for the broker's stops level, the EA enters at market with the same distances; if the limit would fill with a gap, the stop / target are re-set from the real fill. The signed order stays a MARKET order; the limit data (`atr`, `sigClose`, `barClose`, `barMin`) are unsigned extras like `tag` and `maxPositions`.
- **Level Bounce limit entry** (`InpLevelBounceLimitEntry`, default OFF; app toggle, note "tested worse than market"): after the rejection bar a limit at the level (`InpLevelBounceLimitOffset` 0.0 = at the level, > 0 toward the market) that expires after `InpLevelBounceLimitExpiryBars` 4 bars and is cancelled if price first reaches the original target. Structural mode: stop $2 beyond the level / wick measured from the limit (signal skipped when wider than the cap), TP 2R of that; fixed mode: the fixed $ SL / TP from the fill. The original market target (2R from the signal close) is the cancel price.
- **Pending order lifecycle:** each E / G pending order stores its expiry, cancel price and stop / target distances in GlobalVariables keyed by the ticket. `LimitTick` applies those instead of the generic `LimitExpiryMinutes` rules, the broker expiry is also set when the symbol supports it, and at start-up the EA deletes E / G pending orders that expired or have no saved data. Tags and magic are the same as market orders, so the robust per-tag counting works (orders carry the tag in the comment, and the ticket memory covers a stripped comment).
- **Small Trend breakeven** (`InpSmallTrendBreakeven`, default OFF; `InpSmallTrendBETriggerR` 1.0, `InpSmallTrendBEBuffer` 0.3; app toggle, note "tested worse"): after +1R (R = the position's own stop distance) the stop moves to entry +/- $0.30. Level Bounce's existing breakeven stays default OFF with the same note in the app.
- **Small Trend trend filter** (`InpSmallTrendTrendFilter`, default ON; app toggle, note "off tested worse"): ON = the existing 1H / 30M "not against" rule (the app applies it and the EA re-checks it from the biases the app sends); OFF = no 1H / 30M block and no wait for the 1H / 30M data, the 5M / 15M EMA alignment still applies. Level Bounce's existing trend switch is unchanged.
- **App:** new AppStorage `small_trend_limit`, `small_trend_limit_atr`, `small_trend_limit_bars`, `small_trend_be`, `small_trend_trend`, `level_bounce_limit`; AI_CONFIG fields `stLimit`, `stLimitATR`, `stLimitBars`, `stBE`, `stTrend`, `lbLimit` (also part of the config hash so a change is re-sent). `SmallTrend.trendBlocks` / `cooldownBlocked` are pure helpers used by the engine and the offline test. While a Small Trend limit is waiting, the app's auto-trade tracking window is the expiry plus about 2 minutes instead of 12 h.
- **Offline tests** (all 0 differences): `tests/levelbounce/run_levelbounce_test.sh` now also compiles the new `Eg*` core functions out of the .mq5 and compares the Level Bounce limit result (fill / cancel / expiry, fill price, stop, target) for every signal against a Python reference of the backtest's `try_fill_b`; `tests/smalltrend/run_smalltrend_test.sh` does the same for the Small Trend limit (0.5 ATR, 8 bars, stop from the fill) vs `try_fill`, the trade path with and without breakeven, and checks the Swift trend filter on / off + cooldown against the research scripts' kept-signal lists (5M 895 / 1517, 15M 673 / 1083).
- **Not verified on a device:** no Xcode / MT5 here. The EA was not compiled (the pure core is, offline); real pending-order behaviour (broker stops level, expiry modes, requotes) is untested. A limit order is a real order: keep Auto Trade and the lot in mind before switching it on.

## 3.2.24 (31) / Bridge v3.37: new Level Bounce strategy (order tag G, runs in the EA)
- **Level Bounce [G]** (Signals tab, below Small Trend), default OFF. The EA finds the signals on its own broker bars and places the orders (like the AI watcher); the app sends the settings on AI_CONFIG (`lbOn`, `lbTf`, `lbExit`, `lbSL`, `lbTP`, `lbBE`, `lbMaxPos`, `lbLot`, `lbTrend`, unsigned like `goldLot`) and the EA saves the last values across restarts.
- **Levels:** swing highs / lows with 5 bars each side on 5M and 15M. A pivot counts once bar p+5 has closed, and only for 24 h. Rebuilt at every 5M close: prices sorted, a new cluster when the gap is over $1.50, each level = the cluster mean (support and resistance alike).
- **Entry on the closed signal bar** (5M+15M, 5M only or 15M only; default 15M; with both, the 15M bar is checked first and they share one cooldown): BUY when the low is at most $2 under a level (LA = lowest level >= low) and closes back above it, or the low is at most $0.50 above a level (LB = highest level < low) and closes above it (the nearer one wins), on a bullish candle with a lower wick >= 40% of its range. SELL is the mirror. Bar close 11:00-21:59 Dubai, New York gold pause skipped (Saturday, Friday from 17:00, Sunday before 18:00, 17:00-17:59 every day, New York time), 30 min cooldown, the same level (within $1.50) ignored for 60 min.
- **Trend filter** (`InpLevelBounceTrendFilter`, app toggle, default ON): no BUY while the H1 bias (EMA50 vs EMA200 + close vs EMA50) or the M30 bias (EMA50 vs EMA200) is down, no SELL while either is up. OFF = both sides off the levels only (tested worse).
- **Exits** (`InpLevelBounceExitMode`, app picker): 0 = Structural 2R (default): stop $2 beyond min(level, low) / max(level, high), at least $2, skipped above 14 x sqrt(tf/5) ($14 on 5M, $24.25 on 15M), TP 2 x the stop, closed after 12 h (`InpLevelBounceHoldStructMin` 720). 1 = Fixed $: `InpLevelBounceSL` / `InpLevelBounceTP` (default $4 / $4, app steppers $1-10 in $0.50 steps), closed after 2 h (`InpLevelBounceHoldFixedMin` 120). Breakeven `InpLevelBounceBreakeven` default OFF (SL to entry after `InpLevelBounceBETrigger` $1.5). Stops/targets are placed from the live fill price.
- **Positions and lot:** `InpLevelBounceMaxPositions` / app stepper 1-10 (default 1), enforced per symbol in the EA by magic + tag evidence (comment G, or no tag and the ticket memory says G; pending orders too; netting accounts count inbound deals), like the v3.35 AI count. Own lot `InpLevelBounceLot` / app stepper 0.01-5.00 (0.01 steps, quick buttons 0.10 / 0.20 / 0.50 / 1.00), default = your Connect lot; still capped by `InpMaxLot` (5.00).
- **Signals tab:** a "Nearest levels" card (3 above / 3 below the price, display only, from the app's own candles) and the last Level Bounce signal the EA reported.
- **Honest expectation:** experimental, marginal edge. Structural 2R on 15M was slightly positive (IS PF 1.16, OOS PF 1.12 per oz after $0.55) while most variants lost after costs; fixed small SL/TP lost in every tested setting.
- **Offline test:** `tests/levelbounce/run_levelbounce_test.sh` cuts the Level Bounce core straight out of the .mq5 (between `LB_CORE_BEGIN` / `LB_CORE_END`), compiles it as C++ and compares every signal with a Python reference on the 2025-2026 HistData file for 5M+15M / 5M / 15M x trend filter on/off x structural/fixed: 12 runs, 0 differences. The 15M reference equals the original backtest scripts exactly (1,017 structural / 1,024 fixed). The EA itself was not compiled in MetaEditor here.
- Tag letter G (F is already used for Fast Layers in the app). Nothing else changed: paid ntfy, scalping, AI vote mode, InpMaxLot 5.00, InpPollSeconds 12, Max AI Positions, Small Trend are as before.

## 3.2.23 (30) / Bridge v3.36: new Small Trend strategy (order tag E)
- **Small Trend [E]** (Signals tab, below Breakout), default OFF, timeframe 5M or 15M (default 15M). On each closed bar of that timeframe it fires when: the 5M and 15M EMA 20/50 trends agree (BUY: EMA20 > EMA50 and close > EMA20; SELL: the mirror), ADX(14) >= 25 with the DI in that direction, and the close breaks the previous 10 bars (above the highest high / below the lowest low). Entry session is 11:00-21:59 Dubai; the 17:00-18:00 New York gold pause is skipped; 15 minutes cooldown (3 bars on 5M, 1 bar on 15M). It is skipped when the 1H or the 30M trend is AGAINST the trade (agree or neutral is fine; it waits while either is still syncing).
- **Stop and target:** stop = 2 x ATR(14), at least $4.5 and at most 14 x sqrt(tf/5) (5M $14, 15M about $24.25); target 2R, anchored on the live price. Connect lot, no layers, no breakeven. It alerts always and sends an order only while Auto Trade runs; the app never turns Auto Trade on by itself.
- **Max Small Trend Positions** stepper 1-10 (default 1), sent to the EA as the order's `maxPositions`. The EA enforces it per symbol, counting only Small Trend trades (comment tag E, or no recognizable tag and the ticket memory says E; pending orders too; netting accounts count each inbound deal). Unknown positions are not counted as E. New EA inputs: `InpSmallTrendMaxPositions` (1, hard clip 10, used when the order has no cap) and `InpSmallTrendMaxRisk` (25, orders with a wider stop are refused). `CleanTag` accepts E.
- **Honest numbers (per 1 oz, about 0.10 lot GOLDmicro, $0.55 round trip, 2R, 1H/30M filter on):** 15M out-of-sample +$144, PF 1.14, 89 trades, max drawdown $268, but the earlier data was -$141 (PF 0.92, 214 trades). 5M lost: OOS -$76, PF 0.94, 163 trades (earlier data -$117). The card shows a weak-edge warning. This is an experiment, not a proven edge.
- Not added: an "AI allowed setups" entry (Small Trend is its own strategy, not an AI setup). Tag letter E was free; T is Turtle Soup in AI setups.
- Offline check: `tests/smalltrend/run_smalltrend_test.sh` compiles `Sources/SmallTrend.swift` and compares every raw signal against a Python reference of the backtest rules on 2025-2026 HistData bars (5M 2,266 and 15M 1,083 signals, 0 differences). The EA and the app were not compiled/run on a device here.

## 3.2.22 (29) / Bridge v3.35: AI position count fix, Max AI Positions 1–10
- **AI cap still works if the broker rewrites the position comment.** The EA now counts tag-A exposure by this EA's magic (420160) and the symbol, not only by a comment that still says `XAUGoldPro-A`. Pending tag-A orders are included. An intact comment for another strategy (N, S, B, L, P, R, X, H) is never counted as AI. If the comment is gone, a ticket-to-tag map (saved when the order is placed, kept in MT5 GlobalVariables across restarts) is used; if there is no memory either, the position is counted as AI so stacking cannot slip through. The "same-direction already in drawdown" block uses the same detection. On a netting account, each add to the one merged position is counted (history deals), so a new AI entry is refused once the cap is reached. Experts log: `open AI positions = N / max M` before each AI order.
- **Max AI Positions** range is now 1–10 (default still 2). The app stepper, clamps and help text, and the EA's hard clip on the app override, all accept up to 10. Your saved value is not changed.

## 3.2.21 (28) / Bridge v3.34: Connect log Clear button, live-refreshing scanning card, paid-ntfy poll
Your Dec 3 / Dec 4 app and EA files (paid ntfy token, new scalping options, AI vote mode, InpMaxLot 5.00, nested workflow copy) are kept exactly as you wrote them. Only the items below were added.
- **Connect tab: Clear button** on "MT5 AUTO-EXECUTION LOG" (same look as the signal alert log's Clear, with a confirmation: "Clear N entries"). It removes only the list stored on this iPhone. It does not touch orders, open positions, the app's open-trade slots, the already-seen fill ids (so old fills are not added back), Auto Trade or any setting, and sends nothing to MT5 or ntfy.
- **Live Signals scanning card refreshes** about every 2 s while the app is open. Before, Normal was evaluated only when a new entry-timeframe bar closed (up to 15 or 30 min on 15M / 30M), so votes, Entry / SL / TP and the WHY NO TRADE list looked frozen (the 1H / 30M trend votes are refreshed every 3 min but were not re-counted). The refresh is read-only: it never fires an alert, locks a signal or sends an order, and makes no network request (no extra ntfy messages). A small line shows "Updated hh:mm:ss". The indicator rules (EMA, RSI, "EXTENDED ABOVE EMA 20") still use closed bars by design, so that label changes at bar close; entry / SL / TP and the vote count follow the live price and trend.
- **Paid ntfy, app poll:** without the GOLD24-7 chart the app read the topic once a minute. With an access token set it now reads every 15 s while open (free ntfy.sh without a token stays at 60 s). The app never had a message counter; only the 429 pause remains. EA unchanged apart from the version number: with a token every free-tier limit (publish budget 150 / 235, stream daily max, request bucket) is off; the 429 pause and `InpPollSeconds` 12 are kept.
- Backtested and NOT added: "follow small trend" (5M + 15M EMA agree, ADX >= 25, swing break, override of the 1H / 30M filter). OOS PF stayed below 1 (see the report); no switch in the app or EA.
- Version: app 3.2.21 (28), widget build 28, bridge v3.34 (version string only).

## 3.2.20 (27) / Bridge v3.33: Breakout mode (tag H), AI watcher on a chosen timeframe, tested-safe defaults
Based on the 30 Nov multi-timeframe backtest (HistData / Dukascopy XAUUSD, out-of-sample, $0.55 per oz round trip, per 1 oz about 0.10 lot GOLDmicro).
- **Breakout mode (new, default OFF)** - Signals tab, card "BREAKOUT [H]" above the AI card. Donchian 20 on each closed 5M / 15M / 30M bar (picker, default 30M): BUY if close > highest high of the previous 20 bars, SELL if close < lowest low of the previous 20. SL = 3 x Wilder ATR(14) of that timeframe, TP = 2R, Connect lot, one position at a time, no breakeven, no layers, only the 17:00-18:00 New York gold pause is skipped. The signal is computed in the app from its own M5 candles (the Pro feed, resampled), like the other app modes; the EA only gets a normal signed order with tag H. Alerts always fire (title "BREAKOUT [H] BUY", timeframe shown); an order goes out only while Auto Trade runs (Connect tab). Stop caps: 5M $15, 15M $25, 30M $40 (a wider breakout alerts but sends no order; the EA also refuses tag H above `InpBreakoutMaxRisk` 40). Backtest shown under the picker: 5M OOS -$588, PF 0.93 (lost); 15M +$836, PF 1.17, max drawdown $604; 30M +$1,046, PF 1.32, max drawdown $230 (best). Not modelled: the backtest had a time stop (max(12 h, 20 bars)), the EA has none: positions leave only by SL / TP. SL / TP are anchored on the live price at the alert, not on the signal close.
- **Bridge v3.33 tag H**: accepted by the tag whitelist (comment `XAUGoldPro-H`), HMAC canonical unchanged (the tag was never signed), counted per tag with a hard cap of 1 position, stop distance capped by `InpBreakoutMaxRisk`. A ORDER REJECTED line explains every refusal (v3.32 behaviour).
- **AI watcher timeframe + mechanical rules**: the AI card has a picker 5M / 15M / 30M / 1H / 4H (default 4H) sent in AI_CONFIG as unsigned `aiTimeframe` (minutes) and kept by the EA across restarts (input `InpAiTimeframe`, default H4). The EA now DECIDES with the tested rules and no longer asks Gemini: exactly one side has a preferred setup (bounce off EMA50, liquidity-sweep reversal, EMA50/200 + RSI swing, 20-bar breakout candle; only the setups switched ON in the app), ADX(14) >= 20 on that timeframe, trend agreement on the next higher timeframe EMA50/200 (5M uses M15, 15M uses M30, 30M uses H1, 1H uses H4, 4H uses its own), the H1 + M30 trend and impulse filter, the 17:00-18:00 New York pause skipped; SL 1.2 ATR, TP 2.0 ATR of the AI timeframe, clamped to $2 to SL max / $3 to TP max: 5M 20/40, 15M 30/60, 30M 40/80, 1H 60/120, 4H 90/180. Only a freshly closed bar can signal (stale after a restart is skipped). Gemini is optional (`InpAiGeminiComment`, default false) and only adds a one-line comment; the Min Confidence stepper is gone. Backtest numbers shown under the picker (OOS, mechanical stand-in, $0.55 cost): 5M -$1,093 PF 0.85 (1687 trades); 15M -$260 PF 0.94 (648); 30M -$372 PF 0.89 (347); 1H -$356 PF 0.84 (166); 4H +$795 PF 1.90, max drawdown $125 (only 47 trades). Only 4H made money. Caveats: the numbers for 15M / 30M / 1H were produced with the entry timeframe's own EMA50/200 as the trend filter, and the 4H clamps are $90 / $180 (backtest $139 / $277); MT5 H4 bars follow broker server time, the backtest used UTC bars; iATR vs Wilder ATR differences are tiny.
- **AI alerts only (new switch, default ON)**: AI signals alert in the app (title "AI BUY ... (alert only, no order)") but the EA places no order. Turn the switch OFF on the AI card to let the AI trade (tag A, Connect lot). Sent as unsigned `aiAlertsOnly`; EA input `InpAiAlertsOnly` default true. Note: an old app talking to the new EA stays alerts-only until it pushes the first config.
- **Defaults and migration**: Scalp, Bounce, Sniper, Layers, Fast Layers, AI watcher and every Pro toggle default OFF (already the case); `layers_count` default is now 1. One-time migration `migr_3220_defaults` turns OFF Layers, Fast Layers, Scalp, Bounce, Sniper, the AI watcher and all Pro strategies for existing users (there is no separate Sweep switch; it lives in the Pro SMC strategy, which is reset) and shows a dismissible banner on the Signals tab: "Settings reset to tested-safe defaults; turn modes back on if you want". Normal, Auto Trade, lots and every other setting are not touched.
- Offline test: `tests/donchian/run_donchian_test.sh <xauusd_m1.csv>` compiles `Sources/BreakoutDonchian.swift` with swiftc and checks every signal against a numpy reference on the HistData sample (5M / 15M / 30M: 14,922 / 4,851 / 2,416 signals, 0 mismatches).
- The new Swift file is picked up automatically (`project.yml` sources: `Sources`).
- Required: recompile the EA (v3.33) in MetaEditor and restart it, otherwise an old EA treats tag H as an untagged order (no one-position cap, no stop cap) and ignores the AI timeframe / alerts-only settings (it keeps the old M5 Gemini watcher).

## 3.2.19 (26) / Bridge v3.32: Clear button for the alert log + background notification fixes
- Signals tab: the "24/7 LIVE SIGNAL ALERT LOG" card now has a Clear button (shown when the log has rows) with a confirmation dialog. It deletes the stored alert history on the phone and the delivered notifications. A watermark keeps older ntfy messages from putting cleared rows back. Trades, the execution log, Auto Trade and all settings are untouched.
- Background notifications. Findings: (1) the background wake-ups (BGAppRefresh / BGProcessing) refreshed prices and candles but never polled ntfy, so EA / AI signals and fills that arrived while the app slept were only shown after the app was opened again; (2) with no notification delegate iOS hid every alert while the app was open; (3) the EA published FILL with default headers, SIGNAL with `Firebase: no` and status acks (CONNECTED, AI_CONFIG) with default priority, so ntfy's own iOS app would buzz for noise but not push trades properly; (4) a denied notification permission dropped everything silently.
- App: each background wake-up now does one cursor-based ntfy poll (no extra polling, same free-tier load) and fires local notifications for what is new; messages older than 6 h are logged but no longer pop a notification; a delegate shows banner + sound while the app is open; signal / AI / fill notifications are marked time-sensitive; the Signals tab warns if iPhone notifications are denied for the app. Polling interval, ntfy URL handling, HMAC and Auto Trade defaults are unchanged.
- Bridge v3.32 (recompile needed): FILL and trade acks (CLOSED, BREAKEVEN, ...) now carry `Title`, `Priority: high` and a tag, so the ntfy iOS app (if subscribed to the topic) can push them while this app is asleep; status acks (CONNECTED, AI_CONFIG) are `Priority: min` + `Firebase: no` so they never notify. JSON bodies, HMAC canonicals, InpPollSeconds and publish counts are unchanged.
- iOS limits that cannot be fixed here: an app that is not running only gets woken by iOS at its own discretion (BGAppRefresh is typically every 15-60+ min and may be skipped on low battery / Low Power Mode / rarely opened apps; a force-quit app gets no background wake-ups at all); instant push to a suspended app needs APNs from a server (a paid/self-hosted ntfy or own backend) or the separate ntfy iOS app subscribed to the topic. While Auto Trade or the 24/7 keep-alive runs, the silent-audio session keeps the app polling, but iOS can still end it (memory pressure, a phone call or other audio taking over until it resumes, reboot). Time-sensitive delivery through Focus modes needs the Time Sensitive Notifications entitlement, which a sideloaded build usually cannot carry, so Focus can still silence alerts. Fixed code cannot override Do Not Disturb / Focus or the user denying permission.
- Order diagnostics (no order logic changed). Connect tab: a "Last order:" line under the Auto Trade status shows what happened to the last order attempt (sent to ntfy, refused by the app with the reason, or filled / refused by the EA). Bridge v3.32: every refused order (bad signature, account mismatch, stale, invalid SL/TP, gold trading OFF, spread above InpMaxSpread, entry deviation above InpMaxEntryDeviation, lot above InpMaxLot, max open positions, limit skipped, broker retcode) now prints one "ORDER REJECTED: <reason>" Experts line and sends a silent REJECT message (max 1 per 30 s, same reason once per 10 min, at most 12 per hour, replays/duplicates logged only) that the app shows on that line and as a time-sensitive notification. Note for reading alerts: an "AI BUY ..." alert comes from the EA itself and is sent even when the EA then refuses the order, so the alert alone does not prove a position was opened; the REJECT line now says why.
- Lot on AI alerts (no code change): the lot shown on a bridge/AI alert is the EA's `g_aiLot` at that moment. The EA takes it from AI_CONFIG `goldLot`, which is the app's current Connect-tab lot (`mt5LotSize`, saved per account type and symbol), with Layers' own lot only as the `lot` fallback; there is no multiplier or risk sizing. A different value means the app last pushed a different Connect lot (other account / symbol, or BOTH), or the EA is still on a value restored from its state file until the next AI_CONFIG.

## 3.2.18 (25) / Bridge v3.31 (unchanged): Normal gets its own switch; Signals all OFF + Pro ON = Pro only
- Bug in 3.2.17: Normal was implicitly ON whenever Scalping and Bounce were off (`normalActive`), so with every visible Signals mode OFF it still ran, alerted and could place orders next to Pro.
- Now: the Signals tab has a NORMAL ON/OFF card (same style as SCALPING / BOUNCE / SNIPER / LAYERS), default OFF. Normal runs only when switched ON (Layers still uses the Normal signal); "Run with Normal strategy" OFF still pauses it while Scalping/Bounce is ON. With Normal, Scalping, Bounce, Sniper and Layers all OFF there are no old-strategy alerts and no old-strategy orders. An order tag is accepted only if its own strategy is explicitly ON (N Normal, S Scalp, B Bounce, P Sniper, L Layers). Pro (own toggles) and the AI watcher are independent and unchanged.
- A switched-ON Normal is offered to the AI like Scalping/Bounce/Sniper. The AI setup toggles (default all ON) are unchanged; the EA still needs a non-empty setup list, so "N" is only sent as the list when every AI setup and Pro toggle is OFF.
- The one-time Auto Trade stop from 3.2.17 is kept (it already ran on first launch of 3.2.17). EA unchanged (v3.31).

## 3.2.17 (24) / Bridge v3.31 (unchanged): old strategies can place gold orders again
- Cause: since the Pairs tab was removed in 3.2.14 nothing in the app could switch on `goldStrategyEnabled`, and `executeMT5Trade` refused every gold order whose tag was not A (AI) unless it was ON. So Normal, Scalping, Bounce, Sniper and Layers only produced alerts, even with Auto Trade running. (Pro tag X and AI tag A were already independent of it.)
- Fix: while Power is ON, MT5 is connected and Auto Trade is running (Connect tab, Start Trade), the old strategies (tags N S B P L) may place gold orders, exactly like Pro. Auto Trade OFF = alerts only. No new switch and no design change: Auto Trade stays the one live-orders switch, it defaults OFF, REAL still asks for confirmation, and it is stopped ONCE on the first launch of 3.2.17 (Manual Mode) so an update never starts trading by itself. Test orders keep their old behaviour.
- AI_CONFIG `goldTrading` is now also true while Auto Trade runs with an old strategy active, so the EA accepts those orders. `goldStrategy` (the EA's own tag-R strategy) is NOT changed and is not turned on by this. Config is pushed when Auto Trade or an old mode changes.
- AI watcher: the old modes work with it as before (allowed setups N S B P Q K); a mode that is switched ON (Scalping, Bounce, Sniper) is now always offered to the AI even if its AI-setup toggle was off. With the AI OFF the old modes still run on their own. The app-side path and the AI path are independent and can both fire. Pro tab toggles, HMAC canonicals, ntfy handling and bundle IDs are unchanged; the EA file is unchanged (v3.31).

## 3.2.16 (23) / Bridge v3.31 (Pro tab: seven strategies)
- New fifth tab **Pro** (icon: scope) with seven strategies, each with its OWN on/off toggle: ICT Silver Bullet, ICT Unicorn, Turtle Soup, AMD Model (ICT), Wyckoff, QM Pattern and SMC. ALL seven are OFF by default (fresh installs and upgrades). Every existing strategy, setting and screen is unchanged.
- Detection is real and rule-based, on the app's own closed gold candles (M5 from the spot feed with live-tick candles, or the GOLD24-7 bridge feed; M15 and H1 are built from M5). Nothing is guessed: entry is the live price when the signal candle closes, the stop sits behind the real structure (at least $2, setups needing more than $15 are skipped), and take profit is stop distance x R (stepper 1.5-3.0, default 2.0). Breakeven moves the stop to entry after 1 R.
  - Silver Bullet (M5): inside 03-04, 10-11 or 14-15 New York time, a sweep of a swing high/low that is reclaimed, a displacement leaving a Fair Value Gap, then the first retest of that gap.
  - Unicorn (M5): liquidity sweep, market-structure shift, and the shift's FVG overlapping the breaker block (the failed order block); first retest of the overlap.
  - Turtle Soup (M5): a fresh break of the prior-day high/low, Asian high/low or 20-hour high/low that closes back inside within 6 candles (false break); trades the reversal.
  - AMD (M5): New York 20:00-24:00 Asian range, one side swept in the London (02-05) or NY AM (07-10) killzone, then a strong close back through the range middle (the distribution leg).
  - Wyckoff (M15): a 48-candle range with two touches on each edge, a spring (below support, closed back inside) or upthrust, then a sign-of-strength / weakness candle closing through 60% of the range.
  - QM (M15): the Quasimodo sequence left shoulder - head (new extreme) - neckline low/high - right shoulder, signalled when the neckline breaks on a close.
  - SMC (M5): break of structure or change of character with a displacement candle, a liquidity sweep at the origin, an order block and/or FVG zone, M15 EMA 21/50 alignment as the fifth check (needs 4 of 5, sweep mandatory), on the first retest.
- Wiring. Toggle ON = analysis + alert + log line ("SIGNAL ONLY"). It opens an order only when Power, MT5 connection and Auto Trade are ON as well ("AUTO-ENTRY READY"), with order tag **X** (own max-open-positions stepper, default 1, own breakeven). The old gold-strategy gate is not required for tag X: the Pro toggles are the gate. Pro strategies are independent of Normal / Scalping / Bounce / Sniper / Layers and of the AI watcher: any mix can be ON and each trades on its own. Power OFF stops everything.
- AI watcher. With the AI watcher ON, every Pro strategy that is ON is added to the allowed AI setups (tags I Silver Bullet, U Unicorn, T Turtle Soup, D AMD, W Wyckoff, M QM, C SMC) and to the Gemini prompt, which also receives New York time, the Asian range, the prior-day high/low and the last 48 M5 candles. With the AI OFF the toggled strategy still runs by itself. The old fallback "N" is used only when no old or Pro setup is on.
- AI_CONFIG: `goldTrading` is now also true when any Pro toggle is ON, and `aiSetups` can contain I U T D W M C (unsigned/unchanged canonical strings, older EAs ignore the extra tags). Bridge v3.31 accepts order tag X and the new AI tags; no new EA inputs. v3.31 also fixes an old bug where an AI answer with tag Q or K was read as N.
- Pre-existing, unchanged: since the Pairs tab was removed in 3.2.14, nothing in the app sets `goldStrategyEnabled`, and orders from the old app strategies on gold (tags N/S/B/P/L) are only sent while it is ON (it is OFF by default). Tag A (AI) and the new tag X do not depend on it.
- Bundle IDs, target/scheme/product names, EA file name and HMAC canonicals are unchanged. Not compiled with MetaEditor and not run on a device from the build box (no Xcode/MT5 there): the detectors were unit-tested with synthetic candles on Linux, the app is built by CI.

## 3.2.15 (22) / Bridge v3.30 (ntfy.sh limits)
- Root cause of "EA NOT responding / no live data": the EA's POSTs to the shared public ntfy.sh were answered 429 (most likely the anonymous 250 messages/day cap per IP, error 42908; polling GETs kept working). While that lasts nothing from MT5 (CONNECTED, SPECS, acks) reaches the app, and the old card then showed a stale "last seen". Contributors: SPECS every 15 min, CONNECTED acks that were uncounted and sent up to 3 times per CONNECT, app CONNECT re-sent every 15 s, no global pause, no Retry-After handling.
- Bridge v3.30: every publish goes through one gate (`PubPost`). A 429 pauses ALL publishing (Retry-After if sent; else 30 s..10 min for the request rate, 30 min..6 h for the daily quota) and the log prints the exact resume time (GMT and Dubai). The pause survives an EA restart. A rolling 24 h publish count (file `XAUGoldPro_pub24.txt`) keeps status messages under `InpPublishBudget` (150) and trade messages under 235 of the 250/day cap. CONNECTED is answered at most once a minute, with no retries and no `Sleep`; the AI_CONFIG ack at most every 2 minutes; SPECS every 30 min (was 15). The price stream and signal feed are off on public ntfy.sh unless `InpAllowStreamOnNtfySh=true` (they are always allowed on a separate non-ntfy.sh `InpStreamUrl`). A poll 429 also pauses publishing (shared request bucket) and honours Retry-After. Restart replays 12 h of the topic but now applies only the newest AI_CONFIG; AI_CONFIG age window 30 min (was 120 s) with a persisted never-go-back timestamp (HMAC canonical unchanged). Leftover "PAIR" log wording is now "GOLD". `InpStreamDailyMax` default 100.
- App 3.2.15: one CONNECT per tap (was every 15 s); all app publishes except orders / breakeven / close share one 429 pause with Retry-After and exponential back-off, shown on the Connect card; AI_CONFIG is re-sent after a pause instead of being lost; the launch/foreground "force" send is skipped when an identical config went out in the last 3 min; safety resync every 20 min (was 12). The Connect card no longer says "EA NOT responding" and no longer restores an old "last seen" at launch: any MT5 message this session within 45 min = "EA confirmed"; a successful ntfy poll with no MT5 message = "Connected via Webhook · ntfy reachable · waiting for the EA"; otherwise "checking ntfy.sh". Orders, HMAC canonicals, bundle IDs and the gold-only design are unchanged.

## Bridge v3.29 gold-only (input cleanup)
- Completely removed leftover non-gold settings from the EA: `InpPairsEngine`, `InpMaxSpreadBTC` / `ETH` / `US100` / `US30` / `OIL`, `InpMaxSpreadPctOther`, and `InpMaxDevPctOther`. Non-gold auto-spread sampling, oil QUOTES posts, and non-gold symbol aliases are gone. Gold still uses `InpMaxSpread` (default 0.70).
- Gold-strategy inputs were renamed (MetaTrader will reset these to the new defaults on load): `InpGoldStratMax` (was InpPairsStrategyMax, default 1), `InpGoldStratCooldownBars` (was InpPairsCooldownBars, default 0 = no cooldown), `InpGoldStratMaxOrdersDay` (default 20), `InpGoldNewsFilter` (was InpPairsNewsFilter, default true).
- Leftover non-gold positions are not closed, not moved to BE, and not cancelled. Experts starts with `v3.29 gold-only`. `#property version` stays `"3.29"`. HMAC canonicals, Gemini inputs, ntfy handling, and the EA filename are unchanged.
- App leftover: unused Pairs tab views, non-gold quote fetchers, and non-gold factory/spread fallbacks were removed. App version stays 3.2.14 (21).

## 3.2.14 (21) / Bridge v3.29
- The Pairs tab is removed. The app is gold-only: Market and Chart no longer list BTCUSD, ETHUSD, US100, US30 or OILCash. The Connect MT5 symbol picker offers only GOLD, GOLDmicro, GOLD24-7 and XAUUSD, plus a current broker suffix of those (for example XAUUSDm or GOLD.s) if it is already selected.
- The app no longer publishes PAIRS_CONFIG. Gold enable is sent on AI_CONFIG as `goldTrading` (unchanged canonical). Unsigned extras `goldStrategy`, `goldMode` and `goldTf` carry the last-saved Strategy auto flag and the Signals mode / timeframe so the EA can still open gold strategy (tag R) trades without a Pairs GOLD card. HMAC canonicals are unchanged.
- Connect status: any MT5-sourced message in the last 30 minutes stays “EA confirmed · last seen” (Dubai). A missed CONNECTED ACK because ntfy returned 429 no longer flips the card to “EA NOT responding” while a recent SIGNAL, FILL, AI_CONFIG, SPECS or PRICE is on the topic.
- Bridge v3.29: `InpPairsEngine` now defaults to false and is ignored for new entries; non-gold symbols never get new trades. Existing leftover non-gold positions are left alone (SL/TP not moved). Gold trading on/off comes from AI_CONFIG `goldTrading` plus `InpGoldTradingEnabled` / persisted gold gates — not from a pairs GOLD card. The gold strategy path (tag R) still runs for gold only; `InpPairsCooldownBars` is unchanged (0 = no cooldown). A leftover PAIRS_CONFIG on the topic is HMAC-checked then ignored. Skipped, blocked and “no signal” lines stay in the Experts log only and are not posted to ntfy, so they no longer burn the request bucket.

## 3.2.13 (20) / Bridge v3.27
- Fix: the app was re-publishing AI_CONFIG and PAIRS_CONFIG every few seconds, so the Experts log kept printing AI WATCHER SYNCED and PAIRS CONFIG SYNCED while nothing was being changed. Cause: every ntfy poll treated a new SPECS/PRICE timestamp (and live bid) as a broker-spec change, which retriggered lot normalisation, Pairs onChange, and (via the GOLD lot stepper) a full AI+PAIRS push. The app now publishes only on a real user change (debounced 2 s, deduped by content hash), once on launch/reconnect, and a safety resync at most every 12 minutes. After HMAC verify, the bridge ignores an identical already-applied config (no log, no ACK) so duplicates do not cost ntfy requests. HMAC canonicals are unchanged.
- Consensus on the Signals tab is 50–100% in steps of 5 (was 50–80). The shown “need X/Y” is always ceil(pct/100 × enabled rules) — 80% of 10 is 8, not a stale 7. The bridge accepts consensusPct 50–100 with the same ceil rule.
- Lag: the resend loop was the main hitch. ntfy JSON for specs/stream is parsed off the main thread; live price/delta UI and Dynamic Island updates are throttled to about 1/s (bar-close evaluation and trade tracking still run every tick); signal and execution logs stay capped at 200 rows on each append; the rules list, signal log, positions and execution log use LazyVStack. No design change.

## Bridge v3.26
- True auto spread for non-gold pairs: each symbol's typical spread is the rolling median of this account's live SYMBOL_SPREAD * SYMBOL_POINT, sampled every timer tick over a 200-sample window, seeded from the current spread at startup, and saved to a small Common file (`XAUGoldPro_spread_v326.txt`) so a restart keeps it. Auto limit = max(2.0 x typical, typical + a small tick/point floor). Works on any broker; no standard-account point size is assumed.
- AUTO is now the default: InpMaxSpreadETH / BTC / US100 / US30 / OIL default to 0. A value > 0 is a manual override (suggested: ETH 5, BTC 50, US100 8, US30 12, OIL 0.20). During warm-up (<20 samples) auto uses those same v3.25 values. Gold is unchanged (InpMaxSpread 0.70).
- Experts log for a skip or a place: `spread X (typical Y, limit Z, auto|manual|warmup)`. If you already ran v3.25, MetaTrader will keep the old 5/50/8/12/0.20 inputs — set them to 0, or Reset to default, to use auto. Signals, strategies, AI, consensus, HMAC and the v3.24 poll changes are unchanged.

## Bridge v3.25
- Per-pair max spread inputs in price units (ask-bid), because the old 0.06% of price treated ETH like gold and skipped a 3.00 ETHUSD spread against a 0.99 limit. Gold still uses InpMaxSpread (default 0.70), unchanged.
- Defaults: InpMaxSpreadBTC 50.0, InpMaxSpreadETH 5.0, InpMaxSpreadUS100 8.0, InpMaxSpreadUS30 12.0, InpMaxSpreadOIL 0.20. Set an input to 0 for auto: 15% of the order's SL distance, never tighter than this account's live spread (SYMBOL_SPREAD * SYMBOL_POINT — no standard-account point size). A skip always logs the limit and which input or auto rule was used.
- Pair lots are clamped to each symbol's VOLUME_MIN / STEP / MAX on this account (after the PAIRS_CONFIG signature is checked; HMAC canonicals are unchanged). No standard contract size is assumed. InpMaxSpreadPctOther is kept so saved EA inputs stay aligned, but it is no longer used for the skip. Signals, strategies, AI, consensus and the v3.24 poll changes are unchanged.

## 3.2.12 (19) / Bridge v3.24
- Connect card: "EA NOT responding" can no longer stick. Any message from the EA on the topic (CONNECTED, PAIRS_CONFIG, AI_CONFIG, SPECS, SIGNAL, FILL, PRICE) seen by the next bridge poll marks the EA confirmed and shows "last seen HH:MM (Dubai)". The Reconnect handshake now waits up to ~45 s and re-sends CONNECT every ~15 s. If the EA was last seen more than 30 min ago the card says so instead of claiming it is connected.
- Root cause: the check was a one-shot 15 s handshake, and the EA polled ntfy.sh every 5 s, which sits exactly at the ntfy.sh request limit, so any extra publish (signals, acks) triggered a 429 and a poll pause that made the handshake miss.
- Bridge: InpPollSeconds default 12 (was 5; an existing saved EA input of 5 stays until you change it). The order poll is skipped when the estimated ntfy.sh request bucket is nearly empty. Poll 429 back-off is exponential 30, 60, 120, 240, 300 s and decays one step per 5 good polls instead of resetting after one success. The CONNECTED reply is retried on 429 and is not counted toward InpStreamDailyMax. Signals, strategies, AI rules, consensus and HMAC canonicals are unchanged.

## 3.2.11 (18) / Bridge v3.23
- Signals consensus is now a configurable share of the enabled rules (default 65%, so 7 of 10), shown as a stepper on the Signals tab. The H1 trend must agree; 30M stays a vote but is no longer a hard veto. The old 80% (8 of 10) gate left setups such as SCANNING (7B/2S) stuck forever.
- The same 65% consensus + H1 filter is used by the bridge Pairs engine for Normal, Scalping and Sniper, so non-AI strategy signals fire on gold and every other pair, with a SIGNAL notification and log entry even when the order is blocked.
- New Breakout strategy (selectable on every Pairs card, including GOLD): H1 Donchian 20 close breakout, 3×ATR stop, 2R target (the best result from the gold backtest). Breakout is not session-filtered.
- AI Watcher has Allowed AI Setups toggles (Normal, Scalping, Bounce, Sniper, Liquidity sweep, Breakout; all ON by default). The bridge AI may only choose enabled setups. v3.22 scalp limits still apply. HMAC canonicals are unchanged.

## 3.2.10 (17) / Bridge v3.22
- The Pairs GOLD card now has a symbol picker (GOLD, GOLDmicro, GOLD24-7, XAUUSD) that shares the Connect tab's MT5 SYMBOL and per-symbol lot (defaults: GOLD / GOLD24-7 / XAUUSD 0.01, GOLDmicro 0.10). A change in either tab updates the other and is sent to the bridge immediately. Strategy (tag R) and AI (tag A) gold entries use that symbol and lot (suffix-resolved), overriding InpDefaultSymbol / InpAiDefaultLot. The gold-off gate still covers every gold symbol; existing positions stay managed. HMAC canonicals are unchanged.
- Connect lot hint uses live broker contract size or tick value/tick size ($ per $1 move). GOLDmicro fallback is 1.00 lot ≈ $1 (so 0.10 = $0.10, 0.25 = $0.25). Lot defaults are unchanged.
- Signal and MT5 execution logs are persisted (cap 200, de-duped). FILLs and pair SIGNALS received while the app was in the background or closed are backfilled from ntfy (`?since=<id>&poll=1`) on launch and foreground. Times are Asia/Dubai. ntfy URL/secret are not shown in the logs.
- Pairs engine root cause: v3.21 restart polling used `since=latest`, so PAIRS_CONFIG was lost among PRICE/SPECS messages and the engine stayed idle (`g_pairsPower` false) with no per-pair log. v3.22 loads the last config from a file, polls `since=12h` on restart, and the app pushes PAIRS_CONFIG on launch. Each pair logs a status line every bar (or a 60s warning if the symbol/bars/session is missing). A SIGNAL is posted to the app even when the trade is blocked, with the reason. FILL and SIGNAL posts are exempt from the ntfy price-stream daily budget.
- AI: scalps only at confidence ≥90 with min 0.8 ATR SL and 1.2 RR, at most 1 of the last 4 AI trades, and never when a swing/bounce/liquidity/breakout setup is valid (prefer Normal/Liquidity/Bounce/Breakout). No counter-trend entries against the H1/M30 trend or a strong impulse unless a confirmed M5 liquidity sweep plus reversal close exists. No stacking a same-direction AI trade while a previous AI position (our magic + XAUGoldPro comment only) is in drawdown. Manual positions are not counted toward AI caps and their SL/TP are not moved. Chosen mode and reason are logged.

## 3.2.9 (16) / Bridge v3.21
- Trade Alerts already shipped in 3.2.8. This build adds Max AI Positions (1-4, default 2): Signals tab for gold (synced with the GOLD Pairs card), and a stepper on every Pairs card. Sent in AI_CONFIG / PAIRS_CONFIG as `aiMaxPositions` / `aiMax` without changing HMAC canonicals.
- Gold AI watcher orders now use tag A (mode letter stays in the note) so AI breakeven and Trade Alerts apply. Cap is per symbol, including pending tag-A orders. Trade Alerts label tag A as AI.
- Built-in Pairs engine in the Bridge EA (InpPairsEngine=true). No Python VPS engine or QuoteFeeder required. BTCUSD, ETHUSD, US100, US30 and OILCash trade independently of gold (OnTimer, not gold ticks). The EA can be attached to any chart; gold is resolved explicitly (never from a non-gold `_Symbol`).
- The GOLD card on Pairs is the master gold switch for every gold symbol (GOLD, GOLDmicro, XAUUSD, any suffix). When Strategy auto and AI Watcher are both OFF, the bridge opens no new gold trades — including the M5 AI watcher on InpDefaultSymbol (e.g. GOLDmicro) — and still manages existing gold positions. Other pairs are unchanged. The GOLD card AI Watcher and Signals AI WATCHER 24/7 are one switch.
- OILCash added (Pairs card, Market chip/row, Chart switcher with TradingView `TVC:USOIL`). Market price for oil comes from the MT5 bridge bid/ask (no public CFD feed).
- Optional VPS Python engine is still in `server-engine/`. If you run it, set InpPairsEngine=false. Emergency hard stop for gold: set InpGoldTradingEnabled=false (or InpAiStartEnabled=false for the watcher only).

- Sources/Theme.swift (new): glass-and-blue colors, glassCard, FloatingTabBar.
- Sources/XAUGoldProApp.swift: card/background colors -> Theme; MainTerminalView uses the floating bar and a 5th "Pairs" tab.
- Sources/Pairs.swift (new): per-pair ON/OFF, mode, timeframe, lot, MT5 symbol; sends a signed PAIRS_CONFIG to the server. Master power OFF sends everything disabled.
- XAUGoldPro_Bridge_v3.mq5: spread / entry-deviation limits for non-gold symbols are % of price (new inputs InpMaxSpreadPctOther, InpMaxDevPctOther). Gold limits unchanged.
- server-engine/: Ubuntu engine (signals, backtest, signed orders in the same format), ea/QuoteFeeder.mq5, README_VPS.md.
- Gold-only parts of the app (chart, Market tab, built-in layers) are unchanged.
- Per-pair AI Watcher: switch on every pair in the Pairs tab (config v2, signed with minConf + ai flag). The server asks Gemini on each closed bar of AI-enabled pairs and trades when confidence >= Min AI Confidence. Key lives only in server .env (GEMINI_API_KEY).
