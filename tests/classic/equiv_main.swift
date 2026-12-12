import Foundation

// Old inline code (OldEngine, from git cb0fdd0) vs the 3.2.34 wrappers + ClassicRules (NewEngine), driven identically
// over real bars with randomized settings, locks, cooldowns, delays and previews. Every observable field and every
// alert / autoExecute call is compared after every call. Usage: equiv <xm_m5.csv> <histdata_m1.csv>
enum TestClock { static var date = Date(timeIntervalSince1970: 0) }

struct RNG { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func bool(_ pct: Int) -> Bool { int(100) < pct } }

protocol Eng: AnyObject {
    var hasLoadedRealHistory: Bool { get set }; var hasLoadedScalpHistory: Bool { get set }
    var candles: [GoldCandle] { get set }; var scalpCandles: [GoldCandle] { get set }
    var selectedTimeframeLabel: String { get set }; var selectedBarSeconds: Double { get set }
    var scalpTFLabel: String { get set }; var scalpBarSeconds: Double { get set }
    var h1TrendBias: String { get set }; var m30ConfirmBias: String { get set }; var scalp15Bias: String { get set }; var scalp5Bias: String { get set }
    var proH4Bias: Int { get set }
    var ruleH1Enabled: Bool { get set }; var ruleM15Enabled: Bool { get set }; var ruleEma20Enabled: Bool { get set }; var ruleEma50Enabled: Bool { get set }
    var ruleEma200Enabled: Bool { get set }; var ruleVwapEnabled: Bool { get set }; var ruleRsiEnabled: Bool { get set }; var ruleMacdEnabled: Bool { get set }
    var ruleAdxEnabled: Bool { get set }; var ruleBreakoutEnabled: Bool { get set }
    var disabledRules: Set<String> { get set }; var scalpCounterTrend: Bool { get set }; var signalConsensusPct: Int { get set }
    var normalPullbackOnly: Bool { get set }; var normalSessionOnly: Bool { get set }
    var bounceTP1: Double { get set }; var bounceTP2: Double { get set }
    var scalpMinVotes: Int { get set }; var scalpSmallMode: Bool { get set }; var scalpSmallSL: Double { get set }; var scalpSmallTP: Double { get set }
    var scalpSessionOnly: Bool { get set }; var evalPreviewOnly: Bool { get set }; var activeLockedSignal: String { get set }
    var calls: [String] { get set }; var gateBlocked: Bool { get set }
    func evaluateNormalSignals(livePrice: Double); func evaluateBounceSignals(livePrice: Double, silent: Bool); func evaluateScalpSignals(livePrice: Double)
    func snapshot() -> String
}
extension OldEngine: Eng {}
extension NewEngine: Eng {}

struct Settings {
    var dis: Set<String> = []; var flags = [Bool](repeating: true, count: 10); var pct = 65
    var b = ("SYNCING", "SYNCING", "SYNCING", "SYNCING", 0)
    var pull = true, sess = true, sSess = true, small = false, ctr = false, minV = 6, tp1 = 5.0, tp2 = 6.0, sSL = 4.0, sTP = 3.0
    static func random(_ r: inout RNG) -> Settings {
        var s = Settings()
        let biases = ["BULLISH", "BEARISH", "NEUTRAL", "SYNCING"]
        for id in ["b_ext", "b_rsi", "b_bb", "b_turn", "b_macd", "b_sweep", "b_level", "s_15", "s_5", "s_ema", "s_rsi", "s_macd", "s_break"] where r.bool(12) { s.dis.insert(id) }
        s.flags = (0..<10).map { _ in !r.bool(12) }
        s.pct = [50, 65, 80, 90, 100][r.int(5)]
        s.b = (biases[r.int(4)], biases[r.int(4)], biases[r.int(4)], biases[r.int(4)], r.int(3) - 1)
        s.pull = !r.bool(30); s.sess = !r.bool(40); s.sSess = !r.bool(40); s.small = r.bool(25); s.ctr = r.bool(15)
        s.minV = [3, 4, 5, 6, 7][r.int(5)]; s.tp1 = [3.0, 5.0, 7.5][r.int(3)]; s.tp2 = [6.0, 8.0][r.int(2)]
        s.sSL = [1.0, 4.0, 25.0][r.int(3)]; s.sTP = [1.0, 3.0, 25.0][r.int(3)]
        return s
    }
    func apply(_ x: Eng) {
        x.disabledRules = dis; x.ruleH1Enabled = flags[0]; x.ruleM15Enabled = flags[1]; x.ruleEma20Enabled = flags[2]; x.ruleEma50Enabled = flags[3]
        x.ruleEma200Enabled = flags[4]; x.ruleVwapEnabled = flags[5]; x.ruleRsiEnabled = flags[6]; x.ruleMacdEnabled = flags[7]
        x.ruleAdxEnabled = flags[8]; x.ruleBreakoutEnabled = flags[9]; x.signalConsensusPct = pct
        x.h1TrendBias = b.0; x.m30ConfirmBias = b.1; x.scalp15Bias = b.2; x.scalp5Bias = b.3; x.proH4Bias = b.4
        x.normalPullbackOnly = pull; x.normalSessionOnly = sess; x.scalpSessionOnly = sSess; x.scalpSmallMode = small
        x.scalpCounterTrend = ctr; x.scalpMinVotes = minV; x.bounceTP1 = tp1; x.bounceTP2 = tp2; x.scalpSmallSL = sSL; x.scalpSmallTP = sTP
    }
}

