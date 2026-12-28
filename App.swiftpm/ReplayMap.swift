import SwiftUI

// MARK: - Auto in pista
// Due strati: la pista si ridisegna solo se cambiano misura o bandiere, le auto a 60 fotogrammi al secondo (30 con
// il risparmio energetico) e solo mentre il replay va. I dati arrivano a circa 4 posizioni al secondo.

struct RaceMapPane: View {
    @ObservedObject var window: WindowState
    @ObservedObject var replay: ReplayModel

    var body: some View {
        ReplayGate(window: window, replay: replay, id: "racemap",
                   text: "Every car moving around the circuit, with yellow flags by sector.") {
            VStack(spacing: 0) {
                if window.hasLapPanes {
                    ReplayInfoLine(state: replay.state, total: replay.totalLaps, part: replay.partName)
                    HLine()
                }
                RaceMap(vm: window.vm, replay: replay)
            }
        }
        // Le posizioni pesano: si scaricano solo finché questo pannello si vede
        .onAppear { replay.mapAppeared() }
        .onDisappear { replay.mapDisappeared() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("racemap")
    }
}

private struct RaceMap: View {
    @ObservedObject var vm: ViewModel
    @ObservedObject var replay: ReplayModel

    var body: some View {
        if let o = replay.outline {
            GeometryReader { g in map(o, ReplayMapLayout(points: o.points, size: g.size)) }
        } else {
            note(replay.outlinePending ? "Working out the circuit outline…" : "Positions not available for this session.")
        }
    }

    private func map(_ o: ReplayOutline, _ layout: ReplayMapLayout) -> some View {
        ZStack(alignment: .bottomLeading) {
            TrackLine(outline: o, layout: layout, status: replay.state.status, yellow: replay.state.yellowSectors).equatable()
            CarsLayer(vm: vm, replay: replay, layout: layout, marks: marks)
            if let t = message { Text(t).font(Theme.small).foregroundStyle(.secondary).padding(6).allowsHitTesting(false) }
        }
    }

    private var message: String? {
        if replay.waitingPositions { return replay.positionsError.map { "Positions: \($0)" } ?? "Loading positions…" }
        return nil
    }

    private var marks: [CarMark] {
        replay.state.drivers.map { d in
            CarMark(driver: d.driver, label: replay.label(d.driver), color: replay.tint(d.driver, vm),
                    selected: vm.selected.contains { $0.driver_number == d.driver }, faded: d.inPit || d.stopped)
        }
    }

