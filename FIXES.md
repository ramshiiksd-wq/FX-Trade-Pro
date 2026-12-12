# XAU Gold Pro – minimal fixes (original app + original bridge)

Drop-in: same app name, bundle IDs (com.rtech.xaugoldpro / .widget), project/target names, file names,
EA file name `XAUGoldPro_Bridge_v3.mq5`, `#property` lines, input names/order/defaults (your original topic and
secret unchanged), magic number 420160, and the same JSON / HMAC message format. Strategy parameters unchanged.
Line numbers: "orig" = original file, "new" = fixed file. Full diffs: `XAU-Gold-Pro-main.diff`, `XAUGoldPro_Bridge_v3.diff`.

## App – Sources/XAUGoldProApp.swift (the only app file changed)

| # | Where | What was wrong | What changed |
|---|---|---|---|
| 1 | orig 84 / 2463-2468 -> new 76-85, 2550-2575 | Background task handler registered in `.onAppear` (after launch finished; iOS throws and the app crashes, and a second `onAppear` registers twice). The handler did no work. | Registered once in `App.init()`; the engine is a single shared instance so background tasks can reach it. Next refresh is scheduled at launch, on going to background and after each run. The already-permitted `com.rtech.xaugoldpro.stream` id is used as a `BGProcessingTask`. |
| 2 | new 2578-2622 | (new handler) | Background wake-up does a full signal check: live price -> trend refresh -> fresh real history -> the normal evaluation (same rules) -> alert + `autoExecute` through your existing webhook. Restarts the audio keep-alive and the 1.5 s poller, updates the Live Activity, completes the task exactly once, handles expiry. |
| 3 | orig 1036-1064 -> new 1100-1103 | 1.5 s timer started a new Task every tick even if the previous one (Yahoo fetches up to 10 s) was still running -> overlapping fetches, out-of-order prices, double history loads/evaluations. | One poll cycle at a time (`isPollTickRunning`), run on the main actor. |
| 4 | orig 1117 -> new 1177-1179 | LIVE badge was set once and never cleared: showed LIVE with a dead feed. | After 4 failed polls in a row (both sources) it shows SYNCING again. |
| 5 | orig 519-525, 271 -> new 533-551, 639-671, 285 | Webhook mode said "Connected via Webhook" without any check that the EA is running. | Sends the EA's existing `CONNECT` command and waits ~15 s for its `CONNECTED` reply on your same topic: "EA confirmed (DEMO/REAL)" or "EA NOT responding". Still lets you trade (behaviour unchanged), only the status is now truthful. |
| 6 | orig 2152 -> new 2236-2240 | Breakeven tracking ran in MetaApi mode too, but breakeven is only sent to the EA in webhook mode. The app then treated a pull-back to entry as "closed at breakeven" while the real position was still open -> a second, overlapping trade could be opened. | Breakeven tracking only in webhook/EA mode (where the EA really moves the SL). |
| 7 | orig 1184-1206 / 1152-1172 -> new 1263-1275, 1222-1232 | After the app was suspended, the next tick appended one new candle after a gap; indicators then ran on gappy candles until a manual refresh (only on foreground). | If bars are missing, signals pause and real history is reloaded automatically (max once per 5 min); same for the 1M scalp candles. |

## Bridge – XAUGoldPro_Bridge_v3.mq5 (original name from its header)

| # | Where | What was wrong | What changed |
|---|---|---|---|
| 8 | orig 326-354 -> new 326-380 (`FixLevelsFromFill`) | If the broker rejected inline SL/TP, the order was re-sent **without** SL/TP and then one modify was tried. If that modify failed (or the position was not found yet), the position stayed open with **no stop loss**. | Retries the position lookup (4 x 250 ms) and the modify (3 x 500 ms). If it still has no SL, the position is closed and an ack is posted; if even the close fails it prints a loud "CLOSE MANUALLY" message. Positions that already have the inline SL are never closed. |

Checked and NOT changed (no bug found): HMAC canonical strings app <-> EA (identical), signal/SL/TP math of
Normal, Bounce and Scalp, freshness/cooldown rules, lot/min-lot checks, account-type check, 60 s max age.

## Background detection – honest limits
* With "24/7 keep-alive" ON (original silent-audio method, kept as is) the app keeps polling while minimized,
  until iOS stops the audio (phone call, other audio app, Low Power Mode, memory pressure, force-quit).
* After that, iOS background refresh wakes the app when **iOS** decides (often 15-60 min apart, less if the app is
  rarely used, never after force-quit). A signal is only sent if that wake-up lands within the app's own
  freshness window (60-180 s after a candle close), so background refresh alone will miss most signals.
* For guaranteed coverage use the optional `server-signals/` add-on (same topic, secret and format).
  If it sends orders, turn Auto Trade OFF in the app so only one side sends.
* Test background tasks in Xcode: pause the app, then in the debugger:
  `e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"com.rtech.xaugoldpro.signalcheck"]`

## Backtest before/after (only fix #6 changes trade results)
Real XAUUSD M1 2025-01-01 -> 2026-11-13, 70/30 split, $0.55 spread, app Normal 10-vote engine on 15M, MetaApi mode, TP1:

