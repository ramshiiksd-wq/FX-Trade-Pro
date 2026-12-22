import Foundation

// WINDOWS CORE, part 2: draws the phone's own SwiftUI screens as HTML. Only the parts of SwiftUI the app uses exist here. A screen is a tree
// of nodes (N); host.js puts the HTML into the window and sends taps and typed text back by the element's id.

typealias CGFloat = Double

final class N {
    var tag: String, cls: [String], css: [(String, String)] = [], attrs: [(String, String)] = [], kids: [N], text: String?
    var gw = false, gh = false, spacer = false          // takes all free width / height
    var tagValue: AnyHashable? = nil
    var shape: FXShape? = nil
    init(_ tag: String = "div", _ cls: String = "", _ kids: [N] = [], text: String? = nil) { self.tag = tag; self.cls = cls.isEmpty ? [] : [cls]; self.kids = kids; self.text = text }
    func has(_ k: String) -> Bool { css.contains { $0.0 == k } }
    func set(_ k: String, _ v: String) { if let i = css.firstIndex(where: { $0.0 == k }) { css[i].1 = v } else { css.append((k, v)) } }
    func attr(_ k: String, _ v: String) { if let i = attrs.firstIndex(where: { $0.0 == k }) { attrs[i].1 = v } else { attrs.append((k, v)) } }
    static func esc(_ s: String) -> String {
        guard s.utf8.contains(where: { $0 == 38 || $0 == 60 || $0 == 34 || $0 == 62 }) else { return s }
        return s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    func html(_ o: inout String) {
        o += "<"; o += tag
        var c = cls
        if gw { c.append("gw") }
        if gh { c.append("gh") }
        if !c.isEmpty { o += " class=\""; o += c.joined(separator: " "); o += "\"" }
        if !css.isEmpty { o += " style=\""; for (k, v) in css { o += k; o += ":"; o += v; o += ";" }; o += "\"" }
        for (k, v) in attrs { o += " "; o += k; o += "=\""; o += N.esc(v); o += "\"" }
        o += ">"
        if tag == "input" { return }
        if let t = text { o += N.esc(t) }
        for k in kids { k.html(&o) }
        o += "</"; o += tag; o += ">"
    }
}

// MARK: render context + state kept between draws
struct FXEnv {
    var labelsHidden = false, picker = 0, field = 0, button: (any ButtonStyle)? = nil, onSubmit: (() -> Void)? = nil, afterTap: (() -> Void)? = nil
}
struct C { var path: UInt64 = 14695981039346656037; var env = FXEnv()
    func sub(_ s: String) -> C { var c = self; for b in s.utf8 { c.path = (c.path ^ UInt64(b)) &* 1099511628211 }; c.path = (c.path ^ 0xff) &* 1099511628211; return c }
    func sub(_ i: Int) -> C { var c = self; c.path = (c.path ^ UInt64(truncatingIfNeeded: i &+ 7919)) &* 1099511628211; return c }
    var id: String { String(path, radix: 36) }
}
@MainActor enum FXR {
    static var states: [UInt64: AnyObject] = [:], usedNow = Set<UInt64>()
    static var taps: [String: (String) -> Void] = [:]
    static var seen: [UInt64: (gone: (() -> Void)?, task: Task<Void, Never>?)] = [:], seenNow = Set<UInt64>()
    static var after: [() -> Void] = []
    static var changes: [UInt64: Any] = [:]
    static var overlays: [N] = [], title = "", bar: [N] = [], refresh = "", redraw = 0.0
    static var webs: [UInt64: Any] = [:]
    static func appear(_ p: UInt64, _ f: @escaping () -> Void) {
        if seen[p] == nil && !seenNow.contains(p) { after.append(f); seen[p] = (nil, nil) }
        seenNow.insert(p)
    }
    /// One draw of a whole screen.
    static func draw<V: View>(_ v: V) -> String {
        taps = [:]; seenNow = []; usedNow = []; overlays = []; after = []; redraw = 0
        let ns = fxRender(v, C())
        for (p, x) in seen where !seenNow.contains(p) { x.task?.cancel(); if let g = x.gone { after.append(g) }; seen[p] = nil; changes[p] = nil }
        for p in states.keys where !usedNow.contains(p) { states[p] = nil }
        var o = ""
        for n in ns + overlays { n.html(&o) }
        let run = after; after = []
        for f in run { f() }
        return o
    }
}
@MainActor func fxRender<V: View>(_ v: V, _ c: C) -> [N] {
    if let p = v as? FXPrim { return p.nodes(c) }
    let c2 = c.sub(String(describing: V.self))
    for m in Mirror(reflecting: v).children { if let l = m.value as? FXLink { l.link(c2.sub(m.label ?? "").path) } }
    return fxRender(v.body, c2)
}
@MainActor func one(_ ns: [N]) -> N {
    if ns.count == 1 { return ns[0] }
    let n = N("div", "v c", ns); n.set("gap", "8px"); n.gw = ns.contains { $0.gw }; return n
}
/// Wraps a node in a plain box (used when a second padding / background comes on top of the first one).
@MainActor func wrap(_ k: N) -> N { let n = N("div", "f", [k]); n.gw = k.gw; n.gh = k.gh; n.tagValue = k.tagValue; return n }

// MARK: views
@MainActor @preconcurrency protocol View { associatedtype Body: View; @ViewBuilder var body: Body { get } }
@MainActor protocol FXPrim { func nodes(_ c: C) -> [N] }
extension Never: View { var body: Never { return fatalError() } }
struct MV: View, FXPrim {
    let r: @MainActor (C) -> [N]
    init(_ r: @escaping @MainActor (C) -> [N]) { self.r = r }
    func nodes(_ c: C) -> [N] { r(c) }
    var body: Never { return fatalError() }
}
typealias AnyViewBody = MV
struct AnyView: View, FXPrim { let m: MV; init<V: View>(_ v: V) { m = MV { fxRender(v, $0) } }; func nodes(_ c: C) -> [N] { m.r(c) }; var body: Never { return fatalError() } }
struct EmptyView: View, FXPrim { init() {}; func nodes(_ c: C) -> [N] { [] }; var body: Never { return fatalError() } }
@MainActor @resultBuilder enum ViewBuilder {
    static func buildExpression<V: View>(_ v: V) -> MV { MV { fxRender(v, $0) } }
    static func buildBlock(_ p: MV...) -> MV { p.count == 1 ? p[0] : MV { c in p.enumerated().flatMap { $1.r(c.sub($0)) } } }
    static func buildOptional(_ p: MV?) -> MV { p ?? MV { _ in [] } }
    static func buildEither(first p: MV) -> MV { MV { p.r($0.sub(101)) } }
    static func buildEither(second p: MV) -> MV { MV { p.r($0.sub(102)) } }
    static func buildArray(_ p: [MV]) -> MV { MV { c in p.enumerated().flatMap { $1.r(c.sub($0)) } } }
    static func buildLimitedAvailability(_ p: MV) -> MV { p }
}
struct Group: View, FXPrim { let m: MV; init(@ViewBuilder content: () -> MV) { m = content() }; func nodes(_ c: C) -> [N] { m.r(c) }; var body: Never { return fatalError() } }
@MainActor protocol ViewModifier { associatedtype Body: View; typealias Content = MV; @ViewBuilder func body(content: Content) -> Body }

struct Text: View, FXPrim {
    let s: String
    init(_ s: String) { self.s = s }
    init<S: StringProtocol>(_ s: S) { self.s = String(s) }
    init(verbatim s: String) { self.s = s }
    func nodes(_ c: C) -> [N] { [N("span", "t", text: s)] }
    var body: Never { return fatalError() }
}
struct Image: View, FXPrim {
    let sys: String, name: String
    init(systemName: String) { sys = systemName; name = "" }
    init(_ n: String) { sys = ""; name = n }
    func nodes(_ c: C) -> [N] { let n = N("i", "ic"); n.attr(sys.isEmpty ? "data-img" : "data-i", sys.isEmpty ? name : sys); return [n] }
    var body: Never { return fatalError() }
}
struct Label: View, FXPrim {
    let t: String, i: String
    init(_ t: String, systemImage: String) { self.t = t; i = systemImage }
    func nodes(_ c: C) -> [N] { let n = N("div", "h c", Image(systemName: i).nodes(c) + Text(t).nodes(c)); n.set("gap", "5px"); return [n] }
    var body: Never { return fatalError() }
}
struct Spacer: View, FXPrim { init(minLength: CGFloat? = nil) {}; func nodes(_ c: C) -> [N] { let n = N("div", "sp"); n.spacer = true; return [n] }; var body: Never { return fatalError() } }
struct Divider: View, FXPrim { init() {}; func nodes(_ c: C) -> [N] { let n = N("div", "dv"); n.gw = true; return [n] }; var body: Never { return fatalError() } }
struct ProgressView: View, FXPrim {
    let v: Double?; init() { v = nil }; init(value: Double, total: Double = 1) { v = total > 0 ? value / total : 0 }
    func nodes(_ c: C) -> [N] {
        guard let v = v else { return [N("div", "spin")] }
        let b = N("div", "pbar"); b.set("width", String(format: "%.0f%%", max(0, min(1, v)) * 100)); let n = N("div", "prog", [b]); n.gw = true; return [n]
    }
    var body: Never { return fatalError() }
}
enum HorizontalAlignment { case leading, center, trailing; var css: String { self == .leading ? "flex-start" : (self == .center ? "center" : "flex-end") } }
enum VerticalAlignment { case top, center, bottom, firstTextBaseline, lastTextBaseline
    var css: String { switch self { case .top: return "flex-start"; case .center: return "center"; case .bottom: return "flex-end"; default: return "baseline" } } }
struct Alignment { let h: HorizontalAlignment, v: VerticalAlignment
    static let center = Alignment(h: .center, v: .center), leading = Alignment(h: .leading, v: .center), trailing = Alignment(h: .trailing, v: .center), top = Alignment(h: .center, v: .top), bottom = Alignment(h: .center, v: .bottom), topLeading = Alignment(h: .leading, v: .top), topTrailing = Alignment(h: .trailing, v: .top), bottomLeading = Alignment(h: .leading, v: .bottom), bottomTrailing = Alignment(h: .trailing, v: .bottom) }
@MainActor private func stack(_ cl: String, _ ns: [N], _ align: String, _ gap: CGFloat?) -> [N] {
    let n = N("div", cl, ns); n.set("gap", px(gap ?? 8)); if align != "center" { n.set("align-items", align) }
    n.gw = ns.contains { $0.gw || (cl == "h" && $0.spacer) }; n.gh = ns.contains { $0.gh || (cl == "v" && $0.spacer) }
    return [n]
}
func px(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))px" : String(format: "%.1fpx", v) }
struct VStack: View, FXPrim { let a: HorizontalAlignment, s: CGFloat?, m: MV
    init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> MV) { a = alignment; s = spacing; m = content() }
    func nodes(_ c: C) -> [N] { stack("v", m.r(c.sub("V")), a.css, s) }; var body: Never { return fatalError() } }
