import Foundation

// MARK: - Six simple strategies (app 3.2.34). PURE rules shared by the live engine and the daily backtest.
// Each one: signal on a CLOSED bar of its timeframe (5M / 15M / 30M / 1H / 4H), market entry, stop = ATR(14) x multiple
// (min $2, max = the timeframe cap), target = R:R x stop, no trade in the 17:00-18:00 New York gold pause, own order tag,
// own ON/OFF switch (OFF by default), cooldown in bars. Defaults below were picked on the XM GOLD M5 export
// (2025-07-03 .. 2026-11-25): first 2/3 to choose, last 1/3 to check (tests/backtest/RESULT.txt).

enum NewStrategy: String, CaseIterable, Identifiable {
    case rsiCross = "ns_rsi"
    case volumeSpike = "ns_volume"
    case momentum = "ns_momentum"
    case simpleBreakout = "ns_breakout"
    case emaTrend = "ns_trend"
    case ema9 = "ns_ema9"
    // 4.0.0 BACKTEST PICKS (tags 0 6 7 8 9 O Y Z): rules from the fresh 2023-2026 XM backtest (BACKTEST_PICKS.md).
    case trendMove = "ns_move"          // $30-$50 trend move: breakout with the EMA50/200 trend, fixed $ stop and target   (tag 6)
    case hlLh = "ns_hllh"               // Higher-low buy / lower-high sell (market structure)                                (tag 7)
    case insideBar = "ns_inside"        // Inside-bar breakout with the EMA50 trend                                            (tag 8)
    case engulfing = "ns_engulf"        // Engulfing candle with the EMA50 trend                                               (tag 9)
    case orderBlock = "ns_ob"           // Buy-side / sell-side order block retest                                             (tag O)
    case stretch = "ns_stretch"         // Market stretch: price far from EMA20, snap back to it                               (tag Z)
    case srBounce = "ns_srbounce"       // Support / resistance bounce ("gambling scalp")                                      (tag Y)
    case trendEMA = "ns_ema50100"       // EMA 50/100 trend cross                                                              (tag 0)
    case rsiFade = "ns_rsifade"         // High win-rate RSI fade: RSI(14) < 15 BUY / > 85 SELL, small target, wide stop       (tag U)
    case pullScalp = "ns_pullscalp"     // Pullback scalp: EMA21 pullback / Bollinger snap-back / EMA9 pullback                 (tag T, reused: EMA Trend was removed in 3.2.39)
    case asiaSweep = "ns_asiasweep"   // Asia Sweep: the early-Asia range (gold open -> 04:00 Dubai) swept and reclaimed, 04:00-11:00 Dubai  (tag 2, reused: Structure 30M was removed in 3.2.39)
    case momThrust = "ns_thrust"        // Momentum thrust: RSI 60/40 cross / 10-candle burst > 2 ATR                           (tag I, reused: RSI cross was removed in 3.2.39)
    // 3.2.39: RSI cross (I) and EMA Trend (T) removed: not listed, not polled, never traded (cases kept for old saved data).
    static var allCases: [NewStrategy] { [.volumeSpike, .momentum, .simpleBreakout, .ema9] + picks }
    /// 4.0.0: the Backtest Picks, best first. Each fires on a closed candle and enters at once (no confirmation candle), like the backtest.
    static let picks: [NewStrategy] = [.trendMove, .hlLh, .asiaSweep, .insideBar, .trendEMA, .orderBlock, .stretch, .momThrust, .pullScalp, .engulfing, .rsiFade, .srBounce]

    /// 4.0.0: versions of one pick (picker on its card, saved per pick). Changing it starts a fresh setup memory; re-run the backtest.
    var variants: [String] {
        switch self {
        case .trendEMA: return ["EMA 50/100", "EMA 50/200", "EMA 20/50", "EMA 9/50", "EMA 9/21"]
        case .stretch: return ["Target EMA20", "Target halfway"]
        case .engulfing: return ["Engulfing", "Pin bar"]
        case .srBounce: return ["Bounce", "Breakout"]
        case .pullScalp: return ["EMA21 pullback", "Bollinger snap-back", "EMA9 pullback"]
        case .momThrust: return ["RSI 60/40", "10-candle burst"]
        default: return []
        }
    }
    var variantKey: String { rawValue + "_variant" }
    var variant: Int {
        let v = UserDefaults.standard.integer(forKey: variantKey)
        return v >= 0 && v < max(1, variants.count) ? v : 0
    }
    /// The settings the live engine, Analyze and the backtest use: the defaults plus the chosen version.
    var liveParams: NewStrategyParams {
        var p = defaults
        p.variant = variant
        switch (self, p.variant) {
        case (.trendEMA, 1): p.p1 = 50; p.p2 = 200
        case (.trendEMA, 2): p.p1 = 20; p.p2 = 50
        case (.trendEMA, 3): p.p1 = 9; p.p2 = 50
        case (.trendEMA, 4): p.p1 = 9; p.p2 = 21
        case (.stretch, 1): p.p2 = 1
        case (.srBounce, 1): p.slATR = 1.0; p.rr = 2.0
        case (.pullScalp, 1): p.p1 = 2.5; p.slATR = 1.5; p.rr = 0          // target = the middle band
        case (.pullScalp, 2): p.slATR = 1.5; p.rr = 2.0
        case (.momThrust, 1): p.slATR = 2.0; p.rr = 2.5
        default: break
        }
        return p
    }

