import SwiftUI
import Combine

// MARK: - Azioni sui pannelli: le stesse voci dal pulsante, dal clic destro e dai fogli

extension WindowState {
    func pane(_ id: Int) -> Pane? { book.sheet.root.panes.first { $0.id == id } }

    func change(_ id: Int, _ edit: @escaping (inout Pane) -> Void) { self.edit { $0.update(id, edit) } }

    func replace(_ id: Int, with kind: PaneKind) {
        change(id) { p in
            p.kind = kind
            p.x = ""
            p.y = ""
            p.channels = []
            p.prepare()
        }
    }

    // MARK: Fogli

    /// Porta il pannello in un foglio suo; con `copy` lo lascia anche dov'è.
    func detach(_ id: Int, copy: Bool) {
        guard let p = pane(id), copy || book.sheet.root.panes.count > 1 else { return }
        maximised = nil
        active = nil
        edit { b in
            if !copy { b.close(id) }
            b.addSheet(p.kind.title, [p])
        }
    }

    /// Un foglio nuovo con una disposizione già fatta.
    func addLayout(_ name: String, _ root: PaneNode) {
        guard let first = root.panes.first else { return }
        maximised = nil
        active = nil
        edit { b in
            b.addSheet(name, [first])
            guard let id = b.sheet.root.panes.first?.id else { return }
            Self.build(root, at: id, in: &b)
        }
    }

    private static func build(_ node: PaneNode, at id: Int, in b: inout Workbook) {
        guard case .split(_, let axis, let fraction, let a, let c) = node, let first = c.panes.first,
              let new = b.split(id, axis, with: first) else { return }
        if let s = b.sheet.root.divider(between: id, and: new) { b.resize(s, to: fraction) }
        build(a, at: id, in: &b)
        build(c, at: new, in: &b)
    }

    static let layouts: [(name: String, root: PaneNode)] = {
        func p(_ k: PaneKind) -> PaneNode { .pane(Pane.new(k)) }
        func split(_ axis: PaneAxis, _ f: Double, _ a: PaneNode, _ b: PaneNode) -> PaneNode { .split(id: 0, axis: axis, fraction: f, first: a, second: b) }
        var out: [(name: String, root: PaneNode)] = Workbook.standard.sheets.map { ($0.name, $0.root) }
        if !out.contains(where: { $0.name == "Replay" }) {
            out.append(("Replay", split(.row, 0.42, p(.classifica), split(.column, 0.42, p(.auto), split(.column, 0.5, p(.telemetria), split(.row, 0.5, p(.cerchio), p(.cronaca)))))))
        }
        out.append(("Traces and track map", split(.row, 0.68, p(.tracce), split(.column, 0.55, p(.mappa), p(.valori)))))
        out.append(("Four panels", split(.row, 0.5, split(.column, 0.5, p(.tracce), p(.andamento)), split(.column, 0.5, p(.mappa), p(.giri)))))
        return out
    }()

    func sheetItems() -> [DeskItem] {
        [DeskItem("New sheet", detail: "⌘T", icon: "plus") { self.newSheet() }, .separator]
            + Self.layoutGroups.flatMap { title, names -> [DeskItem] in
                [.title(title)] + Self.layouts.filter { names.contains($0.name) }.map { l in
                    DeskItem(l.name, icon: "rectangle.split.3x1") { self.addLayout(l.name, l.root) }
                }
            }
    }

    private static let layoutGroups: [(String, [String])] = [
        ("Single laps", ["Lap", "Driving", "Energy", "Traces and track map"]), ("Qualifying: one-lap pace", ["Qualifying", "Setup"]),
        ("Race and long runs", ["Race", "Strategy"]), ("Any session", ["Session", "Replay", "Four panels"]),
    ]

    // MARK: Voci di un pannello

    func kindItems(_ current: PaneKind?, _ pick: @escaping (PaneKind) -> Void) -> [DeskItem] {
        var out: [DeskItem] = []
        for (name, kinds) in PaneKind.groups {
            out.append(.title(name))
            for k in kinds { out.append(DeskItem(k.title, detail: k.raceOnly && !vm.isRace ? "races only" : "", checked: k == current) { pick(k) }) }
        }
        return out
    }

