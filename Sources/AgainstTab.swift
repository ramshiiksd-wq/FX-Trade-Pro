import SwiftUI

// 4.19.0: the "Against" tab, the same file for the phone and for Windows. Three switches, all OFF at first; every fresh signal of the Analyze tab
// (all methods, 5M to 4H) is traded against: opposite (SL and TP swapped), after failure (when Analyze hit its SL), or same time with its own SL and TP.

enum AgainstTrade {
    static let d = UserDefaults.standard
    static var on: Bool { get { d.bool(forKey: "ag_on") } set { d.set(newValue, forKey: "ag_on") } }
    /// "After failure": wait until the Analyze trade hits its SL, then trade the other way with the method's own stop distance. Own switch, OFF at first.
    static var fail: Bool { get { d.bool(forKey: "ag_fail_on") } set { d.set(newValue, forKey: "ag_fail_on") } }
    static var anyOn: Bool { on || fail || now }
    /// "Same time": at the moment of the Analyze signal the trade against the method, with its own SL and TP (see `ownLevels`). Own switch, OFF at first.
    static var now: Bool { get { d.bool(forKey: "ag_now_on") } set { d.set(newValue, forKey: "ag_now_on") } }
    static var nowRR: Double { get { let v = d.double(forKey: "ag_now_rr"); return v > 0 ? v : 2 } set { d.set(newValue, forKey: "ag_now_rr") } }
    static var nowTrend: Bool { get { !d.bool(forKey: "ag_now_trend_off") } set { d.set(!newValue, forKey: "ag_now_trend_off") } }
    static func nowKey(_ st: AnalyzeStrategy, _ tf: Int) -> String { "ag_now_\(st.rawValue)_\(tf)" }
    static func nowAllowed(_ st: AnalyzeStrategy, _ tf: Int) -> Bool { d.object(forKey: nowKey(st, tf)) == nil ? tf >= 60 : d.bool(forKey: nowKey(st, tf)) }

    /// SL distance of a trade against the method: just behind the highest high (for a SELL) / lowest low (for a BUY) of the last 10 closed candles (+ 0.1 ATR),
    /// but always near the method's own SL size: 0.75 to 1.5 times it, at least $1. nil = the candles of this timeframe are not there yet.
    static func ownRisk(_ bars: [GoldCandle], tf: Int, side: Int, entry: Double, base: Double, at: Double) -> Double? {
        let len = Double(tf * 60), c = bars.filter { $0.time.timeIntervalSince1970 + len <= at + 1 }
        guard c.count >= 60, let last = c.last, last.time.timeIntervalSince1970 + 2 * len > at else { return nil }
        var atr = c[0].high - c[0].low, pc = c[0].close
        for b in c.dropFirst() { atr += (max(b.high, pc) - min(b.low, pc) - atr) / 14; pc = b.close }
        let w = c.suffix(10), far = side < 0 ? w.map(\.high).max()! - entry : entry - w.map(\.low).min()!
        return max(min(max(far + 0.1 * atr, 0.75 * base), 1.5 * base), 1)
    }
    /// One line per method: what "against" means for it.
    static func idea(_ st: AnalyzeStrategy) -> String {
        switch st {
        case .breakout, .simpleBreakout, .donchian96, .flagBreakout, .triangleBO, .londonORB, .nyORB, .insideBar, .goldRBreakout: return "Against: the breakout is false, price comes back into the range"
        case .momThrust, .momentum, .volumeSpike, .trendMove, .aiWatcher: return "Against: the fast move is finished, price turns back"
        case .srBounce, .stretch, .rsiFade, .asiaSweep, .orderBlock, .engulfing, .goldRSniper, .amdFvg: return "Against: no turn here, the level breaks and price goes on"
        default: return "Against: the pullback is not a pause, the trend turns"
        }
    }
    static var failRR: Double { get { let v = d.double(forKey: "ag_fail_rr"); return v > 0 ? v : 2 } set { d.set(newValue, forKey: "ag_fail_rr") } }
    /// After failure only with the 4H trend: ON at first (without it the test lost money).
    static var failTrend: Bool { get { !d.bool(forKey: "ag_fail_trend_off") } set { d.set(!newValue, forKey: "ag_fail_trend_off") } }
    static func failKey(_ st: AnalyzeStrategy, _ tf: Int) -> String { "ag_fail_\(st.rawValue)_\(tf)" }
    /// Every method; 1H and 4H start ON, 5M to 30M start OFF.
    static func failAllowed(_ st: AnalyzeStrategy, _ tf: Int) -> Bool { d.object(forKey: failKey(st, tf)) == nil ? tf >= 60 : d.bool(forKey: failKey(st, tf)) }
    /// false = swap (the SL is Analyze's TP, the TP is Analyze's SL). true = same distances as Analyze, on the other side.
    static var mirror: Bool { get { d.bool(forKey: "ag_mirror") } set { d.set(newValue, forKey: "ag_mirror") } }
    /// Own 4H trend switch of this tab, OFF at first: the opposite is taken every time.
    static var guard4H: Bool { get { d.bool(forKey: "ag_guard4h") } set { d.set(newValue, forKey: "ag_guard4h") } }
    static func key(_ st: AnalyzeStrategy, _ tf: Int) -> String { "ag_off_\(st.rawValue)_\(tf)" }
    static func allowed(_ st: AnalyzeStrategy, _ tf: Int) -> Bool { !d.bool(forKey: key(st, tf)) }          // every method starts ON
    static func setAllowed(_ st: AnalyzeStrategy, _ tf: Int, _ v: Bool) { d.set(!v, forKey: key(st, tf)) }
    static func levels(side: Int, entry: Double, sl: Double, tp: Double, mirror: Bool) -> (sl: Double, tp: Double) {
        mirror ? (entry + (entry - sl), entry - (tp - entry)) : (tp, sl)
    }
    static func money(_ v: Double) -> String { (v < 0 ? "−$" : "+$") + String(format: "%.2f", abs(v)) }
}

struct AgainstRow: Codable, Identifiable {
    var id: String, method: String, title: String, tf: Int, tag: String
    var side: Int                 // the opposite side: +1 BUY, -1 SELL
    var entry: Double, sl: Double, tp: Double
    var at: Double                // confirmed (unix)
    var state: String             // WAIT (FVG 50%: price must come to the entry first), OPEN, TP, SL, EXP, CANCEL
    var runaway: Double = 0       // WAIT only: cancelled when price goes this far the other way
    var startAt: Double = 0       // judged on candles from here
    var endedAt: Double = 0, pnl: Double = 0
    var order: String = ""        // what happened with the MT5 order
    var mirror: Bool = false
    // After failure (optional, so rows saved by the first version still load). state WATCH = the Analyze trade is still running
    var fail: Bool? = nil, oSL: Double? = nil, oTP: Double? = nil, risk: Double? = nil, unfilled: Bool? = nil
    var lockT: Double? = nil      // ... since the 5M candle that opened then
    var lockF: Double? = nil      // 4.20.0: the lock moved the SL to entry + this share of the way to TP
    var now: Bool? = nil          // same-time row
    var kind: Int { fail == true ? 1 : (now == true ? 2 : 0) }
    var isFail: Bool { fail == true }
    var open: Bool { state == "OPEN" || state == "WAIT" || state == "WATCH" }
}

