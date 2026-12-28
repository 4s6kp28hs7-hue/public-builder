import SwiftUI

// MARK: - Cursore e zoom: modelli separati, così il passaggio del puntatore ridisegna solo ciò che serve

final class CursorModel: ObservableObject {
    @Published var value: Double?                   // m dalla partenza
    @Published var drag: ClosedRange<Double>?       // tratto che si sta selezionando
}

/// Il giro sotto il puntatore nei grafici della gara.
final class LapCursor: ObservableObject {
    @Published var lap: Int?
}

/// Tratto visibile, comune a grafici e mappa, e tipo di zona evidenziato.
final class FocusModel: ObservableObject {
    @Published var range: ClosedRange<Double>?
    @Published var label: String?
    @Published var kind: ZoneKind?
    private(set) var glides = false                 // i salti si vedono scorrere; rotella, pinza e trascinamento seguono la mano

    func reset(glides smooth: Bool = true) {
        glides = smooth
        range = nil
        label = nil
    }

    /// Falso se il tratto è troppo corto o fuori dalla pista: lo zoom resta com'era.
    @discardableResult
    func set(_ r: ClosedRange<Double>, label: String, length: Double) -> Bool {
        let lo = max(0, r.lowerBound)
        let hi = min(length, r.upperBound)
        if hi - lo > 50 {
            glides = true
            range = lo...hi
            self.label = label
            return true
        }
        return false
    }

    func zoom(by factor: Double, at anchor: Double? = nil, length: Double, glides smooth: Bool = false) {
        let r = range ?? (0...length)
        let a = anchor ?? (r.lowerBound + r.upperBound) / 2
        guard let new = PlotMath.zoom(r, factor: factor, anchor: a, length: length) else { return reset(glides: smooth) }
        glides = smooth
        range = new
        label = "Zoom"
    }

    func pan(by meters: Double, length: Double) {
        guard let r = range else { return }
        glides = false
        range = PlotMath.pan(r, by: meters, length: length)
        label = "Zoom"
    }
}

/// Analisi che si caricano solo quando un pannello o l'assistente le chiede.
enum DataPart: Hashable {
    case qualifica, passo, aero, contesto
}

// MARK: - La sessione aperta e la selezione comune a tutte le viste

@MainActor
final class ViewModel: ObservableObject {
    let cursor = CursorModel()
    let lapCursor = LapCursor()
    let focus = FocusModel()

    /// Chiamata quando un'analisi vuole far vedere la telemetria.
    var onTelemetry: () -> Void = {}

    @Published private(set) var meeting: Meeting?
    @Published private(set) var session: Session?

    @Published private(set) var drivers: [Driver] = []              // dal giro migliore al peggiore
    @Published private(set) var lapsBy: [Int: [Lap]] = [:]          // solo giri con un tempo
    @Published private(set) var stints: [Stint] = []
    @Published private(set) var deleted: Set<LapRef> = []
    @Published private(set) var gaps: [Int: [GapPoint]] = [:]       // solo gare: distacchi dal primo
    @Published private(set) var phases: [NeutralPhase] = []         // SC, VSC e bandiere rosse
    @Published private(set) var epoch = 0                           // cambia a ogni apertura o ricarica

    /// Piloti a confronto: il primo è il riferimento.
    @Published private(set) var selected: [Driver] = []
    @Published private(set) var chosenLap: [Int: Int] = [:]
    @Published private var colorOverride: [Int: Color] = [:]
    @Published private(set) var guests: [Int: Guest] = [:]          // altri giri dello stesso pilota, o di altre sessioni
    private static var lastGuest = 0                                // i numeri non si riusano: fanno da chiave anche altrove

    @Published private(set) var comparison: Comparison?
    @Published private(set) var isLoading = false
    @Published private(set) var status = ""
    @Published var errorText: String?

    @Published var qualiResult: QualiResult?
    @Published var paceResult: PaceAnalysis?
    @Published var aeroResult: AeroResult?
    @Published var contextData: ContextData?
    private(set) var deletedUnknown = false         // direzione gara non scaricata: nessun giro cancellato noto
    @Published private(set) var loadingParts: Set<DataPart> = []
    @Published private(set) var partErrors: [DataPart: String] = [:]

    private struct LapData {
        let raw: RawTrace
        let car: [CarSample]
    }