    func splitItems(_ id: Int) -> [DeskItem] {
        [DeskItem("Split right", detail: "⌘D", icon: "rectangle.split.2x1") { self.split(id, .row) },
         DeskItem("Split down", detail: "⇧⌘D", icon: "rectangle.split.1x2") { self.split(id, .column) },
         .separator,
         .submenu("Split right with", icon: "arrow.right", kindItems(nil) { self.split(id, .row, $0) }),
         .submenu("Split down with", icon: "arrow.down", kindItems(nil) { self.split(id, .column, $0) })]
    }

    /// Le scelte proprie del pannello, per la barra e per il menu nei pannelli stretti.
    func optionItems(_ id: Int) -> [DeskItem] {
        guard let p = pane(id) else { return [] }
        switch p.kind {
        case .tracce:
            return PlotLane.all.map { lane in
                DeskItem(lane.title, checked: p.channels.contains(lane.id), stays: true) { self.toggleLane(id, lane.id) }
            }
        case .istogramma: return channelItems(p.channels.first ?? "") { c in self.change(id) { $0.channels = [c] } }
        case .distacchi:
            return [DeskItem("To the leader on track", checked: p.x != "rif") { self.change(id) { $0.x = "" } },
                    DeskItem("To the reference driver", checked: p.x == "rif") { self.change(id) { $0.x = "rif" } }]
        default: return []
        }
    }

    func toggleLane(_ id: Int, _ lane: String) {
        change(id) { p in
            if p.channels.contains(lane) { p.channels.removeAll { $0 == lane } } else { p.channels.append(lane) }
        }
    }

    func channelItems(_ value: String, _ pick: @escaping (String) -> Void) -> [DeskItem] {
        Channel.allCases.map { c in DeskItem(c.title, detail: c.unit, checked: c.rawValue == value) { pick(c.rawValue) } }
    }

    func axisItems(_ id: Int, vertical: Bool) -> [DeskItem] {
        guard let p = pane(id) else { return [] }
        return channelItems(vertical ? p.y : p.x) { c in self.change(id) { if vertical { $0.y = c } else { $0.x = c } } }
    }

    private func optionMenus(_ p: Pane) -> [DeskItem] {
        switch p.kind {
        case .tracce, .istogramma: return [.submenu(p.kind == .tracce ? "Channels" : "Channel", icon: "slider.horizontal.3", optionItems(p.id))]
        case .distacchi: return [.submenu("Gaps", icon: "slider.horizontal.3", optionItems(p.id))]
        case .dispersione:
            return [.submenu("Horizontal axis", icon: "arrow.left.and.right", axisItems(p.id, vertical: false)),
                    .submenu("Vertical axis", icon: "arrow.up.and.down", axisItems(p.id, vertical: true))]
        default: return []
        }
    }

    /// Tutto ciò che si può fare con un pannello: clic destro sull'intestazione e pulsante "Altro".
    func paneItems(_ id: Int, at rect: @escaping () -> CGRect) -> [DeskItem] {
        guard let p = pane(id) else { return [] }
        let alone: Bool = book.sheet.root.panes.count < 2
        let ready: Bool = hasData(p)
        var out: [DeskItem] = [.title(p.kind.title)]
        if assistant.isConnected { out.append(DeskItem("Ask the engineer", icon: "sparkles", enabled: ready && !assistant.busy) { self.askEngineer(p) }) }
        out.append(DeskItem("Share image…", icon: "square.and.arrow.up", enabled: ready) { self.share(p) })
        out.append(DeskItem("What it shows", icon: "questionmark.circle") { self.desk.explain(p.kind, at: rect()) })
        out.append(.separator)
        out += optionMenus(p)
        out.append(.submenu("Replace with", icon: "arrow.triangle.2.circlepath", kindItems(p.kind) { self.replace(id, with: $0) }))
        out.append(.separator)
        out += splitItems(id)
        out.append(.separator)
        out.append(DeskItem("Move to a new sheet", icon: "arrow.up.forward.square", enabled: !alone) { self.detach(id, copy: false) })
        out.append(DeskItem("Duplicate to a new sheet", icon: "plus.square.on.square") { self.detach(id, copy: true) })
        out.append(.separator)
        out.append(DeskItem(maximised == id ? "Restore" : "Maximise", detail: "⇧⌘↩\u{FE0E}", icon: "arrow.up.left.and.arrow.down.right") { self.toggleMaximised(id) })
        out.append(DeskItem("Close", detail: "⌃⌘W", icon: "xmark", enabled: !alone, destructive: true) { self.close(id) })
        return out
    }

