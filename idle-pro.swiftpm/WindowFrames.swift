import SwiftUI

// MARK: - Where the parts of the window are (Customize Layout, phase 10 point 5, 26 Dec)
//   Side bar on the left or on the right (the chat goes to the other side), panel at the bottom, on the left, on the
//   right or at the top, its alignment, compact tabs, compact lists and bars, Quick Input, Centered Layout.
//   Like VS Code: the activity bar is always at the edge, as high as the window; Center = the panel is only under
//   the editor, Justify = under both side bars, Left / Right = up to that edge of the window.
//   Every part has its rectangle (WindowFrames) and stays the same view when it moves: the cursor, Undo, the
//   terminals and the chat don't start again.

enum PanelPosition: String, CaseIterable {
    case bottom, left, right, top

    var title: String { rawValue.capitalized }
    var horizontal: Bool { self == .bottom || self == .top }
    var mirrored: PanelPosition { self == .left ? .right : (self == .right ? .left : self) }
    var icon: CI {
        switch self {
        case .bottom: return .layoutPanel
        case .left: return .layoutSidebarLeft
        case .right: return .layoutSidebarRight
        case .top: return .layoutMenubar
        }
    }
}

enum PanelAlignment: String, CaseIterable {
    case left, right, center, justify

    var title: String { rawValue.capitalized }
    var mirrored: PanelAlignment { self == .left ? .right : (self == .right ? .left : self) }
    var icon: CI {
        switch self {
        case .left: return .layoutPanelLeft
        case .right: return .layoutPanelRight
        case .center: return .layoutPanelCenter
        case .justify: return .layoutPanelJustify
        }
    }
}

struct WindowFrames {
    static let minSidePanel: CGFloat = 280       // the panel next to the editor
    static let minPanel: CGFloat = 90            // the panel above or below it

    // what the panel would like to be
    struct Panel {
        var position: PanelPosition
        var alignment: PanelAlignment
        var height: CGFloat
        var width: CGFloat
        var maximized = false
        var tabsOnly = false                     // the keyboard on screen is open over the code
    }

    var activity = CGRect.zero
    var side = CGRect.zero
    var chat = CGRect.zero
    var editor = CGRect.zero
    var panel = CGRect.zero
    var area = CGRect.zero                       // between the bars: what opens over the editor goes here
    var joined = false                           // activity bar and side bar are one card
    var position = PanelPosition.bottom          // where the panel really is (at the bottom when there is no room at the side)
    var maxPanel: CGFloat = 0                    // the most it can take (sash)

    // size: the window without title bar and status bar. side, chat: their widths, nil when they aren't next to the editor
    static func make(_ size: CGSize, gap g: CGFloat, activity a: CGFloat, right: Bool,
                     side: CGFloat?, chat: CGFloat?, panel wish: Panel?) -> WindowFrames {
        // everything is measured with the side bar on the left, then turned around
        var f = WindowFrames()
        let h = max(1, size.height - g)
        var x = g
        let end = max(x + 1, size.width - g)
        var align = right ? (wish?.alignment ?? .center).mirrored : (wish?.alignment ?? .center)
        if wish?.maximized == true { align = .center }
        let place = right ? (wish?.position ?? .bottom).mirrored : (wish?.position ?? .bottom)

        let barsWidth = (side.map { $0 + g } ?? 0) + (chat.map { $0 + g } ?? 0)
        let center = end - x - a - (a > 0 ? g : 0) - barsWidth
        let fits = center >= WindowPlan.minEditor + g + minSidePanel
        let flat = place.horizontal || !fits                       // above or below the editor
        let under = wish != nil && flat && side != nil && (align == .left || align == .justify)
        let underChat = wish != nil && flat && chat != nil && (align == .right || align == .justify)

        if a > 0 {
            f.activity = CGRect(x: x, y: 0, width: a, height: h)
            f.joined = side != nil && !under
            x += a + (f.joined ? 0 : g)
        }
        let start = x
        if let s = side {
            f.side = CGRect(x: x, y: 0, width: s, height: h)
            x += s + g
        }
        var stop = end
        if let c = chat {
            f.chat = CGRect(x: end - c, y: 0, width: c, height: h)
            stop = end - c - g
        }
        f.area = CGRect(x: x, y: 0, width: max(1, stop - x), height: h)
        f.editor = f.area

        if let w = wish {
            if flat {
                f.position = place == .top ? .top : .bottom
                f.maxPanel = max(120, h - 110)
                let ph = w.tabsOnly ? VS.titleBarHeight : (w.maximized ? f.maxPanel : min(max(w.height, minPanel), f.maxPanel))
                let left = under ? start : x
                let last = underChat ? end : stop
                let top = f.position == .top
                let rest = max(1, h - ph - g)
                f.panel = CGRect(x: left, y: top ? 0 : h - ph, width: max(1, last - left), height: ph)
                func shrink(_ r: inout CGRect) { r.size.height = rest; r.origin.y = top ? ph + g : 0 }
                shrink(&f.editor)
                if under { shrink(&f.side) }
                if underChat { shrink(&f.chat) }
            } else {
                f.position = place
                let room = f.area.width
                f.maxPanel = max(minSidePanel, room - g - WindowPlan.minEditor)
                let pw = w.maximized ? max(minSidePanel, room - g - 200) : min(max(w.width, minSidePanel), f.maxPanel)
                f.panel = CGRect(x: place == .left ? x : stop - pw, y: 0, width: pw, height: h)
                f.editor.size.width = max(1, room - pw - g)
                if place == .left { f.editor.origin.x = x + pw + g }
            }
        }
        if right { f.turn(size.width) }
        return f
    }

