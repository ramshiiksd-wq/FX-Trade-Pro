import SwiftUI
import UIKit

// 4.5.0 (bridge v3.54): TRADE HISTORY EXPORT.
// The app asks the EA (TRADEHIST, read-only, unsigned like BTHIST) for the closed trades in MT5's own deal history:
// "Get past trades" fetches what was already taken; "Keep adding new trades" asks again every 30 minutes for the trades
// closed since the newest one stored, so future trades land in the same list. Everything is kept on this phone
// (Application Support/trade_history.json, merged by MT5 position id) and exported as a CSV + a text summary.

struct TradeRecord: Codable, Identifiable, Equatable {
    var id: Int64                 // MT5 position id
    var tag: String
    var symbol: String
    var side: String
    var lot: Double
    var openUtc: Double
    var openPx: Double
    var closeUtc: Double
    var closePx: Double
    var sl0: Double
    var tp0: Double
    var slEnd: Double
    var tpEnd: Double
    var profit: Double
    var swap: Double
    var commission: Double
    var reason: String            // SL, TP, EA, MANUAL, STOPOUT, OTHER
    var magic: Int64
    var maxUp: Double?            // best price move in $ while open (EA v3.54+)
    var maxDown: Double?          // worst price move in $ while open (EA v3.54+)
    var currency: String = "USD"

    var net: Double { profit + swap + commission }
    var durationMin: Double { openUtc > 0 ? max(0, (closeUtc - openUtc) / 60) : 0 }
    var priceMove: Double { openPx > 0 ? (side == "BUY" ? closePx - openPx : openPx - closePx) : 0 }
    var strategyName: String {
        switch tag {
        case "": return magic == 0 ? "MANUAL" : "EA (no tag)"
        case "MANUAL": return "MANUAL"
        case "A": return "EA WATCHER"
        case "R": return "GOLD R"
        default: return RealtimeGoldEngine.strategyName(tag)
        }
    }

    /// One row of the EA's TRADEHIST message (see the v3.54 block at the end of the EA).
    static func parse(_ row: String, currency: String) -> TradeRecord? {
        let f = row.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 18, let id = Int64(f[0]), id > 0 else { return nil }
        func d(_ i: Int) -> Double { i < f.count ? (Double(f[i]) ?? 0) : 0 }
        func o(_ i: Int) -> Double? { i < f.count && !f[i].isEmpty ? Double(f[i]) : nil }
        return TradeRecord(id: id, tag: f[1], symbol: f[2], side: f[3], lot: d(4), openUtc: d(5), openPx: d(6), closeUtc: d(7),
                           closePx: d(8), sl0: d(9), tp0: d(10), slEnd: d(11), tpEnd: d(12), profit: d(13), swap: d(14),
                           commission: d(15), reason: f[16], magic: Int64(f[17]) ?? 0, maxUp: o(18), maxDown: o(19), currency: currency)
    }
}

final class TradeHistoryStore: ObservableObject {
    static let shared = TradeHistoryStore()

    @Published private(set) var trades: [TradeRecord] = []        // oldest close first
    @Published var status = ""
    @Published var waiting = false
    @Published var autoSync: Bool = (UserDefaults.standard.object(forKey: "trade_hist_auto") as? Bool) ?? true {   // "Keep adding new trades"
        didSet { UserDefaults.standard.set(autoSync, forKey: "trade_hist_auto") }
    }
    var lastAutoRequest: TimeInterval = 0
    var lastAnswer: TimeInterval = 0

    private let fileURL: URL = {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("trade_history.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: fileURL), let list = try? JSONDecoder().decode([TradeRecord].self, from: data) {
            trades = list.sorted { $0.closeUtc < $1.closeUtc }
        }
    }

    var newestCloseUtc: Double { trades.last?.closeUtc ?? 0 }