    var isPick: Bool { Self.picks.contains(self) }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rsiCross: return "RSI"
        case .volumeSpike: return "Volume"
        case .momentum: return "Momentum"
        case .simpleBreakout: return "Simple Breakout"
        case .emaTrend: return "Trend"
        case .ema9: return "EMA 9 Cross"
        case .trendMove: return "$30-$50 Trend Move"
        case .hlLh: return "Higher-Low / Lower-High"
        case .insideBar: return "Inside-Bar Breakout"
        case .engulfing: return "Engulfing Candle"
        case .orderBlock: return "Order Block (BSL / SSL)"
        case .stretch: return "Market Stretch"
        case .srBounce: return "S/R Bounce Scalp"
        case .trendEMA: return "Trend EMA 50/100"
        case .rsiFade: return "RSI Fade (high win rate)"
        case .pullScalp: return "Pullback Scalp"
        case .momThrust: return "Momentum Thrust"
        case .asiaSweep: return "Asia Sweep (04:00-11:00 Dubai)"
        }
    }

    /// MT5 order tag (comment XAUGoldPro-<tag>). Not used by any other strategy: N S B P E G H A X L F R (and AI setup keys Q K).
    var tag: String {
        switch self {
        case .rsiCross: return "I"
        case .volumeSpike: return "V"
        case .momentum: return "M"
        case .simpleBreakout: return "D"
        case .emaTrend: return "T"
        case .ema9: return "C"
        case .trendMove: return "6"
        case .hlLh: return "7"
        case .insideBar: return "8"
        case .engulfing: return "9"
        case .orderBlock: return "O"
        case .stretch: return "Z"
        case .srBounce: return "Y"
        case .trendEMA: return "0"
        case .rsiFade: return "U"
        case .pullScalp: return "T"
        case .momThrust: return "I"
        case .asiaSweep: return "2"
        }
    }

    var summary: String {
        switch self {
        case .rsiCross: return "RSI(14) crosses back up through 30 (BUY) or back down through 70 (SELL); the next closed candle must confirm (still past the level, candle in the direction)."
        case .volumeSpike: return "A candle with tick volume at least 1.8x its 20-candle average and a body of at least half its range (first spike only); the next candle must close beyond it in the same direction."
        case .momentum: return "Rate of change over 10 candles crosses above +0.60% (BUY) or below -0.60% (SELL); the next candle must still be beyond it with a candle in the direction."
        case .simpleBreakout: return "First close above the highest high (BUY) or below the lowest low (SELL) of the previous 40 candles; the next candle must close still beyond that level, in the direction, with the EMA50 trend agreeing."
        case .emaTrend: return "EMA 20 crosses EMA 50 (up = BUY, down = SELL); the next candle must keep the cross and close beyond the cross candle."
        case .ema9: return "EMA 9 crosses EMA 21 (up = BUY, down = SELL); the next candle must keep the cross and close beyond the cross candle."
        case .trendMove: return "Close above the high of the last 50 candles while EMA50 > EMA200 and price > EMA50 = BUY (mirror = SELL). Fixed $20 stop, $40 target: built to catch a $30-$50 gold move."
        case .hlLh: return "A new swing low (3 candles each side) forms ABOVE the previous one while the last swing high is also higher = BUY (higher low). Mirror: lower high = SELL. Stop just beyond that swing, target 3R."
        case .insideBar: return "A candle inside the previous candle's range, then a close above it (BUY) or below it (SELL), with the EMA50 trend. Stop beyond the breakout candle, target 2R."
        case .engulfing: return "A candle whose body engulfs the previous opposite candle, with the EMA50 trend. Stop beyond the candle, target 2R."
        case .orderBlock: return "A strong candle (body > 1.5 ATR) breaks the last swing high: the last bearish candle before it is a buy-side order block. BUY when price comes back into it and closes above its low (mirror = sell-side). Stop beyond the block, target 3R."
        case .stretch: return "Price more than 3 ATR below EMA20 and a green candle = BUY back to EMA20 (mirror = SELL). Stop 1.5 ATR, target = the EMA20 at the signal."
        case .srBounce: return "Price tags the last swing low (support) and closes back above it with a green candle = BUY (mirror at resistance). Stop just beyond the level, target 2R. LOST money in the backtest: keep the backtest gate ON."
        case .trendEMA: return "EMA 50 crosses EMA 100 (up = BUY, down = SELL). Stop 2.5 ATR, target 3R."
        case .rsiFade: return "RSI(14) below 15 = BUY, above 85 = SELL (fade the extreme). Target 1 ATR, stop 2 ATR: wins often, but one loss eats two wins."
        case .pullScalp: return "EMA21 pullback: EMA21 > EMA50, a candle dips to EMA21 and closes green above it = BUY. Bollinger: a close back inside the 2.5-sigma band, target the middle band. EMA9 pullback: EMA9 > EMA21, dip to EMA9, green close. Mirrors = SELL."
        case .asiaSweep: return "Range = high and low from the gold open (about 02:00-03:00 Dubai) to 04:00 Dubai. From 04:00 to 11:00 a candle wicks ABOVE the range high and closes back below it as a red candle = SELL; wicks BELOW the range low and closes back above it as a green candle = BUY. First sweep of each side per day only. Stop beyond the wick + 0.1 ATR, target 3R."
        case .momThrust: return "RSI 60/40: RSI(14) crosses above 60 with price above EMA50 = BUY (below 40 under EMA50 = SELL). Burst: the last 10 candles moved more than 2 ATR, candle in the direction, with the EMA50 side."
        }
    }

    /// 4.0.0: grade and numbers from the fresh XM backtest (settings picked on the first 70%, scored on the last 30% = unseen data).
    var study: String {
        switch self {
        case .trendMove: return "A · Strong. Unseen data: 1H PF 1.57 (204 trades), 4H 1.74, 30M 1.30, 15M 1.28. All 72 settings tested made money."
        case .hlLh: return "A · Strong. Unseen data 1H: PF 1.27 (215 trades), profitable 4 of 4 years. Break-even at +1R helped (PF 1.37)."
        case .insideBar: return "B · Promising. Unseen data 30M: PF 1.13 (548 trades)."
        case .trendEMA: return "B · Promising. Unseen data 1H: PF 1.78 but only 41 trades (stop 2.5 ATR, 3R). Few signals."
        case .orderBlock: return "C · Mixed. Unseen data 15M: PF 1.25 (171 trades) but the picking period lost (PF 0.86)."
        case .stretch: return "C · Mixed. Unseen data 15M: PF 1.31 (113 trades); last 3 months weak."
        case .engulfing: return "C · Coin-flip. Unseen data 15M: PF 1.11 (1,419 trades)."
        case .srBounce: return "D · Loses. Unseen data 15M: PF 0.94; every 1M/5M S/R scalp lost after the spread."
        case .rsiFade: return "C · Mixed. 15M unseen: 77% wins, PF 1.62 but only 43 trades (picking period PF 1.07). 1M / 5M versions lost."
        case .pullScalp: return "C · Coin-flip. EMA21 pullback 15M unseen PF 1.05; Bollinger lost on every timeframe; EMA9 pullback 1H PF 1.08. All 1M / 5M versions lost."
        case .asiaSweep: return "A · Strong on 30M (04:00-11:00 test). Unseen data: PF 1.30 closing at 11:00 (245 trades, 37% wins), 1.39 holding (240); all 4 settings made money. 15M lost (PF 0.84-0.90), 5M flat: use 30M."
        case .momThrust: return "C · Mixed. RSI 60/40 30M unseen PF 1.13, 15M 1.11; burst 1H 1.04, 5M 1.11. Weak in the picking period."
        default: return ""
        }
    }
    var grade: String { study.isEmpty ? "" : String(study.prefix(1)) }
    /// 4.0.0: the stop / target line on the card (the simple strategies show "Stop x ATR · target R").
    var stopText: String {
        switch self {
        case .trendMove: return "Stop $20 · target $40 (fixed) · default 1H"
        case .hlLh: return "Stop beyond the swing + 0.2 ATR (0.3-4 ATR) · target 3R · default 1H"
        case .insideBar: return "Stop beyond the candle + 0.1 ATR · target 2R · default 30M"
        case .engulfing: return "Stop beyond the candle + 0.1 ATR · target 2R · default 15M"
        case .orderBlock: return "Stop beyond the block + 0.2 ATR (0.3-5 ATR) · target 3R · default 15M"
        case .stretch: return "Stop 1.5 ATR · target EMA20 · default 15M"
        case .srBounce: return "Stop beyond the level + 0.25 ATR · target 2R · default 15M"
        case .trendEMA: return "Stop 2.5 ATR · target 3R · default 1H"
        case .rsiFade: return "Stop 2 ATR · target 1 ATR · default 15M"
        case .pullScalp: return "EMA21: stop 1.5 ATR, target 1.5 ATR · Bollinger: stop 1.5 ATR, target middle band · EMA9: stop 1.5 ATR, 2R · default 15M"
        case .momThrust: return "Stop 2 ATR · target 2.5R · default 30M"
        case .asiaSweep: return "Stop beyond the wick + 0.1 ATR (0.3-5 ATR) · target 3R · default 30M · 04:00-11:00 Dubai, close at 11:00"
        default: return ""
        }
    }

    // UserDefaults keys
    var onKey: String { rawValue + "_on" }          // OFF by default
    var tfKey: String { rawValue + "_tf" }
    var beKey: String { rawValue + "_be" }          // 4.0.0 Backtest Picks: break-even switch (default = defaults.beR > 0)

    // Picked on the XM GOLD M5 export 2025-07-03 .. 2026-11-25 for the CONFIRMED rules (watching -> confirmed) with the live 10-minute
    // feed delay modelled: first 2/3 to choose, last 1/3 to check; the setting kept per strategy is the best-by-train one that also
    // held up in the check period (PF choose / check, trades choose / check; tests/backtest/RESULT.txt):
    //   RSI      1H, RSI 14 30/70, 1.5 ATR, 2R, all hours   PF 1.32 / 1.10  (69 / 39)  the weakest: no setting is clearly profitable
    //   Volume   1H, 1.8x average, body 50%, 2.5 ATR, 3R    PF 1.86 / 1.39  (44 / 15)
    //   Momentum 1H, ROC 10 > 0.60%, 2.5 ATR, 1.5R, all hrs PF 1.97 / 1.52  (100 / 55)
    //   Breakout 30M, 40 candles, 1.5 ATR, 2R, all hours    PF 1.65 / 1.09  (169 / 88)
    //   Trend    15M, EMA 20/50, 2.5 ATR, 3R, session       PF 1.53 / 1.23  (72 / 38)
    //   EMA 9    1H, EMA 9/21, 2.5 ATR, 3R, all hours       PF 1.54 / 1.26  (62 / 24)
    var defaults: NewStrategyParams {
        switch self {
        case .rsiCross:      return NewStrategyParams(p1: 14, p2: 30, slATR: 1.5, rr: 2.0, cooldownBars: 3, sessionOnly: false, defaultTF: 60)
        case .volumeSpike:   return NewStrategyParams(p1: 1.8, p2: 0.5, slATR: 2.5, rr: 3.0, cooldownBars: 3, sessionOnly: false, defaultTF: 60)
        case .momentum:      return NewStrategyParams(p1: 10, p2: 0.6, slATR: 2.5, rr: 1.5, cooldownBars: 3, sessionOnly: false, defaultTF: 60)
        case .simpleBreakout:return NewStrategyParams(p1: 40, p2: 0, slATR: 1.5, rr: 2.0, cooldownBars: 3, sessionOnly: false, defaultTF: 30)
        case .emaTrend:      return NewStrategyParams(p1: 20, p2: 50, slATR: 2.5, rr: 3.0, cooldownBars: 3, sessionOnly: true, defaultTF: 15)
        case .ema9:          return NewStrategyParams(p1: 9, p2: 21, slATR: 2.5, rr: 3.0, cooldownBars: 3, sessionOnly: false, defaultTF: 60)
        // 4.0.0 Backtest Picks: instant = the signal candle's close is the entry (no confirmation candle), one setup at a time.
        case .trendMove:     return NewStrategyParams(p1: 50, p2: 20, slATR: 0, rr: 2.0, cooldownBars: 1, sessionOnly: false, defaultTF: 60, instant: true)
        case .hlLh:          return NewStrategyParams(p1: 3, p2: 1, slATR: 0.2, rr: 3.0, cooldownBars: 1, sessionOnly: false, defaultTF: 60, beR: 1.0, instant: true)
        case .insideBar:     return NewStrategyParams(p1: 0, p2: 0, slATR: 0.1, rr: 2.0, cooldownBars: 1, sessionOnly: false, defaultTF: 30, instant: true, trendFilter: true)
        case .engulfing:     return NewStrategyParams(p1: 0, p2: 0, slATR: 0.1, rr: 2.0, cooldownBars: 1, sessionOnly: false, defaultTF: 15, instant: true, trendFilter: true)
        case .orderBlock:    return NewStrategyParams(p1: 5, p2: 1.5, slATR: 0.2, rr: 3.0, cooldownBars: 1, sessionOnly: false, defaultTF: 15, instant: true, trendFilter: true)
        case .stretch:       return NewStrategyParams(p1: 3.0, p2: 0, slATR: 1.5, rr: 0, cooldownBars: 1, sessionOnly: false, defaultTF: 15, instant: true)
        case .srBounce:      return NewStrategyParams(p1: 10, p2: 0, slATR: 0.25, rr: 2.0, cooldownBars: 1, sessionOnly: false, defaultTF: 15, instant: true)
        case .trendEMA:      return NewStrategyParams(p1: 50, p2: 100, slATR: 2.5, rr: 3.0, cooldownBars: 1, sessionOnly: false, defaultTF: 60, instant: true)
        case .rsiFade:       return NewStrategyParams(p1: 14, p2: 15, slATR: 2.0, rr: 0.5, cooldownBars: 1, sessionOnly: false, defaultTF: 15, instant: true)
        case .pullScalp:     return NewStrategyParams(p1: 0, p2: 0, slATR: 1.5, rr: 1.0, cooldownBars: 1, sessionOnly: false, defaultTF: 15, instant: true)
        case .momThrust:     return NewStrategyParams(p1: 0, p2: 0, slATR: 2.0, rr: 2.5, cooldownBars: 1, sessionOnly: false, defaultTF: 30, instant: true)
        case .asiaSweep:     return NewStrategyParams(p1: 0, p2: 0, slATR: 0.1, rr: 3.0, cooldownBars: 1, sessionOnly: false, defaultTF: 30, instant: true)
        }
    }
}

