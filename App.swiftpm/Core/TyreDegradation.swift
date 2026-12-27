import Foundation

// MARK: - Degrado stimato di uno stint
// Dentro uno stint età della gomma e consumo crescono insieme: i dati non li separano. Il carburante è un'ipotesi e
// allarga l'intervallo. La pendenza contiene anche evoluzione della pista, gestione e temperatura.

enum StintDegradation: Equatable {
    case few(cleanLaps: Int)                // "pochi dati"
    case estimated(DegradationFit)

    var fit: DegradationFit? { if case .estimated(let f) = self { return f } else { return nil } }
}

struct DegradationFit: Equatable {
    struct Point: Equatable { let lap: Int; let x: Int; let time: Double }   // s, corretto con il carburante medio

    let stint: StintInput
    let slope: Double                       // s/giro, con il carburante medio
    let low: Double                         // s/giro: rumore dei giri + carburante basso
    let high: Double                        // s/giro: rumore dei giri + carburante alto
    let rawSlope: Double                    // s/giro, senza correzione
    let sampleLow: Double                   // s/giro: solo rumore dei giri, sul valore senza correzione
    let sampleHigh: Double
    let fuel: FuelRange
    let intercept: Double                   // s, tempo corretto a x = 0
    let points: [Point]                     // i giri usati
    let spread: Double                      // s, dispersione attorno alla retta
    /// Falso: x è il giro dello stint, perché l'età della gomma non è nota. La pendenza non cambia.
    let isAgeKnown: Bool

    func time(at x: Double) -> Double { intercept + slope * x }
    /// L'intervallo non tocca lo zero.
    var isClear: Bool { low > 0 || high < 0 }
}

enum TyreDegradation {
    /// Uno stint per volta, nell'ordine di pilota e giro. `skip`: giri in traffico, se si vogliono togliere.
    static func all(_ laps: [JudgedLap], fuel: FuelRange, skip: Set<LapRef> = []) -> [(stint: StintInput, result: StintDegradation)] {
        let groups = Dictionary(grouping: laps.filter { $0.stint != nil }) { LapRef(driver: $0.input.driver, lap: $0.stint?.first ?? 0) }
        return groups.values.compactMap { g in g.first?.stint.map { ($0, fit(g, fuel: fuel, skip: skip)) } }
            .sorted { ($0.0.driver, $0.0.first) < ($1.0.driver, $1.0.first) }
    }

    /// `laps`: i giri di un solo stint.
    static func fit(_ laps: [JudgedLap], fuel: FuelRange, skip: Set<LapRef> = []) -> StintDegradation {
        let used = laps.filter { $0.isClean && !skip.contains($0.ref) }.sorted { $0.input.lap < $1.input.lap }
        guard used.count >= AnalysisTuning.degradationLaps, let stint = used[0].stint else { return .few(cleanLaps: used.count) }
        let isKnown = stint.ageAtStart != nil
        let ages = used.map { $0.age ?? $0.input.lap - stint.first }
        let xs = ages.map(Double.init), raw = used.map { $0.input.time ?? 0 }       // isClean: il tempo c'è
        guard let line = RobustStats.line(xs, raw) else { return .few(cleanLaps: used.count) }

        // Ricampionamento dei residui, riportati alla dispersione vera: una retta ne assorbe una parte.
        let grow = (Double(used.count) / Double(used.count - 2)).squareRoot()
        let residuals = zip(xs, raw).map { ($1 - line.intercept - line.slope * $0) * grow }
        var rng = SeededRandom(seed: AnalysisTuning.seed)
        let slopes = (0..<AnalysisTuning.resamples).compactMap { _ in
            RobustStats.line(xs, xs.map { line.intercept + line.slope * $0 + residuals[rng.index(residuals.count)] })?.slope
        }
        guard let edges = RobustStats.edges(slopes) else { return .few(cleanLaps: used.count) }

        // Il carburante sposta tutte le pendenze della stessa quantità, perché x cresce di uno a giro.
        let origin = used[0].input.lap
        let points = zip(used, ages).map { l, x in
            DegradationFit.Point(lap: l.input.lap, x: x, time: (l.input.time ?? 0) + fuel.mid * Double(l.input.lap - origin))
        }
        let slope = line.slope + fuel.mid
        return .estimated(DegradationFit(
            stint: stint, slope: slope, low: edges.low + fuel.low, high: edges.high + fuel.high,
            rawSlope: line.slope, sampleLow: edges.low, sampleHigh: edges.high, fuel: fuel,
            intercept: RobustStats.median(points.map { $0.time - slope * Double($0.x) }) ?? line.intercept,
            points: points, spread: RobustStats.spread(residuals) ?? 0, isAgeKnown: isKnown))
    }
}

// MARK: - Due stint a pari età

struct AgeComparison: Equatable {
    struct Point: Equatable { let age: Int; let delta: Double }     // s, positivo = il secondo è più lento

    let points: [Point]
    let median: Double?                     // s; nil = "pochi dati"
    let low: Double?                        // rumore + carburante
    let high: Double?
    let isSameCompound: Bool?               // nil = mescola ignota

    var commonLaps: Int { points.count }
    var isFew: Bool { median == nil }
}

enum StintComparison {
    /// Differenza `b - a` alle età che hanno entrambi. I tempi sono riportati al carburante del via, perché i due
    /// stint possono essere in momenti diversi della gara. Resta dentro l'evoluzione della pista.
    static func compare(_ a: [JudgedLap], _ b: [JudgedLap], fuel: FuelRange, skip: Set<LapRef> = []) -> AgeComparison {
        func byAge(_ l: [JudgedLap]) -> [Int: JudgedLap] {
            Dictionary(l.filter { $0.isClean && !skip.contains($0.ref) }.compactMap { j in j.age.map { ($0, j) } },
                       uniquingKeysWith: { x, _ in x })
        }
        let x = byAge(a), y = byAge(b)
        let pairs = x.keys.filter { y[$0] != nil }.sorted().compactMap { k in
            x[k].flatMap { p in y[k].map { (k, p, $0) } }
        }
        let ca = Set(a.map(\.compound)), cb = Set(b.map(\.compound))
        let same: Bool? = ca.contains(nil) || cb.contains(nil) || ca.isEmpty || cb.isEmpty ? nil : ca == cb && ca.count == 1
        return result(pairs, fuel: fuel, same: same)
    }

    static func result(_ pairs: [(age: Int, a: JudgedLap, b: JudgedLap)], fuel: FuelRange, same: Bool?) -> AgeComparison {
        func deltas(_ f: Double) -> [Double] {
            pairs.map { p in
                (p.b.input.time ?? 0) - (p.a.input.time ?? 0) + f * Double(p.b.input.lap - p.a.input.lap)
            }
        }
        let mid = deltas(fuel.mid)
        let points = zip(pairs, mid).map { AgeComparison.Point(age: $0.age, delta: $1) }
        guard points.count >= AnalysisTuning.commonAges else {
            return AgeComparison(points: points, median: nil, low: nil, high: nil, isSameCompound: same)
        }
        let ends = [fuel.low, fuel.high].compactMap { RobustStats.medianInterval(deltas($0)) }
        return AgeComparison(points: points, median: RobustStats.median(mid), low: ends.map(\.low).min(),
                             high: ends.map(\.high).max(), isSameCompound: same)
    }
}
