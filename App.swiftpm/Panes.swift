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
        }
    }

    static let groups: [(String, [PaneKind])] = [
        ("Giro", [.tracce, .mappa, .valori, .dispersione, .istogramma]),
        ("Analisi", [.confronto, .curve, .energia, .sintesi]),
        ("Giri", [.giri, .andamento, .distacchi]),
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

    var body: some View {
        VStack(spacing: 0) {
            header
            HLine()
            PaneContent(window: window, vm: vm, pane: pane, width: size.width)
                .frame(width: size.width, height: max(size.height - Theme.row - 1, 0), alignment: .topLeading)
                .clipped()
        }
        .background(Theme.panel)
        .overlay { if let drop { DropHint(edge: drop) } }
        .overlay { if window.active == pane.id { Rectangle().strokeBorder(Color.accentColor.opacity(0.6)).allowsHitTesting(false) } }
        .simultaneousGesture(TapGesture().onEnded { if window.active != pane.id { window.active = pane.id } })
        .onDrop(of: [UTType.text], delegate: PaneDrop(window: window, pane: pane.id, size: size, edge: $drop))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pane.\(pane.kind.rawValue)")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(PaneKind.groups, id: \.0) { name, kinds in
                    Section(name) {
                        ForEach(kinds, id: \.self) { k in
                            Button { set(k) } label: {
                                if k == pane.kind { Label(k.title, systemImage: "checkmark") } else { Text(k.title) }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(pane.kind.title).fontWeight(.semibold).foregroundStyle(Color.primary)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .fixedSize()
                .contentShape(Rectangle())
            }
            options
            // La parte vuota dell'intestazione è la maniglia per spostare il pannello
            Color.clear
                .contentShape(Rectangle())
                .onDrag {
                    window.dragging = pane.id
                    return NSItemProvider(object: pane.kind.title as NSString)
                }
                .accessibilityHidden(true)
            if size.width > 230 {
                button("rectangle.split.2x1", "Dividi a destra") { window.split(pane.id, .row) }
                button("rectangle.split.1x2", "Dividi in basso") { window.split(pane.id, .column) }
            }
            button(window.maximised == pane.id ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", "Ingrandisci") {
                window.toggleMaximised(pane.id)
            }
            button("xmark", "Chiudi") { window.close(pane.id) }
                .disabled(window.book.sheet.root.panes.count < 2)
        }
        .font(Theme.small)
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .frame(width: size.width, height: Theme.row, alignment: .leading)
        .clipped()
        .background(Theme.header)
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 9)).foregroundStyle(.secondary).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private func set(_ k: PaneKind) {
        window.edit {
            $0.update(pane.id) { p in
                p.kind = k
                p.prepare()
            }
        }
    }

    // MARK: Scelte proprie di ogni pannello

    @ViewBuilder
    private var options: some View {
        switch pane.kind {
        case .tracce:
            Menu {
                ForEach(PlotLane.all, id: \.id) { lane in
                    Toggle(lane.title, isOn: Binding(get: { pane.channels.contains(lane.id) }, set: { on in
                        window.edit {
                            $0.update(pane.id) { p in
                                p.channels.removeAll { $0 == lane.id }
                                if on { p.channels.append(lane.id) }
                            }
                        }
                    }))
                }
            } label: { MenuLabel("Canali") }
            .menuActionDismissBehavior(.disabled)
        case .dispersione:
            channel("X", pane.x) { c in window.edit { $0.update(pane.id) { $0.x = c } } }
            channel("Y", pane.y) { c in window.edit { $0.update(pane.id) { $0.y = c } } }
        case .istogramma:
            channel("", pane.channels.first ?? "") { c in window.edit { $0.update(pane.id) { $0.channels = [c] } } }
        case .distacchi:
            Menu {
                Picker("Rispetto a", selection: Binding(get: { pane.x }, set: { v in window.edit { $0.update(pane.id) { $0.x = v } } })) {
                    Text("Primo in pista").tag("")
                    Text("Pilota di riferimento").tag("rif")
                }
            } label: { MenuLabel(pane.x == "rif" ? "dal riferimento" : "dal primo") }
        default: EmptyView()
        }
    }

    private func channel(_ name: String, _ value: String, _ pick: @escaping (String) -> Void) -> some View {
        Menu {
            Picker(name, selection: Binding(get: { value }, set: { pick($0) })) {
                ForEach(Channel.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }
        } label: { MenuLabel((name.isEmpty ? "" : name + ": ") + (Channel(rawValue: value)?.title ?? "–")) }
    }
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
    let width: CGFloat
    private var wide: Bool { width > 760 }

    var body: some View {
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
            let lanes = pane.channels.compactMap { PlotLane($0) }.filter { $0 != .delta || cmp.count > 1 }
            TracePlot(vm: vm, cmp: cmp, lanes: lanes.isEmpty ? [.channel(.speed)] : lanes, focus: vm.focus,
                      onPress: { if window.active != pane.id { window.active = pane.id } })
        case .mappa: TrackMap(cmp: cmp, cursor: vm.cursor, focus: vm.focus).background(Theme.plot)
        case .valori: ScrollView([.vertical, .horizontal]) {
                CursorTable(cmp: cmp, cursor: vm.cursor).frame(width: max(width, 270))
            }
        case .dispersione:
            ScatterPlot(cmp: cmp, x: Channel(rawValue: pane.x) ?? .speed, y: Channel(rawValue: pane.y) ?? .accel, cursor: vm.cursor, focus: vm.focus)
        case .istogramma:
            HistogramPlot(cmp: cmp, channel: Channel(rawValue: pane.channels.first ?? "") ?? .speed, focus: vm.focus)
        case .confronto:
            scroll { PairRow(wide: wide) { StatsCard(cmp: cmp) } right: { ZoneStatsCard(cmp: cmp, focus: vm.focus) } }
        case .curve: ScrollView([.vertical, .horizontal]) {
                CornersCard(cmp: cmp, cursor: vm.cursor, focus: vm.focus).padding(6)
                    .frame(width: max(width, 250 + 36 * CGFloat(cmp.count)))
            }
        case .energia: scroll { EnergyCard(cmp: cmp, year: vm.year, cursor: vm.cursor, focus: vm.focus) }
        case .sintesi:
            scroll {
                InsightsCard(cmp: cmp, cursor: vm.cursor, focus: vm.focus)
                PairRow(wide: wide) { ClassCard(cmp: cmp, focus: vm.focus) } right: { ThrottleCard(cmp: cmp) }
            }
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
            if vm.gaps.isEmpty {
                empty(vm.session == nil ? "Apri una sessione con ⌘O." : vm.isRace ? "Distacchi non ancora disponibili." : "Solo per gare e sprint: apri una gara con ⌘O.")
            } else {
                GapsPlot(vm: vm, fromReference: pane.x == "rif")
            }
        case .qualifica: scroll { retry(.qualifica); QualiSection(vm: vm, wide: wide) }.task(id: vm.epoch) { await vm.load(.qualifica) }
        case .passo: scroll { retry(.passo); PaceSection(vm: vm, wide: wide) }.task(id: vm.epoch) { await vm.load(.passo) }
        case .aero: scroll { retry(.aero); AeroSection(vm: vm, wide: wide) }.task(id: vm.epoch) { await vm.load(.aero) }
        case .contesto: scroll { retry(.contesto); ContextSection(vm: vm, wide: wide) }.task(id: vm.epoch) { await vm.load(.contesto) }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func retry(_ p: DataPart) -> some View {
        if vm.partErrors[p] != nil {
            Button("Riprova") { Task { await vm.load(p) } }.buttonStyle(BarButtonStyle(on: true))
        }
    }

    private func scroll<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        ScrollView { VStack(spacing: 6) { content() }.padding(6) }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
