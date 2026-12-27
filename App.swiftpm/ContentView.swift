import SwiftUI
import Charts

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

// MARK: - Fondi e pulsanti

extension View {
    /// Riquadro di dati: fondo pieno, bordo sottile, angoli vivi.
    func panel() -> some View {
        self.background(Theme.panel).overlay(Rectangle().strokeBorder(Theme.line))
    }
    
    func flat(tint: Color? = nil) -> some View {
        self.background((tint ?? .white).opacity(tint == nil ? 0.07 : 0.35), in: RoundedRectangle(cornerRadius: 4))
    }
    
    /// Riquadro standard: larghezza piena e altezza che si adatta a quello accanto.
    func card() -> some View {
        self.padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .panel()
    }
}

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
}

enum Channel: String, CaseIterable, Hashable {
    case speed, throttle, brake, gear, rpm, accel
    
    var title: String {
        switch self {
        case .speed: return "Velocità"
        case .throttle: return "Acceleratore"
        case .brake: return "Freno"
        case .gear: return "Marcia"
        case .rpm: return "Giri motore"
        case .accel: return "Acc. longitudinale (stimata)"
        }
    }
    
    var unit: String {
        switch self {
        case .speed: return "km/h"
        case .throttle, .brake: return "%"
        case .gear: return ""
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
        case .brake: return v > 0 ? "FRENO" : "—"
        case .gear: return "\(Int(v))ª"
        case .rpm: return "\(Int(v))"
        case .accel: return String(format: "%+.1f g", v)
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
        case .slow: return "Curve lente"
        case .medium: return "Curve medie"
        case .fast: return "Curve veloci"
        case .straight: return "Rettilinei"
        }
    }
    var short: String {
        switch self {
        case .slow: return "L"
        case .medium: return "M"
        case .fast: return "V"
        case .straight: return "R"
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
    let exits: [Double]       // gas medio nei 150 m dopo l'apice
    var id: Int { ord }
    var label: String { "\(number)\(letter)" }
    var winner: Int { times.indices.min(by: { times[$0] < times[$1] }) ?? 0 }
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
    let wins: [Int]
    let totals: [Double]      // somma dei tempi nelle zone, per pilota
    let speeds: [Double]      // vel. minima media (curve) o di punta media (rettilinei)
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
    let hasLocation: Bool
    let stats: [LapStats]
    let insights: [Insight]
    let corners: [Corner]
    let cornerCount: Int
    let officialCorners: Bool
    let straights: [Straight]
    let classes: [ClassStat]
    let thr: [ThrottleStats]
    let weatherNote: String?
    var energy: [[EnergyEvent]] = []     // indizi per pilota, solo dal 2026
    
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
        if kind == .straight { return straights.map { $0.lo...$0.hi } }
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
    let color: Color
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
    let rows: [QualiRow]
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
    let color: Color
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
        let n = Double(xs.count)
        let mx = xs.reduce(0, +) / n
        let my = ys.reduce(0, +) / n
        var sxx = 0.0, sxy = 0.0
        for i in 0..<xs.count {
            sxx += (xs[i] - mx) * (xs[i] - mx)
            sxy += (xs[i] - mx) * (ys[i] - my)
        }
        guard sxx > 0 else { return nil }
        let slope = sxy / sxx
        return (slope, my - slope * mx)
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
    let color: Color
    let clean: [PaceLap]
    let median: Double
    let mean: Double
    let best: Double
    let q1: Double
    let q3: Double
    let lo: Double
    let hi: Double
    let stints: [StintInfo]
    let bars: [StintBar]
    var id: Int { driver.driver_number }
    var name: String { driver.label }
}

struct PaceAnalysis {
    let drivers: [DriverPace]
    let totalLaps: Int
}

struct AeroPoint: Identifiable {
    let driver: Driver
    let color: Color
    let team: String
    let lap: Int
    let time: Double
    let topLap: Double
    let topSession: Double
    var id: Int { driver.driver_number }
}

struct AeroResult {
    let points: [AeroPoint]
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
        // Senza velocità la distanza non si può integrare: quel campione si salta
        let cs = car.filter { CarReading.speed($0.speed) != nil }.sorted { $0.date < $1.date }
        guard cs.count > 20 else { return nil }
        let ls = loc.sorted { $0.date < $1.date }
        
        var r = RawTrace()
        r.hasLocation = ls.count > 20
        var li = 0
        var prevT = 0.0
        var prevV = cs[0].speed ?? 0
        var dist = 0.0
        // Una lettura mancante (104 nel feed) vale l'ultima buona, non "a fondo"
        var gas = 0.0
        var brk = 0.0
        
        func add(_ t: Double, _ s: CarSample) {
            r.t.append(t)
            r.d.append(dist)
            r.speed.append(s.speed ?? 0)
            gas = CarReading.throttle(s.throttle) ?? gas
            brk = CarReading.brake(s.brake) ?? brk
            r.throttle.append(gas)
            r.brake.append(brk)
            r.gear.append(s.n_gear ?? 0)
            r.rpm.append(s.rpm ?? 0)
            r.drs.append(s.drs ?? 0)
            if r.hasLocation {
                while li + 1 < ls.count &&
                        abs(ls[li + 1].date.timeIntervalSince(s.date)) <= abs(ls[li].date.timeIntervalSince(s.date)) {
                    li += 1
                }
                r.x.append(ls[li].x ?? 0)
                r.y.append(ls[li].y ?? 0)
            } else {
                r.x.append(0)
                r.y.append(0)
            }
        }
        
        add(0, cs[0])
        for s in cs {
            let t = max(s.date.timeIntervalSince(start), prevT)
            let v = s.speed ?? 0
            dist += (prevV + v) / 2 / 3.6 * (t - prevT)
            prevT = t
            prevV = v
            add(t, s)
        }
        if prevT < dur, let last = cs.last {
            dist += prevV / 3.6 * (dur - prevT)
            add(dur, last)
        }
        return r
    }
    
    static func stats(_ t: Trace, lap: Lap, stints: [Stint], length: Double) -> LapStats {
        let n = Double(max(t.speed.count, 1))
        let full = Double(t.throttle.filter { $0 >= Tune.fullThrottle }.count) / n * 100
        let brk = Double(t.brake.filter { $0 > 0 }.count) / n * 100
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
            top: t.speed.max() ?? 0, low: t.speed.min() ?? 0,
            avg: length / max(t.lapTime, 1) * 3.6,
            fullThrottle: full, braking: brk, trap: lap.st_speed,
            sectors: [lap.duration_sector_1, lap.duration_sector_2, lap.duration_sector_3],
            compound: compound, tyreAge: age)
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
    
    /// Associa le curve ufficiali (numero e posizione) ai punti della traccia di riferimento.
    static func mapOfficial(_ oc: [OfficialCorner], _ ref: Trace) -> [(num: Int, letter: String, idx: Int)]? {
        var out: [(num: Int, letter: String, idx: Int)] = []
        var dists: [Double] = []
        for c in oc {
            guard let num = c.number, let x = c.trackPosition?.x, let y = c.trackPosition?.y else { continue }
            var best = 0
            var bd = Double.infinity
            for k in 0..<ref.x.count {
                let dx = ref.x[k] - x
                let dy = ref.y[k] - y
                let d = dx * dx + dy * dy
                if d < bd { bd = d; best = k }
            }
            out.append((num: num, letter: c.letter ?? "", idx: best))
            dists.append(bd.squareRoot())
        }
        guard out.count >= 3 else { return nil }
        // Se le coordinate non combaciano con la traccia, meglio ignorare i dati ufficiali
        return percentile(dists.sorted(), 0.5) < 800 ? out : nil
    }
    
    static func throttleStats(_ t: Trace, step: Double, exit: Double) -> ThrottleStats {
        let n = t.speed.count
        var acc = MixAcc()
        for k in 0..<n { acc.add(t, k) }
        let liftFlags = (0..<n).map { t.brake[$0] == 0 && t.throttle[$0] <= Tune.liftThrottle }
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
        let brakeRuns = runs((0..<n).map { t.brake[$0] > 0 }, minLen: 2)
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
        if inside.count == 1 { return "in curva \(inside[0].label)" }
        if inside.count > 1, let first = inside.first, let last = inside.last {
            return "dalla curva \(first.label) alla curva \(last.label)"
        }
        let prev = corners.last(where: { $0.index < s })
        let next = corners.first(where: { $0.index > e })
        switch (prev, next) {
        case let (p?, n?):
            return "sul tratto tra la curva \(p.label) e la curva \(n.label)"
        case let (p?, nil):
            return "dopo la curva \(p.label), verso il traguardo"
        case let (nil, n?):
            return "dal traguardo alla curva \(n.label)"
        default:
            return "tra \(f2(grid[s] / 1000)) e \(f2(grid[min(e, grid.count - 1)] / 1000)) km"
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
                y: grid.map { interp(dd, raw.y, at: $0) }))
        }
        let names = traces.map { $0.name }
        let hasLoc = raws[0].hasLocation && ((traces[0].x.max() ?? 0) - (traces[0].x.min() ?? 0)) > 10
        
        // Mini-settori: chi è più veloce in ogni tratto
        let N = 40
        var winners = [Int](repeating: 0, count: N)
        for m in 0..<N {
            let s = m * (n - 1) / N
            let e = (m + 1) * (n - 1) / N
            var bestI = 0
            var bestT = Double.infinity
            for i in 0..<n0 {
                let t = traces[i].time[e] - traces[i].time[s]
                if t < bestT { bestT = t; bestI = i }
            }
            winners[m] = bestI
        }
        let mini = (0..<n).map { winners[min(N - 1, $0 * N / max(n - 1, 1))] }
        
        // Confini dei settori: comuni a tutti, oppure dal giro del primo pilota se a qualcuno mancano
        var marks = anchor.boundaries
        if marks.isEmpty, let s1 = laps[0].duration_sector_1, let s2 = laps[0].duration_sector_2 {
            marks = [interp(traces[0].time, grid, at: s1), interp(traces[0].time, grid, at: s1 + s2)]
        }
        
        let statsArr = (0..<n0).map { stats(traces[$0], lap: laps[$0], stints: stints[$0], length: length) }
        
