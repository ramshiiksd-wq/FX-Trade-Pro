import Foundation

// WINDOWS CORE, part 1: small stand-ins for the iOS services the phone app uses, so the phone's own Swift files run unchanged in the
// Windows window (WebAssembly). Everything that leaves the app goes through FXHost.out as a message for host.js.

// MARK: outgoing messages
enum FXHost {
    static var out: [String] = []                    // ready JSON objects
    static var dirty = true                          // something the screen shows may have changed
    static var defaultsReady = false
    static func esc(_ s: String) -> String {
        var o = [UInt8](); o.reserveCapacity(s.utf8.count + 16); o.append(34)
        let hex = Array("0123456789abcdef".utf8)
        for c in s.utf8 {
            switch c {
            case 34: o.append(92); o.append(34)
            case 92: o.append(92); o.append(92)
            case 10: o.append(92); o.append(110)
            case 13: o.append(92); o.append(114)
            case 9: o.append(92); o.append(116)
            case 0..<32: o += [92, 117, 48, 48, hex[Int(c >> 4)], hex[Int(c & 15)]]
            default: o.append(c)
            }
        }
        o.append(34)
        return String(decoding: o, as: UTF8.self)
    }
    static func send(_ type: String, _ f: [(String, String)] = [], raw: [(String, String)] = []) {
        var s = "{\"t\":" + esc(type)
        for (k, v) in f { s += "," + esc(k) + ":" + esc(v) }
        for (k, v) in raw { s += "," + esc(k) + ":" + v }
        out.append(s + "}")
    }
    // timers
    static var nextID = 1
    static var timers: [Int: () -> Void] = [:]
    @discardableResult static func after(_ ms: Double, _ f: @escaping () -> Void) -> Int {
        let id = nextID; nextID += 1
        timers[id] = f
        send("timer", raw: [("id", "\(id)"), ("ms", "\(Int(max(0, min(ms, 2_000_000_000))))")])
        return id
    }
    static func fire(_ id: Int) { if let f = timers.removeValue(forKey: id) { f() } }
    // network
    static var http: [Int: (Int, Data, [String: String], String?) -> Void] = [:]
}

func fxSleep(nanoseconds ns: UInt64) async throws {
    try Task.checkCancellation()
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in _ = FXHost.after(Double(ns) / 1_000_000) { c.resume() } }
    try Task.checkCancellation()
}

// MARK: UserDefaults (same keys as the phone; every change is saved by host.js)
final class UserDefaults {
    static let standard = UserDefaults(name: "")
    private static var suites: [String: UserDefaults] = [:]
    let name: String
    private var v: [String: Any] = [:]
    private init(name: String) { self.name = name }
    convenience init?(suiteName: String?) { self.init(name: "g:") }

    func load(_ m: [String: Any]) { v = m }
    var all: [String: Any] { v }
    func dictionaryRepresentation() -> [String: Any] { v }
    private func full(_ k: String) -> String { name + k }

