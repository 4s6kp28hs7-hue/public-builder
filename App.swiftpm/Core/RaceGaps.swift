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
    /// Con la gara sospesa, chi non aveva ancora finito il giro lo chiude alla ripartenza, mezz'ora dopo: non è un
    /// distacco. In quei giri chi sta oltre un salto di 5 minuti resta senza dato.
    static func compute(_ laps: [RaceLap], phases: [NeutralPhase] = []) -> [Int: [GapPoint]] {
        let stopped = phases.filter { $0.kind == .red }.map { ($0.first - 3)...($0.last + 1) }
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
            let suspended = stopped.contains { $0.contains(lap) }
            for (i, e) in order.enumerated() {
                if suspended, i > 0, e.value - order[i - 1].value > 300 { break }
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

// MARK: - L'ordine d'arrivo

enum RaceFinish {
    struct Place: Equatable {
        let place: Int
        let text: String                // distacco dal primo, oppure i giri fatti da chi ne ha meno
    }

    /// Dai passaggi sul traguardo: chi ha fatto più giri, poi chi è arrivato prima. È l'ordine in pista, senza penalità date dopo.
    static func places(_ gaps: [Int: [GapPoint]]) -> [Int: Place] {
        let last: [(driver: Int, end: GapPoint)] = gaps.compactMap { d, g in g.max { $0.lap < $1.lap }.map { (d, $0) } }
        guard let laps = last.map({ $0.end.lap }).max() else { return [:] }
        let order = last.sorted { ($1.end.lap, $0.end.position, $0.driver) < ($0.end.lap, $1.end.position, $1.driver) }
        var out: [Int: Place] = [:]
        for (i, r) in order.enumerated() {
            let gap: String = String(format: "+%.3f", locale: Locale(identifier: "en_US_POSIX"), r.end.gap)
            out[r.driver] = Place(place: i + 1, text: i == 0 || r.end.lap < laps ? "\(r.end.lap) laps" : gap)
        }
        return out
    }
}
