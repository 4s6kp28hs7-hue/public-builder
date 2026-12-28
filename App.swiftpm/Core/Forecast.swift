import Foundation

// MARK: - Previsione di qualifica e gara, versione 1
// Le probabilità vengono da simulazioni con seme fisso: stessi dati, stessi numeri. Accanto c'è sempre il metodo
// semplice (ultimo ordine sul giro, griglia). Vince il modello solo se la prova sul passato lo dice.

struct ForecastLine: Equatable {
    let driver: Int
    let position: Int                       // ordine previsto
    let meanPosition: Double                // media delle simulazioni, ritiri compresi
    let first: Double                       // probabilità 0-1: pole o vittoria
    let topThree: Double                    // primi tre, o podio
    let topTen: Double                      // Q3, o punti
    let missing: [ForecastEvidence]         // dati che mancavano per questo pilota
}

enum ForecastEvidence: String, CaseIterable {
    case practice = "Giro ideale delle libere"
    case recentQualifying = "Ultime qualifiche"
    case lastSession = "Tempo nell'ultima sessione"
    case grid = "Griglia"
    case longRun = "Passo dei long run"
    case recentRaces = "Passo delle ultime gare"

    /// Ciò che si mostra.
    var title: String {
        switch self {
        case .practice: return "Ideal lap in practice"
        case .recentQualifying: return "Recent qualifying"
        case .lastSession: return "Time in the last session"
        case .grid: return "Grid"
        case .longRun: return "Long run pace"
        case .recentRaces: return "Pace in recent races"
        }
    }
}

enum ForecastTrust: String {
    case normal = "Normale", limited = "Limitata", unreliable = "Non affidabile"

    /// Ciò che si mostra.
    var title: String {
        switch self {
        case .normal: return "Normal"
        case .limited: return "Limited"
        case .unreliable: return "Unreliable"
        }
    }
}

/// Che cosa si sa del fine settimana e che cambia quanto fidarsi.
struct ForecastSetting: Equatable {
    var isWet = false                       // pista bagnata, prevista o in corso
    var isSprint = false                    // una sola sessione di libere
}

struct ForecastReport: Equatable {
    enum Kind: String {
        case qualifying = "Qualifica", race = "Gara"

        /// Ciò che si mostra.
        var title: String { self == .race ? "Race" : "Qualifying" }
    }
    let kind: Kind
    let version: String
    let model: [ForecastLine]
    let baseline: [ForecastLine]
    let baselineName: String
    let used: [ForecastEvidence]
    let limits: [String]
    let trust: ForecastTrust
    let proof: ForecastProof?               // nil = "non ancora provata sul passato"

    /// Il modello si mostra solo se ha battuto il metodo semplice in modo chiaro.
    var isModelShown: Bool { proof?.isModelBetter ?? false }
    var shown: [ForecastLine] { isModelShown ? model : baseline }
}

struct QualifyingEntry: Equatable {
    let driver: Int
    var practiceIdeal: Double?              // s, miglior giro ideale a settori prima della qualifica
    var lastBest: Double?                   // s, miglior giro dell'ultima sessione prima della qualifica
    var recentGaps: [Double] = []           // % dalla pole nelle ultime qualifiche asciutte, la più recente in fondo
}

struct RaceEntry: Equatable {
    let driver: Int
    var grid: Int?                          // nil = parte dalla corsia dei box
    var longRun: Double?                    // % dalla mediana del gruppo, negativo = più veloce
    var recentPace: [Double] = []           // % dalla mediana del gruppo, la più recente in fondo
}

struct QualifyingModel: Equatable {
    let weight: Double                      // 0-1: peso delle libere, il resto è la forma
    let errors: [Double]                    // punti %, errori passati (vero meno previsto) da cui si estrae
    let baselineStrength: Double            // forza dell'ordine semplice nella simulazione
}

struct RaceModel: Equatable {
    let grid: Double                        // peso del logaritmo della griglia
    let longRun: Double                     // peso di 1% di passo nei long run
    let recent: Double                      // peso di 1% di passo nelle ultime gare
    let retirement: Double                  // 0-1, frequenza dei non arrivati
    let baselineStrength: Double
}

enum Forecast {
    static let version = "1"

    // MARK: Qualifica

    static func qualifying(_ entries: [QualifyingEntry], model: QualifyingModel, setting: ForecastSetting = .init(),
                           proof: ForecastProof? = nil, simulations: Int = AnalysisTuning.simulations) -> ForecastReport {
        let scores = qualifyingScores(entries, weight: model.weight)
        let missing = entries.map { e -> [ForecastEvidence] in
            (e.practiceIdeal == nil ? [.practice] : []) + (e.recentGaps.isEmpty ? [.recentQualifying] : [])
        }
        let lines = simulate(entries.map(\.driver), order: scores, missing: missing, count: simulations) { rng in
            model.errors.isEmpty ? scores : scores.map { $0 + model.errors[rng.index(model.errors.count)] }
        }
        let last = entries.map { $0.lastBest ?? .infinity }
        var limits = ["Fuel, engine modes and effort in practice are unknown", "Mistakes and flags cannot be predicted"]
        if setting.isSprint { limits.append("A sprint weekend has only one practice session") }
        return ForecastReport(
            kind: .qualifying, version: version, model: lines,
            baseline: baseline(entries.map(\.driver), last, strength: model.baselineStrength, retirement: 0,
                               missing: entries.map { $0.lastBest == nil ? [.lastSession] : [] }, count: simulations),
            baselineName: "Last session order",
            used: [(ForecastEvidence.practice, entries.contains { $0.practiceIdeal != nil }),
                   (.recentQualifying, entries.contains { !$0.recentGaps.isEmpty })].filter(\.1).map(\.0),
            limits: limits + weather(setting), trust: trust(setting, missing: missing, of: 2), proof: proof)
    }

