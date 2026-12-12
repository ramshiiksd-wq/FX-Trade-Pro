import Foundation

// MARK: - Backtest history store (app 3.2.34): M5 gold bars for the daily backtest.
// Source order: 1) the bundled seed BacktestData/xm_gold_m5_seed.bin (XM GOLD M5 export, real tick volume + spread),
// 2) the store in Application Support (seed + every M5 delta the EA sent in BTHIST messages), 3) an XM / MT5 CSV export the
// user imports (replaces the bars it covers). Other timeframes are built from M5. No network here.

struct BTHistory {
    var minutes: [UInt32] = []        // open time, UTC minutes since 1970
    var o: [Int32] = [], h: [Int32] = [], l: [Int32] = [], c: [Int32] = []   // cents
    var v: [UInt32] = []              // tick volume
    var s: [UInt16] = []              // spread, points (0.01 $)
    var flags: UInt32 = 1             // 1 = XM GOLD, 2 = spot (not XM)

    var count: Int { minutes.count }
    var lastOpen: TimeInterval { minutes.last.map { Double($0) * 60 } ?? 0 }
    var firstOpen: TimeInterval { minutes.first.map { Double($0) * 60 } ?? 0 }
    var sourceLabel: String { flags & 2 != 0 ? "spot, not XM" : "XM GOLD" }

    mutating func append(_ t: UInt32, _ o: Int32, _ h: Int32, _ l: Int32, _ c: Int32, _ v: UInt32, _ s: UInt16) {
        minutes.append(t); self.o.append(o); self.h.append(h); self.l.append(l); self.c.append(c); self.v.append(v); self.s.append(s)
    }

    // MARK: XMB1 binary
    static func decode(_ d: Data) -> BTHistory? {
        guard d.count >= 12, d.prefix(4) == Data("XMB1".utf8) else { return nil }
        let bytes = [UInt8](d)
        func u32(_ i: Int) -> UInt32 { UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24 }
        let n = Int(u32(4))
        guard d.count >= 12 + 26 * n else { return nil }
        var hst = BTHistory()
        hst.flags = u32(8)
        hst.minutes.reserveCapacity(n)
        for k in 0..<n {
            let b = 12 + 26 * k
            hst.append(u32(b), Int32(bitPattern: u32(b + 4)), Int32(bitPattern: u32(b + 8)), Int32(bitPattern: u32(b + 12)),
                       Int32(bitPattern: u32(b + 16)), u32(b + 20), UInt16(bytes[b + 24]) | UInt16(bytes[b + 25]) << 8)
        }
        return hst
    }

    func encode() -> Data {
        var out = [UInt8]()
        out.reserveCapacity(12 + 26 * count)
        func p32(_ x: UInt32) { out += [UInt8(x & 0xff), UInt8(x >> 8 & 0xff), UInt8(x >> 16 & 0xff), UInt8(x >> 24 & 0xff)] }
        out += Array("XMB1".utf8)
        p32(UInt32(count)); p32(flags)
        for k in 0..<count {
            p32(minutes[k]); p32(UInt32(bitPattern: o[k])); p32(UInt32(bitPattern: h[k])); p32(UInt32(bitPattern: l[k]))
            p32(UInt32(bitPattern: c[k])); p32(v[k]); out += [UInt8(s[k] & 0xff), UInt8(s[k] >> 8)]
        }
        return Data(out)
    }

    /// Bars of `other` replace bars with the same open time; new times are inserted in order.
    mutating func merge(_ other: BTHistory) {
        guard other.count > 0 else { return }
        var idx: [UInt32: Int] = [:]
        for (k, t) in other.minutes.enumerated() { idx[t] = k }
        var m = BTHistory()
        m.flags = flags
        m.minutes.reserveCapacity(count + other.count)
        var i = 0, j = 0
        let A = minutes, B = other.minutes
        while i < A.count || j < B.count {
            if j >= B.count || (i < A.count && A[i] < B[j]) {
                m.append(A[i], o[i], h[i], l[i], c[i], v[i], s[i]); i += 1
            } else {
                if i < A.count && A[i] == B[j] { i += 1 }
                m.append(B[j], other.o[j], other.h[j], other.l[j], other.c[j], other.v[j], other.s[j]); j += 1
            }
        }
        self = m
    }

