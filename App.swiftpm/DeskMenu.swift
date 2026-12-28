import SwiftUI
import UIKit

// MARK: - Menu, tendine e finestrelle da scrivania
// Niente Menu, Picker, contextMenu e popover di sistema: tutto passa da `Desk`, un solo livello sopra la finestra.
// Chi apre un menu dà il rettangolo dell'elemento in coordinate globali; il livello lo tiene dentro la finestra.

struct DeskItem {
    enum Kind { case action, separator, title, submenu }

    let kind: Kind
    var text = ""
    var detail = ""                     // scorciatoia o valore, a destra
    var icon: String?
    var tint: Color?                    // colore dell'icona
    var checked = false
    var enabled = true
    var destructive = false
    var stays = false                   // il menu resta aperto: scelte multiple
    var children: [DeskItem] = []
    var run: () -> Void = {}

    private init(kind: Kind, text: String = "") {
        self.kind = kind
        self.text = text
    }

    init(_ text: String, detail: String = "", icon: String? = nil, tint: Color? = nil, checked: Bool = false,
         enabled: Bool = true, destructive: Bool = false, stays: Bool = false, run: @escaping () -> Void) {
        kind = .action
        self.text = text
        self.detail = detail
        self.icon = icon
        self.tint = tint
        self.checked = checked
        self.enabled = enabled
        self.destructive = destructive
        self.stays = stays
        self.run = run
    }

    static var separator: DeskItem { DeskItem(kind: .separator) }

    static func title(_ text: String) -> DeskItem { DeskItem(kind: .title, text: text) }

    static func submenu(_ text: String, icon: String? = nil, enabled: Bool = true, _ children: [DeskItem]) -> DeskItem {
        var item = DeskItem(kind: .submenu, text: text)
        item.icon = icon
        item.enabled = enabled && !children.isEmpty
        item.children = children
        return item
    }

    var height: CGFloat {
        switch kind {
        case .separator: return 9
        case .title: return 20
        case .action, .submenu: return 22
        }
    }

    var selectable: Bool { enabled && (kind == .action || kind == .submenu) }
}

/// Che cosa sta aperto sopra una finestra. Le viste lo ricevono dall'ambiente e non lo osservano: aprire un menu
/// non ridisegna i pannelli.
@MainActor
final class Desk: ObservableObject {
    struct Card {
        let id: Int
        let anchor: CGRect
        let width: CGFloat
        let content: AnyView
    }

    enum Panel: Equatable {
        case howTo(String)              // testo già cercato
        case share(Pane)
        case addLap                     // un altro giro nel confronto
        case account                    // OpenF1, per la diretta
    }

    enum Key { case up, down, left, right, enter, escape }

    @Published private(set) var items: [DeskItem] = []          // vuoto: nessun menu
    @Published private(set) var path: [Int] = []                // voci con il sottomenu aperto
    @Published private(set) var marks: [Int?] = [nil]           // voce evidenziata, per livello
    @Published private(set) var card: Card?
    @Published var panel: Panel? {
        didSet { if panel != nil { Desk.endTyping() } }
    }

    private(set) var anchor = CGRect.zero
    private(set) var byKeyboard = false
    var frames: [[Int]: CGRect] = [:]                           // [livello, voce] → posizione della riga
    private var source: () -> [DeskItem] = { [] }
    private var hoverTask: Task<Void, Never>?
    private var cardID = 0

    var isOpen: Bool { !items.isEmpty || card != nil }

    // MARK: Aprire e chiudere

    func open(at rect: CGRect, _ make: @escaping () -> [DeskItem]) {
        let list = make()
        guard !list.isEmpty else { return }
        reset()
        anchor = rect
        source = make
        items = list
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    func show<V: View>(at rect: CGRect, width: CGFloat = 340, @ViewBuilder _ content: () -> V) {
        reset()
        cardID += 1
        card = Card(id: cardID, anchor: rect, width: width, content: AnyView(content()))
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    func close() { if isOpen { reset() } }

    private func reset() {
        hoverTask?.cancel()
        items = []
        path = []
        marks = [nil]
        card = nil
        frames = [:]
        source = { [] }
    }

    static func endTyping() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: Navigazione

    func list(_ level: Int) -> [DeskItem] {
        var out = items
        for i in path.prefix(level) where out.indices.contains(i) { out = out[i].children }
        return out
    }

    /// Il puntatore è su una voce: il sottomenu si apre o si chiude dopo un attimo, così si può andarci in diagonale.
    func point(_ level: Int, _ i: Int) {
        guard isOpen, level < marks.count, level <= path.count else { return }
        byKeyboard = false
        if marks[level] != i { marks[level] = i }
        for k in 0..<level where marks[k] != path[k] { marks[k] = path[k] }
        hoverTask?.cancel()
        if path.count > level, path[level] == i { return }
        hoverTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 170_000_000)
            guard !Task.isCancelled, let self, self.marks.indices.contains(level), self.marks[level] == i else { return }
            self.settle(level, i, first: false)
        }
    }

