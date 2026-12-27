import SwiftUI
import UIKit
import UserNotifications

// MARK: - Computer use: the controls of Idle Pro that Claude can see and use like the user.
// Every control has a stable id ("editor.run", "activity.explorer", "explorer.file:main.py"), a role,
// a label, and the same action as a tap. A tiny invisible UIView behind each control (AgentAnchorView)
// tells where it is on screen, so Claude gets the list of what is visible (get_ui_tree), a screenshot
// with a number on each control, and taps them (tap_element, tap_point). Nothing is a real touch of
// the system: Idle Pro runs the action of its own control, and an orange pointer shows the user where.

struct AgentControlInfo {
    var id: String
    var role: String = "button"
    var label: String
    var value: String? = nil
    var enabled = true
    var selected = false
    var sensitive = false                       // Idle Pro asks the user before Claude uses it
    var action: (() -> Void)? = nil             // nil: Claude sees it but can't use it yet (unsupported_action)
    var setText: ((String) -> Void)? = nil      // text fields
    var getText: (() -> String)? = nil
    var submit: (() -> Void)? = nil             // Return in a field
    var menuItems: (() -> [VSMenuItem])? = nil  // a control that opens a menu (long press, ⌄, a system Menu)
    var menuCenter: MenuCenter? = nil           // the hidden anchor of a window's menu layer
    var drag: String? = nil                     // what this control carries when dragged ("tab:…", "file:…")
    var drop: ((String) -> Bool)? = nil         // a place that accepts a drag (true: it was taken)
    var resize: ((CGFloat) -> Void)? = nil      // a sash: moved by this many points (right / down positive)

    // the long-press menu of another control, in its same place: only long_press opens it
    var isPressMenu: Bool { menuItems != nil && id.hasSuffix("/menu") }
}

// Layers: what is drawn over the rest (Settings, the palette, an open menu) hides from Claude what is under it
struct AgentLayerKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var agentLayer: Int {
        get { self[AgentLayerKey.self] }
        set { self[AgentLayerKey.self] = newValue }
    }
}

enum AgentLayer {
    static let floating = 1        // the side bar and the chat over the editor: the rest of the window still works
    static let settings = 2
    static let palette = 3
    static let window = 4          // the windows over the workbench (Accounts, Python versions, Git, About…)
    static let menu = 5
}

// The invisible view behind a control: it knows its window and its frame
final class AgentAnchorView: UIView {
    var info: AgentControlInfo
    var layer_ = 0                               // AgentLayer of what contains it

