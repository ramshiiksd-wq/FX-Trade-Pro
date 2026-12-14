import SwiftUI
import UniformTypeIdentifiers

// MARK: - Backtest tab + model (app 3.2.34)
// The replay runs on the phone (BacktestEngine, pure Swift, the same rule functions as live trading) when new M5 bars arrive
// from the EA, at the chosen interval (every 1 h / every 4 h (default) / daily) and on a tap (max 6 taps a day). History: the bundled XM GOLD M5 seed + M5 deltas from bridge v3.42 (BTHIST) + an optional XM CSV
// import. Level Bounce and the EA Watcher are replayed inside the EA (BTRES). Nothing here places, changes or closes an
// order, and nothing here switches a strategy or Auto Trade ON or OFF: the only switches are the per-strategy
// "Only trade when backtest is green" gates (ON by default since 3.2.34), changed by you.

final class BacktestModel: ObservableObject {
    static let shared = BacktestModel()

    @Published private(set) var results: BTResults? = nil
    @Published private(set) var running = false
    @Published private(set) var progress = 0.0
    @Published private(set) var status = ""
    @Published private(set) var historyInfo = "Loading history…"
    @Published private(set) var historyEnd: TimeInterval = 0
    @Published private(set) var historyStart: TimeInterval = 0
    @Published private(set) var historySource = ""

    private var history = BTHistory()
    private var historyLoaded = false
    private let queue = DispatchQueue(label: "backtest.history", qos: .utility)
    private var saveScheduled = false
    private var lastAutoCheck: TimeInterval = 0

    private init() {
        if let d = try? Data(contentsOf: BacktestHistoryStore.resultsURL), let r = try? JSONDecoder().decode(BTResults.self, from: d) {
            results = r
            BacktestResultsStore.shared.results = r
        }
        queue.async {
            let h = BacktestHistoryStore.load()
            DispatchQueue.main.async {
                self.history = h
                self.historyLoaded = true
                self.refreshHistoryInfo()
                // 3.2.41: BTHIST / BTRES that arrived while the stored history was still loading are applied now (they were dropped before)
                let pending = self.pendingIngest
                self.pendingIngest = []
                for t in pending { self.ingest(fromNtfy: t) }
            }
        }
    }

    // MARK: 3.2.38 long XM series for the structure / trend strategies (live + Analyze)
    private var structBase: [Int: [GoldCandle]] = [:]
    private var structBaseEnd: TimeInterval = -1
    private var structBaseBuilding = false
    /// 15M / 30M / 1H candles of the stored XM M5 history (last 200 days), rebuilt in the background when new M5 bars arrive.
    /// Empty until built, or when the history is not XM (an imported spot file): no setup from other prices. Main thread.
    func structBaseBars() -> [Int: [GoldCandle]] {
        if historyLoaded && !structBaseBuilding && structBaseEnd != historyEnd {
            structBaseBuilding = true
            let h = history, end = historyEnd
            queue.async {
                var out: [Int: [GoldCandle]] = [:]
                if h.flags & 2 == 0 && h.count > 1000 {
                    let m = h.market(lastDays: 400)
                    for tf in [15, 30, 60] { out[tf] = m.bars(tf) }
                }
                DispatchQueue.main.async {
                    self.structBase = out
                    self.structBaseEnd = end
                    self.structBaseBuilding = false
                }
            }
        }
        return structBase
    }

    // MARK: taps (max 6 a day, Dubai day)
    static let tapDayKey = "bt_tap_day", tapCountKey = "bt_tap_count"
    private static func dubaiDay(_ t: TimeInterval = Date().timeIntervalSince1970) -> Int { Int((t + 4 * 3600) / 86400) }
    var tapsLeft: Int {
        let d = UserDefaults.standard
        if d.integer(forKey: Self.tapDayKey) != Self.dubaiDay() { return BTConfig.maxTapsPerDay }
        return max(0, BTConfig.maxTapsPerDay - d.integer(forKey: Self.tapCountKey))
    }
    private func useTap() {
        let d = UserDefaults.standard
        if d.integer(forKey: Self.tapDayKey) != Self.dubaiDay() {
            d.set(Self.dubaiDay(), forKey: Self.tapDayKey)
            d.set(0, forKey: Self.tapCountKey)
        }
        d.set(d.integer(forKey: Self.tapCountKey) + 1, forKey: Self.tapCountKey)
        objectWillChange.send()
    }

    private func refreshHistoryInfo() {
        historyStart = history.minutes.first.map { Double($0) * 60 } ?? 0
        historyEnd = history.lastOpen > 0 ? history.lastOpen + 300 : 0
        historySource = history.sourceLabel
        if history.count == 0 {
            historyInfo = "No price history yet"
        } else {
            let days = (historyEnd - historyStart) / 86400
            historyInfo = String(format: "%@ M5 · %d candles · %.0f days · ends %@", history.sourceLabel, history.count, days,
                                 RealtimeGoldEngine.dubaiTimeString(Date(timeIntervalSince1970: historyEnd)))
        }
    }