        // --- Curve: ufficiali (se combaciano con la traccia) oppure rilevate dalla velocità
        var cornerPts: [(num: Int, letter: String, idx: Int)] = []
        var official = false
        if hasLoc, !officialCorners.isEmpty, let mapped = mapOfficial(officialCorners, traces[0]) {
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
                    cornerPts.append((num: cornerPts.count + 1, letter: "", idx: i))
                    i += w
                } else {
                    i += 1
                }
            }
        }
        cornerPts.sort { $0.idx < $1.idx }
        
        var corners: [Corner] = []
        for (j, p) in cornerPts.enumerated() {
            var hw = 10
            if j > 0 { hw = min(hw, max(2, (p.idx - cornerPts[j - 1].idx) / 2)) }
            if j < cornerPts.count - 1 { hw = min(hw, max(2, (cornerPts[j + 1].idx - p.idx) / 2)) }
            let lo = max(0, p.idx - hw)
            let hi = min(n - 1, p.idx + hw)
            let mins = traces.map { $0.speed[lo...hi].min() ?? 0 }
            let ztimes = traces.map { $0.time[hi] - $0.time[lo] }
            let exitEnd = min(n - 1, p.idx + 10)
            let exCount = Double(exitEnd - p.idx + 1)
            let exits = traces.map { $0.throttle[p.idx...exitEnd].reduce(0, +) / exCount }
            let meanMin = mins.reduce(0, +) / Double(n0)
            corners.append(Corner(
                ord: j, number: p.num, letter: p.letter, index: p.idx, lo: lo, hi: hi,
                distance: grid[p.idx], kind: zoneKind(forMinSpeed: meanMin),
                minSpeeds: mins, times: ztimes, exits: exits))
        }
        let cornerCount = official ? Set(corners.map { $0.number }).count : corners.count
        
        // --- Rettilinei: gas a fondo per tutti, almeno 300 m
        let straightMin = max(2, Int(Tune.straightMinMeters / step))
        let fullFlags = (0..<n).map { k -> Bool in
            var sum = 0.0
            for t in traces {
                if t.brake[k] > 0 { return false }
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
                tops: traces.map { $0.speed[s...e].max() ?? 0 }))
        }
        
        // --- Statistiche per tipo di zona
        var cnt: [ZoneKind: Int] = [:]
        var winsK: [ZoneKind: [Int]] = [:]
        var totK: [ZoneKind: [Double]] = [:]
        var spdK: [ZoneKind: [Double]] = [:]
        var accK: [ZoneKind: [MixAcc]] = [:]
        
        func tally(_ k: ZoneKind, lo: Int, hi: Int, times: [Double], speeds: [Double]) {
            cnt[k, default: 0] += 1
            var w = winsK[k] ?? [Int](repeating: 0, count: n0)
            if let wi = times.indices.min(by: { times[$0] < times[$1] }) { w[wi] += 1 }
            winsK[k] = w
            var t = totK[k] ?? [Double](repeating: 0, count: n0)
            var s = spdK[k] ?? [Double](repeating: 0, count: n0)
            var a = accK[k] ?? [MixAcc](repeating: MixAcc(), count: n0)
            for i in 0..<n0 {
                t[i] += times[i]
                s[i] += speeds[i]
                for p in lo...hi { a[i].add(traces[i], p) }
            }
            totK[k] = t
            spdK[k] = s
            accK[k] = a
        }
        
        for c in corners {
            tally(c.kind, lo: c.lo, hi: c.hi, times: c.times, speeds: c.minSpeeds)
        }
        for s in straights {
            tally(.straight, lo: s.lo, hi: s.hi, times: s.times, speeds: s.tops)
        }
        
        let classes = ZoneKind.allCases.map { zk -> ClassStat in
            let c = cnt[zk] ?? 0
            let cd = Double(max(c, 1))
            return ClassStat(
                kind: zk, count: c,
                wins: winsK[zk] ?? [Int](repeating: 0, count: n0),
                totals: totK[zk] ?? [Double](repeating: 0, count: n0),
                speeds: (spdK[zk] ?? [Double](repeating: 0, count: n0)).map { $0 / cd },
                mixes: (accK[zk] ?? [MixAcc](repeating: MixAcc(), count: n0)).map { $0.mix })
        }
        
        let exitAvg = (0..<n0).map { i -> Double in
            corners.isEmpty ? 0 : corners.map { $0.exits[i] }.reduce(0, +) / Double(corners.count)
        }
        let thr = (0..<n0).map { throttleStats(traces[$0], step: step, exit: exitAvg[$0]) }
        
        // --- Insight
        var insights: [Insight] = []
        let order = (0..<n0).sorted { durs[$0] < durs[$1] }
        let fast = order[0]
        
        if n0 == 1 {
            insights.append(Insight(
                icon: "stopwatch",
                text: "\(names[0]): giro \(laps[0].lap_number) in \(fmtLap(durs[0]))."))
        } else {
            var parts = ["\(names[fast]) \(fmtLap(durs[fast]))"]
            for i in order.dropFirst() { parts.append("\(names[i]) +\(f3(durs[i] - durs[fast]))") }
            insights.append(Insight(icon: "stopwatch",
                                    text: "Giro più veloce: " + parts.joined(separator: " · ") + "."))
        }
        
        let nSlow = corners.filter { $0.kind == .slow }.count
        let nMed = corners.filter { $0.kind == .medium }.count
        let nFast = corners.filter { $0.kind == .fast }.count
        let source = official ? "" : " (rilevate dalla telemetria)"
        insights.append(Insight(
            icon: "map",
            text: "Il giro ha \(cornerCount) curve\(source): \(nSlow) lente, \(nMed) medie, \(nFast) veloci, più \(straights.count) rettilinei a gas pieno oltre \(Int(Tune.straightMinMeters)) m."))
        
        // Dove si guadagna e dove si perde, raccontato con i numeri delle curve
        let win = max(1, Int(300 / step))
        if n0 >= 2 && n > win + 1 {
            for i in order.dropFirst() {
                var maxLoss = (v: 0.0, k: 0)
                var maxGain = (v: 0.0, k: 0)
                for k in 0..<(n - win) {
                    let gi = traces[i].time[k + win] - traces[i].time[k]
                    let gf = traces[fast].time[k + win] - traces[fast].time[k]
                    let diff = gi - gf
                    if diff > maxLoss.v { maxLoss = (diff, k) }
                    if -diff > maxGain.v { maxGain = (-diff, k) }
                }
                if maxLoss.v >= Tune.minGap {
                    let span = cornerSpan(maxLoss.k, maxLoss.k + win, corners, grid)
                    insights.append(Insight(
                        icon: "arrow.down.right",
                        text: "\(names[i]) perde fino a \(f3(maxLoss.v)) s da \(names[fast]) \(span).",
                        span: grid[maxLoss.k]...grid[min(maxLoss.k + win, n - 1)],
                        label: "Perdita \(names[i])"))
                }
                if maxGain.v >= Tune.minGap {
                    let span = cornerSpan(maxGain.k, maxGain.k + win, corners, grid)
                    insights.append(Insight(
                        icon: "arrow.up.right",
                        text: "\(names[i]) recupera fino a \(f3(maxGain.v)) s su \(names[fast]) \(span).",
                        span: grid[maxGain.k]...grid[min(maxGain.k + win, n - 1)],
                        label: "Recupero \(names[i])"))
                }
            }
        }
        
        // Tipo di zona: chi vince e di quanto
        for cs in classes where cs.count > 0 {
            let what = cs.kind == .straight ? "Velocità di punta media" : "Velocità minima media"
            let speedList = (0..<n0).map { "\(names[$0]) \(Int(cs.speeds[$0]))" }.joined(separator: " · ")
            if n0 == 1 {
                insights.append(Insight(
                    icon: "flag.checkered",
                    text: "\(cs.kind.title) (\(cs.count)): \(what.lowercased()) \(Int(cs.speeds[0])) km/h.",
                    kind: cs.kind))
            } else {
                let ord = (0..<n0).sorted { cs.totals[$0] < cs.totals[$1] }
                let best = ord[0]
                let rest = ord.dropFirst().map { "\(names[$0]) +\(f3(cs.totals[$0] - cs.totals[best])) s" }
                    .joined(separator: ", ")
                insights.append(Insight(
                    icon: "flag.checkered",
                    text: "\(cs.kind.title) (\(cs.count)): \(names[best]) è il più veloce in \(cs.wins[best]) su \(cs.count); \(rest). \(what): \(speedList) km/h.",
                    kind: cs.kind))
            }
        }
        
        // Uso del gas
        func list(_ f: (Int) -> String) -> String {
            (0..<n0).map { "\(names[$0]) \(f($0))" }.joined(separator: " · ")
        }
        insights.append(Insight(
            icon: "gauge.with.dots.needle.100percent",
            text: "Gas a fondo: " + list { "\(f1(thr[$0].mix.full))%" } + " del giro."))
        var partialText = "Parzializzazione: " + list { "\(f1(thr[$0].mix.partial))%" } + " del giro."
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
                partialText += " Differenza maggiore nelle \(k.title.lowercased()): \(names[bestWho]) parzializza di più."
            } else {
                partialKind = nil
            }
        }
        insights.append(Insight(icon: "slider.horizontal.3", text: partialText, kind: partialKind))
        insights.append(Insight(
            icon: "arrow.down.to.line",
            text: "Lift senza frenare (numero, lunghezza media): "
            + list { "\(thr[$0].liftEvents) (\(Int(thr[$0].liftAvg)) m)" }
            + ". Lift prima della frenata: "
            + list { "\(thr[$0].coastBeforeBrake)" } + "."))
        insights.append(Insight(
            icon: "exclamationmark.octagon",
            text: "Frenate (numero, lunghezza media): "
            + list { "\(thr[$0].brakeZones) (\(Int(thr[$0].brakeAvg)) m)" } + "."))
        if !corners.isEmpty {
            insights.append(Insight(
                icon: "arrow.up.forward",
                text: "Gas in uscita di curva (150 m dopo l'apice): " + list { "\(Int(exitAvg[$0]))%" } + " in media."))
        }
        insights.append(Insight(
            icon: "speedometer",
            text: "Velocità massima: " + list { "\(Int(statsArr[$0].top))" } + " km/h."))
        
        // --- Meteo al momento del giro
        var note: String?
        if let start = laps[0].date_start,
           let w = weather.min(by: { abs($0.date.timeIntervalSince(start)) < abs($1.date.timeIntervalSince(start)) }) {
            var parts: [String] = []
            if let t = w.track_temperature { parts.append("Pista \(Int(t))°C") }
            if let t = w.air_temperature { parts.append("Aria \(Int(t))°C") }
            if let h = w.humidity { parts.append("Umidità \(Int(h))%") }
            if let ws = w.wind_speed { parts.append("Vento \(f1(ws)) m/s") }
            if let r = w.rainfall, r > 0 { parts.append("Pioggia") }
            if !parts.isEmpty { note = parts.joined(separator: " · ") }
        }
        
        return Comparison(
            step: step, length: length, grid: grid, traces: traces,
            sectorMarks: marks, mini: mini, hasLocation: hasLoc,
            stats: statsArr, insights: insights,
            corners: corners, cornerCount: cornerCount, officialCorners: official,
            straights: straights, classes: classes, thr: thr, weatherNote: note)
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
            note = "Segmenti dedotti dalle bandiere a scacchi di Q1, Q2 e Q3."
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
                note = "Segmenti dedotti dalle pause tra i giri (stima)."
            }
        }
        let segCount = bounds.isEmpty ? 1 : 3
        if bounds.isEmpty {
            note = "Segmenti Q1/Q2/Q3 non rilevati: mostro l'intera sessione come un unico segmento."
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
    
    static func pace(laps: [Lap], stints: [Stint], drivers: [Driver]) -> PaceAnalysis {
        let colors = teamColors(drivers)
        let grouped = Dictionary(grouping: laps.filter { $0.driver_number != nil }) { $0.driver_number ?? 0 }
        var out: [DriverPace] = []
        
        for drv in drivers {
            guard let dl = grouped[drv.driver_number] else { continue }
            let sorted = dl.sorted { $0.lap_number < $1.lap_number }
            let pitOut = Set(sorted.filter { $0.is_pit_out_lap == true }.map { $0.lap_number })
            var excl = pitOut
            for p in pitOut { excl.insert(p - 1) }
            excl.insert(1)
            let cand = sorted.filter { $0.lap_duration != nil && !excl.contains($0.lap_number) }
            guard cand.count >= 3 else { continue }
            let med = percentile(cand.compactMap { $0.lap_duration }.sorted(), 0.5)
            let clean = cand.filter { ($0.lap_duration ?? .infinity) <= med * Tune.outlier }
            guard !clean.isEmpty else { continue }
            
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
        return PaceAnalysis(drivers: out, totalLaps: total)
    }
    
    // MARK: Aerodinamica (Downforce Map)
    
    static func aero(laps: [Lap], drivers: [Driver]) -> [AeroPoint] {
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
            [l.st_speed, l.i1_speed, l.i2_speed].compactMap { $0 }.max()
        }
        let grouped = Dictionary(grouping: laps.filter { $0.driver_number != nil }) { $0.driver_number ?? 0 }
        var out: [AeroPoint] = []
        for (d, ls) in grouped {
            guard let drv = byDriver[d] else { continue }
            let valid = ls.filter { $0.lap_duration != nil && !skip.contains(d * 1000 + $0.lap_number) }
            guard let best = valid.min(by: { ($0.lap_duration ?? .infinity) < ($1.lap_duration ?? .infinity) }),
                  let t = best.lap_duration else { continue }
            let topSession = ls.compactMap { top($0) }.max()
            guard let topSes = topSession, let topLap = top(best) ?? topSession else { continue }
            out.append(AeroPoint(driver: drv, color: colors[d] ?? .gray, team: drv.team_name ?? "—",
                                 lap: best.lap_number, time: t, topLap: topLap, topSession: topSes))
        }
        return out.sorted { $0.time < $1.time }
    }
}

// MARK: - Componenti comuni

struct ExpandButton: View {
    let action: (() -> Void)?
    
    var body: some View {
        if let action {
            Button(action: action) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2.weight(.semibold))
                    .padding(5)
                    .flat()
            }
            .buttonStyle(.plain)
        }
    }
}

/// Icona (i) con la spiegazione del widget in un popover
struct InfoButton: View {
    let text: String
    @State private var show = false
    
    var body: some View {
        Button { show = true } label: {
            Image(systemName: "info.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $show) {
            Text(text)
                .font(.subheadline)
                .padding(8)
                .frame(maxWidth: 340, alignment: .leading)
                .presentationCompactAdaptation(.popover)
        }
    }
}

struct CardHeader<Trailing: View>: View {
    let title: String
    let unit: String
    let info: String?
    let onExpand: (() -> Void)?
    let trailing: Trailing
    
