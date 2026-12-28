import SwiftUI

// MARK: - Previsioni: solo con ciò che si sapeva prima della sessione
// Il metodo semplice resta in vista finché la versione 1 non lo batte in modo chiaro (decisione 20).

@MainActor
final class ForecastModel: ObservableObject {
    static let shared = ForecastModel()

    enum State {
        case idle
        case loading
        case failed(String)
        case ready(ForecastReport, names: [Int: Driver], from: String)
    }

    /// Per sessione: due finestre possono guardare due gare diverse.
    @Published private(set) var states: [Int: State] = [:]
    private var tasks: [Int: Task<Void, Never>] = [:]

    func state(_ s: Session?) -> State { s.flatMap { states[$0.session_key] } ?? .idle }

    /// La previsione pronta per questa sessione, con i nomi e la fonte.
    func report(_ s: Session?) -> (report: ForecastReport, names: [Int: Driver], from: String)? {
        guard case .ready(let r, let names, let from) = state(s) else { return nil }
        return (r, names, from)
    }

    /// Niente previsione dove non c'è una sessione prima, o dove il modello non è mai stato provato.
    static func source(_ target: Session, _ all: [Session]) -> Session? {
        let before: [Session] = all.filter { ($0.date_start ?? .distantFuture) < (target.date_start ?? .distantPast) }
        switch target.session_name {
        case "Race": return before.last { $0.session_name == "Qualifying" }
        case "Qualifying": return before.last { $0.session_name != "Qualifying" }
        default: return nil
        }
    }

    /// Restano le ultime: ognuna è una tabella di venti righe.
    func load(_ target: Session?, _ meeting: Meeting?) {
        guard let target, let meeting else { return }
        let k: Int = target.session_key
        switch states[k] {
        case .ready, .loading: return
        default: break
        }
        states[k] = .loading
        tasks[k] = Task {
            do {
                states[k] = try await Self.compute(target, meeting)
            } catch {
                states[k] = .failed(error.localizedDescription)
            }
            tasks[k] = nil
        }
    }

    func problem(_ s: Session?) -> String? { if case .failed(let e) = state(s) { return e } else { return nil } }

    /// Per l'ingegnere: avvia il calcolo se serve e lo aspetta.
    func settle(_ target: Session?, _ meeting: Meeting?) async {
        guard let target, ["Race", "Qualifying"].contains(target.session_name) else { return }
        load(target, meeting)
        _ = await ViewModel.wait(tasks[target.session_key])
    }

    private static func compute(_ target: Session, _ meeting: Meeting) async throws -> State {
        let catalog = Catalog.shared
        if catalog.sessions[meeting.meeting_key] == nil, let y = meeting.year { await catalog.load(y) }
        guard let all = catalog.sessions[meeting.meeting_key] else { return .failed(catalog.errorText ?? "The calendar is not available.") }
        guard let from = source(target, all) else { return .failed("No earlier session to start from.") }
        SessionEnds.shared.set(from.date_end, session: from.session_key)        // così la memoria sa che i dati sono definitivi
        let drivers: [Driver] = try await API.get("/drivers?session_key=\(target.session_key)")
        let names: [Int: Driver] = Dictionary(drivers.map { ($0.driver_number, $0) }, uniquingKeysWith: { a, _ in a })
        let isSprint: Bool = all.contains { $0.session_name == "Sprint" }
        let weather: [Weather] = (try? await API.weather(from.session_key)) ?? []
        let wet: Bool = weather.filter { ($0.rainfall ?? 0) > 0 }.count * 5 > weather.count && !weather.isEmpty
        let setting = ForecastSetting(isWet: wet, isSprint: isSprint)
        if target.session_name == "Race" {
            let grid: [GridRow] = try await API.get("/starting_grid?session_key=\(from.session_key)")
            guard grid.count > 5 else { return .failed("The starting grid is not available yet.") }
            let place: [Int: Int] = Dictionary(grid.map { ($0.driver_number, $0.position) }, uniquingKeysWith: { a, _ in a })
            let entries: [RaceEntry] = drivers.map { RaceEntry(driver: $0.driver_number, grid: place[$0.driver_number]) }
            let r: ForecastReport = await Task.detached { Forecast.race(entries, setting: setting) }.value
            return .ready(r, names: names, from: "starting grid")
        }
        let laps: SessionLaps = try await AnalysisLoad.session(from.session_key, AnalysisLoad.kind(from))
        let best: [Int: Double] = ForecastInputs.bestLaps(laps.judged)
        guard best.count > 5 else { return .failed("Too few laps in the previous session.") }
        let entries: [QualifyingEntry] = drivers.map { QualifyingEntry(driver: $0.driver_number, practiceIdeal: nil, lastBest: best[$0.driver_number]) }
        let r: ForecastReport = await Task.detached { Forecast.qualifying(entries, setting: setting) }.value
        return .ready(r, names: names, from: from.title)
    }
}

