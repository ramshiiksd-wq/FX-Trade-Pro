import SwiftUI
import UIKit

// 4.9.0: ANALYZE TRADE (Analyze tab). OFF by default.
// Every confirmed Analyze signal on 15M / 30M / 1H of a method + timeframe you switched ON here is sent to MT5 at once,
// even when the backtest is red ("blocked by backtest"), with the Analyze setup's own SL and TP.
// Skipped on purpose for these orders: backtest gate, Max SL cap, Small SL, the method's own card switch, the app's per-method
// max positions, the app's trading-hours rule, "Analyze only" and the one-order-per-5-s spacing (orders queue ~1 s apart).
// Still required: Power ON, Auto Trade ON, MT5 connected, a valid SL / TP. The EA keeps its own safety limits
// (max per direction of all strategies, max spread, its own caps for a few tags).
// 4H never trades from here; 5M has its own buttons (default OFF). Auto Pick and every other option are unchanged.

enum AnalyzeTrade {
    static let d = UserDefaults.standard
    static let tfs = [5, 15, 30, 60, 240]     // 4.9.1: 4H added (own ON/OFF, default OFF)          // 4.9.0: 5M added back as its own ON/OFF (default OFF); 4H never
    static var on: Bool { get { d.bool(forKey: "at_on") && !AgainstTrade.anyOn }      // 4.19.0: never together with the Against tab
                          set { d.set(newValue, forKey: "at_on"); if newValue { AgainstTrade.on = false; AgainstTrade.fail = false; AgainstTrade.now = false } } }
    /// 4.9.0: only Analyze Trade orders go out (every other app method and the EA's own methods stop). Default OFF.
    static var only: Bool { get { d.bool(forKey: "at_only") } set { d.set(newValue, forKey: "at_only") } }
    /// 4.17.0: Wide SL / TP for new Analyze signals (boxes, orders, results). Default OFF.
    static var wide: Bool { get { d.bool(forKey: "at_wide") } set { d.set(newValue, forKey: "at_wide") } }
    static var onlyActive: Bool { AgainstTrade.anyOn || (on && only) }
    static func key(_ st: AnalyzeStrategy, _ tf: Int) -> String { "at_allow_\(st.rawValue)_\(tf)" }
    static func allowed(_ st: AnalyzeStrategy, _ tf: Int) -> Bool { tfs.contains(tf) && d.bool(forKey: key(st, tf)) }
    static func setAllowed(_ st: AnalyzeStrategy, _ tf: Int, _ v: Bool) { d.set(v, forKey: key(st, tf)) }
    /// Methods that can trade from here (watch-only setups never trade).
    static var methods: [AnalyzeStrategy] { AnalyzeStrategy.allCases.filter { $0.watch == nil } }
    static var onCount: Int { methods.reduce(0) { n, st in n + tfs.filter { allowed(st, $0) }.count } }

    static var sent: [String: TimeInterval] {
        get { (d.dictionary(forKey: "at_sent") as? [String: TimeInterval]) ?? [:] }
        set {
            let cut = Date().timeIntervalSince1970 - 3 * 86400
            d.set(newValue.filter { $0.value >= cut }, forKey: "at_sent")
        }
    }
    static var log: [String] {
        get { d.stringArray(forKey: "at_log") ?? [] }
        set { d.set(Array(newValue.prefix(40)), forKey: "at_log") }
    }
    static func note(_ s: String) { log = [SetupLock.dubaiHM(Date().timeIntervalSince1970) + " · " + s] + log }

    struct Signal { let st: AnalyzeStrategy; let tf: Int; let side: Int; let entry: Double; let sl: Double; let tp: Double
        let confirmedAt: TimeInterval; let id: String; var wide = false }

