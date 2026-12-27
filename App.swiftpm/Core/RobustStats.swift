import Foundation

// MARK: - Statistica robusta e casualità ripetibile

/// SplitMix64: stesso seme, stessi numeri su ogni dispositivo.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// In [0, 1).
    mutating func unit() -> Double { Double(next() >> 11) * 0x1p-53 }
    mutating func index(_ count: Int) -> Int { min(Int(unit() * Double(count)), count - 1) }
}

enum RobustStats {
    static func median(_ v: [Double]) -> Double? { quantile(v, 0.5) }

    /// Quantile con interpolazione lineare. `nil` se non ci sono valori.
    static func quantile(_ v: [Double], _ q: Double) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        let p = min(max(q, 0), 1) * Double(s.count - 1)
        let i = Int(p)
        guard i + 1 < s.count else { return s[s.count - 1] }
        return s[i] + (s[i + 1] - s[i]) * (p - Double(i))
    }

    /// Scarto assoluto mediano, riportato alla scala di una deviazione standard.
    static func spread(_ v: [Double]) -> Double? {
        guard let m = median(v), let d = median(v.map { abs($0 - m) }) else { return nil }
        return d * 1.4826
    }

    /// Theil-Sen: mediana delle pendenze di tutte le coppie. Regge quasi un terzo di giri sbagliati.
    static func line(_ xs: [Double], _ ys: [Double]) -> (slope: Double, intercept: Double)? {
        guard xs.count == ys.count, xs.count > 1 else { return nil }
        var slopes: [Double] = []
        slopes.reserveCapacity(xs.count * (xs.count - 1) / 2)
        for i in 0..<(xs.count - 1) {
            for j in (i + 1)..<xs.count where xs[j] != xs[i] { slopes.append((ys[j] - ys[i]) / (xs[j] - xs[i])) }
        }
        guard let s = median(slopes), let b = median(zip(xs, ys).map { $1 - s * $0 }) else { return nil }
        return (s, b)
    }

    /// Intervallo della mediana per ricampionamento.
    static func medianInterval(_ v: [Double]) -> (low: Double, high: Double)? {
        guard v.count > 1 else { return nil }
        var rng = SeededRandom(seed: AnalysisTuning.seed)
        let found = (0..<AnalysisTuning.resamples).compactMap { _ in
            median(v.map { _ in v[rng.index(v.count)] })
        }
        return edges(found)
    }

    /// I bordi che tengono dentro `confidence` dei valori.
    static func edges(_ v: [Double]) -> (low: Double, high: Double)? {
        let tail = (1 - AnalysisTuning.confidence) / 2
        guard let a = quantile(v, tail), let b = quantile(v, 1 - tail) else { return nil }
        return (a, b)
    }

    /// Correlazione tra due ordini (Spearman), con i pari merito a metà. `nil` se uno dei due non varia.
    static func spearman(_ a: [Double], _ b: [Double]) -> Double? {
        guard a.count == b.count, a.count > 2 else { return nil }
        let x = ranks(a), y = ranks(b), m = Double(a.count + 1) / 2
        let xy = zip(x, y).reduce(0) { $0 + ($1.0 - m) * ($1.1 - m) }
        let xx = x.reduce(0) { $0 + ($1 - m) * ($1 - m) }, yy = y.reduce(0) { $0 + ($1 - m) * ($1 - m) }
        return xx > 0 && yy > 0 ? xy / (xx * yy).squareRoot() : nil
    }

    static func ranks(_ v: [Double]) -> [Double] {
        let order = v.indices.sorted { v[$0] < v[$1] }
        var out = [Double](repeating: 0, count: v.count)
        var i = 0
        while i < order.count {
            var j = i
            while j + 1 < order.count, v[order[j + 1]] == v[order[i]] { j += 1 }
            for k in i...j { out[order[k]] = Double(i + j) / 2 + 1 }
            i = j + 1
        }
        return out
    }
}
