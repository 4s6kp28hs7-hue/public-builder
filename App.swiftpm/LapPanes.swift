import SwiftUI

// MARK: - Pannelli dei giri a confronto: Confronto, Sintesi, Curve
// Tabelle dense al posto delle schede: i numeri sono quelli del motore, qui si dispongono soltanto.

/// Una riga di confronto: la grandezza e un valore per pilota.
private struct StatLine {
    let name: String
    let term: Term?
    let values: [String]
    var best: Int?

    init(_ name: String, _ term: Term?, _ values: [String], best: Int? = nil) {
        self.name = name
        self.term = term
        self.values = values
        self.best = best
    }
}

private struct StatTable: View {
    let cmp: Comparison
    let lines: [StatLine]
    let width: CGFloat
    let id: String

    private var columns: [DeskColumn] {
        [DeskColumn(title: "", width: 104, leading: true)] + cmp.traces.map { DeskColumn(title: $0.name, width: 54) }
    }

    private var rows: [DeskRow] {
        lines.enumerated().map { i, l in
            var cells: [DeskCell] = [.name(l.name, l.term)]
            for k in l.values.indices { cells.append(.best(l.values[k], l.best == k, cmp.traces[k].color)) }
            return DeskRow(id: i, cells: cells)
        }
    }

    var body: some View { DeskTable(columns: columns, rows: rows, width: width, id: id) }
}

/// I numeri del giro intero e del tratto visibile.
struct StatsPane: View {
    let cmp: Comparison
    @ObservedObject var focus: FocusModel
    let width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            StatTable(cmp: cmp, lines: lap, width: width, id: "stats.lap")
            DeskHeading(title: "Tratto visibile", term: .sectionTime, detail: focus.range.map(Self.range) ?? "giro intero")
            StatTable(cmp: cmp, lines: section, width: width, id: "stats.section")
        }
    }

    private static func range(_ r: ClosedRange<Double>) -> String { String(format: "%.0f–%.0f m", r.lowerBound, r.upperBound) }

    private var lap: [StatLine] {
        let s: [LapStats] = cmp.stats
        var out: [StatLine] = [
            StatLine("Tempo", .lapTime, s.map { fmtLap($0.lapTime) }, best: bestIndex(s.map { $0.lapTime }, lower: true)),
        ]
        for k in 0..<3 {
            let v: [Double?] = s.map { $0.sectors[k] }
            out.append(StatLine("Settore \(k + 1)", .sector, v.map { $0.map(f3) ?? "–" }, best: bestIndex(v, lower: true)))
        }
        out.append(StatLine("Vel. massima", .topSpeed, s.map { "\(Int($0.top))" }, best: bestIndex(s.map { $0.top }, lower: false)))
        out.append(StatLine("Vel. minima", .minSpeed, s.map { "\(Int($0.low))" }))
        out.append(StatLine("Vel. media", .meanSpeed, s.map { f1($0.avg) }, best: bestIndex(s.map { $0.avg }, lower: false)))
        if s.contains(where: { $0.trap != nil }) {
            out.append(StatLine("Speed trap", .trap, s.map { $0.trap.map { "\(Int($0))" } ?? "–" }, best: bestIndex(s.map { $0.trap }, lower: false)))
        }
        out.append(StatLine("Gomma", .compound, s.map { normCompound($0.compound) == "UNKNOWN" ? "–" : String(normCompound($0.compound).prefix(1)) }))
        out.append(StatLine("Età gomma, giri", .tyreAge, s.map { $0.tyreAge.map { "\($0)" } ?? "–" }))
        return out
    }

    private var parts: [ChannelMath.Section?] {
        let r: ClosedRange<Double> = focus.range ?? 0...cmp.length
        let lo: Int = cmp.index(at: r.lowerBound)
        let hi: Int = min(max(cmp.index(at: r.upperBound), lo + 1), cmp.grid.count - 1)
        return cmp.traces.map { t in
            lo < hi ? ChannelMath.section(lo...hi, time: t.time, speed: t.speed, throttle: t.throttle, brake: t.brake, full: Tune.fullThrottle) : nil
        }
    }

    private var section: [StatLine] {
        let p: [ChannelMath.Section?] = parts
        let times: [Double?] = p.map { $0?.time }
        let fastest: Double? = times.compactMap { $0 }.min()
        let gaps: [String] = times.map { t in
            guard let t, let fastest else { return "–" }
            return t - fastest < 0.0005 ? "0" : fmtSigned(t - fastest)
        }
        func whole(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))" } ?? "–" }
        func share(_ v: Double?) -> String { v.map { f1($0) + "%" } ?? "–" }
        return [
            StatLine("Tempo nel tratto", .sectionTime, times.map { $0.map(f3) ?? "–" }, best: bestIndex(times, lower: true)),
            StatLine("Differenza", .delta, gaps),
            StatLine("Vel. media", .meanSpeed, p.map { whole($0?.meanSpeed) }, best: bestIndex(p.map { $0?.meanSpeed }, lower: false)),
            StatLine("Vel. massima", .topSpeed, p.map { whole($0?.maxSpeed) }, best: bestIndex(p.map { $0?.maxSpeed }, lower: false)),
            StatLine("Vel. minima", .minSpeed, p.map { whole($0?.minSpeed) }),
            StatLine("A fondo, % tempo", .fullThrottle, p.map { share($0?.fullThrottle) }),
            StatLine("In frenata, % tempo", .braking, p.map { share($0?.braking) }),
        ]
    }
}