    init(title: String, unit: String = "", info: String? = nil, onExpand: (() -> Void)?,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.unit = unit
        self.info = info
        self.onExpand = onExpand
        self.trailing = trailing()
    }
    
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            if let info { InfoButton(text: info) }
            Spacer(minLength: 4)
            trailing
            ExpandButton(action: onExpand)
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(title: String, unit: String = "", info: String? = nil, onExpand: (() -> Void)?) {
        self.title = title
        self.unit = unit
        self.info = info
        self.onExpand = onExpand
        self.trailing = EmptyView()
    }
}

struct HintCard: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel()
    }
}

struct LoadingCard: View {
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .panel()
    }
}

struct ErrorCard: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel()
    }
}

struct SectionTitle: View {
    let text: String
    let icon: String
    
    var body: some View {
        Label(text, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
    }
}

/// Due widget affiancati (o impilati su schermi stretti), alla stessa altezza.
struct PairRow<L: View, R: View>: View {
    let wide: Bool
    let left: L
    let right: R
    
    init(wide: Bool, @ViewBuilder left: () -> L, @ViewBuilder right: () -> R) {
        self.wide = wide
        self.left = left()
        self.right = right()
    }
    
    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: 6) {
                left
                right
            }
        } else {
            VStack(spacing: 6) {
                left
                right
            }
        }
    }
}

// MARK: - Colore di un pilota

struct DriverColorPicker: View {
    @ObservedObject var vm: ViewModel
    let driver: Driver
    @State private var color: Color = .gray
    
    var body: some View {
        ColorPicker("Colore \(driver.label)", selection: $color, supportsOpacity: false)
            .labelsHidden()
            .onAppear { color = vm.color(for: driver) }
            .onChange(of: color) { _, new in vm.setColor(new, for: driver) }
    }
}

// MARK: - Gomma

struct TyreBadge: View {
    let compound: String?
    let age: Int?
    
    var body: some View {
        if let compound {
            HStack(spacing: 5) {
                ZStack {
                    Circle().strokeBorder(compoundColor(compound), lineWidth: 3).frame(width: 20, height: 20)
                    Text(String(compound.prefix(1)).uppercased()).font(.system(size: 9, weight: .bold))
                }
                if let age { Text(age == 1 ? "1 giro" : "\(age) giri").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

// MARK: - Mappa pista

enum MapMode: String, CaseIterable, Identifiable {
    case dominance, speed, gear, throttle
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dominance: return "Dominio"
        case .speed: return "Velocità"
        case .gear: return "Marce"
        case .throttle: return "Gas"
        }
    }
}

struct MapLayout {
    let pts: [CGPoint]
    let conv: (Double, Double) -> CGPoint
    let center: CGPoint
    
    init(cmp: Comparison, size: CGSize) {
        let pad: CGFloat = min(size.width, size.height) < 260 ? 18 : 26
        let room = CGSize(width: max(size.width - 2 * pad, 1), height: max(size.height - 2 * pad, 1))
        let ref = cmp.traces[0]
        // Si ruota solo se la pista diventa almeno un quarto più grande
        var turn = 0.0
        var fit = Self.box(cmp.traces, 0)
        for step in 1..<12 {
            let a = Double(step) * .pi / 12
            let b = Self.box([ref], a)
            let bigger = Self.scale(b, room) / Self.scale(fit, room)
            if bigger > (turn == 0 ? 1.25 : 1) { (turn, fit) = (a, b) }
        }
        fit = Self.box(cmp.traces, turn)
        let scale = Self.scale(fit, room)
        let ox = (size.width - fit.width * scale) / 2
        let oy = (size.height - fit.height * scale) / 2
        let (sn, cs) = (sin(turn), cos(turn))
        let f: (Double, Double) -> CGPoint = { x, y in
            CGPoint(x: ox + (CGFloat(x * cs - y * sn) - fit.minX) * scale,
                    y: oy + (fit.maxY - CGFloat(x * sn + y * cs)) * scale)
        }
        conv = f
        let p = zip(ref.x, ref.y).map { f($0, $1) }
        pts = p
        let cx = p.map { $0.x }.reduce(0, +) / CGFloat(max(p.count, 1))
        let cy = p.map { $0.y }.reduce(0, +) / CGFloat(max(p.count, 1))
        center = CGPoint(x: cx, y: cy)
    }
    
    private static func box(_ traces: [Trace], _ turn: Double) -> CGRect {
        let (sn, cs) = (sin(turn), cos(turn))
        var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
        for t in traces {
            for (x, y) in zip(t.x, t.y) {
                let u = x * cs - y * sn, v = x * sn + y * cs
                x0 = min(x0, u); x1 = max(x1, u)
                y0 = min(y0, v); y1 = max(y1, v)
            }
        }
        guard x0.isFinite, y0.isFinite else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(x: x0, y: y0, width: max(x1 - x0, 1), height: max(y1 - y0, 1))
    }
    
    private static func scale(_ b: CGRect, _ room: CGSize) -> CGFloat {
        min(room.width / b.width, room.height / b.height)
    }
    
    func nearest(_ p: CGPoint, in cmp: Comparison) -> Double {
        var best = 0
        var bestD = CGFloat.infinity
        for (i, q) in pts.enumerated() {
            let d = (q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y)
            if d < bestD { bestD = d; best = i }
        }
        return cmp.grid[best]
    }
    
    /// Posizione dell'etichetta di una curva: spostata verso l'esterno della pista
    func labelPoint(_ i: Int) -> CGPoint {
        guard pts.count > 6 else { return pts[min(i, pts.count - 1)] }
        let a = pts[max(0, i - 3)]
        let b = pts[min(pts.count - 1, i + 3)]
        let p = pts[i]
        var dx = b.x - a.x
        var dy = b.y - a.y
        let len = max((dx * dx + dy * dy).squareRoot(), 0.001)
        dx /= len
        dy /= len
        let n1 = CGPoint(x: p.x - dy * 13, y: p.y + dx * 13)
        let n2 = CGPoint(x: p.x + dy * 13, y: p.y - dx * 13)
        let d1 = (n1.x - center.x) * (n1.x - center.x) + (n1.y - center.y) * (n1.y - center.y)
        let d2 = (n2.x - center.x) * (n2.x - center.x) + (n2.y - center.y) * (n2.y - center.y)
        return d1 >= d2 ? n1 : n2
    }
}

/// Livello dei marcatori del cursore: ridisegna solo questo, non la pista.
struct MapCursorLayer: View {
    let cmp: Comparison
    let layout: MapLayout
    @ObservedObject var cursor: CursorModel
    
    var body: some View {
        Canvas { ctx, _ in
            guard let c = cursor.value, layout.pts.count > 2 else { return }
            let i = cmp.index(at: c)
            let tRef = cmp.traces[0].time[i]
            // Ogni pilota nello stesso istante di tempo del primo
            for idx in cmp.traces.indices.reversed() {
                let tr = cmp.traces[idx]
                let j = idx == 0 ? i : cmp.index(at: interp(tr.time, cmp.grid, at: tRef))
                let p = idx == 0 ? layout.pts[i] : layout.conv(tr.x[j], tr.y[j])
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)),
                         with: .color(.white))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)),
                         with: .color(tr.color))
            }
        }
        .allowsHitTesting(false)
    }
}

struct TrackMap: View {
    let cmp: Comparison
    let cursor: CursorModel
    @ObservedObject var focus: FocusModel
    @State private var mode: MapMode = .dominance
    @State private var drv = 0
    
    var modes: [MapMode] { cmp.count > 1 ? MapMode.allCases : [.speed, .gear, .throttle] }
    var effective: MapMode { modes.contains(mode) ? mode : .speed }
    var refTrace: Trace { cmp.traces[min(drv, cmp.count - 1)] }
    
    func color(at k: Int) -> Color {
        switch effective {
        case .dominance:
            return cmp.traces[min(cmp.mini[k], cmp.count - 1)].color
        case .speed:
            let sp = refTrace.speed
            let lo = sp.min() ?? 0
            let hi = max(sp.max() ?? 1, lo + 1)
            let t = (sp[k] - lo) / (hi - lo)
            return Color(hue: 0.62 * (1 - t), saturation: 0.85, brightness: 1)
        case .gear:
            let g = max(1, min(8, refTrace.gear[k]))
            return Color(hue: (g - 1) / 7 * 0.85, saturation: 0.8, brightness: 1)
        case .throttle:
            if refTrace.brake[k] > 0 { return .red }
            if refTrace.throttle[k] <= Tune.liftThrottle { return .gray }
            if refTrace.throttle[k] >= Tune.fullThrottle { return .green }
            return .yellow
        }
    }
    
