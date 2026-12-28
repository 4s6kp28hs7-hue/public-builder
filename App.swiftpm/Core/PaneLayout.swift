import Foundation

// MARK: - Fogli e pannelli: come si divide la finestra
// Un foglio è un albero: ogni ramo divide lo spazio in due, ogni foglia è un pannello.
// Qui solo la struttura e la geometria; il contenuto dei pannelli sta nelle viste.

enum PaneKind: String, Codable, CaseIterable {
    case tracce, mappa, valori, dispersione, istogramma
    case giri, andamento, distacchi
    case confronto, curve, energia, sintesi
    case qualifica, passo, aero, contesto
    case ritmo, gomme, soste, settori, previsione, spinta, velocita   // strategia: motore di AnalysisLoad
    case classifica, auto, cerchio, cronaca, telemetria         // replay e live
}

struct Pane: Codable, Equatable, Identifiable {
    let id: Int
    var kind: PaneKind
    var channels: [String] = []         // canali di "tracce"; il primo vale per l'istogramma; negli altri, le caselle accese
    var x = ""                          // assi del grafico X/Y
    var y = ""
}

enum PaneAxis: String, Codable { case row, column }        // affiancati, uno sopra l'altro

enum PaneEdge { case left, right, top, bottom, center }

indirect enum PaneNode: Codable, Equatable {
    case pane(Pane)
    case split(id: Int, axis: PaneAxis, fraction: Double, first: PaneNode, second: PaneNode)

    var panes: [Pane] {
        switch self {
        case .pane(let p): return [p]
        case .split(_, _, _, let a, let b): return a.panes + b.panes
        }
    }
}

struct PaneRect: Equatable {
    var x: Double, y: Double, width: Double, height: Double
}

struct PlacedPane: Equatable, Identifiable {
    let pane: Pane
    let rect: PaneRect
    var id: Int { pane.id }
}

struct PlacedDivider: Equatable, Identifiable {
    let id: Int
    let axis: PaneAxis
    let rect: PaneRect                  // la linea tra i due
    let parent: PaneRect                // lo spazio che divide
}

extension PaneNode {
    static let minSize = 90.0           // pt: sotto, un pannello non si legge

    /// Sostituisce il pannello `id` con ciò che restituisce `change`.
    func replacing(_ id: Int, _ change: (Pane) -> PaneNode) -> PaneNode {
        switch self {
        case .pane(let p): return p.id == id ? change(p) : self
        case .split(let s, let axis, let f, let a, let b):
            return .split(id: s, axis: axis, fraction: f, first: a.replacing(id, change), second: b.replacing(id, change))
        }
    }

    /// nil se era l'ultimo pannello.
    func removing(_ id: Int) -> PaneNode? {
        switch self {
        case .pane(let p): return p.id == id ? nil : self
        case .split(let s, let axis, let f, let a, let b):
            guard let first = a.removing(id) else { return b }
            guard let second = b.removing(id) else { return first }
            return .split(id: s, axis: axis, fraction: f, first: first, second: second)
        }
    }

    func resizing(_ split: Int, to fraction: Double) -> PaneNode {
        guard case .split(let s, let axis, let f, let a, let b) = self else { return self }
        return .split(id: s, axis: axis, fraction: s == split ? min(max(fraction, 0.05), 0.95) : f,
                      first: a.resizing(split, to: fraction), second: b.resizing(split, to: fraction))
    }

    /// `gap`: lo spazio tra due pannelli, che è anche la maniglia per ridimensionarli.
    func place(in r: PaneRect, gap: Double = 1) -> (panes: [PlacedPane], dividers: [PlacedDivider]) {
        switch self {
        case .pane(let p): return ([PlacedPane(pane: p, rect: r)], [])
        case .split(let id, let axis, let f, let a, let b):
            let total = axis == .row ? r.width : r.height
            // Se lo spazio non basta per due minimi si divide a metà
            let cut = total < 2 * Self.minSize ? total / 2 : min(max(total * f, Self.minSize), total - Self.minSize)
            var ra = r, rb = r, line = r
            if axis == .row {
                ra.width = max(cut - gap / 2, 0)
                rb.x = r.x + cut + gap / 2
                rb.width = max(total - cut - gap / 2, 0)
                line.x = r.x + cut - gap / 2
                line.width = gap
            } else {
                ra.height = max(cut - gap / 2, 0)
                rb.y = r.y + cut + gap / 2
                rb.height = max(total - cut - gap / 2, 0)
                line.y = r.y + cut - gap / 2
                line.height = gap
            }
            let pa = a.place(in: ra, gap: gap), pb = b.place(in: rb, gap: gap)
            return (pa.panes + pb.panes, [PlacedDivider(id: id, axis: axis, rect: line, parent: r)] + pa.dividers + pb.dividers)
        }
    }