    init(_ info: AgentControlInfo) {
        self.info = info
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isAccessibilityElement = false
        AgentUI.shared.add(self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

struct AgentAnchor: UIViewRepresentable {
    let info: AgentControlInfo
    func makeUIView(context: Context) -> AgentAnchorView {
        let v = AgentAnchorView(info)
        v.layer_ = context.environment.agentLayer
        return v
    }
    func updateUIView(_ v: AgentAnchorView, context: Context) {
        v.info = info
        v.layer_ = context.environment.agentLayer
    }
}

extension View {
    // A control Claude can use (a nil id: nothing is added)
    func agentControl(_ id: String?, _ label: String, role: String = "button", value: String? = nil,
                      enabled: Bool = true, selected: Bool = false, sensitive: Bool = false,
                      drag: String? = nil, drop: ((String) -> Bool)? = nil,
                      action: (() -> Void)?) -> some View {
        background {
            if let id = id {
                AgentAnchor(info: AgentControlInfo(id: id, role: role, label: label, value: value, enabled: enabled,
                                                   selected: selected, sensitive: sensitive, action: action,
                                                   drag: drag, drop: drop))
            }
        }
    }

    // A window over the workbench that doesn't stop the rest (the figures of plt.show()): the controls under it
    // are out of reach. Its own controls have ids that start with "<id>."
    func agentCover(_ id: String) -> some View {
        background { AgentAnchor(info: AgentControlInfo(id: id, role: "cover", label: "")) }
    }

    // A sash between two parts: Claude drags it (drag with dx or dy)
    func agentSash(_ id: String?, _ label: String, resize: @escaping (CGFloat) -> Void) -> some View {
        background {
            if let id = id {
                AgentAnchor(info: AgentControlInfo(id: id, role: "sash", label: label, resize: resize))
            }
        }
    }

    // A control that opens a menu: Claude opens it as a VS Code menu next to the control (tap_element / long_press)
    func agentMenu(_ id: String?, _ label: String, value: String? = nil, items: @escaping () -> [VSMenuItem]) -> some View {
        background {
            if let id = id {
                AgentAnchor(info: AgentControlInfo(id: id, role: "menu", label: label, value: value, menuItems: items))
            }
        }
    }

    // A switch: on / off
    func agentToggle(_ id: String, _ label: String, isOn: Binding<Bool>) -> some View {
        background {
            AgentAnchor(info: AgentControlInfo(id: id, role: "toggle", label: label, value: isOn.wrappedValue ? "on" : "off",
                                               selected: isOn.wrappedValue, action: { isOn.wrappedValue.toggle() }))
        }
    }

    // Everything inside is over the rest of the window (Claude sees only the top layer)
    func agentLayer(_ n: Int) -> some View { environment(\.agentLayer, n) }

    // A window over the workbench: Claude sees only what is in it, its buttons (also the ones without an id,
    // through accessibility: a11y:<label>) and "<id>.close"
    func agentWindow(_ id: String, _ title: String, onClose: (() -> Void)?) -> some View {
        background {
            AgentAnchor(info: AgentControlInfo(id: id + ".close", role: "window", label: "Close the window “\(title)”",
                                               action: onClose))
        }
        .agentLayer(AgentLayer.window)
    }

    // A text field Claude can type in (type_text) and submit (press_key return)
    func agentField(_ id: String, _ label: String, text: Binding<String>,
                    submit: (() -> Void)? = nil, focus: (() -> Void)? = nil) -> some View {
        background {
            AgentAnchor(info: AgentControlInfo(id: id, role: "field", label: label,
                                               value: String(text.wrappedValue.prefix(200)),
                                               action: focus,
                                               setText: { text.wrappedValue = $0 },
                                               getText: { text.wrappedValue },
                                               submit: submit))
        }
    }
}

// MARK: - The registry

@MainActor
final class AgentUI {
    static let shared = AgentUI()

    private let anchors = NSHashTable<AgentAnchorView>.weakObjects()
    // What a number or an id meant when it was given to Claude: the control itself, not only its place in a list.
    // "#12" and "button.close@2" are places: when the screen changes they would point to another control
    private struct Known {
        let key: String
        let id: String
        weak var view: UIView?
    }
    // the numbers of the last list given to Claude (get_ui_tree or a screenshot with marks): #1 = marks[0]
    private var marks: [Known] = []
    // every id given to Claude, also in the answers ("Now on screen: …")
    private var known: [String: Known] = [:]

    private func remember(_ list: [Item]) {
        marks = list.map { Known(key: $0.key, id: $0.info.id, view: $0.view) }
        known = [:]
        for k in marks where known[k.key] == nil { known[k.key] = k }
    }

    struct Item {
        let key: String              // the id, with "@2", "@3"… when the same id is on screen more than once
        let view: UIView             // the anchor (or, for a11y:…, the view that holds the element)
        let frame: CGRect            // the visible part, in points of the window
        let info: AgentControlInfo
    }

    // A sheet or an alert shown over the window (iPadOS presents it above everything)
    private func presented(_ w: UIWindow) -> UIViewController? {
        guard var top = w.rootViewController?.presentedViewController, !top.isBeingDismissed else { return nil }
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        return top
    }

    // a control of the workbench that is under Settings, a window or a menu
    func isCovered(_ id: String, in w: UIWindow) -> Bool {
        guard let v = anchorView(id, in: w) as? AgentAnchorView, v.layer_ <= AgentLayer.floating else { return false }
        return !items(in: w).contains { $0.info.id == id }
            && anchors.allObjects.contains { $0.window === w && $0.layer_ > AgentLayer.floating && visibleFrame($0, w) != nil }
    }

    // What Claude can't use, said in the list: system alerts and pickers are only for the user
    func blocker(_ w: UIWindow) -> String? {
        guard let p = presented(w) else { return nil }
        if let a = p as? UIAlertController {
            let buttons = a.actions.map(\.title).compactMap { $0 }.joined(separator: " / ")
            return "A system alert is open: “\(a.title ?? "")” \(a.message ?? "") [\(buttons)]. Only the user can answer it: " +
                   "ask them, and wait."
        }
        // a question of the app that is only for the user (Questions.swift)
        if let q = (p as? QuestionController)?.model.question, q.userOnly {
            let buttons = [q.cancel, q.button].compactMap { $0 }.joined(separator: " / ")
            return "Idle Pro is asking the user: “\(q.title)” \(q.message) [\(buttons)]. Only they can answer: ask them, and wait."
        }
        if let kind = systemController(p) {
            return "A system window is open (\(kind)): only the user can use it. Ask them, and wait."
        }
        return nil
    }

    // the file picker or the Share sheet, also inside a SwiftUI sheet (they run outside the app)
    private func systemController(_ vc: UIViewController) -> String? {
        let kind = String(describing: Swift.type(of: vc))
        if kind.contains("DocumentPicker") || kind.contains("DocumentBrowser") { return "the file picker" }
        if kind.contains("ActivityViewController") { return "the Share sheet" }
        if kind.contains("PHPicker") || kind.contains("ImagePicker") { return "the photo picker" }
        for c in vc.children {
            if let k = systemController(c) { return k }
        }
        return nil
    }

    // The last screenshot: tap_point uses its pixels, and refuses if that part of the screen changed
    private struct Shot {
        let date: Date
        let scale: CGFloat
        let items: [(key: String, frame: CGRect)]
        weak var window: UIWindow?
    }
    private var lastShot: Shot?

    func add(_ v: AgentAnchorView) { anchors.add(v) }

    // also when it is scrolled away
    func anchorView(_ id: String, in w: UIWindow) -> UIView? {
        anchors.allObjects.first { $0.window === w && $0.info.id == id && $0.info.role != "window" }
    }

    // The smallest text that can be copied at a point (copyMenu, ContextMenus.swift). An AI doesn't see these anchors
    func copyable(at p: CGPoint, in w: UIWindow) -> (info: AgentControlInfo, frame: CGRect)? {
        var best: (info: AgentControlInfo, frame: CGRect)?
        var layer = 0
        var top = 0
        for v in anchors.allObjects where v.window === w {
            let copy = v.info.id == "__copy"
            if v.info.id.hasPrefix("__") && !copy { continue }
            guard let f = visibleFrame(v, w) else { continue }
            if !copy { top = max(top, v.layer_); continue }
            guard f.contains(p) else { continue }
            if let b = best, layer > v.layer_ || (layer == v.layer_ && b.frame.width * b.frame.height <= f.width * f.height) { continue }
            best = (v.info, f)
            layer = v.layer_
        }
        // under Settings or a window the text can't be touched
        return layer >= top || top <= AgentLayer.floating ? best : nil
    }

    // MARK: The window

    // The window the user is using (the key one), not the keyboard's
    static func targetWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        let windows = (active.isEmpty ? scenes : active).flatMap(\.windows).filter { w in
            let kind = String(describing: Swift.type(of: w))
            return !w.isHidden && w.bounds.width > 0 && !kind.contains("TextEffects") && !kind.contains("Keyboard")
        }
        return windows.first(where: { $0.isKeyWindow }) ?? windows.first
    }

    // The pixels of a screenshot per point (the same for every tool, so coordinates match)
    static func scale(_ w: UIWindow) -> CGFloat { min(1.5, max(1, 1600 / w.bounds.width)) }

    // MARK: What is on screen

    func items(in w: UIWindow) -> [Item] {
        var list: [(UIView, CGRect, AgentControlInfo)] = []
        var covers: [(id: String, frame: CGRect, layer: Int)] = []
        let sheet = presented(w)
        // a system alert or picker: nothing of the app can be used until the user answers
        if blocker(w) != nil { return [] }
        let root: UIView? = sheet?.view
        var top = 0
        for v in anchors.allObjects where v.window === w && !v.info.id.hasPrefix("__") {
            // a sheet over the window: only what is inside it
            if let r = root, !v.isDescendant(of: r) { continue }
            if let f = visibleFrame(v, w) {
                if v.info.role == "cover" { covers.append((v.info.id, f, v.layer_)); continue }
                list.append((v, f, v.info))
                top = max(top, v.layer_)
            }
        }
        // only the top layer: under Settings, the palette, a window or an open menu the user can't tap either
        list = list.filter { v in
            let l = (v.0 as? AgentAnchorView)?.layer_ ?? 0
            return top <= AgentLayer.floating ? l <= AgentLayer.floating : l == top
        }
        // what is under the side bar or the chat opened over the editor
        for s in list where s.2.role == "scrim" {
            list = list.filter { t in
                ((t.0 as? AgentAnchorView)?.layer_ ?? 0) == AgentLayer.floating || !s.1.contains(CGPoint(x: t.1.midX, y: t.1.midY))
            }
        }
        // under a figure of plt.show(): the user can't reach them either
        for c in covers where c.layer == top || top <= AgentLayer.floating {
            list = list.filter { t in
                t.2.id.hasPrefix(c.id + ".") || !c.frame.contains(CGPoint(x: t.1.midX, y: t.1.midY))
                    || t.1.width * t.1.height > c.frame.width * c.frame.height
            }
        }
        // a window only the user can answer (a password, a host key): Claude sees it, but none of its buttons
        let userOnly = list.contains { $0.2.role == "window" && $0.2.action == nil }
        if userOnly { list = list.filter { $0.2.role == "window" } }
        // in a sheet or a window, also the buttons without an id (through accessibility)
        if !userOnly && root != nil {
            list += accessibilityItems(in: root ?? w, window: w, skipping: list.map(\.1))
        }
        // top to bottom (rows of 6 pt), then left to right
        list.sort { a, b in
            let ya = (a.1.minY / 6).rounded()
            let yb = (b.1.minY / 6).rounded()
            return ya != yb ? ya < yb : a.1.minX < b.1.minX
        }
        var seen: [String: Int] = [:]
        return list.map { t in
            let id = t.2.id
            let n = (seen[id] ?? 0) + 1
            seen[id] = n
            return Item(key: n == 1 ? id : id + "@\(n)", view: t.0, frame: t.1, info: t.2)
        }
    }

    // MARK: Buttons without an id: the accessibility of SwiftUI (what VoiceOver reads and activates)

    private func accessibilityItems(in root: UIView, window w: UIWindow, skipping known: [CGRect]) -> [(UIView, CGRect, AgentControlInfo)] {
        var found: [(NSObject, UIView, CGRect)] = []
        collect(root, holder: root, window: w, fields: root !== w, depth: 0, into: &found)
        var out: [(UIView, CGRect, AgentControlInfo)] = []
        // already in the list with an id (the same place)
        func listed(_ f: CGRect) -> Bool {
            known.contains { k in
                let i = k.intersection(f)
                return !i.isNull && i.width * i.height > 0.5 * min(k.width * k.height, f.width * f.height)
            }
        }
        for (el, holder, f) in found {
            if listed(f) { continue }
            if let tf = el as? UITextField {
                let label = [tf.placeholder, tf.accessibilityLabel].compactMap { $0 }.first { !$0.isEmpty } ?? "text field"
                let info = AgentControlInfo(id: "a11y.field:" + String(label.prefix(60)), role: "field", label: label,
                                            value: String((tf.text ?? "").prefix(200)),
                                            action: { _ = tf.becomeFirstResponder() })
                out.append((holder, f, info))
                continue
            }
            let label = (el.accessibilityLabel ?? "").replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
            let t = el.accessibilityTraits
            let value = el.accessibilityValue ?? ""
            let role = t.contains(.link) ? "link" : (t.contains(.adjustable) ? "adjustable" : "button")
            let info = AgentControlInfo(id: "a11y:" + String(label.prefix(60)), role: role, label: label,
                                        value: value.isEmpty ? nil : value,
                                        enabled: !t.contains(.notEnabled), selected: t.contains(.selected),
                                        action: { _ = el.accessibilityActivate() })
            out.append((holder, f, info))
        }
        return out
    }

    private func collect(_ o: NSObject, holder: UIView, window w: UIWindow, fields: Bool, depth: Int,
                         into out: inout [(NSObject, UIView, CGRect)]) {
        guard depth < 60, out.count < 250 else { return }
        var holder = holder
        if let v = o as? UIView {
            if v.isHidden || v.alpha < 0.05 || v is AgentStopBar || v is AgentPointerView || v is AgentAnchorView { return }
            holder = v
            // a text field (SwiftUI TextField is a real UITextField): Claude taps it, then types
            if fields, let tf = v as? UITextField, tf.isEnabled, !tf.isSecureTextEntry {
                let f = tf.convert(tf.bounds, to: w).intersection(w.bounds)
                if !f.isNull && f.width >= 2 && f.height >= 2 { out.append((tf, tf, f)) }
                return
            }
        }
        if o.isAccessibilityElement {
            let t = o.accessibilityTraits
            let label = o.accessibilityLabel ?? ""
            if !label.isEmpty && (t.contains(.button) || t.contains(.link) || t.contains(.adjustable)) {
                let f = w.screen.coordinateSpace.convert(o.accessibilityFrame, to: w)
                let vis = f.intersection(w.bounds)
                if !vis.isNull && vis.width >= 2 && vis.height >= 2 { out.append((o, holder, vis)) }
            }
            return
        }
        if let els = o.accessibilityElements, !els.isEmpty {
            for case let e as NSObject in els { collect(e, holder: holder, window: w, fields: fields, depth: depth + 1, into: &out) }
            return
        }
        let n = o.accessibilityElementCount()
        if n != NSNotFound && n > 0 {
            for i in 0..<min(n, 400) {
                if let e = o.accessibilityElement(at: i) as? NSObject { collect(e, holder: holder, window: w, fields: fields, depth: depth + 1, into: &out) }
            }
            return
        }
        if let v = o as? UIView {
            for s in v.subviews { collect(s, holder: holder, window: w, fields: fields, depth: depth + 1, into: &out) }
        }
    }

    // The part of a view that can be seen: inside its window, not hidden, not clipped by a scroll view
    func visibleFrame(_ v: UIView, _ w: UIWindow) -> CGRect? {
        guard v.bounds.width >= 2, v.bounds.height >= 2 else { return nil }
        var r = v.convert(v.bounds, to: w)
        var x: UIView? = v
        while let c = x, c !== w {
            if c.isHidden || c.alpha < 0.05 { return nil }
            if c !== v && (c.clipsToBounds || c is UIScrollView) {
                r = r.intersection(c.convert(c.bounds, to: w))
                if r.isNull || r.width < 2 || r.height < 2 { return nil }
            }
            x = c.superview
        }
        r = r.intersection(w.bounds)
        return r.isNull || r.width < 2 || r.height < 2 ? nil : r
    }

    // One line per control: "#3 activity.explorer · button · "Explorer (⇧⌘E)" · selected · at 0,52 65×65"
    private func line(_ i: Int, _ it: Item, _ s: CGFloat) -> String {
        let f = it.frame
        let info = it.info
        var parts = ["#\(i + 1) \(it.key)", info.role, "\"\(info.label)\""]
        if info.selected { parts.append("selected") }
        if !info.enabled { parts.append("disabled") }
        if info.role == "window" && info.action == nil {
            parts.append("only the user can answer this window: ask them, and wait")
        } else if info.action == nil && info.setText == nil && info.menuItems == nil && info.drop == nil && info.resize == nil {
            parts.append("can't be used yet")
        }
        if info.menuItems != nil && info.role != "menu" { parts.append("has a menu") }
        if info.drag != nil { parts.append("can be dragged") }
        if info.drop != nil { parts.append("accepts drops") }
        if info.resize != nil { parts.append("drag it to resize") }
        if info.sensitive { parts.append("asks the user first") }
        if let v = info.value, !v.isEmpty { parts.append("value: \"\(v.prefix(80))\"") }
        parts.append("at \(Int(f.minX * s)),\(Int(f.minY * s)) \(Int(f.width * s))×\(Int(f.height * s))")
        return parts.joined(separator: " · ")
    }

    func tree(scope: String) -> AgentResult {
        guard let w = AgentUI.targetWindow() else { return AgentResult(text: "Idle Pro isn't on screen.", isError: true) }
        if let b = blocker(w) { return AgentResult(text: b, detail: "alert") }
        let s = AgentUI.scale(w)
        let all = items(in: w)
        remember(all)
        let q = scope.lowercased().trimmingCharacters(in: .whitespaces)
        var out: [String] = []
        for (i, it) in all.enumerated() {
            if !q.isEmpty && !it.key.lowercased().contains(q) && !it.info.label.lowercased().contains(q) { continue }
            out.append(line(i, it, s))
        }
        let size = "Window \(Int(w.bounds.width * s))×\(Int(w.bounds.height * s)) pixels (the pixels of app_screenshot)."
        if out.isEmpty {
            return AgentResult(text: size + "\nNo control matches \"\(scope)\".", detail: "0 controls")
        }
        return AgentResult(text: size + " \(out.count) controls:\n" + out.joined(separator: "\n"),
                           detail: "\(out.count) controls")
    }

    // MARK: Finding a control

    enum Found {
        case item(Item, UIWindow)
        case problem(String)
    }

    // "<id>.close" is also the window itself, as wide as the screen: a tap on it went to the bottom left corner. A window
    // with its ✕ is closed with the ✕ (26 Dec, seen by Tommaso)
    func find(_ ref: String) -> Found {
        let f = locate(ref)
        guard case .item(let it, let w) = f, it.info.role == "window", it.info.action != nil else { return f }
        let buttons = items(in: w).filter { $0.info.role == "button" && $0.info.enabled && $0.info.action != nil && $0.frame.width < 60 }
        if let x = buttons.first(where: { $0.info.id == it.info.id })
            ?? buttons.first(where: { $0.info.label == "Close" || $0.info.label.hasPrefix("Close (") }) { return .item(x, w) }
        return f
    }

    private func locate(_ ref: String) -> Found {
        guard let w = AgentUI.targetWindow() else { return .problem("Idle Pro isn't on screen.") }
        if let b = blocker(w) { return .problem(b) }
        var key = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.hasPrefix("#") { key.removeFirst() }
        var before: Known?
        let number = Int(key)
        if let n = number {
            guard n >= 1, n <= marks.count else {
                return .problem("There is no control #\(n): call get_ui_tree (or app_screenshot with marks) again.")
            }
            before = marks[n - 1]
            key = marks[n - 1].key
        } else {
            before = known[key]
        }
        let list = items(in: w)
        // the very control Claude was told about, wherever it is now
        if let k = before {
            if let v = k.view, let it = list.first(where: { $0.view === v && $0.info.id == k.id }) { return .item(it, w) }
            let twins = list.filter { $0.info.id == k.id }
            // drawn again: fine if there is only one with that id, else it could be another one
            if twins.count == 1, !k.key.contains("@") { return .item(twins[0], w) }
            if !twins.isEmpty {
                return .problem("The screen changed: \(ref) isn't the same control any more. Now there " +
                                (twins.count == 1 ? "is " : "are ") + twins.map(\.key).joined(separator: ", ") +
                                ": look again (get_ui_tree) and choose.")
            }
        }
        if let it = list.first(where: { $0.key == key }) ?? list.first(where: { $0.key.lowercased() == key.lowercased() }) {
            return .item(it, w)
        }
        let base = key.components(separatedBy: "@").first ?? key
        if anchors.allObjects.contains(where: { $0.window === w && $0.info.id == base }) {
            return .problem("\(key) exists but isn't visible now (scrolled away or covered): scroll to it, or open its view first.")
        }
        let words = base.lowercased().split(whereSeparator: { ".:-_/ ".contains($0) }).map(String.init).filter { $0.count > 2 }
        let near = list.filter { it in words.contains { it.key.lowercased().contains($0) || it.info.label.lowercased().contains($0) } }
            .prefix(8).map(\.key)
        return .problem("There is no control \(key) on screen." +
                        (near.isEmpty ? " Call get_ui_tree to see the controls." : " Similar: " + near.joined(separator: ", ")))
    }

    // MARK: Tapping

    func tap(_ ref: String) async -> AgentResult {
        switch find(ref) {
        case .problem(let p): return AgentResult(text: p, isError: true)
        case .item(let it, let w): return await activate(it, in: w)
        }
    }

    func activate(_ it: Item, in w: UIWindow) async -> AgentResult {
        let info = it.info
        guard info.enabled else { return AgentResult(text: "\(it.key) (\"\(info.label)\") is disabled now.", isError: true) }
        if info.action == nil, let menu = info.menuItems { return await openMenu(menu, at: it, in: w) }
        guard let act = info.action else {
            return AgentResult(text: "unsupported_action: \(it.key) (\"\(info.label)\") can be seen but \(AIAgent.current.name) can't use it yet. " +
                               "Look for a tool that does the same (list_commands / run_command), or ask the user.", isError: true)
        }
        if info.sensitive {
            // "Delete" of a menu: of which file or folder
            var detail = "This can't be undone easily."
            if info.role == "menuitem", let from = menuCenter(in: w)?.source, from.hasSuffix("/menu") {
                let of = from.dropLast(5)
                if of.hasPrefix("explorer."), let i = of.firstIndex(of: ":") {
                    detail = String(of[of.index(after: i)...]) + ": " + AgentTools.trashText
                } else {
                    detail = "In the menu of " + String(of) + ". " + detail
                }
            }
            let ok = await AgentConfirm.ask("\(AIAgent.current.name) wants to tap “\(info.label)”", detail)
            if !ok { return AgentResult(text: "The user said no in Idle Pro: \"\(info.label)\" was not tapped.", isError: true) }
        }
        let before = Set(items(in: w).map(\.key))
        let now: Item
        switch await reach(it, in: w) {
        case .problem(let p): return AgentResult(text: p, isError: true)
        case .item(let i, _): now = i
        }
        guard now.info.enabled else { return AgentResult(text: "\(it.key) (\"\(now.info.label)\") is disabled now.", isError: true) }
        // what the control does now, not what it did when the pointer left
        AgentPointer.shared.tap(at: spot(now, in: w), in: w, on: now.view)
        (now.info.action ?? act)()
        try? await Task.sleep(nanoseconds: 450_000_000)
        return AgentResult(text: "Tapped \(it.key) (\"\(info.label)\")." + changes(since: before, in: w), detail: info.label)
    }

    // The pointer takes half a second to arrive, and in the meantime the interface can move (a panel that opens, the
    // terminal that scrolls, the user): it follows the control, and nothing is tapped if the control is gone
    // Where the pointer goes on a control: where a person would click. A wide row: on its text, at the left; what is under
    // a window (a click out of it closes it): at its side; the code: at the cursor, which is what its menu works on
    private func spot(_ it: Item, in w: UIWindow) -> CGPoint {
        let f = it.frame, mid = CGPoint(x: f.midX, y: f.midY)
        if it.info.role == "window" || it.info.id == "menu.close" || it.info.id.hasSuffix(".dismiss") {
            return CGPoint(x: f.minX + min(24, f.width / 2), y: f.maxY - min(70, f.height / 2))
        }
        if it.info.id.hasPrefix("editor.code:") {
            guard let tv = textView(at: mid, in: w), let r = tv.selectedTextRange else { return mid }
            let c = tv.convert(tv.caretRect(for: r.end), to: w)
            let p = CGPoint(x: c.midX + 1, y: c.midY)
            return f.insetBy(dx: 2, dy: 2).contains(p) ? p : mid
        }
        if f.width > 180, f.height < 60 { return CGPoint(x: f.minX + 90, y: f.midY) }
        return mid
    }

    private func reach(_ it: Item, in w: UIWindow, menu: Bool = false) async -> Found {
        var cur = it
        for _ in 0..<3 {
            let p = spot(cur, in: w)
            await AgentPointer.shared.move(to: p, in: w, on: cur.view, left: menu)
            if ClaudeActivity.shared.halted { return .problem(AgentTools.stoppedText) }
            guard let now = same(cur, in: w) else {
                return .problem("\(it.key) (\"\(it.info.label)\") went away before the tap (the screen changed): nothing was tapped. " +
                                "Look again (get_ui_tree).")
            }
            cur = now
            let q = spot(now, in: w)
            if hypot(q.x - p.x, q.y - p.y) < 5 { break }
        }
        return .item(cur, w)
    }

    // the same control now: its view, or the only one with its id if it was drawn again
    private func same(_ it: Item, in w: UIWindow) -> Item? {
        let list = items(in: w)
        if let now = list.first(where: { $0.view === it.view && $0.info.id == it.info.id }) { return now }
        let twins = list.filter { $0.info.id == it.info.id }
        return twins.count == 1 ? twins[0] : nil
    }

    // A menu opened by Claude: the same dark menu of VS Code, next to the control
    // press: a right-click menu, which opens at the pointer; the others hang from their control
    func openMenu(_ menu: () -> [VSMenuItem], at it: Item, in w: UIWindow, press: Bool = false) async -> AgentResult {
        guard let center = menuCenter(in: w) else {
            return AgentResult(text: "unsupported_action: the menus can't be opened in this window.", isError: true)
        }
        let list = menu()
        guard list.contains(where: { !$0.isSeparator }) else {
            return AgentResult(text: "The menu of \(it.key) is empty now.", isError: true)
        }
        let before = Set(items(in: w).map(\.key))
        let now: Item
        switch await reach(it, in: w, menu: press || it.info.isPressMenu) {
        case .problem(let p): return AgentResult(text: p, isError: true)
        case .item(let i, _): now = i
        }
        AgentPointer.shared.tap(at: spot(now, in: w), in: w, on: now.view)
        // the menus are placed in the workbench, which starts under the status bar of iPadOS
        let inset = w.safeAreaInsets
        let from = press || now.info.isPressMenu ? CGRect(origin: spot(now, in: w), size: .zero) : now.frame
        let anchor = from.offsetBy(dx: -inset.left, dy: -inset.top)
        center.show(list, anchor: anchor, source: "agent:" + it.key)
        try? await Task.sleep(nanoseconds: 400_000_000)
        return AgentResult(text: "Opened the menu of \(it.key) (\"\(it.info.label)\"): its items are menuitem:<title>." +
                           changes(since: before, in: w), detail: it.info.label)
    }

    func menuCenter(in w: UIWindow) -> MenuCenter? {
        anchors.allObjects.first { $0.window === w && $0.info.menuCenter != nil }?.info.menuCenter
    }

    // long_press: the menu of a control (its long-press menu, "<id>/menu"), or a control that is a menu
    func longPress(_ ref: String) async -> AgentResult {
        switch find(ref) {
        case .problem(let p): return AgentResult(text: p, isError: true)
        case .item(let it, let w):
            if let menu = it.info.menuItems { return await openMenu(menu, at: it, in: w) }
            let key = it.key
            let base = key.components(separatedBy: "@")
            let menuKey = base.count == 2 ? base[0] + "/menu@" + base[1] : key + "/menu"
            let visible = items(in: w)
            if let m = visible.first(where: { $0.key == menuKey }), let menu = m.info.menuItems {
                return await openMenu(menu, at: it, in: w, press: true)
            }
            return AgentResult(text: "unsupported_action: \(key) has no long-press menu.", isError: true)
        }
    }

    // what appeared and disappeared after an action (so Claude doesn't need a screenshot every time)
    func changes(since before: Set<String>, in w: UIWindow) -> String {
        let list = items(in: w)
        let after = Set(list.map(\.key))
        let new = after.subtracting(before).sorted()
        // the new ids are given to Claude now; the ones it already had keep their meaning
        for it in list where !before.contains(it.key) { known[it.key] = Known(key: it.key, id: it.info.id, view: it.view) }
        let gone = before.subtracting(after).sorted()
        var s = ""
        if !new.isEmpty {
            s += "\nNow on screen: " + new.prefix(25).joined(separator: ", ") + (new.count > 25 ? " … (+\(new.count - 25))" : "")
        }
        if !gone.isEmpty {
            s += "\nGone: " + gone.prefix(25).joined(separator: ", ") + (gone.count > 25 ? " … (+\(gone.count - 25))" : "")
        }
        return s.isEmpty ? "\nThe controls on screen didn't change (app_screenshot shows the result)." : s
    }

    // A point of the last screenshot (its pixels)
    func tapPoint(x: Double, y: Double) async -> AgentResult {
        guard let shot = lastShot, let w = shot.window, Date().timeIntervalSince(shot.date) < 600 else {
            return AgentResult(text: "Take a screenshot first (app_screenshot): tap_point uses its pixels.", isError: true)
        }
        if let t = AgentUI.targetWindow(), t !== w {
            return AgentResult(text: "The user switched window after the screenshot: take a new one.", isError: true)
        }
        let p = CGPoint(x: x / shot.scale, y: y / shot.scale)
        guard w.bounds.contains(p) else {
            return AgentResult(text: "(\(Int(x)), \(Int(y))) is outside the screenshot.", isError: true)
        }
        // the control under the point then and now: if they differ, the screen changed
        // the whole window ("<id>.close") is never hit by a point: only a real control under it
        // nor a long-press menu ("<id>/menu"): a tap doesn't open it, and it is as large as its control
        let then = shot.items.filter { $0.frame.contains(p) }.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        let now = items(in: w).filter { $0.frame.contains(p) && $0.info.role != "window" && !$0.info.isPressMenu }
            .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        if then?.key != now?.key {
            return AgentResult(text: "The screen changed at (\(Int(x)), \(Int(y))) after your screenshot (there was " +
                               (then?.key ?? "nothing") + ", now " + (now?.key ?? "nothing") + "): take a new screenshot.",
                               isError: true)
        }
        if let it = now, it.info.role != "editor" { return await activate(it, in: w) }
        // no control there: in the code, a tap places the cursor
        if let tv = textView(at: p, in: w) {
            let lp = tv.convert(p, from: w)
            await AgentPointer.shared.move(to: p, in: w)
            AgentPointer.shared.tap(at: p, in: w, on: tv)
            // the code editor: the margin sets breakpoints and folds, like a finger
            if let code = tv as? CodeTextView {
                let r = code.agentTap(at: lp)
                try? await Task.sleep(nanoseconds: 250_000_000)
                return AgentResult(text: r, detail: r)
            }
            guard let pos = tv.closestPosition(to: lp) else {
                return AgentResult(text: "Couldn't place the cursor there.", isError: true)
            }
            if tv.isEditable || tv.isSelectable { _ = tv.becomeFirstResponder() }
            tv.selectedTextRange = tv.textRange(from: pos, to: pos)
            let offset = tv.offset(from: tv.beginningOfDocument, to: pos)
            let ns = (tv.text ?? "") as NSString
            let before = ns.substring(to: min(max(0, offset), ns.length))
            let lineNo = before.components(separatedBy: "\n").count
            let col = (before.components(separatedBy: "\n").last ?? "").count + 1
            return AgentResult(text: "Placed the cursor in the text at line \(lineNo), column \(col).", detail: "line \(lineNo)")
        }
        let near = items(in: w).sorted { hypot($0.frame.midX - p.x, $0.frame.midY - p.y) < hypot($1.frame.midX - p.x, $1.frame.midY - p.y) }
            .prefix(5).map(\.key)
        return AgentResult(text: "unsupported_action: there is no control \(AIAgent.current.name) can use at (\(Int(x)), \(Int(y))). Nearest: " +
                           near.joined(separator: ", "), isError: true)
    }

    private func textView(at p: CGPoint, in w: UIWindow) -> UITextView? {
        var v = w.hitTest(p, with: nil)
        while let c = v {
            if let tv = c as? UITextView { return tv }
            v = c.superview
        }
        return nil
    }

    // MARK: Typing

    static func firstResponder(in v: UIView) -> UIView? {
        if v.isFirstResponder { return v }
        for s in v.subviews {
            if let r = firstResponder(in: s) { return r }
        }
        return nil
    }

    func type(_ text: String, target: String?, replace: Bool, submit: Bool, slowly: Bool = false,
              editor: EditorController?) async -> AgentResult {
        guard let w = AgentUI.targetWindow() else { return AgentResult(text: "Idle Pro isn't on screen.", isError: true) }
        if let t = target, !t.trimmingCharacters(in: .whitespaces).isEmpty {
            guard case .item(let it, _) = find(t) else {
                if case .problem(let p) = find(t) { return AgentResult(text: p, isError: true) }
                return AgentResult(text: "There is no control \(t).", isError: true)
            }
            if it.info.setText != nil {
                guard it.info.enabled else { return AgentResult(text: "\(it.key) is disabled now.", isError: true) }
                let now: Item
                switch await reach(it, in: w) {
                case .problem(let p): return AgentResult(text: p, isError: true)
                case .item(let i, _): now = i
                }
                let info = now.info
                guard let set = info.setText else { return AgentResult(text: "\(it.key) isn't a field any more: look again.", isError: true) }
                AgentPointer.shared.tap(at: spot(now, in: w), in: w, on: now.view)
                info.action?()                    // gives it the keyboard, like a tap
                let old = info.getText?() ?? ""
                set(replace ? text : old + text)
                try? await Task.sleep(nanoseconds: 200_000_000)
                var out = "Typed into \(it.key): it now says \"\((info.getText?() ?? "").prefix(300))\"."
                if submit {
                    let before = Set(items(in: w).map(\.key))
                    if let s = info.submit {
                        s()
                    } else if let tf = AgentUI.firstResponder(in: w) as? UITextField {
                        _ = tf.delegate?.textFieldShouldReturn?(tf)
                    }
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    out += " Pressed Return." + changes(since: before, in: w)
                }
                return AgentResult(text: out, detail: it.key)
            }
            // a control without its own text: tap it, then type where the keyboard went
            let r = await activate(it, in: w)
            if r.isError { return r }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard let fr = AgentUI.firstResponder(in: w), let input = fr as? (UIView & UIKeyInput) else {
            return AgentResult(text: "No text field has the keyboard: give target (a field from get_ui_tree, like terminal.input), " +
                               "or tap a field first.", isError: true)
        }
        if replace, let ti = fr as? UITextInput,
           let all = ti.textRange(from: ti.beginningOfDocument, to: ti.endOfDocument) {
            ti.replace(all, withText: "")
        }
        let f = fr.convert(fr.bounds, to: w)
        await AgentPointer.shared.move(to: CGPoint(x: min(f.midX, f.minX + 40), y: f.midY), in: w)
        var out = "Typed \(text.count) characters into " + AgentUI.kind(of: fr) + "."
        if slowly {
            guard text.count <= 400 else {
                return AgentResult(text: "One key at a time takes at most 400 characters: type less, or without slowly.", isError: true)
            }
            let (count, average, slowest) = await typeKeys(text, in: input)
            out = "Typed \(count) keys, one at a time, into " + AgentUI.kind(of: fr) +
                  ". Each key: \(average) ms on average, \(slowest) ms the slowest."
            if count < text.count { out += " Stopped: the keyboard went somewhere else." }
        } else if let ed = editor, let tv = ed.textView, tv === fr {
            ed.insert(text)
            if submit { ed.hideCompletions() }          // Return is a new line, not the first suggestion
        } else {
            input.insertText(text)
        }
        if submit {
            let r = pressReturn(fr)
            out += " " + r
        }
        return AgentResult(text: out, detail: "\(text.count) characters")
    }

    // One key like the keyboard's: the editor first decides what it does (closes the bracket, indents after ":",
    // accepts the suggestion), as it does with the user's keys; a text put in all at once skips that
    private func pressLikeKeyboard(_ key: String, in v: UIView & UIKeyInput) {
        guard let tv = v as? CodeTextView, tv.markedTextRange == nil else {
            if key.isEmpty { v.deleteBackward() } else { v.insertText(key) }
            return
        }
        guard tv.isEditable else { return }
        var r = tv.selectedRange
        if key.isEmpty, r.length == 0 {
            guard r.location > 0 else { return }
            r = (tv.textStorage.string as NSString).rangeOfComposedCharacterSequence(at: r.location - 1)
        }
        guard tv.delegate?.textView?(tv, shouldChangeTextIn: r, replacementText: key) ?? true else { return }
        if key.isEmpty { tv.deleteBackward() } else { tv.insertText(key) }
    }

    // Returns the keys typed and the time of each one, until the interface answers again (in milliseconds)
    private func typeKeys(_ text: String, in v: UIView & UIKeyInput) async -> (Int, Int, Int) {
        var times: [Double] = []
        for ch in text {
            guard v.isFirstResponder, !Task.isCancelled else { break }
            let t0 = CFAbsoluteTimeGetCurrent()
            if ch == "\t", let tv = v as? CodeTextView { tv.tabKey() } else { pressLikeKeyboard(String(ch), in: v) }
            // twice: what the key changed is drawn in between
            for _ in 0..<2 {
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in DispatchQueue.main.async { c.resume() } }
            }
            times.append((CFAbsoluteTimeGetCurrent() - t0) * 1000)
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        guard !times.isEmpty else { return (0, 0, 0) }
        return (times.count, Int(times.reduce(0, +) / Double(times.count)), Int(times.max() ?? 0))
    }

    static func kind(of v: UIView) -> String {
        if v is CodeTextView { return "the code editor" }
        if v is UITextField { return "a text field" }
        if v is TerminalTextView || v is RealTerminalView { return "the terminal" }
        if v is UITextView { return "a text area" }
        return "the focused control"
    }

    private func pressReturn(_ fr: UIView) -> String {
        if let tf = fr as? UITextField {
            _ = tf.delegate?.textFieldShouldReturn?(tf)
            return "Pressed Return."
        }
        if let t = fr as? TerminalTextView {
            t.submit()
            return "Pressed Return."
        }
        if let k = fr as? (UIView & UIKeyInput) {
            let suggestion = (fr as? CodeTextView)?.completionVisible ?? false
            pressLikeKeyboard("\n", in: k)
            return suggestion ? "Pressed Return: it took the suggestion of the list." : "Pressed Return (new line)."
        }
        return "Return isn't possible here."
    }

    private static func closesWithEscape(_ i: AgentControlInfo) -> Bool {
        i.enabled && (i.role == "window" || i.id == "menu.close" || i.id == "palette.close" || i.id.hasSuffix(".dismiss"))
    }

    func press(_ key: String, target: String?) async -> AgentResult {
        guard let w = AgentUI.targetWindow() else { return AgentResult(text: "Idle Pro isn't on screen.", isError: true) }
        let before = Set(items(in: w).map(\.key))
        if let t = target, !t.trimmingCharacters(in: .whitespaces).isEmpty {
            guard case .item(let it, _) = find(t) else {
                if case .problem(let p) = find(t) { return AgentResult(text: p, isError: true) }
                return AgentResult(text: "There is no control \(t).", isError: true)
            }
            if key == "return", let s = it.info.submit {
                switch await reach(it, in: w) {
                case .problem(let p): return AgentResult(text: p, isError: true)
                case .item(let i, _): (i.info.submit ?? s)()
                }
                try? await Task.sleep(nanoseconds: 450_000_000)
                return AgentResult(text: "Pressed Return in \(it.key)." + changes(since: before, in: w))
            }
            it.info.action?()
            try? await Task.sleep(nanoseconds: 200_000_000)
        } else if key == "escape", let top = items(in: w).last(where: { AgentUI.closesWithEscape($0.info) }), let close = top.info.action {
            // what is open over the workbench (the palette, a menu, a window) closes, like with the real key:
            // before, only its text field lost the keyboard
            close()
            try? await Task.sleep(nanoseconds: 350_000_000)
            return AgentResult(text: "Pressed Escape." + changes(since: before, in: w))
        }
        guard let fr = AgentUI.firstResponder(in: w) else {
            return AgentResult(text: "Nothing has the keyboard: give target, or tap a field first.", isError: true)
        }
        var out: String
        // the program of an SSH terminal gets the key as it is
        if let t = (fr as? RealTerminalView)?.terminalDelegate as? RealTerminal {
            guard t.press(key) else { return AgentResult(text: "Unknown key \(key).", isError: true) }
            try? await Task.sleep(nanoseconds: 350_000_000)
            return AgentResult(text: "Sent \(key) to the program in the terminal: read it with terminals read." + changes(since: before, in: w))
        }
        switch key {
        case "return":
            out = pressReturn(fr)
        case "tab":
            if let tv = fr as? CodeTextView { tv.tabKey() } else { (fr as? UIKeyInput)?.insertText("\t") }
            out = "Pressed Tab."
        case "backspace":
            if let k = fr as? (UIView & UIKeyInput) { pressLikeKeyboard("", in: k) }
            out = "Pressed Backspace."
        case "escape":
            // in the code Escape first closes what is open, like the real key
            if let tv = fr as? CodeTextView, tv.completionVisible {
                tv.completionEscape()
                out = "Pressed Escape: the list of suggestions closed."
            } else if let tv = fr as? CodeTextView, tv.ghost != nil {
                tv.ghostEscape()
                out = "Pressed Escape: the suggested code went away."
            } else if let tv = fr as? CodeTextView, !tv.extraSelections.isEmpty {
                tv.escapeCursors()
                out = "Pressed Escape: one cursor again."
            } else {
                fr.resignFirstResponder()
                out = "Pressed Escape: the keyboard left " + AgentUI.kind(of: fr) + "."
            }
        default:
            return AgentResult(text: "Unknown key \(key): use return, tab, backspace or escape.", isError: true)
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
        return AgentResult(text: out + changes(since: before, in: w))
    }

    // MARK: Dragging: a tab to another group, a file into a folder, a sash to resize

    func drag(from: String, to: String?, dx: Double?, dy: Double?) async -> AgentResult {
        guard case .item(let src, let w) = find(from) else {
            if case .problem(let p) = find(from) { return AgentResult(text: p, isError: true) }
            return AgentResult(text: "There is no control \(from).", isError: true)
        }
        let s = lastShot?.scale ?? AgentUI.scale(w)
        let start = CGPoint(x: src.frame.midX, y: src.frame.midY)
        let before = Set(items(in: w).map(\.key))
        // a sash: moved by dx / dy (pixels of the screenshot), or until the center of "to"
        if let resize = src.info.resize {
            var d: CGFloat = 0
            var end = start
            if let dx = dx { d = CGFloat(dx) / s; end.x += d } else if let dy = dy { d = CGFloat(dy) / s; end.y += d }
            else if let t = to, case .item(let dst, _) = find(t) {
                let ddx = dst.frame.midX - start.x, ddy = dst.frame.midY - start.y
                if abs(ddx) >= abs(ddy) { d = ddx; end.x += d } else { d = ddy; end.y += d }
            } else {
                return AgentResult(text: "Give dx (left/right) or dy (up/down) in pixels of app_screenshot, or to.", isError: true)
            }
            await AgentPointer.shared.move(to: start, in: w)
            AgentPointer.shared.tap(at: start, in: w, on: src.view)
            await AgentPointer.shared.move(to: end, in: w)
            resize(d)
            try? await Task.sleep(nanoseconds: 300_000_000)
            // it stopped before (a limit), or both margins moved: the pointer goes where the line is
            if let now = items(in: w).first(where: { $0.info.id == src.info.id }) {
                await AgentPointer.shared.move(to: CGPoint(x: now.frame.midX, y: now.frame.midY), in: w, on: now.view)
            }
            return AgentResult(text: "Dragged \(src.key) (\"\(src.info.label)\") by \(Int(d)) points." + changes(since: before, in: w),
                               detail: src.info.label)
        }
        guard let payload = src.info.drag else {
            return AgentResult(text: "unsupported_action: \(src.key) can't be dragged (tabs, files, folders and sashes can).", isError: true)
        }
        guard let t = to, !t.trimmingCharacters(in: .whitespaces).isEmpty else {
            return AgentResult(text: "Give to: where to drop it (another tab bar editor.tabs.N or one of its tabs, a folder of Explorer, explorer.root).",
                               isError: true)
        }
        guard case .item(let dst, _) = find(t) else {
            if case .problem(let p) = find(t) { return AgentResult(text: p, isError: true) }
            return AgentResult(text: "There is no control \(t).", isError: true)
        }
        guard let drop = dst.info.drop else {
            return AgentResult(text: "unsupported_action: \(dst.key) doesn't accept drops.", isError: true)
        }
        let end = CGPoint(x: dst.frame.midX, y: dst.frame.midY)
        await AgentPointer.shared.move(to: start, in: w)
        AgentPointer.shared.tap(at: start, in: w, on: src.view)
        await AgentPointer.shared.move(to: end, in: w)
        if ClaudeActivity.shared.halted { return AgentResult(text: AgentTools.stoppedText, isError: true) }
        guard same(src, in: w) != nil, same(dst, in: w) != nil else {
            return AgentResult(text: "The screen changed while dragging: nothing was moved. Look again (get_ui_tree).", isError: true)
        }
        guard drop(payload) else {
            return AgentResult(text: "\(src.key) can't go on \(dst.key) (it's already there, or it doesn't fit).", isError: true)
        }
        AgentPointer.shared.tap(at: end, in: w, on: dst.view)
        try? await Task.sleep(nanoseconds: 450_000_000)
        return AgentResult(text: "Dragged \(src.key) onto \(dst.key)." + changes(since: before, in: w), detail: dst.info.label)
    }

    // MARK: Keyboard shortcuts, pressed like the user

    // "⇧⌘P", "cmd+shift+p", "F5", "shift+F5", "⌥↓" → a KeyCombo
    static func combo(_ text: String) -> KeyCombo? {
        var flags: UIKeyModifierFlags = []
        var rest = text.trimmingCharacters(in: .whitespaces)
        let symbols: [(String, UIKeyModifierFlags)] = [("⌘", .command), ("⇧", .shift), ("⌥", .alternate), ("⌃", .control)]
        for (sym, f) in symbols where rest.contains(sym) {
            flags.insert(f)
            rest = rest.replacingOccurrences(of: sym, with: "")
        }
        var key = ""
        if rest == "-" || rest == "+" {
            key = rest
        } else {
            if rest.hasSuffix("+-") { key = "-"; rest = String(rest.dropLast(2)) }
            for t in rest.lowercased().split(whereSeparator: { "+ ".contains($0) }).map(String.init) {
                switch t {
                case "cmd", "command", "meta": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "alt", "option", "opt": flags.insert(.alternate)
                case "ctrl", "control": flags.insert(.control)
                default: key = t
                }
            }
        }
        let names: [String: String] = ["↑": "up", "↓": "down", "←": "left", "→": "right", "esc": "escape", "⎋": "escape",
                                       "return": "enter", "↩": "enter", "⏎": "enter", "⇥": "tab", "⌫": "backspace",
                                       "delete": "backspace", "arrowup": "up", "arrowdown": "down", "arrowleft": "left",
                                       "arrowright": "right"]
        key = names[key] ?? key
        return key.isEmpty ? nil : KeyCombo(key, flags)
    }

    // "⌘K Z" → its two keys; nil for a single shortcut ("cmd shift p" too: only the last word is a key)
    static func chord(_ text: String) -> [KeyCombo]? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
        guard parts.count == 2, let a = combo(parts[0]), let b = combo(parts[1]), a.mods != 0 else { return nil }
        return [a, b]
    }

    func shortcut(_ keys: String, commands: [PaletteItem]) async -> AgentResult {
        guard let w = AgentUI.targetWindow() else { return AgentResult(text: "Idle Pro isn't on screen.", isError: true) }
        // two keys, one after the other (⌘K Z, ⌘; A): a command of the palette written like that
        if let chord = AgentUI.chord(keys) {
            guard let item = commands.first(where: { $0.shortcut.flatMap({ AgentUI.chord($0) }) == chord }) else {
                return AgentResult(text: "\(keys) does nothing here (list_commands shows the shortcuts).", isError: true)
            }
            let before = Set(items(in: w).map(\.key))
            AgentOverlay.shared.showKeys(chord.map(\.label).joined(separator: " "), in: w)
            item.action()
            try? await Task.sleep(nanoseconds: 400_000_000)
            return AgentResult(text: "Pressed \(keys): \(item.title)." + changes(since: before, in: w), detail: item.title)
        }
        guard let k = AgentUI.combo(keys) else {
            return AgentResult(text: "\(keys) isn't a shortcut: write it like ⇧⌘P, cmd+shift+p, F5 or shift+F5.", isError: true)
        }
        let before = Set(items(in: w).map(\.key))
        AgentOverlay.shared.showKeys(k.label, in: w)
        // 1. the key commands of what has the keyboard, then up to the window (the editor, the debug keys, the menus)
        var r: UIResponder? = AgentUI.firstResponder(in: w) ?? w.rootViewController
        while let responder = r {
            for c in responder.keyCommands ?? [] {
                guard let input = c.input, let action = c.action else { continue }
                let mods = c.modifierFlags.intersection([.command, .shift, .alternate, .control])
                if input.lowercased() == k.input.lowercased() && mods == k.flags {
                    if UIApplication.shared.sendAction(action, to: responder, from: c, for: nil)
                        || UIApplication.shared.sendAction(action, to: nil, from: c, for: nil) {
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        return AgentResult(text: "Pressed \(k.label)" + (c.discoverabilityTitle.map { " (\($0))" } ?? "") + "." +
                                           changes(since: before, in: w), detail: k.label)
                    }
                }
            }
            r = responder.next
        }
        // 2. the keys of the menu bar of iPadOS that open the palette
        let opens: [(String, ExtraCommand)] = [("⇧⌘P", .commandPalette), ("⌘P", .quickOpen), ("⌃G", .goToLine)]
        if let o = opens.first(where: { AgentUI.combo($0.0) == k }) {
            o.1.send()
            try? await Task.sleep(nanoseconds: 400_000_000)
            return AgentResult(text: "Pressed \(k.label)." + changes(since: before, in: w), detail: k.label)
        }
        // 3. a command of the palette with that shortcut
        if let item = commands.first(where: { c in
            guard let s = c.shortcut, AgentUI.chord(s) == nil else { return false }
            return AgentUI.combo(s) == k
        }) {
            item.action()
            try? await Task.sleep(nanoseconds: 400_000_000)
            return AgentResult(text: "Pressed \(k.label): \(item.title)." + changes(since: before, in: w), detail: item.title)
        }
        return AgentResult(text: "\(k.label) does nothing here (no command uses it now). list_commands shows the shortcuts.", isError: true)
    }

    // MARK: Scrolling

    func scroll(direction: String, target: String?, x: Double?, y: Double?, amount: Double) async -> AgentResult {
        guard let w = AgentUI.targetWindow() else { return AgentResult(text: "Idle Pro isn't on screen.", isError: true) }
        var start: UIView?
        var p = CGPoint(x: w.bounds.midX, y: w.bounds.midY)
        if let t = target, !t.trimmingCharacters(in: .whitespaces).isEmpty {
            switch find(t) {
            case .problem(let pr): return AgentResult(text: pr, isError: true)
            case .item(let it, _):
                start = it.view
                p = CGPoint(x: it.frame.midX, y: it.frame.midY)
            }
        } else if let x = x, let y = y {
            let s = lastShot?.scale ?? AgentUI.scale(w)
            p = CGPoint(x: x / s, y: y / s)
            start = w.hitTest(p, with: nil)
        } else {
            return AgentResult(text: "Give target (a control inside what to scroll) or x and y (pixels of app_screenshot).", isError: true)
        }
        let vertical = direction == "up" || direction == "down"
        var v = start
        var sv: UIScrollView?
        while let c = v {
            if let s = c as? UIScrollView, s.isScrollEnabled {
                let room = vertical ? s.contentSize.height + s.adjustedContentInset.top + s.adjustedContentInset.bottom - s.bounds.height
                                    : s.contentSize.width + s.adjustedContentInset.left + s.adjustedContentInset.right - s.bounds.width
                if room > 1 { sv = s; break }
            }
            v = c.superview
        }
        guard let s = sv else {
            return AgentResult(text: "There is nothing to scroll \(direction) there.", isError: true)
        }
        await AgentPointer.shared.move(to: p, in: w)
        let page = (vertical ? s.bounds.height : s.bounds.width) * 0.8 * max(0.1, min(10, amount))
        var o = s.contentOffset
        let minY = -s.adjustedContentInset.top
        let maxY = max(minY, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height)
        let minX = -s.adjustedContentInset.left
        let maxX = max(minX, s.contentSize.width + s.adjustedContentInset.right - s.bounds.width)
        switch direction {
        case "up": o.y = max(minY, o.y - page)
        case "down": o.y = min(maxY, o.y + page)
        case "left": o.x = max(minX, o.x - page)
        default: o.x = min(maxX, o.x + page)
        }
        let before = Set(items(in: w).map(\.key))
        s.setContentOffset(o, animated: true)
        try? await Task.sleep(nanoseconds: 450_000_000)
        let pos: String
        if vertical {
            let pct = maxY > minY ? Int(((o.y - minY) / (maxY - minY)) * 100) : 0
            pos = pct >= 100 ? "at the bottom" : (pct <= 0 ? "at the top" : "\(pct)% down")
        } else {
            let pct = maxX > minX ? Int(((o.x - minX) / (maxX - minX)) * 100) : 0
            pos = pct >= 100 ? "at the right end" : (pct <= 0 ? "at the left end" : "\(pct)% right")
        }
        return AgentResult(text: "Scrolled \(direction): now \(pos)." + changes(since: before, in: w), detail: pos)
    }

    // MARK: Screenshot (with an orange number on every control, if asked)

    func screenshot(marks withMarks: Bool) async -> AgentResult {
        guard let w = AgentUI.targetWindow() else {
            return AgentResult(text: "The window can't be captured now (is Idle Pro on screen?).", isError: true)
        }
        let s = AgentUI.scale(w)
        let list = items(in: w)
        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        let orange = UIColor(red: 0xD8 / 255, green: 0x78 / 255, blue: 0x57 / 255, alpha: 1)
        let img = UIGraphicsImageRenderer(bounds: w.bounds, format: format).image { ctx in
            _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: false)
            guard withMarks else { return }
            let font = UIFont.systemFont(ofSize: 9, weight: .bold)
            for (i, it) in list.enumerated() {
                let f = it.frame.insetBy(dx: 0.5, dy: 0.5)
                orange.withAlphaComponent(0.9).setStroke()
                let box = UIBezierPath(rect: f)
                box.lineWidth = 1
                box.stroke()
                let label = "\(i + 1)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
                let size = label.size(withAttributes: attrs)
                let tag = CGRect(x: f.minX, y: f.minY, width: size.width + 4, height: size.height + 1)
                orange.setFill()
                UIBezierPath(roundedRect: tag, cornerRadius: 2).fill()
                label.draw(at: CGPoint(x: tag.minX + 2, y: tag.minY + 0.5), withAttributes: attrs)
            }
            _ = ctx
        }
        lastShot = Shot(date: Date(), scale: s,
                        items: list.filter { $0.info.role != "window" && !$0.info.isPressMenu }.map { (key: $0.key, frame: $0.frame) }, window: w)
        remember(list)
        // the picture is packed away from the interface, which otherwise stopped for a moment at every screenshot
        let jpeg = await Task.detached(priority: .userInitiated) { img.jpegData(compressionQuality: 0.72)?.base64EncodedString() }.value
        guard let packed = jpeg else { return AgentResult(text: "The window can't be captured now.", isError: true) }
        let size = "\(Int(w.bounds.width * s))×\(Int(w.bounds.height * s))"
        var text = "Screenshot of the Idle Pro window (\(size) pixels: tap_point and scroll use these pixels)."
        if withMarks {
            text += " The orange numbers are the controls: tap_element accepts the number (like \"#3\") or the id.\n"
            text += list.enumerated().map { "#\($0.offset + 1) \($0.element.key) — \($0.element.info.label)" }.joined(separator: "\n")
        }
        return AgentResult(text: text, detail: withMarks ? "\(list.count) controls" : "", images: [packed])
    }

    // MARK: Coverage: what Claude sees and what it doesn't (Developer: Claude Coverage, tool ui_coverage)
    
    struct CoverageGap {
        let frame: CGRect
        let kind: String
        let label: String
    }
    
    // The UIKit parts that can be touched (buttons, text fields, text views, views with a tap) and that no
    // control with an id covers. SwiftUI buttons aren't UIKit views, so for them this is approximate:
    // the script tools/agent_coverage.py checks them in the code before every build.
    func coverageGaps(in w: UIWindow, known: [CGRect]) -> [CoverageGap] {
        var out: [CoverageGap] = []
        let area = w.bounds.width * w.bounds.height
        func covered(_ f: CGRect) -> Bool {
            let c = CGPoint(x: f.midX, y: f.midY)
            return known.contains { $0.insetBy(dx: -4, dy: -4).contains(c) }
        }
        func walk(_ v: UIView, _ depth: Int) {
            guard depth < 80, !v.isHidden, v.alpha > 0.01, v.isUserInteractionEnabled else { return }
            if v is AgentAnchorView || v is AgentPointerView || v is AgentStopBar { return }
            var kind: String?
            if let c = v as? UIControl, c.isEnabled {
                kind = String(describing: Swift.type(of: c))
            } else if let t = v as? UITextView, t.isEditable {
                kind = "text view"
            } else if (v.gestureRecognizers ?? []).contains(where: { g in
                g.isEnabled && (g is UITapGestureRecognizer || g is UILongPressGestureRecognizer)
            }) {
                kind = "tap"
            }
            if let k = kind, let f = visibleFrame(v, w), f.width >= 10, f.height >= 10,
               f.width * f.height < area * 0.35, !covered(f) {
                out.append(CoverageGap(frame: f, kind: k,
                                       label: (v.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            for sub in v.subviews { walk(sub, depth + 1) }
        }
        walk(w, 0)
        // a gap inside another gap is the same thing
        return out.filter { g in !out.contains { o in o.frame != g.frame && o.frame.contains(g.frame) } }
    }
    
    // Screenshot with the controls Claude sees in green and the gaps in red, and the list of both
    func coverage() -> AgentResult {
        guard let w = AgentUI.targetWindow() else {
            return AgentResult(text: "The window can't be captured now (is Idle Pro on screen?).", isError: true)
        }
        let s = AgentUI.scale(w)
        let list = items(in: w)
        let gaps = blocker(w) == nil ? coverageGaps(in: w, known: list.map(\.frame)) : []
        let format = UIGraphicsImageRendererFormat()
        format.scale = s
        let green = UIColor(red: 0.20, green: 0.78, blue: 0.35, alpha: 1)
        let red = UIColor(red: 0.95, green: 0.25, blue: 0.25, alpha: 1)
        let img = UIGraphicsImageRenderer(bounds: w.bounds, format: format).image { _ in
            _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: false)
            for it in list where it.info.role != "window" {
                green.withAlphaComponent(0.9).setStroke()
                let p = UIBezierPath(rect: it.frame.insetBy(dx: 0.5, dy: 0.5))
                p.lineWidth = 1.5
                p.stroke()
            }
            for g in gaps {
                red.withAlphaComponent(0.18).setFill()
                UIBezierPath(rect: g.frame).fill()
                red.setStroke()
                let p = UIBezierPath(rect: g.frame.insetBy(dx: 1, dy: 1))
                p.lineWidth = 2.5
                p.stroke()
            }
        }
        guard let data = img.jpegData(compressionQuality: 0.72) else {
            return AgentResult(text: "The window can't be captured now.", isError: true)
        }
        lastShot = Shot(date: Date(), scale: s,
                        items: list.filter { $0.info.role != "window" && !$0.info.isPressMenu }.map { (key: $0.key, frame: $0.frame) }, window: w)
        let seen = list.filter { $0.info.role != "window" }.count
        var text = gaps.isEmpty
            ? "AI coverage: \(seen) controls on screen, none missing ✓ (green = controls the AI can use)."
            : "AI coverage: \(seen) controls on screen, \(gaps.count) possibly missing (green = the AI can use it, red = no id)."
        if let b = blocker(w) { text += " A system window is open (\(b)): only the user can answer it." }
        if !gaps.isEmpty {
            text += "\nMissing (pixels of the screenshot):\n" + gaps.map { g in
                let f = g.frame
                return "• \(g.kind)\(g.label.isEmpty ? "" : " “" + g.label + "”") at \(Int(f.minX * s)),\(Int(f.minY * s)) \(Int(f.width * s))×\(Int(f.height * s))"
            }.joined(separator: "\n")
        }
        text += "\nOnly UIKit parts can be checked on screen; SwiftUI buttons are checked in the code (tools/agent_coverage.py)."
        return AgentResult(text: text, detail: "\(seen) seen, \(gaps.count) missing", images: [data.base64EncodedString()])
    }
    
    // Developer: Claude Coverage — the same report for the user, in a sheet
    func showCoverage() {
        let r = coverage()
        guard let top = Prompt.topController() else { return }
        let vc = UIViewController()
        vc.view.backgroundColor = UIColor(white: 0.12, alpha: 1)
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        vc.view.addSubview(scroll)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let title = UILabel()
        title.text = "AI coverage"
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textColor = .white
        stack.addArrangedSubview(title)
        let body = UILabel()
        body.numberOfLines = 0
        body.text = r.text
        body.font = .systemFont(ofSize: 13)
        body.textColor = UIColor(white: 0.85, alpha: 1)
        stack.addArrangedSubview(body)
        if let b64 = r.images.first, let d = Data(base64Encoded: b64), let image = UIImage(data: d) {
            let iv = UIImageView(image: image)
            iv.contentMode = .scaleAspectFit
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.heightAnchor.constraint(equalTo: iv.widthAnchor, multiplier: image.size.height / max(1, image.size.width)).isActive = true
            stack.addArrangedSubview(iv)
        }
        let close = UIButton(type: .system)
        close.setTitle("Close", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        close.addAction(UIAction { [weak vc] _ in vc?.dismiss(animated: true) }, for: .touchUpInside)
        close.accessibilityIdentifier = "coverage.close"
        stack.addArrangedSubview(close)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: vc.view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: vc.view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: vc.view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
        ])
        vc.modalPresentationStyle = .pageSheet
        top.present(vc, animated: true)
    }

    // "Toggle Primary Side Bar (⌘B)" → "button.toggle-primary-side-bar"
    static func autoID(_ help: String) -> String? {
        var t = help
        if let i = t.range(of: " (", options: .backwards), t.hasSuffix(")") { t = String(t[..<i.lowerBound]) }
        let slug = t.lowercased().map { c -> Character in (c.isLetter || c.isNumber) ? c : "-" }
        let s = String(slug).split(separator: "-").joined(separator: "-")
        return s.isEmpty ? nil : "button." + s
    }
}

// A tap of Claude in the code editor, like a finger (handleTap): the margin toggles a breakpoint or a fold,
// the text places the cursor
extension CodeTextView {
    func agentTap(at p: CGPoint) -> String {
        let n = lineNumber(atY: p.y)
        if p.x < gutterWidth {
            if p.x >= gutterWidth - GutterView.foldingSpace, foldOfHeader(n) != nil || isFoldable(n) {
                toggleFold(n)
                return "Folded or unfolded the block at line \(n)."
            }
            guard let tap = onGutterTap else { return "Tapped the margin at line \(n): nothing happens there." }
            let had = breakpoints.contains(n)
            tap(n)
            return had ? "Removed the breakpoint at line \(n)." : "Set a breakpoint (red dot) at line \(n)."
        }
        if !folds.isEmpty, let r = foldMarkerRect(n),
           r.insetBy(dx: -6, dy: -6).contains(CGPoint(x: p.x - textContainerInset.left, y: p.y - textContainerInset.top)) {
            toggleFold(n)
            return "Opened the folded block at line \(n)."
        }
        if isEditable && !isFirstResponder { _ = becomeFirstResponder() }
        guard let pos = closestPosition(to: p) else { return "Couldn't place the cursor there." }
        selectedTextRange = textRange(from: pos, to: pos)
        let offset = self.offset(from: beginningOfDocument, to: pos)
        let ns = textStorage.string as NSString
        let before = ns.substring(to: min(max(0, offset), ns.length))
        let col = (before.components(separatedBy: "\n").last ?? "").count + 1
        return "Placed the cursor at line \(before.components(separatedBy: "\n").count), column \(col)."
    }
}

// MARK: - The orange pointer (where Claude taps)

final class AgentPointerView: UIView {
    // the color of the AI at work (Claude orange, local AI purple…)
    static var orange: UIColor { AIAgent.current.uiColor }
    private let arrow = UIImageView()
    private let nameTag = UILabel(frame: CGRect(x: 11, y: 17, width: 38, height: 13))
    private(set) var agent: AIAgent?
    // where the tip of the arrow is in the view: this point goes on the control
    static let tip = CGPoint(x: 2, y: 2)
    private static var full: Bool { AICursor.current == .full }
    private var shown = ""               // what it was drawn for (AI, level)

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 52, height: 32))
        isUserInteractionEnabled = false
        backgroundColor = .clear
        // Tommaso's cursor (Assets: ClaudeCursor): an orange arrow with rounded corners and a white border
        // the size of the pointer of iPadOS 26 (about 15×20 pt)
        arrow.frame = CGRect(x: 0, y: 0, width: 15, height: 20)
        arrow.contentMode = .scaleAspectFit
        addSubview(arrow)
        // and the label with Claude's name, under the arrow on the right
        nameTag.font = .systemFont(ofSize: 8.5, weight: .semibold)
        nameTag.textAlignment = .center
        nameTag.layer.cornerRadius = 6.5
        nameTag.layer.masksToBounds = true
        nameTag.layer.borderWidth = 1
        nameTag.layer.borderColor = UIColor.white.cgColor
        addSubview(nameTag)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1.5)
        apply(AIAgent.current)
    }

