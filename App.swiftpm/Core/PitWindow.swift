import Foundation

// MARK: - Finestra di sosta: dove sarebbe rientrato un pilota, giro per giro
// Gli altri fanno ciò che hanno fatto davvero; al pilota si aggiunge il tempo che una sosta costa in pista in questa gara.
// Il confronto è al traguardo del giro di uscita: "davanti" è l'auto che ci è passata prima, anche se doppiata, ma non chi sta
// rientrando ai box.
// Dopo non dice nulla: gomme fresche, sorpassi e reazioni degli altri non sono previsti.

struct PitExit: Equatable {
    struct Car: Equatable {
        let driver: Int
        let gap: Double                     // s
    }

    let lap: Int                            // giro di rientro
    let place: Int                          // posizione alla fine del giro di uscita
    let ahead: Car?
    let behind: Car?
    let condition: PitCost.Condition        // verde, VSC o safety car: decide il costo usato
    let isReal: Bool                        // si è fermato davvero qui: tempi misurati, non stimati
    let cost: Double?                       // s, il costo usato per la stima

    /// Nessuno abbastanza vicino davanti da rallentarlo.
    var isClear: Bool { (ahead?.gap ?? .infinity) > AnalysisTuning.trafficGap }
    /// Quanto basta per dirlo: per una sosta stimata serve più margine dell'errore.
    var hasRoom: Bool { isReal ? isClear : (ahead?.gap ?? .infinity) > AnalysisTuning.exitRoom }
}

/// Una sosta vera prevista senza guardarla.
struct PitCheck: Equatable {
    let ref: LapRef
    let error: Double                       // s, previsto meno vero
    let place: Int
    let realPlace: Int
    let gap: Double?                        // s dall'auto davanti, previsti; nil = nessuna
    let realClear: Bool
}

struct PitWindow {
    private let ends: [Int: [Int: Double]]              // pilota → giro → istante al traguardo
    private let crossings: [(time: Double, driver: Int)]
    private let laps: [Int: [Int: JudgedLap]]
    private let costs: [LapRef: PitCost]
    private let losses: [LapRef: Double]                // soste in verde, asciutto, senza penalità
    private let conditions: [PitCost.Condition: Double]
    private let windows: [TrackWindow]

    /// Tempo perso in pista con una sosta in verde: mediana, s.
    let loss: Double?
    let count: Int

    /// `windows` da `CleanLaps.neutral`: dicono se la sosta cade dentro o fuori una safety car.
    init(_ judged: [JudgedLap], costs: [PitCost], windows: [TrackWindow] = []) {
        var ends: [Int: [Int: Double]] = [:]
        var laps: [Int: [Int: JudgedLap]] = [:]
        for (d, unsorted) in Dictionary(grouping: judged, by: { $0.input.driver }) {
            let list = unsorted.sorted { $0.input.lap < $1.input.lap }
            for (i, l) in list.enumerated() {
                laps[d, default: [:]][l.input.lap] = l
                let next = i + 1 < list.count && list[i + 1].input.lap == l.input.lap + 1 ? list[i + 1].input : nil
                if let s = CleanLaps.span(l.input, next: next) { ends[d, default: [:]][l.input.lap] = s.1 }
            }
        }
        self.ends = ends
        self.laps = laps
        self.windows = windows
        crossings = ends.flatMap { d, list in
            list.filter { laps[d]?[$0.key]?.reasons.contains(.inLap) != true }.values.map { (time: $0, driver: d) }
        }.sorted { ($0.time, $0.driver) < ($1.time, $1.driver) }
        self.costs = Dictionary(costs.map { (LapRef(driver: $0.driver, lap: $0.lap), $0) }, uniquingKeysWith: { a, _ in a })
        var losses: [LapRef: Double] = [:]
        for c in costs where c.condition == .green && !c.hasPenalty {
            let around = [c.lap, c.lap + 1].compactMap { laps[c.driver]?[$0] }
            let bad: Set<LapExclusion> = [.safetyCar, .virtual, .red, .wet]
            guard around.count == 2, around.allSatisfy({ bad.isDisjoint(with: $0.reasons) }),
                  let a = ends[c.driver]?[c.lap - 1], let b = ends[c.driver]?[c.lap + 1],
                  let normal = Self.normal(laps[c.driver] ?? [:], before: c.lap) else { continue }
            losses[LapRef(driver: c.driver, lap: c.lap)] = b - a - 2 * normal
        }
        self.losses = losses
        loss = losses.count < AnalysisTuning.exitStops ? nil : RobustStats.median(Array(losses.values))
        count = losses.count
        conditions = Dictionary(PitLoss.summary(costs).filter { [.virtual, .safetyCar].contains($0.condition) }.map { ($0.condition, $0.median) },
                                uniquingKeysWith: { a, _ in a })
    }

