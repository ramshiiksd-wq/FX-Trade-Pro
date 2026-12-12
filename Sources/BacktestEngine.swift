import Foundation

// MARK: - Daily backtest (app 3.2.34). PURE: no UI, no network, no orders, no ntfy.
// Replays every app method on M5 gold history (XM GOLD export + daily M5 deltas from the EA) on 5M / 15M / 30M / 1H / 4H,
// calling the SAME pure rule functions the live engine calls (ClassicRules, SniperRules, SmallTrend, BreakoutDonchian,
// ProDetectors, NewStrategies) with the same windows, cooldowns, locks, fired-keys, filters and SL / TP / R:R / breakeven.
// Fills: market orders fill at the next M5 open (BUY at the ask = open + spread). Exits on the M5 path: a BUY stop / target
// is hit by the bid (low / high), a SELL by the ask (high / low + spread). When one M5 bar touches both, the stop counts
// first (conservative). $ = profit per 0.01 lot (1 oz), spread included, no commission / swap.
// Level Bounce and the EA Watcher run inside the EA (BTRES message), not here.

enum BTMethod: String, CaseIterable, Identifiable {
    case normal, scalp, bounce, sniper, smallTrend, breakout
    case silverBullet, unicorn, turtleSoup, amd, wyckoff, qm, smc
    case rsiCross, volumeSpike, momentum, simpleBreakout, emaTrend, ema9
    case trendMove, hlLh, insideBar, engulfing, orderBlock, stretch, srBounce, trendEMA, rsiFade, pullScalp, momThrust   // 4.0.0 Backtest Picks
    case asiaSweep                                                 // 4.4.0 Asia Sweep (tag 2)
    case levelBounce, aiWatcher
    case ssD1H1, ssM30, ssD1M15, ssPSAR, ssST                     // 3.2.38: structure / trend strategies (tags 1-5)
    case goldRSniper, goldRBreakout                                // 3.2.39: the EA's Gold strategy R (tag R), app-side port for Analyze / Backtest
    case watchFade, watchTokyo, watchStretch                       // 3.2.40: morning setups (tags J K Q): analyzed + backtested; ordered only with their "Allow trades" switch ON (default OFF)
    // 3.2.39: only the kept strategies are backtested / gated / listed (removed cases stay for old saved data).
    static var allCases: [BTMethod] {
        [.scalp, .smallTrend, .breakout, .volumeSpike, .momentum, .simpleBreakout, .ema9,
         .trendMove, .hlLh, .asiaSweep, .insideBar, .engulfing, .orderBlock, .stretch, .srBounce, .trendEMA, .rsiFade, .pullScalp, .momThrust,
         .aiWatcher, .ssD1H1, .ssD1M15, .ssPSAR, .ssST, .goldRSniper, .goldRBreakout, .watchFade, .watchTokyo, .watchStretch]
    }

    var id: String { rawValue }

    /// 3.2.40: the watch-only setup behind this method (nil for every trading method). Morning setups are ordered only when their "Allow trades" switch is ON (default OFF).
    var watch: WatchSetup? {
        switch self {
        case .watchFade: return .fade
        case .watchTokyo: return .tokyo
        case .watchStretch: return .stretch
        default: return nil
        }
    }
    static func of(_ w: WatchSetup) -> BTMethod { w == .fade ? .watchFade : (w == .tokyo ? .watchTokyo : .watchStretch) }

    /// 3.2.39: Gold strategy R mode (runs live in the EA; GoldR.swift is the same rule set for Analyze / Backtest).
    var goldR: GoldRMode? {
        switch self {
        case .goldRSniper: return .sniper
        case .goldRBreakout: return .breakout
        default: return nil
        }
    }
    static func of(_ g: GoldRMode) -> BTMethod { g == .breakout ? .goldRBreakout : .goldRSniper }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .scalp: return "Scalping"
        case .bounce: return "Bounce"
        case .sniper: return "Sniper"
        case .smallTrend: return "Small Trend"
        case .breakout: return "Breakout"
        case .levelBounce: return "Level Bounce"
        case .aiWatcher: return "EA Watcher (rules)"
        case .goldRSniper: return "Gold R · Sniper 4H"
        case .goldRBreakout: return "Gold R · Breakout 1H"
        case .watchFade, .watchTokyo, .watchStretch: return watch?.title ?? rawValue
        default:
            if let p = pro { return p.title }
            if let n = newStrategy { return n.title }
            if let x = structStrategy { return x.title }
            return rawValue
        }
    }

    /// Order tag in MT5 (comment XAUGoldPro-<tag>).
    var tag: String {
        switch self {
        case .normal: return "N"
        case .scalp: return "S"
        case .bounce: return "B"
        case .sniper: return "P"
        case .smallTrend: return "E"
        case .breakout: return "H"
        case .levelBounce: return "G"
        case .aiWatcher: return "A"
        case .goldRSniper, .goldRBreakout: return "R"
        case .watchFade, .watchTokyo, .watchStretch: return watch?.tag ?? "J"
        case .silverBullet, .unicorn, .turtleSoup, .amd, .wyckoff, .qm, .smc: return "X"
        default: return newStrategy?.tag ?? structStrategy?.tag ?? "?"
        }
    }

    /// 3.2.38: the five structure / trend strategies (StructStrategies.swift).
    var structStrategy: StructStrategy? {
        switch self {
        case .ssD1H1: return .d1h1
        case .ssM30: return .m30
        case .ssD1M15: return .d1m15
        case .ssPSAR: return .psar
        case .ssST: return .supertrend
        default: return nil
        }
    }
    static func of(_ x: StructStrategy) -> BTMethod { allCases.first { $0.structStrategy == x } ?? .normal }

    var pro: ProStrategy? {
        switch self {
        case .silverBullet: return .silverBullet
        case .unicorn: return .unicorn
        case .turtleSoup: return .turtleSoup
        case .amd: return .amd
        case .wyckoff: return .wyckoff
        case .qm: return .qm
        case .smc: return .smc
        default: return nil
        }
    }

    var newStrategy: NewStrategy? {
        switch self {
        case .rsiCross: return .rsiCross
        case .volumeSpike: return .volumeSpike
        case .momentum: return .momentum
        case .simpleBreakout: return .simpleBreakout
        case .emaTrend: return .emaTrend
        case .ema9: return .ema9
        case .trendMove: return .trendMove
        case .hlLh: return .hlLh
        case .insideBar: return .insideBar
        case .engulfing: return .engulfing
        case .orderBlock: return .orderBlock
        case .stretch: return .stretch
        case .srBounce: return .srBounce
        case .trendEMA: return .trendEMA
        case .rsiFade: return .rsiFade
        case .pullScalp: return .pullScalp
        case .momThrust: return .momThrust
        case .asiaSweep: return .asiaSweep
        default: return nil
        }
    }

    static func pro(_ p: ProStrategy) -> BTMethod? { allCases.first { $0.pro == p } }
    static func of(_ n: NewStrategy) -> BTMethod { allCases.first { $0.newStrategy == n } ?? .normal }

    /// Runs inside the EA (results arrive in the BTRES message).
    var runsInEA: Bool { self == .levelBounce || self == .aiWatcher }

    /// Fixed-stack methods only have rows on the timeframe they really trade; the rest show "n/a".
    func supports(_ tf: Int) -> Bool {
        switch self {
        case .sniper: return tf == 5
        case .levelBounce: return tf == 5 || tf == 15
        default:
            if let p = pro { return tf == (p.timeframe == "M15" ? 15 : 5) }
            if let x = structStrategy { return tf == x.tf }
            if let g = goldR { return tf == g.tf }
            if watch != nil { return WatchConfig.timeframes.contains(tf) }     // 3.2.40: morning setups: 5M / 15M / 30M / 1H signal bars
            return BTConfig.timeframes.contains(tf)
        }
    }

    /// How long a confirmed signal stays unresolved without SL / TP (no new signal of the strategy meanwhile). Same as the live
    /// trade tracking: Normal / Sniper / Small Trend / Breakout / Level Bounce / EA Watcher 12 h, Scalping 6 h, Pro 8 h, new six 24 h,
    /// Bounce 2 h. Never shorter than 6 candles of the timeframe.
    var setupHours: Double {
        switch self {
        case .normal, .sniper, .smallTrend, .breakout, .levelBounce, .aiWatcher: return 12
        case .goldRSniper: return 48
        case .goldRBreakout: return 24
        case .watchFade, .watchTokyo, .watchStretch: return 12
        case .scalp: return 6
        case .bounce: return 2
        case .silverBullet, .unicorn, .turtleSoup, .amd, .wyckoff, .qm, .smc: return 8
        default: return NewStrategies.setupExpiry / 3600
        }
    }
    func setupExpiry(tf: Int) -> TimeInterval { max(setupHours * 3600, Double(tf) * 60 * 6) }

    /// Key of the per-strategy "Only trade when backtest is green" switch (ON by default since the confirmation work).
    var gateKey: String { "bt_gate_" + rawValue }
    /// Key of the per-strategy lookback used by the green verdict (default 30 days).
    var lookbackKey: String { "bt_lookback_" + rawValue }
}

