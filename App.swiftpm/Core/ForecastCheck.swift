import Foundation

// MARK: - Quanto sbaglia una previsione
// Regola: per la gara N si tara solo sulle gare prima. Mai mescolare le gare a caso.

struct ForecastError: Equatable {
    let position: Double                    // posizioni, errore medio assoluto
    let spearman: Double                    // media delle gare, 1 = ordine perfetto
    let brierFirst: Double                  // 0 = perfetto; più basso è meglio
    let brierTopThree: Double
    let brierTopTen: Double
}

struct CalibrationBin: Equatable {
    let low: Double                         // probabilità detta, da
    let high: Double                        // a
    let said: Double                        // media detta
    let happened: Double                    // quota avvenuta
    let count: Int
}

/// Esito di una prova sul passato: errore del modello e del metodo semplice sulle stesse gare.
struct ForecastProof: Equatable {
    let races: Int
    let period: String                      // "2026"
    let model: ForecastError
    let baseline: ForecastError
    /// Posizioni guadagnate dal modello per pilota (semplice meno modello), con intervallo al 90% sulle gare.
    let gain: Double
    let gainLow: Double
    let gainHigh: Double

    /// Il guadagno non si spiega con il caso: solo allora il modello prende il posto del metodo semplice.
    var isModelBetter: Bool { gainLow > 0 }
}

struct ForecastCase {
    let model: [ForecastLine]
    let baseline: [ForecastLine]
    let actual: [Int]                       // piloti in ordine d'arrivo
}

enum ForecastCheck {
    /// `nil` se non c'è nessuna gara confrontabile.
    static func evaluate(_ cases: [ForecastCase], period: String) -> ForecastProof? {
        let model = cases.compactMap { score($0.model, $0.actual) }, base = cases.compactMap { score($0.baseline, $0.actual) }
        guard !model.isEmpty, model.count == base.count else { return nil }
        let gains = zip(base, model).map { $0.position - $1.position }
        var rng = SeededRandom(seed: AnalysisTuning.seed)
        let means = (0..<AnalysisTuning.resamples * 5).map { _ in average(gains.map { _ in gains[rng.index(gains.count)] }) }
        let e = RobustStats.edges(means) ?? (0, 0)
        return ForecastProof(races: model.count, period: period, model: mean(model), baseline: mean(base),
                             gain: average(gains), gainLow: gains.count > 1 ? e.low : -.infinity, gainHigh: gains.count > 1 ? e.high : .infinity)
    }

    /// Una gara. Le posizioni si rifanno sui soli piloti presenti in entrambi gli elenchi.
    static func score(_ lines: [ForecastLine], _ actual: [Int]) -> ForecastError? {
        let known = Set(actual)
        let said = lines.sorted { $0.position < $1.position }.filter { known.contains($0.driver) }
        let listed = Set(said.map(\.driver))
        let real = Dictionary(actual.filter(listed.contains).enumerated().map { ($1, $0 + 1) }, uniquingKeysWith: { a, _ in a })
        guard said.count > 2 else { return nil }
        let a = said.indices.map { Double($0 + 1) }, b = said.map { Double(real[$0.driver] ?? 0) }
        func brier(_ p: KeyPath<ForecastLine, Double>, _ top: Int) -> Double {
            average(said.map { l in
                let y = (real[l.driver] ?? .max) <= top ? 1.0 : 0
                return (l[keyPath: p] - y) * (l[keyPath: p] - y)
            })
        }
        return ForecastError(position: average(zip(a, b).map { abs($0 - $1) }), spearman: RobustStats.spearman(a, b) ?? 0,
                             brierFirst: brier(\.first, 1), brierTopThree: brier(\.topThree, 3), brierTopTen: brier(\.topTen, 10))
    }

    /// "Detto 30%, successo quante volte": tutte le probabilità di primo posto, primi tre e primi dieci insieme.
    static func calibration(_ cases: [(lines: [ForecastLine], actual: [Int])], bins: Int = 10) -> [CalibrationBin] {
        var all: [[(said: Double, happened: Double)]] = Array(repeating: [], count: bins)
        for c in cases {
            for l in c.lines {
                guard let i = c.actual.firstIndex(of: l.driver) else { continue }
                for (p, top) in [(l.first, 1), (l.topThree, 3), (l.topTen, 10)] {
                    all[min(Int(p * Double(bins)), bins - 1)].append((p, i < top ? 1 : 0))
                }
            }
        }
        return all.enumerated().compactMap { i, v in
            v.isEmpty ? nil : CalibrationBin(low: Double(i) / Double(bins), high: Double(i + 1) / Double(bins),
                                             said: average(v.map(\.said)), happened: average(v.map(\.happened)), count: v.count)
        }
    }

