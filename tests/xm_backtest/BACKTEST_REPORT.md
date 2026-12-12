# XM GOLD backtest report: every mode in the app
Data: your MT5 exports. M5 2025-07..2026-11, M15 2023-01..2026-11, M1 2026-08..2026-11, real per-bar spread (about $0.40-0.50).
PF = profit factor (above 1 = profit). Entry at the next bar open plus spread, stop checked before target, 1 oz per trade. Train / Test are two separate periods
(M15 data: 2023-01..2025-06 / 2025-07..2026-11; M5 data: 2025-07..2026-02 / 2026-02..2026-11; M1: 2026-08..2026-10-08 / after).
Not a promise: 2025-26 was a strong gold uptrend, many settings were tried (best cells are partly luck), and the app itself was not run (no Xcode/MetaTrader here).

## 1. Summary: before and after (PF train / test)
| Mode | Before | After | What changed |
|---|---|---|---|
| Normal | 0.96 / 0.97 | 1.17 / 1.14 | H4 trend must agree, 3 x ATR stop (cap $40), needs 8 of 10 rules (Normal only) |
| Sniper MTF | 1.16 / 1.02 | 1.34 / 1.23 | ADX gates 22/18 -> 18/15, stop 3 x M15 ATR (cap $30) |
| Level Bounce (15M) | 1.09 / 1.10 | 1.25 / 1.13 | target 2R -> 3R. 5M and 5M+15M lose, use 15M only |
| Scalping | 1.28 / 1.12 (M1) | unchanged | exact rules already earn; stop clamp raised $14 -> $24. Small fixed $2-3 stops lose |
| Breakout 30M | 1.08 / 1.13 | 1.12 / 1.41 | 1H/30M trend filter, caps doubled ($30/$50/$80) |
| Small Trend 15M | n/a / 1.02 (2 x ATR stop) | 1.02 / 1.26 (3 x ATR stop) | stop 2 x -> 3 x ATR, caps doubled |
| AI Watcher | 0.84-0.97 on M5-M30 | H4 1.25 / 1.56, H1 1.14 / 1.13 | stop 1.2 x -> 3 x ATR, target 2 x -> 6 x ATR, vote mode ON, caps doubled |
| Pro: Silver Bullet | 0.96 / 1.01 | 1.54 / 1.17 | H4 trend filter |
| Pro: Unicorn | 1.16 / 1.08 | 1.42 / 1.22 | H4 trend filter |
| Pro: SMC / QM | 1.12 / 0.96, 1.03 / 0.93 | 1.17 / 1.08, 1.11 / 1.76 | H4 trend filter |
| Pro: Turtle Soup, AMD | lose | still lose | keep OFF |
All modes: stop caps raised because 2026 volatility made the old caps skip or shrink stops (3 x ATR on 30M was $34 late 2026, above $45 in H1 2026).

## 2. Pro tab: all 7 detectors ported line by line (pro_bt.py), stop = structural stop, target 2R, cap $30
| Strategy | H4/H1 filter | Train trades | Train PF | Test trades | Test PF | Test net $/oz |
|---|---|---|---|---|---|---|
| Silver Bullet | none | 172 | 0.96 | 206 | 1.01 | 23.3 |
| Silver Bullet | h1 | 102 | 1.34 | 113 | 1.15 | 152.7 |
| Silver Bullet | h4 | 95 | 1.54 | 133 | 1.17 | 198.6 |
| Unicorn | none | 316 | 1.16 | 365 | 1.08 | 236.8 |
| Unicorn | h1 | 184 | 1.28 | 215 | 1.08 | 145.4 |
| Unicorn | h4 | 179 | 1.42 | 208 | 1.22 | 351.6 |
| Turtle Soup | none | 343 | 1.05 | 441 | 0.8 | -475.8 |
| Turtle Soup | h1 | 161 | 1.19 | 221 | 0.9 | -116.2 |
| Turtle Soup | h4 | 148 | 1.06 | 213 | 0.9 | -112.5 |
| AMD | none | 28 | 1.23 | 14 | 0.28 | -208.4 |
| AMD | h1 | 18 | 1.47 | 4 | 0.0 | -98.9 |
| AMD | h4 | 16 | 2.24 | 6 | 0.27 | -97.1 |
| SMC | none | 413 | 1.12 | 554 | 0.96 | -160.8 |
| SMC | h1 | 258 | 1.2 | 317 | 0.91 | -205.5 |
| SMC | h4 | 256 | 1.17 | 320 | 1.08 | 194.1 |
| Wyckoff | none | 18 | 1.87 | 6 | 2.76 | 100.0 |
| Wyckoff | h1 | 7 | 5.4 | 3 | 9.0 | 107.7 |
| Wyckoff | h4 | 11 | 4.63 | 4 | 9.0 | 156.9 |
| QM | none | 211 | 1.03 | 55 | 0.93 | -53.7 |
| QM | h1 | 102 | 0.94 | 27 | 0.98 | -4.9 |
| QM | h4 | 110 | 1.11 | 28 | 1.76 | 207.5 |

