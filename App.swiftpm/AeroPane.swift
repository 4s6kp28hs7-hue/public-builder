import SwiftUI

// MARK: - Fotocellula contro giro: chi fa il tempo sui rettilinei e chi in curva
// Non misura il carico: dentro ci sono motore, energia, scia e aerodinamica attiva.

struct AeroItem: Identifiable {
    let id: Int
    let name: String
    let color: Color
    let mean: Double                    // km/h
    let top: Double                     // km/h
    let point: AeroPoint
}

extension AeroResult {
    func items(teams: Bool, session: Bool) -> [AeroItem] {
        var src: [AeroPoint] = points
        if teams {
            var best: [String: AeroPoint] = [:]
            for p in points where (best[p.team]?.time ?? .infinity) > p.time { best[p.team] = p }
            src = best.values.sorted { $0.time < $1.time }
        }
        let means: [Double] = src.map { length / $0.time * 3.6 }
        let tops: [Double] = src.map { session ? $0.topSession : $0.topLap }
        return src.indices.map { i in
            let p: AeroPoint = src[i]
            return AeroItem(id: p.driver.driver_number, name: teams ? teamShort(p.team) : p.driver.label,
                            color: teams ? Color(hex: p.driver.team_colour) : p.color, mean: means[i], top: tops[i], point: p)
        }
    }
}

/// "Red Bull Racing" → "Red Bull", "Haas F1 Team" → "Haas": un nome intero, mai tagliato a metà.
func teamShort(_ name: String) -> String {
    var s: String = name
    for tail in [" F1 Team", " Racing", " Formula One Team"] where s.hasSuffix(tail) { s = String(s.dropLast(tail.count)) }
    return s
}

struct AeroPane: View {
    @ObservedObject var vm: ViewModel
    let size: CGSize
    @State private var teams = true
    @State private var session = false

    var body: some View {
        if let r = vm.aeroResult, r.points.count > 1 {
            VStack(spacing: 0) {
                bar
                content(r, r.items(teams: teams, session: session))
            }
        } else if vm.aeroResult != nil {
            PaneNote(text: "Not enough speed data for this session.")
        } else {
            PartNote(vm: vm, part: .aero, wait: "Working out average and top speeds…")
        }
    }

    private var bar: some View {
        ThinBar {
            Button("Teams") { teams = true }.buttonStyle(BarButtonStyle(on: teams)).accessibilityIdentifier("aero.teams")
            Button("Drivers") { teams = false }.buttonStyle(BarButtonStyle(on: !teams)).accessibilityIdentifier("aero.drivers")
            VLine().frame(height: 14)
            Text("Speed trap").foregroundStyle(Theme.dim)
            Button("push lap median") { session = false }.buttonStyle(BarButtonStyle(on: !session)).accessibilityIdentifier("aero.lap")
            Button("highest") { session = true }.buttonStyle(BarButtonStyle(on: session)).accessibilityIdentifier("aero.session")
        }
    }

    @ViewBuilder
    private func content(_ r: AeroResult, _ items: [AeroItem]) -> some View {
        if size.width > 720 {
            HStack(spacing: 0) {
                AeroPlot(items: items, selected: numbers, pick: toggle)
                VLine()
                ScrollView { table(r, items, 330) }.frame(width: 330)
            }
        } else {
            ScrollView {
                AeroPlot(items: items, selected: numbers, pick: toggle).frame(height: min(max(size.height * 0.55, 200), 360))
                table(r, items, size.width)
            }
        }
    }

    private var numbers: Set<Int> { Set(vm.selected.map { $0.driver_number }) }

    private func toggle(_ i: AeroItem) { vm.toggle(i.point.driver) }

    private func table(_ r: AeroResult, _ items: [AeroItem], _ width: CGFloat) -> some View {
        VStack(spacing: 0) {
            AeroTable(vm: vm, items: items, width: width)
            PaneNote(text: r.note + " Not a measure of downforce: engine, energy, tow and active aero are inside both numbers.")
        }
    }
}

struct AeroTable: View {
    @ObservedObject var vm: ViewModel
    let items: [AeroItem]
    let width: CGFloat

    private let columns: [DeskColumn] = [
        DeskColumn(title: "", width: 88, leading: true),
        DeskColumn(title: "Average", width: 46, term: .meanSpeed),
        DeskColumn(title: "Trap", width: 34, term: .trap),
        DeskColumn(title: "Lap", width: 54, term: .lapTime),
        DeskColumn(title: "Gap", width: 48, term: .paceGap, rank: 1),
    ]

    var body: some View { DeskTable(columns: columns, rows: rows, width: width, id: "aero.table") }

