import Foundation

// MARK: - One signal per setup (app 3.2.34). PURE: no UI, no network, no orders.
// A confirmed signal is issued ONCE, on the close of its confirmation candle, with entry / SL / TP computed from that candle.
// While it is unresolved (neither SL nor TP reached by a later CLOSED candle, and not expired) no other signal of the same
// strategy + timeframe can be issued: only a TP hit, an SL hit or the expiry frees the slot. Closed candles only.

struct LockedSetup: Codable, Equatable {
    var key: String               // "strategy|tf"
    var side: Int                 // +1 LONG, -1 SHORT
    var entry: Double
    var sl: Double
    var tp: Double
    var signalOpen: TimeInterval  // OPEN time (unix s) of the confirming candle
    var barSec: Double            // length of that candle
    var expiresAt: TimeInterval   // unix s
    var reason: String
    var confidence: Int? = nil
    var held: String? = nil       // set when the backtest gate held the confirmed signal back ("Held back · backtest red ...")
    var stats: String? = nil      // the strategy's backtest line at confirmation ("30d 12 trades · 58% win · PF 1.42 · +$210")
    var status = "active"         // "active", "TP hit", "SL hit", "expired"
    var resumeOpen: TimeInterval = 0   // once ended: the first candle (open time) that may confirm a NEW signal
    var endedAt: TimeInterval? = nil   // 3.2.36: once ended: open time of the candle that hit TP / SL (expiry time for "expired")
    var blocked: Bool? = nil           // 3.2.37: confirmed while the backtest was red / stale / missing ("Blocked by backtest")

    var confirmedAt: TimeInterval { signalOpen + barSec }
    var active: Bool { status == "active" }
    /// 3.2.36: result in price distance ($ per 1.00 lot-unit, same as the Analyze card): SL hit = -|entry - SL|, TP hit = +|TP - entry|.
    var resultAmount: Double? { status == "SL hit" ? -abs(entry - sl) : (status == "TP hit" ? abs(tp - entry) : nil) }
    /// "Last: SL hit −$14.00 at 05:50" (Dubai time of the candle that hit it) / "Last: expired at 06:20". nil while active.
    var closedLine: String? {
        guard !active else { return nil }
        let t = endedAt ?? max(resumeOpen - barSec, signalOpen)
        var s = "Last: \(status)"
        if let a = resultAmount { s += " " + (a < 0 ? "−$" : "+$") + String(format: "%.2f", abs(a)) }
        return s + " at " + SetupLock.dubaiHM(t)
    }
}

struct LockSignal {
    var side: Int
    var entry: Double
    var sl: Double
    var tp: Double
    var reason: String
    var confidence: Int? = nil
}

enum SetupLock {
    /// Walks the CLOSED candles after the signal candle: SL first when one candle spans both (conservative, as before),
    /// then TP; a candle that closes after the expiry expires it (and may itself confirm the next signal).
    static func resolve(_ s0: LockedSetup, bars: [GoldCandle]) -> LockedSetup {
        var s = s0
        guard s.active else { return s }
        for b in bars {
            let open = b.time.timeIntervalSince1970
            guard open > s.signalOpen + 0.5 else { continue }
            if open + s.barSec > s.expiresAt + 0.5 { s.status = "expired"; s.resumeOpen = open; s.endedAt = s.expiresAt; return s }
            let hitSL = s.side > 0 ? b.low <= s.sl : b.high >= s.sl
            let hitTP = s.side > 0 ? b.high >= s.tp : b.low <= s.tp
            if hitSL { s.status = "SL hit"; s.resumeOpen = open + s.barSec; s.endedAt = open; return s }
            if hitTP { s.status = "TP hit"; s.resumeOpen = open + s.barSec; s.endedAt = open; return s }
        }
        return s
    }

    /// True when a signal confirmed by the candle that opened at `barOpen` must be ignored (setup still active, or that
    /// candle is not after the setup's end).
    static func blocks(_ s: LockedSetup?, bars: [GoldCandle], barOpen: TimeInterval) -> Bool {
        guard let s = s else { return false }
        let r = resolve(s, bars: bars)
        if r.active { return true }
        return barOpen + 0.5 < r.resumeOpen
    }

    static func make(key: String, sig: LockSignal, bar: GoldCandle, barSec: Double, expirySec: Double) -> LockedSetup {
        let open = bar.time.timeIntervalSince1970
        return LockedSetup(key: key, side: sig.side, entry: sig.entry, sl: sig.sl, tp: sig.tp, signalOpen: open, barSec: barSec,
                           expiresAt: open + barSec + expirySec, reason: sig.reason, confidence: sig.confidence)
    }

    static func dubaiHM(_ t: TimeInterval) -> String {
        let d = Int(t) + 4 * 3600
        let m = ((d % 86400) + 86400) % 86400 / 60
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// "Confirmed 01:35 Dubai" (the candle's CLOSE time).
    static func confirmedText(_ s: LockedSetup) -> String { "Confirmed \(dubaiHM(s.confirmedAt)) Dubai" }
}

/// Persisted confirmation memory (UserDefaults JSON), one per strategy + timeframe, so a restart can not re-issue a signal.
final class SetupLockStore {
    static let shared = SetupLockStore()
    private let lock = NSLock()
    private var map: [String: ConfirmMemory] = [:]
    private let defaults: UserDefaults
    private let storeKey: String

    init(defaults: UserDefaults = .standard, key: String = "analyze_confirm_mem_v2") {
        self.defaults = defaults
        self.storeKey = key
        if let d = defaults.data(forKey: key), let m = try? JSONDecoder().decode([String: ConfirmMemory].self, from: d) { map = m }
    }
    func get(_ key: String) -> ConfirmMemory { lock.lock(); defer { lock.unlock() }; return map[key] ?? ConfirmMemory() }
    func set(_ key: String, _ v: ConfirmMemory) { lock.lock(); map[key] = v; lock.unlock() }
    /// Writes to disk (call once after a batch); drops finished setups older than 3 days.
    func save(now: TimeInterval = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        map = map.filter { $0.value.pending != nil || ($0.value.setup.map { $0.active || now - $0.resumeOpen < 3 * 86400 } ?? false) }
        if let d = try? JSONEncoder().encode(map) { defaults.set(d, forKey: storeKey) }
    }
    func removeAll() { lock.lock(); map.removeAll(); lock.unlock() }
}