    private var lapData: [String: LapData] = [:]
    private var loadTask: Task<Void, Never>?
    private var compareTask: Task<Void, Never>?
    private var run = 0                             // solo l'ultimo caricamento può spegnere l'attesa
    private var partTasks: [DataPart: Task<Void, Never>] = [:]
    private var autoPicked = false

    var year: Int { meeting?.year ?? 0 }

    var isRace: Bool { session?.session_type == "Race" }

    var sessionTitle: String {
        guard let meeting, let session else { return "Choose a session" }
        return "\(meeting.meeting_name) \(String(year)) · \(session.title)"
    }

    // MARK: Aprire una sessione

    private static let lastKey = "ultimaSessione"
    private struct Last: Codable {
        let session: Session
        let meeting: Meeting
    }

    /// All'avvio: l'ultima sessione guardata, oppure la qualifica più recente.
    func start() async {
        guard session == nil else { return }
        if let d = UserDefaults.standard.data(forKey: Self.lastKey),
           let last = try? JSONDecoder().decode(Last.self, from: d) {
            open(last.session, last.meeting)
            // Gli orari sono quelli dell'ultima volta: si rileggono dal calendario
            if let y = last.meeting.year {
                await Catalog.shared.load(y)
                let key = last.session.session_key
                if let s = Catalog.shared.sessions[last.meeting.meeting_key]?.first(where: { $0.session_key == key }) { renew(s, last.meeting) }
            }
            return
        }
        isLoading = true
        status = "Finding the latest qualifying…"
        let latest = await Catalog.shared.latestQualifying()
        guard session == nil else { return }
        isLoading = false
        status = ""
        if let latest {
            open(latest.0, latest.1)
        } else {
            errorText = Catalog.shared.errorText ?? "No session found."
        }
    }

    func open(_ s: Session, _ m: Meeting) {
        renew(s, m)
        guard s.session_key != session?.session_key || (drivers.isEmpty && !isLoading) else { return }
        loadTask?.cancel()
        compareTask?.cancel()
        clearAll()
        SessionEnds.shared.set(s.date_end, session: s.session_key)
        meeting = m
        session = s
        if let d = try? JSONEncoder().encode(Last(session: s, meeting: m)) {
            UserDefaults.standard.set(d, forKey: Self.lastKey)
        }
        loadTask = Task { await loadSession() }
    }

    /// La sessione aperta può venire dall'ultima volta, con gli orari di allora: se sono cambiati valgono quelli nuovi.
    /// Da qui dipende se è in corso, quindi se si apre la diretta.
    func renew(_ s: Session, _ m: Meeting) {
        guard let old = session, old.session_key == s.session_key, old.date_start != s.date_start || old.date_end != s.date_end else { return }
        session = s
        SessionEnds.shared.set(s.date_end, session: s.session_key)
        if let d = try? JSONEncoder().encode(Last(session: s, meeting: m)) {
            UserDefaults.standard.set(d, forKey: Self.lastKey)
        }
    }

    /// Rilegge la sessione aperta: serve dopo un errore di rete o se la sessione è finita da poco.
    func reload() {
        guard let session, let meeting else {
            Task { await start() }
            return
        }
        loadTask?.cancel()
        compareTask?.cancel()
        clearAll()
        self.session = session
        self.meeting = meeting
        loadTask = Task { await loadSession() }
    }

    /// Smette di aspettare e torna al confronto che si vede.
    func cancelComparison() {
        compareTask?.cancel()
        run += 1
        isLoading = false
        status = ""
        restoreSelection()
    }

    private func restoreSelection() {
        let traces = comparison?.traces ?? []
        selected = traces.compactMap { t in guests[t.driverNumber]?.driver ?? drivers.first { $0.driver_number == t.driverNumber } }
        chosenLap = Dictionary(traces.map { ($0.driverNumber, $0.lapNumber) }, uniquingKeysWith: { a, _ in a })
    }

    private func clearAll() {
        run += 1
        epoch += 1
        isLoading = false
        status = ""
        drivers = []
        gaps = [:]
        phases = []
        lapsBy = [:]
        stints = []
        deleted = []
        deletedUnknown = false
        selected = []
        chosenLap = [:]
        guests = [:]
        comparison = nil
        lapData = [:]
        autoPicked = false
        cursor.value = nil
        cursor.drag = nil
        lapCursor.lap = nil
        focus.reset()
        focus.kind = nil
        errorText = nil
        qualiResult = nil
        paceResult = nil
        aeroResult = nil
        contextData = nil
        partTasks.values.forEach { $0.cancel() }
        partTasks = [:]
        loadingParts = []
        partErrors = [:]
    }

