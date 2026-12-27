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
        case .green: return "Pista libera"
        case .yellow: return "Bandiera gialla"
        case .safetyCar: return "Safety Car"
        case .virtualSafetyCar: return "VSC"
        case .red: return "Bandiera rossa"
        case .finished: return "Finita"
        }
    }
}

enum ReplayText {
    @MainActor private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// Ora del dispositivo.
    @MainActor
    static func time(_ t: Double) -> String { formatter.string(from: Date(timeIntervalSince1970: t)) }

    static func gap(_ g: GapValue?) -> String? {
        switch g {
        case .seconds(let s)?: return String(format: "%+.3f", s)
        case .laps(let n)?: return n == 1 ? "+1 giro" : "+\(n) giri"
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
                start("Riprova")
            default:
                if vm.session == nil { Text("Apri una sessione con ⌘O.") } else { start("Avvia il replay") }
            }
        }
        .font(Theme.body)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loading: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text("Preparo il replay…").foregroundStyle(.secondary)
            Button("Annulla") { replay.close() }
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

    var body: some View {
        HStack(spacing: 10) {
            ReplayStatusChip(state: state)
            if let l = state.lap { Text("Giro \(l)" + (total.map { " di \($0)" } ?? "")).fontWeight(.semibold).fixedSize() }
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
        if let v = w.air { p.append(String(format: "aria %.0f°", v)) }
        if let v = w.track { p.append(String(format: "pista %.0f°", v)) }
        if let v = w.wind { p.append(String(format: "vento %.1f m/s", v)) }
        if w.rain == true { p.append("pioggia") }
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
        return "Gialla, settori \(list)"
    }
}

extension ReplayModel {
    /// Colore del pilota: quello del confronto se è selezionato, altrimenti la squadra.
    func tint(_ driver: Int, _ vm: ViewModel) -> Color {
        guard let d = drivers[driver] else { return .gray }
        return vm.selected.contains { $0.driver_number == driver } ? vm.color(for: d) : Color(hex: d.team_colour)
    }

    func label(_ driver: Int) -> String { drivers[driver]?.label ?? "#\(driver)" }

    /// Seleziona come negli altri pannelli.
    func pick(_ driver: Int, _ vm: ViewModel) {
        guard let d = vm.drivers.first(where: { $0.driver_number == driver }) else { return }
        vm.toggle(d)
    }
}
