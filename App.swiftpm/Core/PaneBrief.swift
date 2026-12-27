import Foundation

// MARK: - Dati già pronti per chi spiega un pannello
// Il modello sul dispositivo ha poca memoria: si manda prima ciò che conta e si taglia dal fondo, a righe intere.

enum PaneBrief {
    /// Caratteri di dati che stanno in un contesto di `context` token, tolti istruzioni e risposta. Prudente: 2,5 per token.
    static func characters(context: Int) -> Int { max(context - 1500, 600) * 5 / 2 }

    static func fit(_ text: String, characters limit: Int) -> String {
        guard text.count > limit else { return text }
        let end = "(altri dati non mostrati)"
        var out: [Substring] = [], used = end.count
        for l in text.split(separator: "\n") {
            guard used + l.count + 1 <= limit else { break }
            out.append(l)
            used += l.count + 1
        }
        return out.joined(separator: "\n") + "\n" + end
    }

    /// La gara com'è all'istante del replay: nulla di ciò che succede dopo.
    static func replay(_ s: SessionState, names: [Int: String]) -> String {
        var out: [String] = []
        if let lap = s.lap { out.append("Giro \(lap)" + (s.totalLaps.map { " di \($0)" } ?? "")) }
        let status: [TrackStatus: String] = [.green: "pista libera", .yellow: "bandiera gialla", .safetyCar: "safety car",
                                             .virtualSafetyCar: "virtual safety car", .red: "bandiera rossa", .finished: "finita"]
        out.append("Stato: " + (status[s.status] ?? "sconosciuto"))
        if let w = s.weather {
            var l: [String] = []
            if let t = w.track { l.append(String(format: "pista %.1f °C", t)) }
            if let t = w.air { l.append(String(format: "aria %.1f °C", t)) }
            if let r = w.rain { l.append(r ? "piove" : "asciutto") }
            if !l.isEmpty { out.append("Meteo: " + l.joined(separator: ", ")) }
        }
        out.append("Classifica in questo istante (posizione, distacco dal primo, ultimo giro, miglior giro, gomma ed età):")
        for d in s.drivers {
            var l = (d.place.map { "P\($0) " } ?? "") + (names[d.driver] ?? "\(d.driver)")
            switch d.toLeader {
            case .seconds(let g): l += String(format: ", +%.1f s", g)
            case .laps(let n): l += ", +\(n) giri"
            case nil: break
            }
            if let t = d.lastLap { l += ", ultimo " + time(t) }
            if let t = d.bestLap { l += ", migliore " + time(t) }
            if let c = d.compound { l += ", \(c)" + (d.tyreAge.map { " di \($0) giri" } ?? "") }
            if d.stops > 0 { l += ", soste \(d.stops)" }
            if d.inPit { l += ", ai box" }
            if d.stopped { l += ", probabilmente fermo" }
            out.append(l)
        }
        return out.joined(separator: "\n")
    }

    private static func time(_ t: Double) -> String {
        let ms = Int((t * 1000).rounded())
        return String(format: "%d:%02d.%03d", ms / 60_000, ms / 1000 % 60, ms % 1000)
    }
}
