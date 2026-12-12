import Foundation

// 3.2.24 Level Bounce (order tag "G"): the EA (bridge v3.37) finds the signals and places the orders; this file only rebuilds the
// same small support / resistance levels for the Signals tab (display only). Same rule as the EA core (LbBuildLevels):
// swing highs / lows with 5 bars each side on 5M and 15M, a pivot counts once bar p+5 has closed and only for 24 h,
// prices sorted, a new cluster when the gap is over $1.50, each level = the cluster mean.
enum LevelBounce {
    static let pivotN = 5
    static let lookback: TimeInterval = 86_400
    static let merge = 1.5
    static let timeframeChoices: [(value: Int, label: String)] = [(0, "5M+15M"), (5, "5M"), (15, "15M")]
    static func tfLabel(_ v: Int) -> String { v == 0 ? "5M+15M" : (v == 5 ? "5M" : "15M") }

    /// Pivot prices of one closed-bar series (oldest first) confirmed by `now`.
    static func pivots(_ bars: [GoldCandle], barSeconds: TimeInterval, now: Date) -> [Double] {
        let n = bars.count, N = pivotN
        guard n > 2 * N else { return [] }
        var out: [Double] = []
        let nowT = now.timeIntervalSince1970
        for p in N..<(n - N) {
            if bars[p].time.timeIntervalSince1970 < nowT - lookback { continue }
            if bars[p + N].time.timeIntervalSince1970 + barSeconds > nowT { continue }
            var isH = true, isL = true
            for k in 1...N {
                if !(bars[p].high > bars[p - k].high) || !(bars[p].high >= bars[p + k].high) { isH = false }
                if !(bars[p].low < bars[p - k].low) || !(bars[p].low <= bars[p + k].low) { isL = false }
            }
            if isH { out.append(bars[p].high) }
            if isL { out.append(bars[p].low) }
        }
        return out
    }

    /// Ascending level set at `now` from closed 5M and 15M bars.
    static func levels(m5: [GoldCandle], m15: [GoldCandle], now: Date) -> [Double] {
        let nowT = now.timeIntervalSince1970
        let c5 = m5.filter { $0.time.timeIntervalSince1970 + 300 <= nowT }
        let c15 = m15.filter { $0.time.timeIntervalSince1970 + 900 <= nowT }
        let p = (pivots(c5, barSeconds: 300, now: now) + pivots(c15, barSeconds: 900, now: now)).sorted()
        guard var sum = p.first else { return [] }
        var k = 1.0
        var out: [Double] = []
        for i in 1...p.count {
            if i == p.count || p[i] - p[i - 1] > merge {
                out.append(sum / k)
                if i < p.count { sum = p[i]; k = 1 }
            } else { sum += p[i]; k += 1 }
        }
        return out
    }

    /// Nearest `count` levels above and below `price` (above: nearest first, below: nearest first).
    static func nearest(_ levels: [Double], price: Double, count: Int = 3) -> (above: [Double], below: [Double]) {
        let above = Array(levels.filter { $0 > price }.prefix(count))
        let below = Array(levels.filter { $0 <= price }.reversed().prefix(count))
        return (above, below)
    }
}
