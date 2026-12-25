import SwiftUI
import CryptoKit

// 4.18.0 COPY SETTINGS TO THE PC. The phone sends its method switches and settings over your own ntfy topic, signed with your webhook secret;
// the Windows app (which runs this same code) checks the signature and takes them over. Never sent: Power, Auto Trade, passwords, tokens,
// the secret, addresses, logins, logs and trade history. The message has no "action", so the EA does nothing with it.
enum SettingsCopy {
    static let words: Set<String> = ["mt5_symbol", "mt5_symbol_demo", "mt5_symbol_real", "mt5_lot_size", "mt5_lot_demo", "mt5_lot_real", "mt5_min_lot_demo", "mt5_min_lot_real",
        "mt5_tp_mode_v2", "mt5_limit_entry", "mt5_limit_offset", "mt5_limit_expiry", "mt5_account_type", "run_with_normal", "near_tp_lock", "guard_h4_on", "max_sl_usd", "brokerSpreadOffset",
        "at_on", "at_only", "at_wide", "ap_on", "ap_source", "ap_per_tf", "ap_days", "ap_min_n", "ap_min_tp", "ap_owned", "bt_gate_period_days", "bt_schedule_min", "news_alert_on",
        "max_same_dir_total", "signal_consensus_pct", "pro_rr", "trade_alerts_enabled", "trade_hist_auto", "auto_tf_global", "analyze_hidden_strategies", "fast_layers_count"]
    static let starts = ["rule_", "scalp_", "bounce_", "sniper_", "breakout_", "small_trend_", "level_bounce_", "layers_", "fast_layers_lot", "normal_", "ai_", "gold_strategy_", "be_", "limit_", "max_pos_",
        "af_", "nw_", "sc_", "at_allow_", "ag_", "early_lock", "ap_allow_", "auto_tf_on_", "bt_gate_", "hours_", "small_sl_", "morning_lot_", "morning_tf_", "morning_trade_on_", "watch_only_on_"]
    static let never = ["secret", "token", "password", "login", "server", "url", "account_id", "power", "auto_trade", "_log", "_sent", "_status", "signed"]

