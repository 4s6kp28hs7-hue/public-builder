import SwiftUI

// MARK: - Tabelle dei pannelli

/// I giri dei piloti a confronto: un clic sceglie il giro da disegnare.
struct LapTable: View {
    @ObservedObject var vm: ViewModel

    private var reference: Int? { vm.selected.first.flatMap { vm.chosenLap[$0.driver_number] } }

    static func numbers(_ vm: ViewModel) -> [Int] {
        Set(vm.selected.flatMap { d in (vm.lapsBy[d.driver_number] ?? []).map { $0.lap_number } }).sorted()
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        ForEach(Self.numbers(vm), id: \.self) { n in LapTableRow(vm: vm, number: n).id(n) }
                    } header: {
                        LapTableHeader(vm: vm)
                    }
                }
            }
            .onAppear { if let n = reference { reader.scrollTo(n, anchor: .center) } }
            .onChange(of: vm.chosenLap) { old, new in
                // Il giro appena scelto, o quello del riferimento, si porta in vista
                let changed: Int? = vm.selected.map { $0.driver_number }.first { old[$0] != new[$0] }
                if let n = changed.flatMap({ new[$0] }) ?? reference { reader.scrollTo(n, anchor: .center) }
            }
        }
        .accessibilityIdentifier("laps")
    }
}

struct LapTableHeader: View {
    static let cell: CGFloat = 128          // le colonne restano vicine anche in un pannello largo
    @ObservedObject var vm: ViewModel

