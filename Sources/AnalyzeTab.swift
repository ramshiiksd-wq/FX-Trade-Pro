import SwiftUI

// MARK: - Analyze tab (3.2.29): VIEW ONLY, manual trading.
// Candles + every strategy of the app on 5M / 15M / 30M / 1H / 4H, with TradingView-style Long / Short position boxes.
// This tab never places, sends or queues an order: it has no ntfy publish, no executeMT5Trade / autoExecute call and no
// new network endpoint (it reads the same candle sources as the rest of the app through analyzeLoadCandles()).
// 3.2.33: it may ask the EA for chart bars (ANALYZE, read-only, rate-limited) through analyzeRequestMT5IfDue(); still never an order.

@MainActor
final class AnalyzeModel: ObservableObject {
    @Published var market = AnalyzeMarket(bars: [:])
    @Published var results: [String: AnalyzeResult] = [:]
    @Published var status = "Open the tab to load candles"
    @Published var updated = ""
    @Published var source = ""
    @Published var sources: [Int: String] = [:]          // 3.2.33: per timeframe, "MT5 GOLDmicro" or "fallback: ..."
    @Published var updatedAt: [Int: TimeInterval] = [:]  // 3.2.33: when the MT5 bars of that timeframe arrived
    @Published var loading = false
    @Published var logEntries: [AnalyzeLogEntry] = AnalyzeResultLog.shared.entries   // 3.2.37: closed setups, newest first
    @Published var gaps: [Int: String] = [:]             // 3.2.36: timeframes whose XM series has an unfilled hole (text "06:35-08:40 Dubai")
    private var lastLoad: TimeInterval = 0

    /// 3.2.37: the live XM price reached SL / TP of an active setup between two refreshes: log it now (same id, never twice).
    func recordLiveEnds() {
        var found: [AnalyzeLogEntry] = []
        let now = Date().timeIntervalSince1970
        for r in results.values where r.state != 0 && r.hasBox && !r.watchOnly {   // 3.2.40: watch-only setups are logged by their own engine
            let long = r.state > 0
            let lp = livePriceForLog
            guard lp > 0 else { continue }
            let hitSL = long ? lp <= r.sl : lp >= r.sl
            let hitTP = long ? lp >= r.tp : lp <= r.tp
            guard hitSL || hitTP, let t = r.signalTime else { continue }
            // 4.16.0: a limit setup that is not filled yet has no result (the closed candles decide its fill)
            if SetupLockStore.shared.get("\(r.strategy.rawValue)|\(r.tf)").setup?.limit == true { continue }
            let pnl = (hitSL ? -abs(r.entry - r.sl) : abs(r.tp - r.entry)) - AnalyzeResultLog.spread
            found.append(AnalyzeLogEntry(id: "\(r.strategy.rawValue)|\(r.tf)|\(Int(t.timeIntervalSince1970))|\(r.state)", method: r.strategy.rawValue,
                                         title: r.strategy.title, tf: r.tf, scanTF: r.signalTF, side: r.state, entry: r.entry, sl: r.sl, tp: r.tp,
                                         signalOpen: t.timeIntervalSince1970, outcome: hitSL ? "SL" : "TP", pnl: (pnl * 100).rounded() / 100, endedAt: now,
                                         blocked: r.held != nil, wide: r.wide ? true : nil))
        }
        if AnalyzeResultLog.shared.add(found) { logEntries = AnalyzeResultLog.shared.entries }
    }
    var livePriceForLog: Double = 0

    func refresh(_ engine: RealtimeGoldEngine, force: Bool = false) async {
        let now = Date().timeIntervalSince1970
        guard !loading, force || now - lastLoad > 55 else { return }
        loading = true
        lastLoad = now
        status = "Loading candles…"
        let loaded = await engine.analyzeLoadCandlesMT5()   // 3.2.33: MT5 bars of your gold symbol first, old feed as fallback
        let settings = engine.analyzeSettingsSnapshot()
        SetupLock.nearTPLock = engine.nearLockOn; EarlyLock.sync()   // 4.20.0: before the results are followed
        AgainstLog.shared.candles(loaded.bars, now: now)             // 4.19.0
        TrendGuard.shared.update(loaded.bars[240] ?? [], now: now)   // 4.16.0
        MethodRules.shared.update(loaded.bars)
        // 3.2.36: holes in the recent XM bars (never analysed, never drawn across; the app re-requests the bars)
        var holeText: [Int: String] = [:]
        for (tf, b) in loaded.bars where loaded.sources[tf]?.hasPrefix("MT5") == true {
            if let g = engine.analyzeBlockingGap(tf: tf, bars: b) { holeText[tf] = g.text }
        }
        if !holeText.isEmpty { await engine.analyzeBackfillIfDue() }
        let mk = AnalyzeMarket(bars: loaded.bars, mt5: Set(loaded.sources.filter { $0.value.hasPrefix("MT5") }.map { $0.key }), enforceMT5: true, gap: holeText)
        let livePx = engine.analyzeLivePrice
        livePriceForLog = livePx
        let res = await Task.detached(priority: .userInitiated) { () -> [String: AnalyzeResult] in
            AnalyzeCalc.analyzeAll(mk, settings, live: livePx)
        }.value
        gaps = holeText
        market = mk
        results = res
        await engine.analyzeTradeSend(res)       // 4.9.0: Analyze Trade
        recordLiveEnds()                         // 3.2.37
        logEntries = AnalyzeResultLog.shared.entries
        sources = loaded.sources
        updatedAt = loaded.updated
        let mt5Count = loaded.sources.values.filter { $0.hasPrefix("MT5") }.count
        source = mt5Count == 5 ? "MT5 bars for every timeframe" : (mt5Count == 0 ? (loaded.sources.values.first ?? "") : "MT5 bars for \(mt5Count) of 5 timeframes, the rest fallback")
        let counts = AnalyzeTF.all.map { "\(AnalyzeTF.label($0)) \(mk.series($0).count)" }.joined(separator: " · ")
        status = mk.bars.isEmpty ? "No candles yet (feed offline or market closed). Pull to retry." : "Closed candles: " + counts
        updated = RealtimeGoldEngine.nowString()
        loading = false
    }
}

enum AnalyzeStyle {
    static let gold = Color(red: 0.96, green: 0.78, blue: 0.36)
    static let goldDeep = Color(red: 0.78, green: 0.58, blue: 0.20)
    static let long = Color(red: 0.16, green: 0.80, blue: 0.55)
    static let short = Color(red: 0.95, green: 0.33, blue: 0.40)
    static let chartBG = Color(red: 0.035, green: 0.05, blue: 0.09)
    static let palette: [Color] = [
        Color(red: 0.96, green: 0.78, blue: 0.36), Color(red: 0.45, green: 0.72, blue: 1.0), Color(red: 0.80, green: 0.55, blue: 1.0),
        Color(red: 0.35, green: 0.90, blue: 0.85), Color(red: 1.0, green: 0.60, blue: 0.35), Color(red: 0.70, green: 0.90, blue: 0.40),
        Color(red: 1.0, green: 0.50, blue: 0.75), Color(red: 0.60, green: 0.80, blue: 0.95)
    ]
    static func color(_ s: AnalyzeStrategy) -> Color {
        let i = AnalyzeStrategy.allCases.firstIndex(of: s) ?? 0
        return palette[i % palette.count]
    }
    static func stateColor(_ state: Int) -> Color { state > 0 ? long : (state < 0 ? short : Theme.muted) }
    // same colours as `palette`, for the Lightweight Charts page
    static let paletteHex = ["#F5C75C", "#73B8FF", "#CC8CFF", "#59E6D9", "#FF9959", "#B3E666", "#FF80BF", "#99CCF2"]
    static func hex(_ s: AnalyzeStrategy) -> String {
        let i = AnalyzeStrategy.allCases.firstIndex(of: s) ?? 0
        return paletteHex[i % paletteHex.count]
    }
}

struct AnalyzeBox: Identifiable {
    let id: String
    let title: String
    let side: Int
    let entry: Double
    let sl: Double
    let tp: Double
    let startIndex: Int
    let focused: Bool
    let ghost: Bool
    let color: Color
}