    private func settle(_ level: Int, _ i: Int, first: Bool) {
        let list = self.list(level)
        guard list.indices.contains(i) else { return }
        let opens = list[i].kind == .submenu && list[i].enabled
        var next: [Int?] = Array(marks.prefix(level)) + [i]
        if opens { next.append(first ? list[i].children.firstIndex { $0.selectable } : nil) }
        path = Array(path.prefix(level)) + (opens ? [i] : [])
        marks = next
    }

    func choose(_ level: Int, _ i: Int, first: Bool = false) {
        let list = self.list(level)
        guard list.indices.contains(i), list[i].selectable else { return }
        hoverTask?.cancel()
        let item = list[i]
        if item.kind == .submenu {
            settle(level, i, first: first)
        } else if item.stays {
            item.run()
            items = source()
        } else {
            close()
            item.run()
        }
    }

    func press(_ key: Key) {
        guard !items.isEmpty else {
            if key == .escape || key == .enter { close() }
            return
        }
        byKeyboard = true
        let level = path.count
        let mark: Int? = marks.indices.contains(level) ? marks[level] : nil
        switch key {
        case .up: move(level, -1)
        case .down: move(level, 1)
        case .left:
            guard level > 0 else { return }
            path.removeLast()
            marks.removeLast()
        case .right:
            if let mark, list(level)[mark].kind == .submenu { choose(level, mark, first: true) }
        case .enter:
            if let mark { choose(level, mark, first: true) }
        case .escape: close()
        }
    }

    private func move(_ level: Int, _ step: Int) {
        let list = self.list(level)
        guard marks.indices.contains(level), list.contains(where: { $0.selectable }) else { return }
        var i = marks[level] ?? (step > 0 ? -1 : list.count)
        repeat { i = (i + step + list.count) % list.count } while !list[i].selectable
        marks[level] = i
    }
}

// MARK: - Ambiente

private struct DeskKey: EnvironmentKey {
    static let defaultValue: Desk? = nil
}

extension EnvironmentValues {
    var desk: Desk? {
        get { self[DeskKey.self] }
        set { self[DeskKey.self] = newValue }
    }
}

/// Dove sta un elemento sullo schermo. Una classe che non pubblica: scorrere non ridisegna nulla.
final class FrameBox {
    var rect = CGRect.zero
}

extension View {
    /// Tiene aggiornata la posizione globale dell'elemento.
    func tracked(_ box: FrameBox) -> some View {
        onGeometryChange(for: CGRect.self, of: { proxy in proxy.frame(in: .global) }, action: { new in box.rect = new })
    }

    /// Il riquadro di menu, schede e finestre: quasi nero, bordo di un punto, ombra appena accennata.
    func deskFrame() -> some View {
        self.background(Theme.menu)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.edge, lineWidth: 1).allowsHitTesting(false))
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.black).shadow(color: .black.opacity(0.8), radius: 10, y: 4))
    }
}

// MARK: - Misure e posizione

enum DeskMetrics {
    static let margin: CGFloat = 6

