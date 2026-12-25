# LEARNINGS (long-term memory of the daily Claude learning run)

Read this first on every run. Add dated findings at the top of the right section. Keep it short: merge, don't repeat.
A finding needs evidence (counts, TP %, dates). Nothing here changes the app by itself: code changes are proposed, the owner approves.

## Market behaviour (XAUUSD, Dubai time)
- 2026-12-25 (Fri, Christmas): market closed. Dec 24 evening: bounce faded, ~3629-3633 at 21:30 Dubai. Week ahead thin: Mon Dec 28 normal hours, low volume; FOMC minutes (Dec 9 meeting) likely Wed Dec 30 ~23:00 Dubai (check); Jan 1 closed. Theme still strong USD / Fed hike bets.
- 2026-12-24 (Thu, Christmas Eve, thin early close): bounce day after 6 down days. App data: ~3625-3635 early -> ~3650-3660 by 13-14h. Web search had no fresh 2026 news. Fri Dec 25 closed; Mon Dec 28 normal, thin holiday week (US Jan 1 closed).
- 2026-12-23 (Wed, PCE day): gold ~3600, hot core PCE 3.4% y/y kept Fed hike bets firm (~83%); price flat to slightly down, tested Tue low (~3586). Dec 24 thin early close, Dec 25 closed, Dec 28 normal.
- 2026-12-22 (Tue): fall went on, ~3611 (05h) -> ~3586 (15:45 Dubai), 5th down day of 6 (strong USD / Fed hike bets). Web search gave no fresh 2026 news this run. Wed Dec 23 US PCE + GDP + durables ~17:30 Dubai = main risk; Dec 24 early close, Dec 25 closed.
- 2026-12-21 (Mon): open ~3661-3667, early pop to ~3687 (03-08h), then steady fall to ~3617-3621 by 21:15 Dubai (4th down day of 5). Drivers: strong USD, Fed hike bets (Jan hike priced ~85% on Dec 14). Tue Dec 22 quiet (UK GDP 11:00 Dubai); Wed Dec 23 US PCE + GDP final + durables ~17:30 Dubai = main risk; Dec 24 early close, Dec 25 closed.
- 2026-12-20 (Sun): market closed. Week ahead: Mon Dec 21 quiet (open ~03:00 Dubai, thin holiday trade); Tue Dec 23 US PCE + GDP ~17:30 Dubai = main risk; Dec 24 early close, Dec 25 closed.
- 2026-12-19 (Sat): market closed. No new app data since last run (signals last 18 Dec 21:30, trades 19:05) -> no new method numbers. Next week: Mon open ~03:00 Dubai, thin pre-Christmas trade; Tue Dec 23 US PCE + GDP ~17:30 Dubai = main risk; Dec 25 closed.
- 2026-12-18 (Fri, BoJ day): gold fell again ~3714 (00h) -> ~3628 (19h), small bounce ~3646 by 21:30. Weekend next; Tue Dec 23 US PCE + GDP (~17:30 Dubai) is next big risk.
- 2026-12-17: BoE/ECB day. Gold bounced from ~3622-3663 to ~3706 by 21:40 Dubai (evening rally). Fri Dec 18: BoJ decision ~12:00 Dubai (Japan CPI early morning).
- 2026-12-16: gold kept falling, ~3690 -> ~3622-3630 (UK CPI + US retail sales day). Sell side paid; buys lost. Thu Dec 17: BoE/ECB decisions + US jobless claims (afternoon/evening Dubai).
- 2026-12-15: gold weak, ~3780 (Dec 10) -> ~3690-3705 (Dec 15, US PPI day). Fed hiked Dec 9 (4.00-4.25%). Central-bank week: BoE/ECB Thu, BoJ Fri.

