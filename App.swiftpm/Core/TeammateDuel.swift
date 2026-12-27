import Foundation

// MARK: - Pilota contro compagno

struct QualifyingDuel: Equatable {
    let phase: Int                          // 1, 2, 3: l'ultima con un tempo di entrambi
    let delta: Double                       // s, positivo = il secondo è più lento
    let percent: Double                     // % del tempo del primo
}

enum TeammateDuel {
    /// `a` e `b`: tempi di Q1, Q2, Q3. Fasi diverse non si confrontano: pista e impegno cambiano.
    static func qualifying(_ a: [Double?], _ b: [Double?]) -> QualifyingDuel? {
        for i in stride(from: min(a.count, b.count) - 1, through: 0, by: -1) {
            if let x = a[i], let y = b[i], x > 0 { return QualifyingDuel(phase: i + 1, delta: y - x, percent: (y / x - 1) * 100) }
        }
        return nil
    }

    /// A pari mescola ed età, giri puliti. Ogni giro si usa una volta sola, con quello dell'altro più vicino in gara.
    static func race(_ laps: [JudgedLap], _ a: Int, _ b: Int, fuel: FuelRange, traffic: Set<LapRef> = []) -> AgeComparison {
        struct Key: Hashable { let compound: String; let age: Int }
        func table(_ d: Int) -> [Key: [JudgedLap]] {
            var out: [Key: [JudgedLap]] = [:]
            for l in laps where l.input.driver == d && l.isClean && !traffic.contains(l.ref) {
                if let c = l.compound, let n = l.age { out[Key(compound: c, age: n), default: []].append(l) }
            }
            return out
        }
        let x = table(a)
        var y = table(b)
        var pairs: [(age: Int, a: JudgedLap, b: JudgedLap)] = []
        for k in x.keys.sorted(by: { ($0.compound, $0.age) < ($1.compound, $1.age) }) {
            for l in x[k] ?? [] {
                guard let rest = y[k], let i = rest.indices.min(by: {
                    abs(rest[$0].input.lap - l.input.lap) < abs(rest[$1].input.lap - l.input.lap)
                }) else { continue }
                pairs.append((k.age, l, rest[i]))
                y[k]?.remove(at: i)
            }
        }
        return StintComparison.result(pairs, fuel: fuel, same: true)
    }

    /// Sulla stagione: mediana degli scarti e numero di gare. `nil` senza gare.
    static func season(_ percents: [Double?]) -> (median: Double, races: Int, aheadCount: Int)? {
        let v = percents.compactMap { $0 }
        return RobustStats.median(v).map { ($0, v.count, v.filter { $0 > 0 }.count) }
    }
}
