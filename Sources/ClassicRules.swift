import Foundation

// 3.2.34: the Normal, Bounce and Scalping signal rules as PURE functions (no UI, no network, no clock, no state).
// The live engine (evaluateNormalSignals / evaluateBounceSignals / evaluateScalpSignals in XAUGoldProApp.swift) now
// gathers its inputs, calls these functions and applies the result exactly as the old inline code did; the daily
// backtest calls the same functions on history. Lines are the old inline code moved here: same thresholds, same
// order, same text. tests/classic proves 0 differences against the old inline functions (from commit cb0fdd0) and
// against the Python references in tests/classic/*_ref.py.

/// A signal that is locked (shown until its SL / TP / max age): `activeLockedSignal` + the locked levels.
struct ClassicLockView {
    var signal: String
    var timeframe: String
    var entry: Double
    var sl: Double
    var tp1: Double
    var tp2: Double
}

/// Per-strategy memory the old code read (cooldown, last alert price, last signalled bar).
struct ClassicMemory {
    var lastAlertTimestamp: TimeInterval
    var lastAlertPrice: Double
    var lastBarStamp: TimeInterval
}

/// Everything the old inline code wrote to the engine. `nil` from a rule = the old code returned before writing anything.
struct ClassicResult {
    var sessionBadge = ""
    var buys = 0
    var sells = 0
    var enabledTotal = 0
    var needed = 0
    var votes: [IndicatorVote] = []
    var locked = false              // a locked signal is on screen (the old early return)
    var signalTimeframe = ""        // activeSignalTimeframe after the call
    var setupBias = ""              // liveSetupBias (unchanged when locked)
    var entry = 0.0                 // liveEntry / liveSL / liveTP1 / liveTP2
    var sl = 0.0
    var tp1 = 0.0
    var tp2 = 0.0
    var signal = ""                 // overallSignal
    var plan = ""                   // tradePlanText
    var direction = "WAIT"          // BUY / SELL / WAIT
    var entryRef = 0.0
    var barStamp: TimeInterval = 0
    var fire = false                // the old code would lock the signal, alert and call autoExecute now
}

struct NormalRuleFlags {
    var h1: Bool
    var m15: Bool
    var ema20: Bool
    var ema50: Bool
    var ema200: Bool
    var vwap: Bool
    var rsi: Bool
    var macd: Bool
    var adx: Bool
    var breakout: Bool
}

enum ClassicRules {
    typealias M = GoldMath

