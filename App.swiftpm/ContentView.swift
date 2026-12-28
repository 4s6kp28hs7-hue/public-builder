import SwiftUI

// MARK: - Parametri di analisi

enum Tune {
    static let slowMax = 130.0            // km/h: sotto = curva lenta
    static let fastMin = 210.0            // km/h: sopra = curva veloce
    static let liftThrottle = 5.0         // % gas sotto cui si considera "lift"
    static let fullThrottle = 98.0        // % gas considerata "a fondo"
    static let straightMinMeters = 300.0  // lunghezza minima di un rettilineo
    static let fuelEffect = 0.03          // s/giro guadagnati per consumo carburante
    static let outlier = 1.07             // giri oltre il 107% della mediana = scartati
    static let maxTelemetryDrivers = 5
    static let minGap = 0.1               // s: sotto, una differenza in un tratto è nell'errore dei dati (docs/DATI.md)
}

// MARK: - Colori

extension Color {
    /// Colore da esadecimale "RRGGBB". Schiarisce i colori troppo scuri per il tema dark.
    init(hex: String?, lighten: Double = 0) {
        var r = 0.6, g = 0.6, b = 0.6
        if let hex, hex.count == 6, let v = UInt32(hex, radix: 16) {
            r = Double((v >> 16) & 0xFF) / 255
            g = Double((v >> 8) & 0xFF) / 255
            b = Double(v & 0xFF) / 255
        }
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        let amount = max(lighten, lum < 0.3 ? 0.4 : 0)
        self.init(red: r + (1 - r) * amount,
                  green: g + (1 - g) * amount,
                  blue: b + (1 - b) * amount)
    }
}

// MARK: - Formattazione e funzioni numeriche

func fmtLap(_ t: Double) -> String {
    let m = Int(t) / 60
    return String(format: "%d:%06.3f", m, t - Double(m * 60))
}

func fmtSigned(_ t: Double) -> String { String(format: "%+.3f", t) }
func f1(_ v: Double) -> String { String(format: "%.1f", v) }
func f2(_ v: Double) -> String { String(format: "%.2f", v) }
func f3(_ v: Double) -> String { String(format: "%.3f", v) }

/// Interpolazione lineare di ys(xs) in x. xs deve essere non decrescente.
func interp(_ xs: [Double], _ ys: [Double], at x: Double) -> Double {
    guard xs.count > 1, xs.count == ys.count else { return ys.first ?? 0 }
    if x <= xs[0] { return ys[0] }
    if x >= xs[xs.count - 1] { return ys[ys.count - 1] }
    var lo = 0, hi = xs.count - 1
    while hi - lo > 1 {
        let mid = (lo + hi) / 2
        if xs[mid] <= x { lo = mid } else { hi = mid }
    }
    let span = xs[hi] - xs[lo]
    if span <= 0 { return ys[lo] }
    return ys[lo] + (ys[hi] - ys[lo]) * (x - xs[lo]) / span
}

/// Mantiene l'ultimo valore noto (per marce, freno, DRS).
func hold(_ xs: [Double], _ ys: [Double], at x: Double) -> Double {
    guard xs.count > 1, xs.count == ys.count else { return ys.first ?? 0 }
    if x <= xs[0] { return ys[0] }
    if x >= xs[xs.count - 1] { return ys[ys.count - 1] }
    var lo = 0, hi = xs.count - 1
    while hi - lo > 1 {
        let mid = (lo + hi) / 2
        if xs[mid] <= x { lo = mid } else { hi = mid }
    }
    return ys[lo]
}

func percentile(_ sorted: [Double], _ p: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let pos = p * Double(sorted.count - 1)
    let lo = Int(pos.rounded(.down))
    let hi = Int(pos.rounded(.up))
    return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - Double(lo))
}

func teamColors(_ drivers: [Driver]) -> [Int: Color] {
    var used: [String: Int] = [:]
    var out: [Int: Color] = [:]
    for d in drivers.sorted(by: { $0.driver_number < $1.driver_number }) {
        let key = d.team_colour ?? "x\(d.driver_number)"
        let n = used[key, default: 0]
        used[key] = n + 1
        out[d.driver_number] = Color(hex: d.team_colour, lighten: n == 0 ? 0 : 0.5)
    }
    return out
}

let compoundDomain = ["SOFT", "MEDIUM", "HARD", "INTERMEDIATE", "WET", "UNKNOWN"]
let compoundRange: [Color] = [.red, .yellow, .white, .green, .blue, .gray]

func normCompound(_ c: String?) -> String {
    let u = (c ?? "").uppercased()
    return compoundDomain.contains(u) ? u : "UNKNOWN"
}

func compoundColor(_ c: String?) -> Color {
    switch (c ?? "").uppercased() {
    case "SOFT": return .red
    case "MEDIUM": return .yellow
    case "HARD": return .white
    case "INTERMEDIATE": return .green
    case "WET": return .blue
    default: return .gray
    }
}

// MARK: - Modelli API

struct Meeting: Codable, Identifiable, Hashable {
    let meeting_key: Int
    let meeting_name: String
    let country_name: String?
    let circuit_short_name: String?
    let location: String?
    let date_start: Date?
    let year: Int?
    let is_cancelled: Bool?
    var id: Int { meeting_key }
}

struct Session: Codable, Identifiable, Hashable {
    let session_key: Int
    let session_name: String
    let session_type: String?
    let circuit_key: Int?
    let circuit_short_name: String?
    let location: String?
    let country_name: String?
    let date_start: Date?
    let date_end: Date?
    let meeting_key: Int?
    let is_cancelled: Bool?
    var id: Int { session_key }
}

struct Driver: Codable, Identifiable, Hashable {
    let driver_number: Int
    let name_acronym: String?
    let full_name: String?
    let team_name: String?
    let team_colour: String?
    var id: Int { driver_number }
    var label: String { name_acronym ?? "#\(driver_number)" }
}

struct Lap: Codable, Identifiable, Hashable {
    let driver_number: Int?
    let lap_number: Int
    let date_start: Date?
    let lap_duration: Double?
    let is_pit_out_lap: Bool?
    let duration_sector_1: Double?
    let duration_sector_2: Double?
    let duration_sector_3: Double?
    let i1_speed: Double?
    let i2_speed: Double?
    let st_speed: Double?
    var id: Int { lap_number }
}

struct CarSample: Codable {
    let date: Date
    let speed: Double?
    let throttle: Double?
    let brake: Double?
    let n_gear: Double?
    let rpm: Double?
    let drs: Double?
}

struct LocSample: Codable {
    let date: Date
    let x: Double?
    let y: Double?
}

struct Stint: Codable {
    let driver_number: Int?
    let stint_number: Int?
    let lap_start: Int?
    let lap_end: Int?
    let compound: String?
    let tyre_age_at_start: Int?
}

struct Weather: Codable, Identifiable {
    let date: Date
    let air_temperature: Double?
    let track_temperature: Double?
    let humidity: Double?
    let pressure: Double?
    let rainfall: Double?
    let wind_direction: Double?
    let wind_speed: Double?
    var id: Date { date }
}

struct RaceControl: Codable {
    let date: Date
    let category: String?
    let flag: String?
    let message: String?
    let lap_number: Int?
    let driver_number: Int?
}

struct OfficialCircuit: Decodable {
    let corners: [OfficialCorner]?
}

struct OfficialCorner: Decodable {
    struct Pos: Decodable {
        let x: Double?
        let y: Double?
    }
    let number: Int?
    let letter: String?
    let trackPosition: Pos?
}

// MARK: - Modelli di analisi: telemetria

