import SwiftUI

// MARK: - Assi comuni ai grafici X/Y

struct GraphAxes {
    let rect: CGRect
    let x: ClosedRange<Double>
    let y: ClosedRange<Double>
    var flipped = false                 // valori grandi in basso (distacchi)

    init(size: CGSize, x: ClosedRange<Double>, y: ClosedRange<Double>, flipped: Bool = false) {
        rect = CGRect(x: 46, y: 18, width: max(size.width - 54, 1), height: max(size.height - 38, 1))
        self.x = x
        self.y = y
        self.flipped = flipped
    }

    func px(_ v: Double) -> CGFloat { rect.minX + CGFloat((v - x.lowerBound) / max(x.upperBound - x.lowerBound, 1e-9)) * rect.width }

    func py(_ v: Double) -> CGFloat {
        let t = CGFloat((v - y.lowerBound) / max(y.upperBound - y.lowerBound, 1e-9)) * rect.height
        return flipped ? rect.minY + t : rect.maxY - t
    }

    func value(_ p: CGPoint) -> Double {
        x.lowerBound + Double((p.x - rect.minX) / rect.width) * (x.upperBound - x.lowerBound)
    }

    func draw(_ ctx: GraphicsContext, xTitle: String, yTitle: String, xText: (Double) -> String, yText: (Double) -> String) {
        for v in PlotMath.ticks(x.lowerBound, x.upperBound, count: max(2, Int(rect.width / 60))) {
            line(ctx, CGPoint(x: px(v), y: rect.minY), CGPoint(x: px(v), y: rect.maxY))
            ctx.draw(label(xText(v)), at: CGPoint(x: px(v), y: rect.maxY + 9))
        }
        for v in PlotMath.ticks(y.lowerBound, y.upperBound, count: max(2, Int(rect.height / 34))) {
            line(ctx, CGPoint(x: rect.minX, y: py(v)), CGPoint(x: rect.maxX, y: py(v)))
            ctx.draw(label(yText(v)), at: CGPoint(x: rect.minX - 4, y: py(v)), anchor: .trailing)
        }
        ctx.draw(label(yTitle), at: CGPoint(x: 4, y: 8), anchor: .leading)
        ctx.draw(label(xTitle), at: CGPoint(x: rect.maxX, y: rect.maxY - 7), anchor: .trailing)
    }

    /// Interi dove basta, un decimale dove il passo è più fitto: due tacche non hanno mai lo stesso testo.
    static func plain(_ v: Double) -> String {
        if abs(v) < 1e-9 { return "0" }
        return String(format: abs(v - v.rounded()) < 1e-6 ? "%.0f" : "%.1f", v)
    }

    private func label(_ s: String) -> Text { Text(s).font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary) }

    private func line(_ ctx: GraphicsContext, _ a: CGPoint, _ b: CGPoint) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        ctx.stroke(p, with: .color(Theme.grid), lineWidth: 1)
    }
}

// MARK: - Linee giro per giro: tempi e distacchi

struct LapSeries: Identifiable {
    struct Point {
        let lap: Int
        let value: Double
        var dot: Color?                 // colore della gomma
        var note = ""
        var faded = false               // giro che non conta per il passo
    }

    let id: Int                         // numero del pilota
    let name: String
    let color: Color
    let strong: Bool                    // a confronto: gli altri restano sullo sfondo
    let points: [Point]
}

struct LapGraph: View {
    let series: [LapSeries]
    let laps: ClosedRange<Double>
    let values: ClosedRange<Double>
    let title: String
    var flipped = false
    var joined = true
    var phases: [NeutralPhase] = []
    let format: (Double) -> String
    let onPick: (Int, Int) -> Void      // pilota, giro

