import Foundation
import SwiftUI
import AppKit
import ServiceManagement

enum SettingsTab: Hashable { case general, providers, about }

@MainActor
final class JuiceStore: ObservableObject {
    @Published var config: JuiceConfig {
        didSet { configChanged(old: oldValue) }
    }
    @Published private(set) var readings: [String: ProviderReading] = [:]
    @Published private(set) var lastGood: [String: ProviderReading] = [:]
    @Published private(set) var detections: [String: Detection] = [:]
    @Published private(set) var refreshing: Set<String> = []
    @Published private(set) var lastRefreshAll: Date?
    @Published var selectedID: String?
    @Published var settingsTab: SettingsTab = .general
    @Published var settingsProviderID: String?
    @Published var focusCommandField = false
    /// Set by the snapshot hooks.
    @Published var addingProvider = false

    let demo: Bool
    let server = ServerLink()
    /// Pour / swap events for the shelf physics (drained every frame).
    var shelfEvents: [ShelfEvent] = []
    private var timerTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var previousState: [String: GlassState] = [:]

    init(demo: Bool = false) {
        self.demo = demo
        if demo {
            var c = JuiceConfig()
            c.providers = Demo.providers
            c.showAccounts = ProcessInfo.processInfo.environment["JUICE_DEMO_SHOW_ACCOUNTS"] == "1"
            config = c
            readings = Demo.readings()
            lastGood = readings.filter { $0.value.hasData && $0.value.error == nil }
            detections = Demo.detections
            lastRefreshAll = Date().addingTimeInterval(-120)
        } else {
            config = ConfigStore.load()
        }
    }

    // MARK: lifecycle

