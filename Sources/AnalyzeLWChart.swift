import SwiftUI
import WebKit

// MARK: - Analyze chart (3.2.33): TradingView Lightweight Charts™ (Apache-2.0, bundled in ChartWeb/, no CDN) in a WKWebView.
// Swift -> JS through evaluateJavaScript with JSON: the full candle set only when the timeframe or the closed candles change,
// the forming bar with series.update (live price), boxes / focus / edit separately. JS -> Swift: tap-to-focus and SL/TP drags.
// View only: this view never sends anything to the network.

struct AnalyzeLWBox: Encodable, Equatable {
    let id: String
    let title: String
    let side: Int
    let entry: Double
    let sl: Double
    let tp: Double
    let start: Int          // unix seconds (UTC) of the signal candle
    let ghost: Bool
    let color: String
    var label: String = ""      // 3.2.34: "SELL · Confirmed 01:35 Dubai · TP hit"; 3.2.40: "#2 Small Trend · SELL · ..."
    var dashed: Bool = false    // 3.2.40: watch-only / not trading: dashed lines
    // 4.20.0: the lock. `lock` = where the SL stands now (moved), `nextAt` / `nextTo` = at this price it moves there
    var lock: Double? = nil
    var nextAt: Double? = nil
    var nextTo: Double? = nil
    mutating func addLock(keep: Double) {
        let way = tp - entry
        if keep > 0 { lock = entry + keep * way }
        if let n = SetupLock.next(keep: keep) { nextAt = entry + n.at * way; nextTo = entry + n.to * way }
    }
}

private struct AnalyzeLWBar: Encodable {
    let t: Int
    let o: Double
    let h: Double
    let l: Double
    let c: Double
    let v: Double
}

private struct AnalyzeLWPayload: Encodable {
    let bars: [AnalyzeLWBar]
    let tz: Int
    let tfSec: Int
    let prevClose: Double
    let title: String
    let visible: Int
    let emptyText: String
    let reset: Bool
    let gapTimes: [Int]     // 3.2.36: open times (unix s) of candles missing inside the series: drawn as empty slots, never bridged
}

private struct AnalyzeLWMeta: Encodable {
    let prevClose: Double
    let title: String
}

private struct AnalyzeLWBoxesPayload: Encodable {
    let boxes: [AnalyzeLWBox]
    let focusId: String?
}

