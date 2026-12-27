import SwiftUI
import UIKit

// MARK: - Stato di una finestra: fogli, pannelli e barre

@MainActor
final class WindowState: ObservableObject {
    let vm = ViewModel()
    let assistant = Assistant()
    let replay = ReplayModel()
    let desk = Desk()                               // menu, schede e finestre interne

    @Published var book: Workbook
    @Published var active: Int?                     // pannello su cui agiscono i comandi
    @Published var maximised: Int?
    @Published var showSidebar = true
    @Published var showAssistant = false
    @Published var showSessions = false
    @Published var showPalette = false
    @Published var renaming: Int?                   // foglio di cui si scrive il nome
    @Published var compact = false
    @Published var sideWidth = WindowState.side
    @Published var chatWidth = WindowState.chat
    @Published var revealed: Set<Int> = []          // pannelli mostrati nonostante il blocco spoiler
    var dragging: Int?
    var frames: [Int: CGRect] = [:]                 // dove sta ogni pannello sullo schermo
    var snapshot: UIImage?                          // foto di un pannello del replay da condividere
    private var sideWasOpen = false                 // da riaprire quando si chiude l'ingegnere

    /// Larghezze di partenza, pensate per 1180 pt.
    static let side: CGFloat = 232
    static let chat: CGFloat = 330
    static let sideRange: ClosedRange<CGFloat> = 160...420
    static let chatRange: ClosedRange<CGFloat> = 260...620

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
            VStack(spacing: 0) {
                TopBar(window: window, vm: vm)
                HLine()
                ToolRow(window: window, vm: vm, focus: vm.focus)
                HLine()
                middle(c, g.size.width)
                ReplayBar(window: window, replay: window.replay).zIndex(1)     // la sua etichetta esce sopra la barra
                HLine()
                StatusLine(vm: vm, cursor: vm.cursor)
            }
            .onChange(of: c.compact, initial: true) { _, compact in
                window.compact = compact
                window.showSidebar = g.size.width >= 900
            }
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
                Navigator(window: window, vm: vm, width: c.side).frame(width: c.side)
                sideEdge(c)
            }
            PaneArea(window: window, vm: vm)
            if window.showAssistant && !c.floats {
                chatEdge(c)
                AssistantView(window: window, assistant: window.assistant).frame(width: c.chat)
            }
        }
        .overlay(alignment: .leading) {
            if window.showSidebar && c.compact {
                let w: CGFloat = min(c.side, width - 40)
                HStack(spacing: 0) {
                    Navigator(window: window, vm: vm, width: w).frame(width: w)
                    VLine()
                }
            }
        }
        .overlay(alignment: .trailing) {
            if window.showAssistant && c.floats {
                HStack(spacing: 0) {
                    VLine()
                    AssistantView(window: window, assistant: window.assistant).frame(width: min(c.chat, width))
                }
            }
        }
    }

    private func sideEdge(_ c: Columns) -> some View {
        EdgeHandle(id: "edge.navigator", label: "Larghezza del navigatore", width: c.side, range: WindowState.sideRange.lowerBound...c.sideMax,
                   start: WindowState.side, grows: 1, change: { window.sideWidth = $0 }, done: { window.saveWidths() })
    }

    private func chatEdge(_ c: Columns) -> some View {
        EdgeHandle(id: "edge.assistant", label: "Larghezza dell'ingegnere", width: c.chat, range: WindowState.chatRange.lowerBound...c.chatMax,
                   start: WindowState.chat, grows: -1, change: { window.chatWidth = $0 }, done: { window.saveWidths() })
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
        VLine()
            .overlay {
                Rectangle()
                    .fill(hover || from != nil ? Color.accentColor : Color.clear)
                    .frame(width: 2)
                    .frame(width: 11)
                    .contentShape(Rectangle())
                    .onHover { hover = $0 }
                    .onTapGesture(count: 2) { set(start) }
                    .gesture(drag)
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(width)) punti")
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

// MARK: - Barra in alto: sessione e fogli

private struct TopBar: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        HStack(spacing: 4) {
            if window.compact { BrandMark().padding(.horizontal, 4) } else { BrandName().padding(.horizontal, 5) }
            Button { window.showSidebar.toggle() } label: { Image(systemName: "sidebar.leading") }
                .buttonStyle(BarButtonStyle(on: window.showSidebar))
                .accessibilityLabel("Navigatore")
                .accessibilityIdentifier("bar.sidebar")
            Button { window.showSessions.toggle() } label: {
                HStack(spacing: 5) {
                    Text(vm.sessionTitle).fontWeight(.semibold).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim)
                }
            }
            .buttonStyle(BarButtonStyle())
            .accessibilityIdentifier("bar.session")
            VLine().frame(height: 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    ForEach(window.book.sheets) { SheetTab(window: window, sheet: $0) }
                    DeskIconMenu(icon: "plus", label: "Nuovo foglio", id: "bar.newsheet", items: { window.sheetItems() })
                }
            }
            Button { window.showPalette = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                    if !window.compact { Text("Cerca o chiedi  ⌘K") }
                }
                .foregroundStyle(Theme.dim)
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
                    .foregroundStyle(on ? Theme.text : Theme.dim)
                    .overlay(alignment: .bottom) { if on { Rectangle().fill(Color.accentColor).frame(height: 2) } }
                    .deskContext(menu)
                    .accessibilityIdentifier("sheet.\(sheet.name)")
            }
        }
    }

    private func menu() -> [DeskItem] {
        [DeskItem("Rinomina", icon: "pencil") { window.renaming = sheet.id },
         DeskItem("Duplica", icon: "plus.square.on.square") { window.edit { $0.duplicate(sheet.id) } },
         .separator,
         DeskItem("Chiudi il foglio", icon: "xmark", enabled: window.book.sheets.count > 1, destructive: true) { window.edit { $0.closeSheet(sheet.id) } }]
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
                DeskMenuButton("bar.zones", items: { zoneItems(focus) }) { MenuLabel(focus.kind?.title ?? "Evidenzia") }
                if let r = focus.range {
                    Text(String(format: "%@ %.0f–%.0f m", focus.label ?? "", r.lowerBound, r.upperBound))
                        .monospacedDigit().foregroundStyle(Theme.dim).lineLimit(1).padding(.leading, 8)
                }
            }
            Spacer(minLength: 8)
            if vm.isLoading {
                ProgressView().controlSize(.mini)
                Text(vm.status).foregroundStyle(Theme.dim).lineLimit(1)
                if !vm.selected.isEmpty { Button("Annulla") { vm.cancelComparison() }.buttonStyle(BarButtonStyle()) }
            } else if let w = vm.comparison?.weatherNote, !window.compact {
                Text(w).foregroundStyle(Theme.dim).lineLimit(1)
            }
        }
        .font(Theme.small)
        .padding(.horizontal, 6)
        .frame(height: Theme.toolBar)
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
                Button("Chiudi") { vm.errorText = nil }.buttonStyle(.plain).foregroundStyle(Theme.dim)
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
            Text("OpenF1 · CC BY-NC-SA 4.0 · circuiti MultiViewer · app non ufficiale").foregroundStyle(Theme.faint).lineLimit(1)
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
            Button("Condividi il pannello come immagine…") {
                guard let w = window, let p = w.target.flatMap({ w.pane($0) }) else { return }
                w.share(p)
            }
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
        CommandGroup(replacing: .help) {
            // ⌘/ non risulta tra le scorciatoie di sistema; la prova di avvio del runner lo conferma o la fa togliere
            Button("Come si usa") { window?.desk.panel = .howTo("") }.keyboardShortcut("/")
        }
    }
}
