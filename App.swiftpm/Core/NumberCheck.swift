import Foundation

// MARK: - I numeri di una risposta vengono dal motore?
// Si guardano solo i numeri con decimali, i tempi sul giro e gli interi seguiti da un'unità:
// "2 piloti" o "curva 5" non sono misure. Un numero va bene se arrotonda un valore dato dagli strumenti.

enum NumberCheck {
    private struct Found {
        let text: String
        let value: Double
        let decimals: Int
    }

    /// I numeri di `answer` che non si trovano in `sources`, come sono scritti.
    static func unsourced(_ answer: String, sources: [String]) -> [String] {
        let known = sources.flatMap { find($0, all: true) }.map { $0.value }.sorted()
        var out: [String] = []
        for f in find(answer, all: false) where !out.contains(f.text) {
            let half = 0.5 * pow(10, -Double(f.decimals)) + 1e-6
            // Il segno non conta: "più lento di 0,117" e "+0.117" sono lo stesso dato
            if !known.contains(where: { abs($0 - f.value) <= half }) { out.append(f.text) }
        }
        return out
    }

    private static let pattern = try? NSRegularExpression(
        pattern: #"(?<![\w.,:])(?:(\d{1,2}):(\d{2})[.,](\d{1,3})|(\d+)(?:[.,](\d+))?)(?:\s?(km/h|km|m|s|g|%|°C|rpm)(?![\w/]))?(?![\d:])"#)

    private static func find(_ s: String, all: Bool) -> [Found] {
        guard let pattern else { return [] }
        let ns = s as NSString
        return pattern.matches(in: s, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            func part(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            let text = ns.substring(with: m.range)
            if let min = part(1), let sec = part(2), let frac = part(3) {
                guard let a = Double(min), let b = Double(sec + "." + frac) else { return nil }
                return Found(text: text, value: a * 60 + b, decimals: frac.count)
            }
            guard let whole = part(4) else { return nil }
            let frac = part(5)
            guard all || frac != nil || part(6) != nil, let v = Double(whole + "." + (frac ?? "0")) else { return nil }
            return Found(text: text, value: v, decimals: frac?.count ?? 0)
        }
    }
}
