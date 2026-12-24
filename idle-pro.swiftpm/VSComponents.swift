import SwiftUI
import UIKit

// MARK: - Building blocks of the VS Code workbench (icons, toolbar buttons, menus, sashes)

// One Codicon, drawn in a size×size box like the real <span class="codicon">
struct Codicon: View {
    let icon: CI
    var size: CGFloat = 16
    var color: Color? = nil

    init(_ icon: CI, size: CGFloat = 16, color: Color? = nil) {
        self.icon = icon
        self.size = size
        self.color = color
    }

    var body: some View {
        Text(icon.char)
            .font(CodiconFont.font(size))
            .foregroundStyle(color ?? VS.fg)
            .fixedSize()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// The small icon buttons of VS Code toolbars (22×22, rounded hover background)
struct ActionButton: View {
    let icon: CI
    var help: String = ""
    var size: CGFloat = 22
    var iconSize: CGFloat = 16
    var color: Color? = nil
    var enabled: Bool = true
    var active: Bool = false
    var agentID: String? = nil           // computer use: the id Claude taps (default: from the help text)
    var sensitive = false                // Claude asks the user before tapping it
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Codicon(icon, size: iconSize, color: enabled ? (color ?? VS.fg) : VS.fg.opacity(0.4))
                .frame(width: size, height: size)
                .background((hover && enabled) || active ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
        .agentControl(agentID ?? AgentUI.autoID(help), help, enabled: enabled, selected: active,
                      sensitive: sensitive, action: action)
    }
}

// Row background for lists: hover, inactive selection, focused selection
struct ListRowBackground: ViewModifier {
    var selected: Bool
    var focused: Bool = false
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background(selected ? (focused ? VS.listActiveSel : VS.listInactiveSel)
                        : (hover ? VS.listHover : Color.clear))
            .overlay(Rectangle().stroke(selected && focused ? VS.accent : Color.clear, lineWidth: 1))
            .onHover { hover = $0 }
    }
}

extension View {
    func listRow(selected: Bool, focused: Bool = false) -> some View {
        modifier(ListRowBackground(selected: selected, focused: focused))
    }
}

// The line between two parts that can be dragged to resize them.
// It takes no room in the layout: it sits on the edge and lights up in the accent color on hover.
struct Sash: View {
    enum Axis { case vertical, horizontal }   // vertical = a vertical line, dragged left/right
    let axis: Axis
    let onChange: (CGFloat) -> Void      // translation from the start of the drag
    let onEnd: () -> Void
    var onDoubleTap: (() -> Void)? = nil
    var agentID: String? = nil           // computer use: Claude drags it (drag dx/dy)
    var agentLabel = "Sash"
    @State private var hover = false
    @State private var dragging = false

    var body: some View {
        let lit = hover || dragging
        return ZStack {
            Color.clear
            Rectangle()
                .fill(VS.accent)
                .frame(width: axis == .vertical ? 4 : nil, height: axis == .horizontal ? 4 : nil)
                .opacity(lit ? 1 : 0)
                .animation(.easeOut(duration: 0.1).delay(lit ? 0.3 : 0), value: lit)
        }
        .frame(width: axis == .vertical ? 10 : nil, height: axis == .horizontal ? 10 : nil)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .agentSash(agentID, agentLabel + (axis == .vertical ? " (drag left/right: dx)" : " (drag up/down: dy)")) { d in
            onChange(d)
            onEnd()
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    dragging = true
                    onChange(axis == .vertical ? v.translation.width : v.translation.height)
                }
                .onEnded { _ in
                    dragging = false
                    onEnd()
                })
        .onTapGesture(count: 2) { onDoubleTap?() }
    }
}

// MARK: - Menus (the dark VS Code menus, not the iOS ones)

struct VSMenuItem: Identifiable {
    let id = UUID()
    var title: String = ""
    var shortcut: String? = nil
    var enabled: Bool = true
    var checked: Bool = false
    var destructive: Bool = false
    var isSeparator = false
    var action: (() -> Void)? = nil
    var children: [VSMenuItem]? = nil      // a submenu (›): opens next to its row
    var agent: AIAgent? = nil              // the logo of an AI in the place of the check
    var folder = false                     // a folder icon in the place of the check
    var shown: String? = nil               // the text drawn, when it's shorter than the title (the title stays the id)
    var indent = 0

