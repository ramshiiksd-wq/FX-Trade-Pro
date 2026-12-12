import Foundation
// Linux driver for Sources/BacktestEngine.swift: runs the daily backtest table on the XM GOLD M5 export.
// Usage: bt <XM_GOLD_M5.csv> [table|grid|methods=a,b] [days]
let args = CommandLine.arguments
let (bars, pts) = BarData.loadMT5(args[1])
let mode = args.count > 2 ? args[2] : "table"
let market = BTMarket(m5: bars, spread: pts.map { $0 * 0.01 }, source: "XM GOLD")
let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd HH:mm"; fmt.timeZone = TimeZone(identifier: "UTC")
print("XM M5 bars \(bars.count) \(fmt.string(from: bars.first!.time)) .. \(fmt.string(from: bars.last!.time)) UTC, median spread $\(pts.sorted()[pts.count / 2] * 0.01)")

func pfs(_ s: BTStats) -> String { s.pf.isInfinite ? "inf" : String(format: "%.2f", s.pf) }
func line(_ s: BTStats) -> String { String(format: "%4d %5.1f%% PF %@ $%8.1f", s.trades, s.winPct, pfs(s), s.net) }

if mode == "table" {
    let days = args.count > 3 ? Int(args[3])! : 90
    var methods = BTMethod.allCases
    if args.count > 4 { methods = args[4].split(separator: ",").compactMap { BTMethod(rawValue: String($0)) } }
    let t0 = Date()
    let rows = BacktestEngine.runAll(market: market, settings: BTSettings(), methods: methods, maxDays: days)
    print(String(format: "runAll %d rows in %.1f s", rows.count, Date().timeIntervalSince(t0)))
    for r in rows {
        let cells = BTConfig.lookbacks.filter { $0 <= days }.map { L in "\(L)d: " + line(r.byLookback[L]!) + (r.byLookback[L]!.isGreen ? " G" : "  ") }
        print("\(r.method.padding(toLength: 15, withPad: " ", startingAt: 0)) \(BTConfig.tfLabel(r.tf).padding(toLength: 4, withPad: " ", startingAt: 0)) " + cells.suffix(2).joined(separator: " | ") + (r.note.isEmpty ? "" : " (\(r.note))"))
    }
} else if mode == "grid" {
    // choose defaults for the six new strategies: first 2/3 of the export to choose, last 1/3 to check
    let n = bars.count, cut = n * 2 / 3
    let which = args.count > 3 ? args[3].split(separator: ",").compactMap { NewStrategy(rawValue: String($0)) } : NewStrategy.allCases
    for st in which {
        let m = BTMethod.allCases.first { $0.newStrategy == st }!
        var p1s: [Double] = [st.defaults.p1], p2s: [Double] = [st.defaults.p2]
        switch st {
        case .rsiCross: p1s = [14]; p2s = [25, 30]
        case .volumeSpike: p1s = [1.8, 2.5]; p2s = [0.5, 0.7]
        case .momentum: p1s = [10, 20]; p2s = [0.3, 0.6]
        case .simpleBreakout: p1s = [20, 40]; p2s = [0]
        case .emaTrend: p1s = [20]; p2s = [50]
        case .ema9: p1s = [9]; p2s = [21]
        default: break      // 4.0.0 Backtest Picks: their own research (research/backtest-2026-12); this grid keeps their defaults
        }
        var results: [(String, Double, BTStats, BTStats)] = []
        for tf in [15, 30, 60] { for p1 in p1s { for p2 in p2s { for sl in [1.5, 2.5] { for rr in [1.5, 2.0, 3.0] { for sess in [true, false] {
            var s = BTSettings()
            var prm = st.defaults; prm.p1 = p1; prm.p2 = p2; prm.slATR = sl; prm.rr = rr; prm.sessionOnly = sess
            s.newParams[st] = prm
            let train = BacktestEngine.replay(m, tf: tf, market: market, settings: s, from: 2000, to: cut)
            let test = BacktestEngine.replay(m, tf: tf, market: market, settings: s, from: cut, to: n)
            var a = BTStats(), b = BTStats()
            for t in train { a.add(t.pnl) }; for t in test { b.add(t.pnl) }
            let key = "\(BTConfig.tfLabel(tf)) p1=\(p1) p2=\(p2) sl=\(sl) rr=\(rr) sess=\(sess)"
            results.append((key, min(a.pf, 5) * (a.trades >= 30 ? 1 : 0), a, b))
        } } } } } }
        results.sort { $0.1 > $1.1 }
        print("== \(st.title) (\(st.tag)) top 5 by train PF (>= 30 train trades)")
        for r in results.prefix(5) { print("  \(r.0)  train " + line(r.2) + "  test " + line(r.3)) }
    }
}
if mode == "trades" {
    let m = BTMethod(rawValue: args[3])!, tf = Int(args[4])!
    let endT = bars.last!.time.timeIntervalSince1970
    let from = BacktestEngine.index(market, atOrAfter: endT - 93 * 86400)
    for t in BacktestEngine.replay(m, tf: tf, market: market, settings: BTSettings(), from: from, to: bars.count) {
        print(fmt.string(from: Date(timeIntervalSince1970: t.entryTime)), t.side, String(format: "%.2f -> %.2f %@ %.2f", t.entry, t.exit, t.reason, t.pnl), fmt.string(from: Date(timeIntervalSince1970: t.exitTime)))
    }
}
if mode == "dump" {
    // same output format as tests/classic/classic_ref.py
    let m = BTMethod(rawValue: args[3])!, tf = Int(args[4])!, days = Double(args[5])!
    let from = BacktestEngine.index(market, atOrAfter: bars.last!.time.timeIntervalSince1970 - days * 86400)
    for t in BacktestEngine.replay(m, tf: tf, market: market, settings: BTSettings(), from: from, to: bars.count) {
        print(String(format: "%d %d %.6f %d %.6f %@", t.side, Int(t.entryTime), t.entry, Int(t.exitTime), t.exit, t.reason))
    }
}