/// Price / x mapping shared by drawing and dragging.
struct AnalyzeChartLayout {
    let plot: CGRect
    let minP: Double
    let maxP: Double
    let slotW: CGFloat
    static let rightSlots = 16

    init(size: CGSize, bars: [GoldCandle], levels: [Double]) {
        plot = CGRect(x: 4, y: 10, width: max(size.width - 66, 10), height: max(size.height - 30, 10))
        var lo = bars.map(\.low).min() ?? 0
        var hi = bars.map(\.high).max() ?? 1
        for p in levels where p > 0 { lo = min(lo, p); hi = max(hi, p) }
        if hi - lo < 1 { hi += 0.5; lo -= 0.5 }
        let pad = (hi - lo) * 0.05
        minP = lo - pad
        maxP = hi + pad
        slotW = plot.width / CGFloat(max(bars.count + Self.rightSlots, 1))
    }
    func x(_ i: Int) -> CGFloat { plot.minX + (CGFloat(i) + 0.5) * slotW }
    func y(_ p: Double) -> CGFloat { plot.minY + CGFloat((maxP - p) / (maxP - minP)) * plot.height }
    func price(_ y: CGFloat) -> Double { maxP - Double((y - plot.minY) / plot.height) * (maxP - minP) }
}

struct AnalyzeChartView: View {
    let bars: [GoldCandle]
    let boxes: [AnalyzeBox]
    let livePrice: Double
    let editing: Bool
    @Binding var editSL: Double?
    @Binding var editTP: Double?
    @State private var dragTarget: Int = 0     // 1 = SL, 2 = TP

    private var focused: AnalyzeBox? { boxes.first { $0.focused } }

    private func levels() -> [Double] {
        var l: [Double] = []
        for b in boxes { l += [b.entry, b.sl, b.tp] }
        if livePrice > 0 { l.append(livePrice) }
        return l
    }

    var body: some View {
        GeometryReader { geo in
            let L = AnalyzeChartLayout(size: geo.size, bars: bars, levels: levels())
            Canvas { ctx, size in
                Self.drawGrid(&ctx, L, size: size, bars: bars)
                for b in boxes where !b.focused {
                    Self.drawBox(&ctx, L, b, sl: b.sl, tp: b.tp)
                }
                if let f = focused {
                    Self.drawBox(&ctx, L, f, sl: editSL ?? f.sl, tp: editTP ?? f.tp)
                }
                Self.drawCandles(&ctx, L, bars: bars)
                if livePrice > 0 { Self.drawLive(&ctx, L, livePrice, size: size) }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard editing, let f = focused else { return }
                        let sl = editSL ?? f.sl, tp = editTP ?? f.tp
                        if dragTarget == 0 {
                            let dS = abs(v.startLocation.y - L.y(sl)), dT = abs(v.startLocation.y - L.y(tp))
                            dragTarget = dS <= dT ? 1 : 2
                        }
                        let p = ((L.price(v.location.y)) * 100).rounded() / 100
                        let long = f.side >= 0
                        if dragTarget == 1 {
                            editSL = long ? min(p, f.entry - 0.1) : max(p, f.entry + 0.1)
                        } else {
                            editTP = long ? max(p, f.entry + 0.1) : min(p, f.entry - 0.1)
                        }
                    }
                    .onEnded { _ in dragTarget = 0 },
                including: editing ? .all : .subviews
            )
        }
        .background(AnalyzeStyle.chartBG)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AnalyzeStyle.gold.opacity(0.18), lineWidth: 1))
    }

    static func fmt(_ p: Double) -> String { String(format: "%.2f", p) }

    static func drawGrid(_ ctx: inout GraphicsContext, _ L: AnalyzeChartLayout, size: CGSize, bars: [GoldCandle]) {
        for i in 0...5 {
            let p = L.minP + (L.maxP - L.minP) * Double(i) / 5.0
            let y = L.y(p)
            var path = Path()
            path.move(to: CGPoint(x: L.plot.minX, y: y))
            path.addLine(to: CGPoint(x: L.plot.maxX, y: y))
            ctx.stroke(path, with: .color(.white.opacity(0.06)), lineWidth: 0.5)
            ctx.draw(Text(fmt(p)).font(.system(size: 9, weight: .regular, design: .monospaced)).foregroundColor(Theme.muted),
                     at: CGPoint(x: size.width - 4, y: y), anchor: .trailing)
        }
        guard bars.count > 4 else { return }
        let f = FastFmt.f("dd HH:mm")
        let step = max(bars.count / 4, 1)
        var i = step / 2
        while i < bars.count {
            let x = L.x(i)
            var path = Path()
            path.move(to: CGPoint(x: x, y: L.plot.minY))
            path.addLine(to: CGPoint(x: x, y: L.plot.maxY))
            ctx.stroke(path, with: .color(.white.opacity(0.04)), lineWidth: 0.5)
            ctx.draw(Text(f.string(from: bars[i].time)).font(.system(size: 8, design: .monospaced)).foregroundColor(Theme.muted.opacity(0.8)),
                     at: CGPoint(x: x, y: L.plot.maxY + 10), anchor: .center)
            i += step
        }
    }

    static func drawCandles(_ ctx: inout GraphicsContext, _ L: AnalyzeChartLayout, bars: [GoldCandle]) {
        let bodyW = max(L.slotW * 0.62, 1)
        for (i, b) in bars.enumerated() {
            let x = L.x(i)
            let up = b.close >= b.open
            let col = up ? AnalyzeStyle.long : AnalyzeStyle.short
            var wick = Path()
            wick.move(to: CGPoint(x: x, y: L.y(b.high)))
            wick.addLine(to: CGPoint(x: x, y: L.y(b.low)))
            ctx.stroke(wick, with: .color(col.opacity(0.9)), lineWidth: max(min(L.slotW * 0.12, 1.2), 0.6))
            let y0 = L.y(max(b.open, b.close)), y1 = L.y(min(b.open, b.close))
            let rect = CGRect(x: x - bodyW / 2, y: y0, width: bodyW, height: max(y1 - y0, 0.8))
            ctx.fill(Path(rect), with: .color(col))
        }
    }

    static func drawLive(_ ctx: inout GraphicsContext, _ L: AnalyzeChartLayout, _ p: Double, size: CGSize) {
        let y = L.y(p)
        var path = Path()
        path.move(to: CGPoint(x: L.plot.minX, y: y))
        path.addLine(to: CGPoint(x: L.plot.maxX, y: y))
        ctx.stroke(path, with: .color(AnalyzeStyle.gold.opacity(0.7)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
        let tag = CGRect(x: L.plot.maxX + 2, y: y - 8, width: size.width - L.plot.maxX - 4, height: 16)
        ctx.fill(Path(roundedRect: tag, cornerRadius: 4), with: .color(AnalyzeStyle.gold))
        ctx.draw(Text(fmt(p)).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.black),
                 at: CGPoint(x: tag.midX, y: tag.midY), anchor: .center)
    }

    static func drawBox(_ ctx: inout GraphicsContext, _ L: AnalyzeChartLayout, _ b: AnalyzeBox, sl: Double, tp: Double) {
        let x0 = L.x(b.startIndex) - L.slotW / 2
        let x1 = L.plot.maxX
        let w = max(x1 - x0, 8)
        let yE = L.y(b.entry), yT = L.y(tp), yS = L.y(sl)
        let tpRect = CGRect(x: x0, y: min(yE, yT), width: w, height: max(abs(yT - yE), 1))
        let slRect = CGRect(x: x0, y: min(yE, yS), width: w, height: max(abs(yS - yE), 1))
        let a: Double = b.ghost ? 0.06 : (b.focused ? 0.24 : 0.10)
        ctx.fill(Path(tpRect), with: .color(AnalyzeStyle.long.opacity(a)))
        ctx.fill(Path(slRect), with: .color(AnalyzeStyle.short.opacity(a)))
        let style = b.ghost ? StrokeStyle(lineWidth: 0.8, dash: [4, 3]) : StrokeStyle(lineWidth: b.focused ? 1.0 : 0.6)
        ctx.stroke(Path(tpRect), with: .color(AnalyzeStyle.long.opacity(b.focused ? 0.8 : 0.35)), style: style)
        ctx.stroke(Path(slRect), with: .color(AnalyzeStyle.short.opacity(b.focused ? 0.8 : 0.35)), style: style)
        var entry = Path()
        entry.move(to: CGPoint(x: x0, y: yE))
        entry.addLine(to: CGPoint(x: x1, y: yE))
        ctx.stroke(entry, with: .color(AnalyzeStyle.gold.opacity(b.focused ? 0.95 : 0.5)), lineWidth: b.focused ? 1.2 : 0.7)

        let risk = abs(b.entry - sl), reward = abs(tp - b.entry)
        let rr = risk > 0 ? reward / risk : 0
        let side = b.side > 0 ? "LONG" : "SHORT"
        if b.focused {
            let head = b.ghost ? "\(b.title) · setup bias (not a signal)" : "\(b.title) · \(side) · R:R \(String(format: "%.2f", rr))"
            let headY = max(min(yT, yS) - 7, L.plot.minY + 6)   // above the box for both sides
            ctx.draw(Text(head).font(.system(size: 10, weight: .bold)).foregroundColor(b.color), at: CGPoint(x: x0 + 3, y: headY), anchor: .leading)
            let tpTxt = "TP \(fmt(tp))  \(b.side > 0 ? "+" : "−")$\(String(format: "%.2f", reward))"
            let slTxt = "SL \(fmt(sl))  −$\(String(format: "%.2f", risk))"
            let tpY = b.side > 0 ? yT + 7 : yT - 7
            let slY = b.side > 0 ? yS - 7 : yS + 7
            ctx.draw(Text(tpTxt).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(AnalyzeStyle.long),
                     at: CGPoint(x: x1 - 3, y: tpY), anchor: .trailing)
            ctx.draw(Text(slTxt).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(AnalyzeStyle.short),
                     at: CGPoint(x: x1 - 3, y: slY), anchor: .trailing)
            ctx.draw(Text("Entry \(fmt(b.entry))").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(AnalyzeStyle.gold),
                     at: CGPoint(x: x1 - 3, y: yE + (b.side > 0 ? -7 : 7)), anchor: .trailing)
        } else {
            ctx.draw(Text("\(b.title) \(b.side > 0 ? "L" : "S")").font(.system(size: 8, weight: .bold)).foregroundColor(b.color.opacity(0.9)),
                     at: CGPoint(x: x0 + 2, y: yE - 6), anchor: .leading)
        }
    }
}

