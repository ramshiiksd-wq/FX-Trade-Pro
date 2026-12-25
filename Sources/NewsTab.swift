import SwiftUI

// 4.16.0 NEWS tab: high-impact US news (NFP, CPI, FOMC, PCE), countdown, what can happen, and the two-sided order setup.
// The orders are placed and watched INSIDE the EA (bridge v3.61, tag NW), so they work while the phone sleeps. This file only shows
// and sends settings (AI_CONFIG nw* fields). Default OFF and demo only.
struct NewsTab: View {
    @ObservedObject var engine: RealtimeGoldEngine

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    NewsSetupCard(engine: engine)
                    possibilities
                    NewsFeedCard()
                    settings
                    EarlyLockSwitch(engine: engine).padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()      // 4.20.0
                    calendarCard
                    Text("Educational tool, not financial advice. News trading can lose more than the planned stop: price can jump over it.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .glassCardGroup()
            }
            .tabScrollClearance()
            .fxNavyScroll()
            .navigationTitle("News")
            .fxLargeTitle()
        }
        .fxThemedCanvas()
    }

    private var next: NewsEvent? { NewsCalendar.upcoming(now: Date().timeIntervalSince1970, max: 1).first }

    @ViewBuilder private var possibilities: some View {
        if let e = next {
            VStack(alignment: .leading, spacing: 8) {
                Text("WHAT CAN HAPPEN").font(.caption.bold()).foregroundColor(.white)
                line("arrow.up.right", .green, "Gold often rises", e.kind.goldUp)
                line("arrow.down.right", .red, "Gold often falls", e.kind.goldDown)
                line("arrow.left.arrow.right", .orange, "Whipsaw", "Price hits both sides within minutes. In the test this happened inside the first candles in 11 of 41 releases, and counted as a loss.")
                if let h = e.kind.history {
                    Text(String(format: "Last %d releases: gold moved about $%.0f in the first 5 minutes and $%.0f in the first hour (middle value).", h.n, h.first5, h.hour))
                        .font(.caption2).foregroundColor(Theme.muted)
                } else {
                    Text("Not tested on gold history yet, so its orders are OFF by default.").font(.caption2).foregroundColor(Theme.muted)
                }
            }
            .padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()
        }
    }

    private func line(_ icon: String, _ c: Color, _ t: String, _ d: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundColor(c).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(t).font(.caption.bold()).foregroundColor(c)
                Text(d).font(.caption2).foregroundColor(.white).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var isMicro: Bool { engine.mt5Symbol.uppercased().contains("MICRO") }
    private var lotStep: Double { isMicro ? 0.10 : 0.01 }

    private var lossText: String {      // 4.17.0
        let lot: Double = engine.newsLot > 0 ? engine.newsLot : engine.mt5LotSize
        let usd: Double = engine.newsSL * lot * engine.usdPerMovePerLot(for: engine.mt5Symbol)
        return String(format: "Loss per SL: about $%.2f (more when price jumps over the stop).", usd)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NEWS ORDER SETTINGS").font(.caption.bold()).foregroundColor(.white)
            kind("NFP", "Test: 15 releases, profit factor 4.73", $engine.newsNFP)
            kind("CPI", "Test: 16 releases, profit factor 1.97", $engine.newsCPI)
            kind("FOMC", "Lost in the test: profit factor 0.51 on 10", $engine.newsFOMC)
            kind("PCE", "Not tested", $engine.newsPCE)
            Text("Tests with $3 cost per trade. These are few releases, so treat them as a hint only.").font(.caption2).foregroundColor(.orange)
            row("Distance from price", String(format: "$%.0f", engine.newsDist), { engine.newsDist = max(2, engine.newsDist - 1) }, { engine.newsDist = min(30, engine.newsDist + 1) })
            row("Stop", String(format: "$%.0f", engine.newsSL), { engine.newsSL = max(3, engine.newsSL - 1) }, { engine.newsSL = min(40, engine.newsSL + 1) })
            row("Target", String(format: "%.1f R", engine.newsRR), { engine.newsRR = max(0.5, engine.newsRR - 0.5) }, { engine.newsRR = min(5, engine.newsRR + 0.5) })
            Text(lossText).font(.caption2.bold()).foregroundColor(.yellow)
            row("Lot", engine.newsLot <= 0 ? String(format: "Connect lot (%.2f)", engine.mt5LotSize) : String(format: "%.2f", engine.newsLot),
                { engine.newsLot = engine.newsLot <= lotStep + 0.0001 ? 0 : ((engine.newsLot - lotStep) * 100).rounded() / 100 },
                { engine.newsLot = min(isMicro ? 50 : 5, ((engine.newsLot + lotStep) * 100).rounded() / 100) })
            row("Max spread when placing", String(format: "$%.1f", engine.newsMaxSpread), { engine.newsMaxSpread = max(0.3, ((engine.newsMaxSpread - 0.1) * 10).rounded() / 10) },
                { engine.newsMaxSpread = min(5, ((engine.newsMaxSpread + 0.1) * 10).rounded() / 10) })
            Toggle(isOn: Binding(get: { engine.newsLive }, set: { v in engine.scalperSet { engine.newsLive = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.newsLive ? "Mode: LIVE allowed" : "Mode: DEMO only").font(.caption.bold()).foregroundColor(engine.newsLive ? .red : .green)
                    Text("Turn ON only after demo testing.").font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.red)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }

    private func kind(_ t: String, _ d: String, _ b: Binding<Bool>) -> some View {
        Toggle(isOn: Binding(get: { b.wrappedValue }, set: { v in engine.scalperSet { b.wrappedValue = v } })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(t).font(.caption.bold()).foregroundColor(.white)
                Text(d).font(.caption2).foregroundColor(Theme.muted)
            }
        }.tint(.yellow)
    }

    private func row(_ label: String, _ value: String, _ minus: @escaping () -> Void, _ plus: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundColor(.white)
            Spacer(minLength: 4)
            Text(value).font(.caption.monospacedDigit()).foregroundColor(.yellow)
            Stepper("", onIncrement: { engine.scalperSet(plus) }, onDecrement: { engine.scalperSet(minus) }).labelsHidden().fixedSize()
        }
    }

    private var calendarCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NEXT RELEASES (Dubai time)").font(.caption.bold()).foregroundColor(.white)
            ForEach(NewsCalendar.upcoming(now: Date().timeIntervalSince1970, max: 8)) { e in
                HStack {
                    Text(e.kind.title).font(.caption).foregroundColor(.white)
                    Spacer()
                    Text(FastFmt.dubai(e.time, "EEE dd MMM HH:mm")).font(.caption.monospacedDigit()).foregroundColor(.yellow)
                }
            }
            Toggle(isOn: Binding(get: { NewsAlert.on }, set: { v in
                UserDefaults.standard.set(v, forKey: NewsAlert.key)
                engine.objectWillChange.send()
                NewsAlert.refresh(force: true)
            })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Alert 15 minutes before").font(.caption.bold()).foregroundColor(.white)
                    Text("Only a message, no order. Power must be ON.").font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.yellow)
            Text("SMALLER US RELEASES (for reading only, no orders)").font(.caption.bold()).foregroundColor(.white).padding(.top, 6)
            ForEach(MinorNews.upcoming(now: Date().timeIntervalSince1970, max: 8)) { e in
                HStack {
                    Text(e.title).font(.caption).foregroundColor(.white)
                    Spacer()
                    Text(FastFmt.dubai(e.time, "EEE dd MMM HH:mm")).font(.caption.monospacedDigit()).foregroundColor(Theme.muted)
                }
            }
            Text("Official dates from bls.gov, federalreserve.gov, bea.gov, census.gov and ismworld.org, checked 22 Dec 2026. Jobless claims come on Thursdays; in holiday weeks the day can move. Dates can move: check them in the week of the release.")
                .font(.caption2).foregroundColor(Theme.muted)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }
}

