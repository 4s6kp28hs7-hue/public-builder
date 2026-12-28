import Foundation

// MARK: - Dal giro campionato alla distanza, con i vuoti dichiarati
// Quando la centralina non risponde il feed manda gas e freno a 104 e RIPETE l'ultima velocità. Integrata, quella velocità finta
// allunga il giro e inventa distacchi: a Suzuka 2026 capita per più di un secondo in 48 giri veloci su 99, a Monza in 15 su 89.
// I campioni congelati si tolgono. Nel vuoto la strada fatta viene dalle posizioni in pista; i canali restano senza valore.

enum LapPath {
    static let maxGap = 1.2                 // s senza letture: oltre è un vuoto (di norma sono 0,27, a volte 0,96)

    struct Node {
        let time: Double                    // s dall'inizio del giro
        let distance: Double                // m
        let speed: Double                   // km/h
        let sample: Int                     // il campione da cui vengono gli altri canali
    }

    struct Position {
        let time: Double
        let x: Double, y: Double            // decimi di metro
    }

    struct Result {
        var nodes: [Node] = []
        var holes: [ClosedRange<Int>] = []  // indici dei nodi agli estremi di ogni vuoto
    }

    /// `invalid`: gas o freno fuori scala. Il campione è congelato se anche la velocità è identica a quella accanto.
    static func frozen(speed: [Double], invalid: [Bool]) -> [Bool] {
        speed.indices.map { i in
            invalid[i] && ((i > 0 && speed[i - 1] == speed[i]) || (i + 1 < speed.count && speed[i + 1] == speed[i]))
        }
    }

    /// `times` crescenti, dentro il giro; `positions` in ordine di tempo, anche vuote.
    static func build(times: [Double], speeds: [Double], positions: [Position], duration: Double) -> Result {
        guard let first = speeds.first, times.count == speeds.count else { return Result() }
        var r = Result()
        r.nodes.append(Node(time: 0, distance: 0, speed: first, sample: 0))

        func advance(to t: Double, _ v: Double, _ sample: Int) {
            let last = r.nodes[r.nodes.count - 1]
            let start = r.nodes.count - 1
            let dt = t - last.time
            var length = (last.speed + v) / 2 / 3.6 * dt
            if dt > maxGap {
                if let steps = travelled(positions, last.time, t), let total = steps.last?.length {
                    for s in steps.dropLast() {
                        r.nodes.append(Node(time: s.time, distance: last.distance + s.length, speed: last.speed + (v - last.speed) * (s.time - last.time) / dt, sample: last.sample))
                    }
                    length = total
                }
                r.holes.append(start...r.nodes.count)
            }
            r.nodes.append(Node(time: t, distance: last.distance + length, speed: v, sample: sample))
        }

        for i in times.indices { advance(to: max(times[i], r.nodes[r.nodes.count - 1].time), speeds[i], i) }
        if let last = r.nodes.last, last.time < duration { advance(to: duration, last.speed, last.sample) }
        return r
    }

    /// La strada tra due istanti, dalle posizioni. Nil se mancano o danno una media impossibile.
    private static func travelled(_ p: [Position], _ a: Double, _ b: Double) -> [(time: Double, length: Double)]? {
        guard let from = point(p, a), let to = point(p, b) else { return nil }
        var out: [(time: Double, length: Double)] = []
        var last = from, sum = 0.0
        for q in p.filter({ $0.time > a && $0.time < b }) + [to] {
            sum += hypot(q.x - last.x, q.y - last.y) / 10
            out.append((q.time, sum))
            last = q
        }
        return (5...110).contains(sum / (b - a)) ? out : nil
    }

    private static func point(_ p: [Position], _ t: Double) -> Position? {
        guard let i = p.firstIndex(where: { $0.time >= t }) else {
            return p.last.flatMap { t - $0.time < maxGap ? Position(time: t, x: $0.x, y: $0.y) : nil }
        }
        guard i > 0 else { return p[0].time - t < maxGap ? Position(time: t, x: p[0].x, y: p[0].y) : nil }
        let q = p[i - 1], n = p[i]
        let f = n.time > q.time ? (t - q.time) / (n.time - q.time) : 0
        return Position(time: t, x: q.x + (n.x - q.x) * f, y: q.y + (n.y - q.y) * f)
    }
}
