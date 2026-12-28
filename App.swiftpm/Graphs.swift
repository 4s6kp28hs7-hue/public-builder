import SwiftUI

// MARK: - Assi comuni ai grafici X/Y

struct GraphAxes {
    let rect: CGRect
    let x: ClosedRange<Double>
    let y: ClosedRange<Double>
    var flipped = false                 // valori grandi in basso (distacchi)

    /// `right`: spazio a destra, per i nomi in fondo alle linee.
    init(size: CGSize, x: ClosedRange<Double>, y: ClosedRange<Double>, flipped: Bool = false, right: CGFloat = 8) {
        rect = CGRect(x: 46, y: 18, width: max(size.width - 46 - right, 1), height: max(size.height - 48, 1))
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
        for v in PlotMath.ticks(x.lowerBound, x.upperBound, count: max(2, Int(rect.width / 80))) {
            line(ctx, CGPoint(x: px(v), y: rect.minY), CGPoint(x: px(v), y: rect.maxY))
            ctx.draw(label(xText(v)), at: CGPoint(x: px(v), y: rect.maxY + 9))
        }
        for v in PlotMath.ticks(y.lowerBound, y.upperBound, count: max(2, Int(rect.height / 56))) {
            line(ctx, CGPoint(x: rect.minX, y: py(v)), CGPoint(x: rect.maxX, y: py(v)))
            ctx.draw(label(yText(v)), at: CGPoint(x: rect.minX - 4, y: py(v)), anchor: .trailing)
        }
        ctx.draw(name(yTitle), at: CGPoint(x: 4, y: 8), anchor: .leading)
        // Sotto i numeri dell'asse: dentro il grafico copriva i dati
        ctx.draw(name(xTitle), at: CGPoint(x: rect.maxX, y: rect.maxY + 21), anchor: .trailing)
    }

    /// Interi dove basta, un decimale dove il passo è più fitto: due tacche non hanno mai lo stesso testo.
    static func plain(_ v: Double) -> String {
        if abs(v) < 1e-9 { return "0" }
        return String(format: abs(v - v.rounded()) < 1e-6 ? "%.0f" : "%.1f", v)
    }

    private func name(_ s: String) -> Text { Text(s).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.dim) }

    private func label(_ s: String) -> Text { Text(s).font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.dim) }

    private func line(_ ctx: GraphicsContext, _ a: CGPoint, _ b: CGPoint) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        ctx.stroke(p, with: .color(Theme.grid), lineWidth: 1)
    }
}

extension GraphicsContext {
    /// Il nome in fondo a ogni linea, senza che uno copra l'altro.
    func lineLabels(_ list: [(text: String, color: Color, x: Double, y: Double)], bottom: CGFloat) {
        let ys = PlotMath.unstack(list.map { ($0.x, $0.y) }, width: 34, height: 10)
        // Spostata di oltre due righe non si capisce più di chi è; sotto l'asse coprirebbe i numeri
        for (l, y) in zip(list, ys) where y - l.y <= 22 && y <= Double(bottom) {
            draw(Text(l.text).font(.system(size: 9, weight: .bold)).foregroundStyle(l.color), at: CGPoint(x: l.x + 4, y: y), anchor: .leading)
        }
    }
}

/// Zone cliccabili sui titoli degli assi: un clic spiega la grandezza.
struct AxisSpots: View {
    let axes: GraphAxes
    var x: (text: String, term: Term)?
    var y: (text: String, term: Term)?

