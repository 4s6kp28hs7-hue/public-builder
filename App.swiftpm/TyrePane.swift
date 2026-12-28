import SwiftUI

// MARK: - Gomme: quanto calano, con l'incertezza
// In alto i giri per età della gomma e la retta di ogni stint; sotto tutti gli stint, con l'intervallo al 90%.

struct TyrePane: View {
    @ObservedObject var vm: ViewModel
    let size: CGSize
    let options: PaneOptions
    var still = false
    private var compound: String? { compoundDomain.first { options.has($0) } }
    private var everyone: Bool { options.has("everyone") }

    var body: some View {
        AnalysisGate(vm: vm) { a in
            VStack(spacing: 0) {
                if !still { bar(a) }
                PaneScroll(still: still) {
                    let list: [SessionAnalysis.Run] = shown(a)
                    VStack(spacing: 0) {
                        AgePlot(runs: list.filter { $0.fit != nil }, names: a.names, color: color)
                            .frame(height: min(max(size.height * 0.45, 170), 340))
                        RunTable(vm: vm, runs: list, names: a.names, width: size.width)
                        PaneNote(text: note(a))
                    }
                }
            }
        }
        .accessibilityIdentifier("tyres")
    }

    private func color(_ driver: Int) -> Color { vm.drivers.first { $0.driver_number == driver }.map { vm.color(for: $0) } ?? .gray }

    private func shown(_ a: SessionAnalysis) -> [SessionAnalysis.Run] {
        let chosen: Set<Int> = Set(vm.selected.map { $0.driver_number })
        return a.runs.filter { (everyone || chosen.isEmpty || chosen.contains($0.stint.driver)) && (compound == nil || $0.stint.compound == compound) }
    }

    private func compounds(_ a: SessionAnalysis) -> [String] {
        let used: Set<String> = Set(a.runs.compactMap { $0.stint.compound })
        return compoundDomain.filter { used.contains($0) }
    }

    private func bar(_ a: SessionAnalysis) -> some View {
        ThinBar {
            Button("Comparing") { options.pick(nil, off: ["everyone"]) }.buttonStyle(BarButtonStyle(on: !everyone)).accessibilityIdentifier("tyres.selected")
            Button("Everyone") { options.pick("everyone", off: []) }.buttonStyle(BarButtonStyle(on: everyone)).accessibilityIdentifier("tyres.all")
            VLine().frame(height: 14)
            Button("All tyres") { options.pick(nil, off: compoundDomain) }.buttonStyle(BarButtonStyle(on: compound == nil))
            ForEach(compounds(a), id: \.self) { c in
                Button { options.pick(c, off: compoundDomain) } label: {
                    HStack(spacing: 3) {
                        TyreLetter(compound: c)
                        Text(c.prefix(1) + c.dropFirst().lowercased())
                    }
                }
                .buttonStyle(BarButtonStyle(on: compound == c))
                .accessibilityIdentifier("tyres.\(c)")
            }
        }
    }

    private func note(_ a: SessionAnalysis) -> String {
        let least = "Stints under \(AnalysisTuning.degradationLaps) clean laps get no estimate."
        guard a.source.kind == .race else {
            return "Estimated and not corrected for fuel, which is unknown here: the slope hides part of the wear. " + least
        }
        return "Estimated: fuel burn is assumed, and track evolution and tyre management are inside the slope. The range covers 90% of the lap noise plus the fuel assumption. " + least
    }
}

private struct AgePlot: View {
    let runs: [SessionAnalysis.Run]
    let names: [Int: Driver]
    let color: (Int) -> Color

