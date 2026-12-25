import Foundation

// MARK: - Analyze tab (app 3.2.29): VIEW ONLY. Manual trading helper.
// Runs every strategy of the app on closed gold candles of 5M / 15M / 30M / 1H / 4H and returns LONG / SHORT / WAIT,
// a reason and entry / SL / TP for drawing TradingView-style position boxes.
// This file is pure: no network, no UI, no alerts, no ntfy, no orders. Nothing here can place, send or queue a trade.
//
// Where the rules come from:
//   App logic, reused or mirrored line by line (same helpers, same thresholds):
//     Normal (evaluateNormalSignals), Layers (= the Normal signal, N layers), Bounce (evaluateBounceSignals),
//     Scalping (evaluateScalpSignals), Sniper (SniperRules.evaluate), Small Trend (SmallTrend.evaluate),
//     Breakout (BreakoutDonchian.signal), Pro x7 (ProDetectors.evaluate), Level Bounce levels (LevelBounce.levels).
//   Ported from the MT5 bridge EA (MQL5) to Swift, display only:
//     AI watcher rules (AiEvaluateClosed: AiPreferredSetupKind B/Q/N/K, AiLiquiditySweepReversal, AiVoteAction,
//       AIRequireTrendAgree, AiTrendAllows, AiStrongImpulseAgainst, ATR SL/TP clamps per timeframe),
//     Level Bounce entry rules (LbBarSide, LbDecide without its cooldown / same-level memory).
// Stateful parts (cooldowns, "already fired" keys, open-position caps, Auto Trade) are not applied: this is a chart view.

enum AnalyzeStrategy: String, CaseIterable, Identifiable {
    case normal, layers, scalp, bounce, sniper, smallTrend, levelBounce, breakout, aiWatcher
    case silverBullet, unicorn, turtleSoup, amd, wyckoff, qm, smc
    case rsiCross, volumeSpike, momentum, simpleBreakout, emaTrend, ema9     // 3.2.34: six simple strategies (I V M D T C)
    case trendMove, hlLh, insideBar, engulfing, orderBlock, stretch, srBounce, trendEMA, rsiFade, pullScalp, momThrust   // 4.0.0 Backtest Picks (6 7 8 9 O Z Y 0 U)
    case asiaSweep                                                            // 4.4.0 Asia Sweep (tag 2)
    case flagBreakout                                                         // 4.9.0 Bull / bear flag breakout (Analyze + Analyze Trade only, tag FL)
    case donchian96                                                           // 4.9.0 Donchian 96 breakout (Analyze + Analyze Trade only, tag DN)
    case amdFvg                                                               // 4.12.0 AMD + iFVG (same rules as the EA's tag F, bridge v3.57)
    case breakRetest, trend4hEma, londonORB, nyORB, fvgCE, triangleBO         // 4.14.0 the six backtest-report winners (Analyze + Analyze Trade only)
    case nyFalse, fixFalse                                                    // 4.21.0 false breaks at New York / gold fix time (Analyze + Analyze Trade only)
    case ssD1H1, ssM30, ssD1M15, ssPSAR, ssST                                 // 3.2.38: structure / trend strategies (tags 1-5)
    case goldRSniper, goldRBreakout                                           // 3.2.39: the EA's Gold strategy R (tag R), app-side port
    case watchFade, watchTokyo, watchStretch                                  // 3.2.40: WATCH-ONLY setups (tags W1 W2 W3): shown here, never traded
    // 3.2.39: only the kept strategies are analyzed / listed (removed cases stay for old saved data).
    static var allCases: [AnalyzeStrategy] {
        [.scalp, .smallTrend, .breakout, .aiWatcher, .volumeSpike, .momentum, .simpleBreakout, .ema9,
         .trendMove, .donchian96, .flagBreakout, .amdFvg, .breakRetest, .trend4hEma, .londonORB, .nyORB, .nyFalse, .fixFalse, .fvgCE, .triangleBO, .hlLh, .asiaSweep, .insideBar, .engulfing, .orderBlock, .stretch, .srBounce, .trendEMA, .rsiFade, .pullScalp, .momThrust,
         .ssD1H1, .ssD1M15, .ssPSAR, .ssST, .goldRSniper, .goldRBreakout, .watchFade, .watchTokyo, .watchStretch]
    }

    var goldR: GoldRMode? { btMethod.goldR }
    /// 3.2.40: short name for the setup selector chips ("Fade 3h" style).
    var chipName: String { watch?.name ?? title }

    /// 3.2.40: the watch-only setup behind this strategy (nil for every trading strategy).
    /// Analyze-only methods with no in-app backtest: no backtest gate, signal on the trigger candle.
    var noBacktestGate: Bool { [.donchian96, .flagBreakout, .amdFvg, .breakRetest, .trend4hEma, .londonORB, .nyORB, .fvgCE, .triangleBO, .nyFalse, .fixFalse].contains(self) }
    /// 4.21.0: only on its tested timeframe, never in the Against tab, no Wide SL / TP.
    var falseBreak: Bool { self == .nyFalse || self == .fixFalse }
    /// Order tag for Analyze Trade orders of the Analyze-only methods (nil = the backtest method's tag).
    var analyzeTag: String? {
        switch self {
        case .donchian96: return "DN"
        case .flagBreakout: return "FL"
        case .amdFvg: return "F"
        case .breakRetest: return "BR"
        case .trend4hEma: return "TE"
        case .londonORB: return "LO"
        case .nyORB: return "NO"
        case .nyFalse: return "NF"
        case .fixFalse: return "GF"
        case .fvgCE: return "CE"
        case .triangleBO: return "TR"
        default: return nil
        }
    }

    var watch: WatchSetup? {
        switch self {
        case .watchFade: return .fade
        case .watchTokyo: return .tokyo
        case .watchStretch: return .stretch
        default: return nil
        }
    }

    var structStrategy: StructStrategy? { btMethod.structStrategy }

    var id: String { rawValue }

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

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .layers: return "Layers"
        case .scalp: return "Scalping"
        case .bounce: return "Bounce"
        case .sniper: return "Sniper"
        case .smallTrend: return "Small Trend"
        case .levelBounce: return "Level Bounce"
        case .breakout: return "Breakout"
        case .aiWatcher: return UserDefaults.standard.bool(forKey: "ai_gemini_confirm") ? "EA Watcher + Gemini" : "EA Watcher 24/7"   // 3.2.32 display name
        case .silverBullet: return "Silver Bullet"
        case .unicorn: return "Unicorn"
        case .turtleSoup: return "Turtle Soup"
        case .amd: return "AMD"
        case .wyckoff: return "Wyckoff"
        case .qm: return "QM"
        case .smc: return "SMC"
        case .rsiCross, .volumeSpike, .momentum, .simpleBreakout, .emaTrend, .ema9, .trendMove, .hlLh, .insideBar, .engulfing, .orderBlock, .stretch, .srBounce, .trendEMA, .rsiFade, .pullScalp, .momThrust, .asiaSweep: return newStrategy?.title ?? rawValue
        case .ssD1H1, .ssM30, .ssD1M15, .ssPSAR, .ssST: return structStrategy?.title ?? rawValue
        case .goldRSniper: return "Gold R · Sniper 4H"
        case .goldRBreakout: return "Gold R · Breakout 1H"
        case .donchian96: return "Donchian 96 Breakout"
        case .flagBreakout: return "Flag Breakout (bull / bear flag)"
        case .amdFvg: return "AMD + iFVG"
        case .breakRetest: return "Break & Retest (swing level)"
        case .trend4hEma: return "4H Trend + EMA 9/21 Cross"
        case .londonORB: return "London Open Range Breakout"
        case .nyORB: return "NY Opening Range Breakout"
        case .nyFalse: return "NY False Break"
        case .fixFalse: return "Gold Fix False Break"
        case .fvgCE: return "FVG 50% (CE) + 4H Trend"
        case .triangleBO: return "Triangle / Pennant Breakout"
        case .watchFade, .watchTokyo, .watchStretch: return watch?.title ?? rawValue
        }
    }

    /// Where the rule set lives in the real app.
    var source: String {
        switch self {
        case .aiWatcher, .levelBounce, .goldRSniper, .goldRBreakout: return "EA rules (ported)"
        case .watchFade, .watchTokyo, .watchStretch: return "MORNING SETUP · watch only unless Allow trades"
        default: return "App rules"
        }
    }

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

    /// Timeframes the strategy is built / tested for (shown with a star).
    var nativeTFs: [Int] {
        switch self {
        case .normal, .layers, .bounce: return [5, 15, 30]
        case .scalp: return [5]
        case .sniper: return [5]
        case .smallTrend: return SmallTrend.allowedTimeframes
        case .levelBounce: return [5, 15]
        case .breakout: return BreakoutDonchian.allowedTimeframes
        case .aiWatcher: return [5, 15, 30, 60, 240]
        case .wyckoff, .qm: return [15]
        case .rsiCross, .volumeSpike, .momentum, .simpleBreakout, .emaTrend, .ema9, .trendMove, .hlLh, .insideBar, .engulfing, .orderBlock, .stretch, .srBounce, .trendEMA, .rsiFade, .pullScalp, .momThrust, .asiaSweep:
            if let n = newStrategy {   // the timeframe you picked on its card (default from the backtest)
                let v = UserDefaults.standard.integer(forKey: n.tfKey)
                return [NewStrategies.timeframes.contains(v) ? v : n.defaults.defaultTF]
            }
            return [60]
        case .ssD1H1, .ssM30, .ssD1M15, .ssPSAR, .ssST: return [structStrategy?.tf ?? 60]
        case .goldRSniper: return [240]
        case .goldRBreakout: return [60]
        case .donchian96: return [60]
        case .flagBreakout: return [30]
        case .amdFvg: return [15]
        case .breakRetest, .trend4hEma: return [60]
        case .londonORB, .nyORB, .fvgCE, .triangleBO, .fixFalse: return [15]
        case .nyFalse: return [30]
        case .watchFade, .watchTokyo, .watchStretch: return AnalyzeTF.all     // same signals on every timeframe
        default: return [5]
        }
    }

    /// The backtest method this strategy is gated / replayed as (Layers trade the Normal signal).
    var btMethod: BTMethod {
        switch self {
        case .normal, .layers: return .normal
        case .scalp: return .scalp
        case .bounce: return .bounce
        case .sniper: return .sniper
        case .smallTrend: return .smallTrend
        case .levelBounce: return .levelBounce
        case .breakout: return .breakout
        case .aiWatcher: return .aiWatcher
        case .ssD1H1: return .ssD1H1
        case .ssM30: return .ssM30
        case .ssD1M15: return .ssD1M15
        case .ssPSAR: return .ssPSAR
        case .ssST: return .ssST
        case .goldRSniper: return .goldRSniper
        case .goldRBreakout: return .goldRBreakout
        case .watchFade: return .watchFade
        case .watchTokyo: return .watchTokyo
        case .watchStretch: return .watchStretch
        default:
            if let p = pro, let m = BTMethod.pro(p) { return m }
            if let n = newStrategy { return BTMethod.of(n) }
            return .normal
        }
    }

    /// Sniper and the Pro patterns read a fixed candle stack (M5 + M15 + H1 [+ H4]); they only run in their own column.
    var fixedStack: Bool { self == .sniper || pro != nil }

    func runs(on tf: Int) -> Bool { (fixedStack || structStrategy != nil || goldR != nil || falseBreak) ? nativeTFs.contains(tf) : true }

    /// 4.17.0: Wide SL / TP covers the methods it was tested on (not AMD + iFVG, Gold R, structure / trend, morning setups).
    var canWide: Bool { watch == nil && structStrategy == nil && goldR == nil && !fixedStack && self != .amdFvg && !falseBreak }

    /// Candle series the history scan steps along.
    func scanTF(_ tf: Int) -> Int { fixedStack ? 5 : tf }
}

enum AnalyzeTF {
    static let all = [5, 15, 30, 60, 240]
    static func label(_ tf: Int) -> String { tf == 60 ? "1H" : (tf == 240 ? "4H" : "\(tf)M") }
}

/// Snapshot of the user's own strategy settings (read once on the main thread, then used off it).
struct AnalyzeSettings {
    var rules: [String: Bool] = [:]
    var scalpTrend15 = true
    var scalpTrend5 = true
    var consensusPct = 65
    var normalPullbackOnly = true
    var normalSessionOnly = true
    var tpMode = "TP1"
    var bounceTP1 = 5.0
    var bounceTP2 = 6.0
    var scalpMinVotes = 6
    var scalpSmallMode = false
    var scalpSmallSL = 4.0
    var scalpSmallTP = 3.0
    var scalpSessionOnly = true
    var sniperStrictV3 = true
    var sniperSessionOnly = true
    var proRR = 2.0
    var smallTrendTrend = true
    var breakoutMaxStop = 0.0
    var lbExitMode = 0
    var lbSL = 4.0
    var lbTP = 4.0
    var lbTrend = true
    var aiSetups: Set<String> = ["N", "B", "Q", "K"]
    var aiVotePct = 70
    var layersCount = 1
    var wide = false                      // 4.17.0: Wide SL / TP (Analyze Trade card)
    // 3.2.34: the backtest gate as the live strategies apply it (stored results + per-strategy switch (default ON) + lookback)
    var btResults: BTResults? = nil
    var btGateOff: Set<String> = []                 // BTMethod raw values whose "Only trade when backtest is green" switch the user turned OFF
    var btLookback: [String: Int] = [:]
    // 3.2.38: structure / trend strategies: long merged XM series (stored XM M5 history + ABARS), built by the engine
    var structInputs: [String: SSInput] = [:]
    var goldRH1: [GoldCandle]? = nil      // 3.2.39: long closed XM H1 series (stored XM history + ABARS) for Gold strategy R
    var watchOff: Set<String> = []        // 3.2.40: WatchSetup raw values whose Pro-tab display switch is OFF
    var watchTF: [String: Int] = [:]      // 3.2.40: chosen signal timeframe per morning setup (5 / 15 / 30 / 60)
    var tradeOff: [String: String] = [:]  // 3.2.40: AnalyzeStrategy raw value -> why it is not trading now ("Auto Trade OFF", "trade switch OFF", "Power OFF"); still drawn
    var watchTrade: Set<String> = []      // 3.2.40: morning setups whose "Allow trades" switch is ON
    var structNote = "Waiting for XM MT5 candles and the stored XM history (D1 trend / EMA200 need months of candles)"
    func on(_ id: String) -> Bool { rules[id] ?? true }
}

