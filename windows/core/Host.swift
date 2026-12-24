import Foundation

// WINDOWS CORE, part 3: the only functions host.js calls. One JSON message in, a JSON list of messages out.


/// The GOLD24-7 chart (candles from the bridge stream) on the Analyze chart page, with the open positions drawn as boxes.
struct FXBridgeChart: View {
    @ObservedObject var engine: RealtimeGoldEngine
    @State private var focus: String? = nil
    var body: some View {
        let hasTF = engine.bridgeSeries[engine.bridgeEntryTF]?.isEmpty == false
        let tf = hasTF ? engine.bridgeEntryTF : 1
        let bars = engine.bridgeChartBars
        let last = Int(bars.last?.time.timeIntervalSince1970 ?? 0)
        let boxes: [AnalyzeLWBox] = engine.chartPositions.filter { $0.sl > 0 && $0.tp2 > 0 }.map { p in
            AnalyzeLWBox(id: "\(p.id)", title: p.label, side: p.dir == "BUY" ? 1 : -1, entry: p.entry, sl: p.sl, tp: p.tp2,
                         start: p.time.map { Int($0.timeIntervalSince1970) } ?? last - tf * 1200, ghost: false, color: p.dir == "BUY" ? "#26a69a" : "#ef5350", label: p.label + " " + p.dir)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("XM GOLD24-7 · " + (hasTF ? engine.selectedTimeframeLabel : "1M") + " · " + (engine.bridgePriceFresh ? "live from MT5" : "waiting for MT5"))
                .font(.caption.bold()).foregroundColor(engine.bridgePriceFresh ? .yellow : .orange)
            AnalyzeLWChartView(tf: tf, bars: bars, livePrice: engine.bridgePriceFresh ? engine.streamBid : 0, boxes: boxes, focusId: focus, editing: false,
                               editSL: nil, editTP: nil, visibleBars: 90, emptyText: "Waiting for GOLD24-7 data from the MT5 bridge", prevClose: 0, title: "XM GOLD24-7",
                               onFocus: { focus = $0 }, onEdit: { _, _ in })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

@MainActor enum Core {
    static var lastHTML = "", started = false
    static func root() -> some View { MainTerminalView(engine: RealtimeGoldEngine.shared) }

    static func call(_ m: [String: Any]) {
        let id = (m["id"] as? NSNumber)?.intValue ?? 0
        switch m["op"] as? String ?? "" {
        case "boot":
            var v: [String: Any] = [:]
            for (k, x) in m["defaults"] as? [String: Any] ?? [:] { if let e = x as? [String: Any], let d = UserDefaults.decode(e) { v[k] = d } }
            UserDefaults.standard.load(v)
            for (p, x) in m["files"] as? [String: String] ?? [:] { FXFiles.m[p] = Data(base64Encoded: x) }
        case "start":
            started = true
            RealtimeGoldEngine.shared.requestNotifications()
            RealtimeGoldEngine.shared.startEngine()
        case "timer": FXHost.fire(id)
        case "http":
            if let f = FXHost.http.removeValue(forKey: id) {
                f((m["code"] as? NSNumber)?.intValue ?? 0, Data((m["text"] as? String ?? "").utf8), m["head"] as? [String: String] ?? [:], m["err"] as? String)
            }
        case "tap": if let t = m["k"] as? String, let f = FXR.taps[t] { f(m["v"] as? String ?? ""); FXHost.dirty = true }
        case "web": if let w = WKWebView.all[id], let b = m["m"] as? [String: Any] { w.post(b) }
        case "shown": RealtimeGoldEngine.shared.ensureStreamConnected(); Task { await RealtimeGoldEngine.shared.analyzeBackfillIfDue(foreground: true) }; BacktestModel.shared.autoRunIfDue(RealtimeGoldEngine.shared)
        case "denied": UNUserNotificationCenter.denied = true; RealtimeGoldEngine.shared.refreshNotificationStatus()
        case "set": if let k = m["k"] as? String { UserDefaults.standard.set((m["v"] as? [String: Any]).flatMap { UserDefaults.decode($0) }, forKey: k); FXHost.dirty = true }
        case "draw": if started { draw() }
        case "bt": FXBacktest.work(m)
        case "btdone": FXBacktest.done(m)
        default: break
        }
    }
    static func draw() {
        let now = Date().timeIntervalSince1970
        guard FXHost.dirty || m_force || (FXR.redraw > 0 && now - lastDraw >= FXR.redraw) else { FXHost.send("same"); return }
        m_force = false; FXHost.dirty = false; lastDraw = now
        let h = FXR.draw(root())
        if h != lastHTML { lastHTML = h; FXHost.send("html", [("h", h)], raw: [("redraw", String(format: "%.1f", FXR.redraw))]) }
        else { FXHost.send("same", raw: [("redraw", String(format: "%.1f", FXR.redraw))]) }
    }
    static var m_force = true, lastDraw = 0.0
}

// MARK: exported functions
nonisolated(unsafe) private var fxOut: UnsafeMutablePointer<UInt8>? = nil
@_silgen_name("fx_run_jobs") private func fx_run_jobs() -> Int32

@_expose(wasm, "fx_alloc") @_cdecl("fx_alloc") public func fx_alloc(_ n: Int32) -> UnsafeMutablePointer<UInt8> { UnsafeMutablePointer<UInt8>.allocate(capacity: Int(n) + 1) }

/// Returns a pointer to: length (4 bytes, little endian) + UTF-8 JSON list.
@_expose(wasm, "fx_call") @_cdecl("fx_call") public func fx_call(_ p: UnsafeMutablePointer<UInt8>, _ n: Int32) -> UnsafeMutablePointer<UInt8> {
    let d = Data(bytes: p, count: Int(n)); p.deallocate()
    if let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { MainActor.assumeIsolated { Core.call(m) } }
    _ = fx_run_jobs()
    let s = "[" + FXHost.out.joined(separator: ",") + "]"
    FXHost.out.removeAll(keepingCapacity: true)
    let u = Array(s.utf8)
    fxOut?.deallocate()
    let o = UnsafeMutablePointer<UInt8>.allocate(capacity: u.count + 4)
    for i in 0..<4 { o[i] = UInt8(truncatingIfNeeded: u.count >> (8 * i)) }
    u.withUnsafeBufferPointer { if let b = $0.baseAddress { (o + 4).update(from: b, count: u.count) } }
    fxOut = o
    return o
}

/// The year-long backtest runs in a SECOND copy of this core (its own thread), so prices, signals and orders never wait for it.
@MainActor enum FXBacktest {
    static var wait: [Int: ([String: Any]) -> Void] = [:], next = 1
    static func ask(_ kind: String, _ extra: [(String, String)], _ f: @escaping ([String: Any]) -> Void) {
        let id = next; next += 1; wait[id] = f
        FXHost.send("bt", [("kind", kind)], raw: [("id", "\(id)")] + extra)
    }
    static func done(_ m: [String: Any]) {
        let id = (m["id"] as? NSNumber)?.intValue ?? 0
        if let p = (m["p"] as? NSNumber)?.doubleValue { BacktestModel.shared.fxProgress(p); return }
        if let f = wait.removeValue(forKey: id) { f(m) }
    }
    /// Runs in the second copy: history + settings come from the same saved data.
    static func work(_ m: [String: Any]) {
        let id = (m["id"] as? NSNumber)?.intValue ?? 0
        let engine = RealtimeGoldEngine.shared, settings = engine.backtestSettings()
        guard let h = BacktestHistoryStoreFX.read() else { FXHost.send("btdone", raw: [("id", "\(id)"), ("fail", "true")]); return }
        if m["kind"] as? String == "seed" {
            let rows = BacktestModel.fxSeedRows(h, settings, days: (m["days"] as? NSNumber)?.intValue ?? 14)
            let s = (try? JSONEncoder().encode(rows)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            FXHost.send("btdone", [("rows", s)], raw: [("id", "\(id)")]); return
        }
        let market = h.market(lastDays: 400), ms = BTMethod.allCases
        // one method per step, so progress shows and the settings stay the same for all
        let part = (m["part"] as? NSNumber)?.intValue ?? -1
        let list = part < 0 ? ms : (part < ms.count ? [ms[part]] : [])
        let rows = BacktestEngine.runAll(market: market, settings: settings, methods: list, maxDays: 365) { _ in }
        let end = (market.m5.last?.time.timeIntervalSince1970 ?? 0) + 300
        let s = (try? JSONEncoder().encode(rows)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        FXHost.send("btdone", [("rows", s), ("source", market.source)], raw: [("id", "\(id)"), ("end", "\(end)"), ("part", "\(part)"), ("parts", "\(ms.count)")])
    }
}
enum BacktestHistoryStoreFX { static func read() -> BTHistory? { let h = BacktestHistoryStore.load(); return h.count > 1000 ? h : nil } }

/// Settings copied from the phone ("Copy settings to PC" on its Connect tab).
@MainActor enum FXSettingsIn {
    static let key = "fx_phone_copy_ts"
    static func take(_ text: String, secret: String) {
        let d = UserDefaults.standard
        guard let r = SettingsCopy.receive(text, secret: secret.trimmingCharacters(in: .whitespacesAndNewlines), after: d.integer(forKey: key), now: Date().timeIntervalSince1970) else { return }
        for (k, v) in r.values {
            if let b = v["b"] as? NSNumber { d.set(b.boolValue, forKey: k) } else if let i = v["i"] as? NSNumber { d.set(i.intValue, forKey: k) }
            else if let x = v["d"] as? NSNumber { d.set(x.doubleValue, forKey: k) } else if let s = v["s"] as? String { d.set(s, forKey: k) } else if let a = v["a"] as? [String] { d.set(a, forKey: k) }
        }
        d.set(r.ts, forKey: key)
        FXHost.send("settings", raw: [("n", "\(r.values.count)")])      // host.js saves and starts the app again with them
    }
}
struct FXSettingsCard: View {
    var body: some View {
        let ts = UserDefaults.standard.integer(forKey: FXSettingsIn.key)
        VStack(alignment: .leading, spacing: 8) {
            Text("SETTINGS FROM THE PHONE").font(.caption.bold()).foregroundColor(.gray)
            Text(ts > 0 ? "Last copy: " + FastFmt.dubai(Double(ts), "dd MMM HH:mm") + " Dubai" : "No copy yet").font(.caption.bold()).foregroundColor(ts > 0 ? .green : .orange)
            Text("On the phone: Connect tab, Copy settings to PC (app 4.18.0 or newer). This window needs Power ON to receive them.").font(.caption2).foregroundColor(.gray)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }
}