## Method results (from learning-data/signals.csv, trades.csv, analyze_results.csv)
- 2026-12-25 run: new rows = Dec 24 16:20-21:45 (thin holiday evening). Analyze 20 TP/SL: 0 TP, -$233 (5M 0/14 -$135, 15M 0/5 -$83, 4H 0/1 -$14); BUY 0/15 -$185, SELL 0/5 -$48.
  Worst: EA Watcher 0/4 -$36, Inside-Bar 0/3 -$26, S/R Bounce 0/5 -$26. trades.csv after 16:20: 35 trades 12 wins net -$4.8 (NY ORB 2 +$31.7, DN +$10, EA WATCHER -$14.5).
  Lesson: thin pre-holiday evenings = no edge, every method lost -> candidate rule: pause Analyze Trade after 16:00 on early-close days (needs owner OK). No Windows files yet.
- 2026-12-24 day (data 00:10-16:20 Dubai, upload ~16:39), Analyze 96 TP/SL: 39 TP (41%), net +$270. By TF: 5M 25/63 +$155, 15M 5/15 +$79, 30M 5/7 +$140, 1H 4/8 +$21, 4H 0/3 -$125.
  UP day: BUY 35/66 +$565, SELL 4/30 -$296 (day-trend side wins again, now 6 of 7 days; side flipped today). Hours 00-04h 12/27 -$11, 04-08h 6/31 -$128, 08-12h 19/24 +$494, 12-17h 2/14 -$85.
  Best n>=3: Pullback Scalp 5M 3/5 +$22, Break & Retest 5M 2/4 +$14, Momentum Thrust 5M 2/5 +$13, EA Watcher 5M 3/8 +$11. Worst: FVG CE+4H 5M 0/4 -$22, S/R Bounce 15M 0/3 -$20, Inside-Bar 5M 1/5 -$14.
  !! Backtest block was WRONG today: blocked 29/49 TP +$674 vs not blocked 22/73 -$376 (reverses 3 of 4 earlier days). Mixed overall -> keep watching, no change.
  Analyze Trade: SENT 26 (3 TP / 13 SL / 10 open, -$82 move; mostly early SELLs into the bounce). BLOCKED 28: 25 by "Auto Trade OFF" 00:35-06:55 (16 later TP, 2 SL) - all BUY, would have paid; 2 by 4H trend guard (1 TP, 1 SL); 1 ATR rule (SL).
  trades.csv today: 30 trades 21 wins net +$35.7 (MANUAL 6 +$11.8, DN +$8, BR +$4.8).
- 2026-12-23 run: NO new data. Last iPhone upload 22 Dec 16:02 Dubai (~30 h old); no Windows files ever. Numbers = Dec 22 entry.
- 2026-12-22 day (data to 15:45 Dubai, upload 16:02), Analyze 114 TP/SL: 31 TP (27%), net +$102. By TF: 5M 13/68 -$191, 15M 7/24 -$7, 30M 6/16 +$78, 1H 4/5 +$173, 4H 1/1 +$49.
  SELL 27/87 +$235, BUY 4/27 -$133 (day-trend side wins, 5th day in 6). Hours 02-08h 21/71 +$143, 09-14h 10/41 -$28.
  Worst n>=3: Donchian 15M 0/3 -$32, Momentum Thrust 5M 0/4 -$32, Flag 5M 0/3 -$23, Donchian 5M 0/3 -$19, Engulfing 5M 1/6 -$17. Best: 4H+EMA9/21 5M 2/4 +$8.5, EA Watcher 5M 3/6 +$3.
  !! Analyze Trade SENT 145 orders today (all methods, 5M-4H, 0.01 lot) - not the 3-method setup. SENT now gets results: 23 TP / 71 SL / 49 open, net -$225 move
  (5M 13/58 -$145, 30M 2/11 -$83, 15M 7/23 -$7, 1H 1/2 +$9). trades.csv today: 97 EA trades 34 wins net -$177.8 (DN Donchian 0/7 -$60, Y S/R -$32, TE 6/6 +$28.5, T +$26). No MANUAL trades.
  3 blocked: 2 would have hit SL, 1 (OB BUY, 4H guard) SL -> blocks were right.
