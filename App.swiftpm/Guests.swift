import SwiftUI

// MARK: - Giri ospiti nel confronto
// Un ospite è un `Driver` con un numero negativo, mai riusato: grafici e tabelle lo trattano come un pilota in più, e chi cerca un
// pilota della sessione non lo trova. Giri, gomme e tempi cancellati stanno accanto a quelli veri, con il suo numero.

struct Guest {
    let driver: Driver                      // numero negativo, sigla con ciò che lo distingue
    let real: Driver
    let session: Session
    let year: Int
    let laps: [Lap]
    let stints: [Stint]                     // con il numero dell'ospite
    let deleted: Set<Int>
    let color: Color
}

extension Driver {
    var isGuest: Bool { driver_number < 0 }

    func guest(_ number: Int, label: String) -> Driver {
        Driver(driver_number: number, name_acronym: label, full_name: full_name.map { $0 + label.dropFirst(self.label.count) },
               team_name: team_name, team_colour: team_colour)
    }
}

/// Piloti e giri di una sessione da cui prendere un ospite.
struct GuestSession {
    let session: Session
    let year: Int
    let drivers: [Driver]                   // dal giro migliore
    let laps: [Int: [Lap]]
    let stints: [Stint]
    let deleted: Set<LapRef>
    let deletedUnknown: Bool                // direzione gara non scaricata

    func fastest(_ d: Driver) -> Lap? {
        (laps[d.driver_number] ?? []).filter { $0.is_pit_out_lap != true && !deleted.contains(LapRef(driver: d.driver_number, lap: $0.lap_number)) }
            .min { ($0.lap_duration ?? .infinity) < ($1.lap_duration ?? .infinity) }
    }

    static func load(_ s: Session, year: Int) async throws -> GuestSession {
        let sk: Int = s.session_key
        SessionEnds.shared.set(s.date_end, session: sk)             // finita da tempo: i file restano buoni sul disco
        let drivers: [Driver] = try await API.get("/drivers?session_key=\(sk)")
        let all: [Lap] = try await API.get("/laps?session_key=\(sk)")
        let control: [RaceControl]? = try? await API.get("/race_control?session_key=\(sk)")
        let stints: [Stint]? = try? await API.get("/stints?session_key=\(sk)")
        try Task.checkCancellation()
        let timed: [Lap] = all.filter { $0.lap_duration != nil && $0.date_start != nil && $0.driver_number != nil }
        let by: [Int: [Lap]] = Dictionary(grouping: timed) { $0.driver_number ?? 0 }.mapValues { $0.sorted { $0.lap_number < $1.lap_number } }
        let raw = GuestSession(session: s, year: year, drivers: drivers, laps: by, stints: stints ?? [], deleted: Analyzer.deleted(control ?? [], all), deletedUnknown: control == nil)
        let order: [(d: Driver, t: Double)] = drivers.compactMap { d in raw.fastest(d)?.lap_duration.map { (d, $0) } }.sorted { $0.t < $1.t }
        return GuestSession(session: s, year: year, drivers: order.map { $0.d }, laps: by, stints: raw.stints, deleted: raw.deleted, deletedUnknown: raw.deletedUnknown)
    }
}

enum GuestColor {
    /// Lontani tra loro e dai colori delle squadre: un ospite ha spesso la stessa squadra del pilota accanto.
    static let list: [Color] = [.white, Color(red: 1, green: 0.42, blue: 0.95), Color(red: 1, green: 0.85, blue: 0.3), Color(red: 0.45, green: 0.95, blue: 1),
                                Color(red: 0.72, green: 0.6, blue: 1)]
}

// MARK: - Finestra "Add a lap"

