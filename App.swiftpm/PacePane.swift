import SwiftUI

// MARK: - Stint: chi ha usato quale gomma, e per quanto
// Il passo sta in Race pace, il degrado in Tyre degradation: qui non si ripetono. I grafici seguono i piloti a confronto; senza nessuno scelto, i primi cinque per passo.

struct PacePane: View {
    @ObservedObject var vm: ViewModel
    let width: CGFloat
    @State private var minLaps = 5
    @State private var everyone = true

    var body: some View {
        if let p = vm.paceResult, !p.drivers.isEmpty {
            VStack(spacing: 0) {
                bar(p)
                ScrollView {
                    if !p.hasControl { PaneNote(text: "Race control not available: laps behind the safety car may be included.", kind: .problem) }
                    PaceBody(vm: vm, pace: p, shown: Self.shown(vm, p, everyone: everyone),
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
    let minLaps: Int
    let width: CGFloat

    private var stints: [StintInfo] { shown.flatMap { $0.stints }.filter { $0.laps.count >= minLaps } }

    var body: some View {
        let two: Bool = width > 760
        let w: CGFloat = two ? (width - 1) / 2 : width
        let layout = two ? AnyLayout(HStackLayout(alignment: .top, spacing: 1)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            VStack(spacing: 0) {
                DeskHeading(title: "Stints and tyres", term: .stint, detail: "laps")
                StrategyPlot(drivers: shown, laps: pace.totalLaps).frame(height: CGFloat(shown.count) * 16 + 20)
                    .overlay { StintCursor(cursor: vm.lapCursor, laps: pace.totalLaps) }
            }
            .frame(width: w)
            VStack(spacing: 0) {
                DeskHeading(title: "Stint by stint", term: .stint, detail: "as driven, traffic and fuel included")
                StintTable(vm: vm, stints: stints, width: w)
                DeskHeading(title: "Lap time spread", term: .spread, detail: "clean laps")
                SpreadPlot(drivers: shown).frame(height: CGFloat(shown.count) * 18 + 24)
            }
            .frame(width: w)
        }
    }
}

struct StintTable: View {
    @ObservedObject var vm: ViewModel
    let stints: [StintInfo]
    let width: CGFloat

    private let columns: [DeskColumn] = [
        DeskColumn(title: "Driver", width: 38, leading: true),
        DeskColumn(title: "Stint", width: 52, term: .stint, leading: true),
        DeskColumn(title: "Laps", width: 27, term: .cleanLaps, rank: 1),
        DeskColumn(title: "Mean", width: 54, term: .lapTime),
        DeskColumn(title: "σ", width: 30, term: .sigma, rank: 2),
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
            let cells: [DeskCell] = [
                DeskCell(text: s.name, bold: true, mark: s.color),
                DeskCell(text: "\(s.lapStart)–\(s.lapEnd)", color: Theme.dim, tyre: s.compound),
                .dim("\(s.laps.count)"), DeskCell(text: fmtLap(s.mean)), .dim(f2(s.std)),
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