    private func isCancel(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }

    private func loadSession() async {
        guard let session else { return }
        let sk = session.session_key
        run += 1
        let me = run
        isLoading = true
        status = "Drivers and laps…"
        defer {
            if me == run {
                isLoading = false
                status = ""
            }
        }
        do {
            async let d: [Driver] = API.get("/drivers?session_key=\(sk)")
            async let l: [Lap] = API.get("/laps?session_key=\(sk)")
            async let c: [RaceControl] = API.get("/race_control?session_key=\(sk)")
            async let t: [Stint] = API.get("/stints?session_key=\(sk)")
            let (list, laps) = try await (d, l)
            let rc = try? await c
            let st = (try? await t) ?? []
            try Task.checkCancellation()
            guard self.session?.session_key == sk else { return }

            deleted = Analyzer.deleted(rc ?? [], laps)
            deletedUnknown = rc == nil
            stints = st
            if isRace { setGaps(laps, rc ?? []) }
            let timed = laps.filter { $0.lap_duration != nil && $0.date_start != nil && $0.driver_number != nil }
            lapsBy = Dictionary(grouping: timed) { $0.driver_number ?? 0 }
                .mapValues { $0.sorted { $0.lap_number < $1.lap_number } }
            let best = Dictionary(list.map { ($0.driver_number, bestTime($0) ?? .infinity) }, uniquingKeysWith: { a, _ in a })
            drivers = list.sorted {
                let a = best[$0.driver_number] ?? .infinity
                let b = best[$1.driver_number] ?? .infinity
                return a == b ? $0.driver_number < $1.driver_number : a < b
            }
            if rc == nil { errorText = "Race control not available: deleted laps are not verified." }
            if timed.isEmpty { errorText = "No laps with a time in this session." }
        } catch {
            if !isCancel(error), self.session?.session_key == sk { errorText = error.localizedDescription }
            return
        }
        if selected.isEmpty { pickFirstTwo() } else { refresh() }
    }

    private func setGaps(_ laps: [Lap], _ rc: [RaceControl]) {
        let messages = rc.sorted { $0.date < $1.date }.compactMap { m in m.message.map { (lap: m.lap_number ?? 1, text: $0) } }
        phases = NeutralPhases.find(messages, lastLap: laps.map { $0.lap_number }.max() ?? 1)
        gaps = RaceGaps.compute(laps.compactMap { l in
            l.driver_number.map { RaceLap(driver: $0, lap: l.lap_number, start: l.date_start?.timeIntervalSince1970, duration: l.lap_duration) }
        }, phases: phases)
    }

    /// All'apertura si vede subito qualcosa: i due giri migliori.
    private func pickFirstTwo() {
        guard !autoPicked, selected.isEmpty else { return }
        let two = drivers.filter { fastest($0) != nil }.prefix(2)
        guard !two.isEmpty else { return }
        autoPicked = true
        setSelection(two.map { ($0, nil) })
    }

    // MARK: Giri

    /// Il giro più veloce che vale: niente uscite dai box né tempi cancellati.
    func fastest(_ d: Driver) -> Lap? {
        (lapsBy[d.driver_number] ?? [])
            .filter { $0.is_pit_out_lap != true && !isDeleted($0, d) }
            .min { ($0.lap_duration ?? .infinity) < ($1.lap_duration ?? .infinity) }
    }

    func bestTime(_ d: Driver) -> Double? { fastest(d)?.lap_duration }

    func isDeleted(_ l: Lap, _ d: Driver) -> Bool {
        deleted.contains(LapRef(driver: d.driver_number, lap: l.lap_number))
    }

    func lap(_ n: Int, of d: Driver) -> Lap? {
        lapsBy[d.driver_number]?.first { $0.lap_number == n }
    }

    func compound(lap n: Int, of d: Driver) -> String? {
        stints.first {
            $0.driver_number == d.driver_number && ($0.lap_start ?? .max) <= n && n <= ($0.lap_end ?? .min)
        }?.compound
    }

    // MARK: Selezione

    private func setSelection(_ list: [(Driver, Int?)]) {
        selected = list.map { $0.0 }
        chosenLap = [:]
        for (d, n) in list { chosenLap[d.driver_number] = n ?? fastest(d)?.lap_number }
        refresh()
    }

