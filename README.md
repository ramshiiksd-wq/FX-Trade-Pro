# XAU Gold Pro / FX Trade 4.1.2

- **New in 4.1.2 / Bridge v3.50:** BUY limit orders fixed (they now sit at the signal price on the ask side), limit pullback and expiry set from the app.

- **New in 4.1.0 / Bridge v3.49:** LEVEL SCALPER (tag P) inside the EA with its own card on the Signals tab: stop orders before unbroken highs / lows (5M-Daily or Mixed levels), fast trailing stop, live-tick self-check. Test it in MT5 Strategy Tester ("Every tick based on real ticks") and on demo first.

- **New in 4.0.0 / Bridge v3.48:** BACKTEST PICKS (11 strategies from the fresh 2023-2026 backtest, each with its own ON/OFF, version picker and EA break-even), Gemini fix + "Test Gemini on the EA" button. See `BACKTEST_PICKS.md` and `CHANGES.md`.

- App (SwiftUI, iPhone 17 Pro Max): `Sources/`, `Widget/`, `project.yml`. Push to GitHub; Actions builds the IPA (`.github/workflows/build-ipa.yml`).
- MT5 bridge EA (v3.50): `XAUGoldPro_Bridge_v3.mq5` (copy to MQL5/Experts, compile with F7, attach to **one** chart — any symbol is fine; the EA runs on a timer and resolves gold itself). Version 3.38 is gold-only (and protects the ntfy.sh 250 messages/day cap: one publish gate, 429 pause, `InpPublishBudget`): no new trades on BTCUSD, ETHUSD, US100, US30 or OILCash. The Connect tab's MT5 symbol picker is GOLD, GOLDmicro, GOLD24-7 and XAUUSD (plus a current broker suffix of those). Symbol and lot are sent on AI_CONFIG and used for gold Strategy (tag R) and AI (tag A). Gold enable is `goldTrading` on AI_CONFIG plus `InpGoldTradingEnabled`. The app has a **Pro** tab (3.2.16) with seven strategies (ICT Silver Bullet, ICT Unicorn, Turtle Soup, AMD, Wyckoff, QM, SMC), each with its own toggle, all OFF by default; they send orders with tag X and can also be chosen by the AI (tags I U T D W M C). Signals AI WATCHER 24/7 (v3.33) decides with fixed back-tested rules on a selectable timeframe (default 4H, "AI alerts only" ON by default) instead of the M5 Gemini watcher; the new Breakout mode (3.2.20, Donchian 20) sends orders with tag H; the Small Trend mode (3.2.23, v3.36) sends orders with tag E; Level Bounce (3.2.24, v3.37, small 5M/15M support/resistance bounces) runs inside the EA like the AI watcher and uses tag G. Last-saved Strategy auto is sent as unsigned `goldStrategy` with `goldMode` / `goldTf` from Signals (no Pairs tab).
- Optional VPS Python engine (only if you still want the old multi-pair process): `server-engine/` (see `server-engine/README_VPS.md`). The app no longer publishes PAIRS_CONFIG. The Bridge has no `InpPairsEngine` input and does not open non-gold trades.
- What changed in this version: `CHANGES.md`.

Keep this repository PRIVATE: the app and EA contain your webhook topic and secret.