    func object(forKey k: String) -> Any? { UserDefaults.standard.v[full(k)] }
    func string(forKey k: String) -> String? {
        let x = object(forKey: k)
        if let s = x as? String { return s }
        if let i = x as? Int { return "\(i)" }
        if let d = x as? Double { return "\(d)" }
        return nil
    }
    func bool(forKey k: String) -> Bool {
        switch object(forKey: k) {
        case let b as Bool: return b
        case let i as Int: return i != 0
        case let d as Double: return d != 0
        case let s as String: return ["yes", "true", "1"].contains(s.lowercased())
        default: return false
        }
    }
    func integer(forKey k: String) -> Int {
        switch object(forKey: k) {
        case let b as Bool: return b ? 1 : 0
        case let i as Int: return i
        case let d as Double: return d.isFinite ? Int(max(-2.1e9, min(2.1e9, d))) : 0
        case let s as String: return Int(s) ?? 0
        default: return 0
        }
    }
    func double(forKey k: String) -> Double {
        switch object(forKey: k) {
        case let b as Bool: return b ? 1 : 0
        case let i as Int: return Double(i)
        case let d as Double: return d
        case let s as String: return Double(s) ?? 0
        default: return 0
        }
    }
    func data(forKey k: String) -> Data? { object(forKey: k) as? Data }
    func array(forKey k: String) -> [Any]? { object(forKey: k) as? [Any] }
    func stringArray(forKey k: String) -> [String]? { object(forKey: k) as? [String] ?? (object(forKey: k) as? [Any])?.compactMap { $0 as? String } }
    func dictionary(forKey k: String) -> [String: Any]? { object(forKey: k) as? [String: Any] }
    func removeObject(forKey k: String) {
        guard UserDefaults.standard.v.removeValue(forKey: full(k)) != nil else { return }
        FXHost.dirty = true
        FXHost.send("def", [("k", full(k))], raw: [("v", "null")])
    }
    func set(_ x: Any?, forKey k: String) {
        guard let x0 = x else { removeObject(forKey: k); return }
        let val: Any
        switch x0 {
        case let f as Float: val = Double(f)
        case let f as CGFloat: val = Double(f)
        case let u as UInt: val = Int(u)
        case let i as Int64: val = Int(i)
        default: val = x0
        }
        guard let enc = Self.encode(val) else { return }
        let key = full(k)
        if let old = UserDefaults.standard.v[key], !(old is Data), Self.encode(old) == enc { return }
        UserDefaults.standard.v[key] = val
        FXHost.dirty = true
        FXHost.send("def", [("k", key)], raw: [("v", enc)])
    }
    @discardableResult func synchronize() -> Bool { true }

    /// {"b":true} {"i":1} {"d":1.5} {"s":".."} {"x":"base64"} {"j":[..]}
    static func encode(_ x: Any) -> String? {
        switch x {
        case let b as Bool: return b ? "{\"b\":true}" : "{\"b\":false}"
        case let i as Int: return "{\"i\":\(i)}"
        case let d as Double: return d.isFinite ? "{\"d\":\(d)}" : nil
        case let s as String: return "{\"s\":" + FXHost.esc(s) + "}"
        case let d as Data:
            if let s = String(data: d, encoding: .utf8) { return "{\"u\":" + FXHost.esc(s) + "}" }   // JSON data stays readable text
            return "{\"x\":" + FXHost.esc(d.base64EncodedString()) + "}"
        default:
            guard let m = json(x) else { return nil }
            return "{\"j\":" + m + "}"
        }
    }
    static func json(_ x: Any) -> String? {
        switch x {
        case let b as Bool: return b ? "true" : "false"
        case let i as Int: return "\(i)"
        case let d as Double: return d.isFinite ? (d == d.rounded() && abs(d) < 1e15 ? String(format: "%.1f", d) : "\(d)") : nil
        case let s as String: return FXHost.esc(s)
        case let a as [Any]: return "[" + a.compactMap { json($0) }.joined(separator: ",") + "]"
        case let m as [String: Any]: return "{" + m.sorted { $0.key < $1.key }.compactMap { k, v in json(v).map { FXHost.esc(k) + ":" + $0 } }.joined(separator: ",") + "}"
        default: return nil
        }
    }
    static func decode(_ m: [String: Any]) -> Any? {
        if let b = m["b"] { return (b as? Bool) ?? false }
        if let i = m["i"] as? NSNumber { return i.intValue }
        if let d = m["d"] as? NSNumber { return d.doubleValue }
        if let s = m["s"] as? String { return s }
        if let u = m["u"] as? String { return Data(u.utf8) }
        if let x = m["x"] as? String { return Data(base64Encoded: x) }
        if let j = m["j"] { return clean(j) }
        return nil
    }
    static func clean(_ x: Any) -> Any {
        if let a = x as? [Any] { let c = a.map(clean); return (c as? [String]) ?? c }
        if let m = x as? [String: Any] {
            let c = m.mapValues(clean)
            if !c.isEmpty, c.values.allSatisfy({ $0 is Double || $0 is Int }) { return c.mapValues { ($0 as? Double) ?? Double($0 as? Int ?? 0) } as [String: Double] }
            return c
        }
        if let n = x as? NSNumber { if CFGetTypeIDIsBool(n) { return n.boolValue }; return n.doubleValue }
        return x
    }
    private static func CFGetTypeIDIsBool(_ n: NSNumber) -> Bool { String(cString: n.objCType) == "c" }
}

