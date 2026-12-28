import SwiftUI
import UIKit

// MARK: - Stato di una finestra: fogli, pannelli e barre

@MainActor
final class WindowState: ObservableObject {
    let vm = ViewModel()
    let assistant = Assistant()
    let replay = ReplayModel()
    let desk = Desk()                               // menu, schede e finestre interne

    @Published var book: Workbook { didSet { noteMode() } }
    @Published private(set) var lastMode = WorkMode.lap
    private(set) var lastSheet: [WorkMode: Int] = [:]
    @Published var active: Int?                     // pannello su cui agiscono i comandi
    @Published var maximised: Int?
    @Published var showSidebar = true
    @Published var showAssistant = false
    @Published var showSessions = false
    @Published var showPalette = false
    @Published var renaming: Int?                   // foglio di cui si scrive il nome
    @Published var compact = false
    @Published var narrow = false               // sotto i 900 pt le scritte della barra lasciano posto ai fogli
    @Published var sideWidth = WindowState.side
    @Published var chatWidth = WindowState.chat
    @Published var revealed: Set<Int> = []          // pannelli mostrati nonostante il blocco spoiler
    var dragging: Int?
    var frames: [Int: CGRect] = [:]                 // dove sta ogni pannello sullo schermo
    var snapshot: UIImage?                          // foto di un pannello del replay da condividere
    private var sideWasOpen = false                 // da riaprire quando si chiude l'ingegnere

    /// Larghezze di partenza, pensate per 1180 pt.
    static let side: CGFloat = 250
    static let chat: CGFloat = 330
    static let sideRange: ClosedRange<CGFloat> = 160...420
    static let chatRange: ClosedRange<CGFloat> = 260...620

    private static let key = "fogli"

    init() {
        book = UserDefaults.standard.data(forKey: Self.key).flatMap(Self.read) ?? .standard
        vm.onTelemetry = { [weak self] in self?.show(.tracce) }
        assistant.window = self
        noteMode()                                              // in `init` didSet non parte
    }

    private func noteMode() {
        let s: Sheet = book.sheet
        guard s.mode != .any else { return }
        lastSheet[s.mode] = s.id
        if lastMode != s.mode { lastMode = s.mode }
    }

    func save() {
        guard let d = try? JSONEncoder().encode(book) else { return }
        UserDefaults.standard.set(d, forKey: Self.key)          // da qui parte la prossima finestra nuova
        onSave?(d)
    }

    /// Ogni finestra ha i suoi fogli: due finestre aperte non se li cancellano a vicenda.
    var onSave: ((Data) -> Void)?
    var onWidths: ((CGFloat, CGFloat) -> Void)?

    func saveWidths() { onWidths?(sideWidth, chatWidth) }

    /// Dove ai pannelli resterebbero meno di 720 pt l'ingegnere prende il posto del navigatore, e poi lo restituisce.
    func assistantChanged(_ on: Bool, width: CGFloat) {
        if on {
            sideWasOpen = showSidebar && width - sideWidth - chatWidth < 720
            if sideWasOpen { showSidebar = false }
        } else if sideWasOpen {
            sideWasOpen = false
            showSidebar = true
        }
    }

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
            let has: (Sheet) -> Bool = { s in s.root.panes.contains { $0.kind == kind } }
            if let s = sheets.first(where: has) ?? book.sheets.first(where: has) {
                select(s.id)
            } else {
                let ofReplay: Bool = [.classifica, .auto, .cerchio, .cronaca, .telemetria].contains(kind)
                if ofReplay, let l = Self.layouts.first(where: { $0.name == "Replay" }) {
                    addLayout(l)                    // i pannelli del replay stanno insieme
                } else {
                    let mode: WorkMode = kind.mode ?? self.mode
                    edit { $0.addSheet(kind.title, [Pane.new(kind)], mode: mode) }
                }
            }
        }
        if compact || maximised != nil, let p = book.sheet.root.panes.first(where: { $0.kind == kind }) {
            active = p.id
            if maximised != nil { maximised = p.id }
        }
    }

    // Che cosa c'è nel foglio aperto: la barra in alto e la riga di stato lo seguono
    private var kinds: [PaneKind] { book.sheet.root.panes.map { $0.kind } }
    private static let lapKinds: Set<PaneKind> = [.tracce, .mappa, .valori, .dispersione, .istogramma, .confronto, .curve, .energia, .sintesi, .spinta]
    var hasLapPanes: Bool { kinds.contains { Self.lapKinds.contains($0) } }
    var hasReplayPanes: Bool { kinds.contains { [.classifica, .auto, .cerchio, .cronaca, .telemetria].contains($0) } }
    var hasLapGraphs: Bool { kinds.contains(.andamento) || kinds.contains(.distacchi) }
    var hasTraces: Bool { kinds.contains(.tracce) }
    var showsValues: Bool { hasTraces || kinds.contains(.valori) }

    func newSheet() {
        maximised = nil
        let mode: WorkMode = self.mode
        edit { $0.addSheet("Sheet \($0.sheets.count + 1)", [Pane.new(mode.starter)], mode: mode) }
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
        vm.focus.zoom(by: factor, at: vm.cursor.value, length: cmp.length, glides: true)
    }
}

