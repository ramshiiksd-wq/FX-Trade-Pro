import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

// 4.16.0 WORLD NEWS (pure part: RSS parsing + labels). Headlines only, for reading: nothing here ever sends or blocks an order.
// Speeches and posts (Trump, Fed members, wars) have no fixed time, so there is no test for trading them.
struct Headline: Identifiable, Equatable {
    var id: String { link.isEmpty ? title : link }
    let title: String
    let link: String
    let time: TimeInterval
    let source: String
}

enum NewsLabel {
    enum Push: String { case up = "OFTEN UP", down = "OFTEN DOWN", unclear = "UNCLEAR" }
    static let topics: [(name: String, words: [String])] = [
        ("TRUMP", ["trump", "white house", "president's"]),
        ("FED", ["fed", "fomc", "powell", "warsh", "federal reserve", "rate hike", "rate cut", "interest rate", "interest rates"]),
        ("TARIFF", ["tariff", "tariffs", "trade war", "trade deal", "sanction", "sanctions"]),
        ("WAR", ["war", "iran", "israel", "russia", "ukraine", "hormuz", "missile", "missiles", "attack", "attacks", "strike", "strikes", "ceasefire", "peace deal", "blockade", "nuclear",
                 "gaza", "hamas", "lebanon", "hezbollah", "houthi", "houthis", "yemen", "red sea", "iraq", "syria", "saudi", "qatar", "kuwait", "bahrain", "uae", "tehran", "middle east"]),
        ("US DATA", ["cpi", "pce", "ppi", "nfp", "payrolls", "jobless", "inflation", "gdp", "retail sales", "ism", "pmi"]),
        ("DOLLAR", ["dollar", "usd", "dxy", "treasury", "yields", "yield"]),
        ("OIL", ["oil", "crude", "brent", "wti", "opec"]),
        ("GOLD", ["gold", "xau", "bullion", "precious metals", "central bank buying"])
    ]
    static let upWords = ["rate cut", "rate cuts", "dovish", "dollar falls", "dollar slips", "dollar weakens", "dollar drops", "yields fall", "yields drop", "escalation", "escalates",
                          "attack", "attacks", "missile", "missiles", "blockade", "new tariff", "new tariffs", "jobless claims rise", "safe-haven demand", "recession", "gold rises", "gold climbs", "gold jumps"]
    static let downWords = ["rate hike", "rate hikes", "fed hike", "hike bets", "hawkish", "dollar rises", "dollar strengthens", "dollar gains", "dollar climbs", "yields rise", "yields climb", "ceasefire",
                            "peace deal", "trade deal", "strong jobs", "gold falls", "gold slides", "gold drops", "gold slips"]

    /// Whole words only ("war" is not in "Warsh", "ism" not in "optimism").
    static func has(_ text: String, _ word: String) -> Bool {
        let t = " " + text.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : ($0 == "-" ? " " : ($0 == "'" || $0 == "’" ? "'" : " ")) }.joined()
            .split(separator: " ").map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : String($0) }.joined(separator: " ") + " "
        return t.contains(" " + word.replacingOccurrences(of: "-", with: " ") + " ")
    }
    static func topics(of title: String) -> [String] { topics.filter { $0.words.contains { has(title, $0) } }.map(\.name) }
    /// What such a headline often does to gold. Both kinds of words, or none = unclear.
    static func push(_ title: String) -> Push {
        let u = upWords.contains { has(title, $0) }, d = downWords.contains { has(title, $0) }
        return u == d ? .unclear : (u ? .up : .down)
    }
}

final class RSSParser: NSObject, XMLParserDelegate {
    private var out: [Headline] = [], inItem = false, text = "", title = "", link = "", date = ""
    private let source: String
    init(source: String) { self.source = source }
    static let df: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, d MMM yyyy HH:mm:ss zzz"; return f
    }()
    /// 4.17.0: Investing.com writes "2026-12-21 22:39:00" (UTC).
    static let df2: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f
    }()
    static func parse(_ data: Data, source: String) -> [Headline] {
        let d = RSSParser(source: source), p = XMLParser(data: data)
        p.delegate = d
        _ = p.parse()
        return d.out
    }
    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if e == "item" { inItem = true; title = ""; link = ""; date = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ parser: XMLParser, foundCDATA b: Data) { text += String(data: b, encoding: .utf8) ?? "" }
    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        guard inItem else { return }
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch e {
        case "title": title = v
        case "link": link = v
        case "pubDate": date = v
        case "item":
            inItem = false
            if !title.isEmpty, let t = Self.df.date(from: date) ?? Self.df2.date(from: date) { out.append(Headline(title: title, link: link, time: t.timeIntervalSince1970, source: source)) }
        default: break
        }
    }
}
