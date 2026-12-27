import SwiftUI
import UniformTypeIdentifiers

// MARK: - I pannelli di un foglio

extension PaneKind {
    var title: String {
        switch self {
        case .tracce: return "Tracce"
        case .mappa: return "Pista"
        case .valori: return "Valori al cursore"
        case .dispersione: return "Grafico X/Y"
        case .istogramma: return "Distribuzione"
        case .giri: return "Tabella dei giri"
        case .andamento: return "Tempi sul giro"
        case .distacchi: return "Distacchi in gara"
        case .confronto: return "Confronto"
        case .curve: return "Curve"
        case .energia: return "Energia"
        case .sintesi: return "Sintesi"
        case .qualifica: return "Qualifica"
        case .passo: return "Passo e degrado"
        case .aero: return "Aerodinamica"
        case .contesto: return "Meteo e direzione gara"
        case .classifica: return "Classifica dal vivo"
        case .auto: return "Auto in pista"
        case .cerchio: return "Mappa dei distacchi"
        case .cronaca: return "Cronaca"
        }
    }

    static let groups: [(String, [PaneKind])] = [
        ("Giro", [.tracce, .mappa, .valori, .dispersione, .istogramma]),
        ("Analisi", [.confronto, .curve, .energia, .sintesi]),
        ("Giri", [.giri, .andamento, .distacchi]),
        ("Replay", [.classifica, .auto, .cerchio, .cronaca]),
        ("Sessione", [.qualifica, .passo, .aero, .contesto]),
    ]

    var needsComparison: Bool {
        switch self {
        case .tracce, .mappa, .valori, .dispersione, .istogramma, .confronto, .curve, .energia, .sintesi: return true
        default: return false
        }
    }
}

extension Pane {
    /// Un pannello pronto da usare; l'id lo dà il foglio.
    static func new(_ kind: PaneKind) -> Pane {
        var p = Pane(id: 0, kind: kind)
        p.prepare()
        return p
    }

    mutating func prepare() {
        if kind == .tracce && channels.isEmpty { channels = ["speed", "delta", "throttle", "brake", "gear"] }
        if kind == .istogramma && channels.isEmpty { channels = ["speed"] }
        if kind == .dispersione && (Channel(rawValue: x) == nil || Channel(rawValue: y) == nil) { (x, y) = ("speed", "accel") }
    }
}

struct PaneArea: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel

    var body: some View {
        GeometryReader { g in
            let sheet = window.book.sheet
            let area = PaneRect(x: 0, y: 0, width: g.size.width, height: g.size.height)
            // Finestra stretta o pannello ingrandito: se ne vede uno solo
            let only = window.maximised ?? (window.compact ? window.target : nil)
            let single = sheet.root.panes.first { $0.id == only }
            let placed = single.map { ([PlacedPane(pane: $0, rect: area)], [PlacedDivider]()) } ?? sheet.root.place(in: area)
            ZStack(alignment: .topLeading) {
                Theme.line
                ForEach(placed.0) { p in
                    PaneView(window: window, vm: vm, pane: p.pane, size: CGSize(width: p.rect.width, height: p.rect.height))
                        .frame(width: p.rect.width, height: p.rect.height, alignment: .topLeading)
                        .clipped()                  // un contenuto più largo non copre i vicini
                        .contentShape(Rectangle())
                        .onGeometryChange(for: CGRect.self, of: { proxy in proxy.frame(in: .global) }, action: { new in window.frames[p.id] = new })
                        .offset(x: p.rect.x, y: p.rect.y)
                }
                ForEach(placed.1) { DividerHandle(window: window, divider: $0) }
            }
            .coordinateSpace(name: "area")
        }
        .clipped()
    }
}

private struct DividerHandle: View {
    let window: WindowState
    let divider: PlacedDivider
    @State private var hover = false
    @State private var dragging = false

