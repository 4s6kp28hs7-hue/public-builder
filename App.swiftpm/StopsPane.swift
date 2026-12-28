import SwiftUI

// MARK: - Soste: quanto è costato fermarsi

struct StopsPane: View {
    @ObservedObject var vm: ViewModel
    let size: CGSize
    let options: PaneOptions
    var still = false
    private var teams: Bool { options.has("teams") }
    private var duels: Bool { options.has("duels") }
    private var window: Bool { options.has("window") }

    var body: some View {
        AnalysisGate(vm: vm, raceOnly: true, still: still) { a in
            if !a.source.hasPits {
                PaneNote(text: "Pit stops not available for this session.", kind: .problem)
            } else if a.costs.isEmpty {
                PaneNote(text: "No pit stops in this race.")
            } else {
                VStack(spacing: 0) {
                    if !still { bar(a) }
                    if window { PitWindowView(vm: vm, analysis: a, still: still) } else { PaneScroll(still: still) {
                        VStack(spacing: 0) {
                            if duels { DuelTable(vm: vm, analysis: a, width: size.width) } else if teams { TeamStops(teams: a.teams, width: size.width) } else { StopTable(vm: vm, analysis: a, width: size.width) }
                            PaneNote(text: duels ? DuelText.note(a) : teams
                                     ? (a.teams.contains { $0.stops > 0 } ? "Time stationary, without stops that served a penalty." : "Stationary times are not published for this race.")
                                     : "Loss: time lost against each driver’s own clean laps before and after. Under SC or VSC, against the cars that stayed out: indicative.")
                        }
                    } }
                }
            }
        }
        .accessibilityIdentifier("stops")
    }

    private func bar(_ a: SessionAnalysis) -> some View {
        ThinBar {
            Button("Every stop") { options.pick(nil, off: ["teams", "duels", "window"]) }.buttonStyle(BarButtonStyle(on: !teams && !duels && !window)).accessibilityIdentifier("stops.all")
            Button("Teams") { options.pick("teams", off: ["duels", "window"]) }.buttonStyle(BarButtonStyle(on: teams)).accessibilityIdentifier("stops.teams")
            Button("Undercuts") { options.pick("duels", off: ["teams", "window"]) }.buttonStyle(BarButtonStyle(on: duels)).accessibilityIdentifier("stops.duels")
            Button("Pit window") { options.pick("window", off: ["teams", "duels"]) }.buttonStyle(BarButtonStyle(on: window)).accessibilityIdentifier("stops.window")
            VLine().frame(height: 14)
            ForEach(a.conditions.indices, id: \.self) { i in
                let c = a.conditions[i]
                HStack(spacing: 4) {
                    Text(c.condition.title).foregroundStyle(Theme.dim)
                    Text("\(f1(c.median)) s").fontWeight(.semibold).foregroundStyle(Theme.text)
                    Text("(\(c.count))").foregroundStyle(Theme.faint)
                }
                .monospacedDigit()
                .fixedSize()
                .padding(.horizontal, 3)
            }
        }
    }
}

private struct StopTable: View {
    @ObservedObject var vm: ViewModel
    let analysis: SessionAnalysis
    let width: CGFloat

    private let columns: [DeskColumn] = [
        DeskColumn(title: "Lap", width: 28),
        DeskColumn(title: "Driver", width: 42, leading: true),
        DeskColumn(title: "Tyres", width: 44, term: .compound, rank: 1),
        DeskColumn(title: "Loss s", width: 44, term: .pitLoss),
        DeskColumn(title: "Stopped", width: 48, term: .pitLoss),
        DeskColumn(title: "Pit lane", width: 48, term: .pitLoss, rank: 2),
        DeskColumn(title: "Condition", width: 112, term: .neutral, rank: 1, leading: true),
    ]

    var body: some View { DeskTable(columns: columns, rows: rows, width: width, id: "stops.table") }

    private func tyre(_ driver: Int, _ lap: Int) -> String {
        analysis.source.judged.first { $0.input.driver == driver && $0.input.lap == lap }?.compound.map { String($0.prefix(1)) } ?? "?"
    }

    private var rows: [DeskRow] {
        let vm = vm
        let sorted: [PitCost] = analysis.costs.sorted { ($0.lap, $0.driver) < ($1.lap, $1.driver) }
        let quickest: Double? = sorted.filter { !$0.hasPenalty }.compactMap { $0.stationary }.min()
        return sorted.enumerated().map { i, c in
            let d: Driver? = analysis.names[c.driver]
            let tint: Color = d.map { vm.color(for: $0) } ?? .gray
            let cells: [DeskCell] = [
                .dim("\(c.lap)"),
                DeskCell(text: d?.label ?? "\(c.driver)", bold: true, mark: tint),
                .dim("\(tyre(c.driver, c.lap)) → \(tyre(c.driver, c.lap + 1))"),
                DeskCell(text: c.loss.map(f1) ?? "–", bold: true),
                .best(c.stationary.map(f1) ?? "–", c.stationary != nil && c.stationary == quickest),
                .dim(c.lane.map(f1) ?? "–"),
                DeskCell(text: c.condition.title + (c.hasPenalty ? " + penalty" : ""), color: c.condition == .green && !c.hasPenalty ? Theme.dim : .yellow),
            ]
            return DeskRow(id: i, cells: cells, on: d.map { vm.selected.contains($0) } ?? false, tint: tint,
                           menu: d.map { d in { driverMenu(vm, d) } }, action: d.map { d in { vm.toggle(d) } })
        }
    }
}

