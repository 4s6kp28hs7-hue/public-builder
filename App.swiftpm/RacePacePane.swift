import SwiftUI

// MARK: - Passo gara: ogni giro è un punto, con la sua gomma
// Una colonna per pilota o squadra, dal più veloce. La fascia è la metà centrale, la riga bianca la mediana.
// I giri esclusi non spariscono: si accendono, sbiaditi, e il puntatore dice perché non contano.

struct RacePacePane: View {
    @ObservedObject var vm: ViewModel
    let size: CGSize
    let options: PaneOptions
    var still = false
    private var teams: Bool { options.has("teams") }
    private var clear: Bool { options.has("clear") }
    private var same: Bool { options.has("same") }
    private var stops: Bool { options.has("stops") && !same }      // a pari gomma la sosta non c'entra
    private var excluded: Bool { options.has("excluded") }

    var body: some View {
        AnalysisGate(vm: vm, still: still) { a in
            VStack(spacing: 0) {
                if !still { bar(a) }
                let c: [PaceColumn] = columns(a)
                DeskHeading(title: a.source.kind == .race ? "Race pace" : "Pace", term: .median, detail: scope(a))
                if c.isEmpty {
                    PaneNote(text: same ? "No tyre and age that two drivers share for at least \(AnalysisTuning.sameTyreLaps) clean laps." : "Not enough clean laps: at least \(AnalysisTuning.paceLaps) per driver are needed.")
                } else {
                    PaceViolin(columns: c, showExcluded: excluded, selected: Set(vm.selected.map { $0.driver_number }), still: still) { driver, lap in pick(driver, lap) }
                        .frame(minHeight: 120, maxHeight: .infinity)
                    PaneNote(text: note(a))
                }
            }
        }
        .accessibilityIdentifier("racepace")
    }

    private func bar(_ a: SessionAnalysis) -> some View {
        ThinBar {
            Button("Drivers") { options.pick(nil, off: ["teams"]) }.buttonStyle(BarButtonStyle(on: !teams)).accessibilityIdentifier("racepace.drivers")
            Button("Teams") { options.pick("teams", off: []) }.buttonStyle(BarButtonStyle(on: teams)).accessibilityIdentifier("racepace.teams")
            VLine().frame(height: 14)
            if a.source.kind == .race {
                BarCheck(title: "Same tyre and age", id: "racepace.same", on: options.binding("same"))
                BarCheck(title: "Clear air only", id: "racepace.clear", on: options.binding("clear")).disabled(same)
                BarCheck(title: "Include pit stops", id: "racepace.stops", on: options.binding("stops")).disabled(a.greenLoss == nil || same)
            }
            BarCheck(title: "Show excluded laps", id: "racepace.excluded", on: options.binding("excluded"))
        }
    }

    /// Che cosa contengono i tempi, accanto al titolo.
    private func scope(_ a: SessionAnalysis) -> String {
        guard a.source.kind == .race else { return "as driven" }
        if same, let w = a.same { return "\(w.compound.lowercased()), \(w.ages.lowerBound)–\(w.ages.upperBound) laps old, fuel-corrected, clear air" }
        return "fuel-corrected, " + (clear ? "clear air" : "traffic included") + (stops && a.greenLoss != nil ? ", with pit stops" : "")
    }

    private func note(_ a: SessionAnalysis) -> String {
        guard a.source.kind == .race else { return "Fuel load and engine modes in this session are unknown: compare with care." }
        var out = "Clean laps, corrected to lap 1 fuel (assumed \(f3(a.source.fuel.low))–\(f3(a.source.fuel.high)) s/lap)."
        if same {
            out += " Only the tyre and age most drivers share, so strategy does not count. Fewer laps, so more uncertainty; drivers who never ran it are missing."
            return out
        }
        out += " Tyre age is not removed: long stints look slower, so read the age under each name."
        if clear { out += " Laps within \(f1(AnalysisTuning.trafficGap)) s of the car ahead are out." }
        if excluded { out += " ▴ laps above the scale." }
        if stops, let l = a.greenLoss { out += " Pit stops add what each one cost: \(f1(l)) s is the median under green." }
        return out
    }