struct AnalyzeLWChartView: UIViewRepresentable {
    let tf: Int
    let bars: [GoldCandle]          // closed candles, oldest first
    let livePrice: Double
    let boxes: [AnalyzeLWBox]
    let focusId: String?
    let editing: Bool
    let editSL: Double?
    let editTP: Double?
    let visibleBars: Int
    let emptyText: String
    let prevClose: Double           // previous day's close (17:00 New York) for the header change / %
    let title: String               // header name, HTML-escaped by the caller
    var onFocus: (String) -> Void
    var onEdit: (Double, Double) -> Void
    var onFullScreen: () -> Void = {}       // 3.2.35: double tap on the chart

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.add(WeakScriptHandler(context.coordinator), name: "ac")
        cfg.userContentController = ucc
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.075, green: 0.09, blue: 0.133, alpha: 1)
        web.scrollView.backgroundColor = web.backgroundColor
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = context.coordinator
        context.coordinator.web = web
        if let url = Bundle.main.url(forResource: "analyze-chart", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        c.push()
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ac")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var web: WKWebView?
        var parent: AnalyzeLWChartView?
        private var ready = false
        private var barsSig = ""
        private var boxesSig = ""
        private var editSig = ""
        private var editingSent: Bool? = nil
        private var visibleSent = 0
        private var tfSent = 0
        private var lastLiveSig = ""
        private var metaSig = ""
        // forming bar built from the live price (closed candles come from the feed)
        private var formStart = 0
        private var formO = 0.0, formH = 0.0, formL = 0.0

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let d = message.body as? [String: Any], let type = d["type"] as? String else { return }
            switch type {
            case "ready":
                ready = true
                barsSig = ""; boxesSig = ""; editSig = ""; editingSent = nil; visibleSent = 0; tfSent = 0; lastLiveSig = ""; metaSig = ""
                push()
            case "fullscreen":
                parent?.onFullScreen()
            case "focus":
                if let id = d["id"] as? String { parent?.onFocus(id) }
            case "edit":
                if let sl = (d["sl"] as? NSNumber)?.doubleValue, let tp = (d["tp"] as? NSNumber)?.doubleValue {
                    editSig = String(format: "%.2f|%.2f", sl, tp)      // already drawn in JS
                    parent?.onEdit(sl, tp)
                }
            default: break
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            // the TradingView attribution link opens in Safari; nothing else may navigate the chart page
            if let u = navigationAction.request.url, u.scheme?.hasPrefix("http") == true {
                if navigationAction.navigationType == .linkActivated || navigationAction.targetFrame == nil {
                    await UIApplication.shared.open(u)
                }
                return .cancel
            }
            return .allow
        }

        private func js(_ s: String) { web?.evaluateJavaScript(s, completionHandler: nil) }
        private func json<T: Encodable>(_ v: T) -> String {
            guard let d = try? JSONEncoder().encode(v), let s = String(data: d, encoding: .utf8) else { return "null" }
            return s
        }

        func push() {
            guard ready, let p = parent else { return }
            let tzSec = TimeZone(identifier: "Asia/Dubai")?.secondsFromGMT() ?? 14400
            let sec = p.tf * 60
            // 1) full candle set only when the timeframe or the closed candles changed
            let last = p.bars.last
            // 3.2.36: holes (missing candles while the market was open): empty slots, so no candle is ever drawn across them
            // 4.9.0 (smooth scrolling): the holes scan runs only when the candles changed, not on every screen refresh
            let sig = "\(p.tf)|\(p.bars.count)|\(Int(p.bars.first?.time.timeIntervalSince1970 ?? 0))|\(Int(last?.time.timeIntervalSince1970 ?? 0))|\(last?.close ?? 0)"
            if sig != barsSig {
                barsSig = sig
                let holeTimes = Array(BarGaps.holes(p.bars, tf: p.tf).flatMap { $0.missing }.suffix(400)).map { Int($0) }
                let rows = p.bars.map { AnalyzeLWBar(t: Int($0.time.timeIntervalSince1970), o: $0.open, h: $0.high, l: $0.low, c: $0.close, v: $0.volume) }
                js("AC.setAll(\(json(AnalyzeLWPayload(bars: rows, tz: tzSec, tfSec: sec, prevClose: p.prevClose, title: p.title, visible: max(p.visibleBars, 40), emptyText: p.emptyText, reset: p.tf != tfSent, gapTimes: holeTimes))))")
                tfSent = p.tf
                metaSig = "\(p.prevClose)|\(p.title)"
                visibleSent = p.visibleBars
                formStart = 0
                lastLiveSig = ""
            } else if p.visibleBars != visibleSent {
                visibleSent = p.visibleBars
                js("AC.setVisible(\(max(p.visibleBars, 40)))")
            }
            let ms = "\(p.prevClose)|\(p.title)"
            if ms != metaSig {
                metaSig = ms
                js("AC.setMeta(\(json(AnalyzeLWMeta(prevClose: p.prevClose, title: p.title))))")
            }
            // 2) forming bar from the live price: series.update only
            if let lc = last, p.livePrice > 0, sec > 0 {
                let lastT = Int(lc.time.timeIntervalSince1970)
                let now = Int(Date().timeIntervalSince1970)
                let k = max(1, (now - lastT) / sec)            // keeps the broker's bar alignment (4H included)
                let start = lastT + k * sec
                let price = p.livePrice
                if start != formStart {
                    formStart = start
                    // 3.2.36: more than one candle after the last closed one = bars are missing: the forming candle starts at the live
                    // price, it never stretches from the stale close to the live price (that drew the giant candle)
                    formO = k > 1 ? price : lc.close
                    formH = max(formO, price)
                    formL = min(formO, price)
                } else {
                    formH = max(formH, price)
                    formL = min(formL, price)
                }
                let liveSig = "\(start)|\(price)"
                if liveSig != lastLiveSig {
                    lastLiveSig = liveSig
                    js(String(format: "AC.updateLast({t:%ld,o:%.2f,h:%.2f,l:%.2f,c:%.2f,v:0})", start, formO, formH, formL, price))
                }
            }
            // 3) boxes + focus
            let bp = AnalyzeLWBoxesPayload(boxes: p.boxes, focusId: p.focusId)
            let bjs = json(bp)
            if bjs != boxesSig {
                boxesSig = bjs
                js("AC.setBoxes(\(json(p.boxes)), \(p.focusId.map { json($0) } ?? "null"))")
                editSig = ""
            }
            // 4) edit mode + edited levels
            if editingSent != p.editing {
                editingSent = p.editing
                js("AC.setEditing(\(p.editing ? "true" : "false"))")
            }
            let es = (p.editSL != nil || p.editTP != nil) ? String(format: "%.2f|%.2f", p.editSL ?? 0, p.editTP ?? 0) : "none"
            if es != editSig {
                editSig = es
                if let f = p.boxes.first(where: { $0.id == p.focusId }), es != "none" {
                    js(String(format: "AC.setEdit({sl:%.2f,tp:%.2f})", p.editSL ?? f.sl, p.editTP ?? f.tp))
                } else {
                    js("AC.setEdit(null)")
                }
            }
        }
    }
}

/// Avoids the WKUserContentController -> handler retain cycle.
@MainActor
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(ucc, didReceive: message)
    }
}
