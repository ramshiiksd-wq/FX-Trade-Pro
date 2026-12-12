# Running the MT5 Bridge (recommended) and the optional VPS engine

App 3.2.28 and Bridge v3.38 are gold-only. v3.31 added order tag X and AI setup tags I U T D W M C for the app's Pro tab. v3.30+ publishes at most ~150 status messages per 24 h on public ntfy.sh (cap 250/day per IP) and pauses all publishing after a 429; for heavy use run your own ntfy server. The Pairs tab is gone and the app no longer publishes PAIRS_CONFIG. The EA has no `InpPairsEngine` or per-pair spread inputs and does not open non-gold trades. Leftover non-gold positions are left alone. This folder is only for anyone who still wants the old optional Python VPS process.

## What you need now

Pairs (BTCUSD, ETHUSD, US100, US30, OILCash, and optional Gold on the Pairs tab) are traded **inside the MT5 Bridge EA** (v3.27+). The Python server and QuoteFeeder are **not required**. Attach **one** copy of the EA to **any** chart (GOLDmicro is fine, but a gold chart is not required): it runs on `OnTimer`, not on the host chart's ticks, and it trades the gold symbol and lot last sent by the app (Connect MT5 SYMBOL / Pairs GOLD card, shared). Until the app connects it falls back to `InpDefaultSymbol`, then GOLD / GOLDmicro / XAUUSD — never a non-gold `_Symbol`. Each non-gold pair is fully independent of gold strategy, gold AI, gold positions, gold caps, gold breakeven state, gold toggles and Always Run.

The **GOLD card** on the Pairs tab shares the Connect tab's MT5 SYMBOL picker (GOLD, GOLDmicro, GOLD24-7, XAUUSD, plus any already-saved symbol such as XAUUSDm) and remembered lot (defaults: GOLD / GOLD24-7 / XAUUSD 0.01, GOLDmicro 0.10). A change in either tab updates the other and is sent to the EA immediately; that is the symbol and lot used for gold Strategy (tag R) and AI (tag A). When **Strategy auto** and **AI Watcher** are both OFF, the EA opens **no new gold trades** on any gold symbol, including the M5 AI watcher. Existing gold positions are still managed (SL / TP / breakeven). That GOLD-card AI Watcher is the **same switch** as **AI WATCHER 24/7** on Signals; they cannot contradict each other.

### Install / update the Bridge EA

1. Copy `XAUGoldPro_Bridge_v3.mq5` into MT5 `MQL5/Experts` (same file and EA name as before: `XAUGoldPro_Bridge_v3`).
2. In MetaEditor, compile with F7. Remove any old copy of the EA from the chart, then attach **one** v3.27 copy to any chart. Enable AutoTrading.
3. Inputs to leave as they are unless you have a reason to change them: `InpGeminiApiKey`, `InpGeminiModel`, `InpAiDefaultLot` (0.10), `InpDefaultSymbol` (fallback only if the app has not yet sent a gold symbol, e.g. GOLDmicro). The Bridge no longer has `InpPairsEngine` (gold-only). `InpGoldTradingEnabled=true` (default) lets the app GOLD card control new gold entries; set it to **false** for an immediate hard stop on new gold (existing positions still managed). `InpAiStartEnabled=false` is the watcher-only emergency stop until the app syncs.
4. Tools > Options > Expert Advisors > Allow WebRequest for:
   - your ntfy topic host (the same URL already in `InpNtfyUrl`, usually `https://ntfy.sh`)
   - `https://generativelanguage.googleapis.com` (Pairs AI and the gold AI watcher)
   - `https://nfs.faireconomy.media` (optional news filter; if this is blocked, the EA logs a line and does **not** block entries)
5. Add your gold symbol to Market Watch (GOLD, GOLDmicro, GOLD24-7, XAUUSD, or the broker-suffix form the app selected). The EA resolves common suffixes. v3.38 does not open new non-gold trades.
6. In the phone app (3.2.28): Connect already has the same ntfy URL and secret as the EA. Pick the gold symbol and lot on Connect. Master power must be ON. Use Signals AI WATCHER 24/7 for gold AI (tag A). Last-saved Strategy auto is sent on AI_CONFIG as `goldStrategy` with mode/timeframe from Signals (tag R). Turn the app's own Auto Trade OFF if you want only the Bridge to send gold orders. On Signals, set the consensus % (default 65%) and the allowed AI setups.
7. Watch the Experts log. On start you should see `XAUGoldPro Bridge v3.38` plus `Gold trading: ON/OFF` and `Gold AI watcher: ON/OFF`. After the phone app opens (or comes to the foreground) it pushes AI_CONFIG (not PAIRS_CONFIG). A leftover PAIRS_CONFIG on the topic is ignored. If gold is blocked you will see `GOLD TRADING OFF: skipped new gold entry on …`. Strategy orders use comment tag `R`. Gold AI uses tag `A`. Orders from the app's Pro tab use tag `X`.  Orders from Small Trend use tag `E`. Level Bounce (EA-side, `InpLevelBounce*` inputs, settings from the app on AI_CONFIG `lb*` fields) uses tag `G`. Only positions with this EA's magic **and** a comment starting with `XAUGoldPro` are counted or managed (manual trades are ignored). Skipped / blocked / no-signal lines stay in the Experts log and are not posted to ntfy. FILL and traded SIGNAL posts are **not** counted toward the ntfy price-stream daily budget.
8. Leftover open non-gold positions from earlier versions are not closed and their SL/TP are not moved. No new non-gold entries are opened.

The Bridge is gold-only and no longer has `InpPairsEngine`. The optional Python VPS process below is independent and unused by the current app.

## Optional: Ubuntu Python engine + QuoteFeeder

Only needed if you deliberately want the old VPS process. The current Bridge will not open non-gold trades.

1. `pip install pandas numpy`
2. `cp .env.example .env`, fill NTFY_URL and SECRET from the app (Connect tab). Keep DRY_RUN=1 first.
3. Run: `set -a; . ./.env; set +a; python3 run_live.py`
4. In MT5 (Wine): copy `ea/QuoteFeeder.mq5` to MQL5/Experts, compile, allow WebRequest for `http://127.0.0.1:8765`, attach to a chart, and list every pair in `InpSymbols` (including `OILCash`).
5. Session filter (server and Bridge): gold, indices and oil only open new entries 11:00–21:59 Asia/Dubai; BTC/ETH are 24/7.
6. News filter: new entries are skipped 15 minutes before to 15 minutes after high-impact USD events from the ForexFactory weekly calendar (`https://nfs.faireconomy.media/ff_calendar_thisweek.json`). If the fetch fails, the engine logs a line and does not block entries.
7. AI Watcher on the VPS still uses `GEMINI_API_KEY` in `.env`. The Bridge built-in AI uses `InpGeminiApiKey` / `InpGeminiModel` on the EA (leave those inputs as they are).
