import SwiftUI
import AppKit

/// JUICE_SNAPSHOT=/path.png [JUICE_SNAPSHOT_VIEW=shelf|menubar|settings-general|settings-providers|settings-add|detail:<id>|glass:<id>]
/// [JUICE_SNAPSHOT_ACTION=slosh:<id>|drag:<id>:<dx>[:release]|select:<id>] [JUICE_SNAPSHOT_SIZE=1100x640] [JUICE_SNAPSHOT_TIME=4.5]
/// Renders one frame of the real views, with the physics stepped deterministically, then exits.
@MainActor
enum SnapshotRunner {
    static func runIfRequested() -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["JUICE_SNAPSHOT"] else { return false }
        let store = AppModel.store
        if !store.demo {
            store.start()
            let end = Date().addingTimeInterval(25)
            while Date() < end && (store.displays().contains { $0.state == .loading }) {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
            }
        }
        let view = env["JUICE_SNAPSHOT_VIEW"] ?? "shelf"
        var size = CGSize(width: 1120, height: 700)
        if view == "menubar" { size = CGSize(width: 468, height: 356) }
        if view.hasPrefix("settings") { size = CGSize(width: 720, height: view == "settings-general" ? 800 : 640) }
        if view.hasPrefix("glass:") { size = CGSize(width: 340, height: 560) }
        if let s = env["JUICE_SNAPSHOT_SIZE"]?.split(separator: "x"), s.count == 2, let w = Double(s[0]), let h = Double(s[1]) {
            size = CGSize(width: w, height: h)
        }
        let T = Double(env["JUICE_SNAPSHOT_TIME"] ?? "") ?? 4.5
        let action = env["JUICE_SNAPSHOT_ACTION"]

        func parseID(_ s: String) -> String { s }

        switch view {
        case "menubar":
            let physics = ShelfPhysics()
            let shelfSize = CGSize(width: 468, height: 236)
            let t = simulate(store: store, physics: physics, size: shelfSize, compact: true, until: T, action: action, onlyID: nil)
            Snapshotter.render(MenuBarView(store: store, externalPhysics: physics, fixedTime: t), size: size, to: out)
        case "settings-general":
            store.settingsTab = .general
            Snapshotter.render(SettingsView(store: store, forcedTab: .general), size: size, to: out)
        case "settings-providers":
            store.settingsTab = .providers
            if store.settingsProviderID == nil { store.settingsProviderID = env["JUICE_SNAPSHOT_PROVIDER"] ?? "claude" }
            Snapshotter.render(SettingsView(store: store, forcedTab: .providers), size: size, to: out)
        case "settings-add":
            Snapshotter.render(AddProviderSheet(store: store, isPresented: .constant(true)).preferredColorScheme(.dark), size: CGSize(width: 520, height: 520), to: out)
        case "menubar-label":
            let img = MenuBarGlyphs.image(for: store.displays())
            let tmpl = MenuBarGlyphs.templateGlyph()
            let v = VStack(spacing: 0) {
                HStack(spacing: 18) { Image(nsImage: img); Image(nsImage: tmpl) }
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 36).background(Color(white: 0.16)).environment(\.colorScheme, .dark)
                HStack(spacing: 18) { Image(nsImage: MenuBarGlyphs.image(for: store.displays(), dark: false)); Image(nsImage: tmpl).colorInvert() }
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 36).background(Color(white: 0.93)).environment(\.colorScheme, .light)
            }
            Snapshotter.render(v, size: CGSize(width: 220, height: 72), to: out, scale: 4)
        case "settings-about":
            Snapshotter.render(SettingsView(store: store, forcedTab: .about), size: size, to: out)
        default:
            var only: String?
            if view.hasPrefix("detail:") { store.selectedID = String(view.dropFirst(7)) }
            if view.hasPrefix("glass:") { only = String(view.dropFirst(6)) }
            if let a = action, a.hasPrefix("select:") { store.selectedID = String(a.dropFirst(7)) }
            let cardH: CGFloat = store.selectedID != nil ? DetailCard.height : 0
            let shelfSize = CGSize(width: size.width, height: size.height - cardH)
            let physics = ShelfPhysics()
            let t = simulate(store: store, physics: physics, size: shelfSize, compact: false, until: T, action: action, onlyID: only)
            if let only {
                Snapshotter.render(ShelfView(store: store, physics: physics, compact: false, fixedTime: t, onlyID: only), size: size, to: out)
            } else {
                Snapshotter.render(MainView(store: store, externalPhysics: physics, fixedTime: t).preferredColorScheme(.dark), size: size, to: out)
            }
        }
        return true
    }

    /// Steps the physics at 60 Hz up to T, applies the action, steps a little more, and returns the final clock.
    static func simulate(store: JuiceStore, physics: ShelfPhysics, size: CGSize, compact: Bool, until T: Double,
                         action: String?, onlyID: String?) -> Double {
        var t = 0.0
        let dt = 1.0 / 60
        func once() {
            let all = store.displays()
            let displays = onlyID.map { id in all.filter { $0.id == id } } ?? all
            physics.layout = ShelfLayout(size: size, count: displays.count, compact: compact)
            physics.sync(displays: displays, now: t)
            if !store.shelfEvents.isEmpty { let e = store.shelfEvents; store.shelfEvents.removeAll(); physics.handle(e, now: t) }
            physics.advance(to: t)
        }
        while t < T { once(); t += dt }
        once()
        guard let action else { return t }
        let parts = action.split(separator: ":").map(String.init)
        let after = Double(ProcessInfo.processInfo.environment["JUICE_SNAPSHOT_ACTION_AT"] ?? "") ?? 0.28
        switch parts.first {
        case "slosh" where parts.count >= 2:
            physics.slosh(parts[1])
            let end = t + after
            while t < end { t += dt; once() }
        case "select" where parts.count >= 2:
            physics.wobble(parts[1])
            let end = t + after
            while t < end { t += dt; once() }
        case "drag" where parts.count >= 3:
            let dx = CGFloat(Double(parts[2]) ?? 120)
            let release = parts.count >= 4 && parts[3] == "release"
            let dur = Double(ProcessInfo.processInfo.environment["JUICE_SNAPSHOT_DRAG_SECONDS"] ?? "") ?? 0.32
            t = physics.simulateDrag(id: parts[1], dx: dx, duration: dur, release: release, startTime: t)
            if release { let end = t + after; while t < end { t += dt; once() } }
        case "hover" where parts.count >= 2:
            if let b = physics.body(parts[1]) { physics.hover(at: CGPoint(x: b.x + 10, y: physics.layout.baseY - 60 * physics.layout.u)) }
            let end = t + 0.6
            while t < end { t += dt; once() }
        case "pour" where parts.count >= 2:
            store.shelfEvents.append(.refreshed(parts[1]))
            let end = t + after
            while t < end { t += dt; once() }
        default: break
        }
        return t
    }
}
