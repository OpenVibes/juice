import Foundation
import SwiftUI

// MARK: - Colour

/// A plain sRGB colour that encodes as "#RRGGBB" in the config file.
struct JColor: Codable, Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        if s.count == 8 {
            r = Double((v >> 24) & 0xFF) / 255
            g = Double((v >> 16) & 0xFF) / 255
            b = Double((v >> 8) & 0xFF) / 255
            a = Double(v & 0xFF) / 255
        } else {
            r = Double((v >> 16) & 0xFF) / 255
            g = Double((v >> 8) & 0xFF) / 255
            b = Double(v & 0xFF) / 255
            a = 1
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        self.init(hex: try c.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(hex)
    }

    var hex: String {
        func h(_ x: Double) -> String { String(format: "%02X", Int((max(0, min(1, x)) * 255).rounded())) }
        return "#" + h(r) + h(g) + h(b)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }

    func mix(_ o: JColor, _ t: Double) -> JColor {
        let t = max(0, min(1, t))
        return JColor(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t, a: a + (o.a - a) * t)
    }
    func lighter(_ t: Double) -> JColor { mix(.white, t) }
    func darker(_ t: Double) -> JColor { mix(JColor(r: 0.05, g: 0.02, b: 0.03), t) }
    func opacity(_ x: Double) -> JColor { JColor(r: r, g: g, b: b, a: x * a) }

    static let white = JColor(r: 1, g: 1, b: 1)
    static let black = JColor(r: 0, g: 0, b: 0)

    // Brand
    static let ink = JColor(hex: "#120E10")
    static let grapefruit = JColor(hex: "#FF6F91")
    static let mint = JColor(hex: "#7FE0C4")
    static let amber = JColor(hex: "#FFB454")
    static let cream = JColor(hex: "#F4E9E6")
    static let dim = JColor(hex: "#A99B9B")
}

// MARK: - Provider config

enum ProviderKind: String, Codable, CaseIterable {
    case claude, codex, gemini, antigravity, custom
}

enum Garnish: String, Codable, CaseIterable, Identifiable {
    case citrusWheel, mint, berries, starFruit, lemonWedge, cherry, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .citrusWheel: return "Citrus wheel"
        case .mint: return "Mint leaves"
        case .berries: return "Berry pair"
        case .starFruit: return "Star fruit"
        case .lemonWedge: return "Lemon wedge"
        case .cherry: return "Cherries"
        case .none: return "None"
        }
    }
}

enum CupShows: String, Codable, CaseIterable, Identifiable {
    case tightest, shortWindow, week
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tightest: return "Tightest window"
        case .shortWindow: return "Short window (5 h)"
        case .week: return "Week"
        }
    }
}

enum OutputMeans: String, Codable, CaseIterable, Identifiable {
    case percentLeft, percentUsed
    var id: String { rawValue }
    var title: String { self == .percentLeft ? "Percent left" : "Percent used" }
}

struct ProviderConfig: Codable, Identifiable, Equatable {
    var id: String
    var kind: ProviderKind
    var name: String
    var enabled: Bool = true
    /// Bottom colour of the juice (the only colour when `color2` is nil).
    var color1: JColor
    /// Optional top colour: makes a layered drink.
    var color2: JColor?
    var garnish: Garnish
    var cupShows: CupShows = .tightest
    /// Full path the user picked for the CLI binary.
    var binaryOverride: String?
    /// Binary name (custom providers) used for "installed" detection.
    var binaryName: String = ""
    var usageCommand: String?
    var outputMeans: OutputMeans = .percentLeft
    var accountCommand: String?

