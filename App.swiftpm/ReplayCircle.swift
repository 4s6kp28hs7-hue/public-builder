import SwiftUI

// MARK: - Mappa dei distacchi: il giro come un orologio
// Il primo è in alto e si corre in senso orario: chi segue sta alla sua sinistra, tanto più lontano quanto più è staccato.
// Si ridisegna solo quando cambiano i distacchi, non a ogni fotogramma.

struct CirclePane: View {
    @ObservedObject var window: WindowState
    @ObservedObject var replay: ReplayModel

    var body: some View {
        ReplayGate(window: window, replay: replay, id: "circle",
                   text: "Time gaps on a circle, and where a driver would rejoin after a pit stop (estimated). Races and sprints only.") {
            VStack(spacing: 0) {
                if window.hasLapPanes {
                    ReplayInfoLine(state: replay.state, total: replay.totalLaps, part: replay.partName)
                    HLine()
                }
                circle
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("circle")
    }

    @ViewBuilder
    private var circle: some View {
        if !replay.isRace {
            // Il foglio serve anche alla gara: il pannello resta, con il modo di usarne il posto
            VStack(spacing: 8) {
                Text("Races and sprints only.").font(Theme.body).foregroundStyle(.secondary)
                if let p = window.book.sheet.root.panes.first(where: { $0.kind == .cerchio }) {
                    DeskMenuButton("circle.replace", items: { window.kindItems(.cerchio) { window.replace(p.id, with: $0) } }) { MenuLabel("Replace panel") }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let lap = replay.lapTime {
            GapCircle(vm: window.vm, replay: replay, cars: CircleMap.cars(replay.state, lapTime: lap, pitLoss: replay.pitLoss))
        } else {
            note("Available from the end of the first lap.")
        }
    }

    private func note(_ t: String) -> some View {
        Text(t).font(Theme.body).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GapCircle: View {
    @ObservedObject var vm: ViewModel
    @ObservedObject var replay: ReplayModel
    let cars: [CircleCar]
    @State private var hover: Int?

    var body: some View {
        GeometryReader { g in
            // In un riquadro piccolo le scritte non stanno nel cerchio: una riga sotto
            let small: Bool = CircleLayout(size: g.size).radius < 95
            let layout = CircleLayout(size: CGSize(width: g.size.width, height: max(g.size.height - (small ? 20 : 0), 1)))
            ZStack(alignment: small ? .bottom : .center) {
                Canvas { ctx, _ in draw(ctx, layout) }
                if small {
                    footer.padding(.bottom, 4).allowsHitTesting(false)
                } else {
                    centre.frame(width: layout.radius * 1.3).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                var new: Int?
                if case .active(let p) = phase { new = nearest(p, layout) }
                if new != hover { hover = new }
            }
            .gesture(SpatialTapGesture().onEnded { t in
                if let d = nearest(t.location, layout) { replay.pick(d, vm) }
            })
        }
        .accessibilityLabel("Gap circle")
        .accessibilityIdentifier("circle.cars")
    }

    private func front(_ d: Int) -> Bool { d == hover || vm.selected.contains { $0.driver_number == d } }

    /// Un rientro per volta con il puntatore; altrimenti quelli dei piloti selezionati.
    private func showsRejoin(_ d: Int) -> Bool { hover.map { $0 == d } ?? front(d) }

    private var footer: some View {
        let lap: String? = replay.lapTime.map { "typical lap " + fmtLap($0) }
        let stop: String = replay.pitLoss.map { String(format: "a stop costs %.1f s*", $0) } ?? "stop cost not known yet"
        return Text([lap, stop].compactMap { $0 }.joined(separator: " · "))
            .font(Theme.small.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private var centre: some View {
        VStack(spacing: 3) {
            if let l = replay.lapTime { Text("typical lap \(fmtLap(l))") }
            if let p = replay.pitLoss {
                Text(String(format: "a stop costs %.1f s*", p))
                // Le sigle dei rientri stanno dentro il cerchio: qui solo quando non ce ne sono
                if hover == nil && vm.selected.isEmpty { Text("choose a driver to see the pit exit") }
            } else {
                Text("stop cost not known yet")
            }
        }
        .font(Theme.small.monospacedDigit())
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .help("Dashed circle: position after a pit stop now. * Track time lost, against the laps before the stop: the median of the stops seen so far, or the circuit value (MultiViewer), also under the safety car. The Pit stops panel reads higher because it also counts the quicker laps on new tyres")
    }

    private func nearest(_ p: CGPoint, _ l: CircleLayout) -> Int? {
        let near = cars.map { c -> (d: CGFloat, driver: Int) in
            let q = l.point(c.angle)
            return (hypot(q.x - p.x, q.y - p.y), c.driver)
        }
        guard let best = near.min(by: { $0.d < $1.d }), best.d < 22 else { return nil }
        return best.driver
    }

    // MARK: Disegno

    private func draw(_ ctx: GraphicsContext, _ l: CircleLayout) {
        let r = l.radius
        let ring = Path(ellipseIn: CGRect(x: l.centre.x - r, y: l.centre.y - r, width: 2 * r, height: 2 * r))
        ctx.stroke(ring, with: .color(.white.opacity(0.18)), lineWidth: 3)
        let rings = l.rings(cars.map { $0.angle })
        for (i, c) in cars.enumerated() where !front(c.driver) { car(ctx, l, c, rings[i]) }
        for (i, c) in cars.enumerated() where front(c.driver) {
            car(ctx, l, c, rings[i])
            if showsRejoin(c.driver), let a = c.rejoin { rejoin(ctx, l, c, a) }
        }
    }

    private func car(_ ctx: GraphicsContext, _ l: CircleLayout, _ c: CircleCar, _ ring: Int) {
        let color = replay.tint(c.driver, vm)
        let on = front(c.driver)
        let p = l.point(c.angle)
        let text = l.point(c.angle, out: 16 + CGFloat(ring) * 13)
        var tick = Path()
        tick.move(to: p)
        tick.addLine(to: l.point(c.angle, out: 8 + CGFloat(ring) * 13))
        ctx.stroke(tick, with: .color(color.opacity(0.5)), lineWidth: 1)
        let r: CGFloat = on ? 5.5 : 4
        let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.fill(dot, with: .color(color))
        if on { ctx.stroke(dot, with: .color(.white), lineWidth: 1.5) }
        let t = Text(replay.label(c.driver)).font(.system(size: on ? 11 : 9, weight: on ? .bold : .medium))
        ctx.draw(t.foregroundStyle(color), at: text)
    }

    private func rejoin(_ ctx: GraphicsContext, _ l: CircleLayout, _ c: CircleCar, _ angle: Double) {
        let color = replay.tint(c.driver, vm)
        let p = l.point(angle)
        let circle = Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
        ctx.stroke(circle, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
        let t = Text(replay.label(c.driver) + "*").font(.system(size: 10, weight: .semibold))
        ctx.draw(t.foregroundStyle(color), at: l.point(angle, out: -18))
    }
}

private struct CircleLayout {
    static let levels = 4                                       // sigle su più file, per non coprirsi
    let centre: CGPoint
    let radius: CGFloat

    init(size: CGSize) {
        centre = CGPoint(x: size.width / 2, y: size.height / 2)
        radius = max(min(size.width, size.height) / 2 - 66, 20)
    }

    /// 0 è in alto; chi è staccato sta in senso antiorario.
    func point(_ angle: Double, out: CGFloat = 0) -> CGPoint {
        let a = -Double.pi / 2 - angle * 2 * .pi
        return CGPoint(x: centre.x + (radius + out) * CGFloat(cos(a)), y: centre.y + (radius + out) * CGFloat(sin(a)))
    }

    /// Per ogni auto la prima fila in cui la sigla non tocca quelle già messe.
    func rings(_ angles: [Double]) -> [Int] {
        var used: [CGPoint] = []
        return angles.map { a in
            var pick = Self.levels - 1
            for k in 0..<Self.levels {
                let p = point(a, out: 16 + CGFloat(k) * 13)
                if !used.contains(where: { abs($0.x - p.x) < 25 && abs($0.y - p.y) < 11 }) {
                    pick = k
                    break
                }
            }
            used.append(point(a, out: 16 + CGFloat(pick) * 13))
            return pick
        }
    }
}
