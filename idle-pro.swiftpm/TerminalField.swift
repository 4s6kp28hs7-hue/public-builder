import SwiftUI
import UIKit

// MARK: - The line of the terminal where you type: the question (or the prompt) and the text after it, in one text
// (25 Dec) With the question and a field side by side, a question longer than the line left the cursor at the end of
// its FIRST line. Here they are the same text: what you type goes on after the last word and wraps with it.
// The question can't be changed: the cursor, the selection and the Backspace stop where your text begins.

struct TerminalField: UIViewRepresentable {
    let prompt: String
    @Binding var text: String
    var fontSize: CGFloat = 13
    var textColor: UInt32 = 0xCCCCCC
    var sendKey = false                          // the keyboard on screen shows Send
    var focusTick = 0                            // each new number gives it the keyboard
    var onFocus: (Bool) -> Void = { _ in }
    var onUp: (() -> Void)? = nil                // the history of the commands
    var onDown: (() -> Void)? = nil
    var onHeight: () -> Void = {}                // one line more or less
    let onReturn: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> TerminalTextView {
        let tv = TerminalTextView(frame: .zero, textContainer: nil)
        tv.backgroundColor = .clear
        tv.isScrollEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.autocapitalizationType = .none
        tv.autocorrectionType = .no
        tv.spellCheckingType = .no
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.inlinePredictionType = .no
        tv.keyboardAppearance = .dark
        tv.tintColor = UIColor(hex: 0xCCCCCC)
        tv.returnKeyType = sendKey ? .send : .default
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.delegate = context.coordinator
        context.coordinator.tick = focusTick
        fill(tv)
        return tv
    }

    func updateUIView(_ tv: TerminalTextView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if tv.shownPrompt != prompt || tv.typed != text || tv.shownSize != fontSize { fill(tv) }
        if c.tick != focusTick {
            c.tick = focusTick
            DispatchQueue.main.async { [weak tv] in
                guard let tv = tv, tv.window != nil else { return }
                if !tv.isFirstResponder { tv.becomeFirstResponder() }
            }
        }
    }

    // the width of the row, and as many lines as the text needs
    func sizeThatFits(_ proposal: ProposedViewSize, uiView tv: TerminalTextView, context: Context) -> CGSize? {
        guard let w = proposal.width, w.isFinite, w > 1 else { return nil }
        let h = ceil(tv.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height)
        let c = context.coordinator
        if h != c.height {
            c.height = h
            DispatchQueue.main.async { c.parent.onHeight() }
        }
        return CGSize(width: w, height: max(h, (fontSize * 1.2).rounded()))
    }

    private func fill(_ tv: TerminalTextView) {
        let font = MonoFont.ui(fontSize)
        tv.typedAttributes = [.font: font, .foregroundColor: UIColor(hex: textColor)]
        let all = NSMutableAttributedString(string: prompt, attributes: [.font: font, .foregroundColor: UIColor(hex: 0xCCCCCC)])
        all.append(NSAttributedString(string: text, attributes: tv.typedAttributes))
        tv.shownPrompt = prompt
        tv.shownSize = fontSize
        tv.quiet = true
        tv.attributedText = all
        tv.selectedRange = NSRange(location: all.length, length: 0)
        tv.quiet = false
        tv.typingAttributes = tv.typedAttributes
        tv.accessibilityLabel = prompt
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TerminalField
        var tick = 0
        var height: CGFloat = 0

        init(_ p: TerminalField) {
            parent = p
            super.init()
        }

        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText s: String) -> Bool {
            guard let t = tv as? TerminalTextView else { return true }
            t.notePaste(s)
            if s == "\n" || s == "\r" { parent.onReturn(); return false }
            let start = t.promptLength
            let lines = s.contains { $0.isNewline }
            if range.location >= start && !lines { return true }
            // part of the change is over the question, or the text has more lines: only what is allowed
            let from = max(range.location, start)
            let to = max(from, range.location + range.length)
            if s.isEmpty && to == from { return false }
            t.put(TerminalTextView.oneLine(s), in: NSRange(location: from, length: to - from))
            return false
        }