    // MARK: Dati e ingegnere

    /// Il blocco spoiler copre questo pannello, se non si è già chiesto di mostrarlo lo stesso.
    func covers(_ p: Pane, _ hidden: Bool) -> Bool { hidden && p.kind.revealsResults && !revealed.contains(p.id) }

    /// Il pannello ha qualcosa da mostrare, e il blocco spoiler non lo copre.
    func hasData(_ p: Pane) -> Bool {
        let k: PaneKind = p.kind
        if covers(p, replay.hidesResults) { return false }
        if k.needsComparison { return vm.comparison != nil }
        switch k {
        case .giri: return !vm.selected.isEmpty
        case .andamento: return !vm.lapsBy.isEmpty
        case .distacchi: return !vm.gaps.isEmpty
        case .qualifica: return vm.qualiResult?.rows.isEmpty == false
        case .passo: return vm.paceResult?.drivers.isEmpty == false
        case .aero: return (vm.aeroResult?.points.count ?? 0) > 1
        case .contesto: return vm.contextData != nil
        case .settori: return vm.qualiResult?.rows.isEmpty == false
        case .velocita where p.channels.contains("top"):
            return vm.session.map { TopSpeedStore.shared.ready[$0.session_key] != nil } ?? false
        case .ritmo, .gomme, .velocita: return vm.session.map { AnalysisStore.shared.ready[$0.session_key] != nil } ?? false
        case .soste: return vm.isRace && vm.session.map { AnalysisStore.shared.ready[$0.session_key]?.costs.isEmpty == false } ?? false
        case .previsione: return ForecastModel.shared.report(vm.session) != nil
        default: return replay.active
        }
    }

    /// L'ingegnere spiega il pannello. Per il replay riceve solo ciò che è successo fino a quell'istante.
    func askEngineer(_ p: Pane) {
        guard hasData(p) else { return }
        assistant.explain(pane: p.kind, snapshot: p.kind.revealsResults ? nil : p.kind == .telemetria ? replay.carBrief + "\n" + replay.brief : replay.brief)
    }
}

extension PaneKind {
    /// Tutto tranne i pannelli del replay nasce dalla sessione finita: anche un giro a confronto dice com'è andata.
    var revealsResults: Bool {
        switch self {
        case .classifica, .auto, .cerchio, .cronaca, .telemetria: return false
        default: return true
        }
    }
}

extension PaneNode {
    /// Il divisorio che ha questi due pannelli direttamente ai lati.
    func divider(between a: Int, and b: Int) -> Int? {
        guard case .split(let id, _, _, let first, let second) = self else { return nil }
        if case .pane(let p) = first, case .pane(let q) = second, p.id == a, q.id == b { return id }
        return first.divider(between: a, and: b) ?? second.divider(between: a, and: b)
    }
}

// MARK: - Blocco spoiler

/// Dice al contenuto se coprire i risultati. Ascolta solo fase e blocco, non l'orologio: il replay pubblica cinque
/// volte al secondo e non deve ridisegnare navigatore e tabelle.
struct SpoilerWatch<Content: View>: View {
    let replay: ReplayModel
    let content: (Bool) -> Content
    @State private var covered: Bool

    init(replay: ReplayModel, @ViewBuilder content: @escaping (Bool) -> Content) {
        self.replay = replay
        self.content = content
        _covered = State(initialValue: replay.hidesResults)
    }

    var body: some View {
        content(covered)
            .onReceive(replay.$phase.combineLatest(replay.$spoilerGuard, replay.$live.map { $0?.following == true }.removeDuplicates())) { phase, locked, follows in
                let now: Bool = locked && !follows && (phase == .active || phase == .loading)
                if now != covered { covered = now }
            }
    }
}

struct SpoilerNote: View {
    let show: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Text("Hidden by the spoiler block: this data is from the finished session.").foregroundStyle(Theme.dim)
            Button("Show anyway", action: show)
                .buttonStyle(BarButtonStyle(on: true))
                .accessibilityIdentifier("spoiler.show")
        }
        .font(Theme.body)
        .multilineTextAlignment(.center)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
