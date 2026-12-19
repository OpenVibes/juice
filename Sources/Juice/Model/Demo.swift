import Foundation

/// Made-up providers and readings for JUICE_DEMO=1 (snapshots, screenshots). No subprocesses, no network.
/// JUICE_DEMO=film: five glasses that all read fine (no "can't read" or missing glass), for the launch film.
enum Demo {
    static var film: Bool { ProcessInfo.processInfo.environment["JUICE_DEMO"] == "film" }

    static var providers: [ProviderConfig] {
        var local = ProviderConfig(id: "custom-local", kind: .custom, name: "Local LLM", color1: JColor(hex: "#FF6F91"),
                                   garnish: .cherry, binaryName: "llm-local")
        local.usageCommand = "llm-local usage --json"
        let pocket = ProviderConfig(id: "custom-pocket", kind: .custom, name: "Pocket CLI", color1: JColor(hex: "#F2C94C"),
                                    garnish: .lemonWedge, binaryName: "pocket")
        return film ? [.defaults(kind: .claude), .defaults(kind: .codex), .defaults(kind: .gemini), .defaults(kind: .antigravity), local]
                    : [.defaults(kind: .claude), .defaults(kind: .codex), .defaults(kind: .gemini), .defaults(kind: .antigravity), local, pocket]
    }

    static var detections: [String: Detection] {
        [
            "claude": Detection(installed: true, path: "/Users/sam/.local/bin/claude"),
            "codex": Detection(installed: true, path: "/opt/homebrew/bin/codex"),
            "gemini": Detection(installed: true, path: "/opt/homebrew/bin/gemini"),
            "antigravity": Detection(installed: true, path: "/usr/local/bin/agy"),
            "custom-local": Detection(installed: true, path: "/usr/local/bin/llm-local"),
            "custom-pocket": Detection(installed: false, path: nil),
        ]
    }

    static func readings(now: Date = Date()) -> [String: ProviderReading] {
        func w(_ id: String, _ title: String, used: Double, in secs: Double, mins: Int? = nil) -> UsageWindow {
            UsageWindow(id: id, title: title, usedPercent: used, resetsAt: now.addingTimeInterval(secs), windowMinutes: mins)
        }
        var claude = ProviderReading()
        claude.windows = [w("short", "5 hours", used: 42, in: 2 * 3600 + 13 * 60, mins: 300),
                          w("week", "Week", used: 31, in: 3 * 86400 + 5 * 3600, mins: 10080),
                          w("week-opus", "Week · Opus", used: 12, in: 3 * 86400 + 5 * 3600, mins: 10080)]
        claude.account = "sam@example.com"; claude.plan = "Max"; claude.source = "Anthropic usage API"
        claude.fetchedAt = now.addingTimeInterval(-120)

        var codex = ProviderReading()
        codex.windows = [w("short", "5 hours", used: 73, in: 5200, mins: 300), w("week", "Week", used: 13, in: 5 * 86400, mins: 10080)]
        codex.account = "sam@example.com"; codex.plan = "Plus"; codex.source = "codex app-server"
        codex.fetchedAt = now.addingTimeInterval(-120)

        var gemini = ProviderReading()
        gemini.windows = [w("gemini:pro", "Pro", used: 100, in: 3840), w("gemini:flash", "Flash", used: 38, in: 3840)]
        gemini.account = "sam@example.com"; gemini.plan = "Free"; gemini.source = "Gemini quota API"
        gemini.fetchedAt = now.addingTimeInterval(-120)

        var agy = ProviderReading()
        agy.error = "agy usage: not signed in (run agy login)"
        agy.source = "agy usage"
        if film {
            agy = ProviderReading()
            agy.windows = [w("gemini-weekly", "Gemini · Week", used: 36, in: 2 * 86400 + 7 * 3600, mins: 10080),
                           w("3p-weekly", "Claude & GPT · Week", used: 48, in: 4 * 86400, mins: 10080)]
            agy.source = "agy usage"; agy.fetchedAt = now.addingTimeInterval(-120)
        }

        var local = ProviderReading()
        local.windows = [UsageWindow(id: "usage", title: "Today", usedPercent: 9, resetsAt: now.addingTimeInterval(9 * 3600), windowMinutes: nil)]
        local.source = "command"; local.fetchedAt = now.addingTimeInterval(-120)

        var pocket = ProviderReading(); pocket.installed = false

        return ["claude": claude, "codex": codex, "gemini": gemini, "antigravity": agy, "custom-local": local, "custom-pocket": pocket]
    }
}
