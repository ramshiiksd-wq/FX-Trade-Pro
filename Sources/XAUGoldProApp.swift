import SwiftUI
import WebKit
import UserNotifications
import ActivityKit
import AVFoundation
import BackgroundTasks
import UIKit
import CryptoKit
import Charts

/// Adds the ntfy access token (paid plan) to a request that goes to the webhook / chart-topic server.
/// Does nothing when no token is set, and never sends the token to any other host.
func applyNtfyAuth(_ req: inout URLRequest) {
    let d = UserDefaults.standard
    let tok = (d.string(forKey: "ntfy_access_token") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !tok.isEmpty, let host = req.url?.host?.lowercased() else { return }
    let hooks = [d.string(forKey: "mt5_webhook_url") ?? "", d.string(forKey: "mt5_stream_url") ?? ""]
    let hosts = hooks.compactMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() }
    guard hosts.contains(host) else { return }
    req.setValue("Bearer " + tok, forHTTPHeaderField: "Authorization")
}

struct SignalLog: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var time: String
    var timeframe: String
    var signal: String
    var price: String
    var detail: String
    var symbol: String = ""
    var side: String = ""
    var lot: Double = 0
    var sl: Double = 0
    var tp: Double = 0
    var tag: String = ""
    var source: String = ""
}

struct MT5ExecutionLog: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var time: String
    var side: String
    var symbol: String
    var lot: Double
    var entry: Double
    var sl: Double
    var tp: Double
    var status: String
    var tag: String = ""
    var source: String = ""
}

struct MT5OpenPosition: Identifiable {
    let id: String
    let symbol: String
    let type: String
    let volume: Double
    let openPrice: Double
    let currentPrice: Double
    let profit: Double
    let sl: Double
    let tp: Double
}

// SNIPER-RULES: moved to SniperRules.swift in 3.2.34 (pure, shared with the daily backtest)

// MARK: - XM GOLD24-7 stream from the MT5 bridge (PRICE / BARS messages on the same ntfy topic)
// BARS:  {"source":"MT5","type":"BARS","symbol":"GOLD24-7","tf":60,"t0":<gmt unix>,"bid":..,"ask":..,"t":..,"b":[[min offset,o,h,l,c],...]}
// PRICE: {"source":"MT5","type":"PRICE","symbol":"GOLD24-7","bid":..,"ask":..,"t":<gmt unix>}
struct BridgeStreamUpdate {
    var lastId: String? = nil
    var bid: Double = 0
    var ask: Double = 0
    var priceTime: Double = 0
    var bars: [GoldCandle] = []
    var chunks: [BridgeSeriesChunk] = []      // TFB: M5/M15/M30/H1 closed bars for GOLD24-7 signals, in message order
}

// TFB: {"source":"MT5","type":"TFB","symbol":"GOLD24-7","full":0/1,"cad":min,"bid":..,"ask":..,"t":..,
//       "s":[{"tf":min,"t0":<gmt unix>,"p0":cents,"u":1,"q":[d,h,l,c,...],"g":[index,steps,...]},...]}
// q per bar in cents: d = open - previous close, h = high - open, l = open - low, c = close - open.
struct BridgeSeriesChunk {
    let tf: Int
    let bars: [GoldCandle]
    let full: Bool
}

enum BridgeStream {
    // Parses one ntfy "/json?poll=1" response (one JSON object per line).
    static func parse(_ text: String, symbolPrefix: String) -> BridgeStreamUpdate {
        var u = BridgeStreamUpdate()
        let want = symbolPrefix.uppercased()
        for line in text.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  (obj["event"] as? String) == "message" else { continue }
            if let id = obj["id"] as? String { u.lastId = id }
            guard let msg = obj["message"] as? String,
                  let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any],
                  (m["source"] as? String) == "MT5",
                  let type = m["type"] as? String,
                  let sym = m["symbol"] as? String, sym.uppercased().hasPrefix(want) else { continue }
            let t = (m["t"] as? NSNumber)?.doubleValue ?? 0
            if let bid = (m["bid"] as? NSNumber)?.doubleValue, let ask = (m["ask"] as? NSNumber)?.doubleValue,
               bid > 0, ask >= bid, t >= u.priceTime {
                u.bid = bid; u.ask = ask; u.priceTime = t
            }
            if type == "TFB", let list = m["s"] as? [[String: Any]] {
                let full = ((m["full"] as? NSNumber)?.intValue ?? 0) == 1
                for s in list {
                    if let (tf, bars) = decodeSeries(s) { u.chunks.append(BridgeSeriesChunk(tf: tf, bars: bars, full: full)) }
                }
            }
            if type == "BARS", let t0 = (m["t0"] as? NSNumber)?.doubleValue, let rows = m["b"] as? [[NSNumber]] {
                let tf = (m["tf"] as? NSNumber)?.doubleValue ?? 60
                for r in rows where r.count >= 5 {
                    u.bars.append(GoldCandle(time: Date(timeIntervalSince1970: t0 + r[0].doubleValue * tf),
                                             open: r[1].doubleValue, high: r[2].doubleValue,
                                             low: r[3].doubleValue, close: r[4].doubleValue, volume: 1))
                }
            }
        }
        return u
    }

    static func decodeSeries(_ s: [String: Any]) -> (Int, [GoldCandle])? {
        guard let tf = (s["tf"] as? NSNumber)?.intValue, tf > 0,
              let t0 = (s["t0"] as? NSNumber)?.doubleValue,
              let p0 = (s["p0"] as? NSNumber)?.doubleValue,
              let q = s["q"] as? [NSNumber], q.count >= 4 else { return nil }
        let g = (s["g"] as? [NSNumber]) ?? []
        let unit = max((s["u"] as? NSNumber)?.doubleValue ?? 1, 1)    // 1 = cents, 10 = 10 cents
        var steps: [Int: Double] = [:]
        var i = 0
        while i + 1 < g.count { steps[g[i].intValue] = g[i + 1].doubleValue; i += 2 }
        var out: [GoldCandle] = []
        var t = t0
        var prevClose = p0
        for k in 0..<(q.count / 4) {
            if k > 0 { t += Double(tf * 60) * (steps[k] ?? 1) }
            let o = k == 0 ? p0 : prevClose + q[4 * k].doubleValue
            let h = o + q[4 * k + 1].doubleValue
            let l = o - q[4 * k + 2].doubleValue
            let c = o + q[4 * k + 3].doubleValue
            out.append(GoldCandle(time: Date(timeIntervalSince1970: t), open: o * unit / 100, high: h * unit / 100, low: l * unit / 100, close: c * unit / 100, volume: 1))
            prevClose = c
        }
        return out.isEmpty ? nil : (tf, out)
    }

    // Merges closed bars (replace same minute, add new), then updates/creates the forming 1M bar from the bid.
    static func merge(_ series: [GoldCandle], bars: [GoldCandle], bid: Double, priceTime: Double) -> [GoldCandle] {
        var byTime: [TimeInterval: GoldCandle] = [:]
        for c in series { byTime[c.time.timeIntervalSince1970] = c }
        for c in bars { byTime[c.time.timeIntervalSince1970] = c }
        var out = byTime.values.sorted { $0.time < $1.time }
        if bid > 0 && priceTime > 0 {
            let minute = floor(priceTime / 60) * 60
            if let last = out.last, last.time.timeIntervalSince1970 == minute {
                out[out.count - 1].close = bid
                out[out.count - 1].high = max(last.high, bid)
                out[out.count - 1].low = min(last.low, bid)
            } else if out.last.map({ $0.time.timeIntervalSince1970 < minute }) ?? true {
                out.append(GoldCandle(time: Date(timeIntervalSince1970: minute), open: bid, high: bid, low: bid, close: bid, volume: 1))
            }
        }
        return Array(out.suffix(300))
    }
}

@main
struct XAUGoldProApp: App {
    @StateObject private var engine = RealtimeGoldEngine.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // FIX: BGTaskScheduler handlers must be registered before launch finishes, exactly once.
        // (Registering in .onAppear can crash, and onAppear can run more than once.)
        Theme.applyChrome()
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        RealtimeGoldEngine.registerBackgroundTasks()
        RealtimeGoldEngine.shared.scheduleBackgroundRefresh()
    }

    var body: some Scene {
        WindowGroup {
            MainTerminalView(engine: engine)
                .preferredColorScheme(.dark)
                .background(ThemedScreenBackground())
                .onAppear {
                    if !ProcessInfo.processInfo.arguments.contains("--fx-snapshot") {
                        engine.requestNotifications()
                    }
                    engine.startEngine()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .background {
                        engine.scheduleBackgroundRefresh()
                        if engine.keepAlive247 || engine.isAutoTradeEnabled {
                            engine.start247BackgroundGuard()
                        }
                        if engine.autoDynamicIsland {
                            engine.startOrUpdateDynamicIsland()
                        }
                    } else if newPhase == .active {
                        engine.refreshNotificationStatus()
                        engine.ensureStreamConnected()
                        Task { await engine.analyzeBackfillIfDue(foreground: true) }   // 3.2.36: refetch what was missed, do not just append the latest
                        BacktestModel.shared.autoRunIfDue(engine)                       // 3.2.40: the daily backtest refresh on app open (first foreground after 00:00 Dubai / 24 h old)
                    }
                }
        }
    }
}

class RealtimeGoldEngine: NSObject, ObservableObject {
    // One engine for the UI and for background tasks (BG handlers run before/without the UI).
    static let shared = RealtimeGoldEngine()

    // MARK: - Market & Price State
    @Published var paxgPrice: Double = 0
    @Published var spotPrice: Double = 0
    @Published var bidPrice: Double = 0
    @Published var askPrice: Double = 0
    @Published var sessionHigh: Double = 0
    @Published var sessionLow: Double = 0
    @Published var deltaValue: Double = 0
    @Published var deltaPercent: Double = 0
    @Published var lastTickTime: String = "--:--:--"
    @Published var isConnected: Bool = false

    @Published var selectedTimeframe: String = "15"
    @Published var candles: [GoldCandle] = []
    @Published var h1TrendBias: String = "SYNCING"
    @Published var m30ConfirmBias: String = "SYNCING"
    @Published var hasLoadedRealHistory: Bool = false

    // MARK: - Individual Rule ON/OFF Toggles (Persisted)
    @AppStorage("rule_h1_enabled") var ruleH1Enabled: Bool = true
    @AppStorage("rule_m15_enabled") var ruleM15Enabled: Bool = true
    @AppStorage("rule_ema20_enabled") var ruleEma20Enabled: Bool = true
    @AppStorage("rule_ema50_enabled") var ruleEma50Enabled: Bool = true
    @AppStorage("rule_ema200_enabled") var ruleEma200Enabled: Bool = true
    @AppStorage("rule_vwap_enabled") var ruleVwapEnabled: Bool = true
    @AppStorage("rule_rsi_enabled") var ruleRsiEnabled: Bool = true
    @AppStorage("rule_macd_enabled") var ruleMacdEnabled: Bool = true
    @AppStorage("rule_adx_enabled") var ruleAdxEnabled: Bool = true
    @AppStorage("rule_breakout_enabled") var ruleBreakoutEnabled: Bool = true

    // MARK: - Signal Engine State
    @Published var overallSignal: String = "ANALYZING"
    @Published var activeSignalTimeframe: String = "15M"
    @Published var buyVotes: Int = 0
    @Published var sellVotes: Int = 0
    @Published var activeRulesCount: Int = 10
    @Published var requiredVotesCount: Int = 7
    @AppStorage("signal_consensus_pct") var signalConsensusPct: Int = 65
    @Published var activeSessionBadge: String = "DUBAI SESSION"
    @Published var indicatorVotes: [IndicatorVote] = []
    @Published var tradePlanText: String = "Analyzing H1 + M15 + M5 structure..."
    @Published var liveSetupBias: String = "BUY"
    @Published var liveEntry: Double = 0
    @Published var liveSL: Double = 0
    @Published var liveTP1: Double = 0
    @Published var liveTP2: Double = 0
    @Published var signalHistory: [SignalLog] = []

    // MARK: - Background & Dynamic Island State
    @Published var keepAlive247: Bool = true
    @Published var autoDynamicIsland: Bool = true
    @Published var isIslandActive: Bool = false
    @Published var islandStatus: String = ""

    // MARK: - MetaTrader 5 (MT5) Connect & Auto-Trade State
    @AppStorage("mt5_server") var mt5Server: String = ""
    @AppStorage("mt5_login") var mt5Login: String = ""
    @AppStorage("mt5_password") var mt5Password: String = ""
    @AppStorage("mt5_api_token") var mt5ApiToken: String = ""
    @AppStorage("mt5_account_id") var mt5AccountId: String = ""
    @AppStorage("mt5_webhook_url") var mt5WebhookUrl: String = "https://ntfy.sh/5rsccyh0bvh8f3xp9agaov9ww8ts"
    @AppStorage("ntfy_access_token") var ntfyAccessToken: String = "tk_p5mr82htushskxc9piqd4z7vuenry"   // ntfy paid-plan access token (tk_...), sent as "Authorization: Bearer"
    @AppStorage("mt5_connection_mode") var mt5ConnectionMode: String = "Custom Webhook / EA"
    @AppStorage("mt5_symbol") var mt5Symbol: String = "GOLDmicro"
    @AppStorage("mt5_lot_size") var mt5LotSize: Double = 0.10
    // Separate lot + symbol memory per account (configured for GOLDmicro)
    @AppStorage("mt5_lot_demo") var lotDemo: Double = 0.10
    @AppStorage("mt5_lot_real") var lotReal: Double = 0.10
    @AppStorage("mt5_min_lot_demo") var minLotDemo: Double = 0.10   // GOLDmicro minimum is 0.10
    @AppStorage("mt5_min_lot_real") var minLotReal: Double = 0.10   // GOLDmicro (real): minimum is 0.10
    @AppStorage("mt5_symbol_demo") var symbolDemo: String = "GOLDmicro"
    @AppStorage("mt5_symbol_real") var symbolReal: String = "GOLDmicro"
    @AppStorage("mt5_tp_mode_v2") var mt5TpMode: String = "TP1"   // "TP1" or "TP2": one order, full lot, no splitting
    // LIMIT ENTRY: ON = the bridge places a pending LIMIT at the signal entry with the app's SL/TP (may not fill,
    // expires after the bridge's LimitExpiryMinutes). OFF = market order (as before). Sent as "entryType" on every order.
    @AppStorage("mt5_limit_entry") var useLimitEntry: Bool = false
    // 4.1.2 (bridge v3.50): limit settings sent with every LIMIT order (unsigned like tag / maxPositions)
    // 4.2.0: Limit entry per method (order tag), on each method's card. Not set = follows the Connect-tab "Limit Entry" switch.
    /// 4.2.0: smallest gold lot step for the Connect symbol: GOLDmicro 0.10 (0.10 = $0.10 per $1 move), GOLD / XAUUSD 0.01.
    var goldLotUnit: Double { mt5Symbol.uppercased().contains("MICRO") ? 0.10 : 0.01 }
    var goldLotPresets: [Double] { goldLotUnit >= 0.1 ? [0.10, 0.20, 0.30, 0.50, 1.00, 2.00] : [0.01, 0.05, 0.10, 0.20, 0.50, 1.00] }
    static func methodLimitKey(_ tag: String) -> String { "limit_entry_" + tag }
    func methodLimitOn(_ tag: String) -> Bool {
        let d = UserDefaults.standard, k = Self.methodLimitKey(tag)
        return (tag.isEmpty || d.object(forKey: k) == nil) ? useLimitEntry : d.bool(forKey: k)
    }
    /// Order tags of the app-side methods that have a per-method Limit entry switch.
    var limitMethodTags: [String] {
        var seen = Set<String>(), out = [String]()
        for m in BTMethod.allCases where !m.runsInEA && m.goldR == nil && m.tag != "?" { if seen.insert(m.tag).inserted { out.append(m.tag) } }
        return out
    }
    var limitMethodsOnCount: Int { limitMethodTags.filter { methodLimitOn($0) }.count }
    /// Connect-tab master switch: sets the default AND clears every per-method choice, so it really applies to all methods.
    func setLimitEntryAll(_ on: Bool) {
        objectWillChange.send()
        useLimitEntry = on
        let d = UserDefaults.standard
        for t in limitMethodTags { d.removeObject(forKey: Self.methodLimitKey(t)) }
    }
    func setMethodLimit(_ tag: String, _ on: Bool) {
        guard !tag.isEmpty else { return }
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: Self.methodLimitKey(tag))
    }
    // 4.3.0 (bridge v3.52): early cancel of an unfilled limit, each with its own ON / OFF
    @AppStorage("limit_cancel_run_on") var limitCancelRunOn: Bool = false
    @AppStorage("limit_cancel_run_usd") var limitCancelRunUSD: Double = 3.0
    @AppStorage("limit_cancel_opp_on") var limitCancelOppOn: Bool = false
    @AppStorage("mt5_limit_offset") var limitOffsetUSD: Double = 0.0      // $ better than the signal price (0 = at the signal price)
    @AppStorage("mt5_limit_expiry") var limitExpiryMin: Int = 15          // minutes before an unfilled limit is deleted
    @AppStorage("mt5_is_signed_in") var isMT5Connected: Bool = false
    @AppStorage("mt5_auto_trade_active") var isAutoTradeEnabled: Bool = false { didSet { if newsOn && oldValue != isAutoTradeEnabled { scheduleBridgeConfigPush() } } }   // 4.16.0: OFF disarms the EA news orders
    @AppStorage("mt5_account_type") var mt5AccountType: String = "REAL"      // "DEMO", "REAL" or "BOTH" (demo + real at the same time)
    @AppStorage("mt5_webhook_secret") var mt5WebhookSecret: String = "16h0c5sdauudyi5asiv1lxyv"      // shared with your EA (HMAC key)
    @AppStorage("mt5_stream_url") var mt5StreamUrl: String = ""             // GOLD24-7 chart topic ("" = same as webhook)
    // MASTER POWER: OFF = the app does nothing (no prices, signals, alerts, orders or bridge commands, any account).
    @AppStorage("master_power_on") var masterPowerOn: Bool = true
    @AppStorage("ai_watcher_enabled") var aiWatcherEnabled: Bool = false
    // Last-saved gold Strategy auto (was the Pairs GOLD card). Together with aiWatcherEnabled this is the gold master gate.
    @AppStorage("gold_strategy_enabled") var goldStrategyEnabled: Bool = false
    @AppStorage("ai_watcher_min_conf") var aiWatcherMinConf: Int = 80
    @AppStorage("ai_setup_normal") var aiSetupNormal: Bool = true
    @AppStorage("ai_setup_scalping") var aiSetupScalping: Bool = true
    @AppStorage("ai_setup_bounce") var aiSetupBounce: Bool = true
    @AppStorage("ai_setup_sniper") var aiSetupSniper: Bool = true
    @AppStorage("ai_setup_liquidity") var aiSetupLiquidity: Bool = true
    @AppStorage("ai_setup_breakout") var aiSetupBreakout: Bool = true

    var aiSetupsPayload: String {
        var tags: [String] = []
        if aiSetupNormal { tags.append("N") }
        if aiSetupScalping { tags.append("S") }
        if aiSetupBounce { tags.append("B") }
        if aiSetupSniper { tags.append("P") }
        if aiSetupLiquidity { tags.append("Q") }
        if aiSetupBreakout { tags.append("K") }
        // 3.2.17: an old mode that is switched ON (Scalping S, Bounce B, Sniper P) is always offered to the AI watcher too.
        if scalpMode && !tags.contains("S") { tags.append("S") }
        if bounceMode && !tags.contains("B") { tags.append("B") }
        if sniperMode && !tags.contains("P") { tags.append("P") }
        if normalMode && !tags.contains("N") { tags.append("N") }
        // PRO tab: every Pro strategy that is ON is also an allowed AI setup (I U T D W M C). Nothing is added while all are OFF.
        for p in ProStrategy.allCases where proEnabled(p) { tags.append(p.aiTag) }
        return tags.isEmpty ? "N" : tags.joined(separator: ",")
    }

    // MARK: - PRO tab (3.2.16): seven strategies, each with its own toggle. ALL default OFF.
    var proSilverBullet: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "pro_silver_bullet" switch is ignored
    var proUnicorn: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "pro_unicorn" switch is ignored
    var proTurtleSoup: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "pro_turtle_soup" switch is ignored
    var proAMD: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "pro_amd" switch is ignored
    var proWyckoff: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "pro_wyckoff" switch is ignored
    var proQM: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "pro_qm" switch is ignored
    var proSMC: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "pro_smc" switch is ignored
    @AppStorage("pro_rr") var proRR: Double = 2.0
    @AppStorage("max_pos_pro") var maxPosPro: Int = 1
    func proEnabled(_ p: ProStrategy) -> Bool {
        switch p {
        case .silverBullet: return proSilverBullet
        case .unicorn: return proUnicorn
        case .turtleSoup: return proTurtleSoup
        case .amd: return proAMD
        case .wyckoff: return proWyckoff
        case .qm: return proQM
        case .smc: return proSMC
        }
    }
    var proAnyEnabled: Bool { ProStrategy.allCases.contains { proEnabled($0) } }
    func setProEnabled(_ p: ProStrategy, _ on: Bool) {
        objectWillChange.send()
        switch p {
        case .silverBullet: proSilverBullet = on
        case .unicorn: proUnicorn = on
        case .turtleSoup: proTurtleSoup = on
        case .amd: proAMD = on
        case .wyckoff: proWyckoff = on
        case .qm: proQM = on
        case .smc: proSMC = on
        }
        proStatus[p.rawValue] = on ? "Waiting for the next closed \(p.timeframe) candle" : nil
        if on { lastProBarStamp = 0 }
        scheduleBridgeConfigPush()   // goldTrading + the AI setup list change with these toggles
    }
    func setProRR(_ v: Double) {
        objectWillChange.send()
        proRR = min(max((v * 10).rounded() / 10, 1.5), 3.0)
    }

    // MARK: - BREAKOUT mode (3.2.20, order tag "H"): Donchian 20 on a closed 5M / 15M / 30M bar. Default OFF.
    // Signals are computed in the app from its own M5 candles (the same feed the Pro tab uses, resampled), exactly like the other
    // app modes; the EA only receives a normal signed order with tag H. See BreakoutDonchian.swift for the rule.
    @AppStorage("breakout_mode_enabled") var breakoutMode: Bool = false
    @AppStorage("breakout_tf_min") var breakoutTFMin: Int = 30
    @AppStorage("breakout_max_stop") var breakoutMaxStop: Double = 0   // 0 = built-in cap (5M $30, 15M $50, 30M $80); otherwise your own cap in $
    @Published var breakoutStatus: String = ""
    private var lastBreakoutM5Stamp: TimeInterval = 0
    private var breakoutFiredKeys = Set<String>()
    var breakoutTF: Int { BreakoutDonchian.allowedTimeframes.contains(breakoutTFMin) ? breakoutTFMin : BreakoutDonchian.defaultTimeframe }
    func setBreakoutMode(_ on: Bool) {
        objectWillChange.send()
        breakoutMode = on
        breakoutStatus = on ? "Waiting for the next closed \(breakoutTF)M candle" : ""
        if on { lastBreakoutM5Stamp = 0 }
        scheduleBridgeConfigPush()   // goldTrading changes with this toggle
    }
    func setBreakoutTF(_ tf: Int) {
        objectWillChange.send()
        breakoutTFMin = BreakoutDonchian.allowedTimeframes.contains(tf) ? tf : BreakoutDonchian.defaultTimeframe
        if breakoutMode { breakoutStatus = "Waiting for the next closed \(breakoutTF)M candle"; lastBreakoutM5Stamp = 0 }
    }
    /// The M5 history feed (Pro) is needed by the Pro strategies, Breakout and Small Trend.
    var proFeedNeeded: Bool { proAnyEnabled || breakoutMode || smallTrendMode || levelBounceMode }

    // MARK: - SMALL TREND mode (3.2.23, order tag "E"): 5M + 15M EMA 20/50 trend agree, ADX >= 25, 10-bar swing break. Default OFF.
    // Computed in the app from the same closed M5 candles as Breakout / Pro (15M = resampled). It skips a signal while the 1H or the
    // 30M trend is AGAINST it. Alerts always; sends an order only while Auto Trade runs. See SmallTrend.swift for the exact rule.
    @AppStorage("small_trend_enabled") var smallTrendMode: Bool = false
    @AppStorage("small_trend_tf_min") var smallTrendTFMin: Int = 15
    @AppStorage("max_pos_small_trend") var maxPosSmallTrend: Int = 1   // 1-10, sent to the EA as the order's maxPositions
    @AppStorage("small_trend_limit") var smallTrendLimitEntry: Bool = false      // 3.2.25: pending limit at signal close - 0.5 x ATR instead of market
    @AppStorage("small_trend_limit_atr") var smallTrendLimitATR: Double = 0.5
    @AppStorage("small_trend_limit_bars") var smallTrendLimitBars: Int = 8
    @AppStorage("small_trend_be") var smallTrendBE: Bool = false                 // 3.2.25: +1R -> stop to entry +/- $0.30 (EA); tested worse
    @AppStorage("small_trend_trend") var smallTrendTrend: Bool = true            // 3.2.25: 1H/30M "not against" filter; off tested worse
    @Published var smallTrendStatus: String = ""
    private var lastSmallTrendM5Stamp: TimeInterval = 0
    private var smallTrendFiredKeys = Set<String>()
    private var smallTrendLastSignalBar: TimeInterval = 0
    var smallTrendTF: Int { SmallTrend.allowedTimeframes.contains(smallTrendTFMin) ? smallTrendTFMin : SmallTrend.defaultTimeframe }
    var smallTrendMaxPositions: Int { min(max(maxPosSmallTrend, 1), 10) }
    func setSmallTrendMode(_ on: Bool) {
        objectWillChange.send()
        smallTrendMode = on
        smallTrendStatus = on ? "Waiting for the next closed \(smallTrendTF)M candle" : ""
        if on { lastSmallTrendM5Stamp = 0 }
        scheduleBridgeConfigPush()   // goldTrading changes with this toggle
    }
    func setSmallTrendTF(_ tf: Int) {
        objectWillChange.send()
        smallTrendTFMin = SmallTrend.allowedTimeframes.contains(tf) ? tf : SmallTrend.defaultTimeframe
        smallTrendLastSignalBar = 0
        if smallTrendMode { smallTrendStatus = "Waiting for the next closed \(smallTrendTF)M candle"; lastSmallTrendM5Stamp = 0 }
    }
    var smallTrendLimitATRClamped: Double { min(max((smallTrendLimitATR * 4).rounded() / 4, 0.25), 1.0) }
    var smallTrendLimitBarsClamped: Int { min(max(smallTrendLimitBars, 2), 8) }
    func setSmallTrendLimitEntry(_ on: Bool) { objectWillChange.send(); smallTrendLimitEntry = on; scheduleBridgeConfigPush() }
    func setSmallTrendLimitATR(_ v: Double) { objectWillChange.send(); smallTrendLimitATR = min(max((v * 4).rounded() / 4, 0.25), 1.0); scheduleBridgeConfigPush() }
    func setSmallTrendLimitBars(_ v: Int) { objectWillChange.send(); smallTrendLimitBars = min(max(v, 2), 8); scheduleBridgeConfigPush() }
    func setSmallTrendBE(_ on: Bool) { objectWillChange.send(); smallTrendBE = on; scheduleBridgeConfigPush() }
    func setSmallTrendTrend(_ on: Bool) { objectWillChange.send(); smallTrendTrend = on; scheduleBridgeConfigPush() }
    func setSmallTrendMaxPositions(_ v: Int) {
        objectWillChange.send()
        maxPosSmallTrend = min(max(v, 1), 10)
    }

    // MARK: - LEVEL BOUNCE (3.2.24, order tag "G", bridge v3.37). Default OFF. The EA finds the signals on its own 5M / 15M bars and
    // places the orders (like the AI watcher); the app only sends the settings on AI_CONFIG and shows the nearest levels (display only).
    var levelBounceMode: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "level_bounce_enabled" switch is ignored
    @AppStorage("level_bounce_tf") var levelBounceTF: Int = 15            // 0 = 5M + 15M, 5, 15
    @AppStorage("level_bounce_exit") var levelBounceExitMode: Int = 0     // 0 = Structural 2R, 1 = Fixed $
    @AppStorage("level_bounce_sl") var levelBounceSL: Double = 4.0        // fixed mode, $1-10
    @AppStorage("level_bounce_tp") var levelBounceTP: Double = 4.0        // fixed mode, $1-10
    @AppStorage("level_bounce_be") var levelBounceBE: Bool = false
    @AppStorage("level_bounce_trend") var levelBounceTrend: Bool = true
    @AppStorage("level_bounce_limit") var levelBounceLimitEntry: Bool = false   // 3.2.25: limit back at the level after the rejection bar; tested worse than market
    @AppStorage("max_pos_level_bounce") var maxPosLevelBounce: Int = 1   // 1-10
    @AppStorage("level_bounce_lot") var levelBounceLotRaw: Double = 0     // 0 = follow the Connect lot
    // 4.1.0 LEVEL SCALPER (tag P, runs inside the EA, bridge v3.49): stop orders before unbroken highs / lows + fast trailing stop.
    // The app only switches it and sends the settings (AI_CONFIG sc* fields, unsigned like lb*); the EA trades and trails every 250 ms.
    // 4.10.0 AMD + iFVG (tag F, runs inside the EA, bridge v3.57): 15M accumulation -> sweep -> distribution, entry on the iFVG retest.
    @AppStorage("be_all_on") var beAllOn: Bool = true             // 4.15.0 (bridge v3.60): break-even at +R for app + Analyze trades
    @AppStorage("near_tp_lock") var nearLockOn: Bool = true       // 4.16.0 (bridge v3.61): 90% of the way to TP -> SL at +50% of the target
    @AppStorage("be_all_r") var beAllR: Double = 1.5              // 4.16.0: 1.5R (at +1R break-even cost 25% of the tested profit)
    // 4.16.0 NEWS tab (bridge v3.61, tag NW). Default OFF, demo only.
    @AppStorage("nw_on") var newsOn: Bool = false
    @AppStorage("nw_live") var newsLive: Bool = false
    @AppStorage("nw_dist") var newsDist: Double = 5
    @AppStorage("nw_sl") var newsSL: Double = 8
    @AppStorage("nw_rr") var newsRR: Double = 2
    @AppStorage("nw_lot") var newsLot: Double = 0                // 0 = Connect lot
    @AppStorage("nw_spread") var newsMaxSpread: Double = 1.0
    @AppStorage("nw_nfp") var newsNFP: Bool = true
    @AppStorage("nw_cpi") var newsCPI: Bool = true
    @AppStorage("nw_fomc") var newsFOMC: Bool = false            // lost in the test
    @AppStorage("nw_pce") var newsPCE: Bool = false              // not tested
    var newsKinds: Set<NewsKind> {
        var k = Set<NewsKind>()
        if newsNFP { k.insert(.nfp) }; if newsCPI { k.insert(.cpi) }; if newsFOMC { k.insert(.fomc) }; if newsPCE { k.insert(.pce) }
        return k
    }
    @AppStorage("af_on") var amdFvgOn: Bool = false
    @AppStorage("af_rr") var amdFvgRR: Double = 2.0
    @AppStorage("af_max_sl") var amdFvgMaxSL: Double = 20
    @AppStorage("af_lot") var amdFvgLot: Double = 0
    @AppStorage("af_max") var amdFvgMaxPos: Int = 1
    @AppStorage("af_htf") var amdFvgHtf: Bool = true
    @AppStorage("af_trend_tf") var amdFvgTrendTf: Int = 1        // 4.13.0 (bridge v3.59): 1 = 1H, 2 = 15M, 3 = 15M + 1H
    @AppStorage("af_only") var amdFvgOnly: Bool = false          // 4.11.0 (bridge v3.58): AMD + iFVG is the only entry strategy
    @AppStorage("af_live") var amdFvgLive: Bool = false          // false = demo account only (safe default)
    @AppStorage("sc_on") var scalperOn: Bool = false
    @AppStorage("sc_mode") var scalperMode: Int = 0              // 4.2.0 (bridge v3.51): 0 = STOP orders (breakout), 1 = LIMIT orders (fade at the level)
    @AppStorage("sc_tf") var scalperTF: Int = 30                 // 5, 15, 30, 60, 240, 1440, 0 = Mixed (15M + 1H + 4H)
    @AppStorage("sc_lot") var scalperLot: Double = 0             // 0 = the Connect lot
    @AppStorage("sc_maxpos") var scalperMaxPos: Int = 1          // 1-4
    @AppStorage("sc_entry_r") var scalperEntryR: Double = 0.10
    @AppStorage("sc_stop_r") var scalperStopR: Double = 0.10
    @AppStorage("sc_trail_r") var scalperTrailR: Double = 0.10
    @AppStorage("sc_min_stop") var scalperMinStop: Double = 1.0
    @AppStorage("sc_max_spread") var scalperMaxSpread: Double = 0.60
    @AppStorage("sc_hold_min") var scalperHoldMin: Int = 60
    @AppStorage("sc_news") var scalperNews: Bool = true
    @AppStorage("sc_gate") var scalperGate: Bool = true
    @AppStorage("sc_gate_n") var scalperGateN: Int = 50
    @AppStorage("sc_gate_pf") var scalperGatePF: Double = 1.30
    @AppStorage("sc_alerts") var scalperAlerts: Bool = true
    static let scalperTFs = [5, 15, 30, 60, 240, 1440, 0]
    static func scalperTFLabel(_ m: Int) -> String { m == 0 ? "Mixed" : (m == 1440 ? "D" : (m == 240 ? "4H" : (m == 60 ? "1H" : "\(m)M"))) }
    var scalperTFClamped: Int { Self.scalperTFs.contains(scalperTF) ? scalperTF : 30 }
    func scalperSet(_ change: () -> Void) { objectWillChange.send(); change(); scheduleBridgeConfigPush() }
    @Published var levelBounceAbove: [Double] = []
    @Published var levelBounceBelow: [Double] = []
    @Published var levelBounceLevelsNote: String = ""
    @Published var levelBounceLastSignal: String = ""
    private var levelBounceLevelsCache: [Double] = []
    private var levelBounceLevelsStamp: TimeInterval = 0
    var levelBounceTFClamped: Int { [0, 5, 15].contains(levelBounceTF) ? levelBounceTF : 15 }
    var levelBounceMaxPositions: Int { min(max(maxPosLevelBounce, 1), 10) }
    var levelBounceSLClamped: Double { min(max((levelBounceSL * 2).rounded() / 2, 1), 10) }
    var levelBounceTPClamped: Double { min(max((levelBounceTP * 2).rounded() / 2, 1), 10) }
    /// Lot for Level Bounce orders: its own setting, or the Connect lot until you change it. 0.01-5.00 (the EA also caps at InpMaxLot).
    var levelBounceLot: Double {
        let v = levelBounceLotRaw > 0 ? levelBounceLotRaw : mt5LotSize
        return min(max((v * 100).rounded() / 100, 0.01), 5.0)
    }
    func setLevelBounceMode(_ on: Bool) {
        objectWillChange.send()
        levelBounceMode = on
        if !on { levelBounceAbove = []; levelBounceBelow = []; levelBounceLevelsNote = "" }
        scheduleBridgeConfigPush()
    }
    func setLevelBounceTF(_ v: Int) { objectWillChange.send(); levelBounceTF = [0, 5, 15].contains(v) ? v : 15; scheduleBridgeConfigPush() }
    func setLevelBounceExitMode(_ v: Int) { objectWillChange.send(); levelBounceExitMode = (v == 1 ? 1 : 0); scheduleBridgeConfigPush() }
    func setLevelBounceSL(_ v: Double) { objectWillChange.send(); levelBounceSL = min(max((v * 2).rounded() / 2, 1), 10); scheduleBridgeConfigPush() }
    func setLevelBounceTP(_ v: Double) { objectWillChange.send(); levelBounceTP = min(max((v * 2).rounded() / 2, 1), 10); scheduleBridgeConfigPush() }
    func setLevelBounceBE(_ on: Bool) { objectWillChange.send(); levelBounceBE = on; scheduleBridgeConfigPush() }
    func setLevelBounceLimitEntry(_ on: Bool) { objectWillChange.send(); levelBounceLimitEntry = on; scheduleBridgeConfigPush() }
    func setLevelBounceTrend(_ on: Bool) { objectWillChange.send(); levelBounceTrend = on; scheduleBridgeConfigPush() }
    func setLevelBounceMaxPositions(_ v: Int) { objectWillChange.send(); maxPosLevelBounce = min(max(v, 1), 10); scheduleBridgeConfigPush() }
    func setLevelBounceLot(_ v: Double) { objectWillChange.send(); levelBounceLotRaw = min(max((v * 100).rounded() / 100, 0.01), 5.0); scheduleBridgeConfigPush() }
    func resetLevelBounceLotToConnect() { objectWillChange.send(); levelBounceLotRaw = 0; scheduleBridgeConfigPush() }
    /// Display only: nearest 3 levels above / below the live price from the app's own closed M5 candles (15M = resampled).
    func refreshLevelBounceLevels(m5Closed closed: [GoldCandle], livePrice: Double) {
        guard levelBounceMode, let last = closed.last else { return }
        let now = last.time.addingTimeInterval(300)
        if now.timeIntervalSince1970 != levelBounceLevelsStamp {   // levels change only when a new M5 bar closes
            let m15 = ProDetectors.resample(Array(closed.suffix(800)), minutes: 15)
            levelBounceLevelsCache = LevelBounce.levels(m5: Array(closed.suffix(400)), m15: m15, now: now)
            levelBounceLevelsStamp = now.timeIntervalSince1970
        }
        let lv = levelBounceLevelsCache
        let price = livePrice > 0 ? livePrice : last.close
        let near = LevelBounce.nearest(lv, price: price, count: 3)
        levelBounceAbove = near.above
        levelBounceBelow = near.below
        levelBounceLevelsNote = "\(lv.count) levels from the last 24 h · price \(String(format: "%.2f", price)) · \(Self.nowString())"
    }

    // MARK: - AI watcher timeframe + alerts-only (3.2.20, bridge v3.33)
    // The EA decides with the tested mechanical rules on this timeframe (minutes: 5, 15, 30, 60, 240). Default 4H.
    @AppStorage("ai_timeframe_min") var aiTimeframeMin: Int = 240
    // ON (default): AI signals alert but the EA sends NO order. OFF: the EA also places the order.
    @AppStorage("ai_alerts_only") var aiAlertsOnly: Bool = false   // 3.2.30: AI places orders by default (you asked for automatic AI trading)
    struct AITimeframeOption: Identifiable { let min: Int; let label: String; var id: Int { min } }
    static let aiTimeframes: [AITimeframeOption] = [AITimeframeOption(min: 5, label: "5M"), AITimeframeOption(min: 15, label: "15M"),
                                                    AITimeframeOption(min: 30, label: "30M"), AITimeframeOption(min: 60, label: "1H"),
                                                    AITimeframeOption(min: 240, label: "4H")]
    var aiTimeframeClamped: Int { Self.aiTimeframes.contains { $0.min == aiTimeframeMin } ? aiTimeframeMin : 240 }
    func setAITimeframe(_ m: Int) {
        objectWillChange.send()
        aiTimeframeMin = Self.aiTimeframes.contains { $0.min == m } ? m : 240
        scheduleBridgeConfigPush()
    }
    var aiTimeframeLabel: String { Self.aiTimeframes.first { $0.min == aiTimeframeClamped }?.label ?? "4H" }
    func setAIAlertsOnly(_ on: Bool) {
        objectWillChange.send()
        aiAlertsOnly = on
        scheduleBridgeConfigPush()
    }
    // 3.2.31 (bridge v3.40): rules find the AI trade, Gemini must agree before the EA places it. Default OFF.
    @AppStorage("ai_gemini_confirm") var aiGeminiConfirm: Bool = false
    // 3.2.39 (bridge v3.45): one cap for ALL gold positions in the same direction (app orders + the EA's own trades),
    // enforced by the EA. 1-10, default 3. The EA input InpMaxSameDirTotal (default 10) is the hard ceiling.
    @AppStorage("max_same_dir_total") var maxSameDirTotal: Int = 3
    // 3.2.41: global "Max SL ($)" for ALL methods and setups. An order whose stop is farther than this from entry is NOT sent
    // (the SL is never shrunk); the signal stays visible, labelled "SKIPPED: SL $X > max $Y". Default $50, $5-$200. 0 = off.
    @AppStorage(MaxSL.key) var maxSLUSD: Double = MaxSL.defaultUSD
    var maxSLClamped: Double { MaxSL.clamp(maxSLUSD) }
    func setMaxSL(_ v: Double) {
        objectWillChange.send()
        maxSLUSD = MaxSL.clamp(v)
        scheduleBridgeConfigPush()
    }
    /// nil = allowed; otherwise the "SKIPPED: ..." text.
    func maxSLSkip(entry: Double, sl: Double) -> String? {
        let cap = maxSLClamped
        return MaxSL.exceeds(entry: entry, sl: sl, cap: cap) ? MaxSL.skipText(entry: entry, sl: sl, cap: cap) : nil
    }
    /// 3.2.42: Max SL check on the stop the order will really carry (the method's Small SL variant applied first, same as the backtest).
    func maxSLSkip(entry: Double, sl: Double, tp: Double, method m: BTMethod) -> String? {
        let v = SmallSL.variant(m)
        if v.isNone { return maxSLSkip(entry: entry, sl: sl) }
        let side = sl < entry ? 1 : -1
        guard let lv = v.levels(side: side, entry: entry, sl: sl, tp: tp) else {
            return String(format: "SKIPPED: Small SL: stop $%.1f wider than $%.0f", abs(entry - sl), v.cap)
        }
        return maxSLSkip(entry: entry, sl: lv.sl)
    }
    var maxSameDirClamped: Int { min(max(maxSameDirTotal, 1), 10) }
    func setMaxSameDirTotal(_ v: Int) {
        objectWillChange.send()
        maxSameDirTotal = min(max(v, 1), 10)
        scheduleBridgeConfigPush()
    }
    func setAIGeminiConfirm(_ on: Bool) {
        objectWillChange.send()
        aiGeminiConfirm = on
        scheduleBridgeConfigPush()
    }
    // 3.2.32 user-facing name of the AI watcher: "EA Watcher 24/7", or "EA Watcher + Gemini" while "AI + Gemini confirm" is ON.
    var eaWatcherName: String { aiGeminiConfirm ? "EA Watcher + Gemini" : "EA Watcher 24/7" }
    @Published var settingsMigrationNote: String = ""
    func dismissSettingsMigrationNote() { settingsMigrationNote = ""; UserDefaults.standard.set(true, forKey: "migr_3220_note_seen") }
    /// 3.2.20 one-time reset: modes that lost in the backtest are switched OFF once. Auto Trade is NOT touched.
    func applyMigration3220() {
        let d = UserDefaults.standard
        if !d.bool(forKey: "migr_3220_defaults") {
            d.set(true, forKey: "migr_3220_defaults")
            objectWillChange.send()
            layersMode = false
            fastLayersMode = false
            scalpMode = false
            bounceMode = false
            sniperMode = false
            aiWatcherEnabled = false
            for p in ProStrategy.allCases { setProEnabledQuiet(p, false) }
            layersCount = 1
            d.set(false, forKey: "migr_3220_note_seen")
        }
        // 3.2.30 one-time: the AI watcher may place orders (alerts-only was the old default). Auto Trade itself is NOT touched.
        if !d.bool(forKey: "migr_3230_ai_trades") {
            d.set(true, forKey: "migr_3230_ai_trades")
            objectWillChange.send()
            aiAlertsOnly = false
        }
        if !d.bool(forKey: "migr_3220_note_seen") {
            settingsMigrationNote = "Settings reset to tested-safe defaults; turn modes back on if you want"
        }
    }
    private func setProEnabledQuiet(_ p: ProStrategy, _ on: Bool) {
        switch p {
        case .silverBullet: proSilverBullet = on
        case .unicorn: proUnicorn = on
        case .turtleSoup: proTurtleSoup = on
        case .amd: proAMD = on
        case .wyckoff: proWyckoff = on
        case .qm: proQM = on
        case .smc: proSMC = on
        }
    }

    func setAISetup(_ key: String, enabled: Bool) {
        switch key {
        case "N": aiSetupNormal = enabled
        case "S": aiSetupScalping = enabled
        case "B": aiSetupBounce = enabled
        case "P": aiSetupSniper = enabled
        case "Q": aiSetupLiquidity = enabled
        case "K": aiSetupBreakout = enabled
        default: break
        }
        scheduleBridgeConfigPush()
    }

    static func consensusVotesNeeded(_ active: Int, pct: Int) -> Int { GoldMath.consensusVotesNeeded(active, pct: pct) }
    @AppStorage("ai_breakeven_enabled") var aiBreakevenEnabled: Bool = true
    @AppStorage("ai_max_positions") var aiMaxPositions: Int = 2
    @AppStorage("trade_alerts_enabled") var tradeAlertsEnabled: Bool = true
    // GOLD24-7 streamed by the MT5 bridge. When GOLD24-7 is the selected symbol, the chart, every live price
    // and the signal engine use this feed instead of the spot feed.
    static let streamSymbol = "GOLD24-7"
    @Published var bridgeSeries: [Int: [GoldCandle]] = [:]      // closed bars by timeframe (5, 15, 30, 60 min)
    // 3.2.33 Analyze chart: closed bars of YOUR gold trade symbol (e.g. GOLDmicro) from the EA (ABARS, bridge v3.41).
    // The EA sends them ONLY after the Analyze tab asks (ANALYZE); they arrive through the normal topic poll (no extra poll).
    @Published var analyzeMT5Stamp: Int = 0
    var analyzeMT5Series: [Int: [GoldCandle]] = [:]
    var analyzeMT5ReceivedAt: [Int: TimeInterval] = [:]
    var analyzeMT5Symbol: String = ""
    var analyzeMT5Bid: Double = 0
    var analyzeMT5BidTime: TimeInterval = 0
    var analyzeMT5Basis: Double = 0              // MT5 bid minus the app's live bid when the bars arrived
    var analyzeMT5BasisTime: TimeInterval = 0
    // 3.2.36: holes in the XM bar series (app in the background, a lost push): detected, re-requested with ANALYZE, never drawn across
    var analyzeNeedFull: Set<Int> = []                                   // timeframes whose last LIVEBARS push did not connect to our series
    var analyzeGapTries: [String: (n: Int, at: TimeInterval)] = [:]     // "tf|open time after the hole" -> re-requests made for that hole
    var analyzeBackfillLast: TimeInterval = 0
    var analyzeBackfillDay = 0
    var analyzeBackfillToday = 0
    var analyzeLastRequest: [Int: TimeInterval] = [:]
    var analyzeLastAnyRequest: TimeInterval = 0
    var analyzeRequestDay: Int = -1
    var analyzeRequestsToday: Int = 0
    @Published var bridgeForming: [Int: GoldCandle] = [:]       // forming bar per timeframe, built from the live bid
    @Published var bridgeProvisional: [Int: [GoldCandle]] = [:] // finished forming bars not yet replaced by the bridge's real bars
    @Published var streamBid: Double = 0 { didSet { if streamBid > 0 && streamBid != oldValue { SignalJournal.shared.price(streamBid) } } }   // 4.7.0 signal results
    @Published var streamAsk: Double = 0
    @Published var streamPriceTime: TimeInterval = 0
    @Published var streamCandles: [GoldCandle] = []
    @AppStorage("scalp_mode_enabled") var scalpMode: Bool = false
    @AppStorage("scalp_disabled_ids") var scalpDisabledIds: String = ""
    @AppStorage("scalp_session_only") var scalpSessionOnly: Bool = true
    @AppStorage("scalp_layers_count") var scalpLayersCount: Int = 1      // Scalping: orders opened together per signal (1 = single order)
    var scalpLayersClamped: Int { min(max(scalpLayersCount, 1), 5) }
    // "Fast scalp" (opt-in, default = the backtested behaviour): fewer votes needed, and/or a small fixed SL / TP.
    @AppStorage("scalp_min_votes") var scalpMinVotes: Int = 6             // 6 = ALL enabled rules must agree (original)
    @AppStorage("scalp_counter_trend") var scalpCounterTrend: Bool = false   // ON: the 15M trend / 5M confirm rules stop voting and stop blocking, so Scalping trades BOTH directions
    func scalpTrendOn(_ id: String) -> Bool { isRuleEnabled(id) && !scalpCounterTrend }
    @AppStorage("scalp_small_mode") var scalpSmallMode: Bool = false      // fixed small SL / TP instead of 3 x ATR and 3R
    @AppStorage("scalp_small_sl") var scalpSmallSL: Double = 4.0
    @AppStorage("scalp_small_tp") var scalpSmallTP: Double = 3.0
    @AppStorage("be_enabled") var beEnabled: Bool = true          // move SL to breakeven once the trade is in profit
    @AppStorage("be_trigger_pct") var beTriggerPct: Int = 60      // (old setting, no longer used)
    @AppStorage("be_trigger_usd") var beTriggerUSD: Double = 2.0   // (old single trigger, no longer used)
    // Breakeven trigger PER STRATEGY: move SL to entry after this $ profit (measured after the spread).
    // New keys, so existing users start from these defaults instead of the old $2.
    @AppStorage("be_trigger_usd_n") var beTriggerN: Double = 4.5   // Normal + Layers (triggers before TP1 on 15M)
    @AppStorage("be_trigger_usd_s") var beTriggerS: Double = 10.0  // Scalp (backtest: $3 choked winners, $10 was best)
    @AppStorage("be_trigger_usd_b") var beTriggerB: Double = 3.0   // Bounce
    @AppStorage("be_trigger_usd_f") var beTriggerF: Double = 3.0   // Fast Layers
    func beTrigger(for strategy: String) -> Double {
        switch strategy {
        case "S": return beTriggerS
        case "B": return beTriggerB
        case "F": return beTriggerF
        default: return beTriggerN                                 // "N" Normal and "L" Layers
        }
    }
    var bounceMode: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "bounce_mode_enabled" switch is ignored
    // ON: Normal always runs next to Scalping / Bounce. OFF: Normal is paused while Scalping or Bounce is ON.
    @AppStorage("run_with_normal") var runWithNormal: Bool = true
    // Max simultaneous open positions per strategy (1-4)
    @AppStorage("max_pos_normal") var maxPosNormal: Int = 1
    @AppStorage("max_pos_scalp") var maxPosScalp: Int = 1
    @AppStorage("max_pos_bounce") var maxPosBounce: Int = 1
    @AppStorage("max_pos_sniper") var maxPosSniper: Int = 1
    func maxOpenPositions(for strategy: String) -> Int {
        switch strategy {
        case "S": return scalpLayersClamped > 1 ? 1 : min(max(maxPosScalp, 1), 4)   // layered scalp = one batch at a time
        case "B": return min(max(maxPosBounce, 1), 4)
        case "P": return min(max(maxPosSniper, 1), 4)
        case "N": return min(max(maxPosNormal, 1), 4)
        case "X": return min(max(maxPosPro, 1), 4)
        case "E": return min(max(maxPosSmallTrend, 1), 10)   // Small Trend: 1-10 (own stepper)
        default: return 1
        }
    }
    func setMaxOpenPositions(for strategy: String, _ value: Int) {
        if strategy == "E" { setSmallTrendMaxPositions(value); return }
        let clamped = min(max(value, 1), 4)
        objectWillChange.send()
        switch strategy {
        case "S": maxPosScalp = clamped
        case "B": maxPosBounce = clamped
        case "P": maxPosSniper = clamped
        case "X": maxPosPro = clamped
        default: maxPosNormal = clamped
        }
    }
    // Normal strategy upgrades: pullback entry into EMA 20/50 or FVG (1:2 R:R) + London/NY session filter.
    @AppStorage("normal_pullback_only") var normalPullbackOnly: Bool = true
    @AppStorage("normal_session_only") var normalSessionOnly: Bool = true
    // LAYERS mode: takes the Normal signal and opens N identical orders (same SL/TP, fixed lot, no lot growth).
    // While ON it is the only thing that trades (Normal / Scalping / Bounce do not open orders).
    var layersMode: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "layers_mode_enabled" switch is ignored
    @AppStorage("layers_count") var layersCount: Int = 1
    // Layer lots are stored PER SYMBOL TYPE (defaults: GOLDmicro min/start 0.10, GOLD / GOLD24-7 0.01).
    // P/L: GOLDmicro 1.00 lot ≈ $1 per $1 move (0.10 = $0.10); standard gold 0.01 lot ≈ $1.
    // so switching symbols never sends a GOLDmicro-sized lot on GOLD.
    @AppStorage("layers_lot_micro") var layersLotMicro: Double = 0.10
    @AppStorage("layers_step_micro") var layersStepMicro: Double = 0.10
    @AppStorage("layers_max_micro") var layersMaxMicro: Double = 10.00
    @AppStorage("layers_lot_std") var layersLotStd: Double = 0.01
    @AppStorage("layers_step_std") var layersStepStd: Double = 0.01
    @AppStorage("layers_max_std") var layersMaxStd: Double = 1.00
    // Optional lot increase per layer: next layer = previous + step, capped at max lot per order. No balance compounding.
    @AppStorage("layers_lot_increase") var layersLotIncrease: Bool = false
    // Unused (kept so old saved values do not crash): Fast Layers was removed from the UI and order path.
    var fastLayersMode: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "fast_layers_enabled" switch is ignored
    @AppStorage("fast_layers_count") var fastLayersCount: Int = 2
    @AppStorage("fast_layers_lot_micro") var fastLotMicro: Double = 0.10
    @AppStorage("fast_layers_lot_std") var fastLotStd: Double = 0.01
    // MTF SNIPER PULLBACK (H4 + H1 + M15 + M5): standalone high-PF mode (PF 1.83 V2 / PF 2.01 V3)
    var sniperMode: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "sniper_mode_enabled" switch is ignored
    @AppStorage("sniper_strict_v3") var sniperStrictV3: Bool = true          // false = V2 (ADX>=22), true = V3 (ADX>=24)
    @AppStorage("sniper_session_only") var sniperSessionOnly: Bool = true    // Dubai 12:00 - 21:59
    @AppStorage("sniper_lot_micro") var sniperLotMicro: Double = 0.10
    @AppStorage("sniper_lot_std") var sniperLotStd: Double = 0.01
    @Published var sniperStatus: String = ""
    @Published var sniperBiasSummary: String = "SYNCING"
    @Published var sniperLastSignal: String = ""
    @Published var hasLoadedSniperHistory: Bool = false
    // Unused Fast Layers stats keys (kept so old saved values do not crash). Still updated if a leftover F trade closes.
    @AppStorage("fast_stats_day") var fastStatsDay: String = ""
    @AppStorage("fast_stats_trades") var fastStatsTrades: Int = 0
    @AppStorage("fast_stats_wins") var fastStatsWins: Int = 0
    @AppStorage("fast_stats_losses") var fastStatsLosses: Int = 0
    @AppStorage("fast_stats_pnl") var fastStatsPnL: Double = 0
    @AppStorage("bounce_disabled_ids") var bounceDisabledIds: String = ""
    @AppStorage("bounce_tp1") var bounceTP1: Double = 5.0
    @AppStorage("bounce_tp2") var bounceTP2: Double = 6.0
    @AppStorage("bounce_with_normal") var bounceWithNormal: Bool = false
    @Published var scalp15Bias: String = "SYNCING"
    @Published var scalp5Bias: String = "SYNCING"
    @Published var hasLoadedScalpHistory: Bool = false
    @Published var showRealConfirm: Bool = false
    @Published var riskStatus: String = ""

    @Published var isMT5Connecting: Bool = false
    @Published var mt5StatusMessage: String = "Not connected to MetaTrader 5"
    @Published var mt5AccountBalance: Double = 0.0
    @Published var mt5AccountEquity: Double = 0.0
    @Published var mt5AccountCurrency: String = "USD"
    @Published var mt5OpenPositions: [MT5OpenPosition] = []
    @Published var mt5ExecutionLogs: [MT5ExecutionLog] = []
    /// Latest spread and lot rules from the MT5 bridge, keyed by "DEMO|SYMBOL" / "REAL|SYMBOL".
    @Published var brokerSpecs: [String: BrokerSymbolSpec] = [:]
    @Published var brokerSpecsRevision: Int = 0
    @Published var brokerPairQuotes: [String: PairQuote] = [:]

    @AppStorage("brokerSpreadOffset") var spotSpread: Double = 0.0

    private var openReference: Double = 0
    private var lastAlertTimestamp: TimeInterval = 0
    private var lastAlertPrice: Double = 0
    private var activeLockedSignal: String = ""
    private var lockedTimeframe: String = "5M"
    private var lockedEntry: Double = 0
    private var lockedSL: Double = 0
    private var lockedTP1: Double = 0
    private var lockedTP2: Double = 0
    private var lastHTFRefresh: TimeInterval = 0
    private var lastMT5SyncTime: TimeInterval = 0
    private var lastExecutedSignalTag: String = ""
    private var lastWebhookSendTime: TimeInterval = 0
    private var isSendingOrder: Bool = false
    private var scalpCandles: [GoldCandle] = []
    private var lastScalpStructureRefresh: TimeInterval = 0
    private var lastScalpStructureSuccess: TimeInterval = 0
    private var lastScalpHistoryAttempt: TimeInterval = 0
    private var lastScalpBarStamp: TimeInterval = 0
    private var lastBounceBarStamp: TimeInterval = 0
    private var sniperM5Candles: [GoldCandle] = []
    private var sniperM15Candles: [GoldCandle] = []
    private var sniperH1Candles: [GoldCandle] = []
    private var sniperH4Candles: [GoldCandle] = []
    private var lastSniperBarStamp: TimeInterval = 0
    private var lastSniperHistoryAttempt: TimeInterval = 0
    private var lastSniperGapReload: TimeInterval = 0
    private var liveSinceSniper: TimeInterval = 0
    private let bounceRuleIds = ["b_level", "b_ext", "b_rsi", "b_bb", "b_turn", "b_macd", "b_sweep"]
    private let scalpRuleIds = ["s_15", "s_5", "s_ema", "s_rsi", "s_macd", "s_break"]
    private var lastHistoryAttempt: TimeInterval = 0
    private var lastSignalBarStamp: TimeInterval = 0
    private var lastHTFSuccess: TimeInterval = 0
    private var realConfirmed: Bool = false

    private struct AutoTradeTrack {
        let dir: String
        let entry: Double
        let sl: Double
        let tp1: Double
        let tp2: Double
        let split: Bool
        let splitAccounts: [String]
        let time: TimeInterval
        let maxAge: TimeInterval
        var beMoved: Bool = false
        var strategy: String = "N"
        var layers: Int = 1
        var usdPerMove: Double = 0      // FAST LAYERS: $ per $1 move for the whole batch (all layers, all accounts)
        var spreadAtEntry: Double = 0   // FAST LAYERS: spread cost used for the approximate P&L
        var customBETrigger: Double = 0 // SNIPER: 1.2 x SL delayed breakeven ($)
    }
    // One tracked auto trade per strategy: "N" normal, "S" scalping, "B" bounce (they run side by side).
    private var openAutoTrades: [String: [AutoTradeTrack]] = [:]
    private var lastExecutedTags: [String: String] = [:]
    private var currentStrategy = "N"
    // Lock / anti-spam state of the strategy being evaluated. Normal's lives in activeLockedSignal, lockedEntry, ...,
    // scalp's and bounce's are kept here and swapped in only while they are evaluated.
    private struct StrategyLock {
        var signal = ""
        var tf = "5M"
        var entry: Double = 0
        var sl: Double = 0
        var tp1: Double = 0
        var tp2: Double = 0
        var alertTime: TimeInterval = 0
        var alertPrice: Double = 0
    }
    private var strategyLocks: [String: StrategyLock] = [:]
    @Published var strategyVotes: [String: [IndicatorVote]] = [:]
    static func strategyName(_ s: String) -> String {
        if let n = analyzeTagNames[s] { return n }       // 4.16.0: the two-letter Analyze / News tags
        return baseStrategyName(s)
    }
    static let analyzeTagNames: [String: String] = ["BR": "BREAK & RETEST", "TE": "4H TREND + EMA 9/21", "LO": "LONDON ORB", "NO": "NY ORB", "NF": "NY FALSE BREAK", "GF": "GOLD FIX FALSE BREAK",
                                                    "CE": "FVG 50% + 4H", "TR": "TRIANGLE", "NW": "NEWS"]
    private static func baseStrategyName(_ s: String) -> String { s == "S" ? "SCALP" : (s == "B" ? "BOUNCE" : (s == "L" ? "LAYERS" : (s == "F" ? "AMD + iFVG" : (s == "P" ? "LEVEL SCALPER" : (s == "X" ? "PRO" : (s == "H" ? "BREAKOUT" : (s == "E" ? "SMALL TREND" : (s == "G" ? "LEVEL BOUNCE" : s == "DN" ? "DONCHIAN 96" : s == "FL" ? "FLAG BREAKOUT" : (StructStrategy.of(tag: s)?.title.uppercased() ?? NewStrategy.allCases.first { $0.tag == s }?.title.uppercased() ?? "NORMAL"))))))))) }

    private var pollingTimer: Timer?
    private var lastPollTickAt: TimeInterval = 0     // 4.6.2 battery: last full poll cycle
    private var batteryObserver: NSObjectProtocol?
    /// 4.6.2 battery: the screen stays on (Auto Trade) only while the iPhone is charging; on battery it may lock as normal.
    /// Trading keeps running in the background (24/7 guard), so nothing is missed by letting the screen lock.
    func applyKeepScreenOn() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let st = UIDevice.current.batteryState
        let charging = st == .charging || st == .full
        UIApplication.shared.isIdleTimerDisabled = masterPowerOn && isAutoTradeEnabled && charging
        if batteryObserver == nil {
            batteryObserver = NotificationCenter.default.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.applyKeepScreenOn()
            }
        }
    }
    /// 4.6.2 battery: seconds between poll cycles. Open + screen on: 1.5 s (Low Power Mode 3 s). Background / locked: 8 s
    /// (strategies act on closed candles, MT5 positions every 10 s and ntfy every 15-60 s anyway).
    private var pollCycleSeconds: Double {
        let active = UIApplication.shared.applicationState == .active
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        if !active { return low ? 12 : 8 }
        return low ? 3 : 1.5
    }
    private var isPollTickRunning = false          // FIX: one poll cycle at a time (no overlapping ticks)
    private var spotFailCount = 0                  // FIX: LIVE badge goes back to SYNCING when the feed is dead
    private var lastGapReload: TimeInterval = 0    // FIX: reload history after the app slept (candle gap)
    private var lastScalpGapReload: TimeInterval = 0
    // SIGNALFIX: start of the first bar built from live ticks since the last full history load (0 = none).
    // Bars from there on are real spot bars and are kept when the delayed Yahoo history is refreshed.
    private var liveSinceMain: TimeInterval = 0
    private var liveSinceScalp: TimeInterval = 0
    private var lastHistoryRefresh: TimeInterval = 0
    private var streamCursor = ""
    private var lastStreamPoll: TimeInterval = 0
    private var lastStreamRequest: TimeInterval = 0
    private var streamPollBackoffUntil: TimeInterval = 0
    private var streamPoll429 = 0
    // EA liveness: newest MT5-sourced message seen on the topic IN THIS SESSION (3.2.15: not persisted, so an old
    // "last seen" from yesterday can never be shown as the current state).
    private var eaLastSeen: Double = 0
    private var eaAccountType = ""
    // 3.2.15: ntfy.sh publish protection. One pause for ALL app publishes after a 429 (Retry-After honoured).
    private var publishPausedUntil: TimeInterval = 0
    private var publish429Level = 0
    private var publishPauseDaily = false
    private var bridgeConfigPending = false
    private var lastNtfyPollOK: TimeInterval = 0
    // v3.29: publish AI_CONFIG only on a real change (debounced), plus launch/reconnect and a 20 min safety resync.
    private var lastBridgeConfigHash = ""
    private var lastBridgeConfigSentAt: TimeInterval = 0
    private var bridgeConfigPushTask: Task<Void, Never>?
    private var bridgeConfigForce = false
    private var lastUITickPublish: TimeInterval = 0
    private var lastSigFeedRequest: TimeInterval = 0
    private var lastSigFeedTF = 0
    private var lastFullRequest: TimeInterval = 0
    private var bridgeGapTFs: Set<Int> = []
    private var lastBridgeEntryBarStamp: TimeInterval = 0
    private var lastBridgeScalpStamp: TimeInterval = 0
    private var lastFeedWasBridge: Bool? = nil
    private var wasSignalBlocked = false
    private var lastSpotMid: Double = 0
    private var lastSpotChange: TimeInterval = 0
    private var islandWasActive = false
    private static var bgTasksRegistered = false
    private var audioPlayer: AVAudioPlayer?
    private var currentActivity: Activity<GoldSignalAttributes>?
    private let noCacheSession = URLSession(configuration: .ephemeral)

    var sharedChartWebView: WKWebView?
    private var currentLoadedInterval: String = ""

    var selectedTimeframeLabel: String {
        switch selectedTimeframe {
        case "1": return "1M"
        case "5": return "5M"
        case "15": return "15M"
        case "30": return "30M"
        case "60": return "1H"
        default: return "\(selectedTimeframe)M"
        }
    }

    override init() {
        super.init()
        // 4.4.1: builds made while the repo was public carried placeholders; replace them with your own topic / secret
        if mt5WebhookUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || mt5WebhookUrl.contains("PUT_YOUR") {
            mt5WebhookUrl = "https://ntfy.sh/5rsccyh0bvh8f3xp9agaov9ww8ts"
        } else {
            mt5WebhookUrl = normalizedWebhookURL()
        }
        // 4.4.1: new webhook secret (Dec 2026): a saved old secret / placeholder switches to it (the EA v3.53 file has the same one)
        let savedSecret = mt5WebhookSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if savedSecret.isEmpty || savedSecret.contains("PUT_YOUR") || savedSecret == "w6wpvysavrn4meak5suv" {
            mt5WebhookSecret = "16h0c5sdauudyi5asiv1lxyv"
        }
        if ntfyAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ntfyAccessToken = "tk_p5mr82htushskxc9piqd4z7vuenry"     // paid ntfy plan
        }
        setupSharedTradingViewWebView()
        if isMT5Connected {
            if mt5ConnectionMode == "Custom Webhook / EA" {
                mt5StatusMessage = "Webhook set (tap Reconnect MT5 to check the EA) · \(mt5Server) (#\(mt5Login))"
            } else {
                mt5StatusMessage = "Connected · \(mt5Server) (#\(mt5Login))"
            }
        }
    }

    private func bounceDisabledSet() -> Set<String> {
        return Set(bounceDisabledIds.split(separator: ",").map { String($0) })
    }

    private func scalpDisabledSet() -> Set<String> {
        return Set(scalpDisabledIds.split(separator: ",").map { String($0) })
    }

    func isRuleEnabled(_ ruleId: String) -> Bool {
        switch ruleId {
        case "h1": return ruleH1Enabled
        case "m15": return ruleM15Enabled
        case "ema20": return ruleEma20Enabled
        case "ema50": return ruleEma50Enabled
        case "ema200": return ruleEma200Enabled
        case "vwap": return ruleVwapEnabled
        case "rsi": return ruleRsiEnabled
        case "macd": return ruleMacdEnabled
        case "adx": return ruleAdxEnabled
        case "breakout": return ruleBreakoutEnabled
        default:
            if ruleId.hasPrefix("b_") { return !bounceDisabledSet().contains(ruleId) }
            return !scalpDisabledSet().contains(ruleId)
        }
    }

    @MainActor
    func setRuleEnabled(_ ruleId: String, enabled: Bool) {
        switch ruleId {
        case "h1": ruleH1Enabled = enabled
        case "m15": ruleM15Enabled = enabled
        case "ema20": ruleEma20Enabled = enabled
        case "ema50": ruleEma50Enabled = enabled
        case "ema200": ruleEma200Enabled = enabled
        case "vwap": ruleVwapEnabled = enabled
        case "rsi": ruleRsiEnabled = enabled
        case "macd": ruleMacdEnabled = enabled
        case "adx": ruleAdxEnabled = enabled
        case "breakout": ruleBreakoutEnabled = enabled
        default:
            if ruleId.hasPrefix("s_") {
                var set = scalpDisabledSet()
                if enabled { set.remove(ruleId) } else { set.insert(ruleId) }
                scalpDisabledIds = set.sorted().joined(separator: ",")
            } else if ruleId.hasPrefix("b_") {
                var set = bounceDisabledSet()
                if enabled { set.remove(ruleId) } else { set.insert(ruleId) }
                bounceDisabledIds = set.sorted().joined(separator: ",")
            }
        }
        let haptic = UIImpactFeedbackGenerator(style: .light)
        haptic.impactOccurred()
        activeLockedSignal = ""
        let ref = spotPrice > 2000 ? spotPrice : (candles.last?.close ?? 0)
        if ref > 2000 {
            evaluateMultiTimeframeSignals(livePrice: ref)
        }
    }

    @MainActor
    func setAllRulesEnabled(_ enabled: Bool) {
        ruleH1Enabled = enabled
        ruleM15Enabled = enabled
        ruleEma20Enabled = enabled
        ruleEma50Enabled = enabled
        ruleEma200Enabled = enabled
        ruleVwapEnabled = enabled
        ruleRsiEnabled = enabled
        ruleMacdEnabled = enabled
        ruleAdxEnabled = enabled
        ruleBreakoutEnabled = enabled
        scalpDisabledIds = enabled ? "" : scalpRuleIds.joined(separator: ",")
        bounceDisabledIds = enabled ? "" : bounceRuleIds.joined(separator: ",")
        activeLockedSignal = ""
        let ref = spotPrice > 2000 ? spotPrice : (candles.last?.close ?? 0)
        if ref > 2000 {
            evaluateMultiTimeframeSignals(livePrice: ref)
        }
    }

    private func setupSharedTradingViewWebView() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = Theme.webViewBG
        self.sharedChartWebView = webView
        loadTradingViewChart(interval: selectedTimeframe, forceReload: true)
    }

    func loadTradingViewChart(interval: String, forceReload: Bool = false) {
        guard let webView = sharedChartWebView else { return }
        if !forceReload && currentLoadedInterval == interval { return }
        currentLoadedInterval = interval

        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <style>html, body, #tvchart { margin:0; padding:0; width:100%; height:100%; background:\(Theme.webViewCSS); overflow:hidden; }</style>
        </head>
        <body>
        <div id="tvchart"></div>
        <script src="https://s3.tradingview.com/tv.js"></script>
        <script>
        new TradingView.widget({
          "autosize": true,
          "symbol": "OANDA:XAUUSD",
          "interval": "\(interval)",
          "timezone": "Asia/Dubai",
          "theme": "dark",
          "style": "1",
          "locale": "en",
          "backgroundColor": "\(Theme.webViewCSS)",
          "gridColor": "rgba(255, 255, 255, 0.05)",
          "hide_top_toolbar": false,
          "hide_legend": false,
          "save_image": false,
          "studies": [
            "VWAP@tv-basicstudies",
            "MAExp@tv-basicstudies",
            "RSI@tv-basicstudies"
          ],
          "container_id": "tvchart"
        });
        </script>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.tradingview.com"))
    }

    // Master power switch. OFF stops every timer/poller, signal alerts, auto trade, bridge/MetaApi commands
    // (DEMO, REAL and BOTH), the 24/7 keep-alive, background refresh and the Live Activity.
    // Open MT5 positions are NOT touched. ON restarts everything but keeps Auto Trade OFF (Manual Mode).
    @MainActor
    func setMasterPower(_ on: Bool) {
        guard on != masterPowerOn else { return }
        if on {
            masterPowerOn = true
            isAutoTradeEnabled = false
            mt5StatusMessage = "Power ON · Auto Trade is OFF (Manual Mode) until you tap Start Trade"
            startEngine()
            scheduleBackgroundRefresh()
            if islandWasActive { startOrUpdateDynamicIsland() }
        } else {
            islandWasActive = isIslandActive
            masterPowerOn = false
            isAutoTradeEnabled = false
            // 3.2.39: tell the EA too. With power OFF the config carries EA Watcher / Gold Strategy / Level Bounce / gold
            // trading = OFF; sent directly (the normal publish path skips while power is OFF), up to 3 tries.
            bridgeConfigPushTask?.cancel()
            Task { @MainActor in
                for attempt in 0..<3 {
                    if self.masterPowerOn { return }
                    if attempt > 0 { try? await Task.sleep(nanoseconds: 5_000_000_000) }
                    if await self.pushAIWatcherConfig() {
                        self.lastBridgeConfigHash = ""
                        self.mt5StatusMessage = "POWER OFF · the EA was told to stop its own methods. Open trades on MT5 are not closed."
                        return
                    }
                }
            }
            UIApplication.shared.isIdleTimerDisabled = false
            pollingTimer?.invalidate()
            pollingTimer = nil
            stop247BackgroundGuard()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            BGTaskScheduler.shared.cancelAllTaskRequests()
            stopDynamicIsland()
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            sharedChartWebView?.loadHTMLString("", baseURL: nil)   // stop the TradingView chart too
            currentLoadedInterval = ""
            isConnected = false
            mt5StatusMessage = "POWER OFF · nothing is sent to any account. Open trades on MT5 are not closed."
        }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    func startEngine() {
        // 3.2.17 safety: the old strategies can place gold orders again whenever Auto Trade runs, so Auto Trade is stopped ONCE
        // on the first launch of this version. Nothing starts trading by itself after an update; tap Start Trade deliberately.
        if !UserDefaults.standard.bool(forKey: "migr_3217_autotrade_off") {
            UserDefaults.standard.set(true, forKey: "migr_3217_autotrade_off")
            if isAutoTradeEnabled {
                isAutoTradeEnabled = false
                mt5StatusMessage = "Auto Trade was stopped once for this update (Manual Mode). Tap Start Trade to run your strategies."
            }
        }
        applyMigration3220()   // 3.2.20: one-time reset of the modes that lost in the backtest (Auto Trade is not touched)
        guard masterPowerOn else { stopDynamicIsland(); return }   // launched with power OFF: start nothing
        if keepAlive247 || isAutoTradeEnabled {
            start247BackgroundGuard()
        }
        if isAutoTradeEnabled {
            applyKeepScreenOn()
        }
        startRealSpotPoller()
        loadPersistedLogsIfNeeded()
        Task {
            await backfillNtfyLogs()
            scheduleBridgeConfigPush(force: true)
            await forceRefreshAll()
            if isMT5Connected {
                await refreshMT5AccountAndPositions()
            }
        }
    }

    @MainActor
    func forceRefreshAll() async {
        guard masterPowerOn else { return }
        let haptic = UIImpactFeedbackGenerator(style: .medium)
        haptic.prepare()
        haptic.impactOccurred()

        await fetchRealXAUUSDSpotTick()
        await refreshHigherTimeframeStructure()
        await loadHistoricalCandlesAnchoredToSpot()
        if scalpMode {
            await refreshScalpStructure()
            await loadScalpHistory()
        }
        if sniperMode && !usesBridgeChart {
            await loadSniperHistory()
        }
        loadTradingViewChart(interval: selectedTimeframe, forceReload: true)

        if isMT5Connected {
            await refreshMT5AccountAndPositions()
        }

        if isIslandActive {
            startOrUpdateDynamicIsland()
        }
    }

    func switchTimeframe(_ tvInterval: String) {
        guard masterPowerOn else { return }
        selectedTimeframe = tvInterval
        activeSignalTimeframe = selectedTimeframeLabel
        activeLockedSignal = ""
        strategyLocks["B"]?.signal = ""
        hasLoadedRealHistory = false
        loadTradingViewChart(interval: tvInterval, forceReload: true)
        Task {
            await loadHistoricalCandlesAnchoredToSpot()
        }
    }

    func ensureStreamConnected() {
        guard masterPowerOn else { return }
        if keepAlive247 || isAutoTradeEnabled {
            start247BackgroundGuard()
        }
        startRealSpotPoller()
        loadPersistedLogsIfNeeded()
        Task { @MainActor in
            await backfillNtfyLogs()
            scheduleBridgeConfigPush(force: true)
            await fetchRealXAUUSDSpotTick()
            // Candles may have gaps after the app slept: reload real history right away.
            await loadHistoricalCandlesAnchoredToSpot()
            await refreshHigherTimeframeStructure()
            if scalpMode {
                await refreshScalpStructure()
                await loadScalpHistory()
            }
            if sniperMode && !usesBridgeChart {
                await loadSniperHistory()
                let ref = spotPrice > 2000 ? spotPrice : (sniperM5Candles.last?.close ?? 0)
                if ref > 2000 {
                    // Force re-evaluation of the latest closed bar on wake-up if within freshness window
                    lastSniperBarStamp = 0
                    evaluateSniper(livePrice: ref)
                }
            }
        }
    }

    func adjustSpread(by delta: Double) {
        let haptic = UIImpactFeedbackGenerator(style: .light)
        haptic.impactOccurred()

        spotSpread = ((spotSpread + delta) * 100).rounded() / 100
        Task {
            await fetchRealXAUUSDSpotTick()
        }
    }

    // MARK: - MetaTrader 5 Sign In, Account Sync & Auto Execution
    private func cleanURLString(_ input: String) -> String {
        var raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while raw.hasSuffix("/") { raw.removeLast() }
        if raw.isEmpty { return "" }
        let low = raw.lowercased()
        if low.hasPrefix("https://") {
            return "https://" + String(raw.dropFirst(8))
        } else if low.hasPrefix("http://") {
            return "http://" + String(raw.dropFirst(7))
        }
        return "https://" + raw
    }

    func normalizedWebhookURL() -> String {
        return cleanURLString(mt5WebhookUrl)
    }

    // MARK: - GOLD24-7 feed from the MT5 bridge (chart, live price and signals)
    // GOLD24-7 is used when it is the selected symbol (with BOTH: when DEMO or REAL uses it).
    var usesBridgeChart: Bool {
        let want = Self.streamSymbol.uppercased()
        return targetAccounts.contains { accountSettings($0).symbol.uppercased() == want }
    }
    var bridgeStreamFresh: Bool { Date().timeIntervalSince1970 - streamPriceTime < 60 }
    var bridgePriceFresh: Bool { streamBid > 0 && Date().timeIntervalSince1970 - streamPriceTime < 180 }
    var showsStreamPrice: Bool { usesBridgeChart && bridgePriceFresh }
    // The big price shows the BID, like MT5 (GOLD24-7: bridge bid; spot: feed bid incl. Adj). Signals / entry still use the mid.
    var displayPrice: Double { usesBridgeChart ? (bridgePriceFresh ? streamBid : 0) : (bidPrice > 0 ? bidPrice : spotPrice) }
    var displayBid: Double { showsStreamPrice ? streamBid : bidPrice }
    var displayAsk: Double { showsStreamPrice ? streamAsk : askPrice }
    var feedTitle: String { usesBridgeChart ? "XM GOLD24-7" : "XAU/USD SPOT GOLD" }
    var feedShortName: String { usesBridgeChart ? "XM GOLD24-7" : "XAU/USD" }

    // Entry timeframe in minutes (same mapping as the spot history: 5, 30, everything else 15)
    var bridgeEntryTF: Int {
        switch selectedTimeframe {
        case "5": return 5
        case "30": return 30
        default: return 15
        }
    }
    var bridgeNeedsFull: Bool {
        let now = Date().timeIntervalSince1970
        if !bridgeGapTFs.isEmpty { return true }
        for tf in [5, 15, 30, 60] where (bridgeSeries[tf]?.count ?? 0) < 205 { return true }
        if let last = bridgeSeries[5]?.last, now - last.time.timeIntervalSince1970 > 4500 { return true }
        return false
    }
    var bridgeHistoryReady: Bool {
        let tf = bridgeEntryTF
        return (bridgeSeries[tf]?.count ?? 0) >= 205 && (bridgeSeries[60]?.count ?? 0) >= 205
            && (bridgeSeries[30]?.count ?? 0) >= 205 && !bridgeGapTFs.contains(tf)
    }

    // Gold spot/futures hours: closed Fri 17:00 to Sun 18:00 New York time, daily break 17:00-18:00 New York.
    // (= Fri 22:00 to Sun 23:00 UTC in winter, one hour earlier in summer.)
    static func goldMarketScheduledClosed(_ date: Date = Date()) -> Bool { GoldMath.goldMarketScheduledClosed(date) }   // 3.2.34: moved to GoldMath
    // Closed by the schedule, or the spot price has not moved for 10 minutes (holiday / frozen feed).
    var spotMarketClosed: Bool {
        if Self.goldMarketScheduledClosed() { return true }
        return lastSpotChange > 0 && Date().timeIntervalSince1970 - lastSpotChange > 600
    }

    // Why signals and auto trade are off right now (nil = allowed).
    var signalBlockReason: String? {
        if !masterPowerOn { return "POWER OFF" }
        if usesBridgeChart {
            if !bridgePriceFresh || !bridgeHistoryReady { return "WAITING FOR GOLD24-7 DATA" }
            return nil
        }
        if spotMarketClosed { return "MARKET CLOSED" }
        return nil
    }
    var signalBlockText: String? {
        switch signalBlockReason {
        case "MARKET CLOSED"?: return "No signals · market closed"
        case "WAITING FOR GOLD24-7 DATA"?: return "Waiting for GOLD24-7 data from MT5 bridge"
        case "POWER OFF"?: return "Power is OFF"
        default: return nil
        }
    }
    var liveBadgeText: String {
        if !masterPowerOn { return "POWER OFF" }
        if usesBridgeChart { return bridgePriceFresh ? "LIVE \(lastTickTime)" : "WAITING FOR MT5" }
        if spotMarketClosed { return "MARKET CLOSED" }
        return isConnected ? "LIVE \(lastTickTime)" : "SYNCING"
    }
    var liveBadgeIsLive: Bool {
        guard masterPowerOn else { return false }
        if usesBridgeChart { return bridgePriceFresh }
        return isConnected && !spotMarketClosed
    }

    // Shows the reason and clears any pending signal. Returns true when signals must not run.
    @discardableResult
    func applySignalGate() -> Bool {
        guard let reason = signalBlockReason else { return false }
        activeLockedSignal = ""
        for k in strategyLocks.keys { strategyLocks[k]?.signal = "" }
        overallSignal = reason
        liveEntry = 0
        liveSL = 0
        liveTP1 = 0
        liveTP2 = 0
        tradePlanText = signalBlockText ?? reason
        return true
    }

    // Keeps the status right between candles and re-checks signals as soon as the block ends.
    @MainActor
    private func refreshFeedStatus() {
        if usesBridgeChart { isConnected = bridgePriceFresh }
        let blocked = signalBlockReason != nil
        if blocked {
            applySignalGate()
        } else if wasSignalBlocked {
            let live = usesBridgeChart ? (streamBid + streamAsk) / 2.0 : spotPrice
            if live > 0 { evaluateMultiTimeframeSignals(livePrice: live) }
        }
        wasSignalBlocked = blocked
    }

    // Switching between the spot feed and GOLD24-7: forget the other feed's prices, candles, trend and pending signal.
    @MainActor
    private func checkFeedSourceSwitch() {
        let bridge = usesBridgeChart
        guard bridge != lastFeedWasBridge else { return }
        let first = (lastFeedWasBridge == nil)
        lastFeedWasBridge = bridge
        if first { return }
        activeLockedSignal = ""
        strategyLocks = [:]
        strategyVotes = [:]
        candles = []
        hasLoadedRealHistory = false
        h1TrendBias = "SYNCING"
        m30ConfirmBias = "SYNCING"
        lastHTFRefresh = 0
        lastHTFSuccess = 0
        lastHistoryAttempt = 0
        lastSignalBarStamp = 0
        lastBounceBarStamp = 0
        lastBridgeEntryBarStamp = 0
        lastAlertPrice = 0
        indicatorVotes = []
        buyVotes = 0
        sellVotes = 0
        liveEntry = 0
        liveSL = 0
        liveTP1 = 0
        liveTP2 = 0
        openReference = 0
        sessionHigh = 0
        sessionLow = 0
        deltaValue = 0
        deltaPercent = 0
        spotPrice = 0
        bidPrice = 0
        askPrice = 0
        lastSpotMid = 0
        lastSpotChange = 0
        scalpCandles = []
        hasLoadedScalpHistory = false
        scalp15Bias = "SYNCING"
        scalp5Bias = "SYNCING"
        lastScalpStructureRefresh = 0
        lastScalpHistoryAttempt = 0
        lastSigFeedRequest = 0
        isConnected = false
        overallSignal = bridge ? "WAITING FOR GOLD24-7 DATA" : "ANALYZING"
        tradePlanText = bridge ? "Waiting for GOLD24-7 data from MT5 bridge" : "Analyzing H1 + M15 + M5 structure..."
        if bridge { applyBridgeSeriesToEngine(forceEvaluate: true) }
    }

    private func bridgeStreamURL() -> String {
        let custom = cleanURLString(mt5StreamUrl)
        return custom.isEmpty ? normalizedWebhookURL() : custom
    }

    @MainActor
    private func postBridgeRequest(_ urlString: String, action: String, tf: Int, full: Bool) async {
        guard let url = URL(string: urlString) else { return }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": action, "source": "APP", "symbol": Self.streamSymbol,
                                                                     "tf": tf, "full": full ? 1 : 0, "ts": Int(Date().timeIntervalSince1970)])
        await gatedPublish(req)
    }

    /// Gold is tradable when Strategy auto (last saved) or AI Watcher is on.
    // 3.2.17: the old app strategies (Normal, Scalping, Bounce, Sniper, Layers) are an enabled gold path while Auto Trade is
    // running (Start Trade). Auto Trade stays the only switch for them: OFF = alerts only. `goldStrategy` (the EA's own
    // tag-R strategy) is NOT touched by this.
    var oldStrategiesActive: Bool { normalMode || scalpMode || bounceMode || sniperMode || layersMode }
    /// Is the old strategy behind this order tag explicitly switched ON on the Signals tab?
    func oldStrategyOn(_ tag: String) -> Bool {
        switch tag {
        case "N": return normalMode && normalActive
        case "S": return scalpMode
        case "B": return bounceMode
        case "P": return sniperMode
        case "L", "F": return layersMode
        default: return false
        }
    }
    var oldStrategiesCanTrade: Bool { masterPowerOn && isAutoTradeEnabled && oldStrategiesActive }
    /// 3.2.39: the central gold gate asks the switch of the method behind the order tag. Simple (I V M D T C) and structure
    /// (1-5) tags use their own switch (they were refused unless Gold Strategy was ON); Gold Strategy no longer lets any tag through.
    func methodSwitchOn(_ tag: String) -> Bool {
        if let w = MorningTrade.setup(forTag: tag) { return watchOn(w) && MorningTrade.allowTrades(w) }     // 3.2.40: morning setups J K Q: their own "Allow trades" switch (default OFF)
        if tag.hasPrefix("W") { return false }
        switch tag {
        case "A": return aiWatcherEnabled
        case "X": return proAnyEnabled
        case "H": return breakoutMode
        case "E": return smallTrendMode
        case "R": return goldStrategyEnabled
        default:
            if let n = NewStrategy.allCases.first(where: { $0.tag == tag }) { return newStrategyOn(n) }
            if let x = StructStrategy.allCases.first(where: { $0.tag == tag }) { return structOn(x) }
            return oldStrategiesCanTrade && oldStrategyOn(tag)
        }
    }
    var goldTradingEnabled: Bool { goldStrategyEnabled || aiWatcherEnabled || proAnyEnabled || breakoutMode || smallTrendMode || levelBounceMode || scalperOn || oldStrategiesCanTrade }   // 4.1.0: + Level Scalper (EA-side)

    // 3.2.39 (bridge v3.45): the EA's own gold strategy (tag R) keeps only Sniper on 4H and Breakout on 1H. It no longer
    // follows the Signals-tab modes; default Sniper 4H. Still OFF unless goldStrategy is ON.
    @AppStorage("gold_strategy_mode_v2") var goldStrategyModeV2: String = "sniper"
    func goldStrategyModeForBridge() -> String { goldStrategyModeV2 == "breakout" ? "breakout" : "sniper" }

    func goldStrategyTfForBridge() -> String { goldStrategyModeForBridge() == "breakout" ? "1h" : "4h" }
    var goldRMode: GoldRMode { goldStrategyModeForBridge() == "breakout" ? .breakout : .sniper }
    /// 3.2.39: Gold strategy R follows the 12-month backtest gate like every other method (its row in the Backtest tab):
    /// with the gate ON and the row red / missing / stale, the EA gets goldStrategy = false.
    var goldRBridgeOn: Bool { masterPowerOn && goldStrategyEnabled && backtestGateBlock(BTMethod.of(goldRMode)) == nil }
    func setGoldStrategyMode(_ mode: GoldRMode) {
        goldStrategyModeV2 = mode.rawValue
        scheduleBridgeConfigPush()
    }

    func setAIWatcherEnabled(_ enabled: Bool) {
        aiWatcherEnabled = enabled
        scheduleBridgeConfigPush()
    }

    func setGoldStrategyEnabled(_ enabled: Bool) {
        goldStrategyEnabled = enabled
        scheduleBridgeConfigPush()
    }

    func setAIBreakevenEnabled(_ enabled: Bool) {
        aiBreakevenEnabled = enabled
        scheduleBridgeConfigPush()
    }

    var aiMaxPositionsClamped: Int { min(max(aiMaxPositions, 1), 10) }

    func setAIMaxPositions(_ value: Int) {
        aiMaxPositions = min(max(value, 1), 10)
        scheduleBridgeConfigPush()
    }

    @MainActor
    @discardableResult
    func pushAIWatcherConfig() async -> Bool {
        let urlString = normalizedWebhookURL()
        guard let url = URL(string: urlString), !urlString.isEmpty else { return false }
        let active = masterPowerOn && aiWatcherEnabled
        let goldTrading = masterPowerOn && goldTradingEnabled
        let layers = layersMode ? layersCountClamped : 1
        let isMicro = mt5Symbol.uppercased().contains("MICRO")
        let stepVal: Double = (layersMode && layersLotIncrease) ? (isMicro ? layersStepMicro : layersStepStd) : 0.0
        let maxLotVal: Double = layersMode ? (isMicro ? layersMaxMicro : layersMaxStd) : 0.0
        let lotVal: Double = layersMode ? (isMicro ? layersLotMicro : layersLotStd) : mt5LotSize
        let entryTypeStr: String = useLimitEntry ? "LIMIT" : "MARKET"
        let ts = Int(Date().timeIntervalSince1970)
        let secret = mt5WebhookSecret.trimmingCharacters(in: .whitespacesAndNewlines)

        var payload: [String: Any] = [
            "action": "AI_CONFIG",
            "source": "APP",
            "enabled": active,
            "minConf": aiWatcherMinConf,
            "scalpMode": scalpMode,
            "bounceMode": bounceMode,
            "layersMode": layersMode,
            "fastLayersMode": false,
            "sniperMode": sniperMode,
            "runWithNormal": runWithNormal,
            "layers": layers,
            "lot": lotVal,
            "lotStep": stepVal,
            "layerMaxLot": maxLotVal,
            "entryType": entryTypeStr,
            "aiBreakeven": aiBreakevenEnabled,
            "aiMaxPositions": aiMaxPositionsClamped,
            "goldTrading": goldTrading,
            "goldSymbol": mt5Symbol,
            "goldLot": mt5LotSize,
            "aiSetups": aiSetupsPayload,
            "aiTimeframe": aiTimeframeClamped,     // bridge v3.33: minutes (5, 15, 30, 60, 240); unsigned like goldLot
            "aiAlertsOnly": aiAlertsOnly || (AutoPick.analyzeOnly || AnalyzeTrade.onlyActive),          // bridge v3.33: true = the AI alerts but the EA sends no order
            "aiGeminiConfirm": aiGeminiConfirm,    // bridge v3.40: true = Gemini must agree before an AI order (unsigned like aiAlertsOnly)
            "goldStrategy": goldRBridgeOn && !(AutoPick.analyzeOnly || AnalyzeTrade.onlyActive),   // 4.6.1: Analyze only = EA-side methods stop
            "goldMode": goldStrategyModeForBridge(),
            "goldTf": goldStrategyTfForBridge(),
            "sameDirMax": maxSameDirClamped,       // bridge v3.45 (unsigned like goldLot): max gold positions per direction, all tags
            // bridge v3.37 Level Bounce (tag G), unsigned like goldLot; the EA finds the signals and places the orders
            "lbOn": masterPowerOn && levelBounceMode && !(AutoPick.analyzeOnly || AnalyzeTrade.onlyActive),
            "lbTf": levelBounceTFClamped,
            "lbExit": levelBounceExitMode == 1 ? 1 : 0,
            "lbSL": levelBounceSLClamped,
            "lbTP": levelBounceTPClamped,
            "lbBE": levelBounceBE,
            "lbMaxPos": levelBounceMaxPositions,
            "lbLot": levelBounceLot,
            "lbTrend": levelBounceTrend,
            // bridge v3.38 (unsigned): Small Trend limit entry / breakeven / trend filter, Level Bounce limit entry
            "stLimit": smallTrendLimitEntry,
            "stLimitATR": smallTrendLimitATRClamped,
            "stLimitBars": smallTrendLimitBarsClamped,
            "stBE": smallTrendBE,
            "stTrend": smallTrendTrend,
            "lbLimit": levelBounceLimitEntry,
            // bridge v3.42 (unsigned): "Only trade when backtest is green" for the EA-side strategies (ON by default)
            "lbBtGate": BacktestGate.gateOn(.levelBounce),
            "lbBtLb": BacktestGate.lookback(.levelBounce),
            "aiBtGate": BacktestGate.gateOn(.aiWatcher),
            "aiBtLb": BacktestGate.lookback(.aiWatcher),
            "btPushMin": BTConfig.scheduleMinutes(),
            // bridge v3.49 (unsigned): Level Scalper (tag P), the EA places / trails the orders
            // bridge v3.57 (unsigned): AMD + iFVG (tag F), the EA finds the setup and places the order
            "beAllOn": beAllOn,                                   // bridge v3.60: break-even at +R for app / Analyze trades
            "beAllR": min(max(beAllR, 0.3), 5),
            "nlOn": nearLockOn,
            "elOn": EarlyLock.on && EarlyLock.percent < 100,      // bridge v3.63: Early lock, every tab
            "elAt": Double(EarlyLock.percent) / 100,
            "elRise": EarlyLock.rising,
            "afOn": masterPowerOn && amdFvgOn && !(AutoPick.analyzeOnly || AnalyzeTrade.onlyActive),
            "afRR": min(max(amdFvgRR, 0.5), 6),
            "afMaxSL": min(max(amdFvgMaxSL, 3), 60),
            "afLot": min(max(amdFvgLot, 0), 100),
            "afMax": min(max(amdFvgMaxPos, 1), 4),
            "afHtf": amdFvgHtf,
            "afTrendTf": [1, 2, 3].contains(amdFvgTrendTf) ? amdFvgTrendTf : 1,
            "afOnly": amdFvgOnly,
            "afLive": amdFvgLive,
            // bridge v3.61 (unsigned): NEWS orders (tag NW), placed and watched by the EA itself
            "nwOn": masterPowerOn && isAutoTradeEnabled && newsOn && !AgainstTrade.anyOn,
            "nwLive": newsLive,
            "nwDist": min(max(newsDist, 2), 30), "nwSL": min(max(newsSL, 3), 40), "nwRR": min(max(newsRR, 0.5), 5),
            "nwLot": min(max(newsLot, 0), 100), "nwSpread": min(max(newsMaxSpread, 0.3), 5),
            "nwEv": NewsCalendar.payload(now: Date().timeIntervalSince1970, kinds: newsKinds),
            "scOn": masterPowerOn && scalperOn && !(AutoPick.analyzeOnly || AnalyzeTrade.onlyActive),
            "scTf": scalperTFClamped,
            "scMode": scalperMode == 1 ? 1 : 0,
            "tradeHours": tradeHoursPayload,             // 4.4.0 (bridge v3.53): trading hours per method, Dubai minutes
            "scLot": min(max(scalperLot, 0), 5),
            "scMaxPos": min(max(scalperMaxPos, 1), 4),
            "scEntryR": min(max(scalperEntryR, 0), 1),
            "scStopR": min(max(scalperStopR, 0.01), 2),
            "scTrailR": min(max(scalperTrailR, 0.01), 2),
            "scMinStop": min(max(scalperMinStop, 0.2), 50),
            "scMaxSpread": min(max(scalperMaxSpread, 0), 10),
            "scHoldMin": min(max(scalperHoldMin, 0), 1440),
            "scNews": scalperNews,
            "scGate": scalperGate,
            "scGateN": min(max(scalperGateN, 20), 300),
            "scGatePF": min(max(scalperGatePF, 0.5), 10),
            "scAlerts": scalperAlerts,
            "maxSL": maxSLClamped,                     // bridge v3.47 (unsigned): global Max SL ($) for the EA's own trades, 0 = off   // bridge v3.42: push new M5 bars (BTHIST) + replay every 60 / 240 / 1440 min
            "ts": ts
        ]
        if !secret.isEmpty {
            let canonical = "AI_CONFIG|\(active ? 1 : 0)|\(aiWatcherMinConf)|\(layers)|\(entryTypeStr)|\(ts)"
            let key = SymmetricKey(data: Data(secret.utf8))
            let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: key)
            payload["sig"] = mac.map { String(format: "%02x", $0) }.joined()
        }

        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        return await gatedPublish(req)
    }

    /// Sends the shared Connect symbol and lot to the bridge (AI_CONFIG only).
    func pushGoldSelectionToBridge() async {
        scheduleBridgeConfigPush()
    }

    /// Debounced ~2 s. Identical content is not published again until a real change, a forced launch/reconnect, or a 20 min safety resync.
    func scheduleBridgeConfigPush(force: Bool = false) {
        if force { bridgeConfigForce = true }
        bridgeConfigPushTask?.cancel()
        let ns: UInt64 = (force || bridgeConfigForce) ? 200_000_000 : 2_000_000_000
        bridgeConfigPushTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: ns)
            if Task.isCancelled { return }
            let forced = self.bridgeConfigForce
            self.bridgeConfigForce = false
            await self.publishBridgeConfigIfNeeded(force: forced)
        }
    }

    @MainActor
    func publishBridgeConfigIfNeeded(force: Bool = false) async {
        guard masterPowerOn, !normalizedWebhookURL().isEmpty else { return }
        let hash = bridgeConfigContentHash()
        let now = Date().timeIntervalSince1970
        let safetyDue = lastBridgeConfigSentAt > 0 && now - lastBridgeConfigSentAt >= 20 * 60
        if !force && !safetyDue && !bridgeConfigPending && hash == lastBridgeConfigHash { return }
        // 3.2.15: a launch / foreground "force" within 3 min of an identical send is skipped (no message spam)
        if force && !bridgeConfigPending && hash == lastBridgeConfigHash && now - lastBridgeConfigSentAt < 180 { return }
        if now < publishPausedUntil { bridgeConfigPending = true; return }   // paused by ntfy.sh: send the newest config afterwards
        if await pushAIWatcherConfig() {
            lastBridgeConfigHash = hash
            lastBridgeConfigSentAt = Date().timeIntervalSince1970
            bridgeConfigPending = false
        } else {
            bridgeConfigPending = true
        }
    }

    func bridgeConfigContentHash() -> String {
        let goldTrading = masterPowerOn && goldTradingEnabled
        let layers = layersMode ? layersCountClamped : 1
        var parts: [String] = []
        parts.append("AI|\(masterPowerOn && aiWatcherEnabled ? 1 : 0)|\(aiWatcherMinConf)|\(layers)|\(useLimitEntry ? "LIMIT" : "MARKET")|\(aiSetupsPayload)|\(scalpMode ? 1 : 0)|\(bounceMode ? 1 : 0)|\(layersMode ? 1 : 0)|\(sniperMode ? 1 : 0)|\(aiBreakevenEnabled ? 1 : 0)|\(aiMaxPositionsClamped)|\(goldTrading ? 1 : 0)|\(mt5Symbol)|\(String(format: "%.2f", mt5LotSize))|\(signalConsensusPct)|\(goldRBridgeOn ? 1 : 0)|\(goldStrategyModeForBridge())|\(goldStrategyTfForBridge())|\(aiTimeframeClamped)|\(aiAlertsOnly ? 1 : 0)")
        parts.append("LB|\(masterPowerOn && levelBounceMode ? 1 : 0)|\(levelBounceTFClamped)|\(levelBounceExitMode)|\(levelBounceSLClamped)|\(levelBounceTPClamped)|\(levelBounceBE ? 1 : 0)|\(levelBounceMaxPositions)|\(String(format: "%.2f", levelBounceLot))|\(levelBounceTrend ? 1 : 0)")
        parts.append("GC|\(aiGeminiConfirm ? 1 : 0)")
        parts.append("HR|" + tradeHoursPayload)
        parts.append("SC|\(masterPowerOn && scalperOn ? 1 : 0)|\(scalperMode)|\(scalperTFClamped)|\(scalperLot)|\(scalperMaxPos)|\(scalperEntryR)|\(scalperStopR)|\(scalperTrailR)|\(scalperMinStop)|\(scalperMaxSpread)|\(scalperHoldMin)|\(scalperNews ? 1 : 0)|\(scalperGate ? 1 : 0)|\(scalperGateN)|\(scalperGatePF)|\(scalperAlerts ? 1 : 0)")
        parts.append("NW|\(masterPowerOn && isAutoTradeEnabled && newsOn ? 1 : 0)|\(newsLive ? 1 : 0)|\(newsDist)|\(newsSL)|\(newsRR)|\(newsLot)|\(newsMaxSpread)|"
                     + NewsCalendar.payload(now: Date().timeIntervalSince1970, kinds: newsKinds))      // 4.16.0: a change reaches the EA at once
        parts.append("AF|\(amdFvgOn ? 1 : 0)|\(amdFvgRR)|\(amdFvgMaxSL)|\(amdFvgLot)|\(amdFvgMaxPos)|\(amdFvgHtf ? 1 : 0)|\(amdFvgTrendTf)|\(amdFvgOnly ? 1 : 0)|\(amdFvgLive ? 1 : 0)|NL|\(nearLockOn ? 1 : 0)|EL|\(EarlyLock.on ? 1 : 0)|\(EarlyLock.percent)|\(EarlyLock.rising ? 1 : 0)|BE|\(beAllOn ? 1 : 0)|\(beAllR)")   // 4.16.0: these waited up to 20 min before
        parts.append("SD|\(maxSameDirClamped)|ONLY|\(AnalyzeTrade.onlyActive ? 1 : 0)|\(AgainstTrade.anyOn ? 1 : 0)")      // 4.19.0: "only this tab trades" reaches the EA at once
        parts.append("BT|\(BacktestGate.gateOn(.levelBounce) ? 1 : 0)|\(BacktestGate.lookback(.levelBounce))|\(BacktestGate.gateOn(.aiWatcher) ? 1 : 0)|\(BacktestGate.lookback(.aiWatcher))|\(BTConfig.scheduleMinutes())")
        parts.append("ST|\(smallTrendLimitEntry ? 1 : 0)|\(smallTrendLimitATRClamped)|\(smallTrendLimitBarsClamped)|\(smallTrendBE ? 1 : 0)|\(smallTrendTrend ? 1 : 0)|\(levelBounceLimitEntry ? 1 : 0)")
        let digest = SHA256.hash(data: Data(parts.joined(separator: ";").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // Reads PRICE / TFB (and old BARS) messages from the topic: every 6 s in the foreground, every 15 s in the background.
    // Foreground: STREAM every 4 min (live price for the chart, the EA streams for 5 min; it also renews the signal feed).
    // Background: SIGFEED every 50 min (the EA sends bars after each candle close for 70 min).
    // A full history (4 messages) is asked for only when bars are missing or have a gap (max once per 10 min).
    /// FREEZE-FIX: at launch the topic is read with since=12h (the cursor is not saved), which can be thousands of EA messages (several MB).
    /// Every ingest function below then walks all of it on the MAIN thread, so the app froze and, because the same download happens at every
    /// start, stayed on a black screen. Only the newest messages matter (older orders / fills are stale anyway): keep the tail.
    private static func recentNtfyTail(_ text: String, maxLines: Int = 500, maxBytes: Int = 1_200_000) -> String {
        guard text.utf8.count > maxBytes else { return text }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        var kept: [Substring] = []
        var bytes = 0
        for line in lines.reversed() {
            bytes += line.utf8.count + 1
            if kept.count >= maxLines || bytes > maxBytes { break }
            kept.append(line)
        }
        return kept.reversed().joined(separator: "\n")
    }

    @MainActor
    private func applyNtfyPollText(_ fullText: String) async {
        lastNtfyPollOK = Date().timeIntervalSince1970
        let text = Self.recentNtfyTail(fullText)
        let snapshot = text
        let prefix = Self.streamSymbol
        let specs = await Task.detached(priority: .utility) { BrokerAccountSpecs.ingest(fromNtfy: snapshot) }.value
        let stream = await Task.detached(priority: .utility) { BridgeStream.parse(snapshot, symbolPrefix: prefix) }.value
        applyBrokerSpecRows(specs)
        ingestBrokerQuotes(fromNtfy: text)
        ingestTradeFills(fromNtfy: text)
        ingestSignalAcks(fromNtfy: text)
        ingestOrderRejects(fromNtfy: text)
        rememberNtfyCursor(fromNtfy: text)
        noteEAMessages(fromNtfy: text)
        let abarsBefore = analyzeMT5Stamp
        ingestAnalyzeBars(fromNtfy: text)       // 3.2.33: Analyze chart bars (ABARS) from bridge v3.41
        if analyzeMT5Stamp != abarsBefore, newStrategyAnyOn { await newStrategiesPoll() }   // 3.2.35: a just-closed XM bar arrived: evaluate NOW
        if analyzeMT5Stamp != abarsBefore, structAnyOn { await structStrategiesPoll() }     // 3.2.38
        if analyzeMT5Stamp != abarsBefore, morningNeedsPoll { await morningPoll() }         // 3.2.40: morning setups (J K Q) when allowed
        TradeHistoryStore.shared.ingest(fromNtfy: text)   // 4.5.0: TRADEHIST (closed trades) from bridge v3.54
        await tradeHistoryAutoSyncIfDue()
        await LearningUpload.dueAndRun()   // 4.8.0
        await againstTick()                       // 4.19.0
        await analyzeTradeIfDue(force: analyzeMT5Stamp != abarsBefore)   // also keeps the Analyze results log filling while that tab is closed   // 4.9.0: Analyze Trade 15M/30M/1H (new closed bar = now)
        await analyzeAutoPickIfDue()                      // 4.6.0: Analyze Auto Pick (5-min scan, switches methods)
        BacktestModel.shared.ingest(fromNtfy: text)   // 3.2.34: BTHIST (M5 history) + BTRES (EA backtest) from bridge v3.42
        if text.contains("BTRES") { DispatchQueue.main.async { self.applyAutoTimeframes(reason: "EA backtest result") } }   // 3.2.40: auto timeframe (EA Watcher rows)
        applyBridgeUpdate(stream)
        refreshEAStatus()
        let now = Date().timeIntervalSince1970
        if (lastBridgeConfigSentAt > 0 && now - lastBridgeConfigSentAt >= 20 * 60) || (bridgeConfigPending && now >= publishPausedUntil) {
            await publishBridgeConfigIfNeeded(force: false)
        }
    }

    @MainActor
    func pollBridgeStreamIfDue() async {
        guard masterPowerOn else { return }
        NewsAlert.refresh()                        // 4.18.0: at most once an hour
        let active = UIApplication.shared.applicationState == .active
        let now = Date().timeIntervalSince1970
        // 3.2.21: without the GOLD24-7 chart the topic was read only once a minute (kept low for free ntfy.sh). With a paid-plan
        // token the free-tier request limits no longer apply, so the app reads it every 15 s while open (fills / rejects / EA status arrive sooner).
        let paidToken = !ntfyAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let interval: TimeInterval = usesBridgeChart ? (active ? 6 : 15) : ((paidToken && active) ? 15 : 60)
        guard now - lastStreamPoll >= interval, now >= streamPollBackoffUntil else { return }
        lastStreamPoll = now
        let commandURL = normalizedWebhookURL()
        let streamURL = bridgeStreamURL()
        guard !commandURL.isEmpty, !streamURL.isEmpty else { return }

        let since = streamCursor.isEmpty ? "12h" : streamCursor
        if let pollURL = URL(string: streamURL + "/json?poll=1&since=" + since) {
            var preq = URLRequest(url: pollURL)
            applyNtfyAuth(&preq)
            preq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            preq.timeoutInterval = 10
            if let (data, resp) = try? await noCacheSession.data(for: preq) {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 429 {
                    // ntfy rate limit: back off 30, 60, 120 s (max 300 s) instead of polling into it
                    streamPoll429 += 1
                    let ra = Double((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
                    streamPollBackoffUntil = now + max(min(30 * pow(2, Double(streamPoll429 - 1)), 300), min(ra + 2, 900))
                    notePollRateLimited(resp as? HTTPURLResponse)
                } else if code == 200, let text = String(data: data, encoding: .utf8) {
                    streamPoll429 = 0
                    await applyNtfyPollText(text)
                }
            }
        }
        guard masterPowerOn, usesBridgeChart else { return }

        let tf = ((scalpMode && !layersMode) || breakoutMode || smallTrendMode || levelBounceMode) ? 5 : bridgeEntryTF   // scalping needs M5 updates (paused while LAYERS is ON)
        let wantFull = bridgeNeedsFull && now - lastFullRequest >= 600
        if active && now - lastStreamRequest >= 240 {
            lastStreamRequest = now
            lastSigFeedRequest = now
            lastSigFeedTF = tf
            if wantFull { lastFullRequest = now }
            await postBridgeRequest(commandURL, action: "STREAM", tf: tf, full: wantFull)
        } else if now - lastSigFeedRequest >= 3000 || lastSigFeedTF != tf || wantFull {
            lastSigFeedRequest = now
            lastSigFeedTF = tf
            if wantFull { lastFullRequest = now }
            await postBridgeRequest(commandURL, action: "SIGFEED", tf: tf, full: wantFull)
        }
    }

    @MainActor
    private func applyBridgeUpdate(_ u: BridgeStreamUpdate) {
        if let id = u.lastId { streamCursor = id }
        let newer = u.priceTime > streamPriceTime
        if newer {
            streamBid = u.bid
            streamAsk = u.ask
            streamPriceTime = u.priceTime
        }
        if !u.bars.isEmpty || newer {
            streamCandles = BridgeStream.merge(streamCandles, bars: u.bars, bid: newer ? u.bid : 0, priceTime: newer ? u.priceTime : 0)
        }
        for ch in u.chunks { mergeBridgeChunk(ch) }
        guard usesBridgeChart else { return }
        if newer { applyBridgeTick() }
        if !u.chunks.isEmpty { applyBridgeSeriesToEngine() }
        refreshFeedStatus()
    }

    private func mergeBridgeChunk(_ ch: BridgeSeriesChunk) {
        guard [5, 15, 30, 60].contains(ch.tf), !ch.bars.isEmpty else { return }
        if ch.full {
            bridgeSeries[ch.tf] = Array(ch.bars.suffix(300))
            bridgeGapTFs.remove(ch.tf)
        } else {
            let cur = bridgeSeries[ch.tf] ?? []
            // updates overlap the previous one; no overlap = missed updates -> ask for a full history
            if let lastT = cur.last?.time, let firstNew = ch.bars.first?.time, firstNew <= lastT {
            } else {
                bridgeGapTFs.insert(ch.tf)
            }
            var byTime: [TimeInterval: GoldCandle] = [:]
            for c in cur { byTime[c.time.timeIntervalSince1970] = c }
            for c in ch.bars { byTime[c.time.timeIntervalSince1970] = c }
            bridgeSeries[ch.tf] = Array(byTime.values.sorted { $0.time < $1.time }.suffix(300))
        }
        if let lastClosed = bridgeSeries[ch.tf]?.last {
            if let f = bridgeForming[ch.tf], f.time <= lastClosed.time { bridgeForming[ch.tf] = nil }
            bridgeProvisional[ch.tf] = (bridgeProvisional[ch.tf] ?? []).filter { $0.time > lastClosed.time }
        }
    }

    // New GOLD24-7 bid/ask: becomes the app's live price (header, Live Activity, signal entry, trade tracking).
    @MainActor
    private func applyBridgeTick() {
        let bid = streamBid
        let ask = streamAsk
        guard bid > 0 else { return }
        let mid = (bid + ask) / 2.0
        for tf in [5, 15, 30, 60] {
            let sec = Double(tf * 60)
            var start = floor(streamPriceTime / sec) * sec
            // never before the bar after the last closed one (PC clock a bit behind the broker)
            if let lastClosed = bridgeSeries[tf]?.last { start = max(start, lastClosed.time.timeIntervalSince1970 + sec) }
            if var f = bridgeForming[tf], f.time.timeIntervalSince1970 == start {
                f.close = bid
                f.high = max(f.high, bid)
                f.low = min(f.low, bid)
                bridgeForming[tf] = f
            } else {
                var open = bridgeSeries[tf]?.last?.close ?? bid
                if let prev = bridgeForming[tf], prev.time.timeIntervalSince1970 < start {
                    // time crossed the candle boundary: keep the finished bar on the chart until the real bar arrives
                    bridgeProvisional[tf] = Array(((bridgeProvisional[tf] ?? []) + [prev]).suffix(12))
                    open = prev.close
                }
                bridgeForming[tf] = GoldCandle(time: Date(timeIntervalSince1970: start), open: open, high: max(open, bid), low: min(open, bid), close: bid, volume: 1)
            }
        }

        isConnected = bridgePriceFresh
        bidPrice = bid
        askPrice = ask
        spotPrice = mid
        lastTickTime = Self.nowString()
        if openReference == 0 { openReference = mid }
        deltaValue = mid - openReference
        deltaPercent = (deltaValue / openReference) * 100.0
        if sessionHigh == 0 || mid > sessionHigh { sessionHigh = mid }
        if sessionLow == 0 || mid < sessionLow { sessionLow = mid }

        if hasLoadedRealHistory, let f = bridgeForming[bridgeEntryTF], let last = candles.last, last.time <= f.time {
            candles[candles.count - 1] = f
        }
        if scalpMode, hasLoadedScalpHistory, let f = bridgeForming[5], let last = scalpCandles.last, last.time <= f.time {
            scalpCandles[scalpCandles.count - 1] = f
        }
        trackAutoTradeOutcome(livePrice: mid)
        checkLockedTradeOutcome(livePrice: mid)
        refreshNormalPreview(livePrice: mid)
        if isIslandActive { startOrUpdateDynamicIsland() }
    }

    // GOLD24-7 bars -> 1H trend, 30M confirm and entry-timeframe candles (same rules as the spot feed).
    // Signals are evaluated once per newly closed entry bar.
    @MainActor
    private func applyBridgeSeriesToEngine(forceEvaluate: Bool = false) {
        guard usesBridgeChart else { return }
        let now = Date().timeIntervalSince1970
        let h1 = (bridgeSeries[60] ?? []).map(\.close)
        if h1.count >= 205, let last = h1.last {
            let e50 = Self.ema(h1, period: 50)
            let e200 = Self.ema(h1, period: 200)
            if e50 > e200 && last > e50 {
                h1TrendBias = "BULLISH"
            } else if e50 < e200 && last < e50 {
                h1TrendBias = "BEARISH"
            } else {
                h1TrendBias = "NEUTRAL"
            }
        } else {
            h1TrendBias = "SYNCING"
        }
        let m30 = (bridgeSeries[30] ?? []).map(\.close)
        if m30.count >= 205 {
            m30ConfirmBias = Self.ema(m30, period: 50) > Self.ema(m30, period: 200) ? "BULLISH" : "BEARISH"
        } else {
            m30ConfirmBias = "SYNCING"
        }
        if h1.count >= 205 && m30.count >= 205 { lastHTFSuccess = now }
        lastHTFRefresh = now

        // Scalping on GOLD24-7: 15M trend + 5M confirm + 5M entry candles from the bridge
        var scalpNewBar = false
        if scalpMode {
            let c15 = (bridgeSeries[15] ?? []).map(\.close)
            if c15.count >= 205, let last = c15.last {
                let e50 = Self.ema(c15, period: 50)
                let e200 = Self.ema(c15, period: 200)
                scalp15Bias = (e50 > e200 && last > e50) ? "BULLISH" : ((e50 < e200 && last < e50) ? "BEARISH" : "NEUTRAL")
            } else { scalp15Bias = "SYNCING" }
            let m5 = bridgeSeries[5] ?? []
            let c5 = m5.map(\.close)
            if c5.count >= 60, let last = c5.last {
                let e20 = Self.ema(c5, period: 20)
                let e50 = Self.ema(c5, period: 50)
                scalp5Bias = (e20 > e50 && last > e20) ? "BULLISH" : ((e20 < e50 && last < e20) ? "BEARISH" : "NEUTRAL")
            } else { scalp5Bias = "SYNCING" }
            if m5.count >= 61, !bridgeGapTFs.contains(5), let last5 = m5.last {
                var sc = Array(m5.suffix(299))
                if let f = bridgeForming[5], f.time > last5.time { sc.append(f) } else {
                    sc.append(GoldCandle(time: last5.time.addingTimeInterval(300), open: last5.close, high: last5.close, low: last5.close, close: last5.close, volume: 1))
                }
                scalpCandles = sc
                hasLoadedScalpHistory = true
                let st = last5.time.timeIntervalSince1970
                scalpNewBar = st != lastBridgeScalpStamp
                lastBridgeScalpStamp = st
            } else {
                hasLoadedScalpHistory = false
            }
        }

        let tf = bridgeEntryTF
        let entry = bridgeSeries[tf] ?? []
        guard bridgeHistoryReady, let lastClosed = entry.last else {
            hasLoadedRealHistory = false
            candles = []
            applySignalGate()
            return
        }
        var c = Array(entry.suffix(299))
        if let f = bridgeForming[tf], f.time > lastClosed.time {
            c.append(f)
        } else {
            let p = lastClosed.close
            c.append(GoldCandle(time: lastClosed.time.addingTimeInterval(Double(tf * 60)), open: p, high: p, low: p, close: p, volume: 1))
        }
        candles = c
        hasLoadedRealHistory = true
        sessionHigh = entry.suffix(60).map(\.high).max() ?? sessionHigh
        sessionLow = entry.suffix(60).map(\.low).min() ?? sessionLow

        let stamp = lastClosed.time.timeIntervalSince1970
        let live = bridgePriceFresh ? (streamBid + streamAsk) / 2.0 : lastClosed.close
        if forceEvaluate || stamp != lastBridgeEntryBarStamp || indicatorVotes.isEmpty {
            lastBridgeEntryBarStamp = stamp
            evaluateMultiTimeframeSignals(livePrice: live)        // normal + bounce + scalp
        } else if scalpNewBar {
            evaluateScalpLayer(livePrice: live)                   // new 5M bar only
        }
    }

    // Chart candles for the selected timeframe button (real GOLD24-7 bars + forming bar); old bridge: 1M bars.
    // All received bars (up to 300) so the chart can be scrolled back; the view shows a zoomable window.
    var bridgeChartBars: [GoldCandle] {
        let tf = bridgeEntryTF
        guard let series = bridgeSeries[tf], let last = series.last else { return Array(streamCandles.suffix(90)) }
        var bars = series
        bars += (bridgeProvisional[tf] ?? []).filter { $0.time > last.time }
        if let f = bridgeForming[tf], f.time > (bars.last?.time ?? last.time) { bars.append(f) }
        return bars
    }

    // Open trade drawn on the chart (TradingView-style position tool): the app's open auto trade, else (MetaApi mode)
    // the first open MT5 position of the current feed's symbol. SL is the active SL (entry once breakeven moved).
    struct ChartPosition: Identifiable {
        let id: String
        let label: String
        let dir: String
        let entry: Double
        let sl: Double
        let tp1: Double
        let tp2: Double
        let time: Date?
        let beMoved: Bool
        var layers: Int = 1
    }
    // Every open tracked auto trade (normal / scalp / bounce); in MetaApi mode without app trades, the MT5 positions.
    var chartPositions: [ChartPosition] {
        let auto = openAutoTrades.values.flatMap { $0 }.sorted { $0.time < $1.time }.enumerated().map { idx, t in
            ChartPosition(id: "\(t.strategy)-\(Int(t.time))-\(idx)", label: t.layers > 1 ? "\(t.strategy)×\(t.layers)" : t.strategy,
                          dir: t.dir.uppercased().contains("BUY") ? "BUY" : "SELL",
                          entry: t.entry, sl: t.beMoved ? t.entry : t.sl, tp1: t.tp1, tp2: t.tp2,
                          time: Date(timeIntervalSince1970: t.time), beMoved: t.beMoved, layers: t.layers)
        }
        if !auto.isEmpty { return auto }
        let want = Self.streamSymbol.uppercased()
        let bridge = usesBridgeChart
        return mt5OpenPositions.filter { $0.symbol.uppercased().hasPrefix(want) == bridge && $0.openPrice > 0 }.map { p in
            ChartPosition(id: "mt5-" + p.id, label: "MT5", dir: p.type, entry: p.openPrice, sl: p.sl, tp1: p.tp, tp2: p.tp, time: nil, beMoved: false)
        }
    }
    var chartPosition: ChartPosition? { chartPositions.last }

    @MainActor
    func signInAndConnectMT5() async {
        guard masterPowerOn else {
            isMT5Connecting = false
            mt5StatusMessage = "Power is OFF · turn power ON to connect"
            return
        }
        let cleanServer = mt5Server.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLogin = mt5Login.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanToken = mt5ApiToken.trimmingCharacters(in: .whitespacesAndNewlines)

        self.mt5Server = cleanServer
        self.mt5Login = cleanLogin

        if mt5ConnectionMode == "Custom Webhook / EA" {
            let cleanWebhook = normalizedWebhookURL()
            guard !cleanWebhook.isEmpty, URL(string: cleanWebhook) != nil else {
                isMT5Connecting = false
                mt5StatusMessage = "Enter a valid Webhook / EA Bridge URL (e.g. https://ntfy.sh/...)"
                return
            }
            self.mt5WebhookUrl = cleanWebhook
            self.lastWebhookSendTime = 0
            self.isMT5Connected = true
            self.isMT5Connecting = false
            let label = cleanLogin.isEmpty ? "EA Bridge" : "\(cleanServer) (#\(cleanLogin))"
            // FIX: do not claim "Connected" before the EA answered. The EA already replies to CONNECT.
            self.mt5StatusMessage = "Webhook set · checking EA… · \(label)"
            self.isMT5Connecting = true
            let confirmed = await verifyWebhookBridge(url: cleanWebhook)
            self.isMT5Connecting = false
            if let accType = confirmed {
                if accType == "DEMO" || accType == "REAL" { self.eaAccountType = accType }
                self.mt5StatusMessage = "Connected via Webhook · EA confirmed (\(accType)) · \(label)"
                self.refreshEAStatus()
                let haptic = UINotificationFeedbackGenerator()
                haptic.notificationOccurred(.success)
            } else {
                // 3.2.15: no EA reply yet is NOT proof the EA is dead (ntfy.sh can block its replies). Never show a stale
                // "last seen"; show what is actually known and keep listening - the card turns green on the first MT5 message.
                self.refreshEAStatus(force: true)
                let haptic = UINotificationFeedbackGenerator()
                haptic.notificationOccurred(.warning)
            }
            return
        }

        guard !cleanServer.isEmpty, !cleanLogin.isEmpty, !mt5Password.isEmpty else {
            mt5StatusMessage = "Enter Broker Server, Login ID, and Password"
            return
        }

        isMT5Connecting = true
        mt5StatusMessage = "Authenticating MT5 account..."

        guard !cleanToken.isEmpty else {
            isMT5Connecting = false
            mt5StatusMessage = "Enter your MetaApi Auth Token to connect MT5"
            return
        }

        let existingId = mt5AccountId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !existingId.isEmpty {
            await deployMetaApiAccount(accountId: existingId, token: cleanToken)
            let ok = await verifyMetaApiAccount(accountId: existingId, token: cleanToken)
            isMT5Connecting = false
            if ok {
                isMT5Connected = true
                mt5StatusMessage = "Connected · \(cleanServer) (#\(cleanLogin))"
                await refreshMT5AccountAndPositions()
            } else {
                mt5StatusMessage = "Invalid Account ID or Token — check credentials"
            }
            return
        }

        guard let provURL = URL(string: "https://mt-provisioning-api-v1.agiliumtrade.agiliumtrade.ai/users/current/accounts") else {
            isMT5Connecting = false
            return
        }

        let txId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

        var req = URLRequest(url: provURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(cleanToken, forHTTPHeaderField: "auth-token")
        req.setValue(txId, forHTTPHeaderField: "transaction-id")
        req.timeoutInterval = 20

        let payload: [String: Any] = [
            "name": "XAU-Gold-Pro-\(cleanLogin)",
            "type": "cloud",
            "login": cleanLogin,
            "password": mt5Password,
            "server": cleanServer,
            "platform": "mt5",
            "magic": 778899
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, response) = try await noCacheSession.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 500
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if (200...202).contains(code), let accId = json["id"] as? String {
                    self.mt5AccountId = accId
                    self.mt5StatusMessage = "Deploying MT5 terminal..."
                    await deployMetaApiAccount(accountId: accId, token: cleanToken)
                    self.isMT5Connected = true
                    self.isMT5Connecting = false
                    self.mt5StatusMessage = "Connected · \(cleanServer) (#\(cleanLogin))"
                    let haptic = UINotificationFeedbackGenerator()
                    haptic.notificationOccurred(.success)
                    await refreshMT5AccountAndPositions()
                    return
                } else if let errMsg = json["message"] as? String {
                    self.isMT5Connecting = false
                    self.mt5StatusMessage = "MT5 Error: \(errMsg)"
                    return
                }
            }
        } catch {
            self.isMT5Connecting = false
            self.mt5StatusMessage = "Network error: \(error.localizedDescription)"
            return
        }

        isMT5Connecting = false
        mt5StatusMessage = "Could not connect — verify Server name & Token"
    }

    // Sends the EA's existing CONNECT command and waits up to ~45 s for any MT5-sourced reply on the same topic
    // (CONNECTED, PAIRS_CONFIG, AI_CONFIG, SPECS, SIGNAL, FILL, PRICE...). CONNECT is re-sent every ~15 s because the EA
    // may be paused for a few seconds by an ntfy 429 and only reads the topic again afterwards.
    // Returns the EA's account type text (e.g. "DEMO"), "OK" if some other MT5 message answered, or nil if nothing came.
    private func verifyWebhookBridge(url: String) async -> String? {
        guard masterPowerOn, let postURL = URL(string: url) else { return nil }
        let since = Int(Date().timeIntervalSince1970) - 2

        // 3.2.15: ONE CONNECT per tap (the EA answers at most once a minute anyway). Re-sending only burned the
        // 250 messages/day ntfy.sh cap and made the EA publish more replies.
        var req = URLRequest(url: postURL)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "CONNECT", "source": "APP", "ts": Int(Date().timeIntervalSince1970)])
        _ = await gatedPublish(req)

        guard let pollURL = URL(string: url + "/json?poll=1&since=\(since)") else { return nil }
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            var preq = URLRequest(url: pollURL)
            applyNtfyAuth(&preq)
            preq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            preq.timeoutInterval = 8
            guard let (data, resp) = try? await noCacheSession.data(for: preq),
                  let text = String(data: data, encoding: .utf8) else { continue }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 {
                await MainActor.run { self.notePollRateLimited(resp as? HTTPURLResponse) }
                try? await Task.sleep(nanoseconds: 8_000_000_000)   // our own poll was rate-limited: slow down
                continue
            }
            guard code == 200 else { continue }
            await MainActor.run { self.lastNtfyPollOK = Date().timeIntervalSince1970 }
            await MainActor.run { self.ingestBrokerSpecs(fromNtfy: text) }
            let seen = await MainActor.run { self.noteEAMessages(fromNtfy: text) }
            if seen.found { return seen.accountType ?? "OK" }
        }
        return nil
    }

    // MARK: ntfy.sh publish protection (3.2.15)
    // ntfy.sh (public) allows 250 published messages/day and a 60-request burst (+1 per 5 s) per IP. After ANY 429 every
    // app publish (CONNECT, AI_CONFIG, STREAM/SIGFEED) pauses together: Retry-After if sent, else exponential back-off
    // (rate: 30 s .. 10 min; daily quota 42908: 30 min .. 6 h). Orders / breakeven / close are never blocked here.
    @MainActor
    func publishPauseNote() -> String {
        let now = Date().timeIntervalSince1970
        guard publishPausedUntil > now else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Dubai")
        f.dateFormat = "HH:mm"
        let at = f.string(from: Date(timeIntervalSince1970: publishPausedUntil))
        return publishPauseDaily
            ? " · ntfy.sh daily message limit reached - config/connect messages paused until ~\(at) (Dubai)"
            : " · ntfy.sh rate limit - messages paused until ~\(at) (Dubai)"
    }

    @MainActor
    private func notePublish429(_ http: HTTPURLResponse, body: Data) {
        let text = String(data: body.prefix(600), encoding: .utf8) ?? ""
        let daily = text.contains("42908") || text.lowercased().contains("daily message quota")
        let ra = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
        publish429Level = min(publish429Level + 1, 8)
        var wait: Double
        if daily {
            wait = min(1800 * pow(2, Double(publish429Level - 1)), 21600)
            if ra > 0 { wait = ra + 30 }
        } else {
            wait = min(30 * pow(2, Double(publish429Level - 1)), 600)
            if ra > 0 { wait = ra + 5 }
        }
        wait = min(wait, 90000)
        publishPauseDaily = daily
        publishPausedUntil = Date().timeIntervalSince1970 + wait
        refreshEAStatus()
    }

    @MainActor
    func notePollRateLimited(_ http: HTTPURLResponse?) {
        let ra = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
        let wait = min(max(ra + 2, 30), 300)
        let until = Date().timeIntervalSince1970 + wait
        if publishPausedUntil < until && !publishPauseDaily { publishPausedUntil = until }
    }

    /// One publish through the shared gate. Returns true on a 2xx answer. Skipped (false) while paused.
    @MainActor
    @discardableResult
    private func gatedPublish(_ req: URLRequest) async -> Bool {
        guard Date().timeIntervalSince1970 >= publishPausedUntil else { return false }
        guard let (data, resp) = try? await noCacheSession.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        if (200...299).contains(http.statusCode) {
            publish429Level = 0
            if publishPausedUntil > 0 { publishPausedUntil = 0; publishPauseDaily = false }
            return true
        }
        if http.statusCode == 429 { notePublish429(http, body: data) }
        return false
    }

    // Scans an ntfy JSON poll for messages sent by the EA (source == "MT5") and remembers when the newest one was
    // published. Returns whether any was found and, if a CONNECTED reply was among them, the account type.
    @MainActor
    @discardableResult
    func noteEAMessages(fromNtfy text: String) -> (found: Bool, accountType: String?) {
        var newest: Double = 0
        var accType: String? = nil
        let nowTs = Date().timeIntervalSince1970
        for line in text.split(whereSeparator: { $0.isNewline }) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let inner: [String: Any]
            if let msg = obj["message"] as? String,
               let parsed = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any] {
                inner = parsed
            } else {
                inner = obj
            }
            guard (inner["source"] as? String) == "MT5" else { continue }
            let t = min((obj["time"] as? NSNumber)?.doubleValue ?? nowTs, nowTs)
            if t > newest { newest = t }
            if (inner["status"] as? String) == "CONNECTED" {
                let detail = (inner["detail"] as? String) ?? ""
                accType = detail.contains("REAL") ? "REAL" : (detail.contains("DEMO") ? "DEMO" : "OK")
            }
        }
        guard newest > 0 else { return (false, nil) }
        if newest > eaLastSeen { eaLastSeen = newest }
        if let a = accType, a == "DEMO" || a == "REAL" { eaAccountType = a }
        return (true, accType)
    }

    // Keeps the Connect card honest. 3.2.15 rules (no stale "last seen", no "NOT responding"):
    //  - any MT5 message this session within 45 min        -> "EA confirmed"
    //  - a successful ntfy poll but no MT5 message yet/lately -> "Connected via Webhook · ntfy reachable · waiting for the EA"
    //  - no successful poll at all                           -> "cannot reach ntfy.sh"
    @MainActor
    func refreshEAStatus(force: Bool = false) {
        guard mt5ConnectionMode == "Custom Webhook / EA", isMT5Connected, !isMT5Connecting else { return }
        let cur = mt5StatusMessage
        guard force || cur.hasPrefix("Webhook set") || cur.hasPrefix("Connected via Webhook") else { return }
        let now = Date().timeIntervalSince1970
        let cleanServer = mt5Server.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLogin = mt5Login.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = cleanLogin.isEmpty ? "EA Bridge" : "\(cleanServer) (#\(cleanLogin))"
        let typ = eaAccountType.isEmpty ? "" : " (\(eaAccountType))"
        let pollFresh = lastNtfyPollOK > 0 && now - lastNtfyPollOK <= 180
        let note = publishPauseNote()
        let line: String
        if eaLastSeen > 0, now - min(eaLastSeen, now) <= 2700 {
            line = "Connected via Webhook · EA confirmed\(typ) · last seen \(Self.eaSeenText(eaLastSeen)) (Dubai) · \(label)\(note)"
        } else if pollFresh {
            let quiet = eaLastSeen > 0 ? "EA quiet since \(Self.eaSeenText(eaLastSeen)) (Dubai)" : "waiting for the EA's first message"
            line = "Connected via Webhook · ntfy reachable · \(quiet) · orders and settings are still sent · \(label)\(note)"
        } else {
            line = "Webhook set · checking ntfy.sh… · \(label)\(note)"
        }
        if line != cur { mt5StatusMessage = line }
    }

    static func eaSeenText(_ ts: Double) -> String {
        let d = Date(timeIntervalSince1970: ts)
        let f = FastFmt.f("HH:mm")
        let hm = f.string(from: d)
        return dubaiDayKey(d) == dubaiDayKey() ? hm : "\(dubaiDayKey(d).suffix(5)) \(hm)"
    }

    private func deployMetaApiAccount(accountId: String, token: String) async {
        guard let url = URL(string: "https://mt-provisioning-api-v1.agiliumtrade.agiliumtrade.ai/users/current/accounts/\(accountId)/deploy") else {
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(token, forHTTPHeaderField: "auth-token")
        req.timeoutInterval = 10
        _ = try? await noCacheSession.data(for: req)
    }

    @MainActor
    func signOutMT5() {
        isAutoTradeEnabled = false
        scheduleBridgeConfigPush()
        UIApplication.shared.isIdleTimerDisabled = false
        isMT5Connected = false
        mt5AccountId = ""
        mt5AccountBalance = 0
        mt5AccountEquity = 0
        mt5OpenPositions = []
        mt5StatusMessage = "Signed out of MetaTrader 5"
    }

    @MainActor
    func toggleAutoTrade() {
        guard masterPowerOn else {
            mt5StatusMessage = "Power is OFF · turn power ON to trade"
            return
        }
        guard isMT5Connected else {
            mt5StatusMessage = "Sign in to MetaTrader 5 first before starting auto trade"
            return
        }
        if !isAutoTradeEnabled && (mt5AccountType == "REAL" || mt5AccountType == "BOTH") && !realConfirmed {
            showRealConfirm = true
            return
        }
        realConfirmed = false
        isAutoTradeEnabled.toggle()
        scheduleBridgeConfigPush()      // goldTrading follows Auto Trade for the old strategies
        if isAutoTradeEnabled {
            keepAlive247 = true
            start247BackgroundGuard()
            applyKeepScreenOn()
            activeLockedSignal = ""
            lastAlertTimestamp = 0
            lastExecutedSignalTag = ""
            strategyLocks = [:]
            lastExecutedTags = [:]
        } else {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        let haptic = UIImpactFeedbackGenerator(style: .heavy)
        haptic.impactOccurred()
    }

    // Lot rules PER SYMBOL (XM): GOLDmicro is a cent symbol -> min 0.10, step 0.10 (0.10 ≈ $0.10 per $1 move);
    // GOLD / GOLD24-7 (and others) -> min 0.01, step 0.01 (0.01 ≈ $1 per $1 move).
    static func lotRules(_ sym: String) -> (min: Double, step: Double, presets: [Double]) {
        isMicroSymbol(sym)
            ? (0.10, 0.10, [0.10, 0.20, 0.30, 0.50, 1.00, 2.00])
            : (0.01, 0.01, [0.01, 0.02, 0.03, 0.05, 0.10, 0.20])
    }
    // Clamp + round a lot to the symbol's minimum and step (max 100).
    static func normalizeLot(_ lot: Double, symbol: String) -> Double {
        let r = lotRules(symbol)
        let steps = (min(max(lot, r.min), 100.0) / r.step).rounded()
        return max(r.min, ((steps * r.step) * 100).rounded() / 100)
    }
    // Normal lot saved per account + symbol, so switching symbol loads that symbol's own lot.
    private static func lotKey(_ account: String, _ symbol: String) -> String {
        "mt5_lot_\(account)_\(symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())"
    }
    func savedLot(_ account: String, symbol: String) -> Double {
        if let v = UserDefaults.standard.object(forKey: Self.lotKey(account, symbol)) as? Double {
            return normalizeLotLive(v, symbol: symbol, account: account)
        }
        // First time for this pair: keep the old per-account lot if it was saved for this symbol, else the default.
        let oldSym = account == "REAL" ? symbolReal : symbolDemo
        let oldLot = account == "REAL" ? lotReal : lotDemo
        if oldSym.uppercased() == symbol.uppercased() { return Self.normalizeLot(oldLot, symbol: symbol) }
        return Self.lotRules(symbol).min
    }
    func storeLot(_ account: String, symbol: String, lot: Double) {
        guard account == "DEMO" || account == "REAL" else { return }
        UserDefaults.standard.set(normalizeLotLive(lot, symbol: symbol, account: account), forKey: Self.lotKey(account, symbol))
    }
    // Set the selected account's lot (presets, stepper, typed value): clamped / rounded to the symbol.
    func setLot(_ lot: Double) {
        let v = normalizeLotLive(lot, symbol: mt5Symbol)
        if abs(v - mt5LotSize) < 0.0000001 {
            storeLot(mt5AccountType, symbol: mt5Symbol, lot: v)
            return
        }
        mt5LotSize = v
        storeLot(mt5AccountType, symbol: mt5Symbol, lot: v)
        scheduleBridgeConfigPush()
    }
    // Switch the selected account's symbol: save this symbol's lot, load the new symbol's lot.
    func setSymbol(_ sym: String) {
        guard sym != mt5Symbol else { return }
        storeLot(mt5AccountType, symbol: mt5Symbol, lot: mt5LotSize)
        mt5Symbol = sym
        mt5LotSize = savedLot(mt5AccountType, symbol: sym)
        scheduleBridgeConfigPush()
    }
    var currentLotRules: (min: Double, step: Double, presets: [Double]) {
        let r = resolvedLotRules(mt5Symbol)
        return (r.min, r.step, r.presets)
    }


    func brokerSpec(for symbol: String, account: String? = nil) -> BrokerSymbolSpec? {
        let want = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let acc = (account ?? mt5AccountType).uppercased()
        if acc == "BOTH" {
            return brokerSpecs[BrokerAccountSpecs.key("DEMO", want)]
                ?? brokerSpecs[BrokerAccountSpecs.key("REAL", want)]
        }
        if acc == "DEMO" || acc == "REAL", let s = brokerSpecs[BrokerAccountSpecs.key(acc, want)] {
            return s
        }
        return brokerSpecs.first(where: { $0.key.hasSuffix("|" + want) })?.value
    }

    func ingestBrokerSpecs(fromNtfy text: String) {
        let rows = BrokerAccountSpecs.ingest(fromNtfy: text)
        applyBrokerSpecRows(rows)
    }

    func applyBrokerSpecRows(_ rows: [BrokerSymbolSpec]) {
        guard !rows.isEmpty else { return }
        var rulesChanged = false
        for row in rows {
            let acct = (row.accountType == "DEMO" || row.accountType == "REAL") ? row.accountType : (mt5AccountType == "BOTH" ? "" : mt5AccountType)
            if acct == "DEMO" || acct == "REAL" {
                let k = BrokerAccountSpecs.key(acct, row.symbol)
                if let old = brokerSpecs[k] {
                    if !BrokerAccountSpecs.volumeRulesMatch(old, row) { rulesChanged = true }
                    // Ignore updatedAt / bid-only churn so @Published does not fire every poll.
                    if !BrokerAccountSpecs.volumeRulesMatch(old, row) || abs(old.spread - row.spread) > 1e-9 {
                        brokerSpecs[k] = row
                    }
                } else {
                    brokerSpecs[k] = row
                    if row.lotMin > 0 || row.lotStep > 0 { rulesChanged = true }
                }
            } else {
                for a in ["DEMO", "REAL"] {
                    let k = BrokerAccountSpecs.key(a, row.symbol)
                    var stored = row
                    stored.accountType = a
                    if let old = brokerSpecs[k] {
                        if !BrokerAccountSpecs.volumeRulesMatch(old, stored) { rulesChanged = true }
                        if !BrokerAccountSpecs.volumeRulesMatch(old, stored) || abs(old.spread - stored.spread) > 1e-9 {
                            brokerSpecs[k] = stored
                        }
                    } else {
                        brokerSpecs[k] = stored
                        if stored.lotMin > 0 || stored.lotStep > 0 { rulesChanged = true }
                    }
                }
            }
        }
        if rulesChanged {
            brokerSpecsRevision += 1
            if mt5AccountType == "DEMO" || mt5AccountType == "REAL" {
                let v = normalizeLotLive(mt5LotSize, symbol: mt5Symbol)
                if abs(v - mt5LotSize) > 0.0000001 { mt5LotSize = v }
            }
        }
        for row in rows where row.bid > 0 {
            applyBrokerBid(symbol: row.symbol, bid: row.bid, ask: row.ask)
        }
    }

    static func canonicalPairQuoteKey(_ symbol: String) -> String {
        return symbol
    }

    func applyBrokerBid(symbol: String, bid: Double, ask: Double) {
        guard bid > 0 else { return }
        let mid = ask > 0 ? (bid + ask) / 2 : bid
        let quote = PairQuote(price: mid, source: "MT5 \(symbol)", isIndex: false)
        let key = Self.canonicalPairQuoteKey(symbol)
        brokerPairQuotes[key] = quote
        if symbol != key { brokerPairQuotes[symbol] = quote }
    }

    func quoteForPair(_ pair: PairConfig) -> PairQuote? {
        if let q = brokerPairQuotes[pair.symbol], q.price > 0 { return q }
        if let q = brokerPairQuotes[pair.brokerSymbol], q.price > 0 { return q }
        let key = Self.canonicalPairQuoteKey(pair.symbol)
        if let q = brokerPairQuotes[key], q.price > 0 { return q }
        return nil
    }

    func ingestBrokerQuotes(fromNtfy text: String) {
        for line in text.split(whereSeparator: { $0.isNewline }) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let inner: [String: Any]
            if let msg = obj["message"] as? String,
               let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any] {
                inner = m
            } else if (obj["source"] as? String) == "MT5" {
                inner = obj
            } else {
                continue
            }
            guard (inner["source"] as? String) == "MT5" else { continue }
            if (inner["type"] as? String) == "QUOTES", let arr = inner["q"] as? [[String: Any]] {
                for row in arr {
                    let sym = (row["symbol"] as? String) ?? ""
                    let bid = BrokerAccountSpecs.parseNumber(row["bid"]) ?? 0
                    let ask = BrokerAccountSpecs.parseNumber(row["ask"]) ?? 0
                    applyBrokerBid(symbol: sym, bid: bid, ask: ask)
                }
            }
        }
    }

    func liveSpread(for symbol: String, account: String? = nil) -> Double {
        if let s = brokerSpec(for: symbol, account: account), s.spread > 0 { return s.spread }
        return BrokerAccountSpecs.defaultSpread(for: symbol)
    }

    var liveSpreadLine: String {
        let sym = mt5Symbol
        if mt5AccountType == "BOTH" {
            let demo = brokerSpec(for: sym, account: "DEMO")
            let real = brokerSpec(for: sym, account: "REAL")
            var parts: [String] = []
            if let demo, demo.spread > 0 {
                parts.append(String(format: "Live spread: $%.2f (DEMO)", demo.spread))
            }
            if let real, real.spread > 0 {
                let label = parts.isEmpty ? String(format: "Live spread: $%.2f (REAL)", real.spread) : String(format: "$%.2f (REAL)", real.spread)
                parts.append(label)
            }
            if !parts.isEmpty { return parts.joined(separator: " · ") }
        } else if let s = brokerSpec(for: sym), s.spread > 0 {
            let acct = s.accountType.isEmpty ? mt5AccountType : s.accountType
            return String(format: "Live spread: $%.2f (%@)", s.spread, acct)
        }
        return String(format: "Spread (default): $%.2f (no live data)", BrokerAccountSpecs.defaultSpread(for: sym))
    }

    func resolvedLotRules(_ symbol: String, account: String? = nil) -> (min: Double, step: Double, presets: [Double], max: Double) {
        if let s = brokerSpec(for: symbol, account: account), s.lotMin > 0, s.lotStep > 0 {
            let maxL = s.lotMax > 0 ? min(s.lotMax, 100) : 100
            var presets: [Double] = []
            for m in [1, 2, 3, 5, 10, 20] {
                let raw = min(s.lotMin * Double(m), maxL)
                let steps = (raw / s.lotStep).rounded()
                let n = max(s.lotMin, ((steps * s.lotStep) * 100).rounded() / 100)
                if n <= maxL && !presets.contains(n) { presets.append(n) }
            }
            if presets.isEmpty { presets = [s.lotMin] }
            return (s.lotMin, s.lotStep, presets, maxL)
        }
        let r = Self.lotRules(symbol)
        return (r.min, r.step, r.presets, 100)
    }

    func normalizeLotLive(_ lot: Double, symbol: String, account: String? = nil) -> Double {
        let r = resolvedLotRules(symbol, account: account)
        let steps = (min(max(lot, r.min), r.max) / r.step).rounded()
        return max(r.min, ((steps * r.step) * 100).rounded() / 100)
    }

    var currentMinLot: Double {
        return resolvedLotRules(mt5Symbol).min
    }

    // Accounts that receive each signal: DEMO, REAL, or both at once.
    var targetAccounts: [String] {
        return mt5AccountType == "BOTH" ? ["DEMO", "REAL"] : [mt5AccountType]
    }

    func minLotFor(_ account: String) -> Double {
        return Self.lotRules(accountSettings(account).symbol).min      // per symbol (GOLDmicro 0.10, GOLD 0.01)
    }

    // Lot + symbol used for one account (live values if it is the selected one, saved per-symbol values otherwise).
    func accountSettings(_ account: String) -> (lot: Double, minLot: Double, symbol: String) {
        if mt5AccountType == account {
            return (Self.normalizeLot(mt5LotSize, symbol: mt5Symbol), Self.lotRules(mt5Symbol).min, mt5Symbol)
        }
        let sym = account == "REAL" ? symbolReal : symbolDemo
        return (savedLot(account, symbol: sym), Self.lotRules(sym).min, sym)
    }

    var lotSummary: String {
        return mt5AccountType == "BOTH" ? "DEMO + REAL" : String(format: "%.2f Lot", Self.normalizeLot(mt5LotSize, symbol: mt5Symbol))
    }

    var runSummary: String {
        return mt5AccountType == "BOTH" ? "DEMO + REAL" : "\(mt5AccountType) (\(String(format: "%.2f", Self.normalizeLot(mt5LotSize, symbol: mt5Symbol))) lot)"
    }

    var bothSummary: String {
        let d = accountSettings("DEMO")
        let r = accountSettings("REAL")
        return "DEMO: \(d.symbol) \(String(format: "%.2f", d.lot)) lot  ·  REAL: \(r.symbol) \(String(format: "%.2f", r.lot)) lot. To change them, select DEMO or REAL first."
    }

    // Switching account type saves/loads each account's own lot + symbol and stops auto-trade for safety.
    @MainActor
    func setAccountType(_ newType: String) {
        guard newType != mt5AccountType else { return }
        if mt5AccountType == "REAL" {
            storeLot("REAL", symbol: mt5Symbol, lot: mt5LotSize)
            lotReal = mt5LotSize
            symbolReal = mt5Symbol
        } else if mt5AccountType == "DEMO" {
            storeLot("DEMO", symbol: mt5Symbol, lot: mt5LotSize)
            lotDemo = mt5LotSize
            symbolDemo = mt5Symbol
        }
        mt5AccountType = newType
        if newType == "REAL" {
            mt5Symbol = symbolReal
            mt5LotSize = savedLot("REAL", symbol: symbolReal)
        } else if newType == "DEMO" {
            mt5Symbol = symbolDemo
            mt5LotSize = savedLot("DEMO", symbol: symbolDemo)
        }
        if isAutoTradeEnabled {
            isAutoTradeEnabled = false
            UIApplication.shared.isIdleTimerDisabled = false
            scheduleBridgeConfigPush()
        }
        realConfirmed = false
    }

    @MainActor
    func confirmRealAndStart() {
        realConfirmed = true
        toggleAutoTrade()
    }

    private func verifyMetaApiAccount(accountId: String, token: String) async -> Bool {
        guard let url = URL(string: "https://mt-client-api-v1.agiliumtrade.agiliumtrade.ai/users/current/accounts/\(accountId)/account-information") else {
            return false
        }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(token, forHTTPHeaderField: "auth-token")
        req.timeoutInterval = 8

        if let (_, resp) = try? await noCacheSession.data(for: req),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            return true
        }
        return false
    }

    @MainActor
    func refreshMT5AccountAndPositions() async {
        guard masterPowerOn, isMT5Connected, mt5ConnectionMode == "MetaApi Cloud" else { return }
        let accId = mt5AccountId.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = mt5ApiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accId.isEmpty, !token.isEmpty else { return }

        lastMT5SyncTime = Date().timeIntervalSince1970

        if let infoURL = URL(string: "https://mt-client-api-v1.agiliumtrade.agiliumtrade.ai/users/current/accounts/\(accId)/account-information") {
            var req = URLRequest(url: infoURL)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(token, forHTTPHeaderField: "auth-token")
            req.timeoutInterval = 6

            if let (data, _) = try? await noCacheSession.data(for: req),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let bal = json["balance"] as? Double { self.mt5AccountBalance = bal }
                if let eq = json["equity"] as? Double { self.mt5AccountEquity = eq }
                if let cur = json["currency"] as? String { self.mt5AccountCurrency = cur }
            }
        }

        if let posURL = URL(string: "https://mt-client-api-v1.agiliumtrade.agiliumtrade.ai/users/current/accounts/\(accId)/positions") {
            var req = URLRequest(url: posURL)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(token, forHTTPHeaderField: "auth-token")
            req.timeoutInterval = 6

            if let (data, _) = try? await noCacheSession.data(for: req),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                var parsed: [MT5OpenPosition] = []
                for p in arr {
                    let id = (p["id"] as? String) ?? UUID().uuidString
                    let sym = (p["symbol"] as? String) ?? mt5Symbol
                    let type = (p["type"] as? String) ?? "POSITION_TYPE_BUY"
                    let vol = (p["volume"] as? Double) ?? mt5LotSize
                    let openP = (p["openPrice"] as? Double) ?? 0
                    let curP = (p["currentPrice"] as? Double) ?? spotPrice
                    let prof = (p["profit"] as? Double) ?? 0
                    let sl = (p["stopLoss"] as? Double) ?? 0
                    let tp = (p["takeProfit"] as? Double) ?? 0
                    parsed.append(MT5OpenPosition(
                        id: id,
                        symbol: sym,
                        type: type.contains("BUY") ? "BUY" : "SELL",
                        volume: vol,
                        openPrice: openP,
                        currentPrice: curP,
                        profit: prof,
                        sl: sl,
                        tp: tp
                    ))
                }
                self.mt5OpenPositions = parsed
            }
        }
    }

    @MainActor
    func executeMT5Trade(direction: String, entry: Double, sl: Double, tp: Double, timeframe: String = "", isTest: Bool = false, volume: Double? = nil, isSecondLeg: Bool = false, account: String? = nil, symbolOverride: String? = nil, strategyTag: String = "", layers: Int = 1, lotStep: Double = 0, layerMaxLot: Double = 0, extras: [String: Any] = [:], direct: Bool = false) async -> Bool {
        let ok = await executeMT5TradeCore(direction: direction, entry: entry, sl: sl, tp: tp, timeframe: timeframe, isTest: isTest, volume: volume, isSecondLeg: isSecondLeg, account: account, symbolOverride: symbolOverride, strategyTag: strategyTag, layers: layers, lotStep: lotStep, layerMaxLot: layerMaxLot, extras: extras, direct: direct)
        if !isTest && !isSecondLeg && !direct {   // 4.7.0 Signal log (4.9.0: Analyze Trade orders are logged by analyzeTradeSend with their method name)
            let name = Self.strategyName(strategyTag.isEmpty ? "N" : strategyTag)
            SignalJournal.shared.record(source: "App", method: name, tf: timeframe, side: direction, entry: entry, sl: sl, tp: tp,
                                    status: ok ? "SENT" : "BLOCKED", reason: ok ? "order sent to MT5" : lastOrderAttempt)
        }
        return ok
    }

    @MainActor
    private func executeMT5TradeCore(direction: String, entry: Double, sl: Double, tp: Double, timeframe: String = "", isTest: Bool = false, volume: Double? = nil, isSecondLeg: Bool = false, account: String? = nil, symbolOverride: String? = nil, strategyTag: String = "", layers: Int = 1, lotStep: Double = 0, layerMaxLot: Double = 0, extras: [String: Any] = [:], direct: Bool = false) async -> Bool {
        // 4.9.0: direct = Analyze Trade (15M / 30M / 1H): no Small SL, Max SL, card switch, trading hours, Analyze only, per-method cap or 5-s spacing
        // 3.2.40: the morning setups (tags J K Q) are WATCH ONLY until their "Allow trades" switch is ON: refused FIRST, before Power / Auto Trade / gate / cap / test-order checks
        if let why = MorningTrade.orderBlock(tag: strategyTag) { noteOrderAttempt("Order NOT sent: " + why); return false }
        // 3.2.41: global Max SL cap, every method and setup (test orders too). Blocks, never shrinks the SL.
        // 3.2.42: the method's "Small SL" switch (default OFF): same SLVariant as its backtest / gate rows (distance from the entry, TP scaled = same R).
        var sl = sl, tp = tp
        if !direct, let m = SmallSL.method(forTag: strategyTag), !SmallSL.variant(m).isNone {
            let side = direction.uppercased().contains("BUY") ? 1 : -1
            guard let lv = SmallSL.variant(m).levels(side: side, entry: entry, sl: sl, tp: tp) else {
                noteOrderAttempt("tag \(strategyTag) NOT sent: Small SL skips a stop of $" + String(format: "%.1f", abs(entry - sl))); return false
            }
            sl = lv.sl; tp = lv.tp
        }
        if !direct, let why = maxSLSkip(entry: entry, sl: sl) {
            noteOrderAttempt("\(direction.uppercased().contains("BUY") ? "BUY" : "SELL") \(strategyTag.isEmpty ? "test" : "tag " + strategyTag) NOT sent: \(why)")
            return false
        }
        guard masterPowerOn else { noteOrderAttempt("Order NOT sent: Power is OFF"); return false }
        guard isMT5Connected else { noteOrderAttempt("Order NOT sent: MT5 is not connected (Connect tab, tap Connect first)"); return false }
        let layerCount = min(max(layers, 1), 10)
        let layerNote = layerCount > 1 ? " ×\(layerCount)" : ""
        let stepUsed = layerCount > 1 ? max(0, (lotStep * 100).rounded() / 100) : 0
        let maxUsed = (layerMaxLot * 100).rounded() / 100   // power OFF: no order to any account
        let sideNote = direction.uppercased().contains("BUY") ? "BUY" : "SELL"
        let tagNote = strategyTag.isEmpty ? "test" : "tag \(strategyTag)"
        // 3.2.39: removed strategies never send an order, even with an old saved switch
        if !isTest && removedStrategyTags.contains(strategyTag) { noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: this strategy was removed in 3.2.39"); return false }
        if !isTest && amdFvgOnly && extras["against"] == nil { noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: AMD + iFVG is set as the only entry strategy"); return false }   // 4.11.0
        // 4.16.0: 4H trend guard (Analyze Trade and every app method; manual / test orders never)
        if !isTest, extras["against"] == nil, let why = TrendGuard.shared.block(isBuy: sideNote == "BUY", tag: strategyTag, timeframe: timeframe, now: Date().timeIntervalSince1970) {
            noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: \(why)"); return false
        }
        if !isTest, extras["against"] == nil, let why = MethodRules.shared.block(isBuy: sideNote == "BUY", tag: strategyTag, timeframe: timeframe, now: Date().timeIntervalSince1970) {
            noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: \(why)"); return false
        }
        if !isTest && !isAutoTradeEnabled { noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: Auto Trade is OFF"); return false }
        // 4.6.1: Analyze tab "Trades from: Analyze only" = only the methods Auto Pick switched ON may send orders
        // 4.9.0: "Analyze Trade only" = only Analyze Trade orders go out (every other app method stops; EA-side methods stop via the config)
        if !isTest && !direct && AnalyzeTrade.onlyActive {
            noteOrderAttempt("\(direction.uppercased().contains("BUY") ? "BUY" : "SELL") tag \(strategyTag) NOT sent: Analyze Trade only is ON (only Analyze tab orders trade)"); return false
        }
        if !isTest && !direct && AutoPick.analyzeOnly && !AutoPick.ownedTags.contains(strategyTag) {
            noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: Analyze tab is set to Analyze only (only Auto Pick methods trade)"); return false
        }
        // 4.4.0: the method's own trading hours (Dubai), from its card
        if !isTest && !direct && !TradeHours.allowed(strategyTag, at: Date().timeIntervalSince1970) {
            noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: outside its trading hours \(TradeHours.label(strategyTag)) Dubai"); return false
        }
        let acctUsed = account ?? ((mt5AccountType == "BOTH") ? "DEMO" : mt5AccountType)
        let symUsed = symbolOverride ?? mt5Symbol
        // Gold Strategy auto + AI Watcher is the master gate for every gold symbol (GOLD, GOLDmicro, XAUUSD, suffixes).
        if PairsStore.isGoldMT5Symbol(symUsed) {
            // PRO tab orders (tag X) are gated by the Pro toggles themselves, independent of the old gold strategy switch.
            // FIX: a manual TEST order is not a strategy order. It used to need goldStrategyEnabled, which nothing in the app can
            // switch on any more (Pairs tab removed), so every gold test order was refused here.
            let allow = (isTest || direct) ? true : methodSwitchOn(strategyTag)
            if !allow {
                noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: strategy is not switched ON (\(eaWatcherName) / Pro toggle / Signals mode with Auto Trade)")
                return false
            }
        }
        // Normal / test orders: lot clamped + rounded to the symbol (never 0.01 on GOLDmicro); layers keep their own lots.
        let rawVolume = volume ?? mt5LotSize
        let orderVolume = strategyTag == "L" ? rawVolume : normalizeLotLive(rawVolume, symbol: symUsed, account: acctUsed)

        // SAFETY: every order MUST carry a valid SL and TP on the correct side of entry.
        let isBuyOrder = direction.uppercased().contains("BUY")
        let slValid = sl > 0 && (isBuyOrder ? sl < entry : sl > entry)
        let tpValid = tp > 0 && (isBuyOrder ? tp > entry : tp < entry)
        let minStopDistance = max(1.0, liveSpread(for: symUsed))   // at least $1, and at least the live (or default) spread
        let distValid = abs(entry - sl) >= minStopDistance && abs(tp - entry) >= minStopDistance
        guard slValid, tpValid, distValid else {
            let blocked = MT5ExecutionLog(
                time: Self.nowString(),
                side: isBuyOrder ? "BUY" : "SELL",
                symbol: symUsed,
                lot: orderVolume,
                entry: entry,
                sl: sl,
                tp: tp,
                status: "BLOCKED: INVALID SL/TP"
            )
            self.mt5ExecutionLogs.insert(blocked, at: 0)
            noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: invalid SL/TP (SL/TP must be on the right side and at least $\(String(format: "%.2f", minStopDistance)) from entry)")
            return false
        }

        // LAYERS orders use the symbol's own minimum (GOLDmicro 0.10, GOLD / GOLD24-7 0.01); other orders unchanged.
        let minLotUsed = strategyTag == "L" ? layerSettings(for: symUsed).minLot : Self.lotRules(symUsed).min
        if orderVolume < minLotUsed - 0.000001 {
            let blockedLot = MT5ExecutionLog(
                time: Self.nowString(),
                side: isBuyOrder ? "BUY" : "SELL",
                symbol: symUsed,
                lot: orderVolume,
                entry: entry,
                sl: sl,
                tp: tp,
                status: "BLOCKED: LOT BELOW MIN \(String(format: "%.2f", minLotUsed))"
            )
            self.mt5ExecutionLogs.insert(blockedLot, at: 0)
            noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: lot \(String(format: "%.2f", orderVolume)) is below the minimum \(String(format: "%.2f", minLotUsed))")
            return false
        }

        if acctUsed == "REAL" && mt5ConnectionMode == "Custom Webhook / EA"
            && mt5WebhookSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let blockedSecret = MT5ExecutionLog(
                time: Self.nowString(),
                side: isBuyOrder ? "BUY" : "SELL",
                symbol: symUsed,
                lot: orderVolume,
                entry: entry,
                sl: sl,
                tp: tp,
                status: "BLOCKED: SET WEBHOOK SECRET FOR REAL"
            )
            self.mt5ExecutionLogs.insert(blockedSecret, at: 0)
            noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: webhook secret is empty (required for REAL)")
            return false
        }

        if direct {   // 4.9.0: Analyze Trade orders queue (one at a time, ~1 s apart) instead of being dropped
            var waited = 0
            while (isSendingOrder || Date().timeIntervalSince1970 - lastWebhookSendTime < 1.0) && waited < 60 {
                try? await Task.sleep(nanoseconds: 250_000_000); waited += 1
            }
        }
        let now = Date().timeIntervalSince1970
        guard !isSendingOrder, (isSecondLeg || direct || (now - lastWebhookSendTime) >= 5.0) else {
            noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: another order went out less than 5 s ago (one order per 5 s)")
            return false
        }
        isSendingOrder = true
        lastWebhookSendTime = now
        defer { isSendingOrder = false }

        let sideLabel = direction.uppercased().contains("BUY") ? "BUY" : "SELL"
        let actionType = sideLabel == "BUY" ? "ORDER_TYPE_BUY" : "ORDER_TYPE_SELL"
        let cleanSymbol = symUsed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "GOLD" : symUsed.trimmingCharacters(in: .whitespacesAndNewlines)
        let roundedEntry = (entry * 100).rounded() / 100
        let roundedSL = (sl * 100).rounded() / 100
        let roundedTP = (tp * 100).rounded() / 100
        let tfTag = timeframe.isEmpty ? activeSignalTimeframe : timeframe

        if mt5ConnectionMode == "Custom Webhook / EA" {
            let cleanWebhook = normalizedWebhookURL()
            guard !cleanWebhook.isEmpty, let url = URL(string: cleanWebhook) else {
                let log = MT5ExecutionLog(
                    time: Self.nowString(),
                    side: sideLabel,
                    symbol: cleanSymbol,
                    lot: orderVolume,
                    entry: roundedEntry,
                    sl: roundedSL,
                    tp: roundedTP,
                    status: "INVALID WEBHOOK URL"
                )
                self.mt5ExecutionLogs.insert(log, at: 0)
                noteOrderAttempt("\(sideNote) \(tagNote) NOT sent: the ntfy webhook URL is empty or invalid (Connect tab)")
                return false
            }

            var req = URLRequest(url: url)
            applyNtfyAuth(&req)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("XAU Gold Pro Order (\(tfTag))", forHTTPHeaderField: "Title")
            req.setValue("high", forHTTPHeaderField: "Priority")

            let orderId = UUID().uuidString
            var body: [String: Any] = [
                "id": orderId,
                "login": mt5Login,
                "server": mt5Server,
                "timeframe": tfTag,
                "action": sideLabel,
                "symbol": cleanSymbol,
                "volume": orderVolume,
                "entry": roundedEntry,
                "stopLoss": roundedSL,
                "takeProfit": roundedTP,
                "accountType": acctUsed
            ]
            if !strategyTag.isEmpty {
                body["tag"] = strategyTag
                if direct { body["analyzeTrade"] = 1 }   // EA order comment XAUGoldPro-<tag> (N / S / B / L / P)
                if direct {
                    // 4.9.0 Analyze Trade: no per-method cap; bridge v3.56 also skips its Max SL, method stop caps, method caps and hours
                    body["analyzeTrade"] = 1
                } else if strategyTag == "N" || strategyTag == "S" || strategyTag == "B" || strategyTag == "P" || strategyTag == "X" || strategyTag == "H" || strategyTag == "E"
                    || NewStrategy.allCases.contains(where: { $0.tag == strategyTag })      // 3.2.34: I V M D T C
                    || StructStrategy.of(tag: strategyTag) != nil {                          // 3.2.38: 1 2 3 4 5 (cap 1)
                    body["maxPositions"] = maxOpenPositions(for: strategyTag)
                } else if strategyTag == "A" {
                    body["maxPositions"] = aiMaxPositionsClamped
                }
            }
            for (k, v) in extras { body[k] = v }                    // unsigned extras (Small Trend limit / trend data), like tag and maxPositions
            if layerCount > 1 { body["layers"] = layerCount }       // EA opens this many positions (signed below)
            if stepUsed > 0 { body["lotStep"] = stepUsed; body["layerMaxLot"] = maxUsed }   // lot increase per layer
            // Small Trend with its own limit switch ON: the EA places the pending order itself, so the signed order stays a MARKET order.
            let forcedLimit = direct && extras["limitEntry"] != nil          // 4.14.0 Analyze Trade FVG 50%: its own limit order
            body.removeValue(forKey: "limitEntry"); body.removeValue(forKey: "limitExpiryOverride"); body.removeValue(forKey: "limitRunawayOverride")
            let entryType = (forcedLimit || (methodLimitOn(strategyTag) && !(strategyTag == "E" && smallTrendLimitEntry))) ? "LIMIT" : "MARKET"   // every strategy (N / S / B / L / P) goes through here
            body["entryType"] = entryType
            if entryType == "LIMIT" {
                // 4.1.2: the entry is a BID-level price (XM bid / mid). Bridge v3.50 places a BUY limit at entry + the live spread (it fills
                // on the ask), so it fills when price comes back to the signal price, plus the optional pullback offset and the expiry.
                body["entryRef"] = "BID"
                body["limitOffset"] = (min(max(limitOffsetUSD, 0), 20) * 100).rounded() / 100
                if limitCancelRunOn { body["limitRunaway"] = (min(max(limitCancelRunUSD, 0.5), 50) * 100).rounded() / 100 }
                if limitCancelOppOn { body["limitCancelOpp"] = 1 }
                body["limitExpiryMin"] = min(max(limitExpiryMin, 1), 1440)
                if forcedLimit {                                           // 4.14.0: the method's own limit settings, not the card's
                    body["limitOffset"] = 0
                    body.removeValue(forKey: "limitCancelOpp")
                    if let e = extras["limitExpiryOverride"] as? Int { body["limitExpiryMin"] = e }
                    if let r = extras["limitRunawayOverride"] as? Double { body["limitRunaway"] = r } else { body.removeValue(forKey: "limitRunaway") }
                }
            }
            let limitNote = entryType == "LIMIT" ? " LIMIT" : ""
            let ts = Int(now)
            body["ts"] = ts
            let secret = mt5WebhookSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            if !secret.isEmpty {
                let lotText = String(format: "%.2f", orderVolume)
                let entryText = String(format: "%.2f", roundedEntry)
                let slText = String(format: "%.2f", roundedSL)
                let tpText = String(format: "%.2f", roundedTP)
                var canonical = orderId + "|" + sideLabel + "|" + cleanSymbol + "|" + lotText + "|" + entryText + "|" + slText + "|" + tpText + "|" + acctUsed + "|" + String(ts)
                if layerCount > 1 { canonical += "|L" + String(layerCount) }   // older bridges reject layered orders instead of opening 1
                if stepUsed > 0 { canonical += "|S" + String(format: "%.2f", stepUsed) + "|M" + String(format: "%.2f", maxUsed) }
                // LIMIT is signed (bridge v3.13+; older bridges reject it instead of sending a market order).
                // MARKET is not added, so orders with Limit Entry OFF still work with any bridge version.
                if entryType == "LIMIT" { canonical += "|ELIMIT" }
                let key = SymmetricKey(data: Data(secret.utf8))
                let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: key)
                body["sig"] = mac.map { String(format: "%02x", $0) }.joined()
            }
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)

            do {
                let (_, resp) = try await noCacheSession.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let ok = (200...299).contains(code)
                let log = MT5ExecutionLog(
                    time: Self.nowString(),
                    side: sideLabel,
                    symbol: cleanSymbol,
                    lot: orderVolume,
                    entry: roundedEntry,
                    sl: roundedSL,
                    tp: roundedTP,
                    status: ok ? "SENT (\(tfTag))\(layerNote)\(limitNote)" : "WEBHOOK ERROR (HTTP \(code))"
                )
                self.mt5ExecutionLogs.insert(log, at: 0)
                if ok {
                    let haptic = UINotificationFeedbackGenerator()
                    haptic.notificationOccurred(.success)
                    noteOrderAttempt("\(sideNote) \(tagNote) \(String(format: "%.2f", orderVolume)) lot delivered to ntfy (HTTP \(code)). Waiting for the EA: a fill or reject message follows")
                } else {
                    noteOrderAttempt("\(sideNote) \(tagNote) NOT delivered: ntfy answered HTTP \(code)\(code == 429 ? " (rate limit, try again later)" : "")")
                }
                return ok
            } catch {
                let log = MT5ExecutionLog(
                    time: Self.nowString(),
                    side: sideLabel,
                    symbol: cleanSymbol,
                    lot: orderVolume,
                    entry: roundedEntry,
                    sl: roundedSL,
                    tp: roundedTP,
                    status: "ERR: \(error.localizedDescription)"
                )
                self.mt5ExecutionLogs.insert(log, at: 0)
                noteOrderAttempt("\(sideNote) \(tagNote) NOT delivered: \(error.localizedDescription)")
                return false
            }
        }

        let accId = mt5AccountId.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = mt5ApiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accId.isEmpty, !token.isEmpty,
              let tradeURL = URL(string: "https://mt-client-api-v1.agiliumtrade.agiliumtrade.ai/users/current/accounts/\(accId)/trade") else { return false }

        var req = URLRequest(url: tradeURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(token, forHTTPHeaderField: "auth-token")

        let payload: [String: Any] = [
            "actionType": actionType,
            "symbol": cleanSymbol,
            "volume": orderVolume,
            "stopLoss": roundedSL,
            "takeProfit": roundedTP,
            "comment": strategyTag == "L" ? "XAUGoldPro-L" : "XAU Gold Pro \(tfTag)"
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        // LAYERS: MetaApi has no count field -> send the extra layers first, 1 s apart (same SL/TP; lot + step if ON).
        if layerCount > 1 {
            let lots = Self.layerLots(base: orderVolume, count: layerCount, step: stepUsed, maxLot: maxUsed)
            for i in 1..<layerCount {
                // Power OFF / auto trade stopped while sending: no more layers.
                guard masterPowerOn, isTest || isAutoTradeEnabled else { break }
                var extra = payload
                extra["volume"] = lots[i]
                var r2 = req
                r2.httpBody = try? JSONSerialization.data(withJSONObject: extra)
                let resp2 = try? await noCacheSession.data(for: r2)
                let code2 = (resp2?.1 as? HTTPURLResponse)?.statusCode ?? 0
                self.mt5ExecutionLogs.insert(MT5ExecutionLog(
                    time: Self.nowString(), side: sideLabel, symbol: cleanSymbol, lot: lots[i],
                    entry: roundedEntry, sl: roundedSL, tp: roundedTP,
                    status: (200...299).contains(code2) ? "LAYER \(i + 1)/\(layerCount) EXECUTED" : "LAYER \(i + 1)/\(layerCount) FAILED (\(code2))"
                ), at: 0)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }

        do {
            let (data, resp) = try await noCacheSession.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 500
            let ok = (200...299).contains(code)
            var statusLabel = ok ? "EXECUTED (\(tfTag))\(layerNote)" : "REJECTED (\(code))"
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let orderId = json["orderId"] as? String {
                    statusLabel = "FILLED #\(orderId)"
                    self.fireTradeFillAlert(id: "ord:\(orderId)", kind: strategyTag == "A" ? "AI" : "Strategy", action: sideLabel,
                                            symbol: cleanSymbol, lot: orderVolume, price: roundedEntry,
                                            sl: roundedSL, tp: roundedTP)
                } else if let msg = json["message"] as? String {
                    statusLabel = "ERR: \(msg)"
                }
            }
            let log = MT5ExecutionLog(
                time: Self.nowString(),
                side: sideLabel,
                symbol: cleanSymbol,
                lot: orderVolume,
                entry: roundedEntry,
                sl: roundedSL,
                tp: roundedTP,
                status: statusLabel
            )
            self.mt5ExecutionLogs.insert(log, at: 0)
            await refreshMT5AccountAndPositions()
            return ok
        } catch {
            let log = MT5ExecutionLog(
                time: Self.nowString(),
                side: sideLabel,
                symbol: cleanSymbol,
                lot: orderVolume,
                entry: roundedEntry,
                sl: roundedSL,
                tp: roundedTP,
                status: "NETWORK FAIL"
            )
            self.mt5ExecutionLogs.insert(log, at: 0)
            return false
        }
    }

    // MARK: - Real Institutional XAU/USD Spot Feed (1.5-Second Live Stream)
    private func startRealSpotPoller() {
        guard masterPowerOn else { return }
        pollingTimer?.invalidate()
        pollingTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self = self, self.masterPowerOn else { return }
            if (self.keepAlive247 || self.isAutoTradeEnabled) && self.audioPlayer?.isPlaying != true {
                self.start247BackgroundGuard()
            }
            guard !self.isPollTickRunning else { return }
            let nowTick = Date().timeIntervalSince1970
            guard nowTick - self.lastPollTickAt >= self.pollCycleSeconds - 0.05 else { return }   // 4.6.2 battery
            self.lastPollTickAt = nowTick
            self.isPollTickRunning = true
            Task { @MainActor in
                defer { self.isPollTickRunning = false }
                await self.fetchRealXAUUSDSpotTick()
                let htfNotReady = (self.h1TrendBias == "SYNCING" || self.m30ConfirmBias == "SYNCING")
                if Date().timeIntervalSince1970 - self.lastHTFRefresh > (htfNotReady ? 20 : 180) {
                    await self.refreshHigherTimeframeStructure()
                }
                if !self.hasLoadedRealHistory && Date().timeIntervalSince1970 - self.lastHistoryAttempt > 20 {
                    await self.loadHistoricalCandlesAnchoredToSpot()
                } else if self.hasLoadedRealHistory && !self.usesBridgeChart && !self.spotMarketClosed
                            && Date().timeIntervalSince1970 - self.lastHistoryRefresh > 600 {
                    // SIGNALFIX: every 10 min, correct the older bars / price shift from the (delayed) history
                    await self.loadHistoricalCandlesAnchoredToSpot(refreshOnly: true)
                }
                if self.scalpMode {
                    let t = Date().timeIntervalSince1970
                    let scalpNotReady = (self.scalp15Bias == "SYNCING" || self.scalp5Bias == "SYNCING")
                    if t - self.lastScalpStructureRefresh > (scalpNotReady ? 15 : 45) {
                        await self.refreshScalpStructure()
                    }
                    if (!self.hasLoadedScalpHistory && t - self.lastScalpHistoryAttempt > 15) || t - self.lastScalpHistoryAttempt > 600 {
                        await self.loadScalpHistory()
                    }
                }
                if self.sniperMode && !self.usesBridgeChart {
                    let t = Date().timeIntervalSince1970
                    if (!self.hasLoadedSniperHistory && t - self.lastSniperHistoryAttempt > 15) || t - self.lastSniperHistoryAttempt > 300 {
                        await self.loadSniperHistory()
                    }
                }
                if self.proFeedNeeded {
                    await self.proPoll()
                }
                if self.newStrategyAnyOn {
                    await self.newStrategiesPoll()        // 3.2.34: six new strategies (I V M D T C), each OFF by default
                }
                if self.structAnyOn {
                    await self.structStrategiesPoll()     // 3.2.38: structure / trend strategies (tags 1-5), each OFF by default
                }
                if self.morningNeedsPoll {
                    await self.morningPoll()              // 3.2.40: morning setups (tags J K Q): only with "Allow trades" ON, + their time exits
                }
                BacktestModel.shared.autoRunIfDue(self)   // 3.2.34: replay on new M5 bars / at the chosen interval (no network, no order)
                if self.isMT5Connected && Date().timeIntervalSince1970 - self.lastMT5SyncTime > 10 {
                    await self.refreshMT5AccountAndPositions()
                }
                if self.usesBridgeChart || (self.masterPowerOn && !self.normalizedWebhookURL().isEmpty) {
                    await self.pollBridgeStreamIfDue()
                }
            }
        }
        RunLoop.main.add(pollingTimer!, forMode: .common)
    }

    @MainActor
    func fetchRealXAUUSDSpotTick() async {
        checkFeedSourceSwitch()
        if usesBridgeChart {
            // GOLD24-7 selected: prices come from the MT5 bridge, not the spot feed
            await pollBridgeStreamIfDue()
            refreshFeedStatus()
            return
        }
        defer { refreshFeedStatus() }
        let nonce = Int(Date().timeIntervalSince1970 * 1000)

        if let sqURL = URL(string: "https://forex-data-feed.swissquote.com/public-quotes/bboquotes/instrument/XAU/USD?_=\(nonce)") {
            var req = URLRequest(url: sqURL)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.timeoutInterval = 4

            if let (data, _) = try? await noCacheSession.data(for: req),
               let platforms = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for platform in platforms {
                    if let prices = platform["spreadProfilePrices"] as? [[String: Any]],
                       let prime = prices.first,
                       let bid = prime["bid"] as? Double,
                       let ask = prime["ask"] as? Double,
                       bid > 2000 {
                        let mid = ((bid + ask) / 2.0) + self.spotSpread
                        self.bidPrice = bid + self.spotSpread
                        self.askPrice = ask + self.spotSpread
                        self.spotFailCount = 0
                        self.applyLiveXAUTick(mid)
                        return
                    }
                }
            }
        }

        if let gpURL = URL(string: "https://api.gold-api.com/price/XAU?_=\(nonce)") {
            var req = URLRequest(url: gpURL)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.timeoutInterval = 4
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")

            if let (data, _) = try? await noCacheSession.data(for: req),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let xau = json["price"] as? Double, xau > 2000 {
                let adjusted = xau + self.spotSpread
                self.bidPrice = adjusted - 0.25
                self.askPrice = adjusted + 0.25
                self.spotFailCount = 0
                self.applyLiveXAUTick(adjusted)
                return
            }
        }
        // FIX: both price sources failed. After 4 failed polls in a row stop showing LIVE.
        spotFailCount += 1
        if spotFailCount >= 4 { isConnected = false }
    }

    @MainActor
    private func applyLiveXAUTick(_ liveSpot: Double) {
        self.isConnected = true
        if abs(liveSpot - lastSpotMid) >= 0.005 {        // frozen-feed detection (market closed / holiday)
            lastSpotMid = liveSpot
            lastSpotChange = Date().timeIntervalSince1970
        }
        let nowTs = Date().timeIntervalSince1970
        let uiDue = nowTs - lastUITickPublish >= 1.0 || lastUITickPublish == 0
        if uiDue {
            self.spotPrice = liveSpot
            self.lastTickTime = Self.nowString()
            lastUITickPublish = nowTs
        } else if abs(liveSpot - spotPrice) >= 0.5 {
            self.spotPrice = liveSpot
        }

        if self.openReference == 0 { self.openReference = liveSpot }
        if uiDue {
            self.deltaValue = liveSpot - self.openReference
            self.deltaPercent = (self.deltaValue / self.openReference) * 100.0
        }

        if self.sessionHigh == 0 || liveSpot > self.sessionHigh { self.sessionHigh = liveSpot }
        if self.sessionLow == 0 || liveSpot < self.sessionLow { self.sessionLow = liveSpot }

        // SIGNALFIX: no candles from a closed / frozen market price (weekend, daily break). Before, the app kept adding
        // flat bars at the last price all weekend, so on Monday the 15M history (Normal + Bounce: EMA 50/200, ADX, VWAP)
        // was mostly fake flat bars. Now the bars stop, and the candle-gap check reloads real history at the reopen.
        if self.spotMarketClosed {
            if self.isIslandActive { self.startOrUpdateDynamicIsland() }
            return
        }

        if self.candles.count < 55 {
            self.bootstrapCandlesAround(price: liveSpot)
            self.evaluateMultiTimeframeSignals(livePrice: liveSpot)
        } else {
            let didCloseCandle = self.appendOrUpdateLiveCandle(price: liveSpot)
            self.trackAutoTradeOutcome(livePrice: liveSpot)
            self.checkLockedTradeOutcome(livePrice: liveSpot)
            if didCloseCandle || self.indicatorVotes.isEmpty {
                self.evaluateMultiTimeframeSignals(livePrice: liveSpot)
            } else {
                self.refreshNormalPreview(livePrice: liveSpot)
            }
        }

        if self.sniperMode && self.hasLoadedSniperHistory {
            if self.appendOrUpdateSniperCandle(price: liveSpot) {
                self.evaluateSniper(livePrice: liveSpot)          // a 5M candle just closed
            }
        }

        if self.proFeedNeeded && self.hasLoadedProHistory && !self.usesBridgeChart {
            if self.appendOrUpdateProCandle(price: liveSpot) {
                self.evaluateProStrategies(livePrice: liveSpot)   // an M5 candle just closed
            }
        }

        if self.scalpMode && self.hasLoadedScalpHistory {
            let closed1m = self.appendOrUpdateScalpCandle(price: liveSpot)
            if closed1m {
                self.evaluateScalpLayer(livePrice: liveSpot)
            }
        }

        if self.isIslandActive && uiDue {
            self.startOrUpdateDynamicIsland()
        }
    }

    private func appendOrUpdateScalpCandle(price: Double) -> Bool {
        guard !scalpCandles.isEmpty else { return false }
        let barDuration = 60.0
        let now = Date()
        let lastBar = scalpCandles[scalpCandles.count - 1]
        let barStart = floor(now.timeIntervalSince1970 / barDuration) * barDuration
        // FIX: same gap check for the 1M scalp candles (reloaded by the poller within ~15 s).
        // SIGNALFIX: at least 15 min (a fresh, 10 min delayed Yahoo load ends ~10 min back -> no reload loop)
        if barStart > lastBar.time.timeIntervalSince1970 + max(barDuration * 3, 900) - 1
            && now.timeIntervalSince1970 - lastScalpGapReload > 300 {
            lastScalpGapReload = now.timeIntervalSince1970
            hasLoadedScalpHistory = false
            lastScalpHistoryAttempt = 0
            return false
        }
        if barStart >= lastBar.time.timeIntervalSince1970 + barDuration - 1 {
            scalpCandles.append(GoldCandle(time: Date(timeIntervalSince1970: barStart), open: price, high: price, low: price, close: price, volume: 1.0))
            if liveSinceScalp == 0 { liveSinceScalp = now.timeIntervalSince1970 - barStart < 5 ? barStart : barStart + barDuration }
            if scalpCandles.count > 400 {
                scalpCandles.removeFirst(scalpCandles.count - 400)
            }
            return true
        } else {
            let idx = scalpCandles.count - 1
            scalpCandles[idx].close = price
            scalpCandles[idx].volume += 1.0
            if price > scalpCandles[idx].high { scalpCandles[idx].high = price }
            if price < scalpCandles[idx].low { scalpCandles[idx].low = price }
            return false
        }
    }

    private func bootstrapCandlesAround(price: Double) {
        var seed: [GoldCandle] = []
        let now = Date()
        for i in stride(from: 65, through: 0, by: -1) {
            let t = now.addingTimeInterval(Double(-i * 300))
            seed.append(GoldCandle(time: t, open: price, high: price + 0.30, low: price - 0.30, close: price, volume: 10.0))
        }
        self.candles = seed
    }

    private func appendOrUpdateLiveCandle(price: Double) -> Bool {
        guard !candles.isEmpty else { return false }
        let tfMinutes = Double(selectedTimeframe) ?? 5.0
        let barDuration = tfMinutes * 60.0
        let now = Date()
        let lastBar = candles[candles.count - 1]

        let barStart = floor(now.timeIntervalSince1970 / barDuration) * barDuration
        // FIX: if bars are missing (the app was suspended), indicators would run on gappy candles.
        // Block signals and let the poller reload real history (at most once per 5 min).
        // SIGNALFIX: at least 20 min, because a fresh (10 min delayed) Yahoo load always ends ~10 min back.
        if hasLoadedRealHistory && barStart > lastBar.time.timeIntervalSince1970 + max(barDuration * 2, 1200) - 1
            && now.timeIntervalSince1970 - lastGapReload > 300 {
            lastGapReload = now.timeIntervalSince1970
            hasLoadedRealHistory = false
            lastHistoryAttempt = 0
        }
        if barStart >= lastBar.time.timeIntervalSince1970 + barDuration - 1 {
            candles.append(GoldCandle(time: Date(timeIntervalSince1970: barStart), open: price, high: price, low: price, close: price, volume: 1.0))
            if liveSinceMain == 0 { liveSinceMain = now.timeIntervalSince1970 - barStart < 5 ? barStart : barStart + barDuration }
            if candles.count > 320 {
                candles.removeFirst(candles.count - 320)
            }
            return true
        } else {
            let idx = candles.count - 1
            candles[idx].close = price
            candles[idx].volume += 1.0
            if price > candles[idx].high { candles[idx].high = price }
            if price < candles[idx].low { candles[idx].low = price }
            return false
        }
    }

    private func checkLockedTradeOutcome(livePrice: Double) {
        for (s, maxAge) in [("N", 900.0), ("S", 300.0), ("B", 600.0)] where s == "N" || strategyLocks[s] != nil {
            withStrategyLock(s) { checkOneLock(livePrice: livePrice, maxAge: maxAge) }
        }
    }

    private func checkOneLock(livePrice: Double, maxAge: TimeInterval) {
        guard !activeLockedSignal.isEmpty else { return }
        let elapsed = Date().timeIntervalSince1970 - lastAlertTimestamp
        // FIX: release the signal lock at the target the ORDER actually uses (TP1 unless the Connect tab TP mode is TP2).
        // It used to wait for TP2 (or the stop, or 12 h) even when the trade had already closed at TP1, so no new signal
        // (and no new Layers / Normal order) could appear for hours.
        let releaseTP = (mt5TpMode == "TP2") ? lockedTP2 : lockedTP1

        if activeLockedSignal.hasPrefix("BUY") {
            if livePrice <= lockedSL || livePrice >= releaseTP || elapsed > maxAge {
                activeLockedSignal = ""
            }
        } else if activeLockedSignal.hasPrefix("SELL") {
            if livePrice >= lockedSL || livePrice <= releaseTP || elapsed > maxAge {
                activeLockedSignal = ""
            }
        }
    }

    // MARK: - Market data (Yahoo Finance GC=F, anchored to live XAU/USD spot)
    private func fetchYahooCandles(interval: String, range: String) async -> [GoldCandle] {
        let hosts = ["query1.finance.yahoo.com", "query2.finance.yahoo.com"]
        var fetchedData: Data? = nil
        for host in hosts {
            guard let url = URL(string: "https://\(host)/v8/finance/chart/GC=F?interval=\(interval)&range=\(range)&includePrePost=false") else { continue }
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.timeoutInterval = 10
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")

            if let (data, resp) = try? await noCacheSession.data(for: req),
               let code = (resp as? HTTPURLResponse)?.statusCode, code == 200 {
                fetchedData = data
                break
            }
        }
        guard let data = fetchedData,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = json["chart"] as? [String: Any],
              let results = chart["result"] as? [[String: Any]],
              let first = results.first,
              let stamps = first["timestamp"] as? [NSNumber],
              let indicators = first["indicators"] as? [String: Any],
              let quotes = indicators["quote"] as? [[String: Any]],
              let q = quotes.first,
              let opens = q["open"] as? [Any],
              let highs = q["high"] as? [Any],
              let lows = q["low"] as? [Any],
              let closes = q["close"] as? [Any] else { return [] }

        let vols = (q["volume"] as? [Any]) ?? []
        var out: [GoldCandle] = []
        for i in 0..<stamps.count {
            guard i < opens.count, i < highs.count, i < lows.count, i < closes.count,
                  let o = (opens[i] as? NSNumber)?.doubleValue,
                  let h = (highs[i] as? NSNumber)?.doubleValue,
                  let l = (lows[i] as? NSNumber)?.doubleValue,
                  let c = (closes[i] as? NSNumber)?.doubleValue,
                  c > 1000 else { continue }
            let v = (i < vols.count ? (vols[i] as? NSNumber)?.doubleValue : nil) ?? 1.0
            out.append(GoldCandle(time: Date(timeIntervalSince1970: stamps[i].doubleValue), open: o, high: h, low: l, close: c, volume: max(v, 0.01)))
        }
        return out
    }

    @MainActor
    func refreshHigherTimeframeStructure() async {
        let nowTs = Date().timeIntervalSince1970
        self.lastHTFRefresh = nowTs
        if usesBridgeChart { return }   // GOLD24-7: trend comes from the bridge's H1 / M30 bars
        var h1OK = false
        var m30OK = false

        // 1H TREND: EMA 50 vs EMA 200 AND price vs EMA 50 (closed candles only)
        let h1 = await fetchYahooCandles(interval: "60m", range: "3mo")
        let h1Closes = Self.closedYahooBars(h1, barSeconds: 3600).map { $0.close }   // SIGNALFIX: closed bars only
        if h1Closes.count >= 205, let last = h1Closes.last {
            let e50 = Self.ema(h1Closes, period: 50)
            let e200 = Self.ema(h1Closes, period: 200)
            if e50 > e200 && last > e50 {
                self.h1TrendBias = "BULLISH"
            } else if e50 < e200 && last < e50 {
                self.h1TrendBias = "BEARISH"
            } else {
                self.h1TrendBias = "NEUTRAL"
            }
            h1OK = true
        }

        // 30M CONFIRMATION: EMA 50 vs EMA 200
        let m30 = await fetchYahooCandles(interval: "30m", range: "1mo")
        let m30Closes = Self.closedYahooBars(m30, barSeconds: 1800).map { $0.close }
        if m30Closes.count >= 205 {
            let e50 = Self.ema(m30Closes, period: 50)
            let e200 = Self.ema(m30Closes, period: 200)
            self.m30ConfirmBias = e50 > e200 ? "BULLISH" : "BEARISH"
            m30OK = true
        }

        if h1OK && m30OK { self.lastHTFSuccess = nowTs }
        // Never trade on stale trend data: after 30 min without a fresh read, go back to SYNCING.
        if nowTs - self.lastHTFSuccess > 1800 {
            self.h1TrendBias = "SYNCING"
            self.m30ConfirmBias = "SYNCING"
        }
    }

    @MainActor
    func loadHistoricalCandlesAnchoredToSpot(refreshOnly: Bool = false) async {
        self.lastHistoryAttempt = Date().timeIntervalSince1970
        self.lastHistoryRefresh = self.lastHistoryAttempt
        if usesBridgeChart {
            if refreshOnly { return }
            applyBridgeSeriesToEngine(forceEvaluate: true)   // GOLD24-7 candles for the selected timeframe
            return
        }
        let cfg: (String, String)
        switch selectedTimeframe {
        case "5": cfg = ("5m", "5d")
        case "30": cfg = ("30m", "1mo")
        default: cfg = ("15m", "10d")
        }

        let raw = await fetchYahooCandles(interval: cfg.0, range: cfg.1)
        if raw.count >= 215, let lastRaw = raw.last {
            let basis = self.spotPrice > 2000 ? (self.spotPrice - lastRaw.close) : self.spotSpread
            // SIGNALFIX: keep the live bars and only refresh the older / missing ones (Yahoo is ~10 min delayed)
            let yahooSecs: Double = cfg.0 == "5m" ? 300 : (cfg.0 == "30m" ? 1800 : 900)
            let liveSecs = (Double(selectedTimeframe) ?? 5.0) * 60.0
            if self.hasLoadedRealHistory, yahooSecs == liveSecs,
               let merged = Self.mergeDelayedHistory(raw: raw, current: self.candles, liveSince: self.liveSinceMain,
                                                     barSeconds: yahooSecs, fallbackBasis: basis, keep: 320) {
                self.candles = merged
                if !refreshOnly {
                    self.evaluateMultiTimeframeSignals(livePrice: self.spotPrice > 2000 ? self.spotPrice : (merged.last?.close ?? 0))
                }
                return
            }
            if refreshOnly { return }                       // a periodic refresh never replaces the live bars
            self.liveSinceMain = 0
            let shifted = raw.suffix(300).map {
                GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
            }
            self.candles = Array(shifted)
            self.hasLoadedRealHistory = true
            self.sessionHigh = max(self.sessionHigh, shifted.suffix(60).map { $0.high }.max() ?? self.spotPrice)
            let recentLow = shifted.suffix(60).map { $0.low }.min() ?? self.spotPrice
            self.sessionLow = self.sessionLow == 0 ? recentLow : min(self.sessionLow, recentLow)
            self.evaluateMultiTimeframeSignals(livePrice: self.spotPrice > 2000 ? self.spotPrice : (shifted.last?.close ?? 0))
            return
        }

        if refreshOnly { return }                           // SIGNALFIX: a failed refresh keeps the current bars
        // Fallback: PAXG history (previous source)
        await loadHistoricalFromCryptoCompare()
    }

    @MainActor
    func loadHistoricalFromCryptoCompare() async {
        let tfMins = Int(selectedTimeframe) ?? 5
        let nonce = Int(Date().timeIntervalSince1970 * 1000)

        if let ccURL = URL(string: "https://min-api.cryptocompare.com/data/v2/histominute?fsym=PAXG&tsym=USD&limit=210&aggregate=\(tfMins)&_=\(nonce)") {
            var req = URLRequest(url: ccURL)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.timeoutInterval = 8

            if let (data, _) = try? await noCacheSession.data(for: req),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dataObj = json["Data"] as? [String: Any],
               let rows = dataObj["Data"] as? [[String: Any]], rows.count >= 55,
               let lastRow = rows.last,
               let lastRawClose = lastRow["close"] as? Double, lastRawClose > 1000 {

                let dynamicBasis = self.spotPrice > 2000 ? (self.spotPrice - lastRawClose) : self.spotSpread
                self.paxgPrice = lastRawClose

                var loaded: [GoldCandle] = []
                for r in rows {
                    if let ts = r["time"] as? Double,
                       let o = r["open"] as? Double,
                       let h = r["high"] as? Double,
                       let l = r["low"] as? Double,
                       let c = r["close"] as? Double, c > 1000 {
                        let vol = (r["volumeto"] as? Double) ?? 1.0
                        loaded.append(GoldCandle(
                            time: Date(timeIntervalSince1970: ts),
                            open: o + dynamicBasis,
                            high: h + dynamicBasis,
                            low: l + dynamicBasis,
                            close: c + dynamicBasis,
                            volume: max(vol, 0.01)
                        ))
                    }
                }

                if loaded.count >= 55 {
                    self.candles = loaded
                    self.hasLoadedRealHistory = true
                    if self.spotPrice > 2000 {
                        self.candles[self.candles.count - 1].close = self.spotPrice
                    }
                    self.sessionHigh = max(self.sessionHigh, loaded.suffix(60).map(\.high).max() ?? self.spotPrice)
                    let recentLow = loaded.suffix(60).map(\.low).min() ?? self.spotPrice
                    self.sessionLow = self.sessionLow == 0 ? recentLow : min(self.sessionLow, recentLow)
                    self.evaluateMultiTimeframeSignals(livePrice: self.spotPrice > 2000 ? self.spotPrice : loaded.last!.close)
                }
            }
        }
    }

    // MARK: - Bounce mode (counter-trend, both sides, small fixed TP)
    @MainActor
    func setBounceMode(_ on: Bool) {
        defer { scheduleBridgeConfigPush() }   // goldTrading / AI setups follow the old modes (3.2.17)
        bounceMode = on                       // runs alongside normal (and scalping); no mutual exclusion
        strategyLocks["B"] = nil
        strategyVotes["B"] = nil
        lastBounceBarStamp = 0
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let ref = spotPrice > 2000 ? spotPrice : (candles.last?.close ?? 0)
        if ref > 2000 { evaluateMultiTimeframeSignals(livePrice: ref) }
    }

    func evaluateBounceSignals(livePrice: Double, silent: Bool = false) {
        // In silent mode the screen keeps showing the normal strategy unless a bounce signal actually fires.
        let saved = (overallSignal: overallSignal, tradePlanText: tradePlanText, liveSetupBias: liveSetupBias,
                     liveEntry: liveEntry, liveSL: liveSL, liveTP1: liveTP1, liveTP2: liveTP2,
                     buyVotes: buyVotes, sellVotes: sellVotes, activeRulesCount: activeRulesCount,
                     requiredVotesCount: requiredVotesCount, indicatorVotes: indicatorVotes,
                     activeSignalTimeframe: activeSignalTimeframe, activeSessionBadge: activeSessionBadge)
        defer {
            if silent && activeLockedSignal.isEmpty {
                overallSignal = saved.overallSignal
                tradePlanText = saved.tradePlanText
                liveSetupBias = saved.liveSetupBias
                liveEntry = saved.liveEntry
                liveSL = saved.liveSL
                liveTP1 = saved.liveTP1
                liveTP2 = saved.liveTP2
                buyVotes = saved.buyVotes
                sellVotes = saved.sellVotes
                activeRulesCount = saved.activeRulesCount
                requiredVotesCount = saved.requiredVotesCount
                indicatorVotes = saved.indicatorVotes
                activeSignalTimeframe = saved.activeSignalTimeframe
                activeSessionBadge = saved.activeSessionBadge
            }
        }
        guard hasLoadedRealHistory else {
            self.overallSignal = "SYNCING MARKET DATA…"
            return
        }
        // 3.2.34: the rules are the pure ClassicRules.bounce (moved there verbatim); this applies its result exactly as before.
        let nowDate = Date()
        let tfLabel = selectedTimeframeLabel
        let lock: ClassicLockView? = activeLockedSignal.isEmpty ? nil :
            ClassicLockView(signal: activeLockedSignal, timeframe: lockedTimeframe, entry: lockedEntry, sl: lockedSL, tp1: lockedTP1, tp2: lockedTP2)
        guard let r = ClassicRules.bounce(closed: Array(candles.dropLast(1)), livePrice: livePrice, tfLabel: tfLabel,
                                          barSeconds: selectedBarSeconds, now: nowDate, ruleOn: { self.isRuleEnabled($0) },
                                          consensusPct: signalConsensusPct, tp1: bounceTP1, tp2: bounceTP2, lock: lock,
                                          memory: ClassicMemory(lastAlertTimestamp: lastAlertTimestamp, lastAlertPrice: lastAlertPrice,
                                                                lastBarStamp: lastBounceBarStamp)) else { return }
        self.activeSignalTimeframe = r.signalTimeframe
        self.activeSessionBadge = r.sessionBadge
        self.buyVotes = r.buys
        self.sellVotes = r.sells
        self.activeRulesCount = r.enabledTotal
        self.requiredVotesCount = r.needed
        self.indicatorVotes = r.votes

        if r.locked {
            self.overallSignal = r.signal
            self.liveEntry = r.entry
            self.liveSL = r.sl
            self.liveTP1 = r.tp1
            self.liveTP2 = r.tp2
            self.tradePlanText = r.plan
            return
        }

        self.liveSetupBias = r.setupBias
        self.liveEntry = r.entry
        self.liveSL = r.sl
        self.liveTP1 = r.tp1
        self.liveTP2 = r.tp2
        self.overallSignal = r.signal
        self.tradePlanText = r.plan

        if r.fire {
            let now = nowDate.timeIntervalSince1970
            let coreDirection = r.direction
            self.lastBounceBarStamp = r.barStamp
            self.activeLockedSignal = r.signal
            self.lockedTimeframe = tfLabel
            self.lockedEntry = liveEntry
            self.lockedSL = liveSL
            self.lockedTP1 = liveTP1
            self.lockedTP2 = liveTP2
            self.lastAlertTimestamp = now
            self.lastAlertPrice = r.entryRef

            fireSignalAlert(signal: r.signal, timeframe: tfLabel, direction: coreDirection, price: r.entryRef, plan: r.plan)
            autoExecute(direction: coreDirection, tf: tfLabel, entry: lockedEntry, sl: lockedSL, tp1: lockedTP1, tp2: lockedTP2,
                        signalTag: "\(coreDirection)_BOUNCE_\(tfLabel)_\(Int(now))", maxAge: 30 * 60)
        }
    }

    // MARK: - Scalping layer (15M trend · 5M confirm · 1M entry, small SL / small TP)
    @MainActor
    func setScalpMode(_ on: Bool) {
        defer { scheduleBridgeConfigPush() }   // goldTrading / AI setups follow the old modes (3.2.17)
        scalpMode = on                        // runs alongside normal (and bounce); no mutual exclusion
        strategyLocks["S"] = nil
        strategyVotes["S"] = nil
        lastScalpBarStamp = 0
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task { @MainActor in
            if on && self.usesBridgeChart {
                self.lastBridgeScalpStamp = 0
                self.applyBridgeSeriesToEngine()      // GOLD24-7: build 5M scalp bars from what the bridge already sent
            } else if on {
                await self.refreshScalpStructure()
                await self.loadScalpHistory()
            } else {
                let ref = self.spotPrice > 2000 ? self.spotPrice : (self.candles.last?.close ?? 0)
                if ref > 2000 { self.evaluateMultiTimeframeSignals(livePrice: ref) }
            }
        }
    }

    @MainActor
    func refreshScalpStructure() async {
        let nowTs = Date().timeIntervalSince1970
        lastScalpStructureRefresh = nowTs
        if usesBridgeChart { return }   // scalping is not available on GOLD24-7
        var ok15 = false
        var ok5 = false

        // 15M trend: EMA 50 vs EMA 200 and price vs EMA 50
        let m15 = await fetchYahooCandles(interval: "15m", range: "10d")
        let c15 = Self.closedYahooBars(m15, barSeconds: 900).map { $0.close }
        if c15.count >= 205, let last = c15.last {
            let e50 = Self.ema(c15, period: 50)
            let e200 = Self.ema(c15, period: 200)
            if e50 > e200 && last > e50 {
                scalp15Bias = "BULLISH"
            } else if e50 < e200 && last < e50 {
                scalp15Bias = "BEARISH"
            } else {
                scalp15Bias = "NEUTRAL"
            }
            ok15 = true
        }

        // 5M confirmation: EMA 20 vs EMA 50 and price vs EMA 20
        let m5 = await fetchYahooCandles(interval: "5m", range: "5d")
        let c5 = Self.closedYahooBars(m5, barSeconds: 300).map { $0.close }
        if c5.count >= 60, let last = c5.last {
            let e20 = Self.ema(c5, period: 20)
            let e50 = Self.ema(c5, period: 50)
            if e20 > e50 && last > e20 {
                scalp5Bias = "BULLISH"
            } else if e20 < e50 && last < e20 {
                scalp5Bias = "BEARISH"
            } else {
                scalp5Bias = "NEUTRAL"
            }
            ok5 = true
        }

        if ok15 && ok5 { lastScalpStructureSuccess = nowTs }
        if nowTs - lastScalpStructureSuccess > 600 {
            scalp15Bias = "SYNCING"
            scalp5Bias = "SYNCING"
        }
    }

    @MainActor
    func loadScalpHistory() async {
        lastScalpHistoryAttempt = Date().timeIntervalSince1970
        if usesBridgeChart { return }
        let raw = await fetchYahooCandles(interval: "1m", range: "1d")
        guard raw.count >= 80, let lastRaw = raw.last else { return }
        let basis = spotPrice > 2000 ? (spotPrice - lastRaw.close) : spotSpread
        // SIGNALFIX: the 10-min refresh used to REPLACE the live 1M bars with 10 min old Yahoo bars (erasing the
        // latest move from EMA 9/21, MACD, RSI, breakout). Now it keeps them and only fills older / missing bars.
        if hasLoadedScalpHistory, let merged = Self.mergeDelayedHistory(raw: raw, current: scalpCandles, liveSince: liveSinceScalp,
                                                                        barSeconds: 60, fallbackBasis: basis, keep: 400) {
            scalpCandles = merged
            return
        }
        liveSinceScalp = 0
        scalpCandles = Array(raw.suffix(300)).map {
            GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
        }
        hasLoadedScalpHistory = true
        evaluateScalpLayer(livePrice: spotPrice > 2000 ? spotPrice : (scalpCandles.last?.close ?? 0))
    }

    func evaluateScalpSignals(livePrice: Double) {
        if applySignalGate() { return }
        guard hasLoadedScalpHistory else {
            self.overallSignal = "SYNCING SCALP DATA…"
            self.activeSignalTimeframe = scalpTFLabel
            return
        }
        // 3.2.34: the rules are the pure ClassicRules.scalp (moved there verbatim); this applies its result exactly as before.
        let nowDate = Date()
        let lock: ClassicLockView? = activeLockedSignal.isEmpty ? nil :
            ClassicLockView(signal: activeLockedSignal, timeframe: lockedTimeframe, entry: lockedEntry, sl: lockedSL, tp1: lockedTP1, tp2: lockedTP2)
        guard let r = ClassicRules.scalp(closed: Array(scalpCandles.dropLast(1)), livePrice: livePrice, tfLabel: scalpTFLabel,
                                         barSeconds: scalpBarSeconds, now: nowDate, ruleOn: { self.isRuleEnabled($0) },
                                         trendOn: { self.scalpTrendOn($0) }, scalp15Bias: scalp15Bias, scalp5Bias: scalp5Bias,
                                         minVotes: scalpMinVotes, smallMode: scalpSmallMode, smallSL: scalpSmallSL, smallTP: scalpSmallTP,
                                         sessionOnly: scalpSessionOnly, lock: lock,
                                         memory: ClassicMemory(lastAlertTimestamp: lastAlertTimestamp, lastAlertPrice: lastAlertPrice,
                                                               lastBarStamp: lastScalpBarStamp)) else { return }
        self.activeSignalTimeframe = r.signalTimeframe
        self.activeSessionBadge = r.sessionBadge
        self.buyVotes = r.buys
        self.sellVotes = r.sells
        self.activeRulesCount = r.enabledTotal
        self.requiredVotesCount = r.needed
        self.indicatorVotes = r.votes

        if r.locked {
            self.overallSignal = r.signal
            self.liveEntry = r.entry
            self.liveSL = r.sl
            self.liveTP1 = r.tp1
            self.liveTP2 = r.tp2
            self.tradePlanText = r.plan
            return
        }

        self.liveSetupBias = r.setupBias
        self.liveEntry = r.entry
        self.liveSL = r.sl
        self.liveTP1 = r.tp1
        self.liveTP2 = r.tp2
        self.overallSignal = r.signal
        self.tradePlanText = r.plan

        if r.fire {
            let now = nowDate.timeIntervalSince1970
            let coreDirection = r.direction
            self.lastScalpBarStamp = r.barStamp
            self.activeLockedSignal = r.signal
            self.lockedTimeframe = scalpTFLabel
            self.lockedEntry = liveEntry
            self.lockedSL = liveSL
            self.lockedTP1 = liveTP1
            self.lockedTP2 = liveTP2
            self.lastAlertTimestamp = now
            self.lastAlertPrice = r.entryRef

            fireSignalAlert(signal: r.signal, timeframe: scalpTFLabel, direction: coreDirection, price: r.entryRef, plan: r.plan)
            autoExecute(direction: coreDirection, tf: scalpTFLabel, entry: lockedEntry, sl: lockedSL, tp1: lockedTP1, tp2: lockedTP2,
                        signalTag: "\(coreDirection)_\(scalpTFLabel)_\(Int(now))", maxAge: 6 * 3600)   // wider SL/TP: trades can last hours
        }
    }

    // Shared auto-execution: ONE order per selected account, full lot, with SL and the chosen TP (TP1 or TP2).
    func autoExecute(direction: String, tf: String, entry: Double, sl: Double, tp1: Double, tp2: Double, signalTag: String, maxAge: TimeInterval) {
        sigCtx = SigCtx(method: Self.strategyName(layersMode ? "L" : currentStrategy), tf: tf, dir: direction, entry: entry, sl: sl, tp: tp1)
        defer { sigCtx = nil }
        // SNIPER ON: standalone mode blocks Normal/Scalp/Bounce auto-orders.
        if sniperMode {
            noteOrderAttempt("\(Self.strategyName(currentStrategy)) \(direction) signal NOT traded: SNIPER is ON and blocks Normal / Scalping / Bounce orders (switch Sniper OFF)")
            return
        }
        // LAYERS ON: only the Normal signal trades, as strategy "L" with N layers of the fixed layers lot.
        if layersMode && currentStrategy != "N" {
            noteOrderAttempt("\(Self.strategyName(currentStrategy)) \(direction) signal NOT traded: LAYERS is ON, so only the Normal signal trades (switch Layers OFF)")
            return
        }
        let strategy = layersMode ? "L" : currentStrategy        // N / S / B / L: one open auto trade per strategy
        guard oldStrategyOn(strategy) else {                      // 3.2.18: only a strategy that is explicitly ON may order
            noteOrderAttempt("\(Self.strategyName(strategy)) \(direction) signal NOT traded: that strategy is not switched ON")
            return
        }
        let layers = layersMode ? layersCountClamped : (strategy == "S" ? scalpLayersClamped : 1)
        let sName = Self.strategyName(strategy)
        guard masterPowerOn else { return }
        guard isMT5Connected else { noteOrderAttempt("\(sName) \(direction) signal NOT traded: MT5 is not connected"); return }
        guard isAutoTradeEnabled else { noteOrderAttempt("\(sName) \(direction) signal is alert-only: Auto Trade is OFF"); return }
        guard lastExecutedTags[strategy] != signalTag else { return }   // same signal already sent (normal)
        guard riskAllowsNewTrade(strategy) else { noteOrderAttempt("\(sName) \(direction) signal NOT traded: \(riskStatus)"); return }
        if let blocked = signalBlockReason { noteOrderAttempt("\(sName) \(direction) signal NOT traded: \(blocked)"); return }
        if let gate = backtestGateBlock(strategy == "S" ? .scalp : (strategy == "B" ? .bounce : .normal)) {   // 3.2.34, switch ON by default
            noteOrderAttempt("\(sName) \(direction) signal NOT traded: \(gate)"); return
        }
        if let skip = maxSLSkip(entry: entry, sl: sl, tp: tp1, method: strategy == "S" ? .scalp : .normal) { noteOrderAttempt("\(sName) \(direction) signal NOT traded: \(skip)"); return }   // 3.2.41 / 3.2.42 Small SL
        if let c = conflictBlock(strategy == "S" ? .scalp : (strategy == "B" ? .bounce : .normal), tfLabel: tf, direction: direction) {
            noteOrderAttempt("\(sName) \(direction) signal NOT traded: \(c)"); return
        }
        let finalTP = (mt5TpMode == "TP2") ? tp2 : tp1
        // GOLD24-7 signals only go to GOLD24-7 accounts and spot signals only to the others (their prices differ).
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        let plans = targetAccounts.compactMap { a -> (acct: String, lot: Double, symbol: String)? in
            let st = accountSettings(a)
            guard (st.symbol.uppercased() == want) == bridgeFeed else { return nil }
            return (acct: a, lot: self.layersMode ? self.layerSettings(for: st.symbol).lot : st.lot, symbol: st.symbol)
        }
        guard !plans.isEmpty else {
            noteOrderAttempt("\(sName) \(direction) signal NOT traded: no account matches this price feed (\(bridgeFeed ? "chart is GOLD24-7 but the account symbol is not" : "chart is spot but the account symbol is GOLD24-7")). Check the symbol on the Connect tab")
            return
        }
        Task { @MainActor in
            var anySent = false
            var sentAccounts: [String] = []
            var first = true
            await self.waitForOrderSlot()     // another strategy may be sending right now (5 s gap between orders)
            for plan in plans {
                let ok = await self.executeMT5Trade(direction: direction, entry: entry, sl: sl, tp: finalTP, timeframe: tf, volume: plan.lot, isSecondLeg: !first, account: plan.acct, symbolOverride: plan.symbol, strategyTag: strategy, layers: layers,
                                                    lotStep: self.layersMode ? self.layerSettings(for: plan.symbol).step : 0,
                                                    layerMaxLot: self.layerSettings(for: plan.symbol).maxLot)
                first = false
                if ok {
                    anySent = true
                    sentAccounts.append(plan.acct)
                }
            }
            if anySent {
                self.lastExecutedTags[strategy] = signalTag
                self.openAutoTrades[strategy, default: []].append(AutoTradeTrack(
                    dir: direction,
                    entry: entry,
                    sl: sl,
                    tp1: finalTP,
                    tp2: finalTP,
                    split: false,
                    splitAccounts: sentAccounts,
                    time: Date().timeIntervalSince1970,
                    maxAge: maxAge,
                    strategy: strategy,
                    layers: layers
                ))
            }
        }
    }

    @MainActor
    private func waitForOrderSlot() async {
        var waited = 0
        while (isSendingOrder || Date().timeIntervalSince1970 - lastWebhookSendTime < 5.0) && waited < 30 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            waited += 1
        }
    }

    // Test orders go to every selected account.
    // Test orders: never sent with SL/TP 0. Entry is the price of the TARGET symbol (GOLD24-7 = bridge price, others =
    // spot). If the live setup levels don't fit that entry (no setup / market closed / other feed), a safe fallback is
    // used: distance = max(ATR, $5), SL = entry -/+ dist, TP = entry +/- 2 x dist. One test per 5 s (no double sends).
    @Published var testOrderCooling: Bool = false
    @MainActor
    func executeTestOnTargets(direction: String, entry: Double, sl: Double, tp: Double, timeframe: String) async {
        guard masterPowerOn, !testOrderCooling else { noteOrderAttempt("Test order skipped: wait 5 s between tests"); return }
        testOrderCooling = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            self.testOrderCooling = false
        }
        let dirUp = direction.uppercased()
        let dir = dirUp.contains("SELL") ? "SELL" : "BUY"            // empty / neutral -> BUY
        let isBuy = dir == "BUY"
        let atrNow = candles.count > 16 ? Self.atr(Array(candles.dropLast(1)), period: 14) : 0
        let dist = max(atrNow.isFinite ? atrNow : 0, 5.0)
        let want = Self.streamSymbol.uppercased()
        var first = true
        for a in targetAccounts {
            let st = accountSettings(a)
            let isBridgeSym = st.symbol.uppercased() == want
            var e: Double
            if isBridgeSym {
                e = bridgePriceFresh ? (streamBid + streamAsk) / 2.0 : 0
            } else {
                e = usesBridgeChart ? 0 : (spotPrice > 0 ? spotPrice : entry)
            }
            e = (e * 100).rounded() / 100
            guard e > 0 else {
                mt5ExecutionLogs.insert(MT5ExecutionLog(time: Self.nowString(), side: dir, symbol: st.symbol, lot: st.lot,
                                                        entry: 0, sl: 0, tp: 0,
                                                        status: isBridgeSym ? "TEST BLOCKED: NO FRESH GOLD24-7 PRICE" : "TEST BLOCKED: NO PRICE FOR \(st.symbol)"), at: 0)
                continue
            }
            let sameFeed = isBridgeSym == usesBridgeChart
            let levelsOK = sameFeed && (isBuy ? (sl > 0 && sl <= e - 1.0 && tp >= e + 1.0)
                                              : (sl >= e + 1.0 && tp > 0 && tp <= e - 1.0))
            var useSL = sl
            var useTP = tp
            if !levelsOK {
                useSL = ((isBuy ? e - dist : e + dist) * 100).rounded() / 100
                useTP = ((isBuy ? e + 2 * dist : e - 2 * dist) * 100).rounded() / 100
                mt5ExecutionLogs.insert(MT5ExecutionLog(time: Self.nowString(), side: dir, symbol: st.symbol, lot: st.lot,
                                                        entry: e, sl: useSL, tp: useTP,
                                                        status: String(format: "TEST · fallback SL/TP ($%.2f)", dist)), at: 0)
            }
            _ = await executeMT5Trade(direction: dir, entry: e, sl: useSL, tp: useTP, timeframe: timeframe, isTest: true, volume: st.lot, isSecondLeg: !first, account: a, symbolOverride: st.symbol)
            first = false
        }
    }

    // MARK: - Strategy lock swapping (normal / scalp / bounce run side by side)
    private func currentLock() -> StrategyLock {
        StrategyLock(signal: activeLockedSignal, tf: lockedTimeframe, entry: lockedEntry, sl: lockedSL, tp1: lockedTP1,
                     tp2: lockedTP2, alertTime: lastAlertTimestamp, alertPrice: lastAlertPrice)
    }
    private func loadLock(_ l: StrategyLock) {
        activeLockedSignal = l.signal
        lockedTimeframe = l.tf
        lockedEntry = l.entry
        lockedSL = l.sl
        lockedTP1 = l.tp1
        lockedTP2 = l.tp2
        lastAlertTimestamp = l.alertTime
        lastAlertPrice = l.alertPrice
    }
    // Runs `body` with strategy `s`'s lock / cooldown swapped in (normal = "N" runs directly).
    private func withStrategyLock(_ s: String, _ body: () -> Void) {
        guard s != "N" else { currentStrategy = "N"; body(); return }
        let normal = currentLock()
        loadLock(strategyLocks[s] ?? StrategyLock())
        currentStrategy = s
        body()
        currentStrategy = "N"
        strategyLocks[s] = currentLock()
        loadLock(normal)
    }
    private struct SignalScreen {
        let overallSignal: String; let tradePlanText: String; let liveSetupBias: String
        let liveEntry: Double; let liveSL: Double; let liveTP1: Double; let liveTP2: Double
        let buyVotes: Int; let sellVotes: Int; let activeRulesCount: Int; let requiredVotesCount: Int
        let indicatorVotes: [IndicatorVote]; let activeSignalTimeframe: String; let activeSessionBadge: String
    }
    private func saveScreen() -> SignalScreen {
        SignalScreen(overallSignal: overallSignal, tradePlanText: tradePlanText, liveSetupBias: liveSetupBias,
                     liveEntry: liveEntry, liveSL: liveSL, liveTP1: liveTP1, liveTP2: liveTP2, buyVotes: buyVotes,
                     sellVotes: sellVotes, activeRulesCount: activeRulesCount, requiredVotesCount: requiredVotesCount,
                     indicatorVotes: indicatorVotes, activeSignalTimeframe: activeSignalTimeframe, activeSessionBadge: activeSessionBadge)
    }
    private func restoreScreen(_ x: SignalScreen) {
        overallSignal = x.overallSignal; tradePlanText = x.tradePlanText; liveSetupBias = x.liveSetupBias
        liveEntry = x.liveEntry; liveSL = x.liveSL; liveTP1 = x.liveTP1; liveTP2 = x.liveTP2
        buyVotes = x.buyVotes; sellVotes = x.sellVotes; activeRulesCount = x.activeRulesCount
        requiredVotesCount = x.requiredVotesCount; indicatorVotes = x.indicatorVotes
        activeSignalTimeframe = x.activeSignalTimeframe; activeSessionBadge = x.activeSessionBadge
    }
    // Scalp / bounce run "silently" next to normal: the signal card keeps showing normal unless they fire a signal now.
    private func runSideStrategy(_ s: String, _ body: () -> Void) {
        let screen = saveScreen()
        indicatorVotes = strategyVotes[s] ?? []
        var fired = false
        withStrategyLock(s) {
            let before = lastAlertTimestamp
            body()
            fired = lastAlertTimestamp != before
            strategyVotes[s] = indicatorVotes
        }
        if !fired { restoreScreen(screen) }
    }
    // Scalping layer, only when SCALPING is ON. Spot: 1M entries. GOLD24-7: 5M entries from the bridge's M5 bars
    // (1M bars would need a message every minute, far above ntfy's free 250/day).
    var scalpTFLabel: String { usesBridgeChart ? "5M" : "1M" }
    var scalpBarSeconds: Double { usesBridgeChart ? 300 : 60 }
    func evaluateScalpLayer(livePrice: Double) {
        guard scalpMode, !layersMode else { return }      // LAYERS ON: only layers trade
        if signalBlockReason != nil { return }
        runSideStrategy("S") { evaluateScalpSignals(livePrice: livePrice) }
        if !normalActive && activeLockedSignal.isEmpty && overallSignal.hasPrefix("WAITING") { showSideOnlyScreen() }
    }
    // 3.2.18: Normal has its own explicit switch (default OFF). It runs only when switched ON (or Layers, which uses the
    // Normal signal), and "Run with Normal strategy" OFF pauses it while Scalping and/or Bounce is ON.
    var normalMode: Bool { get { false } set { } }   // 3.2.39: strategy removed; the saved "normal_mode_enabled" switch is ignored
    var normalActive: Bool { layersMode || (normalMode && (runWithNormal || (!scalpMode && !bounceMode))) }
    func setNormalMode(_ on: Bool) {
        defer { scheduleBridgeConfigPush() }
        objectWillChange.send()
        normalMode = on
        lastExecutedTags["N"] = nil
        if !normalActive { pauseNormal() }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let ref = spotPrice > 2000 ? spotPrice : (candles.last?.close ?? 0)
        if ref > 2000 { evaluateMultiTimeframeSignals(livePrice: ref) }
    }
    var layersCountClamped: Int { min(max(layersCount, 1), 10) }
    static func isMicroSymbol(_ sym: String) -> Bool { sym.uppercased().contains("MICRO") }
    // USD P/L per $1 price move for 1.00 lot. Prefer live tick value / tick size (or contract size)
    // from the bridge. Fallback: GOLDmicro 1.00 lot ≈ $1; GOLD / GOLD24-7 / XAUUSD 0.01 lot ≈ $1.
    static func usdPerMovePerLotFallback(_ sym: String) -> Double { isMicroSymbol(sym) ? 1.0 : 100.0 }
    static func usdPerMovePerLot(_ sym: String) -> Double { usdPerMovePerLotFallback(sym) }
    func usdPerMovePerLot(for sym: String) -> Double {
        if let s = brokerSpec(for: sym) {
            if s.tickSize > 0 && s.tickValue > 0 { return s.tickValue / s.tickSize }
            if s.contractSize > 0 { return s.contractSize }
        }
        return Self.usdPerMovePerLotFallback(sym)
    }
    var lotValueHint: String {
        let perLot = usdPerMovePerLot(for: mt5Symbol)
        let now = mt5LotSize * perLot
        let live = brokerSpec(for: mt5Symbol).map { s in (s.tickSize > 0 && s.tickValue > 0) || s.contractSize > 0 } ?? false
        let src = live ? "broker contract" : "fallback"
        if Self.isMicroSymbol(mt5Symbol) {
            return String(format: "≈ $%.2f per $1 move on %@ (1.00 lot ≈ $%.2f, so 0.10 = $%.2f, 0.25 = $%.2f) · %@",
                          now, mt5Symbol, perLot, 0.10 * perLot, 0.25 * perLot, src)
        }
        return String(format: "≈ $%.2f per $1 move on %@ (1.00 lot ≈ $%.2f) · %@", now, mt5Symbol, perLot, src)
    }
    struct LayerLotSettings { let lot: Double; let step: Double; let maxLot: Double; let minLot: Double }
    func layerSettings(micro: Bool) -> LayerLotSettings {
        let minLot = micro ? 0.10 : 0.01
        let r: (Double) -> Double = { ($0 * 100).rounded() / 100 }
        let lot = max(r(micro ? layersLotMicro : layersLotStd), minLot)
        let maxLot = max(r(micro ? layersMaxMicro : layersMaxStd), lot)
        let step = layersLotIncrease ? max(r(micro ? layersStepMicro : layersStepStd), minLot) : 0
        return LayerLotSettings(lot: lot, step: step, maxLot: maxLot, minLot: minLot)
    }
    func layerSettings(for sym: String) -> LayerLotSettings { layerSettings(micro: Self.isMicroSymbol(sym)) }
    func layersPreviewLots(micro: Bool) -> [Double] {
        let ls = layerSettings(micro: micro)
        return Self.layerLots(base: ls.lot, count: layersCountClamped, step: ls.step, maxLot: ls.maxLot)
    }
    // Symbol types used by the accounts that would receive a layered trade now (for the settings editor).
    var layerSymbolTypesInUse: [Bool] {
        let want = Self.streamSymbol.uppercased()
        let syms = targetAccounts.map { accountSettings($0).symbol }.filter { ($0.uppercased() == want) == usesBridgeChart }
        var out: [Bool] = []
        for sym in (syms.isEmpty ? [mt5Symbol] : syms) {
            let m = Self.isMicroSymbol(sym)
            if !out.contains(m) { out.append(m) }
        }
        return out
    }
    // Lot of every layer: base, base + step, base + 2*step ... (capped), same lot for all when Lot increase is OFF.
    static func layerLots(base: Double, count: Int, step: Double, maxLot: Double) -> [Double] {
        (0..<max(count, 1)).map { i in
            let v = step > 0 ? min(base + Double(i) * step, max(maxLot, base)) : base
            return (v * 100).rounded() / 100
        }
    }

    var activeStrategiesText: String {
        if sniperMode { return "Sniper MTF only (H4+H1+M15+M5 · \(sniperStrictV3 ? "V3 ADX≥24" : "V2 ADX≥22"))" }
        if layersMode { return "Layers only (\(layersCountClamped) orders on the Normal signal)" }
        var a: [String] = []
        if normalActive { a.append("Normal") }
        if scalpMode { a.append("Scalping") }
        if bounceMode { a.append("Bounce") }
        return a.isEmpty ? "none" : a.joined(separator: " + ")
    }
    func setLayersMode(_ on: Bool) {
        defer { scheduleBridgeConfigPush() }   // goldTrading / AI setups follow the old modes (3.2.17)
        if on && sniperMode { setSniperMode(false) }
        layersMode = on
        lastExecutedTags["L"] = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let ref = spotPrice > 2000 ? spotPrice : (candles.last?.close ?? 0)
        if ref > 2000 { evaluateMultiTimeframeSignals(livePrice: ref) }
    }
    func setRunWithNormal(_ on: Bool) {
        runWithNormal = on
        if !normalActive { pauseNormal() }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let ref = spotPrice > 2000 ? spotPrice : (candles.last?.close ?? 0)
        if ref > 2000 { evaluateMultiTimeframeSignals(livePrice: ref) }
    }
    // Normal paused: drop its pending signal lock and show the Scalp / Bounce state on the signal card.
    private func pauseNormal() {
        loadLock(StrategyLock())
        lastSignalBarStamp = 0
        strategyVotes["N"] = nil
    }
    private func showSideOnlyScreen() {
        let live = [("B", bounceMode), ("S", scalpMode)].first { $0.1 && !(strategyLocks[$0.0]?.signal ?? "").isEmpty }
        if let s = live?.0, let l = strategyLocks[s] {
            overallSignal = Self.strategyName(s) + " " + l.signal
            tradePlanText = String(format: "[%@ %@] Entry: $%.2f · SL: $%.2f · TP1: $%.2f · TP2: $%.2f",
                                   Self.strategyName(s), l.tf, l.entry, l.sl, l.tp1, l.tp2)
        } else {
            if !normalActive && !scalpMode && !bounceMode {
                overallSignal = "WAITING · no Signals strategy is ON"
                tradePlanText = "Turn Normal, Scalping or Bounce ON on this tab. The Pro tab and the \(eaWatcherName) run on their own."
            } else {
                overallSignal = "WAITING · " + activeStrategiesText + " only"
                tradePlanText = "Normal strategy paused. Waiting for a " + activeStrategiesText + " setup."
            }
        }
        indicatorVotes = []
        buyVotes = 0; sellVotes = 0
    }
    // Rule list for the Signals tab. Display only: placeholders never count as votes or trigger anything.
    // Every rule of Normal (+ Scalp / Bounce when ON) is always listed with its switch; without a live vote
    // (market closed, waiting for data, Normal paused, not evaluated yet) the vote shows CLOSED / PAUSED / WAIT.
    private func ruleDefinitions(_ s: String) -> [(id: String, name: String, tag: String)] {
        let tf = selectedTimeframeLabel
        let st = scalpTFLabel
        switch s {
        case "S":
            return [("s_15", "15M Trend (EMA 50/200)", "15M"), ("s_5", "5M Confirm (EMA 20/50)", "5M"),
                    ("s_ema", "\(st) EMA 9/21", st), ("s_rsi", "\(st) RSI (14) Momentum", st),
                    ("s_macd", "\(st) MACD (12,26,9)", st), ("s_break", "\(st) 3-Bar Breakout", st)]
        case "B":
            return [("b_ext", "\(tf) Stretch from EMA 21", tf), ("b_rsi", "\(tf) RSI Extreme (30 / 70)", tf),
                    ("b_bb", "\(tf) Bollinger Band Touch", tf), ("b_turn", "\(tf) Reversal Candle", tf),
                    ("b_macd", "\(tf) MACD Momentum Turn", tf), ("b_sweep", "\(tf) Liquidity Sweep", tf),
                    ("b_level", "\(tf) Support / Resistance", tf)]
        default:
            return [("h1", "1H Trend (EMA 50/200)", "1H"), ("m15", "30M Confirm (EMA 50/200)", "30M"),
                    ("ema20", "\(tf) EMA 50/200 Trend", tf), ("ema50", "\(tf) Price vs EMA 50", tf),
                    ("ema200", "\(tf) Price vs EMA 200", tf), ("vwap", "Session VWAP (\(tf))", tf),
                    ("rsi", "\(tf) RSI (14) Momentum", tf), ("macd", "\(tf) MACD (12,26,9)", tf),
                    ("adx", "\(tf) ADX (14) Strength", tf), ("breakout", "\(tf) Liquidity Sweep / FVG", tf)]
        }
    }
    private func displayRules(_ s: String, live: [IndicatorVote]?, status: String?) -> [IndicatorVote] {
        let defs = ruleDefinitions(s)
        let byId = Dictionary((live ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return defs.map { d in
            let on = isRuleEnabled(d.id)
            if status == nil, let v = byId[d.id] {
                return IndicatorVote(id: v.id, name: v.name, timeframeTag: v.timeframeTag, value: v.value,
                                     vote: on ? (v.vote == "OFF" ? "WAIT" : v.vote) : "OFF", isEnabled: on)
            }
            return IndicatorVote(id: d.id, name: d.name, timeframeTag: d.tag, value: "--",
                                 vote: on ? (status ?? "WAIT") : "OFF", isEnabled: on)
        }
    }
    var rulesForDisplay: [IndicatorVote] {
        let blocked: String? = signalBlockReason == nil ? nil : (signalBlockReason == "MARKET CLOSED" ? "CLOSED" : (signalBlockReason == "POWER OFF" ? "OFF" : "WAIT"))
        var out = displayRules("N", live: normalActive ? (strategyVotes["N"] ?? indicatorVotes) : nil,
                               status: normalActive ? blocked : "PAUSED")
        if scalpMode && !layersMode { out += displayRules("S", live: strategyVotes["S"], status: blocked) }
        if bounceMode && !layersMode { out += displayRules("B", live: strategyVotes["B"], status: blocked) }
        return out
    }
    // Header "x/10 RULES ON": enabled Normal rules, independent of live votes.
    var normalRulesEnabledCount: Int { ruleDefinitions("N").filter { isRuleEnabled($0.id) }.count }

    // MARK: - Full Multi-Timeframe Analysis + Dynamic Rule Toggles
    // Normal always runs (selected timeframe). SCALPING ON adds the scalping layer, BOUNCE ON adds bounce trades
    // (same selected timeframe); each can open its own trade even if another strategy's trade is open.
    func evaluateMultiTimeframeSignals(livePrice: Double) {
        // Market closed (spot) or no fresh GOLD24-7 data: no signals, no auto trade.
        if applySignalGate() { return }
        if normalActive {
            withStrategyLock("N") { evaluateNormalSignals(livePrice: livePrice) }
            strategyVotes["N"] = indicatorVotes
        } else {
            if !activeLockedSignal.isEmpty || strategyVotes["N"] != nil { pauseNormal() }
            showSideOnlyScreen()
        }
        if bounceMode && !layersMode {
            runSideStrategy("B") { evaluateBounceSignals(livePrice: livePrice) }
        }
        evaluateScalpLayer(livePrice: livePrice)
    }

    // 3.2.21: keeps the Normal "scanning" card (votes, entry / SL / TP, WHY NO TRADE) fresh between candle closes.
    // Before, Normal was evaluated only when a new entry-timeframe bar closed (up to 15-30 min on 15M/30M), so the card
    // looked frozen. This re-runs the same read-only evaluation about every 2 s while the app is open. It NEVER fires
    // an alert, locks a signal or sends an order (evalPreviewOnly returns before that part), and makes no network call.
    private var evalPreviewOnly = false
    private var lastNormalPreviewAt: TimeInterval = 0
    @Published var signalCardUpdated: String = ""
    @MainActor
    func refreshNormalPreview(livePrice: Double) {
        guard normalActive, activeLockedSignal.isEmpty, hasLoadedRealHistory, livePrice > 2000 else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        let nowTs = Date().timeIntervalSince1970
        guard nowTs - lastNormalPreviewAt >= 2.0 else { return }
        lastNormalPreviewAt = nowTs
        if signalBlockReason != nil { return }
        evalPreviewOnly = true
        defer { evalPreviewOnly = false }
        withStrategyLock("N") { evaluateNormalSignals(livePrice: livePrice) }
        strategyVotes["N"] = indicatorVotes
    }

    func evaluateNormalSignals(livePrice: Double) {
        // Never evaluate (or trade) on placeholder candles: wait for real history.
        guard hasLoadedRealHistory else {
            self.overallSignal = "SYNCING MARKET DATA…"
            return
        }
        // 3.2.34: the rules are the pure ClassicRules.normal (moved there verbatim); this applies its result exactly as before.
        let nowDate = Date()
        let lock: ClassicLockView? = activeLockedSignal.isEmpty ? nil :
            ClassicLockView(signal: activeLockedSignal, timeframe: lockedTimeframe, entry: lockedEntry, sl: lockedSL, tp1: lockedTP1, tp2: lockedTP2)
        let flags = NormalRuleFlags(h1: ruleH1Enabled, m15: ruleM15Enabled, ema20: ruleEma20Enabled, ema50: ruleEma50Enabled,
                                    ema200: ruleEma200Enabled, vwap: ruleVwapEnabled, rsi: ruleRsiEnabled, macd: ruleMacdEnabled,
                                    adx: ruleAdxEnabled, breakout: ruleBreakoutEnabled)
        guard let r = ClassicRules.normal(closed: Array(candles.dropLast(1)), livePrice: livePrice, tfLabel: selectedTimeframeLabel,
                                          barSeconds: selectedBarSeconds, now: nowDate, flags: flags, consensusPct: signalConsensusPct,
                                          pullbackOnly: normalPullbackOnly, sessionOnly: normalSessionOnly,
                                          h1TrendBias: h1TrendBias, m30ConfirmBias: m30ConfirmBias, proH4Bias: proH4Bias,
                                          lock: lock, memory: ClassicMemory(lastAlertTimestamp: lastAlertTimestamp, lastAlertPrice: lastAlertPrice,
                                                                            lastBarStamp: lastSignalBarStamp),
                                          previewOnly: evalPreviewOnly) else { return }
        let tfLabel = selectedTimeframeLabel
        self.activeSessionBadge = r.sessionBadge
        self.buyVotes = r.buys
        self.sellVotes = r.sells
        self.activeRulesCount = r.enabledTotal
        self.requiredVotesCount = r.needed
        self.indicatorVotes = r.votes

        if r.locked {
            self.overallSignal = r.signal
            self.activeSignalTimeframe = r.signalTimeframe
            self.liveEntry = r.entry
            self.liveSL = r.sl
            self.liveTP1 = r.tp1
            self.liveTP2 = r.tp2
            self.tradePlanText = r.plan
            return
        }

        self.activeSignalTimeframe = r.signalTimeframe
        self.liveSetupBias = r.setupBias
        self.liveEntry = r.entry
        self.liveSL = r.sl
        self.liveTP1 = r.tp1
        self.liveTP2 = r.tp2

        // 3.2.30: Normal also follows the H4 EMA50/200 trend (same value as the Pro tab; unknown does not block).
        if Date().timeIntervalSince1970 - lastProH4Refresh > 600 {
            lastProH4Refresh = Date().timeIntervalSince1970
            Task { @MainActor in await self.refreshProH4Bias() }
        }

        self.overallSignal = r.signal
        self.tradePlanText = r.plan
        self.signalCardUpdated = Self.nowString()
        if evalPreviewOnly { return }   // 3.2.21: display refresh only, never fires or locks

        // Prevent firing on flat bootstrap candles before real history loads
        guard hasLoadedRealHistory else { return }

        if r.fire {
            let now = nowDate.timeIntervalSince1970
            let coreDirection = r.direction
            self.lastSignalBarStamp = r.barStamp
            self.activeLockedSignal = r.signal
            self.lockedTimeframe = tfLabel
            self.lockedEntry = liveEntry
            self.lockedSL = liveSL
            self.lockedTP1 = liveTP1
            self.lockedTP2 = liveTP2
            self.lastAlertTimestamp = now
            self.lastAlertPrice = r.entryRef

            fireSignalAlert(signal: r.signal, timeframe: tfLabel, direction: coreDirection, price: r.entryRef, plan: r.plan)

            let signalTag = "\(coreDirection)_\(tfLabel)_\(Int(now))"
            autoExecute(direction: coreDirection, tf: tfLabel, entry: lockedEntry, sl: lockedSL, tp1: lockedTP1, tp2: lockedTP2, signalTag: signalTag, maxAge: 12 * 3600)
        }
    }

    func fireSignalAlert(signal: String, timeframe: String, direction: String, price: Double, plan: String) {
        guard masterPowerOn else { return }
        let priceStr = String(format: "%.2f", price)
        let logId = "sig:\(timeframe)|\(direction)|\(priceStr)|\(signal)"
        let log = SignalLog(id: logId, time: Self.nowString(), timeframe: timeframe, signal: signal, price: priceStr, detail: plan,
                            symbol: mt5Symbol, side: direction, source: "Signals")
        appendSignalLog(log)

        let content = UNMutableNotificationContent()
        content.title = "🚨 [\(timeframe)] \(feedShortName) \(signal) @ $\(priceStr)"
        content.body = plan
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)

        startOrUpdateDynamicIsland()
    }

    // MARK: - Trade fill alerts (every opened trade: AI, Pairs, and the app's own auto trades)
    private static let tradeFillIdsKey = "trade_fill_alert_ids"
    private var seenTradeFillIds: [String] = []
    private var didLoadTradeFillIds = false

    // 3.2.19: a message older than 6 h (ntfy replay after a long sleep) is still logged but no longer pops a notification.
    private var notifyStale = false
    static func ntfyMessageIsStale(_ obj: [String: Any]) -> Bool {
        guard let t = (obj["time"] as? NSNumber)?.doubleValue, t > 0 else { return false }
        return Date().timeIntervalSince1970 - t > 6 * 3600
    }

    func ingestTradeFills(fromNtfy text: String) {
        for line in text.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  (obj["event"] as? String) == "message",
                  let msg = obj["message"] as? String,
                  let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any],
                  (m["source"] as? String) == "MT5" else { continue }
            let status = (m["status"] as? String) ?? ""
            let typ = (m["type"] as? String) ?? ""
            let envId = obj["id"] as? String
            notifyStale = Self.ntfyMessageIsStale(obj)
            defer { notifyStale = false }
            // Prefer structured FILL acks (bridge v3.20). Also accept a v3.19 EXECUTED detail string.
            if (typ == "ACK" && status == "FILL") || status == "FILL" {
                handleFillAck(m, envelopeId: envId)
            } else if status == "EXECUTED" {
                handleLegacyExecutedAck(m, envelopeId: envId)
            }
        }
    }

    private func handleFillAck(_ m: [String: Any], envelopeId: String?) {
        var orderId = ((m["orderId"] as? String) ?? (m["orderId"] as? NSNumber)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if orderId == "0" { orderId = "" }
        let symbol = (m["symbol"] as? String) ?? ""
        let action = ((m["action"] as? String) ?? "").uppercased()
        let lot = (m["lot"] as? NSNumber)?.doubleValue ?? (m["lot"] as? Double) ?? 0
        let price = (m["price"] as? NSNumber)?.doubleValue ?? (m["price"] as? Double) ?? 0
        let sl = (m["sl"] as? NSNumber)?.doubleValue ?? (m["sl"] as? Double) ?? 0
        let tp = (m["tp"] as? NSNumber)?.doubleValue ?? (m["tp"] as? Double) ?? 0
        let tag = (m["tag"] as? String) ?? ""
        var kind = (m["kind"] as? String) ?? ""
        if kind.isEmpty { kind = (tag == "A") ? "AI" : "Strategy" }
        let id: String
        if !orderId.isEmpty {
            id = "ord:\(orderId)"
        } else if let envId = envelopeId, !envId.isEmpty {
            id = "ntfy:\(envId)"
        } else {
            id = "fill:\(kind)|\(action)|\(symbol)|\(price)|\(lot)|\(sl)|\(tp)"
        }
        fireTradeFillAlert(id: id, kind: kind, action: action, symbol: symbol, lot: lot, price: price, sl: sl, tp: tp)
    }

    private func handleLegacyExecutedAck(_ m: [String: Any], envelopeId: String?) {
        // v3.19: {"status":"EXECUTED","detail":"BUY 0.01 GOLD @ 3670.50 | SL: 3660.00 | TP: 3685.00"}
        if let oid = (m["orderId"] as? String) ?? (m["orderId"] as? NSNumber)?.stringValue, !oid.isEmpty, oid != "0" {
            handleFillAck(m, envelopeId: envelopeId)
            return
        }
        let detail = (m["detail"] as? String) ?? ""
        var work = detail
        if let range = work.range(of: " layers | ") {
            work = String(work[range.upperBound...])
        }
        // BUY 0.01 GOLD @ 3670.50 | SL: 3660.00 | TP: 3685.00
        let parts = work.replacingOccurrences(of: "|", with: " ").split(whereSeparator: { $0 == " " }).map(String.init)
        guard parts.count >= 4, parts[0] == "BUY" || parts[0] == "SELL",
              let lot = Double(parts[1]) else { return }
        let action = parts[0]
        let symbol = parts[2]
        var price = 0.0, sl = 0.0, tp = 0.0
        if let i = parts.firstIndex(of: "@"), i + 1 < parts.count { price = Double(parts[i + 1]) ?? 0 }
        if let i = parts.firstIndex(of: "SL:"), i + 1 < parts.count { sl = Double(parts[i + 1]) ?? 0 }
        if let i = parts.firstIndex(of: "TP:"), i + 1 < parts.count { tp = Double(parts[i + 1]) ?? 0 }
        let id = "exec:\(detail)"
        fireTradeFillAlert(id: id, kind: "Strategy", action: action, symbol: symbol, lot: lot, price: price, sl: sl, tp: tp)
    }

    /// 3.2.42: the enabled methods (Pro tab, simple, structure, Gold R, EA Watcher, morning setups) and the first thing blocking each.
    func checklistMethods() -> [(title: String, block: String?)] {
        var out: [(title: String, block: String?)] = []
        let res = BacktestResultsStore.shared.results
        func medianBlock(_ m: BTMethod) -> String? {
            let cap = maxSLClamped
            guard cap > 0, let r = res else { return nil }
            let meds = backtestLiveTFs(m).compactMap { r.row(m, tf: $0)?.medianSL }
            guard let med = meds.max(), med > cap + 1e-9 else { return nil }
            return String(format: "Max SL skip: median backtest SL $%.0f > Max SL $%.0f (most signals skipped)", med, cap)
        }
        func add(_ m: BTMethod, _ title: String? = nil, extra: String? = nil) {
            var why: String? = extra
            if why == nil, !isAutoTradeEnabled { why = "Auto Trade OFF (alerts only)" }
            if why == nil, let g = backtestGateBlock(m) { why = "gate red (" + g + ")" }
            if why == nil, let s = medianBlock(m) { why = s }
            // FREEZE-FIX: this runs while a SwiftUI view draws (tradingChecklist). riskAllowsNewTrade() WRITES the @Published riskStatus, which
            // re-drew the view, which called it again, forever (frozen app, then a black screen at every start). Read-only check here.
            if why == nil {
                let openN = openAutoTrades[m.tag]?.count ?? 0, lim = maxOpenPositions(for: m.tag)
                if openN >= lim { why = "cap full (\(openN)/\(lim) open positions)" }
            }
            out.append((title ?? m.title, why))
        }
        if scalpMode { add(.scalp) }
        if smallTrendMode {
            var dubai = Calendar(identifier: .gregorian); dubai.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
            let h = dubai.component(.hour, from: Date())
            add(.smallTrend, extra: (h >= 11 && h < 22) ? nil : "outside session hours (11:00-22:00 Dubai)")
        }
        if breakoutMode { add(.breakout) }
        for p in ProStrategy.allCases where proEnabled(p) { if let m = BTMethod.pro(p) { add(m, "Pro " + m.title) } }
        for n in NewStrategy.allCases where newStrategyOn(n) { let m = BTMethod.of(n); if BTMethod.allCases.contains(m) { add(m) } }
        for x in StructStrategy.allCases where structOn(x) { let m = BTMethod.of(x); if BTMethod.allCases.contains(m) { add(m) } }
        if goldStrategyEnabled { add(.goldRSniper, "Gold R") }
        if aiWatcherEnabled { add(.aiWatcher, eaWatcherName, extra: aiAlertsOnly ? "AI alerts only is ON (no orders)" : nil) }
        for w in WatchSetup.allCases where watchOn(w) {
            add(BTMethod.of(w), extra: MorningTrade.allowTrades(w) ? nil : "Allow trades OFF (watch only)")
        }
        return out
    }

    /// One line per thing that can stop an order. ok = false means "this is blocking trades right now".
    var tradingChecklist: [(ok: Bool, text: String)] {
        var r: [(ok: Bool, text: String)] = []
        r.append((masterPowerOn, masterPowerOn ? "Power ON" : "Power is OFF (Connect tab)"))
        r.append((isMT5Connected, isMT5Connected ? "MT5 connected" : "MT5 not connected (Connect tab)"))
        r.append((isAutoTradeEnabled, isAutoTradeEnabled ? "Auto Trade RUNNING" : "Auto Trade STOPPED: Connect tab, Start Trade, confirm"))
        var on: [String] = []
        if normalMode { on.append("Normal") }
        if scalpMode { on.append("Scalping") }
        if bounceMode { on.append("Bounce") }
        if layersMode { on.append("Layers") }
        if sniperMode { on.append("Sniper") }
        if breakoutMode { on.append("Breakout") }
        if smallTrendMode { on.append("Small Trend") }
        if levelBounceMode { on.append("Level Bounce (EA)") }
        if proAnyEnabled { on.append("Pro") }
        // 3.2.42: every enabled method of every tab, each with what blocks it right now (or "ready").
        let methods = checklistMethods()
        for x in methods where !on.contains(x.title) { on.append(x.title) }
        r.append((!on.isEmpty, on.isEmpty ? "No strategy is ON (they were reset by the update)" : "ON: " + on.joined(separator: ", ")))
        for x in methods { r.append((x.block == nil, x.title + ": " + (x.block ?? "ready"))) }
        if layersMode && (scalpMode || bounceMode) { r.append((false, "Layers is ON: Scalping / Bounce / Normal place NO orders (switch Layers OFF)")) }
        if sniperMode && (normalMode || scalpMode || bounceMode || layersMode) { r.append((false, "Sniper is ON: it blocks Normal / Scalping / Bounce / Layers orders")) }
        r.append((signalConsensusPct <= 80, "Consensus \(signalConsensusPct)% " + (signalConsensusPct <= 80 ? "" : "(too strict: almost never fires, use 65%)")))
        if let blocked = signalBlockText { r.append((false, blocked)) }
        if !activeLockedSignal.isEmpty { r.append((true, "A signal is open and locked: the next one waits for its TP / SL")) }
        if !riskStatus.isEmpty { r.append((false, riskStatus)) }
        if aiWatcherEnabled { r.append((!aiAlertsOnly, aiAlertsOnly ? "\(eaWatcherName) ON but 'AI alerts only' is ON: it will NOT trade" : "\(eaWatcherName) ON and allowed to trade")) }
        return r
    }

    // 3.2.19: one visible line on the Connect tab: what happened to the last order the app or the EA tried.
    @Published var lastOrderAttempt: String = ""
    // 4.7.0 Signal log: a method's signal that did not become an order (sent ones are logged by executeMT5Trade)
    private func logSignalResult(_ r: String, method: String, tf: String, direction: String, entry: Double, sl: Double, tp: Double) {
        let u = r.uppercased()
        guard u.contains("SIGNAL ONLY") || u.contains("NOT ") || u.contains("SKIP") || u.contains("BLOCK") else { return }
        SignalJournal.shared.record(source: "App", method: method, tf: tf, side: direction, entry: entry, sl: sl, tp: tp, status: "BLOCKED", reason: r)
    }
    struct SigCtx { var method: String; var tf: String; var dir: String; var entry: Double; var sl: Double; var tp: Double }
    var sigCtx: SigCtx?

    func noteOrderAttempt(_ text: String) {
        if let c = sigCtx, text.uppercased().contains("NOT") || text.lowercased().contains("alert-only") {
            SignalJournal.shared.record(source: "App", method: c.method, tf: c.tf, side: c.dir, entry: c.entry, sl: c.sl, tp: c.tp, status: "BLOCKED", reason: text)
        }
        let line = Self.nowString() + " · " + text
        if Thread.isMainThread { lastOrderAttempt = line } else { DispatchQueue.main.async { self.lastOrderAttempt = line } }
    }

    /// EA refused an order (bridge v3.32 posts a silent REJECT message with the reason).
    func ingestOrderRejects(fromNtfy text: String) {
        for line in text.split(whereSeparator: { $0.isNewline }) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let msg = obj["message"] as? String,
                  let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any],
                  (m["source"] as? String) == "MT5", (m["status"] as? String) == "REJECT" else { continue }
            guard !Self.ntfyMessageIsStale(obj) else { continue }
            let envId = (obj["id"] as? String) ?? UUID().uuidString
            let key = "reject:\(envId)"
            loadTradeFillIdsIfNeeded()
            guard !seenTradeFillIds.contains(key) else { continue }
            seenTradeFillIds.append(key)
            persistTradeFillIds()
            let why = ((m["detail"] as? String) ?? "no reason given").trimmingCharacters(in: .whitespacesAndNewlines)
            noteOrderAttempt("EA REFUSED the order: \(why)")
            SignalJournal.shared.record(source: "EA", method: (m["tag"] as? String).map { Self.strategyName($0) } ?? ((m["strategy"] as? String) ?? "EA"),
                                    tf: "", side: (m["direction"] as? String) ?? (m["action"] as? String) ?? "", entry: (m["entry"] as? Double) ?? 0,
                                    sl: (m["sl"] as? Double) ?? 0, tp: (m["tp"] as? Double) ?? 0, status: "EA REJECT", reason: why)
            // FIX: the app counts an order as an open position as soon as ntfy accepts it. If the EA refuses it, free that slot,
            // otherwise the strategy stays "at max open positions" for up to 12 h and no further order is ever sent.
            let nowTs = Date().timeIntervalSince1970
            for k in Array(openAutoTrades.keys) {
                let kept = (openAutoTrades[k] ?? []).filter { nowTs - $0.time > 120 }
                openAutoTrades[k] = kept.isEmpty ? nil : kept
            }
            if masterPowerOn && tradeAlertsEnabled {
                let content = UNMutableNotificationContent()
                content.title = "Order rejected by MT5 EA"
                content.body = why
                content.sound = .default
                content.interruptionLevel = .timeSensitive
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
            }
        }
    }

    func fireTradeFillAlert(id: String, kind: String, action: String, symbol: String, lot: Double, price: Double, sl: Double, tp: Double) {
        loadTradeFillIdsIfNeeded()
        guard masterPowerOn else { return }
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !seenTradeFillIds.contains(key) else { return }
        seenTradeFillIds.append(key)
        persistTradeFillIds()

        let pair = symbol.isEmpty ? "TRADE" : symbol
        let side = (action == "BUY" || action == "SELL") ? action : "TRADE"
        let label = (kind.lowercased() == "ai") ? "AI" : "Strategy"
        if !notifyStale { noteOrderAttempt("EA FILLED \(label) \(side) \(pair) \(String(format: "%.2f", lot)) lot @ \(price > 0 ? String(format: "%.2f", price) : "—")") }
        let lotStr = String(format: "%.2f", lot)
        let pxStr = price > 0 ? String(format: "%.2f", price) : "—"
        let slStr = sl > 0 ? String(format: "%.2f", sl) : "—"
        let tpStr = tp > 0 ? String(format: "%.2f", tp) : "—"

        let content = UNMutableNotificationContent()
        content.title = "\(label) \(side) \(pair)"
        content.body = "\(lotStr) lot @ \(pxStr) · SL \(slStr) · TP \(tpStr)"
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let req = UNNotificationRequest(identifier: "fill-\(key)", content: content, trigger: nil)
        if tradeAlertsEnabled && !notifyStale {
            UNUserNotificationCenter.current().add(req)
        }

        let exec = MT5ExecutionLog(id: key, time: Self.nowString(), side: side, symbol: pair, lot: lot,
                                   entry: price, sl: sl, tp: tp,
                                   status: "FILL · \(label)", tag: label, source: "Bridge")
        appendExecutionLog(exec)
    }

    private func loadTradeFillIdsIfNeeded() {
        guard !didLoadTradeFillIds else { return }
        didLoadTradeFillIds = true
        if let arr = UserDefaults.standard.array(forKey: Self.tradeFillIdsKey) as? [String] {
            seenTradeFillIds = arr
        }
    }

    private func persistTradeFillIds() {
        if seenTradeFillIds.count > 200 {
            seenTradeFillIds = Array(seenTradeFillIds.suffix(200))
        }
        UserDefaults.standard.set(seenTradeFillIds, forKey: Self.tradeFillIdsKey)
    }

    private static let signalLogKey = "signal_alert_log_v1"
    private static let executionLogKey = "mt5_execution_log_v1"
    private static let ntfyLogCursorKey = "ntfy_log_since_id"
    private var didLoadPersistedLogs = false

    func loadPersistedLogsIfNeeded() {
        guard !didLoadPersistedLogs else { return }
        didLoadPersistedLogs = true
        loadTradeFillIdsIfNeeded()
        if let data = UserDefaults.standard.data(forKey: Self.signalLogKey),
           let rows = try? JSONDecoder().decode([SignalLog].self, from: data) {
            signalHistory = rows
        }
        if let data = UserDefaults.standard.data(forKey: Self.executionLogKey),
           let rows = try? JSONDecoder().decode([MT5ExecutionLog].self, from: data) {
            mt5ExecutionLogs = rows
        }
    }

    private func persistSignalLogs() {
        if signalHistory.count > 200 { signalHistory = Array(signalHistory.prefix(200)) }
        if let data = try? JSONEncoder().encode(signalHistory) {
            UserDefaults.standard.set(data, forKey: Self.signalLogKey)
        }
    }

    private func persistExecutionLogs() {
        if mt5ExecutionLogs.count > 200 { mt5ExecutionLogs = Array(mt5ExecutionLogs.prefix(200)) }
        if let data = try? JSONEncoder().encode(mt5ExecutionLogs) {
            UserDefaults.standard.set(data, forKey: Self.executionLogKey)
        }
    }

    func appendSignalLog(_ log: SignalLog) {
        loadPersistedLogsIfNeeded()
        if signalHistory.contains(where: { $0.id == log.id }) { return }
        signalHistory.insert(log, at: 0)
        if signalHistory.count > 200 { signalHistory = Array(signalHistory.prefix(200)) }
        persistSignalLogs()
    }

    // 3.2.19: wipe the 24/7 Live Signal Alert Log. A watermark stops older ntfy messages (backfill / poll replay) from
    // putting cleared rows back. Open trades, execution log and settings are not touched.
    private static let signalLogClearedKey = "signal_alert_log_cleared_at"
    @MainActor
    func clearSignalHistory() {
        loadPersistedLogsIfNeeded()
        signalHistory = []
        UserDefaults.standard.removeObject(forKey: Self.signalLogKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.signalLogClearedKey)
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    // 3.2.21: wipe the Connect tab "MT5 AUTO-EXECUTION LOG" (display + stored history on this iPhone only).
    // Does NOT touch orders, open positions, the app's open-trade slots, seen-fill ids (so old fills are not re-added),
    // Auto Trade or any setting. Nothing is sent to MT5 or ntfy.
    @MainActor
    func clearExecutionLog() {
        loadPersistedLogsIfNeeded()
        mt5ExecutionLogs = []
        UserDefaults.standard.removeObject(forKey: Self.executionLogKey)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func appendExecutionLog(_ log: MT5ExecutionLog) {
        loadPersistedLogsIfNeeded()
        if mt5ExecutionLogs.contains(where: { $0.id == log.id }) { return }
        mt5ExecutionLogs.insert(log, at: 0)
        if mt5ExecutionLogs.count > 200 { mt5ExecutionLogs = Array(mt5ExecutionLogs.prefix(200)) }
        persistExecutionLogs()
    }

    func rememberNtfyCursor(fromNtfy text: String) {
        var last = ""
        for line in text.split(whereSeparator: { $0.isNewline }) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = obj["id"] as? String, !id.isEmpty else { continue }
            last = id
        }
        if !last.isEmpty {
            UserDefaults.standard.set(last, forKey: Self.ntfyLogCursorKey)
        }
    }

    func ingestSignalAcks(fromNtfy text: String) {
        for line in text.split(whereSeparator: { $0.isNewline }) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let envId = obj["id"] as? String
            let inner: [String: Any]
            if let msg = obj["message"] as? String,
               let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any] {
                inner = m
            } else if (obj["source"] as? String) == "MT5" {
                inner = obj
            } else {
                continue
            }
            guard (inner["source"] as? String) == "MT5" else { continue }
            let clearedAt = UserDefaults.standard.double(forKey: Self.signalLogClearedKey)
            if clearedAt > 0, let t = (obj["time"] as? NSNumber)?.doubleValue, t <= clearedAt { continue }
            let typ = (inner["type"] as? String) ?? ""
            let status = (inner["status"] as? String) ?? ""
            guard typ == "SIGNAL" || status == "SIGNAL" else { continue }

            let symbol = (inner["symbol"] as? String) ?? ""
            let action = ((inner["action"] as? String) ?? "").uppercased()
            let lot = (inner["lot"] as? NSNumber)?.doubleValue ?? (inner["lot"] as? Double) ?? 0
            let price = (inner["price"] as? NSNumber)?.doubleValue ?? (inner["price"] as? Double) ?? 0
            let sl = (inner["sl"] as? NSNumber)?.doubleValue ?? (inner["sl"] as? Double) ?? 0
            let tp = (inner["tp"] as? NSNumber)?.doubleValue ?? (inner["tp"] as? Double) ?? 0
            let tag = (inner["tag"] as? String) ?? ""
            var kind = (inner["kind"] as? String) ?? ""
            if kind.isEmpty { kind = (tag == "A") ? "AI" : "Strategy" }
            let tf = (inner["tf"] as? String) ?? ""
            let reason = (inner["reason"] as? String) ?? ((inner["detail"] as? String) ?? "")
            let traded = (inner["traded"] as? Bool) ?? true
            let px = price > 0 ? String(format: "%.2f", price) : "—"
            let id: String
            if let envId, !envId.isEmpty { id = "ntfy-sig:\(envId)" }
            else { id = "sig:\(symbol)|\(action)|\(px)|\(tf)|\(reason)" }
            let alertOnly = (inner["alertOnly"] as? Bool) ?? false   // bridge v3.33: AI alerts only, no order by design
            let title = tag == "NW" ? "News orders \(symbol)" : traded ? "\(kind) \(action) \(symbol)" : "\(kind) \(action) \(symbol) (\(alertOnly ? "alert only, no order" : "blocked"))"
            let detail = reason.isEmpty
                ? String(format: "Entry: %.2f · SL: %.2f · TP: %.2f", price, sl, tp)
                : reason
            let log = SignalLog(id: id, time: Self.nowString(), timeframe: tf.isEmpty ? "—" : tf,
                                signal: title, price: px, detail: detail,
                                symbol: symbol, side: action, lot: lot, sl: sl, tp: tp,
                                tag: kind, source: "Bridge")
            let isNew = !signalHistory.contains(where: { $0.id == log.id })
            if tag == "G", isNew {
                levelBounceLastSignal = "\(action) \(tf) @ \(px) · \(traded ? "order sent" : (alertOnly ? "not placed" : "blocked")) · \(Self.nowString())"
            }
            appendSignalLog(log)
            if isNew, masterPowerOn, !Self.ntfyMessageIsStale(obj) {
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = detail
                content.sound = .default
                content.interruptionLevel = .timeSensitive
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            }
        }
    }

    @MainActor
    func backfillNtfyLogs() async {
        loadPersistedLogsIfNeeded()
        let commandURL = normalizedWebhookURL()
        guard !commandURL.isEmpty else { return }
        let since = (UserDefaults.standard.string(forKey: Self.ntfyLogCursorKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cursor = since.isEmpty ? "12h" : since
        var urls = [commandURL]
        let stream = bridgeStreamURL()
        if !stream.isEmpty, stream != commandURL { urls.append(stream) }
        for base in urls {
            guard let pollURL = URL(string: base + "/json?poll=1&since=" + cursor) else { continue }
            var preq = URLRequest(url: pollURL)
            applyNtfyAuth(&preq)
            preq.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            preq.timeoutInterval = 12
            guard let (data, resp) = try? await noCacheSession.data(for: preq),
                  let code = (resp as? HTTPURLResponse)?.statusCode, code == 200,
                  let text = String(data: data, encoding: .utf8) else { continue }
            await applyNtfyPollText(text)
        }
    }


    func triggerManualTestAlert() {
        guard masterPowerOn else { return }
        let dir = liveSetupBias
        let tf = activeSignalTimeframe
        let title = dir == "BUY" ? "BUY SETUP (\(buyVotes)/\(activeRulesCount))" : "SELL SETUP (\(sellVotes)/\(activeRulesCount))"
        let entryVal = liveEntry > 0 ? liveEntry : spotPrice
        let slVal = liveSL > 0 ? liveSL : (dir == "BUY" ? entryVal - 4.5 : entryVal + 4.5)
        let tp1Val = liveTP1 > 0 ? liveTP1 : (dir == "BUY" ? entryVal + 6.75 : entryVal - 6.75)
        let tp2Val = liveTP2 > 0 ? liveTP2 : (dir == "BUY" ? entryVal + 11.25 : entryVal - 11.25)

        let exactLevels = String(
            format: "[%@] Entry: $%.2f · SL: $%.2f · TP1: $%.2f · TP2: $%.2f",
            tf, entryVal, slVal, tp1Val, tp2Val
        )
        fireSignalAlert(signal: title, timeframe: tf, direction: "TEST", price: spotPrice, plan: exactLevels)

        if !isMT5Connected { noteOrderAttempt("Test alert only: MT5 is not connected, no order sent") }
        else if !isAutoTradeEnabled { noteOrderAttempt("Test alert only: Auto Trade is OFF (Connect tab, Start Trade), no order sent") }
        if isMT5Connected && isAutoTradeEnabled {
            let chosenTP = (mt5TpMode == "TP2") ? tp2Val : tp1Val
            Task { @MainActor in
                await self.executeTestOnTargets(direction: dir, entry: entryVal, sl: slVal, tp: chosenTP, timeframe: tf)
            }
        }
    }

    // MARK: - Risk Controls (one open auto-trade at a time)
    var selectedBarSeconds: Double {
        return (Double(selectedTimeframe) ?? 15.0) * 60.0
    }

    // A signal is tradable shortly after its candle closed (up to 300 s or 20% of bar length, whichever is greater).
    func isFreshBar(_ barOpen: TimeInterval, barSeconds: Double) -> Bool {
        GoldMath.isFreshBar(barOpen, barSeconds: barSeconds, now: Date().timeIntervalSince1970)   // 3.2.34: moved verbatim to GoldMath
    }

    func riskAllowsNewTrade(_ strategy: String = "N") -> Bool {
        let openCount = openAutoTrades[strategy]?.count ?? 0
        let limit = maxOpenPositions(for: strategy)
        if openCount >= limit {
            riskStatus = "Waiting: \(Self.strategyName(strategy)) at max open positions (\(openCount)/\(limit))"
            return false
        }
        riskStatus = ""
        return true
    }

    // Approximate outcome tracking from the live price (webhook mode has no position feedback).
    // After TP1 on a split trade, the EA is told to move the TP2 leg's SL to breakeven.
    func trackAutoTradeOutcome(livePrice: Double) {
        for key in Array(openAutoTrades.keys) { trackOneAutoTrade(key, livePrice: livePrice) }
    }

    private func trackOneAutoTrade(_ key: String, livePrice: Double) {
        guard let list = openAutoTrades[key], !list.isEmpty else { return }
        let qBid = usesBridgeChart ? streamBid : bidPrice
        let qAsk = usesBridgeChart ? streamAsk : askPrice
        var remaining: [AutoTradeTrack] = []

        for var t in list {
            let isBuy = t.dir.uppercased().contains("BUY")
            let activeSL = t.beMoved ? t.entry : t.sl
            let hitSL = isBuy ? livePrice <= activeSL : livePrice >= activeSL
            let hitFinal = isBuy ? livePrice >= t.tp2 : livePrice <= t.tp2

            // Breakeven profit measured after the spread: a BUY closes at the bid, a SELL at the ask.
            // (Falls back to the mid price if no bid/ask is known.)
            let closePx = (qBid > 0 && qAsk >= qBid) ? (isBuy ? qBid : qAsk) : livePrice
            let profitAfterSpread = isBuy ? (closePx - t.entry) : (t.entry - closePx)

            if hitSL {
                if key == "F" { recordFastOutcome(t, exit: activeSL, reason: t.beMoved ? "BREAKEVEN" : "SL") }
                continue
            } else if hitFinal || Date().timeIntervalSince1970 - t.time > t.maxAge {
                if key == "F" { recordFastOutcome(t, exit: hitFinal ? t.tp2 : livePrice, reason: hitFinal ? "TP" : "TIME-OUT") }
                continue
            } else if masterPowerOn && beEnabled && !t.beMoved && t.strategy != "H" && t.strategy != "E" && mt5ConnectionMode == "Custom Webhook / EA"
                        && profitAfterSpread >= (t.customBETrigger > 0 ? t.customBETrigger : beTrigger(for: t.strategy)) {
                t.beMoved = true
                let dir = t.dir
                let accts = t.splitAccounts   // accounts that received this trade
                let tag = t.strategy == "F" ? "L" : t.strategy   // Fast Layers = "L", Sniper = "P"
                Task { @MainActor in
                    for a in accts {
                        await self.sendBreakevenToEA(direction: dir, account: a, tag: tag)
                    }
                }
            }
            remaining.append(t)
        }
        openAutoTrades[key] = remaining.isEmpty ? nil : remaining
    }

    // Tells the EA to move SL to the open price for positions of this symbol and side.
    @MainActor
    func sendBreakevenToEA(direction: String, account: String, tag: String = "") async {
        guard masterPowerOn else { return }
        let bridgeSymbol = accountSettings(account).symbol
        let sideLabel = direction.uppercased().contains("BUY") ? "BUY" : "SELL"
        let sym = bridgeSymbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "GOLD" : bridgeSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isMT5Connected, mt5ConnectionMode == "Custom Webhook / EA" else {
            mt5ExecutionLogs.insert(MT5ExecutionLog(time: Self.nowString(), side: sideLabel, symbol: sym, lot: 0, entry: 0, sl: 0, tp: 0, status: "BREAKEVEN: WEBHOOK MODE ONLY"), at: 0)
            return
        }
        let cleanWebhook = normalizedWebhookURL()
        guard !cleanWebhook.isEmpty, let url = URL(string: cleanWebhook) else { return }

        let orderId = UUID().uuidString
        let ts = Int(Date().timeIntervalSince1970)
        var body: [String: Any] = [
            "id": orderId,
            "login": mt5Login,
            "server": mt5Server,
            "action": "BREAKEVEN",
            "side": sideLabel,
            "symbol": sym,
            "accountType": account,
            "ts": ts
        ]
        if !tag.isEmpty { body["tag"] = tag }     // matched against the order comment XAUGoldPro-<tag> by the EA
        let secret = mt5WebhookSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            let canonical = orderId + "|BREAKEVEN|" + sideLabel + "|" + sym + "|" + account + "|" + String(ts)
            let key = SymmetricKey(data: Data(secret.utf8))
            let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: key)
            body["sig"] = mac.map { String(format: "%02x", $0) }.joined()
        }

        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("XAU Gold Pro Breakeven", forHTTPHeaderField: "Title")
        req.setValue("high", forHTTPHeaderField: "Priority")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        var status = "BREAKEVEN FAILED"
        if let (_, resp) = try? await noCacheSession.data(for: req),
           let code = (resp as? HTTPURLResponse)?.statusCode, (200...299).contains(code) {
            status = "BREAKEVEN SENT (SL → entry)"
        }
        mt5ExecutionLogs.insert(MT5ExecutionLog(time: Self.nowString(), side: sideLabel, symbol: sym, lot: 0, entry: 0, sl: 0, tp: 0, status: status), at: 0)
    }

    // Leftover Fast Layers batches (strategy "F", tag L on MT5) are still tracked until they close.
    private func recordFastOutcome(_ t: AutoTradeTrack, exit: Double, reason: String) {
        let isBuy = t.dir.uppercased().contains("BUY")
        let move = isBuy ? exit - t.entry : t.entry - exit
        let pnl = (move - t.spreadAtEntry) * t.usdPerMove
        rollFastStatsIfNeeded()
        objectWillChange.send()
        if abs(move) >= 0.01 {                     // breakeven exits count as neither win nor loss
            if pnl > 0 { fastStatsWins += 1 } else { fastStatsLosses += 1 }
        }
        fastStatsPnL += pnl
    }

    static func dubaiDayKey(_ date: Date = Date()) -> String {
        FastFmt.f("yyyy-MM-dd").string(from: date)
    }
    private func rollFastStatsIfNeeded() {
        let today = Self.dubaiDayKey()
        guard fastStatsDay != today else { return }
        objectWillChange.send()
        fastStatsDay = today
        fastStatsTrades = 0
        fastStatsWins = 0
        fastStatsLosses = 0
        fastStatsPnL = 0
    }

    // MARK: - MTF SNIPER PULLBACK (H4 + H1 + M15 + M5)
    func sniperLot(micro: Bool) -> Double {
        let unit = micro ? 0.10 : 0.01
        let raw = micro ? sniperLotMicro : sniperLotStd
        let steps = (min(max(raw, unit), 10.0) / unit).rounded()
        return max(unit, ((steps * unit) * 100).rounded() / 100)
    }
    func sniperLot(for sym: String) -> Double { sniperLot(micro: Self.isMicroSymbol(sym)) }
    func setSniperLot(micro: Bool, _ v: Double) {
        objectWillChange.send()
        let unit = micro ? 0.10 : 0.01
        let c = ((min(max(v, unit), 10.0) / unit).rounded() * unit * 100).rounded() / 100
        if micro { sniperLotMicro = c } else { sniperLotStd = c }
    }
    func setSniperMode(_ on: Bool) {
        defer { scheduleBridgeConfigPush() }   // goldTrading / AI setups follow the old modes (3.2.17)
        objectWillChange.send()
        if on && layersMode {
            layersMode = false
            lastExecutedTags["L"] = nil
        }
        sniperMode = on
        lastExecutedTags["P"] = nil
        lastSniperBarStamp = 0
        sniperLastSignal = ""
        sniperStatus = on ? "SYNCING H4 + H1 + M15 + M5…" : ""
        if !on {
            sniperM5Candles = []
            sniperM15Candles = []
            sniperH1Candles = []
            sniperH4Candles = []
            hasLoadedSniperHistory = false
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard on else { return }
        Task { @MainActor in
            if self.usesBridgeChart {
                self.sniperStatus = "GOLD24-7 bridge has H1/M15/M5 only (switch symbol to GOLDmicro for H4+H1+M15+M5 Sniper)"
            } else {
                await self.loadSniperHistory()
            }
        }
    }

    private static func resampleBars(_ h1: [GoldCandle], hours: Int) -> [GoldCandle] {
        let bucket = Double(hours * 3600)
        var grouped: [TimeInterval: GoldCandle] = [:]
        for b in h1 {
            let start = floor(b.time.timeIntervalSince1970 / bucket) * bucket
            if var cur = grouped[start] {
                cur.high = max(cur.high, b.high)
                cur.low = min(cur.low, b.low)
                cur.close = b.close
                cur.volume += b.volume
                grouped[start] = cur
            } else {
                grouped[start] = GoldCandle(time: Date(timeIntervalSince1970: start),
                                            open: b.open, high: b.high, low: b.low, close: b.close, volume: b.volume)
            }
        }
        return grouped.values.sorted { $0.time < $1.time }
    }

    @MainActor
    func loadSniperHistory() async {
        lastSniperHistoryAttempt = Date().timeIntervalSince1970
        if usesBridgeChart { return }

        async let m5Task  = fetchYahooCandles(interval: "5m", range: "5d")
        async let m15Task = fetchYahooCandles(interval: "15m", range: "1mo")
        async let h1Task  = fetchYahooCandles(interval: "60m", range: "3mo")
        let (raw5, raw15, raw60) = await (m5Task, m15Task, h1Task)

        let closed15 = Self.closedYahooBars(raw15, barSeconds: 900)
        let closed60 = Self.closedYahooBars(raw60, barSeconds: 3600)
        let builtH4  = Self.resampleBars(closed60, hours: 4)

        guard raw5.count >= SniperRules.minM5Bars + 2,
              closed15.count >= SniperRules.minM15Bars,
              closed60.count >= SniperRules.minH1Bars,
              builtH4.count >= SniperRules.minH4Bars,
              let lastRaw5 = raw5.last else {
            if !hasLoadedSniperHistory { sniperStatus = "SYNCING H4 + H1 + M15 + M5…" }
            return
        }

        let basis = spotPrice > 2000 ? (spotPrice - lastRaw5.close) : spotSpread
        sniperM15Candles = closed15.suffix(220).map {
            GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
        }
        sniperH1Candles = closed60.suffix(280).map {
            GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
        }
        sniperH4Candles = builtH4.suffix(220).map {
            GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
        }

        if hasLoadedSniperHistory,
           let merged5 = Self.mergeDelayedHistory(raw: raw5, current: sniperM5Candles, liveSince: liveSinceSniper,
                                                  barSeconds: 300, fallbackBasis: basis, keep: 300) {
            sniperM5Candles = merged5
        } else {
            liveSinceSniper = 0
            sniperM5Candles = Array(raw5.suffix(240)).map {
                GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
            }
            lastSniperBarStamp = max(lastSniperBarStamp, sniperM5Candles.dropLast().last?.time.timeIntervalSince1970 ?? 0)
        }

        hasLoadedSniperHistory = true
        let preview = SniperRules.evaluate(m5: Array(sniperM5Candles.dropLast()),
                                           m15: sniperM15Candles, h1: sniperH1Candles, h4: sniperH4Candles,
                                           strictV3: sniperStrictV3, sessionOnly: sniperSessionOnly)
        sniperBiasSummary = preview.biasText
        if preview.signal != nil {
            let live = spotPrice > 2000 ? spotPrice : (sniperM5Candles.last?.close ?? 0)
            if live > 2000 { evaluateSniper(livePrice: live) }
        } else {
            sniperStatus = preview.status
        }
    }

    private func appendOrUpdateSniperCandle(price: Double) -> Bool {
        guard let lastBar = sniperM5Candles.last else { return false }
        let barDuration = 300.0
        let now = Date().timeIntervalSince1970
        let barStart = floor(now / barDuration) * barDuration
        if barStart > lastBar.time.timeIntervalSince1970 + max(barDuration * 4, 1200) - 1 && now - lastSniperGapReload > 300 {
            lastSniperGapReload = now
            hasLoadedSniperHistory = false
            lastSniperHistoryAttempt = 0
            sniperStatus = "SYNCING H4 + H1 + M15 + M5…"
            return false
        }
        if barStart >= lastBar.time.timeIntervalSince1970 + barDuration - 1 {
            sniperM5Candles.append(GoldCandle(time: Date(timeIntervalSince1970: barStart), open: price, high: price, low: price, close: price, volume: 1.0))
            if liveSinceSniper == 0 { liveSinceSniper = now - barStart < 5 ? barStart : barStart + barDuration }
            if sniperM5Candles.count > 300 { sniperM5Candles.removeFirst(sniperM5Candles.count - 300) }
            return true
        }
        let idx = sniperM5Candles.count - 1
        sniperM5Candles[idx].close = price
        sniperM5Candles[idx].volume += 1.0
        if price > sniperM5Candles[idx].high { sniperM5Candles[idx].high = price }
        if price < sniperM5Candles[idx].low { sniperM5Candles[idx].low = price }
        return false
    }

    func evaluateSniper(livePrice: Double) {
        guard sniperMode else { return }
        if let reason = signalBlockReason { sniperStatus = reason; return }
        guard hasLoadedSniperHistory, sniperM5Candles.count >= SniperRules.minM5Bars + 2 else {
            sniperStatus = "SYNCING H4 + H1 + M15 + M5…"
            return
        }
        let closedM5 = Array(sniperM5Candles.dropLast(1))
        guard let lastBar = closedM5.last else { return }
        let barStamp = lastBar.time.timeIntervalSince1970
        guard barStamp > lastSniperBarStamp else { return }
        lastSniperBarStamp = barStamp

        let res = SniperRules.evaluate(m5: closedM5, m15: sniperM15Candles, h1: sniperH1Candles, h4: sniperH4Candles,
                                       strictV3: sniperStrictV3, sessionOnly: sniperSessionOnly)
        sniperBiasSummary = res.biasText
        guard let sig = res.signal else {
            sniperStatus = res.status
            return
        }
        guard isFreshBar(barStamp, barSeconds: 300) else {
            sniperStatus = "SNIPER \(sig.direction) · skipped (M5 close too old)"
            return
        }

        let entry = livePrice > 2000 ? livePrice : lastBar.close
        let isBuy = sig.direction == "BUY"
        let sl = ((isBuy ? entry - sig.slDistance : entry + sig.slDistance) * 100).rounded() / 100
        let tp = ((isBuy ? entry + sig.tpDistance : entry - sig.tpDistance) * 100).rounded() / 100
        let ver = sniperStrictV3 ? "V3" : "V2"
        let plan = String(format: "[SNIPER %@] %@ Entry: $%.2f · SL: $%.2f · TP: $%.2f · BE: +$%.2f · ADX %.1f",
                          ver, sig.direction, entry, sl, tp, sig.beDistance, sig.m15ADX)
        sniperLastSignal = Self.nowString() + " " + plan
        sniperStatus = res.status

        fireSignalAlert(signal: "SNIPER \(ver) \(sig.direction)", timeframe: "M5/M15", direction: sig.direction, price: entry, plan: plan)
        sniperExecute(direction: sig.direction, entry: entry, sl: sl, tp: tp, beTriggerUSD: sig.beDistance,
                      signalTag: "P_\(sig.direction)_\(Int(barStamp))")
    }

    private func sniperExecute(direction: String, entry: Double, sl: Double, tp: Double, beTriggerUSD: Double, signalTag: String) {
        sigCtx = SigCtx(method: "LEVEL SCALPER (app sniper)", tf: "5M", dir: direction, entry: entry, sl: sl, tp: tp)
        defer { sigCtx = nil }
        guard masterPowerOn && isMT5Connected && isAutoTradeEnabled else {
            sniperStatus += " · not sent (Auto Trade OFF)"
            noteOrderAttempt("SNIPER \(direction) NOT sent: Power / MT5 / Auto Trade OFF")
            return
        }
        guard lastExecutedTags["P"] != signalTag else { return }   // same signal already sent
        guard riskAllowsNewTrade("P") else { noteOrderAttempt("SNIPER \(direction) NOT sent: \(riskStatus)"); return }
        if let blocked = signalBlockReason { noteOrderAttempt("SNIPER \(direction) NOT sent: \(blocked)"); return }
        if let gate = backtestGateBlock(.sniper) { sniperStatus += " · not sent (\(gate))"; noteOrderAttempt("SNIPER \(direction) NOT sent: \(gate)"); return }
        if let c = conflictBlock(.sniper, tfLabel: "5M", direction: direction) { sniperStatus += " · not sent (\(c))"; noteOrderAttempt("SNIPER \(direction) NOT sent: \(c)"); return }
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        let plans = targetAccounts.compactMap { a -> (acct: String, lot: Double, symbol: String)? in
            let st = accountSettings(a)
            guard (st.symbol.uppercased() == want) == bridgeFeed else { return nil }
            return (acct: a, lot: self.sniperLot(for: st.symbol), symbol: st.symbol)
        }
        guard !plans.isEmpty else { noteOrderAttempt("SNIPER \(direction) NOT sent: no account matches this price feed (GOLD24-7 vs spot), check the symbol on the Connect tab"); return }
        Task { @MainActor in
            await self.waitForOrderSlot()
            guard self.sniperMode, self.riskAllowsNewTrade("P") else { return }
            var sentAccounts: [String] = []
            var first = true
            for plan in plans {
                let ok = await self.executeMT5Trade(direction: direction, entry: entry, sl: sl, tp: tp, timeframe: "M5",
                                                    volume: plan.lot, isSecondLeg: !first, account: plan.acct,
                                                    symbolOverride: plan.symbol, strategyTag: "P", layers: 1)
                first = false
                if ok { sentAccounts.append(plan.acct) }
            }
            guard !sentAccounts.isEmpty else {
                self.sniperStatus = "SNIPER \(direction) · order not sent (see MT5 log)"
                return
            }
            self.lastExecutedTags["P"] = signalTag
            self.openAutoTrades["P", default: []].append(AutoTradeTrack(
                dir: direction, entry: entry, sl: sl, tp1: tp, tp2: tp, split: false, splitAccounts: sentAccounts,
                time: Date().timeIntervalSince1970, maxAge: 12 * 3600, strategy: "P", layers: 1,
                customBETrigger: beTriggerUSD))
            self.sniperStatus = "SNIPER \(direction) SENT (" + sentAccounts.joined(separator: " + ") + ")"
        }
    }


    // MARK: - PRO STRATEGIES (3.2.16): ICT Silver Bullet / Unicorn, Turtle Soup, AMD, Wyckoff, QM, SMC
    // Each has its own toggle (default OFF) and runs on its own: it does NOT need Normal / Scalp / Bounce / Sniper / the AI
    // watcher to be ON. Toggle ON = real detection on closed M5 / M15 gold candles + alert + log. It only opens an order
    // when Power, MT5 connection and Auto Trade are also ON (tag "X", own max positions, own breakeven).
    // With the AI watcher ON, the same toggle also lets Gemini pick that setup (aiSetupsPayload).
    @Published var proStatus: [String: String] = [:]
    @Published var proLog: [ProSignalRecord] = []
    @Published var newStrategyStatus: [String: String] = [:]   // 3.2.34: six new strategies, status line per card
    private var nsBars: [Int: [GoldCandle]] = [:]
    private var nsRequestDay = 0
    private var nsReqTries: [Int: (TimeInterval, Int)] = [:]
    private var nsLeaseMask = 0
    private var nsLeaseAt: TimeInterval = 0
    private var nsLeaseTry: TimeInterval = 0
    private var nsPollBusy = false
    private var nsRequestsToday = 0
    /// Watching -> confirmed memory per strategy (pending trigger + the one active setup), persisted so a restart can not re-issue it.
    private lazy var nsMem: [NewStrategy: ConfirmMemory] = {
        var out: [NewStrategy: ConfirmMemory] = [:]
        if let d = UserDefaults.standard.data(forKey: "ns_confirm_mem_v2"),
           let m = try? JSONDecoder().decode([String: ConfirmMemory].self, from: d) {
            for (k, v) in m { if let s = NewStrategy(rawValue: k) { out[s] = v } }
        }
        return out
    }()
    private func nsSaveMem() {
        var m: [String: ConfirmMemory] = [:]
        for (k, v) in nsMem { m[k.rawValue] = v }
        if let d = try? JSONEncoder().encode(m) { UserDefaults.standard.set(d, forKey: "ns_confirm_mem_v2") }
    }
    @Published var proDataStatus: String = "Turn a strategy ON to start reading candles"
    @Published var hasLoadedProHistory: Bool = false
    private var proM5: [GoldCandle] = []
    private var lastProHistoryAttempt: TimeInterval = 0
    private var lastProGapReload: TimeInterval = 0
    private var liveSinceProM5: TimeInterval = 0
    private var lastProBarStamp: TimeInterval = 0
    private var proFiredKeys: Set<String> = []
    private let proKeepBars = 1500
    /// 3.2.30: H4 EMA50/200 trend for the Pro strategies (+1 up, -1 down, 0 not known yet). Setups against it are skipped.
    /// XM backtest with the filter: Silver Bullet PF 0.96/1.01 -> 1.54/1.17, Unicorn 1.16/1.08 -> 1.42/1.22, SMC test PF 0.96 -> 1.08, QM test 0.93 -> 1.76.
    @Published var proH4Bias: Int = 0
    private var lastProH4Refresh: TimeInterval = 0

    @MainActor
    func refreshProH4Bias() async {
        lastProH4Refresh = Date().timeIntervalSince1970
        let raw60 = await fetchYahooCandles(interval: "60m", range: "3mo")
        let h4 = Self.resampleBars(Self.closedYahooBars(raw60, barSeconds: 3600), hours: 4)
        guard h4.count >= 120 else { return }
        let closes = h4.map { $0.close }
        let e50 = SmallTrend.emaSeries(closes, period: 50)
        let e200 = SmallTrend.emaSeries(closes, period: 200)
        guard let a = e50.last, let b = e200.last else { return }
        proH4Bias = a > b ? 1 : (a < b ? -1 : 0)
    }
    private let proMinRisk = 2.0     // $ - a structural stop tighter than this is widened to it
    private let proMaxRisk = 30.0    // $ - a structural stop wider than this is skipped (3.2.30: was 15, too tight for 2026 gold volatility)

    func proPoll() async {
        guard masterPowerOn, proFeedNeeded else { return }
        if Date().timeIntervalSince1970 - lastProH4Refresh > 600 { await refreshProH4Bias() }
        if usesBridgeChart {
            let live = streamBid > 2000 ? streamBid : 0
            evaluateProStrategies(livePrice: live)
            return
        }
        let t = Date().timeIntervalSince1970
        if (!hasLoadedProHistory && t - lastProHistoryAttempt > 15) || t - lastProHistoryAttempt > 300 {
            await loadProHistory()
        }
    }

    @MainActor
    func loadProHistory() async {
        lastProHistoryAttempt = Date().timeIntervalSince1970
        if usesBridgeChart { return }
        let raw5 = await fetchYahooCandles(interval: "5m", range: "5d")
        guard raw5.count >= 150, let lastRaw5 = raw5.last else {
            if !hasLoadedProHistory { proDataStatus = "SYNCING M5 history…" }
            return
        }
        let basis = spotPrice > 2000 ? (spotPrice - lastRaw5.close) : spotSpread
        if hasLoadedProHistory,
           let merged = Self.mergeDelayedHistory(raw: raw5, current: proM5, liveSince: liveSinceProM5,
                                                 barSeconds: 300, fallbackBasis: basis, keep: proKeepBars) {
            proM5 = merged
        } else {
            liveSinceProM5 = 0
            proM5 = Array(raw5.suffix(proKeepBars)).map {
                GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
            }
            // history that already exists is never traded: only candles that close from now on can signal
            lastProBarStamp = max(lastProBarStamp, proM5.dropLast().last?.time.timeIntervalSince1970 ?? 0)
        }
        hasLoadedProHistory = true
        proDataStatus = "M5 data ready · \(proM5.count) candles"
    }

    private func appendOrUpdateProCandle(price: Double) -> Bool {
        guard let lastBar = proM5.last else { return false }
        let barDuration = 300.0
        let now = Date().timeIntervalSince1970
        let barStart = floor(now / barDuration) * barDuration
        if barStart > lastBar.time.timeIntervalSince1970 + max(barDuration * 4, 1200) - 1 && now - lastProGapReload > 300 {
            lastProGapReload = now
            hasLoadedProHistory = false
            lastProHistoryAttempt = 0
            proDataStatus = "SYNCING M5 history…"
            return false
        }
        if barStart >= lastBar.time.timeIntervalSince1970 + barDuration - 1 {
            proM5.append(GoldCandle(time: Date(timeIntervalSince1970: barStart), open: price, high: price, low: price, close: price, volume: 1.0))
            if liveSinceProM5 == 0 { liveSinceProM5 = now - barStart < 5 ? barStart : barStart + barDuration }
            if proM5.count > proKeepBars { proM5.removeFirst(proM5.count - proKeepBars) }
            return true
        }
        let idx = proM5.count - 1
        proM5[idx].close = price
        proM5[idx].volume += 1.0
        if price > proM5[idx].high { proM5[idx].high = price }
        if price < proM5[idx].low { proM5[idx].low = price }
        return false
    }

    func evaluateProStrategies(livePrice: Double) {
        guard masterPowerOn, proFeedNeeded else { return }
        if let reason = signalBlockReason { proDataStatus = reason; return }
        let closed: [GoldCandle]
        if usesBridgeChart {
            guard !bridgeGapTFs.contains(5) else { proDataStatus = "SYNCING GOLD24-7 M5…"; return }
            closed = bridgeSeries[5] ?? []
        } else {
            guard hasLoadedProHistory else { proDataStatus = "SYNCING M5 history…"; return }
            closed = Array(proM5.dropLast(1))
        }
        guard closed.count >= 130, let lastBar = closed.last else { proDataStatus = "SYNCING M5 history…"; return }
        if breakoutMode { evaluateBreakout(m5Closed: closed, barStamp: lastBar.time.timeIntervalSince1970, livePrice: livePrice) }
        if smallTrendMode { evaluateSmallTrend(m5Closed: closed, barStamp: lastBar.time.timeIntervalSince1970, livePrice: livePrice) }
        if levelBounceMode { refreshLevelBounceLevels(m5Closed: closed, livePrice: livePrice) }
        guard proAnyEnabled else { return }
        let barStamp = lastBar.time.timeIntervalSince1970
        guard barStamp > lastProBarStamp else { return }
        lastProBarStamp = barStamp
        proDataStatus = "M5 data ready · \(closed.count) candles · last closed \(Self.nowString())"

        let market = ProMarket(m5: closed,
                               m15: ProDetectors.resample(closed, minutes: 15),
                               h1: ProDetectors.resample(closed, minutes: 60))
        let m15JustClosed = (barStamp + 300).truncatingRemainder(dividingBy: 900) < 1
        for p in ProStrategy.allCases where proEnabled(p) {
            if p.needsM15Close && !m15JustClosed { continue }
            guard let sig = ProDetectors.evaluate(p, market) else {
                proStatus[p.rawValue] = "No setup · checked \(Self.nowString())"
                continue
            }
            guard !proFiredKeys.contains(sig.key) else { continue }
            guard isFreshBar(barStamp, barSeconds: 300) else {
                proStatus[p.rawValue] = "\(sig.direction) setup seen, candle closed too long ago (skipped)"
                continue
            }
            if proH4Bias != 0 && (proH4Bias > 0) != (sig.direction == "BUY") {
                proStatus[p.rawValue] = "\(sig.direction) setup skipped: H4 trend is against it · \(Self.nowString())"
                continue
            }
            proFiredKeys.insert(sig.key)
            if proFiredKeys.count > 300 { proFiredKeys.removeAll() }

            let isBuy = sig.direction == "BUY"
            let entry = livePrice > 2000 ? livePrice : sig.refPrice
            guard isBuy ? sig.stop < entry : sig.stop > entry else {
                proStatus[p.rawValue] = "\(sig.direction) setup skipped (price already beyond the stop)"
                continue
            }
            var risk = abs(entry - sig.stop)
            if risk > proMaxRisk {
                proStatus[p.rawValue] = String(format: "%@ setup skipped (stop $%.1f is wider than $%.0f)", sig.direction, risk, proMaxRisk)
                continue
            }
            if risk < proMinRisk { risk = proMinRisk }
            let sl = ((isBuy ? entry - risk : entry + risk) * 100).rounded() / 100
            let tp = ((isBuy ? entry + risk * proRR : entry - risk * proRR) * 100).rounded() / 100
            let plan = String(format: "[%@ %@] %@ Entry: $%.2f · SL: $%.2f · TP: $%.2f (%.1fR) · %@",
                              p.logName, p.timeframe, sig.direction, entry, sl, tp, proRR, sig.reason)
            var rec = ProSignalRecord(time: Self.nowString(), strategy: p, direction: sig.direction, entry: entry, stop: sl,
                                      target: tp, reason: sig.reason, outcome: "SIGNAL ONLY")
            fireSignalAlert(signal: "\(p.logName) \(sig.direction)", timeframe: p.timeframe, direction: sig.direction, price: entry, plan: plan)
            let outcome = proExecute(p, direction: sig.direction, entry: entry, sl: sl, tp: tp, risk: risk,
                                     signalTag: "X_\(sig.key)", recordId: rec.id)
            rec.outcome = outcome
            proLog.insert(rec, at: 0)
            if proLog.count > 30 { proLog.removeLast(proLog.count - 30) }
            proStatus[p.rawValue] = "\(sig.direction) · \(outcome) · \(Self.nowString())"
        }
    }

    // MARK: Breakout (tag H) evaluation + order
    private func evaluateBreakout(m5Closed closed: [GoldCandle], barStamp: TimeInterval, livePrice: Double) {
        guard breakoutMode, barStamp > lastBreakoutM5Stamp else { return }
        lastBreakoutM5Stamp = barStamp
        let tf = breakoutTF
        let sec = Double(tf) * 60
        // Only the M5 candle that completes a bar of the chosen timeframe can produce a signal.
        guard (barStamp + 300).truncatingRemainder(dividingBy: sec) < 1 else { return }
        let bars = tf == 5 ? closed : ProDetectors.resample(closed, minutes: tf)
        guard bars.count >= BreakoutDonchian.minBarsForLive, let lastBar = bars.last else {
            breakoutStatus = "SYNCING \(tf)M history… \(bars.count)/\(BreakoutDonchian.minBarsForLive) candles"
            return
        }
        guard abs(lastBar.time.timeIntervalSince1970 + sec - (barStamp + 300)) < 1 else { return }   // bucket not complete or has a gap
        if let reason = signalBlockReason { breakoutStatus = reason; return }
        guard let sig = BreakoutDonchian.signal(bars: bars, timeframeMinutes: tf, isGoldPause: { Self.goldMarketScheduledClosed($0) }) else {
            breakoutStatus = "No breakout · \(tf)M closed, checked \(Self.nowString())"
            return
        }
        let key = "H_\(tf)_\(Int(sig.barOpen.timeIntervalSince1970))"
        guard !breakoutFiredKeys.contains(key) else { return }
        guard isFreshBar(sig.barOpen.timeIntervalSince1970, barSeconds: sec) else {
            breakoutStatus = "\(sig.buy ? "BUY" : "SELL") breakout seen, candle closed too long ago (skipped)"
            return
        }
        // 3.2.30 trend filter (always on): a breakout against the 1H or 30M EMA50/200 bias is skipped.
        // Walk-forward on XM data (30M, 3 ATR stop, 2R): OOS profit factor 1.13 -> 1.41, in-sample 1.08 -> 1.12.
        // Neutral or still-syncing bias does not block.
        let boH1 = h1TrendBias == "BULLISH" ? 1 : (h1TrendBias == "BEARISH" ? -1 : 0)
        let boM30 = m30ConfirmBias == "BULLISH" ? 1 : (m30ConfirmBias == "BEARISH" ? -1 : 0)
        if SmallTrend.trendBlocks(side: sig.side, h1: boH1, m30: boM30, filterOn: true) {
            breakoutStatus = "\(sig.buy ? "BUY" : "SELL") breakout skipped: 1H / 30M trend is against it · \(Self.nowString())"
            return
        }
        breakoutFiredKeys.insert(key)
        if breakoutFiredKeys.count > 200 { breakoutFiredKeys.removeAll() }

        let dir = sig.buy ? "BUY" : "SELL"
        let entry = livePrice > 2000 ? livePrice : sig.close
        let cap = breakoutMaxStop > 0 ? breakoutMaxStop : BreakoutDonchian.riskCap(timeframeMinutes: tf)
        let risk = max(sig.riskDistance, proMinRisk)
        let rr = BreakoutDonchian.rewardToRisk
        let sl = ((sig.buy ? entry - risk : entry + risk) * 100).rounded() / 100
        let tp = ((sig.buy ? entry + risk * rr : entry - risk * rr) * 100).rounded() / 100
        let chan = sig.buy ? String(format: "close above the 20-bar high %.2f", sig.channelHigh) : String(format: "close below the 20-bar low %.2f", sig.channelLow)
        var plan = String(format: "[BREAKOUT H %dM] %@ Entry: $%.2f · SL: $%.2f (3 ATR = $%.1f) · TP: $%.2f (2R) · Donchian 20: %@",
                          tf, dir, entry, sl, risk, tp, chan)
        let outcome: String
        if risk > cap {
            outcome = String(format: "ORDER SKIPPED (stop $%.1f is wider than the $%.0f cap for %dM)", risk, cap, tf)
        } else {
            outcome = breakoutExecute(direction: dir, entry: entry, sl: sl, tp: tp, risk: risk, tf: tf, signalTag: key)
        }
        plan += " · " + outcome
        fireSignalAlert(signal: "BREAKOUT [H] \(dir)", timeframe: "\(tf)M", direction: dir, price: entry, plan: plan)
        breakoutStatus = "\(dir) · \(outcome) · \(Self.nowString())"
    }

    /// Returns what happened right now. Order only when Power + MT5 + Auto Trade + the one-position limit all allow it.
    private func breakoutExecute(direction: String, entry: Double, sl: Double, tp: Double, risk: Double, tf: Int, signalTag: String) -> String {
        let r = breakoutExecuteCore(direction: direction, entry: entry, sl: sl, tp: tp, risk: risk, tf: tf, signalTag: signalTag)
        logSignalResult(r, method: "BREAKOUT", tf: BTConfig.tfLabel(tf), direction: direction, entry: entry, sl: sl, tp: tp)
        return r
    }
    private func breakoutExecuteCore(direction: String, entry: Double, sl: Double, tp: Double, risk: Double, tf: Int, signalTag: String) -> String {
        guard isAutoTradeEnabled else { return "SIGNAL ONLY (Auto Trade OFF)" }
        guard isMT5Connected else { return "SIGNAL ONLY (MT5 not connected)" }
        guard lastExecutedTags["H"] != signalTag else { return "already sent" }
        guard riskAllowsNewTrade("H") else { return "SIGNAL ONLY (\(riskStatus))" }
        if let gate = backtestGateBlock(.breakout) { return "SIGNAL ONLY (\(gate))" }
        if let skip = maxSLSkip(entry: entry, sl: sl, tp: tp, method: .breakout) { return skip }   // 3.2.41 Max SL / 3.2.42 Small SL
        if let c = conflictBlock(.breakout, tfLabel: "\(tf)M", direction: direction) { return "SIGNAL ONLY (\(c))" }
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        let plans = targetAccounts.compactMap { a -> (acct: String, lot: Double, symbol: String)? in
            let st = accountSettings(a)
            guard (st.symbol.uppercased() == want) == bridgeFeed else { return nil }
            return (acct: a, lot: st.lot, symbol: st.symbol)
        }
        guard !plans.isEmpty else { return "SIGNAL ONLY (no matching account)" }
        Task { @MainActor in
            await self.waitForOrderSlot()
            guard self.breakoutMode, self.riskAllowsNewTrade("H") else { return }
            var sentAccounts: [String] = []
            var first = true
            for plan in plans {
                let ok = await self.executeMT5Trade(direction: direction, entry: entry, sl: sl, tp: tp, timeframe: "\(tf)M",
                                                    volume: plan.lot, isSecondLeg: !first, account: plan.acct,
                                                    symbolOverride: plan.symbol, strategyTag: "H", layers: 1)
                first = false
                if ok { sentAccounts.append(plan.acct) }
            }
            let result: String
            if sentAccounts.isEmpty {
                result = "order not sent (see the Connect tab Last order line)"
            } else {
                self.lastExecutedTags["H"] = signalTag
                self.openAutoTrades["H", default: []].append(AutoTradeTrack(
                    dir: direction, entry: entry, sl: sl, tp1: tp, tp2: tp, split: false, splitAccounts: sentAccounts,
                    time: Date().timeIntervalSince1970, maxAge: 12 * 3600, strategy: "H", layers: 1))
                result = "AUTO-ENTRY SENT (" + sentAccounts.joined(separator: " + ") + ")"
            }
            self.breakoutStatus = "\(direction) · \(result) · \(Self.nowString())"
        }
        return "AUTO-ENTRY SENDING"
    }

    // MARK: Small Trend (tag E) evaluation + order
    private func evaluateSmallTrend(m5Closed closed: [GoldCandle], barStamp: TimeInterval, livePrice: Double) {
        guard smallTrendMode, barStamp > lastSmallTrendM5Stamp else { return }
        lastSmallTrendM5Stamp = barStamp
        let tf = smallTrendTF
        let sec = Double(tf) * 60
        // Only the M5 candle that completes a bar of the chosen timeframe can produce a signal.
        guard (barStamp + 300).truncatingRemainder(dividingBy: sec) < 1 else { return }
        let bars = tf == 5 ? closed : ProDetectors.resample(closed, minutes: tf)
        guard bars.count >= SmallTrend.minBarsForLive, let lastBar = bars.last else {
            smallTrendStatus = "SYNCING \(tf)M history… \(bars.count)/\(SmallTrend.minBarsForLive) candles"
            return
        }
        guard abs(lastBar.time.timeIntervalSince1970 + sec - (barStamp + 300)) < 1 else { return }   // bucket not complete or has a gap
        if let reason = signalBlockReason { smallTrendStatus = reason; return }
        let m15 = tf == 15 ? bars : ProDetectors.resample(closed, minutes: 15)
        guard let sig = SmallTrend.evaluate(entry: bars, timeframeMinutes: tf, m5: closed, m15: m15,
                                            isGoldPause: { Self.goldMarketScheduledClosed($0) }) else {
            smallTrendStatus = "No setup · \(tf)M closed, checked \(Self.nowString())"
            return
        }
        let dir = sig.buy ? "BUY" : "SELL"
        // 1H / 30M must not be AGAINST the trade (agree or neutral is fine). Wait while either is still syncing.
        // With the Trend filter switch OFF there is no 1H / 30M block (the 5M/15M alignment still applies).
        let h1Int = h1TrendBias == "BULLISH" ? 1 : (h1TrendBias == "BEARISH" ? -1 : 0)
        let m30Int = m30ConfirmBias == "BULLISH" ? 1 : (m30ConfirmBias == "BEARISH" ? -1 : 0)
        if smallTrendTrend {
            if h1TrendBias == "SYNCING" || m30ConfirmBias == "SYNCING" {
                smallTrendStatus = "\(dir) setup seen, waiting for the 1H / 30M trend data (skipped)"
                return
            }
            if SmallTrend.trendBlocks(side: sig.side, h1: h1Int, m30: m30Int, filterOn: true) {
                let h1Against = (sig.buy && h1Int < 0) || (!sig.buy && h1Int > 0)
                smallTrendStatus = "\(dir) setup skipped: \(h1Against ? "1H" : "30M") trend is against it · \(Self.nowString())"
                return
            }
        }
        // Cooldown (900 s: 3 bars on 5M, 1 bar on 15M) counts only signals that passed the 1H / 30M filter.
        let barOpen = sig.barOpen.timeIntervalSince1970
        if SmallTrend.cooldownBlocked(barOpen: barOpen, lastSignalBarOpen: smallTrendLastSignalBar, timeframeMinutes: tf) {
            smallTrendStatus = "\(dir) setup in cooldown · \(Self.nowString())"
            return
        }
        let key = "E_\(tf)_\(Int(barOpen))"
        guard !smallTrendFiredKeys.contains(key) else { return }
        guard isFreshBar(barOpen, barSeconds: sec) else {
            smallTrendStatus = "\(dir) setup seen, candle closed too long ago (skipped)"
            return
        }
        smallTrendFiredKeys.insert(key)
        if smallTrendFiredKeys.count > 200 { smallTrendFiredKeys.removeAll() }
        smallTrendLastSignalBar = barOpen

        let entry = livePrice > 2000 ? livePrice : sig.close
        let risk = sig.riskDistance
        let rr = SmallTrend.rewardToRisk
        let sl = ((sig.buy ? entry - risk : entry + risk) * 100).rounded() / 100
        let tp = ((sig.buy ? entry + risk * rr : entry - risk * rr) * 100).rounded() / 100
        var plan = String(format: "[SMALL TREND E %dM] %@ Entry: $%.2f · SL: $%.2f (3 ATR = $%.1f) · TP: $%.2f (2R) · 5M + 15M trend agree, ADX %.0f, 10-bar swing break, %@%@",
                          tf, dir, entry, sl, risk, tp, sig.adx,
                          smallTrendTrend ? "1H/30M not against" : "trend filter OFF",
                          smallTrendLimitEntry ? String(format: " · LIMIT at close -%.2f ATR", smallTrendLimitATRClamped) : "")
        let extras: [String: Any] = [
            "atr": (sig.atr * 100).rounded() / 100, "sigClose": (sig.close * 100).rounded() / 100,
            "barClose": Int(barOpen + sec), "barMin": tf, "h1Bias": h1Int, "m30Bias": m30Int
        ]
        let outcome = smallTrendExecute(direction: dir, entry: entry, sl: sl, tp: tp, risk: risk, tf: tf, signalTag: key, extras: extras)
        plan += " · " + outcome
        fireSignalAlert(signal: "SMALL TREND [E] \(dir)", timeframe: "\(tf)M", direction: dir, price: entry, plan: plan)
        smallTrendStatus = "\(dir) · \(outcome) · \(Self.nowString())"
    }

    /// Returns what happened right now. Order only when Power + MT5 + Auto Trade + the Small Trend position limit all allow it.
    /// Never toggles Auto Trade. No layers, no breakeven. The EA enforces its own per-symbol cap for tag E as well.
    private func smallTrendExecute(direction: String, entry: Double, sl: Double, tp: Double, risk: Double, tf: Int, signalTag: String, extras: [String: Any]) -> String {
        let r = smallTrendExecuteCore(direction: direction, entry: entry, sl: sl, tp: tp, risk: risk, tf: tf, signalTag: signalTag, extras: extras)
        logSignalResult(r, method: "SMALL TREND", tf: BTConfig.tfLabel(tf), direction: direction, entry: entry, sl: sl, tp: tp)
        return r
    }
    private func smallTrendExecuteCore(direction: String, entry: Double, sl: Double, tp: Double, risk: Double, tf: Int, signalTag: String, extras: [String: Any]) -> String {
        guard isAutoTradeEnabled else { return "SIGNAL ONLY (Auto Trade OFF)" }
        guard isMT5Connected else { return "SIGNAL ONLY (MT5 not connected)" }
        guard lastExecutedTags["E"] != signalTag else { return "already sent" }
        guard riskAllowsNewTrade("E") else { return "SIGNAL ONLY (\(riskStatus))" }
        if let gate = backtestGateBlock(.smallTrend) { return "SIGNAL ONLY (\(gate))" }
        if let skip = maxSLSkip(entry: entry, sl: sl, tp: tp, method: .smallTrend) { return skip }   // 3.2.41 Max SL / 3.2.42 Small SL
        if let c = conflictBlock(.smallTrend, tfLabel: "\(tf)M", direction: direction) { return "SIGNAL ONLY (\(c))" }
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        let plans = targetAccounts.compactMap { a -> (acct: String, lot: Double, symbol: String)? in
            let st = accountSettings(a)
            guard (st.symbol.uppercased() == want) == bridgeFeed else { return nil }
            return (acct: a, lot: st.lot, symbol: st.symbol)
        }
        guard !plans.isEmpty else { return "SIGNAL ONLY (no matching account)" }
        Task { @MainActor in
            await self.waitForOrderSlot()
            guard self.smallTrendMode, self.riskAllowsNewTrade("E") else { return }
            var sentAccounts: [String] = []
            var first = true
            for plan in plans {
                let ok = await self.executeMT5Trade(direction: direction, entry: entry, sl: sl, tp: tp, timeframe: "\(tf)M",
                                                    volume: plan.lot, isSecondLeg: !first, account: plan.acct,
                                                    symbolOverride: plan.symbol, strategyTag: "E", layers: 1, extras: extras)
                first = false
                if ok { sentAccounts.append(plan.acct) }
            }
            let result: String
            if sentAccounts.isEmpty {
                result = "order not sent (see the Connect tab Last order line)"
            } else {
                self.lastExecutedTags["E"] = signalTag
                self.openAutoTrades["E", default: []].append(AutoTradeTrack(
                    dir: direction, entry: entry, sl: sl, tp1: tp, tp2: tp, split: false, splitAccounts: sentAccounts,
                    time: Date().timeIntervalSince1970,
                    maxAge: self.smallTrendLimitEntry ? Double(self.smallTrendLimitBarsClamped * tf * 60 + 120) : 12 * 3600,   // a limit that never fills stops counting when it expires
                    strategy: "E", layers: 1))
                result = "AUTO-ENTRY SENT (" + sentAccounts.joined(separator: " + ") + ")"
            }
            self.smallTrendStatus = "\(direction) · \(result) · \(Self.nowString())"
        }
        return "AUTO-ENTRY SENDING"
    }

    /// Returns what happened right now. Order only when Power + MT5 + Auto Trade + the position limit all allow it.
    private func proExecute(_ p: ProStrategy, direction: String, entry: Double, sl: Double, tp: Double, risk: Double,
                            signalTag: String, recordId: UUID) -> String {
        let r = proExecuteCore(p, direction: direction, entry: entry, sl: sl, tp: tp, risk: risk, signalTag: signalTag, recordId: recordId)
        logSignalResult(r, method: p.title, tf: "", direction: direction, entry: entry, sl: sl, tp: tp)
        return r
    }
    private func proExecuteCore(_ p: ProStrategy, direction: String, entry: Double, sl: Double, tp: Double, risk: Double,
                            signalTag: String, recordId: UUID) -> String {
        guard isAutoTradeEnabled else { return "SIGNAL ONLY (Auto Trade OFF)" }
        guard isMT5Connected else { return "SIGNAL ONLY (MT5 not connected)" }
        guard lastExecutedTags["X"] != signalTag else { return "already sent" }
        guard riskAllowsNewTrade("X") else { return "SIGNAL ONLY (\(riskStatus))" }
        if let m = BTMethod.pro(p), let gate = backtestGateBlock(m) { return "SIGNAL ONLY (\(gate))" }
        if let skip = maxSLSkip(entry: entry, sl: sl, tp: tp, method: BTMethod.pro(p) ?? .normal) { return skip }   // 3.2.41 Max SL / 3.2.42 Small SL
        if let m = BTMethod.pro(p), let c = conflictBlock(m, tfLabel: p.timeframe, direction: direction) { return "SIGNAL ONLY (\(c))" }
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        let plans = targetAccounts.compactMap { a -> (acct: String, lot: Double, symbol: String)? in
            let st = accountSettings(a)
            guard (st.symbol.uppercased() == want) == bridgeFeed else { return nil }
            return (acct: a, lot: st.lot, symbol: st.symbol)
        }
        guard !plans.isEmpty else { return "SIGNAL ONLY (no matching account)" }
        let tf = p.timeframe
        Task { @MainActor in
            await self.waitForOrderSlot()
            guard self.proEnabled(p), self.riskAllowsNewTrade("X") else { return }
            var sentAccounts: [String] = []
            var first = true
            for plan in plans {
                let ok = await self.executeMT5Trade(direction: direction, entry: entry, sl: sl, tp: tp, timeframe: tf,
                                                    volume: plan.lot, isSecondLeg: !first, account: plan.acct,
                                                    symbolOverride: plan.symbol, strategyTag: "X", layers: 1)
                first = false
                if ok { sentAccounts.append(plan.acct) }
            }
            var result: String
            if sentAccounts.isEmpty {
                result = "order not sent (see MT5 log)"
            } else {
                self.lastExecutedTags["X"] = signalTag
                self.openAutoTrades["X", default: []].append(AutoTradeTrack(
                    dir: direction, entry: entry, sl: sl, tp1: tp, tp2: tp, split: false, splitAccounts: sentAccounts,
                    time: Date().timeIntervalSince1970, maxAge: 8 * 3600, strategy: "X", layers: 1,
                    customBETrigger: risk))
                result = "AUTO-ENTRY SENT (" + sentAccounts.joined(separator: " + ") + ")"
            }
            if let i = self.proLog.firstIndex(where: { $0.id == recordId }) { self.proLog[i].outcome = result }
            self.proStatus[p.rawValue] = "\(direction) · \(result) · \(Self.nowString())"
        }
        return "AUTO-ENTRY SENDING"
    }

    // MARK: - 3.2.34 Daily backtest gate + six new strategies (I V M D T C)
    // The gate only BLOCKS orders while its own switch is ON (bt_gate_<id>, ON by default; a stored choice wins). It never toggles a strategy,
    // Auto Trade or any other switch. Fail closed: no result / older than 2 x the auto-run interval (Daily 36 h) / no row = blocked.

    /// Live timeframe(s) of a method, as the backtest verdict reads them.
    func backtestLiveTFs(_ m: BTMethod) -> [Int] {
        switch m {
        case .normal, .bounce: return [Int(selectedTimeframe) ?? 15]   // 1M has no backtest row -> blocked with that reason
        case .scalp, .sniper: return [5]
        case .smallTrend: return [smallTrendTF]
        case .breakout: return [breakoutTF]
        case .levelBounce: return levelBounceTFClamped == 0 ? [5, 15] : [levelBounceTFClamped]
        case .aiWatcher: return [aiTimeframeClamped]
        default:
            if let p = m.pro { return [p.timeframe == "M15" ? 15 : 5] }
            if let n = m.newStrategy { return [newStrategyTF(n)] }
            if let x = m.structStrategy { return [x.tf] }
            if let g = m.goldR { return [g.tf] }
            if let w = m.watch { return [MorningTrade.tf(w)] }       // 3.2.40: the morning setup's own timeframe (5M / 15M / 30M / 1H)
            return []
        }
    }

    func backtestVerdict(_ m: BTMethod) -> BacktestGate.Verdict {
        BacktestGate.verdict(m, tfs: backtestLiveTFs(m), lookback: BacktestGate.lookback(m),
                             results: BacktestResultsStore.shared.results, now: Date().timeIntervalSince1970)
    }

    /// nil = may trade (gate switch turned OFF by the user, or ON and green); otherwise the reason the order is blocked.
    /// 3.2.34: opposite confirmed signals of different methods on the same timeframe = "conflict", no trade (see SignalBoard).
    /// Records this signal; returns the reason when another method has an opposite one open on that timeframe. Never toggles anything.
    func conflictBlock(_ m: BTMethod, tfLabel: String, direction: String) -> String? {
        let digits = tfLabel.filter { $0.isNumber }
        var tf = Int(digits) ?? 5
        if tfLabel.uppercased().contains("H") && !tfLabel.uppercased().contains("M") { tf *= 60 }
        var titles: [String: String] = [:]
        for k in BTMethod.allCases { titles[k.rawValue] = k.title }
        return SignalBoard.shared.check(method: m.rawValue, title: m.title, tf: tf, side: direction == "BUY" ? 1 : -1,
                                        now: Date().timeIntervalSince1970, titles: titles)
    }

    func backtestGateBlock(_ m: BTMethod) -> String? {
        guard BacktestGate.gateOn(m) else { return nil }
        let v = backtestVerdict(m)
        return v.allowed ? nil : v.reason
    }

    /// The live settings the replay uses (the same values the live rules read).
    func backtestSettings() -> BTSettings {
        var s = BTSettings()
        for m in BTMethod.allCases { let v = SmallSL.variant(m); if !v.isNone { s.slVariant[m] = v } }   // 3.2.42 Small SL switches
        s.normalFlags = NormalRuleFlags(h1: isRuleEnabled("h1"), m15: isRuleEnabled("m15"), ema20: isRuleEnabled("ema20"),
                                        ema50: isRuleEnabled("ema50"), ema200: isRuleEnabled("ema200"), vwap: isRuleEnabled("vwap"),
                                        rsi: isRuleEnabled("rsi"), macd: isRuleEnabled("macd"), adx: isRuleEnabled("adx"),
                                        breakout: isRuleEnabled("breakout"))
        s.consensusPct = signalConsensusPct
        s.normalPullbackOnly = normalPullbackOnly
        s.normalSessionOnly = normalSessionOnly
        let ids = ["b_ext", "b_rsi", "b_bb", "b_turn", "b_macd", "b_sweep", "b_level", "s_ema", "s_rsi", "s_macd", "s_break", "s_15", "s_5"]
        s.bounceDisabled = Set(ids.filter { $0.hasPrefix("b_") && !isRuleEnabled($0) })
        s.scalpDisabled = Set(ids.filter { $0.hasPrefix("s_") && !isRuleEnabled($0) })
        s.bounceTP1 = bounceTP1
        s.bounceTP2 = bounceTP2
        s.scalpCounterTrend = scalpCounterTrend
        s.scalpMinVotes = scalpMinVotes
        s.scalpSmallMode = scalpSmallMode
        s.scalpSmallSL = scalpSmallSL
        s.scalpSmallTP = scalpSmallTP
        s.scalpSessionOnly = scalpSessionOnly
        s.tpMode = mt5TpMode
        s.beEnabled = beEnabled
        s.beN = beTriggerN
        s.beS = beTriggerS
        s.beB = beTriggerB
        for t in ["N", "S", "B", "P", "X", "E", "H"] + NewStrategy.allCases.map({ $0.tag }) { s.maxPos[t] = maxOpenPositions(for: t) }
        s.sniperStrictV3 = sniperStrictV3
        s.sniperSessionOnly = sniperSessionOnly
        s.proRR = proRR
        s.breakoutMaxStop = breakoutMaxStop
        s.smallTrendTrend = smallTrendTrend
        s.smallTrendLimit = smallTrendLimitEntry
        s.smallTrendLimitATR = smallTrendLimitATRClamped
        s.smallTrendLimitBars = smallTrendLimitBarsClamped
        s.smallTrendBE = smallTrendBE
        // 4.0.0 Backtest Picks: the backtest replays each pick with its own break-even switch (the EA moves the stop live)
        for n in NewStrategy.picks { var prm = n.liveParams; prm.beR = newStrategyBEOn(n) ? newStrategyBER(n) : 0; s.newParams[n] = prm }
        return s
    }

    // 3.2.40: WATCH-ONLY setups: only a display switch (default ON, new keys "watch_only_on_<id>"). It is not an order switch and is never sent to the EA.
    func watchOn(_ w: WatchSetup) -> Bool { UserDefaults.standard.object(forKey: w.onKey) == nil ? true : UserDefaults.standard.bool(forKey: w.onKey) }
    func setWatchOn(_ w: WatchSetup, _ on: Bool) { objectWillChange.send(); UserDefaults.standard.set(on, forKey: w.onKey) }

    // New strategies: switches + timeframe (UserDefaults, OFF by default; only the user changes them)
    func newStrategyOn(_ s: NewStrategy) -> Bool { UserDefaults.standard.bool(forKey: s.onKey) }
    func setNewStrategyOn(_ s: NewStrategy, _ on: Bool) {
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: s.onKey)
        if !on { newStrategyStatus[s.rawValue] = nil }
    }
    func newStrategyTF(_ s: NewStrategy) -> Int {
        let v = UserDefaults.standard.integer(forKey: s.tfKey)
        return NewStrategies.timeframes.contains(v) ? v : s.defaults.defaultTF
    }
    func setNewStrategyTF(_ s: NewStrategy, _ tf: Int) {
        guard NewStrategies.timeframes.contains(tf) else { return }
        objectWillChange.send()
        UserDefaults.standard.set(tf, forKey: s.tfKey)
        nsMem[s] = ConfirmMemory(); nsSaveMem()      // a setup belongs to its timeframe
    }
    /// 4.0.0 Backtest Picks: the version picker on the card. A setup belongs to its version, so the memory starts fresh.
    func setNewStrategyVariant(_ s: NewStrategy, _ v: Int) {
        guard v >= 0 && v < s.variants.count else { return }
        objectWillChange.send()
        UserDefaults.standard.set(v, forKey: s.variantKey)
        nsMem[s] = ConfirmMemory(); nsSaveMem()
    }
    var newStrategyAnyOn: Bool { NewStrategy.allCases.contains { newStrategyOn($0) } }

    // MARK: 4.4.0 trading hours per method (TradeHours, BacktestEngine.swift)
    /// Every order tag that can have trading hours: the listed methods (not the morning setups, which have fixed times) + the Level Scalper.
    var tradeHoursTags: [String] {
        var seen = Set<String>(), out = [String]()
        for m in BTMethod.allCases where m.watch == nil && m.tag != "?" { if seen.insert(m.tag).inserted { out.append(m.tag) } }
        if seen.insert("P").inserted { out.append("P") }
        if seen.insert("F").inserted { out.append("F") }      // 4.10.0 AMD + iFVG (EA-side)
        return out
    }
    var tradeHoursPayload: String { TradeHours.payload(tradeHoursTags) }
    var tradeHoursLimitedCount: Int { tradeHoursTags.filter { TradeHours.window($0) != nil }.count }
    private var hoursRunItem: DispatchWorkItem?
    private func hoursChanged() {
        objectWillChange.send()
        scheduleBridgeConfigPush()
        // the gate rows follow the new hours: one backtest re-run 4 s after the last change (taps in a row run it once)
        hoursRunItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            BacktestModel.shared.run(self, reason: "Trading hours changed")
        }
        hoursRunItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: item)
    }
    func setTradeHoursMode(_ tag: String, _ mode: Int) {
        guard !tag.isEmpty, tag != "?" else { return }
        UserDefaults.standard.set(min(max(mode, 0), 2), forKey: TradeHours.modeKey(tag)); hoursChanged()
    }
    func setTradeHoursCustom(_ tag: String, start: Int? = nil, end: Int? = nil) {
        let d = UserDefaults.standard
        if let s = start { d.set((min(max(s, 0), 1410) / 30) * 30, forKey: TradeHours.startKey(tag)) }
        if let e = end { d.set((min(max(e, 0), 1410) / 30) * 30, forKey: TradeHours.endKey(tag)) }
        hoursChanged()
    }
    func setTradeHoursClose(_ tag: String, _ on: Bool) {
        UserDefaults.standard.set(on, forKey: TradeHours.closeKey(tag)); hoursChanged()
    }
    /// The 04:00-11:00 Dubai backtest (2026-12-13): the setups that did best in that window, with the timeframe and the
    /// close-at-11:00 choice that tested best. Sets hours / timeframe / version only: each method is still switched ON by you.
    static let morningPreset: [(pick: NewStrategy, tf: Int, variant: Int, close: Bool)] = [
        (.trendMove, 60, 0, false), (.insideBar, 30, 0, true), (.hlLh, 5, 0, true),
        (.momThrust, 5, 0, false), (.pullScalp, 5, 0, true), (.asiaSweep, 30, 0, true)
    ]
    func applyMorningPreset() {
        let d = UserDefaults.standard
        for x in Self.morningPreset {
            d.set(1, forKey: TradeHours.modeKey(x.pick.tag))
            d.set(x.close, forKey: TradeHours.closeKey(x.pick.tag))
            setNewStrategyTF(x.pick, x.tf)
            if !x.pick.variants.isEmpty { setNewStrategyVariant(x.pick, x.variant) }
        }
        hoursChanged()
    }
    /// Every method back to "All day" (Asia Sweep keeps 04:00-11:00: it only works in that window).
    func clearAllTradeHours() {
        let d = UserDefaults.standard
        for t in tradeHoursTags where t != "2" { d.set(0, forKey: TradeHours.modeKey(t)) }
        hoursChanged()
    }

    /// 3.2.35: closed XM MT5 candles (ABARS from the EA, the same bars the Analyze chart and the backtest use) of one timeframe,
    /// last 300, or nil when they are missing or older than the latest closed candle (fail closed: no futures / fallback prices).
    func newStrategyBarsXM(tf: Int) -> [GoldCandle]? {
        guard let raw = analyzeMT5Series[tf], raw.count >= 60 else { return nil }
        let now = Date().timeIntervalSince1970
        let sec = Double(tf * 60)
        var bars = raw
        while let l = bars.last, l.time.timeIntervalSince1970 + sec > now + 5 { bars.removeLast() }     // forming candle is never used
        guard let last = bars.last, bars.count >= 60 else { return nil }
        if analyzeBlockingGap(tf: tf, bars: bars) != nil { return nil }       // 3.2.36: a hole in the recent bars: no signal, bars are re-requested
        if !Self.goldMarketScheduledClosed() {
            let expectedOpen = floor((now - 90) / sec) * sec - sec          // the candle that closed 90+ s ago
            let slack = tf >= 240 ? sec : 0                                // H4 bars are aligned to broker time, not to UTC
            if last.time.timeIntervalSince1970 < expectedOpen - slack - 0.5 { return nil }
        }
        return Array(bars.suffix(NewStrategies.windowBars))
    }

    /// Fallback / first load: asks the EA (bridge v3.41+, ANALYZE = read-only bars) for the timeframes the live strategies are missing.
    /// Only once the bar that should have arrived is 25 s overdue (bridge v3.43 LIVEBARS pushes it by itself), at most 3 asks per bar,
    /// at most one message per 2 minutes, at most 120 per day; same publish gate as every message.
    @MainActor
    func newStrategyRequestBarsIfDue(_ tfs: [Int]) async {
        guard masterPowerOn else { return }
        let now = Date().timeIntervalSince1970
        guard now - analyzeLastAnyRequest >= 120, now >= publishPausedUntil else { return }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        if day != nsRequestDay { nsRequestDay = day; nsRequestsToday = 0 }
        guard nsRequestsToday < 120 else { return }
        var mask = 0
        for (i, tf) in [5, 15, 30, 60, 240].enumerated() where tfs.contains(tf) {
            let sec = Double(tf * 60)
            let closeOfLast = floor(now / sec) * sec                       // the close that just happened
            guard now >= closeOfLast + 25 else { continue }
            let have = (analyzeMT5Series[tf]?.count ?? 0) >= 60
            let n = (nsReqTries[tf]?.0 == closeOfLast) ? (nsReqTries[tf]?.1 ?? 0) : 0
            guard n < (have ? 3 : 6), now - (analyzeLastRequest[tf] ?? 0) >= 100 else { continue }
            nsReqTries[tf] = (closeOfLast, n + 1)
            mask |= (1 << i)
        }
        guard mask != 0 else { return }
        let commandURL = normalizedWebhookURL()
        guard !commandURL.isEmpty, let url = URL(string: commandURL) else { return }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "ANALYZE", "source": "APP", "mask": mask, "ts": Int(now)])
        analyzeLastAnyRequest = now
        nsRequestsToday += 1
        for (i, tf) in [5, 15, 30, 60, 240].enumerated() where mask & (1 << i) != 0 { analyzeLastRequest[tf] = now }
        _ = await gatedPublish(req)
    }

    /// 3.2.35 (bridge v3.43): asks the EA to push the just-closed bars of these timeframes at every candle close (70 min lease, renewed
    /// every 50 min or when the timeframes change). Read-only; a bridge older than v3.43 ignores it and the ANALYZE fallback is used.
    @MainActor
    func newStrategyLiveBarsLeaseIfDue(_ tfs: Set<Int>) async {
        guard masterPowerOn, !tfs.isEmpty else { return }
        var mask = 0
        for (i, tf) in [5, 15, 30, 60, 240].enumerated() where tfs.contains(tf) { mask |= (1 << i) }
        let now = Date().timeIntervalSince1970
        guard mask != nsLeaseMask || now - nsLeaseAt >= 3000, now >= publishPausedUntil, now - nsLeaseTry >= 60 else { return }
        nsLeaseTry = now
        let commandURL = normalizedWebhookURL()
        guard !commandURL.isEmpty, let url = URL(string: commandURL) else { return }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "LIVEBARS", "source": "APP", "mask": mask, "ts": Int(now)])
        if await gatedPublish(req) { nsLeaseMask = mask; nsLeaseAt = now }
    }

    /// XM price to trade at: the MT5 bid of your gold symbol (ABARS bid <= 5 min old, or the bridge stream), or the app's live price
    /// plus the MT5 offset measured with the last ABARS (<= 1 h). Never the plain futures / spot feed.
    var newStrategyXMPrice: Double {
        let now = Date().timeIntervalSince1970
        if analyzeMT5Bid > 0 && now - analyzeMT5BidTime < 300 { return analyzeMT5Bid }
        if usesBridgeChart && bridgePriceFresh && streamBid > 0 { return streamBid }
        let ref = bidPrice > 0 ? bidPrice : spotPrice
        if analyzeMT5BasisTime > 0 && now - analyzeMT5BasisTime < 3600 && ref > 0 { return ref + analyzeMT5Basis }
        return 0
    }

    @MainActor
    func newStrategiesPoll() async {
        guard masterPowerOn, !nsPollBusy else { return }
        nsPollBusy = true
        defer { nsPollBusy = false }
        let now = Date().timeIntervalSince1970
        let on = NewStrategy.allCases.filter { newStrategyOn($0) }
        let tfs = Set(on.map { newStrategyTF($0) })
        var missing: [Int] = []
        for tf in tfs.sorted() {
            if let b = newStrategyBarsXM(tf: tf) { nsBars[tf] = b } else { nsBars[tf] = nil; missing.append(tf) }
        }
        await newStrategyLiveBarsLeaseIfDue(liveBarsTFs())    // 3.2.38: one lease for the simple + structure strategies
        await analyzeBackfillIfDue()
        if !missing.isEmpty { await newStrategyRequestBarsIfDue(missing) }
        for s in on {
            let tf = newStrategyTF(s)
            guard let bars = nsBars[tf], let last = bars.last else {
                newStrategyStatus[s.rawValue] = "Waiting for XM MT5 \(BTConfig.tfLabel(tf)) candles (asked the EA; no signal from other prices)"
                continue
            }
            let prm = s.liveParams          // 4.0.0: defaults + the version picked on the card (picks)
            // 3.2.34: WATCHING -> CONFIRMED. The rule fires on a closed candle (watching); the NEXT closed candle must confirm it, then
            // ONE signal is issued from that candle. Nothing new until that signal's SL / TP / expiry. Same code as the backtest.
            var mem = nsMem[s] ?? ConfirmMemory()
            guard let sig = NewStrategies.confirm(s, bars: bars, tf: tf, params: prm, now: Date(), mem: &mem) else {
                nsMem[s] = mem; nsSaveMem()
                if let p = mem.pending, p.barOpen == last.time.timeIntervalSince1970 {
                    newStrategyStatus[s.rawValue] = "WATCHING · \(p.side > 0 ? "BUY" : "SELL") \(p.note) · waits for the next \(BTConfig.tfLabel(tf)) close"
                } else if let a = mem.setup, SetupLock.resolve(a, bars: bars).active {
                    newStrategyStatus[s.rawValue] = "Signal \(SetupLock.dubaiHM(a.confirmedAt)) Dubai active · waiting for TP / SL"
                } else {
                    // 3.2.36: an ended setup (SL / TP / expiry) is not "active" any more: only the small closed-result line stays
                    var st = "Watching \(BTConfig.tfLabel(tf)) · last candle \(Self.dubaiTimeString(last.time))"
                    if let a = mem.setup, let cl = SetupLock.resolve(a, bars: bars).closedLine { st += " · " + cl }
                    newStrategyStatus[s.rawValue] = st
                }
                continue
            }
            let barOpen = sig.barOpen.timeIntervalSince1970
            nsMem[s] = mem; nsSaveMem()
            // Same window as the backtest: a candle seen more than 30 min after its expected arrival is too old to trade.
            guard now - (barOpen + Double(tf * 60)) <= NewStrategies.liveDelay + 1800 else { continue }
            if let reason = signalBlockReason { newStrategyStatus[s.rawValue] = reason; continue }
            let live = newStrategyXMPrice
            guard live > 0 else { newStrategyStatus[s.rawValue] = "no XM MT5 price yet"; continue }
            // the order price must be near the confirmation candle's XM close; a bigger gap means another price level or a late signal
            guard abs(live - sig.close) <= max(1.5 * sig.risk, 6) else {
                newStrategyStatus[s.rawValue] = String(format: "skipped: XM price %.2f is %.2f away from the confirmation close %.2f", live, abs(live - sig.close), sig.close)
                continue
            }
            let dir = sig.side > 0 ? "BUY" : "SELL"
            let lv = NewStrategies.levels(side: sig.side, entry: live, risk: sig.risk, params: prm, tpDist: sig.tpDist)
            let key = "\(s.tag)-\(Int(barOpen))"
            let outcome = newStrategyExecute(s, direction: dir, entry: live, sl: lv.sl, tp: lv.tp, tf: tf, signalTag: key)
            let rMult = sig.risk > 0 ? abs(lv.tp - live) / sig.risk : 0
            let plan = String(format: "[%@ %@ %@] %@ Entry: $%.2f · SL: $%.2f ($%.1f) · TP: $%.2f (%.1fR) · %@ · %@",
                              s.title.uppercased(), s.tag, BTConfig.tfLabel(tf), dir, live, lv.sl, sig.risk, lv.tp, rMult, sig.reason, outcome)
            fireSignalAlert(signal: "\(s.title.uppercased()) [\(s.tag)] \(dir)", timeframe: BTConfig.tfLabel(tf), direction: dir, price: live, plan: plan)
            newStrategyStatus[s.rawValue] = "\(dir) · \(outcome) · \(Self.nowString())"
        }
    }

    /// 3.2.34: asks bridge v3.42 for its M5 bars from `from` (UTC s) on; the EA answers with BTHIST messages.
    /// Read-only (no order), through the same publish gate as every other message.
    @MainActor
    func backtestRequestHistory(from: TimeInterval) async -> Bool {
        guard masterPowerOn else { return false }
        let now = Date().timeIntervalSince1970
        guard now >= publishPausedUntil else { return false }
        let commandURL = normalizedWebhookURL()
        guard !commandURL.isEmpty, let url = URL(string: commandURL) else { return false }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "BTHIST", "source": "APP", "from": Int(from), "ts": Int(now)])
        return await gatedPublish(req)
    }

    /// 4.5.0: asks bridge v3.54 for the closed trades from `from` (UTC s, 0 = all history); the EA answers with TRADEHIST messages.
    /// Read-only (no order), through the same publish gate as every other message.
    @MainActor
    func requestTradeHistory(from: TimeInterval) async -> Bool {
        guard masterPowerOn else { return false }
        let now = Date().timeIntervalSince1970
        guard now >= publishPausedUntil else { return false }
        let commandURL = normalizedWebhookURL()
        guard !commandURL.isEmpty, let url = URL(string: commandURL) else { return false }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "TRADEHIST", "source": "APP", "from": Int(max(0, from)), "ts": Int(now)])
        let ok = await gatedPublish(req)
        if ok { lastStreamPoll = 0 }   // read the answer at the next poll
        return ok
    }

    /// 4.5.0 "Keep adding new trades": every 30 min while the app is open, ask for trades closed since the newest stored one.
    @MainActor
    func tradeHistoryAutoSyncIfDue() async {
        let store = TradeHistoryStore.shared
        guard store.autoSync, !store.trades.isEmpty, UIApplication.shared.applicationState == .active else { return }
        let now = Date().timeIntervalSince1970
        guard now - store.lastAutoRequest >= 30 * 60 else { return }
        store.lastAutoRequest = now
        _ = await requestTradeHistory(from: store.newestCloseUtc + 1)
    }

    static func dubaiTimeString(_ d: Date) -> String {
        let f = FastFmt.f("dd MMM HH:mm")
        return f.string(from: d) + " Dubai"
    }

    /// Same order path as Small Trend: Power + MT5 + Auto Trade + position limit + gate; never toggles anything. No breakeven.
    private func newStrategyExecute(_ s: NewStrategy, direction: String, entry: Double, sl: Double, tp: Double, tf: Int, signalTag: String) -> String {
        let r = newStrategyExecuteCore(s, direction: direction, entry: entry, sl: sl, tp: tp, tf: tf, signalTag: signalTag)
        logSignalResult(r, method: s.title, tf: BTConfig.tfLabel(tf), direction: direction, entry: entry, sl: sl, tp: tp)
        return r
    }
    private func newStrategyExecuteCore(_ s: NewStrategy, direction: String, entry: Double, sl: Double, tp: Double, tf: Int, signalTag: String) -> String {
        let tag = s.tag
        guard isAutoTradeEnabled else { return "SIGNAL ONLY (Auto Trade OFF)" }
        guard isMT5Connected else { return "SIGNAL ONLY (MT5 not connected)" }
        guard lastExecutedTags[tag] != signalTag else { return "already sent" }
        guard riskAllowsNewTrade(tag) else { return "SIGNAL ONLY (\(riskStatus))" }
        let autoPicked = AutoPick.on && AutoPick.owned.contains(s.rawValue)   // 4.6.4: Auto Pick's recent TP check replaces the 1-year gate
        if !autoPicked, let gate = backtestGateBlock(BTMethod.of(s)) { return "SIGNAL ONLY (\(gate))" }
        if let skip = maxSLSkip(entry: entry, sl: sl, tp: tp, method: BTMethod.of(s)) { return skip }   // 3.2.41 Max SL / 3.2.42 Small SL
        if let c = conflictBlock(BTMethod.of(s), tfLabel: BTConfig.tfLabel(tf), direction: direction) { return "SIGNAL ONLY (\(c))" }
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        let plans = targetAccounts.compactMap { a -> (acct: String, lot: Double, symbol: String)? in
            let st = accountSettings(a)
            guard (st.symbol.uppercased() == want) == bridgeFeed else { return nil }
            return (acct: a, lot: st.lot, symbol: st.symbol)
        }
        guard !plans.isEmpty else { return "SIGNAL ONLY (no matching account)" }
        Task { @MainActor in
            await self.waitForOrderSlot()
            guard self.newStrategyOn(s), self.riskAllowsNewTrade(tag) else { return }
            var sentAccounts: [String] = []
            var first = true
            // 4.0.0 Backtest Picks: the EA (bridge v3.48) moves the stop to entry + $0.30 after +beR x the order's stop; 0 = off.
            let pickExtras: [String: Any] = s.isPick ? ["beR": self.newStrategyBEOn(s) ? self.newStrategyBER(s) : 0.0] : [:]
            for plan in plans {
                let ok = await self.executeMT5Trade(direction: direction, entry: entry, sl: sl, tp: tp, timeframe: "\(tf)M",
                                                    volume: plan.lot, isSecondLeg: !first, account: plan.acct,
                                                    symbolOverride: plan.symbol, strategyTag: tag, layers: 1, extras: pickExtras)
                first = false
                if ok { sentAccounts.append(plan.acct) }
            }
            let result: String
            if sentAccounts.isEmpty {
                result = "order not sent (see the Connect tab Last order line)"
            } else {
                self.lastExecutedTags[tag] = signalTag
                self.openAutoTrades[tag, default: []].append(AutoTradeTrack(
                    dir: direction, entry: entry, sl: sl, tp1: tp, tp2: tp, split: false, splitAccounts: sentAccounts,
                    time: Date().timeIntervalSince1970, maxAge: 24 * 3600, strategy: tag, layers: 1,
                    customBETrigger: 1_000_000))   // no app breakeven for these strategies (the backtest has none)
                result = "AUTO-ENTRY SENT (" + sentAccounts.joined(separator: " + ") + ")"
            }
            self.newStrategyStatus[s.rawValue] = "\(direction) · \(result) · \(Self.nowString())"
        }
        return "AUTO-ENTRY SENDING"
    }


    // MARK: - 4.0.0 Backtest Picks: break-even switch per pick (the EA moves the stop), all on / all off

    func newStrategyBEOn(_ s: NewStrategy) -> Bool {
        let d = UserDefaults.standard
        return d.object(forKey: s.beKey) == nil ? s.defaults.beR > 0 : d.bool(forKey: s.beKey)
    }
    func setNewStrategyBE(_ s: NewStrategy, _ on: Bool) {
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: s.beKey)
    }
    /// Break-even trigger in R (1 R = the order's own stop distance): the pick's researched value, else 1 R.
    func newStrategyBER(_ s: NewStrategy) -> Double { s.defaults.beR > 0 ? s.defaults.beR : 1.0 }
    /// One tap for every pick. Only the switches change: Power, Auto Trade, the backtest gate and the position caps still decide.
    func setAllPicks(_ on: Bool) {
        for s in NewStrategy.picks { setNewStrategyOn(s, on) }
    }
    var picksOnCount: Int { NewStrategy.picks.filter { newStrategyOn($0) }.count }
    /// 4.1.0: the "Only trade when backtest is green" switch (BacktestGate, key bt_gate_<method>) for several methods at once.
    /// Same storage as each card's switch; the EA-side methods (EA Watcher) get it with the next config message.
    func setBacktestGates(_ methods: [BTMethod], _ on: Bool) {
        objectWillChange.send()
        for m in methods { UserDefaults.standard.set(on, forKey: m.gateKey) }
        if methods.contains(where: { $0.runsInEA }) { scheduleBridgeConfigPush() }
    }
    func setAllBacktestGates(_ on: Bool) { setBacktestGates(BTMethod.allCases, on) }
    var backtestGatesOnCount: Int { BTMethod.allCases.filter { BacktestGate.gateOn($0) }.count }

    // MARK: - 4.0.0 Gemini test (bridge v3.48): the EA calls Gemini once with a tiny prompt and posts the result as a phone alert
    @Published var geminiTestNote: String = ""
    private var geminiTestLast: TimeInterval = 0
    @MainActor
    func sendGeminiTest() async {
        guard masterPowerOn else { geminiTestNote = "Power is OFF"; return }
        let now = Date().timeIntervalSince1970
        guard now - geminiTestLast >= 60 else { geminiTestNote = "Wait a minute between tests"; return }
        let commandURL = normalizedWebhookURL()
        guard !commandURL.isEmpty, let url = URL(string: commandURL) else { geminiTestNote = "No webhook URL on the Connect tab"; return }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "GEMINI_TEST", "source": "APP", "ts": Int(now)])
        geminiTestLast = now
        let ok = await gatedPublish(req)
        geminiTestNote = ok ? "Sent \(Self.nowString()). The EA answers within ~30 s as a notification \"Gold GEMINI_TEST\" (needs bridge v3.48)."
                            : "Could not send (ntfy paused or offline)"
        noteOrderAttempt("GEMINI TEST " + (ok ? "sent to the EA" : "NOT sent"))
    }

    // MARK: - 3.2.38 structure / trend strategies (tags 1-5, StructStrategies.swift). Auto-trade OFF by default; own lot per method.

    func structOn(_ x: StructStrategy) -> Bool { UserDefaults.standard.bool(forKey: x.onKey) }
    func setStructOn(_ x: StructStrategy, _ on: Bool) {
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: x.onKey)
        if !on { structStatus[x.rawValue] = nil }
    }
    var structAnyOn: Bool { StructStrategy.allCases.contains { structOn($0) } }
    /// 0 = the Connect lot of each account.
    func structLotRaw(_ x: StructStrategy) -> Double { max(0, UserDefaults.standard.double(forKey: x.lotKey)) }
    /// Lot sent for this method on an account: its own lot (0.01-5.00), else that account's Connect lot. The EA also caps at InpMaxLot.
    func structLot(_ x: StructStrategy, account: String) -> Double {
        let raw = structLotRaw(x)
        let v = raw > 0 ? raw : accountSettings(account).lot
        return min(max((v * 100).rounded() / 100, 0.01), 5.0)
    }
    /// Lot shown on the card (the default account's lot when it follows the Connect lot).
    func structLotShown(_ x: StructStrategy) -> Double {
        let raw = structLotRaw(x)
        return min(max(((raw > 0 ? raw : mt5LotSize) * 100).rounded() / 100, 0.01), 5.0)
    }
    func setStructLot(_ x: StructStrategy, _ v: Double) {
        objectWillChange.send()
        UserDefaults.standard.set(min(max((v * 100).rounded() / 100, goldLotUnit), 50.0), forKey: x.lotKey)
    }
    func resetStructLotToConnect(_ x: StructStrategy) {
        objectWillChange.send()
        UserDefaults.standard.set(0.0, forKey: x.lotKey)
    }

    /// Timeframes whose just-closed XM bars the EA should push (LIVEBARS lease): the six simple strategies' + the structure ones'.
    func liveBarsTFs() -> Set<Int> {
        var s = Set(NewStrategy.allCases.filter { newStrategyOn($0) }.map { newStrategyTF($0) })
        for x in StructStrategy.allCases where structOn(x) {
            s.insert(x.tf == 240 ? 60 : x.tf)
            if x.usesD1 { s.insert(60) }
        }
        if !morningTradeSetups.isEmpty { s.insert(5); s.insert(60) }       // 3.2.40: morning setups read M5 + H1
        return s
    }
    /// XM series the structure strategies read: 15M / 30M / 1H.
    private func structSeriesTFs(_ list: [StructStrategy]) -> Set<Int> {
        var s = Set<Int>()
        for x in list { s.insert(x.tf == 240 ? 60 : x.tf); if x.usesD1 { s.insert(60) } }
        return s
    }

    /// Long closed XM series per timeframe: the stored XM M5 history (aggregated, last 200 days) up to where the EA's ABARS bars start,
    /// then the ABARS bars. live = the trading path (ABARS must be fresh and without holes: newStrategyBarsXM); otherwise the Analyze
    /// view (closed ABARS bars as they are). nil for a timeframe = not available (fail closed: no futures / fallback prices).
    func structMergedSeries(_ tfs: Set<Int>, live: Bool) -> [Int: [GoldCandle]] {
        let base = BacktestModel.shared.structBaseBars()
        let now = Date().timeIntervalSince1970
        var out: [Int: [GoldCandle]] = [:]
        for tf in tfs {
            var recent: [GoldCandle]
            if live {
                guard let b = newStrategyBarsXM(tf: tf) else { continue }
                recent = b
            } else {
                guard let raw = analyzeMT5Series[tf], raw.count >= 60 else { continue }
                recent = raw
                let sec = Double(tf * 60)
                while let l = recent.last, l.time.timeIntervalSince1970 + sec > now + 5 { recent.removeLast() }
                if analyzeBlockingGap(tf: tf, bars: recent) != nil { continue }     // a hole in the recent XM bars: no setup from it
            }
            guard let b = base[tf], let m = StructEngine.merge(base: b, recent: recent) else { continue }
            out[tf] = m
        }
        return out
    }

    func structInputsForAnalyze() -> [String: SSInput] {
        let ins = StructEngine.inputs(series: structMergedSeries([15, 30, 60], live: false))
        var out: [String: SSInput] = [:]
        for (k, v) in ins { out[k.rawValue] = v }
        return out
    }

    @Published var structStatus: [String: String] = [:]
    private var structPollBusy = false
    private var structAlerted: [String: String] = [:]
    private var structCloseTry: [String: (sent: String, first: TimeInterval, last: TimeInterval)] = [:]   // 3.2.39 CLOSE_TAG retries

    @MainActor
    func structStrategiesPoll() async {
        guard masterPowerOn, !structPollBusy else { return }
        let on = StructStrategy.allCases.filter { structOn($0) }
        guard !on.isEmpty else { return }
        structPollBusy = true
        defer { structPollBusy = false }
        let now = Date().timeIntervalSince1970
        let tfs = structSeriesTFs(on)
        let series = structMergedSeries(tfs, live: true)
        let missing = tfs.filter { series[$0] == nil }.sorted()
        await newStrategyLiveBarsLeaseIfDue(liveBarsTFs())
        await analyzeBackfillIfDue()
        if !missing.isEmpty { await newStrategyRequestBarsIfDue(missing) }
        let inputs = StructEngine.inputs(series: series)
        let d = UserDefaults.standard
        for x in on {
            guard let inp = inputs[x] else {
                let need = structSeriesTFs([x]).sorted().map { BTConfig.tfLabel($0) }.joined(separator: " + ")
                structStatus[x.rawValue] = BacktestModel.shared.structBaseBars().isEmpty
                    ? "Waiting for the stored XM M5 history (Backtest tab) to build the long \(need) series"
                    : "Waiting for fresh XM MT5 \(need) candles (asked the EA; no signal from other prices)"
                continue
            }
            let sec = Double(x.tf * 60)
            guard let last = inp.bars.last else { continue }
            let r = StructEngine.run(x, bars: inp.bars, d1: inp.d1, costs: SSCosts(spread: { _ in 0 }, slip: 0), safetyStop: true)
            let tag = x.tag
            let sentKey = "ss_sent_" + tag, closedKey = "ss_closed_" + tag
            // 1) dynamic exit (flip / structure break) of the position this app opened: CLOSE_TAG (bridge v3.44), also late after a pause
            if x.dynamicExit, let sent = d.string(forKey: sentKey), !sent.isEmpty, d.string(forKey: closedKey) != sent {
                let parts = sent.split(separator: "|")
                let sigOpen = Double(parts.first ?? "") ?? 0, side = Int(parts.count > 1 ? parts[1] : "") ?? 0
                var why: String? = nil
                if let o = r.open, abs(o.signalOpen - sigOpen) < 1, o.side == side {
                    if r.pendingExit { why = r.pendingExitWhy }
                } else if let t = r.trades.last(where: { abs($0.signalOpen - sigOpen) < 1 && $0.side == side }), t.reason == "SIG" {
                    why = t.why + " (late)"
                }
                if let w = why, now - (structCloseTry[tag].map { $0.sent == sent ? $0.last : 0 } ?? 0) >= 60 {
                    // 3.2.39: marked done (and the tracking dropped) only after CLOSE_TAG was accepted for every account;
                    // otherwise retried once a minute (a repeat is a no-op on an account that already closed), for at most 1 h.
                    let dir = side > 0 ? "BUY" : "SELL"
                    let accts = structCloseAccounts(tag)
                    let firstTry = structCloseTry[tag].map { $0.sent == sent ? $0.first : now } ?? now
                    structCloseTry[tag] = (sent, firstTry, now)
                    var okN = 0
                    for a in accts { if await sendCloseTagToEA(direction: dir, account: a, tag: tag) { okN += 1 } }
                    let done = !accts.isEmpty && okN == accts.count
                    let giveUp = !done && now - firstTry >= 3600
                    if done || giveUp {
                        d.set(sent, forKey: closedKey)
                        openAutoTrades[tag] = nil
                        structCloseTry[tag] = nil
                    }
                    let line = "EXIT \(dir) · \(w) · CLOSE_TAG sent to \(okN)/\(accts.count) account(s)"
                        + (done ? "" : (giveUp ? " · GAVE UP after 1 h: close it in MT5 yourself" : " · will retry in 1 min")) + " · \(Self.nowString())"
                    structStatus[x.rawValue] = line
                    if firstTry == now || done || giveUp { fireSignalAlert(signal: "\(x.title.uppercased()) [\(tag)] EXIT \(dir)", timeframe: BTConfig.tfLabel(x.tf), direction: dir == "BUY" ? "SELL" : "BUY",
                                    price: newStrategyXMPrice, plan: "[\(x.title.uppercased()) \(tag)] close the \(dir): \(w)") }
                }
            }
            // 2) new entry: a signal on the last closed candle, at most 30 min after the candle should have arrived
            if let s = r.pendingEntry {
                let sigOpen = last.time.timeIntervalSince1970
                let key = "\(Int(sigOpen))|\(s.side)"
                guard d.string(forKey: sentKey) != key, structAlerted[x.rawValue] != key else { continue }
                guard now - (sigOpen + sec) <= 1800 + 600 else { continue }
                structAlerted[x.rawValue] = key
                if let reason = signalBlockReason { structStatus[x.rawValue] = reason; continue }
                let live = newStrategyXMPrice
                guard live > 0 else { structStatus[x.rawValue] = "no XM MT5 price yet"; continue }
                let sl = (s.sl ?? s.safetySL)
                let risk = abs(s.ref - sl)
                guard Double(s.side) * (live - sl) > 0, abs(live - s.ref) <= max(1.0 * risk, 6) else {
                    structStatus[x.rawValue] = String(format: "skipped: XM price %.2f is too far from the signal close %.2f (stop %.2f)", live, s.ref, sl)
                    continue
                }
                let slR = (sl * 100).rounded() / 100
                var tp: Double
                if case .fixedR(let k) = x.exitRule { tp = s.ref + Double(s.side) * k * risk }        // study: target from the signal close
                else { tp = StructEngine.orderTP(side: s.side, entry: live, sl: slR, rule: x.exitRule, ref: s.ref) }
                tp = (tp * 100).rounded() / 100
                guard Double(s.side) * (tp - live) > 0 else { structStatus[x.rawValue] = "skipped: price already beyond the target"; continue }
                let dir = s.side > 0 ? "BUY" : "SELL"
                let outcome = structExecute(x, direction: dir, entry: live, sl: slR, tp: tp, signalKey: key)
                let tpText = x.dynamicExit ? StructEngine.exitLabel(x) : String(format: "$%.2f (%@)", tp, x.tpText)   // 3.2.41: no confusing backstop price
                let plan = String(format: "[%@ %@ %@] %@ Entry: $%.2f · SL: $%.2f ($%.1f) · TP: %@ · %@ · %@",
                                  x.title.uppercased(), tag, BTConfig.tfLabel(x.tf), dir, live, slR, abs(live - slR), tpText, s.reason, outcome)
                fireSignalAlert(signal: "\(x.title.uppercased()) [\(tag)] \(dir)", timeframe: BTConfig.tfLabel(x.tf), direction: dir, price: live, plan: plan)
                structStatus[x.rawValue] = "\(dir) · \(outcome) · \(Self.nowString())"
                continue
            }
            if let o = r.open {
                let sl = o.sl.map { String(format: "%.2f", $0) } ?? "-"
                let tp = o.tp.map { String(format: "%.2f", $0) } ?? x.tpText
                structStatus[x.rawValue] = "In a \(o.side > 0 ? "BUY" : "SELL") since \(SetupLock.dubaiHM(o.signalOpen + sec)) Dubai · SL \(sl) · TP \(tp)" + (r.pendingExit ? " · exit at the next open" : "")
            } else {
                var st = "Watching \(BTConfig.tfLabel(x.tf)) · last candle \(Self.dubaiTimeString(last.time))"
                if let t = r.trades.last, let px = t.exit {
                    let p = Double(t.side) * (px - t.entry)
                    st += " · last: \(t.reason == "SIG" ? "Exit" : t.reason) " + (p < 0 ? "−$" : "+$") + String(format: "%.2f", abs(p))
                }
                structStatus[x.rawValue] = st
            }
        }
    }


    // MARK: 3.2.40 Morning setups (tags J K Q): live trading. OFF unless the card's "Allow trades" switch is ON (default OFF).
    // Same order path as every method: Power + MT5 + Auto Trade (never toggled here) + position limit + the card's backtest gate +
    // conflict check + combined same-direction cap (also enforced by the EA) + per-card lot. SL is sent with the order; there is no TP,
    // so the EA gets a far backstop (10 x the stop). The time exit is the signed CLOSE_TAG, retried once a minute for up to 1 hour.
    @Published var morningStatus: [String: String] = [:]
    private var morningPollBusy = false
    private var morningCloseTry: [String: MorningTrade.CloseTry] = [:]
    private var morningAlerted: [String: String] = [:]

    var morningTradeSetups: [WatchSetup] { WatchSetup.allCases.filter { watchOn($0) && MorningTrade.allowTrades($0) } }
    func morningPosition(_ tag: String) -> MorningTrade.Position? {
        guard let d = UserDefaults.standard.data(forKey: "morning_pos_" + tag) else { return nil }
        return try? JSONDecoder().decode(MorningTrade.Position.self, from: d)
    }
    func setMorningPosition(_ tag: String, _ p: MorningTrade.Position?) {
        if let p = p, let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: "morning_pos_" + tag) }
        else { UserDefaults.standard.removeObject(forKey: "morning_pos_" + tag) }
    }
    /// True while a morning setup may trade or a position of one still waits for its time exit.
    var morningNeedsPoll: Bool { !morningTradeSetups.isEmpty || WatchSetup.allCases.contains { morningPosition($0.tag) != nil } }

    func allowMorningTrades(_ w: WatchSetup) -> Bool { MorningTrade.allowTrades(w) }
    func setAllowMorningTrades(_ w: WatchSetup, _ on: Bool) { objectWillChange.send(); UserDefaults.standard.set(on, forKey: w.tradeKey) }
    func morningTF(_ w: WatchSetup) -> Int { MorningTrade.tf(w) }
    func setMorningTF(_ w: WatchSetup, _ tf: Int) {
        guard WatchConfig.timeframes.contains(tf) else { return }
        objectWillChange.send()
        UserDefaults.standard.set(tf, forKey: w.tfKey)
    }
    func morningLotRaw(_ w: WatchSetup) -> Double { MorningTrade.lotRaw(w) }
    func morningLotShown(_ w: WatchSetup) -> Double { MorningTrade.lot(w, connectLot: mt5LotSize) }
    func setMorningLot(_ w: WatchSetup, _ v: Double) {
        objectWillChange.send()
        UserDefaults.standard.set(min(max((v * 100).rounded() / 100, goldLotUnit), 50.0), forKey: w.lotKey)
    }
    func resetMorningLotToConnect(_ w: WatchSetup) { objectWillChange.send(); UserDefaults.standard.set(0.0, forKey: w.lotKey) }

    @MainActor
    func morningPoll() async {
        guard !morningPollBusy else { return }
        morningPollBusy = true
        defer { morningPollBusy = false }
        let now = Date().timeIntervalSince1970
        await morningExits(now: now)                       // 1) time exits first (they do not need candles)
        guard masterPowerOn else { return }
        let on = morningTradeSetups
        guard !on.isEmpty else { return }
        // the same candles the Analyze tab and the morning log use: closed XM M5 candles (no gap) + the long H1 series
        func closedXM(_ tf: Int) -> [GoldCandle]? {
            guard let raw = analyzeMT5Series[tf], raw.count >= 60 else { return nil }
            var r = raw
            let sec = Double(tf * 60)
            while let l = r.last, l.time.timeIntervalSince1970 + sec > now + 5 { r.removeLast() }
            if analyzeBlockingGap(tf: tf, bars: r) != nil { return nil }
            return r
        }
        await newStrategyLiveBarsLeaseIfDue(liveBarsTFs())
        await analyzeBackfillIfDue()
        let m5Bars = closedXM(5)
        let h1Bars = structMergedSeries([60], live: false)[60] ?? closedXM(60)
        guard let m5 = m5Bars, let h1Raw = h1Bars, m5.count > 40, h1Raw.count > 20 else {
            var missing: [Int] = []
            if m5Bars == nil { missing.append(5) }
            if h1Bars == nil { missing.append(60) }
            if !missing.isEmpty { await newStrategyRequestBarsIfDue(missing) }
            for w in on { morningStatus[w.rawValue] = "Waiting for fresh XM M5 / H1 candles (asked the EA; no signal from other prices)" }
            return
        }
        let h1 = h1Raw.filter { $0.time.timeIntervalSince1970 + 3600 <= now + 5 }
        let d = UserDefaults.standard
        for w in on {
            let tf = MorningTrade.tf(w)
            let r = WatchOnly.run(w, tf: tf, m5: m5, h1: h1)
            var side = 0, ref = 0.0, sl = 0.0, sigOpen = 0.0, endT = 0.0, note = ""
            if let p = r.pending { side = p.side; ref = p.ref; sl = p.sl; sigOpen = p.signalOpen; endT = p.endTime; note = p.note }
            else if let o = r.open { side = o.side; ref = o.entry; sl = o.sl; sigOpen = o.signalOpen; endT = o.endTime; note = o.note }
            guard side != 0 else { morningStatus[w.rawValue] = r.watching + " · " + Self.nowString(); continue }
            let key = MorningTrade.signalKey(w, tf: tf, signalOpen: sigOpen, side: side)
            guard d.string(forKey: "morning_sent_" + w.tag) != key, morningAlerted[w.rawValue] != key else { continue }
            let signalAt = sigOpen + Double(tf * 60)              // the close that gave the signal = the entry candle's open
            guard now - signalAt <= 900, now < endT else { continue }
            morningAlerted[w.rawValue] = key
            let live = newStrategyXMPrice
            guard live > 0 else { morningStatus[w.rawValue] = "no XM MT5 price yet"; continue }
            let risk = abs(ref - sl)
            guard Double(side) * (live - sl) > 0, abs(live - ref) <= max(1.0 * risk, 6) else {
                morningStatus[w.rawValue] = String(format: "skipped: XM price %.2f is too far from the signal price %.2f (stop %.2f)", live, ref, sl)
                continue
            }
            let slR = (sl * 100).rounded() / 100
            let tp = MorningTrade.orderTP(side: side, entry: live, sl: slR)
            let dir = side > 0 ? "BUY" : "SELL"
            let outcome = morningExecute(w, tf: tf, direction: dir, entry: live, sl: slR, tp: tp, signalKey: key, exitTime: endT)
            let plan = String(format: "[%@ %@ %@] %@ Entry: $%.2f · SL: $%.2f · no TP (time exit %@) · %@ · %@", w.name.uppercased(), w.tag, BTConfig.tfLabel(tf), dir, live, slR, w.exitText, note, outcome)
            fireSignalAlert(signal: "\(w.name.uppercased()) [\(w.tag)] \(dir)", timeframe: BTConfig.tfLabel(tf), direction: dir, price: live, plan: plan)
            morningStatus[w.rawValue] = "\(dir) · \(outcome) · \(Self.nowString())"
        }
    }

    /// The time exit: CLOSE_TAG for the position this app opened, once its exit time has come (also late, after a pause).
    @MainActor
    private func morningExits(now: TimeInterval) async {
        for w in WatchSetup.allCases {
            let tag = w.tag
            guard let p = morningPosition(tag) else { continue }
            guard MorningTrade.closeDue(now: now, position: p, attempt: morningCloseTry[tag]) else { continue }
            let dir = p.side > 0 ? "BUY" : "SELL"
            let accts = p.accounts.isEmpty ? structCloseAccounts(tag) : p.accounts
            var okN = 0
            for a in accts { if await sendCloseTagToEA(direction: dir, account: a, tag: tag) { okN += 1 } }
            let res = MorningTrade.closeResult(now: now, attempt: morningCloseTry[tag], accepted: okN, total: accts.count)
            morningCloseTry[tag] = res.attempt
            if res.done || res.gaveUp {
                setMorningPosition(tag, nil)
                openAutoTrades[tag] = nil
                morningCloseTry[tag] = nil
            }
            let line = "TIME EXIT \(dir) · CLOSE_TAG sent to \(okN)/\(accts.count) account(s)"
                + (res.done ? "" : (res.gaveUp ? " · GAVE UP after 1 h: close it in MT5 yourself" : " · will retry in 1 min")) + " · \(Self.nowString())"
            morningStatus[w.rawValue] = line
        }
    }

    /// Same checks as the structure strategies (MorningTrade.decide); never toggles anything.
    private func morningExecute(_ w: WatchSetup, tf: Int, direction: String, entry: Double, sl: Double, tp: Double, signalKey: String, exitTime: TimeInterval) -> String {
        let r = morningExecuteCore(w, tf: tf, direction: direction, entry: entry, sl: sl, tp: tp, signalKey: signalKey, exitTime: exitTime)
        logSignalResult(r, method: w.title, tf: BTConfig.tfLabel(tf), direction: direction, entry: entry, sl: sl, tp: tp)
        return r
    }
    private func morningExecuteCore(_ w: WatchSetup, tf: Int, direction: String, entry: Double, sl: Double, tp: Double, signalKey: String, exitTime: TimeInterval) -> String {
        let tag = w.tag
        let m = BTMethod.of(w)
        var i = MorningTrade.Inputs()
        i.allowTrades = MorningTrade.allowTrades(w)
        i.watchOn = watchOn(w)
        i.masterPower = masterPowerOn
        i.autoTrade = isAutoTradeEnabled
        i.mt5Connected = isMT5Connected
        i.alreadySent = lastExecutedTags[tag] == signalKey
        i.positionLimit = riskAllowsNewTrade(tag) ? nil : riskStatus
        i.gateBlock = backtestGateBlock(m)
        i.sameDirCap = maxSameDirClamped
        i.sameDirOpen = openAutoTrades.values.flatMap { $0 }.filter { $0.dir.uppercased().contains(direction) }.count
        if MorningTrade.decide(i) == .send { i.conflict = conflictBlock(m, tfLabel: BTConfig.tfLabel(tf), direction: direction) }
        if case .blocked(let why) = MorningTrade.decide(i) { return why }
        if let skip = maxSLSkip(entry: entry, sl: sl, tp: tp, method: m) { return skip }   // 3.2.41 Max SL / 3.2.42 Small SL
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        let plans = targetAccounts.compactMap { a -> (acct: String, lot: Double, symbol: String)? in
            let st = accountSettings(a)
            guard (st.symbol.uppercased() == want) == bridgeFeed else { return nil }
            return (acct: a, lot: MorningTrade.lot(w, connectLot: st.lot), symbol: st.symbol)
        }
        guard !plans.isEmpty else { return "SIGNAL ONLY (no matching account)" }
        let side = direction == "BUY" ? 1 : -1
        Task { @MainActor in
            await self.waitForOrderSlot()
            guard self.watchOn(w), MorningTrade.allowTrades(w), self.riskAllowsNewTrade(tag) else { return }
            var sentAccounts: [String] = []
            var first = true
            for plan in plans {
                let ok = await self.executeMT5Trade(direction: direction, entry: entry, sl: sl, tp: tp, timeframe: "\(tf)M",
                                                    volume: plan.lot, isSecondLeg: !first, account: plan.acct,
                                                    symbolOverride: plan.symbol, strategyTag: tag, layers: 1)
                first = false
                if ok { sentAccounts.append(plan.acct) }
            }
            let result: String
            if sentAccounts.isEmpty {
                result = "order not sent (see the Connect tab Last order line)"
            } else {
                self.lastExecutedTags[tag] = signalKey
                UserDefaults.standard.set(signalKey, forKey: "morning_sent_" + tag)
                MorningLog.markTraded(signalKey)                                  // the log row shows Traded instead of Watch
                self.setMorningPosition(tag, MorningTrade.Position(key: signalKey, tag: tag, side: side, exitTime: exitTime, accounts: sentAccounts))
                self.openAutoTrades[tag, default: []].append(AutoTradeTrack(
                    dir: direction, entry: entry, sl: sl, tp1: tp, tp2: tp, split: false, splitAccounts: sentAccounts,
                    time: Date().timeIntervalSince1970, maxAge: 6 * 3600, strategy: tag, layers: 1,
                    customBETrigger: 1_000_000))   // no app breakeven
                result = "AUTO-ENTRY SENT (" + sentAccounts.joined(separator: " + ") + ")"
            }
            self.morningStatus[w.rawValue] = "\(direction) · \(result) · \(Self.nowString())"
        }
        return "AUTO-ENTRY SENDING"
    }

    /// Accounts the open position of this tag went to (tracked), else every account an order of this method would go to.
    private func structCloseAccounts(_ tag: String) -> [String] {
        let tracked = Array(Set((openAutoTrades[tag] ?? []).flatMap { $0.splitAccounts })).sorted()
        if !tracked.isEmpty { return tracked }
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        return targetAccounts.filter { (accountSettings($0).symbol.uppercased() == want) == bridgeFeed }
    }

    /// Same order path as the six simple strategies: Power + MT5 + Auto Trade + position limit + backtest gate + conflict check;
    /// never toggles anything. Lot = the method's own lot (or each account's Connect lot). No breakeven.
    private func structExecute(_ x: StructStrategy, direction: String, entry: Double, sl: Double, tp: Double, signalKey: String) -> String {
        let r = structExecuteCore(x, direction: direction, entry: entry, sl: sl, tp: tp, signalKey: signalKey)
        logSignalResult(r, method: x.title, tf: "", direction: direction, entry: entry, sl: sl, tp: tp)
        return r
    }
    private func structExecuteCore(_ x: StructStrategy, direction: String, entry: Double, sl: Double, tp: Double, signalKey: String) -> String {
        let tag = x.tag
        let m = BTMethod.of(x)
        guard isAutoTradeEnabled else { return "SIGNAL ONLY (Auto Trade OFF)" }
        guard isMT5Connected else { return "SIGNAL ONLY (MT5 not connected)" }
        guard lastExecutedTags[tag] != signalKey else { return "already sent" }
        guard riskAllowsNewTrade(tag) else { return "SIGNAL ONLY (\(riskStatus))" }
        if let gate = backtestGateBlock(m) { return "SIGNAL ONLY (\(gate))" }
        if let skip = maxSLSkip(entry: entry, sl: sl, tp: tp, method: m) { return skip }   // 3.2.41 Max SL / 3.2.42 Small SL
        if let c = conflictBlock(m, tfLabel: BTConfig.tfLabel(x.tf), direction: direction) { return "SIGNAL ONLY (\(c))" }
        let bridgeFeed = usesBridgeChart
        let want = Self.streamSymbol.uppercased()
        let plans = targetAccounts.compactMap { a -> (acct: String, lot: Double, symbol: String)? in
            let st = accountSettings(a)
            guard (st.symbol.uppercased() == want) == bridgeFeed else { return nil }
            return (acct: a, lot: structLot(x, account: a), symbol: st.symbol)
        }
        guard !plans.isEmpty else { return "SIGNAL ONLY (no matching account)" }
        Task { @MainActor in
            await self.waitForOrderSlot()
            guard self.structOn(x), self.riskAllowsNewTrade(tag) else { return }
            var sentAccounts: [String] = []
            var first = true
            for plan in plans {
                let ok = await self.executeMT5Trade(direction: direction, entry: entry, sl: sl, tp: tp, timeframe: "\(x.tf)M",
                                                    volume: plan.lot, isSecondLeg: !first, account: plan.acct,
                                                    symbolOverride: plan.symbol, strategyTag: tag, layers: 1)
                first = false
                if ok { sentAccounts.append(plan.acct) }
            }
            let result: String
            if sentAccounts.isEmpty {
                result = "order not sent (see the Connect tab Last order line)"
            } else {
                self.lastExecutedTags[tag] = signalKey
                UserDefaults.standard.set(signalKey, forKey: "ss_sent_" + tag)      // the position a later flip / structure exit closes
                self.openAutoTrades[tag, default: []].append(AutoTradeTrack(
                    dir: direction, entry: entry, sl: sl, tp1: tp, tp2: tp, split: false, splitAccounts: sentAccounts,
                    time: Date().timeIntervalSince1970, maxAge: 14 * 24 * 3600, strategy: tag, layers: 1,
                    customBETrigger: 1_000_000))   // no app breakeven (the study has none)
                result = "AUTO-ENTRY SENT (" + sentAccounts.joined(separator: " + ") + ")"
            }
            self.structStatus[x.rawValue] = "\(direction) · \(result) · \(Self.nowString())"
        }
        return "AUTO-ENTRY SENDING"
    }

    /// 3.2.38 (bridge v3.44): closes this EA's open positions of one strategy tag and side on the gold symbol (exact tag match only).
    /// Signed like BREAKEVEN: id|CLOSE_TAG|side|symbol|account|ts. Returns true when the message was accepted by the relay.
    @MainActor
    func sendCloseTagToEA(direction: String, account: String, tag: String) async -> Bool {
        guard masterPowerOn, !tag.isEmpty else { return false }
        let bridgeSymbol = accountSettings(account).symbol
        let sideLabel = direction.uppercased().contains("BUY") ? "BUY" : "SELL"
        let sym = bridgeSymbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "GOLD" : bridgeSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isMT5Connected, mt5ConnectionMode == "Custom Webhook / EA" else {
            mt5ExecutionLogs.insert(MT5ExecutionLog(time: Self.nowString(), side: sideLabel, symbol: sym, lot: 0, entry: 0, sl: 0, tp: 0, status: "CLOSE_TAG: WEBHOOK MODE ONLY"), at: 0)
            return false
        }
        let cleanWebhook = normalizedWebhookURL()
        guard !cleanWebhook.isEmpty, let url = URL(string: cleanWebhook) else { return false }
        let orderId = UUID().uuidString
        let ts = Int(Date().timeIntervalSince1970)
        var body: [String: Any] = [
            "id": orderId,
            "login": mt5Login,
            "server": mt5Server,
            "action": "CLOSE_TAG",
            "side": sideLabel,
            "symbol": sym,
            "accountType": account,
            "tag": tag,
            "ts": ts
        ]
        let secret = mt5WebhookSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            let canonical = orderId + "|CLOSE_TAG|" + sideLabel + "|" + sym + "|" + account + "|" + String(ts)
            let key = SymmetricKey(data: Data(secret.utf8))
            let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: key)
            body["sig"] = mac.map { String(format: "%02x", $0) }.joined()
        }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("XAU Gold Pro Strategy Exit", forHTTPHeaderField: "Title")
        req.setValue("high", forHTTPHeaderField: "Priority")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        var ok = false
        if let (_, resp) = try? await noCacheSession.data(for: req),
           let code = (resp as? HTTPURLResponse)?.statusCode, (200...299).contains(code) { ok = true }
        mt5ExecutionLogs.insert(MT5ExecutionLog(time: Self.nowString(), side: sideLabel, symbol: sym, lot: 0, entry: 0, sl: 0, tp: 0,
                                                status: ok ? "CLOSE_TAG \(tag) SENT (strategy exit)" : "CLOSE_TAG \(tag) FAILED"), at: 0)
        return ok
    }

    // MARK: - Technical Indicators Math
    static func ema(_ data: [Double], period: Int) -> Double { GoldMath.ema(data, period: period) }

    static func emaSeries(_ data: [Double], period: Int) -> [Double] { GoldMath.emaSeries(data, period: period) }

    // SIGNALFIX: Yahoo GC=F (CMX) data is ~10 min delayed. Its last entries are the bar forming at that delayed
    // time and an unaligned "latest price" point; neither is a closed bar. Removes them (trailing entries only).
    static func closedYahooBars(_ raw: [GoldCandle], barSeconds: Double) -> [GoldCandle] {
        guard let lastStamp = raw.last?.time.timeIntervalSince1970 else { return [] }
        var bars = raw
        while let b = bars.last, b.time.timeIntervalSince1970 + barSeconds > lastStamp { bars.removeLast() }
        return bars
    }

    // SIGNALFIX: refresh the delayed history WITHOUT throwing away the live spot bars of the last minutes.
    // Result = live bars since `liveSince` + Yahoo closed bars (shifted to spot) for every other time (older bars and
    // holes, e.g. after the app slept). The shift is measured on bars both sources have (live close - Yahoo close);
    // without overlap it falls back to `fallbackBasis`. nil = no live bars yet (caller does a full load).
    static func mergeDelayedHistory(raw: [GoldCandle], current: [GoldCandle], liveSince: TimeInterval,
                                    barSeconds: Double, fallbackBasis: Double, keep: Int) -> [GoldCandle]? {
        guard liveSince > 0 else { return nil }
        let closed = closedYahooBars(raw, barSeconds: barSeconds)
        let live = current.filter { $0.time.timeIntervalSince1970 >= liveSince }
        guard !live.isEmpty, !closed.isEmpty else { return nil }
        var yahooClose: [TimeInterval: Double] = [:]
        for b in closed { yahooClose[b.time.timeIntervalSince1970] = b.close }
        let diffs = live.dropLast().compactMap { b -> Double? in
            guard let y = yahooClose[b.time.timeIntervalSince1970] else { return nil }
            return b.close - y
        }.sorted()
        let basis = diffs.isEmpty ? fallbackBasis : diffs[diffs.count / 2]
        let liveTimes = Set(live.map { $0.time.timeIntervalSince1970 })
        let lastLive = live[live.count - 1].time.timeIntervalSince1970
        let fill = closed.filter {
            let t = $0.time.timeIntervalSince1970
            return !liveTimes.contains(t) && t < lastLive
        }.map {
            GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
        }
        let merged = (fill + live).sorted { $0.time < $1.time }
        return Array(merged.suffix(keep))
    }

    // Wilder RSI
    static func rsi(_ data: [Double], period: Int) -> Double { GoldMath.rsi(data, period: period) }

    // Wilder ATR
    static func atr(_ bars: [GoldCandle], period: Int) -> Double { GoldMath.atr(bars, period: period) }

    // Wilder ADX with +DI / -DI. Returns nil when there is not enough data (never a fake value).
    static func adxFull(_ bars: [GoldCandle], period: Int) -> (adx: Double, plus: Double, minus: Double)? { GoldMath.adxFull(bars, period: period) }

    // Support / resistance: swing highs and lows of the last 200 candles, grouped into zones.
    // A zone needs at least 2 touches. Broken support/resistance keeps working as the opposite side.
    static func keyLevels(_ bars: [GoldCandle], tolerance: Double) -> [Double] { GoldMath.keyLevels(bars, tolerance: tolerance) }

    // Smart-money vote: liquidity sweep (stop-hunt + reclaim) first, then unfilled Fair Value Gap.
    static func smcVote(_ bars: [GoldCandle], atr: Double) -> (vote: String, label: String) { GoldMath.smcVote(bars, atr: atr) }

    static func vwap(_ bars: ArraySlice<GoldCandle>) -> Double { GoldMath.vwap(bars) }

    static func dubaiKillzoneStatus() -> (String, Bool) { GoldMath.dubaiKillzoneStatus(at: Date()) }

    // MARK: - 24/7 Background & Dynamic Island
    private var audioObserversAdded = false

    private func addAudioObserversIfNeeded() {
        guard !audioObserversAdded else { return }
        audioObserversAdded = true
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            if let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               AVAudioSession.InterruptionType(rawValue: raw) == .ended,
               self.keepAlive247 || self.isAutoTradeEnabled {
                self.start247BackgroundGuard()
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.audioPlayer = nil
            if self.keepAlive247 || self.isAutoTradeEnabled { self.start247BackgroundGuard() }
        }
    }

    func start247BackgroundGuard() {
        guard masterPowerOn else { return }
        addAudioObserversIfNeeded()
        if audioPlayer?.isPlaying == true { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            audioPlayer = try AVAudioPlayer(data: Self.silentWav())
            audioPlayer?.numberOfLoops = -1
            audioPlayer?.volume = 0.01
            audioPlayer?.prepareToPlay()
            audioPlayer?.play()
        } catch {}
    }

    func stop247BackgroundGuard() {
        audioPlayer?.stop()
        audioPlayer = nil
    }

    static func silentWav() -> Data {
        var d = Data()
        let sr: UInt32 = 8000, n: UInt32 = 8000, ds = n * 2, cs = 36 + ds
        d.append("RIFF".data(using: .ascii)!); d.append(withUnsafeBytes(of: cs.littleEndian) { Data($0) })
        d.append("WAVEfmt ".data(using: .ascii)!); d.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        d.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) }); d.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        d.append(withUnsafeBytes(of: sr.littleEndian) { Data($0) }); d.append(withUnsafeBytes(of: (sr * 2).littleEndian) { Data($0) })
        d.append(withUnsafeBytes(of: UInt16(2).littleEndian) { Data($0) }); d.append(withUnsafeBytes(of: UInt16(16).littleEndian) { Data($0) })
        d.append("data".data(using: .ascii)!); d.append(withUnsafeBytes(of: ds.littleEndian) { Data($0) })
        // Inaudible 25 Hz tone at ~0.15% amplitude (player volume is also very low). Pure zeros can be
        // treated as "nothing playing" and the app gets suspended.
        var samples = Data(capacity: Int(ds))
        for i in 0..<Int(n) {
            let v = Int16(48.0 * sin(2.0 * Double.pi * 25.0 * Double(i) / Double(sr)))
            samples.append(withUnsafeBytes(of: v.littleEndian) { Data($0) })
        }
        d.append(samples)
        return d
    }

    // FIX: registered once from XAUGoldProApp.init() (before launch finishes). The old handler did no work
    // and was registered in .onAppear (crash risk). Both identifiers are already in Info.plist.
    static func registerBackgroundTasks() {
        guard !bgTasksRegistered else { return }
        bgTasksRegistered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "com.rtech.xaugoldpro2.signalcheck", using: nil) { task in
            RealtimeGoldEngine.shared.handleBackgroundTask(task)
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "com.rtech.xaugoldpro2.stream", using: nil) { task in
            RealtimeGoldEngine.shared.handleBackgroundTask(task)
        }
    }

    func scheduleBackgroundRefresh() {
        guard masterPowerOn else { BGTaskScheduler.shared.cancelAllTaskRequests(); return }
        // iOS decides when these run (often 15+ min apart, less if the app is rarely opened).
        let req = BGAppRefreshTaskRequest(identifier: "com.rtech.xaugoldpro2.signalcheck")
        req.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        try? BGTaskScheduler.shared.submit(req)
        let proc = BGProcessingTaskRequest(identifier: "com.rtech.xaugoldpro2.stream")
        proc.requiresNetworkConnectivity = true
        proc.requiresExternalPower = false
        proc.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(proc)
    }

    // Background wake-up: full signal check with fresh data, then resume the live stream if iOS lets us run.
    private final class BGTaskState { var finished = false; var work: Task<Void, Never>? }

    private func handleBackgroundTask(_ task: BGTask) {
        guard masterPowerOn else { task.setTaskCompleted(success: true); return }   // power OFF: no work, no reschedule
        scheduleBackgroundRefresh()   // always queue the next one first
        let state = BGTaskState()
        let finish: @MainActor (Bool) -> Void = { ok in
            guard !state.finished else { return }   // setTaskCompleted exactly once
            state.finished = true
            task.setTaskCompleted(success: ok)
        }
        task.expirationHandler = {
            Task { @MainActor in
                state.work?.cancel()
                finish(false)
            }
        }
        Task { @MainActor in
            state.work = Task { @MainActor in
                await self.runBackgroundSignalCheck()
                finish(true)
            }
        }
    }

    @MainActor
    func runBackgroundSignalCheck() async {
        guard masterPowerOn else { return }
        if keepAlive247 || isAutoTradeEnabled { start247BackgroundGuard() }
        // 3.2.19: bridge / EA messages (AI + strategy signals, fills) are only seen by polling ntfy. Background wake-ups used to
        // skip that, so alerts that arrived while the app slept were never shown. One cursor-based poll per wake-up (iOS
        // wakes us at most every ~15 min), then local notifications are fired for what is new.
        await backfillNtfyLogs()
        if Task.isCancelled { return }
        startRealSpotPoller()                       // 1.5 s stream continues while the app stays awake
        await fetchRealXAUUSDSpotTick()
        if Task.isCancelled { return }
        if Date().timeIntervalSince1970 - lastHTFRefresh > 180 { await refreshHigherTimeframeStructure() }
        if Task.isCancelled { return }
        // Gap-free real history, then the normal signal evaluation (same rules, same freshness check).
        // A signal found here goes through the usual alert + autoExecute -> existing webhook path.
        await loadHistoricalCandlesAnchoredToSpot()
        if Task.isCancelled { return }
        if scalpMode {
            await refreshScalpStructure()
            await loadScalpHistory()
        }
        if sniperMode && !usesBridgeChart {
            await loadSniperHistory()
        }
        if isMT5Connected && mt5ConnectionMode != "Custom Webhook / EA" {
            await refreshMT5AccountAndPositions()
        }
        if isIslandActive || autoDynamicIsland { startOrUpdateDynamicIsland() }
    }

    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] _, _ in
            self?.refreshNotificationStatus()
        }
    }

    /// 3.2.19: iOS silently drops every alert when notifications are denied for the app. Surface that on the Signals tab.
    @Published var notificationsDenied: Bool = false
    func refreshNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let denied = settings.authorizationStatus == .denied
            DispatchQueue.main.async { self?.notificationsDenied = denied }
        }
    }

    func startOrUpdateDynamicIsland() {
        guard masterPowerOn else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        if currentActivity == nil {
            currentActivity = Activity<GoldSignalAttributes>.activities.first
        }

        let goldPrice = displayPrice > 0 ? displayPrice : (bidPrice > 0 ? bidPrice : spotPrice)
        if goldPrice > 0 { AppGroup.setPrice(goldPrice, for: "GOLD") }

        var symbol = AppGroup.focusPair
        var price: Double
        if AppGroup.isGoldSymbol(symbol) {
            price = goldPrice
            symbol = "GOLD"
        } else if AppGroup.price(for: symbol) > 0 {
            price = AppGroup.price(for: symbol)
        } else {
            symbol = "GOLD"
            price = goldPrice
        }

        let priceText = (price > 0 && price.isFinite) ? String(format: "%.2f", price) : "—"
        let signalText: String
        if AppGroup.isGoldSymbol(symbol) {
            signalText = "\(symbol) [\(activeSignalTimeframe)] \(overallSignal)"
        } else {
            signalText = "\(symbol) LIVE"
        }
        let state = GoldSignalAttributes.ContentState(
            spotPrice: priceText,
            paxgPrice: String(format: "%.2f", bidPrice > 0 ? bidPrice : paxgPrice),
            signal: signalText,
            summary: AppGroup.isGoldSymbol(symbol) ? tradePlanText : "\(symbol) \(priceText)",
            updatedAt: Self.nowString(),
            symbol: symbol
        )

        if let active = currentActivity {
            Task { await active.update(ActivityContent(state: state, staleDate: nil)) }
            isIslandActive = true
            islandStatus = "Pinned to Dynamic Island"
            return
        }
        do {
            currentActivity = try Activity.request(
                attributes: GoldSignalAttributes(pairName: symbol),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            isIslandActive = true
            islandStatus = "Pinned to Dynamic Island"
        } catch {
            if let existing = Activity<GoldSignalAttributes>.activities.first {
                currentActivity = existing
                Task { await existing.update(ActivityContent(state: state, staleDate: nil)) }
                isIslandActive = true
                islandStatus = "Pinned to Dynamic Island"
            } else {
                islandStatus = "Dynamic Island unavailable"
            }
        }
    }

    func stopDynamicIsland() {
        Task {
            for a in Activity<GoldSignalAttributes>.activities {
                await a.end(nil, dismissalPolicy: .immediate)
            }
            await MainActor.run {
                self.currentActivity = nil
                self.isIslandActive = false
                self.islandStatus = ""
            }
        }
    }

    static func nowString() -> String {
        FastFmt.f("HH:mm:ss", locale: "en_GB").string(from: Date())
    }
}

struct MainTerminalView: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject private var pairsStore = PairsStore.shared
    @StateObject private var quotes = PairQuotes()
    @State private var tab: Int = MainTerminalView.snapshotTabIndex()

    private static func snapshotTabIndex() -> Int {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--fx-snapshot-tab") {
            let j = args.index(after: i)
            if j < args.endIndex, let n = Int(args[j]), (0...8).contains(n) {
                return n
            }
        }
        return 0
    }

    var body: some View {
        ZStack {
            ThemedScreenBackground().ignoresSafeArea()

            if let webView = engine.sharedChartWebView {
                PersistentWebViewContainer(webView: webView)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
            }

            // 4.9.0 smooth scrolling: only the open tab is built. Before, all 7 tabs were kept on screen (hidden) and every
            // engine update (each 1.5 s price tick) redrew all 7, so every tab lagged. Trading runs in the engine, not in the tabs.
            ZStack {
                switch tab {
                case 0: MarketTabView(engine: engine, tab: $tab, store: pairsStore, quotes: quotes)
                case 1: TradingViewLiveChartTab(engine: engine, store: pairsStore)
                case 2: RealtimeSignalsTab(engine: engine)
                case 3: MT5ConnectTab(engine: engine, store: pairsStore)
                case 4: ProStrategiesTab(engine: engine)
                case 5: AnalyzeTab(engine: engine, isActive: true)     // 3.2.29: Analyze tab
                case 8: AgainstTab(engine: engine)                      // 4.19.0
                case 7: NewsTab(engine: engine)                         // 4.16.0: high-impact news
                default: BacktestTab(engine: engine)                    // 3.2.34: daily backtest + green gates
                }
            }
            .tint(Theme.accent)
        }
        .background {
            ZStack {
                ThemedScreenBackground()
                FXSystemBackgroundPaint().frame(width: 0, height: 0)
            }
            .ignoresSafeArea()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FloatingTabBar(selection: $tab, items: [
                (icon: "dollarsign.circle.fill", label: "Market"),
                (icon: "chart.xyaxis.line", label: "Chart"),
                (icon: "bolt.badge.a.fill", label: "Signals"),
                (icon: "link.circle.fill", label: "Connect"),
                (icon: "scope", label: "Pro"),
                (icon: "chart.bar.xaxis", label: "Analyze"),
                (icon: "clock.arrow.circlepath", label: "Backtest"),
                (icon: "newspaper.fill", label: "News"),
                (icon: "arrow.left.arrow.right", label: "Against")
            ])
        }
        .onAppear {
            Theme.applyChrome()
            quotes.start(pairs: pairsStore.goldPairs)
            if !PairsStore.isGoldMT5Symbol(engine.mt5Symbol) {
                engine.setSymbol("GOLD")
            }
            engine.sharedChartWebView?.backgroundColor = Theme.webViewBG
        }
        .onChange(of: tab) { _, _ in
            Theme.applyChrome()
        }
        .onChange(of: pairsStore.pairs) { _, newPairs in
            quotes.updatePairs(newPairs.filter { PairConfig.isGoldCard($0) || PairsStore.isGoldMT5Symbol($0.symbol) || PairsStore.isGoldMT5Symbol($0.brokerSymbol) })
            Task { await quotes.refresh() }
        }
        .onChange(of: quotes.quotes) { _, newQuotes in
            for (sym, q) in newQuotes where q.price > 0 {
                AppGroup.setPrice(q.price, for: sym)
            }
            if engine.isIslandActive || engine.autoDynamicIsland {
                engine.startOrUpdateDynamicIsland()
            }
        }
    }
}

struct MarketTabView: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @Binding var tab: Int
    @ObservedObject var store: PairsStore
    @ObservedObject var quotes: PairQuotes
    @AppStorage("market_focus_pair") private var focusPair: String = "GOLD"

    private var focusedPair: PairConfig? {
        store.goldPairs.first { $0.symbol == focusPair } ?? store.goldPairs.first
    }

    private var focusIsGold: Bool {
        if let p = focusedPair { return PairMarket.isGoldPair(p) }
        return true
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    pairSwitcher
                    allPairsTicker

                    if !engine.goldTradingEnabled {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Gold trading is OFF")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Text("Gold Strategy auto and \(engine.eaWatcherName) are both off, so no new gold trades will open on GOLD, GOLDmicro, XAUUSD or any gold suffix. Existing gold positions are still managed.")
                                .font(.caption)
                                .foregroundColor(.gray)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .glassCard()
                    }

                    if !focusIsGold, let pair = focusedPair, let q = displayedQuote(for: pair), q.price > 0 {
                        nonGoldHero(pair: pair, quote: q)
                    } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(engine.feedTitle)
                                .font(.caption.bold())
                                .foregroundColor(.yellow)
                            Spacer()
                            let badgeColor: Color = engine.liveBadgeIsLive ? .green : (engine.liveBadgeText == "MARKET CLOSED" ? .gray : .orange)
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(badgeColor)
                                    .frame(width: 7, height: 7)
                                Text(engine.liveBadgeText)
                                    .font(.caption2.bold().monospacedDigit())
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .foregroundColor(badgeColor)
                            .glassChip(tint: badgeColor.opacity(0.45))
                        }

                        Text(engine.displayPrice > 0 ? String(format: "$%.2f", engine.displayPrice) : (engine.usesBridgeChart ? "Waiting for MT5…" : "Connecting..."))
                            .font(.system(size: 42, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundColor(engine.liveBadgeIsLive ? .white : .gray)

                        HStack {
                            if engine.usesBridgeChart && !engine.showsStreamPrice {
                                Text("Waiting for GOLD24-7 data from MT5 bridge")
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            } else if engine.showsStreamPrice {
                                Text(String(format: "XM GOLD24-7 BID: $%.2f · ASK: $%.2f", engine.displayBid, engine.displayAsk))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.gray)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            } else if engine.bidPrice > 0 && engine.askPrice > 0 {
                                Text(String(format: "BID: $%.2f · ASK: $%.2f (Adj %+.2f)", engine.bidPrice, engine.askPrice, engine.spotSpread))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.gray)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            } else {
                                Text(String(format: "SPOT FEED (Adj %+.2f)", engine.spotSpread))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.gray)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                Button("-0.5") { engine.adjustSpread(by: -0.5) }
                                    .buttonStyle(.plain)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .glassChip()
                                Button("+0.5") { engine.adjustSpread(by: 0.5) }
                                    .buttonStyle(.plain)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .glassChip()
                            }
                            .foregroundColor(.yellow)
                        }

                        Divider().background(Color.white.opacity(0.08))

                        HStack {
                            VStack(alignment: .leading) {
                                Text("HIGH").font(.caption2).foregroundColor(.gray)
                                Text(String(format: "$%.2f", engine.sessionHigh)).font(.caption.bold().monospacedDigit()).foregroundColor(.green)
                            }
                            Spacer()
                            VStack(alignment: .center) {
                                Text("1H: \(engine.h1TrendBias) · 30M: \(engine.m30ConfirmBias)").font(.caption2).foregroundColor(.gray)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                Text("\(engine.buyVotes) BUY · \(engine.sellVotes) SELL (\(engine.activeSignalTimeframe))").font(.caption.bold()).foregroundColor(.yellow)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text("LOW").font(.caption2).foregroundColor(.gray)
                                Text(String(format: "$%.2f", engine.sessionLow)).font(.caption.bold().monospacedDigit()).foregroundColor(.red)
                            }
                        }
                    }
                    .padding()
                    .glassCard()
                    } // gold hero when focused (or fallback)


                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(engine.signalBlockReason == nil && engine.activeRulesCount > 0
                                 ? "MULTI-TF SIGNAL (\(engine.requiredVotesCount)/\(engine.activeRulesCount) ACTIVE)" : "MULTI-TF SIGNAL")
                                .font(.caption.bold())
                                .foregroundColor(.gray)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text(engine.activeSignalTimeframe)
                                .font(.caption2.bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .foregroundColor(.yellow)
                                .glassChip(tint: Color.yellow.opacity(0.35))
                            Spacer()
                            Button("Configure Rules →") { tab = 2 }
                                .font(.caption.bold())
                                .foregroundColor(.yellow)
                        }

                        if let blocked = engine.signalBlockText {
                            Text(blocked)
                                .font(.title3.bold())
                                .foregroundColor(.gray)
                        } else {
                            Text(engine.overallSignal)
                                .font(.title.bold())
                                .foregroundColor(engine.overallSignal.hasPrefix("BUY") ? .green : (engine.overallSignal.hasPrefix("SELL") ? .red : .yellow))
                                .lineLimit(2)
                                .minimumScaleFactor(0.6)
                        }

                        if engine.liveEntry > 0 && engine.signalBlockReason == nil {
                            HStack(spacing: 8) {
                                LevelPill(title: "ENTRY", value: engine.liveEntry, color: .white)
                                LevelPill(title: "STOP LOSS", value: engine.liveSL, color: .red)
                                LevelPill(title: "TP 1", value: engine.liveTP1, color: .green)
                                LevelPill(title: "TP 2", value: engine.liveTP2, color: .green)
                            }
                        }

                        Button {
                            tab = 3
                        } label: {
                            HStack {
                                Circle()
                                    .fill(engine.isAutoTradeEnabled ? Color.green : (engine.isMT5Connected ? Color.yellow : Color.gray))
                                    .frame(width: 8, height: 8)
                                Text(engine.isAutoTradeEnabled ? "MT5 Auto-Trade RUNNING · \(engine.runSummary)" : (engine.isMT5Connected ? "MT5 Connected · Tap to Start Trade" : "Connect MetaTrader 5 →"))
                                    .font(.caption.bold())
                                    .foregroundColor(engine.isAutoTradeEnabled ? .green : .yellow)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassCard(radius: 10)
                        }
                    }
                    .padding()
                    .glassCard()


                    VStack(spacing: 14) {
                        Toggle(isOn: $engine.keepAlive247) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Always Run 24/7 in Background")
                                    .font(.headline)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Keeps the app awake when minimized so signals & auto trade keep running while the market is open (no signals while gold is closed; GOLD24-7 needs MT5 running)")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .tint(.green)
                        .onChange(of: engine.keepAlive247) { _, on in
                            if on { engine.start247BackgroundGuard() } else { engine.stop247BackgroundGuard() }
                        }

                        Divider().background(Color.white.opacity(0.08))

                        Toggle(isOn: $engine.autoDynamicIsland) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Dynamic Island on Minimize")
                                    .font(.headline)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Pins live spot price & signal pill to Dynamic Island")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .tint(.yellow)

                        Divider().background(Color.white.opacity(0.08))

                        Toggle(isOn: $engine.tradeAlertsEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Trade Alerts")
                                    .font(.headline)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Notify when a trade is filled — AI or Strategy — with the pair, direction, price, SL, TP and lot. Signal alerts are unchanged.")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .tint(.yellow)

                        HStack(spacing: 10) {
                            Button(action: { engine.startOrUpdateDynamicIsland() }) {
                                Label("Pin to Dynamic Island", systemImage: "platter.filled.top.iphone")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .glassProminentButton(tint: .yellow)
                            .foregroundColor(.black)
                            if engine.isIslandActive {
                                Button("Stop") { engine.stopDynamicIsland() }
                                    .font(.subheadline.bold())
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .glassButton()
                                    .foregroundColor(.red)
                            }
                        }
                    }
                    .padding()
                    .glassCard()

                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .glassCardGroup()
            }
            .tabScrollClearance()
            .fxNavyScroll()
            .refreshable {
                await engine.forceRefreshAll()
            }
            .navigationTitle("Market Overview")
            .fxLargeTitle()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    MasterPowerButton(engine: engine, header: true)
                }
            }
            .onChange(of: focusPair) { _, newValue in
                AppGroup.setFocusPair(newValue)
                if engine.isIslandActive || engine.autoDynamicIsland {
                    engine.startOrUpdateDynamicIsland()
                }
            }
            .onAppear { AppGroup.setFocusPair(focusPair) }
        }
        .fxThemedCanvas()
    }

    private func displayedQuote(for pair: PairConfig) -> PairQuote? {
        if PairMarket.usesBrokerPrice(pair) {
            return engine.quoteForPair(pair) ?? quotes.quote(for: pair.symbol)
        }
        return quotes.quote(for: pair.symbol)
    }

    private var pairSwitcher: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.goldPairs) { pair in
                    Button(pair.symbol) { focusPair = pair.symbol }
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundColor(focusPair == pair.symbol ? .black : .white)
                        .glassChip(selected: focusPair == pair.symbol)
                }
            }
            .glassCardGroup()
        }
    }

    private var allPairsTicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(store.goldPairs) { pair in
                let gold = PairMarket.isGoldPair(pair)
                let q = displayedQuote(for: pair)
                let price = gold ? engine.displayPrice : (q?.price ?? 0)
                let pct = gold ? nil : q?.changePct
                HStack {
                    Text(pair.symbol)
                        .font(.caption.bold())
                        .foregroundColor(.white)
                    if !gold, let src = q?.source, !src.isEmpty {
                        Text(q?.isIndex == true ? "INDEX" : src)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Theme.muted)
                            .lineLimit(1)
                    }
                    Spacer()
                    if price > 0 {
                        Text(Self.priceText(price, gold: gold))
                            .font(.caption.bold().monospacedDigit())
                            .foregroundColor(.white)
                        if let pct {
                            Text(String(format: "%+.2f%%", pct))
                                .font(.caption.bold().monospacedDigit())
                                .foregroundColor(pct >= 0 ? Theme.up : Theme.down)
                        }
                    } else {
                        Text(gold ? (engine.usesBridgeChart ? "Waiting…" : "Connecting…") : (PairMarket.usesBrokerPrice(pair) ? "Waiting for MT5…" : "—"))
                            .font(.caption)
                            .foregroundColor(Theme.muted)
                    }
                }
            }
        }
        .padding(14)
        .glassCard()
    }

    private func nonGoldHero(pair: PairConfig, quote: PairQuote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(pair.symbol)
                    .font(.caption.bold())
                    .foregroundColor(.yellow)
                Spacer()
                if quote.isIndex {
                    Text("INDEX")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundColor(.orange)
                        .glassChip(tint: Color.orange.opacity(0.45))
                }
            }
            Text(Self.priceText(quote.price, gold: false))
                .font(.system(size: 42, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundColor(.white)
            HStack(spacing: 10) {
                if let abs = quote.changeAbs, let pct = quote.changePct {
                    Text(String(format: "%+.2f  %+.2f%%", abs, pct))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundColor(pct >= 0 ? Theme.up : Theme.down)
                }
                Spacer()
            }
            Text(quote.source)
                .font(.caption)
                .foregroundColor(Theme.muted)
        }
        .padding()
        .glassCard()
    }

    private static func priceText(_ price: Double, gold: Bool) -> String {
        if gold { return String(format: "$%.2f", price) }
        if price >= 1000 { return String(format: "%.2f", price) }
        if price >= 100 { return String(format: "%.2f", price) }
        return String(format: "%.2f", price)
    }
}

struct LevelPill: View {
    let title: String
    let value: Double
    let color: Color

    var body: some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.gray)
            Text(String(format: "%.2f", value))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .glassCard(radius: 8)
    }
}

struct TradingViewLiveChartTab: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject var store: PairsStore
    @AppStorage("chart_focus_pair") private var focusPair: String = "GOLD"
    let timeframes = [("5M", "5"), ("15M", "15"), ("30M", "30")]

    private var focusedPair: PairConfig? {
        store.goldPairs.first { $0.symbol == focusPair } ?? store.goldPairs.first
    }

    private var focusIsGold: Bool {
        if let p = focusedPair { return PairMarket.isGoldPair(p) }
        return true
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.goldPairs) { pair in
                            Button(pair.symbol) { focusPair = pair.symbol }
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .foregroundColor(focusPair == pair.symbol ? .black : .white)
                                .glassChip(selected: focusPair == pair.symbol)
                        }
                    }
                }
                .padding(.horizontal, 16)

                HStack(spacing: 8) {
                    ForEach(timeframes, id: \.1) { label, tvCode in
                        Button(label) {
                            engine.switchTimeframe(tvCode)
                        }
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundColor(engine.selectedTimeframe == tvCode ? .black : .white)
                        .glassChip(selected: engine.selectedTimeframe == tvCode)
                    }
                }
                .padding(.horizontal, 16)

                if focusIsGold && !engine.masterPowerOn {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "power").font(.largeTitle).foregroundColor(.red)
                        Text("POWER OFF").font(.headline.bold()).foregroundColor(.red)
                        Text("Turn power ON (Connect tab) to load the chart.").font(.caption).foregroundColor(.gray)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else if focusIsGold && engine.usesBridgeChart {
                    BridgeGoldChartView(engine: engine)
                        .padding(.horizontal, 16)
                } else if focusIsGold, let webView = engine.sharedChartWebView {
                    PositionLevelsStrip(engine: engine)
                    PersistentWebViewContainer(webView: webView)
                        .ignoresSafeArea(edges: .bottom)
                        .padding(.horizontal, 16)
                } else if let pair = focusedPair {
                    TradingViewWidgetView(
                        symbol: PairMarket.tradingViewSymbol(pairSymbol: pair.symbol, brokerSymbol: pair.brokerSymbol),
                        interval: engine.selectedTimeframe
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 16)
                }
            }
            .glassCardGroup()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fxNavyFill()
            .navigationTitle(chartTitle)
            .fxLargeTitle()
        }
        .fxThemedCanvas()
    }

    private var chartTitle: String {
        if focusIsGold {
            return engine.usesBridgeChart ? "XM GOLD24-7" : "TradingView XAU/USD"
        }
        if let pair = focusedPair { return pair.symbol }
        return "Chart"
    }
}

// Open position as a compact strip above the TradingView chart (GOLD / GOLDmicro). The free TradingView embed has no
// API to draw on its chart (drawings need TradingView's licensed Charting Library), so the levels are shown here.
struct PositionLevelsStrip: View {
    @ObservedObject var engine: RealtimeGoldEngine

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            VStack(spacing: 4) {
                ForEach(engine.chartPositions) { p in
                    row(p)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ p: RealtimeGoldEngine.ChartPosition) -> some View {
                let now = engine.displayPrice
                let isBuy = p.dir == "BUY"
                let pnl = (now > 0 ? (isBuy ? now - p.entry : p.entry - now) : 0) * Double(max(p.layers, 1))   // summed over layers
                return HStack(spacing: 6) {
                    Text(p.label + " " + p.dir)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(isBuy ? Color.green : Color.red)
                        .foregroundColor(.black)
                        .cornerRadius(4)
                    levelText("ENTRY", p.entry, .white)
                    levelText(p.beMoved ? "SL (BE)" : "SL", p.sl, .red)
                    levelText("TP", p.tp1, .green)
                    if abs(p.tp2 - p.tp1) > 0.009 { levelText("TP2", p.tp2, .green) }
                    Spacer(minLength: 0)
                    if now > 0 {
                        Text(String(format: "%+.2f", pnl))
                            .font(.caption.bold().monospacedDigit())
                            .foregroundColor(pnl >= 0 ? .green : .red)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.06))
                .cornerRadius(8)
                .padding(.horizontal)
    }

    private func levelText(_ title: String, _ value: Double, _ color: Color) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 8, weight: .bold)).foregroundColor(.gray)
            Text(value > 0 ? String(format: "%.2f", value) : "--").font(.caption2.bold().monospacedDigit()).foregroundColor(color)
        }
    }
}

// Native candlestick chart of XM GOLD24-7 streamed by the MT5 bridge: real 5M / 15M / 30M bars for the selected
// timeframe button (+ forming bar from the live bid). An old bridge without the signal feed shows 1M bars.
// Gestures: drag = scroll back through history, pinch = zoom (number of candles), double-tap = back to latest.
// An open trade is drawn like TradingView's position tool (entry line, red SL zone, green TP zone, price tags).
struct BridgeGoldChartView: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var visibleBars: Double = 60
    @State private var pinchBase: Double = 60
    @State private var scrollX: Date = Date()           // left edge of the visible window
    @State private var autoScrollX: Date = Date()       // last left edge set by "follow latest"
    @State private var followLatest = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            VStack(alignment: .leading, spacing: 6) {
                let hasTF = (engine.bridgeSeries[engine.bridgeEntryTF]?.isEmpty == false)
                HStack {
                    Text("XM GOLD24-7 · \(hasTF ? engine.selectedTimeframeLabel : "1M") · " + (engine.bridgePriceFresh ? "live from MT5" : "waiting for MT5"))
                        .font(.caption.bold())
                        .foregroundColor(engine.bridgePriceFresh ? .yellow : .orange)
                    Spacer()
                    if engine.showsStreamPrice {
                        Text(String(format: "BID %.2f · ASK %.2f", engine.streamBid, engine.streamAsk))
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.gray)
                    }
                }
                let bars = engine.bridgeChartBars
                if bars.count >= 2, let firstBar = bars.first, let lastBar = bars.last {
                    let tfSec: Double = hasTF ? Double(engine.bridgeEntryTF * 60) : 60
                    let length = visibleBars * tfSec
                    let latestLeft = max(lastBar.time.addingTimeInterval(-(visibleBars - 3) * tfSec), firstBar.time)
                    let left = followLatest ? latestLeft : scrollX
                    let right = left.addingTimeInterval(length)
                    let shown = bars.filter { $0.time >= left && $0.time <= right }
                    let vis = shown.count >= 2 ? shown : Array(bars.suffix(Int(visibleBars)))
                    let bid = engine.bridgePriceFresh ? engine.streamBid : 0
                    let positions = engine.chartPositions
                    let yRange = Self.priceRange(vis, positions: positions, bid: bid)
                    let xEnd = lastBar.time.addingTimeInterval(tfSec * 4)
                    let fallbackStart = max(lastBar.time.addingTimeInterval(-20 * tfSec), firstBar.time)
                    chart(bars: bars, positions: positions, bid: bid, firstTime: firstBar.time, fallbackStart: fallbackStart, xEnd: xEnd)
                    .chartXScale(domain: firstBar.time...xEnd)
                    .chartYScale(domain: yRange)
                    .chartScrollableAxes(.horizontal)
                    .chartXVisibleDomain(length: length)
                    .chartScrollPosition(x: $scrollX)
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                    .chartYAxis { AxisMarks(position: .trailing) }
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { v in
                                visibleBars = min(max(pinchBase / Double(v.magnification), 15), 300)
                            }
                            .onEnded { _ in pinchBase = visibleBars }
                    )
                    .onTapGesture(count: 2) {
                        visibleBars = 60
                        pinchBase = 60
                        followLatest = true
                        autoScrollX = latestLeft
                        scrollX = latestLeft
                    }
                    .onAppear { if followLatest { autoScrollX = latestLeft; scrollX = latestLeft } }
                    .onChange(of: latestLeft) { _, newLeft in
                        if followLatest { autoScrollX = newLeft; scrollX = newLeft }
                    }
                    .onChange(of: scrollX) { _, newX in
                        // the user dragged the chart away from the latest candles: stop following
                        if newX.timeIntervalSince(autoScrollX) < -tfSec * 0.5 { followLatest = false }
                    }
                    Text(followLatest ? "Pinch = zoom · drag = history · double-tap = latest"
                                      : "Viewing history · double-tap to go back to the latest candle")
                        .font(.caption2)
                        .foregroundColor(.gray)
                    if !engine.bridgePriceFresh {
                        Text("Waiting for GOLD24-7 data from MT5 bridge (showing the last bars received).")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }
                } else {
                    VStack(spacing: 10) {
                        Spacer()
                        ProgressView().tint(.yellow)
                        Text("Waiting for GOLD24-7 data from MT5 bridge…")
                            .font(.subheadline)
                            .foregroundColor(.gray)
                        Text("MT5 must be running with the new bridge EA (InpStreamPrices = true, InpSignalFeed = true).")
                            .font(.caption2)
                            .foregroundColor(.gray.opacity(0.7))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    static func priceRange(_ vis: [GoldCandle], positions: [RealtimeGoldEngine.ChartPosition], bid: Double) -> ClosedRange<Double> {
        var lo = vis.map(\.low).min() ?? 0
        var hi = vis.map(\.high).max() ?? 1
        var extra: [Double] = bid > 0 ? [bid] : []
        for p in positions { extra += [p.entry, p.sl, p.tp1, p.tp2].filter { $0 > 0 } }
        for v in extra { lo = min(lo, v); hi = max(hi, v) }
        let pad = max((hi - lo) * 0.05, 0.5)
        return (lo - pad)...(hi + pad)
    }

    private func chart(bars: [GoldCandle], positions: [RealtimeGoldEngine.ChartPosition], bid: Double, firstTime: Date, fallbackStart: Date, xEnd: Date) -> some View {
        Chart {
            ForEach(positions) { p in
                positionZones(p, zoneStart: max(p.time ?? fallbackStart, firstTime), xEnd: xEnd)
            }
            candleMarks(bars)
            ForEach(positions) { p in
                positionLines(p)
            }
            bidLine(bid)
        }
    }

    @ChartContentBuilder
    private func candleMarks(_ bars: [GoldCandle]) -> some ChartContent {
        ForEach(bars) { c in
            RuleMark(x: .value("Time", c.time),
                     yStart: .value("Low", c.low), yEnd: .value("High", c.high))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(c.close >= c.open ? Color.green : Color.red)
            RectangleMark(x: .value("Time", c.time),
                          yStart: .value("Open", c.open),
                          yEnd: .value("Close", abs(c.close - c.open) < 0.01 ? c.open + 0.01 : c.close),
                          width: .fixed(3))
                .foregroundStyle(c.close >= c.open ? Color.green : Color.red)
        }
    }

    // position tool: red zone entry -> SL, green zone entry -> TP
    @ChartContentBuilder
    private func positionZones(_ pos: RealtimeGoldEngine.ChartPosition?, zoneStart: Date, xEnd: Date) -> some ChartContent {
        if let p = pos, p.sl > 0, abs(p.sl - p.entry) > 0.009 {
            RectangleMark(xStart: .value("From", zoneStart), xEnd: .value("To", xEnd),
                          yStart: .value("Entry", p.entry), yEnd: .value("SL", p.sl))
                .foregroundStyle(Color.red.opacity(0.22))
        }
        if let p = pos, p.tp2 > 0 {
            RectangleMark(xStart: .value("From", zoneStart), xEnd: .value("To", xEnd),
                          yStart: .value("Entry", p.entry), yEnd: .value("TP", p.tp2))
                .foregroundStyle(Color.green.opacity(0.18))
        }
    }

    @ChartContentBuilder
    private func positionLines(_ pos: RealtimeGoldEngine.ChartPosition?) -> some ChartContent {
        if let p = pos {
            levelLine(p.entry, p.label + " " + p.dir + " " + String(format: "%.2f", p.entry), .white)
        }
        if let p = pos, p.sl > 0, abs(p.sl - p.entry) > 0.009 {
            levelLine(p.sl, p.label + " SL " + String(format: "%.2f", p.sl), .red)
        }
        if let p = pos, p.tp1 > 0 {
            levelLine(p.tp1, p.label + (abs(p.tp2 - p.tp1) > 0.009 ? " TP1 " : " TP ") + String(format: "%.2f", p.tp1), .green)
        }
        if let p = pos, p.tp2 > 0, abs(p.tp2 - p.tp1) > 0.009 {
            levelLine(p.tp2, p.label + " TP2 " + String(format: "%.2f", p.tp2), .green)
        }
    }

    // current BID line with its price on the right, like MT5
    @ChartContentBuilder
    private func bidLine(_ bid: Double) -> some ChartContent {
        if bid > 0 {
            RuleMark(y: .value("Bid", bid))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(Color.yellow)
                .annotation(position: .overlay, alignment: .trailing) {
                    priceTag(String(format: "%.2f", bid), .yellow)
                }
        }
    }

    private func levelLine(_ y: Double, _ label: String, _ color: Color) -> some ChartContent {
        RuleMark(y: .value("Level", y))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .foregroundStyle(color)
            .annotation(position: .overlay, alignment: .trailing) {
                priceTag(label, color)
            }
    }

    private func priceTag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.bold().monospacedDigit())
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(color)
            .foregroundColor(.black)
            .cornerRadius(3)
    }
}

struct PersistentWebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = Theme.webViewBG
        attach(webView, to: container)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if webView.superview !== uiView {
            attach(webView, to: uiView)
        }
    }

    private func attach(_ webView: WKWebView, to container: UIView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}

/// 3.2.39: order tags of removed strategies (Normal N, Bounce B, Sniper P, Layers L / F, Pro X, Level Bounce G,
/// RSI cross I, EMA Trend T, Structure 30M 2). The app never sends them, whatever is saved.
let removedStrategyTags: Set<String> = ["N", "B", "P", "L", "F", "X", "G"]   // 4.0.0: I and T are reused by the Backtest Picks (Momentum Thrust, Pullback Scalp); 4.4.0: 2 = Asia Sweep

struct RealtimeSignalsTab: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var showClearSignalLog = false
    let timeframes = [("5M", "5"), ("15M", "15"), ("30M", "30")]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !engine.settingsMigrationNote.isEmpty {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "info.circle.fill").foregroundColor(.yellow)
                            Text(engine.settingsMigrationNote)
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 6)
                            Button("OK") { engine.dismissSettingsMigrationNote() }
                                .font(.caption.bold())
                                .foregroundColor(.yellow)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.yellow.opacity(0.14)))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.yellow.opacity(0.5), lineWidth: 1))
                    }
                    EarlyLockSwitch(engine: engine).padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()      // 4.20.0
                    Text("TRADING MODE")
                        .font(.caption.bold())
                        .foregroundColor(.gray)
                    Text("3.2.39: Normal, Bounce, Layers, Sniper and Level Bounce were removed. The modes below start OFF. A strategy that is ON places gold orders only while Auto Trade runs (Connect tab, Start Trade); otherwise it only alerts. With all OFF nothing here trades or alerts. The Pro tab and the \(engine.eaWatcherName) run on their own.")
                        .font(.caption2)
                        .foregroundColor(.gray)

                    modeCard(
                        title: engine.scalpMode ? "SCALPING ON" : "SCALPING OFF",
                        on: engine.scalpMode,
                        caption: engine.scalpMode
                            ? "Scalping ON (tag S): 15M trend · 5M confirm · \(engine.scalpTFLabel) entry, small ATR-based SL and fixed TP. It trades on its own (Normal and Bounce were removed in 3.2.39); orders still pass the backtest gate, the Max SL cap and the position limit."
                            : "Turn on for fast scalping (15M trend · 5M confirm · \(engine.scalpTFLabel) entry, small ATR-based SL and fixed TP).",
                        gate: .scalp
                    ) {
                        Toggle(isOn: Binding(get: { engine.scalpMode }, set: { engine.setScalpMode($0) })) {
                            EmptyView()
                        }
                        .labelsHidden()
                        .tint(.yellow)
                    } extras: {
                        if engine.scalpMode {
                            SettingToggleRow(label: "Only scalp London / NY (Dubai 11:00-21:59)", isOn: $engine.scalpSessionOnly)
                            SettingToggleRow(label: "Also trade AGAINST the trend (both directions)", isOn: $engine.scalpCounterTrend)
                            if engine.scalpCounterTrend {
                                Text("The 15M trend and 5M confirm rules stop voting and stop blocking, so Scalping buys and sells on the fast 1M rules alone (EMA 9/21, RSI, MACD, 3-bar breakout). Counter-trend and no-filter scalps lost in the backtest (profit factor 0.54-0.64), so use DEMO first.")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            SettingStepperRow("Rules that must agree (of 6): \(min(max(engine.scalpMinVotes, 3), 6))", value: $engine.scalpMinVotes, in: 3...6)
                            if engine.scalpMinVotes < 6 {
                                Text("Fast scalp: fewer rules = more signals but weaker ones. In the backtest 5 of 6 already lost money; use on DEMO first.")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                            }
                            SettingToggleRow(label: "Small fixed SL / TP (instead of 3 x ATR, 3R)", isOn: $engine.scalpSmallMode)
                            if engine.scalpSmallMode {
                                SettingStepperRow("Scalp SL: $\(String(format: "%.1f", engine.scalpSmallSL))", value: $engine.scalpSmallSL, in: 1.5...20, step: 0.5)
                                SettingStepperRow("Scalp TP: $\(String(format: "%.1f", engine.scalpSmallTP))", value: $engine.scalpSmallTP, in: 1.5...20, step: 0.5)
                                Text("Spread + slippage cost about $0.5 per trade, so a $2-3 TP loses a quarter of its profit before the trade even moves. Set Scalp BE (Connect tab) to about half the TP.")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                            }
                            SettingStepperRow("Scalp layers (orders per signal): \(engine.scalpLayersClamped)", value: $engine.scalpLayersCount, in: 1...5)
                            if engine.scalpLayersClamped > 1 {
                                Text(String(format: "Each signal opens %ld identical orders (same SL / TP) of %.2f lot = %.2f lot in total per account. One batch at a time. Breakeven moves all layers together. Needs bridge v3.33.",
                                            engine.scalpLayersClamped, engine.mt5LotSize, engine.mt5LotSize * Double(engine.scalpLayersClamped)))
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                            }
                        }
                    }

                    modeCard(
                        title: engine.breakoutMode ? "BREAKOUT [H] \(engine.breakoutTF)M ON" : "BREAKOUT [H] OFF",
                        on: engine.breakoutMode,
                        caption: engine.breakoutMode
                            ? "Donchian 20 on each closed \(engine.breakoutTF)M candle: BUY above the previous 20-bar high, SELL below the 20-bar low. Stop 3 x ATR(14), target 2R, Connect lot, one position at a time, no breakeven, no layers. It alerts always and sends an order only while Auto Trade runs (Connect tab). The 17:00-18:00 New York gold pause is skipped."
                            : "Turn on for the Donchian 20 breakout (order tag H). Off by default. Pick the timeframe below.",
                        gate: .breakout
                    ) {
                        Toggle(isOn: Binding(get: { engine.breakoutMode }, set: { engine.setBreakoutMode($0) })) {
                            EmptyView()
                        }
                        .labelsHidden()
                        .tint(.yellow)
                    } extras: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("BREAKOUT TIMEFRAME")
                                .font(.caption2.bold())
                                .foregroundColor(.gray)
                            Picker("Breakout timeframe", selection: Binding(get: { engine.breakoutTF }, set: { engine.setBreakoutTF($0); engine.manualTimeframeTap(.breakout) })) {
                                Text("5M").tag(5)
                                Text("15M").tag(15)
                                Text("30M").tag(30)
                            }
                            .pickerStyle(.segmented)
                            AutoTFRow(engine: engine, method: .breakout)
                            SettingStepperRow(engine.breakoutMaxStop > 0 ? "Max stop accepted: $\(Int(engine.breakoutMaxStop))" : "Max stop accepted: built-in (5M $30, 15M $50, 30M $80)", value: $engine.breakoutMaxStop, in: 0...150, step: 5)
                            Text("Orders whose 3 x ATR stop is wider than this are skipped (the 'ORDER SKIPPED' alerts). 0 = built-in cap. The EA also refuses Breakout stops above its own input 'InpBreakoutMaxRisk' (80), raise it in MT5 if you set more than $80. A wider stop = more money at risk per trade at your lot.")
                                .font(.caption2)
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("⚠️ 5M lost in the backtest. 15M was profitable but with a deeper drawdown. 30M was the best (default).")
                                .font(.caption.bold())
                                .foregroundColor(.yellow)
                                .fixedSize(horizontal: false, vertical: true)
                            backtestLine("5M", "OOS −$588 · PF 0.93 · 797 trades · LOST", bad: true, selected: engine.breakoutTF == 5)
                            backtestLine("15M", "OOS +$836 · PF 1.17 · max drawdown $604 · 384 trades", bad: false, selected: engine.breakoutTF == 15)
                            backtestLine("30M", "OOS +$1,046 · PF 1.32 · max drawdown $230 · 236 trades · BEST", bad: false, selected: engine.breakoutTF == 30)
                            Text("Numbers are per 1 oz (1.00 lot GOLDmicro), after a $0.55 round-trip cost, on out-of-sample Dukascopy data. History is not a promise. Max stop accepted: 5M $15, 15M $25, 30M $40 (wider breakouts alert but send no order).")
                                .font(.caption2)
                                .foregroundColor(.gray)
                            if engine.breakoutMode, !engine.breakoutStatus.isEmpty {
                                Text(engine.breakoutStatus)
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }
                        }
                    }

                    modeCard(
                        title: engine.smallTrendMode ? "SMALL TREND [E] \(engine.smallTrendTF)M ON" : "SMALL TREND [E] OFF",
                        on: engine.smallTrendMode,
                        caption: engine.smallTrendMode
                            ? "Follows a small trend on each closed \(engine.smallTrendTF)M candle: 5M and 15M EMA 20/50 agree, ADX(14) ≥ 25 with the DI in that direction, and the close breaks the previous 10-bar high (BUY) or low (SELL). Skipped while the 1H or the 30M trend is against the trade (agree or neutral is fine). Entry session 11:00-21:59 Dubai. Stop 3 x ATR (min $4.5, max $\(Int(SmallTrend.riskCap(timeframeMinutes: engine.smallTrendTF)))), target 2R, Connect lot, no breakeven, no layers. It alerts always and sends an order only while Auto Trade runs (Connect tab). The 17:00-18:00 New York gold pause is skipped."
                            : "Turn on for the Small Trend follower (order tag E). Off by default. Pick the timeframe below.",
                        gate: .smallTrend
                    ) {
                        Toggle(isOn: Binding(get: { engine.smallTrendMode }, set: { engine.setSmallTrendMode($0) })) {
                            EmptyView()
                        }
                        .labelsHidden()
                        .tint(.yellow)
                    } extras: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("SMALL TREND TIMEFRAME")
                                .font(.caption2.bold())
                                .foregroundColor(.gray)
                            Picker("Small Trend timeframe", selection: Binding(get: { engine.smallTrendTF }, set: { engine.setSmallTrendTF($0); engine.manualTimeframeTap(.smallTrend) })) {
                                Text("5M").tag(5)
                                Text("15M").tag(15)
                            }
                            .pickerStyle(.segmented)
                            AutoTFRow(engine: engine, method: .smallTrend)
                            SettingStepperRow("Max Small Trend Positions: \(engine.smallTrendMaxPositions)", value: Binding(get: { engine.smallTrendMaxPositions }, set: { engine.setSmallTrendMaxPositions($0) }), in: 1...10)
                            Text("How many Small Trend trades may be open at once per symbol (1-10, default 1). Each one uses your Connect lot, so 3 positions = 3 x the lot and 3 x the risk. The EA counts only trades tagged Small Trend and refuses more than this number (hard limit 10; input 'InpSmallTrendMaxPositions' is the fallback). The EA also refuses Small Trend stops wider than its input 'InpSmallTrendMaxRisk' (50).")
                                .font(.caption2)
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Toggle(isOn: Binding(get: { engine.smallTrendLimitEntry }, set: { engine.setSmallTrendLimitEntry($0) })) {
                                Text("Limit entry (pullback)").font(.caption)
                            }
                            .tint(.yellow)
                            if engine.smallTrendLimitEntry {
                                SettingStepperRow(String(format: "Pullback: %.2f x ATR", engine.smallTrendLimitATRClamped), value: Binding(get: { engine.smallTrendLimitATRClamped }, set: { engine.setSmallTrendLimitATR($0) }), in: 0.25...1.0, step: 0.25)
                                SettingStepperRow("Expires after \(engine.smallTrendLimitBarsClamped) bars", value: Binding(get: { engine.smallTrendLimitBarsClamped }, set: { engine.setSmallTrendLimitBars($0) }), in: 2...8)
                            }
                            Text(engine.smallTrendLimitEntry
                                 ? "ON: after the signal candle closes the EA places a real MT5 pending limit at the signal close minus (BUY) / plus (SELL) the ATR multiple above. Same dollar stop as market, measured from the fill, target 2R from the fill. The EA deletes it when it expires, or when price reaches the original 2R target first (a missed move). It counts toward the position limit. Tested on 15M with the filter on: median out-of-sample PF 1.26 vs 1.14 market, but only a selected setting and 5M did not clearly beat market. Default OFF = market entry."
                                 : "OFF (default): market entry right after the signal candle closes.")
                                .font(.caption2)
                                .foregroundColor(.gray)
                                .fixedSize(horizontal: false, vertical: true)
                            Toggle(isOn: Binding(get: { engine.smallTrendBE }, set: { engine.setSmallTrendBE($0) })) {
                                Text("Breakeven (SL to entry +$0.30 after +1R)").font(.caption)
                            }
                            .tint(.yellow)
                            Text("Breakeven tested worse in every variant, in-sample and out-of-sample. Default OFF.")
                                .font(.caption2)
                                .foregroundColor(engine.smallTrendBE ? .orange : .gray)
                                .fixedSize(horizontal: false, vertical: true)
                            Toggle(isOn: Binding(get: { engine.smallTrendTrend }, set: { engine.setSmallTrendTrend($0) })) {
                                Text("Trend filter (1H / 30M)").font(.caption)
                            }
                            .tint(.yellow)
                            Text(engine.smallTrendTrend
                                 ? "ON: no BUY while the 1H or 30M trend is down, no SELL while it is up (5M and 15M must still agree)."
                                 : "OFF: no 1H / 30M block (5M and 15M must still agree). Turning it off tested worse.")
                                .font(.caption2)
                                .foregroundColor(engine.smallTrendTrend ? .gray : .orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("⚠️ Weak edge. Only 15M was positive on the newest out-of-sample data, and the earlier data was negative. 5M lost. Treat it as an experiment, not a proven strategy.")
                                .font(.caption.bold())
                                .foregroundColor(.yellow)
                                .fixedSize(horizontal: false, vertical: true)
                            backtestLine("5M", "OOS −$76 · PF 0.94 · 163 trades · max drawdown $269 · earlier data −$117 · LOST", bad: true, selected: engine.smallTrendTF == 5)
                            backtestLine("15M", "OOS +$144 · PF 1.14 · 89 trades · win 38% · max drawdown $268 · earlier data −$141 (PF 0.92)", bad: false, selected: engine.smallTrendTF == 15)
                            Text("Numbers are per 1 oz (1.00 lot GOLDmicro), after a $0.55 round-trip cost, 2R target, with the 1H / 30M filter on, on Dukascopy data. History is not a promise. A small positive result on 89 trades can easily be luck.")
                                .font(.caption2)
                                .foregroundColor(.gray)
                            if engine.smallTrendMode, !engine.smallTrendStatus.isEmpty {
                                Text(engine.smallTrendStatus)
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }
                        }
                    }

                    LevelScalperCard(engine: engine)   // 4.1.0: EA-side Level Scalper (tag P)
                    AmdFvgCard(engine: engine)         // 4.10.0: EA-side AMD + iFVG (tag F)
                    TradeHistoryCard(engine: engine)   // 4.5.0: closed-trade history + CSV export (bridge v3.54)
                    LearningUploadCard()               // 4.8.0: daily upload to GitHub for the Claude learning run
                    NewStrategyCards(engine: engine)   // 3.2.39: Momentum, Volume spike, Simple Breakout, EMA9 cross (moved from the Pro tab, same switches)

                    modeCard(
                        title: (engine.aiGeminiConfirm ? "EA WATCHER + GEMINI" : "EA WATCHER 24/7") + (engine.aiWatcherEnabled ? " ON" : " OFF"),
                        on: engine.aiWatcherEnabled,
                        caption: engine.aiWatcherEnabled
                            ? "ON: the MT5 bridge checks each closed \(engine.aiTimeframeLabel) gold candle 24/7 with fixed, back-tested rules (setup + ADX ≥ 20 + trend agreement + impulse filter). \(engine.aiAlertsOnly ? "AI ALERTS ONLY: signals alert, no orders." : "Orders are ON: the AI also places the trade (\(engine.useLimitEntry ? "LIMIT" : "MARKET")).")"
                            : "OFF: Gold AI is paused. When Strategy auto is also OFF, no new gold trades open on GOLD, GOLDmicro, XAUUSD or any gold suffix; existing positions are still managed.",
                        gate: .aiWatcher
                    ) {
                        Toggle(isOn: Binding(get: { engine.aiWatcherEnabled }, set: { engine.setAIWatcherEnabled($0) })) {
                            EmptyView()
                        }
                        .labelsHidden()
                        .tint(.yellow)
                    } extras: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("AI TIMEFRAME")
                                .font(.caption2.bold())
                                .foregroundColor(.gray)
                            Picker("AI timeframe", selection: Binding(get: { engine.aiTimeframeClamped }, set: { engine.setAITimeframe($0); engine.manualTimeframeTap(.aiWatcher) })) {
                                ForEach(RealtimeGoldEngine.aiTimeframes) { opt in Text(opt.label).tag(opt.min) }
                            }
                            .pickerStyle(.segmented)
                            AutoTFRow(engine: engine, method: .aiWatcher)
                            Text("⚠️ Only 4H made money in the backtest. 5M, 15M, 30M and 1H all lost money out of sample: use them only to experiment, with AI alerts only ON.")
                                .font(.caption.bold())
                                .foregroundColor(.yellow)
                                .fixedSize(horizontal: false, vertical: true)
                            backtestLine("5M", "OOS −$1,093 · PF 0.85 · 1687 trades · LOST", bad: true, selected: engine.aiTimeframeClamped == 5)
                            backtestLine("15M", "OOS −$260 · PF 0.94 · 648 trades · LOST", bad: true, selected: engine.aiTimeframeClamped == 15)
                            backtestLine("30M", "OOS −$372 · PF 0.89 · 347 trades · LOST", bad: true, selected: engine.aiTimeframeClamped == 30)
                            backtestLine("1H", "OOS −$356 · PF 0.84 · 166 trades · LOST", bad: true, selected: engine.aiTimeframeClamped == 60)
                            backtestLine("4H", "OOS +$795 · PF 1.90 · max drawdown $125 · only 47 trades (small sample)", bad: false, selected: engine.aiTimeframeClamped == 240)
                            Text("Per 1 oz after a $0.55 cost, out of sample. " + (engine.aiGeminiConfirm ? "The EA rules find the trade; Gemini must agree before an order is placed." : "The EA decides with these fixed rules.") + " Trend agreement uses the next higher timeframe (4H uses its own EMA 50/200).")
                                .font(.caption2)
                                .foregroundColor(.gray)
                        }
                        SettingToggleRow(
                            label: "AI alerts only (no orders)",
                            isOn: Binding(get: { engine.aiAlertsOnly }, set: { engine.setAIAlertsOnly($0) })
                        )
                        Text("ON (default): AI signals alert and show in the log, but the EA sends no order. Turn OFF to let the AI also place the trade (tag A, Connect lot, needs bridge v3.33).")
                            .font(.caption2)
                            .foregroundColor(.gray)
                        SettingToggleRow(
                            label: "AI + Gemini confirm",
                            isOn: Binding(get: { engine.aiGeminiConfirm }, set: { engine.setAIGeminiConfirm($0) })
                        )
                        Text("Rules find the trade, Gemini must agree before it's placed. Needs your Gemini key in the EA and bridge v3.40. If Gemini fails, no order is placed.")
                            .font(.caption2)
                            .foregroundColor(.gray)
                        HStack(spacing: 10) {     // 4.0.0: check the EA's Gemini key / model / WebRequest list in one tap
                            Button {
                                Task { await engine.sendGeminiTest() }
                            } label: {
                                Label("Test Gemini on the EA", systemImage: "checkmark.seal")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)
                            .tint(.yellow)
                            Spacer()
                        }
                        if !engine.geminiTestNote.isEmpty {
                            Text(engine.geminiTestNote).font(.caption2).foregroundColor(.white.opacity(0.8))
                        }
                        SettingToggleRow(
                            label: "AI Breakeven",
                            isOn: Binding(
                                get: { engine.aiBreakevenEnabled },
                                set: { engine.setAIBreakevenEnabled($0) }
                            )
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ALLOWED AI SETUPS")
                                .font(.caption2.bold())
                                .foregroundColor(.gray)
                            SettingToggleRow(label: "Normal", isOn: Binding(get: { engine.aiSetupNormal }, set: { engine.setAISetup("N", enabled: $0) }))
                            SettingToggleRow(label: "Scalping", isOn: Binding(get: { engine.aiSetupScalping }, set: { engine.setAISetup("S", enabled: $0) }))
                            SettingToggleRow(label: "Bounce", isOn: Binding(get: { engine.aiSetupBounce }, set: { engine.setAISetup("B", enabled: $0) }))
                            SettingToggleRow(label: "Sniper", isOn: Binding(get: { engine.aiSetupSniper }, set: { engine.setAISetup("P", enabled: $0) }))
                            SettingToggleRow(label: "Liquidity sweep", isOn: Binding(get: { engine.aiSetupLiquidity }, set: { engine.setAISetup("Q", enabled: $0) }))
                            SettingToggleRow(label: "Breakout", isOn: Binding(get: { engine.aiSetupBreakout }, set: { engine.setAISetup("K", enabled: $0) }))
                            Text("The bridge AI may only choose setups that are ON (all on by default). Scalping still needs confidence ≥90, a 0.8 ATR stop, 1.2 R, and at most 1 of the last 4 AI trades, and is skipped when a preferred setup is valid.")
                                .font(.caption2)
                                .foregroundColor(.gray)
                            Text("Strategies switched ON in the Pro tab are added to this list automatically, so the AI can also pick them. Turn the setups above OFF if you want the AI to use only the Pro ones.")
                                .font(.caption2)
                                .foregroundColor(.gray)
                        }
                        SettingStepperRow(
                            "Max AI Positions: \(engine.aiMaxPositionsClamped)",
                            value: Binding(
                                get: { engine.aiMaxPositionsClamped },
                                set: { engine.setAIMaxPositions($0) }
                            ),
                            in: 1...10
                        )
                        Text("When ON, the MT5 bridge moves AI trades (Watcher and Pairs, comment tag A) to entry plus a small buffer once closeable profit reaches 1R of the original stop. Default ON.")
                        Text("Max AI Positions (1-10, default 2) is the gold limit. Counted per symbol for tag A.")
                            .font(.caption2)
                            .foregroundColor(.gray)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("MAX OPEN POSITIONS")
                            .font(.caption2.bold())
                            .foregroundColor(.gray)
                        Text("Max Open Positions at Same Time")
                            .font(.headline.bold())
                            .foregroundColor(.white)
                        HStack {
                            Text("Scalping").font(.caption).foregroundColor(.gray)
                            Spacer()
                            Picker("Scalp Max", selection: Binding(
                                get: { engine.maxPosScalp },
                                set: { engine.setMaxOpenPositions(for: "S", $0) }
                            )) {
                                ForEach(1...4, id: \.self) { Text("\($0)").tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 280)
                        }
                        Text("Active now: " + engine.activeStrategiesText)
                            .font(.caption.bold())
                            .foregroundColor(.yellow)
                        if engine.scalpMode && engine.usesBridgeChart {
                            Text("GOLD24-7: scalping uses 5M bars from the MT5 bridge (1M bars would exceed ntfy's free limit). On free ntfy.sh the bars usually arrive every 15 min, so scalps are checked on those 5M closes.")
                                .font(.caption2)
                                .foregroundColor(.orange)
                        }
                        Text("Scalping has its own trade slots: up to \(engine.maxPosScalp) open at a time per account.")
                            .font(.caption2)
                            .foregroundColor(.gray)
                        SettingStepperRow(
                            "Max gold positions per direction (all strategies + EA): \(engine.maxSameDirClamped)",
                            value: Binding(get: { engine.maxSameDirClamped }, set: { engine.setMaxSameDirTotal($0) }),
                            in: 1...10
                        )
                        SettingStepperRow(
                            engine.maxSLClamped > 0 ? "Max SL ($): $\(Int(engine.maxSLClamped)) · wider stops are skipped" : "Max SL ($): off",
                            value: Binding(get: { engine.maxSLClamped }, set: { engine.setMaxSL($0) }),
                            in: 0...200, step: 5
                        )
                        Text("All methods and setups: an order whose stop loss is farther than this from the entry is not sent (the stop is never made smaller). The signal still shows in Analyze and the log as \"SKIPPED: SL $X > max $Y\". Default $50, $5-$200 (0 = off). The backtest and the gate are not changed. Bridge v3.47 applies the same cap to the EA's own trades (EA Watcher, Gold R).")
                            .font(.caption2)
                            .foregroundColor(.gray)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("One combined cap, enforced by the MT5 bridge v3.45: at most this many open gold positions in the same direction (BUY or SELL), counting every app order and the EA's own trades (EA Watcher, Small Trend, strategy R). Default 3. The EA input InpMaxSameDirTotal (default 10) is the ceiling.")
                            .font(.caption2)
                            .foregroundColor(.gray)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("SIGNAL TIMEFRAME & CONSENSUS")
                            .font(.caption.bold())
                            .foregroundColor(.gray)
                        HStack(spacing: 8) {
                            ForEach(timeframes, id: \.1) { label, tvCode in
                                Button(label) {
                                    engine.switchTimeframe(tvCode)
                                }
                                .buttonStyle(.plain)
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .foregroundColor(engine.selectedTimeframe == tvCode ? .black : .white)
                                .glassChip(selected: engine.selectedTimeframe == tvCode)
                            }
                        }
                        SettingStepperRow("Consensus: \(engine.signalConsensusPct)% of active rules (need \(RealtimeGoldEngine.consensusVotesNeeded(max(engine.activeRulesCount, 1), pct: engine.signalConsensusPct))/\(max(engine.activeRulesCount, 1)))",
                                          value: $engine.signalConsensusPct, in: 50...100, step: 5)
                            .onChange(of: engine.signalConsensusPct) { _, _ in
                                engine.requiredVotesCount = RealtimeGoldEngine.consensusVotesNeeded(max(engine.activeRulesCount, 1), pct: engine.signalConsensusPct)
                                engine.scheduleBridgeConfigPush()
                            }
                        Text("Signals fire at this share of the enabled rules, and the H1 trend must agree. Default 65%.")
                            .font(.caption2)
                            .foregroundColor(.gray)
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("\(engine.activeSignalTimeframe) TIMEFRAME")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .foregroundColor(.yellow)
                                        .glassChip(tint: Color.yellow.opacity(0.35))
                                    Text("\(engine.normalRulesEnabledCount)/10 RULES ON")
                                        .font(.caption2.bold())
                                        .foregroundColor(.gray)
                                }
                                Text(engine.overallSignal)
                                    .font(.title2.bold())
                                    .foregroundColor(engine.overallSignal.hasPrefix("BUY") ? .green : (engine.overallSignal.hasPrefix("SELL") ? .red : .yellow))
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.6)
                            }
                            Spacer()
                            Button("Send Setup Alert") {
                                engine.triggerManualTestAlert()
                            }
                            .disabled(!engine.masterPowerOn)
                            .glassProminentButton(tint: .yellow)
                            .foregroundColor(.black)
                        }
                        if !engine.signalCardUpdated.isEmpty {
                            Text("Updated \(engine.signalCardUpdated) (Dubai) · price and levels live; indicator rules use closed \(engine.activeSignalTimeframe) bars")
                                .font(.caption2)
                                .foregroundColor(.gray)
                        }
                        if engine.liveEntry > 0 {
                            HStack(spacing: 8) {
                                LevelPill(title: "ENTRY", value: engine.liveEntry, color: .white)
                                LevelPill(title: "STOP LOSS", value: engine.liveSL, color: .red)
                                LevelPill(title: "TP 1", value: engine.liveTP1, color: .green)
                                LevelPill(title: "TP 2", value: engine.liveTP2, color: .green)
                            }
                        }
                        // Why the last order was or was not opened (same line as the Connect tab).
                        Text(engine.lastOrderAttempt.isEmpty ? "Last order: none yet this session" : "Last order: " + engine.lastOrderAttempt)
                            .font(.caption2)
                            .foregroundColor(engine.lastOrderAttempt.contains("REFUSED") || engine.lastOrderAttempt.contains("NOT") ? .yellow : .gray)
                            .fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("WHY NO TRADE? CHECKLIST")
                                .font(.caption2.bold())
                                .foregroundColor(.gray)
                            ForEach(Array(engine.tradingChecklist.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: item.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundColor(item.ok ? .green : .red)
                                    Text(item.text)
                                        .font(.caption2)
                                        .foregroundColor(item.ok ? .gray : .yellow)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(([engine.scalpMode ? nil : "Signal", engine.scalpMode ? "6 Scalp" : nil, engine.bounceMode ? "7 Bounce" : nil]
                                    .compactMap { $0 }.joined(separator: " + ") + " Rules").uppercased())
                                .font(.caption.bold())
                                .foregroundColor(.gray)
                            Spacer()
                            Button("All On") { engine.setAllRulesEnabled(true) }
                                .font(.caption2.bold())
                                .foregroundColor(.yellow)
                            Text("·").foregroundColor(.gray)
                            Button("All Off") { engine.setAllRulesEnabled(false) }
                                .font(.caption2.bold())
                                .foregroundColor(.gray)
                        }
                        LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(engine.rulesForDisplay) { item in
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { item.isEnabled },
                                    set: { engine.setRuleEnabled(item.id, enabled: $0) }
                                ))
                                .labelsHidden()
                                .tint(.yellow)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(item.isEnabled ? .white : .gray)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Text("TF: \(item.timeframeTag)")
                                        .font(.caption2)
                                        .foregroundColor(.gray)
                                }
                                Spacer()
                                Text(item.value)
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundColor(item.isEnabled ? .gray : .gray.opacity(0.5))
                                Text(item.vote)
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        !item.isEnabled ? Color.white.opacity(0.06) :
                                        (item.vote == "BUY" ? Color.green.opacity(0.2) :
                                        (item.vote == "SELL" ? Color.red.opacity(0.2) : Color.orange.opacity(0.2)))
                                    )
                                    .foregroundColor(
                                        !item.isEnabled ? .gray :
                                        (item.vote == "BUY" ? .green :
                                        (item.vote == "SELL" ? .red : .orange))
                                    )
                                    .clipShape(Capsule())
                            }
                        }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("24/7 LIVE SIGNAL ALERT LOG")
                                .font(.caption.bold())
                                .foregroundColor(.gray)
                            Spacer()
                            if !engine.signalHistory.isEmpty {
                                Button {
                                    showClearSignalLog = true
                                } label: {
                                    Text("Clear")
                                        .font(.caption.bold())
                                        .foregroundColor(.yellow)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Color.yellow.opacity(0.15))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear signal alert log")
                            }
                        }
                        if engine.notificationsDenied {
                            Text("Notifications are OFF for this app. Turn them on in iPhone Settings → Notifications → XAU Gold Pro, or no alert can reach you in the background.")
                                .font(.caption.bold())
                                .foregroundColor(.yellow)
                        }
                        if engine.signalHistory.isEmpty {
                            Text("No signal alerts yet. When a \(engine.requiredVotesCount)/\(engine.activeRulesCount) setup locks on \(engine.activeSignalTimeframe), it will appear here.")
                                .foregroundColor(.gray)
                                .font(.subheadline)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(engine.signalHistory) { log in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(log.timeframe)
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.yellow.opacity(0.2))
                                            .foregroundColor(.yellow)
                                            .clipShape(Capsule())
                                        Text(log.signal)
                                            .font(.headline.bold())
                                            .foregroundColor(log.signal.contains("BUY") ? .green : .red)
                                        Spacer()
                                        Text("$\(log.price) · \(log.time)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(.gray)
                                    }
                                    Text(log.detail)
                                        .font(.caption.monospacedDigit())
                                        .foregroundColor(.white.opacity(0.9))
                                    if !log.source.isEmpty || !log.tag.isEmpty || log.lot > 0 {
                                        Text([log.source, log.tag, log.symbol,
                                              log.lot > 0 ? String(format: "%.2f lot", log.lot) : "",
                                              log.sl > 0 ? String(format: "SL %.2f", log.sl) : "",
                                              log.tp > 0 ? String(format: "TP %.2f", log.tp) : ""]
                                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption2)
                                            .foregroundColor(.gray)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .glassCardGroup()
            }
            .tabScrollClearance()
            .fxNavyScroll()
            .refreshable {
                await engine.forceRefreshAll()
            }
            .navigationTitle("Live Signals")
            .fxLargeTitle()
            .confirmationDialog("Clear the signal alert log?", isPresented: $showClearSignalLog, titleVisibility: .visible) {
                Button("Clear \(engine.signalHistory.count) alerts", role: .destructive) { engine.clearSignalHistory() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This deletes the stored alert history on this iPhone. Trades, the execution log and settings are not affected.")
            }
        }
        .fxThemedCanvas()
    }

    @ViewBuilder
    private func backtestLine(_ tf: String, _ text: String, bad: Bool, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(tf)
                .font(.caption2.bold().monospacedDigit())
                .foregroundColor(selected ? .yellow : .gray)
                .frame(width: 30, alignment: .leading)
            Text(text)
                .font(.caption2)
                .foregroundColor(bad ? Color.red.opacity(0.9) : Color.green.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.yellow.opacity(0.10) : Color.clear))
    }

    private func modeCard<ToggleContent: View, Extras: View>(
        title: String,
        on: Bool,
        onColor: Color = .green,
        caption: String,
        gate: BTMethod? = nil,
        @ViewBuilder toggle: () -> ToggleContent,
        @ViewBuilder extras: () -> Extras
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text(title)
                    .font(.headline.bold())
                    .foregroundColor(on ? onColor : .gray)
                Spacer()
                toggle()
            }
            Text(caption)
                .font(.caption)
                .foregroundColor(.gray)
            if let g = gate { BacktestGateSwitch(engine: engine, method: g) }   // 3.2.35: same switch as the Backtest tab
            extras()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

struct CustomLotControl: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var lotText: String = ""
    @FocusState private var focused: Bool

    private func apply(_ value: Double) {
        engine.setLot(value)                 // clamped / rounded to the symbol's minimum and step
        lotText = String(format: "%.2f", engine.mt5LotSize)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingStepperRow("Custom lot: \(String(format: "%.2f", engine.mt5LotSize))", font: .caption.bold().monospacedDigit(),
                              onIncrement: { apply(engine.mt5LotSize + engine.currentLotRules.step) },
                              onDecrement: { apply(engine.mt5LotSize - engine.currentLotRules.step) })
            HStack(spacing: 8) {
                TextField("", text: $lotText, prompt: Text(engine.currentLotRules.step >= 0.1 ? "Type a lot, e.g. 0.30" : "Type a lot, e.g. 0.03").foregroundColor(Color.white.opacity(0.45)))
                    .keyboardType(.decimalPad)
                    .focused($focused)
                    .foregroundColor(.white)
                    .padding(10)
                    .fxField()
                Button {
                    if let v = Double(lotText.replacingOccurrences(of: ",", with: ".")) {
                        apply(v)
                    }
                    focused = false
                } label: {
                    Text("Set")
                        .font(.caption.bold())
                        .foregroundColor(.black)
                        .lineLimit(1)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
                .glassProminentButton(tint: .yellow)
                .fixedSize()
            }
            Text("Minimum for \(engine.mt5Symbol): \(String(format: "%.2f", engine.currentLotRules.min)). Steps of \(String(format: "%.2f", engine.currentLotRules.step)).")
                .font(.caption2)
                .foregroundColor(.gray)
            Text(engine.lotValueHint)
                .font(.caption2)
                .foregroundColor(.orange)
        }
        .disabled(engine.mt5AccountType == "BOTH")
        .opacity(engine.mt5AccountType == "BOTH" ? 0.4 : 1.0)
        .onAppear {
            // An old lot that doesn't fit the symbol (e.g. 0.01 saved on GOLDmicro) is corrected once here.
            if engine.mt5AccountType != "BOTH",
               abs(RealtimeGoldEngine.normalizeLot(engine.mt5LotSize, symbol: engine.mt5Symbol) - engine.mt5LotSize) > 0.000001 {
                engine.setLot(engine.mt5LotSize)
            }
            lotText = String(format: "%.2f", engine.mt5LotSize)
        }
        .onChange(of: engine.mt5LotSize) { newValue in
            lotText = String(format: "%.2f", newValue)
        }
    }
}

// One settings row: label (with value) on the left, the control on the right. Rows never overlap.
struct SniperSection: View {
    @ObservedObject var engine: RealtimeGoldEngine
    private func f2(_ v: Double) -> String { String(format: "%.2f", v) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { engine.sniperMode },
                set: { engine.setSniperMode($0) }
            )) {
                Text(engine.sniperMode ? "SNIPER MTF ON (RECOMMENDED)" : "SNIPER MTF OFF")
                    .font(.headline.bold())
                    .foregroundColor(engine.sniperMode ? .yellow : .gray)
            }
            .tint(.green)

            Text(engine.sniperMode
                 ? "Sniper MTF is the ONLY mode trading now: requires H4 + H1 + M15 macro alignment, M15 ADX ≥ \(engine.sniperStrictV3 ? 22 : 18), and an M5 pullback rejection at EMA 21. SL = 3.0×M15 ATR ($5–$30), TP = 3R, breakeven effectively off (it cut winners in the backtest)."
                 : "Aligns H4 + H1 + M15 trends and enters on M5 EMA 21 pullbacks, with a 3R target and breakeven effectively off. Turning it ON pauses Normal, Scalp, Bounce and Layers.")
                .font(.caption)
                .foregroundColor(.gray)

            BacktestGateSwitch(engine: engine, method: .sniper)      // 3.2.35: same switch as the Backtest tab

            if engine.sniperMode {
                HStack {
                    Text("Filter Preset").font(.caption).foregroundColor(.gray)
                    Spacer()
                    Picker("Sniper Preset", selection: $engine.sniperStrictV3) {
                        Text("V2 · ADX≥22").tag(false)
                        Text("V3 · ADX≥24").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: .infinity)
                }

                SettingToggleRow(label: "Only London / NY session (Dubai 12:00–21:59)", isOn: $engine.sniperSessionOnly)

                ForEach(engine.layerSymbolTypesInUse, id: \.self) { micro in
                    let unit = micro ? 0.10 : 0.01
                    let lot = engine.sniperLot(micro: micro)
                    let usd = lot * engine.usdPerMovePerLot(for: micro ? "GOLDmicro" : "GOLD")
                    VStack(alignment: .leading, spacing: 2) {
                        SettingStepperRow("\(micro ? "GOLDmicro" : "GOLD / GOLD24-7") Sniper lot: \(f2(lot))",
                                          onIncrement: { engine.setSniperLot(micro: micro, lot + unit) },
                                          onDecrement: { engine.setSniperLot(micro: micro, lot - unit) })
                        Text("Up to \(engine.maxPosSniper) open at a time · ≈ $\(f2(usd)) per $1 move · avg SL ~$\(f2(13.8 * usd)) / avg TP ~$\(f2(27.5 * usd)) at this lot")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.yellow)
                    }
                }

                Text("Bias: " + engine.sniperBiasSummary)
                    .font(.caption2.bold())
                    .foregroundColor(.white.opacity(0.85))
                Text("Status: " + (engine.sniperStatus.isEmpty ? "WAITING" : engine.sniperStatus))
                    .font(.caption.bold())
                    .foregroundColor(.yellow)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)

                if !engine.sniperLastSignal.isEmpty {
                    Text("Last signal: " + engine.sniperLastSignal)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.green)
                        .lineLimit(3)
                }
            }
        }
    }
}

struct SettingStepperRow: View {
    let label: String
    var font: Font = .caption.monospacedDigit()
    private let control: AnyView
    init(_ label: String, font: Font = .caption.monospacedDigit(), onIncrement: @escaping () -> Void, onDecrement: @escaping () -> Void) {
        self.label = label; self.font = font
        self.control = AnyView(Stepper("", onIncrement: onIncrement, onDecrement: onDecrement).labelsHidden().fixedSize().tint(.white))
    }
    init(_ label: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, font: Font = .caption.monospacedDigit()) {
        self.label = label; self.font = font
        self.control = AnyView(Stepper("", value: value, in: range, step: step).labelsHidden().fixedSize().tint(.white))
    }
    init(_ label: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, font: Font = .caption.monospacedDigit()) {
        self.label = label; self.font = font
        self.control = AnyView(Stepper("", value: value, in: range, step: step).labelsHidden().fixedSize().tint(.white))
    }
    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(font)
                .foregroundColor(.white)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            control
        }
        .padding(.vertical, 6)
    }
}
struct SettingToggleRow: View {
    let label: String
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundColor(.white)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .fixedSize()
                .tint(.yellow)
        }
        .padding(.vertical, 6)
    }
}

// LAYERS lot settings for one symbol type (GOLDmicro or GOLD / GOLD24-7), each with its own saved values.
struct LayerLotEditor: View {
    @ObservedObject var engine: RealtimeGoldEngine
    let micro: Bool

    private func f2(_ v: Double) -> String { String(format: "%.2f", v) }
    private var lotBinding: Binding<Double> { micro ? $engine.layersLotMicro : $engine.layersLotStd }
    private var stepBinding: Binding<Double> { micro ? $engine.layersStepMicro : $engine.layersStepStd }
    private var maxBinding: Binding<Double> { micro ? $engine.layersMaxMicro : $engine.layersMaxStd }

    var body: some View {
        let ls = engine.layerSettings(micro: micro)
        let unit = micro ? 0.10 : 0.01
        let usd = engine.usdPerMovePerLot(for: micro ? "GOLDmicro" : "GOLD")
        let lots = engine.layersPreviewLots(micro: micro)
        let total = lots.reduce(0, +)
        VStack(alignment: .leading, spacing: 4) {
            Text(micro
                 ? String(format: "GOLDmicro (0.10 lot ≈ $%.2f per $1 move)", 0.10 * usd)
                 : String(format: "GOLD / GOLD24-7 (0.01 lot ≈ $%.2f per $1 move)", 0.01 * usd))
                .font(.caption.bold())
                .foregroundColor(.yellow)
            SettingStepperRow("Lot per layer: \(f2(ls.lot))", value: lotBinding, in: unit...100, step: unit)
            if engine.layersLotIncrease {
                SettingStepperRow("Lot step: \(f2(ls.step))", value: stepBinding, in: unit...1.0, step: unit)
                SettingStepperRow("Max lot per order: \(f2(ls.maxLot))", value: maxBinding, in: unit...100, step: unit)
            }
            Text("Orders: " + lots.map { f2($0) }.joined(separator: ", ") + " = total " + f2(total) + " lot")
                .font(.caption2.monospacedDigit())
                .foregroundColor(.white)
            Text("≈ " + lots.map { "$" + f2($0 * usd) }.joined(separator: ", ") + " per $1 move")
                .font(.caption2.monospacedDigit())
                .foregroundColor(.gray)
            Text("Total lot: \(f2(total)) per account ≈ $\(f2(total * usd)) per $1 move")
                .font(.caption.bold().monospacedDigit())
                .foregroundColor(.yellow)
        }
        .padding(8)
        .glassCard(radius: 8)
    }
}

// Master power: one tap turns the whole app ON / OFF (every account and bridge mode).
struct MasterPowerButton: View {
    @ObservedObject var engine: RealtimeGoldEngine
    var compact: Bool = false
    var header: Bool = false

    var body: some View {
        let on = engine.masterPowerOn
        if header {
            Button { engine.setMasterPower(!on) } label: {
                Image(systemName: "power")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(on ? .black : .white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(on ? Color.green : Color.red.opacity(0.85)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(on ? "Power ON. Tap to turn everything OFF" : "Power OFF. Tap to turn ON")
        } else if compact {
            Button { engine.setMasterPower(!on) } label: {
                Image(systemName: "power")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(on ? .black : .white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(on ? Color.green : Color.red.opacity(0.85)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(on ? "Power ON. Tap to turn everything OFF" : "Power OFF. Tap to turn ON")
        } else {
            // Compact one-row card: small power button + status + one short line.
            HStack(spacing: 12) {
                Button { engine.setMasterPower(!on) } label: {
                    Image(systemName: "power")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(on ? .black : .white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(on ? Color.green : Color.gray.opacity(0.45)))
                        .overlay(Circle().stroke(on ? Color.green.opacity(0.5) : Color.red, lineWidth: 2).padding(-3))
                }
                .accessibilityLabel(on ? "Power ON. Tap to turn everything OFF" : "Power OFF. Tap to turn ON")
                VStack(alignment: .leading, spacing: 2) {
                    Text(on ? "POWER ON" : "POWER OFF")
                        .font(.headline.bold())
                        .foregroundColor(on ? .green : .red)
                    Text(on ? "Prices, signals, alerts and trading running" : "All stopped · open MT5 trades stay open")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if !on {
                        Text("Power ON keeps Auto Trade OFF until Start Trade")
                            .font(.caption2)
                            .foregroundColor(.gray)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassCard(radius: 14)
        }
    }
}

struct MT5ConnectTab: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject var store: PairsStore
    @State private var showClearExecLog = false
    let lotPresets: [Double] = [0.01, 0.02, 0.05, 0.10, 0.25, 0.50, 1.00, 2.00, 5.00, 10.00]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    MasterPowerButton(engine: engine)

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("METATRADER 5 BRIDGE")
                                .font(.caption.bold())
                                .foregroundColor(.yellow)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(engine.isMT5Connected ? Color.green : Color.red)
                                    .frame(width: 8, height: 8)
                                Text(engine.isMT5Connected ? "MT5 CONNECTED" : "DISCONNECTED")
                                    .font(.caption2.bold())
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .foregroundColor(engine.isMT5Connected ? .green : .red)
                            .glassChip(tint: (engine.isMT5Connected ? Color.green : Color.red).opacity(0.45))
                        }

                        Text(engine.mt5StatusMessage)
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.85))

                        Text(engine.liveSpreadLine)
                            .font(.caption)
                            .foregroundColor(.gray)

                        if engine.isMT5Connected && engine.mt5AccountBalance > 0 {
                            Divider().background(Color.white.opacity(0.08))
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("BALANCE").font(.caption2).foregroundColor(.gray)
                                    Text(String(format: "%.2f %@", engine.mt5AccountBalance, engine.mt5AccountCurrency))
                                        .font(.headline.bold().monospacedDigit())
                                        .foregroundColor(.white)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text("EQUITY").font(.caption2).foregroundColor(.gray)
                                    Text(String(format: "%.2f %@", engine.mt5AccountEquity, engine.mt5AccountCurrency))
                                        .font(.headline.bold().monospacedDigit())
                                        .foregroundColor(.green)
                                }
                            }
                        }
                    }
                    .padding()
                    .glassCard()


                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("AUTO-DETECT SIGNAL & TRADE")
                                    .font(.caption.bold())
                                    .foregroundColor(.gray)
                                Text(engine.isAutoTradeEnabled ? "RUNNING · Auto-Taking MT5 Positions" : "STOPPED · Manual Mode")
                                    .font(.headline.bold())
                                    .foregroundColor(engine.isAutoTradeEnabled ? .green : .orange)
                                Text(engine.lastOrderAttempt.isEmpty ? "Last order: none yet this session" : "Last order: " + engine.lastOrderAttempt)
                                    .font(.caption2)
                                    .foregroundColor(engine.lastOrderAttempt.contains("REFUSED") || engine.lastOrderAttempt.contains("NOT") ? .yellow : .gray)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("LOT SIZE").font(.caption2.bold()).foregroundColor(.gray)
                                Menu {
                                    ForEach(engine.currentLotRules.presets, id: \.self) { lot in
                                        Button(String(format: "%.2f Lot", lot)) {
                                            engine.setLot(lot)
                                        }
                                    }
                                } label: {
                                    HStack {
                                        Text(String(format: "%.2f", engine.mt5LotSize))
                                            .font(.subheadline.bold().monospacedDigit())
                                        Spacer()
                                        Image(systemName: "chevron.down").font(.caption2)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .foregroundColor(.white)
                                    .glassCard(radius: 10)
                                }
                            }
                            .disabled(engine.mt5AccountType == "BOTH")
                            .opacity(engine.mt5AccountType == "BOTH" ? 0.4 : 1.0)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("MT5 SYMBOL").font(.caption2.bold()).foregroundColor(.gray)
                                Menu {
                                    ForEach(store.connectSymbolMenu(current: engine.mt5Symbol), id: \.self) { sym in
                                        Button(sym) { engine.setSymbol(sym) }
                                    }
                                } label: {
                                    HStack {
                                        Text(engine.mt5Symbol)
                                            .font(.subheadline.bold())
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.7)
                                        Spacer()
                                        Image(systemName: "chevron.down").font(.caption2)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .foregroundColor(.yellow)
                                    .glassCard(radius: 10)
                                }
                            }
                            .disabled(engine.mt5AccountType == "BOTH")
                            .opacity(engine.mt5AccountType == "BOTH" ? 0.4 : 1.0)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("TARGET").font(.caption2.bold()).foregroundColor(.gray)
                                Picker("TP", selection: $engine.mt5TpMode) {
                                    Text("TP1").tag("TP1")
                                    Text("TP2").tag("TP2")
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("ACCOUNT TYPE").font(.caption2.bold()).foregroundColor(.gray)
                            Picker("Account", selection: Binding(
                                get: { engine.mt5AccountType },
                                set: { engine.setAccountType($0) }
                            )) {
                                Text("DEMO").tag("DEMO")
                                Text("REAL").tag("REAL")
                                Text("DEMO+REAL").tag("BOTH")
                            }
                            .pickerStyle(.segmented)

                            if engine.mt5AccountType == "BOTH" {
                                Text(engine.bothSummary)
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }


                            CustomLotControl(engine: engine)

                            SettingToggleRow(label: "Breakeven: move SL to entry once in profit", isOn: $engine.beEnabled)
                            if engine.beEnabled {
                                SettingStepperRow("Normal / Layers BE after $\(String(format: "%.2f", engine.beTriggerN))", value: $engine.beTriggerN, in: 0.5...20, step: 0.5)
                                SettingStepperRow("Scalp BE after $\(String(format: "%.2f", engine.beTriggerS))", value: $engine.beTriggerS, in: 0.5...20, step: 0.5)
                                SettingStepperRow("Bounce BE after $\(String(format: "%.2f", engine.beTriggerB))", value: $engine.beTriggerB, in: 0.5...20, step: 0.5)
                                Text("Tip: about half the way to TP")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                                Text("Per trade, separately for each strategy, measured after the spread (each moves only its own positions; Webhook / EA mode).")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }

                            SettingToggleRow(label: "Limit Entry: all methods", isOn: Binding(get: { engine.useLimitEntry }, set: { engine.setLimitEntryAll($0) }))
                            Text(engine.useLimitEntry
                                 ? "ON: pending LIMIT order at the signal price (better by the pullback below) with the app's SL/TP. If price is already at or better than that, it fills at market. An unfilled limit is deleted after the expiry. This switch sets every method; each method card also has its own \"Limit entry\" switch (now \(engine.limitMethodsOnCount) of \(engine.limitMethodTags.count) methods on LIMIT)."
                                 : "OFF: market orders. Each method card has its own \"Limit entry\" switch (now \(engine.limitMethodsOnCount) of \(engine.limitMethodTags.count) methods on LIMIT). The Level Scalper picks Stop or Limit on its own card.")
                                .font(.caption2)
                                .foregroundColor(engine.useLimitEntry ? .yellow : .gray)
                            if engine.useLimitEntry || engine.limitMethodsOnCount > 0 {
                                HStack(spacing: 8) {
                                    Text("Pullback before entry").font(.caption).foregroundColor(.white)
                                    Spacer(minLength: 4)
                                    Text(engine.limitOffsetUSD <= 0 ? "at signal price" : String(format: "$%.2f better", engine.limitOffsetUSD))
                                        .font(.caption.monospacedDigit()).foregroundColor(.yellow)
                                    Stepper("", onIncrement: { engine.objectWillChange.send(); engine.limitOffsetUSD = min(20, ((engine.limitOffsetUSD + 0.10) * 100).rounded() / 100) },
                                            onDecrement: { engine.objectWillChange.send(); engine.limitOffsetUSD = max(0, ((engine.limitOffsetUSD - 0.10) * 100).rounded() / 100) })
                                        .labelsHidden().fixedSize()
                                }
                                HStack(spacing: 8) {
                                    Text("Delete unfilled limit after").font(.caption).foregroundColor(.white)
                                    Spacer(minLength: 4)
                                    Text("\(engine.limitExpiryMin) min").font(.caption.monospacedDigit()).foregroundColor(.yellow)
                                    Stepper("", onIncrement: { engine.objectWillChange.send(); engine.limitExpiryMin = min(1440, engine.limitExpiryMin + (engine.limitExpiryMin >= 60 ? 15 : 5)) },
                                            onDecrement: { engine.objectWillChange.send(); engine.limitExpiryMin = max(5, engine.limitExpiryMin - (engine.limitExpiryMin > 60 ? 15 : 5)) })
                                        .labelsHidden().fixedSize()
                                }
                                Text("A pullback makes the price better but fills less often. A limit never fills if price runs away without coming back: that is the trade-off.")
                                    .font(.caption2).foregroundColor(.gray)
                                Text("Early cancel (bridge v3.52)").font(.caption.bold()).foregroundColor(.yellow).padding(.top, 4)
                                SettingToggleRow(label: "Cancel if price runs away", isOn: Binding(get: { engine.limitCancelRunOn }, set: { v in engine.objectWillChange.send(); engine.limitCancelRunOn = v }))
                                if engine.limitCancelRunOn {
                                    HStack(spacing: 8) {
                                        Text("Runs away by").font(.caption).foregroundColor(.white)
                                        Spacer(minLength: 4)
                                        Text(String(format: "$%.2f", engine.limitCancelRunUSD)).font(.caption.monospacedDigit()).foregroundColor(.yellow)
                                        Stepper("", onIncrement: { engine.objectWillChange.send(); engine.limitCancelRunUSD = min(50, ((engine.limitCancelRunUSD + 0.50) * 100).rounded() / 100) },
                                                onDecrement: { engine.objectWillChange.send(); engine.limitCancelRunUSD = max(0.5, ((engine.limitCancelRunUSD - 0.50) * 100).rounded() / 100) })
                                            .labelsHidden().fixedSize()
                                    }
                                }
                                Text(engine.limitCancelRunOn
                                     ? String(format: "ON: a BUY limit is deleted when the price rises $%.2f above it, a SELL limit when it falls $%.2f below it, without filling (the move is gone).", engine.limitCancelRunUSD, engine.limitCancelRunUSD)
                                     : "OFF: an unfilled limit waits until the expiry above.")
                                    .font(.caption2).foregroundColor(.gray)
                                SettingToggleRow(label: "Cancel on opposite signal", isOn: Binding(get: { engine.limitCancelOppOn }, set: { v in engine.objectWillChange.send(); engine.limitCancelOppOn = v }))
                                Text(engine.limitCancelOppOn
                                     ? "ON: when the SAME method sends an order the other way, its unfilled limit is deleted first (other methods' limits stay)."
                                     : "OFF: an opposite signal does not touch the waiting limit.")
                                    .font(.caption2).foregroundColor(.gray)
                                Text("Both apply to limits placed after you switch them on. A filled limit is a normal trade: its stop loss protects it.")
                                    .font(.caption2).foregroundColor(.gray)
                            }

                            if !engine.riskStatus.isEmpty {
                                Text(engine.riskStatus)
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            }
                        }

                        Button {
                            engine.toggleAutoTrade()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: engine.isAutoTradeEnabled ? "stop.fill" : "play.fill")
                                Text(engine.isAutoTradeEnabled ? "Stop Auto Trade" : "Start Trade")
                            }
                            .font(.headline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .glassProminentButton(tint: (engine.isAutoTradeEnabled ? Color.red : Color.green).opacity(engine.isMT5Connected && engine.masterPowerOn ? 1.0 : 0.72))
                        .foregroundColor(engine.isAutoTradeEnabled ? .white : .black)
                        .disabled(!engine.isMT5Connected || !engine.masterPowerOn)

                        if !engine.masterPowerOn {
                            Text("Power is OFF · no orders are sent to any account")
                                .font(.caption.bold())
                                .foregroundColor(.red)
                        }

                        if engine.isMT5Connected {
                            Button {
                                let dir = engine.liveSetupBias
                                let tp = engine.mt5TpMode == "TP2" ? engine.liveTP2 : engine.liveTP1
                                Task {
                                    await engine.executeTestOnTargets(
                                        direction: dir,
                                        entry: engine.liveEntry > 0 ? engine.liveEntry : engine.spotPrice,
                                        sl: engine.liveSL,
                                        tp: tp,
                                        timeframe: engine.activeSignalTimeframe
                                    )
                                }
                            } label: {
                                Text("Send 1-Tap Test Order (\(engine.liveSetupBias) \(engine.lotSummary))")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                            }
                            .glassButton()
                            .foregroundColor(.yellow)
                            .disabled(!engine.masterPowerOn || engine.testOrderCooling)
                            .opacity(engine.masterPowerOn && !engine.testOrderCooling ? 1.0 : 0.5)
                        }
                    }
                    .padding()
                    .glassCard()


                    VStack(alignment: .leading, spacing: 12) {
                        Text("MT5 ACCOUNT SIGN IN")
                            .font(.caption.bold())
                            .foregroundColor(.gray)

                        Picker("Bridge Type", selection: $engine.mt5ConnectionMode) {
                            Text("MetaApi Cloud").tag("MetaApi Cloud")
                            Text("Custom Webhook / EA").tag("Custom Webhook / EA")
                        }
                        .pickerStyle(.segmented)

                        VStack(spacing: 10) {
                            TextField("", text: $engine.mt5Server, prompt: Text("Broker Server (e.g. XMGlobal-MT5 7)").foregroundColor(Color.white.opacity(0.45)))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(12)
                                .fxField()

                            TextField("", text: $engine.mt5Login, prompt: Text("MT5 Login ID (Account Number)").foregroundColor(Color.white.opacity(0.45)))
                                .keyboardType(.numberPad)
                                .padding(12)
                                .fxField()

                            if engine.mt5ConnectionMode == "MetaApi Cloud" {
                                SecureField("", text: $engine.mt5Password)
                                    .fxSecureField(placeholder: "MT5 Trading Password", isEmpty: engine.mt5Password.isEmpty)

                                SecureField("", text: $engine.mt5ApiToken)
                                    .fxSecureField(placeholder: "MetaApi Auth Token (from app.metaapi.cloud)", isEmpty: engine.mt5ApiToken.isEmpty)

                                TextField("", text: $engine.mt5AccountId, prompt: Text("MetaApi Account ID (Optional - auto-created if empty)").foregroundColor(Color.white.opacity(0.45)))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .fxField()
                            } else {
                                TextField("", text: $engine.mt5WebhookUrl, prompt: Text("Webhook / EA Bridge URL (https://ntfy.sh/...)").foregroundColor(Color.white.opacity(0.45)))
                                    .keyboardType(.URL)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .fxField()

                                SecureField("", text: $engine.mt5WebhookSecret)
                                    .fxSecureField(placeholder: "Webhook secret (same value in your EA)", isEmpty: engine.mt5WebhookSecret.isEmpty)

                                SecureField("", text: $engine.ntfyAccessToken)
                                    .fxSecureField(placeholder: "ntfy access token (tk_..., paid plan - optional)", isEmpty: engine.ntfyAccessToken.isEmpty)

                                if engine.usesBridgeChart {
                                    TextField("", text: $engine.mt5StreamUrl, prompt: Text("GOLD24-7 chart topic URL (blank = same as above)").foregroundColor(Color.white.opacity(0.45)))
                                        .keyboardType(.URL)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .padding(12)
                                        .fxField()
                                }
                            }
                        }

                        HStack(spacing: 10) {
                            Button {
                                Task {
                                    await engine.signInAndConnectMT5()
                                }
                            } label: {
                                HStack {
                                    if engine.isMT5Connecting {
                                        ProgressView().tint(.black)
                                    }
                                    Text(engine.isMT5Connected ? "Reconnect MT5" : "Sign In & Connect MT5")
                                }
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                            }
                            .glassProminentButton(tint: .yellow)
                            .foregroundColor(.black)
                            .disabled(engine.isMT5Connecting || !engine.masterPowerOn)

                            if engine.isMT5Connected {
                                Button("Sign Out") {
                                    engine.signOutMT5()
                                }
                                .font(.subheadline.bold())
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .glassButton()
                                .foregroundColor(.red)
                            }
                        }
                    }
                    .padding()
                    .glassCard()


                    if !engine.mt5OpenPositions.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("LIVE OPEN MT5 POSITIONS")
                                .font(.caption.bold())
                                .foregroundColor(.gray)

                            LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(engine.mt5OpenPositions) { pos in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(pos.type) \(pos.symbol) · \(String(format: "%.2f", pos.volume)) Lot")
                                            .font(.subheadline.bold())
                                            .foregroundColor(pos.type == "BUY" ? .green : .red)
                                        Text(String(format: "Open: %.2f · SL: %.2f · TP: %.2f", pos.openPrice, pos.sl, pos.tp))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(.gray)
                                    }
                                    Spacer()
                                    Text(String(format: "%+.2f", pos.profit))
                                        .font(.headline.bold().monospacedDigit())
                                        .foregroundColor(pos.profit >= 0 ? .green : .red)
                                }
                                .padding(10)
                                .background(Color.white.opacity(0.05))
                                .cornerRadius(10)
                            }
                            }
                        }
                        .padding()
                        .glassCard()

                    }

                    SettingsCopyCard(engine: engine)      // 4.18.0
                    AppIconPickerCard()

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("MT5 AUTO-EXECUTION LOG")
                                .font(.caption.bold())
                                .foregroundColor(.gray)
                            Spacer()
                            if !engine.mt5ExecutionLogs.isEmpty {
                                Button {
                                    showClearExecLog = true
                                } label: {
                                    Text("Clear")
                                        .font(.caption.bold())
                                        .foregroundColor(.yellow)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Color.yellow.opacity(0.15))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear auto-execution log")
                            }
                        }

                        if engine.mt5ExecutionLogs.isEmpty {
                            Text("No orders sent yet. Tap Start Trade above—when a \(engine.requiredVotesCount)/\(engine.activeRulesCount) signal locks on \(engine.activeSignalTimeframe), it will execute automatically on your MT5 account.")
                                .font(.caption)
                                .foregroundColor(.gray)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(engine.mt5ExecutionLogs) { log in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("\(log.side) \(log.symbol) (\(String(format: "%.2f", log.lot)) Lot)")
                                            .font(.subheadline.bold())
                                            .foregroundColor(log.side == "BUY" ? .green : .red)
                                        Spacer()
                                        Text(log.status)
                                            .font(.caption2.bold())
                                            .foregroundColor(log.status.contains("FILLED") || log.status.contains("EXECUTED") || log.status.contains("SENT") ? .green : .orange)
                                    }
                                    Text(String(format: "%@ · Entry: %.2f · SL: %.2f · TP: %.2f", log.time, log.entry, log.sl, log.tp))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(.gray)
                                    if !log.source.isEmpty || !log.tag.isEmpty {
                                        Text([log.tag, log.source].filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption2)
                                            .foregroundColor(.gray)
                                    }
                                }
                                .padding(10)
                                .background(Color.white.opacity(0.05))
                                .cornerRadius(10)
                            }
                            }
                        }
                    }
                    .padding()
                    .glassCard()

                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .glassCardGroup()
            }
            .tabScrollClearance()
            .fxNavyScroll()
            .refreshable {
                await engine.refreshMT5AccountAndPositions()
            }
            .navigationTitle("MT5 Connect")
            .fxLargeTitle()
            .confirmationDialog("Clear the auto-execution log?", isPresented: $showClearExecLog, titleVisibility: .visible) {
                Button("Clear \(engine.mt5ExecutionLogs.count) entries", role: .destructive) { engine.clearExecutionLog() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This only deletes the log list on this iPhone. Open trades, orders, Auto Trade and settings are not affected.")
            }
            .alert("Start auto-trading on a REAL account?", isPresented: $engine.showRealConfirm) {
                Button("Cancel", role: .cancel) { }
                Button("Start on REAL", role: .destructive) { engine.confirmRealAndStart() }
            } message: {
                Text("Signals will open real positions with real money. Make sure your EA is attached to your REAL account and its secret matches this app.")
            }
        }
        .fxThemedCanvas()
    }

}

// Shows alerts as a banner with sound even while the app is open (iOS hides them by default without a delegate).
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

// MARK: - Analyze tab (3.2.29): READ-ONLY candle + settings access for the view-only Analyze tab.
// Same candle sources the app already uses (GOLD24-7 bridge series, or the Yahoo GC=F history shifted to the live spot).
// No new endpoint, no ntfy publish, no order path, no Auto Trade change.
extension RealtimeGoldEngine {
    @MainActor
    func analyzeLoadCandles() async -> (bars: [Int: [GoldCandle]], source: String) {
        var out: [Int: [GoldCandle]] = [:]
        let keep = 500
        func shifted(_ bars: [GoldCandle], by basis: Double) -> [GoldCandle] {
            guard basis != 0 else { return bars }
            return bars.map { GoldCandle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume) }
        }
        func yahooClosed(_ interval: String, _ range: String, _ sec: Double, anchor: Double) async -> [GoldCandle] {
            let raw = await fetchYahooCandles(interval: interval, range: range)
            guard let lastRaw = raw.last else { return [] }
            let basis = anchor > 2000 ? anchor - lastRaw.close : 0
            return shifted(Self.closedYahooBars(raw, barSeconds: sec), by: basis)
        }
        let bridge = usesBridgeChart
        if bridge {
            for tf in [5, 15, 30, 60] {
                if let s = bridgeSeries[tf], !s.isEmpty, !bridgeGapTFs.contains(tf) { out[tf] = Array(s.suffix(keep)) }
            }
            let anchor = streamBid > 2000 ? (streamAsk > streamBid ? (streamBid + streamAsk) / 2 : streamBid) : (out[60]?.last?.close ?? 0)
            let h1y = await yahooClosed("60m", "3mo", 3600, anchor: anchor)
            out[240] = Array(ProDetectors.resample(h1y, minutes: 240, barSeconds: 3600).suffix(keep))
            return (out, "XM GOLD24-7 bridge candles (4H from 1H futures history shifted to the bridge price)")
        }
        let anchor = spotPrice
        var h1full: [GoldCandle] = []
        for (tf, iv, rg) in [(5, "5m", "5d"), (15, "15m", "10d"), (30, "30m", "1mo"), (60, "60m", "3mo")] {
            let bars = await yahooClosed(iv, rg, Double(tf * 60), anchor: anchor)
            if tf == 60 { h1full = bars }
            if !bars.isEmpty { out[tf] = Array(bars.suffix(keep)) }
        }
        // 4H needs ~205+ bars for EMA 200: built from the full 3-month 1H history, not the trimmed copy
        if !h1full.isEmpty { out[240] = Array(ProDetectors.resample(h1full, minutes: 240, barSeconds: 3600).suffix(keep)) }
        return (out, "XAU/USD spot (futures history shifted to the live spot, about 10 min delayed)")
    }

    @MainActor
    func analyzeSettingsSnapshot() -> AnalyzeSettings {
        var s = AnalyzeSettings()
        let ids = ["h1", "m15", "ema20", "ema50", "ema200", "vwap", "rsi", "macd", "adx", "breakout",
                   "b_ext", "b_rsi", "b_bb", "b_turn", "b_macd", "b_sweep", "b_level", "s_ema", "s_rsi", "s_macd", "s_break"]
        for id in ids { s.rules[id] = isRuleEnabled(id) }
        s.scalpTrend15 = scalpTrendOn("s_15")
        s.scalpTrend5 = scalpTrendOn("s_5")
        s.consensusPct = signalConsensusPct
        s.normalPullbackOnly = normalPullbackOnly
        s.normalSessionOnly = normalSessionOnly
        s.tpMode = mt5TpMode
        s.bounceTP1 = bounceTP1
        s.bounceTP2 = bounceTP2
        s.scalpMinVotes = scalpMinVotes
        s.scalpSmallMode = scalpSmallMode
        s.scalpSmallSL = scalpSmallSL
        s.scalpSmallTP = scalpSmallTP
        s.scalpSessionOnly = scalpSessionOnly
        s.sniperStrictV3 = sniperStrictV3
        s.sniperSessionOnly = sniperSessionOnly
        s.proRR = proRR
        s.smallTrendTrend = smallTrendTrend
        s.breakoutMaxStop = breakoutMaxStop
        s.lbExitMode = levelBounceExitMode == 1 ? 1 : 0
        s.lbSL = levelBounceSLClamped
        s.lbTP = levelBounceTPClamped
        s.lbTrend = levelBounceTrend
        s.aiSetups = Set(aiSetupsPayload.split(separator: ",").map { String($0) })
        s.layersCount = layersCountClamped
        s.wide = AnalyzeTrade.wide      // 4.17.0
        s.btResults = BacktestResultsStore.shared.results
        s.structInputs = structInputsForAnalyze()            // 3.2.38
        s.goldRH1 = structMergedSeries([60], live: false)[60]  // 3.2.39: Gold strategy R
        for w in WatchSetup.allCases {                                                     // 3.2.40: morning setups
            if !watchOn(w) { s.watchOff.insert(w.rawValue) }
            s.watchTF[w.rawValue] = MorningTrade.tf(w)
            if MorningTrade.allowTrades(w) { s.watchTrade.insert(w.rawValue) }
        }
        for st in AnalyzeStrategy.allCases {                                               // 3.2.40: why a method is not trading (it is still drawn)
            if !masterPowerOn { s.tradeOff[st.rawValue] = "Power OFF" }
            else if !isAutoTradeEnabled { s.tradeOff[st.rawValue] = "Auto Trade OFF" }
            else if !methodSwitchOn(st.btMethod.tag) { s.tradeOff[st.rawValue] = "trade switch OFF" }
        }
        for m in BTMethod.allCases {
            if !BacktestGate.gateOn(m) { s.btGateOff.insert(m.rawValue) }
            if AutoPick.on, NewStrategy.allCases.contains(where: { AutoPick.owned.contains($0.rawValue) && BTMethod.of($0) == m }) { s.btGateOff.insert(m.rawValue) }   // 4.7.0: Auto Pick methods trade without the 1y gate
            s.btLookback[m.rawValue] = BacktestGate.lookback(m)
        }
        return s
    }

    /// Live price for the Analyze header (bid like the big price, or the spot mid).
    /// 3.2.33: the MT5 bid of your gold symbol when an ABARS message is fresh; between them the app's live price plus the
    /// MT5 offset measured when the bars arrived (no extra ntfy traffic); otherwise the old source.
    var analyzeLivePrice: Double {
        let now = Date().timeIntervalSince1970
        if analyzeMT5Bid > 0 && now - analyzeMT5BidTime < 90 { return analyzeMT5Bid }
        let ref = analyzeAppLiveBid
        if analyzeMT5BasisTime > 0 && now - analyzeMT5BasisTime < 3600 && ref > 0 { return ref + analyzeMT5Basis }
        return usesBridgeChart ? (bridgePriceFresh ? streamBid : 0) : spotPrice
    }
    var analyzeLiveSource: String {
        let now = Date().timeIntervalSince1970
        let sym = analyzeMT5Symbol.isEmpty ? "gold" : analyzeMT5Symbol
        if analyzeMT5Bid > 0 && now - analyzeMT5BidTime < 90 { return "MT5 \(sym) bid" }
        if analyzeMT5BasisTime > 0 && now - analyzeMT5BasisTime < 3600 && analyzeAppLiveBid > 0 { return "live feed + MT5 \(sym) offset" }
        return "fallback: " + feedShortName
    }
    private var analyzeAppLiveBid: Double { bidPrice > 0 ? bidPrice : spotPrice }

    /// ABARS = {"source":"MT5","type":"ABARS","symbol":..,"bid":..,"ask":..,"t":..,"s":[{tf,t0,p0,u,q,g}]} (same compact series as TFB).
    func ingestAnalyzeBars(fromNtfy text: String) {
        var changed = false
        let now = Date().timeIntervalSince1970
        for line in text.split(whereSeparator: { $0.isNewline }) where line.contains("ABARS") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let msg = obj["message"] as? String,
                  let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any],
                  (m["source"] as? String) == "MT5", (m["type"] as? String) == "ABARS",
                  let list = m["s"] as? [[String: Any]] else { continue }
            let t = min((m["t"] as? NSNumber)?.doubleValue ?? 0, now)
            let inc = ((m["inc"] as? NSNumber)?.intValue ?? 0) == 1          // bridge v3.43 LIVEBARS: the last 4 closed bars at the candle close
            for item in list {
                guard let (tf, bars) = BridgeStream.decodeSeries(item), [5, 15, 30, 60, 240].contains(tf) else { continue }
                if inc {
                    // merge only when it connects to the series we hold (at least one of the 3 older bars is already in it)
                    guard var cur = analyzeMT5Series[tf], cur.count >= 60 else { analyzeNeedFull.insert(tf); continue }
                    guard t >= (analyzeMT5ReceivedAt[tf] ?? 0), let firstNew = bars.first?.time else { continue }
                    let have = Set(cur.suffix(12).map { $0.time.timeIntervalSince1970 })
                    // does not connect (we missed bars while in the background): never glue it on; ask for the full series instead
                    guard bars.dropLast().contains(where: { have.contains($0.time.timeIntervalSince1970) }) else { analyzeNeedFull.insert(tf); continue }
                    cur.removeAll { $0.time >= firstNew }
                    cur.append(contentsOf: bars)
                    analyzeMT5Series[tf] = Array(cur.suffix(400))
                    analyzeMT5ReceivedAt[tf] = t
                    changed = true
                    continue
                }
                if t >= (analyzeMT5ReceivedAt[tf] ?? 0) {
                    analyzeMT5Series[tf] = bars
                    analyzeMT5ReceivedAt[tf] = t
                    analyzeNeedFull.remove(tf)
                    changed = true
                }
            }
            if let sym = m["symbol"] as? String, !sym.isEmpty { analyzeMT5Symbol = sym }
            let bid = (m["bid"] as? NSNumber)?.doubleValue ?? 0
            if bid > 0 && t >= analyzeMT5BidTime {
                analyzeMT5Bid = bid
                analyzeMT5BidTime = t
                let ref = analyzeAppLiveBid
                if now - t < 120 && ref > 0 && abs(bid - ref) < 60 {
                    analyzeMT5Basis = bid - ref
                    analyzeMT5BasisTime = now
                }
            }
        }
        if changed { analyzeMT5Stamp &+= 1 }
    }

    /// 3.2.36: the first recent hole (last 150 bars) in an XM series that is still worth waiting for. A hole the EA has been asked about
    /// twice and answered with a full series that still lacks those bars is a real broker gap (holiday): it stops blocking, but the
    /// chart still never draws a candle across it.
    func analyzeBlockingGap(tf: Int, bars: [GoldCandle]) -> BarGaps.Gap? {
        for g in BarGaps.holes(bars, tf: tf, lastBars: 150) {
            if let t = analyzeGapTries["\(tf)|\(Int(g.after))"], t.n >= 2, (analyzeMT5ReceivedAt[tf] ?? 0) > t.at { continue }
            return g
        }
        return nil
    }

    /// 3.2.36: re-requests the FULL XM series (ANALYZE, read-only, same publish gate) of every timeframe that (a) has a hole in its recent
    /// bars, (b) got a LIVEBARS push that did not connect to what we hold, or (c) on return from the background is older than 2 candles.
    /// At most one message per 45 s (15 s on return), 60 s per timeframe, 4 asks per hole, 80 per day.
    @MainActor
    func analyzeBackfillIfDue(foreground: Bool = false) async {
        guard masterPowerOn else { return }
        let now = Date().timeIntervalSince1970
        guard now >= publishPausedUntil, now - analyzeBackfillLast >= (foreground ? 15 : 45) else { return }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        if day != analyzeBackfillDay { analyzeBackfillDay = day; analyzeBackfillToday = 0 }
        guard analyzeBackfillToday < 80 else { return }
        let closed = Self.goldMarketScheduledClosed()
        var mask = 0
        var keys: [String] = []
        for (i, tf) in [5, 15, 30, 60, 240].enumerated() {
            guard let s = analyzeMT5Series[tf], s.count >= 60, now - (analyzeLastRequest[tf] ?? 0) >= 60 else { continue }
            var want = analyzeNeedFull.contains(tf)
            if let g = analyzeBlockingGap(tf: tf, bars: s) {
                let k = "\(tf)|\(Int(g.after))"
                if (analyzeGapTries[k]?.n ?? 0) < 4 { want = true; keys.append(k) }
            }
            if foreground, !closed, let last = s.last, last.time.timeIntervalSince1970 + Double(tf * 60) * 2 + 90 < now { want = true }
            if want { mask |= (1 << i) }
        }
        guard mask != 0 else { return }
        let commandURL = normalizedWebhookURL()
        guard !commandURL.isEmpty, let url = URL(string: commandURL) else { return }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "ANALYZE", "source": "APP", "mask": mask, "ts": Int(now)])
        analyzeBackfillLast = now
        analyzeBackfillToday += 1
        analyzeLastAnyRequest = now
        for (i, tf) in [5, 15, 30, 60, 240].enumerated() where mask & (1 << i) != 0 { analyzeLastRequest[tf] = now }
        if await gatedPublish(req) {
            for k in keys { analyzeGapTries[k] = (n: (analyzeGapTries[k]?.n ?? 0) + 1, at: now) }
        }
    }

    /// Asks the EA (bridge v3.41) for Analyze bars, only while the Analyze tab is open and only when a timeframe is missing
    /// or older than max(its own length, 10 min). One small publish; the EA answers one message per timeframe.
    /// Needs Power ON (the topic is only read then). App cap: 30 requests per day, at least 2 min apart.
    @MainActor
    func analyzeRequestMT5IfDue(selectedTF: Int) async {
        await analyzeBackfillIfDue()
        guard masterPowerOn, UIApplication.shared.applicationState == .active else { return }
        let now = Date().timeIntervalSince1970
        guard now - analyzeLastAnyRequest >= 120, now >= publishPausedUntil else { return }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        if day != analyzeRequestDay { analyzeRequestDay = day; analyzeRequestsToday = 0 }
        guard analyzeRequestsToday < 60 else { return }      // 3.2.39: 60 (was 30), the mask now also covers 15M / 1H / stale timeframes
        let closed = Self.goldMarketScheduledClosed()
        var mask = 0
        for (i, tf) in [5, 15, 30, 60, 240].enumerated() {
            let have = (analyzeMT5Series[tf]?.count ?? 0) >= 60
            let age = now - (analyzeMT5ReceivedAt[tf] ?? 0)
            let since = now - (analyzeLastRequest[tf] ?? 0)
            let refresh = Double(max(tf * 60, 600))
            // 3.2.39 FIX: before, only the SELECTED timeframe was refreshed; the others relied on bridge v3.43 LIVEBARS pushes. On
            // bridge v3.42 (no LIVEBARS) they went stale, analyzeLoadCandlesMT5 dropped them after max(3 candles, 2 h) and, as almost
            // every strategy also needs XM 15M + 1H bars, the tab showed results / candles only where fresh bars still arrived (5M).
            // Now the selected timeframe, 15M and 1H (needed by most strategies) and any timeframe close to going stale are refreshed.
            let maxAge = max(Double(tf * 60) * 3, 7200)
            let wanted = tf == selectedTF || tf == 15 || tf == 60 || age >= maxAge * 0.6
            let due = have ? (!closed && wanted && age >= refresh && since >= refresh) : (since >= 600)
            if due { mask |= (1 << i) }
        }
        guard mask != 0 else { return }
        let commandURL = normalizedWebhookURL()
        guard !commandURL.isEmpty, let url = URL(string: commandURL) else { return }
        var req = URLRequest(url: url)
        applyNtfyAuth(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.setValue("no", forHTTPHeaderField: "Firebase")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "ANALYZE", "source": "APP", "mask": mask,
                                                                     "ts": Int(now)])
        analyzeLastAnyRequest = now
        analyzeRequestsToday += 1
        for (i, tf) in [5, 15, 30, 60, 240].enumerated() where mask & (1 << i) != 0 { analyzeLastRequest[tf] = now }
        _ = await gatedPublish(req)
    }

    /// 3.2.33: Analyze candles per timeframe: MT5 bars of your gold symbol (ABARS) when present and recent, otherwise the
    /// old source (GOLD24-7 bridge series / Yahoo history shifted to the live price) as a labelled fallback.
    @MainActor
    func analyzeLoadCandlesMT5() async -> (bars: [Int: [GoldCandle]], sources: [Int: String], updated: [Int: TimeInterval]) {
        let now = Date().timeIntervalSince1970
        let closed = Self.goldMarketScheduledClosed()
        var out: [Int: [GoldCandle]] = [:]
        var src: [Int: String] = [:]
        var upd: [Int: TimeInterval] = [:]
        let sym = analyzeMT5Symbol.isEmpty ? "gold" : analyzeMT5Symbol
        for tf in [5, 15, 30, 60, 240] {
            guard let s = analyzeMT5Series[tf], s.count >= 60, let at = analyzeMT5ReceivedAt[tf] else { continue }
            let maxAge = max(Double(tf * 60) * 3, 7200)
            if closed || now - at < maxAge {
                out[tf] = s
                src[tf] = "MT5 \(sym)"
                upd[tf] = at
            }
        }
        if out.count < 5 {
            let fb = await analyzeLoadCandles()
            for (tf, bars) in fb.bars where out[tf] == nil {
                out[tf] = bars
                src[tf] = "fallback: " + fb.source
            }
        }
        return (out, src, upd)
    }
}