struct NewStrategyParams: Equatable {
    var p1: Double            // RSI period / volume multiple / ROC length / channel length / fast EMA / fast EMA
    var p2: Double            // RSI low level (high = 100 - p2) / min body share of range / ROC threshold % / - / slow EMA / slow EMA
    var slATR: Double         // stop = ATR(14) x slATR
    var rr: Double            // target = stop x rr
    var cooldownBars: Int     // bars after a signal before the next one
    var sessionOnly: Bool     // only 11:00-21:59 Dubai (signal candle close)
    var defaultTF: Int
    var beR: Double = 0       // breakeven after +beR x stop (0 = off)
    var confirm = true        // 3.2.34: WATCHING -> CONFIRMED (next closed candle must confirm); false = the old "fire on the trigger candle"
    var transitionOnly = true // fire only on the transition (first spike / first break), not while the condition merely stays true
    var instant = false       // 4.0.0 Backtest Picks: issue the signal on the trigger candle itself (Confirmation kind "instant")
    var trendFilter = false   // 4.0.0 Backtest Picks: BUY only above EMA50, SELL only below
    var variant = 0           // 4.0.0 Backtest Picks: the version picked on the card (NewStrategy.variants)
}

struct NewSignal {
    let side: Int             // +1 BUY, -1 SELL
    let close: Double
    let barOpen: Date
    let atr: Double
    let risk: Double          // stop distance $
    let reason: String
    var level = 0.0           // channel level that was broken (Simple Breakout), for the confirmation
    var tpDist = 0.0          // 4.0.0: target distance $ when it is not risk x rr (fixed $ target, target at EMA20); 0 = risk x rr
}

