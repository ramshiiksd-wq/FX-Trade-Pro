import SwiftUI

// 3.2.35: the per-method "Only trade when backtest is green" switch on the method's own card (Signals tab, Pro tab, Sniper, the six new
// strategies). Same storage as the Backtest tab (BacktestGate.gateOn / m.gateKey), so both always agree. Level Bounce and the EA Watcher
// run inside the EA: the switch is pushed to the bridge with the next config message, exactly as in the Backtest tab.
struct BacktestGateSwitch: View {
    @ObservedObject var engine: RealtimeGoldEngine
    let method: BTMethod

    private var statusText: String {
        let on = BacktestGate.gateOn(method)
        let v = engine.backtestVerdict(method)
        let L = BacktestGate.lookback(method)
        let tfs = engine.backtestLiveTFs(method)
        var pf = ""
        if let tf = tfs.first, let st = BacktestResultsStore.shared.results?.row(method, tf: tf)?.byLookback[L] {
            pf = st.pf.isInfinite ? " · PF ∞" : String(format: " · PF %.1f", st.pf)
        }
        let r = v.reason.lowercased()
        let state: String
        if v.allowed { state = "green" }
        else if r.contains("old") || r.contains("ends") || r.contains("stale") { state = "stale" }
        else if r.contains("no backtest") || r.contains("no result") || r.contains("no row") { state = "no result yet" }
        else { state = "red" }
        let head = "Backtest \(BTConfig.periodLabel(L)) \(state)\(state == "green" || state == "red" ? pf : "")"
        if on { return head + (v.allowed ? " · orders allowed" : " · orders blocked") }
        return head + " · gate OFF"
    }
    private var statusColor: Color {
        let on = BacktestGate.gateOn(method)
        let v = engine.backtestVerdict(method)
        if !on { return .gray }
        return v.allowed ? Theme.up : .orange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: Binding(get: { BacktestGate.gateOn(method) }, set: { on in
                engine.objectWillChange.send()
                UserDefaults.standard.set(on, forKey: method.gateKey)
                if method.runsInEA { engine.scheduleBridgeConfigPush() }   // the EA reads its gate from AI_CONFIG
            })) {
                Text("Only trade when backtest is green").font(.caption.bold())
            }
            .tint(.yellow)
            Text(statusText)
                .font(.caption2)
                .foregroundColor(statusColor)
                .fixedSize(horizontal: false, vertical: true)
            // 4.2.0: Limit entry for THIS method (pending order at the signal price, with the Connect-tab pullback / expiry).
            // EA Watcher and Gold R place their own orders inside the EA, so they have no app limit switch.
            if !method.runsInEA && method.goldR == nil && method.tag != "?" {
                Toggle(isOn: Binding(get: { engine.methodLimitOn(method.tag) }, set: { engine.setMethodLimit(method.tag, $0) })) {
                    Text("Limit entry (pending order at the signal price)").font(.caption.bold())
                }
                .tint(.yellow)
                Text(engine.methodLimitOn(method.tag)
                     ? "LIMIT: waits for price to come back to the signal price (pullback / expiry from the Connect tab)."
                     : "MARKET: enters at once at the current price.")
                    .font(.caption2).foregroundColor(.gray)
            }
            // 4.4.0: trading hours of this method (the morning setups keep their own fixed times)
            if method.watch == nil && method.tag != "?" {
                TradingHoursRow(engine: engine, tag: method.tag,
                                sharedNote: method.tag == "R" ? "Shared by Gold R Sniper and Gold R Breakout (one EA tag)." : "")
                    .padding(.top, 2)
            }
            // 3.2.42: "Small SL" switch (default OFF) where a <= $20 stop variant passed the research; otherwise the tested result.
            if let t = SmallSL.cardText(method) {
                if SmallSL.available(method) {
                    Toggle(isOn: Binding(get: { SmallSL.on(method) }, set: { on in
                        engine.objectWillChange.send()
                        SmallSL.set(method, on)
                        BacktestModel.shared.run(engine, reason: "Small SL " + (on ? "ON" : "OFF"))   // gate rows follow the switch
                    })) {
                        Text("Small SL").font(.caption.bold())
                    }
                    .tint(.yellow)
                }
                Text(t)
                    .font(.caption2)
                    .foregroundColor(SmallSL.available(method) ? .gray : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