struct AddLapWindow: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel
    @ObservedObject var desk: Desk
    @ObservedObject private var catalog = Catalog.shared
    @State private var picked: Session?
    @State private var loaded: GuestSession?
    @State private var problem: String?

    private struct Group: Identifiable {
        let year: Int
        let list: [Session]
        var id: Int { year }
    }

    /// Le sessioni sulla pista aperta, un gruppo per anno, dal più recente.
    private var groups: [Group] {
        guard let circuit = vm.session?.circuit_key else { return [] }
        return catalog.years.reversed().compactMap { y in
            let list: [Session] = (catalog.meetings[y] ?? []).flatMap { catalog.sessions[$0.meeting_key] ?? [] }
                .filter { $0.circuit_key == circuit && $0.session_name.hasPrefix("Day ") == false }
                .sorted { ($0.date_start ?? .distantPast) > ($1.date_start ?? .distantPast) }
            return list.isEmpty ? nil : Group(year: y, list: list)
        }
    }

    private var full: Bool { vm.selected.count >= Tune.maxTelemetryDrivers || vm.drivers.isEmpty }

    private var note: String {
        if vm.selected.count >= Tune.maxTelemetryDrivers { return "\(Tune.maxTelemetryDrivers) laps is the limit: remove one from Comparing first." }
        if loaded?.deletedUnknown == true { return "Race control not available for this session: deleted laps are not verified." }
        return "A click adds the driver's best lap. To pick another lap, use the lap menu in Comparing."
    }

    var body: some View {
        DeskWindow("Add a lap", id: "addlap", size: CGSize(width: 520, height: 470), close: { desk.panel = nil }) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sessions.frame(width: 190)
                    VLine()
                    SpoilerWatch(replay: window.replay) { hidden in drivers(hidden) }
                }
                HLine()
                PaneNote(text: note)
            }
        }
        .task {
            for y in catalog.years.reversed() where catalog.meetings[y] == nil { await catalog.load(y) }
        }
        .onChange(of: vm.session?.session_key, initial: true) { _, _ in picked = vm.session }
        .task(id: picked?.session_key) { await load() }
    }

    private func load() async {
        guard let s = picked else { return }
        (loaded, problem) = (nil, nil)
        let y: Int = groups.first { $0.list.contains(s) }?.year ?? vm.year
        do {
            let g: GuestSession = try await GuestSession.load(s, year: y)
            if picked == s { loaded = g }
        } catch {
            if picked == s, !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private var sessions: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { g in
                    Text(String(g.year)).fontWeight(.semibold).foregroundStyle(Theme.dim).padding(.horizontal, 9).frame(height: 22)
                    ForEach(g.list) { s in
                        Button { picked = s } label: {
                            HStack(spacing: 4) {
                                Text(s.title).foregroundStyle(Theme.text)
                                Spacer(minLength: 4)
                                if s.session_key == vm.session?.session_key { Text("open").foregroundStyle(Theme.dim) }
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                        }
                        .buttonStyle(RowButtonStyle(on: picked?.session_key == s.session_key))
                        .accessibilityIdentifier("addlap.session.\(s.session_key)")
                    }
                }
                if let e = catalog.errorText { PaneNote(text: e, kind: .problem) }
                else if catalog.years.contains(where: { catalog.meetings[$0] == nil }) { PaneNote(text: "Loading the calendar…", kind: .wait) }
            }
            .font(Theme.small)
            .lineLimit(1)
            .padding(.vertical, 3)
        }
    }

    @ViewBuilder
    private func drivers(_ hidden: Bool) -> some View {
        if let g = loaded {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if g.drivers.isEmpty { PaneNote(text: "No valid laps in this session.") }
                    ForEach(covered(g, hidden) ? g.drivers.sorted { $0.driver_number < $1.driver_number } : g.drivers) { d in row(d, g, covered(g, hidden)) }
                }
                .padding(.vertical, 3)
            }
            .frame(maxWidth: .infinity)
        } else {
            PaneNote(text: problem ?? "Loading laps…", kind: problem == nil ? .wait : .problem).frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// Con il replay coperto i tempi e l'ordine della sessione aperta direbbero com'è andata.
    private func covered(_ g: GuestSession, _ hidden: Bool) -> Bool { hidden && g.session.session_key == vm.session?.session_key }

    private func row(_ d: Driver, _ g: GuestSession, _ covered: Bool) -> some View {
        Button { vm.addGuest(d, from: g) } label: {
            HStack(spacing: 6) {
                Rectangle().fill(Color(hex: d.team_colour)).frame(width: 3, height: 12)
                Text(d.label).fontWeight(.semibold).foregroundStyle(Theme.text).frame(width: 34, alignment: .leading)
                Text(d.team_name ?? "").foregroundStyle(Theme.dim)
                Spacer(minLength: 4)
                if !covered { Text(g.fastest(d)?.lap_duration.map(fmtLap) ?? "–").monospacedDigit().foregroundStyle(Theme.text) }
                Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundStyle(full ? Theme.faint : Theme.accent)
            }
            .font(Theme.small)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 22)
        }
        .buttonStyle(RowButtonStyle(on: false))
        .disabled(full)
        .accessibilityLabel("Add \(d.full_name ?? d.label)")
        .accessibilityIdentifier("addlap.driver.\(d.label)")
    }
}