    func toggle(_ d: Driver) {
        autoPicked = true
        if let i = selected.firstIndex(of: d) {
            selected.remove(at: i)
            chosenLap[d.driver_number] = nil
        } else {
            guard selected.count < Tune.maxTelemetryDrivers else {
                errorText = "You can compare up to \(Tune.maxTelemetryDrivers) laps."
                return
            }
            guard let f = fastest(d) else {
                errorText = "No valid lap for \(d.label)."
                return
            }
            selected.append(d)
            chosenLap[d.driver_number] = f.lap_number
        }
        refresh()
    }

    // MARK: Ospiti

    /// L'anno più vecchio tra i giri a confronto: ciò che vale solo dal 2026 non si mostra con anni misti.
    var comparedYear: Int { selected.map { guests[$0.driver_number]?.year ?? year }.min() ?? year }

    /// Da quale sessione e da quale pilota viene davvero un giro a confronto.
    func source(_ number: Int) -> (session: Int, driver: Int) {
        if let g = guests[number] { return (g.session.session_key, g.real.driver_number) }
        return (session?.session_key ?? 0, number)
    }

    /// Un altro giro dello stesso pilota, dalla stessa sessione: il più veloce tra quelli non ancora scelti.
    func addAnother(_ d: Driver) {
        guard let open = session else { return }
        let n: Int = d.driver_number
        let g: Guest? = guests[n]
        add(g?.real ?? d, g?.session ?? open, g?.year ?? year, laps: lapsBy[n] ?? [], stints: stints.filter { $0.driver_number == n },
            deleted: Set(deleted.filter { $0.driver == n }.map { $0.lap }))
    }

    func addGuest(_ d: Driver, from g: GuestSession, lap: Int? = nil) {
        // Un pilota della sessione aperta che non è ancora a confronto entra come sempre
        if g.session.session_key == session?.session_key, let mine = drivers.first(where: { $0.driver_number == d.driver_number }), !selected.contains(mine) {
            toggle(mine)
            if let lap, selected.contains(mine), self.lap(lap, of: mine) != nil { chooseLap(mine, lap) }
            return
        }
        let n: Int = d.driver_number
        add(d, g.session, g.year, laps: g.laps[n] ?? [], stints: g.stints.filter { $0.driver_number == n }, deleted: Set(g.deleted.filter { $0.driver == n }.map { $0.lap }), wanted: lap)
    }

    private func add(_ real: Driver, _ from: Session, _ y: Int, laps: [Lap], stints mine: [Stint], deleted gone: Set<Int>, wanted: Int? = nil) {
        // Mentre la sessione si carica i suoi giri sostituirebbero quelli dell'ospite
        guard let open = session, !drivers.isEmpty else { return }
        guard from.circuit_key == open.circuit_key else {
            errorText = "That session is at another circuit."
            return
        }
        guard selected.count < Tune.maxTelemetryDrivers else {
            errorText = "You can compare up to \(Tune.maxTelemetryDrivers) laps."
            return
        }
        let taken: Set<Int> = Set(selected.filter { source($0.driver_number) == (from.session_key, real.driver_number) }.compactMap { chosenLap[$0.driver_number] })
        let valid: [Lap] = laps.filter { $0.is_pit_out_lap != true && !gone.contains($0.lap_number) && !taken.contains($0.lap_number) }
        guard let lap = laps.first(where: { $0.lap_number == wanted && !taken.contains($0.lap_number) }) ?? valid.min(by: { ($0.lap_duration ?? .infinity) < ($1.lap_duration ?? .infinity) }) else {
            errorText = "No other valid lap for \(real.label)."
            return
        }
        autoPicked = true
        Self.lastGuest -= 1
        let id: Int = Self.lastGuest
        let label: String = GuestLabel.make(real.label, year: y, session: from.session_name, openYear: year, openSession: open.session_name,
                                            used: Set(selected.map { $0.label }))
        let guest: Driver = real.guest(id, label: label)
        let used: Set<Color> = Set(selected.map { color(for: $0) })
        let theirs: [Stint] = mine.map { Stint(driver_number: id, stint_number: $0.stint_number, lap_start: $0.lap_start, lap_end: $0.lap_end, compound: $0.compound, tyre_age_at_start: $0.tyre_age_at_start) }
        register(Guest(driver: guest, real: real, session: from, year: y, laps: laps, stints: theirs, deleted: gone,
                       color: GuestColor.list.first { !used.contains($0) } ?? .white))
        selected.append(guest)
        chosenLap[id] = lap.lap_number
        refresh()
    }