// MARK: - Sintesi

struct SummaryPane: View {
    let cmp: Comparison
    let cursor: CursorModel
    @ObservedObject var focus: FocusModel
    let width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            ForEach(cmp.insights) { i in InsightRow(insight: i) { act(i) } }
            DeskHeading(title: "Curve e rettilinei", term: .zone, detail: "\(cmp.cornerCount) curve · un clic evidenzia")
            DeskTable(columns: zoneColumns, rows: zoneRows, width: width, id: "summary.zones")
            DeskHeading(title: "Uso del gas", term: .fullThrottle, detail: "% della distanza")
            ForEach(cmp.traces.indices, id: \.self) { i in MixRow(trace: cmp.traces[i], mix: cmp.thr[i].mix) }
            MixLegend().padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            StatTable(cmp: cmp, lines: pedals, width: width, id: "summary.pedals")
        }
    }

    private func act(_ i: Insight) {
        if let s = i.span {
            focus.set(s.lowerBound - 120...s.upperBound + 120, label: i.label ?? "Tratto", length: cmp.length)
            cursor.value = (s.lowerBound + s.upperBound) / 2
        }
        if let k = i.kind { focus.kind = focus.kind == k ? nil : k }
    }

    private let zoneColumns: [DeskColumn] = [
        DeskColumn(title: "Zona", width: 84, term: .zone, leading: true),
        DeskColumn(title: "Pilota", width: 36, leading: true),
        DeskColumn(title: "Differenza", width: 56, term: .delta),
        DeskColumn(title: "Vinte", width: 36, term: .zoneWins, rank: 1),
        DeskColumn(title: "km/h", width: 34, term: .minSpeed, rank: 2),
        DeskColumn(title: "A fondo", width: 44, term: .fullThrottle, rank: 3),
    ]

    private var zoneRows: [DeskRow] {
        var out: [DeskRow] = []
        for z in cmp.classes where z.count > 0 {
            let order: [Int] = cmp.traces.indices.sorted { z.totals[$0] < z.totals[$1] }
            for (n, i) in order.enumerated() { out.append(zoneRow(z, i, n, best: z.totals[order[0]], id: out.count)) }
        }
        return out
    }

    private func zoneRow(_ z: ClassStat, _ i: Int, _ n: Int, best: Double, id: Int) -> DeskRow {
        let first: Bool = n == 0
        let gap: String = cmp.count < 2 ? "–" : first ? "migliore" : "+" + f3(z.totals[i] - best)
        let cells: [DeskCell] = [
            DeskCell(text: first ? "\(z.kind.title) (\(z.count))" : "", color: z.kind.color, bold: true),
            DeskCell(text: cmp.traces[i].name, color: cmp.traces[i].color, bold: true),
            DeskCell(text: gap, bold: first),
            .dim(cmp.count > 1 ? "\(z.wins[i])/\(z.count)" : "–"),
            DeskCell(text: "\(Int(z.speeds[i]))"),
            .dim("\(Int(z.mixes[i].full.rounded()))%"),
        ]
        let kind: ZoneKind = z.kind
        return DeskRow(id: id, cells: cells, on: focus.kind == kind, tint: kind.color,
                       spoken: "\(kind.title), \(cmp.traces[i].name), \(gap)",
                       action: { focus.kind = focus.kind == kind ? nil : kind })
    }

    private var pedals: [StatLine] {
        let t: [ThrottleStats] = cmp.thr
        return [
            StatLine("Gas a fondo", .fullThrottle, t.map { f1($0.mix.full) + "%" }),
            StatLine("Gas parziale", .partial, t.map { f1($0.mix.partial) + "%" }),
            StatLine("Gas chiuso", .lift, t.map { f1($0.mix.lift) + "%" }),
            StatLine("In frenata", .braking, t.map { f1($0.mix.brake) + "%" }),
            StatLine("Rilasci", .liftCount, t.map { "\($0.liftEvents)" }),
            StatLine("Rilascio medio, m", .liftCount, t.map { "\(Int($0.liftAvg))" }),
            StatLine("Prima di frenare", .liftCount, t.map { "\($0.coastBeforeBrake)" }),
            StatLine("Frenate", .brakeCount, t.map { "\($0.brakeZones)" }),
            StatLine("Frenata media, m", .brakeCount, t.map { "\(Int($0.brakeAvg))" }),
            StatLine("Gas in uscita", .exitThrottle, t.map { "\(Int($0.exitThrottle))%" }, best: bestIndex(t.map { $0.exitThrottle }, lower: false)),
        ]
    }
}