/// Closed candles per timeframe (minutes -> oldest first).
struct AnalyzeMarket {
    var bars: [Int: [GoldCandle]]
    /// 3.2.35: timeframes whose candles are real XM MT5 bars (ABARS). With `enforceMT5` a strategy only makes setups from those:
    /// futures / fallback candles are on a different price level than the XM chart, so they never produce a setup (fail closed).
    var mt5: Set<Int> = []
    var enforceMT5 = false
    /// 3.2.36: timeframes whose XM series has an unfilled hole in the recent bars (text "06:35-08:40 Dubai"); no setup is made from them.
    var gap: [Int: String] = [:]
    func series(_ tf: Int) -> [GoldCandle] { bars[tf] ?? [] }
    /// Only the bars that had closed at `t` (unix seconds).
    func asOf(_ t: TimeInterval) -> AnalyzeMarket {
        var out: [Int: [GoldCandle]] = [:]
        for (tf, s) in bars {
            let sec = Double(tf * 60)
            var hi = s.count
            while hi > 0 && s[hi - 1].time.timeIntervalSince1970 + sec > t + 0.5 { hi -= 1 }
            out[tf] = Array(s[0..<hi])
        }
        return AnalyzeMarket(bars: out, mt5: mt5, enforceMT5: enforceMT5, gap: gap)
    }
}

struct AnalyzeCall {
    var side: Int = 0            // +1 LONG, -1 SHORT, 0 WAIT
    var entry: Double = 0
    var sl: Double = 0
    var tp: Double = 0
    var reason: String
    var confidence: Int? = nil
    var setupSide: Int = 0       // WAIT with a planned bias (Normal / Bounce / Scalping setup levels)
    init(reason: String) { self.reason = reason }
    static func wait(_ r: String) -> AnalyzeCall { AnalyzeCall(reason: r) }
    static func signal(_ side: Int, entry: Double, sl: Double, tp: Double, reason: String, confidence: Int? = nil) -> AnalyzeCall {
        var c = AnalyzeCall(reason: reason)
        c.side = side; c.entry = entry; c.sl = sl; c.tp = tp; c.confidence = confidence
        return c
    }
}

struct AnalyzeResult: Identifiable {
    let strategy: AnalyzeStrategy
    let tf: Int
    var id: String { "\(strategy.rawValue)|\(tf)" }
    var state: Int = 0           // +1 LONG, -1 SHORT, 0 WAIT
    var entry: Double = 0
    var sl: Double = 0
    var tp: Double = 0
    var reason: String = ""
    var confidence: Int? = nil
    var signalTime: Date? = nil  // OPEN time of the signal bar (scan timeframe)
    var signalTF: Int = 5
    var barsAgo: Int? = nil
    var setupSide: Int = 0
    var lockStatus: String? = nil   // 3.2.34: the last confirmed signal ended: "TP hit" / "SL hit" / "expired" (text only, no box)
    var confirmed: String? = nil    // "Confirmed 01:35 Dubai" (close time of the confirmation candle)
    var watching: String? = nil     // "Watching · SHORT close below the 40-candle low 3762.15": rule fired, waiting for the next close
    var held: String? = nil         // "Held back · backtest red (...)" / stale: confirmed, but the backtest gate says no
    var conflict: String? = nil     // "Conflict · no trade: ..." opposite confirmed signals on this timeframe
    var statsLine: String? = nil    // the strategy's backtest line shown on a passed signal
    var lastResult: String? = nil   // 3.2.36: "Last: SL hit −$14.00 at 05:50": the previous confirmed setup ended (no box, no card)
    var lastResultAt: TimeInterval = 0
    var watchOnly = false           // 3.2.40: morning setup (watch only unless its Allow trades switch is ON)
    var tradesAllowed = false       // 3.2.40: the setup's Allow trades switch is ON
    var notTrading: String? = nil   // 3.2.40: the method's trading is off (switch / Auto Trade / Power): the setup is drawn as WATCH ONLY
    var wide = false                // 4.17.0: the setup uses Wide SL / TP
    var slSkip: String? = nil       // 3.2.41: "SKIPPED: SL $X > max $Y" (global Max SL cap): shown, never ordered
    /// 3.2.40: how the setup is marked on the chart and in the list.
    var modeText: String {
        if held != nil { return "NOT TRADING · backtest" }
        if let n = notTrading { return "WATCH ONLY · " + n }
        if watchOnly && !tradesAllowed { return "WATCH ONLY · Allow trades OFF" }
        return "TRADING"
    }
    var isWatchLike: Bool { modeText != "TRADING" }
    var watchStatus: String? = nil  // 3.2.40: Watching / Active / TP hit / SL hit / Time exit (/ Off)
    var locked: Double? = nil       // 4.20.0: the lock moved the SL to entry + this share of the way to TP
    var lockable = false            // 4.20.0: this setup is followed with the lock (drawn on the chart)
    var refTP = false               // 3.2.40: the TP line is a reference only (Morning Fade exits by time)
    var heldSide: Int = 0           // 3.2.36: side of a confirmed setup that is "Blocked by backtest" (no box, grey card only)
    var runs: Bool = true
    var native: Bool { strategy.nativeTFs.contains(tf) }
    var hasBox: Bool { (state != 0 || setupSide != 0) && entry > 0 && sl > 0 && tp > 0 }
    /// Text drawn on the box and used in the summary: "SELL · Confirmed 01:35 Dubai" (+ " · TP hit" once it ended).
    var boxLabel: String {
        let sd = ((state != 0 ? state : setupSide) > 0 ? "BUY" : "SELL") + (wide ? " WIDE" : "")      // 4.17.0
        if held != nil, let c = confirmed { return "NOT TRADING · \(sd) · \(c)" }       // 3.2.40: backtest red / stale: drawn, but no order
        if notTrading != nil, !(watchOnly && !tradesAllowed), let c = confirmed { return "NOT TRADING · \(sd) · \(c)" }       // switch / Auto Trade / Power off: drawn, no order
        guard let c = confirmed else { return sd }
        if watchOnly { return "WATCH \(sd) · \(c)" + (refTP ? " · TP = reference" : "") }
        return "\(sd) · \(c)"
    }
    var stateText: String { state > 0 ? "LONG" : (state < 0 ? "SHORT" : "WAIT") }
    var rr: Double { let r = abs(entry - sl); return r > 0 ? abs(tp - entry) / r : 0 }

    /// 1-2 words for the summary grid.
    var shortReason: String {
        if !runs { return "n/a" }
        if watchOnly, let w = watchStatus { return w }
        if held != nil { return state != 0 ? "Not trading" : "Blocked" }        // 3.2.40: drawn but not traded
        if state != 0 { return (barsAgo ?? 0) == 0 ? "Now" : "\(barsAgo ?? 0) bars ago" }
        if conflict != nil { return "Conflict" }
        if held != nil { return "Blocked" }
        if watching != nil { return "Watching" }
        if let l = lockStatus { return l == "expired" ? "Expired" : l }
        let r = reason.lowercased()
        if r.contains("session") { return "Off-session" }
        if r.contains("pause") || r.contains("closed") { return "Paused" }
        if r.contains("needs") || r.contains("sync") { return "Syncing" }
        if r.contains("against") || r.contains("disagree") || r.contains("counter-trend") { return "Trend vs" }
        if r.contains("choppy") || r.contains("adx") || r.contains("chop") { return "Low ADX" }
        if r.contains("pullback") { return "Pullback" }
        if r.contains("extended") || r.contains("overbought") || r.contains("oversold") { return "Extended" }
        if r.contains("aligned") || r.contains("alignment") { return "No align" }
        if r.contains("wider") { return "Stop wide" }
        if r.contains("scanning") { return "Scanning" }
        return "No setup"
    }
}

enum AnalyzeCalc {
    typealias E = RealtimeGoldEngine

    // MARK: Run everything
    static func analyzeAll(_ market0: AnalyzeMarket, _ s: AnalyzeSettings, lookback: Int = 12, now: TimeInterval = Date().timeIntervalSince1970,
                           live: Double = 0) -> [String: AnalyzeResult] {
        // closed candles only: a candle that has not finished by now (a forming bar from any source) is never analysed
        let market = market0.asOf(now + 5)
        var out: [String: AnalyzeResult] = [:]
        for st in AnalyzeStrategy.allCases {
            for tf in AnalyzeTF.all {
                let r = analyze(st, tf: tf, market: market, settings: s, lookback: lookback, now: now, live: live)
                out[r.id] = r
            }
        }
        // conflict: confirmed + backtest-passed signals on one timeframe pointing in opposite directions = no trade, no boxes
        for tf in AnalyzeTF.all {
            let live = out.values.filter { $0.tf == tf && $0.runs && $0.state != 0 && !$0.watchOnly && $0.held == nil }   // 3.2.40: watch-only / not-trading setups never conflict
            let longs = live.filter { $0.state > 0 }, shorts = live.filter { $0.state < 0 }
            guard !longs.isEmpty, !shorts.isEmpty else { continue }
            let names = { (a: [AnalyzeResult]) in a.map { $0.strategy.title }.sorted().joined(separator: ", ") }
            let text = "Conflict · no trade: LONG \(names(longs)) vs SHORT \(names(shorts))"
            for var r in live {
                r.conflict = text
                r.state = 0; r.entry = 0; r.sl = 0; r.tp = 0; r.setupSide = 0
                out[r.id] = r
            }
        }
        // 3.2.40: a method whose trading is off (switch, Auto Trade, Power) still shows every setup, marked WATCH ONLY
        for (k, r0) in out where r0.state != 0 {
            if let why = s.tradeOff[r0.strategy.rawValue] { var r = r0; r.notTrading = why; out[k] = r }
        }
        // 3.2.41: global Max SL cap. The setup stays visible; it is labelled "SKIPPED: SL $X > max $Y" (the order path blocks it).
        let cap = MaxSL.current()
        for (k, r0) in out where r0.state != 0 && !r0.wide && r0.sl > 0 && r0.entry > 0 && MaxSL.exceeds(entry: r0.entry, sl: r0.sl, cap: cap) {
            var r = r0
            r.slSkip = MaxSL.skipText(entry: r0.entry, sl: r0.sl, cap: cap)
            r.reason = r.slSkip! + " · " + r.reason
            out[k] = r
        }
        SetupLockStore.shared.save()
        return out
    }

    /// 3.2.34: WATCHING -> CONFIRMED -> backtest check -> signal. The strategy's own rule fires on a closed candle (WATCHING: a
    /// small chip, no box). The NEXT closed candle must confirm it (Confirmation.check: breakouts must hold beyond the broken level
    /// with the EMA50 trend agreeing, RSI / momentum / EMA crosses must still hold and a candle must follow through, everything
    /// else needs a follow-through close). Only then ONE signal is issued, from the confirmation candle ("Confirmed 01:40 Dubai"),
    /// and nothing new appears until it hits TP / SL or expires. A confirmed signal must also pass the strategy's backtest gate
    /// (green, fresh); otherwise it is shown as "Held back" with no box. The old version re-evaluated the last candles on every
    /// refresh, so a rule that stays true for many candles ("close below the 20-bar low") produced a new setup on every candle.
    static func analyze(_ st: AnalyzeStrategy, tf: Int, market: AnalyzeMarket, settings s: AnalyzeSettings, lookback: Int,
                        store: SetupLockStore = .shared, now: TimeInterval = Date().timeIntervalSince1970, live: Double = 0) -> AnalyzeResult {
        var res = AnalyzeResult(strategy: st, tf: tf)
        res.signalTF = st.scanTF(tf)
        guard st.runs(on: tf) else {
            res.runs = false
            res.reason = "Runs on \(st.nativeTFs.map { AnalyzeTF.label($0) }.joined(separator: "/")) only" + ((st.structStrategy != nil || st.goldR != nil) ? "" : " (fixed M5 + M15 + H1 stack)")
            return res
        }
        if let w = st.watch { return analyzeWatch(w, st: st, tf: tf, market: market, settings: s, now: now) }
        if let x = st.structStrategy { return analyzeStruct(x, st: st, tf: tf, settings: s, now: now, live: live) }
        if let g = st.goldR { return analyzeGoldR(g, st: st, tf: tf, market: market, settings: s, now: now) }
        let scanTF = st.scanTF(tf)
        if market.enforceMT5 {
            let need = st.newStrategy != nil ? [scanTF] : Array(Set([scanTF, 15, 60])).sorted()
            let miss = need.filter { !market.mt5.contains($0) }
            if !miss.isEmpty {
                res.reason = "Waiting for XM MT5 candles (" + miss.map { AnalyzeTF.label($0) }.joined(separator: ", ") + "). The fallback feed is not on the XM price level, so no setup is made from it."
                return res
            }
            // 3.2.36: a hole in the recent XM bars (app was in the background, a push was lost): the app re-requests them; no setup
            // is judged on a chart with missing candles (a stored setup keeps its memory and is resolved once the bars are back)
            if let g = need.first(where: { market.gap[$0] != nil }) {
                res.reason = "Waiting for missing XM MT5 candles on \(AnalyzeTF.label(g)) (\(market.gap[g] ?? "")): re-requested from the EA. No setup is made from a chart with a hole."
                return res
            }
        }
        let series = market.series(scanTF)
        var logFound: [AnalyzeLogEntry] = []
        guard !series.isEmpty else { res.reason = "Syncing \(AnalyzeTF.label(scanTF)) candles…"; return res }
        let sec = Double(scanTF * 60)
        let last = series.count - 1
        let nowCall = evaluate(st, tf: tf, market: market, settings: s)        // latest closed candle (also the WAIT reason)
        let key = res.id
        var mem = store.get(key)
        if !SourceGuard.consistent(mem, bars: series) { mem = ConfirmMemory() }     // made from other prices: drop it
        let prm = st.newStrategy?.liveParams        // 4.0.0: defaults + the version picked on the card
        var start = max(0, last - lookback)
        if mem.processed > 0, let k = series.firstIndex(where: { $0.time.timeIntervalSince1970 > mem.processed + 0.5 }) { start = k }
        else if mem.processed > 0 { start = last + 1 }                         // nothing new since the last refresh
        if start <= last {
            for idx in start...last {
                let prefix = Array(series[0...idx])
                var trig: PendingTrigger? = nil
                if let n = st.newStrategy, let p = prm {
                    let bars = Array(prefix.suffix(NewStrategies.windowBars))
                    if let sig = NewStrategies.evaluate(n, bars: bars, tf: tf, params: p, now: Date(timeIntervalSince1970: series[idx].time.timeIntervalSince1970 + sec)) {
                        trig = NewStrategies.pendingTrigger(n, sig, params: p)
                    }
                } else {
                    let c: AnalyzeCall = idx == last ? nowCall : evaluate(st, tf: tf, market: market.asOf(series[idx].time.timeIntervalSince1970 + sec), settings: s)
                    if c.side != 0, c.entry > 0, c.sl > 0, c.tp > 0 {
                        var t = PendingTrigger(side: c.side, barOpen: series[idx].time.timeIntervalSince1970, close: series[idx].close,
                                               riskDist: abs(c.entry - c.sl), tpDist: abs(c.tp - c.entry), kind: "follow", note: c.reason)
                        if st.noBacktestGate { t.kind = "instant" }            // 4.9.0: entry on the breakout candle (as tested)
                        if st == .fvgCE { t.kind = "limit"; t.close = c.entry }  // 4.14.0: limit at the middle of the gap (as tested)
                        if st == .breakout, idx >= 21 {                        // the broken Donchian level
                            let prev = series[(idx - 20)..<idx]
                            t.kind = "hold"
                            t.level = c.side > 0 ? prev.map(\.high).max()! : prev.map(\.low).min()!
                        }
                        trig = t
                    }
                }
                if s.wide && st.canWide { trig?.widen() }                  // 4.17.0
                let before = mem.setup
                _ = Confirmation.step(&mem, bars: prefix, barSec: sec, key: key, expirySec: s.wide && st.canWide ? max(st.btMethod.setupExpiry(tf: scanTF), WideSL.expiry(tf: scanTF)) : st.btMethod.setupExpiry(tf: scanTF),
                                      cooldownBars: prm?.cooldownBars ?? 0, newTrigger: trig)
                // 3.2.37: a setup replaced by a newer one is logged with the result it had on the candles up to here
                if let b = before, let a = mem.setup, a.signalOpen != b.signalOpen {
                    let rb = SetupLock.resolve(b, bars: prefix)
                    if let e = AnalyzeResultLog.entry(st: st, tf: tf, scanTF: scanTF, setup: rb, bars: prefix, now: now) { logFound.append(e) }
                }
            }
            mem.processed = series[last].time.timeIntervalSince1970
        }
        // 3.2.37: remember (for the results log) that an active confirmed setup was "Blocked by backtest" in Analyze
        if var ms = mem.setup, ms.active, ms.blocked != true {
            let m = st.btMethod
            if !st.noBacktestGate && (!AnalyzeCalc.backtestVerdict(m, tf: tf, settings: s, now: now).allowed || AnalyzeCalc.backtestRed(m, tf: tf, settings: s)) {
                ms.blocked = true
                mem.setup = ms
            }
        }
        store.set(key, mem)
        if let s0 = mem.setup {                                            // 3.2.37: the current setup, once it ended
            let rs0 = SetupLock.resolve(s0, bars: series)
            if let e = AnalyzeResultLog.entry(st: st, tf: tf, scanTF: scanTF, setup: rs0, bars: series, now: now) { logFound.append(e) }
        }
        AnalyzeResultLog.shared.add(logFound)
        return fill(res, nowCall, mem: mem, series: series, st: st, tf: tf, settings: s, now: now, live: live)
    }

