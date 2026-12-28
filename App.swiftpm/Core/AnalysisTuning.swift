import Foundation

// MARK: - Soglie delle analisi su gomme, passo, soste e previsioni
// Tutte qui, con unità e motivo. "Scelta nostra" = non misurata, da rivedere su altre piste.

enum AnalysisTuning {
    // Giri puliti
    static let slowLap = 1.07               // × mediana dello stint. Regola del 107%, la stessa di FastF1
    static let sectorSum = 0.003            // s. Scarto massimo tra giro e somma dei settori (FastF1); i tempi sono al millesimo
    static let roundingSlack = 0.0005       // s. Perché 3 ms esatti non diventino 3,0000001
    static let yellowMax = 300.0            // s. Una gialla senza "CLEAR" si chiude da sola: un messaggio perso non cancella la gara
    static let rainMargin = 60.0            // s. Il meteo ha una lettura al minuto

    // Traffico
    static let trafficGap = 1.5             // s da chi precede in pista. Scelta nostra, non misurata; l'interfaccia prova 1,0 e 2,0
    static let towGap = 1.0                 // s: sotto, ad Abu Dhabi 2026 la fotocellula sale di circa 4 km/h; tra 1 e 1,5 s l'effetto è dubbio

    // Degrado e confronto tra stint
    static let degradationLaps = 6          // giri puliti. Sotto, la pendenza dipende da uno o due giri
    static let commonAges = 5               // età in comune per confrontare due stint o due piloti
    static let resamples = 400              // ricampionamenti: i bordi al 90% cambiano di pochi millesimi oltre questo numero
    static let confidence = 0.90            // probabilità dell'intervallo
    static let seed: UInt64 = 2026          // stesso stint, stesso intervallo a ogni apertura

    // Carburante: le fonti non concordano (METRICHE), quindi si calcola con entrambe
    static let fuelPerKg = 0.03             // s al giro per kg
    static let fuelKgLow = 70.0             // kg al via, ipotesi 2026
    static let fuelKgHigh = 100.0           // kg al via, ipotesi di TracingInsights

    // Passo
    static let sameTyreLaps = 6             // giri puliti nella stessa fascia d'età: meno, perché il confronto è più stretto
    static let paceLaps = 10                // giri puliti. Sotto, mediana e costanza valgono poco
    static let longRunLaps = 5              // giri consecutivi
    static let longRunBand = 0.03           // ± frazione della mediana: toglie i giri lanciati e quelli di raffreddamento

    // Soste
    static let pitReferenceLaps = 3         // giri puliti prima e dopo la sosta
    static let pitReferenceReach = 6        // giri entro cui cercarli: più lontano cambiano gomma e carburante
    static let pitRivals = 3                // auto rimaste in pista, minimo per una sosta con SC o VSC
    static let penaltyWindow = 600.0        // s tra la sosta e il messaggio "PENALTY SERVED". Visti 189, 330 e 400 (Abu Dhabi 2026)

    // Undercut: scelte nostre
    static let duelGap = 4.0                // s tra le due auto prima della sosta: oltre, chi segue non sta attaccando
    static let duelLaps = 6                 // giri tra le due soste: oltre, sono strategie diverse e non una risposta
    static let duelAnswer = 3               // giri: per il valore tipico, solo risposte vicine; oltre conta il passo, non la gomma fresca
    static let duelCount = 8                // coppie: con meno, la mediana cambia segno da una gara all'altra

    // Finestra di sosta, su 200 soste vere di 7 gare del 2026: errore mediano 1,1 s, 9 su 10 entro 3,4 s
    static let exitRoom = 3.5               // s previsti dall'auto davanti: oltre, pista libera in 97 casi su 109; sotto, in 53 su 91
    static let laneBefore = 8.0             // s dall'ingresso in corsia al traguardo, e da lì all'uscita: valori tipici, scelta nostra
    static let laneAfter = 22.0
    static let exitStops = 3                // soste in verde misurate: con meno il costo non si stima

    // Previsioni
    static let simulations = 10_000         // errore di circa mezzo punto su una probabilità del 50%
    static let recentRaces = 5              // gare o qualifiche recenti che fanno la forma
    static let fewEvidence = 0.25           // quota di piloti senza dati oltre la quale la previsione vale poco
}

/// Effetto del carburante ipotizzato, in secondi guadagnati a ogni giro. Non è una misura.
struct FuelRange: Equatable {
    let low: Double
    let high: Double
    var mid: Double { (low + high) / 2 }

    static let none = FuelRange(low: 0, high: 0)

    /// `laps` sono i giri della sessione. Una gara intera ne ha almeno 44 (Spa): con meno è una sprint o una gara fermata, i chili a
    /// giro sono gli stessi ma la distanza intera non si conosce, quindi vale l'intervallo di tutte le piste.
    static func race(laps: Int) -> FuelRange {
        guard laps > 0 else { return .none }
        guard laps >= 44 else { return FuelRange(low: 0.03, high: 0.06) }
        let k = AnalysisTuning.fuelPerKg / Double(laps)
        return FuelRange(low: AnalysisTuning.fuelKgLow * k, high: AnalysisTuning.fuelKgHigh * k)
    }
}
