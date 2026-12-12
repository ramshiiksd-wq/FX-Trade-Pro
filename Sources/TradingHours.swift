import SwiftUI

/// 4.4.0: "Trading hours" on every method card (Dubai time). All day / 04:00-11:00 / custom, plus "close at the end".
/// Stored per order tag (TradeHours, BacktestEngine.swift); the EA gets it in AI_CONFIG (bridge v3.53).
struct TradingHoursRow: View {
    @ObservedObject var engine: RealtimeGoldEngine
    let tag: String
    var sharedNote: String = ""

    private var mode: Int { TradeHours.mode(tag) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Trading hours (Dubai)").font(.caption.bold())
            Picker("Trading hours", selection: Binding(get: { mode }, set: { engine.setTradeHoursMode(tag, $0) })) {
                Text("All day").tag(0)
                Text("04:00-11:00").tag(1)
                Text("Custom").tag(2)
            }
            .pickerStyle(.segmented)
            if mode == 2 {
                stepRow("From", TradeHours.customStart(tag),
                        minus: { engine.setTradeHoursCustom(tag, start: (TradeHours.customStart(tag) + 1410) % 1440) },
                        plus: { engine.setTradeHoursCustom(tag, start: (TradeHours.customStart(tag) + 30) % 1440) })
                stepRow("To", TradeHours.customEnd(tag),
                        minus: { engine.setTradeHoursCustom(tag, end: (TradeHours.customEnd(tag) + 1410) % 1440) },
                        plus: { engine.setTradeHoursCustom(tag, end: (TradeHours.customEnd(tag) + 30) % 1440) })
            }
            if mode != 0 {
                Toggle(isOn: Binding(get: { TradeHours.closeAtEnd(tag) }, set: { engine.setTradeHoursClose(tag, $0) })) {
                    Text("Close trades at the end time").font(.caption)
                }
                .tint(.yellow)
            }
            Text(explain)
                .font(.caption2).foregroundColor(.gray)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var explain: String {
        guard let w = TradeHours.window(tag) else {
            return "All day: trades whenever the method signals." + (sharedNote.isEmpty ? "" : " " + sharedNote)
        }
        var t = "New trades only from \(TradeHours.fmt(w.start)) to \(TradeHours.fmt(w.end)) Dubai"
        t += w.close ? "; at \(TradeHours.fmt(w.end)) the EA closes this method's open trades and deletes its pending orders (any still open outside the hours are closed too)."
                     : "; open trades keep their stop / target after \(TradeHours.fmt(w.end))."
        t += " Needs bridge v3.53. The backtest re-runs and the gate counts only trades opened inside these hours."
        if !sharedNote.isEmpty { t += " " + sharedNote }
        return t
    }

    private func stepRow(_ label: String, _ minutes: Int, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundColor(.white)
            Spacer(minLength: 4)
            Text(TradeHours.fmt(minutes)).font(.caption.monospacedDigit()).foregroundColor(.yellow)
            Stepper("", onIncrement: plus, onDecrement: minus).labelsHidden().fixedSize()
        }
    }
}
