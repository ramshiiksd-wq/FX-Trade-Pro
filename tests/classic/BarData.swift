import Foundation

// Test-only loaders (shared by equiv_main.swift and replay_main.swift). No network.
enum BarData {
    /// MT5 export (tab separated, CRLF): <DATE> <TIME> <OPEN> <HIGH> <LOW> <CLOSE> <TICKVOL> <VOL> <SPREAD>, server time.
    /// Server time is New York + 7 h (XM); bars are returned with UTC times. spread = points (x 0.01 $).
    static func loadMT5(_ path: String) -> (bars: [GoldCandle], spread: [Double]) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fatalError("cannot read \(path)") }
        var out: [GoldCandle] = []; var sp: [Double] = []
        out.reserveCapacity(100_000)
        let fmt = DateFormatter(); fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.timeZone = TimeZone(identifier: "UTC")
        fmt.dateFormat = "yyyy.MM.dd HH:mm:ss"
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("<") { continue }
            let f = line.split(separator: "\t")
            guard f.count >= 7, let d = fmt.date(from: "\(f[0]) \(f[1])"),
                  let o = Double(f[2]), let h = Double(f[3]), let l = Double(f[4]), let c = Double(f[5]), let v = Double(f[6]) else { continue }
            let utc = d.timeIntervalSince1970 - Double(serverOffsetHours(serverTime: d.timeIntervalSince1970)) * 3600
            out.append(GoldCandle(time: Date(timeIntervalSince1970: utc), open: o, high: h, low: l, close: c, volume: v))
            sp.append(f.count >= 9 ? (Double(f[8]) ?? 0) : 0)
        }
        return (out, sp)
    }
    /// Server (NY + 7) minus UTC in hours: 2 in New York winter time, 3 in New York summer time.
    static func serverOffsetHours(serverTime t: TimeInterval) -> Int {
        let approxUtc = Date(timeIntervalSince1970: t - 2 * 3600)
        let ny = TimeZone(identifier: "America/New_York")!.secondsFromGMT(for: approxUtc) / 3600   // -5 or -4
        return ny + 7
    }
    /// HistData style CSV: time_utc,open,high,low,close,volume (UTC).
    static func loadUTC(_ path: String) -> [GoldCandle] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fatalError("cannot read \(path)") }
        let fmt = DateFormatter(); fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.timeZone = TimeZone(identifier: "UTC")
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var out: [GoldCandle] = []; out.reserveCapacity(700_000)
        for raw in text.split(separator: "\n") {
            let f = raw.split(separator: ",")
            guard f.count >= 5, let d = fmt.date(from: String(f[0])), let o = Double(f[1]), let h = Double(f[2]),
                  let l = Double(f[3]), let c = Double(f[4]) else { continue }
            out.append(GoldCandle(time: d, open: o, high: h, low: l, close: c, volume: 1))
        }
        return out
    }
    /// Aggregate to `minutes` buckets aligned to UTC epoch (volume summed).
    static func resample(_ bars: [GoldCandle], minutes: Int) -> [GoldCandle] {
        let sec = Double(minutes * 60)
        var out: [GoldCandle] = []
        for b in bars {
            let k = (b.time.timeIntervalSince1970 / sec).rounded(.down) * sec
            if let last = out.last, last.time.timeIntervalSince1970 == k {
                var m = last; m.high = max(m.high, b.high); m.low = min(m.low, b.low); m.close = b.close; m.volume += b.volume
                out[out.count - 1] = m
            } else {
                out.append(GoldCandle(time: Date(timeIntervalSince1970: k), open: b.open, high: b.high, low: b.low, close: b.close, volume: b.volume))
            }
        }
        return out
    }
}