    private func register(_ g: Guest) {
        let id: Int = g.driver.driver_number
        guard guests[id] == nil else { return }
        guests[id] = g
        lapsBy[id] = g.laps
        stints += g.stints
        deleted.formUnion(g.deleted.map { LapRef(driver: id, lap: $0) })
        colorOverride[id] = g.color
    }

    /// Gli ospiti tolti dal confronto si buttano solo a confronto nuovo: annullandolo devono poter tornare.
    private func dropGuests() {
        let keep: Set<Int> = Set(selected.map { $0.driver_number })
        for id in guests.keys where !keep.contains(id) {
            guests[id] = nil
            lapsBy[id] = nil
            colorOverride[id] = nil
            stints.removeAll { $0.driver_number == id }
            deleted = deleted.filter { $0.driver != id }
        }
    }

    /// Il confronto chiesto da fuori (assistente): i giri mancanti sono i più veloci.
    func compare(_ list: [(Driver, Int?)], guests back: [Guest] = []) {
        autoPicked = true
        back.forEach(register)
        setSelection(Array(list.prefix(Tune.maxTelemetryDrivers)))
    }

    /// Aspetta che sessione e confronto siano pronti, o falliti.
    func settled() async {
        while true {
            let load = loadTask, comp = compareTask
            guard await Self.wait(load), await Self.wait(comp) else { return }
            if (load == loadTask && comp == compareTask) { return }
        }
    }

    /// `await task.value` non si accorge che chi aspetta è stato annullato: qui sì, e c'è un tempo massimo.
    static func wait(_ t: Task<Void, Never>?) async -> Bool {
        guard let t else { return !Task.isCancelled }
        final class Flag { var done = false }
        let flag = Flag()
        Task {
            await t.value
            flag.done = true
        }
        let limit = Date().addingTimeInterval(120)
        while !flag.done {
            if Task.isCancelled || Date() > limit { return false }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return !Task.isCancelled
    }

    func solo(_ d: Driver) { setSelection([(d, chosenLap[d.driver_number])]) }

    func makeReference(_ d: Driver) {
        guard let i = selected.firstIndex(of: d), i > 0 else { return }
        selected.remove(at: i)
        selected.insert(d, at: 0)
        refresh()
    }

    func chooseLap(_ d: Driver, _ n: Int) {
        guard chosenLap[d.driver_number] != n else { return }
        chosenLap[d.driver_number] = n
        refresh()
    }

    /// Più giri dello stesso pilota: il più veloce, poi il secondo, senza ripetersi.
    func useFastestLaps() {
        var taken: [String: Set<Int>] = [:]
        setSelection(selected.map { d in
            let s = source(d.driver_number)
            let key = "\(s.session)/\(s.driver)"
            let done: Set<Int> = taken[key] ?? []
            let best: Lap? = (lapsBy[d.driver_number] ?? []).filter { $0.is_pit_out_lap != true && !isDeleted($0, d) && !done.contains($0.lap_number) }
                .min { ($0.lap_duration ?? .infinity) < ($1.lap_duration ?? .infinity) }
            let lap: Int? = best?.lap_number ?? chosenLap[d.driver_number]
            if let lap { taken[key, default: []].insert(lap) }
            return (d, lap)
        })
    }

    func compareFromQuali(_ rows: [QualiRow], segment: Int) async {
        let picked = Array(rows.prefix(Tune.maxTelemetryDrivers))
        guard !picked.isEmpty else { return }
        autoPicked = true
        onTelemetry()
        setSelection(picked.map { ($0.driver, $0.lap(at: segment)) })
    }

    func analyzeLap(driver: Driver, lap: Int) async {
        autoPicked = true
        onTelemetry()
        setSelection([(driver, lap)])
    }

    // MARK: Colori

    func color(for d: Driver) -> Color {
        if let c = colorOverride[d.driver_number] { return c }
        return teamColors(drivers)[d.driver_number] ?? Color(hex: d.team_colour)
    }

    func setColor(_ c: Color, for d: Driver) {
        if c == color(for: d) { return }
        colorOverride[d.driver_number] = c
        if let cmp = comparison {
            var map: [Int: Color] = [:]
            for s in selected { map[s.driver_number] = color(for: s) }
            comparison = cmp.recolored(map)
        }
        paceResult = paceResult.map(painted)
        qualiResult = qualiResult.map(painted)
        aeroResult = aeroResult.map(painted)
    }

    /// Un pilota ha un colore solo in tutta la finestra, anche se lo ha scelto l'utente.
    private func painted(_ r: PaceAnalysis) -> PaceAnalysis {
        var out = r
        for i in out.drivers.indices {
            let c: Color = color(for: out.drivers[i].driver)
            out.drivers[i].color = c
            for k in out.drivers[i].stints.indices { out.drivers[i].stints[k].color = c }
        }
        return out
    }

    private func painted(_ r: QualiResult) -> QualiResult {
        var out = r
        for i in out.rows.indices { out.rows[i].color = color(for: out.rows[i].driver) }
        return out
    }

    private func painted(_ r: AeroResult) -> AeroResult {
        var out = r
        for i in out.points.indices { out.points[i].color = color(for: out.points[i].driver) }
        return out
    }

    // MARK: Confronto

    /// Il confronto segue la selezione da solo, dopo una piccola attesa per i clic in fila.
    private func refresh() {
        errorText = nil
        compareTask?.cancel()
        guard !selected.isEmpty else {
            run += 1
            isLoading = false
            status = ""
            comparison = nil
            cursor.value = nil
            return
        }
        compareTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !Task.isCancelled { await compare() }
        }
    }

