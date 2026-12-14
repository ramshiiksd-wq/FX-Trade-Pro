# FX Trade for Windows (stage 1)

Runs on the ASUS ROG Flow Z13 in its own Edge window (`Start FX Trade.bat`), touch or mouse. No install, no build.

- `engine.js`: the iPhone app's method rules ported line by line (NewStrategies / Confirmation / SetupLock / BridgeStream / signed order).
  Checked against the numpy reference: `node tests/windows/picks_js.js xm.csv DIR && python3 tests/picks/ref.py DIR` (15,420 signals, 0 differences).
- `app.js`: ntfy poll (EA ABARS candles), bar requests (same budget rules as the phone), methods ON / OFF + timeframe + version,
  Power + Auto Trade, signed MARKET orders to the EA, Signal log + CSV.
- `tests/windows/ui_test.py`: Chrome test with a fake ntfy: a signal becomes an order with a valid HMAC signature.
- `config.js` (not in git): ntfy URL, token, secret, only on the PC.

Stage 2-3: phone-style UI, Analyze + Auto Pick (analyze.js), Backtest + gate (backtest.js, seed.js = the XM M5 seed as base64).
Not yet: trading hours, Classic / Pro / Struct methods, settings copy from the phone.
