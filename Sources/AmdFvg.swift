import SwiftUI

// MARK: - 4.10.0 AMD + iFVG card (Signals tab). The strategy runs INSIDE the EA (bridge v3.57, tag F), once per closed 15M bar:
// Accumulation (16 bars sideways) -> Manipulation (false breakout sweeping the range high / low) -> Distribution (close through the
// range middle) -> the Fair Value Gap of the push into the sweep is closed through (iFVG) -> FIRST retest of that gap that closes
// away from it = entry at market. Optional H1 trend filter (EMA 50 vs 200). SL beyond the sweep, TP = RR x risk. Each sweep trades once.
// This card only switches it and sends the settings (AI_CONFIG af* fields). Nothing here places an order.
struct AmdFvgCard: View {
    @ObservedObject var engine: RealtimeGoldEngine

    private var isMicro: Bool { engine.mt5Symbol.uppercased().contains("MICRO") }
    private var lotStep: Double { isMicro ? 0.10 : 0.01 }
    private var lotText: String {
        if engine.amdFvgLot <= 0 { return String(format: "Connect lot (%.2f)", engine.mt5LotSize) }
        return String(format: "%.2f", engine.amdFvgLot)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("AMD + iFVG").font(.headline.bold()).foregroundColor(engine.amdFvgOn ? .green : .gray)
                chip("F"); chip("EA"); chip("15M")
                Spacer()
                Toggle(isOn: Binding(get: { engine.amdFvgOn }, set: { v in engine.scalperSet { engine.amdFvgOn = v } })) { EmptyView() }
                    .labelsHidden().tint(.yellow)
            }
            Text("Runs inside the EA (bridge v3.58), so it works while the phone sleeps. 15M: sideways range (Accumulation) → false breakout that sweeps the high or low (Manipulation) → strong move back through the range middle (Distribution) → the Fair Value Gap of the sweep move gets broken (iFVG) → SELL / BUY on the first retest of that gap. No entry unless every step is there.")
                .font(.caption).foregroundColor(.gray)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: Binding(get: { engine.amdFvgHtf }, set: { v in engine.scalperSet { engine.amdFvgHtf = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("H1 trend must agree").font(.caption.bold()).foregroundColor(.white)
                    Text("Sells only when H1 EMA 50 is below EMA 200, buys only when above.").font(.caption2).foregroundColor(.gray)
                }
            }.tint(.yellow)
            Toggle(isOn: Binding(get: { engine.amdFvgOnly }, set: { v in engine.scalperSet { engine.amdFvgOnly = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Only AMD + iFVG trades").font(.caption.bold()).foregroundColor(engine.amdFvgOnly ? .orange : .white)
                    Text("Every other entry (app methods, Analyze, EA Watcher, Level Scalper, manual buttons) is refused by the app and the EA.").font(.caption2).foregroundColor(.gray)
                }
            }.tint(.orange)
            Toggle(isOn: Binding(get: { engine.amdFvgLive }, set: { v in engine.scalperSet { engine.amdFvgLive = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.amdFvgLive ? "Mode: LIVE allowed" : "Mode: DEMO only").font(.caption.bold()).foregroundColor(engine.amdFvgLive ? .red : .green)
                    Text("OFF (safe) = on a real account the EA blocks AMD entries. Turn ON only after demo testing.").font(.caption2).foregroundColor(.gray)
                }
            }.tint(.red)
            Toggle(isOn: Binding(get: { engine.amdFvgDailyLoss }, set: { v in engine.scalperSet { engine.amdFvgDailyLoss = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily loss protection").font(.caption.bold()).foregroundColor(.white)
                    Text("No new AMD entries once equity is down this much today (open trades are not closed).").font(.caption2).foregroundColor(.gray)
                }
            }.tint(.yellow)
            if engine.amdFvgDailyLoss {
                row("Daily loss limit", String(format: "%.1f%%", engine.amdFvgDailyLossPct),
                    minus: { engine.scalperSet { engine.amdFvgDailyLossPct = max(0.5, engine.amdFvgDailyLossPct - 0.5) } },
                    plus: { engine.scalperSet { engine.amdFvgDailyLossPct = min(20, engine.amdFvgDailyLossPct + 0.5) } })
            }
            row("Take profit", String(format: "%.1f R", engine.amdFvgRR),
                minus: { engine.scalperSet { engine.amdFvgRR = max(0.5, ((engine.amdFvgRR - 0.5) * 10).rounded() / 10) } },
                plus: { engine.scalperSet { engine.amdFvgRR = min(6, ((engine.amdFvgRR + 0.5) * 10).rounded() / 10) } })
            row("Max SL (skip wider)", String(format: "$%.0f", engine.amdFvgMaxSL),
                minus: { engine.scalperSet { engine.amdFvgMaxSL = max(3, engine.amdFvgMaxSL - 1) } },
                plus: { engine.scalperSet { engine.amdFvgMaxSL = min(60, engine.amdFvgMaxSL + 1) } })
            row("Lot", lotText,
                minus: { engine.scalperSet { engine.amdFvgLot = engine.amdFvgLot <= lotStep + 0.0001 ? 0 : (((engine.amdFvgLot - lotStep) * 100).rounded() / 100) } },
                plus: { engine.scalperSet { engine.amdFvgLot = min(isMicro ? 50 : 5, ((max(engine.amdFvgLot, 0) + lotStep) * 100).rounded() / 100) } })
            row("Max open positions", "\(min(max(engine.amdFvgMaxPos, 1), 4))",
                minus: { engine.scalperSet { engine.amdFvgMaxPos = max(1, engine.amdFvgMaxPos - 1) } },
                plus: { engine.scalperSet { engine.amdFvgMaxPos = min(4, engine.amdFvgMaxPos + 1) } })
            TradingHoursRow(engine: engine, tag: "F")
            Text("SL: just beyond the sweep high / low. TP: Take profit × that risk. Setups with a wider stop than Max SL are skipped. Every signal (taken or blocked) shows in Signals with the reason. New and untested: run it on demo first.")
                .font(.caption2).foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func chip(_ t: String) -> some View {
        Text(t).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.10))).foregroundColor(.white)
    }

    private func row(_ label: String, _ value: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundColor(.white).lineLimit(2)
            Spacer(minLength: 4)
            Text(value).font(.caption.monospacedDigit()).foregroundColor(.yellow)
            Stepper("", onIncrement: plus, onDecrement: minus).labelsHidden().fixedSize()
        }
        .padding(.vertical, 2)
    }
}