    /// Dove cade un pannello trascinato: vicino a un bordo divide, al centro scambia.
    static func edge(x: Double, y: Double, width: Double, height: Double) -> PaneEdge {
        guard width > 0, height > 0 else { return .center }
        let u = x / width, v = y / height
        let near = min(u, 1 - u, v, 1 - v)
        if near > 0.28 { return .center }
        if near == u { return .left }
        if near == 1 - u { return .right }
        return near == v ? .top : .bottom
    }
}

struct Sheet: Codable, Equatable, Identifiable {
    let id: Int
    var name: String
    var root: PaneNode
    var mode: WorkMode

    init(id: Int, name: String, root: PaneNode, mode: WorkMode? = nil) {
        self.id = id
        self.name = name
        self.root = root
        self.mode = mode ?? WorkMode.of(root.panes.map { $0.kind })
    }

    /// Nei fogli salvati prima della build 27 il modo non c'è: lo dicono i pannelli.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(Int.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  root: try c.decode(PaneNode.self, forKey: .root), mode: (try? c.decodeIfPresent(WorkMode.self, forKey: .mode)) ?? nil)
    }
}

/// Tutti i fogli di una finestra. Si salva così com'è.
struct Workbook: Codable, Equatable {
    private(set) var sheets: [Sheet]
    private(set) var current: Int               // id del foglio
    private var next: Int                       // prossimo id, mai riusato
    private var language = "en"                 // dei nomi di serie: manca nei file di quando l'app era in italiano
    private var edition: Int? = Workbook.lastEdition   // dei fogli di partenza: chi non li ha cambiati riceve i nuovi
    static let lastEdition = 3

    var sheet: Sheet { sheets.first { $0.id == current } ?? sheets[0] }

    mutating func select(_ id: Int) {
        if sheets.contains(where: { $0.id == id }) { current = id }
    }

    /// Mette i pannelli in un foglio nuovo: uno, due affiancati, tre o quattro con il primo più grande.
    @discardableResult
    mutating func addSheet(_ name: String, _ contents: [Pane], mode: WorkMode? = nil, select: Bool = true) -> Int {
        let list = (contents.isEmpty ? [Pane(id: 0, kind: .tracce)] : contents).map { fresh($0) }
        var root = PaneNode.pane(list[0])
        if list.count > 1 {
            var side = PaneNode.pane(list[list.count - 1])
            for (i, p) in list[1..<(list.count - 1)].reversed().enumerated() {
                side = .split(id: newID(), axis: .column, fraction: 1 / Double(i + 2), first: .pane(p), second: side)
            }
            root = .split(id: newID(), axis: .row, fraction: 0.64, first: root, second: side)
        }
        return addSheet(name, root: root, mode: mode, select: select)
    }

    @discardableResult
    private mutating func addSheet(_ name: String, root: PaneNode, mode: WorkMode? = nil, select: Bool) -> Int {
        let s = Sheet(id: newID(), name: name, root: root, mode: mode)
        sheets.append(s)
        if select { current = s.id }
        return s.id
    }

    mutating func rename(_ id: Int, _ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = sheets.firstIndex(where: { $0.id == id }) else { return }
        sheets[i].name = clean
    }

    mutating func setMode(_ id: Int, _ mode: WorkMode) {
        if let i = sheets.firstIndex(where: { $0.id == id }) { sheets[i].mode = mode }
    }

    /// I fogli che si vedono in un modo: i suoi, poi quelli che valgono sempre.
    func sheets(in mode: WorkMode) -> [Sheet] { sheets.filter { $0.mode == mode } + sheets.filter { $0.mode == .any } }

    /// L'ultimo foglio non si chiude. Al suo posto si apre il vicino dello stesso modo, se c'è.
    mutating func closeSheet(_ id: Int, in shown: WorkMode? = nil) {
        guard sheets.count > 1, let i = sheets.firstIndex(where: { $0.id == id }) else { return }
        let own = sheets.remove(at: i).mode
        let mode = own == .any ? shown ?? own : own             // un foglio di tutti i modi lascia in quello che si guardava
        guard current == id else { return }
        let next = sheets[i...].first { $0.mode == mode } ?? sheets[..<i].last { $0.mode == mode } ?? sheets[min(i, sheets.count - 1)]
        current = next.id
    }