enum BTConfig {
    static let timeframes = [5, 15, 30, 60, 240]
    static let lookbacks = [1, 3, 7, 10, 30, 90, 365]   // 3.2.39: + 12 months
    static let defaultLookback = 365                  // 3.2.39: gate default 12 months (was 30 days)
    /// 3.2.40: ONE gate period for every method (app and EA), chosen with the period picker of the Backtest tab. New key (UserDefaults),
    /// default 1 year. The old per-method keys (bt_lookback_<id>) are still readable (BacktestGate.legacyLookback) but no longer used.
    static let gatePeriodKey = "bt_gate_period_days"
    static func gatePeriod(_ d: UserDefaults = .standard) -> Int {
        let v = d.integer(forKey: gatePeriodKey)
        return lookbacks.contains(v) ? v : defaultLookback
    }
    static func periodLabel(_ days: Int) -> String { days == 365 ? "1y" : "\(days)d" }
    static let periodWarning = "Gate uses this period. Short periods (under 30d) often have fewer than 10 trades, so the method stays red and won't trade."
    static let minTradesGreen = 10
    static let maxResultAge: TimeInterval = 36 * 3600      // Daily schedule
    /// Auto-run schedule (Backtest tab): daily (default, 3.2.40), every 4 h or every 1 h. The daily run happens on the first poll after 00:00 Dubai and on app open when 24 h old.
    static let scheduleKey = "bt_schedule_min"
    static let schedules = [60, 240, 1440]
    static let defaultSchedule = 1440
    static func scheduleMinutes(_ d: UserDefaults = .standard) -> Int {
        let v = d.integer(forKey: scheduleKey)
        return schedules.contains(v) ? v : defaultSchedule
    }
    static func scheduleLabel(_ m: Int) -> String { m == 60 ? "Every 1 hour" : (m == 240 ? "Every 4 hours" : "Daily") }
    /// A result is fresh for 2 x the interval (Daily: 36 h).
    static func freshness(scheduleMin m: Int) -> TimeInterval { m >= 1440 ? maxResultAge : Double(2 * m * 60) }
    /// EA results (Level Bounce, EA Watcher): the EA publishes BTRES at most every 4 h, so the app allows 2 x max(interval, 4 h).
    static func eaFreshness(scheduleMin m: Int) -> TimeInterval { m >= 1440 ? maxResultAge : Double(2 * max(m, 240) * 60) }
    static let maxTapsPerDay = 6
    static func tfLabel(_ tf: Int) -> String { tf == 60 ? "1H" : (tf == 240 ? "4H" : "\(tf)M") }
}

/// The live settings the rules read. The app fills it from its @AppStorage values; defaults = app defaults.
struct BTSettings {
    // Normal
    var normalFlags = NormalRuleFlags(h1: true, m15: true, ema20: true, ema50: true, ema200: true, vwap: true, rsi: true, macd: true, adx: true, breakout: true)
    var consensusPct = 65
    var normalPullbackOnly = true
    var normalSessionOnly = true
    // Bounce / Scalping
    var bounceDisabled: Set<String> = []
    var scalpDisabled: Set<String> = []
    var bounceTP1 = 5.0
    var bounceTP2 = 6.0
    var scalpCounterTrend = false
    var scalpMinVotes = 6
    var scalpSmallMode = false
    var scalpSmallSL = 4.0
    var scalpSmallTP = 3.0
    var scalpSessionOnly = true
    // shared order settings
    var tpMode = "TP1"
    var beEnabled = true
    var beN = 4.5, beS = 10.0, beB = 3.0
    var maxPos: [String: Int] = [:]          // tag -> max open positions (default 1)
    // Sniper
    var sniperStrictV3 = true
    var sniperSessionOnly = true
    // Pro
    var proRR = 2.0
    // Breakout
    var breakoutMaxStop = 0.0
    // Small Trend
    var smallTrendTrend = true
    var smallTrendLimit = false
    var smallTrendLimitATR = 0.5
    var smallTrendLimitBars = 8
    var smallTrendBE = false
    // New strategies
    var newParams: [NewStrategy: NewStrategyParams] = [:]
    // 3.2.42: "Small SL" variant per method (absent = as designed). The live order path applies the same SLVariant.
    var slVariant: [BTMethod: SLVariant] = [:]
    func variant(_ m: BTMethod) -> SLVariant { slVariant[m] ?? .none }
    // "Require confirmation" for the existing methods (BTMethod raw values). OFF by default = the live rules as released.
    var requireConfirm: Set<String> = []
    func confirmOn(_ m: BTMethod) -> Bool { requireConfirm.contains(m.rawValue) }

    func ruleOn(_ id: String) -> Bool {
        switch id {
        case "h1": return normalFlags.h1
        case "m15": return normalFlags.m15
        case "ema20": return normalFlags.ema20
        case "ema50": return normalFlags.ema50
        case "ema200": return normalFlags.ema200
        case "vwap": return normalFlags.vwap
        case "rsi": return normalFlags.rsi
        case "macd": return normalFlags.macd
        case "adx": return normalFlags.adx
        case "breakout": return normalFlags.breakout
        default:
            if id.hasPrefix("b_") { return !bounceDisabled.contains(id) }
            return !scalpDisabled.contains(id)
        }
    }
    func maxPositions(_ tag: String) -> Int { max(1, maxPos[tag] ?? 1) }
    func params(_ s: NewStrategy) -> NewStrategyParams { newParams[s] ?? s.defaults }
}

// MARK: Results

struct BTTrade {
    let side: Int
    let entryTime: TimeInterval
    let entry: Double
    let exitTime: TimeInterval
    let exit: Double
    let reason: String      // TP / SL / BE / END
    var pnl: Double { side > 0 ? exit - entry : entry - exit }
    var sl: Double = 0          // 3.2.41: the stop / target the trade was opened with (audit only, never used by the stats)
    var tp: Double = 0
    var spread: Double = 0      // spread at entry
}

struct BTStats: Codable, Equatable {
    var trades = 0
    var wins = 0
    var grossWin = 0.0
    var grossLoss = 0.0
    var net: Double { grossWin - grossLoss }
    var winPct: Double { trades > 0 ? Double(wins) * 100 / Double(trades) : 0 }
    /// Profit factor; .infinity when there was no losing trade.
    var pf: Double { grossLoss > 0 ? grossWin / grossLoss : (grossWin > 0 ? .infinity : 0) }
    var isGreen: Bool { trades >= BTConfig.minTradesGreen && pf >= 1.0 && net > 0 }
    mutating func add(_ p: Double) {
        trades += 1
        if p > 0 { wins += 1; grossWin += p } else { grossLoss += -p }
    }
}

/// One method x timeframe: stats for every lookback (days -> stats). nil row = n/a.
struct BTRow: Codable {
    let method: String
    let tf: Int
    var byLookback: [Int: BTStats]
    var note: String = ""
    var medianSL: Double? = nil     // 3.2.42: median stop distance ($) of the row's trades (Auto TF only picks rows with median SL <= Max SL)
}

// MARK: Market data

struct BTMarket {
    let m5: [GoldCandle]
    let spread: [Double]          // $ per M5 bar (ask - bid)
    let source: String            // "XM GOLD" or "spot, not XM"
    private(set) var tfBars: [Int: [GoldCandle]] = [:]
    private(set) var tfEndIdx: [Int: [Int]] = [:]   // tf bar k complete at the close of M5 bar tfEndIdx[tf][k] (-1 = never)
    private(set) var m5Close: [TimeInterval] = []
    let biasStore = BTBiasStore()

    init(m5: [GoldCandle], spread: [Double], source: String) {
        self.m5 = m5
        self.spread = spread.count == m5.count ? spread : [Double](repeating: 0.30, count: m5.count)
        self.source = source
        m5Close = m5.map { $0.time.timeIntervalSince1970 + 300 }
        for tf in [15, 30, 60, 240] { build(tf) }
        tfBars[5] = m5
        tfEndIdx[5] = Array(0..<m5.count)
    }