    func drawTrack(_ ctx: GraphicsContext, _ layout: MapLayout) {
        let pts = layout.pts
        guard pts.count > 2 else { return }
        
        var base = Path()
        base.addLines(pts)
        ctx.stroke(base, with: .color(.white.opacity(0.12)),
                   style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
        
        // Tratto in zoom: alone bianco
        if let r = focus.range {
            let a = cmp.index(at: r.lowerBound)
            let b = cmp.index(at: r.upperBound)
            if b > a {
                var halo = Path()
                halo.addLines(Array(pts[a...b]))
                ctx.stroke(halo, with: .color(.white.opacity(0.35)),
                           style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
            }
        }
        
        // Zone del tipo evidenziato (lente, medie, veloci, rettilinei)
        if let kind = focus.kind {
            for z in cmp.zones(kind) where z.upperBound < pts.count {
                var zp = Path()
                zp.addLines(Array(pts[z.lowerBound...z.upperBound]))
                ctx.stroke(zp, with: .color(kind.color.opacity(0.6)),
                           style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
            }
        }
        
        for k in 0..<(pts.count - 1) {
            var p = Path()
            p.move(to: pts[k])
            p.addLine(to: pts[k + 1])
            ctx.stroke(p, with: .color(color(at: k)),
                       style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        
        for d in cmp.sectorMarks {
            let q = pts[cmp.index(at: d)]
            ctx.fill(Path(ellipseIn: CGRect(x: q.x - 3, y: q.y - 3, width: 6, height: 6)),
                     with: .color(.white))
        }
        
        let s = pts[0]
        ctx.fill(Path(roundedRect: CGRect(x: s.x - 1.5, y: s.y - 6, width: 3, height: 12), cornerRadius: 1),
                 with: .color(.white))
        
        // Numeri delle curve: quelli che si coprirebbero non si scrivono
        var placed: [CGPoint] = []
        for c in cmp.corners where c.index < pts.count {
            let lp = layout.labelPoint(c.index)
            guard !placed.contains(where: { hypot($0.x - lp.x, $0.y - lp.y) < 12 }) else { continue }
            placed.append(lp)
            ctx.draw(Text(c.label).font(.system(size: 9, weight: .semibold)).foregroundStyle(c.kind.color), at: lp)
        }
    }
    
    var legend: some View {
        Group {
            switch effective {
            case .dominance:
                HStack(spacing: 6) {
                    ForEach(0..<cmp.count, id: \.self) { i in
                        Text(cmp.traces[i].name).fontWeight(.semibold).foregroundStyle(cmp.traces[i].color)
                    }
                    Text("più veloce").foregroundStyle(.secondary)
                }
            case .speed:
                HStack {
                    Text("lento").foregroundStyle(.secondary)
                    LinearGradient(colors: [Color(hue: 0.62, saturation: 0.85, brightness: 1),
                                            Color(hue: 0.3, saturation: 0.85, brightness: 1),
                                            Color(hue: 0.0, saturation: 0.85, brightness: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                    .frame(width: 60, height: 5)
                    Text("veloce").foregroundStyle(.secondary)
                }
            case .gear:
                HStack(spacing: 6) {
                    ForEach(1..<9) { g in
                        Text("\(g)")
                            .font(.caption2.bold())
                            .frame(width: 14, height: 14)
                            .background(Color(hue: Double(g - 1) / 7 * 0.85, saturation: 0.8, brightness: 1),
                                        in: Circle())
                            .foregroundStyle(.black)
                    }
                }
            case .throttle:
                MixLegend()
            }
        }
        .font(Theme.small)
    }
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Menu {
                    Picker("Colore", selection: $mode) { ForEach(modes) { Text($0.title).tag($0) } }
                } label: { MenuLabel(effective.title) }
                if cmp.count > 1 && effective != .dominance {
                    Menu {
                        Picker("Pilota", selection: $drv) {
                            ForEach(0..<cmp.count, id: \.self) { Text(cmp.traces[$0].name).tag($0) }
                        }
                    } label: { MenuLabel(refTrace.name) }
                }
                legend.lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 22)
            if cmp.hasLocation {
                GeometryReader { geo in
                    let layout = MapLayout(cmp: cmp, size: geo.size)
                    ZStack {
                        Canvas { ctx, _ in drawTrack(ctx, layout) }
                        MapCursorLayer(cmp: cmp, layout: layout, cursor: cursor)
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { cursor.value = layout.nearest($0.location, in: cmp) }
                            )
                            .onContinuousHover { phase in
                                if case .active(let p) = phase { cursor.value = layout.nearest(p, in: cmp) }
                            }
                    }
                }
            } else {
                Text("Dati di posizione non disponibili per questa sessione.")
                    .font(Theme.small)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - Statistiche, insight, curve

struct StatRow: Identifiable {
    let id: String
    let values: [String]
    let best: Int?
}

struct CompareRows: View {
    let cmp: Comparison
    let rows: [StatRow]
    
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Text("").frame(width: 104)
                ForEach(0..<cmp.count, id: \.self) { i in
                    Text(cmp.traces[i].name).bold().foregroundStyle(cmp.traces[i].color)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            Divider().overlay(.white.opacity(0.15))
            ForEach(rows) { row in
                HStack(spacing: 4) {
                    Text(row.id).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(width: 104, alignment: .leading)
                    ForEach(0..<row.values.count, id: \.self) { i in
                        Text(row.values[i])
                            .fontWeight(row.best == i ? .bold : .regular)
                            .foregroundStyle(row.best == i ? cmp.traces[i].color : Color.primary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .font(.subheadline.monospacedDigit())
            }
        }
    }
}

func bestIndex(_ vals: [Double?], lower: Bool) -> Int? {
    var bi: Int?
    var bv = 0.0
    for (i, v) in vals.enumerated() {
        guard let v else { continue }
        if bi == nil || (lower ? v < bv : v > bv) {
            bi = i
            bv = v
        }
    }
    let present = vals.compactMap { $0 }
    if present.count < 2 || Set(present).count == 1 { return nil }
    return bi
}

struct StatsCard: View {
    let cmp: Comparison
    var onExpand: (() -> Void)? = nil
    
    func sec(_ v: Double?) -> String { v.map { f3($0) } ?? "–" }
    
    var rows: [StatRow] {
        let s = cmp.stats
        var r: [StatRow] = [
            StatRow(id: "Tempo", values: s.map { fmtLap($0.lapTime) },
                    best: bestIndex(s.map { $0.lapTime }, lower: true))
        ]
        for k in 0..<3 {
            r.append(StatRow(id: "Settore \(k + 1)", values: s.map { sec($0.sectors[k]) },
                             best: bestIndex(s.map { $0.sectors[k] }, lower: true)))
        }
        r.append(StatRow(id: "Vel. max", values: s.map { "\(Int($0.top))" },
                         best: bestIndex(s.map { $0.top }, lower: false)))
        r.append(StatRow(id: "Vel. min", values: s.map { "\(Int($0.low))" }, best: nil))
        r.append(StatRow(id: "Vel. media", values: s.map { "\(Int($0.avg))" },
                         best: bestIndex(s.map { $0.avg }, lower: false)))
        if s.contains(where: { $0.trap != nil }) {
            r.append(StatRow(id: "Speed trap", values: s.map { $0.trap.map { "\(Int($0))" } ?? "–" },
                             best: bestIndex(s.map { $0.trap }, lower: false)))
        }
        return r
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Confronto giro", unit: "km/h", onExpand: onExpand)
            CompareRows(cmp: cmp, rows: rows)
        }
        .card()
    }
}

/// Statistiche del tratto visibile (giro intero se non c'è zoom)
struct ZoneStatsCard: View {
    let cmp: Comparison
    @ObservedObject var focus: FocusModel
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        let r = focus.range ?? (0...cmp.length)
        let lo = cmp.index(at: r.lowerBound)
        let hi = min(max(cmp.index(at: r.upperBound), lo + 1), cmp.grid.count - 1)
        let times = cmp.traces.map { $0.time[hi] - $0.time[lo] }
        let bestT = times.min() ?? 0
        let rows: [StatRow] = hi > lo ? [
            StatRow(id: "Tempo nel tratto", values: times.map { f3($0) },
                    best: bestIndex(times.map { $0 }, lower: true)),
            StatRow(id: "Distacco", values: times.map { $0 - bestT < 0.0005 ? "—" : "+\(f3($0 - bestT))" },
                    best: nil),
            StatRow(id: "Vel. media",
                    values: cmp.traces.map { t in "\(Int(t.speed[lo...hi].reduce(0, +) / Double(hi - lo + 1)))" },
                    best: bestIndex(cmp.traces.map { t in t.speed[lo...hi].reduce(0, +) / Double(hi - lo + 1) }, lower: false)),
            StatRow(id: "Vel. max", values: cmp.traces.map { "\(Int($0.speed[lo...hi].max() ?? 0))" },
                    best: bestIndex(cmp.traces.map { $0.speed[lo...hi].max() }, lower: false)),
            StatRow(id: "Vel. min", values: cmp.traces.map { "\(Int($0.speed[lo...hi].min() ?? 0))" },
                    best: nil),
            StatRow(id: "Gas a fondo", values: cmp.traces.map { t in
                var a = MixAcc()
                for k in lo...hi { a.add(t, k) }
                return "\(f1(a.mix.full))%"
            }, best: nil),
            StatRow(id: "In frenata", values: cmp.traces.map { t in
                var a = MixAcc()
                for k in lo...hi { a.add(t, k) }
                return "\(f1(a.mix.brake))%"
            }, best: nil)
        ] : []
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Tratto visibile",
                       unit: focus.range == nil ? "giro intero" : "\(f2(r.lowerBound / 1000))–\(f2(r.upperBound / 1000)) km",
                       info: "Statistiche del tratto mostrato nei grafici. Usa la barra di zoom (settori, curve, zoom manuale) per cambiare tratto.",
                       onExpand: onExpand)
            CompareRows(cmp: cmp, rows: rows)
        }
        .card()
    }
}

struct InsightsCard: View {
    let cmp: Comparison
    let cursor: CursorModel
    @ObservedObject var focus: FocusModel
    var onExpand: (() -> Void)? = nil
    
    func act(_ i: Insight) {
        if let s = i.span {
            focus.set(s.lowerBound - 120...s.upperBound + 120, label: i.label ?? "Tratto", length: cmp.length)
            cursor.value = (s.lowerBound + s.upperBound) / 2
        }
        if let k = i.kind { focus.kind = (focus.kind == k) ? nil : k }
    }
    
    func row(_ i: Insight, tappable: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: i.icon).foregroundStyle(.tint).frame(width: 22)
            Text(i.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            if tappable {
                Image(systemName: "scope").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Insight", unit: "\(cmp.cornerCount) curve",
                       info: "Le righe con il mirino sono interattive: portano il cursore e lo zoom su quel tratto, oppure evidenziano il tipo di zona su pista e grafici.",
                       onExpand: onExpand)
            ForEach(cmp.insights) { i in
                if i.span != nil || i.kind != nil {
                    Button { act(i) } label: { row(i, tappable: true) }
                        .buttonStyle(.plain)
                } else {
                    row(i, tappable: false)
                }
            }
        }
        .card()
    }
}

struct MixBar: View {
    let mix: Mix
    
    func seg(_ v: Double, _ c: Color, _ w: CGFloat) -> some View {
        c.frame(width: max(0, w * CGFloat(v / 100)))
    }
    
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                seg(mix.full, .green, geo.size.width)
                seg(mix.partial, .yellow, geo.size.width)
                seg(mix.lift, .gray, geo.size.width)
                seg(mix.brake, .red, geo.size.width)
            }
        }
        .frame(height: 8)
        .clipShape(Capsule())
    }
}

struct MixLegend: View {
    var body: some View {
        HStack(spacing: 10) {
            Label("fondo", systemImage: "circle.fill").foregroundStyle(.green)
            Label("parziale", systemImage: "circle.fill").foregroundStyle(.yellow)
            Label("lift", systemImage: "circle.fill").foregroundStyle(.gray)
            Label("freno", systemImage: "circle.fill").foregroundStyle(.red)
        }
        .font(.caption2)
    }
}

struct ClassCard: View {
    let cmp: Comparison
    @ObservedObject var focus: FocusModel
    var onExpand: (() -> Void)? = nil
    
    func block(_ cs: ClassStat) -> some View {
        let order = (0..<cmp.count).sorted { cs.totals[$0] < cs.totals[$1] }
        let bestT = cs.totals[order[0]]
        let speedLabel = cs.kind == .straight ? "punta media" : "min. media"
        let active = focus.kind == cs.kind
        return Button {
            focus.kind = active ? nil : cs.kind
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(cs.kind.title).font(.subheadline.weight(.bold)).foregroundStyle(cs.kind.color)
                    Text("\(cs.count)")
                        .font(.caption.bold())
                        .padding(.horizontal, 7)
                        .background(.white.opacity(0.12), in: Capsule())
                    Spacer()
                    Text(speedLabel + " km/h").font(.caption2).foregroundStyle(.secondary)
                    Image(systemName: active ? "eye.fill" : "eye").font(.caption).foregroundStyle(cs.kind.color)
                }
                ForEach(order, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Circle().fill(cmp.traces[i].color).frame(width: 8, height: 8)
                            Text(cmp.traces[i].name).font(.caption.bold())
                            Spacer()
                            if cmp.count > 1 {
                                Text(i == order[0] ? "migliore" : "+\(f3(cs.totals[i] - bestT)) s")
                                    .foregroundStyle(i == order[0] ? Color.green : Color.orange)
                                Text("\(cs.wins[i])/\(cs.count)").foregroundStyle(.secondary)
                            }
                            Text("\(Int(cs.speeds[i]))")
                        }
                        .font(.caption.monospacedDigit())
                        MixBar(mix: cs.mixes[i])
                    }
                }
            }
            .padding(12)
            .background(.white.opacity(active ? 0.14 : 0.06),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(active ? cs.kind.color : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "Curve e rettilinei", unit: "\(cmp.cornerCount) curve",
                       info: "Tempo cumulato nelle zone per tipo (lente sotto \(Int(Tune.slowMax)) km/h, veloci sopra \(Int(Tune.fastMin)) km/h di minima), vittorie nelle singole zone e uso del gas. Tocca un blocco per evidenziare quelle zone su pista e grafici.",
                       onExpand: onExpand)
            MixLegend()
            ForEach(cmp.classes) { cs in
                if cs.count > 0 { block(cs) }
            }
        }
        .card()
    }
}

struct ThrottleCard: View {
    let cmp: Comparison
    var onExpand: (() -> Void)? = nil
    
    var rows: [StatRow] {
        let t = cmp.thr
        return [
            StatRow(id: "Gas a fondo", values: t.map { "\(f1($0.mix.full))%" }, best: nil),
            StatRow(id: "Parzializzato", values: t.map { "\(f1($0.mix.partial))%" }, best: nil),
            StatRow(id: "Lift", values: t.map { "\(f1($0.mix.lift))%" }, best: nil),
            StatRow(id: "Frenata", values: t.map { "\(f1($0.mix.brake))%" }, best: nil),
            StatRow(id: "N° lift", values: t.map { "\($0.liftEvents)" }, best: nil),
            StatRow(id: "Lift medio", values: t.map { "\(Int($0.liftAvg)) m" }, best: nil),
            StatRow(id: "Lift prima di frenare", values: t.map { "\($0.coastBeforeBrake)" }, best: nil),
            StatRow(id: "N° frenate", values: t.map { "\($0.brakeZones)" }, best: nil),
            StatRow(id: "Frenata media", values: t.map { "\(Int($0.brakeAvg)) m" }, best: nil),
            StatRow(id: "Gas in uscita", values: t.map { "\(Int($0.exitThrottle))%" },
                    best: bestIndex(t.map { $0.exitThrottle }, lower: false))
        ]
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Uso del gas",
                       info: "Percentuali sulla distanza del giro. Lift = gas sotto il \(Int(Tune.liftThrottle))% senza freno. Il campionamento è ~3,7 Hz, quindi i lift molto brevi possono sfuggire. Nella mappa, la modalità Gas mostra dove avvengono.",
                       onExpand: onExpand)
            VStack(spacing: 6) {
                ForEach(0..<cmp.count, id: \.self) { i in
                    HStack {
                        Text(cmp.traces[i].name).font(.caption.bold()).foregroundStyle(cmp.traces[i].color)
                        Spacer()
                    }
                    MixBar(mix: cmp.thr[i].mix)
                }
            }
            MixLegend()
            CompareRows(cmp: cmp, rows: rows)
        }
        .card()
    }
}

