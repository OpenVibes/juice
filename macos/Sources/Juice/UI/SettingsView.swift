import SwiftUI
import AppKit

extension JColor {
    init(color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.white
        self.init(r: Double(ns.redComponent), g: Double(ns.greenComponent), b: Double(ns.blueComponent), a: 1)
    }
}

struct SettingsView: View {
    @ObservedObject var store: JuiceStore
    var forcedTab: SettingsTab? = nil

    private var tab: SettingsTab { forcedTab ?? store.settingsTab }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                TabButton(title: "General", symbol: "slider.horizontal.3", selected: tab == .general) { store.settingsTab = .general }
                TabButton(title: "Providers", symbol: "cup.and.saucer", selected: tab == .providers) { store.settingsTab = .providers }
                TabButton(title: "About", symbol: "info.circle", selected: tab == .about) { store.settingsTab = .about }
            }
            .padding(.top, 10).padding(.bottom, 8)
            Divider()
            Group {
                switch tab {
                case .general: GeneralSettings(store: store)
                case .providers: ProvidersSettings(store: store)
                case .about: AboutSettings()
                }
            }
        }
        .frame(minWidth: 700, idealWidth: 720, minHeight: 520, idealHeight: 640)
        .background(Color(nsColor: NSColor(calibratedWhite: 0.14, alpha: 1)))
        .preferredColorScheme(.dark)
    }
}

struct TabButton: View {
    var title: String
    var symbol: String
    var selected: Bool
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 17, weight: .regular))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(selected ? JColor.grapefruit.color : Color.white.opacity(hover ? 0.9 : 0.62))
            .frame(width: 78, height: 46)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(selected ? 0.09 : (hover ? 0.05 : 0))))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - General

struct GeneralSettings: View {
    @ObservedObject var store: JuiceStore
    private static let presets = ["Juice is over", "Juice khatam", "Out of juice"]

