import Foundation

/// Claude Code usage. Three sources, in order:
///  1. Claude Code's own OAuth login (read with /usr/bin/security, never refreshed or written) → Anthropic's usage API.
///  2. `claude` in a pseudo-terminal, typing `/usage` and reading the screen.
///  3. The usage snapshot Claude Code itself keeps in ~/.claude.json (marked as an older reading).
enum ClaudeReader {
    static var skipKeychain: Bool { ProcessInfo.processInfo.environment["JUICE_CLAUDE_NO_KEYCHAIN"] == "1" }

    static func read(binary: String?) async -> ProviderReading {
        var notes: [String] = []
        let acct = accountInfo()

        // 1. API with Claude Code's login.
        if !skipKeychain {
            switch await viaAPI() {
            case .success(var r):
                r.account = acct.email; r.plan = r.plan ?? acct.plan
                return r
            case .failure(let f):
                notes.append(f.message)
            }
        }
        // 2. /usage in a pseudo-terminal.
        if let binary {
            switch await viaUsageCommand(binary: binary) {
            case .success(var r):
                r.account = acct.email; r.plan = acct.plan
                return r
            case .failure(let f):
                notes.append("/usage: \(f.message)")
            }
        } else {
            notes.append("claude was not found")
        }
        // 3. Claude Code's own cached snapshot.
        if var r = fromCache() {
            r.account = acct.email; r.plan = acct.plan
            r.error = "Couldn't read live usage (\(notes.joined(separator: "; "))). Showing the snapshot Claude Code saved."
            return r
        }
        var err = Readers.errorReading(notes.isEmpty ? "couldn't read Claude's usage" : notes.joined(separator: "; "),
                                       source: "Claude Code")
        if !skipKeychain { err.error = (err.error ?? "") + " Open Claude Code once to refresh its login." }
        err.account = acct.email; err.plan = acct.plan
        return err
    }

    struct Failure: Error { var message: String }

    // MARK: account

    static func accountInfo() -> (email: String?, name: String?, plan: String?) {
        guard let oa = Readers.jsonFile("~/.claude.json")?["oauthAccount"] as? [String: Any] else { return (nil, nil, nil) }
        var plan: String?
        if let t = oa["organizationType"] as? String {
            var p = t.replacingOccurrences(of: "claude_", with: "").replacingOccurrences(of: "_", with: " ")
            p = p.split(separator: " ").map { Readers.titleCase(String($0)) }.joined(separator: " ")
            plan = p
        }
        return (oa["emailAddress"] as? String, oa["displayName"] as? String, plan)
    }

    // MARK: 1. API

