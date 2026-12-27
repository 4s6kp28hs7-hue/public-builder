import SwiftUI

// MARK: - Telemetria: grafico al centro, pannello in basso, ispettore a destra

struct TelemetryWorkspace: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        GeometryReader { g in
            let plan = WindowPlan.make(width: g.size.width, height: g.size.height, panelWanted: window.panelHeight)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if let cmp = vm.comparison { PlotBar(window: window, focus: vm.focus, cmp: cmp) }
                    messages
                    plot
                    if window.showPanel, vm.comparison != nil {
                        PanelHandle(window: window, height: plan.panel)
                        BottomPanel(window: window, vm: vm).frame(height: plan.panel)
                    }
                }
                if window.showInspector, vm.comparison != nil, !plan.inspectorFloats {
                    Divider()
                    InspectorPanel(vm: vm).frame(width: plan.inspector)
                }
            }
            .overlay(alignment: .trailing) {
                if window.floatingInspector, vm.comparison != nil, plan.inspectorFloats {
                    InspectorPanel(vm: vm)
                        .frame(width: plan.inspector)
                        .overlay(alignment: .leading) { Divider() }
                        .shadow(radius: 20)
                }
            }
            .onChange(of: plan.inspectorFloats, initial: true) { _, floats in window.inspectorFloats = floats }
        }
    }

    @ViewBuilder
    private var messages: some View {
        if let e = vm.errorText {
            HStack {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Spacer()
                if vm.comparison == nil { Button("Riprova") { vm.reload() } }
                Button("Chiudi", systemImage: "xmark") { vm.errorText = nil }.labelStyle(.iconOnly).buttonStyle(.plain)
            }
            .font(.footnote)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.12))
        }
    }

    private var plot: some View {
        ZStack(alignment: .top) {
            if let cmp = vm.comparison {
                TracePlot(vm: vm, cmp: cmp, lanes: window.lanes(for: cmp), focus: vm.focus)
            } else if !vm.isLoading, vm.selected.isEmpty {
                ContentUnavailableView {
                    Label(vm.session == nil ? "Scegli una sessione" : "Scegli un pilota", systemImage: "waveform.path.ecg")
                } description: {
                    Text(vm.session == nil ? "Con ⌘O, o dal titolo in alto." : "Dalla barra laterale, fino a \(Tune.maxTelemetryDrivers) piloti.")
                }
            }
            if vm.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(vm.status).font(.footnote)
                    if !vm.selected.isEmpty {
                        Button("Annulla") { vm.cancelComparison() }.font(.footnote.weight(.semibold)).buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassCapsule()
                .padding(.top, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Barra del grafico: tratto visibile, zone, canali

private struct PlotBar: View {
    @ObservedObject var window: WindowState
    @ObservedObject var focus: FocusModel
    let cmp: Comparison

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("Giro intero", on: focus.range == nil) { focus.reset() }
                if cmp.sectorMarks.count == 2 {
                    let e = [0, cmp.sectorMarks[0], cmp.sectorMarks[1], cmp.length]
                    ForEach(0..<3, id: \.self) { i in
                        chip("S\(i + 1)", on: focus.range != nil && focus.label == "S\(i + 1)") {
                            focus.set(e[i]...e[i + 1], label: "S\(i + 1)", length: cmp.length)
                        }
                    }
                }
                if let r = focus.range {
                    Text(String(format: "%@ %.0f–%.0f m", focus.label ?? "", r.lowerBound, r.upperBound))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Divider().frame(height: 18)
                zoneMenu
                channelMenu
                if cmp.energy.contains(where: { $0.contains { $0.kind == .clipping } }) {
                    HStack(spacing: 5) {
                        Capsule().fill(cmp.traces[0].color).frame(width: 14, height: 3)
                        Text("clipping probabile").font(.caption).foregroundStyle(.secondary)
                        InfoButton(text: Self.clippingNote)
                    }
                    .padding(.leading, 6)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Theme.window)
        .overlay(alignment: .bottom) { Divider() }
    }

    static let clippingNote = "Stima: gas a fondo, niente freno, ma la velocità cala di almeno 5 km/h. Succede quando la parte elettrica smette di spingere, ma anche in salita, col vento o in una curva in pieno (barra più chiara). La carica della batteria non è un dato pubblico."

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(on ? Color.white.opacity(0.2) : Color.white.opacity(0.06), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }

    private var zoneMenu: some View {
        Menu {
            Picker("Evidenzia", selection: $focus.kind) {
                Text("Niente").tag(ZoneKind?.none)
                ForEach(ZoneKind.allCases) { Text($0.title).tag(Optional($0)) }
            }
        } label: {
            Label(focus.kind?.title ?? "Evidenzia", systemImage: "highlighter").font(.caption.weight(.semibold))
        }
        .tint(focus.kind?.color ?? .secondary)
    }

    private var channelMenu: some View {
        Menu {
            if cmp.count > 1 { Toggle("Distacco", isOn: $window.showDelta) }
            ForEach(Channel.allCases, id: \.self) { c in
                Toggle(c.title, isOn: Binding(get: { window.channels.contains(c) }, set: { _ in window.toggle(c) }))
            }
        } label: {
            Label("Canali", systemImage: "slider.horizontal.3").font(.caption.weight(.semibold))
        }
        .menuActionDismissBehavior(.disabled)
        .tint(.secondary)
        .padding(.leading, 8)
    }
}

// MARK: - Pannello in basso

private struct PanelHandle: View {
    @ObservedObject var window: WindowState
    let height: Double
    @State private var start: Double?

    var body: some View {
        ZStack {
            Theme.window
            Capsule().fill(.white.opacity(0.25)).frame(width: 40, height: 4)
        }
        .frame(height: 12)
        .contentShape(Rectangle())
        .hoverEffect(.highlight)
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let s = start ?? height
                    start = s
                    window.panelHeight = s - g.translation.height
                }
                .onEnded { _ in
                    start = nil
                    window.panelHeight = height
                })
        .accessibilityHidden(true)
    }
}

private struct BottomPanel: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Pannello", selection: $window.panelTab) {
                ForEach(PanelTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 520)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            if let cmp = vm.comparison {
                GeometryReader { g in content(cmp, wide: g.size.width > 760) }
            }
        }
        .background(Theme.window)
    }

    @ViewBuilder
    private func content(_ cmp: Comparison, wide: Bool) -> some View {
        if window.panelTab == .giri {
            LapTable(vm: vm)
        } else {
            ScrollView {
                Group {
                    switch window.panelTab {
                    case .giri: EmptyView()
                    case .confronto:
                        PairRow(wide: wide) { StatsCard(cmp: cmp) } right: { ZoneStatsCard(cmp: cmp, focus: vm.focus) }
                    case .curve:
                        CornersCard(cmp: cmp, cursor: vm.cursor, focus: vm.focus)
                    case .energia:
                        EnergyCard(cmp: cmp, year: vm.year, cursor: vm.cursor, focus: vm.focus)
                    case .sintesi:
                        VStack(spacing: 16) {
                            InsightsCard(cmp: cmp, cursor: vm.cursor, focus: vm.focus)
                            PairRow(wide: wide) { ClassCard(cmp: cmp, focus: vm.focus) } right: { ThrottleCard(cmp: cmp) }
                        }
                    }
                }
                .padding(10)
            }
        }
    }
}

