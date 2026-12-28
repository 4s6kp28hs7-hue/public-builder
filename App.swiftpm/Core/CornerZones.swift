import Foundation

// MARK: - Curve in metri, non in caselle
// Le tracce a confronto stanno su una griglia di 15 m che cambia con i giri scelti. Agganciando curve e minimi
// alla griglia, lo stesso giro dava 95 o 73 km/h in T7 secondo quanti piloti c'erano: qui si usano posizioni
// continue e i campioni originali.

enum CornerZones {
    /// Il punto del percorso più vicino a (x, y): la sua distanza lungo il giro e quanto è lontano.
    static func locate(x: Double, y: Double, xs: [Double], ys: [Double], distance: [Double]) -> (at: Double, gap: Double)? {
        guard xs.count > 1, xs.count == ys.count, xs.count == distance.count else { return nil }
        var best = (at: distance[0], gap: Double.infinity)
        for k in 0..<(xs.count - 1) {
            let dx = xs[k + 1] - xs[k], dy = ys[k + 1] - ys[k]
            let len = dx * dx + dy * dy
            let f = len > 0 ? min(max(((x - xs[k]) * dx + (y - ys[k]) * dy) / len, 0), 1) : 0
            let gap = hypot(xs[k] + dx * f - x, ys[k] + dy * f - y)
            if gap < best.gap { best = (distance[k] + (distance[k + 1] - distance[k]) * f, gap) }
        }
        return best
    }

    /// La zona di ogni curva: fino a metà strada dalla vicina, al massimo `reach` e almeno `least` metri per lato.
    static func ranges(_ at: [Double], length: Double, reach: Double = 150, least: Double = 30) -> [ClosedRange<Double>] {
        at.indices.map { i in
            var half = reach
            if i > 0 { half = min(half, max(least, (at[i] - at[i - 1]) / 2)) }
            if i + 1 < at.count { half = min(half, max(least, (at[i + 1] - at[i]) / 2)) }
            let lo = min(max(at[i] - half, 0), length)
            return lo...max(lo, min(at[i] + half, length))
        }
    }

    /// Il valore più basso e il più alto nel tratto: i campioni che ci cadono dentro e i due estremi.
    static func extremes(_ distance: [Double], _ v: [Double], in r: ClosedRange<Double>) -> (low: Double, high: Double) {
        let a = Numerics.interpolate(distance, v, at: r.lowerBound), b = Numerics.interpolate(distance, v, at: r.upperBound)
        var out = (low: min(a, b), high: max(a, b))
        for (d, x) in zip(distance, v) where r.contains(d) { out = (min(out.low, x), max(out.high, x)) }
        return out
    }

    static func lowest(_ distance: [Double], _ v: [Double], in r: ClosedRange<Double>) -> Double { extremes(distance, v, in: r).low }
}
