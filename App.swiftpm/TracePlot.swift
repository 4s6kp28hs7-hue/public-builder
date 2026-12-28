import SwiftUI

// MARK: - Il grafico della telemetria: più canali, un solo asse e un solo cursore
// Due disegni separati: le curve (cambiano con zoom e selezione) e il cursore (cambia col puntatore).

enum PlotLane: Hashable {
    case delta
    case channel(Channel)

    /// Come si scrive nei fogli salvati.
    init?(_ id: String) {
        if id == "delta" {
            self = .delta
        } else if let c = Channel(rawValue: id) {
            self = .channel(c)
        } else {
            return nil
        }
    }

    static let all: [(id: String, title: String)] = [("speed", Channel.speed.title), ("delta", "Delta")]
        + Channel.allCases.dropFirst().map { ($0.rawValue, $0.title) }

    var weight: CGFloat {
        switch self {
        case .delta: return 1.7
        case .channel(.speed): return 3
        case .channel(.brake): return 0.7
        case .channel: return 1.1
        }
    }
}

struct PlotModel {
    struct Lane {
        let kind: PlotLane
        let title: String
        let series: [[Double]]
        let domain: ClosedRange<Double>
        let stepped: Bool
    }

    let cmp: Comparison
    let range: ClosedRange<Double>
    let lanes: [Lane]
    let dashed: [Bool]                  // secondo pilota della stessa squadra

    /// Senza letture qui: il distacco vuole anche quelle del riferimento.
    func missing(_ i: Int, _ k: Int, _ lane: Lane) -> Bool { cmp.traces[i].missing[k] || (lane.kind == .delta && cmp.traces[0].missing[k]) }

    init(cmp: Comparison, range: ClosedRange<Double>, lanes kinds: [PlotLane]) {
        self.cmp = cmp
        self.range = range
        let lo = cmp.index(at: range.lowerBound)
        let hi = max(cmp.index(at: range.upperBound), lo)
        lanes = kinds.map { k in
            switch k {
            case .delta:
                let s = cmp.traces.indices.map { cmp.delta(ref: 0, other: $0) }
                let seen = s.flatMap { $0[lo...hi] }
                let a = min(seen.min() ?? 0, 0)
                let b = max(seen.max() ?? 0, 0)
                let pad = max((b - a) * 0.12, 0.03)
                return Lane(kind: k, title: "Delta to \(cmp.traces[0].name) · s", series: s,
                            domain: (a - pad)...(b + pad), stepped: false)
            case .channel(let ch):
                return Lane(kind: k, title: ch.unit.isEmpty ? ch.title : "\(ch.title) · \(ch.unit)",
                            series: cmp.traces.map { ch.values($0) }, domain: ch.domain(cmp.traces), stepped: ch.stepped)
            }
        }
        dashed = cmp.traces.indices.map { i in
            !cmp.traces[i].team.isEmpty && cmp.traces[..<i].contains { $0.team == cmp.traces[i].team }
        }
    }
}

struct PlotGeometry {
    static let left: CGFloat = 38
    static let right: CGFloat = 6
    static let bottom: CGFloat = 28
    static let header: CGFloat = 14

    let size: CGSize
    let range: ClosedRange<Double>
    let rects: [CGRect]                 // zona delle curve di ogni canale

    init(size: CGSize, model: PlotModel) {
        self.size = size
        range = model.range
        let total = model.lanes.reduce(0) { $0 + $1.kind.weight }
        let room = max(size.height - Self.bottom, 1)
        var y: CGFloat = 0
        var out: [CGRect] = []
        for l in model.lanes {
            let h = room * l.kind.weight / max(total, 0.1)
            out.append(CGRect(x: Self.left, y: y + Self.header,
                              width: max(size.width - Self.left - Self.right, 1), height: max(h - Self.header - 5, 1)))
            y += h
        }
        rects = out
    }

    var width: CGFloat { max(size.width - Self.left - Self.right, 1) }
    var span: Double { max(range.upperBound - range.lowerBound, 1) }

    func x(_ d: Double) -> CGFloat { Self.left + CGFloat((d - range.lowerBound) / span) * width }

    func distance(_ x: CGFloat) -> Double {
        let t = min(max((x - Self.left) / width, 0), 1)
        return range.lowerBound + Double(t) * span
    }

    func y(_ v: Double, _ domain: ClosedRange<Double>, _ r: CGRect) -> CGFloat {
        r.maxY - CGFloat((v - domain.lowerBound) / max(domain.upperBound - domain.lowerBound, 1e-9)) * r.height
    }
}