    // the cursor and the label of an AI (Claude: Tommaso's cursor; the others: an arrow in their color)
    // In the full level it also glows in the color of the AI (same size, same label: what it is doing is in the bar with Stop)
    func apply(_ a: AIAgent) {
        let full = AgentPointerView.full
        let key = "\(a.rawValue)|\(full)"
        guard key != shown else { return }
        shown = key
        agent = a
        arrow.image = a.cursor()
        nameTag.text = a.name
        nameTag.textColor = a.uiTextOnColor
        nameTag.backgroundColor = a.uiColor
        let w = max(38, ceil((a.name as NSString).size(withAttributes: [.font: nameTag.font as Any]).width) + 12)
        nameTag.frame = CGRect(x: 11, y: 17, width: w, height: 13)
        frame.size = CGSize(width: max(52, 11 + w + 3), height: 32)
        layer.shadowColor = full ? a.uiColor.cgColor : UIColor.black.cgColor
        layer.shadowOpacity = full ? 0.8 : 0.4
        layer.shadowRadius = full ? 6 : 3
        layer.shadowOffset = full ? .zero : CGSize(width: 0, height: 1.5)
    }

    // near the right edge of the window the label goes to the left of the arrow
    func placeLabel(left: Bool) {
        nameTag.frame.origin.x = left ? 4 - nameTag.frame.width : 11
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

// The ring of a tap. The tap itself can move the interface (a panel opens, the terminal scrolls) or close what was
// tapped: the ring goes with its control, and leaves at once when the control isn't there any more
final class AgentTapRing: UIView {
    private weak var target: UIView?
    private weak var window_: UIWindow?
    private let tied: Bool
    private var offset = CGPoint.zero        // from the corner of the control
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var gone: CFTimeInterval?
    private static let length: CFTimeInterval = 0.35

    init(at p: CGPoint, on target: UIView?, color: UIColor, in w: UIWindow) {
        self.target = target
        self.window_ = w
        self.tied = target != nil
        super.init(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        center = p
        if let t = target {
            let o = t.convert(CGPoint.zero, to: w)
            offset = CGPoint(x: p.x - o.x, y: p.y - o.y)
        }
        isUserInteractionEnabled = false
        layer.cornerRadius = 20
        layer.borderWidth = 2
        layer.borderColor = color.cgColor
        backgroundColor = color.withAlphaComponent(0.2)
        transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func start() {
        began = CACurrentMediaTime()
        let l = CADisplayLink(target: self, selector: #selector(step))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func step() {
        let now = CACurrentMediaTime()
        let t = min(1, (now - began) / AgentTapRing.length)
        var fade = 1 - t * t
        if tied, gone == nil {
            if let v = target, let w = window_, v.window === w, !v.isHidden {
                let o = v.convert(CGPoint.zero, to: w)
                center = CGPoint(x: o.x + offset.x, y: o.y + offset.y)
            } else {
                gone = now
            }
        }
        if let g = gone { fade *= max(0, 1 - (now - g) / 0.1) }
        let k = 0.3 + 0.9 * (1 - (1 - t) * (1 - t))
        transform = CGAffineTransform(scaleX: k, y: k)
        alpha = CGFloat(fade)
        if t >= 1 || fade <= 0 || superview == nil {
            link?.invalidate()               // the link keeps the ring alive until here
            link = nil
            removeFromSuperview()
        }
    }
}

@MainActor
final class AgentPointer: NSObject {
    static let shared = AgentPointer()
    private var view: AgentPointerView?
    private var hiding: DispatchWorkItem?
    // what the pointer is on: if it moves the pointer goes with it, if it goes away the pointer leaves
    // (it stayed there, and seemed to point to whatever came under it)
    private weak var held: UIView?
    private weak var heldWindow: UIWindow?
    private var heldID = ""
    private var heldOffset = CGPoint.zero
    private var lost: CFTimeInterval?
    private var link: CADisplayLink?

    // moves the pointer (its tip) to a point of the window, and waits for the move; on: what is there; left: a menu opens
    // there, the name of the AI must not cover it
    func move(to p: CGPoint, in w: UIWindow, on target: UIView? = nil, left: Bool = false) async {
        letGo()
        guard AICursor.current != .off else { hide(); return }
        let v = view ?? AgentPointerView(frame: .zero)
        view = v
        v.apply(AIAgent.current)
        v.placeLabel(left: left || p.x + v.frame.width + 6 > w.bounds.width)
        hiding?.cancel()
        if v.superview !== w {
            v.removeFromSuperview()
            w.addSubview(v)
            v.alpha = 0
            v.frame.origin = CGPoint(x: p.x + 36 - AgentPointerView.tip.x, y: p.y + 36 - AgentPointerView.tip.y)
        }
        w.bringSubviewToFront(v)
        AgentOverlay.shared.bringBarToFront(in: w)
        // it leaves gently and slows down on the control, without going past it; a long way takes a little longer
        let way = hypot(p.x - AgentPointerView.tip.x - v.frame.minX, p.y - AgentPointerView.tip.y - v.frame.minY)
        let time = 0.28 + min(0.3, Double(way) / 2400)
        let move = UIViewPropertyAnimator(duration: time, controlPoint1: CGPoint(x: 0.35, y: 0), controlPoint2: CGPoint(x: 0.15, y: 1)) {
            v.alpha = 1
            v.frame.origin = CGPoint(x: p.x - AgentPointerView.tip.x, y: p.y - AgentPointerView.tip.y)
        }
        move.startAnimation()
        try? await Task.sleep(nanoseconds: UInt64((time + 0.03) * 1_000_000_000))
        if let t = target { hold(t, at: p, in: w) }
        scheduleHide()
    }

    // the ring of a tap: short, and tied to what was tapped (on)
    func tap(at p: CGPoint, in w: UIWindow, on target: UIView? = nil) {
        guard AICursor.current != .off else { return }
        let r = AgentTapRing(at: p, on: target, color: AgentPointerView.orange, in: w)
        if let v = view, v.superview === w { w.insertSubview(r, belowSubview: v) } else { w.addSubview(r) }
        r.start()
        if let t = target { hold(t, at: p, in: w) }
        scheduleHide()
    }

    private func hold(_ t: UIView, at p: CGPoint, in w: UIWindow) {
        guard t.window === w else { return }
        held = t
        heldWindow = w
        heldID = (t as? AgentAnchorView)?.info.id ?? ""
        let o = t.convert(CGPoint.zero, to: w)
        heldOffset = CGPoint(x: p.x - o.x, y: p.y - o.y)
        lost = nil
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(follow))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    private func letGo() {
        link?.invalidate()
        link = nil
        held = nil
        lost = nil
    }

    @objc private func follow() {
        guard let v = view, v.alpha > 0, let w = heldWindow, v.superview === w else { letGo(); return }
        if let t = held, t.window === w, AgentUI.shared.visibleFrame(t, w) != nil {
            lost = nil
            let o = t.convert(CGPoint.zero, to: w)
            let to = CGPoint(x: o.x + heldOffset.x - AgentPointerView.tip.x, y: o.y + heldOffset.y - AgentPointerView.tip.y)
            if hypot(to.x - v.frame.minX, to.y - v.frame.minY) > 0.5 { v.frame.origin = to }
            return
        }
        // drawn again (the same id, only one): the pointer passes to the new one
        let now = CACurrentMediaTime()
        guard let since = lost else {
            lost = now
            if !heldID.isEmpty {
                let twins = AgentUI.shared.items(in: w).filter { $0.info.id == heldID }
                if twins.count == 1 { held = twins[0].view }
            }
            return
        }
        // gone: a moment to see the tap, then the pointer leaves too
        if now - since > 0.35 { letGo(); hide() }
    }

    // full level: a line of light goes down the window (the AI looked at the screen)
    func sweep(in w: UIWindow) {
        guard AICursor.current == .full else { return }
        let bar = UIView(frame: CGRect(x: 0, y: -60, width: w.bounds.width, height: 60))
        bar.isUserInteractionEnabled = false
        let g = CAGradientLayer()
        g.frame = bar.bounds
        g.colors = [UIColor.clear.cgColor, AgentPointerView.orange.withAlphaComponent(0.12).cgColor]
        bar.layer.addSublayer(g)
        w.addSubview(bar)
        UIView.animate(withDuration: 0.8, delay: 0, options: [.curveEaseInOut]) {
            bar.frame.origin.y = w.bounds.height
        } completion: { _ in bar.removeFromSuperview() }
    }

    func hide() {
        hiding?.cancel()
        letGo()
        guard let v = view else { return }
        UIView.animate(withDuration: 0.3) { v.alpha = 0 }
    }

    private func scheduleHide() {
        hiding?.cancel()
        let h = DispatchWorkItem { [weak self] in self?.hide() }
        hiding = h
        DispatchQueue.main.asyncAfter(deadline: .now() + (AICursor.current == .full ? 8 : 4), execute: h)
    }
}

// MARK: - The bar with Stop, over everything while Claude works

final class AgentStopBar: UIView {
    private let icon = UIImageView(image: AIAgent.current.logo(size: 15))
    private var agent: AIAgent = AIAgent.current
    private let label = UILabel()
    private let button = UIButton(type: .system)
    private let progress = UIProgressView(progressViewStyle: .bar)
    private let list = UILabel()                  // the whole plan, over the bar (tap the bar to open it)
    private let listBox = UIView()
    private var halted = false
    private var expanded = false
    private var steps: [String] = []
    private var step = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = UIColor(red: 0.13, green: 0.13, blue: 0.135, alpha: 0.97)
        layer.cornerRadius = 15
        layer.borderWidth = 1
        layer.borderColor = AgentPointerView.orange.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 2)
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12)
        label.textColor = UIColor(white: 0.86, alpha: 1)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isUserInteractionEnabled = true
        label.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleList)))
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        button.backgroundColor = AgentPointerView.orange
        button.layer.cornerRadius = 10
        button.contentEdgeInsets = UIEdgeInsets(top: 2, left: 12, bottom: 2, right: 12)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in self?.tapped() }, for: .primaryActionTriggered)
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.progressTintColor = AgentPointerView.orange
        progress.trackTintColor = UIColor(white: 1, alpha: 0.12)
        progress.isHidden = true
        addSubview(icon)
        addSubview(label)
        addSubview(button)
        addSubview(progress)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 15),
            icon.heightAnchor.constraint(equalToConstant: 15),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            button.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 10),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.heightAnchor.constraint(equalToConstant: 22),
            progress.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            progress.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            progress.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            progress.heightAnchor.constraint(equalToConstant: 2),
        ])
        // the list of the steps
        listBox.translatesAutoresizingMaskIntoConstraints = false
        listBox.backgroundColor = backgroundColor
        listBox.layer.cornerRadius = 10
        listBox.layer.borderWidth = 1
        listBox.layer.borderColor = UIColor(white: 1, alpha: 0.15).cgColor
        list.translatesAutoresizingMaskIntoConstraints = false
        list.numberOfLines = 0
        list.font = .systemFont(ofSize: 12)
        list.textColor = UIColor(white: 0.86, alpha: 1)
        listBox.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: listBox.topAnchor, constant: 10),
            list.bottomAnchor.constraint(equalTo: listBox.bottomAnchor, constant: -10),
            list.leadingAnchor.constraint(equalTo: listBox.leadingAnchor, constant: 12),
            list.trailingAnchor.constraint(equalTo: listBox.trailingAnchor, constant: -12),
            list.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // steps: the plan of Claude (empty: none); step: the one in progress, from 1 (past the last: finished)
    func show(in w: UIWindow, halted: Bool, text: String, steps: [String] = [], step: Int = 0) {
        if agent != AIAgent.current {
            // another AI is at work: its logo and its color
            agent = AIAgent.current
            icon.image = agent.logo(size: 15)
            layer.borderColor = agent.uiColor.cgColor
            button.backgroundColor = agent.uiColor
            button.setTitleColor(agent.uiTextOnColor, for: .normal)
            progress.progressTintColor = agent.uiColor
        }
        self.halted = halted
        self.steps = steps
        self.step = step
        label.text = text + (steps.isEmpty ? "" : "  ⌃")
        progress.isHidden = steps.isEmpty
        if !steps.isEmpty { progress.setProgress(Float(min(max(step - 1, 0), steps.count)) / Float(steps.count), animated: true) }
        button.setTitle(halted ? "Resume" : "Stop", for: .normal)
        button.accessibilityLabel = halted ? "Let \(agent.name) work again" : "Stop \(agent.name)"
        if superview !== w {
            removeFromSuperview()
            alpha = 0
            w.addSubview(self)
            NSLayoutConstraint.activate([
                centerXAnchor.constraint(equalTo: w.centerXAnchor),
            ])
            low = bottomAnchor.constraint(equalTo: w.bottomAnchor)
            low?.isActive = true
        }
        w.bringSubviewToFront(self)
        keepOverKeyboard()
        refreshList()
        UIView.animate(withDuration: 0.2) { self.alpha = 1 }
    }

    func hide() {
        guard superview != nil else { return }
        listBox.removeFromSuperview()
        expanded = false
        UIView.animate(withDuration: 0.25, animations: { self.alpha = 0 }) { _ in
            if self.alpha < 0.01 { self.removeFromSuperview() }
        }
    }

    // over the keyboard on screen, which hid the Stop button (the keyboard guide of a window doesn't follow it)
    private var low: NSLayoutConstraint?
    func keepOverKeyboard() {
        guard let w = superview as? UIWindow else { return }
        let c = -(max(w.safeAreaInsets.bottom, ScreenKeyboard.shared.cover) + 34)
        guard low?.constant != c else { return }
        low?.constant = c
        if alpha > 0 { UIView.animate(withDuration: 0.2) { w.layoutIfNeeded() } }
    }

    @objc private func toggleList() {
        guard !steps.isEmpty else { return }
        expanded.toggle()
        refreshList()
    }

    // ✓ done · ▶ in progress · ○ to do
    private func refreshList() {
        guard expanded, !steps.isEmpty, let w = superview else { listBox.removeFromSuperview(); return }
        list.text = steps.enumerated().map { i, t in
            let n = i + 1
            return (n < step ? "✓  " : (n == step ? "▶  " : "○  ")) + "\(n). " + t
        }.joined(separator: "\n")
        if listBox.superview !== w {
            listBox.removeFromSuperview()
            w.addSubview(listBox)
            NSLayoutConstraint.activate([
                listBox.centerXAnchor.constraint(equalTo: centerXAnchor),
                listBox.bottomAnchor.constraint(equalTo: topAnchor, constant: -6),
            ])
        }
        w.bringSubviewToFront(listBox)
    }

    private func tapped() {
        if halted { ClaudeActivity.shared.resume() } else { ClaudeActivity.shared.stop() }
    }
}

