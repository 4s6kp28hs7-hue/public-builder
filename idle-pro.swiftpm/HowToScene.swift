import SwiftUI

// The pictures of How to Use: a silhouette of the window where only the control to press is real, and the gray
// pointer of iPadOS that goes there and clicks. Everything is drawn, so it is sharp at every size and follows theme and accent.
// The canvas is always 800 × 464 points and is scaled to the width of the page.

private let canvasHeight: CGFloat = 464      // the window is 450 high; below, the space for the pointer

struct GuideScene {
    var back: [GuidePiece] = []          // what is behind, besides the window
    let target: GuideTarget
    var after: [GuidePiece] = []         // what appears with the click
}

enum GuidePiece {
    case code, output, palette, split, window, memory, cells, page, chat, message
    case menu(CGFloat, CGFloat, Int)     // the top left corner and the rows
    case menuUp(CGFloat, CGFloat, Int)
}

struct GuideTarget {
    enum Content {
        case icon(CI), symbol(String), text(String), both(CI, String), icons([CI]), code(String), dot
    }
    let rect: CGRect
    let content: Content
    let label: String

    private init(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ content: Content, _ label: String) {
        rect = CGRect(x: x, y: y, width: w, height: h)
        self.content = content
        self.label = label
    }

    static let newTab = GuideTarget(636, 57, 28, 26, .icon(.add), "the + next to the tabs")
    static let run = GuideTarget(682, 57, 28, 26, .icon(.play), "the Run button")
    static let runMenu = GuideTarget(712, 57, 24, 26, .icon(.chevronDown), "the arrow next to Run")
    static let preview = GuideTarget(714, 57, 28, 26, .icon(.openPreview), "Show Preview")
    static let search = GuideTarget(290, 15, 220, 26, .both(.search, "Search"), "the bar at the top")
    static let globe = GuideTarget(520, 15, 28, 26, .icon(.globe), "the globe")
    static let explorerMore = GuideTarget(198, 57, 26, 24, .icon(.ellipsis), "the … of Explorer")
    static let timeline = GuideTarget(60, 386, 106, 24, .both(.chevronRight, "Timeline"), "Timeline")
    static let breakpoint = GuideTarget(242, 155, 20, 20, .dot, "the space at the left of a line number")
    static let debugBar = GuideTarget(426, 86, 176, 32,
                                      .icons([.debugContinue, .debugStepOver, .debugStepInto, .debugStepOut, .debugStepBack]),
                                      "the bar of the debugger")
    static let cellRun = GuideTarget(254, 100, 28, 26, .icon(.play), "the Run button of a cell")
    static let chatAttach = GuideTarget(610, 386, 28, 24, .icon(.add), "the + of the chat")
    static let gear = GuideTarget(17, 388, 28, 28, .icon(.settingsGear), "the gear")
    static let account = GuideTarget(17, 356, 28, 28, .icon(.account), "the picture of the profile")
    static let remote = GuideTarget(8, 421, 32, 24, .icon(.remote), "the icon at the bottom left")

    static func activity(_ i: Int, _ icon: CI) -> GuideTarget {
        GuideTarget(17, 57 + 32 * CGFloat(i), 28, 28, .icon(icon), "the icon in the bar on the left")
    }
    static func title(_ i: Int, _ icon: CI?, symbol: String = "") -> GuideTarget {
        GuideTarget(titleX(i) - 3, 15, 26, 26, icon.map { .icon($0) } ?? .symbol(symbol), "the icon at the top right")
    }
    static func menuBar(_ i: Int, _ name: String) -> GuideTarget {
        GuideTarget(46 + 32 * CGFloat(i), 15, 44, 26, .text(name), "the menu " + name)
    }
    static func file(_ name: String) -> GuideTarget { GuideTarget(66, 138, 134, 26, .both(.python, name), "a file") }
    static func tab(_ name: String) -> GuideTarget { GuideTarget(244, 57, 106, 26, .both(.python, name), "a tab") }
    static func prompt(_ s: String) -> GuideTarget { GuideTarget(248, 328, 158, 26, .code(s), "the terminal") }
    static func panelAction(_ i: Int, _ icon: CI) -> GuideTarget {
        GuideTarget(676 + 26 * CGFloat(i), 304, 26, 24, .icon(icon), "the + of the terminal")
    }
    static func status(_ x: CGFloat, _ s: String) -> GuideTarget { GuideTarget(x, 421, 48, 24, .text(s), "the version in the status bar") }
    static func button(_ x: CGFloat, _ y: CGFloat, _ s: String) -> GuideTarget {
        GuideTarget(x, y, CGFloat(s.count) * 7.5 + 32, 30, .text(s), "the button " + s)
    }
    static func sideButton(_ s: String) -> GuideTarget { GuideTarget(62, 146, 160, 28, .text(s), "the button " + s) }

