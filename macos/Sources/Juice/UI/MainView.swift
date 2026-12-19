import SwiftUI
import AppKit

/// The main window: the shelf, with a detail card that slides up under it when a glass is selected.
struct MainView: View {
    @ObservedObject var store: JuiceStore
    @StateObject private var physics = ShelfPhysics()
    var externalPhysics: ShelfPhysics? = nil
    var fixedTime: Double? = nil
    @FocusState private var focused: Bool
    @Environment(\.openSettings) private var openSettings

    private var phys: ShelfPhysics { externalPhysics ?? physics }

    var body: some View {
        let _ = Trace.hit("mainBody")
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                ShelfView(store: store, physics: phys, compact: false, fixedTime: fixedTime)
                topBar
            }
            if let id = store.selectedID, let d = store.display(for: id), d.state != .missing {
                DetailCard(d: d, store: store, showAccounts: store.config.showAccounts, emptyText: store.config.emptyText)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(JColor.ink.color)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true; SettingsOpener.handler = { openSettings() } }
        .onKeyPress(.leftArrow) { store.moveSelection(-1); return .handled }
        .onKeyPress(.rightArrow) { store.moveSelection(1); return .handled }
        .onKeyPress(.space) {
            if let id = store.selectedID { phys.slosh(id) }
            return .handled
        }
        .onKeyPress(.escape) {
            if store.selectedID != nil { store.select(nil); return .handled }
            return .ignored
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            Text(store.statusLine())
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(JColor.dim.color.opacity(0.8))
            BarButton(symbol: "arrow.clockwise", help: "Refresh all (⌘R)") { store.refreshNow() }
                .rotationEffect(.degrees(store.refreshing.isEmpty ? 0 : 360))
                .animation(store.refreshing.isEmpty ? .default : .linear(duration: 1).repeatForever(autoreverses: false), value: store.refreshing.isEmpty)
            BarButton(symbol: "gearshape", help: "Settings (⌘,)") { openSettings() }
        }
        .padding(.top, 9).padding(.trailing, 14).padding(.leading, 84)
    }
}

struct BarButton: View {
    var symbol: String
    var help: String
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(JColor.cream.color.opacity(hover ? 1 : 0.7))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(hover ? 0.12 : 0.06)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

// MARK: - detail card

struct DetailCard: View {
    static let height: CGFloat = 158
    var d: GlassDisplay
    @ObservedObject var store: JuiceStore
    var showAccounts: Bool
    var emptyText: String

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            // glyph + name
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    GarnishGlyph(garnish: d.garnish)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).font(.system(size: 21, weight: .bold, design: .rounded)).foregroundStyle(JColor.cream.color)
                        if d.state == .empty {
                            Text(emptyText).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(JColor.amber.color)
                        } else if let p = d.percentLeft {
                            Text("\(Int(p.rounded()))% left\(d.cupWindowTitle.map { " · \($0)" } ?? "")")
                                .font(.system(size: 12, design: .monospaced)).foregroundStyle(JColor.dim.color)
                        }
                    }
                }
                if showAccounts, d.account != nil || d.plan != nil {
                    HStack(spacing: 6) {
                        if let a = d.account { Pill(text: a) }
                        if let p = d.plan { Pill(text: p, tint: d.c1) }
                    }
                }
            }
            .frame(width: 230, alignment: .leading)

            // windows
            VStack(alignment: .leading, spacing: 9) {
                if d.windows.isEmpty {
                    Text(d.errorText ?? "No readings yet.")
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(JColor.dim.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if store.readings[d.id]?.needsCommand == true {
                        Button("Add a usage command…") { store.openProviderSettings(d.id, focusCommand: true) }
                            .buttonStyle(.borderedProminent).tint(JColor.grapefruit.color).controlSize(.small)
                    }
                } else {
                    ForEach(d.windows.prefix(4)) { w in WindowRow(w: w, c1: d.c1, c2: d.c2) }
                }
                Spacer(minLength: 0)
                footer
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            Button { store.select(nil) } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(JColor.dim.color)
                    .frame(width: 24, height: 24).background(Circle().fill(Color.white.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .help("Close (Esc)")
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
        .frame(height: DetailCard.height)
        .background(
            ZStack(alignment: .top) {
                JColor(hex: "#1B1316").color
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            }
        )
    }

    @ViewBuilder private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let s = d.sourceLine {
                Text(s).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(JColor.dim.color)
            }
            if !d.windows.isEmpty, let e = d.errorText {
                Text(e).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(JColor.amber.color.opacity(0.9))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct WindowRow: View {
    var w: WindowDisplay
    var c1: JColor
    var c2: JColor?

    var body: some View {
        HStack(spacing: 12) {
            Text(w.title)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(JColor.cream.color)
                .frame(width: 104, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [c1.color, (c2 ?? c1.lighter(0.18)).color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(4, g.size.width * CGFloat(w.percentLeft / 100)))
                }
            }
            .frame(height: 7)
            Text("\(Int(w.percentLeft.rounded()))%")
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(w.percentLeft < 20 ? JColor.amber.color : JColor.cream.color)
                .frame(width: 44, alignment: .trailing)
            Group {
                if let r = w.resetsAt {
                    Text("resets in \(Fmt.countdown(to: r)) (\(Fmt.resetClock(r)))")
                } else { Text("") }
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(JColor.dim.color)
            .frame(width: 210, alignment: .leading)
            .lineLimit(1)
        }
    }
}

struct Pill: View {
    var text: String
    var tint: JColor? = nil
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(JColor.cream.color.opacity(0.88))
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(Capsule().fill((tint?.opacity(0.28).color) ?? Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7))
            .lineLimit(1)
    }
}

/// A garnish on its own, used as a small logo-free glyph.
struct GarnishGlyph: View {
    var garnish: Garnish
    var body: some View {
        Canvas { ctx, size in
            var g = ctx
            g.translateBy(x: size.width / 2, y: size.height * 0.88)
            let s = min(size.width, size.height) / 54
            g.scaleBy(x: s, y: s)
            GarnishArt.draw(garnish, in: g)
        }
    }
}