    /// Fresh confirmed signals (blocked by backtest or not, conflict or not) of the switched-ON method + timeframes.
    static func signals(results: [String: AnalyzeResult], now: TimeInterval, all: Bool = false) -> [Signal] {
        var out: [String: Signal] = [:]
        for st in methods where !(all && st.falseBreak) {      // 4.21.0: the false breaks are never traded the other way
            for tf in tfs where all ? st.runs(on: tf) : allowed(st, tf) {
                let fresh = Double(tf) * 60 + 90            // only a signal confirmed within the last candle (never an old one)
                // 1) the confirmation memory: keeps the setup even when the backtest held it back or a conflict hid it
                if let s = SetupLockStore.shared.get("\(st.rawValue)|\(tf)").setup, s.active, s.entry > 0, s.sl > 0, s.tp > 0,
                   now - s.confirmedAt <= fresh, now - s.confirmedAt >= -60 {
                    let id = "\(st.rawValue)|\(tf)|\(Int(s.signalOpen))|\(s.side)"
                    out[id] = Signal(st: st, tf: tf, side: s.side, entry: s.entry, sl: s.sl, tp: s.tp, confirmedAt: s.confirmedAt, id: id, wide: s.wide == true)
                    continue
                }
                // 2) methods with their own path (structure / Gold R): the live result
                if let r = results["\(st.rawValue)|\(tf)"], r.state != 0, r.entry > 0, r.sl > 0, r.tp > 0, let t = r.signalTime {
                    let conf = t.timeIntervalSince1970 + Double(r.signalTF) * 60
                    guard now - conf <= fresh else { continue }
                    let id = "\(st.rawValue)|\(tf)|\(Int(t.timeIntervalSince1970))|\(r.state)"
                    out[id] = Signal(st: st, tf: tf, side: r.state, entry: r.entry, sl: r.sl, tp: r.tp, confirmedAt: conf, id: id)
                }
            }
        }
        return out.values.sorted { $0.confirmedAt < $1.confirmedAt }
    }
}

extension RealtimeGoldEngine {
    /// Sends every new fresh signal once. Safe to call after any Analyze scan.
    @MainActor
    func analyzeTradeSend(_ results: [String: AnalyzeResult]) async {
        await againstScan(results)          // 4.19.0
        guard AnalyzeTrade.on else { return }
        let now = Date().timeIntervalSince1970
        var sent = AnalyzeTrade.sent
        let list = AnalyzeTrade.signals(results: results, now: now).filter { sent[$0.id] == nil }
        guard !list.isEmpty else { return }
        for s in list { sent[s.id] = now }          // mark first: a signal is never sent twice
        AnalyzeTrade.sent = sent
        let live = analyzeLivePrice
        for s in list {
            let side = s.side > 0 ? "BUY" : "SELL"
            let name = "\(s.st.title) \(AnalyzeTF.label(s.tf)) \(side)"
            // price already at / past SL or TP: the setup is over, no order
            let tfl = AnalyzeTF.label(s.tf)
            if live > 0 && (Double(s.side) * (live - s.sl) <= 0 || Double(s.side) * (s.tp - live) <= 0) {
                let why = "price \(String(format: "%.2f", live)) already past SL / TP"
                AnalyzeTrade.note("\(name) skipped: " + why)
                SignalJournal.shared.record(source: "Analyze Trade", method: s.st.title, tf: tfl, side: side, entry: s.entry, sl: s.sl, tp: s.tp,
                                            status: "BLOCKED", reason: why)
                continue
            }
            // 4.14.0: FVG 50% is a LIMIT order at the middle of the gap (4 h expiry, cancelled when price runs 3 ATR away), as tested
            let isLimit = s.st == .fvgCE
            let ownRisk: Double = abs(s.entry - s.sl) / (s.wide ? WideSL.slFactor : 1.0)      // 4.17.0: the method's own stop distance
            let runaway: Double = (min(max(ownRisk * 2.0, 2.0), 50.0) * 100.0).rounded() / 100.0
            var extras: [String: Any] = [:]
            if isLimit { extras = ["limitEntry": 1, "limitExpiryOverride": 240, "limitRunawayOverride": runaway] }
            let ok = await executeMT5Trade(direction: side, entry: isLimit ? s.entry : (live > 0 ? live : s.entry), sl: s.sl, tp: s.tp,
                                           timeframe: AnalyzeTF.label(s.tf), strategyTag: s.st.analyzeTag ?? s.st.btMethod.tag, extras: extras, direct: true)
            var sentText: String = isLimit ? "LIMIT order sent to MT5" : "order sent to MT5"
            if s.wide { sentText += " · Wide SL / TP" }
            // 4.9.0 Signal log: every Analyze Trade order, SENT or BLOCKED with why (Auto Trade OFF, MT5, invalid SL/TP, ...); TP / SL followed
            SignalJournal.shared.record(source: "Analyze Trade", method: s.st.title, tf: tfl, side: side, entry: isLimit ? s.entry : (live > 0 ? live : s.entry), sl: s.sl, tp: s.tp,
                                        status: ok ? "SENT" : "BLOCKED", reason: ok ? sentText : lastOrderAttempt)
            let levels: String = String(format: "SL %.2f TP %.2f", s.sl, s.tp)
            let noteText: String = ok ? (s.wide ? "SENT WIDE · " : "SENT · ") + levels : "NOT sent: " + lastOrderAttempt
            AnalyzeTrade.note("\(name) " + noteText)
        }
        objectWillChange.send()
    }

