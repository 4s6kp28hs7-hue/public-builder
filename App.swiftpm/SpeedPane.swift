import SwiftUI

// MARK: - Velocità giro per giro: alla fotocellula o la massima della telemetria
// Una distribuzione per pilota, oppure le 15 velocità più alte in ordine: chi è veloce spesso e chi una volta sola, in scia.

struct SpeedPane: View {
    @ObservedObject var vm: ViewModel
    let size: CGSize
    let options: PaneOptions
    var still = false
    @ObservedObject private var store = TopSpeedStore.shared
    private var table: Bool { options.has("table") }
    private var telemetry: Bool { options.has("top") }

    var body: some View {
        AnalysisGate(vm: vm, still: still) { a in
            let sk: Int = vm.session?.session_key ?? 0
            let top: TopSpeedStore.Reading? = telemetry ? store.ready[sk] : nil
            let list: [PaceColumn] = telemetry && top == nil ? [] : columns(a, top?.speeds)
            VStack(spacing: 0) {
                if !still {
                    ThinBar {
                        Button(a.source.kind == .race ? "Every lap" : "Push laps") { options.pick(nil, off: ["table"]) }.buttonStyle(BarButtonStyle(on: !table)).accessibilityIdentifier("speed.laps")
                        Button("Top 15") { options.pick("table", off: []) }.buttonStyle(BarButtonStyle(on: table)).accessibilityIdentifier("speed.top")
                        Spacer(minLength: 12)
                        Button("Speed trap") { options.pick(nil, off: ["top"]) }.buttonStyle(BarButtonStyle(on: !telemetry)).accessibilityIdentifier("speed.trap")
                        Button("Telemetry") { options.pick("top", off: []) }.buttonStyle(BarButtonStyle(on: telemetry)).accessibilityIdentifier("speed.telemetry")
                    }
                }
                if telemetry && top == nil {
                    if let e = store.errors[sk] {
                        PaneNote(text: e)
                        Button("Retry") { Task { await store.load(vm.session, a.source) } }.buttonStyle(BarButtonStyle())
                    } else {
                        PaneNote(text: "Reading the fastest telemetry samples of every car…")
                    }
                } else if list.isEmpty {
                    PaneNote(text: "No speed readings in this session.")
                } else if table {
                    SpeedTable(columns: list, still: still) { d, lap in pick(d, lap) }
                    PaneNote(text: "Highest readings of each driver\(a.source.kind == .race ? "" : " on push laps"), sorted by their average. " + source(top) + marks(a))
                } else {
                    PaceViolin(columns: list, showExcluded: false, selected: Set(vm.selected.map { $0.driver_number }), still: still, style: .speed) { d, lap in pick(d, lap) }
                        .frame(minHeight: 120, maxHeight: .infinity)
                    PaneNote(text: "\(a.source.kind == .race ? "Every lap" : "Push laps, within 107% of each driver's best,") in km/h, sorted by median. " + source(top) + marks(a))
                }
            }
            .task(id: "\(sk)/\(telemetry)/\(store.ready[sk] == nil)") { 
                guard telemetry && !still else { return }
                await store.load(vm.session, a.source)
                vm.objectWillChange.send()          // i pulsanti dell'intestazione dipendono dai dati pronti
            }
        }
        .accessibilityIdentifier("speeds")
    }

    private func source(_ top: TopSpeedStore.Reading?) -> String {
        guard let top else { return "Speed trap: one fixed point of the track, not the highest speed of the lap. " }
        return "Highest telemetry sample of the lap, about four per second: the true peak can be slightly higher. Laps that never reached \(top.floor) km/h are left out. "
    }

    private func marks(_ a: SessionAnalysis) -> String {
        (a.source.kind != .race ? "White: the driver's fastest lap. " : "") + "Red: a car within \(f1(AnalysisTuning.towGap)) s ahead at the line, so a tow or Overtake Mode is possible."
    }

    private func pick(_ driver: Int, _ lap: Int) {
        guard let d = vm.drivers.first(where: { $0.driver_number == driver }) else { return }
        if !vm.selected.contains(d) { vm.toggle(d) }
        if vm.selected.contains(d), vm.lap(lap, of: d) != nil { vm.chooseLap(d, lap) }
    }

    /// In gara anche i giri in traffico, perché la scia è proprio ciò che si vuole vedere; fuori quelli sotto safety car, con la
    /// gialla o ai box. In prova e qualifica solo i giri tirati.
    private func columns(_ a: SessionAnalysis, _ top: [LapRef: Double]?) -> [PaceColumn] {
        let race: Bool = a.source.kind == .race
        let wanted: Set<LapRef> = a.source.speedLaps
        let info: [LapRef: JudgedLap] = Dictionary(a.source.judged.map { ($0.ref, $0) }, uniquingKeysWith: { x, _ in x })
        var dots: [Int: [PaceColumn.Dot]] = [:]
        // Fuori dalla gara conta la velocità del giro migliore: si segna
        var best: [Int: (lap: Int, time: Double)] = [:]
        if !race {
            for l in a.source.laps {
                guard let d = l.driver_number, let t = l.lap_duration, wanted.contains(LapRef(driver: d, lap: l.lap_number)),
                      info[LapRef(driver: d, lap: l.lap_number)]?.reasons.contains(.deleted) != true, t < best[d]?.time ?? .infinity else { continue }
                best[d] = (l.lap_number, t)
            }
        }
        for l in a.source.laps {
            guard let d = l.driver_number else { continue }
            let ref = LapRef(driver: d, lap: l.lap_number)
            guard let v: Double = top == nil ? l.st_speed : top?[ref], v > 0 else { continue }
            guard wanted.contains(ref) else { continue }
            let near: Bool = a.tow.contains(ref)
            let fastest: Bool = best[d]?.lap == l.lap_number
            let j: JudgedLap? = info[ref]
            dots[d, default: []].append(PaceColumn.Dot(driver: d, name: a.names[d]?.label ?? "\(d)", lap: l.lap_number, raw: v, time: v, compound: j?.compound,
                                                       age: j?.age, why: [], tint: near ? .red : Color(white: fastest ? 1 : 0.6), note: near ? (fastest ? "fastest lap, car ahead" : "car ahead") : fastest ? "fastest lap" : nil))
        }
        var out: [PaceColumn] = []
        for (d, list) in dots {
            let v: [Double] = list.map { $0.time }
            guard let who = a.names[d], v.count >= a.source.speedMinimum, let m = RobustStats.median(v) else { continue }
            let q: [Double] = [RobustStats.quantile(v, 0.25), RobustStats.quantile(v, 0.75)].compactMap { $0 }
            out.append(PaceColumn(id: d, drivers: [d], name: who.label, color: vm.color(for: who), median: m, low: nil, high: nil, quartiles: q, laps: v.count, dots: list))
        }
        return out.sorted { ($0.median, $1.id) > ($1.median, $0.id) }
    }
}

/// Un colore per velocità, dal blu al giallo: si distingue anche senza vedere bene rosso e verde.
private struct SpeedTable: View {
    struct Line {
        let column: PaceColumn
        let top: [PaceColumn.Dot]
        let mean: Double
    }

