import Foundation

// 4.7.0: SIGNAL LOG. Every signal, traded or not, in one place, so the methods can be fixed from real data:
//  - App: every method's signal with SENT (order went to MT5) or BLOCKED + the reason (gate red, Auto Trade OFF, max positions, …)
//  - EA: orders the EA refused (REJECT + its reason)
//  - Analyze: every Analyze tab setup with its TP / SL / expired result (blocked by backtest or not)
// App signals are followed with the live price until TP or SL is touched (or 24 h pass = Expired), so a BLOCKED signal also shows
// whether it would have hit TP. Kept 120 days on the phone. Exported from the Trade History card next to the trades.

struct SignalRecord: Codable {
    var id: String
    var t: TimeInterval          // signal time (UTC seconds)
    var source: String           // App / EA / Analyze
    var method: String
    var tf: String
    var side: String             // BUY / SELL
    var entry: Double
    var sl: Double
    var tp: Double
    var status: String           // SENT / BLOCKED / EA REJECT / ANALYZE / ANALYZE (blocked by backtest)
    var reason: String
    var result: String = "OPEN"  // OPEN / TP / SL / Expired
    var ended: TimeInterval = 0
    var move: Double = 0         // $ price move at the end (+ = in favour)
}

final class SignalJournal {
    static let shared = SignalJournal()
    private let key = "signal_log_v1"
    private let lock = NSLock()
    private var items: [SignalRecord] = []
    private var lastSave: TimeInterval = 0
    private var dirty = false

    init() {
        if let d = UserDefaults.standard.data(forKey: key), let a = try? JSONDecoder().decode([SignalRecord].self, from: d) { items = a }
    }