    // "Move to…  ›"
    static func submenu(_ title: String, enabled: Bool = true, _ children: [VSMenuItem]) -> VSMenuItem {
        VSMenuItem(title: title, enabled: enabled && !children.isEmpty, children: children)
    }

    static func item(_ title: String, _ shortcut: String? = nil, enabled: Bool = true, checked: Bool = false,
                     destructive: Bool = false, _ action: @escaping () -> Void) -> VSMenuItem {
        VSMenuItem(title: title, shortcut: shortcut, enabled: enabled, checked: checked,
                   destructive: destructive, action: action)
    }
    static var separator: VSMenuItem { VSMenuItem(isSeparator: true) }
}

// One per window (passed down as an environment object), so a menu opens only in its own window
final class MenuCenter: ObservableObject {
    @Published private(set) var items: [VSMenuItem] = []
    @Published private(set) var anchor: CGRect = .zero
    @Published private(set) var source: String?
    @Published private(set) var alignRight = false
    @Published private(set) var toSide = false     // opens to the right of the anchor, upwards (activity bar)
    // the open submenu: the row it belongs to, its items, where the row is (in MenuLayer)
    @Published private(set) var subID: UUID?
    @Published private(set) var subItems: [VSMenuItem] = []
    @Published private(set) var subRow: CGRect = .zero
    private var subWork: DispatchWorkItem?

    var isOpen: Bool { source != nil }

    func show(_ items: [VSMenuItem], anchor: CGRect, source: String, alignRight: Bool = false, toSide: Bool = false) {
        closeSub()
        self.toSide = toSide
        self.items = items
        self.anchor = anchor
        self.alignRight = alignRight
        self.source = source
    }

    // A context menu at a point (right click / long press)
    func showAt(_ items: [VSMenuItem], point: CGPoint, source: String) {
        show(items, anchor: CGRect(x: point.x, y: point.y, width: 0, height: 0), source: source)
    }

    func close() {
        closeSub()
        if source != nil { source = nil }
    }

    // MARK: The submenu (hover or tap on its row)

    func openSub(_ item: VSMenuItem, row: CGRect, after delay: TimeInterval = 0) {
        subWork?.cancel()
        subWork = nil
        guard subID != item.id, let list = item.children else { return }
        let show: () -> Void = { [weak self] in
            guard let self = self, self.isOpen else { return }
            self.subItems = list
            self.subRow = row
            self.subID = item.id
        }
        guard delay > 0 else { show(); return }
        let w = DispatchWorkItem(block: show)
        subWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    // the menu scrolled: the submenu goes with its row
    func moveSub(_ id: UUID, row: CGRect) {
        if subID == id, subRow != row { subRow = row }
    }

    // the pointer is on another row: a moment to reach the submenu, crossing the rows in between
    func leaveSub() {
        subWork?.cancel()
        subWork = nil
        guard subID != nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.closeSub() }
        subWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    func keepSub() {
        subWork?.cancel()
        subWork = nil
    }

    func closeSub() {
        subWork?.cancel()
        subWork = nil
        if subID != nil { subID = nil }
    }
}

// The coordinate space of the whole workbench: menus are placed in it
extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
    static var workbench: NamedCoordinateSpace { .named("workbench") }
}

// Anything that opens a menu when clicked. In the menu bar, hovering another title while a menu
// is open switches to that menu (like on the desktop).
struct MenuButton<Label: View>: View {
    let id: String
    var alignRight = false
    var toSide = false
    var menuBar = false
    var agentLabel: String? = nil        // computer use: what Claude reads (default: from the id)
    let items: () -> [VSMenuItem]
    @ViewBuilder let label: (Bool) -> Label
    @EnvironmentObject private var center: MenuCenter
    @State private var frame: CGRect = .zero

    var body: some View {
        label(center.source == id)
            .contentShape(Rectangle())
            .onTapGesture {
                if center.source == id { center.close() } else { open() }
            }
            .onHover { inside in
                if inside, menuBar, let s = center.source, s != id, s.hasPrefix("menubar.") { open() }
            }
            .onGeometryChange(for: CGRect.self, of: { proxy in proxy.frame(in: .workbench) },
                              action: { newValue in frame = newValue })
            .agentControl("menu:" + id, agentLabel ?? MenuButton.label(for: id), role: "menu",
                          selected: center.source == id) {
                if center.source == id { center.close() } else { open() }
            }
    }