enum NewStrategies {
    static let timeframes = [5, 15, 30, 60, 240]
    static let windowBars = 300
    /// 3.2.35: the app now reads these strategies from the EA's XM MT5 candles (ABARS), which arrive within a few minutes of the
    /// candle close (before 3.2.35 they came from Yahoo GC=F futures candles, about 10 minutes late and $10-25 above XM).
    /// The backtest still enters at the first M5 open 10 minutes after the close: the conservative assumption stays.
    static let liveDelay: TimeInterval = 600
    /// Yahoo interval + range per timeframe (4H = 60m resampled to 4 hours).
    static func yahooSource(tf: Int) -> (interval: String, range: String, barSeconds: Double) {
        switch tf {
        case 5: return ("5m", "5d", 300)
        case 15: return ("15m", "1mo", 900)
        case 30: return ("30m", "1mo", 1800)
        default: return ("60m", "3mo", 3600)
        }
    }
    static let minRisk = 2.0

    /// Largest stop ($) per timeframe; a wider ATR stop skips the signal.
    static func riskCap(tf: Int) -> Double {
        switch tf {
        case ..<10: return 30
        case ..<20: return 50
        case ..<45: return 80
        case ..<120: return 120
        default: return 200
        }
    }

    static func dubaiHour(_ d: Date) -> Int { SmallTrend.dubaiHour(d) }

    static func rsiSeries(_ c: [Double], _ period: Int) -> [Double] {
        let n = c.count
        var out = [Double](repeating: .nan, count: n)
        guard n > period else { return out }
        var g = 0.0, l = 0.0
        for i in 1...period { let d = c[i] - c[i - 1]; if d >= 0 { g += d } else { l -= d } }
        g /= Double(period); l /= Double(period)
        out[period] = l == 0 ? (g == 0 ? 50 : 100) : 100 - 100 / (1 + g / l)
        if n > period + 1 {
            for i in (period + 1)..<n {
                let d = c[i] - c[i - 1]
                g = (g * Double(period - 1) + max(d, 0)) / Double(period)
                l = (l * Double(period - 1) + max(-d, 0)) / Double(period)
                out[i] = l == 0 ? (g == 0 ? 50 : 100) : 100 - 100 / (1 + g / l)
            }
        }
        return out
    }