    private func columns(_ a: SessionAnalysis) -> [PaceColumn] {
        let list: [PaceResult] = same ? (teams ? a.sameTeams : a.samePace) : teams ? (clear ? a.teamPace : a.teamPaceAll) : (clear ? a.pace : a.paceAll)
        let laps: [Int: [JudgedLap]] = Dictionary(grouping: a.source.judged) { $0.input.driver }
        var out: [PaceColumn] = []
        for r in list {
            guard let m = r.median, let first = r.drivers.first, let d = a.names[first] else { continue }
            let taxes: [Double] = stops ? r.drivers.compactMap { a.stopTax($0) } : []
            let tax: Double = taxes.isEmpty ? 0 : taxes.reduce(0, +) / Double(taxes.count)
            var dots: [PaceColumn.Dot] = []
            for n in r.drivers {
                for l in laps[n] ?? [] {
                    guard let t = l.input.time else { continue }
                    let slow: Bool = (clear || same) && a.traffic.contains(l.ref)
                    var why: [String] = l.isClean ? [] : l.reasons.map { $0.title }
                    if slow { why.append("Traffic") }
                    if same, let w = a.same, l.compound != w.compound || !(l.age.map(w.ages.contains) ?? false) { why.append("Other tyre or age") }
                    dots.append(PaceColumn.Dot(driver: n, name: a.names[n]?.label ?? "\(n)", lap: l.input.lap, raw: t,
                                               time: t + a.source.fuel.mid * Double(l.input.lap - 1) + tax, compound: l.compound, age: l.age, why: why))
                }
            }
            let ages: [Double] = dots.filter { $0.why.isEmpty }.compactMap { $0.age.map(Double.init) }
            var notes: [String] = []
            if a.source.kind == .race {
                notes.append(ages.isEmpty ? "age –" : String(format: "age %.0f", ages.reduce(0, +) / Double(ages.count)))
                let n: Int = r.drivers.reduce(0) { $0 + a.stopCount($1) }
                if !same { notes.append(n == 1 ? "1 stop" : "\(n) stops") }
            }
            out.append(PaceColumn(id: first, drivers: r.drivers, name: teams ? teamShort(r.team ?? "") : d.label,
                                  color: teams ? Color(hex: d.team_colour) : vm.color(for: d), median: m + tax,
                                  low: r.low.map { $0 + tax }, high: r.high.map { $0 + tax }, quartiles: r.quartiles.map { $0 + tax },
                                  laps: r.laps, dots: dots, notes: notes))
        }
        return out.sorted { $0.median < $1.median }
    }

    private func pick(_ driver: Int, _ lap: Int) {
        guard let d = vm.drivers.first(where: { $0.driver_number == driver }) else { return }
        if !vm.selected.contains(d) { vm.toggle(d) }
        if vm.selected.contains(d), vm.lap(lap, of: d) != nil { vm.chooseLap(d, lap) }
    }
}

struct PaceColumn: Identifiable {
    struct Dot {
        let driver: Int
        let name: String
        let lap: Int
        let raw: Double                     // s, come misurato
        let time: Double                    // s, corretto
        let compound: String?
        let age: Int?
        let why: [String]                   // perché non conta; vuoto se conta
        var tint: Color?                    // al posto del colore della gomma
        var note: String?
    }

    let id: Int
    let drivers: [Int]
    let name: String
    let color: Color
    let median: Double
    let low: Double?
    let high: Double?
    let quartiles: [Double]
    let laps: Int
    let dots: [Dot]
    var notes: [String] = []                // righe sotto il numero di giri
}

/// Che cosa misura il grafico a colonne: tempi o velocità.
struct ViolinStyle {
    let name: String                        // per VoiceOver
    let value: (Double) -> String
    let gap: (Double) -> String

    static let laps = ViolinStyle(name: "Race pace", value: fmtLap, gap: fmtSigned)
    static let speed = ViolinStyle(name: "Speed trap", value: { String(format: "%.0f", $0) }, gap: { String(format: "%+.0f", $0) })
}

struct PaceViolin: View {
    let columns: [PaceColumn]
    let showExcluded: Bool
    let selected: Set<Int>
    let still: Bool
    var style = ViolinStyle.laps
    let pick: (Int, Int) -> Void

    private static let least: CGFloat = 46