protocol FXStorable { static func read(_ k: String) -> Self? }
extension Bool: FXStorable { static func read(_ k: String) -> Bool? { UserDefaults.standard.object(forKey: k) == nil ? nil : UserDefaults.standard.bool(forKey: k) } }
extension Int: FXStorable { static func read(_ k: String) -> Int? { UserDefaults.standard.object(forKey: k) == nil ? nil : UserDefaults.standard.integer(forKey: k) } }
extension Double: FXStorable { static func read(_ k: String) -> Double? { UserDefaults.standard.object(forKey: k) == nil ? nil : UserDefaults.standard.double(forKey: k) } }
extension String: FXStorable { static func read(_ k: String) -> String? { UserDefaults.standard.string(forKey: k) } }

@propertyWrapper struct AppStorage<T: FXStorable> {
    let key: String, def: T
    init(wrappedValue: T, _ key: String) { self.key = key; def = wrappedValue }
    var wrappedValue: T {
        get { T.read(key) ?? def }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key); FXHost.dirty = true }
    }
    var projectedValue: Binding<T> { let me = self; return Binding(get: { me.wrappedValue }, set: { me.wrappedValue = $0 }) }
}

// MARK: observation: any change of a published value redraws the open tab
struct ObservableObjectPublisher { func send() { FXHost.dirty = true } }
protocol ObservableObject: AnyObject {}
extension ObservableObject { var objectWillChange: ObservableObjectPublisher { ObservableObjectPublisher() } }
@propertyWrapper struct Published<V> {
    var wrappedValue: V { didSet { FXHost.dirty = true } }
    init(wrappedValue: V) { self.wrappedValue = wrappedValue }
}

// MARK: files (kept in memory, saved by host.js)
enum FXFiles {
    static var m: [String: Data] = [:]
    static func put(_ url: URL, _ d: Data) {
        m[url.path] = d
        if !url.path.hasPrefix("/tmp/") { FXHost.send("file", [("p", url.path), ("x", d.base64EncodedString())]) }
    }
    static func get(_ url: URL) throws -> Data { guard let d = m[url.path] else { throw CocoaError(.fileNoSuchFile) }; return d }
}
final class FileManager {
    static let `default` = FileManager()
    enum Dir { case applicationSupportDirectory, documentDirectory, cachesDirectory }
    enum Mask { case userDomainMask }
    var temporaryDirectory: URL { URL(fileURLWithPath: "/tmp", isDirectory: true) }
    func urls(for d: Dir, in m: Mask) -> [URL] { [URL(fileURLWithPath: "/app", isDirectory: true)] }
    func url(for d: Dir, in m: Mask, appropriateFor: URL?, create: Bool) throws -> URL { URL(fileURLWithPath: "/app", isDirectory: true) }
    func createDirectory(at: URL, withIntermediateDirectories: Bool) throws {}
    func fileExists(atPath p: String) -> Bool { FXFiles.m[p] != nil }
    func removeItem(at u: URL) throws { FXFiles.m[u.path] = nil }
}
enum FXWriteOption { case atomic }
extension Data {
    init(fxFile u: URL) throws { self = try FXFiles.get(u) }
    func fxWrite(to u: URL, options: FXWriteOption) throws { FXFiles.put(u, self) }
}
extension String {
    init(fxFile u: URL, encoding e: String.Encoding) throws { guard let s = String(data: try FXFiles.get(u), encoding: e) else { throw CocoaError(.fileReadCorruptFile) }; self = s }
    func fxWrite(to u: URL, atomically: Bool, encoding: String.Encoding) throws { FXFiles.put(u, Data(utf8)) }
}
final class Bundle {
    static let main = Bundle()
    func url(forResource r: String, withExtension e: String) -> URL? { URL(fileURLWithPath: "/bundle/\(r).\(e)") }
    var infoDictionary: [String: Any]? { ["CFBundleShortVersionString": FXBuild.version, "CFBundleVersion": FXBuild.build] }
    func object(forInfoDictionaryKey k: String) -> Any? { infoDictionary?[k] }
}