    var isCustom: Bool { kind == .custom }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, enabled, color1, color2, garnish, cupShows, binaryOverride, binaryName
        case usageCommand, outputMeans, accountCommand
    }

    init(id: String, kind: ProviderKind, name: String, enabled: Bool = true, color1: JColor, color2: JColor? = nil,
         garnish: Garnish, cupShows: CupShows = .tightest, binaryName: String = "") {
        self.id = id; self.kind = kind; self.name = name; self.enabled = enabled
        self.color1 = color1; self.color2 = color2; self.garnish = garnish
        self.cupShows = cupShows; self.binaryName = binaryName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let kind = try c.decodeIfPresent(ProviderKind.self, forKey: .kind) ?? .custom
        let base = ProviderConfig.defaults(kind: kind, id: id)
        self.id = id
        self.kind = kind
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? base.name
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        color1 = try c.decodeIfPresent(JColor.self, forKey: .color1) ?? base.color1
        color2 = try c.decodeIfPresent(JColor.self, forKey: .color2)
        garnish = try c.decodeIfPresent(Garnish.self, forKey: .garnish) ?? base.garnish
        cupShows = try c.decodeIfPresent(CupShows.self, forKey: .cupShows) ?? .tightest
        binaryOverride = try c.decodeIfPresent(String.self, forKey: .binaryOverride)
        binaryName = try c.decodeIfPresent(String.self, forKey: .binaryName) ?? base.binaryName
        usageCommand = try c.decodeIfPresent(String.self, forKey: .usageCommand)
        outputMeans = try c.decodeIfPresent(OutputMeans.self, forKey: .outputMeans) ?? .percentLeft
        accountCommand = try c.decodeIfPresent(String.self, forKey: .accountCommand)
    }

    /// The binary name Juice looks for.
    var lookupName: String {
        switch kind {
        case .claude: return "claude"
        case .codex: return "codex"
        case .gemini: return "gemini"
        case .antigravity: return "agy"
        case .custom: return binaryName
        }
    }

    static func defaults(kind: ProviderKind, id: String? = nil) -> ProviderConfig {
        switch kind {
        case .claude:
            return ProviderConfig(id: id ?? "claude", kind: .claude, name: "Claude",
                                  color1: JColor(hex: "#D97757"), garnish: .citrusWheel, binaryName: "claude")
        case .codex:
            return ProviderConfig(id: id ?? "codex", kind: .codex, name: "Codex",
                                  color1: JColor(hex: "#10A37F"), garnish: .mint, binaryName: "codex")
        case .gemini:
            return ProviderConfig(id: id ?? "gemini", kind: .gemini, name: "Gemini",
                                  color1: JColor(hex: "#7B5CF0"), color2: JColor(hex: "#4F8DF7"),
                                  garnish: .berries, binaryName: "gemini")
        case .antigravity:
            return ProviderConfig(id: id ?? "antigravity", kind: .antigravity, name: "Antigravity",
                                  color1: JColor(hex: "#3D4FD1"), color2: JColor(hex: "#3FA9F5"),
                                  garnish: .starFruit, binaryName: "agy")
        case .custom:
            return ProviderConfig(id: id ?? "custom-\(UUID().uuidString.prefix(8).lowercased())", kind: .custom,
                                  name: "My CLI", color1: JColor(hex: "#F2B84B"), garnish: .lemonWedge)
        }
    }

    static var builtinSet: [ProviderConfig] {
        [.defaults(kind: .claude), .defaults(kind: .codex), .defaults(kind: .gemini), .defaults(kind: .antigravity)]
    }
}

// MARK: - App config

struct JuiceConfig: Codable, Equatable {
    static let currentVersion = 1

    var version: Int = JuiceConfig.currentVersion
    /// Minutes; 0 = manual.
    var refreshMinutes: Int = 5
    var emptyText: String = "Juice is over"
    var showAccounts: Bool = false
    var showMissing: Bool = true
    var showMainWindowAtLaunch: Bool = true
    var showInDock: Bool = true
    var showInMenuBar: Bool = true
    var launchAtLogin: Bool = false
    var sounds: Bool = false
    var notifyEmpty: Bool = true
    var notifyRefilled: Bool = true
    var notifyLow: Bool = false
    /// Send readings to a Juice server (the key lives in the Keychain, see ServerLink).
    var serverEnabled: Bool = false
    var serverURL: String = ""
    var serverComputerName: String = "This Mac"
    var providers: [ProviderConfig] = ProviderConfig.builtinSet

    init() {}

    enum CodingKeys: String, CodingKey {
        case version, refreshMinutes, emptyText, showAccounts, showMissing, showMainWindowAtLaunch
        case showInDock, showInMenuBar, launchAtLogin, sounds, notifyEmpty, notifyRefilled, notifyLow, providers
        case serverEnabled, serverURL, serverComputerName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = JuiceConfig()
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? d.version
        refreshMinutes = try c.decodeIfPresent(Int.self, forKey: .refreshMinutes) ?? d.refreshMinutes
        emptyText = try c.decodeIfPresent(String.self, forKey: .emptyText) ?? d.emptyText
        showAccounts = try c.decodeIfPresent(Bool.self, forKey: .showAccounts) ?? d.showAccounts
        showMissing = try c.decodeIfPresent(Bool.self, forKey: .showMissing) ?? d.showMissing
        showMainWindowAtLaunch = try c.decodeIfPresent(Bool.self, forKey: .showMainWindowAtLaunch) ?? d.showMainWindowAtLaunch
        showInDock = try c.decodeIfPresent(Bool.self, forKey: .showInDock) ?? d.showInDock
        showInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? d.showInMenuBar
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        sounds = try c.decodeIfPresent(Bool.self, forKey: .sounds) ?? d.sounds
        notifyEmpty = try c.decodeIfPresent(Bool.self, forKey: .notifyEmpty) ?? d.notifyEmpty
        notifyRefilled = try c.decodeIfPresent(Bool.self, forKey: .notifyRefilled) ?? d.notifyRefilled
        notifyLow = try c.decodeIfPresent(Bool.self, forKey: .notifyLow) ?? d.notifyLow
        serverEnabled = try c.decodeIfPresent(Bool.self, forKey: .serverEnabled) ?? d.serverEnabled
        serverURL = try c.decodeIfPresent(String.self, forKey: .serverURL) ?? d.serverURL
        serverComputerName = try c.decodeIfPresent(String.self, forKey: .serverComputerName) ?? d.serverComputerName
        var provs = try c.decodeIfPresent([ProviderConfig].self, forKey: .providers) ?? d.providers
        // A new built-in provider added in a later version shows up at the end.
        for b in ProviderConfig.builtinSet where !provs.contains(where: { $0.id == b.id }) { provs.append(b) }
        providers = provs
        version = JuiceConfig.currentVersion
    }
}

