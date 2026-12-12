import SwiftUI
import CryptoKit

// One trading pair the VPS engine may trade.
struct PairConfig: Codable, Identifiable, Equatable {
    var id: String { symbol }
    let symbol: String        // GOLD (gold-only store)
    var brokerSymbol: String  // exact MT5 Market Watch name on your account
    var enabled: Bool
    var mode: String          // scalping | normal | sniper | spike | liquidity | breakout
    var tf: String            // 1min | 5min | 15min | 1h | 4h
    var lot: Double
    var ai: Bool              // AI Watcher for this pair (Gemini runs on the MT5 bridge)
    var maxAiPositions: Int = 2

    enum CodingKeys: String, CodingKey {
        case symbol, brokerSymbol, enabled, mode, tf, lot, ai, maxAiPositions
    }

    init(symbol: String, brokerSymbol: String, enabled: Bool, mode: String, tf: String, lot: Double, ai: Bool, maxAiPositions: Int = 2) {
        self.symbol = symbol
        self.brokerSymbol = brokerSymbol
        self.enabled = enabled
        self.mode = mode
        self.tf = tf
        self.lot = lot
        self.ai = ai
        self.maxAiPositions = min(max(maxAiPositions, 1), 4)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try c.decode(String.self, forKey: .symbol)
        brokerSymbol = try c.decode(String.self, forKey: .brokerSymbol)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        mode = try c.decode(String.self, forKey: .mode)
        tf = try c.decode(String.self, forKey: .tf)
        lot = try c.decode(Double.self, forKey: .lot)
        ai = try c.decode(Bool.self, forKey: .ai)
        maxAiPositions = min(max((try c.decodeIfPresent(Int.self, forKey: .maxAiPositions)) ?? 2, 1), 4)
    }

    static func isGoldCard(_ p: PairConfig) -> Bool {
        p.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "GOLD"
    }
}

final class PairsStore: ObservableObject {
    static let shared = PairsStore()
    static let modes = ["scalping", "normal", "sniper", "spike", "liquidity", "breakout"]
    static let tfs = ["1min", "5min", "15min", "1h", "4h"]
    static let goldPickerSymbols = ["GOLD", "GOLDmicro", "GOLD24-7", "XAUUSD"]
    private let key = "pairs_config_v2"

    /// New-install defaults (safer timeframes from the review).
    static let factoryDefaults: [PairConfig] = [
        PairConfig(symbol: "GOLD",   brokerSymbol: "GOLD",      enabled: false, mode: "sniper", tf: "4h",    lot: 0.01, ai: false)
    ]

    /// Previous factory rows. A saved row is migrated only when it still matches one of these exactly.
    static let previousFactoryDefaults: [PairConfig] = [
        PairConfig(symbol: "GOLD",   brokerSymbol: "GOLD",      enabled: false, mode: "sniper",    tf: "5min",  lot: 0.01, ai: false)
    ]

    @Published var pairs: [PairConfig] = [] {
        didSet { save() }
    }
    @Published var status: String = "Not sent yet"

    /// Gold-only rows used by Market / Chart after the Pairs tab was removed.
    var goldPairs: [PairConfig] {
        pairs.filter { PairConfig.isGoldCard($0) || Self.isGoldMT5Symbol($0.symbol) || Self.isGoldMT5Symbol($0.brokerSymbol) }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([PairConfig].self, from: data), !saved.isEmpty {
            var loaded = saved.map { row in
                if let neu = Self.factoryDefaults.first(where: { $0.symbol == row.symbol }),
                   Self.isUneditedOldDefault(row) {
                    return neu
                }
                return row
            }
            loaded = loaded.filter { PairConfig.isGoldCard($0) || Self.isGoldMT5Symbol($0.symbol) || Self.isGoldMT5Symbol($0.brokerSymbol) }
            for neu in Self.factoryDefaults where !loaded.contains(where: { $0.symbol == neu.symbol }) {
                loaded.append(neu)
            }
            if loaded.isEmpty { loaded = Self.factoryDefaults }
            pairs = loaded
        } else {
            // Everything starts OFF (safe default).
            pairs = Self.factoryDefaults
        }
    }

    /// True only when this row still matches the previous factory default on every field.
    static func isUneditedOldDefault(_ p: PairConfig) -> Bool {
        guard let old = previousFactoryDefaults.first(where: { $0.symbol == p.symbol }) else { return false }
        return p.brokerSymbol == old.brokerSymbol
            && p.enabled == old.enabled
            && p.mode == old.mode
            && p.tf == old.tf
            && abs(p.lot - old.lot) < 0.0001
            && p.ai == old.ai
    }