    private static func average(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
    private static func mean(_ v: [ForecastError]) -> ForecastError {
        ForecastError(position: average(v.map(\.position)), spearman: average(v.map(\.spearman)), brierFirst: average(v.map(\.brierFirst)),
                      brierTopThree: average(v.map(\.brierTopThree)), brierTopTen: average(v.map(\.brierTopTen)))
    }
}

// MARK: - Taratura sul passato

enum ForecastFit {
    /// Plackett-Luce a massima verosimiglianza (Newton). `races`: per ogni gara le variabili dei piloti in ordine d'arrivo.
    /// Una piccola penalità tiene fermi i pesi quando le gare sono poche.
    static func order(_ races: [[[Double]]]) -> [Double] {
        guard let k = races.first?.first?.count, k > 0 else { return [] }
        var w = [Double](repeating: 0, count: k)
        func score(_ x: [Double]) -> Double {
            var sum = 0.0
            for i in 0..<k { sum += x[i] * w[i] }
            return sum
        }
        for _ in 0..<50 {
            var g = w.map { -$0 }                                       // penalità: varianza 1 sui pesi
            var h = [[Double]](repeating: [Double](repeating: 0, count: k), count: k)
            for i in 0..<k { h[i][i] = 1 }
            for race in races where race.count > 1 {
                var z = 0.0, m = [Double](repeating: 0, count: k)
                var s = [[Double]](repeating: m, count: k)
                let top = race.map(score).max() ?? 0
                for (place, x) in race.enumerated().reversed() {
                    let e = exp(score(x) - top)
                    z += e
                    for i in 0..<k {
                        m[i] += e * x[i]
                        for j in 0..<k { s[i][j] += e * x[i] * x[j] }
                    }
                    guard place < race.count - 1 else { continue }
                    for i in 0..<k {
                        g[i] += x[i] - m[i] / z
                        for j in 0..<k { h[i][j] += s[i][j] / z - m[i] * m[j] / (z * z) }
                    }
                }
            }
            guard let step = solve(h, g) else { break }
            // Passo limitato: lontano dal massimo Newton può saltare troppo.
            let size = step.map(abs).max() ?? 0, scale = size > 1 ? 1 / size : 1
            for i in 0..<k { w[i] += step[i] * scale }
            if size < 1e-9 { break }
        }
        return w
    }

    /// Eliminazione di Gauss con scelta del perno.
    static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        var a = a, b = b
        let n = b.count
        for c in 0..<n {
            guard let p = (c..<n).max(by: { abs(a[$0][c]) < abs(a[$1][c]) }), abs(a[p][c]) > 1e-12 else { return nil }
            a.swapAt(c, p); b.swapAt(c, p)
            for r in (c + 1)..<max(n, c + 1) {
                let f = a[r][c] / a[c][c]
                for j in c..<n { a[r][j] -= f * a[c][j] }
                b[r] -= f * b[c]
            }
        }
        for c in stride(from: n - 1, through: 0, by: -1) {
            for j in (c + 1)..<max(n, c + 1) { b[c] -= a[c][j] * b[j] }
            b[c] /= a[c][c]
        }
        return b
    }

    static func race(_ past: [(entries: [RaceEntry], finishers: [Int])], retirement: Double) -> RaceModel {
        func rows(_ f: ([RaceEntry]) -> [[Double]]) -> [[[Double]]] {
            past.map { p in
                let x = f(p.entries)
                let at = Dictionary(p.entries.enumerated().map { ($1.driver, $0) }, uniquingKeysWith: { a, _ in a })
                return p.finishers.compactMap { at[$0].map { x[$0] } }
            }
        }
        let w = order(rows(Forecast.raceFeatures))
        let b = order(rows { e in e.map { [-log(Double($0.grid ?? e.count + 1))] } })
        return RaceModel(grid: w.first ?? 0, longRun: w.count > 1 ? w[1] : 0, recent: w.count > 2 ? w[2] : 0,
                         retirement: retirement, baselineStrength: b.first ?? 0)
    }

    /// Peso delle libere che dà il minor errore medio di posizione; gli errori in % diventano il rumore delle simulazioni.
    /// `gaps`: scarto vero dalla pole in %, per pilota.
    static func qualifying(_ past: [(entries: [QualifyingEntry], actual: [Int], gaps: [Int: Double])]) -> QualifyingModel {
        func error(_ w: Double) -> Double {
            let v = past.compactMap { p -> Double? in
                let s = Forecast.qualifyingScores(p.entries, weight: w)
                let order = s.indices.sorted { (s[$0], $0) < (s[$1], $1) }
                return ForecastCheck.score(order.enumerated().map { i, k in
                    ForecastLine(driver: p.entries[k].driver, position: i + 1, meanPosition: 0, first: 0, topThree: 0, topTen: 0, missing: [])
                }, p.actual)?.position
            }
            return v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count)
        }
        let w = (0...10).map { Double($0) / 10 }.min { error($0) < error($1) } ?? 0.5
        let errors = past.flatMap { p in
            zip(p.entries, Forecast.qualifyingScores(p.entries, weight: w)).compactMap { e, s in p.gaps[e.driver].map { $0 - s } }
        }
        let b = order(past.map { p in
            let at = p.entries.sorted { ($0.lastBest ?? .infinity, $0.driver) < ($1.lastBest ?? .infinity, $1.driver) }.map(\.driver)
            return p.actual.compactMap { d in at.firstIndex(of: d).map { [-log(Double($0 + 1))] } }
        })
        return QualifyingModel(weight: w, errors: quantiles(errors), baselineStrength: b.first ?? 0)
    }

    /// 50 valori che riassumono gli errori: bastano alla simulazione e stanno nel codice.
    static func quantiles(_ v: [Double]) -> [Double] {
        v.isEmpty ? [] : (0..<50).compactMap { RobustStats.quantile(v, (Double($0) + 0.5) / 50) }
    }
}