typealias LazyVStack = VStack
struct HStack: View, FXPrim { let a: VerticalAlignment, s: CGFloat?, m: MV
    init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> MV) { a = alignment; s = spacing; m = content() }
    func nodes(_ c: C) -> [N] { stack("h", m.r(c.sub("H")), a.css, s) }; var body: Never { return fatalError() } }
struct ZStack: View, FXPrim { let a: Alignment, m: MV
    init(alignment: Alignment = .center, @ViewBuilder content: () -> MV) { a = alignment; m = content() }
    func nodes(_ c: C) -> [N] { let k = m.r(c.sub("Z")); let n = N("div", "z", k); n.set("justify-items", a.h.css); n.set("align-items", a.v.css); n.gw = k.contains { $0.gw }; n.gh = k.contains { $0.gh }; return [n] }
    var body: Never { return fatalError() } }
struct GridItem { enum Size { case flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity), adaptive(minimum: CGFloat, maximum: CGFloat = .infinity), fixed(CGFloat) }; let size: Size, spacing: CGFloat?
    init(_ s: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) { size = s; self.spacing = spacing } }
struct LazyVGrid: View, FXPrim { let g: [GridItem], s: CGFloat?, m: MV
    init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> MV) { g = columns; s = spacing; m = content() }
    func nodes(_ c: C) -> [N] {
        let n = N("div", "g", m.r(c.sub("G"))); n.gw = true
        n.set("grid-template-columns", g.map { i in switch i.size { case .adaptive(let mn, _): return "repeat(auto-fill,minmax(\(px(mn)),1fr))"; case .fixed(let w): return px(w); case .flexible: return "minmax(0,1fr)" } }.joined(separator: " "))
        n.set("gap", px(s ?? 8) + " " + px(g.first?.spacing ?? 8)); return [n]
    }
    var body: Never { return fatalError() } }
enum Axis { case horizontal, vertical; struct Set: OptionSet { let rawValue: Int; static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2) } }
struct ScrollView: View, FXPrim { let hz: Bool, m: MV
    init(_ a: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> MV) { hz = a.contains(.horizontal); m = content() }
    func nodes(_ c: C) -> [N] { let n = N("div", hz ? "sx" : "sy", m.r(c.sub("S"))); n.gw = true; if hz { n.attr("id", "s" + c.id) }; return [n] }
    var body: Never { return fatalError() } }
struct ForEach<D: RandomAccessCollection>: View, FXPrim {
    let d: D, key: (D.Element) -> AnyHashable, f: (D.Element) -> MV
    init<ID: Hashable>(_ d: D, id: KeyPath<D.Element, ID>, @ViewBuilder content: @escaping (D.Element) -> MV) { self.d = d; key = { AnyHashable($0[keyPath: id]) }; f = content }
    init(_ d: D, @ViewBuilder content: @escaping (D.Element) -> MV) where D.Element: Identifiable { self.d = d; key = { AnyHashable($0.id) }; f = content }
    func nodes(_ c: C) -> [N] {
        d.flatMap { e -> [N] in
            let k = key(e), ns = f(e).r(c.sub(String(describing: k.base)))
            for n in ns where n.tagValue == nil { n.tagValue = k }
            return ns
        }
    }
    var body: Never { return fatalError() }
}
struct FXDateContext { let date: Date }
struct FXPeriodic { let by: Double; static func periodic(from: Date, by: Double) -> FXPeriodic { FXPeriodic(by: by) } }
struct TimelineView: View, FXPrim { let s: FXPeriodic, f: (FXDateContext) -> MV
    init(_ s: FXPeriodic, @ViewBuilder content: @escaping (FXDateContext) -> MV) { self.s = s; f = content }
    func nodes(_ c: C) -> [N] { FXR.redraw = FXR.redraw > 0 ? min(FXR.redraw, s.by) : s.by; return f(FXDateContext(date: Date())).r(c.sub("T")) }
    var body: Never { return fatalError() } }