/// Next news + its two-sided setup + the ON / OFF switch. Used in the News tab and in the Analyze tab.
struct NewsSetupCard: View {
    @ObservedObject var engine: RealtimeGoldEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let e = NewsCalendar.upcoming(now: Date().timeIntervalSince1970, max: 1).first {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NEXT NEWS · \(e.kind.rawValue)").font(.caption.bold()).foregroundColor(.orange)
                        Text("\(e.kind.title) · \(FastFmt.dubai(e.time, "EEE dd MMM HH:mm")) Dubai").font(.caption2).foregroundColor(Theme.muted)
                    }
                    Spacer()
                    TimelineView(.periodic(from: .now, by: e.time - Date().timeIntervalSince1970 < 90 ? 0.05 : 1)) { c in
                        Text(NewsCalendar.countdown(e.time - c.date.timeIntervalSince1970)).font(.headline.monospacedDigit()).foregroundColor(.white)
                    }
                }
                let px = engine.analyzeLivePrice
                if px > 0 {
                    let p = NewsCalendar.plan(price: px, dist: engine.newsDist, sl: engine.newsSL, rr: engine.newsRR)
                    side("BUY STOP", .green, p.buy, p.buySL, p.buyTP)
                    side("SELL STOP", .red, p.sell, p.sellSL, p.sellTP)
                    Text("Levels move with the price. The real ones are set 5 seconds before the release.").font(.caption2).foregroundColor(Theme.muted)
                } else {
                    Text("Levels show when the gold price is live.").font(.caption2).foregroundColor(Theme.muted)
                }
                Toggle(isOn: Binding(get: { engine.newsOn }, set: { v in engine.scalperSet { engine.newsOn = v } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Take news orders \(engine.newsOn ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(engine.newsOn ? .green : .white)
                        Text(status(e)).font(.caption2).foregroundColor(Theme.muted)
                    }
                }.tint(.green)
                Text("The EA places both orders, checks every 0.01 s around the release and removes the other side when one fills. Your broker still needs its own time to fill, and price can slip. The MT5 PC must be on, with Windows time sync ON.")
                    .font(.caption2).foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No news dates left in the list: the app needs a new calendar.").font(.caption).foregroundColor(.orange)
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }

    private func status(_ e: NewsEvent) -> String {
        if !engine.newsOn { return "Nothing is sent." }
        if !engine.masterPowerOn { return "Power is OFF: nothing is sent." }
        if !engine.isAutoTradeEnabled { return "Auto Trade is OFF: nothing is sent." }
        if !engine.newsKinds.contains(e.kind) { return "\(e.kind.rawValue) is switched OFF in the News tab: this release is skipped." }
        return engine.newsLive ? "Armed for \(e.kind.rawValue), demo and live accounts." : "Armed for \(e.kind.rawValue), demo account only."
    }

    private func side(_ t: String, _ c: Color, _ entry: Double, _ sl: Double, _ tp: Double) -> some View {
        HStack {
            Text(t).font(.caption.bold()).foregroundColor(c).frame(width: 78, alignment: .leading)
            Text(String(format: "%.2f", entry)).font(.caption.monospacedDigit()).foregroundColor(.white)
            Spacer()
            Text(String(format: "SL %.2f", sl)).font(.caption2.monospacedDigit()).foregroundColor(.red)
            Text(String(format: "TP %.2f", tp)).font(.caption2.monospacedDigit()).foregroundColor(.green)
        }
    }
}
