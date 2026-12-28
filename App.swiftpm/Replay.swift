import SwiftUI
import Combine

// MARK: - Replay: orologio, registro e posizioni di una sessione
// I pannelli leggono `state`, pubblicato al massimo 5 volte al secondo e solo se cambia. Ciò che si muove a ogni
// fotogramma (auto, cursore del tempo) legge `clock` dentro un TimelineView e non passa da @Published.

@MainActor
final class ReplayModel: ObservableObject {
    enum Phase: Equatable {
        case idle, loading, active
        case failed(String)
    }

    /// Come va la diretta: nil nel replay.
    struct Live: Equatable {
        var connected = false
        var following = true                    // sta sul bordo, o sul ritardo scelto per la TV
        var behind: Int?                        // s tra la pista e ciò che si vede
        var silent = false                      // collegata, ma non arriva nulla
        var waiting = false                     // la sessione non è ancora cominciata
        var problem: String?
    }

    let radio = RadioPlayer()
    let cars = CarFeed()

    @Published private(set) var live: Live?
    @Published private(set) var tvDelay: Double             // s, per seguire la TV
    @Published private(set) var needsAccount = false        // sessione in corso e nessun account

    @Published private(set) var phase = Phase.idle
    @Published private(set) var clock = ReplayClock(range: 0...1, at: 0)
    @Published private(set) var state = SessionState(time: 0)
    @Published private(set) var seen = 0                            // righe della cronaca già successe
    @Published private(set) var missing: [String] = []              // dati non scaricati
    @Published private(set) var outline: ReplayOutline?
    @Published private(set) var positionsVersion = 0                // cambia quando arriva uno spezzone
    @Published private(set) var waitingPositions = false            // l'istante corrente non è ancora scaricato
    @Published private(set) var positionsError: String?
    @Published private(set) var spoilerGuard: Bool

    // Cambiano solo ad apertura, chiusura o insieme a `state`
    private(set) var log: SessionLog?
    private(set) var items: [ChronicleItem] = []
    private(set) var drivers: [Int: Driver] = [:]
    private(set) var range: ClosedRange<Double> = 0...1
    private(set) var positions = TrackPositions()
    private(set) var pitLoss: Double?                               // s persi con una sosta, stimati
    private(set) var lapTime: Double?                               // s, giro tipico di adesso

    private weak var vm: ViewModel?
    private var sessionWatch: AnyCancellable?
    private(set) var sessionKey = 0
    private var circuit: ReplayCircuit?
    private var starts: [Int: [Double]] = [:]                       // inizio dei giri di ogni pilota
    private var lapsData: Data?
    private var loadTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var outlineTask: Task<Void, Never>?
    private var run = 0
    private var lastTime = -1.0
    private var lastScrub = 0.0
    private var lastSeek = 0.0
    private var stopsSeen = -1

    private var mapUsers = 0                                        // pannelli che mostrano le auto
    private var chunkTask: Task<Void, Never>?
    private var chunkStart: Double?
    private var chunkID = 0
    private var retryAt = 0.0
    private var failures = 0
    private var outlineTries = 0
    private var outlineRetryAt = 0.0

    private var link: LiveLink?
    private var liveTask: Task<Void, Never>?
    private var liveDelay = LiveDelay()
    private var liveSince: Double?
    private var lastOnline: Double?
    private var restDone: Set<Double> = []                          // spezzoni già presi da REST in diretta
    private var fromDate = 0.0

    private static let guardKey = "replay.spoiler"
    private static let tvKey = "live.tv"
    private static let slack = 1.5                                  // s dal bordo: così l'orologio non ci sbatte contro
    static let tvDelays: [Double] = [0, 5, 10, 15, 20, 30, 45, 60, 90]

    init() {
        spoilerGuard = UserDefaults.standard.object(forKey: Self.guardKey) as? Bool ?? true
        tvDelay = UserDefaults.standard.double(forKey: Self.tvKey)
    }

    // MARK: Stato per le viste

    var active: Bool { phase == .active }
    var isLoading: Bool { phase == .loading }
    var isRace: Bool { log?.isRace ?? false }

    /// Vero quando i risultati della sessione finita vanno coperti (navigatore, tabelle, riepiloghi).
    /// Chi segue la diretta non ha un futuro da coprire.
    var hidesResults: Bool { spoilerGuard && (active || isLoading) && live?.following != true }
    var isLive: Bool { live != nil }

