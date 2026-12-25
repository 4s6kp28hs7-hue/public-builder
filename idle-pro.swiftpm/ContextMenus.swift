import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import WebKit

// MARK: - The menus of the right click and of the long press, drawn like the others (23 Dec, asked by Tommaso)
// The system menu of iPadOS is replaced by MenuLayer. One recognizer for each window (ContextClickInstaller, in
// MenuLayer) looks for the control under the pointer among the anchors of the computer use: the ones with a menu
// ("<id>/menu", put by vsContextMenu). So what the user opens and what an AI opens with long_press is the same menu.
//   right click (trackpad, mouse, ⌃ click): at once, on every control with a menu and on every text
//   long press (finger, Pencil): after 0.45 s; on the tabs, which can also be dragged, when the finger lifts
//   text of the editor: the right click moves the cursor there; with the finger the menu comes when iPadOS would
//   show its own (EditMenuDelegate)

@MainActor
enum ContextMenus {
    // the menus are placed in the workbench, which starts under the status bar of iPadOS
    static func toWorkbench(_ r: CGRect, _ w: UIWindow) -> CGRect {
        r.offsetBy(dx: -w.safeAreaInsets.left, dy: -w.safeAreaInsets.top)
    }

    private static func center(_ w: UIWindow) -> MenuCenter? {
        // under a sheet the menu couldn't be seen
        guard w.rootViewController?.presentedViewController == nil else { return nil }
        return AgentUI.shared.menuCenter(in: w)
    }

    private static func show(_ list: [VSMenuItem], _ r: CGRect, _ source: String, _ w: UIWindow, _ c: MenuCenter) -> Bool {
        guard list.contains(where: { !$0.isSeparator }) else { return false }
        c.show(list, anchor: toWorkbench(r, w), source: source)
        return true
    }