struct AnalyzeTab: View {
    @ObservedObject var engine: RealtimeGoldEngine
    let isActive: Bool
    @StateObject private var model = AnalyzeModel()
    @AppStorage("analyze_tf_min") private var tf: Int = 15
    @AppStorage("analyze_hidden_strategies") private var hiddenRaw: String = ""
    @AppStorage("analyze_visible_bars") private var visibleBars: Int = 90
    @State private var focusID: String? = nil
    @AppStorage("analyze_setup_pick") private var setupPick: String = ""      // 3.2.40: "" = never chosen (first setup), "all", or a strategy raw value
    @State private var editing = false
    @State private var editSL: Double? = nil
    @State private var editTP: Double? = nil
    @State private var showGhost = true
    @State private var fullScreen = false                                  // 3.2.35: full-screen chart (button or double tap)
    @AppStorage("analyze_chart_tall") private var tallChart: Bool = true     // 3.2.35: inline height Tall (default) / Compact
    @State private var pickedLog: AnalyzeLogEntry? = nil                   // 3.2.37: results-log row tapped: drawn on the chart
    @State private var logOutcome = 0                                       // 4.9.0: results log filter: 0 All, 1 TP only, 2 SL only
    @State private var logDay: Int? = nil                                   // 4.9.0: trading day shown in the results log (nil = latest)
    @State private var logAllTF = false                                    // 3.2.37: results log shows every timeframe (else the chart's)
    private let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var tfSafe: Int { AnalyzeTF.all.contains(tf) ? tf : 15 }
    private var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map { String($0) }) }
    private func setHidden(_ s: AnalyzeStrategy, _ hide: Bool) {
        var h = hidden
        if hide { h.insert(s.rawValue) } else { h.remove(s.rawValue) }
        hiddenRaw = h.sorted().joined(separator: ",")
    }
    private func result(_ s: AnalyzeStrategy, _ t: Int) -> AnalyzeResult? { model.results["\(s.rawValue)|\(t)"].map { liveEnded($0) } }

    /// 3.2.36: a setup whose SL / TP was reached (by a closed candle since the signal, or by the live XM price before that candle closes)
    /// is over: no box, no SELL / BUY card, only the small "Last: SL hit −$14.00 at 05:50" line. The engine frees the slot for a fresh
    /// confirmed setup on the closed candle, as before.
    private func liveEnded(_ r: AnalyzeResult) -> AnalyzeResult {
        guard r.state != 0, r.hasBox, let h = hitInfo(r, sl: r.sl, tp: r.tp) else { return r }
        var o = r
        let sl = h.kind == "sl"
        let amt = sl ? -abs(r.entry - r.sl) : abs(r.tp - r.entry)
        o.lockStatus = sl ? "SL hit" : "TP hit"
        if o.watchOnly { o.watchStatus = o.lockStatus }
        o.lastResult = "Last: \(sl ? "SL hit" : "TP hit") \(money(amt)) at \(SetupLock.dubaiHM(h.at))"
        o.lastResultAt = h.at
        o.state = 0; o.entry = 0; o.sl = 0; o.tp = 0; o.setupSide = 0; o.barsAgo = nil; o.statsLine = nil
        o.reason = "Last signal \(r.state > 0 ? "LONG" : "SHORT")\(r.confirmed.map { " (" + $0 + ")" } ?? ""): \(o.lockStatus ?? "") · " + r.reason
        return o
    }
    private var rowsForTF: [AnalyzeResult] { AnalyzeStrategy.allCases.compactMap { result($0, tfSafe) } }
    /// 3.2.40: every active setup of every method (trading, watch-only, not trading, morning) gets a number 1, 2, 3 ... on the chart and in the list.
    private var activeRows: [AnalyzeResult] { rowsForTF.filter { $0.runs && $0.state != 0 && $0.hasBox } }
    /// 3.2.40: the setup selector: "all", or the strategy shown alone. Default = the first active setup; the last choice is remembered.
    private var effectivePick: String {
        AnalyzeSetupPick.effective(stored: setupPick, ids: activeRows.map { $0.strategy.rawValue })
    }
    private func pickSetup(_ id: String) {
        setupPick = id
        if id != "all" { focusID = id }
        resetEdits()
    }
    @ViewBuilder private var setupSelector: some View {
        let act = activeRows
        if !act.isEmpty {
            let cur = effectivePick
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button { pickSetup("all") } label: {
                        Text("All").font(.caption2.bold())
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(cur == "all" ? AnalyzeStyle.gold : Color.white.opacity(0.10)))
                            .foregroundColor(cur == "all" ? .black : .white)
                    }
                    .buttonStyle(.plain)
                    ForEach(Array(act.enumerated()), id: \.element.id) { idx, r in
                        setupChip(idx + 1, r, selected: cur == r.strategy.rawValue)
                    }
                }
            }
        }
    }
    private func setupChip(_ n: Int, _ r: AnalyzeResult, selected: Bool) -> some View {
        let name: String = AnalyzeSetupPick.chip(n, r.strategy.chipName, watch: r.isWatchLike)
        return Button { pickSetup(r.strategy.rawValue) } label: {
            Text(name).font(.caption2.bold())
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(selected ? AnalyzeStyle.color(r.strategy) : Color.white.opacity(0.10)))
                .foregroundColor(selected ? .black : (r.isWatchLike ? Color.gray : .white))
        }
        .buttonStyle(.plain)
    }
    private var setupNumbers: [String: Int] {
        var out: [String: Int] = [:]
        for (i, r) in activeRows.enumerated() { out[r.strategy.rawValue] = i + 1 }
        return out
    }
    private var chartBars: [GoldCandle] { Array(model.market.series(tfSafe).suffix(min(max(visibleBars, 40), 200))) }

    private var focusedResult: AnalyzeResult? {
        let pk = effectivePick
        if pk != "all", let s = AnalyzeStrategy(rawValue: pk), let r = result(s, tfSafe), r.state != 0 { return r }     // 3.2.40: the selected setup
        if let id = focusID, let s = AnalyzeStrategy(rawValue: id), let r = result(s, tfSafe) { return r }
        return rowsForTF.filter { $0.state != 0 && !hidden.contains($0.strategy.rawValue) }
            .min { ($0.barsAgo ?? 99) < ($1.barsAgo ?? 99) }
    }

    private func startIndex(_ r: AnalyzeResult, bars: [GoldCandle]) -> Int {
        guard let t = r.signalTime else { return max(bars.count - 1, 0) }
        guard let i = bars.lastIndex(where: { $0.time <= t }) else { return 0 }
        return i
    }

    private var boxes: [AnalyzeBox] {
        let bars = chartBars
        let fid = focusedResult?.strategy.rawValue
        var out: [AnalyzeBox] = []
        for r in rowsForTF where r.runs && r.hasBox && !hidden.contains(r.strategy.rawValue) {
            let isF = r.strategy.rawValue == fid
            if r.state == 0 && !(isF && showGhost) { continue }
            out.append(AnalyzeBox(id: r.id, title: r.strategy.title, side: r.state != 0 ? r.state : r.setupSide,
                                  entry: r.entry, sl: r.sl, tp: r.tp, startIndex: startIndex(r, bars: bars),
                                  focused: isF, ghost: r.state == 0, color: AnalyzeStyle.color(r.strategy)))
        }
        if let f = focusedResult, hidden.contains(f.strategy.rawValue), f.hasBox, f.state != 0 || showGhost {
            out.append(AnalyzeBox(id: f.id, title: f.strategy.title, side: f.state != 0 ? f.state : f.setupSide,
                                  entry: f.entry, sl: f.sl, tp: f.tp, startIndex: startIndex(f, bars: bars),
                                  focused: true, ghost: f.state == 0, color: AnalyzeStyle.color(f.strategy)))
        }
        return out
    }

    /// 3.2.33: the same boxes for the Lightweight Charts page (start = signal candle time, the box extends right).
    private var lwBoxes: [AnalyzeLWBox] {
        let lastT = Int(model.market.series(tfSafe).last?.time.timeIntervalSince1970 ?? 0)
        let fid = focusedResult?.strategy.rawValue
        let nums = setupNumbers
        func mk(_ r: AnalyzeResult) -> AnalyzeLWBox {
            let numText: String = nums[r.strategy.rawValue].map { "#" + String($0) + " " } ?? ""
            let head: String = numText + r.strategy.title + " · " + r.boxLabel
            var box = AnalyzeLWBox(id: r.strategy.rawValue, title: r.strategy.title, side: r.state != 0 ? r.state : r.setupSide,
                                entry: r.entry, sl: r.sl, tp: r.tp, start: r.signalTime.map { Int($0.timeIntervalSince1970) } ?? lastT,
                                ghost: r.state == 0, color: AnalyzeStyle.hex(r.strategy), label: head, dashed: r.isWatchLike)
            if r.lockable && r.state != 0 { box.addLock(keep: r.locked ?? 0) }      // 4.20.0
            return box
        }
        var out: [AnalyzeLWBox] = []
        let pk = effectivePick
        for r in rowsForTF where r.runs && r.hasBox && !hidden.contains(r.strategy.rawValue) {
            if pk != "all" && r.strategy.rawValue != pk { continue }               // 3.2.40: the selector shows ONLY the selected setup's lines
            if r.state == 0 && !(r.strategy.rawValue == fid && showGhost) { continue }
            out.append(mk(r))
        }
        if let f = focusedResult, hidden.contains(f.strategy.rawValue), f.hasBox, f.state != 0 || showGhost { out.append(mk(f)) }
        if let e = pickedLog, e.tf == tfSafe {                                  // 3.2.37: a tapped results-log row
            let col = ["TP", "LOCK"].contains(e.outcome) ? "#26a69a" : (e.outcome == "SL" ? "#ef5350" : "#9e9e9e")
            out.append(AnalyzeLWBox(id: "log", title: e.title, side: e.side, entry: e.entry, sl: e.sl, tp: e.tp, start: Int(e.signalOpen),
                                    ghost: false, color: col,
                                    label: "\(e.sideText) · \(e.title) · \(e.outcome == "Expired" ? "Expired" : (e.outcome == "Exit" ? "Exit" : e.outcome + " hit")) \(e.pnlText) · \(e.timeText)"))
        }
        return out
    }

    private var sourceLine: String {
        let src = model.sources[tfSafe] ?? (model.loading ? "loading…" : "no data")
        var t = "Source: " + (src.hasPrefix("MT5") ? src : "fallback (" + src.replacingOccurrences(of: "fallback: ", with: "") + ")")
        if let g = model.gaps[tfSafe] { t += " · missing candles \(g), refetching" }
        if let at = model.updatedAt[tfSafe], at > 0 {
            let f = FastFmt.f("HH:mm")
            t += " · bars \(f.string(from: Date(timeIntervalSince1970: at))) Dubai"
        }
        return t
    }

    /// Previous day's close for the chart header: the last closed bar that ended by the most recent 17:00 New York
    /// (gold's daily session close). Uses 1H bars (more history), else the selected timeframe.
    private var prevDayClose: Double {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let now = Date()
        guard var cut = ny.date(bySettingHour: 17, minute: 0, second: 0, of: now) else { return 0 }
        if cut > now { cut = cut.addingTimeInterval(-86400) }
        for tf in [60, tfSafe] {
            let s = model.market.series(tf)
            if let b = s.last(where: { $0.time.addingTimeInterval(Double(tf * 60)) <= cut }) { return b.close }
        }
        return 0
    }

    private func requestMT5() { Task { await engine.analyzeRequestMT5IfDue(selectedTF: tfSafe) } }

    private func resetEdits() { editSL = nil; editTP = nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    tfChips
                    chartCard
                    NewsSetupCard(engine: engine)      // 4.16.0: next high-impact news + its setup
                    AnalyzeTradeCard(engine: engine)   // 4.9.0: Analyze Trade 15M / 30M / 1H
                    AutoPickCard(engine: engine)   // 4.6.0: Auto Pick TP methods + Analyze results export
                    resultsLog
                    focusCard
                    NewsFeedCard(limit: 5)             // 4.16.0: latest headlines
                    strategyList
                    summaryGrid
                    notes
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .glassCardGroup()
            }
            .refreshable { await model.refresh(engine, force: true) }
            .tabScrollClearance()
            .fxNavyScroll()
            .navigationTitle("Analyze")
            .fxLargeTitle()
        }
        .fxThemedCanvas()
        .fullScreenCover(isPresented: $fullScreen) { fullScreenChart }
        .onAppear { if isActive { requestMT5(); Task { await model.refresh(engine) } } }
        .onChange(of: isActive) { _, on in if on { requestMT5(); Task { await model.refresh(engine) } } }
        .onChange(of: tf) { _, _ in if isActive { requestMT5() } }
        .onChange(of: engine.analyzeMT5Stamp) { _, _ in Task { await model.refresh(engine, force: true) } }   // new MT5 bars arrived
        .onChange(of: engine.analyzeLivePrice) { _, lp in          // 3.2.37: live price through SL / TP -> results log right away
            if isActive, lp > 0 { model.livePriceForLog = lp; model.recordLiveEnds() }
        }
        .onReceive(timer) { _ in if isActive { requestMT5(); Task { await model.refresh(engine) } } }
    }

    // MARK: Sections
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("XAUUSD · GOLD").font(.caption.bold()).foregroundColor(AnalyzeStyle.gold)
                    Text(engine.analyzeMT5Symbol.isEmpty ? engine.feedTitle : "XM MT5 · \(engine.analyzeMT5Symbol)").font(.caption2).foregroundColor(Theme.muted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(engine.analyzeLivePrice > 0 ? String(format: "%.2f", engine.analyzeLivePrice) : "--")
                        .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundColor(.white)
                    Text(engine.analyzeLiveSource).font(.system(size: 9)).foregroundColor(Theme.muted)
                }
            }
            HStack(spacing: 8) {
                Label("View only · manual trading", systemImage: "eye")
                    .font(.caption2.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(AnalyzeStyle.gold.opacity(0.16)))
                    .foregroundColor(AnalyzeStyle.gold)
                Spacer()
                Button {
                    Task { await model.refresh(engine, force: true) }
                } label: {
                    Label(model.loading ? "Loading" : "Refresh", systemImage: "arrow.clockwise").font(.caption2.bold())
                }
                .disabled(model.loading)
                .foregroundColor(.white)
            }
            Text("No orders from this tab. Boxes show where each strategy would put entry, SL and TP; trade yourself in MT5 if you agree.")
                .font(.caption2).foregroundColor(Theme.muted)
            Text(model.status + (model.updated.isEmpty ? "" : " · \(model.updated) Dubai"))
                .font(.caption2.monospacedDigit()).foregroundColor(.white.opacity(0.6))
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var tfChips: some View {
        HStack(spacing: 8) {
            ForEach(AnalyzeTF.all, id: \.self) { t in
                Button {
                    tf = t
                    resetEdits()
                } label: {
                    Text(AnalyzeTF.label(t))
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundColor(tfSafe == t ? .black : .white)
                        .glassChip(selected: tfSafe == t, selectedColor: AnalyzeStyle.gold)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func money(_ v: Double) -> String {
        (v < 0 ? "−$" : "+$") + String(format: "%.2f", abs(v))
    }

    /// Result since the signal candle: "tp" / "sl" if a later candle (or the live price) reached that level, else nil.
    /// If one candle spans both levels the earlier-unknown case is reported as the stop (conservative).
    private func hitStatus(_ r: AnalyzeResult, sl: Double, tp: Double) -> String? { hitInfo(r, sl: sl, tp: tp)?.kind }

    /// "sl" / "tp" and when (open time of the candle, or now for the live price). Uses the setup's own signal timeframe series.
    private func hitInfo(_ r: AnalyzeResult, sl: Double, tp: Double) -> (kind: String, at: TimeInterval)? {
        let long = (r.state != 0 ? r.state : r.setupSide) > 0
        let bars = model.market.series(r.signalTF)
        let from = r.signalTime ?? bars.last?.time ?? Date()
        for b in bars where b.time > from {
            let hitSL = long ? b.low <= sl : b.high >= sl
            let hitTP = !r.refTP && (long ? b.high >= tp : b.low <= tp)     // 3.2.40: a reference TP line is not an exit
            if hitSL { return ("sl", b.time.timeIntervalSince1970) }
            if hitTP { return ("tp", b.time.timeIntervalSince1970) }
        }
        let live = engine.analyzeLivePrice
        let now = Date().timeIntervalSince1970
        if live > 0 {
            if long ? live <= sl : live >= sl { return ("sl", now) }
            if !r.refTP && (long ? live >= tp : live <= tp) { return ("tp", now) }
        }
        return nil
    }

    private func summaryBox(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundColor(color)
            .lineLimit(2).minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(color.opacity(0.45), lineWidth: 1))
    }

    @ViewBuilder private var priceSummaryCard: some View {
        if let r = focusedResult, r.hasBox {
            let sl = editSL ?? r.sl, tp = editTP ?? r.tp
            let long = (r.state != 0 ? r.state : r.setupSide) > 0
            let risk = abs(r.entry - sl), reward = abs(tp - r.entry)
            let live = engine.analyzeLivePrice
            let pnl = long ? live - r.entry : r.entry - live
            let hit = hitStatus(r, sl: sl, tp: tp)
            VStack(alignment: .leading, spacing: 6) {
                // the side gets its own full-width box; stop loss and take profit share the row below (three boxes side by
                // side do not fit at a readable size on a phone)
                let headText: String = (r.held != nil ? "NOT TRADING · " : "") + (r.watchOnly ? (r.tradesAllowed ? "MORNING · " : "WATCH ONLY · ") : "") + (long ? "BUY" : "SELL") + " at " + String(format: "%.2f", r.entry) + (r.confirmed.map { " · " + $0 } ?? "")
                summaryBox(headText, long ? AnalyzeStyle.long : AnalyzeStyle.short)
                HStack(spacing: 6) {
                    summaryBox("Stop loss \(String(format: "%.2f", sl)) · \(money(-risk))", AnalyzeStyle.short)
                    summaryBox((r.refTP ? "TP (reference only) " : "Take profit ") + String(format: "%.2f", tp) + " · " + money(reward), AnalyzeStyle.long)
                }
                if let st = r.statsLine {
                    Text(st).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundColor(AnalyzeStyle.long)
                }
                Group {
                    if hit == "tp" {
                        Text("Take profit hit · \(money(reward))").foregroundColor(AnalyzeStyle.long)
                    } else if hit == "sl" {
                        Text("Stop loss hit · \(money(-risk))").foregroundColor(AnalyzeStyle.short)
                    } else if live > 0 {
                        Text("Now \(String(format: "%.2f", live)) · \(money(pnl)) \(pnl >= 0 ? "in profit" : "in loss")")
                            .foregroundColor(pnl >= 0 ? AnalyzeStyle.long : AnalyzeStyle.short)
                    }
                }
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                if r.lockable, r.state != 0, editSL == nil, editTP == nil, let t = EarlyLock.line(side: r.state, entry: r.entry, tp: r.tp, keep: r.locked ?? 0) {      // 4.20.0
                    Text(t).font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor((r.locked ?? 0) > 0 ? .orange : .cyan)
                }
            }
        }
    }

    /// 3.2.34: WATCHING chips (rule fired, waiting for the next close: no box), "Held back" (confirmed but the backtest gate says no)
    /// and the single "Conflict · no trade" card when confirmed signals on this timeframe disagree.
    @ViewBuilder private var statusChips: some View {
        let rows = rowsForTF.filter { $0.runs && !hidden.contains($0.strategy.rawValue) }
        let conflict = rows.first { $0.conflict != nil }?.conflict
        let watching = rows.compactMap { $0.watching }
        let blocked = rows.filter { $0.held != nil }
        // 3.2.37: the single 12 h "Last:" lines are replaced by the results log below the chart
        if conflict != nil || !watching.isEmpty || !blocked.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if let c = conflict {
                    Text(c).font(.caption.bold()).foregroundColor(.black)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange))
                }
                ForEach(watching, id: \.self) { w in
                    Text(w).font(.caption2.bold()).foregroundColor(AnalyzeStyle.gold)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(AnalyzeStyle.gold.opacity(0.14)))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                // 3.2.36: a confirmed setup whose backtest is red / stale / missing: grey card, no box, no BUY / SELL card
                if !blocked.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(blocked) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Blocked by backtest").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundColor(.gray)
                                Text("\(r.strategy.title) · \(r.heldSide > 0 ? "BUY" : "SELL") setup" + (r.confirmed.map { " · " + $0 } ?? ""))
                                    .font(.caption2.bold()).foregroundColor(.gray)
                                if let st = r.statsLine { Text(st).font(.caption2).foregroundColor(.gray) }
                                Text((r.held ?? "Blocked by backtest").replacingOccurrences(of: "Blocked by backtest · ", with: "Backtest ") + " · not a trade")
                                    .font(.caption2).foregroundColor(Color.gray.opacity(0.8))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.gray.opacity(0.16)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.gray.opacity(0.35), lineWidth: 1))
                }
            }
        }
    }

    /// 3.2.40: numbered list of every active setup (the numbers are the ones on the chart labels): method, side, entry / SL / TP, status, mode.
    @ViewBuilder private var activeSetupsList: some View {
        let act = activeRows
        if !act.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("ACTIVE SETUPS · " + String(act.count) + " (numbers match the chart)").font(.caption2.bold()).foregroundColor(Theme.muted)
                ForEach(Array(act.enumerated()), id: \.element.id) { idx, r in
                    activeSetupRow(idx + 1, r)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
        }
    }

    private func activeSetupRow(_ n: Int, _ r: AnalyzeResult) -> some View {
        let tpWord: String = r.refTP ? "TP ref" : "TP"
        let levels: String = "entry " + String(format: "%.2f", r.entry) + " · SL " + String(format: "%.2f", r.sl) + " · " + tpWord + " " + String(format: "%.2f", r.tp)
        let head: String = r.strategy.title + " · " + r.stateText + " · " + r.modeText
        let col: Color = r.isWatchLike ? Color.gray : AnalyzeStyle.color(r.strategy)
        return Button {
            pickSetup(r.strategy.rawValue)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text(String(n)).font(.caption2.bold()).foregroundColor(.black)
                    .frame(width: 18, height: 18).background(Circle().fill(AnalyzeStyle.color(r.strategy)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(head).font(.caption.bold()).foregroundColor(col)
                    Text(levels).font(.caption2.monospacedDigit()).foregroundColor(.white.opacity(0.8))
                    if let st = r.watchStatus { Text("Status: " + st).font(.caption2).foregroundColor(.gray) }
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
    }

    /// 3.2.33 (40): the setups drawn on the chart (same filter as lwBoxes), focused one first.
    private var chartSetupRows: [AnalyzeResult] {
        let fid = focusedResult?.strategy.rawValue
        var out = rowsForTF.filter { r in
            guard r.runs && r.hasBox else { return false }
            if effectivePick != "all" && r.strategy.rawValue != effectivePick { return false }       // 3.2.40
            if hidden.contains(r.strategy.rawValue) { return r.strategy.rawValue == fid }
            return r.state != 0 || (r.strategy.rawValue == fid && showGhost)
        }
        if let i = out.firstIndex(where: { $0.strategy.rawValue == fid }) { out.insert(out.remove(at: i), at: 0) }
        return out
    }

    private func setupLineText(_ r: AnalyzeResult) -> String {
        let side = r.state != 0 ? r.stateText : (r.setupSide > 0 ? "LONG bias" : (r.setupSide < 0 ? "SHORT bias" : "WAIT"))
        let numText: String = setupNumbers[r.strategy.rawValue].map { "#" + String($0) + " " } ?? ""
        var t = numText + "\(r.strategy.title) · \(side) · R:R \(String(format: "%.1f", r.rr))"
        if r.state != 0, r.isWatchLike { t += " · " + r.modeText }
        if let c = r.confirmed { t += " · \(c)" }
        return t
    }

    /// Focused setup's name line, plus tappable "+ name" chips for the other setups on the chart.
    @ViewBuilder private var setupNameLine: some View {
        let rows = chartSetupRows
        if let f = rows.first {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    HStack(spacing: 5) {
                        Circle().fill(AnalyzeStyle.color(f.strategy)).frame(width: 7, height: 7)
                        Text(setupLineText(f)).font(.caption2.bold()).foregroundColor(AnalyzeStyle.color(f.strategy))
                            .lineLimit(1)
                    }
                    ForEach(rows.dropFirst()) { r in
                        Button {
                            focusID = r.strategy.rawValue
                            resetEdits()
                        } label: {
                            HStack(spacing: 4) {
                                Circle().fill(AnalyzeStyle.color(r.strategy)).frame(width: 6, height: 6)
                                Text("+ " + (setupNumbers[r.strategy.rawValue].map { "#" + String($0) + " " } ?? "") + r.strategy.title).font(.caption2.bold()).foregroundColor(AnalyzeStyle.color(r.strategy).opacity(0.85))
                            }
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// 3.2.35: the chart for both the inline card and the full-screen view (same data, same boxes).
    private func lwChart(inFullScreen: Bool) -> AnalyzeLWChartView {
        AnalyzeLWChartView(tf: tfSafe, bars: model.market.series(tfSafe), livePrice: engine.analyzeLivePrice,
                           boxes: lwBoxes, focusId: (pickedLog?.tf == tfSafe) ? "log" : focusedResult?.strategy.rawValue, editing: inFullScreen ? false : editing,
                           editSL: editSL, editTP: editTP, visibleBars: min(max(visibleBars, 40), 200),
                           emptyText: "No candles for \(AnalyzeTF.label(tfSafe)) yet",
                           prevClose: prevDayClose,
                           title: "XAUUSD · GOLD (XM MT5) <span>· \(AnalyzeTF.label(tfSafe))\(model.sources[tfSafe]?.hasPrefix("MT5") == false ? " · fallback feed" : "")</span>",
                           onFocus: { id in focusID = id; resetEdits() },
                           onEdit: { sl, tp in editSL = sl; editTP = tp },
                           onFullScreen: { if !inFullScreen { fullScreen = true } })
    }

    /// 3.2.35: full-screen chart (portrait): the whole display, pinch / pan, entry / SL / TP and a compact summary, a clear close button.
    private var fullScreenChart: some View {
        ZStack(alignment: .topTrailing) {
            AnalyzeStyle.chartBG.ignoresSafeArea()
            VStack(spacing: 0) {
                lwChart(inFullScreen: true)
                if let r = focusedResult, r.hasBox {
                    let sl = editSL ?? r.sl, tp = editTP ?? r.tp
                    let long = (r.state != 0 ? r.state : r.setupSide) > 0
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(long ? "BUY" : "SELL") at \(String(format: "%.2f", r.entry))" + (r.confirmed.map { " · " + $0 } ?? ""))
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(long ? AnalyzeStyle.long : AnalyzeStyle.short)
                        HStack(spacing: 10) {
                            Text("SL \(String(format: "%.2f", sl))").foregroundColor(AnalyzeStyle.short)
                            Text("TP \(String(format: "%.2f", tp))").foregroundColor(AnalyzeStyle.long)
                            Text("Now \(String(format: "%.2f", engine.analyzeLivePrice))").foregroundColor(.white.opacity(0.85))
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        if let st = r.statsLine { Text(st).font(.system(size: 10, weight: .semibold)).foregroundColor(AnalyzeStyle.long) }
                    }
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.55))
                }
            }
            Button { fullScreen = false } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.black.opacity(0.65)))
                    .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
            }
            .padding(.top, 8).padding(.trailing, 10)
            .accessibilityLabel("Close the full-screen chart")
        }
        .statusBarHidden(true)
    }

    private var chartCard: some View {
        let sigCount = activeRows.count                        // 3.2.40: all active setups of all methods, watch-only / not trading included
        let watchCount = activeRows.filter { $0.isWatchLike }.count
        let countText: String = String(sigCount) + " setup" + (sigCount == 1 ? "" : "s") + (watchCount > 0 ? " (" + String(watchCount) + " watch only)" : "")
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(AnalyzeTF.label(tfSafe)) CHART").font(.caption2.bold()).foregroundColor(Theme.muted)
                Text(countText).font(.caption2.bold()).foregroundColor(AnalyzeStyle.gold)
                Spacer()
                Button { fullScreen = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.bold())
                        .padding(7)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open the chart full screen")
                Menu {
                    ForEach([60, 90, 140, 200], id: \.self) { n in Button("\(n) candles") { visibleBars = n } }
                    Divider()
                    Button(tallChart ? "Height: Compact" : "Height: Tall") { tallChart.toggle() }
                } label: {
                    Label("\(min(max(visibleBars, 40), 200))", systemImage: "plus.magnifyingglass").font(.caption2.bold())
                }
                .foregroundColor(.white)
                Button {
                    editing.toggle()
                } label: {
                    Label(editing ? "Editing" : "Edit SL/TP", systemImage: editing ? "hand.draw.fill" : "hand.draw")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(editing ? AnalyzeStyle.gold : Color.white.opacity(0.10)))
                        .foregroundColor(editing ? .black : .white)
                }
                .buttonStyle(.plain)
                .disabled(focusedResult?.hasBox != true)
            }
            if chartBars.isEmpty {
                Text(model.loading ? "Loading candles…" : "No candles for \(AnalyzeTF.label(tfSafe)) yet")
                    .font(.caption).foregroundColor(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 300)
                    .background(AnalyzeStyle.chartBG)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                // 3.2.33 (40): strategy names moved out of the plot into this line above the chart.
                setupSelector
                setupNameLine
                statusChips
                activeSetupsList
                // 3.2.33 (40): one clear summary row: BUY/SELL at entry, stop loss, take profit, and where the live price is now.
                priceSummaryCard
                // 3.2.33: TradingView Lightweight Charts (pinch zoom, pan, crosshair). The old Canvas chart (AnalyzeChartView) is kept in this file.
                lwChart(inFullScreen: false)
                    .frame(height: tallChart ? 560 : 400)
                    .padding(.horizontal, -32)                                   // 3.2.35: edge to edge (outer 16 + card 16)
            }
            Text(sourceLine)
                .font(.caption2.monospacedDigit()).foregroundColor(sourceLine.hasPrefix("Source: MT5") ? AnalyzeStyle.long : .yellow)
            Text(editing ? "Drag on the chart near the red (SL) or green (TP) edge to plan your own levels. R:R updates live. Nothing is sent."
                         : "Green = entry to TP, red = entry to SL, starting at the signal candle. Pinch to zoom, drag to pan, tap a box or a strategy below to focus it, double tap the chart (or use the arrows button) for full screen.")
                .font(.caption2).foregroundColor(Theme.muted)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    // MARK: Results log (3.2.37)
    private var logRows: [AnalyzeLogEntry] {
        let byTF = logAllTF ? model.logEntries : model.logEntries.filter { $0.tf == tfSafe }
        let day = logDayShown
        return byTF.filter { AnalyzeResultLog.dayId($0.endedAt) == day }
    }
    /// 4.9.0: trading days that have results (newest first); today's trading day is always listed.
    private var logDays: [Int] {
        let today = AnalyzeResultLog.dayId(Date().timeIntervalSince1970)
        return Array(Set(model.logEntries.map { AnalyzeResultLog.dayId($0.endedAt) } + [today])).sorted(by: >)
    }
    private var logDayShown: Int { logDay ?? AnalyzeResultLog.dayId(Date().timeIntervalSince1970) }

    private var resultsLog: some View {
        let rows = logRows
        let wins = rows.filter { ["TP", "LOCK"].contains($0.outcome) || ($0.outcome == "Exit" && $0.pnl > 0) }.count      // 3.2.38: Exit = flip / structure exit
        let losses = rows.filter { $0.outcome == "SL" || ($0.outcome == "Exit" && $0.pnl <= 0) }.count
        let expired = rows.filter { $0.outcome == "Expired" }.count
        let net = rows.reduce(0.0) { $0 + $1.pnl }
        let winPct = (wins + losses) > 0 ? Double(wins) / Double(wins + losses) * 100 : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("RESULTS LOG").font(.caption2.bold()).foregroundColor(Theme.muted)
                Spacer()
                Button { logAllTF.toggle() } label: {
                    Text(logAllTF ? "All timeframes" : "\(AnalyzeTF.label(tfSafe)) only").font(.caption2.bold())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain).foregroundColor(.white)
            }
            // 4.9.0: one trading day at a time (rolls when the gold day closes / opens), arrows go to older / newer days
            let days = logDays
            let shown = logDayShown
            let idx = days.firstIndex(of: shown) ?? 0
            HStack {
                Button { if idx + 1 < days.count { logDay = days[idx + 1]; pickedLog = nil } } label: { Image(systemName: "chevron.left.circle.fill") }
                    .buttonStyle(.plain).foregroundColor(idx + 1 < days.count ? .yellow : .gray).disabled(idx + 1 >= days.count)
                Spacer()
                VStack(spacing: 1) {
                    Text((idx == 0 && shown == AnalyzeResultLog.dayId(Date().timeIntervalSince1970) ? "Today · " : "") + AnalyzeResultLog.dayLabel(shown))
                        .font(.caption.bold()).foregroundColor(.white)
                    Text(AnalyzeResultLog.dayHours(shown)).font(.system(size: 9)).foregroundColor(Theme.muted)
                }
                Spacer()
                Button { if idx > 0 { logDay = days[idx - 1]; pickedLog = nil } } label: { Image(systemName: "chevron.right.circle.fill") }
                    .buttonStyle(.plain).foregroundColor(idx > 0 ? .yellow : .gray).disabled(idx == 0)
            }
            .font(.title3)
            if rows.isEmpty {
                Text("No closed setups on this trading day yet. A setup is listed here when it hits SL or TP, or expires.")
                    .font(.caption2).foregroundColor(Theme.muted)
            } else {
                HStack(spacing: 10) {
                    Text("\(wins) TP").foregroundColor(AnalyzeStyle.long)
                    Text("\(losses) SL").foregroundColor(AnalyzeStyle.short)
                    if expired > 0 { Text("\(expired) expired").foregroundColor(Theme.muted) }
                    Text(String(format: "%.0f%% win", winPct)).foregroundColor(.white)
                    Spacer()
                    Text("Net " + (net < 0 ? "−$" : "+$") + String(format: "%.2f", abs(net)))
                        .foregroundColor(net >= 0 ? AnalyzeStyle.long : AnalyzeStyle.short)
                }
                .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
                // 4.9.0: All / TP only / SL only (the numbers above stay for the whole day)
                HStack(spacing: 6) {
                    ForEach(Array(["All", "TP only", "SL only"].enumerated()), id: \.offset) { i, name in
                        Button { logOutcome = i; pickedLog = nil } label: {
                            Text(name).font(.caption2.bold())
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Capsule().fill(logOutcome == i
                                    ? (i == 1 ? AnalyzeStyle.long : (i == 2 ? AnalyzeStyle.short : Color.white.opacity(0.25)))
                                    : Color.white.opacity(0.08)))
                                .foregroundColor(.white)
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                }
                let shownRows = logOutcome == 1 ? rows.filter { ["TP", "LOCK"].contains($0.outcome) || ($0.outcome == "Exit" && $0.pnl > 0) }
                              : (logOutcome == 2 ? rows.filter { $0.outcome == "SL" || ($0.outcome == "Exit" && $0.pnl <= 0) } : rows)
                if shownRows.isEmpty {
                    Text(logOutcome == 1 ? "No TP on this day." : "No SL on this day.").font(.caption2).foregroundColor(Theme.muted)
                }
                ForEach(shownRows) { e in
                    Button {
                        if pickedLog?.id == e.id { pickedLog = nil } else {
                            pickedLog = e
                            if e.tf != tfSafe, AnalyzeTF.all.contains(e.tf) { tf = e.tf }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(e.outcome == "Expired" ? "EXP" : e.outcome)
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                .foregroundColor(.white)
                                .frame(width: 30)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(["TP", "LOCK"].contains(e.outcome) ? AnalyzeStyle.long : (e.outcome == "SL" ? AnalyzeStyle.short : Color.gray)))
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text(e.title).font(.caption2.bold()).foregroundColor(.white)
                                    Text(AnalyzeTF.label(e.tf)).font(.system(size: 9, weight: .bold)).foregroundColor(Theme.muted)
                                    Text(e.sideText).font(.system(size: 9, weight: .heavy))
                                        .foregroundColor(e.side > 0 ? AnalyzeStyle.long : AnalyzeStyle.short)
                                    if e.wide == true {      // 4.17.0
                                        Text("WIDE").font(.system(size: 8, weight: .bold)).foregroundColor(.cyan)
                                            .padding(.horizontal, 4).background(Capsule().fill(Color.cyan.opacity(0.15)))
                                    }
                                    if e.blocked {
                                        Text("blocked").font(.system(size: 8, weight: .bold)).foregroundColor(.gray)
                                            .padding(.horizontal, 4).background(Capsule().fill(Color.gray.opacity(0.2)))
                                    }
                                }
                                Text("Entry \(String(format: "%.2f", e.entry)) · SL \(String(format: "%.2f", e.sl)) · TP \(String(format: "%.2f", e.tp))")
                                    .font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.muted)
                            }
                            Spacer(minLength: 4)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(e.pnlText).font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(e.outcome == "Expired" ? Theme.muted : (e.pnl >= 0 ? AnalyzeStyle.long : AnalyzeStyle.short))
                                Text("\(e.dateText) \(e.timeText)").font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.muted)
                            }
                        }
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(pickedLog?.id == e.id ? AnalyzeStyle.gold.opacity(0.16) : Color.white.opacity(0.04)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("Tap a row to show that setup on the chart (tap again to hide). $ = price distance from entry (not money). One trading day per page, last \(AnalyzeResultLog.keepDays) days kept.")
                    .font(.system(size: 9)).foregroundColor(Theme.muted)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    @ViewBuilder private var focusCard: some View {
        if let r = focusedResult {
            let sl = editSL ?? r.sl, tp = editTP ?? r.tp
            let risk = abs(r.entry - sl), reward = abs(tp - r.entry)
            let rr = risk > 0 ? reward / risk : 0
            let edited = editSL != nil || editTP != nil
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Circle().fill(AnalyzeStyle.color(r.strategy)).frame(width: 8, height: 8)
                    Text(r.strategy.title).font(.headline.bold()).foregroundColor(.white)
                    Text(AnalyzeTF.label(r.tf)).font(.caption2.bold()).foregroundColor(Theme.muted)
                    Spacer()
                    stateBadge(r)
                }
                if r.watchOnly {
                    Text((r.tradesAllowed ? "MORNING SETUP — trades ALLOWED (Pro tab switch)" : "WATCH ONLY — no trades") + (r.watchStatus.map { " · Status: " + $0 } ?? ""))
                        .font(.caption2.bold()).foregroundColor(.yellow)
                }
                if r.hasBox && (r.state != 0 || showGhost) {
                    HStack(spacing: 10) {
                        level("ENTRY", r.entry, AnalyzeStyle.gold)
                        level("STOP", sl, AnalyzeStyle.short)
                        level(r.refTP ? "TP (REFERENCE)" : "TARGET", tp, AnalyzeStyle.long)
                    }
                    HStack {
                        Text(String(format: "Risk $%.2f · Reward $%.2f · R:R %.2f", risk, reward, rr))
                            .font(.caption.monospacedDigit().bold()).foregroundColor(.white)
                        Spacer()
                        if edited {
                            Button("Reset") { resetEdits() }.font(.caption2.bold()).foregroundColor(AnalyzeStyle.gold)
                        }
                    }
                    if r.state == 0 {
                        Text("WAIT: these are the strategy's planned levels for its current bias, not a signal.")
                            .font(.caption2).foregroundColor(.yellow)
                    }
                    if edited {
                        Text("Your own plan (edited). Place it yourself in MT5 if you want it.")
                            .font(.caption2).foregroundColor(AnalyzeStyle.gold)
                    }
                }
                Text(r.reason).font(.caption2).foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(r.strategy.source + (r.native ? " · ★ tested on \(AnalyzeTF.label(r.tf))" : " · not its usual timeframe"))
                        .font(.caption2).foregroundColor(.white.opacity(0.5))
                    Spacer()
                    Toggle("Setup bias", isOn: $showGhost).labelsHidden().tint(AnalyzeStyle.gold).scaleEffect(0.75)
                    Text("Bias box").font(.caption2).foregroundColor(.white.opacity(0.5))
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
    }

    private func level(_ t: String, _ v: Double, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.system(size: 9, weight: .bold)).foregroundColor(Theme.muted)
            Text(String(format: "%.2f", v)).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundColor(c)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stateBadge(_ r: AnalyzeResult) -> some View {
        var t = r.runs ? (r.state != 0 && (r.barsAgo ?? 0) > 0 ? "\(r.stateText) · \(r.barsAgo ?? 0) ago" : r.stateText) : "N/A"
        if r.watchOnly, let w = r.watchStatus { t = "WATCH · " + w + (r.state != 0 ? " · " + r.stateText : "") }     // 3.2.40
        if r.held != nil, r.state != 0 { t = "NOT TRADING · " + r.stateText }     // 3.2.40: backtest red / stale: drawn, no order
        return Text(t + (r.confidence.map { r.state != 0 ? " · \($0)%" : "" } ?? ""))
            .font(.caption2.bold())
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(AnalyzeStyle.stateColor(r.state).opacity(r.state == 0 ? 0.15 : 0.25)))
            .foregroundColor(r.state == 0 ? Theme.muted : AnalyzeStyle.stateColor(r.state))
    }

    private var strategyList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ALL STRATEGIES · \(AnalyzeTF.label(tfSafe))").font(.caption2.bold()).foregroundColor(Theme.muted)
            ForEach(rowsForTF) { r in
                let isHidden = hidden.contains(r.strategy.rawValue)
                let isFocus = focusedResult?.strategy == r.strategy
                HStack(alignment: .top, spacing: 8) {
                    Button { setHidden(r.strategy, !isHidden) } label: {
                        Image(systemName: isHidden ? "eye.slash" : "eye")
                            .font(.caption).foregroundColor(isHidden ? Theme.muted : AnalyzeStyle.gold)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle().fill(AnalyzeStyle.color(r.strategy)).frame(width: 6, height: 6)
                            Text(r.strategy.title).font(.caption.bold()).foregroundColor(r.runs ? .white : Theme.muted)
                            if r.native { Text("★").font(.caption2).foregroundColor(AnalyzeStyle.gold) }
                            Spacer()
                            stateBadge(r)
                        }
                        Text(r.reason).font(.caption2).foregroundColor(Theme.muted).lineLimit(2)
                    }
                }
                .padding(.vertical, 5).padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 10).fill(isFocus ? AnalyzeStyle.gold.opacity(0.10) : Color.clear))
                .contentShape(Rectangle())
                .onTapGesture {
                    focusID = r.strategy.rawValue
                    resetEdits()
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var summaryGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SUMMARY · STRATEGY × TIMEFRAME").font(.caption2.bold()).foregroundColor(Theme.muted)
            HStack(spacing: 3) {
                Text("").frame(width: 78, alignment: .leading)
                ForEach(AnalyzeTF.all, id: \.self) { t in
                    Text(AnalyzeTF.label(t)).font(.system(size: 10, weight: .bold))
                        .foregroundColor(t == tfSafe ? AnalyzeStyle.gold : Theme.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(AnalyzeStrategy.allCases) { s in
                HStack(spacing: 3) {
                    Text(s.title).font(.system(size: 10, weight: .semibold)).foregroundColor(.white)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(width: 78, alignment: .leading)
                    ForEach(AnalyzeTF.all, id: \.self) { t in
                        let r = result(s, t)
                        let st = r?.state ?? 0
                        VStack(spacing: 1) {
                            Text(r == nil ? "·" : (r!.runs ? (st > 0 ? "LONG" : (st < 0 ? "SHORT" : "WAIT")) : "–"))
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundColor(st == 0 ? Theme.muted : AnalyzeStyle.stateColor(st))
                            Text(r?.shortReason ?? "")
                                .font(.system(size: 7)).foregroundColor(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(st == 0 ? Color.white.opacity(0.035) : AnalyzeStyle.stateColor(st).opacity(0.16)))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .stroke(t == tfSafe && focusedResult?.strategy == s ? AnalyzeStyle.gold : Color.clear, lineWidth: 1))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            tf = t
                            focusID = s.rawValue
                            resetEdits()
                        }
                    }
                }
            }
            Text("Tap a cell to open that timeframe and focus the strategy. ★ = the timeframe the strategy was built for.")
                .font(.caption2).foregroundColor(Theme.muted)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("View only. This tab never places, sends or queues an order and does not change Auto Trade or any strategy switch. It uses your saved strategy settings. Candles: \(model.source.isEmpty ? "MT5 bars (bridge v3.41) or the app's feed" : model.source). MT5 bars come from bridge v3.41 only when this tab asks (a few small ntfy messages, Power must be ON).")
            Text("App rules reused: Normal, Layers, Scalping, Bounce, Sniper, Small Trend, Breakout and the 7 Pro patterns. Ported from the MT5 EA for display: \(engine.eaWatcherName) rules (setups B/Q/N/K, 10-rule vote at 70%, trend agreement, ATR stops) and Level Bounce entries.")
            Text("Cooldowns, 'already fired' memory, position caps and live fills are not applied, so a box here can differ from what the app or EA actually traded. Signals are checked on the last closed candle and the last 12 candles (a box stays while its SL/TP has not been hit). Educational tool, not financial advice.")
        }
        .font(.caption2)
        .foregroundColor(.gray.opacity(0.75))
    }
}