@MainActor final class AgainstLog {
    static let shared = AgainstLog()
    static let key = "against_log_v1", keepDays = 21.0, keep = 4000, maxAge = 10 * 86400.0
    private(set) var rows: [AgainstRow] = [] { didSet { rev += 1 } }
    private(set) var rev = 0          // the tab counts again only when this changed
    private(set) var bars: [Int: [GoldCandle]] = [:]
    #if os(WASI)
    private static func read() -> Data? { UserDefaults.standard.data(forKey: key) }
    private static func write(_ rows: [AgainstRow]) { if let x = try? JSONEncoder().encode(rows) { UserDefaults.standard.set(x, forKey: key) } }
    static func changed() { FXHost.dirty = true }
    #else
    /// The phone keeps the list in its own file (up to 4,000 rows are too much for the settings file) and writes it in the background, in order.
    private static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(key + ".json")
    }()
    private static let queue = DispatchQueue(label: "against.log", qos: .utility)
    private static func read() -> Data? { try? Data(contentsOf: file) }
    private static func write(_ rows: [AgainstRow]) {
        let f = file
        queue.async { if let x = try? JSONEncoder().encode(rows) { try? x.write(to: f, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } }
    }
    static func changed() {}          // the engine's own updates redraw the tab
    #endif
    init() { if let x = Self.read(), let a = try? JSONDecoder().decode([AgainstRow].self, from: x) { rows = a } }
    func save() {
        let cut = Date().timeIntervalSince1970 - Self.keepDays * 86400
        // rows that never became a trade are only needed for a short time; open rows are always kept
        let quiet = Date().timeIntervalSince1970 - 2 * 86400, open = rows.filter { $0.open }
        let done = rows.filter { !$0.open && $0.endedAt >= ($0.state == "CANCEL" ? quiet : cut) }.sorted { $0.at > $1.at }.prefix(max(0, Self.keep - open.count))
        rows = (open + done).sorted { $0.at > $1.at }
        Self.write(rows)
    }
    func has(_ id: String) -> Bool { rows.contains { $0.id == id } }
    func add(_ r: AgainstRow) { rows.insert(r, at: 0) }
    func set(_ id: String, _ f: (inout AgainstRow) -> Void) { if let i = rows.firstIndex(where: { $0.id == id }) { f(&rows[i]) } }
    func clear() { rows.removeAll { !$0.open }; save() }

    /// One closed 5M candle. SL first when a candle touches both (the careful reading).
    static func judge(_ r: AgainstRow, _ open: Double, _ hi: Double, _ lo: Double, _ o: Double) -> AgainstRow {
        guard r.state == "OPEN", open + 1 >= r.startAt else { return r }
        var r = r; let s = Double(r.side), end = open + 300, way = abs(r.tp - r.entry), kept = r.lockF ?? 0
        let stop = kept > 0 ? r.entry + s * kept * way : r.sl                    // 4.20.0: the SL after the near-TP / Early lock (reached on an earlier candle)
        if s > 0 ? lo <= stop : hi >= stop {
            let px = s * (o - stop) < 0 && open > r.startAt ? o : stop           // opened past the SL: filled there
            r.state = kept > 0 ? "LOCK" : "SL"; r.pnl = s * (px - r.entry) - AnalyzeResultLog.spread; r.endedAt = end
        } else if s > 0 ? hi >= r.tp : lo <= r.tp { r.state = "TP"; r.pnl = s * (r.tp - r.entry) - AnalyzeResultLog.spread; r.endedAt = end }
        else if way > 0 { let k = SetupLock.keep((s > 0 ? hi - r.entry : r.entry - lo) / way, open); if k > kept { r.lockF = k; r.lockT = open } }
        return r
    }
    /// WATCH row, one closed 5M candle: Analyze's SL first (as in the test), then its TP. Returns the row and whether it just failed.
    static func watch(_ r: AgainstRow, _ open: Double, _ hi: Double, _ lo: Double, _ close: Double, trend: () -> Int) -> AgainstRow {
        guard r.state == "WATCH", open + 1 >= r.startAt, let oSL = r.oSL, let oTP = r.oTP, let risk = r.risk else { return r }
        var r = r; let up = r.side < 0, end = open + 300          // up = Analyze bought
        if r.unfilled == true {                                   // FVG 50%: Analyze waits for its price first
            if up ? lo <= r.entry : hi >= r.entry { r.unfilled = false }
            else if end - r.at >= 4 * 3600 || (up ? hi >= r.entry + r.runaway : lo <= r.entry - r.runaway) { r.state = "CANCEL"; r.endedAt = end; r.order = "Analyze's price never came"; return r }
            else { return r }
        }
        if up ? lo <= oSL : hi >= oSL {
            r.at = end; r.startAt = end; r.entry = close
            r.sl = ((close - Double(r.side) * risk) * 100).rounded() / 100
            r.tp = ((close + Double(r.side) * risk * AgainstTrade.failRR) * 100).rounded() / 100
            let h4 = AgainstTrade.failTrend ? trend() : r.side
            if h4 != r.side { r.state = "CANCEL"; r.endedAt = end; r.order = h4 == 0 ? "Analyze failed, but the 4H candles were not loaded yet" : "Analyze failed, but the 4H trend is not on this side" }
            else { r.state = "OPEN"; r.order = "" }
        } else if up ? hi >= oTP : lo <= oTP { r.state = "CANCEL"; r.endedAt = end; r.order = "Analyze reached its TP" }
        return r
    }
    /// After failure rows that just opened and still need their order.
    private(set) var failed: [String] = []
    func takeFailed() -> [AgainstRow] { let ids = failed; failed = []; return rows.filter { ids.contains($0.id) } }
    func candles(_ b: [Int: [GoldCandle]], now: Double) {
        bars = b
        let m5 = b[5] ?? []; guard !m5.isEmpty else { return }
        var ended = false
        for i in rows.indices where rows[i].state == "WATCH" {
            let from = rows[i].startAt
            for c in m5 where c.time.timeIntervalSince1970 + 1 >= from {
                let t = c.time.timeIntervalSince1970, was = rows[i].unfilled
                rows[i] = Self.watch(rows[i], t, c.high, c.low, c.close) { TrendGuard.bias(b[240] ?? [], now: t + 300).side }
                if rows[i].state != "WATCH" || was != rows[i].unfilled { ended = true }
                if rows[i].state == "OPEN" { failed.append(rows[i].id) }
                if rows[i].state != "WATCH" { break }
            }
            if rows[i].state == "WATCH", now - rows[i].at > Self.maxAge { rows[i].state = "CANCEL"; rows[i].endedAt = now; rows[i].order = "too old"; ended = true }
        }
        for i in rows.indices where rows[i].state == "OPEN" {
            var from = rows[i].startAt
            if let f = m5.first?.time.timeIntervalSince1970, f <= from + 1 { rows[i].lockF = nil; rows[i].lockT = nil }      // counted again from the start of the trade
            else if let t = rows[i].lockT { from = max(from, t + 300) }      // the first candles are gone: go on after the lock started
            for c in m5 where c.time.timeIntervalSince1970 + 1 >= from {
                rows[i] = Self.judge(rows[i], c.time.timeIntervalSince1970, c.high, c.low, c.open)
                if !rows[i].open { ended = true; break }
            }
            if rows[i].state == "OPEN", now - rows[i].at > Self.maxAge, let c = m5.last {
                rows[i].state = "EXP"; rows[i].endedAt = now; rows[i].pnl = Double(rows[i].side) * (c.close - rows[i].entry) - AnalyzeResultLog.spread; ended = true
            }
        }
        if ended { save(); Self.changed() }
    }
}

