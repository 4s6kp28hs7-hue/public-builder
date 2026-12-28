import Foundation

// MARK: - Telemetria istante per istante, per replay e diretta
// Circa 4 letture al secondo per auto. A pezzi, in qualsiasi ordine, anche doppi: dal REST o dai messaggi.

/// 16 byte: in diretta arrivano tutte le auto, 800 mila letture in una gara.
struct CarMoment: Equatable {
    let time: Double
    private let v, r: Int16             // -1: nessuna lettura
    private let g, t, b: Int8

    init(time: Double, speed: Double?, throttle: Double?, brake: Double?, gear: Int?, rpm: Double?) {
        self.time = time
        v = Int16(speed ?? -1)
        r = Int16(min(rpm ?? -1, 30_000))
        g = Int8(gear ?? -1)
        t = Int8(throttle ?? -1)
        b = Int8(brake ?? -1)
    }

    var speed: Double? { v < 0 ? nil : Double(v) }              // km/h
    var throttle: Double? { t < 0 ? nil : Double(t) }           // %
    var brake: Double? { b < 0 ? nil : Double(b) }              // %: di fatto 0 o 100
    var gear: Int? { g < 0 ? nil : Int(g) }
    var rpm: Double? { r < 0 ? nil : Double(r) }
}

struct CarStream {
    static let maxGap = 1.5             // s: oltre, tra due letture c'è un vuoto e non si traccia

    private var cars: [Int: [CarMoment]] = [:]

    static func parse(_ data: Data) throws -> [Int: [CarMoment]] {
        var out: [Int: [CarMoment]] = [:]
        try FeedRows.read(data, ["driver_number", "date", "speed", "throttle", "brake", "n_gear", "rpm"]) { r in
            guard let d = r.int(0), let t = r.date(1) else { return }
            let gas = r.number(3), pedal = r.number(4)
            // Tutti e due i pedali fuori scala: la centralina tace e velocità, marcia e giri sono gli ultimi buoni ripetuti (Core/LapPath.swift)
            let silent = gas != nil && pedal != nil && CarReading.throttle(gas) == nil && CarReading.brake(pedal) == nil
            out[d, default: []].append(CarMoment(time: t, speed: silent ? nil : CarReading.speed(r.number(2)), throttle: CarReading.throttle(gas),
                                                 brake: CarReading.brake(pedal), gear: silent ? nil : r.int(5).flatMap { (0...8).contains($0) ? $0 : nil },
                                                 rpm: silent ? nil : r.positive(6)))
        }
        return out
    }

    mutating func merge(_ new: [Int: [CarMoment]]) {
        for (d, list) in new where !list.isEmpty {
            let list = zip(list, list.dropFirst()).contains { $0.time > $1.time } ? list.sorted { $0.time < $1.time } : list
            guard let last = cars[d]?.last, let first = list.first else {
                cars[d] = list
                continue
            }
            if first.time > last.time {
                cars[d]!.append(contentsOf: list)
                continue
            }
            var out: [CarMoment] = []
            for s in (cars[d]! + list).enumerated().sorted(by: { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }).map(\.element)
            where s.time != out.last?.time { out.append(s) }
            cars[d] = out
        }
    }

    /// Letture con from <= time <= to.
    func samples(_ driver: Int, from: Double, to: Double) -> ArraySlice<CarMoment> {
        guard let list = cars[driver] else { return [] }
        let a = Search.count(list.count, upTo: from.nextDown) { list[$0].time }
        let b = Search.count(list.count, upTo: to) { list[$0].time }
        return list[a..<max(a, b)]
    }

    /// L'ultima lettura fino a `t`; nil se è vecchia.
    func reading(_ driver: Int, at t: Double) -> CarMoment? {
        samples(driver, from: t - Self.maxGap, to: t).last
    }
}