// MARK: network
struct URLRequest {
    enum CachePolicy { case reloadIgnoringLocalCacheData, useProtocolCachePolicy, reloadIgnoringLocalAndRemoteCacheData }
    var url: URL?
    var httpMethod: String? = "GET"
    var httpBody: Data?
    var timeoutInterval: TimeInterval = 60
    var cachePolicy: CachePolicy = .useProtocolCachePolicy
    var allHTTPHeaderFields: [String: String]? = [:]
    init(url: URL, cachePolicy: CachePolicy = .useProtocolCachePolicy, timeoutInterval: TimeInterval = 60) { self.url = url; self.timeoutInterval = timeoutInterval; self.cachePolicy = cachePolicy }
    mutating func setValue(_ v: String?, forHTTPHeaderField f: String) { allHTTPHeaderFields?[f] = v }
    mutating func addValue(_ v: String, forHTTPHeaderField f: String) { allHTTPHeaderFields?[f] = v }
    func value(forHTTPHeaderField f: String) -> String? { allHTTPHeaderFields?[f] }
}
class URLResponse { let url: URL?; init(url: URL?) { self.url = url } }
final class HTTPURLResponse: URLResponse {
    let statusCode: Int; let allHeaderFields: [AnyHashable: Any]
    init(url: URL?, statusCode: Int, headers: [String: String]) { self.statusCode = statusCode; allHeaderFields = headers; super.init(url: url) }
    func value(forHTTPHeaderField f: String) -> String? { allHeaderFields.first { ("\($0.key)").lowercased() == f.lowercased() }?.value as? String }
}
struct FXNetError: LocalizedError { let text: String; var errorDescription: String? { text } }
final class URLSessionConfiguration { static let ephemeral = URLSessionConfiguration(), `default` = URLSessionConfiguration() }
final class URLSession {
    static let shared = URLSession(configuration: .default)
    init(configuration: URLSessionConfiguration) {}
    func data(for r: URLRequest) async throws -> (Data, URLResponse) {
        guard let u = r.url else { throw FXNetError(text: "bad address") }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<(Data, URLResponse), Error>) in
            let id = FXHost.nextID; FXHost.nextID += 1
            FXHost.http[id] = { code, data, head, err in
                if let e = err { c.resume(throwing: FXNetError(text: e)) }
                else { c.resume(returning: (data, HTTPURLResponse(url: u, statusCode: code, headers: head))) }
            }
            let h = "{" + (r.allHTTPHeaderFields ?? [:]).map { FXHost.esc($0.key) + ":" + FXHost.esc($0.value) }.joined(separator: ",") + "}"
            var raw: [(String, String)] = [("id", "\(id)"), ("h", h), ("timeout", "\(Int(r.timeoutInterval * 1000))")]
            if let b = r.httpBody { raw.append(("body", FXHost.esc(String(decoding: b, as: UTF8.self)))) }
            FXHost.send("http", [("url", u.absoluteString), ("m", r.httpMethod ?? "GET")], raw: raw)
        }
    }
    func data(from u: URL) async throws -> (Data, URLResponse) { try await data(for: URLRequest(url: u)) }
}