/// "+1.4" con il segno, un decimale.
func fmtS1(_ v: Double) -> String { String(format: "%+.1f", abs(v) < 0.05 ? 0 : v) }

enum DuelText {
    static func title(_ o: PitDuel.Outcome) -> String {
        switch o {
        case .undercut: return "Undercut worked"
        case .noUndercut: return "Stayed behind"
        case .held: return "Stayed ahead"
        case .overcut: return "Lost the place"
        case .pits: return "Decided in the pits"
        }
    }

    /// Il segno dal punto di vista di chi si è fermato prima.
    static func gap(_ v: Double) -> String { "\(f1(abs(v))) s \(v > 0 ? "behind" : "ahead")" }

    static func note(_ a: SessionAnalysis) -> String {
        let base = "Cars within \(f1(AnalysisTuning.duelGap)) s that stopped up to \(AnalysisTuning.duelLaps) laps apart. Gaps at the line, before the first stop and after both out laps: plus means the driver who stopped first is behind. On track: without the difference between the two pit lane times. Result: for the driver who stopped first, between these two cars only. Traffic, mistakes and passes on track are not filtered out; gaps can be off by about 0.2 s. "
        guard let t = PitDuels.typical(a.duels) else { return base + "Too few quick, clean answers for a typical value." }
        return base + "Typical: \(fmtS1(t.gain)) s for the driver who stopped first, middle half \(fmtS1(t.low)) to \(fmtS1(t.high)), over \(t.count) duels answered within \(AnalysisTuning.duelAnswer) laps, without SC, VSC, rain or penalties."
    }
}

private struct DuelTable: View {
    @ObservedObject var vm: ViewModel
    let analysis: SessionAnalysis
    let width: CGFloat

    private let columns: [DeskColumn] = [
        DeskColumn(title: "First", width: 42, leading: true),
        DeskColumn(title: "Lap", width: 24),
        DeskColumn(title: "Then", width: 42, leading: true),
        DeskColumn(title: "Lap", width: 24),
        DeskColumn(title: "Before", width: 44, term: .undercut),
        DeskColumn(title: "After", width: 44, term: .undercut),
        DeskColumn(title: "Gain s", width: 42, term: .undercut),
        DeskColumn(title: "On track", width: 48, term: .undercut, rank: 2),
        DeskColumn(title: "Result", width: 104, term: .undercut, rank: 1, leading: true),
        DeskColumn(title: "", width: 60, term: .neutral, rank: 3, leading: true),
    ]

    var body: some View {
        if analysis.duels.isEmpty {
            PaneNote(text: "No cars close to each other stopped within a few laps in this race.")
        } else {
            DeskTable(columns: columns, rows: rows, width: width, id: "stops.dueltable")
        }
    }

    private var rows: [DeskRow] {
        let vm = vm
        return analysis.duels.enumerated().map { i, d in
            let a: Driver? = analysis.names[d.first], b: Driver? = analysis.names[d.second]
            let tint: Color = a.map { vm.color(for: $0) } ?? .gray
            let won: Bool = d.outcome == .undercut
            let cells: [DeskCell] = [
                DeskCell(text: a?.label ?? "\(d.first)", bold: true, mark: tint), .dim("\(d.firstLap)"),
                DeskCell(text: b?.label ?? "\(d.second)", bold: true, mark: b.map { vm.color(for: $0) } ?? .gray), .dim("\(d.secondLap)"),
                .dim(fmtS1(d.before)), .dim(fmtS1(d.after)),
                DeskCell(text: fmtS1(d.gain), bold: true), .dim(d.onTrack.map(fmtS1) ?? "–"),
                DeskCell(text: DuelText.title(d.outcome), color: won ? Theme.text : Theme.dim, bold: won),
                DeskCell(text: d.isDisturbed ? "disturbed" : "", color: .yellow),
            ]
            let both: [Driver] = [a, b].compactMap { $0 }
            return DeskRow(id: i, cells: cells, on: both.count == 2 && both.allSatisfy { vm.selected.contains($0) }, tint: tint,
                           menu: a.map { d in { driverMenu(vm, d) } }, action: { for d in both where !vm.selected.contains(d) { vm.toggle(d) } })
        }
    }
}

private struct TeamStops: View {
    let teams: [TeamPitStops]
    let width: CGFloat

    private let columns: [DeskColumn] = [
        DeskColumn(title: "Team", width: 104, leading: true),
        DeskColumn(title: "Median", width: 44, term: .pitLoss),
        DeskColumn(title: "Best", width: 36, term: .pitLoss),
        DeskColumn(title: "Worst", width: 40, term: .pitLoss, rank: 1),
        DeskColumn(title: "Stops", width: 36, term: .pitStop),
        DeskColumn(title: "Penalties", width: 54, rank: 2),
    ]

    var body: some View { DeskTable(columns: columns, rows: rows, width: width, id: "stops.teamtable") }

    private var rows: [DeskRow] {
        let best: Double? = teams.compactMap { $0.best }.min()
        return teams.enumerated().map { i, t in
            let cells: [DeskCell] = [
                DeskCell(text: teamShort(t.team), bold: true), DeskCell(text: t.median.map(f1) ?? "–"), .best(t.best.map(f1) ?? "–", t.best != nil && t.best == best),
                DeskCell(text: t.worst.map(f1) ?? "–"), .dim("\(t.stops + t.unknown + t.excluded)"), .dim(t.excluded == 0 ? "–" : "\(t.excluded)"),
            ]
            return DeskRow(id: i, cells: cells)
        }
    }
}
