import Foundation

// 4.16.0 NEWS (pure: no UI, no network, no orders). Official release dates, checked 2026-12-21:
//   NFP and CPI: bls.gov release schedules (8:30 New York) · FOMC: federalreserve.gov calendar (statement 14:00 New York; 2027 dates are
//   tentative until the meeting before) · PCE + GDP: bea.gov (only the next release was listed).
//   4.18.0: PPI bls.gov, retail sales census.gov, ISM ismworld.org, weekly jobless claims Thursdays (US holiday Thursdays: Wednesday).
// Dates can move (e.g. a government shutdown): check the official site in the week of the release.
enum NewsKind: String, CaseIterable, Identifiable {
    case nfp = "NFP", cpi = "CPI", fomc = "FOMC", pce = "PCE"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nfp: return "US jobs report (NFP)"
        case .cpi: return "US inflation (CPI)"
        case .fomc: return "Fed decision (FOMC)"
        case .pce: return "US PCE inflation + GDP"
        }
    }
    /// Gold M5, Jul 2025 - Nov 2026: number of releases, median high-low of the first 5 minutes and of the first hour ($).
    var history: (n: Int, first5: Double, hour: Double)? {
        switch self {
        case .nfp: return (15, 29.7, 42.6)
        case .cpi: return (16, 29.7, 37.3)
        case .fomc: return (11, 23.5, 52.0)
        case .pce: return nil
        }
    }
    /// The $5 / $8 / 2R two-sided test with $3.00 cost per trade: profit factor and net $ per 1 oz.
    var test: (pf: Double, net: Double, n: Int)? {
        switch self {
        case .nfp: return (4.73, 123, 15)
        case .cpi: return (1.97, 64, 16)
        case .fomc: return (0.51, -38, 10)
        case .pce: return nil
        }
    }
    /// What usually pushes gold which way. Often, not always: the first move can reverse within minutes.
    var goldUp: String {
        switch self {
        case .nfp: return "Fewer jobs or higher unemployment than forecast"
        case .cpi, .pce: return "Inflation lower than forecast"
        case .fomc: return "Rate cut, or a softer message than expected"
        }
    }
    var goldDown: String {
        switch self {
        case .nfp: return "More jobs or faster wages than forecast"
        case .cpi, .pce: return "Inflation higher than forecast"
        case .fomc: return "Rate hike, or a tougher message than expected"
        }
    }
}

struct NewsEvent: Identifiable, Equatable {
    let kind: NewsKind
    let time: TimeInterval
    var id: String { "\(kind.rawValue)|\(Int(time))" }
}

enum NewsCalendar {
    static let dates: [NewsKind: [String]] = [
        .nfp: ["2027-01-08", "2027-02-05", "2027-03-05", "2027-04-02", "2027-05-07", "2027-06-04", "2027-07-02", "2027-08-06", "2027-09-03",
               "2027-10-08", "2027-11-05", "2027-12-03"],
        .cpi: ["2027-01-13", "2027-02-11", "2027-03-10", "2027-04-13", "2027-05-12", "2027-06-10", "2027-07-14", "2027-08-11", "2027-09-14",
               "2027-10-14", "2027-11-10", "2027-12-10"],
        .fomc: ["2027-01-27", "2027-03-17", "2027-04-28", "2027-06-09", "2027-07-28", "2027-09-15", "2027-10-27", "2027-11-17"],
        .pce: ["2026-12-23"]
    ]
    static let all: [NewsEvent] = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        var out: [NewsEvent] = []
        for (k, ds) in dates {
            for d in ds {
                let p = d.split(separator: "-").compactMap { Int($0) }
                var c = DateComponents()
                c.year = p[0]; c.month = p[1]; c.day = p[2]
                c.hour = k == .fomc ? 14 : 8; c.minute = k == .fomc ? 0 : 30
                if let t = cal.date(from: c) { out.append(NewsEvent(kind: k, time: t.timeIntervalSince1970)) }
            }
        }
        return out.sorted { $0.time < $1.time }
    }()
    /// Next events (one that started less than 15 minutes ago still counts as "now").
    static func upcoming(now: TimeInterval, kinds: Set<NewsKind> = Set(NewsKind.allCases), max n: Int = 6) -> [NewsEvent] {
        Array(all.filter { $0.time + 900 > now && kinds.contains($0.kind) }.prefix(n))
    }
    /// For the EA: "epoch|NFP;epoch|CPI" (next 3 of the switched-ON kinds).
    static func payload(now: TimeInterval, kinds: Set<NewsKind>) -> String {
        upcoming(now: now, kinds: kinds, max: 3).map { "\(Int($0.time))|\($0.kind.rawValue)" }.joined(separator: ";")
    }
    struct Plan: Equatable { let buy, buySL, buyTP, sell, sellSL, sellTP: Double }
    static func plan(price: Double, dist: Double, sl: Double, rr: Double) -> Plan {
        Plan(buy: price + dist, buySL: price + dist - sl, buyTP: price + dist + sl * rr,
             sell: price - dist, sellSL: price - dist + sl, sellTP: price - dist - sl * rr)
    }
    static func countdown(_ s: TimeInterval) -> String {
        if s <= 0 { return "OUT NOW" }
        let t = Int(s), d = t / 86400, h = t % 86400 / 3600, m = t % 3600 / 60
        if d > 0 { return String(format: "%dd %02d:%02d:%02d", d, h, m, t % 60) }
        return s < 60 ? String(format: "%05.2f s", s) : String(format: "%02d:%02d:%02d", h, m, t % 60)
    }
}

