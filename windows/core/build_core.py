#!/usr/bin/env python3
"""Turns the phone's Sources/*.swift into the Windows core: the same files with a few text changes (listed below), compiled with
Platform.swift + UI.swift + Host.swift to WebAssembly. Usage: build_core.py <out dir>   Fails loudly if a patched place is gone."""
import re, sys, pathlib, plistlib
R = pathlib.Path(__file__).resolve().parents[2]; O = pathlib.Path(sys.argv[1]); O.mkdir(parents=True, exist_ok=True)
def cut(s, a, b):
    i = s.index(a); j = s.index(b, i); return s[:i] + s[j:]
def sub1(s, a, b, n=1):
    assert s.count(a) >= 1, 'patch place not found: ' + a[:80]
    return s.replace(a, b) if n == 0 else s.replace(a, b, n)
for f in sorted((R / 'Sources').glob('*.swift')):
    s = f.read_text(encoding='utf-8'); n = f.name
    # the screen / system frameworks are the stand-ins; Foundation stays
    s = re.sub(r'^import (?!Foundation).*$', '', s, flags=re.M)
    if 'import Foundation' not in s: s = 'import Foundation\n' + s
    s = s.replace('Int(Date().timeIntervalSince1970 * 1000)', 'Int64(Date().timeIntervalSince1970 * 1000)').replace('Task.sleep(', 'fxSleep(').replace('Data(contentsOf:', 'Data(fxFile:').replace('String(contentsOf:', 'String(fxFile:').replace('.write(to:', '.fxWrite(to:')
    if n == 'Theme.swift':
        a = s.index('    static func applyChrome() {'); b = s.index('/// Floating pill tab bar')
        s = s[:a] + '    static func applyChrome() {}\n}\n\n' + s[b:]
        s = cut(s, '/// Paints UIKit windows', '/// Solid filled action button')
        a = s.index('    func fxThemedCanvas() -> some View {'); b = s.index('    /// Put the navy gradient *inside*')
        s = s[:a] + '    func fxThemedCanvas() -> some View { self }\n\n' + s[b:]
        a = s.index('    func fxNavyScroll() -> some View {'); b = s.index('    func fxClearScrollBackground()')
        s = s[:a] + '    func fxNavyScroll() -> some View { self }\n    func fxNavyFill() -> some View { self }\n\n' + s[b:]
        a = s.index('    func fxSecureField('); b = s.index('private struct GlassChipModifier')
        s = s[:a] + '    func fxSecureField(placeholder: String, isEmpty: Bool) -> some View { self.fxField() }\n}\n\n' + s[b:]
        s = sub1(s, 'Theme.screenBG.ignoresSafeArea()', 'EmptyView()')
        s = re.sub(r'static let refreshTint = .*', '', s)
    if n == 'AnalyzeTab.swift': s = cut(s, 'struct AnalyzeChartLayout {', 'struct AnalyzeTab: View {')      # old drawing code, not used on the phone either
    if n == 'XAUGoldProApp.swift':
        s = cut(s, '@main\n', 'class RealtimeGoldEngine')
        s = cut(s, 'struct PersistentWebViewContainer', '/// 3.2.39: order tags of removed')
        # the GOLD24-7 chart uses the same chart page as the Analyze tab (mouse zoom / drag)
        a = s.index('    var body: some View {', s.index('struct BridgeGoldChartView: View {')); b = s.index('    static func priceRange(', a); e = s.index('/// 3.2.39: order tags of removed', b)
        s = s[:a] + '    var body: some View { FXBridgeChart(engine: engine) }\n}\n\n' + s[e:]
        s = re.sub(r'(@AppStorage\("(?:mt5_webhook_url|ntfy_access_token|mt5_webhook_secret|mt5_stream_url|mt5_stream_topic)"\) var \w+: String = )"[^"]*"', r'\1""', s)
        s = sub1(s, '                    await applyNtfyPollText(text)\n', '                    await applyNtfyPollText(text)\n                    FXSettingsIn.take(text, secret: mt5WebhookSecret)\n')
        s = sub1(s, '                    AppIconPickerCard()\n', '')      # iPhone icon choice
        s = sub1(s, 'SettingsCopyCard(engine: engine)', 'FXSettingsCard()')
        # no address, token or secret inside the core: they come from config.js on this PC (host.js puts them under these keys at start)
        s, k1 = re.subn(r'(\n\s+mt5WebhookUrl = )"[^"]*"', r'\1UserDefaults.standard.string(forKey: "fx_cfg_webhook") ?? ""', s)
        s, k2 = re.subn(r'(\n\s+mt5WebhookSecret = )"[^"]*"', r'\1UserDefaults.standard.string(forKey: "fx_cfg_secret") ?? ""', s)
        s, k3 = re.subn(r'(\n\s+ntfyAccessToken = )"[^"]*"', r'\1UserDefaults.standard.string(forKey: "fx_cfg_token") ?? ""', s)
        s = re.sub(r'savedSecret == "[^"]*"', 'savedSecret == "-"', s)
        assert k1 and k2 and k3, 'connection defaults moved'
        s = sub1(s, '            ThemedScreenBackground().ignoresSafeArea()\n', '')
        a = s.index('            if let webView = engine.sharedChartWebView {\n                PersistentWebViewContainer(webView: webView)\n                    .frame(width: 1'); b = s.index('            // 4.9.0 smooth scrolling', a); s = s[:a] + s[b:]
        a = s.index('        .background {\n            ZStack {\n                ThemedScreenBackground()'); b = s.index('        .safeAreaInset(', a); s = s[:a] + s[b:]
    # the Windows-only "Against" tab (AgainstTab.swift): every Analyze signal turned around
    if n == 'AnalyzeDirectTrade.swift':
        s = sub1(s, 'set { d.set(newValue, forKey: "at_on") }', 'set { d.set(newValue, forKey: "at_on"); if newValue { AgainstTrade.on = false; AgainstTrade.fail = false; AgainstTrade.now = false } }')
        s = sub1(s, 'static var onlyActive: Bool { on && only }', 'static var onlyActive: Bool { AgainstTrade.anyOn || (on && only) }')
        s = sub1(s, 'static func signals(results: [String: AnalyzeResult], now: TimeInterval)', 'static func signals(results: [String: AnalyzeResult], now: TimeInterval, all: Bool = false)')
        s = sub1(s, 'for tf in tfs where allowed(st, tf) {', 'for tf in tfs where all ? st.runs(on: tf) : allowed(st, tf) {')
        s = sub1(s, '        guard AnalyzeTrade.on else { return }\n', '        await againstScan(results)\n        guard AnalyzeTrade.on else { return }\n')
        s = sub1(s, 'guard AnalyzeTrade.on || force else { return }', 'guard AnalyzeTrade.on || AgainstTrade.anyOn || force else { return }')
        s = sub1(s, '        TrendGuard.shared.update(loaded.bars[240]', '        AgainstLog.shared.candles(loaded.bars, now: now)\n        TrendGuard.shared.update(loaded.bars[240]')
    if n == 'XAUGoldProApp.swift':
        s = sub1(s, 'if !isTest, let why = TrendGuard.shared.block', 'if !isTest, extras["against"] == nil, let why = TrendGuard.shared.block')
        # "only this tab trades" is part of the settings: switching it must reach the EA at once, also within 3 min of the last message
        s = sub1(s, '        parts.append("SD|\\(maxSameDirClamped)")\n', '        parts.append("SD|\\(maxSameDirClamped)|ONLY|\\(AnalyzeTrade.onlyActive ? 1 : 0)|\\(AgainstTrade.anyOn ? 1 : 0)")\n')
        s = sub1(s, 'if !isTest && amdFvgOnly {', 'if !isTest && amdFvgOnly && extras["against"] == nil {')
        s = sub1(s, '"nwOn": masterPowerOn && isAutoTradeEnabled && newsOn,', '"nwOn": masterPowerOn && isAutoTradeEnabled && newsOn && !AgainstTrade.anyOn,')
        s = sub1(s, 'if !isTest, let why = MethodRules.shared.block', 'if !isTest, extras["against"] == nil, let why = MethodRules.shared.block')
        s = sub1(s, '        await analyzeTradeIfDue(force: analyzeMT5Stamp != abarsBefore)', '        await againstTick()\n        await analyzeTradeIfDue(force: analyzeMT5Stamp != abarsBefore)')
        s = sub1(s, '                case 7: NewsTab(engine: engine)', '                case 8: AgainstTab(engine: engine)\n                case 7: NewsTab(engine: engine)')
        s = sub1(s, '(icon: "newspaper.fill", label: "News")\n', '(icon: "newspaper.fill", label: "News"),\n                (icon: "arrow.left.arrow.right", label: "Against")\n')
    if n == 'BacktestTab.swift':
        # the heavy replays run in the second core
        a = s.index('        Task.detached(priority: .utility) {\n            let market = h.market(lastDays: 400)'); b = s.index('    /// 4.6.3: Auto Pick starting stats.', a)
        s = s[:a] + '''        _ = settings; _ = h
        fxSaveNow()
        fxPart(0, [], engine)
    }
    func fxProgress(_ p: Double) { progress = p }
    func fxSaveNow() { let h = history; BacktestHistoryStore.save(h) }
    @MainActor private func fxFinish(_ rows: [BTRow], _ m: [String: Any], _ engine: RealtimeGoldEngine) {
        var r = results ?? BTResults()
        r.runAt = Date().timeIntervalSince1970
        r.dataEnd = (m["end"] as? NSNumber)?.doubleValue ?? 0
        r.source = m["source"] as? String ?? ""
        r.rows = rows
        publish(r)
        engine.applyAutoTimeframes(reason: "backtest run")
        running = false; progress = 1
        status = "Backtest done · \\(RealtimeGoldEngine.nowString())"
    }
    /// One method per message: progress moves and each step stays short.
    private func fxPart(_ i: Int, _ done: [BTRow], _ engine: RealtimeGoldEngine) {
        MainActor.assumeIsolated {
            FXBacktest.ask("run", [("part", "\\(i)")]) { m in
                guard m["fail"] == nil, let d = (m["rows"] as? String)?.data(using: .utf8), let got = try? JSONDecoder().decode([BTRow].self, from: d) else {
                    self.running = false; self.status = "Backtest stopped: no price history in the second core"; return
                }
                let n = (m["parts"] as? NSNumber)?.intValue ?? 1, all = done + got
                self.progress = Double(i + 1) / Double(n)
                if i + 1 < n { self.fxPart(i + 1, all, engine) } else { self.fxFinish(all, m, engine) }
            }
        }
    }

''' + s[b:]
        a = s.index('        let settings = engine.backtestSettings()\n        let h = history\n        Task.detached(priority: .utility) {\n            let market = h.market(lastDays: days + 40)'); b = s.index('    private func publish(', a)
        old = s[a:b]
        body = old[old.index('            let market = h.market(lastDays: days + 40)'):old.index('            AnalyzeTPStats.shared.recordRows(rows)')]
        body = body.replace('guard let last = market.m5.last else { await MainActor.run { done(-1) }; return }', 'guard let last = market.m5.last else { return [] }')
        s = s[:a] + '''        MainActor.assumeIsolated {
            fxSaveNow()
            FXBacktest.ask("seed", [("days", "\\(days)")]) { m in
                guard let d = (m["rows"] as? String)?.data(using: .utf8), let rows = try? JSONDecoder().decode([TPStatRow].self, from: d) else { done(-1); return }
                AnalyzeTPStats.shared.recordRows(rows); done(rows.count)
            }
        }
    }
    static func fxSeedRows(_ h: BTHistory, _ settings: BTSettings, days: Int) -> [TPStatRow] {
''' + body + '''            return rows
    }

''' + s[b:]
    (O / n).write_text(s, encoding='utf-8')
p = plistlib.loads((R / 'Info.plist').read_bytes())
(O / 'FXBuild.swift').write_text('enum FXBuild { static let version = "%s", build = "%s" }\n' % (p['CFBundleShortVersionString'], p['CFBundleVersion']))
left = [f.name for f in O.glob('*.swift') if re.search(r'tk_[a-z0-9]{12,}|ntfy\.sh/[a-z0-9]{12,}|AIza[0-9A-Za-z_-]{20,}', f.read_text(encoding='utf-8'))]
print('secrets left in:', left); print('files:', len(list(O.glob('*.swift'))))
