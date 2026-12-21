import SwiftUI
import UIKit

// 4.6.0: ANALYZE AUTO PICK (Analyze tab, above the Results log). OFF by default.
// The Analyze tab's paper results (every method on every timeframe) are counted per method + timeframe over the last N days.
// When a method's best timeframe hits TP often enough (min trades, min TP %, net > 0), Auto Pick switches that method ON on its
// own card and sets its timeframe to that best one, so the method's NORMAL order path takes the positions (Power, Auto Trade, MT5,
// max positions, backtest gate, trading hours all still apply). When it stops qualifying, Auto Pick switches it OFF again.
// Only methods Auto Pick switched ON itself are changed: a method you switched ON yourself keeps your switch and timeframe.
// Each method has its own "allow" switch. Covered: the methods with an ON / OFF card and a timeframe picker
// (Backtest Picks + Volume spike, Momentum, Simple Breakout, EMA 9 cross).
// While Auto Pick is ON the app also runs the Analyze scan every 5 minutes in the background of the open app, so results keep coming
// when the Analyze tab is closed.

struct TPStatRow: Codable { var id: String; var m: String; var tf: Int; var o: String; var pnl: Double; var t: TimeInterval; var w: Bool? = nil }

final class AnalyzeTPStats {
    static let shared = AnalyzeTPStats()
    private let key = "analyze_tp_stats_v1"
    private let lock = NSLock()
    private var rows: [TPStatRow] = [] { didSet { version += 1 } }
    private var version = 0                       // 4.9.0: stats() result cached until rows change (smooth scrolling)
    private var memo: (key: String, value: [String: [Int: Stat]])? = nil

    init() {
        if let d = UserDefaults.standard.data(forKey: key), let a = try? JSONDecoder().decode([TPStatRow].self, from: d) { rows = a }
        if !UserDefaults.standard.bool(forKey: "fvgce_stats_reset_416") {      // 4.16.0: old FVG 50% counts include TPs that were never filled
            rows = rows.filter { $0.m != "fvgCE" }
            if let d = try? JSONEncoder().encode(rows) { UserDefaults.standard.set(d, forKey: key) }
            UserDefaults.standard.set(true, forKey: "fvgce_stats_reset_416")
        }
    }

    /// 4.6.3: backtest seed rows (ids start with "bt|"); a fresh seed replaces the old one.
    func recordRows(_ list: [TPStatRow]) {
        lock.lock(); defer { lock.unlock() }
        rows = rows.filter { !$0.id.hasPrefix("bt|") } + list
        rows.sort { $0.t < $1.t }
        if rows.count > 8000 { rows = Array(rows.suffix(8000)) }
        if let d = try? JSONEncoder().encode(rows) { UserDefaults.standard.set(d, forKey: key) }
    }
    var hasSeed: Bool { lock.lock(); defer { lock.unlock() }; return rows.contains { $0.id.hasPrefix("bt|") } }

    func record(_ list: [AnalyzeLogEntry]) {
        guard !list.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let have = Set(rows.map(\.id))
        for e in list where !have.contains(e.id) {
            rows.append(TPStatRow(id: e.id, m: e.method, tf: e.tf, o: e.outcome, pnl: e.pnl, t: e.endedAt, w: e.wide))
        }
        let cutoff = Date().timeIntervalSince1970 - 90 * 86400
        rows = rows.filter { $0.t >= cutoff }
        if rows.count > 8000 { rows = Array(rows.suffix(8000)) }
        if let d = try? JSONEncoder().encode(rows) { UserDefaults.standard.set(d, forKey: key) }
    }

    struct Stat { var tp = 0; var sl = 0; var net = 0.0
        var n: Int { tp + sl }
        var tpPct: Double { n > 0 ? Double(tp) * 100 / Double(n) : 0 }
    }

    /// method raw value -> tf -> stat, over the last `days` days. Expired / Exit count as TP when they ended in profit, else SL.
    /// 4.17.0: Wide SL / TP results are counted apart (Auto Pick switches on the Signals cards, which trade the normal levels).
    func stats(days: Int, wide: Bool = false) -> [String: [Int: Stat]] {
        lock.lock()
        let mk = "\(days)|\(wide)|\(version)|\(Int(Date().timeIntervalSince1970 / 300))"
        if let m = memo, m.key == mk { lock.unlock(); return m.value }
        let all = rows; lock.unlock()
        let cutoff = Date().timeIntervalSince1970 - Double(days) * 86400
        var out: [String: [Int: Stat]] = [:]
        for r in all where r.t >= cutoff && (r.w == true) == wide {
            var s = out[r.m, default: [:]][r.tf, default: Stat()]
            let win = r.o == "TP" || (r.o != "SL" && r.pnl > 0)
            if win { s.tp += 1 } else { s.sl += 1 }
            s.net += r.pnl
            out[r.m, default: [:]][r.tf] = s
        }
        lock.lock(); memo = (mk, out); lock.unlock()
        return out
    }

