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

    // 4.16.0 LIMIT entries (FVG 50%): the setup only counts once price came back to the entry. Before, a TP was counted even when the
    // order was never filled (21 Dec: FVG 50% showed 20 TP / 4 SL).
    var limit: Bool? = nil
    var cancelPx: Double? = nil        // not filled and price ran this far away = cancelled
    var fillBy: TimeInterval? = nil    // not filled by then = cancelled
    var filledAt: TimeInterval? = nil  // open time of the candle that filled it
    var wide: Bool? = nil              // 4.17.0: made with Wide SL / TP (2x the method's stop, TP 3x that stop)

    var locked: Double? = nil          // 4.20.0: the SL now stands at entry + this share of the way to TP (near-TP / Early lock)

    var waitingFill: Bool { limit == true && filledAt == nil && active }
    var confirmedAt: TimeInterval { signalOpen + barSec }
    var active: Bool { status == "active" }
    /// 3.2.36: result in price distance ($ per 1.00 lot-unit, same as the Analyze card): SL hit = -|entry - SL|, TP hit = +|TP - entry|.
    var resultAmount: Double? { status == "SL hit" ? -abs(entry - sl) : (status == "TP hit" ? abs(tp - entry) : (status == "profit lock" ? (locked ?? SetupLock.lockAt) * abs(tp - entry) : nil)) }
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
    /// 4.16.0 near-TP lock (Analyze results; the EA does the same on real trades): once price made 90% of the way to TP, the stop is at
    /// +50% of the target, so a near miss that turns around ends in profit. The app sets it from its switch; tests and the backtest: OFF.
    static var nearTPLock = false
    static let nearAt = 0.9, lockAt = 0.5
    /// 4.20.0 Early lock (EarlyLock.swift sets it): from `earlyAt` of the way the SL is at half of that, "rising" = +10% for every further 10%.
    /// Only candles that opened inside [earlySince, earlyUntil) count, so switching it never changes the past.
    static var earlyOn = false, earlyAt = 0.5, earlyRise = false
    static var earlySince = Double.infinity, earlyUntil = 0.0
    /// Where the SL stands (share of the way to TP) after price made `frac` of the way in the candle that opened at `t`. 0 = not moved.
    static func keep(_ frac: Double, _ t: TimeInterval) -> Double {
        var k = 0.0
        if t >= earlySince, t < earlyUntil, earlyAt < 1, frac + 1e-9 >= earlyAt {
            k = earlyAt / 2 + (earlyRise ? ((frac - earlyAt) / 0.1 + 1e-6).rounded(.down) * 0.1 : 0)
        }
        if nearTPLock, frac + 1e-9 >= nearAt { k = max(k, lockAt) }
        return k
    }
    /// The next step of the lock: at this share of the way the SL moves there. nil = nothing more to come.
    static func next(keep k: Double) -> (at: Double, to: Double)? {
        var c: [(at: Double, to: Double)] = []
        if earlyOn, earlyAt < 1 {
            if k + 1e-9 < earlyAt / 2 { c.append((earlyAt, earlyAt / 2)) }
            else if earlyRise { let n = ((k - earlyAt / 2) / 0.1 + 1e-6).rounded(.down) + 1; if earlyAt + n * 0.1 < 0.999 { c.append((earlyAt + n * 0.1, earlyAt / 2 + n * 0.1)) } }
        }
        if nearTPLock, k + 1e-9 < lockAt { c.append((nearAt, lockAt)) }
        return c.min { $0.at < $1.at }
    }

    static func resolve(_ s0: LockedSetup, bars: [GoldCandle]) -> LockedSetup {
        var s = s0
        var kept = 0.0                         // lock reached on an EARLIER candle (inside one candle the order of prices is unknown)
        s.locked = nil
        let way = abs(s0.tp - s0.entry)
        guard s0.active else { return s0 }
        for b in bars {
            let open = b.time.timeIntervalSince1970
            guard open > s.signalOpen + 0.5 else { continue }
            if s.limit == true && s.filledAt == nil {
                if let by = s.fillBy, open >= by - 0.5 { s.status = "not filled"; s.resumeOpen = open; s.endedAt = by; return s }
                let touched = s.side > 0 ? b.low <= s.entry : b.high >= s.entry
                if !touched {
                    if let c = s.cancelPx, s.side > 0 ? b.high >= c : b.low <= c {
                        s.status = "not filled"; s.resumeOpen = open + s.barSec; s.endedAt = open; return s
                    }
                    continue
                }
                s.filledAt = open
                // the fill candle: its SL side counts (price had to pass the entry first), its TP side may have come BEFORE the fill
                if s.side > 0 ? b.low <= s.sl : b.high >= s.sl { s.status = "SL hit"; s.resumeOpen = open + s.barSec; s.endedAt = open; return s }
                continue
            }
            if open + s.barSec > s.expiresAt + 0.5 { s.status = "expired"; s.resumeOpen = open; s.endedAt = s.expiresAt; return s }
            let hitSL = s.side > 0 ? b.low <= s.sl : b.high >= s.sl
            let hitTP = s.side > 0 ? b.high >= s.tp : b.low <= s.tp
            if hitSL && kept == 0 { s.status = "SL hit"; s.resumeOpen = open + s.barSec; s.endedAt = open; return s }
            if kept > 0, s.side > 0 ? b.low <= s.entry + kept * way : b.high >= s.entry - kept * way {
                s.status = "profit lock"; s.resumeOpen = open + s.barSec; s.endedAt = open; return s
            }
            if hitTP { s.status = "TP hit"; s.resumeOpen = open + s.barSec; s.endedAt = open; return s }
            if way > 0 { let k = keep((s.side > 0 ? b.high - s.entry : s.entry - b.low) / way, open); if k > kept { kept = k; s.locked = k } }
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
