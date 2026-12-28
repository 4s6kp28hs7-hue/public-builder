import Foundation

// MARK: - Ingressi delle analisi
// Strutture proprie: le viste convertono i loro modelli. Tutti gli istanti sono secondi su un orologio comune.

struct LapInput: Equatable {
    let driver: Int
    let lap: Int
    var start: Double?                      // s
    var time: Double?                       // s
    var sectors: [Double?] = []             // s, tre valori; vuoto = la fonte non li dà
    var isPitOut = false
}

struct StintInput: Equatable {
    let driver: Int
    let number: Int
    let first: Int                          // giri, compresi
    let last: Int
    var compound: String?                   // "SOFT", "MEDIUM", "HARD", "INTERMEDIATE", "WET"
    var ageAtStart: Int?                    // giri già fatti dalla gomma
    /// Pezzo nato da una sosta che la fonte non aveva nello stint: gomma ignota.
    var isInferred = false

    func age(at lap: Int) -> Int? { ageAtStart.map { $0 + lap - first } }
}

struct PitInput: Equatable {
    let driver: Int
    let lap: Int                            // giro di rientro
    var time: Double?                       // s, istante della sosta
    var lane: Double?                       // s, in corsia
    var stationary: Double?                 // s, fermo
    var hasPenalty = false                  // penalità scontata in questa sosta
}

/// Messaggio della direzione gara, in ordine di tempo.
struct TrackNotice: Equatable {
    let time: Double                        // s
    let text: String
}

enum AnalysisSession { case race, practice, qualifying }    // la sprint è `race`

// MARK: - Giri puliti

enum LapExclusion: String, CaseIterable, Codable {
    case missingTime = "Tempo mancante"
    case firstLap = "Primo giro"
    case inLap = "Rientro ai box"
    case outLap = "Uscita dai box"
    case safetyCar = "Safety car"
    case virtual = "VSC"
    case red = "Bandiera rossa"
    case afterNeutral = "Giro dopo la neutralizzazione"
    case yellow = "Bandiera gialla"
    case wet = "Pista bagnata"
    case missingSectors = "Settori mancanti"
    case sectorMismatch = "Settori e giro non tornano"
    case deleted = "Giro cancellato"
    case unknownClock = "Orario mancante"
    case slow = "Oltre il 107% dello stint"

    /// Ciò che si mostra. I `rawValue` restano: sono Codable.
    var title: String {
        switch self {
        case .missingTime: return "No lap time"
        case .firstLap: return "First lap"
        case .inLap: return "In lap"
        case .outLap: return "Out lap"
        case .safetyCar: return "Safety car"
        case .virtual: return "VSC"
        case .red: return "Red flag"
        case .afterNeutral: return "Lap after neutralisation"
        case .yellow: return "Yellow flag"
        case .wet: return "Wet track"
        case .missingSectors: return "Missing sectors"
        case .sectorMismatch: return "Sectors do not add up"
        case .deleted: return "Deleted lap"
        case .unknownClock: return "No timestamp"
        case .slow: return "Over 107% of the stint"
        }
    }
}

struct JudgedLap: Equatable {
    let input: LapInput
    let stint: StintInput?
    let reasons: [LapExclusion]             // tutti, non solo il primo
    let isKept: Bool                        // rimesso a mano dall'utente

    var ref: LapRef { LapRef(driver: input.driver, lap: input.lap) }
    var age: Int? { stint?.age(at: input.lap) }
    var compound: String? { stint?.compound }
    /// Un giro senza tempo non si può rimettere.
    var isClean: Bool { input.time != nil && (reasons.isEmpty || isKept) }
}

/// Un tratto di tempo neutralizzato o con bandiera gialla.
struct TrackWindow: Equatable {
    let kind: LapExclusion
    let start: Double                       // s
    let end: Double
    func overlaps(_ a: Double, _ b: Double) -> Bool { start < b && end > a }
}

