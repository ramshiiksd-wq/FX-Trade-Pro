# LEARNINGS (long-term memory of the daily Claude learning run)

Read this first on every run. Add dated findings at the top of the right section. Keep it short: merge, don't repeat.
A finding needs evidence (counts, TP %, dates). Nothing here changes the app by itself: code changes are proposed, the owner approves.

## Market behaviour (XAUUSD, Dubai time)
- 2026-12-16: gold kept falling, ~3690 -> ~3622-3630 (UK CPI + US retail sales day). Sell side paid; buys lost. Thu Dec 17: BoE/ECB decisions + US jobless claims (afternoon/evening Dubai).
- 2026-12-15: gold weak, ~3780 (Dec 10) -> ~3690-3705 (Dec 15, US PPI day). Fed hiked Dec 9 (4.00-4.25%). Central-bank week: BoE/ECB Thu, BoJ Fri.

## Method results (from learning-data/signals.csv, trades.csv, analyze_results.csv)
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
- 2026-12-15 REJECTED: skip 5M signals 19:00-20:59 Dubai. Test: Engulfing 5M, SL=2-candle extreme (risk $2-15), TP 2R,
  XM M5 seed Jul-2025..Nov-2026, 60/40 split, no spread. IS: all +$521, skip19-21 +$683. OOS: all -$769, skip -$914
  (19-20h alone was +$146 OOS). Hour filter does not hold out-of-sample. Live 19h losses likely news/US-open, not a stable hour edge.

## Proposed changes waiting for the owner
- 2026-12-15 RETEST ALL (research/backtest-2026-12 runall.py on XM M5 seed resampled, Jul-2025..Nov-2026, 70/30 split, spread incl, no M1).
  Only robust winner: $30-$50 Trend breakout (break 50-bar high/low, TP $30 SL $30): TEST M15 n=163 PF 1.15 +$346 win 55%;
  M30 n=106 PF 1.28 +$394 win 58%; H1 n=70 PF 1.35 +$316 win 59%; 89-100% of its settings profitable on test.
  Weak/maybe: Momentum 10-bar burst M5 (test PF 1.11 but only 11% of settings profit), EMA21 pullback M15 PF 1.08.
  All 5M candle/S-R/pullback/EMA9 scalps lose on test (PF 0.74-0.95). Live app "$30-$50 Trend Move" was 0/4 on Dec 10-15 -> check app uses 50-bar break + $30/$30.
  PROPOSAL: use only $30-$50 Trend breakout on M30/H1 (demo first); turn off 5M scalps. Owner has not approved.
- 2026-12-15 OWNER: will try Simple Breakout 5M on demo/0.01 lot for 2 weeks (to ~2026-12-29). Each run: report its TP/SL/net. Also tested TP 1x/1.5x/2x SL on Engulfing 5M with $0.30 spread: wins 49%/39%/32% (newest 40% of data), all lose -> smaller TP alone does not fix it.
- 2026-12-15: review "blocked by backtest" rule: blocked signals had better TP % (27%) than allowed ones (16%) this week. Watch 1 more week before changing.