// MARK: - Finestra

struct MainWindow: View {
    @StateObject private var window = WindowState()
    @SceneStorage("fogli") private var saved: Data?
    @SceneStorage("larghezza.navigatore") private var savedSide = Double(WindowState.side)
    @SceneStorage("larghezza.ingegnere") private var savedChat = Double(WindowState.chat)

    var body: some View {
        WorkbenchView(window: window, vm: window.vm)
            .overlay { DeskPanels(window: window, desk: window.desk) }
            .overlay { DeskLayer(desk: window.desk) }
            .environment(\.desk, window.desk)
            .onAppear { restore() }
            .onReceive(window.replay.$phase) { if $0 == .idle, !window.revealed.isEmpty { window.revealed = [] } }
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

    private func restore() {
        guard window.onSave == nil else { return }
        if let b = saved.flatMap(WindowState.read) { window.book = b }
        window.sideWidth = CGFloat(savedSide)
        window.chatWidth = CGFloat(savedChat)
        window.onSave = { saved = $0 }
        window.onWidths = { side, chat in
            savedSide = Double(side)
            savedChat = Double(chat)
        }
    }
}

/// Finestre interne sopra i pannelli: sessioni, guida, immagine da condividere.
private struct DeskPanels: View {
    @ObservedObject var window: WindowState
    @ObservedObject var desk: Desk

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch desk.panel {
            case .howTo(let text): HowToWindow(desk: desk, start: text)
            case .share(let pane): ShareWindow(window: window, vm: window.vm, pane: pane)
            case .account: AccountWindow(desk: desk)
            case .addLap: AddLapWindow(window: window, vm: window.vm, desk: desk)
            case nil: EmptyView()
            }
            if window.showSessions { SessionBrowser(vm: window.vm, show: $window.showSessions) }
        }
    }
}