func run(_ name: String, _ bars: [GoldCandle], tf: Int, which: Int, seed: UInt64, stride: Int = 1) -> Int {
    let o = OldEngine(), n = NewEngine()
    let es: [Eng] = [o, n]
    var r = RNG(s: seed)
    let W = 320, sec = Double(tf * 60), label = tf == 1 ? "1M" : (tf == 60 ? "1H" : "\(tf)M")
    for x in es { x.selectedTimeframeLabel = label; x.selectedBarSeconds = sec; x.scalpTFLabel = label; x.scalpBarSeconds = sec }
    var calls = 0, diffs = 0, fires = 0
    var i = 40
    while i < bars.count - 1 {
        if r.bool(3) { let s = Settings.random(&r); for x in es { s.apply(x) } }
        let win = Array(bars[max(0, i - W + 1)...(i + 1)])
        let live: Double = r.bool(5) ? 0 : (r.bool(20) ? bars[i + 1].open + Double(r.int(200) - 100) / 100 : bars[i + 1].open)
        let delays: [Double] = [1, 20, 60, 200, 400, 4000]
        TestClock.date = Date(timeIntervalSince1970: bars[i].time.timeIntervalSince1970 + sec + delays[r.int(delays.count)])
        if !o.activeLockedSignal.isEmpty, r.bool(25) { for x in es { x.activeLockedSignal = "" } }
        let preview = r.bool(8), hist = !r.bool(2), gate = r.bool(2), silent = r.bool(50)
        for x in es {
            x.evalPreviewOnly = preview; x.hasLoadedRealHistory = hist; x.hasLoadedScalpHistory = hist; x.gateBlocked = gate
            switch which {
            case 0: x.candles = win; x.evaluateNormalSignals(livePrice: live)
            case 1: x.candles = win; x.evaluateBounceSignals(livePrice: live, silent: silent)
            default: x.scalpCandles = win; x.evaluateScalpSignals(livePrice: live)
            }
        }
        calls += 1
        fires += o.calls.filter { $0.hasPrefix("exec") }.count
        let a = o.snapshot(), b = n.snapshot()
        if a != b {
            diffs += 1
            if diffs <= 3 {
                let la = a.split(separator: "\n", omittingEmptySubsequences: false), lb = b.split(separator: "\n", omittingEmptySubsequences: false)
                for k in 0..<min(la.count, lb.count) where la[k] != lb[k] { print("  DIFF \(name) step \(i) field \(k):\n    old: \(la[k])\n    new: \(lb[k])") }
            }
        }
        for x in es { x.calls.removeAll() }
        i += stride
    }
    print("\(name): \(calls) calls, \(diffs) differences (old code made \(fires) autoExecute calls)")
    return diffs
}

let args = CommandLine.arguments
let xm = BarData.loadMT5(args[1]).bars
let m1 = args.count > 2 ? BarData.loadUTC(args[2]) : []   // HistData M1 is optional (CI has only the XM seed)
print("XM M5 bars \(xm.count) \(xm.first!.time) .. \(xm.last!.time); HistData M1 (spot) bars \(m1.count)")
var total = 0
let x15 = BarData.resample(xm, minutes: 15), x30 = BarData.resample(xm, minutes: 30)
for (tf, bars) in [(5, xm), (15, x15), (30, x30)] {
    total += run("Normal \(tf)M (XM)", bars, tf: tf, which: 0, seed: 11)
    total += run("Bounce \(tf)M (XM)", bars, tf: tf, which: 1, seed: 12)
}
total += run("Scalping 5M (XM)", xm, tf: 5, which: 2, seed: 13)
if !m1.isEmpty {
    total += run("Scalping 1M (HistData spot)", m1, tf: 1, which: 2, seed: 14, stride: 2)
    let h15 = BarData.resample(m1, minutes: 15)
    total += run("Normal 15M (HistData spot)", h15, tf: 15, which: 0, seed: 15)
    total += run("Bounce 15M (HistData spot)", h15, tf: 15, which: 1, seed: 16)
}
print(total == 0 ? "EQUIVALENCE: 0 differences" : "EQUIVALENCE FAILED: \(total) differing calls")
exit(total == 0 ? 0 : 1)
