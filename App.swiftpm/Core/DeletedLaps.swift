import Foundation

// MARK: - Giri cancellati dalla direzione gara
// OpenF1 lascia il tempo anche nei giri cancellati: senza questo controllo un giro non valido può
// risultare il più veloce. Formati visti nel 2026:
//   CAR 18 (STR) TIME 1:29.441 DELETED - TRACK LIMITS AT TURN 6 LAP 3 18:02:48
//   CAR 27 (HUL) LAP DELETED - TRACK LIMITS AT TURN 1 LAP 4 18:08:25
//   CAR 27 (HUL) LAP 4 WILL BE REINSTATED

struct LapRef: Hashable {
    let driver: Int
    let lap: Int
}

enum DeletedLaps {
    /// I messaggi vanno dati in ordine di tempo: un giro ridato dopo torna valido.
    static func parse(_ messages: [String]) -> Set<LapRef> {
        var out: Set<LapRef> = []
        for m in messages {
            let w = m.uppercased().split(separator: " ").map(String.init)
            guard w.count > 3, w[0] == "CAR", let driver = Int(w[1]) else { continue }
            let deleted = w.contains("DELETED")
            let back = w.contains { $0.hasPrefix("REINSTATED") }
            guard deleted || back else { continue }
            // L'ultimo "LAP" seguito da un numero: il primo può essere quello di "LAP DELETED"
            var lap: Int?
            for i in 0..<(w.count - 1) where w[i] == "LAP" {
                if let n = Int(w[i + 1]) { lap = n }
            }
            guard let lap else { continue }
            if back { out.remove(LapRef(driver: driver, lap: lap)) } else { out.insert(LapRef(driver: driver, lap: lap)) }
        }
        return out
    }
}
