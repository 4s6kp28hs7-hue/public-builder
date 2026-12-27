import Foundation

// MARK: - Quanto vale una risposta già scaricata
// I dati di una sessione finita non cambiano più. Quelli di una appena finita sì: arrivano a pezzi,
// e una risposta vuota vuol dire "non ancora", non "mai".

enum CachePolicy {
    static let settling = 3 * 3600.0        // s dopo la fine: prima i dati possono ancora cambiare
    static let short = 60.0                 // s
    static let catalog = 6 * 3600.0         // s: calendario dell'anno in corso

    /// La risposta scaricata a `fetchedAt` si può ancora usare senza rete?
    static func isFresh(fetchedAt: Date, now: Date, isEmpty: Bool, isCatalog: Bool,
                        year: Int?, sessionEnd: Date?) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        if age < 0 { return false }                 // orologio cambiato: meglio riscaricare
        if isEmpty { return age < short }
        if isCatalog {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0) ?? utc.timeZone
            if let year, year < utc.component(.year, from: fetchedAt) { return true }
            return age < catalog
        }
        if let end = sessionEnd, fetchedAt.timeIntervalSince(end) >= settling { return true }
        return age < short
    }
}