struct NavigationStack: View, FXPrim { let m: MV; init(@ViewBuilder content: () -> MV) { m = content() }
    func nodes(_ c: C) -> [N] {
        FXR.title = ""; FXR.bar = []; FXR.refresh = ""
        let k = m.r(c.sub("NS"))
        for n in k { Self.mark(n) }
        var h = [N("h1", "", text: FXR.title), { let s = N("div", "sp"); return s }()]
        if !FXR.refresh.isEmpty { let b = N("button", "tool", text: "⟳ Refresh"); b.attr("data-t", FXR.refresh); h.append(b) }
        let n = N("div", "nav", [N("div", "head", h + FXR.bar)] + k); n.gw = true; return [n]
    }
    private static func mark(_ n: N) { if n.cls.first == "sy" { n.cls.append("page"); return }; if n.kids.count == 1 { mark(n.kids[0]) } }
    var body: Never { return fatalError() } }

// MARK: controls
@MainActor protocol ButtonStyle { associatedtype Body: View; typealias Configuration = FXButtonConf; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
struct FXButtonConf { let label: MV; let isPressed = false }
struct FXPlain: ButtonStyle { let k: Int; func makeBody(configuration: Configuration) -> some View { configuration.label } }
extension ButtonStyle where Self == FXPlain { static var plain: FXPlain { FXPlain(k: 1) }; static var bordered: FXPlain { FXPlain(k: 2) }; static var borderedProminent: FXPlain { FXPlain(k: 3) }; static var borderless: FXPlain { FXPlain(k: 0) }; static var automatic: FXPlain { FXPlain(k: 0) } }
enum ButtonRole { case cancel, destructive }
struct Button: View, FXPrim {
    let act: @MainActor () -> Void, role: ButtonRole?, m: MV
    init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> MV) { act = action; role = nil; m = label() }
    init(role: ButtonRole?, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> MV) { act = action; self.role = role; m = label() }
    init(_ t: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) { act = action; self.role = role; m = MV { Text(t).nodes($0) } }
    func nodes(_ c: C) -> [N] {
        let c = c.sub("B"), st = c.env.button, k = (st as? FXPlain)?.k ?? (st == nil ? 0 : 1)
        var lab = m
        if let s = st, !(s is FXPlain) { lab = Self.styled(s, m) }
        var ci = c; ci.env.button = nil
        let ns = lab.r(ci), n = N("button", ["b0", "b1", "b2", "b3"][k], ns)
        n.gw = ns.contains { $0.gw }
        if role == .destructive { n.cls.append("bad") }
        n.attr("data-t", c.id)
        let a = act, d = c.env.afterTap
        FXR.taps[c.id] = { _ in d?(); a() }
        return [n]
    }
    private static func styled<S: ButtonStyle>(_ s: S, _ l: MV) -> MV { let b = s.makeBody(configuration: FXButtonConf(label: l)); return MV { fxRender(b, $0) } }
    var body: Never { return fatalError() }
}
struct Link: View, FXPrim { let t: String, u: URL; init(_ t: String, destination: URL) { self.t = t; u = destination }
    func nodes(_ c: C) -> [N] { let n = N("a", "t", text: t); n.attr("href", u.absoluteString); n.attr("target", "_blank"); n.attr("rel", "noopener noreferrer"); return [n] }
    var body: Never { return fatalError() } }
struct Menu: View, FXPrim { let m: MV, l: MV; init(@ViewBuilder content: () -> MV, @ViewBuilder label: () -> MV) { m = content(); l = label() }
    func nodes(_ c: C) -> [N] { let c = c.sub("M"); var ci = c; ci.env.button = nil; let b = N("button", "b1", l.r(ci.sub(1))); b.attr("data-menu", c.id); b.gw = b.kids.contains { $0.gw }
        let n = N("div", "menu", [b, N("div", "pop", m.r(ci.sub(2)))]); n.attr("id", "m" + c.id); n.gw = b.gw; return [n] }
    var body: Never { return fatalError() } }
struct Toggle: View, FXPrim { let b: Binding<Bool>, m: MV
    init(isOn: Binding<Bool>, @ViewBuilder label: () -> MV) { b = isOn; m = label() }
    init(_ t: String, isOn: Binding<Bool>) { b = isOn; m = MV { Text(t).nodes($0) } }
    func nodes(_ c: C) -> [N] {
        let c = c.sub("TG"), on = b.wrappedValue, sw = N("button", "sw" + (on ? " on" : "")), b = b
        sw.attr("data-t", c.id); sw.attr("role", "switch"); sw.attr("aria-checked", on ? "true" : "false")
        FXR.taps[c.id] = { _ in b.wrappedValue = !b.wrappedValue }
        if c.env.labelsHidden { return [sw] }
        let l = N("div", "f gw", m.r(c.sub(1))), n = N("div", "h", [l, sw]); n.set("gap", "10px"); n.gw = true; return [n]
    }
    var body: Never { return fatalError() } }
struct Stepper: View, FXPrim { let t: MV, up: (() -> Void)?, dn: (() -> Void)?
    init(_ t: String, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?) { self.t = MV { Text(t).nodes($0) }; up = onIncrement; dn = onDecrement }
    init<V: Strideable>(_ t: String, value: Binding<V>, in r: ClosedRange<V>, step: V.Stride = 1) { self.init(value: value, in: r, step: step) { Text(t) } }
    init<V: Strideable>(_ t: String, value: Binding<V>, step: V.Stride = 1) { self.t = MV { Text(t).nodes($0) }; up = { value.wrappedValue = value.wrappedValue.advanced(by: step) }; dn = { value.wrappedValue = value.wrappedValue.advanced(by: 0 - step) } }
    init<V: Strideable>(value: Binding<V>, in r: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> MV) {
        t = label()
        func snap(_ v: V) -> V { if let d = v as? Double { return ((d * 1e6).rounded() / 1e6) as! V }; return v }
        up = { let v = snap(value.wrappedValue.advanced(by: step)); value.wrappedValue = min(max(v, r.lowerBound), r.upperBound) }
        dn = { let v = snap(value.wrappedValue.advanced(by: 0 - step)); value.wrappedValue = min(max(v, r.lowerBound), r.upperBound) }
    }
    func nodes(_ c: C) -> [N] {
        let c = c.sub("SP"), a = N("button", "", text: "−"), b = N("button", "", text: "+"), u = up, d = dn
        a.attr("data-t", c.id + "d"); b.attr("data-t", c.id + "u"); a.attr("aria-label", "less"); b.attr("aria-label", "more")
        FXR.taps[c.id + "d"] = { _ in d?() }; FXR.taps[c.id + "u"] = { _ in u?() }
        let s = N("div", "step", [a, b])
        if c.env.labelsHidden { return [s] }
        let n = N("div", "h", [N("div", "f gw", t.r(c.sub(1))), s]); n.gw = true; return [n]
    }
    var body: Never { return fatalError() } }