    /// Runs the Analyze scan (closed candles) and sends. `force` = a new XM bar just closed.
    @MainActor
    func analyzeTradeIfDue(force: Bool = false) async {
        // 4.9.0: a new closed XM bar always runs the Analyze scan (results log + TP stats), as the hidden Analyze tab used to do;
        // orders only when Analyze Trade is ON (checked in analyzeTradeSend)
        guard AnalyzeTrade.on || AgainstTrade.anyOn || force else { return }
        let now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: "at_last_scan")
        let active = UIApplication.shared.applicationState == .active
        guard force || now - last >= (active ? 60 : 300) else { return }
        UserDefaults.standard.set(now, forKey: "at_last_scan")
        let loaded = await analyzeLoadCandlesMT5()
        guard !loaded.bars.isEmpty else { return }
        let settings = analyzeSettingsSnapshot()
        let mk = AnalyzeMarket(bars: loaded.bars, mt5: Set(loaded.sources.filter { $0.value.hasPrefix("MT5") }.map { $0.key }), enforceMT5: true, gap: [:])
        let live = analyzeLivePrice
        SignalJournal.shared.candles(loaded.bars[5] ?? [], now: now)          // 4.16.0: TP / SL of every sent order
        SetupLock.nearTPLock = nearLockOn; EarlyLock.sync()                   // 4.20.0
        AgainstLog.shared.candles(loaded.bars, now: now)                      // 4.19.0
        TrendGuard.shared.update(loaded.bars[240] ?? [], now: now)            // 4.16.0
        MethodRules.shared.update(loaded.bars)
        let res = await Task.detached(priority: .userInitiated) { AnalyzeCalc.analyzeAll(mk, settings, live: live) }.value
        await analyzeTradeSend(res)
    }
}