// ---- compare: every method, the released rule ("old") vs "confirmed" (WATCHING -> CONFIRMED), last 90 / 30 days, + gate counts ----
// Usage: bt <csv> compare [days=90]. New six: old = original rules (fire on the trigger, no transition filter), confirmed = the 3.2.34 defaults.
// Existing methods: old = as released, confirmed = BTConfirmRunner ("Require confirmation" ON).
func maxDD(_ trades: [BTTrade]) -> Double {
    var eq = 0.0, peak = 0.0, dd = 0.0
    for t in trades.sorted(by: { $0.exitTime < $1.exitTime }) { eq += t.pnl; peak = max(peak, eq); dd = max(dd, peak - eq) }
    return dd
}
func stat(_ trades: [BTTrade]) -> BTStats { var s = BTStats(); for t in trades { s.add(t.pnl) }; return s }
func cell(_ tr: [BTTrade]) -> String { let s = stat(tr); return String(format: "%4d %5.1f%% PF %@ $%8.1f DD $%7.1f", s.trades, s.winPct, pfs(s), s.net, maxDD(tr)) }
/// The gate as the app applies it, replayed in time: a trade is blocked when the strategy's trailing 30 days (trades that had
/// closed before it opened) were not green (>= 10 trades, PF >= 1, net > 0).
func gateSplit(_ trades: [BTTrade], from: TimeInterval) -> (all: Int, blocked: Int, blockedNet: Double, allowedNet: Double) {
    var blocked = 0, bn = 0.0, an = 0.0, all = 0
    for t in trades where t.entryTime >= from {
        let win = trades.filter { $0.exitTime <= t.entryTime && $0.entryTime >= t.entryTime - 30 * 86400 }
        let green = stat(win).isGreen
        all += 1
        if green { an += t.pnl } else { blocked += 1; bn += t.pnl }
    }
    return (all, blocked, bn, an)
}
if mode == "compare" {
    let days = args.count > 3 ? Int(args[3])! : 90
    let endT = bars.last!.time.timeIntervalSince1970 + 300
    let from = BacktestEngine.index(market, atOrAfter: endT - Double(days + 33) * 86400)
    var jobs: [(BTMethod, Int)] = []
    for m in BTMethod.allCases where !m.runsInEA {
        var tfs: [Int]
        if let n = m.newStrategy { tfs = [n.defaults.defaultTF] }
        else if m == .normal || m == .bounce || m == .breakout { tfs = [5, 15, 30] }
        else if m == .smallTrend { tfs = [5, 15] }
        else { tfs = BTConfig.timeframes.filter { m.supports($0) && (m.pro == nil && m != .sniper && m != .scalp ? true : true) } ; if m == .scalp { tfs = [5] } else if m.pro != nil || m == .sniper { tfs = tfs.filter { m.supports($0) } } }
        for tf in tfs { jobs.append((m, tf)) }
    }
    var out = [String](repeating: "", count: jobs.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: jobs.count) { k in
        let (m, tf) = jobs[k]
        var oldS = BTSettings(), newS = BTSettings()
        if let n = m.newStrategy {
            var o = n.defaults; o.confirm = false; o.transitionOnly = false; oldS.newParams[n] = o
        } else { newS.requireConfirm = [m.rawValue] }
        let oldT = BacktestEngine.replay(m, tf: tf, market: market, settings: oldS, from: from, to: bars.count)
        let newT = BacktestEngine.replay(m, tf: tf, market: market, settings: newS, from: from, to: bars.count)
        var lines = ""
        for (label, tr) in [("old      ", oldT), ("confirmed", newT)] {
            let t90 = tr.filter { $0.entryTime >= endT - 90 * 86400 }, t30 = tr.filter { $0.entryTime >= endT - 30 * 86400 }
            let g30 = gateSplit(tr, from: endT - 30 * 86400), g90 = gateSplit(tr, from: endT - 90 * 86400)
            lines += "\(m.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0)) \(BTConfig.tfLabel(tf).padding(toLength: 3, withPad: " ", startingAt: 0)) \(label) 90d: \(cell(t90)) | 30d: \(cell(t30)) | gate blocks 30d \(g30.blocked)/\(g30.all) (blocked $\(Int(g30.blockedNet)), allowed $\(Int(g30.allowedNet))) 90d \(g90.blocked)/\(g90.all) (blocked $\(Int(g90.blockedNet)), allowed $\(Int(g90.allowedNet)))\n"
        }
        lock.lock(); out[k] = lines; lock.unlock()
    }
    for l in out { print(l, terminator: "") }
}