struct RawTrace {
    var t: [Double] = []
    var d: [Double] = []
    var speed: [Double] = []
    var throttle: [Double] = []
    var brake: [Double] = []
    var gear: [Double] = []
    var rpm: [Double] = []
    var drs: [Double] = []
    var x: [Double] = []
    var y: [Double] = []
    var hasLocation = false
    var holes: [ClosedRange<Int>] = []          // tratti senza letture: indici degli estremi

    /// Il gas, zero nei vuoti: lì nessuno sa se era a fondo.
    var knownThrottle: [Double] {
        var out = throttle
        for h in holes { for i in h { out[i] = 0 } }
        return out
    }
}

struct Trace {
    let driverNumber: Int
    let name: String
    let fullName: String
    let team: String
    var color: Color
    let lapNumber: Int
    let lapTime: Double
    let time: [Double]
    let speed: [Double]
    let throttle: [Double]
    let brake: [Double]
    let gear: [Double]
    let rpm: [Double]
    let drs: [Double]
    let x: [Double]
    let y: [Double]
    let missing: [Bool]             // nessuna lettura qui: i canali sono solo un ponte tra i bordi del vuoto
}

extension Trace {
    /// "1960–2380 m, 4100–4200 m"; nil se le letture ci sono tutte.
    func missingText(_ grid: [Double]) -> String? {
        let list = Analyzer.runs(missing, minLen: 1).map { String(format: "%.0f–%.0f m", grid[$0.0], grid[$0.1]) }
        return list.isEmpty ? nil : list.joined(separator: ", ")
    }
}

enum Channel: String, CaseIterable, Hashable {
    case speed, throttle, brake, gear, rpm, accel
    
    var title: String {
        switch self {
        case .speed: return "Speed"
        case .throttle: return "Throttle"
        case .brake: return "Brake"
        case .gear: return "Gear"
        case .rpm: return "Engine speed"
        case .accel: return "Longitudinal accel. (est.)"
        }
    }
    
    var unit: String {
        switch self {
        case .speed: return "km/h"
        case .throttle: return "%"
        case .gear, .brake: return ""
        case .rpm: return "rpm"
        case .accel: return "g"
        }
    }
    
    var stepped: Bool { self == .gear || self == .brake }
    
    func values(_ t: Trace) -> [Double] {
        switch self {
        case .speed: return t.speed
        case .throttle: return t.throttle
        case .brake: return t.brake
        case .gear: return t.gear
        case .rpm: return t.rpm
        case .accel: return ChannelMath.acceleration(speed: t.speed, time: t.time)
        }
    }
    
    func domain(_ traces: [Trace]) -> ClosedRange<Double> {
        switch self {
        case .throttle, .brake:
            return -5...105
        case .gear:
            return 0...9
        case .speed:
            let hi = traces.compactMap { $0.speed.max() }.max() ?? 0
            let lo = traces.compactMap { $0.speed.min() }.min() ?? 0
            return max(0, lo - 10)...(hi + 10)
        case .rpm:
            let hi = traces.compactMap { $0.rpm.max() }.max() ?? 0
            let lo = traces.compactMap { $0.rpm.min() }.min() ?? 0
            return max(0, lo - 500)...(hi + 500)
        case .accel:
            let v = traces.flatMap { values($0) }
            return ((v.min() ?? -5) - 0.3)...((v.max() ?? 2) + 0.3)
        }
    }
    
    func format(_ v: Double) -> String {
        switch self {
        case .speed: return "\(Int(v))"
        case .throttle: return "\(Int(v))%"
        case .brake: return v > 0 ? "on" : "off"
        case .gear: return "\(Int(v))"
        case .rpm: return "\(Int(v))"
        case .accel: return zeroless(v) + " g"
        }
    }
}

struct LapStats {
    let name: String
    let lapNumber: Int
    let lapTime: Double
    let top: Double
    let low: Double
    let avg: Double
    let fullThrottle: Double
    let braking: Double
    let trap: Double?
    let sectors: [Double?]
    let compound: String?
    let tyreAge: Int?
    let partial: Bool               // mancano letture: la punta vera può essere più alta, la minima più bassa
    var topText: String { (partial ? "≥ " : "") + "\(Int(top))" }
    var lowText: String { (partial ? "≤ " : "") + "\(Int(low))" }
}

struct Insight: Identifiable {
    let id = UUID()
    let icon: String
    let text: String
    var span: ClosedRange<Double>? = nil
    var kind: ZoneKind? = nil
    var label: String? = nil
}

enum ZoneKind: String, CaseIterable, Identifiable {
    case slow, medium, fast, straight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .slow: return "Slow corners"
        case .medium: return "Medium corners"
        case .fast: return "Fast corners"
        case .straight: return "Between corners"
        }
    }
    var short: String {
        switch self {
        case .slow: return "Slow"
        case .medium: return "Med"
        case .fast: return "Fast"
        case .straight: return "–"
        }
    }
    var color: Color {
        switch self {
        case .slow: return .orange
        case .medium: return .yellow
        case .fast: return .pink
        case .straight: return .cyan
        }
    }
}

struct Corner: Identifiable {
    let ord: Int
    let number: Int
    let letter: String
    let index: Int
    let lo: Int
    let hi: Int
    let distance: Double
    let kind: ZoneKind
    let minSpeeds: [Double]
    let times: [Double]       // tempo di ogni pilota nella zona
    let exits: [Double?]      // gas medio nei 150 m dopo l'apice
    var id: Int { ord }
    var label: String { "\(number)\(letter)" }
    var winner: Int { times.indices.min(by: { times[$0] < times[$1] }) ?? 0 }
    let known: [Bool]         // falso: nella zona mancano letture di quel pilota
    var allKnown: Bool { known.allSatisfy { $0 } }
    var margin: Double {
        let s = times.sorted()
        return s.count > 1 ? s[1] - s[0] : 0
    }
}

struct Straight: Identifiable {
    let ord: Int
    let startD: Double
    let endD: Double
    let lo: Int
    let hi: Int
    let times: [Double]
    let tops: [Double]
    var id: Int { ord }
}

struct Mix {
    var full = 0.0
    var partial = 0.0
    var lift = 0.0
    var brake = 0.0
}

struct MixAcc {
    var full = 0
    var partial = 0
    var lift = 0
    var brake = 0
    
    mutating func add(_ t: Trace, _ k: Int) {
        if t.missing[k] { return }
        if t.brake[k] > 0 {
            brake += 1
        } else if t.throttle[k] <= Tune.liftThrottle {
            lift += 1
        } else if t.throttle[k] >= Tune.fullThrottle {
            full += 1
        } else {
            partial += 1
        }
    }
    
    var mix: Mix {
        let n = Double(max(full + partial + lift + brake, 1))
        return Mix(full: Double(full) / n * 100,
                   partial: Double(partial) / n * 100,
                   lift: Double(lift) / n * 100,
                   brake: Double(brake) / n * 100)
    }
}

struct ClassStat: Identifiable {
    let kind: ZoneKind
    let count: Int
    let judged: Int             // quelle con le letture di tutti: solo lì c'è un vincitore
    let wins: [Int]
    let totals: [Double]      // somma dei tempi nelle zone, per pilota
    let speeds: [Double?]      // vel. minima media (curve) o di punta media (rettilinei)
    let mixes: [Mix]
    var id: String { kind.rawValue }
}

struct ThrottleStats {
    let mix: Mix
    let liftEvents: Int
    let liftAvg: Double
    let coastBeforeBrake: Int
    let brakeZones: Int
    let brakeAvg: Double
    let exitThrottle: Double
}