private struct WorkbenchView: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    static let panes: CGFloat = 400                 // sotto, l'ingegnere si sovrappone

    /// Quanto spazio prende ogni colonna in una finestra larga `width`.
    private struct Columns {
        let side: CGFloat
        let chat: CGFloat
        let sideMax: CGFloat
        let chatMax: CGFloat
        let compact: Bool
        let floats: Bool

        @MainActor
        init(_ w: WindowState, _ width: CGFloat) {
            let sr: ClosedRange<CGFloat> = WindowState.sideRange, cr: ClosedRange<CGFloat> = WindowState.chatRange
            compact = width < 700
            chat = min(max(w.chatWidth, cr.lowerBound), max(cr.lowerBound, min(cr.upperBound, width - WorkbenchView.panes)))
            side = min(max(w.sideWidth, sr.lowerBound), max(sr.lowerBound, min(sr.upperBound, width - WorkbenchView.panes)))
            let docked: CGFloat = w.showSidebar && !compact ? side : 0
            floats = width - docked - chat < WorkbenchView.panes
            sideMax = max(sr.lowerBound, min(sr.upperBound, width - WorkbenchView.panes - (w.showAssistant && !floats ? chat : 0)))
            chatMax = max(cr.lowerBound, min(cr.upperBound, width - WorkbenchView.panes - docked))
        }
    }

    var body: some View {
        GeometryReader { g in
            let c = Columns(window, g.size.width)
            // La riga di stato scende accanto all'indicatore di sistema: i testi stanno ai lati. Con la tastiera il margine è alto: non vale
            let under: CGFloat = g.safeAreaInsets.bottom < 40 ? g.safeAreaInsets.bottom : 0
            VStack(spacing: 0) {
                TopBar(window: window, vm: vm)
                SheetBar(window: window, vm: vm)
                HLine()
                middle(c, g.size.width)
                ReplayBar(window: window, replay: window.replay).zIndex(1)     // la sua etichetta esce sopra la barra
                HLine()
                StatusLine(window: window, vm: vm, cursor: vm.cursor, laps: vm.lapCursor, height: max(20, under))
            }
            .frame(height: g.size.height + under)
            .onChange(of: c.compact, initial: true) { _, compact in
                window.compact = compact
                window.narrow = g.size.width < 900
                window.showSidebar = g.size.width >= 900
            }
            .onChange(of: g.size.width < 900) { _, n in window.narrow = n }
            .onChange(of: window.showAssistant) { _, on in window.assistantChanged(on, width: g.size.width) }
        }
        .background(Theme.window)
        .overlay {
            if window.showPalette { CommandPalette(window: window, vm: vm) }
        }
    }

    private func middle(_ c: Columns, _ width: CGFloat) -> some View {
        HStack(spacing: 0) {
            if window.showSidebar && !c.compact {
                Navigator(window: window, vm: vm, width: c.side).frame(width: c.side).deskCard()
                sideEdge(c)
            }
            PaneArea(window: window, vm: vm)
            if window.showAssistant && !c.floats {
                chatEdge(c)
                AssistantView(window: window, assistant: window.assistant).frame(width: c.chat).deskCard()
            }
        }
        .padding(Theme.gap)
        .overlay(alignment: .leading) {
            if window.showSidebar && c.compact {
                let w: CGFloat = min(c.side, width - 40)
                Navigator(window: window, vm: vm, width: w).frame(width: w).deskCard().shadow(color: .black, radius: 12).padding(Theme.gap)
            }
        }
        .overlay(alignment: .trailing) {
            if window.showAssistant && c.floats {
                AssistantView(window: window, assistant: window.assistant).frame(width: min(c.chat, width - 2 * Theme.gap))
                    .deskCard().shadow(color: .black, radius: 12).padding(Theme.gap)
            }
        }
    }

    private func sideEdge(_ c: Columns) -> some View {
        EdgeHandle(id: "edge.navigator", label: "Sidebar width", width: c.side, range: WindowState.sideRange.lowerBound...c.sideMax,
                   start: WindowState.side, grows: 1, change: { window.sideWidth = $0 }, done: { window.saveWidths() })
    }

    private func chatEdge(_ c: Columns) -> some View {
        EdgeHandle(id: "edge.assistant", label: "Engineer width", width: c.chat, range: WindowState.chatRange.lowerBound...c.chatMax,
                   start: WindowState.chat, grows: -1, change: { window.chatWidth = $0 }, done: { window.saveWidths() })
    }
}

extension View {
    /// Un riquadro staccato dagli altri: colonna dei piloti, pannelli, ingegnere.
    func deskCard(_ border: Color = Color.white.opacity(0.07)) -> some View {
        self.background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(border, lineWidth: 1).allowsHitTesting(false))
    }
}

/// Bordo che si trascina; doppio clic: larghezza di partenza.
private struct EdgeHandle: View {
    let id: String
    let label: String
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    let start: CGFloat
    let grows: CGFloat                  // 1: cresce verso destra, -1: verso sinistra
    let change: (CGFloat) -> Void
    let done: () -> Void
    @State private var hover = false
    @State private var from: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: Theme.gap)
            .overlay {
                Capsule()
                    .fill(hover || from != nil ? Theme.accent : Color.clear)
                    .frame(width: 2)
                    .frame(width: 12)
                    .contentShape(Rectangle())
                    .onHover { hover = $0 }
                    .onTapGesture(count: 2) { set(start) }
                    .gesture(drag)
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { d in set(width + (d == .increment ? 20 : -20)) }
            .accessibilityIdentifier(id)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { v in
                let base: CGFloat = from ?? width
                if from == nil { from = base }
                change(clamp(base + v.translation.width * grows))
            }
            .onEnded { _ in
                from = nil
                done()
            }
    }

    private func clamp(_ w: CGFloat) -> CGFloat { min(max(w, range.lowerBound), range.upperBound).rounded() }

    private func set(_ w: CGFloat) {
        change(clamp(w))
        done()
    }
}

// MARK: - Barra in alto: sessione e modo

