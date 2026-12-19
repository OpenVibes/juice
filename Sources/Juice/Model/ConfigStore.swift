import Foundation

enum Paths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Juice", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static var config: URL {
        if let p = ProcessInfo.processInfo.environment["JUICE_CONFIG"], !p.isEmpty { return URL(fileURLWithPath: p) }
        return support.appendingPathComponent("config.json")
    }
    /// A folder Juice owns, used as the working directory when it has to start a CLI.
    static var probe: URL {
        let url = support.appendingPathComponent("probe", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static var home: String { NSHomeDirectory() }
}

enum ConfigStore {
    static func load() -> JuiceConfig {
        guard let data = try? Data(contentsOf: Paths.config),
              let cfg = try? JSONDecoder().decode(JuiceConfig.self, from: data) else {
            return JuiceConfig()
        }
        return cfg
    }

    static func save(_ cfg: JuiceConfig) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(cfg) else { return }
        try? data.write(to: Paths.config, options: .atomic)
    }
}
