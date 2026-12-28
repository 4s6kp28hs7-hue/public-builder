import Foundation

// MARK: - Registro di una sessione
// Tutto ciò che succede, in ordine di tempo. Live e replay leggono lo stesso registro: cambia solo l'orologio.
// Gli istanti sono secondi dal 1970 (UTC). Un valore che manca è nil.

enum GapValue: Equatable {
    case seconds(Double)
    case laps(Int)                      // doppiato: "+1 LAP"
}

struct RaceMessage: Equatable {
    let text: String
    let category: String?
    let flag: String?
    let sector: Int?
    let driver: Int?
    let lap: Int?
}

struct WeatherReading: Equatable {
    let air: Double?
    let track: Double?
    let humidity: Double?
    let wind: Double?                   // m/s
    let windDirection: Double?          // gradi
    let rain: Bool?
}

enum SessionEventKind: Equatable {
    case position(driver: Int, place: Int)
    case gap(driver: Int, toLeader: GapValue?, toAhead: GapValue?)
    case lapStart(driver: Int, lap: Int, pitOut: Bool)
    case sector(driver: Int, lap: Int, index: Int, time: Double)            // index 0...2, emesso alla fine del settore
    case lapEnd(driver: Int, lap: Int, time: Double)
    case tyre(driver: Int, stint: Int, compound: String?, age: Int?)        // all'inizio dello stint
    case pitIn(driver: Int, lap: Int?)
    case pitOut(driver: Int, lane: Double?, stop: Double?)
    case message(RaceMessage)
    case radio(driver: Int, url: String)
    case weather(WeatherReading)
    case overtake(driver: Int, over: Int, place: Int?)
}

struct SessionEvent: Equatable {
    let time: Double
    let kind: SessionEventKind
}

enum TrackStatus: String, Equatable { case green, yellow, safetyCar, virtualSafetyCar, red, finished }

/// Una riga della classifica in un dato istante.
struct DriverState: Equatable {
    let driver: Int
    var place: Int?
    var toLeader: GapValue?
    var toAhead: GapValue?
    var lap: Int?                       // giro in corso
    var lapStart: Double?
    var sectors: [Double?] = [nil, nil, nil]        // del giro in corso; prima del primo settore, di quello appena finito
    var lastLap: Double?
    var bestLap: Double?
    var bestLapNumber: Int?
    var bestSectors: [Double?] = [nil, nil, nil]
    var compound: String?
    var tyreAge: Int?                   // giri, quello in corso compreso
    var stint: Int?
    var stops = 0
    var inPit = false
    var out: Int?                       // qualifica: parte in cui è stato eliminato
    var stopped = false                 // fermo o ritirato, dedotto: niente giri nuovi da troppo tempo
}

struct SessionState: Equatable {
    var time: Double
    var drivers: [DriverState] = []     // in ordine di classifica; in prove e qualifica per giro migliore
    var lap: Int?                       // giro del primo, solo in gara
    var part: Int?                      // qualifica: 1, 2 o 3; nil altrove
    var through: Int?                   // quanti passano alla parte dopo; nil nell'ultima
    var totalLaps: Int?                 // noto solo se già percorso o ufficiale: non deve rivelare nulla
    var status = TrackStatus.green
    var yellowSectors: Set<Int> = []
    var weather: WeatherReading?
    var bestLap: Double?                // della sessione, fino a questo istante
    var bestSectors: [Double?] = [nil, nil, nil]
}

/// Un segno sulla linea del tempo.
struct TimelineMarker: Equatable, Identifiable {
    enum Kind: String { case start, yellow, safetyCar, virtualSafetyCar, red, finish, pit, overtake, radio, penalty }
    let id: Int
    let kind: Kind
    let from: Double
    let to: Double                      // uguale a `from` se è un istante
    let driver: Int?
    let text: String
}

/// Risposte di OpenF1 così come arrivano (JSON). nil: non scaricata.
struct OpenF1Files {
    var isRace: Bool
    var drivers: [Int]
    var laps: Data?
    var position: Data?
    var intervals: Data?
    var pit: Data?
    var stints: Data?
    var raceControl: Data?
    var weather: Data?
    var radio: Data?
    var overtakes: Data?
    var now: Double?                    // solo in diretta: che ora è
}