private struct TopBar: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        HStack(spacing: 4) {
            if window.compact { BrandMark().padding(.horizontal, 4) } else { BrandName().padding(.horizontal, 5) }
            Button { window.showSidebar.toggle() } label: { Image(systemName: "sidebar.leading") }
                .buttonStyle(BarButtonStyle(on: window.showSidebar))
                .accessibilityLabel("Sidebar")
                .accessibilityIdentifier("bar.sidebar")
            Button { window.showSessions.toggle() } label: {
                HStack(spacing: 5) {
                    Text(vm.sessionTitle).fontWeight(.semibold).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim)
                }
            }
            .buttonStyle(BarButtonStyle())
            .accessibilityIdentifier("bar.session")
            Spacer(minLength: 6)
            if window.compact {
                DeskMenuButton("bar.mode", items: { window.modeItems() }) { MenuLabel(window.mode.title) }
            } else {
                ModePicker(window: window)
            }
            Spacer(minLength: 6)
            Button { window.showPalette = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                    if !window.narrow { Text("Search or ask  ⌘K") }
                }
                .foregroundStyle(Theme.dim)
            }
            .buttonStyle(BarButtonStyle())
            .accessibilityIdentifier("bar.search")
            Button { window.showAssistant.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                    if !window.narrow { Text("Engineer") }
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

/// I fogli del modo scelto e, accanto, i comandi del tratto in vista.
private struct SheetBar: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        let list: [Sheet] = window.sheets
        // Lo spazio che servono i fogli, non di più: il resto è dei comandi
        let room: CGFloat = list.reduce(30) { $0 + (window.renaming == $1.id ? 116 : max(DeskMetrics.width($1.name, size: 12, weight: .semibold), 10) + 18) }
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(list) { SheetTab(window: window, sheet: $0) }
                    DeskIconMenu(icon: "plus", label: "New sheet", id: "bar.newsheet", items: { window.sheetItems() })
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(minWidth: min(110, room), maxWidth: window.compact ? min(room, 170) : room)
            VLine().frame(height: 16).padding(.horizontal, 6)
            ToolRow(window: window, vm: vm, focus: vm.focus, replay: window.replay)
        }
        .padding(.leading, 6)
        .frame(height: Theme.tabBar)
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
                TextField("Name", text: $name)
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
                Button { window.select(sheet.id) } label: { Text(sheet.name).fontWeight(on ? .semibold : .regular).lineLimit(1).fixedSize() }
                    .buttonStyle(BarButtonStyle(on: on))
                    .foregroundStyle(on ? Theme.text : Theme.dim)
                    .deskContext(menu)
                    .accessibilityIdentifier("sheet.\(sheet.name)")
            }
        }
    }

    private func menu() -> [DeskItem] {
        [DeskItem("Rename", icon: "pencil") { window.renaming = sheet.id },
         DeskItem("Duplicate", icon: "plus.square.on.square") { window.edit { $0.duplicate(sheet.id) } },
         .submenu("Show in", icon: "square.grid.2x2", (WorkMode.main + [.any]).map { m in
             DeskItem(m == .any ? "Every mode" : m.title, checked: m == sheet.mode) { window.edit { $0.setMode(sheet.id, m) } }
         }),
         .separator,
         DeskItem("Close sheet", icon: "xmark", enabled: window.book.sheets.count > 1, destructive: true) {
             let mode: WorkMode = window.mode
             window.edit { $0.closeSheet(sheet.id, in: mode) }
         }]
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
    @ObservedObject var replay: ReplayModel

    var body: some View {
        HStack(spacing: 2) {
            if !replay.active { SessionHint(mode: window.mode, vm: vm) }
            if window.hasReplayPanes, !window.hasLapPanes, replay.active {
                ReplayInfoLine(state: replay.state, total: replay.totalLaps, part: replay.partName)
            } else if !window.hasLapPanes {
                if !replay.hidesResults { SessionLine(vm: vm) }       // giri totali e safety car dicono come va a finire
            } else if let cmp = vm.comparison {
                Button("Lap") { focus.reset() }.buttonStyle(BarButtonStyle(on: focus.range == nil))
                if cmp.sectorMarks.count == 2 {
                    let e = [0, cmp.sectorMarks[0], cmp.sectorMarks[1], cmp.length]
                    ForEach(0..<3, id: \.self) { i in
                        Button("S\(i + 1)") { focus.set(e[i]...e[i + 1], label: "S\(i + 1)", length: cmp.length) }
                            .buttonStyle(BarButtonStyle(on: focus.range != nil && focus.label == "S\(i + 1)"))
                    }
                }
                Button { window.zoom(by: 1 / 0.6) } label: { Image(systemName: "minus.magnifyingglass") }
                    .buttonStyle(BarButtonStyle()).disabled(focus.range == nil).accessibilityLabel("Zoom out")
                Button { window.zoom(by: 0.6) } label: { Image(systemName: "plus.magnifyingglass") }
                    .buttonStyle(BarButtonStyle()).accessibilityLabel("Zoom in")
                VLine().frame(height: 14).padding(.horizontal, 4)
                DeskMenuButton("bar.zones", items: { zoneItems(focus) }) { MenuLabel(focus.kind?.title ?? "Highlight") }
                if let r = focus.range, !(window.compact && vm.isLoading) {
                    Text(String(format: "%@ %.0f–%.0f m", focus.label ?? "", r.lowerBound, r.upperBound))
                        .monospacedDigit().foregroundStyle(Theme.dim).lineLimit(1).padding(.leading, 8)
                }
            }
            Spacer(minLength: 8)
            if vm.isLoading {
                ProgressView().controlSize(.mini)
                Text(vm.status).foregroundStyle(Theme.dim).lineLimit(1)
                if !vm.selected.isEmpty { Button("Cancel") { vm.cancelComparison() }.buttonStyle(BarButtonStyle()) }
            } else if window.hasLapPanes, let w = vm.comparison?.weatherNote, !window.narrow {
                Text(w).foregroundStyle(Theme.dim).lineLimit(1)
            }
        }
        .font(Theme.small)
        .padding(.trailing, 8)
        .frame(height: Theme.tabBar)
    }
}