    private func note(_ t: String) -> some View {
        Text(t).font(Theme.body).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Le coordinate sullo schermo, con lo stesso verso di `MapLayout` (`TrackTurn`).
struct ReplayMapLayout: Equatable {
    private var turnSin = 0.0
    private var turnCos = 1.0
    private var box = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero

    init(points: [CarPoint], size: CGSize) {
        let pad: CGFloat = min(size.width, size.height) < 260 ? 18 : 26
        let room = CGSize(width: max(size.width - 2 * pad, 1), height: max(size.height - 2 * pad, 1))
        let turn: Double = TrackTurn.angle(points.map { $0.x }, points.map { $0.y })
        box = Self.box(points, turn)
        scale = Self.scale(box, room)
        origin = CGPoint(x: (size.width - box.width * scale) / 2, y: (size.height - box.height * scale) / 2)
        turnSin = sin(turn)
        turnCos = cos(turn)
    }

    func place(_ p: CarPoint) -> CGPoint {
        let u = CGFloat(p.x * turnCos - p.y * turnSin)
        let v = CGFloat(p.x * turnSin + p.y * turnCos)
        return CGPoint(x: origin.x + (u - box.minX) * scale, y: origin.y + (box.maxY - v) * scale)
    }

    private static func box(_ points: [CarPoint], _ turn: Double) -> CGRect {
        let (sn, cs) = (sin(turn), cos(turn))
        var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
        for p in points {
            let u = p.x * cs - p.y * sn, v = p.x * sn + p.y * cs
            x0 = min(x0, u); x1 = max(x1, u)
            y0 = min(y0, v); y1 = max(y1, v)
        }
        guard x0.isFinite, y0.isFinite else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(x: x0, y: y0, width: max(x1 - x0, 1), height: max(y1 - y0, 1))
    }

    private static func scale(_ b: CGRect, _ room: CGSize) -> CGFloat { min(room.width / b.width, room.height / b.height) }
}

private struct TrackLine: View, Equatable {
    let outline: ReplayOutline
    let layout: ReplayMapLayout
    let status: TrackStatus
    let yellow: Set<Int>

    var body: some View {
        Canvas { ctx, _ in draw(ctx) }.accessibilityHidden(true)
    }

    private func draw(_ ctx: GraphicsContext) {
        let pts = outline.points.map { layout.place($0) }
        guard pts.count > 2 else { return }
        var line = Path()
        line.addLines(pts)
        line.closeSubpath()
        stroke(ctx, line, .white.opacity(0.12), 9)
        stroke(ctx, line, base, 3)
        for n in yellow {
            guard let part = outline.sectors[n], part.count > 1 else { continue }
            var p = Path()
            p.addLines(part.map { layout.place($0) })
            stroke(ctx, p, ReplayTint.yellow, 5)
        }
        finish(ctx, pts)
        for c in outline.corners {
            ctx.draw(Text(c.label).font(.system(size: 9)).foregroundStyle(Color(white: 0.5)), at: outside(layout.place(c.at), pts))
        }
    }

    /// Tutta la pista cambia colore solo quando la condizione vale ovunque.
    private var base: Color {
        switch status {
        case .safetyCar, .virtualSafetyCar, .red: return ReplayTint.status(status).opacity(0.8)
        case .yellow where yellow.isDisjoint(with: outline.sectors.keys): return ReplayTint.yellow.opacity(0.8)
        default: return Color(white: 0.42)
        }
    }

    private func stroke(_ ctx: GraphicsContext, _ p: Path, _ c: Color, _ w: CGFloat) {
        ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
    }

    private func finish(_ ctx: GraphicsContext, _ pts: [CGPoint]) {
        let (a, b) = (pts[0], pts[1])
        let len = max(hypot(b.x - a.x, b.y - a.y), 0.001)
        let n = CGPoint(x: -(b.y - a.y) / len * 7, y: (b.x - a.x) / len * 7)
        var p = Path()
        p.move(to: CGPoint(x: a.x - n.x, y: a.y - n.y))
        p.addLine(to: CGPoint(x: a.x + n.x, y: a.y + n.y))
        ctx.stroke(p, with: .color(.white), lineWidth: 2)
    }

    /// Il numero della curva sta fuori dalla pista, dalla parte opposta al centro.
    private func outside(_ p: CGPoint, _ pts: [CGPoint]) -> CGPoint {
        let near = pts.indices.min { hypot(pts[$0].x - p.x, pts[$0].y - p.y) < hypot(pts[$1].x - p.x, pts[$1].y - p.y) } ?? 0
        let n = pts.count
        let a = pts[(near + n - 3) % n], b = pts[(near + 3) % n]
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        var d = CGPoint(x: pts[near].x - mid.x, y: pts[near].y - mid.y)
        if hypot(d.x, d.y) < 0.5 { d = CGPoint(x: -(b.y - a.y), y: b.x - a.x) }
        let len = max(hypot(d.x, d.y), 0.001)
        return CGPoint(x: pts[near].x + d.x / len * 19, y: pts[near].y + d.y / len * 19)
    }
}

struct CarMark: Equatable {
    let driver: Int
    let label: String
    let color: Color
    let selected: Bool
    let faded: Bool
}

private struct CarsLayer: View {
    let vm: ViewModel
    @ObservedObject var replay: ReplayModel         // uno spezzone nuovo o un salto ridisegnano anche in pausa
    let layout: ReplayMapLayout
    let marks: [CarMark]
    @State private var hover: Int?

    private struct Placed {
        let mark: CarMark
        let at: CGPoint
    }

    var body: some View {
        let clock = replay.clock
        TimelineView(.animation(minimumInterval: Motion.frame, paused: !clock.playing)) { tl in
            let cars = placed(at: clock.now(tl.date.timeIntervalSince1970))
            Canvas { ctx, _ in draw(ctx, cars) }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            var new: Int?
            if case .active(let p) = phase { new = nearest(p) }
            if new != hover { hover = new }
        }
        .gesture(SpatialTapGesture().onEnded { g in
            if let d = nearest(g.location) { replay.pick(d, vm) }
        })
        .accessibilityLabel("Cars on track")
        .accessibilityIdentifier("racemap.cars")
    }

    /// I selezionati per ultimi: stanno sopra agli altri.
    private func placed(at t: Double) -> [Placed] {
        let positions = replay.positions
        let all = marks.compactMap { m in positions.point(m.driver, at: t).map { Placed(mark: m, at: layout.place($0)) } }
        return all.filter { !front($0.mark) } + all.filter { front($0.mark) }
    }

    private func front(_ m: CarMark) -> Bool { m.selected || m.driver == hover }

    private func nearest(_ p: CGPoint) -> Int? {
        let near = placed(at: replay.now).map { (d: hypot($0.at.x - p.x, $0.at.y - p.y), driver: $0.mark.driver) }
        guard let best = near.min(by: { $0.d < $1.d }), best.d < 20 else { return nil }
        return best.driver
    }

    private func draw(_ ctx: GraphicsContext, _ cars: [Placed]) {
        for c in cars { dot(ctx, c) }
        // Le sigle che si coprirebbero non si scrivono: prima i selezionati
        var used: [CGPoint] = []
        for c in cars.reversed() {
            var at = CGPoint(x: c.at.x, y: c.at.y - 11)
            let first = front(c.mark)
            func taken(_ p: CGPoint) -> Bool { used.contains { abs($0.x - p.x) < 24 && abs($0.y - p.y) < 10 } }
            // Due auto scelte vicine: la seconda sigla va sotto. Ai box solo le scelte hanno la sigla: le altre sono un mucchio
            if first, taken(at) { at.y = c.at.y + 12 }
            guard first || !(c.mark.faded || taken(at)) else { continue }
            used.append(at)
            let t = Text(c.mark.label).font(.system(size: first ? 11 : 9, weight: first ? .bold : .medium))
            ctx.draw(t.foregroundStyle(c.mark.color.opacity(c.mark.faded ? 0.5 : 1)), at: at)
        }
    }

    private func dot(_ ctx: GraphicsContext, _ c: Placed) {
        let r: CGFloat = front(c.mark) ? 5.5 : c.mark.faded ? 2.5 : 4
        let circle = Path(ellipseIn: CGRect(x: c.at.x - r, y: c.at.y - r, width: 2 * r, height: 2 * r))
        ctx.fill(circle, with: .color(c.mark.color.opacity(c.mark.faded ? 0.45 : 1)))
        ctx.stroke(circle, with: .color(front(c.mark) ? .white : .black), lineWidth: front(c.mark) ? 1.5 : 1)
    }
}
