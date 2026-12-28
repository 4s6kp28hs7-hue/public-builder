import SwiftUI

// MARK: - Parti comuni ai pannelli del replay

enum ReplayTint {
    static let purple = Theme.best
    static let green = Color(red: 0.25, green: 0.85, blue: 0.4)
    static let yellow = Color(red: 0.98, green: 0.82, blue: 0.2)
    static let red = Color(red: 1, green: 0.3, blue: 0.27)
    static let orange = Color(red: 1, green: 0.62, blue: 0.15)
    static let blue = Color(red: 0.4, green: 0.65, blue: 1)

    static func status(_ s: TrackStatus) -> Color {
        switch s {
        case .green: return green
        case .yellow: return yellow
        case .safetyCar, .virtualSafetyCar: return orange
        case .red: return red
        case .finished: return .white
        }
    }

    static func flag(_ f: String?) -> Color {
        switch f {
        case "GREEN", "CLEAR": return green
        case "YELLOW", "DOUBLE YELLOW": return yellow
        case "SC": return orange
        case "RED": return red
        case "BLUE": return blue
        case "CHEQUERED", "BLACK AND WHITE", "BLACK": return .white
        default: return Color(white: 0.6)
        }
    }

    static func marker(_ k: TimelineMarker.Kind) -> Color {
        switch k {
        case .start: return green
        case .yellow: return yellow
        case .safetyCar, .virtualSafetyCar, .penalty: return orange
        case .red: return red
        case .finish: return .white
        case .pit: return blue
        case .overtake: return Color(white: 0.6)
        case .radio: return Color(white: 0.4)
        }
    }
}

extension TrackStatus {
    var title: String {
        switch self {
        case .green: return "Track clear"
        case .yellow: return "Yellow flag"
        case .safetyCar: return "Safety car"
        case .virtualSafetyCar: return "VSC"
        case .red: return "Red flag"
        case .finished: return "Finished"
        }
    }
}

enum ReplayText {
    @MainActor private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// Ora del dispositivo.
    @MainActor
    static func time(_ t: Double) -> String { formatter.string(from: Date(timeIntervalSince1970: t)) }

    static func gap(_ g: GapValue?) -> String? {
        switch g {
        case .seconds(let s)?: return String(format: "%+.3f", s)
        case .laps(let n)?: return n == 1 ? "+1 lap" : "+\(n) laps"
        case nil: return nil
        }
    }

    static func rate(_ r: Double) -> String { r == 0.5 ? "½×" : String(format: "%g×", r) }
}

/// Mostra il pannello solo a replay aperto; altrimenti spiega e offre di avviarlo.
struct ReplayGate<Content: View>: View {
    @ObservedObject var window: WindowState
    @ObservedObject var replay: ReplayModel
    let id: String
    let text: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Theme.plot
            if replay.active { content() } else { ReplayStart(vm: window.vm, replay: replay, id: id, text: text) }
        }
        .onAppear { replay.attach(window.vm) }
    }
}

private struct ReplayStart: View {
    @ObservedObject var vm: ViewModel
    @ObservedObject var replay: ReplayModel
    let id: String
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Text(text).foregroundStyle(.secondary)
            switch replay.phase {
            case .loading: loading
            case .failed(let e):
                Text(e).foregroundStyle(ReplayTint.orange)
                if replay.needsAccount { AccountButton() }
                start("Retry")
            default:
                if vm.session == nil { Text("Open a session with ⌘O.") } else { start(inProgress ? "Follow live" : "Start replay") }
            }
        }
        .font(Theme.body)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var inProgress: Bool {
        LiveWindow.contains(ReplayModel.wall(), start: vm.session?.date_start?.timeIntervalSince1970, end: vm.session?.date_end?.timeIntervalSince1970)
    }

    private var loading: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(replay.isLive ? "Connecting to the live session…" : "Preparing the replay…").foregroundStyle(.secondary)
            Button("Cancel") { replay.close() }
                .buttonStyle(BarButtonStyle())
                .accessibilityIdentifier("\(id).cancel")
        }
    }

    private func start(_ title: String) -> some View {
        Button(title) {
            replay.attach(vm)
            replay.open()
        }
        .buttonStyle(BarButtonStyle(on: true))
        .accessibilityIdentifier("\(id).start")
    }
}

/// Riga in cima ai pannelli: stato della pista, giro, meteo.
struct ReplayInfoLine: View {
    let state: SessionState
    let total: Int?                                 // nil con il blocco spoiler
    var part = "Q"                                  // "SQ" nella sprint

    var body: some View {
        HStack(spacing: 10) {
            ReplayStatusChip(state: state)
            if let p = state.part { Text("\(part)\(p)").fontWeight(.semibold).foregroundStyle(Theme.brand).fixedSize() }
            if let l = state.lap { Text("Lap \(l)" + (total.map { " of \($0)" } ?? "")).fontWeight(.semibold).fixedSize() }
            if let w = state.weather { Text(Self.weather(w)).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
        .font(Theme.small.monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: Theme.row)
    }

    private static func weather(_ w: WeatherReading) -> String {
        var p: [String] = []
        if let v = w.air { p.append(String(format: "air %.0f°C", v)) }
        if let v = w.track { p.append(String(format: "track %.0f°C", v)) }
        if let v = w.wind { p.append(String(format: "wind %.1f m/s", v)) }
        if w.rain == true { p.append("rain") }
        return p.joined(separator: " · ")
    }
}

struct ReplayStatusChip: View {
    let state: SessionState

    var body: some View {
        HStack(spacing: 4) {
            Rectangle().fill(ReplayTint.status(state.status)).frame(width: 8, height: 8)
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        guard state.status == .yellow, !state.yellowSectors.isEmpty else { return state.status.title }
        let list = state.yellowSectors.sorted().map { String($0) }.joined(separator: ", ")
        return "Yellow, \(state.yellowSectors.count == 1 ? "sector" : "sectors") \(list)"
    }
}

extension ReplayModel {
    /// Colore del pilota: quello del confronto se è selezionato, altrimenti la squadra.
    func tint(_ driver: Int, _ vm: ViewModel) -> Color {
        guard let d = drivers[driver] else { return .gray }
        return vm.color(for: d)
    }

    func label(_ driver: Int) -> String { drivers[driver]?.label ?? "#\(driver)" }

    /// Per l'ingegnere: gli ultimi 20 secondi delle auto che si vedono, una lettura al secondo circa.
    var carBrief: String {
        let t = now
        return carDrivers.map { d in
            let list = cars.stream.samples(d, from: t - 20, to: t)
            let rows = list.enumerated().filter { $0.offset % 4 == 0 }.map { _, s in
                String(format: "%.0f s ago: ", t - s.time) + [s.speed.map { String(format: "%.0f km/h", $0) }, s.gear.map { "gear \($0)" },
                    s.throttle.map { String(format: "throttle %.0f%%", $0) }, s.brake.map { $0 > 0 ? "braking" : "no brake" }].compactMap { $0 }.joined(separator: ", ")
            }
            return "\(label(d)): " + (rows.isEmpty ? "no telemetry" : rows.joined(separator: "; "))
        }.joined(separator: "\n")
    }

    /// Seleziona come negli altri pannelli.
    func pick(_ driver: Int, _ vm: ViewModel) {
        guard let d = vm.drivers.first(where: { $0.driver_number == driver }) else { return }
        vm.toggle(d)
    }
}