    /// Keeps the last `days` days (the store never needs more than ~200 days: 90-day lookback + 92-day H1 trend window).
    mutating func trim(keepDays days: Int) {
        guard let last = minutes.last else { return }
        let from = last &- UInt32(days * 1440)
        guard let k = minutes.firstIndex(where: { $0 >= from }), k > 0 else { return }
        minutes.removeFirst(k); o.removeFirst(k); h.removeFirst(k); l.removeFirst(k); c.removeFirst(k); v.removeFirst(k); s.removeFirst(k)
    }

    /// The backtest market (bars in $, spread in $).
    func market(lastDays days: Int? = nil) -> BTMarket {
        var from = 0
        if let d = days, let last = minutes.last {
            let t0 = last &- UInt32(d * 1440)
            from = minutes.firstIndex(where: { $0 >= t0 }) ?? 0
        }
        var bars: [GoldCandle] = []
        var sp: [Double] = []
        bars.reserveCapacity(count - from)
        for k in from..<count {
            bars.append(GoldCandle(time: Date(timeIntervalSince1970: Double(minutes[k]) * 60), open: Double(o[k]) / 100, high: Double(h[k]) / 100,
                                   low: Double(l[k]) / 100, close: Double(c[k]) / 100, volume: Double(v[k])))
            sp.append(Double(s[k]) * 0.01)
        }
        return BTMarket(m5: bars, spread: sp, source: sourceLabel)
    }

    // MARK: MT5 / XM CSV export (server time NY + 7 -> UTC)
    static func serverOffsetHours(serverTime t: TimeInterval) -> Int {
        let ny = TimeZone(identifier: "America/New_York")?.secondsFromGMT(for: Date(timeIntervalSince1970: t - 2 * 3600)) ?? -18000
        return ny / 3600 + 7
    }

