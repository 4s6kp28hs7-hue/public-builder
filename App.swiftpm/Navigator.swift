import SwiftUI

// MARK: - Navigatore: giri a confronto e piloti
// Le colonne seguono la larghezza: stretto restano sigla e tempo, largo compaiono nome e squadra.
// Con un replay e il blocco spoiler attivo tempi, gomme e ordine spariscono: i piloti vanno per numero.

struct Navigator: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel
    let width: CGFloat

    var body: some View {
        SpoilerWatch(replay: window.replay) { covered in list(covered) }
            .font(Theme.small.monospacedDigit())
            .background(Theme.window)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("navigator")
    }

    private func list(_ covered: Bool) -> some View {
        let drivers: [Driver] = covered ? vm.drivers.sorted { $0.driver_number < $1.driver_number } : vm.drivers
        return ScrollView {
            LazyVStack(spacing: 0) {
                NavTitle(title: "Comparing", detail: vm.selected.isEmpty ? "" : "\(vm.selected.count) of \(Tune.maxTelemetryDrivers)")
                if vm.selected.isEmpty { PaneNote(text: vm.session == nil ? "Open a session with ⌘O." : "Click a driver below.") }
                // Identificativi diversi nei due elenchi: con gli stessi SwiftUI fa sparire delle righe
                ForEach(Array(vm.selected.enumerated()), id: \.element.comparedID) { i, d in
                    ComparedRow(vm: vm, driver: d, index: i, width: width, covered: covered)
                }
                if vm.session != nil { AddLapRow(window: window, full: vm.selected.count >= Tune.maxTelemetryDrivers) }
                NavTitle(title: "Drivers", detail: covered ? "times hidden" : "best lap")
                ForEach(Array(drivers.enumerated()), id: \.element.id) { i, d in
                    DriverRow(window: window, vm: vm, driver: d, place: i + 1, width: width, covered: covered)
                }
            }
        }
    }
}

/// Apre la scelta di un giro: stesso pilota, altra sessione, altro anno.
private struct AddLapRow: View {
    let window: WindowState
    let full: Bool

    var body: some View {
        Button { window.desk.panel = .addLap } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                Text("Add a lap, any year")
                Spacer(minLength: 0)
            }
            .foregroundStyle(full ? Theme.faint : Theme.accent)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: Theme.row + 2)
        }
        .buttonStyle(RowButtonStyle(on: false))
        .disabled(full)
        .help("Another lap of the same driver, another session or another year at this circuit")
        .accessibilityIdentifier("addlap")
    }
}

private extension Driver {
    var comparedID: String { "confronto-\(driver_number)" }
}

private struct NavTitle: View {
    let title: String
    let detail: String

    var body: some View {
        HStack {
            Text(title).fontWeight(.semibold).foregroundStyle(Theme.text)
            Spacer(minLength: 4)
            Text(detail).foregroundStyle(Theme.dim)
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: Theme.row)
        .background(Theme.header)
        .overlay(alignment: .bottom) { HLine() }
    }
}

private struct ComparedRow: View {
    @ObservedObject var vm: ViewModel
    let driver: Driver
    let index: Int
    let width: CGFloat
    let covered: Bool

    private var lap: Int? { vm.chosenLap[driver.driver_number] }

    private func time(_ d: Driver) -> Double? { vm.chosenLap[d.driver_number].flatMap { vm.lap($0, of: d)?.lap_duration } }

    private var gap: String {
        guard index > 0 else { return "ref." }
        guard let t = time(driver), let r = vm.selected.first.flatMap(time) else { return "–" }
        return fmtSigned(t - r)
    }

