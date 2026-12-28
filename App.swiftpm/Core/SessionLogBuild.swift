import Foundation

// MARK: - Dalle risposte di OpenF1 al registro degli eventi
// Verificato su Abu Dhabi 2026 (gara, qualifica, prove 1) e San Paolo 2024 (bandiera rossa), 27 dicembre 2026.
//
// `pit.date` è l'USCITA dalla corsia: in prove e qualifica coincide con l'inizio del giro di uscita; in gara il traguardo
// si passa 20-28 s prima, dentro la corsia, e l'auto è ferma tra i due. L'ingresso è date - lane_duration.
// `pit.lap_number` è il giro di rientro in gara, quello di uscita in prove e qualifica.
//
// In prove e qualifica la durata del giro di uscita comprende la sosta nel box (anche 20 minuti): non è un tempo.
// Un distacco nullo vuol dire "non cambiato" (il feed manda solo le differenze), non "sconosciuto".

enum SessionRules {
    static let silenceRace = 120.0      // s senza segni di vita → fermo. In gara chi gira tace al massimo 89 s (dietro la SC)
    static let silenceOther = 180.0     // s: nei giri lenti di prove e qualifica passano oltre 2 minuti tra due settori
    static let restartDelay = 150.0     // s: se "TRACK CLEAR" non arriva, la SC finisce comunque un giro lento dopo il rientro
    static let slowLap = 120.0          // s: rientro ai box non registrato, stimato un giro lento dopo l'ultimo passaggio
    static let afterFinish = 600.0      // s: i messaggi più tardi (commissari) non allungano la linea del tempo
    static let snapshotEvery = 256      // eventi tra due istantanee: poca memoria, state(at:) ben sotto 2 ms
}

struct SessionLog {
    let isRace: Bool
    let start: Double
    let end: Double
    let events: [SessionEvent]
    let markers: [TimelineMarker]
    let lapStarts: [(lap: Int, time: Double)]

    // Di servizio alla riduzione
    let phases: [StatusSpan]
    let notes: [Int: EventNote]         // indice dell'evento → che cosa significa
    let grid: [Int]                     // piloti, nell'ordine ricevuto
    var snapshots: [SessionReducer] = []

    /// Inizio di ogni parte della qualifica (Q1, Q2, Q3). Vuoto se la sessione ha una parte sola.
    let partStarts: [Double]

    /// Eventi con from < time <= to: due letture di seguito non ripetono né perdono nulla.
    func events(from: Double, to: Double) -> ArraySlice<SessionEvent> {
        let a = Search.count(events.count, upTo: from) { events[$0].time }
        let b = Search.count(events.count, upTo: to) { events[$0].time }
        return events[a..<max(a, b)]
    }

    static func openF1(_ files: OpenF1Files) throws -> SessionLog {
        var b = try SessionBuilder(files)
        return b.build()
    }
}

/// Un periodo di gara neutralizzata o finita. `to` è infinito finché non se ne conosce la fine.
struct StatusSpan: Equatable {
    let status: TrackStatus
    let from: Double
    let to: Double
}

enum EventNote: Equatable {
    case lapDeleted(LapRef)
    case lapRestored(LapRef)
    case tyreFrom(lap: Int)             // primo giro dello stint
}

// MARK: - Costruzione

private struct SessionBuilder {
    struct Lap {
        let driver: Int
        let lap: Int
        var start: Double?
        let duration: Double?
        var sectors: [Double?]
        let isOut: Bool
        var end: Double?
    }
    struct PitRow { let driver: Int; let lap: Int?; let date: Double; let lane: Double?; let stop: Double? }
    struct PitVisit { let driver: Int; let inLap: Int?; let outLap: Int?; let entry: Double?; let exit: Double?; let stop: Double? }
    struct Stint { let driver: Int; let number: Int; let from: Int; let compound: String?; let age: Int? }
    struct Item { let time: Double; let rank: Int; let kind: SessionEventKind; var note: EventNote? }

    let isRace: Bool
    let now: Double?
    var drivers: [Int]
    var laps: [Int: [Lap]] = [:]        // per pilota, in ordine di giro
    var pits: [Int: [PitRow]] = [:]
    var stints: [Int: [Stint]] = [:]
    var messages: [(time: Double, message: RaceMessage)] = []
    var parts: [Int: Double] = [:]      // parte della qualifica → primo via, dal campo `qualifying_phase`
    var items: [Item] = []
    var start = 0.0

