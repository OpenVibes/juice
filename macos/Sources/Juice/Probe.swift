import Foundation

/// `Juice --probe [--show-accounts] [provider ids…]`: reads every provider once with the real readers and prints JSON.
/// Accounts are redacted unless `--show-accounts`. Tokens are never printed.
enum Probe {
    static func run(args: [String]) async {
        let showAccounts = args.contains("--show-accounts")
        let wanted = args.filter { !$0.hasPrefix("--") }
        let cfg = ConfigStore.load()
        let providers = cfg.providers.filter { wanted.isEmpty || wanted.contains($0.id) }
        var out: [[String: Any]] = []
        let now = Date()
        let iso = ISO8601DateFormatter()
        let debug = ProcessInfo.processInfo.environment["JUICE_PROBE_DEBUG"] == "1"
        await withTaskGroup(of: (Int, [String: Any]).self) { group in
            for (i, p) in providers.enumerated() {
                group.addTask {
                    let det = await Detector.detect(p)
                    var item: [String: Any] = ["id": p.id, "name": p.name, "installed": det.installed]
                    if let path = det.path { item["path"] = path }
                    guard det.installed else { return (i, item) }
                    if debug, p.kind == .claude, let bin = det.path {
                        _ = await ClaudeReader.viaUsageCommand(binary: bin) { screen in
                            FileHandle.standardError.write(Data(("--- /usage screen (redacted) ---\n" + redact(screen) + "\n---\n").utf8))
                        }
                    }
                    let r = await Readers.read(p, binary: det.path)
                    item["source"] = r.source
                    item["plan"] = r.plan ?? NSNull()
                    item["account"] = r.account == nil ? NSNull() : (showAccounts ? r.account! : "<account>")
                    item["error"] = r.error.map { redact($0) } ?? NSNull()
                    item["fromLastSession"] = r.fromLastSession
                    item["limitReached"] = r.limitReached
                    item["fetchedAt"] = iso.string(from: r.fetchedAt)
                    item["windows"] = r.windows.map { w -> [String: Any] in
                        [
                            "id": w.id, "title": w.title,
                            "usedPercent": (w.usedPercent * 10).rounded() / 10,
                            "percentLeft": ((100 - w.effectiveUsed(now: now)) * 10).rounded() / 10,
                            "resetsAt": w.resetsAt.map { iso.string(from: $0) } ?? NSNull(),
                        ]
                    }
                    item["cupPercentLeft"] = r.percentLeft(cup: p.cupShows, now: now).map { ($0 * 10).rounded() / 10 } ?? NSNull()
                    return (i, item)
                }
            }
            var collected: [(Int, [String: Any])] = []
            for await x in group { collected.append(x) }
            out = collected.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let s = String(data: d, encoding: .utf8) {
            print(s)
        }
    }

    /// Masks e-mail addresses (and, in screens, organisation lines).
    static func redact(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, with: "<email>", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)([^\n]*organization[^\n]*)"#, with: "<org line>", options: .regularExpression)
        return t
    }
}