    // MARK: Normal (was RealtimeGoldEngine.evaluateNormalSignals, after its hasLoadedRealHistory guard)
    static func normal(closed closedCandles: [GoldCandle], livePrice: Double, tfLabel: String, barSeconds: Double, now: Date,
                       flags: NormalRuleFlags, consensusPct signalConsensusPct: Int, pullbackOnly normalPullbackOnly: Bool,
                       sessionOnly normalSessionOnly: Bool, h1TrendBias: String, m30ConfirmBias: String, proH4Bias: Int,
                       lock: ClassicLockView?, memory: ClassicMemory, previewOnly: Bool) -> ClassicResult? {
        let closes = closedCandles.map(\.close)
        guard closes.count >= 205, let closedPrice = closes.last else { return nil }
        var r = ClassicResult()

        let ema20 = M.ema(closes, period: 20)
        let ema50 = M.ema(closes, period: 50)
        let ema200 = M.ema(closes, period: 200)
        let rsi = M.rsi(closes, period: 14)
        let macdLine = zip(M.emaSeries(closes, period: 12), M.emaSeries(closes, period: 26)).map { $0 - $1 }
        let signalLine = M.emaSeries(macdLine, period: 9)
        let macdHist = (macdLine.last ?? 0) - (signalLine.last ?? 0)
        let atr = M.atr(closedCandles, period: 14)
        let vwap = M.vwap(closedCandles.suffix(72))
        let adxInfo = M.adxFull(closedCandles, period: 14)
        let adx = adxInfo?.adx ?? 0
        let (sessionLabel, inKillzone) = M.dubaiKillzoneStatus(at: now)
        r.sessionBadge = sessionLabel

        var buys = 0
        var sells = 0
        var enabledTotal = 0
        var votes: [IndicatorVote] = []

        // 1. 1H Macro Trend
        let rawV1 = h1TrendBias == "BULLISH" ? "BUY" : (h1TrendBias == "BEARISH" ? "SELL" : "NEUTRAL")
        let v1 = flags.h1 ? rawV1 : "OFF"
        if flags.h1 {
            enabledTotal += 1
            if v1 == "BUY" { buys += 1 } else if v1 == "SELL" { sells += 1 }
        }
        votes.append(IndicatorVote(id: "h1", name: "1H Trend (EMA 50/200)", timeframeTag: "1H", value: h1TrendBias, vote: v1, isEnabled: flags.h1))

        // 2. 15M Structure
        let rawV2 = m30ConfirmBias == "BULLISH" ? "BUY" : (m30ConfirmBias == "BEARISH" ? "SELL" : "NEUTRAL")
        let v2 = flags.m15 ? rawV2 : "OFF"
        if flags.m15 {
            enabledTotal += 1
            if v2 == "BUY" { buys += 1 } else if v2 == "SELL" { sells += 1 }
        }
        votes.append(IndicatorVote(id: "m15", name: "30M Confirm (EMA 50/200)", timeframeTag: "30M", value: m30ConfirmBias, vote: v2, isEnabled: flags.m15))

        func addVote(_ id: String, _ name: String, _ tag: String, _ value: String, _ raw: String, _ enabled: Bool) {
            let v = enabled ? raw : "OFF"
            if enabled {
                enabledTotal += 1
                if v == "BUY" { buys += 1 } else if v == "SELL" { sells += 1 }
            }
            votes.append(IndicatorVote(id: id, name: name, timeframeTag: tag, value: value, vote: v, isEnabled: enabled))
        }

        // Strategy 1 - EMA 50 + EMA 200 trend (entry timeframe)
        addVote("ema20", "\(tfLabel) EMA 50/200 Trend", tfLabel, String(format: "$%.2f", ema50), ema50 > ema200 ? "BUY" : "SELL", flags.ema20)
        addVote("ema50", "\(tfLabel) Price vs EMA 50", tfLabel, String(format: "$%.2f", ema50), closedPrice > ema50 ? "BUY" : "SELL", flags.ema50)
        addVote("ema200", "\(tfLabel) Price vs EMA 200", tfLabel, String(format: "$%.2f", ema200), closedPrice > ema200 ? "BUY" : "SELL", flags.ema200)
        addVote("vwap", "Session VWAP (\(tfLabel))", tfLabel, String(format: "$%.2f", vwap), closedPrice > vwap ? "BUY" : "SELL", flags.vwap)

        // Strategy 4 - RSI + MACD confirmation
        let rawRsi = (rsi > 50 && rsi < 70) ? "BUY" : ((rsi < 50 && rsi > 30) ? "SELL" : "NEUTRAL")
        addVote("rsi", "\(tfLabel) RSI (14) Momentum", tfLabel, String(format: "%.1f", rsi), rawRsi, flags.rsi)
        let rawMacd = macdHist > 0 ? "BUY" : (macdHist < 0 ? "SELL" : "NEUTRAL")
        addVote("macd", "\(tfLabel) MACD (12,26,9)", tfLabel, String(format: "%+.2f", macdHist), rawMacd, flags.macd)

        // Trend strength filter (ADX direction from +DI / -DI)
        let adxStrong = adx >= 20.0
        var rawAdx = "CHOP"
        if let info = adxInfo, adxStrong { rawAdx = info.plus > info.minus ? "BUY" : "SELL" }
        addVote("adx", "\(tfLabel) ADX (14) Strength", tfLabel, adxInfo == nil ? "--" : String(format: "%.1f", adx), rawAdx, flags.adx)

        // Strategies 2 + 3 - Liquidity sweep / Fair Value Gap (smart money)
        let smc = M.smcVote(closedCandles, atr: atr)
        addVote("breakout", "\(tfLabel) Liquidity Sweep / FVG", tfLabel, smc.label, smc.vote, flags.breakout)

        let safeTotal = max(enabledTotal, 1)
        let needed = M.consensusVotesNeeded(safeTotal, pct: max(signalConsensusPct, 80))   // 3.2.30: Normal needs at least 80 %

        r.buys = buys
        r.sells = sells
        r.enabledTotal = enabledTotal
        r.needed = needed
        r.votes = votes

        if let lk = lock {
            r.locked = true
            r.signal = lk.signal
            r.signalTimeframe = lk.timeframe
            r.entry = lk.entry
            r.sl = lk.sl
            r.tp1 = lk.tp1
            r.tp2 = lk.tp2
            r.plan = String(format: "[%@] Entry: $%.2f · SL: $%.2f · TP1: $%.2f · TP2: $%.2f", lk.timeframe, lk.entry, lk.sl, lk.tp1, lk.tp2)
            return r
        }

        r.signalTimeframe = tfLabel

        let entryRef = livePrice > 2000 ? livePrice : closedPrice
        let swingLookback = normalPullbackOnly ? 8 : 15
        let recentHigh = closedCandles.suffix(swingLookback).map(\.high).max() ?? (entryRef + 5.0)
        let recentLow = closedCandles.suffix(swingLookback).map(\.low).min() ?? (entryRef - 5.0)
        let stopDist = normalPullbackOnly ? min(max(atr * 3.0, 4.0), 40.0) : min(max(atr * 1.8, 4.5), 14.0)
        let minRisk = normalPullbackOnly ? 4.0 : 4.5
        let tp1Mult = normalPullbackOnly ? 3.0 : 1.5
        let tp2Mult = normalPullbackOnly ? 4.5 : 2.5

        let isBullBias = buys >= sells
        r.setupBias = isBullBias ? "BUY" : "SELL"
        r.entry = entryRef

        if isBullBias {
            let swingSL = max(entryRef - stopDist, min(recentLow - 1.2, entryRef - minRisk))
            let risk = max(entryRef - swingSL, minRisk)
            r.sl = entryRef - risk
            r.tp1 = entryRef + (risk * tp1Mult)
            r.tp2 = entryRef + (risk * tp2Mult)
        } else {
            let swingSL = min(entryRef + stopDist, max(recentHigh + 1.2, entryRef + minRisk))
            let risk = max(swingSL - entryRef, minRisk)
            r.sl = entryRef + risk
            r.tp1 = entryRef - (risk * tp1Mult)
            r.tp2 = entryRef - (risk * tp2Mult)
        }

        let levelsText = String(
            format: "[%@] Entry: $%.2f · SL: $%.2f · TP1: $%.2f · TP2: $%.2f",
            tfLabel, r.entry, r.sl, r.tp1, r.tp2
        )

        let htfAllowsBuy = (!flags.h1 || h1TrendBias != "BEARISH") && proH4Bias >= 0
        let htfAllowsSell = (!flags.h1 || h1TrendBias != "BULLISH") && proH4Bias <= 0

        let htfReady = (!flags.h1 || h1TrendBias != "SYNCING")
        let barStamp = closedCandles.last?.time.timeIntervalSince1970 ?? 0

        // Pullback confirmation (Upgrade #1): enter on a pullback into EMA 20/50 or FVG/sweep instead of chasing.
        let lastClosedBar = closedCandles[closedCandles.count - 1]
        let pullbackBars = closedCandles.suffix(3)
        let pbHighZone = max(ema20, ema50) + atr * 0.35
        let pbLowZone = min(ema20, ema50) - atr * 0.35
        let buyNotExtended = (closedPrice - ema20) <= atr * 1.25
        let sellNotExtended = (ema20 - closedPrice) <= atr * 1.25
        let buyPulledBack = pullbackBars.contains { $0.low <= pbHighZone } && lastClosedBar.close > lastClosedBar.open && lastClosedBar.close >= ema20
        let sellPulledBack = pullbackBars.contains { $0.high >= pbLowZone } && lastClosedBar.close < lastClosedBar.open && lastClosedBar.close <= ema20
        let buyPullbackOK = !normalPullbackOnly || (buyNotExtended && (buyPulledBack || (smc.vote == "BUY" && lastClosedBar.close > lastClosedBar.open)))
        let sellPullbackOK = !normalPullbackOnly || (sellNotExtended && (sellPulledBack || (smc.vote == "SELL" && lastClosedBar.close < lastClosedBar.open)))

        // London / NY session filter for Normal (Upgrade #2).
        let offSession = normalSessionOnly && !inKillzone

        var newSignal = "SCANNING (\(buys)B / \(sells)S)"
        var coreDirection = "WAIT"

        if enabledTotal == 0 {
            newSignal = "ALL RULES OFF"
        } else if flags.adx && !adxStrong {
            newSignal = "CHOPPY (ADX \(Int(adx)))"
        } else if offSession {
            newSignal = "OFF-SESSION (\(sessionLabel))"
        } else if buys >= needed && buys > sells && htfAllowsBuy {
            if !buyPullbackOK {
                newSignal = buyNotExtended ? "WAIT: PULLBACK TO EMA 20/50 (\(buys)/\(enabledTotal))" : "WAIT: EXTENDED ABOVE EMA 20 (\(buys)/\(enabledTotal))"
            } else {
                newSignal = "BUY SIGNAL (\(buys)/\(enabledTotal))"
                coreDirection = "BUY"
            }
        } else if sells >= needed && sells > buys && htfAllowsSell {
            if !sellPullbackOK {
                newSignal = sellNotExtended ? "WAIT: PULLBACK TO EMA 20/50 (\(sells)/\(enabledTotal))" : "WAIT: EXTENDED BELOW EMA 20 (\(sells)/\(enabledTotal))"
            } else {
                newSignal = "SELL SIGNAL (\(sells)/\(enabledTotal))"
                coreDirection = "SELL"
            }
        }

        r.signal = newSignal
        r.plan = levelsText
        r.direction = coreDirection
        r.entryRef = entryRef
        r.barStamp = barStamp
        if previewOnly { return r }   // 3.2.21: display refresh only, never fires or locks

        let nowTs = now.timeIntervalSince1970
        let minCooldownPassed = (nowTs - memory.lastAlertTimestamp) >= 900
        let minPriceMoved = abs(entryRef - memory.lastAlertPrice) >= 3.0 || memory.lastAlertPrice == 0
        r.fire = coreDirection != "WAIT" && htfReady && barStamp != memory.lastBarStamp && minCooldownPassed && minPriceMoved
            && M.isFreshBar(barStamp, barSeconds: barSeconds, now: nowTs)
        return r
    }

