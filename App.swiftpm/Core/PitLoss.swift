import Foundation

// MARK: - Quanto costa fermarsi

struct PitCost: Equatable {
    enum Condition: String {
        case green = "Bandiera verde", virtual = "VSC", safetyCar = "Safety car", red = "Bandiera rossa"
        /// Il giro ha preso SC o VSC, ma la sosta è avvenuta prima o dopo: non è un vantaggio.
        case near = "Vicina a SC o VSC"

        /// Ciò che si mostra.
        var title: String {
            switch self {
            case .green: return "Green flag"
            case .virtual: return "VSC"
            case .safetyCar: return "Safety car"
            case .red: return "Red flag"
            case .near: return "Close to SC or VSC"
            }
        }
    }

    let driver: Int
    let lap: Int
    let condition: Condition
    let loss: Double?                       // s; nil = mancano i giri di confronto o gara sospesa
    let stationary: Double?                 // s, fermo
    let lane: Double?                       // s, in corsia, fermo compreso
    let hasPenalty: Bool

    /// Il resto della perdita: frenata, ripartenza e gomme fredde, meno la pista che non si è percorsa.
    var rest: Double? { loss.flatMap { l in lane.map { l - $0 } } }
}

struct TeamPitStops: Equatable {
    let team: String
    let median: Double?                     // s, fermo; senza le soste con penalità
    let best: Double?
    let worst: Double?
    let stops: Int                          // soste con il tempo
    let excluded: Int                       // con penalità
    let unknown: Int                        // senza il tempo da fermo
}

enum PitLoss {
    /// In verde: rientro e uscita contro la mediana dei 3 giri puliti prima e dopo. Con SC o VSC il giro è lento per
    /// tutti: si toglie quanto hanno perso, partendo quasi insieme, le auto rimaste in pista.
    /// Con la VSC il confronto dura finché è finita per tutti: chi si ferma resta in pista più a lungo e ne prende di
    /// più. Con la SC solo due giri, perché poi il gruppo si ricompatta: valore indicativo.
    /// `laps` da `CleanLaps.judge` con i messaggi: senza messaggi ogni sosta risulta "verde". `windows` da
    /// `CleanLaps.neutral`: senza, la condizione si decide dal giro e una sosta appena fuori dalla VSC risulta "VSC".
    static func compute(_ laps: [JudgedLap], pits: [PitInput], windows: [TrackWindow] = []) -> [PitCost] {
        let byDriver = Dictionary(grouping: laps) { $0.input.driver }.mapValues { l in
            Dictionary(l.map { ($0.input.lap, $0) }, uniquingKeysWith: { a, _ in a })
        }
        return pits.sorted { ($0.driver, $0.lap) < ($1.driver, $1.lap) }.map { p in
            let mine = byDriver[p.driver] ?? [:]
            let reasons = Set((mine[p.lap]?.reasons ?? []) + (mine[p.lap + 1]?.reasons ?? []))
            let condition: PitCost.Condition = reasons.contains(.red) ? .red : reasons.contains(.safetyCar) ? .safetyCar
                : reasons.contains(.virtual) ? .virtual : .green
            var shown = condition
            if condition == .virtual || condition == .safetyCar, !windows.isEmpty, let t = p.time {
                let lane = t - (p.lane ?? 0)...t        // l'istante della fonte è l'uscita dalla corsia
                let kinds = Set(windows.filter { $0.overlaps(lane.lowerBound, lane.upperBound) }.map(\.kind))
                shown = kinds.contains(.safetyCar) ? .safetyCar : kinds.contains(.virtual) ? .virtual : .near
            }
            return PitCost(driver: p.driver, lap: p.lap, condition: shown, loss: loss(p, mine, byDriver, condition),
                           stationary: p.stationary, lane: p.lane, hasPenalty: p.hasPenalty)
        }
    }