- 2026-12-21 day (02:00-21:28 Dubai), Analyze 279 TP/SL: 114 TP (41%), net +$328. By TF: 5M 72/169 +$265, 15M 30/65 +$241, 30M 9/29 -$61, 1H 3/15 -$93, 4H 0/1 -$24.
  Down day again: SELL 86/173 +$708, BUY 28/106 -$380 (4th day in 5: day-trend side wins). Hours 02-08h 43/128 -$406 (early pop then drop), 09-14h 16/49 -$36, 15-23h 55/102 +$770.
  signals.csv: not blocked 72/131 +$631 vs blocked by backtest 19/57 -$70 (block helped; 3 of last 4 days).
  Best n>=3: Pullback Scalp 15M 5/7 +$80, Momentum Thrust 5M 5/8 +$77, FVG 50% CE+4H 5M 11/13 +$60 / 15M 5/6 +$55, 4H Trend+EMA9/21 5M 4/5 +$40.
  Worst: $30-$50 5M 0/3 -$60, EA Watcher 30M 0/3 -$37, HL/LH 5M 3/14 -$31 (1H 0/3 -$26), Simple Breakout 5M 2/10 -$27 (owner demo test: weak).
  ON 3 methods (Analyze): Flag 30M 1 TP +$31.7 (18:25); $30-$50 1H / Donchian 1H none. Analyze Trade SENT 16 orders 08:00-19:00, ALL SELL, now many methods on
  15M/30M (Break & Retest x6, FVG CE x3, London ORB x2, Flag x2, 4H+EMA9/21, Triangle, $30-$50 15M) -> owner seems to have changed the ON list (not the Dec 17 setup). 2 blocked 07:04 (Auto Trade OFF).
  trades.csv today: MANUAL 48 trades 34 wins +$40.2; EA small.
- 2026-12-20 run: new rows only Fri 18 Dec 21:42 -> Sat 02:00 (last close of the week). Analyze 15 TP/SL: 3 TP, net -$83. 5M 3/11 -$5.8, 15M 0/1 -$20.9, 30M 0/1 -$12.4, 1H 0/2 -$44.
  SELL 0/9 -$95.6, BUY 3/6 +$12.5 (late-Friday bounce: sells into the drop end lost). signals.csv: 8 Analyze 5M signals, 1 TP (S/R Bounce BUY +$7.4); no ON-method signal, no SENT order. No new idea tested (weekend).
- 2026-12-18 day (02:00-21:42 Dubai), Analyze 149 TP/SL: 40 TP (27%), net -$331. By TF: 5M 22/92 -$139, 15M 10/32 -$52, 30M 6/15 -$33, 1H 2/9 -$57, 4H 0/1 -$51.
  Down day: SELL 37/98 +$231, BUY 3/51 -$562 (3rd day: side with the day trend wins, other side loses big). Hours 02-08h 5/48 -$495 (buys into the drop),
  09-14h 15/37 +$102, 15-21h 20/64 +$62 (evening NOT worst today -> hour pattern not stable, matches Dec 15 OOS test).
  signals.csv blocked by backtest 13/50 -$9 vs not blocked 26/83 +$5 (about equal). Best n>=3: Donchian 96 5M 2/3 +$19.5, Simple Breakout 5M 2/4 +$6.9, Pullback 15M 2/5 +$6.6.
  Worst: S/R Bounce 5M 0/14 -$41 (bad 3 runs in a row), Scalping 5M 0/3 -$38, Momentum Thrust 5M 1/7 -$33.
  ON methods: Flag 30M SELL 12:30 TP +$32.15 and Flag 1H 11:00 TP +$37.2 (Analyze rows); $30-$50 1H / Donchian 1H none today. No Analyze Trade order
  sent today (last SENT = Flag 30M BUY 00:01). Since 17 Dec 17:10 only ON methods sent -> 5M OFF works. SENT rows never get TP/SL result in signals.csv (stay OPEN).