        func textViewDidChange(_ tv: UITextView) {
            guard let t = tv as? TerminalTextView, !t.quiet else { return }
            if parent.text != t.typed { parent.text = t.typed }
        }

        func textViewDidChangeSelection(_ tv: UITextView) {
            guard let t = tv as? TerminalTextView, !t.quiet else { return }
            let r = t.selectedRange
            let start = t.promptLength
            if r.location < start {
                t.selectedRange = NSRange(location: start, length: max(0, r.location + r.length - start))
            }
            t.typingAttributes = t.typedAttributes
        }

        func textViewDidBeginEditing(_ tv: UITextView) { parent.onFocus(true) }
        func textViewDidEndEditing(_ tv: UITextView) { parent.onFocus(false) }

        func textView(_ tv: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            EditMenuDelegate.replace(tv)
        }
    }
}

final class TerminalTextView: UITextView {
    var shownPrompt = ""
    var shownSize: CGFloat = 0
    var typedAttributes: [NSAttributedString.Key: Any] = [:]
    var quiet = false                            // the app is writing: the changes aren't the user's

    private var field: TerminalField.Coordinator? { delegate as? TerminalField.Coordinator }
    var promptLength: Int { (shownPrompt as NSString).length }

    // what the user wrote, without the question
    var typed: String {
        let s = (text ?? "") as NSString
        return s.length <= promptLength ? "" : s.substring(from: promptLength)
    }

    // several lines pasted: one line, like the field of before
    static func oneLine(_ s: String) -> String {
        guard s.contains(where: \.isNewline) else { return s }
        return s.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    func submit() { field?.parent.onReturn() }

    func put(_ s: String, in r: NSRange) {
        let all = NSMutableAttributedString(attributedString: attributedText)
        guard r.location >= promptLength, r.location + r.length <= all.length else { return }
        all.replaceCharacters(in: r, with: NSAttributedString(string: s, attributes: typedAttributes))
        quiet = true
        attributedText = all
        selectedRange = NSRange(location: r.location + (s as NSString).length, length: 0)
        quiet = false
        typingAttributes = typedAttributes
        delegate?.textViewDidChange?(self)
    }

    // the same rules for what doesn't come from the keyboard (the tools of an AI)
    override func insertText(_ s: String) {
        if s == "\n" { submit(); return }
        super.insertText(TerminalTextView.oneLine(s))
    }

    override func paste(_ sender: Any?) {
        // a text of another app arrives a moment after the command: it is taken when it goes in (shouldChangeTextIn)
        pasteAsked = Date()
        super.paste(sender)
    }
    var pasteAsked: Date?

    func notePaste(_ s: String) {
        guard let t = pasteAsked else { return }
        if Date().timeIntervalSince(t) > 20 { pasteAsked = nil; return }     // (it may wait for "Allow Paste")
        guard s.utf16.count > 1 else { return }
        pasteAsked = nil
        Clips.shared.recordPaste(s)
    }

    override func deleteBackward() {
        if selectedRange.length == 0 && selectedRange.location <= promptLength { return }
        super.deleteBackward()
    }

    override func replace(_ range: UITextRange, withText s: String) {
        let a = offset(from: beginningOfDocument, to: range.start)
        let b = offset(from: beginningOfDocument, to: range.end)
        guard a < promptLength else { super.replace(range, withText: s); return }
        put(TerminalTextView.oneLine(s), in: NSRange(location: promptLength, length: max(0, b - promptLength)))
    }

    // ↑ ↓ the commands of before, also when the text has more lines
    override var keyCommands: [UIKeyCommand]? {
        guard markedTextRange == nil, field?.parent.onUp != nil else { return super.keyCommands }
        let keys = [UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(upKey)),
                    UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(downKey))]
        keys.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + keys
    }

    @objc private func upKey() { field?.parent.onUp?() }
    @objc private func downKey() { field?.parent.onDown?() }
}