    private static func loss(_ p: PitInput, _ mine: [Int: JudgedLap], _ all: [Int: [Int: JudgedLap]], _ condition: PitCost.Condition) -> Double? {
        guard condition != .red else { return nil }
        var first = p.lap, last = p.lap + 1
        if condition == .virtual {
            while mine[first - 1]?.reasons.contains(.virtual) == true { first -= 1 }
            while mine[last + 1]?.reasons.contains(.virtual) == true { last += 1 }
            first -= 1
            last += 1
        }
        let stops = (first...last).filter { mine[$0]?.reasons.contains(.inLap) == true }
        guard stops == [p.lap], let own = excess(mine, first, last, turn: p.lap) else { return nil }
        guard condition != .green else { return own }
        guard let start = mine[first]?.input.start, let half = mine[first]?.input.time.map({ $0 / 2 }) else { return nil }
        let field = all.keys.sorted().compactMap { d -> Double? in
            guard d != p.driver, let laps = all[d] else { return nil }
            func far(_ l: JudgedLap) -> Double { abs((l.input.start ?? .infinity) - start) }
            guard let a = laps.values.min(by: { (far($0), $0.input.lap) < (far($1), $1.input.lap) }), far(a) < half else { return nil }
            let range = a.input.lap...(a.input.lap + last - first)
            let bad: Set<LapExclusion> = [.inLap, .outLap, .red, .firstLap]
            guard range.allSatisfy({ laps[$0].map { bad.isDisjoint(with: $0.reasons) } ?? false }) else { return nil }
            return excess(laps, range.lowerBound, range.upperBound, turn: a.input.lap + p.lap - first)
        }
        return field.count < AnalysisTuning.pitRivals ? nil : RobustStats.median(field).map { own - $0 }
    }

    /// Tempo in più rispetto al ritmo normale: quello di prima fino al giro `turn`, quello di dopo in seguito.
    private static func excess(_ laps: [Int: JudgedLap], _ first: Int, _ last: Int, turn: Int) -> Double? {
        let reach = AnalysisTuning.pitReferenceReach
        guard let before = reference(laps, Array(((first - reach)..<first).reversed())),
              let after = reference(laps, Array((last + 1)...(last + reach))) else { return nil }
        var sum = 0.0
        for n in first...last {
            guard let t = laps[n]?.input.time else { return nil }
            sum += t - (n <= turn ? before : after)
        }
        return sum
    }

    private static func reference(_ laps: [Int: JudgedLap], _ order: [Int]) -> Double? {
        let clean = order.compactMap { laps[$0] }.filter(\.isClean)
        let t = clean.prefix(AnalysisTuning.pitReferenceLaps).compactMap(\.input.time)
        return t.count == AnalysisTuning.pitReferenceLaps ? RobustStats.median(t) : nil
    }

    /// Mediana delle perdite, una riga per condizione: non si mescolano.
    static func summary(_ costs: [PitCost]) -> [(condition: PitCost.Condition, median: Double, count: Int)] {
        [PitCost.Condition.green, .virtual, .safetyCar, .near].compactMap { c in
            let v = costs.filter { $0.condition == c && !$0.hasPenalty }.compactMap(\.loss)
            return RobustStats.median(v).map { (c, $0, v.count) }
        }
    }

    static func teams(_ pits: [PitInput], teams: [Int: String]) -> [TeamPitStops] {
        Dictionary(grouping: pits.filter { teams[$0.driver] != nil }) { teams[$0.driver] ?? "" }.map { team, list in
            let good = list.filter { !$0.hasPenalty }.compactMap(\.stationary)
            return TeamPitStops(team: team, median: RobustStats.median(good), best: good.min(), worst: good.max(), stops: good.count,
                                excluded: list.filter(\.hasPenalty).count, unknown: list.filter { !$0.hasPenalty && $0.stationary == nil }.count)
        }.sorted { ($0.median ?? .infinity, $0.team) < ($1.median ?? .infinity, $1.team) }
    }

    /// Segna le soste in cui è stata scontata una penalità, dai messaggi
    /// "FIA STEWARDS: PENALTY SERVED - 5 SECOND TIME PENALTY FOR CAR 10 (GAS) (17:04:14)".
    static func markPenalties(_ pits: [PitInput], notices: [TrackNotice]) -> [PitInput] {
        var out = pits
        for n in notices {
            let t = n.text.uppercased()
            guard t.contains("PENALTY SERVED"), let r = t.range(of: "FOR CAR "),
                  let d = Int(t[r.upperBound...].prefix { $0.isNumber }) else { continue }
            let near = out.indices.filter { i in
                out[i].driver == d && (out[i].time.map { n.time - $0 >= 0 && n.time - $0 < AnalysisTuning.penaltyWindow } ?? false)
            }
            if let i = near.max(by: { (out[$0].time ?? 0) < (out[$1].time ?? 0) }) { out[i].hasPenalty = true }
        }
        return out
    }
}
