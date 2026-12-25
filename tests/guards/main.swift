import Foundation
// 4.16.0: limit fills, 4H trend guard, news calendar, signal log results.
var fails = 0
func check(_ ok: Bool, _ s: String) { if !ok { fails += 1; print("FAIL: " + s) } else { print("ok: " + s) } }
let t0: TimeInterval = 1_798_000_200 - 1_798_000_200.truncatingRemainder(dividingBy: 14400)
func bar(_ k: Int, _ o: Double, _ h: Double, _ l: Double, _ c: Double, _ sec: Double = 900) -> GoldCandle {
    GoldCandle(time: Date(timeIntervalSince1970: t0 + Double(k) * sec), open: o, high: h, low: l, close: c, volume: 1)
}
func limitSetup(side: Int, entry: Double, risk: Double, close: Double) -> LockedSetup {
    var m = ConfirmMemory()
    let t = PendingTrigger(side: side, barOpen: t0, close: entry, riskDist: risk, tpDist: 2 * risk, kind: "limit")
    _ = Confirmation.step(&m, bars: [bar(-2, close, close, close, close), bar(-1, close, close, close, close), bar(0, close, close + 0.1, close - 0.1, close)], barSec: 900, key: "k", expirySec: 86400, newTrigger: t)
    return m.setup!
}
// SELL limit 100, SL 103, TP 94, price 98 at the signal
let s = limitSetup(side: -1, entry: 100, risk: 3, close: 98)
check(s.limit == true && s.sl == 103 && s.tp == 94, "limit setup has its levels")
check(SetupLock.resolve(s, bars: [bar(1, 98, 98.5, 93, 93.5)]).status == "not filled", "price runs away without a fill: NOT a TP (the old bug)")
check(SetupLock.resolve(s, bars: [bar(1, 98, 99, 97, 98)]).active, "waiting for the fill")
check(SetupLock.resolve(s, bars: [bar(1, 98, 100.5, 97, 98), bar(2, 98, 98, 93, 94)]).status == "TP hit", "filled, then TP")
check(SetupLock.resolve(s, bars: [bar(1, 98, 100.5, 93, 94)]).active, "fill candle: its TP side does not count")
check(SetupLock.resolve(s, bars: [bar(1, 98, 104, 97, 103)]).status == "SL hit", "fill candle through the stop = SL")
check(SetupLock.resolve(s, bars: (1...18).map { bar($0, 98, 99, 97, 98) }).status == "not filled", "4 hours without a fill = not filled")
let b = limitSetup(side: 1, entry: 100, risk: 3, close: 102)
check(SetupLock.resolve(b, bars: [bar(1, 102, 107, 101, 106)]).status == "not filled", "BUY side: same rule")
var mk = s; mk.limit = nil
check(SetupLock.resolve(mk, bars: [bar(1, 98, 98.5, 93, 93.5)]).status == "TP hit", "market setups unchanged")
// saved memory from the old version still loads
let old = "{\"key\":\"a|5\",\"side\":1,\"entry\":1,\"sl\":0.5,\"tp\":2,\"signalOpen\":1,\"barSec\":300,\"expiresAt\":9,\"reason\":\"x\",\"status\":\"active\",\"resumeOpen\":0}"
check((try? JSONDecoder().decode(LockedSetup.self, from: old.data(using: .utf8)!)) != nil, "old saved setups still load")
// near-TP lock: BUY 100, SL 95, TP 110 (90% = 109, lock at 105)
var q = LockedSetup(key: "k", side: 1, entry: 100, sl: 95, tp: 110, signalOpen: t0, barSec: 900, expiresAt: t0 + 86400, reason: "")
let miss = [bar(1, 100, 109.2, 100, 108), bar(2, 108, 108, 94, 94.5)]
check(SetupLock.resolve(q, bars: miss).status == "SL hit", "near miss without the lock = SL")
SetupLock.nearTPLock = true
check(SetupLock.resolve(q, bars: miss).status == "profit lock" && SetupLock.resolve(q, bars: miss).resultAmount == 5, "near miss with the lock = +50%")
check(SetupLock.resolve(q, bars: [bar(1, 100, 109.2, 104, 108), bar(2, 108, 111, 106, 110)]).status == "TP hit", "lock still lets TP run")
check(SetupLock.resolve(q, bars: [bar(1, 100, 108, 100, 101), bar(2, 101, 101, 94, 95)]).status == "SL hit", "80% of the way is not a near miss")
q.side = -1; q.sl = 105; q.tp = 90
check(SetupLock.resolve(q, bars: [bar(1, 100, 100, 90.8, 92), bar(2, 92, 106, 92, 105)]).status == "profit lock", "SELL side")
// 4.20.0 Early lock: 50% = 105, SL then at 102.5
q.side = 1; q.sl = 95; q.tp = 110; SetupLock.nearTPLock = false
let turn = [bar(1, 100, 105, 100, 104), bar(2, 104, 104, 94, 95)]
check(SetupLock.resolve(q, bars: turn).status == "SL hit" && SetupLock.next(keep: 0) == nil, "early lock OFF = SL")
SetupLock.earlyOn = true; SetupLock.earlySince = 0; SetupLock.earlyUntil = .infinity
let e1 = SetupLock.resolve(q, bars: turn)
check(e1.status == "profit lock" && e1.resultAmount == 2.5, "early lock 50% -> +25%")
check(SetupLock.resolve(q, bars: [bar(1, 100, 104.9, 100, 104), bar(2, 104, 104, 94, 95)]).status == "SL hit", "49% does not lock")
let going = SetupLock.resolve(q, bars: [bar(1, 100, 105, 100, 104)])
check(going.active && going.locked == 0.25 && SetupLock.next(keep: 0)?.at == 0.5 && SetupLock.next(keep: 0.25) == nil, "open trade shows its locked SL")
check(SetupLock.resolve(going, bars: turn).resultAmount == 2.5, "resolving again gives the same result")
SetupLock.earlyRise = true
check(abs((SetupLock.resolve(q, bars: [bar(1, 100, 107.1, 103, 107), bar(2, 107, 107, 94, 95)]).resultAmount ?? 0) - 4.5) < 1e-6, "rising: 71% -> +45%")
check(abs((SetupLock.next(keep: 0.25)?.at ?? 0) - 0.6) < 1e-6, "rising: next step at 60%")
SetupLock.nearTPLock = true
check(abs(SetupLock.keep(0.92, 1) - 0.65) < 1e-6 && abs(SetupLock.keep(0.5, 1) - 0.25) < 1e-6, "rising above the near-TP lock")
SetupLock.earlyRise = false; check(SetupLock.keep(0.92, 1) == 0.5 && SetupLock.next(keep: 0.25)?.at == 0.9, "both locks: the higher SL wins")
SetupLock.earlyAt = 1; check(SetupLock.keep(0.89, 1) == 0, "100% = no early lock"); SetupLock.earlyAt = 0.25; check(SetupLock.keep(0.25, 1) == 0.125, "25% -> +12.5%"); SetupLock.earlyAt = 0.5
SetupLock.nearTPLock = false; SetupLock.earlySince = t0 + 86400 * 9; check(SetupLock.resolve(q, bars: turn).status == "SL hit", "candles before the switch do not count")
q.side = -1; q.sl = 105; q.tp = 90; SetupLock.earlySince = 0
check(SetupLock.resolve(q, bars: [bar(1, 100, 100, 95, 96), bar(2, 96, 106, 96, 105)]).resultAmount == 2.5, "early lock SELL side")
SetupLock.earlyOn = false; SetupLock.earlySince = .infinity; SetupLock.earlyUntil = 0
SetupLock.nearTPLock = false
// trend guard
let up = (0..<120).map { bar($0, 100 + Double($0), 101 + Double($0), 99 + Double($0), 100.5 + Double($0), 14400) }
let now = t0 + 120 * 14400 + 60
let g = TrendGuard(); g.update(up, now: now)
check(g.current(now: now) == 1, "4H trend up")
check(g.block(isBuy: false, tag: "9", timeframe: "15M", now: now) != nil, "SELL against it blocked")
check(g.block(isBuy: true, tag: "9", timeframe: "15M", now: now) == nil, "BUY with it allowed")
check(g.block(isBuy: false, tag: "Z", timeframe: "15M", now: now) == nil && g.block(isBuy: false, tag: "6", timeframe: "4H", now: now) == nil, "exempt methods and 4H allowed")
check(TrendGuard().block(isBuy: false, tag: "9", timeframe: "15M", now: now) == nil, "unknown trend never blocks")
check(TrendGuard.bias(up, now: t0 + 119.5 * 14400).close == t0 + 119 * 14400, "a forming 4H candle is ignored")
check(TestedEdge.grade("trendMove", 60) == .good && TestedEdge.grade("srBounce", 5) == .loses && TestedEdge.grade("breakRetest", 15) == .loses, "grades")
check(TestedEdge.grade("breakRetest", 15, wide: true) == .good && TestedEdge.grade("srBounce", 30, wide: true) == .loses && TestedEdge.grade("srBounce", 30) == .loses
      && TestedEdge.grade("goldRBreakout", 60) == .good && TestedEdge.wideTable["goldRBreakout|60"] == nil, "4.17.0 wide grades")