    // MARK: Bounce (was RealtimeGoldEngine.evaluateBounceSignals, after its hasLoadedRealHistory guard)
    static func bounce(closed: [GoldCandle], livePrice: Double, tfLabel: String, barSeconds: Double, now: Date,
                       ruleOn isRuleEnabled: (String) -> Bool, consensusPct signalConsensusPct: Int,
                       tp1 bounceTP1: Double, tp2 bounceTP2: Double,
                       lock: ClassicLockView?, memory: ClassicMemory) -> ClassicResult? {
        let closes = closed.map(\.close)
        guard closes.count >= 60, let last = closed.last, let prev = closed.dropLast(1).last else { return nil }
        var r = ClassicResult()
        r.signalTimeframe = tfLabel
        let closedPrice = last.close

        let ema21 = M.ema(closes, period: 21)
        let atr = max(M.atr(closed, period: 14), 0.01)
        let rsiNow = M.rsi(closes, period: 14)
        var rsiMin = rsiNow
        var rsiMax = rsiNow
        for k in 1...2 {
            let x = M.rsi(Array(closes.dropLast(k)), period: 14)
            rsiMin = min(rsiMin, x)
            rsiMax = max(rsiMax, x)
        }

        // Bollinger Bands (20, 2)
        let bbWindow = Array(closes.suffix(20))
        let bbMean = bbWindow.reduce(0, +) / 20.0
        let bbVar = bbWindow.map { ($0 - bbMean) * ($0 - bbMean) }.reduce(0, +) / 20.0
        let bbStd = bbVar.squareRoot()
        let bbUpper = bbMean + 2.0 * bbStd
        let bbLower = bbMean - 2.0 * bbStd
        let recent2 = closed.suffix(2)
        let touchedLower = recent2.contains { $0.low <= bbLower }
        let touchedUpper = recent2.contains { $0.high >= bbUpper }

        // MACD histogram (is momentum turning?)
        let macdLine = zip(M.emaSeries(closes, period: 12), M.emaSeries(closes, period: 26)).map { $0 - $1 }
        let signalLine = M.emaSeries(macdLine, period: 9)
        let hist = zip(macdLine, signalLine).map { $0 - $1 }
        let h0 = hist[hist.count - 1]
        let h1 = hist[hist.count - 2]

        let smc = M.smcVote(closed, atr: atr)
        let (sessionLabel, _) = M.dubaiKillzoneStatus(at: now)
        r.sessionBadge = sessionLabel

        var buys = 0
        var sells = 0
        var enabledTotal = 0
        var votes: [IndicatorVote] = []

        func addVote(_ id: String, _ name: String, _ value: String, _ raw: String) {
            let enabled = isRuleEnabled(id)
            let v = enabled ? raw : "OFF"
            if enabled {
                enabledTotal += 1
                if v == "BUY" { buys += 1 } else if v == "SELL" { sells += 1 }
            }
            votes.append(IndicatorVote(id: id, name: name, timeframeTag: tfLabel, value: value, vote: v, isEnabled: enabled))
        }

        // 1) Stretched away from EMA 21 (rubber band)
        let stretch = (closedPrice - ema21) / atr
        addVote("b_ext", "\(tfLabel) Stretch from EMA 21", String(format: "%+.1f ATR", stretch),
                stretch <= -2.0 ? "BUY" : (stretch >= 2.0 ? "SELL" : "NEUTRAL"))
        // 2) RSI reached an extreme in the last 3 candles
        addVote("b_rsi", "\(tfLabel) RSI Extreme (30 / 70)", String(format: "%.1f", rsiNow),
                rsiMin <= 30 ? "BUY" : (rsiMax >= 70 ? "SELL" : "NEUTRAL"))
        // 3) Price touched the Bollinger band
        addVote("b_bb", "\(tfLabel) Bollinger Band Touch", touchedLower ? "LOWER" : (touchedUpper ? "UPPER" : "INSIDE"),
                touchedLower ? "BUY" : (touchedUpper ? "SELL" : "NEUTRAL"))
        // 4) Reversal candle (do not catch a falling knife)
        let bullTurn = last.close > last.open && last.close > prev.close
        let bearTurn = last.close < last.open && last.close < prev.close
        addVote("b_turn", "\(tfLabel) Reversal Candle", bullTurn ? "UP" : (bearTurn ? "DOWN" : "NONE"),
                bullTurn ? "BUY" : (bearTurn ? "SELL" : "NEUTRAL"))
        // 5) MACD momentum turning
        addVote("b_macd", "\(tfLabel) MACD Momentum Turn", String(format: "%+.2f", h0),
                (h0 > h1 && h0 < 0) ? "BUY" : ((h0 < h1 && h0 > 0) ? "SELL" : "NEUTRAL"))
        // 6) Liquidity sweep and reclaim
        addVote("b_sweep", "\(tfLabel) Liquidity Sweep", smc.label,
                smc.label == "SWEEP LOW" ? "BUY" : (smc.label == "SWEEP HIGH" ? "SELL" : "NEUTRAL"))
        // 7) Price is at a support (buy) or resistance (sell) zone
        let levelTol = max(atr * 0.8, 1.5)
        let levels = M.keyLevels(closed, tolerance: levelTol)
        let recentLow = closed.suffix(2).map { $0.low }.min() ?? closedPrice
        let recentHigh = closed.suffix(2).map { $0.high }.max() ?? closedPrice
        let nearSupport = levels.filter { abs($0 - recentLow) <= levelTol }.min(by: { abs($0 - recentLow) < abs($1 - recentLow) })
        let nearResistance = levels.filter { abs($0 - recentHigh) <= levelTol }.min(by: { abs($0 - recentHigh) < abs($1 - recentHigh) })
        var levelText = "NO LEVEL"
        var levelVote = "NEUTRAL"
        if let sup = nearSupport, nearResistance == nil {
            levelText = String(format: "SUPPORT %.2f", sup)
            levelVote = "BUY"
        } else if let res = nearResistance, nearSupport == nil {
            levelText = String(format: "RESISTANCE %.2f", res)
            levelVote = "SELL"
        }
        addVote("b_level", "\(tfLabel) Support / Resistance", levelText, levelVote)

        let needed = M.consensusVotesNeeded(max(enabledTotal, 1), pct: signalConsensusPct)
        r.buys = buys
        r.sells = sells
        r.enabledTotal = enabledTotal
        r.needed = needed
        r.votes = votes

        if let lk = lock {
            r.locked = true
            r.signal = lk.signal
            r.entry = lk.entry
            r.sl = lk.sl
            r.tp1 = lk.tp1
            r.tp2 = lk.tp2
            r.plan = String(format: "[BOUNCE %@] Entry: $%.2f · SL: $%.2f · TP1: $%.2f · TP2: $%.2f", tfLabel, lk.entry, lk.sl, lk.tp1, lk.tp2)
            return r
        }

        // Levels: small fixed TP (default $5 / $6), SL = 1.5 x ATR clamped to $4 - $8
        let entryRef = livePrice > 2000 ? livePrice : closedPrice
        let slDist = min(max(atr * 1.5, 4.0), 8.0)
        let isBullBias = buys >= sells
        r.setupBias = isBullBias ? "BUY" : "SELL"
        r.entry = entryRef
        if isBullBias {
            r.sl = entryRef - slDist
            r.tp1 = entryRef + bounceTP1
            r.tp2 = entryRef + bounceTP2
        } else {
            r.sl = entryRef + slDist
            r.tp1 = entryRef - bounceTP1
            r.tp2 = entryRef - bounceTP2
        }
        let levelsText = String(format: "[BOUNCE %@] Entry: $%.2f · SL: $%.2f · TP1: $%.2f · TP2: $%.2f", tfLabel, r.entry, r.sl, r.tp1, r.tp2)

        // Core conditions must agree (support/resistance + stretch + RSI extreme + reversal candle), then most of the rest.
        func core(_ id: String, _ want: String) -> Bool {
            guard isRuleEnabled(id) else { return true }
            return votes.first(where: { $0.id == id })?.vote == want
        }
        let buyCore = core("b_level", "BUY") && core("b_ext", "BUY") && core("b_rsi", "BUY") && core("b_turn", "BUY")
        let sellCore = core("b_level", "SELL") && core("b_ext", "SELL") && core("b_rsi", "SELL") && core("b_turn", "SELL")

        var newSignal = "SCANNING (\(buys)B / \(sells)S)"
        var coreDirection = "WAIT"
        if enabledTotal == 0 {
            newSignal = "ALL RULES OFF"
        } else if buys >= needed && buys > sells && buyCore {
            newSignal = "BUY SIGNAL (\(buys)/\(enabledTotal))"
            coreDirection = "BUY"
        } else if sells >= needed && sells > buys && sellCore {
            newSignal = "SELL SIGNAL (\(sells)/\(enabledTotal))"
            coreDirection = "SELL"
        }
        r.signal = newSignal
        r.plan = levelsText
        r.direction = coreDirection
        r.entryRef = entryRef

        let nowTs = now.timeIntervalSince1970
        let barStamp = closed.last?.time.timeIntervalSince1970 ?? 0
        r.barStamp = barStamp
        let cooldownOK = (nowTs - memory.lastAlertTimestamp) >= 300
        let moved = abs(entryRef - memory.lastAlertPrice) >= 2.0 || memory.lastAlertPrice == 0
        r.fire = coreDirection != "WAIT" && barStamp != memory.lastBarStamp && cooldownOK && moved
            && M.isFreshBar(barStamp, barSeconds: barSeconds, now: nowTs)
        return r
    }

