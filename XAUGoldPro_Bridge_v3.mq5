//+------------------------------------------------------------------+
//|                                         XAUGoldPro_Bridge_v3.mq5 |
//|                                  Copyright 2026, XAUGoldPro App  |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, XAUGoldPro"
#property version   "3.64"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

//--- Connection
input string   InpNtfyUrl             = "https://ntfy.sh/5rsccyh0bvh8f3xp9agaov9ww8ts"; // ntfy.sh topic URL (same as app)
input string   InpNtfyToken           = "tk_p5mr82htushskxc9piqd4z7vuenry";      // ntfy ACCESS TOKEN from your paid plan (tk_...). Sent as "Authorization: Bearer". Blank = no login. With a token the free-tier 250/day limits are switched off
input int      InpPollSeconds         = 12;      // Poll interval (seconds). v3.24: 12 (was 5) so ntfy.sh never rate-limits the poll
input string   InpSecret              = "16h0c5sdauudyi5asiv1lxyv";      // Webhook secret (SAME value as in the app)
input bool     InpRequireSignature    = true;    // Reject any order without a valid signature
input int      InpMaxAgeSec           = 60;      // Reject orders older than this (seconds)

//--- Trading
input string   InpDefaultSymbol       = "GOLDmicro";  // Chart symbol (GOLD or GOLDmicro)
input double   InpDefaultLot          = 0.10;    // Fallback lot (GOLDmicro minimum lot = 0.10)
input int      InpMaxSameDirTotal     = 10;      // v3.45: ceiling for ONE combined cap: max open gold positions (+ pending) of this EA in the same direction, all tags (app orders + EA trades). The app setting (1-10, default 3) is used when lower. 0 = off
input double   InpMaxLot              = 5.00;    // Safety cap per order, in lots of YOUR symbol (0 = off). Default raised from 1.00 to 5.00
input ulong    InpMagicNumber         = 420160;  // Magic number
input int      InpSlippage            = 30;      // Max slippage (points)
input double   InpMaxSpread           = 0.70;    // Skip order if spread above this (USD, 0 = off). GOLDmicro normal = 0.55
input double   InpMaxEntryDeviation   = 1.5;     // Skip order if broker price is this far from app entry (USD, 0 = off)
input int      InpBreakevenBufferPts  = 20;      // Breakeven SL = open price +/- this many points
input bool     InpAllowRemoteClose    = false;   // Allow CLOSE / CLOSE_ALL commands
input bool     InpAllowStrategyExit   = true;    // v3.44: allow the app's signed CLOSE_TAG (closes ONLY this EA's gold positions with that exact strategy tag 1-5 or J K Q (v3.46 morning setups) and side: PSAR / Supertrend flips, structure exits)

//--- Built-in 24/7 AI Market Watcher (mirrors active app modes; no external script)
input string   InpGeminiApiKey        = "AQ.Ab8RN6KnSLbcBqZqzjPovMk32zPQJkYUdxQDeoTsFyKPR0nAKw";       // Gemini API key (aistudio.google.com)
input string   InpGeminiModel         = "gemini-3.5-flash-lite";
input bool     InpAiStartEnabled      = false;    // Initial AI Watcher state (also toggled from app)
input bool     InpGoldTradingEnabled  = true;     // Allow new gold entries (false = hard stop). App AI_CONFIG goldTrading also overrides.
input int      InpAiMinConfidence     = 80;       // Default min confidence (0-100; app toggle can update)
input double   InpAiDefaultLot        = 0.10;     // Lot size when app does not override
input int      InpAiDefaultSlPts      = 300;      // Stop loss distance in points (300 = $3.00) — fallback if ATR is unavailable
input int      InpAiDefaultTpPts      = 450;      // Take profit distance in points (450 = $4.50) — fallback if ATR is unavailable
input double   InpAiSlAtr             = 3.0;      // v3.39: AI SL as a multiple of ATR(14) of the AI timeframe (was 1.2: lost money on M5-M30 in the XM backtest)
input double   InpAiTpAtr             = 6.0;      // v3.39: AI TP as a multiple of ATR(14) of the AI timeframe (was 2.0; 3 x / 6 x = 2R)
input double   InpAiSlMinUsd          = 2.0;      // Gold only: minimum SL distance in USD
input double   InpAiSlMaxUsd          = 40.0;     // Gold only: maximum SL distance in USD (M5; v3.39 was 20)
input double   InpAiTpMinUsd          = 3.0;      // Gold only: minimum TP distance in USD
input double   InpAiTpMaxUsd          = 80.0;     // Gold only: maximum TP distance in USD (M5; v3.39 was 40)
input bool     AIRequireTrendAgree    = true;     // Only trade when AI direction matches the trend of the next higher timeframe (EMA50/200; H4 uses its own)
input bool     InpAiVoteEnabled       = true;     // AI vote mode (v3.39 default ON, helps M5-M30 in the backtest): when no preferred setup exists, the AI also trades if this % of 10 simple rules agree on the AI timeframe
input int      InpAiVotePct           = 70;       // AI vote mode: rules percentage, 60-100 (70 = 7 of 10 rules, 90 = 9 of 10)
input ENUM_TIMEFRAMES InpAiTimeframe  = PERIOD_H4; // v3.33: AI timeframe (M5, M15, M30, H1 or H4). Default H4 = the only tested-profitable one. The app can override (AI_CONFIG aiTimeframe)
input bool     InpAiAlertsOnly        = false;    // v3.39: false = the AI also places the order (app switch "AI alerts only" overrides)
input bool     InpAiGeminiComment     = false;    // v3.33: optional one-line Gemini explanation added to the alert (never decides; needs InpGeminiApiKey + WebRequest permission)
input bool     InpAiGeminiConfirm     = false;    // v3.40: rules + Gemini confirm. The rules find the AI trade, Gemini must agree before the order is placed (fail safe: no key / error = no order). App switch "AI + Gemini confirm" overrides
input int      InpAiGeminiMinConf     = 60;       // v3.40: minimum Gemini confidence (0-100) for the confirm check
input double   InpBreakoutMaxRisk     = 80.0;     // v3.39: Breakout (tag H) hard cap on the stop distance in USD (app caps: 5M 30, 15M 50, 30M 80; was 40 max, which skipped most signals at 2026 volatility). 0 = off
input double   InpMaxSL               = 50.0;     // v3.47: global Max SL ($) for ALL orders (app orders + the EA's own trades). An order whose stop is farther than this from entry is refused, never shrunk. 0 = off. The app's "Max SL ($)" setting overrides it (AI_CONFIG maxSL)
input double   InpSmallTrendMaxRisk   = 50.0;     // v3.39: Small Trend (tag E) hard cap on the stop distance in USD (the app uses at most 28 x sqrt(tf/5): 5M 28, 15M 48.5). 0 = off
input int      InpSmallTrendMaxPositions = 1;     // v3.36: Max open Small Trend (tag E) positions per symbol (1-10, hard clip 10). Used only when the order has no maxPositions
input bool     InpLevelBounceEnabled  = false;    // v3.37 Level Bounce (tag G) start state, default OFF. The app switch overrides (AI_CONFIG lbOn)
input int      InpLevelBounceTf       = 15;       // v3.37 Level Bounce signal timeframe: 0 = 5M + 15M, 5 = 5M only, 15 = 15M only (app overrides)
input double   InpLevelBounceRR       = 3.0;     // v3.39 Level Bounce structural target as a multiple of the stop (XM backtest of the exact rules, 15M + trend filter: 2R PF 1.09 / 1.10, 3R PF 1.25 / 1.13)
input int      InpLevelBounceExitMode = 0;        // v3.37 Level Bounce exits: 0 = Structural 2R (stop $2 beyond the level/wick, min $2, skip above 14 x sqrt(tf/5); TP 2R), 1 = Fixed $ (SL/TP below)
input double   InpLevelBounceSL       = 4.0;      // v3.37 Level Bounce fixed mode: stop in USD (1-10, $0.5 steps; app overrides)
input double   InpLevelBounceTP       = 4.0;      // v3.37 Level Bounce fixed mode: target in USD (1-10, $0.5 steps; app overrides)
input bool     InpLevelBounceBreakeven = false;   // v3.37 Level Bounce: move SL to entry after InpLevelBounceBETrigger USD in profit (app overrides)
input double   InpLevelBounceBETrigger = 1.5;     // v3.37 Level Bounce breakeven trigger in USD
input int      InpLevelBounceHoldStructMin = 720; // v3.37 Level Bounce max hold (minutes) in structural mode (0 = off)
input int      InpLevelBounceHoldFixedMin  = 120; // v3.37 Level Bounce max hold (minutes) in fixed mode (0 = off)
input int      InpLevelBounceMaxPositions = 1;    // v3.37 Max open Level Bounce (tag G) positions per symbol (1-10; app overrides)
input double   InpLevelBounceLot      = 0.0;      // v3.37 Level Bounce lot (0 = the Connect gold lot; app overrides; capped by InpMaxLot)
input bool     InpLevelBounceTrendFilter = true;  // v3.37 Level Bounce: block BUY when H1 or M30 bias is down, SELL when up (false = both sides, tested worse)
input bool     InpSmallTrendLimitEntry = false;   // v3.38 Small Trend (tag E): enter with a pending limit at signal close - InpSmallTrendLimitATR x ATR14 instead of market (default OFF; app overrides)
input double   InpSmallTrendLimitATR  = 0.5;      // v3.38 Small Trend limit distance in ATR14 of the signal timeframe (0.25-1.0)
input int      InpSmallTrendLimitExpiryBars = 8;  // v3.38 Small Trend limit expires after this many signal-timeframe bars (2-8); also deleted if price reaches the original 2R target first
input bool     InpSmallTrendBreakeven = false;    // v3.38 Small Trend: move the stop to entry +/- InpSmallTrendBEBuffer after +InpSmallTrendBETriggerR R (default OFF, tested worse; app overrides)
input double   InpSmallTrendBETriggerR = 1.0;     // v3.38 Small Trend breakeven trigger in R (1 R = the position's stop distance)
input double   InpSmallTrendBEBuffer  = 0.3;      // v3.38 Small Trend breakeven: stop goes this many USD beyond the entry, in the trade's favour
input bool     InpSmallTrendTrendFilter = true;   // v3.38 Small Trend: block BUY when H1 or M30 bias is down, SELL when up (false = no H1/M30 block; the app sends the biases with each order and syncs this switch)
input bool     InpLevelBounceLimitEntry = false;  // v3.38 Level Bounce: after the rejection bar place a pending limit back at the level + InpLevelBounceLimitOffset instead of market (default OFF; tested worse than market; app overrides)
input double   InpLevelBounceLimitOffset = 0.0;   // v3.38 Level Bounce limit: USD toward the market from the level (0 = at the level, the best tested cell)
input int      InpLevelBounceLimitExpiryBars = 4; // v3.38 Level Bounce limit expires after this many signal-timeframe bars (1-8); also deleted if price reaches the original target first
input bool     InpAiBreakevenEnabled  = true;     // Move AI (tag A) trades to breakeven after 1R
input int      InpAiMaxPositions      = 2;        // Max open AI (tag A) positions per symbol (1-10; app can override)
input int      InpGoldStratMax        = 1;        // Max open gold strategy (tag R) positions (1-4)
input int      InpGoldStratCooldownBars = 0;      // Bars to wait after a gold strategy entry (0 = no cooldown)
input int      InpGoldStratMaxOrdersDay = 20;     // Max gold strategy/AI entries per type per GMT day (0 = off)
input bool     InpGoldNewsFilter      = true;     // Skip new gold entries 15 min before/after high-impact USD news
input double   InpAiBeTriggerR        = 1.0;      // Move when closeable profit >= this x original SL distance
input double   InpAiBeBufferUsd       = 0.10;     // Gold BE buffer in USD

//--- v3.30: ntfy.sh publish protection (public server: 250 messages/day and a 60-request burst per IP)
input int      InpPublishBudget       = 150;     // Max STATUS messages (specs, CONNECTED, AI_CONFIG ack) per rolling 24 h on ntfy.sh. Trade messages may use up to 235 in total
input bool     InpAllowStreamOnNtfySh = false;   // Allow the price stream / signal feed on public ntfy.sh (NOT recommended). Always allowed on a separate non-ntfy.sh InpStreamUrl

//--- GOLD24-7 live chart for the app (sent only while the app asks for it)
input bool     InpStreamPrices        = false;   // Stream prices + M1 bars to the app when it asks (STREAM). OFF: you trade GOLDmicro, not GOLD24-7
input string   InpStreamSymbol        = "GOLD24-7"; // Symbol to stream
input int      InpStreamSeconds       = 10;      // PRICE message every N seconds (BARS every 60 s)
input int      InpStreamDailyMax      = 100;     // Max stream messages per day on ntfy.sh (0 = no cap, own server)
input string   InpStreamUrl           = "";      // Optional separate topic URL for the stream ("" = same topic)

//--- GOLD24-7 signals for the app (M5/M15/M30/H1 bars, sent only while the app asks for them)
input bool     InpSignalFeed          = false;   // Send M5/M15/M30/H1 bars so the app can make GOLD24-7 signals (SIGFEED). OFF for GOLDmicro
input int      InpSignalBars          = 230;     // Bars per timeframe in a full history snapshot (205-300)

//--- v3.41: Analyze tab chart bars of YOUR gold symbol (sent ONLY when the app's Analyze tab asks; one message per timeframe)
input bool     InpAnalyzeBars         = true;    // Answer the app's ANALYZE request with closed M5/M15/M30/H1/H4 bars of the gold trade symbol
input int      InpAnalyzeDailyMax     = 300;      // Max ANALYZE messages per day (free ntfy.sh without token: at most 20). Also inside the InpPublishBudget gate
input bool     InpBacktestReplay      = true;    // v3.42: replay the EA Watcher rules over 365 days (v3.45, was 90; Level Bounce removed) (time-sliced) every InpBtPushMinutes; BTRES at most every 4 h
input bool     InpBtHistSend          = true;    // v3.42: send closed M5 bars of the gold symbol for the app's backtest (BTHIST: on request + the new bars every InpBtPushMinutes)
input int      InpBtPushMinutes       = 240;     // v3.42: backtest interval: 60, 240 or 1440 min (app "Auto-run" overrides via AI_CONFIG btPushMin)
input int      InpBtHistDailyMax      = 100;      // v3.42: max BTHIST messages per day (inside the InpPublishBudget gate; 1 message per 10 s at most)
input bool     InpLiveBars            = true;    // v3.43: push the just-closed bars of the timeframes the app asks for (LIVEBARS lease) right at the candle close, so the six app strategies see XM bars within seconds
input bool     InpTradeHistSend       = true;    // v3.54: answer the app's TRADEHIST request with your closed trades (Trade history export). Read-only
input int      InpTradeHistDailyMax   = 200;      // v3.54: max TRADEHIST messages per day (about 20 trades each; inside the InpPublishBudget gate)
input int      InpLiveBarsDailyMax    = 300;     // v3.43: max LIVEBARS messages per day (one per bar-close moment; inside the InpPublishBudget gate on ntfy.sh)

//--- v3.12: LIMIT entry at the app's exact entry price (all strategies: N / S / B / L incl. Fast Layers)
input bool     UseLimitEntry          = false;   // Used only if the app sends no entryType (old app). ON = LIMIT | OFF = market (v3.11)
input int      LimitExpiryMinutes     = 15;      // Delete an unfilled limit after N minutes (0 = GTC, keep until filled/cancelled)
input double   LimitMaxGap            = 0;       // Skip order if |XM price - app entry| above this (USD, 0 = no limit; limit mode only)

//--- v3.49 LEVEL SCALPER (tag P, runs inside the EA; the app's Level Scalper card overrides these through AI_CONFIG sc* fields)
// Stop orders a little before the nearest UNBROKEN swing high (buy-stop) and swing low (sell-stop) of the level timeframe, a tight stop,
// then a fast trailing stop (checked every 250 ms). Distances scale with the level timeframe's 24-bar average range (R).
// Self-check: the EA paper-trades the same orders on live ticks and only trades for real while the last N paper trades have PF >= the minimum.
input bool     InpBeAllOn             = true;    // v3.60 break-even for app + Analyze trades: SL to entry (+$0.30) once a trade is +InpBeAllR in profit
input double   InpBeAllR              = 1.5;     // v3.60 trigger in R (R = the trade's own stop distance). The app's switch overrides both
input bool     InpNearLock            = true;    // v3.61 near-TP profit lock: at 90% of the way to TP the SL moves to +50% of the target (app switch overrides)
input bool     InpEarlyLock           = false;   // v3.63 Early lock: at InpEarlyLockAt of the way to TP the SL moves to half of that (app switch overrides)
input double   InpEarlyLockAt         = 0.50;    // v3.63 Early lock start, share of the way to TP (0.25-1.00; the app's setting overrides)
input bool     InpEarlyLockRise       = false;   // v3.63 Rising lock: +10% for every further 10% of the way (the app's setting overrides)
input bool     InpNwEnabled           = false;   // v3.61 NEWS orders (tag NW) start state (default OFF; the app's News tab overrides)
input bool     InpNwAllowLive         = false;   // v3.61 NEWS orders may trade a LIVE (real) account. Default OFF = demo only (safe)
input bool     InpAfEnabled           = false;   // v3.57 AMD + iFVG (tag F, 15M, runs in the EA) start state (default OFF; app switch overrides)
input double   InpAfRR                = 2.0;     // AMD + iFVG take profit in R (risk = entry to stop above / below the manipulation sweep)
input double   InpAfMaxSL             = 20.0;    // AMD + iFVG: skip the setup when the stop would be wider than this ($)
input bool     InpAfHtf               = true;    // AMD + iFVG: trend filter ON (which timeframe: InpAfTrendTf)
input int      InpAfTrendTf           = 1;       // v3.59 trend filter timeframe (EMA 50 vs 200): 1 = 1H, 2 = 15M, 3 = 15M AND 1H must both agree
input bool     InpAfOnly              = false;   // v3.58 AMD + iFVG as the ONLY entry strategy: every other order (app, EA Watcher, Level Scalper...) is refused
input bool     InpAfAllowLive         = false;   // v3.58 AMD + iFVG may trade a LIVE (real) account. Default OFF = demo only (safe)
input bool     InpScalpEnabled        = false;   // v3.49 Level Scalper start state (default OFF; app switch overrides)
input int      InpScalpMode           = 0;       // v3.51 Order type: 0 = STOP (breakout: buy-stop below the high, sell-stop above the low), 1 = LIMIT (fade: buy-limit above the low, sell-limit below the high)
input int      InpScalpLevelTf        = 30;      // Level timeframe in minutes: 5, 15, 30, 60, 240, 1440 (Daily), 0 = Mixed (15M + 1H + 4H)
input double   InpScalpLot            = 0.0;     // Lot (0 = the Connect gold lot; capped by InpMaxLot)
input int      InpScalpMaxPos         = 1;       // Max open scalper positions (1-4)
input double   InpScalpEntryR         = 0.10;    // Order distance before the level, x R
input double   InpScalpStopR          = 0.10;    // Initial stop, x R
input double   InpScalpTrailR         = 0.10;    // Trailing distance, x R
input double   InpScalpMinStopUsd     = 1.00;    // Floor for the stop and the trail in USD (keep it well above the spread)
input double   InpScalpMaxSpread      = 0.60;    // No scalper orders while the spread is above this (USD)
input int      InpScalpMaxHoldMin     = 60;      // Close a scalper position after N minutes (0 = off)
input bool     InpScalpNewsFilter     = true;    // Remove scalper orders 15 min before / after high-impact USD news (needs InpGoldNewsFilter)
input bool     InpScalpGate           = true;    // Self-check ON: real orders only while the recent paper trades are good
input int      InpScalpGateN          = 50;      // Paper trades the self-check looks at (20-300)
input double   InpScalpGatePF         = 1.30;    // Minimum paper profit factor for real orders
input int      InpScalpModifySec      = 5;       // Move a pending scalper order at most every N seconds
input bool     InpScalpAlerts         = true;    // Post fills / closes to the app (ntfy). OFF = Experts log only

string g_lastMsgId = "";
string g_seenIds[];

// GOLD24-7 stream state
datetime g_streamUntil   = 0;      // stream while TimeGMT() < this (set by the app's STREAM request)
datetime g_lastPriceSent = 0;
datetime g_lastBarsSent  = 0;
datetime g_streamPauseTo = 0;      // back-off after a failed / rate-limited publish
datetime g_lastRefill    = 0;
double   g_tokens        = 60.0;   // estimate of the ntfy.sh request bucket (burst 60, +1 per 5 s)
int      g_streamDay     = -1;
int      g_streamCount   = 0;
int      g_stream429     = 0;      // consecutive 429s -> back-off 10, 20, 40, 60 min
double   g_lastBidSent   = 0;      // PRICE only when bid/ask changed (plus a heartbeat)
double   g_lastAskSent   = 0;
datetime g_pollPauseTo   = 0;      // short back-off for order polling after a 429
int      g_poll429       = 0;
int      g_pollOk        = 0;      // successful polls since the last 429 (the 429 level decays 1 step per 5 good polls)
bool     g_pollMade      = false;  // a poll GET really went out since the last token-bucket update

// GOLD24-7 signal feed state (TFB messages)
datetime g_sigUntil      = 0;      // send while TimeGMT() < this (set by the app's SIGFEED / STREAM request)
int      g_sigTf         = 15;     // app's entry timeframe in minutes (5, 15 or 30)
bool     g_sigNeedFull   = false;  // app needs a full history snapshot
datetime g_lastFullSent  = 0;
datetime g_lastSigSlot   = 0;      // start of the last bar-close slot already sent
int      g_fullToday     = 0;

// v3.41 Analyze chart bars (on demand): bit 0..4 = M5, M15, M30, H1, H4 still to send
int      g_anaQueue      = 0;
datetime g_anaLastSent   = 0;
datetime g_anaTfSent[5];           // last send time per timeframe (same timeframe at most once per 2 min)
int      g_anaDay        = -1;
int      g_anaCount      = 0;
// v3.43 live bars (just-closed bars pushed at the candle close, only while the app renews its lease)
int      g_lbMask        = 0;
datetime g_lbUntil       = 0;
datetime g_lbLastBar[5];           // open time of the last closed bar already pushed, per timeframe
datetime g_lbLastSent    = 0;
uint     g_lbLastCheck   = 0;
int      g_lbDay         = -1;
int      g_lbCount       = 0;
datetime g_lbNote        = 0;

// v3.12 limit-entry state: pending tickets this EA watches (fill / expiry / cancel log lines)
ulong    g_limTickets[];

// Built-in AI Watcher + mirrored mode state
bool     g_aiWatcherEnabled = false;
int      g_aiMinConf        = 80;
bool     g_aiScalpMode      = false;
bool     g_aiBounceMode     = false;
bool     g_aiLayersMode     = false;
bool     g_aiFastLayersMode = false;
bool     g_aiSniperMode     = false;
int      g_aiLayersCount    = 1;
double   g_aiLot            = 0.10;
double   g_aiLotStep        = 0.0;
double   g_aiLayerMaxLot    = 0.0;
string   g_aiEntryType      = "MARKET";
datetime g_lastAiBarTime    = 0;
ENUM_TIMEFRAMES g_aiTf      = PERIOD_H4;      // v3.33 AI timeframe (input, then AI_CONFIG aiTimeframe)
bool     g_aiAlertsOnly     = true;           // v3.33: true = alert only, no AI order
bool     g_aiGeminiConfirm  = false;          // v3.40: true = Gemini must agree before an AI (tag A) order is placed
datetime g_aiGemLastBar     = 0;              // v3.40: bar time of the last Gemini confirm call (max 1 call per closed bar)
datetime g_geminiTestLast   = 0;              // v3.48: last GEMINI_TEST from the app (max 1 per 30 s)
int      g_geminiLastErr    = 0;              // v3.48: GetLastError() of the last Gemini WebRequest
int      g_hAdxT = INVALID_HANDLE, g_hEma50T = INVALID_HANDLE, g_hEma200T = INVALID_HANDLE;   // v3.33: ADX on the AI timeframe, EMA50/200 on its trend timeframe
string   g_aiTfHandleSym    = "";
ENUM_TIMEFRAMES g_aiTfHandleTf = PERIOD_CURRENT;
int      g_hEma20_M5  = INVALID_HANDLE, g_hEma50_M5  = INVALID_HANDLE, g_hEma200_M5 = INVALID_HANDLE, g_hAdx14_M5 = INVALID_HANDLE, g_hAtr14_M5 = INVALID_HANDLE;
string   g_aiIndicatorSym  = "";
string   g_goldTradeSymbol = "";
int      g_hEma20_M15 = INVALID_HANDLE, g_hEma50_M15 = INVALID_HANDLE, g_hEma200_M15 = INVALID_HANDLE;
datetime g_lastSpecsSent = 0;
bool     g_aiBreakevenEnabled = true;
int      g_aiMaxPositions     = 2;
bool     g_goldTradingEnabled = true;
bool     g_goldStrategyOn     = false;
bool     g_goldStratFromApp   = false;
string   g_goldStratMode      = "";
string   g_goldStratTf        = "";
void     EnsureGoldStrategySlot();
void     PersistPairsState();
bool     AccountIsNetting();
int      CountOurAiExposure(string sym);
int      CountOurTagExposure(string sym, string tag);
bool     PositionLooksLikeAI();
bool     OrderLooksLikeAI();
void     RememberPosTag(ulong ticket, string tag);
string   RecallPosTag(ulong ticket);
string   TagFromComment(string c);
void     TagMapRememberOpen(string sym, string tag);
void     TagMapPrune();
bool     g_stLimit      = false;    // v3.38 Small Trend / Level Bounce extras (inputs, then AI_CONFIG st* / lbLimit)
double   g_stLimitATR   = 0.5;
int      g_stLimitBars  = 8;
bool     g_stBE         = false;
double   g_stBETriggerR = 1.0;
double   g_stBEBuffer   = 0.3;
bool     g_stTrend      = true;
bool     g_lbLimit      = false;
void     StManageBE();
void     PkManageBE();
void     BeAllManage();
void     BeAllInit();
void     BeAllApplyConfigFromJson(string json);
bool     IsPickTag(string tag);
void     HandleGeminiTest();
bool     g_ordEntryRefBid = false;        // v3.50: per-order limit settings from the app (set in HandleOrder, read by TryLimitBatch)
double   g_ordLimitOffset = 0.0;
int      g_ordLimitExpiry = 0;            // minutes, 0 = LimitExpiryMinutes input
double   g_ordLimitRunaway = 0.0;         // v3.52: delete the unfilled limit when price runs this many $ away from it (0 = off)
bool     g_ordLimitCancelOpp = false;     // v3.52: delete it when the same method sends an order in the opposite direction
// v3.49 Level Scalper (tag P) state (functions at the end of the file)
bool     g_scOn = false;
bool     g_beAllOn = true;          // v3.60 break-even at +g_beAllR for app / Analyze trades
double   g_beAllR = 1.5;
bool     g_nlOn = true;             // v3.61 near-TP profit lock
bool     g_elOn = false;            // v3.63 Early lock
double   g_elAt = 0.5;
bool     g_elRise = false;
// v3.57/3.58 AMD + iFVG (tag F) settings (declared here: HandleOrder / ScalpTick read g_afOnly)
bool     g_afOn = false;
double   g_afRR = 2.0, g_afMaxSL = 20.0, g_afLot = 0.0;
int      g_afMaxPos = 1;
bool     g_afHtf = true;
bool     g_afOnly = false, g_afLive = false;
int      g_afTrendTf = 1;           // v3.59: 1 = 1H, 2 = 15M, 3 = 15M + 1H

int      g_scTf = 30;
int      g_scMode = 0;                    // v3.51: 0 = stop orders (breakout), 1 = limit orders (fade at the level)
double   g_scLot = 0.0;
int      g_scMaxPos = 1;
double   g_scEntryR = 0.10, g_scStopR = 0.10, g_scTrailR = 0.10, g_scMinStop = 1.0, g_scMaxSpread = 0.60;
int      g_scHoldMin = 60;
bool     g_scNews = true, g_scGate = true, g_scAlerts = true;
int      g_scGateN = 50;
double   g_scGatePF = 1.30;
ulong    g_scLastMs = 0, g_scLevelsMs = 0, g_scTrailMs = 0;
datetime g_scLastModify = 0;
double   g_scBuyLv = 0, g_scSellLv = 0, g_scR = 0;
int      g_pvPos = 0;                     // paper position: 0 / +1 / -1
double   g_pvEntry = 0, g_pvStop = 0, g_pvBest = 0, g_pvTrail = 0;
datetime g_pvOpen = 0;
double   g_pvPnl[];                       // last paper results (oldest first, max 300)
ulong    g_scKnown[];                     // open scalper position tickets seen (fill / close alerts)
ulong    g_bridgeLastMs = 0;              // v3.49: the 12 s bridge work now runs inside a 250 ms timer
void     ScalpTick();
void     HrCloseTick();
void     HrLoad();
void     HrApplyConfigFromJson(string json);
bool     HrAllowed(string tag, string &why);
void     ScInitFromInputs();
void     ScApplyConfigFromJson(string json);
string   ScConfigText();
void     ScPaperLoad();
void     BridgeTimerTick();
void     StInitFromInputs();
string   StConfigText();
void     StPersist();
void     StApplyConfigFromJson(string json);
// v3.42 daily backtest (defined at the end of the file)
void     BtInit();
void     BtTick();
void     BtHistHandleRequest(string json);
// v3.54 trade history export (defined at the end of the file)
void     ThHandleRequest(string json);
void     AfInitFromInputs();
void     NwInit();                 // v3.61 NEWS orders
void     NwApplyConfigFromJson(string json);
void     NwTick();
bool     NwHot();
void     AfApplyConfigFromJson(string json);
void     AfEvaluate();
void     ThTick();
void     ThTrackTick();
void     BtApplyConfigFromJson(string json);
bool     BtGateAllowsLb(int tf, string &why);
bool     BtGateAllowsAi(ENUM_TIMEFRAMES tf, string &why);
void     EgCleanupStale();
void     EgMetaPrune();
void     EgAdjustAfterFill(ulong orderTk, ulong posTk, string tag);
bool     EgPendingTick(ulong t);
bool     LbJsonBool(string json, string key, bool &val);
void     LbEvaluate();
void     LbManagePositions(bool allowClose);
void     LbInitFromInputs();
string   LbConfigText();
void     LbApplyConfigFromJson(string json);
void     LbPlace(string sym, int side, double level, double sigClose, int tf, double risk, int nLevels, long barCloseUtc, double barHigh, double barLow);
bool     PositionLooksLikeTag(string want);
bool     OrderLooksLikeTag(string want);
// v3.37 Level Bounce (tag G) settings (inputs, then AI_CONFIG lb* fields)
bool     g_lbOn          = false;
int      g_lbTf          = 15;      // 0 = 5M + 15M, 5, 15
int      g_lbExitMode    = 0;       // 0 = structural 2R, 1 = fixed $
double   g_lbSL          = 4.0;
double   g_lbTP          = 4.0;
bool     g_lbBE          = false;
int      g_lbMaxPos      = 1;
double   g_lbLot         = 0.0;     // 0 = Connect gold lot (g_aiLot)
bool     g_lbTrend       = true;
datetime g_lbLastM5      = 0;       // open time (server) of the last evaluated closed M5 bar

//+------------------------------------------------------------------+
//| v3.30 publish gate: every ntfy publish goes through PubPost().   |
//| - one global pause after a 429 (daily quota 42908 or rate 42901) |
//| - Retry-After honoured, exponential back-off otherwise           |
//| - rolling 24 h message count (persisted) vs the 250/day cap      |
//| - STATUS messages stop at InpPublishBudget; TRADE messages go on |
//+------------------------------------------------------------------+
#define PUB_STATUS 0
#define PUB_TRADE  1
#define PUB_HARD_MAX 235

bool StreamOnNtfySh();
datetime g_pubPauseTo     = 0;     // no publish before this (GMT)
int      g_pub429         = 0;     // consecutive 429 level
datetime g_pubTimes[];             // successful ntfy.sh publishes, last 24 h
datetime g_lastTradeProbe = 0;
datetime g_lastPubNote    = 0;
datetime g_lastConnectAck = 0;
datetime g_lastCfgAck     = 0;
long     g_lastAiCfgTs    = 0;     // newest AI_CONFIG timestamp applied (persisted)

bool StreamAllowed()
{
   return (InpStreamPrices && (!StreamOnNtfySh() || InpAllowStreamOnNtfySh));
}
bool SigAllowed()
{
   return (InpSignalFeed && (!StreamOnNtfySh() || InpAllowStreamOnNtfySh));
}

string PubDubai(datetime gmt)
{
   return TimeToString(gmt + 4 * 3600, TIME_DATE | TIME_MINUTES) + " Dubai";
}

int PubCount24(datetime now)
{
   int n = ArraySize(g_pubTimes), keep = 0;
   for(int i = 0; i < n; i++)
      if(now - g_pubTimes[i] < 86400) { g_pubTimes[keep] = g_pubTimes[i]; keep++; }
   if(keep != n) ArrayResize(g_pubTimes, keep);
   return keep;
}

void PubSave()
{
   int h = FileOpen("XAUGoldPro_pub24.txt", FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE) return;
   for(int i = 0; i < ArraySize(g_pubTimes); i++)
      FileWrite(h, (long)g_pubTimes[i]);
   FileClose(h);
}

void PubLoad()
{
   ArrayResize(g_pubTimes, 0);
   datetime now = TimeGMT();
   int h = FileOpen("XAUGoldPro_pub24.txt", FILE_READ | FILE_TXT | FILE_ANSI);
   if(h != INVALID_HANDLE)
   {
      while(!FileIsEnding(h))
      {
         long v = StringToInteger(FileReadString(h));
         if(v > 0 && (long)now - v < 86400 && (long)now - v >= -60)
         {
            int n = ArraySize(g_pubTimes);
            ArrayResize(g_pubTimes, n + 1);
            g_pubTimes[n] = (datetime)v;
         }
      }
      FileClose(h);
   }
   if(GlobalVariableCheck("XAUGoldPro_PubPauseTo"))
   {
      datetime pt = (datetime)(long)GlobalVariableGet("XAUGoldPro_PubPauseTo");
      if(pt > now) g_pubPauseTo = pt;
   }
   if(GlobalVariableCheck("XAUGoldPro_AiCfgTs"))
      g_lastAiCfgTs = (long)GlobalVariableGet("XAUGoldPro_AiCfgTs");
   // v3.33: AI timeframe + alerts-only (input defaults, then the last values the app pushed)
   g_aiTf = AiTfFromMinutes((int)(PeriodSeconds(InpAiTimeframe) / 60), PERIOD_H4);
   g_aiAlertsOnly = InpAiAlertsOnly;
   if(GlobalVariableCheck("XAUGoldPro_AiTfMin"))
      g_aiTf = AiTfFromMinutes((int)GlobalVariableGet("XAUGoldPro_AiTfMin"), g_aiTf);
   if(GlobalVariableCheck("XAUGoldPro_AiAlertsOnly"))
      g_aiAlertsOnly = (GlobalVariableGet("XAUGoldPro_AiAlertsOnly") > 0.5);
   // v3.40: rules + Gemini confirm (input default, then the last value the app pushed)
   g_aiGeminiConfirm = InpAiGeminiConfirm;
   if(GlobalVariableCheck("XAUGoldPro_AiGeminiConfirm"))
      g_aiGeminiConfirm = (GlobalVariableGet("XAUGoldPro_AiGeminiConfirm") > 0.5);
   if(g_aiGeminiConfirm && StringLen(InpGeminiApiKey) == 0)
      Print("AI + Gemini confirm is ON but InpGeminiApiKey is empty: every AI order will be blocked (fail safe)");
}

string PubHeaderValue(string hdrs, string name)
{
   string low = hdrs;
   StringToLower(low);
   string key = name + ":";
   int p = StringFind(low, key);
   if(p < 0) return "";
   int e = StringFind(low, "\n", p);
   int from = p + StringLen(key);
   string v = (e < 0 ? StringSubstr(hdrs, from) : StringSubstr(hdrs, from, e - from));
   StringTrimLeft(v);
   StringTrimRight(v);
   return v;
}

void PubOn429(string kind, char &result[], string resHeaders)
{
   datetime now = TimeGMT();
   string body = "";
   if(ArraySize(result) > 0)
      body = CharArrayToString(result, 0, MathMin(ArraySize(result), 600), CP_UTF8);
   bool daily = (StringFind(body, "42908") >= 0 || StringFind(body, "daily message quota") >= 0);
   long ra = StringToInteger(PubHeaderValue(resHeaders, "retry-after"));
   if(g_pub429 < 8) g_pub429++;
   long wait = 0;
   if(daily)
   {
      wait = 1800;                                         // 30 min, 1 h, 2 h, 4 h, 6 h
      for(int i = 1; i < g_pub429 && wait < 21600; i++) wait *= 2;
      if(wait > 21600) wait = 21600;
      if(ra > 0) wait = ra + 30;
   }
   else
   {
      wait = 30;                                           // 30, 60, 120, 240, 480, 600 s
      for(int j = 1; j < g_pub429 && wait < 600; j++) wait *= 2;
      if(wait > 600) wait = 600;
      if(ra > 0) wait = ra + 5;
   }
   if(wait > 90000) wait = 90000;
   g_pubPauseTo = now + (datetime)wait;
   if(!daily)
   {
      g_tokens = 0.0;
      datetime pp = now + (datetime)MathMin((double)wait, 120.0);
      if(g_pollPauseTo < pp) g_pollPauseTo = pp;           // the request bucket is shared with the poll
   }
   GlobalVariableSet("XAUGoldPro_PubPauseTo", (double)g_pubPauseTo);
   Print("NTFY 429 on ", kind, ": ", (daily ? "DAILY MESSAGE QUOTA reached (250/day per IP on ntfy.sh)" : "request rate limit"),
         ". ALL publishing paused for ", (long)(wait / 60), " min, until ", TimeToString(g_pubPauseTo, TIME_DATE | TIME_MINUTES),
         " GMT / ", PubDubai(g_pubPauseTo), " | Retry-After: ", (ra > 0 ? IntegerToString(ra) + " s" : "not sent"),
         " | published in last 24 h by this EA: ", PubCount24(now), " | polling keeps running");
}

bool PubAllowed(int cls, string kind, bool onNtfySh)
{
   datetime now = TimeGMT();
   if(now < g_pubPauseTo)
   {
      // trade messages may probe once per 2 min inside a pause; everything else waits
      if(cls == PUB_TRADE && now - g_lastTradeProbe >= 120) { g_lastTradeProbe = now; return true; }
      return false;
   }
   if(!onNtfySh) return true;
   int c = PubCount24(now);
   int budget = InpPublishBudget;
   if(budget < 20) budget = 20;
   if(budget > PUB_HARD_MAX - 20) budget = PUB_HARD_MAX - 20;
   int cap = (cls == PUB_TRADE ? PUB_HARD_MAX : budget);
   if(c >= cap)
   {
      if(now - g_lastPubNote >= 3600)
      {
         g_lastPubNote = now;
         Print("ntfy.sh publish budget reached (", c, " messages in the last 24 h, cap ", cap, " for ", (cls == PUB_TRADE ? "trade" : "status"),
               " messages). Skipping ", kind, " until older messages age out.");
      }
      return false;
   }
   return true;
}

//--- ntfy paid plan: access token helpers
string UrlOrigin(string u)
{
   int p = StringFind(u, "://");
   if(p < 0) return u;
   int s = StringFind(u, "/", p + 3);
   return (s < 0 ? u : StringSubstr(u, 0, s));
}

// "Authorization: Bearer ..." header line, only for requests to your own ntfy server (never to other sites)
string NtfyAuthHeader(string url)
{
   if(StringLen(InpNtfyToken) == 0) return "";
   string o = UrlOrigin(url);
   if(o == UrlOrigin(InpNtfyUrl) || (StringLen(InpStreamUrl) > 0 && o == UrlOrigin(InpStreamUrl)))
      return "Authorization: Bearer " + InpNtfyToken + "\r\n";
   return "";
}

// true only for the FREE public ntfy.sh (250 msgs/day). A token = paid plan = no free-tier throttling
bool NtfyFreeTier(string url)
{
   return (StringFind(url, "://ntfy.sh/") > 0 && StringLen(InpNtfyToken) == 0);
}

// The ONLY way the EA publishes to ntfy. Returns the HTTP code, or -2 when the gate skipped the message.
int PubPost(int cls, string kind, string url, string headers, int timeoutMs, char &post[], char &result[], string &resHeaders)
{
   bool onNtfySh = NtfyFreeTier(url);
   if(!PubAllowed(cls, kind, onNtfySh)) return -2;
   headers += NtfyAuthHeader(url);
   ResetLastError();
   int res = WebRequest("POST", url, headers, timeoutMs, post, result, resHeaders);
   if(onNtfySh) g_tokens -= 1.0;
   if(res == 200)
   {
      g_pub429 = 0;
      if(g_pubPauseTo > 0)
      {
         g_pubPauseTo = 0;
         GlobalVariableSet("XAUGoldPro_PubPauseTo", 0.0);
         Print("ntfy publishing works again (", kind, " accepted).");
      }
      if(onNtfySh)
      {
         int n = ArraySize(g_pubTimes);
         ArrayResize(g_pubTimes, n + 1);
         g_pubTimes[n] = TimeGMT();
         PubSave();
      }
   }
   else if(res == 429)
      PubOn429(kind, result, resHeaders);
   return res;
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   if(StringFind(InpNtfyUrl, "PUT_YOUR") >= 0)
   {
      Print("STOP: set InpNtfyUrl to your NEW long random ntfy topic (same one in the app).");
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpRequireSignature && StringLen(InpSecret) == 0)
   {
      Print("STOP: InpSecret is empty. Set the same webhook secret as in the app (or set InpRequireSignature=false for testing only).");
      return(INIT_PARAMETERS_INCORRECT);
   }

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFillingBySymbol(ResolveSymbol(InpDefaultSymbol));

   StreamLoadCounter();                 // today's ntfy publish count survives EA / MT5 restarts
   PubLoad();                           // v3.30: rolling 24 h publish log + any saved 429 pause
   LimitRebuildTracking();              // v3.12: keep watching pending orders left from before a restart / input change
   EventSetMillisecondTimer(250);       // v3.49: 250 ms for the Level Scalper trail; the bridge work still runs every InpPollSeconds
   g_bridgeLastMs = GetTickCount64();
   LoadGoldGates();
   LoadPairsState();
   Print("XAUGoldPro Bridge v3.64 gold-only started | Account type: ", AccountTypeText(),
         " | Signature required: ", (InpRequireSignature ? "YES" : "NO"),
         " | GOLD24-7 signal feed: ", (SigAllowed() ? "ON" : "OFF"), " | price stream: ", (StreamAllowed() ? "ON" : "OFF"),
         " | ntfy published (24 h): ", PubCount24(TimeGMT()), " | publishing paused until: ", (g_pubPauseTo > TimeGMT() ? PubDubai(g_pubPauseTo) : "no"),
         " | Gold trading: ", (g_goldTradingEnabled ? "ON" : "OFF"),
         " | Gold AI watcher: ", (g_aiWatcherEnabled ? "ON" : "OFF"),
         " | Default entry (app can override): ", (UseLimitEntry ? "LIMIT at app price (expiry " +
                        (LimitExpiryMinutes > 0 ? IntegerToString(LimitExpiryMinutes) + " min" : "GTC") +
                        ", max gap " + (LimitMaxGap > 0 ? DoubleToString(LimitMaxGap, 2) : "off") + ")" : "MARKET"));

   g_aiMinConf        = InpAiMinConfidence;
   g_aiLot            = (InpAiDefaultLot > 0 ? InpAiDefaultLot : InpDefaultLot);
   g_aiBreakevenEnabled = InpAiBreakevenEnabled;
   g_aiMaxPositions     = InpAiMaxPositions;
   if(g_aiMaxPositions < 1) g_aiMaxPositions = 1;
   if(g_aiMaxPositions > 10) g_aiMaxPositions = 10;
   InitAiIndicators();
   LbInitFromInputs();                  // v3.37 Level Bounce: inputs, then the last settings saved from the app
   StInitFromInputs();                  // v3.38 Small Trend limit / breakeven / trend filter + Level Bounce limit
   Print("Level Bounce (tag G): ", LbConfigText());
   Print("Small Trend / Level Bounce extras: ", StConfigText());
   NwInit();                            // v3.61 NEWS orders (tag NW)
   AfInitFromInputs();                  // v3.57 AMD + iFVG (tag F)
   BeAllInit();                         // v3.60 break-even at +1R
   ScInitFromInputs();                  // v3.49 Level Scalper (tag P): inputs, then the last settings saved from the app
   HrLoad();                            // v3.53 trading hours per method, as last sent by the app
   ScPaperLoad();
   Print("Level Scalper (tag P): ", ScConfigText());
   BtInit();                            // v3.42 daily backtest gates + last results
   EgCleanupStale();                    // v3.38 delete stale Small Trend / Level Bounce pending orders left from before a restart
   if((InpStreamPrices || InpSignalFeed) && !StreamAllowed() && !SigAllowed())
      Print("NOTE: price stream / signal feed are switched off on public ntfy.sh (they would use the 250 messages/day cap). Use a separate InpStreamUrl on your own server, or set InpAllowStreamOnNtfySh=true.");
   PollNtfyChannel(true);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   Print("XAUGoldPro Bridge stopped.");
}

void OnTimer()
{
   // v3.49: the timer ticks every 250 ms. The Level Scalper (trail + pending orders) runs every tick, the bridge work every InpPollSeconds.
   NwTick();                            // v3.61 NEWS orders first: nothing may delay them
   if(NwHot()) return;                  // 20 s before to 60 s after a release: no web requests (each can block for seconds)
   ScalpTick();
   HrCloseTick();                       // v3.53 close at the end of a method's trading hours (self-throttled to 2 s)
   ulong nowMs = GetTickCount64();
   int pollSec = (InpPollSeconds > 0 ? InpPollSeconds : 12);
   if(nowMs - g_bridgeLastMs < (ulong)pollSec * 1000) return;
   g_bridgeLastMs = nowMs;
   BridgeTimerTick();
}

void BridgeTimerTick()
{
   PollNtfyChannel(false);
   LimitTick();                         // v3.12: pending fills / expiry / stale cancels (cheap, no web requests)
   TagMapPrune();                       // v3.35: drop ticket-to-tag entries for closed tickets
   StreamTick();
   SigTick();
   AnaTick();                           // v3.41 Analyze chart bars, only after an ANALYZE request (max 1 message per tick)
   LiveBarsTick();                      // v3.43 just-closed bars at the candle close (lease from the app)
   BtTick();                            // v3.42 BTHIST bars (max 1 message per tick) + daily replay, ~150 ms slices
   SpecsTick();
   // Gold strategy (tag R) on the timer, before the gold M5 AI call.
   PairsTick();
   AiEvaluateClosed();
   LbEvaluate();                        // v3.37 Level Bounce (tag G), once per closed M5 bar
   AfEvaluate();                        // v3.57 AMD + iFVG (tag F), once per closed M15 bar
   ManageAiBreakeven();
   LbManagePositions(true);             // v3.37 Level Bounce max hold + optional breakeven
   StManageBE();                        // v3.38 Small Trend breakeven (default OFF)
   PkManageBE();                        // v3.48 Backtest Picks breakeven (beR from the app's order)
   BeAllManage();                       // v3.60 break-even at +1R for every other app / Analyze trade (switch from the app)
   EgMetaPrune();
   ThTick();                            // v3.54 trade history export (max 1 message per tick, only after a TRADEHIST request)
}

void OnTick()
{
   // Chart ticks are unused for entries. Gold strategy and gold AI are OnTimer-only.
   NwTick();                            // v3.61
   if(NwHot()) return;
   LiveBarsTick();                      // v3.43 cheap bar-time check (once per 0.7 s); a web request only when a bar just closed
   ManageAiBreakeven();
   LbManagePositions(false);            // breakeven only (max-hold closes run on the timer)
   StManageBE();
   PkManageBE();
   BeAllManage();
   ScalpTick();                         // v3.49 (self-throttled to 250 ms)
   ThTrackTick();                       // v3.54 best / worst price move of every open EA trade (for the history export)
}

//+------------------------------------------------------------------+
//| Account type: "DEMO" or "REAL" (contest counts as DEMO)          |
//+------------------------------------------------------------------+
string AccountTypeText()
{
   ENUM_ACCOUNT_TRADE_MODE mode = (ENUM_ACCOUNT_TRADE_MODE)AccountInfoInteger(ACCOUNT_TRADE_MODE);
   if(mode == ACCOUNT_TRADE_MODE_REAL) return "REAL";
   return "DEMO";
}

//+------------------------------------------------------------------+
//| Poll ntfy.sh JSON stream using since= cursor                     |
//+------------------------------------------------------------------+
void PollNtfyChannel(bool initialSync)
{
   if(!initialSync && TimeGMT() < g_pollPauseTo) return;     // after a 429: wait, don't make it worse
   // v3.24: estimated ntfy.sh request bucket is nearly empty -> skip this poll, it refills while we wait
   if(!initialSync && NtfyFreeTier(InpNtfyUrl) && g_tokens < 3.0) return;
   string cursor = "latest";
   if(initialSync)
      cursor = "12h";
   else if(g_lastMsgId != "")
      cursor = g_lastMsgId;

   string url = InpNtfyUrl + "/json?poll=1&since=" + cursor;
   char   post[], result[];
   string headers = "Accept: application/x-ndjson\r\nUser-Agent: XAUGoldPro-MT5/3.38\r\n" + NtfyAuthHeader(InpNtfyUrl);
   string resHeaders;

   ResetLastError();
   g_pollMade = true;
   int res = WebRequest("GET", url, headers, 4000, post, result, resHeaders);

   if(res == -1)
   {
      int err = GetLastError();
      if(err == 4014)
         Print("ERROR: Add https://ntfy.sh to Tools -> Options -> Expert Advisors -> Allow WebRequest!");
      else if(err != 1003)
         Print("WebRequest Error: ", err);
      return;
   }

   if(res == 429)
   {
      if(g_poll429 < 6) g_poll429++;
      g_pollOk = 0;
      g_tokens = 0.0;                                                  // the bucket is empty: let it refill
      // exponential back-off 30, 60, 120, 240, 300 s (v3.24); it decays one step per 5 good polls, not straight to zero
      double waitD = 30.0 * MathPow(2.0, (double)(g_poll429 - 1));
      if(waitD > 300.0) waitD = 300.0;
      int wait = (int)waitD;
      long raP = StringToInteger(PubHeaderValue(resHeaders, "retry-after"));
      if(raP > 0 && raP + 2 > wait) wait = (int)MathMin((double)raP + 2.0, 900.0);
      g_pollPauseTo = TimeGMT() + wait;
      if(g_pubPauseTo < g_pollPauseTo) g_pubPauseTo = g_pollPauseTo;   // v3.30: the request bucket is shared -> no publishing either
      Print("WARNING: ntfy.sh 429 on the poll. Pausing polling AND publishing for ", wait, " s (Retry-After: ", (raP > 0 ? IntegerToString(raP) + " s" : "not sent"), ").");
      return;
   }
   g_pollOk++;
   if(g_poll429 > 0 && g_pollOk >= 5) { g_poll429--; g_pollOk = 0; }

   if(res != 200 || ArraySize(result) == 0)
      return;

   string body = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
   string lines[];
   int count = StringSplit(body, '\n', lines);
   string syncCfg = "";   // v3.30: restart replays 12 h; only the NEWEST AI_CONFIG is applied

   for(int i = 0; i < count; i++)
   {
      string line = lines[i];
      StringTrimLeft(line);
      StringTrimRight(line);
      if(StringLen(line) < 10) continue;

      string msgId = ExtractJsonString(line, "id");
      string event = ExtractJsonString(line, "event");
      if(event != "message" || msgId == "") continue;

      if(msgId == g_lastMsgId) continue;
      g_lastMsgId = msgId;

      if(initialSync)
      {
         // Restart: still apply the latest PAIRS_CONFIG / AI_CONFIG on the topic.
         string syncPayload = ExtractJsonString(line, "message");
         if(syncPayload != "")
         {
            string act = ExtractJsonString(syncPayload, "action");
            StringToUpper(act);
            if(act == "AI_CONFIG")
               syncCfg = syncPayload;
         }
         continue;
      }

      string payload = ExtractJsonString(line, "message");
      if(payload != "")
         ProcessSignalPayload(payload);
   }
   if(initialSync && syncCfg != "")
      ProcessSignalPayload(syncCfg);
}

//+------------------------------------------------------------------+
//| Parse & execute XAUGoldPro commands                              |
//+------------------------------------------------------------------+
void ProcessSignalPayload(string json)
{
   string source = ExtractJsonString(json, "source");
   if(source == "MT5") return;   // our own ACK / PRICE / BARS messages are never commands

   string action = FirstNonEmptyString(json, "action", "type", "signal", "side");
   StringToUpper(action);

   // Harmless commands (acknowledge only)
   if(action == "CONNECT" || action == "PING" || action == "STATUS")
   {
      SendAckToApp("CONNECTED", "MT5 connected (" + AccountTypeText() + ")");
      return;
   }

   // v3.48: the app's "Test Gemini" button (harmless, unsigned, read-only; max 1 per 30 s): one tiny Gemini call, result as a phone alert
   if(action == "GEMINI_TEST")
   {
      HandleGeminiTest();
      return;
   }

   // App asks for the live chart (harmless, unsigned like CONNECT): stream for 5 minutes
   if(action == "STREAM")
   {
      if(StreamAllowed())
      {
         if(g_streamUntil <= TimeGMT()) g_lastBarsSent = 0;   // fresh viewer -> send history first
         g_streamUntil = TimeGMT() + 300;
      }
      if(ExtractJsonDouble(json, "tf") > 0) HandleSigFeedRequest(json);   // new app: STREAM also renews the signal feed
      return;
   }

   // v3.41: the app's Analyze tab asks for chart bars of the gold trade symbol (harmless, read-only, unsigned like SIGFEED)
   if(action == "ANALYZE")
   {
      AnaHandleRequest(json);
      return;
   }

   // v3.43: the app asks for the just-closed bars of its strategies' timeframes at every candle close (read-only, 70 min lease)
   if(action == "LIVEBARS")
   {
      LiveBarsHandleRequest(json);
      return;
   }

   // v3.42: the app's daily backtest asks for M5 bars it is missing (harmless, read-only, unsigned like ANALYZE)
   // v3.54: the app's Trade history export asks for closed trades from "from" (UTC s, 0 = all). Read-only, unsigned like BTHIST
   if(action == "TRADEHIST")
   {
      ThHandleRequest(json);
      return;
   }

   if(action == "BTHIST")
   {
      BtHistHandleRequest(json);
      return;
   }

   // App asks for GOLD24-7 signal bars (harmless, unsigned like CONNECT)
   if(action == "SIGFEED")
   {
      HandleSigFeedRequest(json);
      return;
   }

   if(action == "CLOSE" || action == "CLOSE_ALL")
   {
      // v3.45: CLOSE / CLOSE_ALL carry no signature, so anyone who can post to the topic could close everything.
      // Hard-disabled whatever InpAllowRemoteClose says. The signed CLOSE_TAG and BREAKEVEN still work.
      if(true)
      {
         Print("Remote ", action, " ignored: unsigned close commands are disabled in v3.45 (InpAllowRemoteClose = ", (InpAllowRemoteClose ? "true" : "false"), " is ignored).");
         return;
      }
      CloseAllPositions();
      int delPend = DeleteAllPendingOrders("close command from the app");   // v3.12: also cancel waiting limits
      SendAckToApp("CLOSED", "All EA positions closed" + (delPend > 0 ? " + " + IntegerToString(delPend) + " pending cancelled" : ""));
      return;
   }

   if(action == "PAIRS_CONFIG")
   {
      HandlePairsConfig(json);
      return;
   }

   if(action == "AI_CONFIG")
   {
      HandleAiConfig(json);
      return;
   }

   if(action == "BREAKEVEN")
   {
      HandleBreakeven(json);
      return;
   }

   if(action == "CLOSE_TAG")
   {
      HandleCloseTag(json);
      return;
   }

   if(action == "BUY" || action == "SELL")
   {
      HandleOrder(json, action);
      return;
   }
}

//+------------------------------------------------------------------+
//| Order: SL/TP are rebuilt from the REAL broker price               |
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Account-aware lot clamp: this symbol's VOLUME_MIN / STEP / MAX.  |
//| No standard-account contract size is assumed.                    |
//+------------------------------------------------------------------+
int VolumeDigitsFromStep(double step)
{
   if(step <= 0.0) return 2;
   int d = 0;
   double x = step;
   while(d < 8)
   {
      double r = MathRound(x);
      if(MathAbs(x - r) <= 1e-10 * MathMax(1.0, MathAbs(x))) break;
      x *= 10.0;
      d++;
   }
   return d;
}

double ClampLotForSymbol(string sym, double lot)
{
   if(sym == "" || !SymbolSelect(sym, true))
   {
      if(lot <= 0.0) lot = 0.01;
      return NormalizeDouble(lot, 2);
   }
   double minLot = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(lot <= 0.0) lot = (minLot > 0.0 ? minLot : 0.01);
   if(step > 0.0) lot = MathFloor(lot / step + 0.0000001) * step;
   if(minLot > 0.0 && lot < minLot - 0.0000001) lot = minLot;
   if(maxLot > 0.0 && lot > maxLot) lot = maxLot;
   return NormalizeDouble(lot, VolumeDigitsFromStep(step));
}

// Live spread in PRICE units from this account (XM micro or standard). Never assumes a point size.
double AccountSpreadPrice(string sym)
{
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   long   pts   = SymbolInfoInteger(sym, SYMBOL_SPREAD);
   if(pts > 0 && point > 0.0) return (double)pts * point;
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   if(bid > 0.0 && ask >= bid) return ask - bid;
   return 0.0;
}

// v3.32: every refused order leaves ONE clear Experts line ("ORDER REJECTED: ...") and, rate-limited, a REJECT message the app
// shows on the Connect tab. Replays of an order already handled (duplicate id / stale timestamp) are logged only.
string   g_lastRejectWhy  = "";
datetime g_lastRejectPost = 0;
string   g_lastRejectPostWhy = "";
int      g_rejectPostHour = -1;
int      g_rejectPostCount = 0;

void OrderReject(string why)
{
   Print("ORDER REJECTED: ", why);
   g_lastRejectWhy = why;
   if(StringFind(why, "duplicate id") == 0 || StringFind(why, "stale or future") == 0) return;
   datetime now = TimeGMT();
   if(now - g_lastRejectPost < 30) return;
   if(why == g_lastRejectPostWhy && now - g_lastRejectPost < 600) return;
   int hour = (int)(now / 3600);
   if(hour != g_rejectPostHour) { g_rejectPostHour = hour; g_rejectPostCount = 0; }
   if(g_rejectPostCount >= 12) return;          // never more than 12 REJECT messages per hour (ntfy.sh budget)
   g_rejectPostCount++;
   g_lastRejectPost = now;
   g_lastRejectPostWhy = why;
   string clean = why;
   StringReplace(clean, "\"", "'");
   StringReplace(clean, "\\", "/");
   if(StringLen(clean) > 160) clean = StringSubstr(clean, 0, 160);
   SendAckToApp("REJECT", clean);
}

bool HandleOrder(string json, string action)
{
   string id      = ExtractJsonString(json, "id");
   string rawSym  = ExtractJsonString(json, "symbol");
   string accType = ExtractJsonString(json, "accountType");
   double volume  = ExtractJsonDouble(json, "volume");
   double entry   = ExtractJsonDouble(json, "entry");
   double appSL   = ExtractJsonDouble(json, "stopLoss");
   double appTP   = ExtractJsonDouble(json, "takeProfit");
   long   ts      = (long)ExtractJsonDouble(json, "ts");
   int    layers  = (int)ExtractJsonDouble(json, "layers");     // LAYERS mode: identical positions (0/1 = one order)
   if(layers < 1) layers = 1;
   if(layers > 10) layers = 10;

   string canonical = id + "|" + action + "|" + rawSym + "|" + DoubleToString(volume, 2) + "|" +
                      DoubleToString(entry, 2) + "|" + DoubleToString(appSL, 2) + "|" +
                      DoubleToString(appTP, 2) + "|" + accType + "|" + IntegerToString(ts);
   if(layers > 1) canonical += "|L" + IntegerToString(layers);  // the layer count is signed too
   double lotStep     = (layers > 1) ? ExtractJsonDouble(json, "lotStep") : 0.0;      // optional lot increase per layer
   double layerMaxLot = ExtractJsonDouble(json, "layerMaxLot");
   if(lotStep > 0)
      canonical += "|S" + DoubleToString(lotStep, 2) + "|M" + DoubleToString(layerMaxLot, 2);
   // v3.13: the app's Limit Entry switch. LIMIT is signed ("|ELIMIT"); MARKET / absent add nothing,
   // so a LIMIT order can't be turned into MARKET (or back) without breaking the signature.
   string entryType = ExtractJsonString(json, "entryType");
   StringToUpper(entryType);
   if(entryType == "LIMIT") canonical += "|ELIMIT";

   string why = "";
   if(!ValidateEnvelope(json, id, accType, ts, canonical, why))
   {
      OrderReject(why);
      return false;
   }

   bool isBuy = (action == "BUY");

   bool   useLimit = UseLimitEntry;
   string modeSrc  = "bridge input UseLimitEntry";
   if(entryType == "LIMIT")       { useLimit = true;  modeSrc = "from app"; }
   else if(entryType == "MARKET") { useLimit = false; modeSrc = "from app"; }
   Print("Entry mode: ", (useLimit ? "LIMIT" : "MARKET"), " (", modeSrc, ")");
   // v3.50 (app 4.1.2, unsigned like tag): the app's entry is a BID-level price -> a BUY limit goes at entry + the live spread (it fills on
   // the ask); optional pullback ($ better than the signal price) and expiry (minutes) per order. Absent = the old behaviour / inputs.
   g_ordEntryRefBid = (ExtractJsonString(json, "entryRef") == "BID");
   g_ordLimitOffset = (StringFind(json, "\"limitOffset\":") >= 0) ? MathMax(0.0, MathMin(20.0, ExtractJsonDouble(json, "limitOffset"))) : 0.0;
   g_ordLimitExpiry = (StringFind(json, "\"limitExpiryMin\":") >= 0) ? (int)MathMax(1.0, MathMin(1440.0, ExtractJsonDouble(json, "limitExpiryMin"))) : 0;
   // v3.52 early cancel (app 4.3.0, unsigned like tag): runaway $ and cancel-on-opposite, stored per order when the limit is placed
   g_ordLimitRunaway = (StringFind(json, "\"limitRunaway\":") >= 0) ? MathMax(0.0, MathMin(50.0, ExtractJsonDouble(json, "limitRunaway"))) : 0.0;
   g_ordLimitCancelOpp = (StringFind(json, "\"limitCancelOpp\":") >= 0 && ExtractJsonDouble(json, "limitCancelOpp") > 0.5);
   LimitCancelOpposite(CleanTag(ExtractJsonString(json, "tag")), isBuy);   // before any later reject (max positions etc.)
   // v3.56 (app 4.9.0, unsigned like tag): Analyze Trade order. The owner wants every Analyze Trade signal taken: no Max SL, no per-method
   // stop caps, no per-method position caps, no method trading hours. Still checked: SL/TP sanity, max spread, max positions per direction.
   bool atOrder = (StringFind(json, "\"analyzeTrade\":") >= 0 && ExtractJsonDouble(json, "analyzeTrade") > 0.5);
   if(atOrder) Print("Analyze Trade order: Max SL, method stop caps, method position caps and method hours are not applied");
   // v3.53 trading hours of this method (app card "Trading hours"); covers app orders, EA Watcher (A), Gold R (R), Level Bounce (G)
   string hrWhy = "";
   if(!atOrder && !HrAllowed(CleanTag(ExtractJsonString(json, "tag")), hrWhy))
   {
      OrderReject(CleanTag(ExtractJsonString(json, "tag")) + " " + action + ": " + hrWhy);
      return false;
   }

   // Level sanity (same rule as the app): SL and TP on the correct side of entry
   if(entry <= 0 || appSL <= 0 || appTP <= 0 ||
      (isBuy  && !(appSL < entry && appTP > entry)) ||
      (!isBuy && !(appSL > entry && appTP < entry)))
   {
      OrderReject("invalid SL/TP levels. entry=" + DoubleToString(entry, 2) + " sl=" + DoubleToString(appSL, 2) + " tp=" + DoubleToString(appTP, 2));
      return false;
   }

   if(!atOrder && CleanTag(ExtractJsonString(json, "tag")) == "H" && InpBreakoutMaxRisk > 0 && MathAbs(entry - appSL) > InpBreakoutMaxRisk + 0.0001)
   {
      OrderReject("Breakout (H) stop distance " + DoubleToString(MathAbs(entry - appSL), 2) + " is above InpBreakoutMaxRisk " + DoubleToString(InpBreakoutMaxRisk, 2));
      return false;
   }

   if(!atOrder && CleanTag(ExtractJsonString(json, "tag")) == "E" && InpSmallTrendMaxRisk > 0 && MathAbs(entry - appSL) > InpSmallTrendMaxRisk + 0.0001)
   {
      OrderReject("Small Trend (E) stop distance " + DoubleToString(MathAbs(entry - appSL), 2) + " is above InpSmallTrendMaxRisk " + DoubleToString(InpSmallTrendMaxRisk, 2));
      return false;
   }

   // v3.47: global Max SL ($) for every tag (the app blocks these too; this also covers the EA's own EA Watcher / Gold R orders)
   if(!atOrder && g_maxSL > 0 && MathAbs(entry - appSL) > g_maxSL + 0.0001)
   {
      OrderReject("SKIPPED: SL $" + DoubleToString(MathAbs(entry - appSL), 1) + " > max $" + DoubleToString(g_maxSL, 0) + " (global Max SL)");
      return false;
   }

   string sym = ResolveSymbol(rawSym != "" ? rawSym : InpDefaultSymbol);
   if(!SymbolSelect(sym, true))
   {
      OrderReject("symbol not in Market Watch: " + sym);
      return false;
   }
   if(!SymbolIsGold(sym))
   {
      OrderReject("gold-only, ignoring " + (rawSym != "" ? rawSym : sym));
      return false;
   }
   if(!g_goldTradingEnabled)
   {
      Print("GOLD TRADING OFF: skipped new gold entry on ", sym, " (existing positions still managed)");
      OrderReject("gold trading is OFF in the EA (AI_CONFIG goldTrading / InpGoldTradingEnabled). Open the app so it pushes the config.");
      return false;
   }

   double ask      = SymbolInfoDouble(sym, SYMBOL_ASK);
   double bid      = SymbolInfoDouble(sym, SYMBOL_BID);
   double point    = SymbolInfoDouble(sym, SYMBOL_POINT);
   double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   int    digits   = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(tickSize <= 0) tickSize = point;
   if(ask <= 0 || bid <= 0)
   {
      OrderReject("no price for " + sym);
      return false;
   }
   trade.SetTypeFillingBySymbol(sym);

   double spread = ask - bid;
   if(spread <= 0.0) spread = AccountSpreadPrice(sym);
   if(InpMaxSpread > 0.0 && spread > InpMaxSpread)
   {
      OrderReject("spread " + DoubleToString(spread, digits) + " is above InpMaxSpread " + DoubleToString(InpMaxSpread, digits) + " on " + sym);
      return false;
   }

   double ref = isBuy ? ask : bid;
   double feedOffset = ref - entry;
   Print("Feed offset (broker - app entry): ", DoubleToString(feedOffset, 2));
   double devLimit = InpMaxEntryDeviation;
   // v3.56: Analyze Trade orders are taken at the broker price whatever the gap to the app entry (the owner wants every signal),
   // only refused when the broker price is already at / past the signal's SL or TP (the setup is over)
   if(atOrder && ((isBuy && (ref <= appSL || ref >= appTP)) || (!isBuy && (ref >= appSL || ref <= appTP))))
   {
      OrderReject("Analyze Trade: broker price " + DoubleToString(ref, digits) + " is already past the SL / TP of this signal");
      return false;
   }
   if(!atOrder && devLimit > 0 && MathAbs(feedOffset) > devLimit)
   {
      OrderReject("broker price is " + DoubleToString(MathAbs(feedOffset), 2) + " away from the app entry (InpMaxEntryDeviation " + DoubleToString(devLimit, 2) + ")");
      return false;
   }

   // v3.11: use the app's EXACT SL/TP prices (no re-anchoring to the fill price).
   // They are only pushed out if the broker would reject them (stops level / wrong side).
   double appSLn = NormalizePriceToTick(appSL, tickSize, digits);
   double appTPn = NormalizePriceToTick(appTP, tickSize, digits);

   // Lot normalisation: this account's VOLUME_MIN / STEP / MAX (XM micro or standard). InpMaxLot stays a hard cap.
   double lot = (volume > 0) ? volume : InpDefaultLot;
   double lotIn = lot;
   lot = ClampLotForSymbol(sym, lot);
   if(MathAbs(lot - lotIn) > 1e-8)
      Print("Lot adjusted for ", sym, " from ", DoubleToString(lotIn, 4), " to ", DoubleToString(lot, 4),
            " (account volume min/step/max)");
   double minLot = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(InpMaxLot > 0 && lot > InpMaxLot)
   {
      OrderReject("lot " + DoubleToString(lot, 2) + " is above InpMaxLot " + DoubleToString(InpMaxLot, 2));
      return false;
   }

   double sl = appSLn, tp = appTPn;
   string preNote = "";
   ClampStopsToBroker(sym, isBuy, sl, tp, tickSize, digits, preNote);

   Print("Order -> ", action, " ", sym, " lot:", DoubleToString(lot, 2), " ref:", DoubleToString(ref, digits),
         " app entry:", DoubleToString(entry, digits),
         " SL:", DoubleToString(sl, digits), " TP:", DoubleToString(tp, digits),
         " spread ", DoubleToString(spread, digits),
         " (limit ", DoubleToString(InpMaxSpread, digits), ")",
         (preNote != "" ? " (pre-send adjust: " + preNote + ")" : " (exact app levels)"));

   string cmt = OrderCommentForTag(ExtractJsonString(json, "tag"));   // XAUGoldPro-N / -S / -B / -L / -P / -R / -A

   // Max open positions per strategy, enforced by the EA itself (the app's count is only an estimate).
   // L (Layers / Fast Layers) = one batch at a time: all layers share the tag, so any open L position blocks a new batch.
   // A (AI) is counted per symbol (open + pending) by magic + symbol, not only by a still-intact comment (v3.35).
   // Cap comes from the order, else InpAiMaxPositions / last AI_CONFIG (1-10). Layered AI: one batch at a time, batch may not exceed the cap.
   string capTag = CleanTag(ExtractJsonString(json, "tag"));
   if(g_afOnly && capTag != "F")                    // v3.58: AMD + iFVG is the only entry strategy
   {
      OrderReject("refused: AMD + iFVG is set as the only entry strategy (AMD only ON)");
      return false;
   }
   // v3.48: Backtest Picks carry "beR" (break-even trigger in R of the order's own stop; 0 = off). Kept per tag (survives a restart).
   if(IsPickTag(capTag) && StringFind(json, "\"beR\":") >= 0)
   {
      double beR = ExtractJsonDouble(json, "beR");
      if(beR < 0) beR = 0;
      if(beR > 10) beR = 10;
      GlobalVariableSet("XAUGoldPro_PKBE_" + capTag, beR);
   }
   // v3.38 Small Trend trend filter: the app sends the H1 / M30 bias (-1/0/1) with each tag-E order; block here when the switch is ON
   if(capTag == "E" && StringFind(json, "\"h1Bias\":") >= 0 &&
      EgTrendBlocks(isBuy ? 1 : -1, (int)ExtractJsonDouble(json, "h1Bias"), (int)ExtractJsonDouble(json, "m30Bias"), g_stTrend))
   {
      OrderReject("Small Trend (E) skipped: H1/M30 trend is against this " + action + " (trend filter ON)");
      return false;
   }
   if(capTag != "" && !atOrder)                     // v3.56: Analyze Trade orders have no per-method cap
   {
      int cap = (int)ExtractJsonDouble(json, "maxPositions");
      if(capTag == "L") cap = 1;
      if(capTag == "H") cap = 1;                       // v3.33 Breakout: one position at a time, enforced here
      if(capTag == "A")
      {
         if(cap < 1) cap = g_aiMaxPositions;
         if(cap < 1) cap = 1;
         if(cap > 10) cap = 10;
         int openNow = CountOurAiExposure(sym);
         Print("open AI positions = ", openNow, " / max ", cap);
         if(openNow >= cap || (layers > 1 && (openNow > 0 || openNow + layers > cap)))
         {
            OrderReject(IntegerToString(openNow) + " open " + cmt + " position(s) already (max " + IntegerToString(cap) + " for this strategy)");
            return false;
         }
      }
      else if(capTag == "E" || capTag == "G")
      {
         // v3.36 Small Trend (E) / v3.37 Level Bounce (G): own 1-10 cap from the order (app stepper), else the input;
         // counted per symbol by magic + tag evidence.
         if(cap < 1) cap = (capTag == "E" ? InpSmallTrendMaxPositions : g_lbMaxPos);
         if(cap < 1) cap = 1;
         if(cap > 10) cap = 10;
         int openNow = CountOurTagExposure(sym, capTag);
         Print("open ", (capTag == "E" ? "Small Trend (E)" : "Level Bounce (G)"), " positions = ", openNow, " / max ", cap);
         if(openNow >= cap)
         {
            OrderReject(IntegerToString(openNow) + " open " + cmt + " position(s) already (max " + IntegerToString(cap) + " for this strategy)");
            return false;
         }
      }
      else
      {
         if(cap > 4) cap = 4;
         if(cap >= 1)
         {
            int openNow = CountOurPositions(sym, capTag);
            if(capTag == "R") openNow += CountOurPending(sym, capTag);
            if(openNow >= cap)
            {
               OrderReject(IntegerToString(openNow) + " open " + cmt + " position(s) already (max " + IntegerToString(cap) + " for this strategy)");
               return false;
            }
         }
      }
   }

   // v3.45 ONE combined cap: open gold positions + pending orders of this EA in this direction, every tag (app orders
   // and the EA's own trades: EA Watcher A, Small Trend E, strategy R, ...). A layered batch must fit as a whole.
   {
      int sdCap = SameDirCap();
      if(sdCap > 0)
      {
         int sdNow = CountOurGoldSameDir(isBuy);
         if(sdNow + layers > sdCap)
         {
            OrderReject(IntegerToString(sdNow) + " open/pending gold " + (isBuy ? "BUY" : "SELL") + " position(s) already, max " +
                        IntegerToString(sdCap) + " per direction (all strategies, app + EA)" + (layers > 1 ? ", batch of " + IntegerToString(layers) : ""));
            return false;
         }
      }
   }

   // v3.38 Small Trend (E) / Level Bounce (G) limit entries (switch OFF = nothing here, the paths below are unchanged).
   // Pending orders of these tags count toward the positions cap above (CountOurTagExposure).
   if(capTag == "E" || capTag == "G")
   {
      int er = TryEgLimit(json, capTag, sym, isBuy, entry, appSL, lot, tickSize, digits, cmt);
      if(er == 1) return true;
      if(er < 0) { OrderReject("limit entry skipped (" + cmt + "), see the Experts log line above"); return false; }
      if(er == 0) useLimit = false;                    // price already at / through the limit: market below
   }

   // v3.12/v3.13: LIMIT entry (OFF = the v3.11 market path below, unchanged)
   if(useLimit)
   {
      double gap = MathAbs(ref - entry);
      double gapLimit = LimitMaxGap;
      if(gapLimit > 0 && gap > gapLimit)
      {
         OrderReject("LIMIT skipped: broker price " + DoubleToString(ref, digits) + " is " + DoubleToString(gap, 2) +
                     " away from the app entry " + DoubleToString(entry, digits) + " (LimitMaxGap " + DoubleToString(gapLimit, 2) + ")");
         return false;
      }
      // one waiting batch per strategy: pending orders count toward the slot (all layers of a batch share the tag)
      if(!LimitSlotFree(sym, isBuy, cmt)) { OrderReject("LIMIT slot busy: a pending " + cmt + " order is already waiting"); return false; }

      string fbReason = "";
      int lr = TryLimitBatch(sym, action, isBuy, entry, appSLn, appTPn, lot, layers, lotStep, layerMaxLot,
                             step, maxLot, tickSize, digits, cmt, fbReason);
      if(lr != 0)                                      // 1 = pending placed, -1 = skipped (already logged)
      {
         if(lr < 0) OrderReject("LIMIT batch skipped (" + cmt + "), see the Experts log line above");
         return (lr > 0);
      }
      Print("MARKET FALLBACK: ", fbReason);
      ask = SymbolInfoDouble(sym, SYMBOL_ASK);
      bid = SymbolInfoDouble(sym, SYMBOL_BID);
      sl = appSLn; tp = appTPn; preNote = "";
      ClampStopsToBroker(sym, isBuy, sl, tp, tickSize, digits, preNote);
   }

   string info = "";
   int opened = 0;
   double baseLot = lot;
   for(int layer = 0; layer < layers; layer++)
   {
      if(layer > 0 && lotStep > 0)
      {
         // next layer = previous + step, capped (app's max lot per order, symbol max, InpMaxLot)
         lot = baseLot + layer * lotStep;
         if(layerMaxLot > 0 && lot > layerMaxLot) lot = MathMax(layerMaxLot, baseLot);
         if(step > 0) lot = MathFloor(lot / step + 0.0000001) * step;
         if(lot > maxLot) lot = maxLot;
         if(InpMaxLot > 0 && lot > InpMaxLot) lot = InpMaxLot;
         if(lot < baseLot) lot = baseLot;
         lot = NormalizeDouble(lot, 2);
      }
      if(layer > 0)
      {
         Sleep(300);                                   // small gap between layers
         ask = SymbolInfoDouble(sym, SYMBOL_ASK);
         bid = SymbolInfoDouble(sym, SYMBOL_BID);
         ref = isBuy ? ask : bid;
         sl = appSLn; tp = appTPn;
         preNote = "";
         ClampStopsToBroker(sym, isBuy, sl, tp, tickSize, digits, preNote);
      }
      bool ok = isBuy ? trade.Buy(lot, sym, ask, sl, tp, cmt)
                      : trade.Sell(lot, sym, bid, sl, tp, cmt);

      // v3.45: a "not OK" result can still have filled on the server. Fill evidence (a deal, filled volume, DONE /
      // DONE_PARTIAL) = treat as filled, never send again. Retry without SL/TP (then modify) ONLY for an invalid-stops
      // rejection with no fill evidence; anything else = ORDER FAILED (no retry), so a fill can never be duplicated.
      if(!ok)
      {
         uint rc0 = trade.ResultRetcode();
         bool filled0 = (trade.ResultDeal() > 0 || trade.ResultVolume() > 0 || rc0 == TRADE_RETCODE_DONE || rc0 == TRADE_RETCODE_DONE_PARTIAL);
         if(filled0)
         {
            Print("Order reported ", rc0, " (", trade.ResultRetcodeDescription(), ") but the broker shows a fill: treated as filled, not sent again");
            ok = true;
         }
         else if(rc0 == TRADE_RETCODE_INVALID_STOPS)
         {
            Print("Inline SL/TP rejected (", rc0, "). Retrying without SL/TP, then modifying...");
            ok = isBuy ? trade.Buy(lot, sym, ask, 0.0, 0.0, cmt)
                       : trade.Sell(lot, sym, bid, 0.0, 0.0, cmt);
            if(!ok)
            {
               uint rc1 = trade.ResultRetcode();
               if(trade.ResultDeal() > 0 || trade.ResultVolume() > 0 || rc1 == TRADE_RETCODE_DONE || rc1 == TRADE_RETCODE_DONE_PARTIAL) ok = true;
            }
         }
      }

      if(!ok)
      {
         Print("ORDER FAILED (no retry): ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
         g_lastRejectWhy = "broker refused: " + IntegerToString((int)trade.ResultRetcode()) + " " + trade.ResultRetcodeDescription();
         break;
      }

      // v3.11: make sure the position carries the app's EXACT SL/TP (normalized to digits)
      Sleep(250);
      double finalSL = 0.0, finalTP = 0.0;
      double fill = EnforceAppLevels(sym, isBuy, entry, appSLn, appTPn, tickSize, digits,
                                     trade.ResultOrder(), trade.ResultDeal(), finalSL, finalTP);
      opened++;
      // v3.45: partial fill = log loudly, report the real filled volume, send no further layers
      double filledVol = trade.ResultVolume();
      bool partial = (trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL || (filledVol > 0 && filledVol < lot - 1e-8));
      if(partial)
      {
         Print("PARTIAL FILL: ", DoubleToString(filledVol, 2), " of ", DoubleToString(lot, 2), " lot filled on ", sym,
               (layers > 1 ? "; the remaining layers are NOT sent" : ""));
         lot = filledVol;
      }

      info = action + " " + DoubleToString(lot, 2) + " " + sym +
             " @ " + DoubleToString(fill > 0 ? fill : trade.ResultPrice(), digits) +
             " | SL: " + DoubleToString(finalSL, digits) +
             " | TP: " + DoubleToString(finalTP, digits);
      Print("SUCCESS", (layers > 1 ? " (layer " + IntegerToString(layer + 1) + "/" + IntegerToString(layers) + ")" : ""), ": ", info);
      TagMapRememberOpen(sym, capTag);
      ulong fillTk = trade.ResultOrder();
      if(fillTk == 0) fillTk = trade.ResultDeal();
      SendFillAckToApp(fillTk, action, sym, lot,
                       (fill > 0 ? fill : trade.ResultPrice()), finalSL, finalTP, cmt);
      if(partial) break;
   }
   if(opened == 0)
   {
      OrderReject(g_lastRejectWhy != "" ? g_lastRejectWhy : "no position was opened");
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| v3.11: push SL/TP out ONLY if the broker would reject them        |
//| (closer than SYMBOL_TRADE_STOPS_LEVEL / freeze level, or already  |
//| on the wrong side of the current price). Returns true if changed. |
//+------------------------------------------------------------------+
bool ClampStopsToBroker(string sym, bool isBuy, double &sl, double &tp,
                        double tickSize, int digits, string &note)
{
   double point  = SymbolInfoDouble(sym, SYMBOL_POINT);
   double bid    = SymbolInfoDouble(sym, SYMBOL_BID);
   double ask    = SymbolInfoDouble(sym, SYMBOL_ASK);
   long   lvlPts = MathMax(SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL),
                           SymbolInfoInteger(sym, SYMBOL_TRADE_FREEZE_LEVEL));
   double minDist = (double)lvlPts * point + tickSize;   // one tick of margin
   bool changed = false;
   note = "";
   if(bid <= 0 || ask <= 0) return false;

   // A BUY position closes at BID, a SELL position closes at ASK
   double closePx = isBuy ? bid : ask;
   if(sl > 0)
   {
      double lim = isBuy ? closePx - minDist : closePx + minDist;
      if((isBuy && sl > lim) || (!isBuy && sl < lim))
      {
         double old = sl;
         sl = NormalizePriceToTick(lim, tickSize, digits);
         // make sure rounding did not bring it back inside the limit
         if(isBuy && sl > lim)  sl = NormalizePriceToTick(sl - tickSize, tickSize, digits);
         if(!isBuy && sl < lim) sl = NormalizePriceToTick(sl + tickSize, tickSize, digits);
         note += "SL " + DoubleToString(old, digits) + "->" + DoubleToString(sl, digits) + " ";
         changed = true;
      }
   }
   if(tp > 0)
   {
      double lim = isBuy ? closePx + minDist : closePx - minDist;
      if((isBuy && tp < lim) || (!isBuy && tp > lim))
      {
         double old = tp;
         tp = NormalizePriceToTick(lim, tickSize, digits);
         if(isBuy && tp < lim)  tp = NormalizePriceToTick(tp + tickSize, tickSize, digits);
         if(!isBuy && tp > lim) tp = NormalizePriceToTick(tp - tickSize, tickSize, digits);
         note += "TP " + DoubleToString(old, digits) + "->" + DoubleToString(tp, digits) + " ";
         changed = true;
      }
   }
   if(changed)
      note += "(price " + DoubleToString(closePx, digits) + ", min distance " + DoubleToString(minDist, digits) + ")";
   return changed;
}

//+------------------------------------------------------------------+
//| v3.11: find the new position and make its SL/TP EXACTLY the app's |
//| levels. Returns the fill price (0 if the position was not found). |
//+------------------------------------------------------------------+
double EnforceAppLevels(string sym, bool isBuy, double appEntry, double appSL, double appTP,
                        double tickSize, int digits, ulong orderTicket, ulong dealTicket,
                        double &finalSL, double &finalTP)
{
   finalSL = 0.0; finalTP = 0.0;
   ulong ticket = 0;
   // The position can take a moment to appear after the deal; retry the lookup.
   for(int look = 0; look < 4 && ticket == 0; look++)
   {
      if(look > 0) Sleep(250);
      // 1) exact: position id from the deal
      if(dealTicket > 0 && HistoryDealSelect(dealTicket))
      {
         ulong posId = (ulong)HistoryDealGetInteger(dealTicket, DEAL_POSITION_ID);
         if(posId > 0 && PositionSelectByTicket(posId)) { ticket = posId; break; }
      }
      // 2) hedging accounts: position ticket == opening order ticket
      if(orderTicket > 0 && PositionSelectByTicket(orderTicket)) { ticket = orderTicket; break; }
      // v3.45: no "newest position on this symbol" guess any more (it could be another strategy's trade)
   }

   if(ticket == 0 || !PositionSelectByTicket(ticket))
   {
      Print("WARNING: the new position could not be identified by its deal / order ticket, so its SL/TP and tag were NOT touched. Check MT5 now (it may have no stop loss).");
      return 0.0;
   }

   double fill  = PositionGetDouble(POSITION_PRICE_OPEN);
   double curSL = PositionGetDouble(POSITION_SL);
   double curTP = PositionGetDouble(POSITION_TP);

   double newSL = NormalizePriceToTick(appSL, tickSize, digits);
   double newTP = NormalizePriceToTick(appTP, tickSize, digits);
   string note = "";
   bool adjusted = ClampStopsToBroker(sym, isBuy, newSL, newTP, tickSize, digits, note);

   // slippage vs the app's entry: positive = worse for you, negative = better
   double slip = isBuy ? fill - appEntry : appEntry - fill;

   bool ok = true;
   if(!(MathAbs(newSL - curSL) < tickSize * 0.5 && MathAbs(newTP - curTP) < tickSize * 0.5))
   {
      // Retry the modify; if it still fails and the position has NO stop loss, close it
      // instead of leaving it unprotected (same safety rule as v3.10).
      ok = false;
      for(int attempt = 0; attempt < 3 && !ok; attempt++)
      {
         if(attempt > 0)
         {
            Sleep(500);
            // price may have moved: re-check against the broker limits from the app's levels
            newSL = NormalizePriceToTick(appSL, tickSize, digits);
            newTP = NormalizePriceToTick(appTP, tickSize, digits);
            string n2 = "";
            if(ClampStopsToBroker(sym, isBuy, newSL, newTP, tickSize, digits, n2)) { adjusted = true; note = n2; }
         }
         if(trade.PositionModify(ticket, newSL, newTP))
            ok = true;
         else
            Print("PositionModify (set app SL/TP) failed: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
      }
   }

   if(PositionSelectByTicket(ticket))
   {
      finalSL = PositionGetDouble(POSITION_SL);
      finalTP = PositionGetDouble(POSITION_TP);
   }

   Print("FILL #", ticket, " | requested entry ", DoubleToString(appEntry, digits),
         " | fill ", DoubleToString(fill, digits),
         " | slippage ", DoubleToString(slip, digits), (slip > 0 ? " (worse)" : (slip < 0 ? " (better)" : "")),
         " | app SL ", DoubleToString(appSL, digits), " TP ", DoubleToString(appTP, digits),
         " | final SL ", DoubleToString(finalSL, digits), " TP ", DoubleToString(finalTP, digits),
         (adjusted ? " | ADJUSTED for broker stops level: " + note : " | exact app levels"));

   if(!ok && PositionSelectByTicket(ticket) && PositionGetDouble(POSITION_SL) == 0.0)
   {
      Print("SAFETY: could not set a stop loss on ticket #", ticket, " -> closing it.");
      if(!trade.PositionClose(ticket))
         Print("SAFETY CLOSE FAILED: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription(),
               ". CLOSE ticket #", ticket, " MANUALLY (no stop loss).");
      else
         SendAckToApp("CLOSED", "Position closed: broker rejected its stop loss");
   }
   return fill;
}

ulong LatestPositionTicket(string sym)
{
   ulong latest = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == sym &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
      {
         if(t > latest) latest = t;
      }
   }
   return latest;
}

//+------------------------------------------------------------------+
//| Strategy tag in the order comment (N/S/B/L/P app gold, R/A VPS pairs)
//+------------------------------------------------------------------+
string CleanTag(string tag)
{
   StringToUpper(tag);
   // R = VPS strategy auto, A = VPS AI Watcher (must stay distinct so they don't share a slot)
   // X = the app's Pro strategies tab (Silver Bullet, Unicorn, Turtle Soup, AMD, Wyckoff, QM, SMC): own slot, own breakeven
   // H = v3.33 Breakout mode (Donchian 20, 5M/15M/30M): own slot, one position, no breakeven
   // G = v3.37 Level Bounce (EA-side, 5M/15M S/R bounce): own slot, 1-10 positions per symbol, max hold
   // E = v3.36 Small Trend (5M+15M trend agree, ADX, 10-bar swing break): own slot, 1-10 positions per symbol, no breakeven
   // I V M D T C = v3.42 the app's six simple strategies (RSI, Volume, Momentum, Simple Breakout, Trend, EMA 9 Cross): own slots, cap from the order (1-4)
   if(tag == "N" || tag == "S" || tag == "B" || tag == "L" || tag == "P" || tag == "R" || tag == "A" || tag == "X" || tag == "H" || tag == "E" || tag == "G") return tag;
   if(tag == "I" || tag == "V" || tag == "M" || tag == "D" || tag == "T" || tag == "C") return tag;
   // 1 2 3 4 5 = v3.44 the app's structure / trend strategies (Structure D1+H1, Structure 30M, Structure D1>M15, PSAR + EMA200 H4,
   // Supertrend H4): own slots, cap from the order (1)
   if(tag == "1" || tag == "2" || tag == "3" || tag == "4" || tag == "5") return tag;
   // J K Q = v3.46 the app's three morning setups (Morning Fade 3h, Tokyo 30-min follow, Stretch fade from 00:00): own slots, cap from the order (1),
   // no breakeven. They are closed by the app's signed CLOSE_TAG at their time exit (04:00-11:00 Dubai window). W is NOT whitelisted: watch-only tags never trade.
   if(tag == "J" || tag == "K" || tag == "Q") return tag;
   // F = v3.57 AMD + iFVG (EA-side, 15M): own slot, cap from the order (1-4). (The app's old Fast Layers "F" always went out as L.)
   if(tag == "F") return tag;
   if(IsTwoLetterTag(tag)) return tag;   // v3.61: these came back as "" before, so their trades were logged as MANUAL / no tag
   // v3.48: 0 6 7 8 9 O Z Y U (+ I T, already whitelisted above) = the app's BACKTEST PICKS (app 4.0.0): EMA 50/100 [0], $30-$50 trend move [6], Higher-Low / Lower-High [7],
   // Inside-bar [8], Engulfing [9], Order block [O], Market stretch [Z], S/R bounce [Y], RSI fade [U]. Own slots, cap from the order (1-4),
   // optional EA-side break-even from the order's "beR" (PkManageBE).
   if(IsPickTag(tag)) return tag;
   return "";
}
// v3.61: Analyze Trade methods (app 4.9.0 / 4.14.0): DN Donchian 96, FL Flag, BR Break & Retest, TE 4H trend + EMA 9/21, LO London ORB,
// NO NY ORB, CE FVG 50%, TR Triangle, v3.64: NF NY False Break, GF Gold Fix False Break. NW = NEWS orders (placed by this EA).
bool IsTwoLetterTag(string tag)
{
   return (tag == "DN" || tag == "FL" || tag == "BR" || tag == "TE" || tag == "LO" || tag == "NO" || tag == "CE" || tag == "TR" || tag == "NW" || tag == "NF" || tag == "GF");
}
// The tag part of an order comment "XAUGoldPro-<tag>": two letters when they are a known two-letter tag, else one.
string TagPart(string c)
{
   string two = StringSubstr(c, 11, 2);
   StringToUpper(two);
   return (IsTwoLetterTag(two) ? two : StringSubstr(c, 11, 1));
}
bool IsPickTag(string tag)
{
   // I and T: reused by the picks Momentum Thrust / Pullback Scalp (the old RSI cross / EMA Trend were removed in app 3.2.39)
   // 2: Asia Sweep (app 4.4.0) reuses the tag of the removed Structure 30M (app 3.2.39)
   return (tag == "0" || tag == "2" || tag == "6" || tag == "7" || tag == "8" || tag == "9" || tag == "O" || tag == "Z" || tag == "Y" || tag == "U" || tag == "I" || tag == "T");
}
string OrderCommentForTag(string tag)
{
   tag = CleanTag(tag);
   return (tag == "") ? "XAUGoldPro" : "XAUGoldPro-" + tag;
}
// Strategy tag of the selected position ("" = untagged / comment changed by the broker)
string PositionTag()
{
   string c = PositionGetString(POSITION_COMMENT);
   if(StringFind(c, "XAUGoldPro-") != 0) return "";
   return CleanTag(TagPart(c));
}

// Open positions of this EA on this symbol that carry this strategy tag
//--- v3.45 combined same-direction cap ------------------------------------------------------
#define LB_REMOVED true                // v3.45: Level Bounce (tag G) removed: never evaluated, never trades
int g_sameDirApp = -1;                 // last value from the app (AI_CONFIG sameDirMax, 1-10); -1 = none yet
int SameDirCap()
{
   int top = InpMaxSameDirTotal;
   if(top <= 0) return 0;              // off
   if(top > 10) top = 10;
   int v = (g_sameDirApp >= 1 ? g_sameDirApp : top);
   if(v > top) v = top;
   return v;
}
// Our open gold positions + pending orders (magic + XAUGoldPro comment) in one direction, any gold symbol, any tag.
int CountOurGoldSameDir(bool isBuy)
{
   int n = 0;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
   {
      ulong tk = PositionGetTicket(k);
      if(tk == 0) continue;
      if(!SymbolIsGold(PositionGetString(POSITION_SYMBOL))) continue;
      if(!IsOurPosition()) continue;
      bool b = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      if(b == isBuy) n++;
   }
   for(int k = OrdersTotal() - 1; k >= 0; k--)
   {
      ulong tk = OrderGetTicket(k);
      if(tk == 0) continue;
      if(!SymbolIsGold(OrderGetString(ORDER_SYMBOL))) continue;
      if(!IsOurOrder()) continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      bool b = (ot == ORDER_TYPE_BUY_LIMIT || ot == ORDER_TYPE_BUY_STOP || ot == ORDER_TYPE_BUY_STOP_LIMIT);
      bool sl = (ot == ORDER_TYPE_SELL_LIMIT || ot == ORDER_TYPE_SELL_STOP || ot == ORDER_TYPE_SELL_STOP_LIMIT);
      if(!b && !sl) continue;
      if(b == isBuy) n++;
   }
   return n;
}
// AI_CONFIG "sameDirMax" (unsigned like goldLot). Absent = keep. Survives an EA restart.
void SdApplyConfigFromJson(string json)
{
   if(StringFind(json, "\"sameDirMax\":") < 0) return;
   int v = (int)ExtractJsonDouble(json, "sameDirMax");
   if(v < 1) v = 1;
   if(v > 10) v = 10;
   if(v == g_sameDirApp) return;
   g_sameDirApp = v;
   GlobalVariableSet("XAUGoldPro_SameDirMax", (double)v);
   Print("SAME-DIRECTION CAP SYNCED -> app ", v, ", InpMaxSameDirTotal ", InpMaxSameDirTotal, ", used ", SameDirCap());
}

int CountOurPositions(string sym, string tag)
{
   int n = 0;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
   {
      ulong tk = PositionGetTicket(k);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != sym) continue;
      if(!IsOurPosition()) continue;
      if(PositionTag() == tag) n++;
   }
   return n;
}

// Pending (limit/stop) orders of this EA on this symbol that carry this strategy tag
int CountOurPending(string sym, string tag)
{
   int n = 0;
   for(int k = OrdersTotal() - 1; k >= 0; k--)
   {
      ulong tk = OrderGetTicket(k);
      if(tk == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != sym) continue;
      if(!IsOurOrder()) continue;
      string c = OrderGetString(ORDER_COMMENT);
      if(StringFind(c, "XAUGoldPro-") != 0) continue;
      if(CleanTag(TagPart(c)) == tag) n++;
   }
   return n;
}


// v3.35: AI exposure is counted by this EA's magic + symbol, so a broker-rewritten
// comment cannot hide an AI position. Intact comments for other tags are never counted
// as AI. If the comment is gone, a ticket-to-tag map (MT5 GlobalVariables, survives
// restarts) is used; if there is no memory either, the position is counted as AI
// (safer: block a new entry rather than stack).
#define TAGMAP_PREFIX "XAUGoldPro_Tag_"

bool AccountIsNetting()
{
   return ((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
}

string TagFromComment(string c)
{
   if(StringFind(c, "XAUGoldPro-") != 0) return "";
   return CleanTag(TagPart(c));
}

void RememberPosTag(ulong ticket, string tag)
{
   if(ticket == 0) return;
   tag = CleanTag(tag);
   int ch = (tag == "" ? 45 : (int)StringGetCharacter(tag, 0));   // 45 = '-'
   if(StringLen(tag) == 2) ch += 256 * (int)StringGetCharacter(tag, 1);   // v3.61 two-letter tags
   GlobalVariableSet(TAGMAP_PREFIX + IntegerToString(ticket), (double)ch);
}

string RecallPosTag(ulong ticket)
{
   if(ticket == 0) return "";
   string name = TAGMAP_PREFIX + IntegerToString(ticket);
   if(!GlobalVariableCheck(name)) return "";
   int ch = (int)GlobalVariableGet(name);
   if(ch <= 0 || ch == 45) return "";
   if(ch >= 256) return CleanTag(CharToString((uchar)(ch % 256)) + CharToString((uchar)(ch / 256)));   // v3.61
   return CleanTag(CharToString((uchar)ch));
}

void TagMapRememberOpen(string sym, string tag)
{
   tag = CleanTag(tag);
   ulong o = trade.ResultOrder();
   ulong d = trade.ResultDeal();
   ulong p = 0;
   if(o > 0 && PositionSelectByTicket(o)) p = o;
   if(p == 0 && d > 0 && HistoryDealSelect(d))
      p = (ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID);
   if(p == 0)
   {
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != sym) continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
         p = tk;
         break;
      }
   }
   RememberPosTag(o, tag);
   RememberPosTag(d, tag);
   if(p > 0)
   {
      RememberPosTag(p, tag);
      if(PositionSelectByTicket(p))
         RememberPosTag((ulong)PositionGetInteger(POSITION_IDENTIFIER), tag);
   }
}

void TagMapPrune()
{
   int n = GlobalVariablesTotal();
   for(int i = n - 1; i >= 0; i--)
   {
      string name = GlobalVariableName(i);
      if(StringFind(name, TAGMAP_PREFIX) != 0) continue;
      ulong tk = (ulong)StringToInteger(StringSubstr(name, StringLen(TAGMAP_PREFIX)));
      if(tk == 0) { GlobalVariableDel(name); continue; }
      bool live = false;
      if(PositionSelectByTicket(tk)) live = true;
      if(!live)
      {
         for(int k = PositionsTotal() - 1; k >= 0 && !live; k--)
         {
            ulong pt = PositionGetTicket(k);
            if(pt == 0) continue;
            if(pt == tk || (ulong)PositionGetInteger(POSITION_IDENTIFIER) == tk) live = true;
         }
      }
      if(!live)
      {
         for(int k = OrdersTotal() - 1; k >= 0 && !live; k--)
         {
            ulong ot = OrderGetTicket(k);
            if(ot == tk) live = true;
         }
      }
      if(!live) GlobalVariableDel(name);
   }
}

// Selected position: our magic, then comment / ticket memory. Intact other tags are excluded.
bool PositionLooksLikeAI()
{
   if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) return false;
   string tag = TagFromComment(PositionGetString(POSITION_COMMENT));
   if(tag != "" && tag != "A") return false;
   if(tag == "A") return true;
   ulong ticket = (ulong)PositionGetInteger(POSITION_TICKET);
   ulong ident  = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
   string mem = RecallPosTag(ticket);
   if(mem == "") mem = RecallPosTag(ident);
   if(mem != "" && mem != "A") return false;
   return true;   // comment rewritten or untagged, and no memory of another strategy
}

bool OrderLooksLikeAI()
{
   if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagicNumber) return false;
   string tag = TagFromComment(OrderGetString(ORDER_COMMENT));
   if(tag != "" && tag != "A") return false;
   if(tag == "A") return true;
   string mem = RecallPosTag((ulong)OrderGetInteger(ORDER_TICKET));
   if(mem != "" && mem != "A") return false;
   return true;
}

bool HasOurMagicPosition(string sym)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != sym) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) == InpMagicNumber) return true;
   }
   return false;
}

int CountInboundDeals(ulong posId)
{
   if(posId == 0) return 0;
   datetime from = TimeCurrent() - 120 * 86400;
   if(from < 0) from = 0;
   if(!HistorySelect(from, TimeCurrent() + 3600)) return 1;
   int n = 0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if((ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID) != posId) continue;
      if((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagicNumber) continue;
      ENUM_DEAL_ENTRY e = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      if(e == DEAL_ENTRY_IN || e == DEAL_ENTRY_INOUT) n++;
   }
   return (n > 0 ? n : 1);
}

int CountOurAiPending(string sym)
{
   int n = 0;
   for(int k = OrdersTotal() - 1; k >= 0; k--)
   {
      ulong tk = OrderGetTicket(k);
      if(tk == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != sym) continue;
      if(OrderLooksLikeAI()) n++;
   }
   return n;
}

int CountOurAiExposure(string sym)
{
   int n = CountOurAiPending(sym);
   bool netting = AccountIsNetting();
   for(int k = PositionsTotal() - 1; k >= 0; k--)
   {
      ulong tk = PositionGetTicket(k);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != sym) continue;
      if(!PositionLooksLikeAI()) continue;
      if(netting)
      {
         ulong id = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
         if(id == 0) id = tk;
         n += CountInboundDeals(id);
      }
      else n++;
   }
   if(netting && n < 1 && HasOurMagicPosition(sym)) n = 1;
   return n;
}

// v3.36 Small Trend (tag E) / v3.37 Level Bounce (tag G): count only positions / pending orders that carry explicit evidence of
// the tag (comment tag, or the comment has no recognizable tag and the ticket-to-tag memory says so). Unknown positions
// are NOT counted for these tags (they already default to AI above).
bool PositionLooksLikeTag(string want)
{
   if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) return false;
   string tag = TagFromComment(PositionGetString(POSITION_COMMENT));
   if(tag != "") return (tag == want);
   string mem = RecallPosTag((ulong)PositionGetInteger(POSITION_TICKET));
   if(mem == "") mem = RecallPosTag((ulong)PositionGetInteger(POSITION_IDENTIFIER));
   return (mem == want);
}

bool OrderLooksLikeTag(string want)
{
   if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagicNumber) return false;
   string tag = TagFromComment(OrderGetString(ORDER_COMMENT));
   if(tag != "") return (tag == want);
   return (RecallPosTag((ulong)OrderGetInteger(ORDER_TICKET)) == want);
}

// Open + pending exposure of one strategy tag on one symbol, by magic (not only by a still-intact comment). Tags E and G.
int CountOurTagExposure(string sym, string tag)
{
   if(tag != "E" && tag != "G") return 0;
   int n = 0;
   for(int k = OrdersTotal() - 1; k >= 0; k--)
   {
      ulong ot = OrderGetTicket(k);
      if(ot == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != sym) continue;
      if(OrderLooksLikeTag(tag)) n++;
   }
   bool netting = AccountIsNetting();
   for(int k = PositionsTotal() - 1; k >= 0; k--)
   {
      ulong tk = PositionGetTicket(k);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != sym) continue;
      if(!PositionLooksLikeTag(tag)) continue;
      if(netting)
      {
         ulong id = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
         if(id == 0) id = tk;
         n += CountInboundDeals(id);
      }
      else n++;
   }
   return n;
}

//+------------------------------------------------------------------+
//| v3.37 LEVEL BOUNCE (tag G): pure core. Compiled offline by        |
//| tests/levelbounce (between the LB_CORE markers): keep it to plain |
//| numbers + dynamic arrays (no MQL API calls, no strings).          |
//+------------------------------------------------------------------+
// LB_CORE_BEGIN
#define LB_PIVOT_N      5
#define LB_LOOKBACK_SEC 86400
#define LB_MERGE        1.5
#define LB_TOL          0.5      // level at most $0.50 under the low (above the high)
#define LB_PIERCE       2.0      // wick pierced the level by at most $2
#define LB_WICK         0.4      // rejection wick >= 40% of the bar range
#define LB_COOLDOWN_SEC 1800     // 30 min between signals
#define LB_LOCK_SEC     3600     // same level (within $1.50) ignored for 60 min
#define LB_LOCK_DIST    1.5
#define LB_MIN_RISK     2.0      // structural mode
#define LB_STRUCT_BUF   2.0      // structural mode: stop $2 beyond min(level, low) / max(level, high)

long   g_lbLastSigT = -1;        // close time (UTC) of the last accepted signal
long   g_lbRecT[];               // recent accepted signals (for the same-level lockout)
double g_lbRecL[];
int    g_lbRecN = 0;

void LbResetState()
{
   g_lbLastSigT = -1;
   g_lbRecN = 0;
   ArrayResize(g_lbRecT, 0);
   ArrayResize(g_lbRecL, 0);
}

long LbDaysFromCivil(int y, int m, int d)
{
   if(m <= 2) y -= 1;
   long era = (y >= 0 ? y : y - 399) / 400;
   long yoe = y - era * 400;
   long mp = (m > 2 ? m - 3 : m + 9);
   long doy = (153 * mp + 2) / 5 + d - 1;
   long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
   return era * 146097 + doe - 719468;
}

int LbYearOf(long utc)
{
   long z = utc / 86400 + 719468;
   long era = (z >= 0 ? z : z - 146096) / 146097;
   long doe = z - era * 146097;
   long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
   long y = yoe + era * 400;
   long doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
   long mp = (5 * doy + 2) / 153;
   long m = (mp < 10 ? mp + 3 : mp - 9);
   if(m <= 2) y += 1;
   return (int)y;
}

// 0 = Sunday ... 6 = Saturday
int LbWeekday(long days) { long w = (days + 4) % 7; if(w < 0) w += 7; return (int)w; }

// New York UTC offset in hours: -4 from the 2nd Sunday of March 07:00 UTC to the 1st Sunday of November 06:00 UTC, else -5
int LbNyOffsetHours(long utc)
{
   int y = LbYearOf(utc);
   long mar1 = LbDaysFromCivil(y, 3, 1);
   long marSun2 = mar1 + (7 - LbWeekday(mar1)) % 7 + 7;
   long nov1 = LbDaysFromCivil(y, 11, 1);
   long novSun1 = nov1 + (7 - LbWeekday(nov1)) % 7;
   long a = marSun2 * 86400 + 7 * 3600;
   long b = novSun1 * 86400 + 6 * 3600;
   return (utc >= a && utc < b) ? -4 : -5;
}

// Gold halt, judged on the bar CLOSE time: New York Saturday, Friday from 17:00, Sunday before 18:00, any day 17:00-17:59
bool LbGoldHalt(long utcClose)
{
   long ny = utcClose + (long)LbNyOffsetHours(utcClose) * 3600;
   long days = (ny >= 0 ? ny / 86400 : (ny - 86399) / 86400);
   int wd = LbWeekday(days);
   int hr = (int)((ny - days * 86400) / 3600);
   if(wd == 6) return true;
   if(wd == 5 && hr >= 17) return true;
   if(wd == 0 && hr < 18) return true;
   return (hr == 17);
}

int LbDubaiHour(long utc) { return (int)(((utc + 4 * 3600) / 3600) % 24); }

// Confirmed swing pivots (N bars each side) of one series, appended to out[] from index cnt. Bars are oldest first, closed only,
// t[] = bar OPEN time (UTC). A pivot counts once bar p+N has closed (close <= now) and only if the pivot bar opened in the last 24 h.
// High pivot: high > each of the N highs before and >= each of the N highs after (lows: mirror).
int LbCollectPivots(const double &hi[], const double &lo[], const long &t[], int n, int barSec, long now, double &out[], int cnt)
{
   int N = LB_PIVOT_N;
   for(int p = N; p + N < n; p++)
   {
      if(t[p] < now - LB_LOOKBACK_SEC) continue;
      if(t[p + N] + barSec > now) continue;
      bool isH = true, isL = true;
      for(int k = 1; k <= N; k++)
      {
         if(!(hi[p] > hi[p - k]) || !(hi[p] >= hi[p + k])) isH = false;
         if(!(lo[p] < lo[p - k]) || !(lo[p] <= lo[p + k])) isL = false;
      }
      if(isH) { ArrayResize(out, cnt + 1); out[cnt] = hi[p]; cnt++; }
      if(isL) { ArrayResize(out, cnt + 1); out[cnt] = lo[p]; cnt++; }
   }
   return cnt;
}

void LbSortAsc(double &a[], int n)   // insertion sort (small n), identical in MQL and the offline test
{
   for(int i = 1; i < n; i++)
   {
      double v = a[i];
      int j = i - 1;
      while(j >= 0 && a[j] > v) { a[j + 1] = a[j]; j--; }
      a[j + 1] = v;
   }
}

// Level set at time `now` (a 5M close): 5M + 15M pivots of the last 24 h, sorted, a new cluster when the gap is over $1.50,
// each level = the cluster mean. Returns the number of levels in lv[] (ascending).
int LbBuildLevels(const double &h5[], const double &l5[], const long &t5[], int n5,
                  const double &h15[], const double &l15[], const long &t15[], int n15, long now, double &lv[])
{
   double p[];
   int cnt = 0;
   cnt = LbCollectPivots(h5, l5, t5, n5, 300, now, p, cnt);
   cnt = LbCollectPivots(h15, l15, t15, n15, 900, now, p, cnt);
   ArrayResize(lv, 0);
   if(cnt == 0) return 0;
   LbSortAsc(p, cnt);
   int nl = 0;
   double sum = p[0];
   int k = 1;
   for(int i = 1; i <= cnt; i++)
   {
      if(i == cnt || p[i] - p[i - 1] > LB_MERGE)
      {
         ArrayResize(lv, nl + 1);
         lv[nl] = sum / k;
         nl++;
         if(i < cnt) { sum = p[i]; k = 1; }
      }
      else { sum += p[i]; k++; }
   }
   return nl;
}

double LbEmaLast(const double &x[], int n, int period)
{
   if(n <= 0) return 0;
   double k = 2.0 / (period + 1.0);
   double e = x[0];
   for(int i = 1; i < n; i++) e = x[i] * k + e * (1.0 - k);
   return e;
}

// H1 bias: +1 EMA50 > EMA200 and close > EMA50, -1 mirror, else 0. M30 bias: EMA50 vs EMA200 only. closes[] = closed bars, oldest first.
int LbBiasH1(const double &c[], int n)
{
   if(n < 1) return 0;
   double e50 = LbEmaLast(c, n, 50), e200 = LbEmaLast(c, n, 200), last = c[n - 1];
   if(e50 > e200 && last > e50) return 1;
   if(e50 < e200 && last < e50) return -1;
   return 0;
}
int LbBiasM30(const double &c[], int n)
{
   if(n < 1) return 0;
   double e50 = LbEmaLast(c, n, 50), e200 = LbEmaLast(c, n, 200);
   if(e50 > e200) return 1;
   if(e50 < e200) return -1;
   return 0;
}

// Bounce candidate of one closed bar against the level set. Returns +1 BUY, -1 SELL, 0 none; `level` = the level used.
int LbBarSide(const double &lv[], int nl, double o, double h, double l, double c, double &level)
{
   level = 0;
   double rng = h - l;
   if(nl <= 0 || !(rng > 0)) return 0;
   if(c > o)
   {
      // LA = lowest level >= low, LB = highest level < low
      int k = 0;
      while(k < nl && lv[k] < l) k++;
      bool hasA = (k < nl), hasB = (k > 0);
      double LA = hasA ? lv[k] : 0, LB = hasB ? lv[k - 1] : 0;
      bool okA = hasA && (LA - l <= LB_PIERCE) && (c > LA);
      bool okB = hasB && (l - LB <= LB_TOL) && (c > LB);
      bool pickA = okA && (!okB || (LA - l) <= (l - LB));
      if(!pickA && !okB) return 0;
      double lw = (MathMin(o, c) - l) / rng;
      if(!(lw >= LB_WICK)) return 0;
      level = pickA ? LA : LB;
      return 1;
   }
   if(c < o)
   {
      // HA = highest level <= high, HB = lowest level > high
      int k = 0;
      while(k < nl && lv[k] <= h) k++;
      bool hasA = (k > 0), hasB = (k < nl);
      double HA = hasA ? lv[k - 1] : 0, HB = hasB ? lv[k] : 0;
      bool okA = hasA && (h - HA <= LB_PIERCE) && (c < HA);
      bool okB = hasB && (HB - h <= LB_TOL) && (c < HB);
      bool pickA = okA && (!okB || (h - HA) <= (HB - h));
      if(!pickA && !okB) return 0;
      double uw = (h - MathMax(o, c)) / rng;
      if(!(uw >= LB_WICK)) return 0;
      level = pickA ? HA : HB;
      return -1;
   }
   return 0;
}

double LbStructCap(int tfMin) { return MathMax(6.0, 14.0 * MathSqrt(tfMin / 5.0)); }   // 5M 14, 15M 24.25

// Filters + cooldown for one candidate. exitMode 0 = structural 2R (risk computed, skipped above the cap), 1 = fixed $.
// Returns the side if accepted (and records it for the cooldown / lockout), else 0 with why = 1 halt, 2 session, 3 trend,
// 4 cooldown, 5 same level, 6 stop too wide.
int LbDecide(int side, double level, double h, double l, double c, long closeUtc, int tfMin, int h1, int m30,
             bool trendFilter, int exitMode, double &risk, int &why)
{
   why = 0; risk = 0;
   if(side == 0) return 0;
   if(LbGoldHalt(closeUtc)) { why = 1; return 0; }
   int hr = LbDubaiHour(closeUtc);
   if(hr < 11 || hr > 21) { why = 2; return 0; }
   if(trendFilter && ((side > 0 && (h1 < 0 || m30 < 0)) || (side < 0 && (h1 > 0 || m30 > 0)))) { why = 3; return 0; }
   if(g_lbLastSigT >= 0 && closeUtc - g_lbLastSigT < LB_COOLDOWN_SEC) { why = 4; return 0; }
   for(int i = 0; i < g_lbRecN; i++)
      if(MathAbs(level - g_lbRecL[i]) < LB_LOCK_DIST && closeUtc - g_lbRecT[i] < LB_LOCK_SEC) { why = 5; return 0; }
   if(exitMode == 0)
   {
      double ext = (side > 0) ? MathMin(level, l) : MathMax(level, h);
      risk = (side > 0) ? (c - (ext - LB_STRUCT_BUF)) : ((ext + LB_STRUCT_BUF) - c);
      if(risk < LB_MIN_RISK) risk = LB_MIN_RISK;
      if(risk > LbStructCap(tfMin)) { why = 6; return 0; }
   }
   // accept: keep only the lockout entries younger than 60 min, then add this one
   int m = 0;
   for(int i = 0; i < g_lbRecN; i++)
      if(closeUtc - g_lbRecT[i] < LB_LOCK_SEC) { g_lbRecT[m] = g_lbRecT[i]; g_lbRecL[m] = g_lbRecL[i]; m++; }
   ArrayResize(g_lbRecT, m + 1);
   ArrayResize(g_lbRecL, m + 1);
   g_lbRecT[m] = closeUtc; g_lbRecL[m] = level;
   g_lbRecN = m + 1;
   g_lbLastSigT = closeUtc;
   return side;
}

// ---- v3.38 limit entry / breakeven helpers shared by Small Trend (E) and Level Bounce (G) -------------------------------
// Limit price: Small Trend = signal close - 0.5 x ATR14 (sell: +), Level Bounce = the level + offset toward the market (sell: -)
double EgLimitPriceE(int side, double sigClose, double atr, double mult) { return sigClose - side * mult * atr; }
double EgLimitPriceG(int side, double level, double offset) { return level + side * offset; }
// a buy limit must sit below the signal close (sell: above), else there is no pullback
bool   EgPullbackOk(int side, double sigClose, double lim) { return (sigClose - lim) * side > 0; }
// "missed move": the original market target measured from the signal close (Small Trend 2R, Level Bounce 2R / fixed TP)
double EgCancelPx(int side, double sigClose, double tpDist) { return sigClose + side * tpDist; }
long   EgExpiryUtc(long barCloseUtc, int barMin, int bars) { return barCloseUtc + (long)bars * barMin * 60; }
// Small Trend stop mode (a): the market stop distance, measured from the fill; TP = 2R from the fill
double EgSlFromFill(int side, double fill, double risk) { return fill - side * risk; }
double EgTpFromFill(int side, double fill, double tpDist) { return fill + side * tpDist; }

// One M1 bar of a waiting limit, same order of checks as the backtests (try_fill / try_fill_b):
// 0 = still waiting, 1 = filled (fillPx = open if it gapped through the limit, else the limit), 2 = cancelled (price reached the original target first)
int EgM1Step(int side, double lim, double cancelPx, double o, double h, double l, double &fillPx)
{
   fillPx = 0;
   if(side > 0)
   {
      if(o <= lim) { fillPx = o; return 1; }
      if(o >= cancelPx || h >= cancelPx) return 2;
      if(l <= lim) { fillPx = lim; return 1; }
   }
   else
   {
      if(o >= lim) { fillPx = o; return 1; }
      if(o <= cancelPx || l <= cancelPx) return 2;
      if(h >= lim) { fillPx = lim; return 1; }
   }
   return 0;
}

// Tick-level cancel test used by the EA while a pending order waits: has price reached the original target?
bool EgCancelHit(int side, double cancelPx, double bid, double ask)
{
   if(side > 0) return (bid > 0 && bid >= cancelPx);
   return (ask > 0 && ask <= cancelPx);
}

// Level Bounce structural stop measured from a price p (the market signal close, or the expected limit fill):
// stop $2 beyond min(level, low) / max(level, high), at least $2. Returns false when wider than the timeframe cap.
bool EgStructRiskFrom(int side, double p, double level, double h, double l, int tfMin, double &risk)
{
   double ext = (side > 0) ? MathMin(level, l) : MathMax(level, h);
   risk = (side > 0) ? (p - (ext - LB_STRUCT_BUF)) : ((ext + LB_STRUCT_BUF) - p);
   if(risk < LB_MIN_RISK) risk = LB_MIN_RISK;
   return (risk <= LbStructCap(tfMin));
}

// Breakeven: returns the new stop, or 0 for "not yet / already moved". trigDist = profit needed in $ (Small Trend: 1 R = |open - SL|),
// buf = how far beyond the entry the stop goes in the trade's favour (Small Trend $0.30, Level Bounce 0).
double EgBeNewSL(int side, double open, double curSL, double bid, double ask, double trigDist, double buf)
{
   if(trigDist <= 0) return 0;
   if(curSL != 0 && ((side > 0 && curSL >= open) || (side < 0 && curSL <= open))) return 0;   // already at / beyond entry
   double profit = (side > 0) ? (bid - open) : (open - ask);
   if(profit < trigDist) return 0;
   return open + side * buf;
}

// Small Trend trend filter (the app's rule, also checked by the EA): block a BUY when H1 or M30 bias is -1, a SELL when either is +1.
bool EgTrendBlocks(int side, int h1, int m30, bool filterOn)
{
   if(!filterOn) return false;
   return ((side > 0 && (h1 < 0 || m30 < 0)) || (side < 0 && (h1 > 0 || m30 > 0)));
}
// LB_CORE_END

//+------------------------------------------------------------------+
//| v3.37 LEVEL BOUNCE (tag G): live wiring around the pure core      |
//+------------------------------------------------------------------+
int    LbClampTf(int tf)        { return (tf == 0 || tf == 5 || tf == 15) ? tf : 15; }
double LbClampUsd(double v, double def) { if(v <= 0) v = def; if(v < 1.0) v = 1.0; if(v > 10.0) v = 10.0; return MathRound(v * 2.0) / 2.0; }
int    LbClampMax(int v)        { if(v < 1) v = 1; if(v > 10) v = 10; return v; }
double LbClampLot(double v)     { if(v < 0) v = 0; if(v > 5.0) v = 5.0; return v; }
string LbTfName(int tf)         { return tf == 0 ? "5M+15M" : (tf == 5 ? "5M" : "15M"); }

void LbInitFromInputs()
{
   if(GlobalVariableCheck("XAUGoldPro_SameDirMax")) g_sameDirApp = (int)GlobalVariableGet("XAUGoldPro_SameDirMax");   // v3.45
   g_lbOn       = InpLevelBounceEnabled;
   g_lbTf       = LbClampTf(InpLevelBounceTf);
   g_lbExitMode = (InpLevelBounceExitMode == 1 ? 1 : 0);
   g_lbSL       = LbClampUsd(InpLevelBounceSL, 4.0);
   g_lbTP       = LbClampUsd(InpLevelBounceTP, 4.0);
   g_lbBE       = InpLevelBounceBreakeven;
   g_lbMaxPos   = LbClampMax(InpLevelBounceMaxPositions);
   g_lbLot      = LbClampLot(InpLevelBounceLot);
   g_lbTrend    = InpLevelBounceTrendFilter;
   // the last settings received from the app survive an EA / MT5 restart
   if(GlobalVariableCheck("XAUGoldPro_LB_On"))
   {
      g_lbOn       = (GlobalVariableGet("XAUGoldPro_LB_On") > 0.5);
      g_lbTf       = LbClampTf((int)GlobalVariableGet("XAUGoldPro_LB_Tf"));
      g_lbExitMode = ((int)GlobalVariableGet("XAUGoldPro_LB_Exit") == 1 ? 1 : 0);
      g_lbSL       = LbClampUsd(GlobalVariableGet("XAUGoldPro_LB_SL"), 4.0);
      g_lbTP       = LbClampUsd(GlobalVariableGet("XAUGoldPro_LB_TP"), 4.0);
      g_lbBE       = (GlobalVariableGet("XAUGoldPro_LB_BE") > 0.5);
      g_lbMaxPos   = LbClampMax((int)GlobalVariableGet("XAUGoldPro_LB_Max"));
      g_lbLot      = LbClampLot(GlobalVariableGet("XAUGoldPro_LB_Lot"));
      g_lbTrend    = (GlobalVariableGet("XAUGoldPro_LB_Trend") > 0.5);
   }
   LbResetState();
}

void LbPersist()
{
   GlobalVariableSet("XAUGoldPro_LB_On", g_lbOn ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_LB_Tf", (double)g_lbTf);
   GlobalVariableSet("XAUGoldPro_LB_Exit", (double)g_lbExitMode);
   GlobalVariableSet("XAUGoldPro_LB_SL", g_lbSL);
   GlobalVariableSet("XAUGoldPro_LB_TP", g_lbTP);
   GlobalVariableSet("XAUGoldPro_LB_BE", g_lbBE ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_LB_Max", (double)g_lbMaxPos);
   GlobalVariableSet("XAUGoldPro_LB_Lot", g_lbLot);
   GlobalVariableSet("XAUGoldPro_LB_Trend", g_lbTrend ? 1.0 : 0.0);
}

// true/false JSON field; returns false if the key is absent
bool LbJsonBool(string json, string key, bool &val)
{
   int p = StringFind(json, "\"" + key + "\":");
   if(p < 0) return false;
   string rest = StringSubstr(json, p + StringLen(key) + 3);
   StringTrimLeft(rest);
   val = (StringFind(rest, "true") == 0 || (StringLen(rest) > 0 && StringGetCharacter(rest, 0) == '1'));
   return true;
}

string LbConfigText()
{
   return StringFormat("%s, %s, exit %s, SL %.1f TP %.1f, BE %s, max %d, lot %s, trend filter %s",
                       (g_lbOn ? "ON" : "OFF"), LbTfName(g_lbTf),
                       (g_lbExitMode == 0 ? "structural " + DoubleToString(InpLevelBounceRR, 1) + "R" : "fixed $"), g_lbSL, g_lbTP, (g_lbBE ? "ON" : "OFF"), g_lbMaxPos,
                       (g_lbLot > 0 ? DoubleToString(g_lbLot, 2) : "Connect lot"), (g_lbTrend ? "ON" : "OFF"));
}

// Level Bounce fields of AI_CONFIG (unsigned, like goldLot / aiTimeframe). Called after the AI_CONFIG signature + age checks.
void LbApplyConfigFromJson(string json)
{
   if(StringFind(json, "\"lbOn\":") < 0) return;   // older app: keep the current settings
   string before = LbConfigText();
   bool b = false;
   if(LbJsonBool(json, "lbOn", b)) g_lbOn = b;
   if(StringFind(json, "\"lbTf\":") >= 0)     g_lbTf = LbClampTf((int)ExtractJsonDouble(json, "lbTf"));
   if(StringFind(json, "\"lbExit\":") >= 0)   g_lbExitMode = ((int)ExtractJsonDouble(json, "lbExit") == 1 ? 1 : 0);
   if(StringFind(json, "\"lbSL\":") >= 0)     g_lbSL = LbClampUsd(ExtractJsonDouble(json, "lbSL"), 4.0);
   if(StringFind(json, "\"lbTP\":") >= 0)     g_lbTP = LbClampUsd(ExtractJsonDouble(json, "lbTP"), 4.0);
   if(LbJsonBool(json, "lbBE", b))            g_lbBE = b;
   if(StringFind(json, "\"lbMaxPos\":") >= 0) g_lbMaxPos = LbClampMax((int)ExtractJsonDouble(json, "lbMaxPos"));
   if(StringFind(json, "\"lbLot\":") >= 0)    g_lbLot = LbClampLot(ExtractJsonDouble(json, "lbLot"));
   if(LbJsonBool(json, "lbTrend", b))         g_lbTrend = b;
   string after = LbConfigText();
   if(after == before) return;
   LbPersist();
   Print("LEVEL BOUNCE SYNCED -> ", after);
}

// Evaluated on the timer, once per newly closed M5 bar (levels are rebuilt at every 5M close).
void LbEvaluate()
{
   if(LB_REMOVED) return;               // v3.45: Level Bounce removed (the app's lbOn is ignored)
   if(!g_lbOn || !g_goldTradingEnabled) return;
   string sym = GoldTradeSymbol();
   MqlRates r5[];
   ArraySetAsSeries(r5, false);
   int n5 = CopyRates(sym, PERIOD_M5, 1, 400, r5);
   if(n5 < 30) return;
   datetime lastOpen = r5[n5 - 1].time;
   if(lastOpen <= g_lbLastM5) return;
   g_lbLastM5 = lastOpen;
   long lateBy = (long)TimeCurrent() - ((long)lastOpen + 300);
   if(lateBy > 180) { Print("LEVEL BOUNCE: last closed M5 bar is ", lateBy, " s old, waiting for the next close"); return; }

   long off = SigGmtOffset();                          // server time -> UTC
   long nowUtc = (long)lastOpen + 300 - off;
   double h5[], l5[], h15[], l15[], c60[], c30[], lv[];
   long t5[], t15[];
   ArrayResize(h5, n5); ArrayResize(l5, n5); ArrayResize(t5, n5);
   for(int i = 0; i < n5; i++) { h5[i] = r5[i].high; l5[i] = r5[i].low; t5[i] = (long)r5[i].time - off; }
   MqlRates r15[];
   ArraySetAsSeries(r15, false);
   int g15 = CopyRates(sym, PERIOD_M15, 1, 200, r15);
   int n15 = 0;
   for(int i = 0; i < g15; i++) if((long)r15[i].time + 900 - off <= nowUtc) n15 = i + 1;
   ArrayResize(h15, n15); ArrayResize(l15, n15); ArrayResize(t15, n15);
   for(int i = 0; i < n15; i++) { h15[i] = r15[i].high; l15[i] = r15[i].low; t15[i] = (long)r15[i].time - off; }

   int h1 = 0, m30 = 0;
   if(g_lbTrend)
   {
      MqlRates rh[], rm[];
      ArraySetAsSeries(rh, false);
      ArraySetAsSeries(rm, false);
      int gh = CopyRates(sym, PERIOD_H1, 1, 1000, rh);
      int gm = CopyRates(sym, PERIOD_M30, 1, 1000, rm);
      int nh = 0, nm = 0;
      for(int i = 0; i < gh; i++) if((long)rh[i].time + 3600 - off <= nowUtc) nh = i + 1;
      for(int i = 0; i < gm; i++) if((long)rm[i].time + 1800 - off <= nowUtc) nm = i + 1;
      if(nh < 300 || nm < 300) { Print("LEVEL BOUNCE: H1/M30 history too short (", nh, "/", nm, " bars, need 300), no signal"); return; }
      ArrayResize(c60, nh); ArrayResize(c30, nm);
      for(int i = 0; i < nh; i++) c60[i] = rh[i].close;
      for(int i = 0; i < nm; i++) c30[i] = rm[i].close;
      h1 = LbBiasH1(c60, nh);
      m30 = LbBiasM30(c30, nm);
   }
   int nl = LbBuildLevels(h5, l5, t5, n5, h15, l15, t15, n15, nowUtc, lv);

   for(int pass = 0; pass < 2; pass++)
   {
      int tf = (pass == 0 ? 15 : 5);
      if(g_lbTf != 0 && g_lbTf != tf) continue;
      MqlRates bar;
      if(tf == 15)
      {
         if(n15 < 1 || (long)r15[n15 - 1].time + 900 - off != nowUtc) continue;   // the 15M bar did not close right now
         bar = r15[n15 - 1];
      }
      else bar = r5[n5 - 1];
      double level = 0, risk = 0;
      int why = 0;
      int side = LbBarSide(lv, nl, bar.open, bar.high, bar.low, bar.close, level);
      if(side == 0) continue;
      int acc = LbDecide(side, level, bar.high, bar.low, bar.close, nowUtc, tf, h1, m30, g_lbTrend, g_lbExitMode, risk, why);
      string what = (side > 0 ? "BUY" : "SELL");
      what += " bounce at level " + DoubleToString(level, 2) + " (" + IntegerToString(tf) + "M)";
      if(acc == 0)
      {
         string w = "structural stop wider than the cap";
         if(why == 1) w = "gold pause";
         else if(why == 2) w = "outside 11:00-21:59 Dubai";
         else if(why == 3) w = "H1/M30 trend against it";
         else if(why == 4) w = "30 min cooldown";
         else if(why == 5) w = "same level used in the last 60 min";
         Print("LEVEL BOUNCE ", what, " skipped: ", w);
         continue;
      }
      string btWhy = "";
      if(!BtGateAllowsLb(tf, btWhy))                    // v3.42 gate (switch OFF by default); the cooldown above is used either way
      {
         Print("LEVEL BOUNCE ", what, " NOT placed: ", btWhy);
         SendSignalToApp(sym, (acc > 0 ? "BUY" : "SELL"), 0, bar.close, 0, 0, "Level Bounce", "G", IntegerToString(tf) + "M", "blocked: " + btWhy, false, true);
         continue;
      }
      LbPlace(sym, acc, level, bar.close, tf, risk, nl, nowUtc, bar.high, bar.low);
   }
}

void LbPlace(string sym, int side, double level, double sigClose, int tf, double risk, int nLevels, long barCloseUtc, double barHigh, double barLow)
{
   string action = (side > 0 ? "BUY" : "SELL");
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(ask <= 0 || bid <= 0) return;
   double entry = (side > 0 ? ask : bid);
   double slDist = (g_lbExitMode == 0 ? risk : g_lbSL);
   double tpDist = (g_lbExitMode == 0 ? InpLevelBounceRR * risk : g_lbTP);
   double sl = NormalizeDouble(side > 0 ? entry - slDist : entry + slDist, digits);
   double tp = NormalizeDouble(side > 0 ? entry + tpDist : entry - tpDist, digits);
   double lot = (g_lbLot > 0 ? g_lbLot : (g_aiLot > 0 ? g_aiLot : InpDefaultLot));
   if(InpMaxLot > 0 && lot > InpMaxLot) lot = InpMaxLot;
   lot = ClampLotForSymbol(sym, lot);
   string tfName = IntegerToString(tf) + "M";
   string reason = "[G Level Bounce] " + tfName + " " + action + " off level " + DoubleToString(level, 2) +
                   " (" + IntegerToString(nLevels) + " levels), " + (g_lbExitMode == 0 ? "structural " + DoubleToString(InpLevelBounceRR, 1) + "R stop $" + DoubleToString(slDist, 2)
                   : "fixed SL $" + DoubleToString(slDist, 1) + " TP $" + DoubleToString(tpDist, 1)) +
                   (g_lbTrend ? "" : ", trend filter OFF");
   int maxPos = LbClampMax(g_lbMaxPos);
   // v3.38 limit entry (default OFF): rejection bar seen -> pending limit back at the level (+ offset toward the market), expiring after
   // InpLevelBounceLimitExpiryBars bars, cancelled if price first reaches the original target. HandleOrder places it (unsigned fields).
   string limitFields = "";
   if(g_lbLimit)
   {
      double lim = EgLimitPriceG(side, level, InpLevelBounceLimitOffset);
      if(EgPullbackOk(side, sigClose, lim))
      {
         double lSL = g_lbSL, lTP = g_lbTP, cTP = g_lbTP;
         bool okLim = true;
         if(g_lbExitMode == 0)
         {
            okLim = EgStructRiskFrom(side, lim, level, barHigh, barLow, tf, lSL);   // same $2-beyond structure, measured from the limit
            lTP = InpLevelBounceRR * lSL;                                           // v3.45: same RR as the market version (was 2R)
            cTP = InpLevelBounceRR * risk;                                          // the market version's target from the signal close (3R since v3.39)
         }
         if(!okLim) { Print("LEVEL BOUNCE: limit stop would be wider than the cap, signal skipped"); return; }
         int bars = InpLevelBounceLimitExpiryBars; if(bars < 1) bars = 1; if(bars > 8) bars = 8;
         limitFields = ",\"limitPx\":" + DoubleToString(lim, 2) + ",\"cancelPx\":" + DoubleToString(EgCancelPx(side, sigClose, cTP), 2) +
                       ",\"limitSL\":" + DoubleToString(lSL, 2) + ",\"limitTP\":" + DoubleToString(lTP, 2) +
                       ",\"limitExp\":" + IntegerToString(EgExpiryUtc(barCloseUtc, tf, bars));
         reason += " | LIMIT at " + DoubleToString(lim, 2) + " for " + IntegerToString(bars) + " bars";
      }
   }
   Print("LEVEL BOUNCE: ", action, " tag=G | ", reason);

   string id    = "lb-" + IntegerToString((long)TimeGMT()) + "-" + IntegerToString(MathRand());
   long ts      = (long)TimeGMT();
   string acct  = AccountTypeText();
   string canonical = id + "|" + action + "|" + sym + "|" + DoubleToString(lot, 2) + "|" +
                      DoubleToString(entry, 2) + "|" + DoubleToString(sl, 2) + "|" +
                      DoubleToString(tp, 2) + "|" + acct + "|" + IntegerToString(ts);
   string sig = HmacSha256Hex(InpSecret, canonical);
   string orderJson = "{\"id\":\"" + id + "\",\"action\":\"" + action + "\",\"symbol\":\"" + sym +
                      "\",\"accountType\":\"" + acct + "\",\"volume\":" + DoubleToString(lot, 2) +
                      ",\"entry\":" + DoubleToString(entry, 2) + ",\"stopLoss\":" + DoubleToString(sl, 2) +
                      ",\"takeProfit\":" + DoubleToString(tp, 2) + ",\"entryType\":\"MARKET\"" +
                      ",\"tag\":\"G\",\"layers\":1,\"maxPositions\":" + IntegerToString(maxPos) + limitFields +
                      ",\"ts\":" + IntegerToString(ts) + ",\"sig\":\"" + sig + "\",\"note\":\"" + AiEscapeJson(reason) + "\"}";
   g_lastRejectWhy = "";
   bool placed = HandleOrder(orderJson, action);
   if(placed) SendSignalToApp(sym, action, lot, entry, sl, tp, "Level Bounce", "G", tfName, reason, true);
   else       SendSignalToApp(sym, action, lot, entry, sl, tp, "Level Bounce", "G", tfName, "blocked: " + g_lastRejectWhy + " | " + reason, false, true);
}

// Max hold + optional breakeven for Level Bounce positions (only positions with tag-G evidence).
void LbManagePositions(bool allowClose)
{
   int holdMin = (g_lbExitMode == 0 ? InpLevelBounceHoldStructMin : InpLevelBounceHoldFixedMin);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionLooksLikeTag("G")) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      if(!SymbolIsGold(sym)) continue;
      bool isBuy = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL = PositionGetDouble(POSITION_SL);
      double curTP = PositionGetDouble(POSITION_TP);
      if(allowClose && holdMin > 0 && (long)TimeCurrent() - (long)PositionGetInteger(POSITION_TIME) >= (long)holdMin * 60)
      {
         if(trade.PositionClose(ticket))
            Print("LEVEL BOUNCE: closed #", ticket, " after the ", holdMin, " min max hold");
         else
            Print("LEVEL BOUNCE: max-hold close of #", ticket, " failed: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
         continue;
      }
      if(!g_lbBE || InpLevelBounceBETrigger <= 0) continue;
      if(curSL != 0 && ((isBuy && curSL >= open) || (!isBuy && curSL <= open))) continue;   // already at / beyond entry
      double ask = SymbolInfoDouble(sym, SYMBOL_ASK), bid = SymbolInfoDouble(sym, SYMBOL_BID);
      if(ask <= 0 || bid <= 0) continue;
      double profit = isBuy ? (bid - open) : (open - ask);
      if(profit < InpLevelBounceBETrigger) continue;
      double point = SymbolInfoDouble(sym, SYMBOL_POINT);
      double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      if(tickSize <= 0) tickSize = point;
      double stopsLvl = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * point;
      double newSL = NormalizePriceToTick(open, tickSize, digits);
      bool validNow = isBuy ? (newSL <= bid - stopsLvl) : (newSL >= ask + stopsLvl);
      if(!validNow) continue;
      if(trade.PositionModify(ticket, newSL, curTP))
         Print("LEVEL BOUNCE BREAKEVEN: #", ticket, " SL -> ", DoubleToString(newSL, digits));
   }
}


double StClampAtr(double v) { if(v <= 0) v = 0.5; if(v < 0.25) v = 0.25; if(v > 1.0) v = 1.0; return MathRound(v * 4.0) / 4.0; }
int    StClampBars(double v) { int n = (int)MathRound(v); if(n < 2) n = 2; if(n > 8) n = 8; return n; }

string StConfigText()
{
   return StringFormat("Small Trend: limit %s (%.2f x ATR, %d bars), breakeven %s, trend filter %s | Level Bounce limit %s",
                       (g_stLimit ? "ON" : "OFF"), g_stLimitATR, g_stLimitBars, (g_stBE ? "ON" : "OFF"), (g_stTrend ? "ON" : "OFF"), (g_lbLimit ? "ON" : "OFF"));
}

void StPersist()
{
   GlobalVariableSet("XAUGoldPro_ST_Set", 1.0);
   GlobalVariableSet("XAUGoldPro_ST_Limit", g_stLimit ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_ST_LimATR", g_stLimitATR);
   GlobalVariableSet("XAUGoldPro_ST_LimBars", (double)g_stLimitBars);
   GlobalVariableSet("XAUGoldPro_ST_BE", g_stBE ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_ST_Trend", g_stTrend ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_LB_Limit", g_lbLimit ? 1.0 : 0.0);
}

void StInitFromInputs()
{
   g_stLimit     = InpSmallTrendLimitEntry;
   g_stLimitATR  = StClampAtr(InpSmallTrendLimitATR);
   g_stLimitBars = StClampBars(InpSmallTrendLimitExpiryBars);
   g_stBE        = InpSmallTrendBreakeven;
   g_stBETriggerR = (InpSmallTrendBETriggerR > 0 ? InpSmallTrendBETriggerR : 1.0);
   g_stBEBuffer  = (InpSmallTrendBEBuffer >= 0 ? InpSmallTrendBEBuffer : 0.3);
   g_stTrend     = InpSmallTrendTrendFilter;
   g_lbLimit     = InpLevelBounceLimitEntry;
   if(GlobalVariableCheck("XAUGoldPro_ST_Set"))        // the last settings received from the app survive an EA / MT5 restart
   {
      g_stLimit     = (GlobalVariableGet("XAUGoldPro_ST_Limit") > 0.5);
      g_stLimitATR  = StClampAtr(GlobalVariableGet("XAUGoldPro_ST_LimATR"));
      g_stLimitBars = StClampBars(GlobalVariableGet("XAUGoldPro_ST_LimBars"));
      g_stBE        = (GlobalVariableGet("XAUGoldPro_ST_BE") > 0.5);
      g_stTrend     = (GlobalVariableGet("XAUGoldPro_ST_Trend") > 0.5);
      g_lbLimit     = (GlobalVariableGet("XAUGoldPro_LB_Limit") > 0.5);
   }
}

//+------------------------------------------------------------------+
//| v3.38 limit entries (Small Trend E, Level Bounce G): real MT5     |
//| pending orders. Per-order data (expiry, cancel price, stop/target |
//| distance) lives in terminal GlobalVariables keyed by the ticket,  |
//| so it survives an EA / MT5 restart.                               |
//+------------------------------------------------------------------+
string EgKey(string what, ulong ticket) { return "XAUGoldPro_Lim" + what + "_" + IntegerToString(ticket); }

void EgMetaSet(ulong ticket, datetime expSrv, double cancelPx, double slDist, double tpDist, double px)
{
   GlobalVariableSet(EgKey("X", ticket), (double)expSrv);
   GlobalVariableSet(EgKey("C", ticket), cancelPx);
   GlobalVariableSet(EgKey("S", ticket), slDist);
   GlobalVariableSet(EgKey("T", ticket), tpDist);
   GlobalVariableSet(EgKey("P", ticket), px);
}

bool EgMetaGet(ulong ticket, datetime &expSrv, double &cancelPx, double &slDist, double &tpDist, double &px)
{
   if(!GlobalVariableCheck(EgKey("X", ticket))) return false;
   expSrv = (datetime)(long)GlobalVariableGet(EgKey("X", ticket));
   cancelPx = GlobalVariableGet(EgKey("C", ticket));
   slDist = GlobalVariableGet(EgKey("S", ticket));
   tpDist = GlobalVariableGet(EgKey("T", ticket));
   px = GlobalVariableGet(EgKey("P", ticket));
   return true;
}

void EgMetaDel(ulong ticket)
{
   string w[5] = {"X", "C", "S", "T", "P"};
   for(int i = 0; i < 5; i++) GlobalVariableDel(EgKey(w[i], ticket));
}

// Drop metadata of tickets that are no longer pending (a filled order keeps it until LimitReportGone has used it).
void EgMetaPrune()
{
   int n = GlobalVariablesTotal();
   for(int i = n - 1; i >= 0; i--)
   {
      string name = GlobalVariableName(i);
      if(StringFind(name, "XAUGoldPro_LimX_") != 0) continue;
      ulong tk = (ulong)StringToInteger(StringSubstr(name, StringLen("XAUGoldPro_LimX_")));
      bool tracked = false;
      for(int k = 0; k < ArraySize(g_limTickets) && !tracked; k++) if(g_limTickets[k] == tk) tracked = true;
      if(tk == 0 || (!tracked && !OrderSelect(tk))) EgMetaDel(tk);
   }
}

// 2 = not a limit order for this strategy (continue unchanged), 1 = pending placed, 0 = use a market order now
// (price already at / through the limit), -1 = skipped (logged)
int TryEgLimit(string json, string tag, string sym, bool isBuy, double entry, double appSL, double lot,
               double tickSize, int digits, string cmt)
{
   int side = isBuy ? 1 : -1;
   double lim = 0, cancelPx = 0, slDist = 0, tpDist = 0;
   long expUtc = 0;
   string label = (tag == "E" ? "SMALL TREND LIMIT" : "LEVEL BOUNCE LIMIT");
   if(tag == "E")
   {
      if(!g_stLimit) return 2;
      double atrv = ExtractJsonDouble(json, "atr"), sigClose = ExtractJsonDouble(json, "sigClose");
      long barClose = (long)ExtractJsonDouble(json, "barClose");
      int barMin = (int)ExtractJsonDouble(json, "barMin");
      if(!(atrv > 0) || !(sigClose > 0) || barClose <= 0 || (barMin != 5 && barMin != 15))
      {
         Print(label, ": the order has no atr / sigClose / barClose / barMin (older app?), using a market order");
         return 2;
      }
      if(atrv > 60.0) atrv = 60.0;
      slDist = MathAbs(entry - appSL);                 // the market stop distance, measured from the fill instead
      tpDist = 2.0 * slDist;
      lim = EgLimitPriceE(side, sigClose, atrv, g_stLimitATR);
      cancelPx = EgCancelPx(side, sigClose, tpDist);
      expUtc = EgExpiryUtc(barClose, barMin, g_stLimitBars);
      if(!EgPullbackOk(side, sigClose, lim)) return 2;
   }
   else
   {
      if(!g_lbLimit) return 2;
      lim = ExtractJsonDouble(json, "limitPx");
      cancelPx = ExtractJsonDouble(json, "cancelPx");
      slDist = ExtractJsonDouble(json, "limitSL");
      tpDist = ExtractJsonDouble(json, "limitTP");
      expUtc = (long)ExtractJsonDouble(json, "limitExp");
      if(!(lim > 0)) return 2;
   }
   if(!(slDist > 0) || !(tpDist > 0) || !(cancelPx > 0) || MathAbs(lim - entry) > 60.0)
   {
      Print(label, " skipped: bad levels (limit ", DoubleToString(lim, digits), ", stop distance ", DoubleToString(slDist, 2), ", target distance ",
            DoubleToString(tpDist, 2), ", cancel ", DoubleToString(cancelPx, digits), ")");
      return -1;
   }
   long remain = expUtc - (long)TimeGMT();
   if(remain < 30)
   {
      Print(label, " skipped: the limit window is already over (", remain, " s left)");
      return -1;
   }
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK), bid = SymbolInfoDouble(sym, SYMBOL_BID);
   if(ask <= 0 || bid <= 0) return -1;
   if(EgCancelHit(side, cancelPx, bid, ask))
   {
      Print(label, " skipped: price already reached the original target ", DoubleToString(cancelPx, digits), " (missed move)");
      return -1;
   }
   double px = NormalizePriceToTick(lim, tickSize, digits);
   if((isBuy && ask <= px) || (!isBuy && bid >= px))
   {
      Print(label, ": price is already at or through the limit ", DoubleToString(px, digits), ", entering at market (same stop distance)");
      return 0;
   }
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   long lvlPts = MathMax(SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL), SymbolInfoInteger(sym, SYMBOL_TRADE_FREEZE_LEVEL));
   double minDist = (double)lvlPts * point + tickSize;
   double dist = isBuy ? ask - px : px - bid;
   if(dist < minDist)
   {
      Print(label, ": limit ", DoubleToString(px, digits), " is too close to the price for a pending order (", DoubleToString(dist, digits), " < ", DoubleToString(minDist, digits), "), entering at market");
      return 0;
   }
   double sl = NormalizePriceToTick(EgSlFromFill(side, px, slDist), tickSize, digits);
   double tp = NormalizePriceToTick(EgTpFromFill(side, px, tpDist), tickSize, digits);
   string note = "";
   ClampPendingStops(isBuy, px, sl, tp, minDist, tickSize, digits, note);

   int em = (int)SymbolInfoInteger(sym, SYMBOL_EXPIRATION_MODE);
   ENUM_ORDER_TYPE_TIME tt = ORDER_TIME_GTC;
   datetime exp = 0;
   datetime expSrv = TimeTradeServer() + (datetime)remain;
   if((em & SYMBOL_EXPIRATION_SPECIFIED) == SYMBOL_EXPIRATION_SPECIFIED) { tt = ORDER_TIME_SPECIFIED; exp = expSrv; }
   else if((em & SYMBOL_EXPIRATION_GTC) != SYMBOL_EXPIRATION_GTC) tt = ORDER_TIME_DAY;
   bool ok = PlacePending(isBuy, lot, px, sym, sl, tp, tt, exp, cmt);
   if(!ok && tt == ORDER_TIME_SPECIFIED)
   {
      Print(label, ": broker expiry rejected (", trade.ResultRetcode(), "), retrying without it; the EA deletes the order itself");
      tt = ((em & SYMBOL_EXPIRATION_GTC) == SYMBOL_EXPIRATION_GTC) ? ORDER_TIME_GTC : ORDER_TIME_DAY;
      ok = PlacePending(isBuy, lot, px, sym, sl, tp, tt, 0, cmt);
   }
   if(!ok)
   {
      Print(label, " FAILED: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription(), ", entering at market");
      return 0;
   }
   ulong tk = trade.ResultOrder();
   LimitTrack(tk);
   RememberPosTag(tk, tag);
   EgMetaSet(tk, expSrv, cancelPx, slDist, tpDist, px);
   string sideTxt = "SELL";
   if(isBuy) sideTxt = "BUY";
   string adj = "";
   if(note != "") adj = " | ADJUSTED: " + note;
   Print(label, " PLACED: #", tk, " ", sideTxt, "_LIMIT ", DoubleToString(lot, 2), " ", sym, " @ ", DoubleToString(px, digits),
         " | SL ", DoubleToString(sl, digits), " | TP ", DoubleToString(tp, digits), " | cancel at ", DoubleToString(cancelPx, digits),
         " | expires in ", remain, " s", adj);
   SendAckToApp("PENDING", sideTxt + " LIMIT " + DoubleToString(lot, 2) + " " + sym + " @ " + DoubleToString(px, digits) +
                " | SL: " + DoubleToString(sl, digits) + " | TP: " + DoubleToString(tp, digits) + " | " + cmt);
   return 1;
}

// Called for every pending order of this EA in LimitTick: Small Trend / Level Bounce orders use their own expiry and cancel price.
// true = handled (deleted or still waiting), false = not one of ours (generic limit rules apply)
bool EgPendingTick(ulong t)
{
   string tag = TagFromComment(OrderGetString(ORDER_COMMENT));
   if(tag == "") tag = RecallPosTag(t);
   if(tag != "E" && tag != "G") return false;
   datetime expSrv; double cancelPx, slDist, tpDist, px;
   if(!EgMetaGet(t, expSrv, cancelPx, slDist, tpDist, px))
   {
      LimitDelete(t, true, "stale " + tag + " pending order with no saved expiry (EA restarted or data lost)");
      return true;
   }
   string sym = OrderGetString(ORDER_SYMBOL);
   int side = PendingIsBuy() ? 1 : -1;
   if(TimeTradeServer() >= expSrv + 5)
   {
      LimitDelete(t, true, "not filled before its expiry");
      EgMetaDel(t);
      return true;
   }
   double bid = SymbolInfoDouble(sym, SYMBOL_BID), ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   if(EgCancelHit(side, cancelPx, bid, ask))
   {
      LimitDelete(t, false, "price reached the original target " + DoubleToString(cancelPx, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS)) + " before the entry filled");
      EgMetaDel(t);
   }
   return true;
}

// After a restart: delete Small Trend / Level Bounce pending orders that expired meanwhile or have no saved data.
void EgCleanupStale()
{
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !IsOurPending()) continue;
      string tag = TagFromComment(OrderGetString(ORDER_COMMENT));
      if(tag != "E" && tag != "G") continue;
      datetime expSrv; double c, s, tp, px;
      if(!EgMetaGet(t, expSrv, c, s, tp, px) || TimeTradeServer() >= expSrv + 5)
      {
         if(LimitDelete(t, true, "stale " + tag + " pending order found at start-up")) n++;
         EgMetaDel(t);
      }
   }
   if(n > 0) Print("Cleaned up ", n, " stale Small Trend / Level Bounce pending order(s) at start-up");
}

// A filled E / G limit: if it gapped through the limit, put the stop / target at the same distances from the REAL fill price.
void EgAdjustAfterFill(ulong orderTk, ulong posTk, string tag)
{
   datetime expSrv; double cancelPx, slDist, tpDist, px;
   if(!EgMetaGet(orderTk, expSrv, cancelPx, slDist, tpDist, px)) return;
   EgMetaDel(orderTk);
   if(posTk == 0 || !PositionSelectByTicket(posTk)) return;
   string sym = PositionGetString(POSITION_SYMBOL);
   double open = PositionGetDouble(POSITION_PRICE_OPEN);
   double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE), point = SymbolInfoDouble(sym, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(tickSize <= 0) tickSize = point;
   if(MathAbs(open - px) < tickSize * 0.5) return;                 // filled at the limit: levels are already right
   int side = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
   double newSL = NormalizePriceToTick(EgSlFromFill(side, open, slDist), tickSize, digits);
   double newTP = NormalizePriceToTick(EgTpFromFill(side, open, tpDist), tickSize, digits);
   double bid = SymbolInfoDouble(sym, SYMBOL_BID), ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   double stopsLvl = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * point;
   bool valid = (side > 0) ? (newSL <= bid - stopsLvl && newTP >= ask + stopsLvl) : (newSL >= ask + stopsLvl && newTP <= bid - stopsLvl);
   if(!valid) { Print(tag, " limit gap fill @ ", DoubleToString(open, digits), ": new levels not valid now, keeping the order's levels"); return; }
   if(trade.PositionModify(posTk, newSL, newTP))
      Print(tag, " limit gap fill @ ", DoubleToString(open, digits), " (limit ", DoubleToString(px, digits), "): SL -> ", DoubleToString(newSL, digits), " TP -> ", DoubleToString(newTP, digits));
}

// Small Trend (tag E) breakeven (default OFF): after +trigger R (R = the position's own stop distance) the stop goes to entry +/- $0.30.
void StManageBE()
{
   if(!g_stBE) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionLooksLikeTag("E")) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      if(!SymbolIsGold(sym)) continue;
      int side = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      double open = PositionGetDouble(POSITION_PRICE_OPEN), curSL = PositionGetDouble(POSITION_SL), curTP = PositionGetDouble(POSITION_TP);
      if(curSL == 0) continue;
      double risk = (open - curSL) * side;                          // positive while the stop is still on the loss side
      if(risk <= 0) continue;
      double bid = SymbolInfoDouble(sym, SYMBOL_BID), ask = SymbolInfoDouble(sym, SYMBOL_ASK);
      if(ask <= 0 || bid <= 0) continue;
      double newSL = EgBeNewSL(side, open, curSL, bid, ask, g_stBETriggerR * risk, g_stBEBuffer);
      if(newSL == 0) continue;
      double point = SymbolInfoDouble(sym, SYMBOL_POINT), tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      if(tickSize <= 0) tickSize = point;
      double stopsLvl = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * point;
      newSL = NormalizePriceToTick(newSL, tickSize, digits);
      bool validNow = (side > 0) ? (newSL <= bid - stopsLvl) : (newSL >= ask + stopsLvl);
      if(!validNow) continue;
      if(trade.PositionModify(ticket, newSL, curTP))
         Print("SMALL TREND BREAKEVEN: #", ticket, " ", sym, " SL -> ", DoubleToString(newSL, digits));
   }
}

// v3.48 Backtest Picks (tags 0 6 7 8 9 O Z Y U) breakeven: after +beR x the position's own stop distance the stop goes to entry +/- $0.30.
// beR comes from the app with each order of that tag (GlobalVariable XAUGoldPro_PKBE_<tag>); 0 / missing = off. Works while the app sleeps.
void PkManageBE()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      string tag = TagFromComment(PositionGetString(POSITION_COMMENT));
      if(tag == "") tag = RecallPosTag(ticket);
      if(!IsPickTag(tag)) continue;
      string gv = "XAUGoldPro_PKBE_" + tag;
      if(!GlobalVariableCheck(gv)) continue;
      double beR = GlobalVariableGet(gv);
      if(beR <= 0) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      if(!SymbolIsGold(sym)) continue;
      int side = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      double open = PositionGetDouble(POSITION_PRICE_OPEN), curSL = PositionGetDouble(POSITION_SL), curTP = PositionGetDouble(POSITION_TP);
      if(curSL == 0) continue;
      double risk = (open - curSL) * side;                          // positive while the stop is still on the loss side
      if(risk <= 0) continue;
      double bid = SymbolInfoDouble(sym, SYMBOL_BID), ask = SymbolInfoDouble(sym, SYMBOL_ASK);
      if(ask <= 0 || bid <= 0) continue;
      double newSL = EgBeNewSL(side, open, curSL, bid, ask, beR * risk, 0.30);
      if(newSL == 0) continue;
      double point = SymbolInfoDouble(sym, SYMBOL_POINT), tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      if(tickSize <= 0) tickSize = point;
      double stopsLvl = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * point;
      newSL = NormalizePriceToTick(newSL, tickSize, digits);
      bool validNow = (side > 0) ? (newSL <= bid - stopsLvl) : (newSL >= ask + stopsLvl);
      if(!validNow) continue;
      if(trade.PositionModify(ticket, newSL, curTP))
         Print("PICK ", tag, " BREAKEVEN (+", DoubleToString(beR, 1), "R): #", ticket, " ", sym, " SL -> ", DoubleToString(newSL, digits));
   }
}

// Small Trend settings from the app (AI_CONFIG st* fields, unsigned like lb*). Called after the AI_CONFIG signature + age checks.
void StApplyConfigFromJson(string json)
{
   if(StringFind(json, "\"stLimit\":") < 0) return;   // older app: keep the current settings
   string before = StConfigText();
   bool b = false;
   if(LbJsonBool(json, "stLimit", b)) g_stLimit = b;
   if(StringFind(json, "\"stLimitATR\":") >= 0)  g_stLimitATR = StClampAtr(ExtractJsonDouble(json, "stLimitATR"));
   if(StringFind(json, "\"stLimitBars\":") >= 0) g_stLimitBars = StClampBars(ExtractJsonDouble(json, "stLimitBars"));
   if(LbJsonBool(json, "stBE", b)) g_stBE = b;
   if(LbJsonBool(json, "stTrend", b)) g_stTrend = b;
   if(StringFind(json, "\"lbLimit\":") >= 0 && LbJsonBool(json, "lbLimit", b)) g_lbLimit = b;
   string after = StConfigText();
   if(after == before) return;
   StPersist();
   Print("SMALL TREND / LEVEL BOUNCE EXTRAS SYNCED -> ", after);
}

//+------------------------------------------------------------------+
//| Breakeven: move SL to open price (+/- buffer) after TP1          |
//+------------------------------------------------------------------+
//+------------------------------------------------------------------+
//| v3.44 CLOSE_TAG: the app's strategy exit (PSAR / Supertrend flip, |
//| structure break). Signed like BREAKEVEN. Closes ONLY positions of |
//| this EA (magic) on the gold symbol whose comment carries exactly  |
//| this strategy tag (1-5) and this side. Never other strategies,    |
//| never untagged positions, never other symbols.                    |
//+------------------------------------------------------------------+
void HandleCloseTag(string json)
{
   string id      = ExtractJsonString(json, "id");
   string side    = ExtractJsonString(json, "side");
   string rawSym  = ExtractJsonString(json, "symbol");
   string accType = ExtractJsonString(json, "accountType");
   long   ts      = (long)ExtractJsonDouble(json, "ts");
   StringToUpper(side);

   string canonical = id + "|CLOSE_TAG|" + side + "|" + rawSym + "|" + accType + "|" + IntegerToString(ts);
   string why = "";
   if(!ValidateEnvelope(json, id, accType, ts, canonical, why))
   {
      Print("CLOSE_TAG REJECTED: ", why);
      return;
   }
   if(!InpAllowStrategyExit)
   {
      Print("CLOSE_TAG ignored (InpAllowStrategyExit = false).");
      return;
   }
   if(side != "BUY" && side != "SELL")
   {
      Print("CLOSE_TAG REJECTED: bad side");
      return;
   }
   string tag = CleanTag(ExtractJsonString(json, "tag"));
   if(!(tag == "1" || tag == "2" || tag == "3" || tag == "4" || tag == "5" || tag == "J" || tag == "K" || tag == "Q"))
   {
      Print("CLOSE_TAG REJECTED: only the structure / trend strategy tags 1-5 and the morning setup tags J K Q can be closed this way (got '", ExtractJsonString(json, "tag"), "')");
      return;
   }
   string sym = ResolveSymbol(rawSym != "" ? rawSym : InpDefaultSymbol);
   if(sym == "" || !SymbolIsGold(sym))
   {
      Print("CLOSE_TAG ignored: gold-only, symbol ", (rawSym != "" ? rawSym : sym));
      return;
   }
   bool isBuy = (side == "BUY");
   int closed = 0, failed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != sym) continue;
      if(!IsOurPosition()) continue;
      ENUM_POSITION_TYPE ptype = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(isBuy && ptype != POSITION_TYPE_BUY) continue;
      if(!isBuy && ptype != POSITION_TYPE_SELL) continue;
      string ptag = PositionTag();
      if(ptag == "") ptag = RecallPosTag(ticket);       // comment rewritten by the broker: the ticket -> tag memory
      if(ptag != tag) continue;
      if(trade.PositionClose(ticket))
      {
         closed++;
         Print("CLOSE_TAG: closed #", ticket, " (tag ", tag, " ", side, ")");
      }
      else
      {
         failed++;
         Print("CLOSE_TAG close failed #", ticket, ": ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
      }
   }
   if(closed > 0 || failed > 0)
      SendAckToApp("CLOSE_TAG", IntegerToString(closed) + " position(s) of tag " + tag + " closed" + (failed > 0 ? ", " + IntegerToString(failed) + " failed" : ""));
   else
      Print("CLOSE_TAG: no open ", side, " position with tag ", tag, " on ", sym);
}

void HandleBreakeven(string json)
{
   string id      = ExtractJsonString(json, "id");
   string side    = ExtractJsonString(json, "side");
   string rawSym  = ExtractJsonString(json, "symbol");
   string accType = ExtractJsonString(json, "accountType");
   long   ts      = (long)ExtractJsonDouble(json, "ts");
   StringToUpper(side);

   string canonical = id + "|BREAKEVEN|" + side + "|" + rawSym + "|" + accType + "|" + IntegerToString(ts);

   string why = "";
   if(!ValidateEnvelope(json, id, accType, ts, canonical, why))
   {
      Print("BREAKEVEN REJECTED: ", why);
      return;
   }
   if(side != "BUY" && side != "SELL")
   {
      Print("BREAKEVEN REJECTED: bad side");
      return;
   }

   bool isBuy = (side == "BUY");
   string sym = ResolveSymbol(rawSym != "" ? rawSym : InpDefaultSymbol);
   if(sym == "" || !SymbolIsGold(sym))
   {
      Print("BREAKEVEN ignored: gold-only, symbol ", (rawSym != "" ? rawSym : sym));
      return;
   }
   double point    = SymbolInfoDouble(sym, SYMBOL_POINT);
   double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   int    digits   = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(tickSize <= 0) tickSize = point;
   double stopsLvl = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * point;
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   double buf = InpBreakevenBufferPts * point;
   string tag = CleanTag(ExtractJsonString(json, "tag"));   // only this strategy's position(s)

   // If a position carries this exact tag, move only those; otherwise (old app / comment
   // stripped by the broker) fall back to same-side positions not tagged for another strategy.
   bool haveExact = false;
   if(tag != "")
   {
      for(int k = PositionsTotal() - 1; k >= 0; k--)
      {
         ulong tk = PositionGetTicket(k);
         if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != sym) continue;
         if(!IsOurPosition()) continue;
         if(PositionTag() == tag) { haveExact = true; break; }
      }
   }

   int moved = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != sym) continue;
      if(!IsOurPosition()) continue;

      ENUM_POSITION_TYPE ptype = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(isBuy && ptype != POSITION_TYPE_BUY) continue;
      if(!isBuy && ptype != POSITION_TYPE_SELL) continue;
      if(tag != "")
      {
         string ptag = PositionTag();
         if(haveExact && ptag != tag) continue;
         if(!haveExact && ptag != "" && ptag != tag) continue;
      }

      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL = PositionGetDouble(POSITION_SL);
      double curTP = PositionGetDouble(POSITION_TP);

      double newSL = NormalizePriceToTick(isBuy ? open + buf : open - buf, tickSize, digits);

      bool improves = isBuy ? (curSL == 0 || newSL > curSL) : (curSL == 0 || newSL < curSL);
      bool validNow = isBuy ? (newSL <= bid - stopsLvl) : (newSL >= ask + stopsLvl);
      if(!improves || !validNow) continue;

      if(trade.PositionModify(ticket, newSL, curTP))
      {
         moved++;
         Print("BREAKEVEN: ticket #", ticket, " SL -> ", DoubleToString(newSL, digits));
      }
      else
         Print("BREAKEVEN modify failed: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
   }

   if(moved > 0)
      SendAckToApp("BREAKEVEN", IntegerToString(moved) + " position(s) moved to breakeven");
}

//+------------------------------------------------------------------+
//| AI breakeven: tag A, any symbol, this EA's magic. Once.          |
//| Trigger: closeable profit (after spread) >= R x |open - SL|.     |
//+------------------------------------------------------------------+
void ManageAiBreakeven()
{
   if(!g_aiBreakevenEnabled) return;
   double triggerR = (InpAiBeTriggerR > 0 ? InpAiBeTriggerR : 1.0);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!IsOurPosition()) continue;
      if(PositionTag() != "A") continue;

      string sym = PositionGetString(POSITION_SYMBOL);
      if(!SymbolIsGold(sym)) continue;   // v3.29: leave leftover non-gold SL/TP untouched
      ENUM_POSITION_TYPE ptype = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      bool isBuy = (ptype == POSITION_TYPE_BUY);

      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL = PositionGetDouble(POSITION_SL);
      double curTP = PositionGetDouble(POSITION_TP);
      if(curSL == 0) continue;

      // Already at/beyond entry: already moved (or SL was placed there) — once only
      if(isBuy  && curSL >= open) continue;
      if(!isBuy && curSL <= open) continue;

      double slDist = MathAbs(open - curSL);
      if(slDist <= 0) continue;

      if(!SymbolInfoInteger(sym, SYMBOL_SELECT))
         SymbolSelect(sym, true);

      double point    = SymbolInfoDouble(sym, SYMBOL_POINT);
      double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      int    digits   = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      if(point <= 0) continue;
      if(tickSize <= 0) tickSize = point;
      double stopsLvl = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * point;
      double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
      double bid = SymbolInfoDouble(sym, SYMBOL_BID);
      if(ask <= 0 || bid <= 0) continue;

      double profit = isBuy ? (bid - open) : (open - ask);
      if(profit < triggerR * slDist) continue;

      double buf = (InpAiBeBufferUsd >= 0 ? InpAiBeBufferUsd : 0.10);

      double newSL = NormalizePriceToTick(isBuy ? open + buf : open - buf, tickSize, digits);

      bool improves = isBuy ? (newSL > curSL) : (newSL < curSL);
      bool validNow = isBuy ? (newSL <= bid - stopsLvl) : (newSL >= ask + stopsLvl);
      if(!improves || !validNow) continue;

      if(trade.PositionModify(ticket, newSL, curTP))
         Print("AI BREAKEVEN: ticket #", ticket, " ", sym, " SL -> ", DoubleToString(newSL, digits));
      else
         Print("AI BREAKEVEN modify failed: #", ticket, " ",
               trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
   }
}


//+------------------------------------------------------------------+
//| Security checks: account type, age, duplicate id, signature      |
//+------------------------------------------------------------------+
bool ValidateEnvelope(string json, string id, string accType, long ts, string canonical, string &why)
{
   if(id == "")
   {
      why = "missing id";
      return false;
   }

   // 1) Signature (HMAC-SHA256 over the canonical text)
   string sig = ExtractJsonString(json, "sig");
   if(StringLen(InpSecret) > 0)
   {
      string expected = HmacSha256Hex(InpSecret, canonical);
      StringToLower(sig);
      if(sig == "" || sig != expected)
      {
         why = "bad or missing signature";
         return false;
      }
   }
   else if(InpRequireSignature)
   {
      why = "no secret configured";
      return false;
   }

   // 2) Account type must match the account this EA is attached to
   if(accType != AccountTypeText())
   {
      why = "account type mismatch (order=" + accType + ", this account=" + AccountTypeText() + ")";
      return false;
   }

   // 3) Freshness
   long nowGmt = (long)TimeGMT();
   if(ts <= 0 || MathAbs(nowGmt - ts) > InpMaxAgeSec)
   {
      why = "stale or future timestamp (diff " + IntegerToString((int)(nowGmt - ts)) + "s). Check the PC clock.";
      return false;
   }

   // 4) Replay protection
   if(SeenBefore(id))
   {
      why = "duplicate id";
      return false;
   }
   RememberId(id);
   return true;
}

bool SeenBefore(string id)
{
   for(int i = 0; i < ArraySize(g_seenIds); i++)
      if(g_seenIds[i] == id) return true;
   return false;
}

void RememberId(string id)
{
   int n = ArraySize(g_seenIds);
   if(n >= 200)
   {
      for(int i = 1; i < n; i++) g_seenIds[i - 1] = g_seenIds[i];
      g_seenIds[n - 1] = id;
      return;
   }
   ArrayResize(g_seenIds, n + 1);
   g_seenIds[n] = id;
}

//+------------------------------------------------------------------+
//| HMAC-SHA256 (hex, lowercase)                                     |
//+------------------------------------------------------------------+
void StrToBytes(string s, uchar &out[])
{
   int n = StringToCharArray(s, out, 0, WHOLE_ARRAY, CP_UTF8);
   if(n > 0 && out[n - 1] == 0)
      ArrayResize(out, n - 1);
}

bool Sha256(const uchar &data[], uchar &out[])
{
   uchar emptyKey[];
   ArrayResize(emptyKey, 0);
   return CryptEncode(CRYPT_HASH_SHA256, data, emptyKey, out) > 0;
}

string HmacSha256Hex(string key, string message)
{
   uchar k[], m[];
   StrToBytes(key, k);
   StrToBytes(message, m);

   if(ArraySize(k) > 64)
   {
      uchar hk[];
      if(!Sha256(k, hk)) return "";
      ArrayResize(k, ArraySize(hk));
      ArrayCopy(k, hk, 0, 0, WHOLE_ARRAY);
   }

   int ks = ArraySize(k);
   ArrayResize(k, 64);
   for(int i = ks; i < 64; i++) k[i] = 0;

   int ms = ArraySize(m);
   uchar ipad[], opad[];
   ArrayResize(ipad, 64 + ms);
   ArrayResize(opad, 64 + 32);

   for(int i = 0; i < 64; i++)
   {
      ipad[i] = (uchar)(k[i] ^ 0x36);
      opad[i] = (uchar)(k[i] ^ 0x5C);
   }
   for(int j = 0; j < ms; j++)
      ipad[64 + j] = m[j];

   uchar inner[];
   if(!Sha256(ipad, inner)) return "";
   for(int j = 0; j < 32; j++)
      opad[64 + j] = inner[j];

   uchar mac[];
   if(!Sha256(opad, mac)) return "";

   string hex = "";
   for(int i = 0; i < ArraySize(mac); i++)
      hex += StringFormat("%02x", (int)mac[i]);
   return hex;
}

//+------------------------------------------------------------------+
//| Normalize price to exact broker tick size                        |
//+------------------------------------------------------------------+
double NormalizePriceToTick(double price, double tickSize, int digits)
{
   if(price <= 0) return 0.0;
   double steps = MathRound(price / tickSize);
   return NormalizeDouble(steps * tickSize, digits);
}

//+------------------------------------------------------------------+
//| Multi-key helper                                                 |
//+------------------------------------------------------------------+
string FirstNonEmptyString(string json, string k1, string k2, string k3, string k4)
{
   string v = ExtractJsonString(json, k1);
   if(v != "") return v;
   v = ExtractJsonString(json, k2);
   if(v != "") return v;
   v = ExtractJsonString(json, k3);
   if(v != "") return v;
   return ExtractJsonString(json, k4);
}

//+------------------------------------------------------------------+
//| Live spread and volume rules for the connected account            |
//+------------------------------------------------------------------+
double LiveSpreadPrice(string sym)
{
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   if(bid > 0 && ask >= bid) return ask - bid;
   int pts = (int)SymbolInfoInteger(sym, SYMBOL_SPREAD);
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   return (pts > 0 && point > 0) ? pts * point : 0;
}

string SymbolSpecObject(string sym)
{
   if(sym == "") return "";
   if(!SymbolSelect(sym, true)) return "";
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   if(bid <= 0) return "";
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double spread = LiveSpreadPrice(sym);
   double vmin  = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double vstep = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   double vmax  = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   double csize = SymbolInfoDouble(sym, SYMBOL_TRADE_CONTRACT_SIZE);
   double tval  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
   double tsz   = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   return "{\"symbol\":\"" + sym + "\",\"spread\":" + DoubleToString(spread, digits) +
          ",\"lotMin\":" + DoubleToString(vmin, 2) + ",\"lotStep\":" + DoubleToString(vstep, 2) +
          ",\"lotMax\":" + DoubleToString(vmax, 2) +
          ",\"bid\":" + DoubleToString(bid, digits) +
          ",\"ask\":" + DoubleToString(ask, digits) + ",\"contractSize\":" + DoubleToString(csize, 8) + ",\"tickValue\":" + DoubleToString(tval, 8) + ",\"tickSize\":" + DoubleToString(tsz, 8) + "}";
}

void SpecsAddUnique(string &names[], string raw)
{
   if(raw == "") return;
   int n = ArraySize(names);
   for(int i = 0; i < n; i++)
      if(names[i] == raw) return;
   ArrayResize(names, n + 1);
   names[n] = raw;
}

string AccountSpecsJson()
{
   string names[];
   SpecsAddUnique(names, InpDefaultSymbol);
   SpecsAddUnique(names, InpStreamSymbol);
   SpecsAddUnique(names, _Symbol);
   SpecsAddUnique(names, "GOLD");
   SpecsAddUnique(names, "GOLDmicro");
   SpecsAddUnique(names, "GOLD24-7");
   SpecsAddUnique(names, "XAUUSD");
   string parts = "";
   for(int i = 0; i < ArraySize(names); i++)
   {
      string one = SymbolSpecObject(names[i]);
      if(one == "") continue;
      if(parts != "") parts += ",";
      parts += one;
   }
   return "\"accountType\":\"" + AccountTypeText() + "\",\"specs\":[" + parts + "]";
}

string StreamSpecFields(string sym)
{
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   return "\"spread\":" + DoubleToString(LiveSpreadPrice(sym), digits) +
          ",\"accountType\":\"" + AccountTypeText() + "\"" +
          ",\"lotMin\":" + DoubleToString(SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN), 2) +
          ",\"lotStep\":" + DoubleToString(SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP), 2) +
          ",\"lotMax\":" + DoubleToString(SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX), 2) + ",\"contractSize\":" + DoubleToString(SymbolInfoDouble(sym, SYMBOL_TRADE_CONTRACT_SIZE), 8) + ",\"tickValue\":" + DoubleToString(SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE), 8) + ",\"tickSize\":" + DoubleToString(SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE), 8);
}

void SpecsTick()
{
   static datetime nextTry = 0;
   datetime now = TimeGMT();
   if(g_lastSpecsSent > 0 && now - g_lastSpecsSent < 1800) return;   // v3.30: at most every 30 minutes
   if(now < nextTry || now < g_pubPauseTo) return;
   nextTry = now + 120;
   string payload = "{\"source\":\"MT5\",\"type\":\"SPECS\",\"symbol\":\"" + ResolveSymbol(InpDefaultSymbol) +
                    "\",\"t\":" + IntegerToString((long)now) + "," + AccountSpecsJson() + "}";
   // Prefer the stream topic if one is set (the app polls that URL); otherwise the command topic.
   string url = (StringLen(InpStreamUrl) > 0 ? InpStreamUrl : InpNtfyUrl);
   char   post[], result[];
   string headers = "Content-Type: application/json\r\nPriority: min\r\nFirebase: no\r\n";
   string resHeaders;
   StringToCharArray(payload, post, 0, StringLen(payload), CP_UTF8);
   if(PubPost(PUB_STATUS, "SPECS", url, headers, 3000, post, result, resHeaders) == 200)
      g_lastSpecsSent = now;
}

//+------------------------------------------------------------------+
//| Send confirmation back to the app (no account number is sent)    |
//+------------------------------------------------------------------+
void SendAckToApp(string status, string detail)
{
   datetime now = TimeGMT();
   int cls = PUB_TRADE;                       // CLOSED / BREAKEVEN / PENDING are trade messages
   if(status == "CONNECTED")
   {
      // v3.30: one reply per minute whatever the app sends (CONNECT / PING / STATUS), no retries, no sleeping
      if(now - g_lastConnectAck < 60) return;
      cls = PUB_STATUS;
   }
   else if(status == "AI_CONFIG")
   {
      if(now - g_lastCfgAck < 120) return;    // config acks are optional: at most one per 2 minutes
      cls = PUB_STATUS;
   }
   else if(status == "REJECT")
   {
      cls = PUB_STATUS;                        // v3.32: rate-limited in OrderReject(), silent on the phone
   }
   if(cls == PUB_STATUS && now < g_pubPauseTo) return;

   string payload = "{\"source\":\"MT5\",\"status\":\"" + status + "\",\"detail\":\"" + detail + "\"," + AccountSpecsJson() + "}";
   char   post[], result[];
   // v3.32: status acks never buzz a phone (min priority, no push). Trade acks (CLOSED / BREAKEVEN / ...) get a Title and
   // high priority so ntfy's own iOS app can push them while this app is asleep. The JSON body is unchanged.
   string headers = (cls == PUB_STATUS)
                    ? "Content-Type: application/json\r\nPriority: min\r\nFirebase: no\r\n"
                    : "Content-Type: application/json\r\nPriority: high\r\nTitle: Gold " + status + "\r\nTags: gold\r\n";
   string resHeaders;

   StringToCharArray(payload, post, 0, StringLen(payload), CP_UTF8);
   int ackRes = PubPost(cls, status, InpNtfyUrl, headers, 3000, post, result, resHeaders);
   if(ackRes == 200)
   {
      if(status == "CONNECTED") g_lastConnectAck = now;
      if(status == "AI_CONFIG") g_lastCfgAck = now;
   }
}

//+------------------------------------------------------------------+
//| Fill confirmation for the app (Trade Alerts). Counted in the     |
//| same ntfy daily budget as other acks. No account number is sent. |
//+------------------------------------------------------------------+
void SendFillAckToApp(ulong orderId, string action, string sym, double lot, double price, double sl, double tp, string cmt)
{
   string tag = "";
   if(StringFind(cmt, "XAUGoldPro-") == 0)
      tag = CleanTag(TagPart(cmt));
   string kind = (tag == "A") ? "AI" : "Strategy";
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(digits < 0) digits = 2;
   string detail = action + " " + DoubleToString(lot, 2) + " " + sym +
                   " @ " + DoubleToString(price, digits) +
                   " | SL: " + DoubleToString(sl, digits) +
                   " | TP: " + DoubleToString(tp, digits);
   string payload = "{\"source\":\"MT5\",\"type\":\"ACK\",\"status\":\"FILL\"" +
                    ",\"orderId\":\"" + IntegerToString(orderId) + "\"" +
                    ",\"symbol\":\"" + AiEscapeJson(sym) + "\"" +
                    ",\"action\":\"" + AiEscapeJson(action) + "\"" +
                    ",\"lot\":" + DoubleToString(lot, 2) +
                    ",\"price\":" + DoubleToString(price, digits) +
                    ",\"sl\":" + DoubleToString(sl, digits) +
                    ",\"tp\":" + DoubleToString(tp, digits) +
                    ",\"tag\":\"" + AiEscapeJson(tag) + "\"" +
                    ",\"kind\":\"" + kind + "\"" +
                    ",\"detail\":\"" + AiEscapeJson(detail) + "\"," +
                    AccountSpecsJson() + "}";
   char   post[], result[];
   // v3.32: Title + high priority so ntfy's own iOS app can push the fill while this app is asleep (body unchanged).
   string headers = "Content-Type: application/json\r\nPriority: high\r\nTitle: " + kind + " " + action + " " + sym +
                    " " + DoubleToString(lot, 2) + " lot\r\nTags: chart_with_upwards_trend\r\n";
   string resHeaders;

   StringToCharArray(payload, post, 0, StringLen(payload), CP_UTF8);
   PubPost(PUB_TRADE, "FILL", InpNtfyUrl, headers, 3000, post, result, resHeaders);   // trade alerts use the reserved part of the budget
}


//+------------------------------------------------------------------+
//| GOLD24-7 live chart: PRICE + BARS messages for the app            |
//| Only while the app asked (STREAM) in the last 5 minutes.          |
//| On ntfy.sh it protects the order polling (shared request limit:   |
//| burst 60, +1 per 5 s per IP) and the 250 messages/day cap.        |
//+------------------------------------------------------------------+
string StreamResolveSymbol()
{
   if(SymbolSelect(InpStreamSymbol, true) && SymbolInfoDouble(InpStreamSymbol, SYMBOL_BID) > 0)
      return InpStreamSymbol;
   string found = FindSymbolWithSuffix(InpStreamSymbol);
   if(found != "") return found;
   // Chart fallback only if this chart itself is the gold stream symbol (suffix included).
   if(SymbolIsGold(_Symbol))
   {
      string up = _Symbol; StringToUpper(up);
      string want = InpStreamSymbol; StringToUpper(want);
      if(StringFind(up, want) == 0 && SymbolInfoDouble(_Symbol, SYMBOL_BID) > 0)
         return _Symbol;
   }
   return "";
}

bool StreamOnNtfySh()
{
   string u = (StringLen(InpStreamUrl) > 0 ? InpStreamUrl : InpNtfyUrl);
   return NtfyFreeTier(u);
}

// Stream and order polling go to the same ntfy.sh server -> they share this PC's request limit
bool StreamSharesPollLimit()
{
   return StreamOnNtfySh() && NtfyFreeTier(InpNtfyUrl);
}

void StreamTick()
{
   datetime now = TimeGMT();

   // request-bucket estimate: refill, then pay for the poll that just ran
   if(g_lastRefill == 0) g_lastRefill = now;
   g_tokens = MathMin(60.0, g_tokens + (double)(now - g_lastRefill) / 5.0);
   g_lastRefill = now;
   if(g_pollMade) { g_tokens -= 1.0; g_pollMade = false; }       // pay only for a poll that really went out
   if(g_tokens < 0.0) g_tokens = 0.0;                              // estimate only: never let it stall polling for long

   if(!StreamAllowed() || now >= g_streamUntil || now < g_streamPauseTo) return;

   StreamDayReset(now);

   // While the signal feed runs, the app's chart uses its M5/M15/M30 bars (no M1 BARS needed)
   bool barsDue  = (!SigFeedActive() && now - g_lastBarsSent >= 60);
   int  priceEvery = MathMax(InpStreamSeconds, 5);
   if(StreamOnNtfySh()) priceEvery = MathMax(priceEvery, 30);        // ntfy.sh: at most one PRICE per 30 s
   if(StreamOnNtfySh() && InpStreamDailyMax > 0)
   {
      // keep enough of the daily ntfy.sh budget for the signal feed; slow the live price down when it gets low
      int left = InpStreamDailyMax - g_streamCount - SigReserve(now);
      if(left <= 0) return;
      if(left <= 40)       priceEvery = MathMax(priceEvery, 60);
      else if(left <= 100) priceEvery = MathMax(priceEvery, 30);
   }
   bool priceDue = (now - g_lastPriceSent >= priceEvery);
   if(!barsDue && !priceDue) return;
   if(StreamSharesPollLimit() && g_tokens < 20.0) return;   // keep headroom so order polling never gets 429

   string sym = StreamResolveSymbol();
   if(sym == "") return;
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);

   string payload = "";
   if(barsDue)
      payload = StreamBarsJson(sym, digits);
   if(payload == "")
   {
      if(!priceDue) return;
      double bid = SymbolInfoDouble(sym, SYMBOL_BID);
      double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
      if(bid <= 0 || ask <= 0) return;
      // only on a price change; unchanged price -> heartbeat every 120 s so the app doesn't show "stale"
      if(bid == g_lastBidSent && ask == g_lastAskSent && now - g_lastPriceSent < 120) return;
      payload = "{\"source\":\"MT5\",\"type\":\"PRICE\",\"symbol\":\"" + sym + "\",\"bid\":" + DoubleToString(bid, digits) +
                ",\"ask\":" + DoubleToString(ask, digits) + ",\"t\":" + IntegerToString((long)now) + "," +
                StreamSpecFields(sym) + "," + AccountSpecsJson() + "}";
      if(StreamPost(payload)) { g_lastPriceSent = now; g_lastBidSent = bid; g_lastAskSent = ask; }
   }
   else if(StreamPost(payload))
   {
      g_lastBarsSent = now;
      g_lastPriceSent = now;              // BARS carries bid/ask too
   }
}

// Last closed M1 bars (oldest first) + current bid/ask, kept under ntfy's 4096-byte message limit.
string StreamBarsJson(string sym, int digits)
{
   MqlRates r[];
   int n = CopyRates(sym, PERIOD_M1, 1, 90, r);
   if(n <= 0) return "";
   long offset = (long)TimeTradeServer() - (long)TimeGMT();          // server time -> GMT
   offset = (long)MathRound((double)offset / 900.0) * 900;
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);

   for(int start = 0; start < n; start += 10)
   {
      long t0 = (long)r[start].time - offset;
      string b = "";
      for(int i = start; i < n; i++)
      {
         if(b != "") b += ",";
         b += "[" + IntegerToString(((long)r[i].time - (long)r[start].time) / 60) + "," +
              DoubleToString(r[i].open, digits) + "," + DoubleToString(r[i].high, digits) + "," +
              DoubleToString(r[i].low, digits) + "," + DoubleToString(r[i].close, digits) + "]";
      }
      string js = "{\"source\":\"MT5\",\"type\":\"BARS\",\"symbol\":\"" + sym + "\",\"tf\":60,\"t0\":" + IntegerToString(t0) +
                  ",\"bid\":" + DoubleToString(bid, digits) + ",\"ask\":" + DoubleToString(ask, digits) +
                  ",\"t\":" + IntegerToString((long)TimeGMT()) + "," + StreamSpecFields(sym) + ",\"b\":[" + b + "]}";
      if(StringLen(js) <= 3900) return js;   // drop the oldest 10 bars until it fits
   }
   return "";
}

bool StreamPost(string payload)
{
   string url = (StringLen(InpStreamUrl) > 0 ? InpStreamUrl : InpNtfyUrl);
   char   post[], result[];
   // Priority min + Firebase no: never shows up as a phone notification
   string headers = "Content-Type: application/json\r\nPriority: min\r\nFirebase: no\r\nTags: chart\r\n";
   string resHeaders;
   StringToCharArray(payload, post, 0, StringLen(payload), CP_UTF8);
   int res = PubPost(PUB_STATUS, "STREAM", url, headers, 3000, post, result, resHeaders);
   if(res == -2) { g_streamPauseTo = TimeGMT() + 60; return false; }   // gate said no (paused / budget): try again in a minute
   if(res == 200) { g_stream429 = 0; g_streamCount++; StreamSaveCounter(); return true; }
   int pauseMin = 1;
   if(res == 429)
   {
      g_stream429++;
      pauseMin = (g_stream429 <= 1 ? 10 : (g_stream429 == 2 ? 20 : (g_stream429 == 3 ? 40 : 60)));   // 10, 20, 40, 60 min
   }
   g_streamPauseTo = TimeGMT() + pauseMin * 60;
   StreamSaveCounter();
   Print("Stream publish failed (", res, "). Pausing the GOLD24-7 stream for ", pauseMin, " min.");
   return false;
}

// Daily publish counter kept in terminal global variables (survives EA restarts; resets at 00:00 GMT)
void StreamSaveCounter()
{
   GlobalVariableSet("XAUGoldPro_StreamDay", (double)g_streamDay);
   GlobalVariableSet("XAUGoldPro_StreamCount", (double)g_streamCount);
   GlobalVariableSet("XAUGoldPro_StreamPauseTo", (double)g_streamPauseTo);
}
void StreamLoadCounter()
{
   StreamDayReset(TimeGMT());
   if(GlobalVariableCheck("XAUGoldPro_StreamDay") &&
      (int)GlobalVariableGet("XAUGoldPro_StreamDay") == g_streamDay)
   {
      g_streamCount = (int)GlobalVariableGet("XAUGoldPro_StreamCount");
      if(GlobalVariableCheck("XAUGoldPro_StreamPauseTo"))
         g_streamPauseTo = (datetime)(long)GlobalVariableGet("XAUGoldPro_StreamPauseTo");
      Print("GOLD24-7 stream: ", g_streamCount, " ntfy messages already sent today");
   }
}

//+------------------------------------------------------------------+
//| GOLD24-7 signal feed: M5/M15/M30/H1 closed bars for the app       |
//| TFB message: {"source":"MT5","type":"TFB","symbol":..,"full":0/1, |
//|  "cad":min,"bid":..,"ask":..,"t":gmt,"s":[{"tf":min,"t0":gmt,     |
//|  "p0":cents,"q":[d,h,l,c,...],"g":[index,steps,...]},...]}        |
//| q per bar in cents: d = open - previous close, h = high - open,   |
//| l = open - low, c = close - open. g lists time gaps (steps != 1). |
//| Full snapshot = 4 messages (one per timeframe) when the app asks. |
//| Update = 1 message right after each bar close (cadence adapts to  |
//| the ntfy.sh daily budget: entry TF, else 15, 30 or 60 minutes).   |
//+------------------------------------------------------------------+
void StreamDayReset(datetime now)
{
   MqlDateTime dt; TimeToStruct(now, dt);
   if(dt.day_of_year != g_streamDay) { g_streamDay = dt.day_of_year; g_streamCount = 0; g_fullToday = 0; }
}

bool SigFeedActive()
{
   return (SigAllowed() && TimeGMT() < g_sigUntil);
}

void HandleSigFeedRequest(string json)
{
   if(!SigAllowed()) return;
   int tf = (int)ExtractJsonDouble(json, "tf");
   if(tf != 5 && tf != 15 && tf != 30) tf = 15;
   datetime now = TimeGMT();
   if(tf != g_sigTf) g_lastSigSlot = 0;
   g_sigTf = tf;
   g_sigUntil = now + 4200;                                   // 70 min lease, the app renews it
   if(ExtractJsonDouble(json, "full") > 0.5) g_sigNeedFull = true;      // the app asks only when its history is missing / has a gap
}

// Messages the signal feed still needs until ntfy's daily reset (00:00 UTC)
int SigReserve(datetime now)
{
   if(!SigFeedActive()) return 0;
   int cad = MathMax(g_sigTf, 15);
   long secLeft = 86400 - ((long)now % 86400);
   return (int)(secLeft / (cad * 60)) + 1 + 4;
}

// Update cadence in minutes (0 = budget used up for today)
int SigCadenceMinutes(datetime now)
{
   if(!(StreamOnNtfySh() && InpStreamDailyMax > 0)) return g_sigTf;
   int cands[4] = {5, 15, 30, 60};
   long secLeft = 86400 - ((long)now % 86400);
   for(int i = 0; i < 4; i++)
   {
      int c = cands[i];
      if(c < g_sigTf || (c % g_sigTf) != 0) continue;
      int need = (int)(secLeft / (c * 60)) + 1;
      if(g_streamCount + need + 4 <= InpStreamDailyMax) return c;
   }
   return (g_streamCount < InpStreamDailyMax) ? 60 : 0;
}

long SigGmtOffset()
{
   long offset = (long)TimeTradeServer() - (long)TimeGMT();          // server time -> GMT
   return (long)MathRound((double)offset / 900.0) * 900;
}

// Last `count` CLOSED bars of one timeframe, compact (see above). "" if no data.
// unit 1 = cents; unit 10 = 10 cents (only used if a very volatile H1 history would not fit in one message)
string SigSeriesJson(string sym, ENUM_TIMEFRAMES tf, int count, int unit = 1)
{
   MqlRates r[];
   int got = CopyRates(sym, tf, 0, count + 1, r);
   if(got <= 0) return "";
   long psec = (long)PeriodSeconds(tf);
   long srvNow = (long)TimeTradeServer();
   int n = got;
   while(n > 0 && (long)r[n - 1].time + psec > srvNow) n--;       // drop the forming bar
   int start = MathMax(0, n - count);
   if(n - start < 1) return "";

   string q = "";
   string g = "";
   long prevC = 0;
   for(int i = start; i < n; i++)
   {
      long o = (long)MathRound(r[i].open * 100.0 / unit);
      long h = (long)MathRound(r[i].high * 100.0 / unit);
      long l = (long)MathRound(r[i].low * 100.0 / unit);
      long c = (long)MathRound(r[i].close * 100.0 / unit);
      long d = (i == start) ? 0 : (o - prevC);
      if(q != "") q += ",";
      q += IntegerToString(d) + "," + IntegerToString(h - o) + "," + IntegerToString(o - l) + "," + IntegerToString(c - o);
      if(i > start)
      {
         long steps = ((long)r[i].time - (long)r[i - 1].time) / psec;
         if(steps != 1)
         {
            if(g != "") g += ",";
            g += IntegerToString(i - start) + "," + IntegerToString(steps);
         }
      }
      prevC = c;
   }
   long p0 = (long)MathRound(r[start].open * 100.0 / unit);
   long t0 = (long)r[start].time - SigGmtOffset();
   return "{\"tf\":" + IntegerToString(psec / 60) + ",\"t0\":" + IntegerToString(t0) + ",\"p0\":" + IntegerToString(p0) +
          ",\"u\":" + IntegerToString(unit) + ",\"q\":[" + q + "],\"g\":[" + g + "]}";
}

string SigWrap(string sym, string seriesArr, bool full, int cad)
{
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   return "{\"source\":\"MT5\",\"type\":\"TFB\",\"symbol\":\"" + sym + "\",\"full\":" + (full ? "1" : "0") +
          ",\"cad\":" + IntegerToString(cad) + ",\"bid\":" + DoubleToString(bid, digits) + ",\"ask\":" + DoubleToString(ask, digits) +
          ",\"t\":" + IntegerToString((long)TimeGMT()) + ",\"s\":" + seriesArr + "}";
}

// Full history: one message per timeframe, each kept under ntfy's 4096-byte limit
bool SigBuildFull(string sym, int cad, string &msgs[])
{
   ENUM_TIMEFRAMES tfs[4] = {PERIOD_M5, PERIOD_M15, PERIOD_M30, PERIOD_H1};
   int bars = MathMax(205, MathMin(InpSignalBars, 300));
   ArrayResize(msgs, 4);
   for(int i = 0; i < 4; i++)
   {
      msgs[i] = "";
      for(int unit = 1; unit <= 10 && msgs[i] == ""; unit += 9)
      {
         for(int n = bars; n >= 205; n -= 5)
         {
            string s = SigSeriesJson(sym, tfs[i], n, unit);
            if(s == "") return false;                               // history not ready yet, try again later
            string js = SigWrap(sym, "[" + s + "]", true, cad);
            if(StringLen(js) <= 3900) { msgs[i] = js; break; }
         }
      }
      if(msgs[i] == "")
      {
         Print("GOLD24-7 signal feed: bars too large for one ntfy message (", EnumToString(tfs[i]), ")");
         return false;
      }
   }
   return true;
}

string SigUpdateJson(string sym, int cad)
{
   ENUM_TIMEFRAMES tfs[4] = {PERIOD_M5, PERIOD_M15, PERIOD_M30, PERIOD_H1};
   int mins[4] = {5, 15, 30, 60};
   string arr = "";
   for(int i = 0; i < 4; i++)
   {
      int n = MathMin(cad / mins[i] + 3, 20);                       // overlaps the previous update
      string s = SigSeriesJson(sym, tfs[i], n);
      if(s == "") continue;
      if(arr != "") arr += ",";
      arr += s;
   }
   if(arr == "") return "";
   return SigWrap(sym, "[" + arr + "]", false, cad);
}

void SigTick()
{
   datetime now = TimeGMT();
   if(!SigFeedActive() || now < g_streamPauseTo) return;
   StreamDayReset(now);
   if(StreamSharesPollLimit() && g_tokens < 15.0) return;       // order polling first
   bool capped = (StreamOnNtfySh() && InpStreamDailyMax > 0);
   string sym = StreamResolveSymbol();
   if(sym == "") return;
   int cad = SigCadenceMinutes(now);

   if(g_sigNeedFull)
   {
      if(g_lastFullSent > 0 && now - g_lastFullSent < 600) return;     // max one snapshot per 10 min
      if(capped && (g_streamCount + 4 > InpStreamDailyMax || g_fullToday >= 12)) return;
      string msgs[];
      if(!SigBuildFull(sym, (cad > 0 ? cad : 60), msgs)) return;
      g_lastFullSent = now;
      for(int i = 0; i < ArraySize(msgs); i++)
         if(!StreamPost(msgs[i])) return;                               // StreamPost pauses after a failure
      g_sigNeedFull = false;
      g_fullToday++;
      if(cad > 0) g_lastSigSlot = (datetime)((long)now - ((long)now % (cad * 60)));
      return;
   }

   if(cad <= 0) return;
   long slot = (long)now - ((long)now % (cad * 60));
   if(slot <= (long)g_lastSigSlot) return;
   if((long)now - slot < 3) return;                                     // let the new bar open first
   string js = SigUpdateJson(sym, cad);
   if(js == "") return;
   if(StringLen(js) > 4000) { g_sigNeedFull = true; g_lastSigSlot = (datetime)slot; return; }
   if(StreamPost(js)) g_lastSigSlot = (datetime)slot;
}

//+------------------------------------------------------------------+
//| v3.41 Analyze chart bars (on demand, read-only)                   |
//| App -> EA: {"action":"ANALYZE","source":"APP","mask":31}          |
//|   mask bits: 1 = M5, 2 = M15, 4 = M30, 8 = H1, 16 = H4            |
//| EA -> app: one ABARS message per timeframe, same compact series   |
//|   as TFB: {"source":"MT5","type":"ABARS","symbol":<gold symbol>,  |
//|   "full":1,"cad":0,"bid":..,"ask":..,"t":..,"s":[{tf,t0,p0,u,q,g}]}|
//| Sent one per timer tick, never on its own schedule: no request =  |
//| no message. Same timeframe at most once per 2 min, daily cap.     |
//+------------------------------------------------------------------+
void AnaHandleRequest(string json)
{
   if(!InpAnalyzeBars) return;
   int mask = (int)ExtractJsonDouble(json, "mask");
   if(mask <= 0 || mask > 31) mask = 31;
   g_anaQueue |= mask;
}

void AnaTick()
{
   if(g_anaQueue == 0) return;
   datetime now = TimeGMT();
   MqlDateTime dt; TimeToStruct(now, dt);
   if(dt.day_of_year != g_anaDay) { g_anaDay = dt.day_of_year; g_anaCount = 0; }
   if(now < g_pubPauseTo) return;                                      // ntfy 429 pause: wait (the app asks again later)
   if(now - g_anaLastSent < 10) return;                                // max one ANALYZE message per 10 s
   string url = (StringLen(InpStreamUrl) > 0 ? InpStreamUrl : InpNtfyUrl);
   int cap = InpAnalyzeDailyMax;
   if(NtfyFreeTier(url) && cap > 20) cap = 20;
   if(cap < 0) cap = 0;
   if(g_anaCount >= cap)
   {
      Print("ANALYZE bars skipped: daily cap ", cap, " reached (InpAnalyzeDailyMax)");
      g_anaQueue = 0;
      return;
   }
   if(StreamSharesPollLimit() && g_tokens < 15.0) return;            // order polling first
   string sym = GoldTradeSymbol();
   if(sym == "") { g_anaQueue = 0; return; }

   ENUM_TIMEFRAMES tfs[5] = {PERIOD_M5, PERIOD_M15, PERIOD_M30, PERIOD_H1, PERIOD_H4};
   for(int i = 0; i < 5; i++)
   {
      int bit = (1 << i);
      if((g_anaQueue & bit) == 0) continue;
      g_anaQueue &= ~bit;
      if(now - g_anaTfSent[i] < 120) continue;                         // same timeframe was just sent
      string js = "";
      for(int unit = 1; unit <= 10 && js == ""; unit += 9)
      {
         int minBars = (unit == 1 ? 230 : 150);                        // keep >= 230 bars (EMA 200) at $0.10 steps before going shorter
         for(int n = 300; n >= minBars; n -= 10)
         {
            string s = SigSeriesJson(sym, tfs[i], n, unit);
            if(s == "") break;                                         // no history yet
            string w = SigWrap(sym, "[" + s + "]", true, 0);
            StringReplace(w, "\"type\":\"TFB\"", "\"type\":\"ABARS\"");
            if(StringLen(w) <= 3900) { js = w; break; }
         }
      }
      if(js == "") { Print("ANALYZE bars: no ", EnumToString(tfs[i]), " history for ", sym, " yet"); continue; }
      char post[], result[];
      string resHeaders;
      string headers = "Content-Type: application/json\r\nPriority: min\r\nFirebase: no\r\nTags: chart\r\n";
      StringToCharArray(js, post, 0, StringLen(js), CP_UTF8);
      int res = PubPost(PUB_STATUS, "ANALYZE", url, headers, 4000, post, result, resHeaders);
      g_anaLastSent = now;
      if(res == 200) { g_anaTfSent[i] = now; g_anaCount++; }
      else if(res != -2) Print("ANALYZE bars publish failed (HTTP ", res, ")");
      return;                                                          // one message per tick
   }
}

//+------------------------------------------------------------------+
//| v3.43 LIVE BARS (read-only): the just-closed bars at the candle   |
//| close, for the app's six simple strategies (I V M D T C).         |
//| App -> EA: {"action":"LIVEBARS","source":"APP","mask":bits}       |
//|   mask bits: 1 = M5, 2 = M15, 4 = M30, 8 = H1, 16 = H4. Lease 70  |
//|   min; the app renews it every 50 min while a strategy is ON.     |
//| EA -> app: ABARS {"full":0,"inc":1,...,"s":[{tf,t0,p0,u,q,g}]}    |
//|   the last 4 closed bars of every timeframe that just closed, ONE |
//|   message per bar-close moment (timeframes closing together share |
//|   it), sent within about a second of the first tick of the new    |
//|   bar. The app merges them into the full series it got from       |
//|   ANALYZE. Daily cap InpLiveBarsDailyMax, inside the publish gate.|
//+------------------------------------------------------------------+
void LiveBarsHandleRequest(string json)
{
   if(!InpLiveBars) return;
   int mask = (int)ExtractJsonDouble(json, "mask");
   if(mask <= 0 || mask > 31) return;
   string sym = GoldTradeSymbol();
   ENUM_TIMEFRAMES tfs[5] = {PERIOD_M5, PERIOD_M15, PERIOD_M30, PERIOD_H1, PERIOD_H4};
   for(int i = 0; i < 5; i++)
   {
      if((mask & (1 << i)) == 0) { g_lbLastBar[i] = 0; continue; }
      if(sym != "" && ((g_lbMask & (1 << i)) == 0 || g_lbLastBar[i] == 0))
         g_lbLastBar[i] = iTime(sym, tfs[i], 1);                 // start from the bar that is closed now: nothing is re-sent
   }
   g_lbMask  = mask;
   g_lbUntil = TimeGMT() + 4200;
}

void LiveBarsTick()
{
   if(!InpLiveBars || g_lbMask == 0) return;
   datetime now = TimeGMT();
   if(now >= g_lbUntil) { g_lbMask = 0; return; }
   uint ms = GetTickCount();
   if(ms - g_lbLastCheck < 700) return;
   g_lbLastCheck = ms;
   string sym = GoldTradeSymbol();
   if(sym == "") return;
   ENUM_TIMEFRAMES tfs[5] = {PERIOD_M5, PERIOD_M15, PERIOD_M30, PERIOD_H1, PERIOD_H4};
   int newMask = 0;
   datetime tClosed[5];
   for(int i = 0; i < 5; i++)
   {
      tClosed[i] = 0;
      if((g_lbMask & (1 << i)) == 0) continue;
      datetime t1 = iTime(sym, tfs[i], 1);                          // open time of the last CLOSED bar
      if(t1 <= 0) continue;
      tClosed[i] = t1;
      if(g_lbLastBar[i] == 0) { g_lbLastBar[i] = t1; continue; }
      if(t1 != g_lbLastBar[i]) newMask |= (1 << i);
   }
   if(newMask == 0) return;
   MqlDateTime dt; TimeToStruct(now, dt);
   if(dt.day_of_year != g_lbDay) { g_lbDay = dt.day_of_year; g_lbCount = 0; }
   int cap = InpLiveBarsDailyMax;
   string url = (StringLen(InpStreamUrl) > 0 ? InpStreamUrl : InpNtfyUrl);
   if(NtfyFreeTier(url) && cap > 100) cap = 100;
   if(cap < 0) cap = 0;
   if(g_lbCount >= cap)
   {
      if(now - g_lbNote >= 3600) { g_lbNote = now; Print("LIVEBARS skipped: daily cap ", cap, " reached (InpLiveBarsDailyMax); the app falls back to ANALYZE requests"); }
      for(int i = 0; i < 5; i++) if((newMask & (1 << i)) != 0) g_lbLastBar[i] = tClosed[i];
      return;
   }
   if(now < g_pubPauseTo) return;                                   // ntfy 429 pause: keep it pending
   if(now - g_lbLastSent < 2) return;
   if(StreamSharesPollLimit() && g_tokens < 15.0) return;           // order polling first
   string arr = "";
   for(int i = 0; i < 5; i++)
   {
      if((newMask & (1 << i)) == 0) continue;
      string one = SigSeriesJson(sym, tfs[i], 4);
      if(one == "") continue;
      if(arr != "") arr += ",";
      arr += one;
   }
   if(arr == "") { for(int i = 0; i < 5; i++) if((newMask & (1 << i)) != 0) g_lbLastBar[i] = tClosed[i]; return; }
   string w = SigWrap(sym, "[" + arr + "]", false, 0);
   StringReplace(w, "\"type\":\"TFB\"", "\"type\":\"ABARS\"");
   StringReplace(w, "\"full\":0", "\"full\":0,\"inc\":1");
   char post[], result[];
   string resHeaders;
   string headers = "Content-Type: application/json\r\nPriority: min\r\nFirebase: no\r\nTags: chart\r\n";
   StringToCharArray(w, post, 0, StringLen(w), CP_UTF8);
   int res = PubPost(PUB_STATUS, "LIVEBARS", url, headers, 4000, post, result, resHeaders);
   if(res == 200)
   {
      g_lbCount++;
      g_lbLastSent = now;
      for(int i = 0; i < 5; i++) if((newMask & (1 << i)) != 0) g_lbLastBar[i] = tClosed[i];
   }
   else if(res != -2) { Print("LIVEBARS publish failed (HTTP ", res, ")"); g_lbLastSent = now; }
}

//+------------------------------------------------------------------+
//| Gold vs everything else. Never treat a non-gold chart (_Symbol)  |
//| as gold; the EA may be attached to any chart.                    |
//+------------------------------------------------------------------+
bool SymbolIsGold(string sym)
{
   string u = sym;
   StringToUpper(u);
   return (StringFind(u, "GOLD") >= 0 || StringFind(u, "XAU") >= 0);
}

void ApplyGoldTradingFromJson(string json)
{
   int pos = StringFind(json, "\"goldTrading\":");
   if(pos < 0) return;
   string rest = StringSubstr(json, pos + StringLen("\"goldTrading\":"));
   StringTrimLeft(rest);
   if(StringFind(rest, "true") == 0 || (StringLen(rest) > 0 && StringGetCharacter(rest, 0) == '1'))
      g_goldTradingEnabled = true;
   else if(StringFind(rest, "false") == 0 || (StringLen(rest) > 0 && StringGetCharacter(rest, 0) == '0'))
      g_goldTradingEnabled = false;
}

#define GV_GOLD_TRADING "XAUGoldPro_goldTrading"
#define GV_GOLD_AI      "XAUGoldPro_goldAI"

void PersistGoldGates()
{
   GlobalVariableSet(GV_GOLD_TRADING, g_goldTradingEnabled ? 1.0 : 0.0);
   GlobalVariableSet(GV_GOLD_AI,      g_aiWatcherEnabled ? 1.0 : 0.0);
}

void LoadGoldGates()
{
   // EA input false is a hard stop. Otherwise restore the last app GOLD-card / AI_CONFIG state
   // so an EA restart more than 120 s later does not fall back to opening gold again.
   g_goldTradingEnabled = InpGoldTradingEnabled;
   g_aiWatcherEnabled   = InpAiStartEnabled;
   if(InpGoldTradingEnabled && GlobalVariableCheck(GV_GOLD_TRADING))
      g_goldTradingEnabled = (GlobalVariableGet(GV_GOLD_TRADING) > 0.5);
   if(GlobalVariableCheck(GV_GOLD_AI))
      g_aiWatcherEnabled = (GlobalVariableGet(GV_GOLD_AI) > 0.5);
   if(!InpGoldTradingEnabled) g_goldTradingEnabled = false;
   if(!g_goldTradingEnabled) g_aiWatcherEnabled = false;
}

// GOLD card (id GOLD, or any gold broker symbol) is the source of truth for all gold symbols:
// Strategy auto OFF and AI Watcher OFF => no new gold on GOLD / GOLDmicro / XAUUSD / suffixes.
void ApplyGoldGatesFromPairs()
{
   // v3.29: gold enable comes only from AI_CONFIG goldTrading + InpGoldTradingEnabled / LoadGoldGates.
   // Persisted pairs power or a leftover PAIRS_CONFIG must not override those gates.
}

string ResolveGoldSymbol(string requested)
{
   string found;
   if(requested != "" && SymbolIsGold(requested))
   {
      found = FindSymbolWithSuffix(requested);
      if(found != "") return found;
   }
   if(InpDefaultSymbol != "" && SymbolIsGold(InpDefaultSymbol))
   {
      found = FindSymbolWithSuffix(InpDefaultSymbol);
      if(found != "") return found;
   }
   // Use the chart symbol only when this EA is actually on a gold chart (suffix ok).
   if(SymbolIsGold(_Symbol) && SymbolInfoDouble(_Symbol, SYMBOL_BID) > 0)
      return _Symbol;
   found = FindSymbolWithSuffix("GOLDmicro");
   if(found != "") return found;
   found = FindSymbolWithSuffix("GOLD");
   if(found != "") return found;
   found = FindSymbolWithSuffix("XAUUSD");
   if(found != "") return found;
   found = FindSymbolWithSuffix("GOLD24-7");
   if(found != "") return found;
   found = FindSymbolWithSuffix("XAUUSDm");
   if(found != "") return found;
   if(requested != "") return requested;
   return InpDefaultSymbol;
}

//+------------------------------------------------------------------+
//| Resolve XM symbol (GOLD vs GOLDmicro)                            |
//+------------------------------------------------------------------+
string ResolveSymbol(string requested)
{
   string req = requested;
   string reqU = req;
   StringToUpper(reqU);
   bool reqIsGold = (StringLen(req) == 0 || StringFind(reqU, "GOLD") >= 0 || StringFind(reqU, "XAU") >= 0);

   if(reqIsGold)
      return ResolveGoldSymbol(req);

   // v3.29 gold-only: never resolve non-gold aliases.
   return "";
}

bool IsOurPosition()
{
   if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) return false;
   string c = PositionGetString(POSITION_COMMENT);
   return (StringFind(c, "XAUGoldPro") == 0);
}

bool IsOurOrder()
{
   if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagicNumber) return false;
   string c = OrderGetString(ORDER_COMMENT);
   return (StringFind(c, "XAUGoldPro") == 0);
}

string GoldTradeSymbol()
{
   string req = (g_goldTradeSymbol != "" ? g_goldTradeSymbol : InpDefaultSymbol);
   return ResolveGoldSymbol(req);
}

void ApplyGoldSymbolFromJson(string json)
{
   string s = ExtractJsonString(json, "goldSymbol");
   StringTrimLeft(s);
   StringTrimRight(s);
   if(s == "" || !SymbolIsGold(s)) return;
   if(s == g_goldTradeSymbol) return;
   g_goldTradeSymbol = s;
   InitAiIndicators();
}

//+------------------------------------------------------------------+
//| Close all open EA positions                                      |
//+------------------------------------------------------------------+
void CloseAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!IsOurPosition()) continue;
      if(!SymbolIsGold(PositionGetString(POSITION_SYMBOL))) continue;
      trade.PositionClose(ticket);
   }
}

//+------------------------------------------------------------------+
//| v3.12 LIMIT ENTRY                                                 |
//| Pending orders carry the same magic + comment (XAUGoldPro-<tag>)  |
//| as market orders, so a filled limit is a normal EA position for   |
//| breakeven / close. Pending ones count toward the strategy slot.   |
//+------------------------------------------------------------------+
// Selected order (OrderGetTicket / OrderSelect) is a pending order of this EA
bool IsOurPending()
{
   if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagicNumber) return false;
   ENUM_ORDER_TYPE t = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
   return (t == ORDER_TYPE_BUY_LIMIT || t == ORDER_TYPE_SELL_LIMIT ||
           t == ORDER_TYPE_BUY_STOP  || t == ORDER_TYPE_SELL_STOP);
}

bool PendingIsBuy()
{
   ENUM_ORDER_TYPE t = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
   return (t == ORDER_TYPE_BUY_LIMIT || t == ORDER_TYPE_BUY_STOP);
}

void LimitTrack(ulong ticket)
{
   if(ticket == 0) return;
   for(int i = 0; i < ArraySize(g_limTickets); i++)
      if(g_limTickets[i] == ticket) return;
   int n = ArraySize(g_limTickets);
   ArrayResize(g_limTickets, n + 1);
   g_limTickets[n] = ticket;
}

// v3.52: an order from method <tag> in one direction deletes that method's unfilled LIMIT orders in the other direction,
// but only orders that were placed with "cancel on opposite signal" ON (flag kept per ticket, also after a restart).
void LimitCancelOpposite(string tag, bool newIsBuy)
{
   if(tag == "" || tag == "P") return;
   for(int j = OrdersTotal() - 1; j >= 0; j--)
   {
      ulong t = OrderGetTicket(j);
      if(t == 0 || (ulong)OrderGetInteger(ORDER_MAGIC) != InpMagicNumber) continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(ot != ORDER_TYPE_BUY_LIMIT && ot != ORDER_TYPE_SELL_LIMIT) continue;
      if((ot == ORDER_TYPE_BUY_LIMIT) == newIsBuy) continue;            // same direction: keep
      if(!GlobalVariableCheck("XAUGoldPro_LOPP_" + IntegerToString((long)t))) continue;
      if(!OrderLooksLikeTag(tag)) continue;
      LimitDelete(t, false, "method " + tag + " gave an opposite " + (newIsBuy ? "BUY" : "SELL") + " signal");
   }
}

void LimitGvClean(ulong ticket)
{
   string k = IntegerToString((long)ticket);
   GlobalVariableDel("XAUGoldPro_LEXP_" + k);
   GlobalVariableDel("XAUGoldPro_LRUN_" + k);
   GlobalVariableDel("XAUGoldPro_LOPP_" + k);
}

void LimitUntrack(ulong ticket)
{
   LimitGvClean(ticket);                               // v3.52: per-order limit settings are no longer needed
   int n = ArraySize(g_limTickets);
   for(int i = 0; i < n; i++)
   {
      if(g_limTickets[i] != ticket) continue;
      for(int j = i + 1; j < n; j++) g_limTickets[j - 1] = g_limTickets[j];
      ArrayResize(g_limTickets, n - 1);
      return;
   }
}

void LimitRebuildTracking()
{
   ArrayResize(g_limTickets, 0);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !IsOurPending()) continue;
      if(OrderLooksLikeTag("NW")) continue;             // v3.61: NEWS orders are managed by NwTick
      if(OrderLooksLikeTag("P")) continue;              // v3.49: Level Scalper stop orders are managed by ScalpTick, not by LIMIT
      LimitTrack(t);
   }
   if(ArraySize(g_limTickets) > 0)
      Print("LIMIT: watching ", ArraySize(g_limTickets), " pending EA order(s) already in MT5.");
}

// Delete one pending order of this EA (logs LIMIT EXPIRED / LIMIT CANCELED)
bool LimitDelete(ulong ticket, bool expired, string reason)
{
   if(!trade.OrderDelete(ticket))
   {
      Print("LIMIT DELETE FAILED #", ticket, ": ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription(),
            ". Delete it manually in MT5 if it should not fill.");
      return false;
   }
   LimitUntrack(ticket);
   Print(expired ? "LIMIT EXPIRED #" : "LIMIT CANCELED #", ticket, " (", reason, ")");
   return true;
}

// Delete all pending orders of this EA (CLOSE / CLOSE_ALL). Returns how many were deleted.
int DeleteAllPendingOrders(string reason)
{
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !IsOurPending()) continue;
      if(!SymbolIsGold(OrderGetString(ORDER_SYMBOL))) continue;
      if(LimitDelete(t, false, reason)) n++;
   }
   return n;
}

// Slot check for one strategy (same symbol + same comment tag):
//  same-side pending already waiting -> skip (duplicate / batch already placed)
//  opposite-side pending waiting     -> cancel it (signal flipped), then allow the new order
bool LimitSlotFree(string sym, bool isBuy, string cmt)
{
   int same = 0, opp = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !IsOurPending()) continue;
      if(OrderGetString(ORDER_SYMBOL) != sym) continue;
      if(OrderGetString(ORDER_COMMENT) != cmt) continue;
      if(PendingIsBuy() == isBuy) same++; else opp++;
   }
   if(same > 0)
   {
      Print("LIMIT SKIPPED: ", same, " pending ", cmt, " ", (isBuy ? "BUY" : "SELL"),
            " order(s) already waiting for this strategy (slot taken).");
      return false;
   }
   if(opp > 0)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i);
         if(t == 0 || !IsOurPending()) continue;
         if(OrderGetString(ORDER_SYMBOL) != sym) continue;
         if(OrderGetString(ORDER_COMMENT) != cmt) continue;
         if(PendingIsBuy() != isBuy) LimitDelete(t, false, "opposite " + cmt + " signal arrived");
      }
   }
   return true;
}

// Pending SL/TP must be at least the stops level away from the ORDER price (not the current price).
// Only pushed out if the broker would reject them; otherwise the app's exact levels are kept.
bool ClampPendingStops(bool isBuy, double px, double &sl, double &tp, double minDist,
                       double tickSize, int digits, string &note)
{
   bool changed = false;
   note = "";
   if(sl > 0)
   {
      double lim = isBuy ? px - minDist : px + minDist;
      if((isBuy && sl > lim) || (!isBuy && sl < lim))
      {
         double old = sl;
         sl = NormalizePriceToTick(lim, tickSize, digits);
         if(isBuy && sl > lim)  sl = NormalizePriceToTick(sl - tickSize, tickSize, digits);
         if(!isBuy && sl < lim) sl = NormalizePriceToTick(sl + tickSize, tickSize, digits);
         note += "SL " + DoubleToString(old, digits) + "->" + DoubleToString(sl, digits) + " ";
         changed = true;
      }
   }
   if(tp > 0)
   {
      double lim = isBuy ? px + minDist : px - minDist;
      if((isBuy && tp < lim) || (!isBuy && tp > lim))
      {
         double old = tp;
         tp = NormalizePriceToTick(lim, tickSize, digits);
         if(isBuy && tp < lim)  tp = NormalizePriceToTick(tp + tickSize, tickSize, digits);
         if(!isBuy && tp > lim) tp = NormalizePriceToTick(tp - tickSize, tickSize, digits);
         note += "TP " + DoubleToString(old, digits) + "->" + DoubleToString(tp, digits) + " ";
         changed = true;
      }
   }
   if(changed) note += "(limit " + DoubleToString(px, digits) + ", min distance " + DoubleToString(minDist, digits) + ")";
   return changed;
}

// BuyLimit / SellLimit; if the broker refuses the fill policy for pending orders, retry with RETURN
bool PlacePending(bool isBuy, double lot, double px, string sym, double sl, double tp,
                  ENUM_ORDER_TYPE_TIME tt, datetime exp, string cmt)
{
   bool ok = isBuy ? trade.BuyLimit(lot, px, sym, sl, tp, tt, exp, cmt)
                   : trade.SellLimit(lot, px, sym, sl, tp, tt, exp, cmt);
   if(!ok && trade.ResultRetcode() == TRADE_RETCODE_INVALID_FILL)
   {
      trade.SetTypeFilling(ORDER_FILLING_RETURN);
      ok = isBuy ? trade.BuyLimit(lot, px, sym, sl, tp, tt, exp, cmt)
                 : trade.SellLimit(lot, px, sym, sl, tp, tt, exp, cmt);
      trade.SetTypeFillingBySymbol(sym);   // restore this symbol's policy (never force GOLDmicro onto other pairs)
   }
   return ok;
}

// Returns 1 = pending order(s) placed, 0 = use a market order (reason set), -1 = skipped (logged)
int TryLimitBatch(string sym, string action, bool isBuy, double entry, double appSLn, double appTPn,
                  double baseLot, int layers, double lotStep, double layerMaxLot, double step, double maxLot,
                  double tickSize, int digits, string cmt, string &reason)
{
   double ask   = SymbolInfoDouble(sym, SYMBOL_ASK);
   double bid   = SymbolInfoDouble(sym, SYMBOL_BID);
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   // v3.50 BUY-limit fix: the app's entry is a bid-level price. A buy limit fills on the ASK, so placing it at the bid-level entry needed
   // the price to dip a whole spread below the signal before it could fill (BUY limits often expired unfilled). Now: entry + live spread.
   double basePx = entry;
   if(isBuy && g_ordEntryRefBid && ask > bid) basePx = entry + (ask - bid);
   basePx += (isBuy ? -g_ordLimitOffset : g_ordLimitOffset);      // optional pullback: $ better than the signal price
   double px    = NormalizePriceToTick(basePx, tickSize, digits);
   int expMin   = (g_ordLimitExpiry > 0 ? g_ordLimitExpiry : LimitExpiryMinutes);
   reason = "";

   // Price already equal to / better than the app entry -> a market order fills at that price or better
   if((isBuy && ask <= px) || (!isBuy && bid >= px))
   {
      reason = "XM " + (isBuy ? "ask " + DoubleToString(ask, digits) + " <= " : "bid " + DoubleToString(bid, digits) + " >= ") +
               "app entry " + DoubleToString(px, digits) + " (equal or better price now)";
      return 0;
   }
   // App trade already reached its TP on the XM price -> nothing left to enter
   if((isBuy && bid >= appTPn) || (!isBuy && ask <= appTPn))
   {
      Print("LIMIT SKIPPED: XM price is already beyond the app TP ", DoubleToString(appTPn, digits), ".");
      return -1;
   }
   // Pending price must be outside the broker stops / freeze level
   long   lvlPts  = MathMax(SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL),
                            SymbolInfoInteger(sym, SYMBOL_TRADE_FREEZE_LEVEL));
   double minDist = (double)lvlPts * point + tickSize;
   double dist    = isBuy ? ask - px : px - bid;
   if(dist < minDist)
   {
      reason = "entry " + DoubleToString(px, digits) + " too close to price for a pending order (" +
               DoubleToString(dist, digits) + " < broker min " + DoubleToString(minDist, digits) + ")";
      return 0;
   }

   double sl = appSLn, tp = appTPn;
   string note = "";
   ClampPendingStops(isBuy, px, sl, tp, minDist, tickSize, digits, note);

   // Expiry: broker-side (ORDER_TIME_SPECIFIED) if supported, else GTC and the EA deletes it in LimitTick()
   int em = (int)SymbolInfoInteger(sym, SYMBOL_EXPIRATION_MODE);
   ENUM_ORDER_TYPE_TIME tt = ORDER_TIME_GTC;
   datetime exp = 0;
   if(expMin > 0 && (em & SYMBOL_EXPIRATION_SPECIFIED) == SYMBOL_EXPIRATION_SPECIFIED)
   {
      tt  = ORDER_TIME_SPECIFIED;
      exp = TimeTradeServer() + expMin * 60;
   }
   if(tt == ORDER_TIME_GTC && (em & SYMBOL_EXPIRATION_GTC) != SYMBOL_EXPIRATION_GTC)
      tt = ORDER_TIME_DAY;                               // broker has no GTC for this symbol

   int placed = 0;
   double lot = baseLot;
   string info = "";
   for(int layer = 0; layer < layers; layer++)
   {
      if(layer > 0 && lotStep > 0)
      {
         // same lot ladder as the market path
         lot = baseLot + layer * lotStep;
         if(layerMaxLot > 0 && lot > layerMaxLot) lot = MathMax(layerMaxLot, baseLot);
         if(step > 0) lot = MathFloor(lot / step + 0.0000001) * step;
         if(lot > maxLot) lot = maxLot;
         if(InpMaxLot > 0 && lot > InpMaxLot) lot = InpMaxLot;
         if(lot < baseLot) lot = baseLot;
         lot = NormalizeDouble(lot, 2);
      }
      if(layer > 0) Sleep(300);

      bool ok = PlacePending(isBuy, lot, px, sym, sl, tp, tt, exp, cmt);
      if(!ok && tt == ORDER_TIME_SPECIFIED)
      {
         Print("Limit expiry time rejected (", trade.ResultRetcode(), "). Retrying without broker expiry; the EA deletes it after ",
               expMin, " min.");
         tt  = ((em & SYMBOL_EXPIRATION_GTC) == SYMBOL_EXPIRATION_GTC) ? ORDER_TIME_GTC : ORDER_TIME_DAY;
         exp = 0;
         ok  = PlacePending(isBuy, lot, px, sym, sl, tp, tt, exp, cmt);
      }
      if(!ok)
      {
         Print("LIMIT FAILED: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
         if(placed == 0)
         {
            reason = "broker rejected the limit order (" + IntegerToString((int)trade.ResultRetcode()) + ")";
            return 0;
         }
         break;                                          // keep the layers already placed
      }

      ulong tk = trade.ResultOrder();
      LimitTrack(tk);
      if(expMin > 0) GlobalVariableSet("XAUGoldPro_LEXP_" + IntegerToString((long)tk), (double)expMin);   // v3.50: this order's own expiry
      if(g_ordLimitRunaway > 0) GlobalVariableSet("XAUGoldPro_LRUN_" + IntegerToString((long)tk), g_ordLimitRunaway);   // v3.52
      if(g_ordLimitCancelOpp)   GlobalVariableSet("XAUGoldPro_LOPP_" + IntegerToString((long)tk), 1.0);                // v3.52
      RememberPosTag(tk, TagFromComment(cmt));
      placed++;
      string expTxt = (tt == ORDER_TIME_SPECIFIED) ? TimeToString(exp, TIME_DATE | TIME_MINUTES) + " server time"
                    : (expMin > 0 ? IntegerToString(expMin) + " min (EA deletes it)"
                    : (tt == ORDER_TIME_DAY ? "end of day" : "GTC"));
      info = action + " LIMIT " + DoubleToString(lot, 2) + " " + sym + " @ " + DoubleToString(px, digits) +
             " | SL: " + DoubleToString(sl, digits) + " | TP: " + DoubleToString(tp, digits);
      Print("LIMIT PLACED", (layers > 1 ? " (layer " + IntegerToString(layer + 1) + "/" + IntegerToString(layers) + ")" : ""),
            ": #", tk, " ", (isBuy ? "BUY_LIMIT" : "SELL_LIMIT"), " ", DoubleToString(lot, 2), " ", sym,
            " @ ", DoubleToString(px, digits),
            " | SL ", DoubleToString(sl, digits), " | TP ", DoubleToString(tp, digits),
            " | expiry ", expTxt,
            (note != "" ? " | ADJUSTED for broker stops level: " + note : " | exact app levels"));
   }
   if(layers > 1) info = IntegerToString(placed) + "/" + IntegerToString(layers) + " layers | " + info;
   SendAckToApp("PENDING", info);                      // one ack per batch (same budget as EXECUTED)
   return 1;
}

// Log what happened to a watched ticket that is no longer pending. false = not in history yet (retry later).
bool LimitReportGone(ulong tk)
{
   if(!HistoryOrderSelect(tk))
   {
      HistorySelect(TimeCurrent() - 7 * 86400, TimeCurrent() + 3600);
      if(!HistoryOrderSelect(tk)) return false;
   }
   ENUM_ORDER_STATE st = (ENUM_ORDER_STATE)HistoryOrderGetInteger(tk, ORDER_STATE);
   string sym  = HistoryOrderGetString(tk, ORDER_SYMBOL);
   int digits  = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double px   = HistoryOrderGetDouble(tk, ORDER_PRICE_OPEN);
   string cmt  = HistoryOrderGetString(tk, ORDER_COMMENT);

   if(st == ORDER_STATE_FILLED || st == ORDER_STATE_PARTIAL)
   {
      ulong pos = (ulong)HistoryOrderGetInteger(tk, ORDER_POSITION_ID);
      if(pos == 0) pos = tk;
      string action = "BUY";
      int typ = (int)HistoryOrderGetInteger(tk, ORDER_TYPE);
      if(typ == ORDER_TYPE_SELL || typ == ORDER_TYPE_SELL_LIMIT || typ == ORDER_TYPE_SELL_STOP)
         action = "SELL";
      double lot = HistoryOrderGetDouble(tk, ORDER_VOLUME_INITIAL);
      double fillPx = px, sl = 0, tp = 0;
      if(PositionSelectByTicket(pos))
      {
         string fillTag = TagFromComment(cmt);
         if(fillTag == "") fillTag = RecallPosTag(tk);
         RememberPosTag(pos, fillTag);
         RememberPosTag(tk, fillTag);
         fillPx = PositionGetDouble(POSITION_PRICE_OPEN);
         sl     = PositionGetDouble(POSITION_SL);
         tp     = PositionGetDouble(POSITION_TP);
         lot    = PositionGetDouble(POSITION_VOLUME);
         if((int)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL) action = "SELL";
         else action = "BUY";
         if(fillTag == "E" || fillTag == "G")
         {
            EgAdjustAfterFill(tk, pos, fillTag);          // gap fill: same stop / target distances from the real fill
            if(PositionSelectByTicket(pos)) { sl = PositionGetDouble(POSITION_SL); tp = PositionGetDouble(POSITION_TP); }
         }
         Print("LIMIT FILLED #", tk, " -> position #", pos, " ", sym, " ", cmt,
               " @ ", DoubleToString(fillPx, digits),
               " (limit ", DoubleToString(px, digits), ")",
               " | SL ", DoubleToString(sl, digits),
               " | TP ", DoubleToString(tp, digits));
      }
      else
         Print("LIMIT FILLED #", tk, " ", sym, " ", cmt, " @ ", DoubleToString(px, digits), " (position already closed)");
      SendFillAckToApp(tk, action, sym, lot, fillPx, sl, tp, cmt);
   }
   else if(st == ORDER_STATE_EXPIRED)
      Print("LIMIT EXPIRED #", tk, " ", sym, " ", cmt, " @ ", DoubleToString(px, digits), " (broker expiry, not filled)");
   else if(st == ORDER_STATE_CANCELED)
      Print("LIMIT CANCELED #", tk, " ", sym, " ", cmt, " @ ", DoubleToString(px, digits), " (deleted in MT5)");
   else if(st == ORDER_STATE_REJECTED)
      Print("LIMIT REJECTED #", tk, " ", sym, " ", cmt, " @ ", DoubleToString(px, digits));
   else
      Print("LIMIT #", tk, " ", sym, " no longer pending (", EnumToString(st), ")");
   return true;
}

// Every timer tick: report fills / broker expiries, delete own-expired or stale pending orders
void LimitTick()
{
   for(int i = ArraySize(g_limTickets) - 1; i >= 0; i--)
   {
      ulong tk = g_limTickets[i];
      if(OrderSelect(tk))
      {
         ENUM_ORDER_STATE st = (ENUM_ORDER_STATE)OrderGetInteger(ORDER_STATE);
         if(st == ORDER_STATE_PLACED || st == ORDER_STATE_STARTED || st == ORDER_STATE_PARTIAL ||
            st == ORDER_STATE_REQUEST_ADD || st == ORDER_STATE_REQUEST_MODIFY || st == ORDER_STATE_REQUEST_CANCEL)
            continue;                                    // still waiting
      }
      if(LimitReportGone(tk)) LimitUntrack(tk);
   }

   datetime now = TimeTradeServer();
   for(int j = OrdersTotal() - 1; j >= 0; j--)
   {
      ulong t = OrderGetTicket(j);
      if(t == 0 || !IsOurPending()) continue;
      if(OrderLooksLikeTag("NW")) continue;             // v3.61: NEWS orders are managed by NwTick
      if(OrderLooksLikeTag("P")) continue;              // v3.49: Level Scalper stop orders are managed by ScalpTick, not by LIMIT
      LimitTrack(t);                                     // e.g. placed before a restart
      if(EgPendingTick(t)) continue;                     // v3.38 Small Trend / Level Bounce: own expiry + cancel price
      bool   b     = PendingIsBuy();
      string sym   = OrderGetString(ORDER_SYMBOL);
      double otp   = OrderGetDouble(ORDER_TP);
      datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      // own expiry (+10 s grace so a broker-side expiry is reported as such first)
      int expM = LimitExpiryMinutes;
      string expKey = "XAUGoldPro_LEXP_" + IntegerToString((long)t);
      if(GlobalVariableCheck(expKey)) expM = (int)GlobalVariableGet(expKey);     // v3.50: the expiry the app sent with this order
      if(expM > 0 && setup > 0 && now >= setup + expM * 60 + 10)
      {
         if(LimitDelete(t, true, "not filled within " + IntegerToString(expM) + " min")) GlobalVariableDel(expKey);
         continue;
      }
      // v3.52: price ran away from the limit (BUY limit: ask rose $X above it; SELL limit: bid fell $X below it) -> delete it
      string runKey = "XAUGoldPro_LRUN_" + IntegerToString((long)t);
      if(GlobalVariableCheck(runKey))
      {
         double runX = GlobalVariableGet(runKey);
         double opx  = OrderGetDouble(ORDER_PRICE_OPEN);
         double rAsk = SymbolInfoDouble(sym, SYMBOL_ASK);
         double rBid = SymbolInfoDouble(sym, SYMBOL_BID);
         if(runX > 0 && opx > 0 && ((b && rAsk > 0 && rAsk >= opx + runX) || (!b && rBid > 0 && rBid <= opx - runX)))
         {
            LimitDelete(t, false, "price ran $" + DoubleToString(runX, 2) + " away from the limit without filling");
            continue;
         }
      }
      // the app trade already hit its TP without our entry filling -> do not enter late
      if(otp > 0)
      {
         double bid = SymbolInfoDouble(sym, SYMBOL_BID);
         double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
         if((b && bid > 0 && bid >= otp) || (!b && ask > 0 && ask <= otp))
            LimitDelete(t, false, "price reached TP " + DoubleToString(otp, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS)) + " before the entry filled");
      }
   }
}

//+------------------------------------------------------------------+
//| JSON string parser with escaped-quote support                    |
//+------------------------------------------------------------------+
string ExtractJsonString(string json, string key)
{
   string search = "\"" + key + "\":";
   int pos = StringFind(json, search);
   if(pos < 0) return "";
   pos += StringLen(search);

   int len = StringLen(json);
   while(pos < len && StringGetCharacter(json, pos) == ' ')
      pos++;

   if(pos >= len || StringGetCharacter(json, pos) != '"')
      return "";
   pos++;

   string out = "";
   while(pos < len)
   {
      ushort ch = StringGetCharacter(json, pos);
      if(ch == '\\' && pos + 1 < len)
      {
         ushort next = StringGetCharacter(json, pos + 1);
         if(next == '"' || next == '\\' || next == '/')
         {
            out += ShortToString(next);
            pos += 2;
            continue;
         }
         else if(next == 'n' || next == 'r' || next == 't')
         {
            out += " ";
            pos += 2;
            continue;
         }
      }
      if(ch == '"')
         break;

      out += ShortToString(ch);
      pos++;
   }
   return out;
}

//+------------------------------------------------------------------+
//| JSON number parser (handles 3850.08 and "3850.08")               |
//+------------------------------------------------------------------+
double ExtractJsonDouble(string json, string key)
{
   string search = "\"" + key + "\":";
   int pos = StringFind(json, search);
   if(pos < 0) return 0.0;
   pos += StringLen(search);
   while(pos < StringLen(json) && (StringGetCharacter(json, pos) == ' ' || StringGetCharacter(json, pos) == '"'))
      pos++;
   string numStr = "";
   while(pos < StringLen(json))
   {
      ushort ch = StringGetCharacter(json, pos);
      if((ch >= '0' && ch <= '9') || ch == '.' || ch == '-')
         numStr += ShortToString(ch);
      else
         break;
      pos++;
   }
   return StringToDouble(numStr);
}


//+------------------------------------------------------------------+
//| Built-in 24/7 Gemini AI Market Watcher with Mode Mirroring       |
//+------------------------------------------------------------------+
void InitAiIndicators()
{
   string sym = GoldTradeSymbol();
   if(sym == g_aiIndicatorSym && g_hEma20_M5 != INVALID_HANDLE) return;
   if(g_hEma20_M5   != INVALID_HANDLE) IndicatorRelease(g_hEma20_M5);
   if(g_hEma50_M5   != INVALID_HANDLE) IndicatorRelease(g_hEma50_M5);
   if(g_hEma200_M5  != INVALID_HANDLE) IndicatorRelease(g_hEma200_M5);
   if(g_hAdx14_M5   != INVALID_HANDLE) IndicatorRelease(g_hAdx14_M5);
   if(g_hEma20_M15  != INVALID_HANDLE) IndicatorRelease(g_hEma20_M15);
   if(g_hEma50_M15  != INVALID_HANDLE) IndicatorRelease(g_hEma50_M15);
   if(g_hEma200_M15 != INVALID_HANDLE) IndicatorRelease(g_hEma200_M15);
   if(g_hAtr14_M5   != INVALID_HANDLE) IndicatorRelease(g_hAtr14_M5);
   g_aiIndicatorSym = sym;
   g_hEma20_M5   = iMA(sym, PERIOD_M5, 20, 0, MODE_EMA, PRICE_CLOSE);
   g_hEma50_M5   = iMA(sym, PERIOD_M5, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_hEma200_M5  = iMA(sym, PERIOD_M5, 200, 0, MODE_EMA, PRICE_CLOSE);
   g_hAdx14_M5   = iADX(sym, PERIOD_M5, 14);
   g_hEma20_M15  = iMA(sym, PERIOD_M15, 20, 0, MODE_EMA, PRICE_CLOSE);
   g_hEma50_M15  = iMA(sym, PERIOD_M15, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_hEma200_M15 = iMA(sym, PERIOD_M15, 200, 0, MODE_EMA, PRICE_CLOSE);
   g_hAtr14_M5   = iATR(sym, PERIOD_M5, 14);
}

double AiReadBuf(int handle, int buffer, int shift)
{
   if(handle == INVALID_HANDLE) return 0.0;
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(handle, buffer, shift, 1, buf) < 1) return 0.0;
   return buf[0];
}

// v3.42 replay helpers. shift = bars back on the AI timeframe (0 = live, unchanged behaviour). During a replay g_btVnow is
// the server time the replay stands at (open of AI bar `shift`) and g_btVbid the price then (open of that M5 bar).
datetime g_btVnow = 0;
double   g_btVbid = 0;
int BtShiftOn(string sym, ENUM_TIMEFRAMES tf, int shift)   // index of the bar of tf that is forming at the replay time
{
   if(shift <= 0) return 0;
   int x = iBarShift(sym, tf, g_btVnow, false);
   return (x < 0 ? 0 : x);
}
int BtCopyRates(string sym, ENUM_TIMEFRAMES tf, int shift, int count, MqlRates &r[])
{
   if(shift <= 0) return CopyRates(sym, tf, 0, count, r);       // live: exactly the old call
   int got = CopyRates(sym, tf, BtShiftOn(sym, tf, shift), count, r);
   if(got > 0 && g_btVbid > 0)
   {
      // the bar forming at the replay time: only its open was known then; close = the price at that moment (no look-ahead)
      int f = (ArrayGetAsSeries(r) ? 0 : got - 1);
      r[f].close = g_btVbid;
      r[f].high = MathMax(r[f].open, g_btVbid);
      r[f].low = MathMin(r[f].open, g_btVbid);
   }
   return got;
}

string AiEscapeJson(string s)
{
   StringReplace(s, "\\", "\\\\");
   StringReplace(s, "\"", "\\\"");
   StringReplace(s, "\r", " ");
   StringReplace(s, "\n", " ");
   return s;
}


string AiFingerprint(bool enabled, bool goldFlag, int minConf, int layers, string eType,
                     bool scalp, bool bounce, bool layersM, bool fast, bool sniper, double lot,
                     string setups, bool be, int maxPos, string goldSym,
                     bool goldStrat, string goldMode, string goldTf, int aiTfMin, bool alertsOnly)
{
   return IntegerToString(enabled ? 1 : 0) + "|" + (goldFlag ? "1" : "0") + "|" +
          IntegerToString(minConf) + "|" + IntegerToString(layers) + "|" + eType + "|" +
          IntegerToString(scalp ? 1 : 0) + IntegerToString(bounce ? 1 : 0) + IntegerToString(layersM ? 1 : 0) +
          IntegerToString(fast ? 1 : 0) + IntegerToString(sniper ? 1 : 0) + "|" +
          DoubleToString(lot, 2) + "|" + setups + "|" + IntegerToString(be ? 1 : 0) + "|" +
          IntegerToString(maxPos) + "|" + goldSym + "|" +
          IntegerToString(goldStrat ? 1 : 0) + "|" + goldMode + "|" + goldTf + "|" +
          IntegerToString(aiTfMin) + "|" + IntegerToString(alertsOnly ? 1 : 0);
}
void HandleAiConfig(string json)
{
   bool enabled = (StringFind(json, "\"enabled\":true") >= 0);
   int minConf  = (int)ExtractJsonDouble(json, "minConf");
   int layers   = (int)ExtractJsonDouble(json, "layers");
   double lot   = ExtractJsonDouble(json, "lot");
   double step  = ExtractJsonDouble(json, "lotStep");
   double mLot  = ExtractJsonDouble(json, "layerMaxLot");
   string eType = ExtractJsonString(json, "entryType");
   StringToUpper(eType);
   long ts      = (long)ExtractJsonDouble(json, "ts");

   if(minConf < 50 || minConf > 99) minConf = InpAiMinConfidence;
   if(layers < 1) layers = 1;
   if(layers > 10) layers = 10;
   if(lot <= 0) lot = InpAiDefaultLot;
   if(eType != "LIMIT") eType = "MARKET";

   if(StringLen(InpSecret) > 0)
   {
      string canonical = "AI_CONFIG|" + IntegerToString(enabled ? 1 : 0) + "|" + IntegerToString(minConf) +
                         "|" + IntegerToString(layers) + "|" + eType + "|" + IntegerToString(ts);
      string expected  = HmacSha256Hex(InpSecret, canonical);
      string sig       = ExtractJsonString(json, "sig");
      StringToLower(sig);
      if(sig == "" || sig != expected)
      {
         Print("AI_CONFIG REJECTED: bad signature");
         return;
      }
      // v3.30: 30 min window (a 429 back-off can delay the poll by minutes) + never go back to an older config
      if(MathAbs((long)TimeGMT() - ts) > 1800)
      {
         static datetime lastStaleNote = 0;
         if(TimeGMT() - lastStaleNote >= 300)
         {
            lastStaleNote = TimeGMT();
            Print("AI_CONFIG ignored: older than 30 min (", (long)TimeGMT() - ts, " s). The app sends a fresh one on change / foreground.");
         }
         return;
      }
      if(ts + 5 < g_lastAiCfgTs) return;   // an older config than the one already applied (silent)
   }
   if(ts > g_lastAiCfgTs)
   {
      g_lastAiCfgTs = ts;
      GlobalVariableSet("XAUGoldPro_AiCfgTs", (double)ts);
   }
   LbApplyConfigFromJson(json);         // v3.37 Level Bounce settings (applied even when the AI part is unchanged)
   StApplyConfigFromJson(json);         // v3.38 Small Trend limit / breakeven / trend filter + Level Bounce limit
   NwApplyConfigFromJson(json);         // v3.61 NEWS orders (tag NW) settings from the News tab
   AfApplyConfigFromJson(json);         // v3.57 AMD + iFVG (tag F) settings from the app's card
   BeAllApplyConfigFromJson(json);      // v3.60 break-even at +1R switch
   ScApplyConfigFromJson(json);         // v3.49 Level Scalper (tag P) settings from the app's card
   HrApplyConfigFromJson(json);         // v3.53 trading hours per method (Dubai time)
   BtApplyConfigFromJson(json);         // v3.42 "only trade when backtest is green" gates for Level Bounce / EA Watcher
   SdApplyConfigFromJson(json);         // v3.45 combined same-direction cap (app setting 1-10)
   // v3.40: "AI + Gemini confirm" (unsigned like aiAlertsOnly). Absent = keep the current value. Applied before the
   // fingerprint check below, so a change of only this switch is not skipped.
   int gcPos = StringFind(json, "\"aiGeminiConfirm\":");
   if(gcPos >= 0)
   {
      string gcRest = StringSubstr(json, gcPos + StringLen("\"aiGeminiConfirm\":"));
      StringTrimLeft(gcRest);
      bool nextGc = (StringFind(gcRest, "true") == 0);
      if(nextGc != g_aiGeminiConfirm)
      {
         g_aiGeminiConfirm = nextGc;
         GlobalVariableSet("XAUGoldPro_AiGeminiConfirm", g_aiGeminiConfirm ? 1.0 : 0.0);
         Print("AI + GEMINI CONFIRM -> ", (g_aiGeminiConfirm ? "ON (Gemini must agree before an AI order)" : "OFF (rules only)"),
               ((g_aiGeminiConfirm && StringLen(InpGeminiApiKey) == 0) ? " | WARNING: InpGeminiApiKey is empty, every AI order will be blocked" : ""));
      }
   }

   string setups = ExtractJsonString(json, "aiSetups");
   if(setups == "") setups = g_aiSetups;
   bool scalp  = (StringFind(json, "\"scalpMode\":true") >= 0);
   bool bounce = (StringFind(json, "\"bounceMode\":true") >= 0);
   bool layersM= (StringFind(json, "\"layersMode\":true") >= 0);
   bool fast   = (StringFind(json, "\"fastLayersMode\":true") >= 0);
   bool sniper = (StringFind(json, "\"sniperMode\":true") >= 0);
   double useLot = lot;
   {
      double goldLot = ExtractJsonDouble(json, "goldLot");
      if(goldLot > 0) useLot = goldLot;
   }
   bool be = g_aiBreakevenEnabled;
   int bePos = StringFind(json, "\"aiBreakeven\":");
   if(bePos >= 0)
   {
      string beRest = StringSubstr(json, bePos + StringLen("\"aiBreakeven\":"));
      StringTrimLeft(beRest);
      be = (StringFind(beRest, "true") == 0);
   }
   int maxPos = g_aiMaxPositions;
   if(StringFind(json, "\"aiMaxPositions\":") >= 0)
   {
      maxPos = (int)ExtractJsonDouble(json, "aiMaxPositions");
      if(maxPos < 1) maxPos = 1;
      if(maxPos > 10) maxPos = 10;
   }
   string goldSym = ExtractJsonString(json, "goldSymbol");
   StringTrimLeft(goldSym);
   StringTrimRight(goldSym);
   if(goldSym == "" || !SymbolIsGold(goldSym)) goldSym = g_goldTradeSymbol;
   bool nextGold = g_goldTradingEnabled;
   int gpos = StringFind(json, "\"goldTrading\":");
   if(gpos >= 0)
   {
      string rest = StringSubstr(json, gpos + StringLen("\"goldTrading\":"));
      StringTrimLeft(rest);
      if(StringFind(rest, "true") == 0 || (StringLen(rest) > 0 && StringGetCharacter(rest, 0) == '1'))
         nextGold = true;
      else if(StringFind(rest, "false") == 0 || (StringLen(rest) > 0 && StringGetCharacter(rest, 0) == '0'))
         nextGold = false;
   }
   if(enabled) nextGold = true;
   bool nextEnabled = enabled;
   if(!nextGold) nextEnabled = false;

   bool nextStrat = g_goldStrategyOn;
   int gsPos = StringFind(json, "\"goldStrategy\":");
   if(gsPos >= 0)
   {
      string rest = StringSubstr(json, gsPos + StringLen("\"goldStrategy\":"));
      StringTrimLeft(rest);
      if(StringFind(rest, "true") == 0 || (StringLen(rest) > 0 && StringGetCharacter(rest, 0) == '1'))
         nextStrat = true;
      else if(StringFind(rest, "false") == 0 || (StringLen(rest) > 0 && StringGetCharacter(rest, 0) == '0'))
         nextStrat = false;
   }
   string nextMode = ExtractJsonString(json, "goldMode");
   if(nextMode == "") nextMode = g_goldStratMode;
   string nextTf = ExtractJsonString(json, "goldTf");
   if(nextTf == "") nextTf = g_goldStratTf;

   // v3.33: AI timeframe (minutes) + alerts-only from the app (both unsigned, like goldLot). Absent = keep the current value.
   int nextAiTfMin = (int)(PeriodSeconds(g_aiTf) / 60);
   if(StringFind(json, "\"aiTimeframe\":") >= 0)
   {
      ENUM_TIMEFRAMES parsedTf = AiTfFromMinutes((int)ExtractJsonDouble(json, "aiTimeframe"), g_aiTf);
      nextAiTfMin = (int)(PeriodSeconds(parsedTf) / 60);
   }
   bool nextAlertsOnly = g_aiAlertsOnly;
   int aoPos = StringFind(json, "\"aiAlertsOnly\":");
   if(aoPos >= 0)
   {
      string aoRest = StringSubstr(json, aoPos + StringLen("\"aiAlertsOnly\":"));
      StringTrimLeft(aoRest);
      nextAlertsOnly = (StringFind(aoRest, "true") == 0);
   }
   string curFp = AiFingerprint(g_aiWatcherEnabled, g_goldTradingEnabled, g_aiMinConf, g_aiLayersCount, g_aiEntryType,
                                g_aiScalpMode, g_aiBounceMode, g_aiLayersMode, g_aiFastLayersMode, g_aiSniperMode,
                                g_aiLot, g_aiSetups, g_aiBreakevenEnabled, g_aiMaxPositions,
                                (g_goldTradeSymbol != "" ? g_goldTradeSymbol : InpDefaultSymbol),
                                g_goldStrategyOn, g_goldStratMode, g_goldStratTf,
                                (int)(PeriodSeconds(g_aiTf) / 60), g_aiAlertsOnly);
   string newFp = AiFingerprint(nextEnabled, nextGold, minConf, layers, eType,
                                scalp, bounce, layersM, fast, sniper,
                                useLot, setups, be, maxPos,
                                (goldSym != "" ? goldSym : InpDefaultSymbol),
                                nextStrat, nextMode, nextTf, nextAiTfMin, nextAlertsOnly);
   if(curFp == newFp) return;   // identical config already applied: no log, no ACK (saves ntfy requests)

   g_aiWatcherEnabled = nextEnabled;
   g_aiMinConf        = minConf;
   g_aiSetups         = setups;
   g_aiScalpMode      = scalp;
   g_aiBounceMode     = bounce;
   g_aiLayersMode     = layersM;
   g_aiFastLayersMode = fast;
   g_aiSniperMode     = sniper;
   g_aiLayersCount    = layers;
   g_aiLot            = useLot;
   g_aiLotStep        = step;
   g_aiLayerMaxLot    = mLot;
   g_aiEntryType      = eType;
   g_aiBreakevenEnabled = be;
   g_aiMaxPositions     = maxPos;
   {
      ENUM_TIMEFRAMES newTf = AiTfFromMinutes(nextAiTfMin, g_aiTf);
      if(newTf != g_aiTf) { g_aiTf = newTf; g_lastAiBarTime = 0; }
      g_aiAlertsOnly = nextAlertsOnly;
      GlobalVariableSet("XAUGoldPro_AiTfMin", (double)nextAiTfMin);
      GlobalVariableSet("XAUGoldPro_AiAlertsOnly", g_aiAlertsOnly ? 1.0 : 0.0);
   }
   if(goldSym != "" && goldSym != g_goldTradeSymbol)
   {
      g_goldTradeSymbol = goldSym;
      InitAiIndicators();
   }
   g_goldTradingEnabled = nextGold;
   if(!g_goldTradingEnabled) g_aiWatcherEnabled = false;
   if(gsPos >= 0)
   {
      g_goldStrategyOn = nextStrat;
      g_goldStratFromApp = true;
   }
   if(nextMode != "") g_goldStratMode = nextMode;
   if(nextTf != "") g_goldStratTf = nextTf;
   EnsureGoldStrategySlot();
   PersistGoldGates();
   PersistPairsState();

   Print("AI WATCHER SYNCED -> enabled=", (g_aiWatcherEnabled ? "ON" : "OFF"),
         " | goldTrading=", (g_goldTradingEnabled ? "ON" : "OFF"),
         " | minConf=", g_aiMinConf, "% | layers=", g_aiLayersCount, " | entryType=", g_aiEntryType,
         " | aiBreakeven=", (g_aiBreakevenEnabled ? "ON" : "OFF"),
         " | aiMaxPositions=", g_aiMaxPositions,
         " | goldSymbol=", (g_goldTradeSymbol != "" ? g_goldTradeSymbol : InpDefaultSymbol),
         " | goldLot=", DoubleToString(g_aiLot, 2),
         " | aiTimeframe=", AiTfName(g_aiTf), " | aiAlertsOnly=", (g_aiAlertsOnly ? "ON (no AI orders)" : "OFF (AI places orders)"));
   SendAckToApp("AI_CONFIG", StringFormat("AI %s (gold %s, tf %s, %s, %s, BE %s, max %d)",
                (g_aiWatcherEnabled ? "ON" : "OFF"), (g_goldTradingEnabled ? "ON" : "OFF"),
                AiTfName(g_aiTf), (g_aiAlertsOnly ? "alerts only" : "orders ON"), g_aiEntryType,
                (g_aiBreakevenEnabled ? "ON" : "OFF"), g_aiMaxPositions));
}

string AiStripFences(string s)
{
   StringTrimLeft(s);
   StringTrimRight(s);
   if(StringFind(s, "```") != 0) return s;
   int nl = StringFind(s, "\n");
   if(nl >= 0) s = StringSubstr(s, nl + 1);
   else s = StringSubstr(s, 3);
   int end = StringFind(s, "```");
   if(end >= 0) s = StringSubstr(s, 0, end);
   StringTrimLeft(s);
   StringTrimRight(s);
   return s;
}

bool AiParseDecision(string rawResp, string &action, int &conf, string &tag, string &reason)
{
   action = "";
   conf = 0;
   tag = "";
   reason = "";
   string text = ExtractJsonString(rawResp, "text");
   string inner = (text != "") ? AiStripFences(text) : rawResp;
   action = ExtractJsonString(inner, "action");
   StringToUpper(action);
   conf = (int)ExtractJsonDouble(inner, "confidence");
   tag = AiCleanSetupTag(ExtractJsonString(inner, "tag"));
   reason = ExtractJsonString(inner, "reason");
   if(action != "BUY" && action != "SELL" && action != "HOLD" && action != "NONE")
   {
      Print("AI PARSE FAIL");
      action = "";
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Gold strategy engine (tag R). PAIRS_CONFIG is ignored.           |
//| Gold enable is AI_CONFIG goldTrading / InpGoldTradingEnabled.    |
//+------------------------------------------------------------------+
#define PAIRS_MAX 16
#define PAIRS_NEWS_WINDOW 900
#define PAIRS_NEWS_URL "https://nfs.faireconomy.media/ff_calendar_thisweek.json"

struct PairSlot
{
   string   id;
   string   broker;
   bool     stratOn;
   bool     aiOn;
   string   mode;
   string   tf;
   double   lot;
   int      aiMax;
   datetime lastStratBar;
   datetime lastAiBar;
   datetime lastStratAt;
   datetime lastAiAt;
   int      dayCountR;
   int      dayCountA;
   int      dayStamp;
};

PairSlot g_pairs[];
int      g_pairsCount        = 0;
bool     g_pairsPower        = false;
int      g_pairsMinConf      = 80;
int      g_consensusPct      = 65;
string   g_aiSetups          = "N,S,B,P,Q,K";
int      g_pairsAiCallsTick  = 0;
datetime g_pairsIdleLog      = 0;
datetime g_pairWarnAt[PAIRS_MAX];
string   g_aiRecentModes[4];
int      g_aiRecentModeN     = 0;
datetime g_lastNewsFetch     = 0;
double   g_newsEvents[];
int      g_newsCount         = 0;

int PairsDayStamp()
{
   MqlDateTime dt;
   TimeToStruct(TimeGMT(), dt);
   return dt.year * 10000 + dt.mon * 100 + dt.day;
}

ENUM_TIMEFRAMES PairsPeriod(string tf)
{
   if(tf == "1min")  return PERIOD_M1;
   if(tf == "5min")  return PERIOD_M5;
   if(tf == "15min") return PERIOD_M15;
   if(tf == "1h" || tf == "60min" || tf == "H1") return PERIOD_H1;
   if(tf == "4h" || tf == "240min" || tf == "H4") return PERIOD_H4;
   if(tf == "1D" || tf == "D1") return PERIOD_D1;
   return PERIOD_M15;
}

string PairsTfShort(string tf)
{
   if(tf == "1min")  return "1m";
   if(tf == "5min")  return "5m";
   if(tf == "15min") return "15m";
   if(tf == "1h")    return "1h";
   if(tf == "4h")    return "4h";
   if(tf == "1D")    return "1D";
   return tf;
}

string PairsModeTitle(string mode)
{
   if(mode == "scalping")  return "Scalping";
   if(mode == "normal")    return "Normal";
   if(mode == "sniper")    return "Sniper";
   if(mode == "spike")     return "Spike";
   if(mode == "liquidity") return "Liquidity";
   if(mode == "breakout")  return "Breakout";
   return mode;
}

bool PairsInSession(string id, string broker)
{
   datetime dubai = TimeGMT() + 4 * 3600;
   MqlDateTime dt;
   TimeToStruct(dubai, dt);
   int minutes = dt.hour * 60 + dt.min;
   return (minutes >= 11 * 60 && minutes <= 21 * 60 + 59);
}

void PairsSlTpMult(string mode, double &slMul, double &tpMul)
{
   slMul = 1.5; tpMul = 2.5;
   if(mode == "scalping")  { slMul = 0.8; tpMul = 1.2; }
   if(mode == "sniper")    { slMul = 1.0; tpMul = 3.0; }
   if(mode == "spike")     { slMul = 0.7; tpMul = 1.4; }
   if(mode == "liquidity") { slMul = 1.2; tpMul = 2.4; }
   if(mode == "normal")    { slMul = 1.5; tpMul = 2.5; }
   if(mode == "breakout")  { slMul = 3.0; tpMul = 6.0; }
}

void PairsEma(const double &src[], int count, int period, double &out[])
{
   ArrayResize(out, count);
   ArrayInitialize(out, 0);
   if(count <= 0 || period <= 0) return;
   double a = 2.0 / (period + 1.0);
   out[0] = src[0];
   for(int i = 1; i < count; i++)
      out[i] = a * src[i] + (1.0 - a) * out[i - 1];
}

void PairsRsi(const double &close[], int count, int period, double &out[])
{
   ArrayResize(out, count);
   ArrayInitialize(out, 0);
   if(count < 2 || period <= 0) return;
   double alpha = 1.0 / period;
   double avgUp = 0, avgDn = 0;
   if(close[1] > close[0]) avgUp = close[1] - close[0];
   else avgDn = close[0] - close[1];
   for(int i = 1; i < count; i++)
   {
      double d = close[i] - close[i - 1];
      double up = (d > 0 ? d : 0);
      double dn = (d < 0 ? -d : 0);
      avgUp = alpha * up + (1.0 - alpha) * avgUp;
      avgDn = alpha * dn + (1.0 - alpha) * avgDn;
      if(avgDn <= 0)
         out[i] = (avgUp > 0 ? 100 : 50);
      else
         out[i] = 100.0 - 100.0 / (1.0 + avgUp / avgDn);
   }
}

void PairsAtr(const MqlRates &r[], int count, int period, double &out[])
{
   ArrayResize(out, count);
   ArrayInitialize(out, 0);
   if(count < 2 || period <= 0) return;
   double alpha = 1.0 / period;
   double atr = MathMax(r[1].high - r[1].low,
                 MathMax(MathAbs(r[1].high - r[0].close), MathAbs(r[1].low - r[0].close)));
   out[1] = atr;
   for(int i = 2; i < count; i++)
   {
      double tr = MathMax(r[i].high - r[i].low,
                  MathMax(MathAbs(r[i].high - r[i - 1].close), MathAbs(r[i].low - r[i - 1].close)));
      atr = alpha * tr + (1.0 - alpha) * atr;
      out[i] = atr;
   }
}


void PairsMacd(const double &close[], int count, double &hist[])
{
   double e12[], e26[], line[], sig[];
   PairsEma(close, count, 12, e12);
   PairsEma(close, count, 26, e26);
   ArrayResize(line, count);
   for(int i = 0; i < count; i++)
      line[i] = e12[i] - e26[i];
   PairsEma(line, count, 9, sig);
   ArrayResize(hist, count);
   for(int i = 0; i < count; i++)
      hist[i] = line[i] - sig[i];
}

void PairsAdx(const MqlRates &r[], int count, int period, double &adx[], double &pdi[], double &mdi[])
{
   ArrayResize(adx, count);
   ArrayResize(pdi, count);
   ArrayResize(mdi, count);
   ArrayInitialize(adx, 0);
   ArrayInitialize(pdi, 0);
   ArrayInitialize(mdi, 0);
   if(count < period + 2) return;
   double tr[], pdm[], mdm[];
   ArrayResize(tr, count);
   ArrayResize(pdm, count);
   ArrayResize(mdm, count);
   tr[0] = 0; pdm[0] = 0; mdm[0] = 0;
   for(int i = 1; i < count; i++)
   {
      double up = r[i].high - r[i - 1].high;
      double dn = r[i - 1].low - r[i].low;
      pdm[i] = (up > dn && up > 0) ? up : 0;
      mdm[i] = (dn > up && dn > 0) ? dn : 0;
      double r1 = r[i].high - r[i].low;
      double r2 = MathAbs(r[i].high - r[i - 1].close);
      double r3 = MathAbs(r[i].low - r[i - 1].close);
      tr[i] = MathMax(r1, MathMax(r2, r3));
   }
   double str = 0, sp = 0, sm = 0;
   for(int i = 1; i <= period; i++)
   {
      str += tr[i];
      sp  += pdm[i];
      sm  += mdm[i];
   }
   double atrv = str, pdms = sp, mdms = sm;
   if(atrv > 0)
   {
      pdi[period] = 100.0 * pdms / atrv;
      mdi[period] = 100.0 * mdms / atrv;
   }
   double dxsum = 0;
   int dxn = 0;
   for(int i = period + 1; i < count; i++)
   {
      atrv = atrv - atrv / period + tr[i];
      pdms = pdms - pdms / period + pdm[i];
      mdms = mdms - mdms / period + mdm[i];
      if(atrv > 0)
      {
         pdi[i] = 100.0 * pdms / atrv;
         mdi[i] = 100.0 * mdms / atrv;
      }
      double den = pdi[i] + mdi[i];
      double dx = (den > 0 ? 100.0 * MathAbs(pdi[i] - mdi[i]) / den : 0);
      if(dxn < period)
      {
         dxsum += dx;
         dxn++;
         if(dxn == period) adx[i] = dxsum / period;
      }
      else
         adx[i] = (adx[i - 1] * (period - 1) + dx) / period;
   }
}

int PairsH1Bias(string sym)
{
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int got = CopyRates(sym, PERIOD_H1, 0, 260, r);
   if(got < 210) return 0;
   int count = got - 1;
   int c = count - 1;
   if(c < 200) return 0;
   double close[];
   ArrayResize(close, count);
   for(int i = 0; i < count; i++) close[i] = r[i].close;
   double e50[], e200[];
   PairsEma(close, count, 50, e50);
   PairsEma(close, count, 200, e200);
   if(e50[c] == 0 || e200[c] == 0) return 0;
   if(e50[c] > e200[c]) return 1;
   if(e50[c] < e200[c]) return -1;
   return 0;
}

int PairsConsensusVotesNeeded(int active, int pct)
{
   if(pct < 50) pct = 50;
   if(pct > 100) pct = 100;
   if(active < 1) active = 1;
   return MathMax(1, (int)MathCeil(active * pct / 100.0));
}

int PairsConsensusSignal(const MqlRates &r[], int count, int pct, int h1Bias, double &atrOut)
{
   atrOut = 0;
   int c = count - 1;
   if(c < 210) return 0;
   double close[];
   ArrayResize(close, count);
   for(int i = 0; i < count; i++) close[i] = r[i].close;
   double e50[], e200[], rsi[], macd[], atr[], adx[], pdi[], mdi[];
   PairsEma(close, count, 50, e50);
   PairsEma(close, count, 200, e200);
   PairsRsi(close, count, 14, rsi);
   PairsMacd(close, count, macd);
   PairsAtr(r, count, 14, atr);
   PairsAdx(r, count, 14, adx, pdi, mdi);
   atrOut = atr[c];
   int buys = 0, sells = 0, active = 0;
   int votes[7];
   // 1 EMA50/200
   votes[0] = (e50[c] > e200[c] ? 1 : (e50[c] < e200[c] ? -1 : 0));
   // 2 price vs EMA50
   votes[1] = (r[c].close > e50[c] ? 1 : (r[c].close < e50[c] ? -1 : 0));
   // 3 price vs EMA200
   votes[2] = (r[c].close > e200[c] ? 1 : (r[c].close < e200[c] ? -1 : 0));
   // 4 RSI
   if(rsi[c] > 50 && rsi[c] < 70) votes[3] = 1;
   else if(rsi[c] < 50 && rsi[c] > 30) votes[3] = -1;
   else votes[3] = 0;
   // 5 MACD
   votes[4] = (macd[c] > 0 ? 1 : (macd[c] < 0 ? -1 : 0));
   // 6 ADX
   if(adx[c] >= 20) votes[5] = (pdi[c] > mdi[c] ? 1 : -1);
   else votes[5] = 0;
   // 7 liquidity sweep / reclaim of prior 20-bar range
   votes[6] = 0;
   if(c >= 21)
   {
      double hi = r[c - 20].high, lo = r[c - 20].low;
      for(int i = c - 19; i <= c - 1; i++)
      {
         if(r[i].high > hi) hi = r[i].high;
         if(r[i].low  < lo) lo = r[i].low;
      }
      if(r[c].low < lo && r[c].close > lo) votes[6] = 1;
      if(r[c].high > hi && r[c].close < hi) votes[6] = -1;
   }
   for(int i = 0; i < 7; i++)
   {
      active++;
      if(votes[i] > 0) buys++;
      else if(votes[i] < 0) sells++;
   }
   int needed = PairsConsensusVotesNeeded(active, pct);
   // H1 agreement is a filter, not a vote.
   if(buys >= needed && buys > sells && h1Bias >= 0) return 1;
   if(sells >= needed && sells > buys && h1Bias <= 0) return -1;
   return 0;
}

int PairsDonchianSignal(const MqlRates &r[], int count, double &atrOut)
{
   atrOut = 0;
   int c = count - 1;
   if(c < 35) return 0;
   double atr[];
   PairsAtr(r, count, 14, atr);
   atrOut = atr[c];
   if(atrOut <= 0) return 0;
   double hi = r[c - 20].high, lo = r[c - 20].low;
   for(int i = c - 19; i <= c - 1; i++)
   {
      if(r[i].high > hi) hi = r[i].high;
      if(r[i].low  < lo) lo = r[i].low;
   }
   if(r[c].close > hi) return 1;
   if(r[c].close < lo) return -1;
   return 0;
}

int PairsSignal(const MqlRates &r[], int c, string mode, const double &e9[], const double &e21[],
                const double &e50[], const double &e200[], const double &rsi[])
{
   if(c < 21) return 0;
   if(mode == "scalping")
   {
      if(e9[c] > e21[c] && e9[c - 1] <= e21[c - 1] && rsi[c] > 50) return 1;
      if(e9[c] < e21[c] && e9[c - 1] >= e21[c - 1] && rsi[c] < 50) return -1;
      return 0;
   }
   if(mode == "normal")
   {
      if(e50[c] == 0 || e200[c] == 0) return 0;
      if(e50[c] > e200[c] && rsi[c - 1] < 45 && rsi[c] >= 45) return 1;
      if(e50[c] < e200[c] && rsi[c - 1] > 55 && rsi[c] <= 55) return -1;
      return 0;
   }
   if(mode == "sniper")
   {
      if(e50[c] == 0 || e200[c] == 0) return 0;
      if(e50[c] > e200[c] && r[c].low <= e50[c] && r[c].close > e50[c] && r[c].close > r[c].open) return 1;
      if(e50[c] < e200[c] && r[c].high >= e50[c] && r[c].close < e50[c] && r[c].close < r[c].open) return -1;
      return 0;
   }
   return 0;
}

int PairsEvalClosed(string sym, const MqlRates &r[], int count, string mode, double &atrOut)
{
   atrOut = 0;
   int c = count - 1;
   if(mode == "breakout")
      return PairsDonchianSignal(r, count, atrOut);
   if(c < 210) return 0;
   double close[];
   ArrayResize(close, count);
   for(int i = 0; i < count; i++) close[i] = r[i].close;
   double e9[], e21[], e50[], e200[], rsi[], atr[];
   PairsEma(close, count, 9, e9);
   PairsEma(close, count, 21, e21);
   PairsEma(close, count, 50, e50);
   PairsEma(close, count, 200, e200);
   PairsRsi(close, count, 14, rsi);
   PairsAtr(r, count, 14, atr);
   atrOut = atr[c];
   if(mode == "spike")
   {
      if(atr[c - 1] <= 0) return 0;
      double body = r[c].close - r[c].open;
      if(body >  2.0 * atr[c - 1] && r[c].close > r[c - 1].high) return 1;
      if(body < -2.0 * atr[c - 1] && r[c].close < r[c - 1].low)  return -1;
      return 0;
   }
   if(mode == "liquidity")
   {
      int n = 20;
      if(c < n + 1) return 0;
      double hi = r[c - n].high, lo = r[c - n].low;
      for(int i = c - n + 1; i <= c - 1; i++)
      {
         if(r[i].high > hi) hi = r[i].high;
         if(r[i].low  < lo) lo = r[i].low;
      }
      if(r[c].low < lo && r[c].close > lo) return 1;
      if(r[c].high > hi && r[c].close < hi) return -1;
      return 0;
   }
   // normal, scalping, sniper (and any unknown mode): 65% consensus + H1 agreement.
   int h1 = PairsH1Bias(sym);
   return PairsConsensusSignal(r, count, g_consensusPct, h1, atrOut);
}

string FindSymbolWithSuffix(string requested)
{
   string req = requested;
   StringTrimLeft(req);
   StringTrimRight(req);
   if(req == "") return "";
   string reqU = req;
   StringToUpper(reqU);
   if(SymbolInfoDouble(req, SYMBOL_BID) > 0) return req;
   if(SymbolSelect(req, true) && SymbolInfoDouble(req, SYMBOL_BID) > 0) return req;

   int total = SymbolsTotal(false);
   for(int i = 0; i < total; i++)
   {
      string name = SymbolName(i, false);
      string up = name;
      StringToUpper(up);
      if(up == reqU)
      {
         if(SymbolSelect(name, true) && SymbolInfoDouble(name, SYMBOL_BID) > 0)
            return name;
         continue;
      }
      if(StringFind(up, reqU) == 0 && StringLen(up) > StringLen(reqU))
      {
         ushort ch = StringGetCharacter(up, StringLen(reqU));
         if(ch == '.' || ch == '_' || ch == '-' || ch == 'M' || (ch >= '0' && ch <= '9'))
         {
            if(SymbolSelect(name, true) && SymbolInfoDouble(name, SYMBOL_BID) > 0)
               return name;
         }
      }
   }
   return "";
}

bool PairsExtractArray(string json, string key, string &body)
{
   body = "";
   string search = "\"" + key + "\":";
   int pos = StringFind(json, search);
   if(pos < 0) return false;
   pos += StringLen(search);
   int len = StringLen(json);
   while(pos < len && (StringGetCharacter(json, pos) == ' ' || StringGetCharacter(json, pos) == '\n'))
      pos++;
   if(pos >= len || StringGetCharacter(json, pos) != '[') return false;
   int depth = 0;
   int start = pos;
   for(int i = pos; i < len; i++)
   {
      ushort ch = StringGetCharacter(json, i);
      if(ch == '"')
      {
         i++;
         while(i < len)
         {
            ushort c2 = StringGetCharacter(json, i);
            if(c2 == '\\') { i += 2; continue; }
            if(c2 == '"') break;
            i++;
         }
         continue;
      }
      if(ch == '[') depth++;
      else if(ch == ']')
      {
         depth--;
         if(depth == 0)
         {
            body = StringSubstr(json, start, i - start + 1);
            return true;
         }
      }
   }
   return false;
}

int PairsParseObjects(string arrayJson, string &objs[])
{
   ArrayResize(objs, 0);
   int len = StringLen(arrayJson);
   int depth = 0;
   int start = -1;
   for(int i = 0; i < len; i++)
   {
      ushort ch = StringGetCharacter(arrayJson, i);
      if(ch == '"')
      {
         i++;
         while(i < len)
         {
            ushort c2 = StringGetCharacter(arrayJson, i);
            if(c2 == '\\') { i += 2; continue; }
            if(c2 == '"') break;
            i++;
         }
         continue;
      }
      if(ch == '{')
      {
         if(depth == 0) start = i;
         depth++;
      }
      else if(ch == '}')
      {
         depth--;
         if(depth == 0 && start >= 0)
         {
            int n = ArraySize(objs);
            ArrayResize(objs, n + 1);
            objs[n] = StringSubstr(arrayJson, start, i - start + 1);
            start = -1;
         }
      }
   }
   return ArraySize(objs);
}

datetime PairsUtcFromIso(string raw)
{
   if(StringLen(raw) < 16) return 0;
   MqlDateTime dt;
   ZeroMemory(dt);
   dt.year = (int)StringToInteger(StringSubstr(raw, 0, 4));
   dt.mon  = (int)StringToInteger(StringSubstr(raw, 5, 2));
   dt.day  = (int)StringToInteger(StringSubstr(raw, 8, 2));
   dt.hour = (int)StringToInteger(StringSubstr(raw, 11, 2));
   dt.min  = (int)StringToInteger(StringSubstr(raw, 14, 2));
   dt.sec  = (StringLen(raw) >= 19 ? (int)StringToInteger(StringSubstr(raw, 17, 2)) : 0);
   if(dt.year < 2020 || dt.mon < 1 || dt.mon > 12) return 0;
   datetime asLocal = StructToTime(dt);
   return asLocal - TimeGMTOffset();
}

void PairsNewsTick()
{
   if(!InpGoldNewsFilter) return;
   datetime now = TimeGMT();
   if(g_lastNewsFetch > 0 && now - g_lastNewsFetch < 30 * 60) return;
   g_lastNewsFetch = now;

   char post[], result[];
   string headers = "Accept: application/json\r\nUser-Agent: XAUGoldPro-MT5/3.38\r\n";
   string resHeaders;
   int res = WebRequest("GET", PAIRS_NEWS_URL, headers, 8000, post, result, resHeaders);
   if(res != 200)
   {
      Print("GOLD news calendar fetch failed: HTTP ", res, " (allow ", PAIRS_NEWS_URL,
            " in Tools > Options > Expert Advisors). Entries are not blocked.");
      return;
   }
   string raw = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
   ArrayResize(g_newsEvents, 0);
   g_newsCount = 0;
   int pos = 0;
   int len = StringLen(raw);
   while(pos < len)
   {
      int obj = StringFind(raw, "{", pos);
      if(obj < 0) break;
      int end = StringFind(raw, "}", obj);
      if(end < 0) break;
      string item = StringSubstr(raw, obj, end - obj + 1);
      pos = end + 1;
      string country = ExtractJsonString(item, "country");
      if(country == "") country = ExtractJsonString(item, "currency");
      if(country == "") country = ExtractJsonString(item, "ccy");
      StringToUpper(country);
      if(country != "USD") continue;
      string impact = ExtractJsonString(item, "impact");
      if(impact == "") impact = ExtractJsonString(item, "impactTitle");
      if(impact == "") impact = ExtractJsonString(item, "volatility");
      StringToLower(impact);
      if(StringFind(impact, "high") < 0) continue;
      string ds = ExtractJsonString(item, "date");
      if(ds == "") ds = ExtractJsonString(item, "datetime");
      if(ds == "") ds = ExtractJsonString(item, "time");
      datetime ts = 0;
      double n = ExtractJsonDouble(item, "date");
      if(n > 1.0e12) n /= 1000.0;
      if(n > 1000000000) ts = (datetime)n;
      if(ts == 0) ts = PairsUtcFromIso(ds);
      if(ts == 0) continue;
      int k = ArraySize(g_newsEvents);
      ArrayResize(g_newsEvents, k + 1);
      g_newsEvents[k] = (double)ts;
      g_newsCount++;
   }
   Print("GOLD news calendar: ", g_newsCount, " high-impact USD events");
}

bool PairsInNewsBlackout()
{
   if(!InpGoldNewsFilter) return false;
   datetime now = TimeGMT();
   for(int i = 0; i < ArraySize(g_newsEvents); i++)
   {
      datetime ts = (datetime)g_newsEvents[i];
      if(now >= ts - PAIRS_NEWS_WINDOW && now <= ts + PAIRS_NEWS_WINDOW)
         return true;
   }
   return false;
}

void NtfyPostPayload(string url, string headers, string payload, bool countAsStream)
{
   char post[], result[];
   string resHeaders;
   StringToCharArray(payload, post, 0, StringLen(payload), CP_UTF8);
   PubPost(PUB_TRADE, "SIGNAL", url, headers, 4000, post, result, resHeaders);
}

void SendSignalToApp(string sym, string action, double lot, double price, double sl, double tp,
                     string kind, string tag, string tf, string reason, bool traded, bool alertOnly = false)
{
   if(!traded && !alertOnly)
   {
      Print("SIGNAL (log only, not posted): ", sym, " ", action, " ", kind, " ", reason);
      return;
   }
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(digits < 0) digits = 2;
   string detail = action + " " + DoubleToString(lot, 2) + " " + sym +
                   " @ " + DoubleToString(price, digits) +
                   " | SL: " + DoubleToString(sl, digits) +
                   " | TP: " + DoubleToString(tp, digits);
   if(reason != "") detail = detail + " | " + reason;
   if(!traded && alertOnly) detail = "ALERT ONLY (no order sent): " + detail;
   else if(!traded && reason != "") detail = "BLOCKED: " + detail;
   string payload = "{\"source\":\"MT5\",\"type\":\"SIGNAL\",\"status\":\"SIGNAL\"" +
                    ",\"symbol\":\"" + AiEscapeJson(sym) + "\"" +
                    ",\"action\":\"" + AiEscapeJson(action) + "\"" +
                    ",\"lot\":" + DoubleToString(lot, 2) +
                    ",\"price\":" + DoubleToString(price, digits) +
                    ",\"sl\":" + DoubleToString(sl, digits) +
                    ",\"tp\":" + DoubleToString(tp, digits) +
                    ",\"tag\":\"" + AiEscapeJson(tag) + "\"" +
                    ",\"kind\":\"" + AiEscapeJson(kind) + "\"" +
                    ",\"tf\":\"" + AiEscapeJson(tf) + "\"" +
                    ",\"reason\":\"" + AiEscapeJson(reason) + "\"" +
                    ",\"traded\":" + (traded ? "true" : "false") +
                    ",\"alertOnly\":" + (alertOnly ? "true" : "false") +
                    ",\"detail\":\"" + AiEscapeJson(detail) + "\"}";
   // Trade / signal notifications are exempt from the price-stream daily budget.
   NtfyPostPayload(InpNtfyUrl, "Content-Type: application/json\r\nPriority: high\r\nFirebase: no\r\n", payload, false);
}

bool AiCopyEmaValue(string sym, ENUM_TIMEFRAMES tf, int period, double &out, int shift = 0)
{
   out = 0;
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int need = period * 4 + 40;
   if(need < 80) need = 80;
   int got = BtCopyRates(sym, tf, shift, need, r);   // v3.42: shift 0 = CopyRates(sym, tf, 0, ...) as before
   if(got < period + 5) return false;
   double src[];
   ArrayResize(src, got);
   for(int i = 0; i < got; i++) src[i] = r[i].close;
   double ema[];
   PairsEma(src, got, period, ema);
   out = ema[got - 1];
   return (out > 0);
}

bool AiLiquiditySweepReversal(string sym, string action, ENUM_TIMEFRAMES tf = PERIOD_M5, int shift = 0)
{
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int got = BtCopyRates(sym, tf, shift, 30, r);
   if(got < 24) return false;
   int c = got - 2;
   if(c < 20) return false;
   double hi = r[c - 20].high, lo = r[c - 20].low;
   for(int i = c - 19; i <= c - 1; i++)
   {
      if(r[i].high > hi) hi = r[i].high;
      if(r[i].low  < lo) lo = r[i].low;
   }
   if(action == "BUY")
      return (r[c].low < lo && r[c].close > lo && r[c].close > r[c].open && r[c].close > r[c - 1].high);
   if(action == "SELL")
      return (r[c].high > hi && r[c].close < hi && r[c].close < r[c].open && r[c].close < r[c - 1].low);
   return false;
}

// v3.33: letters of the preferred setups that are valid AND allowed for this side on the last closed bar of tf
// (B bounce off EMA50, Q liquidity sweep reversal, N EMA50/200 swing + RSI cross, K Donchian-20 breakout candle).
// "" = none. M5 keeps its old 80-bar window; other timeframes read 300 bars so EMA50/200 have settled.
string AiPreferredSetupKind(string sym, string action, ENUM_TIMEFRAMES tf = PERIOD_M5, int shift = 0)
{
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int got = BtCopyRates(sym, tf, shift, (tf == PERIOD_M5 ? 80 : 300), r);
   if(got < 50) return "";
   int count = got - 1;
   int c = count - 1;
   if(c < 21) return "";
   double close[];
   ArrayResize(close, count);
   for(int i = 0; i < count; i++) close[i] = r[i].close;
   double e50[], e200[], rsi[];
   PairsEma(close, count, 50, e50);
   PairsEma(close, count, 200, e200);
   PairsRsi(close, count, 14, rsi);
   bool bounce = false, liq = false, swing = false, brk = false;
   if(e50[c] > 0)
   {
      if(action == "BUY" && r[c].low <= e50[c] && r[c].close > e50[c] && r[c].close > r[c].open) bounce = true;
      if(action == "SELL" && r[c].high >= e50[c] && r[c].close < e50[c] && r[c].close < r[c].open) bounce = true;
   }
   if(AiLiquiditySweepReversal(sym, action, tf, shift)) liq = true;
   if(e50[c] > 0 && e200[c] > 0)
   {
      if(action == "BUY" && e50[c] > e200[c] && rsi[c - 1] < 45 && rsi[c] >= 45) swing = true;
      if(action == "SELL" && e50[c] < e200[c] && rsi[c - 1] > 55 && rsi[c] <= 55) swing = true;
   }
   double hi = r[c - 20].high, lo = r[c - 20].low;
   for(int i = c - 19; i <= c - 1; i++)
   {
      if(r[i].high > hi) hi = r[i].high;
      if(r[i].low  < lo) lo = r[i].low;
   }
   if(action == "BUY" && r[c].close > hi && r[c].close > r[c].open) brk = true;
   if(action == "SELL" && r[c].close < lo && r[c].close < r[c].open) brk = true;
   string kinds = "";
   if(bounce && AiSetupAllowed("B")) kinds += "B";
   if(liq && AiSetupAllowed("Q")) kinds += "Q";
   if(swing && AiSetupAllowed("N")) kinds += "N";
   if(brk && AiSetupAllowed("K")) kinds += "K";
   return kinds;
}

bool AiPreferredSetupValid(string sym, string action, ENUM_TIMEFRAMES tf = PERIOD_M5)
{
   return (StringLen(AiPreferredSetupKind(sym, action, tf)) > 0);
}

bool AiStrongImpulseAgainst(string sym, string action, ENUM_TIMEFRAMES tf = PERIOD_M5, int shift = 0)
{
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int got = BtCopyRates(sym, tf, shift, 20, r);
   if(got < 10) return false;
   int c = got - 2;
   double atr[];
   PairsAtr(r, got - 1, 14, atr);
   double a = atr[c];
   if(a <= 0) return false;
   double net = r[c].close - r[c - 5].close;
   if(action == "BUY" && net < -2.0 * a) return true;
   if(action == "SELL" && net >  2.0 * a) return true;
   return false;
}

bool AiSameDirInDrawdown(string sym, string action)
{
   bool wantBuy = (action == "BUY");
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != sym) continue;
      if(!PositionLooksLikeAI()) continue;
      ENUM_POSITION_TYPE ptype = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      bool isBuy = (ptype == POSITION_TYPE_BUY);
      if(isBuy != wantBuy) continue;
      if(PositionGetDouble(POSITION_PROFIT) < 0) return true;
   }
   return false;
}

bool AiTrendAllows(string sym, string action, string &why, ENUM_TIMEFRAMES tf = PERIOD_M5, int shift = 0)
{
   why = "";
   double h1e50 = 0, h1e200 = 0, m30e50 = 0, m30e200 = 0;
   bool gotH1  = AiCopyEmaValue(sym, PERIOD_H1, 50, h1e50, shift) && AiCopyEmaValue(sym, PERIOD_H1, 200, h1e200, shift);
   bool gotM30 = AiCopyEmaValue(sym, PERIOD_M30, 50, m30e50, shift) && AiCopyEmaValue(sym, PERIOD_M30, 200, m30e200, shift);
   if(!gotH1 && !gotM30) { why = "blocked: no H1 / M30 EMA trend data"; return false; }   // v3.45: fail closed (was: allowed)
   double bid = (shift > 0 ? g_btVbid : SymbolInfoDouble(sym, SYMBOL_BID));   // v3.42 replay: the price at the replay time
   bool down = false, up = false;
   if(gotH1 && gotM30)
   {
      down = (h1e50 < h1e200 && m30e50 < m30e200 && bid < m30e50);
      up   = (h1e50 > h1e200 && m30e50 > m30e200 && bid > m30e50);
   }
   else if(gotH1)
   {
      down = (h1e50 < h1e200 && bid < h1e50);
      up   = (h1e50 > h1e200 && bid > h1e50);
   }
   else
   {
      down = (m30e50 < m30e200 && bid < m30e50);
      up   = (m30e50 > m30e200 && bid > m30e50);
   }
   if(action == "BUY" && down)
   {
      if(AiLiquiditySweepReversal(sym, action, tf, shift)) return true;
      why = "blocked: counter-trend BUY vs H1/M30 down (no liquidity sweep reversal)";
      return false;
   }
   if(action == "SELL" && up)
   {
      if(AiLiquiditySweepReversal(sym, action, tf, shift)) return true;
      why = "blocked: counter-trend SELL vs H1/M30 up (no liquidity sweep reversal)";
      return false;
   }
   if(AiStrongImpulseAgainst(sym, action, tf, shift) && !AiLiquiditySweepReversal(sym, action, tf, shift))
   {
      why = "blocked: momentum/impulse against " + action;
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| v3.33 AI watcher: tested mechanical rules on a selectable timeframe |
//| (M5, M15, M30, H1, H4; default H4). Gemini no longer decides.     |
//| Rules = the backtested envelope: exactly one side has a preferred  |
//| setup, ADX(14) >= 20, trend agreement (next higher timeframe       |
//| EMA50/200; H4 uses its own), AiTrendAllows (H1+M30 + impulse),     |
//| gold pause skipped. SL 1.2 ATR / TP 2.0 ATR, clamped per timeframe.|
//+------------------------------------------------------------------+
ENUM_TIMEFRAMES AiTfFromMinutes(int minutes, ENUM_TIMEFRAMES fallback)
{
   if(minutes == 5)   return PERIOD_M5;
   if(minutes == 15)  return PERIOD_M15;
   if(minutes == 30)  return PERIOD_M30;
   if(minutes == 60)  return PERIOD_H1;
   if(minutes == 240) return PERIOD_H4;
   return fallback;
}

string AiTfName(ENUM_TIMEFRAMES tf)
{
   if(tf == PERIOD_M5)  return "M5";
   if(tf == PERIOD_M15) return "M15";
   if(tf == PERIOD_M30) return "M30";
   if(tf == PERIOD_H1)  return "H1";
   return "H4";
}

// Trend timeframe for AIRequireTrendAgree: the next higher timeframe (H4 uses its own EMA50/200)
ENUM_TIMEFRAMES AiTrendTf(ENUM_TIMEFRAMES tf)
{
   if(tf == PERIOD_M5)  return PERIOD_M15;
   if(tf == PERIOD_M15) return PERIOD_M30;
   if(tf == PERIOD_M30) return PERIOD_H1;
   if(tf == PERIOD_H1)  return PERIOD_H4;
   return PERIOD_H4;
}

// Gold SL/TP maximum (USD) per AI timeframe: M5 keeps the inputs (20 / 40); M15 30/60, M30 40/80, H1 60/120, H4 90/180. Minimums stay 2 / 3.
void AiClampsForTf(ENUM_TIMEFRAMES tf, double &slMax, double &tpMax)
{
   slMax = InpAiSlMaxUsd; tpMax = InpAiTpMaxUsd;
   // v3.39: doubled. 3 x ATR was $24 (M15), $34 (M30), $50 (H1), above $100 (H4) in 2026, so the old caps cut the stop below its design.
   if(tf == PERIOD_M15) { slMax = 60.0; tpMax = 120.0; }
   else if(tf == PERIOD_M30) { slMax = 80.0; tpMax = 160.0; }
   else if(tf == PERIOD_H1)  { slMax = 120.0; tpMax = 240.0; }
   else if(tf == PERIOD_H4)  { slMax = 200.0; tpMax = 400.0; }
}

void AiEnsureTfHandles(string sym, ENUM_TIMEFRAMES tf)
{
   if(sym == g_aiTfHandleSym && tf == g_aiTfHandleTf && g_hAdxT != INVALID_HANDLE &&
      g_hEma50T != INVALID_HANDLE && g_hEma200T != INVALID_HANDLE) return;
   if(g_hAdxT    != INVALID_HANDLE) IndicatorRelease(g_hAdxT);
   if(g_hEma50T  != INVALID_HANDLE) IndicatorRelease(g_hEma50T);
   if(g_hEma200T != INVALID_HANDLE) IndicatorRelease(g_hEma200T);
   g_aiTfHandleSym = sym;
   g_aiTfHandleTf  = tf;
   ENUM_TIMEFRAMES tr = AiTrendTf(tf);
   g_hAdxT    = iADX(sym, tf, 14);
   g_hEma50T  = iMA(sym, tr, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_hEma200T = iMA(sym, tr, 200, 0, MODE_EMA, PRICE_CLOSE);
}

// 17:00-18:00 New York daily gold pause (the only time filter of the tested rules)
bool AiGoldPauseNow()
{
   datetime gmt = TimeGMT();
   datetime ny = (datetime)((long)gmt + (long)NyUtcOffsetHours(gmt) * 3600);
   MqlDateTime d;
   TimeToStruct(ny, d);
   return (d.hour == 17);
}

// v3.48: one Gemini call. The key goes in the x-goog-api-key header (not in the URL, so it never shows in a log). Returns the HTTP
// code (-1 = no answer: WebRequest list / timeout) and the response body in resp.
int GeminiPost(string bodyStr, int timeoutMs, string &resp)
{
   string url = "https://generativelanguage.googleapis.com/v1beta/models/" + InpGeminiModel + ":generateContent";
   string headers = "Content-Type: application/json\r\nx-goog-api-key: " + InpGeminiApiKey + "\r\n";
   char post[], result[];
   string resHeaders;
   StringToCharArray(bodyStr, post, 0, StringLen(bodyStr), CP_UTF8);
   ResetLastError();
   int res = WebRequest("POST", url, headers, timeoutMs, post, result, resHeaders);
   g_geminiLastErr = GetLastError();
   resp = (ArraySize(result) > 0) ? CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8) : "";
   return res;
}
// v3.48: readable reason for a failed Gemini call (shown in the Experts log, the alert and the GEMINI_TEST reply).
string GeminiErrText(int res, string resp)
{
   if(res == -1)
      return "no answer (error " + IntegerToString(g_geminiLastErr) + "): add https://generativelanguage.googleapis.com in Tools > Options > Expert Advisors > WebRequest, or it timed out";
   string m = ExtractJsonString(resp, "message");
   StringReplace(m, "|", "/");
   if(StringLen(m) > 140) m = StringSubstr(m, 0, 140);
   string hint = "";
   if(res == 400) hint = " (bad request or API key not valid)";
   else if(res == 401 || res == 403) hint = " (key not allowed: check the key / Generative Language API is enabled)";
   else if(res == 404) hint = " (model '" + InpGeminiModel + "' not found: set InpGeminiModel to gemini-3.5-flash-lite or gemini-3.1-flash-lite)";
   else if(res == 429) hint = " (Gemini quota / rate limit)";
   else if(res >= 500) hint = " (Gemini server busy, try later)";
   return "HTTP " + IntegerToString(res) + hint + (m != "" ? ": " + m : "");
}

// v3.48: GEMINI_TEST from the app (unsigned, read-only, max 1 per 30 s): one tiny Gemini call, result posted back as a phone alert.
void HandleGeminiTest()
{
   datetime now = TimeGMT();
   if(now - g_geminiTestLast < 30) { Print("GEMINI TEST ignored: asked again within 30 s"); return; }
   g_geminiTestLast = now;
   string detail = "";
   if(StringLen(InpGeminiApiKey) == 0)
      detail = "FAILED: InpGeminiApiKey is empty in the EA inputs (paste your key from aistudio.google.com)";
   else
   {
      string body = "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"Reply with exactly the word OK\"}]}],\"generationConfig\":{\"maxOutputTokens\":256}}";
      string resp = "";
      int res = GeminiPost(body, 20000, resp);
      if(res == 200)
      {
         string txt = ExtractJsonString(resp, "text");
         StringTrimLeft(txt);
         StringTrimRight(txt);
         if(StringLen(txt) > 40) txt = StringSubstr(txt, 0, 40);
         detail = "OK: " + InpGeminiModel + " answered '" + txt + "' | Gemini confirm " + (g_aiGeminiConfirm ? "ON" : "OFF") +
                  " | EA Watcher " + (g_aiWatcherEnabled ? "ON" : "OFF");
      }
      else
         detail = "FAILED: " + GeminiErrText(res, resp);
   }
   Print("GEMINI TEST: ", detail);
   SendAckToApp("GEMINI_TEST", AiEscapeJson(detail));
}

// Optional: one-line Gemini comment for the alert. It never decides anything; any failure just returns "".
string AiGeminiComment(string sym, string action, string tfName, string facts)
{
   if(!InpAiGeminiComment || StringLen(InpGeminiApiKey) == 0) return "";
   string prompt = "In ONE short sentence (max 25 words) say why this already-decided " + tfName + " gold " + action +
                   " idea is reasonable or what to watch. Do not change the decision. " + facts;
   // v3.48: maxOutputTokens 80 -> 512 (a thinking model can spend 80 tokens before it answers, leaving the comment empty), key in the header
   string bodyStr = "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"" + AiEscapeJson(prompt) + "\"}]}],\"generationConfig\":{\"maxOutputTokens\":512}}";
   string resp = "";
   int res = GeminiPost(bodyStr, 10000, resp);
   if(res != 200) { Print("Gemini comment skipped: ", GeminiErrText(res, resp)); return ""; }
   string txt = ExtractJsonString(resp, "text");
   StringReplace(txt, "\n", " ");
   StringTrimLeft(txt);
   StringTrimRight(txt);
   if(StringLen(txt) > 160) txt = StringSubstr(txt, 0, 160);
   return txt;
}

// v3.40: rules + Gemini confirmation. The rules already chose the trade; Gemini only says agree / disagree.
// Returns 1 = agree (confidence >= minimum), 0 = disagree, 2 = agree but confidence too low, -1 = check failed
// (no key, rate limit, HTTP error / timeout, parse failure). It never places anything itself. Max 1 call per closed bar.
int AiGeminiConfirmCheck(string sym, ENUM_TIMEFRAMES tf, string tfName, datetime barTime, string action, string setup,
                         double entry, double sl, double tp, int digits, int &conf, string &gWhy)
{
   conf = 0;
   gWhy = "";
   if(StringLen(InpGeminiApiKey) == 0) { gWhy = "no Gemini key in the EA"; return -1; }
   if(barTime == g_aiGemLastBar) { gWhy = "already asked on this bar"; return -1; }
   g_aiGemLastBar = barTime;

   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(sym, tf, 0, 320, r);
   if(n < 60) { gWhy = "not enough " + tfName + " candles"; return -1; }
   int count = n - 1;                               // closed bars only (n-1 is the forming bar)
   int c = count - 1;
   double close[];
   ArrayResize(close, count);
   for(int k = 0; k < count; k++) close[k] = r[k].close;
   double e20[], e50[], e200[], rsi[], atrArr[];
   PairsEma(close, count, 20, e20);
   PairsEma(close, count, 50, e50);
   PairsEma(close, count, 200, e200);
   PairsRsi(close, count, 14, rsi);
   PairsAtr(r, count, 14, atrArr);
   string rows = "";
   int from = MathMax(0, count - 30);
   for(int k = from; k < count; k++)
   {
      if(rows != "") rows += "\n";
      rows += DoubleToString(r[k].open, 2) + "," + DoubleToString(r[k].high, 2) + "," +
              DoubleToString(r[k].low, 2) + "," + DoubleToString(r[k].close, 2);
   }
   double h1e50 = 0, h1e200 = 0, h4e50 = 0, h4e200 = 0;
   string h1Trend = "unknown", h4Trend = "unknown";
   if(AiCopyEmaValue(sym, PERIOD_H1, 50, h1e50) && AiCopyEmaValue(sym, PERIOD_H1, 200, h1e200))
      h1Trend = (h1e50 > h1e200) ? "up" : ((h1e50 < h1e200) ? "down" : "flat");
   if(AiCopyEmaValue(sym, PERIOD_H4, 50, h4e50) && AiCopyEmaValue(sym, PERIOD_H4, 200, h4e200))
      h4Trend = (h4e50 > h4e200) ? "up" : ((h4e50 < h4e200) ? "down" : "flat");

   string prompt = "You are a cautious gold trading risk checker. A tested rule-based system proposes this trade: " + action +
                   " " + sym + " on " + tfName + ", setup " + setup + ", entry " + DoubleToString(entry, digits) +
                   ", stop loss " + DoubleToString(sl, digits) + ", take profit " + DoubleToString(tp, digits) +
                   " (risk $" + DoubleToString(MathAbs(entry - sl), 2) + ", reward $" + DoubleToString(MathAbs(tp - entry), 2) + ").\n" +
                   "Last 30 closed " + tfName + " candles (open,high,low,close), oldest first:\n" + rows + "\n" +
                   "EMA20 " + DoubleToString(e20[c], 2) + ", EMA50 " + DoubleToString(e50[c], 2) +
                   ", EMA200 " + DoubleToString(e200[c], 2) + ", RSI14 " + DoubleToString(rsi[c], 1) +
                   ", ATR14 " + DoubleToString(atrArr[c], 2) + ". H1 trend (EMA50 vs EMA200): " + h1Trend +
                   ". H4 trend (EMA50 vs EMA200): " + h4Trend + ".\n" +
                   "Should this " + action + " be placed now? Agree only if the chart supports the direction and the stop and target are sensible. " +
                   "Answer ONLY JSON: {\"agree\":true|false,\"confidence\":0-100,\"reason\":\"short, max 15 words\"}";
   // v3.48: key in the header, 20 s timeout (8 s can be too short for Gemini 3.x and then fails closed), readable errors, tolerant parsing
   string bodyStr = "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"" + AiEscapeJson(prompt) + "\"}]}],\"generationConfig\":{\"responseMimeType\":\"application/json\",\"maxOutputTokens\":1024}}";
   string rawResp = "";
   int res = GeminiPost(bodyStr, 20000, rawResp);
   if(res != 200)
   {
      gWhy = GeminiErrText(res, rawResp);
      Print("Gemini confirm failed: ", gWhy);
      return -1;
   }
   string inner = AiStripFences(ExtractJsonString(rawResp, "text"));
   int ap = StringFind(inner, "\"agree\"");
   int cp = StringFind(inner, "\"confidence\"");
   if(ap < 0 || cp < 0) { gWhy = "HTTP 200, unreadable answer"; Print("Gemini confirm: unreadable answer: ", StringSubstr(inner, 0, 120)); return -1; }
   int colon = StringFind(inner, ":", ap);
   string agRest = (colon > 0) ? StringSubstr(inner, colon + 1) : "";
   StringTrimLeft(agRest);
   bool agree = (StringFind(agRest, "true") == 0);
   if(!agree && StringFind(agRest, "false") != 0) { gWhy = "HTTP 200, unreadable answer"; return -1; }
   int cColon = StringFind(inner, ":", cp);
   string cRest = (cColon > 0) ? StringSubstr(inner, cColon + 1) : "";
   StringTrimLeft(cRest);
   StringReplace(cRest, "\"", "");
   double confRaw = StringToDouble(cRest);
   if(confRaw > 0 && confRaw <= 1.0) confRaw *= 100.0;            // some answers give 0.85 instead of 85
   conf = (int)MathRound(confRaw);
   gWhy = ExtractJsonString(inner, "reason");
   StringReplace(gWhy, "|", "/");
   StringTrimLeft(gWhy);
   StringTrimRight(gWhy);
   if(StringLen(gWhy) > 120) gWhy = StringSubstr(gWhy, 0, 120);
   if(gWhy == "") gWhy = "no reason given";
   if(!agree) return 0;
   int minConf = InpAiGeminiMinConf;
   if(minConf < 0) minConf = 0;
   if(minConf > 100) minConf = 100;
   if(conf < minConf) return 2;
   return 1;
}

// AI vote mode (opt-in): 10 simple rules on the last CLOSED bar of the AI timeframe. Returns "BUY", "SELL" or "".
string AiVoteAction(string sym, ENUM_TIMEFRAMES tf, string &note, int shift = 0)
{
   note = "";
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = BtCopyRates(sym, tf, shift, 320, r);
   if(n < 230) return "";
   int k = n - 2;                                   // last closed bar (n-1 is the forming bar)
   double e9 = r[0].close, e21 = r[0].close, e50 = r[0].close, e200 = r[0].close;
   double m12 = r[0].close, m26 = r[0].close, sig = 0.0;
   for(int i = 1; i <= k; i++)
   {
      double c = r[i].close;
      e9   += (2.0 / 10.0)  * (c - e9);
      e21  += (2.0 / 22.0)  * (c - e21);
      e50  += (2.0 / 51.0)  * (c - e50);
      e200 += (2.0 / 201.0) * (c - e200);
      m12  += (2.0 / 13.0)  * (c - m12);
      m26  += (2.0 / 27.0)  * (c - m26);
      double macd = m12 - m26;
      if(i == 1) sig = macd; else sig += (2.0 / 10.0) * (macd - sig);
   }
   double hist = (m12 - m26) - sig;
   double ag = 0.0, al = 0.0;
   for(int i = 1; i <= 14; i++)
   {
      double d = r[i].close - r[i - 1].close;
      if(d > 0) ag += d; else al -= d;
   }
   ag /= 14.0; al /= 14.0;
   for(int i = 15; i <= k; i++)
   {
      double d = r[i].close - r[i - 1].close;
      double g = (d > 0 ? d : 0.0), l = (d < 0 ? -d : 0.0);
      ag = (ag * 13.0 + g) / 14.0;
      al = (al * 13.0 + l) / 14.0;
   }
   double rsi = (al <= 0.0) ? 100.0 : 100.0 - 100.0 / (1.0 + ag / al);

   double close = r[k].close, open = r[k].open;
   int buys = 0, sells = 0;
   int tsh = 1 + BtShiftOn(sym, AiTrendTf(tf), shift);   // v3.42: 1 when live (shift 0)
   double t50 = AiReadBuf(g_hEma50T, 0, tsh), t200 = AiReadBuf(g_hEma200T, 0, tsh);
   if(t50 > 0 && t200 > 0) { if(t50 > t200) buys++; else if(t50 < t200) sells++; }   // 1 higher-timeframe trend
   if(e50 > e200) buys++; else if(e50 < e200) sells++;                                 // 2 EMA 50/200
   if(close > e50) buys++; else if(close < e50) sells++;                               // 3 price vs EMA 50
   if(close > e200) buys++; else if(close < e200) sells++;                             // 4 price vs EMA 200
   if(e9 > e21) buys++; else if(e9 < e21) sells++;                                     // 5 EMA 9/21
   if(rsi > 50.0 && rsi < 72.0) buys++; else if(rsi < 50.0 && rsi > 28.0) sells++;     // 6 RSI momentum
   if(hist > 0) buys++; else if(hist < 0) sells++;                                     // 7 MACD histogram
   double pdi = AiReadBuf(g_hAdxT, 1, 1 + shift), mdi = AiReadBuf(g_hAdxT, 2, 1 + shift);
   if(pdi > mdi) buys++; else if(pdi < mdi) sells++;                                   // 8 ADX direction
   if(close > open) buys++; else if(close < open) sells++;                             // 9 candle direction
   double hh = -1.0e9, ll = 1.0e9;
   for(int i = k - 3; i < k; i++) { hh = MathMax(hh, r[i].high); ll = MathMin(ll, r[i].low); }
   if(close > hh) buys++; else if(close < ll) sells++;                                 // 10 3-bar breakout

   int pct = InpAiVotePct;
   if(pct < 60) pct = 60;
   if(pct > 100) pct = 100;
   int need = (int)MathCeil(pct / 10.0 - 0.0001);       // % of 10 rules
   note = "vote " + IntegerToString(buys) + "B/" + IntegerToString(sells) + "S need " + IntegerToString(need) + "/10 RSI " + DoubleToString(rsi, 0);
   if(buys >= need && buys > sells && rsi < 75.0) return "BUY";
   if(sells >= need && sells > buys && rsi > 25.0) return "SELL";
   return "";
}

void AiEvaluateClosed()
{
   if(!g_goldTradingEnabled || !g_aiWatcherEnabled) return;

   ENUM_TIMEFRAMES tf = g_aiTf;
   string tfName = AiTfName(tf);
   string sym = GoldTradeSymbol();
   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(sym, tf, 0, 5, r) < 5) return;
   if(r[1].time <= g_lastAiBarTime) return;
   g_lastAiBarTime = r[1].time;

   // Only a freshly closed bar can signal (after a restart or a timeframe change the last bar may be hours old).
   long lateBy = (long)TimeCurrent() - ((long)r[1].time + (long)PeriodSeconds(tf));
   long maxLate = (long)MathMax(180.0, PeriodSeconds(tf) * 0.25);
   if(lateBy > maxLate)
   {
      Print("AI ", tfName, ": last closed bar is ", lateBy, " s old, waiting for the next close");
      return;
   }
   if(AiGoldPauseNow()) { Print("AI ", tfName, ": 17:00-18:00 New York gold pause, no signal"); return; }

   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(bid <= 0 || ask <= 0) return;
   if(InpMaxSpread > 0 && (ask - bid) > InpMaxSpread)
   {
      Print("AI ", tfName, " skipped: spread ", DoubleToString(ask - bid, 2), " > ", DoubleToString(InpMaxSpread, 2));
      return;
   }

   AiEnsureTfHandles(sym, tf);
   double adx = AiReadBuf(g_hAdxT, 0, 1);
   if(adx < 20.0)
   {
      Print("AI ", tfName, ": no signal, ADX ", DoubleToString(adx, 1), " < 20");
      return;
   }
   bool buyOk  = (StringLen(AiPreferredSetupKind(sym, "BUY", tf)) > 0);
   bool sellOk = (StringLen(AiPreferredSetupKind(sym, "SELL", tf)) > 0);
   string voteNote = "";
   bool voteUsed = false;
   if(!buyOk && !sellOk && InpAiVoteEnabled)   // v3.45: the vote only when NO setup fires; both sides = conflict, no trade
   {
      string va = AiVoteAction(sym, tf, voteNote);
      if(va == "BUY")  { buyOk = true;  sellOk = false; voteUsed = true; }
      if(va == "SELL") { buyOk = false; sellOk = true;  voteUsed = true; }
   }
   if(buyOk == sellOk)
   {
      Print("AI ", tfName, ": no signal (", (buyOk ? "both sides" : "no preferred setup"), "), ADX ", DoubleToString(adx, 1),
            (StringLen(voteNote) > 0 ? " | " + voteNote : ""));
      return;
   }
   string action = buyOk ? "BUY" : "SELL";
   string kinds = voteUsed ? "V" : AiPreferredSetupKind(sym, action, tf);
   string modeTag = StringSubstr(kinds, 0, 1);
   string reason = "[" + modeTag + " " + AiModeName(modeTag) + "] " + tfName + " rules, ADX " + DoubleToString(adx, 1) +
                   (voteUsed ? " | " + voteNote : "");

   if(AIRequireTrendAgree)
   {
      double e50t  = AiReadBuf(g_hEma50T, 0, 1);
      double e200t = AiReadBuf(g_hEma200T, 0, 1);
      bool haveTrend = (e50t > 0 && e200t > 0);
      bool up = haveTrend && (e50t > e200t);
      bool down = haveTrend && (e50t < e200t);
      if((action == "BUY" && !up) || (action == "SELL" && !down))
      {
         Print("AI ", tfName, " skipped: trend disagreement (", AiTfName(AiTrendTf(tf)), " EMA50=", DoubleToString(e50t, 2),
               " EMA200=", DoubleToString(e200t, 2), " action=", action, ")");
         return;
      }
   }

   // ATR(14) of the AI timeframe (Wilder, on closed bars)
   MqlRates ar[];
   ArraySetAsSeries(ar, false);
   int agot = CopyRates(sym, tf, 0, 300, ar);
   double atrVal = 0;
   if(agot > 30)
   {
      double atrArr[];
      PairsAtr(ar, agot - 1, 14, atrArr);
      atrVal = atrArr[agot - 2];
   }
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   double entry = (action == "BUY") ? ask : bid;
   double slDist, tpDist;
   if(atrVal > 0 && InpAiSlAtr > 0 && InpAiTpAtr > 0)
   {
      slDist = InpAiSlAtr * atrVal;
      tpDist = InpAiTpAtr * atrVal;
      double slMax, tpMax;
      AiClampsForTf(tf, slMax, tpMax);
      string symU = sym; StringToUpper(symU);
      bool isGold = (StringFind(symU, "GOLD") >= 0 || StringFind(symU, "XAU") >= 0);
      if(isGold)
      {
         slDist = MathMax(InpAiSlMinUsd, MathMin(slMax, slDist));
         tpDist = MathMax(InpAiTpMinUsd, MathMin(tpMax, tpDist));
      }
   }
   else
   {
      slDist = InpAiDefaultSlPts * point;
      tpDist = InpAiDefaultTpPts * point;
   }
   double sl = (action == "BUY") ? NormalizeDouble(entry - slDist, digits) : NormalizeDouble(entry + slDist, digits);
   double tp = (action == "BUY") ? NormalizeDouble(entry + tpDist, digits) : NormalizeDouble(entry - tpDist, digits);

   string why = "";
   if(!AiTrendAllows(sym, action, why, tf))
   {
      Print("AI ", tfName, " skipped: ", why, " | ", reason);
      return;
   }

   // v3.40: rules + Gemini confirm. The rules found the trade; Gemini must agree before an order is placed.
   // Disagree, low confidence or any failure = NO order (real account, fail safe); the signal still alerts as not placed.
   if(g_aiGeminiConfirm)
   {
      int gConf = 0;
      string gWhy = "";
      int gRes = AiGeminiConfirmCheck(sym, tf, tfName, r[1].time, action, AiModeName(modeTag), entry, sl, tp, digits, gConf, gWhy);
      if(gRes == 1)
      {
         reason += " | Gemini agreed: " + gWhy + " (" + IntegerToString(gConf) + "%)";
         Print("AI ", tfName, " ", action, ": Gemini agreed (", gConf, "%) - ", gWhy);
      }
      else
      {
         string gBlock;
         if(gRes == 0)      gBlock = "Gemini disagreed: " + gWhy + " (" + IntegerToString(gConf) + "%)";
         else if(gRes == 2) gBlock = "Gemini disagreed: confidence too low, " + gWhy + " (" + IntegerToString(gConf) + "% < " + IntegerToString(InpAiGeminiMinConf) + "%)";
         else               gBlock = "Gemini check failed (" + gWhy + ")";
         if(g_aiAlertsOnly)
            reason += " | " + gBlock;   // alerts only: no order either way, the alert below carries Gemini's view
         else
         {
            double gLot = ClampLotForSymbol(sym, (g_aiLot > 0 ? g_aiLot : InpAiDefaultLot));
            Print("AI ", tfName, " ", action, " NOT placed: ", gBlock, " | ", reason);
            SendSignalToApp(sym, action, gLot, entry, sl, tp, "AI", "A", tfName, "blocked: " + gBlock + " | " + reason, false, true);
            return;
         }
      }
   }

   string comment = AiGeminiComment(sym, action, tfName,
                       "Setup " + AiModeName(modeTag) + ", ADX " + DoubleToString(adx, 1) + ", ATR " + DoubleToString(atrVal, 2) +
                       ", entry " + DoubleToString(entry, digits) + ", SL " + DoubleToString(sl, digits) + ", TP " + DoubleToString(tp, digits) + ".");
   if(comment != "") reason += " | " + comment;
   double lot = ClampLotForSymbol(sym, (g_aiLot > 0 ? g_aiLot : InpAiDefaultLot));
   Print("AI ", tfName, ": ", action, " (rules) tag=A mode=", modeTag, " | ", reason);

   if(g_aiAlertsOnly)
   {
      Print("AI ", tfName, " ", action, " ALERT ONLY: AI orders are OFF (app switch 'AI alerts only' / InpAiAlertsOnly). No order sent.");
      SendSignalToApp(sym, action, lot, entry, sl, tp, "AI", "A", tfName, reason, false, true);
      return;
   }
   string btWhy = "";
   if(!BtGateAllowsAi(tf, btWhy))                        // v3.42 gate (switch OFF by default)
   {
      Print("AI ", tfName, " ", action, " NOT placed: ", btWhy);
      SendSignalToApp(sym, action, lot, entry, sl, tp, "AI", "A", tfName, "blocked: " + btWhy + " | " + reason, false, true);
      return;
   }
   if(AiSameDirInDrawdown(sym, action))
   {
      why = "blocked: a same-direction AI position is already in drawdown";
      Print("AI ", tfName, " skipped: ", why);
      SendSignalToApp(sym, action, lot, entry, sl, tp, "AI", "A", tfName, why, false, true);
      return;
   }

   string tag = "A";
   string id    = "ai-" + IntegerToString((long)TimeGMT()) + "-" + IntegerToString(MathRand());
   long ts      = (long)TimeGMT();
   string acct  = AccountTypeText();
   int layers   = (g_aiLayersMode || g_aiFastLayersMode) ? g_aiLayersCount : 1;
   int maxPos   = g_aiMaxPositions;
   if(maxPos < 1) maxPos = 1;
   if(maxPos > 10) maxPos = 10;
   int openAI   = CountOurAiExposure(sym);
   Print("open AI positions = ", openAI, " / max ", maxPos);
   if(openAI >= maxPos || (layers > 1 && (openAI > 0 || openAI + layers > maxPos)))
   {
      Print("AI skipped: ", openAI, " open AI positions (max ", maxPos, ")");
      SendSignalToApp(sym, action, lot, entry, sl, tp, "AI", "A", tfName, "blocked: max AI positions", false, true);
      OrderReject("AI " + action + " skipped: " + IntegerToString(openAI) + " open AI position(s), max " + IntegerToString(maxPos));
      return;
   }

   string canonical = id + "|" + action + "|" + sym + "|" + DoubleToString(lot, 2) + "|" +
                      DoubleToString(entry, 2) + "|" + DoubleToString(sl, 2) + "|" +
                      DoubleToString(tp, 2) + "|" + acct + "|" + IntegerToString(ts);
   if(layers > 1) canonical += "|L" + IntegerToString(layers);
   if(layers > 1 && g_aiLotStep > 0)
      canonical += "|S" + DoubleToString(g_aiLotStep, 2) + "|M" + DoubleToString(g_aiLayerMaxLot, 2);
   if(g_aiEntryType == "LIMIT") canonical += "|ELIMIT";

   string sig = HmacSha256Hex(InpSecret, canonical);
   string orderJson = "{\"id\":\"" + id + "\",\"action\":\"" + action + "\",\"symbol\":\"" + sym +
                      "\",\"accountType\":\"" + acct + "\",\"volume\":" + DoubleToString(lot, 2) +
                      ",\"entry\":" + DoubleToString(entry, 2) + ",\"stopLoss\":" + DoubleToString(sl, 2) +
                      ",\"takeProfit\":" + DoubleToString(tp, 2) + ",\"entryType\":\"" + g_aiEntryType +
                      "\",\"tag\":\"" + tag + "\",\"layers\":" + IntegerToString(layers);
   if(layers > 1 && g_aiLotStep > 0)
      orderJson += ",\"lotStep\":" + DoubleToString(g_aiLotStep, 2) + ",\"layerMaxLot\":" + DoubleToString(g_aiLayerMaxLot, 2);
   orderJson += ",\"maxPositions\":" + IntegerToString(maxPos);
   orderJson += ",\"ts\":" + IntegerToString(ts) + ",\"sig\":\"" + sig + "\",\"note\":\"" + AiEscapeJson(reason) + "\"}";

   g_lastRejectWhy = "";
   bool placed = HandleOrder(orderJson, action);
   if(!placed) Print("AI ", action, " ", sym, " was NOT placed (see the ORDER REJECTED line above); the AI alert is still sent");
   AiRememberMode(modeTag);
   SendSignalToApp(sym, action, lot, entry, sl, tp, "AI", "A", tfName, reason, true);

   char opost[], oresult[];
   string oresHdr;
   StringToCharArray(orderJson, opost, 0, StringLen(orderJson), CP_UTF8);
   PubPost(PUB_TRADE, "AI order", InpNtfyUrl, "Content-Type: application/json\r\nPriority: high\r\nTitle: AI " + action + " " + sym + " (" + tfName + ")\r\n", 4000, opost, oresult, oresHdr);
}


int AiRecentScalps()
{
   int n = 0;
   int cap = g_aiRecentModeN;
   if(cap > 4) cap = 4;
   for(int i = 0; i < cap; i++)
      if(g_aiRecentModes[i] == "S") n++;
   return n;
}

void AiRememberMode(string mode)
{
   if(g_aiRecentModeN < 4)
   {
      g_aiRecentModes[g_aiRecentModeN] = mode;
      g_aiRecentModeN++;
      return;
   }
   for(int i = 0; i < 3; i++) g_aiRecentModes[i] = g_aiRecentModes[i + 1];
   g_aiRecentModes[3] = mode;
}

// AI setup letters the model may answer with (the order itself is always tag A).
// N S B P Q K L = existing setups. v3.31 Pro setups: I Silver Bullet, U Unicorn, T Turtle Soup, D AMD, W Wyckoff, M QM, C SMC.
string AiCleanSetupTag(string tag)
{
   StringTrimLeft(tag);
   StringTrimRight(tag);
   StringToUpper(tag);
   if(StringLen(tag) != 1) return "";
   if(StringFind("NSBPQKLIUTDWMC", tag) >= 0) return tag;
   return "";
}

bool AiProSetupsAllowed()
{
   return (AiSetupAllowed("I") || AiSetupAllowed("U") || AiSetupAllowed("T") || AiSetupAllowed("D") ||
           AiSetupAllowed("W") || AiSetupAllowed("M") || AiSetupAllowed("C"));
}

string AiAllowedTagList()
{
   string t = "";
   string all = "NSBPQKIUTDWMC";
   for(int i = 0; i < StringLen(all); i++)
   {
      string one = StringSubstr(all, i, 1);
      if(AiSetupAllowed(one)) { if(t != "") t += "|"; t += one; }
   }
   return (t == "" ? "N" : t);
}

// New York UTC offset (hours): -4 during US daylight time, else -5
int NyUtcOffsetHours(datetime gmt)
{
   MqlDateTime d;
   TimeToStruct(gmt, d);
   MqlDateTime m1;
   m1.year = d.year; m1.mon = 3; m1.day = 1; m1.hour = 0; m1.min = 0; m1.sec = 0;
   TimeToStruct(StructToTime(m1), m1);
   int marSun2 = 1 + (7 - m1.day_of_week) % 7 + 7;
   MqlDateTime n1;
   n1.year = d.year; n1.mon = 11; n1.day = 1; n1.hour = 0; n1.min = 0; n1.sec = 0;
   TimeToStruct(StructToTime(n1), n1);
   int novSun1 = 1 + (7 - n1.day_of_week) % 7;
   MqlDateTime a = m1;
   a.day = marSun2; a.hour = 7; a.min = 0; a.sec = 0;
   MqlDateTime z = n1;
   z.day = novSun1; z.hour = 6; z.min = 0; z.sec = 0;
   datetime dstStart = StructToTime(a);
   datetime dstEnd   = StructToTime(z);
   return (gmt >= dstStart && gmt < dstEnd) ? -4 : -5;
}

// Context for the Pro setups (only when one is enabled in the app): New York time, Asian range, prior-day range and the
// last closed M5 candles. No percent signs: this text is appended to the prompt, never put through StringFormat.
string AiProContext(string sym)
{
   if(!AiProSetupsAllowed()) return "";
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int got = CopyRates(sym, PERIOD_M5, 1, 420, r);
   if(got < 80) return "";
   long srvOff = (long)TimeTradeServer() - (long)TimeGMT();
   srvOff = (long)MathRound((double)srvOff / 900.0) * 900;
   int off = NyUtcOffsetHours(TimeGMT());
   datetime nowNy = (datetime)((long)TimeGMT() + off * 3600);
   MqlDateTime nd;
   TimeToStruct(nowNy, nd);
   int curKey = nd.year * 400 + nd.day_of_year;
   double aHi = -1.0e100, aLo = 1.0e100, pHi = -1.0e100, pLo = 1.0e100;
   int aCnt = 0, pCnt = 0;
   int asiaKey = -1, pdKey = -1;
   int curTd = -1;
   {
      MqlDateTime td;
      TimeToStruct((datetime)((long)nowNy + 7 * 3600), td);
      curTd = td.year * 400 + td.day_of_year;
   }
   for(int i = got - 1; i >= 0; i--)
   {
      datetime ny = (datetime)((long)r[i].time - srvOff + off * 3600);
      MqlDateTime d;
      TimeToStruct(ny, d);
      int key = d.year * 400 + d.day_of_year;
      int mn = d.hour * 60 + d.min;
      if(key != curKey && mn >= 1200)
      {
         if(asiaKey < 0) asiaKey = key;
         if(key == asiaKey) { aCnt++; if(r[i].high > aHi) aHi = r[i].high; if(r[i].low < aLo) aLo = r[i].low; }
      }
      MqlDateTime t2;
      TimeToStruct((datetime)((long)ny + 7 * 3600), t2);
      int tk = t2.year * 400 + t2.day_of_year;
      if(tk != curTd)
      {
         if(pdKey < 0) pdKey = tk;
         if(tk == pdKey) { pCnt++; if(r[i].high > pHi) pHi = r[i].high; if(r[i].low < pLo) pLo = r[i].low; }
      }
   }
   string s = "Pro setup context: New York time " + StringFormat("%02d:%02d", nd.hour, nd.min) + ". ";
   if(aCnt >= 30) s += "Asian range (20:00-24:00 New York) high " + DoubleToString(aHi, 2) + " low " + DoubleToString(aLo, 2) + ". ";
   if(pCnt >= 100) s += "Prior trading day high " + DoubleToString(pHi, 2) + " low " + DoubleToString(pLo, 2) + ". ";
   s += "Last 48 closed M5 candles (open,high,low,close), oldest first: ";
   int from = MathMax(0, got - 48);
   for(int k = from; k < got; k++)
   {
      if(k > from) s += ";";
      s += DoubleToString(r[k].open, 2) + "," + DoubleToString(r[k].high, 2) + "," + DoubleToString(r[k].low, 2) + "," + DoubleToString(r[k].close, 2);
   }
   s += ". ";
   return s;
}

string AiModeName(string mode)
{
   if(mode == "V") return "Vote";
   if(mode == "S") return "Scalping";
   if(mode == "B") return "Bounce";
   if(mode == "N") return "Normal";
   if(mode == "L") return "Layers";
   if(mode == "P") return "Sniper";
   if(mode == "K") return "Breakout";
   if(mode == "Q") return "Liquidity";
   if(mode == "I") return "Silver Bullet";
   if(mode == "U") return "Unicorn";
   if(mode == "T") return "Turtle Soup";
   if(mode == "D") return "AMD";
   if(mode == "W") return "Wyckoff";
   if(mode == "M") return "QM";
   if(mode == "C") return "SMC";
   return (mode == "" ? "Normal" : mode);
}

bool AiSetupAllowed(string tag)
{
   if(tag == "") tag = "N";
   string hay = "," + g_aiSetups + ",";
   return (StringFind(hay, "," + tag + ",") >= 0);
}

string AiAllowedSetupsPrompt()
{
   string names = "", tags = "";
   if(AiSetupAllowed("N")) { names += "Normal "; tags += "N"; }
   if(AiSetupAllowed("S")) { if(tags != "") tags += "|"; names += "Scalping "; tags += "S"; }
   if(AiSetupAllowed("B")) { if(tags != "") tags += "|"; names += "Bounce "; tags += "B"; }
   if(AiSetupAllowed("P")) { if(tags != "") tags += "|"; names += "Sniper "; tags += "P"; }
   if(AiSetupAllowed("Q")) { if(tags != "") tags += "|"; names += "Liquidity "; tags += "Q"; }
   if(AiSetupAllowed("K")) { if(tags != "") tags += "|"; names += "Breakout "; tags += "K"; }
   if(AiSetupAllowed("I")) { if(tags != "") tags += "|"; names += "SilverBullet "; tags += "I"; }
   if(AiSetupAllowed("U")) { if(tags != "") tags += "|"; names += "Unicorn "; tags += "U"; }
   if(AiSetupAllowed("T")) { if(tags != "") tags += "|"; names += "TurtleSoup "; tags += "T"; }
   if(AiSetupAllowed("D")) { if(tags != "") tags += "|"; names += "AMD "; tags += "D"; }
   if(AiSetupAllowed("W")) { if(tags != "") tags += "|"; names += "Wyckoff "; tags += "W"; }
   if(AiSetupAllowed("M")) { if(tags != "") tags += "|"; names += "QM "; tags += "M"; }
   if(AiSetupAllowed("C")) { if(tags != "") tags += "|"; names += "SMC "; tags += "C"; }
   if(tags == "") { names = "Normal "; tags = "N"; }
   string s = "Only use these enabled setups: " + names + "(tag " + tags + "). ";
   s += "Prefer any enabled Normal, Liquidity, Bounce, Sniper, Breakout or Pro setup over scalping. ";
   if(AiSetupAllowed("I")) s += "Tag I = ICT Silver Bullet: only 03:00-04:00, 10:00-11:00 or 14:00-15:00 New York time; a sweep of a recent swing high or low, a displacement that leaves a fair value gap, and the first retest of that gap in the displacement direction. ";
   if(AiSetupAllowed("U")) s += "Tag U = ICT Unicorn: liquidity sweep then a market structure shift whose fair value gap overlaps the breaker block (the failed order block before the sweep); enter on the first retest of the overlap. ";
   if(AiSetupAllowed("T")) s += "Tag T = Turtle Soup: a false break of the prior-day high or low, the Asian range extreme or the 20-bar H1 extreme that closes back inside; trade the reclaim against the failed break. ";
   if(AiSetupAllowed("D")) s += "Tag D = AMD (ICT Accumulation, Manipulation, Distribution): Asian range accumulation, a sweep of one side in the 02:00-05:00 or 07:00-10:00 New York killzone, then distribution back through the middle of the range in the opposite direction. ";
   if(AiSetupAllowed("W")) s += "Tag W = Wyckoff: a sideways range with a spring or upthrust, then a sign of strength or weakness bar closing through most of the range. ";
   if(AiSetupAllowed("M")) s += "Tag M = QM (Quasimodo): left shoulder, a head that takes liquidity beyond it, a structure shift, a lower right shoulder, entry on the break of the neck. ";
   if(AiSetupAllowed("C")) s += "Tag C = SMC: break of structure or change of character plus a retest of the order block or fair value gap, with a liquidity sweep and trend alignment. ";
   if(AiSetupAllowed("S"))
      s += "Use Scalping (tag S) ONLY if confidence>=90, RR>=1.2, no enabled swing/bounce/liquidity/breakout setup is valid, and scalps are at most 1 of the last 4 AI trades. ";
   else
      s += "Scalping is disabled. ";
   return s;
}

bool AiAcceptMode(string sym, string action, int conf, string &modeTag, double slDist, double tpDist, double atrVal, string &why)
{
   why = "";
   if(modeTag == "") modeTag = "N";
   if(!AiSetupAllowed(modeTag))
   {
      why = "setup " + AiModeName(modeTag) + " is disabled in the app";
      return false;
   }
   if(modeTag != "S") return true;
   if(conf < 90)
   {
      why = "scalp rejected: confidence " + IntegerToString(conf) + "% < 90";
      return false;
   }
   if(AiPreferredSetupValid(sym, action))
   {
      why = "scalp rejected: a swing/bounce/liquidity/breakout setup is valid — prefer that";
      return false;
   }
   if(AiRecentScalps() >= 1)
   {
      why = "scalp rejected: already 1 scalp in the last 4 AI trades";
      return false;
   }
   if(atrVal > 0 && slDist < 0.8 * atrVal)
   {
      why = "scalp rejected: SL tighter than 0.8 ATR";
      return false;
   }
   if(slDist > 0 && tpDist / slDist < 1.2)
   {
      why = "scalp rejected: RR below 1.2";
      return false;
   }
   return true;
}

void PersistPairsState()
{
   int h = FileOpen("XAUGoldPro_pairs_v322.txt", FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON);
   if(h == INVALID_HANDLE) return;
   FileWriteString(h, IntegerToString(g_pairsPower ? 1 : 0) + "\n");
   FileWriteString(h, IntegerToString(g_pairsMinConf) + "\n");
   FileWriteString(h, IntegerToString(g_pairsCount) + "\n");
   FileWriteString(h, g_goldTradeSymbol + "\n");
   FileWriteString(h, DoubleToString(g_aiLot, 2) + "\n");
   for(int i = 0; i < g_pairsCount; i++)
   {
      FileWriteString(h, g_pairs[i].id + "|" + g_pairs[i].broker + "|" +
                      IntegerToString(g_pairs[i].stratOn ? 1 : 0) + "|" +
                      g_pairs[i].mode + "|" + g_pairs[i].tf + "|" +
                      DoubleToString(g_pairs[i].lot, 2) + "|" +
                      IntegerToString(g_pairs[i].aiOn ? 1 : 0) + "|" +
                      IntegerToString(g_pairs[i].aiMax) + "\n");
   }
   FileClose(h);
}

void LoadPairsState()
{
   int h = FileOpen("XAUGoldPro_pairs_v322.txt", FILE_READ|FILE_TXT|FILE_ANSI|FILE_COMMON);
   if(h == INVALID_HANDLE) return;
   string powerS = FileReadString(h);
   string confS  = FileReadString(h);
   string countS = FileReadString(h);
   string goldS  = FileReadString(h);
   string lotS   = FileReadString(h);
   int n = (int)StringToInteger(countS);
   if(n < 0) n = 0;
   if(n > PAIRS_MAX) n = PAIRS_MAX;
   ArrayResize(g_pairs, n);
   g_pairsCount   = 0;
   g_pairsPower   = (StringToInteger(powerS) != 0);
   int mc = (int)StringToInteger(confS);
   if(mc >= 50 && mc <= 99) g_pairsMinConf = mc;
   if(goldS != "" && SymbolIsGold(goldS)) g_goldTradeSymbol = goldS;
   double lot = StringToDouble(lotS);
   if(lot > 0) g_aiLot = lot;
   for(int i = 0; i < n; i++)
   {
      if(FileIsEnding(h)) break;
      string line = FileReadString(h);
      string p[];
      int c = StringSplit(line, '|', p);
      if(c < 7) continue;
      int k = g_pairsCount;
      g_pairs[k].id         = p[0];
      g_pairs[k].broker     = p[1];
      g_pairs[k].stratOn    = (StringToInteger(p[2]) != 0);
      g_pairs[k].mode       = p[3];
      g_pairs[k].tf         = p[4];
      g_pairs[k].lot        = StringToDouble(p[5]);
      g_pairs[k].aiOn       = (StringToInteger(p[6]) != 0);
      g_pairs[k].aiMax      = (c > 7 ? (int)StringToInteger(p[7]) : 2);
      g_pairs[k].lastStratBar = 0;
      g_pairs[k].lastAiBar    = 0;
      g_pairs[k].lastStratAt  = 0;
      g_pairs[k].lastAiAt     = 0;
      g_pairs[k].dayCountR    = 0;
      g_pairs[k].dayCountA    = 0;
      g_pairs[k].dayStamp     = 0;
      if(g_pairs[k].aiMax < 1) g_pairs[k].aiMax = 2;
      if(g_pairs[k].aiMax > 10) g_pairs[k].aiMax = 10;
      g_pairsCount++;
   }
   FileClose(h);
   if(!g_goldStratFromApp)
   {
      for(int i = 0; i < g_pairsCount; i++)
      {
         string pid = g_pairs[i].id;
         StringToUpper(pid);
         if(pid == "GOLD" || SymbolIsGold(g_pairs[i].broker) || SymbolIsGold(g_pairs[i].id))
         {
            g_goldStrategyOn = g_pairs[i].stratOn;
            if(g_pairs[i].mode != "") g_goldStratMode = g_pairs[i].mode;
            if(g_pairs[i].tf != "") g_goldStratTf = g_pairs[i].tf;
            break;
         }
      }
   }
   if(g_pairsCount > 0)
      Print("GOLD state restored: gold-only v3.38 | goldStrategy=", (g_goldStrategyOn ? "ON" : "OFF"),
            " | goldSymbol=", (g_goldTradeSymbol != "" ? g_goldTradeSymbol : InpDefaultSymbol));
}


string PairsFingerprint(int power, int minConf, int cPct, bool goldFlag, string goldSym, double goldLot,
                        const PairSlot &arr[], int n)
{
   string s = IntegerToString(power) + "|" + IntegerToString(minConf) + "|" + IntegerToString(cPct) + "|" +
              (goldFlag ? "1" : "0") + "|" + goldSym + "|" + DoubleToString(goldLot, 2);
   for(int i = 0; i < n; i++)
      s += "|" + arr[i].id + ":" + arr[i].broker + ":" + IntegerToString(arr[i].stratOn ? 1 : 0) + ":" +
           arr[i].mode + ":" + arr[i].tf + ":" + DoubleToString(arr[i].lot, 2) + ":" +
           IntegerToString(arr[i].aiOn ? 1 : 0) + ":" + IntegerToString(arr[i].aiMax);
   return s;
}

void HandlePairsConfig(string json)
{
   int power   = (int)ExtractJsonDouble(json, "power");
   int minConf = (int)ExtractJsonDouble(json, "minConf");
   long ts     = (long)ExtractJsonDouble(json, "ts");
   if(minConf < 50 || minConf > 99) minConf = 80;
   int cPct = (int)ExtractJsonDouble(json, "consensusPct");

   string arrayJson = "";
   if(!PairsExtractArray(json, "pairs", arrayJson))
   {
      Print("PAIRS_CONFIG REJECTED: no pairs array");
      return;
   }
   string objs[];
   int n = PairsParseObjects(arrayJson, objs);
   if(n <= 0)
   {
      Print("PAIRS_CONFIG REJECTED: empty pairs array");
      return;
   }
   if(n > PAIRS_MAX) n = PAIRS_MAX;

   string canonPairs = "";
   PairSlot tmp[];
   ArrayResize(tmp, n);
   for(int i = 0; i < n; i++)
   {
      string o = objs[i];
      tmp[i].id      = ExtractJsonString(o, "p");
      tmp[i].broker  = ExtractJsonString(o, "b");
      tmp[i].stratOn = ((int)ExtractJsonDouble(o, "on") != 0);
      tmp[i].aiOn    = ((int)ExtractJsonDouble(o, "ai") != 0);
      tmp[i].mode    = ExtractJsonString(o, "mode");
      tmp[i].tf      = ExtractJsonString(o, "tf");
      tmp[i].lot     = ExtractJsonDouble(o, "lot");
      tmp[i].aiMax   = (int)ExtractJsonDouble(o, "aiMax");
      if(tmp[i].aiMax < 1) tmp[i].aiMax = 2;
      if(tmp[i].aiMax > 10) tmp[i].aiMax = 10;
      if(tmp[i].lot <= 0) tmp[i].lot = 0.01;
      StringToLower(tmp[i].mode);
      if(canonPairs != "") canonPairs += ",";
      canonPairs += tmp[i].id + ":" + tmp[i].broker + ":" + IntegerToString(tmp[i].stratOn ? 1 : 0) + ":" +
                    tmp[i].mode + ":" + tmp[i].tf + ":" + DoubleToString(tmp[i].lot, 2) + ":" +
                    IntegerToString(tmp[i].aiOn ? 1 : 0);
   }

   if(StringLen(InpSecret) > 0)
   {
      string canonical = "PAIRS_CONFIG|" + IntegerToString(power) + "|" + IntegerToString(minConf) + "|" +
                         canonPairs + "|" + IntegerToString(ts);
      string expected  = HmacSha256Hex(InpSecret, canonical);
      string sig       = ExtractJsonString(json, "sig");
      StringToLower(sig);
      if(sig == "" || sig != expected)
      {
         Print("PAIRS_CONFIG REJECTED: bad signature");
         return;
      }
      if(MathAbs((long)TimeGMT() - ts) > 86400 * 7)
      {
         Print("PAIRS_CONFIG REJECTED: stale timestamp");
         return;
      }
   }

   // v3.29: gold-only. Do not apply a leftover PAIRS_CONFIG (would restore non-gold
   // cards and overwrite gold gates). HMAC already verified when a secret is set.
   {
      static datetime s_pairsIgnoreLog = 0;
      if(TimeGMT() - s_pairsIgnoreLog >= 60)
      {
         s_pairsIgnoreLog = TimeGMT();
         Print("PAIRS_CONFIG ignored (v3.33 gold-only; gold enable is AI_CONFIG goldTrading / InpGoldTradingEnabled)");
      }
   }
   return;
}

bool PairsPlace(string id, string sym, string action, double lot, double entry, double sl, double tp,
                string tag, int cap, string note)
{
   if(action != "BUY" && action != "SELL") return false;
   if(cap < 1) cap = 1;
   if(CleanTag(tag) == "A") { if(cap > 10) cap = 10; }
   else if(cap > 4) cap = 4;
   string orderId = "pr-" + IntegerToString((long)TimeGMT()) + "-" + IntegerToString(MathRand());
   long ts = (long)TimeGMT();
   string acct = AccountTypeText();
   double lotIn = lot;
   lot = ClampLotForSymbol(sym, lot);
   if(MathAbs(lot - lotIn) > 1e-8)
      Print("GOLD ", id, " lot adjusted from ", DoubleToString(lotIn, 4), " to ", DoubleToString(lot, 4),
            " for ", sym, " (account volume min/step/max)");
   string canonical = orderId + "|" + action + "|" + sym + "|" + DoubleToString(lot, 2) + "|" +
                      DoubleToString(entry, 2) + "|" + DoubleToString(sl, 2) + "|" +
                      DoubleToString(tp, 2) + "|" + acct + "|" + IntegerToString(ts);
   string sig = HmacSha256Hex(InpSecret, canonical);
   string orderJson = "{\"id\":\"" + orderId + "\",\"action\":\"" + action + "\",\"symbol\":\"" + AiEscapeJson(sym) +
                      "\",\"accountType\":\"" + acct + "\",\"volume\":" + DoubleToString(lot, 2) +
                      ",\"entry\":" + DoubleToString(entry, 2) + ",\"stopLoss\":" + DoubleToString(sl, 2) +
                      ",\"takeProfit\":" + DoubleToString(tp, 2) + ",\"entryType\":\"MARKET\"" +
                      ",\"tag\":\"" + tag + "\",\"maxPositions\":" + IntegerToString(cap) +
                      ",\"ts\":" + IntegerToString(ts) + ",\"sig\":\"" + sig + "\",\"note\":\"" + AiEscapeJson(note) + "\"}";
   return HandleOrder(orderJson, action);
}

void PairsLog(int i, string msg, bool everyBar)
{
   datetime now = TimeGMT();
   if(!everyBar && g_pairWarnAt[i] > 0 && now - g_pairWarnAt[i] < 60) return;
   g_pairWarnAt[i] = now;
   Print(msg);
}

void EnsureGoldStrategySlot()
{
   int gi = -1;
   for(int i = 0; i < g_pairsCount; i++)
   {
      string pid = g_pairs[i].id;
      StringToUpper(pid);
      if(pid == "GOLD" || SymbolIsGold(g_pairs[i].broker) || SymbolIsGold(g_pairs[i].id))
      {
         gi = i;
         break;
      }
   }
   if(gi < 0)
   {
      if(g_pairsCount >= PAIRS_MAX)
         gi = 0;
      else
      {
         ArrayResize(g_pairs, g_pairsCount + 1);
         gi = g_pairsCount;
         g_pairsCount++;
      }
      g_pairs[gi].id = "GOLD";
      g_pairs[gi].broker = (g_goldTradeSymbol != "" ? g_goldTradeSymbol : InpDefaultSymbol);
      g_pairs[gi].stratOn = g_goldStrategyOn;
      g_pairs[gi].mode = (g_goldStratMode != "" ? g_goldStratMode : "normal");
      g_pairs[gi].tf = (g_goldStratTf != "" ? g_goldStratTf : "15min");
      g_pairs[gi].lot = (g_aiLot > 0 ? g_aiLot : InpAiDefaultLot);
      g_pairs[gi].aiOn = false;
      g_pairs[gi].aiMax = g_aiMaxPositions;
      g_pairs[gi].lastStratBar = 0;
      g_pairs[gi].lastAiBar = 0;
      g_pairs[gi].lastStratAt = 0;
      g_pairs[gi].lastAiAt = 0;
      g_pairs[gi].dayCountR = 0;
      g_pairs[gi].dayCountA = 0;
      g_pairs[gi].dayStamp = 0;
   }
   if(g_goldTradeSymbol != "") g_pairs[gi].broker = g_goldTradeSymbol;
   else if(g_pairs[gi].broker == "") g_pairs[gi].broker = InpDefaultSymbol;
   if(g_goldStratFromApp)
   {
      g_pairs[gi].stratOn = g_goldStrategyOn;
      if(g_goldStratMode != "") g_pairs[gi].mode = g_goldStratMode;
      if(g_goldStratTf != "") g_pairs[gi].tf = g_goldStratTf;
   }
   else
   {
      g_goldStrategyOn = g_pairs[gi].stratOn;
      if(g_pairs[gi].mode != "") g_goldStratMode = g_pairs[gi].mode;
      if(g_pairs[gi].tf != "") g_goldStratTf = g_pairs[gi].tf;
   }
   if(g_aiLot > 0) g_pairs[gi].lot = g_aiLot;
   g_pairs[gi].aiOn = false;   // gold AI is AiEvaluateClosed (v3.33 mechanical rules) only
}

void PairsTick()
{
   // v3.29 gold-only: gold strategy is not gated by leftover pairs power.
   // Non-gold pairs never receive new entries. Leftover non-gold positions are left alone.
   EnsureGoldStrategySlot();
   if(g_pairsCount <= 0) return;

   PairsNewsTick();
   bool news = PairsInNewsBlackout();
   g_pairsAiCallsTick = 0;
   int today = PairsDayStamp();

   for(int i = 0; i < g_pairsCount; i++)
   {
      string pid = g_pairs[i].id;
      StringToUpper(pid);
      bool isGoldRow = (pid == "GOLD" || SymbolIsGold(g_pairs[i].broker) || SymbolIsGold(g_pairs[i].id));
      if(!isGoldRow) continue;
      if(!g_pairs[i].stratOn) continue;

      string label = "GOLD " + PairsTfShort(g_pairs[i].tf) + " " + PairsModeTitle(g_pairs[i].mode);

      if(!g_goldTradingEnabled)
      {
         string pid = g_pairs[i].id;
         StringToUpper(pid);
         if(pid == "GOLD" || SymbolIsGold(g_pairs[i].broker) || SymbolIsGold(g_pairs[i].id))
         {
            PairsLog(i, label + ": gold trading OFF — no new gold entries (existing positions still managed)", false);
            continue;
         }
      }
      if(g_pairs[i].mode != "breakout" && !PairsInSession(g_pairs[i].id, g_pairs[i].broker))
      {
         PairsLog(i, label + ": skipped (outside London/NY session 11:00-21:59 Asia/Dubai)", false);
         continue;
      }

      string sym = ResolveGoldSymbol(g_pairs[i].broker != "" ? g_pairs[i].broker : g_pairs[i].id);
      if(sym == "" || !SymbolSelect(sym, true) || SymbolInfoDouble(sym, SYMBOL_BID) <= 0)
      {
         PairsLog(i, label + ": skipped (symbol not in Market Watch or no bid: " +
                  (g_pairs[i].broker != "" ? g_pairs[i].broker : g_pairs[i].id) + ")", false);
         continue;
      }

      bool isBreakout = (g_pairs[i].mode == "breakout");
      bool isSniper = (g_pairs[i].mode == "sniper");
      if(!isBreakout && !isSniper)
      {
         // v3.45: R modes normal / scalping / spike / liquidity (and bounce) removed: only Sniper 4H and Breakout 1H trade
         if(g_pairs[i].stratOn)
            PairsLog(i, label + ": mode '" + g_pairs[i].mode + "' was removed in v3.45 (only sniper 4H / breakout 1H), no entry", false);
         continue;
      }
      ENUM_TIMEFRAMES tf = isBreakout ? PERIOD_H1 : PERIOD_H4;
      MqlRates r[];
      ArraySetAsSeries(r, false);
      int want = isBreakout ? 120 : 260;
      int needGot = isBreakout ? 50 : 220;
      int needClosed = isBreakout ? 40 : 210;
      int got = CopyRates(sym, tf, 0, want, r);
      if(got < needGot)
      {
         PairsLog(i, label + ": waiting for bars on " + sym + " (got " + IntegerToString(got) + ", need " + IntegerToString(needGot) + ")", false);
         continue;
      }
      int count = got - 1;
      if(count < needClosed)
      {
         PairsLog(i, label + ": waiting for bars on " + sym + " (closed " + IntegerToString(count) + ", need " + IntegerToString(needClosed) + ")", false);
         continue;
      }
      datetime closed = r[count - 1].time;

      if(g_pairs[i].dayStamp != today)
      {
         g_pairs[i].dayStamp  = today;
         g_pairs[i].dayCountR = 0;
         g_pairs[i].dayCountA = 0;
      }

      if(g_pairs[i].stratOn && closed > g_pairs[i].lastStratBar)
      {
         g_pairs[i].lastStratBar = closed;
         // v3.45 stale-bar guard: only a freshly closed bar may trade (after a restart / downtime the last closed bar can be
         // hours old while the entry would be at today's price). Fresh = closed less than min(1 bar, 30 min) ago.
         long ageSec = (long)TimeTradeServer() - ((long)closed + (long)PeriodSeconds(tf));
         long maxAge = MathMin((long)PeriodSeconds(tf), (long)1800);
         if(ageSec > maxAge)
         {
            Print(label, ": the last closed bar is too old (", ageSec / 60, " min), waiting for the next close");
         }
         else if(news)
         {
            Print(label, ": skip entry, high-impact USD news window");
            SendSignalToApp(sym, "NONE", g_pairs[i].lot, 0, 0, 0, "Strategy", "R", g_pairs[i].tf,
                            "blocked: high-impact USD news window", false);
         }
         else
         {
            double atr = 0;
            int sig = PairsEvalClosed(sym, r, count, g_pairs[i].mode, atr);
            if(sig == 0 || atr <= 0)
               Print(label, ": no signal");
            else
            {
               int cool = (InpGoldStratCooldownBars > 0 ? InpGoldStratCooldownBars : 0);
               int barSec = (int)PeriodSeconds(tf);
               double slMul, tpMul;
               PairsSlTpMult(g_pairs[i].mode, slMul, tpMul);
               double bid = SymbolInfoDouble(sym, SYMBOL_BID);
               double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
               int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
               string action = (sig > 0 ? "BUY" : "SELL");
               double entry = (sig > 0 ? ask : bid);
               double sl = (sig > 0) ? entry - slMul * atr : entry + slMul * atr;
               double tp = (sig > 0) ? entry + tpMul * atr : entry - tpMul * atr;
               sl = NormalizeDouble(sl, digits);
               tp = NormalizeDouble(tp, digits);
               string block = "";
               if(g_pairs[i].lastStratAt > 0 && barSec > 0 &&
                  TimeGMT() - g_pairs[i].lastStratAt < cool * barSec)
                  block = "blocked: cooldown";
               else if(InpGoldStratMaxOrdersDay > 0 && g_pairs[i].dayCountR >= InpGoldStratMaxOrdersDay)
                  block = "blocked: daily cap";
               if(block != "")
               {
                  Print(label, ": ", action, " ", block);
                  SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "Strategy", "R",
                                  g_pairs[i].tf, block, false);
               }
               else
               {
                  Print(label, ": ", action, " ", DoubleToString(g_pairs[i].lot, 2), " ", sym,
                        " @ ", DoubleToString(entry, digits),
                        " | SL ", DoubleToString(sl, digits), " | TP ", DoubleToString(tp, digits));
                  // v3.45: cooldown / daily cap count only a placed order, and the app hears "traded" only then
                  bool placedR = PairsPlace(g_pairs[i].id, sym, action, g_pairs[i].lot, entry, sl, tp, "R", InpGoldStratMax,
                                            g_pairs[i].mode + " " + g_pairs[i].tf);
                  if(placedR)
                  {
                     SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "Strategy", "R",
                                     g_pairs[i].tf, g_pairs[i].mode + " " + g_pairs[i].tf, true);
                     g_pairs[i].lastStratAt = TimeGMT();
                     g_pairs[i].dayCountR++;
                  }
                  else
                     SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "Strategy", "R",
                                     g_pairs[i].tf, "blocked: order rejected by the EA (see the Experts log)", false);
               }
            }
         }
      }

      if(g_pairs[i].aiOn && closed > g_pairs[i].lastAiBar)
      {
         string aiLabel = g_pairs[i].id + " " + PairsTfShort(g_pairs[i].tf) + " AI";
         if(StringLen(InpGeminiApiKey) == 0)
         {
            g_pairs[i].lastAiBar = closed;
            Print(aiLabel, ": skipped (no Gemini key on the EA)");
         }
         else if(g_pairsAiCallsTick >= 1)
         {
            // leave lastAiBar so the next timer can still evaluate this closed bar
         }
         else if(news)
         {
            g_pairs[i].lastAiBar = closed;
            Print(aiLabel, ": skip entry, high-impact USD news window");
            SendSignalToApp(sym, "NONE", g_pairs[i].lot, 0, 0, 0, "AI", "A", g_pairs[i].tf,
                            "blocked: high-impact USD news window", false);
         }
         else
         {
            g_pairsAiCallsTick++;
            g_pairs[i].lastAiBar = closed;
            int c = count - 1;
            double close[];
            ArrayResize(close, count);
            for(int k = 0; k < count; k++) close[k] = r[k].close;
            double e20[], e50[], e200[], rsi[], atrArr[];
            PairsEma(close, count, 20, e20);
            PairsEma(close, count, 50, e50);
            PairsEma(close, count, 200, e200);
            PairsRsi(close, count, 14, rsi);
            PairsAtr(r, count, 14, atrArr);
            string rows = "";
            int from = MathMax(0, count - 30);
            for(int k = from; k < count; k++)
            {
               if(rows != "") rows += "\n";
               rows += DoubleToString(r[k].open, 2) + "," + DoubleToString(r[k].high, 2) + "," +
                       DoubleToString(r[k].low, 2) + "," + DoubleToString(r[k].close, 2);
            }
            string prompt = "You are a cautious trading analyst. Symbol " + g_pairs[i].id +
                            ", timeframe " + g_pairs[i].tf +
                            ". " + AiAllowedSetupsPrompt() +
                            "Never enter against the H1/M30 trend or a strong impulse unless a confirmed liquidity sweep plus reversal close exists. " +
                            ". Last 30 closed candles (open,high,low,close), oldest first:\n" + rows + "\n" +
                            "EMA20 " + DoubleToString(e20[c], 2) +
                            ", EMA50 " + DoubleToString(e50[c], 2) +
                            ", EMA200 " + DoubleToString(e200[c], 2) +
                            ", RSI14 " + DoubleToString(rsi[c], 1) +
                            ", ATR14 " + DoubleToString(atrArr[c], 2) + ".\n" +
                            "Answer ONLY JSON: {\"action\":\"BUY\"|\"SELL\"|\"NONE\",\"tag\":\"" + AiAllowedTagList() + "\",\"confidence\":0-100,\"reason\":\"short\"}. Use NONE unless the setup is clear. " + AiProContext(sym);

            string bodyStr = "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"" + AiEscapeJson(prompt) + "\"}]}],\"generationConfig\":{\"responseMimeType\":\"application/json\",\"maxOutputTokens\":1024}}";
            string rawResp = "";
            int res = GeminiPost(bodyStr, 20000, rawResp);     // v3.48: key in the header, 20 s, readable error
            if(res != 200)
            {
               Print(aiLabel, ": Gemini failed: ", GeminiErrText(res, rawResp));
               continue;
            }
            string action = "", tag = "", reason = "";
            int conf = 0;
            if(!AiParseDecision(rawResp, action, conf, tag, reason))
            {
               Print(aiLabel, ": PARSE FAIL");
               continue;
            }
            string modeTag = tag;
            if(modeTag == "") modeTag = "N";
            Print(aiLabel, ": ", action, " ", conf, "% mode=", AiModeName(modeTag), " - ", reason);
            if((action != "BUY" && action != "SELL") || conf < g_pairsMinConf)
               continue;
            if(e50[c] <= 0 || e200[c] <= 0)
            {
               Print(aiLabel, " skipped: no EMA50/200 trend");
               continue;
            }
            if(action == "BUY" && !(e50[c] > e200[c]))
            {
               Print(aiLabel, " skipped: trend disagreement (want BUY, EMA50 ",
                     DoubleToString(e50[c], 2), " vs EMA200 ", DoubleToString(e200[c], 2), ")");
               continue;
            }
            if(action == "SELL" && !(e50[c] < e200[c]))
            {
               Print(aiLabel, " skipped: trend disagreement (want SELL, EMA50 ",
                     DoubleToString(e50[c], 2), " vs EMA200 ", DoubleToString(e200[c], 2), ")");
               continue;
            }
            if(atrArr[c] <= 0) continue;
            double slMul = (InpAiSlAtr > 0 ? InpAiSlAtr : 1.2);
            double tpMul = (InpAiTpAtr > 0 ? InpAiTpAtr : 2.0);
            double bid = SymbolInfoDouble(sym, SYMBOL_BID);
            double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
            int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
            double entry = (action == "BUY") ? ask : bid;
            double slDist = slMul * atrArr[c];
            double tpDist = tpMul * atrArr[c];
            double sl = (action == "BUY") ? entry - slDist : entry + slDist;
            double tp = (action == "BUY") ? entry + tpDist : entry - tpDist;
            sl = NormalizeDouble(sl, digits);
            tp = NormalizeDouble(tp, digits);
            string why = "";
            if(!AiTrendAllows(sym, action, why))
            {
               Print(aiLabel, " skipped: ", why);
               SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "AI", "A", g_pairs[i].tf, why, false);
               continue;
            }
            if(AiSameDirInDrawdown(sym, action))
            {
               why = "blocked: a same-direction AI position is already in drawdown";
               Print(aiLabel, " skipped: ", why);
               SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "AI", "A", g_pairs[i].tf, why, false);
               continue;
            }
            if(!AiAcceptMode(sym, action, conf, modeTag, slDist, tpDist, atrArr[c], why))
            {
               Print(aiLabel, " skipped: ", why);
               SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "AI", "A", g_pairs[i].tf, why, false);
               continue;
            }
            int cool = (InpGoldStratCooldownBars > 0 ? InpGoldStratCooldownBars : 0);
            int barSec = (int)PeriodSeconds(tf);
            if(g_pairs[i].lastAiAt > 0 && barSec > 0 && TimeGMT() - g_pairs[i].lastAiAt < cool * barSec)
            {
               Print(aiLabel, ": skipped (cooldown)");
               SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "AI", "A", g_pairs[i].tf, "blocked: cooldown", false);
               continue;
            }
            if(InpGoldStratMaxOrdersDay > 0 && g_pairs[i].dayCountA >= InpGoldStratMaxOrdersDay)
            {
               Print(aiLabel, ": skipped (daily cap)");
               SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "AI", "A", g_pairs[i].tf, "blocked: daily cap", false);
               continue;
            }
            int maxPos = g_pairs[i].aiMax;
            if(maxPos < 1) maxPos = 1;
            if(maxPos > 10) maxPos = 10;
            int openAI = CountOurAiExposure(sym);
            Print("open AI positions = ", openAI, " / max ", maxPos);
            if(openAI >= maxPos)
            {
               Print(aiLabel, ": skipped, ", openAI, " open AI positions (max ", maxPos, ")");
               SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "AI", "A", g_pairs[i].tf, "blocked: max AI positions", false);
               continue;
            }
            reason = "[" + modeTag + " " + AiModeName(modeTag) + "] " + reason;
            Print(aiLabel, ": chosen mode=", AiModeName(modeTag), " ", action, " ", DoubleToString(g_pairs[i].lot, 2), " ", sym,
                  " @ ", DoubleToString(entry, digits),
                  " | SL ", DoubleToString(sl, digits), " | TP ", DoubleToString(tp, digits), " | ", reason);
            SendSignalToApp(sym, action, g_pairs[i].lot, entry, sl, tp, "AI", "A", g_pairs[i].tf, reason, true);
            PairsPlace(g_pairs[i].id, sym, action, g_pairs[i].lot, entry, sl, tp, "A", maxPos, reason);
            AiRememberMode(modeTag);
            g_pairs[i].lastAiAt = TimeGMT();
            g_pairs[i].dayCountA++;
         }
      }
   }
}

//+------------------------------------------------------------------+
//| v3.42 DAILY BACKTEST (app 3.2.34)                                 |
//|  - BTHIST: closed M5 bars of the gold trade symbol for the app's  |
//|    backtest history (on request + new bars every 1 h / 4 h / day). |
//|  - Level Bounce + EA Watcher replay over the last 365 days, time- |
//|    sliced on the timer (never blocks the poll), every interval;   |
//|    BTRES at most once per 4 h.                                    |
//|  - "Only trade when backtest is green" gates for G and A from     |
//|    AI_CONFIG (lbBtGate / lbBtLb / aiBtGate / aiBtLb, OFF default).|
//| Nothing here places, modifies or closes an order.                 |
//+------------------------------------------------------------------+
#define BT_NL 7
int      g_btLb[BT_NL] = {1, 3, 7, 10, 30, 90, 365};   // v3.45: + 12 months
double   g_maxSL = 50.0;             // v3.47: global Max SL ($), input then AI_CONFIG maxSL (persisted)
bool     g_lbBtGate = true;          // ON by default (user decision); the app can switch it off via AI_CONFIG
int      g_lbBtLb   = 365;
bool     g_aiBtGate = true;
int      g_aiBtLb   = 365;
int      g_btPushMin = 240;         // 60 / 240 / 1440 (input, then AI_CONFIG btPushMin)
datetime g_btResLastPub = 0;        // GMT of the last BTRES message (max one per 4 h)
int BtClampPush(int v) { return (v == 60 || v == 240 || v == 1440) ? v : 240; }

// results of the last finished replay: row 0 = Level Bounce 5M, 1 = Level Bounce 15M, 2 = EA Watcher (g_btResAiTf)
double   g_btRes[3][BT_NL][4];      // trades, wins, gross win $, gross loss $ (per 0.01 lot)
datetime g_btResAt  = 0;            // GMT when it finished (0 = none yet)
long     g_btResEnd = 0;            // UTC close of the last M5 bar used
int      g_btResAiTf = 0;           // minutes
bool     g_btResSent = false;

// replay state
int      g_btPhase = 0;             // 0 idle, 1 load, 2 LB 5M, 3 LB 15M, 4 AI, 5 publish
int      g_btDay   = -1;            // GMT day_of_year of the last started replay
bool     g_btNyRule = true;         // server clock = New York + 7 h (XM): per-bar DST rule
MqlRates g_btM5[];  long g_btT5[];  double g_btSp[]; int g_btN5 = 0;
MqlRates g_btM15[]; long g_btT15[]; int g_btN15 = 0;
MqlRates g_btH1[];  long g_btTH1[]; int g_btNH1 = 0;
MqlRates g_btM30[]; long g_btTM30[]; int g_btNM30 = 0;
int      g_btK = 0, g_btK0 = 0;     // replay cursor / first signal bar
int      g_btJ15 = -1, g_btJH = -1, g_btJM = -1;
int      g_btAiShift = 0, g_btAiShiftEnd = 0;
ENUM_TIMEFRAMES g_btAiTfRun = PERIOD_H4;
long     g_btTrIn[]; long g_btTrOut[]; double g_btTrPnl[]; int g_btTrSide[]; double g_btTrEntry[]; bool g_btTrDone[]; int g_btTrN = 0;
long     g_btLbLastSigT = -1; long g_btLbRecT[]; double g_btLbRecL[]; int g_btLbRecN = 0;

// BTHIST sender
long     g_bthFrom = 0;             // next bar to send (UTC open, s); 0 = nothing queued
datetime g_bthLastSent = 0;
int      g_bthDay = -1, g_bthCount = 0, g_bthSeq = 0;

long BtServerToUtc(long srv)
{
   if(g_btNyRule)
   {
      long guess = srv - 3 * 3600;
      return srv - (long)(LbNyOffsetHours(guess) + 7) * 3600;
   }
   return srv - SigGmtOffset();
}
long BtUtcToServer(long utc)
{
   if(g_btNyRule) return utc + (long)(LbNyOffsetHours(utc) + 7) * 3600;
   return utc + SigGmtOffset();
}
void BtDetectClock()
{
   long nowUtc = (long)TimeGMT();
   g_btNyRule = (SigGmtOffset() == (long)(LbNyOffsetHours(nowUtc) + 7) * 3600);
}

string BtResUrl() { return (StringLen(InpStreamUrl) > 0 ? InpStreamUrl : InpNtfyUrl); }

//--- persistence of the gate settings + results (survive EA / MT5 restarts)
void BtPersistGate()
{
   GlobalVariableSet("XAUGoldPro_BT_lbGate", g_lbBtGate ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_BT_lbLb", (double)g_lbBtLb);
   GlobalVariableSet("XAUGoldPro_BT_aiGate", g_aiBtGate ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_BT_aiLb", (double)g_aiBtLb);
   GlobalVariableSet("XAUGoldPro_BT_push", (double)g_btPushMin);
   GlobalVariableSet("XAUGoldPro_BT_maxSL", g_maxSL);   // v3.47
}
void BtPersistResults()
{
   for(int r = 0; r < 3; r++)
      for(int i = 0; i < BT_NL; i++)
         for(int q = 0; q < 4; q++)
            GlobalVariableSet("XAUGoldPro_BT_r" + IntegerToString(r) + "_" + IntegerToString(i) + "_" + IntegerToString(q), g_btRes[r][i][q]);
   GlobalVariableSet("XAUGoldPro_BT_at", (double)g_btResAt);
   GlobalVariableSet("XAUGoldPro_BT_end", (double)g_btResEnd);
   GlobalVariableSet("XAUGoldPro_BT_aitf", (double)g_btResAiTf);
   GlobalVariableSet("XAUGoldPro_BT_day", (double)g_btDay);
}
int BtClampLb(int v) { for(int i = 0; i < BT_NL; i++) if(g_btLb[i] == v) return v; return 365; }

void BtInit()
{
   BtDetectClock();
   g_btPushMin = BtClampPush(InpBtPushMinutes);
   if(GlobalVariableCheck("XAUGoldPro_BT_push")) g_btPushMin = BtClampPush((int)GlobalVariableGet("XAUGoldPro_BT_push"));
   g_maxSL = InpMaxSL;                                              // v3.47
   if(GlobalVariableCheck("XAUGoldPro_BT_maxSL")) g_maxSL = GlobalVariableGet("XAUGoldPro_BT_maxSL");
   if(GlobalVariableCheck("XAUGoldPro_BT_pub")) g_btResLastPub = (datetime)GlobalVariableGet("XAUGoldPro_BT_pub");
   if(GlobalVariableCheck("XAUGoldPro_BT_lbGate"))
   {
      g_lbBtGate = (GlobalVariableGet("XAUGoldPro_BT_lbGate") > 0.5);
      g_lbBtLb   = BtClampLb((int)GlobalVariableGet("XAUGoldPro_BT_lbLb"));
      g_aiBtGate = (GlobalVariableGet("XAUGoldPro_BT_aiGate") > 0.5);
      g_aiBtLb   = BtClampLb((int)GlobalVariableGet("XAUGoldPro_BT_aiLb"));
   }
   if(GlobalVariableCheck("XAUGoldPro_BT_at"))
   {
      for(int r = 0; r < 3; r++)
         for(int i = 0; i < BT_NL; i++)
            for(int q = 0; q < 4; q++)
            {
               string n = "XAUGoldPro_BT_r" + IntegerToString(r) + "_" + IntegerToString(i) + "_" + IntegerToString(q);
               g_btRes[r][i][q] = (GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0.0);
            }
      g_btResAt   = (datetime)GlobalVariableGet("XAUGoldPro_BT_at");
      g_btResEnd  = (long)GlobalVariableGet("XAUGoldPro_BT_end");
      g_btResAiTf = (int)GlobalVariableGet("XAUGoldPro_BT_aitf");
      g_btDay     = (int)GlobalVariableGet("XAUGoldPro_BT_day");
      g_btResSent = true;   // already sent before the restart
   }
   Print("Daily backtest (v3.42): replay ", (InpBacktestReplay ? "ON" : "OFF"), ", M5 history to the app ", (InpBtHistSend ? "ON" : "OFF"),
         " | gates: Level Bounce ", (g_lbBtGate ? "ON " + IntegerToString(g_lbBtLb) + "d" : "OFF"),
         ", EA Watcher ", (g_aiBtGate ? "ON " + IntegerToString(g_aiBtLb) + "d" : "OFF"),
         " | interval ", g_btPushMin, " min | server clock ", (g_btNyRule ? "New York + 7 h" : "fixed offset"));
}

// AI_CONFIG fields (unsigned, like lbOn). Absent = keep. Never switches a strategy ON or OFF.
void BtApplyConfigFromJson(string json)
{
   bool b = false, changed = false;
   if(LbJsonBool(json, "lbBtGate", b) && b != g_lbBtGate) { g_lbBtGate = b; changed = true; }
   if(LbJsonBool(json, "aiBtGate", b) && b != g_aiBtGate) { g_aiBtGate = b; changed = true; }
   if(StringFind(json, "\"lbBtLb\":") >= 0) { int v = BtClampLb((int)ExtractJsonDouble(json, "lbBtLb")); if(v != g_lbBtLb) { g_lbBtLb = v; changed = true; } }
   if(StringFind(json, "\"aiBtLb\":") >= 0) { int v = BtClampLb((int)ExtractJsonDouble(json, "aiBtLb")); if(v != g_aiBtLb) { g_aiBtLb = v; changed = true; } }
   if(StringFind(json, "\"maxSL\":") >= 0) { double v = ExtractJsonDouble(json, "maxSL"); if(v < 0) v = 0; if(v > 1000) v = 1000; if(MathAbs(v - g_maxSL) > 0.0001) { g_maxSL = v; changed = true; } }   // v3.47
   if(StringFind(json, "\"btPushMin\":") >= 0) { int v = BtClampPush((int)ExtractJsonDouble(json, "btPushMin")); if(v != g_btPushMin) { g_btPushMin = v; changed = true; } }
   if(!changed) return;
   BtPersistGate();
   Print("BACKTEST SYNCED -> interval ", g_btPushMin, " min, gates: Level Bounce ", (g_lbBtGate ? "ON " + IntegerToString(g_lbBtLb) + "d" : "OFF"),
         ", EA Watcher ", (g_aiBtGate ? "ON " + IntegerToString(g_aiBtLb) + "d" : "OFF"));
}

// Green = >= 10 trades, profit factor >= 1.0 and net > 0 (net > 0 already implies PF > 1). Fail closed: no result,
// a result older than 2 x the interval (daily: 36 h) or no row for this timeframe = blocked. row: 0 LB 5M, 1 LB 15M, 2 AI.
bool BtGreen(int row, int lb, int aiTfMin, string &why)
{
   why = "";
   if(g_btResAt <= 0) { why = "backtest gate: no backtest result yet"; return false; }
   long age = (long)TimeGMT() - (long)g_btResAt;
   long maxAge = (g_btPushMin >= 1440 ? 36 * 3600 : 2 * (long)g_btPushMin * 60);
   if(age > maxAge) { why = "backtest gate: result is " + IntegerToString(age / 60) + " min old (max " + IntegerToString(maxAge / 60) + " min)"; return false; }
   if(row == 2 && aiTfMin != g_btResAiTf) { why = "backtest gate: no backtest for this AI timeframe yet"; return false; }
   int li = -1;
   for(int i = 0; i < BT_NL; i++) if(g_btLb[i] == lb) li = i;
   if(li < 0) { why = "backtest gate: bad lookback"; return false; }
   double n = g_btRes[row][li][0], gw = g_btRes[row][li][2], gl = g_btRes[row][li][3];
   if(n >= 10 && gw - gl > 0 && (gl <= 0 || gw / gl >= 1.0)) return true;
   why = "backtest gate: " + IntegerToString(lb) + "d is red (" + IntegerToString((int)n) + " trades, net $" + DoubleToString(gw - gl, 0) +
         ", PF " + (gl > 0 ? DoubleToString(gw / gl, 2) : (gw > 0 ? "inf" : "0")) + ")";
   return false;
}
bool BtGateAllowsLb(int tf, string &why)
{
   why = "";
   if(!g_lbBtGate) return true;
   return BtGreen(tf == 5 ? 0 : 1, g_lbBtLb, 0, why);
}
bool BtGateAllowsAi(ENUM_TIMEFRAMES tf, string &why)
{
   why = "";
   if(!g_aiBtGate) return true;
   return BtGreen(2, g_aiBtLb, (int)(PeriodSeconds(tf) / 60), why);
}

//--- BTHIST -----------------------------------------------------------------------------------
// App -> EA: {"action":"BTHIST","source":"APP","from":<UTC s>} (harmless, read-only, unsigned like ANALYZE)
void BtHistHandleRequest(string json)
{
   if(!InpBtHistSend) return;
   long from = (long)ExtractJsonDouble(json, "from");
   long now = (long)TimeGMT();
   if(from <= 0 || from > now) return;
   if(from < now - 30 * 86400) from = now - 30 * 86400;     // at most 30 days per request
   if(g_bthFrom == 0 || from < g_bthFrom) g_bthFrom = from;
   Print("BTHIST: the app asked for M5 bars from ", TimeToString((datetime)from, TIME_DATE | TIME_MINUTES), " UTC");
}

string Bt36(long x)
{
   if(x == 0) return "";
   bool neg = (x < 0);
   if(neg) x = -x;
   string digs = "0123456789abcdefghijklmnopqrstuvwxyz";
   string s = "";
   while(x > 0) { s = StringSubstr(digs, (int)(x % 36), 1) + s; x /= 36; }
   return (neg ? "-" + s : s);
}
long BtCents(double px) { return (long)MathRound(px * 100.0); }

// One message per call at most. Same packing as BTHistory.packBTHIST in the app.
void BtHistTick()
{
   if(!InpBtHistSend) return;
   datetime now = TimeGMT();
   MqlDateTime dt; TimeToStruct(now, dt);
   if(dt.day_of_year != g_bthDay) { g_bthDay = dt.day_of_year; g_bthCount = 0; }
   // every g_btPushMin minutes: only the bars that are new since the last push (at most 3 days back)
   long lastSent = (GlobalVariableCheck("XAUGoldPro_BTH_last") ? (long)GlobalVariableGet("XAUGoldPro_BTH_last") : 0);
   long lastPush = (GlobalVariableCheck("XAUGoldPro_BTH_at") ? (long)GlobalVariableGet("XAUGoldPro_BTH_at") : 0);
   if(g_bthFrom == 0 && (long)now - lastPush >= (long)g_btPushMin * 60)
   {
      GlobalVariableSet("XAUGoldPro_BTH_at", (double)(long)now);
      long f = (long)now - (long)g_btPushMin * 60 - 600;
      if(lastSent > 0) f = lastSent + 300;
      if(f < (long)now - 3 * 86400) f = (long)now - 3 * 86400;
      if(f + 300 <= (long)now) g_bthFrom = f;                        // nothing new = nothing sent
   }
   if(g_bthFrom == 0) return;
   if(now < g_pubPauseTo) return;
   if((long)now - (long)g_bthLastSent < 10) return;
   int cap = InpBtHistDailyMax; if(cap < 0) cap = 0;
   if(g_bthCount >= cap) { Print("BTHIST skipped: daily cap ", cap, " reached (InpBtHistDailyMax)"); g_bthFrom = 0; return; }
   if(StreamSharesPollLimit() && g_tokens < 15.0) return;              // order polling first
   string sym = GoldTradeSymbol();
   if(sym == "") { g_bthFrom = 0; return; }

   MqlRates r[];
   ArraySetAsSeries(r, false);
   int got = CopyRates(sym, PERIOD_M5, (datetime)BtUtcToServer(g_bthFrom - 300), TimeTradeServer(), r);
   if(got <= 0) { g_bthFrom = 0; return; }
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   long nowUtc = (long)now;
   string d = "";
   long t0 = 0, p0 = 0, prevT = 0, prevC = 0, lastT = 0;
   int nb = 0;
   for(int i = 0; i < got; i++)
   {
      long t = BtServerToUtc((long)r[i].time);
      if(t + 300 > nowUtc) break;                                    // forming bar
      if(t < g_bthFrom)
      {
         prevC = BtCents(r[i].close); continue;
      }
      long op = BtCents(r[i].open), hi = BtCents(r[i].high), lo = BtCents(r[i].low), cl = BtCents(r[i].close);
      long sp = (long)MathRound((double)r[i].spread * point * 100.0);
      if(nb == 0)
      {
         t0 = t; prevT = t - 300;
         if(prevC == 0) prevC = op;
         p0 = prevC;
      }
      string item = Bt36((t - prevT) / 300 - 1) + "," + Bt36(op - prevC) + "," + Bt36(hi - (op > cl ? op : cl)) + "," +
                    Bt36((op < cl ? op : cl) - lo) + "," + Bt36(cl - op) + "," + Bt36((long)r[i].tick_volume) + "," + Bt36(sp);
      if(StringLen(d) + StringLen(item) + 1 > 3600) break;
      d += (nb == 0 ? "" : ";") + item;
      prevT = t; prevC = cl; lastT = t; nb++;
   }
   if(nb == 0) { g_bthFrom = 0; return; }
   g_bthSeq++;
   string js = "{\"source\":\"MT5\",\"type\":\"BTHIST\",\"symbol\":\"" + sym + "\",\"t0\":" + IntegerToString(t0) + ",\"p0\":" + IntegerToString(p0) +
               ",\"seq\":" + IntegerToString(g_bthSeq) + ",\"of\":0,\"d\":\"" + d + "\"}";
   char post[], result[];
   string resHeaders;
   string headers = "Content-Type: application/json\r\nPriority: min\r\nFirebase: no\r\nTags: chart\r\n";
   StringToCharArray(js, post, 0, StringLen(js), CP_UTF8);
   int res = PubPost(PUB_STATUS, "BTHIST", BtResUrl(), headers, 4000, post, result, resHeaders);
   g_bthLastSent = now;
   if(res == 200)
   {
      g_bthCount++;
      GlobalVariableSet("XAUGoldPro_BTH_last", (double)lastT);
      g_bthFrom = lastT + 300;
      if(g_bthFrom + 300 > nowUtc) g_bthFrom = 0;                    // all closed bars sent
      Print("BTHIST sent ", nb, " M5 bars up to ", TimeToString((datetime)lastT, TIME_DATE | TIME_MINUTES), " UTC");
   }
   else if(res != -2) Print("BTHIST publish failed (HTTP ", res, ")");
}

//--- replay --------------------------------------------------------------------------------------
int BtLoad(string sym, ENUM_TIMEFRAMES tf, int count, MqlRates &r[], long &t[])
{
   ArraySetAsSeries(r, false);
   int got = CopyRates(sym, tf, 1, count, r);                          // closed bars only
   if(got <= 0) return 0;
   ArrayResize(t, got);
   for(int i = 0; i < got; i++) t[i] = BtServerToUtc((long)r[i].time);
   return got;
}

void BtLbSwapState()   // exchange the live Level Bounce cooldown / lockout state with the replay's (LbDecide is shared)
{
   long t = g_lbLastSigT; g_lbLastSigT = g_btLbLastSigT; g_btLbLastSigT = t;
   int n = g_lbRecN; g_lbRecN = g_btLbRecN; g_btLbRecN = n;
   long tmpT[]; double tmpL[];
   ArrayCopy(tmpT, g_lbRecT); ArrayCopy(tmpL, g_lbRecL);
   ArrayResize(g_lbRecT, 0); ArrayResize(g_lbRecL, 0);
   ArrayCopy(g_lbRecT, g_btLbRecT); ArrayCopy(g_lbRecL, g_btLbRecL);
   ArrayResize(g_btLbRecT, 0); ArrayResize(g_btLbRecL, 0);
   ArrayCopy(g_btLbRecT, tmpT); ArrayCopy(g_btLbRecL, tmpL);
}

void BtResetTrades()
{
   g_btTrN = 0;
   ArrayResize(g_btTrIn, 0); ArrayResize(g_btTrOut, 0); ArrayResize(g_btTrPnl, 0);
   ArrayResize(g_btTrSide, 0); ArrayResize(g_btTrEntry, 0); ArrayResize(g_btTrDone, 0);
}

int BtOpenAt(long t)
{
   int n = 0;
   for(int i = 0; i < g_btTrN; i++) if(g_btTrIn[i] <= t && t < g_btTrOut[i]) n++;
   return n;
}

int BtIndex5(long t)   // first M5 bar opening at or after t
{
   int lo = 0, hi = g_btN5;
   while(lo < hi) { int mid = (lo + hi) / 2; if(g_btT5[mid] < t) lo = mid + 1; else hi = mid; }
   return lo;
}

// Walks the M5 bars from i0 (entry at its open). BUY exits on the bid (bar low / high), SELL on the ask (bar + its spread).
// The stop counts first when one bar touches both; a gap through a level fills at the open. beTrig > 0: from the bar after
// the profit reached beTrig the stop is entry + side * beBuf. holdSec > 0: closed at the open of the first bar that starts
// at or after entry + hold. Returns false if the trade is still open at the end (then it is not counted).
bool BtWalk(int side, int i0, double entry, double sl, double tp, long holdSec, double beTrig, double beBuf, long &outT, double &outPx)
{
   bool armed = false;
   double cur = sl;
   long tIn = g_btT5[i0];
   for(int i = i0; i < g_btN5; i++)
   {
      double sp = g_btSp[i];
      double add = (side < 0 ? sp : 0.0);
      double o = g_btM5[i].open + add, h = g_btM5[i].high + add, l = g_btM5[i].low + add;
      if(i > i0 && holdSec > 0 && g_btT5[i] >= tIn + holdSec) { outT = g_btT5[i]; outPx = o; return true; }
      if(armed)
      {
         double be = entry + side * beBuf;
         if((side > 0 && be > cur) || (side < 0 && be < cur)) cur = be;
      }
      if(side > 0)
      {
         if(i > i0 && o <= cur) { outT = g_btT5[i]; outPx = o; return true; }
         if(l <= cur)           { outT = g_btT5[i] + 300; outPx = cur; return true; }
         if(i > i0 && o >= tp)  { outT = g_btT5[i]; outPx = o; return true; }
         if(h >= tp)            { outT = g_btT5[i] + 300; outPx = tp; return true; }
         if(beTrig > 0 && h - entry >= beTrig) armed = true;
      }
      else
      {
         if(i > i0 && o >= cur) { outT = g_btT5[i]; outPx = o; return true; }
         if(h >= cur)           { outT = g_btT5[i] + 300; outPx = cur; return true; }
         if(i > i0 && o <= tp)  { outT = g_btT5[i]; outPx = o; return true; }
         if(l <= tp)            { outT = g_btT5[i] + 300; outPx = tp; return true; }
         if(beTrig > 0 && entry - l >= beTrig) armed = true;
      }
   }
   outT = 0x7FFFFFFF; outPx = 0;
   return false;
}

void BtAddTrade(int side, long tIn, double entry, bool done, long tOut, double px)
{
   int n = g_btTrN;
   ArrayResize(g_btTrIn, n + 1); ArrayResize(g_btTrOut, n + 1); ArrayResize(g_btTrPnl, n + 1);
   ArrayResize(g_btTrSide, n + 1); ArrayResize(g_btTrEntry, n + 1); ArrayResize(g_btTrDone, n + 1);
   g_btTrIn[n] = tIn; g_btTrOut[n] = tOut; g_btTrSide[n] = side; g_btTrEntry[n] = entry; g_btTrDone[n] = done;
   g_btTrPnl[n] = done ? (side > 0 ? px - entry : entry - px) : 0.0;
   g_btTrN = n + 1;
}

void BtStoreRow(int row)
{
   long endT = g_btT5[g_btN5 - 1] + 300;
   for(int i = 0; i < BT_NL; i++)
   {
      double n = 0, w = 0, gw = 0, gl = 0;
      long from = endT - (long)g_btLb[i] * 86400;
      for(int k = 0; k < g_btTrN; k++)
      {
         if(!g_btTrDone[k] || g_btTrIn[k] < from) continue;
         n += 1;
         double p = g_btTrPnl[k];
         if(p > 0) { w += 1; gw += p; } else gl -= p;
      }
      g_btRes[row][i][0] = n; g_btRes[row][i][1] = w; g_btRes[row][i][2] = gw; g_btRes[row][i][3] = gl;
   }
}

// Level Bounce at the close of M5 bar k, exactly as LbEvaluate does live (one timeframe per replay: tf 5 or 15).
void BtLbStep(int k, int tf)
{
   long nowUtc = g_btT5[k] + 300;
   int i0 = MathMax(0, k - 399), n5 = k - i0 + 1;
   if(n5 < 30) return;
   while(g_btJ15 + 1 < g_btN15 && g_btT15[g_btJ15 + 1] + 900 <= nowUtc) g_btJ15++;
   while(g_btJH + 1 < g_btNH1 && g_btTH1[g_btJH + 1] + 3600 <= nowUtc) g_btJH++;
   while(g_btJM + 1 < g_btNM30 && g_btTM30[g_btJM + 1] + 1800 <= nowUtc) g_btJM++;
   if(tf == 15 && (g_btJ15 < 0 || g_btT15[g_btJ15] + 900 != nowUtc)) return;   // the 15M bar did not close right now
   double h5[], l5[], h15[], l15[], c60[], c30[], lv[];
   long t5[], t15[];
   ArrayResize(h5, n5); ArrayResize(l5, n5); ArrayResize(t5, n5);
   for(int i = 0; i < n5; i++) { h5[i] = g_btM5[i0 + i].high; l5[i] = g_btM5[i0 + i].low; t5[i] = g_btT5[i0 + i]; }
   int j0 = MathMax(0, g_btJ15 - 199), n15 = (g_btJ15 >= 0 ? g_btJ15 - j0 + 1 : 0);
   ArrayResize(h15, n15); ArrayResize(l15, n15); ArrayResize(t15, n15);
   for(int i = 0; i < n15; i++) { h15[i] = g_btM15[j0 + i].high; l15[i] = g_btM15[j0 + i].low; t15[i] = g_btT15[j0 + i]; }
   int h1 = 0, m30 = 0;
   if(g_lbTrend)
   {
      int nh = (g_btJH >= 0 ? MathMin(1000, g_btJH + 1) : 0), nm = (g_btJM >= 0 ? MathMin(1000, g_btJM + 1) : 0);
      if(nh < 300 || nm < 300) return;
      ArrayResize(c60, nh); ArrayResize(c30, nm);
      for(int i = 0; i < nh; i++) c60[i] = g_btH1[g_btJH - nh + 1 + i].close;
      for(int i = 0; i < nm; i++) c30[i] = g_btM30[g_btJM - nm + 1 + i].close;
      h1 = LbBiasH1(c60, nh);
      m30 = LbBiasM30(c30, nm);
   }
   int nl = LbBuildLevels(h5, l5, t5, n5, h15, l15, t15, n15, nowUtc, lv);
   MqlRates bar;
   if(tf == 15) bar = g_btM15[g_btJ15]; else bar = g_btM5[k];
   double level = 0, risk = 0;
   int why = 0;
   int side = LbBarSide(lv, nl, bar.open, bar.high, bar.low, bar.close, level);
   if(side == 0) return;
   int acc = LbDecide(side, level, bar.high, bar.low, bar.close, nowUtc, tf, h1, m30, g_lbTrend, g_lbExitMode, risk, why);
   if(acc == 0 || k < g_btK0 || k + 1 >= g_btN5) return;
   // HandleOrder checks: positions cap (open + pending of tag G), spread limit
   if(BtOpenAt(nowUtc) >= LbClampMax(g_lbMaxPos)) return;
   int e = k + 1;
   if(InpMaxSpread > 0 && g_btSp[e] > InpMaxSpread) return;
   double entry = (acc > 0 ? g_btM5[e].open + g_btSp[e] : g_btM5[e].open);
   double slDist = (g_lbExitMode == 0 ? risk : g_lbSL);
   double tpDist = (g_lbExitMode == 0 ? InpLevelBounceRR * risk : g_lbTP);
   int holdMin = (g_lbExitMode == 0 ? InpLevelBounceHoldStructMin : InpLevelBounceHoldFixedMin);
   long tOut; double px;
   bool done = BtWalk(acc, e, entry, entry - acc * slDist, entry + acc * tpDist, (long)holdMin * 60,
                      (g_lbBE ? InpLevelBounceBETrigger : 0.0), 0.0, tOut, px);
   BtAddTrade(acc, g_btT5[e], entry, done, tOut, px);
}

// EA Watcher rules at the close of AI-timeframe bar `shift` + 1 (replay time = open of bar `shift`), same order of checks
// as AiEvaluateClosed. Gemini (confirm / comment), "AI alerts only" and layers are not replayed: every rules signal counts as one order.
void BtAiStep(string sym, ENUM_TIMEFRAMES tf, int shift)
{
   datetime vnowSrv = iTime(sym, tf, shift);
   if(vnowSrv <= 0) return;
   long vnow = BtServerToUtc((long)vnowSrv);
   int e = BtIndex5(vnow);
   if(e >= g_btN5 || g_btT5[e] - vnow > 600) return;                    // no M5 bar at that moment (gap)
   if(vnow < g_btT5[g_btK0]) return;
   // gold pause: New York hour 17
   long ny = vnow + (long)LbNyOffsetHours(vnow) * 3600;
   if((int)((ny % 86400) / 3600) == 17) return;
   double sp = g_btSp[e];
   if(InpMaxSpread > 0 && sp > InpMaxSpread) return;
   g_btVnow = vnowSrv;
   g_btVbid = g_btM5[e].open;
   double adx = AiReadBuf(g_hAdxT, 0, shift + 1);
   if(adx < 20.0) return;
   bool buyOk  = (StringLen(AiPreferredSetupKind(sym, "BUY", tf, shift)) > 0);
   bool sellOk = (StringLen(AiPreferredSetupKind(sym, "SELL", tf, shift)) > 0);
   string note = "";
   if(!buyOk && !sellOk && InpAiVoteEnabled)   // v3.45: same as live
   {
      string va = AiVoteAction(sym, tf, note, shift);
      if(va == "BUY")  { buyOk = true;  sellOk = false; }
      if(va == "SELL") { buyOk = false; sellOk = true; }
   }
   if(buyOk == sellOk) return;
   string action = buyOk ? "BUY" : "SELL";
   int side = buyOk ? 1 : -1;
   if(AIRequireTrendAgree)
   {
      int ts = BtShiftOn(sym, AiTrendTf(tf), shift) + 1;
      double e50t = AiReadBuf(g_hEma50T, 0, ts), e200t = AiReadBuf(g_hEma200T, 0, ts);
      bool have = (e50t > 0 && e200t > 0);
      if((side > 0 && !(have && e50t > e200t)) || (side < 0 && !(have && e50t < e200t))) return;
   }
   MqlRates ar[];
   ArraySetAsSeries(ar, false);
   int agot = BtCopyRates(sym, tf, shift, 300, ar);
   double atrVal = 0;
   if(agot > 30) { double atrArr[]; PairsAtr(ar, agot - 1, 14, atrArr); atrVal = atrArr[agot - 2]; }
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   double slDist, tpDist;
   if(atrVal > 0 && InpAiSlAtr > 0 && InpAiTpAtr > 0)
   {
      slDist = InpAiSlAtr * atrVal; tpDist = InpAiTpAtr * atrVal;
      double slMax, tpMax; AiClampsForTf(tf, slMax, tpMax);
      slDist = MathMax(InpAiSlMinUsd, MathMin(slMax, slDist));
      tpDist = MathMax(InpAiTpMinUsd, MathMin(tpMax, tpDist));
   }
   else { slDist = InpAiDefaultSlPts * point; tpDist = InpAiDefaultTpPts * point; }
   string why = "";
   if(!AiTrendAllows(sym, action, why, tf, shift)) return;
   double entry = (side > 0 ? g_btM5[e].open + sp : g_btM5[e].open);
   // AiSameDirInDrawdown: a same-direction replay position that is open and losing at this moment
   for(int i = 0; i < g_btTrN; i++)
      if(g_btTrSide[i] == side && g_btTrIn[i] <= g_btT5[e] && g_btT5[e] < g_btTrOut[i] &&
         (side > 0 ? g_btM5[e].open - g_btTrEntry[i] : g_btTrEntry[i] - (g_btM5[e].open + sp)) < 0) return;
   int maxPos = g_aiMaxPositions; if(maxPos < 1) maxPos = 1; if(maxPos > 10) maxPos = 10;
   if(BtOpenAt(g_btT5[e]) >= maxPos) return;
   double beTrig = (g_aiBreakevenEnabled ? (InpAiBeTriggerR > 0 ? InpAiBeTriggerR : 1.0) * slDist : 0.0);
   double beBuf = (InpAiBeBufferUsd >= 0 ? InpAiBeBufferUsd : 0.10);
   long tOut; double px;
   bool done = BtWalk(side, e, entry, entry - side * slDist, entry + side * tpDist, 0, beTrig, beBuf, tOut, px);
   BtAddTrade(side, g_btT5[e], entry, done, tOut, px);
}

void BtPublish()
{
   string js = "{\"source\":\"MT5\",\"type\":\"BTRES\",\"t\":" + IntegerToString((long)g_btResAt) + ",\"end\":" + IntegerToString(g_btResEnd) + ",\"r\":[";
   for(int row = 0; row < 3; row++)
   {
      string m = (row < 2 ? "levelBounce" : "aiWatcher");
      int tf = (row == 0 ? 5 : (row == 1 ? 15 : g_btResAiTf));
      js += (row == 0 ? "" : ",") + "{\"m\":\"" + m + "\",\"tf\":" + IntegerToString(tf) + ",\"L\":{";
      for(int i = 0; i < BT_NL; i++)
         js += (i == 0 ? "" : ",") + "\"" + IntegerToString(g_btLb[i]) + "\":[" + IntegerToString((int)g_btRes[row][i][0]) + "," +
               IntegerToString((int)g_btRes[row][i][1]) + "," + DoubleToString(g_btRes[row][i][2], 2) + "," + DoubleToString(g_btRes[row][i][3], 2) + "]";
      js += "}}";
   }
   js += "]}";
   char post[], result[];
   string resHeaders;
   string headers = "Content-Type: application/json\r\nPriority: min\r\nFirebase: no\r\nTags: chart\r\n";
   StringToCharArray(js, post, 0, StringLen(js), CP_UTF8);
   int res = PubPost(PUB_STATUS, "BTRES", BtResUrl(), headers, 4000, post, result, resHeaders);
   if(res == 200) { g_btResSent = true; g_btResLastPub = TimeGMT(); GlobalVariableSet("XAUGoldPro_BT_pub", (double)g_btResLastPub); Print("BTRES sent (Level Bounce 5M / 15M, EA Watcher ", g_btResAiTf, "M)"); }
   else if(res != -2) Print("BTRES publish failed (HTTP ", res, ")");
}

// Time-sliced: at most ~150 ms of replay work per timer call, so polling and orders never wait.
void BtTick()
{
   BtHistTick();
   if(!InpBacktestReplay) return;
   datetime now = TimeGMT();
   MqlDateTime dt; TimeToStruct(now, dt);
   if(g_btPhase == 0)
   {
      if(g_btResAt > 0 && !g_btResSent && (long)now - (long)g_btResAt < 36 * 3600 && now >= g_pubPauseTo &&
         (long)now - (long)g_btResLastPub >= 4 * 3600 - 300) { BtPublish(); return; }
      if(g_btResAt > 0 && (long)now - (long)g_btResAt < (long)g_btPushMin * 60 - 60) return;   // every interval (1 h / 4 h / day)
      g_btDay = dt.day_of_year;
      g_btPhase = 1;
   }
   string sym = GoldTradeSymbol();
   if(sym == "") { g_btPhase = 0; return; }
   uint start = GetTickCount();
   if(g_btPhase == 1)
   {
      BtDetectClock();
      // v3.45: 12 months + warm-up (gold trades ~23 h x 5 days, so 365 days is about 72,000 M5 bars; MT5 returns at most
      // "Max bars in chart" bars, default 100,000, so the full year normally fits).
      g_btN5 = BtLoad(sym, PERIOD_M5, 367 * 288 + 400, g_btM5, g_btT5);
      g_btN15 = BtLoad(sym, PERIOD_M15, 367 * 96 + 200, g_btM15, g_btT15);
      g_btNH1 = BtLoad(sym, PERIOD_H1, 367 * 24 + 1000, g_btH1, g_btTH1);
      g_btNM30 = BtLoad(sym, PERIOD_M30, 367 * 48 + 1000, g_btM30, g_btTM30);
      if(g_btN5 < 1000) { Print("BACKTEST: not enough M5 history yet (", g_btN5, " bars), try again tomorrow"); g_btPhase = 0; return; }
      double point = SymbolInfoDouble(sym, SYMBOL_POINT);
      ArrayResize(g_btSp, g_btN5);
      for(int i = 0; i < g_btN5; i++) g_btSp[i] = (double)g_btM5[i].spread * point;
      long endT = g_btT5[g_btN5 - 1] + 300;
      g_btK0 = BtIndex5(endT - 365 * 86400);
      long firstT = g_btT5[0];
      if(firstT > endT - 365 * 86400)
         Print("BACKTEST: the terminal has only ", IntegerToString((int)((endT - firstT) / 86400)), " days of M5 history (",
               g_btN5, " bars); the 1y row uses what is there. Raise Tools > Options > Charts > Max bars in chart for the full year.");
      g_btK = MathMax(0, g_btK0 - 24);   // 2 h warm-up for the cooldown / lockout state
      g_btJ15 = -1; g_btJH = -1; g_btJM = -1;
      g_btLbLastSigT = -1; g_btLbRecN = 0; ArrayResize(g_btLbRecT, 0); ArrayResize(g_btLbRecL, 0);
      BtResetTrades();
      g_btPhase = 2;
      Print("BACKTEST: replaying Level Bounce + EA Watcher on ", g_btN5, " M5 bars (", sym, ")");
      return;
   }
   if(g_btPhase == 2 || g_btPhase == 3)
   {
      int tf = (g_btPhase == 2 ? 5 : 15);
      if(LB_REMOVED) g_btK = g_btN5;     // v3.45: Level Bounce removed, its replay rows stay empty
      BtLbSwapState();
      while(g_btK < g_btN5 && GetTickCount() - start < 150) { BtLbStep(g_btK, tf); g_btK++; }
      BtLbSwapState();
      if(g_btK < g_btN5) return;
      BtStoreRow(g_btPhase == 2 ? 0 : 1);
      BtResetTrades();
      g_btK = MathMax(0, g_btK0 - 24);   // 2 h warm-up for the cooldown / lockout state
      g_btJ15 = -1; g_btJH = -1; g_btJM = -1;
      g_btLbLastSigT = -1; g_btLbRecN = 0; ArrayResize(g_btLbRecT, 0); ArrayResize(g_btLbRecL, 0);
      g_btPhase++;
      if(g_btPhase == 4)
      {
         g_btAiTfRun = g_aiTf;
         AiEnsureTfHandles(sym, g_btAiTfRun);
         long firstSrv = BtUtcToServer(g_btT5[g_btK0]);
         g_btAiShift = iBarShift(sym, g_btAiTfRun, (datetime)firstSrv, false);
         g_btAiShiftEnd = 0;
      }
      return;
   }
   if(g_btPhase == 4)
   {
      if(g_btAiTfRun != g_aiTf) { g_btPhase = 1; return; }               // AI timeframe changed: start again
      AiEnsureTfHandles(sym, g_btAiTfRun);
      if(BarsCalculated(g_hAdxT) < g_btAiShift + 2 || BarsCalculated(g_hEma50T) <= 0 || BarsCalculated(g_hEma200T) <= 0) return;
      while(g_btAiShift >= 0 && GetTickCount() - start < 150) { BtAiStep(sym, g_btAiTfRun, g_btAiShift); g_btAiShift--; }
      g_btVnow = 0; g_btVbid = 0;
      if(g_btAiShift >= 0) return;
      BtStoreRow(2);
      BtResetTrades();
      g_btResAiTf = (int)(PeriodSeconds(g_btAiTfRun) / 60);
      g_btResAt = TimeGMT();
      g_btResEnd = g_btT5[g_btN5 - 1] + 300;
      g_btResSent = false;
      BtPersistResults();
      g_btPhase = 0;
      ArrayResize(g_btM5, 0); ArrayResize(g_btT5, 0); ArrayResize(g_btSp, 0);
      ArrayResize(g_btM15, 0); ArrayResize(g_btT15, 0); ArrayResize(g_btH1, 0); ArrayResize(g_btTH1, 0); ArrayResize(g_btM30, 0); ArrayResize(g_btTM30, 0);
      Print("BACKTEST done: Level Bounce 5M ", (int)g_btRes[0][4][0], " / 15M ", (int)g_btRes[1][4][0], " / EA Watcher ",
            (int)g_btRes[2][4][0], " trades in 30 days");
      if(now >= g_pubPauseTo && (long)now - (long)g_btResLastPub >= 4 * 3600 - 300) BtPublish();   // max one BTRES per 4 h
   }
}

//+------------------------------------------------------------------+
//| v3.49 LEVEL SCALPER (tag P)                                      |
//| Stop orders a little before the nearest unbroken swing high      |
//| (buy-stop) / swing low (sell-stop) of the level timeframe, tight |
//| stop, fast trailing stop. Self-check on live-tick paper trades.  |
//| Settings: inputs, then the app's card (AI_CONFIG sc* fields).    |
//+------------------------------------------------------------------+
string ScTfName(int m)
{
   if(m == 0) return "Mixed 15M+1H+4H";
   if(m == 1440) return "Daily";
   if(m == 60) return "1H";
   if(m == 240) return "4H";
   return IntegerToString(m) + "M";
}

int ScClampTf(int m)
{
   if(m == 0 || m == 5 || m == 15 || m == 30 || m == 60 || m == 240 || m == 1440) return m;
   return 30;
}

ENUM_TIMEFRAMES ScTfEnum(int m)
{
   if(m == 5) return PERIOD_M5;
   if(m == 15) return PERIOD_M15;
   if(m == 30) return PERIOD_M30;
   if(m == 60) return PERIOD_H1;
   if(m == 240) return PERIOD_H4;
   if(m == 1440) return PERIOD_D1;
   return PERIOD_M30;
}

double ScClampD(double v, double lo, double hi) { if(v < lo) return lo; if(v > hi) return hi; return v; }
int    ScClampI(int v, int lo, int hi) { if(v < lo) return lo; if(v > hi) return hi; return v; }

string ScConfigText()
{
   return StringFormat("%s, %s orders, levels %s, lot %s, max %d, entry %.2fR stop %.2fR trail %.2fR (min $%.2f), max spread $%.2f, hold %d min, news filter %s, self-check %s (%d paper trades, PF >= %.2f), alerts %s",
                       (g_scOn ? "ON" : "OFF"), (g_scMode == 1 ? "LIMIT (fade)" : "STOP (breakout)"), ScTfName(g_scTf), (g_scLot > 0 ? DoubleToString(g_scLot, 2) : "Connect lot"), g_scMaxPos,
                       g_scEntryR, g_scStopR, g_scTrailR, g_scMinStop, g_scMaxSpread, g_scHoldMin, (g_scNews ? "ON" : "OFF"),
                       (g_scGate ? "ON" : "OFF"), g_scGateN, g_scGatePF, (g_scAlerts ? "ON" : "OFF"));
}

void ScPersist()
{
   GlobalVariableSet("XAUGoldPro_SC_On", g_scOn ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_SC_Tf", (double)g_scTf);
   GlobalVariableSet("XAUGoldPro_SC_Mode", (double)g_scMode);
   GlobalVariableSet("XAUGoldPro_SC_Lot", g_scLot);
   GlobalVariableSet("XAUGoldPro_SC_MaxPos", (double)g_scMaxPos);
   GlobalVariableSet("XAUGoldPro_SC_EntryR", g_scEntryR);
   GlobalVariableSet("XAUGoldPro_SC_StopR", g_scStopR);
   GlobalVariableSet("XAUGoldPro_SC_TrailR", g_scTrailR);
   GlobalVariableSet("XAUGoldPro_SC_MinStop", g_scMinStop);
   GlobalVariableSet("XAUGoldPro_SC_MaxSpread", g_scMaxSpread);
   GlobalVariableSet("XAUGoldPro_SC_HoldMin", (double)g_scHoldMin);
   GlobalVariableSet("XAUGoldPro_SC_News", g_scNews ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_SC_Gate", g_scGate ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_SC_GateN", (double)g_scGateN);
   GlobalVariableSet("XAUGoldPro_SC_GatePF", g_scGatePF);
   GlobalVariableSet("XAUGoldPro_SC_Alerts", g_scAlerts ? 1.0 : 0.0);
}

void ScInitFromInputs()
{
   g_scOn = InpScalpEnabled;
   g_scTf = ScClampTf(InpScalpLevelTf);
   g_scMode = (InpScalpMode == 1 ? 1 : 0);
   g_scLot = ScClampD(InpScalpLot, 0.0, 100.0);
   g_scMaxPos = ScClampI(InpScalpMaxPos, 1, 4);
   g_scEntryR = ScClampD(InpScalpEntryR, 0.0, 1.0);
   g_scStopR = ScClampD(InpScalpStopR, 0.01, 2.0);
   g_scTrailR = ScClampD(InpScalpTrailR, 0.01, 2.0);
   g_scMinStop = ScClampD(InpScalpMinStopUsd, 0.2, 50.0);
   g_scMaxSpread = ScClampD(InpScalpMaxSpread, 0.0, 10.0);
   g_scHoldMin = ScClampI(InpScalpMaxHoldMin, 0, 1440);
   g_scNews = InpScalpNewsFilter;
   g_scGate = InpScalpGate;
   g_scGateN = ScClampI(InpScalpGateN, 20, 300);
   g_scGatePF = ScClampD(InpScalpGatePF, 0.5, 10.0);
   g_scAlerts = InpScalpAlerts;
   if(MQLInfoInteger(MQL_TESTER)) return;          // Strategy Tester: inputs only
   // the last settings the app sent survive an EA restart
   if(GlobalVariableCheck("XAUGoldPro_SC_On"))      g_scOn = (GlobalVariableGet("XAUGoldPro_SC_On") > 0.5);
   if(GlobalVariableCheck("XAUGoldPro_SC_Tf"))      g_scTf = ScClampTf((int)GlobalVariableGet("XAUGoldPro_SC_Tf"));
   if(GlobalVariableCheck("XAUGoldPro_SC_Mode"))    g_scMode = (GlobalVariableGet("XAUGoldPro_SC_Mode") > 0.5 ? 1 : 0);
   if(GlobalVariableCheck("XAUGoldPro_SC_Lot"))     g_scLot = ScClampD(GlobalVariableGet("XAUGoldPro_SC_Lot"), 0.0, 100.0);
   if(GlobalVariableCheck("XAUGoldPro_SC_MaxPos"))  g_scMaxPos = ScClampI((int)GlobalVariableGet("XAUGoldPro_SC_MaxPos"), 1, 4);
   if(GlobalVariableCheck("XAUGoldPro_SC_EntryR"))  g_scEntryR = ScClampD(GlobalVariableGet("XAUGoldPro_SC_EntryR"), 0.0, 1.0);
   if(GlobalVariableCheck("XAUGoldPro_SC_StopR"))   g_scStopR = ScClampD(GlobalVariableGet("XAUGoldPro_SC_StopR"), 0.01, 2.0);
   if(GlobalVariableCheck("XAUGoldPro_SC_TrailR"))  g_scTrailR = ScClampD(GlobalVariableGet("XAUGoldPro_SC_TrailR"), 0.01, 2.0);
   if(GlobalVariableCheck("XAUGoldPro_SC_MinStop")) g_scMinStop = ScClampD(GlobalVariableGet("XAUGoldPro_SC_MinStop"), 0.2, 50.0);
   if(GlobalVariableCheck("XAUGoldPro_SC_MaxSpread")) g_scMaxSpread = ScClampD(GlobalVariableGet("XAUGoldPro_SC_MaxSpread"), 0.0, 10.0);
   if(GlobalVariableCheck("XAUGoldPro_SC_HoldMin")) g_scHoldMin = ScClampI((int)GlobalVariableGet("XAUGoldPro_SC_HoldMin"), 0, 1440);
   if(GlobalVariableCheck("XAUGoldPro_SC_News"))    g_scNews = (GlobalVariableGet("XAUGoldPro_SC_News") > 0.5);
   if(GlobalVariableCheck("XAUGoldPro_SC_Gate"))    g_scGate = (GlobalVariableGet("XAUGoldPro_SC_Gate") > 0.5);
   if(GlobalVariableCheck("XAUGoldPro_SC_GateN"))   g_scGateN = ScClampI((int)GlobalVariableGet("XAUGoldPro_SC_GateN"), 20, 300);
   if(GlobalVariableCheck("XAUGoldPro_SC_GatePF"))  g_scGatePF = ScClampD(GlobalVariableGet("XAUGoldPro_SC_GatePF"), 0.5, 10.0);
   if(GlobalVariableCheck("XAUGoldPro_SC_Alerts"))  g_scAlerts = (GlobalVariableGet("XAUGoldPro_SC_Alerts") > 0.5);
}

// AI_CONFIG sc* fields (unsigned like lb* / st*). Called after the AI_CONFIG signature + age checks. Absent = keep.
void ScApplyConfigFromJson(string json)
{
   if(StringFind(json, "\"scOn\":") < 0) return;   // older app: keep the current settings
   string before = ScConfigText();
   bool b = false;
   if(LbJsonBool(json, "scOn", b)) g_scOn = b;
   if(StringFind(json, "\"scTf\":") >= 0)        g_scTf = ScClampTf((int)ExtractJsonDouble(json, "scTf"));
   if(StringFind(json, "\"scMode\":") >= 0)      g_scMode = ((int)ExtractJsonDouble(json, "scMode") == 1 ? 1 : 0);
   if(StringFind(json, "\"scLot\":") >= 0)       g_scLot = ScClampD(ExtractJsonDouble(json, "scLot"), 0.0, 100.0);
   if(StringFind(json, "\"scMaxPos\":") >= 0)    g_scMaxPos = ScClampI((int)ExtractJsonDouble(json, "scMaxPos"), 1, 4);
   if(StringFind(json, "\"scEntryR\":") >= 0)    g_scEntryR = ScClampD(ExtractJsonDouble(json, "scEntryR"), 0.0, 1.0);
   if(StringFind(json, "\"scStopR\":") >= 0)     g_scStopR = ScClampD(ExtractJsonDouble(json, "scStopR"), 0.01, 2.0);
   if(StringFind(json, "\"scTrailR\":") >= 0)    g_scTrailR = ScClampD(ExtractJsonDouble(json, "scTrailR"), 0.01, 2.0);
   if(StringFind(json, "\"scMinStop\":") >= 0)   g_scMinStop = ScClampD(ExtractJsonDouble(json, "scMinStop"), 0.2, 50.0);
   if(StringFind(json, "\"scMaxSpread\":") >= 0) g_scMaxSpread = ScClampD(ExtractJsonDouble(json, "scMaxSpread"), 0.0, 10.0);
   if(StringFind(json, "\"scHoldMin\":") >= 0)   g_scHoldMin = ScClampI((int)ExtractJsonDouble(json, "scHoldMin"), 0, 1440);
   if(LbJsonBool(json, "scNews", b)) g_scNews = b;
   if(LbJsonBool(json, "scGate", b)) g_scGate = b;
   if(StringFind(json, "\"scGateN\":") >= 0)     g_scGateN = ScClampI((int)ExtractJsonDouble(json, "scGateN"), 20, 300);
   if(StringFind(json, "\"scGatePF\":") >= 0)    g_scGatePF = ScClampD(ExtractJsonDouble(json, "scGatePF"), 0.5, 10.0);
   if(LbJsonBool(json, "scAlerts", b)) g_scAlerts = b;
   ScPersist();
   string after = ScConfigText();
   if(after != before) { Print("LEVEL SCALPER settings from the app: ", after); g_scLevelsMs = 0; }
}

string ScSymbol()
{
   if(MQLInfoInteger(MQL_TESTER)) return _Symbol;   // Strategy Tester: the tested symbol
   return GoldTradeSymbol();
}

// Nearest unbroken confirmed swing high above `ask` (buyLv) and swing low below `bid` (sellLv) of one timeframe (fractal: 2 bars
// each side, closed bars only; "unbroken" = no later bar, the forming one included, traded beyond it), and R = the average range of
// the last 24 closed bars (20 on Daily). Returns false when there is not enough history.
bool ScLevelsOne(string sym, int tfMin, double bid, double ask, double &buyLv, double &sellLv, double &R)
{
   buyLv = 0; sellLv = 0; R = 0;
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(sym, ScTfEnum(tfMin), 0, 300, r);    // r[n-1] = the forming bar
   if(n < 40) return false;
   int k = 2;
   int last = n - 2;                                        // last closed bar
   int navg = (tfMin == 1440 ? 20 : 24);
   double sum = 0;
   for(int i = last - navg + 1; i <= last; i++) sum += r[i].high - r[i].low;
   R = sum / navg;
   double sufH[], sufL[];
   ArrayResize(sufH, n + 1); ArrayResize(sufL, n + 1);
   sufH[n] = -DBL_MAX; sufL[n] = DBL_MAX;
   for(int i = n - 1; i >= 0; i--)
   {
      sufH[i] = MathMax(sufH[i + 1], r[i].high);
      sufL[i] = MathMin(sufL[i + 1], r[i].low);
   }
   for(int j = k; j + k <= last; j++)
   {
      bool isH = true, isL = true;
      for(int t = j - k; t <= j + k; t++)
      {
         if(r[t].high > r[j].high) isH = false;
         if(r[t].low < r[j].low) isL = false;
      }
      if(isH && sufH[j + 1] < r[j].high && r[j].high > ask)
      {
         if(buyLv == 0 || r[j].high < buyLv) buyLv = r[j].high;
      }
      if(isL && sufL[j + 1] > r[j].low && r[j].low < bid)
      {
         if(sellLv == 0 || r[j].low > sellLv) sellLv = r[j].low;
      }
   }
   return (R > 0);
}

bool ScLevels(string sym, double bid, double ask, double &buyLv, double &sellLv, double &R)
{
   if(g_scTf != 0) return ScLevelsOne(sym, g_scTf, bid, ask, buyLv, sellLv, R);
   int tfs[3] = {15, 60, 240};
   buyLv = 0; sellLv = 0; R = 0;
   bool any = false;
   for(int i = 0; i < 3; i++)
   {
      double b, s, r;
      if(!ScLevelsOne(sym, tfs[i], bid, ask, b, s, r)) continue;
      any = true;
      if(b > 0 && (buyLv == 0 || b < buyLv)) buyLv = b;
      if(s > 0 && (sellLv == 0 || s > sellLv)) sellLv = s;
      if(tfs[i] == 60) R = r;
   }
   return (any && R > 0);
}

// ---- paper trades (self-check) ----
void ScPaperRecord(double pnl)
{
   int n = ArraySize(g_pvPnl);
   if(n >= 300)
   {
      for(int i = 1; i < n; i++) g_pvPnl[i - 1] = g_pvPnl[i];
      g_pvPnl[n - 1] = pnl;
   }
   else
   {
      ArrayResize(g_pvPnl, n + 1);
      g_pvPnl[n] = pnl;
   }
   int h = FileOpen("XAUGoldPro_scalp_paper.txt", FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(h != INVALID_HANDLE)
   {
      for(int i = 0; i < ArraySize(g_pvPnl); i++) FileWriteString(h, DoubleToString(g_pvPnl[i], 2) + "\n");
      FileClose(h);
   }
}

void ScPaperLoad()
{
   ArrayResize(g_pvPnl, 0);
   if(MQLInfoInteger(MQL_TESTER)) return;           // a tester run starts fresh
   int h = FileOpen("XAUGoldPro_scalp_paper.txt", FILE_READ | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE) return;
   while(!FileIsEnding(h))
   {
      string line = FileReadString(h);
      StringTrimLeft(line);
      StringTrimRight(line);
      if(line == "") continue;
      int n = ArraySize(g_pvPnl);
      if(n >= 300) break;
      ArrayResize(g_pvPnl, n + 1);
      g_pvPnl[n] = StringToDouble(line);
   }
   FileClose(h);
   Print("LEVEL SCALPER: ", ArraySize(g_pvPnl), " paper trades loaded");
}

// PF of the last N paper trades (-1 = fewer than N yet)
double ScPaperPF(int N, int &have)
{
   int n = ArraySize(g_pvPnl);
   have = n;
   if(n < N) return -1;
   double g = 0, l = 0;
   for(int i = n - N; i < n; i++) { if(g_pvPnl[i] > 0) g += g_pvPnl[i]; else l -= g_pvPnl[i]; }
   if(l <= 0) return (g > 0 ? 99.0 : 0.0);
   return g / l;
}

bool ScGateOK(string &why)
{
   why = "";
   if(!g_scGate) return true;
   int have = 0;
   double pf = ScPaperPF(g_scGateN, have);
   if(pf < 0) { why = "self-check: " + IntegerToString(have) + "/" + IntegerToString(g_scGateN) + " paper trades so far"; return false; }
   if(pf < g_scGatePF) { why = "self-check: paper PF " + DoubleToString(pf, 2) + " < " + DoubleToString(g_scGatePF, 2); return false; }
   return true;
}

// One paper step on the live bid / ask with the same pending prices as the real orders (0 = no order on that side).
void ScPaperStep(double bid, double ask, double buyPx, double sellPx, double stopDist, double trail)
{
   datetime now = TimeCurrent();
   if(g_pvPos == 0)
   {
      bool lim = (g_scMode == 1);                  // v3.51: limit orders fill when price comes TO them
      if(buyPx > 0 && (lim ? ask <= buyPx : ask >= buyPx))
      {
         g_pvPos = 1; g_pvEntry = ask; g_pvStop = ask - stopDist; g_pvBest = bid; g_pvTrail = trail; g_pvOpen = now;
      }
      else if(sellPx > 0 && (lim ? bid >= sellPx : bid <= sellPx))
      {
         g_pvPos = -1; g_pvEntry = bid; g_pvStop = bid + stopDist; g_pvBest = ask; g_pvTrail = trail; g_pvOpen = now;
      }
      return;
   }
   bool hold = (g_scHoldMin > 0 && now - g_pvOpen >= g_scHoldMin * 60);
   if(g_pvPos > 0)
   {
      if(bid > g_pvBest) g_pvBest = bid;
      if(g_pvBest - g_pvTrail > g_pvStop) g_pvStop = g_pvBest - g_pvTrail;
      if(bid <= g_pvStop || hold) { ScPaperRecord(bid - g_pvEntry); g_pvPos = 0; }
   }
   else
   {
      if(ask < g_pvBest) g_pvBest = ask;
      if(g_pvBest + g_pvTrail < g_pvStop) g_pvStop = g_pvBest + g_pvTrail;
      if(ask >= g_pvStop || hold) { ScPaperRecord(g_pvEntry - ask); g_pvPos = 0; }
   }
}

// ---- real orders ----
bool ScIsOurPending(ENUM_ORDER_TYPE want, ulong &ticket, double &price)
{
   ticket = 0; price = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(!OrderLooksLikeTag("P")) continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != want) continue;
      ticket = t; price = OrderGetDouble(ORDER_PRICE_OPEN);
      return true;
   }
   return false;
}

void ScDeletePending(ENUM_ORDER_TYPE want, string why)
{
   ulong t; double px;
   while(ScIsOurPending(want, t, px))
   {
      if(!trade.OrderDelete(t)) { Print("LEVEL SCALPER: could not delete pending #", t, " (", why, "), retcode ", trade.ResultRetcode()); return; }
      Print("LEVEL SCALPER: pending #", t, " removed (", why, ")");
   }
}

int ScCountPositions()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionLooksLikeTag("P")) n++;
   }
   return n;
}

// Places / moves / removes one side's stop order. side +1 = buy-stop, -1 = sell-stop; px = 0 means "no order on this side".
void ScSyncSide(string sym, int side, double px, double stopDist, double lot, bool allowNew, string blockWhy)
{
   bool lim = (g_scMode == 1);                      // v3.51: limit orders (fade) instead of stop orders (breakout)
   ENUM_ORDER_TYPE ot = lim ? (side > 0 ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_SELL_LIMIT)
                            : (side > 0 ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP);
   ulong t; double cur;
   bool have = ScIsOurPending(ot, t, cur);
   if(px <= 0 || !allowNew)
   {
      if(have) ScDeletePending(ot, (px <= 0 ? "no unbroken level" : blockWhy));
      return;
   }
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   double tick = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0) tick = point;
   double bid = SymbolInfoDouble(sym, SYMBOL_BID), ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   double minDist = MathMax((double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL), (double)SymbolInfoInteger(sym, SYMBOL_TRADE_FREEZE_LEVEL)) * point + 2 * tick;
   px = NormalizePriceToTick(px, tick, digits);
   bool tooClose = lim ? ((side > 0 && px > ask - minDist) || (side < 0 && px < bid + minDist))
                       : ((side > 0 && px < ask + minDist) || (side < 0 && px > bid - minDist));
   if(tooClose) { if(have) ScDeletePending(ot, "level too close to the market"); return; }
   double sl = NormalizePriceToTick(side > 0 ? px - stopDist : px + stopDist, tick, digits);
   if(have)
   {
      if(MathAbs(cur - px) < MathMax(0.10, 5 * tick)) return;                 // close enough
      if(TimeCurrent() - g_scLastModify < InpScalpModifySec) return;
      if(trade.OrderModify(t, px, sl, 0, ORDER_TIME_GTC, 0)) g_scLastModify = TimeCurrent();
      return;
   }
   // combined same-direction cap (all tags, app + EA)
   int cap = SameDirCap();
   if(cap > 0 && CountOurGoldSameDir(side > 0) >= cap) return;
   string cmt = OrderCommentForTag("P");
   bool ok = lim ? ((side > 0) ? trade.BuyLimit(lot, px, sym, sl, 0, ORDER_TIME_GTC, 0, cmt)
                               : trade.SellLimit(lot, px, sym, sl, 0, ORDER_TIME_GTC, 0, cmt))
                 : ((side > 0) ? trade.BuyStop(lot, px, sym, sl, 0, ORDER_TIME_GTC, 0, cmt)
                               : trade.SellStop(lot, px, sym, sl, 0, ORDER_TIME_GTC, 0, cmt));
   if(ok)
   {
      ulong ord = trade.ResultOrder();
      RememberPosTag(ord, "P");
      g_scLastModify = TimeCurrent();
      Print("LEVEL SCALPER: ", (side > 0 ? (lim ? "BUY LIMIT" : "BUY STOP") : (lim ? "SELL LIMIT" : "SELL STOP")), " #", ord, " ", DoubleToString(lot, 2), " @ ", DoubleToString(px, digits),
            " SL ", DoubleToString(sl, digits), " (level ", DoubleToString((side > 0) != lim ? g_scBuyLv : g_scSellLv, digits), ", R $", DoubleToString(g_scR, 2), ")");
   }
   else Print("LEVEL SCALPER: stop order refused, retcode ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
}

// Trailing stop + max hold for every open scalper position; fill / close alerts.
void ScManagePositions(string sym, double trail)
{
   ulong now[];
   ArrayResize(now, 0);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(!PositionLooksLikeTag("P")) continue;
      string psym = PositionGetString(POSITION_SYMBOL);
      int n = ArraySize(now); ArrayResize(now, n + 1); now[n] = t;
      int side = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      double open = PositionGetDouble(POSITION_PRICE_OPEN), curSL = PositionGetDouble(POSITION_SL), curTP = PositionGetDouble(POSITION_TP);
      double vol = PositionGetDouble(POSITION_VOLUME);
      datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
      int digits = (int)SymbolInfoInteger(psym, SYMBOL_DIGITS);
      // first time seen = just filled
      bool known = false;
      for(int k = 0; k < ArraySize(g_scKnown); k++) if(g_scKnown[k] == t) { known = true; break; }
      if(!known)
      {
         Print("LEVEL SCALPER FILL: #", t, " ", (side > 0 ? "BUY" : "SELL"), " ", DoubleToString(vol, 2), " ", psym, " @ ", DoubleToString(open, digits), " SL ", DoubleToString(curSL, digits));
         if(g_scAlerts && !MQLInfoInteger(MQL_TESTER))
            SendSignalToApp(psym, (side > 0 ? "BUY" : "SELL"), vol, open, curSL, 0, "Level Scalper", "P", ScTfName(g_scTf),
                            (g_scMode == 1 ? "limit order (fade) at an unbroken " : "stop order (breakout) before an unbroken ") + ScTfName(g_scTf) + " level, trailing $" + DoubleToString(trail, 2), true);
      }
      if(g_scHoldMin > 0 && TimeCurrent() - opened >= g_scHoldMin * 60)
      {
         if(trade.PositionClose(t)) Print("LEVEL SCALPER: #", t, " closed after ", g_scHoldMin, " min (max hold)");
         continue;
      }
      double bid = SymbolInfoDouble(psym, SYMBOL_BID), ask = SymbolInfoDouble(psym, SYMBOL_ASK);
      if(bid <= 0 || ask <= 0) continue;
      double point = SymbolInfoDouble(psym, SYMBOL_POINT), tick = SymbolInfoDouble(psym, SYMBOL_TRADE_TICK_SIZE);
      if(tick <= 0) tick = point;
      double stopsLvl = (double)SymbolInfoInteger(psym, SYMBOL_TRADE_STOPS_LEVEL) * point;
      double step = MathMax(0.10, 0.1 * trail);                               // move only by meaningful steps (fewer server requests)
      if(side > 0)
      {
         double ns = NormalizePriceToTick(bid - trail, tick, digits);
         if(ns > curSL + step && ns <= bid - stopsLvl)
            trade.PositionModify(t, ns, curTP);
      }
      else
      {
         double ns = NormalizePriceToTick(ask + trail, tick, digits);
         if((curSL == 0 || ns < curSL - step) && ns >= ask + stopsLvl)
            trade.PositionModify(t, ns, curTP);
      }
   }
   // closed since the last tick
   for(int k = 0; k < ArraySize(g_scKnown); k++)
   {
      bool still = false;
      for(int j = 0; j < ArraySize(now); j++) if(now[j] == g_scKnown[k]) { still = true; break; }
      if(still) continue;
      double profit = 0;
      if(HistorySelectByPosition(g_scKnown[k]))
         for(int d = 0; d < HistoryDealsTotal(); d++)
         {
            ulong dt = HistoryDealGetTicket(d);
            profit += HistoryDealGetDouble(dt, DEAL_PROFIT) + HistoryDealGetDouble(dt, DEAL_SWAP) + HistoryDealGetDouble(dt, DEAL_COMMISSION);
         }
      Print("LEVEL SCALPER CLOSED: #", g_scKnown[k], " P/L ", DoubleToString(profit, 2), " ", AccountInfoString(ACCOUNT_CURRENCY));
      if(g_scAlerts && !MQLInfoInteger(MQL_TESTER)) SendAckToApp("CLOSED", "Level Scalper #" + IntegerToString((long)g_scKnown[k]) + " closed, P/L " + DoubleToString(profit, 2) + " " + AccountInfoString(ACCOUNT_CURRENCY));
   }
   ArrayResize(g_scKnown, ArraySize(now));
   for(int j = 0; j < ArraySize(now); j++) g_scKnown[j] = now[j];
}

void ScalpTick()
{
   ulong ms = GetTickCount64();
   if(ms - g_scLastMs < 240) return;
   g_scLastMs = ms;
   string sym = ScSymbol();
   if(sym == "" || !SymbolIsGold(sym)) return;
   double bid = SymbolInfoDouble(sym, SYMBOL_BID), ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   if(bid <= 0 || ask <= 0) return;
   // levels every 2 s (cheap) or right after a settings change
   if(g_scLevelsMs == 0 || ms - g_scLevelsMs >= 2000)
   {
      double b, s, r;
      if(ScLevels(sym, bid, ask, b, s, r)) { g_scBuyLv = b; g_scSellLv = s; g_scR = r; }
      else { g_scBuyLv = 0; g_scSellLv = 0; g_scR = 0; }
      g_scLevelsMs = ms;
   }
   double R = g_scR;
   double stopDist = MathMax(g_scStopR * R, g_scMinStop);
   double trail = MathMax(g_scTrailR * R, g_scMinStop);
   // positions are always managed (trail / max hold), even when the scalper is switched OFF
   ScManagePositions(sym, trail);
   if(!g_scOn)
   {
      ScDeletePending(ORDER_TYPE_BUY_STOP, "scalper OFF");
      ScDeletePending(ORDER_TYPE_SELL_STOP, "scalper OFF");
      ScDeletePending(ORDER_TYPE_BUY_LIMIT, "scalper OFF");
      ScDeletePending(ORDER_TYPE_SELL_LIMIT, "scalper OFF");
      g_pvPos = 0;
      return;
   }
   // v3.51: remove the other order type after a mode switch
   if(g_scMode == 1) { ScDeletePending(ORDER_TYPE_BUY_STOP, "mode LIMIT"); ScDeletePending(ORDER_TYPE_SELL_STOP, "mode LIMIT"); }
   else              { ScDeletePending(ORDER_TYPE_BUY_LIMIT, "mode STOP"); ScDeletePending(ORDER_TYPE_SELL_LIMIT, "mode STOP"); }
   double buyPx = 0, sellPx = 0;
   if(R > 0)
   {
      if(g_scMode == 1)
      {  // LIMIT (fade): buy a little ABOVE the nearest unbroken low, sell a little BELOW the nearest unbroken high
         buyPx  = (g_scSellLv > 0) ? g_scSellLv + g_scEntryR * R : 0;
         sellPx = (g_scBuyLv > 0)  ? g_scBuyLv - g_scEntryR * R : 0;
      }
      else
      {  // STOP (breakout): buy-stop a little below the nearest unbroken high, sell-stop a little above the nearest unbroken low
         buyPx  = (g_scBuyLv > 0)  ? g_scBuyLv - g_scEntryR * R : 0;
         sellPx = (g_scSellLv > 0) ? g_scSellLv + g_scEntryR * R : 0;
      }
   }
   double spread = ask - bid;
   string why = "";
   bool allow = true;
   if(!g_goldTradingEnabled) { allow = false; why = "gold trading OFF"; }
   else if(g_afOnly) { allow = false; why = "AMD + iFVG only"; }
   else if(g_scMaxSpread > 0 && spread > g_scMaxSpread) { allow = false; why = "spread $" + DoubleToString(spread, 2); }
   else if(AiGoldPauseNow()) { allow = false; why = "gold daily pause"; }
   else if(g_scNews && PairsInNewsBlackout()) { allow = false; why = "news window"; }
   else { string hw = ""; if(!HrAllowed("P", hw)) { allow = false; why = hw; } }     // v3.53 trading hours (no pending orders outside them)
   // paper trades run on the same orders whenever the market conditions allow an order (independent of the self-check)
   if(allow) ScPaperStep(bid, ask, buyPx, sellPx, stopDist, trail);
   string gWhy = "";
   if(allow && !ScGateOK(gWhy)) { allow = false; why = gWhy; }
   if(allow && ScCountPositions() >= g_scMaxPos) { allow = false; why = "max positions"; }
   double lot = (g_scLot > 0 ? g_scLot : (g_aiLot > 0 ? g_aiLot : InpDefaultLot));
   if(InpMaxLot > 0 && lot > InpMaxLot) lot = InpMaxLot;
   lot = ClampLotForSymbol(sym, lot);
   ScSyncSide(sym, 1, buyPx, stopDist, lot, allow, why);
   ScSyncSide(sym, -1, sellPx, stopDist, lot, allow, why);
}

//+------------------------------------------------------------------+
//| v3.53 TRADING HOURS per method (app 4.4.0)                        |
//| The app sends "tradeHours":"<tag>:<startMin>-<endMin>:<close>|..." |
//| in AI_CONFIG (Dubai time, minutes after midnight; only methods     |
//| that are not "All day"). Every order of that tag outside its hours |
//| is refused here (app methods, EA Watcher A, Gold R, Level Bounce), |
//| the Level Scalper (P) keeps no pending orders outside its hours,   |
//| and with <close> = 1 the EA closes that tag's positions and pending|
//| orders once the time is outside the window (e.g. at 11:00).        |
//| Dubai = UTC+4 all year (no daylight saving), from TimeGMT().       |
//+------------------------------------------------------------------+
string   g_hrTag[];
int      g_hrStart[];
int      g_hrEnd[];
bool     g_hrClose[];
int      g_hrN = 0;
string   g_hrRaw = "";
datetime g_hrLastClose[];
ulong    g_hrLastTickMs = 0;
string   HR_FILE = "XAUGoldPro_hours.txt";

int HrDubaiMinutes()
{
   long t = (long)TimeGMT() + 4 * 3600;
   return (int)((t % 86400) / 60);
}

bool HrInWindow(int m, int s, int e)
{
   if(s == e) return true;                       // 24 h
   if(s < e) return (m >= s && m < e);
   return (m >= s || m < e);                     // over midnight, e.g. 22:00-02:00
}

string HrFmt(int m) { return StringFormat("%02d:%02d", m / 60, m % 60); }

int HrIndex(string tag)
{
   for(int i = 0; i < g_hrN; i++) if(g_hrTag[i] == tag) return i;
   return -1;
}

// true = this tag may open a trade now. why = readable reason when false.
bool HrAllowed(string tag, string &why)
{
   why = "";
   int i = HrIndex(tag);
   if(i < 0) return true;
   int m = HrDubaiMinutes();
   if(HrInWindow(m, g_hrStart[i], g_hrEnd[i])) return true;
   why = "outside its trading hours " + HrFmt(g_hrStart[i]) + "-" + HrFmt(g_hrEnd[i]) + " Dubai (now " + HrFmt(m) + ")";
   return false;
}

void HrParse(string raw, bool save)
{
   g_hrN = 0;
   ArrayResize(g_hrTag, 0); ArrayResize(g_hrStart, 0); ArrayResize(g_hrEnd, 0); ArrayResize(g_hrClose, 0); ArrayResize(g_hrLastClose, 0);
   string parts[];
   int k = StringSplit(raw, '|', parts);
   for(int j = 0; j < k; j++)
   {
      string f[];
      if(StringSplit(parts[j], ':', f) < 2) continue;
      string tag = CleanTag(f[0]);
      if(tag == "") continue;
      string se[];
      if(StringSplit(f[1], '-', se) != 2) continue;
      int s = (int)StringToInteger(se[0]), e = (int)StringToInteger(se[1]);
      if(s < 0 || s > 1439 || e < 0 || e > 1440) continue;
      if(e == 1440) e = 0;
      int n = g_hrN + 1;
      ArrayResize(g_hrTag, n); ArrayResize(g_hrStart, n); ArrayResize(g_hrEnd, n); ArrayResize(g_hrClose, n); ArrayResize(g_hrLastClose, n);
      g_hrTag[g_hrN] = tag; g_hrStart[g_hrN] = s; g_hrEnd[g_hrN] = e;
      g_hrClose[g_hrN] = (ArraySize(f) >= 3 && f[2] == "1");
      g_hrLastClose[g_hrN] = 0;
      g_hrN = n;
   }
   if(raw != g_hrRaw)
   {
      string txt = "";
      for(int i = 0; i < g_hrN; i++)
         txt += (txt == "" ? "" : ", ") + g_hrTag[i] + " " + HrFmt(g_hrStart[i]) + "-" + HrFmt(g_hrEnd[i]) + (g_hrClose[i] ? " (close at end)" : "");
      Print("TRADING HOURS (Dubai): ", (g_hrN == 0 ? "all methods all day" : txt));
   }
   g_hrRaw = raw;
   if(save)
   {
      int fh = FileOpen(HR_FILE, FILE_WRITE | FILE_TXT | FILE_ANSI);
      if(fh != INVALID_HANDLE) { FileWriteString(fh, raw); FileClose(fh); }
   }
}

void HrLoad()
{
   if(!FileIsExist(HR_FILE)) return;
   int fh = FileOpen(HR_FILE, FILE_READ | FILE_TXT | FILE_ANSI);
   if(fh == INVALID_HANDLE) return;
   string raw = FileReadString(fh);
   FileClose(fh);
   HrParse(raw, false);
}

void HrApplyConfigFromJson(string json)
{
   if(StringFind(json, "\"tradeHours\":") < 0) return;     // older app: keep the current hours
   HrParse(ExtractJsonString(json, "tradeHours"), true);
}

// Close the positions and delete the pending orders of every tag whose window has ended and that has "close at end" ON.
void HrCloseTick()
{
   if(g_hrN == 0) return;
   ulong nowMs = GetTickCount64();
   if(nowMs - g_hrLastTickMs < 2000) return;
   g_hrLastTickMs = nowMs;
   int m = HrDubaiMinutes();
   for(int i = 0; i < g_hrN; i++)
   {
      if(!g_hrClose[i] || HrInWindow(m, g_hrStart[i], g_hrEnd[i])) continue;
      if(TimeGMT() - g_hrLastClose[i] < 15) continue;        // a failed close (market closed, requote) is retried every 15 s
      string tag = g_hrTag[i];
      bool tried = false;
      for(int j = PositionsTotal() - 1; j >= 0; j--)
      {
         ulong t = PositionGetTicket(j);
         if(t == 0 || !PositionLooksLikeTag(tag)) continue;
         tried = true;
         string sym = PositionGetString(POSITION_SYMBOL);
         double pnl = PositionGetDouble(POSITION_PROFIT);
         if(trade.PositionClose(t))
            Print("TRADING HOURS: closed ", tag, " position #", t, " ", sym, " at the end of its hours ", HrFmt(g_hrEnd[i]), " Dubai (P/L ", DoubleToString(pnl, 2), ")");
         else
            Print("TRADING HOURS: close of ", tag, " position #", t, " failed: ", trade.ResultRetcodeDescription());
      }
      for(int j = OrdersTotal() - 1; j >= 0; j--)
      {
         ulong t = OrderGetTicket(j);
         if(t == 0 || !OrderLooksLikeTag(tag)) continue;
         tried = true;
         if(trade.OrderDelete(t)) Print("TRADING HOURS: deleted ", tag, " pending order #", t, " at the end of its hours");
      }
      if(tried) g_hrLastClose[i] = TimeGMT();
   }
}


//+------------------------------------------------------------------+
//| v3.54 TRADE HISTORY EXPORT (app: Trade history card)              |
//| TRADEHIST {"from": UTC s, 0 = all}: the EA reads MT5's deal       |
//| history and sends every closed position (this EA's magic + manual |
//| gold trades) in TRADEHIST messages of ~20 trades. Read-only.      |
//| Row: posId,tag,symbol,side,lot,openUtc,openPx,closeUtc,closePx,   |
//|      sl0,tp0,slEnd,tpEnd,profit,swap,commission,reason,magic,     |
//|      maxProfitUsdPx,maxDrawUsdPx   (rows separated by ";")        |
//| maxProfit / maxDraw = best / worst price move in $ while open,    |
//| recorded from v3.54 on (older trades: empty).                     |
//+------------------------------------------------------------------+
long     g_thFrom = -1;             // queued request start (UTC s); -1 = nothing queued
int      g_thIdx = 0;               // next row of the current request
int      g_thReq = 0, g_thSeq = 0;
datetime g_thLastSent = 0;
int      g_thDay = -1, g_thCount = 0;
ulong    g_thTrackMs = 0;
#define  TH_EXC_FILE "XAUGoldPro_excursions.csv"

void ThHandleRequest(string json)
{
   if(!InpTradeHistSend) return;
   long from = (long)ExtractJsonDouble(json, "from");
   if(from < 0) from = 0;
   g_thFrom = from; g_thIdx = 0; g_thReq++; g_thSeq = 0;
   Print("TRADEHIST: the app asked for closed trades", (from > 0 ? " from " + TimeToString((datetime)from, TIME_DATE | TIME_MINUTES) + " UTC" : " (all history)"));
}

// best / worst move of every open position of this EA (or manual gold), kept in global variables while open,
// written to TH_EXC_FILE once the position is gone so the export can add them
void ThTrackTick()
{
   ulong nowMs = GetTickCount64();
   if(nowMs - g_thTrackMs < 500) return;
   g_thTrackMs = nowMs;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      ulong mg = (ulong)PositionGetInteger(POSITION_MAGIC);
      string sym = PositionGetString(POSITION_SYMBOL);
      if(mg != InpMagicNumber && !(mg == 0 && SymbolIsGold(sym))) continue;
      bool buy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double op = PositionGetDouble(POSITION_PRICE_OPEN);
      double px = buy ? SymbolInfoDouble(sym, SYMBOL_BID) : SymbolInfoDouble(sym, SYMBOL_ASK);
      if(op <= 0 || px <= 0) continue;
      double mv = buy ? px - op : op - px;
      string kU = "XAUGoldPro_MFE_" + IntegerToString((long)tk), kD = "XAUGoldPro_MAE_" + IntegerToString((long)tk);
      double u = GlobalVariableCheck(kU) ? GlobalVariableGet(kU) : 0.0;
      double d = GlobalVariableCheck(kD) ? GlobalVariableGet(kD) : 0.0;
      if(!GlobalVariableCheck(kU) || mv > u) GlobalVariableSet(kU, MathMax(mv, u));
      if(!GlobalVariableCheck(kD) || -mv > d) GlobalVariableSet(kD, MathMax(-mv, d));
   }
   // closed positions: move their numbers to the file (checked every 10 s)
   static ulong lastFlush = 0;
   if(nowMs - lastFlush < 10000) return;
   lastFlush = nowMs;
   int n = GlobalVariablesTotal();
   string done[]; int nd = 0;
   for(int i = 0; i < n; i++)
   {
      string name = GlobalVariableName(i);
      if(StringFind(name, "XAUGoldPro_MFE_") != 0) continue;
      ulong tk = (ulong)StringToInteger(StringSubstr(name, 15));
      if(tk == 0 || PositionSelectByTicket(tk)) continue;
      ArrayResize(done, nd + 1); done[nd++] = IntegerToString((long)tk);
   }
   if(nd == 0) return;
   int fh = FileOpen(TH_EXC_FILE, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   FileSeek(fh, 0, SEEK_END);
   for(int k = 0; k < nd; k++)
   {
      string kU = "XAUGoldPro_MFE_" + done[k], kD = "XAUGoldPro_MAE_" + done[k];
      FileWriteString(fh, done[k] + "," + DoubleToString(GlobalVariableGet(kU), 2) + "," + DoubleToString(GlobalVariableGet(kD), 2) + "\n");
      GlobalVariableDel(kU); GlobalVariableDel(kD);
   }
   FileClose(fh);
}

void ThLoadExcursions(long &ids[], double &up[], double &dn[])
{
   ArrayResize(ids, 0); ArrayResize(up, 0); ArrayResize(dn, 0);
   int fh = FileOpen(TH_EXC_FILE, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   int n = 0;
   while(!FileIsEnding(fh))
   {
      string ln = FileReadString(fh);
      string f[];
      if(StringSplit(ln, ',', f) < 3) continue;
      ArrayResize(ids, n + 1); ArrayResize(up, n + 1); ArrayResize(dn, n + 1);
      ids[n] = StringToInteger(f[0]); up[n] = StringToDouble(f[1]); dn[n] = StringToDouble(f[2]); n++;
   }
   FileClose(fh);
}

string ThReason(long r)
{
   if(r == DEAL_REASON_SL) return "SL";
   if(r == DEAL_REASON_TP) return "TP";
   if(r == DEAL_REASON_SO) return "STOPOUT";
   if(r == DEAL_REASON_EXPERT) return "EA";
   if(r == DEAL_REASON_CLIENT || r == DEAL_REASON_MOBILE || r == DEAL_REASON_WEB) return "MANUAL";
   return "OTHER";
}

// One message per call at most.
void ThTick()
{
   if(!InpTradeHistSend || g_thFrom < 0) return;
   datetime now = TimeGMT();
   MqlDateTime dt; TimeToStruct(now, dt);
   if(dt.day_of_year != g_thDay) { g_thDay = dt.day_of_year; g_thCount = 0; }
   if(now < g_pubPauseTo) return;
   if(now - g_thLastSent < 3) return;
   if(g_thCount >= InpTradeHistDailyMax) { Print("TRADEHIST stopped: daily cap ", InpTradeHistDailyMax, " reached (InpTradeHistDailyMax). Ask again tomorrow or raise it."); g_thFrom = -1; return; }
   if(StreamSharesPollLimit() && g_tokens < 15.0) return;              // order polling first

   long fromSrv = (g_thFrom > 0 ? BtUtcToServer(g_thFrom) : 0);
   if(!HistorySelect((datetime)(fromSrv > 400 * 86400 ? fromSrv - 400 * 86400 : 0), TimeTradeServer() + 86400)) return;
   int total = HistoryDealsTotal();
   // entries first (position id -> entry deal)
   long inPos[]; ulong inDeal[]; int ni = 0;
   for(int i = 0; i < total; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      long e = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(e != DEAL_ENTRY_IN) continue;
      ArrayResize(inPos, ni + 1); ArrayResize(inDeal, ni + 1);
      inPos[ni] = HistoryDealGetInteger(d, DEAL_POSITION_ID); inDeal[ni] = d; ni++;
   }
   long exId[]; double exUp[], exDn[];
   ThLoadExcursions(exId, exUp, exDn);

   string rows = ""; int row = 0, put = 0; bool full = false;
   for(int i = 0; i < total; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      long e = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(e != DEAL_ENTRY_OUT && e != DEAL_ENTRY_OUT_BY && e != DEAL_ENTRY_INOUT) continue;
      string sym = HistoryDealGetString(d, DEAL_SYMBOL);
      ulong mg = (ulong)HistoryDealGetInteger(d, DEAL_MAGIC);
      if(mg != InpMagicNumber && !(mg == 0 && SymbolIsGold(sym))) continue;
      long closeUtc = BtServerToUtc((long)HistoryDealGetInteger(d, DEAL_TIME));
      if(closeUtc < g_thFrom) continue;
      if(row++ < g_thIdx) continue;                                   // already sent in this request
      long pos = HistoryDealGetInteger(d, DEAL_POSITION_ID);
      ulong din = 0;
      for(int k = 0; k < ni; k++) if(inPos[k] == pos) { din = inDeal[k]; break; }
      int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS); if(digits <= 0) digits = 2;
      // the closing deal is the opposite side of the position
      string side = (HistoryDealGetInteger(d, DEAL_TYPE) == DEAL_TYPE_SELL ? "BUY" : "SELL");
      string tag = "";
      long openUtc = 0; double openPx = 0, sl0 = 0, tp0 = 0;
      if(din > 0)
      {
         tag = TagFromComment(HistoryDealGetString(din, DEAL_COMMENT));
         if(tag == "")                                                 // v3.55: the broker may change the deal comment: try the order's
         {
            ulong ord = (ulong)HistoryDealGetInteger(din, DEAL_ORDER);
            if(ord > 0 && HistoryOrderSelect(ord)) tag = TagFromComment(HistoryOrderGetString(ord, ORDER_COMMENT));
         }
         if(tag == "") tag = RecallPosTag((ulong)pos);
         if(tag == "" && HistoryDealGetInteger(din, DEAL_MAGIC) == 0) tag = "MANUAL";
         openUtc = BtServerToUtc((long)HistoryDealGetInteger(din, DEAL_TIME));
         openPx = HistoryDealGetDouble(din, DEAL_PRICE);
         sl0 = HistoryDealGetDouble(din, DEAL_SL); tp0 = HistoryDealGetDouble(din, DEAL_TP);
      }
      else if(mg == 0) tag = "MANUAL";
      string up = "", dn = "";
      for(int k = ArraySize(exId) - 1; k >= 0; k--) if(exId[k] == pos) { up = DoubleToString(exUp[k], 2); dn = DoubleToString(exDn[k], 2); break; }
      string item = IntegerToString(pos) + "," + tag + "," + sym + "," + side + "," + DoubleToString(HistoryDealGetDouble(d, DEAL_VOLUME), 2) + "," +
                    IntegerToString(openUtc) + "," + DoubleToString(openPx, digits) + "," + IntegerToString(closeUtc) + "," +
                    DoubleToString(HistoryDealGetDouble(d, DEAL_PRICE), digits) + "," + DoubleToString(sl0, digits) + "," + DoubleToString(tp0, digits) + "," +
                    DoubleToString(HistoryDealGetDouble(d, DEAL_SL), digits) + "," + DoubleToString(HistoryDealGetDouble(d, DEAL_TP), digits) + "," +
                    DoubleToString(HistoryDealGetDouble(d, DEAL_PROFIT), 2) + "," + DoubleToString(HistoryDealGetDouble(d, DEAL_SWAP), 2) + "," +
                    DoubleToString(HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_FEE), 2) + "," +
                    ThReason(HistoryDealGetInteger(d, DEAL_REASON)) + "," + IntegerToString((long)mg) + "," + up + "," + dn;
      if(StringLen(rows) + StringLen(item) + 1 > 3400) { full = true; break; }
      rows += (put == 0 ? "" : ";") + item;
      put++;
   }
   bool last = !full;
   g_thSeq++;
   string js = "{\"source\":\"MT5\",\"type\":\"TRADEHIST\",\"req\":" + IntegerToString(g_thReq) + ",\"seq\":" + IntegerToString(g_thSeq) +
               ",\"from\":" + IntegerToString(g_thFrom) + ",\"n\":" + IntegerToString(put) + ",\"last\":" + (last ? "true" : "false") +
               ",\"cur\":\"" + AccountInfoString(ACCOUNT_CURRENCY) + "\",\"rows\":\"" + rows + "\"}";
   char post[], result[];
   string resHeaders;
   string headers = "Content-Type: application/json\r\nPriority: min\r\nFirebase: no\r\nTags: ledger\r\n";
   StringToCharArray(js, post, 0, StringLen(js), CP_UTF8);
   int res = PubPost(PUB_STATUS, "TRADEHIST", BtResUrl(), headers, 4000, post, result, resHeaders);
   g_thLastSent = now;
   if(res == 200)
   {
      g_thCount++;
      g_thIdx += put;
      if(last) { Print("TRADEHIST done: ", g_thIdx, " closed trades sent"); g_thFrom = -1; }
   }
   else if(res != -2) { Print("TRADEHIST publish failed (HTTP ", res, ")"); g_thSeq--; }
}


//+------------------------------------------------------------------+
//| v3.57 AMD + iFVG (tag F, 15M, runs in the EA 24/7)                |
//| SELL (BUY is the mirror):                                         |
//|  A  Accumulation: 16 closed 15M bars move sideways (range 0.8-3.5 |
//|     ATR) and build liquidity above the high / below the low.      |
//|  M  Manipulation: a bar sweeps above the range high (+0.1 ATR)    |
//|     = false breakout.                                             |
//|  D  Distribution: a later bar closes below the range middle and   |
//|     price makes no new high after the sweep.                      |
//|  iFVG: the bullish Fair Value Gap of the push into the sweep      |
//|     (low[k] > high[k-2]) is closed through (close < gap bottom)   |
//|     = invalidated, it now acts as resistance.                     |
//|  Entry: the FIRST retest - a closed bar reaches the gap bottom    |
//|     and closes bearish below it -> SELL at market.                |
//|  HTF: H1 EMA 50 < EMA 200 for sells (switch). SL above the sweep  |
//|     high + 0.1 ATR (skip if wider than Max SL), TP = RR x risk.   |
//|  No entry without every step; each sweep trades once.             |
//+------------------------------------------------------------------+
datetime g_afLastBar = 0;
long     g_afUsed[];                // manipulation bar times already traded
#define  AF_RANGE 16

void AfPersist()
{
   GlobalVariableSet("XAUGoldPro_AF_On", g_afOn ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_AF_RR", g_afRR);
   GlobalVariableSet("XAUGoldPro_AF_MaxSL", g_afMaxSL);
   GlobalVariableSet("XAUGoldPro_AF_Lot", g_afLot);
   GlobalVariableSet("XAUGoldPro_AF_Max", (double)g_afMaxPos);
   GlobalVariableSet("XAUGoldPro_AF_Htf", g_afHtf ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_AF_Only", g_afOnly ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_AF_TrendTf", (double)g_afTrendTf);
   GlobalVariableSet("XAUGoldPro_AF_Live", g_afLive ? 1.0 : 0.0);
}

string AfConfigText()
{
   return StringFormat("AMD+iFVG %s | TP %.1fR | Max SL $%.0f | lot %s | max %d | trend %s | only %s | live %s", (g_afOn ? "ON" : "OFF"), g_afRR, g_afMaxSL,
                       (g_afLot > 0 ? DoubleToString(g_afLot, 2) : "Connect lot"), g_afMaxPos, (!g_afHtf ? "OFF" : (g_afTrendTf == 2 ? "15M" : (g_afTrendTf == 3 ? "15M+1H" : "1H"))), (g_afOnly ? "ON" : "OFF"),
                       (g_afLive ? "allowed" : "demo only"));
}

void AfInitFromInputs()
{
   g_afOn = InpAfEnabled; g_afRR = InpAfRR; g_afMaxSL = InpAfMaxSL; g_afHtf = InpAfHtf;
   g_afOnly = InpAfOnly; g_afLive = InpAfAllowLive; g_afTrendTf = (InpAfTrendTf >= 1 && InpAfTrendTf <= 3 ? InpAfTrendTf : 1);
   if(GlobalVariableCheck("XAUGoldPro_AF_TrendTf")) g_afTrendTf = (int)GlobalVariableGet("XAUGoldPro_AF_TrendTf");
   if(GlobalVariableCheck("XAUGoldPro_AF_Only"))  g_afOnly = (GlobalVariableGet("XAUGoldPro_AF_Only") > 0.5);
   if(GlobalVariableCheck("XAUGoldPro_AF_Live"))  g_afLive = (GlobalVariableGet("XAUGoldPro_AF_Live") > 0.5);
   if(GlobalVariableCheck("XAUGoldPro_AF_On"))    g_afOn = (GlobalVariableGet("XAUGoldPro_AF_On") > 0.5);
   if(GlobalVariableCheck("XAUGoldPro_AF_RR"))    g_afRR = GlobalVariableGet("XAUGoldPro_AF_RR");
   if(GlobalVariableCheck("XAUGoldPro_AF_MaxSL")) g_afMaxSL = GlobalVariableGet("XAUGoldPro_AF_MaxSL");
   if(GlobalVariableCheck("XAUGoldPro_AF_Lot"))   g_afLot = GlobalVariableGet("XAUGoldPro_AF_Lot");
   if(GlobalVariableCheck("XAUGoldPro_AF_Max"))   g_afMaxPos = (int)GlobalVariableGet("XAUGoldPro_AF_Max");
   if(GlobalVariableCheck("XAUGoldPro_AF_Htf"))   g_afHtf = (GlobalVariableGet("XAUGoldPro_AF_Htf") > 0.5);
   Print(AfConfigText());
}

void AfApplyConfigFromJson(string json)
{
   if(StringFind(json, "\"afOn\":") < 0) return;          // older app: keep the current settings
   string before = AfConfigText();
   bool b = false;
   if(LbJsonBool(json, "afOn", b)) g_afOn = b;
   if(LbJsonBool(json, "afHtf", b)) g_afHtf = b;
   if(LbJsonBool(json, "afOnly", b)) g_afOnly = b;
   if(StringFind(json, "\"afTrendTf\":") >= 0) { int t = (int)ExtractJsonDouble(json, "afTrendTf"); g_afTrendTf = (t >= 1 && t <= 3 ? t : 1); }
   if(LbJsonBool(json, "afLive", b)) g_afLive = b;
   if(StringFind(json, "\"afRR\":") >= 0)    g_afRR = MathMax(0.5, MathMin(6.0, ExtractJsonDouble(json, "afRR")));
   if(StringFind(json, "\"afMaxSL\":") >= 0) g_afMaxSL = MathMax(3.0, MathMin(60.0, ExtractJsonDouble(json, "afMaxSL")));
   if(StringFind(json, "\"afLot\":") >= 0)   g_afLot = MathMax(0.0, MathMin(100.0, ExtractJsonDouble(json, "afLot")));
   if(StringFind(json, "\"afMax\":") >= 0)   g_afMaxPos = (int)MathMax(1, MathMin(4, ExtractJsonDouble(json, "afMax")));
   AfPersist();
   string after = AfConfigText();
   if(after != before) Print("AMD+iFVG settings from the app: ", after);
}

double AfAtr(const MqlRates &r[], int end, int len)
{
   double s = 0; int c = 0;
   for(int i = MathMax(1, end - len + 1); i <= end; i++) { s += MathMax(r[i].high, r[i - 1].close) - MathMin(r[i].low, r[i - 1].close); c++; }
   return c > 0 ? s / c : 0;
}

bool AfUsed(long t) { for(int i = ArraySize(g_afUsed) - 1; i >= 0; i--) if(g_afUsed[i] == t) return true; return false; }
void AfMarkUsed(long t)
{
   int n = ArraySize(g_afUsed);
   if(n >= 50) { for(int i = 1; i < n; i++) g_afUsed[i - 1] = g_afUsed[i]; n--; ArrayResize(g_afUsed, n); }
   ArrayResize(g_afUsed, n + 1); g_afUsed[n] = t;
}

// EMA 50 vs EMA 200 on one timeframe: +1 up, -1 down, 0 = not enough data
int AfEmaBias(string sym, ENUM_TIMEFRAMES tf)
{
   double c[];
   ArraySetAsSeries(c, false);
   int n = CopyClose(sym, tf, 1, 600, c);
   if(n < 400) return 0;
   double e50 = c[0], e200 = c[0], k50 = 2.0 / 51.0, k200 = 2.0 / 201.0;
   for(int i = 1; i < n; i++) { e50 += k50 * (c[i] - e50); e200 += k200 * (c[i] - e200); }
   return e50 > e200 ? 1 : (e50 < e200 ? -1 : 0);
}

// v3.59 trend filter: 1H, 15M, or both (both must agree, else 0)
int AfHtfBias(string sym)
{
   if(g_afTrendTf == 2) return AfEmaBias(sym, PERIOD_M15);
   int h1 = AfEmaBias(sym, PERIOD_H1);
   if(g_afTrendTf == 3) { int m15 = AfEmaBias(sym, PERIOD_M15); return (h1 == m15 ? h1 : 0); }
   return h1;
}

// side = +1 BUY / -1 SELL. Returns true with the stop level and the manipulation bar time when the last closed bar is the entry.
bool AfFind(const MqlRates &r[], int n, int side, double &stop, long &manipT, string &why)
{
   int i = n - 1;                               // last closed bar = retest candidate
   double atr = AfAtr(r, i, 14);
   if(atr <= 0) return false;
   for(int m = i - 2; m >= MathMax(AF_RANGE + 2, i - 30); m--)
   {
      double rh = -DBL_MAX, rl = DBL_MAX;
      for(int j = m - AF_RANGE; j < m; j++) { rh = MathMax(rh, r[j].high); rl = MathMin(rl, r[j].low); }
      double w = rh - rl;
      if(w < 0.8 * atr || w > 3.5 * atr) continue;                                        // A: sideways range
      bool sweep = (side < 0) ? (r[m].high > rh + 0.1 * atr) : (r[m].low < rl - 0.1 * atr); // M: false breakout
      if(!sweep) continue;
      // the sweep is the extreme of everything after it (no new high / low since)
      double ext = (side < 0) ? r[m].high : r[m].low;
      bool newer = false;
      for(int j = m + 1; j <= i; j++) if((side < 0 && r[j].high > ext) || (side > 0 && r[j].low < ext)) { newer = true; break; }
      if(newer) continue;
      // D: a close through the range middle after the sweep (aggressive move away)
      double mid = (rh + rl) / 2;
      int dIdx = -1;
      for(int j = m; j < i; j++) if((side < 0 && r[j].close < mid) || (side > 0 && r[j].close > mid)) { dIdx = j; break; }
      if(dIdx < 0) continue;
      // iFVG: the gap of the push INTO the sweep (bullish gap for a sell), closest to the sweep
      double gLo = 0, gHi = 0; int k = -1;
      for(int j = m; j >= MathMax(2, m - AF_RANGE / 2); j--)
      {
         if(side < 0 && r[j].low > r[j - 2].high && r[j].low - r[j - 2].high >= 0.15 * atr) { gLo = r[j - 2].high; gHi = r[j].low; k = j; break; }
         if(side > 0 && r[j].high < r[j - 2].low && r[j - 2].low - r[j].high >= 0.15 * atr) { gLo = r[j].high; gHi = r[j - 2].low; k = j; break; }
      }
      if(k < 0) continue;
      // invalidated: first close through the far side of the gap (below the bottom for a sell)
      int inv = -1;
      for(int j = k + 1; j < i; j++) if((side < 0 && r[j].close < gLo) || (side > 0 && r[j].close > gHi)) { inv = j; break; }
      if(inv < 0 || i - inv > 12) continue;
      // first retest only: no bar between the invalidation and now has reached the gap again
      bool earlier = false;
      for(int j = inv + 1; j < i; j++) if((side < 0 && r[j].high >= gLo) || (side > 0 && r[j].low <= gHi)) { earlier = true; break; }
      if(earlier) continue;
      // retest bar: reaches the gap and closes back away from it in the trade direction
      bool rt = (side < 0) ? (r[i].high >= gLo && r[i].close < gLo && r[i].close < r[i].open)
                           : (r[i].low <= gHi && r[i].close > gHi && r[i].close > r[i].open);
      if(!rt) continue;
      manipT = (long)r[m].time;
      if(AfUsed(manipT)) { why = "this sweep was already traded"; return false; }
      stop = (side < 0) ? ext + 0.1 * atr : ext - 0.1 * atr;
      why = StringFormat("range %.2f-%.2f, sweep %s %.2f, iFVG %.2f-%.2f invalidated, retest", rl, rh, (side < 0 ? "high" : "low"), ext, gLo, gHi);
      return true;
   }
   return false;
}

void AfEvaluate()
{
   if(!g_afOn) return;
   string sym = GoldTradeSymbol();
   if(sym == "") return;
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(sym, PERIOD_M15, 1, 120, r);
   if(n < AF_RANGE + 40) return;
   if(r[n - 1].time <= g_afLastBar) return;                 // once per closed 15M bar
   g_afLastBar = r[n - 1].time;
   if((long)TimeCurrent() - ((long)r[n - 1].time + 900) > 300) return;   // stale bar (terminal was offline)
   for(int side = -1; side <= 1; side += 2)
   {
      double stop = 0; long mt = 0; string why = "";
      if(!AfFind(r, n, side, stop, mt, why)) { if(why != "") Print("AMD+iFVG ", (side > 0 ? "BUY" : "SELL"), " skipped: ", why); continue; }
      string action = (side > 0 ? "BUY" : "SELL");
      string block = "";
      if(!g_goldTradingEnabled) block = "gold trading OFF";
      else if(!g_afLive && AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO) block = "live account: AMD + iFVG is set to demo only";
      else if(AiGoldPauseNow()) block = "gold daily pause";
      else { string hw = ""; if(!HrAllowed("F", hw)) block = hw; }
      int bias = 0;
      if(block == "" && g_afHtf) { bias = AfHtfBias(sym); string tn = (g_afTrendTf == 2 ? "15M" : (g_afTrendTf == 3 ? "15M + 1H" : "1H"));
         if(bias != side) block = (bias == 0 ? tn + " trend not clear / not agreeing" : tn + " trend against it"); }
      double ask = SymbolInfoDouble(sym, SYMBOL_ASK), bid = SymbolInfoDouble(sym, SYMBOL_BID);
      int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      double entry = (side > 0 ? ask : bid);
      double risk = (side > 0 ? entry - stop : stop - entry);
      if(block == "" && (ask <= 0 || bid <= 0)) block = "no price";
      if(block == "" && risk < 1.5) block = "price already past the stop";
      if(block == "" && risk > g_afMaxSL) block = "stop $" + DoubleToString(risk, 2) + " wider than Max SL $" + DoubleToString(g_afMaxSL, 0);
      if(block != "")
      {
         Print("AMD+iFVG ", action, " NOT placed: ", block, " | ", why);
         SendSignalToApp(sym, action, 0, entry, 0, 0, "AMD + iFVG", "F", "15M", "blocked: " + block + " | " + why, false, true);
         AfMarkUsed(mt);
         continue;
      }
      double sl = NormalizeDouble(stop, digits);
      double tp = NormalizeDouble(side > 0 ? entry + g_afRR * risk : entry - g_afRR * risk, digits);
      double lot = (g_afLot > 0 ? g_afLot : (g_aiLot > 0 ? g_aiLot : InpDefaultLot));
      if(InpMaxLot > 0 && lot > InpMaxLot) lot = InpMaxLot;
      lot = ClampLotForSymbol(sym, lot);
      string reason = "[F AMD+iFVG] 15M " + action + " " + why + StringFormat(", SL $%.2f, TP %.1fR", risk, g_afRR);
      string id    = "af-" + IntegerToString((long)TimeGMT()) + "-" + IntegerToString(MathRand());
      long ts      = (long)TimeGMT();
      string acct  = AccountTypeText();
      string canonical = id + "|" + action + "|" + sym + "|" + DoubleToString(lot, 2) + "|" + DoubleToString(entry, 2) + "|" +
                         DoubleToString(sl, 2) + "|" + DoubleToString(tp, 2) + "|" + acct + "|" + IntegerToString(ts);
      string sig = HmacSha256Hex(InpSecret, canonical);
      string orderJson = "{\"id\":\"" + id + "\",\"action\":\"" + action + "\",\"symbol\":\"" + sym + "\",\"accountType\":\"" + acct +
                         "\",\"volume\":" + DoubleToString(lot, 2) + ",\"entry\":" + DoubleToString(entry, 2) + ",\"stopLoss\":" + DoubleToString(sl, 2) +
                         ",\"takeProfit\":" + DoubleToString(tp, 2) + ",\"entryType\":\"MARKET\",\"tag\":\"F\",\"layers\":1,\"maxPositions\":" +
                         IntegerToString(g_afMaxPos) + ",\"ts\":" + IntegerToString(ts) + ",\"sig\":\"" + sig + "\",\"note\":\"" + AiEscapeJson(reason) + "\"}";
      Print("AMD+iFVG: ", action, " tag=F | ", reason);
      g_lastRejectWhy = "";
      AfMarkUsed(mt);
      bool placed = HandleOrder(orderJson, action);
      if(placed) SendSignalToApp(sym, action, lot, entry, sl, tp, "AMD + iFVG", "F", "15M", reason, true);
      else       SendSignalToApp(sym, action, lot, entry, sl, tp, "AMD + iFVG", "F", "15M", "blocked: " + g_lastRejectWhy + " | " + reason, false, true);
   }
}


//+------------------------------------------------------------------+
//| v3.60 BREAK-EVEN AT +1R for app + Analyze trades                  |
//| Every position of this EA (magic) whose stop is still on the loss |
//| side: once price is g_beAllR x the stop distance in profit, the   |
//| SL moves to entry + $0.30 (covers the spread). Skipped: manual    |
//| trades, Level Scalper (P, own trailing stop), Small Trend (E, own |
//| break-even switch) and Backtest Picks with their own beR set.     |
//| Runs every 0.5 s. Never widens a stop.                            |
//+------------------------------------------------------------------+
string ElText() { return (g_elOn ? "ON at " + DoubleToString(g_elAt * 100, 0) + "% of the way to TP" + (g_elRise ? ", rising" : "") : "OFF"); }

void BeAllInit()
{
   g_beAllOn = InpBeAllOn; g_beAllR = InpBeAllR;
   if(GlobalVariableCheck("XAUGoldPro_BEALL_On")) g_beAllOn = (GlobalVariableGet("XAUGoldPro_BEALL_On") > 0.5);
   if(GlobalVariableCheck("XAUGoldPro_BEALL_R"))  g_beAllR = GlobalVariableGet("XAUGoldPro_BEALL_R");
   if(g_beAllR < 0.3 || g_beAllR > 5) g_beAllR = 1.5;
   g_nlOn = InpNearLock;
   if(GlobalVariableCheck("XAUGoldPro_NL_On")) g_nlOn = (GlobalVariableGet("XAUGoldPro_NL_On") > 0.5);
   Print("Near-TP profit lock: ", (g_nlOn ? "ON" : "OFF"));
   g_elOn = InpEarlyLock; g_elAt = InpEarlyLockAt; g_elRise = InpEarlyLockRise;      // v3.63
   if(GlobalVariableCheck("XAUGoldPro_EL_On"))   g_elOn = (GlobalVariableGet("XAUGoldPro_EL_On") > 0.5);
   if(GlobalVariableCheck("XAUGoldPro_EL_At"))   g_elAt = GlobalVariableGet("XAUGoldPro_EL_At");
   if(GlobalVariableCheck("XAUGoldPro_EL_Rise")) g_elRise = (GlobalVariableGet("XAUGoldPro_EL_Rise") > 0.5);
   if(g_elAt < 0.25 || g_elAt > 1.0) g_elAt = 0.5;
   Print("Early lock: ", ElText());
   Print("Break-even for app / Analyze trades: ", (g_beAllOn ? "ON at +" + DoubleToString(g_beAllR, 1) + "R" : "OFF"));
}

void BeAllApplyConfigFromJson(string json)
{
   bool nl = g_nlOn;
   if(LbJsonBool(json, "nlOn", nl) && nl != g_nlOn) { g_nlOn = nl; GlobalVariableSet("XAUGoldPro_NL_On", nl ? 1.0 : 0.0); Print("Near-TP profit lock from the app: ", (nl ? "ON" : "OFF")); }
   if(StringFind(json, "\"elOn\":") >= 0)      // v3.63 Early lock (older app: keep the current setting)
   {
      bool e = g_elOn, rz = g_elRise; double at = g_elAt;
      string was = ElText();
      if(LbJsonBool(json, "elOn", e)) g_elOn = e;
      if(LbJsonBool(json, "elRise", rz)) g_elRise = rz;
      if(StringFind(json, "\"elAt\":") >= 0) { at = ExtractJsonDouble(json, "elAt"); if(at >= 0.25 && at <= 1.0) g_elAt = at; }
      GlobalVariableSet("XAUGoldPro_EL_On", g_elOn ? 1.0 : 0.0);
      GlobalVariableSet("XAUGoldPro_EL_At", g_elAt);
      GlobalVariableSet("XAUGoldPro_EL_Rise", g_elRise ? 1.0 : 0.0);
      if(was != ElText()) Print("Early lock from the app: ", ElText());
   }
   if(StringFind(json, "\"beAllOn\":") < 0) return;   // older app: keep the current setting
   bool b = g_beAllOn, before = g_beAllOn; double r0 = g_beAllR;
   if(LbJsonBool(json, "beAllOn", b)) g_beAllOn = b;
   if(StringFind(json, "\"beAllR\":") >= 0) g_beAllR = MathMax(0.3, MathMin(5.0, ExtractJsonDouble(json, "beAllR")));
   GlobalVariableSet("XAUGoldPro_BEALL_On", g_beAllOn ? 1.0 : 0.0);
   GlobalVariableSet("XAUGoldPro_BEALL_R", g_beAllR);
   if(before != g_beAllOn || MathAbs(r0 - g_beAllR) > 0.001)
      Print("Break-even for app / Analyze trades from the app: ", (g_beAllOn ? "ON at +" + DoubleToString(g_beAllR, 1) + "R" : "OFF"));
}

// v3.61 near-TP lock (90% of the way to TP -> SL at +50% of it) and v3.63 Early lock (g_elAt -> half of it, rising: +10% per further 10%).
// Returns the new SL, 0 = nothing to do. Never loosens a stop.
double NlNewSL(int side, double open, double curSL, double tp, double bid, double ask, bool nearOn, bool earlyOn)
{
   double way = (tp - open) * side;
   if(tp <= 0 || way <= 0) return 0;
   double frac = ((side > 0) ? (bid - open) : (open - ask)) / way;
   double keep = 0;
   if(earlyOn && g_elAt < 0.999 && frac + 0.000000001 >= g_elAt)
      keep = g_elAt / 2.0 + (g_elRise ? MathFloor((frac - g_elAt) / 0.1 + 0.000001) * 0.1 : 0.0);
   if(nearOn && frac >= 0.9) keep = MathMax(keep, 0.5);
   if(keep <= 0) return 0;
   double nsl = open + side * keep * way;
   if(curSL > 0 && (nsl - curSL) * side < 0.01) return 0;
   return nsl;
}

void BeAllManage()
{
   if(!g_beAllOn && !g_nlOn && !g_elOn) return;
   static ulong lastMs = 0;
   ulong nowMs = GetTickCount64();
   if(nowMs - lastMs < 500) return;
   lastMs = nowMs;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;   // manual trades are never touched
      string tag = TagFromComment(PositionGetString(POSITION_COMMENT));
      if(tag == "") tag = RecallPosTag(ticket);
      if(tag == "P") continue;                                                     // Level Scalper: own trailing stop
      bool own = (tag == "E" || tag == "NW");                                      // own break-even / news: only the Early lock (v3.63, all tabs)
      if(own && !g_elOn) continue;
      bool ownBE = (IsPickTag(tag) && GlobalVariableCheck("XAUGoldPro_PKBE_" + tag) && GlobalVariableGet("XAUGoldPro_PKBE_" + tag) > 0);
      string sym = PositionGetString(POSITION_SYMBOL);
      if(!SymbolIsGold(sym)) continue;
      int side = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      double open = PositionGetDouble(POSITION_PRICE_OPEN), curSL = PositionGetDouble(POSITION_SL), curTP = PositionGetDouble(POSITION_TP);
      if(curSL == 0) continue;
      double risk = (open - curSL) * side;
      double bid = SymbolInfoDouble(sym, SYMBOL_BID), ask = SymbolInfoDouble(sym, SYMBOL_ASK);
      if(ask <= 0 || bid <= 0) continue;
      double newSL = ((g_nlOn || g_elOn) ? NlNewSL(side, open, curSL, curTP, bid, ask, g_nlOn && !own, g_elOn) : 0);     // v3.61 / v3.63: first the locks
      bool lock = (newSL != 0);
      if(!lock && g_beAllOn && !own && !ownBE && risk > 0) newSL = EgBeNewSL(side, open, curSL, bid, ask, g_beAllR * risk, 0.30);
      if(newSL == 0) continue;
      double point = SymbolInfoDouble(sym, SYMBOL_POINT), tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      if(tickSize <= 0) tickSize = point;
      double stopsLvl = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * point;
      newSL = NormalizePriceToTick(newSL, tickSize, digits);
      bool validNow = (side > 0) ? (newSL <= bid - stopsLvl) : (newSL >= ask + stopsLvl);
      if(!validNow) continue;
      if(trade.PositionModify(ticket, newSL, curTP))
         Print((lock ? "PROFIT LOCK (" : "BREAK-EVEN +" + DoubleToString(g_beAllR, 1) + "R ("), (tag == "" ? "untagged" : tag), "): #", ticket, " SL -> ", DoubleToString(newSL, digits));
   }
}

//+------------------------------------------------------------------+
//| v3.61 NEWS ORDERS (tag NW), app 4.16.0 News tab. Default OFF,     |
//| demo only. 5 s before a release (NFP / CPI / FOMC / PCE, times    |
//| from the app): BUY STOP above and SELL STOP below the price, each |
//| with SL and TP. When one fills, the other is deleted. Not filled  |
//| after 15 min = deleted. Still open after 4 h = closed.            |
//| The timer runs every 10 ms around the release. The broker's fill  |
//| time and slippage are NOT under the EA's control, and in a very   |
//| fast whipsaw both sides can fill before the delete arrives.       |
//| Times use this PC's clock: keep Windows time sync ON.             |
//+------------------------------------------------------------------+
#define NW_MAX 3
bool   g_nwOn = false, g_nwLive = false, g_nwFast = false;
double g_nwDist = 5.0, g_nwSL = 8.0, g_nwRR = 2.0, g_nwLot = 0.0, g_nwSpread = 1.0;
long   g_nwT[NW_MAX];
int    g_nwK[NW_MAX];                // 1 NFP, 2 CPI, 3 FOMC, 4 PCE
long   g_nwDone = 0;                 // release time already handled (survives a restart)
bool   g_nwPlaced = false;           // v3.62 the note is about orders that were really placed
string g_nwNote = "";                // text for the app, sent after the hot window (a web request would block the orders)

string NwKindName(int k) { return (k == 1 ? "NFP" : (k == 2 ? "CPI" : (k == 3 ? "FOMC" : "PCE"))); }
int NwKindCode(string s) { return (s == "NFP" ? 1 : (s == "CPI" ? 2 : (s == "FOMC" ? 3 : (s == "PCE" ? 4 : 0)))); }
double NwLoad(string name, double def) { string n = "XAUGoldPro_NW_" + name; return (GlobalVariableCheck(n) ? GlobalVariableGet(n) : def); }
void NwSave(string name, double v) { GlobalVariableSet("XAUGoldPro_NW_" + name, v); }

void NwInit()
{
   g_nwOn = (NwLoad("On", InpNwEnabled ? 1.0 : 0.0) > 0.5);
   g_nwLive = (NwLoad("Live", InpNwAllowLive ? 1.0 : 0.0) > 0.5);
   g_nwDist = NwLoad("Dist", 5.0); g_nwSL = NwLoad("SL", 8.0); g_nwRR = NwLoad("RR", 2.0);
   g_nwLot = NwLoad("Lot", 0.0); g_nwSpread = NwLoad("Spread", 1.0);
   g_nwDone = (long)NwLoad("Done", 0.0);
   for(int i = 0; i < NW_MAX; i++) { g_nwT[i] = (long)NwLoad("T" + IntegerToString(i), 0.0); g_nwK[i] = (int)NwLoad("K" + IntegerToString(i), 0.0); }
   g_nwFast = false;
   Print("NEWS orders (NW): ", (g_nwOn ? "ON" : "OFF"), g_nwLive ? ", live allowed" : ", demo only");
}

void NwApplyConfigFromJson(string json)
{
   if(StringFind(json, "\"nwOn\":") < 0) return;          // older app: keep the current settings
   bool b = false, was = g_nwOn;
   if(LbJsonBool(json, "nwOn", b)) g_nwOn = b;
   if(LbJsonBool(json, "nwLive", b)) g_nwLive = b;
   if(StringFind(json, "\"nwDist\":") >= 0)   g_nwDist = MathMax(2.0, MathMin(30.0, ExtractJsonDouble(json, "nwDist")));
   if(StringFind(json, "\"nwSL\":") >= 0)     g_nwSL = MathMax(3.0, MathMin(40.0, ExtractJsonDouble(json, "nwSL")));
   if(StringFind(json, "\"nwRR\":") >= 0)     g_nwRR = MathMax(0.5, MathMin(5.0, ExtractJsonDouble(json, "nwRR")));
   if(StringFind(json, "\"nwLot\":") >= 0)    g_nwLot = MathMax(0.0, MathMin(100.0, ExtractJsonDouble(json, "nwLot")));
   if(StringFind(json, "\"nwSpread\":") >= 0) g_nwSpread = MathMax(0.3, MathMin(5.0, ExtractJsonDouble(json, "nwSpread")));
   for(int i = 0; i < NW_MAX; i++) { g_nwT[i] = 0; g_nwK[i] = 0; }
   string rows[];
   int n = StringSplit(ExtractJsonString(json, "nwEv"), ';', rows);
   int m = 0;
   for(int i = 0; i < n && m < NW_MAX; i++)
   {
      string p[];
      if(StringSplit(rows[i], '|', p) != 2) continue;
      long t = StringToInteger(p[0]); int k = NwKindCode(p[1]);
      if(t <= 0 || k == 0) continue;
      g_nwT[m] = t; g_nwK[m] = k; m++;
   }
   NwSave("On", g_nwOn ? 1.0 : 0.0); NwSave("Live", g_nwLive ? 1.0 : 0.0); NwSave("Dist", g_nwDist); NwSave("SL", g_nwSL);
   NwSave("RR", g_nwRR); NwSave("Lot", g_nwLot); NwSave("Spread", g_nwSpread);
   for(int i = 0; i < NW_MAX; i++) { NwSave("T" + IntegerToString(i), (double)g_nwT[i]); NwSave("K" + IntegerToString(i), (double)g_nwK[i]); }
   if(was != g_nwOn) Print("NEWS orders (NW) from the app: ", (g_nwOn ? "ON" : "OFF"));
}

// Index of the release that is near now (60 s before to 15 min after), -1 = none
int NwNear(long now)
{
   for(int i = 0; i < NW_MAX; i++)
      if(g_nwT[i] > 0 && now >= g_nwT[i] - 60 && now <= g_nwT[i] + 900) return i;
   return -1;
}
bool NwHot()
{
   if(!g_nwOn) return false;
   long now = (long)TimeGMT();
   for(int i = 0; i < NW_MAX; i++)
      if(g_nwT[i] > 0 && now >= g_nwT[i] - 20 && now <= g_nwT[i] + 60) return true;
   return false;
}

int NwCountPositions()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(PositionGetTicket(i) == 0) continue;
      if(PositionLooksLikeTag("NW")) n++;
   }
   return n;
}
int NwDeletePendings(string why)
{
   int left = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !IsOurPending() || !OrderLooksLikeTag("NW")) continue;
      if(trade.OrderDelete(t)) Print("NEWS: pending #", t, " removed (", why, ")");
      else { left++; Print("NEWS: could not delete pending #", t, " (", why, "), retcode ", trade.ResultRetcode()); }
   }
   return left;
}
int NwPendingCount()
{
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
      if(OrderGetTicket(i) != 0 && IsOurPending() && OrderLooksLikeTag("NW")) n++;
   return n;
}
bool NwHasPending() { return (NwPendingCount() > 0); }

bool NwPlaceSide(string sym, int side, double px, double lot, long expireGmt)
{
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double tick = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0) tick = SymbolInfoDouble(sym, SYMBOL_POINT);
   px = NormalizePriceToTick(px, tick, digits);
   double sl = NormalizePriceToTick(px - side * g_nwSL, tick, digits);
   double tp = NormalizePriceToTick(px + side * g_nwSL * g_nwRR, tick, digits);
   // the broker removes the order itself if this PC goes offline
   bool canExp = ((SymbolInfoInteger(sym, SYMBOL_EXPIRATION_MODE) & SYMBOL_EXPIRATION_SPECIFIED) != 0);
   datetime exp = canExp ? (datetime)((long)TimeTradeServer() + (expireGmt - (long)TimeGMT())) : 0;
   ENUM_ORDER_TYPE_TIME tt = canExp ? ORDER_TIME_SPECIFIED : ORDER_TIME_GTC;
   string cmt = OrderCommentForTag("NW");
   bool ok = (side > 0) ? trade.BuyStop(lot, px, sym, sl, tp, tt, exp, cmt) : trade.SellStop(lot, px, sym, sl, tp, tt, exp, cmt);
   if(ok && trade.ResultOrder() > 0)
   {
      RememberPosTag(trade.ResultOrder(), "NW");
      Print("NEWS: ", (side > 0 ? "BUY STOP " : "SELL STOP "), DoubleToString(lot, 2), " @ ", DoubleToString(px, digits), " SL ", DoubleToString(sl, digits), " TP ", DoubleToString(tp, digits));
      return true;
   }
   Print("NEWS: order refused, retcode ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
   return false;
}

void NwPlace(int idx)
{
   string name = NwKindName(g_nwK[idx]);
   g_nwDone = g_nwT[idx];                                   // first: a release is never tried twice
   NwSave("Done", (double)g_nwDone);
   string sym = GoldTradeSymbol();
   double bid = (sym == "" ? 0 : SymbolInfoDouble(sym, SYMBOL_BID)), ask = (sym == "" ? 0 : SymbolInfoDouble(sym, SYMBOL_ASK));
   string block = "";
   if(sym == "" || bid <= 0 || ask <= 0) block = "no price";
   else if(!g_goldTradingEnabled) block = "gold trading OFF";
   else if(g_afOnly) block = "AMD + iFVG is the only entry strategy";
   else if(!g_nwLive && AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO) block = "live account: NEWS is set to demo only";
   else if(AccountIsNetting()) block = "netting account: both sides can not be held apart";
   else if(AiGoldPauseNow()) block = "gold daily pause";
   else if(ask - bid > g_nwSpread) block = "spread $" + DoubleToString(ask - bid, 2) + " over the limit $" + DoubleToString(g_nwSpread, 2);
   else if(NwCountPositions() > 0) block = "a NEWS trade is still open";
   int cap = SameDirCap();
   if(block == "" && cap > 0 && (CountOurGoldSameDir(true) >= cap || CountOurGoldSameDir(false) >= cap)) block = "max positions per direction reached";
   g_nwPlaced = false;
   if(block != "") { Print("NEWS ", name, ": no orders, ", block); g_nwNote = name + ": no orders, " + block; return; }
   double lot = (g_nwLot > 0 ? g_nwLot : (g_aiLot > 0 ? g_aiLot : InpDefaultLot));
   if(InpMaxLot > 0 && lot > InpMaxLot) lot = InpMaxLot;
   lot = ClampLotForSymbol(sym, lot);
   double mid = (bid + ask) / 2.0;
   long expire = g_nwT[idx] + 900;
   bool up = NwPlaceSide(sym, 1, mid + g_nwDist, lot, expire);
   bool dn = up && NwPlaceSide(sym, -1, mid - g_nwDist, lot, expire);
   if(up && !dn) NwDeletePendings("the other side was refused");
   g_nwPlaced = (up && dn);
   g_nwNote = name + ((up && dn) ? ": BUY STOP " + DoubleToString(mid + g_nwDist, 2) + " and SELL STOP " + DoubleToString(mid - g_nwDist, 2) + " placed, lot " + DoubleToString(lot, 2)
                                 : ": orders refused by the broker, see the Experts log");
}

void NwCloseOld(long now)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionLooksLikeTag("NW")) continue;
      long age = (long)TimeTradeServer() - (long)PositionGetInteger(POSITION_TIME);
      if(age < 4 * 3600) continue;
      if(trade.PositionClose(t)) Print("NEWS: #", t, " closed after 4 hours");
   }
}

void NwTick()
{
   static ulong slowMs = 0;
   long now = (long)TimeGMT();
   int idx = (g_nwOn ? NwNear(now) : -1);
   bool fast = (idx >= 0 && now <= g_nwT[idx] + 180);
   if(fast != g_nwFast)
   {
      g_nwFast = fast;
      EventSetMillisecondTimer(fast ? 10 : 250);
   }
   if(idx >= 0)
   {
      if(g_nwDone != g_nwT[idx])
      {
         if(now >= g_nwT[idx]) { g_nwDone = g_nwT[idx]; NwSave("Done", (double)g_nwDone); Print("NEWS ", NwKindName(g_nwK[idx]), ": release time passed before orders were placed, skipped"); }
         else if(now >= g_nwT[idx] - 5) NwPlace(idx);
      }
      // v3.62: both sides are always placed together, so ONE left means the other side filled, even when that trade already hit its SL / TP
      // before this check saw it (a fast whipsaw). Before, the left-over order could still open a second trade.
      else
      {
         int np = NwPendingCount();
         if(np == 1 || (np > 0 && NwCountPositions() > 0)) NwDeletePendings("the other side filled");
      }
   }
   ulong ms = GetTickCount64();
   if(ms - slowMs < 1000) return;
   slowMs = ms;
   if(idx < 0 && NwHasPending()) NwDeletePendings(g_nwOn ? "15 minutes over" : "NEWS OFF");
   NwCloseOld(now);
   if(g_nwNote != "" && !NwHot())
   {
      string msg = g_nwNote; g_nwNote = "";
      if(g_nwPlaced) msg += (NwCountPositions() > 0 ? ". One side filled, trade open" : (NwHasPending() ? ". Not filled yet" : ". Filled and closed already"));
      SendSignalToApp(GoldTradeSymbol(), "NEWS", 0, 0, 0, 0, "NEWS", "NW", "5M", msg, g_nwPlaced, true);   // v3.62: no "ALERT ONLY (no order sent)" when orders were placed
   }
}