    /// Evaluates the LAST bar of `bars` (closed bars of timeframe tf, oldest first). nil = no signal.
    static func evaluate(_ st: NewStrategy, bars: [GoldCandle], tf: Int, params p: NewStrategyParams, now: Date) -> NewSignal? {
        let n = bars.count
        guard n >= 60, let last = bars.last else { return nil }
        let closeTime = last.time.addingTimeInterval(Double(tf) * 60)
        if GoldMath.goldMarketScheduledClosed(closeTime) { return nil }
        if p.sessionOnly {
            let h = dubaiHour(closeTime)
            guard h >= 11 && h <= 21 else { return nil }
        }
        let atrs = SmallTrend.atrSeries(bars)
        let atr = atrs[n - 1]
        guard atr.isFinite, atr > 0 else { return nil }
        let c = bars.map(\.close)
        var side = 0
        var reason = ""
        var level = 0.0
        var riskOverride: Double? = nil      // 4.0.0 picks: structural / fixed $ stop instead of ATR x slATR
        var tpOverride: Double? = nil        // 4.0.0 picks: fixed $ target / target at EMA20
        let isGreen = last.close > last.open, isRed = last.close < last.open
        switch st {
        case .rsiCross:
            let r = rsiSeries(c, max(2, Int(p.p1)))
            let a = r[n - 2], b = r[n - 1]
            guard a.isFinite, b.isFinite else { return nil }
            let lo = p.p2, hi = 100 - p.p2
            if a < lo && b >= lo { side = 1; reason = String(format: "RSI %.0f -> %.0f, back above %.0f", a, b, lo) }
            else if a > hi && b <= hi { side = -1; reason = String(format: "RSI %.0f -> %.0f, back below %.0f", a, b, hi) }
        case .volumeSpike:
            let vols = bars.map(\.volume)
            let avg = vols[(n - 21)..<(n - 1)].reduce(0, +) / 20
            let rng = last.high - last.low
            guard avg > 0, rng > 0 else { return nil }
            let body = abs(last.close - last.open)
            if last.volume >= p.p1 * avg && body >= p.p2 * rng {
                side = last.close > last.open ? 1 : (last.close < last.open ? -1 : 0)
                reason = String(format: "volume %.1fx the 20-candle average, body %.0f%% of the range", last.volume / avg, body / rng * 100)
                // transition only: the candle before must not already have been a spike in the same direction
                let pv = bars[n - 2]
                let pavg = vols[(n - 22)..<(n - 2)].reduce(0, +) / 20
                let prng = pv.high - pv.low
                if p.transitionOnly, pavg > 0, prng > 0, pv.volume >= p.p1 * pavg, abs(pv.close - pv.open) >= p.p2 * prng,
                   (pv.close > pv.open ? 1 : (pv.close < pv.open ? -1 : 0)) == side { side = 0 }
            }
        case .momentum:
            let L = max(1, Int(p.p1))
            guard n > L + 1 else { return nil }
            let roc = (c[n - 1] - c[n - 1 - L]) / c[n - 1 - L] * 100
            let prev = (c[n - 2] - c[n - 2 - L]) / c[n - 2 - L] * 100
            if (!p.transitionOnly || prev < p.p2) && roc >= p.p2 { side = 1 } else if (!p.transitionOnly || prev > -p.p2) && roc <= -p.p2 { side = -1 }
            reason = String(format: "%d-candle rate of change %+.2f%% (threshold %.2f%%)", L, roc, p.p2)
        case .simpleBreakout:
            let N = max(2, Int(p.p1))
            guard n > N + 2 else { return nil }
            let hi = bars[(n - 1 - N)..<(n - 1)].map(\.high).max()!, lo = bars[(n - 1 - N)..<(n - 1)].map(\.low).min()!
            let phi = bars[(n - 2 - N)..<(n - 2)].map(\.high).max()!, plo = bars[(n - 2 - N)..<(n - 2)].map(\.low).min()!
            if last.close > hi && (!p.transitionOnly || c[n - 2] <= phi) { side = 1; level = hi; reason = String(format: "close above the %d-candle high %.2f", N, hi) }
            else if last.close < lo && (!p.transitionOnly || c[n - 2] >= plo) { side = -1; level = lo; reason = String(format: "close below the %d-candle low %.2f", N, lo) }
        case .emaTrend, .ema9:
            let f = GoldMath.emaSeries(c, period: max(1, Int(p.p1))), s = GoldMath.emaSeries(c, period: max(2, Int(p.p2)))
            let up = f[n - 2] <= s[n - 2] && f[n - 1] > s[n - 1]
            let dn = f[n - 2] >= s[n - 2] && f[n - 1] < s[n - 1]
            if up { side = 1 } else if dn { side = -1 }
            reason = String(format: "EMA %d crossed %@ EMA %d", Int(p.p1), up ? "above" : "below", Int(p.p2))

        // MARK: 4.0.0 Backtest Picks (same rules as backtest/strategies.py, evaluated on the last closed candle)
        case .trendMove:
            let N = max(5, Int(p.p1))
            guard n > N + 2 else { return nil }
            let e50 = GoldMath.emaSeries(c, period: 50), e200 = GoldMath.emaSeries(c, period: 200)
            let hi = bars[(n - 1 - N)..<(n - 1)].map(\.high).max()!, lo = bars[(n - 1 - N)..<(n - 1)].map(\.low).min()!
            let up = e50[n - 1] > e200[n - 1] && last.close > e50[n - 1]
            let dn = e50[n - 1] < e200[n - 1] && last.close < e50[n - 1]
            if up && last.close > hi { side = 1; reason = String(format: "close above the %d-candle high %.2f, EMA50 > EMA200", N, hi) }
            else if dn && last.close < lo { side = -1; reason = String(format: "close below the %d-candle low %.2f, EMA50 < EMA200", N, lo) }
            riskOverride = max(1, p.p2)
            tpOverride = max(1, p.p2) * max(0.5, p.rr)
        case .hlLh:
            let sw = swingSeries(bars, k: max(1, Int(p.p1)))
            let i = n - 1
            let lsh = sw.lastHigh[i], psh = sw.prevHigh[i], lsl = sw.lastLow[i], psl = sw.prevLow[i]
            var L = sw.newLow[i] && lsl.isFinite && psl.isFinite && lsl > psl
            var S = sw.newHigh[i] && lsh.isFinite && psh.isFinite && lsh < psh
            if p.p2 > 0.5 {          // needs the other swing to agree too (HH + HL up, LH + LL down)
                L = L && lsh.isFinite && psh.isFinite && lsh > psh
                S = S && lsl.isFinite && psl.isFinite && lsl < psl
            }
            if L { side = 1; riskOverride = last.close - lsl + p.slATR * atr
                   reason = String(format: "higher low %.2f confirmed (previous %.2f), higher high", lsl, psl) }
            else if S { side = -1; riskOverride = lsh - last.close + p.slATR * atr
                   reason = String(format: "lower high %.2f confirmed (previous %.2f), lower low", lsh, psh) }
            if let r = riskOverride { riskOverride = min(max(r, 0.3 * atr), 4 * atr) }
        case .insideBar:
            let m = bars[n - 3], ib = bars[n - 2]
            let inside = ib.high < m.high && ib.low > m.low
            var L = inside && last.close > ib.high, S = inside && last.close < ib.low
            if p.trendFilter { let e50 = GoldMath.emaSeries(c, period: 50); L = L && last.close > e50[n - 1]; S = S && last.close < e50[n - 1] }
            if L { side = 1; riskOverride = last.close - last.low + p.slATR * atr; reason = String(format: "inside-bar breakout above %.2f", ib.high) }
            else if S { side = -1; riskOverride = last.high - last.close + p.slATR * atr; reason = String(format: "inside-bar breakout below %.2f", ib.low) }
            if let r = riskOverride { riskOverride = max(r, 0.3 * atr) }
        case .engulfing:
            let pv = bars[n - 2]
            let body = abs(last.close - last.open), pbody = abs(pv.close - pv.open)
            var L = pv.close < pv.open && isGreen && last.open <= pv.close && last.close >= pv.open && body > pbody
            var S = pv.close > pv.open && isRed && last.open >= pv.close && last.close <= pv.open && body > pbody
            if p.variant == 1 {      // pin bar: a long wick (>= 2x the body and >= 60% of a candle bigger than 0.5 ATR)
                let rng = last.high - last.low
                let lw = min(last.open, last.close) - last.low, uw = last.high - max(last.open, last.close)
                L = lw >= 2 * body && lw >= 0.6 * rng && rng > 0.5 * atr
                S = uw >= 2 * body && uw >= 0.6 * rng && rng > 0.5 * atr
            }
            if p.trendFilter { let e50 = GoldMath.emaSeries(c, period: 50); L = L && last.close > e50[n - 1]; S = S && last.close < e50[n - 1] }
            let pat = p.variant == 1 ? "pin bar" : "engulfing"
            if L { side = 1; riskOverride = last.close - last.low + p.slATR * atr; reason = "bullish \(pat) with the EMA50 trend" }
            else if S { side = -1; riskOverride = last.high - last.close + p.slATR * atr; reason = "bearish \(pat) with the EMA50 trend" }
            if let r = riskOverride { riskOverride = max(r, 0.3 * atr) }
        case .orderBlock:
            guard let ob = orderBlockSignal(bars, atrs: atrs, k: max(1, Int(p.p1)), impulse: p.p2, buffer: p.slATR, trend: p.trendFilter) else { break }
            side = ob.side
            riskOverride = min(max(ob.risk, 0.3 * atr), 5 * atr)
            reason = String(format: "%@ order block retest %.2f-%.2f", ob.side > 0 ? "buy-side" : "sell-side", ob.lo, ob.hi)
        case .stretch:
            let e20 = GoldMath.emaSeries(c, period: 20)
            let z = (last.close - e20[n - 1]) / atr
            if z < -p.p1 && isGreen { side = 1 } else if z > p.p1 && isRed { side = -1 }
            if side != 0 {
                let d = abs(last.close - e20[n - 1])
                tpOverride = p.p2 > 0.5 ? max(0.5 * d, 0.3 * atr) : max(d, 0.3 * atr)
                reason = String(format: "stretched %.1f ATR from EMA20 %.2f, %@ candle", abs(z), e20[n - 1], side > 0 ? "green" : "red")
            }
        case .srBounce:
            let sw = swingSeries(bars, k: max(1, Int(p.p1)))
            let i = n - 1
            let sup = sw.lastLow[i], res = sw.lastHigh[i]
            if p.variant == 1 {      // breakout: first close through the last swing high (BUY) / low (SELL); stop slATR x ATR
                let pres = sw.lastHigh[i - 1], psup = sw.lastLow[i - 1]
                if res.isFinite && pres.isFinite && last.close > res && c[n - 2] <= pres { side = 1; reason = String(format: "breakout above resistance %.2f", res) }
                else if sup.isFinite && psup.isFinite && last.close < sup && c[n - 2] >= psup { side = -1; reason = String(format: "breakdown below support %.2f", sup) }
                if side != 0 { riskOverride = max(p.slATR * atr, 0.3 * atr) }
                break
            }
            let L = sup.isFinite && last.low <= sup + 0.1 * atr && last.close > sup && isGreen
            let S = res.isFinite && last.high >= res - 0.1 * atr && last.close < res && isRed
            if L { side = 1; riskOverride = last.close - (sup - p.slATR * atr); reason = String(format: "bounce off support %.2f", sup) }
            else if S { side = -1; riskOverride = (res + p.slATR * atr) - last.close; reason = String(format: "rejected at resistance %.2f", res) }
            if let r = riskOverride { riskOverride = max(r, 0.3 * atr) }
        case .trendEMA:
            let f = GoldMath.emaSeries(c, period: max(2, Int(p.p1))), s2 = GoldMath.emaSeries(c, period: max(3, Int(p.p2)))
            if f[n - 2] <= s2[n - 2] && f[n - 1] > s2[n - 1] { side = 1 } else if f[n - 2] >= s2[n - 2] && f[n - 1] < s2[n - 1] { side = -1 }
            reason = String(format: "EMA %d crossed %@ EMA %d", Int(p.p1), side > 0 ? "above" : "below", Int(p.p2))
        case .pullScalp:
            if p.variant == 1 {      // Bollinger(20, p1 sigma) snap-back: close back inside the band, target the middle band
                guard n > 22 else { return nil }
                func band(_ end: Int) -> (m: Double, sd: Double) {
                    let w = c[(end - 19)...end]
                    let m = w.reduce(0, +) / 20
                    let v = w.reduce(0.0) { $0 + ($1 - m) * ($1 - m) } / 19
                    return (m, v.squareRoot())
                }
                let k = p.p1 > 0 ? p.p1 : 2.5
                let b1 = band(n - 1), b0 = band(n - 2)
                if c[n - 2] < b0.m - k * b0.sd && last.close > b1.m - k * b1.sd && isGreen { side = 1 }
                else if c[n - 2] > b0.m + k * b0.sd && last.close < b1.m + k * b1.sd && isRed { side = -1 }
                if side != 0 {
                    tpOverride = max(abs(b1.m - last.close), 0.3 * atr)
                    reason = String(format: "close back inside the %.1f-sigma Bollinger band, target the middle %.2f", k, b1.m)
                }
            } else {
                let fast = GoldMath.emaSeries(c, period: p.variant == 2 ? 9 : 21), slow = GoldMath.emaSeries(c, period: p.variant == 2 ? 21 : 50)
                let f = fast[n - 1], sl = slow[n - 1]
                let upTrend = f > sl && (p.variant == 2 || last.close > sl), dnTrend = f < sl && (p.variant == 2 || last.close < sl)
                if upTrend && last.low <= f && last.close > f && isGreen { side = 1 }
                else if dnTrend && last.high >= f && last.close < f && isRed { side = -1 }
                reason = String(format: "pullback to EMA%d %.2f in the trend", p.variant == 2 ? 9 : 21, f)
            }
        case .momThrust:
            let e50 = GoldMath.emaSeries(c, period: 50)
            if p.variant == 1 {      // 10-candle burst bigger than 2 ATR, candle in the direction, EMA50 side
                guard n > 12 else { return nil }
                let roc = last.close - c[n - 11]
                if roc > 2 * atr && isGreen && last.close > e50[n - 1] { side = 1 }
                else if roc < -2 * atr && isRed && last.close < e50[n - 1] { side = -1 }
                reason = String(format: "10-candle move %+.2f (> 2 ATR)", roc)
            } else {                 // RSI(14) crosses 60 up above EMA50 / 40 down below EMA50
                let r = rsiSeries(c, 14)
                let a = r[n - 2], b = r[n - 1]
                guard a.isFinite, b.isFinite else { return nil }
                if b > 60 && a <= 60 && last.close > e50[n - 1] { side = 1 } else if b < 40 && a >= 40 && last.close < e50[n - 1] { side = -1 }
                reason = String(format: "RSI(14) %.0f -> %.0f with the EMA50 side", a, b)
            }
        case .asiaSweep:
            guard let sw = asiaSweepSignal(bars, tf: tf, atr: atr, buffer: p.slATR) else { break }
            side = sw.side
            riskOverride = min(max(sw.risk, 0.3 * atr), 5 * atr)
            reason = String(format: "%@ the early-Asia range %@ %.2f, closed back inside", sw.side > 0 ? "swept below" : "swept above",
                            sw.side > 0 ? "low" : "high", sw.side > 0 ? sw.lo : sw.hi)
        case .rsiFade:
            let r = rsiSeries(c, max(2, Int(p.p1)))[n - 1]
            guard r.isFinite else { return nil }
            if r < p.p2 { side = 1 } else if r > 100 - p.p2 { side = -1 }
            reason = String(format: "RSI(%d) %.0f, fading the extreme", Int(p.p1), r)
        }
        guard side != 0 else { return nil }
        var risk = riskOverride ?? atr * p.slATR
        guard risk.isFinite else { return nil }
        if risk < minRisk { risk = minRisk }
        if risk > riskCap(tf: tf) { return nil }
        var tpd = 0.0
        if let t = tpOverride, t.isFinite, t > 0 { tpd = t }
        return NewSignal(side: side, close: last.close, barOpen: last.time, atr: atr, risk: risk, reason: reason, level: level, tpDist: tpd)
    }