    let columns: [PaceColumn]
    let still: Bool
    let pick: (Int, Int) -> Void
    private static let count = 15

    var body: some View {
        let lines: [Line] = columns.map { c in
            let top: [PaceColumn.Dot] = Array(c.dots.sorted { ($0.time, $1.lap) > ($1.time, $0.lap) }.prefix(Self.count))
            return Line(column: c, top: top, mean: top.reduce(0) { $0 + $1.time } / Double(max(top.count, 1)))
        }.sorted { $0.mean > $1.mean }
        GeometryReader { g in
            let row: CGFloat = still ? min(Theme.row, (g.size.height - 18) / CGFloat(max(lines.count, 1))) : Theme.row
            if still { grid(lines, g.size.width, row) } else { ScrollView { grid(lines, g.size.width, row) } }
        }
        .frame(minHeight: 120, maxHeight: .infinity)
    }

    private func grid(_ lines: [Line], _ width: CGFloat, _ row: CGFloat) -> some View {
        let left: CGFloat = 88, head: CGFloat = 18
        let step: CGFloat = max((width - left - 6) / CGFloat(Self.count), 1)
        let all: [Double] = lines.flatMap { $0.top.map { $0.time } }.sorted()
        let lo: Double = percentile(all, 0.05), hi: Double = max(percentile(all, 0.98), lo + 1)
        return Canvas { ctx, _ in
            ctx.draw(Text("Average").font(.system(size: 9)).foregroundStyle(Theme.dim), at: CGPoint(x: 82, y: 9), anchor: .trailing)
            for i in 0..<Self.count {
                ctx.draw(Text("\(i + 1)").font(.system(size: 9)).foregroundStyle(Theme.dim), at: CGPoint(x: left + (CGFloat(i) + 0.5) * step, y: 9))
            }
            for (n, l) in lines.enumerated() {
                let y: CGFloat = head + CGFloat(n) * row
                ctx.draw(Text(l.column.name).font(.system(size: 11, weight: .bold)).foregroundStyle(l.column.color), at: CGPoint(x: 6, y: y + row / 2), anchor: .leading)
                ctx.draw(Text(f1(l.mean)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.text), at: CGPoint(x: 82, y: y + row / 2), anchor: .trailing)
                for (i, d) in l.top.enumerated() {
                    let t: Double = min(max((d.time - lo) / (hi - lo), 0), 1)
                    let r = CGRect(x: left + CGFloat(i) * step, y: y + 0.5, width: step - 1, height: row - 1)
                    ctx.fill(Path(r), with: .color(Color(red: 0.10 + 0.85 * t, green: 0.22 + 0.58 * t, blue: 0.45 - 0.25 * t)))
                    if step >= 22 {
                        ctx.draw(Text(String(format: "%.0f", d.time)).font(.system(size: 10)).monospacedDigit().foregroundStyle(t > 0.55 ? Color.black : Color.white),
                                 at: CGPoint(x: r.midX, y: r.midY))
                    }
                    if d.note != nil { ctx.fill(Path(ellipseIn: CGRect(x: r.maxX - 5, y: r.minY + 1.5, width: 3.5, height: 3.5)), with: .color(d.tint ?? .white)) }
                }
            }
        }
        .frame(height: head + CGFloat(lines.count) * row)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { t in
            let n = Int((t.location.y - head) / row), i = Int((t.location.x - left) / step)
            guard t.location.y > head, t.location.x > left, lines.indices.contains(n), lines[n].top.indices.contains(i) else { return }
            pick(lines[n].top[i].driver, lines[n].top[i].lap)
        })
        .accessibilityLabel("Highest speed readings: " + lines.map { "\($0.column.name) \(f1($0.mean))" }.joined(separator: ", "))
        .accessibilityIdentifier("speed.table")
    }
}
