import Foundation

// MARK: - Funzioni numeriche del motore
// Solo Foundation: questa cartella si compila anche su Linux (tools/test-core.sh).

enum Numerics {
    /// Interpolazione lineare di ys(xs) in x. xs non decrescente; fuori dai bordi vale l'estremo.
    static func interpolate(_ xs: [Double], _ ys: [Double], at x: Double) -> Double {
        guard xs.count > 1, xs.count == ys.count else { return ys.first ?? 0 }
        let i = lowerIndex(xs, x)
        let span = xs[i + 1] - xs[i]
        guard span > 0 else { return ys[i] }
        let f = min(max((x - xs[i]) / span, 0), 1)
        return ys[i] + (ys[i + 1] - ys[i]) * f
    }

    /// L'ultimo i (al massimo count - 2) con xs[i] <= x.
    private static func lowerIndex(_ xs: [Double], _ x: Double) -> Int {
        var lo = 0
        var hi = xs.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if xs[mid] <= x { lo = mid } else { hi = mid }
        }
        return lo
    }
}