    var body: some View {
        ZStack {
            if let y {
                let spot = TermSpot(text: y.text, term: y.term, size: 10)
                spot.position(x: 1 + spot.width / 2, y: 8)
            }
            if let x {
                let spot = TermSpot(text: x.text, term: x.term, size: 10)
                spot.position(x: axes.rect.maxX - spot.width / 2, y: axes.rect.maxY + 20)
            }
        }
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

    /// L'inizio di uno stint: il via o il giro di ripartenza dopo una sosta.
    struct Stop {
        let lap: Int
        let tyre: String?
    }

    let id: Int                         // numero del pilota
    let name: String
    let color: Color
    let strong: Bool                    // a confronto: gli altri restano sullo sfondo
    let points: [Point]
    var stops: [Stop] = []

    @MainActor
    static func stops(_ vm: ViewModel, _ d: Driver) -> [Stop] {
        guard vm.isRace else { return [] }
        return vm.stints.filter { $0.driver_number == d.driver_number }
            .sorted { ($0.lap_start ?? 1) < ($1.lap_start ?? 1) }
            .map { Stop(lap: $0.lap_start ?? 1, tyre: $0.compound) }
    }
}

struct LapGraph: View {
    let series: [LapSeries]
    let laps: ClosedRange<Double>
    let values: ClosedRange<Double>
    let title: String
    let term: Term
    var flipped = false
    var joined = true
    var phases: [NeutralPhase] = []
    var still = false                   // per le immagini: senza puntatore
    let cursor: LapCursor               // il giro sotto il puntatore, comune a tutti i grafici della gara
    let format: (Double) -> String
    let onPick: (Int, Int) -> Void      // pilota, giro

    var body: some View {
        GeometryReader { g in
            let axes = GraphAxes(size: g.size, x: laps, y: values, flipped: flipped, right: series.contains { $0.strong } ? 34 : 8)
            ZStack {
                Canvas { ctx, _ in draw(ctx, axes) }
                if !still {
                    LapHover(series: series, axes: axes, format: format, cursor: cursor, onPick: onPick)
                    AxisSpots(axes: axes, x: ("lap", .lapTime), y: (title, term))
                }
            }
        }
        .background(Theme.plot)
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes) {
        for p in phases { band(ctx, a, p) }
        a.draw(ctx, xTitle: "lap", yTitle: title, xText: { String(format: "%.0f", $0) }, yText: format)
        var inside = ctx
        inside.clip(to: Path(a.rect.insetBy(dx: -4, dy: -1)))
        for s in series.filter({ !$0.strong }) + series.filter({ $0.strong }) { line(inside, a, s) }
        let strong: [LapSeries] = series.filter { $0.strong }
        for (row, s) in strong.enumerated() { stops(inside, a, s, row: row) }
        names(ctx, a, strong)
    }

    private func band(_ ctx: GraphicsContext, _ a: GraphAxes, _ p: NeutralPhase) {
        let x0: CGFloat = a.px(Double(p.first) - 0.5), x1: CGFloat = a.px(Double(p.last) + 0.5)
        let color: Color = p.kind == .red ? .red : .yellow
        ctx.fill(Path(CGRect(x: x0, y: a.rect.minY, width: max(x1 - x0, 2), height: a.rect.height)), with: .color(color.opacity(0.13)))
        ctx.draw(Text(p.kind.title).font(.system(size: 9, weight: .semibold)).foregroundStyle(color),
                 at: CGPoint(x: x0 + 2, y: a.rect.minY + 6), anchor: .leading)
    }

