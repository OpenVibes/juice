import Foundation

/// Dispatches to the reader for a provider. Every reader returns a `ProviderReading`; failures carry `error`.
enum Readers {
    static func read(_ cfg: ProviderConfig, binary: String?) async -> ProviderReading {
        // A usage command on a built-in provider overrides its own reader.
        if cfg.kind != .custom, let cmd = cfg.usageCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !cmd.isEmpty {
            return await CustomReader.read(cfg)
        }
        switch cfg.kind {
        case .codex: return await CodexReader.read(binary: binary)
        case .claude: return await ClaudeReader.read(binary: binary)
        case .gemini: return await GeminiReader.read()
        case .antigravity: return await AntigravityReader.read(binary: binary)
        case .custom: return await CustomReader.read(cfg)
        }
    }

    // MARK: shared helpers

    static func iso(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        let f1 = ISO8601DateFormatter(); f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: s) { return d }
        let f2 = ISO8601DateFormatter(); f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: s)
    }

    static func number(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    static func windowTitle(minutes: Int) -> String {
        if minutes == 300 { return "5 hours" }
        if minutes == 10080 { return "Week" }
        if minutes == 1440 { return "Day" }
        if minutes % 10080 == 0 { return "\(minutes / 10080) weeks" }
        if minutes % 1440 == 0 { return "\(minutes / 1440) days" }
        if minutes % 60 == 0 { return minutes == 60 ? "Hour" : "\(minutes / 60) hours" }
        return "\(minutes) min"
    }

    static func windowID(minutes: Int, fallback: String) -> String {
        if minutes <= 720 { return "short" }
        if minutes >= 5000 && minutes <= 12000 { return "week" }
        return fallback
    }

    static func titleCase(_ s: String) -> String {
        s.isEmpty ? s : s.prefix(1).uppercased() + s.dropFirst()
    }

    static func errorReading(_ message: String, source: String = "", needsCommand: Bool = false) -> ProviderReading {
        var r = ProviderReading()
        r.error = message
        r.source = source
        r.needsCommand = needsCommand
        return r
    }

    /// Reads a small JSON file as a dictionary (never logs contents).
    static func jsonFile(_ path: String) -> [String: Any]? {
        guard let d = FileManager.default.contents(atPath: (path as NSString).expandingTildeInPath),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o
    }
}

// MARK: - Codex

enum CodexReader {
    static func read(binary: String?) async -> ProviderReading {
        guard let binary else { return Readers.errorReading("codex was not found. Set its path in Provider settings.") }
        var appErr: String?
        switch await viaAppServer(binary: binary) {
        case .success(let r): return r
        case .failure(let e): appErr = e.message
        }
        if var r = fromLastSession() {
            r.error = "codex app-server failed (\(appErr ?? "unknown")); showing the last session's numbers."
            return r
        }
        return Readers.errorReading("codex app-server failed: \(appErr ?? "unknown")", source: "codex app-server")
    }

    struct Failure: Error { var message: String }

