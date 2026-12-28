import Foundation

// MARK: - Replay: scaricare e preparare, fuori dall'interfaccia

enum ChronicleKind: String, CaseIterable, Identifiable {
    case control, flag, blue, pit, overtake, radio
    var id: String { rawValue }

    var title: String {
        switch self {
        case .control: return "Control"
        case .flag: return "Flags"
        case .blue: return "Blue"
        case .pit: return "Pit stops"
        case .overtake: return "Overtakes"
        case .radio: return "Radio"
        }
    }
}

struct ChronicleItem: Identifiable, Equatable {
    var id: Int
    let time: Double
    var lap: Int?
    let kind: ChronicleKind
    let driver: Int?
    let text: String
    var flag: String?
    var url: String?
}

/// Dal servizio dei circuiti (MultiViewer): curve, settori dei commissari, tempo perso con una sosta.
struct ReplayCircuit: Decodable {
    struct PitLoss: Decodable {
        let normal: Double?
        let sc: Double?
        let vsc: Double?

        private enum Key: String, CodingKey { case normal, sc, vsc }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            func value(_ k: Key) -> Double? {               // arrivano come testo: "25.41"
                if let s = try? c.decode(String.self, forKey: k) { return Double(s) }
                return try? c.decode(Double.self, forKey: k)
            }
            normal = value(.normal)
            sc = value(.sc)
            vsc = value(.vsc)
        }
    }

    let corners: [OfficialCorner]?
    let marshalSectors: [OfficialCorner]?
    let pitLoss: PitLoss?
}

/// Linea del circuito pronta da disegnare.
struct ReplayOutline: Equatable {
    struct Corner: Equatable {
        let label: String
        let at: CarPoint
    }

    let id: Int
    let points: [CarPoint]
    let corners: [Corner]
    let sectors: [Int: [CarPoint]]                          // settori dei commissari: tratto di pista

    static func == (a: ReplayOutline, b: ReplayOutline) -> Bool { a.id == b.id }
}

enum ReplayLoad {
    struct Loaded {
        let log: SessionLog
        let items: [ChronicleItem]
        let starts: [Int: [Double]]
        let drivers: [Int: Driver]
        let laps: Data
        let circuit: ReplayCircuit?
        let missing: [String]
    }

    private struct Part {
        let name: String
        var data: Data?
        var error: Error?
    }

    // MARK: Registro

    static func session(_ s: Session, isRace: Bool, year: Int) async throws -> Loaded {
        let key = "?session_key=\(s.session_key)"
        do {
            async let drivers: [Driver] = API.get("/drivers" + key)
            async let laps = API.raw("/laps" + key)
            async let circuit = loadCircuit(s.circuit_key, year)
            async let position = part("positions", "/position" + key)
            async let intervals = part("gaps", isRace ? "/intervals" + key : nil)
            async let pit = part("pit stops", "/pit" + key)
            async let stints = part("tyres", "/stints" + key)
            async let control = part("race control", "/race_control" + key)
            async let weather = part("weather", "/weather" + key)
            async let radio = part("team radio", "/team_radio" + key)
            async let overtakes = part("overtakes", isRace ? "/overtakes" + key : nil)

            let list = try await drivers
            let lapData = try await laps
            let rest = await [position, intervals, pit, stints, control, weather, radio, overtakes]
            let map = await circuit
            try Task.checkCancellation()                    // un annullamento non deve passare per "dati mancanti"

            let files = OpenF1Files(isRace: isRace, drivers: list.map { $0.driver_number }, laps: lapData,
                                    position: rest[0].data, intervals: rest[1].data, pit: rest[2].data, stints: rest[3].data,
                                    raceControl: rest[4].data, weather: rest[5].data, radio: rest[6].data, overtakes: rest[7].data)
            let missing = rest.filter { $0.error != nil }.map { $0.name }
            let work = Task.detached(priority: .userInitiated) { () throws -> Loaded in
                try prepare(files, list, laps: lapData, circuit: map, missing: missing)
            }
            let out = try await work.value
            try Task.checkCancellation()
            return out
        } catch let e as APIError where e.message.hasPrefix("Session in progress") {
            throw APIError(message: needsAccount)
        }
    }

    static let needsAccount = "During a session OpenF1 gives data only to account holders. Without one, the replay opens about half an hour after the session ends."

    /// Registro, cronaca e inizi dei giri: lo stesso lavoro per il replay e per la diretta.
    static func prepare(_ files: OpenF1Files, _ list: [Driver], laps: Data, circuit: ReplayCircuit?, missing: [String]) throws -> Loaded {
        let drivers = Dictionary(list.map { ($0.driver_number, $0) }, uniquingKeysWith: { a, _ in a })
        let log = try SessionLog.openF1(files)
        return Loaded(log: log, items: chronicle(log, drivers), starts: starts(log), drivers: drivers, laps: laps, circuit: circuit, missing: missing)
    }