    var body: some View {
        GeometryReader { g in
            let need: CGFloat = 52 + CGFloat(columns.count) * Self.least
            let width: CGFloat = max(g.size.width, need)
            if still {
                chart(g.size)
            } else if width > g.size.width + 1 {
                // Le ultime colonne sono fuori dal pannello: una riga lo dice, altrimenti sembrerebbero mancare
                let h: CGFloat = max(g.size.height - 14, 1)
                VStack(spacing: 0) {
                    ScrollView(.horizontal) { chart(CGSize(width: width, height: h)).frame(width: width) }.frame(height: h)
                    Text("\(max(Int((g.size.width - 52) / Self.least), 1)) of \(columns.count) fit · scroll →")
                        .font(.system(size: 9)).foregroundStyle(Theme.dim)
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 7).frame(height: 14)
                }
            } else {
                chart(g.size)
            }
        }
        .background(Theme.plot)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(style.name), fastest first: " + columns.map { "\($0.name) \(style.value($0.median))" }.joined(separator: ", "))
    }

    private func chart(_ size: CGSize) -> some View {
        let l = PaceLayout(columns: columns, size: size)
        return ZStack {
            Canvas { ctx, _ in draw(ctx, l) }
            PaceHover(columns: columns, layout: l, showExcluded: showExcluded, style: style, pick: pick)
        }
    }

    private func draw(_ ctx: GraphicsContext, _ l: PaceLayout) {
        for v in PlotMath.ticks(l.values.lowerBound, l.values.upperBound, count: max(2, Int(l.rect.height / 56))) {
            ctx.fill(Path(CGRect(x: l.rect.minX, y: l.y(v), width: l.rect.width, height: 1)), with: .color(Theme.grid))
            ctx.draw(Text(style.value(v)).font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.dim), at: CGPoint(x: l.rect.minX - 4, y: l.y(v)), anchor: .trailing)
        }
        let best: Double = columns.first?.median ?? 0
        ctx.fill(Path(CGRect(x: l.rect.minX, y: l.y(best), width: l.rect.width, height: 1)), with: .color(.white.opacity(0.28)))
        for (i, c) in columns.enumerated() { column(ctx, l, i, c, best) }
    }

    private func column(_ ctx: GraphicsContext, _ l: PaceLayout, _ i: Int, _ c: PaceColumn, _ best: Double) {
        let x: CGFloat = l.x(i), half: CGFloat = l.step * 0.36
        if c.quartiles.count == 2 {
            let a: CGFloat = l.y(c.quartiles[1]), b: CGFloat = l.y(c.quartiles[0])
            ctx.fill(Path(CGRect(x: x - half, y: a, width: 2 * half, height: max(b - a, 1))), with: .color(c.color.opacity(0.22)))
        }
        for d in c.dots where showExcluded || d.why.isEmpty {
            guard l.values.contains(d.time) else { continue }
            let p: CGPoint = l.point(i, d)
            let r: CGFloat = d.why.isEmpty ? 2 : 1.6
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                     with: .color((d.tint ?? compoundColor(d.compound)).opacity(d.why.isEmpty ? 0.9 : 0.3)))
        }
        // Fuori scala: un segno in cima e quanti sono, così non spariscono in silenzio
        let over: Int = c.dots.filter { (showExcluded || $0.why.isEmpty) && $0.time > l.values.upperBound }.count
        if over > 0 {
            ctx.draw(Text("\u{25B4}\(over)").font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.dim), at: CGPoint(x: x, y: l.rect.minY + 5))
        }
        if let lo = c.low, let hi = c.high {        // incertezza della mediana
            ctx.fill(Path(CGRect(x: x - 0.75, y: l.y(hi), width: 1.5, height: max(l.y(lo) - l.y(hi), 1))), with: .color(.white.opacity(0.8)))
        }
        ctx.fill(Path(CGRect(x: x - half, y: l.y(c.median) - 1, width: 2 * half, height: 2)), with: .color(.white))
        let on: Bool = c.drivers.contains { selected.contains($0) }
        let y: CGFloat = l.rect.maxY
        ctx.draw(Text(c.name).font(.system(size: 10, weight: .bold)).foregroundStyle(c.color), at: CGPoint(x: x, y: y + 10))
        if on { ctx.fill(Path(CGRect(x: x - half, y: y + 17, width: 2 * half, height: 1.5)), with: .color(c.color)) }
        ctx.draw(Text(i == 0 ? style.value(c.median) : style.gap(c.median - best)).font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.text),
                 at: CGPoint(x: x, y: y + 25))
        ctx.draw(Text(l.step < 32 ? "\(c.laps)" : "\(c.laps) laps").font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.faint), at: CGPoint(x: x, y: y + 37))
        for (n, t) in c.notes.enumerated() {
            ctx.draw(Text(t).font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.dim), at: CGPoint(x: x, y: y + 49 + CGFloat(n) * 12))
        }
    }
}