struct CornersCard: View {
    let cmp: Comparison
    let cursor: CursorModel
    @ObservedObject var focus: FocusModel
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            CardHeader(title: "Curve", unit: "\(cmp.cornerCount) · distacchi stimati, ±0,1 s",
                       info: (cmp.officialCorners
                              ? "Numerazione ufficiale. "
                              : "Curve rilevate dalla telemetria (numerazione non ufficiale). ")
                       + "Velocità minima di ogni pilota e chi è più veloce nella zona. Tocca una riga per portare cursore e zoom su quella curva.",
                       onExpand: onExpand)
            if cmp.corners.isEmpty {
                Text("Nessuna curva rilevata.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(cmp.corners) { c in
                Button {
                    cursor.value = c.distance
                    focus.set(cmp.grid[c.lo] - 150...cmp.grid[c.hi] + 150,
                              label: "Curva \(c.label)", length: cmp.length)
                } label: {
                    HStack(spacing: 8) {
                        Text(c.kind.short)
                            .font(.caption2.bold())
                            .frame(width: 15, height: 15)
                            .background(c.kind.color, in: Circle())
                            .foregroundStyle(.black)
                        Text("C\(c.label)").bold().frame(width: 40, alignment: .leading)
                        Text(f2(c.distance / 1000) + " km").foregroundStyle(.secondary)
                        Spacer()
                        ForEach(0..<cmp.count, id: \.self) { i in
                            Text("\(Int(c.minSpeeds[i]))").foregroundStyle(cmp.traces[i].color)
                        }
                        if cmp.count > 1 {
                            Text("\(cmp.traces[c.winner].name) +\(f3(c.margin))")
                                .foregroundStyle(cmp.traces[c.winner].color)
                                .frame(minWidth: 96, alignment: .trailing)
                        }
                    }
                    .font(.footnote.monospacedDigit())
                    .lineLimit(1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }
}

// MARK: - Sezione Qualifica

struct QualiControls: View {
    let result: QualiResult
    let segNames: [String]
    @Binding var seg: Int
    @Binding var picked: [Int]
    let onCompare: ([QualiRow]) -> Void
    
    var rows: [QualiRow] {
        picked.compactMap { id in result.rows.first(where: { $0.id == id }) }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Qualifica", systemImage: "stopwatch").font(.headline)
                InfoButton(text: result.note + " Tocca i piloti nella classifica o nel grafico dei distacchi per vederne i settori del giro migliore e il giro ideale.")
            }
            if result.segments > 1 {
                Picker("Segmento", selection: $seg) {
                    ForEach(0..<result.segments, id: \.self) { Text(segNames[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            
            if rows.isEmpty {
                Text("Seleziona uno o più piloti per vedere settori e giro ideale.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                    ForEach(rows) { r in
                        Button {
                            if let i = picked.firstIndex(of: r.id) { picked.remove(at: i) }
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(r.color).frame(width: 9, height: 9)
                                Text(r.driver.label).font(.subheadline.weight(.semibold))
                                Image(systemName: "xmark").font(.caption2)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity)
                            .flat(tint: r.color)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Button("Azzera selezione") { picked = [] }
                        .font(.footnote.weight(.semibold))
                    Spacer()
                }
                Button {
                    onCompare(rows)
                } label: {
                    Label(rows.count == 1 ? "Analizza il giro in telemetria" : "Confronta in telemetria",
                          systemImage: "chart.xyaxis.line")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(rows.count > Tune.maxTelemetryDrivers)
                if rows.count > Tune.maxTelemetryDrivers {
                    Text("La telemetria accetta al massimo \(Tune.maxTelemetryDrivers) piloti.")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }
}

struct QualiTable: View {
    let result: QualiResult
    let segNames: [String]
    @Binding var picked: [Int]
    var onExpand: (() -> Void)? = nil
    
    func bestTime(_ s: Int) -> Double? {
        result.rows.compactMap { $0.best(s)?.time }.min()
    }
    
    func toggle(_ id: Int) {
        if let i = picked.firstIndex(of: id) {
            picked.remove(at: i)
        } else if picked.count < 8 {
            picked.append(id)
        } else {
            picked[7] = id
        }
    }
    
    func cell(_ row: QualiRow, _ s: Int) -> some View {
        let t = row.best(s)?.time
        let best = bestTime(s)
        let isBest = t != nil && t == best
        return VStack(alignment: .trailing, spacing: 1) {
            HStack(spacing: 4) {
                if s < row.compounds.count, let c = row.compounds[s] {
                    Circle().fill(compoundColor(c)).frame(width: 7, height: 7)
                }
                Text(t.map { fmtLap($0) } ?? "–")
                    .fontWeight(isBest ? .bold : .regular)
                    .foregroundStyle(isBest ? Color.purple : Color.primary)
            }
            if let t, let best, t > best {
                Text("+" + f3(t - best)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .font(.footnote.monospacedDigit())
        .frame(width: 92, alignment: .trailing)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Classifica", unit: "tocca per selezionare",
                       info: "Miglior giro di ogni pilota in ciascun segmento. Il pallino colorato è la mescola. In viola il migliore della colonna.",
                       onExpand: onExpand)
            
            HStack {
                Text("").frame(width: 24)
                Text("Pilota").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(0..<result.segments, id: \.self) { s in
                    Text(segNames[s]).frame(width: 92, alignment: .trailing)
                }
            }
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            
            ForEach(Array(result.rows.enumerated()), id: \.element.id) { pos, row in
                let slot = picked.firstIndex(of: row.id)
                Button { toggle(row.id) } label: {
                    HStack(spacing: 6) {
                        Text("\(pos + 1)").font(.footnote.monospacedDigit()).frame(width: 24)
                        HStack(spacing: 6) {
                            Circle().fill(row.color).frame(width: 9, height: 9)
                            Text(row.driver.label).font(.subheadline.weight(.semibold))
                            if let slot {
                                Text("\(slot + 1)")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .background(.white.opacity(0.25), in: Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(0..<result.segments, id: \.self) { s in cell(row, s) }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .background(slot != nil ? row.color.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }
}

struct QualiGapChart: View {
    let result: QualiResult
    let segNames: [String]
    let seg: Int
    @Binding var picked: [Int]
    var expanded = false
    var onExpand: (() -> Void)? = nil
    @State private var ySel: String?
    
    var body: some View {
        let s = min(seg, result.segments - 1)
        let rows = result.rows
            .filter { $0.best(s) != nil }
            .sorted { ($0.best(s)?.time ?? 0) < ($1.best(s)?.time ?? 0) }
        let best = rows.first?.best(s)?.time ?? 0
        let maxGap = max((rows.last?.best(s)?.time ?? best) - best, 0.3)
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Distacco dal migliore", unit: segNames[s],
                       info: "Tocca una barra per aggiungere o togliere il pilota dalla selezione.",
                       onExpand: onExpand)
            if rows.isEmpty {
                Text("Nessun tempo in questo segmento.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Chart(rows) { r in
                    BarMark(x: .value("Distacco", (r.best(s)?.time ?? best) - best),
                            y: .value("Pilota", r.driver.label))
                    .foregroundStyle(r.color.opacity(picked.isEmpty || picked.contains(r.id) ? 1 : 0.35))
                    .annotation(position: .trailing) {
                        Text(fmtLap(r.best(s)?.time ?? 0))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .chartYScale(domain: rows.map { $0.driver.label })
                .chartXScale(domain: 0...(maxGap * 1.7))
                .chartYSelection(value: $ySel)
                .onChange(of: ySel) { _, new in
                    guard let new, let r = rows.first(where: { $0.driver.label == new }) else { return }
                    if let i = picked.firstIndex(of: r.id) {
                        picked.remove(at: i)
                    } else if picked.count < 8 {
                        picked.append(r.id)
                    }
                }
                .frame(height: CGFloat(rows.count) * (expanded ? 34 : 22) + 40)
            }
        }
        .card()
    }
}

struct QualiSectorsCard: View {
    let rows: [QualiRow]
    let seg: Int
    let segName: String
    var onExpand: (() -> Void)? = nil
    
    func sec(_ v: Double?) -> String { v.map { f3($0) } ?? "–" }
    
    var body: some View {
        let laps = rows.map { $0.best(seg) }
        let b1 = laps.compactMap { $0?.s1 }.min()
        let b2 = laps.compactMap { $0?.s2 }.min()
        let b3 = laps.compactMap { $0?.s3 }.min()
        let bt = laps.compactMap { $0?.time }.min()
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "Settori del giro migliore", unit: segName,
                       info: "I tre settori del giro migliore di ogni pilota selezionato. In viola il migliore tra i selezionati.",
                       onExpand: onExpand)
            if rows.isEmpty {
                Text("Seleziona uno o più piloti nella classifica.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 4) {
                    Text("Pilota").frame(maxWidth: .infinity, alignment: .leading)
                    Text("S1").frame(width: 62, alignment: .trailing)
                    Text("S2").frame(width: 62, alignment: .trailing)
                    Text("S3").frame(width: 62, alignment: .trailing)
                    Text("Giro").frame(width: 78, alignment: .trailing)
                }
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                ForEach(0..<rows.count, id: \.self) { i in
                    let l = laps[i]
                    HStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(rows[i].color).frame(width: 9, height: 9)
                            Text(rows[i].driver.label).font(.subheadline.weight(.semibold))
                            if let l { Text("G\(l.lap)").font(.caption2).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(sec(l?.s1)).foregroundStyle(l?.s1 == b1 && b1 != nil ? Color.purple : Color.primary)
                            .frame(width: 62, alignment: .trailing)
                        Text(sec(l?.s2)).foregroundStyle(l?.s2 == b2 && b2 != nil ? Color.purple : Color.primary)
                            .frame(width: 62, alignment: .trailing)
                        Text(sec(l?.s3)).foregroundStyle(l?.s3 == b3 && b3 != nil ? Color.purple : Color.primary)
                            .frame(width: 62, alignment: .trailing)
                        Text(l.map { fmtLap($0.time) } ?? "–")
                            .foregroundStyle(l?.time == bt && bt != nil ? Color.purple : Color.primary)
                            .frame(width: 78, alignment: .trailing)
                    }
                    .font(.footnote.monospacedDigit())
                }
            }
        }
        .card()
    }
}

struct QualiIdealChart: View {
    let rows: [QualiRow]
    let seg: Int
    let segName: String
    var expanded = false
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        let items = idealItems(rows, seg: seg)
        let base = items.map { $0.real }.min() ?? 0
        let lo = (items.map { $0.ideal - base }.min() ?? 0) - 0.1
        let hi = (items.map { $0.real - base }.max() ?? 0) + 0.15
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Giro ideale", unit: segName,
                       info: "Cerchio: giro migliore reale. Rombo: giro ideale (miglior S1 + S2 + S3 del pilota nel segmento). La barra è il tempo che resta sul tavolo.",
                       onExpand: onExpand)
            if items.isEmpty {
                Text("Seleziona uno o più piloti con settori disponibili.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Chart(items) { it in
                    RuleMark(xStart: .value("Ideale", it.ideal - base),
                             xEnd: .value("Reale", it.real - base),
                             y: .value("Pilota", it.row.driver.label))
                    .foregroundStyle(it.row.color.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 7, lineCap: .round))
                    PointMark(x: .value("Reale", it.real - base),
                              y: .value("Pilota", it.row.driver.label))
                    .foregroundStyle(it.row.color)
                    .symbolSize(130)
                    PointMark(x: .value("Ideale", it.ideal - base),
                              y: .value("Pilota", it.row.driver.label))
                    .foregroundStyle(.white)
                    .symbol(.diamond)
                    .symbolSize(120)
                }
                .chartXScale(domain: lo...hi)
                .chartYScale(domain: items.map { $0.row.driver.label })
                .chartXAxisLabel("secondi rispetto al miglior giro reale")
                .frame(height: CGFloat(items.count) * (expanded ? 44 : 34) + 60)
            }
        }
        .card()
    }
}

struct QualiIdealTable: View {
    let rows: [QualiRow]
    let seg: Int
    let segName: String
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        let items = idealItems(rows, seg: seg)
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "Giro ideale: dettaglio", unit: segName,
                       info: "Tra parentesi: quanto il miglior settore è più veloce di quello fatto nel giro migliore.",
                       onExpand: onExpand)
            if items.isEmpty {
                Text("Seleziona uno o più piloti con settori disponibili.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 4) {
                    Text("Pilota").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Reale").frame(width: 76, alignment: .trailing)
                    Text("Ideale").frame(width: 76, alignment: .trailing)
                    Text("Potenziale").frame(width: 72, alignment: .trailing)
                }
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                ForEach(items) { it in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            HStack(spacing: 6) {
                                Circle().fill(it.row.color).frame(width: 9, height: 9)
                                Text(it.row.driver.label).font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(fmtLap(it.real)).frame(width: 76, alignment: .trailing)
                            Text(fmtLap(it.ideal)).frame(width: 76, alignment: .trailing)
                            Text("-" + f3(it.gain))
                                .foregroundStyle(it.gain > 0.0005 ? Color.green : Color.secondary)
                                .frame(width: 72, alignment: .trailing)
                        }
                        .font(.footnote.monospacedDigit())
                        HStack(spacing: 10) {
                            ForEach(0..<3, id: \.self) { k in
                                let real = it.bestSectors[k]
                                let g = (real ?? it.idealSectors[k]) - it.idealSectors[k]
                                Text("S\(k + 1) \(f3(it.idealSectors[k]))" + (g > 0.0005 ? " (-\(f3(g)))" : ""))
                                    .foregroundStyle(g > 0.0005 ? Color.orange : Color.secondary)
                            }
                        }
                        .font(.caption2.monospacedDigit())
                    }
                }
            }
        }
        .card()
    }
}

struct QualiSection: View {
    @ObservedObject var vm: ViewModel
    let wide: Bool
    @State private var seg = 2
    @State private var picked: [Int] = []
    
    func names(_ r: QualiResult) -> [String] {
        guard r.segments > 1 else { return ["Sessione"] }
        let sprint = (vm.session?.session_name ?? "").lowercased().contains("sprint")
        let p = sprint ? "SQ" : "Q"
        return ["\(p)1", "\(p)2", "\(p)3"]
    }
    
    var isQuali: Bool {
        let n = (vm.session?.session_name ?? "").lowercased()
        return n.contains("qualif") || n.contains("shootout")
    }
    
    var body: some View {
        VStack(spacing: 6) {
            if vm.session == nil {
                HintCard(text: "Scegli anno, Gran Premio e una sessione di qualifica dal titolo in alto.")
            } else {
                if !isQuali {
                    HintCard(text: "Questa sessione non sembra una qualifica: i risultati mostrano il giro migliore di ciascun pilota.")
                }
                if let r = vm.qualiResult {
                    if r.rows.isEmpty {
                        HintCard(text: "Nessun giro valido trovato per questa sessione.")
                    } else {
                        let nm = names(r)
                        let s = min(seg, r.segments - 1)
                        let pickedRows = picked.compactMap { id in r.rows.first(where: { $0.id == id }) }
                        
                        QualiControls(result: r, segNames: nm, seg: $seg, picked: $picked,
                                      onCompare: { rows in
                            Task { await vm.compareFromQuali(rows, segment: s) }
                        })
                        Expandable(title: "Classifica") { _, x in
                            QualiTable(result: r, segNames: nm, picked: $picked, onExpand: x)
                        }
                        PairRow(wide: wide) {
                            Expandable(title: "Distacco dal migliore") { e, x in
                                QualiGapChart(result: r, segNames: nm, seg: s, picked: $picked,
                                              expanded: e, onExpand: x)
                            }
                        } right: {
                            Expandable(title: "Settori del giro migliore") { _, x in
                                QualiSectorsCard(rows: pickedRows, seg: s, segName: nm[s], onExpand: x)
                            }
                        }
                        PairRow(wide: wide) {
                            Expandable(title: "Giro ideale") { e, x in
                                QualiIdealChart(rows: pickedRows, seg: s, segName: nm[s], expanded: e, onExpand: x)
                            }
                        } right: {
                            Expandable(title: "Giro ideale: dettaglio") { _, x in
                                QualiIdealTable(rows: pickedRows, seg: s, segName: nm[s], onExpand: x)
                            }
                        }
                    }
                } else if vm.loadingParts.contains(.qualifica) {
                    LoadingCard(text: "Analizzo i giri della sessione…")
                } else if let e = vm.partErrors[.qualifica] {
                    ErrorCard(text: e)
                }
            }
        }
        .onChange(of: vm.session?.session_key) { _, _ in picked = [] }
        // Una sola selezione: si parte dai piloti a confronto, poi qui si può cambiare
        .onChange(of: vm.selected, initial: true) { _, now in picked = now.map { $0.driver_number } }
    }
}

// MARK: - Sezione Passo (gara e long run)

struct PaceRankingChart: View {
    let drivers: [DriverPace]
    @Binding var focus: Int?
    var expanded = false
    var onExpand: (() -> Void)? = nil
    @State private var ySel: String?
    
    var body: some View {
        let best = drivers.first?.median ?? 0
        let maxGap = max((drivers.last?.median ?? best) - best, 0.5)
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Passo", unit: "mediana dei giri puliti",
                       info: "Distacco dal migliore tra i piloti scelti. Giri di uscita/rientro dai box e giri oltre il 107% della mediana sono esclusi. Tocca una barra per mettere in evidenza un pilota negli altri grafici.",
                       onExpand: onExpand)
            Chart(drivers) { d in
                BarMark(x: .value("Distacco", d.median - best), y: .value("Pilota", d.name))
                    .foregroundStyle(d.color.opacity(focus == nil || focus == d.id ? 1 : 0.3))
                    .annotation(position: .trailing) {
                        Text("\(fmtLap(d.median)) · \(d.clean.count) giri")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
            }
            .chartYScale(domain: drivers.map { $0.name })
            .chartXScale(domain: 0...(maxGap * 1.9))
            .chartYSelection(value: $ySel)
            .onChange(of: ySel) { _, new in
                guard let new, let d = drivers.first(where: { $0.name == new }) else { return }
                focus = (focus == d.id) ? nil : d.id
            }
            .frame(height: CGFloat(drivers.count) * (expanded ? 40 : 30) + 40)
        }
        .card()
    }
}

struct StrategyChart: View {
    let drivers: [DriverPace]
    let focus: Int?
    var expanded = false
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        let bars = drivers.flatMap { $0.bars }
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Stint e gomme", unit: "giri", onExpand: onExpand)
            if bars.isEmpty {
                Text("Nessun dato sugli stint per questa sessione.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Chart(bars) { s in
                    BarMark(xStart: .value("Inizio", s.start - 1),
                            xEnd: .value("Fine", s.end),
                            y: .value("Pilota", s.name))
                    .foregroundStyle(by: .value("Mescola", s.compound))
                    .opacity(focus == nil || focus == s.driverId ? 1 : 0.3)
                    .cornerRadius(4)
                }
                .chartForegroundStyleScale(domain: compoundDomain, range: compoundRange)
                .chartYScale(domain: drivers.map { $0.name })
                .frame(height: CGFloat(drivers.count) * (expanded ? 40 : 30) + 60)
            }
        }
        .card()
    }
}

struct LapEvolutionChart: View {
    let drivers: [DriverPace]
    let focus: Int?
    var expanded = false
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        let all = drivers.flatMap { $0.clean }.map { $0.time }
        let lo = (all.min() ?? 0) - 0.3
        let hi = (all.max() ?? 1) + 0.3
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Tempi sul giro", unit: "per numero di giro",
                       info: "I pallini sono colorati per mescola (rosso soft, giallo medium, bianco hard).",
                       onExpand: onExpand)
            Chart {
                ForEach(drivers) { d in
                    ForEach(d.clean) { l in
                        LineMark(x: .value("Giro", l.lap), y: .value("Tempo", l.time),
                                 series: .value("Pilota", d.name))
                        .foregroundStyle(by: .value("Pilota", d.name))
                        .opacity(focus == nil || focus == d.id ? 1 : 0.2)
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                        PointMark(x: .value("Giro", l.lap), y: .value("Tempo", l.time))
                            .foregroundStyle(compoundColor(l.compound))
                            .opacity(focus == nil || focus == d.id ? 1 : 0.2)
                            .symbolSize(22)
                    }
                }
            }
            .chartForegroundStyleScale(domain: drivers.map { $0.name }, range: drivers.map { $0.color })
            .chartYScale(domain: lo...hi)
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(fmtLap(v)).font(.caption2) }
                    }
                }
            }
            .frame(height: expanded ? 420 : 240)
        }
        .card()
    }
}

