import SwiftUI
import UIKit

// MARK: - The parts of the window and the room there is (phase B, 25 Dec, decided with Tommaso)
//   The code keeps at least 400 pt (about 45 characters). When the side bar or the chat don't fit next to it, they
//   open over the editor, each one from its side of the window (WindowFrames.swift). A tap outside closes them; the side
//   bar closes also when a file opens, and comes back by itself when there is room again.
//   Split terminals and editors: side by side, then one above the other, then only the active one.
// To try the sizes without another iPad: layout simulate (AI) or "Developer: Simulate a Window…" (palette).

struct WindowPlan {
    static let minEditor: CGFloat = 400
    static let minSide: CGFloat = 170
    static let minChat: CGFloat = 240

    var sideFloats = false
    var chatFloats = false
    var side: CGFloat = 260          // the widths when they are next to the editor
    var chat: CGFloat = 360
    var center: CGFloat = 600        // what is left for the editor and the panel
    var sideRoom: CGFloat = 0        // the most each one can take (sashes)
    var chatRoom: CGFloat = 0

    // width: the window; fixed: activity bar and gaps
    static func make(width: CGFloat, fixed: CGFloat, sideOpen: Bool, sideWanted: CGFloat,
                     chatOpen: Bool, chatWanted: CGFloat) -> WindowPlan {
        var p = WindowPlan()
        let room = width - fixed
        p.chatFloats = room - minChat < minEditor
        let chatBeside = chatOpen && !p.chatFloats
        p.sideFloats = room - (chatBeside ? minChat : 0) - minSide < minEditor
        let sideBeside = sideOpen && !p.sideFloats
        p.sideRoom = max(minSide, min(width * 0.5, room - (chatBeside ? minChat : 0) - minEditor))
        p.side = min(max(sideWanted, minSide), p.sideRoom)
        p.chatRoom = max(minChat, min(width * 0.45, room - (sideBeside ? p.side : 0) - minEditor))
        p.chat = min(max(chatWanted, minChat), p.chatRoom)
        p.center = max(1, room - (sideBeside ? p.side : 0) - (chatBeside ? p.chat : 0))
        return p
    }
}

// How the split terminals or editors are placed in an area
enum SplitWay {
    case columns, rows, activeOnly

    static func choose(_ n: Int, width: CGFloat, height: CGFloat, minWidth: CGFloat, minHeight: CGFloat, preferRows: Bool = false) -> SplitWay {
        if n < 2 { return preferRows ? .rows : .columns }
        let columns = width / CGFloat(n) >= minWidth
        let rows = height / CGFloat(n) >= minHeight
        if preferRows { return rows ? .rows : (columns ? .columns : .activeOnly) }
        return columns ? .columns : (rows ? .rows : .activeOnly)
    }

    // the room shared by the weights, and nobody under the minimum: the sum is always the total
    static func shares(_ total: CGFloat, _ weights: [CGFloat], min least: CGFloat) -> [CGFloat] {
        guard !weights.isEmpty else { return [] }
        let n = CGFloat(weights.count)
        guard least * n < total else { return weights.map { _ in max(1, total / n) } }
        var out = [CGFloat](repeating: least, count: weights.count)
        var free = Set(weights.indices)
        while true {
            let rest = total - least * CGFloat(weights.count - free.count)
            let sum = max(0.001, free.reduce(CGFloat(0)) { $0 + weights[$1] })
            let small = free.filter { rest * weights[$0] / sum < least }
            if small.isEmpty {
                for i in free { out[i] = rest * weights[i] / sum }
                return out
            }
            free.subtract(small)
        }
    }
}

extension ContentView {
    func plan(_ w: CGFloat) -> WindowPlan {
        let gaps: CGFloat = settings.modernLayout ? VS.cardGap * (secondaryOpen ? 4 : 3) : 0
        return WindowPlan.make(width: w, fixed: (settings.showActivityBar ? VS.activityBarWidth : 0) + gaps,
                               sideOpen: showSidebar, sideWanted: CGFloat(sidebarWidth),
                               chatOpen: secondaryOpen, chatWanted: CGFloat(pdfWidth))
    }

    // the side bar opened over the editor closes by itself when a file opens
    func closeFloatingSide() {
        if narrow && showSidebar { withAnimation(.easeInOut(duration: 0.2)) { showSidebar = false } }
    }

    // there is no more room next to the editor (or there is again): the side bar hides, and comes back
    func sideFloatsChanged(_ floats: Bool) {
        narrow = floats
        withAnimation(.easeInOut(duration: 0.2)) {
            if floats {
                sideWasOpen = showSidebar
                showSidebar = false
            } else if sideWasOpen {
                sideWasOpen = false
                showSidebar = true
            }
        }
    }