    /// 4.6.0: every Analyze result kept (90 days) as CSV, newest first.
    func csv() -> String {
        lock.lock(); let all = rows.sorted { $0.t > $1.t }; lock.unlock()
        var out = ["Ended (Dubai),Method,Timeframe,Result,Side,Price move $,Wide"]
        for r in all {
            let title = AnalyzeStrategy(rawValue: r.m)?.title ?? r.m
            let side = r.id.hasSuffix("|-1") ? "SELL" : "BUY"
            out.append([TradeHistoryStore.dubai(r.t), "\"" + title + "\"", AnalyzeTF.label(r.tf), r.o, side, String(format: "%.2f", r.pnl), r.w == true ? "WIDE" : ""].joined(separator: ","))
        }
        return out.joined(separator: "\n") + "\n"
    }

    func clear() { lock.lock(); rows = []; lock.unlock(); UserDefaults.standard.removeObject(forKey: key) }
}

enum AutoPick {
    static let d = UserDefaults.standard
    static var on: Bool { get { d.bool(forKey: "ap_on") } set { d.set(newValue, forKey: "ap_on") } }
    static var minTrades: Int { get { let v = d.integer(forKey: "ap_min_n"); return v > 0 ? v : 5 } set { d.set(newValue, forKey: "ap_min_n") } }
    static var minTP: Int { get { let v = d.integer(forKey: "ap_min_tp"); return v > 0 ? v : 60 } set { d.set(newValue, forKey: "ap_min_tp") } }
    static var days: Int { get { let v = d.integer(forKey: "ap_days"); return v > 0 ? v : 14 } set { d.set(newValue, forKey: "ap_days") } }
    static func allowed(_ s: NewStrategy) -> Bool { d.object(forKey: "ap_allow_" + s.rawValue) == nil ? true : d.bool(forKey: "ap_allow_" + s.rawValue) }
    static func setAllowed(_ s: NewStrategy, _ v: Bool) { d.set(v, forKey: "ap_allow_" + s.rawValue) }
    static var owned: Set<String> {
        get { Set(d.stringArray(forKey: "ap_owned") ?? []) }
        set { d.set(Array(newValue), forKey: "ap_owned") }
    }
    static var log: [String] {
        get { d.stringArray(forKey: "ap_log") ?? [] }
        set { d.set(Array(newValue.prefix(40)), forKey: "ap_log") }
    }
    static func note(_ s: String) { log = [SetupLock.dubaiHM(Date().timeIntervalSince1970) + " · " + s] + log }

    /// 4.6.1 trade source: 0 = Both (Auto Pick methods + every other option), 1 = Analyze only (every other option stops sending orders,
    /// EA-side Level Scalper / Level Bounce / Gold R off, EA Watcher alerts only). Only in effect while Auto Pick is ON.
    static var source: Int { get { d.integer(forKey: "ap_source") } set { d.set(newValue, forKey: "ap_source") } }
    static var analyzeOnly: Bool { on && source == 1 }
    static var ownedTags: Set<String> { Set(NewStrategy.allCases.filter { owned.contains($0.rawValue) }.map(\.tag)) }

    static func analyzeKey(_ s: NewStrategy) -> String? { AnalyzeStrategy.allCases.first { $0.newStrategy == s }?.rawValue }

    /// 4.6.4: how many methods may be ON per timeframe (5M, 15M, 30M, 1H, 4H), the ones hitting TP most there.
    static var perTF: Int { get { let v = d.integer(forKey: "ap_per_tf"); return v > 0 ? v : 1 } set { d.set(newValue, forKey: "ap_per_tf") } }

    static func qualifies(_ x: AnalyzeTPStats.Stat) -> Bool { x.n >= minTrades && x.tpPct >= Double(minTP) && x.net > 0 }

    /// One method's stat on one timeframe (nil = no results).
    static func stat(_ s: NewStrategy, _ tf: Int, _ stats: [String: [Int: AnalyzeTPStats.Stat]]) -> AnalyzeTPStats.Stat? {
        guard let k = analyzeKey(s) else { return nil }
        return stats[k]?[tf]
    }