@MainActor
final class AgentOverlay {
    static let shared = AgentOverlay()
    private let bar = AgentStopBar(frame: .zero)
    private var observer: NSObjectProtocol?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        observer = NotificationCenter.default.addObserver(forName: .claudeActivityChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AgentOverlay.shared.update() }
        }
    }

    func update() {
        let a = ClaudeActivity.shared
        // the bar stays while there is a plan, also while Claude thinks between two tools
        guard a.working || a.halted || !a.plan.isEmpty else { bar.hide(); return }
        guard let w = AgentUI.targetWindow() else { return }
        let who = AIAgent.current.name
        var text = a.halted ? "\(who) stopped" : (a.doing ?? "\(who) is working")
        if !a.plan.isEmpty && !a.halted {
            let n = a.plan.count
            text = a.planStep > n ? "\(who) finished · \(n) of \(n)"
                : "Step \(max(a.planStep, 1)) of \(n) · " + a.plan[max(a.planStep, 1) - 1]
        }
        bar.show(in: w, halted: a.halted, text: text, steps: a.plan, step: a.planStep)
    }

    func keyboardMoved() { bar.keepOverKeyboard() }

    func bringBarToFront(in w: UIWindow) {
        if bar.superview === w { w.bringSubviewToFront(bar) }
    }

    // the keys Claude pressed, for a moment over the bar (like the screencast mode of VS Code)
    func showKeys(_ label: String, in w: UIWindow) {
        let l = UILabel()
        l.text = "  " + label + "  "
        l.font = .systemFont(ofSize: 22, weight: .semibold)
        l.textColor = .white
        l.backgroundColor = UIColor(white: 0.12, alpha: 0.92)
        l.layer.cornerRadius = 10
        l.layer.masksToBounds = true
        l.layer.borderWidth = 1
        l.layer.borderColor = AgentPointerView.orange.cgColor
        l.sizeToFit()
        l.frame.size.height = 44
        l.center = CGPoint(x: w.bounds.midX, y: w.bounds.maxY - max(w.safeAreaInsets.bottom, ScreenKeyboard.shared.cover) - 100)
        l.isUserInteractionEnabled = false
        w.addSubview(l)
        UIView.animate(withDuration: 0.3, delay: 1.0, options: []) { l.alpha = 0 } completion: { _ in l.removeFromSuperview() }
    }
}

