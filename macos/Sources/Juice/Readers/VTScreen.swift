import Foundation

/// A tiny terminal emulator: feeds on the bytes a TUI prints and keeps the text that is on screen,
/// so "what the user would see" can be parsed even when the program redraws in place.
final class VTScreen {
    let rows: Int
    let cols: Int
    private(set) var grid: [[Character]]
    private var cx = 0, cy = 0
    private var savedX = 0, savedY = 0
    private var state: State = .ground
    private var params = ""
    private var pendingUTF8: [UInt8] = []

    private enum State { case ground, esc, csi, osc, escIgnoreNext }

    init(rows: Int = 40, cols: Int = 120) {
        self.rows = rows; self.cols = cols
        grid = Array(repeating: Array(repeating: " ", count: cols), count: rows)
    }

    var lines: [String] {
        grid.map { String($0).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
    }

    var text: String { lines.joined(separator: "\n") }

    func feed(_ data: Data) {
        for b in data { feedByte(b) }
    }

    private func feedByte(_ b: UInt8) {
        switch state {
        case .ground:
            if b == 0x1B { state = .esc; return }
            if b < 0x20 || b == 0x7F { control(b); return }
            if b < 0x80 { put(Character(UnicodeScalar(b))); return }
            // UTF-8 multi-byte
            pendingUTF8.append(b)
            let first = pendingUTF8[0]
            let need = first >= 0xF0 ? 4 : first >= 0xE0 ? 3 : 2
            if pendingUTF8.count >= need {
                if let s = String(bytes: pendingUTF8, encoding: .utf8), let ch = s.first { put(ch) }
                pendingUTF8.removeAll()
            }
        case .esc:
            switch b {
            case UInt8(ascii: "["): state = .csi; params = ""
            case UInt8(ascii: "]"): state = .osc
            case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "#"): state = .escIgnoreNext
            case UInt8(ascii: "7"): savedX = cx; savedY = cy; state = .ground
            case UInt8(ascii: "8"): cx = savedX; cy = savedY; state = .ground
            case UInt8(ascii: "M"): cy = max(0, cy - 1); state = .ground
            default: state = .ground
            }
        case .escIgnoreNext:
            state = .ground
        case .osc:
            if b == 0x07 { state = .ground }
            else if b == 0x1B { state = .escIgnoreNext } // ESC \ terminator
        case .csi:
            if b >= 0x40 && b <= 0x7E {
                csi(final: Character(UnicodeScalar(b)), params: params)
                state = .ground
            } else {
                params.append(Character(UnicodeScalar(b)))
            }
        }
    }

    private func control(_ b: UInt8) {
        switch b {
        case 0x0A, 0x0B, 0x0C: lineFeed()
        case 0x0D: cx = 0
        case 0x08: cx = max(0, cx - 1)
        case 0x09: cx = min(cols - 1, (cx / 8 + 1) * 8)
        default: break
        }
    }

    private func lineFeed() {
        if cy < rows - 1 { cy += 1 } else {
            grid.removeFirst()
            grid.append(Array(repeating: " ", count: cols))
        }
    }

    private func put(_ ch: Character) {
        if cx >= cols { cx = 0; lineFeed() }
        grid[cy][cx] = ch
        cx += 1
    }

    private func nums(_ p: String, default d: Int) -> [Int] {
        let cleaned = p.filter { $0.isNumber || $0 == ";" }
        let parts = cleaned.split(separator: ";", omittingEmptySubsequences: false)
        if parts.isEmpty { return [d] }
        return parts.map { Int($0) ?? d }
    }

    private func csi(final f: Character, params p: String) {
        if p.hasPrefix("?") || p.hasPrefix(">") || p.hasPrefix("=") || p.hasPrefix("<") { return }  // modes, key protocols
        let n = nums(p, default: 1)
        let n1 = max(1, n.first ?? 1)
        switch f {
        case "A": cy = max(0, cy - n1)
        case "B": cy = min(rows - 1, cy + n1)
        case "C": cx = min(cols - 1, cx + n1)
        case "D": cx = max(0, cx - n1)
        case "E": cy = min(rows - 1, cy + n1); cx = 0
        case "F": cy = max(0, cy - n1); cx = 0
        case "G": cx = max(0, min(cols - 1, n1 - 1))
        case "d": cy = max(0, min(rows - 1, n1 - 1))
        case "H", "f":
            let r = nums(p, default: 1)
            cy = max(0, min(rows - 1, (r.count > 0 ? max(1, r[0]) : 1) - 1))
            cx = max(0, min(cols - 1, (r.count > 1 ? max(1, r[1]) : 1) - 1))
        case "J":
            let m = nums(p, default: 0).first ?? 0
            if m == 0 {
                for x in cx..<cols { grid[cy][x] = " " }
                if cy + 1 < rows { for y in (cy + 1)..<rows { grid[y] = Array(repeating: " ", count: cols) } }
            } else if m == 1 {
                for x in 0...min(cx, cols - 1) { grid[cy][x] = " " }
                if cy > 0 { for y in 0..<cy { grid[y] = Array(repeating: " ", count: cols) } }
            } else {
                for y in 0..<rows { grid[y] = Array(repeating: " ", count: cols) }
            }
        case "K":
            let m = nums(p, default: 0).first ?? 0
            if m == 0 { for x in cx..<cols { grid[cy][x] = " " } }
            else if m == 1 { for x in 0...min(cx, cols - 1) { grid[cy][x] = " " } }
            else { grid[cy] = Array(repeating: " ", count: cols) }
        case "X":
            for x in cx..<min(cols, cx + n1) { grid[cy][x] = " " }
        case "P":
            let k = min(n1, cols - cx)
            grid[cy].removeSubrange(cx..<(cx + k)); grid[cy].append(contentsOf: Array(repeating: " ", count: k))
        case "@":
            let k = min(n1, cols - cx)
            grid[cy].insert(contentsOf: Array(repeating: " ", count: k), at: cx)
            grid[cy].removeLast(k)
        case "L":
            for _ in 0..<n1 where cy < rows { grid.insert(Array(repeating: " ", count: cols), at: cy); grid.removeLast() }
        case "M":
            for _ in 0..<n1 where cy < rows { grid.remove(at: cy); grid.append(Array(repeating: " ", count: cols)) }
        case "S":
            for _ in 0..<n1 { grid.removeFirst(); grid.append(Array(repeating: " ", count: cols)) }
        case "T":
            for _ in 0..<n1 { grid.removeLast(); grid.insert(Array(repeating: " ", count: cols), at: 0) }
        case "s": savedX = cx; savedY = cy
        case "u": cx = savedX; cy = savedY
        default: break  // m (colours), r, h/l, n, etc.
        }
    }
}
