import Foundation

// MARK: - MORNING WATCH LOG (app 3.2.40). PURE: no UI, no network, no ntfy, no EA, no orders.
// One persisted log for the three morning setups (04:00-11:00 Dubai): every signal they give, marked Watch (no order) or Traded (an order was sent), with entry / SL / TP (the fade's TP is a 2R
// reference), the result (TP / SL / Time exit / Open), exit time and price, the result in $ per 0.01 lot (= price points, 1 oz) and in R.
// It holds only these setups: no account number, no topic, no secret, no other method. Kept 120 days (the user asked for at least 90).
// Export: a CSV (MorningWatch_YYYY-MM-DD.csv) and a plain-text summary, shared through the iOS share sheet by the UI file.

struct MorningLogEntry: Codable, Equatable {
    var id: String            // setup|tf|signalOpen|side (MorningTrade.signalKey)
    var setup: String         // WatchSetup.rawValue
    var tf: Int = 60          // signal timeframe in minutes
    var traded = false        // an order was sent for this signal (Allow trades ON); false = Watch
    var side: Int
    var signalTime: TimeInterval   // when the signal candle CLOSED (the signal exists from then)
    var entryTime: TimeInterval
    var entry: Double
    var sl: Double
    var tp: Double
    var tpIsRef: Bool
    var endTime: TimeInterval      // time exit
    var result: String             // TP / SL / TIME / OPEN
    var exitTime: TimeInterval?
    var exitPrice: Double?
    var note: String

    enum CodingKeys: String, CodingKey { case id, setup, tf, traded, side, signalTime, entryTime, entry, sl, tp, tpIsRef, endTime, result, exitTime, exitPrice, note }
    init(id: String, setup: String, tf: Int, traded: Bool, side: Int, signalTime: TimeInterval, entryTime: TimeInterval, entry: Double, sl: Double, tp: Double,
         tpIsRef: Bool, endTime: TimeInterval, result: String, exitTime: TimeInterval?, exitPrice: Double?, note: String) {
        self.id = id; self.setup = setup; self.tf = tf; self.traded = traded; self.side = side; self.signalTime = signalTime; self.entryTime = entryTime
        self.entry = entry; self.sl = sl; self.tp = tp; self.tpIsRef = tpIsRef; self.endTime = endTime; self.result = result
        self.exitTime = exitTime; self.exitPrice = exitPrice; self.note = note
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); setup = try c.decode(String.self, forKey: .setup)
        tf = try c.decodeIfPresent(Int.self, forKey: .tf) ?? 60; traded = try c.decodeIfPresent(Bool.self, forKey: .traded) ?? false
        side = try c.decode(Int.self, forKey: .side); signalTime = try c.decode(TimeInterval.self, forKey: .signalTime)
        entryTime = try c.decode(TimeInterval.self, forKey: .entryTime); entry = try c.decode(Double.self, forKey: .entry)
        sl = try c.decode(Double.self, forKey: .sl); tp = try c.decode(Double.self, forKey: .tp); tpIsRef = try c.decode(Bool.self, forKey: .tpIsRef)
        endTime = try c.decode(TimeInterval.self, forKey: .endTime); result = try c.decode(String.self, forKey: .result)
        exitTime = try c.decodeIfPresent(TimeInterval.self, forKey: .exitTime); exitPrice = try c.decodeIfPresent(Double.self, forKey: .exitPrice)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    /// $ result per 0.01 lot (1 oz of gold: 1 price point = $1). nil while open.
    var pnl: Double? {
        guard result != "OPEN", let x = exitPrice else { return nil }
        return ((Double(side) * (x - entry)) * 100).rounded() / 100
    }
    /// Result in R (risk = the entry to SL distance). nil while open.
    var rResult: Double? {
        guard let p = pnl else { return nil }
        let risk = abs(entry - sl)
        return risk > 0 ? ((p / risk) * 100).rounded() / 100 : nil
    }
}

struct MorningStats: Equatable {
    var trades = 0, wins = 0, open = 0
    var grossWin = 0.0, grossLoss = 0.0, net = 0.0
    var winPct: Double { trades > 0 ? 100.0 * Double(wins) / Double(trades) : 0 }
    /// Profit factor; infinity with no losing trade; 0 with no closed trade.
    var pf: Double { grossLoss > 0 ? grossWin / grossLoss : (grossWin > 0 ? Double.infinity : 0) }
}