check(RSSParser.parse(Data("<rss><channel><item><title>Gold dips</title><link>l</link><pubDate>2026-12-21 22:05:08</pubDate></item></channel></rss>".utf8), source: "x").first?.time == 1797890708,
      "4.17.0: the Investing.com date is read as UTC")
do {   // 4.17.0 Wide SL / TP
    var w = PendingTrigger(side: 1, barOpen: 0, close: 100, riskDist: 8, tpDist: 12, kind: "limit")
    w.widen(); w.widen()
    check(w.riskDist == 16 && w.tpDist == 48 && w.wide == true, "wide: SL 2x, TP 3x the new SL, applied once")
    let c = GoldCandle(time: Date(timeIntervalSince1970: 0), open: 105, high: 106, low: 104, close: 105, volume: 1)
    var a = ConfirmMemory(), b = ConfirmMemory()
    let n = PendingTrigger(side: 1, barOpen: 0, close: 100, riskDist: 8, tpDist: 12, kind: "limit")
    _ = Confirmation.step(&a, bars: [c], barSec: 300, key: "k", expirySec: 86400, newTrigger: n)
    _ = Confirmation.step(&b, bars: [c], barSec: 300, key: "k", expirySec: 86400, newTrigger: w)
    check(a.setup?.sl == 92 && a.setup?.tp == 112 && a.setup?.wide != true, "normal levels unchanged")
    check(b.setup?.sl == 84 && b.setup?.tp == 148 && b.setup?.wide == true, "wide levels in the setup")
    check(a.setup?.cancelPx == b.setup?.cancelPx, "wide: the unfilled limit is cancelled at the same price")
    check(SourceGuard.consistent(a, bars: [c]), "FVG 50%: a limit setup is kept (entry is not the candle close)")
    var m = a; m.setup?.limit = nil
    check(!SourceGuard.consistent(m, bars: [c]), "a market setup from other prices is still dropped")
    let js = String(data: try! JSONEncoder().encode(a.setup!), encoding: .utf8)!
    check((try? JSONDecoder().decode(LockedSetup.self, from: Data(js.utf8))) != nil && !js.contains("wide"), "setups saved by older versions still load")
    check(WideSL.expiry(tf: 5) <= 400 * 300 && WideSL.expiry(tf: 15) <= 400 * 900 && WideSL.expiry(tf: 30) <= 400 * 1800, "wide setups end inside the stored candles")
}
// method rules
let flat = (0..<260).map { bar($0, 100, 101, 99, 100 + ($0 % 2 == 0 ? 0.2 : -0.2)) }, tEnd = t0 + 260 * 900
check(MethodRules.state(flat)!.adx < 25 && abs(MethodRules.state(flat)!.vol - 1) < 0.05, "flat market: low ADX, normal movement")
let run = (0..<260).map { bar($0, 100 + Double($0), 101.5 + Double($0), 99.5 + Double($0), 101 + Double($0)) }
check(MethodRules.state(run)!.adx > 60, "one-way run: high ADX")
let mr = MethodRules()
check(mr.block(isBuy: true, tag: "H", timeframe: "30M", now: tEnd) == nil, "no candles yet: never blocks")
mr.update([30: (0..<260).map { bar($0, 100 + Double($0), 101.5 + Double($0), 99.5 + Double($0), 101 + Double($0), 1800) }, 60: (0..<260).map { bar($0, 100 + Double($0), 101.5 + Double($0), 99.5 + Double($0), 101 + Double($0), 3600) }])
check(mr.block(isBuy: true, tag: "H", timeframe: "30M", now: t0 + 260 * 1800) != nil, "Breakout 30M blocked in a strong run")
check(mr.block(isBuy: true, tag: "8", timeframe: "1H", now: t0 + 260 * 3600) == nil, "Inside-Bar 1H allowed in a strong trend")
check(mr.block(isBuy: false, tag: "M", timeframe: "60M", now: t0 + 260 * 3600) != nil && mr.block(isBuy: true, tag: "M", timeframe: "1H", now: t0 + 260 * 3600) == nil, "Momentum 1H needs the 1H trend")
check(mr.block(isBuy: true, tag: "H", timeframe: "30M", now: t0 + 300 * 1800) == nil, "old candles never block")
check(MethodRules.minutes("M15") == 15 && MethodRules.minutes("15M") == 15 && MethodRules.minutes("4H") == 240, "timeframe names")
// news
let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Dubai"); f.dateFormat = "yyyy-MM-dd HH:mm"
let ev = NewsCalendar.upcoming(now: 1_797_900_000 > 0 ? f.date(from: "2026-12-22 01:30")!.timeIntervalSince1970 : 0, max: 50)
check(f.string(from: Date(timeIntervalSince1970: ev[0].time)) == "2026-12-23 17:30" && ev[0].kind == .pce, "PCE Dec 23 17:30 Dubai")
check(ev.contains { $0.kind == .nfp && f.string(from: Date(timeIntervalSince1970: $0.time)) == "2027-01-08 17:30" }, "NFP Jan 8 17:30 Dubai (winter)")
check(ev.contains { $0.kind == .fomc && f.string(from: Date(timeIntervalSince1970: $0.time)) == "2027-06-09 22:00" }, "FOMC Jun 9 22:00 Dubai (summer)")
print("EA text:", NewsCalendar.payload(now: ev[0].time - 100, kinds: [.nfp, .cpi]))
let p = NewsCalendar.plan(price: 3616, dist: 5, sl: 8, rr: 2)
check(p == NewsCalendar.Plan(buy: 3621, buySL: 3613, buyTP: 3637, sell: 3611, sellSL: 3619, sellTP: 3595), "two-sided levels")
// 4.18.0 smaller releases, 15-minute alert
let mn = MinorNews.all.map { "\($0.title) " + f.string(from: Date(timeIntervalSince1970: $0.time)) }
check(mn.contains("Producer prices (PPI) 2027-01-14 17:30") && mn.contains("ISM manufacturing 2027-01-05 19:00") && mn.contains("ISM services 2027-07-06 18:00") && mn.contains("Retail sales 2027-08-16 16:30"), "small releases in Dubai time")
check(mn.first == "Weekly jobless claims 2026-12-24 17:30" && mn.contains("Weekly jobless claims 2027-11-24 17:30") && mn.contains("Weekly jobless claims 2027-11-10 17:30") && !mn.contains("Weekly jobless claims 2027-11-25 17:30"), "claims on Thursday, Wednesday in holiday weeks")
check(NewsLabel.topics(of: "Houthi drones hit a tanker in the Red Sea") == ["WAR"] && NewsLabel.topics(of: "Saudi Arabia hosts Middle East talks") == ["WAR"], "Middle East words")
// headlines
let rss = "<?xml version=\"1.0\"?><rss><channel><title>Feed</title><item><title><![CDATA[Gold slides below $3,650 as Fed hike bets support USD]]></title><link>https://x.y/a</link><pubDate>Mon, 21 Dec 2026 04:44:27 GMT</pubDate></item><item><title>Bad date</title><link>b</link><pubDate>x</pubDate></item></channel></rss>"
let hs = RSSParser.parse(rss.data(using: .utf8)!, source: "FXStreet")
check(hs.count == 1 && hs[0].link == "https://x.y/a" && f.string(from: Date(timeIntervalSince1970: hs[0].time)) == "2026-12-21 08:44", "RSS item read, Dubai time right")
check(NewsLabel.push(hs[0].title) == .down && NewsLabel.topics(of: hs[0].title) == ["FED", "DOLLAR", "GOLD"], "labels: down, FED DOLLAR GOLD")
check(NewsLabel.topics(of: "Warsh speaks on optimism") == ["FED"], "whole words only (war / ism)")
check(NewsLabel.topics(of: "Trump's new tariffs on China") == ["TRUMP", "TARIFF"] && NewsLabel.push("Trump's new tariffs on China") == .up, "Trump tariffs: often up")
check(NewsLabel.push("Missile attack fears ease on ceasefire") == .unclear, "mixed words = unclear")
// signal log: a SENT order gets its result from closed candles
let j = SignalJournal()
let n0 = Date().timeIntervalSince1970
j.record(source: "Analyze Trade", method: "X", tf: "15M", side: "SELL", entry: 100, sl: 103, tp: 94, status: "SENT", reason: "order sent to MT5")
j.record(source: "Analyze Trade", method: "Y", tf: "15M", side: "SELL", entry: 100, sl: 103, tp: 94, status: "SENT", reason: "LIMIT order sent to MT5")
func m5(_ k: Int, _ h: Double, _ l: Double) -> GoldCandle { GoldCandle(time: Date(timeIntervalSince1970: n0 + Double(k) * 300), open: l, high: h, low: l, close: l, volume: 1) }
j.candles([m5(-1, 98, 97), m5(1, 98, 97), m5(2, 97, 93)], now: n0 + 9999)
let csv = j.csv().split(separator: "\n").map(String.init)
check(csv.contains { $0.contains(",X,") && $0.contains(",TP,") }, "SENT order: TP found from candles")
check(csv.contains { $0.contains(",Y,") && $0.contains(",OPEN,") }, "SENT limit order without a fill stays open, no false TP")
print(fails == 0 ? "GUARD TESTS: all passed" : "GUARD TESTS: \(fails) FAILED"); exit(fails == 0 ? 0 : 1)
