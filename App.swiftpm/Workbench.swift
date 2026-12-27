import SwiftUI

// MARK: - Stato di una finestra: fogli, pannelli e barre

@MainActor
final class WindowState: ObservableObject {
    let vm = ViewModel()
    let assistant = Assistant()

    @Published var book: Workbook
    @Published var active: Int?                     // pannello su cui agiscono i comandi
    @Published var maximised: Int?
    @Published var showSidebar = true
    @Published var showAssistant = false
    @Published var showSessions = false
    @Published var showPalette = false
    @Published var renaming: Int?                   // foglio di cui si scrive il nome
    @Published var compact = false
    var dragging: Int?

    private static let key = "fogli"

    init() {
        book = UserDefaults.standard.data(forKey: Self.key).flatMap(Self.read) ?? .standard
        vm.onTelemetry = { [weak self] in self?.show(.tracce) }
        assistant.window = self
    }

    func save() {
        guard let d = try? JSONEncoder().encode(book) else { return }
        UserDefaults.standard.set(d, forKey: Self.key)          // da qui parte la prossima finestra nuova
        onSave?(d)
    }

    /// Ogni finestra ha i suoi fogli: due finestre aperte non se li cancellano a vicenda.
    var onSave: ((Data) -> Void)?

    static func read(_ d: Data) -> Workbook? { try? JSONDecoder().decode(Workbook.self, from: d) }

    func edit(_ change: (inout Workbook) -> Void) {
        change(&book)
        let ids = book.sheet.root.panes.map { $0.id }
        if let m = maximised, !ids.contains(m) { maximised = nil }
        if let a = active, !ids.contains(a) { active = nil }
        save()
    }

    // MARK: Fogli

    func select(_ sheet: Int) {
        maximised = nil
        active = nil
        edit { $0.select(sheet) }
    }

    /// Va al primo foglio con quel pannello, se quello aperto non ce l'ha.
    func show(_ kind: PaneKind) {
        if !book.sheet.root.panes.contains(where: { $0.kind == kind }) {
            if let s = book.sheets.first(where: { $0.root.panes.contains { $0.kind == kind } }) {
                select(s.id)
            } else {
                edit { $0.addSheet(kind.title, [Pane.new(kind)]) }
            }
        }
        if compact || maximised != nil, let p = book.sheet.root.panes.first(where: { $0.kind == kind }) {
            active = p.id
            if maximised != nil { maximised = p.id }
        }
    }

    func newSheet() {
        maximised = nil
        edit { $0.addSheet("Foglio \($0.sheets.count + 1)", [Pane.new(.tracce)]) }
        renaming = book.current
    }

    // MARK: Pannelli

    var target: Int? { active ?? book.sheet.root.panes.first?.id }

    func split(_ id: Int?, _ axis: PaneAxis, _ kind: PaneKind? = nil) {
        guard let id = id ?? target, let p = book.sheet.root.panes.first(where: { $0.id == id }) else { return }
        maximised = nil
        var new: Int?
        edit { new = $0.split(id, axis, with: kind.map { Pane.new($0) } ?? p) }
        active = new
    }

    func close(_ id: Int?) {
        guard let id = id ?? target else { return }
        edit { $0.close(id) }
    }

    func toggleMaximised(_ id: Int?) {
        guard let id = id ?? target else { return }
        active = id
        maximised = maximised == nil ? id : nil
    }

    func zoom(by factor: Double) {
        guard let cmp = vm.comparison else { return }
        vm.focus.zoom(by: factor, at: vm.cursor.value, length: cmp.length)
    }
}

// MARK: - Finestra

struct MainWindow: View {
    @StateObject private var window = WindowState()
    @SceneStorage("fogli") private var saved: Data?

    var body: some View {
        WorkbenchView(window: window, vm: window.vm)
            .onAppear {
                guard window.onSave == nil else { return }
                if let b = saved.flatMap(WindowState.read) { window.book = b }
                window.onSave = { saved = $0 }
            }
            .focusedSceneObject(window)
            .preferredColorScheme(.dark)
            .dynamicTypeSize(.xSmall)
            .controlSize(.small)
            .statusBarHidden()
            .task {
                await window.vm.start()
                await DataStore.shared.trim()
            }
            #if targetEnvironment(simulator)
            .task { await Probe.run(window) }
            #endif
    }
}