    static func titleX(_ i: Int) -> CGFloat { 636 + 25 * CGFloat(i) }
    var inSideBar: Bool { rect.minX == 62 }
}

// MARK: - The silhouette

private struct GuidePainter {
    let g: GraphicsContext
    let fg = VS.fg
    let card = VS.editor
    let line = VS.widgetBorder

    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat = 8, _ strong: Bool = false) {
        g.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: min(h / 2, 5)),
               with: .color(fg.opacity(strong ? 0.2 : 0.1)))
    }

    func box(_ r: CGRect, _ color: Color, radius: CGFloat = 10) {
        let p = Path(roundedRect: r, cornerRadius: radius)
        g.fill(p, with: .color(color))
        g.stroke(p, with: .color(line.opacity(0.7)), lineWidth: 1)
    }

    func window(chat: Bool) {
        bar(16, 18, 20, 20, true)
        for i in 0..<7 { bar(50 + 32 * CGFloat(i), 24, 22) }
        bar(290, 16, 220, 24)
        bar(526, 20, 16, 16)
        for i in 0..<6 { bar(GuideTarget.titleX(i) + 2, 20, 16, 16) }
        for i in 0..<8 { bar(23, 63 + 32 * CGFloat(i), 16, 16) }
        bar(23, 362, 16, 16); bar(23, 394, 16, 16)
        box(CGRect(x: 54, y: 52, width: 176, height: 364), VS.sideBar)
        bar(66, 65, 62, 8, true); bar(204, 65, 14)
        let w: CGFloat = chat ? 356 : 550
        box(CGRect(x: 236, y: 52, width: w, height: 242), card)
        box(CGRect(x: 236, y: 300, width: w, height: 116), card)
        bar(250, 64, 12, 12, true); bar(268, 66, 62, 8, true); bar(366, 66, 54)
        if !chat { for x in [644, 690, 716, 752] as [CGFloat] { bar(x, 64, 12, 12) } }
        bar(250, 312, 52, 8, true); bar(318, 312, 44); bar(378, 312, 44)
        if !chat { for i in 0..<4 { bar(682 + 26 * CGFloat(i), 310, 13, 12) } }
        g.fill(Path(CGRect(x: 0, y: 422, width: 800, height: 28)), with: .color(VS.statusBar.opacity(0.22)))
        bar(18, 430, 12, 11, true); bar(48, 432, 44); bar(640, 432, 36); bar(694, 432, 40); bar(752, 432, 20)
    }

    func files(from first: Int) {
        let rows: [(CGFloat, CGFloat)] = [(0, 70), (14, 84), (14, 96), (14, 60), (0, 58), (14, 104), (14, 76), (0, 66), (14, 88)]
        for i in first..<rows.count {
            let y = 92 + 27 * CGFloat(i)
            bar(66 + rows[i].0, y, 11, 11, true)
            bar(84 + rows[i].0, y + 2, rows[i].1)
        }
        bar(66, 394, 58, 8, true)
    }

    func piece(_ p: GuidePiece, chat: Bool) {
        switch p {
        case .code: code(280, chat ? 0.62 : 1)
        case .output:
            for (i, w) in ([150, 220, 96] as [CGFloat]).enumerated() { bar(252, 369 + 14 * CGFloat(i), w, 8, true) }
        case .split:
            box(CGRect(x: 511, y: 86, width: 274, height: 207), card, radius: 4)
            code(546, 0.62)
        case .chat: chatBar()
        case .message:
            box(CGRect(x: 62, y: 84, width: 160, height: 52), VS.input, radius: 5)
            bar(72, 95, 104); bar(72, 111, 66)
        case .cells: cells()
        case .page: page()
        case .window: floating()
        case .memory: memory()
        case .palette:
            menu(CGRect(x: 270, y: 46, width: 280, height: 176), rows: 6)
        case .menu(let x, let y, let n):
            menu(CGRect(x: min(x, 610), y: y, width: 176, height: CGFloat(n) * 25 + 12), rows: n)
        case .menuUp(let x, let y, let n):
            menu(CGRect(x: min(x, 610), y: y, width: 176, height: CGFloat(n) * 25 + 12), rows: n)
        }
    }

    private func code(_ x: CGFloat, _ k: CGFloat) {
        let rows: [(CGFloat, CGFloat, CGFloat)] = [(0, 42, 90), (0, 66, 124), (24, 52, 104), (24, 80, 150), (48, 42, 86), (24, 34, 60), (0, 58, 110), (0, 40, 74)]
        for (i, r) in rows.enumerated() {
            let y = 98 + 21 * CGFloat(i)
            bar(x - 16, y, 8)
            bar(x + 8 + r.0 * k, y, r.1 * k, 8, true)
            bar(x + 16 + (r.0 + r.1) * k, y, r.2 * k)
        }
    }

    private func cells() {
        for (i, h) in ([62, 74] as [CGFloat]).enumerated() {
            let y = 96 + CGFloat(i) * 96
            box(CGRect(x: 288, y: y, width: 478, height: h - 22), VS.input, radius: 5)
            bar(262, y + 5, 12, 12)
            bar(302, y + 11, 60, 8, true); bar(370, y + 11, 130)
            bar(302, y + 26, 110)
        }
        bar(302, 145, 90); bar(302, 159, 140)
        for (i, h) in ([16, 30, 22, 38, 26] as [CGFloat]).enumerated() { bar(304 + 26 * CGFloat(i), 288 - h, 16, h, true) }
    }

    private func page() {
        bar(250, 92, 520, 20)
        bar(250, 124, 220, 16, true)
        bar(250, 152, 330); bar(250, 168, 290); bar(250, 184, 312)
        bar(250, 206, 166, 76); bar(427, 206, 166, 76); bar(604, 206, 166, 76)
    }

    private func chatBar() {
        box(CGRect(x: 598, y: 52, width: 188, height: 364), VS.sideBar)
        bar(612, 65, 80, 8, true)
        bar(640, 92, 132, 30, true)
        for (i, w) in ([150, 136, 144, 92] as [CGFloat]).enumerated() { bar(612, 138 + 16 * CGFloat(i), w) }
        box(CGRect(x: 606, y: 352, width: 172, height: 58), VS.input, radius: 6)
        bar(616, 362, 92); bar(617, 391, 14, 14); bar(756, 391, 14, 14)
    }

    private func menu(_ r: CGRect, rows n: Int) {
        g.fill(Path(roundedRect: r.offsetBy(dx: 0, dy: 5).insetBy(dx: -3, dy: -2), cornerRadius: 12), with: .color(.black.opacity(0.28)))
        box(r, VS.widget, radius: 8)
        let widths: [CGFloat] = [92, 110, 74, 100, 84, 118, 66]
        g.fill(Path(roundedRect: CGRect(x: r.minX + 5, y: r.minY + 6, width: r.width - 10, height: 25), cornerRadius: 5),
               with: .color(VS.accent.opacity(0.4)))
        for i in 0..<n { bar(r.minX + 16, r.minY + 15 + 25 * CGFloat(i), widths[i % widths.count] * r.width / 176, 8, i == 0) }
    }

    // the window of Visualize: the code, the variables and the arrows to the objects
    private func memory() {
        g.fill(Path(CGRect(x: 0, y: 0, width: 800, height: canvasHeight)), with: .color(.black.opacity(0.4)))
        box(CGRect(x: 110, y: 54, width: 580, height: 336), VS.editor)
        bar(128, 70, 120, 10, true)
        let lines: [(CGFloat, CGFloat)] = [(0, 120), (0, 150), (20, 104), (20, 134), (0, 90), (0, 128)]
        for (i, l) in lines.enumerated() {
            let y = 108 + 24 * CGFloat(i)
            bar(132, y, 8)
            bar(152 + l.0, y, l.1, 8, i == 3)
        }
        box(CGRect(x: 350, y: 98, width: 130, height: 150), VS.sideBar, radius: 6)
        for i in 0..<4 {
            let y = 116 + 32 * CGFloat(i)
            bar(362, y, 40); bar(424, y - 5, 44, 18, true)
        }
        for i in 0..<2 {
            let y = 104 + 76 * CGFloat(i)
            for c in 0..<3 { box(CGRect(x: 548 + 38 * CGFloat(c), y: y, width: 38, height: 34), VS.input, radius: 2); bar(559 + 38 * CGFloat(c), y + 13, 16) }
            arrow(from: CGPoint(x: 460, y: 120 + 64 * CGFloat(i)), to: CGPoint(x: 542, y: y + 17))
        }
    }

    private func arrow(from a: CGPoint, to b: CGPoint) {
        var p = Path()
        p.move(to: a)
        p.addCurve(to: b, control1: CGPoint(x: a.x + 45, y: a.y), control2: CGPoint(x: b.x - 45, y: b.y))
        p.move(to: CGPoint(x: b.x - 8, y: b.y - 5))
        p.addLine(to: b)
        p.addLine(to: CGPoint(x: b.x - 8, y: b.y + 5))
        g.stroke(p, with: .color(VS.accent.opacity(0.8)), lineWidth: 2)
    }

    private func floating() {
        g.fill(Path(CGRect(x: 0, y: 0, width: 800, height: canvasHeight)), with: .color(.black.opacity(0.4)))
        box(CGRect(x: 150, y: 54, width: 500, height: 336), VS.editor)
        box(CGRect(x: 150, y: 54, width: 130, height: 336), VS.sideBar)
        bar(166, 70, 98, 16)
        for i in 0..<7 { bar(166, 104 + 26 * CGFloat(i), 12, 12, i == 1); bar(186, 106 + 26 * CGFloat(i), [62, 48, 70, 54, 66, 42, 58][i], 8, i == 1) }
        bar(300, 74, 120, 14, true)
        for i in 0..<4 {
            box(CGRect(x: 300, y: 104 + 58 * CGFloat(i), width: 332, height: 48), VS.sideBar, radius: 7)
            bar(314, 118 + 58 * CGFloat(i), 96, 8, true); bar(314, 133 + 58 * CGFloat(i), 170)
            bar(590, 120 + 58 * CGFloat(i), 28, 15)
        }
    }
}