| | trades (OOS) | win rate | profit factor | net $ OOS (per 0.01 lot = 1 oz) | max DD $ |
|---|---|---|---|---|---|
| Before (false breakeven close -> overlaps) | 845 | 39.6% | 0.94 | -407.6 | 771.6 |
| After fix | 709 | 40.5% | 0.96 | -236.8 | 630.2 |

Less bad, but still negative: the strategy itself is not profitable at this spread (same conclusion as before).
Webhook/EA mode and the EA's own trades are unchanged by this fix.

## Build / install
* App: same as before (XcodeGen `project.yml` / the existing GitHub workflow). Swift syntax checked on Linux
  (`swiftc -parse`, both Swift files) plus a compiled test of the new background-task and EA-reply code; a full
  iOS build needs Xcode on a Mac.
* EA: copy `XAUGoldPro_Bridge_v3.mq5` to `MQL5/Experts`, compile in MetaEditor (expect 0 errors/0 warnings),
  re-attach. Inputs/defaults are unchanged.

## Optional safety items still recommended (not added, by request)
* Rotate the ntfy topic and secret (ntfy.sh topics are public; anyone who knows the topic can read your orders) or use an ntfy access token / self-hosted ntfy.
* Daily loss limit and max consecutive-loss stop in the EA; persist processed message ids across EA restarts.
* Require a signature on remote CLOSE (only matters if you turn `InpAllowRemoteClose` on).
* Per-trade confirmation for REAL; store MT5 password/token in the Keychain instead of app settings.
* Persist the app's "open auto-trade" across app restarts (today a restart forgets it, so a new trade can overlap).

## Update: any broker gold symbol
- Bridge `ResolveSymbol`: if the EA is attached to a gold chart (name contains GOLD or XAU, e.g. `GOLD24-7`), orders go to that chart's symbol. Otherwise it behaves as before.

## New: XM GOLD24-7 live chart in the app (works on weekends)
When **MT5 SYMBOL = GOLD24-7** (Connect tab), the Chart tab shows a native candlestick chart (Swift Charts,
1M bars) drawn from XM GOLD24-7 prices sent by the bridge, labelled "XM GOLD24-7 · live from MT5", with a
"waiting for MT5 bridge…" placeholder if no price arrived in the last 60 s. The Market tab price and BID/ASK show
the streamed GOLD24-7 prices too. Every other symbol keeps the TradingView chart exactly as before.
**Signals are unchanged**: the signal engine still uses the Swissquote/Yahoo feed (no weekend signals from this).

How it flows (same ntfy topic, nothing renamed):
1. While the app is open with GOLD24-7 selected it posts `{"action":"STREAM","source":"APP","symbol":"GOLD24-7","ts":..}`
   to the topic every 4 min (unsigned, like `CONNECT`; it can only start the chart stream, never a trade).