    private mutating func turn(_ width: CGFloat) {
        func flip(_ r: inout CGRect) { r.origin.x = width - r.maxX }
        flip(&activity); flip(&side); flip(&chat); flip(&editor); flip(&panel); flip(&area)
        position = position.mirrored
    }
}

// MARK: - The workbench

extension ContentView {

    func workbenchFrames(_ size: CGSize, _ p: WindowPlan) -> WindowFrames {
        let wish = WindowFrames.Panel(position: settings.panelPosition, alignment: settings.panelAlignment,
                                      height: CGFloat(panelHeight), width: CGFloat(panelWidth),
                                      // a program that draws needs lines: while the keyboard is on screen the terminal takes the room
                                      maximized: panelMaximized || keys.overTerminal, tabsOnly: keys.overCode)
        return WindowFrames.make(size, gap: settings.modernLayout ? VS.cardGap : 0,
                                 activity: settings.showActivityBar ? VS.activityBarWidth : 0,
                                 right: settings.sideBarRight,
                                 side: showSidebar && !p.sideFloats ? p.side : nil,
                                 chat: secondaryOpen && !p.chatFloats ? p.chat : nil,
                                 panel: showPanel ? wish : nil)
    }

    // the room between the title bar and the status bar.
    // Modern UI: the parts are rounded cards on the window background, 4 pt apart; classic: they touch, with 1 px lines
    func workbenchBody(_ window: CGSize, _ p: WindowPlan) -> some View {
        let size = CGSize(width: window.width,
                          height: max(1, window.height - VS.titleBarHeight - (settings.showStatusBar ? VS.statusBarHeight : 0)))
        let f = workbenchFrames(size, p)
        let modern = settings.modernLayout
        return ZStack(alignment: .topLeading) {
            sidePieces(f, p, modern)
            AnyView(editorGroup(f.editor.width))
                .modifier(CardIf(on: modern, bg: VS.editor))
                .placed(f.editor)
            if showPanel {
                AnyView(panelView(f))
                    .modifier(CardIf(on: modern, bg: VS.panel))
                    .placed(f.panel)
                panelSash(f)
            }
            AnyView(floatingBars(p)).placed(f.area)
            chatPieces(f, p, modern)
            if showSidebar && !p.sideFloats { sideBarSash(f, p) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(modern ? VS.titleBar : VS.editor)
    }

    @ViewBuilder private func sidePieces(_ f: WindowFrames, _ p: WindowPlan, _ modern: Bool) -> some View {
        let right = settings.sideBarRight
        if settings.showActivityBar {
            AnyView(activityBar(line: !modern || f.joined))
                .modifier(BarCard(on: modern, joined: f.joined ? (right ? .leading : .trailing) : nil))
                .placed(f.activity)
        }
        if showSidebar && !p.sideFloats {
            AnyView(sideBar)
                .modifier(BarCard(on: modern, joined: f.joined ? (right ? .trailing : .leading) : nil))
                .placed(f.side)
        }
        if modern && f.joined {
            // one card: one line around both
            RoundedRectangle(cornerRadius: VS.cardRadius, style: .continuous)
                .strokeBorder(VS.border, lineWidth: 1)
                .allowsHitTesting(false)
                .placed(f.activity.union(f.side))
        }
    }

    @ViewBuilder private func chatPieces(_ f: WindowFrames, _ p: WindowPlan, _ modern: Bool) -> some View {
        if secondaryOpen && !p.chatFloats {
            AnyView(secondarySideBar)
                .modifier(CardIf(on: modern, bg: VS.sideBar))
                .placed(f.chat)
            chatSash(f, p)
        }
    }

    // MARK: The lines to drag

    private var halfGap: CGFloat { settings.modernLayout ? VS.cardGap / 2 : 0 }

    private func sideBarSash(_ f: WindowFrames, _ p: WindowPlan) -> some View {
        let right = settings.sideBarRight
        return Sash(axis: .vertical, onChange: { dx in
            if sidebarBase == nil { sidebarBase = Double(p.side) }
            let d = Double(right ? -dx : dx)
            sidebarWidth = min(max((sidebarBase ?? 260) + d, 170), Double(p.sideRoom))
        }, onEnd: { sidebarBase = nil }, onDoubleTap: { sidebarWidth = 260 },
           agentID: "sash.sideBar", agentLabel: "Width of the side bar")
        .placed(CGRect(x: (right ? f.side.minX - halfGap : f.side.maxX + halfGap) - 5, y: f.side.minY, width: 10, height: f.side.height))
    }

    private func chatSash(_ f: WindowFrames, _ p: WindowPlan) -> some View {
        let onLeft = settings.sideBarRight
        return Sash(axis: .vertical, onChange: { dx in
            if pdfBase == nil { pdfBase = Double(p.chat) }
            let d = Double(onLeft ? dx : -dx)
            pdfWidth = min(max((pdfBase ?? 360) + d, 240), Double(p.chatRoom))
        }, onEnd: { pdfBase = nil }, onDoubleTap: { pdfWidth = 360 },
           agentID: "sash.secondarySideBar", agentLabel: "Width of the secondary side bar")
        .placed(CGRect(x: (onLeft ? f.chat.maxX + halfGap : f.chat.minX - halfGap) - 5, y: f.chat.minY, width: 10, height: f.chat.height))
    }

    @ViewBuilder private func panelSash(_ f: WindowFrames) -> some View {
        let r = f.panel
        if f.position.horizontal {
            let top = f.position == .top
            Sash(axis: .horizontal, onChange: { dy in
                if panelBase == nil { panelBase = Double(r.height) }
                panelMaximized = false
                panelHeight = min(max((panelBase ?? 230) + Double(top ? dy : -dy), Double(WindowFrames.minPanel)), Double(f.maxPanel))
            }, onEnd: { panelBase = nil }, onDoubleTap: { panelMaximized.toggle() },
               agentID: "sash.panel", agentLabel: "Height of the panel")
            .placed(CGRect(x: r.minX, y: (top ? r.maxY + halfGap : r.minY - halfGap) - 5, width: r.width, height: 10))
        } else {
            let left = f.position == .left
            Sash(axis: .vertical, onChange: { dx in
                if panelBase == nil { panelBase = Double(r.width) }
                panelMaximized = false
                panelWidth = min(max((panelBase ?? 420) + Double(left ? dx : -dx), Double(WindowFrames.minSidePanel)), Double(f.maxPanel))
            }, onEnd: { panelBase = nil }, onDoubleTap: { panelMaximized.toggle() },
               agentID: "sash.panel", agentLabel: "Width of the panel")
            .placed(CGRect(x: (left ? r.maxX + halfGap : r.minX - halfGap) - 5, y: r.minY, width: 10, height: r.height))
        }
    }

    // MARK: Centered Layout

    // the empty room on each side of the only editor (0: off, more groups, or no room). The code keeps its 400 pt
    func centeredMargin(_ width: CGFloat) -> CGFloat {
        guard settings.centeredLayout, groups.count <= 1 else { return 0 }
        let most = (width - WindowPlan.minEditor) / 2
        guard most >= 16 else { return 0 }
        return min(max(16, width * CGFloat(centeredRatio)), most)
    }

    @ViewBuilder func centeredLines(_ width: CGFloat) -> some View {
        let m = centeredMargin(width)
        if m > 0 {
            HStack(spacing: 0) {
                centeredLine(m, width, left: true)
                Spacer(minLength: 0)
                centeredLine(m, width, left: false)
            }
            .padding(.horizontal, m - 1)
        }
    }

    // both margins move together; double tap: the width of VS Code again
    private func centeredLine(_ m: CGFloat, _ width: CGFloat, left: Bool) -> some View {
        Rectangle().fill(VS.border).frame(width: 1)
            .overlay {
                Sash(axis: .vertical, onChange: { dx in
                    if centeredBase == nil { centeredBase = Double(m) }
                    let wanted = (centeredBase ?? 0) + Double(left ? dx : -dx)
                    let most = Double((width - WindowPlan.minEditor) / 2)
                    centeredRatio = min(max(16, wanted), most) / Double(width)
                }, onEnd: { centeredBase = nil }, onDoubleTap: { centeredRatio = ContentView.centeredDefault },
                   agentID: left ? "sash.centered.left" : "sash.centered.right", agentLabel: "Margin of the Centered Layout")
            }
    }

    static let centeredDefault = 0.19

    // MARK: Commands

    func setSideBarRight(_ on: Bool) {
        withAnimation(.easeInOut(duration: 0.2)) { settings.sideBarRight = on }
    }

    // like VS Code: moving the panel shows it
    func setPanelPosition(_ p: PanelPosition) {
        withAnimation(.easeInOut(duration: 0.2)) {
            settings.panelPosition = p
            showPanel = true
        }
    }

    // the alignment is for a panel above or below the editor: from the side it goes back to the bottom (like VS Code)
    func setPanelAlignment(_ a: PanelAlignment) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if !settings.panelPosition.horizontal { settings.panelPosition = .bottom }
            if a != .center { panelMaximized = false }
            settings.panelAlignment = a
        }
    }