struct AnalyzeTradeCard: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var on = AnalyzeTrade.on
    @State private var only = AnalyzeTrade.only
    @State private var tick = 0
    @State private var showMethods = true

    private func wideToggle(_ wide: Bool, _ lossText: String) -> some View {
        Toggle(isOn: Binding(get: { AnalyzeTrade.wide }, set: { AnalyzeTrade.wide = $0; tick += 1 })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Wide SL / TP \(wide ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(wide ? .green : .white)
                Text("ON = SL 2x wider, TP 3x that SL, for every new Analyze signal: chart box, MT5 order and results. Open trades keep their SL and TP. About 3 of 10 trades win. Not for AMD + iFVG, Gold R, structure / trend and morning setups; the Signals tab is unchanged.")
                    .font(.caption2).foregroundColor(Theme.muted)
                Text(lossText).font(.caption2.bold()).foregroundColor(.yellow)
                if wide && AutoPick.on {
                    Text("Auto Pick gets no new results while Wide is ON (its methods trade the normal SL / TP).").font(.caption2).foregroundColor(.orange)
                }
            }
        }.tint(.green)
    }

    var body: some View {
        let wide = AnalyzeTrade.wide
        let statsN = AnalyzeTPStats.shared.stats(days: 14), statsW = wide ? AnalyzeTPStats.shared.stats(days: 14, wide: true) : [:]
        let perMove: Double = engine.mt5LotSize * engine.usdPerMovePerLot(for: engine.mt5Symbol)      // $ in the account per $1 gold move
        let lossText: String = String(format: "Loss per SL at your %.2f lot: typical about $%.2f normal, $%.2f wide. Some 1H trades: $%.2f normal, $%.2f wide.",
                                      engine.mt5LotSize, 9.0 * perMove, 18.0 * perMove, 25.0 * perMove, 55.0 * perMove)
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { on }, set: { on = $0; AnalyzeTrade.on = $0; tick += 1
                if AnalyzeTrade.only { Task { await engine.publishBridgeConfigIfNeeded(force: true) } }   // EA-side methods follow "only"
                if $0 { Task { await engine.analyzeTradeIfDue(force: true) } } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ANALYZE TRADE 5M · 15M · 30M · 1H · 4H \(on ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(on ? .green : .white)
                    Text("Every signal of the methods you switch ON below goes to MT5 at once, even when the backtest is red. No Max SL, no max positions. Most 5M methods lose with the normal SL / TP: check the grade on the button.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            Toggle(isOn: Binding(get: { only }, set: { only = $0; AnalyzeTrade.only = $0; tick += 1
                Task { await engine.publishBridgeConfigIfNeeded(force: true) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Analyze Trade only").font(.caption.bold()).foregroundColor(only ? .green : .white)
                    Text("ON = only these Analyze orders trade. Every other method (Signals tab, Pro tab, Auto Pick, EA Watcher, Gold R, Level Bounce, Level Scalper) sends no orders while this card is ON.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green).disabled(!on)
            // 4.15.0: break-even at +R for every app / Analyze trade (EA-side, bridge v3.60)
            Toggle(isOn: Binding(get: { engine.beAllOn }, set: { v in engine.beAllOn = v; tick += 1
                Task { await engine.publishBridgeConfigIfNeeded(force: true) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Break-even at +\(String(format: "%.1f", engine.beAllR))R").font(.caption.bold()).foregroundColor(engine.beAllOn ? .green : .white)
                    Text("Once a trade is that far in profit (R = its own stop distance), the EA moves its SL to entry + $0.30, so it can no longer become a full loss. Works for Analyze and app trades, also while the phone sleeps. Not for manual trades or the Level Scalper.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            Toggle(isOn: Binding(get: { engine.nearLockOn }, set: { v in engine.nearLockOn = v; tick += 1       // 4.16.0
                Task { await engine.publishBridgeConfigIfNeeded(force: true) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Near-TP profit lock").font(.caption.bold()).foregroundColor(engine.nearLockOn ? .green : .white)
                    Text("When price made 90% of the way to TP, the EA moves the SL to +50% of the target. A near miss that turns around then closes in profit, not at the SL. Shown as LOCK in the Analyze results.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            EarlyLockSwitch(engine: engine)      // 4.20.0
            if engine.beAllOn {
                HStack {
                    Text("Move to break-even at").font(.caption2).foregroundColor(.white)
                    Spacer()
                    Text(String(format: "+%.1fR", engine.beAllR)).font(.caption.bold().monospacedDigit()).foregroundColor(.yellow)
                    Stepper("", onIncrement: { engine.beAllR = min(3, engine.beAllR + 0.5); tick += 1; Task { await engine.publishBridgeConfigIfNeeded(force: true) } },
                            onDecrement: { engine.beAllR = max(0.5, engine.beAllR - 0.5); tick += 1; Task { await engine.publishBridgeConfigIfNeeded(force: true) } })
                        .labelsHidden().fixedSize()
                }
            }
            wideToggle(wide, lossText)      // 4.17.0
            Toggle(isOn: Binding(get: { TrendGuard.on }, set: { TrendGuard.on = $0; tick += 1 })) {      // 4.16.0
                let s = TrendGuard.shared.current(now: Date().timeIntervalSince1970)
                VStack(alignment: .leading, spacing: 2) {
                    Text("4H trend guard \(TrendGuard.on ? "ON" : "OFF") · 4H trend \(s > 0 ? "UP" : (s < 0 ? "DOWN" : "not ready"))").font(.caption.bold()).foregroundColor(TrendGuard.on ? .green : .white)
                    Text("Orders on 5M to 1H go out only with the 4H trend (Analyze and Signals methods). In the 17-month test, trades against it lost in both halves. Not used for 4H signals, Asia Sweep, Market Stretch and RSI Fade.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            Button {
                for st in AnalyzeTrade.methods { for tf in AnalyzeTrade.tfs { AnalyzeTrade.setAllowed(st, tf, st.runs(on: tf) && TestedEdge.grade(st.rawValue, tf, wide: AnalyzeTrade.wide && st.canWide) == .good) } }
                tick += 1
            } label: {
                Text("Switch ON only the GOOD ones (replaces your list below)").font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.green.opacity(0.25)))
            }.buttonStyle(.plain).foregroundColor(.white)
            Text("GOOD = profit factor 1.15 or more in both the older and the newest data, 60+ trades, also with break-even and the profit lock. LOSES = lost in one of them. Wide has its own grades. A test result is no promise.").font(.caption2).foregroundColor(Theme.muted)
            if on && !engine.isAutoTradeEnabled {
                Text("Auto Trade is OFF: nothing is sent until you switch it ON.").font(.caption2.bold()).foregroundColor(.orange)
            }
            Button { showMethods.toggle() } label: {
                Text(showMethods ? "Hide methods" : "Methods (\(AnalyzeTrade.onCount) ON)").font(.caption2.bold())
            }.buttonStyle(.plain).foregroundColor(.yellow)
            if showMethods {
                ForEach(AnalyzeTrade.methods) { st in
                    let runsTF = AnalyzeTrade.tfs.filter { st.runs(on: $0) }
                    if !runsTF.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(st.title).font(.caption2.bold()).foregroundColor(.white)
                            HStack(spacing: 6) {
                                ForEach(runsTF, id: \.self) { tf in
                                    let isOn = AnalyzeTrade.allowed(st, tf)
                                    let x = (wide && st.canWide ? statsW : statsN)[st.rawValue]?[tf]
                                    Button {
                                        AnalyzeTrade.setAllowed(st, tf, !isOn); tick += 1
                                    } label: {
                                        VStack(spacing: 1) {
                                            Text("\(AnalyzeTF.label(tf)) \(isOn ? "ON" : "OFF")").font(.caption2.bold())
                                            Text(x.map { "\($0.tp)TP/\($0.sl)SL" } ?? "–").font(.system(size: 9).monospacedDigit())
                                            if let g = TestedEdge.grade(st.rawValue, tf, wide: wide && st.canWide) {      // 4.16.0: 17-month test grade
                                                Text(g.rawValue).font(.system(size: 8, weight: .bold))
                                                    .foregroundColor(g == .good ? .green : (g == .weak ? .yellow : .red))
                                            }
                                        }
                                        .frame(maxWidth: .infinity).padding(.vertical, 4)
                                        .background(RoundedRectangle(cornerRadius: 8).fill(isOn ? Color.green.opacity(0.35) : Color.white.opacity(0.06)))
                                        .foregroundColor(isOn ? .white : Theme.muted)
                                    }.buttonStyle(.plain)
                                }
                            }
                            ForEach(runsTF.filter { MethodRules.table["\(st.analyzeTag ?? st.btMethod.tag)|\($0)"] != nil }, id: \.self) { tf in      // 4.16.0
                                Text("\(AnalyzeTF.label(tf)) rule: \(MethodRules.table["\(st.analyzeTag ?? st.btMethod.tag)|\(tf)"]!.text)").font(.system(size: 10)).foregroundColor(Theme.muted)
                            }
                        }
                    }
                }
                Text("Small numbers = TP / SL on the Analyze tab, last 14 days.").font(.caption2).foregroundColor(Theme.muted)
            }
            if !AnalyzeTrade.log.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LAST ORDERS").font(.caption2.bold()).foregroundColor(.yellow)
                    ForEach(Array(AnalyzeTrade.log.prefix(6).enumerated()), id: \.offset) { _, l in
                        Text(l).font(.caption2).foregroundColor(Theme.muted)
                    }
                }
            }
            Text("Needs Power, Auto Trade and MT5. The EA still keeps its max positions per direction (all strategies) and max spread. Test on demo / small lot first. Past results are no promise.")
                .font(.caption2).foregroundColor(Theme.muted)
        }
        .id(tick)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))
    }
}