    // MARK: auto run (called from the engine poll loop, main thread)
    // Re-runs when new M5 bars arrived since the last run (the EA pushes them every 1 h / 4 h / day; waits 90 s after the
    // last BTHIST message so a multi-message push is complete), and at least once per chosen interval.
    func autoRunIfDue(_ engine: RealtimeGoldEngine) {
        let now = Date().timeIntervalSince1970
        guard historyLoaded, !running, now - lastAutoCheck >= 30 else { return }
        lastAutoCheck = now
        let sched = Double(BTConfig.scheduleMinutes() * 60)
        let lastRun = results?.runAt ?? 0
        // 3.2.40: once per new Dubai day (also on app open when 24 h old), one catch-up run when newer candles arrived after a run on stale
        // data, and the user's shorter interval (1 h / 4 h) when chosen. Never in a loop.
        let daily = BacktestDaily.due(lastRun: lastRun, now: now)
        let catchUp = BacktestDaily.catchUp(runAt: lastRun, dataEnd: results?.dataEnd ?? 0, historyEnd: historyEnd, lastHistArrival: lastHistArrival, now: now)
        let interval = sched < 86400 && now - lastRun >= sched
        // 3.2.41: a run that needs fresh candles asks the EA first and waits (at most freshWait) for the answer, so the daily refresh
        // never replays the stale cache. Before, the daily run started at once on the stored candles and asked for new ones at most once a day.
        if let p = pendingRun {
            let fresh = !historyIsBehind(now)
            if fresh || now - p.since >= Self.freshWait {
                pendingRun = nil
                run(engine, reason: p.reason)
            }
        } else if daily || catchUp || interval {
            let reason = daily ? "daily refresh" : (catchUp ? "new bars" : "scheduled")
            if historyIsBehind(now) && !RealtimeGoldEngine.goldMarketScheduledClosed() {
                requestGapIfDue(engine, force: false, staleAfter: Self.behindAfter)
                if requestOutstanding(now) {
                    pendingRun = (reason, now)
                    status = "Waiting for the EA's new M5 candles before the backtest (\(reason))…"
                } else {
                    run(engine, reason: reason)
                }
            } else {
                run(engine, reason: reason)
            }
        }
        requestGapIfDue(engine, force: false, staleAfter: Self.behindAfter)
    }

    // MARK: 3.2.41 fresh history
    static let behindAfter: TimeInterval = 15 * 60      // history ending more than 15 min ago (about 3 M5 bars) while the market is open = behind
    static let retryEvery: TimeInterval = 10 * 60       // ask the EA again every 10 min while behind (was: at most once per 20 h)
    static let freshWait: TimeInterval = 180            // a backtest run waits at most 3 min for the requested candles
    private var pendingRun: (reason: String, since: TimeInterval)? = nil
    private var pendingIngest: [String] = []
    private func historyIsBehind(_ now: TimeInterval) -> Bool { historyEnd > 0 && now - historyEnd > Self.behindAfter }
    private func requestOutstanding(_ now: TimeInterval) -> Bool {
        let at = UserDefaults.standard.double(forKey: "bt_hist_request_at")
        return at > 0 && now - at < Self.freshWait && lastHistArrival < at
    }
    private var lastHistArrival: TimeInterval = 0

    /// Tap: re-run now (max 6 a day). Also asks the EA for missing M5 bars when the history is more than a day behind.
    func tapRefresh(_ engine: RealtimeGoldEngine) {
        guard !running, tapsLeft > 0 else { return }
        useTap()
        requestGapIfDue(engine, force: true)
        if historyIsBehind(Date().timeIntervalSince1970) && requestOutstanding(Date().timeIntervalSince1970) && !RealtimeGoldEngine.goldMarketScheduledClosed() {
            pendingRun = ("tap", Date().timeIntervalSince1970)      // 3.2.41: run on the fresh candles when they arrive (or after 3 min)
            status = "Waiting for the EA's new M5 candles before the backtest (tap)…"
            return
        }
        run(engine, reason: "tap")
    }

    /// Asks the EA (BTHIST) for the M5 bars after the stored end. 3.2.41: whenever the history is more than 15 min behind while the
    /// market is open, again every 10 min until it is current (it was: only when more than a day behind, at most once per 20 h, so one
    /// lost answer left the history stale for good). A tap (force) always asks.
    private func requestGapIfDue(_ engine: RealtimeGoldEngine, force: Bool, staleAfter: TimeInterval = 900) {
        let now = Date().timeIntervalSince1970
        guard historyLoaded, historyEnd > 0, force || now - historyEnd > staleAfter, !RealtimeGoldEngine.goldMarketScheduledClosed() || force else { return }
        let d = UserDefaults.standard
        guard force || now - d.double(forKey: "bt_hist_request_at") >= Self.retryEvery else { return }
        d.set(now, forKey: "bt_hist_request_at")
        let from = historyEnd
        Task { @MainActor in
            let ok = await engine.backtestRequestHistory(from: from)
            if !ok { UserDefaults.standard.set(0, forKey: "bt_hist_request_at") }
            self.status = ok ? "Asked the EA (v3.42) for the M5 candles after \(RealtimeGoldEngine.dubaiTimeString(Date(timeIntervalSince1970: from)))" : "Could not ask the EA for new candles (publish paused or no bridge)"
        }
    }

