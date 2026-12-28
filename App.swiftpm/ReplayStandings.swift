import SwiftUI

// MARK: - Classifica da muretto
// Se il pannello è stretto le colonne spariscono dalla meno importante: posizione e pilota restano sempre.
// In gara servono 498 pt per tutte; a 460 pt ci sono distacchi, gomma, ultimo, stato e settori.

struct StandingsPane: View {
    @ObservedObject var window: WindowState
    @ObservedObject var replay: ReplayModel

    var body: some View {
        ReplayGate(window: window, replay: replay, id: "standings",
                   text: "The order minute by minute: gaps, sectors, tyres and pit stops.") {
            GeometryReader { g in
                StandingsTable(vm: window.vm, replay: replay, info: window.hasLapPanes, columns: StandingColumn.fitting(g.size.width, race: replay.isRace))
            }
        }
    }
}

enum StandingColumn: String, CaseIterable, Identifiable {
    case gap, ahead, last, best, sectors, tyre, stops, lap, condition          // da sinistra a destra
    var id: String { rawValue }

    static let fixed: CGFloat = 70                                              // posizione, colore, pilota
    static let sector: CGFloat = 42

    var width: CGFloat {
        switch self {
        case .gap, .ahead: return 54
        case .last, .best: return 58
        case .sectors: return 3 * Self.sector
        case .tyre: return 48
        case .stops: return 34
        case .lap: return 28
        case .condition: return 50
        }
    }

    func title(race: Bool) -> String {
        switch self {
        case .gap: return "Gap"
        case .ahead: return "Interval"
        case .last: return "Last"
        case .best: return race ? "Best" : "Time"
        case .sectors, .condition: return ""
        case .tyre: return "Tyre"
        case .stops: return "Stops"
        case .lap: return "Lap"
        }
    }

    private static let raceOrder: [StandingColumn] = [.gap, .ahead, .tyre, .last, .condition, .sectors, .stops, .best, .lap]
    private static let timedOrder: [StandingColumn] = [.best, .gap, .condition, .tyre, .last, .sectors, .ahead, .lap]
    private static let timedShown: [StandingColumn] = [.best, .gap, .ahead, .last, .sectors, .tyre, .lap, .condition]

    static func fitting(_ width: CGFloat, race: Bool) -> [StandingColumn] {
        var room = width - fixed
        var keep: Set<StandingColumn> = []
        for c in race ? raceOrder : timedOrder {
            guard room >= c.width else { break }
            room -= c.width
            keep.insert(c)
        }
        let shown = race ? allCases : timedShown
        return shown.filter { keep.contains($0) }
    }
}

private struct StandingsTable: View {
    @ObservedObject var vm: ViewModel
    @ObservedObject var replay: ReplayModel
    let info: Bool                      // la barra in alto lo dice già, se il foglio è solo del replay
    let columns: [StandingColumn]
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let s = replay.state
        VStack(spacing: 0) {
            if info {
                ReplayInfoLine(state: s, total: replay.totalLaps, part: replay.partName)
                HLine()
            }
            StandingsHeader(columns: columns, race: replay.isRace)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(StandingRow.rows(s)) { r in
                        // Sotto la linea si è fuori, se finisse adesso
                        row(r).overlay(alignment: .bottom) {
                            if r.isLastThrough { Rectangle().fill(Color.red.opacity(0.8)).frame(height: 1).allowsHitTesting(false) }
                        }
                    }
                }
                // Chi guadagna una posizione scivola nella nuova riga
                .animation(calm ? nil : .easeInOut(duration: 0.4), value: s.drivers.map { $0.driver })
            }
        }
        .font(Theme.small.monospacedDigit())
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("standings")
    }

    private func row(_ r: StandingRow) -> some View {
        let name = replay.label(r.id)
        let tint = replay.tint(r.id, vm)
        let on = vm.selected.contains { $0.driver_number == r.id }
        return Button { replay.pick(r.id, vm) } label: {
            StandingLine(row: r, name: name, tint: tint, columns: columns).equatable()
        }
        .buttonStyle(RowButtonStyle(on: on, tint: tint))
        .accessibilityIdentifier("standings.\(name)")
        .accessibilityLabel(r.spoken(replay.drivers[r.id]?.full_name ?? name))
        .accessibilityAddTraits(on ? .isSelected : [])
        .deskContext { menu(r.id, name, on) }
    }

    private func menu(_ number: Int, _ name: String, _ on: Bool) -> [DeskItem] {
        guard let d = vm.drivers.first(where: { $0.driver_number == number }) else { return [] }
        var items = [DeskItem(on ? "Remove from comparison" : "Add to comparison") { vm.toggle(d) }]
        if on { items.append(DeskItem("Use as reference") { vm.makeReference(d) }) }
        items.append(DeskItem("Only \(name)") { vm.solo(d) })
        return items
    }
}

private struct StandingsHeader: View {
    let columns: [StandingColumn]
    let race: Bool

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: StandingColumn.fixed)
            ForEach(columns) { c in
                if c == .sectors {
                    ForEach(1..<4, id: \.self) { Text("S\($0)").frame(width: StandingColumn.sector, alignment: .trailing) }
                } else {
                    Text(c.title(race: race)).frame(width: c.width, alignment: .trailing)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .frame(height: Theme.row)
        .background(Theme.header)
        .accessibilityHidden(true)
    }
}

/// Una riga pronta da scrivere: testi e colori, nessuna logica nella vista.
struct StandingRow: Equatable, Identifiable {
    enum Mark { case none, slow, personal, overall }

    struct Cell: Equatable {
        var text = "–"
        var mark = Mark.none
    }

