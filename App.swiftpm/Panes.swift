import SwiftUI
import UniformTypeIdentifiers

// MARK: - I pannelli di un foglio

extension PaneKind {
    var title: String {
        switch self {
        case .tracce: return "Traces"
        case .mappa: return "Track map"
        case .valori: return "Cursor values"
        case .dispersione: return "X/Y plot"
        case .istogramma: return "Distribution"
        case .giri: return "Lap table"
        case .andamento: return "Lap times"
        case .distacchi: return "Race gaps"
        case .confronto: return "Comparison"
        case .curve: return "Corners"
        case .energia: return "Energy"
        case .sintesi: return "Summary"
        case .qualifica: return "Qualifying"
        case .passo: return "Stints"
        case .aero: return "Speed trap vs lap"
        case .contesto: return "Weather and race control"
        case .classifica: return "Live timing"
        case .auto: return "Cars on track"
        case .cerchio: return "Gap circle"
        case .cronaca: return "Event log"
        case .telemetria: return "Live telemetry"
        case .ritmo: return "Race pace"
        case .gomme: return "Tyre degradation"
        case .soste: return "Pit stops"
        case .settori: return "Sector gaps"
        case .previsione: return "Forecast"
        case .spinta: return "Acceleration curve"
        case .velocita: return "Speed trap"
        }
    }

    static let groups: [(String, [PaneKind])] = [
        ("Single laps: charts", [.tracce, .mappa, .valori, .dispersione, .istogramma]),
        ("Single laps: analysis", [.confronto, .curve, .energia, .spinta, .sintesi]),
        ("Qualifying: one-lap pace", [.qualifica, .settori, .aero]),
        ("Race and long runs", [.distacchi, .soste, .ritmo, .gomme, .passo]),
        ("Any session", [.giri, .andamento, .velocita, .previsione, .contesto]),
        ("Replay and live", [.classifica, .auto, .cerchio, .cronaca, .telemetria]),
    ]

    /// Senza una gara o una sprint aperta questi pannelli restano vuoti: il menu lo dice prima.
    var raceOnly: Bool { self == .distacchi || self == .soste }

    var needsComparison: Bool {
        switch self {
        case .tracce, .mappa, .valori, .dispersione, .istogramma, .confronto, .curve, .energia, .sintesi, .spinta: return true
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
        if kind == .ritmo && channels.isEmpty { channels = ["clear"] }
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
            let placed = single.map { ([PlacedPane(pane: $0, rect: area)], [PlacedDivider]()) } ?? sheet.root.place(in: area, gap: Double(Theme.gap))
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(placed.0) { p in
                    PaneView(window: window, vm: vm, pane: p.pane, size: CGSize(width: p.rect.width, height: p.rect.height))
                        .frame(width: p.rect.width, height: p.rect.height, alignment: .topLeading)
                        .clipped()                  // un contenuto più largo non copre i vicini
                        .contentShape(Rectangle())
                        .onGeometryChange(for: CGRect.self, of: { proxy in proxy.frame(in: .global) }, action: { new in window.frames[p.id] = new })
                        .offset(x: p.rect.x, y: p.rect.y)
                        .zIndex(single == nil ? 0 : 1)      // quello che si ingrandisce passa sopra i vicini
                }
                ForEach(placed.1) { DividerHandle(window: window, divider: $0) }
            }
            // Dividere, chiudere, ingrandire: i pannelli scorrono al loro posto. Trascinare un divisorio segue la mano
            .animation(Motion.move, value: placed.0.map { $0.id })
            .modifier(Entrance())
            .id(sheet.id)
            .coordinateSpace(name: "area")
        }
        .clipped()
    }
}