    init(_ f: OpenF1Files) throws {
        isRace = f.isRace
        now = f.now
        drivers = []
        for d in f.drivers where !drivers.contains(d) { drivers.append(d) }

        try FeedRows.read(f.laps, ["driver_number", "lap_number", "date_start", "lap_duration", "duration_sector_1",
                                   "duration_sector_2", "duration_sector_3", "is_pit_out_lap"]) { r in
            guard let d = r.int(0), let n = r.int(1) else { return }
            laps[d, default: []].append(Lap(driver: d, lap: n, start: r.date(2), duration: r.positive(3),
                                            sectors: [r.positive(4), r.positive(5), r.positive(6)],
                                            isOut: r.bool(7) ?? false))
        }
        try FeedRows.read(f.pit, ["driver_number", "lap_number", "date", "lane_duration", "pit_duration", "stop_duration"]) { r in
            guard let d = r.int(0), let t = r.date(2) else { return }
            pits[d, default: []].append(PitRow(driver: d, lap: r.int(1), date: t, lane: r.positive(3) ?? r.positive(4),
                                               stop: r.positive(5)))
        }
        try FeedRows.read(f.stints, ["driver_number", "stint_number", "lap_start", "compound", "tyre_age_at_start"]) { r in
            guard let d = r.int(0), let n = r.int(1), let from = r.int(2) else { return }
            let c = r.text(3)?.uppercased()
            stints[d, default: []].append(Stint(driver: d, number: n, from: from,
                                                compound: c.flatMap { $0.contains("UNKNOWN") || $0.isEmpty ? nil : $0 },
                                                age: r.int(4)))
        }
        try FeedRows.read(f.raceControl, ["date", "message", "category", "flag", "sector", "driver_number", "lap_number",
                                          "qualifying_phase"]) { r in
            guard let t = r.date(0), let text = r.text(1) else { return }
            let m = RaceMessage(text: text, category: r.text(2), flag: r.text(3), sector: r.int(4), driver: r.int(5), lap: r.int(6))
            messages.append((t, m))
            if let k = r.int(7), StatusSpan.begins(m) { parts[k] = min(parts[k] ?? .infinity, t) }
        }
        messages = messages.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        try FeedRows.read(f.position, ["driver_number", "date", "position"]) { r in
            guard let d = r.int(0), let t = r.date(1), let p = r.int(2), p > 0 else { return }
            add(t, 0, .position(driver: d, place: p))
        }
        try FeedRows.read(f.intervals, ["driver_number", "date", "gap_to_leader", "interval"]) { r in
            guard let d = r.int(0), let t = r.date(1) else { return }
            let gap = r.gap(2)
            let interval = r.gap(3)
            if gap != nil || interval != nil { add(t, 1, .gap(driver: d, toLeader: gap, toAhead: interval)) }
        }
        try FeedRows.read(f.weather, ["date", "air_temperature", "track_temperature", "humidity", "wind_speed",
                                      "wind_direction", "rainfall"]) { r in
            guard let t = r.date(0) else { return }
            add(t, 1, .weather(WeatherReading(air: r.number(1), track: r.number(2), humidity: r.number(3), wind: r.number(4),
                                              windDirection: r.number(5), rain: r.bool(6))))
        }
        try FeedRows.read(f.radio, ["driver_number", "date", "recording_url"]) { r in
            guard let d = r.int(0), let t = r.date(1), let url = r.text(2) else { return }
            add(t, 1, .radio(driver: d, url: url))
        }
        try FeedRows.read(f.overtakes, ["overtaking_driver_number", "overtaken_driver_number", "date", "position"]) { r in
            guard let d = r.int(0), let o = r.int(1), let t = r.date(2) else { return }
            add(t, 1, .overtake(driver: d, over: o, place: r.int(3)))
        }
    }

    mutating func add(_ t: Double, _ rank: Int, _ kind: SessionEventKind, _ note: EventNote? = nil) {
        items.append(Item(time: t, rank: rank, kind: kind, note: note))
    }