    // the smallest control with a menu at a point (a file of Explorer, not the whole list)
    private static func control(at p: CGPoint, in w: UIWindow) -> AgentUI.Item? {
        AgentUI.shared.items(in: w)
            .filter { $0.info.menuItems != nil && $0.info.id.hasSuffix("/menu") && $0.frame.contains(p) }
            .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    // the text view or the field at a point; web: a page (it keeps its own menus)
    private static func hit(_ p: CGPoint, _ w: UIWindow) -> (text: UIView?, web: Bool) {
        var v = w.hitTest(p, with: nil)
        while let x = v {
            if x is WKWebView { return (nil, true) }
            if x is UITextView || x is UITextField { return (x, false) }
            v = x.superview
        }
        return (nil, false)
    }

    // a finger that stays down: is there a menu here? (the text has its own long press: the cursor)
    static func touchTarget(at p: CGPoint, in w: UIWindow) -> String? {
        guard let c = center(w), !c.isOpen else { return nil }
        let h = hit(p, w)
        guard !h.web, h.text == nil else { return nil }
        return control(at: p, in: w)?.info.id ?? AgentUI.shared.copyable(at: p, in: w)?.info.id
    }

    static func open(at p: CGPoint, in w: UIWindow, secondary: Bool) -> Bool {
        guard let c = center(w) else { return false }
        if c.isOpen {
            // a right click out of the open menu closes it
            guard secondary, !AgentUI.shared.items(in: w).contains(where: { $0.info.role == "menuitem" && $0.frame.contains(p) })
            else { return false }
            c.close()
            return true
        }
        let h = hit(p, w)
        guard !h.web else { return false }
        let at = CGRect(origin: p, size: .zero)
        if let t = h.text {
            guard secondary else { return false }
            if let f = t as? UITextField, f.isSecureTextEntry { return false }
            // the keyboard goes to that text, like with a click
            if !t.isFirstResponder { t.becomeFirstResponder() }
            if let code = t as? CodeTextView { code.placeCursorForMenu(at: code.convert(p, from: w)) }
            return openText(t, at, in: w, c)
        }
        let it = control(at: p, in: w)
        // a text that can be copied, inside (or without) a control with its own menu
        if let t = AgentUI.shared.copyable(at: p, in: w), let items = t.info.menuItems,
           it.map({ $0.frame.width * $0.frame.height > t.frame.width * t.frame.height }) ?? true {
            return show(items(), at, "text", w, c)
        }
        guard let it = it, let items = it.info.menuItems else { return false }
        return show(items(), at, it.info.id, w, c)
    }

    // the menu of a text: the one of the code editor, or Cut / Copy / Paste / Select All
    private static func openText(_ t: UIView, _ r: CGRect, in w: UIWindow, _ c: MenuCenter) -> Bool {
        if t is CodeTextView {
            let mid = t.convert(CGPoint(x: t.bounds.midX, y: t.bounds.midY), to: w)
            if let it = control(at: mid, in: w), it.info.id.hasPrefix("editor.code:"), let items = it.info.menuItems {
                return show(items(), r, it.info.id, w, c)
            }
        }
        return show(textItems(t), r, "text", w, c)
    }

    // the moment iPadOS would show its menu over the text (long press, tap on the selection)
    static func openForSelection(_ tv: UIView & UITextInput) {
        guard let w = tv.window, let c = center(w), !c.isOpen, let sel = tv.selectedTextRange else { return }
        var r = sel.isEmpty ? tv.caretRect(for: sel.start) : tv.firstRect(for: sel)
        if r.isNull || r.isInfinite { r = tv.caretRect(for: sel.start) }
        let visible = tv.convert(r, to: w).intersection(tv.convert(tv.bounds, to: w))
        guard !visible.isNull else { return }
        // a bit under the text, so the handles of the selection stay free
        _ = openText(tv, visible.insetBy(dx: 0, dy: -8), in: w, c)
    }

    static func textItems(_ t: UIView) -> [VSMenuItem] {
        let input = t as? UITextInput
        let selected = !(input?.selectedTextRange?.isEmpty ?? true)
        let editable = (t as? UITextView)?.isEditable ?? (t as? UITextField)?.isEnabled ?? false
        func send(_ s: Selector) { UIApplication.shared.sendAction(s, to: t, from: nil, for: nil) }
        return [
            .item("Cut", "⌘X", enabled: editable && selected) { send(#selector(UIResponderStandardEditActions.cut(_:))) },
            .item("Copy", "⌘C", enabled: selected) { send(#selector(UIResponderStandardEditActions.copy(_:))) },
            .item("Paste", "⌘V", enabled: editable && UIPasteboard.general.hasStrings) {
                send(#selector(UIResponderStandardEditActions.paste(_:)))
            },
            .separator,
            .item("Select All", "⌘A") { send(#selector(UIResponderStandardEditActions.selectAll(_:))) }
        ]
    }

    // a button that opens a menu under itself (VSMenuControl)
    static func open(control id: String) {
        guard let w = AgentUI.targetWindow(), let c = center(w),
              let it = AgentUI.shared.items(in: w).first(where: { $0.info.id == id && $0.info.menuItems != nil }),
              let items = it.info.menuItems else { return }
        _ = show(items(), it.frame, id, w, c)
    }
}

// The right click and the long press of a window
final class ContextClickRecognizer: UIGestureRecognizer {
    private var start = CGPoint.zero
    private var wait: DispatchWorkItem?
    private var secondary = false
    private var onLift = false           // a tab held down: the menu opens when the finger lifts (a drag cancels it)
    private weak var finger: UITouch?
    private static let holdTime: TimeInterval = 0.45

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible else { return }         // the menu is already open: a second finger doesn't count
        guard finger == nil, touches.count == 1, let t = touches.first, let w = view as? UIWindow else {
            stop()
            state = .failed
            return
        }
        finger = t
        start = t.location(in: w)
        if t.type == .indirectPointer {
            guard event.buttonMask.contains(.secondary) || event.modifierFlags.contains(.control) else { state = .failed; return }
            secondary = true
            if ContextMenus.open(at: start, in: w, secondary: true) {
                state = .began
                takeOver(t)
            } else {
                state = .failed
            }
            return
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.held() }
        }
        wait = work
        DispatchQueue.main.asyncAfter(deadline: .now() + ContextClickRecognizer.holdTime, execute: work)
    }

    private func held() {
        guard state == .possible, let w = view as? UIWindow, let id = ContextMenus.touchTarget(at: start, in: w) else { return }
        if id.hasPrefix("editor.tab:") { onLift = true; return }
        guard ContextMenus.open(at: start, in: w, secondary: false) else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        state = .began
        if let t = finger { takeOver(t) }
    }

    // the click belongs to the menu: the taps and the other gestures under it are cancelled
    private func takeOver(_ t: UITouch) {
        let others = (t.gestureRecognizers ?? []).filter { $0 !== self && $0.isEnabled && !($0.view is UIWindow) }
        let cancel: () -> Void = { for g in others { g.isEnabled = false; g.isEnabled = true } }
        // after the others have seen this touch too
        DispatchQueue.main.async(execute: cancel)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = finger, touches.contains(t) else { return }
        let p = t.location(in: view)
        if state == .possible, hypot(p.x - start.x, p.y - start.y) > 10 {
            stop()
            state = .failed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .began || state == .changed { state = .ended; return }
        if onLift, let w = view as? UIWindow, ContextMenus.open(at: start, in: w, secondary: false) {
            state = .ended
        } else {
            state = .failed
        }
        stop()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        stop()
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        stop()
        finger = nil
        secondary = false
        onLift = false
    }

    private func stop() {
        wait?.cancel()
        wait = nil
    }

    // a tab keeps its drag, the rest gives way to the menu
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { !onLift }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

// Puts the recognizer in the window of the workbench
struct ContextClickInstaller: UIViewRepresentable {
    final class Probe: UIView {
        private let click = ContextClickRecognizer(target: nil, action: nil)

        override func didMoveToWindow() {
            super.didMoveToWindow()
            click.view?.removeGestureRecognizer(click)
            guard let w = window else { return }
            FieldMenus.start()
            click.delaysTouchesEnded = false
            click.cancelsTouchesInView = true
            w.addGestureRecognizer(click)
        }
    }

    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: Probe, context: Context) {}
}

// Read-only texts (the terminal in Select Text): the menu of the app instead of the one of iPadOS
final class EditMenuDelegate: NSObject, UITextViewDelegate {
    static let shared = EditMenuDelegate()

    func textView(_ tv: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        EditMenuDelegate.replace(tv)
    }

    // an empty menu: iPadOS shows nothing, and ours opens
    // (under a sheet ours can't be seen: iPadOS keeps its own)
    static func replace(_ tv: UIView & UITextInput) -> UIMenu? {
        guard let w = tv.window, w.rootViewController?.presentedViewController == nil else { return nil }
        DispatchQueue.main.async { [weak tv] in
            if let tv = tv { ContextMenus.openForSelection(tv) }
        }
        return UIMenu(children: [])
    }
}

// The fields of SwiftUI have their own delegate, without the method for the menu: it is added to its class the first
// time one of them gets the keyboard. Password fields keep the menu of iPadOS (AutoFill)
@MainActor
enum FieldMenus {
    private static var started = false
    private static var ready: Set<ObjectIdentifier> = []

    static func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UITextField.textDidBeginEditingNotification, object: nil, queue: .main) { n in
            let f = n.object as? UITextField
            MainActor.assumeIsolated { if let f = f { prepare(f) } }
        }
    }

    private static func prepare(_ f: UITextField) {
        guard let d = f.delegate, let kind = object_getClass(d) else { return }
        let sel = #selector(UITextFieldDelegate.textField(_:editMenuForCharactersIn:suggestedActions:))
        if ready.insert(ObjectIdentifier(kind)).inserted, !d.responds(to: sel) {
            let about = protocol_getMethodDescription(UITextFieldDelegate.self, sel, false, true)
            let menu: @convention(block) (AnyObject, UITextField, NSRange, NSArray) -> UIMenu? = { _, f, _, actions in
                MainActor.assumeIsolated {
                    let own = UIMenu(children: actions.compactMap { $0 as? UIMenuElement })
                    return f.isSecureTextEntry ? own : (EditMenuDelegate.replace(f) ?? own)
                }
            }
            class_addMethod(kind, sel, imp_implementationWithBlock(menu), about.types)
        }
        // UIKit asks a delegate what it can do only when it is set
        guard d.responds(to: sel), objc_getAssociatedObject(f, &mark) == nil else { return }
        objc_setAssociatedObject(f, &mark, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        f.delegate = nil
        f.delegate = d
    }

    private static var mark: UInt8 = 0
}

// A text that can be copied: right click or long press opens the menu of the app (instead of .textSelection, whose
// menu is the one of iPadOS). more: other items of the same menu
extension View {
    func copyMenu(more: [VSMenuItem] = [], _ text: @escaping () -> String) -> some View {
        background {
            AgentAnchor(info: AgentControlInfo(id: "__copy", role: "copy", label: "", menuItems: {
                [VSMenuItem.item("Copy") { UIPasteboard.general.string = text() }] + more
            }))
        }
    }
}

extension CodeTextView {
    // the right click out of the selection moves the cursor there (like VS Code)
    func placeCursorForMenu(at p: CGPoint) {
        guard p.x >= gutterWidth else { return }
        if let r = selectedTextRange, !r.isEmpty,
           selectionRects(for: r).contains(where: { $0.rect.contains(p) }) { return }
        guard let pos = closestPosition(to: p) else { return }
        selectedTextRange = textRange(from: pos, to: pos)
    }
}

// A control that opens a menu under itself (instead of the Menu and the Picker of iPadOS)
struct VSMenuControl<Label: View>: View {
    let id: String
    let label: String
    var value: String? = nil
    let items: () -> [VSMenuItem]
    @ViewBuilder let content: () -> Label

    var body: some View {
        Button { ContextMenus.open(control: id) } label: { content().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .agentMenu(id, label, value: value, items: items)
    }
}

// The look of a menu to choose a value (settings): the value and ⌄
struct VSMenuValue: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 13)).lineLimit(1)
            Codicon(.chevronDown, size: 12)
        }
        .foregroundStyle(VS.fg)
        .padding(.horizontal, 8).frame(height: 26)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(VS.inputBorder, lineWidth: 1))
    }
}