/// Un foglio che si apre sale di poco e compare. Quello di prima sparisce subito: due fogli di grafici insieme sarebbero troppo.
private struct Entrance: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .onAppear { withAnimation(Motion.move) { shown = true } }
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
        Capsule()
            .fill(hover || dragging ? Theme.accent : .clear)
            .frame(width: row ? 2 : r.width, height: row ? r.height : 2)
            .frame(width: row ? 12 : r.width, height: row ? r.height : 12)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .onTapGesture(count: 2) {                       // doppio clic: a metà
                withAnimation(Motion.move) { window.book.resize(divider.id, to: 0.5) }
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
            .offset(x: row ? r.x + r.width / 2 - 6 : r.x, y: row ? r.y : r.y + r.height / 2 - 6)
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
        .onHover { hover.on = $0 }
        .overlay { if let drop { DropHint(edge: drop) } }
        .deskCard(window.active == pane.id ? Theme.accent.opacity(0.65) : Color.white.opacity(0.07))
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
            Rectangle().fill(Theme.accent.opacity(0.28)).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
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
                empty(vm.session == nil ? "Open a session with ⌘O." : vm.isLoading ? vm.status : "Choose a driver in the sidebar.")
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
        case .spinta: PowerPane(vm: vm, cmp: cmp)
        default: ScrollView { table(cmp) }
        }
    }

    @ViewBuilder
    private func table(_ cmp: Comparison) -> some View {
        switch pane.kind {
        case .valori: CursorTable(cmp: cmp, cursor: vm.cursor, width: size.width)
        case .confronto: StatsPane(cmp: cmp, focus: vm.focus, width: size.width)
        case .curve: CornersPane(cmp: cmp, cursor: vm.cursor, focus: vm.focus, width: size.width)
        case .energia: EnergyPane(cmp: cmp, year: vm.comparedYear, cursor: vm.cursor, focus: vm.focus, width: size.width)
        case .sintesi: SummaryPane(cmp: cmp, cursor: vm.cursor, focus: vm.focus, width: size.width)
        default: EmptyView()
        }
    }

    @ViewBuilder
    private var session: some View {
        switch pane.kind {
        case .giri:
            if vm.selected.isEmpty { empty("Choose a driver in the sidebar.") } else { LapTable(vm: vm) }
        case .andamento: LapTimesPlot(vm: vm)
        case .distacchi:
            if vm.gaps.isEmpty { empty(noGaps) } else { GapsPlot(vm: vm, fromReference: pane.x == "rif") }
        case .qualifica: QualiPane(vm: vm, width: size.width).task(id: vm.epoch) { await vm.load(.qualifica) }
        case .passo: PacePane(vm: vm, width: size.width).task(id: vm.epoch) { await vm.load(.passo) }
        case .aero: AeroPane(vm: vm, size: size).task(id: vm.epoch) { await vm.load(.aero) }
        case .contesto: ContextPane(vm: vm, size: size).task(id: vm.epoch) { await vm.load(.contesto) }
        case .settori: SectorPane(vm: vm, size: size).task(id: vm.epoch) { await vm.load(.qualifica) }
        case .ritmo: RacePacePane(vm: vm, size: size, options: options)
        case .gomme: TyrePane(vm: vm, size: size, options: options)
        case .soste: StopsPane(vm: vm, size: size, options: options)
        case .velocita: SpeedPane(vm: vm, size: size, options: options)
        case .previsione: ForecastPane(vm: vm, width: size.width)
        default: EmptyView()
        }
    }

    private var options: PaneOptions {
        let id: Int = pane.id
        return PaneOptions(on: pane.channels) { new in window.change(id) { $0.channels = new } }
    }

    @ViewBuilder
    private var replay: some View {
        switch pane.kind {
        case .classifica: StandingsPane(window: window, replay: window.replay)
        case .auto: RaceMapPane(window: window, replay: window.replay)
        case .cerchio: CirclePane(window: window, replay: window.replay)
        case .cronaca: ChroniclePane(window: window, replay: window.replay)
        case .telemetria: CarPane(window: window, replay: window.replay)
        default: EmptyView()
        }
    }

    private var noGaps: String {
        if vm.session == nil { return "Open a session with ⌘O." }
        return vm.isRace ? "Gaps not available yet." : "Races and sprints only: open a race with ⌘O."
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

/// Le caselle accese in un pannello: si salvano con il foglio e valgono anche per l'immagine condivisa.
struct PaneOptions {
    let on: [String]
    let set: ([String]) -> Void

    func has(_ o: String) -> Bool { on.contains(o) }

    /// Accende `o` togliendo `off`, le scelte che esclude.
    func pick(_ o: String?, off: [String]) { set(on.filter { !off.contains($0) && $0 != o } + (o.map { [$0] } ?? [])) }

    func binding(_ o: String) -> Binding<Bool> {
        Binding(get: { on.contains(o) }, set: { v in set(on.filter { $0 != o } + (v ? [o] : [])) })
    }
}
