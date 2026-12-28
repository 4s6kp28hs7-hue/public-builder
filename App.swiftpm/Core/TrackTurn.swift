import Foundation

// MARK: - Il verso della pista
// Un solo angolo per circuito, uguale in tutti i pannelli: la forma si impara solo se non gira con la finestra.
// Si calcola per un riquadro fisso di 4:3; la misura del pannello cambia soltanto la scala.

enum TrackTurn {
    static let aspect = 4.0 / 3
    static let steps = 12                   // di 15 gradi
    static let gain = 1.25                  // si gira solo se la pista diventa almeno un quarto più grande

    /// Radianti. I punti possono avere qualsiasi unità.
    static func angle(_ x: [Double], _ y: [Double]) -> Double {
        guard x.count > 2, x.count == y.count else { return 0 }
        func scale(_ turn: Double) -> Double {
            let (sn, cs) = (sin(turn), cos(turn))
            var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
            for (a, b) in zip(x, y) {
                let u = a * cs - b * sn, v = a * sn + b * cs
                x0 = min(x0, u); x1 = max(x1, u)
                y0 = min(y0, v); y1 = max(y1, v)
            }
            return min(aspect / max(x1 - x0, 1e-9), 1 / max(y1 - y0, 1e-9))
        }
        let flat = scale(0)
        var best = (turn: 0.0, scale: flat * gain)
        for step in 1..<steps {
            let a = Double(step) * .pi / Double(steps)
            let s = scale(a)
            if s > best.scale { best = (a, s) }
        }
        return best.turn
    }
}