struct Picker<T: Hashable>: View, FXPrim { let s: Binding<T>, m: MV
    init(_ t: String, selection: Binding<T>, @ViewBuilder content: () -> MV) { s = selection; m = content() }
    init<L: View>(selection: Binding<T>, label: L, @ViewBuilder content: () -> MV) { s = selection; m = content() }
    func nodes(_ c: C) -> [N] {
        let c = c.sub("PK"), opts = m.r(c.sub(1)).filter { $0.tagValue != nil }, cur = AnyHashable(s.wrappedValue), s = s
        func txt(_ n: N) -> String { (n.text ?? "") + n.kids.map(txt).joined(separator: " ") }
        let vals = opts.map { $0.tagValue! }
        func pick(_ i: Int) { if i >= 0, i < vals.count, let v = vals[i].base as? T { s.wrappedValue = v } }
        if c.env.picker == 1 {
            let n = N("div", "seg"); n.gw = true
            for (i, o) in opts.enumerated() {
                let b = N("button", vals[i] == cur ? "on" : "", text: txt(o)); b.attr("data-t", c.id + "_\(i)"); FXR.taps[c.id + "_\(i)"] = { _ in pick(i) }; n.kids.append(b)
            }
            return [n]
        }
        let n = N("select", "sel")
        for (i, o) in opts.enumerated() { let q = N("option", "", text: txt(o)); q.attr("value", "\(i)"); if vals[i] == cur { q.attr("selected", "") }; n.kids.append(q) }
        n.attr("data-c", c.id); FXR.taps[c.id] = { v in pick(Int(v) ?? -1) }
        return [n]
    }
    var body: Never { return fatalError() } }
struct FXField: View, FXPrim { let ph: String, b: Binding<String>, secret: Bool
    func nodes(_ c: C) -> [N] {
        let c = c.sub("TF"), n = N("input", "in" + (c.env.field == 1 ? " rb" : "")), b = b, sub = c.env.onSubmit; n.gw = true
        n.attr("id", "i" + c.id); n.attr("data-c", c.id); n.attr("type", secret ? "password" : "text"); n.attr("placeholder", ph); n.attr("value", b.wrappedValue)
        n.attr("autocomplete", secret ? "new-password" : "off"); n.attr("spellcheck", "false")
        FXR.taps[c.id] = { v in if v.hasPrefix("\u{1}") { b.wrappedValue = String(v.dropFirst()); sub?() } else { b.wrappedValue = v } }
        return [n]
    }
    var body: Never { return fatalError() } }
@MainActor func TextField(_ p: String, text: Binding<String>, prompt: (any View)? = nil) -> FXField {
    var ph = p
    if ph.isEmpty, let q = prompt { ph = fxRender(AnyView(q), C()).first?.text ?? "" }
    return FXField(ph: ph, b: text, secret: false)
}
@MainActor func SecureField(_ p: String, text: Binding<String>, prompt: (any View)? = nil) -> FXField { FXField(ph: p, b: text, secret: true) }

// MARK: state
protocol FXLink { func link(_ key: UInt64) }
final class FXBox<T> { var v: T { didSet { FXHost.dirty = true } }; init(_ v: T) { self.v = v } }
final class FXRef<T> { var box: FXBox<T>?; let make: () -> T; init(_ m: @escaping () -> T) { make = m }
    var b: FXBox<T> { if let x = box { return x }; let x = FXBox(make()); box = x; return x }
    @MainActor func link(_ k: UInt64) { FXR.usedNow.insert(k); if let x = FXR.states[k] as? FXBox<T> { box = x } else { FXR.states[k] = b } } }
@propertyWrapper struct State<T>: FXLink { let ref: FXRef<T>
    init(wrappedValue v: T) { ref = FXRef { v } }; init(initialValue v: T) { ref = FXRef { v } }
    var wrappedValue: T { get { ref.b.v } nonmutating set { ref.b.v = newValue } }
    var projectedValue: Binding<T> { let r = ref; return Binding(get: { r.b.v }, set: { r.b.v = $0 }) }
    func link(_ k: UInt64) { MainActor.assumeIsolated { ref.link(k) } } }
extension State where T: ExpressibleByNilLiteral { init() { self.init(wrappedValue: nil) } }
@propertyWrapper struct FocusState<T>: FXLink { let ref: FXRef<T>
    init() where T == Bool { ref = FXRef { false } }
    var wrappedValue: T { get { ref.b.v } nonmutating set { ref.b.v = newValue } }
    var projectedValue: Binding<T> { let r = ref; return Binding(get: { r.b.v }, set: { r.b.v = $0 }) }
    func link(_ k: UInt64) { MainActor.assumeIsolated { ref.link(k) } } }
@propertyWrapper struct StateObject<T: ObservableObject>: FXLink { let ref: FXRef<T>
    init(wrappedValue f: @autoclosure @escaping () -> T) { ref = FXRef(f) }
    var wrappedValue: T { ref.b.v }
    var projectedValue: FXObj<T> { FXObj(o: ref.b.v) }
    func link(_ k: UInt64) { MainActor.assumeIsolated { ref.link(k) } } }
@dynamicMemberLookup struct FXObj<T: AnyObject> { let o: T; subscript<V>(dynamicMember k: ReferenceWritableKeyPath<T, V>) -> Binding<V> { let o = o; return Binding(get: { o[keyPath: k] }, set: { o[keyPath: k] = $0; FXHost.dirty = true }) } }
@propertyWrapper struct ObservedObject<T: ObservableObject> { var wrappedValue: T; init(wrappedValue: T) { self.wrappedValue = wrappedValue }; var projectedValue: FXObj<T> { FXObj(o: wrappedValue) } }
@propertyWrapper struct Binding<T> { let get: () -> T, put: (T) -> Void
    init(get: @escaping () -> T, set: @escaping (T) -> Void) { self.get = get; put = set }
    static func constant(_ v: T) -> Binding<T> { Binding(get: { v }, set: { _ in }) }
    var wrappedValue: T { get { get() } nonmutating set { put(newValue); FXHost.dirty = true } }
    var projectedValue: Binding<T> { self } }

// MARK: colours, fonts, shapes
protocol ShapeStyle { var css: String { get } }
struct Color: ShapeStyle, View, FXPrim, Equatable, Hashable {
    let r: Double, g: Double, b: Double, a: Double
    nonisolated init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    nonisolated init(red: Double, green: Double, blue: Double, opacity: Double = 1) { self.init(red * 255, green * 255, blue * 255, opacity) }
    nonisolated init(white: Double, opacity: Double = 1) { self.init(white * 255, white * 255, white * 255, opacity) }
    nonisolated init(_ u: UIColor) { self = u.c }
    nonisolated func opacity(_ o: Double) -> Color { Color(r, g, b, a * o) }
    nonisolated var css: String { a >= 0.999 ? String(format: "rgb(%.0f,%.0f,%.0f)", r, g, b) : String(format: "rgba(%.0f,%.0f,%.0f,%.3f)", r, g, b, a) }
    nonisolated static let white = Color(255, 255, 255), black = Color(0, 0, 0), clear = Color(0, 0, 0, 0), red = Color(255, 69, 58), green = Color(48, 209, 88), yellow = Color(255, 214, 10), orange = Color(255, 159, 10), blue = Color(10, 132, 255), gray = Color(142, 142, 147), cyan = Color(100, 210, 255), purple = Color(191, 90, 242), pink = Color(255, 55, 95), mint = Color(102, 212, 207), teal = Color(64, 200, 224), indigo = Color(94, 92, 230), brown = Color(172, 142, 104), primary = Color(255, 255, 255), secondary = Color(235, 235, 245, 0.6)
    func nodes(_ c: C) -> [N] { FXShape(radius: "0", fill: css).nodes(c) }
    var body: Never { return fatalError() }
}
extension ShapeStyle where Self == Color { static var white: Color { Color.white }; static var black: Color { Color.black }; static var clear: Color { Color.clear }; static var red: Color { Color.red }; static var green: Color { Color.green }; static var yellow: Color { Color.yellow }; static var orange: Color { Color.orange }; static var blue: Color { Color.blue }; static var gray: Color { Color.gray }; static var cyan: Color { Color.cyan }; static var purple: Color { Color.purple }; static var pink: Color { Color.pink }; static var secondary: Color { Color.secondary }; static var primary: Color { Color.primary }; static var mint: Color { Color.mint }; static var teal: Color { Color.teal }; static var indigo: Color { Color.indigo }; static var brown: Color { Color.brown } }
enum UnitPoint { case top, bottom, leading, trailing, center, topLeading, bottomTrailing, topTrailing, bottomLeading }
struct LinearGradient: ShapeStyle, View, FXPrim { let css: String
    nonisolated init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) { let d = (startPoint == .leading ? "90deg" : (startPoint == .topLeading ? "135deg" : "180deg")); css = "linear-gradient(" + d + "," + colors.map(\.css).joined(separator: ",") + ")" }
    func nodes(_ c: C) -> [N] { FXShape(radius: "0", fill: css).nodes(c) }
    var body: Never { return fatalError() } }
