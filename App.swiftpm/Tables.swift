import SwiftUI

// MARK: - Tabelle dei pannelli

/// I giri dei piloti a confronto: un clic sceglie il giro da disegnare.
struct LapTable: View {
    @ObservedObject var vm: ViewModel

    var body: some View {
        let numbers = Set(vm.selected.flatMap { d in (vm.lapsBy[d.driver_number] ?? []).map { $0.lap_number } }).sorted()
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(numbers, id: \.self) { n in
                        HStack(spacing: 6) {
                            Text("\(n)").foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                            ForEach(vm.selected) { cell($0, n) }
                        }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text("Giro").foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                        ForEach(vm.selected) { d in
                            Text(d.label).bold().foregroundStyle(vm.color(for: d)).frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 2)
                    .background(Theme.header)
                }
            }
            .font(Theme.small.monospacedDigit())
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func cell(_ d: Driver, _ n: Int) -> some View {
        if let lap = vm.lap(n, of: d), let t = lap.lap_duration {
            let chosen = vm.chosenLap[d.driver_number] == n
            let deleted = vm.isDeleted(lap, d)
            let best = vm.fastest(d)?.lap_number == n
            Button { vm.chooseLap(d, n) } label: {
                HStack(spacing: 6) {
                    if let c = vm.compound(lap: n, of: d) {
                        Text(String(normCompound(c).prefix(1))).font(.caption2.bold()).foregroundStyle(compoundColor(c)).frame(width: 12)
                    }
                    Text(fmtLap(t))
                        .fontWeight(best ? .bold : .regular)
                        .foregroundStyle(best ? Color.green : deleted ? Color.secondary : Color.primary)
                        .strikethrough(deleted)
                    if lap.is_pit_out_lap == true { Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(.secondary).help("Uscita dai box") }
                    if deleted { Image(systemName: "xmark.circle").font(.caption2).foregroundStyle(.secondary).help("Cancellato dalla direzione gara") }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 18)
                .background(chosen ? vm.color(for: d).opacity(0.3) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(d.label), giro \(n), \(fmtLap(t))\(deleted ? ", cancellato" : "")")
            .accessibilityAddTraits(chosen ? .isSelected : [])
        } else {
            Text("–").foregroundStyle(.tertiary).frame(maxWidth: .infinity, minHeight: 18)
        }
    }
}

/// Indizi di energia del giro, uno per riga.
struct EnergyCard: View {
    let cmp: Comparison
    let year: Int
    let cursor: CursorModel
    let focus: FocusModel

    static let note = "Stima: gas a fondo, niente freno, ma la velocità cala di almeno 5 km/h. Succede quando la parte elettrica smette di spingere, ma anche in salita, col vento o in una curva in pieno (barra più chiara). La carica della batteria non è un dato pubblico."

    private struct Row: Identifiable {
        let id: Int
        let driver: Int
        let event: EnergyEvent
    }

    private var rows: [Row] {
        cmp.energy.enumerated()
            .flatMap { i, list in list.map { (i, $0) } }
            .sorted { $0.1.start < $1.1.start }
            .enumerated().map { Row(id: $0.offset, driver: $0.element.0, event: $0.element.1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "Indizi di energia", unit: "stimati", info: Self.note
                       + " Il lift and coast è gas chiuso da alta velocità prima di frenare.", onExpand: nil)
            if year < 2026 {
                Text("Disponibile dalla stagione 2026.").foregroundStyle(.secondary)
            } else if rows.isEmpty {
                Text("Nessun indizio nei giri a confronto.").foregroundStyle(.secondary)
            }
            ForEach(rows) { r in
                Button { show(r.event) } label: { line(r) }
                    .buttonStyle(.plain)
            }
        }
        .font(.footnote)
        .card()
    }

    private func line(_ r: Row) -> some View {
        let e = r.event
        let clipping = e.kind == .clipping
        return HStack(spacing: 10) {
            Text(cmp.traces[r.driver].name).bold().foregroundStyle(cmp.traces[r.driver].color).frame(width: 44, alignment: .leading)
            Text(clipping ? "Clipping probabile" : "Lift and coast probabile")
            Text(String(format: "%.0f–%.0f m", e.start, e.end)).foregroundStyle(.secondary)
            if clipping && e.inCorner { Text("tocca una curva: indizio debole").foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            Text(String(format: "%.0f km/h · %.1f s", -e.speedLost, e.duration))
        }
        .monospacedDigit()
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private func show(_ e: EnergyEvent) {
        cursor.value = e.start
        focus.set(e.start - 200...e.end + 200, label: "Energia", length: cmp.length)
    }
}

struct CursorTable: View {
    let cmp: Comparison
    @ObservedObject var cursor: CursorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let d = cursor.value {
                values(cmp.index(at: d), d)
            } else {
                Text("Passa sul grafico o sulla pista per leggere i valori.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func values(_ i: Int, _ d: Double) -> some View {
        let near = cmp.corners.first { ($0.lo...$0.hi).contains(i) }
        HStack {
            Text(String(format: "%.0f m", cmp.grid[i])).font(Theme.body.weight(.semibold)).monospacedDigit()
            Spacer()
            if let near { Text("Curva \(near.label)").font(Theme.small.weight(.semibold)).foregroundStyle(near.kind.color) }
        }
        Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
            GridRow {
                Text("")
                Text("km/h")
                Text("gas")
                Text("freno")
                Text("m.")
                Text("g*").help("Accelerazione longitudinale stimata dalla velocità")
                Text(cmp.count > 1 ? "distacco" : "tempo")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            ForEach(cmp.traces.indices, id: \.self) { row(cmp.traces[$0], $0, i) }
        }
        .font(Theme.small.monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        ForEach(clipping(at: d), id: \.self) { k in
            Label("\(cmp.traces[k].name): clipping probabile", systemImage: "bolt.slash")
                .font(.caption).foregroundStyle(cmp.traces[k].color)
        }
    }

    private func row(_ t: Trace, _ k: Int, _ i: Int) -> some View {
        GridRow {
            HStack(spacing: 4) {
                Text(t.name).bold().foregroundStyle(t.color)
                if t.drs[i] >= 10 { Text("DRS").font(.caption2.bold()).foregroundStyle(.green) }
            }
            .gridColumnAlignment(.leading)
            Text("\(Int(t.speed[i]))")
            Text("\(Int(t.throttle[i]))%")
            Text(t.brake[i] > 0 ? "sì" : "–").foregroundStyle(t.brake[i] > 0 ? Color.red : Color.secondary)
            Text("\(Int(t.gear[i]))")
            Text(String(format: "%+.1f", Channel.accel.values(t)[i]))
            Text(k == 0 ? fmtLap(t.time[i]) : fmtSigned(t.time[i] - cmp.traces[0].time[i]))
        }
    }

    private func clipping(at d: Double) -> [Int] {
        cmp.energy.indices.filter { k in
            k < cmp.count && cmp.energy[k].contains { $0.kind == .clipping && !$0.inCorner && $0.start <= d && d <= $0.end }
        }
    }
}
