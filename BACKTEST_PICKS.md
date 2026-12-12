# Backtest Picks (app 4.0.0 / Bridge v3.48)

Fresh backtest of every strategy style asked for, on the XM GOLD MT5 exports (M1 Aug-Nov 2026, M5 Jul 2025-Nov 2026, M15/M30/H1/H4
Jan 2023-Nov 2026). Code and raw results: `research/backtest-2026-12/`. Interactive report: the "Gold strategy backtest 2023-2026" artifact.

## Method
- Signal on a closed candle, entry at the next candle's open, one position at a time, stop and target on the bar path
  (if one bar touches both, the stop counts), the file's own spread paid on every trade, $ = per 1 oz = 0.01 lot.
- No peeking: a small grid of settings per style and timeframe, the best one picked on the first 70% of each file
  (by t-statistic, at least 30 trades), then run unchanged on the last 30% (unseen). Only the unseen part is graded.
- Grade A: unseen PF >= 1.2, >= 100 trades, >= 75% of the nearby settings also profitable, PF > 1.1 with $0.30 extra cost,
  picking-period PF >= 1.1, profitable in all but one year. B: PF >= 1.08 and survives the extra cost. C: about break-even. D: loses.
- Checked with random entries (PF 0.87-0.91 = the spread) and a hand-checked trade.

## What the app got (Signals tab, BACKTEST PICKS, each with its own ON/OFF switch, all OFF by default)
| Tag | Pick | Default TF | Versions | Grade |
|---|---|---|---|---|
| 6 | $30-$50 Trend Move (50-bar breakout with EMA50/200, SL $20, TP $40) | 1H | - | A |
| 7 | Higher-Low / Lower-High (swing 3, HH+HL, 3R, break-even +1R ON) | 1H | - | A |
| 8 | Inside-Bar Breakout (EMA50 filter, 2R) | 30M | - | B |
| 0 | Trend EMA cross (SL 2.5 ATR, 3R) | 1H | 50/100, 50/200, 20/50, 9/50, 9/21 | B |
| O | Order Block BSL/SSL (impulse 1.5 ATR, 3R) | 15M | - | C |
| Z | Market Stretch (> 3 ATR from EMA20) | 15M | target EMA20 / halfway | C |
| I | Momentum Thrust (SL 2 ATR, 2.5R) | 30M | RSI 60/40, 10-candle burst | C |
| T | Pullback Scalp | 15M | EMA21 pullback, Bollinger snap-back, EMA9 pullback | C |
| 9 | Candle (EMA50 filter, 2R) | 15M | Engulfing, Pin bar | C |
| U | RSI Fade (RSI 14 < 15 / > 85, TP 1 ATR, SL 2 ATR) | 15M | - | C |
| Y | S/R Scalp (swing 10) | 15M | Bounce, Breakout | D |

Tags I and T are reused (their old strategies, RSI cross and EMA Trend, were removed in 3.2.39).
All picks use the same order path as the simple strategies: Power + MT5 + Auto Trade + the position limit + the 12-month in-app
backtest gate (ON by default: a red pick does not trade) + Max SL + conflict check, the Connect lot, the global Limit Entry switch.
Break-even per pick is done by the EA (bridge v3.48, "beR" in the order), so it works while the phone sleeps.