    // MARK: Scalping (was RealtimeGoldEngine.evaluateScalpSignals, after applySignalGate + hasLoadedScalpHistory)
    static func scalp(closed: [GoldCandle], livePrice: Double, tfLabel scalpTFLabel: String, barSeconds: Double, now: Date,
                      ruleOn isRuleEnabled: (String) -> Bool, trendOn scalpTrendOn: (String) -> Bool,
                      scalp15Bias: String, scalp5Bias: String, minVotes scalpMinVotes: Int,
                      smallMode scalpSmallMode: Bool, smallSL scalpSmallSL: Double, smallTP scalpSmallTP: Double,
                      sessionOnly scalpSessionOnly: Bool,
                      lock: ClassicLockView?, memory: ClassicMemory) -> ClassicResult? {
        let closes = closed.map(\.close)
        guard closes.count >= 60, let closedPrice = closes.last else { return nil }
        var r = ClassicResult()

        r.signalTimeframe = scalpTFLabel
        let ema9 = M.ema(closes, period: 9)
        let ema21 = M.ema(closes, period: 21)
        let rsi = M.rsi(closes, period: 14)
        let macdLine = zip(M.emaSeries(closes, period: 12), M.emaSeries(closes, period: 26)).map { $0 - $1 }
        let signalLine = M.emaSeries(macdLine, period: 9)
        let macdHist = (macdLine.last ?? 0) - (signalLine.last ?? 0)
        let atr = M.atr(closed, period: 14)
        let adxInfo = M.adxFull(closed, period: 14)
        let adx = adxInfo?.adx ?? 0
        let (sessionLabel, inKillzone) = M.dubaiKillzoneStatus(at: now)
        r.sessionBadge = sessionLabel

        var buys = 0
        var sells = 0
        var enabledTotal = 0
        var votes: [IndicatorVote] = []

        func addVote(_ id: String, _ name: String, _ tag: String, _ value: String, _ raw: String) {
            let enabled = (id == "s_15" || id == "s_5") ? scalpTrendOn(id) : isRuleEnabled(id)
            let v = enabled ? raw : "OFF"
            if enabled {
                enabledTotal += 1
                if v == "BUY" { buys += 1 } else if v == "SELL" { sells += 1 }
            }
            votes.append(IndicatorVote(id: id, name: name, timeframeTag: tag, value: value, vote: v, isEnabled: enabled))
        }

        addVote("s_15", "15M Trend (EMA 50/200)", "15M", scalp15Bias,
                scalp15Bias == "BULLISH" ? "BUY" : (scalp15Bias == "BEARISH" ? "SELL" : "NEUTRAL"))
        addVote("s_5", "5M Confirm (EMA 20/50)", "5M", scalp5Bias,
                scalp5Bias == "BULLISH" ? "BUY" : (scalp5Bias == "BEARISH" ? "SELL" : "NEUTRAL"))
        addVote("s_ema", "\(scalpTFLabel) EMA 9/21", scalpTFLabel, String(format: "$%.2f", ema9), ema9 > ema21 ? "BUY" : "SELL")
        addVote("s_rsi", "\(scalpTFLabel) RSI (14) Momentum", scalpTFLabel, String(format: "%.1f", rsi),
                (rsi > 52 && rsi < 75) ? "BUY" : ((rsi < 48 && rsi > 25) ? "SELL" : "NEUTRAL"))
        addVote("s_macd", "\(scalpTFLabel) MACD (12,26,9)", scalpTFLabel, String(format: "%+.2f", macdHist),
                macdHist > 0 ? "BUY" : (macdHist < 0 ? "SELL" : "NEUTRAL"))
        let prev3High = closed.dropLast(1).suffix(3).map { $0.high }.max() ?? closedPrice
        let prev3Low = closed.dropLast(1).suffix(3).map { $0.low }.min() ?? closedPrice
        addVote("s_break", "\(scalpTFLabel) 3-Bar Breakout", scalpTFLabel, "RANGE",
                closedPrice > prev3High ? "BUY" : (closedPrice < prev3Low ? "SELL" : "INSIDE"))

        // Default: ALL enabled votes must agree (backtest: 5 of 6 lost money, 6 of 6 made money). "Fast scalp" lowers it on purpose.
        let needed = min(max(1, enabledTotal), min(max(scalpMinVotes, 3), 6))
        r.buys = buys
        r.sells = sells
        r.enabledTotal = enabledTotal
        r.needed = needed
        r.votes = votes

        if let lk = lock {
            r.locked = true
            r.signal = lk.signal
            r.entry = lk.entry
            r.sl = lk.sl
            r.tp1 = lk.tp1
            r.tp2 = lk.tp2
            r.plan = String(format: "[\(scalpTFLabel) SCALP] Entry: $%.2f · SL: $%.2f · TP1: $%.2f · TP2: $%.2f", lk.entry, lk.sl, lk.tp1, lk.tp2)
            return r
        }

        // Backtest-tuned: SL = 3 x ATR(1M) clamped to $6 - $14, TP1 = 3R, TP2 = 4.5R (the old $2.50-$6 SL with a 1R target lost money after the spread)
        let entryRef = livePrice > 2000 ? livePrice : closedPrice
        let risk = scalpSmallMode ? min(max(scalpSmallSL, 1.5), 20.0) : min(max(atr * 3.0, 6.0), 24.0)
        let tp1Dist = scalpSmallMode ? min(max(scalpSmallTP, 1.5), 20.0) : risk * 3.0
        let tp2Dist = scalpSmallMode ? tp1Dist + 1.0 : risk * 4.5
        let isBullBias = buys >= sells
        r.setupBias = isBullBias ? "BUY" : "SELL"
        r.entry = entryRef
        if isBullBias {
            r.sl = entryRef - risk
            r.tp1 = entryRef + tp1Dist
            r.tp2 = entryRef + tp2Dist
        } else {
            r.sl = entryRef + risk
            r.tp1 = entryRef - tp1Dist
            r.tp2 = entryRef - tp2Dist
        }
        let levelsText = String(format: "[\(scalpTFLabel) SCALP] Entry: $%.2f · SL: $%.2f · TP1: $%.2f · TP2: $%.2f", r.entry, r.sl, r.tp1, r.tp2)

        let allowsBuy = (!scalpTrendOn("s_15") || scalp15Bias != "BEARISH") && (!scalpTrendOn("s_5") || scalp5Bias != "BEARISH")
        let allowsSell = (!scalpTrendOn("s_15") || scalp15Bias != "BULLISH") && (!scalpTrendOn("s_5") || scalp5Bias != "BULLISH")
        let htfReady = (!scalpTrendOn("s_15") || scalp15Bias != "SYNCING") && (!scalpTrendOn("s_5") || scalp5Bias != "SYNCING")
        let choppy = adxInfo != nil && adx < 18.0
        let extended = abs(closedPrice - ema21) > atr * 1.5          // price already ran away from EMA 21
        let offSession = scalpSessionOnly && !inKillzone

        var newSignal = "SCANNING (\(buys)B / \(sells)S)"
        var coreDirection = "WAIT"
        if enabledTotal == 0 {
            newSignal = "ALL RULES OFF"
        } else if choppy {
            newSignal = "CHOPPY (ADX \(Int(adx)))"
        } else if offSession {
            newSignal = "OFF-SESSION (\(sessionLabel))"
        } else if (buys >= needed && buys > sells && allowsBuy) || (sells >= needed && sells > buys && allowsSell) {
            let isBuySide = buys > sells
            if extended {
                newSignal = "WAIT: PRICE EXTENDED (\(isBuySide ? buys : sells)/\(enabledTotal))"
            } else if isBuySide && rsi > 70 {
                newSignal = "WAIT: OVERBOUGHT (RSI \(Int(rsi)))"
            } else if !isBuySide && rsi < 30 {
                newSignal = "WAIT: OVERSOLD (RSI \(Int(rsi)))"
            } else if isBuySide {
                newSignal = "BUY SIGNAL (\(buys)/\(enabledTotal))"
                coreDirection = "BUY"
            } else {
                newSignal = "SELL SIGNAL (\(sells)/\(enabledTotal))"
                coreDirection = "SELL"
            }
        }
        r.signal = newSignal
        r.plan = levelsText
        r.direction = coreDirection
        r.entryRef = entryRef

        let nowTs = now.timeIntervalSince1970
        let barStamp = closed.last?.time.timeIntervalSince1970 ?? 0
        r.barStamp = barStamp
        let cooldownOK = (nowTs - memory.lastAlertTimestamp) >= 180
        let moved = abs(entryRef - memory.lastAlertPrice) >= 0.8 || memory.lastAlertPrice == 0
        r.fire = coreDirection != "WAIT" && htfReady && barStamp != memory.lastBarStamp && cooldownOK && moved
            && M.isFreshBar(barStamp, barSeconds: barSeconds, now: nowTs)
        return r
    }
}