struct Comparison {
    let step: Double
    let length: Double
    let grid: [Double]
    var traces: [Trace]
    let sectorMarks: [Double]
    let mini: [Int]              // indice del pilota più veloce in ogni punto
    let lead: [Double]           // s: di quanto, sul secondo, nello stesso tratto
    let hasLocation: Bool
    let stats: [LapStats]
    let insights: [Insight]
    let corners: [Corner]
    let cornerCount: Int
    let officialCorners: Bool
    let straights: [Straight]
    let links: [ClosedRange<Int>]        // tutto ciò che sta tra una curva e l'altra: con le curve fa il giro intero
    let classes: [ClassStat]
    let thr: [ThrottleStats]
    let weatherNote: String?
    var energy: [[EnergyEvent]] = []     // indizi per pilota, solo dal 2026
    var samples: [(distance: [Double], speed: [Double])] = []     // campioni originali: minimi e massimi non dipendono dalla griglia
    
    /// Letture complete nel tratto: senza, velocità e pedali non si possono dire.
    func known(_ k: Int, _ r: ClosedRange<Int>) -> Bool { !traces[k].missing[r].contains(true) }
    /// Il tempo del tratto vale anche con un vuoto dentro, purché i suoi estremi siano letti.
    func timed(_ k: Int, _ r: ClosedRange<Int>) -> Bool { !traces[k].missing[r.lowerBound] && !traces[k].missing[r.upperBound] }

    /// Riassunto di un tratto per il pilota `k`, con minimo e massimo dai campioni.
    func section(_ k: Int, _ r: ClosedRange<Int>) -> ChannelMath.Section? {
        let t = traces[k]
        guard let s = ChannelMath.section(r, time: t.time, speed: t.speed, throttle: t.throttle, brake: t.brake, full: Tune.fullThrottle) else { return nil }
        guard samples.indices.contains(k) else { return s }
        let e = CornerZones.extremes(samples[k].distance, samples[k].speed, in: grid[r.lowerBound]...grid[r.upperBound])
        return ChannelMath.Section(time: s.time, minSpeed: e.low, maxSpeed: e.high, meanSpeed: s.meanSpeed, fullThrottle: s.fullThrottle, braking: s.braking)
    }
    
    var count: Int { traces.count }
    
    func index(at d: Double) -> Int {
        guard grid.count > 1 else { return 0 }
        let i = Int((d / step).rounded())
        return min(max(i, 0), grid.count - 1)
    }
    
    /// Distacco di `other` rispetto a `ref` lungo il giro (positivo = other è dietro)
    func delta(ref: Int, other: Int) -> [Double] {
        (0..<grid.count).map { traces[other].time[$0] - traces[ref].time[$0] }
    }
    
    /// Intervalli di indici delle zone di un certo tipo (curve lente/medie/veloci o rettilinei)
    func zones(_ kind: ZoneKind) -> [ClosedRange<Int>] {
        if kind == .straight { return links }
        return corners.filter { $0.kind == kind }.map { $0.lo...$0.hi }
    }
    
    func recolored(_ colors: [Int: Color]) -> Comparison {
        var c = self
        for i in c.traces.indices {
            if let col = colors[c.traces[i].driverNumber] { c.traces[i].color = col }
        }
        return c
    }
}

// MARK: - Modelli di analisi: qualifica, passo, aerodinamica, contesto

struct QLap: Identifiable {
    let lap: Int
    let time: Double
    let s1: Double?
    let s2: Double?
    let s3: Double?
    var id: Int { lap }
}

struct QualiRow: Identifiable {
    let driver: Driver
    var color: Color
    let segLaps: [[QLap]]
    let compounds: [String?]
    var id: Int { driver.driver_number }
    
    func best(_ seg: Int) -> QLap? {
        guard seg >= 0, seg < segLaps.count else { return nil }
        return segLaps[seg].min { $0.time < $1.time }
    }
    
    var lastSegment: Int? { segLaps.lastIndex(where: { !$0.isEmpty }) }
    
    func lap(at segment: Int) -> Int? {
        if let l = best(segment) { return l.lap }
        if let i = lastSegment { return best(i)?.lap }
        return nil
    }
    
    func ideal(_ seg: Int) -> (s1: Double, s2: Double, s3: Double)? {
        guard seg >= 0, seg < segLaps.count else { return nil }
        let ls = segLaps[seg]
        guard let a = ls.compactMap({ $0.s1 }).min(),
              let b = ls.compactMap({ $0.s2 }).min(),
              let c = ls.compactMap({ $0.s3 }).min() else { return nil }
        return (a, b, c)
    }
}

struct QualiResult {
    var rows: [QualiRow]
    let segments: Int
    let note: String
}

struct IdealItem: Identifiable {
    let row: QualiRow
    let real: Double
    let ideal: Double
    let bestSectors: [Double?]
    let idealSectors: [Double]
    var id: Int { row.id }
    var gain: Double { real - ideal }
}

func idealItems(_ rows: [QualiRow], seg: Int) -> [IdealItem] {
    rows.compactMap { r -> IdealItem? in
        guard let b = r.best(seg), let i = r.ideal(seg) else { return nil }
        return IdealItem(row: r, real: b.time, ideal: i.s1 + i.s2 + i.s3,
                         bestSectors: [b.s1, b.s2, b.s3],
                         idealSectors: [i.s1, i.s2, i.s3])
    }
}

struct PaceLap: Identifiable {
    let lap: Int
    let time: Double
    let compound: String
    let tyreAge: Int
    let stint: Int
    var id: Int { lap }
}

struct StintInfo: Identifiable {
    let id: String
    let driverNumber: Int
    let name: String
    var color: Color
    let compound: String
    let lapStart: Int
    let lapEnd: Int
    let laps: [PaceLap]
    
    var mean: Double {
        laps.isEmpty ? 0 : laps.map { $0.time }.reduce(0, +) / Double(laps.count)
    }
    var best: Double { laps.map { $0.time }.min() ?? 0 }
    var std: Double {
        guard laps.count > 1 else { return 0 }
        let m = mean
        let v = laps.map { ($0.time - m) * ($0.time - m) }.reduce(0, +) / Double(laps.count - 1)
        return v.squareRoot()
    }
    
    func corrected(_ l: PaceLap, fuel: Double) -> Double {
        l.time + fuel * Double(l.lap - (laps.first?.lap ?? l.lap))
    }
    
    func regression(fuel: Double) -> (slope: Double, intercept: Double)? {
        guard laps.count >= 3 else { return nil }
        let xs = laps.map { Double($0.tyreAge) }
        let ys = laps.map { corrected($0, fuel: fuel) }
        return RobustStats.line(xs, ys)        // la stessa retta del pannello Tyre degradation
    }
}

struct StintBar: Identifiable {
    let id: String
    let name: String
    let compound: String
    let start: Int
    let end: Int
    let driverId: Int
}

struct DriverPace: Identifiable {
    let driver: Driver
    var color: Color
    let clean: [PaceLap]
    let median: Double
    let mean: Double
    let best: Double
    let q1: Double
    let q3: Double
    let lo: Double
    let hi: Double
    var stints: [StintInfo]
    let bars: [StintBar]
    var id: Int { driver.driver_number }
    var name: String { driver.label }
}

struct PaceAnalysis {
    var drivers: [DriverPace]
    let totalLaps: Int
    let fuel: Double                    // s/giro ipotizzati
    let hasControl: Bool                // falso: i giri con la safety car possono essere rimasti
}

struct AeroPoint: Identifiable {
    let driver: Driver
    var color: Color
    let team: String
    let lap: Int
    let time: Double
    let topLap: Double                  // mediana dei giri tirati: un giro solo può avere una scia
    let topSession: Double
    var id: Int { driver.driver_number }
}

struct AeroResult {
    var points: [AeroPoint]
    let length: Double
    let note: String
}

