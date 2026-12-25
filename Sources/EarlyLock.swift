import SwiftUI

// 4.20.0 (bridge v3.63) EARLY LOCK, one switch for every tab: once price made N% of the way to TP (25-100%, the user's setting) the EA moves the SL to
// half of that (50% -> SL at +25% of the target). "Rising" = for every further 10% of the way the SL goes up another 10%. The near-TP lock (90% -> +50%)
// stays its own switch. The EA does it on the real trades; the rules in SetupLock count it in the Analyze and Against results and draw it on the charts.
enum EarlyLock {
    static let d = UserDefaults.standard
    static var on: Bool { d.bool(forKey: "early_lock") }
    static var percent: Int { let v = d.integer(forKey: "early_lock_pct"); return v == 0 ? 50 : min(max(v, 25), 100) }
    static var rising: Bool { d.object(forKey: "early_lock_rise") == nil ? true : d.bool(forKey: "early_lock_rise") }
    /// A change counts from now on: candles before it are never judged with the new setting.
    static func set(on v: Bool? = nil, percent p: Int? = nil, rising r: Bool? = nil) {
        let now = Date().timeIntervalSince1970, was = on
        if let p = p { d.set(min(max(p, 25), 100), forKey: "early_lock_pct") }
        if let r = r { d.set(r, forKey: "early_lock_rise") }
        if let v = v { d.set(v, forKey: "early_lock") }
        if on { d.set(now, forKey: "early_lock_since") } else if was { d.set(now, forKey: "early_lock_until") }
        sync()
    }
    /// Gives the pure rules the current settings.
    static func sync() {
        let since = d.double(forKey: "early_lock_since")
        SetupLock.earlyOn = on; SetupLock.earlyAt = Double(percent) / 100; SetupLock.earlyRise = rising
        SetupLock.earlySince = since > 0 || on ? since : .infinity
        SetupLock.earlyUntil = on ? .infinity : d.double(forKey: "early_lock_until")
    }
    /// "Early lock: at 3615.00 the SL moves to 3607.50 (+$7.50)" / "SL is locked at 3607.50 (+$7.50) ...". nil = no lock is ON.
    static func line(side: Int, entry: Double, tp: Double, keep: Double) -> String? {
        let way = abs(tp - entry), s = Double(side)
        guard way > 0 else { return nil }
        func px(_ f: Double) -> String { String(format: "%.2f", entry + s * f * way) }
        func usd(_ f: Double) -> String { String(format: "+$%.2f", f * way) }
        let n = SetupLock.next(keep: keep)
        if keep > 0 { return "SL is locked at \(px(keep)) (\(usd(keep)))" + (n.map { ". Next: at \(px($0.at)) it moves to \(px($0.to))" } ?? "") }
        return n.map { "Lock: at \(px($0.at)) (\(Int(($0.at * 100).rounded()))% of the way) the SL moves to \(px($0.to)) (\(usd($0.to)))" }
    }
}

/// The same switch on the Analyze, Against, Signals, Pro and News tab.
struct EarlyLockSwitch: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var tick = 0
    private func change(_ f: () -> Void) { f(); tick += 1; engine.objectWillChange.send(); Task { await engine.publishBridgeConfigIfNeeded(force: true) } }

    var body: some View {
        let on = EarlyLock.on, p = EarlyLock.percent, half = Double(p) / 2
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { EarlyLock.on }, set: { v in change { EarlyLock.set(on: v) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Early lock \(on ? "ON" : "OFF") · all tabs").font(.caption.bold()).foregroundColor(on ? .green : .white)
                    Text(p >= 100 ? "At 100% the trade is already at its TP, so nothing is locked before it."
                                  : "When price made \(p)% of the way to TP, the EA moves the SL to +\(String(format: "%g", half))% of the way. If price turns around then, the trade closes in profit, not at the SL. Needs EA v3.63.")
                        .font(.caption2).foregroundColor(Theme.muted)
                }
            }.tint(.green)
            if on {
                HStack {
                    Text("Lock starts at (25% to 100% of the way)").font(.caption2).foregroundColor(.white)
                    Spacer()
                    Text("\(p)%").font(.caption.bold().monospacedDigit()).foregroundColor(.yellow)
                    Stepper("", onIncrement: { change { EarlyLock.set(percent: p + 5) } }, onDecrement: { change { EarlyLock.set(percent: p - 5) } })
                        .labelsHidden().fixedSize()
                }
                Toggle(isOn: Binding(get: { EarlyLock.rising }, set: { v in change { EarlyLock.set(rising: v) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rising lock \(EarlyLock.rising ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(EarlyLock.rising ? .green : .white)
                        Text("After the lock started, the SL moves up another 10% for every further 10% of the way.").font(.caption2).foregroundColor(Theme.muted)
                    }
                }.tint(.green)
                Text("17-month test: more trades end in profit, but the total profit was lower than without it, because many winners also turn back a little first.")
                    .font(.caption2).foregroundColor(.orange)
            }
        }
    }
}