enum CleanLaps {
    static func judge(_ laps: [LapInput], stints: [StintInput], pits: [PitInput] = [], notices: [TrackNotice] = [],
                      rain: [Double] = [], session: AnalysisSession, keep: Set<LapRef> = []) -> [JudgedLap] {
        let stints = session == .race ? repair(stints, pits: pits) : stints
        let byDriver = Dictionary(grouping: laps) { $0.driver }
        let lastEnd = laps.compactMap { l in l.start.map { $0 + (l.time ?? 0) } }.max() ?? 0
        let windows = neutral(notices, end: lastEnd, session: session)
        let yellows = yellow(notices, end: lastEnd)
        let deleted: Set<LapRef> = session == .race ? [] : DeletedLaps.find(notices.map(\.text), laps: laps.compactMap { l in
            l.time.map { TimedLap(ref: LapRef(driver: l.driver, lap: l.lap), time: $0) }
        })
        let pitLaps = Set(pits.map { LapRef(driver: $0.driver, lap: $0.lap) })

        var out: [JudgedLap] = []
        for (driver, unsorted) in byDriver.sorted(by: { $0.key < $1.key }) {
            let list = unsorted.sorted { $0.lap < $1.lap }
            let mine = stints.filter { $0.driver == driver }
            var reasons: [[LapExclusion]] = []
            for (i, l) in list.enumerated() {
                let next = i + 1 < list.count && list[i + 1].lap == l.lap + 1 ? list[i + 1] : nil
                let stint = mine.first { $0.first <= l.lap && l.lap <= $0.last }
                var r: [LapExclusion] = []
                if l.time == nil { r.append(.missingTime) }
                if session == .race, l.lap == 1 { r.append(.firstLap) }
                if next?.isPitOut == true || pitLaps.contains(LapRef(driver: driver, lap: l.lap)) { r.append(.inLap) }
                if l.isPitOut || pitLaps.contains(LapRef(driver: driver, lap: l.lap - 1)) { r.append(.outLap) }

                if let (a, b) = span(l, next: next) {
                    let hit = Set(windows.filter { $0.overlaps(a, b) }.map(\.kind))
                    for k in [LapExclusion.safetyCar, .virtual, .red] where hit.contains(k) { r.append(k) }
                    if hit.isEmpty, i > 0, let (p, q) = span(list[i - 1], next: l), windows.contains(where: { $0.overlaps(p, q) }) {
                        r.append(.afterNeutral)
                    }
                    if yellows.contains(where: { $0.overlaps(a, b) }) { r.append(.yellow) }
                    let m = AnalysisTuning.rainMargin
                    if isWet(stint?.compound) || rain.contains(where: { $0 > a - m && $0 < b + m }) { r.append(.wet) }
                } else {
                    if isWet(stint?.compound) { r.append(.wet) }
                    if !notices.isEmpty { r.append(.unknownClock) }     // non si può controllare che cosa succedeva
                }

                if !l.sectors.isEmpty {
                    let s = l.sectors.compactMap { $0 }
                    if s.count < 3 {
                        r.append(.missingSectors)
                    } else if let t = l.time, abs(s.reduce(0, +) - t) > AnalysisTuning.sectorSum + AnalysisTuning.roundingSlack {
                        r.append(.sectorMismatch)
                    }
                }
                if deleted.contains(LapRef(driver: driver, lap: l.lap)) { r.append(.deleted) }
                reasons.append(r)
            }
            // Il 107% si misura sui soli giri rimasti: con la safety car dentro, la mediana sarebbe quella lenta.
            func stint(_ l: LapInput) -> StintInput? { mine.first { $0.first <= l.lap && l.lap <= $0.last } }
            var groups: [Int: [Double]] = [:]
            for (l, r) in zip(list, reasons) where r.isEmpty {
                if let t = l.time { groups[stint(l)?.first ?? 0, default: []].append(t) }
            }
            for (i, l) in list.enumerated() {
                let s = stint(l)
                if let t = l.time, let m = RobustStats.median(groups[s?.first ?? 0] ?? []), t > m * AnalysisTuning.slowLap {
                    reasons[i].append(.slow)
                }
                let ref = LapRef(driver: driver, lap: l.lap)
                out.append(JudgedLap(input: l, stint: s, reasons: reasons[i], isKept: keep.contains(ref) && l.time != nil))
            }
        }
        return out
    }