    private var presetBinding: Binding<String> {
        Binding(
            get: { Self.presets.contains(store.config.emptyText) ? store.config.emptyText : "Custom" },
            set: { v in if v != "Custom" { store.config.emptyText = v } else if Self.presets.contains(store.config.emptyText) { store.config.emptyText = "" } }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("Refresh every", selection: $store.config.refreshMinutes) {
                    ForEach([1, 2, 5, 10, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
                    Text("Manual").tag(0)
                }
                Toggle("Show accounts", isOn: $store.config.showAccounts)
                    .help("Shows the e-mail and plan under each glass.")
                Toggle("Show missing CLIs", isOn: $store.config.showMissing)
                    .help("A dashed ghost glass for CLIs that aren't installed.")
            } header: { Text("Glasses") }

            Section {
                Picker("When a glass is empty, say", selection: presetBinding) {
                    ForEach(Self.presets, id: \.self) { Text($0).tag($0) }
                    Text("Custom…").tag("Custom")
                }
                TextField("Text on the sticker", text: $store.config.emptyText)
                    .textFieldStyle(.roundedBorder)
                StickerPreview(text: store.config.emptyText.isEmpty ? " " : store.config.emptyText)
                    .frame(height: 78)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10).fill(JColor.ink.color))
            } header: { Text("Empty glass") }

            Section {
                Toggle("Show the main window at launch", isOn: $store.config.showMainWindowAtLaunch)
                Toggle("Show in the Dock", isOn: $store.config.showInDock)
                Toggle("Show in the menu bar", isOn: $store.config.showInMenuBar)
                Toggle("Open at login", isOn: $store.config.launchAtLogin)
                Toggle("Sounds (clink, pour)", isOn: $store.config.sounds)
            } header: { Text("App") }

            Section {
                Toggle("When a glass runs empty", isOn: $store.config.notifyEmpty)
                Toggle("When a glass is full again", isOn: $store.config.notifyRefilled)
                Toggle("When a glass drops below 20%", isOn: $store.config.notifyLow)
            } header: { Text("Notifications") }

            ServerSettingsSection(store: store, link: store.server)

            Section {
                Button("Reset juice colours to the defaults") { store.resetColours() }
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings → General → Juice server.
struct ServerSettingsSection: View {
    @ObservedObject var store: JuiceStore
    @ObservedObject var link: ServerLink
    @State private var keyText = ""
    @State private var keyNote: String?

    var body: some View {
        Section {
            Toggle("Send readings to a Juice server", isOn: $store.config.serverEnabled)
            TextField("Server", text: $store.config.serverURL, prompt: Text("http://100.64.0.1:8980"))
                .textFieldStyle(.roundedBorder)
                .disabled(!store.config.serverEnabled)
            TextField("This computer's name", text: $store.config.serverComputerName, prompt: Text("This Mac"))
                .textFieldStyle(.roundedBorder)
                .disabled(!store.config.serverEnabled)
            HStack {
                SecureField("Key", text: $keyText, prompt: Text(link.hasKey ? "Saved in the Keychain" : "juk_…"))
                    .textFieldStyle(.roundedBorder)
                Button("Save") {
                    let k = keyText
                    Task {
                        let ok = await link.setKey(k)
                        keyNote = ok ? "Key saved." : "Couldn't save the key."
                        if ok { keyText = ""; await link.send() }
                    }
                }
                .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty)
                if link.hasKey {
                    Button("Remove") { Task { await link.removeKey(); keyNote = nil } }
                }
            }
            .disabled(!store.config.serverEnabled)
            if store.config.serverEnabled {
                Text(statusLine)
                    .font(.system(size: 11))
                    .foregroundStyle(link.status == nil ? Color.secondary : Color.orange)
            }
        } header: { Text("Juice server") } footer: {
            Text("Make a reporter key in the server's web app under Settings → Keys. The phone and the web app then show this Mac's glasses, and a refresh there reads this Mac too.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private var statusLine: String {
        if let s = link.status { return s }
        if let d = link.lastSent {
            let f = RelativeDateTimeFormatter(); f.unitsStyle = .full
            return "Sent " + f.localizedString(for: d, relativeTo: Date()) + (keyNote.map { " · \($0)" } ?? "")
        }
        return keyNote ?? "Not sent yet."
    }
}

/// The empty-glass sticker, drawn by the same code as on the glass.
struct StickerPreview: View {
    var text: String
    var body: some View {
        Canvas { ctx, size in
            var g = ctx
            g.translateBy(x: size.width / 2, y: size.height / 2 + GlassGeo.H * 0.43 * 0.78)
            g.scaleBy(x: 0.78, y: 0.78)
            var f = GlassFrame(id: "x", state: .empty, c1: JColor.grapefruit, c2: nil, garnish: .none, emptyText: text)
            f.time = 0
            GlassPainter.drawSticker(f, in: g)
        }
    }
}

// MARK: - Providers

struct ProvidersSettings: View {
    @ObservedObject var store: JuiceStore
    @State private var adding = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: Binding(get: { store.settingsProviderID ?? store.config.providers.first?.id },
                                        set: { store.settingsProviderID = $0 })) {
                    ForEach(store.config.providers) { p in
                        ProviderRow(store: store, p: p).tag(p.id)
                    }
                    .onMove { store.moveProviders(from: $0, to: $1) }
                }
                .listStyle(.sidebar)
                Divider()
                HStack(spacing: 2) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .help("Add a custom provider")
                    Button {
                        if let id = store.settingsProviderID { store.removeProvider(id) }
                    } label: { Image(systemName: "minus") }
                        .disabled(!(store.settingsProviderID.flatMap { store.provider($0)?.isCustom } ?? false))
                        .help("Delete this custom provider")
                    Spacer()
                    Text("drag to reorder").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(width: 236)
            Divider()
            Group {
                if let id = store.settingsProviderID ?? store.config.providers.first?.id, let p = store.provider(id) {
                    ProviderDetail(store: store, p: p).id(p.id)
                } else {
                    Text("Pick a provider").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(isPresented: $adding) { AddProviderSheet(store: store, isPresented: $adding) }
        .onAppear { if store.addingProvider { adding = true } }
    }
}

struct ProviderRow: View {
    @ObservedObject var store: JuiceStore
    var p: ProviderConfig

    var body: some View {
        let det = store.detections[p.id]
        HStack(spacing: 9) {
            Toggle("", isOn: Binding(get: { p.enabled }, set: { v in store.update(p.id) { $0.enabled = v } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            MiniGlass(p: p, level: miniLevel).frame(width: 24, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Color.white.opacity(0.95))
                Text(status(det))
                    .font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .opacity(p.enabled ? 1 : 0.5)
        .padding(.vertical, 2)
    }

    private var miniLevel: CGFloat {
        CGFloat(store.display(for: p.id)?.level ?? 0.6)
    }

    private func status(_ det: Detection?) -> String {
        guard let det else { return store.demo ? "demo" : "checking…" }
        if det.installed {
            if let path = det.path { return "installed · " + path.replacingOccurrences(of: Paths.home, with: "~") }
            return "installed"
        }
        return "not found"
    }
}

struct MiniGlass: View {
    var p: ProviderConfig
    var level: CGFloat
    var body: some View {
        Canvas { ctx, size in
            var f = GlassFrame(id: p.id, state: .ok, c1: p.color1, c2: p.color2, garnish: .none, emptyText: "")
            f.level = max(0.12, level)
            let u = min(size.width / 150, size.height / (GlassGeo.H + 70))
            f.u = u; f.x = size.width / 2; f.baseY = size.height - 1
            f.time = 0; f.animated = false
            GlassPainter.draw(f, in: ctx, mode: .mini)
        }
    }
}

struct ProviderDetail: View {
    @ObservedObject var store: JuiceStore
    var p: ProviderConfig
    @FocusState private var commandFocused: Bool
    @State private var testText: String = ""
    @State private var testing = false

    private func bind<T>(_ kp: WritableKeyPath<ProviderConfig, T>) -> Binding<T> {
        Binding(get: { store.provider(p.id)?[keyPath: kp] ?? p[keyPath: kp] }, set: { v in store.update(p.id) { $0[keyPath: kp] = v } })
    }

    private func colourBinding(top: Bool) -> Binding<Color> {
        Binding(
            get: { (top ? (store.provider(p.id)?.color2 ?? p.color1) : (store.provider(p.id)?.color1 ?? p.color1)).color },
            set: { c in store.update(p.id) { if top { $0.color2 = JColor(color: c) } else { $0.color1 = JColor(color: c) } } })
    }

    var body: some View {
        let cur = store.provider(p.id) ?? p
        Form {
            Section {
                if cur.isCustom {
                    TextField("Name", text: bind(\.name))
                }
                ColorPicker(cur.color2 == nil ? "Juice colour" : "Bottom colour", selection: colourBinding(top: false), supportsOpacity: false)
                Toggle("Two colours (layered)", isOn: Binding(
                    get: { cur.color2 != nil },
                    set: { on in store.update(p.id) { $0.color2 = on ? ($0.color1.lighter(0.35)) : nil } }))
                if cur.color2 != nil {
                    ColorPicker("Top colour", selection: colourBinding(top: true), supportsOpacity: false)
                }
                LabeledContent("Swap colour with") {
                    Menu("Choose…") {
                        ForEach(store.config.providers.filter { $0.id != p.id }) { o in
                            Button(o.name) { store.swapColours(p.id, o.id) }
                        }
                    }
                    .fixedSize()
                }
                Picker("Garnish", selection: bind(\.garnish)) {
                    ForEach(Garnish.allCases) { Text($0.title).tag($0) }
                }
                Picker("Cup shows", selection: bind(\.cupShows)) {
                    ForEach(CupShows.allCases) { Text($0.title).tag($0) }
                }
            } header: { Text("Look") }

            Section {
                HStack {
                    TextField(cur.isCustom ? "Binary name or path" : "Path to \(cur.lookupName) (optional)",
                              text: cur.isCustom ? bind(\.binaryName) : Binding(
                                get: { store.provider(p.id)?.binaryOverride ?? "" },
                                set: { v in store.update(p.id) { $0.binaryOverride = v.isEmpty ? nil : v } }))
                        .textFieldStyle(.roundedBorder)
                    Button("Choose…") { chooseBinary() }
                }
                Text(statusLine).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            } header: { Text("Program") }

            Section {
                LabeledContent("Command") {
                    TextField("", text: Binding(
                        get: { store.provider(p.id)?.usageCommand ?? "" },
                        set: { v in store.update(p.id) { $0.usageCommand = v.isEmpty ? nil : v } }), prompt: Text("e.g. my-cli usage --json"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(1...3)
                        .font(.system(size: 12, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .focused($commandFocused)
                }
                Picker("Output means", selection: bind(\.outputMeans)) {
                    ForEach(OutputMeans.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Account command") {
                    TextField("", text: Binding(
                        get: { store.provider(p.id)?.accountCommand ?? "" },
                        set: { v in store.update(p.id) { $0.accountCommand = v.isEmpty ? nil : v } }), prompt: Text("optional, prints an e-mail or name"))
                        .labelsHidden()
                        .font(.system(size: 12, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                }
                HStack {
                    Button(testing ? "Testing…" : "Test now") { runTest() }.disabled(testing)
                    if testing { ProgressView().controlSize(.small) }
                }
                if !testText.isEmpty {
                    Text(testText).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                if cur.isCustom || cur.usageCommand != nil {
                    Text("The command runs through zsh. Print a number (37, 37%, 0.37) or JSON like {\"left\": 37} or {\"windows\":[{\"title\":\"5 hours\",\"used\":63,\"resets_at\":\"2026-12-19T16:10:00Z\"}]}.")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Juice reads \(cur.name) its own way. Fill this in only if that ever breaks: your command takes over.")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } header: { Text("Usage command") }
        }
        .formStyle(.grouped)
        .onAppear { if store.focusCommandField { commandFocused = true; store.focusCommandField = false } }
        .onChange(of: store.focusCommandField) { _, v in if v { commandFocused = true; store.focusCommandField = false } }
    }

    private var statusLine: String {
        guard let det = store.detections[p.id] else { return store.demo ? "demo mode" : "checking…" }
        if det.installed { return "installed" + (det.path.map { " · " + $0 } ?? "") }
        return "not found"
    }

    private func chooseBinary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: Paths.home)
        panel.prompt = "Use this program"
        if panel.runModal() == .OK, let u = panel.url {
            store.update(p.id) { if $0.isCustom { $0.binaryName = u.path } else { $0.binaryOverride = u.path } }
        }
    }

    private func runTest() {
        testing = true; testText = ""
        let cfg = store.provider(p.id) ?? p
        Task {
            let r: ProviderReading
            if store.demo { r = Demo.readings()[cfg.id] ?? ProviderReading() }
            else {
                let det = await Detector.detect(cfg)
                r = det.installed || cfg.usageCommand != nil ? await Readers.read(cfg, binary: det.path) : Readers.errorReading("not installed")
            }
            testing = false
            testText = format(r, cfg)
        }
    }

    private func format(_ r: ProviderReading, _ cfg: ProviderConfig) -> String {
        if let e = r.error, !r.hasData { return "✗ \(e)" }
        var lines: [String] = []
        let now = Date()
        for w in r.windows {
            lines.append("• \(w.title): \(Int((100 - w.effectiveUsed(now: now)).rounded()))% left" + (w.resetsAt.map { " · resets in \(Fmt.countdown(to: $0))" } ?? ""))
        }
        if let l = r.percentLeft(cup: cfg.cupShows, now: now) { lines.append("→ the cup shows \(Int(l.rounded()))%") }
        if let e = r.error { lines.append("! \(e)") }
        lines.append("via \(r.source)")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Add provider

struct AddProviderSheet: View {
    @ObservedObject var store: JuiceStore
    @Binding var isPresented: Bool
    @State private var p = ProviderConfig.defaults(kind: .custom)
    @State private var testText = ""
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a provider").font(.system(size: 17, weight: .bold, design: .rounded))
            Form {
                TextField("Name", text: $p.name)
                TextField("Program (name or path, for the “installed” check)", text: $p.binaryName)
                ColorPicker("Juice colour", selection: Binding(get: { p.color1.color }, set: { p.color1 = JColor(color: $0) }), supportsOpacity: false)
                Toggle("Two colours (layered)", isOn: Binding(get: { p.color2 != nil }, set: { p.color2 = $0 ? p.color1.lighter(0.35) : nil }))
                if p.color2 != nil {
                    ColorPicker("Top colour", selection: Binding(get: { (p.color2 ?? p.color1).color }, set: { p.color2 = JColor(color: $0) }), supportsOpacity: false)
                }
                Picker("Garnish", selection: $p.garnish) { ForEach(Garnish.allCases) { Text($0.title).tag($0) } }
                LabeledContent("Usage command") {
                    TextField("", text: Binding(get: { p.usageCommand ?? "" }, set: { p.usageCommand = $0.isEmpty ? nil : $0 }), prompt: Text("e.g. my-cli usage --json"))
                        .labelsHidden().font(.system(size: 12, design: .monospaced)).textFieldStyle(.roundedBorder)
                }
                Picker("Output means", selection: $p.outputMeans) { ForEach(OutputMeans.allCases) { Text($0.title).tag($0) } }
                LabeledContent("Account command") {
                    TextField("", text: Binding(get: { p.accountCommand ?? "" }, set: { p.accountCommand = $0.isEmpty ? nil : $0 }), prompt: Text("optional"))
                        .labelsHidden().font(.system(size: 12, design: .monospaced)).textFieldStyle(.roundedBorder)
                }
            }
            .formStyle(.grouped)
            if !testText.isEmpty {
                Text(testText).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                Button(testing ? "Testing…" : "Test now") {
                    testing = true
                    let cfg = p
                    Task {
                        let r = await CustomReader.read(cfg)
                        testing = false
                        if let e = r.error { testText = "✗ \(e)" }
                        else { testText = r.windows.map { "• \($0.title): \(Int((100 - $0.usedPercent).rounded()))% left" }.joined(separator: "\n") }
                    }
                }.disabled(testing || (p.usageCommand ?? "").isEmpty)
                Spacer()
                Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    var np = p
                    if np.name.trimmingCharacters(in: .whitespaces).isEmpty { np.name = "My CLI" }
                    store.addProvider(np)
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(p.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

// MARK: - About

struct AboutSettings: View {
    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 10)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 112, height: 112)
            Text("Juice").font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Version \(JuiceInfo.version)").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
            Text("Every limit, by the glass.")
                .font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(JColor.grapefruit.color)
            Text("Juice reads your CLIs' own logins on this Mac and only talks to their providers' usage endpoints.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
            Spacer()
            Text("Nothing else leaves your Mac. No analytics.")
                .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.tertiary)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity)
    }
}