    /// Scarto previsto dalla pole, in %. Con un solo dato si usa quello; senza dati, il 75° percentile del gruppo.
    static func qualifyingScores(_ entries: [QualifyingEntry], weight: Double) -> [Double] {
        let best = entries.compactMap(\.practiceIdeal).min()
        let raw = entries.map { e -> Double? in
            let p = e.practiceIdeal.flatMap { t in best.map { (t / $0 - 1) * 100 } }
            let f = RobustStats.median(Array(e.recentGaps.suffix(AnalysisTuning.recentRaces)))
            if let p, let f { return weight * p + (1 - weight) * f }
            return p ?? f
        }
        let unknown = RobustStats.quantile(raw.compactMap { $0 }, 0.75) ?? 0
        return raw.map { $0 ?? unknown }
    }

    // MARK: Gara

    static func race(_ entries: [RaceEntry], model: RaceModel, setting: ForecastSetting = .init(),
                     proof: ForecastProof? = nil, simulations: Int = AnalysisTuning.simulations) -> ForecastReport {
        let x = raceFeatures(entries)
        let strength = x.map { $0[0] * model.grid + $0[1] * model.longRun + $0[2] * model.recent }
        let missing = entries.map { e -> [ForecastEvidence] in
            (e.grid == nil ? [.grid] : []) + (e.longRun == nil ? [.longRun] : []) + (e.recentPace.isEmpty ? [.recentRaces] : [])
        }
        let lines = simulate(entries.map(\.driver), order: strength.map { -$0 }, missing: missing, count: simulations) { rng in
            strength.map { finish($0, model.retirement, &rng) }
        }
        var limits = ["Safety cars, failures, contact and strategy are not in the model",
                      "Retirement is equally likely for everyone", "Fuel load in long runs is unknown"]
        if setting.isSprint { limits.append("A sprint weekend has only one practice session") }
        return ForecastReport(
            kind: .race, version: version, model: lines,
            baseline: baseline(entries.map(\.driver), entries.map { $0.grid.map(Double.init) ?? .infinity },
                               strength: model.baselineStrength, retirement: model.retirement,
                               missing: entries.map { $0.grid == nil ? [.grid] : [] }, count: simulations),
            baselineName: "Grid order",
            used: [(ForecastEvidence.grid, entries.contains { $0.grid != nil }), (.longRun, entries.contains { $0.longRun != nil }),
                   (.recentRaces, entries.contains { !$0.recentPace.isEmpty })].filter(\.1).map(\.0),
            limits: limits + weather(setting), trust: trust(setting, missing: missing, of: 3), proof: proof)
    }

    /// Griglia (logaritmo, col segno cambiato), long run e forma (col segno cambiato). Dove manca un passo si usa la
    /// mediana dei quattro piloti più vicini in griglia che lo hanno.
    static func raceFeatures(_ entries: [RaceEntry]) -> [[Double]] {
        let grid = entries.map { Double($0.grid ?? entries.count + 1) }
        func filled(_ v: [Double?]) -> [Double] {
            v.indices.map { i in
                if let x = v[i] { return x }
                let near = v.indices.filter { v[$0] != nil }.sorted { (abs(grid[$0] - grid[i]), $0) < (abs(grid[$1] - grid[i]), $1) }
                return RobustStats.median(near.prefix(4).compactMap { v[$0] }) ?? 0
            }
        }
        let long = filled(entries.map(\.longRun))
        let recent = filled(entries.map { RobustStats.median(Array($0.recentPace.suffix(AnalysisTuning.recentRaces))) })
        return entries.indices.map { [-log(max(grid[$0], 1)), -long[$0], -recent[$0]] }
    }

    // MARK: Simulazioni

    /// Metodo semplice: conta solo il posto nell'ordine. Chi non ha il dato va in fondo.
    private static func baseline(_ drivers: [Int], _ value: [Double], strength: Double, retirement: Double,
                                 missing: [[ForecastEvidence]], count: Int) -> [ForecastLine] {
        let order = value.indices.sorted { (value[$0], $0) < (value[$1], $1) }
        var rank = [Double](repeating: 0, count: value.count)
        for (i, k) in order.enumerated() { rank[k] = Double(i + 1) }
        return simulate(drivers, order: rank, missing: missing, count: count) { rng in
            rank.map { finish(-log($0) * strength, retirement, &rng) }
        }
    }