extension RealtimeGoldEngine {
    /// Called with every Analyze scan: turns each new signal around once.
    @MainActor func againstScan(_ results: [String: AnalyzeResult]) async {
        let now = Date().timeIntervalSince1970, log = AgainstLog.shared, mirror = AgainstTrade.mirror
        var new: [AgainstRow] = [], anyNew = false
        for s in AnalyzeTrade.signals(results: results, now: now, all: true) where !log.has(s.id) {
            let lv = AgainstTrade.levels(side: s.side, entry: s.entry, sl: s.sl, tp: s.tp, mirror: mirror)
            var r = AgainstRow(id: s.id, method: s.st.rawValue, title: s.st.title, tf: s.tf, tag: s.st.analyzeTag ?? s.st.btMethod.tag, side: -s.side,
                               entry: s.entry, sl: (lv.sl * 100).rounded() / 100, tp: (lv.tp * 100).rounded() / 100, at: s.confirmedAt, state: "OPEN")
            r.mirror = mirror
            r.startAt = (s.confirmedAt / 300).rounded(.down) * 300
            if s.st == .fvgCE {      // Analyze waits for the middle of the gap: so does the opposite
                r.state = "WAIT"; r.runaway = min(max(abs(s.entry - s.sl) / (s.wide ? WideSL.slFactor : 1) * 2, 2), 50)
            }
            log.add(r); new.append(r)
        }
        for s in AnalyzeTrade.signals(results: results, now: now, all: true) where !log.has("F|" + s.id) {
            let start = (s.confirmedAt / 300).rounded(.down) * 300, risk = abs(s.entry - s.sl)
            var r = AgainstRow(id: "F|" + s.id, method: s.st.rawValue, title: s.st.title, tf: s.tf, tag: s.st.analyzeTag ?? s.st.btMethod.tag, side: -s.side,
                               entry: s.entry, sl: 0, tp: 0, at: s.confirmedAt, state: "WATCH")
            r.fail = true; r.oSL = s.sl; r.oTP = s.tp; r.startAt = start
            r.risk = s.wide ? risk / WideSL.slFactor : risk           // the method's own stop distance, also with Wide ON
            if s.st == .fvgCE { r.unfilled = true; r.runaway = min(max((r.risk ?? risk) * 2, 2), 50) }
            log.add(r); anyNew = true
        }
        for s in AnalyzeTrade.signals(results: results, now: now, all: true) where !log.has("N|" + s.id) {
            // needs this timeframe's candles and the 4H trend of that moment; not there yet = tried again at the next scan
            guard let risk = AgainstTrade.ownRisk(log.bars[s.tf] ?? [], tf: s.tf, side: -s.side, entry: s.entry, base: abs(s.entry - s.sl) / (s.wide ? WideSL.slFactor : 1), at: s.confirmedAt) else { continue }
            let h4 = TrendGuard.bias(log.bars[240] ?? [], now: s.confirmedAt).side
            if AgainstTrade.nowTrend && h4 == 0 { continue }
            let up = Double(-s.side)
            var r = AgainstRow(id: "N|" + s.id, method: s.st.rawValue, title: s.st.title, tf: s.tf, tag: s.st.analyzeTag ?? s.st.btMethod.tag, side: -s.side, entry: s.entry,
                               sl: ((s.entry - up * risk) * 100).rounded() / 100, tp: ((s.entry + up * risk * AgainstTrade.nowRR) * 100).rounded() / 100, at: s.confirmedAt, state: "OPEN")
            r.now = true; r.risk = risk; r.startAt = (s.confirmedAt / 300).rounded(.down) * 300
            if AgainstTrade.nowTrend && h4 != -s.side { r.state = "CANCEL"; r.endedAt = now; r.order = "the 4H trend is not on this side" }
            else if s.st == .fvgCE { r.state = "WAIT"; r.runaway = min(max(abs(s.entry - s.sl) / (s.wide ? WideSL.slFactor : 1) * 2, 2), 50) }
            log.add(r); new.append(r)
        }
        let failed = log.takeFailed()
        if anyNew || !failed.isEmpty { log.save() }
        for r in failed { await againstOrder(r) }
        guard !new.isEmpty else { return }
        log.save()
        for r in new where r.state == "OPEN" { await againstOrder(r) }
        AgainstLog.changed(); objectWillChange.send()
    }

    /// Every few seconds: FVG 50% setups that wait for their price.
    @MainActor func againstTick() async {
        let log = AgainstLog.shared, px = analyzeLivePrice, now = Date().timeIntervalSince1970
        // the 4H candles (trend) and 5M candles (SL / TP) must be there, also when the Analyze tab was never opened
        if [5, 240].contains(where: { (analyzeMT5Series[$0]?.count ?? 0) < 60 || now - (analyzeMT5ReceivedAt[$0] ?? 0) > max(Double($0 * 60) * 1.5, 1800) }), !Self.goldMarketScheduledClosed() {
            await analyzeRequestMT5IfDue(selectedTF: 240)
        }
        guard px > 0 else { return }
        for r in log.rows where r.state == "WAIT" {
            let up = Double(-r.side)            // the side Analyze waits for
            if up * (px - r.entry) <= 0 {
                log.set(r.id) { $0.state = "OPEN"; $0.startAt = (now / 300).rounded(.down) * 300 + 300 }; log.save()
                if let x = log.rows.first(where: { $0.id == r.id }) { await againstOrder(x) }
            } else if now - r.at > 4 * 3600 || up * (px - r.entry) >= r.runaway {
                log.set(r.id) { $0.state = "CANCEL"; $0.endedAt = now; $0.order = "price never came to the entry" }; log.save()
            }
        }
    }

    @MainActor private func againstOrder(_ r: AgainstRow) async {
        let log = AgainstLog.shared
        let name = ["Against Trade", "After failure", "Same time"][r.kind]
        guard [AgainstTrade.on, AgainstTrade.fail, AgainstTrade.now][r.kind] else { log.set(r.id) { $0.order = name + " OFF" }; return }
        if r.isFail && Date().timeIntervalSince1970 - r.at > 330 { log.set(r.id) { $0.order = "NOT sent: it failed while the app was closed" }; return }
        guard let st = AnalyzeStrategy(rawValue: r.method), r.kind == 1 ? AgainstTrade.failAllowed(st, r.tf) : (r.kind == 2 ? AgainstTrade.nowAllowed(st, r.tf) : AgainstTrade.allowed(st, r.tf)) else { log.set(r.id) { $0.order = "method OFF" }; return }
        let live = analyzeLivePrice, px = live > 0 ? live : r.entry, s = Double(r.side), side = r.side > 0 ? "BUY" : "SELL", tf = AnalyzeTF.label(r.tf)
        var why = "", ok = false
        if s * (px - r.sl) <= 0 || s * (r.tp - px) <= 0 { why = "price \(String(format: "%.2f", px)) already past SL / TP" }
        else if r.kind == 0, AgainstTrade.guard4H, r.tf < 240, TrendGuard.shared.current(now: Date().timeIntervalSince1970) == -r.side { why = "against the 4H trend, 4H trend guard ON" }
        else {
            ok = await executeMT5Trade(direction: side, entry: px, sl: r.sl, tp: r.tp, timeframe: tf, strategyTag: r.tag, extras: ["against": 1], direct: true)
            if !ok { why = lastOrderAttempt }
        }
        log.set(r.id) { $0.order = ok ? "SENT" : "NOT sent: " + why }
        log.save()
        SignalJournal.shared.record(source: "Against", method: ["Against · ", "After failure · ", "Same time · "][r.kind] + r.title, tf: tf, side: side, entry: px, sl: r.sl, tp: r.tp, status: ok ? "SENT" : "BLOCKED", reason: ok ? ["opposite", "after-failure", "same-time against"][r.kind] + " order sent to MT5" : why)
    }
}

