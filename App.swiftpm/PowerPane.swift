import SwiftUI

// MARK: - Spinta a gas pieno contro velocità, dei giri a confronto

// Un giro solo balla troppo: si aggiungono i giri simili dello stesso pilota.

/// I giri in più di ogni pilota a confronto, scaricati una volta.
@MainActor
final class PushStore: ObservableObject {
    static let shared = PushStore()
    static let extra = 2                                    // giri oltre a quello scelto
    static let near = 1.015                                 // entro l'1,5% dal tempo del giro scelto

    private struct Key: Hashable { let session: Int; let ref: LapRef }
    @Published private var ready: [Key: [PowerCurve.Run]] = [:]
    private var order: [Key] = []

    private func key(_ s: Session?, _ t: Trace) -> Key { Key(session: t.driverNumber < 0 ? 0 : s?.session_key ?? 0, ref: LapRef(driver: t.driverNumber, lap: t.lapNumber)) }

    func count(_ s: Session?, _ t: Trace) -> Int { 1 + (ready[key(s, t)]?.count ?? 0) }

    func curve(_ s: Session?, _ t: Trace) -> PowerCurve {
        let own = PowerCurve.Run(time: t.time, speed: t.speed, throttle: zip(t.throttle, t.missing).map { $1 ? 0 : $0 }, brake: t.brake)
        return PowerCurve.compute([own] + (ready[key(s, t)] ?? []), full: Tune.fullThrottle)
    }

    func load(_ vm: ViewModel, _ cmp: Comparison) async {
        guard let s = vm.session else { return }
        for t in cmp.traces {
            let k: Key = key(s, t)
            guard ready[k] == nil else { continue }
            let from = vm.source(t.driverNumber)
            let all: [Lap] = vm.lapsBy[t.driverNumber] ?? []
            let same: [Lap] = all.filter { l in
                l.lap_number != t.lapNumber && l.is_pit_out_lap != true && (l.lap_duration.map { $0 < t.lapTime * Self.near } ?? false)
            }.sorted { abs($0.lap_number - t.lapNumber) < abs($1.lap_number - t.lapNumber) }
            var runs: [PowerCurve.Run] = []
            for l in same.prefix(Self.extra) {
                guard let q = API.window(l) else { continue }
                let car: [CarSample]
                do { car = try await API.get("/car_data?session_key=\(from.session)&driver_number=\(from.driver)&\(q)") } catch { return }    // si riprova alla prossima apertura
                guard let r = Analyzer.raw(lap: l, car: car, loc: []) else { continue }
                runs.append(PowerCurve.Run(time: r.t, speed: r.speed, throttle: r.knownThrottle, brake: r.brake))
            }
            ready[k] = runs
            order.append(k)
            while order.count > 12 { ready[order.removeFirst()] = nil }
        }
    }
}

struct PowerPane: View {
    @ObservedObject var vm: ViewModel
    let cmp: Comparison
    var still = false
    @ObservedObject private var store = PushStore.shared

    var body: some View {
        let curves: [PowerCurve] = cmp.traces.map { store.curve(vm.session, $0) }
        VStack(spacing: 0) {
            if curves.allSatisfy({ $0.bands.isEmpty }) {
                PaneNote(text: "Not enough full throttle in these laps.")
            } else {
                PowerPlot(cmp: cmp, curves: curves, limits: vm.comparedYear == 2026, still: still)
                PaneNote(text: "Laps used: " + cmp.traces.map { "\($0.name) \(store.count(vm.session, $0))" }.joined(separator: ", ")
                         + ". Net push estimated from speed, not engine power: drag, slope, wind, tow, fuel, active aero and Overtake Mode are inside it. "
                         + "Two single laps by one driver can differ by 0.1 to 0.2 g: smaller gaps prove nothing. \(vm.comparedYear == 2026 ? "Dashed: FIA limit without Overtake Mode, 350 kW up to 290 km/h, nothing from 345. " : "")The band is the middle half of the readings.")
            }
        }
        .task(id: "\(vm.epoch)/" + cmp.traces.map { "\($0.driverNumber).\($0.lapNumber)" }.joined(separator: "/")) {
            if !still { await store.load(vm, cmp) }
        }
        .accessibilityIdentifier("power")
    }
}

private struct PowerPlot: View {
    let cmp: Comparison
    let curves: [PowerCurve]
    let limits: Bool                        // solo 2026: nel 2027 la regola cambia
    let still: Bool
    @State private var speed: Double?

    private let unit = "acceleration · g"

