import Foundation

// MARK: - MORNING SETUPS: the trade switch, the order decision and the time exit (app 3.2.40, bridge v3.46). PURE: no UI, no network.
// Each morning setup (WatchOnly.swift) has an "Allow trades" switch, default OFF. While it is OFF the order path refuses its tag (J K Q)
// FIRST, before Power / Auto Trade / gate / cap. When it is ON the order goes through the normal path: Master Power, Auto Trade (never
// toggled in code), the backtest gate of the card (if its switch is ON), the position limit, the same-direction cap and the per-card lot.
// There is no real TP: the EA needs one, so a far backstop (10 x the stop distance) is sent; the real exit is the time exit, which the app
// sends as the existing signed CLOSE_TAG (retried once a minute until every account accepted it, for at most 1 hour).

enum MorningTrade {
    static let tags = ["J", "K", "Q"]
    static func setup(forTag tag: String) -> WatchSetup? { WatchSetup.allCases.first { $0.tag == tag } }
    static func isMorningTag(_ tag: String) -> Bool { setup(forTag: tag) != nil }

    /// "Allow trades": default OFF (a missing key is OFF).
    static func allowTrades(_ w: WatchSetup, _ d: UserDefaults = .standard) -> Bool { d.bool(forKey: w.tradeKey) }

    /// The hard block. Non-nil = the order must not be sent. Called FIRST in the order path. Tags J K Q are refused while the card's
    /// "Allow trades" switch is OFF (Auto Trade, the gate, the cap and test orders make no difference); any tag starting with "W" (the
    /// 3.2.40 draft watch tags) stays refused for good.
    static func orderBlock(tag: String, _ d: UserDefaults = .standard) -> String? {
        if tag.hasPrefix("W") { return "\(tag) is WATCH ONLY: it never trades" }
        guard let w = setup(forTag: tag) else { return nil }
        return allowTrades(w, d) ? nil : "\(tag) (\(w.name)) is WATCH ONLY: its 'Allow trades' switch is OFF"
    }

    // MARK: lot (0 = the Connect lot of each account)
    static func lotRaw(_ w: WatchSetup, _ d: UserDefaults = .standard) -> Double { max(0, d.double(forKey: w.lotKey)) }
    static func lot(_ w: WatchSetup, connectLot: Double, _ d: UserDefaults = .standard) -> Double {
        let raw = lotRaw(w, d)
        let v = raw > 0 ? raw : connectLot
        return min(max((v * 100).rounded() / 100, 0.01), 5.0)
    }

    // MARK: timeframe (5 / 15 / 30 / 60), default = the researched one
    static func tf(_ w: WatchSetup, _ d: UserDefaults = .standard) -> Int {
        let v = d.integer(forKey: w.tfKey)
        return WatchConfig.timeframes.contains(v) ? v : w.defaultTF
    }

    /// The order TP the EA needs: a far backstop, 10 x the stop distance (the setups have no TP; the real exit is the time exit).
    static func orderTP(side: Int, entry: Double, sl: Double) -> Double {
        WatchOnly.r2(entry + Double(side) * WatchConfig.backstopR * abs(entry - sl))
    }
    static func signalKey(_ w: WatchSetup, tf: Int, signalOpen: TimeInterval, side: Int) -> String {
        w.rawValue + "|" + String(tf) + "|" + String(Int(signalOpen)) + "|" + String(side)
    }

    // MARK: the order decision (same checks, same order as the other methods' execute step)
    struct Inputs {
        var allowTrades = false
        var watchOn = true
        var masterPower = true
        var autoTrade = true
        var mt5Connected = true
        var alreadySent = false
        var positionLimit: String? = nil      // nil = free (riskAllowsNewTrade)
        var gateBlock: String? = nil          // nil = gate OFF or green (backtestGateBlock)
        var conflict: String? = nil           // opposite signal of another method on the same timeframe
        var sameDirOpen = 0                   // open gold positions in this direction (all tags)
        var sameDirCap = 3                    // the combined cap (Settings, 1-10; the EA enforces it too)
    }
    enum Decision: Equatable { case send, blocked(String) }
    static func decide(_ i: Inputs) -> Decision {
        guard i.allowTrades else { return .blocked("WATCH ONLY (Allow trades is OFF)") }
        guard i.watchOn else { return .blocked("switched OFF in the Pro tab") }
        guard i.masterPower else { return .blocked("SIGNAL ONLY (Power OFF)") }
        guard i.autoTrade else { return .blocked("SIGNAL ONLY (Auto Trade OFF)") }
        guard i.mt5Connected else { return .blocked("SIGNAL ONLY (MT5 not connected)") }
        guard !i.alreadySent else { return .blocked("already sent") }
        if let p = i.positionLimit { return .blocked("SIGNAL ONLY (" + p + ")") }
        if let g = i.gateBlock { return .blocked("SIGNAL ONLY (" + g + ")") }
        if let c = i.conflict { return .blocked("SIGNAL ONLY (" + c + ")") }
        if i.sameDirOpen >= i.sameDirCap { return .blocked("SIGNAL ONLY (" + String(i.sameDirOpen) + " open gold positions in this direction, max " + String(i.sameDirCap) + " for all strategies)") }
        return .send
    }

    // MARK: the time exit
    /// The position the app opened for a signal: kept until its time exit was accepted (survives restarts).
    struct Position: Codable, Equatable {
        var key: String
        var tag: String
        var side: Int
        var exitTime: TimeInterval
        var accounts: [String]
        var closed = false
    }
    struct CloseTry: Codable, Equatable { var first: TimeInterval; var last: TimeInterval }
    /// True when the CLOSE_TAG must be sent now: the exit time has come and the last try is at least a minute old.
    static func closeDue(now: TimeInterval, position p: Position, attempt: CloseTry?) -> Bool {
        guard !p.closed, now >= p.exitTime else { return false }
        guard let a = attempt else { return true }
        return now - a.last >= 60
    }
    /// After a try: done when every account accepted (nothing more to send), gave up after 1 hour, else retried in a minute.
    static func closeResult(now: TimeInterval, attempt: CloseTry?, accepted: Int, total: Int) -> (attempt: CloseTry?, done: Bool, gaveUp: Bool) {
        let first = attempt?.first ?? now
        let done = total > 0 && accepted == total
        let giveUp = !done && now - first >= 3600
        return ((done || giveUp) ? nil : CloseTry(first: first, last: now), done, giveUp)
    }
}