    private func line(_ ctx: GraphicsContext, _ a: GraphAxes, _ s: LapSeries) {
        // Un giro senza dato o fuori scala (sosta, safety car) è un vuoto, non una linea che schizza via
        let seen: [LapSeries.Point] = s.points.filter { values.contains($0.value) }
        if joined {
            var path = Path()
            var last: Int?
            for p in seen {
                let q = CGPoint(x: a.px(Double(p.lap)), y: a.py(p.value))
                if last == p.lap - 1 { path.addLine(to: q) } else { path.move(to: q) }
                last = p.lap
            }
            ctx.stroke(path, with: .color(s.strong ? s.color : .white.opacity(0.14)), lineWidth: s.strong ? 1.4 : 0.8)
        }
        guard s.strong else { return }
        for p in seen {
            guard let d = p.dot else { continue }
            let q = CGPoint(x: a.px(Double(p.lap)), y: a.py(p.value))
            // In gara la linea è il pilota e la gomma sta nella striscia in basso; senza linea la gomma torna nel punto
            let r: CGFloat = joined ? 1.5 : 2.5
            ctx.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)),
                     with: .color((joined ? s.color : d).opacity(p.faded ? 0.35 : 1)))
        }
        // Un anello all'ultimo giro prima di ogni sosta: è lì che la linea dei distacchi scatta
        guard joined else { return }
        for stop in s.stops.dropFirst() {
            guard let p = seen.last(where: { $0.lap <= stop.lap - 1 }), p.lap >= stop.lap - 2 else { continue }
            let q = CGPoint(x: a.px(Double(p.lap)), y: a.py(p.value))
            let ring = Path(ellipseIn: CGRect(x: q.x - 3.5, y: q.y - 3.5, width: 7, height: 7))
            ctx.fill(ring, with: .color(Theme.plot))
            ctx.stroke(ring, with: .color(s.color), lineWidth: 1.5)
        }
    }

    /// Una riga per pilota in basso: trattino del suo colore a ogni stint, lettera della gomma e striscia fino alla sosta.
    private func stops(_ ctx: GraphicsContext, _ a: GraphAxes, _ s: LapSeries, row: Int) {
        let y: CGFloat = a.rect.maxY - 6 - CGFloat(row) * 11
        for (i, p) in s.stops.enumerated() {
            let x: CGFloat = a.px(Double(p.lap) - 0.5)
            let next: Int = i + 1 < s.stops.count ? s.stops[i + 1].lap : (s.points.last?.lap ?? p.lap) + 1
            let end: CGFloat = a.px(Double(next) - 0.5)
            ctx.fill(Path(CGRect(x: x + 13, y: y - 1.5, width: max(end - x - 16, 0), height: 3)), with: .color(compoundColor(p.tyre).opacity(0.65)))
            ctx.fill(Path(CGRect(x: x - 1, y: y - 5, width: 2, height: 10)), with: .color(s.color))
            ctx.draw(Text(String(normCompound(p.tyre).prefix(1))).font(.system(size: 9, weight: .bold)).foregroundStyle(compoundColor(p.tyre)),
                     at: CGPoint(x: x + 3, y: y), anchor: .leading)
        }
    }

    /// I nomi stanno nel margine a destra e si scostano tra loro: sopra i punti li coprivano.
    private func names(_ ctx: GraphicsContext, _ a: GraphAxes, _ strong: [LapSeries]) {
        var list: [(name: String, color: Color, y: CGFloat)] = strong.compactMap { s in
            s.points.last { values.contains($0.value) }.map { (name: s.name, color: s.color, y: a.py($0.value)) }
        }
        list.sort { $0.y < $1.y }
        for i in list.indices.dropFirst() { list[i].y = max(list[i].y, list[i - 1].y + 11) }
        let over: CGFloat = max((list.last?.y ?? 0) - a.rect.maxY, 0)
        for n in list {
            ctx.draw(Text(n.name).font(.system(size: 9, weight: .bold)).foregroundStyle(n.color),
                     at: CGPoint(x: a.rect.maxX + 6, y: n.y - over), anchor: .leading)
        }
    }
}

/// Il puntatore sta in una vista sua: muoverlo non ridisegna le linee.
private struct LapHover: View {
    let series: [LapSeries]
    let axes: GraphAxes
    let format: (Double) -> String
    @ObservedObject var cursor: LapCursor
    let onPick: (Int, Int) -> Void
    @State private var hover: (series: Int, point: Int)?