// MARK: signing (SHA-256 + HMAC, checked against known vectors in tests/windows)
struct SHA256 {
    static func hash(data: Data) -> [UInt8] { hash([UInt8](data)) }
    static func hash(_ d: [UInt8]) -> [UInt8] {
        let k: [UInt32] = Self.k
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var m = d; m.append(0x80)
        while m.count % 64 != 56 { m.append(0) }
        let bits = UInt64(d.count) * 8
        for i in (0..<8).reversed() { m.append(UInt8(truncatingIfNeeded: bits >> UInt64(i * 8))) }
        func rr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
        var w = [UInt32](repeating: 0, count: 64)
        for s in stride(from: 0, to: m.count, by: 64) {
            for i in 0..<16 { let j = s + i * 4; w[i] = UInt32(m[j]) << 24 | UInt32(m[j + 1]) << 16 | UInt32(m[j + 2]) << 8 | UInt32(m[j + 3]) }
            for i in 16..<64 {
                let a = rr(w[i - 15], 7) ^ rr(w[i - 15], 18) ^ (w[i - 15] >> 3), b = rr(w[i - 2], 17) ^ rr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ a &+ w[i - 7] &+ b
            }
            var v = h
            for i in 0..<64 {
                let s1 = rr(v[4], 6) ^ rr(v[4], 11) ^ rr(v[4], 25), ch = (v[4] & v[5]) ^ (~v[4] & v[6])
                let t1 = v[7] &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rr(v[0], 2) ^ rr(v[0], 13) ^ rr(v[0], 22), mj = (v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2])
                v[7] = v[6]; v[6] = v[5]; v[5] = v[4]; v[4] = v[3] &+ t1; v[3] = v[2]; v[2] = v[1]; v[1] = v[0]; v[0] = t1 &+ s0 &+ mj
            }
            for i in 0..<8 { h[i] = h[i] &+ v[i] }
        }
        return h.flatMap { [UInt8($0 >> 24), UInt8($0 >> 16 & 255), UInt8($0 >> 8 & 255), UInt8($0 & 255)] }
    }
    /// The constants are the first 32 bits of the fractional parts of the cube roots of the first 64 primes (computed, integer only).
    static let k: [UInt32] = {
        var out: [UInt32] = [], p: UInt64 = 2
        while out.count < 64 {
            if !(2..<p).contains(where: { $0 * $0 <= p && p % $0 == 0 }) {
                var lo: UInt64 = 0, hi: UInt64 = 7 << 32                 // floor(cbrt(p) * 2^32)
                while lo + 1 < hi {
                    let x = (lo + hi) / 2
                    let a = x.multipliedFullWidth(by: x)                  // x^2 (<= 70 bits), then * x compared with p << 96
                    let l = a.low.multipliedFullWidth(by: x), top = a.high * x + l.high
                    if top < (p << 32) { lo = x } else { hi = x }
                }
                out.append(UInt32(truncatingIfNeeded: lo))
            }
            p += 1
        }
        return out
    }()
}
struct SymmetricKey { let b: [UInt8]; init(data: Data) { b = [UInt8](data) } }
struct HMAC<H> {
    static func authenticationCode(for d: Data, using key: SymmetricKey) -> [UInt8] {
        var k = key.b.count > 64 ? SHA256.hash(key.b) : key.b
        k += [UInt8](repeating: 0, count: 64 - k.count)
        return SHA256.hash(k.map { $0 ^ 0x5c } + SHA256.hash(k.map { $0 ^ 0x36 } + [UInt8](d)))
    }
}

// MARK: threads, timers, run loop: one thread, so "main" is always true
enum Thread { static let isMainThread = true }
final class DispatchWorkItem { let f: () -> Void; private(set) var isCancelled = false; init(block: @escaping () -> Void) { f = block }; func cancel() { isCancelled = true }; func perform() { if !isCancelled { f() } } }
struct DispatchTime { let ms: Double; static func now() -> DispatchTime { DispatchTime(ms: 0) }; static func + (a: DispatchTime, s: Double) -> DispatchTime { DispatchTime(ms: a.ms + s * 1000) } }
final class DispatchQueue {
    enum QoS { case utility, userInitiated, background, `default` }
    static let main = DispatchQueue(label: "main")
    static func global(qos: QoS = .default) -> DispatchQueue { main }
    init(label: String, qos: QoS = .default) {}
    func async(execute f: @escaping () -> Void) { _ = FXHost.after(0, f) }
    func async(execute w: DispatchWorkItem) { _ = FXHost.after(0) { w.perform() } }
    func sync<T>(_ f: () throws -> T) rethrows -> T { try f() }
    func asyncAfter(deadline: DispatchTime, execute f: @escaping () -> Void) { _ = FXHost.after(deadline.ms, f) }
    func asyncAfter(deadline: DispatchTime, execute w: DispatchWorkItem) { _ = FXHost.after(deadline.ms) { w.perform() } }
    static func concurrentPerform(iterations n: Int, execute f: (Int) -> Void) { for i in 0..<n { f(i) } }
}
final class Timer {
    var tolerance = 0.0
    private(set) var isValid = true
    static func scheduledTimer(withTimeInterval s: Double, repeats: Bool, block: @escaping (Timer) -> Void) -> Timer {
        let t = Timer()
        func arm() { _ = FXHost.after(s * 1000) { guard t.isValid else { return }; if repeats { arm() }; block(t) } }
        arm(); return t
    }
    func invalidate() { isValid = false }
    static func publish(every s: Double, on: RunLoop, in: RunLoop.Mode) -> FXTimerPublisher { FXTimerPublisher(every: s) }
}
struct FXTimerPublisher { let every: Double; func autoconnect() -> FXTimerPublisher { self } }
final class RunLoop { enum Mode { case common, `default` }; static let main = RunLoop(); func add(_ t: Timer, forMode: Mode) {} }
final class NotificationCenter {
    static let `default` = NotificationCenter()
    struct Note { let userInfo: [AnyHashable: Any]? = nil }
    enum Q { case main }
    func addObserver(forName: Notification.Name, object: Any?, queue: Q?, using f: @escaping (Note) -> Void) -> NSObjectProtocol { NSObject() }
    func removeObserver(_ o: Any) {}
}
final class ProcessInfo { static let processInfo = ProcessInfo(); let arguments = ["fxtrade"]; let isLowPowerModeEnabled = false }

