import SwiftUI

// PRO tab. 3.2.39: the seven Pro patterns were removed (ProStrategy.allCases is empty). The tab now holds the structure /
// trend strategies (Structure D1+H1, Structure D1>M15, PSAR+EMA200 H4, Supertrend H4) and Gold strategy R (sniper 4H /
// breakout 1H, runs inside the EA). UI move only: same switches, settings keys, tags and logic as before.
struct ProStrategiesTab: View {
    @ObservedObject var engine: RealtimeGoldEngine

    private var goldRCard: some View {
        let on = engine.goldStrategyEnabled
        let mode = engine.goldRMode
        let m = BTMethod.of(mode)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Gold strategy R")
                        .font(.headline.bold())
                        .foregroundColor(on ? .green : .gray)
                    Text("Tag R · runs inside the EA (bridge v3.45)")
                        .font(.caption2)
                        .foregroundColor(.gray)
                }
                Spacer()
                Toggle(isOn: Binding(get: { engine.goldStrategyEnabled }, set: { engine.setGoldStrategyEnabled($0) })) { EmptyView() }
                    .labelsHidden()
                    .tint(.yellow)
            }
            Picker("Mode", selection: Binding(get: { engine.goldRMode }, set: { engine.setGoldStrategyMode($0) })) {
                Text("Sniper 4H").tag(GoldRMode.sniper)
                Text("Breakout 1H").tag(GoldRMode.breakout)
            }
            .pickerStyle(.segmented)
            Text(mode.summary)
                .font(.caption)
                .foregroundColor(.gray)
            Text("The EA reads closed gold candles on the broker chart and places at most one R order at a time. Sniper uses the consensus % from the Signals tab (\(engine.signalConsensusPct) %).")
                .font(.caption2)
                .foregroundColor(.gray)
            BacktestGateSwitch(engine: engine, method: m)
            if on {
                if let why = engine.backtestGateBlock(m) {
                    Text("Held by the backtest gate: \(why). The EA gets R = OFF until the row is green.")
                        .font(.caption2.bold())
                        .foregroundColor(.orange)
                } else if !engine.masterPowerOn {
                    Text("Power is OFF: R is OFF in the EA.")
                        .font(.caption2.bold())
                        .foregroundColor(.yellow)
                } else {
                    Text("ON in the EA (\(mode == .breakout ? "Breakout 1H" : "Sniper 4H")).")
                        .font(.caption2.bold())
                        .foregroundColor(.green)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("PRO STRATEGIES")
                        .font(.caption.bold())
                        .foregroundColor(.gray)

                    Text("Each strategy has its own switch (all OFF by default) and its own backtest row (12-month gate). An ON strategy opens orders only when Power, MT5 and Auto Trade are ON, and all orders share the same-direction cap from the Signals tab.")
                        .font(.caption2)
                        .foregroundColor(.gray)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassCard()

                    EarlyLockSwitch(engine: engine).padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()      // 4.20.0
                    StructStrategyCards(engine: engine)   // 3.2.38: Structure D1+H1, D1>M15, PSAR+EMA200 H4, Supertrend H4 (tags 1 3 4 5)
                    goldRCard                             // 3.2.39: Gold strategy R (sniper 4H / breakout 1H, tag R, in the EA)
                    WatchOnlyCards(engine: engine)        // 3.2.40: three morning setups (watch only unless Allow trades is ON)

                    Text("Gold only (GOLD, GOLDmicro, GOLD24-7, XAUUSD). Educational tool, not financial advice.")
                        .font(.caption2)
                        .foregroundColor(.gray.opacity(0.7))
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .glassCardGroup()
            }
            .tabScrollClearance()
            .fxNavyScroll()
            .navigationTitle("Pro")
            .fxLargeTitle()
        }
        .fxThemedCanvas()
    }
}
