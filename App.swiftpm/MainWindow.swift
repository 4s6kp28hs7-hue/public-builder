import SwiftUI

// MARK: - Stato di una finestra (pannelli aperti, non dati)

enum PanelTab: String, CaseIterable, Identifiable {
    case giri, confronto, curve, energia, sintesi
    var id: String { rawValue }
    var title: String {
        switch self {
        case .giri: return "Giri"
        case .confronto: return "Confronto"
        case .curve: return "Curve"
        case .energia: return "Energia"
        case .sintesi: return "Sintesi"
        }
    }
}

@MainActor
final class WindowState: ObservableObject {
    let vm = ViewModel()
    @Published var showInspector = true             // quando c'è posto accanto al grafico
    @Published var floatingInspector = false        // quando si apre sopra il grafico: chiuso finché non lo si chiede
    @Published var inspectorFloats = false
    @Published var showPanel = true
    @Published var panelTab: PanelTab = .giri
    @Published var panelHeight = 230.0
    @Published var showSessions = false
    @Published var column: NavigationSplitViewColumn = .detail     // quale colonna si vede nella finestra stretta
    @Published var showPalette = false
    @Published var showDelta = true
    @Published var channels: Set<Channel> = [.speed, .throttle, .brake, .gear]

    func toggleInspector() {
        if inspectorFloats { floatingInspector.toggle() } else { showInspector.toggle() }
    }

    func toggle(_ c: Channel) {
        if channels.contains(c) { channels.remove(c) } else { channels.insert(c) }
    }

    func lanes(for cmp: Comparison) -> [PlotLane] {
        var out: [PlotLane] = Channel.allCases.filter { channels.contains($0) }.map { .channel($0) }
        if showDelta && cmp.count > 1 { out.insert(.delta, at: out.first == .channel(.speed) ? 1 : 0) }
        return out.isEmpty ? [.channel(.speed)] : out
    }

    func zoom(by factor: Double) {
        guard let cmp = vm.comparison else { return }
        vm.focus.zoom(by: factor, at: vm.cursor.value, length: cmp.length)
    }
}

// MARK: - Finestra

struct MainWindow: View {
    @StateObject private var window = WindowState()

    var body: some View {
        MainContent(window: window, vm: window.vm)
            .focusedSceneObject(window)
            .preferredColorScheme(.dark)
            .task {
                await window.vm.start()
                await DataStore.shared.trim()
            }
            #if targetEnvironment(simulator)
            .task { await Probe.run(window) }
            #endif
    }
}

private struct MainContent: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    private var section: Binding<AppSection?> {
        Binding(get: { vm.section }, set: {
            guard let s = $0 else { return }
            vm.section = s
            window.column = .detail
        })
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $window.column) {
            Sidebar(window: window, vm: vm, section: section)
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            NavigationStack {
                SectionArea(window: window, vm: vm)
                    .background(Theme.window)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { toolbar }
            }
        }
        .overlay {
            if window.showPalette { CommandPalette(window: window, vm: vm) }
        }
        .task(id: vm.sectionTaskKey) { await vm.loadCurrentSection() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Button { window.showSessions = true } label: {
                HStack(spacing: 6) {
                    Text(vm.sessionTitle).font(.headline).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("toolbar.session")
            .popover(isPresented: $window.showSessions) { SessionBrowser(vm: vm, show: $window.showSessions) }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Cerca", systemImage: "magnifyingglass") { window.showPalette = true }
                .accessibilityIdentifier("toolbar.search")
            if vm.section == .telemetria {
                Button("Ispettore", systemImage: "sidebar.trailing") { window.toggleInspector() }
                    .accessibilityIdentifier("toolbar.inspector")
            }
        }
    }
}

private struct SectionArea: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        if vm.section == .telemetria {
            TelemetryWorkspace(window: window, vm: vm)
        } else {
            GeometryReader { g in
                ScrollView {
                    page(wide: g.size.width > 760).padding(16)
                }
            }
        }
    }

    @ViewBuilder
    private func page(wide: Bool) -> some View {
        switch vm.section {
        case .telemetria: EmptyView()
        case .qualifica: QualiSection(vm: vm, wide: wide)
        case .passo: PaceSection(vm: vm, wide: wide)
        case .aero: AeroSection(vm: vm, wide: wide)
        case .contesto: ContextSection(vm: vm, wide: wide)
        }
    }
}

// MARK: - Barra laterale: sezioni e piloti

private struct Sidebar: View {
    let window: WindowState
    @ObservedObject var vm: ViewModel
    @Binding var section: AppSection?

