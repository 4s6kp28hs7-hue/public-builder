import Foundation

// MARK: - Linea della pista e pista circolare

/// Linea chiusa di un giro intero, dal traguardo. Stessa unità dei punti (OpenF1: decimi di metro).
struct TrackPath {
    static let minPoints = 20           // meno di così non è un giro: a 3,7 Hz sarebbero 5 s
    static let maxClosing = 0.05        // tratto mancante tra ultimo e primo punto, in parti di giro
    static let maxDistance = 100.0      // 10 m dalla linea. Abu Dhabi 2026: in pista 9 letture su 10 sotto 0,5 m, corsia box da 11,4 m

    let points: [CarPoint]
    let length: Double
    private let along: [Double]         // distanza di ogni punto dal traguardo

    init?(_ raw: [CarPoint]) {
        var list: [CarPoint] = []
        for p in raw where (p.x != 0 || p.y != 0) && p.x.isFinite && p.y.isFinite && p != list.last { list.append(p) }
        if list.count > 1, list.first == list.last { list.removeLast() }
        guard list.count >= Self.minPoints else { return nil }
        var d = [0.0]
        for i in 1..<list.count { d.append(d[i - 1] + hypot(list[i].x - list[i - 1].x, list[i].y - list[i - 1].y)) }
        let closing = hypot(list[0].x - list[list.count - 1].x, list[0].y - list[list.count - 1].y)
        let total = d[d.count - 1] + closing
        guard total > 0, closing <= total * Self.maxClosing else { return nil }
        points = list
        length = total
        along = d
    }

    func fraction(_ p: CarPoint) -> Double? {
        var best = Double.infinity
        var where_ = 0.0
        for i in points.indices {
            let a = points[i]
            let b = points[i + 1 == points.count ? 0 : i + 1]
            let (dx, dy) = (b.x - a.x, b.y - a.y)
            let span = dx * dx + dy * dy
            let f = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / span, 0), 1)
            let (ex, ey) = (p.x - a.x - f * dx, p.y - a.y - f * dy)
            let d = ex * ex + ey * ey
            if d < best {
                best = d
                where_ = along[i] + f * span.squareRoot()
            }
        }
        guard best <= Self.maxDistance * Self.maxDistance else { return nil }
        let v = where_ / length
        return v >= 1 ? 0 : v
    }
}

struct CircleCar: Equatable {
    let driver: Int
    let angle: Double                   // parti di giro dietro il primo, 0..<1
    let rejoin: Double?                 // dove rientrerebbe fermandosi adesso, stimato
}

enum CircleMap {
    static let cleanLaps = 3            // giri prima della sosta usati come passo di riferimento
    static let lossRange = 5.0...60.0   // s: fuori non è una sosta normale (riparazione, giro sbagliato)

    /// Solo in gara. Fuori chi è fermo e chi non ha un distacco. Per i doppiati il tempo viene dalla somma degli intervalli.
    static func cars(_ s: SessionState, lapTime: Double, pitLoss: Double?) -> [CircleCar] {
        guard s.lap != nil, lapTime > 0, lapTime.isFinite else { return [] }
        func turn(_ seconds: Double) -> Double {
            let v = (seconds / lapTime).truncatingRemainder(dividingBy: 1)
            return v < 0 ? v + 1 : v
        }
        var out: [CircleCar] = []
        var ahead: Double?                  // s dietro il primo dell'auto precedente
        for d in s.drivers where !d.stopped {
            var gap: Double?
            if case .seconds(let v)? = d.toLeader { gap = v }
            else if case .laps? = d.toLeader, let a = ahead, case .seconds(let v)? = d.toAhead { gap = a + v }
            ahead = gap
            guard let g = gap else { continue }
            out.append(CircleCar(driver: d.driver, angle: turn(g), rejoin: d.inPit ? nil : pitLoss.map { turn(g + $0) }))
        }
        return out
    }

    /// Tempo perso con una sosta, stimato: giro di rientro + giro di uscita - 2 giri normali del pilota. Mediana delle soste
    /// il cui giro di uscita è finito entro `t`. Escluse quelle vicine a SC, VSC o bandiera rossa, dove si perde meno.
    static func pitLoss(_ log: SessionLog, upTo t: Double) -> Double? {
        guard log.isRace else { return nil }
        struct Lap { let from: Double; let to: Double; let time: Double }
        var laps: [LapRef: Lap] = [:]
        var pitLaps: Set<LapRef> = []
        for e in log.events {
            if e.time > t { break }
            if case .lapEnd(let d, let n, let time) = e.kind { laps[LapRef(driver: d, lap: n)] = Lap(from: e.time - time, to: e.time, time: time) }
            if case .pitIn(let d, let n?) = e.kind { pitLaps.insert(LapRef(driver: d, lap: n)) }
        }
        func neutral(_ l: Lap) -> Bool {
            log.phases.contains { $0.status != .finished && $0.from < l.to && $0.to > l.from }
        }
        var losses: [Double] = []
        for p in pitLaps {
            func lap(_ k: Int) -> Lap? { laps[LapRef(driver: p.driver, lap: p.lap + k)] }
            guard let a = lap(0), let b = lap(1), !neutral(a), !neutral(b), !pitLaps.contains(LapRef(driver: p.driver, lap: p.lap + 1)) else { continue }
            let clean = (1...cleanLaps).compactMap { k -> Double? in
                guard p.lap - k > 1, !pitLaps.contains(LapRef(driver: p.driver, lap: p.lap - k - 1)),
                      let l = lap(-k), !neutral(l) else { return nil }
                return l.time
            }
            guard let normal = median(clean) else { continue }
            let loss = a.time + b.time - 2 * normal
            if lossRange.contains(loss) { losses.append(loss) }
        }
        return median(losses)
    }

    private static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
