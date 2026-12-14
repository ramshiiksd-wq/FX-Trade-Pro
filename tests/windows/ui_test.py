"""Windows app UI test: loads windows/index.html in Chrome, feeds it XM candles as EA ABARS messages through a fake ntfy, turns a
method ON with Power + Auto Trade, and checks a signed order reaches ntfy with a valid HMAC. Usage: ui_test.py <bars_15.csv>"""
import sys, json, csv, hmac, hashlib, pathlib
from playwright.sync_api import sync_playwright
ROOT = pathlib.Path(__file__).resolve().parents[2]
rows = list(csv.DictReader(open(sys.argv[1])))
bars = [(int(float(r['open'])), float(r['o']), float(r['h']), float(r['l']), float(r['c'])) for r in rows]
SIG_OPEN = int(sys.argv[2]); TF = 15
k = next(i for i, b in enumerate(bars) if b[0] == SIG_OPEN)
win = bars[k - 299:k + 1]
def enc(tf, w):
    p0 = round(w[0][1] * 100); q = []; prev = None; t0 = w[0][0]; g = []
    for i, (t, o, h, l, c) in enumerate(w):
        O, H, L, C = round(o * 100), round(h * 100), round(l * 100), round(c * 100)
        if i > 0:
            steps = (t - w[i - 1][0]) / (tf * 60)
            if steps != 1: g += [i, steps]
        q += [(O - prev) if i else 0, H - O, O - L, C - O]; prev = C
    return {"tf": tf, "t0": t0, "p0": p0, "u": 1, "q": q, "g": g}
now = SIG_OPEN + TF * 60 + 120
msg = {"source": "MT5", "type": "ABARS", "symbol": "GOLDmicro", "t": now - 60, "bid": win[-1][4], "s": [enc(TF, win)]}
line = json.dumps({"id": "abc1", "time": now - 60, "event": "message", "topic": "t", "message": json.dumps(msg)})
SECRET = "testsecret"; orders = []
with sync_playwright() as pw:
    br = pw.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
    pg = br.new_page(viewport={"width": 1400, "height": 900})
    pg.clock.install(time=now)
    errors = []; pg.on("pageerror", lambda e: errors.append(str(e))); pg.on("dialog", lambda d: d.accept())
    def handle(route):
        r = route.request
        if r.method == "POST": orders.append(json.loads(r.post_data)); route.fulfill(status=200, body="{}")
        else: route.fulfill(status=200, body=line + "\n")
    pg.route("https://ntfy.test/**", handle)
    pg.add_init_script(f"localStorage.setItem('fx_settings', JSON.stringify({{webhook:'https://ntfy.test/topic', token:'', secret:'{SECRET}', accountType:'DEMO', symbol:'GOLDmicro', lot:0.1, maxSL:50, power:true, autoTrade:true, chartTF:15, gateOff:['{sys.argv[3]}']}}));"
                       f"localStorage.setItem('fx_methods', JSON.stringify({{{sys.argv[3]!r}: {{on:true, tf:15, variant:{sys.argv[4]}, maxPos:1}}}}));"
                       f"localStorage.setItem('fx_mem', JSON.stringify({{{(sys.argv[3] + '|15|' + sys.argv[4])!r}: {{pending:null, setup:null, lastTrigger:0, processed:{win[-2][0]}}}}}));")
    pg.goto((ROOT / "windows/index.html").as_uri())
    pg.wait_for_timeout(4000); pg.clock.run_for(2000); pg.wait_for_timeout(2000)
    pg.screenshot(path="/tmp/win_market.png")
    pg.click("#tabbar [data-p=signals]"); pg.wait_for_timeout(500); pg.screenshot(path="/tmp/win_signals.png")
    pg.click("#tabbar [data-p=chart]"); pg.wait_for_timeout(500); pg.screenshot(path="/tmp/win_chart.png")
    pg.click("#tabbar [data-p=analyze]"); pg.click("#atfs [data-tf='15']"); pg.click("#fill"); pg.wait_for_timeout(8000)
    pg.screenshot(path="/tmp/win_analyze.png", full_page=True)
    print("fill note:", pg.locator("#fillNote").inner_text()); print("leaders:", pg.locator("#leaders").inner_text()[:400])
    print("page errors:", errors)
    print("log rows:", pg.locator("#logList .res").count(), "|", pg.locator("#logList .res").first.inner_text() if pg.locator("#logList .res").count() else "")
    br.close()
analyze = [o for o in orders if o.get("action") == "ANALYZE"]; trades = [o for o in orders if o.get("action") in ("BUY", "SELL")]
print("bar requests:", len(analyze), "orders:", len(trades))
for o in trades:
    can = "|".join([o["id"], o["action"], o["symbol"], f"{o['volume']:.2f}", f"{o['entry']:.2f}", f"{o['stopLoss']:.2f}", f"{o['takeProfit']:.2f}", o["accountType"], str(o["ts"])])
    ok = hmac.new(SECRET.encode(), can.encode(), hashlib.sha256).hexdigest() == o["sig"]
    print(json.dumps(o)); print("signature valid:", ok)
assert trades and all(hmac.new(SECRET.encode(), "|".join([o["id"], o["action"], o["symbol"], f"{o['volume']:.2f}", f"{o['entry']:.2f}", f"{o['stopLoss']:.2f}", f"{o['takeProfit']:.2f}", o["accountType"], str(o["ts"])]).encode(), hashlib.sha256).hexdigest() == o["sig"] for o in trades)
assert not errors
print("UI TEST OK")
