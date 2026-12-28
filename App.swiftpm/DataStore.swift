import Foundation
import CryptoKit

// MARK: - Dati di OpenF1: rete, limiti di richiesta, memoria e disco
// Quanto vale una risposta salvata lo decide Core/CachePolicy.swift.

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Fa aspettare le richieste a OpenF1 quanto basta per restare nei limiti gratuiti.
actor OpenF1Pacer {
    static let shared = OpenF1Pacer()
    private var budget = RequestBudget.openF1Free
    private var paid = false
    private var queue: [Int] = []
    private var last = 0

    /// Solo il primo della fila prenota: chi rinuncia mentre aspetta non consuma richieste.
    func wait(paid now: Bool) async throws {
        if now != paid { paid = now; budget.change(to: now ? .openF1Paid : .openF1Free) }
        last += 1
        let ticket = last
        queue.append(ticket)
        defer { queue.removeAll { $0 == ticket } }
        while queue.first != ticket { try await Task.sleep(nanoseconds: 40_000_000) }
        let now = ProcessInfo.processInfo.systemUptime
        let at = budget.reserve(now: now)
        if at > now { try await Task.sleep(nanoseconds: UInt64((at - now) * 1_000_000_000)) }
    }
}

/// Quando sono finite le sessioni aperte: serve a sapere se i loro dati sono definitivi.
final class SessionEnds: @unchecked Sendable {
    static let shared = SessionEnds()
    private let lock = NSLock()
    private var ends: [Int: Date] = [:]

    func set(_ date: Date?, session: Int) {
        lock.lock()
        defer { lock.unlock() }
        ends[session] = date
    }

    func end(of session: Int) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return ends[session]
    }
}

actor DataStore {
    static let shared = DataStore()

    private struct Entry {
        let data: Data
        let at: Date
        var isEmpty: Bool { data.count <= 2 }       // "[]"
    }

    private struct Running {
        let id: Int
        let task: Task<Data, Error>
        var waiting: Int                            // viste che aspettano: a zero si annulla
    }

    private static let maxDisk = 500_000_000        // byte
    private static let maxMemory = 80               // risposte
    private var memory: [String: Entry] = [:]
    private var inFlight: [String: Running] = [:]
    private var lastRun = 0
    private let folder: URL

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        // Con il finto OpenF1 una cartella a parte, vuota a ogni avvio: le copie vere farebbero sembrare finita la sessione
        folder = caches.appendingPathComponent(OpenF1Host.test == nil ? "openf1" : "openf1-test", isDirectory: true)
        if OpenF1Host.test != nil { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Accetta un percorso OpenF1 ("/laps?…") oppure un URL completo.
    /// `fresh`: in diretta una copia di un minuto fa è già vecchia.
    func data(_ path: String, fresh: Bool = false) async throws -> Data {
        let old = memory[path] ?? read(path)
        if !fresh, let old, isFresh(old, path) {
            remember(path, old)
            return old.data
        }
        // Due viste che chiedono la stessa cosa insieme aspettano la stessa richiesta
        let running: Running
        if var r = inFlight[path] {
            r.waiting += 1
            inFlight[path] = r
            running = r
        } else {
            lastRun += 1
            let id = lastRun
            let task = Task<Data, Error> { try await self.fetch(path, id: id, old: fresh ? nil : old) }
            running = Running(id: id, task: task, waiting: 1)
            inFlight[path] = running
        }
        return try await withTaskCancellationHandler {
            try await running.task.value
        } onCancel: {
            Task { await self.leave(path, id: running.id) }
        }
    }

    /// `old`: la copia da usare se la rete non risponde. In diretta è nil: passerebbe per nuova e cancellerebbe dati buoni.
    private func fetch(_ path: String, id: Int, old: Entry?) async throws -> Data {
        defer { if inFlight[path]?.id == id { inFlight[path] = nil } }
        do {
            let new = Entry(data: try await Self.download(path), at: Date())
            // Una risposta vuota passeggera non cancella una copia buona
            if new.isEmpty, let old, !old.isEmpty { return old.data }
            remember(path, new)
            write(path, new)
            return new.data
        } catch {
            // Senza rete vale quello che c'era già
            if !Task.isCancelled, let old, !old.isEmpty { return old.data }
            throw error
        }
    }

    private func leave(_ path: String, id: Int) {
        guard var r = inFlight[path], r.id == id else { return }
        r.waiting -= 1
        if r.waiting <= 0 {
            r.task.cancel()
            inFlight[path] = nil
        } else {
            inFlight[path] = r
        }
    }

    /// Tiene il disco sotto il limite: toglie i file scaricati da più tempo.
    func trim() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        var list: [(url: URL, date: Date, size: Int)] = []
        for f in files {
            guard let v = try? f.resourceValues(forKeys: Set(keys)) else { continue }
            list.append((f, v.contentModificationDate ?? .distantPast, v.fileSize ?? 0))
        }
        var total = list.reduce(0) { $0 + $1.size }
        for f in list.sorted(by: { $0.date < $1.date }) where total > Self.maxDisk {
            try? FileManager.default.removeItem(at: f.url)
            total -= f.size
        }
    }

    private func remember(_ path: String, _ e: Entry) {
        // Distacchi e posizioni pesano 3 MB l'uno: solo su disco, l'iPad ne ha 4 GB in tutto
        guard e.data.count < 1_000_000 else {
            memory[path] = nil
            return
        }
        if memory.count >= Self.maxMemory { memory.removeAll() }
        memory[path] = e
    }

    private func file(_ path: String) -> URL {
        let hash = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(hash + ".json")
    }

    private func read(_ path: String) -> Entry? {
        let url = file(path)
        guard let data = try? Data(contentsOf: url),
              let v = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
              let at = v.contentModificationDate else { return nil }
        return Entry(data: data, at: at)
    }

    private func write(_ path: String, _ e: Entry) {
        try? e.data.write(to: file(path), options: .atomic)
    }

    private func isFresh(_ e: Entry, _ path: String) -> Bool {
        let isCircuit = path.hasPrefix("http")
        let isCatalog = isCircuit || path.contains("?year=")
        let year = isCircuit ? path.split(separator: "/").last.flatMap { Int($0) } : Self.number("year=", in: path)
        let session = Self.number("session_key=", in: path)
        return CachePolicy.isFresh(fetchedAt: e.at, now: Date(), isEmpty: e.isEmpty, isCatalog: isCatalog,
                                   year: year, sessionEnd: session.flatMap { SessionEnds.shared.end(of: $0) })
    }

    private static func number(_ key: String, in path: String) -> Int? {
        guard let r = path.range(of: key) else { return nil }
        return Int(path[r.upperBound...].prefix { $0.isNumber })
    }

    private static func download(_ path: String) async throws -> Data {
        let isOpenF1 = !path.hasPrefix("http")
        guard let url = URL(string: isOpenF1 ? API.base + path : path) else { throw URLError(.badURL) }
        var attempt = 0
        var renewed = false
        while true {
            var request = URLRequest(url: url)
            var token: String?
            if isOpenF1 {
                // Senza token lo storico si scarica lo stesso, fuori dalle sessioni
                token = try? await OpenF1Account.shared.bearer(patient: false)
                if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
                try await OpenF1Pacer.shared.wait(paid: token != nil)
            }
            // Con il token: niente cache su disco, dove finirebbe anche l'intestazione, e nessun rimando altrove
            let (data, response) = token == nil ? try await URLSession.shared.data(for: request)
                : try await OpenF1Host.session.data(for: request, delegate: AIClient.still)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
            switch code {
            case 200:
                guard (try? JSONSerialization.jsonObject(with: data)) != nil else {
                    throw APIError(message: "The server response could not be read.")
                }
                return data
            case 404:                                   // OpenF1 risponde così quando non ha righe
                return Data("[]".utf8)
            case 429 where attempt < 4:
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(1_200_000_000 * Double(attempt)))
            case 429:
                throw APIError(message: "Too many requests to OpenF1: try again in a few seconds.")
            case 401 where token != nil && !renewed:
                renewed = true
                await OpenF1Account.shared.drop(token ?? "")
            case 401:
                throw APIError(message: "Session in progress: OpenF1 requires an account for real-time data.")
            default:
                throw APIError(message: "Server error (\(code)).")
            }
        }
    }
}