    /// 3.2.38: structure / trend strategies. The same StructEngine.run the live engine and the backtest call, over the long XM series
    /// (mid prices, no spread). An open simulated position = the active setup (box); a signal on the last closed candle = "Now";
    /// closed positions of the last 3 days go to the results log (outcome SL / TP / Exit).
    static func analyzeStruct(_ x: StructStrategy, st: AnalyzeStrategy, tf: Int, settings s: AnalyzeSettings, now: TimeInterval, live: Double) -> AnalyzeResult {
        var res = AnalyzeResult(strategy: st, tf: tf)
        res.signalTF = tf
        guard let inp = s.structInputs[x.rawValue] else { res.reason = s.structNote; return res }
        let sec = Double(x.tf * 60)
        let bars = inp.bars.filter { $0.time.timeIntervalSince1970 + sec <= now + 5 }
        guard bars.count > 60, let lastBar = bars.last else { res.reason = s.structNote; return res }
        let r = StructEngine.run(x, bars: bars, d1: inp.d1, costs: SSCosts(spread: { _ in 0 }, slip: 0), safetyStop: true)
        let m = st.btMethod
        // results log: positions closed in the last 3 days (at most 3)
        var logs: [AnalyzeLogEntry] = []
        for t in r.trades.suffix(3) {
            guard let xt = t.exitTime, xt >= now - 3 * 86400, let px = t.exit else { continue }
            let outcome = t.reason == "SL" ? "SL" : (t.reason == "TP" ? "TP" : "Exit")
            logs.append(AnalyzeLogEntry(id: "\(st.rawValue)|\(tf)|\(Int(t.signalOpen))|\(t.side)", method: st.rawValue, title: st.title, tf: tf, scanTF: tf,
                                        side: t.side, entry: t.entry, sl: t.sl ?? 0, tp: t.tp ?? 0, signalOpen: t.signalOpen, outcome: outcome,
                                        pnl: ((Double(t.side) * (px - t.entry)) * 100).rounded() / 100, endedAt: xt))
        }
        AnalyzeResultLog.shared.add(logs)
        func why(_ open: TimeInterval) -> String {
            r.signals.first { abs(bars[$0.i].time.timeIntervalSince1970 - open) < 1 }?.reason ?? ""
        }
        var side = 0, entry = 0.0, sl = 0.0, tp = 0.0, sigOpen = 0.0, text = ""
        if let p = r.pendingEntry {                                       // signal on the last closed candle
            side = p.side; entry = p.ref; sl = p.sl ?? p.safetySL; sigOpen = lastBar.time.timeIntervalSince1970
            if case .fixedR(let k) = x.exitRule { tp = p.ref + Double(p.side) * k * abs(p.ref - sl) } else { tp = p.ref + Double(p.side) * 2 * abs(p.ref - sl) }
            text = p.reason
        } else if let o = r.open {
            side = o.side; entry = o.entry; sl = o.sl ?? 0; sigOpen = o.signalOpen
            tp = o.tp ?? (o.entry + Double(o.side) * 2 * abs(o.entry - sl))
            text = why(o.signalOpen)
            if r.pendingExit { text = "EXIT at the next open (\(r.pendingExitWhy)) · " + text }
        }
        let tpNote = x.dynamicExit ? " · TP: \(StructEngine.exitLabel(x)) (box top = 2R, for scale only)" : ""
        if side != 0, sl > 0 {
            res.confirmed = "Confirmed " + SetupLock.dubaiHM(sigOpen + sec) + " Dubai"
            res.signalTime = Date(timeIntervalSince1970: sigOpen)
            let k = max(0, Int(((lastBar.time.timeIntervalSince1970 - sigOpen) / sec).rounded()))
            res.barsAgo = k
            res.statsLine = backtestLine(m, tf: tf, settings: s)
            let v = backtestVerdict(m, tf: tf, settings: s, now: now)
            if !v.allowed || backtestRed(m, tf: tf, settings: s) {
                res.held = heldText(v.allowed ? "red" : v.reason)
                res.heldSide = side
                res.state = side; res.entry = entry; res.sl = sl; res.tp = tp      // 3.2.40: still drawn (entry / SL / TP), marked NOT TRADING
                res.reason = "\(res.held!) · \(res.confirmed!) · " + text
            } else {
                res.state = side; res.entry = entry; res.sl = sl; res.tp = tp
                res.reason = res.confirmed! + (k > 0 ? " · \(k) bar\(k == 1 ? "" : "s") ago, still open" : "") + tpNote + " · " + text
            }
            return res
        }
        if let t = r.trades.last, let xt = t.exitTime, let px = t.exit {
            let pnl = Double(t.side) * (px - t.entry)
            let label = t.reason == "SL" ? "SL hit" : (t.reason == "TP" ? "TP hit" : "Exit")
            res.lockStatus = label
            res.lastResult = "Last: \(label) " + (pnl < 0 ? "−$" : "+$") + String(format: "%.2f", abs(pnl)) + " at " + SetupLock.dubaiHM(xt)
            res.lastResultAt = xt
        }
        res.reason = "No \(x.title) signal on the last closed \(AnalyzeTF.label(tf)) candle (" + SetupLock.dubaiHM(lastBar.time.timeIntervalSince1970 + sec) + " Dubai)"
        return res
    }

    /// 3.2.40: the MORNING setups (Morning Fade 3h, Tokyo 30-min follow, Stretch fade from 00:00). The same WatchOnly.run the Backtest tab
    /// replays, over the closed XM M5 + H1 candles of the Analyze tab (spread 0, mid prices). The signal logic does not depend on the
    /// timeframe: every timeframe column shows the same setup, only the chart view differs. No confirmation step, no backtest gate, no
    /// orders: the result only draws entry / SL / TP and a status (Watching / Active / TP hit / SL hit / Time exit). Closed setups of the
    /// last 3 days go to the results log once (timeframe 5M).
    static func analyzeWatch(_ w: WatchSetup, st: AnalyzeStrategy, tf: Int, market: AnalyzeMarket, settings s: AnalyzeSettings, now: TimeInterval) -> AnalyzeResult {
        var res = AnalyzeResult(strategy: st, tf: tf)
        let wtf = s.watchTF[w.rawValue] ?? w.defaultTF
        res.signalTF = wtf
        res.watchOnly = true
        res.refTP = true
        res.tradesAllowed = s.watchTrade.contains(w.rawValue)
        let modeText = res.tradesAllowed ? "MORNING · trades ALLOWED" : "WATCH ONLY (no trade)"
        if s.watchOff.contains(w.rawValue) {
            res.watchStatus = "Off"
            res.reason = "WATCH ONLY · switched OFF in the Pro tab"
            return res
        }
        var h1: [GoldCandle]
        if let long = s.goldRH1, long.count >= 300 {
            h1 = long.filter { $0.time.timeIntervalSince1970 + 3600 <= now + 5 }
        } else {
            h1 = market.series(60).filter { $0.time.timeIntervalSince1970 + 3600 <= now + 5 }
        }
        let m5 = market.series(5).filter { $0.time.timeIntervalSince1970 + 300 <= now + 5 }
        if market.enforceMT5 {
            if !market.mt5.contains(5) {
                res.watchStatus = "Watching"
                res.reason = "WATCH ONLY · waiting for XM M5 candles from the bridge (no setup from other price data)"
                return res
            }
            if let gp = market.gap[5] {
                res.watchStatus = "Watching"
                res.reason = "WATCH ONLY · XM M5 candles have a gap (\(gp)) · no setup"
                return res
            }
        }
        guard m5.count > 40, h1.count > 20, let lastBar = m5.last else {
            res.watchStatus = "Watching"
            res.reason = "WATCH ONLY · needs more XM M5 / H1 candles (M5 \(m5.count), H1 \(h1.count))"
            return res
        }
        let r = WatchOnly.run(w, tf: wtf, m5: m5, h1: h1)
        if tf == 5 { MorningLog.record(r, now: now) }      // 3.2.40: the persisted morning watch log (every signal, 120 days)
        // results log: closed setups of the last 3 days, one entry per setup (5M column)
        var logs: [AnalyzeLogEntry] = []
        for t in r.trades.suffix(4) {
            guard let xt = t.exitTime, xt >= now - 3 * 86400, let px = t.exit else { continue }
            logs.append(AnalyzeLogEntry(id: "\(st.rawValue)|5|\(Int(t.signalOpen))|\(t.side)", method: st.rawValue, title: st.title, tf: 5, scanTF: 5,
                                        side: t.side, entry: t.entry, sl: t.sl, tp: t.tp, signalOpen: t.signalOpen, outcome: t.reason,
                                        pnl: ((Double(t.side) * (px - t.entry)) * 100).rounded() / 100, endedAt: xt))
        }
        AnalyzeResultLog.shared.add(logs)
        let endText = w.exitText + " Dubai"
        var side = 0, entry = 0.0, sl = 0.0, tp = 0.0, sigOpen = lastBar.time.timeIntervalSince1970, text = "", isPending = false
        if let p = r.pending {
            side = p.side; entry = p.ref; sl = p.sl; tp = p.tp; text = p.note; isPending = true; sigOpen = lastBar.time.timeIntervalSince1970 + 300
        } else if let o = r.open {
            side = o.side; entry = o.entry; sl = o.sl; tp = o.tp; text = o.note; sigOpen = o.entryTime
        }
        let tail = " · SL \(String(format: "%.2f", sl)) · time exit \(endText) · the TP line is a 2R reference, not an exit"
        if side != 0, sl > 0, tp > 0 {
            res.state = side; res.entry = entry; res.sl = sl; res.tp = tp
            res.watchStatus = "Active"
            res.signalTime = Date(timeIntervalSince1970: sigOpen)
            res.confirmed = (isPending ? "Signal now, entry at the next M5 open" : "Entry " + SetupLock.dubaiHM(sigOpen) + " Dubai") + " · exit by " + w.exitText
            res.reason = modeText + " · " + BTConfig.tfLabel(wtf) + " · " + text + tail
            return res
        }
        if let t = r.trades.last, let xt = t.exitTime, let px = t.exit {
            let pnl = Double(t.side) * (px - t.entry)
            let label = t.reason == "SL" ? "SL hit" : (t.reason == "TP" ? "TP hit" : "Time exit")
            res.lockStatus = label
            res.lastResult = "Last: \(label) " + (pnl < 0 ? "−$" : "+$") + String(format: "%.2f", abs(pnl)) + " at " + SetupLock.dubaiHM(xt)
            res.lastResultAt = xt
            // the status shows the ended setup for 6 hours (same Dubai day), then goes back to Watching
            if now - xt < 6 * 3600 || WatchOnly.dubaiDay(xt) == WatchOnly.dubaiDay(now) { res.watchStatus = label }
        }
        if res.watchStatus == nil { res.watchStatus = "Watching" }
        res.reason = modeText + " · " + r.watching + (res.lastResult.map { " · " + $0 } ?? "")
        return res
    }