    static func width(_ s: String, size: CGFloat = 12, weight: UIFont.Weight = .regular) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width)
    }

    static func size(_ items: [DeskItem], in bounds: CGRect) -> CGSize {
        var w: CGFloat = 130
        var h: CGFloat = 8
        let icons: CGFloat = items.contains { $0.icon != nil } ? 20 : 0
        for item in items {
            h += item.height
            let right: CGFloat = item.kind == .submenu ? 18 : item.detail.isEmpty ? 0 : width(item.detail, size: 11) + 22
            w = max(w, 54 + icons + width(item.text) + right)
        }
        return CGSize(width: min(w, 360, bounds.width - 2 * margin), height: min(h, bounds.height - 2 * margin))
    }

    /// Sotto l'elemento, o sopra se sotto non ci sta; un sottomenu a fianco. Sempre dentro la finestra.
    static func place(_ s: CGSize, by a: CGRect, in b: CGRect, beside: Bool) -> CGPoint {
        var x: CGFloat = beside ? a.maxX - 2 : a.minX
        var y: CGFloat = beside ? a.minY - 4 : a.maxY + 2
        if beside, x + s.width > b.maxX - margin { x = a.minX - s.width + 2 }
        if !beside, y + s.height > b.maxY - margin, a.minY - 2 - s.height >= b.minY + margin { y = a.minY - 2 - s.height }
        x = max(min(x, b.maxX - margin - s.width), b.minX + margin)
        y = max(min(y, b.maxY - margin - s.height), b.minY + margin)
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Il livello sopra la finestra

struct DeskLayer: View {
    @ObservedObject var desk: Desk

    var body: some View {
        GeometryReader { g in
            let bounds: CGRect = g.frame(in: .global)
            ZStack(alignment: .topLeading) {
                if desk.isOpen {
                    catcher
                    KeyCatcher(onKey: { desk.press($0) }, onLeave: { desk.close() }).frame(width: 1, height: 1)
                }
                if !desk.items.isEmpty { menus(bounds) }
                if let card = desk.card { DeskCardView(desk: desk, card: card, bounds: bounds).id(card.id) }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .onChange(of: g.size.width) { _, _ in desk.close() }        // rotazione o finestra ridimensionata
        }
    }

    /// Un clic fuori chiude, già quando il pulsante scende.
    private var catcher: some View {
        Color.black.opacity(0.001)
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in desk.close() })
            .gesture(SecondaryClick { _ in desk.close() })
            .accessibilityHidden(true)
    }

    private func menus(_ bounds: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<(desk.path.count + 1), id: \.self) { level in
                DeskMenuPanel(desk: desk, level: level, bounds: bounds).id(Array(desk.path.prefix(level)))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { desk.close() }
        .accessibilityIdentifier("desk.menu")
    }
}

private struct DeskMenuPanel: View {
    @ObservedObject var desk: Desk
    let level: Int
    let bounds: CGRect

    private var anchor: CGRect {
        guard level > 0, desk.path.count >= level else { return desk.anchor }
        return desk.frames[[level - 1, desk.path[level - 1]]] ?? desk.anchor
    }

    var body: some View {
        let list: [DeskItem] = desk.list(level)
        let size: CGSize = DeskMetrics.size(list, in: bounds)
        let at: CGPoint = DeskMetrics.place(size, by: anchor, in: bounds, beside: level > 0)
        rows(list)
            .frame(width: size.width, height: size.height)
            .deskFrame()
            .offset(x: at.x - bounds.minX, y: at.y - bounds.minY)
    }

    private func rows(_ list: [DeskItem]) -> some View {
        let icons: Bool = list.contains { $0.icon != nil }
        let mark: Int? = desk.marks.indices.contains(level) ? desk.marks[level] : nil
        return ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(list.indices, id: \.self) { i in
                        DeskMenuRow(desk: desk, item: list[i], level: level, index: i, icons: icons, on: mark == i).id(i)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onAppear { if let i = list.firstIndex(where: { $0.checked }), i > 8 { reader.scrollTo(i, anchor: .center) } }
            .onChange(of: mark) { _, i in if let i, desk.byKeyboard { reader.scrollTo(i) } }
        }
    }
}

private struct DeskMenuRow: View {
    let desk: Desk
    let item: DeskItem
    let level: Int
    let index: Int
    let icons: Bool
    let on: Bool

