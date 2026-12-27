import SwiftUI

// MARK: - Tabelle dei pannelli

/// I giri dei piloti a confronto: un clic sceglie il giro da disegnare.
struct LapTable: View {
    @ObservedObject var vm: ViewModel

    static func numbers(_ vm: ViewModel) -> [Int] {
        Set(vm.selected.flatMap { d in (vm.lapsBy[d.driver_number] ?? []).map { $0.lap_number } }).sorted()
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(Self.numbers(vm), id: \.self) { n in LapTableRow(vm: vm, number: n) }
                } header: {
                    LapTableHeader(vm: vm)
                }
            }
        }
        .accessibilityIdentifier("laps")
    }
}

struct LapTableHeader: View {
    @ObservedObject var vm: ViewModel

    var body: some View {
        HStack(spacing: 4) {
            TermLabel("Giro", .lapTime).foregroundStyle(Theme.dim).frame(width: 30, alignment: .trailing)
            ForEach(vm.selected) { d in
                Text(d.label).bold().foregroundStyle(vm.color(for: d)).frame(maxWidth: .infinity)
            }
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
            Text("–").foregroundStyle(Theme.faint).frame(maxWidth: .infinity)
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
                    .foregroundStyle(best ? Color.green : deleted ? Theme.dim : Theme.text)
                    .strikethrough(deleted)
                if lap.is_pit_out_lap == true { Image(systemName: "arrow.up.right").font(.system(size: 8)).foregroundStyle(Theme.dim) }
                if deleted { Image(systemName: "xmark.circle").font(.system(size: 8)).foregroundStyle(Theme.dim) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: Theme.row)
        }
        .buttonStyle(RowButtonStyle(on: chosen, tint: vm.color(for: driver)))
        .accessibilityLabel("\(driver.label), giro \(number), \(fmtLap(t))\(deleted ? ", cancellato" : "")\(lap.is_pit_out_lap == true ? ", uscita dai box" : "")")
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
        DeskColumn(title: "Pilota", width: 36, leading: true),
        DeskColumn(title: "Indizio probabile", width: 88, term: .clipping, leading: true),
        DeskColumn(title: "Metri", width: 70, term: .distance),
        DeskColumn(title: "km/h", width: 30, term: .clipping),
        DeskColumn(title: "s", width: 24, rank: 1),
        DeskColumn(title: "In curva", width: 42, term: .corner, rank: 2),
    ]

    private var list: [Row] {
        let flat: [(Int, EnergyEvent)] = cmp.energy.enumerated().flatMap { i, list in list.map { (i, $0) } }.filter { $0.0 < cmp.count }
        return flat.sorted { $0.1.start < $1.1.start }.enumerated().map { Row(id: $0.offset, driver: $0.element.0, event: $0.element.1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if year < 2026 {
                PaneNote(text: "Disponibile dalla stagione 2026.")
            } else if list.isEmpty {
                PaneNote(text: "Nessun indizio nei giri a confronto.")
            } else {
                DeskTable(columns: columns, rows: list.map(row), width: width, id: "energy")
                PaneNote(text: "Stime: la carica della batteria non è un dato pubblico. Chi tocca una curva è un indizio debole.")
            }
        }
    }

    private func row(_ r: Row) -> DeskRow {
        let e: EnergyEvent = r.event
        let t: Trace = cmp.traces[r.driver]
        let cells: [DeskCell] = [
            DeskCell(text: t.name, color: t.color, bold: true),
            DeskCell(text: e.kind == .clipping ? "Clipping" : "Lift and coast"),
            .dim(String(format: "%.0f–%.0f", e.start, e.end)),
            DeskCell(text: String(format: "%.0f", -e.speedLost)),
            .dim(f1(e.duration)),
            .dim(e.inCorner ? "sì" : "–"),
        ]
        return DeskRow(id: r.id, cells: cells, action: {
            cursor.value = e.start
            focus.set(e.start - 200...e.end + 200, label: "Energia", length: cmp.length)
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
                head(i)
                CursorValues(cmp: cmp, index: i, width: width)
                ForEach(clipping(at: d), id: \.self) { k in
                    Text("\(cmp.traces[k].name): clipping probabile").font(Theme.small).foregroundStyle(cmp.traces[k].color)
                        .padding(.horizontal, 7).frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                }
            } else {
                PaneNote(text: "Passa sul grafico o sulla pista per leggere i valori.")
            }
        }
    }

    private func head(_ i: Int) -> some View {
        let near: Corner? = cmp.corners.first { ($0.lo...$0.hi).contains(i) }
        return HStack {
            Text(String(format: "%.0f m", cmp.grid[i])).fontWeight(.semibold).foregroundStyle(Theme.text)
            Spacer(minLength: 4)
            if let near { Text("Curva \(near.label)").fontWeight(.semibold).foregroundStyle(near.kind.color) }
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
        [Quantity(title: "km/h", long: "Velocità, km/h", term: .speed, width: 26, rank: 0),
         Quantity(title: "gas", long: "Gas, %", term: .throttle, width: 24, rank: 0),
         Quantity(title: "freno", long: "Freno", term: .brake, width: 28, rank: 0),
         Quantity(title: "m.", long: "Marcia", term: .gear, width: 14, rank: 2),
         Quantity(title: "g*", long: "Acc. stimata, g", term: .accel, width: 28, rank: 3),
         Quantity(title: cmp.count > 1 ? "distacco" : "tempo", long: cmp.count > 1 ? "Distacco, s" : "Tempo", term: .delta, width: 50, rank: 0)]
    }

    private func value(_ q: Int, _ k: Int) -> String {
        let t: Trace = cmp.traces[k]
        switch q {
        case 0: return "\(Int(t.speed[index]))"
        case 1: return "\(Int(t.throttle[index]))"
        case 2: return t.brake[index] > 0 ? "sì" : "–"
        case 3: return "\(Int(t.gear[index]))"
        case 4: return String(format: "%+.1f", Channel.accel.values(t)[index])
        default: return k == 0 ? fmtLap(t.time[index]) : fmtSigned(t.time[index] - cmp.traces[0].time[index])
        }
    }

    private func color(_ q: Int, _ k: Int) -> Color {
        q == 2 && cmp.traces[k].brake[index] > 0 ? Color(red: 1, green: 0.4, blue: 0.36) : Theme.text
    }

    private var byDriver: [DeskColumn] {
        [DeskColumn(title: "", width: 34, leading: true)] + quantities.map { DeskColumn(title: $0.title, width: $0.width, term: $0.term, rank: $0.rank) }
    }

    private var byQuantity: [DeskColumn] {
        [DeskColumn(title: "", width: 82, leading: true)] + cmp.traces.map { DeskColumn(title: $0.name, width: 50) }
    }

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
