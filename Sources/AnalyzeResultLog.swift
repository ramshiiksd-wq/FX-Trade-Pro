import Foundation

// MARK: - Results log (app 3.2.37): closed Analyze setups (SL / TP / expired), newest first, last 50, persisted. View only.
// Filled by AnalyzeCalc.analyze (all methods of Analyze, the six new strategies included) whenever the stored confirmed setup of a
// method + timeframe is found ended on the closed candles, and by the Analyze tab when the live XM price reaches SL / TP before that
// candle closes. One entry per setup (method + timeframe + signal candle), so a setup is never logged twice.

struct AnalyzeLogEntry: Codable, Identifiable, Equatable {
    var id: String
    var method: String          // AnalyzeStrategy raw value
    var title: String
    var tf: Int                 // the Analyze timeframe the setup was confirmed on
    var scanTF: Int             // candle series it was judged on
    var side: Int               // +1 BUY, -1 SELL
    var entry: Double
    var sl: Double
    var tp: Double
    var signalOpen: TimeInterval
    var outcome: String         // "SL" | "TP" | "Expired"
    var pnl: Double             // $ price distance: SL = -|entry - SL|, TP = +|TP - entry|, Expired = side * (exit - entry)
    var endedAt: TimeInterval   // open time (Dubai shown) of the candle that ended it; expiry / live-price time otherwise
    var blocked: Bool = false   // confirmed but "Blocked by backtest" in Analyze (still listed, marked)
    var wide: Bool? = nil       // 4.17.0: Wide SL / TP setup

    var sideText: String { side > 0 ? "BUY" : "SELL" }
    var pnlText: String { (pnl < 0 ? "−$" : "+$") + String(format: "%.2f", abs(pnl)) }
    var timeText: String { SetupLock.dubaiHM(endedAt) }
    var dateText: String {
        FastFmt.dubai(endedAt, "dd MMM")
    }
}

