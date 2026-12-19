import Foundation

enum JuiceInfo {
    static let version = "0.2.0"
}

/// The Juice server key, kept in the login Keychain through /usr/bin/security (so ad-hoc rebuilds of the app
/// never trigger a Keychain prompt). The key goes in on stdin, never on a command line.
enum ServerKey {
    static let service = "Juice server key"
    static let account = "juice"

    static func read() async -> String? {
        let r = await ProcessRunner.run("/usr/bin/security",
                                        ["find-generic-password", "-s", service, "-a", account, "-w"],
                                        input: "", timeout: 10)
        guard r.status == 0 else { return nil }
        let k = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? nil : k
    }

    @discardableResult
    static func save(_ key: String) async -> Bool {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !k.contains("\""), !k.contains("\\"), !k.contains("\n") else { return false }
        let cmd = "add-generic-password -U -s \"\(service)\" -a \"\(account)\" -w \"\(k)\"\n"
        let r = await ProcessRunner.run("/usr/bin/security", ["-i"], input: cmd, timeout: 10)
        return r.status == 0
    }

    static func delete() async {
        _ = await ProcessRunner.run("/usr/bin/security", ["delete-generic-password", "-s", service, "-a", account],
                                    input: "", timeout: 10)
    }
}

/// Sends this Mac's readings to a Juice server and asks it, by long-polling, whether someone wants a fresh read.
@MainActor
final class ServerLink: ObservableObject {
    @Published private(set) var status: String?
    @Published private(set) var lastSent: Date?
    @Published private(set) var hasKey = false

    private var key: String?
    private var waitTask: Task<Void, Never>?
    private weak var store: JuiceStore?

    func attach(_ store: JuiceStore) {
        self.store = store
        Task { await reloadKey() }
    }

    func reloadKey() async {
        key = await ServerKey.read()
        hasKey = key != nil
        restart()
        // the launch refresh usually finishes before the Keychain answers, so send what it read now
        if key != nil, base() != nil, let store, !store.readings.isEmpty { await send() }
    }

    func setKey(_ k: String) async -> Bool {
        let ok = await ServerKey.save(k)
        await reloadKey()
        return ok
    }

    func removeKey() async {
        await ServerKey.delete()
        await reloadKey()
    }

    private var config: JuiceConfig? { store?.config }

    private func base() -> URL? {
        guard let c = config, c.serverEnabled else { return nil }
        var s = c.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: s)
    }

    private var computerName: String {
        let n = config?.serverComputerName.trimmingCharacters(in: .whitespaces) ?? ""
        return n.isEmpty ? "This Mac" : n
    }

    /// Called when the server settings change.
    func restart() {
        waitTask?.cancel()
        waitTask = nil
        guard base() != nil, key != nil else {
            if config?.serverEnabled == true {
                status = key == nil ? "Add a key to send readings." : "Add the server address."
            } else {
                status = nil
            }
            return
        }
        waitTask = Task { [weak self] in await self?.waitLoop() }
    }

    private func request(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 15) -> URLRequest? {
        guard let b = base(), let key, let url = URL(string: b.absoluteString + path) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("mac", forHTTPHeaderField: "X-Juice-Client")
        req.setValue("Juice/\(JuiceInfo.version)", forHTTPHeaderField: "User-Agent")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    /// Posts every enabled provider's latest reading (CONTRACT.md §3).
    func send() async {
        guard let store, !store.demo else { return }
        let iso = ISO8601DateFormatter()
        var readings: [[String: Any]] = []
        for p in store.config.providers where p.enabled {
            var reading: [String: Any] = [:]
            if let det = store.detections[p.id], !det.installed {
                reading["installed"] = false
                reading["windows"] = []
            } else if let r = store.readings[p.id] {
                reading["windows"] = r.windows.map { w -> [String: Any] in
                    var o: [String: Any] = ["id": w.id, "title": w.title, "used_percent": w.usedPercent]
                    if let d = w.resetsAt { o["resets_at"] = iso.string(from: d) }
                    if let m = w.windowMinutes { o["window_minutes"] = m }
                    return o
                }
                if let a = r.account { reading["account"] = a }
                if let pl = r.plan { reading["plan"] = pl }
                if let e = r.error { reading["error"] = e }
                reading["source"] = r.source
                reading["fetched_at"] = iso.string(from: r.fetchedAt)
                reading["installed"] = r.installed
                reading["limit_reached"] = r.limitReached
                reading["from_last_session"] = r.fromLastSession
            } else {
                continue
            }
            let kind = p.kind == .custom ? "custom" : p.kind.rawValue
            let colors = [p.color1.hex] + (p.color2.map { [$0.hex] } ?? [])
            readings.append(["provider": ["id": p.id, "kind": kind, "name": p.name, "colors": colors,
                                          "garnish": p.garnish.rawValue],
                             "reading": reading])
        }
        let body: [String: Any] = ["computer": ["name": computerName, "os": "macos", "client": "Juice.app \(JuiceInfo.version)"],
                                   "readings": readings]
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let req = request("/api/v1/report", method: "POST", body: data) else { return }
        do {
            let (d, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) {
                lastSent = Date()
                status = nil
            } else {
                status = Self.describe(code: code, data: d)
            }
        } catch {
            status = "Couldn't reach the server: \(error.localizedDescription)"
        }
    }

    private func waitLoop() async {
        while !Task.isCancelled {
            let name = computerName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Mac"
            guard let req = request("/api/v1/reporter/wait?computer=\(name)&timeout=25", timeout: 40) else { return }
            var pause: UInt64 = 0
            do {
                let (d, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code) {
                    let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
                    if (o?["read_now"] as? Bool) == true, let store {
                        await store.refreshAll(reason: "server")
                    }
                } else {
                    status = Self.describe(code: code, data: d)
                    pause = 60
                }
            } catch {
                if Task.isCancelled { return }
                pause = 30
            }
            if pause > 0 { try? await Task.sleep(nanoseconds: pause * 1_000_000_000) }
        }
    }

    private static func describe(code: Int, data: Data) -> String {
        let detail = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["detail"] as? String
        switch code {
        case 401: return "The server didn't accept the key."
        case 403: return "This key can't send readings: use a reporter or full key."
        default: return "Server answered \(code)" + (detail.map { ": \($0)" } ?? "")
        }
    }
}