    func setCentered(_ on: Bool) {
        withAnimation(.easeInOut(duration: 0.2)) { settings.centeredLayout = on }
        if on && groups.count > 1 {
            AppNotifications.shared.post("Centered Layout is on: it shows when there is a single editor group.")
        }
    }

    func setCompactTabs(_ on: Bool) {
        withAnimation(.easeInOut(duration: 0.15)) { settings.compactTabs = on }
    }

    func setCompactBars(_ on: Bool) {
        withAnimation(.easeInOut(duration: 0.15)) { settings.compactBars = on }
    }

    // View menu
    func appendPlaceItems(_ m: inout [VSMenuItem]) {
        let right = settings.sideBarRight
        m.append(VSMenuItem.item(right ? "Move Primary Side Bar Left" : "Move Primary Side Bar Right") { setSideBarRight(!right) })
        m.append(VSMenuItem.submenu("Panel Position", PanelPosition.allCases.map { p in
            VSMenuItem.item(p.title, checked: settings.panelPosition == p) { setPanelPosition(p) }
        }))
        m.append(VSMenuItem.submenu("Align Panel", PanelAlignment.allCases.map { a in
            VSMenuItem.item(a.title, checked: settings.panelPosition.horizontal && settings.panelAlignment == a) { setPanelAlignment(a) }
        }))
        m.append(VSMenuItem.item("Centered Layout", checked: settings.centeredLayout) { setCentered(!settings.centeredLayout) })
        m.append(VSMenuItem.item("Compact Tabs", checked: settings.compactTabs) { setCompactTabs(!settings.compactTabs) })
        m.append(VSMenuItem.item("Compact Lists and Bars", checked: settings.compactBars) { setCompactBars(!settings.compactBars) })
    }