    /// 4.0.0: fractal swings (k candles each side) inside `bars`, as known at each candle: a swing at j is confirmed at j + k.
    /// lastHigh[i] / prevHigh[i] = the last two confirmed swing highs at candle i (nan = none yet); newHigh[i] = one was confirmed at i.
    struct SwingSeries {
        var lastHigh: [Double], prevHigh: [Double], lastLow: [Double], prevLow: [Double]
        var newHigh: [Bool], newLow: [Bool]
    }
    static func swingSeries(_ bars: [GoldCandle], k: Int) -> SwingSeries {
        let n = bars.count
        var out = SwingSeries(lastHigh: [Double](repeating: .nan, count: n), prevHigh: [Double](repeating: .nan, count: n),
                              lastLow: [Double](repeating: .nan, count: n), prevLow: [Double](repeating: .nan, count: n),
                              newHigh: [Bool](repeating: false, count: n), newLow: [Bool](repeating: false, count: n))
        guard n > 2 * k else { return out }
        var lh = Double.nan, ph = Double.nan, ll = Double.nan, pl = Double.nan
        for i in 0..<n {
            let j = i - k                      // the candle that can be confirmed now
            if j >= k {
                var isH = true, isL = true
                for t in (j - k)...(j + k) {
                    if bars[t].high > bars[j].high { isH = false }
                    if bars[t].low < bars[j].low { isL = false }
                }
                if isH { ph = lh; lh = bars[j].high; out.newHigh[i] = true }
                if isL { pl = ll; ll = bars[j].low; out.newLow[i] = true }
            }
            out.lastHigh[i] = lh; out.prevHigh[i] = ph; out.lastLow[i] = ll; out.prevLow[i] = pl
        }
        return out
    }