/// Il tratto visibile che scorre da uno zoom all'altro: a ogni fotogramma il contenuto riceve quello di quell'istante.
private struct GlidingRange<Content: View>: View, Animatable {
    var low: Double
    var high: Double
    let content: (ClosedRange<Double>) -> Content

    init(range: ClosedRange<Double>, @ViewBuilder content: @escaping (ClosedRange<Double>) -> Content) {
        low = range.lowerBound
        high = range.upperBound
        self.content = content
    }

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(low, high) }
        set { (low, high) = (newValue.first, newValue.second) }
    }

    var body: some View { content(low...max(high, low + 1)) }
}

struct TracePlot: View {
    let vm: ViewModel
    let cmp: Comparison
    let lanes: [PlotLane]
    @ObservedObject var focus: FocusModel
    var onPress: () -> Void = {}
    @Environment(\.desk) private var desk

    var body: some View {
        GlidingRange(range: focus.range ?? 0...cmp.length) { plot(PlotModel(cmp: cmp, range: $0, lanes: lanes)) }
            .animation(focus.glides ? Motion.move : nil, value: focus.range)
            .background(Theme.plot)
            .clipped()
    }

    private func plot(_ model: PlotModel) -> some View {
        GeometryReader { g in
            let geo = PlotGeometry(size: g.size, model: model)
            ZStack {
                Canvas { ctx, _ in PlotPainter(model: model, geo: geo, kind: focus.kind).draw(ctx) }
                PlotCursor(model: model, geo: geo, cursor: vm.cursor)
                input(geo)
                    .accessibilityElement()
                    .accessibilityIdentifier("telemetry.plot")
                    .accessibilityLabel(spoken)
                    .accessibilityAdjustableAction { step(by: $0 == .increment ? 10 : -10) }
                    .accessibilityAction(named: "More actions") { openMenu(vm.cursor.value ?? 0, CGPoint(x: 200, y: 200)) }
                LaneSpots(model: model, geo: geo)
            }
        }
    }

    private var spoken: String { "Telemetry chart: " + cmp.traces.map { $0.fullName }.joined(separator: ", ") }

    private func step(by n: Int) {
        let r = focus.range ?? 0...cmp.length
        let i = cmp.index(at: vm.cursor.value ?? r.lowerBound) + n
        vm.cursor.value = cmp.grid[min(max(i, 0), cmp.grid.count - 1)]
    }

    private func input(_ geo: PlotGeometry) -> PlotInput {
        let cursor = vm.cursor
        let length = cmp.length
        return PlotInput(
            onCursor: { cursor.value = geo.distance($0) },
            onSelect: { a, b, done in
                let p = geo.distance(a)
                let q = geo.distance(b)
                cursor.value = q
                if done {
                    cursor.drag = nil
                    focus.set(min(p, q)...max(p, q), label: "Stretch", length: length)
                } else {
                    cursor.drag = min(p, q)...max(p, q)
                }
            },
            onZoom: { factor, x in focus.zoom(by: Double(factor), at: geo.distance(x), length: length) },
            onPan: { dx in focus.pan(by: -Double(dx / geo.width) * geo.span, length: length) },
            onReset: { focus.reset() },
            onStep: { step(by: $0) },
            onMenu: { x, p in openMenu(geo.distance(x), p) },
            onPress: onPress)
    }

    private func openMenu(_ d: Double, _ p: CGPoint) {
        desk?.open(at: CGRect(origin: p, size: .zero)) { menu(at: d) }
    }

    private func menu(at d: Double) -> [DeskItem] {
        let length: Double = cmp.length
        var items: [DeskItem] = []
        if let c = cmp.corners.min(by: { abs($0.distance - d) < abs($1.distance - d) }) {
            let zone: ClosedRange<Double> = cmp.grid[c.lo] - 150...cmp.grid[c.hi] + 150
            items.append(DeskItem("Zoom to T\(c.label)") { focus.set(zone, label: "Turn \(c.label)", length: length) })
        }
        if cmp.sectorMarks.count == 2 {
            let edges: [Double] = [0, cmp.sectorMarks[0], cmp.sectorMarks[1], length]
            let i: Int = d < edges[1] ? 0 : d < edges[2] ? 1 : 2
            items.append(DeskItem("Zoom to sector \(i + 1)") { focus.set(edges[i]...edges[i + 1], label: "S\(i + 1)", length: length) })
        }
        items.append(DeskItem("Whole lap", detail: "⌘0", enabled: focus.range != nil) { focus.reset() })
        items.append(.separator)
        items.append(.submenu("Highlight", zoneItems(focus)))
        let others: [Driver] = Array(vm.selected.dropFirst())
        items.append(.submenu("Reference", enabled: !others.isEmpty, vm.selected.map { drv in
            DeskItem(drv.label, checked: drv == vm.selected.first) { vm.makeReference(drv) }
        }))
        return items
    }
}