    /// Un arrivo a caso secondo Plackett-Luce: forza più rumore di Gumbel. Più basso = davanti; i ritirati in fondo.
    private static func finish(_ strength: Double, _ retirement: Double, _ rng: inout SeededRandom) -> Double {
        let noise = -log(-log(max(rng.unit(), 1e-300)))
        return -(strength + noise) + (rng.unit() < retirement ? 1e6 : 0)
    }

    private static func simulate(_ drivers: [Int], order: [Double], missing: [[ForecastEvidence]], count: Int,
                                 draw: (inout SeededRandom) -> [Double]) -> [ForecastLine] {
        var rng = SeededRandom(seed: AnalysisTuning.seed)
        let n = drivers.count
        var sum = [Double](repeating: 0, count: n), first = sum, three = sum, ten = sum
        for _ in 0..<max(count, 1) {
            let v = draw(&rng)
            for (i, k) in v.indices.sorted(by: { (v[$0], $0) < (v[$1], $1) }).enumerated() {
                sum[k] += Double(i + 1)
                if i < 1 { first[k] += 1 }
                if i < 3 { three[k] += 1 }
                if i < 10 { ten[k] += 1 }
            }
        }
        let c = Double(max(count, 1))
        return drivers.indices.sorted { (order[$0], $0) < (order[$1], $1) }.enumerated().map { i, k in
            ForecastLine(driver: drivers[k], position: i + 1, meanPosition: sum[k] / c, first: first[k] / c,
                         topThree: three[k] / c, topTen: ten[k] / c, missing: missing[k])
        }
    }

    private static func weather(_ s: ForecastSetting) -> [String] {
        s.isWet ? ["The session it starts from was wet: it says less about dry pace, and the model is tuned for dry running"] : []
    }

    private static func trust(_ s: ForecastSetting, missing: [[ForecastEvidence]], of kinds: Int) -> ForecastTrust {
        if s.isWet || missing.isEmpty { return .unreliable }
        let share = Double(missing.reduce(0) { $0 + $1.count }) / Double(missing.count * kinds)
        return s.isSprint || share > AnalysisTuning.fewEvidence ? .limited : .normal
    }
}

// MARK: - Dati per le previsioni

enum ForecastInputs {
    /// Giro ideale a settori: somma dei migliori settori. Fuori rientri, uscite (la corsia accorcia o allunga) e giri cancellati.
    static func idealLaps(_ laps: [JudgedLap]) -> [Int: Double] {
        Dictionary(grouping: laps.filter { Set($0.reasons).isDisjoint(with: [.inLap, .outLap, .deleted]) }) { $0.input.driver }
            .compactMapValues { l in
                let best = (0..<3).compactMap { i in l.compactMap { i < $0.input.sectors.count ? $0.input.sectors[i] : nil }.min() }
                return best.count == 3 ? best.reduce(0, +) : nil
            }
    }

    /// Miglior giro non cancellato.
    static func bestLaps(_ laps: [JudgedLap]) -> [Int: Double] {
        Dictionary(grouping: laps.filter { !$0.reasons.contains(.deleted) }) { $0.input.driver }
            .compactMapValues { $0.compactMap(\.input.time).min() }
    }

    /// Passo del fine settimana: per ogni sessione lo scarto dalla mediana del gruppo, poi la media pesata sui giri.
    /// Dalle libere il long run più veloce; dalla sprint il passo gara.
    static func weekendPace(practices: [[JudgedLap]], sprint: [JudgedLap]? = nil, sprintFuel: FuelRange = .none) -> [Int: Double] {
        var sum: [Int: (value: Double, laps: Double)] = [:]
        func add(_ pace: [Int: (time: Double, laps: Int)]) {
            guard pace.count >= 6, let m = RobustStats.median(pace.values.map(\.time)) else { return }   // meno di 6: niente gruppo
            for (d, p) in pace {
                let old = sum[d] ?? (0, 0)
                sum[d] = (old.value + (p.time / m - 1) * 100 * Double(p.laps), old.laps + Double(p.laps))
            }
        }
        for s in practices {
            var best: [Int: (time: Double, laps: Int)] = [:]
            for r in LongRuns.find(s) where best[r.driver] == nil { best[r.driver] = (r.median, r.laps.count) }   // già in ordine
            add(best)
        }
        if let s = sprint { add(paces(s, fuel: sprintFuel)) }
        return sum.mapValues { $0.value / $0.laps }
    }

    /// Passo di una gara finita: scarto % dalla mediana del gruppo, per la forma delle gare dopo.
    static func racePace(_ laps: [JudgedLap], fuel: FuelRange) -> [Int: Double] {
        let p = paces(laps, fuel: fuel)
        guard p.count >= 6, let m = RobustStats.median(p.values.map(\.time)) else { return [:] }
        return p.mapValues { ($0.time / m - 1) * 100 }
    }

    private static func paces(_ laps: [JudgedLap], fuel: FuelRange) -> [Int: (time: Double, laps: Int)] {
        Dictionary(RacePace.drivers(laps, fuel: fuel).compactMap { r in r.median.map { (r.drivers[0], (time: $0, laps: r.laps)) } },
                   uniquingKeysWith: { a, _ in a })
    }
}