// MARK: iOS-only things: notifications become Windows notifications, the rest does nothing on a PC
final class UIDevice {
    static let current = UIDevice(); enum Battery { case charging, full, unplugged, unknown }
    var isBatteryMonitoringEnabled = false; let batteryState = Battery.full
    static let batteryStateDidChangeNotification = Notification.Name("battery")
}
final class UIApplication {
    static let shared = UIApplication()
    enum State { case active, inactive, background }
    let applicationState = State.active
    var isIdleTimerDisabled = false
    let alternateIconName: String? = nil, supportsAlternateIcons = false
    func setAlternateIconName(_ n: String?, completionHandler: ((Error?) -> Void)?) { completionHandler?(FXNetError(text: "Windows has no app icon choice")) }
    @discardableResult func open(_ u: URL) async -> Bool { FXHost.send("open", [("url", u.absoluteString)]); return true }
}
final class UIImpactFeedbackGenerator { enum S { case light, medium, heavy, rigid, soft }; init(style: S = .medium) {}; func impactOccurred() {}; func prepare() {} }
final class UINotificationFeedbackGenerator { enum K { case success, warning, error }; init() {}; func notificationOccurred(_ k: K) {} }
struct UNAuthorizationOptions: OptionSet { let rawValue: Int; static let alert = Self(rawValue: 1), sound = Self(rawValue: 2), badge = Self(rawValue: 4) }
struct UNNotificationPresentationOptions: OptionSet { let rawValue: Int; static let banner = Self(rawValue: 1), list = Self(rawValue: 2), sound = Self(rawValue: 4) }
enum UNNotificationInterruptionLevel { case passive, active, timeSensitive, critical }
final class UNNotificationSound { static let `default` = UNNotificationSound(), defaultCritical = UNNotificationSound() }
final class UNMutableNotificationContent { var title = "", subtitle = "", body = "", threadIdentifier = "", categoryIdentifier = ""; var sound: UNNotificationSound?; var interruptionLevel = UNNotificationInterruptionLevel.active; var badge: NSNumber?; var userInfo: [AnyHashable: Any] = [:]; var relevanceScore = 0.0 }
class UNNotificationTrigger {}
final class UNTimeIntervalNotificationTrigger: UNNotificationTrigger { let s: Double; init(timeInterval: Double, repeats: Bool) { s = timeInterval } }
final class UNNotificationRequest { let identifier: String, content: UNMutableNotificationContent, trigger: UNNotificationTrigger?
    init(identifier: String, content: UNMutableNotificationContent, trigger: UNNotificationTrigger?) { self.identifier = identifier; self.content = content; self.trigger = trigger } }
