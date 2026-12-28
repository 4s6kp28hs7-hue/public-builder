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
        [DeskColumn(title: "", width: 118, leading: true)] + cmp.traces.map { DeskColumn(title: $0.name, width: 54) }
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
            DeskHeading(title: "Visible stretch", term: .sectionTime, detail: focus.range.map(Self.range) ?? "whole lap")
            StatTable(cmp: cmp, lines: section, width: width, id: "stats.section")
        }
    }

    private static func range(_ r: ClosedRange<Double>) -> String { String(format: "%.0f–%.0f m", r.lowerBound, r.upperBound) }

    private var lap: [StatLine] {
        let s: [LapStats] = cmp.stats
        var out: [StatLine] = [
            StatLine("Lap time", .lapTime, s.map { fmtLap($0.lapTime) }, best: bestIndex(s.map { $0.lapTime }, lower: true)),
        ]
        for k in 0..<3 {
            let v: [Double?] = s.map { $0.sectors[k] }
            out.append(StatLine("Sector \(k + 1)", .sector, v.map { $0.map(f3) ?? "–" }, best: bestIndex(v, lower: true)))
        }
        out.append(StatLine("Top speed", .topSpeed, s.map { $0.topText }, best: s.contains { $0.partial } ? nil : bestIndex(s.map { $0.top }, lower: false)))
        out.append(StatLine("Minimum speed", .minSpeed, s.map { $0.lowText }))
        out.append(StatLine("Average speed", .meanSpeed, s.map { f1($0.avg) }, best: bestIndex(s.map { $0.avg }, lower: false)))
        if s.contains(where: { $0.trap != nil }) {
            out.append(StatLine("Speed trap", .trap, s.map { $0.trap.map { "\(Int($0))" } ?? "–" }, best: bestIndex(s.map { $0.trap }, lower: false)))
        }
        out.append(StatLine("Tyre", .compound, s.map { normCompound($0.compound) == "UNKNOWN" ? "–" : String(normCompound($0.compound).prefix(1)) }))
        out.append(StatLine("Tyre age, laps", .tyreAge, s.map { $0.tyreAge.map { "\($0)" } ?? "–" }))
        return out
    }

    /// Il tratto in vista per ogni pilota; `read` falso: dentro mancano letture.
    private var parts: [(all: ChannelMath.Section, timed: Bool, read: Bool)?] {
        let r: ClosedRange<Double> = focus.range ?? 0...cmp.length
        let lo: Int = cmp.index(at: r.lowerBound)
        let hi: Int = min(max(cmp.index(at: r.upperBound), lo + 1), cmp.grid.count - 1)
        guard lo < hi else { return cmp.traces.map { _ in nil } }
        return cmp.traces.indices.map { k in
            cmp.section(k, lo...hi).map { ($0, cmp.timed(k, lo...hi), cmp.known(k, lo...hi)) }
        }
    }

    private var section: [StatLine] {
        let raw = parts
        let p: [ChannelMath.Section?] = raw.map { $0.flatMap { $0.read ? $0.all : nil } }
        let times: [Double?] = raw.map { $0.flatMap { $0.timed ? $0.all.time : nil } }
        // Se di uno manca il valore, non si sa chi è il migliore
        let sure: Bool = !p.contains { $0 == nil }, clocked: Bool = !times.contains { $0 == nil }
        let fastest: Double? = clocked ? times.compactMap { $0 }.min() : nil
        let gaps: [String] = times.map { t in
            guard let t, let fastest else { return "–" }
            return t - fastest < 0.0005 ? "0" : fmtSigned(t - fastest)
        }
        func whole(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))" } ?? "–" }
        func share(_ v: Double?) -> String { v.map { f1($0) + "%" } ?? "–" }
        return [
            StatLine("Stretch time", .sectionTime, times.map { $0.map(f3) ?? "–" }, best: clocked ? bestIndex(times, lower: true) : nil),
            StatLine("Delta", .delta, gaps),
            StatLine("Average speed", .meanSpeed, p.map { whole($0?.meanSpeed) }, best: sure ? bestIndex(p.map { $0?.meanSpeed }, lower: false) : nil),
            StatLine("Top speed", .topSpeed, p.map { whole($0?.maxSpeed) }, best: sure ? bestIndex(p.map { $0?.maxSpeed }, lower: false) : nil),
            StatLine("Minimum speed", .minSpeed, p.map { whole($0?.minSpeed) }),
            StatLine("Full throttle, % time", .fullThrottle, p.map { share($0?.fullThrottle) }),
            StatLine("Braking, % time", .braking, p.map { share($0?.braking) }),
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
            DeskHeading(title: "Where the lap is won", term: .zone, detail: "\(cmp.cornerCount) \(cmp.cornerCount == 1 ? "corner" : "corners") · click to highlight")
            DeskTable(columns: zoneColumns, rows: zoneRows, width: width, id: "summary.zones")
            DeskHeading(title: "Throttle use", term: .fullThrottle, detail: "% of distance")
            ForEach(cmp.traces.indices, id: \.self) { i in MixRow(trace: cmp.traces[i], mix: cmp.thr[i].mix) }
            MixLegend().padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            StatTable(cmp: cmp, lines: pedals, width: width, id: "summary.pedals")
        }
    }

    private func act(_ i: Insight) {
        if let s = i.span {
            focus.set(s.lowerBound - 120...s.upperBound + 120, label: i.label ?? "Stretch", length: cmp.length)
            cursor.value = (s.lowerBound + s.upperBound) / 2
        }
        if let k = i.kind { focus.kind = focus.kind == k ? nil : k }
    }

    private let zoneColumns: [DeskColumn] = [
        DeskColumn(title: "Zone", width: 106, term: .zone, leading: true),
        DeskColumn(title: "Driver", width: 36, leading: true),
        DeskColumn(title: "Delta", width: 56, term: .delta),
        DeskColumn(title: "Won", width: 36, term: .zoneWins, rank: 1),
        DeskColumn(title: "km/h", width: 34, term: .minSpeed, rank: 2),
        DeskColumn(title: "Full throttle", width: 66, term: .fullThrottle, rank: 3),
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
        let gap: String = cmp.count < 2 ? "–" : first ? "best" : "+" + f3(z.totals[i] - best)
        let cells: [DeskCell] = [
            DeskCell(text: first ? "\(z.kind.title) (\(z.count))" : "", color: z.kind.color, bold: true),
            DeskCell(text: cmp.traces[i].name, color: cmp.traces[i].color, bold: true),
            DeskCell(text: gap, bold: first),
            .dim(cmp.count > 1 ? "\(z.wins[i])/\(z.judged)" : "–"),
            DeskCell(text: z.speeds[i].map { "\(Int($0))" } ?? "–"),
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
            StatLine("Full throttle", .fullThrottle, t.map { f1($0.mix.full) + "%" }),
            StatLine("Part throttle", .partial, t.map { f1($0.mix.partial) + "%" }),
            StatLine("Off throttle", .lift, t.map { f1($0.mix.lift) + "%" }),
            StatLine("Braking", .braking, t.map { f1($0.mix.brake) + "%" }),
            StatLine("Lifts", .liftCount, t.map { "\($0.liftEvents)" }),
            StatLine("Average lift, m", .liftCount, t.map { "\(Int($0.liftAvg))" }),
            StatLine("Lifts before braking", .liftCount, t.map { "\($0.coastBeforeBrake)" }),
            StatLine("Braking zones", .brakeCount, t.map { "\($0.brakeZones)" }),
            StatLine("Average braking, m", .brakeCount, t.map { "\(Int($0.brakeAvg))" }),
            StatLine("Exit throttle", .exitThrottle, t.map { "\(Int($0.exitThrottle))%" }, best: bestIndex(t.map { $0.exitThrottle }, lower: false)),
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
        .accessibilityLabel("\(trace.name): full throttle \(Int(mix.full))%, part throttle \(Int(mix.partial))%, off throttle \(Int(mix.lift))%, braking \(Int(mix.brake))%")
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
            item("full throttle", .green)
            item("part", .yellow)
            item("off", .gray)
            item("brake", .red)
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
    @State private var near: Int?       // la curva sotto il cursore: cambia di rado, il cursore di continuo

    /// In un pannello stretto cadono prima i metri, poi il tipo scritto, poi il margine: i piloti restano sempre.
    private var columns: [DeskColumn] {
        var out: [DeskColumn] = [
            DeskColumn(title: "Turn", width: 36, term: .corner, leading: true),
            DeskColumn(title: "Type", width: 30, term: .corner, rank: 2, leading: true),
            DeskColumn(title: "m", width: 32, term: .distance, rank: 3),
        ]
        out += cmp.traces.map { DeskColumn(title: $0.name, width: $0.driverNumber < 0 ? 52 : 28, term: .minSpeed) }
        if cmp.count > 1 { out.append(DeskColumn(title: "Fastest", width: 70, term: .sectionTime, rank: 1)) }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            if cmp.corners.isEmpty {
                PaneNote(text: "No corners detected.")
            } else {
                DeskTable(columns: columns, rows: cmp.corners.map(row), width: width, id: "corners")
                PaneNote(text: (cmp.officialCorners ? "" : "Unofficial numbering. ") + "Minimum speed in km/h; bold is the highest. Times are estimated: a grey name is ahead by less than the ±0.1 s error.")
            }
        }
        .onReceive(cursor.$value) { d in
            let i: Int? = d.map { cmp.index(at: $0) }
            let new: Int? = i.flatMap { k in cmp.corners.first { ($0.lo...$0.hi).contains(k) }?.ord }
            if new != near { near = new }
        }
    }

    private func row(_ c: Corner) -> DeskRow {
        var cells: [DeskCell] = [
            DeskCell(text: "T\(c.label)", color: Theme.dim, bold: true),
            .dim(c.kind.short),
            .dim(String(format: "%.0f", c.distance)),
        ]
        let fastest: Int = c.minSpeeds.indices.filter { c.known[$0] }.map { Int(c.minSpeeds[$0]) }.max() ?? 0
        for i in cmp.traces.indices {
            cells.append(DeskCell(text: c.known[i] ? "\(Int(c.minSpeeds[i]))" : "–", color: cmp.traces[i].color, bold: cmp.count > 1 && Int(c.minSpeeds[i]) == fastest))
        }
        if cmp.count > 1 && !c.allKnown {
            cells.append(.dim("no data"))
        } else if cmp.count > 1 {
            let clear: Bool = c.margin >= Tune.minGap        // sotto, il nome resta ma senza colore: non è un fatto
            cells.append(DeskCell(text: "\(cmp.traces[c.winner].name) \(f3(c.margin))", color: clear ? cmp.traces[c.winner].color : Theme.dim))
        }
        let label = "Turn \(c.label)"
        return DeskRow(id: c.ord, cells: cells, on: focus.label == label, near: near == c.ord, spoken: "\(label), \(c.kind.title)", action: {
            cursor.value = c.distance
            focus.set(cmp.grid[c.lo] - 150...cmp.grid[c.hi] + 150, label: label, length: cmp.length)
        })
    }
}