struct SpreadChart: View {
    let drivers: [DriverPace]
    let focus: Int?
    var expanded = false
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        let all = drivers.flatMap { $0.clean }.map { $0.time }
        let lo = (all.min() ?? 0) - 0.3
        let hi = (all.max() ?? 1) + 0.3
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Spread dei tempi", unit: "scatola = 50% centrale",
                       info: "Linea bianca: mediana. Scatola: dal 25° al 75° percentile. Baffi: giro migliore e peggiore tra quelli puliti.",
                       onExpand: onExpand)
            Chart {
                ForEach(drivers) { d in
                    let a = focus == nil || focus == d.id ? 1.0 : 0.25
                    ForEach(d.clean) { l in
                        PointMark(x: .value("Pilota", d.name), y: .value("Tempo", l.time))
                            .foregroundStyle(d.color.opacity(0.28 * a))
                            .symbolSize(10)
                    }
                    RuleMark(x: .value("Pilota", d.name),
                             yStart: .value("Min", d.lo), yEnd: .value("Max", d.hi))
                    .foregroundStyle(d.color.opacity(0.8 * a))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    RectangleMark(x: .value("Pilota", d.name),
                                  yStart: .value("Q1", d.q1), yEnd: .value("Q3", d.q3),
                                  width: .fixed(expanded ? 34 : 22))
                    .foregroundStyle(d.color.opacity(0.6 * a))
                    RectangleMark(x: .value("Pilota", d.name), y: .value("Mediana", d.median),
                                  width: .fixed(expanded ? 40 : 28), height: .fixed(3))
                    .foregroundStyle(.white.opacity(a))
                }
            }
            .chartYScale(domain: lo...hi)
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(fmtLap(v)).font(.caption2) }
                    }
                }
            }
            .frame(height: expanded ? 420 : 260)
        }
        .card()
    }
}

struct DegradationChart: View {
    let stints: [StintInfo]
    let fuel: Double
    let focus: Int?
    var expanded = false
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Degrado gomme", unit: "tempo vs età gomma",
                       info: fuel > 0
                       ? "Con correzione carburante (\(f2(fuel)) s/giro): la pendenza è il degrado reale stimato."
                       : "Senza correzione carburante: il degrado appare ridotto dal calo di peso.",
                       onExpand: onExpand)
            if stints.isEmpty {
                Text("Nessuno stint con abbastanza giri puliti. Riduci il minimo di giri.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(stints) { s in
                        let a = focus == nil || focus == s.driverNumber ? 1.0 : 0.2
                        ForEach(s.laps) { l in
                            PointMark(x: .value("Età gomma", l.tyreAge),
                                      y: .value("Tempo", s.corrected(l, fuel: fuel)))
                            .foregroundStyle(s.color.opacity(a))
                            .symbolSize(26)
                        }
                        if let r = s.regression(fuel: fuel),
                           let a0 = s.laps.first?.tyreAge, let b0 = s.laps.last?.tyreAge {
                            LineMark(x: .value("Età gomma", a0),
                                     y: .value("Tempo", r.intercept + r.slope * Double(a0)),
                                     series: .value("Stint", s.id))
                            .foregroundStyle(s.color.opacity(a))
                            LineMark(x: .value("Età gomma", b0),
                                     y: .value("Tempo", r.intercept + r.slope * Double(b0)),
                                     series: .value("Stint", s.id))
                            .foregroundStyle(s.color.opacity(a))
                        }
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel {
                            if let v = value.as(Double.self) { Text(fmtLap(v)).font(.caption2) }
                        }
                    }
                }
                .frame(height: expanded ? 420 : 260)
            }
        }
        .card()
    }
}