2. The bridge streams for 5 min after the last request:
   * `{"source":"MT5","type":"PRICE","symbol":"GOLD24-7","bid":..,"ask":..,"t":<GMT unix>}` every `InpStreamSeconds` (10 s)
   * `{"source":"MT5","type":"BARS","symbol":"GOLD24-7","tf":60,"t0":<GMT unix>,"bid":..,"ask":..,"t":..,"b":[[minute offset,o,h,l,c],...]}`
     with the last 90 closed M1 bars, on start and every 60 s (kept under ntfy's 4096-byte limit).
   * Sent with `Priority: min` and `Firebase: no` so they never pop up as phone notifications. Not signed (display
     data only, same as the existing acks; the app does not verify acks).
3. The app reads the topic every 6 s (`/json?poll=1&since=<last id>`) only while it is in the foreground.
   The bridge ignores its own PRICE/BARS (`"source":"MT5"`), and the order/breakeven flow is untouched.

Rate and ntfy.sh limits (public server, per IP): 250 messages/day and 1 request per 5 s (burst 60). The bridge's
order polling every 5 s already uses that request rate, so on ntfy.sh the bridge protects it: it only streams while
its request-bucket estimate has headroom (>= 20) and at most `InpStreamDailyMax` = 200 messages/day. In practice on
free ntfy.sh: about 5 minutes of live chart after opening the app, then slow updates, and roughly 25-30 minutes per day
in total. On a 429 it pauses the stream 10 min. For a smoother chart: set `InpPollSeconds` = 10 (orders still well
inside the 60 s max age), or for a continuous chart run your own ntfy server and put its topic in the bridge input
`InpStreamUrl` and in the app field "GOLD24-7 chart topic URL" (shown only for GOLD24-7), then `InpStreamDailyMax` = 0.
The app's STREAM request also counts against the phone's 250/day (1 per 4 min while the app is open).

Changes: bridge new inputs `InpStreamPrices`, `InpStreamSymbol`, `InpStreamSeconds`, `InpStreamDailyMax`,
`InpStreamUrl` (added after the existing inputs, existing ones unchanged), `STREAM` command, `StreamTick()` after each
poll, `StreamBarsJson()`, `StreamPost()`. App: `import Charts`, `BridgeStream` parser/merge, `pollBridgeStreamIfDue()`
in the existing 1.5 s poll cycle, `BridgeGoldChartView`, display price/bid/ask, optional stream URL field.
Needs MT5 running on the PC with the bridge attached, `GOLD24-7` in Market Watch (or the EA on a GOLD24-7 chart),
and the ntfy URL already allowed for WebRequest. Expect 5-15 s delay (bridge timer + ntfy + app poll).

## New: Master POWER button (complete ON / OFF)
- Where: big round power button at the top of the **Connect** tab, plus a small power icon next to the LIVE badge
  in the **Market** tab header. Green = ON, gray/red = OFF. Saved in `master_power_on` (default ON), so a launch
  with power OFF starts nothing.
- OFF stops, for **every account (DEMO, REAL, DEMO+REAL) and both modes (Webhook/EA and MetaApi)**: the 1.5 s
  price/signal poller, signal alerts and notifications, Auto Trade (switched off), every order and bridge command
  (orders, 1-tap test orders, breakeven, CONNECT, GOLD24-7 STREAM, MetaApi sign-in/sync), the 24/7 silent-audio
  keep-alive, background refresh (pending requests cancelled, handler exits without rescheduling), the Live Activity
  and the TradingView chart. Start Trade / Test Order / Sign In / Send Setup Alert buttons are disabled with a
  "Power is OFF" hint. The block is in the engine (`executeMT5Trade`, `sendBreakevenToEA`, `autoExecute`, ...),
  not only in the buttons, so no code path can send while OFF.
- **Open trades on MT5 are not closed or modified** (their own SL/TP on the broker side still apply).
- ON restarts prices, signals, keep-alive (if 24/7 is on), background refresh and the Live Activity (if it was
  showing). **Auto Trade stays OFF (Manual Mode)** until you tap Start Trade, so it never starts trading by surprise.
- App file only; the bridge is unchanged (the app simply stops sending).

## New: the selected symbol drives everything (GOLD24-7 signals, market-closed pause)
**GOLD24-7 selected** (Connect tab symbol; with DEMO+REAL: when either account uses GOLD24-7)
- Every live price comes from the MT5 bridge, not the spot feed: Market card (title "XM GOLD24-7", LIVE badge only
  while bridge data is < 3 min old, otherwise "WAITING FOR MT5"), Chart tab, signal entry/SL/TP, notifications and
  the Live Activity. The spot feed, Yahoo history and the spot "Adj" offset are not used.
- Signals are computed from GOLD24-7 bars with the same rules as before: 1H trend (EMA 50/200) from H1 bars,
  30M confirm from M30 bars, entry timeframe (5M / 15M / 30M) from that timeframe's bars. Bounce mode works too.
  Entry, SL and TP are GOLD24-7 prices (entry = GOLD24-7 mid), so the bridge's 5-USD entry check passes.
- Chart tab: the 5M / 15M / 30M buttons now show real GOLD24-7 candles of that timeframe (last 80 bars + the forming
  bar from the live bid). Y axis = normal autoscale on the shown bars' high/low.
- No signals and no auto trade while GOLD24-7 data is missing or older than 3 min: "Waiting for GOLD24-7 data from
  MT5 bridge". Scalping (1M entries) is not available on GOLD24-7 (it would need a message every minute) and shows
  a note instead.
- Auto trade sends GOLD24-7 signals only to accounts whose symbol is GOLD24-7, and spot signals only to the others.

**GOLD / GOLDmicro (or any other symbol) selected**: everything is exactly as before (TradingView OANDA:XAUUSD chart,
spot feed, Yahoo history), plus a **market-closed pause**: Fri 17:00 to Sun 18:00 New York time and the daily
17:00-18:00 New York break (= Fri 22:00 to Sun 23:00 UTC in winter, Mon 03:00 Dubai), or when the spot price has not
moved for 10 minutes (holiday / frozen feed). Then the badge shows "MARKET CLOSED" (grey), the signal card shows
"No signals · market closed", pending signals are cleared and auto trade sends nothing.

**Switching symbol** clears the old feed's prices, candles, trend, votes and pending signal, then loads the new one.
Master power OFF still stops everything.

### How the GOLD24-7 bars get to the app (bridge: new `SIGFEED` / `TFB`)
- App -> bridge: `{"action":"SIGFEED","source":"APP","symbol":"GOLD24-7","tf":15,"full":0|1,"ts":..}` (unsigned and
  harmless, like CONNECT/STREAM). Foreground: the existing STREAM request (every 4 min) now carries `tf`/`full` and
  also renews it. Background: SIGFEED every 50 min. The bridge keeps sending for 70 min after the last request.
- Bridge -> app, `TFB` message (`Priority: min`, `Firebase: no`):
  `{"source":"MT5","type":"TFB","symbol":..,"full":0|1,"cad":min,"bid":..,"ask":..,"t":<GMT>,"s":[{"tf":min,"t0":<GMT>,"p0":cents,"u":1,"q":[d,h,l,c,...],"g":[index,steps,...]}]}`
  q per closed bar, in cents: open - previous close, high - open, open - low, close - open; `g` lists time gaps.
  * Full history: 4 messages (M5, M15, M30, H1, 230 closed bars each, shrunk to >= 205 bars or 10-cent units if
    needed to stay under 3900 bytes). Only when the app asks (missing bars / gap / tf data older than 75 min),
    at most once per 10 min and 12 times per day.
  * Update: 1 message (~0.5 KB) a few seconds after each candle close, with the last bars of all 4 timeframes
    (overlapping the previous update so the app can detect a gap).
- The app reads the topic every 6 s in the foreground and every 15 s in the background (only while iOS keeps the
  app running, i.e. 24/7 mode). Cold start reads the last 12 h from ntfy's cache, so a recent history is reused.
- While the signal feed runs, the 1M `BARS` chart messages are no longer sent (the chart uses the TF bars);
  the 10 s `PRICE` messages still come while the app is open.

### ntfy.sh free limits and the trade-offs (250 messages/day per IP, 4096 bytes/message, 1 request / 5 s)
- Update cadence adapts to the bridge's daily budget (`InpStreamDailyMax` = 200, resets 00:00 UTC = 04:00 Dubai):
  the entry timeframe if it fits, else 15, 30 or 60 min. 15M and 30M entries normally get every candle (96 / 48
  messages per day); a 5M entry usually gets every 3rd candle (signals can only fire on those).
- The live chart price (`PRICE`) only uses what is left after reserving the signal feed's share for the rest of the
  UTC day: every `InpStreamSeconds` while plenty is left, then every 30 s, then every 60 s, then none. When it runs
  out, the price on screen goes to "waiting" between candle updates (signals still work at each candle close).
- Signals are evaluated once per closed bar (not tick by tick), with the existing freshness rule (max 60 s or 20%
  of the candle late). Expect 5-30 s delay after a candle closes.
- For a continuous feed without these limits: own ntfy server in `InpStreamUrl` + app "GOLD24-7 chart topic URL",
  and `InpStreamDailyMax` = 0.
- The phone's own requests (STREAM every 4 min in the foreground, SIGFEED every 50 min) count against the phone's
  250/day, which orders also use.

### Bridge changes (XAUGoldPro_Bridge_v3.mq5, same name/inputs, new inputs added at the end)
- New inputs: `InpSignalFeed` = true, `InpSignalBars` = 230.
- New: `SIGFEED` command (and `tf` on STREAM), `SigTick()` after each poll, `SigBuildFull()`, `SigUpdateJson()`,
  `SigSeriesJson()`, `SigCadenceMinutes()`, `SigReserve()`, `StreamDayReset()`. Start-up log now ends with
  "| GOLD24-7 signal feed: ON".
- `StreamTick()`: no M1 BARS while the signal feed runs; live price slows down to keep the signal feed's budget.
- Order / breakeven / signature logic unchanged.
- Old bridge + new app: trading works; GOLD24-7 shows the 1M chart only and signals stay on "Waiting for GOLD24-7 data".

## Update: live GOLD24-7 candle + price line, BID as the displayed price
- Chart tab (GOLD24-7): every PRICE message now moves the forming candle of the selected timeframe (close/high/low
  from the BID). When the time crosses the candle boundary a new forming candle starts; the finished one stays on the
  chart until the bridge's real bar replaces it (no gap between bridge updates). The forming candle is never placed
  before the bar after the last closed one (handles a PC clock a little behind the broker).
- Dashed yellow current-BID line with the price label on the right side of the chart, like MT5.
- Market card big price and the Live Activity show the GOLD24-7 **BID** (same as MT5); the BID / ASK line stays.
  Signals and the order entry (GOLD24-7 mid, used by the bridge's 5-USD check) are unchanged.
- App only; the bridge is unchanged.

## Update: BID as the displayed price for GOLD / GOLDmicro too
- Spot feed (GOLD, GOLDmicro, other symbols): the Market card big price and the Live Activity price now show the
  feed's BID (including the +/- Adj offset, same value as the BID line), falling back to the mid price if the feed has
  no bid. The BID / ASK line, the TradingView chart, signals and order entry (mid price) are unchanged. App only.

## New: open position drawn on the chart + zoom / scroll on the GOLD24-7 chart
- **GOLD24-7 (native chart):** when a trade is open the chart shows it like TradingView's position tool: entry line,
  red shaded zone entry -> SL, green shaded zone entry -> TP (TP1 and TP2 lines if they differ), each with a price tag
  on the right. SL is the active SL (at entry after breakeven moved, so the red zone disappears). The zones start at
  the trade's open time. Cleared automatically when the app's trade tracking sees TP / SL / max age.
  Which trade: the app's open auto trade; in MetaApi mode, otherwise the first open MT5 position of the feed's symbol.
  One-tap test orders and trades opened by hand in MT5 (webhook mode) are not known to the app, so they are not drawn.
- **GOLD24-7 chart gestures:** drag = scroll back through all received bars (up to 300), pinch = zoom (15 to 300
  candles), double-tap = back to the latest candle at the default zoom. While on the latest candles the chart follows
  new candles; after you drag back it stays where you are. The price axis autoscales to the visible candles (plus the
  BID and the position levels). The Chart tab has no outer ScrollView, so there is nothing for the chart to fight with.
- **GOLD / GOLDmicro (TradingView, unchanged):** the free TradingView embed has no way to draw on its chart from the
  app (drawing/position tools from code need TradingView's licensed Charting Library, and the embed's price scale
  can't be read, so an aligned overlay isn't possible). Instead a compact strip above the TradingView chart shows the
  open position: BUY/SELL, Entry, SL (or "SL (BE)"), TP / TP2 and the live P/L in USD per unit. TradingView's own
  chart, gestures and settings are not changed.
- App only; the bridge is unchanged.

## New: Normal, Scalping and Bounce run at the same time (one trade slot each)
- Normal always runs. Turning on **Scalping** and/or **Bounce** adds them alongside it (no more "pauses the other").
  Each strategy has its own signal lock, cooldown, anti-spam gate and trade slot, so a Scalp or Bounce trade can open
  while a Normal trade is open (at most one open trade per strategy, per account).
- Orders from different strategies are spaced 5 s apart so the bridge does not drop the second one.
- The Signals tab lists the rules of every active strategy; the chart draws every open position (labels N / S / B),
  and the TradingView levels strip shows one row per open position.
- The old "Also take bounce trades in normal mode" switch is gone (Bounce simply runs with Normal when ON).

## Breakeven: fixed USD profit, per strategy
- New setting under the Breakeven toggle: "Move SL to entry after $X profit" (default 2.00, step 0.50, new key
  `be_trigger_usd`). It replaces the old "% of the way to TP" trigger and is checked per trade, for each strategy
  separately. The bridge's +20-point buffer (`InpBreakevenBufferPts`) is unchanged.
- Each order now carries the strategy tag; the bridge writes it into the MT5 order comment (`XAUGoldPro-N`,
  `XAUGoldPro-S`, `XAUGoldPro-B`) and a BREAKEVEN message only moves positions with the same tag. If the broker has
  changed/stripped the comment, it falls back to same-side positions that are not tagged for another strategy.

## Scalping on GOLD24-7
- Scalping now works when GOLD24-7 is selected, built from the bridge's bars: 15M trend (EMA 50/200) + 5M confirm
  (EMA 20/50) + **5M entry** (EMA 9/21, RSI, MACD, 3-bar breakout), same SL/TP rules as before. GOLD / GOLDmicro keep
  the 1M entry from the spot feed. GOLD24-7 scalp trades go only to GOLD24-7 accounts (same routing as all signals).
- Why 5M and not 1M: 1M bars need a message every minute (1,440 a day), far above ntfy.sh's free 250/day (the bridge
  keeps 200). M5 bars are already in every signal-feed update, so nothing new has to be sent.
- While Scalping is ON the app asks the bridge for 5-minute updates. On free ntfy.sh the bridge's budget check still
  picks 15-minute updates for most of the day, so GOLD24-7 scalps are checked on the 5M bar that closes at each
  update (about 4 checks an hour instead of 12). With your own ntfy server (`InpStreamDailyMax` = 0) it updates every
  5 minutes. A scalp only fires on a fresh bar (at most ~1 min old), so no stale entries.

## Bridge changes in this update (recompile + re-attach needed)
- Order comment `XAUGoldPro-<tag>` and tag-matched BREAKEVEN (`CleanTag`, `OrderCommentForTag`, `PositionTag`).
- No new inputs; names, magic number, webhook URL/secret and the signature are unchanged. Old app + new bridge and
  new app + old bridge both still trade (old bridge: BE moves every same-side position, as before).

## New: "Run with Normal strategy" switch (Scalping / Bounce with or without Normal)
- New switch under the Scalping and Bounce toggles, new key `run_with_normal`, default **ON** (= previous behaviour).
- ON: Normal always runs, plus Scalping and/or Bounce when they are ON (each with its own trade).
- OFF: while Scalping and/or Bounce is ON, Normal is paused: no Normal signals and no Normal trades, and its pending
  signal is cleared. Only Scalping and/or Bounce trade (both can still run together). With both OFF, Normal runs anyway.
- Already open Normal trades are still tracked (breakeven, TP / SL) when Normal is paused.
- Signals tab shows "Active now: Normal + Scalping + Bounce" (whatever is running). The rules header counts only the
  active strategies. With Normal paused, the signal card shows the Scalp / Bounce signal, or "WAITING · ... only".
- App only; the bridge is unchanged (same as upload8).

## Fix: rules list and "RULES ON" header while market closed / Normal paused
- The Signals tab always lists every Normal rule (plus the Scalp / Bounce rules when those are ON) with its on/off
  switch, also when the market is closed, GOLD24-7 data is missing, power is off or Normal is paused. Without a live
  vote the rule shows `CLOSED`, `WAIT`, `OFF` (power off) or `PAUSED` instead of disappearing; switched-off rules show `OFF`.
- Header shows enabled Normal rules out of 10 (e.g. "10/10 RULES ON"), independent of live votes (was "10/0").
- Display only: placeholders are never counted as votes and never trigger signals or trades; signal logic unchanged.
- App only; the bridge is unchanged.

## New: LAYERS mode (separate switch, default OFF)
- New "LAYERS ON / OFF" switch in the Trading Mode section (keys `layers_mode_enabled` = OFF, `layers_count` = 3,
  `layers_lot` = 0.10). Settings: "Layers per signal" 1-10 and "Lot per layer" (fixed, steps of 0.01, never
  increased automatically - no compounding anywhere). Summary line: "Layers: N × lot = total lot per account".
- "Orders at the same time" (1-10) and optional **Lot increase** (default OFF; keys `layers_lot_increase`,
  `layers_lot_step` = 0.01 (0.01-1.00), `layers_max_lot` = 1.00): each next order = previous lot + step, capped at
  "Max lot per order" (and the bridge's `InpMaxLot` / symbol max). OFF = same fixed lot for all orders. Never based on
  balance. Preview line "Orders: 0.10, 0.11, 0.12 = total 0.33 lot" and a "Total lot" line.
- Entries come from the **Normal** signal with the same SL / TP. When it fires, every selected account gets N market
  orders (same lot, or growing by the step if Lot increase is ON) (account minimum lot still applies, e.g. 0.10 on GOLDmicro).
- While LAYERS is ON it is the **only** thing that trades: Normal still computes the signal but does not open its own
  order, and Scalping / Bounce are paused. Signals tab shows "Active now: Layers only (...)". With LAYERS OFF
  everything is exactly as upload10 (single orders, no layers in Normal / Scalping / Bounce).
- Own trade slot "L": no new layered entry while the previous layered trade is open. Orders carry the tag L
  (MT5 comment `XAUGoldPro-L`); the $ breakeven sends one BREAKEVEN with tag L and the bridge moves **all** layers.
- Webhook / EA: ONE ntfy message per account carries `"layers": N` (signed), the bridge opens N positions ~0.5 s apart
  and sends one EXECUTED ack -> no extra ntfy messages. MetaApi mode: N orders sent 1 s apart (MetaApi has no count).
- Levels strip / chart label "L×N"; the strip's P/L is the price move summed over the layers.

## Bridge changes in this update (recompile + re-attach needed for LAYERS)
- `layers` field in ORDER (1-10, part of the signature when > 1); opens that many positions, one ack.
- Optional `lotStep` / `layerMaxLot` (signed too): layer i lot = lot + i × step, capped at layerMaxLot, the symbol
  max and `InpMaxLot`, rounded to the symbol's volume step.
- Tag `L` accepted (comment `XAUGoldPro-L`), breakeven by tag already loops over every matching position.
- No new inputs; names, magic number, webhook URL/secret unchanged. Single orders (layers 1) are signed exactly as
  before, so the old bridge still works with LAYERS OFF. An old bridge rejects layered orders (signature mismatch)
  instead of opening only one - install the new bridge before turning LAYERS ON.

## Fix: LAYERS lots per symbol (GOLDmicro vs GOLD / GOLD24-7)
- On XM, GOLDmicro 0.10 lot ≈ $1 per $1 move, GOLD and GOLD24-7 0.01 lot ≈ $1 per $1 move. Layer lot, lot step and
  max lot are now saved separately per symbol type, so switching symbols never sends a GOLDmicro-sized lot on GOLD:
  - GOLDmicro: `layers_lot_micro` 0.10, `layers_step_micro` 0.10, `layers_max_micro` 10.00, minimum 0.10, steps of 0.10.
  - GOLD / GOLD24-7: `layers_lot_std` 0.01, `layers_step_std` 0.01, `layers_max_std` 1.00, minimum 0.01, steps of 0.01.
  (The upload11 keys `layers_lot`, `layers_lot_step`, `layers_max_lot` are no longer used.)
- Each account uses the settings of its own symbol. The LAYERS editor shows one box per symbol type in use, with
  "Orders: ... = total ... lot", "≈ $a, $b ... per $1 move" per order and "Total lot ... ≈ $X per $1 move"
  (GOLDmicro: lot × 10, GOLD / GOLD24-7: lot × 100, approximate).
- LAYERS orders are checked against the symbol's own minimum (0.10 GOLDmicro / 0.01 GOLD) instead of the account's.
- Normal (non-layer) lot: unchanged behaviour (saved per account DEMO / REAL, not per symbol); it now shows
  "≈ $X per $1 move on <symbol>" under the custom lot so a wrong size is easy to spot.
- App only; the bridge is unchanged from upload11.

## Fix: normal lot per symbol (GOLDmicro cent symbol vs GOLD / GOLD24-7)
- Auto-Detect Signal & Trade lot now follows the MT5 SYMBOL:
  - GOLDmicro: minimum 0.10, steps of 0.10, default 0.10, LOT SIZE presets 0.10 / 0.20 / 0.30 / 0.50 / 1.00 / 2.00.
  - GOLD, GOLD24-7 (and other symbols): minimum 0.01, steps of 0.01, default 0.01, presets 0.01 / 0.02 / 0.03 / 0.05 / 0.10 / 0.20.
- The lot is saved per account + symbol (new keys `mt5_lot_<DEMO|REAL>_<SYMBOL>`). Switching the symbol saves the
  current symbol's lot and loads the new symbol's lot (first time: the old account lot if it was for that symbol,
  otherwise the symbol minimum). Switching DEMO / REAL loads that account's lot for its symbol.
- Custom lot stepper moves by the symbol step; typed values are clamped / rounded to the symbol minimum and step.
  "Minimum for GOLDmicro: 0.10. Steps of 0.10." replaces "Minimum for this account". The "≈ $X per $1 move" line stays.
  An old lot that doesn't fit the symbol (e.g. 0.01 on GOLDmicro) is corrected once when the MT5 tab opens.
- Orders actually sent (webhook and MetaApi, auto and test) use the per-symbol lot of the receiving account and are
  clamped / rounded to that symbol again before sending, so 0.01 can't go to GOLDmicro. LAYERS keep their own
  per-symbol lots (upload12). The minimum-lot check is per symbol now (was per account: DEMO 0.01 / REAL 0.10).
- App only; the bridge is unchanged.

## UI fix: settings controls no longer overlap (LAYERS / Bounce / custom lot)
- Each LAYERS setting now has its own HStack row: label/value left, spacer, hidden-label fixed-size Stepper or Toggle
  right, 6-point vertical padding. This covers Orders at the same time, Lot increase, Lot per layer, Lot step and
  Max lot per order in every symbol box.
- Same layout for Bounce TP1 / TP2, scalp session toggle, MT5 Connect custom lot and breakeven controls.
- No overlays, offsets or ZStacks; original bindings, ranges, step sizes and actions unchanged. No trading or bridge changes.

## UI: compact master POWER card (MT5 Connect tab)
- The big power card is now one compact row: 44 pt power button (same green / grey fill, red ring when OFF, same tap),
  "POWER ON" / "POWER OFF" in headline colour, and one short line ("All stopped · open MT5 trades stay open" /
  "Prices, signals, alerts and trading running"). When OFF a one-line footnote: "Power ON keeps Auto Trade OFF until
  Start Trade". Smaller padding and corner radius. Logic unchanged; the small header power button is unchanged.

## Review pass (upload16): small fixes, no new features, no strategy changes
Logic:
- GOLD24-7 feed: while LAYERS is ON (Scalping paused) the app no longer asks the bridge for 5-minute bar updates
  just because the Scalping switch is still ON -> saves ntfy daily budget.
- MetaApi LAYERS: stops sending further layers if power is turned OFF or Auto Trade is stopped mid-way, and logs
  every extra layer ("LAYER 2/3 EXECUTED / FAILED") instead of sending them silently.
- Lot summaries ("Send 1-Tap Test Order (... 0.10 Lot)", "Auto-Trade RUNNING · REAL (0.10 lot)") show the
  per-symbol lot that is really sent (rounded to the symbol), not a raw old value.
- Breakeven note now mentions Layers and that BE is sent in Webhook / EA mode only (that is how it works).
Checked, no change needed: Layers is the only trader when ON (Normal signal -> tag L, Scalp/Bounce paused);
run_with_normal gating; per-symbol lots used in webhook and MetaApi orders (normal, test, layers); BREAKEVEN carries
the strategy tag incl. L and the bridge loops over all matching positions; power OFF stops timers, bridge polling,
background tasks, alerts, Live Activity and every order / BE path; market-closed rules list; GOLD24-7 routing.
UI (no layout redesign):
- Market tab: "MULTI-TF SIGNAL (x/y ACTIVE)" no longer shows "x/0" while closed / paused; BID/ASK line, 1H/30M line,
  vote line, auto-trade status line and the big signal text shrink to fit instead of being cut off.
- Signals tab: big signal text (e.g. "WAITING · Scalping + Bounce only") and long rule names shrink to fit.
- MT5 Connect: symbol menu label (GOLDmicro / GOLD24-7) shrinks to fit in its third of the row.
- Chart tab levels strip: each position row stays on one line (shrinks) with several positions / TP2.
Bridge (not changed, for information): with LAYERS the whole order is rejected if the base lot is above
`InpMaxLot` (default 1.00), and growing layers are capped at `InpMaxLot`; raise it in the EA inputs if needed.

## Fix (upload17): test order sent with SL/TP 0.00 (BLOCKED: INVALID SL/TP)
- Cause: the "Send 1-Tap Test Order" button passed the live setup levels, which are 0 when there is no setup
  (market closed / no signal). Auto trades were not involved: they only fire from a fresh signal with locked
  Entry/SL/TP and are blocked while the market is closed or GOLD24-7 data is stale. The executeMT5Trade guard
  stopped both test orders, so nothing reached MT5.
- Test orders now use the price of the target symbol: the GOLD24-7 bridge mid price for GOLD24-7 (blocked with
  "TEST BLOCKED: NO FRESH GOLD24-7 PRICE" if it is stale), the spot feed for GOLD / GOLDmicro.
- If the live levels don't fit that entry, a safe fallback is used and logged as "TEST · fallback SL/TP ($x)":
  distance = max(ATR(14) of the current timeframe, $5), SL = entry -/+ distance, TP = entry +/- 2 x distance (same
  in TP2 mode). Direction = live setup bias, BUY if empty / neutral. The bridge rebuilds SL/TP from its own price
  with these distances; $5 is far above XM's gold stop level.
- The test button (and "Send Setup Alert" test orders) can't send again for 5 s, so there are no double sends.
- Auto-trade entries for GOLD24-7 already use the GOLD24-7 bridge price (checked); no change needed.

## Fix (upload17): ntfy.sh 429 on the GOLD24-7 stream (bridge v3.1 + app)
- Bridge (`XAUGoldPro_Bridge_v3.mq5`, internal version 3.10 / "v3.1"; same name, inputs, secret and signature):
  - PRICE on ntfy.sh at most every 30 s and only when bid/ask changed (120 s heartbeat when flat). It used to send
    every 10 s whatever the price did.
  - After a 429 the stream pauses 10, 20, 40, then 60 min (was a fixed 10 min retry); a success resets it.
  - Today's publish count (and an active pause) is kept in MT5 global variables, so restarting the EA no longer
    resets the 200/day budget; this was why 429s came back right after a restart. Acks are counted too.
  - Order polling backs off 15 / 30 / 60 s after a 429 instead of polling straight into the limit.
  - M5 bar updates (5-min cadence) are only requested by the app while Scalping can trade (unchanged; paused with LAYERS).
- App: the GOLD24-7 stream poll backs off 30 / 60 / 120 / 300 s on a 429.
- Messages per day from the bridge (ntfy.sh, app open on GOLD24-7):
  - Before: PRICE every 10 s = 360 per hour. That hit the 200 cap after about 30 min, and every restart started a
    new 200, so totals went past ntfy's ~250/IP/day. Then came 429s every 10 min until the daily reset.
  - After: PRICE at most 120 per hour (30–60 per hour when quiet). TFB is about 96 per day (15-min cadence) and acks
    are 1 per order. Everything stays under the 200/day cap for the whole day, including restarts.

## New (fastlayers): FAST LAYERS mode (standalone, 5M candle moves, both directions)
- New toggle FAST LAYERS in Live Signals > Trading Mode, OFF by default, with a red HIGH RISK warning.
- Own signal, NOT the Normal signal: on every closed 5M candle, a BUY when the candle body >= 1.2 x ATR(14) of the
  previous 5M bars, the close is in the top 30% of the candle and EMA 9 > EMA 21 with close > EMA 9; SELL mirrored.
  Rules live in `FastLayersRules` (pure code, also used by the offline harness).
- Orders: N identical orders (default 2, stepper 1-10) x lot per order (GOLDmicro default 0.10, step 0.10; GOLD /
  GOLD24-7 default 0.01, step 0.01; max 1.00 = bridge safety cap). SL = 1.0 x ATR ($2.50-$10), TP = 1.2 x ATR
  ($3-$12), absolute prices, same for every order. Sent with the existing layers message (tag "L", "layers": N,
  signed "|L<N>", no lot step), so bridge v3.1x needs no change; safety cap, spread filter and HMAC signature apply.
- One batch at a time (own slot "F"), at most one entry per 5M candle, only on a fresh close (<= 60 s old).
  Breakeven (if ON) moves the batch like other layers.
- While FAST LAYERS is ON it is the only thing that opens orders (Normal / Scalping / Bounce still show signals).
  LAYERS and FAST LAYERS can't be ON together: turning one on turns the other off.
- 5M candles: spot feed = Yahoo GC=F 5m history shifted to the live spot + live ticks; GOLD24-7 = bridge M5 bars +
  bid-built bars (no extra bridge requests or ntfy messages).
- Today (Asia/Dubai): batches, wins / losses and P&L, estimated by the app from the live price (incl. spread);
  webhook mode gets no fills back from MT5, so MT5 is the source of truth. No daily loss limit (user's choice): the
  toggle is the only on/off control.
- Settings persist: fast_layers_enabled, fast_layers_count, fast_layers_lot_micro, fast_layers_lot_std, fast_stats_*.

## Limit Entry switch (app upload 19 + bridge v3.13)

- App: new setting `useLimitEntry` (saved, default OFF). Connect tab -> METATRADER 5 BRIDGE -> AUTO-DETECT SIGNAL & TRADE, under Breakeven: "Limit Entry (exact app price)".
- Every order message (Normal, Scalp, Bounce, Layers, Fast Layers, test orders) now carries `"entryType":"LIMIT"` or `"MARKET"`.
- Signature: `|ELIMIT` is appended to the signed text only for LIMIT. MARKET orders sign exactly as before (work with any bridge); LIMIT orders need bridge v3.13 (older bridges reject them as "bad signature" instead of sending a market order).
- Bridge v3.13: `entryType` from the app overrides the `UseLimitEntry` input; without it (old app) the input is used. Logs `Entry mode: LIMIT (from app)` / `MARKET (from app)` / `(bridge input UseLimitEntry)`.

## Signal fix (push-signalfix, from push-limit 7038872)

1. No candles while the market is closed / the price is frozen (weekend, daily break). Before, flat bars at the last
   price filled the 15M history (Normal + Bounce) all weekend; on Monday EMA 50/200, ADX and VWAP ran on fake bars.
   Now the bars stop and the existing candle-gap check reloads real history at the reopen.
2. Yahoo GC=F (CMX) is ~10 min delayed. The 10-min Scalp / Fast Layers refresh used to REPLACE the live bars with
   10-min-old bars (erasing the latest move, restarting the forming 5M candle). History refreshes now MERGE:
   live spot bars are kept, Yahoo only fills older / missing bars, the price shift is measured on overlapping bars.
   Normal history is refreshed the same way every 10 min. Gap thresholds are at least 20 min (Normal) / 15 min (Scalp)
   so a fresh delayed load never loops. Trend reads (1H, 30M, scalp 15M / 5M) use closed bars only.
No rule, threshold, name, ntfy topic/secret or order-format change.