private struct GridRow: Decodable {
    let position: Int
    let driver_number: Int
}

struct ForecastPane: View {
    @ObservedObject var vm: ViewModel
    let width: CGFloat
    var still = false
    @ObservedObject private var model = ForecastModel.shared

    private var fits: Bool { ["Race", "Qualifying"].contains(vm.session?.session_name ?? "") }

    var body: some View {
        Group {
            if vm.session == nil {
                PaneNote(text: "Open a session with ⌘O.")
            } else if !fits {
                PaneNote(text: "Forecasts cover qualifying and the race: open one with ⌘O.")
            } else {
                switch model.state(vm.session) {
                case .idle, .loading: PaneNote(text: "Reading the sessions before this one…", kind: .wait)
                case .failed(let e):
                    HStack(spacing: 4) {
                        PaneNote(text: e, kind: .problem)
                        Button("Retry") { model.load(vm.session, vm.meeting) }.buttonStyle(BarButtonStyle(framed: true)).padding(.trailing, 6)
                    }
                case .ready(let r, let names, let from): report(r, names, from)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: still ? nil : .infinity, alignment: .top)
        .onChange(of: vm.epoch, initial: true) { _, _ in if fits { model.load(vm.session, vm.meeting) } }
        .accessibilityIdentifier("forecast")
    }

    private func report(_ r: ForecastReport, _ names: [Int: Driver], _ from: String) -> some View {
        PaneScroll(still: still) {
            VStack(spacing: 0) {
                DeskHeading(title: "\(r.kind.title) forecast", term: nil, detail: "\(r.isModelShown ? "version \(r.version)" : r.baselineName.lowercased()) · from \(from)")
                DeskTable(columns: columns(r.kind), rows: rows(r, names), width: width, id: "forecast.table")
                if let p = r.proof { PaneNote(text: p.summary(baselineName: r.baselineName, kind: r.kind)) }
                PaneNote(text: "Estimated chances from \(AnalysisTuning.simulations.formatted(.number.locale(Locale(identifier: "en_GB")))) simulations, using only what was known before the session. " + r.limits.filter(applies).joined(separator: ". ") + ".")
            }
        }
    }

    /// Il metodo semplice non guarda il carburante delle libere: quel limite riguarda solo la versione 1.
    private func applies(_ limit: String) -> Bool { !limit.lowercased().contains("fuel") }

    private func columns(_ k: ForecastReport.Kind) -> [DeskColumn] {
        let race: Bool = k == .race
        return [
            DeskColumn(title: "", width: 18),
            DeskColumn(title: "Driver", width: 44, leading: true),
            DeskColumn(title: race ? "Win" : "Pole", width: 50),
            DeskColumn(title: race ? "Podium" : "Top 3", width: 50),
            DeskColumn(title: race ? "Points" : "Q3", width: 50),
            DeskColumn(title: "Average place", width: 74, rank: 1),
        ]
    }

    /// Mai 0% né 100%: una simulazione non esclude niente.
    static func text(_ p: Double) -> String { p < 0.01 ? "<1%" : p > 0.99 ? ">99%" : "\(Int((p * 100).rounded()))%" }

    private func percent(_ p: Double) -> DeskCell {
        var c = DeskCell(text: Self.text(p))
        c.bar = p
        return c
    }

    private func rows(_ r: ForecastReport, _ names: [Int: Driver]) -> [DeskRow] {
        let vm = vm
        return r.shown.map { l in
            let d: Driver? = names[l.driver]
            let tint: Color = d.map { vm.color(for: $0) } ?? .gray
            let cells: [DeskCell] = [
                .dim("\(l.position)"), DeskCell(text: d?.label ?? "\(l.driver)", bold: true, mark: tint),
                percent(l.first), percent(l.topThree), percent(l.topTen), .dim(f1(l.meanPosition)),
            ]
            return DeskRow(id: l.driver, cells: cells, on: d.map { vm.selected.contains($0) } ?? false, tint: tint, action: d.map { d in { vm.toggle(d) } })
        }
    }
}
