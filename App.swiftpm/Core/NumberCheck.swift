import Foundation

// MARK: - I numeri di una risposta vengono dal motore?
// Si guardano solo i numeri con decimali, i tempi sul giro e gli interi seguiti da un'unità:
// "2 piloti" o "curva 5" non sono misure. Un numero va bene se arrotonda un valore dato dagli strumenti
// con la stessa unità; se la fonte non scrive l'unità vale il numero da solo.

enum NumberCheck {
    private struct Found {
        let text: String
        let value: Double
        let half: Double                // metà dell'ultima cifra scritta
        let unit: String?
        var thousands: Double?          // "5.793 m" può voler dire 5793
    }

    /// I numeri di `answer` che non si trovano in `sources`, come sono scritti.
    static func unsourced(_ answer: String, sources: [String]) -> [String] {
        let known = sources.flatMap { find($0, all: true) }
        var out: [String] = []
        for f in find(answer, all: false) where !out.contains(f.text) {
            // Il segno non conta: "più lento di 0,117" e "+0.117" sono lo stesso dato
            let ok = known.contains { k in
                guard k.unit == nil || f.unit == nil || k.unit == f.unit else { return false }
                return abs(k.value - f.value) <= f.half + 1e-6 || f.thousands.map { abs(k.value - $0) <= 0.5 + 1e-6 } ?? false
            }
            if !ok { out.append(f.text) }
        }
        return out
    }

    /// Unità come si scrivono → unità di confronto e fattore.
    private static let units: [String: (String, Double)] = [
        "km/h": ("km/h", 1), "m/s": ("m/s", 1), "km": ("m", 1000), "m": ("m", 1), "metri": ("m", 1), "metro": ("m", 1),
        "s": ("s", 1), "secondi": ("s", 1), "secondo": ("s", 1), "decimi": ("s", 0.1), "decimo": ("s", 0.1),
        "centesimi": ("s", 0.01), "centesimo": ("s", 0.01), "millesimi": ("s", 0.001), "millesimo": ("s", 0.001),
        "metres": ("m", 1), "metre": ("m", 1), "meters": ("m", 1), "meter": ("m", 1),
        "seconds": ("s", 1), "second": ("s", 1), "sec": ("s", 1), "tenths": ("s", 0.1), "tenth": ("s", 0.1),
        "hundredths": ("s", 0.01), "hundredth": ("s", 0.01), "thousandths": ("s", 0.001), "thousandth": ("s", 0.001),
        "ms": ("s", 0.001), "kph": ("km/h", 1), "percent": ("%", 1), "degrees": ("°C", 1),
        "g": ("g", 1), "%": ("%", 1), "°C": ("°C", 1), "gradi": ("°C", 1), "rpm": ("rpm", 1),
    ]

    private static let pattern = try? NSRegularExpression(
        pattern: #"(?<![\w.,:])(?:(\d{1,2}):(\d{2})[.,](\d{1,3})|(\d{1,3}(?:,\d{3})+(?=\.\d)|\d+)(?:[.,](\d+))?)(?:\s?(km/h|kph|m/s|ms|km|metres|metre|meters|meter|metri|metro|thousandths|thousandth|hundredths|hundredth|tenths|tenth|seconds|second|sec|percent|degrees|millesimi|millesimo|centesimi|centesimo|decimi|decimo|secondi|secondo|gradi|rpm|m|s|g|%|°C)(?![\w/]))?(?![\d:])"#)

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
                return Found(text: text, value: a * 60 + b, half: 0.5 * pow(10, -Double(frac.count)), unit: "s")
            }
            guard let whole = part(4)?.replacingOccurrences(of: ",", with: "") else { return nil }    // "1,234.5"
            let frac = part(5), unit = part(6).flatMap { units[$0] }
            guard all || frac != nil || unit != nil, let v = Double(whole + "." + (frac ?? "0")) else { return nil }
            let k = unit?.1 ?? 1
            let big = frac?.count == 3 && whole.count <= 3 && whole != "0" ? Double(whole + (frac ?? "")) : nil
            return Found(text: text, value: v * k, half: 0.5 * pow(10, -Double(frac?.count ?? 0)) * k, unit: unit?.0,
                         thousands: big.map { $0 * k })
        }
    }
}
