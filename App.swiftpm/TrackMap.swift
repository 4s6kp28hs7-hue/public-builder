import SwiftUI

// MARK: - Mappa pista

enum MapMode: String, CaseIterable, Identifiable {
    case dominance, speed, gear, throttle
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dominance: return "Track dominance"
        case .speed: return "Speed"
        case .gear: return "Gear"
        case .throttle: return "Throttle"
        }
    }
}

struct MapLayout {
    let pts: [CGPoint]
    let conv: (Double, Double) -> CGPoint
    let center: CGPoint
    
    init(cmp: Comparison, size: CGSize) {
        let pad: CGFloat = min(size.width, size.height) < 260 ? 18 : 26
        let room = CGSize(width: max(size.width - 2 * pad, 1), height: max(size.height - 2 * pad, 1))
        let ref = cmp.traces[0]
        let turn: Double = TrackTurn.angle(ref.x, ref.y)
        let fit = Self.box(cmp.traces, turn)
        let scale = Self.scale(fit, room)
        let ox = (size.width - fit.width * scale) / 2
        let oy = (size.height - fit.height * scale) / 2
        let (sn, cs) = (sin(turn), cos(turn))
        let f: (Double, Double) -> CGPoint = { x, y in
            CGPoint(x: ox + (CGFloat(x * cs - y * sn) - fit.minX) * scale,
                    y: oy + (fit.maxY - CGFloat(x * sn + y * cs)) * scale)
        }
        conv = f
        let p = zip(ref.x, ref.y).map { f($0, $1) }
        pts = p
        let cx = p.map { $0.x }.reduce(0, +) / CGFloat(max(p.count, 1))
        let cy = p.map { $0.y }.reduce(0, +) / CGFloat(max(p.count, 1))
        center = CGPoint(x: cx, y: cy)
    }
    
    private static func box(_ traces: [Trace], _ turn: Double) -> CGRect {
        let (sn, cs) = (sin(turn), cos(turn))
        var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
        for t in traces {
            for (x, y) in zip(t.x, t.y) {
                let u = x * cs - y * sn, v = x * sn + y * cs
                x0 = min(x0, u); x1 = max(x1, u)
                y0 = min(y0, v); y1 = max(y1, v)
            }
        }
        guard x0.isFinite, y0.isFinite else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(x: x0, y: y0, width: max(x1 - x0, 1), height: max(y1 - y0, 1))
    }
    
    private static func scale(_ b: CGRect, _ room: CGSize) -> CGFloat {
        min(room.width / b.width, room.height / b.height)
    }
    
    func nearest(_ p: CGPoint, in cmp: Comparison) -> Double {
        var best = 0
        var bestD = CGFloat.infinity
        for (i, q) in pts.enumerated() {
            let d = (q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y)
            if d < bestD { bestD = d; best = i }
        }
        return cmp.grid[best]
    }
    
    /// Posizione dell'etichetta di una curva: spostata verso l'esterno della pista
    func labelPoint(_ i: Int) -> CGPoint {
        guard pts.count > 6 else { return pts[min(i, pts.count - 1)] }
        let a = pts[max(0, i - 3)]
        let b = pts[min(pts.count - 1, i + 3)]
        let p = pts[i]
        var dx = b.x - a.x
        var dy = b.y - a.y
        let len = max((dx * dx + dy * dy).squareRoot(), 0.001)
        dx /= len
        dy /= len
        let n1 = CGPoint(x: p.x - dy * 13, y: p.y + dx * 13)
        let n2 = CGPoint(x: p.x + dy * 13, y: p.y - dx * 13)
        // Il lato con più spazio: verso l'esterno del disegno il numero può finire sopra un altro tratto
        let r1 = room(n1), r2 = room(n2)
        if abs(r1 - r2) > 2 { return r1 > r2 ? n1 : n2 }
        let d1 = hypot(n1.x - center.x, n1.y - center.y)
        let d2 = hypot(n2.x - center.x, n2.y - center.y)
        return d1 >= d2 ? n1 : n2
    }

    /// Quanto è lontana la pista da un punto.
    private func room(_ p: CGPoint) -> CGFloat { pts.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? 0 }
}

/// Livello dei marcatori del cursore: ridisegna solo questo, non la pista.
struct MapCursorLayer: View {
    let cmp: Comparison
    let layout: MapLayout
    @ObservedObject var cursor: CursorModel
    
