import Foundation

// MARK: - Energia 2026: dove l'auto smette di spingere
// I canali di batteria e MGU-K non sono pubblici: si vedono solo gli effetti sulla velocità.
//   clipping: gas a fondo, niente freno, ma la velocità cala
//   lift and coast: gas chiuso prima della frenata
// Sono INDIZI: anche una salita, il vento o una curva in pieno fanno calare la velocità. Per questo
// gli eventi in curva sono marcati e l'interfaccia deve dire "probabile", mai "certo".

struct EnergySample {
    let time: Double            // s
    let distance: Double        // m
    let speed: Double           // km/h
    let throttle: Double?       // %, nil = nessuna lettura
    let brake: Double?
}

struct EnergyEvent: Equatable {
    enum Kind: Equatable { case clipping, liftAndCoast }
    let kind: Kind
    let start: Double           // m
    let end: Double             // m
    let duration: Double        // s
    let speedLost: Double       // km/h
    let inCorner: Bool          // tocca una curva: indizio più debole
}

enum EnergyAnalysis {
    struct Limits {
        var fullThrottle = 98.0
        var closedThrottle = 5.0
        var minSpeed = 200.0            // km/h: sotto non è una fase di fine rettilineo
        var clippingDrop = 5.0          // km/h: sopra il rumore dei dati, che sono interi
        var minDuration = 0.5           // s, lift and coast: almeno due campioni a 3,7 Hz
        var minClipping = 1.2           // s: più corto non si distingue dall'inizio della staccata
        var brakeLead = 0.35            // s prima di lasciare il gas o frenare: la velocità cala già, i pedali arrivano dopo
    }

    static func events(_ s: [EnergySample], corners: [ClosedRange<Double>] = [],
                       limits: Limits = Limits()) -> [EnergyEvent] {
        var out: [EnergyEvent] = []

        func add(_ kind: EnergyEvent.Kind, _ a: Int, _ b: Int) {
            let duration = s[b].time - s[a].time
            guard duration >= (kind == .clipping ? limits.minClipping : limits.minDuration) else { return }
            let range = s[a].distance...max(s[a].distance, s[b].distance)
            out.append(EnergyEvent(kind: kind, start: range.lowerBound, end: range.upperBound, duration: duration,
                                   speedLost: s[a].speed - s[b].speed,
                                   inCorner: corners.contains { $0.overlaps(range) }))
        }

        // Clipping: in ogni tratto a gas pieno, dal picco di velocità al punto più lento che lo segue
        for r in runs(s, where: { ($0.throttle ?? -1) >= limits.fullThrottle && $0.brake == 0 }) {
            var peak = r.lowerBound
            var best: (a: Int, b: Int, drop: Double)?
            let next = r.upperBound + 1
            for i in r {
                if next < s.count, s[next].time - s[i].time < limits.brakeLead { break }
                if s[i].speed >= s[peak].speed { peak = i }
                let drop = s[peak].speed - s[i].speed
                if drop > (best?.drop ?? 0) { best = (peak, i, drop) }
            }
            if let b = best, b.drop >= limits.clippingDrop, s[b.a].speed >= limits.minSpeed {
                add(.clipping, b.a, b.b)
            }
        }

        // Lift and coast: gas chiuso da una velocità alta, e subito dopo il freno
        for r in runs(s, where: { t in t.throttle.map { $0 <= limits.closedThrottle } == true && t.brake == 0 }) {
            let next = r.upperBound + 1
            guard next < s.count, s[next].time - s[next - 1].time <= LapPath.maxGap, (s[next].brake ?? 0) > 0, s[r.lowerBound].speed >= limits.minSpeed else { continue }
            add(.liftAndCoast, r.lowerBound, next)
        }
        return out.sorted { $0.start < $1.start }
    }

    /// Gli intervalli di campioni consecutivi che rispettano la condizione.
    private static func runs(_ s: [EnergySample], where ok: (EnergySample) -> Bool) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        var start: Int?
        for i in s.indices {
            if let a = start, s[i].time - s[i - 1].time > LapPath.maxGap {       // in mezzo non si sa che cosa è successo
                out.append(a...(i - 1))
                start = nil
            }
            if ok(s[i]) {
                if start == nil { start = i }
            } else if let a = start {
                out.append(a...(i - 1))
                start = nil
            }
        }
        if let a = start { out.append(a...(s.count - 1)) }
        return out
    }
}
