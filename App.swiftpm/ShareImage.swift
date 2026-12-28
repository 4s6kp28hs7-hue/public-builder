import SwiftUI
import UIKit

// MARK: - Immagine di un pannello, pronta per i social
// L'immagine è una vista fatta apposta, non una foto dello schermo: titolo, sessione, piloti, grafico, fonte.
// Fanno eccezione i pannelli del replay, che si fotografano nell'istante in cui si chiede.

enum ShareFormat: String, CaseIterable, Identifiable {
    case portrait, square, wide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .portrait: return "Portrait 4:5"
        case .square: return "Square"
        case .wide: return "Wide 16:9"
        }
    }

    /// Punti; con scala 2,5 diventano 1080×1350, 1080×1080 e 1600×900 pixel.
    var size: CGSize {
        switch self {
        case .portrait: return CGSize(width: 432, height: 540)
        case .square: return CGSize(width: 432, height: 432)
        case .wide: return CGSize(width: 640, height: 360)
        }
    }

    static let scale: CGFloat = 2.5
    var pixels: String { "\(Int(size.width * Self.scale)) × \(Int(size.height * Self.scale))" }
}

extension WindowState {
    /// Apre la finestra di condivisione. I pannelli del replay si fotografano prima, quando il menu è già sparito.
    func share(_ p: Pane) {
        guard hasData(p) else { return }
        snapshot = nil
        guard !p.kind.revealsResults else {
            desk.panel = .share(p)
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            snapshot = frames[p.id].flatMap(Self.photo)
            desk.panel = .share(p)
        }
    }

    private static func photo(_ frame: CGRect) -> UIImage? {
        let scenes: [UIWindowScene] = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let front: UIWindowScene? = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        // Senza l'intestazione: nell'immagine c'è già il titolo
        let area = CGRect(x: frame.minX, y: frame.minY + Theme.paneBar + 1, width: frame.width, height: frame.height - Theme.paneBar - 1)
        guard let w = front?.windows.first(where: { $0.isKeyWindow }) ?? front?.windows.first, area.width > 1, area.height > 1 else { return nil }
        return UIGraphicsImageRenderer(size: area.size).image { _ in
            w.drawHierarchy(in: CGRect(x: -area.minX, y: -area.minY, width: w.bounds.width, height: w.bounds.height), afterScreenUpdates: false)
        }
    }
}

// MARK: - Finestra: anteprima, formato, condividi, copia

struct ShareWindow: View {
    @ObservedObject var window: WindowState
    let vm: ViewModel
    let pane: Pane
    @State private var format = ShareFormat.portrait
    @State private var image: UIImage?
    @State private var file: URL?
    @State private var failed = false
    @State private var copied = false

    var body: some View {
        DeskWindow("Share: \(pane.kind.title)", id: "share", size: CGSize(width: 560, height: 560), close: { window.desk.panel = nil }) {
            VStack(spacing: 0) {
                bar
                preview
                HLine()
                actions
            }
        }
        .task(id: format) { await make() }
        .onDisappear { window.snapshot = nil }
    }

    private var bar: some View {
        ThinBar {
            ForEach(ShareFormat.allCases) { f in
                Button(f.title) { format = f }
                    .buttonStyle(BarButtonStyle(on: f == format))
                    .accessibilityAddTraits(f == format ? .isSelected : [])
                    .accessibilityIdentifier("share.\(f.rawValue)")
            }
        }
    }