    static func viaAppServer(binary: String) async -> Result<ProviderReading, Failure> {
        let child = ChildProcess(path: binary, args: ["app-server"], env: BinaryLocator.childEnvironment(),
                                 cwd: Paths.probe.path)
        if let e = child.launchError { return .failure(Failure(message: e)) }
        defer { child.terminateNow() }
        let reqs = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"juice","version":"0.2.0"}}}"#,
            #"{"jsonrpc":"2.0","method":"initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"account/read","params":{"refreshToken":false}}"#,
        ]
        child.write(reqs.joined(separator: "\n") + "\n")

        func replies(_ c: ChildProcess) -> [Int: [String: Any]] {
            var out: [Int: [String: Any]] = [:]
            for line in c.stdout.split(separator: "\n") {
                guard let d = line.data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let id = o["id"] as? Int else { continue }
                out[id] = o
            }
            return out
        }
        _ = await child.wait(timeout: 20) { c in
            let r = replies(c)
            return r[2] != nil && r[3] != nil
        }
        let r = replies(child)
        guard let limits = r[2] else {
            let err = child.stderr.split(separator: "\n").first.map(String.init) ?? "no reply within 20 s"
            return .failure(Failure(message: err))
        }
        if let e = limits["error"] as? [String: Any] {
            return .failure(Failure(message: (e["message"] as? String) ?? "the server returned an error"))
        }
        guard let result = limits["result"] as? [String: Any] else {
            return .failure(Failure(message: "unexpected reply to account/rateLimits/read"))
        }
        var reading = ProviderReading()
        reading.source = "codex app-server"
        reading.windows = windows(from: result)
        if let rl = result["rateLimits"] as? [String: Any], let t = rl["rateLimitReachedType"], !(t is NSNull) {
            reading.limitReached = true
        }
        if let acc = (r[3]?["result"] as? [String: Any])?["account"] as? [String: Any] {
            reading.account = acc["email"] as? String
            if let p = acc["planType"] as? String { reading.plan = Readers.titleCase(p) }
        }
        if reading.plan == nil, let rl = result["rateLimits"] as? [String: Any], let p = rl["planType"] as? String {
            reading.plan = Readers.titleCase(p)
        }
        if reading.windows.isEmpty { return .failure(Failure(message: "the reply had no rate limit windows")) }
        return .success(reading)
    }

    private static func windows(from result: [String: Any]) -> [UsageWindow] {
        var out: [UsageWindow] = []
        func add(_ snap: [String: Any], limitID: String?, label: String?) {
            for key in ["primary", "secondary"] {
                guard let w = snap[key] as? [String: Any], let used = Readers.number(w["usedPercent"]) else { continue }
                let mins = Int(Readers.number(w["windowDurationMins"]) ?? 0)
                let reset = Readers.number(w["resetsAt"]).map { Date(timeIntervalSince1970: $0) }
                var title = mins > 0 ? Readers.windowTitle(minutes: mins) : (key == "primary" ? "Short" : "Long")
                var id = mins > 0 ? Readers.windowID(minutes: mins, fallback: "w\(mins)") : key
                if let limitID, let label {
                    title = "\(label) · \(title)"
                    id = "limit:\(limitID):\(key)"
                }
                out.append(UsageWindow(id: id, title: title, usedPercent: used, resetsAt: reset,
                                       windowMinutes: mins > 0 ? mins : nil))
            }
        }
        let mainID = (result["rateLimits"] as? [String: Any])?["limitId"] as? String
        if let main = result["rateLimits"] as? [String: Any] { add(main, limitID: nil, label: nil) }
        if let by = result["rateLimitsByLimitId"] as? [String: Any] {
            for (k, v) in by.sorted(by: { $0.key < $1.key }) {
                guard k != mainID, let snap = v as? [String: Any] else { continue }
                let label = (snap["limitName"] as? String) ?? k
                add(snap, limitID: k, label: label)
            }
        }
        return out
    }

    /// Fallback: the newest rollout file with a rate_limits line.
    static func fromLastSession() -> ProviderReading? {
        let root = Paths.home + "/.codex/sessions"
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: root),
                                                      includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles]) else { return nil }
        var files: [(URL, Date)] = []
        for case let u as URL in en where u.lastPathComponent.hasPrefix("rollout-") && u.pathExtension == "jsonl" {
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            files.append((u, d))
        }
        files.sort { $0.1 > $1.1 }
        for (u, date) in files.prefix(6) {
            guard let h = try? FileHandle(forReadingFrom: u) else { continue }
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            let chunk: UInt64 = 600_000
            try? h.seek(toOffset: size > chunk ? size - chunk : 0)
            guard let data = try? h.readToEnd(), let text = String(data: data, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
                guard let d = line.data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                let payload = (o["payload"] as? [String: Any]) ?? o
                guard let rl = payload["rate_limits"] as? [String: Any] else { continue }
                var ws: [UsageWindow] = []
                for key in ["primary", "secondary"] {
                    guard let w = rl[key] as? [String: Any], let used = Readers.number(w["used_percent"]) else { continue }
                    let mins = Int(Readers.number(w["window_minutes"]) ?? 0)
                    let reset = Readers.number(w["resets_at"]).map { Date(timeIntervalSince1970: $0) }
                    ws.append(UsageWindow(id: mins > 0 ? Readers.windowID(minutes: mins, fallback: "w\(mins)") : key,
                                          title: mins > 0 ? Readers.windowTitle(minutes: mins) : key.capitalized,
                                          usedPercent: used, resetsAt: reset, windowMinutes: mins > 0 ? mins : nil))
                }
                if ws.isEmpty { continue }
                var r = ProviderReading()
                r.windows = ws
                r.source = "from last session"
                r.fetchedAt = date
                r.fromLastSession = true
                if let p = rl["plan_type"] as? String { r.plan = Readers.titleCase(p) }
                return r
            }
        }
        return nil
    }
}

