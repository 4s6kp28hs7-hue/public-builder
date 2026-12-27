import Foundation

// MARK: - Giri cancellati dalla direzione gara
// OpenF1 lascia il tempo anche nei giri cancellati: senza questo controllo un giro non valido può
// risultare il più veloce. Formati visti nel 2026:
//   CAR 18 (STR) TIME 1:29.441 DELETED - TRACK LIMITS AT TURN 6 LAP 3 18:02:48
//   CAR 27 (HUL) LAP DELETED - TRACK LIMITS AT TURN 1 LAP 4 18:08:25
//   CAR 27 (HUL) LAP 4 WILL BE REINSTATED
// Il numero del giro NON è quello di OpenF1: in prove e qualifica è uno in più, in gara è uguale
// (Abu Dhabi 2026, 124 messaggi). Il giro si riconosce dal tempo; senza tempo si usa lo scarto
// visto negli altri messaggi della sessione.

struct LapRef: Hashable {
    let driver: Int
    let lap: Int
}

struct TimedLap {
    let ref: LapRef
    let time: Double            // s
}

enum DeletedLaps {
    private struct Message {
        let driver: Int
        let lap: Int?           // numerato dalla direzione gara
        let time: Double?
        let isBack: Bool
    }

    /// I messaggi vanno dati in ordine di tempo: un giro ridato dopo torna valido.
    static func find(_ messages: [String], laps: [TimedLap]) -> Set<LapRef> {
        let list = messages.compactMap(read)
        let byDriver = Dictionary(grouping: laps) { $0.ref.driver }

        func match(_ m: Message) -> LapRef? {
            guard let t = m.time else { return nil }
            let same = (byDriver[m.driver] ?? []).filter { abs($0.time - t) < 0.0015 }
            guard let n = m.lap else { return same.count == 1 ? same[0].ref : nil }
            return same.min { abs($0.ref.lap - n) < abs($1.ref.lap - n) }?.ref
        }

        var shifts: [Int: Int] = [:]
        for m in list { if let n = m.lap, let r = match(m) { shifts[r.lap - n, default: 0] += 1 } }
        let shift = shifts.max { $0.value < $1.value }?.key ?? 0

        var out: Set<LapRef> = []
        for m in list {
            guard let ref = match(m) ?? m.lap.map({ LapRef(driver: m.driver, lap: $0 + shift) }) else { continue }
            if m.isBack { out.remove(ref) } else { out.insert(ref) }
        }
        return out
    }

    private static func read(_ text: String) -> Message? {
        let w = text.uppercased().split(separator: " ").map(String.init)
        guard w.count > 3, w[0] == "CAR", let driver = Int(w[1]) else { return nil }
        let isBack = w.contains { $0.hasPrefix("REINSTATED") }
        guard isBack || w.contains("DELETED") else { return nil }
        var lap: Int?
        var time: Double?
        for i in 0..<(w.count - 1) {
            if w[i] == "LAP", let n = Int(w[i + 1]) { lap = n }         // l'ultimo: il primo può essere "LAP DELETED"
            if w[i] == "TIME", time == nil {
                let p = w[i + 1].split(separator: ":")
                if p.count == 2, let m = Double(p[0]), let s = Double(p[1]) { time = m * 60 + s }
            }
        }
        return Message(driver: driver, lap: lap, time: time, isBack: isBack)
    }
}
