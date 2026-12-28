import Foundation

// MARK: - Undercut e overcut, misurati
// Due auto vicine, una si ferma prima dell'altra: quanto valeva il distacco prima della prima sosta e quanto vale dopo che
// hanno finito entrambe il giro di uscita. Solo istanti al traguardo, nessuna ipotesi su gomme o carburante.

struct PitDuel: Equatable {
    enum Outcome { case undercut, noUndercut, held, overcut, pits }

    let first: Int                          // chi si ferma prima
    let second: Int
    let firstLap: Int
    let secondLap: Int
    let before: Double                      // s, positivo = chi si ferma prima è dietro
    let after: Double                       // s, stesso segno
    let lane: Double?                       // s, corsia di chi si ferma dopo meno quella di chi si ferma prima
    let isDisturbed: Bool                   // SC, VSC, bandiera rossa, pioggia o penalità di mezzo: il guadagno non dice nulla delle gomme

    /// Quanto ha guadagnato chi si è fermato prima.
    var gain: Double { before - after }
    /// La parte guadagnata in pista: senza la differenza tra le due corsie box, cioè senza una sosta lenta.
    var onTrack: Double? { lane.map { gain - $0 } }
    /// `pits`: l'ordine lo ha deciso la durata delle due soste, non la pista. A parità di corsia sarebbe stato l'altro.
    var outcome: Outcome {
        if let t = onTrack, (before - t) * after < 0 { return .pits }
        return before > 0 ? (after < 0 ? .undercut : .noUndercut) : (after > 0 ? .overcut : .held)
    }
}

enum PitDuels {
    static func find(_ laps: [JudgedLap], pits: [PitInput]) -> [PitDuel] {
        var ends: [Int: [Int: Double]] = [:]            // pilota → giro → istante al traguardo
        var reasons: [LapRef: Set<LapExclusion>] = [:]
        for (d, unsorted) in Dictionary(grouping: laps, by: { $0.input.driver }) {
            let list = unsorted.sorted { $0.input.lap < $1.input.lap }
            for (i, l) in list.enumerated() {
                reasons[l.ref] = Set(l.reasons)
                let next = i + 1 < list.count && list[i + 1].input.lap == l.input.lap + 1 ? list[i + 1].input : nil
                if let s = CleanLaps.span(l.input, next: next) { ends[d, default: [:]][l.input.lap] = s.1 }
            }
        }
        let stops = Dictionary(grouping: pits) { $0.driver }.mapValues { $0.sorted { $0.lap < $1.lap } }
        func gap(_ a: Int, _ b: Int, _ lap: Int) -> Double? {
            guard let x = ends[a]?[lap], let y = ends[b]?[lap] else { return nil }
            return x - y
        }
        let bad: Set<LapExclusion> = [.red, .safetyCar, .virtual, .wet]
        // Tra slick e intermedie passano decine di secondi: è la pioggia, non l'undercut
        let wet: Set<LapRef> = Set(laps.filter { ["INTERMEDIATE", "WET"].contains($0.compound ?? "") }.map(\.ref))
        var out: [PitDuel] = []
        for p in pits where p.lap > 1 {
            for (rival, list) in stops where rival != p.driver {
                // La risposta: la prima sosta dell'altro dopo questa, e nessuno dei due si ferma ancora prima del confronto
                guard let q = list.first(where: { $0.lap >= p.lap }), q.lap > p.lap, q.lap - p.lap <= AnalysisTuning.duelLaps,
                      !list.contains(where: { $0.lap == q.lap + 1 || $0.lap == p.lap - 1 }),
                      !(stops[p.driver] ?? []).contains(where: { $0.lap == p.lap - 1 || ($0.lap > p.lap && $0.lap <= q.lap + 1) }),
                      let before = gap(p.driver, rival, p.lap - 1), before != 0, abs(before) <= AnalysisTuning.duelGap,
                      let after = gap(p.driver, rival, q.lap + 1) else { continue }
                let odd = p.hasPenalty || q.hasPenalty || ((p.lap - 1)...(q.lap + 1)).contains { n in
                    [p.driver, rival].map { LapRef(driver: $0, lap: n) }.contains { wet.contains($0) || !bad.isDisjoint(with: reasons[$0] ?? []) }
                }
                out.append(PitDuel(first: p.driver, second: rival, firstLap: p.lap, secondLap: q.lap, before: before, after: after,
                                   lane: p.lane.flatMap { a in q.lane.map { $0 - a } }, isDisturbed: odd))
            }
        }
        return out.sorted { ($0.firstLap, $0.first, $0.second) < ($1.firstLap, $1.first, $1.second) }
    }

    /// Il guadagno in pista tipico di chi si ferma prima, sulle sole coppie senza disturbi.
    /// Solo risposte entro pochi giri, e sempre con la metà centrale: da solo il numero sembrerebbe più sicuro di quanto è.
    static func typical(_ duels: [PitDuel]) -> (gain: Double, low: Double, high: Double, count: Int)? {
        let v = duels.filter { !$0.isDisturbed && $0.secondLap - $0.firstLap <= AnalysisTuning.duelAnswer }.compactMap(\.onTrack)
        guard v.count >= AnalysisTuning.duelCount, let m = RobustStats.median(v),
              let lo = RobustStats.quantile(v, 0.25), let hi = RobustStats.quantile(v, 0.75) else { return nil }
        return (m, lo, hi, v.count)
    }
}
