# Symbols the app is allowed to trade, with per-broker MT5 symbol names.
# Edit the broker names to match YOUR account's Market Watch (suffixes differ).
SYMBOLS = {
    "GOLD":   {"xm": "GOLD",   "exness": "XAUUSD", "pip": 0.1,  "spread": 0.55},
    "BTCUSD": {"xm": "BTCUSD", "exness": "BTCUSD", "pip": 1.0,  "spread": 30.0},
    "ETHUSD": {"xm": "ETHUSD", "exness": "ETHUSD", "pip": 0.1,  "spread": 3.0},
    "US100":  {"xm": "US100Cash", "exness": "USTEC", "pip": 1.0, "spread": 2.0},
    "US30":   {"xm": "US30Cash",  "exness": "US30",  "pip": 1.0, "spread": 4.0},
    "OILCash":{"xm": "OILCash", "exness": "USOIL", "pip": 0.01, "spread": 0.05},
}
TIMEFRAMES = ["1min", "5min", "15min", "1h", "4h", "1D"]
# Per-mode risk: (SL in ATR, TP in ATR). Small SL/TP for scalp/spike.
MODES = {
    "scalping":  {"sl": 0.8, "tp": 1.2},
    "normal":    {"sl": 1.5, "tp": 2.5},
    "sniper":    {"sl": 1.0, "tp": 3.0},
    "spike":     {"sl": 0.7, "tp": 1.4},
    "liquidity": {"sl": 1.2, "tp": 2.4},
}

# Session filter (Dubai time). Crypto is 24/7; gold, indices and oil trade 11:00–21:59.
SESSION_START_MIN = 11 * 60          # 11:00
SESSION_END_MIN   = 21 * 60 + 59     # 21:59
CRYPTO_PREFIXES   = ("BTC", "ETH")
NEWS_URL = "https://nfs.faireconomy.media/ff_calendar_thisweek.json"
NEWS_WINDOW_SEC = 15 * 60            # skip new entries 15 min before and after a high-impact USD event