    /// 4.6.4: the picks. For every timeframe the methods with the highest TP rate there (Min results, Min TP rate, net > 0),
    /// at most `perTF` per timeframe and one timeframe per method (a method card has one timeframe). A method Auto Pick already
    /// runs keeps its timeframe unless another beats it by 5+ TP points (no flip-flopping). `skip` = methods not to pick.
    static func plan(stats: [String: [Int: AnalyzeTPStats.Stat]], current: [NewStrategy: Int], skip: Set<NewStrategy>) -> [NewStrategy: (tf: Int, stat: AnalyzeTPStats.Stat)] {
        struct C { let s: NewStrategy; let tf: Int; let st: AnalyzeTPStats.Stat; let score: Double }
        var cands: [C] = []
        for s in NewStrategy.allCases where !skip.contains(s) {
            for tf in NewStrategies.timeframes {
                guard let x = stat(s, tf, stats), qualifies(x) else { continue }
                cands.append(C(s: s, tf: tf, st: x, score: x.tpPct + (current[s] == tf ? 5 : 0)))
            }
        }
        cands.sort { $0.score != $1.score ? $0.score > $1.score : $0.st.net > $1.st.net }
        var out: [NewStrategy: (tf: Int, stat: AnalyzeTPStats.Stat)] = [:]
        var used: [Int: Int] = [:]
        for c in cands where out[c.s] == nil && used[c.tf, default: 0] < perTF {
            out[c.s] = (c.tf, c.st); used[c.tf, default: 0] += 1
        }
        return out
    }

    /// 4.6.4: top methods by TP rate on one timeframe (for the card), qualifying or not.
    static func leaders(_ tf: Int, stats: [String: [Int: AnalyzeTPStats.Stat]], top: Int = 3) -> [(s: NewStrategy, stat: AnalyzeTPStats.Stat)] {
        var list: [(s: NewStrategy, stat: AnalyzeTPStats.Stat)] = []
        for s in NewStrategy.allCases {
            if let x = stat(s, tf, stats), x.n > 0 { list.append((s: s, stat: x)) }
        }
        list.sort { (a: (s: NewStrategy, stat: AnalyzeTPStats.Stat), b: (s: NewStrategy, stat: AnalyzeTPStats.Stat)) -> Bool in
            if a.stat.tpPct != b.stat.tpPct { return a.stat.tpPct > b.stat.tpPct }
            return a.stat.n > b.stat.n
        }
        return Array(list.prefix(top))
    }
}

extension RealtimeGoldEngine {
    /// Applies Auto Pick to the cards. Only methods Auto Pick itself switched ON are ever switched OFF or moved to another timeframe.
    @MainActor
    func analyzeAutoPickApply() {
        let stats = AnalyzeTPStats.shared.stats(days: AutoPick.days)
        var owned = AutoPick.owned
        var skip = Set<NewStrategy>()
        var current: [NewStrategy: Int] = [:]
        for s in NewStrategy.allCases {
            let mine = owned.contains(s.rawValue)
            if !AutoPick.on || !AutoPick.allowed(s) {
                if mine { setNewStrategyOn(s, false); owned.remove(s.rawValue); AutoPick.note("\(s.title) OFF (Auto Pick \(AutoPick.on ? "not allowed" : "OFF"))") }
                skip.insert(s); continue
            }
            if newStrategyOn(s) && !mine { skip.insert(s); continue }   // your own switch wins (manual pick)
            if mine { current[s] = newStrategyTF(s) }
        }
        let picks = AutoPick.plan(stats: stats, current: current, skip: skip)
        for s in NewStrategy.allCases where !skip.contains(s) {
            let mine = owned.contains(s.rawValue)
            if let b = picks[s] {
                if newStrategyTF(s) != b.tf { setNewStrategyTF(s, b.tf); if mine { AutoPick.note("\(s.title) moved to \(AnalyzeTF.label(b.tf))") } }
                if !newStrategyOn(s) {
                    setNewStrategyOn(s, true); owned.insert(s.rawValue)
                    AutoPick.note("\(s.title) ON \(AnalyzeTF.label(b.tf)): \(b.stat.tp) TP / \(b.stat.sl) SL (\(Int(b.stat.tpPct))%)")
                }
            } else if mine {
                setNewStrategyOn(s, false); owned.remove(s.rawValue)
                AutoPick.note("\(s.title) OFF: not a top TP method on any timeframe any more")
            }
        }
        AutoPick.owned = owned
    }