    mutating func build() -> SessionLog {
        for d in Set(laps.keys).union(pits.keys).union(stints.keys).sorted() where !drivers.contains(d) { drivers.append(d) }
        for d in Array(laps.keys) {
            var seen: Set<Int> = []
            laps[d] = laps[d]!.sorted { $0.lap < $1.lap }.filter { seen.insert($0.lap).inserted }
        }
        for d in Array(pits.keys) { pits[d]!.sort { $0.date < $1.date } }
        start = findStart()
        // Chi non è mai partito può avere un giro 1 vuoto con l'orario della ripartenza (STR, San Paolo 2024): non è un giro.
        if isRace {
            for d in Array(laps.keys) {
                laps[d]!.removeAll { l in
                    l.lap == 1 && l.sectors.allSatisfy { $0 == nil } && l.duration == nil && l.start.map { $0 > start + 30 } ?? false
                }
            }
        }

        var visits: [PitVisit] = []
        for d in drivers {
            completeLaps(d)
            let v = pitVisits(d)
            addLaps(d)
            addPits(v)
            addTyres(d, v)
            visits += v
        }
        addMessages()

        // A parità di istante l'ordine è: posizioni, il resto, settore, fine giro, uscita dai box, gomme, giro nuovo.
        let order = items.indices.sorted {
            let a = items[$0], b = items[$1]
            return (a.time, a.rank, $0) < (b.time, b.rank, $1)
        }
        let events = order.map { SessionEvent(time: items[$0].time, kind: items[$0].kind) }
        var notes: [Int: EventNote] = [:]
        for (i, o) in order.enumerated() { if let n = items[o].note { notes[i] = n } }

        let phases = StatusSpan.find(messages)
        let end = findEnd(events, phases)
        let partStarts = findParts(phases, end)
        var starts: [Int: Double] = [:]
        if isRace {
            for l in laps.values.joined() { if let s = l.start { starts[l.lap] = min(starts[l.lap] ?? .infinity, s) } }
        }
        var log = SessionLog(isRace: isRace, start: start, end: end, events: events,
                             markers: markers(events, phases, visits, end, partStarts),
                             lapStarts: starts.keys.sorted().map { (lap: $0, time: starts[$0]!) },
                             phases: phases, notes: notes, grid: drivers, partStarts: partStarts)
        log.snapshots = SessionReducer.snapshots(log)
        return log
    }

    /// La fonte numera le parti. Se non lo fa: ogni via dopo una bandiera a scacchi; la ripartenza dopo una rossa non conta.
    /// La numerazione serve quando una parte finisce sotto la rossa e non riparte (Spa e Interlagos 2023, sprint).
    private func findParts(_ phases: [StatusSpan], _ end: Double) -> [Double] {
        guard !isRace else { return [] }
        if parts.count > 1, parts.keys.sorted() == Array(1...parts.count) {
            return [start] + (2...parts.count).compactMap { parts[$0] }
        }
        let later = phases.filter { $0.status == .finished && $0.to < end }.map(\.to)
        return later.isEmpty ? [] : [start] + later
    }

    // MARK: Inizio e fine

    private func findStart() -> Double {
        let begins = messages.filter { StatusSpan.begins($0.message) }.map(\.time)
        // In gara il via è l'inizio del primo giro, uguale per tutti: "SESSION STARTED" lo dà al secondo, e
        // "GREEN LIGHT - PIT EXIT OPEN" suona già 40 minuti prima, per i giri di schieramento.
        if isRace {
            let first = laps.values.compactMap { $0.first { $0.lap == 1 }?.start }.sorted()
            if !first.isEmpty { return first[first.count / 2] }
            if let t = messages.first(where: { $0.message.text.uppercased().hasPrefix("SESSION STARTED")
                                            || $0.message.text.uppercased() == "RACE START" })?.time { return t }
            let second = laps.values.compactMap { $0.first { $0.lap == 2 }?.start }.min()
            if let t = second { return t - SessionRules.slowLap }
        }
        return begins.first ?? laps.values.joined().compactMap(\.start).min() ?? items.map(\.time).min()
            ?? messages.first?.time ?? 0
    }

    private func findEnd(_ events: [SessionEvent], _ phases: [StatusSpan]) -> Double {
        let finish = phases.last { $0.status == .finished }.map { $0.from + SessionRules.afterFinish } ?? .infinity
        var last = start
        for e in events {
            switch e.kind {
            case .weather: continue
            case .lapEnd, .lapStart, .sector: last = max(last, e.time)
            default: if e.time <= finish { last = max(last, e.time) }
            }
        }
        return last
    }

    // MARK: Giri

    /// Fine di ogni giro, inizi mancanti e settore mancante quando i numeri ufficiali lo determinano.
    private mutating func completeLaps(_ d: Int) {
        guard var list = laps[d], !list.isEmpty else { return }
        if isRace, list[0].lap == 1, list[0].start == nil { list[0].start = start }
        for i in list.indices {
            let timed = isRace || !list[i].isOut                    // la durata è un tempo sul giro
            if list[i].start == nil, i > 0, list[i - 1].lap == list[i].lap - 1, let e = list[i - 1].end, !list[i].isOut {
                list[i].start = e
            }
            let next = i + 1 < list.count && list[i + 1].lap == list[i].lap + 1 ? list[i + 1] : nil
            if let s = next?.start, isRace || next?.isOut == false {
                list[i].end = s                                     // il passaggio sul traguardo
            } else if timed, let s = list[i].start, let t = list[i].duration {
                list[i].end = s + t
            }
            // La somma dei tre settori è il tempo del giro, al millesimo (controllato su 1.150 giri): uno mancante è la differenza.
            if timed, let t = list[i].duration, list[i].sectors.filter({ $0 == nil }).count == 1,
               let k = list[i].sectors.firstIndex(where: { $0 == nil }) {
                let left = t - list[i].sectors.compactMap { $0 }.reduce(0, +)
                if left > 0 { list[i].sectors[k] = (left * 1000).rounded() / 1000 }
            }
        }
        laps[d] = list
    }