// MARK: - The picture

struct GuideSceneView: View {
    let scene: GuideScene
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var arrived = false
    @State private var pressed = false
    @State private var opened = false

    // the red dot is seen better on the color of the editor
    private var dot: Bool { if case .dot = scene.target.content { return true } else { return false } }

    private var hasChat: Bool {
        scene.back.contains { if case .chat = $0 { return true } else { return false } }
    }

    // the tip of the pointer: on the control, or away from it before the movement
    private var tip: CGPoint {
        let r = scene.target.rect
        let end = CGPoint(x: r.midX + min(6, r.width * 0.2), y: min(r.midY + 4, canvasHeight - 34))
        if arrived { return end }
        return CGPoint(x: end.x + (end.x > 400 ? -170 : 190), y: end.y + (end.y > 225 ? -120 : 130))
    }

    var body: some View {
        Color.clear
            .aspectRatio(800 / canvasHeight, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    drawing
                        .frame(width: 800, height: canvasHeight, alignment: .topLeading)
                        .scaleEffect(geo.size.width / 800, anchor: .topLeading)
                }
            }
            .background(VS.titleBar)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(VS.border, lineWidth: 1))
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .task(id: still) { await play() }
    }

    private var drawing: some View {
        ZStack(alignment: .topLeading) {
            silhouette
            control
            Canvas { g, _ in
                let p = GuidePainter(g: g)
                for x in scene.after { p.piece(x, chat: hasChat) }
            }
            .frame(width: 800, height: canvasHeight)
            .opacity(opened ? 1 : 0)
            pointer
        }
    }

    private var silhouette: some View {
        Canvas { g, _ in
            let p = GuidePainter(g: g)
            p.window(chat: hasChat)
            p.files(from: scene.target.inSideBar ? 4 : 0)
            for x in scene.back { p.piece(x, chat: hasChat) }
        }
        .frame(width: 800, height: canvasHeight)
    }

    private var control: some View {
        let r = scene.target.rect
        let shape = RoundedRectangle(cornerRadius: min(8, r.height / 3), style: .continuous)
        return content
            .frame(width: r.width, height: r.height)
            .background(dot ? VS.editor : VS.accent, in: shape)
            .background { shape.inset(by: -5).fill(VS.accent.opacity(0.28)) }
            .shadow(color: VS.accent.opacity(0.45), radius: 12)
            .scaleEffect(pressed ? 0.88 : 1)
            .offset(x: r.minX, y: r.minY)
    }

    @ViewBuilder private var content: some View {
        switch scene.target.content {
        case .icon(let i): Codicon(i, size: 16, color: .white)
        case .symbol(let s): Image(systemName: s).font(.system(size: 13)).foregroundStyle(Color.white)
        case .text(let s): word(s)
        case .both(let i, let s): HStack(spacing: 6) { Codicon(i, size: 14, color: .white); word(s) }
        case .icons(let l): HStack(spacing: 15) { ForEach(l, id: \.self) { Codicon($0, size: 17, color: .white) } }
        case .code(let s): Text(s).font(.system(size: 13, design: .monospaced)).foregroundStyle(Color.white).fixedSize()
        case .dot: Circle().fill(VS.breakpoint).frame(width: 11, height: 11)
        }
    }

    private func word(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white).lineLimit(1).fixedSize()
    }

    private var pointer: some View {
        GuidePointer().fill(Color(hex: 0x777777))
            .frame(width: 24, height: 31.4)
            .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
            .scaleEffect(pressed ? 0.88 : 1, anchor: .topLeading)
            .offset(x: tip.x, y: tip.y)
    }

    // The pointer arrives and clicks, three times; then it rests on the control. With Reduce Motion it's already there
    private func play() async {
        if still {
            arrived = true
            opened = true
            return
        }
        for _ in 0..<3 {
            withAnimation(.easeOut(duration: 0.35)) { arrived = false; opened = false }
            guard await rest(0.9) else { return }
            withAnimation(.easeInOut(duration: 0.85)) { arrived = true }
            guard await rest(1.0) else { return }
            withAnimation(.easeOut(duration: 0.12)) { pressed = true }
            guard await rest(0.16) else { return }
            withAnimation(.easeOut(duration: 0.25)) { pressed = false; opened = true }
            guard await rest(3.6) else { return }
        }
    }

    private func rest(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}

// The arrow of iPadOS: gray, with round corners (459 × 601 in the original)
private struct GuidePointer: Shape {
    func path(in r: CGRect) -> Path {
        let k = r.width / 459
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * k, y: r.minY + y * k) }
        // the corners before they are rounded
        let top = at(0, -80), right = at(532, 469), inner = at(224, 469), bottom = at(0, 669)
        var p = Path()
        p.move(to: at(0, 300))
        p.addArc(tangent1End: top, tangent2End: right, radius: 54 * k)
        p.addArc(tangent1End: right, tangent2End: inner, radius: 55 * k)
        p.addArc(tangent1End: inner, tangent2End: bottom, radius: 55 * k)
        p.addArc(tangent1End: bottom, tangent2End: top, radius: 54 * k)
        p.closeSubpath()
        return p
    }
}