// MARK: - Gemini CLI (not installed on the build machine: written from the documented endpoints)

enum GeminiReader {
    static let credsPath = "~/.gemini/oauth_creds.json"

    static func read() async -> ProviderReading {
        guard let creds = Readers.jsonFile(credsPath) else {
            return Readers.errorReading("No Gemini CLI login found. Open Gemini CLI once and sign in.", source: "Gemini quota API")
        }
        guard let token = creds["access_token"] as? String, !token.isEmpty else {
            return Readers.errorReading("Gemini CLI's login has no access token. Open Gemini CLI once.", source: "Gemini quota API")
        }
        if let exp = Readers.number(creds["expiry_date"]), exp / 1000 < Date().timeIntervalSince1970 + 10 {
            var r = Readers.errorReading("Gemini CLI's login has expired. Open Gemini CLI once to refresh it.", source: "Gemini quota API")
            r.account = account()
            return r
        }
        let base = "https://cloudcode-pa.googleapis.com/v1internal"
        // 1. project
        let loadBody: [String: Any] = ["metadata": ["ideType": "IDE_UNSPECIFIED", "platform": "PLATFORM_UNSPECIFIED", "pluginType": "GEMINI"]]
        let load = await post("\(base):loadCodeAssist", token: token, body: loadBody)
        if let e = load.error { return failure("loadCodeAssist failed: \(e)") }
        guard let lj = load.json else { return failure("loadCodeAssist returned something that isn't JSON") }
        var project: String?
        if let p = lj["cloudaicompanionProject"] as? String { project = p }
        else if let p = lj["cloudaicompanionProject"] as? [String: Any] { project = p["id"] as? String }
        var plan: String?
        if let tier = lj["currentTier"] as? [String: Any] { plan = (tier["name"] as? String) ?? (tier["id"] as? String) }
        // 2. quota
        var qbody: [String: Any] = [:]
        if let project { qbody["project"] = project }
        let q = await post("\(base):retrieveUserQuota", token: token, body: qbody)
        if let e = q.error { return failure("retrieveUserQuota failed: \(e)") }
        guard let qj = q.json, let buckets = qj["buckets"] as? [[String: Any]], !buckets.isEmpty else {
            return failure("retrieveUserQuota returned no quota buckets")
        }
        var windows: [UsageWindow] = []
        var seen = Set<String>()
        for b in buckets {
            guard let frac = Readers.number(b["remainingFraction"]) else { continue }
            let model = (b["modelId"] as? String) ?? "model"
            let lm = model.lowercased()
            let title = lm.contains("flash-lite") ? "Flash Lite" : lm.contains("flash") ? "Flash" : lm.contains("pro") ? "Pro" : model
            var id = "gemini:\(model)"
            if seen.contains(id) { id += ":\(windows.count)" }
            seen.insert(id)
            windows.append(UsageWindow(id: id, title: title, usedPercent: (1 - frac) * 100,
                                       resetsAt: Readers.iso(b["resetTime"] as? String), windowMinutes: nil))
        }
        if windows.isEmpty { return failure("no usable quota buckets in the reply") }
        var r = ProviderReading()
        r.windows = windows
        r.source = "Gemini quota API"
        r.account = account()
        r.plan = plan
        return r
    }

    static func account() -> String? {
        Readers.jsonFile("~/.gemini/google_accounts.json")?["active"] as? String
    }

    private static func failure(_ m: String) -> ProviderReading {
        var r = Readers.errorReading(m, source: "Gemini quota API")
        r.account = account()
        return r
    }

    static func post(_ url: String, token: String, body: [String: Any]) async -> (json: [String: Any]?, error: String?) {
        guard let u = URL(string: url) else { return (nil, "bad URL") }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Juice/\(JuiceInfo.version)", forHTTPHeaderField: "User-Agent")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                if code == 401 || code == 403 { return (nil, "HTTP \(code) (the login may have expired: open Gemini CLI once)") }
                return (nil, "HTTP \(code)")
            }
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any], nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }
}

// MARK: - Antigravity

enum AntigravityReader {
    /// `agy usage --json` prints `command.data.groups[].buckets[]`, each with `window` ("weekly" | "5h"),
    /// `remaining_fraction` (0-1), `reset_time` (ISO) and `disabled` (a 5-hour limit that doesn't apply right now).
    static func read(binary: String?) async -> ProviderReading {
        var r = await readUsage(binary: binary)
        // agy has no account command; each run logs the signed-in email, so read it after `agy usage` ran.
        r.account = account()
        return r
    }