    var body: some View {
        GeometryReader { g in
            let axes = GraphAxes(size: g.size, x: laps, y: values, flipped: flipped)
            ZStack {
                Canvas { ctx, _ in draw(ctx, axes) }
                LapHover(series: series, axes: axes, format: format, onPick: onPick)
            }
        }
        .background(Theme.plot)
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes) {
        for p in phases {
            let x0 = a.px(Double(p.first) - 0.5), x1 = a.px(Double(p.last) + 0.5)
            let color: Color = p.kind == .red ? .red : .yellow
            ctx.fill(Path(CGRect(x: x0, y: a.rect.minY, width: max(x1 - x0, 2), height: a.rect.height)), with: .color(color.opacity(0.13)))
            ctx.draw(Text(p.kind.rawValue).font(.system(size: 9, weight: .semibold)).foregroundStyle(color), at: CGPoint(x: x0 + 2, y: a.rect.minY + 6), anchor: .leading)
        }
        a.draw(ctx, xTitle: "giro", yTitle: title, xText: { String(format: "%.0f", $0) }, yText: format)
        var inside = ctx
        inside.clip(to: Path(a.rect.insetBy(dx: -4, dy: -1)))
        for s in series.filter({ !$0.strong }) + series.filter({ $0.strong }) {
            var path = Path()
            var last: Int?
            for p in s.points {
                let q = CGPoint(x: a.px(Double(p.lap)), y: a.py(p.value))
                // Un giro senza dato è un vuoto, non una linea dritta
                if joined, last == p.lap - 1 { path.addLine(to: q) } else { path.move(to: q) }
                last = p.lap
            }
            if joined { inside.stroke(path, with: .color(s.color.opacity(s.strong ? 1 : 0.28)), lineWidth: s.strong ? 1.4 : 0.8) }
            guard s.strong else { continue }
            for p in s.points {
                let q = CGPoint(x: a.px(Double(p.lap)), y: a.py(p.value))
                let r = CGRect(x: q.x - 2.5, y: q.y - 2.5, width: 5, height: 5)
                if let d = p.dot { inside.fill(Path(ellipseIn: r), with: .color(d.opacity(p.faded ? 0.35 : 1))) }
            }
            if let e = s.points.last {
                inside.draw(Text(s.name).font(.system(size: 9, weight: .bold)).foregroundStyle(s.color),
                            at: CGPoint(x: min(a.px(Double(e.lap)) + 4, a.rect.maxX - 22), y: a.py(e.value) - 7), anchor: .leading)
            }
        }
    }
}

/// Il puntatore sta in una vista sua: muoverlo non ridisegna le linee.
private struct LapHover: View {
    let series: [LapSeries]
    let axes: GraphAxes
    let format: (Double) -> String
    let onPick: (Int, Int) -> Void
    @State private var hover: (series: Int, point: Int)?

    var body: some View {
        Canvas { ctx, _ in drawHover(ctx, axes) }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { set(nearest(p, axes)) } else { set(nil) }
            }
            .gesture(SpatialTapGesture().onEnded { t in
                guard let n = nearest(t.location, axes) else { return }
                set(n)
                onPick(series[n.series].id, series[n.series].points[n.point].lap)
            })
    }

    private func set(_ n: (series: Int, point: Int)?) {
        if n?.series != hover?.series || n?.point != hover?.point { hover = n }
    }

    private func drawHover(_ ctx: GraphicsContext, _ a: GraphAxes) {
        guard let h = hover, series.indices.contains(h.series), series[h.series].points.indices.contains(h.point) else { return }
        let s = series[h.series], p = s.points[h.point]
        let q = CGPoint(x: a.px(Double(p.lap)), y: a.py(p.value))
        ctx.stroke(Path(ellipseIn: CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10)), with: .color(.white), lineWidth: 1.2)
        let text = "\(s.name) · giro \(p.lap) · \(format(p.value))" + (p.note.isEmpty ? "" : " · \(p.note)")
        ctx.draw(Text(text).font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(s.color),
                 at: CGPoint(x: a.rect.maxX, y: 8), anchor: .trailing)
    }

    private func nearest(_ p: CGPoint, _ a: GraphAxes) -> (series: Int, point: Int)? {
        var best: (Int, Int)?
        var bestD = CGFloat(30 * 30)
        for (i, s) in series.enumerated() {
            for (k, v) in s.points.enumerated() {
                let dx = a.px(Double(v.lap)) - p.x, dy = a.py(v.value) - p.y
                let d = (dx * dx + dy * dy) * (s.strong ? 1 : 3)
                if d < bestD { (bestD, best) = (d, (i, k)) }
            }
        }
        return best.map { (series: $0.0, point: $0.1) }
    }
}

/// Tempi di tutti i giri: i piloti a confronto in evidenza, la gomma nel punto.
struct LapTimesPlot: View {
    @ObservedObject var vm: ViewModel

