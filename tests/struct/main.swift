import Foundation
// Parity test for StructStrategies.swift (3.2.38): runs the 5 strategies on the same M5 data as the study's Python code and
// compares every trade with ref_<src>.csv (from ref_struct.py). Usage: struct_test <m5.csv> <ref.csv> [label]
let args = CommandLine.arguments
let m5Text = try! String(contentsOfFile: args[1], encoding: .utf8)
var m5: [GoldCandle] = []
for line in m5Text.split(separator: "\n") {
    let f = line.split(separator: ",")
    guard f.count >= 6, let t = Double(f[0]) else { continue }
    m5.append(GoldCandle(time: Date(timeIntervalSince1970: t), open: Double(f[1])!, high: Double(f[2])!, low: Double(f[3])!, close: Double(f[4])!, volume: Double(f[5]) ?? 0))
}
let label = args.count > 3 ? args[3] : ""
var tfBars: [Int: [GoldCandle]] = [:]
for tf in [15, 30, 60, 240] { tfBars[tf] = StructEngine.resample(m5, sec: Double(tf * 60)) }
let d1 = StructEngine.dailyNY(m5, barSec: 300, minCount: 60)
struct R { var side: Int; var et: Int; var entry: Double; var xt: Int; var exit: Double }
var ref: [String: [R]] = [:]
let refText = try! String(contentsOfFile: args[2], encoding: .utf8)
for line in refText.split(separator: "\n").dropFirst() {
    let f = line.split(separator: ",", omittingEmptySubsequences: false)
    guard f.count >= 6 else { continue }
    ref[String(f[0]), default: []].append(R(side: Int(f[1])!, et: Int(f[2])!, entry: Double(f[3])!, xt: Int(f[4])!, exit: Double(f[5])!))
}
func stats(_ p: [Double]) -> String {
    let w = p.filter { $0 > 0 }.reduce(0, +), l = -p.filter { $0 <= 0 }.reduce(0, +)
    let wins = p.filter { $0 > 0 }.count
    return String(format: "%4d trades  win %5.1f%%  PF %5.2f  net %8.1f", p.count, p.isEmpty ? 0 : Double(wins) * 100 / Double(p.count), l > 0 ? w / l : 0, w - l)
}
let y2025 = 1735689600.0
var allOK = true
for s in StructStrategy.allCases {
    let bars = tfBars[s.tf]!
    let run = StructEngine.run(s, bars: bars, d1: s.usesD1 ? d1 : nil, costs: .study, safetyStop: false)
    let tr = StructEngine.closedAtEnd(run, bars: bars, costs: .study)
    let rf = ref[s.rawValue] ?? []
    var same = 0, firstDiff = ""
    for k in 0..<max(tr.count, rf.count) {
        if k < tr.count && k < rf.count {
            let a = tr[k], b = rf[k]
            if a.side == b.side && Int(a.entryTime) == b.et && Int(a.exitTime!) == b.xt && abs(a.entry - b.entry) < 0.01 && abs(a.exit! - b.exit) < 0.01 { same += 1; continue }
        }
        if firstDiff.isEmpty {
            let a = k < tr.count ? String(format: "app side %d entry %.0f @%.2f exit %.0f @%.2f %@", tr[k].side, tr[k].entryTime, tr[k].entry, tr[k].exitTime!, tr[k].exit!, tr[k].reason) : "app none"
            let b = k < rf.count ? String(format: "ref side %d entry %d @%.2f exit %d @%.2f", rf[k].side, rf[k].et, rf[k].entry, rf[k].xt, rf[k].exit) : "ref none"
            firstDiff = "  first diff #\(k): \(a) | \(b)"
        }
    }
    let ok = same == tr.count && same == rf.count
    if !ok { allOK = false }
    print("\(label) \(s.title.padding(toLength: 18, withPad: " ", startingAt: 0)) app \(tr.count) ref \(rf.count) identical \(same) \(ok ? "PASS" : "DIFF")")
    if !firstDiff.isEmpty { print(firstDiff) }
    let p = tr.map { $0.pnl! }
    let p25 = tr.filter { $0.entryTime >= y2025 }.map { $0.pnl! }
    let p23 = tr.filter { $0.entryTime < y2025 }.map { $0.pnl! }
    print("   all     " + stats(p))
    if !p23.isEmpty { print("   2023-24 " + stats(p23)) }
    print("   2025-26 " + stats(p25))
    if s == .supertrend {
        let r2 = StructEngine.closedAtEnd(StructEngine.run(s, bars: bars, d1: nil, costs: .study, safetyStop: true), bars: bars, costs: .study)
        print("   with the 3 ATR safety stop (live orders), 2025-26 " + stats(r2.filter { $0.entryTime >= y2025 }.map { $0.pnl! }))
    }
}
print(allOK ? "ALL PASS" : "SOME DIFF")