    var body: some View {
        Canvas { ctx, _ in drawHover(ctx, axes) }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase {
                    set(nearest(p, axes))
                    point(axes.rect.insetBy(dx: -6, dy: 0).contains(p) ? lap(p) : nil)
                } else {
                    set(nil)
                    point(nil)
                }
            }
            .gesture(SpatialTapGesture().onEnded { t in
                guard let n = nearest(t.location, axes) else { return }
                set(n)
                onPick(series[n.series].id, series[n.series].points[n.point].lap)
            })
            .onDisappear { point(nil) }
    }

    private func set(_ n: (series: Int, point: Int)?) {
        if n?.series != hover?.series || n?.point != hover?.point { hover = n }
    }

    private func point(_ lap: Int?) { if cursor.lap != lap { cursor.lap = lap } }

    private func lap(_ p: CGPoint) -> Int? {
        let x0 = axes.px(0), width = axes.px(1) - axes.px(0)
        guard width > 0 else { return nil }
        let n = Int(((p.x - x0) / width).rounded())
        return n >= 1 && axes.x.contains(Double(n)) ? n : nil
    }

    /// La linea del giro, uguale in ogni grafico della gara, con un punto su ogni pilota a confronto.
    private func drawLap(_ ctx: GraphicsContext, _ a: GraphAxes) {
        guard let n = cursor.lap, a.x.contains(Double(n)) else { return }
        ctx.fill(Path(CGRect(x: a.px(Double(n)) - 0.5, y: a.rect.minY, width: 1, height: a.rect.height)), with: .color(.white.opacity(0.75)))
        for s in series where s.strong {
            guard let p = s.points.first(where: { $0.lap == n }), a.y.contains(p.value) else { continue }
            let q = CGPoint(x: a.px(Double(n)), y: a.py(p.value))
            ctx.fill(Path(ellipseIn: CGRect(x: q.x - 3.5, y: q.y - 3.5, width: 7, height: 7)), with: .color(s.color))
        }
    }

    private func drawHover(_ ctx: GraphicsContext, _ a: GraphAxes) {
        drawLap(ctx, a)
        guard let h = hover, series.indices.contains(h.series), series[h.series].points.indices.contains(h.point) else { return }
        let s = series[h.series], p = s.points[h.point]
        let q = CGPoint(x: a.px(Double(p.lap)), y: a.py(p.value))
        ctx.stroke(Path(ellipseIn: CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10)), with: .color(.white), lineWidth: 1.2)
        let text = "\(s.name) · L\(p.lap) · \(format(p.value))" + (p.note.isEmpty ? "" : " · \(p.note)")
        ctx.draw(Text(text).font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(s.color),
                 at: CGPoint(x: a.rect.maxX, y: 8), anchor: .trailing)
    }

    private func nearest(_ p: CGPoint, _ a: GraphAxes) -> (series: Int, point: Int)? {
        var best: (Int, Int)?
        var bestD = CGFloat(30 * 30)
        for (i, s) in series.enumerated() {
            for (k, v) in s.points.enumerated() where a.y.contains(v.value) {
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
    var still = false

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
            LapGraph(series: vm.isRace ? list : shown, laps: 0...Double(last + 1), values: (lo - pad)...(hi + pad), title: "lap time",
                     term: .lapTime, joined: vm.isRace, phases: vm.phases, still: still, cursor: vm.lapCursor, format: fmtLap) { driver, lap in pick(driver, lap) }
        } else {
            Text("No laps with a time.").font(Theme.body).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func series(_ d: Driver) -> LapSeries {
        LapSeries(id: d.driver_number, name: d.label, color: vm.color(for: d), strong: vm.selected.contains(d),
                  points: (vm.lapsBy[d.driver_number] ?? []).compactMap { l in
            guard let t = l.lap_duration else { return nil }
            let c = vm.compound(lap: l.lap_number, of: d)
            let out = l.is_pit_out_lap == true, gone = vm.isDeleted(l, d)
            return .init(lap: l.lap_number, value: t, dot: c.map { compoundColor($0) } ?? .gray,
                         note: [c.map { normCompound($0).lowercased() }, out ? "out lap" : nil, gone ? "deleted" : nil].compactMap { $0 }.joined(separator: ", "),
                         faded: out || gone)
        }, stops: LapSeries.stops(vm, d))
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
    var still = false

    var body: some View {
        let ref = fromReference ? vm.selected.first { !$0.isGuest } : nil
        let gaps = ref.map { RaceGaps.relative(vm.gaps, to: $0.driver_number) } ?? vm.gaps
        let list = vm.drivers.map { d in series(d, gaps[d.driver_number] ?? []) }.filter { !$0.points.isEmpty }
        let shown = (list.contains { $0.strong } ? list.filter { $0.strong } : list).flatMap { $0.points }.map { $0.value }.sorted()
        // Un doppiato o una sosta lunga non devono schiacciare tutto il resto
        let hi = max(shown.isEmpty ? 0 : shown[Int(Double(shown.count - 1) * 0.97)], 5) * 1.12
        let lo = ref == nil ? -1 : min(shown.isEmpty ? 0 : shown[Int(Double(shown.count - 1) * 0.03)], -5) * 1.12
        let last = vm.gaps.values.compactMap { $0.last?.lap }.max() ?? 1
        LapGraph(series: list, laps: 0...Double(last + 1), values: lo...hi,
                 title: "seconds to " + (ref?.label ?? "the leader"), term: .raceGap, flipped: true, phases: vm.phases, still: still, cursor: vm.lapCursor,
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
        }, stops: LapSeries.stops(vm, d))
    }
}

// MARK: - Un canale contro l'altro

struct ScatterPlot: View {
    let cmp: Comparison
    let x: Channel
    let y: Channel
    let cursor: CursorModel
    @ObservedObject var focus: FocusModel
    var still = false

    var body: some View {
        let xs = cmp.traces.map { x.values($0) }, ys = cmp.traces.map { y.values($0) }
        GeometryReader { g in
            let a = GraphAxes(size: g.size, x: x.domain(cmp.traces), y: y.domain(cmp.traces))
            ZStack {
                Canvas { ctx, _ in draw(ctx, a, xs, ys) }
                if !still {
                    Marker(cmp: cmp, axes: a, xs: xs, ys: ys, cursor: cursor)
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover { if case .active(let p) = $0 { pick(p, a, xs, ys) } }
                        .gesture(DragGesture(minimumDistance: 0).onChanged { pick($0.location, a, xs, ys) })
                    AxisSpots(axes: a, x: (title(x), x.term), y: (title(y), y.term))
                }
            }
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
            for i in seen where !cmp.traces[k].missing[i] {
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
            for i in visible where !cmp.traces[k].missing[i] {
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
                for k in cmp.traces.indices.reversed() where !cmp.traces[k].missing[i] {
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
    var still = false

    private var title: String { channel.unit.isEmpty ? channel.title : "\(channel.title) · \(channel.unit)" }
    private var bins: Int { channel == .gear ? 9 : 24 }

    var body: some View {
        let r = focus.range ?? 0...cmp.length
        let lo = cmp.index(at: r.lowerBound), hi = max(cmp.index(at: r.upperBound), lo)
        let domain = channel == .throttle || channel == .brake ? 0...100 : channel.domain(cmp.traces)
        let bars = cmp.traces.map {
            ChannelMath.histogram(Array(channel.values($0)[lo...hi]), time: Array($0.time[lo...hi]), range: domain, bins: bins, skip: Array($0.missing[lo...hi]))
        }
        let top = max(bars.flatMap { $0 }.max() ?? 1, 1) * 1.08
        GeometryReader { g in
            let a = GraphAxes(size: g.size, x: domain, y: 0...top)
            ZStack {
                Canvas { ctx, _ in draw(ctx, a, bars, domain) }
                if !still { AxisSpots(axes: a, x: (title, channel.term), y: ("% of time", .timeShare)) }
            }
        }
        .background(Theme.plot)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Distribution: \(channel.title)")
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes, _ bars: [[Double]], _ domain: ClosedRange<Double>) {
        a.draw(ctx, xTitle: title, yTitle: "% of time", xText: GraphAxes.plain, yText: GraphAxes.plain)
        let width: Double = (domain.upperBound - domain.lowerBound) / Double(bins)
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
}
