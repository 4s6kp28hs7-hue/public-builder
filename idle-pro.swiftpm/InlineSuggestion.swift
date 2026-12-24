import SwiftUI
import UIKit

// MARK: - The gray code while you type, written by a local model (24 Dec, phase 4)
// You stop for a moment at the end of a line: the model goes on with the line or with the block, the text appears in
// gray and Tab or a tap accepts it. InlineFit chooses what to show; LocalModels opens and closes the model.

final class InlineSuggestion {
    weak var owner: EditorController?
    private weak var tv: CodeTextView?
    private var work: DispatchWorkItem?
    private var token = 0
    private var running = false
    private var at = -1                          // where the text goes: the cursor
    private var full = ""                        // all of it, with what was typed over it since
    private var typed = ""
    private var rest = ""                        // what closes the line after the cursor
    private(set) var text = ""
    private var ghost: GhostTextView?

    var visible: Bool { !text.isEmpty }

    // the text changed; true: what was typed is the start of the suggestion, which stays
    func edited(_ view: CodeTextView) -> Bool {
        let loc = view.selectedRange.location
        let ns = view.textStorage.string as NSString
        if tv === view, visible, view.selectedRange.length == 0, loc > at, loc <= ns.length {
            let add = ns.substring(with: NSRange(location: at, length: loc - at))
            if text.hasPrefix(add), text != add, closing(ns, loc) == rest {
                typed += add
                text = String(text.dropFirst(add.count))
                at = loc
                show()
                return true
            }
        }
        clear()
        schedule(view)
        return false
    }

    func schedule(_ view: CodeTextView) {
        work?.cancel()
        guard LlamaEngine.included, SettingsStore.shared.inlineSuggest else { return }
        tv = view
        let w = DispatchWorkItem { [weak self] in self?.ask() }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    // the cursor went somewhere else
    func moved(_ view: CodeTextView) {
        guard at >= 0, tv === view, view.selectedRange.length > 0 || view.selectedRange.location != at else { return }
        clear()
    }

    func clear() {
        work?.cancel()
        work = nil
        token += 1
        at = -1
        full = ""
        typed = ""
        text = ""
        ghost?.removeFromSuperview()
        ghost = nil
        tv?.ghost = nil
        if running {
            running = false
            MainActor.assumeIsolated { LocalModels.shared.stopSuggesting() }
        }
    }

    private func closing(_ ns: NSString, _ loc: Int) -> String? {
        let r = ns.lineRange(for: NSRange(location: loc, length: 0))
        return InlineFit.closing(ns.substring(with: NSRange(location: loc, length: NSMaxRange(r) - loc)))
    }

    private func ask() {
        guard let view = tv, SettingsStore.shared.inlineSuggest, owner?.completionRange == nil, view.isFirstResponder, view.isEditable,
              view.markedTextRange == nil, view.selectedRange.length == 0, view.extraSelections.isEmpty,
              view.language != .plain, view.language.rawValue != "markdown", view.textStorage.length < 400_000,
              let fit = InlineFit(view.textStorage.string, cursor: view.selectedRange.location) else { return }
        token += 1
        let my = token
        at = view.selectedRange.location
        rest = fit.rest
        let file = Workspace.displayName(view.lensFile)
        let language = LanguageCatalog.name(view.language.rawValue)
        MainActor.assumeIsolated {
            guard UIApplication.shared.applicationState == .active, let m = LocalModels.shared.modelForSuggestions else { return }
            LocalModels.shared.prepare(m) { [weak self] ok in
                guard ok, let self = self, my == self.token else { return }
                self.start(m, fit, file, language, my)
            }
        }
    }

    private func start(_ m: LocalModel, _ fit: InlineFit, _ file: String, _ language: String, _ my: Int) {
        running = true
        let t0 = CACurrentMediaTime()
        let p = m.suggestionPrompt(fit, file: file, language: language)
        MainActor.assumeIsolated {
            LocalModels.shared.suggest(m, head: p.head, tail: p.tail, step: { [weak self] raw in
                let r = fit.clean(raw, last: false)
                if let s = r.text { DispatchQueue.main.async { self?.arrived(s, m, my, t0) } }
                return r.done
            }, done: { [weak self] run in
                guard let self = self, my == self.token else { return }
                self.running = false
                if run.problem == nil, !run.stopped, let s = fit.clean(run.text, last: true).text { self.arrived(s, m, my, t0) }
            })
        }
    }

    private func arrived(_ s: String, _ m: LocalModel, _ my: Int, _ t0: CFTimeInterval) {
        guard my == token, s != full, let view = tv, view.isFirstResponder, view.selectedRange.length == 0,
              view.selectedRange.location == at, s.hasPrefix(typed), s != typed else { return }
        if full.isEmpty {
            let time = CACurrentMediaTime() - t0
            MainActor.assumeIsolated { LocalModels.shared.suggested(m, in: time) }
        }
        full = s
        text = String(s.dropFirst(typed.count))
        show()
    }

    private func show() {
        guard let view = tv, let line = owner?.anchorRect(view, at) else { return }
        let g = ghost ?? GhostTextView()
        if ghost == nil {
            ghost = g
            view.addSubview(g)
            view.ghost = g
        }
        let rows = text.components(separatedBy: "\n")
        // the lines under the cursor are covered for a moment: a border says so
        let ns = view.textStorage.string as NSString
        var covers = false
        if rows.count > 1 {
            var p = NSMaxRange(ns.lineRange(for: NSRange(location: at, length: 0)))
            for _ in 1..<rows.count where p < ns.length {
                let r = ns.lineRange(for: NSRange(location: p, length: 0))
                if !ns.substring(with: r).allSatisfy({ $0.isWhitespace }) { covers = true }
                p = NSMaxRange(r)
            }
        }
        let right = view.minimapOn ? MinimapView.width : 0
        g.frame = CGRect(x: view.gutterWidth, y: line.minY, width: max(40, view.bounds.width - view.gutterWidth - right),
                         height: CGFloat(rows.count) * Highlighter.lineHeight + (covers ? 4 : 0))
        g.set(rows, rest: rest, x: line.minX - view.gutterWidth, left: view.textContainer.lineFragmentPadding, border: covers) { [weak owner] in
            owner?.acceptInline()
        }
        view.bringSubviewToFront(g)
    }
}

// The gray text, over the editor: touches are read by the editor (CodeTextView.handleTap), so the cursor doesn't move
final class GhostTextView: UIView {
    private var rows: [String] = []
    private var rest = ""                        // the code after the cursor, moved after the gray text
    private var x: CGFloat = 0
    private var left: CGFloat = 0
    private var border = false
    private var anchor: AgentAnchorView?
    private(set) var accept: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    private var attributes: [NSAttributedString.Key: Any] {
        var a = Highlighter.baseAttributes
        a[.foregroundColor] = Highlighter.base.withAlphaComponent(0.42)
        return a
    }