    var body: some View {
        let r = divider.rect
        let row = divider.axis == .row
        Rectangle()
            .fill(hover || dragging ? Color.accentColor : .clear)
            .frame(width: row ? 2 : r.width, height: row ? r.height : 2)
            .frame(width: row ? 10 : r.width, height: row ? r.height : 10)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .onTapGesture(count: 2) {                       // doppio clic: a metà
                window.book.resize(divider.id, to: 0.5)
                window.save()
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("area"))
                    .onChanged { v in
                        dragging = true
                        let p = divider.parent
                        let f = row ? (v.location.x - p.x) / max(p.width, 1) : (v.location.y - p.y) / max(p.height, 1)
                        window.book.resize(divider.id, to: f)
                    }
                    .onEnded { _ in
                        dragging = false
                        window.save()
                    })
            .offset(x: row ? r.x - 4.5 : r.x, y: row ? r.y : r.y - 4.5)
            .accessibilityHidden(true)
    }
}

// MARK: - Un pannello: intestazione e contenuto

private struct PaneView: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel
    let pane: Pane
    let size: CGSize
    @State private var drop: PaneEdge?
    @State private var hover = PaneHover()

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(window: window, pane: pane, width: size.width, hover: hover)
            HLine()
            PaneContent(window: window, vm: vm, pane: pane, size: room)
                .frame(width: room.width, height: room.height, alignment: .topLeading)
                .clipped()
        }
        .background(Theme.panel)
        .onHover { hover.on = $0 }
        .overlay { if let drop { DropHint(edge: drop) } }
        .overlay { if window.active == pane.id { Rectangle().strokeBorder(Color.accentColor.opacity(0.6)).allowsHitTesting(false) } }
        .simultaneousGesture(TapGesture().onEnded { if window.active != pane.id { window.active = pane.id } })
        .onDrop(of: [UTType.text], delegate: PaneDrop(window: window, pane: pane.id, size: size, edge: $drop))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pane.\(pane.kind.rawValue)")
    }

    private var room: CGSize { CGSize(width: size.width, height: max(size.height - Theme.paneBar - 1, 0)) }
}

private struct DropHint: View {
    let edge: PaneEdge

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let r: CGRect = switch edge {
            case .left: CGRect(x: 0, y: 0, width: w / 2, height: h)
            case .right: CGRect(x: w / 2, y: 0, width: w / 2, height: h)
            case .top: CGRect(x: 0, y: 0, width: w, height: h / 2)
            case .bottom: CGRect(x: 0, y: h / 2, width: w, height: h / 2)
            case .center: CGRect(x: 0, y: 0, width: w, height: h)
            }
            Rectangle().fill(Color.accentColor.opacity(0.28)).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
        }
        .allowsHitTesting(false)
    }
}

private struct PaneDrop: DropDelegate {
    let window: WindowState
    let pane: Int
    let size: CGSize
    @Binding var edge: PaneEdge?

    private func at(_ p: CGPoint) -> PaneEdge {
        PaneNode.edge(x: p.x, y: p.y, width: size.width, height: size.height)
    }

    func validateDrop(info: DropInfo) -> Bool { window.dragging != nil && window.dragging != pane }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        edge = at(info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { edge = nil }

    func performDrop(info: DropInfo) -> Bool {
        edge = nil
        guard let from = window.dragging else { return false }
        window.dragging = nil
        window.edit { $0.move(from, to: pane, at(info.location)) }
        return true
    }
}

// MARK: - Contenuto

private struct PaneContent: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel
    let pane: Pane
    let size: CGSize

    var body: some View {
        if pane.kind.revealsResults {
            SpoilerWatch(replay: window.replay) { hidden in
                if window.covers(pane, hidden) { SpoilerNote { window.revealed.insert(pane.id) } } else { data }
            }
        } else {
            replay
        }
    }

    @ViewBuilder
    private var data: some View {
        if pane.kind.needsComparison {
            if let cmp = vm.comparison {
                lap(cmp)
            } else {
                empty(vm.session == nil ? "Apri una sessione con ⌘O." : vm.isLoading ? vm.status : "Scegli un pilota nel navigatore.")
            }
        } else {
            session
        }
    }