    var body: some View {
        List(selection: $section) {
            Section("Analisi") {
                ForEach(AppSection.allCases) { s in
                    Label(s.title, systemImage: s.icon).tag(s)
                        .accessibilityIdentifier("sidebar.\(s.rawValue)")
                }
            }
            if !vm.drivers.isEmpty {
                Section("Piloti · giro migliore") {
                    ForEach(vm.drivers) { DriverRow(window: window, vm: vm, driver: $0) }
                }
            }
            Section {
                Text("Dati OpenF1 (CC BY-NC-SA 4.0), circuiti MultiViewer. App non ufficiale, non legata alla Formula 1.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Telemetria")
    }
}

private struct DriverRow: View {
    let window: WindowState
    @ObservedObject var vm: ViewModel
    let driver: Driver

    var body: some View {
        let index = vm.selected.firstIndex(of: driver)
        let best = vm.bestTime(driver)
        Button {
            // Da un'altra sezione, un pilota già scelto si va a vedere: non si toglie
            let arriving = vm.section != .telemetria
            vm.section = .telemetria
            window.column = .detail
            if !(arriving && index != nil) { vm.toggle(driver) }
        } label: {
            HStack(spacing: 8) {
                Capsule().fill(index == nil ? Color(hex: driver.team_colour) : vm.color(for: driver)).frame(width: 4, height: 18)
                Text(driver.label).font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Text(best.map(fmtLap) ?? "–").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: index == nil ? "circle" : "\(index! + 1).circle.fill")
                    .foregroundStyle(index == nil ? Color.secondary.opacity(0.4) : vm.color(for: driver))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(best == nil)
        .contextMenu {
            Button("Solo \(driver.label)", systemImage: "person") {
                vm.section = .telemetria
                vm.solo(driver)
            }
            if let index {
                if index > 0 {
                    Button("Usa come riferimento", systemImage: "scope") { vm.makeReference(driver) }
                }
                Button("Togli dal confronto", systemImage: "minus.circle") { vm.toggle(driver) }
            }
        }
        .accessibilityIdentifier("driver.\(driver.label)")
        .accessibilityLabel("\(driver.full_name ?? driver.label), \(best.map(fmtLap) ?? "nessun giro valido")")
        .accessibilityAddTraits(index == nil ? [] : .isSelected)
    }
}

// MARK: - Scelta della sessione

struct SessionBrowser: View {
    @ObservedObject var vm: ViewModel
    @Binding var show: Bool
    @ObservedObject private var catalog = Catalog.shared
    @State private var year = 0
    @State private var picked: Meeting?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Anno", selection: $year) {
                ForEach(catalog.years, id: \.self) { Text(String($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(12)
            Divider()
            HStack(spacing: 0) {
                meetingList
                Divider()
                sessionList
            }
        }
        .frame(minWidth: 320, idealWidth: 560, minHeight: 360, idealHeight: 480)
        .onAppear {
            year = vm.year > 0 ? vm.year : (catalog.years.last ?? Catalog.firstYear)
            picked = vm.meeting
        }
        .task(id: year) {
            guard year > 0 else { return }
            await catalog.load(year)
            if picked?.year != year { picked = catalog.meetings[year]?.first }
        }
    }

    private var meetingList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                if let list = catalog.meetings[year] {
                    if list.isEmpty { Text("Nessuna sessione.").foregroundStyle(.secondary).padding() }
                    ForEach(list) { m in
                        row(m.meeting_name, m.circuit_short_name ?? "", "", on: picked?.meeting_key == m.meeting_key) { picked = m }
                    }
                } else if let e = catalog.errorText {
                    Text(e).font(.footnote).foregroundStyle(.orange).padding()
                } else {
                    ProgressView().padding()
                }
            }
            .padding(8)
        }
        .frame(maxWidth: .infinity)
    }

    private var sessionList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                if let m = picked, m.year == year {
                    ForEach(catalog.sessions[m.meeting_key] ?? []) { s in
                        row(s.title, "", s.icon, on: vm.session?.session_key == s.session_key) {
                            vm.open(s, m)
                            show = false
                        }
                    }
                }
            }
            .padding(8)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ title: String, _ detail: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !icon.isEmpty { Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(on ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }
}

// MARK: - Menu e scorciatoie
// `FocusedObject` è lo stato della finestra attiva: un comando non arriva mai alle altre finestre.

struct AppCommands: Commands {
    @FocusedObject private var window: WindowState?

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Apri sessione…") { window?.showSessions = true }
                .keyboardShortcut("o")
                .disabled(window == nil)
            Button("Ricarica la sessione") { window?.vm.reload() }
                .keyboardShortcut("r")
                .disabled(window == nil)
            Button("Cerca…") { window?.showPalette = true }
                .keyboardShortcut("k")
                .disabled(window == nil)
        }
        CommandGroup(after: .sidebar) {
            Button("Ispettore") { window?.toggleInspector() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(window == nil)
            Button("Pannello in basso") { window?.showPanel.toggle() }
                .keyboardShortcut("j")
                .disabled(window == nil)
        }
        CommandMenu("Analisi") {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { i, s in
                Button(s.title) { window?.vm.section = s }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
        }
        CommandMenu("Grafico") {
            Button("Ingrandisci") { window?.zoom(by: 0.6) }.keyboardShortcut("+")
            Button("Riduci") { window?.zoom(by: 1 / 0.6) }.keyboardShortcut("-")
            Button("Giro intero") { window?.vm.focus.reset() }.keyboardShortcut("0")
            Divider()
            Button("Distacco") { window?.showDelta.toggle() }.keyboardShortcut("d", modifiers: [.command, .shift])
            ForEach(Channel.allCases, id: \.self) { c in
                Button(c.title) { window?.toggle(c) }
            }
            Divider()
            Button("Usa i giri più veloci") { window?.vm.useFastestLaps() }
        }
    }
}