    // What is open over the editor and the panel: each one from the edge where it would be
    func floatingBars(_ p: WindowPlan) -> some View {
        let right = settings.sideBarRight
        let sideEdge: Edge = right ? .trailing : .leading
        let chatEdge: Edge = right ? .leading : .trailing
        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if p.chatFloats && secondaryOpen {
                    FloatScrim(id: "floating.closeChat", label: "Close the bar with the chats (tap outside)") { toggleSecondarySideBar() }
                        .transition(.opacity)
                    AnyView(secondarySideBar)
                        .frame(width: max(200, min(min(max(CGFloat(pdfWidth), 320), 400), geo.size.width - 36)), height: geo.size.height)
                        .modifier(NarrowCard(modern: settings.modernLayout))
                        .shadow(color: Color.black.opacity(0.5), radius: 12)
                        .frame(maxWidth: .infinity, alignment: right ? .leading : .trailing)
                        .transition(.move(edge: chatEdge).combined(with: .opacity))
                }
                if p.sideFloats && showSidebar {
                    FloatScrim(id: "floating.closeSideBar", label: "Close the side bar (tap outside)") {
                        withAnimation(.easeInOut(duration: 0.2)) { showSidebar = false }
                    }
                    .transition(.opacity)
                    AnyView(sideBar)
                        .frame(width: max(180, min(max(CGFloat(sidebarWidth), 260), geo.size.width - 60)), height: geo.size.height)
                        .modifier(NarrowCard(modern: settings.modernLayout))
                        .shadow(color: Color.black.opacity(0.5), radius: 12)
                        .frame(maxWidth: .infinity, alignment: right ? .trailing : .leading)
                        .transition(.move(edge: sideEdge).combined(with: .opacity))
                }
            }
        }
        .agentLayer(AgentLayer.floating)
        .clipped()
    }

    // MARK: The simulated window (tests)

    // "820x1180", "585" (only the width), "off". It can only be smaller than the real one
    func simulateWindow(_ text: String) -> String {
        let t = text.lowercased().replacingOccurrences(of: "×", with: "x")
        if t == "off" || t.isEmpty { simSize = nil; return "The window has its real size again." }
        let n = t.split(separator: "x").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard let w = n.first, w >= 280 else { return "Give a width (from 280), or width x height, or off." }
        simSize = CGSize(width: w, height: n.count > 1 ? max(260, n[1]) : 10_000)
        return "The window behaves as if it were \(Int(w))" + (n.count > 1 ? " x \(Int(n[1]))" : "") + " points (never larger than the real one). simulate off ends it."
    }
}

// Behind what is open over the editor: darker, and a tap closes it. An AI doesn't see what is under it either
struct FloatScrim: View {
    let id: String
    let label: String
    let close: () -> Void

    var body: some View {
        Color.black.opacity(0.35)
            .contentShape(Rectangle())
            .onTapGesture(perform: close)
            .agentControl(id, label, role: "scrim", action: close)
    }
}

struct SimulatedWindow: ViewModifier {
    let size: CGSize?
    let end: () -> Void

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: size?.width, maxHeight: size?.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { if size != nil { Color(hex: 0x3A3A3A).ignoresSafeArea() } }
            .overlay(alignment: .bottomTrailing) {
                if size != nil {
                    SettingsButton(title: "End Simulation", id: "layout.endSimulation", secondary: true, action: end).padding(10)
                }
            }
    }
}

// MARK: - The keyboard on screen

// overCode: it is open (not only its bar of shortcuts, with a real keyboard) and the code has the cursor
@MainActor
final class ScreenKeyboard: ObservableObject {
    static let shared = ScreenKeyboard()
    @Published private(set) var overCode = false
    @Published private(set) var overTerminal = false     // it is open and a real terminal has the cursor (RealTerminal.swift)
    private(set) var cover: CGFloat = 0         // how much of the screen it takes, from the bottom (0: closed or floating)
    private var shown = false
    private var inCode = false
    private var inTerminal = false
    private var seen: [NSObjectProtocol] = []

    private init() {
        hear(UIResponder.keyboardWillChangeFrameNotification) { [weak self] n in
            guard let f = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
            let screen = (n.object as? UIScreen)?.bounds.height ?? UIScreen.main.bounds.height
            // the floating keyboard covers nothing: it doesn't reach the bottom
            let docked = f.maxY >= screen - 1
            self?.cover = docked ? max(0, screen - f.minY) : 0
            self?.shown = docked && screen - f.minY > 180
            self?.update()
        }
        hear(UIResponder.keyboardWillHideNotification) { [weak self] _ in self?.cover = 0; self?.shown = false; self?.update() }
        hear(UITextView.textDidBeginEditingNotification) { [weak self] n in self?.inCode = n.object is CodeTextView; self?.update() }
        hear(UITextField.textDidBeginEditingNotification) { [weak self] _ in self?.inCode = false; self?.update() }
        hear(UITextView.textDidEndEditingNotification) { [weak self] n in
            if n.object is CodeTextView { self?.inCode = false; self?.update() }
        }
    }

    private func hear(_ name: Notification.Name, _ f: @escaping @MainActor (Notification) -> Void) {
        seen.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { n in
            MainActor.assumeIsolated { f(n) }
        })
    }

    private func update() {
        AgentOverlay.shared.keyboardMoved()
        let now = shown && inCode
        if now != overCode { withAnimation(.easeOut(duration: 0.2)) { overCode = now } }
        let term = shown && inTerminal
        if term != overTerminal { withAnimation(.easeOut(duration: 0.2)) { overTerminal = term } }
    }

    func terminal(_ on: Bool) {
        guard inTerminal != on else { return }
        inTerminal = on
        if on { inCode = false }
        // after the view that takes the keyboard next
        DispatchQueue.main.async { self.update() }
    }
}