    static func viaAPI() async -> Result<ProviderReading, Failure> {
        let sec = await ProcessRunner.run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"], timeout: 10)
        if sec.timedOut || sec.status != 0 || sec.launchError != nil {
            return .failure(Failure(message: "no Claude Code login in the Keychain"))
        }
        guard let d = sec.stdout.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let oauth = o["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else {
            return .failure(Failure(message: "Claude Code's login has an unexpected shape"))
        }
        let sub = (oauth["subscriptionType"] as? String).map { Readers.titleCase($0) }
        if let exp = Readers.number(oauth["expiresAt"]), exp / 1000 < Date().timeIntervalSince1970 {
            return .failure(Failure(message: "Claude Code's login has expired"))
        }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, timeoutInterval: 15)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("Juice/\(JuiceInfo.version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 { return .failure(Failure(message: "the usage API rejected Claude Code's login (401)")) }
            guard (200..<300).contains(code) else { return .failure(Failure(message: "the usage API answered HTTP \(code)")) }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure(Failure(message: "the usage API reply wasn't JSON"))
            }
            let ws = windows(fromUsageJSON: json)
            if ws.isEmpty { return .failure(Failure(message: "the usage API reply had no windows")) }
            var r = ProviderReading()
            r.windows = ws
            r.source = "Anthropic usage API"
            r.plan = sub
            return .success(r)
        } catch {
            return .failure(Failure(message: "the usage API couldn't be reached: \(error.localizedDescription)"))
        }
    }

    /// Shared by the API reply and Claude Code's cached snapshot (`five_hour`, `seven_day`, …).
    static func windows(fromUsageJSON json: [String: Any]) -> [UsageWindow] {
        var out: [UsageWindow] = []
        func add(_ key: String, id: String, title: String, minutes: Int?) {
            guard let w = json[key] as? [String: Any], let u = Readers.number(w["utilization_precise"]) ?? Readers.number(w["utilization"]) else { return }
            out.append(UsageWindow(id: id, title: title, usedPercent: max(0, min(100, u)),
                                   resetsAt: Readers.iso(w["resets_at"] as? String), windowMinutes: minutes))
        }
        add("five_hour", id: "short", title: "5 hours", minutes: 300)
        add("seven_day", id: "week", title: "Week", minutes: 10080)
        add("seven_day_opus", id: "week-opus", title: "Week · Opus", minutes: 10080)
        add("seven_day_sonnet", id: "week-sonnet", title: "Week · Sonnet", minutes: 10080)
        return out
    }

    // MARK: 3. Claude Code's cached snapshot

    static func fromCache() -> ProviderReading? {
        guard let cache = Readers.jsonFile("~/.claude.json")?["cachedUsageUtilization"] as? [String: Any],
              let util = cache["utilization"] as? [String: Any] else { return nil }
        let ws = windows(fromUsageJSON: util)
        guard !ws.isEmpty else { return nil }
        var r = ProviderReading()
        r.windows = ws
        r.source = "Claude Code's saved snapshot"
        r.fromLastSession = true
        if let ms = Readers.number(cache["fetchedAtMs"]) { r.fetchedAt = Date(timeIntervalSince1970: ms / 1000) }
        return r
    }

    // MARK: 2. `/usage` in a pseudo-terminal

    static func viaUsageCommand(binary: String, debug: ((String) -> Void)? = nil) async -> Result<ProviderReading, Failure> {
        var env = BinaryLocator.childEnvironment()
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        let child = ChildProcess(path: binary, args: [], env: env, cwd: Paths.probe.path, mode: .pty(rows: 40, cols: 120))
        if let e = child.launchError { return .failure(Failure(message: e)) }
        let screen = VTScreen(rows: 40, cols: 120)
        var fed = 0
        func pump() {
            let d = child.rawOutput
            if d.count > fed { screen.feed(d.subdata(in: fed..<d.count)); fed = d.count }
        }
        defer { child.terminateNow() }

        // Wait for the first stable screen; answer a trust question if one shows up.
        var lastCount = 0
        var lastChange = Date()
        var answeredTrust = false
        let start = Date()
        var ready = false
        while Date().timeIntervalSince(start) < 25 {
            try? await Task.sleep(nanoseconds: 120_000_000)
            if child.hasExited {
                pump(); debug?(screen.text + "\n[exit status \(child.status)]")
                return .failure(Failure(message: "claude exited early"))
            }
            let n = child.rawOutput.count
            if n != lastCount { lastCount = n; lastChange = Date() }
            pump()
            let idle = Date().timeIntervalSince(lastChange)
            let text = screen.text.lowercased()
            if text.contains("yes, i trust") && !answeredTrust && idle > 0.6 {
                // Juice's own, empty folder: pick "Yes". The cursor starts on "No, exit".
                answeredTrust = true
                let selected = screen.lines.first(where: { $0.contains("❯") })?.lowercased() ?? ""
                if selected.contains("no") {
                    child.write("\u{1B}[B")
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
                child.write("\r")
                lastChange = Date()
                continue
            }
            if n > 0 && idle > 1.3 && !text.contains("loading") {
                ready = true
                break
            }
        }
        if !ready { return .failure(Failure(message: "claude didn't show a prompt in time")) }

        child.write("/usage")
        try? await Task.sleep(nanoseconds: 700_000_000)
        child.write("\r")

        var parsed: [UsageWindow] = []
        let t0 = Date()
        while Date().timeIntervalSince(t0) < 13 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            pump()
            parsed = parseUsageScreen(screen.lines)
            if !parsed.isEmpty && Date().timeIntervalSince(t0) > 1.2 {
                // give the screen a moment to finish drawing, then read once more
                try? await Task.sleep(nanoseconds: 700_000_000)
                pump()
                parsed = parseUsageScreen(screen.lines)
                break
            }
        }
        debug?(screen.text)
        child.write("\u{1B}")
        try? await Task.sleep(nanoseconds: 250_000_000)
        child.write("/exit\r")
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !parsed.isEmpty else { return .failure(Failure(message: "the usage screen had no percentages I could read")) }
        var r = ProviderReading()
        r.windows = parsed
        r.source = "/usage"
        return .success(r)
    }

    // MARK: parsing the usage screen

    static func parseUsageScreen(_ lines: [String]) -> [UsageWindow] {
        var out: [UsageWindow] = []
        var label: String?
        var pendingIndex: Int?
        let pct = try! NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*%\s*used"#, options: .caseInsensitive)
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let ns = line as NSString
            if let m = pct.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let used = Double(ns.substring(with: m.range(at: 1))) ?? 0
                // Label: text on the same line before the bar/percent, else the last label line.
                var title = label
                let before = ns.substring(to: m.range.location)
                let letters = before.filter { $0.isLetter || $0 == " " || $0 == "(" || $0 == ")" || $0 == "·" || $0.isNumber }
                    .trimmingCharacters(in: .whitespaces)
                if letters.lowercased().hasPrefix("current") { title = letters }
                guard let t = title else { continue }
                let (id, nice) = classify(t)
                if out.contains(where: { $0.id == id }) { pendingIndex = nil; continue }
                out.append(UsageWindow(id: id, title: nice, usedPercent: used, resetsAt: nil, windowMinutes: id == "short" ? 300 : (id.hasPrefix("week") ? 10080 : nil)))
                pendingIndex = out.count - 1
                continue
            }
            if line.lowercased().hasPrefix("resets"), let i = pendingIndex {
                if let d = parseReset(line) { out[i].resetsAt = d }
                pendingIndex = nil
                continue
            }
            if line.lowercased().hasPrefix("current ") && !line.contains("%") {
                label = line
                pendingIndex = nil
            }
        }
        return out
    }

    static func classify(_ label: String) -> (String, String) {
        let l = label.lowercased()
        if l.contains("session") { return ("short", "5 hours") }
        if l.contains("week") {
            if l.contains("opus") { return ("week-opus", "Week · Opus") }
            if l.contains("sonnet") { return ("week-sonnet", "Week · Sonnet") }
            if l.contains("all models") || !l.contains("(") { return ("week", "Week") }
            let inner = label.split(separator: "(").last.map { String($0).replacingOccurrences(of: ")", with: "") } ?? label
            let name = inner.replacingOccurrences(of: " only", with: "").trimmingCharacters(in: .whitespaces)
            return ("week-" + name.lowercased().replacingOccurrences(of: " ", with: "-"), "Week · \(Readers.titleCase(name))")
        }
        return (l.replacingOccurrences(of: " ", with: "-"), label)
    }

    /// "Resets 3:59pm (Asia/Kolkata)", "Resets Dec 24 at 3:59pm", "Resets Dec 24, 3:59pm (Asia/Kolkata)".
    static func parseReset(_ line: String, now: Date = Date()) -> Date? {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.lowercased().hasPrefix("resets") { s = String(s.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
        if let dot = s.range(of: " · ") { s = String(s[..<dot.lowerBound]) }   // "… · 4h 17m of 5h"
        var tz = TimeZone.current
        if let r = s.range(of: #"\(([^)]+)\)"#, options: .regularExpression) {
            let name = String(s[r]).trimmingCharacters(in: CharacterSet(charactersIn: "() "))
            if let z = TimeZone(identifier: name) { tz = z }
            s.removeSubrange(r)
        }
        s = s.replacingOccurrences(of: " at ", with: " ").replacingOccurrences(of: ",", with: " ")
            .split(separator: " ").joined(separator: " ")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        // time only
        let timeFmts = ["h:mma", "h:mm a", "ha", "h a", "HH:mm"]
        let dateFmts = ["MMM d h:mma", "MMM d h:mm a", "MMM d ha", "MMM d h a", "MMM d HH:mm", "MMMM d h:mma", "MMMM d ha", "MMM d"]
        func fmt(_ f: String) -> DateFormatter {
            let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.timeZone = tz; d.dateFormat = f
            d.amSymbol = "am"; d.pmSymbol = "pm"
            return d
        }
        let lower = s.lowercased()
        for f in timeFmts {
            if let t = fmt(f).date(from: lower) ?? fmt(f).date(from: s) {
                let hm = cal.dateComponents([.hour, .minute], from: t)
                var c = cal.dateComponents([.year, .month, .day], from: now)
                c.hour = hm.hour; c.minute = hm.minute; c.second = 0
                if var d = cal.date(from: c) {
                    if d <= now { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
                    return d
                }
            }
        }
        for f in dateFmts {
            for candidate in [s, lower.capitalized.replacingOccurrences(of: "Am", with: "am").replacingOccurrences(of: "Pm", with: "pm")] {
                if let t = fmt(f).date(from: candidate) {
                    var c = cal.dateComponents([.month, .day, .hour, .minute], from: t)
                    c.year = cal.component(.year, from: now); c.second = 0
                    if f == "MMM d" { c.hour = 0; c.minute = 0 }
                    if var d = cal.date(from: c) {
                        if d < now.addingTimeInterval(-86400) { d = cal.date(byAdding: .year, value: 1, to: d) ?? d }
                        return d
                    }
                }
            }
        }
        return nil
    }
}