- 2026-12-17 day (02:00-21:40 Dubai), Analyze 103 TP/SL: 31 TP (30%), net -$197. By TF: 5M 21/66 -$80, 15M 5/23 -$102, 30M 4/9 +$43, 1H 1/5 -$58.
  Blocked by backtest 15/60 -$282 vs not blocked 16/43 +$85 (block helped 2nd day in a row). BUY 24/61 +$59, SELL 7/42 -$255 (up day, reverse of Dec 16).
  Hours: 02-08h 12/27 +$143; 09-20h 16/73 -$373 (evening/afternoon worst again). Best n>=3: EA Watcher 5M 3/4 +$23, Inside-Bar 15M 2/3 +$15, Engulfing 5M 4/11 +$10.
  Worst: S/R Bounce 15M 0/6 -$40, EMA9 Cross 5M 0/3 -$34, Donchian 96 5M 0/4 -$29. Simple Breakout 5M 2/5 +$1.9 (15M 0/2 -$25.7).
  ON methods: $30-$50 1H 1 SL -$20, Flag 30M 1 expired +$2.45, Donchian 1H none. Analyze Trade SENT 29 orders 05:05-17:10 (mostly 5M/15M,
  before owner set 5M OFF?) - check next run that only the 3 ON methods send. trades.csv today: MANUAL 30 trades 22 wins +$52.7; EA tags small (-$3.7 total).
