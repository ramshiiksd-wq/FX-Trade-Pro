import Foundation
// Runs the app's false-break rules over every candle: "<tf> <close time> <side> <entry> <sl> <tp>". Input: time open high low close (5M, seconds).
var m5: [GoldCandle] = []
while let l = readLine() { let p = l.split(separator: " ").map { Double($0)! }; m5.append(GoldCandle(time: Date(timeIntervalSince1970: p[0]), open: p[1], high: p[2], low: p[3], close: p[4], volume: 0)) }
func agg(_ tf: Int) -> [GoldCandle] {
    var o: [GoldCandle] = []; let s = Double(tf * 60)
    for c in m5 { let t = (c.time.timeIntervalSince1970 / s).rounded(.down) * s
        if let l = o.last, l.time.timeIntervalSince1970 == t { o[o.count - 1] = GoldCandle(time: l.time, open: l.open, high: max(l.high, c.high), low: min(l.low, c.low), close: c.close, volume: 0) }
        else { o.append(GoldCandle(time: Date(timeIntervalSince1970: t), open: c.open, high: c.high, low: c.low, close: c.close, volume: 0)) } }
    return o
}
let h4 = agg(240)
for tf in [15, 30] {
    let b = agg(tf); var k = 0
    for i in 400..<b.count {
        let end = b[i].time.timeIntervalSince1970 + Double(tf * 60)
        while k < h4.count, h4[k].time.timeIntervalSince1970 + 14400 <= end + 1 { k += 1 }
        let w = Array(b[(i - 399)...i])
        let r = tf == 15 ? FalseBreak.goldFix(w).0 : FalseBreak.newYork(w) { TrendGuard.bias(Array(h4[max(0, k - 400)..<k]), now: end).side }.0
        if let s = r { print(tf, Int(end), s.side, String(format: "%.2f %.3f %.3f", s.entry, s.sl, s.tp)) }
    }
}
