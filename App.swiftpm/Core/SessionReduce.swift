import Foundation

// MARK: - Stato della sessione a un istante: riduzione degli eventi fino a T
// Nessun evento con time > T entra nel risultato. Un'istantanea ogni 256 eventi evita di ripartire dall'inizio.

extension SessionLog {
    func state(at t: Double) -> SessionState {
        let n = Search.count(events.count, upTo: t) { events[$0].time }
        var r = snapshots.isEmpty ? SessionReducer(self) : snapshots[min(n / SessionRules.snapshotEvery, snapshots.count - 1)]
        while r.applied < n { r.apply(self) }
        return r.state(at: t, self)
    }
}

struct SessionReducer {
    private struct Car {
        var s: DriverState
        var sectorLap: Int?
        var tyreFrom: Int?
        var tyreStartAge: Int?
        var lastSeen: Double?
        var placeAt = 0.0
        var laps: [(lap: Int, time: Double, at: Double)] = []
        var sectors: [(lap: Int, index: Int, time: Double)] = []
        var deleted: Set<Int> = []
        var bestAt = Double.infinity
        var countStop = false

        mutating func findBest() {
            (s.bestLap, s.bestLapNumber, s.bestSectors, bestAt) = (nil, nil, [nil, nil, nil], .infinity)
            for l in laps { offer(l.lap, l.time, l.at) }
            for x in sectors { offer(sector: x.index, x.time, x.lap) }
        }

        mutating func offer(_ lap: Int, _ time: Double, _ at: Double) {
            guard !deleted.contains(lap), time < s.bestLap ?? .infinity else { return }
            (s.bestLap, s.bestLapNumber, bestAt) = (time, lap, at)
        }

        mutating func offer(sector i: Int, _ time: Double, _ lap: Int) {
            guard !deleted.contains(lap), time < s.bestSectors[i] ?? .infinity else { return }
            s.bestSectors[i] = time
        }
    }

    private(set) var applied = 0
    private var cars: [Car] = []
    private var index: [Int: Int] = [:]
    private var yellow = YellowFlags()
    private var weather: WeatherReading?

    init(_ log: SessionLog) {
        for d in log.grid { _ = car(d, log) }
    }

    static func snapshots(_ log: SessionLog) -> [SessionReducer] {
        var r = SessionReducer(log)
        var out = [r]
        while r.applied < log.events.count {
            r.apply(log)
            if r.applied % SessionRules.snapshotEvery == 0 { out.append(r) }
        }
        return out
    }

    private mutating func car(_ d: Int, _ log: SessionLog) -> Int {
        if let i = index[d] { return i }
        var c = Car(s: DriverState(driver: d))
        c.s.inPit = !log.isRace                 // in prove e qualifica si comincia dal box
        cars.append(c)
        index[d] = cars.count - 1
        return cars.count - 1
    }

    /// Applica l'evento successivo.
    mutating func apply(_ log: SessionLog) {
        let e = log.events[applied]
        let note = log.notes[applied]
        applied += 1
        switch e.kind {
        case .position(let d, let place):
            let i = car(d, log)
            cars[i].s.place = place
            cars[i].placeAt = e.time
        case .gap(let d, let leader, let ahead):
            let i = car(d, log)
            if let g = leader { cars[i].s.toLeader = g }        // nil: non cambiato
            if let g = ahead { cars[i].s.toAhead = g }
            // Sotto bandiera rossa i distacchi arrivano anche per chi si è ritirato (San Paolo 2024): non provano nulla.
            if cars[i].s.lap != nil, log.status(.red, at: e.time) == nil { cars[i].lastSeen = e.time }
        case .lapStart(let d, let lap, let out):
            let i = car(d, log)
            cars[i].s.lap = lap
            cars[i].s.lapStart = e.time
            cars[i].lastSeen = e.time
            if out, !log.isRace { cars[i].s.inPit = false }
        case .sector(let d, let lap, let k, let time):
            let i = car(d, log)
            if cars[i].sectorLap != lap {
                cars[i].s.sectors = [nil, nil, nil]
                cars[i].sectorLap = lap
            }
            cars[i].s.sectors[k] = time
            cars[i].sectors.append((lap, k, time))
            cars[i].offer(sector: k, time, lap)
            cars[i].lastSeen = e.time
        case .lapEnd(let d, let lap, let time):
            let i = car(d, log)
            cars[i].s.lastLap = time
            cars[i].laps.append((lap, time, e.time))
            cars[i].offer(lap, time, e.time)
            cars[i].lastSeen = e.time
        case .tyre(let d, let stint, let compound, let age):
            let i = car(d, log)
            cars[i].s.stint = stint
            cars[i].s.compound = compound
            cars[i].tyreStartAge = age
            if case .tyreFrom(let lap)? = note { cars[i].tyreFrom = lap } else { cars[i].tyreFrom = cars[i].s.lap }
        case .pitIn(let d, _):
            let i = car(d, log)
            cars[i].s.inPit = true
            cars[i].lastSeen = e.time
            // Una sosta è un passaggio in corsia a gara in corso: il rientro di tutti sotto bandiera rossa non lo è.
            cars[i].countStop = log.isRace && e.time >= log.start && log.status(.red, at: e.time) == nil
        case .pitOut(let d, _, _):
            let i = car(d, log)
            cars[i].s.inPit = false
            cars[i].lastSeen = e.time
            if cars[i].countStop { cars[i].s.stops += 1 }
            cars[i].countStop = false
        case .message(let m):
            yellow.apply(m)
            switch note {
            case .lapDeleted(let r)?:
                let i = car(r.driver, log)
                cars[i].deleted.insert(r.lap)
                cars[i].findBest()
            case .lapRestored(let r)?:
                let i = car(r.driver, log)
                cars[i].deleted.remove(r.lap)
                cars[i].findBest()
            default: break
            }
        case .weather(let w): weather = w
        case .radio, .overtake: break
        }
    }