    private mutating func addLaps(_ d: Int) {
        for l in laps[d] ?? [] {
            if let s = l.start { add(s, 6, .lapStart(driver: d, lap: l.lap, pitOut: l.isOut)) }
            let (s1, s2, s3) = (l.sectors[0], l.sectors[1], l.sectors[2])
            // Un settore si annuncia solo se si sa quando è finito: altrimenti potrebbe comparire troppo presto.
            let end3 = l.end
            var end2: Double?
            if let s = l.start, let a = s1, let b = s2 { end2 = s + a + b } else if let e = l.end, let c = s3 { end2 = e - c }
            var end1: Double?
            if let s = l.start, let a = s1 { end1 = s + a }
            if let e = end3 { end2 = end2.map { min($0, e) }; end1 = end1.map { min($0, e) } }
            for (k, pair) in [(s1, end1), (s2, end2), (s3, end3)].enumerated() {
                if let v = pair.0, let t = pair.1 { add(t, 2, .sector(driver: d, lap: l.lap, index: k, time: v)) }
            }
            if isRace || !l.isOut, let t = l.duration, let e = l.end { add(e, 3, .lapEnd(driver: d, lap: l.lap, time: t)) }
        }
    }

    // MARK: Box e gomme

    private func pitVisits(_ d: Int) -> [PitVisit] {
        let list = laps[d] ?? []
        let byLap = Dictionary(uniqueKeysWithValues: list.map { ($0.lap, $0) })
        var out: [PitVisit] = []
        for p in pits[d] ?? [] {
            let outLap = p.lap.map { isRace ? $0 + 1 : $0 }
            let inLap = outLap.map { $0 - 1 }
            let before = inLap.flatMap { byLap[$0] }
            let floor = max(before?.start ?? -.infinity, out.last?.exit ?? -.infinity)
            var entry = p.lane.map { p.date - $0 }
            var trusted = true
            if entry == nil || entry! <= floor {
                // Un rientro non registrato (bandiera rossa in qualifica: durata contata da quello prima). Stimato.
                trusted = false
                entry = before == nil ? nil : before?.end ?? before?.start.map { min($0 + SessionRules.slowLap, p.date) }
                if isRace, let e = entry { entry = min(e, p.date) }
            }
            out.append(PitVisit(driver: d, inLap: inLap, outLap: outLap, entry: entry, exit: p.date, stop: trusted ? p.stop : nil))
        }
        // In prove e qualifica chi finisce il giro senza cominciarne un altro è rientrato: dedotto.
        // In diretta il giro nuovo può non essere ancora arrivato: si aspetta un po' prima di dirlo.
        if !isRace, let l = list.last, let e = l.end, (now ?? .infinity) - e > 20, (out.last?.exit ?? -.infinity) < e {
            out.append(PitVisit(driver: d, inLap: l.lap, outLap: nil, entry: e, exit: nil, stop: nil))
        }
        return out
    }

    private mutating func addPits(_ visits: [PitVisit]) {
        for v in visits {
            if let e = v.entry { add(e, 4, .pitIn(driver: v.driver, lap: v.inLap)) }
            if let x = v.exit {
                let lane = v.entry.flatMap { e in pits[v.driver]?.first { $0.date == x }?.lane.flatMap { abs(x - $0 - e) < 0.001 ? $0 : nil } }
                add(x, 4, .pitOut(driver: v.driver, lane: lane, stop: v.stop))
            }
        }
    }

    private mutating func addTyres(_ d: Int, _ visits: [PitVisit]) {
        guard let raw = stints[d] else { return }
        // Stint ripetuti: vale l'ultimo ricevuto con quel numero.
        let list = Dictionary(raw.map { ($0.number, $0) }, uniquingKeysWith: { $1 }).values.sorted { $0.number < $1.number }
        let exits = visits.filter { $0.exit != nil }
        let starts = Dictionary((laps[d] ?? []).compactMap { l in l.start.map { (l.lap, $0) } }, uniquingKeysWith: { a, _ in a })
        for (i, s) in list.enumerated() {
            if isRace, i == 0 {
                add(start, 5, .tyre(driver: d, stint: s.number, compound: s.compound, age: s.age), .tyreFrom(lap: s.from))
                continue
            }
            // La gomma nuova si vede all'uscita dai box, non sul traguardo passato in corsia 20 s prima. Se soste e stint
            // sono in numero uguale si abbinano in ordine: OpenF1 a volte sbaglia il giro d'inizio (LAW, Abu Dhabi 2026).
            let visit = isRace && exits.count == list.count - 1 ? exits[i - 1] : exits.first { $0.outLap == s.from }
            let from = visit?.outLap ?? s.from
            guard let t = visit?.exit ?? starts[from] else { continue }
            add(t, 5, .tyre(driver: d, stint: s.number, compound: s.compound, age: s.age), .tyreFrom(lap: from))
        }
    }