    static func parseMT5CSV(_ text: String) -> BTHistory {
        var hst = BTHistory()
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "UTC")
        fmt.dateFormat = "yyyy.MM.dd HH:mm:ss"
        var rows: [(UInt32, Int32, Int32, Int32, Int32, UInt32, UInt16)] = []
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("<") { continue }
            let f = line.split(separator: "\t")
            guard f.count >= 7, let d = fmt.date(from: "\(f[0]) \(f[1])"),
                  let op = Double(f[2]), let hi = Double(f[3]), let lo = Double(f[4]), let cl = Double(f[5]), let tv = Double(f[6]) else { continue }
            let utc = d.timeIntervalSince1970 - Double(serverOffsetHours(serverTime: d.timeIntervalSince1970)) * 3600
            let sp = f.count >= 9 ? (Double(f[8]) ?? 0) : 0
            // CRASH-FIX: a bad row (NaN / inf / out of range number, date before 1970) used to trap in UInt32() / Int32(); skip it instead
            guard op.isFinite, hi.isFinite, lo.isFinite, cl.isFinite, tv.isFinite, sp.isFinite,
                  utc >= 0, utc / 60 < 4_000_000_000,
                  abs(op) < 1_000_000, abs(hi) < 1_000_000, abs(lo) < 1_000_000, abs(cl) < 1_000_000, tv < 4_000_000_000 else { continue }
            rows.append((UInt32(utc / 60), Int32((op * 100).rounded()), Int32((hi * 100).rounded()), Int32((lo * 100).rounded()),
                         Int32((cl * 100).rounded()), UInt32(max(0, tv)), UInt16(min(max(sp, 0), 65535))))
        }
        rows.sort { $0.0 < $1.0 }
        for r in rows where hst.minutes.last != r.0 { hst.append(r.0, r.1, r.2, r.3, r.4, r.5, r.6) }
        return hst
    }

    // MARK: BTHIST message from the EA (bridge v3.42)
    // {"source":"MT5","type":"BTHIST","t0":<UTC open of the first bar, s>,"p0":<close before the first bar, cents>,
    //  "seq":k,"of":n,"d":"g,o,h,l,c,v,s;..."} base 36, signed: g = M5 slots skipped before the bar, o = open - previous close,
    //  h = high - max(open, close), l = min(open, close) - low, c = close - open (cents), v = tick volume, s = spread (points).
    static func decodeBTHIST(_ m: [String: Any]) -> BTHistory? {
        guard let t0 = (m["t0"] as? NSNumber)?.doubleValue, let p0 = (m["p0"] as? NSNumber)?.intValue, let d = m["d"] as? String,
              t0.isFinite, t0 >= 0, t0 < 1e11, abs(p0) < 1_000_000_000 else { return nil }   // CRASH-FIX: Int(t0 / 60) traps on huge values
        var hst = BTHistory()
        var t = Int(t0 / 60) - 5
        var prevClose = p0
        func num(_ x: Substring) -> Int? { x.isEmpty ? 0 : Int(x, radix: 36) }
        for item in d.split(separator: ";") {
            let f = item.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 7, let g = num(f[0]), let o = num(f[1]), let h = num(f[2]), let l = num(f[3]), let c = num(f[4]),
                  let v = num(f[5]), let s = num(f[6]), g >= 0, h >= 0, l >= 0, v >= 0, s >= 0,
                  g < 10_000_000, h < 1_000_000_000, l < 1_000_000_000, v < 1_000_000_000, s < 1_000_000_000,
                  o.magnitude < 1_000_000_000, c.magnitude < 1_000_000_000 else { return nil }   // CRASH-FIX: no Int overflow below
            t += 5 * (1 + g)
            let op = prevClose + o, cl = op + c
            // CRASH-FIX: a malformed / hostile BTHIST message (the ntfy topic is public) used to trap in UInt32() / Int32(); reject it instead
            guard let tt = UInt32(exactly: t), let v32 = UInt32(exactly: v),
                  let op32 = Int32(exactly: op), let hi32 = Int32(exactly: max(op, cl) + h),
                  let lo32 = Int32(exactly: min(op, cl) - l), let cl32 = Int32(exactly: cl) else { return nil }
            hst.append(tt, op32, hi32, lo32, cl32, v32, UInt16(min(s, 65535)))
            prevClose = cl
        }
        return hst
    }

    /// Same packing as the EA (used by tests and by the Linux check of the decoder).
    func packBTHIST(from k0: Int, count n: Int) -> (t0: Int, p0: Int, d: String) {
        var parts: [String] = []
        var prevT = Int(minutes[k0]) - 5
        var prevC = k0 > 0 ? Int(c[k0 - 1]) : Int(o[k0])
        func b36(_ x: Int) -> String { x == 0 ? "" : String(x, radix: 36) }
        for k in k0..<min(count, k0 + n) {
            let t = Int(minutes[k])
            let op = Int(o[k]), cl = Int(c[k])
            parts.append([b36((t - prevT) / 5 - 1), b36(op - prevC), b36(Int(h[k]) - max(op, cl)), b36(min(op, cl) - Int(l[k])),
                          b36(cl - op), b36(Int(v[k])), b36(Int(s[k]))].joined(separator: ","))
            prevT = t; prevC = cl
        }
        return (Int(minutes[k0]) * 60, k0 > 0 ? Int(c[k0 - 1]) : Int(o[k0]), parts.joined(separator: ";"))
    }
}

/// File storage of the history (Application Support/Backtest/m5.xmb).
enum BacktestHistoryStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Backtest", isDirectory: true)
    }
    static var storeURL: URL { folder.appendingPathComponent("m5.xmb") }
    static var resultsURL: URL { folder.appendingPathComponent("results.json") }

    static func seed() -> BTHistory? {
        guard let url = Bundle.main.url(forResource: "xm_gold_m5_seed", withExtension: "bin"), let d = try? Data(contentsOf: url) else { return nil }
        return BTHistory.decode(d)
    }

    /// Store if present (it already contains the seed), else the bundled seed.
    static func load() -> BTHistory {
        if let d = try? Data(contentsOf: storeURL), let h = BTHistory.decode(d), h.count > 0 {
            // a newer bundled seed (app update with a fresh XM export) is merged in under the stored deltas
            if let s = seed(), s.lastOpen > h.lastOpen - 86400 * 30, s.count > 0 {
                var m = s
                m.merge(h)
                return m
            }
            return h
        }
        return seed() ?? BTHistory()
    }

    static func save(_ h: BTHistory) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? h.encode().write(to: storeURL, options: .atomic)
    }
}
