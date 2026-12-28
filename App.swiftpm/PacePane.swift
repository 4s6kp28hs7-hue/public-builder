import SwiftUI

// MARK: - Passo, stint e degrado
// I grafici seguono i piloti a confronto; senza nessuno scelto, i primi cinque per passo.

struct PacePane: View {
    @ObservedObject var vm: ViewModel
    let width: CGFloat
    @State private var fuelOn = true
    @State private var minLaps = 5
    @State private var everyone = false

    var body: some View {
        if let p = vm.paceResult, !p.drivers.isEmpty {
            VStack(spacing: 0) {
                bar(p)
                ScrollView {
                    if p.fuel == 0 { PaneNote(text: "Fuel load in this session is unknown: degradation is not corrected.") }
                    if !p.hasControl { PaneNote(text: "Race control not available: laps behind the safety car may be included.", kind: .problem) }
                    PaceBody(vm: vm, pace: p, shown: Self.shown(vm, p, everyone: everyone), fuel: fuelOn ? p.fuel : 0,
                             minLaps: minLaps, width: width)
                }
            }
        } else if vm.paceResult != nil {
            PaneNote(text: "No usable laps in this session.")
        } else {
            PartNote(vm: vm, part: .passo, wait: "Analysing every driver's pace…")
        }
    }

    static func shown(_ vm: ViewModel, _ p: PaceAnalysis, everyone: Bool = false) -> [DriverPace] {
        if everyone { return p.drivers }
        let chosen: [DriverPace] = p.drivers.filter { d in vm.selected.contains { $0.driver_number == d.id } }
        return chosen.isEmpty ? Array(p.drivers.prefix(5)) : chosen
    }

    private func bar(_ p: PaceAnalysis) -> some View {
        ThinBar {
            Button("Comparing") { everyone = false }.buttonStyle(BarButtonStyle(on: !everyone)).accessibilityIdentifier("pace.selected")
            Button("All") { everyone = true }.buttonStyle(BarButtonStyle(on: everyone)).accessibilityIdentifier("pace.all")
            VLine().frame(height: 14)
            Button { fuelOn.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: fuelOn ? "checkmark.square" : "square").font(.system(size: 10))
                    Text("Correct stints for fuel")
                }
            }
            .buttonStyle(BarButtonStyle(on: fuelOn))
            .disabled(p.fuel == 0)
            .accessibilityLabel("Fuel correction")
            .accessibilityAddTraits(fuelOn ? .isSelected : [])
            .accessibilityIdentifier("pace.fuel")
            DeskMenuButton("pace.minlaps", items: {
                [3, 4, 5, 6, 8, 10, 12, 15, 20].map { n in DeskItem("At least \(n) laps", checked: n == minLaps) { minLaps = n } }
            }) { MenuLabel("Stints of \(minLaps)+ laps") }
        }
    }
}

private struct PaceBody: View {
    @ObservedObject var vm: ViewModel
    let pace: PaceAnalysis
    let shown: [DriverPace]
    let fuel: Double
    let minLaps: Int
    let width: CGFloat

    private var stints: [StintInfo] { shown.flatMap { $0.stints }.filter { $0.laps.count >= minLaps } }

    var body: some View {
        let two: Bool = width > 760
        let w: CGFloat = two ? (width - 1) / 2 : width
        let layout = two ? AnyLayout(HStackLayout(alignment: .top, spacing: 1)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            VStack(spacing: 0) {
                DeskHeading(title: "Pace", term: .median, detail: "as driven, traffic included")
                PaceTable(vm: vm, pace: pace, width: w)
                DeskHeading(title: "Stints and tyres", term: .stint, detail: "laps")
                StrategyPlot(drivers: shown, laps: pace.totalLaps).frame(height: CGFloat(shown.count) * 16 + 20)
                    .overlay { StintCursor(cursor: vm.lapCursor, laps: pace.totalLaps) }
            }
            .frame(width: w)
            VStack(spacing: 0) {
                DeskHeading(title: "Degradation", term: .degradation, detail: fuel > 0 ? "estimated, fuel-corrected" : "estimated, not corrected")
                DegradationPlot(stints: stints, fuel: fuel).frame(height: 210)
                StintTable(vm: vm, stints: stints, fuel: fuel, width: w)
                DeskHeading(title: "Lap time spread", term: .spread, detail: "clean laps")
                SpreadPlot(drivers: shown).frame(height: CGFloat(shown.count) * 18 + 24)
            }
            .frame(width: w)
        }
    }
}

struct PaceTable: View {
    @ObservedObject var vm: ViewModel
    let pace: PaceAnalysis
    let width: CGFloat
    var limit = 99

    private let columns: [DeskColumn] = [
        DeskColumn(title: "", width: 16),
        DeskColumn(title: "Driver", width: 44, leading: true),
        DeskColumn(title: "Median", width: 54, term: .median),
        DeskColumn(title: "Gap", width: 50, term: .paceGap),
        DeskColumn(title: "Best", width: 54, term: .lapTime, rank: 2),
        DeskColumn(title: "Middle half", width: 68, term: .spread, rank: 3),
        DeskColumn(title: "Laps", width: 27, term: .cleanLaps, rank: 1),
    ]