    var body: some View {
        switch item.kind {
        case .separator:
            Rectangle().fill(Theme.line).frame(height: 1).padding(.horizontal, 8).frame(height: item.height).accessibilityHidden(true)
        case .title:
            Text(item.text).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint).lineLimit(1)
                .padding(.leading, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: item.height)
                .accessibilityAddTraits(.isHeader)
        case .action, .submenu: button
        }
    }

    private var button: some View {
        Button { desk.choose(level, index) } label: { face }
            .buttonStyle(.plain)
            .disabled(!item.enabled)
            .onHover { if $0 { desk.point(level, index) } }
            .onGeometryChange(for: CGRect.self, of: { proxy in proxy.frame(in: .global) },
                              action: { new in desk.frames[[level, index]] = new })
            .accessibilityLabel(item.detail.isEmpty ? item.text : "\(item.text), \(item.detail)")
            .accessibilityHint(item.kind == .submenu ? "Opens a submenu" : "")
            .accessibilityAddTraits(item.checked ? .isSelected : [])
            .accessibilityIdentifier("menu.\(item.text)")
    }

    private var color: Color {
        if !item.enabled { return Theme.faint.opacity(0.6) }
        if item.destructive && !on { return Color(red: 1, green: 0.42, blue: 0.38) }
        return on ? Color.white : Theme.text
    }

    private var face: some View {
        HStack(spacing: 0) {
            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).opacity(item.checked ? 1 : 0).frame(width: 16)
            if icons { icon }
            Text(item.text).font(Theme.body).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            right
        }
        .foregroundStyle(color)
        .padding(.leading, 5)
        .padding(.trailing, 9)
        .frame(height: item.height)
        .background(on && item.enabled ? Theme.pick : Color.clear, in: RoundedRectangle(cornerRadius: Theme.soft))
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }

    private var icon: some View {
        Image(systemName: item.icon ?? "circle")
            .font(.system(size: 10))
            .foregroundStyle(item.tint ?? (on ? Color.white : Theme.dim))
            .opacity(item.icon == nil ? 0 : 1)
            .frame(width: 20, height: 16, alignment: .leading)
    }

    @ViewBuilder
    private var right: some View {
        if item.kind == .submenu {
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(on ? Color.white : Theme.dim)
        } else if !item.detail.isEmpty {
            Text(item.detail).font(Theme.small.monospacedDigit()).lineLimit(1).fixedSize()
                .foregroundStyle(on ? Color.white : Theme.dim)
        }
    }
}

// MARK: - Scheda accanto a un elemento

private struct DeskCardView: View {
    let desk: Desk
    let card: Desk.Card
    let bounds: CGRect
    @State private var size = CGSize.zero

    var body: some View {
        let width: CGFloat = min(card.width, bounds.width - 2 * DeskMetrics.margin)
        let at: CGPoint = DeskMetrics.place(size, by: card.anchor, in: bounds, beside: false)
        ViewThatFits(in: .vertical) {
            card.content
            ScrollView { card.content }
        }
        .frame(width: width)
        .deskFrame()
        .onGeometryChange(for: CGSize.self, of: { proxy in proxy.size }, action: { new in size = new })
        .padding(.vertical, DeskMetrics.margin)
        .opacity(size == .zero ? 0 : 1)
        .offset(x: at.x - bounds.minX, y: at.y - bounds.minY - DeskMetrics.margin)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { desk.close() }
        .accessibilityIdentifier("desk.card")
    }
}

// MARK: - Pulsanti che aprono un menu

struct DeskMenuButton<Face: View>: View {
    @Environment(\.desk) private var desk
    let id: String
    let items: () -> [DeskItem]
    let face: Face
    @State private var box = FrameBox()
    @State private var hover = false

    init(_ id: String, items: @escaping () -> [DeskItem], @ViewBuilder label: () -> Face) {
        self.id = id
        self.items = items
        self.face = label()
    }

    var body: some View {
        Button { desk?.open(at: box.rect, items) } label: {
            face
                .padding(.horizontal, 4)
                .frame(minHeight: 20)
                .background(Color.white.opacity(hover ? 0.09 : 0), in: RoundedRectangle(cornerRadius: Theme.soft))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .tracked(box)
        .accessibilityHint("Opens a menu")
        .accessibilityIdentifier(id)
    }
}

/// Icona che apre un menu, nelle intestazioni.
struct DeskIconMenu: View {
    @Environment(\.desk) private var desk
    let icon: String
    let label: String
    let id: String
    let items: () -> [DeskItem]
    @State private var box = FrameBox()