// ---- split: the six new strategies, 2/3 choose / 1/3 check, old vs confirmed, at their default settings ----
if mode == "split" {
    let n = bars.count, cut = n * 2 / 3
    var jobs: [NewStrategy] = NewStrategy.allCases
    var out = [String](repeating: "", count: jobs.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: jobs.count) { k in
        let st = jobs[k]
        let m = BTMethod.of(st), tf = st.defaults.defaultTF
        var lines = ""
        for confirmed in [false, true] {
            var s = BTSettings()
            var p = st.defaults
            if !confirmed { p.confirm = false; p.transitionOnly = false }
            s.newParams[st] = p
            let a = BacktestEngine.replay(m, tf: tf, market: market, settings: s, from: 2000, to: cut)
            let b = BacktestEngine.replay(m, tf: tf, market: market, settings: s, from: cut, to: n)
            lines += "\(st.title.padding(toLength: 16, withPad: " ", startingAt: 0)) \(BTConfig.tfLabel(tf)) \(confirmed ? "confirmed" : "old      ") choose: \(cell(a)) | check: \(cell(b))\n"
        }
        lock.lock(); out[k] = lines; lock.unlock()
    }
    for l in out { print(l, terminator: "") }
}

// ---- conflicts: confirmed AND backtest-passed signals of different methods on one timeframe pointing in opposite directions ----
// A signal counts as open for 6 candles of its timeframe (SignalBoard.windowBars). The later one is the "conflict" (live: skipped and
// logged "conflict"); the earlier one may already have been sent. Usage: bt <csv> conflicts. Variants: "released" = new six confirmed,
// existing methods as released; "all confirmed" = every method with Require confirmation ON.
if mode == "conflicts" {
    let endT = bars.last!.time.timeIntervalSince1970 + 300
    let from = BacktestEngine.index(market, atOrAfter: endT - 123 * 86400)
    var jobs: [(BTMethod, Int)] = []
    for m in BTMethod.allCases where !m.runsInEA {
        if let n = m.newStrategy { jobs.append((m, n.defaults.defaultTF)) }
        else if m == .normal || m == .bounce || m == .breakout { for tf in [5, 15, 30] { jobs.append((m, tf)) } }
        else if m == .smallTrend { for tf in [5, 15] { jobs.append((m, tf)) } }
        else if m == .scalp || m == .sniper { jobs.append((m, 5)) }
        else if let p = m.pro { jobs.append((m, p.timeframe == "M15" ? 15 : 5)) }
    }
    struct Sig { let m: BTMethod; let tf: Int; let side: Int; let t: TimeInterval; let pnl: Double; let passed: Bool }
    var results = [[Sig]](repeating: [], count: jobs.count * 2)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: jobs.count * 2) { idx in
        let (m, tf) = jobs[idx / 2]
        let allConfirmed = idx % 2 == 1
        var s = BTSettings()
        if allConfirmed && m.newStrategy == nil { s.requireConfirm = [m.rawValue] }
        let tr = BacktestEngine.replay(m, tf: tf, market: market, settings: s, from: from, to: bars.count)
        var sigs: [Sig] = []
        for t in tr where t.entryTime >= endT - 90 * 86400 {
            let win = tr.filter { $0.exitTime <= t.entryTime && $0.entryTime >= t.entryTime - 30 * 86400 }
            sigs.append(Sig(m: m, tf: tf, side: t.side, t: t.entryTime, pnl: t.pnl, passed: stat(win).isGreen))
        }
        lock.lock(); results[idx] = sigs; lock.unlock()
    }
    for (label, parity) in [("released rules (new six confirmed)", 0), ("all methods confirmed", 1)] {
        var sigs: [Sig] = []
        for (k, r) in results.enumerated() where k % 2 == parity { sigs += r }   // even = released rules, odd = every method confirmed
        for (name, onlyPassed) in [("passed backtest gate only", true), ("regardless of gate", false)] {
            for days in [30, 90] {
                var conflictTrades = 0, firsts = Set<String>(), net = 0.0
                let win = sigs.filter { $0.t >= endT - Double(days) * 86400 && (!onlyPassed || $0.passed) }
                for t in win {
                    let partners = win.filter { $0.m != t.m && $0.tf == t.tf && $0.side == -t.side && $0.t <= t.t && t.t - $0.t <= Double(t.tf) * 60 * 6 }
                    if !partners.isEmpty {
                        conflictTrades += 1; net += t.pnl
                        for p in partners { firsts.insert("\(p.m.rawValue)|\(p.tf)|\(Int(p.t))") }
                    }
                }
                print("\(label) · \(name) · last \(days)d: \(win.count) signals, \(conflictTrades) later signals in conflict (skipped), \(firsts.count) earlier partner signals, net of the skipped later ones $\(Int(net))")
            }
        }
    }
}