    /// 3.2.39: Gold strategy R (sniper 4H / breakout 1H). Same rule set as the EA (GoldR.swift) on the XM candles of the Analyze
    /// tab; the setup box is the position the rules hold now (or the signal on the last closed candle), the log shows the SL / TP results.
    static func analyzeGoldR(_ g: GoldRMode, st: AnalyzeStrategy, tf: Int, market: AnalyzeMarket, settings s: AnalyzeSettings, now: TimeInterval) -> AnalyzeResult {
        var res = AnalyzeResult(strategy: st, tf: tf)
        res.signalTF = tf
        let sec = Double(g.tf * 60)
        var h1: [GoldCandle]
        var bars: [GoldCandle]
        if let long = s.goldRH1, long.count >= 300 {
            // stored XM history + the EA's H1 bars; H4 = server-aligned (New York + 7 h) buckets, as on the broker chart
            h1 = long.filter { $0.time.timeIntervalSince1970 + 3600 <= now + 5 }
            bars = g == .breakout ? h1 : GoldR.serverH4(h1).filter { $0.time.timeIntervalSince1970 + sec <= now + 5 }
        } else {
            if market.enforceMT5 {
                let need = g == .sniper ? [g.tf, 60] : [g.tf]
                if let miss = need.first(where: { !market.mt5.contains($0) }) {
                    res.reason = "Waiting for XM \(AnalyzeTF.label(miss)) candles from the bridge (no setup from other price data)"
                    return res
                }
                if let gp = market.gap[g.tf] { res.reason = "XM \(AnalyzeTF.label(g.tf)) candles have a gap (\(gp)) · no setup"; return res }
            }
            h1 = market.series(60).filter { $0.time.timeIntervalSince1970 + 3600 <= now + 5 }
            bars = market.series(g.tf).filter { $0.time.timeIntervalSince1970 + sec <= now + 5 }
        }
        guard bars.count >= g.minBars, let lastBar = bars.last else {
            res.reason = "Needs \(g.minBars) closed \(AnalyzeTF.label(g.tf)) candles (has \(bars.count))"
            return res
        }
        let r = GoldR.run(g, bars: bars, h1: h1, pct: s.consensusPct)
        let m = st.btMethod
        var logs: [AnalyzeLogEntry] = []
        for t in r.trades.suffix(3) {
            guard let xt = t.exitTime, xt >= now - 3 * 86400, let px = t.exit else { continue }
            logs.append(AnalyzeLogEntry(id: "\(st.rawValue)|\(tf)|\(Int(t.signalOpen))|\(t.side)", method: st.rawValue, title: st.title, tf: tf, scanTF: tf,
                                        side: t.side, entry: t.entry, sl: t.sl, tp: t.tp, signalOpen: t.signalOpen, outcome: t.reason,
                                        pnl: ((Double(t.side) * (px - t.entry)) * 100).rounded() / 100, endedAt: xt))
        }
        AnalyzeResultLog.shared.add(logs)
        var side = 0, entry = 0.0, sl = 0.0, tp = 0.0, sigOpen = 0.0, text = ""
        if let p = r.pending {
            side = p.side; entry = p.ref; sl = p.sl; tp = p.tp; sigOpen = lastBar.time.timeIntervalSince1970; text = p.reason
        } else if let o = r.open {
            side = o.side; entry = o.entry; sl = o.sl; tp = o.tp; sigOpen = o.signalOpen; text = o.reason
        }
        if side != 0, sl > 0, tp > 0 {
            res.confirmed = "Confirmed " + SetupLock.dubaiHM(sigOpen + sec) + " Dubai"
            res.signalTime = Date(timeIntervalSince1970: sigOpen)
            let k = max(0, Int(((lastBar.time.timeIntervalSince1970 - sigOpen) / sec).rounded()))
            res.barsAgo = k
            res.statsLine = backtestLine(m, tf: tf, settings: s)
            let v = backtestVerdict(m, tf: tf, settings: s, now: now)
            if !v.allowed || backtestRed(m, tf: tf, settings: s) {
                res.held = heldText(v.allowed ? "red" : v.reason)
                res.heldSide = side
                res.state = side; res.entry = entry; res.sl = sl; res.tp = tp      // 3.2.40: still drawn (entry / SL / TP), marked NOT TRADING
                res.reason = "\(res.held!) · \(res.confirmed!) · " + text
            } else {
                res.state = side; res.entry = entry; res.sl = sl; res.tp = tp
                res.reason = res.confirmed! + (k > 0 ? " · \(k) bar\(k == 1 ? "" : "s") ago, still open" : "") + " · " + text
            }
            return res
        }
        if let t = r.trades.last, let xt = t.exitTime, let px = t.exit {
            let pnl = Double(t.side) * (px - t.entry)
            let label = t.reason == "SL" ? "SL hit" : "TP hit"
            res.lockStatus = label
            res.lastResult = "Last: \(label) " + (pnl < 0 ? "−$" : "+$") + String(format: "%.2f", abs(pnl)) + " at " + SetupLock.dubaiHM(xt)
            res.lastResultAt = xt
        }
        res.reason = "No \(g.title) signal on the last closed \(AnalyzeTF.label(tf)) candle (" + SetupLock.dubaiHM(lastBar.time.timeIntervalSince1970 + sec) + " Dubai)"
            + (r.lastNote.isEmpty ? "" : " · " + r.lastNote)
        return res
    }

    private static func fill(_ r0: AnalyzeResult, _ nowCall: AnalyzeCall, mem: ConfirmMemory, series: [GoldCandle], st: AnalyzeStrategy, tf: Int,
                             settings s: AnalyzeSettings, now: TimeInterval, live: Double = 0) -> AnalyzeResult {
        var r = r0
        let lastOpen = series.last?.time.timeIntervalSince1970 ?? 0
        r.reason = nowCall.reason
        if let l = mem.setup {
            var rs = SetupLock.resolve(l, bars: series)
            // 3.2.36: the live XM price already went through SL / TP but that candle has not closed yet: the setup is over for display
            // (the stored memory is resolved by the closed candle as before, which also frees the slot for a new setup)
            if rs.active, live > 0, rs.limit != true {      // 4.16.0: limit setups are decided by closed candles only
                let kept = rs.locked ?? 0, stop = kept > 0 ? rs.entry + Double(rs.side) * kept * abs(rs.tp - rs.entry) : rs.sl      // 4.20.0: the moved SL
                let hitSL = rs.side > 0 ? live <= stop : live >= stop
                let hitTP = rs.side > 0 ? live >= rs.tp : live <= rs.tp
                if hitSL || hitTP {
                    rs.status = hitSL ? (kept > 0 ? "profit lock" : "SL hit") : "TP hit"; rs.endedAt = now
                    if let e = AnalyzeResultLog.entry(st: st, tf: tf, scanTF: st.scanTF(tf), setup: rs, bars: series, now: now) { AnalyzeResultLog.shared.add([e]) }   // 3.2.37
                }
            }
            r.confirmed = SetupLock.confirmedText(rs)
            r.wide = rs.wide == true
            r.locked = rs.locked; r.lockable = true
            r.signalTime = Date(timeIntervalSince1970: rs.signalOpen)
            if rs.active {
                let k = max(0, Int(((lastOpen - rs.signalOpen) / rs.barSec).rounded()))
                r.barsAgo = k
                let m = st.btMethod
                let v = backtestVerdict(m, tf: tf, settings: s, now: now)
                r.statsLine = st.noBacktestGate ? nil : backtestLine(m, tf: tf, settings: s)
                // 3.2.36: a red backtest (PF < 1.0, net <= 0 or < 10 trades) is "Blocked by backtest" in Analyze whatever the trade switch
                // says: Analyze is view-only and must not show a tradeable-looking card for a strategy that is losing
                if !st.noBacktestGate && (!v.allowed || backtestRed(m, tf: tf, settings: s)) {   // 4.9.0: Donchian 96 has no backtest gate
                    r.held = heldText(v.allowed ? "red" : v.reason)
                    r.heldSide = rs.side
                    r.state = rs.side; r.entry = rs.entry; r.sl = rs.sl; r.tp = rs.tp; r.confidence = rs.confidence      // 3.2.40: still drawn, marked NOT TRADING
                    r.reason = "\(r.held!) · \(r.confirmed!) · " + rs.reason
                } else {
                    r.state = rs.side; r.entry = rs.entry; r.sl = rs.sl; r.tp = rs.tp; r.confidence = rs.confidence
                    r.reason = r.confirmed! + (k > 0 ? " · \(k) bar\(k == 1 ? "" : "s") ago, SL/TP not reached yet" : "") + " · " + rs.reason
                }
                return r
            }
            r.lockStatus = rs.status
            r.lastResult = rs.closedLine
            r.lastResultAt = rs.endedAt ?? now
            r.reason = "Last signal \(rs.side > 0 ? "LONG" : "SHORT") (\(r.confirmed!)): \(rs.status) · " + nowCall.reason
        }
        if let p = mem.pending, p.barOpen == lastOpen {
            r.watching = "Watching · \(st.title) \(p.side > 0 ? "LONG" : "SHORT") · \(p.note.isEmpty ? "rule fired" : p.note)"
            r.reason = r.watching! + " · waits for the next \(AnalyzeTF.label(st.scanTF(tf))) close to confirm"
        }
        return r
    }

    // MARK: Backtest gate (Analyze side; the live strategies use backtestGateBlock with the same rule)
    static func backtestVerdict(_ m: BTMethod, tf: Int, settings s: AnalyzeSettings, now: TimeInterval) -> BacktestGate.Verdict {
        if s.btGateOff.contains(m.rawValue) { return BacktestGate.Verdict(allowed: true, reason: "Backtest gate switched off") }
        return BacktestGate.verdict(m, tfs: [tf], lookback: s.btLookback[m.rawValue] ?? BTConfig.defaultLookback, results: s.btResults, now: now)
    }
    static func backtestLine(_ m: BTMethod, tf: Int, settings s: AnalyzeSettings) -> String? {
        let L = s.btLookback[m.rawValue] ?? BTConfig.defaultLookback
        guard let st = s.btResults?.row(m, tf: tf)?.byLookback[L] else { return nil }
        let pf = st.pf.isInfinite ? "inf" : String(format: "%.2f", st.pf)
        return String(format: "Backtest %@ · %d trades · %.0f%% win · PF %@ · %@$%.0f", BTConfig.periodLabel(L), st.trades, st.winPct, pf, st.net < 0 ? "−" : "+", abs(st.net))
    }
    /// Red = the row for this timeframe / lookback exists and is not green (PF < 1.0, net <= 0 or fewer than 10 trades).
    static func backtestRed(_ m: BTMethod, tf: Int, settings s: AnalyzeSettings) -> Bool {
        let L = s.btLookback[m.rawValue] ?? BTConfig.defaultLookback
        guard let st = s.btResults?.row(m, tf: tf)?.byLookback[L] else { return false }
        return !st.isGreen
    }
    private static func heldText(_ reason: String) -> String {
        let r = reason.lowercased()
        if r.contains("old") || r.contains("ends") { return "Blocked by backtest · stale result" }
        if r.contains("no backtest") || r.contains("backtest for") { return "Blocked by backtest · no result yet" }
        return "Blocked by backtest · red"
    }

    static func evaluate(_ st: AnalyzeStrategy, tf: Int, market m: AnalyzeMarket, settings s: AnalyzeSettings) -> AnalyzeCall {
        switch st {
        case .normal: return normal(m.series(tf), tf: tf, m: m, s: s)
        case .layers:
            var c = normal(m.series(tf), tf: tf, m: m, s: s)
            c.reason = "Layers ×\(max(1, s.layersCount)) on the Normal signal · " + c.reason
            return c
        case .bounce: return bounce(m.series(tf), tf: tf, s: s)
        case .scalp: return scalp(m.series(tf), tf: tf, m: m, s: s)
        case .sniper: return sniper(m, s: s)
        case .smallTrend: return smallTrend(m.series(tf), tf: tf, m: m, s: s)
        case .breakout: return breakout(m.series(tf), tf: tf, s: s)
        case .levelBounce: return levelBounce(m.series(tf), tf: tf, m: m, s: s)
        case .aiWatcher: return aiWatcher(m.series(tf), tf: tf, m: m, s: s)
        case .donchian96: return donchian96(m.series(tf), tf: tf)
        case .flagBreakout: return flagBreakout(m.series(tf), tf: tf, h4: m.series(240))
        case .amdFvg: return amdFvg(m.series(tf), tf: tf, h1: m.series(60), m15: m.series(15))
        case .breakRetest: return Top6.breakRetest(m.series(tf), tf: tf)
        case .trend4hEma: return Top6.trend4hEma(m.series(tf), tf: tf, h4: m.series(240))
        case .londonORB: return Top6.londonORB(m.series(tf), tf: tf)
        case .nyORB: return Top6.nyORB(m.series(tf), tf: tf)
        case .nyFalse, .fixFalse:
            guard st.nativeTFs.contains(tf), let last = m.series(tf).last else { return .wait("Only on \(AnalyzeTF.label(st.nativeTFs[0]))") }
            let r = st == .fixFalse ? FalseBreak.goldFix(m.series(tf)) : FalseBreak.newYork(m.series(tf)) { TrendGuard.bias(m.series(240), now: last.time.timeIntervalSince1970 + Double(tf * 60)).side }
            return r.0.map { .signal($0.side, entry: $0.entry, sl: $0.sl, tp: $0.tp, reason: $0.text) } ?? .wait(r.1)
        case .fvgCE: return Top6.fvgCE(m.series(tf), tf: tf, h4: m.series(240))
        case .triangleBO: return Top6.triangle(m.series(tf), tf: tf)
        default:
            if let n = st.newStrategy { return newStrategy(n, m.series(tf), tf: tf) }
            guard let p = st.pro else { return .wait("No setup") }
            return pro(p, m: m, s: s)
        }
    }

    /// 4.9.0: Donchian 96 breakout. First close above the highest high (BUY) / below the lowest low (SELL) of the previous 96 candles,
    /// entry at that close, stop 1.5 ATR(14), target 2R. XM test 2026-12-17 (train Jul 2025-Jun 2026, test Jun-Nov 2026, spread incl):
    /// 1H test PF 1.47 (50 trades, +$376); 100% of 48 settings profitable on 1H. 15M / 30M lost (PF 0.93). Use 1H.
    static func donchian96(_ series: [GoldCandle], tf: Int) -> AnalyzeCall {
        let N = 96
        let bars = Array(series.suffix(400))
        let n = bars.count
        guard n >= N + 20, let last = bars.last else { return .wait("Needs more \(AnalyzeTF.label(tf)) candles (\(n) of \(N + 20))") }
        let hi = bars[(n - 1 - N)..<(n - 1)].map(\.high).max()!, lo = bars[(n - 1 - N)..<(n - 1)].map(\.low).min()!
        let phi = bars[(n - 2 - N)..<(n - 2)].map(\.high).max()!, plo = bars[(n - 2 - N)..<(n - 2)].map(\.low).min()!
        let pc = bars[n - 2].close
        let atr = GoldMath.atr(bars, period: 14)
        guard atr > 0 else { return .wait("ATR not ready") }
        let risk = 1.5 * atr
        if last.close > hi && pc <= phi {
            return .signal(1, entry: last.close, sl: last.close - risk, tp: last.close + 2 * risk,
                           reason: String(format: "[DN] close above the 96-candle high %.2f · stop 1.5 ATR $%.1f · 2R", hi, risk))
        }
        if last.close < lo && pc >= plo {
            return .signal(-1, entry: last.close, sl: last.close + risk, tp: last.close - 2 * risk,
                           reason: String(format: "[DN] close below the 96-candle low %.2f · stop 1.5 ATR $%.1f · 2R", lo, risk))
        }
        return .wait(String(format: "No break: 96-candle high %.2f / low %.2f (close %.2f)", hi, lo, last.close))
    }

