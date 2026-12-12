import Foundation

// MARK: - AUTO TIMEFRAME (app 3.2.40). PURE selection logic + a small persisted log. No network, no orders, no EA message of its own.
// After each backtest run the app looks, for every method that has a timeframe picker, at the backtest rows of all its allowed timeframes
// over the period chosen in the Backtest tab (the gate period) and moves the method's timeframe to the best GREEN one:
//   green = PF >= 1.0, net > 0 and at least 10 trades (BTStats.isGreen); best = highest PF (then higher net).
//   Hysteresis: while the current timeframe is still green it only changes when the best one beats its PF by at least 0.10.
//   When the current timeframe is not green (red, too few trades, no row) it changes to the best green one.
//   None green: the timeframe is kept (the backtest gate then blocks orders as usual).
// Fixed-timeframe methods (Structure D1+H1, D1>M15, PSAR + EMA200 H4, Supertrend H4, Gold R Sniper 4H / Breakout 1H, Scalping) are not in the list.
// The three morning setups (Fade 3h, Tokyo follow, Stretch fade) are in it: their picker is 5M / 15M / 30M / 1H. Open positions are never touched: they keep their tag and timeframe, only NEW signals use the new timeframe.

enum AutoTFMethod: String, CaseIterable, Identifiable {
    case smallTrend, breakout, aiWatcher, volumeSpike, momentum, simpleBreakout, ema9
    case watchFade, watchTokyo, watchStretch          // 3.2.40: the morning setups
    var id: String { rawValue }
    var btMethod: BTMethod {
        switch self {
        case .smallTrend: return .smallTrend
        case .breakout: return .breakout
        case .aiWatcher: return .aiWatcher
        case .volumeSpike: return .volumeSpike
        case .momentum: return .momentum
        case .simpleBreakout: return .simpleBreakout
        case .ema9: return .ema9
        case .watchFade: return .watchFade
        case .watchTokyo: return .watchTokyo
        case .watchStretch: return .watchStretch
        }
    }
    /// The morning setup behind this entry (nil for the other methods).
    var morning: WatchSetup? { btMethod.watch }
    /// The timeframes the card's own picker offers.
    var allowedTFs: [Int] {
        switch self {
        case .smallTrend: return SmallTrend.allowedTimeframes
        case .breakout: return BreakoutDonchian.allowedTimeframes
        case .aiWatcher: return [5, 15, 30, 60, 240]
        case .watchFade, .watchTokyo, .watchStretch: return WatchConfig.timeframes
        default: return NewStrategies.timeframes
        }
    }
    var title: String { btMethod.title }
    var key: String { "auto_tf_" + rawValue }       // per-card "Auto TF" switch (default ON)
}

struct AutoTFDecision: Equatable {
    let tf: Int
    let switched: Bool
    let pf: Double?          // PF of the chosen timeframe (nil when none is green)
    let reason: String
}

enum AutoTF {
    static let hysteresis = 0.10
    static let globalKey = "auto_tf_global"          // global "Auto timeframe" switch in the Backtest tab (default ON)

    static func globalOn(_ d: UserDefaults = .standard) -> Bool { d.object(forKey: globalKey) == nil ? true : d.bool(forKey: globalKey) }
    static func cardOn(_ m: AutoTFMethod, _ d: UserDefaults = .standard) -> Bool { d.object(forKey: m.key) == nil ? true : d.bool(forKey: m.key) }

    /// PF used for the comparison (no losing trade = infinity -> 99).
    static func pf(_ s: BTStats) -> Double { s.pf.isInfinite ? 99 : min(s.pf, 99) }
    static func label(_ tf: Int) -> String { BTConfig.tfLabel(tf) }
    static func f2(_ x: Double) -> String { String(format: "%.2f", x) }