    func state(at t: Double, _ log: SessionLog) -> SessionState {
        var out = SessionState(time: t)
        out.weather = weather
        out.yellowSectors = yellow.sectors
        let finished = log.status(.finished, at: t) != nil
        if finished { out.status = .finished }
        else if log.status(.red, at: t) != nil { out.status = .red }
        else if log.status(.safetyCar, at: t) != nil { out.status = .safetyCar }
        else if log.status(.virtualSafetyCar, at: t) != nil { out.status = .virtualSafetyCar }
        else if yellow.isActive { out.status = .yellow }

        let limit = log.isRace ? SessionRules.silenceRace : SessionRules.silenceOther
        let now = log.running(until: t)
        var list = cars
        for i in list.indices {
            if let from = list[i].tyreFrom, let age = list[i].tyreStartAge {
                list[i].s.tyreAge = age + max((list[i].s.lap ?? from) - from, 0) + 1
            }
            // Dedotto: nessun segno di vita da troppo tempo, senza contare bandiera rossa e dopo il traguardo.
            let seen = max(list[i].lastSeen ?? log.start, log.start)
            list[i].s.stopped = t > log.start && !list[i].s.inPit && now - log.running(until: seen) > limit
            if list[i].s.stopped { (list[i].s.toLeader, list[i].s.toAhead) = (nil, nil) }
        }
        if log.isRace {
            list.sort {
                let (a, b) = ($0.s.place ?? .max, $1.s.place ?? .max)
                if a != b { return a < b }
                return $0.placeAt != $1.placeAt ? $0.placeAt > $1.placeAt : $0.s.driver < $1.s.driver
            }
            if let first = list.first, first.s.place == 1, !first.s.stopped, t >= log.start {
                (list[0].s.toLeader, list[0].s.toAhead) = (.seconds(0), nil)
            }
            out.lap = list.compactMap(\.s.lap).max()
            if finished { out.totalLaps = out.lap }
        } else {
            // Per giro migliore fino a qui; a parità chi l'ha fatto prima. Chi non ha un tempo sta in fondo, senza posto.
            list = list.enumerated().sorted {
                let (a, b) = ($0.element, $1.element)
                let (x, y) = (a.s.bestLap ?? .infinity, b.s.bestLap ?? .infinity)
                if x != y { return x < y }
                return a.bestAt != b.bestAt ? a.bestAt < b.bestAt : $0.offset < $1.offset
            }.map(\.element)
            let best = list.first?.s.bestLap
            for i in list.indices {
                let mine = list[i].s.bestLap
                list[i].s.place = mine == nil ? nil : i + 1
                list[i].s.toLeader = mine.flatMap { m in best.map { .seconds(m - $0) } }
                list[i].s.toAhead = i == 0 ? nil : mine.flatMap { m in list[i - 1].s.bestLap.map { .seconds(m - $0) } }
            }
        }
        out.drivers = list.map(\.s)
        out.bestLap = out.drivers.compactMap(\.bestLap).min()
        out.bestSectors = (0..<3).map { k in out.drivers.compactMap { $0.bestSectors[k] }.min() }
        return out
    }
}

extension SessionLog {
    /// Il periodo di quel tipo in corso all'istante t.
    func status(_ s: TrackStatus, at t: Double) -> StatusSpan? {
        phases.last { $0.status == s && $0.from <= t && t < $0.to }
    }

    /// Secondi di sessione con le auto in pista: l'orologio si ferma con bandiera rossa e a sessione finita.
    func running(until t: Double) -> Double {
        var out = t - start
        var covered = -Double.infinity
        for p in phases where (p.status == .red || p.status == .finished) && p.to > start && p.from < t {
            let from = max(p.from, covered, start)
            let to = min(p.to, t)
            if to > from { out -= to - from }
            covered = max(covered, to)
        }
        return out
    }
}