    private static func part(_ name: String, _ path: String?) async -> Part {
        guard let path else { return Part(name: name) }
        do {
            return Part(name: name, data: try await API.raw(path))
        } catch {
            return Part(name: name, error: error)
        }
    }

    static func loadCircuit(_ key: Int?, _ year: Int) async -> ReplayCircuit? {
        guard let key, year > 0,
              let d = try? await API.raw("https://api.multiviewer.app/api/v1/circuits/\(key)/\(year)") else { return nil }
        return try? JSONDecoder().decode(ReplayCircuit.self, from: d)
    }

    private static func starts(_ log: SessionLog) -> [Int: [Double]] {
        var out: [Int: [Double]] = [:]
        for e in log.events {
            if case .lapStart(let d, _, _) = e.kind { out[d, default: []].append(e.time) }
        }
        return out
    }

    // MARK: Cronaca

    private static func chronicle(_ log: SessionLog, _ drivers: [Int: Driver]) -> [ChronicleItem] {
        // I sorpassi veri sono quelli segnati sulla linea del tempo: gli altri sono auto ai box
        var passes: [Double: Set<Int>] = [:]
        for m in log.markers where m.kind == .overtake { if let d = m.driver { passes[m.from, default: []].insert(d) } }
        var out: [ChronicleItem] = []
        for e in log.events {
            if case .overtake(let d, _, _) = e.kind, passes[e.time]?.contains(d) != true { continue }
            guard var item = line(e, drivers) else { continue }
            item.id = out.count
            item.lap = lap(at: e.time, in: log.lapStarts)
            out.append(item)
        }
        return out
    }

    private static func line(_ e: SessionEvent, _ drivers: [Int: Driver]) -> ChronicleItem? {
        func new(_ k: ChronicleKind, _ d: Int?, _ text: String) -> ChronicleItem {
            ChronicleItem(id: 0, time: e.time, kind: k, driver: d, text: text)
        }
        switch e.kind {
        case .message(let m):
            var i = new(kind(of: m), m.driver, m.text)
            i.flag = m.flag ?? (m.category == "SafetyCar" ? "SC" : nil)
            return i
        case .pitIn(let d, _): return new(.pit, d, "enters the pits")
        case .pitOut(let d, let lane, let stop):
            var t = "leaves the pits"
            if let stop { t += String(format: " · stationary %.1f s", stop) }
            if let lane, lane < 600 { t += String(format: " · pit lane %.1f s", lane) }
            return new(.pit, d, t)
        case .tyre(let d, let stint, let compound, let age) where stint > 1:
            guard let name = tyreName(compound) else { return nil }
            let used = age.map { $0 == 0 ? ", new" : $0 == 1 ? ", 1 lap old" : ", \($0) laps old" } ?? ""
            return new(.pit, d, name + " tyres" + used)
        case .overtake(let d, let over, let place):
            let other = drivers[over]?.label ?? "#\(over)"
            return new(.overtake, d, "passes \(other)" + (place.map { " for P\($0)" } ?? ""))
        case .radio(let d, let url):
            var i = new(.radio, d, "radio message")
            i.url = url
            return i
        default: return nil
        }
    }

    private static func kind(of m: RaceMessage) -> ChronicleKind {
        if m.flag == "BLUE" { return .blue }
        return m.flag != nil || m.category == "SafetyCar" ? .flag : .control
    }

    static func tyreName(_ c: String?) -> String? {
        switch c?.uppercased() {
        case "SOFT": return "soft"
        case "MEDIUM": return "medium"
        case "HARD": return "hard"
        case "INTERMEDIATE": return "intermediate"
        case "WET": return "wet"
        default: return nil
        }
    }