enum API {
    static let base = OpenF1Host.rest

    static func decoder() -> JSONDecoder {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let date = withFraction.date(from: s) ?? plain.date(from: s) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: dec.codingPath, debugDescription: "Invalid date: \(s)"))
        }
        return d
    }

    static func queryString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return f.string(from: date)
    }

    /// Finestra temporale di un giro, come parametri di query
    static func window(_ lap: Lap) -> String? {
        guard let s = lap.date_start, let d = lap.lap_duration else { return nil }
        return "date%3E=\(queryString(s))&date%3C\(queryString(s.addingTimeInterval(d)))"
    }

    static func raw(_ path: String, fresh: Bool = false) async throws -> Data {
        let data = try await DataStore.shared.data(path, fresh: fresh)
        try Task.checkCancellation()
        return data
    }

    /// Meteo della sessione, senza gli zeri di un sensore staccato.
    static func weather(_ session: Int) async throws -> [Weather] {
        let list: [Weather] = try await get("/weather?session_key=\(session)")
        let sorted: [Weather] = list.sorted { $0.date < $1.date }
        let track: [Double?] = SensorGaps.temperature(sorted.map { $0.track_temperature })
        let air: [Double?] = SensorGaps.temperature(sorted.map { $0.air_temperature })
        return sorted.indices.map { i in
            let w: Weather = sorted[i]
            return Weather(date: w.date, air_temperature: air[i], track_temperature: track[i], humidity: w.humidity, pressure: w.pressure,
                           rainfall: w.rainfall, wind_direction: w.wind_direction, wind_speed: w.wind_speed)
        }
    }

    static func get<T: Decodable>(_ path: String) async throws -> [T] {
        try decoder().decode([T].self, from: try await raw(path))
    }
}
