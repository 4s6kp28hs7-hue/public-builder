import Foundation

// MARK: - Velocità massima di ogni giro, dalla telemetria
// La fonte filtra per velocità: con una richiesta sola arrivano i campioni veloci di tutti i piloti. Il massimo è quello di un
// campione ogni 0,25 s circa: la punta vera può essere poco più alta.

enum TopSpeeds {
    struct Window { let ref: LapRef; let start: Double; let end: Double }

    /// Soglie da provare: si scende solo se troppi giri non la raggiungono (Monaco, Singapore).
    static let floors = [300, 250, 200]
    static let enough = 0.9

    /// Il massimo dentro ogni giro. Un giro senza campioni sopra la soglia non compare: "sotto la soglia" non è un numero.
    static func perLap(_ windows: [Window], samples: [(driver: Int, time: Double, speed: Double)]) -> [LapRef: Double] {
        var laps: [Int: [Window]] = [:]
        for w in windows where w.end > w.start { laps[w.ref.driver, default: []].append(w) }
        for d in Array(laps.keys) { laps[d]!.sort { $0.start < $1.start } }
        var out: [LapRef: Double] = [:]
        for s in samples where s.speed > 0 && s.speed < 450 {           // oltre è un errore del sensore
            guard let list = laps[s.driver] else { continue }
            var (lo, hi) = (0, list.count)
            while lo < hi {
                let mid = (lo + hi) / 2
                if list[mid].start <= s.time { lo = mid + 1 } else { hi = mid }
            }
            guard lo > 0, s.time < list[lo - 1].end else { continue }
            let ref = list[lo - 1].ref
            out[ref] = max(out[ref] ?? 0, s.speed)
        }
        return out
    }

    /// In prova e qualifica si guardano i soli giri tirati, entro il 107% del migliore dello stesso pilota: con quelli di
    /// raffreddamento la mediana diceva chi aveva passeggiato di più, non chi era veloce.
    static func pushLaps(_ laps: [(ref: LapRef, time: Double)]) -> Set<LapRef> {
        let valid = laps.filter { $0.time > 0 }
        let best = Dictionary(valid.map { ($0.ref.driver, $0.time) }, uniquingKeysWith: min)
        return Set(valid.filter { $0.time <= (best[$0.ref.driver] ?? 0) * AnalysisTuning.slowLap }.map { $0.ref })
    }

    /// Bastano le letture? Pilota per pilota: togliere i giri sotto soglia a un'auto lenta ne alza la mediana, e la fa salire di posto.
    static func isEnough(_ found: [LapRef: Double], of wanted: Set<LapRef>) -> Bool {
        Dictionary(grouping: wanted) { $0.driver }.values.allSatisfy { laps in
            Double(laps.filter { found[$0] != nil }.count) >= enough * Double(laps.count)
        }
    }

    /// Dalla risposta di `car_data`, senza passare dai modelli: in gara sono 50.000 righe.
    static func read(_ data: Data) throws -> [(driver: Int, time: Double, speed: Double)] {
        var out: [(driver: Int, time: Double, speed: Double)] = []
        try FeedRows.read(data, ["driver_number", "date", "speed"]) { r in
            guard let d = r.int(0), let t = r.date(1), let v = r.number(2) else { return }
            out.append((d, t, v))
        }
        return out
    }
}