    /// Buckets aligned to the UTC epoch (same as ProDetectors.resample). A bucket is complete at the M5 bar that ends it.
    private mutating func build(_ tf: Int) {
        let sec = Double(tf * 60)
        var out: [GoldCandle] = []
        var ends: [Int] = []
        var curBucket = -1.0
        for (j, b) in m5.enumerated() {
            let t = b.time.timeIntervalSince1970
            let bucket = (t / sec).rounded(.down) * sec
            if bucket != curBucket {
                out.append(GoldCandle(time: Date(timeIntervalSince1970: bucket), open: b.open, high: b.high, low: b.low, close: b.close, volume: b.volume))
                ends.append(-1)
                curBucket = bucket
            } else {
                let k = out.count - 1
                out[k].high = max(out[k].high, b.high)
                out[k].low = min(out[k].low, b.low)
                out[k].close = b.close
                out[k].volume += b.volume
            }
            if abs(t + 300 - (bucket + sec)) < 1 { ends[out.count - 1] = j }
        }
        let e2 = ends
        tfBars[tf] = out
        tfEndIdx[tf] = e2
    }

    func bars(_ tf: Int) -> [GoldCandle] { tfBars[tf] ?? [] }
    func endIdx(_ tf: Int) -> [Int] { tfEndIdx[tf] ?? [] }

