import Foundation

// MARK: - "Only trade when backtest is green" (app 3.2.34, ON by default). Pure: decides from stored results, never toggles anything.
// Green = profit factor >= 1.0, net $ > 0 and at least 10 trades, on the strategy's live timeframe and its chosen lookback
// (default 30 days). Fail closed: no result, a result older than 2 x the auto-run interval (Daily: 36 h; EA rows: 2 x max(interval,
// 4 h)), history ending more than 4 days ago, or no row for that
// timeframe = blocked, with the reason.

struct BTResults: Codable {
    var runAt: TimeInterval = 0          // app replay finished (unix s)
    var dataEnd: TimeInterval = 0        // close of the newest M5 bar used
    var source: String = ""              // "XM GOLD" / "spot, not XM"
    var rows: [BTRow] = []
    var eaRunAt: TimeInterval = 0        // BTRES from the EA (Level Bounce + EA Watcher)
    var eaDataEnd: TimeInterval = 0
    var eaRows: [BTRow] = []
    var tapDay: Int = 0
    var taps: Int = 0

    func row(_ m: BTMethod, tf: Int) -> BTRow? {
        (m.runsInEA ? eaRows : rows).first { $0.method == m.rawValue && $0.tf == tf }
    }
    func runTime(_ m: BTMethod) -> TimeInterval { m.runsInEA ? eaRunAt : runAt }
}

enum BacktestGate {
    /// Extra fail-closed rule: a fresh replay of old bars is not a fresh result (4 days covers a weekend).
    static let maxDataAge: TimeInterval = 4 * 86400
    struct Verdict: Equatable {
        let allowed: Bool
        let reason: String
    }

    /// tfs: the live timeframe(s) of the strategy (Level Bounce 5M + 15M needs both green).
    static func verdict(_ m: BTMethod, tfs: [Int], lookback: Int, results: BTResults?, now: TimeInterval,
                        scheduleMin: Int = BTConfig.scheduleMinutes()) -> Verdict {
        guard let r = results, r.runTime(m) > 0 else { return Verdict(allowed: false, reason: "Backtest gate: no backtest result yet") }
        let age = now - r.runTime(m)
        let maxAge = m.runsInEA ? BTConfig.eaFreshness(scheduleMin: scheduleMin) : BTConfig.freshness(scheduleMin: scheduleMin)
        if age > maxAge {
            return Verdict(allowed: false, reason: String(format: "Backtest gate: result is %.1f h old (max %.0f h)", age / 3600, maxAge / 3600))
        }
        let end = m.runsInEA ? r.eaDataEnd : r.dataEnd
        if end > 0 && now - end > BacktestGate.maxDataAge {
            return Verdict(allowed: false, reason: String(format: "Backtest gate: price history ends %.1f days ago (max 4)", (now - end) / 86400))
        }
        // Level Bounce on 5M + 15M: the EA checks each signal against its own timeframe's row, so one green row lets that
        // timeframe's signals trade.
        if m == .levelBounce && tfs.count > 1 {
            let parts = tfs.map { verdict(m, tfs: [$0], lookback: lookback, results: results, now: now, scheduleMin: scheduleMin) }
            let green = zip(tfs, parts).filter { $0.1.allowed }.map { BTConfig.tfLabel($0.0) }
            if green.isEmpty { return Verdict(allowed: false, reason: parts.map { $0.reason }.joined(separator: "; ")) }
            return Verdict(allowed: true, reason: "Backtest gate: green on " + green.joined(separator: " + ") + " (only those signals trade)")
        }
        for tf in tfs {
            let label = BTConfig.tfLabel(tf)
            guard m.supports(tf), let row = r.row(m, tf: tf), let st = row.byLookback[lookback] else {
                return Verdict(allowed: false, reason: "Backtest gate: no \(label) backtest for \(m.title)")
            }
            if !st.isGreen {
                let pf = st.pf.isInfinite ? "inf" : String(format: "%.2f", st.pf)
                var why: [String] = []
                if st.trades < BTConfig.minTradesGreen { why.append("\(st.trades) trades < 10") }
                if !(st.pf >= 1.0) { why.append("PF \(pf) < 1.0") }
                if !(st.net > 0) { why.append(String(format: "net $%.0f", st.net)) }
                return Verdict(allowed: false, reason: "Backtest gate: \(label) \(BTConfig.periodLabel(lookback)) is red (" + why.joined(separator: ", ") + ")")
            }
        }
        return Verdict(allowed: true, reason: "Backtest gate: green")
    }