    var body: some View {
        Button { desk?.open(at: box.rect, items) } label: { Image(systemName: icon) }
            .buttonStyle(IconButtonStyle())
            .tracked(box)
            .help(label)
            .accessibilityLabel(label)
            .accessibilityHint("Opens a menu")
            .accessibilityIdentifier(id)
    }
}

// MARK: - Clic destro e tocco prolungato

/// Pulsante secondario del mouse o clic a due dita sul trackpad. Non tocca il clic normale.
struct SecondaryClick: UIGestureRecognizerRepresentable {
    let action: (CGPoint) -> Void

    final class Recognizer: UITapGestureRecognizer, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    /// La maschera dei pulsanti vale solo per il puntatore: senza il limite sul tipo scatterebbe a ogni tocco.
    static func prepare(_ g: UITapGestureRecognizer) {
        g.buttonMaskRequired = .secondary
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
    }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let g = Recognizer()
        Self.prepare(g)
        g.delegate = g
        return g
    }

    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        if recognizer.state == .ended { action(recognizer.location(in: nil)) }
    }
}

/// Tocco prolungato col dito o con la penna: lo stesso menu del clic destro.
struct HoldPress: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let began: (CGPoint) -> Void
    let ended: () -> Void

    final class Recognizer: UILongPressGestureRecognizer, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    static func prepare(_ g: UILongPressGestureRecognizer) {
        g.minimumPressDuration = 0.45
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                               NSNumber(value: UITouch.TouchType.pencil.rawValue)]
    }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let g = Recognizer()
        Self.prepare(g)
        g.delegate = g
        g.isEnabled = enabled
        return g
    }

    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        switch recognizer.state {
        case .began: began(recognizer.location(in: nil))
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}

private struct DeskContext: ViewModifier {
    @Environment(\.desk) private var desk
    let touch: Bool
    let items: () -> [DeskItem]
    @State private var box = FrameBox()
    @State private var held = false             // dito ancora giù: il pulsante sotto non deve scattare al rilascio

    func body(content: Content) -> some View {
        content
            .disabled(held)
            .contentShape(Rectangle())
            .gesture(SecondaryClick { p in open(p) })
            .gesture(HoldPress(enabled: touch, began: { p in
                held = true
                open(p)
            }, ended: { DispatchQueue.main.async { held = false } }))
            .tracked(box)
            .accessibilityAction(named: "More actions") { desk?.open(at: box.rect, items) }
    }

    private func open(_ p: CGPoint) { desk?.open(at: CGRect(origin: p, size: .zero), items) }
}

extension View {
    /// Menu del clic destro. `touch: false` dove il tocco prolungato serve già a trascinare.
    func deskContext(touch: Bool = true, _ items: @escaping () -> [DeskItem]) -> some View {
        modifier(DeskContext(touch: touch, items: items))
    }
}

// MARK: - Tastiera e cambio di finestra

/// Prende i tasti finché un menu o una scheda è aperto. UIKit e non `onKeyPress`: il grafico sotto può essere lui a
/// ricevere le frecce, e deve cederle.
struct KeyCatcher: UIViewRepresentable {
    let onKey: (Desk.Key) -> Void
    var onLeave: () -> Void = {}

    func makeUIView(context: Context) -> KeyCatcherView { KeyCatcherView() }

    func updateUIView(_ v: KeyCatcherView, context: Context) { v.owner = self }
}

final class KeyCatcherView: UIView {
    var owner: KeyCatcher?

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let window else { return }
        center.addObserver(self, selector: #selector(left), name: UIWindow.didResignKeyNotification, object: window)
        center.addObserver(self, selector: #selector(left), name: UIApplication.willResignActiveNotification, object: nil)
        DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
    }

    @objc private func left() { owner?.onLeave() }

    override var keyCommands: [UIKeyCommand]? {
        let keys: [String] = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow,
                              UIKeyCommand.inputRightArrow, UIKeyCommand.inputEscape, "\r"]
        return keys.map { key in
            let c = UIKeyCommand(input: key, modifierFlags: [], action: #selector(pressed(_:)))
            c.wantsPriorityOverSystemBehavior = true
            return c
        }
    }

    @objc private func pressed(_ c: UIKeyCommand) {
        switch c.input {
        case UIKeyCommand.inputUpArrow: owner?.onKey(.up)
        case UIKeyCommand.inputDownArrow: owner?.onKey(.down)
        case UIKeyCommand.inputLeftArrow: owner?.onKey(.left)
        case UIKeyCommand.inputRightArrow: owner?.onKey(.right)
        case UIKeyCommand.inputEscape: owner?.onKey(.escape)
        default: owner?.onKey(.enter)
        }
    }
}

// MARK: - Finestra interna, non modale: si trascina dalla barra del titolo

struct DeskWindow<Content: View>: View {
    let title: String
    let id: String
    let size: CGSize
    let close: () -> Void
    let content: Content
    @State private var moved = CGSize.zero
    @State private var start: CGSize?