    // Command Palette
    func placeCommands() -> [PaletteItem] {
        var out: [PaletteItem] = []
        out.append(PaletteItem(id: "place.side", title: "View: Toggle Primary Side Bar Position", shortcut: nil) { setSideBarRight(!settings.sideBarRight) })
        for p in PanelPosition.allCases {
            out.append(PaletteItem(id: "place.panel." + p.rawValue, title: "View: Move Panel To " + p.title, shortcut: nil) { setPanelPosition(p) })
        }
        for a in PanelAlignment.allCases {
            out.append(PaletteItem(id: "place.align." + a.rawValue, title: "View: Set Panel Alignment to " + a.title, shortcut: nil) { setPanelAlignment(a) })
        }
        out.append(PaletteItem(id: "place.centered", title: "View: Toggle Centered Layout", shortcut: nil) { setCentered(!settings.centeredLayout) })
        out.append(PaletteItem(id: "place.tabs", title: "View: Toggle Compact Tabs", shortcut: nil) { setCompactTabs(!settings.compactTabs) })
        out.append(PaletteItem(id: "place.bars", title: "View: Toggle Compact Lists and Bars", shortcut: nil) { setCompactBars(!settings.compactBars) })
        out.append(PaletteItem(id: "place.quick", title: "View: Toggle Quick Input Position (Top or Center)", shortcut: nil) { settings.quickInputCenter.toggle() })
        return out
    }