/// Le voci di "Highlight", comuni alla barra e al clic destro.
func zoneItems(_ focus: FocusModel) -> [DeskItem] {
    [DeskItem("None", checked: focus.kind == nil) { focus.kind = nil }, .separator]
        + ZoneKind.allCases.map { k in DeskItem(k.title, checked: focus.kind == k) { focus.kind = k } }
}

/// Il nome di ogni corsia si può premere: spiega la grandezza.
private struct LaneSpots: View {
    let model: PlotModel
    let geo: PlotGeometry

    var body: some View {
        ForEach(model.lanes.indices, id: \.self) { i in
            let spot = TermSpot(text: model.lanes[i].title, term: model.lanes[i].kind.term, size: 10)
            spot.position(x: 5 + spot.width / 2, y: geo.rects[i].minY - PlotGeometry.header / 2)
        }
    }
}

extension PlotLane {
    var term: Term {
        switch self {
        case .delta: return .delta
        case .channel(let c): return c.term
        }
    }
}

/// Le stesse curve senza puntatore, per le immagini.
struct TraceImage: View {
    let cmp: Comparison
    let lanes: [PlotLane]
    let range: ClosedRange<Double>?
    let kind: ZoneKind?

    var body: some View {
        let model = PlotModel(cmp: cmp, range: range ?? 0...cmp.length, lanes: lanes)
        GeometryReader { g in
            let geo = PlotGeometry(size: g.size, model: model)
            Canvas { ctx, _ in PlotPainter(model: model, geo: geo, kind: kind).draw(ctx) }
        }
    }
}

// MARK: Curve

struct PlotPainter {
    let model: PlotModel
    let geo: PlotGeometry
    let kind: ZoneKind?

    func draw(_ ctx: GraphicsContext) {
        guard !model.lanes.isEmpty else { return }
        zones(ctx)
        for (lane, rect) in zip(model.lanes, geo.rects) {
            frame(ctx, lane, rect)
            curves(ctx, lane, rect)
            if lane.kind == .channel(.speed) { energy(ctx, rect) }
        }
        axis(ctx)
    }