    static func wall() -> Double { Date().timeIntervalSince1970 }
    var now: Double { clock.now(Self.wall()) }

    /// Il giro del primo in quell'istante; solo in gara.
    func lap(at t: Double) -> Int? { log.flatMap { ReplayLoad.lap(at: t, in: $0.lapStarts) } }

    /// Giri totali: solo senza blocco spoiler, perché dicono quanto manca.
    var partName: String { (vm?.session?.session_name ?? "").hasPrefix("Sprint") ? "SQ" : "Q" }

    /// Per l'ingegnere: la situazione di adesso e che cosa è appena successo.
    var brief: String {
        let names = drivers.mapValues { $0.label }
        let rows = items.prefix(seen).filter { $0.kind != .radio && $0.kind != .blue }.map { i in
            (time: i.time, lap: i.lap, text: (i.driver.flatMap { names[$0] }.map { i.text.contains($0) ? "" : $0 + " " } ?? "") + i.text)
        }
        return PaneBrief.replay(state, names: names) + "\n" + PaneBrief.recent(rows, until: now)
    }

    var totalLaps: Int? { spoilerGuard ? nil : state.totalLaps ?? log?.lapStarts.last?.lap }

    // MARK: Aprire e chiudere

    /// Collega il replay alla sessione della finestra. Si può chiamare più volte.
    func attach(_ model: ViewModel) {
        guard vm !== model else { return }
        vm = model
        sessionWatch = model.$session
            .map { $0?.session_key }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] key in
                guard let self, key != self.sessionKey else { return }
                self.close()
            }
    }

    func open() {
        guard !active, !isLoading, let vm, let session = vm.session else { return }
        reset()
        sessionKey = session.session_key
        phase = .loading
        run += 1
        let me = run
        let race = vm.isRace
        let year = vm.year
        if LiveWindow.contains(Self.wall(), start: session.date_start?.timeIntervalSince1970, end: session.date_end?.timeIntervalSince1970) {
            guard OpenF1Account.isSet else {
                needsAccount = true
                phase = .failed(ReplayLoad.needsAccount)
                return
            }
            return openLive(session, race, year, run: me)
        }
        loadTask = Task { [weak self] in
            do {
                let r = try await ReplayLoad.session(session, isRace: race, year: year)
                self?.opened(r, run: me)
            } catch {
                self?.openFailed(error, run: me)
            }
        }
    }

    private func opened(_ r: ReplayLoad.Loaded, run me: Int) {
        guard me == run, !Task.isCancelled else { return }
        log = r.log
        items = r.items
        starts = r.starts
        drivers = r.drivers
        lapsData = r.laps
        circuit = r.circuit
        missing = r.missing
        range = r.log.start...max(r.log.end, r.log.start + 1)
        clock = ReplayClock(range: range, at: r.log.start)
        clock.play(Self.wall())
        refresh(r.log.start)
        phase = .active
        startTicker()
    }

    // MARK: Diretta

    private func openLive(_ session: Session, _ race: Bool, _ year: Int, run me: Int) {
        let l = LiveLink(session, isRace: race, year: year)
        link = l
        live = Live()
        fromDate = session.date_start?.timeIntervalSince1970 ?? Self.wall()
        liveTask = Task { [weak self] in
            defer { Task { await l.stop() } }               // anche se la finestra si chiude con la diretta aperta
            await OpenF1Account.shared.retry()
            await l.start()
            while !Task.isCancelled {
                let u = await l.take()
                guard !Task.isCancelled, let self, me == self.run else { return }
                self.took(u, run: me)
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func took(_ u: LiveLink.Update, run me: Int) {
        let w = Self.wall()
        liveDelay = u.delay
        if let since = u.since, since != liveSince {
            // Dopo un'interruzione gli spezzoni da lì in poi hanno un buco: si richiedono
            let hole = lastOnline ?? 0
            restDone = restDone.filter { $0 + TrackPositions.chunk < hole }
            liveSince = since
            cars.forget(after: hole)
        }
        if u.connected { lastOnline = w }
        if !u.chunks.isEmpty {
            u.chunks.forEach { positions.merge($0) }
            positions.keep(near: clock.now(w))
            if positionsVersion == 0 { positionsVersion = 1 }
        }
        cars.merge(u.cars)
        if let r = u.log { took(r, w) }
        var now = live ?? Live()
        now.connected = u.connected
        now.problem = u.problem
        now.silent = u.connected && (u.delay.silence(w) ?? w - (u.since ?? w)) > 15
        now.waiting = u.connected && w < fromDate
        if now != live { live = now }
        // Collegamento rifiutato prima di avere qualcosa da mostrare
        if !active, let p = u.problem, u.log == nil {
            close()
            needsAccount = true
            phase = .failed(p)
        }
    }

    private func took(_ r: ReplayLoad.Loaded, _ w: Double) {
        log = r.log
        items = r.items
        starts = r.starts
        drivers = r.drivers
        if outline == nil { lapsData = r.laps }
        if circuit == nil { circuit = r.circuit }
        if missing != r.missing { missing = r.missing }
        if active {
            lastTime = -1
            return
        }
        let from = r.log.start > 0 ? min(r.log.start, w - 1) : min(fromDate, w - 1)
        let edge = max(liveEdge(w), from + 1)
        clock = ReplayClock(range: from...edge, at: max(from, edge - tvDelay))
        clock.play(w)
        range = from...Self.rounded(edge, from)
        refresh(clock.now(w))
        phase = .active
        startTicker()
    }

    /// La barra si allunga a passi di 5 minuti, non a ogni battito.
    private static func rounded(_ edge: Double, _ from: Double) -> Double { from + ((edge - from) / 300).rounded(.up) * 300 }

    /// Fin dove si può guardare. Se le posizioni mancano o si fermano, messaggi e meteo devono vedersi lo stesso.
    private func liveEdge(_ w: Double) -> Double {
        if let s = liveDelay.silence(w), s <= 15, let e = liveDelay.edge(w) { return e }
        return w - (liveDelay.value ?? 5) - LiveDelay.margin
    }

    /// Allunga l'orologio fin dove arrivano i dati e, se si segue la diretta, ci resta.
    private func followLive(_ w: Double) {
        guard var l = live else { return }
        let edge = liveEdge(w)
        // A passi di un secondo: ogni modifica dell'orologio ridisegna chi lo osserva
        if edge > clock.range.upperBound + 1 { clock.extend(to: edge, w) }
        if clock.range.upperBound > range.upperBound { range = range.lowerBound...Self.rounded(clock.range.upperBound, range.lowerBound) }
        let target = max(edge - tvDelay - Self.slack, range.lowerBound)
        let off = target - clock.now(w)
        if l.following, clock.playing, off > 1.5 || off < -2 { clock.seek(to: target, w) }
        if !l.following, clock.playing, clock.rate > 1, off <= 0 {              // ha raggiunto la diretta
            clock.setRate(1, w)
            l.following = true
        }
        l.behind = Int((w - clock.now(w)).rounded())
        if l != live { live = l }
    }

    /// Torna al bordo della diretta, o al ritardo scelto per la TV.
    func goLive() {
        guard active, live != nil else { return }
        let w = Self.wall()
        clock.setRate(1, w)
        clock.play(w)
        live?.following = true
        let edge = liveEdge(w)
        clock.extend(to: edge, w)
        clock.seek(to: edge - tvDelay - Self.slack, w)
        tick()
    }

    func setTVDelay(_ s: Double) {
        tvDelay = s
        UserDefaults.standard.set(s, forKey: Self.tvKey)
        goLive()
    }

    private func startTicker() {
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    private func openFailed(_ error: Error, run me: Int) {
        guard me == run, !(error is CancellationError) else { return }
        phase = .failed(error.localizedDescription)
    }

    func close() {
        run += 1
        reset()
        phase = .idle
    }

    private func reset() {
        for t in [loadTask, ticker, outlineTask, chunkTask, liveTask] { t?.cancel() }
        (loadTask, ticker, outlineTask, chunkTask, liveTask) = (nil, nil, nil, nil, nil)
        if let link { Task { await link.stop() } }
        (link, live, liveSince, lastOnline, needsAccount) = (nil, nil, nil, nil, false)
        liveDelay = LiveDelay()
        restDone = []
        radio.stop()
        cars.reset()
        log = nil
        items = []
        drivers = [:]
        starts = [:]
        lapsData = nil
        circuit = nil
        range = 0...1
        clock = ReplayClock(range: 0...1, at: 0)
        state = SessionState(time: 0)
        seen = 0
        missing = []
        outline = nil
        positions = TrackPositions()
        waitingPositions = false
        positionsError = nil
        (pitLoss, lapTime) = (nil, nil)
        (lastTime, stopsSeen) = (-1, -1)
        chunkID += 1
        chunkStart = nil
        (retryAt, failures, outlineTries, outlineRetryAt) = (0, 0, 0, 0)
    }

    // MARK: Comandi

    func togglePlay() {
        guard active else { return }
        let w = Self.wall()
        if clock.playing {
            clock.pause(w)
            live?.following = false
        } else {
            if live == nil, clock.now(w) >= range.upperBound { clock.seek(to: range.lowerBound, w) }
            clock.play(w)
        }
        tick()
    }

    func pause() {
        guard active, clock.playing else { return }
        clock.pause(Self.wall())
        live?.following = false
        tick()
    }

    func setRate(_ r: Double) {
        guard active, clock.rate != r else { return }
        if r != 1 { live?.following = false }
        clock.setRate(r, Self.wall())
    }

    /// Velocità successiva; dopo la più alta si torna alla più bassa.
    func cycleRate() {
        setRate(ReplayClock.rates.first { $0 > clock.rate } ?? ReplayClock.rates.first ?? 1)
    }

    func seek(to t: Double) {
        guard active else { return }
        let to = min(max(t, clock.range.lowerBound), clock.range.upperBound)
        live?.following = false
        clock.seek(to: to, Self.wall())
        lastSeek = Self.wall()
        refresh(to)
        fetchPositions(to)
    }

    /// Durante il trascinamento: al massimo 5 salti al secondo, e nessuno scaricamento.
    func scrub(to t: Double) {
        lastScrub = Self.wall()
        if lastScrub - lastSeek >= 0.2 { seek(to: t) }
    }

    func endScrub(at t: Double) {
        lastScrub = 0
        seek(to: t)
    }

    func step(_ seconds: Double) { seek(to: now + seconds) }

    func nextLap() {
        let t = now
        if let n = lapMarks.first(where: { $0 > t + 0.5 }) { seek(to: n) }
    }

    /// Torna all'inizio del giro; se è appena cominciato, a quello prima.
    func previousLap() {
        let t = now
        seek(to: lapMarks.last { $0 < t - 3 } ?? range.lowerBound)
    }

    func nextEvent() {
        let t = now
        if let m = keyMoments.first(where: { $0 > t + 1 }) { seek(to: m) }
    }

    func previousEvent() {
        let t = now
        seek(to: keyMoments.last { $0 < t - 3 } ?? range.lowerBound)
    }

    func setSpoilerGuard(_ on: Bool) {
        guard on != spoilerGuard else { return }
        spoilerGuard = on
        UserDefaults.standard.set(on, forKey: Self.guardKey)
    }

    /// In gara i giri del primo; nelle altre sessioni quelli del pilota di riferimento.
    private var lapMarks: [Double] {
        guard let log else { return [] }
        if log.isRace { return log.lapStarts.map { $0.time } }
        let picked = vm?.selected.map { $0.driver_number } ?? []
        let order = picked + state.drivers.map { $0.driver }
        return order.lazy.compactMap { self.starts[$0] }.first { !$0.isEmpty } ?? []
    }

    private var keyMoments: [Double] {
        (log?.markers ?? []).filter { m in
            switch m.kind {
            case .pit, .overtake, .radio: return false
            default: return true
            }
        }.map { $0.from }.sorted()
    }

    // MARK: Battito

    private func tick() {
        guard active else { return }
        let w = Self.wall()
        followLive(w)
        let t = clock.now(w)
        if live == nil, clock.playing, t >= range.upperBound { clock.pause(w) }
        refresh(t)
        fetchPositions(t)
        fetchOutline()
        if w - lastScrub > 0.5 {
            cars.tick(t, rate: clock.rate, session: sessionKey, drivers: carDrivers, since: live == nil ? nil : liveSince, edge: clock.range.upperBound, wall: w)
        }
    }

    /// Chi si vede nella telemetria del momento: i selezionati, o il primo della classifica.
    var carDrivers: [Int] {
        let picked = vm?.selected.filter { !$0.isGuest }.map { $0.driver_number } ?? []
        return picked.isEmpty ? Array(state.drivers.prefix(1).map { $0.driver }) : picked
    }

    private func refresh(_ t: Double) {
        guard let log, t != lastTime else { return }
        lastTime = t
        let past = ReplayLoad.count(items, upTo: t)
        if past != seen { seen = past }
        let new = log.state(at: t)
        var same = new
        same.time = state.time
        guard same != state else { return }
        lapTime = ReplayLoad.typicalLap(new)
        updatePitLoss(new, log)
        state = new
    }

    /// Le soste già viste valgono più del valore pubblicato per il circuito, che però conosce Safety Car e VSC.
    private func updatePitLoss(_ s: SessionState, _ log: SessionLog) {
        guard log.isRace else { return }
        // Si rifà il conto solo se cambia qualcosa che può spostarlo
        let key = s.drivers.reduce(0) { $0 + $1.stops * 2 + ($1.inPit ? 1 : 0) } * 1000 + (s.lap ?? 0) * 4 + (s.status == .safetyCar ? 1 : s.status == .virtualSafetyCar ? 2 : 0)
        guard key != stopsSeen else { return }
        stopsSeen = key
        let published = circuit?.pitLoss
        switch s.status {
        case .safetyCar: pitLoss = published?.sc ?? CircleMap.pitLoss(log, upTo: s.time)
        case .virtualSafetyCar: pitLoss = published?.vsc ?? CircleMap.pitLoss(log, upTo: s.time)
        default: pitLoss = CircleMap.pitLoss(log, upTo: s.time) ?? published?.normal
        }
    }

    // MARK: Posizioni delle auto: si scaricano solo se un pannello le mostra

    func mapAppeared() {
        mapUsers += 1
        tick()
    }

    func mapDisappeared() { mapUsers = max(0, mapUsers - 1) }

    private func fetchPositions(_ t: Double) {
        let w = Self.wall()
        guard active, mapUsers > 0, w - lastScrub > 0.5 else { return }
        var wanted = positions.missing(at: t, rate: clock.rate)
        if live != nil {
            // I dati nuovi arrivano da soli: da REST servono solo gli spezzoni cominciati prima del collegamento
            let edge = clock.range.upperBound
            wanted = wanted.compactMap { r in
                let from = r.lowerBound
                guard from < edge - 5, !(positions.has(from) && (restDone.contains(from) || from >= liveSince ?? .infinity)) else { return nil }
                return from...min(r.upperBound, edge)
            }
        }
        let waiting = wanted.contains { $0.contains(t) }
        if waiting != waitingPositions { waitingPositions = waiting }
        if let start = chunkStart {
            if wanted.contains(where: { abs($0.lowerBound - start) < 1 }) { return }
            dropChunk()                             // si è saltati altrove: quello spezzone non serve più
        }
        guard w >= retryAt, let next = wanted.first else { return }
        chunkID += 1
        let id = chunkID
        let key = sessionKey
        chunkStart = next.lowerBound
        chunkTask = Task { [weak self] in
            do {
                let c = try await ReplayLoad.chunk(session: key, next)
                self?.received(c, id)
            } catch {
                self?.chunkFailed(error, id)
            }
        }
    }

    private func dropChunk() {
        chunkTask?.cancel()
        chunkTask = nil
        chunkStart = nil
        chunkID += 1
    }

    private func received(_ c: TrackChunk, _ id: Int) {
        guard id == chunkID, active else { return }
        chunkStart = nil
        failures = 0
        if positionsError != nil { positionsError = nil }
        let t = now
        if live != nil {
            positions.merge(c)
            restDone.insert(c.from)
        } else {
            positions.add(c)
        }
        positions.keep(near: t)
        positionsVersion += 1
        fetchPositions(t)
    }

    private func chunkFailed(_ error: Error, _ id: Int) {
        guard id == chunkID, active else { return }
        chunkStart = nil
        failures += 1
        retryAt = Self.wall() + min(60, 5 * pow(2, Double(failures - 1)))
        if !(error is CancellationError) { positionsError = error.localizedDescription }
    }

    private func fetchOutline() {
        let w = Self.wall()
        guard mapUsers > 0, outline == nil, outlineTask == nil, outlineTries < 4 || live != nil, w >= outlineRetryAt, let laps = lapsData else { return }
        outlineTries += 1
        let key = sessionKey
        let c = circuit
        let me = run
        outlineTask = Task { [weak self] in
            let o = await ReplayLoad.outline(session: key, laps: laps, circuit: c)
            guard let self, me == self.run, !Task.isCancelled else { return }
            self.outlineTask = nil
            self.outline = o
            if o != nil { self.lapsData = nil }          // non serve più: memoria libera
            self.outlineRetryAt = Self.wall() + (self.live == nil ? 20 : 60)
        }
    }

    /// Falso quando la linea del circuito non si riesce a ricavare.
    var outlinePending: Bool { outline == nil && (outlineTries < 4 || live != nil) }
}