final class AnalyzeResultLog {
    /// 4.16.0: every logged result pays the spread (XM GOLD median $0.40), as a real trade does. Before, results were $0.40 too good each.
    static let spread = 0.40
    static let shared = AnalyzeResultLog()
    static let keep = 3000          // 4.9.0: was 50; now kept by trading day (last `keepDays` days, max 3000 rows)
    static let keepDays = 21
    // 4.9.0: trading day = the gold / XM server day: it rolls at 17:00 New York (= 00:00 XM server time,
    // 02:00 Dubai in winter, 01:00 Dubai while the US is on summer time). Day id = yyyymmdd.
    static let nyCal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
    private static var dayCache: [Int: Int] = [:]      // minute -> day id (lists call this for every row on every refresh)
    private static let dayLock = NSLock()
    static func dayId(_ t: TimeInterval) -> Int {
        let k = Int(t / 60)
        dayLock.lock(); if let v = dayCache[k] { dayLock.unlock(); return v }; dayLock.unlock()
        let v = dayIdCalc(t)
        dayLock.lock(); if dayCache.count > 20000 { dayCache.removeAll() }; dayCache[k] = v; dayLock.unlock()
        return v
    }
    private static func dayIdCalc(_ t: TimeInterval) -> Int {
        let c = nyCal.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t + 7 * 3600))
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }
    /// Start (unix) of a trading day: 17:00 New York of the calendar day before.
    static func dayStart(_ id: Int) -> TimeInterval {
        var c = DateComponents(); c.year = id / 10000; c.month = (id / 100) % 100; c.day = id % 100; c.hour = 0
        return (nyCal.date(from: c)?.timeIntervalSince1970 ?? 0) - 7 * 3600
    }
    static func dubai(_ t: TimeInterval, _ fmt: String) -> String {
        FastFmt.dubai(t, fmt)
    }
    /// "Wed 16 Dec"
    static func dayLabel(_ id: Int) -> String {
        var c = DateComponents(); c.year = id / 10000; c.month = (id / 100) % 100; c.day = id % 100; c.hour = 12
        let f = FastFmt.f("EEE dd MMM", tz: "America/New_York")
        return nyCal.date(from: c).map { f.string(from: $0) } ?? "\(id)"
    }
    /// "02:00 Dubai → 02:00 Dubai next day" for the day's open and close.
    static func dayHours(_ id: Int) -> String {
        let a = dayStart(id)
        var c = DateComponents(); c.year = id / 10000; c.month = (id / 100) % 100; c.day = id % 100 + 1; c.hour = 0
        let b = (nyCal.date(from: c)?.timeIntervalSince1970 ?? (a + 86400 + 7 * 3600)) - 7 * 3600
        return "Opens \(dubai(a, "EEE HH:mm")) · closes \(dubai(b, "EEE HH:mm")) Dubai"
    }
    private let lock = NSLock()
    private var items: [AnalyzeLogEntry] = []
    private let key = "analyze_result_log_v1"
    private let defaults = UserDefaults.standard

    init() {
        if let d = defaults.data(forKey: key), let a = try? JSONDecoder().decode([AnalyzeLogEntry].self, from: d) { items = a }
    }

    /// Newest first.
    var entries: [AnalyzeLogEntry] {
        lock.lock(); defer { lock.unlock() }
        return items.sorted { $0.endedAt > $1.endedAt }
    }

    static func entry(st: AnalyzeStrategy, tf: Int, scanTF: Int, setup s: LockedSetup, bars: [GoldCandle], now: TimeInterval) -> AnalyzeLogEntry? {
        guard !s.active else { return nil }
        let outcome: String
        var pnl = 0.0
        switch s.status {
        case "SL hit": outcome = "SL"; pnl = -abs(s.entry - s.sl)
        case "TP hit": outcome = "TP"; pnl = abs(s.tp - s.entry)
        case "profit lock": outcome = "LOCK"; pnl = (s.locked ?? SetupLock.lockAt) * abs(s.tp - s.entry)     // 4.16.0 near miss of TP, closed in profit
        case "expired":
            outcome = "Expired"
            // unrealised result at the close of the last candle that closed by the expiry
            let px = bars.last(where: { $0.time.timeIntervalSince1970 + s.barSec <= s.expiresAt + 0.5 })?.close ?? s.entry
            pnl = Double(s.side) * (px - s.entry)
        default: return nil
        }
        pnl -= Self.spread
        let ended = s.endedAt ?? max(s.resumeOpen - s.barSec, s.signalOpen)
        return AnalyzeLogEntry(id: "\(st.rawValue)|\(tf)|\(Int(s.signalOpen))|\(s.side)", method: st.rawValue, title: st.title, tf: tf,
                               scanTF: scanTF, side: s.side, entry: s.entry, sl: s.sl, tp: s.tp, signalOpen: s.signalOpen,
                               outcome: outcome, pnl: ((pnl * 100).rounded()) / 100, endedAt: min(ended, now + 60), blocked: s.blocked == true, wide: s.wide)
    }

    /// Adds entries that are not logged yet (same id) and keeps the newest 50. Returns true when something was added.
    @discardableResult
    func add(_ list: [AnalyzeLogEntry]) -> Bool {
        guard !list.isEmpty else { return false }
        SignalJournal.shared.addAnalyze(list)      // 4.7.0: every Analyze result also goes to the Signal log (kept 120 days)
        lock.lock(); defer { lock.unlock() }
        var have = Set(items.map(\.id))
        var added = false
        var fresh: [AnalyzeLogEntry] = []
        for e in list where !have.contains(e.id) {
            items.append(e)
            have.insert(e.id)
            added = true
            fresh.append(e)
        }
        AnalyzeTPStats.shared.record(fresh)   // 4.6.0: long-term TP / SL counts for Auto Pick (the list here keeps only 50)
        guard added else { return false }
        items.sort { $0.endedAt > $1.endedAt }
        let cut = Date().timeIntervalSince1970 - Double(Self.keepDays) * 86400
        items = items.filter { $0.endedAt >= cut }
        if items.count > Self.keep { items = Array(items.prefix(Self.keep)) }
        if let d = try? JSONEncoder().encode(items) { defaults.set(d, forKey: key) }
        return true
    }
}