    /// The email in agy's newest log line `applyAuthResult: email=…` (~/.gemini/antigravity-cli/log).
    static func account() -> String? {
        let dir = Paths.home + "/.gemini/antigravity-cli/log"
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
        let files: [(String, Date)] = names.filter { $0.hasSuffix(".log") }.compactMap { n in
            let path = dir + "/" + n
            guard let d = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return nil }
            return (path, d)
        }.sorted { $0.1 > $1.1 }
        for (path, _) in files.prefix(8) {
            guard let d = fm.contents(atPath: path), let text = String(data: d, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").reversed() {
                guard let r = line.range(of: "applyAuthResult: email=") else { continue }
                let email = line[r.upperBound...].prefix { $0 != "," && !$0.isWhitespace }
                if email.contains("@") { return String(email) }
            }
        }
        return nil
    }

    private static func readUsage(binary: String?) async -> ProviderReading {
        guard let agy = binary else {
            return Readers.errorReading("agy wasn't found. Set its path in this provider's settings.", source: "agy usage")
        }
        let r = await ProcessRunner.run(agy, ["usage", "--json"], input: "", timeout: 30)
        if let e = r.launchError { return Readers.errorReading("couldn't run agy: \(e)", source: "agy usage") }
        if r.timedOut { return Readers.errorReading("agy usage took longer than 30 s and was stopped.", source: "agy usage") }
        guard let json = jsonObject(in: r.stdout) else {
            let why = (r.stderr + r.stdout).split(separator: "\n").first.map(String.init) ?? "no output"
            return Readers.errorReading("agy usage didn't return JSON: \(why)", source: "agy usage")
        }
        if let status = json["status"] as? String, status != "SUCCESS" {
            let msg = (json["error"] as? String) ?? (json["response"] as? String) ?? status
            let lower = msg.lowercased()
            let hint = lower.contains("login") || lower.contains("sign") ? " (run agy login)" : ""
            return Readers.errorReading("agy usage: \(msg.prefix(160))\(hint)", source: "agy usage")
        }
        let data = (json["command"] as? [String: Any])?["data"] as? [String: Any]
        let groups = data?["groups"] as? [[String: Any]] ?? []
        var out = ProviderReading()
        out.source = "agy usage"
        for (gi, g) in groups.enumerated() {
            let group = shortName(g["name"] as? String ?? "Group \(gi + 1)")
            for (bi, b) in (g["buckets"] as? [[String: Any]] ?? []).enumerated() {
                if (b["disabled"] as? Bool) == true { continue }
                guard let left = Readers.number(b["remaining_fraction"]) else { continue }
                let win = (b["window"] as? String ?? "").lowercased()
                let minutes: Int? = win == "5h" ? 300 : (win == "weekly" || win == "week" ? 10080 : nil)
                let title = "\(group) · " + (minutes.map(Readers.windowTitle(minutes:)) ?? (b["name"] as? String ?? win))
                let id = (b["id"] as? String) ?? "agy-\(gi)-\(bi)"
                out.windows.append(UsageWindow(id: id, title: title,
                                               usedPercent: max(0, min(100, (1 - left) * 100)),
                                               resetsAt: Readers.iso(b["reset_time"] as? String), windowMinutes: minutes))
            }
        }
        if out.windows.isEmpty {
            return Readers.errorReading("agy usage returned no limits.", source: "agy usage")
        }
        out.limitReached = out.windows.contains { $0.usedPercent >= 100 }
        return out
    }

    /// "Claude and GPT models" → "Claude & GPT", "Gemini Models" → "Gemini".
    static func shortName(_ s: String) -> String {
        var n = s.replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
        n = n.replacingOccurrences(of: " and ", with: " & ")
        return n.trimmingCharacters(in: .whitespaces)
    }

    /// The JSON object in the output, skipping any lines printed before it.
    static func jsonObject(in text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8))) as? [String: Any]
    }
}

// MARK: - Custom commands