    var body: some View {
        HStack(spacing: 3) {
            DriverSwatch(vm: vm, driver: driver, color: vm.color(for: driver))
            Text(driver.label).fontWeight(.bold).foregroundStyle(vm.color(for: driver)).minimumScaleFactor(0.75).frame(width: driver.isGuest ? 48 : 30, alignment: .leading)
            if !covered {
                DeskMenuButton("lap.\(driver.label)", items: laps) { MenuLabel("L\(lap ?? 0)") }
                if width >= (driver.isGuest ? 228 : 210), let n = lap { TyreLetter(compound: vm.compound(lap: n, of: driver)) }
            }
            Spacer(minLength: 2)
            if !covered {
                Text(time(driver).map(fmtLap) ?? "–").foregroundStyle(Theme.text).fixedSize()
                if width >= (driver.isGuest ? 262 : 244) { Text(gap).foregroundStyle(Theme.dim).frame(width: 44, alignment: .trailing) }
            }
            Button { vm.toggle(driver) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 18, height: 20).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.dim)
                .accessibilityLabel("Remove \(driver.label)")
                .accessibilityIdentifier("remove.\(driver.label)")
        }
        .lineLimit(1)
        .padding(.leading, 4)
        .padding(.trailing, 2)
        .frame(height: Theme.row + 2)
        .deskContext { driverMenu(vm, driver) }
    }

    /// Fino a 78 giri: l'elenco scorre e si apre su quello scelto.
    private func laps() -> [DeskItem] {
        let best: Int? = vm.fastest(driver)?.lap_number
        let list: [Lap] = vm.lapsBy[driver.driver_number] ?? []
        var out: [DeskItem] = [DeskItem("Fastest", detail: best.map { "L\($0)" } ?? "", enabled: best != nil) {
            if let best { vm.chooseLap(driver, best) }
        }, .separator]
        for l in list {
            let tyre: String = vm.compound(lap: l.lap_number, of: driver).map { "  " + String(normCompound($0).prefix(1)) } ?? ""
            let note: String = vm.isDeleted(l, driver) ? "  deleted" : l.is_pit_out_lap == true ? "  out lap" : ""
            out.append(DeskItem("Lap \(l.lap_number)\(tyre)\(note)", detail: fmtLap(l.lap_duration ?? 0), checked: l.lap_number == lap) {
                vm.chooseLap(driver, l.lap_number)
            })
        }
        return out
    }
}

private struct DriverRow: View {
    let window: WindowState
    @ObservedObject var vm: ViewModel
    let driver: Driver
    let place: Int
    let width: CGFloat
    let covered: Bool

    var body: some View {
        let on: Bool = vm.selected.contains(driver)
        let best: Lap? = vm.fastest(driver)
        Button { vm.toggle(driver) } label: { face(best) }
            .buttonStyle(RowButtonStyle(on: on, tint: vm.color(for: driver)))
            .disabled(best == nil)
            .deskContext(menu)
            .accessibilityIdentifier("driver.\(driver.label)")
            .accessibilityLabel(spoken(best))
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func spoken(_ best: Lap?) -> String {
        let name: String = driver.full_name ?? driver.label
        return covered ? name : "\(place), \(name), \(best?.lap_duration.map(fmtLap) ?? "no valid lap")"
    }

    private var gap: String {
        guard place > 1 else { return "" }
        guard let t = vm.bestTime(driver), let first = vm.drivers.first.flatMap({ vm.bestTime($0) }) else { return "–" }
        return fmtSigned(t - first)
    }

    private func face(_ best: Lap?) -> some View {
        HStack(spacing: 5) {
            Text(covered ? "\(driver.driver_number)" : "\(place)").foregroundStyle(Theme.dim).frame(width: 16, alignment: .trailing)
            Rectangle().fill(vm.color(for: driver)).frame(width: 3, height: 12)
            Text(driver.label).fontWeight(.semibold).foregroundStyle(Theme.text).frame(width: 32, alignment: .leading)
            if width >= 320 { Text(driver.full_name ?? "").foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }
            if !covered, width >= 200, let best { TyreLetter(compound: vm.compound(lap: best.lap_number, of: driver)) }
            Spacer(minLength: 2)
            if !covered {
                Text(best?.lap_duration.map(fmtLap) ?? "–").foregroundStyle(Theme.text).fixedSize()
                if width >= 214 { Text(gap).foregroundStyle(Theme.dim).frame(width: 46, alignment: .trailing) }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: Theme.row)
    }

    private func menu() -> [DeskItem] {
        var out: [DeskItem] = driverMenu(vm, driver)
        if window.assistant.isConnected && !covered {
            out.append(.separator)
            out.append(DeskItem("Ask about the best lap", icon: nil) {
                window.assistant.ask("What does \(driver.full_name ?? driver.label)'s best lap show, compared with the fastest of the session?")
            })
        }
        return out
    }
}
