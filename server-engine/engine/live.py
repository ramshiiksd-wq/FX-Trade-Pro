"""Live VPS engine: bars from the MT5 feeder EA -> signals -> signed orders to the existing GoldPro EA over ntfy."""
import hashlib, hmac, json, os, re, threading, time, uuid, urllib.request
from datetime import datetime, timezone, timedelta
from http.server import BaseHTTPRequestHandler, HTTPServer
import numpy as np, pandas as pd
from .config import MODES, SYMBOLS, SESSION_START_MIN, SESSION_END_MIN, CRYPTO_PREFIXES, NEWS_URL, NEWS_WINDOW_SEC
from .indicators import atr, ema
from .strategies import STRATEGIES
from .backtest import resample

ENV = lambda k, d="": os.environ.get(k, d)
NTFY_URL, SECRET = ENV("NTFY_URL"), ENV("SECRET")          # same topic URL + HMAC secret as the app and EA
ALERT_URL = ENV("ALERT_URL")                              # optional 2nd ntfy topic for phone push notifications
AI_KEY, AI_MODEL = ENV("GEMINI_API_KEY"), ENV("GEMINI_MODEL", "gemini-3.5-flash-lite")
AI_SL, AI_TP = float(ENV("AI_SL_ATR", "1.2")), float(ENV("AI_TP_ATR", "2.0"))
ACCOUNT, LOGIN, SERVER = ENV("ACCOUNT_TYPE", "DEMO"), ENV("MT5_LOGIN", "0"), ENV("MT5_SERVER", "")
DRY_RUN = ENV("DRY_RUN", "1") != "0"                      # 1 = print orders only (default, safe)
MAX_ORDERS_DAY = int(ENV("MAX_ORDERS_DAY", "20"))         # per pair
COOLDOWN_BARS = int(ENV("COOLDOWN_BARS", "3"))
TF_MIN = {"1min": 1, "5min": 5, "15min": 15, "1h": 60, "4h": 240, "1D": 1440}

state = dict(minConf=80, power=0, pairs={}, bars={}, quotes={}, specs={}, last_bar={}, last_order={}, count={}, day="")
lock = threading.Lock()

_news_events = []       # unix timestamps of high-impact USD events
_news_fetched = 0.0
_news_lock = threading.Lock()

def sign(canonical):
    return hmac.new(SECRET.encode(), canonical.encode(), hashlib.sha256).hexdigest()

def verify_config(msg):
    pairs = ",".join(f"{p['p']}:{p['b']}:{int(p['on'])}:{p['mode']}:{p['tf']}:{float(p['lot']):.2f}:{int(p.get('ai', 0))}" for p in msg["pairs"])
    canonical = f"PAIRS_CONFIG|{int(msg['power'])}|{int(msg.get('minConf', 80))}|{pairs}|{int(msg['ts'])}"
    return hmac.compare_digest(sign(canonical), msg.get("sig", "")) and abs(time.time() - int(msg["ts"])) < 86400 * 7

def build_order(side, symbol, lot, entry, sl, tp, tf_tag, tag="", max_positions=None):
    oid, ts = str(uuid.uuid4()), int(time.time())
    # Canonical string must match the app/EA exactly (MARKET orders add nothing extra).
    canonical = f"{oid}|{side}|{symbol}|{lot:.2f}|{entry:.2f}|{sl:.2f}|{tp:.2f}|{ACCOUNT}|{ts}"
    order = {"id": oid, "login": LOGIN, "server": SERVER, "timeframe": tf_tag, "action": side, "symbol": symbol,
            "volume": lot, "entry": round(entry, 2), "stopLoss": round(sl, 2), "takeProfit": round(tp, 2),
            "accountType": ACCOUNT, "entryType": "MARKET", "ts": ts, "sig": sign(canonical)}
    # tag is not part of the HMAC. R = strategy auto, A = AI Watcher (separate EA comments so they don't block each other).
    if tag:
        order["tag"] = tag
    if tag == "A":
        try:
            cap = int(max_positions) if max_positions is not None else 2
        except (TypeError, ValueError):
            cap = 2
        order["maxPositions"] = min(max(cap, 1), 4)
    return order

def post(url, body, headers):
    req = urllib.request.Request(url, data=body, headers=headers, method="POST")
    return urllib.request.urlopen(req, timeout=10).status