    var body: some View {
        let all: [PowerCurve.Band] = curves.flatMap { $0.bands }
        let lo: Double = min(all.map { $0.low }.min() ?? 0, 0), hi: Double = max(all.map { $0.high }.max() ?? 1, 0.1)
        let from: Double = (all.map { $0.speed }.min() ?? 100) - 10, to: Double = (all.map { $0.speed }.max() ?? 350) + 10
        let pad: Double = (hi - lo) * 0.06
        GeometryReader { g in
            let a = GraphAxes(size: g.size, x: from...to, y: (lo - pad)...(hi + pad))
            ZStack {
                Canvas { ctx, _ in draw(ctx, a) }
                if !still {
                    Canvas { ctx, size in readout(ctx, a, size) }
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let p) = phase { point(p, a) } else { speed = nil }
                        }
                        .gesture(DragGesture(minimumDistance: 0).onChanged { point($0.location, a) })
                    AxisSpots(axes: a, x: ("speed · km/h", .speed), y: (unit, .accel))
                }
            }
        }
        .frame(minHeight: 120, maxHeight: .infinity)
        .background(Theme.plot)
        .accessibilityLabel("Full throttle acceleration against speed")
        .accessibilityIdentifier("power.plot")
    }

    private func point(_ p: CGPoint, _ a: GraphAxes) {
        let v: Double = a.x.lowerBound + Double((p.x - a.rect.minX) / max(a.rect.width, 1)) * (a.x.upperBound - a.x.lowerBound)
        let near: Double? = curves.flatMap { $0.bands }.map { $0.speed }.min { abs($0 - v) < abs($1 - v) }
        if near != speed { speed = near }
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes) {
        a.draw(ctx, xTitle: "speed · km/h", yTitle: unit, xText: GraphAxes.plain, yText: { String(format: "%.1f", $0) })
        ctx.fill(Path(CGRect(x: a.rect.minX, y: a.py(0), width: a.rect.width, height: 1)), with: .color(.white.opacity(0.35)))
        if limits {
            // Art. C5.2.8, issue 21: 1800 - 5v kW sotto il tetto di 350, poi zero. Con Overtake Mode cala più tardi
            for (v, name) in [(290.0, "electric power fades"), (345.0, "ends")] where a.x.contains(v) {
                var p = Path()
                p.move(to: CGPoint(x: a.px(v), y: a.rect.minY))
                p.addLine(to: CGPoint(x: a.px(v), y: a.rect.maxY))
                ctx.stroke(p, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ctx.draw(Text(name).font(.system(size: 9)).foregroundStyle(Theme.dim), at: CGPoint(x: a.px(v) + 4, y: a.rect.maxY - 8), anchor: .leading)
            }
        }
        for k in curves.indices.reversed() {
            let c: Color = cmp.traces[k].color
            // Una fascia vuota interrompe la linea: non si inventa ciò che manca
            for run in runs(curves[k].bands) {
                var area = Path(), line = Path()
                area.addLines(run.map { CGPoint(x: a.px($0.speed), y: a.py($0.high)) }
                              + run.reversed().map { CGPoint(x: a.px($0.speed), y: a.py($0.low)) })
                area.closeSubpath()
                line.addLines(run.map { CGPoint(x: a.px($0.speed), y: a.py($0.median)) })
                ctx.fill(area, with: .color(c.opacity(0.13)))
                ctx.stroke(line, with: .color(c), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                for b in run {
                    let p = CGPoint(x: a.px(b.speed), y: a.py(b.median))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.2, y: p.y - 2.2, width: 4.4, height: 4.4)), with: .color(c))
                }
            }
        }
    }

    private func runs(_ b: [PowerCurve.Band]) -> [[PowerCurve.Band]] {
        var out: [[PowerCurve.Band]] = []
        for x in b {
            if let last = out.last?.last, x.speed - last.speed < PowerCurve.step * 1.5 { out[out.count - 1].append(x) } else { out.append([x]) }
        }
        return out
    }

    private func readout(_ ctx: GraphicsContext, _ a: GraphAxes, _ size: CGSize) {
        guard let v = speed else { return }
        ctx.fill(Path(CGRect(x: a.px(v), y: a.rect.minY, width: 1, height: a.rect.height)), with: .color(.white.opacity(0.5)))
        let right: Bool = a.px(v) > size.width * 0.6
        let x: CGFloat = a.px(v) + (right ? -8 : 8)
        var lines: [(String, Color)] = [(String(format: "%.0f–%.0f km/h", v - PowerCurve.step / 2, v + PowerCurve.step / 2), Theme.text)]
        for k in curves.indices {
            guard let b = curves[k].bands.first(where: { $0.speed == v }) else { continue }
            lines.append((String(format: "%@ %+.2f · %.1f s", cmp.traces[k].name, b.median, b.seconds), cmp.traces[k].color))
        }
        for (i, l) in lines.enumerated() {
            ctx.draw(Text(l.0).font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(l.1),
                     at: CGPoint(x: x, y: a.rect.minY + 10 + CGFloat(i) * 13), anchor: right ? .trailing : .leading)
        }
    }
}