struct StintTable: View {
    let stints: [StintInfo]
    let fuel: Double
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "Stint e long run", unit: "s/giro = degrado", onExpand: onExpand)
            HStack {
                Text("Pilota").frame(maxWidth: .infinity, alignment: .leading)
                Text("Giri").frame(width: 34, alignment: .trailing)
                Text("Media").frame(width: 70, alignment: .trailing)
                Text("σ").frame(width: 44, alignment: .trailing)
                Text("Degrado").frame(width: 66, alignment: .trailing)
            }
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            if stints.isEmpty {
                Text("Nessuno stint con abbastanza giri puliti.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(stints) { s in
                let slope = s.regression(fuel: fuel)?.slope
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(s.color).frame(width: 9, height: 9)
                        Text(s.name).font(.subheadline.weight(.semibold))
                        Circle().strokeBorder(compoundColor(s.compound), lineWidth: 3).frame(width: 14, height: 14)
                        Text("\(s.lapStart)–\(s.lapEnd)").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(s.laps.count)").frame(width: 34, alignment: .trailing)
                    Text(fmtLap(s.mean)).frame(width: 70, alignment: .trailing)
                    Text(f2(s.std)).frame(width: 44, alignment: .trailing)
                    Text(slope.map { String(format: "%+.3f", $0) } ?? "–")
                        .foregroundStyle((slope ?? 0) > 0.08 ? Color.orange : Color.primary)
                        .frame(width: 66, alignment: .trailing)
                }
                .font(.footnote.monospacedDigit())
            }
        }
        .card()
    }
}

struct PaceSection: View {
    @ObservedObject var vm: ViewModel
    let wide: Bool
    @State private var fuelOn = true
    @State private var minLaps = 5
    @State private var selected: Set<Int> = []
    @State private var focusDriver: Int?
    
    func toggle(_ id: Int) {
        if selected.contains(id) {
            selected.remove(id)
            if focusDriver == id { focusDriver = nil }
        } else if selected.count < 8 {
            selected.insert(id)
        }
    }
    
    func controls(_ p: PaceAnalysis) -> some View {
        let isPractice = (vm.session?.session_name ?? "").lowercased().contains("practice")
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(isPractice ? "Long run delle libere" : "Analisi del passo", systemImage: "person.2")
                    .font(.headline)
                InfoButton(text: isPractice
                           ? "Scegli i piloti da analizzare: tutti i widget mostrano solo quelli selezionati. Un long run è uno stint con almeno \(minLaps) giri puliti."
                           : "Scegli i piloti da analizzare: tutti i widget mostrano solo quelli selezionati. Gli stint con meno giri del minimo non entrano nel degrado.")
            }
            Toggle("Correzione carburante (\(f2(Tune.fuelEffect)) s/giro)", isOn: $fuelOn)
            Stepper("Giri minimi per stint: \(minLaps)", value: $minLaps, in: 3...20)
            HStack {
                Text("Piloti (max 8) · \(selected.count) selezionati")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button("Top 5 per passo") { selected = Set(p.drivers.prefix(5).map { $0.id }) }
                    .font(.footnote.weight(.semibold))
                Button("Azzera") { selected = []; focusDriver = nil }
                    .font(.footnote.weight(.semibold))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                ForEach(p.drivers) { d in
                    let on = selected.contains(d.id)
                    Button { toggle(d.id) } label: {
                        HStack(spacing: 6) {
                            Circle().fill(d.color).frame(width: 9, height: 9)
                            Text(d.name).font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .flat(tint: on ? d.color : nil)
                        .opacity(on ? 1 : 0.7)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }
    
    var body: some View {
        VStack(spacing: 6) {
            if vm.session == nil {
                HintCard(text: "Scegli una gara, una sprint o una sessione di prove libere dal titolo in alto.")
            } else if let p = vm.paceResult {
                if p.drivers.isEmpty {
                    HintCard(text: "Nessun giro utile trovato per questa sessione.")
                } else {
                    let chosen = p.drivers.filter { selected.contains($0.id) }
                    let fuel = fuelOn ? Tune.fuelEffect : 0
                    let stints = chosen.flatMap { $0.stints }.filter { $0.laps.count >= minLaps }
                    
                    controls(p)
                    if chosen.isEmpty {
                        HintCard(text: "Seleziona almeno un pilota per vedere i grafici.")
                    } else {
                        SectionTitle(text: "Passo", icon: "speedometer")
                        PairRow(wide: wide) {
                            Expandable(title: "Passo") { e, x in
                                PaceRankingChart(drivers: chosen, focus: $focusDriver, expanded: e, onExpand: x)
                            }
                        } right: {
                            Expandable(title: "Tempi sul giro") { e, x in
                                LapEvolutionChart(drivers: chosen, focus: focusDriver, expanded: e, onExpand: x)
                            }
                        }
                        SectionTitle(text: "Gomme e stint", icon: "circle.dotted")
                        PairRow(wide: wide) {
                            Expandable(title: "Stint e gomme") { e, x in
                                StrategyChart(drivers: chosen, focus: focusDriver, expanded: e, onExpand: x)
                            }
                        } right: {
                            Expandable(title: "Spread dei tempi") { e, x in
                                SpreadChart(drivers: chosen, focus: focusDriver, expanded: e, onExpand: x)
                            }
                        }
                        SectionTitle(text: "Degrado", icon: "chart.line.downtrend.xyaxis")
                        PairRow(wide: wide) {
                            Expandable(title: "Degrado gomme") { e, x in
                                DegradationChart(stints: stints, fuel: fuel, focus: focusDriver,
                                                 expanded: e, onExpand: x)
                            }
                        } right: {
                            Expandable(title: "Stint e long run") { _, x in
                                StintTable(stints: stints, fuel: fuel, onExpand: x)
                            }
                        }
                    }
                }
            } else if vm.loadingParts.contains(.passo) {
                LoadingCard(text: "Analizzo il passo di tutti i piloti…")
            } else if let e = vm.partErrors[.passo] {
                ErrorCard(text: e)
            }
        }
        .onChange(of: vm.session?.session_key) { _, _ in selected = []; focusDriver = nil }
        // Una sola selezione: si parte dai piloti a confronto, poi qui si può cambiare
        .onChange(of: vm.selected, initial: true) { _, now in selected = Set(now.map { $0.driver_number }) }
    }
}

// MARK: - Sezione Aerodinamica (Downforce Map)

struct AeroItem: Identifiable {
    let id: Int
    let name: String
    let color: Color
    let x: Double
    let y: Double
    let p: AeroPoint
}

func aeroItems(_ r: AeroResult, teams: Bool, session: Bool) -> [AeroItem] {
    var src = r.points
    if teams {
        var bestByTeam: [String: AeroPoint] = [:]
        for p in src {
            if let cur = bestByTeam[p.team], cur.time <= p.time { continue }
            bestByTeam[p.team] = p
        }
        src = Array(bestByTeam.values)
    }
    return src.map { p in
        AeroItem(id: p.driver.driver_number,
                 name: teams ? String(p.team.prefix(14)) : p.driver.label,
                 color: teams ? Color(hex: p.driver.team_colour) : p.color,
                 x: r.length / p.time * 3.6,
                 y: session ? p.topSession : p.topLap,
                 p: p)
    }
}

struct AeroMapCard: View {
    let result: AeroResult
    @Binding var teams: Bool
    @Binding var useSession: Bool
    @Binding var selected: Int?
    var onExpand: (() -> Void)? = nil
    
    func label(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white.opacity(0.85))
            .multilineTextAlignment(.center)
            .padding(4)
    }
    
    func handleTap(_ location: CGPoint, proxy: ChartProxy, geo: GeometryProxy, items: [AeroItem]) {
        guard let anchor = proxy.plotFrame else { return }
        let rect = geo[anchor]
        let px = location.x - rect.minX
        let py = location.y - rect.minY
        var bestD = CGFloat.infinity
        var pick: Int?
        for it in items {
            guard let x = proxy.position(forX: it.x), let y = proxy.position(forY: it.y) else { continue }
            let d = hypot(x - px, y - py)
            if d < bestD { bestD = d; pick = it.id }
        }
        selected = (pick != nil && bestD < 40) ? pick : nil
    }
    
    var body: some View {
        let items = aeroItems(result, teams: teams, session: useSession)
        let cx = items.map { $0.x }.reduce(0, +) / Double(max(items.count, 1))
        let cy = items.map { $0.y }.reduce(0, +) / Double(max(items.count, 1))
        let hx = max(items.map { abs($0.x - cx) }.max() ?? 1, 0.4) * 1.5
        let hy = max(items.map { abs($0.y - cy) }.max() ?? 1, 0.8) * 1.5
        let diag: [(String, Double, Double)] = [
            ("eff", cx - hx, cy - hy), ("eff", cx + hx, cy + hy),
            ("dwn", cx - hx, cy + hy), ("dwn", cx + hx, cy - hy)
        ]
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Downforce Map", unit: "velocità di punta vs media",
                       info: "In alto a destra: alta efficienza. In alto a sinistra: poca deportanza (veloce in rettilineo, lento nel giro). In basso a destra: molta deportanza. In basso a sinistra: bassa efficienza. Gli assi si incrociano sulla media dei punti. È un indicatore: scia, DRS, carburante e programmi di lavoro influenzano i valori, quindi nelle libere va letto con cautela.",
                       onExpand: onExpand)
            
            Picker("Punti", selection: $teams) {
                Text("Team").tag(true)
                Text("Piloti").tag(false)
            }
            .pickerStyle(.segmented)
            Picker("Velocità di punta", selection: $useSession) {
                Text("Del giro migliore").tag(false)
                Text("Massima sessione").tag(true)
            }
            .pickerStyle(.segmented)
            
            if items.count < 2 {
                Text("Dati di velocità insufficienti per questa sessione.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(0..<4, id: \.self) { i in
                        LineMark(x: .value("Media", diag[i].1), y: .value("Punta", diag[i].2),
                                 series: .value("Linea", diag[i].0))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                    RuleMark(x: .value("Media", cx))
                        .foregroundStyle(.white.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    RuleMark(y: .value("Punta", cy))
                        .foregroundStyle(.white.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    ForEach(items) { it in
                        if selected == it.id {
                            PointMark(x: .value("Media", it.x), y: .value("Punta", it.y))
                                .foregroundStyle(.white)
                                .symbolSize(300)
                        }
                        PointMark(x: .value("Media", it.x), y: .value("Punta", it.y))
                            .foregroundStyle(it.color)
                            .symbolSize(130)
                            .annotation(position: .top, spacing: 3) {
                                Text(it.name)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(it.color)
                            }
                    }
                }
                .chartXScale(domain: (cx - hx)...(cx + hx))
                .chartYScale(domain: (cy - hy)...(cy + hy))
                .chartXAxisLabel("Velocità media (km/h)")
                .chartYAxisLabel("Velocità di punta (km/h)")
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 7)) }
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 6)) }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .gesture(
                                SpatialTapGesture().onEnded { v in
                                    handleTap(v.location, proxy: proxy, geo: geo, items: items)
                                }
                            )
                    }
                }
                .frame(height: 420)
                .overlay(alignment: .topLeading) { label("Bassa\ndeportanza") }
                .overlay(alignment: .topTrailing) { label("Alta\nefficienza") }
                .overlay(alignment: .bottomLeading) { label("Bassa\nefficienza") }
                .overlay(alignment: .bottomTrailing) { label("Alta\ndeportanza") }
                .overlay(alignment: .top) { label("Basso drag") }
                .overlay(alignment: .bottom) { label("Alto drag") }
                
                Text(result.note).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

