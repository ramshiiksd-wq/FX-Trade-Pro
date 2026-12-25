"""Opens the packed Windows app in Chrome with a fake ntfy + EA (real XM candles moved to this week) and walks through every tab, VIEW / TRADE, a settings copy, a
backtest step and signed orders. Usage: app_test.py <packed folder> <xm.csv> <shots folder>"""
import sys, json, csv, time, hmac, hashlib, pathlib, bisect, datetime, base64
from playwright.sync_api import sync_playwright
APP, CSV, OUT = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3]); OUT.mkdir(exist_ok=True)
SECRET, URL = 'testsecret', 'https://ntfy.test/topic'
from zoneinfo import ZoneInfo
def utc(d, t): return (datetime.datetime.strptime(d + t, '%Y.%m.%d%H:%M:%S') - datetime.timedelta(hours=7)).replace(tzinfo=ZoneInfo('America/New_York')).timestamp()     # server = New York + 7 h
rows = [(utc(r[0], r[1]),) + tuple(map(float, r[2:6])) for r in csv.reader(open(CSV), delimiter='\t') if r[0][:1].isdigit()]
T = [r[0] for r in rows]; now = time.time(); wk = 7 * 86400
shift = next(k for k in range(1, 300) if now + 3600 - k * wk < T[-1]) * wk
def m5(): return rows[:bisect.bisect_right(T, time.time() - shift - 300)]
def bars(tf, n=400):
    out = []
    for t, o, h, l, c in m5()[-(n + 5) * tf // 5 - 400:]:
        b = t - t % (tf * 60)
        if out and out[-1][0] == b: x = out[-1]; x[2] = max(x[2], h); x[3] = min(x[3], l); x[4] = c
        else: out.append([b, o, h, l, c])
    return [x for x in out if x[0] + tf * 60 <= time.time() - shift][-n:]
def enc(tf):
    w = bars(tf); p0 = round(w[0][1] * 100); q = []; g = []; prev = None
    for i, (t, o, h, l, c) in enumerate(w):
        O, H, L, C = (round(x * 100) for x in (o, h, l, c))
        if i:
            s = round((t - w[i - 1][0]) / (tf * 60))
            if s != 1: g += [i, s]
        q += [(O - prev) if i else 0, H - O, O - L, C - O]; prev = C
    return {'tf': tf, 't0': int(w[0][0] + shift), 'p0': p0, 'u': 1, 'q': q, 'g': g}
msgs, posts, seq = [], [], [0]
def pub(m): seq[0] += 1; msgs.append(json.dumps({'id': f'm{seq[0]}', 'time': int(time.time()), 'event': 'message', 'topic': 't', 'message': m if isinstance(m, str) else json.dumps(m)}))
def ea(body):
    if body.get('action') == 'ANALYZE':
        for i, tf in enumerate([5, 15, 30, 60, 240]):
            if body['mask'] >> i & 1: pub({'source': 'MT5', 'type': 'ABARS', 'symbol': 'GOLD', 't': int(time.time()), 'bid': m5()[-1][4], 'ask': m5()[-1][4] + .3, 's': [enc(tf)]})
RSS = f'<rss><channel><item><title>Houthi attack in the Red Sea lifts gold</title><link>https://x.y/1</link><pubDate>{datetime.datetime.now(datetime.timezone.utc):%Y-%m-%d %H:%M:%S}</pubDate></item></channel></rss>'
HELPER = len(sys.argv) > 4      # a real helper is running: test it, too
def check_key(r):
    if r.headers.get('x-fx') != SECRET: raise SystemExit('helper key missing')
def handle(route):
    r = route.request; h = {'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*'}
    if r.method == 'OPTIONS': return route.fulfill(status=200, headers=h)
    if r.method == 'POST' and ':48233' not in r.url: return route.fulfill(status=403, body='{"error":"blocked"}')      # as ntfy does with web pages since Dec 2026
    if r.method == 'POST' and '/ping' in r.url: return route.fulfill(status=200, headers=h, body='')
    if r.method == 'POST': check_key(r); b = json.loads(r.post_data); posts.append(b); ea(b); return route.fulfill(status=200, headers=h, body='{}')
    since = r.url.split('since=')[-1]; k = next((i + 1 for i, m in enumerate(msgs) if json.loads(m)['id'] == since), 0)
    route.fulfill(status=200, headers=h, body='\n'.join(msgs[k:]))
def check(ok, what): print(('ok   ' if ok else 'FAIL ') + what); global bad; bad += not ok
bad = 0
with sync_playwright() as pw:
    ctx = pw.chromium.launch_persistent_context(str(OUT / 'profile'), executable_path='/usr/bin/google-chrome', args=['--no-sandbox'], viewport={'width': 1400, 'height': 900})
    ctx.route(lambda u: u.startswith('http'), lambda r: handle(r) if 'ntfy.test' in r.request.url or ':48233' in r.request.url else (r.fulfill(status=200, headers={'access-control-allow-origin': '*'}, body=RSS) if 'localhost' in r.request.url and 'investing' in r.request.url else r.abort()))
    (APP / 'config.js').write_text(f"window.FX_CONFIG={{webhook:'{URL}',token:'tk_test',secret:'{SECRET}'}};")
    pg = ctx.new_page(); errors = []; pg.on('pageerror', lambda e: errors.append(str(e)) if 'TradingView' not in str(e) else None); pg.on('console', lambda m: (print('  console:', m.text[:300]) if m.type in ('error',) and 'ERR_FAILED' not in m.text else None)); pg.on('dialog', lambda d: d.accept())
    pg.add_init_script("window.FX_TEST=1; if(!localStorage.fx_settings) localStorage.setItem('fx_settings', JSON.stringify({symbol:'GOLD',lot:0.01,accountType:'DEMO'}));")
    t0 = time.time(); pg.goto((APP / 'index.html').as_uri()); pg.wait_for_selector('.tabs', timeout=60000); print('open in %.1f s' % (time.time() - t0))
    pg.wait_for_timeout(9000)
    def tab(n): pg.click(f'.tabs button[title={n}]'); pg.wait_for_timeout(1500)
    size = {}
    for n in ['Market', 'Signals', 'Connect', 'Pro', 'Backtest', 'News', 'Chart', 'Against', 'Analyze']:
        tab(n); size[n] = len(pg.inner_text('#app'))
        if n == 'Analyze': pg.wait_for_function("/Source: MT5 GOLD/.test(document.querySelector('#app').innerText)", timeout=150000); pg.wait_for_timeout(4000)
        pg.screenshot(path=str(OUT / f'{n}.png'), full_page=n not in ('Chart',))
    print('text per tab', size); check(all(v > 150 for k, v in size.items() if k != 'Chart'), 'every tab has content')
    acts = {}
    for p in posts: k = p.get('action') or p.get('type'); acts[k] = acts.get(k, 0) + 1
    print('sent on VIEW:', acts); check(set(acts) <= {'ANALYZE', 'BTHIST', 'TRADEHIST'}, 'VIEW sends only read requests')
    check('MT5 GOLD' in pg.inner_text('#app'), 'Analyze uses the MT5 candles')
    fr = [f for f in pg.frames if 'analyze-chart' in f.url]; check(bool(fr) and fr[0].evaluate("document.getElementById('empty').style.display") == 'none', 'Analyze chart drawn')
    tab('News'); check('Houthi attack' in pg.inner_text('#app'), 'headline with a Middle East word shown'); check('jobless claims' in pg.inner_text('#app').lower() and 'Alert 15 minutes' in pg.inner_text('#app'), 'small releases + alert switch')
    # settings copy from the phone
    vals = {'at_on': {'b': True}, 'at_wide': {'b': False}, 'mt5_lot_size': {'d': 0.02}, 'at_allow_volumeSpike_5': {'b': True}, 'hours_mode_8': {'i': 1}, 'mt5_webhook_secret': {'s': 'evil'}, 'mt5_auto_trade_active': {'b': True}}
    for st in ['trendMove', 'hlLh', 'engulfing', 'pullScalp', 'momThrust', 'srBounce', 'insideBar', 'breakRetest', 'donchian96', 'aiWatcher', 'smallTrend', 'breakout', 'fvgCE', 'momentum', 'simpleBreakout']:
        for tf in (5, 15, 30, 60, 240): vals[f'at_allow_{st}_{tf}'] = {'b': True}
    b = base64.b64encode(json.dumps(vals).encode()).decode(); parts = [b[i:i + 2900] for i in range(0, len(b), 2900)]; ts = int(time.time())
    def cfg(i, d, sec): return {'source': 'APP', 'type': 'APPCFG', 'id': 'C1', 'i': i, 'n': len(parts), 'ts': ts, 'd': d, 'sig': hmac.new(sec.encode(), f'APPCFG|C1|{i}|{len(parts)}|{ts}|{d}'.encode(), hashlib.sha256).hexdigest()}
    for i, d in enumerate(parts): pub(cfg(i, d, 'wrong'))
    pg.wait_for_timeout(17000); D = lambda k: pg.evaluate(f"store.defaults[{k!r}]")
    check(D('at_on') is None, 'settings with a wrong signature are refused')
    for i, d in enumerate(parts): pub(cfg(i, d, SECRET))
    pg.wait_for_timeout(24000); pg.wait_for_selector('.tabs', timeout=60000)
    check(D('at_on') == {'b': True} and D('mt5_lot_size') == {'d': 0.02} and D('hours_mode_8') == {'i': 1}, 'signed settings taken over and kept after the restart')
    check((D('mt5_webhook_secret') or {}).get('s') == SECRET and not (D('mt5_auto_trade_active') or {}).get('b'), 'secret and Auto Trade cannot be changed by a copy')
    # TRADE: Auto Trade ON -> the wait for a confirmed signal (candles are real, so a signal comes when a method confirms)
    pg.click('#mode'); check('TRADE' in pg.inner_text('#mode'), 'TRADE after the question')
    n0 = len(posts); main = "main.postMessage"
    pg.evaluate(main + "({op:'set',k:'mt5_auto_trade_active',v:{b:true}})"); tab('Analyze')
    for _ in range(40):
        if any(p.get('action') == 'AI_CONFIG' for p in posts[n0:]): break
        pg.wait_for_timeout(1000)
    print('  sent on TRADE:', [(p.get('action'), p.get('mask')) for p in posts[n0:]])
    cfgs = [p for p in posts[n0:] if p.get('action') == 'AI_CONFIG']
    c = cfgs[-1] if cfgs else {}
    check(bool(c) and hmac.new(SECRET.encode(), f"AI_CONFIG|{1 if c['enabled'] else 0}|{c['minConf']}|{c['layers']}|{c['entryType']}|{c['ts']}".encode(), hashlib.sha256).hexdigest() == c.get('sig'), 'EA settings message signed')
    pg.screenshot(path=str(OUT / 'Trade.png'), full_page=True)
    # Windows-only Against tab: ON turns Analyze Trade OFF, and the other way round
    tab('Against'); txt = pg.inner_text('#app'); check('AGAINST TRADE (OPPOSITE) OFF' in txt and 'AFTER FAILURE OFF' in txt and 'Fully opposite' in txt, 'Against tab starts OFF')
    sw = pg.locator('.sw').first; n1 = len(posts); pg.evaluate(main + "({op:'set',k:'nw_on',v:{b:true}})"); sw.click(); pg.wait_for_timeout(1500)
    check(D('ag_on') == {'b': True} and D('at_on') == {'b': False} and 'AGAINST TRADE (OPPOSITE) ON' in pg.inner_text('#app'), 'Against ON switches Analyze Trade OFF')
    pg.wait_for_timeout(9000); q = [p for p in posts[n1:] if p.get('action') == 'AI_CONFIG']; q = q[-1] if q else {}
    print('  EA told:', len(posts) - n1, {k: q.get(k) for k in ('nwOn', 'lbOn', 'scOn', 'afOn', 'goldStrategy', 'aiAlertsOnly')} if q else None)
    check(bool(q) and not any(q.get(k) for k in ('nwOn', 'lbOn', 'scOn', 'afOn', 'goldStrategy')) and q.get('aiAlertsOnly'), 'Against ON: the EA is told to stop its own methods')
    pg.screenshot(path=str(OUT / 'AgainstOn.png'), full_page=True)
    n2 = len(posts); pg.locator('.sw').first.click(); pg.wait_for_timeout(9000); q = [p for p in posts[n2:] if p.get('action') == 'AI_CONFIG']; check(bool(q) and not q[-1].get('aiAlertsOnly'), 'Against OFF reaches the EA at once')
    pg.evaluate(main + "({op:'set',k:'at_on',v:{b:true}})"); pg.wait_for_timeout(1500); n1 = len(posts)
    pg.locator('.h', has_text='AFTER FAILURE OFF').locator('.sw').last.click(); pg.wait_for_timeout(9000); q = [p for p in posts[n1:] if p.get('action') == 'AI_CONFIG']; q = q[-1] if q else {}
    check(D('ag_fail_on') == {'b': True} and D('at_on') == {'b': False} and D('ag_on') == {'b': False}, 'After failure has its own switch and turns Analyze Trade OFF'); print('  EA told:', [(p.get('action'), p.get('mask')) for p in posts[n1:]]); check(bool(q) and not q.get('nwOn') and q.get('aiAlertsOnly'), 'After failure ON: the EA stops its own methods')
    txt = pg.inner_text('#app'); check('AFTER FAILURE: METHODS THAT MAY TRADE' in txt and 'WAITING FOR A FAILURE' in txt, 'After failure view'); pg.screenshot(path=str(OUT / 'Fail.png'), full_page=True); pg.locator('button', has_text='Opposite').last.click()
    pg.locator('.h', has_text='SAME TIME AGAINST OFF').locator('.sw').last.click(); pg.wait_for_timeout(3000); txt = pg.inner_text('#app')
    check(D('ag_now_on') == {'b': True} and D('at_on') == {'b': False} and 'SAME TIME AGAINST ON' in txt and 'SAME TIME: METHODS THAT MAY TRADE' in txt and 'the breakout is false' in txt, 'Same time has its own switch and view'); pg.screenshot(path=str(OUT / 'Now.png'), full_page=True)
    pg.evaluate(main + "({op:'set',k:'at_on',v:{b:true}})"); pg.locator('button', has_text='Opposite').last.click()
    row = lambda i, st, pnl, ago, tf: dict(id=f'x|{tf}|{i}|1', method='engulfing', title='Engulfing Candle', tf=tf, tag='9', side=-1, entry=3700.0, sl=3710.0, tp=3695.0, at=time.time() - ago - 900, state=st, runaway=0, startAt=0, endedAt=time.time() - ago, pnl=pnl, order='SENT', mirror=False)
    seed = [row(1, 'TP', 4.6, 0, 5), row(2, 'SL', -10.4, 0, 15), row(3, 'TP', 4.6, 86400, 5), row(4, 'TP', 4.6, 86400, 30), row(5, 'SL', -10.4, 2 * 86400, 60)]
    pg.evaluate("v => { const m={op:'set',k:'against_log_v1',v:{u:v}}; store.defaults.against_log_v1={u:v}; main.postMessage(m); }", json.dumps(seed)); pg.wait_for_timeout(2500); pg.reload(); pg.wait_for_selector('.tabs', timeout=60000); pg.wait_for_timeout(6000)
    tab('Against'); txt = pg.inner_text('#app').replace('\n', ' '); check('DAY BY DAY' in txt and txt.count(' TP ') > 5 and '100%' in txt, 'day by day results')
    pg.locator('button', has_text='100%').first.click(); pg.wait_for_timeout(1200); t2 = pg.inner_text('#app').replace('\n', ' '); check('Net +$9.20' in t2, 'a tapped day shows its own signals and net'); check('2 opened' in t2 and 'Engulfing Candle 30M 1 opened 1 TP 0 SL +$4.60' in t2, 'the day shows how many opened, setup by setup'); pg.screenshot(path=str(OUT / 'AgainstDays.png'), full_page=True)
    ops = [dict(row(10 + i, 'OPEN', 0, 0, 15), title=n, side=sd, entry=px, sl=px - sd * 12, tp=px + sd * d, at=time.time() - 3600 * (1 + i), startAt=time.time()) for i, (n, sd, d) in enumerate([('Break & Retest', 1, 6), ('Higher-Low / Lower-High', 1, 4), ('Engulfing Candle', 1, 5), ('Momentum', -1, 7)]) for px in [m5()[-1][4]]]
    pg.evaluate("v => { const m={op:'set',k:'against_log_v1',v:{u:v}}; store.defaults.against_log_v1={u:v}; main.postMessage(m); }", json.dumps(seed + ops)); pg.wait_for_timeout(2500); pg.reload(); pg.wait_for_selector('.tabs', timeout=60000); pg.wait_for_timeout(6000)
    tab('Against'); pg.locator('button', has_text='Opposite').last.click(); pg.wait_for_timeout(2500); txt = pg.inner_text('#app')
    fr = lambda: next(f for f in pg.frames if 'analyze-chart' in f.url or f.evaluate("typeof AC") == 'object')
    check('TRADE' in pg.inner_text('#mode'), 'TRADE is remembered after a restart')
    def drawn(name):          # the chart must really be drawn: scroll to it, count its colours
        pg.evaluate("[...document.querySelectorAll('iframe')].find(x => x.offsetParent && x.offsetHeight > 200).scrollIntoView({ block: 'end' })"); pg.wait_for_timeout(2500); pg.screenshot(path=str(OUT / name))
        from PIL import Image
        px = Image.open(OUT / name).convert('RGB'); n = sum(1 for c in px.get_flattened_data() if c in ((38, 166, 154), (239, 83, 80))); check(n > 1500, f'{name}: candles are drawn ({n})')
    drawn('ChartOne.png')
    check('#1 Break & Retest BUY' in txt and 'All 4' in txt and '15M · 4' in txt and 'Break & Retest 15M · BUY at' in txt, 'Against chart: one trade, the others are numbered buttons')
    pg.locator('button', has_text='#4 Momentum SELL').click(); pg.wait_for_timeout(1200); check('Momentum 15M · SELL at' in pg.inner_text('#app'), 'a number button shows its own trade')
    pg.locator('button', has_text='All 4').click(); pg.wait_for_timeout(1500); check('Tap a box or a number' in pg.inner_text('#app'), 'All shows every trade'); drawn('ChartAll.png')
    pg.locator('button', has_text='Engulfing Candle 5M · SELL').first.click(); pg.wait_for_timeout(1500); check('Engulfing Candle 5M · SELL at 3700.00' in pg.inner_text('#app'), 'a tapped closed trade is shown on the chart'); drawn('ChartClosed.png')
    # 4.20.0 Early lock
    pg.locator('button', has_text='15M · 4').first.click(); pg.wait_for_timeout(800); pg.locator('button', has_text='#1 Break & Retest BUY').click(); pg.wait_for_timeout(800)
    check('Early lock OFF' in pg.inner_text('#app'), 'Early lock starts OFF')
    pg.locator('.h', has_text='Early lock OFF').locator('.sw').last.click(); pg.wait_for_timeout(2500); txt = pg.inner_text('#app')
    check(D('early_lock') == {'b': True} and 'Rising lock ON' in txt and '50%' in txt and '(50% of the way) the SL moves to' in txt, 'Early lock ON: 50%, rising, shown under the trade')
    row_ = pg.locator('.h', has_text='Lock starts at (25% to 100% of the way)').last; btn = row_.locator('button')
    for _ in range(3): btn.first.click(); pg.wait_for_timeout(250)
    lo = D('early_lock_pct'); [(btn.last.click(), pg.wait_for_timeout(120)) for _ in range(18)]; hi = D('early_lock_pct'); [(btn.first.click(), pg.wait_for_timeout(120)) for _ in range(10)]; pg.wait_for_timeout(2500)
    check(sorted([list(lo.values())[0], list(hi.values())[0]]) == [35, 100] or sorted([list(lo.values())[0], list(hi.values())[0]]) == [65, 100], f'the start goes in steps of 5 up to 100% ({lo}, {hi})'); print('now', D('early_lock_pct'))
    drawn('ChartLock.png'); pg.screenshot(path=str(OUT / 'LockCard.png'), full_page=True)
    for t in ('Analyze', 'Signals', 'Pro', 'News'): tab(t); pg.wait_for_timeout(700); check('Early lock ON' in pg.inner_text('#app'), 'Early lock is on the ' + t + ' tab')
    print('page errors', errors); check(not errors, 'no page errors')
    ctx.close()
print('ALL OK' if not bad else f'{bad} FAILED'); sys.exit(bad)