    var body: some View {
        let points: [DegradationFit.Point] = runs.compactMap { $0.fit }.flatMap { $0.points }
        let times: [Double] = points.map { $0.time }.sorted()
        if let lo = times.first, let hi = times.last {
            let oldest: Int = points.map { $0.x }.max() ?? 1
            GeometryReader { g in
                let a = GraphAxes(size: g.size, x: 0...Double(oldest + 1), y: (lo - 0.15)...(max(percentile(times, 0.99), lo + 0.2) + 0.15), right: 44)
                ZStack {
                    Canvas { ctx, _ in draw(ctx, a) }
                    AxisSpots(axes: a, x: ("tyre age · laps", .tyreAge), y: ("fuel-corrected lap time", .degradation))
                }
            }
            .background(Theme.plot)
            .accessibilityLabel("Lap time against tyre age")
        } else {
            PaneNote(text: "No stint with enough clean laps in this selection.")
        }
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes) {
        a.draw(ctx, xTitle: "tyre age · laps", yTitle: "fuel-corrected lap time", xText: { String(format: "%.0f", $0) }, yText: fmtLap)
        var inside = ctx
        inside.clip(to: Path(a.rect.insetBy(dx: -3, dy: -1)))
        var labels: [CGFloat] = []
        for r in runs {
            guard let f = r.fit, let first = f.points.first?.x, let last = f.points.last?.x else { continue }
            let c: Color = color(r.stint.driver)
            for p in f.points {
                let q = CGPoint(x: a.px(Double(p.x)), y: a.py(p.time))
                inside.fill(Path(ellipseIn: CGRect(x: q.x - 1.8, y: q.y - 1.8, width: 3.6, height: 3.6)), with: .color(c.opacity(0.5)))
            }
            let end = CGPoint(x: a.px(Double(last)), y: a.py(f.time(at: Double(last))))
            var line = Path()
            line.move(to: CGPoint(x: a.px(Double(first)), y: a.py(f.time(at: Double(first)))))
            line.addLine(to: end)
            // Tratteggiata: l'intervallo tocca lo zero, la gomma potrebbe non calare affatto
            inside.stroke(line, with: .color(c), style: StrokeStyle(lineWidth: 1.6, dash: f.isClear ? [] : [4, 3]))
            guard !labels.contains(where: { abs($0 - end.y) < 10 }) else { continue }
            labels.append(end.y)
            let name: String = "\(names[r.stint.driver]?.label ?? "") \(r.stint.compound.map { String($0.prefix(1)) } ?? "?")"
            ctx.draw(Text(name).font(.system(size: 9, weight: .bold)).foregroundStyle(c), at: CGPoint(x: end.x + 4, y: end.y), anchor: .leading)
        }
    }
}

private struct RunTable: View {
    @ObservedObject var vm: ViewModel
    let runs: [SessionAnalysis.Run]
    let names: [Int: Driver]
    let width: CGFloat

    private let columns: [DeskColumn] = [
        DeskColumn(title: "Driver", width: 42, leading: true),
        DeskColumn(title: "Stint", width: 58, term: .stint, leading: true),
        DeskColumn(title: "New at", width: 40, term: .tyreAge, rank: 3),
        DeskColumn(title: "Clean", width: 34, term: .cleanLaps, rank: 1),
        DeskColumn(title: "Deg s/lap", width: 56, term: .degradation),
        DeskColumn(title: "90% range", width: 92, term: .degradation, rank: 1),
        DeskColumn(title: "Scatter", width: 44, term: .sigma, rank: 2),
    ]

    var body: some View {
        if runs.isEmpty {
            PaneNote(text: "No stints in this selection.")
        } else {
            DeskTable(columns: columns, rows: runs.map(row), width: width, id: "tyres.table")
        }
    }

    private func row(_ r: SessionAnalysis.Run) -> DeskRow {
        let vm = vm
        let d: Driver? = names[r.stint.driver]
        let tint: Color = d.map { vm.color(for: $0) } ?? .gray
        let f: DegradationFit? = r.fit
        let cells: [DeskCell] = [
            DeskCell(text: d?.label ?? "\(r.stint.driver)", bold: true, mark: tint),
            DeskCell(text: "L\(r.stint.first)–\(r.stint.last)", color: Theme.dim, tyre: r.stint.compound ?? "UNKNOWN"),
            .dim(r.stint.ageAtStart.map { "\($0)" } ?? "–"),
            .dim("\(r.clean)"),
            DeskCell(text: f.map { fmtSigned($0.slope) } ?? "–", color: f?.isClear == false ? Theme.dim : Theme.text, bold: f?.isClear == true),
            .dim(f.map { "\(fmtSigned($0.low)) … \(fmtSigned($0.high))" } ?? "few laps"),
            .dim(f.map { f2($0.spread) } ?? "–"),
        ]
        return DeskRow(id: r.id, cells: cells, tint: tint, menu: d.map { d in { driverMenu(vm, d) } })
    }
}
