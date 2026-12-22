# FX Trade for Windows

The phone app itself: `core/build_core.py` takes `Sources/*.swift` with a few text changes, and they are compiled to WebAssembly with
`core/Platform.swift` (iOS services), `core/UI.swift` (SwiftUI drawn as HTML), `core/Host.swift` (messages in / out) and `core/jobs.c` (tasks).

- Build: Swift 6.2.3 + its wasm SDK, see `core/build.sh`; then `scripts/pack_windows.py core.wasm.gz OUT`. `core1.js` / `core2.js` (27 MB) are not in git.
- `fxcore.js`: network, timers, time zones. `page.js`: window, storage (IndexedDB), VIEW / TRADE. Two workers: the app, and a second copy for backtests.
- VIEW ONLY (default) lets only the read requests ANALYZE, BTHIST and TRADEHIST out (checked in the worker).
- Int is 32 bits in the browser: no milliseconds or other numbers above 2,147,483,647 in an `Int`.
- Tests: `tests/windows/core_node.js`, `tests/windows/app_test.py`. `config.js` (address, token, secret) is only on the PC, never in the core.