    @ViewBuilder
    private func lap(_ cmp: Comparison) -> some View {
        switch pane.kind {
        case .tracce:
            TracePlot(vm: vm, cmp: cmp, lanes: PlotLane.shown(pane, cmp), focus: vm.focus,
                      onPress: { if window.active != pane.id { window.active = pane.id } })
        case .mappa:
            TrackMap(cmp: cmp, cursor: vm.cursor, focus: vm.focus, mode: MapMode(rawValue: pane.x) ?? .dominance, driver: Int(pane.y) ?? 0,
                     pickMode: { m in window.change(pane.id) { $0.x = m.rawValue } },
                     pickDriver: { i in window.change(pane.id) { $0.y = "\(i)" } })
                .background(Theme.plot)
        case .dispersione:
            ScatterPlot(cmp: cmp, x: Channel(rawValue: pane.x) ?? .speed, y: Channel(rawValue: pane.y) ?? .accel, cursor: vm.cursor, focus: vm.focus)
        case .istogramma:
            HistogramPlot(cmp: cmp, channel: Channel(rawValue: pane.channels.first ?? "") ?? .speed, focus: vm.focus)
        default: ScrollView { table(cmp) }
        }
    }

    @ViewBuilder
    private func table(_ cmp: Comparison) -> some View {
        switch pane.kind {
        case .valori: CursorTable(cmp: cmp, cursor: vm.cursor, width: size.width)
        case .confronto: StatsPane(cmp: cmp, focus: vm.focus, width: size.width)
        case .curve: CornersPane(cmp: cmp, cursor: vm.cursor, focus: vm.focus, width: size.width)
        case .energia: EnergyPane(cmp: cmp, year: vm.year, cursor: vm.cursor, focus: vm.focus, width: size.width)
        case .sintesi: SummaryPane(cmp: cmp, cursor: vm.cursor, focus: vm.focus, width: size.width)
        default: EmptyView()
        }
    }

    @ViewBuilder
    private var session: some View {
        switch pane.kind {
        case .giri:
            if vm.selected.isEmpty { empty("Scegli un pilota nel navigatore.") } else { LapTable(vm: vm) }
        case .andamento: LapTimesPlot(vm: vm)
        case .distacchi:
            if vm.gaps.isEmpty { empty(noGaps) } else { GapsPlot(vm: vm, fromReference: pane.x == "rif") }
        case .qualifica: QualiPane(vm: vm, width: size.width).task(id: vm.epoch) { await vm.load(.qualifica) }
        case .passo: PacePane(vm: vm, width: size.width).task(id: vm.epoch) { await vm.load(.passo) }
        case .aero: AeroPane(vm: vm, size: size).task(id: vm.epoch) { await vm.load(.aero) }
        case .contesto: ContextPane(vm: vm, size: size).task(id: vm.epoch) { await vm.load(.contesto) }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private var replay: some View {
        switch pane.kind {
        case .classifica: StandingsPane(window: window, replay: window.replay)
        case .auto: RaceMapPane(window: window, replay: window.replay)
        case .cerchio: CirclePane(window: window, replay: window.replay)
        case .cronaca: ChroniclePane(window: window, replay: window.replay)
        default: EmptyView()
        }
    }

    private var noGaps: String {
        if vm.session == nil { return "Apri una sessione con ⌘O." }
        return vm.isRace ? "Distacchi non ancora disponibili." : "Solo per gare e sprint: apri una gara con ⌘O."
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.dim).multilineTextAlignment(.center).padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension PlotLane {
    /// Le corsie di un pannello; il distacco solo se c'è qualcuno con cui confrontarsi.
    static func shown(_ pane: Pane, _ cmp: Comparison) -> [PlotLane] {
        let out: [PlotLane] = pane.channels.compactMap { PlotLane($0) }.filter { $0 != .delta || cmp.count > 1 }
        return out.isEmpty ? [.channel(.speed)] : out
    }
}