    /// 4.9.0: Flag breakout (the owner's chart idea). Impulse: close moved >= 2 ATR over 10 candles; flag: the next 2 candles pull back
    /// less than half of it and their range is <= 60% of it; signal: a close beyond the flag with the EMA50 side. Stop beyond the flag + 0.1 ATR
    /// (0.5-4 ATR), target 3R. XM test 2026-12-17 (test Jun-Nov 2026, spread incl): 30M PF 1.45 (95 trades, +$540), 97% of 144 settings
    /// profitable on 30M; 5M PF 1.09 / 15M 1.05 / 1H 0.98 with this setting (5M and 15M lost on most other settings). Use 30M.
    /// 4.9.1: + 4H trend filter (last closed H4 candle vs its EMA50): BUY flags only above, SELL flags only below.
    /// XM test 2026-12-17: Flag 30M PF 1.33 -> 1.35 (older data) and 1.45 -> 1.84 (newest), biggest drop $294 -> $223.
    static func flagBreakout(_ series: [GoldCandle], tf: Int, h4: [GoldCandle]) -> AnalyzeCall {
        let k = 10, f = 2, minImp = 2.0
        let bars = Array(series.suffix(400))
        let n = bars.count
        guard n >= 80, let last = bars.last else { return .wait("Needs more \(AnalyzeTF.label(tf)) candles (\(n) of 80)") }
        let flag = bars[(n - 1 - f)..<(n - 1)]
        let fh = flag.map(\.high).max()!, fl = flag.map(\.low).min()!
        let cend = bars[n - 2 - f].close, cst = bars[n - 2 - f - k].close
        let aImp = GoldMath.atr(Array(bars[0...(n - 2 - f)]), period: 14)
        let atr = GoldMath.atr(bars, period: 14)
        guard aImp > 0, atr > 0 else { return .wait("ATR not ready") }
        let e50 = GoldMath.emaSeries(bars.map(\.close), period: 50)[n - 1]
        let h4b = Array(h4.suffix(300))
        guard h4b.count >= 60, let h4Last = h4b.last else { return .wait("Needs 60 closed 4H candles for the 4H trend filter (have \(h4b.count))") }
        let h4e = GoldMath.emaSeries(h4b.map(\.close), period: 50).last ?? h4Last.close
        let h4Side = h4Last.close > h4e ? 1 : (h4Last.close < h4e ? -1 : 0)
        let up = cend - cst, dn = cst - cend
        if up >= minImp * aImp && fl > cend - 0.5 * up && fh - fl <= 0.6 * up && last.close > fh && last.close > e50 && h4Side > 0 {
            let r = min(max(last.close - fl + 0.1 * atr, 0.5 * atr), 4 * atr)
            return .signal(1, entry: last.close, sl: last.close - r, tp: last.close + 3 * r,
                           reason: String(format: "[FL] bull flag: +$%.1f move, 2-candle pause above %.2f, close above %.2f · 4H trend up · stop $%.1f · 3R", up, fl, fh, r))
        }
        if dn >= minImp * aImp && fh < cend + 0.5 * dn && fh - fl <= 0.6 * dn && last.close < fl && last.close < e50 && h4Side < 0 {
            let r = min(max(fh - last.close + 0.1 * atr, 0.5 * atr), 4 * atr)
            return .signal(-1, entry: last.close, sl: last.close + r, tp: last.close - 3 * r,
                           reason: String(format: "[FL] bear flag: -$%.1f move, 2-candle pause below %.2f, close below %.2f · 4H trend down · stop $%.1f · 3R", dn, fh, fl, r))
        }
        return .wait("No flag breakout on the last closed candle (4H trend " + (h4Side > 0 ? "up" : (h4Side < 0 ? "down" : "flat")) + ")")
    }

    /// 4.12.0: AMD + iFVG, the same rules as the EA (bridge v3.57, tag F) on any timeframe (the EA trades 15M).
    /// Accumulation (16 candles sideways, 0.8-3.5 ATR) -> Manipulation (sweep beyond the range by 0.1 ATR, no new extreme since)
    /// -> Distribution (close through the range middle) -> iFVG (the gap of the push into the sweep closed through) -> FIRST retest
    /// closing away from the gap = signal at that close. H1 EMA 50 vs 200 must agree when the card's switch is ON. SL beyond the sweep
    /// + 0.1 ATR (skipped when wider than the card's Max SL), TP = the card's RR x risk.
    static func amdFvg(_ series: [GoldCandle], tf: Int, h1: [GoldCandle], m15: [GoldCandle]) -> AnalyzeCall {
        let R = 16
        let b = Array(series.suffix(140))
        let n = b.count
        guard n >= R + 40 else { return .wait("Needs more \(AnalyzeTF.label(tf)) candles (\(n) of \(R + 40))") }
        let d = UserDefaults.standard
        let rr = d.object(forKey: "af_rr") == nil ? 2.0 : min(max(d.double(forKey: "af_rr"), 0.5), 6)
        let maxSL = d.object(forKey: "af_max_sl") == nil ? 20.0 : min(max(d.double(forKey: "af_max_sl"), 3), 60)
        let htfOn = d.object(forKey: "af_htf") == nil ? true : d.bool(forKey: "af_htf")
        let i = n - 1
        // ATR(14) like the EA: true range of the last 14 closed candles
        var trs = 0.0
        for k in (i - 13)...i { trs += max(b[k].high, b[k - 1].close) - min(b[k].low, b[k - 1].close) }
        let atr = trs / 14
        guard atr > 0 else { return .wait("ATR not ready") }
        let trendTf = [1, 2, 3].contains(d.integer(forKey: "af_trend_tf")) ? d.integer(forKey: "af_trend_tf") : 1   // 1 = 1H, 2 = 15M, 3 = both
        func emaBias(_ c: [GoldCandle]) -> Int {
            let hc = c.suffix(600).map(\.close)
            guard hc.count >= 400 else { return 0 }
            var e50 = hc[0], e200 = hc[0]
            for x in hc { e50 += (2.0 / 51.0) * (x - e50); e200 += (2.0 / 201.0) * (x - e200) }
            return e50 > e200 ? 1 : (e50 < e200 ? -1 : 0)
        }
        var bias = 0
        if htfOn {
            if trendTf == 2 { bias = emaBias(m15) }
            else if trendTf == 3 { let a = emaBias(h1), b2 = emaBias(m15); bias = a == b2 ? a : 0 }
            else { bias = emaBias(h1) }
        }
        let trendName = trendTf == 2 ? "15M" : (trendTf == 3 ? "15M + 1H" : "1H")
        for side in [-1, 1] {
            var m = i - 2
            while m >= max(R + 2, i - 30) {
                defer { m -= 1 }
                let rng = b[(m - R)..<m]
                let rh = rng.map(\.high).max()!, rl = rng.map(\.low).min()!
                let w = rh - rl
                guard w >= 0.8 * atr, w <= 3.5 * atr else { continue }
                guard side < 0 ? b[m].high > rh + 0.1 * atr : b[m].low < rl - 0.1 * atr else { continue }
                let ext = side < 0 ? b[m].high : b[m].low
                guard !((m + 1)...i).contains(where: { side < 0 ? b[$0].high > ext : b[$0].low < ext }) else { continue }
                let mid = (rh + rl) / 2
                guard (m..<i).contains(where: { side < 0 ? b[$0].close < mid : b[$0].close > mid }) else { continue }
                var gLo = 0.0, gHi = 0.0, k = -1
                var j = m
                while j >= max(2, m - R / 2) {
                    if side < 0 && b[j].low > b[j - 2].high && b[j].low - b[j - 2].high >= 0.15 * atr { gLo = b[j - 2].high; gHi = b[j].low; k = j; break }
                    if side > 0 && b[j].high < b[j - 2].low && b[j - 2].low - b[j].high >= 0.15 * atr { gLo = b[j].high; gHi = b[j - 2].low; k = j; break }
                    j -= 1
                }
                guard k >= 0, k + 1 < i else { continue }
                guard let inv = ((k + 1)..<i).first(where: { side < 0 ? b[$0].close < gLo : b[$0].close > gHi }), i - inv <= 12 else { continue }
                if inv + 1 < i, ((inv + 1)..<i).contains(where: { side < 0 ? b[$0].high >= gLo : b[$0].low <= gHi }) { continue }
                let last = b[i]
                let rt = side < 0 ? (last.high >= gLo && last.close < gLo && last.close < last.open)
                                  : (last.low <= gHi && last.close > gHi && last.close > last.open)
                guard rt else { continue }
                let what = side < 0 ? "SELL" : "BUY"
                if htfOn && bias != side { return .wait("AMD + iFVG \(what) setup, but the \(trendName) trend (EMA 50/200) is " + (bias == 0 ? "not clear / not agreeing" : "against it")) }
                let stop = side < 0 ? ext + 0.1 * atr : ext - 0.1 * atr
                let risk = abs(stop - last.close)
                guard risk >= 1.5 else { return .wait("AMD + iFVG \(what): price already at the stop") }
                guard risk <= maxSL else { return .wait(String(format: "AMD + iFVG %@: stop $%.1f wider than Max SL $%.0f", what, risk, maxSL)) }
                return .signal(side, entry: last.close, sl: stop, tp: last.close + Double(side) * rr * risk,
                               reason: String(format: "[F] range %.2f-%.2f, sweep %@ %.2f, iFVG %.2f-%.2f broken, retest · stop $%.1f · %.1fR",
                                              rl, rh, side < 0 ? "high" : "low", ext, gLo, gHi, risk, rr))
            }
        }
        return .wait("No AMD + iFVG retest on the last closed candle")
    }

    /// 3.2.34: the same NewStrategies.evaluate the live engine and the backtest call (default settings), entry = signal close.
    static func newStrategy(_ n: NewStrategy, _ series: [GoldCandle], tf: Int) -> AnalyzeCall {
        let bars = Array(series.suffix(NewStrategies.windowBars))
        guard bars.count >= 60, let last = bars.last else { return .wait("Needs more \(AnalyzeTF.label(tf)) candles (\(bars.count))") }
        let prm = n.liveParams
        let now = closeTime(last, tf)
        if prm.sessionOnly {
            let h = NewStrategies.dubaiHour(now)
            if h < 11 || h > 21 { return .wait("Off-session (\(n.title) trades 11:00-21:59 Dubai)") }
        }
        guard let sig = NewStrategies.evaluate(n, bars: bars, tf: tf, params: prm, now: now) else {
            return .wait("No \(n.title) signal on the last closed candle")
        }
        let lv = NewStrategies.levels(side: sig.side, entry: sig.close, risk: sig.risk, params: prm, tpDist: sig.tpDist)
        if n.isPick {      // 4.0.0 Backtest Picks: structural / fixed $ stops, so show $ and the real R
            let r = sig.risk > 0 ? abs(lv.tp - sig.close) / sig.risk : 0
            return .signal(sig.side, entry: sig.close, sl: lv.sl, tp: lv.tp,
                           reason: String(format: "[%@] %@ · stop $%.1f · %.1fR", n.tag, sig.reason, sig.risk, r))
        }
        return .signal(sig.side, entry: sig.close, sl: lv.sl, tp: lv.tp,
                       reason: String(format: "[%@] %@ · stop %.1f ATR ($%.1f) · %.1fR", n.tag, sig.reason, prm.slATR, sig.risk, prm.rr))
    }

    // MARK: Shared helpers (same rules as the engine)
    static func closeTime(_ b: GoldCandle, _ tf: Int) -> Date { b.time.addingTimeInterval(Double(tf) * 60) }