struct Font { var css: [(String, String)]
    enum Weight { case regular, medium, semibold, bold, heavy, light, black; var n: String { switch self { case .light: return "300"; case .regular: return "400"; case .medium: return "500"; case .semibold: return "600"; case .bold: return "700"; case .heavy: return "800"; case .black: return "900" } } }
    enum Design { case `default`, rounded, monospaced, serif }
    static func system(size: CGFloat, weight: Weight = .regular, design: Design = .default) -> Font { var f = Font(css: [("font-size", px(max(size, 10))), ("font-weight", weight.n)]); if design == .monospaced { f.css.append(("font-family", "var(--mono)")) }; return f }
    static func system(_ f: Font, design: Design = .default, weight: Weight? = nil) -> Font { var g = weight.map { f.weight($0) } ?? f; if design == .monospaced { g = g.monospaced() }; return g }
    private static func z(_ s: Double, _ w: String = "400") -> Font { Font(css: [("font-size", px(s)), ("font-weight", w)]) }
    static let caption2 = z(12), caption = z(13), footnote = z(13), subheadline = z(15), callout = z(16), body = z(16), headline = z(17, "600"), title3 = z(20), title2 = z(22), title = z(28), largeTitle = z(34)
    func weight(_ w: Weight) -> Font { var f = self; f.css.removeAll { $0.0 == "font-weight" }; f.css.append(("font-weight", w.n)); return f }
    func bold() -> Font { weight(.bold) }
    func monospacedDigit() -> Font { var f = self; f.css.append(("font-variant-numeric", "tabular-nums")); return f }
    func monospaced() -> Font { var f = self; f.css.append(("font-family", "var(--mono)")); return f } }
struct StrokeStyle { var lineWidth: CGFloat = 1, dash: [CGFloat] = [] }
enum RoundedCornerStyle { case continuous, circular }
@MainActor protocol Shape: View { nonisolated var radius: String { get } }
struct FXShape: Shape, FXPrim { let radius: String; var fill: String? = nil, stroke: (String, CGFloat, Bool)? = nil
    nonisolated init(radius: String, fill: String? = nil, stroke: (String, CGFloat, Bool)? = nil) { self.radius = radius; self.fill = fill; self.stroke = stroke }
    func nodes(_ c: C) -> [N] { let n = N("div", "shp"); n.gw = true; n.gh = true; n.shape = self; paint(n); return [n] }
    @MainActor func paint(_ n: N) { if radius != "0" { n.set("border-radius", radius) }; if let f = fill { n.set("background", f) }; if let s = stroke { n.set("box-shadow", "inset 0 0 0 \(px(s.1)) \(s.0)") } }
    var body: Never { return fatalError() } }
extension Shape {
    func fill<S: ShapeStyle>(_ s: S) -> FXShape { FXShape(radius: radius, fill: s.css) }
    func stroke<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> FXShape { FXShape(radius: radius, stroke: (s.css, lineWidth, false)) }
    func stroke<S: ShapeStyle>(_ s: S, style: StrokeStyle) -> FXShape { FXShape(radius: radius, stroke: (s.css, style.lineWidth, !style.dash.isEmpty)) }
    func strokeBorder<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> FXShape { stroke(s, lineWidth: lineWidth) }
}
struct Circle: Shape, FXPrim { nonisolated init() {}; nonisolated var radius: String { "50%" }; func nodes(_ c: C) -> [N] { FXShape(radius: radius, fill: "currentColor").nodes(c) }; var body: Never { return fatalError() } }
struct Capsule: Shape, FXPrim { nonisolated init(style: RoundedCornerStyle = .continuous) {}; nonisolated var radius: String { "999px" }; func nodes(_ c: C) -> [N] { FXShape(radius: radius, fill: "currentColor").nodes(c) }; var body: Never { return fatalError() } }
struct Rectangle: Shape, FXPrim { nonisolated init() {}; nonisolated var radius: String { "0" }; func nodes(_ c: C) -> [N] { FXShape(radius: radius, fill: "currentColor").nodes(c) }; var body: Never { return fatalError() } }
struct RoundedRectangle: Shape, FXPrim { let cr: CGFloat; nonisolated init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) { cr = cornerRadius }; nonisolated var radius: String { px(cr) }; func nodes(_ c: C) -> [N] { FXShape(radius: radius, fill: "currentColor").nodes(c) }; var body: Never { return fatalError() } }

// MARK: modifiers
enum TextAlignment: String { case leading = "left", center = "center", trailing = "right" }
struct Edge { struct Set: OptionSet { let rawValue: Int; static let top = Set(rawValue: 1), bottom = Set(rawValue: 2), leading = Set(rawValue: 4), trailing = Set(rawValue: 8), horizontal: Set = [.leading, .trailing], vertical: Set = [.top, .bottom], all: Set = [.horizontal, .vertical] } }
enum VerticalEdge { case top, bottom }
enum Visibility { case hidden, visible, automatic }
enum FXBar { case navigationBar, tabBar, scrollContent }
enum FXTitleMode { case large, inline, automatic }
enum FXNoCaps { case never, sentences, characters, words }
enum FXKeys { case decimalPad, numberPad, URL, `default`, asciiCapable, numbersAndPunctuation }
enum FXScheme { case dark, light }
struct FXTraits: OptionSet, ExpressibleByArrayLiteral { let rawValue: Int; static let isSelected = FXTraits(rawValue: 1), isButton = FXTraits(rawValue: 2) }
enum FXPick { case segmented, menu, automatic, inline }
enum FXFieldStyle { case roundedBorder, plain, automatic }
enum FXPlace { case topBarTrailing, topBarLeading, automatic, principal }
struct ToolbarItem: View, FXPrim { let m: MV; init(placement: FXPlace = .automatic, @ViewBuilder content: () -> MV) { m = content() }; func nodes(_ c: C) -> [N] { m.r(c) }; var body: Never { return fatalError() } }