    func run(_ engine: RealtimeGoldEngine, reason: String) {
        guard historyLoaded, !running else { return }
        guard history.count > 1000 else { status = "Not enough price history to backtest"; return }
        running = true
        progress = 0
        status = reason == "tap" ? "Running backtest…" : "Running the backtest (\(reason))…"
        let settings = engine.backtestSettings()
        let h = history
        Task.detached(priority: .utility) {
            let market = h.market(lastDays: 400)       // 3.2.39: 365-day lookback + warm-up + 92-day H1 bias (about 525 days stored)
            let rows = BacktestEngine.runAll(market: market, settings: settings, maxDays: 365) { p in
                DispatchQueue.main.async { self.progress = p }
            }
            let end = (market.m5.last?.time.timeIntervalSince1970 ?? 0) + 300
            await MainActor.run {
                var r = self.results ?? BTResults()
                r.runAt = Date().timeIntervalSince1970
                r.dataEnd = end
                r.source = market.source
                r.rows = rows
                self.publish(r)
                engine.applyAutoTimeframes(reason: "backtest run")      // 3.2.40: auto timeframe from the new rows
                self.running = false
                self.progress = 1
                self.status = "Backtest done · \(RealtimeGoldEngine.nowString())"
            }
        }
    }

    /// 4.6.3: Auto Pick starting stats. Replays the Auto Pick methods (Backtest Picks + the four simple ones) on every timeframe over
    /// the last `days` days of the stored XM M5 history and adds each closed trade to the Auto Pick counts (marked as backtest rows).
    func autoPickSeed(_ engine: RealtimeGoldEngine, days: Int, done: @escaping (Int) -> Void) {
        guard historyLoaded, history.count > 1000 else { done(-1); return }
        let settings = engine.backtestSettings()
        let h = history
        Task.detached(priority: .utility) {
            let market = h.market(lastDays: days + 40)           // warm-up for EMAs / H1 bias
            guard let last = market.m5.last else { await MainActor.run { done(-1) }; return }
            let endT = last.time.timeIntervalSince1970 + 300
            let from = BacktestEngine.index(market, atOrAfter: endT - Double(days) * 86400)
            let to = market.m5.count
            let shift = max(0, Date().timeIntervalSince1970 - endT)   // history may end days ago (fresh install): count its last N days as the last N days
            var rows: [TPStatRow] = []
            for tf in NewStrategies.timeframes {
                let ms = NewStrategy.allCases.map { BTMethod.of($0) }.filter { $0.supports(tf) }
                let res = BacktestEngine.replayMany(ms, tf: tf, market: market, settings: settings, from: from, to: to)
                for s in NewStrategy.allCases {
                    guard let key = AutoPick.analyzeKey(s), let trades = res[BTMethod.of(s)] else { continue }
                    for t in trades where t.reason != "END" {
                        rows.append(TPStatRow(id: "bt|\(key)|\(tf)|\(Int(t.entryTime))|\(t.side)", m: key, tf: tf,
                                              o: t.pnl > 0 ? "TP" : "SL", pnl: (t.pnl * 100).rounded() / 100, t: shift + t.exitTime))
                    }
                }
            }
            AnalyzeTPStats.shared.recordRows(rows)
            await MainActor.run { done(rows.count) }
        }
    }

    private func publish(_ r: BTResults) {
        results = r
        BacktestResultsStore.shared.results = r
        try? FileManager.default.createDirectory(at: BacktestHistoryStore.folder, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(r) { try? d.write(to: BacktestHistoryStore.resultsURL, options: .atomic) }
    }

    // MARK: messages from bridge v3.42 (BTHIST candles, BTRES EA results)
    func ingest(fromNtfy text: String) {
        guard text.contains("BTHIST") || text.contains("BTRES") else { return }
        if !historyLoaded {                                  // 3.2.41: keep it until the stored history is loaded, then merge
            if pendingIngest.count < 50 { pendingIngest.append(text) }
            return
        }
        var added = BTHistory()
        added.flags = 1
        var eaRes: (TimeInterval, TimeInterval, [BTRow])? = nil
        for line in text.split(whereSeparator: { $0.isNewline }) where line.contains("BTHIST") || line.contains("BTRES") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let msg = obj["message"] as? String,
                  let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any],
                  (m["source"] as? String) == "MT5" else { continue }
            if (m["type"] as? String) == "BTHIST", let h = BTHistory.decodeBTHIST(m) {
                added.merge(h)
            } else if let r = BacktestGate.decodeBTRES(m), r.runAt > (eaRes?.0 ?? 0) {
                eaRes = r
            }
        }
        if let r = eaRes, r.0 > (results?.eaRunAt ?? 0) {
            var res = results ?? BTResults()
            res.eaRunAt = r.0
            res.eaDataEnd = r.1
            res.eaRows = r.2
            publish(res)
        }
        guard added.count > 0, historyLoaded else { return }
        lastHistArrival = Date().timeIntervalSince1970
        history.merge(added)
        refreshHistoryInfo()
        scheduleSave()
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            self.saveScheduled = false
            let h = self.history
            self.queue.async { BacktestHistoryStore.save(h) }
        }
    }

    /// Replace / extend the history with an XM (MT5) CSV export: tab-separated, server time (New York + 7 h).
    func importCSV(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .utf16)) else {
            status = "Could not read that file"
            return
        }
        let h = BTHistory.parseMT5CSV(text)
        guard h.count > 100 else { status = "No M5 candles found in that file (MT5 export: <DATE> <TIME> <OPEN> ...)"; return }
        history.merge(h)          // the file's candles replace the stored ones at the same times
        refreshHistoryInfo()
        scheduleSave()
        status = "Imported \(h.count) candles"
    }
}

