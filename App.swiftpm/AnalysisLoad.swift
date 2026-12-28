import SwiftUI

// MARK: - Dai modelli della fonte agli ingressi del motore
// Un solo giudizio sui giri per passo, gomme e soste: i numeri dei pannelli devono coincidere.

/// Tutti i giri di una sessione, giudicati una volta.
struct SessionLaps {
    let kind: AnalysisSession
    let drivers: [Driver]
    let laps: [Lap]
    let stints: [Stint]
    let judged: [JudgedLap]
    let pits: [PitInput]
    let windows: [TrackWindow]
    let total: Int                          // giri della sessione
    let hasControl: Bool                    // falso: senza direzione gara non si sa quando c'era la safety car
    let hasPits: Bool

    var clean: Set<LapRef> { Set(judged.filter { $0.isClean }.map { $0.ref }) }

    /// In gara l'ipotesi del motore; altrove i chili a giro non si conoscono.
    var fuel: FuelRange { kind == .race ? .race(laps: total) : .none }
}

/// Una sosta come la dà la fonte. `stop_duration` manca nelle stagioni più vecchie.
struct PitRow: Decodable {
    let date: Date?
    let lap_number: Int?
    let driver_number: Int?
    let pit_duration: Double?
    let lane_duration: Double?
    let stop_duration: Double?
}

enum AnalysisLoad {
    static func kind(_ s: Session?) -> AnalysisSession {
        let n: String = (s?.session_name ?? "").lowercased()
        if n.contains("qualif") || n.contains("shootout") { return .qualifying }
        return s?.session_type == "Race" ? .race : .practice
    }

    static func session(_ sk: Int, _ kind: AnalysisSession) async throws -> SessionLaps {
        let drivers: [Driver] = try await API.get("/drivers?session_key=\(sk)")
        let laps: [Lap] = try await API.get("/laps?session_key=\(sk)")
        let stints: [Stint] = (try? await API.get("/stints?session_key=\(sk)")) ?? []
        let control: [RaceControl]? = try? await API.get("/race_control?session_key=\(sk)")
        let pits: [PitRow]? = kind == .race ? try? await API.get("/pit?session_key=\(sk)") : nil
        let weather: [Weather] = (try? await API.weather(sk)) ?? []
        try Task.checkCancellation()
        return judge(kind, drivers: drivers, laps: laps, stints: stints, control: control, pits: pits, weather: weather)
    }

    static func judge(_ kind: AnalysisSession, drivers: [Driver], laps: [Lap], stints: [Stint], control: [RaceControl]?,
                      pits: [PitRow]?, weather: [Weather]) -> SessionLaps {
        func seconds(_ d: Date) -> Double { d.timeIntervalSince1970 }
        let total: Int = laps.map { $0.lap_number }.max() ?? 0
        let input: [LapInput] = laps.compactMap { l in
            guard let d = l.driver_number else { return nil }
            return LapInput(driver: d, lap: l.lap_number, start: l.date_start.map(seconds), time: l.lap_duration,
                            sectors: [l.duration_sector_1, l.duration_sector_2, l.duration_sector_3], isPitOut: l.is_pit_out_lap == true)
        }
        let runs: [StintInput] = stints.compactMap { s in
            guard let d = s.driver_number, let first = s.lap_start else { return nil }
            let tyre: String = normCompound(s.compound)
            return StintInput(driver: d, number: s.stint_number ?? 0, first: first, last: max(s.lap_end ?? total, first),
                              compound: tyre == "UNKNOWN" ? nil : tyre, ageAtStart: s.tyre_age_at_start)
        }
        let notices: [TrackNotice] = (control ?? []).sorted { $0.date < $1.date }.compactMap { r in
            r.message.map { TrackNotice(time: seconds(r.date), text: $0) }
        }
        let stops: [PitInput] = (pits ?? []).compactMap { p in
            guard let d = p.driver_number, let lap = p.lap_number else { return nil }
            return PitInput(driver: d, lap: lap, time: p.date.map(seconds), lane: p.lane_duration ?? p.pit_duration, stationary: p.stop_duration)
        }
        let marked: [PitInput] = PitLoss.markPenalties(stops, notices: notices)
        let rain: [Double] = weather.filter { ($0.rainfall ?? 0) > 0 }.map { seconds($0.date) }
        let end: Double = input.compactMap { l in l.start.map { $0 + (l.time ?? 0) } }.max() ?? 0
        return SessionLaps(kind: kind, drivers: drivers, laps: laps, stints: stints,
                           judged: CleanLaps.judge(input, stints: runs, pits: marked, notices: notices, rain: rain, session: kind),
                           pits: marked, windows: CleanLaps.neutral(notices, end: end, session: kind), total: total,
                           hasControl: control != nil, hasPits: pits != nil)
    }
}

// MARK: - Analisi della sessione, calcolate una volta fuori dal thread principale

/// Tutto ciò che serve ai pannelli Passo gara, Gomme e Soste. Nessun colore: quelli li mette la vista.
struct SessionAnalysis {
    struct Run: Identifiable {
        let id: Int
        let stint: StintInput
        let clean: Int
        let fit: DegradationFit?
    }

    let source: SessionLaps
    let traffic: Set<LapRef>
    let pace: [PaceResult]                  // senza i giri in traffico
    let paceAll: [PaceResult]
    let teamPace: [PaceResult]
    let teamPaceAll: [PaceResult]
    let runs: [Run]
    let costs: [PitCost]
    let conditions: [(condition: PitCost.Condition, median: Double, count: Int)]
    let teams: [TeamPitStops]
    let names: [Int: Driver]