    func set(_ rows: [String], rest: String, x: CGFloat, left: CGFloat, border: Bool, accept: @escaping () -> Void) {
        self.rows = rows
        self.rest = rest
        self.x = x
        self.left = left
        self.border = border
        self.accept = accept
        anchor?.removeFromSuperview()
        var info = AgentControlInfo(id: "editor.inlineSuggestion", role: "button",
                                    label: "Accept the suggested code (Tab): " + rows.joined(separator: "\n"))
        info.action = accept
        let a = AgentAnchorView(info)
        a.frame = area.first { !$0.isEmpty } ?? .zero
        addSubview(a)
        anchor = a
        setNeedsDisplay()
    }

    // where the text is, row by row
    private var area: [CGRect] {
        let h = Highlighter.lineHeight, a = attributes
        return rows.enumerated().map { i, s in
            guard !s.isEmpty else { return .zero }
            let w = (s as NSString).size(withAttributes: a).width
            let from = i == 0 ? x : left
            return CGRect(x: from, y: CGFloat(i) * h, width: min(w, bounds.width - from), height: h)
        }
    }

    // p in the coordinates of the editor
    func hit(_ p: CGPoint) -> Bool {
        let q = CGPoint(x: p.x - frame.minX, y: p.y - frame.minY)
        return area.contains { !$0.isEmpty && $0.insetBy(dx: -4, dy: 0).contains(q) }
    }

    override func draw(_ rect: CGRect) {
        let h = Highlighter.lineHeight
        UIColor(VS.editor).setFill()
        if rows.first?.isEmpty == false { UIRectFill(CGRect(x: x + 1, y: 2, width: bounds.width - x - 3, height: h - 4)) }
        if rows.count > 1 {
            UIRectFill(CGRect(x: 0, y: h, width: bounds.width, height: bounds.height - h))
            if border {
                UIColor(VS.border).setFill()
                UIRectFill(CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1))
            }
        }
        let a = attributes
        for (i, s) in rows.enumerated() where !s.isEmpty {
            (s as NSString).draw(at: CGPoint(x: i == 0 ? x : left, y: CGFloat(i) * h), withAttributes: a)
        }
        if !rest.isEmpty, let s = rows.first {
            (rest as NSString).draw(at: CGPoint(x: x + (s as NSString).size(withAttributes: a).width, y: 0), withAttributes: Highlighter.baseAttributes)
        }
    }
}

// MARK: - How the code is given to a model

extension LocalModel {
    // the models made for it read the code before and after the cursor; the others go on with an answer already begun
    // (idle.inlineSuggest.style in settings.json tries the other way)
    var fillsInTheMiddle: Bool {
        switch UserDefaults.standard.string(forKey: "set.inlineStyle") ?? "auto" {
        case "fim": return format == .chatML || format == .chatMLNoThink
        case "chat": return false
        default: return id.hasPrefix("qwen2.5-coder")
        }
    }

    // head: what stays the same while a line is written (read once); tail: the rest
    func suggestionPrompt(_ f: InlineFit, file: String, language: String) -> (head: String, tail: String) {
        func clean(_ t: String) -> String { t.replacingOccurrences(of: "<|", with: "<\u{200B}|") }
        if fillsInTheMiddle {
            return ("<|fim_prefix|>" + clean(f.head), clean(f.sent) + "<|fim_suffix|>" + f.rest + clean(f.after.isEmpty ? "\n" : "\n" + f.after) + "<|fim_middle|>")
        }
        var q = "Write the \(language) file \(file). Only the code, in one code block, no explanations and few comments."
        if !f.after.isEmpty { q += " It ends with these lines:\n```\n" + f.after + "\n```" }
        let start = prompt("You are a code completion engine. You write short, correct code in the style of the file.", [Turn(user: true, text: q)])
        return (start + "```\n" + clean(f.head), clean(f.sent))
    }
}