struct ContextData {
    let weather: [Weather]
    let rc: [RaceControl]?              // nil: non scaricata
    let totalLaps: Int?
    let cornerCount: Int?
}

// MARK: - Analisi

enum Analyzer {
    
    // MARK: Telemetria di un giro
    
    static func raw(lap: Lap, car: [CarSample], loc: [LocSample]) -> RawTrace? {
        guard let start = lap.date_start, let dur = lap.lap_duration else { return nil }
        // Senza velocità la distanza non si può integrare; quella ripetuta mentre la centralina tace è finta (Core/LapPath.swift)
        let read = car.filter { CarReading.speed($0.speed) != nil }.sorted { $0.date < $1.date }
        let stuck = LapPath.frozen(speed: read.map { $0.speed ?? 0 }, invalid: read.map { s in
            (s.throttle != nil && CarReading.throttle(s.throttle) == nil) || (s.brake != nil && CarReading.brake(s.brake) == nil)
        })
        let cs = zip(read, stuck).filter { !$0.1 }.map { $0.0 }
        guard cs.count > 20 else { return nil }
        let ls = loc.sorted { $0.date < $1.date }.map { p in
            LapPath.Position(time: p.date.timeIntervalSince(start), x: p.x ?? 0, y: p.y ?? 0)
        }
        let known = ls.filter { $0.x != 0 || $0.y != 0 }
        let path = LapPath.build(times: cs.map { $0.date.timeIntervalSince(start) }, speeds: cs.map { $0.speed ?? 0 }, positions: known, duration: dur)

        var r = RawTrace()
        r.hasLocation = ls.count > 20
        r.holes = path.holes
        var li = 0
        // Una lettura mancante (104 nel feed) vale l'ultima buona, non "a fondo"
        var gas = 0.0
        var brk = 0.0
        for n in path.nodes {
            let s = cs[n.sample]
            r.t.append(n.time)
            r.d.append(n.distance)
            r.speed.append(n.speed)
            gas = CarReading.throttle(s.throttle) ?? gas
            brk = CarReading.brake(s.brake) ?? brk
            r.throttle.append(gas)
            r.brake.append(brk)
            r.gear.append(s.n_gear ?? 0)
            r.rpm.append(s.rpm ?? 0)
            r.drs.append(s.drs ?? 0)
            if r.hasLocation {
                while li + 1 < ls.count && abs(ls[li + 1].time - n.time) <= abs(ls[li].time - n.time) { li += 1 }
                r.x.append(ls[li].x)
                r.y.append(ls[li].y)
            } else {
                r.x.append(0)
                r.y.append(0)
            }
        }
        return r
    }
    
    static func stats(_ t: Trace, raw: RawTrace, lap: Lap, stints: [Stint], length: Double) -> LapStats {
        let read = t.missing.indices.filter { !t.missing[$0] }
        let n = Double(max(read.count, 1))
        let full = Double(read.filter { t.throttle[$0] >= Tune.fullThrottle }.count) / n * 100
        let brk = Double(read.filter { t.brake[$0] > 0 }.count) / n * 100
        var compound: String?
        var age: Int?
        if let st = stints.first(where: {
            ($0.lap_start ?? 0) <= lap.lap_number && lap.lap_number <= ($0.lap_end ?? Int.max)
        }) {
            compound = st.compound
            age = (st.tyre_age_at_start ?? 0) + lap.lap_number - (st.lap_start ?? lap.lap_number)
        }
        return LapStats(
            name: t.name, lapNumber: lap.lap_number, lapTime: t.lapTime,
            top: raw.speed.max() ?? 0, low: raw.speed.min() ?? 0,
            avg: length / max(t.lapTime, 1) * 3.6,
            fullThrottle: full, braking: brk, trap: lap.st_speed,
            sectors: [lap.duration_sector_1, lap.duration_sector_2, lap.duration_sector_3],
            compound: compound, tyreAge: age, partial: !raw.holes.isEmpty)
    }
    