// MARK: - Readings

struct UsageWindow: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var usedPercent: Double
    var resetsAt: Date?
    var windowMinutes: Int?

    enum Kind { case short, week, other }
    var kind: Kind {
        if id == "short" { return .short }
        if id == "week" { return .week }
        if let m = windowMinutes {
            if m <= 720 { return .short }
            if m >= 5000 { return .week }
        }
        return .other
    }

    /// Used percent as of `now`: a window whose reset time has passed counts as fresh.
    func effectiveUsed(now: Date) -> Double {
        if let r = resetsAt, r <= now { return 0 }
        return max(0, min(100, usedPercent))
    }
}

struct ProviderReading: Codable, Equatable {
    var windows: [UsageWindow] = []
    var account: String?
    var plan: String?
    var source: String = ""
    var fetchedAt: Date = Date()
    var error: String?
    var installed: Bool = true
    var limitReached: Bool = false
    /// True when the numbers come from an older local record rather than a live read.
    var fromLastSession: Bool = false
    /// The provider has no reader of its own yet: the UI offers to add a usage command.
    var needsCommand: Bool = false

    var hasData: Bool { !windows.isEmpty }

    /// Percent left for the cup, as of `now`.
    func percentLeft(cup: CupShows, now: Date) -> Double? {
        guard hasData else { return nil }
        func left(_ w: UsageWindow) -> Double { 100 - w.effectiveUsed(now: now) }
        var picked: UsageWindow?
        switch cup {
        case .tightest:
            picked = windows.min(by: { left($0) < left($1) })
        case .shortWindow:
            picked = windows.first(where: { $0.kind == .short })
        case .week:
            picked = windows.first(where: { $0.id == "week" }) ?? windows.first(where: { $0.kind == .week })
        }
        let w = picked ?? windows.min(by: { left($0) < left($1) })!
        var l = left(w)
        if limitReached && cup == .tightest { l = 0 }
        return max(0, min(100, l))
    }

    /// The window the cup is showing (same rule as `percentLeft`).
    func cupWindow(cup: CupShows, now: Date) -> UsageWindow? {
        guard hasData else { return nil }
        func left(_ w: UsageWindow) -> Double { 100 - w.effectiveUsed(now: now) }
        switch cup {
        case .tightest: return windows.min(by: { left($0) < left($1) })
        case .shortWindow: return windows.first(where: { $0.kind == .short }) ?? windows.min(by: { left($0) < left($1) })
        case .week:
            return windows.first(where: { $0.id == "week" }) ?? windows.first(where: { $0.kind == .week })
                ?? windows.min(by: { left($0) < left($1) })
        }
    }
}

// MARK: - Display model (what the UI draws)

enum GlassState: Equatable {
    case loading
    case ok
    case low
    case empty
    case error      // never read successfully: frosted glass with a "?"
    case missing    // CLI not installed: ghost outline
}

struct WindowDisplay: Identifiable, Equatable {
    var id: String
    var title: String
    var percentLeft: Double
    var resetsAt: Date?
}

struct GlassDisplay: Identifiable, Equatable {
    var id: String
    var name: String
    var c1: JColor
    var c2: JColor?
    var garnish: Garnish
    var state: GlassState
    /// 0...1 fill (what the glass should show; stale readings keep their last level).
    var level: Double
    var percentLeft: Double?
    var resetsAt: Date?
    var account: String?
    var plan: String?
    var windows: [WindowDisplay] = []
    var sourceLine: String?
    var errorText: String?
    /// The reading shown is an older one because the latest read failed.
    var stale: Bool = false
    var lastReadAgo: String?
    var cupWindowTitle: String?
}

// MARK: - Formatting helpers

enum Fmt {
    static func countdown(to date: Date, now: Date = Date()) -> String {
        let s = Int(date.timeIntervalSince(now))
        if s <= 0 { return "now" }
        let m = (s + 59) / 60
        if m < 1 { return "<1 m" }
        if m < 60 { return "\(m) m" }
        let h = m / 60
        if h < 24 { return "\(h) h \(String(format: "%02d", m % 60)) m" }
        let d = h / 24
        return "\(d) d \(h % 24) h"
    }

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 45 { return "just now" }
        let m = s / 60
        if m < 60 { return "\(max(1, m)) min ago" }
        let h = m / 60
        if h < 24 { return "\(h) h ago" }
        return "\(h / 24) d ago"
    }

    static let clock: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; f.amSymbol = "am"; f.pmSymbol = "pm"; return f
    }()
    static let dayClock: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE h:mm a"; f.amSymbol = "am"; f.pmSymbol = "pm"; return f
    }()

    /// "3:59 pm" today, "Tue 3:59 pm" otherwise.
    static func resetClock(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? clock.string(from: date) : dayClock.string(from: date)
    }
}