private struct WorkbenchView: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    static let side: CGFloat = 252
    static let chat: CGFloat = 340

    var body: some View {
        GeometryReader { g in
            let compact = g.size.width < 700
            let floats = g.size.width - (window.showSidebar ? Self.side : 0) - Self.chat < 400
            VStack(spacing: 0) {
                TopBar(window: window, vm: vm)
                HLine()
                ToolRow(window: window, vm: vm, focus: vm.focus)
                HLine()
                HStack(spacing: 0) {
                    if window.showSidebar && !compact {
                        Navigator(window: window, vm: vm).frame(width: Self.side)
                        VLine()
                    }
                    PaneArea(window: window, vm: vm)
                    if window.showAssistant && !floats {
                        VLine()
                        AssistantView(window: window, assistant: window.assistant).frame(width: Self.chat)
                    }
                }
                .overlay(alignment: .leading) {
                    if window.showSidebar && compact {
                        Navigator(window: window, vm: vm).frame(width: min(Self.side, g.size.width - 40)).shadow(radius: 16)
                    }
                }
                .overlay(alignment: .trailing) {
                    if window.showAssistant && floats {
                        AssistantView(window: window, assistant: window.assistant)
                            .frame(width: min(Self.chat, g.size.width)).shadow(radius: 16)
                    }
                }
                HLine()
                StatusLine(vm: vm, cursor: vm.cursor)
            }
            .onChange(of: compact, initial: true) { _, c in
                window.compact = c
                window.showSidebar = g.size.width >= 900
            }
            // Dove non ci stanno tutti e due, l'ingegnere prende il posto del navigatore
            .onChange(of: window.showAssistant) { _, on in if on && floats { window.showSidebar = false } }
        }
        .background(Theme.window)
        .overlay {
            if window.showPalette { CommandPalette(window: window, vm: vm) }
        }
    }
}

// MARK: - Barra in alto: sessione e fogli

private struct TopBar: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        HStack(spacing: 4) {
            Button { window.showSidebar.toggle() } label: { Image(systemName: "sidebar.leading") }
                .buttonStyle(BarButtonStyle(on: window.showSidebar))
                .accessibilityLabel("Navigatore")
                .accessibilityIdentifier("bar.sidebar")
            Button { window.showSessions = true } label: {
                HStack(spacing: 5) {
                    Text(vm.sessionTitle).fontWeight(.semibold).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(BarButtonStyle())
            .accessibilityIdentifier("bar.session")
            .popover(isPresented: $window.showSessions) { SessionBrowser(vm: vm, show: $window.showSessions) }
            VLine().frame(height: 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    ForEach(window.book.sheets) { SheetTab(window: window, sheet: $0) }
                    Button { window.newSheet() } label: { Image(systemName: "plus") }
                        .buttonStyle(BarButtonStyle())
                        .accessibilityLabel("Nuovo foglio")
                }
            }
            Button { window.showPalette = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                    if !window.compact { Text("Cerca o chiedi  ⌘K") }
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(BarButtonStyle())
            .accessibilityIdentifier("bar.search")
            Button { window.showAssistant.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                    if !window.compact { Text("Ingegnere") }
                }
            }
            .buttonStyle(BarButtonStyle(on: window.showAssistant))
            .accessibilityIdentifier("bar.assistant")
        }
        .padding(.horizontal, 6)
        .frame(height: Theme.bar)
        .containerCornerOffset(.leading, sizeToFit: true)       // lascia il posto ai pulsanti della finestra
        .containerCornerOffset(.trailing, sizeToFit: true)
        .background(Theme.header)
    }
}

