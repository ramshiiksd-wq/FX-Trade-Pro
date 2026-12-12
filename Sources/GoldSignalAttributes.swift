import ActivityKit
import Foundation

/// Shared by the app and the widget target so ActivityKit encodes one matching type.
struct GoldSignalAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var spotPrice: String
        var paxgPrice: String
        var signal: String
        var summary: String
        var updatedAt: String
        /// Selected pair (Attributes.pairName is fixed at request time and cannot change).
        var symbol: String

        init(spotPrice: String, paxgPrice: String, signal: String, summary: String, updatedAt: String, symbol: String = "GOLD") {
            self.spotPrice = spotPrice
            self.paxgPrice = paxgPrice
            self.signal = signal
            self.summary = summary
            self.updatedAt = updatedAt
            self.symbol = symbol
        }

        enum CodingKeys: String, CodingKey {
            case spotPrice, paxgPrice, signal, summary, updatedAt, symbol
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            spotPrice = try c.decode(String.self, forKey: .spotPrice)
            paxgPrice = try c.decodeIfPresent(String.self, forKey: .paxgPrice) ?? ""
            signal = try c.decode(String.self, forKey: .signal)
            summary = try c.decode(String.self, forKey: .summary)
            updatedAt = try c.decode(String.self, forKey: .updatedAt)
            symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "GOLD"
        }
    }

    var pairName: String
}

enum AppGroup {
    static let id = "group.com.rtech.xaugoldpro2"
    static let focusPairKey = "market_focus_pair"
    static let quotesKey = "island_quote_prices"

    static var defaults: UserDefaults {
        UserDefaults(suiteName: id) ?? .standard
    }

    static var focusPair: String {
        let suite = defaults.string(forKey: focusPairKey) ?? ""
        let std = UserDefaults.standard.string(forKey: focusPairKey) ?? ""
        let raw = !suite.isEmpty ? suite : std
        return raw.isEmpty ? "GOLD" : raw
    }

    static func setFocusPair(_ symbol: String) {
        defaults.set(symbol, forKey: focusPairKey)
        UserDefaults.standard.set(symbol, forKey: focusPairKey)
    }

    static func prices() -> [String: Double] {
        defaults.dictionary(forKey: quotesKey) as? [String: Double] ?? [:]
    }

    static func price(for symbol: String) -> Double {
        prices()[symbol] ?? 0
    }

    static func setPrice(_ price: Double, for symbol: String) {
        guard price > 0, price.isFinite else { return }
        var map = prices()
        map[symbol] = price
        defaults.set(map, forKey: quotesKey)
    }

    static func isGoldSymbol(_ symbol: String) -> Bool {
        let u = symbol.uppercased()
        return u.contains("GOLD") || u.contains("XAU")
    }
}
