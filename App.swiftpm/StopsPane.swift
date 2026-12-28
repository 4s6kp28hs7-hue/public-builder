import SwiftUI

// MARK: - Soste: quanto è costato fermarsi

struct StopsPane: View {
    @ObservedObject var vm: ViewModel
    let size: CGSize
    let options: PaneOptions
    var still = false
    private var teams: Bool { options.has("teams") }

    var body: some View {
        AnalysisGate(vm: vm, raceOnly: true, still: still) { a in
            if !a.source.hasPits {
                PaneNote(text: "Pit stops not available for this session.", kind: .problem)
            } else if a.costs.isEmpty {
                PaneNote(text: "No pit stops in this race.")
            } else {
                VStack(spacing: 0) {
                    if !still { bar(a) }
                    PaneScroll(still: still) {
                        VStack(spacing: 0) {
                            if teams { TeamStops(teams: a.teams, width: size.width) } else { StopTable(vm: vm, analysis: a, width: size.width) }
                            PaneNote(text: teams
                                     ? (a.teams.contains { $0.stops > 0 } ? "Time stationary, without stops that served a penalty." : "Stationary times are not published for this race.")
                                     : "Loss: time lost against each driver’s own clean laps before and after. Under SC or VSC, against the cars that stayed out: indicative.")
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("stops")
    }

    private func bar(_ a: SessionAnalysis) -> some View {
        ThinBar {
            Button("Every stop") { options.pick(nil, off: ["teams"]) }.buttonStyle(BarButtonStyle(on: !teams)).accessibilityIdentifier("stops.all")
            Button("Teams") { options.pick("teams", off: []) }.buttonStyle(BarButtonStyle(on: teams)).accessibilityIdentifier("stops.teams")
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
