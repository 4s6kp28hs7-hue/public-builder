import Foundation

// MARK: - Passo gara

struct PaceResult: Equatable {
    let drivers: [Int]                      // uno, oppure i piloti della squadra
    let team: String?
    let laps: Int                           // giri usati
    let median: Double?                     // s, corretto per carburante al primo giro; nil = "pochi dati"
    let low: Double?                        // s, intervallo della mediana
    let high: Double?
    let quartiles: [Double]                 // s, per la scatola: 25%, 75%; vuoto se pochi dati
    var gapPercent: Double?                 // % dal migliore
}

enum RacePace {
    /// Giri puliti fuori dal traffico. `compound` e `ages` per la vista a pari gomma.
    static func drivers(_ laps: [JudgedLap], fuel: FuelRange, traffic: Set<LapRef> = [], teams: [Int: String] = [:],
                        compound: String? = nil, ages: ClosedRange<Int>? = nil, least: Int = AnalysisTuning.paceLaps) -> [PaceResult] {
        let groups = Dictionary(grouping: usable(laps, traffic, compound, ages)) { $0.input.driver }
        return ranked(Set(laps.map(\.input.driver)).sorted().map { d in
            result([d], teams[d], groups[d] ?? [], fuel, least)
        })
    }

    /// Tutti i giri dei piloti di una squadra insieme: un compagno lento pesa.
    static func teams(_ laps: [JudgedLap], fuel: FuelRange, traffic: Set<LapRef> = [], teams: [Int: String],
                      compound: String? = nil, ages: ClosedRange<Int>? = nil, least: Int = AnalysisTuning.paceLaps) -> [PaceResult] {
        let good = usable(laps, traffic, compound, ages)
        return ranked(Set(laps.compactMap { teams[$0.input.driver] }).sorted().map { t in
            result(Set(laps.map(\.input.driver)).filter { teams[$0] == t }.sorted(), t, good.filter { teams[$0.input.driver] == t }, fuel, least)
        })
    }

    // MARK: A pari gomma

    /// Una mescola e una fascia d'età che più piloti hanno in comune: lì il passo si confronta senza la strategia.
    struct SameTyre: Equatable {
        let compound: String
        let ages: ClosedRange<Int>
        let drivers: Int                    // quanti hanno abbastanza giri lì dentro
    }

    /// La fascia di `width` giri con più piloti; a parità, quella con più giri, poi la più giovane.
    static func sameTyre(_ laps: [JudgedLap], traffic: Set<LapRef> = [], width: Int = 12, least: Int = AnalysisTuning.sameTyreLaps) -> SameTyre? {
        struct Key: Hashable { let compound: String; let driver: Int }
        var ages: [Key: [Int]] = [:]
        for l in usable(laps, traffic, nil, nil) {
            if let c = l.compound, let a = l.age { ages[Key(compound: c, driver: l.input.driver), default: []].append(a) }
        }
        var best: (score: (Int, Int), window: SameTyre)?
        for c in Set(ages.keys.map(\.compound)).sorted() {
            let lists = ages.filter { $0.key.compound == c }.map(\.value)
            for from in 1...max((lists.flatMap { $0 }.max() ?? 1) - width + 1, 1) {
                let r = from...(from + width - 1)
                let counts = lists.map { $0.filter(r.contains).count }.filter { $0 >= least }
                let score = (counts.count, counts.reduce(0, +))
                if counts.count > 1, best.map({ score > $0.score }) ?? true { best = (score, SameTyre(compound: c, ages: r, drivers: counts.count)) }
            }
        }
        return best?.window
    }

    private static func usable(_ laps: [JudgedLap], _ traffic: Set<LapRef>, _ compound: String?, _ ages: ClosedRange<Int>?) -> [JudgedLap] {
        laps.filter { l in
            l.isClean && !traffic.contains(l.ref) && (compound == nil || l.compound == compound)
                && (ages.map { r in l.age.map(r.contains) ?? false } ?? true)
        }
    }