    // MARK: Direzione gara

    private mutating func addMessages() {
        let deletions = findDeletions()
        for (i, m) in messages.enumerated() { add(m.time, 1, .message(m.message), deletions[i]) }
    }

    /// Per ogni messaggio, il giro che cancella o ridà. `DeletedLaps` lavora su tutto l'elenco; qui serve l'istante.
    private func findDeletions() -> [Int: EventNote] {
        let texts = messages.map { $0.message.text.uppercased() }
        let found = texts.indices.filter { texts[$0].hasPrefix("CAR ") && (texts[$0].contains("DELETED") || texts[$0].contains("REINSTATED")) }
        guard !found.isEmpty else { return [:] }
        let timed = laps.mapValues { $0.compactMap { l in l.duration.map { TimedLap(ref: LapRef(driver: l.driver, lap: l.lap), time: $0) } } }
        let all = timed.values.flatMap { $0 }
        let known = found.map { texts[$0] }.filter { $0.contains(" TIME ") && $0.contains("DELETED") }
        lazy var base = DeletedLaps.find(known, laps: all)

        func byTime(_ text: String) -> LapRef? {
            let w = text.split(separator: " ")
            guard text.contains(" TIME "), w.count > 1, let d = Int(w[1]), let mine = timed[d],
                  let ref = DeletedLaps.find([text.replacingOccurrences(of: "REINSTATED", with: "DELETED")], laps: mine).first,
                  let lap = mine.first(where: { $0.ref == ref }) else { return nil }
            let ms = Int((lap.time * 1000).rounded())
            return text.contains(String(format: "%d:%02d.%03d", ms / 60_000, ms / 1000 % 60, ms % 1000)) ? ref : nil
        }
        var out: [Int: EventNote] = [:]
        for i in found {
            var ref = byTime(texts[i])
            if ref == nil {
                // Senza tempo il giro viene dallo scarto di numerazione visto negli altri messaggi. Il giro cercato è quello che
                // cambia l'insieme: cancellarlo lo aggiunge oppure, se c'era già, ridarlo lo toglie.
                let gone = texts[i].replacingOccurrences(of: "REINSTATED", with: "DELETED")
                for text in [gone, gone + " REINSTATED"] {
                    let d = DeletedLaps.find(known + [text], laps: all).symmetricDifference(base)
                    if d.count == 1 { ref = d.first }
                }
            }
            if let r = ref { out[i] = texts[i].contains("REINSTATED") ? .lapRestored(r) : .lapDeleted(r) }
        }
        return out
    }

    // MARK: Segni sulla linea del tempo