    var body: some View {
        Canvas { ctx, _ in
            guard let c = cursor.value, layout.pts.count > 2 else { return }
            let i = cmp.index(at: c)
            let tRef = cmp.traces[0].time[i]
            // Ogni pilota nello stesso istante di tempo del primo
            for idx in cmp.traces.indices.reversed() {
                let tr = cmp.traces[idx]
                let j = idx == 0 ? i : cmp.index(at: interp(tr.time, cmp.grid, at: tRef))
                let p = idx == 0 ? layout.pts[i] : layout.conv(tr.x[j], tr.y[j])
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)),
                         with: .color(.white))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)),
                         with: .color(tr.color))
            }
        }
        .allowsHitTesting(false)
    }
}

/// La pista colorata, senza puntatore: la usano il pannello e le immagini da condividere.
struct TrackPainter {
    let cmp: Comparison
    let mode: MapMode
    let trace: Trace
    let range: ClosedRange<Double>?
    let kind: ZoneKind?
    
    func color(at k: Int) -> Color {
        switch mode {
        case .dominance:
            // Il colore dice chi, la forza quanto: pochi millesimi sono dentro l'errore dei dati e quasi si spengono
            let sure: Double = min((cmp.lead.indices.contains(k) ? cmp.lead[k] : 0) / (Tune.minGap / 2), 1)
            return cmp.traces[min(cmp.mini[k], cmp.count - 1)].color.opacity(0.35 + 0.65 * sure)
        case .speed:
            if trace.missing[k] { return Color(white: 0.25) }
            let sp = trace.speed
            let lo = sp.min() ?? 0
            let hi = max(sp.max() ?? 1, lo + 1)
            let t = (sp[k] - lo) / (hi - lo)
            return Color(hue: 0.62 * (1 - t), saturation: 0.85, brightness: 1)
        case .gear:
            if trace.missing[k] { return Color(white: 0.25) }
            let g = max(1, min(8, trace.gear[k]))
            return Color(hue: (g - 1) / 7 * 0.85, saturation: 0.8, brightness: 1)
        case .throttle:
            if trace.missing[k] { return Color(white: 0.25) }
            if trace.brake[k] > 0 { return .red }
            if trace.throttle[k] <= Tune.liftThrottle { return .gray }
            if trace.throttle[k] >= Tune.fullThrottle { return .green }
            return .yellow
        }
    }
    