    private func data(_ d: Driver, _ lap: Lap, session sk: Int) async throws -> LapData? {
        let from = source(d.driver_number)
        let query = "session_key=\(from.session)&driver_number=\(from.driver)"
        let key = "\(from.session)-\(from.driver)-\(lap.lap_number)"
        if let ready = lapData[key] { return ready }
        guard let q = API.window(lap) else { return nil }
        async let c: [CarSample] = API.get("/car_data?\(query)&\(q)")
        async let l: [LocSample] = API.get("/location?\(query)&\(q)")
        let car = try await c
        let loc: [LocSample]
        var complete = true
        do {
            loc = try await l
        } catch {
            if isCancel(error) { throw error }
            loc = []
            complete = false                        // errore passeggero: la prossima volta si richiede
        }
        guard let raw = Analyzer.raw(lap: lap, car: car, loc: loc) else { return nil }
        let out = LapData(raw: raw, car: car)
        if complete, session?.session_key == sk { lapData[key] = out }
        return out
    }

    private func corners() async -> [OfficialCorner] {
        guard let key = session?.circuit_key, year > 0,
              let data = try? await API.raw("https://api.multiviewer.app/api/v1/circuits/\(key)/\(year)"),
              let c = try? JSONDecoder().decode(OfficialCircuit.self, from: data) else { return [] }
        return c.corners ?? []
    }