struct AgainstTab: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var tick = 0
    @State private var view = 0          // 0 = opposite, 1 = after failure, 2 = same time (chart, methods, results, days)
    @State private var tf = 15
    @State private var pick = ""          // chart: "" = the newest open trade, "all", or one trade (its id; also a closed one)
    @State private var toChart = 0        // a trade was tapped in a list: bring the chart into view
    #if os(WASI)
    @State private var showMethods = true
    private let chartHeight: CGFloat = 420
    #else
    @State private var showMethods = false      // 35 methods are a long list on a phone
    private let chartHeight: CGFloat = 320
    #endif
    @State private var resTF = 0
    @State private var dayIdx = 0
    @State private var kind = 0
    @State private var mine = 1          // 1 = only trades sent to MT5, 0 = every signal
    @State private var more = false

    var body: some View {
        NavigationStack {
            #if os(WASI)
            scroller
            #else
            ScrollViewReader { p in
                scroller.onChange(of: toChart) { _, _ in withAnimation { p.scrollTo("chart", anchor: .top) } }
            }
            #endif
        }
        .fxThemedCanvas()
    }
    private var scroller: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                tradeCard
                failCard
                nowCard
                viewCard
                #if os(WASI)
                chartCard
                #else
                chartCard.id("chart")
                #endif
                methodsCard
                resultsCard
                daysCard
                setupCard
                closedCard
                openCard
            }
            .padding(.horizontal, 16).padding(.top, 8).glassCardGroup()
        }
        .tabScrollClearance().fxNavyScroll().navigationTitle("Against Analyze").fxLargeTitle()
    }
    #if os(WASI)
    private func card(@ViewBuilder _ c: () -> MV) -> some View { box(VStack(alignment: .leading, spacing: 8, content: c)) }
    #else
    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View { box(VStack(alignment: .leading, spacing: 8, content: c).frame(maxWidth: .infinity, alignment: .leading)) }
    #endif
    private func box<V: View>(_ v: V) -> some View {
        v.padding(12).background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))
    }

    private func opt(_ name: String, _ on: Bool, _ text: String, push: Bool = false, _ f: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { v in f(v); tick += 1; if push { Task { await engine.publishBridgeConfigIfNeeded(force: true) } } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.caption.bold()).foregroundColor(on ? .green : .white)
                Text(text).font(.caption2).foregroundColor(Theme.muted)
            }
        }.tint(.green)
    }
    private var tradeCard: some View {
        let on = AgainstTrade.on, mirror = AgainstTrade.mirror
        return card {
            Toggle(isOn: Binding(get: { AgainstTrade.on }, set: { v in
                AgainstTrade.on = v; if v { AnalyzeTrade.on = false; view = 0 }
                tick += 1; Task { await engine.publishBridgeConfigIfNeeded(force: true) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AGAINST TRADE (OPPOSITE) \(on ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(on ? .green : .white)
                    Text("ON = every new Analyze signal is sent to MT5 the other way: Analyze BUY = SELL here, Analyze SELL = BUY here. While it is ON only the orders of this tab trade: Analyze Trade switches OFF, and the Signals tab, Pro tab, Auto Pick, News and the EA's own methods send nothing.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            Picker("SL and TP", selection: Binding(get: { AgainstTrade.mirror ? 1 : 0 }, set: { AgainstTrade.mirror = $0 == 1; tick += 1 })) {
                Text("Fully opposite").tag(0)
                Text("Same distances").tag(1)
            }.pickerStyle(.segmented)
            Text(mirror ? "SL and TP keep Analyze's distances, on the other side. For new signals."
                        : "SL = Analyze's TP, TP = Analyze's SL. For new signals.")
                .font(.caption2).foregroundColor(Theme.muted)
            Text(mirror ? "17-month test, all methods, spread included: 34% won, profit factor 0.88 older and 0.90 newest months. It lost money."
                        : "17-month test, all methods, spread included: 64% won, profit factor 0.83 older and 0.86 newest months. It lost money.")
                .font(.caption2.bold()).foregroundColor(.orange)
            opt("Break-even at +\(String(format: "%.1f", engine.beAllR))R", engine.beAllOn, "The EA moves the SL to entry + $0.30 once the trade is that far in profit. Same switch as on the Analyze tab. R is the SL distance: with Fully opposite the TP is nearer than that, so break-even does nothing there. It works for Same distances and After failure.", push: true) { engine.beAllOn = $0 }
            if engine.beAllOn {
                HStack {
                    Text("Move to break-even at").font(.caption2).foregroundColor(.white)
                    Spacer()
                    Text(String(format: "+%.1fR", engine.beAllR)).font(.caption.bold().monospacedDigit()).foregroundColor(.yellow)
                    Stepper("", onIncrement: { engine.beAllR = min(3, engine.beAllR + 0.5); tick += 1; Task { await engine.publishBridgeConfigIfNeeded(force: true) } },
                            onDecrement: { engine.beAllR = max(0.5, engine.beAllR - 0.5); tick += 1; Task { await engine.publishBridgeConfigIfNeeded(force: true) } })
                        .labelsHidden().fixedSize()
                }
            }
            opt("Near-TP profit lock", engine.nearLockOn, "At 90% of the way to TP the EA moves the SL to +50% of the target. Same switch as on the Analyze tab. Shown as LOCK in the results and counted with the TPs.", push: true) { engine.nearLockOn = $0 }
            EarlyLockSwitch(engine: engine)      // 4.20.0
            opt("Wide SL / TP \(AnalyzeTrade.wide ? "ON" : "OFF")", AnalyzeTrade.wide, "Same switch as on the Analyze tab: the opposite is taken from Analyze's wide levels.") { AnalyzeTrade.wide = $0 }
            opt("4H trend guard \(AgainstTrade.guard4H ? "ON" : "OFF")", AgainstTrade.guard4H, "This tab's own switch. OFF = the opposite of every signal. ON = opposite orders on 5M to 1H only with the 4H trend.") { AgainstTrade.guard4H = $0 }
            if on && !engine.isAutoTradeEnabled { Text("Auto Trade is OFF: nothing is sent until you start it on the Connect tab.").font(.caption2.bold()).foregroundColor(.orange) }
            if on && engine.mt5AccountType != "DEMO" { Text("Account type is \(engine.mt5AccountType): these orders use real money.").font(.caption2.bold()).foregroundColor(.red) }
            Text("Lot \(String(format: "%.2f", engine.mt5LotSize)) from the Connect tab. Every Analyze signal counts, also those Analyze Trade itself would hold back. The EA still keeps its max positions per direction and max spread.")
                .font(.caption2).foregroundColor(Theme.muted)
        }
    }

    private var failCard: some View {
        let on = AgainstTrade.fail
        return card {
            Toggle(isOn: Binding(get: { AgainstTrade.fail }, set: { v in
                AgainstTrade.fail = v; if v { AnalyzeTrade.on = false; view = 1 }
                tick += 1; Task { await engine.publishBridgeConfigIfNeeded(force: true) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AFTER FAILURE \(on ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(on ? .green : .white)
                    Text("Against the method, not only the signal: first wait. When the Analyze trade hits its SL, the method has failed, and then the other way is traded. If Analyze reaches its TP, nothing is done. Works on its own or together with the switch above.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            Text("SL = the method's own stop distance (Wide is not used). TP:").font(.caption2).foregroundColor(Theme.muted)
            Picker("TP", selection: Binding(get: { Int(AgainstTrade.failRR) }, set: { AgainstTrade.failRR = Double($0); tick += 1 })) {
                Text("1x SL").tag(1); Text("2x SL").tag(2); Text("3x SL").tag(3)
            }.pickerStyle(.segmented)
            opt("Only with the 4H trend", AgainstTrade.failTrend, "ON = traded only when the 4H trend is on the new side. Without it, all methods together lost in the test.") { AgainstTrade.failTrend = $0 }
            Text("17-month test, 1H, Wide OFF, 4H trend, TP 2x, spread included: 41% won, profit factor 1.31 older and 1.35 newest months; with max 2 per direction 1.24 and 1.11. 5M lost in the newest months, 15M was about zero. No promise: test on DEMO.")
                .font(.caption2.bold()).foregroundColor(.orange)
            if on && !engine.isAutoTradeEnabled { Text("Auto Trade is OFF: nothing is sent until you start it on the Connect tab.").font(.caption2.bold()).foregroundColor(.orange) }
            if on && engine.mt5AccountType != "DEMO" { Text("Account type is \(engine.mt5AccountType): these orders use real money.").font(.caption2.bold()).foregroundColor(.red) }
        }
    }
    private var nowCard: some View {
        let on = AgainstTrade.now
        return card {
            Toggle(isOn: Binding(get: { AgainstTrade.now }, set: { v in
                AgainstTrade.now = v; if v { AnalyzeTrade.on = false; view = 2 }
                tick += 1; Task { await engine.publishBridgeConfigIfNeeded(force: true) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SAME TIME AGAINST \(on ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(on ? .green : .white)
                    Text("At the same moment as the Analyze signal, the trade of somebody who does not believe the method. It has its own SL and TP: Analyze's SL and TP are not swapped and not used. Use one of the three switches at a time, or the same signal is traded twice.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            Text("SL = just behind the last 10-candle high (SELL) or low (BUY), about the size of the method's own SL: never more than 1.5 times it. If price gets there, the method was right. Wide is not used. TP:").font(.caption2).foregroundColor(Theme.muted)
            Picker("TP", selection: Binding(get: { Int(AgainstTrade.nowRR) }, set: { AgainstTrade.nowRR = Double($0); tick += 1 })) {
                Text("1x SL").tag(1); Text("2x SL").tag(2); Text("3x SL").tag(3)
            }.pickerStyle(.segmented)
            opt("Only with the 4H trend", AgainstTrade.nowTrend, "ON = traded only when the 4H trend is on the against side. Without it, all methods together lost in the test. For new signals.") { AgainstTrade.nowTrend = $0 }
            Text("17-month test, 1H, 4H trend, TP 2x, spread included: 39% won, profit factor 1.24 older, but only 35% and 1.05 in the newest months: about zero. 5M and 15M lost a little, 30M and 4H were zero in the newest months. After failure was better. Test on DEMO only.")
                .font(.caption2.bold()).foregroundColor(.orange)
            if on && !engine.isAutoTradeEnabled { Text("Auto Trade is OFF: nothing is sent until you start it on the Connect tab.").font(.caption2.bold()).foregroundColor(.orange) }
            if on && engine.mt5AccountType != "DEMO" { Text("Account type is \(engine.mt5AccountType): these orders use real money.").font(.caption2.bold()).foregroundColor(.red) }
        }
    }
    private var viewCard: some View {
        card {
            Text("SHOW BELOW").font(.caption.bold()).foregroundColor(.white)
            Picker("Show", selection: Binding(get: { view }, set: { view = $0; pick = "" })) { Text("Opposite").tag(0); Text("After failure").tag(1); Text("Same time").tag(2) }.pickerStyle(.segmented)
            Text("RESULTS AND DAYS OF").font(.caption.bold()).foregroundColor(.white)
            Picker("Results of", selection: $mine) { Text("My trades (sent to MT5)").tag(1); Text("All signals").tag(0) }.pickerStyle(.segmented)
        }
    }
    private struct Sum {
        var tp = 0, sl = 0, net = 0.0
        var win: String { tp + sl > 0 ? "\(Int((100.0 * Double(tp) / Double(tp + sl)).rounded()))%" : "–" }
        mutating func add(_ r: AgainstRow) { if r.state == "TP" || r.state == "LOCK" { tp += 1; net += r.pnl } else if r.state == "SL" { sl += 1; net += r.pnl } else if r.state == "EXP" { net += r.pnl } }
    }
    /// Everything the cards count, worked out once per change of the list (the tab is drawn again with every price tick).
    private final class Stats {
        var key = "", open: [AgainstRow] = [], all = Sum(), tf: [Int: Sum] = [:], day: [Int: Sum] = [:], method: [String: Sum] = [:]
        var began: [Int: [AgainstRow]] = [:], ended: [Int: [AgainstRow]] = [:]      // by trading day: opened / closed on it
    }
    @MainActor private static let memo = Stats()
    /// `mine`: the results and the day list count the trades of the setups in use (sent to MT5), or every signal. The method buttons count every signal.
    private var stats: Stats {
        let log = AgainstLog.shared, m = Self.memo, key = "\(view)|\(mine)|\(log.rev)"
        if m.key == key { return m }
        m.key = key; m.open = []; m.all = Sum(); m.tf = [:]; m.day = [:]; m.method = [:]; m.began = [:]; m.ended = [:]
        for r in log.rows where r.kind == view {
            if r.open { m.open.append(r) }
            let done = r.state == "TP" || r.state == "LOCK" || r.state == "SL" || r.state == "EXP"
            if done { m.method["\(r.method)|\(r.tf)", default: Sum()].add(r) }
            guard mine == 0 || r.order == "SENT", done || r.state == "OPEN" else { continue }
            m.began[AnalyzeResultLog.dayId(r.at), default: []].append(r)
            guard done else { continue }
            let d = AnalyzeResultLog.dayId(r.endedAt)
            m.all.add(r); m.tf[r.tf, default: Sum()].add(r); m.day[d, default: Sum()].add(r); m.ended[d, default: []].append(r)
        }
        return m
    }
    private func opened(_ day: Int) -> [AgainstRow] { stats.began[day] ?? [] }
    private var kindName: String { ["opposite", "after-failure", "same-time"][view] }

    /// Open trades of this timeframe, newest first (the same choice as the results: my trades or all signals). The numbers are the ones on the chart.
    private func chartRows(_ t: Int) -> [AgainstRow] {
        Array(stats.open.filter { $0.tf == t && $0.state == "OPEN" && (mine == 0 || $0.order == "SENT") }.sorted { ($1.at, $0.id) < ($0.at, $1.id) }.prefix(12))
    }
    private func showOnChart(_ r: AgainstRow) {
        guard r.state != "WATCH" else { return }          // no SL / TP yet
        tf = r.tf; pick = r.id; toChart += 1
        #if os(WASI)
        FXHost.send("chart")
        #endif
    }
    private func chip(_ text: String, on: Bool, color: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Text(text).font(.caption2.bold()).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(on ? color : Color.white.opacity(0.10))).foregroundColor(on ? .black : .white)
        }.buttonStyle(.plain)
    }
    /// As on the Analyze tab: ONE trade is drawn, the others are numbered buttons; "All" draws them together with short labels.
    private var chartCard: some View {
        let rows = chartRows(tf), all = pick == "all" && rows.count > 1
        let chosen = AgainstLog.shared.rows.first { $0.id == pick && $0.tf == tf && $0.kind == view && $0.sl > 0 }
        let one: AgainstRow? = chosen ?? rows.first
        let drawn: [AgainstRow] = all ? rows : (one.map { [$0] } ?? [])
        let boxes: [AnalyzeLWBox] = drawn.map { r in
            let num = rows.firstIndex { $0.id == r.id }.map { "#\($0 + 1) " } ?? "", side = r.side > 0 ? "BUY" : "SELL"
            let end = r.state == "OPEN" ? "" : " · \(r.state == "EXP" ? "Expired" : r.state) " + AgainstTrade.money(r.pnl)
            var box = AnalyzeLWBox(id: r.id, title: r.title, side: r.side, entry: r.entry, sl: r.sl, tp: r.tp, start: Int(r.at) - r.tf * 60, ghost: false,
                                color: r.side > 0 ? "#26a69a" : "#ef5350", label: all ? num + side : num + r.title + " · " + side + " · " + FastFmt.dubai(r.at, "HH:mm") + " Dubai" + end)
            if r.state == "OPEN" { box.addLock(keep: r.lockF ?? 0) }      // 4.20.0
            return box
        }
        let first = drawn.map(\.at).min() ?? 0, last = AgainstLog.shared.bars[tf]?.last?.time.timeIntervalSince1970 ?? 0
        let bars = first > 0 ? min(max(Int((last - first) / Double(tf * 60)) + 25, 90), 260) : 90          // the start of the trade is on the screen
        return card {
            Picker("Timeframe", selection: Binding(get: { tf }, set: { tf = $0; if pick != "all" { pick = "" } })) {
                ForEach(AnalyzeTrade.tfs, id: \.self) { t in Text(chartRows(t).isEmpty ? AnalyzeTF.label(t) : "\(AnalyzeTF.label(t)) · \(chartRows(t).count)").tag(t) }
            }.pickerStyle(.segmented)
            if rows.isEmpty && one == nil {
                Text(mine == 1 ? "No open \(kindName) trade on \(AnalyzeTF.label(tf)). Choose \"All signals\" above to see every signal." : "No open \(kindName) signal on \(AnalyzeTF.label(tf))").font(.caption.bold()).foregroundColor(.yellow)
            }
            if !rows.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if rows.count > 1 { chip("All \(rows.count)", on: all, color: .yellow) { pick = "all" } }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                            chip("#\(i + 1) \(r.title) \(r.side > 0 ? "BUY" : "SELL")", on: !all && one?.id == r.id, color: r.side > 0 ? .green : .red) { pick = r.id }
                        }
                    }
                }
            }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("OPEN TRADES · \(rows.count) (numbers match the chart)").font(.caption2.bold()).foregroundColor(Theme.muted)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in numbered(i + 1, r, on: !all && one?.id == r.id) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
            }
            if !all, let r = one { levels(r) }
            AnalyzeLWChartView(tf: tf, bars: AgainstLog.shared.bars[tf] ?? [], livePrice: engine.analyzeLivePrice, boxes: boxes, focusId: all ? nil : one?.id, editing: false, editSL: nil, editTP: nil,
                               visibleBars: bars, emptyText: "Waiting for MT5 candles", prevClose: 0, title: "AGAINST · XAUUSD", onFocus: { pick = $0 }, onEdit: { _, _ in })
                .frame(height: chartHeight)
            if all { Text("Tap a box or a number to see one trade alone.").font(.caption2).foregroundColor(Theme.muted) }
        }
    }
    /// One line of the numbered list, as ACTIVE SETUPS on the Analyze tab. A tap shows this trade alone.
    private func numbered(_ n: Int, _ r: AgainstRow, on: Bool) -> some View {
        let live = engine.analyzeLivePrice, m = live > 0 ? Double(r.side) * (live - r.entry) : 0
        let dot: Color = AnalyzeStrategy(rawValue: r.method).map { AnalyzeStyle.color($0) } ?? .yellow
        return Button { pick = r.id } label: {
            HStack(alignment: .top, spacing: 8) {
                Text(String(n)).font(.caption2.bold()).foregroundColor(.black).frame(width: 18, height: 18).background(Circle().fill(dot))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(r.title) · \(r.side > 0 ? "BUY" : "SELL")").font(.caption.bold()).foregroundColor(on ? .yellow : .white)
                    Text(String(format: "entry %.2f · SL %.2f · TP %.2f", r.entry, r.sl, r.tp)).font(.caption2.monospacedDigit()).foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                Text(AgainstTrade.money(m)).font(.caption.bold().monospacedDigit()).fixedSize().foregroundColor(m < 0 ? .red : .green)
            }
        }.buttonStyle(.plain)
    }
    private func levelBox(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit()).foregroundColor(color).lineLimit(2).minimumScaleFactor(0.7)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(color.opacity(0.45), lineWidth: 1))
    }
    /// The trade on the chart in numbers: the same boxes as on the Analyze tab.
    private func levels(_ r: AgainstRow) -> some View {
        let live = engine.analyzeLivePrice, m = r.state == "OPEN" ? Double(r.side) * (live - r.entry) : r.pnl
        let now: String = r.state == "WAIT" ? "Waiting for its price" : (r.state == "OPEN" ? (live > 0 ? String(format: "Now %.2f · ", live) + AgainstTrade.money(m) + (m >= 0 ? " in profit" : " in loss") : "")
                          : "\(r.state == "TP" ? "Take profit hit" : r.state == "LOCK" ? "Closed by the lock" : (r.state == "SL" ? "Stop loss hit" : "Expired")) · " + AgainstTrade.money(m))
        return VStack(alignment: .leading, spacing: 6) {
            levelBox("\(r.title) \(AnalyzeTF.label(r.tf)) · \(r.side > 0 ? "BUY" : "SELL") at \(String(format: "%.2f", r.entry)) · \(FastFmt.dubai(r.at, "HH:mm")) Dubai", r.side > 0 ? AnalyzeStyle.long : AnalyzeStyle.short)
            HStack(spacing: 6) {
                levelBox(String(format: "Stop loss %.2f · ", r.sl) + AgainstTrade.money(-abs(r.entry - r.sl)), AnalyzeStyle.short)
                levelBox(String(format: "Take profit %.2f · ", r.tp) + AgainstTrade.money(abs(r.tp - r.entry)), AnalyzeStyle.long)
            }
            Text(now).font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor(r.state == "WAIT" ? .yellow : (m >= 0 ? AnalyzeStyle.long : AnalyzeStyle.short))
            if r.state == "OPEN", let t = EarlyLock.line(side: r.side, entry: r.entry, tp: r.tp, keep: r.lockF ?? 0) {      // 4.20.0
                Text(t).font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor((r.lockF ?? 0) > 0 ? .orange : .cyan)
            }
            if !r.order.isEmpty { Text("Order: " + r.order).font(.caption2).foregroundColor(Theme.muted) }
        }
    }

    private func sumLine(_ name: String, _ s: Sum) -> some View {
        HStack {
            Text(name).font(.caption.bold()).foregroundColor(.white).frame(width: 70, alignment: .leading)
            Text("\(s.tp) TP").font(.caption.monospacedDigit()).foregroundColor(.green)
            Text("\(s.sl) SL").font(.caption.monospacedDigit()).foregroundColor(.red)
            Text(s.win).font(.caption.bold().monospacedDigit()).foregroundColor(.white)
            Spacer()
            Text(AgainstTrade.money(s.net)).font(.caption.bold().monospacedDigit()).foregroundColor(s.net < 0 ? .red : .green)
        }
    }
    private var resultsCard: some View {
        let today = AnalyzeResultLog.dayId(Date().timeIntervalSince1970)
        return card {
            Text(["RESULTS OF THE OPPOSITE SIGNALS", "RESULTS AFTER FAILURE", "RESULTS SAME TIME AGAINST"][view]).font(.caption.bold()).foregroundColor(.white)
            sumLine("Today", stats.day[today] ?? Sum())
            sumLine("21 days", stats.all)
            ForEach(AnalyzeTrade.tfs, id: \.self) { t in sumLine(AnalyzeTF.label(t), stats.tf[t] ?? Sum()) }
            Text(mine == 1 ? "Only the trades this tab sent to MT5. TP and SL are followed on the candles by the app, so MT5 can differ a little (the EA may refuse an order, or move the SL). $ = gold price move after $0.40 spread, not your account money." : "Counts every signal of this kind since it was added, also with its switch OFF. $ = gold price move after $0.40 spread, not your account money. Signals are missed while the app is closed.")
                .font(.caption2).foregroundColor(Theme.muted)
        }
    }

    /// A list row: a tap shows that trade alone on the chart (as the results rows on the Analyze tab).
    private func row(_ r: AgainstRow, live: Double) -> some View {
        Button { showOnChart(r) } label: { rowBody(r, live: live) }.buttonStyle(.plain)
    }
    private func rowBody(_ r: AgainstRow, live: Double) -> some View {
        let up = r.side > 0, m = r.state == "OPEN" && live > 0 ? Double(r.side) * (live - r.entry) : r.pnl
        return HStack(alignment: .top, spacing: 8) {
            Text(r.open ? (r.state == "OPEN" ? "OPEN" : "WAIT") : r.state).font(.caption2.bold()).foregroundColor(.black).padding(.horizontal, 6).padding(.vertical, 3)
                .fixedSize().background(RoundedRectangle(cornerRadius: 6).fill(r.state == "TP" || r.state == "LOCK" ? Color.green : (r.state == "SL" ? Color.red : Color.yellow)))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(r.title) \(AnalyzeTF.label(r.tf)) · \(up ? "BUY" : "SELL")").font(.caption.bold()).foregroundColor(up ? .green : .red)
                Text(r.state == "WATCH" ? String(format: "Analyze %@ %.2f is running. If it hits its SL %.2f: %@ here", up ? "SELL" : "BUY", r.entry, r.oSL ?? 0, up ? "BUY" : "SELL")
                     : String(format: r.isFail ? "Analyze %@ failed · here: entry %.2f · SL %.2f · TP %.2f" : "Analyze: %@ · here: entry %.2f · SL %.2f · TP %.2f", up ? "SELL" : "BUY", r.entry, r.sl, r.tp)).font(.caption2.monospacedDigit()).foregroundColor(.white)
                Text(FastFmt.dubai(r.open ? r.at : r.endedAt, "dd MMM HH:mm") + (r.order.isEmpty ? "" : " · " + r.order)).font(.caption2).foregroundColor(Theme.muted)
            }
            Spacer()
            if r.state != "WAIT" && r.state != "WATCH" && r.state != "CANCEL" { Text(AgainstTrade.money(m)).font(.caption.bold().monospacedDigit()).fixedSize().foregroundColor(m < 0 ? .red : .green) }
        }
    }
    private var openCard: some View {
        let o = stats.open.sorted { ($0.state == "OPEN" ? 0 : 1, -$0.at) < ($1.state == "OPEN" ? 0 : 1, -$1.at) }, live = engine.analyzeLivePrice
        return card {
            Text(view == 1 ? "OPEN \(o.filter { $0.state == "OPEN" }.count) · WAITING FOR A FAILURE \(o.filter { $0.state == "WATCH" }.count)" : "OPEN NOW · \(o.count)").font(.caption.bold()).foregroundColor(.white)
            if !o.isEmpty { Text("Tap a trade to see it on the chart.").font(.caption2).foregroundColor(Theme.muted) }
            if o.isEmpty { Text(view == 2 ? "The next Analyze signal with the 4H trend on the against side shows here." : "The next Analyze signal shows here, turned around.").font(.caption2).foregroundColor(Theme.muted) }
            ForEach(Array(o.prefix(25))) { r in row(r, live: live) }
            if o.count > 25 { Text("and \(o.count - 25) older").font(.caption2).foregroundColor(Theme.muted) }
        }
    }
    /// Trading days that have closed opposite signals, newest first (a day opens and closes with the gold market, as on the Analyze tab).
    private var days: [Int] {
        var a = Set(stats.day.keys).union(stats.began.keys)
        a.insert(AnalyzeResultLog.dayId(Date().timeIntervalSince1970)); return a.sorted(by: >)
    }
    private var daysCard: some View {
        let ds = days, d = min(dayIdx, ds.count - 1), id = ds[d]
        return card {
            Text("DAY BY DAY").font(.caption.bold()).foregroundColor(.white)
            ForEach(Array(ds.enumerated()), id: \.element) { i, x in
                let s = stats.day[x] ?? Sum()
                Button { dayIdx = i } label: {
                    HStack {
                        Text((i == 0 ? "Today · " : "") + AnalyzeResultLog.dayLabel(x)).font(.caption.bold()).foregroundColor(x == id ? .yellow : .white)
                        Spacer()
                        Text("\(opened(x).count) opened").font(.caption.monospacedDigit()).foregroundColor(.yellow)
                        Text("\(s.tp) TP").font(.caption.monospacedDigit()).foregroundColor(.green)
                        Text("\(s.sl) SL").font(.caption.monospacedDigit()).foregroundColor(.red)
                        Text(s.win).font(.caption.bold().monospacedDigit()).foregroundColor(.white)
                        Text(AgainstTrade.money(s.net)).font(.caption.bold().monospacedDigit()).foregroundColor(s.net < 0 ? .red : .green).fixedSize()
                    }.padding(.vertical, 3)
                }.buttonStyle(.plain)
            }
            Text("Tap a day to see its setups and trades. Opened = started on that day; TP and SL = closed on that day. 21 days are kept.").font(.caption2).foregroundColor(Theme.muted)
        }
    }
    private struct SetupDay: Identifiable { let id: String, title: String, tf: Int; var n = 0, open = 0, tp = 0, sl = 0, net = 0.0 }
    /// The chosen day, setup by setup: how many opened, TP, SL, net.
    private var setupCard: some View {
        let ds = days, id = ds[min(dayIdx, ds.count - 1)]
        var m: [String: SetupDay] = [:]
        func at(_ r: AgainstRow, _ f: (inout SetupDay) -> Void) { let k = "\(r.method)|\(r.tf)"; f(&m[k, default: SetupDay(id: k, title: r.title, tf: r.tf)]) }
        let o = opened(id)
        for r in o { at(r) { $0.n += 1; if r.state == "OPEN" { $0.open += 1 } } }
        for r in stats.ended[id] ?? [] { at(r) { $0.net += r.pnl; if r.state == "TP" || r.state == "LOCK" { $0.tp += 1 } else if r.state == "SL" { $0.sl += 1 } } }
        let list = m.values.sorted { ($1.n, $1.tp + $1.sl, $0.id) < ($0.n, $0.tp + $0.sl, $1.id) }
        return card {
            Text("SETUPS OF THIS DAY · " + AnalyzeResultLog.dayLabel(id)).font(.caption.bold()).foregroundColor(.white)
            Text("\(o.count) opened: \(o.filter { $0.side > 0 }.count) BUY, \(o.filter { $0.side < 0 }.count) SELL · \(o.filter { $0.state == "OPEN" }.count) of them still open").font(.caption).foregroundColor(.yellow)
            if list.isEmpty { Text(mine == 1 ? "No trade was sent to MT5 on this day." : "No signal on this day.").font(.caption2).foregroundColor(Theme.muted) }
            ForEach(list) { x in
                HStack {
                    Text("\(x.title) \(AnalyzeTF.label(x.tf))").font(.caption.bold()).foregroundColor(.white)
                    Spacer()
                    Text("\(x.n) opened").font(.caption.monospacedDigit()).foregroundColor(.yellow)
                    Text("\(x.tp) TP").font(.caption.monospacedDigit()).foregroundColor(.green)
                    Text("\(x.sl) SL").font(.caption.monospacedDigit()).foregroundColor(.red)
                    Text(AgainstTrade.money(x.net)).font(.caption.bold().monospacedDigit()).foregroundColor(x.net < 0 ? .red : .green).fixedSize()
                }
            }
        }
    }
    private var closedCard: some View {
        let ds = days, d = min(dayIdx, ds.count - 1), id = ds[d]
        let c = (stats.ended[id] ?? []).filter { resTF == 0 || $0.tf == resTF }.sorted { $0.endedAt > $1.endedAt }
        let s = c.reduce(into: Sum()) { $0.add($1) }, exp = c.filter { $0.state == "EXP" }.count
        let list = kind == 3 ? opened(id).filter { $0.state == "OPEN" && (resTF == 0 || $0.tf == resTF) }.sorted { $0.at > $1.at } : c.filter { kind == 0 || (kind == 1 ? $0.state == "TP" || $0.state == "LOCK" : $0.state == "SL") }
        return card {
            HStack {
                Button { dayIdx = min(d + 1, ds.count - 1); more = false } label: { Image(systemName: "chevron.left.circle.fill").font(.title3) }.buttonStyle(.plain).foregroundColor(d + 1 < ds.count ? .yellow : Theme.muted)
                Spacer()
                VStack(spacing: 1) {
                    Text((d == 0 ? "Today · " : "") + AnalyzeResultLog.dayLabel(id)).font(.subheadline.bold()).foregroundColor(.white)
                    Text(AnalyzeResultLog.dayHours(id)).font(.caption2).foregroundColor(Theme.muted)
                }
                Spacer()
                Button { dayIdx = max(d - 1, 0); more = false } label: { Image(systemName: "chevron.right.circle.fill").font(.title3) }.buttonStyle(.plain).foregroundColor(d > 0 ? .yellow : Theme.muted)
            }
            HStack {
                Text("\(s.tp) TP").font(.caption.bold()).foregroundColor(.green)
                Text("\(s.sl) SL").font(.caption.bold()).foregroundColor(.red)
                if exp > 0 { Text("\(exp) expired").font(.caption).foregroundColor(Theme.muted) }
                Text("\(s.win) win").font(.caption.bold()).foregroundColor(.white)
                Spacer()
                Text("Net " + AgainstTrade.money(s.net)).font(.caption.bold().monospacedDigit()).foregroundColor(s.net < 0 ? .red : .green)
            }
            Picker("Timeframe", selection: $resTF) { Text("All").tag(0); ForEach(AnalyzeTrade.tfs, id: \.self) { Text(AnalyzeTF.label($0)).tag($0) } }.pickerStyle(.segmented)
            Picker("Result", selection: $kind) { Text("Closed").tag(0); Text("TP only").tag(1); Text("SL only").tag(2); Text("Still open").tag(3) }.pickerStyle(.segmented)
            if list.isEmpty { Text(kind == 3 ? "Nothing of this day is still open." : "Nothing closed here yet.").font(.caption2).foregroundColor(Theme.muted) }
            ForEach(Array(list.prefix(more ? 400 : 40))) { r in row(r, live: kind == 3 ? engine.analyzeLivePrice : 0) }
            if list.count > 40 && !more { Button { more = true } label: { Text("Show all \(list.count)").font(.caption.bold()) }.buttonStyle(.plain).foregroundColor(.yellow) }
        }
    }
    private func may(_ st: AnalyzeStrategy, _ t: Int) -> Bool { view == 1 ? AgainstTrade.failAllowed(st, t) : (view == 2 ? AgainstTrade.nowAllowed(st, t) : AgainstTrade.allowed(st, t)) }
    private func setMay(_ st: AnalyzeStrategy, _ t: Int, _ v: Bool) { if view == 1 { AgainstTrade.d.set(v, forKey: AgainstTrade.failKey(st, t)) } else if view == 2 { AgainstTrade.d.set(v, forKey: AgainstTrade.nowKey(st, t)) } else { AgainstTrade.setAllowed(st, t, v) } }
    private var methodsCard: some View {
        let ms = AnalyzeTrade.methods.filter { !$0.falseBreak }, all = ms.flatMap { m in AnalyzeTrade.tfs.filter { m.runs(on: $0) }.map { (m, $0) } }
        let n = all.filter { may($0.0, $0.1) }.count
        return card {
            Text("\(["OPPOSITE", "AFTER FAILURE", "SAME TIME"][view]): METHODS THAT MAY TRADE · \(n) of \(all.count) ON").font(.caption.bold()).foregroundColor(.white)
            Text("Tap a timeframe to switch all its methods, or one method below.").font(.caption2).foregroundColor(Theme.muted)
            HStack(spacing: 6) {
                ForEach(AnalyzeTrade.tfs, id: \.self) { t in
                    let list = all.filter { $0.1 == t }, on = list.contains { may($0.0, t) }
                    Button { for x in list { setMay(x.0, t, !on) }; tick += 1 } label: {
                        Text("\(AnalyzeTF.label(t)) \(on ? "ON" : "OFF")").font(.caption2.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.green.opacity(0.35) : Color.white.opacity(0.06)))
                    }.buttonStyle(.plain)
                }
            }
            Button { showMethods.toggle() } label: { Text(showMethods ? "Hide methods" : "Show every method").font(.caption2.bold()) }.buttonStyle(.plain).foregroundColor(.yellow)
            if showMethods {
                ForEach(ms) { st in
                    let run = AnalyzeTrade.tfs.filter { st.runs(on: $0) }
                    if !run.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(st.title).font(.caption2.bold()).foregroundColor(.white)
                            if view == 2 { Text(AgainstTrade.idea(st)).font(.caption2).foregroundColor(Theme.muted) }
                            HStack(spacing: 6) {
                                ForEach(run, id: \.self) { t in
                                    let on = may(st, t), s = stats.method["\(st.rawValue)|\(t)"] ?? Sum()
                                    Button { setMay(st, t, !on); tick += 1 } label: {
                                        VStack(spacing: 1) {
                                            Text("\(AnalyzeTF.label(t)) \(on ? "ON" : "OFF")").font(.caption2.bold())
                                            Text("\(s.tp)TP/\(s.sl)SL").font(.system(size: 9).monospacedDigit())
                                        }.frame(maxWidth: .infinity).padding(.vertical, 4)
                                            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.green.opacity(0.35) : Color.white.opacity(0.06)))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
