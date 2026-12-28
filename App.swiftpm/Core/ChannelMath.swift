import Foundation

// MARK: - Calcoli sui canali di un giro

enum ChannelMath {
    /// Accelerazione longitudinale in g dalla velocità (km/h) nel tempo (s): pendenza su una finestra di ±`half` s.
    /// Stima: la velocità arriva circa 4 volte al secondo, quindi i picchi in frenata sono smussati.
    static func acceleration(speed: [Double], time: [Double], half: Double = 0.25) -> [Double] {
        let n = min(speed.count, time.count)
        guard n > 1 else { return Array(repeating: 0, count: n) }
        var a = 0, b = 0
        return (0..<n).map { i in
            while time[i] - time[a] > half { a += 1 }
            b = max(b, i)
            while b < n - 1 && time[b] - time[i] < half { b += 1 }
            let lo = a == i ? max(i - 1, 0) : a
            let dt = time[b] - time[lo]
            return dt > 0 ? (speed[b] - speed[lo]) / 3.6 / dt / 9.80665 : 0
        }
    }

    /// Quota di tempo (%) passata in ogni fascia di valori: somma 100.
    static func histogram(_ values: [Double], time: [Double], range: ClosedRange<Double>, bins: Int, skip: [Bool] = []) -> [Double] {
        let n = min(values.count, time.count)
        guard n > 1, bins > 0, range.upperBound > range.lowerBound else { return [] }
        var out = [Double](repeating: 0, count: bins)
        let width = (range.upperBound - range.lowerBound) / Double(bins)
        var total = 0.0
        for i in 0..<(n - 1) {
            let dt = time[i + 1] - time[i]
            guard dt > 0, !(i < skip.count && skip[i]) else { continue }       // skip: nessuna lettura
            let k = Int(((values[i] - range.lowerBound) / width).rounded(.down))
            out[min(max(k, 0), bins - 1)] += dt
            total += dt
        }
        return total > 0 ? out.map { $0 / total * 100 } : out
    }

    struct Section: Equatable {
        let time: Double                // s
        let minSpeed: Double            // km/h
        let maxSpeed: Double
        let meanSpeed: Double           // sul tempo
        let fullThrottle: Double        // % del tempo
        let braking: Double             // % del tempo
    }

    /// Riassunto di un tratto del giro, tra due indici della griglia.
    static func section(_ r: ClosedRange<Int>, time: [Double], speed: [Double], throttle: [Double], brake: [Double],
                        full: Double) -> Section? {
        guard r.lowerBound >= 0, r.upperBound < time.count, r.lowerBound < r.upperBound,
              speed.count == time.count, throttle.count == time.count, brake.count == time.count else { return nil }
        let total = time[r.upperBound] - time[r.lowerBound]
        guard total > 0 else { return nil }
        var mean = 0.0, wide = 0.0, brk = 0.0
        for i in r.lowerBound..<r.upperBound {
            let dt = max(time[i + 1] - time[i], 0)
            mean += (speed[i] + speed[i + 1]) / 2 * dt
            if throttle[i] >= full { wide += dt }
            if brake[i] > 0 { brk += dt }
        }
        return Section(time: total, minSpeed: speed[r].min() ?? 0, maxSpeed: speed[r].max() ?? 0, meanSpeed: mean / total,
                       fullThrottle: wide / total * 100, braking: brk / total * 100)
    }
}