private struct SheetTab: View {
    @ObservedObject var window: WindowState
    let sheet: Sheet
    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        let on = window.book.current == sheet.id
        Group {
            if window.renaming == sheet.id {
                TextField("Nome", text: $name)
                    .textFieldStyle(.plain)
                    .font(Theme.body)
                    .frame(width: 100)
                    .padding(.horizontal, 7)
                    .focused($typing)
                    .onAppear {
                        name = sheet.name
                        typing = true
                    }
                    .onSubmit { done() }
                    .onChange(of: typing) { _, now in if !now { done() } }
            } else {
                Button { window.select(sheet.id) } label: { Text(sheet.name).lineLimit(1) }
                    .buttonStyle(BarButtonStyle(on: on))
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .overlay(alignment: .bottom) { if on { Rectangle().fill(Color.accentColor).frame(height: 2) } }
                    .contextMenu {
                        Button("Rinomina", systemImage: "pencil") { window.renaming = sheet.id }
                        Button("Duplica", systemImage: "plus.square.on.square") { window.edit { $0.duplicate(sheet.id) } }
                        Button("Chiudi il foglio", systemImage: "xmark", role: .destructive) { window.edit { $0.closeSheet(sheet.id) } }
                            .disabled(window.book.sheets.count < 2)
                    }
                    .accessibilityIdentifier("sheet.\(sheet.name)")
            }
        }
    }

    private func done() {
        guard window.renaming == sheet.id else { return }
        window.renaming = nil
        window.edit { $0.rename(sheet.id, name) }
    }
}

// MARK: - Barra del tratto: settori, zoom, zone