    /// Method cards: <method>_on / _tf / _variant / _be, structure cards: _on / _lot, auto timeframe per method.
    static let cards: Set<String> = {
        var k = Set<String>()
        for s in NewStrategy.allCases { k.formUnion([s.onKey, s.tfKey, s.variantKey, s.beKey]) }
        for x in StructStrategy.allCases { k.formUnion([x.onKey, x.lotKey]) }
        for m in AutoTFMethod.allCases { k.insert(m.key) }
        return k
    }()
    static func allowed(_ k: String) -> Bool {
        if never.contains(where: { k.contains($0) }) { return false }
        return words.contains(k) || cards.contains(k) || starts.contains { k.hasPrefix($0) }
    }
    static func sign(_ text: String, _ secret: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: Data(secret.utf8))).map { String(format: "%02x", $0) }.joined()
    }
    static func canonical(id: String, i: Int, n: Int, ts: Int, d: String) -> String { "APPCFG|\(id)|\(i)|\(n)|\(ts)|\(d)" }

    /// Number type is kept: true / false, whole number, number with decimals, text, list of texts.
    static func pack(_ all: [String: Any]) -> [String: [String: Any]] {
        var out: [String: [String: Any]] = [:]
        for (k, v) in all where allowed(k) {
            if let s = v as? String { if s.count < 1500 { out[k] = ["s": s] } }
            else if let a = v as? [String] { out[k] = ["a": a] }
            else if let n = v as? NSNumber {
                let t = String(cString: n.objCType)
                #if !os(WASI)
                if CFGetTypeID(n) == CFBooleanGetTypeID() { out[k] = ["b": n.boolValue]; continue }
                #endif
                out[k] = t == "d" || t == "f" ? ["d": n.doubleValue] : ["i": n.intValue]
            }
        }
        return out
    }
    static func messages(_ all: [String: Any], secret: String, now: TimeInterval) -> [[String: Any]] {
        guard !secret.isEmpty, let j = try? JSONSerialization.data(withJSONObject: pack(all), options: [.sortedKeys]) else { return [] }
        let b = Array(j.base64EncodedString()), size = 2900, n = max(1, (b.count + size - 1) / size), ts = Int(now), id = UUID().uuidString
        return (0..<n).map { i in
            let d = String(b[(i * size)..<min(b.count, (i + 1) * size)])
            return ["source": "APP", "type": "APPCFG", "id": id, "i": i, "n": n, "ts": ts, "d": d, "sig": sign(canonical(id: id, i: i, n: n, ts: ts, d: d), secret)]
        }
    }

    private static var parts: [String: [Int: String]] = [:]
    /// PC side: returns the settings once every part of a newer, correctly signed copy has arrived.
    static func receive(_ text: String, secret: String, after: Int, now: TimeInterval) -> (ts: Int, values: [String: [String: Any]])? {
        guard text.contains("APPCFG"), !secret.isEmpty else { return nil }
        for line in text.split(whereSeparator: { $0.isNewline }) where line.contains("APPCFG") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let ms = o["message"] as? String,
                  let m = try? JSONSerialization.jsonObject(with: Data(ms.utf8)) as? [String: Any], (m["type"] as? String) == "APPCFG",
                  let id = m["id"] as? String, let i = (m["i"] as? NSNumber)?.intValue, let n = (m["n"] as? NSNumber)?.intValue, let ts = (m["ts"] as? NSNumber)?.intValue,
                  let d = m["d"] as? String, let sig = m["sig"] as? String, n > 0, n < 60, i >= 0, i < n, ts > after, abs(now - Double(ts)) < 13 * 3600,
                  sig == sign(canonical(id: id, i: i, n: n, ts: ts, d: d), secret) else { continue }
            parts[id, default: [:]][i] = d
            guard parts[id]!.count == n else { continue }
            let b = (0..<n).map { parts[id]![$0]! }.joined()
            parts = [:]
            guard let j = Data(base64Encoded: b), let v = try? JSONSerialization.jsonObject(with: j) as? [String: [String: Any]] else { continue }
            return (ts, v.filter { allowed($0.key) })
        }
        return nil
    }
}

extension RealtimeGoldEngine {
    @MainActor
    func sendSettingsToPC() async -> String {
        let secret = mt5WebhookSecret.trimmingCharacters(in: .whitespacesAndNewlines), address = normalizedWebhookURL()
        guard !secret.isEmpty, let url = URL(string: address), !address.isEmpty else { return "Set the webhook URL and secret first (above)." }
        let list = SettingsCopy.messages(UserDefaults.standard.dictionaryRepresentation(), secret: secret, now: Date().timeIntervalSince1970)
        guard !list.isEmpty else { return "Nothing to send." }
        for m in list {
            var req = URLRequest(url: url)
            applyNtfyAuth(&req)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("min", forHTTPHeaderField: "Priority")
            req.setValue("no", forHTTPHeaderField: "Firebase")
            req.httpBody = try? JSONSerialization.data(withJSONObject: m)
            guard let (_, resp) = try? await URLSession.shared.data(for: req), let code = (resp as? HTTPURLResponse)?.statusCode, (200...299).contains(code) else {
                return "Not sent: no connection. Try again."
            }
        }
        return "Sent \(Self.nowString()). The PC takes them over within a minute (Power ON there, within 12 h)."
    }
}

struct SettingsCopyCard: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var note = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("COPY SETTINGS TO THE PC").font(.caption.bold()).foregroundColor(.gray)
            Text("Sends every method switch, timeframe, lot, stop and trading-hours setting to FX Trade on Windows. Power, Auto Trade, passwords and keys are never sent.")
                .font(.caption2).foregroundColor(.gray)
            Button {
                busy = true
                Task { note = await engine.sendSettingsToPC(); busy = false }
            } label: { Text(busy ? "Sending…" : "Copy settings to PC").font(.caption.bold()) }
                .buttonStyle(.bordered).disabled(busy)
            if !note.isEmpty { Text(note).font(.caption2).foregroundColor(note.hasPrefix("Sent") ? .green : .orange) }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }
}