## Your other test table, re-run on this data (same 70/30 split)
- Trend EMA 50/100 1H: with a 2.5 ATR trailing stop PF 1.05 unseen (not 1.62); with SL 2.5 ATR / TP 3R PF 1.78 but 41 trades -> added (tag 0).
- Momentum ROC zero-cross with trailing stop: PF 0.86-1.04. Donchian high/low breakout 1H trailing: PF 1.39 unseen (the app's Breakout [H] covers it).
- EMA 9/50 and 9/21 crosses with trailing stops: PF 0.87-1.24 -> available as versions of tag 0 with fixed SL/TP.
- High win-rate RSI fades (TP 0.5-1 / SL 2-3 ATR): 64-86% wins but PF 0.66-1.00, except M15 RSI14<15 TP1/SL2: PF 1.62 on 43 trades -> added (tag U).

## Full results (best settings per style x timeframe, unseen 30%)
| Grade        | Family              | Rule                            | TF   |   Trades |   Win % |   PF |    Net $ |   Max DD $ |   PF +$0.30 |   Nearby settings won % |
|:-------------|:--------------------|:--------------------------------|:-----|---------:|--------:|-----:|---------:|-----------:|------------:|------------------------:|
| A  Strong    | $30-$50 move        | Trend breakout, fixed $ target  | 4h   |      123 |   56.1  | 1.67 |  1096    |     248.8  |        1.64 |                  100    |
| A  Strong    | $30-$50 move        | Trend breakout, fixed $ target  | 1h   |      204 |   44.61 | 1.57 |  1318.78 |     166.9  |        1.53 |                  100    |
| A  Strong    | $30-$50 move        | Trend breakout, fixed $ target  | 15m  |      380 |   43.95 | 1.27 |  1775.8  |     355.24 |        1.25 |                  100    |
| A  Strong    | High-Low / Low-High | Higher-low buy, lower-high sell | 1h   |      215 |   32.09 | 1.27 |  1285.28 |     894.73 |        1.26 |                   95.83 |
| A  Strong    | $30-$50 move        | Trend breakout, fixed $ target  | 30m  |      331 |   32.33 | 1.24 |   815.68 |     234.96 |        1.2  |                  100    |
| B  Promising | Order block         | Buy-side / sell-side OB retest  | 30m  |       86 |   31.4  | 1.18 |   253.39 |     386.9  |        1.16 |                   58.33 |
| B  Promising | Candle              | Inside-bar breakout             | 30m  |      548 |   33.58 | 1.13 |   639.51 |     646.85 |        1.1  |                  100    |
| B  Promising | EMA9                | Close crosses EMA9 + trail      | 15m  |     1558 |   30.49 | 1.12 |  1422.31 |     843.59 |        1.07 |                   50    |
| B  Promising | High-Low / Low-High | Higher-low buy, lower-high sell | 15m  |      905 |   24.97 | 1.09 |   968.99 |     706.4  |        1.07 |                   79.17 |
| C  Coin-flip | Stretch             | Stretched from EMA20, snap back | 15m  |      113 |   41.59 | 1.31 |   366.81 |     235.43 |        1.28 |                   75    |
| C  Coin-flip | Order block         | Buy-side / sell-side OB retest  | 15m  |      171 |   28.65 | 1.25 |   493.5  |     428.8  |        1.22 |                   66.67 |
| C  Coin-flip | Momentum            | RSI 60/40 thrust                | 30m  |      380 |   35.53 | 1.13 |  1017.04 |    1072.25 |        1.11 |                   33.33 |
| C  Coin-flip | Momentum            | RSI 60/40 thrust                | 15m  |      798 |   31.2  | 1.11 |  1316.03 |     601.67 |        1.09 |                   33.33 |
| C  Coin-flip | Candle              | Engulfing                       | 15m  |     1419 |   36.65 | 1.11 |  1083.15 |     598.19 |        1.06 |                   66.67 |
| C  Coin-flip | Momentum            | 10-bar burst > 2 ATR            | 5m   |      933 |   34.08 | 1.11 |   684.35 |     412.04 |        1.06 |                   11.11 |
| C  Coin-flip | EMA9                | Close crosses EMA9 + trail      | 1h   |      424 |   28.3  | 1.1  |   691.38 |     795.06 |        1.08 |                   33.33 |
| C  Coin-flip | EMA9                | Pullback to EMA9 in trend       | 1h   |      406 |   37.44 | 1.08 |   700.73 |     602.29 |        1.07 |                   33.33 |
| C  Coin-flip | High-Low / Low-High | Higher-low buy, lower-high sell | 5m   |      450 |   26.89 | 1.05 |   201.79 |     427.86 |        1.02 |                    8.33 |
| C  Coin-flip | EMA9                | Pullback to EMA9 in trend       | 15m  |     1547 |   35.49 | 1.05 |   844.91 |     736.56 |        1.02 |                   22.22 |
| C  Coin-flip | Scalping            | EMA21 pullback scalp            | 15m  |     1433 |   53.59 | 1.05 |   513.45 |     811.63 |        1.01 |                   41.67 |
| C  Coin-flip | Momentum            | 10-bar burst > 2 ATR            | 1h   |      241 |   31.95 | 1.04 |   337.75 |    1206.76 |        1.03 |                  100    |
| C  Coin-flip | Momentum            | 10-bar burst > 2 ATR            | 15m  |      944 |   30.93 | 1.03 |   492.48 |     925.49 |        1.01 |                   11.11 |
| C  Coin-flip | EMA9                | Close crosses EMA9 + trail      | 30m  |     1208 |   33.61 | 1.03 |   282.13 |    1159.45 |        0.99 |                   83.33 |
| C  Coin-flip | EMA9                | Pullback to EMA9 in trend       | 30m  |      808 |   33.66 | 1.02 |   263.22 |    1565.75 |        1    |                   55.56 |
| C  Coin-flip | Momentum            | RSI 60/40 thrust                | 5m   |      835 |   32.46 | 1.02 |    86.64 |     293.99 |        0.96 |                   11.11 |
| C  Coin-flip | Momentum            | 10-bar burst > 2 ATR            | 30m  |      933 |   41.16 | 0.99 |   -75.63 |    1136.89 |        0.97 |                   55.56 |
| C  Coin-flip | Candle              | Pin bar                         | 30m  |      755 |   34.83 | 0.98 |   -97.35 |     881.68 |        0.95 |                   16.67 |
| D  Loses     | Stretch             | Stretched from EMA20, snap back | 1h   |       27 |   29.63 | 0.97 |   -13.78 |     176.34 |        0.96 |                   58.33 |
| D  Loses     | Gambling S/R scalp  | Support/resistance breakout     | 15m  |      994 |   33.5  | 0.97 |  -211.15 |     459.35 |        0.93 |                    0    |
| D  Loses     | Candle              | Engulfing                       | 30m  |      713 |   34.36 | 0.96 |  -276.56 |     713.03 |        0.93 |                    0    |
| D  Loses     | Small trend         | EMA cross + ATR trailing stop   | 5m   |     1366 |   31.99 | 0.96 |  -256    |     539.74 |        0.89 |                   22.22 |
| D  Loses     | Candle              | Inside-bar breakout             | 5m   |     1160 |   40.6  | 0.95 |  -154.74 |     451.11 |        0.86 |                    0    |
| D  Loses     | EMA9                | Pullback to EMA9 in trend       | 5m   |     1684 |   34.8  | 0.95 |  -421.51 |     732.64 |        0.89 |                    0    |
| D  Loses     | Order block         | Buy-side / sell-side OB retest  | 5m   |      185 |   36.76 | 0.95 |   -53.94 |     327.05 |        0.9  |                   16.67 |
| D  Loses     | Gambling S/R scalp  | Support/resistance bounce       | 15m  |     1134 |   32.8  | 0.94 |  -355.97 |     437.49 |        0.9  |                    0    |
| D  Loses     | High-Low / Low-High | Higher-low buy, lower-high sell | 30m  |      261 |   28.35 | 0.94 |  -315.48 |    1217.76 |        0.93 |                   83.33 |
| D  Loses     | Candle              | Pin bar                         | 15m  |     1496 |   34.16 | 0.94 |  -516.94 |     723.39 |        0.89 |                    0    |
| D  Loses     | Order block         | Buy-side / sell-side OB retest  | 1h   |       76 |   28.95 | 0.93 |   -99.47 |     536.04 |        0.92 |                   33.33 |
| D  Loses     | Scalping            | EMA21 pullback scalp            | 30m  |      822 |   40.88 | 0.93 |  -499.53 |     692.09 |        0.9  |                    0    |
| D  Loses     | EMA9                | Close crosses EMA9 + trail      | 5m   |     1625 |   30.71 | 0.92 |  -484.52 |     817.84 |        0.86 |                    0    |
| D  Loses     | Momentum            | RSI 60/40 thrust                | 1h   |      378 |   48.15 | 0.92 |  -495.77 |     863.28 |        0.9  |                   11.11 |
| D  Loses     | Stretch             | Stretched from EMA20, snap back | 5m   |      213 |   55.4  | 0.92 |   -82.38 |     200.18 |        0.87 |                    0    |
| D  Loses     | Scalping            | EMA21 pullback scalp            | 5m   |     1490 |   51.41 | 0.92 |  -447.92 |     682.48 |        0.84 |                    0    |
| D  Loses     | Small trend         | EMA cross + ATR trailing stop   | 15m  |      533 |   30.96 | 0.91 |  -501.14 |     940.71 |        0.89 |                    0    |
| D  Loses     | Candle              | Engulfing                       | 5m   |     1455 |   34.98 | 0.91 |  -476.06 |     677.46 |        0.83 |                    0    |
| D  Loses     | Scalping            | Bollinger snap-back scalp       | 5m   |      461 |   32.97 | 0.88 |  -152.59 |     258.82 |        0.79 |                    0    |
| D  Loses     | Candle              | Inside-bar breakout             | 15m  |     1117 |   31.96 | 0.87 | -1050.41 |    1632.82 |        0.84 |                    0    |
| D  Loses     | Gambling S/R scalp  | Support/resistance breakout     | 1m   |     1052 |   36.5  | 0.83 |  -286.59 |     307.81 |        0.69 |                    0    |
| D  Loses     | Gambling S/R scalp  | Support/resistance bounce       | 5m   |     1240 |   33.79 | 0.83 |  -615.9  |     645.45 |        0.74 |                    0    |
| D  Loses     | Scalping            | Bollinger snap-back scalp       | 15m  |      553 |   43.76 | 0.82 | -1006.76 |    1245.35 |        0.8  |                    0    |
| D  Loses     | Gambling S/R scalp  | Support/resistance breakout     | 5m   |     1123 |   39.54 | 0.82 |  -655.55 |     741.04 |        0.74 |                    0    |
| D  Loses     | Candle              | Pin bar                         | 1m   |     1817 |   36.65 | 0.8  |  -513.75 |     533.79 |        0.64 |                    0    |
| D  Loses     | Candle              | Inside-bar breakout             | 1m   |     1173 |   35.04 | 0.78 |  -433.37 |     433.37 |        0.64 |                    0    |
| D  Loses     | Scalping            | EMA21 pullback scalp            | 1m   |     1383 |   50.69 | 0.76 |  -589.05 |     622.23 |        0.63 |                    0    |
| D  Loses     | Candle              | Pin bar                         | 5m   |     1602 |   30.65 | 0.74 | -1207.11 |    1271.8  |        0.66 |                    0    |
| D  Loses     | Small trend         | EMA cross + ATR trailing stop   | 1h   |      141 |   29.79 | 0.74 |  -596.77 |     994.7  |        0.72 |                   44.44 |
| D  Loses     | Scalping            | Bollinger snap-back scalp       | 30m  |      265 |   32.83 | 0.73 |  -823.98 |    1005    |        0.72 |                    0    |
| D  Loses     | Candle              | Engulfing                       | 1m   |     1394 |   33.79 | 0.72 |  -719.46 |     759.49 |        0.6  |                    0    |
| D  Loses     | Gambling S/R scalp  | Support/resistance bounce       | 1m   |     1813 |   34.97 | 0.72 |  -721.61 |     743.72 |        0.57 |                    0    |
| D  Loses     | Stretch             | Stretched from EMA20, snap back | 30m  |       14 |   21.43 | 0.72 |   -56.87 |     105.06 |        0.7  |                   62.5  |
| D  Loses     | Small trend         | EMA cross + ATR trailing stop   | 30m  |      405 |   28.89 | 0.71 | -1090.72 |    1272.09 |        0.68 |                   55.56 |
| D  Loses     | Scalping            | Bollinger snap-back scalp       | 1m   |      387 |   45.48 | 0.7  |  -233.58 |     245.3  |        0.58 |                    0    |