enum CustomReader {
    static func read(_ cfg: ProviderConfig) async -> ProviderReading {
        guard let cmd = cfg.usageCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !cmd.isEmpty else {
            return Readers.errorReading("No usage command set. Add one in this provider's settings.", source: "command", needsCommand: true)
        }
        let r = await ProcessRunner.shell(cmd, timeout: 20)
        if let e = r.launchError { return Readers.errorReading("couldn't run the command: \(e)", source: "command") }
        if r.timedOut { return Readers.errorReading("the usage command took longer than 20 s and was stopped.", source: "command") }
        if r.status != 0 {
            let line = r.stderr.split(separator: "\n").first.map(String.init) ?? "exit status \(r.status)"
            return Readers.errorReading("the usage command failed: \(line)", source: "command")
        }
        guard let parsed = CustomParser.parse(r.stdout, means: cfg.outputMeans) else {
            let first = r.stdout.split(separator: "\n").first.map { String($0.prefix(80)) } ?? "(no output)"
            return Readers.errorReading("couldn't read a percentage from the command's output: \(first)", source: "command")
        }
        var reading = ProviderReading()
        reading.windows = parsed.windows
        reading.source = "command"
        reading.account = parsed.account
        reading.plan = parsed.plan
        if let ac = cfg.accountCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !ac.isEmpty {
            let a = await ProcessRunner.shell(ac, timeout: 10)
            if a.status == 0, let l = a.stdout.split(separator: "\n").first {
                let t = String(l).trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { reading.account = t }
            }
        }
        return reading
    }
}

enum CustomParser {
    struct Parsed { var windows: [UsageWindow]; var account: String?; var plan: String? }

    static func parse(_ output: String, means: OutputMeans) -> Parsed? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("{"), let d = trimmed.data(using: .utf8),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            return parseJSON(o)
        }
        // Bare number on the first non-empty line: 37, 37%, 0.37 (a fraction when ≤ 1 with a dot).
        guard let first = trimmed.split(separator: "\n").first.map(String.init) else { return nil }
        let line = first.trimmingCharacters(in: .whitespaces)
        var value: Double?
        var hasPercent = false
        if let m = line.range(of: #"^-?\d+(\.\d+)?\s*%?$"#, options: .regularExpression) {
            let s = String(line[m]).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            hasPercent = line.contains("%")
            value = Double(s)
            if let v = value, !hasPercent, s.contains("."), v <= 1 { value = v * 100 }
        } else if let m = line.range(of: #"-?\d+(\.\d+)?\s*%"#, options: .regularExpression) {
            value = Double(String(line[m]).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
        }
        guard let v = value else { return nil }
        let used = means == .percentLeft ? 100 - v : v
        return Parsed(windows: [UsageWindow(id: "usage", title: "Usage", usedPercent: max(0, min(100, used)),
                                            resetsAt: nil, windowMinutes: nil)], account: nil, plan: nil)
    }

    private static func parseJSON(_ o: [String: Any]) -> Parsed? {
        var windows: [UsageWindow] = []
        if let arr = o["windows"] as? [[String: Any]] {
            for (i, w) in arr.enumerated() {
                let title = (w["title"] as? String) ?? "Window \(i + 1)"
                var used: Double?
                if let u = Readers.number(w["used"]) { used = u }
                else if let l = Readers.number(w["left"]) { used = 100 - l }
                guard let used else { continue }
                var reset: Date?
                if let n = Readers.number(w["resets_at"]), !(w["resets_at"] is String && Readers.iso(w["resets_at"] as? String) != nil) {
                    reset = Date(timeIntervalSince1970: n > 4_000_000_000 ? n / 1000 : n)
                } else if let s = w["resets_at"] as? String { reset = Readers.iso(s) }
                else if let secs = Readers.number(w["resets_in"]) { reset = Date().addingTimeInterval(secs) }
                let mins = Readers.number(w["window_minutes"]).map { Int($0) }
                let lower = title.lowercased()
                var id = "c\(i)"
                if lower.contains("5 h") || lower.contains("5h") || lower.contains("session") { id = "short" }
                else if lower == "week" || lower == "weekly" { id = "week" }
                windows.append(UsageWindow(id: id, title: title, usedPercent: max(0, min(100, used)), resetsAt: reset, windowMinutes: mins))
            }
        } else if let l = Readers.number(o["left"]) {
            windows = [UsageWindow(id: "usage", title: "Usage", usedPercent: max(0, min(100, 100 - l)), resetsAt: nil, windowMinutes: nil)]
        } else if let u = Readers.number(o["used"]) {
            windows = [UsageWindow(id: "usage", title: "Usage", usedPercent: max(0, min(100, u)), resetsAt: nil, windowMinutes: nil)]
        }
        guard !windows.isEmpty else { return nil }
        return Parsed(windows: windows, account: o["account"] as? String, plan: o["plan"] as? String)
    }
}