/// Dove non c'è un giro da ingrandire, la barra dice com'è andata la sessione.
private struct SessionLine: View {
    @ObservedObject var vm: ViewModel

    var body: some View {
        HStack(spacing: 12) {
            if vm.isRace, let n = vm.lapsBy.filter({ $0.key > 0 }).values.compactMap({ $0.last?.lap_number }).max() { Text("\(n) laps") }
            if !vm.isRace, let d = vm.drivers.first, let t = vm.bestTime(d) {
                Text("\(vm.lapsBy.filter({ $0.key > 0 }).values.reduce(0) { $0 + $1.count }) laps")
                HStack(spacing: 4) {
                    Text("Fastest")
                    Text(d.label).fontWeight(.semibold).foregroundStyle(vm.color(for: d))
                    Text(fmtLap(t)).foregroundStyle(Theme.text)
                }
            }
            if vm.isRace {
                ForEach(vm.phases.indices, id: \.self) { i in
                    let p: NeutralPhase = vm.phases[i]
                    Text("\(p.kind.title) \(p.first == p.last ? "L\(p.first)" : "L\(p.first)–\(p.last)")").foregroundStyle(p.kind == .red ? Color.red : Color.yellow)
                }
            }
        }
        .monospacedDigit()
        .foregroundStyle(Theme.dim)
        .lineLimit(1)
        .padding(.leading, 6)
        .accessibilityIdentifier("bar.session.line")
    }
}

// MARK: - Riga di stato

