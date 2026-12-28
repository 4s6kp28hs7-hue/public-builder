import Foundation

// MARK: - Dati già pronti per chi spiega un pannello
// Il modello sul dispositivo ha poca memoria: si manda prima ciò che conta e si taglia dal fondo, a righe intere.

enum PaneBrief {
    /// Caratteri di dati che stanno in un contesto di `context` token, tolti istruzioni e risposta. Prudente: 2,5 per token.
    static func characters(context: Int) -> Int { max(context - 1500, 600) * 5 / 2 }

    static func fit(_ text: String, characters limit: Int) -> String {
        guard text.count > limit else { return text }
        let end = "(more data not shown)"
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
        if let lap = s.lap { out.append("Lap \(lap)" + (s.totalLaps.map { " of \($0)" } ?? "")) }
        if let p = s.part { out.append("Qualifying, part \(p)" + (s.through.map { ": the first \($0) go through" } ?? ", the last")) }
        let status: [TrackStatus: String] = [.green: "track clear", .yellow: "yellow flag", .safetyCar: "safety car",
                                             .virtualSafetyCar: "virtual safety car", .red: "red flag", .finished: "finished"]
        out.append("Status: " + (status[s.status] ?? "unknown"))
        if let w = s.weather {
            var l: [String] = []
            if let t = w.track { l.append(String(format: "track %.1f °C", t)) }
            if let t = w.air { l.append(String(format: "air %.1f °C", t)) }
            if let r = w.rain { l.append(r ? "raining" : "dry") }
            if !l.isEmpty { out.append("Weather: " + l.joined(separator: ", ")) }
        }
        out.append("Order at this moment (position, gap to the leader, last lap, best lap, tyre and age):")
        for d in s.drivers {
            var l = (d.place.map { "P\($0) " } ?? "") + (names[d.driver] ?? "\(d.driver)")
            switch d.toLeader {
            case .seconds(let g): l += String(format: ", +%.1f s", g)
            case .laps(let n): l += ", +\(n) \(n == 1 ? "lap" : "laps")"
            case nil: break
            }
            if let t = d.lastLap { l += ", last " + time(t) }
            if let t = d.bestLap { l += ", best " + time(t) }
            if let c = d.compound { l += ", \(c)" + (d.tyreAge.map { ", \($0) \($0 == 1 ? "lap" : "laps") old" } ?? "") }
            if let p = d.out { l += ", eliminated in part \(p)" }
            if d.stops > 0 { l += ", pit stops \(d.stops)" }
            if d.inPit { l += ", in the pits" }
            if d.stopped { l += ", likely stopped" }
            out.append(l)
        }
        return out.joined(separator: "\n")
    }

    /// Le ultime cose successe fino a `now`, dalla più recente: il testo si taglia dal fondo.
    static func recent(_ rows: [(time: Double, lap: Int?, text: String)], until now: Double, count: Int = 40) -> String {
        let past = rows.filter { $0.time <= now }.sorted { $0.time > $1.time }.prefix(count)
        guard !past.isEmpty else { return "" }
        return "Latest events, newest first:\n" + past.map { r in
            let ago = Int(now - r.time)
            let when = ago < 60 ? "\(ago) s ago" : "\(ago / 60) min ago"
            return "- " + when + (r.lap.map { ", lap \($0)" } ?? "") + ": " + r.text
        }.joined(separator: "\n")
    }

    private static func time(_ t: Double) -> String {
        let ms = Int((t * 1000).rounded())
        return String(format: "%d:%02d.%03d", ms / 60_000, ms / 1000 % 60, ms % 1000)
    }
}