    func drawTrack(_ ctx: GraphicsContext, _ layout: MapLayout) {
        let pts = layout.pts
        guard pts.count > 2 else { return }
        
        var base = Path()
        base.addLines(pts)
        ctx.stroke(base, with: .color(.white.opacity(0.12)),
                   style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
        
        // Tratto in zoom: alone bianco
        if let r = range {
            let a = cmp.index(at: r.lowerBound)
            let b = cmp.index(at: r.upperBound)
            if b > a {
                var halo = Path()
                halo.addLines(Array(pts[a...b]))
                ctx.stroke(halo, with: .color(.white.opacity(0.35)),
                           style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
            }
        }
        
        // Zone del tipo evidenziato (lente, medie, veloci, rettilinei)
        if let kind {
            for z in cmp.zones(kind) where z.upperBound < pts.count {
                var zp = Path()
                zp.addLines(Array(pts[z.lowerBound...z.upperBound]))
                ctx.stroke(zp, with: .color(kind.color.opacity(0.6)),
                           style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
            }
        }
        
        for k in 0..<(pts.count - 1) {
            var p = Path()
            p.move(to: pts[k])
            p.addLine(to: pts[k + 1])
            ctx.stroke(p, with: .color(color(at: k)),
                       style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        
        for d in cmp.sectorMarks {
            let q = pts[cmp.index(at: d)]
            ctx.fill(Path(ellipseIn: CGRect(x: q.x - 3, y: q.y - 3, width: 6, height: 6)),
                     with: .color(.white))
        }
        
        let s = pts[0]
        ctx.fill(Path(roundedRect: CGRect(x: s.x - 1.5, y: s.y - 6, width: 3, height: 12), cornerRadius: 1),
                 with: .color(.white))
        
        // Numeri delle curve: quelli che si coprirebbero non si scrivono
        var placed: [CGPoint] = []
        for c in cmp.corners where c.index < pts.count {
            let lp = layout.labelPoint(c.index)
            guard !placed.contains(where: { hypot($0.x - lp.x, $0.y - lp.y) < 12 }) else { continue }
            placed.append(lp)
            ctx.draw(Text(c.label).font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.dim), at: lp)
        }
    }
}

struct TrackMap: View {
    let cmp: Comparison
    let cursor: CursorModel
    @ObservedObject var focus: FocusModel
    let mode: MapMode
    let driver: Int                         // indice tra i giri a confronto
    let pickMode: (MapMode) -> Void
    let pickDriver: (Int) -> Void

    static func modes(_ cmp: Comparison) -> [MapMode] { cmp.count > 1 ? MapMode.allCases : [.speed, .gear, .throttle] }

    static func painter(_ cmp: Comparison, _ focus: FocusModel, mode: MapMode, driver: Int) -> TrackPainter {
        let m: MapMode = modes(cmp).contains(mode) ? mode : .speed
        return TrackPainter(cmp: cmp, mode: m, trace: cmp.traces[min(max(driver, 0), cmp.count - 1)], range: focus.range, kind: focus.kind)
    }

    var body: some View {
        let painter: TrackPainter = Self.painter(cmp, focus, mode: mode, driver: driver)
        VStack(spacing: 0) {
            bar(painter)
            if cmp.hasLocation {
                map(painter)
            } else {
                PaneNote(text: "Position data not available for this session.")
                Spacer(minLength: 0)
            }
        }
    }

    private func bar(_ p: TrackPainter) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                DeskMenuButton("map.mode", items: modeItems) { MenuLabel(p.mode.title) }
                if cmp.count > 1 && p.mode != .dominance {
                    DeskMenuButton("map.driver", items: driverItems) { MenuLabel(p.trace.name) }
                }
                TrackLegend(cmp: cmp, mode: p.mode)
            }
            .padding(.horizontal, 4)
            .frame(height: 22)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: 22)
    }

    private func modeItems() -> [DeskItem] {
        Self.modes(cmp).map { m in DeskItem(m.title, checked: m == mode) { pickMode(m) } }
    }

    private func driverItems() -> [DeskItem] {
        cmp.traces.indices.map { i in DeskItem(cmp.traces[i].fullName, detail: "L\(cmp.traces[i].lapNumber)", checked: i == driver) { pickDriver(i) } }
    }

    private func map(_ painter: TrackPainter) -> some View {
        GeometryReader { geo in
            let layout = MapLayout(cmp: cmp, size: geo.size)
            ZStack {
                Canvas { ctx, _ in painter.drawTrack(ctx, layout) }
                MapCursorLayer(cmp: cmp, layout: layout, cursor: cursor)
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { cursor.value = layout.nearest($0.location, in: cmp) })
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { cursor.value = layout.nearest(p, in: cmp) }
                    }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Track map, \(painter.mode.title)")
        .accessibilityIdentifier("track.map")
    }
}

struct TrackLegend: View {
    let cmp: Comparison
    let mode: MapMode

    var body: some View { legend }

    var legend: some View {
        Group {
            switch mode {
            case .dominance:
                HStack(spacing: 6) {
                    ForEach(0..<cmp.count, id: \.self) { i in
                        Text(cmp.traces[i].name).fontWeight(.semibold).foregroundStyle(cmp.traces[i].color)
                    }
                    if cmp.count < 3 { Text("faint: too close to call").foregroundStyle(Theme.dim) }      // con cinque sigle uscirebbe dal pannello
                }
            case .speed:
                HStack {
                    Text("slow").foregroundStyle(Theme.dim)
                    LinearGradient(colors: [Color(hue: 0.62, saturation: 0.85, brightness: 1),
                                            Color(hue: 0.3, saturation: 0.85, brightness: 1),
                                            Color(hue: 0.0, saturation: 0.85, brightness: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                    .frame(width: 60, height: 5)
                    Text("fast").foregroundStyle(Theme.dim)
                }
            case .gear:
                HStack(spacing: 6) {
                    ForEach(1..<9) { g in
                        Text("\(g)")
                            .font(.caption2.bold())
                            .frame(width: 14, height: 14)
                            .background(Color(hue: Double(g - 1) / 7 * 0.85, saturation: 0.8, brightness: 1),
                                        in: Circle())
                            .foregroundStyle(.black)
                    }
                }
            case .throttle:
                MixLegend()
            }
        }
        .font(Theme.small)
    }
}
