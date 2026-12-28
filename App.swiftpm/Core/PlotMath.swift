import Foundation

// MARK: - Matematica dei grafici: tratto visibile e tacche degli assi

enum PlotMath {
    /// Ingrandisce (factor < 1) o rimpicciolisce tenendo fermo il punto sotto il puntatore.
    /// nil = tutto visibile.
    static func zoom(_ range: ClosedRange<Double>, factor: Double, anchor: Double,
                     length: Double, minWidth: Double = 150) -> ClosedRange<Double>? {
        let width = range.upperBound - range.lowerBound
        guard width > 0, length > 0, factor > 0 else { return nil }
        let newWidth = max(min(minWidth, length), width * factor)
        if newWidth >= length { return nil }
        let a = min(max(anchor, range.lowerBound), range.upperBound)
        return fit(a - (a - range.lowerBound) / width * newWidth, width: newWidth, length: length)
    }

    /// Sposta il tratto visibile senza cambiarne la larghezza e senza uscire dal giro.
    static func pan(_ range: ClosedRange<Double>, by meters: Double, length: Double) -> ClosedRange<Double> {
        fit(range.lowerBound + meters, width: range.upperBound - range.lowerBound, length: length)
    }

    private static func fit(_ lo: Double, width: Double, length: Double) -> ClosedRange<Double> {
        let start = min(max(lo, 0), max(length - width, 0))
        return start...(start + width)
    }

    /// Valori tondi (1, 2, 5 per una potenza di 10) dentro l'intervallo.
    static func ticks(_ lo: Double, _ hi: Double, count: Int) -> [Double] {
        guard hi > lo, count > 0, (hi - lo).isFinite else { return [] }
        let raw = (hi - lo) / Double(count)
        let magnitude = pow(10, floor(log10(raw)))
        let n = raw / magnitude
        let step = (n < 1.5 ? 1 : n < 3.5 ? 2 : n < 7.5 ? 5 : 10) * magnitude
        let first = Int((lo / step).rounded(.up))
        let last = Int((hi / step).rounded(.down))
        guard first <= last else { return [] }
        return (first...last).map { Double($0) * step }
    }

    /// Scritte in fondo alle linee: quelle che si coprirebbero scendono quanto basta, nell'ordine in cui stanno.
    /// Riceve i punti (x, y) e restituisce la nuova y di ognuno.
    static func unstack(_ points: [(x: Double, y: Double)], width: Double, height: Double) -> [Double] {
        var out = points.map { $0.y }
        var placed: [Int] = []
        for i in points.indices.sorted(by: { points[$0].y < points[$1].y }) {
            for j in placed.sorted(by: { out[$0] < out[$1] })
            where abs(points[j].x - points[i].x) < width && abs(out[j] - out[i]) < height { out[i] = out[j] + height }
            placed.append(i)
        }
        return out
    }
}