    /// 4.0.0 order block: replays the window from the start. A bullish block = the last bearish candle (within 5 candles) before a
    /// bullish candle with body > impulse x ATR that closes above the last confirmed swing high. A BUY fires when a later candle
    /// trades into the block (low <= block high) and closes above its low (and above EMA50 with the trend filter). Each block is used
    /// once and dies after 100 candles or a close beyond it. Mirror for bearish blocks. Returns the signal of the LAST candle only.
    static func orderBlockSignal(_ bars: [GoldCandle], atrs: [Double], k: Int, impulse: Double, buffer: Double, trend: Bool)
        -> (side: Int, risk: Double, lo: Double, hi: Double)? {
        let n = bars.count
        guard n > 20 else { return nil }
        let sw = swingSeries(bars, k: k)
        let e50 = GoldMath.emaSeries(bars.map(\.close), period: 50)
        var bull: (lo: Double, hi: Double, born: Int)? = nil
        var bear: (lo: Double, hi: Double, born: Int)? = nil
        let valid = 100
        for i in 6..<n {
            let b = bars[i], a = atrs[i]
            var sig = 0
            var risk = 0.0, zlo = 0.0, zhi = 0.0
            if let z = bull {
                if i - z.born > valid || b.close < z.lo { bull = nil }
                else if i > z.born && b.low <= z.hi && b.close > z.lo && (!trend || b.close > e50[i]) {
                    sig = 1; risk = b.close - z.lo + buffer * a; zlo = z.lo; zhi = z.hi; bull = nil
                }
            }
            if sig == 0, let z = bear {
                if i - z.born > valid || b.close > z.hi { bear = nil }
                else if i > z.born && b.high >= z.lo && b.close < z.hi && (!trend || b.close < e50[i]) {
                    sig = -1; risk = z.hi - b.close + buffer * a; zlo = z.lo; zhi = z.hi; bear = nil
                }
            }
            if i == n - 1 {
                if sig != 0 && risk.isFinite { return (side: sig, risk: risk, lo: zlo, hi: zhi) }
                return nil
            }
            guard a.isFinite, a > 0 else { continue }
            let body = abs(b.close - b.open)
            let psh = sw.lastHigh[i - 1], psl = sw.lastLow[i - 1]
            if b.close > b.open && body > impulse * a && psh.isFinite && b.close > psh {
                for j in stride(from: i - 1, through: i - 5, by: -1) where bars[j].close < bars[j].open { bull = (bars[j].low, bars[j].high, i); break }
            }
            if b.close < b.open && body > impulse * a && psl.isFinite && b.close < psl {
                for j in stride(from: i - 1, through: i - 5, by: -1) where bars[j].close > bars[j].open { bear = (bars[j].low, bars[j].high, i); break }
            }
        }
        return nil
    }

