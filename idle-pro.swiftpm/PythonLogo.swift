import SwiftUI

// Minimal SVG path reader (M m L l H h V v Z z), enough for the logo
enum SVGPath {
    private enum Token { case cmd(Character), num(CGFloat) }
    
    private static func tokens(_ d: String) -> [Token] {
        var out: [Token] = []
        var i = d.startIndex
        while i < d.endIndex {
            let c = d[i]
            if c.isLetter {
                out.append(.cmd(c))
                i = d.index(after: i)
            } else if c == "-" || c == "." || c.isNumber {
                var j = i
                var seenDot = false
                if d[j] == "-" { j = d.index(after: j) }
                while j < d.endIndex {
                    let ch = d[j]
                    if ch.isNumber { j = d.index(after: j) }
                    else if ch == "." && !seenDot { seenDot = true; j = d.index(after: j) }
                    else { break }
                }
                out.append(.num(CGFloat(Double(d[i..<j]) ?? 0)))
                i = j
            } else {
                i = d.index(after: i)
            }
        }
        return out
    }
    
    static func parse(_ d: String) -> Path {
        let toks = tokens(d)
        var path = Path()
        var cur = CGPoint.zero
        var start = CGPoint.zero
        var cmd: Character = "M"
        var idx = 0
        
        func next() -> CGFloat? {
            guard idx < toks.count, case .num(let v) = toks[idx] else { return nil }
            idx += 1
            return v
        }
        
        loop: while idx < toks.count {
            if case .cmd(let c) = toks[idx] {
                cmd = c
                idx += 1
                if c == "z" || c == "Z" {
                    path.closeSubpath()
                    cur = start
                    continue
                }
            }
            switch cmd {
            case "M", "m":
                guard let x = next(), let y = next() else { break loop }
                cur = cmd == "m" ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.move(to: cur)
                start = cur
                cmd = cmd == "m" ? "l" : "L"
            case "L", "l":
                guard let x = next(), let y = next() else { break loop }
                cur = cmd == "l" ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: cur)
            case "H", "h":
                guard let x = next() else { break loop }
                cur = CGPoint(x: cmd == "h" ? cur.x + x : x, y: cur.y)
                path.addLine(to: cur)
            case "V", "v":
                guard let y = next() else { break loop }
                cur = CGPoint(x: cur.x, y: cmd == "v" ? cur.y + y : y)
                path.addLine(to: cur)
            default:
                break loop
            }
        }
        return path
    }
}

// The two snakes of the Python logo, without the "eye" holes
struct PySnake: Shape {
    let first: Bool
    
    private static let a = SVGPath.parse("M14.25.18l.9.2.73.26.59.3.45.32.34.34.25.34.16.33.1.3.04.26.02.2-.01.13V8.5l-.05.63-.13.55-.21.46-.26.38-.3.31-.33.25-.35.19-.35.14-.33.1-.3.07-.26.04-.21.02H8.77l-.69.05-.59.14-.5.22-.41.27-.33.32-.27.35-.2.36-.15.37-.1.35-.07.32-.04.27-.02.21v3.06H3.17l-.21-.03-.28-.07-.32-.12-.35-.18-.36-.26-.36-.36-.35-.46-.32-.59-.28-.73-.21-.88-.14-1.05-.05-1.23.06-1.22.16-1.04.24-.87.32-.71.36-.57.4-.44.42-.33.42-.24.4-.16.36-.1.32-.05.24-.01h.16l.06.01h8.16v-.83H6.18l-.01-2.75-.02-.37.05-.34.11-.31.17-.28.25-.26.31-.23.38-.2.44-.18.51-.15.58-.12.64-.1.71-.06.77-.04.84-.02 1.27.05z")
    
    private static let b = SVGPath.parse("M21.04 6.11l.28.06.32.12.35.18.36.27.36.35.35.47.32.59.28.73.21.88.14 1.04.05 1.23-.06 1.23-.16 1.04-.24.86-.32.71-.36.57-.4.45-.42.33-.42.24-.4.16-.36.09-.32.05-.24.02-.16-.01h-8.22v.82h5.84l.01 2.76.02.36-.05.34-.11.31-.17.29-.25.25-.31.24-.38.2-.44.17-.51.15-.58.13-.64.09-.71.07-.77.04-.84.01-1.27-.04-1.07-.14-.9-.2-.73-.25-.59-.3-.45-.33-.34-.34-.25-.34-.16-.33-.1-.3-.04-.25-.02-.2.01-.13v-5.34l.05-.64.13-.54.21-.46.26-.38.3-.32.33-.24.35-.2.35-.14.33-.1.3-.06.26-.04.21-.02.13-.01h5.84l.69-.05.59-.14.5-.21.41-.28.33-.32.27-.35.2-.36.15-.36.1-.35.07-.32.04-.28.02-.21V6.07h2.09l.14.01z")
    
    func path(in rect: CGRect) -> Path {
        let base = first ? PySnake.a : PySnake.b
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2
        let oy = rect.minY + (rect.height - 24 * s) / 2
        return base.applying(CGAffineTransform(scaleX: s, y: s)).offsetBy(dx: ox, dy: oy)
    }
}

// Python logo in the colors of the app theme: top snake = accent, bottom snake = lighter accent
struct PythonLogo: View {
    var size: CGFloat = 16
    @ObservedObject private var settings = SettingsStore.shared
    
    var body: some View {
        ZStack {
            PySnake(first: true).fill(Theme.blue)
            PySnake(first: false).fill(Theme.blue.softened(0.5))
        }
        .frame(width: size, height: size)
    }
}