extension Notification.Name {
    static let claudeActivityChanged = Notification.Name("idle.claudeActivityChanged")
    static let claudeStop = Notification.Name("idle.claudeStop")
}

// MARK: - Asking the user before something that can't be undone (delete, discard, publish)

@MainActor
enum AgentConfirm {
    private final class Pending {
        var done = false
        let c: CheckedContinuation<Choice, Never>
        var card: QuestionController?
        init(_ c: CheckedContinuation<Choice, Never>) { self.c = c }
    }
    enum Choice { case no, once, always }
    private static var pending: [String: Pending] = [:]

    // The alert in the app and, when Idle Pro isn't in front, a notification with Allow / Don't Allow
    static func ask(_ title: String, _ detail: String, agent: AIAgent? = AIAgent.current) async -> Bool {
        await choose(title, detail, always: nil, agent: agent) != .no
    }

    // always: the title of one more button, for "yes, and don't ask any more" (the tools of the MCP servers)
    static func choose(_ title: String, _ detail: String, always: String?, agent: AIAgent? = AIAgent.current) async -> Choice {
        let w = AgentUI.targetWindow()
        var top = w?.rootViewController
        while let p = top?.presentedViewController { top = p }
        // another question for the user is already open
        let canAlert = top != nil && !(top is UIAlertController) && !(((top as? QuestionController)?.model.question.userOnly) ?? false)
        let inFront = UIApplication.shared.applicationState == .active
        if !canAlert && inFront { return .no }
        AgentPointer.shared.hide()
        let id = UUID().uuidString
        // Stop while the question is open: it goes away
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Choice, Never>) in
                let p = Pending(c)
                pending[id] = p
                if canAlert {
                    var q = AppQuestion(title: title, message: detail, button: always == nil ? "Allow" : "Allow Once", cancel: "Don't Allow", userOnly: true,
                                        agent: agent, onCancel: { answer(id, .no) }) { _ in answer(id, .once) }
                    q.second = always
                    q.onSecond = { answer(id, .always) }
                    p.card = q.ask()
                }
                AgentNotifier.shared.post(id: id, title: title, body: detail)
                // no answer in 2 minutes: no
                DispatchQueue.main.asyncAfter(deadline: .now() + 120) { answer(id, .no) }
                if Task.isCancelled { answer(id, .no) }
            }
        } onCancel: {
            Task { @MainActor in answer(id, .no) }
        }
    }

    // from the card, the notification or the timeout: the first answer counts
    static func answer(_ id: String, _ ok: Bool) { answer(id, ok ? .once : .no) }

    static func answer(_ id: String, _ choice: Choice) {
        guard let p = pending[id], !p.done else { return }
        p.done = true
        pending[id] = nil
        p.card?.finish(choice != .no)          // nothing if the answer came from the card
        AgentNotifier.shared.remove(id)
        p.c.resume(returning: choice)
    }
}

