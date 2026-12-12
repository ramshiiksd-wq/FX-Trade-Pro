import SwiftUI
import UIKit

// 3.2.40: MORNING WATCH LOG (Pro tab, under the watch-only cards). Shows / exports the persisted log of the three watch-only setups
// (MorningLog.swift). Nothing here sends an order, a config or a message: the only outgoing thing is the share sheet the user opens.
extension RealtimeGoldEngine {
    /// Loads the XM candles the Analyze tab uses and lets the three watch setups record their signals (idempotent, same ids).
    func refreshMorningLog() async {
        let loaded = await analyzeLoadCandlesMT5()
        let settings = await analyzeSettingsSnapshot()
        let mk = AnalyzeMarket(bars: loaded.bars, mt5: Set(loaded.sources.filter { $0.value.hasPrefix("MT5") }.map { $0.key }), enforceMT5: true, gap: [:])
        let now = Date().timeIntervalSince1970
        await Task.detached(priority: .utility) {
            for st in AnalyzeStrategy.allCases {
                guard let w = st.watch else { continue }
                _ = AnalyzeCalc.analyzeWatch(w, st: st, tf: 5, market: mk, settings: settings, now: now)   // records into MorningLog (tf 5)
            }
        }.value
    }
}

private struct MorningShare: Identifiable { let id = UUID(); let urls: [URL] }

private struct MorningShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct MorningLogView: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var rows: [MorningLogEntry] = MorningLog.entries()
    @State private var loading = false
    @State private var showAll = false
    @State private var share: MorningShare?
    @State private var exportError = ""

    private func reload() { rows = MorningLog.entries() }

    private func statLine(_ name: String, _ s: MorningStats) -> some View {
        let pf: String = s.pf.isInfinite ? "inf" : MorningLog.f2(s.pf)
        let winText: String = String(format: "%.0f", s.winPct)
        let netText: String = MorningLog.money(s.net)
        var line: String = "\(s.trades) trades · \(winText)% win · PF \(pf) · net \(netText)"
        if s.open > 0 { line += " · \(s.open) open" }
        return HStack {
            Text(name).font(.caption.bold()).foregroundColor(.white)
            Spacer()
            Text(line).font(.caption2).foregroundColor(.gray)
        }
    }

    private func row(_ e: MorningLogEntry) -> some View {
        var pnlText: String = ""
        if let p = e.pnl { pnlText = MorningLog.money(p) + " (" + MorningLog.f2(e.rResult ?? 0) + "R)" }
        var exitText = ""
        if let xt = e.exitTime {
            exitText = " · exit " + MorningLog.dubaiDateTime(xt)
            if let xp = e.exitPrice { exitText += " @ " + MorningLog.f2(xp) }
        }
        let tpText: String = (e.tpIsRef ? "TP ref " : "TP ") + MorningLog.f2(e.tp)
        let dirText: String = e.side > 0 ? "BUY" : "SELL"
        let head: String = "\(MorningLog.dubaiDate(e.signalTime)) · \(MorningLog.setupName(e.setup)) · \(MorningLog.tfText(e.tf)) · \(MorningLog.modeText(e)) · \(dirText) · signal \(MorningLog.dubaiTime(e.signalTime))"
        let levels: String = "entry \(MorningLog.f2(e.entry)) · SL \(MorningLog.f2(e.sl)) · \(tpText)"
        let resText: String = MorningLog.resultText(e) + exitText + (pnlText.isEmpty ? "" : " · " + pnlText)
        let color: Color = e.result == "TP" ? .green : (e.result == "SL" ? .red : (e.result == "OPEN" ? .yellow : .gray))
        return VStack(alignment: .leading, spacing: 2) {
            Text(head).font(.caption.bold()).foregroundColor(.white)
            Text(levels).font(.caption2).foregroundColor(.gray)
            Text(resText).font(.caption2.bold()).foregroundColor(color)
        }
        .padding(.vertical, 4)
    }

    private func export() {
        let all = MorningLog.entries()
        let dir = FileManager.default.temporaryDirectory
        let csvURL = dir.appendingPathComponent(MorningLog.fileName(ext: "csv"))
        let txtURL = dir.appendingPathComponent(MorningLog.fileName(ext: "txt"))
        do {
            try MorningLog.csv(all).write(to: csvURL, atomically: true, encoding: .utf8)
            try MorningLog.summaryText(all).write(to: txtURL, atomically: true, encoding: .utf8)
            exportError = ""
            share = MorningShare(urls: [csvURL, txtURL])
        } catch {
            exportError = "Export failed: " + error.localizedDescription
        }
    }

    var body: some View {
        let list = Array(rows.reversed())      // newest first
        let shown = showAll ? list : Array(list.prefix(25))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Morning watch log 04:00–11:00").font(.headline.bold()).foregroundColor(.yellow)
                Spacer()
                Button {
                    loading = true
                    Task { await engine.refreshMorningLog(); reload(); loading = false }
                } label: { Text(loading ? "Updating…" : "Update").font(.caption.bold()) }
                    .disabled(loading)
                Button { export() } label: { Text("Export").font(.caption.bold()) }
                    .disabled(rows.isEmpty)
            }
            Text("Every signal of the three morning setups (Dubai time, marked Watch or Traded), kept 120 days on this phone. Results are per 0.01 lot; the fade's TP is a 2R reference. Export shares a CSV and a text summary.")
                .font(.caption2).foregroundColor(.gray)
            if !exportError.isEmpty { Text(exportError).font(.caption2).foregroundColor(.red) }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(WatchSetup.allCases) { w in statLine(MorningLog.setupName(w.rawValue), MorningLog.stats(rows, setup: w.rawValue)) }
                statLine("TOTAL", MorningLog.stats(rows))
            }
            if list.isEmpty {
                Text("No signal logged yet. Signals are recorded when the Analyze tab refreshes or when you tap Update (it reads the XM candles the app already has).").font(.caption2).foregroundColor(.gray)
            } else {
                ForEach(shown, id: \.id) { e in
                    row(e)
                    Divider().background(Color.gray.opacity(0.3))
                }
                if list.count > 25 {
                    Button { showAll.toggle() } label: { Text(showAll ? "Show fewer" : "Show all " + String(list.count)).font(.caption.bold()) }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .onAppear { reload() }
        .sheet(item: $share) { s in MorningShareSheet(urls: s.urls) }
    }
}
