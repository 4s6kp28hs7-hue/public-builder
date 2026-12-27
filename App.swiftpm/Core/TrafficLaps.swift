import Foundation

// MARK: - Giri in traffico
// Conta chi precede IN PISTA al traguardo, non in classifica: così entrano anche i doppiaggi.
// `intervals` guarda la classifica e serve per ciò che succede a metà giro.

struct GapSample: Equatable {
    let driver: Int
    let time: Double                        // s
    let interval: Double?                   // s da chi precede in classifica; nil per "+1 LAP" e per il primo
}

struct TrafficLap: Equatable {
    let ref: LapRef
    let gapAtStart: Double?                 // s da chi precede in pista
    let gapAtEnd: Double?
    let interval: Double?                   // s, mediana nel giro
    let isLapping: Bool                     // sotto soglia da un'auto con meno giri
    let isBeingLapped: Bool                 // un'auto con più giri gli è sotto soglia dietro: possibile bandiera blu
    let isInTraffic: Bool
}

enum TrafficLaps {
    private struct Crossing { let time: Double; let driver: Int; let done: Int; let isPit: Bool }

    /// In traffico se almeno uno dei distacchi è sotto `gap`. Senza nessun distacco il giro non compare:
    /// "non lo so" non è "aria libera".
    static func find(_ laps: [LapInput], pits: [PitInput] = [], samples: [GapSample] = [],
                     gap: Double = AnalysisTuning.trafficGap) -> [LapRef: TrafficLap] {
        var all: [Crossing] = []
        var spans: [LapRef: (Double, Double)] = [:]
        let pitLaps = Set(pits.map { LapRef(driver: $0.driver, lap: $0.lap) })
        for (d, unsorted) in Dictionary(grouping: laps, by: { $0.driver }) {
            let list = unsorted.sorted { $0.lap < $1.lap }
            for (i, l) in list.enumerated() {
                let next = i + 1 < list.count && list[i + 1].lap == l.lap + 1 ? list[i + 1] : nil
                guard let s = CleanLaps.span(l, next: next) else { continue }
                let ref = LapRef(driver: d, lap: l.lap)
                spans[ref] = s
                // Chi rientra taglia il traguardo in corsia: non è traffico.
                all.append(Crossing(time: s.1, driver: d, done: l.lap, isPit: next?.isPitOut == true || pitLaps.contains(ref)))
            }
        }
        let line = all.filter { !$0.isPit }.sorted { $0.time == $1.time ? $0.driver < $1.driver : $0.time < $1.time }
        let times = line.map(\.time)

        func at(_ t: Double) -> Int {                  // primo passaggio con tempo >= t
            var lo = 0, hi = times.count
            while lo < hi { let m = (lo + hi) / 2; if times[m] < t { lo = m + 1 } else { hi = m } }
            return lo
        }
        func ahead(_ t: Double, _ d: Int) -> Crossing? {
            var i = at(t) - 1
            while i >= 0, line[i].driver == d { i -= 1 }
            return i >= 0 ? line[i] : nil
        }
        func behind(_ t: Double, _ d: Int) -> Crossing? {
            var i = at(t)
            while i < line.count, line[i].driver == d { i += 1 }
            return i < line.count ? line[i] : nil
        }
        let byDriver = Dictionary(grouping: samples) { $0.driver }.mapValues { $0.sorted { $0.time < $1.time } }

        var out: [LapRef: TrafficLap] = [:]
        for (ref, s) in spans {
            let a = ref.lap > 1 ? ahead(s.0, ref.driver) : nil
            let b = ahead(s.1, ref.driver)
            // Un'auto passata più di un giro prima non è davanti: è già lontana o ferma.
            let length = s.1 - s.0
            let start = a.map { s.0 - $0.time }.flatMap { $0 < length ? $0 : nil }
            let end = b.map { s.1 - $0.time }.flatMap { $0 < length ? $0 : nil }
            let mid = RobustStats.median((byDriver[ref.driver] ?? []).filter { $0.time >= s.0 && $0.time <= s.1 }.compactMap(\.interval))
            guard start != nil || end != nil || mid != nil else { continue }

            // Chi precede ha finito meno giri di quelli che il pilota ha finito nello stesso momento.
            let lapping = (start.map { $0 < gap } ?? false) && (a?.done ?? .max) < ref.lap - 1
                || (end.map { $0 < gap } ?? false) && (b?.done ?? .max) < ref.lap
            let lapped = [(s.0, ref.lap - 1), (s.1, ref.lap)].contains { t, done in
                behind(t, ref.driver).map { $0.time - t < gap && $0.done > done } ?? false
            }
            let near = [start, end, mid].compactMap { $0 }.contains { $0 < gap }
            out[ref] = TrafficLap(ref: ref, gapAtStart: start, gapAtEnd: end, interval: mid,
                                  isLapping: lapping, isBeingLapped: lapped, isInTraffic: near || lapped)
        }
        return out
    }

    static func refs(_ found: [LapRef: TrafficLap]) -> Set<LapRef> { Set(found.values.filter(\.isInTraffic).map(\.ref)) }
}
