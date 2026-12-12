import SwiftUI

// 3.2.40: AUTO TIMEFRAME glue: the engine side (reads each card's timeframe, applies a switch through the card's OWN setter, so the timeframe
// sent to the EA changes with the normal config push) and the small views (card row, Backtest-tab switch + log). The selection logic and the log
// are in AutoTimeframe.swift (pure, tested). Nothing here places an order or touches Auto Trade.
extension RealtimeGoldEngine {
    func autoTFCurrent(_ m: AutoTFMethod) -> Int {
        switch m {
        case .smallTrend: return smallTrendTF
        case .breakout: return breakoutTF
        case .aiWatcher: return aiTimeframeClamped
        case .watchFade, .watchTokyo, .watchStretch: return MorningTrade.tf(m.morning ?? .fade)
        default:
            if let s = NewStrategy.allCases.first(where: { BTMethod.of($0) == m.btMethod }) { return newStrategyTF(s) }
            return m.allowedTFs.first ?? 15
        }
    }

    private func autoTFApply(_ m: AutoTFMethod, _ tf: Int) {
        switch m {
        case .smallTrend: setSmallTrendTF(tf)
        case .breakout: setBreakoutTF(tf)
        case .aiWatcher: setAITimeframe(tf)
        case .watchFade, .watchTokyo, .watchStretch: if let w = m.morning { setMorningTF(w, tf) }
        default:
            if let s = NewStrategy.allCases.first(where: { BTMethod.of($0) == m.btMethod }) { setNewStrategyTF(s, tf) }
        }
    }

    /// Called after every backtest run (app rows) and every EA backtest result (EA Watcher rows), and when a switch is turned ON.
    func applyAutoTimeframes(reason: String) {
        guard AutoTF.globalOn(), let res = BacktestModel.shared.results else { return }
        let period = BTConfig.gatePeriod()
        var changed = false
        for m in AutoTFMethod.allCases where AutoTF.cardOn(m) {
            guard res.runTime(m.btMethod) > 0 else { continue }
            var stats: [Int: BTStats] = [:]
            var med: [Int: Double] = [:]
            for tf in m.allowedTFs {
                guard let row = res.row(m.btMethod, tf: tf) else { continue }
                if let s = row.byLookback[period] { stats[tf] = s }
                if let x = row.medianSL { med[tf] = x }
            }
            let cur = autoTFCurrent(m)
            let d = AutoTF.decide(current: cur, stats: stats, maxSL: maxSLClamped, medianSL: med)   // 3.2.42: median SL <= Max SL
            guard d.switched else { continue }
            autoTFApply(m, d.tf)
            AutoTFLog.add(AutoTFLogEntry(at: Date().timeIntervalSince1970, method: m.rawValue, title: m.title, from: cur, to: d.tf, pf: d.pf ?? 0, period: period, reason: d.reason + " (" + reason + ")"))
            changed = true
        }
        if changed { objectWillChange.send() }
    }

    func setAutoTFGlobal(_ on: Bool) {
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: AutoTF.globalKey)
        if on { applyAutoTimeframes(reason: "Auto timeframe switched ON") }
    }
    func setAutoTF(_ m: AutoTFMethod, _ on: Bool) {
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: m.key)
        if on { applyAutoTimeframes(reason: "Auto TF switched ON") }
    }
    /// A manual tap on a card's timeframe: the card's Auto TF goes OFF (the tap itself is applied by the caller).
    func manualTimeframeTap(_ m: AutoTFMethod) { setAutoTF(m, false) }
}

/// "Auto TF" row of a card: switch + "Auto: 15M (PF 1.42, 30d)" + the time of the last switch.
struct AutoTFRow: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject private var model = BacktestModel.shared
    let method: AutoTFMethod

    private var summary: String {
        let tf = engine.autoTFCurrent(method)
        let period = BTConfig.gatePeriod()
        var t = "Auto: " + BTConfig.tfLabel(tf)
        if let s = model.results?.row(method.btMethod, tf: tf)?.byLookback[period] {
            t += s.isGreen ? " (PF " + String(format: "%.2f", AutoTF.pf(s)) + ", " + BTConfig.periodLabel(period) + ")" : " (not green over " + BTConfig.periodLabel(period) + ")"
        } else {
            t += " (no backtest yet)"
        }
        if let l = AutoTFLog.last(for: method) { t += " · last switch " + l.when + " (" + BTConfig.tfLabel(l.from) + " → " + BTConfig.tfLabel(l.to) + ")" }
        else { t += " · no switch yet" }
        return t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: Binding(get: { AutoTF.cardOn(method) }, set: { engine.setAutoTF(method, $0) })) {
                Text("Auto TF").font(.caption.bold())
            }
            .tint(.yellow)
            if AutoTF.cardOn(method) {
                Text(AutoTF.globalOn() ? summary : "Auto timeframe is OFF in the Backtest tab (global switch).")
                    .font(.caption2).foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Auto TF is OFF: the timeframe stays where you set it.").font(.caption2).foregroundColor(.gray)
            }
        }
    }
}

/// Backtest tab: the global switch, the rule in one line and the last switches.
struct AutoTFGlobalCard: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject private var model = BacktestModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { AutoTF.globalOn() }, set: { engine.setAutoTFGlobal($0) })) {
                Text("Auto timeframe").font(.caption.bold())
            }
            .tint(.yellow)
            Text("After each backtest run, every method with a timeframe picker (Small Trend, Breakout, Momentum, Volume spike, Simple Breakout, EMA9 cross, EA Watcher) moves to the timeframe with the best PF among the green ones over the selected period. It switches only if the new PF is at least 0.10 better, or the current timeframe is not green. None green: nothing changes and the gate blocks as usual. Open trades keep their timeframe. Each card has its own Auto TF switch (a manual tap on a timeframe turns it OFF). Fixed methods (Structure, PSAR, Supertrend, Gold R, Scalping, watch-only) never change.")
                .font(.caption2).foregroundColor(.gray)
            let log = AutoTFLog.entries().prefix(5)
            if log.isEmpty {
                Text("No automatic switch yet.").font(.caption2).foregroundColor(.gray)
            } else {
                ForEach(Array(log.enumerated()), id: \.offset) { _, e in
                    Text(e.line).font(.system(size: 10, design: .monospaced)).foregroundColor(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}