def alert(title, text):
    if ALERT_URL:
        try: post(ALERT_URL, text.encode(), {"Title": title, "Priority": "high"})
        except Exception as e: print("alert failed:", e)

def is_crypto(symbol):
    u = str(symbol).upper()
    return any(p in u for p in CRYPTO_PREFIXES)

def in_session(symbol, now=None):
    """Gold and indices: 11:00–21:59 Asia/Dubai. Crypto: 24/7."""
    if is_crypto(symbol):
        return True
    now = now or time.time()
    dubai = timezone(timedelta(hours=4))
    t = datetime.fromtimestamp(now, tz=dubai)
    minutes = t.hour * 60 + t.minute
    return SESSION_START_MIN <= minutes <= SESSION_END_MIN

def _parse_ff_date(value):
    if value is None:
        return None
    if isinstance(value, (int, float)):
        return float(value)
    s = str(value).strip()
    if not s:
        return None
    s = s.replace("Z", "+00:00")
    try:
        dt = datetime.fromisoformat(s)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.timestamp()
    except ValueError:
        pass
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S"):
        try:
            return datetime.strptime(s[:19], fmt).replace(tzinfo=timezone.utc).timestamp()
        except ValueError:
            continue
    return None

def refresh_news(now=None):
    """Fetch this week's ForexFactory calendar. Fail open: on error, keep the last list and log a line."""
    global _news_events, _news_fetched
    now = now or time.time()
    with _news_lock:
        if now - _news_fetched < 30 * 60 and _news_fetched > 0:
            return
        _news_fetched = now
    try:
        raw = urllib.request.urlopen(NEWS_URL, timeout=10).read()
        data = json.loads(raw)
        if isinstance(data, dict):
            data = data.get("events") or data.get("calendar") or []
        ev = []
        for item in data:
            if not isinstance(item, dict):
                continue
            country = str(item.get("country") or item.get("currency") or item.get("ccy") or "").upper()
            impact = str(item.get("impact") or item.get("impactTitle") or item.get("volatility") or "").lower()
            if country != "USD":
                continue
            if "high" not in impact:
                continue
            ts = _parse_ff_date(item.get("date") or item.get("datetime") or item.get("time"))
            if ts:
                ev.append(ts)
        with _news_lock:
            _news_events = ev
        print(f"news calendar: {len(ev)} high-impact USD events")
    except Exception as e:
        print("news calendar fetch failed, entries not blocked:", e)

def in_news_blackout(now=None):
    now = now or time.time()
    with _news_lock:
        events = list(_news_events)
    for ts in events:
        if (ts - NEWS_WINDOW_SEC) <= now <= (ts + NEWS_WINDOW_SEC):
            return True
    return False

def live_spread(pair_key, broker_sym):
    """Live spread from the feeder if available, else the config default."""
    with lock:
        spec = state["specs"].get(broker_sym) or {}
        sp = float(spec.get("spread") or 0)
        if sp > 0:
            return sp
        q = state["quotes"].get(broker_sym)
    if q:
        bid, ask = q[0], q[1]
        if ask >= bid > 0:
            return ask - bid
    return float(SYMBOLS.get(pair_key, {}).get("spread", 0))

def evaluate_closed(d, mode):
    """Rule signal on the last CLOSED bar of the resampled frame d (forming bar already removed)."""
    sig = STRATEGIES[mode](d).iloc[-1]
    a = atr(d).iloc[-1]
    if sig == 0 or np.isnan(a): return None
    return int(sig), float(a)

def ask_gemini(prompt):
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{AI_MODEL}:generateContent?key={AI_KEY}"
    body = {"contents": [{"parts": [{"text": prompt}]}],
            "generationConfig": {"temperature": 0.2, "responseMimeType": "application/json"}}
    req = urllib.request.Request(url, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}, method="POST")
    raw = json.loads(urllib.request.urlopen(req, timeout=20).read())
    try:
        text = raw["candidates"][0]["content"]["parts"][0]["text"]
    except (KeyError, IndexError, TypeError) as e:
        print("AI PARSE FAIL:", e)
        return None
    if not isinstance(text, str):
        print("AI PARSE FAIL: missing text")
        return None
    text = text.strip()
    if text.startswith("```"):
        text = re.sub(r"^```(?:json)?\s*", "", text, flags=re.IGNORECASE)
        text = re.sub(r"\s*```$", "", text)
    try:
        return json.loads(text)
    except Exception as e:
        print("AI PARSE FAIL:", e)
        return None

