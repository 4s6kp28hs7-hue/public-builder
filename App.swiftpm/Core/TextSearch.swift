import Foundation

// MARK: - Ricerca di ⌘K
// Ogni parola scritta deve essere l'inizio di una parola della voce: "monza 25 q" trova
// "Monza 2025 Qualifica". Senza accenti e maiuscole.

enum TextSearch {
    static func words(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// nil = non corrisponde. Più alto = migliore: parole intere e parole all'inizio della voce valgono di più.
    static func score(_ query: [String], in text: [String]) -> Int? {
        var total = 0
        for q in query {
            var best: Int?
            for (i, w) in text.enumerated() {
                let isYear = w.count == 4 && Int(w) != nil && q.count == 2 && w.hasSuffix(q)
                guard w.hasPrefix(q) || isYear else { continue }
                let s = (w == q ? 100 : 50) - min(i, 20)
                best = max(best ?? s, s)
            }
            guard let b = best else { return nil }
            total += b
        }
        return total
    }
}
