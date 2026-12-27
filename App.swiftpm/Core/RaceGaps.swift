import Foundation

// MARK: - Distacchi in gara, giro per giro
// L'istante in cui un pilota finisce un giro è l'inizio del successivo: vale anche dove il tempo sul giro manca
// (il primo giro). Il distacco è rispetto a chi ha finito per primo quello stesso giro.

struct RaceLap {
    let driver: Int
    let lap: Int
    let start: Double?                  // s, su un orologio comune
    let duration: Double?               // s
}

struct GapPoint: Equatable {
    let lap: Int
    let gap: Double                     // s dietro il primo a quel giro
    let position: Int
}

enum RaceGaps {
    static func compute(_ laps: [RaceLap]) -> [Int: [GapPoint]] {
        var ends: [Int: [Int: Double]] = [:]            // giro → pilota → istante di fine
        for (driver, list) in Dictionary(grouping: laps, by: { $0.driver }) {
            let starts = Dictionary(list.compactMap { l in l.start.map { (l.lap, $0) } }, uniquingKeysWith: { a, _ in a })
            for l in list {
                if let next = starts[l.lap + 1] {
                    ends[l.lap, default: [:]][driver] = next
                } else if let s = l.start, let d = l.duration {
                    ends[l.lap, default: [:]][driver] = s + d
                }
            }
        }
        var out: [Int: [GapPoint]] = [:]
        for lap in ends.keys.sorted() {
            let order = (ends[lap] ?? [:]).sorted { $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value }
            guard let first = order.first?.value else { continue }
            for (i, e) in order.enumerated() {
                out[e.key, default: []].append(GapPoint(lap: lap, gap: e.value - first, position: i + 1))
            }
        }
        return out
    }

    /// Gli stessi distacchi visti da un pilota: positivo = dietro di lui. Solo i giri che ha finito.
    static func relative(_ gaps: [Int: [GapPoint]], to driver: Int) -> [Int: [GapPoint]] {
        let base = Dictionary((gaps[driver] ?? []).map { ($0.lap, $0.gap) }, uniquingKeysWith: { a, _ in a })
        return gaps.mapValues { list in
            list.compactMap { p in base[p.lap].map { GapPoint(lap: p.lap, gap: p.gap - $0, position: p.position) } }
        }
    }
}