extension View {
    private func mod(_ f: @escaping @MainActor (N) -> N) -> MV { MV { c in let ns = fxRender(self, c); return ns.isEmpty ? [] : [f(one(ns))] } }
    private func each(_ f: @escaping @MainActor (N) -> Void) -> MV { MV { c in let ns = fxRender(self, c); ns.forEach(f); return ns } }
    private func env(_ f: @escaping (inout FXEnv) -> Void) -> MV { MV { c in var d = c; f(&d.env); return fxRender(self, d) } }
    private func same() -> MV { MV { fxRender(self, $0) } }
    // text (inherited by everything inside, an inner setting wins)
    func font(_ f: Font?) -> MV { each { n in for (k, v) in f?.css ?? [] where !n.has(k) { n.set(k, v) } } }
    func bold() -> MV { each { if !$0.has("font-weight") { $0.set("font-weight", "700") } } }
    func fontWeight(_ w: Font.Weight?) -> MV { each { if !$0.has("font-weight") { $0.set("font-weight", w?.n ?? "400") } } }
    func monospacedDigit() -> MV { each { $0.set("font-variant-numeric", "tabular-nums") } }
    func foregroundColor(_ c: Color?) -> MV { each { n in if let c = c, !n.has("color") { n.set("color", c.css) } } }
    func foregroundStyle<S: ShapeStyle>(_ s: S) -> MV { each { if !$0.has("color") { $0.set("color", s.css) } } }
    func foregroundStyle<S: ShapeStyle, T: ShapeStyle>(_ s: S, _ t: T) -> MV { each { if !$0.has("color") { $0.set("color", t.css) } } }
    func tint(_ c: Color?) -> MV { each { n in if let c = c, !n.has("--tint") { n.set("--tint", c.css) } } }
    func lineLimit(_ l: Int?) -> MV { each { n in guard let l = l, n.text != nil, !n.has("-webkit-line-clamp") else { return }; n.cls.append("cl"); n.set("-webkit-line-clamp", "\(l)") } }
    func multilineTextAlignment(_ a: TextAlignment) -> MV { each { $0.set("text-align", a.rawValue) } }
    func minimumScaleFactor(_ f: CGFloat) -> MV { same() }
    func fixedSize() -> MV { each { $0.cls.append("fx") } }
    func fixedSize(horizontal h: Bool, vertical v: Bool) -> MV { h ? fixedSize() : same() }
    // boxes
    func padding(_ v: CGFloat) -> MV { padding(.all, v) }
    func padding(_ e: Edge.Set = .all, _ v: CGFloat? = nil) -> MV {
        mod { k in
            let p = v ?? 16, sides: [(Edge.Set, String)] = [(.top, "top"), (.bottom, "bottom"), (.leading, "left"), (.trailing, "right")]
            if p < 0 { if k.gw && k.shape == nil { return k }; for (s, n) in sides where e.contains(s) { k.set("margin-" + n, px(p)) }; return k }
            let sealed = k.tag == "input" || ["shp", "sw", "seg", "step", "z"].contains(k.cls.first ?? "") || k.has("background") || k.has("box-shadow") || k.has("width") || k.has("height") || k.has("overflow") || sides.contains { e.contains($0.0) && k.has("padding-" + $0.1) }
            let n = sealed ? wrap(k) : k
            for (s, m) in sides where e.contains(s) { n.set("padding-" + m, px(p)) }
            return n
        }
    }
    func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> MV {
        mod { k in
            let n = N("div", "f", [k]); n.tagValue = k.tagValue; n.gw = width == nil && k.gw; n.gh = height == nil && k.gh
            n.set("justify-content", alignment.h.css); n.set("align-items", alignment.v.css)
            if let w = width { n.set("width", px(w)); n.set("flex-shrink", "0") }
            if let h = height { n.set("height", px(h)) }
            return n
        }
    }
    func frame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> MV {
        mod { k in
            let n = N("div", "f", [k]); n.tagValue = k.tagValue; n.gw = maxWidth != nil || k.gw; n.gh = (maxHeight ?? 0).isInfinite || k.gh
            n.set("justify-content", alignment.h.css); n.set("align-items", alignment.v.css)
            if alignment.h != .center, k.gw == false { n.set("text-align", alignment.h == .leading ? "left" : "right") }
            if let w = minWidth, w > 0 { n.set("min-width", px(w)) }
            if let w = maxWidth, w.isFinite { n.set("max-width", px(w)) }
            if let h = minHeight, h > 0 { n.set("min-height", px(h)) }
            if let h = maxHeight, h.isFinite { n.set("max-height", px(h)) }
            return n
        }
    }
    private func paint(_ b: @escaping @MainActor (C) -> [N], _ a: Alignment) -> MV {
        MV { c in
            var k = one(fxRender(self, c)); let ns = b(c.sub("bg"))
            if ns.isEmpty { return [k] }
            if ns.count == 1, let s = ns[0].shape, ns[0].kids.isEmpty {
                if k.has("background") || k.has("border-radius") || k.shape != nil { k = wrap(k) }
                s.paint(k); return [k]
            }
            let l = N("div", "bgl", ns); l.set("justify-content", a.h.css); l.set("align-items", a.v.css)
            if k.tag == "input" || k.cls.contains("lay") { k = wrap(k) }
            k.cls.append("lay"); k.kids.insert(l, at: 0); return [k]
        }
    }
    func background<V: View>(_ v: V, alignment: Alignment = .center) -> MV { paint({ fxRender(v, $0) }, alignment) }
    func background(alignment: Alignment = .center, @ViewBuilder _ content: () -> MV) -> MV { let m = content(); return paint({ m.r($0) }, alignment) }
    func background<S: ShapeStyle, P: Shape>(_ s: S, in p: P) -> MV { background(p.fill(s)) }
    func overlay<V: View>(_ v: V, alignment: Alignment = .center) -> MV { overlay(alignment: alignment) { v } }
    func overlay(alignment: Alignment = .center, @ViewBuilder _ content: () -> MV) -> MV {
        let m = content()
        return MV { c in
            var k = one(fxRender(self, c)); let ns = m.r(c.sub("ov"))
            if ns.isEmpty { return [k] }
            if ns.count == 1, let s = ns[0].shape, s.fill == nil, let st = s.stroke, !ns[0].has("margin-top"), !k.has("box-shadow"), k.tag != "input", !k.has("border-radius") || k.css.contains(where: { $0.0 == "border-radius" && $0.1 == s.radius }) {
                k.set("box-shadow", "inset 0 0 0 \(px(st.1)) \(st.0)"); if s.radius != "0" { k.set("border-radius", s.radius) }; return [k]
            }
            let l = N("div", "ovl", ns); l.set("justify-content", alignment.h.css); l.set("align-items", alignment.v.css)
            if k.tag == "input" || k.tag == "i" || k.shape != nil { k = wrap(k) }
            k.cls.append("lay"); k.kids.append(l); return [k]
        }
    }
    func clipShape<S: Shape>(_ s: S) -> MV { mod { k in let n = k.has("border-radius") ? wrap(k) : k; n.set("border-radius", s.radius); n.set("overflow", "hidden"); return n } }
    func cornerRadius(_ r: CGFloat) -> MV { mod { k in let n = k.has("border-radius") ? wrap(k) : k; n.set("border-radius", px(r)); return n } }
    func opacity(_ o: Double) -> MV { mod { k in let n = k.has("opacity") ? wrap(k) : k; n.set("opacity", String(format: "%.2f", o)); return n } }
    func disabled(_ d: Bool) -> MV { mod { k in if d { k.cls.append("dis") }; return k } }
    func offset(x: CGFloat = 0, y: CGFloat = 0) -> MV { each { $0.set("transform", "translate(\(px(x)),\(px(y)))") } }
    func scaleEffect(_ s: CGFloat) -> MV { each { $0.set("transform", "scale(\(s))") } }
    func shadow(color: Color = .black, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> MV { same() }
    func modifier<M: ViewModifier>(_ m: M) -> MV { let b = m.body(content: MV { fxRender(self, $0) }); return MV { fxRender(b, $0) } }
    func id<I: Hashable>(_ i: I) -> MV { MV { fxRender(self, $0.sub(String(describing: i))) } }
    func tag<T: Hashable>(_ t: T) -> MV { each { $0.tagValue = AnyHashable(t) } }
    // settings that travel down
    func labelsHidden() -> MV { env { $0.labelsHidden = true } }
    func pickerStyle(_ p: FXPick) -> MV { env { $0.picker = p == .segmented ? 1 : 0 } }
    func textFieldStyle(_ p: FXFieldStyle) -> MV { env { $0.field = p == .roundedBorder ? 1 : 0 } }
    func buttonStyle<S: ButtonStyle>(_ s: S) -> MV { env { if $0.button == nil { $0.button = s } } }
    func onSubmit(_ f: @escaping () -> Void) -> MV { env { $0.onSubmit = f } }
    // events
    func onTapGesture(count: Int = 1, perform f: @escaping () -> Void) -> MV { MV { c in let k = one(fxRender(self, c)), id = c.sub("tap").id; k.attr(count == 2 ? "data-t2" : "data-t", id); k.cls.append("tap"); FXR.taps[id] = { _ in f() }; return [k] } }
    func onAppear(perform f: (() -> Void)? = nil) -> MV { MV { c in let ns = fxRender(self, c); if let f = f { FXR.appear(c.sub("app").path, f) }; return ns } }
    func onDisappear(perform f: (() -> Void)? = nil) -> MV { MV { c in let ns = fxRender(self, c), p = c.sub("dis").path; FXR.seenNow.insert(p); FXR.seen[p] = (f, nil); return ns } }
    func task(_ f: @escaping @MainActor () async -> Void) -> MV { MV { c in let ns = fxRender(self, c), p = c.sub("task").path; FXR.seenNow.insert(p); if FXR.seen[p] == nil { FXR.seen[p] = (nil, Task { await f() }) }; return ns } }
    private func change<V: Equatable>(_ v: V, _ initial: Bool, _ f: @escaping (V, V) -> Void) -> MV {
        MV { c in
            let ns = fxRender(self, c), p = c.sub("chg" + String(describing: V.self) ).path
            FXR.seenNow.insert(p)
            if FXR.seen[p] == nil { FXR.seen[p] = (nil, nil); FXR.changes[p] = v; if initial { FXR.after.append { f(v, v) } } }
            else if let o = FXR.changes[p] as? V, o != v { FXR.changes[p] = v; FXR.after.append { f(o, v) } }
            return ns
        }
    }
    func onChange<V: Equatable>(of v: V, initial: Bool = false, _ f: @escaping (V, V) -> Void) -> MV { change(v, initial, f).idShift() }
    func onChange<V: Equatable>(of v: V, perform f: @escaping (V) -> Void) -> MV { change(v, false) { _, n in f(n) }.idShift() }
    func onChange<V: Equatable>(of v: V, initial: Bool = false, _ f: @escaping () -> Void) -> MV { change(v, initial) { _, _ in f() }.idShift() }
    fileprivate func idShift() -> MV { MV { fxRender(self, $0.sub(3)) } }          // two .onChange of the same type on one view stay apart
    func onReceive(_ t: FXTimerPublisher, perform f: @escaping (Date) -> Void) -> MV {
        MV { c in
            let ns = fxRender(self, c), p = c.sub("rcv").path; FXR.seenNow.insert(p)
            if FXR.seen[p] == nil { FXR.seen[p] = (nil, Task { while !Task.isCancelled { try? await fxSleep(nanoseconds: UInt64(t.every * 1e9)); if !Task.isCancelled { f(Date()) } } }) }
            return ns
        }
    }
    func refreshable(_ f: @escaping @MainActor () async -> Void) -> MV { MV { c in let ns = fxRender(self, c), id = c.sub("rf").id; FXR.refresh = id; FXR.taps[id] = { _ in Task { await f() } }; return ns } }
    // titles, bars, pop-ups
    func navigationTitle(_ t: String) -> MV { MV { c in let ns = fxRender(self, c); FXR.title = t; return ns } }
    func toolbar(@ViewBuilder content: () -> MV) -> MV { let m = content(); return MV { c in let ns = fxRender(self, c); FXR.bar += m.r(c.sub("tb")); return ns } }
    func safeAreaInset(edge: VerticalEdge, spacing: CGFloat? = nil, @ViewBuilder content: () -> MV) -> MV { let m = content(); return MV { c in [N("div", "tabs", m.r(c.sub("sai")))] + fxRender(self, c) } }
    private func modal(_ c: C, _ title: String, _ kids: [N], wide: Bool, close: @escaping () -> Void) {
        let id = c.sub("close").id, x = N("button", "tool", text: "Close"); x.attr("data-t", id); FXR.taps[id] = { _ in close() }
        FXR.overlays.append(N("div", "modal", [N("div", wide ? "sheet wide" : "sheet", (title.isEmpty ? [] : [N("h2", "", text: title)]) + kids + (wide ? [x] : []))]))
    }
    func fullScreenCover(isPresented p: Binding<Bool>, @ViewBuilder content: @escaping () -> MV) -> MV { MV { c in let ns = fxRender(self, c); if p.wrappedValue { modal(c, "", content().r(c.sub("fsc")), wide: true) { p.wrappedValue = false } }; return ns } }
    func sheet(isPresented p: Binding<Bool>, @ViewBuilder content: @escaping () -> MV) -> MV { fullScreenCover(isPresented: p, content: content) }
    func sheet<I: Identifiable>(item p: Binding<I?>, @ViewBuilder content: @escaping (I) -> MV) -> MV {
        MV { c in let ns = fxRender(self, c)
            if let i = p.wrappedValue { let k = content(i).r(c.sub("sh")); if k.first?.cls.first == "share" { FXR.after.append { p.wrappedValue = nil } } else { modal(c, "", k, wide: true) { p.wrappedValue = nil } } }
            return ns }
    }
    private func ask(_ t: String, _ p: Binding<Bool>, _ a: @escaping () -> MV, _ m: @escaping () -> MV) -> MV {
        MV { c in let ns = fxRender(self, c)
            if p.wrappedValue { var d = c.sub("ask"); d.env = FXEnv(); d.env.button = FXPlain(k: 2); d.env.afterTap = { p.wrappedValue = false }
                let b = N("div", "h btns", a().r(d.sub(1))); modal(c, t, m().r(d.sub(2)) + [b], wide: false) {} }
            return ns }
    }
    func alert(_ t: String, isPresented p: Binding<Bool>, @ViewBuilder actions: @escaping () -> MV, @ViewBuilder message: @escaping () -> MV) -> MV { ask(t, p, actions, message) }
    func confirmationDialog(_ t: String, isPresented p: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> MV) -> MV { ask(t, p, actions) { MV { _ in [] } } }
    func confirmationDialog(_ t: String, isPresented p: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> MV, @ViewBuilder message: @escaping () -> MV) -> MV { ask(t, p, actions, message) }
    func fileImporter(isPresented p: Binding<Bool>, allowedContentTypes: [UTType], onCompletion f: @escaping (Result<URL, Error>) -> Void) -> MV {
        MV { c in let ns = fxRender(self, c), id = c.sub("imp").id
            FXR.taps[id] = { v in let u = URL(fileURLWithPath: "/tmp/import.csv"); FXFiles.m[u.path] = Data(v.utf8); f(.success(u)) }
            if p.wrappedValue { FXR.after.append { p.wrappedValue = false; FXHost.send("pickfile", [("id", id)]) } }
            return ns }
    }
    // no meaning on a PC
    func contentShape<S: Shape>(_ s: S) -> MV { same() }
    func ignoresSafeArea(edges: Edge.Set = .all) -> MV { same() }
    func allowsHitTesting(_ b: Bool) -> MV { same() }
    func accessibilityLabel(_ s: String) -> MV { each { $0.attr("title", s) } }
    func accessibilityAddTraits(_ t: FXTraits) -> MV { same() }
    func navigationBarTitleDisplayMode(_ m: FXTitleMode) -> MV { same() }
    func toolbarBackground(_ v: Visibility, for: FXBar) -> MV { same() }
    func toolbarBackgroundVisibility(_ v: Visibility, for: FXBar) -> MV { same() }
    func toolbar(_ v: Visibility, for: FXBar) -> MV { same() }
    func scrollContentBackground(_ v: Visibility) -> MV { same() }
    func contentMargins(_ e: Edge.Set, _ v: CGFloat, for: FXBar) -> MV { same() }
    func preferredColorScheme(_ s: FXScheme) -> MV { same() }
    func statusBarHidden(_ b: Bool = true) -> MV { same() }
    func keyboardType(_ k: FXKeys) -> MV { same() }
    func textInputAutocapitalization(_ k: FXNoCaps) -> MV { same() }
    func autocorrectionDisabled(_ b: Bool = true) -> MV { same() }
    func focused(_ b: Binding<Bool>) -> MV { same() }
    func resizable() -> MV { same() }
    func scaledToFill() -> MV { same() }
    func scaledToFit() -> MV { same() }
}
struct UTType { static let commaSeparatedText = UTType(), plainText = UTType(), tabSeparatedText = UTType(), data = UTType() }

// MARK: web charts (an iframe per web view) and the share sheet (a download)
struct UIColor: Equatable, Sendable { let c: Color; init(_ c: Color) { self.c = c }; init(red: Double, green: Double, blue: Double, alpha: Double) { c = Color(red: red, green: green, blue: blue, opacity: alpha) }; static let clear = UIColor(Color.clear), white = UIColor(Color.white) }
struct CGRect { static let zero = CGRect(x: 0, y: 0, width: 0, height: 0); init(x: Double, y: Double, width: Double, height: Double) {} }
class UIView { var backgroundColor: UIColor?; var isOpaque = false; init() {} }
final class WKPrefs { var allowsContentJavaScript = true }
final class WKWebViewConfiguration { var allowsInlineMediaPlayback = false; var defaultWebpagePreferences = WKPrefs(); var userContentController = WKUserContentController(); init() {} }
@MainActor protocol WKScriptMessageHandler: AnyObject { func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) }
final class WKUserContentController { var h: WKScriptMessageHandler?; init() {}; func add(_ x: WKScriptMessageHandler, name: String) { h = x }; func removeScriptMessageHandler(forName: String) { h = nil } }
struct WKScriptMessage { let body: Any }
@MainActor protocol WKNavigationDelegate: AnyObject {}
enum WKNavigationActionPolicy { case cancel, allow }
struct WKNavigationAction { enum T { case linkActivated, other }; let request: URLRequest, navigationType: T, targetFrame: Int? }
final class FXScroll { var isScrollEnabled = true, bounces = true; var backgroundColor: UIColor? }
final class WKWebView: UIView {
    nonisolated(unsafe) static var all: [Int: WKWebView] = [:], next = 1
    let configuration: WKWebViewConfiguration, scrollView = FXScroll(), wid: Int
    weak var navigationDelegate: WKNavigationDelegate?
    init(frame: CGRect, configuration: WKWebViewConfiguration) { self.configuration = configuration; wid = WKWebView.next; WKWebView.next += 1; super.init(); WKWebView.all[wid] = self }
    func loadHTMLString(_ s: String, baseURL: URL?) { FXHost.send("web", [("html", s)], raw: [("w", "\(wid)")]) }
    func loadFileURL(_ u: URL, allowingReadAccessTo: URL) { FXHost.send("web", [("file", u.lastPathComponent)], raw: [("w", "\(wid)")]) }
    func evaluateJavaScript(_ s: String, completionHandler: ((Any?, Error?) -> Void)? = nil) { FXHost.send("js", [("s", s)], raw: [("w", "\(wid)")]) }
    @MainActor func post(_ m: [String: Any]) { configuration.userContentController.h?.userContentController(configuration.userContentController, didReceive: WKScriptMessage(body: m)) }
}
struct FXViewContext<Co> { let coordinator: Co }
@MainActor protocol UIViewRepresentable: View, FXPrim { associatedtype UIViewType: UIView; associatedtype Coordinator = Void; typealias Context = FXViewContext<Coordinator>
    func makeUIView(context: Context) -> UIViewType; func updateUIView(_ v: UIViewType, context: Context); func makeCoordinator() -> Coordinator }
