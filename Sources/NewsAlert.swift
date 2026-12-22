import SwiftUI
import UserNotifications

// 4.18.0: an alert on this device 15 minutes before a big US release (NFP, CPI, FOMC, PCE). Default ON. It sends no order.
enum NewsAlert {
    static let key = "news_alert_on"
    static var on: Bool { UserDefaults.standard.object(forKey: key) == nil ? true : UserDefaults.standard.bool(forKey: key) }
    private static var last: TimeInterval = 0
    static func plan(now: TimeInterval) -> [(id: String, after: Double, title: String, body: String)] {
        NewsCalendar.upcoming(now: now, max: 8).filter { $0.time - 900 > now + 1 && $0.time - now < 21 * 86400 }.map { e in
            (id: "news15|" + e.id, after: e.time - 900 - now, title: "\(e.kind.rawValue) in 15 minutes",
             body: "\(e.kind.title) at \(FastFmt.dubai(e.time, "HH:mm")) Dubai. Gold often jumps both ways: check your open trades.")
        }
    }
    static func refresh(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        guard force || now - last > 3600 else { return }
        last = now
        let list = plan(now: now), c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: NewsCalendar.upcoming(now: now, max: 8).map { "news15|" + $0.id })
        guard on else { return }
        for a in list {
            let n = UNMutableNotificationContent()
            n.title = a.title
            n.body = a.body
            n.sound = .default
            n.interruptionLevel = .timeSensitive
            c.add(UNNotificationRequest(identifier: a.id, content: n, trigger: UNTimeIntervalNotificationTrigger(timeInterval: a.after, repeats: false)))
        }
    }
}
