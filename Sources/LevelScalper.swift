import SwiftUI

// MARK: - 4.1.0 LEVEL SCALPER card (Signals tab). The strategy itself runs INSIDE the EA (bridge v3.49, tag P): it places a buy-stop a
// little below the nearest unbroken swing high and a sell-stop a little above the nearest unbroken swing low of the chosen level timeframe,
// puts a tight stop on the fill and trails it every 250 ms. Distances are multiples of R = the level timeframe's 24-candle average range.
// Self-check: the EA paper-trades the same orders on live ticks and only trades for real while the last N paper trades have PF >= the minimum.
// This card only switches it and sends the settings to the EA (AI_CONFIG sc* fields). Nothing here places an order.
struct LevelScalperCard: View {
    @ObservedObject var engine: RealtimeGoldEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("LEVEL SCALPER").font(.headline.bold()).foregroundColor(engine.scalperOn ? .green : .gray)
                tagChip("P")
                tagChip("EA")
                Spacer()
                Toggle(isOn: Binding(get: { engine.scalperOn }, set: { v in engine.scalperSet { engine.scalperOn = v } })) { EmptyView() }
                    .labelsHidden().tint(.yellow)
            }
            Text("Runs inside the EA (bridge v3.49), so it works while the phone sleeps. Buy-stop just below the nearest unbroken high, sell-stop just above the nearest unbroken low of the level timeframe; tight stop on the fill, then a fast trailing stop. Most trades last seconds to minutes.")
                .font(.caption).foregroundColor(.gray)
            Text("Backtest: 1-minute candles can't decide this one (the result flips from big loss to big profit depending on the move inside each candle). Test it in MT5 Strategy Tester with \"Every tick based on real ticks\" and on demo first. The self-check below keeps it on paper until it proves itself on live ticks.")
                .font(.caption2).foregroundColor(.orange)

            Group {
            Text("Order type").font(.caption2.bold()).foregroundColor(.gray)
            Picker("Order type", selection: Binding(get: { engine.scalperMode == 1 ? 1 : 0 }, set: { v in engine.scalperSet { engine.scalperMode = v } })) {
                Text("Stop (breakout)").tag(0)
                Text("Limit (fade)").tag(1)
            }
            .pickerStyle(.segmented)
            Text(engine.scalperMode == 1
                 ? "Limit: buy-limit a little ABOVE the nearest unbroken low, sell-limit a little BELOW the nearest unbroken high (bets the level holds)."
                 : "Stop: buy-stop a little below the nearest unbroken high, sell-stop a little above the nearest unbroken low (bets price runs through).")
                .font(.caption2).foregroundColor(.gray)
                .fixedSize(horizontal: false, vertical: true)
            TradingHoursRow(engine: engine, tag: "P")     // 4.4.0: no pending orders outside the hours (bridge v3.53)
            Text("Level timeframe").font(.caption2.bold()).foregroundColor(.gray)
            Picker("Level timeframe", selection: Binding(get: { engine.scalperTFClamped }, set: { v in engine.scalperSet { engine.scalperTF = v } })) {
                ForEach(RealtimeGoldEngine.scalperTFs, id: \.self) { Text(RealtimeGoldEngine.scalperTFLabel($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            Text("R = average candle range of that timeframe over the last 24 candles (Nov 2026: about $4.5 on 5M, $8 on 15M, $12 on 30M, $18 on 1H, $35 on 4H). Mixed watches 15M + 1H + 4H levels.")
                .font(.caption2).foregroundColor(.gray)
            }

            Group {
            stepRow("Lot", lotText,
                    minus: { engine.scalperSet { engine.scalperLot = engine.scalperLot <= lotStep + 0.0001 ? 0 : ((((engine.scalperLot / lotStep).rounded() - 1) * lotStep) * 100).rounded() / 100 } },
                    plus: { engine.scalperSet { engine.scalperLot = min(isMicro ? 50 : 5, (((max(engine.scalperLot, 0) / lotStep).rounded() + 1) * lotStep * 100).rounded() / 100) } })
            stepRow("Max open positions", "\(min(max(engine.scalperMaxPos, 1), 4))",
                    minus: { engine.scalperSet { engine.scalperMaxPos = max(1, engine.scalperMaxPos - 1) } },
                    plus: { engine.scalperSet { engine.scalperMaxPos = min(4, engine.scalperMaxPos + 1) } })
            stepRow("Order distance before the level", String(format: "%.2f R", engine.scalperEntryR),
                    minus: { engine.scalperSet { engine.scalperEntryR = max(0, ((engine.scalperEntryR - 0.02) * 100).rounded() / 100) } },
                    plus: { engine.scalperSet { engine.scalperEntryR = min(1, ((engine.scalperEntryR + 0.02) * 100).rounded() / 100) } })
            stepRow("Stop loss", String(format: "%.2f R", engine.scalperStopR),
                    minus: { engine.scalperSet { engine.scalperStopR = max(0.02, ((engine.scalperStopR - 0.02) * 100).rounded() / 100) } },
                    plus: { engine.scalperSet { engine.scalperStopR = min(2, ((engine.scalperStopR + 0.02) * 100).rounded() / 100) } })
            stepRow("Trailing stop", String(format: "%.2f R", engine.scalperTrailR),
                    minus: { engine.scalperSet { engine.scalperTrailR = max(0.02, ((engine.scalperTrailR - 0.02) * 100).rounded() / 100) } },
                    plus: { engine.scalperSet { engine.scalperTrailR = min(2, ((engine.scalperTrailR + 0.02) * 100).rounded() / 100) } })
            stepRow("Minimum stop / trail", String(format: "$%.2f", engine.scalperMinStop),
                    minus: { engine.scalperSet { engine.scalperMinStop = max(0.25, engine.scalperMinStop - 0.25) } },
                    plus: { engine.scalperSet { engine.scalperMinStop = min(50, engine.scalperMinStop + 0.25) } })
            stepRow("Max spread", engine.scalperMaxSpread <= 0 ? "off" : String(format: "$%.2f", engine.scalperMaxSpread),
                    minus: { engine.scalperSet { engine.scalperMaxSpread = max(0, ((engine.scalperMaxSpread - 0.05) * 100).rounded() / 100) } },
                    plus: { engine.scalperSet { engine.scalperMaxSpread = min(10, ((engine.scalperMaxSpread + 0.05) * 100).rounded() / 100) } })
            stepRow("Max hold", engine.scalperHoldMin <= 0 ? "off" : "\(engine.scalperHoldMin) min",
                    minus: { engine.scalperSet { engine.scalperHoldMin = max(0, engine.scalperHoldMin - 5) } },
                    plus: { engine.scalperSet { engine.scalperHoldMin = min(1440, engine.scalperHoldMin + 5) } })
            }

            Group {
            SettingToggleRow(label: "News filter (no orders 15 min around high-impact USD news)",
                             isOn: Binding(get: { engine.scalperNews }, set: { v in engine.scalperSet { engine.scalperNews = v } }))
            SettingToggleRow(label: "Self-check (paper trades first, real orders only while they are good)",
                             isOn: Binding(get: { engine.scalperGate }, set: { v in engine.scalperSet { engine.scalperGate = v } }))
            if engine.scalperGate {
                stepRow("Paper trades checked", "\(min(max(engine.scalperGateN, 20), 300))",
                        minus: { engine.scalperSet { engine.scalperGateN = max(20, engine.scalperGateN - 10) } },
                        plus: { engine.scalperSet { engine.scalperGateN = min(300, engine.scalperGateN + 10) } })
                stepRow("Minimum paper profit factor", String(format: "%.2f", engine.scalperGatePF),
                        minus: { engine.scalperSet { engine.scalperGatePF = max(0.5, ((engine.scalperGatePF - 0.05) * 100).rounded() / 100) } },
                        plus: { engine.scalperSet { engine.scalperGatePF = min(10, ((engine.scalperGatePF + 0.05) * 100).rounded() / 100) } })
            } else {
                Text("Self-check OFF: the EA sends real orders right away. Use this only on demo or in the Strategy Tester.")
                    .font(.caption2).foregroundColor(.red)
            }
            SettingToggleRow(label: "Alerts for every fill and close",
                             isOn: Binding(get: { engine.scalperAlerts }, set: { v in engine.scalperSet { engine.scalperAlerts = v } }))
            Text("Needs Power ON. Orders use the EA's lot cap (InpMaxLot), the max-positions-per-direction cap and the Max spread above. Open scalper trades keep trailing even after you switch it OFF. Settings reach the EA within a few seconds (AI_CONFIG).")
                .font(.caption2).foregroundColor(.gray)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func tagChip(_ t: String) -> some View {
        Text(t).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.10))).foregroundColor(.white)
    }

    /// 4.2.0: GOLDmicro trades in steps of 0.10 lot (0.10 = $0.10 per $1 move); GOLD / XAUUSD in steps of 0.01.
    private var isMicro: Bool { engine.mt5Symbol.uppercased().contains("MICRO") }
    private var lotStep: Double { isMicro ? 0.10 : 0.01 }
    private var lotText: String {
        if engine.scalperLot <= 0 { return String(format: "Connect lot (%.2f)", engine.mt5LotSize) }
        let v = String(format: "%.2f", engine.scalperLot)
        return isMicro ? v + String(format: " (~$%.2f per $1)", engine.scalperLot * engine.usdPerMovePerLot(for: engine.mt5Symbol)) : v
    }

    private func stepRow(_ label: String, _ value: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundColor(.white).lineLimit(2)
            Spacer(minLength: 4)
            Text(value).font(.caption.monospacedDigit()).foregroundColor(.yellow)
            Stepper("", onIncrement: plus, onDecrement: minus).labelsHidden().fixedSize()
        }
        .padding(.vertical, 2)
    }
}
