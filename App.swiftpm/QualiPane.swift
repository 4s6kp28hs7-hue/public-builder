import SwiftUI

// MARK: - Qualifica: una tabella sola, dal riepilogo ai settori di ogni parte
// La selezione è quella comune: un clic su una riga aggiunge o toglie il pilota dal confronto.

struct QualiPane: View {
    @ObservedObject var vm: ViewModel
    let width: CGFloat
    @State private var part = -1                    // -1: riepilogo, poi Q1, Q2, Q3

    static func names(_ r: QualiResult, _ s: Session?) -> [String] {
        guard r.segments > 1 else { return ["Session"] }
        let sprint: Bool = (s?.session_name ?? "").lowercased().contains("sprint")
        return (1...3).map { (sprint ? "SQ" : "Q") + "\($0)" }
    }

    private var isQuali: Bool {
        let n: String = (vm.session?.session_name ?? "").lowercased()
        return n.contains("qualif") || n.contains("shootout")
    }

    var body: some View {
        if let r = vm.qualiResult, !r.rows.isEmpty {
            VStack(spacing: 0) {
                bar(r)
                ScrollView {
                    VStack(spacing: 0) {
                        QualiTable(vm: vm, result: r, part: shown(r), width: width)
                        PaneNote(text: note(r))
                    }
                }
            }
        } else if vm.qualiResult != nil {
            PaneNote(text: "No valid laps in this session.")
        } else {
            PartNote(vm: vm, part: .qualifica, wait: "Analysing the session's laps…")
        }
    }

    private func shown(_ r: QualiResult) -> Int { r.segments == 1 ? 0 : min(part, r.segments - 1) }

    private func note(_ r: QualiResult) -> String {
        (isQuali ? "" : "Not a qualifying session: this is each driver's best lap. ") + r.note
    }

    private func bar(_ r: QualiResult) -> some View {
        let names: [String] = Self.names(r, vm.session)
        let rows: [QualiRow] = vm.selected.compactMap { d in r.rows.first { $0.id == d.driver_number } }
        return ThinBar {
            if r.segments > 1 {
                Button("Summary") { part = -1 }.buttonStyle(BarButtonStyle(on: part < 0)).accessibilityIdentifier("quali.all")
                ForEach(names.indices, id: \.self) { i in
                    Button(names[i]) { part = i }.buttonStyle(BarButtonStyle(on: part == i)).accessibilityIdentifier("quali.\(names[i])")
                }
                VLine().frame(height: 14)
            }
            Button("Compare these laps") { Task { await vm.compareFromQuali(rows, segment: part < 0 ? r.segments - 1 : part) } }
                .buttonStyle(BarButtonStyle(framed: true))
                .disabled(rows.isEmpty)
                .accessibilityIdentifier("quali.compare")
        }
    }
}

/// Attesa, errore con "Retry", o invito ad aprire una sessione: uguale per tutte le analisi.
struct PartNote: View {
    @ObservedObject var vm: ViewModel
    let part: DataPart
    let wait: String

    var body: some View {
        if vm.session == nil {
            PaneNote(text: "Open a session with ⌘O.")
        } else if let e = vm.partErrors[part] {
            HStack(spacing: 4) {
                PaneNote(text: e, kind: .problem)
                Button("Retry") { Task { await vm.load(part) } }.buttonStyle(BarButtonStyle(on: true)).padding(.trailing, 6)
                    .accessibilityIdentifier("part.retry")
            }
        } else {
            PaneNote(text: wait, kind: .wait)
        }
    }
}

struct QualiTable: View {
    @ObservedObject var vm: ViewModel
    let result: QualiResult
    let part: Int                                   // -1: riepilogo
    let width: CGFloat
    var limit = 99

    var body: some View {
        if part < 0 {
            DeskTable(columns: summaryColumns, rows: summaryRows, width: width, id: "quali.table")
        } else {
            DeskTable(columns: partColumns, rows: partRows, width: width, id: "quali.table")
        }
    }

    private func row(_ r: QualiRow, _ cells: [DeskCell], lap: Int?) -> DeskRow {
        let vm = vm
        return DeskRow(id: r.id, cells: cells, on: vm.selected.contains(r.driver), tint: r.color,
                       menu: { driverMenu(vm, r.driver, lap: lap) }, action: { vm.toggle(r.driver) })
    }

    // MARK: Riepilogo

    private var summaryColumns: [DeskColumn] {
        let names: [String] = QualiPane.names(result, vm.session)
        var out: [DeskColumn] = [DeskColumn(title: "", width: 16), DeskColumn(title: "Driver", width: 44, leading: true)]
        for i in names.indices {
            let rank: Int = i == names.count - 1 ? 0 : i == 0 ? 2 : 1       // stretto: resta l'ultima parte
            out.append(DeskColumn(title: names[i], width: 66, term: .segment, rank: rank))
        }
        out.append(DeskColumn(title: "Gap in part", width: 56, term: .lapTime))
        return out
    }