    private func markers(_ events: [SessionEvent], _ phases: [StatusSpan], _ visits: [PitVisit], _ end: Double,
                         _ parts: [Double]) -> [TimelineMarker] {
        typealias Draft = (kind: TimelineMarker.Kind, from: Double, to: Double, driver: Int?, text: String)
        var out: [Draft] = [(.start, start, start, nil, isRace ? "Start" : "Green light")]
        for p in phases {
            let to = max(p.from, min(p.to, end))
            switch p.status {
            case .safetyCar: out.append((.safetyCar, p.from, to, nil, "Safety car"))
            case .virtualSafetyCar: out.append((.virtualSafetyCar, p.from, to, nil, "Virtual safety car"))
            case .red: out.append((.red, p.from, to, nil, "Red flag"))
            case .finished:
                out.append((.finish, p.from, p.from, nil, "Chequered flag"))
            case .green, .yellow: break
            }
        }
        for (i, t) in parts.enumerated().dropFirst() { out.append((.start, t, t, nil, "Green light, part \(i + 1)")) }
        var yellow = YellowFlags()
        var opened: (from: Double, sectors: Set<Int>)?      // solo i settori del primo messaggio: gli altri vengono dopo
        func close(_ t: Double) {
            guard let o = opened else { return }
            let s = o.sectors.sorted().map(String.init).joined(separator: ", ")
            out.append((.yellow, o.from, t, nil, s.isEmpty ? "Yellow flag" : "Yellow flag, \(o.sectors.count == 1 ? "sector" : "sectors") \(s)"))
            opened = nil
        }
        for m in messages where m.time >= start {
            yellow.apply(m.message)
            if yellow.isActive {
                opened = opened ?? (m.time, yellow.sectors)
            } else { close(m.time) }
            let t = m.message.text.uppercased()
            if t.contains("PENALTY"), !t.contains("SERVED"), !t.contains("INVESTIGAT"), !t.contains("INCIDENT"), t.contains("STEWARDS") {
                let w = t.split(separator: " ")
                let car = w.firstIndex(of: "CAR").flatMap { $0 + 1 < w.count ? Int(w[$0 + 1]) : nil }
                out.append((.penalty, m.time, m.time, m.message.driver ?? car, m.message.text))
            }
        }
        close(end)
        if isRace {
            for v in visits {
                guard let e = v.entry, let x = v.exit, x >= start else { continue }
                out.append((.pit, e, x, v.driver, "Pit stop"))     // la durata si sa solo all'uscita: è in pitOut
            }
        }
        // Un sorpasso su chi è ai box, o dopo la bandiera a scacchi, è solo un aggiornamento della classifica.
        let finish = phases.last { $0.status == .finished }?.from ?? .infinity
        for e in events where e.time >= start {
            switch e.kind {
            case .overtake(let d, let o, let place):
                let inPit = visits.contains { $0.driver == o && ($0.entry ?? .infinity) <= e.time && e.time <= ($0.exit ?? .infinity) + 5 }
                if e.time <= finish, !inPit {
                    out.append((.overtake, e.time, e.time, d, place.map { "\(d) passes \(o) for P\($0)" } ?? "\(d) passes \(o)"))
                }
            case .radio(let d, _): out.append((.radio, e.time, e.time, d, "Radio"))
            default: break
            }
        }
        return out.enumerated().sorted { ($0.element.from, $0.offset) < ($1.element.from, $1.offset) }.enumerated().map {
            let m = $0.element.element
            return TimelineMarker(id: $0.offset, kind: m.kind, from: m.from, to: m.to, driver: m.driver, text: m.text)
        }
    }
}

// MARK: - Bandiere

struct YellowFlags {
    private(set) var sectors: Set<Int> = []
    private(set) var whole = false      // tutta la pista
    var isActive: Bool { whole || !sectors.isEmpty }

    mutating func apply(_ m: RaceMessage) {
        switch m.flag {
        case "YELLOW", "DOUBLE YELLOW": if let s = m.sector { sectors.insert(s) } else { whole = true }
        case "CLEAR", "GREEN": if let s = m.sector { sectors.remove(s) } else { sectors = []; whole = false }
        default: break
        }
    }
}

extension StatusSpan {
    static func begins(_ m: RaceMessage) -> Bool {
        let t = m.text.uppercased()
        return t.hasPrefix("SESSION STARTED") || t.hasPrefix("SESSION RESUMED") || (m.flag == "GREEN" && m.sector == nil)
    }

    static func finishes(_ m: RaceMessage) -> Bool {
        m.flag == "CHEQUERED" || m.text.uppercased().hasPrefix("SESSION FINISHED")
    }

    /// I periodi li riconosce `NeutralPhases`, che ragiona a giri: qui il "giro" è l'indice del messaggio. Le fini sono più
    /// precise: "RACE WILL RESUME AT" è un annuncio, e la SC finisce con "TRACK CLEAR", non quando si dice che rientra.
    static func find(_ messages: [(time: Double, message: RaceMessage)]) -> [StatusSpan] {
        let n = messages.count
        let found = NeutralPhases.find(messages.enumerated().map { (lap: $0.offset, text: $0.element.message.text) }, lastLap: n)
        var out: [StatusSpan] = []
        for (k, p) in found.enumerated() where p.first < n {
            let rest = messages[(p.first + 1)...]
            var to = Double.infinity
            if p.kind == .red {
                to = rest.first { begins($0.message) || finishes($0.message) }?.time ?? .infinity
                out.append(StatusSpan(status: .red, from: messages[p.first].time, to: to))
                continue
            }
            let clear = rest.first { finishes($0.message) || ($0.message.sector == nil && ["CLEAR", "GREEN"].contains($0.message.flag ?? "")) }
            if let c = clear { to = c.time }
            if p.last < n { to = min(to, messages[p.last].time + SessionRules.restartDelay) }
            if k + 1 < found.count { to = min(to, messages[found[k + 1].first].time) }
            out.append(StatusSpan(status: p.kind == .safetyCar ? .safetyCar : .virtualSafetyCar, from: messages[p.first].time, to: to))
        }
        var open: Double?
        for m in messages {
            if finishes(m.message) { open = open ?? m.time } else if begins(m.message), let o = open {
                out.append(StatusSpan(status: .finished, from: o, to: m.time))
                open = nil
            }
        }
        if let o = open { out.append(StatusSpan(status: .finished, from: o, to: .infinity)) }
        return out.sorted { $0.from < $1.from }
    }
}

