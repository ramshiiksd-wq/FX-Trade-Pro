import Foundation

/// Live spread and volume rules reported by the MT5 bridge for one symbol on one account.
struct BrokerSymbolSpec: Equatable {
    var symbol: String
    var accountType: String
    var spread: Double
    var lotMin: Double
    var lotStep: Double
    var lotMax: Double
    var bid: Double
    var ask: Double
    var contractSize: Double
    var tickValue: Double
    var tickSize: Double
    var updatedAt: TimeInterval
}

enum BrokerAccountSpecs {
    static func key(_ account: String, _ symbol: String) -> String {
        "\(account.uppercased())|\(symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())"
    }

    /// Lot / contract rules only. Bid, ask, spread and updatedAt change on every tick and must not retrigger config pushes.
    static func volumeRulesMatch(_ a: BrokerSymbolSpec, _ b: BrokerSymbolSpec) -> Bool {
        a.lotMin == b.lotMin && a.lotStep == b.lotStep && a.lotMax == b.lotMax
            && a.contractSize == b.contractSize && a.tickValue == b.tickValue && a.tickSize == b.tickSize
    }

    /// Fallback spread when the bridge has not reported one yet.
    static func defaultSpread(for symbol: String) -> Double {
        let u = symbol.uppercased()
        return 0.55
    }

    static func parseNumber(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let d = raw as? Double { return d }
        if let s = raw as? String, let d = Double(s) { return d }
        return nil
    }

    static func parseOne(_ d: [String: Any], defaultSymbol: String? = nil, defaultAccount: String = "") -> BrokerSymbolSpec? {
        let sym = ((d["symbol"] as? String) ?? defaultSymbol ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sym.isEmpty else { return nil }
        var acct = ((d["accountType"] as? String) ?? defaultAccount).uppercased()
        if acct != "DEMO" && acct != "REAL" { acct = defaultAccount.uppercased() }
        if acct != "DEMO" && acct != "REAL" { acct = "" }
        let spread = parseNumber(d["spread"]) ?? 0
        let lotMin = parseNumber(d["lotMin"]) ?? 0
        let lotStep = parseNumber(d["lotStep"]) ?? 0
        let lotMax = parseNumber(d["lotMax"]) ?? 0
        let bid = parseNumber(d["bid"]) ?? 0
        let ask = parseNumber(d["ask"]) ?? 0
        let contractSize = parseNumber(d["contractSize"]) ?? 0
        let tickValue = parseNumber(d["tickValue"]) ?? 0
        let tickSize = parseNumber(d["tickSize"]) ?? 0
        if spread <= 0 && lotMin <= 0 && lotStep <= 0 && bid <= 0 && contractSize <= 0 { return nil }
        return BrokerSymbolSpec(symbol: sym, accountType: acct, spread: spread,
                                lotMin: lotMin, lotStep: lotStep, lotMax: lotMax,
                                bid: bid, ask: ask,
                                contractSize: contractSize, tickValue: tickValue, tickSize: tickSize,
                                updatedAt: Date().timeIntervalSince1970)
    }

    /// Walks an ntfy poll body (one JSON object per line) and pulls specs from unsigned MT5 messages.
    static func ingest(fromNtfy text: String) -> [BrokerSymbolSpec] {
        var out: [BrokerSymbolSpec] = []
        for line in text.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let inner: [String: Any]
            if let msg = obj["message"] as? String,
               let m = try? JSONSerialization.jsonObject(with: Data(msg.utf8)) as? [String: Any] {
                inner = m
            } else if (obj["source"] as? String) == "MT5" {
                inner = obj
            } else {
                continue
            }
            guard (inner["source"] as? String) == "MT5" else { continue }
            let acct = (inner["accountType"] as? String) ?? ""
            if let specs = inner["specs"] as? [[String: Any]] {
                for row in specs {
                    if let s = parseOne(row, defaultAccount: acct) { out.append(s) }
                }
            }
            if let s = parseOne(inner, defaultSymbol: inner["symbol"] as? String, defaultAccount: acct) {
                out.append(s)
            }
        }
        return out
    }
}
