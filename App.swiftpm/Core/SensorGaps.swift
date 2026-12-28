import Foundation

// MARK: - Buchi dei sensori travestiti da numeri

enum SensorGaps {
    /// Una stazione meteo che perde il segnale scrive 0. Una temperatura a zero netto, lontana dalle letture vicine, è un buco: diventa nil.
    /// Uno zero vero (una pista fredda) ha vicini vicini a zero e resta.
    static func temperature(_ values: [Double?], near: Double = 5) -> [Double?] {
        values.indices.map { i in
            guard let v = values[i] else { return nil }
            guard v == 0 else { return v }
            let before = values[..<i].last { ($0 ?? 0) != 0 } ?? nil
            let after = values[(i + 1)...].first { ($0 ?? 0) != 0 } ?? nil
            let around = [before, after].compactMap { $0 }
            guard !around.isEmpty else { return v }
            return around.allSatisfy { abs($0) > near } ? nil : v
        }
    }
}
