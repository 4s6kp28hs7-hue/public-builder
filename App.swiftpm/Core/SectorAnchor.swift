import Foundation

// MARK: - Distanza agganciata ai settori ufficiali
// La distanza viene dall'integrale della velocità (~3,7 campioni al secondo), quindi deriva di decine
// di metri: il delta tra due giri mostrava distacchi mai esistiti. I tempi di settore invece sono
// ufficiali, al millesimo: all'istante S1 (e S1+S2) ogni auto è sulla stessa linea della pista.
// Riscalando la distanza tratto per tratto, il delta sulle linee dei settori è esattamente quello ufficiale.
// Dentro un settore resta una stima.

struct SectorLap {
    let time: [Double]          // secondi dall'inizio del giro, non decrescente
    let distance: [Double]      // metri integrati, non decrescente
    let duration: Double
    let sector1: Double?
    let sector2: Double?

    /// Gli istanti di fine settore 1 e 2, solo se i dati sono credibili.
    var sectorTimes: [Double]? {
        guard let a = sector1, let b = sector2, a > 0, b > 0, a + b < duration else { return nil }
        return [a, a + b]
    }
}

enum SectorAnchor {
    struct Result {
        let length: Double              // lunghezza comune del giro, in metri
        let boundaries: [Double]        // distanza comune delle linee dei settori (vuoto: non agganciato)
        let distances: [[Double]]       // per ogni giro, la distanza corretta dei suoi campioni
    }

    /// nil se un giro non ha abbastanza dati.
    static func align(_ laps: [SectorLap]) -> Result? {
        guard !laps.isEmpty else { return nil }
        for l in laps {
            guard l.time.count > 1, l.time.count == l.distance.count, (l.distance.last ?? 0) > 0 else { return nil }
        }
        let n = Double(laps.count)
        let totals = laps.map { $0.distance[$0.distance.count - 1] }
        let length = totals.reduce(0, +) / n

        // Se a un giro mancano i settori, nessuno viene agganciato: le linee devono valere per tutti
        let marks = laps.compactMap { $0.sectorTimes }
        guard marks.count == laps.count else {
            return Result(length: length, boundaries: [], distances: zip(laps, totals).map { lap, total in
                lap.distance.map { $0 * length / total }
            })
        }

        // La linea comune: media delle posizioni stimate, in frazione di giro
        let measured = zip(laps, marks).map { lap, m in
            m.map { Numerics.interpolate(lap.time, lap.distance, at: $0) }
        }
        let boundaries = (0..<2).map { k in
            zip(measured, totals).map { $0[k] / $1 }.reduce(0, +) / n * length
        }
        let to = [0] + boundaries + [length]
        let out = zip(zip(laps, measured), totals).map { pair, total -> [Double] in
            let from = [0] + pair.1 + [total]
            return pair.0.distance.map { Numerics.interpolate(from, to, at: $0) }
        }
        return Result(length: length, boundaries: boundaries, distances: out)
    }

    /// Il tempo a una distanza. La linea del settore cade tra due campioni: è un nodo in più,
    /// altrimenti lì l'interpolazione non darebbe il tempo ufficiale.
    static func times(_ lap: SectorLap, distance: [Double], boundaries: [Double], at grid: [Double]) -> [Double] {
        var knots = Array(zip(distance, lap.time))
        if let marks = lap.sectorTimes, marks.count == boundaries.count {
            knots.append(contentsOf: zip(boundaries, marks))
            knots.sort { ($0.1, $0.0) < ($1.1, $1.0) }
        }
        let xs = knots.map { $0.0 }
        let ys = knots.map { $0.1 }
        return grid.map { Numerics.interpolate(xs, ys, at: $0) }
    }
}