enum MorningLog {
    static let key = "morning_watch_log_v1"
    static let tradedKey = "morning_traded_ids_v1"      // signals an order was sent for (kept with the log)
    static let keepDays = 120.0          // at least 90 days are kept
    static let maxEntries = 3000
    private static let lock = NSLock()

    // MARK: storage
    static func entries(_ d: UserDefaults = .standard) -> [MorningLogEntry] {
        guard let data = d.data(forKey: key), let a = try? JSONDecoder().decode([MorningLogEntry].self, from: data) else { return [] }
        return a
    }
    private static func save(_ a: [MorningLogEntry], _ d: UserDefaults) {
        if let data = try? JSONEncoder().encode(a) { d.set(data, forKey: key) }
    }

    /// Adds new entries / updates the ones with the same id (an OPEN entry becomes TP / SL / TIME). Drops entries older than keepDays.
    /// Returns true when something changed.
    @discardableResult
    static func upsert(_ new: [MorningLogEntry], now: TimeInterval = Date().timeIntervalSince1970, _ d: UserDefaults = .standard) -> Bool {
        lock.lock(); defer { lock.unlock() }
        var a = entries(d)
        let before = a
        for var e in new {
            if let i = a.firstIndex(where: { $0.id == e.id }) { e.traded = e.traded || a[i].traded; a[i] = e } else { a.append(e) }
        }
        a = a.filter { $0.entryTime >= now - keepDays * 86400 }
        a.sort { $0.entryTime < $1.entryTime }
        if a.count > maxEntries { a = Array(a.suffix(maxEntries)) }
        guard a != before else { return false }
        save(a, d)
        return true
    }
    static func clear(_ d: UserDefaults = .standard) { lock.lock(); d.removeObject(forKey: key); d.removeObject(forKey: tradedKey); lock.unlock() }

    // MARK: Watch / Traded
    static func tradedIDs(_ d: UserDefaults = .standard) -> [String] { d.stringArray(forKey: tradedKey) ?? [] }
    static func isTraded(_ id: String, _ d: UserDefaults = .standard) -> Bool { tradedIDs(d).contains(id) }
    /// An order was sent for this signal: the row (now or when it is recorded) shows Traded instead of Watch.
    static func markTraded(_ id: String, _ d: UserDefaults = .standard) {
        lock.lock()
        var ids = tradedIDs(d)
        if !ids.contains(id) { ids.append(id); if ids.count > 600 { ids = Array(ids.suffix(600)) }; d.set(ids, forKey: tradedKey) }
        var a = entries(d)
        if let i = a.firstIndex(where: { $0.id == id }), !a[i].traded { a[i].traded = true; save(a, d) }
        lock.unlock()
    }

    // MARK: building entries from the watch engine
    static func entry(_ t: WatchTrade, _ d: UserDefaults = .standard) -> MorningLogEntry {
        let closeAfter: TimeInterval = Double(t.tf * 60)
        var result = "OPEN"
        if t.exitTime != nil, t.exit != nil { result = t.reason == "TP" ? "TP" : (t.reason == "SL" ? "SL" : "TIME") }
        let id = MorningTrade.signalKey(t.setup, tf: t.tf, signalOpen: t.signalOpen, side: t.side)
        return MorningLogEntry(id: id, setup: t.setup.rawValue, tf: t.tf, traded: isTraded(id, d), side: t.side,
                               signalTime: t.signalOpen + closeAfter, entryTime: t.entryTime, entry: t.entry, sl: t.sl, tp: t.tp, tpIsRef: t.tpIsRef,
                               endTime: t.endTime, result: result, exitTime: result == "OPEN" ? nil : t.exitTime,
                               exitPrice: result == "OPEN" ? nil : t.exit, note: t.note)
    }
    /// Records the trades (closed and the open one) of a watch run that entered within the last keepDays days.
    @discardableResult
    static func record(_ r: WatchRun, now: TimeInterval = Date().timeIntervalSince1970, _ d: UserDefaults = .standard) -> Bool {
        var list = r.trades.filter { $0.entryTime >= now - keepDays * 86400 }.map { entry($0, d) }
        if let o = r.open { list.append(entry(o, d)) }
        guard !list.isEmpty else { return false }
        return upsert(list, now: now, d)
    }

    // MARK: statistics
    static func stats(_ a: [MorningLogEntry], setup: String? = nil) -> MorningStats {
        var s = MorningStats()
        for e in a where setup == nil || e.setup == setup {
            guard let p = e.pnl else { s.open += 1; continue }
            s.trades += 1
            s.net += p
            if p > 0 { s.wins += 1; s.grossWin += p } else if p < 0 { s.grossLoss += -p }
        }
        s.net = (s.net * 100).rounded() / 100
        return s
    }