    static func isWet(_ compound: String?) -> Bool { compound == "INTERMEDIATE" || compound == "WET" }

    /// Inizio e fine del giro. La fine è l'inizio del successivo, se c'è: vale anche senza il tempo sul giro.
    static func span(_ l: LapInput, next: LapInput?) -> (Double, Double)? {
        if let a = l.start, let b = next?.start ?? l.time.map({ a + $0 }), b > a { return (a, b) }
        if l.start == nil, let b = next?.start, let t = l.time { return (b - t, b) }
        return nil
    }

    /// `stints` a volte salta una sosta: dove `pit` ne ha una in mezzo a uno stint, il resto diventa uno stint con gomma ignota.
    static func repair(_ stints: [StintInput], pits: [PitInput]) -> [StintInput] {
        stints.flatMap { s -> [StintInput] in
            var out = [s]
            for lap in Set(pits.filter { $0.driver == s.driver }.map(\.lap)).sorted() {
                guard let t = out.last, t.first <= lap, lap < t.last else { continue }
                out[out.count - 1] = StintInput(driver: t.driver, number: t.number, first: t.first, last: lap,
                                                compound: t.compound, ageAtStart: t.ageAtStart, isInferred: t.isInferred)
                out.append(StintInput(driver: t.driver, number: t.number, first: lap + 1, last: t.last,
                                      compound: nil, ageAtStart: nil, isInferred: true))
            }
            return out
        }
    }

    /// Tratti con SC, VSC e bandiera rossa, in secondi. `NeutralPhases` lavora su un indice intero crescente: qui
    /// l'indice sono i decimi di secondo, così vale anche per i doppiati, che sono in un altro giro.
    static func neutral(_ notices: [TrackNotice], end: Double, session: AnalysisSession) -> [TrackWindow] {
        let base = min(notices.first?.time ?? 0, end)
        func index(_ t: Double) -> Int { Int(((t - base) * 10).rounded()) }
        let list = notices.map { n -> (lap: Int, text: String) in
            // Fuori dalla gara la sessione riparte con l'uscita dai box, senza un messaggio "RESUME".
            let isBack = session != .race && n.text.uppercased().hasPrefix("GREEN LIGHT")
            return (index(n.time), isBack ? "SESSION RESUMED" : n.text)
        }
        return NeutralPhases.find(list, lastLap: index(end)).map { p in
            let kind: LapExclusion
            switch p.kind {
            case .safetyCar: kind = .safetyCar
            case .virtual: kind = .virtual
            case .red: kind = .red
            }
            return TrackWindow(kind: kind, start: base + Double(p.first) / 10, end: base + Double(p.last) / 10)
        }
    }

    /// "YELLOW IN TRACK SECTOR 5", "DOUBLE YELLOW IN TRACK SECTOR 5", "CLEAR IN TRACK SECTOR 5", "TRACK CLEAR".
    static func yellow(_ notices: [TrackNotice], end: Double) -> [TrackWindow] {
        var open: [Int: Double] = [:]
        var out: [TrackWindow] = []
        func close(_ sector: Int, _ t: Double) {
            guard let a = open.removeValue(forKey: sector) else { return }
            out.append(TrackWindow(kind: .yellow, start: a, end: min(t, a + AnalysisTuning.yellowMax)))
        }
        for n in notices {
            let t = n.text.uppercased()
            if t.hasPrefix("TRACK CLEAR") || t.hasPrefix("GREEN LIGHT") {
                for s in open.keys.sorted() { close(s, n.time) }
            } else if let r = t.range(of: " IN TRACK SECTOR "), let s = Int(t[r.upperBound...].prefix { $0.isNumber }) {
                if t.hasPrefix("CLEAR") { close(s, n.time) } else if t.contains("YELLOW"), open[s] == nil { open[s] = n.time }
            }
        }
        for s in open.keys.sorted() { close(s, max(end, open[s] ?? end)) }
        return out.sorted { $0.start < $1.start }
    }
}