    /// Quante righe sono già successe: l'elenco è in ordine di tempo.
    static func count(_ items: [ChronicleItem], upTo t: Double) -> Int {
        var (lo, hi) = (0, items.count)
        while lo < hi {
            let mid = (lo + hi) / 2
            if items[mid].time <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    static func lap(at t: Double, in starts: [(lap: Int, time: Double)]) -> Int? {
        var (lo, hi) = (0, starts.count)
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid].time <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : starts[lo - 1].lap
    }

    /// La mediana degli ultimi giri: sotto Safety Car segue il passo vero.
    static func typicalLap(_ s: SessionState) -> Double? {
        let v = s.drivers.filter { !$0.stopped && !$0.inPit }.compactMap { $0.lastLap }.sorted()
        return v.isEmpty ? nil : v[v.count / 2]
    }

    // MARK: Posizioni e linea del circuito

    static func chunk(session: Int, _ r: ClosedRange<Double>) async throws -> TrackChunk {
        let from = API.queryString(Date(timeIntervalSince1970: r.lowerBound))
        let to = API.queryString(Date(timeIntervalSince1970: r.upperBound))
        let data = try await API.raw("/location?session_key=\(session)&date%3E=\(from)&date%3C=\(to)")
        let work = Task.detached(priority: .userInitiated) { try TrackChunk.openF1(data, from: r.lowerBound, to: r.upperBound) }
        let c = try await work.value
        try Task.checkCancellation()
        return c
    }

    static func cars(session: Int, driver: Int, _ r: ClosedRange<Double>) async throws -> [Int: [CarMoment]] {
        let from = API.queryString(Date(timeIntervalSince1970: r.lowerBound))
        let to = API.queryString(Date(timeIntervalSince1970: r.upperBound))
        let data = try await API.raw("/car_data?session_key=\(session)&driver_number=\(driver)&date%3E=\(from)&date%3C=\(to)")
        let work = Task.detached(priority: .userInitiated) { try CarStream.parse(data) }
        return try await work.value
    }

    /// Dalle posizioni di un giro veloce: la stessa richiesta della telemetria, spesso già in memoria.
    static func outline(session: Int, laps: Data, circuit: ReplayCircuit?) async -> ReplayOutline? {
        for lap in fastLaps(laps) {
            guard let d = lap.driver_number, let q = API.window(lap),
                  let list: [LocSample] = try? await API.get("/location?session_key=\(session)&driver_number=\(d)&\(q)") else { continue }
            if Task.isCancelled { return nil }
            let points = list.sorted { $0.date < $1.date }.compactMap { s -> CarPoint? in
                guard let x = s.x, let y = s.y, x != 0 || y != 0 else { return nil }
                return CarPoint(x: x, y: y)
            }
            guard points.count > 50, let path = TrackPath(points) else { continue }
            return outline(path, circuit, id: session)
        }
        return nil
    }

    /// Il giro migliore di ognuno dei tre più veloci.
    private static func fastLaps(_ data: Data) -> [Lap] {
        guard let all = try? API.decoder().decode([Lap].self, from: data) else { return [] }
        let good = all.filter { $0.is_pit_out_lap != true && $0.lap_duration != nil && $0.date_start != nil && $0.driver_number != nil }
        let best = Dictionary(grouping: good) { $0.driver_number ?? 0 }
            .compactMap { $0.value.min { ($0.lap_duration ?? 0) < ($1.lap_duration ?? 0) } }
        return Array(best.sorted { ($0.lap_duration ?? 0) < ($1.lap_duration ?? 0) }.prefix(3))
    }

    private static func outline(_ path: TrackPath, _ circuit: ReplayCircuit?, id: Int) -> ReplayOutline {
        func at(_ c: OfficialCorner) -> CarPoint? {
            guard let x = c.trackPosition?.x, let y = c.trackPosition?.y else { return nil }
            return CarPoint(x: x, y: y)
        }
        let corners = (circuit?.corners ?? []).compactMap { c -> ReplayOutline.Corner? in
            guard let n = c.number, let p = at(c) else { return nil }
            return ReplayOutline.Corner(label: "\(n)\(c.letter ?? "")", at: p)
        }
        let marks = (circuit?.marshalSectors ?? []).compactMap { c -> (Int, Double)? in
            guard let n = c.number, let p = at(c), let f = path.fraction(p) else { return nil }
            return (n, f)
        }.sorted { $0.1 < $1.1 }
        var sectors: [Int: [CarPoint]] = [:]
        let line = path.points.compactMap { p in path.fraction(p).map { (p, $0) } }
        for (i, m) in marks.enumerated() where marks.count > 1 {
            sectors[m.0] = stretch(line, from: m.1, to: marks[(i + 1) % marks.count].1)
        }
        return ReplayOutline(id: id, points: path.points, corners: corners, sectors: sectors)
    }

    /// I punti della linea tra due frazioni del giro, anche a cavallo del traguardo.
    private static func stretch(_ line: [(CarPoint, Double)], from a: Double, to b: Double) -> [CarPoint] {
        if a <= b { return line.filter { $0.1 >= a && $0.1 <= b }.map { $0.0 } }
        return line.filter { $0.1 >= a }.map { $0.0 } + line.filter { $0.1 <= b }.map { $0.0 }
    }
}