    private func line(_ ctx: GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ color: Color, _ style: StrokeStyle = .init(lineWidth: 1)) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        ctx.stroke(p, with: .color(color), style: style)
    }

    private func visible(_ d: Double) -> Bool { model.range.contains(d) }

    private func zones(_ ctx: GraphicsContext) {
        guard let kind else { return }
        let bottom = geo.size.height - PlotGeometry.bottom
        for z in model.cmp.zones(kind) {
            let a = max(geo.x(model.cmp.grid[z.lowerBound]), PlotGeometry.left)
            let b = min(geo.x(model.cmp.grid[z.upperBound]), PlotGeometry.left + geo.width)
            if b > a { ctx.fill(Path(CGRect(x: a, y: 0, width: b - a, height: bottom)), with: .color(kind.color.opacity(0.13))) }
        }
    }

    private func frame(_ ctx: GraphicsContext, _ lane: PlotModel.Lane, _ r: CGRect) {
        ctx.draw(Text(lane.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.dim),
                 at: CGPoint(x: 8, y: r.minY - PlotGeometry.header / 2), anchor: .leading)
        for v in ticks(lane, r) {
            let y = geo.y(v, lane.domain, r)
            let zero = (lane.kind == .delta || lane.kind == .channel(.accel)) && abs(v) < 1e-9
            line(ctx, CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y), zero ? .white.opacity(0.3) : Theme.grid)
            ctx.draw(Text(label(v, lane)).font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.dim),
                     at: CGPoint(x: r.minX - 5, y: max(y, r.minY + 4)), anchor: .trailing)     // il primo non tocca il titolo
        }
        line(ctx, CGPoint(x: 0, y: r.maxY + 5), CGPoint(x: geo.size.width, y: r.maxY + 5), Theme.line)
    }

    private func ticks(_ lane: PlotModel.Lane, _ r: CGRect) -> [Double] {
        switch lane.kind {
        case .channel(.brake): return []
        case .channel(.throttle): return r.height > 34 ? [0, 50, 100] : [0, 100]
        case .channel(.gear): return r.height > 50 ? [2, 4, 6, 8] : [2, 8]
        default: return PlotMath.ticks(lane.domain.lowerBound, lane.domain.upperBound, count: max(2, Int(r.height / 32)))
        }
    }

    private func label(_ v: Double, _ lane: PlotModel.Lane) -> String {
        switch lane.kind {
        case .delta:
            if abs(v) < 1e-9 { return "0" }
            let fine = abs(v * 10 - (v * 10).rounded()) > 1e-6
            return String(format: fine ? "%+.2f" : "%+.1f", v)
        case .channel(.rpm): return String(format: "%.0fk", v / 1000)
        case .channel(.accel): return String(format: "%+.0f", v)
        default: return String(format: "%.0f", v)
        }
    }

    private func curves(_ ctx: GraphicsContext, _ lane: PlotModel.Lane, _ r: CGRect) {
        let grid = model.cmp.grid
        let lo = max(model.cmp.index(at: model.range.lowerBound) - 1, 0)
        let hi = min(model.cmp.index(at: model.range.upperBound) + 1, grid.count - 1)
        guard hi > lo else { return }
        var inside = ctx
        inside.clip(to: Path(r.insetBy(dx: 0, dy: -2)))
        if lane.kind == .delta {        // sotto un decimo il distacco dentro un settore è nell'errore dei dati
            let a: CGFloat = max(geo.y(Tune.minGap, lane.domain, r), r.minY), b: CGFloat = min(geo.y(-Tune.minGap, lane.domain, r), r.maxY)
            if b > a { inside.fill(Path(CGRect(x: r.minX, y: a, width: r.width, height: b - a)), with: .color(.white.opacity(0.05))) }
        }
        if lane.kind == .delta, lane.series.count == 2 { ahead(inside, lane, r, lo, hi) }
        // Il riferimento si disegna per ultimo: resta sopra gli altri
        for i in lane.series.indices.reversed() {
            if lane.kind == .delta && i == 0 { continue }
            let v = lane.series[i]
            var p = Path()
            p.move(to: CGPoint(x: geo.x(grid[lo]), y: geo.y(v[lo], lane.domain, r)))
            for k in (lo + 1)...hi {
                let x = geo.x(grid[k])
                if model.missing(i, k, lane) || model.missing(i, k - 1, lane) {      // un vuoto resta un vuoto
                    p.move(to: CGPoint(x: x, y: geo.y(v[k], lane.domain, r)))
                    continue
                }
                if lane.stepped { p.addLine(to: CGPoint(x: x, y: geo.y(v[k - 1], lane.domain, r))) }
                p.addLine(to: CGPoint(x: x, y: geo.y(v[k], lane.domain, r)))
            }
            inside.stroke(p, with: .color(model.cmp.traces[i].color),
                          style: StrokeStyle(lineWidth: lane.kind == .delta ? 1.6 : 1.2, lineJoin: .round, dash: model.dashed[i] ? [5, 3] : []))
        }
    }

    /// Tra il distacco e lo zero, il colore di chi è davanti in quel punto.
    private func ahead(_ ctx: GraphicsContext, _ lane: PlotModel.Lane, _ r: CGRect, _ lo: Int, _ hi: Int) {
        let grid = model.cmp.grid, v = lane.series[1]
        let zero: CGFloat = geo.y(0, lane.domain, r)
        var area = Path()
        area.move(to: CGPoint(x: geo.x(grid[lo]), y: zero))
        for k in lo...hi { area.addLine(to: CGPoint(x: geo.x(grid[k]), y: model.missing(1, k, lane) ? zero : geo.y(v[k], lane.domain, r))) }
        area.addLine(to: CGPoint(x: geo.x(grid[hi]), y: zero))
        area.closeSubpath()
        var above = ctx, below = ctx
        above.clip(to: Path(CGRect(x: r.minX, y: r.minY - 2, width: r.width, height: max(zero - r.minY + 2, 0))))
        below.clip(to: Path(CGRect(x: r.minX, y: zero, width: r.width, height: max(r.maxY + 2 - zero, 0))))
        above.fill(area, with: .color(model.cmp.traces[0].color.opacity(0.14)))      // positivo: l'altro è più lento
        below.fill(area, with: .color(model.cmp.traces[1].color.opacity(0.14)))
    }

    /// Indizi di clipping: una barra per pilota in fondo alla velocità, più chiara se tocca una curva.
    private func energy(_ ctx: GraphicsContext, _ r: CGRect) {
        for (i, events) in model.cmp.energy.enumerated() where i < model.cmp.count {
            let y = r.maxY - 3 - CGFloat(i) * 5
            for e in events where e.kind == .clipping && e.end >= model.range.lowerBound && e.start <= model.range.upperBound {
                let a = max(geo.x(e.start), r.minX)
                let b = min(geo.x(e.end), r.maxX)
                guard b > a else { continue }
                ctx.fill(Path(roundedRect: CGRect(x: a, y: y, width: b - a, height: 3), cornerRadius: 1.5),
                         with: .color(model.cmp.traces[i].color.opacity(e.inCorner ? 0.35 : 1)))
            }
        }
    }

    private func axis(_ ctx: GraphicsContext) {
        let bottom = geo.size.height - PlotGeometry.bottom
        // Curve: numero in basso, riga leggera a tutta altezza
        var last = -CGFloat.infinity
        for c in model.cmp.corners where visible(c.distance) {
            let x = geo.x(c.distance)
            line(ctx, CGPoint(x: x, y: 0), CGPoint(x: x, y: bottom), Theme.grid)
            if x - last >= 20 {
                ctx.draw(Text(c.label).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.dim),
                         at: CGPoint(x: x, y: bottom + 6))
                last = x
            }
        }
        for d in model.cmp.sectorMarks where visible(d) {
            let x = geo.x(d)
            line(ctx, CGPoint(x: x, y: 0), CGPoint(x: x, y: bottom), .white.opacity(0.35), StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        for d in PlotMath.ticks(model.range.lowerBound, model.range.upperBound, count: max(2, Int(geo.width / 90))) {
            let text = geo.span < 2000 ? String(format: "%.0f m", d) : String(format: "%.1f km", d / 1000)
            ctx.draw(Text(text).font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.dim),
                     at: CGPoint(x: geo.x(d), y: bottom + 19))
        }
    }
}

