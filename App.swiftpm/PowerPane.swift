import SwiftUI

// MARK: - Spinta a gas pieno contro velocità, dei giri a confronto

struct PowerPane: View {
    let cmp: Comparison
    let options: PaneOptions
    var still = false
    private var power: Bool { options.has("power") }

    var body: some View {
        let curves: [PowerCurve] = cmp.traces.map {
            PowerCurve.compute(time: $0.time, speed: $0.speed, throttle: $0.throttle, brake: $0.brake, full: Tune.fullThrottle)
        }
        VStack(spacing: 0) {
            if !still {
                ThinBar {
                    Button("Acceleration") { options.pick(nil, off: ["power"]) }.buttonStyle(BarButtonStyle(on: !power)).accessibilityIdentifier("power.accel")
                    Button("Net power per kg") { options.pick("power", off: []) }.buttonStyle(BarButtonStyle(on: power)).accessibilityIdentifier("power.kw")
                }
            }
            if curves.allSatisfy({ $0.bands.isEmpty }) {
                PaneNote(text: "Not enough full throttle in these laps.")
            } else {
                PowerPlot(cmp: cmp, curves: curves, power: power, still: still)
                PaneNote(text: "Estimated from speed, about 4 readings a second. Net push, not engine power: drag, slope, wind, tow, fuel load, active aero and Overtake Mode are inside it. "
                         + "Two laps by the same driver typically differ by 0.05 g, sometimes 0.2: smaller gaps prove nothing. "
                         + "The band is the middle half of the readings, not an error; below zero the car slows down at full throttle.")
            }
        }
        .accessibilityIdentifier("power")
    }
}

private struct PowerPlot: View {
    let cmp: Comparison
    let curves: [PowerCurve]
    let power: Bool
    let still: Bool
    @State private var speed: Double?

    private func value(_ b: PowerCurve.Band, _ g: Double) -> Double { power ? b.power(g) : g }
    private var unit: String { power ? "net power · kW/kg" : "acceleration · g" }

    var body: some View {
        let all: [PowerCurve.Band] = curves.flatMap { $0.bands }
        let lo: Double = min(all.map { value($0, $0.low) }.min() ?? 0, 0), hi: Double = max(all.map { value($0, $0.high) }.max() ?? 1, 0.1)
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
                    AxisSpots(axes: a, x: ("speed · km/h", .speed), y: (unit, power ? .netPower : .accel))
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
        for k in curves.indices.reversed() {
            let c: Color = cmp.traces[k].color
            // Una fascia vuota interrompe la linea: non si inventa ciò che manca
            for run in runs(curves[k].bands) {
                var area = Path(), line = Path()
                area.addLines(run.map { CGPoint(x: a.px($0.speed), y: a.py(value($0, $0.high))) }
                              + run.reversed().map { CGPoint(x: a.px($0.speed), y: a.py(value($0, $0.low))) })
                area.closeSubpath()
                line.addLines(run.map { CGPoint(x: a.px($0.speed), y: a.py(value($0, $0.median))) })
                ctx.fill(area, with: .color(c.opacity(0.13)))
                ctx.stroke(line, with: .color(c), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                for b in run {
                    let p = CGPoint(x: a.px(b.speed), y: a.py(value(b, b.median)))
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
            lines.append((String(format: "%@ %+.2f · %.1f s", cmp.traces[k].name, value(b, b.median), b.seconds), cmp.traces[k].color))
        }
        for (i, l) in lines.enumerated() {
            ctx.draw(Text(l.0).font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(l.1),
                     at: CGPoint(x: x, y: a.rect.minY + 10 + CGFloat(i) * 13), anchor: right ? .trailing : .leading)
        }
    }
}