    let id: Int                         // numero del pilota
    let place: Int?                     // nil: ancora senza un tempo
    var gap = ""
    var ahead = ""
    var last = Cell()
    var best = Cell()
    var sectors: [Cell] = []
    var compound: String?
    var tyreAge: Int?
    var stops = 0
    var lap: Int?
    var inPit = false
    var stopped = false
    var out: Int?                       // eliminato in Q1 o Q2
    var isLastThrough = false

    init(id: Int, place: Int?) {
        self.id = id
        self.place = place
    }

    static func rows(_ s: SessionState) -> [StandingRow] {
        s.drivers.indices.map { i in
            let d = s.drivers[i]
            var r = StandingRow(id: d.driver, place: d.place)
            if i > 0 {
                r.gap = ReplayText.gap(d.toLeader) ?? "–"
                r.ahead = ReplayText.gap(d.toAhead) ?? "–"
            }
            let all: Double? = d.out == nil ? s.bestLap : nil           // il viola è della parte aperta
            r.last = lap(d.lastLap, own: d.bestLap, all: all)
            r.best = lap(d.bestLap, own: nil, all: all)
            r.sectors = (0..<3).map { sector(d, s, $0) }
            r.compound = d.compound
            r.tyreAge = d.tyreAge
            r.stops = d.stops
            r.lap = d.lap
            r.inPit = d.inPit
            r.stopped = d.stopped
            r.out = d.out
            r.isLastThrough = s.through == i + 1
            return r
        }
    }

    private static func same(_ a: Double, _ b: Double?) -> Bool { b.map { a <= $0 + 0.0005 } ?? false }

    private static func lap(_ t: Double?, own: Double?, all: Double?) -> Cell {
        guard let t else { return Cell() }
        return Cell(text: fmtLap(t), mark: same(t, all) ? .overall : same(t, own) ? .personal : .none)
    }

    private static func sector(_ d: DriverState, _ s: SessionState, _ i: Int) -> Cell {
        guard d.sectors.indices.contains(i), let t = d.sectors[i] else { return Cell() }
        let own = d.bestSectors.indices.contains(i) ? d.bestSectors[i] : nil
        let all = d.out == nil && s.bestSectors.indices.contains(i) ? s.bestSectors[i] : nil
        return Cell(text: f3(t), mark: same(t, all) ? .overall : same(t, own) ? .personal : .slow)
    }

    func spoken(_ name: String) -> String {
        var p = [place.map { "\($0), \(name)" } ?? name]
        if !gap.isEmpty { p.append("gap \(gap)") }
        if let c = ReplayLoad.tyreName(compound) { p.append("\(c) tyres" + (tyreAge.map { ", \($0) \($0 == 1 ? "lap" : "laps") old" } ?? "")) }
        p.append("last lap \(last.text)")
        if inPit { p.append("in the pits") }
        if let out { p.append("eliminated in part \(out)") }
        if stopped { p.append("likely stopped") }
        return p.joined(separator: ", ")
    }
}

private struct StandingLine: View, Equatable {
    let row: StandingRow
    let name: String
    let tint: Color
    let columns: [StandingColumn]

    var body: some View {
        HStack(spacing: 0) {
            Text(row.place.map { "\($0)" } ?? "").foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
            Rectangle().fill(tint).frame(width: 3, height: 12).padding(.horizontal, 6)
            Text(name).fontWeight(.semibold).frame(width: StandingColumn.fixed - 33, alignment: .leading)
            ForEach(columns) { cell($0) }
            Spacer(minLength: 0)
        }
        .frame(height: Theme.row)
        .opacity(row.stopped || row.out != nil ? 0.45 : 1)
    }

    @ViewBuilder
    private func cell(_ c: StandingColumn) -> some View {
        switch c {
        case .gap: text(row.gap, c, .primary)
        case .ahead: text(row.ahead, c, .secondary)
        case .last: time(row.last, c.width)
        case .best: time(row.best, c.width)
        case .sectors: ForEach(0..<3, id: \.self) { i in time(row.sectors[i], StandingColumn.sector) }
        case .tyre: tyre
        case .stops: text(row.stops == 0 ? "" : "\(row.stops)", c, .primary)
        case .lap: text(row.lap.map { "\($0)" } ?? "", c, .secondary)
        case .condition: condition
        }
    }

    private func text(_ t: String, _ c: StandingColumn, _ color: Color) -> some View {
        Text(t).foregroundStyle(color).frame(width: c.width, alignment: .trailing)
    }

    private func time(_ t: StandingRow.Cell, _ width: CGFloat) -> some View {
        Text(t.text).fontWeight(t.mark == .overall ? .bold : .regular).foregroundStyle(color(t.mark)).frame(width: width, alignment: .trailing)
    }

    private func color(_ m: StandingRow.Mark) -> Color {
        switch m {
        case .none: return .primary
        case .slow: return ReplayTint.yellow
        case .personal: return ReplayTint.green
        case .overall: return ReplayTint.purple
        }
    }

    private var tyre: some View {
        HStack(spacing: 3) {
            if let c = row.compound {
                Text(ReplayLoad.tyreName(c) == nil ? "?" : String(normCompound(c).prefix(1)))
                    .fontWeight(.bold).foregroundStyle(compoundColor(c))
            }
            Text(row.tyreAge.map { "\($0)" } ?? "").foregroundStyle(.secondary).frame(width: 15, alignment: .trailing)
        }
        .frame(width: StandingColumn.tyre.width, alignment: .trailing)
    }

    private var condition: some View {
        Text(row.stopped ? "stopped*" : row.inPit ? "pit" : "")
            .foregroundStyle(row.stopped ? Color.secondary : ReplayTint.blue)
            .frame(width: StandingColumn.condition.width, alignment: .trailing)
            .help(row.stopped ? "Inferred: no new lap for too long" : "")
    }
}