    /// Quanto è costata una sosta in verde in questa gara: mediana, s.
    var greenLoss: Double? { conditions.first { $0.condition == .green }?.median }

    /// Secondi al giro da aggiungere al passo per il tempo perso ai box: ogni sosta vale quella mediana in verde.
    func stopTax(_ driver: Int) -> Double? {
        guard let loss = greenLoss else { return nil }
        let done: Int = source.judged.filter { $0.input.driver == driver }.map { $0.input.lap }.max() ?? 0
        guard done > 0 else { return nil }
        return loss * Double(costs.filter { $0.driver == driver }.count) / Double(done)
    }

    init(_ s: SessionLaps) {
        source = s
        names = Dictionary(s.drivers.map { ($0.driver_number, $0) }, uniquingKeysWith: { a, _ in a })
        let team: [Int: String] = Dictionary(s.drivers.compactMap { d in d.team_name.map { (d.driver_number, $0) } }, uniquingKeysWith: { a, _ in a })
        let isRace: Bool = s.kind == .race
        traffic = isRace ? TrafficLaps.refs(TrafficLaps.find(s.judged.map { $0.input }, pits: s.pits)) : []
        pace = RacePace.drivers(s.judged, fuel: s.fuel, traffic: traffic, teams: team)
        paceAll = RacePace.drivers(s.judged, fuel: s.fuel, teams: team)
        teamPace = RacePace.teams(s.judged, fuel: s.fuel, traffic: traffic, teams: team)
        teamPaceAll = RacePace.teams(s.judged, fuel: s.fuel, teams: team)
        runs = TyreDegradation.all(s.judged, fuel: s.fuel).enumerated().map { i, r in
            let n: Int = s.judged.filter { $0.stint == r.stint && $0.isClean }.count
            return Run(id: i, stint: r.stint, clean: n, fit: r.result.fit)
        }
        costs = PitLoss.compute(s.judged, pits: s.pits, windows: s.windows)
        conditions = PitLoss.summary(costs)
        teams = PitLoss.teams(s.pits, teams: team)
    }
}

/// Una analisi per sessione, comune a tutte le finestre.
@MainActor
final class AnalysisStore: ObservableObject {
    static let shared = AnalysisStore()

    @Published private(set) var ready: [Int: SessionAnalysis] = [:]
    @Published private(set) var errors: [Int: String] = [:]
    private var order: [Int] = []
    private var running: [Int: Task<Void, Never>] = [:]

    /// `fresh`: la sessione è stata ricaricata, i dati possono essere nuovi.
    func load(_ session: Session?) async {
        guard let session else { return }
        let sk: Int = session.session_key
        let live: Bool = (session.date_end ?? .distantPast).addingTimeInterval(3600) > Date()
        guard ready[sk] == nil || live else { return }
        if let t = running[sk] { return await t.value }
        errors[sk] = nil
        let kind: AnalysisSession = AnalysisLoad.kind(session)
        let t = Task {
            do {
                let laps: SessionLaps = try await AnalysisLoad.session(sk, kind)
                let result: SessionAnalysis = await Task.detached(priority: .userInitiated) { SessionAnalysis(laps) }.value
                keep(sk, result)
            } catch {
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled { errors[sk] = error.localizedDescription }
            }
            running[sk] = nil
        }
        running[sk] = t
        await t.value
    }

    /// Le ultime quattro: pesano poco, ma l'iPad ha 4 GB in tutto.
    private func keep(_ sk: Int, _ a: SessionAnalysis) {
        order.removeAll { $0 == sk }
        order.append(sk)
        ready[sk] = a
        while order.count > 4 { ready[order.removeFirst()] = nil }
    }
}

/// Mostra un'analisi quando è pronta; intanto dice che cosa manca.
struct AnalysisGate<Content: View>: View {
    @ObservedObject var vm: ViewModel
    @ObservedObject private var store = AnalysisStore.shared
    let raceOnly: Bool
    let content: (SessionAnalysis) -> Content

    init(vm: ViewModel, raceOnly: Bool = false, @ViewBuilder content: @escaping (SessionAnalysis) -> Content) {
        self.vm = vm
        self.raceOnly = raceOnly
        self.content = content
    }

    var body: some View {
        Group {
            if vm.session == nil {
                PaneNote(text: "Open a session with ⌘O.")
            } else if raceOnly && !vm.isRace {
                PaneNote(text: "Races and sprints only: open one with ⌘O.")
            } else if let sk = vm.session?.session_key, let a = store.ready[sk] {
                VStack(spacing: 0) {
                    if !a.source.hasControl {
                        PaneNote(text: "Race control not available: laps behind the safety car may be included.", kind: .problem)
                    }
                    content(a)
                }
            } else if let sk = vm.session?.session_key, let e = store.errors[sk] {
                HStack(spacing: 4) {
                    PaneNote(text: e, kind: .problem)
                    Button("Retry") { Task { await store.load(vm.session) } }.buttonStyle(BarButtonStyle(framed: true)).padding(.trailing, 6)
                }
            } else {
                PaneNote(text: "Analysing the session…", kind: .wait)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: vm.epoch) { if !raceOnly || vm.isRace { await store.load(vm.session) } }
    }
}

/// `ImageRenderer` non disegna le ScrollView: per le immagini il contenuto sta fermo.
struct PaneScroll<Content: View>: View {
    let still: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        if still { content() } else { ScrollView { content() } }
    }
}

/// Una casella nelle barre: filtro che si accende e si spegne.
struct BarCheck: View {
    let title: String
    let id: String
    @Binding var on: Bool

    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: on ? "checkmark.square" : "square").font(.system(size: 10))
                Text(title)
            }
        }
        .buttonStyle(BarButtonStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}
