import SwiftUI

// MARK: - Intestazione di un pannello
// Sopra i 420 pt tutti i pulsanti; sopra i 250 dividi, altro, ingrandisci e chiudi; sotto restano "altro" e ingrandisci.
// Le icone sono attenuate finché il puntatore non è sul pannello o il pannello non è quello attivo.

/// Il puntatore è sul pannello: lo osservano solo le icone, così entrare e uscire non ridisegna i grafici.
final class PaneHover: ObservableObject {
    @Published var on = false
}

struct PaneHeader: View {
    @ObservedObject var window: WindowState
    let pane: Pane
    let width: CGFloat
    let hover: PaneHover
    @State private var box = FrameBox()

    private var id: Int { pane.id }

    var body: some View {
        HStack(spacing: 2) {
            title
            options
            handle
            PaneButtons(window: window, assistant: window.assistant, hover: hover, pane: pane, width: width, rect: { box.rect })
        }
        .font(Theme.small)
        .padding(.leading, 2)
        .padding(.trailing, 1)
        .frame(width: width, height: Theme.paneBar, alignment: .leading)
        .clipped()
        .background(Theme.header)
        .tracked(box)
        // Sull'intestazione il tocco prolungato serve già a trascinare: al tocco c'è il pulsante "Altro"
        .deskContext(touch: false) { window.paneItems(id, at: { box.rect }) }
    }

    private var title: some View {
        DeskMenuButton("pane.kind", items: { window.kindItems(pane.kind) { window.replace(id, with: $0) } }) {
            HStack(spacing: 3) {
                Text(pane.kind.title).fontWeight(.semibold).foregroundStyle(Theme.text).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.dim)
            }
        }
        .layoutPriority(1)
    }

    /// La parte vuota è la maniglia per spostare il pannello; doppio clic: ingrandisce.
    private var handle: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { window.toggleMaximised(id) }
            .onDrag {
                window.dragging = id
                return NSItemProvider(object: pane.kind.title as NSString)
            }
            .accessibilityHidden(true)
    }

    // MARK: Scelte proprie di ogni pannello; in quelli stretti stanno nel menu "Altro"

    @ViewBuilder
    private var options: some View {
        switch pane.kind {
        case .tracce:
            if width >= 280 { DeskMenuButton("pane.channels", items: { window.optionItems(id) }) { MenuLabel("Canali") } }
        case .istogramma:
            if width >= 340 { DeskMenuButton("pane.channel", items: { window.optionItems(id) }) { MenuLabel(name(pane.channels.first)) } }
        case .distacchi:
            if width >= 340 { DeskMenuButton("pane.reference", items: { window.optionItems(id) }) { MenuLabel(pane.x == "rif" ? "dal riferimento" : "dal primo") } }
        case .dispersione:
            if width >= 460 {
                DeskMenuButton("pane.x", items: { window.axisItems(id, vertical: false) }) { MenuLabel("X: " + name(pane.x)) }
                DeskMenuButton("pane.y", items: { window.axisItems(id, vertical: true) }) { MenuLabel("Y: " + name(pane.y)) }
            }
        default: EmptyView()
        }
    }

    private func name(_ c: String?) -> String {
        guard let c = Channel(rawValue: c ?? "") else { return "–" }
        return c == .accel ? "Acc. stimata" : c.title
    }
}

private struct PaneButtons: View {
    @ObservedObject var window: WindowState
    @ObservedObject var assistant: Assistant
    @ObservedObject var hover: PaneHover
    let pane: Pane
    let width: CGFloat
    let rect: () -> CGRect

    var body: some View {
        let id: Int = pane.id
        let large: Bool = window.maximised == id
        HStack(spacing: 0) {
            if width >= 420, assistant.isConnected {
                SpoilerWatch(replay: window.replay) { hidden in
                    Button { window.askEngineer(pane) } label: { Image(systemName: "sparkles") }
                        .buttonStyle(IconButtonStyle())
                        .disabled(assistant.busy || window.covers(pane, hidden) || !window.hasData(pane))
                        .help("Chiedi all'ingegnere")
                        .accessibilityLabel("Chiedi all'ingegnere")
                        .accessibilityIdentifier("pane.engineer")
                }
            }
            if width >= 250 {
                DeskIconMenu(icon: "rectangle.split.2x1", label: "Dividi", id: "pane.split", items: { window.splitItems(id) })
            }
            DeskIconMenu(icon: "ellipsis", label: "Altro", id: "pane.more", items: { window.paneItems(id, at: rect) })
            Button { window.toggleMaximised(id) } label: {
                Image(systemName: large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(IconButtonStyle(on: large))
            .help(large ? "Riduci" : "Ingrandisci")
            .accessibilityLabel(large ? "Riduci" : "Ingrandisci")
            .accessibilityIdentifier("pane.maximise")
            if width >= 250 {
                Button { window.close(id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
                    .disabled(window.book.sheet.root.panes.count < 2)
                    .help("Chiudi")
                    .accessibilityLabel("Chiudi il pannello")
                    .accessibilityIdentifier("pane.close")
            }
        }
        .fixedSize()
        .opacity(hover.on || large || window.active == id ? 1 : 0.5)
    }
}