    // "menubar.File" → "File menu"
    static func label(for id: String) -> String {
        if id.hasPrefix("menubar.") { return String(id.dropFirst(8)) + " menu" }
        return "Menu " + id
    }

    private func open() {
        center.show(items(), anchor: frame, source: id, alignRight: alignRight, toSide: toSide)
    }
}

// Right click (pointer) or long press (touch): opened by ContextMenus.swift, in the style of the app.
// The menu is an anchor of the computer use ("<id>/menu": an AI opens it with long_press)
struct VSContextMenu: ViewModifier {
    let agent: String
    let items: () -> [VSMenuItem]
    
    func body(content: Content) -> some View {
        content.agentMenu(agent + "/menu", "Long-press menu", items: items)
    }
}

extension View {
    func vsContextMenu(agent: String, _ items: @escaping () -> [VSMenuItem]) -> some View {
        modifier(VSContextMenu(agent: agent, items: items))
    }
}

// Drawn above everything: the open menu and an invisible layer that closes it
struct MenuLayer: View {
    @EnvironmentObject private var center: MenuCenter

    var body: some View {
        GeometryReader { geo in
            if center.isOpen {
                ZStack(alignment: .topLeading) {
                    // In the menu bar the titles stay reachable (hovering one switches menu)
                    VStack(spacing: 0) {
                        Color.clear
                            .frame(height: (center.source ?? "").hasPrefix("menubar.") ? VS.titleBarHeight : 0)
                            .allowsHitTesting(false)
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { center.close() }
                            .agentControl("menu.close", "Close the menu (tap outside it, or Esc)") { center.close() }
                    }
                    MenuPanel(items: center.items, maxHeight: max(120, geo.size.height - 12)) { center.close() }
                        .fixedSize()
                        .alignmentGuide(.leading) { d in
                            let w = d.width
                            var x = center.alignRight ? center.anchor.maxX - w : center.anchor.minX
                            if center.toSide { x = center.anchor.maxX + 2 }
                            x = min(max(4, x), geo.size.width - w - 4)
                            return -x
                        }
                        .alignmentGuide(.top) { d in
                            var y = center.anchor.maxY + (center.anchor.height > 0 ? 0 : 2)
                            if center.toSide { y = center.anchor.maxY - d.height }
                            if y + d.height > geo.size.height - 4 { y = max(4, center.anchor.minY - d.height) }
                            return -max(4, y)
                        }
                    if center.subID != nil { submenu(geo.size) }
                    // Esc closes the menu (hardware keyboard)
                    Button("") { center.close() }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .frame(width: 0, height: 0)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .agentLayer(AgentLayer.menu)
            }
        }
        .coordinateSpace(.named("menus"))
        // computer use: Claude opens menus in this window through its menu center
        .background {
            AgentAnchor(info: AgentControlInfo(id: "__menucenter", label: "", menuCenter: center))
        }
        .background { ContextClickInstaller() }
    }

    // next to its row: on the right, on the left when there is no room, over the menu in a narrow window
    private func submenu(_ size: CGSize) -> some View {
        let row = center.subRow
        return MenuPanel(items: center.subItems, maxHeight: max(120, size.height - 12), isSub: true) { center.close() }
            .fixedSize()
            .alignmentGuide(.leading) { d in
                var x = row.maxX + 2
                if x + d.width > size.width - 4 { x = row.minX - 2 - d.width }
                if x < 4 { x = max(4, size.width - d.width - 4) }
                return -x
            }
            .alignmentGuide(.top) { d in
                let beside = row.maxX + 2 + d.width <= size.width - 4 || row.minX - 2 - d.width >= 4
                var y = beside ? row.minY - 5 : row.maxY + 2
                if y + d.height > size.height - 4 { y = size.height - 4 - d.height }
                return -max(4, y)
            }
    }
}

struct MenuPanel: View {
    let items: [VSMenuItem]
    var maxHeight: CGFloat = .infinity
    var isSub = false
    let onDone: () -> Void