    /// Same hours as RealtimeGoldEngine.dubaiKillzoneStatus(), judged at `date` instead of now.
    static func killzone(_ date: Date) -> (String, Bool) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        let hour = cal.component(.hour, from: date)
        if hour >= 16 && hour <= 21 { return ("NY KILLZONE", true) }
        if hour >= 11 && hour <= 15 { return ("LONDON OPEN", true) }
        return ("ASIAN RANGE", false)
    }

    /// 1H trend exactly like refreshHigherTimeframeStructure / the bridge path: EMA 50 vs 200 AND price vs EMA 50.
    static func h1Bias(_ m: AnalyzeMarket) -> String {
        let c = m.series(60).map(\.close)
        guard c.count >= 205, let last = c.last else { return "SYNCING" }
        let e50 = E.ema(c, period: 50), e200 = E.ema(c, period: 200)
        if e50 > e200 && last > e50 { return "BULLISH" }
        if e50 < e200 && last < e50 { return "BEARISH" }
        return "NEUTRAL"
    }
    /// 30M confirmation: EMA 50 vs EMA 200.
    static func m30Bias(_ m: AnalyzeMarket) -> String {
        let c = m.series(30).map(\.close)
        guard c.count >= 205 else { return "SYNCING" }
        return E.ema(c, period: 50) > E.ema(c, period: 200) ? "BULLISH" : "BEARISH"
    }
    static func scalp15Bias(_ m: AnalyzeMarket) -> String {
        let c = m.series(15).map(\.close)
        guard c.count >= 205, let last = c.last else { return "SYNCING" }
        let e50 = E.ema(c, period: 50), e200 = E.ema(c, period: 200)
        return (e50 > e200 && last > e50) ? "BULLISH" : ((e50 < e200 && last < e50) ? "BEARISH" : "NEUTRAL")
    }
    static func scalp5Bias(_ m: AnalyzeMarket) -> String {
        let c = m.series(5).map(\.close)
        guard c.count >= 60, let last = c.last else { return "SYNCING" }
        let e20 = E.ema(c, period: 20), e50 = E.ema(c, period: 50)
        return (e20 > e50 && last > e20) ? "BULLISH" : ((e20 < e50 && last < e20) ? "BEARISH" : "NEUTRAL")
    }
    static func biasInt(_ b: String) -> Int { b == "BULLISH" ? 1 : (b == "BEARISH" ? -1 : 0) }
    static func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    // MARK: Normal (mirror of evaluateNormalSignals)
    static func normal(_ closedCandles: [GoldCandle], tf: Int, m: AnalyzeMarket, s: AnalyzeSettings) -> AnalyzeCall {
        let closes = closedCandles.map(\.close)
        guard closes.count >= 205, let closedPrice = closes.last else { return .wait("Needs 205 closed \(AnalyzeTF.label(tf)) candles (\(closes.count))") }
        let tfLabel = AnalyzeTF.label(tf)
        let ema20 = E.ema(closes, period: 20)
        let ema50 = E.ema(closes, period: 50)
        let ema200 = E.ema(closes, period: 200)
        let rsi = E.rsi(closes, period: 14)
        let macdLine = zip(E.emaSeries(closes, period: 12), E.emaSeries(closes, period: 26)).map { $0 - $1 }
        let signalLine = E.emaSeries(macdLine, period: 9)
        let macdHist = (macdLine.last ?? 0) - (signalLine.last ?? 0)
        let atr = E.atr(closedCandles, period: 14)
        let vwap = E.vwap(closedCandles.suffix(72))
        let adxInfo = E.adxFull(closedCandles, period: 14)
        let adx = adxInfo?.adx ?? 0
        let lastClosedBar = closedCandles[closedCandles.count - 1]
        let (sessionLabel, inKillzone) = killzone(closeTime(lastClosedBar, tf))
        let h1TrendBias = h1Bias(m)
        let m30ConfirmBias = m30Bias(m)

        var buys = 0, sells = 0, enabledTotal = 0
        func addVote(_ raw: String, _ enabled: Bool) {
            guard enabled else { return }
            enabledTotal += 1
            if raw == "BUY" { buys += 1 } else if raw == "SELL" { sells += 1 }
        }
        addVote(h1TrendBias == "BULLISH" ? "BUY" : (h1TrendBias == "BEARISH" ? "SELL" : "NEUTRAL"), s.on("h1"))
        addVote(m30ConfirmBias == "BULLISH" ? "BUY" : (m30ConfirmBias == "BEARISH" ? "SELL" : "NEUTRAL"), s.on("m15"))
        addVote(ema50 > ema200 ? "BUY" : "SELL", s.on("ema20"))
        addVote(closedPrice > ema50 ? "BUY" : "SELL", s.on("ema50"))
        addVote(closedPrice > ema200 ? "BUY" : "SELL", s.on("ema200"))
        addVote(closedPrice > vwap ? "BUY" : "SELL", s.on("vwap"))
        addVote((rsi > 50 && rsi < 70) ? "BUY" : ((rsi < 50 && rsi > 30) ? "SELL" : "NEUTRAL"), s.on("rsi"))
        addVote(macdHist > 0 ? "BUY" : (macdHist < 0 ? "SELL" : "NEUTRAL"), s.on("macd"))
        let adxStrong = adx >= 20.0
        var rawAdx = "CHOP"
        if let info = adxInfo, adxStrong { rawAdx = info.plus > info.minus ? "BUY" : "SELL" }
        addVote(rawAdx, s.on("adx"))
        let smc = E.smcVote(closedCandles, atr: atr)
        addVote(smc.vote, s.on("breakout"))

        let safeTotal = max(enabledTotal, 1)
        let needed = E.consensusVotesNeeded(safeTotal, pct: s.consensusPct)

        let entryRef = closedPrice
        let swingLookback = s.normalPullbackOnly ? 8 : 15
        let recentHigh = closedCandles.suffix(swingLookback).map(\.high).max() ?? (entryRef + 5.0)
        let recentLow = closedCandles.suffix(swingLookback).map(\.low).min() ?? (entryRef - 5.0)
        let stopDist = s.normalPullbackOnly ? min(max(atr * 2.0, 4.0), 14.0) : min(max(atr * 1.8, 4.5), 14.0)
        let minRisk = s.normalPullbackOnly ? 4.0 : 4.5
        let tp1Mult = s.normalPullbackOnly ? 3.0 : 1.5
        let tp2Mult = s.normalPullbackOnly ? 4.5 : 2.5
        let isBullBias = buys >= sells
        var sl = 0.0, tp1 = 0.0, tp2 = 0.0
        if isBullBias {
            let swingSL = max(entryRef - stopDist, min(recentLow - 1.2, entryRef - minRisk))
            let risk = max(entryRef - swingSL, minRisk)
            sl = entryRef - risk; tp1 = entryRef + risk * tp1Mult; tp2 = entryRef + risk * tp2Mult
        } else {
            let swingSL = min(entryRef + stopDist, max(recentHigh + 1.2, entryRef + minRisk))
            let risk = max(swingSL - entryRef, minRisk)
            sl = entryRef + risk; tp1 = entryRef - risk * tp1Mult; tp2 = entryRef - risk * tp2Mult
        }
        let tp = s.tpMode == "TP2" ? tp2 : tp1

        let htfAllowsBuy = (!s.on("h1") || h1TrendBias != "BEARISH")
        let htfAllowsSell = (!s.on("h1") || h1TrendBias != "BULLISH")
        let htfReady = (!s.on("h1") || h1TrendBias != "SYNCING")

        let pullbackBars = closedCandles.suffix(3)
        let pbHighZone = max(ema20, ema50) + atr * 0.35
        let pbLowZone = min(ema20, ema50) - atr * 0.35
        let buyNotExtended = (closedPrice - ema20) <= atr * 1.25
        let sellNotExtended = (ema20 - closedPrice) <= atr * 1.25
        let buyPulledBack = pullbackBars.contains { $0.low <= pbHighZone } && lastClosedBar.close > lastClosedBar.open && lastClosedBar.close >= ema20
        let sellPulledBack = pullbackBars.contains { $0.high >= pbLowZone } && lastClosedBar.close < lastClosedBar.open && lastClosedBar.close <= ema20
        let buyPullbackOK = !s.normalPullbackOnly || (buyNotExtended && (buyPulledBack || (smc.vote == "BUY" && lastClosedBar.close > lastClosedBar.open)))
        let sellPullbackOK = !s.normalPullbackOnly || (sellNotExtended && (sellPulledBack || (smc.vote == "SELL" && lastClosedBar.close < lastClosedBar.open)))
        let offSession = s.normalSessionOnly && !inKillzone

        var newSignal = "SCANNING (\(buys)B / \(sells)S, needs \(needed)/\(enabledTotal))"
        var dir = 0
        if enabledTotal == 0 {
            newSignal = "ALL RULES OFF"
        } else if s.on("adx") && !adxStrong {
            newSignal = "CHOPPY (ADX \(Int(adx)))"
        } else if offSession {
            newSignal = "OFF-SESSION (\(sessionLabel)): Normal trades 11:00-21:59 Dubai"
        } else if buys >= needed && buys > sells && htfAllowsBuy {
            if !buyPullbackOK {
                newSignal = buyNotExtended ? "WAIT: PULLBACK TO EMA 20/50 (\(buys)/\(enabledTotal))" : "WAIT: EXTENDED ABOVE EMA 20 (\(buys)/\(enabledTotal))"
            } else { newSignal = "BUY SIGNAL (\(buys)/\(enabledTotal))"; dir = 1 }
        } else if sells >= needed && sells > buys && htfAllowsSell {
            if !sellPullbackOK {
                newSignal = sellNotExtended ? "WAIT: PULLBACK TO EMA 20/50 (\(sells)/\(enabledTotal))" : "WAIT: EXTENDED BELOW EMA 20 (\(sells)/\(enabledTotal))"
            } else { newSignal = "SELL SIGNAL (\(sells)/\(enabledTotal))"; dir = -1 }
        }
        if dir != 0 && !htfReady { newSignal = "1H trend syncing"; dir = 0 }
        let conf = enabledTotal > 0 ? Int((Double(max(buys, sells)) / Double(enabledTotal) * 100).rounded()) : 0
        var c = AnalyzeCall.signal(dir, entry: r2(entryRef), sl: r2(sl), tp: r2(tp),
                                   reason: "\(tfLabel) \(newSignal) · 1H \(h1TrendBias.lowercased()), ADX \(Int(adx))", confidence: conf)
        if dir == 0 { c.setupSide = isBullBias ? 1 : -1 }
        return c
    }

    // MARK: Bounce (mirror of evaluateBounceSignals)
    static func bounce(_ closed: [GoldCandle], tf: Int, s: AnalyzeSettings) -> AnalyzeCall {
        let closes = closed.map(\.close)
        guard closes.count >= 60, let last = closed.last, let prev = closed.dropLast(1).last else { return .wait("Needs 60 closed \(AnalyzeTF.label(tf)) candles") }
        let closedPrice = last.close
        let ema21 = E.ema(closes, period: 21)
        let atr = max(E.atr(closed, period: 14), 0.01)
        let rsiNow = E.rsi(closes, period: 14)
        var rsiMin = rsiNow, rsiMax = rsiNow
        for k in 1...2 {
            let r = E.rsi(Array(closes.dropLast(k)), period: 14)
            rsiMin = min(rsiMin, r); rsiMax = max(rsiMax, r)
        }
        let bbWindow = Array(closes.suffix(20))
        let bbMean = bbWindow.reduce(0, +) / 20.0
        let bbVar = bbWindow.map { ($0 - bbMean) * ($0 - bbMean) }.reduce(0, +) / 20.0
        let bbStd = bbVar.squareRoot()
        let bbUpper = bbMean + 2.0 * bbStd, bbLower = bbMean - 2.0 * bbStd
        let recent2 = closed.suffix(2)
        let touchedLower = recent2.contains { $0.low <= bbLower }
        let touchedUpper = recent2.contains { $0.high >= bbUpper }
        let macdLine = zip(E.emaSeries(closes, period: 12), E.emaSeries(closes, period: 26)).map { $0 - $1 }
        let signalLine = E.emaSeries(macdLine, period: 9)
        let hist = zip(macdLine, signalLine).map { $0 - $1 }
        let h0 = hist[hist.count - 1], h1 = hist[hist.count - 2]
        let smc = E.smcVote(closed, atr: atr)

        var buys = 0, sells = 0, enabledTotal = 0
        var votes: [String: String] = [:]
        func addVote(_ id: String, _ raw: String) {
            let enabled = s.on(id)
            votes[id] = enabled ? raw : "OFF"
            guard enabled else { return }
            enabledTotal += 1
            if raw == "BUY" { buys += 1 } else if raw == "SELL" { sells += 1 }
        }
        let stretch = (closedPrice - ema21) / atr
        addVote("b_ext", stretch <= -2.0 ? "BUY" : (stretch >= 2.0 ? "SELL" : "NEUTRAL"))
        addVote("b_rsi", rsiMin <= 30 ? "BUY" : (rsiMax >= 70 ? "SELL" : "NEUTRAL"))
        addVote("b_bb", touchedLower ? "BUY" : (touchedUpper ? "SELL" : "NEUTRAL"))
        let bullTurn = last.close > last.open && last.close > prev.close
        let bearTurn = last.close < last.open && last.close < prev.close
        addVote("b_turn", bullTurn ? "BUY" : (bearTurn ? "SELL" : "NEUTRAL"))
        addVote("b_macd", (h0 > h1 && h0 < 0) ? "BUY" : ((h0 < h1 && h0 > 0) ? "SELL" : "NEUTRAL"))
        addVote("b_sweep", smc.label == "SWEEP LOW" ? "BUY" : (smc.label == "SWEEP HIGH" ? "SELL" : "NEUTRAL"))
        let levelTol = max(atr * 0.8, 1.5)
        let levels = E.keyLevels(closed, tolerance: levelTol)
        let recentLow = closed.suffix(2).map { $0.low }.min() ?? closedPrice
        let recentHigh = closed.suffix(2).map { $0.high }.max() ?? closedPrice
        let nearSupport = levels.filter { abs($0 - recentLow) <= levelTol }.min(by: { abs($0 - recentLow) < abs($1 - recentLow) })
        let nearResistance = levels.filter { abs($0 - recentHigh) <= levelTol }.min(by: { abs($0 - recentHigh) < abs($1 - recentHigh) })
        var levelVote = "NEUTRAL"
        if nearSupport != nil && nearResistance == nil { levelVote = "BUY" } else if nearResistance != nil && nearSupport == nil { levelVote = "SELL" }
        addVote("b_level", levelVote)

        let needed = E.consensusVotesNeeded(max(enabledTotal, 1), pct: s.consensusPct)
        let entryRef = closedPrice
        let slDist = min(max(atr * 1.5, 4.0), 8.0)
        let isBullBias = buys >= sells
        let tpDist = s.tpMode == "TP2" ? s.bounceTP2 : s.bounceTP1
        let sl = isBullBias ? entryRef - slDist : entryRef + slDist
        let tp = isBullBias ? entryRef + tpDist : entryRef - tpDist
        func core(_ id: String, _ want: String) -> Bool { !s.on(id) || votes[id] == want }
        let buyCore = core("b_level", "BUY") && core("b_ext", "BUY") && core("b_rsi", "BUY") && core("b_turn", "BUY")
        let sellCore = core("b_level", "SELL") && core("b_ext", "SELL") && core("b_rsi", "SELL") && core("b_turn", "SELL")
        var newSignal = "SCANNING (\(buys)B / \(sells)S, needs \(needed)/\(enabledTotal) + level, stretch, RSI, reversal)"
        var dir = 0
        if enabledTotal == 0 { newSignal = "ALL RULES OFF" }
        else if buys >= needed && buys > sells && buyCore { newSignal = "BUY SIGNAL (\(buys)/\(enabledTotal))"; dir = 1 }
        else if sells >= needed && sells > buys && sellCore { newSignal = "SELL SIGNAL (\(sells)/\(enabledTotal))"; dir = -1 }
        let conf = enabledTotal > 0 ? Int((Double(max(buys, sells)) / Double(enabledTotal) * 100).rounded()) : 0
        var c = AnalyzeCall.signal(dir, entry: r2(entryRef), sl: r2(sl), tp: r2(tp), reason: "\(AnalyzeTF.label(tf)) \(newSignal)", confidence: conf)
        if dir == 0 { c.setupSide = isBullBias ? 1 : -1 }
        return c
    }

    // MARK: Scalping (mirror of evaluateScalpSignals, entry candles = this timeframe)
    static func scalp(_ closed: [GoldCandle], tf: Int, m: AnalyzeMarket, s: AnalyzeSettings) -> AnalyzeCall {
        let closes = closed.map(\.close)
        guard closes.count >= 60, let closedPrice = closes.last, let lastBar = closed.last else { return .wait("Needs 60 closed \(AnalyzeTF.label(tf)) candles") }
        let ema9 = E.ema(closes, period: 9), ema21 = E.ema(closes, period: 21)
        let rsi = E.rsi(closes, period: 14)
        let macdLine = zip(E.emaSeries(closes, period: 12), E.emaSeries(closes, period: 26)).map { $0 - $1 }
        let signalLine = E.emaSeries(macdLine, period: 9)
        let macdHist = (macdLine.last ?? 0) - (signalLine.last ?? 0)
        let atr = E.atr(closed, period: 14)
        let adxInfo = E.adxFull(closed, period: 14)
        let adx = adxInfo?.adx ?? 0
        let (sessionLabel, inKZ) = killzone(closeTime(lastBar, tf))
        let b15 = scalp15Bias(m), b5 = scalp5Bias(m)

        var buys = 0, sells = 0, enabledTotal = 0
        func addVote(_ enabled: Bool, _ raw: String) {
            guard enabled else { return }
            enabledTotal += 1
            if raw == "BUY" { buys += 1 } else if raw == "SELL" { sells += 1 }
        }
        addVote(s.scalpTrend15, b15 == "BULLISH" ? "BUY" : (b15 == "BEARISH" ? "SELL" : "NEUTRAL"))
        addVote(s.scalpTrend5, b5 == "BULLISH" ? "BUY" : (b5 == "BEARISH" ? "SELL" : "NEUTRAL"))
        addVote(s.on("s_ema"), ema9 > ema21 ? "BUY" : "SELL")
        addVote(s.on("s_rsi"), (rsi > 52 && rsi < 75) ? "BUY" : ((rsi < 48 && rsi > 25) ? "SELL" : "NEUTRAL"))
        addVote(s.on("s_macd"), macdHist > 0 ? "BUY" : (macdHist < 0 ? "SELL" : "NEUTRAL"))
        let prev3High = closed.dropLast(1).suffix(3).map { $0.high }.max() ?? closedPrice
        let prev3Low = closed.dropLast(1).suffix(3).map { $0.low }.min() ?? closedPrice
        addVote(s.on("s_break"), closedPrice > prev3High ? "BUY" : (closedPrice < prev3Low ? "SELL" : "INSIDE"))
        let needed = min(max(1, enabledTotal), min(max(s.scalpMinVotes, 3), 6))

        let entryRef = closedPrice
        let risk = s.scalpSmallMode ? min(max(s.scalpSmallSL, 1.5), 20.0) : min(max(atr * 3.0, 6.0), 14.0)
        let tp1Dist = s.scalpSmallMode ? min(max(s.scalpSmallTP, 1.5), 20.0) : risk * 3.0
        let tp2Dist = s.scalpSmallMode ? tp1Dist + 1.0 : risk * 4.5
        let tpDist = s.tpMode == "TP2" ? tp2Dist : tp1Dist
        let isBullBias = buys >= sells
        let sl = isBullBias ? entryRef - risk : entryRef + risk
        let tp = isBullBias ? entryRef + tpDist : entryRef - tpDist

        let allowsBuy = (!s.scalpTrend15 || b15 != "BEARISH") && (!s.scalpTrend5 || b5 != "BEARISH")
        let allowsSell = (!s.scalpTrend15 || b15 != "BULLISH") && (!s.scalpTrend5 || b5 != "BULLISH")
        let htfReady = (!s.scalpTrend15 || b15 != "SYNCING") && (!s.scalpTrend5 || b5 != "SYNCING")
        let choppy = adxInfo != nil && adx < 18.0
        let extended = abs(closedPrice - ema21) > atr * 1.5
        let offSession = s.scalpSessionOnly && !inKZ

        var newSignal = "SCANNING (\(buys)B / \(sells)S, needs \(needed)/\(enabledTotal))"
        var dir = 0
        if enabledTotal == 0 { newSignal = "ALL RULES OFF" }
        else if choppy { newSignal = "CHOPPY (ADX \(Int(adx)))" }
        else if offSession { newSignal = "OFF-SESSION (\(sessionLabel)): Scalping trades 11:00-21:59 Dubai" }
        else if (buys >= needed && buys > sells && allowsBuy) || (sells >= needed && sells > buys && allowsSell) {
            let isBuySide = buys > sells
            if extended { newSignal = "WAIT: PRICE EXTENDED (\(isBuySide ? buys : sells)/\(enabledTotal))" }
            else if isBuySide && rsi > 70 { newSignal = "WAIT: OVERBOUGHT (RSI \(Int(rsi)))" }
            else if !isBuySide && rsi < 30 { newSignal = "WAIT: OVERSOLD (RSI \(Int(rsi)))" }
            else if isBuySide { newSignal = "BUY SIGNAL (\(buys)/\(enabledTotal))"; dir = 1 }
            else { newSignal = "SELL SIGNAL (\(sells)/\(enabledTotal))"; dir = -1 }
        }
        if dir != 0 && !htfReady { newSignal = "15M / 5M trend syncing"; dir = 0 }
        let conf = enabledTotal > 0 ? Int((Double(max(buys, sells)) / Double(enabledTotal) * 100).rounded()) : 0
        var c = AnalyzeCall.signal(dir, entry: r2(entryRef), sl: r2(sl), tp: r2(tp),
                                   reason: "\(AnalyzeTF.label(tf)) \(newSignal) · 15M \(b15.lowercased()), 5M \(b5.lowercased())", confidence: conf)
        if dir == 0 { c.setupSide = isBullBias ? 1 : -1 }
        return c
    }

    // MARK: Sniper (SniperRules.evaluate, same M5 + M15 + H1 + H4 stack as the app)
    static func sniper(_ m: AnalyzeMarket, s: AnalyzeSettings) -> AnalyzeCall {
        let m5 = m.series(5)
        let res = SniperRules.evaluate(m5: m5, m15: m.series(15), h1: m.series(60), h4: m.series(240),
                                       strictV3: s.sniperStrictV3, sessionOnly: s.sniperSessionOnly)
        guard let sig = res.signal, let last = m5.last else { return .wait(res.status) }
        let isBuy = sig.direction == "BUY"
        let entry = last.close
        return .signal(isBuy ? 1 : -1, entry: r2(entry), sl: r2(isBuy ? entry - sig.slDistance : entry + sig.slDistance),
                       tp: r2(isBuy ? entry + sig.tpDistance : entry - sig.tpDistance), reason: res.status + " · " + res.biasText)
    }

    // MARK: Pro patterns (ProDetectors.evaluate on the app's M5 stack, same risk rules as evaluateProStrategies)
    static func pro(_ p: ProStrategy, m: AnalyzeMarket, s: AnalyzeSettings) -> AnalyzeCall {
        let m5 = m.series(5)
        guard m5.count >= 130 else { return .wait("Needs 130 closed M5 candles (\(m5.count))") }
        let market = ProMarket(m5: m5, m15: ProDetectors.resample(m5, minutes: 15), h1: ProDetectors.resample(m5, minutes: 60))
        guard let sig = ProDetectors.evaluate(p, market) else { return .wait("No \(p.title) setup on \(p.timeframe)") }
        let isBuy = sig.direction == "BUY"
        let entry = sig.refPrice
        guard isBuy ? sig.stop < entry : sig.stop > entry else { return .wait("\(sig.direction) setup, price already beyond the stop") }
        var risk = abs(entry - sig.stop)
        if risk > 15.0 { return .wait(String(format: "%@ setup skipped: stop $%.1f is wider than $15", sig.direction, risk)) }
        if risk < 2.0 { risk = 2.0 }
        return .signal(isBuy ? 1 : -1, entry: r2(entry), sl: r2(isBuy ? entry - risk : entry + risk),
                       tp: r2(isBuy ? entry + risk * s.proRR : entry - risk * s.proRR),
                       reason: String(format: "%@ %@ · %.1fR · %@", p.logName, p.timeframe, s.proRR, sig.reason))
    }

    // MARK: Small Trend (SmallTrend.evaluate + the app's 1H / 30M filter; reasons spelled out)
    static func smallTrend(_ bars: [GoldCandle], tf: Int, m: AnalyzeMarket, s: AnalyzeSettings) -> AnalyzeCall {
        guard bars.count >= SmallTrend.minBarsForLive, let last = bars.last else { return .wait("Needs \(SmallTrend.minBarsForLive) closed \(AnalyzeTF.label(tf)) candles (\(bars.count))") }
        let ct = closeTime(last, tf)
        if E.goldMarketScheduledClosed(ct) { return .wait("Gold pause / market closed") }
        let hour = SmallTrend.dubaiHour(ct)
        if !(hour >= 11 && hour <= 21) { return .wait("Outside session: Small Trend trades 11:00-21:59 Dubai") }
        guard let b5 = SmallTrend.bias(m.series(5)), let b15 = SmallTrend.bias(m.series(15)) else { return .wait("Syncing 5M / 15M") }
        if b5 == 0 || b5 != b15 { return .wait("5M / 15M EMA 20/50 not aligned (5M \(b5), 15M \(b15))") }
        let (adxs, plus, minus) = SmallTrend.adxSeries(bars)
        let i = bars.count - 1
        if adxs[i].isFinite && adxs[i] < SmallTrend.adxMin { return .wait("ADX \(Int(adxs[i])) < 25") }
        if plus[i].isFinite && minus[i].isFinite && (b5 > 0 ? plus[i] <= minus[i] : minus[i] <= plus[i]) { return .wait("+DI / -DI against the 5M/15M trend") }
        guard let sig = SmallTrend.evaluate(entry: bars, timeframeMinutes: tf, m5: m.series(5), m15: m.series(15),
                                            isGoldPause: { E.goldMarketScheduledClosed($0) }) else {
            return .wait("\(b5 > 0 ? "Up" : "Down")trend, ADX ok, no 10-bar swing break yet")
        }
        let dir = sig.buy ? "LONG" : "SHORT"
        if s.smallTrendTrend {
            let hb = h1Bias(m), mb = m30Bias(m)
            if hb == "SYNCING" || mb == "SYNCING" { return .wait("\(dir) setup, waiting for 1H / 30M trend data") }
            let h1 = biasInt(hb), m30 = biasInt(mb)
            if SmallTrend.trendBlocks(side: sig.side, h1: h1, m30: m30, filterOn: true) {
                let h1Against = (sig.buy && h1 < 0) || (!sig.buy && h1 > 0)
                return .wait("\(dir) setup blocked: \(h1Against ? "1H" : "30M") trend is against it")
            }
        }
        let e = sig.close, risk = sig.riskDistance
        return .signal(sig.side, entry: r2(e), sl: r2(sig.buy ? e - risk : e + risk), tp: r2(sig.buy ? e + 2 * risk : e - 2 * risk),
                       reason: String(format: "5M + 15M agree, ADX %.0f, 10-bar break · SL 2 ATR $%.1f, TP 2R", sig.adx, risk))
    }

    // MARK: Breakout (BreakoutDonchian.signal + the app's stop cap)
    static func breakout(_ bars: [GoldCandle], tf: Int, s: AnalyzeSettings) -> AnalyzeCall {
        guard bars.count >= BreakoutDonchian.minBarsForLive, let last = bars.last else { return .wait("Needs \(BreakoutDonchian.minBarsForLive) closed candles") }
        if E.goldMarketScheduledClosed(closeTime(last, tf)) { return .wait("Gold pause / market closed") }
        guard let sig = BreakoutDonchian.signal(bars: bars, timeframeMinutes: tf, isGoldPause: { E.goldMarketScheduledClosed($0) }) else {
            return .wait("No close outside the 20-bar Donchian channel")
        }
        let cap = s.breakoutMaxStop > 0 ? s.breakoutMaxStop : BreakoutDonchian.riskCap(timeframeMinutes: tf)
        let risk = max(sig.riskDistance, 2.0)
        if sig.riskDistance > cap { return .wait(String(format: "%@ breakout skipped: 3 ATR stop $%.1f wider than $%.0f", sig.buy ? "LONG" : "SHORT", sig.riskDistance, cap)) }
        let e = sig.close
        return .signal(sig.side, entry: r2(e), sl: r2(sig.buy ? e - risk : e + risk), tp: r2(sig.buy ? e + 2 * risk : e - 2 * risk),
                       reason: String(format: "Close %@ the 20-bar %@ %.2f · SL 3 ATR, TP 2R", sig.buy ? "above" : "below", sig.buy ? "high" : "low", sig.buy ? sig.channelHigh : sig.channelLow))
    }

    // MARK: Level Bounce (EA LbBarSide + LbDecide, ported; levels from LevelBounce.levels)
    static let lbTol = 0.5, lbPierce = 2.0, lbWick = 0.4, lbMinRisk = 2.0, lbStructBuf = 2.0
    static func lbStructCap(_ tf: Int) -> Double { max(6.0, 14.0 * (Double(tf) / 5.0).squareRoot()) }

    static func lbBarSide(_ lv: [Double], _ b: GoldCandle) -> (side: Int, level: Double) {
        let o = b.open, h = b.high, l = b.low, c = b.close
        let rng = h - l
        guard !lv.isEmpty, rng > 0 else { return (0, 0) }
        let nl = lv.count
        if c > o {
            var k = 0
            while k < nl && lv[k] < l { k += 1 }
            let hasA = k < nl, hasB = k > 0
            let LA = hasA ? lv[k] : 0, LB = hasB ? lv[k - 1] : 0
            let okA = hasA && (LA - l <= lbPierce) && (c > LA)
            let okB = hasB && (l - LB <= lbTol) && (c > LB)
            let pickA = okA && (!okB || (LA - l) <= (l - LB))
            if !pickA && !okB { return (0, 0) }
            let lw = (min(o, c) - l) / rng
            if !(lw >= lbWick) { return (0, 0) }
            return (1, pickA ? LA : LB)
        }
        if c < o {
            var k = 0
            while k < nl && lv[k] <= h { k += 1 }
            let hasA = k > 0, hasB = k < nl
            let HA = hasA ? lv[k - 1] : 0, HB = hasB ? lv[k] : 0
            let okA = hasA && (h - HA <= lbPierce) && (c < HA)
            let okB = hasB && (HB - h <= lbTol) && (c < HB)
            let pickA = okA && (!okB || (h - HA) <= (HB - h))
            if !pickA && !okB { return (0, 0) }
            let uw = (h - max(o, c)) / rng
            if !(uw >= lbWick) { return (0, 0) }
            return (-1, pickA ? HA : HB)
        }
        return (0, 0)
    }

    static func levelBounce(_ bars: [GoldCandle], tf: Int, m: AnalyzeMarket, s: AnalyzeSettings) -> AnalyzeCall {
        guard let bar = bars.last else { return .wait("Syncing candles") }
        let ct = closeTime(bar, tf)
        let lv = LevelBounce.levels(m5: m.series(5), m15: m.series(15), now: ct)
        let (side, level) = lbBarSide(lv, bar)
        guard side != 0 else { return .wait("No rejection bounce at a level (\(lv.count) levels from 24 h of 5M / 15M pivots)") }
        let what = String(format: "%@ bounce at level %.2f", side > 0 ? "LONG" : "SHORT", level)
        if E.goldMarketScheduledClosed(ct) { return .wait(what + " skipped: gold pause") }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        let hr = cal.component(.hour, from: ct)
        if hr < 11 || hr > 21 { return .wait(what + " skipped: outside session 11:00-21:59 Dubai") }
        if s.lbTrend {
            let hb = h1Bias(m), mb = m30Bias(m)
            let h1 = biasInt(hb), m30 = biasInt(mb)
            if (side > 0 && (h1 < 0 || m30 < 0)) || (side < 0 && (h1 > 0 || m30 > 0)) { return .wait(what + " skipped: H1/M30 trend against it") }
        }
        var slDist = s.lbSL, tpDist = s.lbTP
        if s.lbExitMode == 0 {
            let ext = side > 0 ? min(level, bar.low) : max(level, bar.high)
            var risk = side > 0 ? (bar.close - (ext - lbStructBuf)) : ((ext + lbStructBuf) - bar.close)
            if risk < lbMinRisk { risk = lbMinRisk }
            if risk > lbStructCap(tf) { return .wait(what + String(format: " skipped: structural stop $%.1f wider than the cap", risk)) }
            slDist = risk; tpDist = 2.0 * risk
        }
        let e = bar.close
        return .signal(side, entry: r2(e), sl: r2(side > 0 ? e - slDist : e + slDist), tp: r2(side > 0 ? e + tpDist : e - tpDist),
                       reason: what + (s.lbExitMode == 0 ? " · structural stop, TP 2R" : " · fixed SL / TP"))
    }

    // MARK: AI watcher (EA AiEvaluateClosed rules, ported)
    static func pairsEma(_ x: [Double], _ period: Int) -> [Double] {
        guard let f = x.first else { return [] }
        let a = 2.0 / (Double(period) + 1.0)
        var out = [Double](repeating: f, count: x.count)
        if x.count > 1 { for i in 1..<x.count { out[i] = a * x[i] + (1.0 - a) * out[i - 1] } }
        return out
    }
    static func pairsRsi(_ c: [Double], _ period: Int) -> [Double] {
        let n = c.count
        var out = [Double](repeating: 0, count: n)
        guard n >= 2 else { return out }
        let alpha = 1.0 / Double(period)
        var up = 0.0, dn = 0.0
        if c[1] > c[0] { up = c[1] - c[0] } else { dn = c[0] - c[1] }
        for i in 1..<n {
            let d = c[i] - c[i - 1]
            up = alpha * (d > 0 ? d : 0) + (1 - alpha) * up
            dn = alpha * (d < 0 ? -d : 0) + (1 - alpha) * dn
            out[i] = dn <= 0 ? (up > 0 ? 100 : 50) : 100.0 - 100.0 / (1.0 + up / dn)
        }
        return out
    }
    static func pairsAtrLast(_ r: [GoldCandle], _ period: Int = 14) -> Double {
        guard r.count >= 2 else { return 0 }
        let alpha = 1.0 / Double(period)
        var atr = max(r[1].high - r[1].low, max(abs(r[1].high - r[0].close), abs(r[1].low - r[0].close)))
        if r.count > 2 {
            for i in 2..<r.count {
                let tr = max(r[i].high - r[i].low, max(abs(r[i].high - r[i - 1].close), abs(r[i].low - r[i - 1].close)))
                atr = alpha * tr + (1 - alpha) * atr
            }
        }
        return atr
    }
    static func aiTrendTF(_ tf: Int) -> Int { tf == 5 ? 15 : (tf == 15 ? 30 : (tf == 30 ? 60 : 240)) }
    static func aiClamps(_ tf: Int) -> (sl: Double, tp: Double) {
        switch tf { case 15: return (30, 60); case 30: return (40, 80); case 60: return (60, 120); case 240: return (90, 180); default: return (20, 40) }
    }
    static func emaLastClosed(_ m: AnalyzeMarket, _ tf: Int, _ period: Int) -> Double? {
        let c = m.series(tf).suffix(max(period * 4 + 40, 80)).map(\.close)
        guard c.count >= period + 5 else { return nil }
        return pairsEma(Array(c), period).last
    }

    /// AiLiquiditySweepReversal on closed bars (last = signal bar).
    static func aiSweep(_ closed: [GoldCandle], _ buy: Bool) -> Bool {
        let r = Array(closed.suffix(29))
        let c = r.count - 1
        guard r.count >= 23, c >= 20 else { return false }
        var hi = r[c - 20].high, lo = r[c - 20].low
        for i in (c - 19)...(c - 1) { hi = max(hi, r[i].high); lo = min(lo, r[i].low) }
        if buy { return r[c].low < lo && r[c].close > lo && r[c].close > r[c].open && r[c].close > r[c - 1].high }
        return r[c].high > hi && r[c].close < hi && r[c].close < r[c].open && r[c].close < r[c - 1].low
    }

    /// AiPreferredSetupKind: B bounce off EMA50, Q liquidity sweep, N EMA50/200 swing + RSI cross, K Donchian-20 candle.
    static func aiKinds(_ closedAll: [GoldCandle], tf: Int, buy: Bool, s: AnalyzeSettings) -> String {
        let r = Array(closedAll.suffix(tf == 5 ? 79 : 299))
        guard r.count >= 49 else { return "" }
        let c = r.count - 1
        guard c >= 21 else { return "" }
        let close = r.map(\.close)
        let e50 = pairsEma(close, 50), e200 = pairsEma(close, 200), rsi = pairsRsi(close, 14)
        var bounce = false, swing = false, brk = false
        if e50[c] > 0 {
            if buy && r[c].low <= e50[c] && r[c].close > e50[c] && r[c].close > r[c].open { bounce = true }
            if !buy && r[c].high >= e50[c] && r[c].close < e50[c] && r[c].close < r[c].open { bounce = true }
        }
        let liq = aiSweep(r, buy)
        if e50[c] > 0 && e200[c] > 0 {
            if buy && e50[c] > e200[c] && rsi[c - 1] < 45 && rsi[c] >= 45 { swing = true }
            if !buy && e50[c] < e200[c] && rsi[c - 1] > 55 && rsi[c] <= 55 { swing = true }
        }
        var hi = r[c - 20].high, lo = r[c - 20].low
        for i in (c - 19)...(c - 1) { hi = max(hi, r[i].high); lo = min(lo, r[i].low) }
        if buy && r[c].close > hi && r[c].close > r[c].open { brk = true }
        if !buy && r[c].close < lo && r[c].close < r[c].open { brk = true }
        var k = ""
        if bounce && s.aiSetups.contains("B") { k += "B" }
        if liq && s.aiSetups.contains("Q") { k += "Q" }
        if swing && s.aiSetups.contains("N") { k += "N" }
        if brk && s.aiSetups.contains("K") { k += "K" }
        return k
    }

    /// AiVoteAction: 10 simple rules on the AI timeframe, needs InpAiVotePct of them (70 % = 7 of 10).
    static func aiVote(_ closedAll: [GoldCandle], tf: Int, m: AnalyzeMarket, s: AnalyzeSettings) -> (action: Int, note: String, votes: Int) {
        let r = Array(closedAll.suffix(319))
        guard r.count >= 229 else { return (0, "", 0) }
        let k = r.count - 1
        var e9 = r[0].close, e21 = r[0].close, e50 = r[0].close, e200 = r[0].close
        var m12 = r[0].close, m26 = r[0].close, sig = 0.0
        for i in 1...k {
            let c = r[i].close
            e9 += (2.0 / 10.0) * (c - e9); e21 += (2.0 / 22.0) * (c - e21)
            e50 += (2.0 / 51.0) * (c - e50); e200 += (2.0 / 201.0) * (c - e200)
            m12 += (2.0 / 13.0) * (c - m12); m26 += (2.0 / 27.0) * (c - m26)
            let macd = m12 - m26
            if i == 1 { sig = macd } else { sig += (2.0 / 10.0) * (macd - sig) }
        }
        let hist = (m12 - m26) - sig
        var ag = 0.0, al = 0.0
        for i in 1...14 { let d = r[i].close - r[i - 1].close; if d > 0 { ag += d } else { al -= d } }
        ag /= 14; al /= 14
        for i in 15...k {
            let d = r[i].close - r[i - 1].close
            ag = (ag * 13 + (d > 0 ? d : 0)) / 14; al = (al * 13 + (d < 0 ? -d : 0)) / 14
        }
        let rsi = al <= 0 ? 100.0 : 100.0 - 100.0 / (1.0 + ag / al)
        let close = r[k].close, open = r[k].open
        var buys = 0, sells = 0
        if let t50 = emaLastClosed(m, aiTrendTF(tf), 50), let t200 = emaLastClosed(m, aiTrendTF(tf), 200), t50 > 0, t200 > 0 {
            if t50 > t200 { buys += 1 } else if t50 < t200 { sells += 1 }
        }
        if e50 > e200 { buys += 1 } else if e50 < e200 { sells += 1 }
        if close > e50 { buys += 1 } else if close < e50 { sells += 1 }
        if close > e200 { buys += 1 } else if close < e200 { sells += 1 }
        if e9 > e21 { buys += 1 } else if e9 < e21 { sells += 1 }
        if rsi > 50 && rsi < 72 { buys += 1 } else if rsi < 50 && rsi > 28 { sells += 1 }
        if hist > 0 { buys += 1 } else if hist < 0 { sells += 1 }
        if let a = E.adxFull(closedAll, period: 14) { if a.plus > a.minus { buys += 1 } else if a.plus < a.minus { sells += 1 } }
        if close > open { buys += 1 } else if close < open { sells += 1 }
        var hh = -1.0e9, ll = 1.0e9
        for i in (k - 3)..<k { hh = max(hh, r[i].high); ll = min(ll, r[i].low) }
        if close > hh { buys += 1 } else if close < ll { sells += 1 }
        let pct = min(max(s.aiVotePct, 60), 100)
        let need = Int((Double(pct) / 10.0 - 0.0001).rounded(.up))
        let note = "vote \(buys)B/\(sells)S need \(need)/10"
        if buys >= need && buys > sells && rsi < 75 { return (1, note, buys) }
        if sells >= need && sells > buys && rsi > 25 { return (-1, note, sells) }
        return (0, note, max(buys, sells))
    }

    static func aiImpulseAgainst(_ closed: [GoldCandle], buy: Bool) -> Bool {
        let r = Array(closed.suffix(19))
        guard r.count >= 9 else { return false }
        let c = r.count - 1
        let a = pairsAtrLast(r, 14)
        guard a > 0, c >= 5 else { return false }
        let net = r[c].close - r[c - 5].close
        return buy ? net < -2.0 * a : net > 2.0 * a
    }

    static func aiWatcher(_ closed: [GoldCandle], tf: Int, m: AnalyzeMarket, s: AnalyzeSettings) -> AnalyzeCall {
        let name = AnalyzeTF.label(tf)
        guard closed.count >= 60, let last = closed.last else { return .wait("Needs 60 closed \(name) candles") }
        var nyCal = Calendar(identifier: .gregorian)
        nyCal.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        if nyCal.component(.hour, from: closeTime(last, tf)) == 17 { return .wait("17:00-18:00 New York gold pause") }
        let adx = E.adxFull(closed, period: 14)?.adx ?? 0
        if adx < 20 { return .wait(String(format: "No signal, ADX %.1f < 20", adx)) }
        let bk = aiKinds(closed, tf: tf, buy: true, s: s), sk = aiKinds(closed, tf: tf, buy: false, s: s)
        var buyOk = !bk.isEmpty, sellOk = !sk.isEmpty
        var voteNote = "", voteUsed = false, conf: Int? = nil
        if buyOk == sellOk {
            let v = aiVote(closed, tf: tf, m: m, s: s)
            voteNote = v.note
            conf = v.votes * 10
            if v.action > 0 { buyOk = true; sellOk = false; voteUsed = true }
            if v.action < 0 { buyOk = false; sellOk = true; voteUsed = true }
        }
        if buyOk == sellOk {
            return .wait("No signal (\(buyOk ? "both sides" : "no preferred setup")), ADX \(Int(adx))" + (voteNote.isEmpty ? "" : " | " + voteNote))
        }
        let buy = buyOk
        let kinds = voteUsed ? "V" : (buy ? bk : sk)
        let modeNames: [Character: String] = ["B": "Bounce", "Q": "Liquidity sweep", "N": "Normal swing", "K": "Breakout", "V": "Vote"]
        let mode = modeNames[kinds.first ?? "V"] ?? "Setup"
        var reason = "[\(kinds.prefix(1)) \(mode)] \(name) rules, ADX \(Int(adx))" + (voteUsed ? " | " + voteNote : "")
        // AIRequireTrendAgree: next higher timeframe EMA 50/200 (4H uses its own)
        let ttf = aiTrendTF(tf)
        let t50 = emaLastClosed(m, ttf, 50) ?? 0, t200 = emaLastClosed(m, ttf, 200) ?? 0
        let have = t50 > 0 && t200 > 0
        if (buy && !(have && t50 > t200)) || (!buy && !(have && t50 < t200)) {
            return .wait("\(buy ? "LONG" : "SHORT") skipped: trend disagreement (\(AnalyzeTF.label(ttf)) EMA 50/200)")
        }
        // AiTrendAllows: H1 + M30 EMA 50/200, impulse filter, liquidity-sweep exception
        let h50 = emaLastClosed(m, 60, 50), h200 = emaLastClosed(m, 60, 200)
        let m50 = emaLastClosed(m, 30, 50), m200 = emaLastClosed(m, 30, 200)
        let price = last.close
        var up = false, down = false
        if let a = h50, let b = h200, let c = m50, let d = m200 {
            down = a < b && c < d && price < c; up = a > b && c > d && price > c
        } else if let a = h50, let b = h200 {
            down = a < b && price < a; up = a > b && price > a
        } else if let c = m50, let d = m200 {
            down = c < d && price < c; up = c > d && price > c
        }
        let sweep = aiSweep(closed, buy)
        if buy && down && !sweep { return .wait("LONG blocked: counter-trend vs H1/M30 down") }
        if !buy && up && !sweep { return .wait("SHORT blocked: counter-trend vs H1/M30 up") }
        if aiImpulseAgainst(closed, buy: buy) && !sweep { return .wait("\(buy ? "LONG" : "SHORT") blocked: momentum / impulse against it") }
        // SL 1.2 ATR / TP 2.0 ATR of this timeframe, clamped per timeframe (gold)
        let atr = pairsAtrLast(Array(closed.suffix(299)), 14)
        var slD = 3.0, tpD = 4.5
        if atr > 0 {
            let cl = aiClamps(tf)
            slD = max(2.0, min(cl.sl, 1.2 * atr)); tpD = max(3.0, min(cl.tp, 2.0 * atr))
        }
        reason += String(format: " · SL 1.2 ATR $%.1f, TP 2 ATR $%.1f", slD, tpD)
        return .signal(buy ? 1 : -1, entry: r2(price), sl: r2(buy ? price - slD : price + slD), tp: r2(buy ? price + tpD : price - tpD),
                       reason: reason, confidence: conf)
    }
}


/// 3.2.40: the Analyze chart's setup selector. "all" shows every active setup; otherwise only the picked one (strategy raw value).
/// "" = never chosen: the first active setup is shown (not All). The last choice is remembered; a pick that is no longer active falls back to the first.
enum AnalyzeSetupPick {
    static let all = "all"
    static func effective(stored: String, ids: [String]) -> String {
        guard let first = ids.first else { return all }
        if stored == all { return all }
        return ids.contains(stored) ? stored : first
    }
    /// The ids drawn on the chart for a pick.
    static func visible(_ ids: [String], pick: String) -> [String] { pick == all ? ids : ids.filter { $0 == pick } }
    /// Chip label: "1 Fade 3h" or "3 Tokyo 30-min follow · watch".
    static func chip(_ n: Int, _ name: String, watch: Bool) -> String { String(n) + " " + name + (watch ? " · watch" : "") }
}
