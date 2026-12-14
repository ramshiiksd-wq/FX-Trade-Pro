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

    var sideText: String { side > 0 ? "BUY" : "SELL" }
    var pnlText: String { (pnl < 0 ? "−$" : "+$") + String(format: "%.2f", abs(pnl)) }
    var timeText: String { SetupLock.dubaiHM(endedAt) }
    var dateText: String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "Asia/Dubai")
        f.dateFormat = "dd MMM"
        return f.string(from: Date(timeIntervalSince1970: endedAt))
    }
}

final class AnalyzeResultLog {
    static let shared = AnalyzeResultLog()
    static let keep = 50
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
        case "expired":
            outcome = "Expired"
            // unrealised result at the close of the last candle that closed by the expiry
            let px = bars.last(where: { $0.time.timeIntervalSince1970 + s.barSec <= s.expiresAt + 0.5 })?.close ?? s.entry
            pnl = Double(s.side) * (px - s.entry)
        default: return nil
        }
        let ended = s.endedAt ?? max(s.resumeOpen - s.barSec, s.signalOpen)
        return AnalyzeLogEntry(id: "\(st.rawValue)|\(tf)|\(Int(s.signalOpen))|\(s.side)", method: st.rawValue, title: st.title, tf: tf,
                               scanTF: scanTF, side: s.side, entry: s.entry, sl: s.sl, tp: s.tp, signalOpen: s.signalOpen,
                               outcome: outcome, pnl: ((pnl * 100).rounded()) / 100, endedAt: min(ended, now + 60), blocked: s.blocked == true)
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
        if items.count > Self.keep { items = Array(items.prefix(Self.keep)) }
        if let d = try? JSONEncoder().encode(items) { defaults.set(d, forKey: key) }
        return true
    }
}
