import SwiftUI

// 3.2.40: MORNING SETUP cards (Pro tab): Morning Fade 3h (J), Tokyo 30-min follow (K), Stretch fade from 00:00 (Q).
// Each card: a watch switch (default ON: analysed in the Analyze tab, logged, backtested), "Allow trades" (default OFF: while OFF the order
// path refuses the tag, nothing is ever sent), a timeframe picker (5M / 15M / 30M / 1H) with Auto TF, its own lot, and the backtest gate switch.
// With "Allow trades" ON the setup's orders use the normal order path (Power, Auto Trade, gate, position limit, same-direction cap, lot).
struct WatchOnlyCards: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject private var model = BacktestModel.shared

    private func autoMethod(_ w: WatchSetup) -> AutoTFMethod? { AutoTFMethod.allCases.first { $0.morning == w } }

    private func statsText(_ w: WatchSetup) -> String {
        let m = BTMethod.of(w)
        let tf = engine.morningTF(w)
        let L = BacktestGate.lookback(m)
        let label = BTConfig.periodLabel(L)
        guard let s = model.results?.row(m, tf: tf)?.byLookback[L] else { return "Backtest " + label + " " + BTConfig.tfLabel(tf) + ": not run yet (Backtest tab)" }
        if s.trades == 0 { return "Backtest " + label + " " + BTConfig.tfLabel(tf) + ": no trades" }
        let pf = s.pf.isInfinite ? "inf" : String(format: "%.2f", s.pf)
        let netText = (s.net < 0 ? "-$" : "+$") + String(format: "%.0f", abs(s.net))
        return "Backtest " + label + " " + BTConfig.tfLabel(tf) + ": " + String(s.trades) + " trades · " + String(format: "%.0f", s.winPct) + "% win · PF " + pf + " · net " + netText + " (per 0.01 lot)"
    }

    private func tfPicker(_ w: WatchSetup) -> some View {
        Picker("Timeframe", selection: Binding(get: { engine.morningTF(w) }, set: { v in
            engine.setMorningTF(w, v)
            if let am = autoMethod(w) { engine.manualTimeframeTap(am) }
        })) {
            ForEach(WatchConfig.timeframes, id: \.self) { Text(BTConfig.tfLabel($0)).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private func lotRow(_ w: WatchSetup) -> some View {
        let raw = engine.morningLotRaw(w)
        let lot = engine.morningLotShown(w)
        let lotText: String = "Lot: " + String(format: "%.2f", lot) + (raw > 0 ? "" : " (Connect lot)")
        return VStack(alignment: .leading, spacing: 6) {
            SettingStepperRow(lotText, value: Binding(get: { engine.morningLotShown(w) }, set: { engine.setMorningLot(w, $0) }), in: engine.goldLotUnit...50.0, step: engine.goldLotUnit)
            HStack(spacing: 6) {
                ForEach(engine.goldLotPresets, id: \.self) { v in
                    Button(String(format: "%.2f", v)) { engine.setMorningLot(w, v) }
                        .font(.caption2.bold())
                        .buttonStyle(.bordered)
                        .tint(raw > 0 && abs(lot - v) < 0.001 ? .yellow : .gray)
                }
                Button("Connect") { engine.resetMorningLotToConnect(w) }
                    .font(.caption2.bold())
                    .buttonStyle(.bordered)
                    .tint(raw > 0 ? .gray : .yellow)
            }
        }
    }

    private func card(_ w: WatchSetup) -> some View {
        let on = engine.watchOn(w)
        let allow = engine.allowMorningTrades(w)
        let m = BTMethod.of(w)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(w.name).font(.headline.bold()).foregroundColor(on ? .yellow : .gray)
                        Text(w.tag).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(0.10))).foregroundColor(.white)
                        Text(BTConfig.tfLabel(engine.morningTF(w))).font(.caption2.bold()).foregroundColor(.gray)
                    }
                    Text(allow ? "TRADES ALLOWED (Auto Trade, gate, cap, lot apply)" : "WATCH ONLY — no trades")
                        .font(.caption2.bold())
                        .foregroundColor(allow ? .orange : .yellow)
                }
                Spacer()
                Text("Watch").font(.caption2.bold()).foregroundColor(.gray)
                Toggle(isOn: Binding(get: { engine.watchOn(w) }, set: { engine.setWatchOn(w, $0) })) { EmptyView() }
                    .labelsHidden()
                    .tint(.yellow)
            }
            Text(w.summary).font(.caption).foregroundColor(.gray)
            tfPicker(w)
            if let am = autoMethod(w) { AutoTFRow(engine: engine, method: am) }
            Toggle(isOn: Binding(get: { engine.allowMorningTrades(w) }, set: { engine.setAllowMorningTrades(w, $0) })) {
                Text("Allow trades").font(.caption.bold())
            }
            .tint(.orange)
            Text(allow ? "ON: an order is sent for each signal when Master Power and Auto Trade are ON (this switch never turns Auto Trade on), the backtest gate below allows it and the position limit and the combined same-direction cap are free. SL goes with the order, there is no TP (far backstop only), and the app closes it at the time exit (\(w.exitText) Dubai) with the signed CLOSE_TAG, retried once a minute."
                       : "OFF (default): the setup is only shown in the Analyze tab and logged. No order, config or message is ever sent for it.")
                .font(.caption2).foregroundColor(.gray)
            lotRow(w)
            Text(statsText(w)).font(.caption2).foregroundColor(.gray)
            BacktestGateSwitch(engine: engine, method: m)
            if let line = engine.morningStatus[w.rawValue] {
                Text(line).font(.caption2).foregroundColor(.white.opacity(0.8))
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MORNING SETUPS (04:00–11:00 Dubai)").font(.caption.bold()).foregroundColor(.gray)
            Text("Three morning setups from the study. They are WATCH ONLY until you switch Allow trades ON on a card. Paper trade first: the study says the morning is mostly a random walk.")
                .font(.caption2).foregroundColor(.gray)
            ForEach(WatchSetup.allCases) { w in card(w) }
            MorningLogView(engine: engine)      // 3.2.40: persisted log + CSV export of every signal (Watch / Traded)
        }
    }
}
