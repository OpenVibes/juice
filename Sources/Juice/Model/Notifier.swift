import Foundation
import UserNotifications
import AppKit

/// "Juice is over", "full again", "below 20%". Asks for permission the first time one would be shown.
@MainActor
final class Notifier {
    static let shared = Notifier()
    private var asked = false
    private var last: [String: Date] = [:]

    private var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    func evaluate(old: GlassDisplay, new: GlassDisplay, config: JuiceConfig) {
        guard new.state != .loading, new.state != .missing, new.state != .error else { return }
        guard old.state != .loading else { return }   // first reading after launch is not news
        if config.notifyEmpty, new.state == .empty, old.state != .empty {
            var body = "\(new.name): \(config.emptyText)"
            if let r = new.resetsAt { body += " — refills at \(Fmt.resetClock(r))" }
            post(id: "empty-\(new.id)", title: new.name, body: body)
        }
        if config.notifyRefilled, old.state == .empty, new.state != .empty {
            post(id: "full-\(new.id)", title: new.name, body: "\(new.name) is full again")
        } else if config.notifyRefilled, let o = old.percentLeft, let n = new.percentLeft, n - o >= 40, n >= 80 {
            post(id: "full-\(new.id)", title: new.name, body: "\(new.name) is full again")
        }
        if config.notifyLow, new.state == .low, old.state == .ok {
            let p = Int((new.percentLeft ?? 0).rounded())
            post(id: "low-\(new.id)", title: new.name, body: "\(new.name) is down to \(p)%")
        }
    }

    private func post(id: String, title: String, body: String) {
        guard available else { return }
        if let t = last[id], Date().timeIntervalSince(t) < 600 { return }
        last[id] = Date()
        let center = UNUserNotificationCenter.current()
        func send() {
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body
            center.add(UNNotificationRequest(identifier: id + "-\(Int(Date().timeIntervalSince1970))", content: c, trigger: nil))
        }
        if !asked {
            asked = true
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in if granted { send() } }
        } else { send() }
    }
}

@MainActor
enum Sounds {
    static var enabled = false
    static func clink() { play("Glass") }
    static func pour() { play("Pop") }
    private static func play(_ name: String) {
        guard enabled, let s = NSSound(named: NSSound.Name(name)) else { return }
        s.stop(); s.play()
    }
}