    init(_ title: String, id: String, size: CGSize, close: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.id = id
        self.size = size
        self.close = close
        self.content = content()
    }

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = min(size.width, g.size.width - 16)
            let h: CGFloat = min(size.height, g.size.height - 16)
            let room = CGSize(width: max((g.size.width - w) / 2, 0), height: max((g.size.height - h) / 2, 0))
            VStack(spacing: 0) {
                bar(room)
                HLine()
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: w, height: h)
            .deskFrame()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id)
            .offset(x: room.width + moved.width, y: room.height + moved.height)
        }
    }

    private func bar(_ room: CGSize) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Theme.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 8)
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("\(id).close")
        }
        .padding(.leading, 10)
        .padding(.trailing, 3)
        .frame(height: 26)
        .background(Theme.header)
        .contentShape(Rectangle())
        .gesture(DragGesture(coordinateSpace: .global).onChanged { v in drag(v.translation, room) }.onEnded { _ in start = nil })
    }

    private func drag(_ t: CGSize, _ room: CGSize) {
        let s = start ?? moved
        start = s
        moved = CGSize(width: min(max(s.width + t.width, -room.width), room.width),
                       height: min(max(s.height + t.height, -room.height), room.height))
    }
}

// MARK: - Colore di un pilota: la nostra tavolozza

struct DriverSwatch: View {
    @Environment(\.desk) private var desk
    let vm: ViewModel
    let driver: Driver
    let color: Color
    @State private var box = FrameBox()

    var body: some View {
        Button { open() } label: {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 12).padding(4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tracked(box)
        .accessibilityLabel("\(driver.label) colour")
        .accessibilityIdentifier("color.\(driver.label)")
    }

    private func open() {
        let team: Color? = teamColors(vm.drivers)[driver.driver_number]
        desk?.show(at: box.rect, width: 210) {
            PaletteCard(title: "\(driver.label) colour", current: color, team: team) { c in
                vm.setColor(c, for: driver)
                desk?.close()
            }
        }
    }
}

private struct PaletteCard: View {
    let title: String
    let current: Color
    let team: Color?
    let pick: (Color) -> Void

    private static let names: [String] = ["Red", "Orange", "Amber", "Yellow", "Lime", "Green", "Aqua", "Cyan",
                                          "Sky blue", "Blue", "Indigo", "Violet", "Magenta", "Pink", "Sand", "White"]
    // Tutti leggibili sul nero, a due luminosità
    private static let hex: [String] = ["FF4B3E", "FF8A1F", "FFB000", "FFE03B", "B6F03C", "3DDC6A", "2FE0B5", "35D9F2",
                                        "5CB8FF", "5E8BFF", "8E86FF", "B77BFF", "F06BFF", "FF6FB0", "D8B98A", "F2F2F2",
                                        "FF9C94", "FFBF85", "FFD37A", "FFF0A0", "D8F79A", "95EDB0", "95F0DA", "9BEDFA",
                                        "A8D9FF", "A9C1FF", "C0BBFF", "D6B3FF", "F8B0FF", "FFB1D4", "EBDCC4", "A8A8A8"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.small.weight(.semibold)).foregroundStyle(Theme.text)
            ForEach(0..<4, id: \.self) { r in
                HStack(spacing: 4) { ForEach(0..<8, id: \.self) { c in swatch(r * 8 + c) } }
            }
            if let team { teamButton(team) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func teamButton(_ team: Color) -> some View {
        Button { pick(team) } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(team).frame(width: 12, height: 12)
                Text("Team colour")
            }
        }
        .buttonStyle(BarButtonStyle())
        .accessibilityIdentifier("color.team")
    }

    private func swatch(_ i: Int) -> some View {
        let c = Color(hex: Self.hex[i])
        return Button { pick(c) } label: {
            RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 20, height: 20)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white, lineWidth: c == current ? 2 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.names[i % 16] + (i < 16 ? "" : ", light"))
    }
}