Wyckoff has only 24 trades in 3.9 years (too few to trust). Turtle Soup and AMD lose in the test period with every filter.

## 3. AI Watcher (EA rules ported in ai_bt.py)
Old setting (stop 1.2 x ATR, target 2.0 x ATR):

| tf | vote | inPF | ooPF |
|---|---|---|---|
| M5 | False | 0.92 | 0.91 |
| M5 | True | 0.93 | 0.95 |
| M15 | False | 0.94 | 0.92 |
| M15 | True | 0.94 | 0.96 |
| M30 | False | 0.84 | 0.92 |
| M30 | True | 0.88 | 0.97 |
| H1 | False | 0.86 | 1.09 |
| H1 | True | 1.02 | 1.04 |
| H4 | False | 1.13 | 1.13 |
| H4 | True | 1.07 | 1.11 |

New setting (stop 3 x ATR, target 6 x ATR):

| tf | vote | inN | inPF | ooN | ooPF | ooNet | ooDD |
|---|---|---|---|---|---|---|---|
| M5 | False | 704 | 1.17 | 908 | 1.0 | -32.8 | 1075.3 |
| M5 | True | 791 | 1.11 | 1022 | 1.03 | 309.6 | 964.7 |
| M15 | False | 1166 | 1.02 | 629 | 1.01 | 76.7 | 1288.7 |
| M15 | True | 1329 | 1.08 | 704 | 1.08 | 840.9 | 836.8 |
| M30 | False | 588 | 0.93 | 327 | 1.11 | 827.1 | 1183.3 |
| M30 | True | 663 | 0.94 | 354 | 1.19 | 1443.3 | 1310.7 |
| H1 | False | 249 | 1.07 | 131 | 1.15 | 576.5 | 908.9 |
| H1 | True | 276 | 1.14 | 150 | 1.13 | 597.8 | 917.0 |
| H4 | False | 88 | 1.46 | 45 | 1.99 | 2307.5 | 457.9 |
| H4 | True | 108 | 1.25 | 55 | 1.56 | 1799.6 | 544.5 |

## 4. Sniper MTF (exact rules ported in sniper_bt.py, M5 data)
| adx15 | adx1 | mult | rr | inN | inPF | ooN | ooPF | ooNet |
|---|---|---|---|---|---|---|---|---|
| 22.0 | 18.0 | 2.0 | 3.0 | 147.0 | 1.16 | 198.0 | 1.02 | 48.4 |
| 22.0 | 18.0 | 3.0 | 3.0 | 114.0 | 1.26 | 165.0 | 0.99 | -20.0 |
| 24.0 | 20.0 | 3.0 | 3.0 | 100.0 | 1.1 | 142.0 | 1.12 | 303.8 |
| 18.0 | 15.0 | 3.0 | 3.0 | 142.0 | 1.34 | 198.0 | 1.23 | 799.0 |
| 28.0 | 22.0 | 3.0 | 3.0 | 78.0 | 1.02 | 113.0 | 1.15 | 322.4 |