    private func save() {
        if let data = try? JSONEncoder().encode(trades) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// TRADEHIST messages in an ntfy poll answer. Merges by position id (a later copy replaces an older one).
    func ingest(fromNtfy text: String) {
        guard text.contains("TRADEHIST") else { return }
        var got: [TradeRecord] = []
        var finished = false
        for line in text.split(whereSeparator: { $0.isNewline }) where line.contains("TRADEHIST") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let msg = obj["message"] as? String,
                  let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any],
                  (m["source"] as? String) == "MT5", (m["type"] as? String) == "TRADEHIST" else { continue }
            let cur = (m["cur"] as? String) ?? "USD"
            let rows = (m["rows"] as? String) ?? ""
            for r in rows.split(separator: ";") { if let t = TradeRecord.parse(String(r), currency: cur) { got.append(t) } }
            if (m["last"] as? Bool) == true { finished = true }
        }
        let apply = {
            var byId = Dictionary(self.trades.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var added = 0
            for t in got {
                if byId[t.id] == nil { added += 1 }
                var t2 = t
                if t2.maxUp == nil, let old = byId[t.id] { t2.maxUp = old.maxUp; t2.maxDown = old.maxDown }
                byId[t.id] = t2
            }
            if !got.isEmpty {
                self.trades = byId.values.sorted { $0.closeUtc < $1.closeUtc }
                self.save()
            }
            self.lastAnswer = Date().timeIntervalSince1970
            if finished || !got.isEmpty {
                self.status = (added > 0 ? "\(added) new trade\(added == 1 ? "" : "s") added. " : "No new trades. ") + "\(self.trades.count) stored."
            }
            if finished { self.waiting = false }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func clearAll() {
        trades = []
        save()
        status = "History cleared on this phone (MT5 still has it: tap Get past trades)."
    }

    // MARK: export

    static func dubai(_ t: Double) -> String {
        guard t > 0 else { return "" }
        return FastFmt.dubai(t, "yyyy-MM-dd HH:mm:ss")
    }
    static func dubaiPart(_ t: Double, _ fmt: String) -> String {
        guard t > 0 else { return "" }
        return FastFmt.dubai(t, fmt)
    }
    private static func n(_ v: Double, _ dp: Int = 2) -> String { String(format: "%.\(dp)f", v) }
    private static func q(_ s: String) -> String { s.contains(",") || s.contains("\"") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }

    /// 4.9.0: trades opened by the app / EA methods only (manual trades left out).
    var appTrades: [TradeRecord] { trades.filter { $0.tag.uppercased() != "MANUAL" } }
    private func pick(_ appOnly: Bool) -> [TradeRecord] { appOnly ? appTrades : trades }

    func csv(appOnly: Bool = false) -> String {
        var out = ["Position,Strategy tag,Strategy,Symbol,Side,Lot,Open time (Dubai),Open price,Close time (Dubai),Close price,Minutes open,"
                 + "Initial SL,Initial TP,SL at close,TP at close,Closed by,Price move $,Profit,Swap,Commission,Net,Result,"
                 + "Best move $,Worst move $,Open hour (Dubai),Weekday,Currency"]
        for t in pick(appOnly) {
            let cols: [String] = [
                String(t.id), t.tag, Self.q(t.strategyName), t.symbol, t.side, Self.n(t.lot), Self.dubai(t.openUtc), Self.n(t.openPx, 3),
                Self.dubai(t.closeUtc), Self.n(t.closePx, 3), Self.n(t.durationMin, 1),
                t.sl0 > 0 ? Self.n(t.sl0, 3) : "", t.tp0 > 0 ? Self.n(t.tp0, 3) : "", t.slEnd > 0 ? Self.n(t.slEnd, 3) : "", t.tpEnd > 0 ? Self.n(t.tpEnd, 3) : "",
                t.reason, Self.n(t.priceMove), Self.n(t.profit), Self.n(t.swap), Self.n(t.commission), Self.n(t.net),
                t.net > 0 ? "WIN" : (t.net < 0 ? "LOSS" : "FLAT"),
                t.maxUp.map { Self.n($0) } ?? "", t.maxDown.map { Self.n($0) } ?? "",
                Self.dubaiPart(t.openUtc, "HH"), Self.dubaiPart(t.openUtc, "EEE"), t.currency
            ]
            out.append(cols.joined(separator: ","))
        }
        return out.joined(separator: "\n") + "\n"
    }

    struct Stats { var trades = 0; var wins = 0; var gross = 0.0; var loss = 0.0; var net = 0.0
        var winPct: Double { trades > 0 ? Double(wins) * 100 / Double(trades) : 0 }
        var pf: Double { loss > 0 ? gross / loss : (gross > 0 ? .infinity : 0) }
        mutating func add(_ t: TradeRecord) { trades += 1; net += t.net; if t.net > 0 { wins += 1; gross += t.net } else { loss += -t.net } }
        var line: String { "\(trades) trades · \(String(format: "%.0f", winPct))% win · PF \(pf.isInfinite ? "inf" : String(format: "%.2f", pf)) · net \(String(format: "%+.2f", net))" }
    }

    func stats(by key: (TradeRecord) -> String, appOnly: Bool = false) -> [(String, Stats)] {
        var m: [String: Stats] = [:]
        for t in pick(appOnly) { m[key(t), default: Stats()].add(t) }
        return m.sorted { $0.value.net > $1.value.net }
    }

    func summaryText(appOnly: Bool = false) -> String {
        let trades = pick(appOnly)
        var all = Stats(); trades.forEach { all.add($0) }
        var out = [appOnly ? "TRADE HISTORY · APP TRADES ONLY (no manual trades; closed trades from MT5, times Dubai)" : "TRADE HISTORY (closed trades from MT5, times Dubai)",
                   "Exported \(Self.dubai(Date().timeIntervalSince1970)) Dubai",
                   trades.isEmpty ? "No trades." : "From \(Self.dubai(trades.first!.closeUtc)) to \(Self.dubai(trades.last!.closeUtc))",
                   "", "ALL: " + all.line, "", "BY STRATEGY"]
        for (k, s) in stats(by: { $0.strategyName + " [" + $0.tag + "]" }, appOnly: appOnly) { out.append("  \(k): \(s.line)") }
        out += ["", "BY HOW IT CLOSED"]
        for (k, s) in stats(by: { $0.reason }, appOnly: appOnly) { out.append("  \(k): \(s.line)") }
        out += ["", "BY OPEN HOUR (Dubai)"]
        for (k, s) in stats(by: { Self.dubaiPart($0.openUtc, "HH") + ":00" }, appOnly: appOnly).sorted(by: { $0.0 < $1.0 }) { out.append("  \(k): \(s.line)") }
        out += ["", "BY SIDE"]
        for (k, s) in stats(by: { $0.side }, appOnly: appOnly) { out.append("  \(k): \(s.line)") }
        let withMfe = trades.filter { $0.maxUp != nil }
        if !withMfe.isEmpty {
            let gaveBack = withMfe.filter { ($0.maxUp ?? 0) >= 2 && $0.net <= 0 }.count
            out += ["", "Best / worst move recorded for \(withMfe.count) trades: \(gaveBack) were $2+ in profit and still closed at a loss or flat."]
        }
        return out.joined(separator: "\n") + "\n"
    }

    func fileName(_ ext: String) -> String { "TradeHistory_" + Self.dubaiPart(Date().timeIntervalSince1970, "yyyy-MM-dd_HHmm") + "." + ext }
}

// MARK: - UI (Signals tab, under the Level Scalper card)

private struct HistShare: Identifiable { let id = UUID(); let urls: [URL] }
private struct HistShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct TradeHistoryCard: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @ObservedObject private var store = TradeHistoryStore.shared
    @State private var rangeDays = 30
    @State private var share: HistShare?
    @State private var exportError = ""
    @State private var confirmClear = false

    private let ranges: [(String, Int)] = [("7 days", 7), ("30 days", 30), ("90 days", 90), ("1 year", 365), ("All", 0)]

    private func export(appOnly: Bool = false) {
        let dir = FileManager.default.temporaryDirectory
        let tag = appOnly ? "TradeHistory_AppOnly" : "TradeHistory"
        let csvURL = dir.appendingPathComponent(store.fileName("csv").replacingOccurrences(of: "TradeHistory", with: tag))
        let txtURL = dir.appendingPathComponent(store.fileName("txt").replacingOccurrences(of: "TradeHistory", with: tag))
        do {
            try store.csv(appOnly: appOnly).write(to: csvURL, atomically: true, encoding: .utf8)
            try store.summaryText(appOnly: appOnly).write(to: txtURL, atomically: true, encoding: .utf8)
            // 4.7.0: every signal (sent, blocked + why, EA refused, Analyze) with entry / SL / TP and TP / SL result
            let sigURL = dir.appendingPathComponent(store.fileName("csv").replacingOccurrences(of: "TradeHistory", with: "Signals"))
            let sumURL = dir.appendingPathComponent(store.fileName("txt").replacingOccurrences(of: "TradeHistory", with: "Signals"))
            try SignalJournal.shared.csv().write(to: sigURL, atomically: true, encoding: .utf8)
            try SignalJournal.shared.summary().write(to: sumURL, atomically: true, encoding: .utf8)
            exportError = ""
            share = HistShare(urls: [csvURL, txtURL, sigURL, sumURL])
        } catch { exportError = "Export failed: " + error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TRADE HISTORY").font(.headline.bold()).foregroundColor(.yellow)
                Spacer()
                Text("\(store.trades.count) trades").font(.caption.bold()).foregroundColor(.gray)
            }
            Text("Closed trades from MT5 (this EA + manual gold trades): strategy, entry / exit, SL / TP, how it closed, profit, and (EA v3.54+) the best and worst move while open. Export shares a CSV and a summary you can send to Claude to fix the strategies. It also adds the SIGNAL LOG: every signal of every method (sent, or blocked and why), orders the EA refused and the Analyze tab setups, each with entry / SL / TP and whether TP or SL was hit (\(SignalJournal.shared.count) signals stored).")
                .font(.caption2).foregroundColor(.gray)

            Picker("Range", selection: $rangeDays) { ForEach(ranges, id: \.1) { Text($0.0).tag($0.1) } }
                .pickerStyle(.segmented)
            HStack(spacing: 10) {
                Button {
                    let from = rangeDays == 0 ? 0 : Date().timeIntervalSince1970 - Double(rangeDays) * 86400
                    store.waiting = true
                    store.status = "Asking the EA…"
                    Task {
                        let ok = await engine.requestTradeHistory(from: from)
                        if !ok { store.waiting = false; store.status = "Not sent: needs Power ON and the MT5 webhook (or ntfy is paused)." }
                    }
                } label: { Text(store.waiting ? "Waiting for MT5…" : "Get past trades").font(.caption.bold()) }
                    .buttonStyle(.borderedProminent).tint(.yellow).foregroundColor(.black)
                Button { export() } label: { Text("Export CSV").font(.caption.bold()) }
                    .buttonStyle(.bordered).disabled(store.trades.isEmpty && SignalJournal.shared.count == 0)
            }
            // 4.9.0: the same export without manual trades (app / EA method trades + the Signal log)
            Button { export(appOnly: true) } label: { Text("Export app trades only (\(store.appTrades.count), no manual)").font(.caption.bold()) }
                .buttonStyle(.bordered).tint(.green)
            Toggle(isOn: $store.autoSync) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep adding new trades").font(.caption.bold()).foregroundColor(.white)
                    Text("Every 30 min while the app is open it asks for the trades closed since the last one, so future trades go into the same export.")
                        .font(.caption2).foregroundColor(.gray)
                }
            }.tint(.yellow)
            if !store.status.isEmpty { Text(store.status).font(.caption2).foregroundColor(.gray) }
            if !exportError.isEmpty { Text(exportError).font(.caption2).foregroundColor(.red) }

            if !store.trades.isEmpty {
                Divider()
                Text("By strategy").font(.caption.bold()).foregroundColor(.white)
                ForEach(store.stats(by: { $0.strategyName }), id: \.0) { item in
                    let s = item.1
                    HStack {
                        Text(item.0).font(.caption2.bold()).foregroundColor(.white)
                        Spacer()
                        Text(s.line).font(.caption2).foregroundColor(s.net >= 0 ? .green : .red)
                    }
                }
                Button(role: .destructive) { confirmClear = true } label: { Text("Clear stored history").font(.caption2) }
                    .confirmationDialog("Delete the trade history stored on this phone? MT5 keeps its own copy.", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("Clear", role: .destructive) { store.clearAll() }
                    }
            }
            Text("Needs bridge EA v3.54. Read-only: it never opens, changes or closes a trade.").font(.caption2).foregroundColor(.gray)
        }
        .padding()
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
        .sheet(item: $share) { HistShareSheet(urls: $0.urls) }
    }
}