def ai_prompt(d, symbol, tf):
    from .indicators import rsi
    c = d.close
    last = d.iloc[-30:]
    rows = "\n".join(f"{r.open:.2f},{r.high:.2f},{r.low:.2f},{r.close:.2f}" for r in last.itertuples())
    return (f"You are a cautious trading analyst. Symbol {symbol}, timeframe {tf}. Last 30 closed candles (open,high,low,close), oldest first:\n{rows}\n"
            f"EMA20 {ema(c,20).iloc[-1]:.2f}, EMA50 {ema(c,50).iloc[-1]:.2f}, EMA200 {ema(c,200).iloc[-1]:.2f}, "
            f"RSI14 {rsi(c,14).iloc[-1]:.1f}, ATR14 {atr(d).iloc[-1]:.2f}.\n"
            'Answer ONLY JSON: {"action":"BUY"|"SELL"|"NONE","confidence":0-100,"reason":"short"}. Use NONE unless the setup is clear.')

def ai_decide(d, p, min_conf):
    """Returns (side, atr) when the AI wants a trade with enough confidence and trend agreement, else None."""
    if len(d) < 210: return None
    try:
        out = ask_gemini(ai_prompt(d, p["p"], p["tf"]))
    except Exception as e:
        print("AI error:", e); return None
    if not isinstance(out, dict):
        print("AI PARSE FAIL")
        return None
    act, conf = str(out.get("action", "NONE")).upper(), float(out.get("confidence", 0))
    print(f"AI {p['p']} {p['tf']}: {act} {conf:.0f}% - {str(out.get('reason', ''))[:80]}")
    if act not in ("BUY", "SELL") or conf < min_conf: return None
    e50 = ema(d.close, 50).iloc[-1]
    e200 = ema(d.close, 200).iloc[-1]
    if pd.isna(e50) or pd.isna(e200) or e50 == 0 or e200 == 0:
        print(f"AI {p['p']} skipped: no M15/frame EMA50/200 trend")
        return None
    if act == "BUY" and not (e50 > e200):
        print(f"AI {p['p']} skipped: trend disagreement (want BUY, EMA50 {e50:.2f} vs EMA200 {e200:.2f})")
        return None
    if act == "SELL" and not (e50 < e200):
        print(f"AI {p['p']} skipped: trend disagreement (want SELL, EMA50 {e50:.2f} vs EMA200 {e200:.2f})")
        return None
    a = float(atr(d).iloc[-1])
    return (1 if act == "BUY" else -1), a

def tick(now=None):
    now = now or time.time()
    day = time.strftime("%Y-%m-%d", time.gmtime(now))
    refresh_news(now)
    news_block = in_news_blackout(now)
    with lock:
        if state["day"] != day: state["day"], state["count"] = day, {}
        if not state["power"]: return []
        minc = state["minConf"]
        work = [(k, dict(p), state["bars"].get(p["b"]), state["quotes"].get(p["b"]))
                for k, p in state["pairs"].items() if p["p"] in SYMBOLS and (p["on"] or p.get("ai"))]
    sent = []
    for key, p, df, q in work:                       # slow AI calls happen outside the lock
        if df is None or q is None: continue
        if not in_session(p["p"], now):
            continue
        if news_block:
            print(f"skip {p['p']} entry, high-impact USD news window")
            continue
        d = resample(df, p["tf"])
        if len(d) < 60: continue
        d = d.iloc[:-1]                              # drop the forming bar
        bar_t = d.index[-1]
        with lock:
            if state["last_bar"].get(key) == bar_t: continue     # one check per closed bar
            state["last_bar"][key] = bar_t
        cands = []
        if p["on"] and p["mode"] in MODES:
            r = evaluate_closed(d, p["mode"])
            if r: cands.append((r[0], r[1], MODES[p["mode"]], "R", p["mode"]))
        if p.get("ai") and AI_KEY:
            r = ai_decide(d, p, minc)
            if r: cands.append((r[0], r[1], {"sl": AI_SL, "tp": AI_TP}, "A", "AI"))
        # Both modes may send on the same bar. Cooldown and daily cap are per mode so they don't block each other.
        for side, a, m, tag, src in cands:
            mode_key = f"{key}|{tag}"
            with lock:
                tfm = TF_MIN.get(p["tf"], 15)
                if now - state["last_order"].get(mode_key, 0) < COOLDOWN_BARS * tfm * 60: continue
                if state["count"].get(mode_key, 0) >= MAX_ORDERS_DAY: continue
                state["last_order"][mode_key] = now
                state["count"][mode_key] = state["count"].get(mode_key, 0) + 1
            bid, ask = q[0], q[1]
            entry = ask if side > 0 else bid
            sl, tp = entry - side * m["sl"] * a, entry + side * m["tp"] * a
            name = "BUY" if side > 0 else "SELL"
            ai_max = p.get("aiMax", p.get("aiMaxPositions", 2))
            order = build_order(name, p["b"], float(p["lot"]), entry, sl, tp, p["tf"], tag=tag,
                                max_positions=ai_max if tag == "A" else None)
            spr = live_spread(p["p"], p["b"])
            text = f"{name} {p['p']} [{src}] {p['tf']}  entry {entry:.2f}  SL {sl:.2f}  TP {tp:.2f}  spread {spr:.2f}"
            print(("[DRY RUN] " if DRY_RUN else "") + text)
            if not DRY_RUN and NTFY_URL:
                try: post(NTFY_URL, json.dumps(order).encode(), {"Title": "VPS order", "Priority": "high", "Content-Type": "application/json"})
                except Exception as e: print("order send failed:", e)
            alert(f"{name} {p['p']}", text)
            sent.append(order)
    return sent