private struct ToolRow: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel
    @ObservedObject var focus: FocusModel

    var body: some View {
        HStack(spacing: 2) {
            if let cmp = vm.comparison {
                Button("Giro") { focus.reset() }.buttonStyle(BarButtonStyle(on: focus.range == nil))
                if cmp.sectorMarks.count == 2 {
                    let e = [0, cmp.sectorMarks[0], cmp.sectorMarks[1], cmp.length]
                    ForEach(0..<3, id: \.self) { i in
                        Button("S\(i + 1)") { focus.set(e[i]...e[i + 1], label: "S\(i + 1)", length: cmp.length) }
                            .buttonStyle(BarButtonStyle(on: focus.range != nil && focus.label == "S\(i + 1)"))
                    }
                }
                Button { window.zoom(by: 1 / 0.6) } label: { Image(systemName: "minus.magnifyingglass") }
                    .buttonStyle(BarButtonStyle()).disabled(focus.range == nil).accessibilityLabel("Riduci")
                Button { window.zoom(by: 0.6) } label: { Image(systemName: "plus.magnifyingglass") }
                    .buttonStyle(BarButtonStyle()).accessibilityLabel("Ingrandisci")
                VLine().frame(height: 14).padding(.horizontal, 4)
                Menu {
                    Picker("Evidenzia", selection: $focus.kind) {
                        Text("Niente").tag(ZoneKind?.none)
                        ForEach(ZoneKind.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                } label: { MenuLabel(focus.kind?.title ?? "Evidenzia") }
                if let r = focus.range {
                    Text(String(format: "%@ %.0f–%.0f m", focus.label ?? "", r.lowerBound, r.upperBound))
                        .monospacedDigit().foregroundStyle(.secondary).lineLimit(1).padding(.leading, 8)
                }
            }
            Spacer(minLength: 8)
            if vm.isLoading {
                ProgressView().controlSize(.mini)
                Text(vm.status).foregroundStyle(.secondary).lineLimit(1)
                if !vm.selected.isEmpty { Button("Annulla") { vm.cancelComparison() }.buttonStyle(BarButtonStyle()) }
            } else if let w = vm.comparison?.weatherNote, !window.compact {
                Text(w).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .font(Theme.small)
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background(Theme.window)
    }
}

// MARK: - Riga di stato

private struct StatusLine: View {
    @ObservedObject var vm: ViewModel
    @ObservedObject var cursor: CursorModel

    var body: some View {
        HStack(spacing: 12) {
            if let e = vm.errorText {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(1)
                Button("Riprova") { vm.reload() }.buttonStyle(.plain).underline()
                Button("Chiudi") { vm.errorText = nil }.buttonStyle(.plain).foregroundStyle(.secondary)
            } else if let cmp = vm.comparison, let d = cursor.value {
                let i = cmp.index(at: d)
                Text(String(format: "%.0f m", cmp.grid[i]))
                if let c = cmp.corners.first(where: { ($0.lo...$0.hi).contains(i) }) { Text("Curva \(c.label)") }
                ForEach(cmp.traces.indices, id: \.self) { k in
                    let t = cmp.traces[k]
                    Text("\(t.name) \(Int(t.speed[i]))" + (k == 0 ? "" : " " + fmtSigned(t.time[i] - cmp.traces[0].time[i])))
                        .foregroundStyle(t.color)
                }
            }
            Spacer(minLength: 0)
            Text("OpenF1 · CC BY-NC-SA 4.0 · circuiti MultiViewer · app non ufficiale").foregroundStyle(.tertiary).lineLimit(1)
                .layoutPriority(-1)
        }
        .font(Theme.small.monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 20)
        .background(Theme.header)
        .accessibilityIdentifier("status")
    }
}

private extension Driver {
    var comparedID: String { "confronto-\(driver_number)" }
}

// MARK: - Navigatore: giri a confronto e piloti

private struct Navigator: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                title("Giri a confronto", vm.selected.isEmpty ? "" : "\(vm.selected.count) di \(Tune.maxTelemetryDrivers)")
                if vm.selected.isEmpty {
                    Text(vm.session == nil ? "Apri una sessione con ⌘O." : "Fai clic su un pilota qui sotto.")
                        .foregroundStyle(.secondary).padding(8)
                }
                // Identificativi diversi nei due elenchi: con gli stessi SwiftUI fa sparire delle righe
                ForEach(Array(vm.selected.enumerated()), id: \.element.comparedID) { i, d in ComparedRow(vm: vm, driver: d, index: i) }
                title("Piloti", "giro migliore")
                ForEach(Array(vm.drivers.enumerated()), id: \.element.id) { i, d in
                    DriverRow(window: window, vm: vm, driver: d, place: i + 1)
                }
            }
        }
        .font(Theme.small.monospacedDigit())
        .background(Theme.window)
        .accessibilityIdentifier("navigator")
    }

    private func title(_ t: String, _ detail: String) -> some View {
        HStack {
            Text(t).fontWeight(.semibold)
            Spacer()
            Text(detail).foregroundStyle(.secondary)
        }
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

    var body: some View {
        let n = vm.chosenLap[driver.driver_number]
        let time = n.flatMap { vm.lap($0, of: driver)?.lap_duration }
        let ref = vm.selected.first.flatMap { r in vm.chosenLap[r.driver_number].flatMap { vm.lap($0, of: r)?.lap_duration } }
        HStack(spacing: 5) {
            DriverColorPicker(vm: vm, driver: driver).scaleEffect(0.5).frame(width: 16, height: 16)
            Text(driver.label).fontWeight(.bold).foregroundStyle(vm.color(for: driver)).frame(width: 32, alignment: .leading)
            Menu {
                Picker("Giro", selection: Binding(get: { n ?? 0 }, set: { vm.chooseLap(driver, $0) })) {
                    ForEach(vm.lapsBy[driver.driver_number] ?? []) { l in
                        Text("\(l.lap_number)  ·  \(fmtLap(l.lap_duration ?? 0))\(vm.isDeleted(l, driver) ? "  cancellato" : "")").tag(l.lap_number)
                    }
                }
            } label: { MenuLabel("G\(n ?? 0)") }
            if let n, let c = vm.compound(lap: n, of: driver) {
                Text(String(normCompound(c).prefix(1))).fontWeight(.bold).foregroundStyle(compoundColor(c))
            }
            Spacer(minLength: 2)
            Text(time.map(fmtLap) ?? "–")
            Text(index == 0 ? "rif." : time.flatMap { t in ref.map { fmtSigned(t - $0) } } ?? "–")
                .foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
            Button { vm.toggle(driver) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Togli \(driver.label)")
        }
        .padding(.horizontal, 6)
        .frame(height: Theme.row + 2)
        .contextMenu {
            if index > 0 { Button("Usa come riferimento", systemImage: "scope") { vm.makeReference(driver) } }
            Button("Solo \(driver.label)", systemImage: "person") { vm.solo(driver) }
            Button("Togli dal confronto", systemImage: "minus.circle") { vm.toggle(driver) }
        }
    }
}

private struct DriverRow: View {
    let window: WindowState
    @ObservedObject var vm: ViewModel
    let driver: Driver
    let place: Int

    var body: some View {
        let on = vm.selected.contains(driver)
        let best = vm.fastest(driver)
        let first = vm.drivers.first.flatMap { vm.bestTime($0) }
        Button { vm.toggle(driver) } label: {
            HStack(spacing: 6) {
                Text("\(place)").foregroundStyle(.secondary).frame(width: 16, alignment: .trailing)
                Rectangle().fill(on ? vm.color(for: driver) : Color(hex: driver.team_colour)).frame(width: 3, height: 12)
                Text(driver.label).fontWeight(.semibold).frame(width: 34, alignment: .leading)
                if let best, let c = vm.compound(lap: best.lap_number, of: driver) {
                    Text(String(normCompound(c).prefix(1))).fontWeight(.bold).foregroundStyle(compoundColor(c))
                }
                Spacer(minLength: 2)
                Text(best?.lap_duration.map(fmtLap) ?? "–")
                Text(place == 1 ? "" : best?.lap_duration.flatMap { t in first.map { fmtSigned(t - $0) } } ?? "–")
                    .foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
            }
            .padding(.horizontal, 6)
            .frame(height: Theme.row)
        }
        .buttonStyle(RowButtonStyle(on: on, tint: vm.color(for: driver)))
        .disabled(best == nil)
        .contextMenu {
            Button("Solo \(driver.label)", systemImage: "person") { vm.solo(driver) }
            if on { Button("Usa come riferimento", systemImage: "scope") { vm.makeReference(driver) } }
            Button("Chiedi del suo giro migliore", systemImage: "sparkles") {
                window.assistant.ask("Che cosa si vede nel giro migliore di \(driver.full_name ?? driver.label), rispetto al più veloce della sessione?")
            }
        }
        .accessibilityIdentifier("driver.\(driver.label)")
        .accessibilityLabel("\(place), \(driver.full_name ?? driver.label), \(best?.lap_duration.map(fmtLap) ?? "nessun giro valido")")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Menu e scorciatoie
// Una scorciatoia già del sistema (⌃⌘S, per esempio) fa chiudere l'app all'avvio: la prova di avvio la trova.
// `FocusedObject` è lo stato della finestra attiva: un comando non arriva mai alle altre finestre.

struct AppCommands: Commands {
    @FocusedObject private var window: WindowState?

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Apri sessione…") { window?.showSessions = true }.keyboardShortcut("o")
            Button("Ricarica la sessione") { window?.vm.reload() }.keyboardShortcut("r")
            Button("Cerca o chiedi…") { window?.showPalette = true }.keyboardShortcut("k")
        }
        CommandGroup(replacing: .sidebar) {
            Button("Navigatore") { window?.showSidebar.toggle() }.keyboardShortcut("s", modifiers: [.command, .option])
            Button("Ingegnere") { window?.showAssistant.toggle() }.keyboardShortcut("a", modifiers: [.command, .option])
        }
        CommandMenu("Foglio") {
            Button("Nuovo foglio") { window?.newSheet() }.keyboardShortcut("t")
            Button("Rinomina il foglio") { window?.renaming = window?.book.current }
            Button("Ripristina i fogli di partenza") {
                window?.maximised = nil
                window?.edit { $0 = .standard }
            }
            Divider()
            ForEach(1..<10) { n in
                Button("Vai al foglio \(n)") {
                    guard let w = window, w.book.sheets.count >= n else { return }
                    w.select(w.book.sheets[n - 1].id)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(n)")))
            }
        }
        CommandMenu("Pannello") {
            Button("Dividi a destra") { window?.split(nil, .row) }.keyboardShortcut("d")
            Button("Dividi in basso") { window?.split(nil, .column) }.keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Ingrandisci o riduci il pannello") { window?.toggleMaximised(nil) }.keyboardShortcut(.return, modifiers: [.command, .shift])
            Button("Chiudi il pannello") { window?.close(nil) }.keyboardShortcut("w", modifiers: [.command, .control])
        }
        CommandMenu("Grafico") {
            Button("Ingrandisci") { window?.zoom(by: 0.6) }.keyboardShortcut("+")
            Button("Riduci") { window?.zoom(by: 1 / 0.6) }.keyboardShortcut("-")
            Button("Giro intero") { window?.vm.focus.reset() }.keyboardShortcut("0")
            Divider()
            Button("Usa i giri più veloci") { window?.vm.useFastestLaps() }
        }
    }
}
