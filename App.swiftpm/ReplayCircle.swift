import SwiftUI

// MARK: - Mappa dei distacchi: il giro come un orologio
// Il primo è in alto e si corre in senso orario: chi segue sta alla sua sinistra, tanto più lontano quanto più è staccato.
// I distacchi arrivano ogni 4 secondi circa: le auto scivolano verso il nuovo posto (`Glide`), poi il disegno si ferma.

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

/// Dove si trovano adesso sullo schermo le auto del cerchio. Non pubblica nulla: lo legge ogni fotogramma.
private final class CircleMotion {
    var angle = Glide<Int>(turns: true, far: 0.05)
    var rejoin = Glide<Int>(turns: true, far: 0.05)
    var ring = Glide<Int>(turns: false, far: 0.5)
    var label = Glide<Int>(turns: false, far: 0.5)
}

private struct GapCircle: View {
    /// Tutto ciò che può spostare qualcosa.
    private struct Aim: Equatable {
        let cars: [CircleCar]
        let picked: [Int]
        let size: CGSize
    }

    private struct Placed {
        let driver: Int
        let angle: Double
        let rejoin: Double?
        let ring: CGFloat
        let label: Double                       // opacità della sigla
    }

    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var motion = CircleMotion()
    @State private var still = false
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
                TimelineView(.animation(minimumInterval: Motion.frame, paused: still)) { tl in
                    let now: [Placed] = placed(tl.date)
                    Canvas { ctx, _ in draw(ctx, layout, now) }
                }
                if small {
                    footer.padding(.bottom, 4).allowsHitTesting(false)
                } else {
                    centre.frame(width: layout.radius * 1.3).allowsHitTesting(false)
                }
            }
            .onChange(of: aim(g.size), initial: true) { _, new in follow(new, layout) }
            .task(id: aim(g.size)) {
                still = false
                try? await Task.sleep(nanoseconds: UInt64(Glide<Int>.settle * 1_000_000_000))
                if !Task.isCancelled { still = true }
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

    private func aim(_ size: CGSize) -> Aim { Aim(cars: cars, picked: vm.selected.map { $0.driver_number }, size: size) }

    private func follow(_ a: Aim, _ l: CircleLayout) {
        let w: Double = ReplayModel.wall()
        let rate: Double = replay.clock.rate
        var angles: [Int: Double] = [:], exits: [Int: Double] = [:], levels: [Int: Double] = [:], shown: [Int: Double] = [:]
        for c in a.cars {
            angles[c.driver] = c.angle
            if let r = c.rejoin { exits[c.driver] = r }
        }
        // Prima i piloti scelti, poi in ordine di gara: chi non trova posto resta un punto senza sigla
        let picked: Set<Int> = Set(a.picked)
        let order: [CircleCar] = a.cars.filter { picked.contains($0.driver) } + a.cars.filter { !picked.contains($0.driver) }
        let rings: [Int?] = l.rings(order.map { $0.angle })
        for (c, r) in zip(order, rings) {
            let must: Bool = picked.contains(c.driver)
            levels[c.driver] = Double(r ?? (must ? l.levels - 1 : 0))
            shown[c.driver] = r != nil || must ? 1 : 0
        }
        motion.angle.aim(angles, at: w, rate: rate, jump: calm)
        motion.rejoin.aim(exits, at: w, rate: rate, jump: calm)
        motion.ring.aim(levels, at: w, rate: rate, jump: calm)
        motion.label.aim(shown, at: w, rate: rate, jump: calm)
    }

    /// Con il disegno fermo la data dell'orologio delle viste è vecchia: conta l'ora vera, se è più avanti.
    private func placed(_ date: Date) -> [Placed] {
        let w: Double = max(date.timeIntervalSince1970, ReplayModel.wall())
        return cars.map { c in
            Placed(driver: c.driver, angle: motion.angle.value(c.driver, at: w) ?? c.angle,
                   rejoin: c.rejoin.map { motion.rejoin.value(c.driver, at: w) ?? $0 },
                   ring: CGFloat(motion.ring.value(c.driver, at: w) ?? 0), label: motion.label.value(c.driver, at: w) ?? 0)
        }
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
                if hover == nil && vm.selected.allSatisfy({ $0.isGuest }) { Text("choose a driver to see the pit exit") }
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
        let near = placed(Date()).map { c -> (d: CGFloat, driver: Int) in
            let q = l.point(c.angle)
            return (hypot(q.x - p.x, q.y - p.y), c.driver)
        }
        guard let best = near.min(by: { $0.d < $1.d }), best.d < 22 else { return nil }
        return best.driver
    }

    // MARK: Disegno

    private func draw(_ ctx: GraphicsContext, _ l: CircleLayout, _ now: [Placed]) {
        let r = l.radius
        let ring = Path(ellipseIn: CGRect(x: l.centre.x - r, y: l.centre.y - r, width: 2 * r, height: 2 * r))
        ctx.stroke(ring, with: .color(.white.opacity(0.18)), lineWidth: 3)
        for c in now where !front(c.driver) { car(ctx, l, c) }
        for c in now where front(c.driver) {
            car(ctx, l, c)
        }
        var used: [CGPoint] = []
        for c in now where showsRejoin(c.driver) {
            guard let a = c.rejoin else { continue }
            // Due rientri vicini: la seconda sigla scivola verso il centro, senza scatti
            let p: CGPoint = l.point(a, out: -18)
            let near: CGFloat = used.map { min(max((40 - hypot($0.x - p.x, $0.y - p.y)) / 12, 0), 1) }.reduce(0, +)
            used.append(p)
            rejoin(ctx, l, c, a, depth: 18 + near * (13 + 15 * CGFloat(abs(sin(a * 2 * .pi)))))
        }
    }

    private func car(_ ctx: GraphicsContext, _ l: CircleLayout, _ c: Placed) {
        let color = replay.tint(c.driver, vm)
        let on = front(c.driver)
        let p = l.point(c.angle)
        let text = l.point(c.angle, out: 16 + c.ring * 13)
        let seen: Double = on ? 1 : min(max(c.label, 0), 1)
        var tick = Path()
        tick.move(to: p)
        tick.addLine(to: l.point(c.angle, out: 8 + c.ring * 13))
        ctx.stroke(tick, with: .color(color.opacity(0.5 * seen)), lineWidth: 1)
        let r: CGFloat = on ? 5.5 : 4
        let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.fill(dot, with: .color(color))
        if on { ctx.stroke(dot, with: .color(.white), lineWidth: 1.5) }
        guard seen > 0.02 else { return }
        // Sotto la sigla in primo piano un fondo: può coprirne un'altra
        if on { ctx.fill(Path(CGRect(x: text.x - 13, y: text.y - 6, width: 26, height: 12)), with: .color(Theme.panel)) }
        let t = Text(replay.label(c.driver)).font(.system(size: on ? 11 : 9, weight: on ? .bold : .medium))
        ctx.draw(t.foregroundStyle(color.opacity(seen)), at: text)
    }

    private func rejoin(_ ctx: GraphicsContext, _ l: CircleLayout, _ c: Placed, _ angle: Double, depth: CGFloat) {
        let color = replay.tint(c.driver, vm)
        let p = l.point(angle)
        let circle = Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
        ctx.stroke(circle, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
        let t = Text(replay.label(c.driver) + "*").font(.system(size: 10, weight: .semibold))
        let q = l.point(angle, out: -depth)
        ctx.fill(Path(CGRect(x: q.x - 14, y: q.y - 6, width: 28, height: 12)), with: .color(Theme.panel.opacity(0.85)))
        ctx.draw(t.foregroundStyle(color), at: q)
    }
}

private struct CircleLayout {
    let levels: Int                                             // sigle su più file, per non coprirsi
    let centre: CGPoint
    let radius: CGFloat

    init(size: CGSize) {
        centre = CGPoint(x: size.width / 2, y: size.height / 2)
        // In un pannello piccolo due file di sigle bastano: conta di più un cerchio largo
        let side: CGFloat = min(size.width, size.height)
        // e crescendo non si restringe mai
        radius = max(side / 2 - 66, min(side / 2 - 40, 120), 20)
        levels = side / 2 - radius >= 66 ? 4 : 2
    }

    /// 0 è in alto; chi è staccato sta in senso antiorario.
    func point(_ angle: Double, out: CGFloat = 0) -> CGPoint {
        let a = -Double.pi / 2 - angle * 2 * .pi
        return CGPoint(x: centre.x + (radius + out) * CGFloat(cos(a)), y: centre.y + (radius + out) * CGFloat(sin(a)))
    }

    /// Per ogni auto la prima fila in cui la sigla non tocca quelle già messe; nil se non c'è posto.
    func rings(_ angles: [Double]) -> [Int?] {
        var used: [CGPoint] = []
        return angles.map { a in
            for k in 0..<levels {
                let p = point(a, out: 16 + CGFloat(k) * 13)
                if !used.contains(where: { abs($0.x - p.x) < 25 && abs($0.y - p.y) < 11 }) {
                    used.append(p)
                    return k
                }
            }
            return nil
        }
    }
}