// MARK: - Tab

struct BacktestTab: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject private var model = BacktestModel.shared
    @AppStorage(BTConfig.gatePeriodKey) private var lookback: Int = BTConfig.defaultLookback   // 3.2.40: the period is also the gate lookback of every method
    @AppStorage("bt_view_tf") private var viewTF: Int = 0          // 0 = each method's live timeframe
    @AppStorage(BTConfig.scheduleKey) private var schedule: Int = BTConfig.defaultSchedule
    @State private var importing = false
    @State private var expanded: String? = nil

    private var lb: Int { BTConfig.lookbacks.contains(lookback) ? lookback : BTConfig.defaultLookback }

    private func tfFor(_ m: BTMethod) -> Int {
        if viewTF != 0 { return viewTF }
        return engine.backtestLiveTFs(m).first ?? 15
    }

    private func stats(_ m: BTMethod, _ tf: Int) -> BTStats? {
        model.results?.row(m, tf: tf)?.byLookback[lb]
    }

    private func pfText(_ s: BTStats) -> String {
        s.trades == 0 ? "–" : (s.pf.isInfinite ? "∞" : String(format: "%.2f", s.pf))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    pickers
                    AutoTFGlobalCard(engine: engine)      // 3.2.40: Auto timeframe switch + last switches
                    table
                    note
                }
                .padding()
                .padding(.bottom, Theme.scrollTabClearance)
            }
            .navigationTitle("Backtest")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText, .tabSeparatedText, .data]) { r in
                if case .success(let url) = r { model.importCSV(url) }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("BACKTEST · " + BTConfig.scheduleLabel(BTConfig.scheduleMinutes()).uppercased()).font(.caption.bold()).foregroundColor(.gray)
                    Text(BacktestDaily.lastText(model.results?.runAt ?? 0))
                        .font(.caption2.monospacedDigit()).foregroundColor((model.results?.runAt ?? 0) > 0 ? .white.opacity(0.8) : .orange)
                    Text("Refreshes by itself once a day after 00:00 Dubai (and on app open when 24 h old); the gate and Auto Timeframe follow the fresh results.")
                        .font(.caption2).foregroundColor(.gray)
                }
                Spacer()
                Button {
                    model.tapRefresh(engine)
                } label: {
                    HStack(spacing: 6) {
                        if model.running { ProgressView().scaleEffect(0.7) } else { Image(systemName: "arrow.clockwise") }
                        Text(model.running ? String(format: "%.0f%%", model.progress * 100) : "Refresh (\(model.tapsLeft) left)")
                            .font(.caption.bold())
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Theme.accent.opacity(model.tapsLeft > 0 && !model.running ? 0.9 : 0.25)))
                    .foregroundColor(.white)
                }
                .disabled(model.running || model.tapsLeft == 0)
            }
            Text("Source: " + model.historyInfo).font(.caption2).foregroundColor(.gray)
            if let r = model.results, r.eaRunAt > 0 {
                Text("EA replay (Level Bounce, EA Watcher): " + RealtimeGoldEngine.dubaiTimeString(Date(timeIntervalSince1970: r.eaRunAt)))
                    .font(.caption2).foregroundColor(.gray)
            }
            if !model.status.isEmpty { Text(model.status).font(.caption2).foregroundColor(.white.opacity(0.7)) }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var pickers: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Period", selection: Binding(get: { lb }, set: { v in
                lookback = v
                engine.objectWillChange.send()
                engine.scheduleBridgeConfigPush()      // the EA reads the gate period from AI_CONFIG (lbBtLb / aiBtLb)
            })) {
                ForEach(BTConfig.lookbacks, id: \.self) { Text(BTConfig.periodLabel($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(BTConfig.periodWarning)
                .font(.caption2).foregroundColor(.orange)
            // 4.1.0: one tap for the "Only trade when backtest is green" switch of EVERY method (old + new). Each card keeps its own switch too.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Backtest gate, all methods").font(.caption.bold()).foregroundColor(.gray)
                    Spacer()
                    Text("\(engine.backtestGatesOnCount)/\(BTMethod.allCases.count) ON").font(.caption2.monospacedDigit()).foregroundColor(.white.opacity(0.8))
                }
                HStack(spacing: 10) {
                    Button { engine.setAllBacktestGates(true) } label: { Label("All gates ON", systemImage: "checkmark.shield").font(.caption.bold()) }
                        .buttonStyle(.bordered).tint(.green)
                    Button { engine.setAllBacktestGates(false) } label: { Label("All gates OFF", systemImage: "shield.slash").font(.caption.bold()) }
                        .buttonStyle(.bordered).tint(.orange)
                }
                Text("ON = a method whose backtest is red, stale or missing does not trade (its signal still shows, marked NOT TRADING). OFF = it trades on every signal, red or green. Each method's card has the same switch.")
                    .font(.caption2).foregroundColor(.gray)
            }
            Picker("Timeframe", selection: $viewTF) {
                Text("Live").tag(0)
                ForEach(BTConfig.timeframes, id: \.self) { Text(BTConfig.tfLabel($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                Text("Auto-run").font(.caption.bold()).foregroundColor(.gray)
                Picker("Auto-run", selection: Binding(get: { BTConfig.schedules.contains(schedule) ? schedule : BTConfig.defaultSchedule },
                                                      set: { v in schedule = v; engine.scheduleBridgeConfigPush() })) {   // the EA pushes bars at this interval
                    ForEach(BTConfig.schedules, id: \.self) { Text(BTConfig.scheduleLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var table: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Strategy").frame(maxWidth: .infinity, alignment: .leading)
                Text("TF").frame(width: 34)
                Text("Trades").frame(width: 46, alignment: .trailing)
                Text("Win").frame(width: 40, alignment: .trailing)
                Text("PF").frame(width: 38, alignment: .trailing)
                Text("$").frame(width: 56, alignment: .trailing)
            }
            .font(.caption2.bold()).foregroundColor(.gray)
            .padding(.vertical, 6)
            ForEach(BTMethod.allCases) { m in
                row(m)
                Divider().background(Color.white.opacity(0.06))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .glassCard()
    }

    private func row(_ m: BTMethod) -> some View {
        let tf = tfFor(m)
        let st = m.supports(tf) ? stats(m, tf) : nil
        let green = st?.isGreen ?? false
        let isOpen = expanded == m.rawValue
        return VStack(alignment: .leading, spacing: 6) {
            Button { expanded = isOpen ? nil : m.rawValue } label: {
                HStack {
                    HStack(spacing: 4) {
                        Circle().fill(st == nil ? Color.gray.opacity(0.4) : (green ? Theme.up : Theme.down)).frame(width: 7, height: 7)
                        Text(m.title).lineLimit(1).minimumScaleFactor(0.8)
                        if m.watch != nil {
                            Text("WATCH").font(.system(size: 8, weight: .heavy)).foregroundColor(.black)
                                .padding(.horizontal, 4).padding(.vertical, 1).background(Capsule().fill(Color.yellow))   // 3.2.40: never trades, never gated
                        } else if BacktestGate.gateOn(m) { Image(systemName: "lock.shield").font(.caption2).foregroundColor(.yellow) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(BTConfig.tfLabel(tf)).frame(width: 34).foregroundColor(.gray)
                    if let s = st {
                        Text("\(s.trades)").frame(width: 46, alignment: .trailing)
                        Text(s.trades > 0 ? String(format: "%.0f%%", s.winPct) : "–").frame(width: 40, alignment: .trailing)
                        Text(pfText(s)).frame(width: 38, alignment: .trailing)
                            .foregroundColor(s.trades == 0 ? .gray : (s.pf >= 1 ? Theme.up : Theme.down))
                        Text(String(format: "%.0f", s.net)).frame(width: 56, alignment: .trailing)
                            .foregroundColor(s.net > 0 ? Theme.up : (s.net < 0 ? Theme.down : .gray))
                    } else {
                        Text("n/a").frame(width: 180, alignment: .trailing).foregroundColor(.gray)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundColor(.white)
                .padding(.vertical, 7)
            }
            .buttonStyle(.plain)
            if isOpen { detail(m) }
        }
    }

    /// 3.2.40: detail of a WATCH-ONLY row: the lookback numbers only. No gate switch (they never trade), no order tag.
    private func watchDetail(_ m: BTMethod) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let w = m.watch ?? .fade
            let allow = MorningTrade.allowTrades(w)
            let modeLine: String = allow ? "MORNING SETUP — trades ALLOWED (switch on its Pro tab card)" : "WATCH ONLY — no trades (turn Allow trades ON on its Pro tab card to trade)"
            Text(modeLine).font(.caption2.bold()).foregroundColor(allow ? .orange : .yellow)
            let tfLine: String = "Live timeframe " + BTConfig.tfLabel(MorningTrade.tf(w)) + " · lot " + String(format: "%.2f", MorningTrade.lot(w, connectLot: engine.mt5LotSize)) + ". "
            Text(tfLine + w.summary + " Each timeframe column below is its own run on the same M5 + H1 candles.")
                .font(.caption2).foregroundColor(.gray)
            if let am = AutoTFMethod.allCases.first(where: { $0.morning == w }) { AutoTFRow(engine: engine, method: am) }
            BacktestGateSwitch(engine: engine, method: m)
            HStack(spacing: 6) {
                ForEach(BTConfig.lookbacks, id: \.self) { L in
                    let s = model.results?.row(m, tf: tfFor(m))?.byLookback[L]
                    VStack(spacing: 1) {
                        Text(L == 365 ? "1y" : "\(L)d").font(.system(size: 9).bold()).foregroundColor(.gray)
                        Text(s.map { $0.trades == 0 ? "–" : pfText($0) } ?? "n/a").font(.system(size: 10).monospacedDigit())
                            .foregroundColor(s.map { $0.isGreen ? Theme.up : ($0.trades == 0 ? .gray : Theme.down) } ?? .gray)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.04)))
        .padding(.bottom, 6)
    }

    @ViewBuilder private func detail(_ m: BTMethod) -> some View {
        if m.watch != nil { watchDetail(m) } else { tradingDetail(m) }
    }

    private func tradingDetail(_ m: BTMethod) -> some View {
        let v = engine.backtestVerdict(m)
        let gateOn = BacktestGate.gateOn(m)
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { BacktestGate.gateOn(m) }, set: { on in
                engine.objectWillChange.send()
                UserDefaults.standard.set(on, forKey: m.gateKey)
                if m.runsInEA { engine.scheduleBridgeConfigPush() }   // the EA reads its gate from AI_CONFIG
            })) {
                Text("Only trade when backtest is green").font(.caption.bold())
            }
            .tint(.yellow)
            Text("Gate period: " + BTConfig.periodLabel(BacktestGate.lookback(m)) + " (the period picker at the top sets it for every method)")
                .font(.caption2).foregroundColor(.gray)
            Text("Live timeframe: " + engine.backtestLiveTFs(m).map { BTConfig.tfLabel($0) }.joined(separator: " + ") + " · tag " + m.tag)
                .font(.caption2).foregroundColor(.gray)
            Text(gateOn ? (v.allowed ? "Gate ON · green: orders allowed" : "Gate ON · orders blocked: " + v.reason.replacingOccurrences(of: "Backtest gate: ", with: ""))
                        : "Gate OFF · \(v.allowed ? "currently green" : v.reason.replacingOccurrences(of: "Backtest gate: ", with: ""))")
                .font(.caption2.bold())
                .foregroundColor(gateOn ? (v.allowed ? Theme.up : .orange) : .gray)
            HStack(spacing: 6) {
                ForEach(BTConfig.lookbacks, id: \.self) { L in
                    let s = model.results?.row(m, tf: tfFor(m))?.byLookback[L]
                    VStack(spacing: 1) {
                        Text(L == 365 ? "1y" : "\(L)d").font(.system(size: 9).bold()).foregroundColor(.gray)
                        Text(s.map { $0.trades == 0 ? "–" : pfText($0) } ?? "n/a").font(.system(size: 10).monospacedDigit())
                            .foregroundColor(s.map { $0.isGreen ? Theme.up : ($0.trades == 0 ? .gray : Theme.down) } ?? .gray)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if let note = model.results?.row(m, tf: tfFor(m))?.note, !note.isEmpty {
                Text(note).font(.caption2).foregroundColor(.gray)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.04)))
        .padding(.bottom, 6)
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Green = profit factor 1.0 or more, net profit above $0 and at least 10 trades, on the strategy's live timeframe and the selected period (the period picker at the top, default 1 year; it is the gate period of every method). A gate that is ON blocks new orders of that strategy while it is not green, when there is no result, when the result is older than twice the auto-run interval (Daily: 36 hours; Level Bounce and EA Watcher: twice the interval but at least 8 hours, the EA sends its results at most every 4 hours) or when the history ends more than 4 days ago. It never switches anything ON or OFF.")
            Text("$ = profit per 0.01 lot with the spread of each candle, no commission or swap. Entries, stops, targets, breakeven, cooldowns and position limits follow the live rules; a candle that touches both stop and target counts as a loss. The six new strategies enter 10 minutes after the candle close (their live candles arrive about 10 minutes late).")
            Text("Structure D1+H1, Structure 30M, Structure D1>M15, PSAR + EMA200 H4 and Supertrend H4 (tags 1-5) use the win-rate study's own simulator (same trades as the study's Python code on the same candles): entry at the next candle open, one position at a time, flips and structure breaks exit at the next open. 4H = UTC 4-hour candles; D1 = New York 17:00 days.")
            Button("Import XM M5 CSV (MT5 export)") { importing = true }.font(.caption.bold()).padding(.top, 4)
        }
        .font(.caption2)
        .foregroundColor(.gray)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

// MARK: - Structure / trend strategy cards (3.2.38, shown in the Pro tab below the simple strategies)

struct StructStrategyCards: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject private var model = BacktestModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("STRUCTURE & TREND STRATEGIES").font(.caption.bold()).foregroundColor(.gray)
            Text("Four strategies from the win-rate study, each with its own auto-trade switch (all start OFF), lot and order tag (1, 3, 4, 5). They read closed XM MT5 candles plus the stored XM history (D1 trend and EMA200 need months of candles), send an alert, and open one order only when Power, MT5 and Auto Trade are ON, no position of the method is open and, if its gate is ON (default), its backtest is green. PSAR, Supertrend and Structure D1>M15 exit with a close command (bridge v3.44); their order TP is only a far backstop.")
                .font(.caption2).foregroundColor(.gray)
            ForEach(StructStrategy.allCases) { x in card(x) }
        }
    }

    private func card(_ x: StructStrategy) -> some View {
        let on = engine.structOn(x)
        let m = BTMethod.of(x)
        let st = model.results?.row(m, tf: x.tf)?.byLookback[BacktestGate.lookback(m)]
        let raw = engine.structLotRaw(x)
        let lot = engine.structLotShown(x)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(x.title).font(.headline.bold()).foregroundColor(on ? .green : .gray)
                Text(x.tag).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.10))).foregroundColor(.white)
                Text(BTConfig.tfLabel(x.tf)).font(.caption2.bold()).foregroundColor(.gray)
                Spacer()
                Text("Auto").font(.caption2.bold()).foregroundColor(.gray)
                Toggle(isOn: Binding(get: { engine.structOn(x) }, set: { engine.setStructOn(x, $0) })) { EmptyView() }
                    .labelsHidden().tint(.yellow)
            }
            Text(x.summary).font(.caption).foregroundColor(.gray)
            Text("TP: " + x.tpText + " · " + x.studyLine).font(.caption2).foregroundColor(.white.opacity(0.75))
            // own lot (0 = each account's Connect lot); the EA refuses a lot above its InpMaxLot
            SettingStepperRow(String(format: "Lot: %.2f%@", lot, raw > 0 ? "" : " (Connect lot)"),
                              value: Binding(get: { engine.structLotShown(x) }, set: { engine.setStructLot(x, $0) }), in: engine.goldLotUnit...50.0, step: engine.goldLotUnit)
            HStack(spacing: 6) {
                ForEach(engine.goldLotPresets, id: \.self) { v in
                    Button(String(format: "%.2f", v)) { engine.setStructLot(x, v) }
                        .font(.caption2.bold())
                        .buttonStyle(.bordered)
                        .tint(raw > 0 && abs(lot - v) < 0.001 ? .yellow : .gray)
                }
                Button("Connect") { engine.resetStructLotToConnect(x) }
                    .font(.caption2.bold())
                    .buttonStyle(.bordered)
                    .tint(raw > 0 ? .gray : .yellow)
            }
            HStack(spacing: 8) {
                if let st = st {
                    Text(String(format: "Backtest %@: %d trades · PF %@ · $%.0f", BTConfig.periodLabel(BacktestGate.lookback(m)), st.trades,
                                st.pf.isInfinite ? "∞" : String(format: "%.2f", st.pf), st.net))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(st.isGreen ? Theme.up : .orange)
                } else {
                    Text("No backtest yet for \(BTConfig.tfLabel(x.tf))").font(.caption2).foregroundColor(.gray)
                }
            }
            BacktestGateSwitch(engine: engine, method: m)
            if on, let line = engine.structStatus[x.rawValue] {
                Text(line).font(.caption2).foregroundColor(.white.opacity(0.8))
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

// MARK: - New strategy cards (3.2.39: shown in the Signals tab)

struct NewStrategyCards: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject private var model = BacktestModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("BACKTEST PICKS").font(.caption.bold()).foregroundColor(.yellow)
            Text("From the fresh 2023-2026 XM backtest (settings picked on the first 70%, graded on the unseen last 30%). Grade A = held up on unseen data, D = lost: they are all here so you can test them. Each one: own switch (starts OFF), timeframe, tag, auto entry with SL + TP, optional break-even done by the EA, and the global Limit Entry switch on the Connect tab. Orders still need Power, MT5, Auto Trade, the position limit and (if ON) a green backtest.")
                .font(.caption2).foregroundColor(.gray)
            HStack(spacing: 10) {
                Button { engine.setAllPicks(true) } label: { Label("All picks ON", systemImage: "bolt.fill").font(.caption.bold()) }
                    .buttonStyle(.bordered).tint(.green)
                Button { engine.setAllPicks(false) } label: { Label("All OFF", systemImage: "power").font(.caption.bold()) }
                    .buttonStyle(.bordered).tint(.gray)
                Spacer()
                Text("\(engine.picksOnCount)/\(NewStrategy.picks.count) ON").font(.caption2.monospacedDigit()).foregroundColor(.white.opacity(0.8))
            }
            HStack(spacing: 10) {     // 4.1.0: the backtest gate of every pick at once (each card keeps its own switch)
                Button { engine.setBacktestGates(NewStrategy.picks.map { BTMethod.of($0) }, true) } label: { Label("Picks gate ON", systemImage: "checkmark.shield").font(.caption.bold()) }
                    .buttonStyle(.bordered).tint(.green)
                Button { engine.setBacktestGates(NewStrategy.picks.map { BTMethod.of($0) }, false) } label: { Label("Picks gate OFF", systemImage: "shield.slash").font(.caption.bold()) }
                    .buttonStyle(.bordered).tint(.orange)
            }
            // 4.4.0: morning preset from the 04:00-11:00 Dubai backtest
            VStack(alignment: .leading, spacing: 4) {
                Text("MORNING PRESET (04:00-11:00 DUBAI)").font(.caption.bold()).foregroundColor(.yellow)
                Text("Sets 04:00-11:00 hours and the tested timeframe on the 6 setups that did best in that window: $30-$50 Trend Move 1H, Inside Bar 30M (close at 11:00), Higher-Low / Lower-High 5M (close at 11:00), Momentum Thrust RSI 60/40 5M, Pullback Scalp EMA21 5M (close at 11:00), Asia Sweep 30M (close at 11:00). It does NOT switch them ON: you choose which to trade. Every other method keeps its own hours.")
                    .font(.caption2).foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { engine.applyMorningPreset() } label: { Label("Apply morning preset", systemImage: "sunrise").font(.caption.bold()) }
                        .buttonStyle(.bordered).tint(.yellow)
                    Button { engine.clearAllTradeHours() } label: { Label("All day for all", systemImage: "clock").font(.caption.bold()) }
                        .buttonStyle(.bordered).tint(.gray)
                }
                Text("\(engine.tradeHoursLimitedCount) method(s) with limited hours").font(.caption2.monospacedDigit()).foregroundColor(.white.opacity(0.8))
            }
            .padding(8)
            .background(Color.yellow.opacity(0.06))
            .cornerRadius(8)
            ForEach(NewStrategy.picks) { s in card(s) }
            Text("SIMPLE STRATEGIES").font(.caption.bold()).foregroundColor(.gray).padding(.top, 6)
            Text("Four simple strategies, each with its own switch (all start OFF), timeframe and order tag. Each reads closed gold candles of its timeframe (about 10 minutes late), sends an alert, and opens one order only when Power, MT5 and Auto Trade are ON, the position limit allows it and, if you switch it on, its backtest is green.")
                .font(.caption2).foregroundColor(.gray)
            ForEach(NewStrategy.allCases.filter { !$0.isPick }) { s in card(s) }
        }
    }

    private func gradeColor(_ g: String) -> Color {
        switch g {
        case "A": return Theme.up
        case "B": return .green
        case "C": return .orange
        default: return .red
        }
    }

    private func card(_ s: NewStrategy) -> some View {
        let on = engine.newStrategyOn(s)
        let tf = engine.newStrategyTF(s)
        let prm = s.defaults
        let m = BTMethod.of(s)
        let st = model.results?.row(m, tf: tf)?.byLookback[BacktestGate.lookback(m)]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(s.title).font(.headline.bold()).foregroundColor(on ? .green : .gray)
                Text(s.tag).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.10))).foregroundColor(.white)
                if s.isPick {
                    Text(s.grade).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(gradeColor(s.grade).opacity(0.25))).foregroundColor(gradeColor(s.grade))
                }
                Spacer()
                Toggle(isOn: Binding(get: { engine.newStrategyOn(s) }, set: { engine.setNewStrategyOn(s, $0) })) { EmptyView() }
                    .labelsHidden().tint(.yellow)
            }
            Text(s.summary).font(.caption).foregroundColor(.gray)
            if s.isPick {
                Text(s.stopText).font(.caption2).foregroundColor(.white.opacity(0.75))
                Text(s.study).font(.caption2).foregroundColor(gradeColor(s.grade).opacity(0.9))
                if !s.variants.isEmpty {
                    HStack {
                        Text("Version").font(.caption2.bold()).foregroundColor(.gray)
                        Spacer()
                        Picker("Version", selection: Binding(get: { s.variant }, set: { engine.setNewStrategyVariant(s, $0) })) {
                            ForEach(Array(s.variants.enumerated()), id: \.offset) { item in Text(item.element).tag(item.offset) }
                        }
                        .pickerStyle(.menu)
                        .tint(.yellow)
                    }
                    Text("After changing the version, tap Refresh in the Backtest tab so the gate scores this version.")
                        .font(.caption2).foregroundColor(.gray)
                }
                HStack {
                    Text(String(format: "Break-even at +%.1fR (EA moves the stop to entry + $0.30)", engine.newStrategyBER(s)))
                        .font(.caption2).foregroundColor(.white.opacity(0.8))
                    Spacer()
                    Toggle(isOn: Binding(get: { engine.newStrategyBEOn(s) }, set: { engine.setNewStrategyBE(s, $0) })) { EmptyView() }
                        .labelsHidden().fixedSize().tint(.yellow)
                }
                .padding(.vertical, 2)
            } else {
                Text(String(format: "Stop %.1f x ATR(14) · target %.1fR · %@ · default %@", prm.slATR, prm.rr,
                            prm.sessionOnly ? "11:00-21:59 Dubai" : "all hours", BTConfig.tfLabel(prm.defaultTF)))
                    .font(.caption2).foregroundColor(.white.opacity(0.75))
            }
            Picker("Timeframe", selection: Binding(get: { engine.newStrategyTF(s) }, set: { engine.setNewStrategyTF(s, $0)
                if let am = AutoTFMethod.allCases.first(where: { $0.btMethod == BTMethod.of(s) }) { engine.manualTimeframeTap(am) } })) {
                ForEach(NewStrategies.timeframes, id: \.self) { Text(BTConfig.tfLabel($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            if let am = AutoTFMethod.allCases.first(where: { $0.btMethod == BTMethod.of(s) }) { AutoTFRow(engine: engine, method: am) }
            HStack(spacing: 8) {
                if let st = st {
                    Text(String(format: "Backtest %@: %d trades · PF %@ · $%.0f", BTConfig.periodLabel(BacktestGate.lookback(m)), st.trades,
                                st.pf.isInfinite ? "∞" : String(format: "%.2f", st.pf), st.net))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(st.isGreen ? Theme.up : .orange)
                } else {
                    Text("No backtest yet for \(BTConfig.tfLabel(tf))").font(.caption2).foregroundColor(.gray)
                }
            }
            BacktestGateSwitch(engine: engine, method: m)
            if on, let line = engine.newStrategyStatus[s.rawValue] {
                Text(line).font(.caption2).foregroundColor(.white.opacity(0.8))
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}