extension UIViewRepresentable where Coordinator == Void { func makeCoordinator() {} }
extension UIViewRepresentable {
    var body: Never { return fatalError() }
    func nodes(_ c: C) -> [N] {
        let c = c.sub(String(describing: Self.self)), k = c.path
        let co = (FXR.webs[k] as? (UIViewType, Coordinator)) ?? { let q = makeCoordinator(); return (makeUIView(context: Context(coordinator: q)), q) }()
        FXR.webs[k] = co
        updateUIView(co.0, context: Context(coordinator: co.1))
        guard let w = co.0 as? WKWebView else { return [] }
        return [WebNode(w)]
    }
}
@MainActor func WebNode(_ w: WKWebView) -> N { let n = N("div", "web"); n.attr("data-w", "\(w.wid)"); n.gw = true; n.gh = true; return n }
struct PersistentWebViewContainer: View, FXPrim { let webView: WKWebView; func nodes(_ c: C) -> [N] { [WebNode(webView)] }; var body: Never { return fatalError() } }
final class UIActivityViewController { let items: [Any]; init(activityItems: [Any], applicationActivities: [Any]?) { items = activityItems } }
@MainActor protocol UIViewControllerRepresentable: View, FXPrim { associatedtype UIViewControllerType; typealias Context = FXViewContext<Void>; func makeUIViewController(context: Context) -> UIViewControllerType; func updateUIViewController(_ v: UIViewControllerType, context: Context) }
extension UIViewControllerRepresentable {
    var body: Never { return fatalError() }
    func nodes(_ c: C) -> [N] {
        if let a = makeUIViewController(context: Context(coordinator: ())) as? UIActivityViewController {
            for u in a.items.compactMap({ $0 as? URL }) { FXHost.send("save", [("name", u.lastPathComponent), ("text", String(decoding: FXFiles.m[u.path] ?? Data(), as: UTF8.self))]) }
        }
        return [N("div", "share")]
    }
}