/// I giri dei piloti a confronto: un clic sceglie il giro da disegnare.
private struct LapTable: View {
    @ObservedObject var vm: ViewModel

    var body: some View {
        let numbers = Set(vm.selected.flatMap { d in (vm.lapsBy[d.driver_number] ?? []).map { $0.lap_number } }).sorted()
        ScrollView {
            LazyVStack(spacing: 1, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(numbers, id: \.self) { n in
                        HStack(spacing: 6) {
                            Text("\(n)").foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                            ForEach(vm.selected) { cell($0, n) }
                        }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text("Giro").foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                        ForEach(vm.selected) { d in
                            Text(d.label).bold().foregroundStyle(vm.color(for: d)).frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 5)
                    .background(Theme.window)
                }
            }
            .font(.footnote.monospacedDigit())
            .padding(.horizontal, 10)
        }
    }

    @ViewBuilder
    private func cell(_ d: Driver, _ n: Int) -> some View {
        if let lap = vm.lap(n, of: d), let t = lap.lap_duration {
            let chosen = vm.chosenLap[d.driver_number] == n
            let deleted = vm.isDeleted(lap, d)
            let best = vm.fastest(d)?.lap_number == n
            Button { vm.chooseLap(d, n) } label: {
                HStack(spacing: 6) {
                    if let c = vm.compound(lap: n, of: d) {
                        Text(String(normCompound(c).prefix(1))).font(.caption2.bold()).foregroundStyle(compoundColor(c)).frame(width: 12)
                    }
                    Text(fmtLap(t))
                        .fontWeight(best ? .bold : .regular)
                        .foregroundStyle(best ? Color.green : deleted ? Color.secondary : Color.primary)
                        .strikethrough(deleted)
                    if lap.is_pit_out_lap == true { Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(.secondary).help("Uscita dai box") }
                    if deleted { Image(systemName: "xmark.circle").font(.caption2).foregroundStyle(.secondary).help("Cancellato dalla direzione gara") }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(chosen ? vm.color(for: d).opacity(0.3) : Theme.panel, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel("\(d.label), giro \(n), \(fmtLap(t))\(deleted ? ", cancellato" : "")")
            .accessibilityAddTraits(chosen ? .isSelected : [])
        } else {
            Text("–").foregroundStyle(.tertiary).frame(maxWidth: .infinity, minHeight: 28)
        }
    }
}

/// Indizi di energia del giro, uno per riga.
private struct EnergyCard: View {
    let cmp: Comparison
    let year: Int
    let cursor: CursorModel
    let focus: FocusModel

    private struct Row: Identifiable {
        let id: Int
        let driver: Int
        let event: EnergyEvent
    }

    private var rows: [Row] {
        cmp.energy.enumerated()
            .flatMap { i, list in list.map { (i, $0) } }
            .sorted { $0.1.start < $1.1.start }
            .enumerated().map { Row(id: $0.offset, driver: $0.element.0, event: $0.element.1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "Indizi di energia", unit: "stimati", info: PlotBar.clippingNote
                       + " Il lift and coast è gas chiuso da alta velocità prima di frenare.", onExpand: nil)
            if year < 2026 {
                Text("Disponibile dalla stagione 2026.").foregroundStyle(.secondary)
            } else if rows.isEmpty {
                Text("Nessun indizio nei giri a confronto.").foregroundStyle(.secondary)
            }
            ForEach(rows) { r in
                Button { show(r.event) } label: { line(r) }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
            }
        }
        .font(.footnote)
        .card()
    }

    private func line(_ r: Row) -> some View {
        let e = r.event
        let clipping = e.kind == .clipping
        return HStack(spacing: 10) {
            Text(cmp.traces[r.driver].name).bold().foregroundStyle(cmp.traces[r.driver].color).frame(width: 44, alignment: .leading)
            Text(clipping ? "Clipping probabile" : "Lift and coast probabile")
            Text(String(format: "%.0f–%.0f m", e.start, e.end)).foregroundStyle(.secondary)
            if clipping && e.inCorner { Text("tocca una curva: indizio debole").foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            Text(String(format: "%.0f km/h · %.1f s", -e.speedLost, e.duration))
        }
        .monospacedDigit()
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private func show(_ e: EnergyEvent) {
        cursor.value = e.start
        focus.set(e.start - 200...e.end + 200, label: "Energia", length: cmp.length)
    }
}

// MARK: - Ispettore: piloti a confronto, mappa, valori sotto il cursore

private struct InspectorPanel: View {
    @ObservedObject var vm: ViewModel

    var body: some View {
        ScrollView {
            if let cmp = vm.comparison {
                VStack(spacing: 12) {
                    drivers(cmp)
                    CursorCard(cmp: cmp, cursor: vm.cursor)
                    Expandable(title: "Pista") { e, x in
                        TrackMap(cmp: cmp, cursor: vm.cursor, focus: vm.focus, expanded: e, onExpand: x)
                    }
                }
                .padding(12)
            }
        }
        .background(Theme.window)
        .accessibilityIdentifier("inspector")
    }

    private func drivers(_ cmp: Comparison) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(cmp.traces.indices, id: \.self) { i in
                let t = cmp.traces[i]
                HStack(spacing: 8) {
                    if let d = vm.selected.first(where: { $0.driver_number == t.driverNumber }) {
                        DriverColorPicker(vm: vm, driver: d).id("\(d.driver_number)-\(i)").scaleEffect(0.8).frame(width: 26, height: 26)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.name).font(.subheadline.weight(.bold)).foregroundStyle(t.color)
                        Text("giro \(t.lapNumber)").font(.caption2).foregroundStyle(.secondary)
                    }
                    TyreBadge(compound: cmp.stats[i].compound, age: cmp.stats[i].tyreAge)
                    Spacer(minLength: 2)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(fmtLap(t.lapTime)).font(.subheadline)
                        if i == 0 {
                            Text(cmp.count > 1 ? "riferimento" : "").font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text(fmtSigned(t.lapTime - cmp.traces[0].lapTime)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .monospacedDigit()
                }
            }
            if let w = cmp.weatherNote { Text(w).font(.caption).foregroundStyle(.secondary) }
        }
        .card()
    }
}

private struct CursorCard: View {
    let cmp: Comparison
    @ObservedObject var cursor: CursorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let d = cursor.value {
                values(cmp.index(at: d), d)
            } else {
                Text("Passa sul grafico o sulla pista per leggere i valori.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    @ViewBuilder
    private func values(_ i: Int, _ d: Double) -> some View {
        let near = cmp.corners.first { ($0.lo...$0.hi).contains(i) }
        HStack {
            Text(String(format: "%.0f m", cmp.grid[i])).font(.headline).monospacedDigit()
            Spacer()
            if let near { Text("Curva \(near.label)").font(.subheadline.weight(.semibold)).foregroundStyle(near.kind.color) }
        }
        Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
            GridRow {
                Text("")
                Text("km/h")
                Text("gas")
                Text("freno")
                Text("m.")
                Text(cmp.count > 1 ? "distacco" : "tempo")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            ForEach(cmp.traces.indices, id: \.self) { row(cmp.traces[$0], $0, i) }
        }
        .font(.footnote.monospacedDigit())
        ForEach(clipping(at: d), id: \.self) { k in
            Label("\(cmp.traces[k].name): clipping probabile", systemImage: "bolt.slash")
                .font(.caption).foregroundStyle(cmp.traces[k].color)
        }
    }

    private func row(_ t: Trace, _ k: Int, _ i: Int) -> some View {
        GridRow {
            HStack(spacing: 4) {
                Text(t.name).bold().foregroundStyle(t.color)
                if t.drs[i] >= 10 { Text("DRS").font(.caption2.bold()).foregroundStyle(.green) }
            }
            .gridColumnAlignment(.leading)
            Text("\(Int(t.speed[i]))")
            Text("\(Int(t.throttle[i]))%")
            Text(t.brake[i] > 0 ? "sì" : "–").foregroundStyle(t.brake[i] > 0 ? Color.red : Color.secondary)
            Text("\(Int(t.gear[i]))")
            Text(k == 0 ? fmtLap(t.time[i]) : fmtSigned(t.time[i] - cmp.traces[0].time[i]))
        }
    }

    private func clipping(at d: Double) -> [Int] {
        cmp.energy.indices.filter { k in
            k < cmp.count && cmp.energy[k].contains { $0.kind == .clipping && !$0.inCorner && $0.start <= d && d <= $0.end }
        }
    }
}