// MARK: - Lettura veloce delle risposte
// 26 mila distacchi o 25 mila posizioni per volta: si legge un elenco di oggetti piatti byte per byte, solo i campi
// chiesti, senza creare una stringa per ogni valore. Un campo di tipo inatteso è nil, un JSON rotto è un errore.

struct FeedError: Error, Equatable {
    let text: String
}

struct FeedRow {
    fileprivate enum Cell { case none, number(Double), bool(Bool), text(Int, Int, escaped: Bool) }
    fileprivate let bytes: UnsafeBufferPointer<UInt8>
    fileprivate var cells: [Cell]
    fileprivate var span = 0..<0

    /// L'oggetto così com'è arrivato.
    var raw: Data { Data(bytes[span]) }

    func number(_ i: Int) -> Double? { if case .number(let v) = cells[i] { return v } else { return nil } }
    func positive(_ i: Int) -> Double? { number(i).flatMap { $0 > 0 ? $0 : nil } }
    func int(_ i: Int) -> Int? { number(i).flatMap { Int(exactly: $0) } }

    func bool(_ i: Int) -> Bool? {
        switch cells[i] {
        case .bool(let b): return b
        case .number(let v): return v > 0
        default: return nil
        }
    }

    func text(_ i: Int) -> String? {
        guard case .text(let a, let b, let escaped) = cells[i] else { return nil }
        if escaped {
            let quoted = Data(bytes[(a - 1)...b])
            return (try? JSONSerialization.jsonObject(with: quoted, options: .fragmentsAllowed)) as? String
        }
        return String(decoding: bytes[a..<b], as: UTF8.self)
    }

    func date(_ i: Int) -> Double? {
        guard case .text(let a, let b, _) = cells[i] else { return nil }
        return FeedTime.parse(UnsafeBufferPointer(rebasing: bytes[a..<b]))
    }

    /// Secondi, oppure "+1 LAP". "LAP 12" (il primo, in dati vecchi) non è un distacco.
    func gap(_ i: Int) -> GapValue? {
        if let v = number(i) { return .seconds(v) }
        guard let t = text(i)?.uppercased(), t.hasPrefix("+") else { return nil }
        let body = t.dropFirst()
        if body.contains("L") { return Int(body.prefix { $0.isNumber }).map { .laps($0) } }
        return Double(body).map { .seconds($0) }
    }
}

enum FeedTime {
    static func parse(_ s: String) -> Double? { Array(s.utf8).withUnsafeBufferPointer(parse) }

    /// "2026-12-06T13:03:31.436000+00:00", anche senza frazione, con Z o senza fuso (allora UTC). Secondi dal 1970.
    static func parse(_ b: UnsafeBufferPointer<UInt8>) -> Double? {
        func digits(_ from: Int, _ n: Int) -> Int? {
            guard from + n <= b.count else { return nil }
            var v = 0
            for i in from..<(from + n) {
                guard b[i] >= 48, b[i] <= 57 else { return nil }
                v = v * 10 + Int(b[i] - 48)
            }
            return v
        }
        guard b.count >= 19, b[4] == 45, b[7] == 45, b[10] == 84 || b[10] == 32, b[13] == 58, b[16] == 58,
              let y = digits(0, 4), let mo = digits(5, 2), let d = digits(8, 2), let h = digits(11, 2), let mi = digits(14, 2),
              let s = digits(17, 2), (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, s <= 60 else { return nil }
        var i = 19
        var fraction = 0.0
        if i < b.count, b[i] == 46 {
            i += 1
            var v = 0, scale = 1
            while i < b.count, b[i] >= 48, b[i] <= 57 {
                if scale < 1_000_000_000 { v = v * 10 + Int(b[i] - 48); scale *= 10 }
                i += 1
            }
            fraction = Double(v) / Double(scale)
        }
        var offset = 0
        if i < b.count {
            if b[i] == 43 || b[i] == 45 {
                guard let oh = digits(i + 1, 2), let om = digits(i + (b.count > i + 3 && b[i + 3] == 58 ? 4 : 3), 2) else { return nil }
                offset = (oh * 3600 + om * 60) * (b[i] == 43 ? 1 : -1)
            } else if b[i] != 90 || i + 1 != b.count { return nil }
        }
        // Giorni dal 1970 nel calendario gregoriano; l'anno comincia da marzo, così febbraio è in fondo.
        let yy = mo <= 2 ? y - 1 : y
        let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let days = yy * 365 + yy / 4 - yy / 100 + yy / 400 + doy - 719_468
        return Double(days * 86_400 + h * 3600 + mi * 60 + s - offset) + fraction
    }
}

enum FeedRows {
    static func read(_ data: Data?, _ keys: [String], _ row: (FeedRow) -> Void) throws {
        guard let data, !data.isEmpty else { return }
        try data.withUnsafeBytes { raw in
            var p = Parser(b: raw.bindMemory(to: UInt8.self), keys: keys.map { Array($0.utf8) })
            try p.run(row)
        }
    }

