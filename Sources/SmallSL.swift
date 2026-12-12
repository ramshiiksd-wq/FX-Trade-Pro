import Foundation

// MARK: - 3.2.42 "Small SL" switch per method (default OFF). PURE: the tested variant table + the per-method switch.
// Research (tests/smallsl, XM GOLD M5, last 365 days, 0.60 round-trip spread + 0.10 slippage per side, 70/30 out-of-sample split):
// every method x timeframe x variant (SL cap $5 / $10 / $15 / $20 shrink or skip, ATR-multiple 0.75 / 0.5 / 0.33 / 0.25 under the $20 cap).
// A variant passes when its max SL is <= $20, the 365-day row is green (PF >= 1.0, net > 0, >= 10 trades) AND the out-of-sample PF >= 1.0.
// Per method the switch uses the best passing variant (highest OOS PF; tie = smaller SL). With the switch ON the SAME SLVariant is used by
// the live order (distance from the order's entry), the backtest replay and therefore the gate (parity). Methods with no passing variant
// show "Small SL tested: not profitable" and have no switch.

struct SmallSLResult: Equatable {
    let variant: SLVariant
    let name: String          // research variant id, e.g. "shrink15"
    let tf: Int               // timeframe it was tested best on (minutes)
    let trades: Int
    let pf: Double
    let oosPF: Double
    let medianSL: Double
    let maxSL: Double
}

enum SmallSL {
    /// Best passing <= $20 variant per method (filled from /workspace/winrate-study/SMALL_SL.md).
    static let best: [BTMethod: SmallSLResult] = [
        .scalp: SmallSLResult(variant: SLVariant(k: 1, cap: 20, skip: false), name: "shrink20", tf: 5, trades: 143, pf: 1.11, oosPF: 1.30, medianSL: 16.8, maxSL: 20.0),
        .smallTrend: SmallSLResult(variant: SLVariant(k: 0.75, cap: 20, skip: false), name: "k0.75cap20", tf: 15, trades: 147, pf: 1.15, oosPF: 2.60, medianSL: 20.0, maxSL: 20.0),
        .breakout: SmallSLResult(variant: SLVariant(k: 0.5, cap: 20, skip: true), name: "k0.5skip20", tf: 60, trades: 19, pf: 2.16, oosPF: 2.03, medianSL: 18.7, maxSL: 19.8),
        .volumeSpike: SmallSLResult(variant: SLVariant(k: 1, cap: 10, skip: false), name: "shrink10", tf: 60, trades: 47, pf: 1.21, oosPF: 2.07, medianSL: 10.0, maxSL: 10.8),
        .momentum: SmallSLResult(variant: SLVariant(k: 1, cap: 10, skip: false), name: "shrink10", tf: 60, trades: 147, pf: 1.02, oosPF: 1.58, medianSL: 10.8, maxSL: 10.8),
        .simpleBreakout: SmallSLResult(variant: SLVariant(k: 1, cap: 15, skip: false), name: "shrink15", tf: 60, trades: 110, pf: 1.14, oosPF: 1.71, medianSL: 15.8, maxSL: 15.8),
        .ema9: SmallSLResult(variant: SLVariant(k: 0.33, cap: 20, skip: false), name: "k0.33cap20", tf: 15, trades: 254, pf: 1.11, oosPF: 1.04, medianSL: 7.9, maxSL: 16.4),
        .ssD1H1: SmallSLResult(variant: SLVariant(k: 0.5, cap: 20, skip: true), name: "k0.5skip20", tf: 60, trades: 35, pf: 2.27, oosPF: 2.03, medianSL: 17.9, maxSL: 20.0),
        .ssD1M15: SmallSLResult(variant: SLVariant(k: 1, cap: 15, skip: true), name: "skip15", tf: 15, trades: 25, pf: 2.49, oosPF: 4.42, medianSL: 13.3, maxSL: 15.0),
        .ssST: SmallSLResult(variant: SLVariant(k: 1, cap: 15, skip: false), name: "shrink15", tf: 240, trades: 32, pf: 1.15, oosPF: 1.23, medianSL: 15.0, maxSL: 15.0),
        .goldRSniper: SmallSLResult(variant: SLVariant(k: 1, cap: 20, skip: false), name: "shrink20", tf: 240, trades: 330, pf: 1.10, oosPF: 1.12, medianSL: 20.0, maxSL: 20.0),
        .goldRBreakout: SmallSLResult(variant: SLVariant(k: 0.5, cap: 20, skip: true), name: "k0.5skip20", tf: 60, trades: 25, pf: 1.83, oosPF: 1.25, medianSL: 18.3, maxSL: 19.8),
    ]
    /// Methods the research covered (the others, EA Watcher, cannot be replayed: its live decisions come from the EA).
    static let researched: Set<BTMethod> = [.scalp, .smallTrend, .breakout, .volumeSpike, .momentum, .simpleBreakout, .ema9,
                                            .ssD1H1, .ssD1M15, .ssPSAR, .ssST, .goldRSniper, .goldRBreakout]
    /// Gold R orders are placed by the EA itself: no app-side switch (the EA would need its own variant).
    static let appOrdered: Set<BTMethod> = researched.subtracting([.goldRSniper, .goldRBreakout])

    static func key(_ m: BTMethod) -> String { "small_sl_" + m.rawValue }
    static func available(_ m: BTMethod) -> Bool { best[m] != nil && appOrdered.contains(m) }
    static func on(_ m: BTMethod, _ d: UserDefaults = .standard) -> Bool { available(m) && d.bool(forKey: key(m)) }
    static func variant(_ m: BTMethod, _ d: UserDefaults = .standard) -> SLVariant { on(m, d) ? best[m]!.variant : .none }
    static func set(_ m: BTMethod, _ on: Bool, _ d: UserDefaults = .standard) { d.set(on && available(m), forKey: key(m)) }

    /// The method behind an order tag (only tags that belong to exactly one method; nil = no Small SL).
    static func method(forTag tag: String) -> BTMethod? {
        guard !tag.isEmpty, tag != "X", tag != "R", tag != "A" else { return nil }
        let ms = BTMethod.allCases.filter { $0.tag == tag }
        return ms.count == 1 ? ms[0] : nil
    }

    /// Card text: nil = the method was not researched (no line).
    static func cardText(_ m: BTMethod) -> String? {
        guard researched.contains(m) else { return nil }
        guard let r = best[m] else { return "Small SL tested: not profitable" }
        let tf = BTConfig.tfLabel(r.tf)
        let base = String(format: "Small SL tested (%@): %@ · SL median $%.1f, max $%.1f · PF %.2f, out-of-sample PF %.2f, %d trades / 365 d",
                          tf, r.variant.label, r.medianSL, r.maxSL, r.pf, r.oosPF, r.trades)
        return appOrdered.contains(m) ? base : base + " · runs in the EA: not switchable in the app"
    }
}