    func start() {
        guard !demo else { return }
        server.attach(self)
        Task { await refreshAll(reason: "launch") }
        restartTimer()
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await self?.refreshAll(reason: "wake")
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let age = Date().timeIntervalSince(self.lastRefreshAll ?? .distantPast)
                let interval = self.config.refreshMinutes > 0 ? Double(self.config.refreshMinutes) * 60 : 15 * 60
                if age > interval { await self.refreshAll(reason: "activate") }
            }
        })
    }

    private func restartTimer() {
        timerTask?.cancel()
        guard !demo, config.refreshMinutes > 0 else { return }
        let secs = UInt64(config.refreshMinutes) * 60
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: secs * 1_000_000_000)
                if Task.isCancelled { return }
                await self?.refreshAll(reason: "timer")
            }
        }
    }

    private func configChanged(old: JuiceConfig) {
        guard !demo else { return }
        scheduleSave()
        if old.refreshMinutes != config.refreshMinutes { restartTimer() }
        if old.launchAtLogin != config.launchAtLogin { applyLaunchAtLogin() }
        if old.serverEnabled != config.serverEnabled || old.serverURL != config.serverURL
            || old.serverComputerName != config.serverComputerName {
            server.restart()
            if config.serverEnabled { Task { await server.send() } }
        }
        // Dock / menu bar: at least one stays on.
        if !config.showInDock && !config.showInMenuBar {
            if old.showInDock { config.showInMenuBar = true } else { config.showInDock = true }
            return
        }
        // Providers whose binary or command changed need a fresh detection / read.
        for p in config.providers {
            guard let o = old.providers.first(where: { $0.id == p.id }) else {
                Task { await refresh(p.id) }
                continue
            }
            if o.binaryOverride != p.binaryOverride || o.binaryName != p.binaryName || o.usageCommand != p.usageCommand
                || o.outputMeans != p.outputMeans || o.accountCommand != p.accountCommand || (o.enabled != p.enabled && p.enabled) {
                Task { await refresh(p.id) }
            }
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let cfg = config
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            ConfigStore.save(cfg)
        }
    }

    private func applyLaunchAtLogin() {
        do {
            if config.launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // Not fatal: the app may be running outside /Applications.
        }
    }

    // MARK: refreshing

    func refreshAll(reason: String) async {
        let ids = config.providers.filter { $0.enabled }.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for id in ids { group.addTask { @MainActor in await self.refresh(id) } }
        }
        lastRefreshAll = Date()
        await server.send()
    }

    func refreshNow() { Task { await refreshAll(reason: "manual") } }

    func refresh(_ id: String, manual: Bool = false) async {
        guard let cfg = config.providers.first(where: { $0.id == id }) else { return }
        if demo {
            if manual { shelfEvents.append(.refreshed(id)) }
            return
        }
        guard !refreshing.contains(id) else { return }
        refreshing.insert(id)
        defer { refreshing.remove(id) }
        let det = await Detector.detect(cfg)
        detections[id] = det
        guard det.installed else {
            var r = ProviderReading(); r.installed = false
            apply(id, reading: r)
            return
        }
        let reading = await Readers.read(cfg, binary: det.path)
        apply(id, reading: reading)
        if manual && reading.error == nil { shelfEvents.append(.refreshed(id)) }
    }

    /// Film/test hook (demo mode only): every window of this provider gets `percentLeft`.
    func debugSetLevel(_ id: String, percentLeft: Double) {
        guard demo, var r = readings[id] else { return }
        let used = max(0, min(100, 100 - percentLeft))
        for i in r.windows.indices { r.windows[i].usedPercent = used }
        r.error = nil
        r.limitReached = used >= 100
        r.fetchedAt = Date()
        readings[id] = r
        lastGood[id] = r
    }

    private func apply(_ id: String, reading: ProviderReading) {
        let old = display(for: id)
        readings[id] = reading
        if reading.hasData && (reading.error == nil || reading.fromLastSession) {
            if reading.error == nil { lastGood[id] = reading }
        }
        if let old, let new = display(for: id) { Notifier.shared.evaluate(old: old, new: new, config: config) }
    }

    // MARK: derived display

    func provider(_ id: String) -> ProviderConfig? { config.providers.first { $0.id == id } }

    func display(for id: String, now: Date = Date()) -> GlassDisplay? {
        guard let cfg = provider(id) else { return nil }
        return makeDisplay(cfg, now: now)
    }

    private func makeDisplay(_ cfg: ProviderConfig, now: Date) -> GlassDisplay {
        var d = GlassDisplay(id: cfg.id, name: cfg.name, c1: cfg.color1, c2: cfg.color2, garnish: cfg.garnish,
                             state: .loading, level: 0, percentLeft: nil, resetsAt: nil, account: nil, plan: nil)
        let det = detections[cfg.id]
        if let det, !det.installed { d.state = .missing; return d }
        guard let r = readings[cfg.id] else { return d }
        if !r.installed { d.state = .missing; return d }

        // Which reading do we show?
        var shown: ProviderReading?
        var stale = false
        if r.hasData {
            shown = r
            stale = r.error != nil || r.fromLastSession
        } else if let g = lastGood[cfg.id] {
            shown = g; stale = true
        }
        d.account = r.account ?? shown?.account
        d.plan = r.plan ?? shown?.plan
        d.errorText = r.error
        if let shown, let left = shown.percentLeft(cup: cfg.cupShows, now: now) {
            d.percentLeft = left
            d.level = max(0, min(1, left / 100))
            d.resetsAt = shown.cupWindow(cup: cfg.cupShows, now: now)?.resetsAt
            d.cupWindowTitle = shown.cupWindow(cup: cfg.cupShows, now: now)?.title
            d.stale = stale
            d.windows = shown.windows.map {
                WindowDisplay(id: $0.id, title: $0.title, percentLeft: 100 - $0.effectiveUsed(now: now), resetsAt: $0.resetsAt)
            }
            d.state = left <= 0.5 ? .empty : (left < 20 ? .low : .ok)
            if d.state == .empty { d.level = 0 }
            var src = shown.source
            if shown.fromLastSession && !src.isEmpty { src = "read via \(src)" } else if !src.isEmpty { src = "read via \(src)" }
            d.sourceLine = src.isEmpty ? nil : src + " · " + Fmt.ago(shown.fetchedAt, now: now)
            if stale { d.lastReadAgo = Fmt.ago(shown.fetchedAt, now: now) }
        } else {
            d.state = .error
            d.level = 0.5
            d.sourceLine = (r.source.isEmpty || r.source == "none") ? nil : "tried \(r.source)"
        }
        return d
    }

    /// Glasses in shelf order: enabled + installed first (config order), then the ghosts.
    func displays(now: Date = Date()) -> [GlassDisplay] {
        var present: [GlassDisplay] = [], ghosts: [GlassDisplay] = []
        for cfg in config.providers where cfg.enabled {
            let d = makeDisplay(cfg, now: now)
            if d.state == .missing { if config.showMissing { ghosts.append(d) } } else { present.append(d) }
        }
        return present + ghosts
    }

    // MARK: user actions

    func select(_ id: String?) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { selectedID = id }
    }

    func moveSelection(_ delta: Int) {
        let ids = displays().filter { $0.state != .missing }.map(\.id)
        guard !ids.isEmpty else { return }
        guard let cur = selectedID, let i = ids.firstIndex(of: cur) else { select(delta > 0 ? ids.first : ids.last); return }
        select(ids[(i + delta + ids.count) % ids.count])
    }

    func commitShelfOrder(_ visibleIDs: [String]) {
        // The visible glasses fill the slots they already occupy in the provider list, in the new order.
        var providers = config.providers
        let slots = providers.indices.filter { visibleIDs.contains(providers[$0].id) }
        let byID = Dictionary(uniqueKeysWithValues: providers.map { ($0.id, $0) })
        for (slot, id) in zip(slots, visibleIDs) { if let p = byID[id] { providers[slot] = p } }
        if providers != config.providers { config.providers = providers }
    }

    func moveProviders(from: IndexSet, to: Int) {
        config.providers.move(fromOffsets: from, toOffset: to)
    }

    func update(_ id: String, _ body: (inout ProviderConfig) -> Void) {
        guard let i = config.providers.firstIndex(where: { $0.id == id }) else { return }
        var p = config.providers[i]
        body(&p)
        if p != config.providers[i] { config.providers[i] = p }
    }

    func swapColours(_ a: String, _ b: String) {
        guard a != b, let ia = config.providers.firstIndex(where: { $0.id == a }),
              let ib = config.providers.firstIndex(where: { $0.id == b }) else { return }
        var ps = config.providers
        let (c1a, c2a) = (ps[ia].color1, ps[ia].color2)
        ps[ia].color1 = ps[ib].color1; ps[ia].color2 = ps[ib].color2
        ps[ib].color1 = c1a; ps[ib].color2 = c2a
        shelfEvents.append(.swapped(a, b))
        config.providers = ps
    }

    func resetColours() {
        var ps = config.providers
        for i in ps.indices where !ps[i].isCustom {
            let d = ProviderConfig.defaults(kind: ps[i].kind, id: ps[i].id)
            ps[i].color1 = d.color1; ps[i].color2 = d.color2
        }
        config.providers = ps
    }

    func addProvider(_ p: ProviderConfig) {
        config.providers.append(p)
        settingsProviderID = p.id
    }

    func removeProvider(_ id: String) {
        guard let p = provider(id), p.isCustom else { return }
        config.providers.removeAll { $0.id == id }
        readings[id] = nil; lastGood[id] = nil; detections[id] = nil
        if selectedID == id { selectedID = nil }
        if settingsProviderID == id { settingsProviderID = config.providers.first?.id }
    }

    /// Opens Settings on a provider (optionally focusing its usage-command field).
    func openProviderSettings(_ id: String, focusCommand: Bool = false) {
        settingsTab = .providers
        settingsProviderID = id
        focusCommandField = focusCommand
        NSApp.activate(ignoringOtherApps: true)
        if !SettingsOpener.open() { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
    }

    func statusLine(now: Date = Date()) -> String {
        if !refreshing.isEmpty { return "refreshing…" }
        guard let t = lastRefreshAll else { return config.refreshMinutes == 0 ? "manual refresh" : "reading…" }
        let every = config.refreshMinutes == 0 ? "manual" : "every \(config.refreshMinutes) min"
        return "updated \(Fmt.ago(t, now: now)) · \(every)"
    }
}

/// Hook so non-view code can open the Settings scene (set by the app on launch).
@MainActor
enum SettingsOpener {
    static var handler: (() -> Void)?
    @discardableResult static func open() -> Bool {
        if let h = handler { h(); return true }
        return false
    }
}