/// 4.18.0: smaller US releases, for reading only: no orders, no alerts, never sent to the EA.
struct MinorNews: Identifiable {
    let title: String, time: TimeInterval
    var id: String { "\(title)|\(Int(time))" }
    static let dates: [(String, Int, Int, [String])] = [
        ("Producer prices (PPI)", 8, 30, ["2027-01-14", "2027-02-12", "2027-03-12", "2027-04-14", "2027-05-13", "2027-06-11", "2027-07-15", "2027-08-10", "2027-09-10", "2027-10-15",
                                          "2027-11-12", "2027-12-15"]),
        ("Retail sales", 8, 30, ["2027-01-15", "2027-02-17", "2027-03-16", "2027-04-16", "2027-05-14", "2027-06-16", "2027-07-16", "2027-08-16", "2027-09-16", "2027-10-15", "2027-11-16",
                                 "2027-12-15"]),
        ("ISM manufacturing", 10, 0, ["2027-01-05", "2027-02-01", "2027-03-01", "2027-04-01", "2027-05-03", "2027-06-01", "2027-07-01", "2027-08-02", "2027-09-01", "2027-10-01",
                                      "2027-11-01", "2027-12-01"]),
        ("ISM services", 10, 0, ["2027-01-07", "2027-02-03", "2027-03-03", "2027-04-05", "2027-05-05", "2027-06-03", "2027-07-06", "2027-08-04", "2027-09-03", "2027-10-05", "2027-11-03",
                                 "2027-12-03"])
    ]
    static let all: [MinorNews] = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ d: String, _ h: Int, _ m: Int) -> Date? {
            let p = d.split(separator: "-").compactMap { Int($0) }
            var c = DateComponents(); c.year = p[0]; c.month = p[1]; c.day = p[2]; c.hour = h; c.minute = m
            return cal.date(from: c)
        }
        var out: [MinorNews] = []
        for (t, h, m, ds) in dates { for d in ds { if let x = at(d, h, m) { out.append(MinorNews(title: t, time: x.timeIntervalSince1970)) } } }
        // Veterans Day and Thanksgiving 2027 are Thursdays: the claims come on Wednesday
        let holidays = [at("2027-11-11", 8, 30), at("2027-11-25", 8, 30)].compactMap { $0 }
        if var d = at("2026-12-24", 8, 30), let end = at("2027-12-31", 0, 0) {
            while d < end {
                let day = holidays.contains(d) ? cal.date(byAdding: .day, value: -1, to: d)! : d
                out.append(MinorNews(title: "Weekly jobless claims", time: day.timeIntervalSince1970))
                d = cal.date(byAdding: .day, value: 7, to: d)!
            }
        }
        return out.sorted { $0.time < $1.time }
    }()
    static func upcoming(now: TimeInterval, max n: Int = 6) -> [MinorNews] { Array(all.filter { $0.time + 900 > now }.prefix(n)) }
}