    mutating func duplicate(_ id: Int) {
        guard let s = sheets.first(where: { $0.id == id }) else { return }
        addSheet(s.name + " copy", root: renumber(s.root), mode: s.mode, select: true)
    }

    // MARK: Pannelli del foglio aperto

    /// Divide il pannello e restituisce l'id di quello nuovo.
    @discardableResult
    mutating func split(_ pane: Int, _ axis: PaneAxis, with new: Pane) -> Int? {
        guard sheet.root.panes.contains(where: { $0.id == pane }) else { return nil }
        let added = fresh(new)
        let s = newID()
        edit { $0.replacing(pane) { .split(id: s, axis: axis, fraction: 0.5, first: .pane($0), second: .pane(added)) } }
        return added.id
    }

    mutating func close(_ pane: Int) { edit { $0.removing(pane) ?? $0 } }

    mutating func update(_ pane: Int, _ change: (inout Pane) -> Void) {
        edit { root in
            root.replacing(pane) { p in
                var q = p
                change(&q)
                return .pane(q)
            }
        }
    }

    mutating func resize(_ split: Int, to fraction: Double) { edit { $0.resizing(split, to: fraction) } }

    mutating func move(_ pane: Int, to target: Int, _ edge: PaneEdge) {
        let list = sheet.root.panes
        guard pane != target, let p = list.first(where: { $0.id == pane }), let t = list.first(where: { $0.id == target }) else { return }
        if edge == .center {
            let hole = Pane(id: -1, kind: .tracce)
            edit { $0.replacing(pane) { _ in .pane(hole) }.replacing(target) { _ in .pane(p) }.replacing(-1) { _ in .pane(t) } }
            return
        }
        let s = newID()
        let axis: PaneAxis = edge == .left || edge == .right ? .row : .column
        let before = edge == .left || edge == .top
        edit { root in
            (root.removing(pane) ?? root).replacing(target) { q in
                .split(id: s, axis: axis, fraction: 0.5, first: .pane(before ? p : q), second: .pane(before ? q : p))
            }
        }
    }

    private mutating func edit(_ change: (PaneNode) -> PaneNode) {
        guard let i = sheets.firstIndex(where: { $0.id == sheet.id }) else { return }
        sheets[i].root = change(sheets[i].root)
    }

    private mutating func newID() -> Int {
        next += 1
        return next
    }

    private mutating func fresh(_ p: Pane) -> Pane {
        Pane(id: newID(), kind: p.kind, channels: p.channels, x: p.x, y: p.y)
    }

    private mutating func renumber(_ n: PaneNode) -> PaneNode {
        switch n {
        case .pane(let p): return .pane(fresh(p))
        case .split(_, let axis, let f, let a, let b):
            let first = renumber(a), second = renumber(b)
            return .split(id: newID(), axis: axis, fraction: f, first: first, second: second)
        }
    }

    // MARK: Fogli di partenza

    static let standard: Workbook = {
        func p(_ k: PaneKind, _ ch: [String] = [], x: String = "", y: String = "") -> PaneNode {
            .pane(Pane(id: 0, kind: k, channels: ch, x: x, y: y))
        }
        func row(_ f: Double, _ a: PaneNode, _ b: PaneNode) -> PaneNode { .split(id: 0, axis: .row, fraction: f, first: a, second: b) }
        func col(_ f: Double, _ a: PaneNode, _ b: PaneNode) -> PaneNode { .split(id: 0, axis: .column, fraction: f, first: a, second: b) }
        let main = ["speed", "delta", "throttle", "brake", "gear"]
        var w = Workbook(sheets: [], current: 0, next: 0)
        let list: [(String, PaneNode)] = [
            ("Lap", row(0.7, col(0.72, p(.tracce, main), p(.giri)), col(0.45, p(.mappa), col(0.42, p(.valori), p(.curve))))),
            ("Driving", row(0.55, col(0.62, p(.tracce, ["speed", "accel", "throttle"]), p(.confronto)),
                          col(0.5, p(.dispersione, x: "speed", y: "accel"), p(.istogramma, ["throttle"])))),
            ("Energy", col(0.62, p(.tracce, ["speed", "throttle", "rpm", "gear"]), row(0.5, p(.energia), p(.spinta)))),
            ("Gaps and pace", row(0.6, col(0.55, p(.distacchi), p(.andamento)), col(0.6, p(.ritmo, ["clear", "stops"]), p(.passo)))),
            ("Strategy", row(0.58, col(0.58, p(.ritmo, ["clear", "stops"]), p(.soste)), col(0.66, p(.gomme), p(.passo)))),
            ("Best laps", row(0.6, p(.qualifica), col(0.5, p(.settori), p(.sintesi)))),
            ("Setup", row(0.5, p(.aero), p(.velocita))),
            ("Session", p(.contesto)),
            ("Replay", row(0.46, col(0.74, p(.classifica), p(.cronaca)), col(0.45, p(.auto), row(0.46, p(.telemetria), p(.cerchio))))),
        ]
        for (name, root) in list { w.addSheet(name, root: w.renumber(root), select: false) }
        w.current = w.sheets[0].id
        return w
    }()
}