    private var preview: some View {
        ZStack {
            Theme.window
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .overlay(Rectangle().strokeBorder(Theme.line))
                    .padding(12)
                    .accessibilityLabel("Image preview")
                    .accessibilityIdentifier("share.preview")
            } else if failed {
                PaneNote(text: "The image could not be created. Try another format.", kind: .problem)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Text("PNG, " + format.pixels).font(Theme.small.monospacedDigit()).foregroundStyle(Theme.dim)
            Spacer(minLength: 8)
            Button(copied ? "Copied" : "Copy") {
                UIPasteboard.general.image = image
                copied = true
            }
            .buttonStyle(BarButtonStyle())
            .disabled(image == nil)
            .accessibilityIdentifier("share.copy")
            if let file, let image {
                ShareLink(item: file, preview: SharePreview(vm.sessionTitle, image: Image(uiImage: image))) { Text("Share…") }
                    .buttonStyle(BarButtonStyle(on: true))
                    .accessibilityIdentifier("share.send")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(Theme.header)
    }

    /// Una sola immagine alla volta: la precedente si lascia andare prima di disegnare la nuova.
    private func make() async {
        image = nil
        file = nil
        failed = false
        copied = false
        try? await Task.sleep(nanoseconds: 60_000_000)          // fa apparire la finestra prima del disegno
        guard !Task.isCancelled else { return }
        let card = ShareCard(window: window, vm: vm, pane: pane, format: format)
            .environment(\.colorScheme, .dark)
            .environment(\.deskStill, true)
            .dynamicTypeSize(.xSmall)
        let renderer = ImageRenderer(content: card)
        renderer.scale = ShareFormat.scale
        renderer.isOpaque = true
        guard let made = renderer.uiImage else {
            failed = true
            return
        }
        image = made
        guard let data = made.pngData() else { return }
        let url: URL = FileManager.default.temporaryDirectory.appendingPathComponent("flowvis-\(pane.kind.rawValue)-\(format.rawValue).png")
        try? data.write(to: url, options: .atomic)
        file = FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

// MARK: - L'immagine

private struct ShareCard: View {
    let window: WindowState
    let vm: ViewModel
    let pane: Pane
    let format: ShareFormat

    private var room: CGSize { CGSize(width: format.size.width - 28, height: format.size.height - 28 - 44 - 20 - 22) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                Text(vm.sessionTitle).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(white: 0.72))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(height: 44, alignment: .topLeading)
            ShareDrivers(vm: vm, times: pane.kind.needsComparison).frame(height: 20, alignment: .leading)
            ShareContent(window: window, vm: vm, pane: pane, size: room)
                .frame(width: room.width, height: room.height, alignment: .top)
                .clipped()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                BrandName(size: 12)
                Spacer(minLength: 4)
                Text("Data from OpenF1, CC BY-NC-SA 4.0 · Unofficial app, not associated with Formula 1")
                    .font(.system(size: 9)).foregroundStyle(Color(white: 0.6)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(height: 22, alignment: .bottom)
        }
        .padding(14)
        .frame(width: format.size.width, height: format.size.height, alignment: .topLeading)
        .background(Color.black)
    }

    private var title: String {
        guard pane.kind.needsComparison, let label = vm.focus.label, vm.focus.range != nil else { return pane.kind.title }
        return "\(pane.kind.title), \(label)"
    }
}

private struct ShareDrivers: View {
    let vm: ViewModel
    let times: Bool

    var body: some View {
        HStack(spacing: 12) {
            if times, let cmp = vm.comparison {
                ForEach(cmp.traces.indices, id: \.self) { i in name(cmp.traces[i].name, fmtLap(cmp.traces[i].lapTime), cmp.traces[i].color) }
            } else {
                ForEach(vm.selected) { d in name(d.label, "", vm.color(for: d)) }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private func name(_ n: String, _ time: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Rectangle().fill(color).frame(width: 4, height: 12)
            Text(n).fontWeight(.bold).foregroundStyle(color)
            if !time.isEmpty { Text(time).monospacedDigit().foregroundStyle(.white) }
        }
        .font(.system(size: 12))
    }
}

/// Il contenuto senza puntatore né scorrimento: `ImageRenderer` non disegna le ScrollView.
private struct ShareContent: View {
    let window: WindowState
    let vm: ViewModel
    let pane: Pane
    let size: CGSize

    var body: some View {
        if pane.kind.needsComparison {
            if let cmp = vm.comparison { lap(cmp) }
        } else if pane.kind.revealsResults {
            session
        } else if let photo = window.snapshot {
            Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func lap(_ cmp: Comparison) -> some View {
        switch pane.kind {
        case .tracce: TraceImage(cmp: cmp, lanes: PlotLane.shown(pane, cmp), range: vm.focus.range, kind: vm.focus.kind)
        case .spinta: PowerPane(cmp: cmp, options: options, still: true)
        case .mappa: map(cmp)
        case .dispersione:
            ScatterPlot(cmp: cmp, x: Channel(rawValue: pane.x) ?? .speed, y: Channel(rawValue: pane.y) ?? .accel, cursor: vm.cursor, focus: vm.focus, still: true)
        case .istogramma: HistogramPlot(cmp: cmp, channel: Channel(rawValue: pane.channels.first ?? "") ?? .speed, focus: vm.focus, still: true)
        case .valori: ShareFit(size: size) { CursorTable(cmp: cmp, cursor: vm.cursor, width: size.width) }
        case .confronto: ShareFit(size: size) { StatsPane(cmp: cmp, focus: vm.focus, width: size.width) }
        case .curve: ShareFit(size: size) { CornersPane(cmp: cmp, cursor: vm.cursor, focus: vm.focus, width: size.width) }
        case .energia: ShareFit(size: size) { EnergyPane(cmp: cmp, year: vm.year, cursor: vm.cursor, focus: vm.focus, width: size.width) }
        case .sintesi: ShareFit(size: size) { SummaryPane(cmp: cmp, cursor: vm.cursor, focus: vm.focus, width: size.width) }
        default: EmptyView()
        }
    }

    private func map(_ cmp: Comparison) -> some View {
        let painter: TrackPainter = TrackMap.painter(cmp, vm.focus, mode: MapMode(rawValue: pane.x) ?? .dominance, driver: Int(pane.y) ?? 0)
        return VStack(spacing: 4) {
            Canvas { ctx, s in painter.drawTrack(ctx, MapLayout(cmp: cmp, size: s)) }
            HStack(spacing: 8) {
                if painter.mode != .dominance { Text("\(painter.trace.name) · \(painter.mode.title)").foregroundStyle(Theme.dim) }
                TrackLegend(cmp: cmp, mode: painter.mode)
            }
            .font(Theme.small)
            .frame(height: 18)
        }
    }

    @ViewBuilder
    private var session: some View {
        switch pane.kind {
        case .andamento: LapTimesPlot(vm: vm, still: true)
        case .distacchi: GapsPlot(vm: vm, fromReference: pane.x == "rif", still: true)
        case .giri: laps
        case .qualifica:
            if let r = vm.qualiResult { ShareFit(size: size) { QualiTable(vm: vm, result: r, part: r.segments == 1 ? 0 : -1, width: size.width) } }
        case .passo:
            if let p = vm.paceResult { pace(p) }
        case .aero:
            if let r = vm.aeroResult {
                AeroPlot(items: r.items(teams: true, session: false), selected: Set(vm.selected.map { $0.driver_number }), still: true) { _ in }
            }
        case .contesto:
            if let c = vm.contextData {
                VStack(spacing: 6) {
                    WeatherPlot(weather: c.weather, still: true)
                    WeatherTable(weather: c.weather, width: size.width)
                }
            }
        case .settori: SectorPane(vm: vm, size: size, still: true)
        case .ritmo: RacePacePane(vm: vm, size: size, options: options, still: true)
        case .gomme: ShareFit(size: size) { TyrePane(vm: vm, size: size, options: options, still: true) }
        case .soste: ShareFit(size: size) { StopsPane(vm: vm, size: size, options: options, still: true) }
        case .velocita: SpeedPane(vm: vm, size: size, options: options, still: true)
        case .previsione: ShareFit(size: size) { ForecastPane(vm: vm, width: size.width, still: true) }
        default: EmptyView()
        }
    }

    private var options: PaneOptions { PaneOptions(on: pane.channels) { _ in } }

    private func pace(_ p: PaceAnalysis) -> some View {
        let rows: Int = max(Int(size.height * 0.45 / Theme.row) - 1, 4)
        let stints: [StintInfo] = PacePane.shown(vm, p).flatMap { $0.stints }.filter { $0.laps.count >= 5 }
        return VStack(spacing: 6) {
            DegradationPlot(stints: stints, fuel: p.fuel, still: true)
            PaceTable(vm: vm, pace: p, width: size.width, limit: rows)
        }
    }

    /// Una gara ha fino a 78 giri: si mostrano quelli attorno al giro scelto.
    private var laps: some View {
        let all: [Int] = LapTable.numbers(vm)
        let count: Int = max(Int((size.height - 40) / Theme.row), 4)
        let chosen: Int? = vm.selected.first.flatMap { vm.chosenLap[$0.driver_number] }
        let at: Int = chosen.flatMap { c in all.firstIndex(of: c) } ?? 0
        let from: Int = max(min(at - count / 2, all.count - count), 0)
        let shown: [Int] = Array(all.dropFirst(from).prefix(count))
        return VStack(spacing: 0) {
            LapTableHeader(vm: vm)
            ForEach(shown, id: \.self) { n in LapTableRow(vm: vm, number: n) }
            if shown.count < all.count, let a = shown.first, let b = shown.last {
                Text("Laps \(a)–\(b) of \(all.last ?? b)").font(Theme.small).foregroundStyle(Theme.dim).frame(height: 18)
            }
        }
    }
}

/// Una tabella più alta dello spazio si rimpicciolisce, fino alla metà.
private struct ShareFit<Content: View>: View {
    let size: CGSize
    let content: Content

    init(size: CGSize, @ViewBuilder content: () -> Content) {
        self.size = size
        self.content = content()
    }

    var body: some View {
        ShareFitLayout { content.frame(width: size.width).fixedSize(horizontal: false, vertical: true) }
            .frame(width: size.width, height: size.height, alignment: .top)
            .scaleEffect(factor, anchor: .top)
    }

    @MainActor
    private var factor: CGFloat {
        let probe = UIHostingController(rootView: content.frame(width: size.width).fixedSize(horizontal: false, vertical: true).environment(\.deskStill, true).dynamicTypeSize(.xSmall))
        let height: CGFloat = probe.sizeThatFits(in: CGSize(width: size.width, height: 5000)).height
        return height > size.height ? max(size.height / height, 0.5) : 1
    }
}

/// Lascia al contenuto l'altezza che gli serve, partendo dall'alto.
private struct ShareFitLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews { s.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil)) }
    }
}

// MARK: - Ambiente delle immagini

private struct DeskStillKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Vero dentro un'immagine: niente riconoscitori UIKit, che `ImageRenderer` potrebbe disegnare come riquadri vuoti.
    var deskStill: Bool {
        get { self[DeskStillKey.self] }
        set { self[DeskStillKey.self] = newValue }
    }
}
