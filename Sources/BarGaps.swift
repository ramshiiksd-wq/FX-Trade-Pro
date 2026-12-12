import Foundation

// MARK: - Holes in a bar series (app 3.2.36). PURE: no UI, no network.
// A "hole" is a stretch of missing candles INSIDE the XM MT5 series while the gold market was scheduled open (weekends and the daily
// break are not holes). The app re-requests history for a series with a hole, never draws one candle across it and never makes
// a setup from a chart that has one (3.2.35 showed two giant 5M candles, 3744 -> 3781, where about two hours of bars were missing).

enum BarGaps {
    struct Gap: Equatable {
        let before: TimeInterval        // open time of the last bar before the hole
        let after: TimeInterval         // open time of the first bar after the hole
        let missing: [TimeInterval]     // open times of the missing bars (market scheduled open)
        var text: String { "\(SetupLock.dubaiHM(missing.first ?? before))-\(SetupLock.dubaiHM(after)) Dubai" }
    }

    static func scheduledClosed(_ t: TimeInterval) -> Bool { GoldMath.goldMarketScheduledClosed(Date(timeIntervalSince1970: t)) }

    /// A missing bar that opens at `t` is a real hole when the market was scheduled open at its open and close and for the 2 hours
    /// before (the broker reopens a little earlier / later than the NY schedule, so the first 2 hours after a break are never judged).
    static func isHole(open t: TimeInterval, sec: Double) -> Bool {
        !scheduledClosed(t) && !scheduledClosed(t + sec - 1) && !scheduledClosed(t - 7200)
    }

    /// Holes between consecutive bars (oldest first), looking only at the last `lastBars` bars when lastBars > 0.
    static func holes(_ bars: [GoldCandle], tf: Int, lastBars: Int = 0) -> [Gap] {
        let sec = Double(tf) * 60
        guard sec > 0, bars.count >= 2 else { return [] }
        let from = lastBars > 0 ? max(0, bars.count - lastBars - 1) : 0
        var out: [Gap] = []
        var i = from + 1
        while i < bars.count {
            let a = bars[i - 1].time.timeIntervalSince1970, b = bars[i].time.timeIntervalSince1970
            if b - a > sec * 1.5 {
                var miss: [TimeInterval] = []
                var t = a + sec
                while t < b - 0.5 && miss.count < 600 {
                    if isHole(open: t, sec: sec) { miss.append(t) }
                    t += sec
                }
                if !miss.isEmpty { out.append(Gap(before: a, after: b, missing: miss)) }
            }
            i += 1
        }
        return out
    }
}