    var body: some View {
        HStack(spacing: 4) {
            TermLabel("Lap", .lapTime).foregroundStyle(Theme.dim).frame(width: 30, alignment: .trailing)
            ForEach(vm.selected) { d in
                Text(d.label).bold().foregroundStyle(vm.color(for: d)).padding(.leading, 18).frame(maxWidth: Self.cell, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .font(Theme.small)
        .padding(.horizontal, 4)
        .frame(height: 18)
        .background(Theme.header)
        .overlay(alignment: .bottom) { HLine() }
    }
}

struct LapTableRow: View {
    @ObservedObject var vm: ViewModel
    let number: Int

    var body: some View {
        HStack(spacing: 4) {
            Text("\(number)").foregroundStyle(Theme.dim).frame(width: 30, alignment: .trailing)
            ForEach(vm.selected) { d in LapCell(vm: vm, driver: d, number: number) }
            Spacer(minLength: 0)
        }
        .font(Theme.small.monospacedDigit())
        .padding(.horizontal, 4)
        .frame(height: Theme.row)
        .background(Color.white.opacity(number % 2 == 0 ? 0.022 : 0))
    }
}

private struct LapCell: View {
    @ObservedObject var vm: ViewModel
    let driver: Driver
    let number: Int

    var body: some View {
        if let lap = vm.lap(number, of: driver), let t = lap.lap_duration {
            cell(lap, t)
        } else {
            Text("–").foregroundStyle(Theme.faint).padding(.leading, 18).frame(maxWidth: LapTableHeader.cell, alignment: .leading)
        }
    }

    private func cell(_ lap: Lap, _ t: Double) -> some View {
        let chosen: Bool = vm.chosenLap[driver.driver_number] == number
        let deleted: Bool = vm.isDeleted(lap, driver)
        let best: Bool = vm.fastest(driver)?.lap_number == number
        return Button { vm.chooseLap(driver, number) } label: {
            HStack(spacing: 4) {
                TyreLetter(compound: vm.compound(lap: number, of: driver))
                Text(fmtLap(t))
                    .fontWeight(best ? .bold : .regular)
                    .foregroundStyle(best ? (vm.drivers.first == driver ? Theme.best : Color.green) : deleted ? Theme.dim : Theme.text)
                    .strikethrough(deleted)
                Image(systemName: deleted ? "xmark.circle" : "arrow.up.right").font(.system(size: 8)).foregroundStyle(Theme.dim)
                    .opacity(deleted || lap.is_pit_out_lap == true ? 1 : 0).frame(width: 14)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.leading, 4)
            .frame(maxWidth: LapTableHeader.cell, minHeight: Theme.row, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle(on: chosen, tint: vm.color(for: driver)))
        .accessibilityLabel("\(driver.label), lap \(number), \(fmtLap(t))\(deleted ? ", deleted" : "")\(lap.is_pit_out_lap == true ? ", out lap" : "")")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// MARK: - Energia

/// Indizi di energia del giro, uno per riga.
struct EnergyPane: View {
    let cmp: Comparison
    let year: Int
    let cursor: CursorModel
    let focus: FocusModel
    let width: CGFloat

    private struct Row: Identifiable {
        let id: Int
        let driver: Int
        let event: EnergyEvent
    }

    private let columns: [DeskColumn] = [
        DeskColumn(title: "Driver", width: 36, leading: true),
        DeskColumn(title: "Clue", width: 88, term: .clipping, leading: true),
        DeskColumn(title: "Metres", width: 70, term: .distance),
        DeskColumn(title: "km/h", width: 30, term: .clipping),
        DeskColumn(title: "s", width: 24, rank: 1),
        DeskColumn(title: "In corner", width: 50, term: .corner, rank: 2),
    ]

    private var list: [Row] {
        let flat: [(Int, EnergyEvent)] = cmp.energy.enumerated().flatMap { i, list in list.map { (i, $0) } }.filter { $0.0 < cmp.count }
        return flat.sorted { $0.1.start < $1.1.start }.enumerated().map { Row(id: $0.offset, driver: $0.element.0, event: $0.element.1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if year < 2026 {
                PaneNote(text: "Needs laps from the 2026 season on, all of them.")
            } else if list.isEmpty {
                PaneNote(text: "No clues in the laps being compared.")
            } else {
                DeskTable(columns: columns, rows: list.map(row), width: width, id: "energy")
                PaneNote(text: "Speed loss: full throttle, yet slowing down. Clipping is a possible cause, not a certain one: recharging, active aero, wind or a climb look the same. Over a corner the clue is weak, and under 5 km/h apart two cars are equal.")
            }
        }
    }

    private func row(_ r: Row) -> DeskRow {
        let e: EnergyEvent = r.event
        let t: Trace = cmp.traces[r.driver]
        let cells: [DeskCell] = [
            DeskCell(text: t.name, color: t.color, bold: true),
            DeskCell(text: e.kind == .clipping ? "Speed loss" : "Lift and coast"),
            .dim(String(format: "%.0f–%.0f", e.start, e.end)),
            DeskCell(text: String(format: "%.0f", -e.speedLost)),
            .dim(f1(e.duration)),
            .dim(e.inCorner ? "yes" : "–"),
        ]
        return DeskRow(id: r.id, cells: cells, action: {
            cursor.value = e.start
            focus.set(e.start - 200...e.end + 200, label: "Energy", length: cmp.length)
        })
    }
}

// MARK: - Valori al cursore

struct CursorTable: View {
    let cmp: Comparison
    @ObservedObject var cursor: CursorModel
    let width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            if let d = cursor.value {
                let i: Int = cmp.index(at: d)
                head(i, clipping(at: d))
                CursorValues(cmp: cmp, index: i, width: width)
            } else {
                PaneNote(text: "Point at a chart or the track to read the values.")
            }
        }
    }

    private func head(_ i: Int, _ slowing: [Int]) -> some View {
        let near: Corner? = cmp.corners.first { ($0.lo...$0.hi).contains(i) }
        return HStack {
            Text(String(format: "%.0f m", cmp.grid[i])).fontWeight(.semibold).foregroundStyle(Theme.text)
            Text(fmtLap(cmp.traces[0].time[i])).foregroundStyle(Theme.dim)
            Spacer(minLength: 4)
            // Nella riga in alto: sotto la tabella, con cinque piloti, finiva fuori dal pannello
            if !slowing.isEmpty {
                HStack(spacing: 4) {
                    Text("Speed loss").foregroundStyle(Theme.dim)
                    ForEach(slowing, id: \.self) { k in Text(cmp.traces[k].name).fontWeight(.semibold).foregroundStyle(cmp.traces[k].color) }
                }
                .lineLimit(1)
            }
            if let near { Text("T\(near.label)").fontWeight(.semibold).foregroundStyle(Theme.dim) }
        }
        .font(Theme.small.monospacedDigit())
        .padding(.horizontal, 7)
        .frame(height: Theme.row)
    }

    private func clipping(at d: Double) -> [Int] {
        cmp.energy.indices.filter { k in
            k < cmp.count && cmp.energy[k].contains { $0.kind == .clipping && !$0.inCorner && $0.start <= d && d <= $0.end }
        }
    }
}

/// "+0.0" e "-0.0" sono lo stesso zero.
func zeroless(_ v: Double) -> String { abs(v) < 0.05 ? "0.0" : String(format: "%+.1f", v) }

/// Piloti per riga se ci stanno tutte le colonne, altrimenti grandezze per riga: nulla viene tagliato.
private struct CursorValues: View {
    let cmp: Comparison
    let index: Int
    let width: CGFloat

    private struct Quantity {
        let title: String
        let long: String
        let term: Term
        let width: CGFloat
        let rank: Int
    }

    private var quantities: [Quantity] {
        [Quantity(title: "km/h", long: "Speed, km/h", term: .speed, width: 26, rank: 0),
         Quantity(title: "throttle", long: "Throttle, %", term: .throttle, width: 38, rank: 0),
         Quantity(title: "brake", long: "Brake", term: .brake, width: 28, rank: 0),
         Quantity(title: "gear", long: "Gear", term: .gear, width: 24, rank: 2),
         Quantity(title: "g*", long: "Accel. (est.), g", term: .accel, width: 28, rank: 3),
         Quantity(title: cmp.count > 1 ? "delta" : "time", long: cmp.count > 1 ? "Delta, s" : "Time", term: .delta, width: 50, rank: 0)]
    }

    private func value(_ q: Int, _ k: Int) -> String {
        let t: Trace = cmp.traces[k]
        if t.missing[index] || (q > 4 && cmp.traces[0].missing[index]) { return q > 4 && k == 0 && cmp.count > 1 ? "ref." : "–" }
        switch q {
        case 0: return "\(Int(t.speed[index]))"
        case 1: return "\(Int(t.throttle[index]))"
        case 2: return t.brake[index] > 0 ? "on" : "off"
        case 3: return "\(Int(t.gear[index]))"
        case 4: return zeroless(Channel.accel.values(t)[index])
        default: return k == 0 ? (cmp.count > 1 ? "ref." : fmtLap(t.time[index])) : fmtSigned(t.time[index] - cmp.traces[0].time[index])
        }
    }

    private func color(_ q: Int, _ k: Int) -> Color {
        q == 2 && !cmp.traces[k].missing[index] && cmp.traces[k].brake[index] > 0 ? Color(red: 1, green: 0.4, blue: 0.36) : Theme.text
    }

    private var byDriver: [DeskColumn] {
        [DeskColumn(title: "", width: max(32, cmp.traces.map { nameWidth($0.name + " D") }.max() ?? 0), leading: true)] + quantities.map { DeskColumn(title: $0.title, width: $0.width, term: $0.term, rank: $0.rank) }
    }

    private var byQuantity: [DeskColumn] {
        [DeskColumn(title: "", width: 82, leading: true)] + cmp.traces.map { DeskColumn(title: $0.name, width: max(50, nameWidth($0.name))) }
    }

    /// Un giro ospite ha una sigla più lunga: la colonna si allarga invece di tagliarla.
    private func nameWidth(_ s: String) -> CGFloat { DeskMetrics.width(s, size: 11, weight: .bold) + 2 }

    var body: some View {
        if !DeskTableLayout.fits(byDriver, in: width), DeskTableLayout(byQuantity, width: width).total <= width {
            DeskTable(columns: byQuantity, rows: quantityRows, width: width, id: "cursor")
        } else {
            DeskTable(columns: byDriver, rows: driverRows, width: width, id: "cursor")
        }
    }

    private var driverRows: [DeskRow] {
        cmp.traces.indices.map { k in
            let t: Trace = cmp.traces[k]
            let open: Bool = t.drs[index] >= 10
            let first = DeskCell(text: open ? t.name + " D" : t.name, color: open ? Color.green : t.color, bold: true)
            return DeskRow(id: k, cells: [first] + quantities.indices.map { DeskCell(text: value($0, k), color: color($0, k)) })
        }
    }

    private var quantityRows: [DeskRow] {
        quantities.indices.map { q in
            DeskRow(id: q, cells: [.name(quantities[q].long, quantities[q].term)] + cmp.traces.indices.map { DeskCell(text: value(q, $0), color: color(q, $0)) })
        }
    }
}