// MARK: - Fogli salvati quando l'app era in italiano

extension Workbook {
    /// I nomi che dava l'app si leggono in inglese, una volta sola: dopo il primo salvataggio un foglio chiamato
    /// "Gara" è una scelta dell'utente e resta così.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sheets: try c.decode([Sheet].self, forKey: .sheets), current: try c.decode(Int.self, forKey: .current),
                  next: try c.decode(Int.self, forKey: .next))
        if try c.decodeIfPresent(String.self, forKey: .language) == nil {
            for i in sheets.indices { sheets[i].name = Self.english(sheets[i].name) }
        }
        renewSheets(from: try c.decodeIfPresent(Int.self, forKey: .edition) ?? 1)
    }

    /// Edizione 2: "Pace and degradation" era un doppione e la previsione di gara non dipendeva dalla pista. Si rifanno solo
    /// Race e Strategy, e solo se hanno ancora i pannelli di serie: un foglio cambiato dall'utente non si tocca.
    /// Edizione 3: i nomi non ripetono quello del modo, e nel replay il cerchio ha più posto.
    private mutating func renewSheets(from edition: Int) {
        guard edition < 3 else { return }
        var old: [String: [[PaneKind]]] = ["Replay": [[.classifica, .auto, .telemetria, .cerchio, .cronaca], [.classifica, .auto, .cerchio, .cronaca]]]
        if edition < 2 {
            old["Race"] = [[.distacchi, .andamento, .passo]]
            old["Strategy"] = [[.ritmo, .soste, .gomme, .previsione]]
        }
        let names = ["Race": "Gaps and pace", "Qualifying": "Best laps"]
        for i in sheets.indices {
            let name = names[sheets[i].name] ?? sheets[i].name
            guard let new = Self.standard.sheets.first(where: { $0.name == name }) else { continue }
            if old[sheets[i].name]?.contains(sheets[i].root.panes.map { $0.kind }) == true { sheets[i].root = renumber(new.root) }
            if sheets[i].root.panes.map({ $0.kind }) == new.root.panes.map({ $0.kind }) { sheets[i].name = name }
        }
    }

    /// Fogli di partenza, disposizioni pronte (PaneMenus) e pannelli aperti in un foglio loro (PaneKind.title).
    private static let oldNames = [
        "Giro": "Lap", "Guida": "Driving", "Energia": "Energy", "Gara": "Race", "Qualifica": "Qualifying", "Assetto": "Setup", "Sessione": "Session",
        "Tracce e pista": "Traces and track map", "Quattro parti": "Four panels",
        "Tracce": "Traces", "Pista": "Track map", "Valori al cursore": "Cursor values", "Grafico X/Y": "X/Y plot", "Distribuzione": "Distribution",
        "Tabella dei giri": "Lap table", "Tempi sul giro": "Lap times", "Distacchi in gara": "Race gaps", "Confronto": "Comparison",
        "Curve": "Corners", "Sintesi": "Summary", "Passo e degrado": "Pace and degradation", "Aerodinamica": "Aero balance",
        "Meteo e direzione gara": "Weather and race control", "Classifica dal vivo": "Live timing", "Auto in pista": "Cars on track",
        "Mappa dei distacchi": "Gap circle", "Cronaca": "Event log", "Analisi": "Analysis",
    ]

    /// Solo il nome esatto: dato dall'app, "Foglio 3", oppure la copia di uno di questi.
    private static func english(_ name: String) -> String {
        if let n = oldNames[name] { return n }
        if name.hasPrefix("Foglio "), Int(name.dropFirst(7)) != nil { return "Sheet " + name.dropFirst(7) }
        guard name.hasSuffix(" copia") else { return name }
        let base = String(name.dropLast(6)), new = english(base)
        return new == base ? name : new + " copy"
    }
}
