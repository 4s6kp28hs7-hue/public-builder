import SwiftUI

// MARK: - Finestra di sosta: dove si rientra fermandosi a ogni giro
// Un pilota alla volta, il riferimento: con più piloti i punti si coprono.

enum PitWindowText {
    /// Quanto sbaglia lo stesso conto sulle soste vere di questa gara.
    static func check(_ c: [PitCheck]) -> String {
        guard c.count >= AnalysisTuning.exitStops, let e = RobustStats.median(c.map { abs($0.error) }) else { return "Too few green-flag stops to check it on this race." }
        let most: String = RobustStats.quantile(c.map { abs($0.error) }, 0.9).map { ", 9 in 10 within \(f1($0)) s" } ?? ""
        return "Checked on the \(c.count) green-flag stops of this race, on laps the teams chose, each predicted from the others: typical error \(f1(e)) s\(most), exact position in \(c.filter { $0.place == $0.realPlace }.count) of \(c.count)."
    }
}

struct PitWindowView: View {
    @ObservedObject var vm: ViewModel
    let analysis: SessionAnalysis
    let still: Bool
    @State private var hover: Int?

    private var driver: Driver? { vm.selected.first { !$0.isGuest } ?? analysis.costs.first.flatMap { analysis.names[$0.driver] } }

    var body: some View {
        if let d = driver {
            let exits: [PitExit] = analysis.window.exits(d.driver_number)
            if exits.isEmpty {
                PaneNote(text: analysis.window.loss == nil ? "Not enough dry, green-flag stops in this race to estimate where \(d.label) would rejoin."
                         : "\(d.label) did not complete enough laps in this race.")
            } else {
                VStack(spacing: 0) {
                    legend(d, exits)
                    HLine()
                    chart(d, exits)
                    if !still {
                        PaneNote(text: analysis.window.loss == nil ? "This race has too few dry, green-flag stops to estimate green-flag laps: only real stops and, where measured, SC or VSC laps are shown." : "Estimated: where \(d.label) would be at the end of the out lap by stopping on each lap, with the others doing what they really did. "
                                 + "A green-flag stop costs \(analysis.window.loss.map(f1) ?? "–") s here against the pace before it (median of \(analysis.window.count)). " + PitWindowText.check(analysis.windowCheck)
                                 + " It says nothing about the laps after: fresh tyres and rivals’ answers are not included. No dot: wet or red-flag laps, laps just after a stop, SC or VSC laps whose cost was not measured or that ended around the stop, or too few clean laps.")
                    }
                }
            }
        } else {
            PaneNote(text: "Choose a driver on the left.")
        }
    }

    // MARK: Riga in alto: legenda, o il giro sotto il puntatore

