import Foundation

// MARK: - Ricerca di ⌘K
// Ogni parola scritta deve essere l'inizio di una parola della voce: "monza 25 q" trova
// "Monza 2025 Qualifying". Senza accenti e maiuscole. Valgono anche le parole di quando l'app era in italiano.

enum TextSearch {
    static func words(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// Parola dell'interfaccia → come la si cercava prima. Contano da tre lettere in su.
    private static let italian: [String: [String]] = [
        "qualifying": ["qualifica", "qualifiche"], "race": ["gara"], "practice": ["prove", "libere"], "session": ["sessione"],
        "sessions": ["sessioni"], "sheet": ["foglio"], "sheets": ["fogli"], "panel": ["pannello"], "panels": ["pannelli"],
        "lap": ["giro"], "laps": ["giri"], "driving": ["guida"], "energy": ["energia"], "setup": ["assetto"],
        "driver": ["pilota"], "drivers": ["piloti"], "engineer": ["ingegnere"], "reference": ["riferimento"], "best": ["migliore"],
        "traces": ["tracce"], "channels": ["canali"], "track": ["pista"], "map": ["mappa"], "dominance": ["dominio"],
        "cursor": ["cursore"], "values": ["valori"], "corner": ["curva"], "corners": ["curve"], "comparison": ["confronto"],
        "summary": ["sintesi"], "table": ["tabella"], "times": ["tempi"], "time": ["tempo"], "gap": ["distacco"], "gaps": ["distacchi"],
        "delta": ["distacco"], "pace": ["passo"], "degradation": ["degrado"], "weather": ["meteo"], "control": ["direzione"],
        "timing": ["classifica"], "cars": ["auto"], "circle": ["cerchio"], "timeline": ["cronaca"], "distribution": ["distribuzione"],
        "plot": ["grafico"], "chart": ["grafico"], "speed": ["velocita"], "throttle": ["acceleratore", "gas"], "brake": ["freno"],
        "braking": ["frenata", "frenate"], "gear": ["marcia"], "engine": ["motore"], "rpm": ["giri"], "sector": ["settore"],
        "sectors": ["settori"], "stop": ["sosta"], "pit": ["box", "sosta"], "tyre": ["gomma"], "tyres": ["gomme"], "compound": ["mescola"],
        "fuel": ["carburante"], "traffic": ["traffico"], "slipstream": ["scia"], "wind": ["vento"], "rain": ["pioggia"],
        "highlight": ["evidenzia"], "sidebar": ["navigatore"], "split": ["dividi"], "maximise": ["ingrandisci"], "close": ["chiudi"],
        "open": ["apri"], "reload": ["ricarica"], "share": ["condividi"], "help": ["aiuto"], "new": ["nuovo"],
    ]

    /// nil = non corrisponde. Più alto = migliore: parole intere e parole all'inizio della voce valgono di più.
    static func score(_ query: [String], in text: [String]) -> Int? {
        var total = 0
        for q in query {
            var best: Int?
            for (i, w) in text.enumerated() {
                let isYear = w.count == 4 && Int(w) != nil && q.count == 2 && w.hasSuffix(q)
                let isOld = q.count > 2 && italian[w]?.contains { $0.hasPrefix(q) } == true
                guard w.hasPrefix(q) || isYear || isOld else { continue }
                let s = (w == q ? 100 : w.hasPrefix(q) || isYear ? 50 : 25) - min(i, 20)
                best = max(best ?? s, s)
            }
            guard let b = best else { return nil }
            total += b
        }
        return total
    }
}