/// Posizioni di colonne e punti, comuni al disegno e al puntatore.
private struct PaceLayout {
    let rect: CGRect
    let step: CGFloat
    let values: ClosedRange<Double>

    init(columns: [PaceColumn], size: CGSize) {
        rect = CGRect(x: 52, y: 20, width: max(size.width - 58, 1), height: max(size.height - 66 - 12 * CGFloat(columns.map { $0.notes.count }.max() ?? 0), 1))
        step = rect.width / CGFloat(max(columns.count, 1))
        // La scala segue i giri che contano, senza farsi schiacciare da uno solo
        let all: [Double] = columns.flatMap { $0.dots }.filter { $0.why.isEmpty }.map { $0.time }.sorted()
        let lo: Double = all.first ?? 0
        let hi: Double = max(percentile(all, 0.985), columns.map { $0.median }.max() ?? lo)
        let pad: Double = max((hi - lo) * 0.05, 0.1)
        values = (lo - pad)...(hi + pad)
    }

    func x(_ i: Int) -> CGFloat { rect.minX + (CGFloat(i) + 0.5) * step }

    /// Il più veloce in basso, come nei grafici dei tempi.
    func y(_ v: Double) -> CGFloat { rect.maxY - CGFloat((v - values.lowerBound) / (values.upperBound - values.lowerBound)) * rect.height }

    /// Lo scostamento laterale serve solo a non sovrapporre i punti: dipende dal giro, quindi non balla.
    func point(_ i: Int, _ d: PaceColumn.Dot) -> CGPoint {
        let k: Double = (Double(d.lap) * 0.618034).truncatingRemainder(dividingBy: 1) - 0.5
        return CGPoint(x: x(i) + CGFloat(k) * step * 0.6, y: y(d.time))
    }
}

private struct PaceHover: View {
    let columns: [PaceColumn]
    let layout: PaceLayout
    let showExcluded: Bool
    let style: ViolinStyle
    let pick: (Int, Int) -> Void
    @State private var at: Spot?

    private struct Spot: Equatable {
        let column: Int
        let dot: Int
    }

    var body: some View {
        Canvas { ctx, size in
            guard let s = at, columns.indices.contains(s.column), columns[s.column].dots.indices.contains(s.dot) else { return }
            let d: PaceColumn.Dot = columns[s.column].dots[s.dot]
            let p: CGPoint = layout.point(s.column, d)
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(.white), lineWidth: 1.2)
            ctx.draw(Text(text(d)).font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text),
                     at: CGPoint(x: min(max(p.x, 150), size.width - 150), y: 9))
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            var new: Spot?
            if case .active(let p) = phase { new = nearest(p) }
            if new != at { at = new }
        }
        .gesture(SpatialTapGesture().onEnded { t in
            guard let s = nearest(t.location) else { return }
            at = s
            let d: PaceColumn.Dot = columns[s.column].dots[s.dot]
            pick(d.driver, d.lap)
        })
        .accessibilityIdentifier("racepace.plot")
    }

    private func text(_ d: PaceColumn.Dot) -> String {
        var out: [String] = ["\(d.name) L\(d.lap)", style.value(d.raw)]
        if let c = d.compound { out.append(c.lowercased() + (d.age.map { ", \($0) laps old" } ?? "")) }
        if let n = d.note { out.append(n) }
        if !d.why.isEmpty { out.append("excluded: " + d.why.joined(separator: ", ").lowercased()) }
        return out.joined(separator: " · ")
    }

    private func nearest(_ p: CGPoint) -> Spot? {
        let i = Int((p.x - layout.rect.minX) / max(layout.step, 1))
        guard columns.indices.contains(i) else { return nil }
        var best: Spot?
        var bestD: CGFloat = 14 * 14
        for (k, d) in columns[i].dots.enumerated() where (showExcluded || d.why.isEmpty) && layout.values.contains(d.time) {
            let q: CGPoint = layout.point(i, d)
            let r: CGFloat = (q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y)
            if r < bestD { (bestD, best) = (r, Spot(column: i, dot: k)) }
        }
        return best
    }
}