// MARK: - Notifications: "Claude needs you" with Allow / Don't Allow, also with Idle Pro in the background

final class AgentNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AgentNotifier()
    static let category = "idle.claude.confirm"
    private var started = false
    private var asked = false

    // the actions of the notification, and Idle Pro as the one that answers them
    func start() {
        guard !started else { return }
        started = true
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        let allow = UNNotificationAction(identifier: "allow", title: "Allow", options: [])
        let deny = UNNotificationAction(identifier: "deny", title: "Don't Allow", options: [.destructive])
        let open = UNNotificationAction(identifier: "open", title: "Open Idle Pro", options: [.foreground])
        c.setNotificationCategories([UNNotificationCategory(identifier: AgentNotifier.category, actions: [allow, deny, open],
                                                            intentIdentifiers: [], options: [])])
    }

    // the permission is asked the first time Claude works (with the app in front, where the question can be seen)
    func prepare() {
        start()
        guard !asked, UIApplication.shared.applicationState == .active else { return }
        asked = true
        let c = UNUserNotificationCenter.current()
        c.getNotificationSettings { s in
            if s.authorizationStatus == .notDetermined {
                c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
            }
        }
    }

    func post(id: String, title: String, body: String) {
        start()
        // in front the alert is enough
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(AIAgent.current.name) needs you"
        content.subtitle = title
        content.body = body + " Long press: Allow / Don't Allow."
        content.categoryIdentifier = AgentNotifier.category
        content.sound = .default
        content.interruptionLevel = .active
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // a notification that only informs (the end of a plan), when Idle Pro isn't in front
    func postInfo(title: String, body: String) {
        start()
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func remove(_ id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                switch action {
                case "allow": AgentConfirm.answer(id, true)
                case "deny": AgentConfirm.answer(id, false)
                default: break      // "Open Idle Pro" or a tap: the alert is waiting in the app
                }
            }
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

// MARK: - The tools of computer use

extension AgentTools {
    static let stoppedText = "The user pressed Stop in Idle Pro. Stop now: don't call more tools, and wait for new instructions from the user."

    static let uiSpecs: [Spec] = [
        Spec(name: "get_ui_tree",
             description: "Computer use: the controls of Idle Pro visible now that Claude can use like the user — number, id, role, label, state (selected, disabled, can't be used yet, asks the user first), text of fields, and where (x, y, width×height in the pixels of app_screenshot). Use the id (best) or the number with tap_element. When a menu, the Command Palette, Settings, a window (Accounts, Python versions, Git, Visualize, About…) or a sheet is open, only its controls are listed (the rest is under it); in sheets the buttons without an id may appear as a11y:<label>. System alerts and pickers are only for the user. scope: only the controls whose id or label contains this text (like \"explorer\", \"debug\", \"tab\", \"menuitem\", \"settings\").",
             schema: schema(["scope": str("Optional filter, like explorer, editor, panel, debug, status")], [])),
        Spec(name: "tap_element",
             description: "Computer use: tap a control of Idle Pro like the user, by its id from get_ui_tree (like activity.explorer, editor.run, panel.tab:terminal, explorer.file:main.py, debug.stepOver, menu:menubar.File then menuitem:New File…, palette.item:<title>, settings.minimap) or its number (#12). The user sees an orange pointer go there. Returns what appeared or disappeared. Prefer the direct tools (edit_file, run_file, debug…) when one does the job; use this for the rest of the interface, or to show the user how. Answers unsupported_action if that control can't be used yet; controls that delete or publish ask the user first.",
             schema: schema(["element": str("The id, like editor.run, or the number like #12")], ["element"])),
        Spec(name: "tap_point",
             description: "Computer use: tap a point of the last app_screenshot (its pixels), for something without an id. Refused if that part of the screen changed after the screenshot: then take a new one. In the code editor (editor.code:…) a tap places the cursor; in its left margin, before the line numbers, it sets or removes a breakpoint (red dot), like a finger.",
             schema: schema(["x": int("Pixels from the left of the screenshot"), "y": int("Pixels from the top")], ["x", "y"])),
        Spec(name: "type_text",
             description: "Computer use: type text like the user. target: a field from get_ui_tree (like terminal.input, search.query, explorer.name) — the text is added to what it says (replace true: it replaces it); submit true also presses Return (runs a terminal command, confirms a name). Without target the text goes where the keyboard is (the code editor at the cursor, after tap_point or editor cursor). To change code prefer edit_file.",
             schema: schema(["text": str(), "target": str("Optional: the id of a field"),
                             "replace": bool("Replace what the field says (default false: add)"),
                             "submit": bool("Press Return after typing"),
                             "slowly": bool("One key at a time like a keyboard (at most 400 characters): in the code editor brackets close by themselves, lines indent and the suggestions open; it also says how long each key took. Default false: the text goes in as it is")], ["text"])),
        Spec(name: "press_key",
             description: "Computer use: press a key where the keyboard is, or in a field (target): return, tab, backspace, escape. In the code editor they work like the user's: Return indents the new line, or takes the suggestion if the list is open (escape closes it).",
             schema: schema(["key": choice(["return", "tab", "backspace", "escape"]), "target": str("Optional: the id of a field")], ["key"])),
        Spec(name: "long_press",
             description: "Computer use: long press a control like a finger, to open its menu (the right-click menu of VS Code): a file of Explorer (Open to the Side, Rename…, Delete), a tab (Close Others, Split Right…), the gear (Manage)… Its items then appear as menuitem:<title> for tap_element. Controls whose menu exists are listed with \"has a menu\" or as <id>/menu.",
             schema: schema(["element": str("The id, like explorer.file:main.py, or the number like #12")], ["element"])),
        Spec(name: "drag",
             description: "Computer use: drag like a finger. A tab (editor.tab:…) onto another editor group (editor.tabs.N or one of its tabs) moves it there; a file or folder of Explorer onto a folder (explorer.folder:…) or onto explorer.root moves it; a sash (sash.sideBar, sash.panel, sash.secondarySideBar, sash.editorGroup.N between split editors, sash.editorGrid.columns / .rows) with dx (left/right) or dy (up/down) in pixels of app_screenshot resizes. get_ui_tree marks what \"can be dragged\" and what \"accepts drops\".",
             schema: schema(["from": str("The id of what to drag"), "to": str("The id where to drop it"),
                             "dx": int("For a sash: pixels right (+) or left (−)"), "dy": int("For a sash: pixels down (+) or up (−)")],
                            ["from"])),
        Spec(name: "press_shortcut",
             description: "Computer use: press a keyboard shortcut of Idle Pro like the user with a keyboard: ⇧⌘P (Command Palette), ⌘B (side bar), ⌘J (panel), ⌘P (Go to File), F5 / ⇧F5 / F10 / F11 (debug), ⌘/ (comment), ⌥↓ (move line)… Also written cmd+shift+p. It goes to what has the keyboard (the editor, the terminal) and then to the whole app. The user sees the keys on screen.",
             schema: schema(["keys": str("Like ⇧⌘P, cmd+shift+p, F5")], ["keys"])),
        Spec(name: "set_plan",
             description: "Show the user your plan for a task of more than 3 steps: the bar at the bottom of Idle Pro says \"Step 3 of 8 · …\" with a progress line, and tapping it lists the steps (✓ done, ▶ now, ○ to do). First call: steps (one per line). Then current = the step you start now (from 1). At the end finished true (the user gets a notification if not in Idle Pro). clear true removes the plan.",
             schema: schema(["steps": str("The steps, one per line (first call, or to change the plan)"),
                             "current": int("The step you are doing now, from 1"),
                             "finished": bool("The plan is done"), "clear": bool("Remove the plan")], [])),
        Spec(name: "wait_for",
             description: "Wait without polling: until the running program finishes (program_finished), until the terminal prints a text (terminal_text, text = what to wait for, like \"Successfully installed\"), until a control is on screen (element, text = its id, like debug.continue when the debugger stops) or gone (element_gone), or just some seconds (seconds). timeout in seconds (default 60, at most 120). Returns at once when it happens, with the last lines of the terminal.",
             schema: schema(["condition": choice(["program_finished", "terminal_text", "element", "element_gone", "seconds"]),
                             "text": str("The text or the id to wait for"),
                             "timeout": int("Seconds (default 60, max 120)")], ["condition"])),
        Spec(name: "ui_coverage",
             description: "Check what you can't reach: a screenshot of Idle Pro with the controls you can use in green and the touchable parts without an id in red, with the list of the red ones (pixels of the screenshot). Use it when a control you need isn't in get_ui_tree, or when the user asks to check the coverage of the computer use. SwiftUI buttons can only be checked in the code (tools/agent_coverage.py), so red here means UIKit parts.",
             schema: schema([:], [])),
        Spec(name: "scroll",
             description: "Computer use: scroll a list, the editor, the terminal… target: a control inside what to scroll (like explorer.file:main.py), or x and y in the pixels of app_screenshot. amount: pages (default 1).",
             schema: schema(["direction": choice(["up", "down", "left", "right"]), "target": str(),
                             "x": int(), "y": int(), "amount": int("Pages (default 1)")], ["direction"])),
    ]

    static func uiTitle(_ name: String, _ input: [String: Any]) -> String? {
        switch name {
        case "get_ui_tree": return "Looked at the controls on screen"
        case "ui_coverage": return "Checked the coverage of the computer use"
        case "tap_element": return "Tapped " + (input["element"] as? String ?? "a control")
        case "tap_point": return "Tapped a point of the screen"
        case "long_press": return "Long pressed " + (input["element"] as? String ?? "a control")
        case "type_text": return "Typed \"" + String((input["text"] as? String ?? "").prefix(40)) + "\""
        case "press_key": return "Pressed " + (input["key"] as? String ?? "a key")
        case "scroll": return "Scrolled " + (input["direction"] as? String ?? "")
        case "drag": return "Dragged " + (input["from"] as? String ?? "") + ((input["to"] as? String).map { " onto " + $0 } ?? "")
        case "press_shortcut": return "Pressed " + (input["keys"] as? String ?? "a shortcut")
        case "set_plan":
            if input["clear"] as? Bool == true { return "Removed the plan" }
            if input["finished"] as? Bool == true { return "Finished the plan" }
            if let c = AgentTools.number(input["current"]) { return "Step \(Int(c)) of the plan" }
            return "Made a plan"
        case "wait_for": return "Waited: " + (input["condition"] as? String ?? "")
        default: return nil
        }
    }

    func performUI(_ name: String, _ input: [String: Any]) async -> AgentResult? {
        let ui = AgentUI.shared
        switch name {
        case "get_ui_tree":
            return ui.tree(scope: input["scope"] as? String ?? "")
        case "ui_coverage":
            return ui.coverage()
        case "tap_element":
            return await ui.tap(input["element"] as? String ?? "")
        case "long_press":
            return await ui.longPress(input["element"] as? String ?? "")
        case "tap_point":
            guard let x = AgentTools.number(input["x"]), let y = AgentTools.number(input["y"]) else {
                return AgentResult(text: "Give x and y (pixels of app_screenshot).", isError: true)
            }
            return await ui.tapPoint(x: x, y: y)
        case "type_text":
            return await ui.type(input["text"] as? String ?? "", target: input["target"] as? String,
                                 replace: input["replace"] as? Bool ?? false, submit: input["submit"] as? Bool ?? false,
                                 slowly: input["slowly"] as? Bool ?? false, editor: editor)
        case "press_key":
            return await ui.press(input["key"] as? String ?? "", target: input["target"] as? String)
        case "drag":
            return await ui.drag(from: input["from"] as? String ?? "", to: input["to"] as? String,
                                 dx: AgentTools.number(input["dx"]), dy: AgentTools.number(input["dy"]))
        case "press_shortcut":
            return await ui.shortcut(input["keys"] as? String ?? "", commands: commands?() ?? [])
        case "set_plan":
            let steps = (input["steps"] as? String)?.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .map { $0.replacingOccurrences(of: #"^(\d+[.)]|[-•*])\s*"#, with: "", options: .regularExpression) }
                .filter { !$0.isEmpty }
            let a = ClaudeActivity.shared
            a.setPlan(steps: steps, current: AgentTools.number(input["current"]).map { Int($0) },
                      finished: input["finished"] as? Bool ?? false, clear: input["clear"] as? Bool ?? false)
            if a.plan.isEmpty { return AgentResult(text: "No plan now.") }
            let n = a.plan.count
            return AgentResult(text: a.planStep > n ? "Plan finished (\(n) of \(n)): the user sees it."
                               : "The user sees: Step \(a.planStep) of \(n) · \(a.plan[a.planStep - 1])",
                               detail: "\(min(a.planStep, n))/\(n)")
        case "wait_for":
            return await waitFor(input)
        case "scroll":
            return await ui.scroll(direction: input["direction"] as? String ?? "down", target: input["target"] as? String,
                                   x: AgentTools.number(input["x"]), y: AgentTools.number(input["y"]),
                                   amount: AgentTools.number(input["amount"]) ?? 1)
        default:
            return nil
        }
    }

    // MARK: wait_for: the app tells Claude when something happens, instead of screenshots again and again

    func waitFor(_ input: [String: Any]) async -> AgentResult {
        let cond = input["condition"] as? String ?? "program_finished"
        let text = (input["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let timeout = min(120, max(1, AgentTools.number(input["timeout"]) ?? 60))
        let start = Date()
        let lastSeen = py?.term.lines.last?.id
        if (cond == "terminal_text" || cond == "element" || cond == "element_gone") && text.isEmpty {
            return AgentResult(text: "Give text: what to wait for.", isError: true)
        }
        if cond == "program_finished" && py?.running != true && py?.debug == nil {
            return AgentResult(text: "No program is running now." + tail(), detail: "not running")
        }
        // new terminal lines since the call
        func newLines() -> [String] {
            let all = py?.term.lines ?? []
            if let id = lastSeen, let i = all.lastIndex(where: { $0.id == id }) { return all[(i + 1)...].map(\.text) }
            return lastSeen == nil ? all.map(\.text) : []
        }
        func met() -> String? {
            switch cond {
            case "program_finished":
                return py?.running == false && py?.debug == nil ? "The program finished." : nil
            case "terminal_text":
                // the question of a program that waits for input isn't a line yet
                if let q = py?.term.inputPrompt, q.localizedCaseInsensitiveContains(text) { return "The program asks: " + q }
                return newLines().first { $0.localizedCaseInsensitiveContains(text) }.map { "The terminal printed: " + $0 }
            case "element", "element_gone":
                guard let w = AgentUI.targetWindow() else { return nil }
                let here = AgentUI.shared.items(in: w).contains { $0.key == text || $0.info.id == text || $0.key.hasPrefix(text) }
                return cond == "element" ? (here ? "\(text) is on screen." : nil) : (here ? nil : "\(text) is gone.")
            default:
                return nil
            }
        }
        while true {
            if ClaudeActivity.shared.halted { return AgentResult(text: AgentTools.stoppedText, isError: true) }
            let waited = Date().timeIntervalSince(start)
            if cond == "seconds" && waited >= timeout {
                return AgentResult(text: "Waited \(Int(timeout)) s." + tail(), detail: "\(Int(timeout)) s")
            }
            if let m = met() {
                return AgentResult(text: m + " (after \(String(format: "%.1f", waited)) s)" + tail(), detail: "\(Int(waited)) s")
            }
            if waited >= timeout {
                return AgentResult(text: "Still waiting after \(Int(timeout)) s: it didn't happen (\(cond)" +
                                   (text.isEmpty ? "" : " \"\(text)\"") + ")." + tail(), isError: true)
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    // the last lines of the terminal, to see what happened
    private func tail() -> String {
        let l = (py?.term.lines ?? []).suffix(12).map(\.text).filter { !$0.isEmpty }
        return l.isEmpty ? "" : "\nLast lines of the terminal:\n" + l.joined(separator: "\n")
    }

    static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        if let n = v as? NSNumber { return n.doubleValue }
        return nil
    }

    // what an AI deletes goes to the Trash, like what the user deletes
    static let trashText = "It goes to the Trash of Idle: you can bring it back with Undo or File › Restore Last Deleted."
    static let undoHint = " It is in the Trash of Idle: the user can undo it (notification.undo:<name> while the notification is shown, or File: Restore Last Deleted)."
    static func notTrashed(_ path: String) -> String {
        "\(path) couldn't be moved to the Trash: it wasn't deleted. Idle Pro is asking the user whether to delete it permanently."
    }
    static func goesToTrash(_ name: String, _ input: [String: Any]) -> Bool {
        name == "delete_file" || (name == "folder" && input["action"] as? String == "delete")
    }

    // What a tool would do that can't be undone easily: Idle Pro asks the user first (nil: nothing to ask)
    static func confirmation(_ name: String, _ input: [String: Any]) -> String? {
        let action = input["action"] as? String ?? ""
        let path = cleanPath(input["path"] as? String ?? "")
        let named = input["name"] as? String ?? ""
        switch name {
        case "delete_file":
            return "delete the file \(path)"
        case "save_skill":
            let d = (input["description"] as? String ?? "").prefix(300)
            return "save the skill \(Skill.slug(named)), which every AI will follow in the next chats — " + d
        case "folder":
            return action == "delete" ? "delete the folder \(path) and everything in it" : nil
        case "git":
            switch action {
            case "discard":
                let p = input["paths"] as? String ?? ""
                return "discard the changes of " + (p.isEmpty ? "the files" : p) + " (they can't be recovered)"
            case "push", "sync": return "publish your commits to GitHub (\(action))"
            case "publish": return "publish this folder to GitHub"
            case "gist": return "share a file as a GitHub Gist"
            case "pull_request": return "open a pull request on GitHub"
            case "undo_commit": return "undo the last commit"
            case "delete_branch": return "delete the branch \(named)"
            case "stash_drop": return "delete a stash"
            default: return nil
            }
        case "live_share":
            return action == "host" ? "share this folder with the devices of your Wi-Fi (Aula live)" : nil
        case "theme", "focus":
            let what = name == "theme" ? "the theme" : "the Focus"
            return action == "delete" ? "delete " + what + " " + named : nil
        default:
            return nil
        }
    }
}