    var body: some View { DeskTable(columns: columns, rows: rows, width: width, id: "pace.table") }

    private var rows: [DeskRow] {
        let best: Double = pace.drivers.first?.median ?? 0
        let widest: Double = max((pace.drivers.last?.median ?? best) - best, 0.001)
        let vm = vm
        return pace.drivers.prefix(limit).enumerated().map { i, d in
            var gap: DeskCell = .dim(i == 0 ? "–" : fmtSigned(d.median - best))
            gap.bar = (d.median - best) / widest
            let cells: [DeskCell] = [.dim("\(i + 1)"), DeskCell(text: d.name, bold: true, mark: d.color), .best(fmtLap(d.median), i == 0), gap,
                                     DeskCell(text: fmtLap(d.best)), .dim(f3(d.q3 - d.q1) + " s"), .dim("\(d.clean.count)")]
            return DeskRow(id: d.id, cells: cells, on: vm.selected.contains(d.driver), tint: d.color,
                           menu: { driverMenu(vm, d.driver) }, action: { vm.toggle(d.driver) })
        }
    }
}

struct StintTable: View {
    @ObservedObject var vm: ViewModel
    let stints: [StintInfo]
    let fuel: Double
    let width: CGFloat

    private let columns: [DeskColumn] = [
        DeskColumn(title: "Driver", width: 38, leading: true),
        DeskColumn(title: "Stint", width: 52, term: .stint, leading: true),
        DeskColumn(title: "Laps", width: 27, term: .cleanLaps, rank: 1),
        DeskColumn(title: "Mean", width: 54, term: .lapTime),
        DeskColumn(title: "σ", width: 30, term: .sigma, rank: 2),
        DeskColumn(title: "Deg.", width: 46, term: .degradation),
    ]

    var body: some View {
        if stints.isEmpty {
            PaneNote(text: "No stint with enough clean laps: lower the minimum.")
        } else {
            DeskTable(columns: columns, rows: rows, width: width, id: "pace.stints")
        }
    }

    private var rows: [DeskRow] {
        stints.enumerated().map { i, s in
            let slope: Double? = s.regression(fuel: fuel)?.slope
            let cells: [DeskCell] = [
                DeskCell(text: s.name, bold: true, mark: s.color),
                DeskCell(text: "\(s.lapStart)–\(s.lapEnd)", color: Theme.dim, tyre: s.compound),
                .dim("\(s.laps.count)"), DeskCell(text: fmtLap(s.mean)), .dim(f2(s.std)),
                DeskCell(text: slope.map(fmtSigned) ?? "–", bold: true),
            ]
            return DeskRow(id: i, cells: cells)
        }
    }
}

// MARK: - Grafici

/// Una barra per stint, con la lettera della mescola.
struct StrategyPlot: View {
    let drivers: [DriverPace]
    let laps: Int

    var body: some View {
        Canvas { ctx, size in
            let left: CGFloat = 40
            let w: CGFloat = max(size.width - left - 8, 1)
            let h: CGFloat = (size.height - 18) / CGFloat(max(drivers.count, 1))
            func x(_ lap: Double) -> CGFloat { left + w * CGFloat(lap / Double(max(laps, 1))) }
            for (i, d) in drivers.enumerated() { row(ctx, d, y: CGFloat(i) * h + 2, h: h, x: x) }
            for v in PlotMath.ticks(0, Double(max(laps, 1)), count: max(2, Int(w / 60))) {
                ctx.draw(Text(String(format: "%.0f", v)).font(.system(size: 9)).foregroundStyle(Theme.dim), at: CGPoint(x: x(v), y: size.height - 8))
            }
        }
        .background(Theme.plot)
        .accessibilityLabel("Drivers' stints and tyres")
    }

    private func row(_ ctx: GraphicsContext, _ d: DriverPace, y: CGFloat, h: CGFloat, x: (Double) -> CGFloat) {
        ctx.draw(Text(d.name).font(.system(size: 10, weight: .bold)).foregroundStyle(d.color), at: CGPoint(x: 7, y: y + h / 2), anchor: .leading)
        for s in d.bars {
            let a: CGFloat = x(Double(s.start - 1)), b: CGFloat = x(Double(s.end))
            guard b > a else { continue }
            let r = CGRect(x: a + 0.5, y: y + 1.5, width: max(b - a - 1, 1), height: h - 3)
            let c: Color = compoundColor(s.compound)
            ctx.fill(Path(r), with: .color(c.opacity(0.26)))
            ctx.fill(Path(CGRect(x: r.minX, y: r.minY, width: 2, height: r.height)), with: .color(c))
            let letter: String = String(s.compound.prefix(1))
            let text: String = r.width > 40 ? "\(letter) \(s.end - s.start + 1)" : letter
            if r.width > 12 {
                ctx.draw(Text(text).font(.system(size: 9, weight: .bold)).foregroundStyle(c), at: CGPoint(x: r.minX + 5, y: r.midY), anchor: .leading)
            }
        }
    }
}

