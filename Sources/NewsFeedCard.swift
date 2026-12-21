import SwiftUI

/// 4.16.0: loads the headlines (FXStreet news + Federal Reserve press releases, public RSS) every 2 minutes while a card is on screen.
@MainActor
final class NewsFeedStore: ObservableObject {
    static let shared = NewsFeedStore()
    @Published var items: [Headline] = []
    @Published var updated: TimeInterval = 0
    @Published var error = ""
    private var loading = false
    private let feeds: [(String, String)] = [("FXStreet", "https://www.fxstreet.com/rss/news"),
                                             ("Investing.com", "https://www.investing.com/rss/news_11.rss"),      // 4.17.0: FXStreet can refuse apps
                                             ("BBC Business", "https://feeds.bbci.co.uk/news/business/rss.xml"),
                                             ("Federal Reserve", "https://www.federalreserve.gov/feeds/press_monetary.xml")]

    func refresh(force: Bool = false) async {
        let now = Date().timeIntervalSince1970
        guard !loading, force || now - updated > 115 else { return }
        loading = true
        defer { loading = false }
        var all: [Headline] = [], bad: [String] = []
        for (name, address) in feeds {
            guard let url = URL(string: address) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 {
                let got = RSSParser.parse(data, source: name)      // a "are you human" page is not a feed
                if got.isEmpty { bad.append(name) } else { all += got }
            } else { bad.append(name) }
        }
        error = bad.isEmpty ? "" : "Not loaded: " + bad.joined(separator: ", ")
        updated = now
        guard !all.isEmpty else { return }
        var seen = Set<String>()
        items = all.filter { now - $0.time < 3 * 86400 && !NewsLabel.topics(of: $0.title).isEmpty && seen.insert($0.title).inserted }.sorted { $0.time > $1.time }
    }
}

struct NewsFeedCard: View {
    @ObservedObject private var store = NewsFeedStore.shared
    var limit = 15
    @State private var topic = "ALL"

    private var rows: [Headline] { Array(store.items.filter { topic == "ALL" || NewsLabel.topics(of: $0.title).contains(topic) }.prefix(limit)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("WORLD NEWS THAT MOVES GOLD").font(.caption.bold()).foregroundColor(.white)
                Spacer()
                Text(store.updated > 0 ? FastFmt.dubai(store.updated, "HH:mm") : "loading").font(.caption2).foregroundColor(Theme.muted)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(["ALL"] + NewsLabel.topics.map(\.name), id: \.self) { t in
                        Button { topic = t } label: {
                            Text(t).font(.caption2.bold()).padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(topic == t ? Color.yellow.opacity(0.35) : Color.white.opacity(0.08)))
                        }.buttonStyle(.plain).foregroundColor(.white)
                    }
                }
            }
            if rows.isEmpty { Text(store.updated > 0 ? "No headline on this topic." : "Loading headlines…").font(.caption2).foregroundColor(Theme.muted) }
            ForEach(rows) { h in
                let p = NewsLabel.push(h.title)
                VStack(alignment: .leading, spacing: 2) {
                    if let u = URL(string: h.link) { Link(h.title, destination: u).font(.caption).foregroundColor(.white).multilineTextAlignment(.leading) }
                    else { Text(h.title).font(.caption).foregroundColor(.white) }
                    HStack(spacing: 6) {
                        Text(FastFmt.dubai(h.time, "dd MMM HH:mm") + " · " + h.source + " · " + NewsLabel.topics(of: h.title).joined(separator: " ")).font(.caption2).foregroundColor(Theme.muted)
                        Spacer(minLength: 4)
                        Text(p.rawValue).font(.caption2.bold()).foregroundColor(p == .up ? .green : (p == .down ? .red : .gray))
                    }
                }
            }
            if !store.error.isEmpty { Text(store.error).font(.caption2).foregroundColor(.orange) }
            Text("The label is a simple word check on the headline, not a forecast. Headlines arrive minutes after the market has moved, so they never open or stop a trade.")
                .font(.caption2).foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()
        .task {
            while !Task.isCancelled {
                await store.refresh()
                try? await Task.sleep(nanoseconds: 120_000_000_000)
            }
        }
    }
}