    /// Mediana dei giri puliti subito prima, s.
    private static func normal(_ laps: [Int: JudgedLap], before lap: Int) -> Double? {
        let near = stride(from: lap - 1, to: lap - 1 - AnalysisTuning.pitReferenceReach, by: -1).compactMap { laps[$0] }.filter { $0.isClean }
        let t = near.prefix(AnalysisTuning.pitReferenceLaps).compactMap { $0.input.time }
        return t.count == AnalysisTuning.pitReferenceLaps ? RobustStats.median(t) : nil
    }

    /// Un giro alla volta per tutta la gara. Mancano i giri per cui il conto non si può fare: bagnato, bandiera rossa, subito dopo una sosta.
    func exits(_ driver: Int) -> [PitExit] {
        guard let mine = laps[driver], let last = ends[driver]?.keys.max(), last > 3 else { return [] }
        return (2..<last).compactMap { n in
            if let c = costs[LapRef(driver: driver, lap: n)] {
                guard c.condition != .red, let t = ends[driver]?[n + 1] else { return nil }
                return exit(driver, n, t, c.condition, nil)
            }
            guard let a = mine[n], let b = mine[n + 1] else { return nil }
            let r = Set(a.reasons + b.reasons)
            guard r.isDisjoint(with: [.wet, .red]) else { return nil }
            guard let line = ends[driver]?[n], let kind = condition(line), let cost = kind == .green ? loss : conditions[kind] else { return nil }
            let calm: Bool = r.isDisjoint(with: [.safetyCar, .virtual])
            guard let t = moment(driver, n, cost, stopped: !r.isDisjoint(with: [.inLap, .outLap]), green: calm) else { return nil }
            return exit(driver, n, t, kind, cost)
        }
    }

    /// Conta dove cade la corsia box, non il giro: una VSC finita a metà giro non fa risparmiare nulla. Nil se la corsia è a cavallo.
    private func condition(_ line: Double) -> PitCost.Condition? {
        let lane = (line - AnalysisTuning.laneBefore)...(line + AnalysisTuning.laneAfter)
        let hit = windows.filter { $0.overlaps(lane.lowerBound, lane.upperBound) }
        guard let w = hit.first else { return .green }
        guard hit.count == 1, w.start <= lane.lowerBound, w.end >= lane.upperBound else { return nil }
        return w.kind == .safetyCar ? .safetyCar : w.kind == .virtual ? .virtual : nil
    }

    /// Quando finirebbe il giro di uscita. Senza soste vicine si parte dal suo vero passaggio, altrimenti dal suo passo.
    private func moment(_ d: Int, _ n: Int, _ cost: Double, stopped: Bool, green: Bool) -> Double? {
        if !stopped { return ends[d]?[n + 1].map { $0 + cost } }
        guard green, laps[d]?[n]?.reasons.contains(.outLap) != true, let from = ends[d]?[n - 1], let normal = Self.normal(laps[d] ?? [:], before: n) else { return nil }
        return from + 2 * normal + cost
    }

    private func exit(_ d: Int, _ n: Int, _ t: Double, _ c: PitCost.Condition, _ cost: Double?) -> PitExit {
        let place = 1 + ends.filter { $0.key != d && ($0.value[n + 1] ?? .infinity) < t }.count
        let i = Search.count(crossings.count, upTo: t) { crossings[$0].time }
        let ahead = crossings[..<i].last { $0.driver != d }, behind = crossings[i...].first { $0.driver != d }
        // Oltre un giro intero la pista è vuota
        let lap = laps[d]?[n - 1]?.input.time ?? 90
        func car(_ x: (time: Double, driver: Int)?) -> PitExit.Car? { x.flatMap { abs($0.time - t) < lap ? PitExit.Car(driver: $0.driver, gap: abs($0.time - t)) : nil } }
        return PitExit(lap: n, place: place, ahead: car(ahead), behind: car(behind), condition: c, isReal: cost == nil, cost: cost)
    }

    /// Ogni sosta vera in verde, prevista con il costo delle altre soste della gara: mai con il suo.
    func check() -> [PitCheck] {
        losses.sorted { ($0.key.lap, $0.key.driver) < ($1.key.lap, $1.key.driver) }.compactMap { ref, own in
            let others = losses.filter { $0.key != ref }.map { $0.value }
            guard others.count >= AnalysisTuning.pitRivals, let cost = RobustStats.median(others), let t = ends[ref.driver]?[ref.lap + 1] else { return nil }
            let guess = exit(ref.driver, ref.lap, t - own + cost, .green, cost), real = exit(ref.driver, ref.lap, t, .green, nil)
            return PitCheck(ref: ref, error: cost - own, place: guess.place, realPlace: real.place, gap: guess.ahead?.gap, realClear: real.isClear)
        }
    }
}