// MARK: Cursore

struct PlotCursor: View {
    let model: PlotModel
    let geo: PlotGeometry
    @ObservedObject var cursor: CursorModel

    var body: some View {
        Canvas { ctx, _ in
            let bottom = geo.size.height - PlotGeometry.bottom
            if let d = cursor.drag {
                let a = geo.x(max(d.lowerBound, model.range.lowerBound))
                let b = geo.x(min(d.upperBound, model.range.upperBound))
                ctx.fill(Path(CGRect(x: a, y: 0, width: max(b - a, 0), height: bottom)), with: .color(.white.opacity(0.14)))
            }
            guard let d = cursor.value, model.range.contains(d) else { return }
            let i = model.cmp.index(at: d)
            let x = geo.x(d)
            var line = Path()
            line.move(to: CGPoint(x: x, y: 0))
            line.addLine(to: CGPoint(x: x, y: bottom))
            ctx.stroke(line, with: .color(.white.opacity(0.75)), lineWidth: 1)
            for (lane, rect) in zip(model.lanes, geo.rects) { values(ctx, lane, rect, i, x) }
        }
        .allowsHitTesting(false)
    }

    private func values(_ ctx: GraphicsContext, _ lane: PlotModel.Lane, _ r: CGRect, _ i: Int, _ x: CGFloat) {
        var right = r.maxX
        // Dove le scritte non stanno accanto al titolo, il colore basta a dire di chi è il valore
        let short = r.width < 230 + CGFloat(lane.series.count) * 70
        if short { ctx.fill(Path(CGRect(x: r.minX + 60, y: r.minY - PlotGeometry.header, width: r.width - 60, height: PlotGeometry.header - 2)), with: .color(Theme.plot)) }
        for k in lane.series.indices.reversed() {
            if lane.kind == .delta && k == 0 { continue }
            let trace = model.cmp.traces[k]
            let v = lane.series[k][i]
            let gone = model.missing(k, i, lane)
            let text: String
            if gone { text = "–" } else if case .channel(let ch) = lane.kind { text = ch.format(v) } else { text = fmtSigned(v) }
            let t = ctx.resolve(Text(short ? text : "\(trace.name) \(text)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                .foregroundStyle(trace.color))
            ctx.draw(t, at: CGPoint(x: right, y: r.minY - PlotGeometry.header / 2), anchor: .trailing)
            right -= t.measure(in: CGSize(width: 300, height: 30)).width + 10

            if gone { continue }
            let y = geo.y(v, lane.domain, r)
            ctx.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5)), with: .color(trace.color))
        }
    }
}