    private struct Parser {
        let b: UnsafeBufferPointer<UInt8>
        let keys: [[UInt8]]
        var i = 0

        var broken: FeedError { FeedError(text: "Invalid JSON at byte \(i)") }

        mutating func run(_ row: (FeedRow) -> Void) throws {
            space()
            guard peek == 91 else {
                // OpenF1 risponde {"detail":"No results found."} quando non c'è nulla: è un elenco vuoto. Altro è un errore vero.
                let head = String(decoding: b.prefix(300), as: UTF8.self)
                if head.contains("No results found") { return }
                throw FeedError(text: peek == 123 ? head : "Invalid JSON: no list found")
            }
            i += 1
            space()
            if peek == 93 { return }
            let empty = [FeedRow.Cell](repeating: .none, count: keys.count)
            while true {
                space()
                var r = FeedRow(bytes: b, cells: empty)
                let from = i
                if peek == 123 { try object(&r); r.span = from..<i; row(r) } else { _ = try value() }
                space()
                if peek == 44 { i += 1; continue }
                guard peek == 93 else { throw broken }
                return
            }
        }

        var peek: UInt8 { i < b.count ? b[i] : 0 }

        mutating func space() { while i < b.count, b[i] == 32 || (b[i] >= 9 && b[i] <= 13) { i += 1 } }

        mutating func object(_ r: inout FeedRow) throws {
            i += 1
            space()
            if peek == 125 { i += 1; return }
            while true {
                space()
                guard case .text(let from, let to, _) = try value() else { throw broken }
                space()
                guard peek == 58 else { throw broken }
                i += 1
                space()
                let v = try value()
                if let k = keys.firstIndex(where: { same($0, from, to) }) { r.cells[k] = v }
                space()
                if peek == 44 { i += 1; continue }
                guard peek == 125 else { throw broken }
                i += 1
                return
            }
        }

        func same(_ key: [UInt8], _ from: Int, _ to: Int) -> Bool {
            guard key.count == to - from else { return false }
            for k in key.indices where key[k] != b[from + k] { return false }
            return true
        }

        mutating func value() throws -> FeedRow.Cell {
            switch peek {
            case 34:
                i += 1
                let from = i
                var escaped = false
                while i < b.count, b[i] != 34 {
                    if b[i] == 92 { escaped = true; i += 1 }
                    i += 1
                }
                guard i < b.count else { throw broken }
                i += 1
                return .text(from, i - 1, escaped: escaped)
            case 91, 123:                       // elenchi e oggetti interni: saltati
                var depth = 0
                repeat {
                    guard i < b.count else { throw broken }
                    switch b[i] {
                    case 91, 123: depth += 1; i += 1
                    case 93, 125: depth -= 1; i += 1
                    case 34: _ = try value()
                    default: i += 1
                    }
                } while depth > 0
                return .none
            case 45, 48...57: return try number()
            case 110: try word("null"); return .none
            case 116: try word("true"); return .bool(true)
            case 102: try word("false"); return .bool(false)
            default: throw broken
            }
        }

        mutating func word(_ w: StaticString) throws {
            guard i + w.utf8CodeUnitCount <= b.count else { throw broken }
            for k in 0..<w.utf8CodeUnitCount where b[i + k] != w.utf8Start[k] { throw broken }
            i += w.utf8CodeUnitCount
        }

        /// Fino a 15 cifre e 22 decimali la divisione dà il valore esatto più vicino; oltre si passa da `Double(String)`.
        mutating func number() throws -> FeedRow.Cell {
            let from = i
            let negative = peek == 45
            if negative { i += 1 }
            var v = 0, count = 0, decimals = 0, plain = true, dot = false
            loop: while i < b.count {
                switch b[i] {
                case 48...57:
                    if count < 16 { v = v * 10 + Int(b[i] - 48) }
                    count += 1
                    if dot { decimals += 1 }
                case 46 where !dot: dot = true
                case 43, 45, 69, 101: plain = false
                default: break loop
                }
                i += 1
            }
            guard count > 0 else { throw broken }
            if plain, count <= 15 {
                let a = Double(v) / Self.powers[decimals]
                return .number(negative ? -a : a)
            }
            guard let d = Double(String(decoding: b[from..<i], as: UTF8.self)), d.isFinite else { throw broken }
            return .number(d)
        }

        static let powers: [Double] = [1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15]
    }
}