/// Il giro sotto il puntatore, sopra le barre degli stint: al centro del giro, che va da n - 1 a n.
private struct StintCursor: View {
    @ObservedObject var cursor: LapCursor
    let laps: Int

    var body: some View {
        Canvas { ctx, size in
            guard let n = cursor.lap, n <= laps else { return }
            let x: CGFloat = 40 + max(size.width - 48, 1) * CGFloat((Double(n) - 0.5) / Double(max(laps, 1)))
            ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height - 16)), with: .color(.white.opacity(0.75)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct DegradationPlot: View {
    let stints: [StintInfo]
    let fuel: Double
    var still = false

    var body: some View {
        let times: [Double] = stints.flatMap { s in s.laps.map { s.corrected($0, fuel: fuel) } }
        let age: Int = stints.flatMap { $0.laps }.map { $0.tyreAge }.max() ?? 1
        if let lo = times.min(), let hi = times.max() {
            GeometryReader { g in
                let a = GraphAxes(size: g.size, x: 0...Double(age + 1), y: (lo - 0.15)...(hi + 0.15), right: 34)
                ZStack {
                    Canvas { ctx, _ in draw(ctx, a) }
                    if !still { AxisSpots(axes: a, x: ("tyre age, laps", .tyreAge), y: ("lap time", .lapTime)) }
                }
            }
            .background(Theme.plot)
        } else {
            PaneNote(text: "No stint with enough clean laps: lower the minimum.")
        }
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes) {
        a.draw(ctx, xTitle: "tyre age, laps", yTitle: "lap time", xText: { String(format: "%.0f", $0) }, yText: fmtLap)
        var labels: [(text: String, color: Color, x: Double, y: Double)] = []
        for s in stints {
            for l in s.laps {
                let p = CGPoint(x: a.px(Double(l.tyreAge)), y: a.py(s.corrected(l, fuel: fuel)))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.8, y: p.y - 1.8, width: 3.6, height: 3.6)), with: .color(s.color.opacity(0.55)))
            }
            guard let r = s.regression(fuel: fuel), let from = s.laps.first?.tyreAge, let to = s.laps.last?.tyreAge else { continue }
            let end = CGPoint(x: a.px(Double(to)), y: a.py(r.intercept + r.slope * Double(to)))
            var line = Path()
            line.move(to: CGPoint(x: a.px(Double(from)), y: a.py(r.intercept + r.slope * Double(from))))
            line.addLine(to: end)
            ctx.stroke(line, with: .color(s.color), lineWidth: 1.6)
            labels.append(("\(s.name) \(String(s.compound.prefix(1)))", s.color, Double(end.x), Double(end.y)))
        }
        ctx.lineLabels(labels, bottom: a.rect.maxY)
    }
}

/// Una riga per pilota: dal giro migliore al peggiore, la metà centrale e la mediana.
struct SpreadPlot: View {
    let drivers: [DriverPace]

    var body: some View {
        Canvas { ctx, size in
            guard let lo = drivers.map({ $0.lo }).min(), let hi = drivers.map({ $0.hi }).max(), hi > lo else { return }
            let left: CGFloat = 40
            let w: CGFloat = max(size.width - left - 12, 1)
            let h: CGFloat = (size.height - 20) / CGFloat(max(drivers.count, 1))
            func x(_ v: Double) -> CGFloat { left + w * CGFloat((v - lo) / (hi - lo)) }
            for v in PlotMath.ticks(lo, hi, count: max(2, Int(w / 80))) {
                ctx.fill(Path(CGRect(x: x(v), y: 0, width: 1, height: size.height - 18)), with: .color(Theme.grid))
                ctx.draw(Text(fmtLap(v)).font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.dim), at: CGPoint(x: x(v), y: size.height - 9))
            }
            for (i, d) in drivers.enumerated() { row(ctx, d, y: (CGFloat(i) + 0.5) * h + 1, x: x) }
        }
        .background(Theme.plot)
        .accessibilityLabel("Lap time spread")
    }

    private func row(_ ctx: GraphicsContext, _ d: DriverPace, y: CGFloat, x: (Double) -> CGFloat) {
        ctx.draw(Text(d.name).font(.system(size: 10, weight: .bold)).foregroundStyle(d.color), at: CGPoint(x: 7, y: y), anchor: .leading)
        ctx.fill(Path(CGRect(x: x(d.lo), y: y - 0.5, width: max(x(d.hi) - x(d.lo), 1), height: 1)), with: .color(d.color.opacity(0.6)))
        ctx.fill(Path(CGRect(x: x(d.q1), y: y - 5, width: max(x(d.q3) - x(d.q1), 1), height: 10)), with: .color(d.color.opacity(0.5)))
        ctx.fill(Path(CGRect(x: x(d.median) - 1, y: y - 6, width: 2, height: 12)), with: .color(.white))
    }
}
