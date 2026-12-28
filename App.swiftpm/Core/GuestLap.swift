import Foundation

// MARK: - Giri ospiti: un altro giro dello stesso pilota, o un giro di un'altra sessione sulla stessa pista

enum GuestLabel {
    /// "Q", "R", "FP2": il tipo di sessione in due o tre lettere.
    static func short(_ session: String) -> String {
        if let n = session.split(separator: " ").last, session.hasPrefix("Practice") { return "FP\(n)" }
        if let n = session.split(separator: " ").last, session.hasPrefix("Day") { return "D\(n)" }
        switch session {
        case "Qualifying": return "Q"
        case "Race": return "R"
        case "Sprint": return "S"
        case "Sprint Qualifying", "Sprint Shootout": return "SQ"
        default: return String(session.prefix(3))
        }
    }

    /// Solo ciò che distingue il giro da quelli della sessione aperta: "VER '25", "VER Q", "VER '25 R". Lo stesso nome due volte
    /// prende un numero: "VER 2".
    static func make(_ driver: String, year: Int, session: String, openYear: Int, openSession: String, used: Set<String>) -> String {
        var parts = [driver]
        if year != openYear { parts.append("'" + String(format: "%02d", year % 100)) }
        if session != openSession { parts.append(short(session)) }
        let base = parts.joined(separator: " ")
        guard used.contains(base) else { return base }
        return (2...99).lazy.map { base + (parts.count == 1 ? " \($0)" : " (\($0))") }.first { !used.contains($0) } ?? base
    }
}

/// Due giri sono sulla stessa pista se i percorsi si sovrappongono. L'origine delle coordinate può cambiare (Suzuka dal 2025: 31 m), quindi
/// prima si toglie lo spostamento. Su 66 confronti tra anni (24 circuiti, 2023-2026) lo scarto rimasto è al massimo 7 m.
enum TrackMatch {
    static let limit = 15.0                 // m

    struct Fit {
        let dx: Double, dy: Double          // da sommare al secondo percorso, in decimi di metro
        let gap: Double                     // distanza rimasta tra i percorsi, m (95° percentile, il peggiore dei due versi)
        var same: Bool { gap <= TrackMatch.limit }
    }

    private struct Point { var x: Double; var y: Double }

    /// Coordinate in decimi di metro. Nil: posizioni insufficienti.
    static func fit(_ ax: [Double], _ ay: [Double], _ bx: [Double], _ by: [Double]) -> Fit? {
        let a = path(ax, ay)
        var b = path(bx, by)
        guard a.count >= 100, b.count >= 100 else { return nil }
        var dx = 0.0, dy = 0.0
        for _ in 0..<15 {
            let q = b.map { nearest($0, a) }
            let n = Double(b.count)
            let sx = zip(q, b).reduce(0) { $0 + $1.0.x - $1.1.x } / n, sy = zip(q, b).reduce(0) { $0 + $1.0.y - $1.1.y } / n
            for i in b.indices { b[i].x += sx; b[i].y += sy }
            dx += sx
            dy += sy
            if hypot(sx, sy) < 0.5 { break }
        }
        return Fit(dx: dx, dy: dy, gap: max(far(a, from: b), far(b, from: a)) / 10)
    }

    private static func path(_ x: [Double], _ y: [Double]) -> [Point] {
        var out: [Point] = []
        for (p, q) in zip(x, y) where (p != 0 || q != 0) && (out.last.map { $0.x != p || $0.y != q } ?? true) { out.append(Point(x: p, y: q)) }
        return out
    }

    /// Il punto più vicino sul percorso chiuso.
    private static func nearest(_ p: Point, _ path: [Point]) -> Point {
        var best = path[0], least = Double.infinity
        for i in path.indices {
            let s = path[i], e = path[(i + 1) % path.count]
            let dx = e.x - s.x, dy = e.y - s.y, len = dx * dx + dy * dy
            let t = len == 0 ? 0 : min(max(((p.x - s.x) * dx + (p.y - s.y) * dy) / len, 0), 1)
            let q = Point(x: s.x + t * dx, y: s.y + t * dy)
            let d = (p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)
            if d < least { (least, best) = (d, q) }
        }
        return best
    }

    private static func far(_ a: [Point], from b: [Point]) -> Double {
        RobustStats.quantile(a.map { p in
            let q = nearest(p, b)
            return hypot(p.x - q.x, p.y - q.y)
        }, 0.95) ?? 0
    }
}