    private func save() {
        if let data = try? JSONEncoder().encode(pairs) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func clampLots(using engine: RealtimeGoldEngine) {
        var next = pairs
        var changed = false
        for i in next.indices {
            if PairConfig.isGoldCard(next[i]) { continue }
            let clamped = engine.normalizeLotLive(next[i].lot, symbol: next[i].brokerSymbol)
            if abs(clamped - next[i].lot) > 0.0000001 {
                next[i].lot = clamped
                changed = true
            }
        }
        if changed { pairs = next }
    }

    /// Sends the pair list to the VPS engine on the same ntfy topic, signed with the same HMAC secret as orders.
    /// power = master power: when OFF, every pair is sent as disabled so the server trades nothing.
    @MainActor
    func push(urlString: String, secret: String, power: Bool, minConf: Int, goldTrading: Bool, goldSymbol: String = "", goldLot: Double = 0, consensusPct: Int = 65) async {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedURL), !trimmedSecret.isEmpty else {
            status = "Set the webhook URL and secret in Connect first"
            return
        }
        let ts = Int(Date().timeIntervalSince1970)
        let list: [[String: Any]] = pairs.map { row in
            let isGold = PairConfig.isGoldCard(row)
            let broker = (isGold && !goldSymbol.isEmpty) ? goldSymbol : row.brokerSymbol
            let lot = (isGold && goldLot > 0) ? goldLot : row.lot
            return ["p": row.symbol, "b": broker, "on": (row.enabled && power) ? 1 : 0,
             "mode": row.mode, "tf": row.tf, "lot": lot, "ai": (row.ai && power) ? 1 : 0,
             "aiMax": min(max(row.maxAiPositions, 1), 4)]
        }
        let canonicalPairs = pairs.map { row -> String in
            let isGold = PairConfig.isGoldCard(row)
            let broker = (isGold && !goldSymbol.isEmpty) ? goldSymbol : row.brokerSymbol
            let lot = (isGold && goldLot > 0) ? goldLot : row.lot
            return "\(row.symbol):\(broker):\((row.enabled && power) ? 1 : 0):\(row.mode):\(row.tf):" + String(format: "%.2f", lot) + ":\((row.ai && power) ? 1 : 0)"
        }.joined(separator: ",")
        let canonical = "PAIRS_CONFIG|\(power ? 1 : 0)|\(minConf)|\(canonicalPairs)|\(ts)"
        let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8),
                                                  using: SymmetricKey(data: Data(trimmedSecret.utf8)))
        let sig = mac.map { String(format: "%02x", $0) }.joined()
        // goldTrading is unsigned (HMAC canonical unchanged). False when the GOLD card's
        // Strategy auto and AI Watcher are both off — gates every gold symbol on the bridge.
        var body: [String: Any] = ["action": "PAIRS_CONFIG", "source": "APP", "power": power ? 1 : 0, "minConf": minConf,
                                   "pairs": list, "goldTrading": goldTrading, "ts": ts, "sig": sig]
        if !goldSymbol.isEmpty { body["goldSymbol"] = goldSymbol }
        if goldLot > 0 { body["goldLot"] = goldLot }
        if consensusPct >= 50 { body["consensusPct"] = min(max(consensusPct, 50), 100) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("min", forHTTPHeaderField: "Priority")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            status = (200...299).contains(code) ? "Sent to server · \(Self.clock())" : "Server send failed (HTTP \(code))"
        } catch {
            status = "Server send failed: \(error.localizedDescription)"
        }
    }

    private static func clock() -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: Date())
    }

    /// Gold Auto Trade symbols that always appear in the Connect-tab menu.
    static let goldSymbolPresets = ["GOLD", "GOLDmicro", "GOLD24-7", "XAUUSD"]

    static func isGoldMT5Symbol(_ sym: String) -> Bool {
        let u = sym.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return u.contains("GOLD") || u.contains("XAU")
    }

    /// Unique MT5 symbols for the Connect menu: the four gold presets, plus a current
    /// or saved broker suffix of those (e.g. XAUUSDm, GOLD.s) if already selected.
    func connectSymbolMenu(current: String) -> [String] {
        var seen = Set<String>()
        var gold: [String] = []

        func add(_ raw: String) {
            let sym = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sym.isEmpty, Self.isGoldMT5Symbol(sym) else { return }
            let key = sym.uppercased()
            guard seen.insert(key).inserted else { return }
            gold.append(sym)
        }

        for s in Self.goldSymbolPresets { add(s) }
        for pair in pairs { add(pair.brokerSymbol) }
        add(current)
        return gold
    }
}