private struct StatusLine: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel
    @ObservedObject var cursor: CursorModel
    @ObservedObject var laps: LapCursor
    let height: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            if let e = vm.errorText {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(1)
                Button("Retry") { vm.reload() }.buttonStyle(.plain).underline()
                Button("Close") { vm.errorText = nil }.buttonStyle(.plain).foregroundStyle(Theme.dim)
            } else if window.hasLapGraphs, let n = laps.lap {
                // Il puntatore è su un grafico della gara: vince sui metri rimasti dalle tracce
                SpoilerWatch(replay: window.replay) { hidden in
                    if !hidden {
                        HStack(spacing: 12) {
                            Text("L\(n)").fontWeight(.semibold)
                            ForEach(vm.selected) { d in
                                Text("\(d.label) \(vm.lap(n, of: d)?.lap_duration.map(fmtLap) ?? "–")").foregroundStyle(vm.color(for: d))
                            }
                        }
                    }
                }
            } else if window.hasLapPanes, let cmp = vm.comparison, let d = cursor.value {
                let i = cmp.index(at: d)
                Text(String(format: "%.0f m", cmp.grid[i]))
                if let c = cmp.corners.first(where: { ($0.lo...$0.hi).contains(i) }) { Text("T\(c.label)").fontWeight(.semibold) }
                if cmp.sectorMarks.count == 2 { Text(d < cmp.sectorMarks[0] ? "S1" : d < cmp.sectorMarks[1] ? "S2" : "S3") }
                // Dove tracce o valori sono già in vista, ripeterli qui è rumore
                ForEach(window.showsValues ? [] : Array(cmp.traces.indices), id: \.self) { k in
                    let t = cmp.traces[k]
                    Text(t.missing[i] || cmp.traces[0].missing[i] ? "\(t.name) –" : "\(t.name) \(Int(t.speed[i]))" + (k == 0 ? "" : " " + fmtSigned(t.time[i] - cmp.traces[0].time[i])))
                        .foregroundStyle(t.color)
                }
            }
            if vm.errorText == nil, vm.comparison != nil, window.hasTraces, !window.narrow {
                Text("Drag: zoom · Double-click: whole lap · Right-click: more").foregroundStyle(Theme.faint)
            }
            Spacer(minLength: 0)
            Text("OpenF1 · CC BY-NC-SA 4.0 · circuits MultiViewer · unofficial app").foregroundStyle(Theme.faint).lineLimit(1)
                .layoutPriority(-1)
        }
        .font(Theme.small.monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: height)
        .background(Theme.header)
        .accessibilityIdentifier("status")
    }
}

// MARK: - Menu e scorciatoie
// Una scorciatoia già del sistema (⌃⌘S, per esempio) fa chiudere l'app all'avvio: la prova di avvio la trova.
// `FocusedObject` è lo stato della finestra attiva: un comando non arriva mai alle altre finestre.

struct AppCommands: Commands {
    @FocusedObject private var window: WindowState?

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open session…") { window?.showSessions = true }.keyboardShortcut("o")
            Button("Reload session") { window?.vm.reload() }.keyboardShortcut("r")
            Button("Search or ask…") { window?.showPalette = true }.keyboardShortcut("k")
        }
        CommandGroup(replacing: .sidebar) {
            Button("Sidebar") { window?.showSidebar.toggle() }.keyboardShortcut("s", modifiers: [.command, .option])
            Button("Engineer") { window?.showAssistant.toggle() }.keyboardShortcut("a", modifiers: [.command, .option])
        }
        CommandMenu("Sheet") {
            Button("New sheet") { window?.newSheet() }.keyboardShortcut("t")
            Button("Rename sheet") { window?.renaming = window?.book.current }
            Button("Restore default sheets") {
                window?.maximised = nil
                window?.edit { $0 = .standard }
            }
            Divider()
            ForEach(WorkMode.main.indices, id: \.self) { i in
                Button("Go to \(WorkMode.main[i].title)") { window?.go(WorkMode.main[i]) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.command, .option])
            }
            Divider()
            ForEach(1..<10) { n in
                Button("Go to sheet \(n)") {
                    guard let w = window, w.sheets.count >= n else { return }
                    w.select(w.sheets[n - 1].id)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(n)")))
            }
        }
        CommandMenu("Panel") {
            Button("Split right") { window?.split(nil, .row) }.keyboardShortcut("d")
            Button("Split down") { window?.split(nil, .column) }.keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Share panel as image…") {
                guard let w = window, let p = w.target.flatMap({ w.pane($0) }) else { return }
                w.share(p)
            }
            Button("Maximise or restore panel") { window?.toggleMaximised(nil) }.keyboardShortcut(.return, modifiers: [.command, .shift])
            Button("Close panel") { window?.close(nil) }.keyboardShortcut("w", modifiers: [.command, .control])
        }
        CommandMenu("Chart") {
            Button("Zoom in") { window?.zoom(by: 0.6) }.keyboardShortcut("+")
            Button("Zoom out") { window?.zoom(by: 1 / 0.6) }.keyboardShortcut("-")
            Button("Whole lap") { window?.vm.focus.reset() }.keyboardShortcut("0")
            Divider()
            Button("Use fastest laps") { window?.vm.useFastestLaps() }
        }
        CommandGroup(replacing: .help) {
            // ⌘/ non risulta tra le scorciatoie di sistema; la prova di avvio del runner lo conferma o la fa togliere
            Button("How to use Flowvis") { window?.desk.panel = .howTo("") }.keyboardShortcut("/")
        }
    }
}