struct UNNotification {}
struct UNNotificationSettings { enum A { case authorized, denied, notDetermined }; let authorizationStatus: A }
protocol UNUserNotificationCenterDelegate: AnyObject {}
final class UNUserNotificationCenter {
    static let c = UNUserNotificationCenter(); static func current() -> UNUserNotificationCenter { c }
    var delegate: UNUserNotificationCenterDelegate?
    static var denied = false
    private var waiting: [String: Bool] = [:]
    func requestAuthorization(options: UNAuthorizationOptions, completionHandler f: @escaping (Bool, Error?) -> Void) { f(true, nil) }
    func getNotificationSettings(completionHandler f: @escaping (UNNotificationSettings) -> Void) { f(UNNotificationSettings(authorizationStatus: Self.denied ? .denied : .authorized)) }
    func add(_ r: UNNotificationRequest, withCompletionHandler f: ((Error?) -> Void)? = nil) {
        let body = [r.content.subtitle, r.content.body].filter { !$0.isEmpty }.joined(separator: "\n")
        let go = { FXHost.send("notify", [("id", r.identifier), ("title", r.content.title), ("body", body)]) }
        if let t = r.trigger as? UNTimeIntervalNotificationTrigger, t.s > 1.5 {
            waiting[r.identifier] = true
            _ = FXHost.after(t.s * 1000) { if self.waiting.removeValue(forKey: r.identifier) != nil { go() } }
        } else { go() }
        f?(nil)
    }
    func removeAllPendingNotificationRequests() { waiting = [:] }
    func removePendingNotificationRequests(withIdentifiers ids: [String]) { for i in ids { waiting[i] = nil } }
    func removeAllDeliveredNotifications() {}
}
class BGTask { var expirationHandler: (() -> Void)?; func setTaskCompleted(success: Bool) {} }
class BGTaskRequest { var earliestBeginDate: Date?; init(identifier: String) {} }
final class BGAppRefreshTaskRequest: BGTaskRequest {}
final class BGProcessingTaskRequest: BGTaskRequest { var requiresNetworkConnectivity = false, requiresExternalPower = false }
final class BGTaskScheduler { static let shared = BGTaskScheduler()
    func register(forTaskWithIdentifier: String, using: DispatchQueue?, launchHandler: @escaping (BGTask) -> Void) {}
    func submit(_ r: BGTaskRequest) throws {}; func cancelAllTaskRequests() {} }
let AVAudioSessionInterruptionTypeKey = "t"
final class AVAudioSession {
    static func sharedInstance() -> AVAudioSession { AVAudioSession() }
    static let interruptionNotification = Notification.Name("ai"), mediaServicesWereResetNotification = Notification.Name("ar")
    enum InterruptionType: UInt { case ended = 0, began = 1 }; enum C { case playback }; enum M { case `default` }; enum O { case mixWithOthers }
    func setCategory(_ c: C, mode: M, options: [O]) throws {}; enum D { case notifyOthersOnDeactivation }; func setActive(_ b: Bool, options: D? = nil) throws {}
}
final class AVAudioPlayer { init(data: Data) throws {}; var numberOfLoops = 0; var volume: Float = 0; private(set) var isPlaying = false; @discardableResult func prepareToPlay() -> Bool { true }; @discardableResult func play() -> Bool { isPlaying = true; return true }; func stop() { isPlaying = false } }
protocol ActivityAttributes { associatedtype ContentState: Codable, Hashable }
struct ActivityContent<S> { let state: S; let staleDate: Date?; init(state: S, staleDate: Date?) { self.state = state; self.staleDate = staleDate } }
struct ActivityAuthorizationInfo { let areActivitiesEnabled = false }
enum FXDismissal { case immediate, `default` }
final class Activity<A: ActivityAttributes> {
    static var activities: [Activity<A>] { [] }
    static func request(attributes: A, content: ActivityContent<A.ContentState>, pushType: String?) throws -> Activity<A> { throw FXNetError(text: "no Dynamic Island on Windows") }
    func update(_ c: ActivityContent<A.ContentState>) async {}
    func end(_ c: ActivityContent<A.ContentState>?, dismissalPolicy: FXDismissal) async {}
}
extension URL { func startAccessingSecurityScopedResource() -> Bool { false }; func stopAccessingSecurityScopedResource() {} }