    private func compare() async {
        guard let session else { return }
        let sk = session.session_key
        run += 1
        let me = run
        isLoading = true
        defer {
            if me == run {
                isLoading = false
                status = ""
            }
        }
        var ds: [Driver] = []
        var laps: [Lap] = []
        var parts: [LapData] = []
        var missing: [String] = []
        for d in selected {
            guard let n = chosenLap[d.driver_number], let lap = lap(n, of: d) else { continue }
            status = "Telemetry for \(d.label)…"
            do {
                if let p = try await data(d, lap, session: sk) {
                    ds.append(d)
                    laps.append(lap)
                    parts.append(p)
                } else {
                    missing.append("\(d.label): not enough telemetry for lap \(n)")
                }
            } catch {
                if isCancel(error) { return }
                missing.append("\(d.label): \(error.localizedDescription)")
            }
            if Task.isCancelled || me != run { return }
        }
        // Un giro di un'altra sessione vale solo se la pista è la stessa
        let from: [Int] = ds.map { source($0.driver_number).session }
        if let base = from.firstIndex(of: sk) ?? from.indices.first, Set(from).count > 1 {
            let raws: [RawTrace] = parts.map { $0.raw }
            let others: [Int] = raws.indices.filter { from[$0] != from[base] }
            let fits: [TrackMatch.Fit?] = await Task.detached(priority: .userInitiated) { () -> [TrackMatch.Fit?] in
                others.map { TrackMatch.fit(raws[base].x, raws[base].y, raws[$0].x, raws[$0].y) }
            }.value
            if Task.isCancelled || me != run { return }
            for (i, fit) in zip(others, fits).reversed() {
                guard let fit else {
                    missing.append("\(ds[i].label): no positions, so the track layout is not verified")
                    continue
                }
                guard !fit.same else {
                    var raw: RawTrace = raws[i]
                    raw.x = raw.x.map { $0 + fit.dx }
                    raw.y = raw.y.map { $0 + fit.dy }
                    parts[i] = LapData(raw: raw, car: parts[i].car)
                    continue
                }
                missing.append("\(ds[i].label): the track layout was different, so the lap is not compared")
                selected.removeAll { $0 == ds[i] }
                ds.remove(at: i)
                laps.remove(at: i)
                parts.remove(at: i)
            }
        }
        var weather: [Weather] = []
        for key in [sk] + Set(from).subtracting([sk]).sorted() { weather += (try? await API.weather(key)) ?? [] }
        let official = await corners()
        if Task.isCancelled || me != run { return }

        let colors = ds.map { color(for: $0) }
        let theirStints = ds.map { d in stints.filter { $0.driver_number == d.driver_number } }
        let energyYear = comparedYear >= 2026
        let result = await Task.detached(priority: .userInitiated) { () -> Comparison? in
            guard var c = Analyzer.build(drivers: ds, laps: laps, raws: parts.map { $0.raw }, stints: theirStints,
                                         colors: colors, officialCorners: official, weather: weather) else { return nil }
            if energyYear {
                c.energy = ds.indices.map { Analyzer.energy(c, driver: $0, lap: laps[$0], car: parts[$0].car) }
            }
            return c
        }.value
        if Task.isCancelled || me != run { return }

        dropGuests()
        if let result {
            comparison = result
            keepFocus(result)
        } else {
            comparison = nil                        // il grafico di prima non è più quello scelto
            if missing.isEmpty { missing.append("Not enough data for the comparison.") }
        }
        if !missing.isEmpty { errorText = missing.joined(separator: " · ") }
    }

    /// La lunghezza è una media dei giri scelti: cambia di pochi metri, lo zoom deve restare.
    private func keepFocus(_ c: Comparison) {
        guard let r = focus.range else { return }
        if c.sectorMarks.count == 2, let i = ["S1", "S2", "S3"].firstIndex(of: focus.label ?? "") {
            let e = [0, c.sectorMarks[0], c.sectorMarks[1], c.length]
            focus.range = e[i]...e[i + 1]
        } else if r.upperBound > c.length {
            focus.range = min(r.lowerBound, c.length - 100)...c.length
        }
    }

    // MARK: Analisi su richiesta

    private func has(_ p: DataPart) -> Bool {
        switch p {
        case .qualifica: return qualiResult != nil
        case .passo: return paceResult != nil
        case .aero: return aeroResult != nil
        case .contesto: return contextData != nil
        }
    }

    /// Più pannelli possono chiedere la stessa analisi: il lavoro è uno solo e tutti lo aspettano.
    func load(_ p: DataPart) async {
        guard session != nil, !has(p) else { return }
        if let t = partTasks[p] {
            _ = await Self.wait(t)
            return
        }
        let t = Task {
            switch p {
            case .qualifica: await loadQuali()
            case .passo: await loadPace()
            case .aero: await loadAero()
            case .contesto: await loadContext()
            }
        }
        partTasks[p] = t
        _ = await Self.wait(t)
    }

    /// `work` prepara il risultato e restituisce come salvarlo: se intanto si è aperta un'altra sessione si butta.
    private func part(_ p: DataPart, _ work: (Int) async throws -> () -> Void) async {
        guard let sk = session?.session_key, !Task.isCancelled else { return }
        loadingParts.insert(p)
        partErrors[p] = nil
        var failure: String?
        do {
            let save = try await work(sk)
            if !Task.isCancelled { save() }
        } catch {
            if !isCancel(error) { failure = error.localizedDescription }
        }
        guard !Task.isCancelled else { return }         // chi ha annullato ha già ripulito
        partErrors[p] = failure
        loadingParts.remove(p)
        partTasks[p] = nil
    }

    private func loadQuali() async {
        await part(.qualifica) { sk in
            let drivers: [Driver] = try await API.get("/drivers?session_key=\(sk)")
            let laps: [Lap] = try await API.get("/laps?session_key=\(sk)")
            let stints: [Stint] = (try? await API.get("/stints?session_key=\(sk)")) ?? []
            let rc: [RaceControl] = try await API.get("/race_control?session_key=\(sk)")     // senza, i cancellati varrebbero
            let r = Analyzer.quali(laps: laps, stints: stints, rc: rc, drivers: drivers)
            return { self.qualiResult = self.painted(r) }
        }
    }