    // the rows are 26 pt, the separators 9
    private var height: CGFloat { items.reduce(0) { $0 + ($1.isSeparator ? 9 : 26) } }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items) { it in
                if it.isSeparator {
                    Rectangle().fill(VS.widgetBorder).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 0)
                } else {
                    MenuRow(item: it, isSub: isSub, onDone: onDone)
                }
            }
        }
    }

    var body: some View {
        Group {
            // taller than the window (a file with many folders to move to): it scrolls
            if height + 8 > maxHeight {
                ScrollView { rows }.frame(height: maxHeight - 8)
            } else {
                rows
            }
        }
        .padding(.vertical, 4)
        .frame(minWidth: 220, alignment: .leading)
        .background(Color(hex: 0x1F1F1F), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VS.widgetBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
    }
}

private struct MenuRow: View {
    let item: VSMenuItem
    var isSub = false                      // a row of the submenu
    let onDone: () -> Void
    @EnvironmentObject private var center: MenuCenter
    @State private var hover = false
    @State private var frame: CGRect = .zero

    @ViewBuilder private func mark(_ lit: Bool) -> some View {
        if item.checked { Codicon(.check, size: 14, color: lit ? Color.white : VS.fg) }
        else if let a = item.agent { AIAgentMark(agent: a, size: 14) }
        else if item.folder { FolderIcon() }
        else { Color.clear }
    }

    var body: some View {
        let lit = (hover || center.subID == item.id) && item.enabled
        return HStack(spacing: 0) {
            mark(lit).frame(width: 26)
                .padding(.leading, CGFloat(item.indent) * 12)
            Text(item.shown ?? item.title)
                .font(.system(size: 13))
                .foregroundStyle(lit ? Color.white : (item.destructive ? VS.errorFg : VS.fg))
                .lineLimit(1)
            Spacer(minLength: 28)
            if let s = item.shortcut {
                Text(s)
                    .font(.system(size: 12))
                    .foregroundStyle(lit ? Color.white : VS.fg.opacity(0.75))
                    .padding(.trailing, 4)
            }
            if item.children != nil {
                Codicon(.chevronRight, size: 14, color: lit ? Color.white : VS.fg)
                    .padding(.trailing, -4)
            }
        }
        .padding(.trailing, 12)
        .frame(height: 26)
        .background(lit ? VS.menuSelection : Color.clear, in: RoundedRectangle(cornerRadius: 3))
        .padding(.horizontal, 4)
        .opacity(item.enabled ? 1 : 0.45)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self, of: { proxy in proxy.frame(in: .named("menus")) }, action: { r in
            frame = r
            if item.children != nil { center.moveSub(item.id, row: r) }
        })
        .onHover { over($0) }
        .onTapGesture { choose() }
        .agentControl("menuitem:" + item.title, agentText, role: "menuitem",
                      enabled: item.enabled, selected: item.checked,
                      sensitive: isSub ? item.destructive : MenuRow.sensitive(item)) { choose() }
    }

    private var agentText: String {
        item.title + (item.shortcut.map { " (\($0))" } ?? "") + (item.children == nil ? "" : " (opens a submenu)")
    }

    private func over(_ inside: Bool) {
        hover = inside
        guard inside else { return }
        if isSub { center.keepSub() }
        else if item.children != nil, item.enabled { center.openSub(item, row: frame, after: 0.12) }
        else { center.leaveSub() }
    }

    // what Claude may not choose without asking the user (can't be undone easily, or publishes)
    static func sensitive(_ item: VSMenuItem) -> Bool {
        item.destructive || ["Delete", "Discard", "Uninstall", "Undo Last Commit", "Sync", "Push", "Publish", "Share as GitHub Gist"]
            .contains { item.title.hasPrefix($0) }
    }

    private func choose() {
        guard item.enabled else { return }
        if item.children != nil { center.openSub(item, row: frame); return }
        onDone()
        // after the menu has closed: an action that opens the side bar or a field (New File…,
        // Find in Files) was undone by the tap that closed the menu
        if let a = item.action { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { a() } }
    }
}

// MARK: - Cards of the modern UI (side bar, editor, panel, secondary side bar)

extension View {
    // A part of the workbench drawn as a rounded card with a thin border (surface.border)
    func vsCard(_ bg: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: VS.cardRadius, style: .continuous)
        return self
            .background(bg)
            .clipShape(shape)
            .overlay(shape.strokeBorder(VS.border, lineWidth: 1).allowsHitTesting(false))
    }
}
