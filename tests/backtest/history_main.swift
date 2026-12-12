import Foundation
// Checks BacktestHistory: XMB1 round trip vs the CSV, BTHIST pack / decode round trip, merge.
let args = CommandLine.arguments
let csv = try! String(contentsOfFile: args[1], encoding: .utf8)
let fromCSV = BTHistory.parseMT5CSV(csv)
let seed = BTHistory.decode(try! Data(contentsOf: URL(fileURLWithPath: args[2])))!
var bad = 0
if fromCSV.count != seed.count { print("count differs", fromCSV.count, seed.count); bad += 1 }
for k in 0..<min(fromCSV.count, seed.count) where fromCSV.minutes[k] != seed.minutes[k] || fromCSV.o[k] != seed.o[k] || fromCSV.h[k] != seed.h[k]
    || fromCSV.l[k] != seed.l[k] || fromCSV.c[k] != seed.c[k] || fromCSV.v[k] != seed.v[k] || fromCSV.s[k] != seed.s[k] { bad += 1 }
if BTHistory.decode(seed.encode())!.encode() != seed.encode() { print("encode round trip failed"); bad += 1 }
// BTHIST: last 14 days in 3,800-char messages
let k0 = seed.minutes.firstIndex { $0 >= seed.minutes.last! - 14 * 1440 }!
var rebuilt = BTHistory(); var k = k0; var msgs = 0, maxLen = 0
while k < seed.count {
    var n = 300
    var p = seed.packBTHIST(from: k, count: n)
    while p.d.count > 3600 { n -= 20; p = seed.packBTHIST(from: k, count: n) }
    let json: [String: Any] = ["source": "MT5", "type": "BTHIST", "t0": p.t0, "p0": p.p0, "d": p.d]
    let text = String(data: try! JSONSerialization.data(withJSONObject: json), encoding: .utf8)!
    maxLen = max(maxLen, text.count); msgs += 1
    let m = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
    rebuilt.merge(BTHistory.decodeBTHIST(m)!)
    k += n
}
for j in 0..<rebuilt.count where rebuilt.minutes[j] != seed.minutes[k0 + j] || rebuilt.o[j] != seed.o[k0 + j] || rebuilt.h[j] != seed.h[k0 + j]
    || rebuilt.l[j] != seed.l[k0 + j] || rebuilt.c[j] != seed.c[k0 + j] || rebuilt.v[j] != seed.v[k0 + j] || rebuilt.s[j] != seed.s[k0 + j] { bad += 1 }
print("BTHIST 14 days: \(seed.count - k0) bars in \(msgs) messages (largest \(maxLen) chars), \(rebuilt.count) decoded")
var merged = seed; merged.merge(rebuilt)
if merged.count != seed.count { print("merge changed the count"); bad += 1 }
print(bad == 0 ? "HISTORY: 0 differences (seed == CSV, XMB1 and BTHIST round trips exact)" : "HISTORY FAILED: \(bad)")
exit(bad == 0 ? 0 : 1)