    // the tool "layout" of the AI
    func placeTool(_ action: String, _ value: String) -> AgentResult {
        switch action {
        case "side_bar_position":
            guard value == "left" || value == "right" else { return AgentTools.fail("value must be left or right.") }
            setSideBarRight(value == "right")
            return AgentTools.ok("Side bar on the \(value), the chats on the other side.")
        case "panel_position":
            guard let p = PanelPosition(rawValue: value) else { return AgentTools.fail("value must be bottom, left, right or top.") }
            setPanelPosition(p)
            return AgentTools.ok("Panel: \(value)" + (p.horizontal ? "." : " (at the bottom while there isn't room next to the editor)."))
        case "align_panel":
            guard let a = PanelAlignment(rawValue: value) else { return AgentTools.fail("value must be left, right, center or justify.") }
            setPanelAlignment(a)
            return AgentTools.ok("Panel alignment: \(value).")
        case "centered":
            guard value == "on" || value == "off" else { return AgentTools.fail("value must be on or off.") }
            setCentered(value == "on")
            return AgentTools.ok("Centered Layout \(value)" + (value == "on" && groups.count > 1 ? ": it shows with a single editor group." : "."))
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // get_state: only what isn't as in a new install
    var placeSummary: String? {
        var out: [String] = []
        if settings.sideBarRight { out.append("side bar on the right") }
        if settings.panelPosition != .bottom { out.append("panel " + settings.panelPosition.rawValue) }
        if settings.panelPosition.horizontal && settings.panelAlignment != .center { out.append("panel aligned " + settings.panelAlignment.rawValue) }
        if settings.centeredLayout { out.append("centered") }
        if settings.compactTabs { out.append("compact tabs") }
        if settings.compactBars { out.append("compact lists and bars") }
        if settings.quickInputCenter { out.append("Quick Input in the center") }
        return out.isEmpty ? nil : "Layout: " + out.joined(separator: ", ")
    }

    // what the bars take on each side of the window (the pets and the overlays of the extensions stay out of them)
    var barInsets: (left: CGFloat, right: CGFloat) {
        let p = plan(winWidth)
        // over a panel that goes under them there is only the activity bar to avoid
        let flat = showPanel && !panelMaximized && settings.panelPosition == .bottom
        let right = settings.sideBarRight
        let a = settings.panelAlignment
        let underSide = flat && (a == .justify || a == (right ? .right : .left))
        let underChat = flat && (a == .justify || a == (right ? .left : .right))
        let side = (settings.showActivityBar ? VS.activityBarWidth : 0) + (showSidebar && !narrow && !underSide ? p.side : 0)
        let chat = secondaryOpen && !p.chatFloats && !underChat ? p.chat : 0
        return right ? (chat, side) : (side, chat)
    }
}

// MARK: - Pieces

extension View {
    func placed(_ r: CGRect) -> some View {
        frame(width: max(1, r.width), height: max(1, r.height)).offset(x: r.minX, y: r.minY)
    }

    // the 1 px line of the classic layout on one edge
    func edgeLine(_ edge: Edge, _ on: Bool = true) -> some View {
        let vertical = edge == .leading || edge == .trailing
        let place: Alignment = edge == .leading ? .leading : (edge == .trailing ? .trailing : (edge == .top ? .top : .bottom))
        return overlay(alignment: place) {
            if on { VS.border.frame(width: vertical ? 1 : nil, height: vertical ? nil : 1).allowsHitTesting(false) }
        }
    }

    // Quick Input (palette, quick picks): under the title bar, or in the center of the window
    func quickInputPlace(_ gap: CGFloat = 4) -> some View { modifier(QuickInputPlace(gap: gap)) }
}

// The activity bar and the side bar: one card when they are next to each other with the same height
struct BarCard: ViewModifier {
    let on: Bool
    let joined: HorizontalEdge?          // the edge without corners

    func body(content: Content) -> some View {
        let r: CGFloat = on ? VS.cardRadius : 0
        let l: CGFloat = joined == .leading ? 0 : r
        let t: CGFloat = joined == .trailing ? 0 : r
        let shape = UnevenRoundedRectangle(topLeadingRadius: l, bottomLeadingRadius: l, bottomTrailingRadius: t,
                                           topTrailingRadius: t, style: .continuous)
        return content
            .background(VS.sideBar)
            .clipShape(shape)
            .overlay(shape.strokeBorder(VS.border, lineWidth: 1).opacity(on && joined == nil ? 1 : 0).allowsHitTesting(false))
    }
}

struct QuickInputPlace: ViewModifier {
    let gap: CGFloat
    @ObservedObject private var settings = SettingsStore.shared

    func body(content: Content) -> some View {
        GeometryReader { geo in
            content
                .padding(.top, top(geo.size.height))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // center: a bit above the middle, higher when the list wouldn't fit (keyboard on screen)
    private func top(_ height: CGFloat) -> CGFloat {
        let least = VS.titleBarHeight + gap
        return settings.quickInputCenter ? max(least, min(height * 0.24, height - 450)) : least
    }
}