    /// Quanti passano ogni parte: 10 in Q3, la metà degli altri esce in Q1. Chi arriva in Q3 e non segna un tempo sposta il
    /// conto: allora la linea non si disegna, invece di dare per eliminato chi non lo è.
    private var passed: Set<Int> {
        result.segments == 3 ? [10, 10 + max(vm.drivers.count - 10, 0) / 2] : []
    }

    private var summaryRows: [DeskRow] {
        let best: [Double?] = (0..<result.segments).map { s in result.rows.compactMap { $0.best(s)?.time }.min() }
        return result.rows.prefix(limit).enumerated().map { i, r in
            let last: Int = r.lastSegment ?? 0
            var cells: [DeskCell] = [.dim("\(i + 1)"), DeskCell(text: r.driver.label, bold: true, mark: r.color)]
            for s in 0..<result.segments {
                let t: Double? = r.best(s)?.time
                var c: DeskCell = .best(t.map(fmtLap) ?? "–", t != nil && t == best[s])
                if s < last, t != best[s] { c.color = Theme.dim }           // conta l'ultima parte disputata
                c.tyre = t == nil || s >= r.compounds.count ? nil : r.compounds[s]
                cells.append(c)
            }
            let gap: Double? = r.best(last).flatMap { l in best[last].map { l.time - $0 } }
            cells.append(.dim(gap.map { $0 < 0.0005 ? "–" : fmtSigned($0) } ?? "–"))
            var out: DeskRow = row(r, cells, lap: r.best(last)?.lap)
            out.cut = i > 0 && (result.rows[i - 1].lastSegment ?? 0) > last && passed.contains(i)
            return out
        }
    }

    // MARK: Una parte

    private let partColumns: [DeskColumn] = [
        DeskColumn(title: "", width: 16),
        DeskColumn(title: "Driver", width: 44, leading: true),
        DeskColumn(title: "Time", width: 66, term: .lapTime),
        DeskColumn(title: "Gap", width: 48, term: .lapTime),
        DeskColumn(title: "S1", width: 42, term: .sector, rank: 2),
        DeskColumn(title: "S2", width: 42, term: .sector, rank: 2),
        DeskColumn(title: "S3", width: 42, term: .sector, rank: 2),
        DeskColumn(title: "Ideal", width: 54, term: .idealLap, rank: 3),
        DeskColumn(title: "To find", width: 42, term: .idealLap, rank: 1),
        DeskColumn(title: "Lap", width: 24, term: .lapTime, rank: 4),
    ]

    private var partRows: [DeskRow] {
        let rows: [QualiRow] = result.rows.filter { $0.best(part) != nil }
            .sorted { ($0.best(part)?.time ?? 0) < ($1.best(part)?.time ?? 0) }
        let laps: [QLap] = rows.compactMap { $0.best(part) }
        let s1: Double? = laps.compactMap { $0.s1 }.min()
        let s2: Double? = laps.compactMap { $0.s2 }.min()
        let s3: Double? = laps.compactMap { $0.s3 }.min()
        let ideal: [Int: IdealItem] = Dictionary(idealItems(rows, seg: part).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let first: Double = laps.first?.time ?? 0
        let widest: Double = max((laps.last?.time ?? 0) - first, 0.001)
        return zip(rows, laps).prefix(limit).enumerated().map { i, pair in
            let (r, l) = pair
            var time: DeskCell = .best(fmtLap(l.time), i == 0)
            time.tyre = part < r.compounds.count ? r.compounds[part] : nil
            var gap: DeskCell = .dim(i == 0 ? "–" : fmtSigned(l.time - first))
            gap.bar = (l.time - first) / widest
            var cells: [DeskCell] = [.dim("\(i + 1)"), DeskCell(text: r.driver.label, bold: true, mark: r.color), time, gap]
            cells.append(sector(l.s1, s1))
            cells.append(sector(l.s2, s2))
            cells.append(sector(l.s3, s3))
            cells.append(.dim(ideal[r.id].map { fmtLap($0.ideal) } ?? "–"))
            cells.append(DeskCell(text: ideal[r.id].map { $0.gain < 0.0005 ? "0" : f3($0.gain) } ?? "–"))
            cells.append(.dim("\(l.lap)"))
            return row(r, cells, lap: l.lap)
        }
    }

    private func sector(_ v: Double?, _ best: Double?) -> DeskCell { .best(v.map(f3) ?? "–", v != nil && v == best) }
}