    private func saveLocked(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        guard force || now - lastSave > 20 else { dirty = true; return }
        let cutoff = now - 120 * 86400
        items = items.filter { $0.t >= cutoff }
        if items.count > 6000 { items = Array(items.suffix(6000)) }
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: key) }
        lastSave = now; dirty = false
    }

    /// One app / EA signal. The same signal (method + side + SL / TP) is logged once; a later SENT replaces an earlier BLOCKED.
    func record(source: String, method: String, tf: String, side: String, entry: Double, sl: Double, tp: Double, status: String, reason: String) {
        let s = side.uppercased().contains("SELL") ? "SELL" : "BUY"
        let id = "\(source)|\(method)|\(tf)|\(s)|\(String(format: "%.1f|%.1f", sl, tp))"   // SL / TP fixed per setup (entry = live price moves)
        let now = Date().timeIntervalSince1970
        lock.lock(); defer { lock.unlock() }
        if let i = items.lastIndex(where: { $0.id == id && now - $0.t < 6 * 3600 }) {
            if items[i].status == "SENT" || items[i].status == status { return }
            items[i].status = status; items[i].reason = reason
            saveLocked(); return
        }
        // a setup whose levels move a little each poll: one BLOCKED line per method + side per 15 min
        if status != "SENT", items.suffix(200).contains(where: { $0.source == source && $0.method == method && $0.side == s && $0.status == status && now - $0.t < 900 }) { return }
        var r = SignalRecord(id: id, t: now, source: source, method: method, tf: tf, side: s, entry: entry, sl: sl, tp: tp, status: status, reason: reason)
        if entry <= 0 || sl <= 0 || tp <= 0 { r.result = "-" }
        items.append(r)
        saveLocked()
    }

    /// Analyze tab results (already finished with TP / SL / Expired).
    func addAnalyze(_ list: [AnalyzeLogEntry]) {
        guard !list.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let have = Set(items.filter { $0.source == "Analyze" }.map(\.id))
        for e in list where !have.contains("A|" + e.id) {
            items.append(SignalRecord(id: "A|" + e.id, t: e.signalOpen, source: "Analyze", method: e.title, tf: AnalyzeTF.label(e.tf),
                                      side: e.sideText, entry: e.entry, sl: e.sl, tp: e.tp,
                                      status: e.blocked ? "ANALYZE (blocked by backtest)" : "ANALYZE", reason: e.wide == true ? "Wide SL / TP" : "",
                                      result: e.outcome, ended: e.endedAt, move: e.pnl))
        }
        saveLocked()
    }

    /// 4.16.0: closed M5 candles end the open rows too (SENT orders stayed OPEN when the price stream was off or the phone slept).
    /// SL first when one candle spans both. A limit order that price never came back to = "Not filled".
    func candles(_ m5: [GoldCandle], now: TimeInterval) {
        guard let first = m5.first?.time.timeIntervalSince1970 else { return }
        lock.lock(); defer { lock.unlock() }
        var changed = false
        for i in items.indices where items[i].result == "OPEN" && items[i].t >= first {
            let r = items[i], buy = r.side == "BUY", isLimit = r.reason.contains("LIMIT")
            var filled = !isLimit
            for b in m5 {
                let t = b.time.timeIntervalSince1970
                guard t >= r.t, t + 300 <= now else { continue }
                var fillBar = false
                if !filled {
                    if t > r.t + 4 * 3600 { items[i].result = "Not filled"; items[i].ended = t; changed = true; break }
                    guard buy ? b.low <= r.entry : b.high >= r.entry else { continue }
                    filled = true; fillBar = true
                }
                if buy ? b.low <= r.sl : b.high >= r.sl { items[i].result = "SL"; items[i].move = -abs(r.entry - r.sl) }
                else if !fillBar, buy ? b.high >= r.tp : b.low <= r.tp { items[i].result = "TP"; items[i].move = abs(r.tp - r.entry) }
                else { continue }
                items[i].ended = t; changed = true; break
            }
        }
        if changed { saveLocked(force: true) }
    }

    /// Live price: ends open app signals at TP / SL (24 h = Expired).
    func price(_ px: Double) {
        guard px > 0 else { return }
        let now = Date().timeIntervalSince1970
        lock.lock(); defer { lock.unlock() }
        var changed = false
        for i in items.indices where items[i].result == "OPEN" && !items[i].reason.contains("LIMIT") {
            let r = items[i]
            let buy = r.side == "BUY"
            if buy ? px >= r.tp : px <= r.tp { items[i].result = "TP"; items[i].move = abs(r.tp - r.entry) }
            else if buy ? px <= r.sl : px >= r.sl { items[i].result = "SL"; items[i].move = -abs(r.entry - r.sl) }
            else if now - r.t > 86400 { items[i].result = "Expired"; items[i].move = (buy ? 1 : -1) * (px - r.entry) }
            else { continue }
            items[i].ended = now; changed = true
        }
        if changed || dirty { saveLocked() }
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return items.count }

    func csv() -> String {
        lock.lock(); let all = items.sorted { $0.t > $1.t }; lock.unlock()
        func q(_ s: String) -> String { s.contains(",") || s.contains("\"") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        func n(_ v: Double) -> String { v > 0 ? String(format: "%.2f", v) : "" }
        var out = ["Signal time (Dubai),Source,Method,Timeframe,Side,Entry,SL,TP,Status,Why blocked / note,Result,Ended (Dubai),Price move $"]
        for r in all {
            out.append([TradeHistoryStore.dubai(r.t), r.source, q(r.method), r.tf, r.side, n(r.entry), n(r.sl), n(r.tp), q(r.status), q(r.reason),
                        r.result, r.ended > 0 ? TradeHistoryStore.dubai(r.ended) : "", r.result == "OPEN" || r.result == "-" || r.result == "Not filled" ? "" : String(format: "%.2f", r.move)]
                .joined(separator: ","))
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// Per source + method + status: signals, TP, SL, TP %.
    func summary() -> String {
        lock.lock(); let all = items; lock.unlock()
        var g: [String: (n: Int, tp: Int, sl: Int, move: Double)] = [:]
        for r in all {
            let k = "\(r.source) · \(r.method) · \(r.tf) · \(r.status.hasPrefix("BLOCKED") ? "BLOCKED" : r.status)"
            var x = g[k] ?? (0, 0, 0, 0)
            x.n += 1
            if r.result == "TP" { x.tp += 1 } else if r.result == "SL" { x.sl += 1 }
            if r.result != "OPEN" && r.result != "-" { x.move += r.move }
            g[k] = x
        }
        var lines = ["SIGNAL LOG SUMMARY (\(all.count) signals, last 120 days)", "group: signals · TP · SL · TP% · price move $"]
        for k in g.keys.sorted() {
            let x = g[k]!; let done = x.tp + x.sl
            lines.append("\(k): \(x.n) · \(x.tp) TP · \(x.sl) SL · \(done > 0 ? Int(Double(x.tp) * 100 / Double(done)) : 0)% · \(String(format: "%+.2f", x.move))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func clear() { lock.lock(); items = []; saveLocked(force: true); lock.unlock() }
}
