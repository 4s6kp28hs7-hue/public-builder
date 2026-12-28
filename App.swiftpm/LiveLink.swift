import Foundation

// MARK: - Collegamento in diretta: WebSocket, messaggi, ciò che è già successo
// Il collegamento parte prima dello scaricamento, così tra i due non si perde nulla. Se cade si ricomincia da capo:
// token nuovo, iscrizione, e di nuovo REST per il buco.

actor LiveLink {
    struct Update {
        var log: ReplayLoad.Loaded?                 // solo se è cambiato qualcosa
        var chunks: [TrackChunk] = []
        var cars: [Int: [CarMoment]] = [:]
        var delay = LiveDelay()
        var connected = false
        var since: Double?                          // da quando le posizioni arrivano senza buchi
        var problem: String?
    }

    static let topics = ["drivers", "laps", "stints", "pit", "position", "intervals", "race_control", "weather", "team_radio", "overtakes", "location", "car_data"]
    private static let keepAlive = 30               // s

    private let session: Session
    private let isRace: Bool
    private let year: Int
    private var feed: LiveFeed
    private var delay = LiveDelay()
    private var carDrops: [Data] = []
    private var drops: [Data] = []                  // posizioni arrivate e non ancora consegnate
    private var connected = false
    private var since: Double?
    private var problem: String?
    private var missing: Set<String> = []
    private var circuit: ReplayCircuit?
    private var filled = false
    private var built = -1
    private var builtAt = 0.0
    private var heard = 0.0                         // ultimo pacchetto, risposte ai ping comprese
    private var socket: URLSessionWebSocketTask?
    private var work: Task<Void, Never>?

    init(_ session: Session, isRace: Bool, year: Int) {
        self.session = session
        self.isRace = isRace
        self.year = year
        feed = LiveFeed(session: session.session_key)
    }

    func start() {
        guard work == nil else { return }
        work = Task { await self.run() }
    }

    func stop() {
        work?.cancel()
        work = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        connected = false
    }

    // MARK: Che cosa c'è di nuovo

    /// Chiamata due volte al secondo. Il registro si rifà tutto: 33 mila eventi in decine di millisecondi.
    func take() -> Update {
        var u = Update(delay: delay, connected: connected, since: since, problem: problem)
        if let d = Self.join(&drops) { u.chunks = (try? TrackChunk.live(d)) ?? [] }
        if let d = Self.join(&carDrops) { u.cars = (try? CarStream.parse(d)) ?? [:] }
        if filled, feed.version != built, Self.now - builtAt >= 1 {
            (built, builtAt) = (feed.version, Self.now)
            do { u.log = try build() } catch { problem = "Live data could not be read." }
        }
        return u
    }

    private func build() throws -> ReplayLoad.Loaded {
        let list = (feed.json("drivers")).flatMap { try? API.decoder().decode([Driver].self, from: $0) } ?? []
        let laps = feed.json("laps") ?? Data("[]".utf8)
        let files = OpenF1Files(isRace: isRace, drivers: list.map { $0.driver_number }, laps: laps, position: feed.json("position"),
                                intervals: isRace ? feed.json("intervals") : nil, pit: feed.json("pit"), stints: feed.json("stints"),
                                raceControl: feed.json("race_control"), weather: feed.json("weather"), radio: feed.json("team_radio"),
                                overtakes: isRace ? feed.json("overtakes") : nil, now: Self.now)
        return try ReplayLoad.prepare(files, list, laps: laps, circuit: circuit, missing: missing.sorted())
    }

    private static func join(_ drops: inout [Data]) -> Data? {
        guard !drops.isEmpty else { return nil }
        var text = Data([91])
        for d in drops {
            if text.count > 1 { text.append(44) }
            text.append(d)
        }
        text.append(93)
        drops = []
        return text
    }

    // MARK: Rete

    private func run() async {
        var failures = 0
        while !Task.isCancelled {
            let began = Self.now
            do {
                try await listen()
            } catch {
                if Task.isCancelled { break }
                problem = (error as? APIError)?.message ?? (error as? FeedError)?.text ?? "Live connection lost."
            }
            connected = false
            since = nil
            socket?.cancel(with: .goingAway, reason: nil)
            socket = nil
            failures = Self.now - began > 60 ? 0 : failures + 1
            let pause = min(30, pow(2, Double(failures)))
            try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
        }
    }

    private func listen() async throws {
        guard let token = try await OpenF1Account.shared.bearer() else { throw APIError(message: OpenF1Account.isSet ? OpenF1Account.wrong : "Live data needs an OpenF1 account.") }
        try Task.checkCancellation()                        // chiusa mentre si aspettava il token
        guard let url = URL(string: OpenF1Host.socket) else { throw URLError(.badURL) }
        let ws = OpenF1Host.session.webSocketTask(with: url, protocols: ["mqtt"])
        ws.maximumMessageSize = MQTT.Reader.maxSize
        socket = ws
        ws.resume()
        // Fino alla risposta all'iscrizione non deve restare appeso
        let patience = Task { try await Task.sleep(nanoseconds: 20_000_000_000); ws.cancel(with: .goingAway, reason: nil) }
        defer { patience.cancel() }
        let client = "flowvis-" + UUID().uuidString.prefix(12).lowercased()
        try await ws.send(.data(MQTT.connect(client: client, user: "flowvis", password: token, keepAlive: Self.keepAlive * 2)))
        var reader = MQTT.Reader()
        var pulse: Task<Void, Error>?
        var fill: Task<Void, Never>?
        defer {
            pulse?.cancel()
            fill?.cancel()
        }
        while true {
            try Task.checkCancellation()
            let packets: [MQTT.Packet]
            switch try await ws.receive() {
            case .data(let d): packets = try reader.read(d)
            case .string(let s): packets = try reader.read(Data(s.utf8))
            @unknown default: packets = []
            }
            let now = Self.now
            heard = now
            for p in packets {
                switch p {
                case .connected(let code):
                    guard code == 0 else {
                        await OpenF1Account.shared.drop(token)
                        throw APIError(message: MQTT.refusal(code))
                    }
                    try await ws.send(.data(MQTT.subscribe(id: 1, topics: Self.topics.map { "v1/" + $0 })))
                case .subscribed(_, let granted):
                    guard !granted.allSatisfy({ $0 > 2 }) else { throw APIError(message: "OpenF1 refused the live topics.") }
                    patience.cancel()
                    connected = true
                    problem = nil
                    since = now
                    pulse = Task {
                        // Una rete cambiata non chiude il collegamento: se nessuno risponde lo si chiude da qui
                        defer { ws.cancel(with: .goingAway, reason: nil) }
                        while true {
                            try await Task.sleep(nanoseconds: UInt64(Self.keepAlive) * 1_000_000_000)
                            guard Self.now - self.heard < Double(Self.keepAlive) * 2.5 else { return }
                            try await ws.send(.data(MQTT.ping))
                        }
                    }
                    fill = Task { await self.fillGap() }
                case .message(let topic, let payload, let ack):
                    if let ack { try await ws.send(.data(MQTT.ack(ack))) }
                    receive(topic, payload, now)
                default: break
                }
            }
        }
    }

    private func receive(_ topic: String, _ payload: Data, _ now: Double) {
        let name = topic.split(separator: "/").last.map(String.init) ?? topic
        guard name == "location" || name == "car_data" else {
            // Un messaggio illeggibile non ferma la diretta: la riga torna con la prossima riconnessione
            try? feed.receive(name, payload, at: now)
            return
        }
        var mine = false
        try? FeedRows.read(LiveFeed.list(payload), ["session_key", "date"]) { r in
            guard r.int(0) ?? session.session_key == session.session_key, let t = r.date(1) else { return }
            mine = true
            if name == "location" { delay.add(date: t, arrived: now) }
        }
        guard mine, let first = payload.first(where: { $0 > 32 }) else { return }
        // Un elenco si consegna senza parentesi: si riuniscono dopo
        let rows: Data
        if first == 123 {
            rows = payload
        } else if let a = payload.firstIndex(of: 91), let b = payload.lastIndex(of: 93), a + 1 < b {
            rows = Data(payload[(a + 1)..<b])
        } else { return }
        if name == "location" { drops.append(rows) } else { carDrops.append(rows) }
        // Difesa: se nessuno le ritira non devono riempire la memoria
        if drops.count > 50_000 { drops.removeFirst(25_000) }
        if carDrops.count > 50_000 { carDrops.removeFirst(25_000) }
    }

    /// Ciò che è successo prima del collegamento, o durante un'interruzione.
    private func fillGap() async {
        let key = "?session_key=\(session.session_key)"
        if circuit == nil { circuit = await ReplayLoad.loadCircuit(session.circuit_key, year) }
        var left = ["drivers", "laps", "position", "stints", "race_control", "pit", "weather", "team_radio"] + (isRace ? ["intervals", "overtakes"] : [])
        for round in 0..<4 {
            var failed: [String] = []
            for c in left {
                if Task.isCancelled { return }
                let asked = Self.now
                do {
                    let d = try await API.raw("/" + c + key, fresh: true)
                    try feed.fill(c, d, asked: asked)
                } catch {
                    failed.append(c)
                }
            }
            left = failed
            missing = Set(failed.map { Self.names[$0] ?? $0 })
            filled = true
            built = -1
            if left.isEmpty { return }
            try? await Task.sleep(nanoseconds: UInt64(10 * (round + 1)) * 1_000_000_000)
        }
    }

    private static let names = ["position": "positions", "intervals": "gaps", "pit": "pit stops", "stints": "tyres", "race_control": "race control",
                                "team_radio": "team radio"]
    private static var now: Double { Date().timeIntervalSince1970 }
}