    /// While Auto Pick is ON: run the Analyze scan every 5 min (records new results) and apply. Called from the ntfy poll.
    @MainActor
    func analyzeAutoPickIfDue() async {
        guard AutoPick.on || !AutoPick.owned.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: "ap_last_scan")
        let active = UIApplication.shared.applicationState == .active
        guard now - last >= (active ? 300 : 900) else { return }   // 4.6.2 battery: every 15 min in the background
        UserDefaults.standard.set(now, forKey: "ap_last_scan")
        if AutoPick.on {
            let loaded = await analyzeLoadCandlesMT5()
            let settings = analyzeSettingsSnapshot()
            let mk = AnalyzeMarket(bars: loaded.bars, mt5: Set(loaded.sources.filter { $0.value.hasPrefix("MT5") }.map { $0.key }), enforceMT5: true, gap: [:])
            let live = analyzeLivePrice
            if !mk.bars.isEmpty {
                _ = await Task.detached(priority: .utility) { AnalyzeCalc.analyzeAll(mk, settings, live: live) }.value
            }
        }
        analyzeAutoPickApply()
    }
}

private struct APShare: Identifiable { let id = UUID(); let urls: [URL] }
private struct APShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct AutoPickCard: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var on = AutoPick.on
    @State private var minN = AutoPick.minTrades
    @State private var minTP = AutoPick.minTP
    @State private var days = AutoPick.days
    @State private var tick = 0
    @State private var showMethods = false
    @State private var share: APShare?
    @State private var source = AutoPick.source
    @State private var perTF = AutoPick.perTF
    @State private var seedNote = ""
    @State private var seeding = false

    private func seed() {
        seeding = true; seedNote = "Running the backtest for the last \(days) days…"
        BacktestModel.shared.autoPickSeed(engine, days: days) { n in
            seeding = false
            seedNote = n < 0 ? "No price history yet (open the Backtest tab once so it loads), then try again."
                             : "Added \(n) backtest results (last \(days) days). Live Analyze results add on top."
            engine.analyzeAutoPickApply(); tick += 1
        }
    }

    private func exportResults() {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Dubai"); f.dateFormat = "yyyy-MM-dd_HHmm"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AnalyzeResults_" + f.string(from: Date()) + ".csv")
        var text = AnalyzeTPStats.shared.csv()
        text += "\nAUTO PICK LOG\n" + AutoPick.log.joined(separator: "\n") + "\n"
        if (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil { share = APShare(urls: [url]) }
    }

    private func changed() { let wasOnly = AutoPick.analyzeOnly; defer { if wasOnly != AutoPick.analyzeOnly { Task { await engine.publishBridgeConfigIfNeeded(force: true) } } }
        AutoPick.on = on; AutoPick.minTrades = minN; AutoPick.minTP = minTP; AutoPick.days = days; AutoPick.perTF = perTF; engine.analyzeAutoPickApply(); tick += 1 }

    private func stepper(_ title: String, _ value: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.caption2).foregroundColor(.white)
            Spacer()
            Button(action: minus) { Image(systemName: "minus.circle") }.buttonStyle(.plain)
            Text(value).font(.caption.bold().monospacedDigit()).frame(minWidth: 52)
            Button(action: plus) { Image(systemName: "plus.circle") }.buttonStyle(.plain)
        }.foregroundColor(.yellow)
    }

    var body: some View {
        let stats = AnalyzeTPStats.shared.stats(days: days)
        let owned = AutoPick.owned
        let picks = AutoPick.plan(stats: stats, current: [:], skip: [])
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { on }, set: { on = $0; changed() })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AUTO PICK TP METHODS \(on ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(on ? .green : .white)
                    Text("Switches ON the methods that mostly hit TP here, on their best timeframe, so they take real positions. Switches them OFF when they stop hitting TP.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            Picker("Trades from", selection: Binding(get: { source }, set: { source = $0; AutoPick.source = $0; changed()
                Task { await engine.publishBridgeConfigIfNeeded(force: true) } })) {
                Text("Analyze only").tag(1)
                Text("Both").tag(0)
            }.pickerStyle(.segmented).disabled(!on)
            Text(source == 1 ? "Analyze only: only the methods Auto Pick switched ON take trades. Every other option (your own cards, Level Scalper, EA Watcher orders, Gold R, Level Bounce) sends no orders while Auto Pick is ON."
                             : "Both: Auto Pick methods trade AND every other option you switched ON keeps trading as before.")
                .font(.caption2).foregroundColor(Theme.muted)
            stepper("Min results", "\(minN)", minus: { minN = max(3, minN - 1); changed() }, plus: { minN = min(50, minN + 1); changed() })
            stepper("Min TP rate", "\(minTP)%", minus: { minTP = max(30, minTP - 5); changed() }, plus: { minTP = min(95, minTP + 5); changed() })
            stepper("Look back", "\(days) days", minus: { days = max(3, days - 1); changed() }, plus: { days = min(90, days + 1); changed() })

            stepper("Methods per timeframe", "\(perTF)", minus: { perTF = max(1, perTF - 1); changed() }, plus: { perTF = min(3, perTF + 1); changed() })
            // 4.6.4: TP leaders per timeframe, so you see what Auto Pick sees (green = qualifies)
            VStack(alignment: .leading, spacing: 3) {
                Text("TP LEADERS · last \(days) days").font(.caption2.bold()).foregroundColor(.yellow)
                ForEach(NewStrategies.timeframes, id: \.self) { tf in
                    let top = AutoPick.leaders(tf, stats: stats)
                    HStack(alignment: .top, spacing: 6) {
                        Text(AnalyzeTF.label(tf)).font(.caption2.bold().monospacedDigit()).foregroundColor(.white).frame(width: 30, alignment: .leading)
                        if top.isEmpty { Text("no results yet").font(.caption2).foregroundColor(Theme.muted) }
                        else {
                            Text(top.map { "\($0.s.title) \(Int($0.stat.tpPct))% (\($0.stat.tp)/\($0.stat.n))" }.joined(separator: " · "))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(AutoPick.qualifies(top[0].stat) ? .green : Theme.muted)
                        }
                    }
                }
                Text("A method turns ON when it leads a timeframe with \(minTP)%+ TP on \(minN)+ results and a profit. None green = nothing hits TP that often yet: lower Min TP rate or wait for more results.")
                    .font(.caption2).foregroundColor(Theme.muted)
            }
            Button { showMethods.toggle() } label: {
                Text(showMethods ? "Hide methods" : "Methods (\(owned.count) ON by Auto Pick)").font(.caption2.bold())
            }.buttonStyle(.plain).foregroundColor(.yellow)
            if showMethods {
                ForEach(NewStrategy.allCases) { s in
                    let b = picks[s]
                    let per = AutoPick.analyzeKey(s).flatMap { stats[$0] } ?? [:]
                    let total = per.values.reduce(into: AnalyzeTPStats.Stat()) { $0.tp += $1.tp; $0.sl += $1.sl; $0.net += $1.net }
                    let state = owned.contains(s.rawValue) ? "AUTO ON \(AnalyzeTF.label(engine.newStrategyTF(s)))"
                              : (engine.newStrategyOn(s) ? "ON (yours)" : (b != nil ? "qualifies \(AnalyzeTF.label(b!.tf))" : "OFF"))
                    VStack(alignment: .leading, spacing: 1) {
                        Toggle(isOn: Binding(get: { AutoPick.allowed(s) }, set: { AutoPick.setAllowed(s, $0); changed() })) {
                            HStack {
                                Text(s.title).font(.caption2.bold()).foregroundColor(.white)
                                Spacer()
                                Text(state).font(.caption2.bold()).foregroundColor(owned.contains(s.rawValue) ? .green : Theme.muted)
                            }
                        }.tint(.yellow)
                        Text(per.isEmpty ? "no results yet" :
                             per.keys.sorted().map { tf in let x = per[tf]!; return "\(AnalyzeTF.label(tf)) \(x.tp)/\(x.n) \(Int(x.tpPct))%" }.joined(separator: " · ")
                             + " · all \(Int(total.tpPct))%")
                            .font(.caption2.monospacedDigit()).foregroundColor(Theme.muted)
                    }
                }
            }
            Button { seed() } label: { Text(seeding ? "Backtesting…" : "Fill from backtest (last \(days) days)").font(.caption2.bold()) }
                .buttonStyle(.bordered).disabled(seeding)
            if !seedNote.isEmpty { Text(seedNote).font(.caption2).foregroundColor(Theme.muted) }
            Button { exportResults() } label: { Text("Export Analyze results (CSV)").font(.caption2.bold()) }
                .buttonStyle(.bordered)
            if let l = AutoPick.log.first { Text("Last: " + l).font(.caption2).foregroundColor(Theme.muted) }
            Text("Orders still need Power, Auto Trade and MT5, and follow each method's max positions, backtest gate and trading hours. Methods Auto Pick switched ON skip the 1-year backtest gate (their recent TP rate is the check). A method you switched ON yourself is never changed. Past paper results are no promise.")
                .font(.caption2).foregroundColor(Theme.muted)
        }
        .id(tick)
        .sheet(item: $share) { APShareSheet(urls: $0.urls) }
        .onAppear { if AutoPick.on && !AnalyzeTPStats.shared.hasSeed && !seeding { seed() } }   // 4.6.3: first start fills itself
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))
    }
}