    /// stats: the backtest stats of every ALLOWED timeframe over the chosen period (a timeframe without a row is simply missing).
    /// 3.2.42: maxSL > 0 = only timeframes whose median backtest SL (medianSL) is <= maxSL may be picked (a timeframe without a median
    /// is not limited). The current timeframe is kept when none qualifies.
    static func decide(current: Int, stats: [Int: BTStats], hysteresis h: Double = AutoTF.hysteresis,
                       maxSL: Double = 0, medianSL: [Int: Double] = [:]) -> AutoTFDecision {
        func slOK(_ tf: Int) -> Bool { maxSL <= 0 || (medianSL[tf] ?? 0) <= maxSL + 1e-9 }
        if maxSL > 0 && !stats.keys.contains(where: { slOK($0) && stats[$0]!.isGreen }) && stats.values.contains(where: { $0.isGreen }) {
            return AutoTFDecision(tf: current, switched: false, pf: nil, reason: "no green timeframe with median SL <= Max SL $" + String(format: "%.0f", maxSL) + ": kept " + label(current))
        }
        let stats = stats.filter { slOK($0.key) }
        let greens = stats.filter { $0.value.isGreen }.sorted { a, b in
            if pf(a.value) != pf(b.value) { return pf(a.value) > pf(b.value) }
            if a.value.net != b.value.net { return a.value.net > b.value.net }
            return a.key < b.key
        }
        guard let best = greens.first else {
            return AutoTFDecision(tf: current, switched: false, pf: nil, reason: "none green: kept " + label(current))
        }
        if let cs = stats[current], cs.isGreen {
            if best.key != current && pf(best.value) - pf(cs) >= h - 1e-9 {
                return AutoTFDecision(tf: best.key, switched: true, pf: pf(best.value),
                                      reason: label(best.key) + " PF " + f2(pf(best.value)) + " beats " + label(current) + " PF " + f2(pf(cs)) + " by " + f2(pf(best.value) - pf(cs)))
            }
            return AutoTFDecision(tf: current, switched: false, pf: pf(cs),
                                  reason: best.key == current ? "kept " + label(current) + " (best green)" : "kept " + label(current) + ": " + label(best.key) + " PF " + f2(pf(best.value)) + " is not 0.10 better than PF " + f2(pf(cs)))
        }
        if best.key == current { return AutoTFDecision(tf: current, switched: false, pf: pf(best.value), reason: "kept " + label(current)) }
        return AutoTFDecision(tf: best.key, switched: true, pf: pf(best.value),
                              reason: label(current) + " is not green, " + label(best.key) + " is green with PF " + f2(pf(best.value)))
    }
}

struct AutoTFLogEntry: Codable, Equatable {
    var at: TimeInterval
    var method: String       // AutoTFMethod raw value
    var title: String
    var from: Int
    var to: Int
    var pf: Double
    var period: Int          // days (365 = 1y)
    var reason: String
    var when: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Dubai")
        f.dateFormat = "dd MMM HH:mm"
        return f.string(from: Date(timeIntervalSince1970: at)) + " Dubai"
    }
    var line: String { "\(when) · \(title): \(AutoTF.label(from)) → \(AutoTF.label(to)) (PF " + AutoTF.f2(pf) + ", \(BTConfig.periodLabel(period))) · \(reason)" }
}

/// The app log of automatic timeframe switches (newest first, last 60, persisted in UserDefaults "auto_tf_log_v1").
enum AutoTFLog {
    static let key = "auto_tf_log_v1"
    static let keep = 60
    static func entries(_ d: UserDefaults = .standard) -> [AutoTFLogEntry] {
        guard let data = d.data(forKey: key), let a = try? JSONDecoder().decode([AutoTFLogEntry].self, from: data) else { return [] }
        return a
    }
    static func add(_ e: AutoTFLogEntry, _ d: UserDefaults = .standard) {
        var a = entries(d)
        a.insert(e, at: 0)
        if a.count > keep { a = Array(a.prefix(keep)) }
        if let data = try? JSONEncoder().encode(a) { d.set(data, forKey: key) }
    }
    static func last(for method: AutoTFMethod, _ d: UserDefaults = .standard) -> AutoTFLogEntry? { entries(d).first { $0.method == method.rawValue } }
}
