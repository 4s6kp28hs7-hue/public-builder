import Foundation

// MARK: - Posizioni in pista di tutti i piloti, a spezzoni

/// Unità di OpenF1: decimi di metro.
struct CarPoint: Equatable {
    let x: Double
    let y: Double
}

struct TrackChunk {
    fileprivate struct Track {
        var time: [Double] = []
        var x: [Double] = []
        var y: [Double] = []
    }

    let from: Double
    let to: Double
    fileprivate let cars: [Int: Track]

    /// Risposta di `location` per l'intervallo chiesto. Un elenco vuoto è uno spezzone senza dati, non un errore.
    static func openF1(_ data: Data, from: Double, to: Double) throws -> TrackChunk {
        var cars: [Int: Track] = [:]
        try FeedRows.read(data, ["driver_number", "date", "x", "y"]) { r in
            guard let d = r.int(0), let t = r.date(1), let x = r.number(2), let y = r.number(3) else { return }
            cars[d, default: Track()].time.append(t)
            cars[d]!.x.append(x)
            cars[d]!.y.append(y)
        }
        for (d, c) in cars where zip(c.time, c.time.dropFirst()).contains(where: { $0 > $1 }) {
            let order = c.time.indices.sorted { c.time[$0] < c.time[$1] }
            cars[d] = Track(time: order.map { c.time[$0] }, x: order.map { c.x[$0] }, y: order.map { c.y[$0] })
        }
        return TrackChunk(from: from, to: to, cars: cars)
    }
}

extension TrackChunk {
    /// Letture arrivate in diretta, divise negli spezzoni a cui appartengono. `to` è l'ultima lettura: lo spezzone non è finito.
    static func live(_ data: Data) throws -> [TrackChunk] {
        let all = try openF1(data, from: 0, to: 0).cars
        let size = TrackPositions.chunk
        var parts: [Double: [Int: Track]] = [:]
        for (d, c) in all {
            for i in c.time.indices {
                let from = (c.time[i] / size).rounded(.down) * size
                parts[from, default: [:]][d, default: Track()].time.append(c.time[i])
                parts[from]![d]!.x.append(c.x[i])
                parts[from]![d]!.y.append(c.y[i])
            }
        }
        return parts.keys.sorted().map { from in
            TrackChunk(from: from, to: parts[from]!.values.compactMap { $0.time.last }.max() ?? from, cars: parts[from]!)
        }
    }
}

struct TrackPositions {
    static let chunk = 300.0            // s: circa 3,3 MB e 25 mila righe con 22 piloti
    static let keep = 8                 // spezzoni in memoria (40 minuti, circa 5 MB)
    static let maxGap = 2.0             // s: oltre, il punto tra due letture sarebbe inventato
    static let ahead = 120.0            // s di sessione da avere pronti...
    static let aheadWall = 20.0         // ...e s veri, che a 30x sono 600 s di sessione

    private var chunks: [TrackChunk] = []

    /// Spezzoni da scaricare, allineati a multipli di 300 s: prima quello di `t`, poi i successivi.
    func missing(at t: Double, rate: Double) -> [ClosedRange<Double>] {
        guard t.isFinite else { return [] }
        let horizon = min(max(Self.ahead, max(rate, 0) * Self.aheadWall), Self.chunk * Double(Self.keep - 2))
        var out: [ClosedRange<Double>] = []
        var from = (t / Self.chunk).rounded(.down) * Self.chunk
        while from <= t + horizon {
            let to = from + Self.chunk
            if !chunks.contains(where: { $0.from <= from && $0.to >= to }) { out.append(from...to) }
            from = to
        }
        return out
    }

    func has(_ from: Double) -> Bool { chunks.contains { $0.from == from } }

    /// Uno spezzone con lo stesso inizio viene sostituito: durante la diretta il più recente è più lungo.
    mutating func add(_ c: TrackChunk) {
        chunks.removeAll { $0.from == c.from }
        chunks.append(c)
        chunks.sort { $0.from < $1.from }
    }

    /// In diretta: aggiunge letture a uno spezzone che c'è già, senza doppioni, anche se arrivano in ritardo.
    mutating func merge(_ c: TrackChunk) {
        guard let i = chunks.firstIndex(where: { $0.from == c.from }) else { return add(c) }
        var cars = chunks[i].cars
        for (d, new) in c.cars {
            guard let old = cars[d], let last = old.time.last, let first = new.time.first else {
                if !new.time.isEmpty { cars[d] = new }
                continue
            }
            if first > last {
                cars[d]!.time += new.time
                cars[d]!.x += new.x
                cars[d]!.y += new.y
                continue
            }
            let time = old.time + new.time, x = old.x + new.x, y = old.y + new.y
            var out = TrackChunk.Track()
            for k in time.indices.sorted(by: { (time[$0], $0) < (time[$1], $1) }) where time[k] != out.time.last {
                out.time.append(time[k])
                out.x.append(x[k])
                out.y.append(y[k])
            }
            cars[d] = out
        }
        chunks[i] = TrackChunk(from: c.from, to: max(chunks[i].to, c.to), cars: cars)
    }

    mutating func keep(near t: Double) {
        guard chunks.count > Self.keep else { return }
        func distance(_ c: TrackChunk) -> Double { max(c.from - t, t - c.to, 0) }
        // I due più recenti restano: in diretta ricevono ancora letture, e buttati via rinascerebbero con un buco
        let last = chunks.suffix(2)
        chunks = Array(chunks.dropLast(2).sorted { distance($0) < distance($1) }.prefix(Self.keep - 2)).sorted { $0.from < $1.from } + last
    }

    /// Interpolato tra le due letture vicine, anche a cavallo di due spezzoni.
    /// Dopo l'ultima lettura disponibile resta fermo lì per 2 s al massimo, poi nil. (0,0) è "nessuna lettura".
    func point(_ driver: Int, at t: Double) -> CarPoint? {
        var before: (time: Double, x: Double, y: Double)?
        var after: (time: Double, x: Double, y: Double)?
        for c in chunks where c.from <= t + Self.maxGap && c.to >= t - Self.maxGap {
            guard let car = c.cars[driver] else { continue }
            let n = Search.count(car.time, upTo: t)
            if n > 0, car.time[n - 1] > before?.time ?? -.infinity {
                before = (car.time[n - 1], car.x[n - 1], car.y[n - 1])
            }
            if n < car.time.count, car.time[n] < after?.time ?? .infinity {
                after = (car.time[n], car.x[n], car.y[n])
            }
        }
        guard let a = before, t - a.time <= Self.maxGap, a.x != 0 || a.y != 0 else { return nil }
        guard let b = after else { return CarPoint(x: a.x, y: a.y) }
        if a.time == t { return CarPoint(x: a.x, y: a.y) }
        guard b.time - a.time <= Self.maxGap, b.x != 0 || b.y != 0 else { return nil }
        let f = (t - a.time) / (b.time - a.time)
        return CarPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}

enum Search {
    /// Quanti elementi sono <= t in un elenco crescente.
    static func count(_ xs: [Double], upTo t: Double) -> Int { count(xs.count, upTo: t) { xs[$0] } }

    static func count(_ n: Int, upTo t: Double, _ at: (Int) -> Double) -> Int {
        var lo = 0
        var hi = n
        while lo < hi {
            let mid = (lo + hi) / 2
            if at(mid) <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
