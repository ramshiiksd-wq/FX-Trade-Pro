import Foundation

// Offline check of BreakoutDonchian.swift. Usage: donchian_test <bars.csv> <tfMinutes> <out.csv>
// Slides a 400-bar window (like the app's history) over the bars and prints every signal: epoch,side,atr.
struct GoldCandle { let time: Date; var open: Double; var high: Double; var low: Double; var close: Double; var volume: Double }

func goldPause(_ date: Date) -> Bool {   // same rule as RealtimeGoldEngine.goldMarketScheduledClosed
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    let wd = cal.component(.weekday, from: date), h = cal.component(.hour, from: date)
    if wd == 7 { return true }
    if wd == 6 { return h >= 17 }
    if wd == 1 { return h < 18 }
    return h == 17
}

let a = CommandLine.arguments
guard a.count >= 4, let text = try? String(contentsOfFile: a[1], encoding: .utf8), let tf = Int(a[2]) else { print("usage"); exit(2) }
var bars: [GoldCandle] = []
for line in text.split(separator: "\n") {
    let p = line.split(separator: ",")
    if p.count < 5 { continue }
    bars.append(GoldCandle(time: Date(timeIntervalSince1970: Double(p[0])!), open: Double(p[1])!, high: Double(p[2])!,
                           low: Double(p[3])!, close: Double(p[4])!, volume: 1))
}
var out = ""
let win = 400
for i in 21..<bars.count {
    let slice = Array(bars[max(0, i - win + 1)...i])
    if let s = BreakoutDonchian.signal(bars: slice, timeframeMinutes: tf, isGoldPause: goldPause) {
        out += "\(Int(bars[i].time.timeIntervalSince1970)),\(s.side),\(String(format: "%.6f", s.atr))\n"
    }
}
try? out.write(toFile: a[3], atomically: true, encoding: .utf8)
print("swift signals:", out.split(separator: "\n").count)