struct AeroTableCard: View {
    let result: AeroResult
    let teams: Bool
    let useSession: Bool
    @Binding var selected: Int?
    let onOpen: (AeroItem) -> Void
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        let items = aeroItems(result, teams: teams, session: useSession)
        let cx = items.map { $0.x }.reduce(0, +) / Double(max(items.count, 1))
        let cy = items.map { $0.y }.reduce(0, +) / Double(max(items.count, 1))
        let hx = max(items.map { abs($0.x - cx) }.max() ?? 1, 0.4)
        let hy = max(items.map { abs($0.y - cy) }.max() ?? 1, 0.8)
        // Indici relativi: efficienza = alto-alto, deportanza = media alta e punta bassa
        let rows = items.map { it -> (AeroItem, Double, Double) in
            let nx = (it.x - cx) / hx
            let ny = (it.y - cy) / hy
            return (it, (nx + ny) / 2, (nx - ny) / 2)
        }.sorted { $0.1 > $1.1 }
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "Classifica aerodinamica", unit: "indici relativi",
                       info: "Efficienza: più alto = più veloce sia in media sia in punta. Deportanza: più alto = più veloce nel giro rispetto alla punta. Sono indici da -1 a +1 rispetto alla media del gruppo, non misure assolute.",
                       onExpand: onExpand)
            
            if let sel = selected, let it = items.first(where: { $0.id == sel }) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Circle().fill(it.color).frame(width: 10, height: 10)
                        Text(teams ? it.p.team : it.p.driver.full_name ?? it.p.driver.label)
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        Button { selected = nil } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    Text("\(it.p.driver.label) · giro \(it.p.lap) · \(fmtLap(it.p.time))")
                        .font(.caption.monospacedDigit())
                    Text("Media \(f1(it.x)) km/h · punta \(Int(it.y)) km/h")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button {
                        onOpen(it)
                    } label: {
                        Label("Apri il giro in telemetria", systemImage: "waveform.path.ecg")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            
            HStack(spacing: 4) {
                Text(teams ? "Team" : "Pilota").frame(maxWidth: .infinity, alignment: .leading)
                Text("Media").frame(width: 56, alignment: .trailing)
                Text("Punta").frame(width: 52, alignment: .trailing)
                Text("Effic.").frame(width: 50, alignment: .trailing)
                Text("Depor.").frame(width: 50, alignment: .trailing)
            }
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            
            ForEach(rows, id: \.0.id) { row in
                let it = row.0
                Button {
                    selected = (selected == it.id) ? nil : it.id
                } label: {
                    HStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(it.color).frame(width: 9, height: 9)
                            Text(it.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(f1(it.x)).frame(width: 56, alignment: .trailing)
                        Text("\(Int(it.y))").frame(width: 52, alignment: .trailing)
                        Text(String(format: "%+.2f", row.1)).frame(width: 50, alignment: .trailing)
                            .foregroundStyle(row.1 >= 0 ? Color.green : Color.orange)
                        Text(String(format: "%+.2f", row.2)).frame(width: 50, alignment: .trailing)
                            .foregroundStyle(row.2 >= 0 ? Color.cyan : Color.secondary)
                    }
                    .font(.footnote.monospacedDigit())
                    .padding(.vertical, 3)
                    .padding(.horizontal, 4)
                    .background(selected == it.id ? it.color.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }
}

struct AeroSection: View {
    @ObservedObject var vm: ViewModel
    let wide: Bool
    @State private var teams = true
    @State private var useSession = false
    @State private var selected: Int?
    
    var body: some View {
        VStack(spacing: 6) {
            if vm.session == nil {
                HintCard(text: "Scegli una sessione dal titolo in alto. La Downforce Map ha più senso in qualifica o in prove libere con giri veloci.")
            } else if let r = vm.aeroResult {
                if r.points.count < 2 {
                    HintCard(text: "Dati di velocità insufficienti per questa sessione.")
                } else {
                    PairRow(wide: wide) {
                        Expandable(title: "Downforce Map") { _, x in
                            AeroMapCard(result: r, teams: $teams, useSession: $useSession,
                                        selected: $selected, onExpand: x)
                        }
                    } right: {
                        Expandable(title: "Classifica aerodinamica") { _, x in
                            AeroTableCard(result: r, teams: teams, useSession: useSession,
                                          selected: $selected,
                                          onOpen: { it in
                                Task { await vm.analyzeLap(driver: it.p.driver, lap: it.p.lap) }
                            }, onExpand: x)
                        }
                    }
                }
            } else if vm.loadingParts.contains(.aero) {
                LoadingCard(text: "Calcolo velocità media e di punta…")
            } else if let e = vm.partErrors[.aero] {
                ErrorCard(text: e)
            }
        }
        .onChange(of: vm.session?.session_key) { _, _ in selected = nil }
    }
}

// MARK: - Sezione Contesto (meteo, eventi, circuito)

struct InfoRow: View {
    let title: String
    let value: String
    
    var body: some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

struct Tile: View {
    let title: String
    let value: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.monospacedDigit().weight(.semibold))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SessionInfoCard: View {
    let session: Session
    let ctx: ContextData
    let telemetryCorners: Int?
    var onExpand: (() -> Void)? = nil
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Sessione e circuito", onExpand: onExpand)
            InfoRow(title: "Sessione", value: session.session_name)
            if let c = session.circuit_short_name { InfoRow(title: "Circuito", value: c) }
            if let l = session.location {
                InfoRow(title: "Luogo", value: [l, session.country_name].compactMap { $0 }.joined(separator: ", "))
            }
            if let d = session.date_start {
                InfoRow(title: "Inizio", value: d.formatted(date: .abbreviated, time: .shortened))
            }
            if let t = ctx.totalLaps { InfoRow(title: "Giri massimi negli stint", value: "\(t)") }
            if let n = ctx.cornerCount {
                InfoRow(title: "Curve (ufficiali)", value: "\(n)")
            } else if let n = telemetryCorners {
                InfoRow(title: "Curve (rilevate)", value: "\(n)")
            } else {
                InfoRow(title: "Curve", value: "non disponibile")
            }
        }
        .card()
    }
}

struct WeatherCard: View {
    let weather: [Weather]
    var expanded = false
    var onExpand: (() -> Void)? = nil
    @State private var sel: Date?
    @State private var pinned: Date?
    
    func stat(_ vals: [Double]) -> String {
        guard let lo = vals.min(), let hi = vals.max() else { return "–" }
        let avg = vals.reduce(0, +) / Double(vals.count)
        return "\(Int(lo))–\(Int(hi)) (med \(Int(avg)))"
    }
    
    func nearest(_ d: Date) -> Weather? {
        weather.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }
    }
    
    func readout(_ w: Weather) -> String {
        var parts = [w.date.formatted(date: .omitted, time: .shortened)]
        if let t = w.track_temperature { parts.append("Pista \(f1(t))°C") }
        if let t = w.air_temperature { parts.append("Aria \(f1(t))°C") }
        if let h = w.humidity { parts.append("Umidità \(Int(h))%") }
        if let ws = w.wind_speed { parts.append("Vento \(f1(ws)) m/s") }
        if let r = w.rainfall, r > 0 { parts.append("Pioggia") }
        return parts.joined(separator: " · ")
    }
    
    var body: some View {
        let air = weather.compactMap { $0.air_temperature }
        let track = weather.compactMap { $0.track_temperature }
        let hum = weather.compactMap { $0.humidity }
        let wind = weather.compactMap { $0.wind_speed }
        let rain = weather.filter { ($0.rainfall ?? 0) > 0 }.count
        let windText = wind.isEmpty
        ? "–"
        : "med \(f1(wind.reduce(0, +) / Double(wind.count))) · max \(f1(wind.max() ?? 0))"
        let marked = pinned.flatMap { nearest($0) }
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "Meteo", unit: "durante la sessione",
                       info: "Tocca o passa sul grafico per leggere temperatura di pista e aria, umidità e vento in quel momento.",
                       onExpand: onExpand)
            if weather.isEmpty {
                Text("Nessun dato meteo per questa sessione.").font(.footnote).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    Tile(title: "Pista °C", value: stat(track))
                    Tile(title: "Aria °C", value: stat(air))
                    Tile(title: "Umidità %", value: stat(hum))
                    Tile(title: "Vento m/s", value: windText)
                    Tile(title: "Pioggia",
                         value: rain == 0 ? "assente" : "\(Int(Double(rain) / Double(weather.count) * 100))% del tempo")
                }
                
                Text(marked.map { readout($0) } ?? "Tocca il grafico per leggere i valori.")
                    .font(.footnote.monospacedDigit().weight(marked == nil ? .regular : .semibold))
                    .foregroundStyle(marked == nil ? Color.secondary : Color.primary)
                
                Chart {
                    ForEach(weather) { w in
                        if let t = w.track_temperature {
                            LineMark(x: .value("Ora", w.date), y: .value("°C", t),
                                     series: .value("Serie", "Pista"))
                            .foregroundStyle(by: .value("Serie", "Pista"))
                        }
                        if let a = w.air_temperature {
                            LineMark(x: .value("Ora", w.date), y: .value("°C", a),
                                     series: .value("Serie", "Aria"))
                            .foregroundStyle(by: .value("Serie", "Aria"))
                        }
                    }
                    if let m = marked {
                        RuleMark(x: .value("Ora", m.date))
                            .foregroundStyle(.white.opacity(0.7))
                        if let t = m.track_temperature {
                            PointMark(x: .value("Ora", m.date), y: .value("°C", t))
                                .foregroundStyle(Color.orange)
                                .symbolSize(90)
                        }
                        if let a = m.air_temperature {
                            PointMark(x: .value("Ora", m.date), y: .value("°C", a))
                                .foregroundStyle(Color.cyan)
                                .symbolSize(90)
                        }
                    }
                }
                .chartForegroundStyleScale(domain: ["Pista", "Aria"], range: [Color.orange, Color.cyan])
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXSelection(value: $sel)
                .frame(height: expanded ? 340 : 190)
                .onChange(of: sel) { _, new in
                    if let new { pinned = new }
                }
            }
        }
        .card()
    }
}

struct RaceControlCard: View {
    let rc: [RaceControl]
    var onExpand: (() -> Void)? = nil
    
    func up(_ r: RaceControl) -> String { (r.message ?? "").uppercased() }
    
    var events: [RaceControl] {
        rc.filter { r in
            let m = up(r)
            let f = (r.flag ?? "").uppercased()
            let c = (r.category ?? "").uppercased()
            return c == "SAFETYCAR" || f == "RED" || f == "CHEQUERED"
            || m.contains("PENALTY") || m.contains("INVESTIGATION") || m.contains("INCIDENT")
        }
        .sorted { $0.date < $1.date }
    }
    
    var body: some View {
        let sc = rc.filter { up($0).contains("SAFETY CAR") && !up($0).contains("VIRTUAL") && up($0).contains("DEPLOYED") }.count
        let vsc = rc.filter { up($0).contains("VIRTUAL SAFETY CAR") && up($0).contains("DEPLOYED") }.count
        let red = rc.filter { ($0.flag ?? "").uppercased() == "RED" }.count
        let yellow = rc.filter { ($0.flag ?? "").uppercased().contains("YELLOW") }.count
        let pen = rc.filter { up($0).contains("PENALTY") }.count
        let inv = rc.filter { up($0).contains("INVESTIGATION") }.count
        let list = events
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "Direzione gara", unit: "eventi",
                       info: "Conteggi stimati dai testi dei messaggi ufficiali.",
                       onExpand: onExpand)
            if rc.isEmpty {
                Text("Nessun messaggio della direzione gara.").font(.footnote).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                    Tile(title: "Safety Car", value: "\(sc)")
                    Tile(title: "VSC", value: "\(vsc)")
                    Tile(title: "Bandiere rosse", value: "\(red)")
                    Tile(title: "Bandiere gialle", value: "\(yellow)")
                    Tile(title: "Penalità", value: "\(pen)")
                    Tile(title: "Investigazioni", value: "\(inv)")
                }
                DisclosureGroup("Eventi principali (\(list.count))") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(list.prefix(60).enumerated()), id: \.offset) { _, r in
                            HStack(alignment: .top, spacing: 8) {
                                Text(r.date.formatted(date: .omitted, time: .shortened))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 52, alignment: .leading)
                                if let l = r.lap_number {
                                    Text("G\(l)").font(.caption.bold()).frame(width: 30, alignment: .leading)
                                }
                                Text(r.message ?? "").font(.caption)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
        .card()
    }
}

struct ContextSection: View {
    @ObservedObject var vm: ViewModel
    let wide: Bool
    
    var body: some View {
        VStack(spacing: 6) {
            if vm.session == nil {
                HintCard(text: "Scegli anno, Gran Premio e sessione dal titolo in alto per vedere meteo e contesto.")
            } else if let ctx = vm.contextData, let s = vm.session {
                PairRow(wide: wide) {
                    Expandable(title: "Sessione e circuito") { _, x in
                        SessionInfoCard(session: s, ctx: ctx,
                                        telemetryCorners: vm.comparison?.cornerCount, onExpand: x)
                    }
                } right: {
                    Expandable(title: "Direzione gara") { _, x in
                        if let rc = ctx.rc {
                            RaceControlCard(rc: rc, onExpand: x)
                        } else {
                            ErrorCard(text: "Direzione gara non disponibile. Riprova con ⌘R.")
                        }
                    }
                }
                Expandable(title: "Meteo") { e, x in
                    WeatherCard(weather: ctx.weather, expanded: e, onExpand: x)
                }
            } else if vm.loadingParts.contains(.contesto) {
                LoadingCard(text: "Carico meteo e contesto…")
            } else if let e = vm.partErrors[.contesto] {
                ErrorCard(text: e)
            }
        }
    }
}
