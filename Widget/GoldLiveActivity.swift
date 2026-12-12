import ActivityKit
import WidgetKit
import SwiftUI

@main
struct GoldWidgetBundle: WidgetBundle {
    var body: some Widget {
        GoldDynamicIslandWidget()
    }
}

struct GoldDynamicIslandWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GoldSignalAttributes.self) { context in
            // Lock-screen / banner. Explicit colours on a navy fill.
            let symbol = context.state.symbol.isEmpty ? context.attributes.pairName : context.state.symbol
            return HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(symbol) LIVE")
                        .font(.caption2.bold())
                        .foregroundColor(Color.yellow)
                    Text(context.state.spotPrice)
                        .font(.title2.bold().monospacedDigit())
                        .foregroundColor(Color.white)
                    Text(context.state.summary)
                        .font(.caption2)
                        .foregroundColor(Color.white.opacity(0.7))
                        .lineLimit(2)
                }
                Spacer()
                Text(context.state.signal)
                    .font(.caption.bold())
                    .foregroundColor(signalColor(context.state.signal))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.trailing)
            }
            .padding()
            .background(Color(red: 0.06, green: 0.08, blue: 0.12))
            .activityBackgroundTint(Color(red: 0.06, green: 0.08, blue: 0.12))
            .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            let symbol = context.state.symbol.isEmpty ? context.attributes.pairName : context.state.symbol
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(symbol)
                            .font(.caption2.bold())
                            .foregroundColor(Color.yellow)
                            .lineLimit(1)
                        Text(context.state.spotPrice)
                            .font(.title3.bold().monospacedDigit())
                            .foregroundColor(Color.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("SIGNAL")
                            .font(.caption2)
                            .foregroundColor(Color.white.opacity(0.6))
                        Text(context.state.signal)
                            .font(.headline.bold())
                            .foregroundColor(signalColor(context.state.signal))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.state.summary)
                            .font(.caption)
                            .foregroundColor(Color.white)
                            .lineLimit(2)
                        Spacer()
                        Text(context.state.updatedAt)
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(Color.white.opacity(0.6))
                    }
                }
            } compactLeading: {
                // Symbol only — packing the price in here overflowed on 17 Pro Max
                // and left the compact island looking blank.
                Text(shortSymbol(symbol))
                    .font(.caption2.bold())
                    .foregroundColor(Color.yellow)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } compactTrailing: {
                Text(context.state.spotPrice)
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundColor(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } minimal: {
                Text(shortPrice(context.state.spotPrice))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
    }

    func signalColor(_ sig: String) -> Color {
        if sig.contains("BUY") { return Color.green }
        if sig.contains("SELL") { return Color.red }
        return Color.yellow
    }

    func shortSymbol(_ symbol: String) -> String {
        let u = symbol.uppercased()
        if u.contains("GOLD") || u.contains("XAU") { return "XAU" }
        if u.contains("BTC") { return "BTC" }
        if u.contains("ETH") { return "ETH" }
        if u.contains("US100") { return "US100" }
        if u.contains("US30") { return "US30" }
        if u.contains("OIL") || u.contains("WTI") { return "OIL" }
        return String(u.prefix(5))
    }

    func shortPrice(_ price: String) -> String {
        if price.count <= 6 { return price }
        if let v = Double(price) {
            if v >= 1000 { return String(format: "%.0f", v) }
            return String(format: "%.1f", v)
        }
        return String(price.prefix(6))
    }
}
