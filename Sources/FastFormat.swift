import Foundation

// 4.9.0 (smooth scrolling): DateFormatter is slow to create. Lists made a new one for every row on every screen refresh
// (the engine refreshes the screen every 1.5 s), which made scrolling lag. One shared formatter per format now.
enum FastFmt {
    private static var cache: [String: DateFormatter] = [:]
    private static let lock = NSLock()
    static func f(_ format: String, tz: String = "Asia/Dubai", locale: String = "en_US_POSIX") -> DateFormatter {
        let k = format + "|" + tz + "|" + locale
        lock.lock(); defer { lock.unlock() }
        if let x = cache[k] { return x }
        let x = DateFormatter()
        x.locale = Locale(identifier: locale)
        x.timeZone = TimeZone(identifier: tz)
        x.dateFormat = format
        cache[k] = x
        return x
    }
    static func dubai(_ t: TimeInterval, _ format: String) -> String { f(format).string(from: Date(timeIntervalSince1970: t)) }
}
