import SwiftUI
import WebKit

// TradingView helpers and quote object for gold on Market + Chart.

enum PairMarket {
    /// TradingView advanced-chart symbol for gold.
    static func tradingViewSymbol(pairSymbol: String, brokerSymbol: String = "") -> String {
        _ = pairSymbol; _ = brokerSymbol
        return "OANDA:XAUUSD"
    }

    static func isGoldPair(_ pair: PairConfig) -> Bool {
        PairsStore.isGoldMT5Symbol(pair.symbol) || PairsStore.isGoldMT5Symbol(pair.brokerSymbol)
    }

    static func usesBrokerPrice(_ pair: PairConfig) -> Bool {
        _ = pair
        return false
    }
}

struct PairQuote: Equatable {
    var price: Double = 0
    var changePct: Double? = nil
    var changeAbs: Double? = nil
    var source: String = ""
    var isIndex: Bool = false
}

@MainActor
final class PairQuotes: ObservableObject {
    @Published var quotes: [String: PairQuote] = [:]
    private var pairs: [PairConfig] = []
    private var timer: Timer?

    func start(pairs: [PairConfig]) {
        self.pairs = pairs
        if timer == nil {
            let t = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    await self?.refresh()
                }
            }
            t.tolerance = 3
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        Task { await refresh() }
    }

    func updatePairs(_ pairs: [PairConfig]) {
        self.pairs = pairs
    }

    func quote(for symbol: String) -> PairQuote? {
        quotes[symbol]
    }

    func refresh() async {
        // Gold quotes come from the app/bridge feed, not a public pair ticker.
    }
}

struct TradingViewWidgetView: UIViewRepresentable {
    let symbol: String
    let interval: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastKey: String = ""
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = Theme.webViewBG
        webView.scrollView.isScrollEnabled = false
        load(into: webView, context: context)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let key = symbol + "|" + interval + "|" + Theme.webViewCSS
        webView.backgroundColor = Theme.webViewBG
        if context.coordinator.lastKey != key {
            load(into: webView, context: context)
        }
    }

    private func load(into webView: WKWebView, context: Context) {
        context.coordinator.lastKey = symbol + "|" + interval + "|" + Theme.webViewCSS
        let html = Self.html(symbol: symbol, interval: interval)
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.tradingview.com"))
    }

    private static func html(symbol: String, interval: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <style>html, body, #tvchart { margin:0; padding:0; width:100%; height:100%; background:\(Theme.webViewCSS); overflow:hidden; }</style>
        </head>
        <body>
        <div id="tvchart"></div>
        <script src="https://s3.tradingview.com/tv.js"></script>
        <script>
        new TradingView.widget({
          "autosize": true,
          "symbol": "\(symbol)",
          "interval": "\(interval)",
          "timezone": "Asia/Dubai",
          "theme": "dark",
          "style": "1",
          "locale": "en",
          "backgroundColor": "\(Theme.webViewCSS)",
          "gridColor": "rgba(255, 255, 255, 0.05)",
          "hide_top_toolbar": false,
          "hide_legend": false,
          "save_image": false,
          "studies": [
            "MAExp@tv-basicstudies",
            "RSI@tv-basicstudies"
          ],
          "container_id": "tvchart"
        });
        </script>
        </body>
        </html>
        """
    }
}