    /// Number of tf bars fully closed at time T (bars whose open + tf <= T).
    func closedCount(_ tf: Int, at T: TimeInterval) -> Int {
        let b = bars(tf)
        let sec = Double(tf * 60)
        var lo = 0, hi = b.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if b[mid].time.timeIntervalSince1970 + sec <= T + 0.5 { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Closed tf bars at T, only those that opened within the last `days` (Yahoo range emulation), at most `maxBars`.
    func closedWindow(_ tf: Int, at T: TimeInterval, days: Double, maxBars: Int = .max) -> ArraySlice<GoldCandle> {
        let n = closedCount(tf, at: T)
        let b = bars(tf)
        let from = T - days * 86400
        var lo = 0, hi = n
        while lo < hi {
            let mid = (lo + hi) / 2
            if b[mid].time.timeIntervalSince1970 < from { lo = mid + 1 } else { hi = mid }
        }
        let start = max(lo, n - maxBars)
        return b[start..<n]
    }

    /// Last `count` closed bars of tf at T.
    func closedLast(_ tf: Int, at T: TimeInterval, count: Int) -> ArraySlice<GoldCandle> {
        let n = closedCount(tf, at: T)
        return bars(tf)[max(0, n - count)..<n]
    }
}

/// Trend biases the live engine reads from Yahoo, rebuilt from the M5 history at time T with the same ranges.
struct BTBiases {
    var h1 = "SYNCING", m30 = "SYNCING", s15 = "SYNCING", s5 = "SYNCING"
    var h4 = 0

    static func at(_ m: BTMarket, _ T: TimeInterval) -> BTBiases {
        var b = BTBiases()
        let h1c = m.closedWindow(60, at: T, days: 92).map(\.close)            // Yahoo 60m, 3mo
        if h1c.count >= 205, let last = h1c.last {
            let e50 = GoldMath.ema(h1c, period: 50), e200 = GoldMath.ema(h1c, period: 200)
            b.h1 = (e50 > e200 && last > e50) ? "BULLISH" : ((e50 < e200 && last < e50) ? "BEARISH" : "NEUTRAL")
        }
        let m30c = m.closedWindow(30, at: T, days: 31).map(\.close)           // Yahoo 30m, 1mo
        if m30c.count >= 205 { b.m30 = GoldMath.ema(m30c, period: 50) > GoldMath.ema(m30c, period: 200) ? "BULLISH" : "BEARISH" }
        let c15 = m.closedWindow(15, at: T, days: 10).map(\.close)            // Yahoo 15m, 10d
        if c15.count >= 205, let last = c15.last {
            let e50 = GoldMath.ema(c15, period: 50), e200 = GoldMath.ema(c15, period: 200)
            b.s15 = (e50 > e200 && last > e50) ? "BULLISH" : ((e50 < e200 && last < e50) ? "BEARISH" : "NEUTRAL")
        }
        let c5 = m.closedWindow(5, at: T, days: 5).map(\.close)               // Yahoo 5m, 5d
        if c5.count >= 60, let last = c5.last {
            let e20 = GoldMath.ema(c5, period: 20), e50 = GoldMath.ema(c5, period: 50)
            b.s5 = (e20 > e50 && last > e20) ? "BULLISH" : ((e20 < e50 && last < e20) ? "BEARISH" : "NEUTRAL")
        }
        // proH4Bias: Yahoo 60m 3mo resampled to 4h (RealtimeGoldEngine.resampleBars), >= 120 bars, EMA 50 vs 200 (SmallTrend.emaSeries)
        let h1w = Array(m.closedWindow(60, at: T, days: 92))
        let h4 = BTBiases.resampleHours(h1w, hours: 4)
        if h4.count >= 120 {
            let closes = h4.map(\.close)
            if let a = SmallTrend.emaSeries(closes, period: 50).last, let c = SmallTrend.emaSeries(closes, period: 200).last {
                b.h4 = a > c ? 1 : (a < c ? -1 : 0)
            }
        }
        return b
    }
    static func int(_ s: String) -> Int { s == "BULLISH" ? 1 : (s == "BEARISH" ? -1 : 0) }

    /// Copy of RealtimeGoldEngine.resampleBars (private there): buckets of `hours`, including a still-forming last bucket.
    static func resampleHours(_ h1: [GoldCandle], hours: Int) -> [GoldCandle] {
        let bucket = Double(hours * 3600)
        var out: [GoldCandle] = []
        var cur = -1.0
        for b in h1 {
            let start = floor(b.time.timeIntervalSince1970 / bucket) * bucket
            if start == cur, let k = out.indices.last {
                out[k].high = max(out[k].high, b.high)
                out[k].low = min(out[k].low, b.low)
                out[k].close = b.close
                out[k].volume += b.volume
            } else {
                out.append(GoldCandle(time: Date(timeIntervalSince1970: start), open: b.open, high: b.high, low: b.low, close: b.close, volume: b.volume))
                cur = start
            }
        }
        return out
    }
}

// MARK: Orders and the position simulator

struct BTOrder {
    var side: Int
    var sl: Double                 // absolute stop (market orders)
    var tp: Double                 // absolute target
    var beTrigger = 0.0            // $ profit after spread that moves the stop to entry (0 = no breakeven)
    var beOffset = 0.0             // stop goes to entry + side * offset
    var trackAge: TimeInterval = 12 * 3600   // how long the app counts the trade against max open positions
    var eaCapped = false           // the EA counts real open positions (H / E / G / new tags)
    // pending limit (Small Trend limit entry)
    var limitPrice = 0.0
    var limitExpiry: TimeInterval = 0
    var limitCancel = 0.0
    var limitSLDist = 0.0
    var limitTPDist = 0.0
    var beR = 0.0                  // breakeven after +beR x risk (Small Trend), 0 = off
    // delayed market order (new strategies read delayed Yahoo candles): fills at the first M5 open at or after `notBefore`,
    // stop / target at slDist / tpDist from that open (the live price the app sees then)
    var notBefore: TimeInterval = 0
    var slDist = 0.0
    var tpDist = 0.0
}

final class BTSim {
    struct Pos {
        var side: Int
        var entryTime: TimeInterval
        var entry: Double
        var sl: Double
        var tp: Double
        var beTrigger: Double
        var beOffset: Double
        var beR: Double
        var beMoved = false
        var trackUntil: TimeInterval
        var eaCapped: Bool
        var appTracking = true
        var sl0: Double = 0     // 3.2.41: stop as opened (breakeven moves sl)
        var sp0: Double = 0
    }
    struct Pending { var order: BTOrder; var placed: TimeInterval }

    let m: BTMarket
    var open: [Pos] = []
    var trades: [BTTrade] = []
    var queued: [BTOrder] = []          // fill at the next M5 open
    var delayed: [BTOrder] = []         // fill at the first M5 open >= notBefore
    var pending: [Pending] = []
    var maxHold: TimeInterval = 14 * 86400
    var variant = SLVariant.none        // 3.2.42 Small SL: applied to every order at its fill (reference = the fill price before spread)

    init(_ m: BTMarket) { self.m = m }

    func openCount(at T: TimeInterval) -> Int {
        open.filter { $0.eaCapped || ($0.appTracking && T <= $0.trackUntil) }.count + pending.count + queued.count + delayed.count
    }

    /// Ticks of M5 bar j: fills queued market orders at its open, works pending limits, then stops / targets / breakeven.
    func process(_ j: Int) {
        let b = m.m5[j], sp = m.spread[j]
        let t0 = b.time.timeIntervalSince1970
        for var o in queued {
            let fill = o.side > 0 ? b.open + sp : b.open
            if !variant.isNone {                       // 3.2.42: from the fill (live: the order's entry price), so the stop is never wider than the cap
                guard let lv = variant.levels(side: o.side, entry: fill, sl: o.sl, tp: o.tp) else { continue }
                o.sl = lv.sl; o.tp = lv.tp
            }
            open.append(Pos(side: o.side, entryTime: t0, entry: fill, sl: o.sl, tp: o.tp, beTrigger: o.beTrigger, beOffset: o.beOffset,
                            beR: o.beR, trackUntil: t0 + o.trackAge, eaCapped: o.eaCapped))
                            open[open.count - 1].sl0 = open[open.count - 1].sl; open[open.count - 1].sp0 = sp   // 3.2.41 audit
        }
        queued.removeAll()
        if !delayed.isEmpty {
            var rest: [BTOrder] = []
            for var o in delayed {
                if t0 >= o.notBefore {
                    if !variant.isNone {               // 3.2.42
                        guard let v = variant.apply(slDist: o.slDist, tpDist: o.tpDist) else { continue }
                        o.slDist = v.sl; o.tpDist = v.tp
                    }
                    // more than 30 min late (weekend / data gap): the app would see a stale candle and skip it
                    if t0 - o.notBefore > 1800 { continue }
                    let ref = b.open
                    let fill = o.side > 0 ? ref + sp : ref
                    let sl = ((ref - Double(o.side) * o.slDist) * 100).rounded() / 100
                    let tp = ((ref + Double(o.side) * o.tpDist) * 100).rounded() / 100
                    open.append(Pos(side: o.side, entryTime: t0, entry: fill, sl: sl, tp: tp, beTrigger: 0, beOffset: o.beOffset,
                                    beR: o.beR, trackUntil: t0 + o.trackAge, eaCapped: o.eaCapped))
                                    open[open.count - 1].sl0 = open[open.count - 1].sl; open[open.count - 1].sp0 = sp   // 3.2.41 audit
                } else { rest.append(o) }
            }
            delayed = rest
        }
        // pending limits: filled when the bar trades through the price; cancelled at expiry or when the target was reached first
        var keep: [Pending] = []
        for p in pending {
            var o = p.order
            if !variant.isNone {                       // 3.2.42
                guard let v = variant.apply(slDist: o.limitSLDist, tpDist: o.limitTPDist) else { continue }
                o.limitSLDist = v.sl; o.limitTPDist = v.tp
            }
            if t0 >= o.limitExpiry { continue }
            let cancelHit = o.side > 0 ? b.high >= o.limitCancel : b.low + sp <= o.limitCancel
            let fillHit = o.side > 0 ? b.low + sp <= o.limitPrice : b.high >= o.limitPrice
            if fillHit && !cancelHit {
                let fill = o.limitPrice
                open.append(Pos(side: o.side, entryTime: t0, entry: fill, sl: fill - Double(o.side) * o.limitSLDist,
                                tp: fill + Double(o.side) * o.limitTPDist, beTrigger: 0, beOffset: o.beOffset, beR: o.beR,
                                trackUntil: t0 + o.trackAge, eaCapped: o.eaCapped))
                                open[open.count - 1].sl0 = open[open.count - 1].sl; open[open.count - 1].sp0 = sp   // 3.2.41 audit
            } else if cancelHit { continue } else { keep.append(p) }
        }
        pending = keep
        var still: [Pos] = []
        for var p in open {
            let bidLo = b.low, bidHi = b.high, askLo = b.low + sp, askHi = b.high + sp
            let hitSL = p.side > 0 ? bidLo <= p.sl : askHi >= p.sl
            let hitTP = p.side > 0 ? bidHi >= p.tp : askLo <= p.tp
            if hitSL {
                // a gap through the stop fills at the open
                let px = p.side > 0 ? min(p.sl, b.open) : max(p.sl, b.open + sp)
                trades.append(BTTrade(side: p.side, entryTime: p.entryTime, entry: p.entry, exitTime: t0, exit: px, reason: p.beMoved ? "BE" : "SL"))
                trades[trades.count - 1].sl = p.sl0; trades[trades.count - 1].tp = p.tp; trades[trades.count - 1].spread = p.sp0   // 3.2.41 audit
                continue
            }
            if hitTP {
                let px = p.side > 0 ? max(p.tp, b.open) : min(p.tp, b.open + sp)
                trades.append(BTTrade(side: p.side, entryTime: p.entryTime, entry: p.entry, exitTime: t0, exit: px, reason: "TP"))
                trades[trades.count - 1].sl = p.sl0; trades[trades.count - 1].tp = p.tp; trades[trades.count - 1].spread = p.sp0   // 3.2.41 audit
                continue
            }
            if t0 + 300 - p.entryTime > maxHold {
                let px = p.side > 0 ? b.close : b.close + sp
                trades.append(BTTrade(side: p.side, entryTime: p.entryTime, entry: p.entry, exitTime: t0 + 300, exit: px, reason: "END"))
                trades[trades.count - 1].sl = p.sl0; trades[trades.count - 1].tp = p.tp; trades[trades.count - 1].spread = p.sp0   // 3.2.41 audit
                continue
            }
            // the app stops tracking at its own SL / TP view of the mid price, or after trackAge
            if p.appTracking && t0 + 300 > p.trackUntil { p.appTracking = false }
            // breakeven: profit after spread at the best price of this bar (applies from the next bar on)
            if !p.beMoved {
                let best = p.side > 0 ? bidHi - p.entry : p.entry - askLo
                let risk = abs(p.entry - p.sl)
                if (p.beTrigger > 0 && best >= p.beTrigger) || (p.beR > 0 && best >= p.beR * risk) {
                    p.beMoved = true
                    p.sl = p.entry + Double(p.side) * p.beOffset
                }
            }
            still.append(p)
        }
        open = still
    }

    func closeAll(at j: Int) {
        let b = m.m5[j], sp = m.spread[j]
        for p in open {
            trades.append(BTTrade(side: p.side, entryTime: p.entryTime, entry: p.entry, exitTime: b.time.timeIntervalSince1970 + 300,
                                  exit: p.side > 0 ? b.close : b.close + sp, reason: "END"))
            trades[trades.count - 1].sl = p.sl0; trades[trades.count - 1].tp = p.tp; trades[trades.count - 1].spread = p.sp0   // 3.2.41 audit
        }
        open.removeAll()
    }
}

// MARK: Strategy adapters: the live evaluate functions with their live state

protocol BTRunner: AnyObject {
    /// Called at the close of every M5 bar j (time T = close). tfClosed = a bar of the run timeframe just closed.
    func onClose(j: Int, T: TimeInterval, tfClosed: Bool, live: Double, sim: BTSim, ctx: BTContext)
    /// Ticks of bar j (before its close), e.g. lock release.
    func onBar(j: Int, sim: BTSim, ctx: BTContext)
}
extension BTRunner { func onBar(j: Int, sim: BTSim, ctx: BTContext) {} }

/// Biases at the close of M5 bar j, computed once per market and shared by every run.
final class BTBiasStore {
    private var cache: [Int: BTBiases] = [:]
    private let q = NSLock()
    func get(_ j: Int, _ make: () -> BTBiases) -> BTBiases {
        q.lock(); defer { q.unlock() }
        if let b = cache[j] { return b }
        let b = make()
        cache[j] = b
        return b
    }
}

final class BTContext {
    let m: BTMarket
    let s: BTSettings
    let tf: Int
    init(_ m: BTMarket, _ s: BTSettings, tf: Int) { self.m = m; self.s = s; self.tf = tf }
    func biases(_ j: Int) -> BTBiases {
        let m = self.m
        return m.biasStore.get(j) { BTBiases.at(m, m.m5Close[j]) }
    }
    /// signalBlockReason "MARKET CLOSED" (schedule) at time T.
    func marketClosed(_ T: TimeInterval) -> Bool { GoldMath.goldMarketScheduledClosed(Date(timeIntervalSince1970: T)) }
}

/// Normal / Bounce / Scalping: ClassicRules + the engine's lock, cooldown and last-bar memory (withStrategyLock / checkOneLock).
final class BTClassicRunner: BTRunner {
    enum Kind { case normal, bounce, scalp }
    let kind: Kind
    var lock: ClassicLockView? = nil
    var memory = ClassicMemory(lastAlertTimestamp: 0, lastAlertPrice: 0, lastBarStamp: 0)
    init(_ k: Kind) { kind = k }
    var lockMaxAge: TimeInterval { kind == .normal ? 900 : (kind == .scalp ? 300 : 600) }

    func onBar(j: Int, sim: BTSim, ctx: BTContext) {
        guard let l = lock else { return }
        let b = ctx.m.m5[j]
        let releaseTP = ctx.s.tpMode == "TP2" ? l.tp2 : l.tp1
        let elapsed = b.time.timeIntervalSince1970 + 300 - memory.lastAlertTimestamp
        if l.signal.hasPrefix("BUY") {
            if b.low <= l.sl || b.high >= releaseTP || elapsed > lockMaxAge { lock = nil }
        } else if l.signal.hasPrefix("SELL") {
            if b.high >= l.sl || b.low <= releaseTP || elapsed > lockMaxAge { lock = nil }
        }
    }

    func onClose(j: Int, T: TimeInterval, tfClosed: Bool, live: Double, sim: BTSim, ctx: BTContext) {
        // the live engine evaluates on every tick; a closed bar can only fire on the first tick after its close
        guard tfClosed, !ctx.marketClosed(T + 1) else { return }
        let tf = ctx.tf, sec = Double(tf * 60), label = BTConfig.tfLabel(tf)
        let closed = Array(ctx.m.closedLast(tf, at: T, count: 319))
        let now = Date(timeIntervalSince1970: T + 1)
        let bi = ctx.biases(j)
        let s = ctx.s
        let r: ClassicResult?
        switch kind {
        case .normal:
            r = ClassicRules.normal(closed: closed, livePrice: live, tfLabel: label, barSeconds: sec, now: now, flags: s.normalFlags,
                                    consensusPct: s.consensusPct, pullbackOnly: s.normalPullbackOnly, sessionOnly: s.normalSessionOnly,
                                    h1TrendBias: bi.h1, m30ConfirmBias: bi.m30, proH4Bias: bi.h4, lock: lock, memory: memory, previewOnly: false)
        case .bounce:
            r = ClassicRules.bounce(closed: closed, livePrice: live, tfLabel: label, barSeconds: sec, now: now, ruleOn: { s.ruleOn($0) },
                                    consensusPct: s.consensusPct, tp1: s.bounceTP1, tp2: s.bounceTP2, lock: lock, memory: memory)
        case .scalp:
            r = ClassicRules.scalp(closed: closed, livePrice: live, tfLabel: label, barSeconds: sec, now: now, ruleOn: { s.ruleOn($0) },
                                   trendOn: { s.ruleOn($0) && !s.scalpCounterTrend }, scalp15Bias: bi.s15, scalp5Bias: bi.s5,
                                   minVotes: s.scalpMinVotes, smallMode: s.scalpSmallMode, smallSL: s.scalpSmallSL, smallTP: s.scalpSmallTP,
                                   sessionOnly: s.scalpSessionOnly, lock: lock, memory: memory)
        }
        guard let res = r, !res.locked, res.fire else { return }
        memory.lastBarStamp = res.barStamp
        memory.lastAlertTimestamp = T + 1
        memory.lastAlertPrice = res.entryRef
        lock = ClassicLockView(signal: res.signal, timeframe: label, entry: res.entry, sl: res.sl, tp1: res.tp1, tp2: res.tp2)
        // autoExecute: one open trade per strategy (app tracking), TP1 or TP2, BE trigger per strategy
        let tag = kind == .normal ? "N" : (kind == .bounce ? "B" : "S")
        guard sim.openCount(at: T) < s.maxPositions(tag) else { return }
        let side = res.direction == "BUY" ? 1 : -1
        let tp = s.tpMode == "TP2" ? res.tp2 : res.tp1
        let be = s.beEnabled ? (kind == .normal ? s.beN : (kind == .bounce ? s.beB : s.beS)) : 0
        let age: TimeInterval = kind == .normal ? 12 * 3600 : (kind == .bounce ? 1800 : 6 * 3600)
        sim.queued.append(BTOrder(side: side, sl: res.sl, tp: tp, beTrigger: be, trackAge: age))
    }
}

/// Sniper: SniperRules.evaluate on the same M5 (240 closed) / M15 (1mo) / H1 (3mo) / H4 (from H1, last 220) stack.
final class BTSniperRunner: BTRunner {
    var lastStamp: TimeInterval = 0
    var lastTag = ""
    func onClose(j: Int, T: TimeInterval, tfClosed: Bool, live: Double, sim: BTSim, ctx: BTContext) {
        guard !ctx.marketClosed(T + 1) else { return }
        let m = ctx.m, s = ctx.s
        let m5 = Array(m.closedLast(5, at: T, count: 299))
        guard m5.count >= SniperRules.minM5Bars + 1, let last = m5.last else { return }
        let stamp = last.time.timeIntervalSince1970
        guard stamp > lastStamp else { return }
        lastStamp = stamp
        let m15 = Array(m.closedWindow(15, at: T, days: 31))
        let h1 = Array(m.closedWindow(60, at: T, days: 92))
        let h4 = Array(BTBiases.resampleHours(h1, hours: 4).suffix(220))
        let res = SniperRules.evaluate(m5: m5, m15: m15, h1: h1, h4: h4, strictV3: s.sniperStrictV3, sessionOnly: s.sniperSessionOnly,
                                       now: Date(timeIntervalSince1970: T + 1))
        guard let sig = res.signal else { return }
        let entry = live > 0 ? live : last.close
        let isBuy = sig.direction == "BUY"
        let sl = ((isBuy ? entry - sig.slDistance : entry + sig.slDistance) * 100).rounded() / 100
        let tp = ((isBuy ? entry + sig.tpDistance : entry - sig.tpDistance) * 100).rounded() / 100
        let tag = "P_\(sig.direction)_\(Int(stamp))"
        guard lastTag != tag, sim.openCount(at: T) < s.maxPositions("P") else { return }
        lastTag = tag
        sim.queued.append(BTOrder(side: isBuy ? 1 : -1, sl: sl, tp: tp, beTrigger: s.beEnabled ? sig.beDistance : 0, trackAge: 12 * 3600))
    }
}

/// Pro x7: ProDetectors.evaluate on the 1500 closed M5 bars the app keeps (M15 / H1 resampled from them), H4 trend filter,
/// fired keys, $2 min / $30 max risk, proRR target, breakeven after 1R.
/// The ProMarket of the last M5 close, shared by the Pro runners of one replay (they all read the same 1500 bars).
final class BTProShared {
    var j = -1
    var market: ProMarket? = nil
    func at(_ j: Int, _ m: BTMarket, _ T: TimeInterval) -> ProMarket {
        if j == self.j, let mk = market { return mk }
        let closed = Array(m.closedLast(5, at: T, count: 1499))
        let mk = ProMarket(m5: closed, m15: ProDetectors.resample(closed, minutes: 15), h1: ProDetectors.resample(closed, minutes: 60))
        self.j = j
        market = mk
        return mk
    }
}

final class BTProRunner: BTRunner {
    let p: ProStrategy
    let shared: BTProShared
    var lastStamp: TimeInterval = 0
    var fired: Set<String> = []
    init(_ p: ProStrategy, shared: BTProShared = BTProShared()) { self.p = p; self.shared = shared }
    func onClose(j: Int, T: TimeInterval, tfClosed: Bool, live: Double, sim: BTSim, ctx: BTContext) {
        guard !ctx.marketClosed(T + 1) else { return }
        let n = ctx.m.closedCount(5, at: T)
        guard min(n, 1499) >= 130 else { return }
        let stamp = ctx.m.m5[n - 1].time.timeIntervalSince1970
        guard stamp > lastStamp else { return }
        lastStamp = stamp
        let m15JustClosed = (stamp + 300).truncatingRemainder(dividingBy: 900) < 1
        if p.needsM15Close && !m15JustClosed { return }
        let market = shared.at(j, ctx.m, T)
        guard let sig = ProDetectors.evaluate(p, market), !fired.contains(sig.key) else { return }
        guard GoldMath.isFreshBar(stamp, barSeconds: 300, now: T + 1) else { return }
        let h4 = ctx.biases(j).h4
        if h4 != 0 && (h4 > 0) != (sig.direction == "BUY") { return }
        fired.insert(sig.key)
        if fired.count > 300 { fired.removeAll() }
        let isBuy = sig.direction == "BUY"
        let entry = live > 0 ? live : sig.refPrice
        guard isBuy ? sig.stop < entry : sig.stop > entry else { return }
        var risk = abs(entry - sig.stop)
        if risk > 30.0 { return }
        if risk < 2.0 { risk = 2.0 }
        let s = ctx.s
        let sl = ((isBuy ? entry - risk : entry + risk) * 100).rounded() / 100
        let tp = ((isBuy ? entry + risk * s.proRR : entry - risk * s.proRR) * 100).rounded() / 100
        guard sim.openCount(at: T) < s.maxPositions("X") else { return }
        sim.queued.append(BTOrder(side: isBuy ? 1 : -1, sl: sl, tp: tp, beTrigger: s.beEnabled ? risk : 0, trackAge: 8 * 3600))
    }
}

/// How many closed M5 bars the app keeps for Breakout / Small Trend (proKeepBars). Off-live timeframes that need more bars
/// than that (1H / 4H) get a longer window so they can be tested at all (noted in the row).
func btM5Window(tf: Int, minBars: Int) -> Int { max(1499, (minBars + 10) * tf / 5) }

/// Breakout (H): BreakoutDonchian.signal on resampled M5, 1H/30M trend filter (always on), fired keys, stop cap, 2R, no BE.
final class BTBreakoutRunner: BTRunner {
    var fired: Set<String> = []
    func onClose(j: Int, T: TimeInterval, tfClosed: Bool, live: Double, sim: BTSim, ctx: BTContext) {
        guard tfClosed, !ctx.marketClosed(T + 1) else { return }
        let tf = ctx.tf, sec = Double(tf * 60)
        let closed = Array(ctx.m.closedLast(5, at: T, count: btM5Window(tf: tf, minBars: BreakoutDonchian.minBarsForLive)))
        let bars = tf == 5 ? closed : ProDetectors.resample(closed, minutes: tf)
        guard bars.count >= BreakoutDonchian.minBarsForLive, let lastBar = bars.last,
              abs(lastBar.time.timeIntervalSince1970 + sec - T) < 1 else { return }
        guard let sig = BreakoutDonchian.signal(bars: bars, timeframeMinutes: tf, isGoldPause: { GoldMath.goldMarketScheduledClosed($0) }) else { return }
        let key = "H_\(tf)_\(Int(sig.barOpen.timeIntervalSince1970))"
        guard !fired.contains(key), GoldMath.isFreshBar(sig.barOpen.timeIntervalSince1970, barSeconds: sec, now: T + 1) else { return }
        let bi = ctx.biases(j)
        if SmallTrend.trendBlocks(side: sig.side, h1: BTBiases.int(bi.h1), m30: BTBiases.int(bi.m30), filterOn: true) { return }
        fired.insert(key)
        if fired.count > 200 { fired.removeAll() }
        let s = ctx.s
        let entry = live > 0 ? live : sig.close
        let cap = s.breakoutMaxStop > 0 ? s.breakoutMaxStop : BreakoutDonchian.riskCap(timeframeMinutes: tf)
        let risk = max(sig.riskDistance, 2.0)
        let rr = BreakoutDonchian.rewardToRisk
        if risk > cap { return }
        let sl = ((sig.buy ? entry - risk : entry + risk) * 100).rounded() / 100
        let tp = ((sig.buy ? entry + risk * rr : entry - risk * rr) * 100).rounded() / 100
        guard sim.openCount(at: T) < 1 else { return }      // EA: one H position
        sim.queued.append(BTOrder(side: sig.side, sl: sl, tp: tp, trackAge: 12 * 3600, eaCapped: true))
    }
}

/// Small Trend (E): SmallTrend.evaluate, optional 1H/30M filter, cooldown, fired keys, 2R, optional limit entry / BE (EA rules).
final class BTSmallTrendRunner: BTRunner {
    var fired: Set<String> = []
    var lastSignalBar: TimeInterval = 0
    func onClose(j: Int, T: TimeInterval, tfClosed: Bool, live: Double, sim: BTSim, ctx: BTContext) {
        guard tfClosed, !ctx.marketClosed(T + 1) else { return }
        let tf = ctx.tf, sec = Double(tf * 60), s = ctx.s
        let closed = Array(ctx.m.closedLast(5, at: T, count: btM5Window(tf: tf, minBars: SmallTrend.minBarsForLive)))
        let bars = tf == 5 ? closed : ProDetectors.resample(closed, minutes: tf)
        guard bars.count >= SmallTrend.minBarsForLive, let lastBar = bars.last,
              abs(lastBar.time.timeIntervalSince1970 + sec - T) < 1 else { return }
        let m15 = tf == 15 ? bars : ProDetectors.resample(closed, minutes: 15)
        guard let sig = SmallTrend.evaluate(entry: bars, timeframeMinutes: tf, m5: closed, m15: m15,
                                            isGoldPause: { GoldMath.goldMarketScheduledClosed($0) }) else { return }
        let bi = ctx.biases(j)
        let h1 = BTBiases.int(bi.h1), m30 = BTBiases.int(bi.m30)
        if s.smallTrendTrend {
            if bi.h1 == "SYNCING" || bi.m30 == "SYNCING" { return }
            if SmallTrend.trendBlocks(side: sig.side, h1: h1, m30: m30, filterOn: true) { return }
        }
        let barOpen = sig.barOpen.timeIntervalSince1970
        if SmallTrend.cooldownBlocked(barOpen: barOpen, lastSignalBarOpen: lastSignalBar, timeframeMinutes: tf) { return }
        let key = "E_\(tf)_\(Int(barOpen))"
        guard !fired.contains(key), GoldMath.isFreshBar(barOpen, barSeconds: sec, now: T + 1) else { return }
        fired.insert(key)
        if fired.count > 200 { fired.removeAll() }
        lastSignalBar = barOpen
        let entry = live > 0 ? live : sig.close
        let risk = sig.riskDistance, rr = SmallTrend.rewardToRisk
        let sl = ((sig.buy ? entry - risk : entry + risk) * 100).rounded() / 100
        let tp = ((sig.buy ? entry + risk * rr : entry - risk * rr) * 100).rounded() / 100
        guard sim.openCount(at: T) < s.maxPositions("E") else { return }
        var o = BTOrder(side: sig.side, sl: sl, tp: tp, trackAge: 12 * 3600, eaCapped: true)
        if s.smallTrendBE { o.beR = 1.0; o.beOffset = 0.30 }
        if s.smallTrendLimit && (tf == 5 || tf == 15) {
            let atr = min(sig.atr, 60)
            let lim = sig.close - Double(sig.side) * s.smallTrendLimitATR * atr
            let slDist = abs(entry - sl)
            o.limitPrice = lim
            o.limitSLDist = slDist
            o.limitTPDist = 2 * slDist
            o.limitCancel = sig.close + Double(sig.side) * 2 * slDist
            o.limitExpiry = barOpen + sec + Double(max(1, s.smallTrendLimitBars) * tf * 60)
            sim.pending.append(BTSim.Pending(order: o, placed: T))
            return
        }
        sim.queued.append(o)
    }
}

/// The six new strategies (NewStrategies.swift) as the app runs them: the last 300 closed candles of the timeframe from the
/// delayed Yahoo feed (a closed candle is seen about NewStrategies.liveDelay seconds after it closes), cooldown in candles,
/// market entry at the live price then, ATR stop, R:R target, own tag, one position by default (EA cap).
final class BTNewRunner: BTRunner {
    let st: NewStrategy
    var mem = ConfirmMemory()
    init(_ st: NewStrategy) { self.st = st }
    func onClose(j: Int, T: TimeInterval, tfClosed: Bool, live: Double, sim: BTSim, ctx: BTContext) {
        guard tfClosed else { return }
        let tf = ctx.tf, s = ctx.s
        let seenAt = T + NewStrategies.liveDelay
        if ctx.marketClosed(seenAt) { return }
        let bars = Array(ctx.m.closedLast(tf, at: T, count: NewStrategies.windowBars))
        let prm = s.params(st)
        // WATCHING -> CONFIRMED (NewStrategies.confirm): one signal per setup, on the confirmation candle
        guard let sig = NewStrategies.confirm(st, bars: bars, tf: tf, params: prm, now: Date(timeIntervalSince1970: seenAt), mem: &mem) else { return }
        guard sim.openCount(at: T) < s.maxPositions(st.tag) else { return }
        var o = BTOrder(side: sig.side, sl: 0, tp: 0, trackAge: 24 * 3600, eaCapped: true, beR: prm.beR)
        o.notBefore = seenAt
        o.slDist = sig.risk
        o.tpDist = sig.tpDist > 0 ? sig.tpDist : sig.risk * (prm.rr > 0 ? prm.rr : 1)   // 4.0.0: fixed $ / EMA20 targets of the picks
        sim.delayed.append(o)
    }
}

/// "Require confirmation" for an existing method: the method's own rule fires on candle i (WATCHING, its order is held back),
/// candle i+1 must confirm (Confirmation.check), then ONE order is placed from candle i+1 with the trigger's own stop / target
/// distances, and nothing new until that signal's SL / TP / expiry. Same Confirmation.step as the Analyze tab and the live engine.
final class BTConfirmRunner: BTRunner {
    let inner: BTRunner
    let method: BTMethod
    var mem = ConfirmMemory()
    private var tmpl: BTOrder? = nil
    private var refEntry = 0.0
    init(_ inner: BTRunner, _ method: BTMethod) { self.inner = inner; self.method = method }
    func onBar(j: Int, sim: BTSim, ctx: BTContext) { inner.onBar(j: j, sim: sim, ctx: ctx) }

    func onClose(j: Int, T: TimeInterval, tfClosed: Bool, live: Double, sim: BTSim, ctx: BTContext) {
        guard tfClosed else { inner.onClose(j: j, T: T, tfClosed: tfClosed, live: live, sim: sim, ctx: ctx); return }
        let tf = ctx.tf, sec = Double(tf * 60)
        let q0 = sim.queued.count, d0 = sim.delayed.count, p0 = sim.pending.count
        inner.onClose(j: j, T: T, tfClosed: tfClosed, live: live, sim: sim, ctx: ctx)
        // take back what the method just ordered: that is only the trigger (WATCHING)
        var taken: BTOrder? = nil
        if sim.queued.count > q0 { taken = sim.queued[q0]; sim.queued.removeSubrange(q0...) }
        if sim.delayed.count > d0 { taken = taken ?? sim.delayed[d0]; sim.delayed.removeSubrange(d0...) }
        if sim.pending.count > p0 { taken = taken ?? sim.pending[p0].order; sim.pending.removeSubrange(p0...) }
        let bars = Array(ctx.m.closedLast(tf, at: T, count: 300))
        guard let c = bars.last, abs(c.time.timeIntervalSince1970 + sec - T) < 1 else { return }
        var trig: PendingTrigger? = nil
        var newTmpl: BTOrder? = nil
        var ref = 0.0
        if let o = taken {
            ref = live > 0 ? live : c.close
            var risk = abs(ref - o.sl), reward = abs(o.tp - ref)
            if o.slDist > 0 { risk = o.slDist; reward = o.tpDist }
            if o.limitPrice > 0 { risk = o.limitSLDist; reward = o.limitTPDist }
            var t = PendingTrigger(side: o.side, barOpen: c.time.timeIntervalSince1970, close: c.close, riskDist: risk, tpDist: reward, kind: "follow",
                                   note: "\(method.title) rule fired")
            if method == .breakout, bars.count > 22 {                       // Breakout (Donchian 20): the broken channel level
                let n = bars.count
                let prev = bars[(n - 21)..<(n - 1)]
                t.kind = "hold"
                t.level = o.side > 0 ? prev.map(\.high).max()! : prev.map(\.low).min()!
                t.note = String(format: "close %@ the 20-bar %@ %.2f", o.side > 0 ? "above" : "below", o.side > 0 ? "high" : "low", t.level)
            }
            trig = t
            newTmpl = o
        }
        let hadPending = mem.pending != nil
        let oldTmpl = tmpl, oldRef = refEntry
        let issued = Confirmation.step(&mem, bars: bars, barSec: sec, key: "\(method.rawValue)|\(tf)", expirySec: method.setupExpiry(tf: tf), newTrigger: trig)
        if mem.pending != nil && mem.pending?.barOpen == c.time.timeIntervalSince1970 { tmpl = newTmpl; refEntry = ref }
        guard let iss = issued, hadPending, var o = oldTmpl else { return }
        _ = oldRef
        let entryRef = live > 0 ? live : c.close
        let risk = abs(iss.entry - iss.sl), reward = abs(iss.tp - iss.entry)
        guard sim.openCount(at: T) < ctx.s.maxPositions(method.tag) else { return }
        if o.limitPrice > 0 {                                               // Small Trend limit mode: re-base the limit on the confirmation candle
            let shift = iss.entry - bars[bars.count - 2].close
            o.limitPrice += shift; o.limitCancel += shift
            o.limitExpiry = c.time.timeIntervalSince1970 + sec + (o.limitExpiry - (bars[bars.count - 2].time.timeIntervalSince1970 + 2 * sec))
            sim.pending.append(BTSim.Pending(order: o, placed: T))
            return
        }
        if o.slDist > 0 { o.slDist = risk; o.tpDist = reward; sim.delayed.append(o); return }
        o.sl = ((entryRef - Double(iss.side) * risk) * 100).rounded() / 100
        o.tp = ((entryRef + Double(iss.side) * reward) * 100).rounded() / 100
        sim.queued.append(o)
    }
}

// MARK: Driver

enum BacktestEngine {
    static func runner(_ m: BTMethod) -> BTRunner? {
        switch m {
        case .normal: return BTClassicRunner(.normal)
        case .bounce: return BTClassicRunner(.bounce)
        case .scalp: return BTClassicRunner(.scalp)
        case .sniper: return BTSniperRunner()
        case .breakout: return BTBreakoutRunner()
        case .smallTrend: return BTSmallTrendRunner()
        case .levelBounce, .aiWatcher: return nil
        default:
            if let p = m.pro { return BTProRunner(p) }
            if let n = m.newStrategy { return BTNewRunner(n) }
            return nil
        }
    }

    /// Replays one method on one timeframe over the M5 index range [from, to). Returns the closed trades.
    /// 3.2.42: median |entry - SL| of the trades that carry an SL (nil = none).
    static func medianSL(_ t: [BTTrade]) -> Double? {
        let a = t.filter { $0.sl > 0 }.map { abs($0.entry - $0.sl) }.sorted()
        guard !a.isEmpty else { return nil }
        return a.count % 2 == 1 ? a[a.count / 2] : (a[a.count / 2 - 1] + a[a.count / 2]) / 2
    }

    static func replay(_ method: BTMethod, tf: Int, market: BTMarket, settings: BTSettings, from: Int, to: Int) -> [BTTrade] {
        replayMany([method], tf: tf, market: market, settings: settings, from: from, to: to)[method] ?? []
    }

    /// Several methods on one timeframe in one pass (each with its own runner and its own positions). Pro methods share
    /// the M5 / M15 / H1 window of each step.
    static func replayMany(_ methods: [BTMethod], tf: Int, market: BTMarket, settings: BTSettings, from: Int, to: Int) -> [BTMethod: [BTTrade]] {
        let shared = BTProShared()
        var jobs: [(BTMethod, BTRunner, BTSim)] = []
        for m in methods where m.supports(tf) {
            var r: BTRunner? = m.pro.map { BTProRunner($0, shared: shared) } ?? runner(m)
            if let base = r, m.newStrategy == nil, settings.confirmOn(m) { r = BTConfirmRunner(base, m) }
            if let r = r { let sim = BTSim(market); sim.variant = settings.variant(m); jobs.append((m, r, sim)) }
        }
        let ctx = BTContext(market, settings, tf: tf)
        let sec = Double(tf * 60)
        let end = min(to, market.m5.count - 1)
        guard from < end, !jobs.isEmpty else { return [:] }
        for j in from..<end {
            let T = market.m5Close[j]
            let tfClosed = (T.truncatingRemainder(dividingBy: sec)) < 1
            // live price at the first tick after the close = next M5 open (if the next bar follows directly)
            let nb = market.m5[j + 1]
            let live = abs(nb.time.timeIntervalSince1970 - T) < 1 ? nb.open : 0
            for (_, r, sim) in jobs {
                sim.process(j)
                r.onBar(j: j, sim: sim, ctx: ctx)
                r.onClose(j: j, T: T, tfClosed: tfClosed, live: live, sim: sim, ctx: ctx)
                if live == 0 { sim.queued.removeAll() }   // no bar right after the close (weekend / gap): no fill
            }
        }
        var out: [BTMethod: [BTTrade]] = [:]
        for (m, _, sim) in jobs { sim.closeAll(at: end - 1); out[m] = sim.trades }
        return out
    }

    /// 3.2.38: the structure / trend strategies, replayed over the whole history with the study's single-position simulator
    /// (StructEngine.run, the same code the live engine and Analyze call): signal on a closed candle, fill at the next candle open
    /// at that M5 bar's spread (BUY at the ask), no slippage, stop before target, flips / structure breaks close at the next open.
    /// Supertrend includes the 3 ATR safety stop the live order carries. D1 = New York 17:00 days from the M5 bars.
    static func structTrades(_ x: StructStrategy, market: BTMarket, variant: SLVariant = .none, slip: Double = 0, fixedSpread: Double? = nil) -> [BTTrade] {
        let bars = market.bars(x.tf)
        guard bars.count > 50 else { return [] }
        let d1 = x.usesD1 ? StructEngine.dailyNY(market.m5, barSec: 300, minCount: 60) : nil
        // spread at the open of each candle = spread of the first M5 bar at or after its open
        var sp = [Double](repeating: 0.30, count: bars.count)
        var j = 0
        for (i, b) in bars.enumerated() {
            let t = b.time.timeIntervalSince1970
            while j < market.m5.count - 1 && market.m5[j].time.timeIntervalSince1970 < t { j += 1 }
            if j < market.spread.count { sp[i] = market.spread[j] }
        }
        if let f = fixedSpread { sp = [Double](repeating: f, count: bars.count) }
        let costs = SSCosts(spread: { i in i < sp.count ? sp[i] : 0.30 }, slip: slip)
        let run = StructEngine.run(x, bars: bars, d1: d1, costs: costs, safetyStop: true, variant: variant)
        return StructEngine.closedAtEnd(run, bars: bars, costs: costs).compactMap { t in
            guard let xt = t.exitTime, let px = t.exit else { return nil }
            var bt = BTTrade(side: t.side, entryTime: t.entryTime, entry: t.entry, exitTime: xt, exit: px, reason: t.reason)
            bt.sl = t.sl ?? 0; bt.tp = t.tp ?? 0          // 3.2.41 audit
            return bt
        }
    }

    /// Stats for every lookback from one replay over the longest lookback (shorter lookbacks = the trades entered in that window).
    static func stats(_ trades: [BTTrade], endTime: TimeInterval, lookbacks: [Int] = BTConfig.lookbacks) -> [Int: BTStats] {
        var out: [Int: BTStats] = [:]
        for L in lookbacks {
            var st = BTStats()
            let from = endTime - Double(L) * 86400
            for t in trades where t.entryTime >= from { st.add(t.pnl) }
            out[L] = st
        }
        return out
    }

    /// First M5 index with time >= t.
    static func index(_ m: BTMarket, atOrAfter t: TimeInterval) -> Int {
        var lo = 0, hi = m.m5.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if m.m5[mid].time.timeIntervalSince1970 < t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Runs every app method on every timeframe for the last `maxDays` (plus 3 days of warm-up for locks / cooldowns).
    /// Jobs run in parallel; the Pro methods of one timeframe share one pass.
    static func runAll(market: BTMarket, settings: BTSettings, methods: [BTMethod] = BTMethod.allCases, maxDays: Int = 365,
                       progress: ((Double) -> Void)? = nil) -> [BTRow] {
        guard let last = market.m5.last else { return [] }
        let endT = last.time.timeIntervalSince1970 + 300
        let from = index(market, atOrAfter: endT - Double(maxDays + 3) * 86400)
        var groups: [(tf: Int, methods: [BTMethod])] = []
        for tf in BTConfig.timeframes {
            let pro = methods.filter { $0.pro != nil && $0.supports(tf) }
            if !pro.isEmpty { groups.append((tf, pro)) }
            // 3.2.40: a morning setup runs on each of its timeframes (the signal bars; M5 candles are always used for the entry / stop)
            for m in methods where m.pro == nil && !m.runsInEA && m.supports(tf) && (m.watch == nil || WatchConfig.timeframes.contains(tf)) { groups.append((tf, [m])) }
        }
        // heaviest first
        groups.sort { ($0.methods.count * 1000 / $0.tf) > ($1.methods.count * 1000 / $1.tf) }
        var results = [[BTRow]](repeating: [], count: groups.count)
        let lock = NSLock()
        var done = 0
        DispatchQueue.concurrentPerform(iterations: groups.count) { k in
            let g = groups[k]
            let trades: [BTMethod: [BTTrade]]
            if g.methods.count == 1, let x = g.methods[0].structStrategy {
                trades = [g.methods[0]: structTrades(x, market: market, variant: settings.variant(g.methods[0]))]
            } else if g.methods.count == 1, let gr = g.methods[0].goldR {
                trades = [g.methods[0]: GoldR.backtestTrades(gr, market: market, pct: settings.consensusPct, variant: settings.variant(g.methods[0]))]
            } else if g.methods.count == 1, let w = g.methods[0].watch {
                trades = [g.methods[0]: WatchOnly.backtestTrades(w, tf: g.tf, market: market)]
            } else {
                trades = replayMany(g.methods, tf: g.tf, market: market, settings: settings, from: from, to: market.m5.count)
            }
            var rows: [BTRow] = []
            for m in g.methods {
                let kept = TradeHours.filter(trades[m] ?? [], tag: m.tag)     // 4.4.0: only the trades its trading hours would have taken
                var row = BTRow(method: m.rawValue, tf: g.tf, byLookback: stats(kept, endTime: endT))
                row.medianSL = BacktestEngine.medianSL(kept)
                if (m == .breakout && !BreakoutDonchian.allowedTimeframes.contains(g.tf)) || (m == .smallTrend && !SmallTrend.allowedTimeframes.contains(g.tf)) {
                    row.note = "not a live timeframe"
                }
                rows.append(row)
            }
            lock.lock()
            results[k] = rows
            done += 1
            let f = Double(done) / Double(groups.count)
            lock.unlock()
            progress?(f)
        }
        let order = Dictionary(uniqueKeysWithValues: BTMethod.allCases.enumerated().map { ($1.rawValue, $0) })
        return results.flatMap { $0 }.sorted { (order[$0.method] ?? 0, $0.tf) < (order[$1.method] ?? 0, $1.tf) }
    }
}

/// 4.4.0: trading hours per method (order tag), in Dubai time (UTC+4 all year). Saved per tag; "All day" = no limit.
/// The app refuses its own orders outside the hours, the EA (bridge v3.53) refuses every order of that tag outside them, keeps the
/// Level Scalper's pending orders away, and with "close at end" closes that tag's trades once the window is over.
/// The in-app backtest keeps only the trades that opened inside the hours (TradeHours.filter), so the gate judges the hours you trade.
enum TradeHours {
    static let morningStart = 240, morningEnd = 660          // 04:00-11:00 Dubai
    static func modeKey(_ tag: String) -> String { "hours_mode_" + tag }     // 0 all day, 1 04:00-11:00, 2 custom
    static func startKey(_ tag: String) -> String { "hours_start_" + tag }   // minutes after midnight, Dubai
    static func endKey(_ tag: String) -> String { "hours_end_" + tag }
    static func closeKey(_ tag: String) -> String { "hours_close_" + tag }
    /// Asia Sweep (tag 2) is built for 04:00-11:00 with the close at 11:00, so that is its default; every other method: all day.
    static func defaultMode(_ tag: String) -> Int { tag == "2" ? 1 : 0 }
    static func mode(_ tag: String) -> Int {
        let d = UserDefaults.standard
        guard !tag.isEmpty, tag != "?" else { return 0 }
        return d.object(forKey: modeKey(tag)) == nil ? defaultMode(tag) : min(max(d.integer(forKey: modeKey(tag)), 0), 2)
    }
    static func closeAtEnd(_ tag: String) -> Bool {
        let d = UserDefaults.standard
        return d.object(forKey: closeKey(tag)) == nil ? (tag == "2") : d.bool(forKey: closeKey(tag))
    }
    static func customStart(_ tag: String) -> Int {
        let d = UserDefaults.standard
        return d.object(forKey: startKey(tag)) == nil ? morningStart : min(max(d.integer(forKey: startKey(tag)), 0), 1410)
    }
    static func customEnd(_ tag: String) -> Int {
        let d = UserDefaults.standard
        return d.object(forKey: endKey(tag)) == nil ? morningEnd : min(max(d.integer(forKey: endKey(tag)), 0), 1410)
    }
    /// nil = all day.
    static func window(_ tag: String) -> (start: Int, end: Int, close: Bool)? {
        switch mode(tag) {
        case 1: return (morningStart, morningEnd, closeAtEnd(tag))
        case 2:
            let s = customStart(tag), e = customEnd(tag)
            return s == e ? nil : (s, e, closeAtEnd(tag))
        default: return nil
        }
    }
    static func dubaiMinutes(_ t: TimeInterval) -> Int {
        let x = (t + 4 * 3600).truncatingRemainder(dividingBy: 86400)
        return Int((x < 0 ? x + 86400 : x) / 60)
    }
    static func inWindow(_ m: Int, start s: Int, end e: Int) -> Bool {
        if s == e { return true }
        return s < e ? (m >= s && m < e) : (m >= s || m < e)
    }
    static func allowed(_ tag: String, at t: TimeInterval) -> Bool {
        guard let w = window(tag) else { return true }
        return inWindow(dubaiMinutes(t), start: w.start, end: w.end)
    }
    static func filter(_ trades: [BTTrade], tag: String) -> [BTTrade] {
        guard window(tag) != nil else { return trades }
        return trades.filter { allowed(tag, at: $0.entryTime) }
    }
    static func fmt(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
    static func label(_ tag: String) -> String {
        guard let w = window(tag) else { return "All day" }
        return fmt(w.start) + "-" + fmt(w.end) + (w.close ? " (close at end)" : "")
    }
    /// AI_CONFIG "tradeHours": "<tag>:<start>-<end>:<close>|..." for the tags that are not all day.
    static func payload(_ tags: [String]) -> String {
        var seen = Set<String>(), parts: [String] = []
        for t in tags where seen.insert(t).inserted {
            if let w = window(t) { parts.append("\(t):\(w.start)-\(w.end):\(w.close ? 1 : 0)") }
        }
        return parts.joined(separator: "|")
    }
}
