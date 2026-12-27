import Foundation

// MARK: - Letture della centralina
// Il feed usa valori fuori scala per dire "nessuna lettura" (gas e freno: 104). Presi per buoni,
// 104 diventava "gas a fondo". Qui un valore impossibile è nil, mai un numero.

enum CarReading {
    static func throttle(_ v: Double?) -> Double? { valid(v, 0...100) }
    static func brake(_ v: Double?) -> Double? { valid(v, 0...100) }
    static func speed(_ v: Double?) -> Double? { valid(v, 0...400) }

    private static func valid(_ v: Double?, _ range: ClosedRange<Double>) -> Double? {
        guard let v, range.contains(v) else { return nil }
        return v
    }
}