    var body: some View {
        let list = vm.drivers.map { d in series(d) }.filter { !$0.points.isEmpty }
        let shown = list.contains { $0.strong } ? list.filter { $0.strong } : list
        // Uscite dai box e giri lenti escono dal riquadro: la scala serve al passo
        let times = shown.flatMap { $0.points }.filter { !$0.faded }.map { $0.value }.sorted()
        if let lo = times.first {
            let median = times[times.count / 2]
            let hi = min(times[times.count - 1], median * Tune.outlier)
            let pad = max((hi - lo) * 0.06, 0.1)
            let last = shown.compactMap { $0.points.last?.lap }.max() ?? 1
            LapGraph(series: vm.isRace ? list : shown, laps: 0...Double(last + 1), values: (lo - pad)...(hi + pad), title: "tempo sul giro",
                     joined: vm.isRace, phases: vm.phases, format: fmtLap) { driver, lap in pick(driver, lap) }
        } else {
            Text("Nessun giro con un tempo.").font(Theme.body).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func series(_ d: Driver) -> LapSeries {
        LapSeries(id: d.driver_number, name: d.label, color: vm.color(for: d), strong: vm.selected.contains(d),
                  points: (vm.lapsBy[d.driver_number] ?? []).compactMap { l in
            guard let t = l.lap_duration else { return nil }
            let c = vm.compound(lap: l.lap_number, of: d)
            let out = l.is_pit_out_lap == true, gone = vm.isDeleted(l, d)
            return .init(lap: l.lap_number, value: t, dot: c.map { compoundColor($0) } ?? .gray,
                         note: [c.map { normCompound($0).lowercased() }, out ? "uscita dai box" : nil, gone ? "cancellato" : nil].compactMap { $0 }.joined(separator: ", "),
                         faded: out || gone)
        })
    }

    private func pick(_ driver: Int, _ lap: Int) {
        guard let d = vm.drivers.first(where: { $0.driver_number == driver }) else { return }
        if !vm.selected.contains(d) { vm.toggle(d) }
        if vm.selected.contains(d) { vm.chooseLap(d, lap) }
    }
}

/// Distacchi di gara giro per giro, dal primo o dal pilota di riferimento.
struct GapsPlot: View {
    @ObservedObject var vm: ViewModel
    let fromReference: Bool

    var body: some View {
        let ref = fromReference ? vm.selected.first : nil
        let gaps = ref.map { RaceGaps.relative(vm.gaps, to: $0.driver_number) } ?? vm.gaps
        let list = vm.drivers.map { d in series(d, gaps[d.driver_number] ?? []) }.filter { !$0.points.isEmpty }
        let shown = (list.contains { $0.strong } ? list.filter { $0.strong } : list).flatMap { $0.points }.map { $0.value }.sorted()
        // Un doppiato o una sosta lunga non devono schiacciare tutto il resto
        let hi = max(shown.isEmpty ? 0 : shown[Int(Double(shown.count - 1) * 0.97)], 5) * 1.12
        let lo = ref == nil ? -1 : min(shown.isEmpty ? 0 : shown[Int(Double(shown.count - 1) * 0.03)], -5) * 1.12
        let last = vm.gaps.values.compactMap { $0.last?.lap }.max() ?? 1
        LapGraph(series: list, laps: 0...Double(last + 1), values: lo...hi,
                 title: "secondi da " + (ref?.label ?? "chi è primo"), flipped: true, phases: vm.phases,
                 format: { abs($0) < 1e-9 ? "0" : String(format: "%+.1f", $0) }) { driver, lap in
            guard let d = vm.drivers.first(where: { $0.driver_number == driver }) else { return }
            if !vm.selected.contains(d) { vm.toggle(d) }
            if vm.selected.contains(d), vm.lap(lap, of: d) != nil { vm.chooseLap(d, lap) }
        }
    }

    private func series(_ d: Driver, _ g: [GapPoint]) -> LapSeries {
        LapSeries(id: d.driver_number, name: d.label, color: vm.color(for: d), strong: vm.selected.contains(d), points: g.map { p in
            let c = vm.compound(lap: p.lap, of: d)
            return .init(lap: p.lap, value: p.gap, dot: c.map { compoundColor($0) },
                         note: "P\(p.position)" + (c.map { ", " + normCompound($0).lowercased() } ?? ""))
        })
    }
}

// MARK: - Un canale contro l'altro

struct ScatterPlot: View {
    let cmp: Comparison
    let x: Channel
    let y: Channel
    let cursor: CursorModel
    @ObservedObject var focus: FocusModel

    var body: some View {
        let xs = cmp.traces.map { x.values($0) }, ys = cmp.traces.map { y.values($0) }
        GeometryReader { g in
            let a = GraphAxes(size: g.size, x: x.domain(cmp.traces), y: y.domain(cmp.traces))
            ZStack {
                Canvas { ctx, _ in draw(ctx, a, xs, ys) }
                Marker(cmp: cmp, axes: a, xs: xs, ys: ys, cursor: cursor)
            }
            .contentShape(Rectangle())
            .onContinuousHover { if case .active(let p) = $0 { pick(p, a, xs, ys) } }
            .gesture(DragGesture(minimumDistance: 0).onChanged { pick($0.location, a, xs, ys) })
        }
        .background(Theme.plot)
    }

    private var visible: ClosedRange<Int> {
        guard let r = focus.range else { return 0...(cmp.grid.count - 1) }
        let lo = cmp.index(at: r.lowerBound)
        return lo...max(cmp.index(at: r.upperBound), lo)
    }

    private func title(_ c: Channel) -> String { c.unit.isEmpty ? c.title : "\(c.title) · \(c.unit)" }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes, _ xs: [[Double]], _ ys: [[Double]]) {
        a.draw(ctx, xTitle: title(x), yTitle: title(y), xText: GraphAxes.plain, yText: GraphAxes.plain)
        let seen = visible
        for k in cmp.traces.indices.reversed() {
            var dots = Path()
            for i in seen {
                dots.addEllipse(in: CGRect(x: a.px(xs[k][i]) - 1.5, y: a.py(ys[k][i]) - 1.5, width: 3, height: 3))
            }
            ctx.fill(dots, with: .color(cmp.traces[k].color.opacity(0.8)))
        }
    }

    /// Il puntatore porta il cursore comune sul punto più vicino: si vede dove, sulla pista e sulle tracce.
    private func pick(_ p: CGPoint, _ a: GraphAxes, _ xs: [[Double]], _ ys: [[Double]]) {
        var best: Int?
        var bestD = CGFloat(20 * 20)
        for k in xs.indices {
            for i in visible {
                let dx = a.px(xs[k][i]) - p.x, dy = a.py(ys[k][i]) - p.y
                if dx * dx + dy * dy < bestD { (bestD, best) = (dx * dx + dy * dy, i) }
            }
        }
        if let best { cursor.value = cmp.grid[best] }
    }

    private struct Marker: View {
        let cmp: Comparison
        let axes: GraphAxes
        let xs: [[Double]]
        let ys: [[Double]]
        @ObservedObject var cursor: CursorModel

        var body: some View {
            Canvas { ctx, _ in
                guard let d = cursor.value else { return }
                let i = cmp.index(at: d)
                for k in cmp.traces.indices.reversed() {
                    let r = CGRect(x: axes.px(xs[k][i]) - 4.5, y: axes.py(ys[k][i]) - 4.5, width: 9, height: 9)
                    ctx.fill(Path(ellipseIn: r), with: .color(cmp.traces[k].color))
                    ctx.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 1.2)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Quanto tempo a ogni valore

struct HistogramPlot: View {
    let cmp: Comparison
    let channel: Channel
    @ObservedObject var focus: FocusModel

    private var bins: Int { channel == .gear ? 9 : 24 }

    var body: some View {
        let r = focus.range ?? 0...cmp.length
        let lo = cmp.index(at: r.lowerBound), hi = max(cmp.index(at: r.upperBound), lo)
        let domain = channel == .throttle || channel == .brake ? 0...100 : channel.domain(cmp.traces)
        let bars = cmp.traces.map {
            ChannelMath.histogram(Array(channel.values($0)[lo...hi]), time: Array($0.time[lo...hi]), range: domain, bins: bins)
        }
        let top = max(bars.flatMap { $0 }.max() ?? 1, 1) * 1.08
        Canvas { ctx, size in
            let a = GraphAxes(size: size, x: domain, y: 0...top)
            a.draw(ctx, xTitle: channel.unit.isEmpty ? channel.title : "\(channel.title) · \(channel.unit)", yTitle: "% del tempo",
                   xText: GraphAxes.plain, yText: GraphAxes.plain)
            let width = (domain.upperBound - domain.lowerBound) / Double(bins)
            for k in bars.indices.reversed() where !bars[k].isEmpty {
                var p = Path()
                p.move(to: CGPoint(x: a.px(domain.lowerBound), y: a.py(0)))
                for (i, v) in bars[k].enumerated() {
                    p.addLine(to: CGPoint(x: a.px(domain.lowerBound + Double(i) * width), y: a.py(v)))
                    p.addLine(to: CGPoint(x: a.px(domain.lowerBound + Double(i + 1) * width), y: a.py(v)))
                }
                p.addLine(to: CGPoint(x: a.px(domain.upperBound), y: a.py(0)))
                ctx.fill(p, with: .color(cmp.traces[k].color.opacity(0.12)))
                ctx.stroke(p, with: .color(cmp.traces[k].color), lineWidth: 1.3)
            }
        }
        .background(Theme.plot)
        .accessibilityLabel("Distribuzione di \(channel.title)")
    }
}