def poll_config():
    """Reads PAIRS_CONFIG messages from the ntfy topic (latest valid one wins)."""
    since = "10m"
    while True:
        try:
            raw = urllib.request.urlopen(f"{NTFY_URL}/json?poll=1&since={since}", timeout=15).read().decode()
            for line in raw.splitlines():
                m = json.loads(line)
                if m.get("event") != "message": continue
                since = m.get("id", since)
                try: msg = json.loads(m.get("message", "{}"))
                except Exception: continue
                if msg.get("action") == "PAIRS_CONFIG" and verify_config(msg):
                    with lock:
                        state["power"] = int(msg["power"])
                        state["minConf"] = int(msg.get("minConf", 80))
                        state["pairs"] = {p["p"]: {**p, "on": int(p["on"])} for p in msg["pairs"]}
                    print("config updated, power", state["power"],
                          "on", [k for k, v in state["pairs"].items() if v["on"]],
                          "ai", [k for k, v in state["pairs"].items() if v.get("ai")])
        except Exception as e:
            print("config poll error:", e)
        time.sleep(5)

class Feed(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            msg = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            rows = pd.DataFrame(msg["bars"], columns=["time", "open", "high", "low", "close"])
            rows["time"] = pd.to_datetime(rows["time"], unit="s")
            rows = rows.set_index("time")
            bid, ask = float(msg["bid"]), float(msg["ask"])
            spread = float(msg.get("spread") or 0)
            if spread <= 0 and ask >= bid > 0:
                spread = ask - bid
            spec = {
                "spread": spread,
                "lotMin": float(msg.get("lotMin") or 0),
                "lotStep": float(msg.get("lotStep") or 0),
                "lotMax": float(msg.get("lotMax") or 0),
            }
            with lock:
                old = state["bars"].get(msg["sym"])
                df = rows if old is None else pd.concat([old, rows])
                df = df[~df.index.duplicated(keep="last")].sort_index().iloc[-12000:]
                state["bars"][msg["sym"]] = df
                state["quotes"][msg["sym"]] = (bid, ask)
                state["specs"][msg["sym"]] = spec
            self.send_response(200)
        except Exception as e:
            print("feed error:", e); self.send_response(400)
        self.end_headers()
    def log_message(self, *a): pass

def main():
    if not NTFY_URL or not SECRET: raise SystemExit("Set NTFY_URL and SECRET (same values as the app Connect tab).")
    threading.Thread(target=poll_config, daemon=True).start()
    threading.Thread(target=lambda: HTTPServer(("127.0.0.1", 8765), Feed).serve_forever(), daemon=True).start()
    refresh_news()
    print("engine running. DRY_RUN =", DRY_RUN, "| power OFF until the app sends config")
    while True:
        tick(); time.sleep(2)