    private func loadPace() async {
        let kind: AnalysisSession = AnalysisLoad.kind(session)
        await part(.passo) { sk in
            let r = Analyzer.pace(try await AnalysisLoad.session(sk, kind))
            return { self.paceResult = self.painted(r) }
        }
    }

    private func loadAero() async {
        await part(.aero) { sk in
            let drivers: [Driver] = try await API.get("/drivers?session_key=\(sk)")
            let laps: [Lap] = try await API.get("/laps?session_key=\(sk)")
            let rc: [RaceControl] = try await API.get("/race_control?session_key=\(sk)")     // senza, i cancellati varrebbero
            let pts = Analyzer.aero(laps: laps, rc: rc, drivers: drivers)
            var length = 5000.0
            var note = "Circuit length assumed to be 5.0 km because telemetry was not available: average speeds are indicative only."
            if let best = pts.min(by: { $0.time < $1.time }),
               let lap = laps.first(where: {
                   $0.driver_number == best.driver.driver_number && $0.lap_number == best.lap
               }),
               let q = API.window(lap) {
                let car: [CarSample] = (try? await API.get(
                    "/car_data?session_key=\(sk)&driver_number=\(best.driver.driver_number)&\(q)")) ?? []
                var raw = Analyzer.raw(lap: lap, car: car, loc: [])
                if raw?.holes.isEmpty == false {        // dove manca la telemetria la strada viene dalle posizioni
                    let loc: [LocSample] = (try? await API.get(
                        "/location?session_key=\(sk)&driver_number=\(best.driver.driver_number)&\(q)")) ?? []
                    raw = loc.isEmpty ? nil : Analyzer.raw(lap: lap, car: car, loc: loc)
                }
                if let raw, let d = raw.d.last, d > 1500 {
                    length = d
                    note = "Circuit length estimated from \(best.driver.label)'s telemetry: \(f2(d / 1000)) km."
                }
            }
            let r = AeroResult(points: pts, length: length, note: note)
            return { self.aeroResult = self.painted(r) }
        }
    }

    private func loadContext() async {
        await part(.contesto) { sk in
            let weather: [Weather] = try await API.weather(sk)
            let rc: [RaceControl]? = try? await API.get("/race_control?session_key=\(sk)")
            let stints: [Stint] = (try? await API.get("/stints?session_key=\(sk)")) ?? []
            let numbers = Set(await corners().compactMap { $0.number })
            let r = ContextData(weather: weather, rc: rc, totalLaps: stints.compactMap { $0.lap_end }.max(),
                                      cornerCount: numbers.isEmpty ? nil : numbers.count)
            return { self.contextData = r }
        }
    }
}

// MARK: - Energia: dai campioni del giro agli indizi di Core/EnergyAnalysis.swift

extension Analyzer {
    static func deleted(_ rc: [RaceControl], _ laps: [Lap]) -> Set<LapRef> {
        DeletedLaps.find(rc.sorted { $0.date < $1.date }.compactMap { $0.message }, laps: laps.compactMap { l in
            guard let d = l.driver_number, let t = l.lap_duration else { return nil }
            return TimedLap(ref: LapRef(driver: d, lap: l.lap_number), time: t)
        })
    }

    static func energy(_ c: Comparison, driver i: Int, lap: Lap, car: [CarSample]) -> [EnergyEvent] {
        guard let start = lap.date_start, c.grid.count > 1 else { return [] }
        let trace = c.traces[i]
        // 60 m attorno al punto della curva: di più prenderebbe anche la fine del rettilineo prima
        let corners = c.corners.map { k in
            c.grid[max(k.lo, k.index - 4)]...c.grid[min(k.hi, k.index + 4)]
        }
        // I campioni congelati restano: il gas mancante spezza da solo la sequenza
        let samples = car.sorted { $0.date < $1.date }.compactMap { s -> EnergySample? in
            let t = s.date.timeIntervalSince(start)
            guard t >= 0, t <= trace.lapTime, let v = CarReading.speed(s.speed) else { return nil }
            return EnergySample(time: t, distance: interp(trace.time, c.grid, at: t), speed: v,
                                throttle: CarReading.throttle(s.throttle), brake: CarReading.brake(s.brake))
        }
        return EnergyAnalysis.events(samples, corners: corners)
    }
}