private struct InsightRow: View {
    let insight: Insight
    let act: () -> Void

    var body: some View {
        if insight.span != nil || insight.kind != nil {
            Button(action: act) { line(link: true) }.buttonStyle(RowButtonStyle())
        } else {
            line(link: false)
        }
    }

    private func line(link: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: insight.icon).font(.system(size: 10)).foregroundStyle(Theme.dim).frame(width: 14)
            Text(insight.text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if link { Image(systemName: "scope").font(.system(size: 9)).foregroundStyle(Theme.dim) }
        }
        .font(Theme.small)
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
    }
}

private struct MixRow: View {
    let trace: Trace
    let mix: Mix

    var body: some View {
        HStack(spacing: 6) {
            Text(trace.name).font(Theme.small.weight(.bold)).foregroundStyle(trace.color).frame(width: 34, alignment: .leading)
            Canvas { ctx, size in draw(ctx, size) }.frame(height: 8)
        }
        .padding(.horizontal, 7)
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel("\(trace.name): a fondo \(Int(mix.full))%, parziale \(Int(mix.partial))%, gas chiuso \(Int(mix.lift))%, freno \(Int(mix.brake))%")
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        var x: CGFloat = 0
        let parts: [(Double, Color)] = [(mix.full, .green), (mix.partial, .yellow), (mix.lift, .gray), (mix.brake, .red)]
        for (v, c) in parts {
            let w: CGFloat = size.width * CGFloat(v / 100)
            ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)), with: .color(c.opacity(0.85)))
            x += w
        }
    }
}

struct MixLegend: View {
    var body: some View {
        HStack(spacing: 8) {
            item("a fondo", .green)
            item("parziale", .yellow)
            item("chiuso", .gray)
            item("freno", .red)
        }
        .font(.system(size: 10))
        .lineLimit(1)
    }

    private func item(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 3) {
            Rectangle().fill(c).frame(width: 7, height: 7)
            Text(t).foregroundStyle(Theme.dim)
        }
    }
}

// MARK: - Curve

struct CornersPane: View {
    let cmp: Comparison
    let cursor: CursorModel
    @ObservedObject var focus: FocusModel
    let width: CGFloat

    /// In un pannello stretto cadono prima i metri, poi il tipo scritto, poi il margine: i piloti restano sempre.
    private var columns: [DeskColumn] {
        var out: [DeskColumn] = [
            DeskColumn(title: "Curva", width: 36, term: .corner, leading: true),
            DeskColumn(title: "Tipo", width: 14, term: .corner, rank: 2, leading: true),
            DeskColumn(title: "m", width: 32, term: .distance, rank: 3),
        ]
        out += cmp.traces.map { DeskColumn(title: $0.name, width: 28, term: .minSpeed) }
        if cmp.count > 1 { out.append(DeskColumn(title: "Più veloce", width: 70, term: .sectionTime, rank: 1)) }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            if cmp.corners.isEmpty {
                PaneNote(text: "Nessuna curva riconosciuta.")
            } else {
                DeskTable(columns: columns, rows: cmp.corners.map(row), width: width, id: "corners")
                PaneNote(text: (cmp.officialCorners ? "" : "Numerazione non ufficiale. ") + "Velocità minima in km/h. Distacchi stimati, ±0,1 s.")
            }
        }
    }

    private func row(_ c: Corner) -> DeskRow {
        var cells: [DeskCell] = [
            DeskCell(text: "C\(c.label)", color: c.kind.color, bold: true),
            DeskCell(text: c.kind.short, color: c.kind.color),
            .dim(String(format: "%.0f", c.distance)),
        ]
        for i in cmp.traces.indices {
            cells.append(DeskCell(text: "\(Int(c.minSpeeds[i]))", color: cmp.traces[i].color, bold: cmp.count > 1 && i == c.winner))
        }
        if cmp.count > 1 {
            cells.append(DeskCell(text: "\(cmp.traces[c.winner].name) \(f3(c.margin))", color: cmp.traces[c.winner].color))
        }
        let label = "Curva \(c.label)"
        return DeskRow(id: c.ord, cells: cells, on: focus.label == label, spoken: "\(label), \(c.kind.title)", action: {
            cursor.value = c.distance
            focus.set(cmp.grid[c.lo] - 150...cmp.grid[c.hi] + 150, label: label, length: cmp.length)
        })
    }
}