    private static func result(_ drivers: [Int], _ team: String?, _ laps: [JudgedLap], _ fuel: FuelRange, _ least: Int) -> PaceResult {
        let t = laps.compactMap { l in l.input.time.map { $0 + fuel.mid * Double(l.input.lap - 1) } }
        guard t.count >= least else {
            return PaceResult(drivers: drivers, team: team, laps: t.count, median: nil, low: nil, high: nil, quartiles: [])
        }
        let e = RobustStats.medianInterval(t)
        return PaceResult(drivers: drivers, team: team, laps: t.count, median: RobustStats.median(t), low: e?.low, high: e?.high,
                          quartiles: [0.25, 0.75].compactMap { RobustStats.quantile(t, $0) })
    }

    /// Dal più veloce; in fondo chi ha pochi dati.
    private static func ranked(_ list: [PaceResult]) -> [PaceResult] {
        let best = list.compactMap(\.median).min()
        return list.map { r in
            var r = r
            if let m = r.median, let b = best { r.gapPercent = (m / b - 1) * 100 }
            return r
        }.sorted { ($0.median ?? .infinity, $0.drivers.first ?? 0) < ($1.median ?? .infinity, $1.drivers.first ?? 0) }
    }

    // MARK: Costanza

    struct Consistency: Equatable {
        let driver: Int
        let laps: Int
        let spread: Double?                 // s, dispersione tipica; nil = "pochi dati"
    }

    /// Dispersione attorno alla retta di ogni stint: tolti degrado e carburante, resta quanto il pilota varia.
    static func consistency(_ laps: [JudgedLap], traffic: Set<LapRef> = []) -> [Consistency] {
        var residuals: [Int: [Double]] = [:]
        for l in TyreDegradation.all(laps, fuel: .none, skip: traffic) {
            guard let f = l.result.fit else { continue }
            let grow = (Double(f.points.count) / Double(f.points.count - 2)).squareRoot()
            residuals[l.stint.driver, default: []] += f.points.map { ($0.time - f.time(at: Double($0.x))) * grow }
        }
        return Set(laps.map(\.input.driver)).sorted().map { d in
            let r = residuals[d] ?? []
            return Consistency(driver: d, laps: r.count, spread: r.count >= AnalysisTuning.paceLaps ? RobustStats.spread(r) : nil)
        }.sorted { ($0.spread ?? .infinity, $0.driver) < ($1.spread ?? .infinity, $1.driver) }
    }
}

// MARK: - Long run delle libere

struct LongRun: Equatable {
    let driver: Int
    let compound: String?
    let laps: [Int]
    let median: Double                      // s, come misurato: carburante e motore ignoti
    /// s/giro, senza correzione: contiene il consumo, che nelle libere non si conosce. nil sotto i 6 giri.
    let rawSlope: Double?
    let slopeLow: Double?
    let slopeHigh: Double?
}

enum LongRuns {
    /// Tratti di almeno 5 giri consecutivi entro ±3% della mediana del tratto utile dello stint.
    static func find(_ laps: [JudgedLap]) -> [LongRun] {
        let groups = Dictionary(grouping: laps.filter { $0.stint != nil && $0.isClean }) {
            LapRef(driver: $0.input.driver, lap: $0.stint?.first ?? 0)
        }
        return groups.values.flatMap { g -> [LongRun] in
            guard let m = RobustStats.median(g.compactMap(\.input.time)) else { return [] }
            let near = g.filter { abs(($0.input.time ?? 0) / m - 1) <= AnalysisTuning.longRunBand }.sorted { $0.input.lap < $1.input.lap }
            var runs: [[JudgedLap]] = []
            for l in near {
                if let last = runs.last?.last, l.input.lap == last.input.lap + 1 { runs[runs.count - 1].append(l) } else { runs.append([l]) }
            }
            return runs.filter { $0.count >= AnalysisTuning.longRunLaps }.compactMap { r in
                guard let med = RobustStats.median(r.compactMap(\.input.time)) else { return nil }
                let f = TyreDegradation.fit(r, fuel: .none).fit
                return LongRun(driver: r[0].input.driver, compound: r[0].compound, laps: r.map(\.input.lap), median: med,
                               rawSlope: f?.rawSlope, slopeLow: f?.sampleLow, slopeHigh: f?.sampleHigh)
            }
        }.sorted { ($0.median, $0.driver, $0.laps[0]) < ($1.median, $1.driver, $1.laps[0]) }
    }
}