    private var rows: [DeskRow] {
        let vm = vm
        let list: [AeroItem] = items.sorted { $0.point.time < $1.point.time }
        let best: Double = list.first?.point.time ?? 0
        return list.map { it in
            let cells: [DeskCell] = [
                DeskCell(text: it.name, bold: true, mark: it.color), DeskCell(text: f1(it.mean)), DeskCell(text: String(format: "%.0f", it.top)),
                DeskCell(text: fmtLap(it.point.time)), .dim(it.point.time > best ? fmtSigned(it.point.time - best) : "–"),
            ]
            let d: Driver = it.point.driver
            return DeskRow(id: it.id, cells: cells, on: vm.selected.contains(d), tint: it.color,
                           menu: { driverMenu(vm, d, lap: it.point.lap) }, action: { vm.toggle(d) })
        }
    }
}

struct AeroPlot: View {
    let items: [AeroItem]
    let selected: Set<Int>
    var still = false
    let pick: (AeroItem) -> Void

    private func domain(_ v: [Double], _ least: Double) -> ClosedRange<Double> {
        let c: Double = v.reduce(0, +) / Double(max(v.count, 1))
        let h: Double = max(v.map { abs($0 - c) }.max() ?? 1, least) * 1.35
        return (c - h)...(c + h)
    }

    var body: some View {
        GeometryReader { g in
            let a = GraphAxes(size: g.size, x: domain(items.map { $0.mean }, 0.4), y: domain(items.map { $0.top }, 0.8), right: 14)
            ZStack {
                Canvas { ctx, _ in draw(ctx, a) }
                if !still {
                    Color.clear.contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { t in
                        if let n = nearest(t.location, a) { pick(n) }
                    })
                    AxisSpots(axes: a, x: ("average speed · km/h", .meanSpeed), y: ("speed trap · km/h", .trap))
                }
            }
        }
        .background(Theme.plot)
        .accessibilityLabel("Speed trap against average speed")
        .accessibilityIdentifier("aero.plot")
    }

    private func nearest(_ p: CGPoint, _ a: GraphAxes) -> AeroItem? {
        func d(_ i: AeroItem) -> CGFloat { hypot(a.px(i.mean) - p.x, a.py(i.top) - p.y) }
        guard let n = items.min(by: { d($0) < d($1) }), d(n) < 30 else { return nil }
        return n
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes) {
        a.draw(ctx, xTitle: "average speed · km/h", yTitle: "speed trap · km/h", xText: GraphAxes.plain, yText: GraphAxes.plain)
        let r: CGRect = a.rect
        ctx.fill(Path(CGRect(x: r.midX, y: r.minY, width: 1, height: r.height)), with: .color(.white.opacity(0.28)))
        ctx.fill(Path(CGRect(x: r.minX, y: r.midY, width: r.width, height: 1)), with: .color(.white.opacity(0.28)))
        let corners: [(String, CGPoint, UnitPoint)] = [
            ("time on the straights", CGPoint(x: r.minX + 6, y: r.minY + 8), .leading), ("quick in both", CGPoint(x: r.maxX - 6, y: r.minY + 8), .trailing),
            ("slow in both", CGPoint(x: r.minX + 6, y: r.maxY - 8), .leading), ("time in the corners", CGPoint(x: r.maxX - 6, y: r.maxY - 8), .trailing),
        ]
        for c in corners { ctx.draw(Text(c.0).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.dim), at: c.1, anchor: c.2) }
        for i in items {
            let p = CGPoint(x: a.px(i.mean), y: a.py(i.top))
            let on: Bool = selected.contains(i.id)
            let s: CGFloat = on ? 6 : 4
            let dot = Path(ellipseIn: CGRect(x: p.x - s, y: p.y - s, width: 2 * s, height: 2 * s))
            ctx.fill(dot, with: .color(i.color))
            if on { ctx.stroke(dot, with: .color(.white), lineWidth: 1.4) }
        }
        // Le squadre vicine non si scrivono una sull'altra: dove non c'è posto sopra il punto, il nome va a destra o sotto
        let dots: [CGPoint] = items.map { CGPoint(x: a.px($0.mean), y: a.py($0.top)) }
        var taken: [CGRect] = dots.map { CGRect(x: $0.x - 5, y: $0.y - 5, width: 10, height: 10) }
        for (n, i) in items.enumerated() {
            let p = dots[n], s: CGFloat = selected.contains(i.id) ? 6 : 4
            let text = Text(i.name).font(.system(size: 10, weight: .semibold)).foregroundStyle(i.color)
            let w: CGFloat = ctx.resolve(text).measure(in: CGSize(width: 200, height: 20)).width
            let spots: [CGPoint] = [CGPoint(x: p.x, y: p.y - s - 7), CGPoint(x: p.x + s + 4 + w / 2, y: p.y), CGPoint(x: p.x - s - 4 - w / 2, y: p.y),
                                    CGPoint(x: p.x, y: p.y + s + 7), CGPoint(x: p.x, y: p.y - s - 19), CGPoint(x: p.x, y: p.y + s + 19)]
            let boxes: [CGRect] = spots.map { CGRect(x: $0.x - w / 2, y: $0.y - 5.5, width: w, height: 11) }
            let k: Int = boxes.firstIndex { b in r.contains(b) && !taken.contains { $0.intersects(b) } } ?? 0
            taken.append(boxes[k])
            ctx.draw(text, at: spots[k])
        }
    }
}
