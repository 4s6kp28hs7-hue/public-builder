import Foundation

// MARK: - Spinta a gas pieno: quanto accelera l'auto a ogni velocità
// È la spinta NETTA: motore meno resistenza dell'aria, salite, vento e scia. Non è la potenza del motore.
// I dati arrivano a circa 4 campioni al secondo, con velocità intere: la derivata si fa su una finestra di un secondo.
// Prova su due giri per pilota ad Abu Dhabi, Monza e Las Vegas 2026: la differenza tra piloti è da 1 a 4,5 volte il rumore,
// quindi una differenza piccola in una sola fascia non dimostra niente.

struct PowerCurve: Equatable {
    struct Band: Equatable {
        let speed: Double           // km/h, centro della fascia
        let seconds: Double         // tempo passato qui a gas pieno
        let low: Double             // g: un quarto del tempo sta sotto
        let median: Double          // g
        let high: Double            // g: un quarto del tempo sta sopra

        /// Potenza netta per chilo, kW/kg: velocità per accelerazione.
        func power(_ g: Double) -> Double { speed / 3.6 * g * 9.80665 / 1000 }
    }

    let bands: [Band]

    static let half = 0.5           // s: mezza finestra della derivata
    static let step = 20.0          // km/h
    static let leastSeconds = 0.6   // sotto, la fascia non si mostra

    static func compute(time: [Double], speed: [Double], throttle: [Double], brake: [Double], full: Double = 98) -> PowerCurve {
        let n = min(time.count, speed.count, throttle.count, brake.count)
        guard n > 2 else { return PowerCurve(bands: []) }
        // Tutta la finestra della derivata deve essere a gas pieno: altrimenti ci entrano frenate e uscite di curva
        var bad = [Int](repeating: 0, count: n + 1)
        for i in 0..<n { bad[i + 1] = bad[i] + (throttle[i] < full || brake[i] > 0 ? 1 : 0) }
        var groups: [Int: [(g: Double, dt: Double)]] = [:]
        var a = 0, b = 0
        for i in 0..<(n - 1) {
            while time[i] - time[a] > half { a += 1 }
            b = max(b, i)
            while b < n - 1 && time[b] - time[i] < half { b += 1 }
            guard time[i] - time[0] >= half, time[b] - time[i] >= half, bad[b + 1] == bad[a], time[b] - time[a] > half else { continue }
            let g = slope(time, speed, a...b) / 3.6 / 9.80665
            let dt = time[i + 1] - time[i]
            if dt > 0 { groups[Int(speed[i] / step), default: []].append((g, dt)) }
        }
        let bands = groups.keys.sorted().compactMap { k -> Band? in
            let list = (groups[k] ?? []).sorted { $0.g < $1.g }
            let total = list.reduce(0) { $0 + $1.dt }
            guard total >= leastSeconds else { return nil }
            func at(_ q: Double) -> Double {
                var sum = 0.0
                for x in list {
                    sum += x.dt
                    if sum >= q * total { return x.g }
                }
                return list[list.count - 1].g
            }
            return Band(speed: (Double(k) + 0.5) * step, seconds: total, low: at(0.25), median: at(0.5), high: at(0.75))
        }
        return PowerCurve(bands: bands)
    }

    /// Pendenza della retta migliore, km/h al secondo.
    private static func slope(_ t: [Double], _ v: [Double], _ r: ClosedRange<Int>) -> Double {
        let n = Double(r.count)
        let mt = r.reduce(0) { $0 + t[$1] } / n, mv = r.reduce(0) { $0 + v[$1] } / n
        var up = 0.0, down = 0.0
        for i in r {
            up += (t[i] - mt) * (v[i] - mv)
            down += (t[i] - mt) * (t[i] - mt)
        }
        return down > 0 ? up / down : 0
    }
}