    /// Sequenze consecutive di `true` lunghe almeno minLen: (inizio, fine inclusa)
    static func runs(_ flags: [Bool], minLen: Int) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        var start: Int? = nil
        for (i, f) in flags.enumerated() {
            if f {
                if start == nil { start = i }
            } else if let s = start {
                if i - s >= minLen { out.append((s, i - 1)) }
                start = nil
            }
        }
        if let s = start, flags.count - s >= minLen { out.append((s, flags.count - 1)) }
        return out
    }
    
    static func zoneKind(forMinSpeed v: Double) -> ZoneKind {
        if v < Tune.slowMax { return .slow }
        if v >= Tune.fastMin { return .fast }
        return .medium
    }
    
    /// Associa le curve ufficiali (numero e posizione) al percorso del giro di riferimento, in metri.
    static func mapOfficial(_ oc: [OfficialCorner], _ raw: RawTrace, distance: [Double]) -> [(num: Int, letter: String, at: Double)]? {
        var out: [(num: Int, letter: String, at: Double)] = []
        var gaps: [Double] = []
        for c in oc {
            guard let num = c.number, let x = c.trackPosition?.x, let y = c.trackPosition?.y,
                  let p = CornerZones.locate(x: x, y: y, xs: raw.x, ys: raw.y, distance: distance) else { continue }
            out.append((num: num, letter: c.letter ?? "", at: p.at))
            gaps.append(p.gap)
        }
        guard out.count >= 3 else { return nil }
        // Se le coordinate non combaciano con la traccia, meglio ignorare i dati ufficiali
        return percentile(gaps.sorted(), 0.5) < 800 ? out : nil
    }
    
    static func throttleStats(_ t: Trace, step: Double, exit: Double) -> ThrottleStats {
        let n = t.speed.count
        var acc = MixAcc()
        for k in 0..<n { acc.add(t, k) }
        let liftFlags = (0..<n).map { !t.missing[$0] && t.brake[$0] == 0 && t.throttle[$0] <= Tune.liftThrottle }
        let liftRuns = runs(liftFlags, minLen: 2)
        let liftTotal = liftRuns.map { $0.1 - $0.0 + 1 }.reduce(0, +)
        var coast = 0
        for r in liftRuns {
            let e = r.1
            if e + 1 < n, t.brake[e + 1] > 0 {
                coast += 1
            } else if e + 2 < n, t.brake[e + 2] > 0 {
                coast += 1
            }
        }
        let brakeRuns = runs((0..<n).map { !t.missing[$0] && t.brake[$0] > 0 }, minLen: 2)
        let brakeTotal = brakeRuns.map { $0.1 - $0.0 + 1 }.reduce(0, +)
        return ThrottleStats(
            mix: acc.mix,
            liftEvents: liftRuns.count,
            liftAvg: liftRuns.isEmpty ? 0 : Double(liftTotal) * step / Double(liftRuns.count),
            coastBeforeBrake: coast,
            brakeZones: brakeRuns.count,
            brakeAvg: brakeRuns.isEmpty ? 0 : Double(brakeTotal) * step / Double(brakeRuns.count),
            exitThrottle: exit)
    }
    
    /// Descrive un tratto del giro con i numeri delle curve
    static func cornerSpan(_ s: Int, _ e: Int, _ corners: [Corner], _ grid: [Double]) -> String {
        let inside = corners.filter { $0.index >= s && $0.index <= e }
        if inside.count == 1 { return "in T\(inside[0].label)" }
        if inside.count > 1, let first = inside.first, let last = inside.last {
            return "from T\(first.label) to T\(last.label)"
        }
        let prev = corners.last(where: { $0.index < s })
        let next = corners.first(where: { $0.index > e })
        switch (prev, next) {
        case let (p?, n?):
            return "between T\(p.label) and T\(n.label)"
        case let (p?, nil):
            return "after T\(p.label), on the run to the line"
        case let (nil, n?):
            return "from the line to T\(n.label)"
        default:
            return "between \(f2(grid[s] / 1000)) and \(f2(grid[min(e, grid.count - 1)] / 1000)) km"
        }
    }
    
    static func build(drivers: [Driver], laps: [Lap], raws: [RawTrace], stints: [[Stint]],
                      colors: [Color], officialCorners: [OfficialCorner],
                      weather: [Weather]) -> Comparison? {
        let n0 = drivers.count
        guard n0 >= 1, laps.count == n0, raws.count == n0, stints.count == n0, colors.count == n0 else { return nil }
        var durs: [Double] = []
        var sectorLaps: [SectorLap] = []
        for i in 0..<n0 {
            guard let l = raws[i].d.last, l > 500, let dur = laps[i].lap_duration else { return nil }
            durs.append(dur)
            sectorLaps.append(SectorLap(time: raws[i].t, distance: raws[i].d, duration: dur,
                                        sector1: laps[i].duration_sector_1, sector2: laps[i].duration_sector_2))
        }
        
        // Corregge la deriva dell'integrazione: ai settori il delta è quello ufficiale (Core/SectorAnchor.swift)
        guard let anchor = SectorAnchor.align(sectorLaps) else { return nil }
        let length = anchor.length
        let step = 15.0
        var g = Array(stride(from: 0.0, through: length, by: step))
        if let last = g.last, length - last > 1 { g.append(length) }
        let grid = g
        let n = grid.count
        
        var traces: [Trace] = []
        for i in 0..<n0 {
            let raw = raws[i]
            let dd = anchor.distances[i]
            let drv = drivers[i]
            traces.append(Trace(
                driverNumber: drv.driver_number,
                name: drv.label,
                fullName: drv.full_name ?? drv.label,
                team: drv.team_name ?? "",
                color: colors[i],
                lapNumber: laps[i].lap_number,
                lapTime: durs[i],
                time: SectorAnchor.times(sectorLaps[i], distance: dd, boundaries: anchor.boundaries, at: grid),
                speed: grid.map { interp(dd, raw.speed, at: $0) },
                throttle: grid.map { interp(dd, raw.throttle, at: $0) },
                brake: grid.map { hold(dd, raw.brake, at: $0) },
                gear: grid.map { hold(dd, raw.gear, at: $0) },
                rpm: grid.map { interp(dd, raw.rpm, at: $0) },
                drs: grid.map { hold(dd, raw.drs, at: $0) },
                x: grid.map { interp(dd, raw.x, at: $0) },
                y: grid.map { interp(dd, raw.y, at: $0) },
                missing: grid.map { g in raw.holes.contains { dd[$0.lowerBound] < g && g < dd[$0.upperBound] } }))
        }
        let names = traces.map { $0.name }
        let hasLoc = raws[0].hasLocation && ((traces[0].x.max() ?? 0) - (traces[0].x.min() ?? 0)) > 10
        
        // Mini-settori: chi è più veloce in ogni tratto
        let N = 40
        var winners = [Int](repeating: 0, count: N)
        var leads = [Double](repeating: 0, count: N)
        for m in 0..<N {
            let s = m * (n - 1) / N
            let e = (m + 1) * (n - 1) / N
            let t = traces.map { $0.time[e] - $0.time[s] }
            winners[m] = t.indices.min(by: { t[$0] < t[$1] }) ?? 0
            let order = t.sorted()
            // Con un vuoto di letture nel tratto non si dice chi era più veloce
            if order.count > 1, !traces.contains(where: { $0.missing[s...e].contains(true) }) { leads[m] = order[1] - order[0] }
        }
        let mini = (0..<n).map { winners[min(N - 1, $0 * N / max(n - 1, 1))] }
        let lead = (0..<n).map { leads[min(N - 1, $0 * N / max(n - 1, 1))] }
        
        // Confini dei settori: comuni a tutti, oppure dal giro del primo pilota se a qualcuno mancano
        var marks = anchor.boundaries
        if marks.isEmpty, let s1 = laps[0].duration_sector_1, let s2 = laps[0].duration_sector_2 {
            marks = [interp(traces[0].time, grid, at: s1), interp(traces[0].time, grid, at: s1 + s2)]
        }
        
        let statsArr = (0..<n0).map { stats(traces[$0], raw: raws[$0], lap: laps[$0], stints: stints[$0], length: length) }
        
        // --- Curve: ufficiali (se combaciano con la traccia) oppure rilevate dalla velocità
        var cornerPts: [(num: Int, letter: String, at: Double)] = []
        var official = false
        if hasLoc, !officialCorners.isEmpty, let mapped = mapOfficial(officialCorners, raws[0], distance: anchor.distances[0]) {
            cornerPts = mapped
            official = true
        }
        if cornerPts.isEmpty {
            let w = 8
            let sp = traces[0].speed
            let vmax = sp.max() ?? 0
            var i = w
            while i < n - w {
                if let mn = sp[(i - w)...(i + w)].min(), sp[i] == mn, mn < vmax * 0.85 {
                    cornerPts.append((num: cornerPts.count + 1, letter: "", at: grid[i]))
                    i += w
                } else {
                    i += 1
                }
            }
        }
        cornerPts.sort { $0.at < $1.at }
        
        var corners: [Corner] = []
        let zones = CornerZones.ranges(cornerPts.map { $0.at }, length: length)
        let slot = { (d: Double) -> Int in min(max(Int((d / step).rounded()), 0), n - 1) }
        for (j, p) in cornerPts.enumerated() {
            let z = zones[j]
            let idx = slot(p.at)
            let lo = slot(z.lowerBound)
            let hi = max(slot(z.upperBound), lo)
            let mins = raws.indices.map { CornerZones.lowest(anchor.distances[$0], raws[$0].speed, in: z) }
            let ztimes = raws.indices.map { i -> Double in
                let t = SectorAnchor.times(sectorLaps[i], distance: anchor.distances[i], boundaries: anchor.boundaries,
                                           at: [z.lowerBound, z.upperBound])
                return t[1] - t[0]
            }
            let exitEnd = min(n - 1, idx + 10)
            let exits = traces.map { t -> Double? in
                let read = (idx...exitEnd).filter { !t.missing[$0] }
                return read.isEmpty ? nil : read.map { t.throttle[$0] }.reduce(0, +) / Double(read.count)
            }
            let known = traces.map { !$0.missing[lo...hi].contains(true) }
            let sure = known.contains(true) ? mins.indices.filter { known[$0] }.map { mins[$0] } : mins
            let meanMin = sure.reduce(0, +) / Double(sure.count)
            corners.append(Corner(
                ord: j, number: p.num, letter: p.letter, index: idx, lo: lo, hi: hi,
                distance: p.at, kind: zoneKind(forMinSpeed: meanMin),
                minSpeeds: mins, times: ztimes, exits: exits, known: known))
        }
        let cornerCount = official ? Set(corners.map { $0.number }).count : corners.count
        
        // --- Rettilinei: gas a fondo per tutti, almeno 300 m
        let straightMin = max(2, Int(Tune.straightMinMeters / step))
        let fullFlags = (0..<n).map { k -> Bool in
            var sum = 0.0
            for t in traces {
                if t.missing[k] || t.brake[k] > 0 { return false }
                sum += t.throttle[k]
            }
            return sum / Double(n0) >= Tune.fullThrottle
        }
        var straights: [Straight] = []
        for (j, r) in runs(fullFlags, minLen: straightMin).enumerated() {
            let s = r.0
            let e = r.1
            straights.append(Straight(
                ord: j, startD: grid[s], endD: grid[e], lo: s, hi: e,
                times: traces.map { $0.time[e] - $0.time[s] },
                tops: raws.indices.map { CornerZones.extremes(anchor.distances[$0], raws[$0].speed, in: grid[s]...grid[e]).high }))
        }
        
        // --- Statistiche per tipo di zona
        var cnt: [ZoneKind: Int] = [:]
        var judgedK: [ZoneKind: Int] = [:]
        var readK: [ZoneKind: [Int]] = [:]
        var winsK: [ZoneKind: [Int]] = [:]
        var totK: [ZoneKind: [Double]] = [:]
        var spdK: [ZoneKind: [Double]] = [:]
        var accK: [ZoneKind: [MixAcc]] = [:]
        
        func tally(_ k: ZoneKind, lo: Int, hi: Int, times: [Double], speeds: [Double]) {
            cnt[k, default: 0] += 1
            let known = traces.map { !$0.missing[lo...hi].contains(true) }
            let fair = known.allSatisfy { $0 }           // con un vuoto dentro la zona non ha un vincitore
            if fair { judgedK[k, default: 0] += 1 }
            var seen = readK[k] ?? [Int](repeating: 0, count: n0)
            var w = winsK[k] ?? [Int](repeating: 0, count: n0)
            if fair, let wi = times.indices.min(by: { times[$0] < times[$1] }) { w[wi] += 1 }
            winsK[k] = w
            var t = totK[k] ?? [Double](repeating: 0, count: n0)
            var s = spdK[k] ?? [Double](repeating: 0, count: n0)
            var a = accK[k] ?? [MixAcc](repeating: MixAcc(), count: n0)
            for i in 0..<n0 {
                t[i] += times[i]
                if known[i] { s[i] += speeds[i]; seen[i] += 1 }
                for p in lo...hi { a[i].add(traces[i], p) }
            }
            totK[k] = t
            spdK[k] = s
            accK[k] = a
            readK[k] = seen
        }
        
        // Curve e tratti in mezzo si dividono il giro senza sovrapporsi: i totali sommati danno il distacco finale
        var links: [ClosedRange<Int>] = []
        var done = 0
        for c in corners where c.hi > done {
            if c.lo > done { links.append(done...c.lo) }
            let lo = max(c.lo, done)
            tally(c.kind, lo: lo, hi: c.hi, times: traces.map { $0.time[c.hi] - $0.time[lo] }, speeds: c.minSpeeds)
            done = c.hi
        }
        if done < n - 1 { links.append(done...(n - 1)) }
        for r in links {
            tally(.straight, lo: r.lowerBound, hi: r.upperBound, times: traces.map { $0.time[r.upperBound] - $0.time[r.lowerBound] },
                  speeds: raws.indices.map { CornerZones.extremes(anchor.distances[$0], raws[$0].speed, in: grid[r.lowerBound]...grid[r.upperBound]).high })
        }
        
        let classes = ZoneKind.allCases.map { zk -> ClassStat in
            let c = cnt[zk] ?? 0
            let sums: [Double] = spdK[zk] ?? [Double](repeating: 0, count: n0)
            let seen: [Int] = readK[zk] ?? [Int](repeating: 0, count: n0)
            let means: [Double?] = (0..<n0).map { i in seen[i] > 0 ? sums[i] / Double(seen[i]) : nil }
            return ClassStat(
                kind: zk, count: c, judged: judgedK[zk] ?? 0,
                wins: winsK[zk] ?? [Int](repeating: 0, count: n0),
                totals: totK[zk] ?? [Double](repeating: 0, count: n0),
                speeds: means,
                mixes: (accK[zk] ?? [MixAcc](repeating: MixAcc(), count: n0)).map { $0.mix })
        }
        
        let exitAvg = (0..<n0).map { i -> Double in
            let e = corners.compactMap { $0.exits[i] }
            return e.isEmpty ? 0 : e.reduce(0, +) / Double(e.count)
        }
        let thr = (0..<n0).map { throttleStats(traces[$0], step: step, exit: exitAvg[$0]) }
        
        // --- Insight
        var insights: [Insight] = []
        let order = (0..<n0).sorted { durs[$0] < durs[$1] }
        let fast = order[0]
        
        if n0 == 1 {
            insights.append(Insight(
                icon: "stopwatch",
                text: "\(names[0]): lap \(laps[0].lap_number) in \(fmtLap(durs[0]))."))
        } else {
            var parts = ["\(names[fast]) \(fmtLap(durs[fast]))"]
            for i in order.dropFirst() { parts.append("\(names[i]) +\(f3(durs[i] - durs[fast]))") }
            insights.append(Insight(icon: "stopwatch",
                                    text: "Fastest lap: " + parts.joined(separator: " · ") + "."))
        }
        
        let nSlow = corners.filter { $0.kind == .slow }.count
        let nMed = corners.filter { $0.kind == .medium }.count
        let nFast = corners.filter { $0.kind == .fast }.count
        let source = official ? "" : " (detected from telemetry)"
        insights.append(Insight(
            icon: "map",
            text: "The lap has \(cornerCount) \(cornerCount == 1 ? "corner" : "corners")\(source): \(nSlow) slow, \(nMed) medium, \(nFast) fast, plus \(straights.count) full-throttle \(straights.count == 1 ? "straight" : "straights") over \(Int(Tune.straightMinMeters)) m."))
        
        for t in traces {
            guard let where_ = t.missingText(grid) else { continue }
            insights.append(Insight(icon: "exclamationmark.triangle", text: "\(t.name): no telemetry at \(where_). Times inside are rough estimates and speeds are unknown."))
        }

        // Dove si guadagna e dove si perde, raccontato con i numeri delle curve
        let win = max(1, Int(300 / step))
        if n0 >= 2 && n > win + 1 {
            for i in order.dropFirst() {
                var maxLoss = (v: 0.0, k: 0)
                var maxGain = (v: 0.0, k: 0)
                for k in 0..<(n - win) where !traces[i].missing[k...(k + win)].contains(true) && !traces[fast].missing[k...(k + win)].contains(true) {
                    let gi = traces[i].time[k + win] - traces[i].time[k]
                    let gf = traces[fast].time[k + win] - traces[fast].time[k]
                    let diff = gi - gf
                    if diff > maxLoss.v { maxLoss = (diff, k) }
                    if -diff > maxGain.v { maxGain = (-diff, k) }
                }
                // Perdita e guadagno attaccati e simili: è quasi sempre l'allineamento tra i due giri, non un fatto
                if abs(maxLoss.k - maxGain.k) < 3 * win, min(maxLoss.v, maxGain.v) > max(maxLoss.v, maxGain.v) / 2 { continue }
                if maxLoss.v >= Tune.minGap {
                    let span = cornerSpan(maxLoss.k, maxLoss.k + win, corners, grid)
                    insights.append(Insight(
                        icon: "arrow.down.right",
                        text: "\(names[i]) loses up to \(f3(maxLoss.v)) s to \(names[fast]) \(span).",
                        span: grid[maxLoss.k]...grid[min(maxLoss.k + win, n - 1)],
                        label: "\(names[i]) loss"))
                }
                if maxGain.v >= Tune.minGap {
                    let span = cornerSpan(maxGain.k, maxGain.k + win, corners, grid)
                    insights.append(Insight(
                        icon: "arrow.up.right",
                        text: "\(names[i]) gains up to \(f3(maxGain.v)) s on \(names[fast]) \(span).",
                        span: grid[maxGain.k]...grid[min(maxGain.k + win, n - 1)],
                        label: "\(names[i]) gain"))
                }
            }
        }
        
        // Tipo di zona: chi vince e di quanto
        for cs in classes where cs.count > 0 {
            let what = cs.kind == .straight ? "Average top speed" : "Average minimum speed"
            let speedList = (0..<n0).map { "\(names[$0]) \(cs.speeds[$0].map { "\(Int($0))" } ?? "–")" }.joined(separator: " · ")
            if n0 == 1 {
                insights.append(Insight(
                    icon: "flag.checkered",
                    text: "\(cs.kind.title) (\(cs.count)): \(what.lowercased()) \(cs.speeds[0].map { "\(Int($0))" } ?? "–") km/h.",
                    kind: cs.kind))
            } else {
                let ord = (0..<n0).sorted { cs.totals[$0] < cs.totals[$1] }
                let best = ord[0]
                let rest = ord.dropFirst().map { "\(names[$0]) +\(f3(cs.totals[$0] - cs.totals[best])) s" }
                    .joined(separator: ", ")
                insights.append(Insight(
                    icon: "flag.checkered",
                    text: "\(cs.kind.title) (\(cs.count)): \(names[best]) is quickest in \(cs.wins[best]) of \(cs.judged)\(cs.judged < cs.count ? " with full telemetry" : ""); \(rest). \(what): \(speedList) km/h.",
                    kind: cs.kind))
            }
        }
        
        // Uso del gas
        func list(_ f: (Int) -> String) -> String {
            (0..<n0).map { "\(names[$0]) \(f($0))" }.joined(separator: " · ")
        }
        insights.append(Insight(
            icon: "gauge.with.dots.needle.100percent",
            text: "Full throttle: " + list { "\(f1(thr[$0].mix.full))%" } + " of the lap."))
        var partialText = "Part throttle: " + list { "\(f1(thr[$0].mix.partial))%" } + " of the lap."
        var partialKind: ZoneKind?
        if n0 >= 2 {
            var bestSpread = 0.0
            var bestWho = 0
            for cs in classes where cs.count > 0 {
                let ps = cs.mixes.map { $0.partial }
                if let mx = ps.max(), let mn = ps.min(), mx - mn > bestSpread {
                    bestSpread = mx - mn
                    partialKind = cs.kind
                    bestWho = ps.firstIndex(of: mx) ?? 0
                }
            }
            if let k = partialKind, bestSpread >= 2 {
                partialText += " Biggest difference \(k == .straight ? "" : "in ")\(k.title.lowercased()): \(names[bestWho]) uses more part throttle."
            } else {
                partialKind = nil
            }
        }
        insights.append(Insight(icon: "slider.horizontal.3", text: partialText, kind: partialKind))
        insights.append(Insight(
            icon: "arrow.down.to.line",
            text: "Lifts without braking (count, average length): "
            + list { "\(thr[$0].liftEvents) (\(Int(thr[$0].liftAvg)) m)" }
            + ". Lifts before braking: "
            + list { "\(thr[$0].coastBeforeBrake)" } + "."))
        insights.append(Insight(
            icon: "exclamationmark.octagon",
            text: "Braking zones (count, average length): "
            + list { "\(thr[$0].brakeZones) (\(Int(thr[$0].brakeAvg)) m)" } + "."))
        if !corners.isEmpty {
            insights.append(Insight(
                icon: "arrow.up.forward",
                text: "Throttle on corner exit (150 m after the apex): " + list { "\(Int(exitAvg[$0]))%" } + " on average."))
        }
        insights.append(Insight(
            icon: "speedometer",
            text: "Top speed: " + list { statsArr[$0].topText } + " km/h."))
        
        // --- Meteo al momento del giro
        var note: String?
        if let start = laps[0].date_start,
           let w = weather.min(by: { abs($0.date.timeIntervalSince(start)) < abs($1.date.timeIntervalSince(start)) }) {
            var parts: [String] = []
            if let t = w.track_temperature { parts.append("Track \(Int(t))°C") }
            if let t = w.air_temperature { parts.append("Air \(Int(t))°C") }
            if let h = w.humidity { parts.append("Humidity \(Int(h))%") }
            if let ws = w.wind_speed { parts.append("Wind \(f1(ws)) m/s") }
            if let r = w.rainfall, r > 0 { parts.append("Rain") }
            if !parts.isEmpty { note = (drivers.contains { $0.isGuest } ? "\(names[0]): " : "") + parts.joined(separator: " · ") }
        }
        
        return Comparison(
            step: step, length: length, grid: grid, traces: traces,
            sectorMarks: marks, mini: mini, lead: lead, hasLocation: hasLoc,
            stats: statsArr, insights: insights,
            corners: corners, cornerCount: cornerCount, officialCorners: official,
            straights: straights, links: links, classes: classes, thr: thr, weatherNote: note,
            samples: raws.indices.map { (anchor.distances[$0], raws[$0].speed) })
    }
    
    // MARK: Qualifica
    
    static func stintCompound(_ stints: [Stint], driver: Int, lap: Int) -> String? {
        stints.first {
            $0.driver_number == driver && ($0.lap_start ?? 0) <= lap && lap <= ($0.lap_end ?? Int.max)
        }?.compound
    }
    
    static func quali(laps: [Lap], stints: [Stint], rc: [RaceControl], drivers: [Driver]) -> QualiResult {
        let deleted = Analyzer.deleted(rc, laps)
        let byDriver = Dictionary(drivers.map { ($0.driver_number, $0) }, uniquingKeysWith: { a, _ in a })
        let colors = teamColors(drivers)
        
        // Giri validi: esclusi uscite dai box e rientri
        var skip = Set<Int>()
        for l in laps where l.is_pit_out_lap == true {
            if let d = l.driver_number {
                skip.insert(d * 1000 + l.lap_number)
                skip.insert(d * 1000 + l.lap_number - 1)
            }
        }
        let valid = laps.filter { l -> Bool in
            guard let d = l.driver_number, l.lap_duration != nil, l.date_start != nil else { return false }
            if deleted.contains(LapRef(driver: d, lap: l.lap_number)) { return false }
            return !skip.contains(d * 1000 + l.lap_number)
        }
        
        // Segmenti: dalle bandiere a scacchi, altrimenti dalle pause tra i giri
        let chequered = rc.filter {
            ($0.flag ?? "").uppercased() == "CHEQUERED" && $0.driver_number == nil
        }.map { $0.date }.sorted()
        var flags: [Date] = []
        for d in chequered {
            if let last = flags.last, d.timeIntervalSince(last) < 300 { continue }
            flags.append(d)
        }
        var bounds: [Date] = []
        var note = ""
        if flags.count >= 3 {
            bounds = Array(flags.prefix(3))
            note = "Parts inferred from the chequered flags."
        } else {
            let starts = valid.compactMap { $0.date_start }.sorted()
            var gaps: [(Double, Date)] = []
            if starts.count > 1 {
                for i in 1..<starts.count {
                    let g = starts[i].timeIntervalSince(starts[i - 1])
                    if g > 240 { gaps.append((g, starts[i - 1].addingTimeInterval(g / 2))) }
                }
            }
            gaps.sort { $0.0 > $1.0 }
            if gaps.count >= 2 {
                bounds = [gaps[0].1, gaps[1].1].sorted() + [Date.distantFuture]
                note = "Parts inferred from the pauses between laps (estimated)."
            }
        }
        let segCount = bounds.isEmpty ? 1 : 3
        if bounds.isEmpty {
            note = "The three parts were not detected: the whole session is shown as one."
        }
        
        func segIndex(_ date: Date) -> Int {
            for (i, b) in bounds.enumerated() where date <= b { return i }
            return bounds.count
        }
        
        var perSeg: [[Lap]] = Array(repeating: [], count: segCount)
        for l in valid {
            guard let ds = l.date_start else { continue }
            let i = bounds.isEmpty ? 0 : segIndex(ds)
            if i < segCount { perSeg[i].append(l) }
        }
        
        var perDriver: [Int: [[QLap]]] = [:]
        for s in 0..<segCount {
            guard let segBest = perSeg[s].compactMap({ $0.lap_duration }).min() else { continue }
            let ok = perSeg[s].filter { ($0.lap_duration ?? .infinity) <= segBest * Tune.outlier }
            for l in ok {
                guard let d = l.driver_number, let t = l.lap_duration else { continue }
                var arr: [[QLap]] = perDriver[d] ?? Array(repeating: [], count: segCount)
                arr[s].append(QLap(lap: l.lap_number, time: t,
                                   s1: l.duration_sector_1, s2: l.duration_sector_2, s3: l.duration_sector_3))
                perDriver[d] = arr
            }
        }
        
        var rows: [QualiRow] = []
        for (d, segLaps) in perDriver {
            guard let drv = byDriver[d] else { continue }
            let comps: [String?] = segLaps.map { ls -> String? in
                guard let b = ls.min(by: { $0.time < $1.time }) else { return nil }
                return stintCompound(stints, driver: d, lap: b.lap)
            }
            rows.append(QualiRow(driver: drv, color: colors[d] ?? .gray, segLaps: segLaps, compounds: comps))
        }
        rows.sort { x, y in
            let sx = x.lastSegment ?? 0
            let sy = y.lastSegment ?? 0
            if sx != sy { return sx > sy }
            return (x.best(sx)?.time ?? .infinity) < (y.best(sy)?.time ?? .infinity)
        }
        return QualiResult(rows: rows, segments: segCount, note: note)
    }
    
    // MARK: Passo gara / long run
    
    static func pace(_ s: SessionLaps) -> PaceAnalysis {
        let (laps, stints, drivers, keep) = (s.laps, s.stints, s.drivers, s.clean)
        let colors = teamColors(drivers)
        let grouped = Dictionary(grouping: laps.filter { $0.driver_number != nil }) { $0.driver_number ?? 0 }
        var out: [DriverPace] = []
        
        for drv in drivers {
            guard let dl = grouped[drv.driver_number] else { continue }
            let sorted = dl.sorted { $0.lap_number < $1.lap_number }
            let clean = sorted.filter { keep.contains(LapRef(driver: drv.driver_number, lap: $0.lap_number)) }
            guard clean.count >= 3 else { continue }
            
            let dStints = stints
                .filter { $0.driver_number == drv.driver_number }
                .sorted { ($0.stint_number ?? 0) < ($1.stint_number ?? 0) }
            let color = colors[drv.driver_number] ?? .gray
            let firstLap = clean.first?.lap_number ?? 1
            
            var paceLaps: [PaceLap] = []
            for l in clean {
                guard let t = l.lap_duration else { continue }
                let si = dStints.firstIndex {
                    ($0.lap_start ?? 0) <= l.lap_number && l.lap_number <= ($0.lap_end ?? Int.max)
                }
                if let si {
                    let st = dStints[si]
                    let age = (st.tyre_age_at_start ?? 0) + l.lap_number - (st.lap_start ?? l.lap_number)
                    paceLaps.append(PaceLap(lap: l.lap_number, time: t,
                                            compound: normCompound(st.compound),
                                            tyreAge: age, stint: si))
                } else {
                    paceLaps.append(PaceLap(lap: l.lap_number, time: t, compound: "UNKNOWN",
                                            tyreAge: l.lap_number - firstLap, stint: -1))
                }
            }
            
            var infos: [StintInfo] = []
            let byStint = Dictionary(grouping: paceLaps) { $0.stint }
            for (si, group) in byStint.sorted(by: { $0.key < $1.key }) {
                let st: Stint? = si >= 0 ? dStints[si] : nil
                let ordered = group.sorted { $0.lap < $1.lap }
                infos.append(StintInfo(
                    id: "\(drv.driver_number)-\(si)",
                    driverNumber: drv.driver_number,
                    name: drv.label,
                    color: color,
                    compound: ordered.first?.compound ?? "UNKNOWN",
                    lapStart: st?.lap_start ?? ordered.first?.lap ?? 0,
                    lapEnd: st?.lap_end ?? ordered.last?.lap ?? 0,
                    laps: ordered))
            }
            
            let lastLap = sorted.last?.lap_number ?? 0
            var bars: [StintBar] = []
            for (i, st) in dStints.enumerated() {
                bars.append(StintBar(
                    id: "\(drv.driver_number)-bar\(i)", name: drv.label,
                    compound: normCompound(st.compound),
                    start: st.lap_start ?? 1, end: st.lap_end ?? lastLap,
                    driverId: drv.driver_number))
            }
            
            let times = paceLaps.map { $0.time }.sorted()
            out.append(DriverPace(
                driver: drv, color: color, clean: paceLaps,
                median: percentile(times, 0.5),
                mean: times.reduce(0, +) / Double(max(times.count, 1)),
                best: times.first ?? 0,
                q1: percentile(times, 0.25), q3: percentile(times, 0.75),
                lo: times.first ?? 0, hi: times.last ?? 0,
                stints: infos, bars: bars))
        }
        out.sort { $0.median < $1.median }
        let total = laps.map { $0.lap_number }.max() ?? 0
        return PaceAnalysis(drivers: out, totalLaps: total, fuel: s.fuel.mid, hasControl: s.hasControl)
    }
    
    // MARK: Aerodinamica (Downforce Map)
    
    static func aero(laps: [Lap], rc: [RaceControl], drivers: [Driver]) -> [AeroPoint] {
        let deleted = Analyzer.deleted(rc, laps)            // un giro cancellato non è il migliore di nessuno
        let push = TopSpeeds.pushLaps(laps.compactMap { l in
            guard let d = l.driver_number, let t = l.lap_duration else { return nil }
            return (LapRef(driver: d, lap: l.lap_number), t)
        })
        let colors = teamColors(drivers)
        let byDriver = Dictionary(drivers.map { ($0.driver_number, $0) }, uniquingKeysWith: { a, _ in a })
        var skip = Set<Int>()
        for l in laps where l.is_pit_out_lap == true {
            if let d = l.driver_number {
                skip.insert(d * 1000 + l.lap_number)
                skip.insert(d * 1000 + l.lap_number - 1)
            }
        }
        func top(_ l: Lap) -> Double? {
            l.st_speed
        }
        let grouped = Dictionary(grouping: laps.filter { $0.driver_number != nil }) { $0.driver_number ?? 0 }
        var out: [AeroPoint] = []
        for (d, ls) in grouped {
            guard let drv = byDriver[d] else { continue }
            let valid = ls.filter { $0.lap_duration != nil && !skip.contains(d * 1000 + $0.lap_number) && !deleted.contains(LapRef(driver: d, lap: $0.lap_number)) }
            guard let best = valid.min(by: { ($0.lap_duration ?? .infinity) < ($1.lap_duration ?? .infinity) }),
                  let t = best.lap_duration else { continue }
            let traps: [Double] = ls.filter { push.contains(LapRef(driver: d, lap: $0.lap_number)) }.compactMap { top($0) }
            guard let topSes = ls.compactMap({ top($0) }).max(), let topLap = RobustStats.median(traps) ?? top(best) else { continue }
            out.append(AeroPoint(driver: drv, color: colors[d] ?? .gray, team: drv.team_name ?? "—",
                                 lap: best.lap_number, time: t, topLap: topLap, topSession: topSes))
        }
        return out.sorted { $0.time < $1.time }
    }
}
