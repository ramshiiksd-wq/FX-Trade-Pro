import Foundation

// Offline check of SmallTrend.swift. Usage: smalltrend_test <bars_5.csv> <bars_15.csv> <tf> <out.csv>
// Slides windows over the bars (like the app's history) and prints every raw signal: epoch,side,atr,risk.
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
func load(_ path: String) -> [GoldCandle] {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { print("cannot read \(path)"); exit(2) }
    var b: [GoldCandle] = []
    for line in text.split(separator: "\n") {
        let p = line.split(separator: ",")
        if p.count < 5 { continue }
        b.append(GoldCandle(time: Date(timeIntervalSince1970: Double(p[0])!), open: Double(p[1])!, high: Double(p[2])!, low: Double(p[3])!, close: Double(p[4])!, volume: 1))
    }
    return b
}
let a = CommandLine.arguments
// Trend filter + cooldown check (v3.38): sttest filter <trend_<tf>.csv> <tf> <filterOn 0|1> <out.csv>
// input rows: barOpen epoch,side,h1 bias,m30 bias (raw signals, in time order); output: the signals the engine would keep.
if a.count >= 6, a[1] == "filter", let tf = Int(a[3]) {
    guard let text = try? String(contentsOfFile: a[2], encoding: .utf8) else { print("cannot read \(a[2])"); exit(2) }
    let on = a[4] == "1"
    var last = 0.0, kept = "", n = 0
    for line in text.split(separator: "\n") {
        let p = line.split(separator: ",").map { Double($0)! }
        let barOpen = p[0], side = Int(p[1]), h1 = Int(p[2]), m30 = Int(p[3])
        if SmallTrend.trendBlocks(side: side, h1: h1, m30: m30, filterOn: on) { continue }
        if SmallTrend.cooldownBlocked(barOpen: barOpen, lastSignalBarOpen: last, timeframeMinutes: tf) { continue }
        last = barOpen; n += 1; kept += "\(Int(barOpen)),\(side)\n"
    }
    try? kept.write(toFile: a[5], atomically: true, encoding: .utf8)
    print("swift kept (filter \(on ? "on" : "off")): \(n)")
    exit(0)
}
guard a.count >= 5, let tf = Int(a[3]) else { print("usage"); exit(2) }
let b5 = load(a[1]), b15 = load(a[2])
let entry = tf == 5 ? b5 : b15
var out = ""
var j5 = 0, j15 = 0                    // pointers: number of 5M / 15M bars closed at the entry bar's close
for i in 209..<entry.count {
    let close = entry[i].time.addingTimeInterval(Double(tf) * 60)
    while j5 < b5.count && b5[j5].time.addingTimeInterval(300) <= close { j5 += 1 }
    while j15 < b15.count && b15[j15].time.addingTimeInterval(900) <= close { j15 += 1 }
    let e = Array(entry[max(0, i - 399)...i])
    let m5 = Array(b5[max(0, j5 - 700)..<j5])
    let m15 = Array(b15[max(0, j15 - 400)..<j15])
    if let s = SmallTrend.evaluate(entry: e, timeframeMinutes: tf, m5: m5, m15: m15, isGoldPause: goldPause) {
        out += "\(Int(entry[i].time.timeIntervalSince1970)),\(s.side),\(String(format: "%.6f", s.atr)),\(String(format: "%.6f", s.riskDistance))\n"
    }
}
try? out.write(toFile: a[4], atomically: true, encoding: .utf8)
print("swift signals:", out.split(separator: "\n").count)