- 2026-12-16 signals.csv (123 sig, Dec 10-16; 107 TP/SL, 89 of them today): 42 TP (39%), net +$467 move. Strong down day -> SELL 39/82 TP +$712, BUY 3/25 -$246.
  Not blocked 31/71 TP (44%) +$433; blocked by backtest 11/36 (31%) +$33 -> today the block helped (reverse of Dec 15). Keep watching.
  Best (n>=3): Pullback Scalp 5M 4/8 +$31.1, Momentum Thrust 5M 2/4 +$29.8, Engulfing 5M 4/7 +$23.6 (Engulfing good 2 runs in a row).
  Worst: Higher-Low/Lower-High 5M 0/6 -$46.5, EA Watcher 5M 0/6 -$38.1, Simple Breakout 5M 0/4 -$31.2, S/R Bounce 5M 0/5 -$16.8.
  By Dubai hour: 03-14h 42 sig 34 TP +$816; 17-23h 40 sig 5 TP -$345 (2nd time evening is worst, but Dec 15 OOS test said hour filter not robust).
  Simple Breakout (owner demo test): Dec 16 = 5M 0/4 SL, 15M+30M 12:30 both TP (+$21.6, +$31.7).
  trades.csv Dec 16: MANUAL 181 trades, 90 wins, net -$136.2 (file now only has today's rows from Dec 8 filter).
- 2026-12-14 baseline: Analyze results log 7 TP / 18 SL (28% win), net −$267. 1y backtest: Momentum 5M 36% win PF 0.79,
  Simple Breakout 5M 33% PF 0.99, EMA 9 Cross 5M 24% PF 0.93, Momentum Thrust 5M 28% PF 0.97 (all red).
  With Min TP 60% Auto Pick switched nothing ON (4.6.4 added per-timeframe TP leaders).
- 2026-12-15 signals.csv (Dec 10-15, 142 closed TP/SL): 32 TP (23%), net -$756 move. Blocked: 85 sig, 23 TP (27%), -$323;
  not blocked: 57 sig, 9 TP (16%), -$433 -> backtest block is NOT removing the worst signals.
  Best (n>=4): Simple Breakout 5M 3/5 TP +$34.8, Engulfing 5M 5/9 +$28.7, S/R Bounce 15M 2/4 +$8.2.
  Worst: Pullback Scalp 5M 3/16 -$47.1, Breakout 5M 0/4 -$46.2, Momentum Thrust 5M 0/5 -$45.5, EA Watcher+Gemini 5M 0/7 -$35.9.
  By Dubai hour: 19:00 worst (14 sig, 3 TP, -$159), 16-20h = 63 sig -$376. SELL 16/76 -$447, BUY 16/66 -$308. Small sample (5 days).
  trades.csv since Dec 8: MANUAL 305 trades +$184.5 net; LEVEL SCALPER 34 trades -$2.44 (11 wins); LEVEL BOUNCE 3 -$11.39.

## New method ideas (tested / pending / rejected)
- 2026-12-25: no idea tested (holiday, market closed). FVG CE+4H still next candidate.
- 2026-12-23: no idea tested (no new data). FVG CE+4H still next candidate.
- 2026-12-22: no new idea tested (time spent on 145-order check). FVG CE+4H still next candidate (live SENT today 4/9 filled TP, +$27).
- 2026-12-21: no new idea tested this run. Candidate for next run: FVG 50% CE + 4H trend (16/19 TP live today) -> backtest on XM M5 with OOS split.
- 2026-12-17 TESTED owner's "big red after green at top" (and mirror) on M5, entry at close, fixed TP $3/4/5 x SL $2/3/4/5, spread incl:
  2668 signals (~4/day), ALL 12 combos lose in train AND test (net -$1045 to -$1531 price move; TP5/SL2 wins 22%, TP3/SL5 57%). Sell and buy both lose.
  Rally-pause-break version: 5M works 51% sell / 46% buy at 1:1, 15M 46%. REJECT. Small $2 SL = spread is 20% of risk. Owner sees it on M1 too.
  M1 TEST (owner export GOLD M1 2026-08-20..11-25, 94,915 bars, spread med $0.51, 70/30 split): big red/green after rally 2944 sig (~45/day),
  all 9 combos TP $3-5 x SL $2-5 lose in train AND test (-$1226 to -$1424, win 22-56%). Rally-pause-break 367 sig: all 9 lose (-$107 to -$199). REJECT on M1 too.
  1M+5M TOGETHER (same M1 file): 5M signal + M1 signal same side inside that 5M bar = 116 sig, all 9 combos lose (-$31 to -$116; best TP4/SL5 53% win,
  sells ~flat -$8..+$4, buys -$35..-$79). M1 break at a 5M 2-ATR run top/bottom = 1183 sig, all lose (-$398 to -$614). REJECT. Sell side at tops
  is the 'least bad' every time; only idea left: SELL-only with trend filter.
  WITH-TREND FILTER both sides (H1 EMA50 or 5M EMA200, TP $3-5 x SL $2-5): every pattern still loses in total (1M big candle -$512..-$826,
  5M big candle -$88..-$248, 1M pause-break -$22..-$98, 1M+5M -$2..-$72). Test period (27 Oct-25 Nov) small plus in some (1M+5M +$1..+$16, n~15)
  but train loses -> not stable. FINAL: owner's reversal-candle pattern has no edge on 1M/5M/15M, with or without trend. Stop testing variants.
- 2026-12-17 TESTED rally exhaustion (owner's M1 chart 22:25 Dubai top): run >= 2-3 ATR over 6/12 bars, then 2-3 small bars (<= 0.4/0.6 ATR)
  near the high, enter on close below the pause low (mirror for buys), SL top +0.1 ATR, TP 1.5/2R, 48-bar max; XM seed, 70/30 split (test from
  2026-06-25), spread incl, 64 settings/TF. No M1 history in repo (M5/M15 only). M5: 25% of settings profit in both periods, median test PF 1.09;
  best-by-train (k12 m3 f2 1.5R sell only) train n111 PF 1.49 +$166 / test n22 PF 1.29 +$20. M15: 19%, median test 0.82. REJECT (not robust, few trades).
- 2026-12-17 WHY SO MANY SL (1-year XM, app-like rules): SL trades that first went +0.5R: 49-57%; +1R: 23-33%. SL trades whose old TP was
  still hit later: 5M 62-85%, 15M 56-72%, Flag 30M 48%, Donchian 1H 57%, $30-$50 1H 76% (stops sit inside normal noise). SL within 2 candles:
  5M 15-45%. Spread = ~10% of the stop on 5M Engulfing / Inside-bar, 4-6% on 15M, 2% on 1H. Against-H4 share SL vs TP: Flag 30M 39 vs 26,
  HL/LH 1H 45 vs 36, Engulfing 15M 42 vs 37 (others equal). ADX < 20 and distance from EMA20: no difference.
  Wider stop test (SL x1.5 / x2, TP same or x1.5): win rate up 8-17 points but PF not better (losses bigger), e.g. Engulfing 5M 0.87 -> 0.91-0.93,
  Donchian 1H 1.47 -> 1.45-1.57, $30-$50 1H 1.53 -> 1.04-1.29 (worse). Only Doji break 15M SL x1.5 improved both periods (1.25/1.20 -> 1.30/1.44).
- 2026-12-17 H4 sweep of the research families (research/backtest-2026-12 rules, best-by-train, % of settings profitable in BOTH periods):
  Higher-low / lower-high H4 (k3, both swings, 3R): train PF 1.67 n70, TEST 2.39 n31 +$947, 67% = GOOD. 10-bar burst H4 (1.5 ATR, 2.5R): train 1.43,
  test 1.33 +$375, 78% = good. EMA cross+trail / close-EMA9 cross H4: 67%, test PF 1.12-1.24 (ok). $30-$50 H4 100% (test 1.20 with $15/$40).
  Engulfing H4 test 0.81, pin bar 0.66, OB 0.48 (n7), RSI 60/40 22%, inside bar 17%, stretch 17% = no.
- 2026-12-17 H4 check (app settings): Donchian 96 train PF 2.27 (n39) / test 3.14 (n12, +$428); $30-$50 train 1.71 (n90) / test 1.93 (n24, +$229);
  Flag train 0.83 (n44) / test 1.56 (n17) = not stable. 4H buttons added to Analyze Trade (4.9.1); few trades, small samples.
- 2026-12-17 TESTED NY Open Breakout (range = 60/30 min before 9:30 NY or first 15/30 min after, first close beyond it until 12:00 NY,
  SL range or mid, TP 1-3R, 4 h max, optional H4 EMA50 / D1 EMA20 trend; 96 settings, M5). REJECT: no trend filter 19% of settings profit;
  with trend 94% profit on test BUT the train period lost (pre-open range PF 0.67-0.89) or was flat (first 30 min PF 0.92-1.08) = not stable.
- 2026-12-17 TESTED bigger-trend filter (trade only with the last completed H4 EMA50 or D1 EMA20 side):
  Flag 30M: train 1.33 -> 1.35 (H4) / 1.38 (D1), TEST 1.45 -> 1.84 / 1.94, DD 294 -> 223 / 144 (n 95 -> 66 / 56) = GOOD, improves both periods.
  Flag 15M: train 1.14 -> 1.36 / 1.27, test 1.05 -> 1.17 / 1.15 (weak positive). Donchian 96 1H: test 1.47 -> 1.28 / 1.38 (worse, keep without).
  $30-$50 1H: no change (already trend-filtered). Engulfing 5M still loses (0.85-0.88). Engulfing 15M / Doji 15M: mixed.
  PROPOSAL: add an H4 (or D1) trend filter to Flag Breakout (owner decides).
- 2026-12-17 TESTED ADX(14) range filter (only trade when ADX >= 20/25/30 on the signal TF), app settings, test Jun-Nov 2026:
  Flag 30M PF 1.45 -> 1.58 / 1.85 / 2.43 (n 95 -> 86 / 66 / 50, DD 294 -> 108) BUT train did not improve (1.33 -> 1.23 / 1.42 / 1.36) = maybe.
  Donchian 96 1H 1.47 -> 1.44 / 1.64 / 0.78 (no). $30-$50 1H 1.53 -> 1.53 / 1.55 / 1.41 (no). Engulfing 5M 0.87 -> 0.82 / 0.81 / 0.72 (still loses).
  Engulfing 15M 1.03 -> 1.12 / 1.10 / 1.36 (n 138, train 1.21 at 30, weak). Flag 5M/15M, Donchian 15M, Doji 15M: mixed, no clear gain.
  Verdict: ADX does not fix the losing methods; optional ADX>=25 for Flag 30M only, watch live before relying on it.
- 2026-12-17 TESTED from owner's marked 16 Dec charts (owner M5 export Dec 10-16 matched the app's Analyze Engulfing exactly).
  Engulfing with an open-gap tolerance (0 / 0.05 / 0.10 / 0.20, 48 settings/TF): REJECT. App setting (2R, EMA50) test PF: 5M 0.87 -> 0.92 with
  $0.10 tol (still loses, 0% of settings profit), 15M 1.03 -> 0.97, 30M 0.92 -> 0.90, 1H 0.84 -> 0.86. Keep the exact rule.
  Doji break (body <= 15-35% of range, next close beyond it, SL other side, 36 settings/TF): 5M REJECT (0% settings profit, median PF 0.83);
  15M weak-maybe (best PF 1.20 +$568 n=338, 72% settings profit, median 1.04); 30M flat (33%); 1H weak (best 1.06 +$113, 81%, median 1.10).
  On 16 Dec the with-trend continuation marks (flags / pauses in the 20:50-23:05 server-time rally) were caught and won; counter-trend bottoms are never bought.
- 2026-12-17 TESTED bull / bear flag (owner's chart idea): impulse >= m ATR over k bars, then f small bars (retrace < 50%, flag range
  <= 60% of impulse), entry on close beyond the flag, SL beyond the flag +0.1 ATR (0.5-4 ATR), TP 1.5-3R, BE 0/1R, EMA50 filter 0/1
  (144 settings / TF, same split/spread as above). M30 PASS: best TEST n=108 win 34% PF 1.61 +$529 (buy +$320, sell +$208), 97% of settings
  profitable, median test PF 1.62 (k10 m2 f2 3R BE1R EMA50). H1 maybe: 90% settings profitable, median PF 1.27, best-by-train flat (PF 1.01).
  M15 coin-flip (49%, median 0.99). M5 REJECT (32%, median PF 0.92, best -$76).
- 2026-12-17 TESTED (owner's friend's app): XM M5 seed -> M15/M30/H1, Jul-2025..Nov-2026, 70/30 split (test from 2026-06-26), spread incl,
  SL 1-2 ATR, TP 1-3R, break-even 0/1R, EMA200 filter 0/1 (48 settings each). Donchian 96 breakout (close beyond 96-bar high/low):
  H1 PASS: best TEST n=41 win 37% PF 1.59 +$400 (buy +$204, sell +$196), 100% of settings profitable on test; plain SL 1.5 ATR / TP 2R: n=50 PF 1.47 +$376.
  M15 test PF 0.93 -$105 (29% settings profit), M30 PF 0.93 -$84 (33%) -> REJECT on M15/M30.
  Bollinger 15/1.5 breakout: M15 test PF 1.12 +$398 but only 17% of settings profit; M30 PF 0.94; H1 PF 0.96 -> REJECT (not robust).
  Matches 2026-12-15: slow breakouts (50-96 bars) on H1 are the only edge seen so far.
- 2026-12-15 REJECTED: skip 5M signals 19:00-20:59 Dubai. Test: Engulfing 5M, SL=2-candle extreme (risk $2-15), TP 2R,
  XM M5 seed Jul-2025..Nov-2026, 60/40 split, no spread. IS: all +$521, skip19-21 +$683. OOS: all -$769, skip -$914
  (19-20h alone was +$146 OOS). Hour filter does not hold out-of-sample. Live 19h losses likely news/US-open, not a stable hour edge.

## Proposed changes waiting for the owner
- 2026-12-25: holiday guard - skip Analyze Trade orders after 16:00 Dubai on early-close days (Dec 24/31). Evidence so far 1 day only (Dec 24 evening 0/20, -$233) -> wait for Dec 31 before coding.
- 2026-12-22: URGENT check: Analyze Trade sent 145 orders (all methods, 5M incl). 5M orders 13 TP / 45 SL. Proposal: turn 5M OFF again in Analyze Trade and keep only the tested ones (Flag 30M + 4H filter, Donchian 1H, $30-$50 1H). SENT results now logged (Dec 18 request partly done; 49 still OPEN).
- 2026-12-21: (a) Still open: SENT rows stay OPEN in signals.csv -> app should log real result. (b) Owner: confirm which methods are now ON in Analyze Trade (16 SELL orders on 15M/30M today, not only the 3 from Dec 17) so runs can score the right list.
- 2026-12-18: (a) Analyze Trade SENT rows stay OPEN forever in signals.csv -> app should write the real result (TP/SL/close $) so runs can score real orders.
  (b) Flag 30M SELL 12:30 not sent = owner had Analyze Trade OFF on 18 Dec because of too many SL (owner said). Running table: 18 Dec 5M -$139, 15M -$52, 30M -$33,
  1H -$57, 4H -$51; ON methods (Analyze) +$32 (Flag 30M). S/R Bounce 5M: 0/25 over Dec 16-18, keep OFF.
- 2026-12-17 OWNER SETUP (app 4.9.1, EA v3.56): Analyze Trade ON + "Analyze Trade only" ON; buttons ON = $30-$50 Trend Move 1H,
  Donchian 96 1H, Flag Breakout 30M (4H trend filter). All 5M OFF. OWNER ASKED: every run, for each trading day (02:00-02:00 Dubai) report
  (1) the 3 ON methods: signals, TP/SL, net move, and real Analyze Trade orders (SENT / BLOCKED + why) from signals.csv source "Analyze Trade";
  (2) Analyze results per timeframe (5M / 15M / 30M / 1H / 4H): TP, SL, net; keep a running table here for 2-4 weeks.
  If 5M (or any OFF method) stays green on most new days, say so; if an ON method keeps losing, say so. 17 Dec (to ~22:00): 5M +$148,
  15M +$18, 30M +$93, 1H -$137, 4H -$34; ON methods -$17.55 ($30-$50 1H SL -$20, Flag 30M exp +$2.45, Donchian 1H no signal).
- 2026-12-15 RETEST ALL (research/backtest-2026-12 runall.py on XM M5 seed resampled, Jul-2025..Nov-2026, 70/30 split, spread incl, no M1).
  Only robust winner: $30-$50 Trend breakout (break 50-bar high/low, TP $30 SL $30): TEST M15 n=163 PF 1.15 +$346 win 55%;
  M30 n=106 PF 1.28 +$394 win 58%; H1 n=70 PF 1.35 +$316 win 59%; 89-100% of its settings profitable on test.
  Weak/maybe: Momentum 10-bar burst M5 (test PF 1.11 but only 11% of settings profit), EMA21 pullback M15 PF 1.08.
  All 5M candle/S-R/pullback/EMA9 scalps lose on test (PF 0.74-0.95). Live app "$30-$50 Trend Move" was 0/4 on Dec 10-15 -> check app uses 50-bar break + $30/$30.
  PROPOSAL: use only $30-$50 Trend breakout on M30/H1 (demo first); turn off 5M scalps. Owner has not approved.
- 2026-12-15 OWNER: will try Simple Breakout 5M on demo/0.01 lot for 2 weeks (to ~2026-12-29). Each run: report its TP/SL/net. Also tested TP 1x/1.5x/2x SL on Engulfing 5M with $0.30 spread: wins 49%/39%/32% (newest 40% of data), all lose -> smaller TP alone does not fix it.
- 2026-12-15: review "blocked by backtest" rule: blocked signals had better TP % (27%) than allowed ones (16%) this week. Watch 1 more week before changing.