    /// 3.2.40: the gate period of EVERY method (app and EA) = the period picked in the Backtest tab (key bt_gate_period_days, default 1 year).
    /// The per-method choice of older versions is overridden by it.
    static func lookback(_ m: BTMethod, _ d: UserDefaults = .standard) -> Int { BTConfig.gatePeriod(d) }
    /// The old per-method choice (UserDefaults bt_lookback_<id>), still readable, no longer used by the gate.
    static func legacyLookback(_ m: BTMethod, _ d: UserDefaults = .standard) -> Int {
        let v = d.integer(forKey: m.lookbackKey)
        return BTConfig.lookbacks.contains(v) ? v : BTConfig.defaultLookback
    }
    /// The per-strategy switch "Only trade when backtest is green": ON by default (user decision, 3.2.34); the user can switch it off.
    /// Never changed by the app: a stored choice always wins.
    static func gateOn(_ m: BTMethod, _ d: UserDefaults = .standard) -> Bool { d.object(forKey: m.gateKey) == nil ? true : d.bool(forKey: m.gateKey) }

    // MARK: EA results message
    // BTRES = {"source":"MT5","type":"BTRES","t":<unix>,"end":<close of the last M5 bar, UTC>,
    //          "r":[{"m":"levelBounce","tf":15,"L":{"1":[trades,wins,grossWin,grossLoss],...}}, ...]}
    static func decodeBTRES(_ m: [String: Any]) -> (runAt: TimeInterval, end: TimeInterval, rows: [BTRow])? {
        guard (m["type"] as? String) == "BTRES", let list = m["r"] as? [[String: Any]] else { return nil }
        var rows: [BTRow] = []
        for item in list {
            guard let name = item["m"] as? String, BTMethod(rawValue: name)?.runsInEA == true,
                  let tf = (item["tf"] as? NSNumber)?.intValue, let L = item["L"] as? [String: Any] else { continue }
            var by: [Int: BTStats] = [:]
            for (k, v) in L {
                guard let days = Int(k), let a = v as? [NSNumber], a.count >= 4 else { continue }
                var st = BTStats()
                st.trades = a[0].intValue
                st.wins = a[1].intValue
                st.grossWin = a[2].doubleValue
                st.grossLoss = a[3].doubleValue
                by[days] = st
            }
            rows.append(BTRow(method: name, tf: tf, byLookback: by, note: "EA replay"))
        }
        let t = (m["t"] as? NSNumber)?.doubleValue ?? 0
        let end = (m["end"] as? NSNumber)?.doubleValue ?? 0
        return (t, end, rows)
    }
}

/// Thread-safe holder of the latest results, read synchronously by the order paths (gate) and written by BacktestModel.
final class BacktestResultsStore {
    static let shared = BacktestResultsStore()
    private let lock = NSLock()
    private var value: BTResults?
    var results: BTResults? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}


// MARK: - 3.2.40 DAILY backtest refresh. PURE (no UI, no network).
// The whole backtest (every method, the three morning setups included) re-runs once per new Dubai day: on the first poll / foreground after
// 00:00 Dubai (the poll loop also crosses midnight while the app stays open) and on app open when the last run is older than ~24 h. The gate
// (green / red) and Auto Timeframe read the fresh rows right after the run. One catch-up re-run is allowed when the run used candles that
// ended more than 2 h before it (the EA's newer bars arrived later), at most once an hour, so the backtest never re-runs in a loop.
enum BacktestDaily {
    static let maxAge: TimeInterval = 24 * 3600
    static let staleData: TimeInterval = 2 * 3600
    static func day(_ t: TimeInterval) -> Int { Int(((t + 4 * 3600) / 86400).rounded(.down)) }
    /// True when the daily run is due: never run, the last run was on an earlier Dubai day, or it is 24 h old or more.
    static func due(lastRun: TimeInterval, now: TimeInterval) -> Bool {
        lastRun <= 0 || day(lastRun) < day(now) || now - lastRun >= maxAge
    }
    /// True when the last run used candles that ended > 2 h before it and newer ones have arrived since (waits 90 s after the last push; 1 h apart).
    static func catchUp(runAt: TimeInterval, dataEnd: TimeInterval, historyEnd: TimeInterval, lastHistArrival: TimeInterval, now: TimeInterval) -> Bool {
        runAt > 0 && dataEnd < runAt - staleData && historyEnd > dataEnd && now - lastHistArrival >= 90 && now - runAt >= 300   // 3.2.41: 5 min (was 1 h)
    }
    static func lastText(_ runAt: TimeInterval) -> String {
        guard runAt > 0 else { return "Last backtest: not run yet" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 4 * 3600)
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return "Last backtest: " + f.string(from: Date(timeIntervalSince1970: runAt)) + " Dubai"
    }
}