    /// 4.4.0 Asia Sweep (exactly as the 04:00-11:00 Dubai research, tests/picks/ref.py mirrors it). XM server time = New York + 7 h.
    /// Range = candles of the same server day that open before 04:00 Dubai (and before 12:00 server, so the late-evening candles of that
    /// server day never count). The LAST candle must open at 04:00 Dubai or later and close before 11:00 Dubai; it wicks beyond the
    /// range and closes back inside with a candle in the direction, and no earlier candle of that day (from 04:00) did the same on that side.
    static func asiaSweepSignal(_ bars: [GoldCandle], tf: Int, atr: Double, buffer: Double) -> (side: Int, risk: Double, lo: Double, hi: Double)? {
        guard tf <= 60, bars.count > 2, let last = bars.last else { return nil }
        let ny = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600)!
        func serverLocal(_ t: TimeInterval) -> Double { t + Double(ny.secondsFromGMT(for: Date(timeIntervalSince1970: t))) + 7 * 3600 }
        func dubaiMin(_ t: TimeInterval) -> Int { Int(((t + 4 * 3600).truncatingRemainder(dividingBy: 86400) + 86400).truncatingRemainder(dividingBy: 86400) / 60) }
        let t0 = last.time.timeIntervalSince1970
        let open0 = dubaiMin(t0)
        guard open0 >= 240, open0 + tf < 660 else { return nil }
        let day = (serverLocal(t0) / 86400).rounded(.down)
        var hi = -Double.infinity, lo = Double.infinity
        var sameDay: [Int] = []
        for j in 0..<bars.count {
            let t = bars[j].time.timeIntervalSince1970
            let sl = serverLocal(t)
            guard (sl / 86400).rounded(.down) == day else { continue }
            let srvHour = Int(sl.truncatingRemainder(dividingBy: 86400) / 3600)
            let dm = dubaiMin(t)
            if dm < 240 && srvHour < 12 { hi = max(hi, bars[j].high); lo = min(lo, bars[j].low) }
            else if dm >= 240 { sameDay.append(j) }
        }
        guard hi.isFinite, lo.isFinite, hi > lo else { return nil }
        func sellAt(_ b: GoldCandle) -> Bool { b.high > hi && b.close < hi && b.close < b.open }
        func buyAt(_ b: GoldCandle) -> Bool { b.low < lo && b.close > lo && b.close > b.open }
        let n = bars.count
        let earlier = sameDay.filter { $0 < n - 1 }
        if buyAt(last) && !earlier.contains(where: { buyAt(bars[$0]) }) {
            return (1, last.close - last.low + buffer * atr, lo, hi)
        }
        if sellAt(last) && !earlier.contains(where: { sellAt(bars[$0]) }) {
            return (-1, last.high - last.close + buffer * atr, lo, hi)
        }
        return nil
    }

    static func cooldownBlocked(barOpen: TimeInterval, last: TimeInterval, tf: Int, params p: NewStrategyParams) -> Bool {
        guard last > 0 else { return false }
        return (barOpen - last) / (Double(tf) * 60) < Double(max(1, p.cooldownBars)) - 0.001
    }

    /// How long a confirmed setup stays active when neither SL nor TP is reached (same as the app's trade tracking).
    static let setupExpiry: TimeInterval = 24 * 3600

    /// The strategy's trigger -> the confirmation kind it needs (see Confirmation.check).
    static func pendingTrigger(_ st: NewStrategy, _ sig: NewSignal, params p: NewStrategyParams) -> PendingTrigger {
        let tpDist = sig.tpDist > 0 ? sig.tpDist : sig.risk * (p.rr > 0 ? p.rr : 1)
        var t = PendingTrigger(side: sig.side, barOpen: sig.barOpen.timeIntervalSince1970, close: sig.close, riskDist: sig.risk, tpDist: tpDist,
                               kind: "follow", note: sig.reason)
        switch st {
        case .rsiCross: t.kind = "rsi"; t.p1 = p.p1; t.p2 = p.p2
        case .volumeSpike: t.kind = "follow"
        case .momentum: t.kind = "roc"; t.p1 = p.p1; t.p2 = p.p2
        case .simpleBreakout: t.kind = "hold"; t.level = sig.level
        case .emaTrend, .ema9: t.kind = "ema"; t.p1 = p.p1; t.p2 = p.p2
        case .trendMove, .hlLh, .insideBar, .engulfing, .orderBlock, .stretch, .srBounce, .trendEMA, .rsiFade, .pullScalp, .momThrust, .asiaSweep:
            t.kind = p.instant ? "instant" : "follow"     // 4.0.0 picks: the signal candle is the entry (as in the backtest)
        }
        return t
    }

    /// The signal the live engine, the Analyze tab and the backtest all use (3.2.34). `mem` is the caller's per-strategy memory.
    /// confirm ON: trigger on candle i (watching) -> candle i+1 confirms -> ONE signal on i+1 (entry = its close, stop / target
    /// distances from the trigger), then nothing new until that signal's SL / TP / 24 h expiry. confirm OFF: the old behaviour
    /// (a signal on the trigger candle, cooldown only).
    static func confirm(_ st: NewStrategy, bars: [GoldCandle], tf: Int, params p: NewStrategyParams, now: Date,
                        mem: inout ConfirmMemory) -> NewSignal? {
        guard let last = bars.last else { return nil }
        let sig = evaluate(st, bars: bars, tf: tf, params: p, now: now)
        let barOpen = last.time.timeIntervalSince1970
        if !p.confirm {
            guard let s = sig, barOpen > mem.lastTrigger else { return nil }
            if cooldownBlocked(barOpen: barOpen, last: mem.lastTrigger, tf: tf, params: p) { return nil }
            mem.lastTrigger = barOpen
            return s
        }
        let trig = sig.map { pendingTrigger(st, $0, params: p) }
        guard let iss = Confirmation.step(&mem, bars: bars, barSec: Double(tf) * 60, key: "\(st.rawValue)|\(tf)", expirySec: setupExpiry,
                                          cooldownBars: p.cooldownBars, newTrigger: trig) else { return nil }
        let atr = SmallTrend.atrSeries(bars).last ?? 0
        return NewSignal(side: iss.side, close: iss.entry, barOpen: last.time, atr: atr, risk: abs(iss.entry - iss.sl), reason: iss.reason,
                         tpDist: abs(iss.tp - iss.entry))
    }

    /// 4.0.0: tpDist > 0 = that target distance (fixed $ / EMA20 target of the picks, or the confirmed signal's own); else risk x rr.
    static func levels(side: Int, entry: Double, risk: Double, params p: NewStrategyParams, tpDist: Double = 0) -> (sl: Double, tp: Double) {
        let td = tpDist > 0 ? tpDist : risk * (p.rr > 0 ? p.rr : 1)
        let sl = ((entry - Double(side) * risk) * 100).rounded() / 100
        let tp = ((entry + Double(side) * td) * 100).rounded() / 100
        return (sl, tp)
    }
}
