import SwiftUI
import AppKit
import Combine

@MainActor
enum AppModel {
    static let store: JuiceStore = {
        let env = ProcessInfo.processInfo.environment
        return JuiceStore(demo: env["JUICE_DEMO"] == "1" || env["JUICE_DEMO"] == "film")
    }()
    static var openMain: (() -> Void)?
}

struct JuiceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppModel.store

    var body: some Scene {
        Window("Juice", id: "main") {
            MainView(store: store)
                .frame(minWidth: 640, minHeight: 470)
                .preferredColorScheme(.dark)
                .modifier(OpenMainRegistrar())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh All") { store.refreshNow() }.keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra(isInserted: Binding(get: { store.config.showInMenuBar },
                                         set: { v in if store.config.showInMenuBar != v { store.config.showInMenuBar = v } })) {
            MenuBarView(store: store).preferredColorScheme(.dark)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: store)
        }
    }
}

struct OpenMainRegistrar: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear { AppModel.openMain = { openWindow(id: "main") } }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var bag = Set<AnyCancellable>()

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        let store = AppModel.store
        store.start()
        Sounds.enabled = store.config.sounds
        NSApp.setActivationPolicy(store.config.showInDock ? .regular : .accessory)
        store.$config
            .map(\.showInDock).removeDuplicates().dropFirst()
            .sink { NSApp.setActivationPolicy($0 ? .regular : .accessory) }
            .store(in: &bag)
        store.$config
            .map(\.sounds).removeDuplicates()
            .sink { Sounds.enabled = $0 }
            .store(in: &bag)
        if let icon = AppIcon.image() { NSApp.applicationIconImage = icon }
        if !store.config.showMainWindowAtLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                NSApp.windows.first(where: { $0.title == "Juice" })?.orderOut(nil)
            }
        }
    }

    @MainActor func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let w = NSApp.windows.first(where: { $0.title == "Juice" }) { w.makeKeyAndOrderFront(nil) }
            else { AppModel.openMain?() }
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The icon is generated at build time, so a `swift run` build simply keeps the default one.
enum AppIcon {
    static func image() -> NSImage? { nil }
}