    private func legend(_ d: Driver, _ exits: [PitExit]) -> some View {
        HStack(spacing: 10) {
            Text(d.label).fontWeight(.bold).foregroundStyle(vm.color(for: d))
            if let e = exits.first(where: { $0.lap == hover }) {
                Text(detail(e)).foregroundStyle(Theme.text)
            } else {
                key(ReplayTint.green, "likely clear air")
                key(ReplayTint.orange, "too close to call")
                if exits.contains(where: { rough($0) }) { key(ReplayTint.blue, "SC or VSC, rough") }
                HStack(spacing: 4) {
                    Circle().strokeBorder(Color.white, lineWidth: 1.5).frame(width: 9, height: 9)
                    Text("real stop")
                }
                HStack(spacing: 4) {
                    Rectangle().fill(Theme.dim).frame(width: 14, height: 1.5)
                    Text("actual position a lap later")
                }
            }
            Spacer(minLength: 0)
        }
        .font(Theme.small.monospacedDigit())
        .foregroundStyle(Theme.dim)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 8)
        .frame(height: Theme.toolBar)
        .accessibilityIdentifier("stops.window.line")
    }

    private func key(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(t)
        }
    }

    private func rough(_ e: PitExit) -> Bool { !e.isReal && e.condition != .green }

    private func detail(_ e: PitExit) -> String {
        func car(_ c: PitExit.Car?, _ word: String) -> String? {
            c.map { "\(f1($0.gap)) s \(word) \(analysis.names[$0.driver]?.label ?? "\($0.driver)")" }
        }
        let cars: String = [car(e.ahead, "behind"), car(e.behind, "ahead of")].compactMap { $0 }.joined(separator: ", ")
        let under: String = e.condition == .green ? "" : " · \(e.condition.title)\(e.isReal ? "" : ", rough")"
        return "Lap \(e.lap) · \(e.isReal ? "real stop: " : "")P\(e.place) after the out lap\(cars.isEmpty ? "" : " · " + cars)\(under)"
    }

    // MARK: Grafico

    private func chart(_ d: Driver, _ exits: [PitExit]) -> some View {
        let track: [GapPoint] = vm.gaps[d.driver_number] ?? []
        let places: [Int] = exits.map { $0.place } + track.map { $0.position }
        let laps: Double = Double(max(track.last?.lap ?? 0, exits.last?.lap ?? 0) + 1)
        let low: Double = Double(places.min() ?? 1) - 0.8, high: Double = Double(places.max() ?? 20) + 0.8
        return GeometryReader { g in
            let a = GraphAxes(size: g.size, x: 0...laps, y: low...high, flipped: true)
            Canvas { ctx, _ in draw(ctx, a, exits, track) }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    var new: Int?
                    if case .active(let p) = phase { new = nearest(p, a, exits) }
                    if new != hover { hover = new }
                }
                .gesture(SpatialTapGesture().onEnded { t in hover = nearest(t.location, a, exits) })
        }
        .background(Theme.plot)
        .accessibilityLabel("Pit window of \(d.label)")
        .accessibilityIdentifier("stops.window.chart")
    }

    private func nearest(_ p: CGPoint, _ a: GraphAxes, _ exits: [PitExit]) -> Int? {
        guard a.rect.insetBy(dx: -6, dy: -6).contains(p) else { return nil }
        let v: Double = a.value(p)
        return exits.map { $0.lap }.min { abs(Double($0) - v) < abs(Double($1) - v) }
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes, _ exits: [PitExit], _ track: [GapPoint]) {
        for p in vm.phases {
            let x0: CGFloat = a.px(Double(p.first) - 0.5), x1: CGFloat = a.px(Double(p.last) + 0.5)
            ctx.fill(Path(CGRect(x: x0, y: a.rect.minY, width: max(x1 - x0, 2), height: a.rect.height)), with: .color((p.kind == .red ? Color.red : .yellow).opacity(0.13)))
        }
        a.draw(ctx, xTitle: "stop at the end of lap", yTitle: "position after the out lap", xText: GraphAxes.plain,
               yText: { v in abs(v - v.rounded()) < 1e-6 ? "P\(Int(v))" : "" })
        var line = Path()
        var last: Int?
        // Come i punti: al giro n la posizione alla fine del giro dopo
        for p in track where p.lap > 1 {
            let q = CGPoint(x: a.px(Double(p.lap - 1)), y: a.py(Double(p.position)))
            if last == p.lap - 1 { line.addLine(to: q) } else { line.move(to: q) }
            last = p.lap
        }
        ctx.stroke(line, with: .color(Theme.dim.opacity(0.7)), lineWidth: 1.2)
        if let h = hover {
            ctx.fill(Path(CGRect(x: a.px(Double(h)) - 0.5, y: a.rect.minY, width: 1, height: a.rect.height)), with: .color(.white.opacity(0.6)))
        }
        for e in exits {
            let q = CGPoint(x: a.px(Double(e.lap)), y: a.py(Double(e.place)))
            let r: CGFloat = e.isReal ? 5 : 3.5
            let dot = Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(dot, with: .color(rough(e) ? ReplayTint.blue : e.hasRoom ? ReplayTint.green : ReplayTint.orange))
            if e.isReal { ctx.stroke(dot, with: .color(.white), lineWidth: 1.5) }
        }
    }
}