    // MARK: formatting (Dubai = UTC+4)
    static func dubaiDate(_ t: TimeInterval) -> String { stamp(t, "yyyy-MM-dd") }
    static func dubaiTime(_ t: TimeInterval) -> String { stamp(t, "HH:mm") }
    static func dubaiDateTime(_ t: TimeInterval) -> String { stamp(t, "yyyy-MM-dd HH:mm") }
    private static func stamp(_ t: TimeInterval, _ f: String) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 4 * 3600)
        df.dateFormat = f
        return df.string(from: Date(timeIntervalSince1970: t))
    }
    static func f2(_ x: Double) -> String { String(format: "%.2f", x) }
    static func money(_ x: Double) -> String { (x < 0 ? "-$" : "+$") + f2(abs(x)) }
    static func setupName(_ id: String) -> String {
        WatchSetup(rawValue: id)?.name ?? id
    }
    /// The timeframe the signal was computed on (the signal candle).
    static func tfText(_ tf: Int) -> String { tf == 60 ? "H1" : "M" + String(tf) }
    static func modeText(_ e: MorningLogEntry) -> String { e.traded ? "Traded" : "Watch" }
    static func resultText(_ e: MorningLogEntry) -> String {
        switch e.result {
        case "TP": return "TP"
        case "SL": return "SL"
        case "TIME": return e.setup == WatchSetup.stretch.rawValue ? "Time exit (60 min)" : "Time exit " + WatchSetupEnd.text(e.setup)
        default: return "Open"
        }
    }

    // MARK: export
    static let csvHeader = "date,setup,timeframe,direction,signal_time_dubai,entry,sl,tp,tp_kind,result,mode,exit_time_dubai,exit_price,pnl_usd_per_0.01_lot,r_result"
    static func csv(_ a: [MorningLogEntry]) -> String {
        var lines = [csvHeader]
        for e in a.sorted(by: { $0.entryTime < $1.entryTime }) {
            let cols: [String] = [
                dubaiDate(e.signalTime), setupName(e.setup), tfText(e.tf), e.side > 0 ? "BUY" : "SELL", dubaiTime(e.signalTime),
                f2(e.entry), f2(e.sl), f2(e.tp), e.tpIsRef ? "2R reference" : "target", resultText(e), modeText(e),
                e.exitTime.map { dubaiDateTime($0) } ?? "", e.exitPrice.map { f2($0) } ?? "", e.pnl.map { f2($0) } ?? "", e.rResult.map { f2($0) } ?? ""
            ]
            lines.append(cols.map { $0.contains(",") ? "\"" + $0 + "\"" : $0 }.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
    static func summaryText(_ a: [MorningLogEntry], now: TimeInterval = Date().timeIntervalSince1970) -> String {
        var out = ["MORNING LOG 04:00-11:00 Dubai (Watch = no order was sent, Traded = an order was sent)", "Exported " + dubaiDateTime(now) + " Dubai"]
        if let f = a.first, let l = a.last { out.append("Signals from " + dubaiDate(f.signalTime) + " to " + dubaiDate(l.signalTime) + ": " + String(a.count) + " in the log") }
        else { out.append("No signals logged yet") }
        out.append("Results are per 0.01 lot (1 oz: 1 price point = $1); R = result / (entry to SL distance).")
        func line(_ name: String, _ s: MorningStats) -> String {
            let pf = s.pf.isInfinite ? "inf" : f2(s.pf)
            return name + ": " + String(s.trades) + " closed, win " + String(format: "%.0f", s.winPct) + "%, PF " + pf + ", net " + money(s.net) + (s.open > 0 ? ", " + String(s.open) + " open" : "")
        }
        for id in WatchSetup.allCases.map({ $0.rawValue }) { out.append(line(setupName(id), stats(a, setup: id))) }
        out.append(line("TOTAL", stats(a)))
        let tradedN = a.filter { $0.traded }.count
        out.append("Traded signals (an order was sent): " + String(tradedN) + ", watch-only signals: " + String(a.count - tradedN))
        return out.joined(separator: "\n") + "\n"
    }
    static func fileName(now: TimeInterval = Date().timeIntervalSince1970, ext: String) -> String { "MorningWatch_" + dubaiDate(now) + "." + ext }
}

/// End text of a setup by id ("11:00"), from the WatchConfig constants.
enum WatchSetupEnd {
    static func text(_ id: String) -> String { (WatchSetup(rawValue: id) ?? .fade).endText }
}