Row 1 is the old setting (ADX 22/18, stop 2 x ATR). The whole 18/15 region is positive; chosen: ADX 18/15, stop 3 x, 3R.

## 5. Normal strategy (exact rules ported in normal_bt.py, M15 data, pullback-only ON)
| pct | h4 | mult | cap | rr | inN | inPF | ooN | ooPF | ooNet |
|---|---|---|---|---|---|---|---|---|---|
| 65 | False | 2 | 14 | 3.0 | 906 | 0.96 | 776 | 0.97 | -177.7 |
| 65 | False | 3 | 40 | 3.0 | 835 | 1.02 | 607 | 1.01 | 93.3 |
| 65 | True | 2 | 14 | 3.0 | 639 | 1.01 | 553 | 1.04 | 199.9 |
| 65 | True | 3 | 40 | 3.0 | 582 | 1.07 | 430 | 1.08 | 355.1 |
| 80 | False | 2 | 14 | 3.0 | 766 | 1.0 | 651 | 1.0 | 23.9 |
| 80 | False | 3 | 40 | 3.0 | 704 | 1.05 | 511 | 1.02 | 132.6 |
| 80 | True | 2 | 14 | 3.0 | 527 | 1.08 | 449 | 1.06 | 234.7 |
| 80 | True | 3 | 40 | 3.0 | 479 | 1.17 | 348 | 1.14 | 540.5 |

h4=False is the old behaviour. Chosen: H4 filter on, 3 x ATR stop (cap 40), 80 % consensus, 3R.

## 6. Scalping (exact rules ported in scalp_bt.py, 6 of 6 votes, stop 3 x ATR [$6-$24], 3R)
| tf | trend | inN | inPF | ooN | ooPF | ooNet |
|---|---|---|---|---|---|---|
| M1 | none | 119 | 1.28 | 133 | 1.12 | 81.2 |
| M1 | h1 | 89 | 1.22 | 102 | 0.98 | -10.4 |
| M1 | h4 | 76 | 1.1 | 97 | 1.22 | 106.3 |
| M5 | none | 148 | 1.01 | 192 | 1.17 | 372.7 |
| M5 | h1 | 105 | 1.1 | 127 | 1.53 | 721.6 |
| M5 | h4 | 91 | 1.02 | 113 | 1.42 | 523.6 |


## 7. Level Bounce (exact reference rules from tests/levelbounce on your XM data, structural stop, trend filter ON)
Target 2R:

| tf | inN | inPF | ooN | ooPF | ooNet |
|---|---|---|---|---|---|
| both | 886 | 0.96 | 1083 | 0.97 | -137.9 |
| 5 | 744 | 1.0 | 910 | 0.9 | -376.7 |
| 15 | 373 | 1.09 | 391 | 1.1 | 225.3 |

15M with the trend filter at other targets: 1.5R PF 1.06 / 1.07, 2R 1.09 / 1.10, 3R 1.25 / 1.13 (chosen). Fixed $4/$6 exits lost in every setting.

## 8. Breakout and Small Trend (approximate rule copies, grid.py, 3 x ATR stop, 2R, EMA50/200 trend filter)
| s | tf | inN | inPF | ooN | ooPF | ooNet |
|---|---|---|---|---|---|---|
| smalltrend | M15 | 590 | 1.02 | 338 | 1.26 | 1343.4 |
| breakout20 | M15 | 1025 | 0.93 | 563 | 1.16 | 1303.9 |
| smalltrend | M30 | 290 | 1.2 | 178 | 1.25 | 993.6 |
| breakout20 | M30 | 503 | 1.12 | 279 | 1.41 | 2227.5 |
| smalltrend | H1 | 154 | 1.16 | 92 | 1.31 | 874.7 |
| breakout20 | H1 | 251 | 1.15 | 140 | 1.38 | 1397.6 |


## Files
Scripts in tests/xm_backtest: bt.py (simulator), pro_bt.py + run_pro.py + eval_pro.py + pro_filter.py (Pro), ai_bt.py (AI), sniper_bt.py, normal_bt.py, scalp_bt.py, lb_eval.py, grid.py, h4_modes.py, with the CSV results next to them.
