import UIKit

// MARK: - Power editing, like VS Code
// Multiple cursors (⌘D, ⌘⇧L, ⌥⌘↑↓, ⌥ + click), move / duplicate lines (⌥↑↓, ⇧⌥↑↓),
// the minimap on the right, Sticky Scroll at the top and the colored bracket pairs.

// MARK: Bracket pair colorization (editorBracketHighlight.foreground1…3 of VS Code)

enum BracketColors {
    static let levels: [UIColor] = [UIColor(hex: 0xFFD700), UIColor(hex: 0xDA70D6), UIColor(hex: 0x179FFF)]
    static let unexpected = UIColor(hex: 0xFF1212).withAlphaComponent(0.8)

    // Colors ( ) [ ] { } by depth, outside strings and comments; the scan starts from the top of the
    // file (the depth depends on everything above) but only the brackets in `range` are colored
    static func apply(to storage: NSTextStorage, in range: NSRange) {
        let ns = storage.string as NSString
        let end = NSMaxRange(range)
        var depth = 0
        var stack: [unichar] = []
        var i = 0
        var quote: unichar = 0
        var triple = false
        var comment = false
        let n = ns.length
        while i < n && i < end {
            let c = ns.character(at: i)
            if comment {
                if c == 10 { comment = false }
            } else if quote != 0 {
                if c == 92 {
                    i += 1
                } else if triple {
                    if c == quote, i + 2 < n, ns.character(at: i + 1) == quote, ns.character(at: i + 2) == quote {
                        quote = 0; triple = false; i += 2
                    }
                } else if c == quote || c == 10 {
                    quote = 0
                }
            } else if c == 35 {
                comment = true
            } else if c == 34 || c == 39 {
                quote = c
                if i + 2 < n, ns.character(at: i + 1) == c, ns.character(at: i + 2) == c { triple = true; i += 2 }
            } else if c == 40 || c == 91 || c == 123 {           // ( [ {
                if i >= range.location {
                    storage.addAttribute(.foregroundColor, value: levels[depth % 3], range: NSRange(location: i, length: 1))
                }
                stack.append(c)
                depth += 1
            } else if c == 41 || c == 93 || c == 125 {           // ) ] }
                let open: unichar = c == 41 ? 40 : (c == 93 ? 91 : 123)
                let ok = stack.last == open
                if ok {
                    stack.removeLast()
                    depth -= 1
                }
                if i >= range.location {
                    let color = ok ? levels[depth % 3] : unexpected
                    storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: i, length: 1))
                }
            }
            i += 1
        }
    }
}

// MARK: Extra cursors and selections (drawn over the text)

final class MultiCursorView: UIView {
    weak var textView: CodeTextView?

    override func draw(_ rect: CGRect) {
        guard let tv = textView, !tv.extraSelections.isEmpty else { return }
        let origin = frame.origin
        let caret = tv.tintColor ?? .white
        let sel = VS.selection.withAlphaComponent(0.9)
        for r in tv.extraSelections {
            guard let start = tv.position(from: tv.beginningOfDocument, offset: r.location) else { continue }
            if r.length == 0 {
                var c = tv.caretRect(for: start)
                c.origin.x -= origin.x
                c.origin.y -= origin.y
                c.size.width = 2
                caret.setFill()
                UIRectFill(c)
            } else if let end = tv.position(from: start, offset: r.length),
                      let tr = tv.textRange(from: start, to: end) {
                sel.setFill()
                for s in tv.selectionRects(for: tr) {
                    UIRectFill(s.rect.offsetBy(dx: -origin.x, dy: -origin.y))
                }
                // the cursor at the end of the selection
                var c = tv.caretRect(for: end)
                c.origin.x -= origin.x
                c.origin.y -= origin.y
                c.size.width = 2
                caret.setFill()
                UIRectFill(c)
            }
        }
    }
}

// MARK: Minimap (on the right: the whole file in small, the visible part highlighted)

final class MinimapView: UIView {
    weak var textView: CodeTextView?
    static let width: CGFloat = 64
    private let lineH: CGFloat = 2
    private let charW: CGFloat = 1
    private var dragging = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
    }

    required init?(coder: NSCoder) { fatalError() }

    // where the minimap is scrolled: it moves with the editor when the file is taller than the view
    private func geometry() -> (mapScroll: CGFloat, total: CGFloat, ratio: CGFloat) {
        guard let tv = textView else { return (0, 0, 0) }
        let total = CGFloat(tv.lineStarts.count) * lineH
        let maxOffset = max(1, tv.contentSize.height - tv.bounds.height)
        let ratio = min(max(tv.contentOffset.y / maxOffset, 0), 1)
        return (max(0, total - bounds.height) * ratio, total, ratio)
    }

    override func draw(_ rect: CGRect) {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        let ns = storage.string as NSString
        guard ns.length > 0 else { return }
        let starts = tv.lineStarts
        let (mapScroll, total, _) = geometry()
        let first = max(1, Int(mapScroll / lineH) + 1)
        let last = min(starts.count, first + Int(bounds.height / lineH) + 1)
        let fallback = Highlighter.base
        if first <= last {
            for n in first...last {
                let s = starts[n - 1]
                let e = n < starts.count ? starts[n] - 1 : ns.length
                guard e > s else { continue }
                let y = CGFloat(n - 1) * lineH - mapScroll
                let maxChars = Int((bounds.width - 4) / charW)
                let lineEnd = min(e, s + maxChars)
                storage.enumerateAttribute(.foregroundColor, in: NSRange(location: s, length: lineEnd - s)) { v, r, _ in
                    let color = ((v as? UIColor) ?? fallback).withAlphaComponent(0.55)
                    color.setFill()
                    var i = r.location
                    let stop = NSMaxRange(r)
                    while i < stop {
                        // a block for every run of non-space characters
                        while i < stop, ns.character(at: i) == 32 || ns.character(at: i) == 9 { i += 1 }
                        let w0 = i
                        while i < stop, ns.character(at: i) != 32, ns.character(at: i) != 9 { i += 1 }
                        if i > w0 {
                            UIRectFill(CGRect(x: 2 + CGFloat(w0 - s) * charW, y: y, width: CGFloat(i - w0) * charW,
                                              height: lineH - 0.5))
                        }
                    }
                }
            }
        }
        // the slider: the part of the file on screen (minimapSlider.background)
        let ch = max(tv.contentSize.height, 1)
        let sy = tv.contentOffset.y / ch * max(total, 1) - mapScroll
        let sh = max(8, tv.bounds.height / ch * max(total, 1))
        UIColor(white: 0.47, alpha: dragging ? 0.3 : 0.18).setFill()
        UIRectFill(CGRect(x: 0, y: sy, width: bounds.width, height: sh))
    }

    // touching the minimap: the editor goes there (the slider centered on the finger)
    private func scroll(to y: CGFloat) {
        guard let tv = textView else { return }
        let (mapScroll, total, _) = geometry()
        guard total > 0 else { return }
        let fraction = min(max((y + mapScroll) / total, 0), 1)
        let target = fraction * tv.contentSize.height - tv.bounds.height / 2
        let maxOffset = max(0, tv.contentSize.height - tv.bounds.height)
        tv.setContentOffset(CGPoint(x: 0, y: min(max(target, 0), maxOffset)), animated: false)
    }

    @objc private func drag(_ g: UIPanGestureRecognizer) {
        dragging = g.state == .began || g.state == .changed
        scroll(to: g.location(in: self).y)
        setNeedsDisplay()
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        scroll(to: g.location(in: self).y)
    }
}

// MARK: Sticky Scroll (the def / class / if … of the code you're in stays at the top)

final class StickyScrollView: UIView {
    weak var textView: CodeTextView?
    private(set) var lines: [Int] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
    }

    required init?(coder: NSCoder) { fatalError() }

    func setLines(_ l: [Int]) {
        guard l != lines else { return }
        lines = l
        isHidden = l.isEmpty
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let tv = textView, !lines.isEmpty else { return }
        let h = Highlighter.lineHeight
        UIColor(hex: Theme.bg.editor).setFill()
        UIRectFill(bounds)
        let storage = tv.textStorage
        let ns = storage.string as NSString
        let starts = tv.lineStarts
        let numAttrs: [NSAttributedString.Key: Any] = [.font: MonoFont.ui(Highlighter.size), .foregroundColor: VS.lineNumber]
        for (i, n) in lines.enumerated() where n <= starts.count {
            let y = CGFloat(i) * h
            let s = starts[n - 1]
            let e = n < starts.count ? starts[n] - 1 : ns.length
            // the number, as in the margin
            let num = "\(n)" as NSString
            let size = num.size(withAttributes: numAttrs)
            num.draw(at: CGPoint(x: tv.gutterWidth - GutterView.foldingSpace - size.width, y: y + (h - size.height) / 2),
                     withAttributes: numAttrs)
            // the line itself, with its colors
            if e > s {
                let text = storage.attributedSubstring(from: NSRange(location: s, length: e - s))
                text.draw(in: CGRect(x: tv.gutterWidth, y: y, width: bounds.width - tv.gutterWidth, height: h))
            }
        }
        // the shadow under the sticky lines (scrollbar.shadow)
        let ctx = UIGraphicsGetCurrentContext()
        ctx?.saveGState()
        let colors = [UIColor.black.withAlphaComponent(0.45).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            let top = CGFloat(lines.count) * h
            ctx?.drawLinearGradient(grad, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: top + 6), options: [])
        }
        ctx?.restoreGState()
    }

    // a sticky line takes you to it
    @objc private func tap(_ g: UITapGestureRecognizer) {
        guard let tv = textView else { return }
        let i = Int(g.location(in: self).y / Highlighter.lineHeight)
        guard lines.indices.contains(i) else { return }
        tv.revealLineAtTop(lines[i])
    }
}

// MARK: - The editor's commands

extension CodeTextView {

    // MARK: Lines: move and duplicate

    // Replaces text as a single undo step, without the typing helpers (auto-pairs, indentation…)
    func replaceText(_ r: NSRange, with s: String) {
        guard let a = position(from: beginningOfDocument, offset: r.location),
              let b = position(from: a, offset: r.length),
              let tr = textRange(from: a, to: b) else { return }
        programmatic = true
        replace(tr, withText: s)
        programmatic = false
    }

    // ⌥↓ / ⌥↑: the lines of the selection change place with the line below / above
    func moveLines(down: Bool) {
        guard isEditable else { return }
        clearExtraSelections()
        let ns = textStorage.string as NSString
        let block = lineBlockRange()
        let sel = selectedRange
        if down {
            let blockEnd = NSMaxRange(block)
            guard blockEnd < ns.length else { return }            // already the last line
            let next = ns.lineRange(for: NSRange(location: blockEnd, length: 0))
            var a = ns.substring(with: block)
            var b = ns.substring(with: next)
            if !b.hasSuffix("\n") {             // the line below is the last one, without "\n"
                b += "\n"
                a = String(a.dropLast())
            }
            replaceText(NSRange(location: block.location, length: block.length + next.length), with: b + a)
            selectedRange = NSRange(location: sel.location + (b as NSString).length, length: sel.length)
        } else {
            guard block.location > 0 else { return }
            let prev = ns.lineRange(for: NSRange(location: block.location - 1, length: 0))
            var a = ns.substring(with: block)
            var b = ns.substring(with: prev)
            if !a.hasSuffix("\n") {             // the block is the last line, without "\n"
                a += "\n"
                b = String(b.dropLast())
            }
            replaceText(NSRange(location: prev.location, length: prev.length + block.length), with: a + b)
            selectedRange = NSRange(location: sel.location - prev.length, length: sel.length)
        }
        delegate?.textViewDidChange?(self)
        scrollRangeToVisible(selectedRange)
    }

    // ⇧⌥↓ / ⇧⌥↑: a copy of the lines below (the cursor goes on the copy) / above
    func duplicateLines(down: Bool) {
        guard isEditable else { return }
        clearExtraSelections()
        let ns = textStorage.string as NSString
        let block = lineBlockRange()
        var text = ns.substring(with: block)
        let sel = selectedRange
        if !text.hasSuffix("\n") {
            // the last line: the copy goes after a new "\n"
            replaceText(NSRange(location: NSMaxRange(block), length: 0), with: "\n" + text)
            text += "\n"
            if down { selectedRange = NSRange(location: sel.location + (text as NSString).length, length: sel.length) }
            else { selectedRange = sel }
        } else {
            replaceText(NSRange(location: block.location, length: 0), with: text)
            selectedRange = down ? NSRange(location: sel.location + (text as NSString).length, length: sel.length) : sel
        }
        delegate?.textViewDidChange?(self)
        scrollRangeToVisible(selectedRange)
    }

    // MARK: Multiple cursors

    private var allSelections: [NSRange] { [selectedRange] + extraSelections }

    func clearExtraSelections() {
        guard !extraSelections.isEmpty else { return }
        extraSelections = []
        cursorsView.setNeedsDisplay()
    }

    // Sets the cursors: the first is the main one (the real cursor of the text view)
    func setSelections(_ list: [NSRange]) {
        var seen = Set<Int>()
        var unique: [NSRange] = []
        for r in list where !seen.contains(r.location) {
            seen.insert(r.location)
            unique.append(r)
        }
        guard let main = unique.first else { return }
        adjustingSelections = true
        selectedRange = main
        adjustingSelections = false
        extraSelections = Array(unique.dropFirst())
        cursorsView.setNeedsDisplay()
    }

    // The word around the cursor
    private func wordRange(at loc: Int) -> NSRange {
        let ns = textStorage.string as NSString
        func isWord(_ c: unichar) -> Bool {
            guard let s = Unicode.Scalar(c) else { return false }
            return CharacterSet.alphanumerics.contains(s) || c == 95
        }
        var a = loc, b = loc
        while a > 0 && isWord(ns.character(at: a - 1)) { a -= 1 }
        while b < ns.length && isWord(ns.character(at: b)) { b += 1 }
        return NSRange(location: a, length: b - a)
    }

    // ⌘D: the word under the cursor, then every press the next equal piece of text gets a cursor too
    func addNextOccurrence() {
        let ns = textStorage.string as NSString
        if selectedRange.length == 0 && extraSelections.isEmpty {
            let w = wordRange(at: selectedRange.location)
            if w.length > 0 { setSelections([w]) }
            return
        }
        let needle = ns.substring(with: selectedRange)
        guard !needle.isEmpty else { return }
        let all = allSelections
        let after = all.map { NSMaxRange($0) }.max() ?? 0
        var found = ns.range(of: needle, options: [], range: NSRange(location: after, length: ns.length - after))
        if found.location == NSNotFound {
            found = ns.range(of: needle, options: [], range: NSRange(location: 0, length: ns.length))
        }
        guard found.location != NSNotFound, !all.contains(where: { $0.location == found.location }) else { return }
        // the new one becomes the main cursor (like VS Code), the others stay
        setSelections([found] + all)
        scrollRangeToVisible(found)
    }

    // ⌘⇧L: a cursor on every occurrence of the selection (or of the word)
    func selectAllOccurrences() {
        let ns = textStorage.string as NSString
        var sel = selectedRange
        if sel.length == 0 { sel = wordRange(at: sel.location) }
        guard sel.length > 0 else { return }
        let needle = ns.substring(with: sel)
        var list: [NSRange] = [sel]
        var from = 0
        while from < ns.length {
            let r = ns.range(of: needle, options: [], range: NSRange(location: from, length: ns.length - from))
            if r.location == NSNotFound { break }
            if r.location != sel.location { list.append(r) }
            from = NSMaxRange(r)
        }
        setSelections(list)
    }

    // ⌥⌘↓ / ⌥⌘↑: a cursor on the line below / above, at the same column
    func addCursorVertically(down: Bool) {
        let ns = textStorage.string as NSString
        let all = allSelections
        guard let edge = down ? all.max(by: { $0.location < $1.location }) : all.min(by: { $0.location < $1.location }) else { return }
        let line = ns.lineRange(for: NSRange(location: edge.location, length: 0))
        let col = edge.location - line.location
        let target: NSRange
        if down {
            guard NSMaxRange(line) < ns.length || (NSMaxRange(line) == ns.length && ns.substring(with: line).hasSuffix("\n")) else { return }
            target = ns.lineRange(for: NSRange(location: min(NSMaxRange(line), ns.length), length: 0))
        } else {
            guard line.location > 0 else { return }
            target = ns.lineRange(for: NSRange(location: line.location - 1, length: 0))
        }
        var len = target.length
        if len > 0, NSMaxRange(target) <= ns.length, ns.character(at: NSMaxRange(target) - 1) == 10 { len -= 1 }
        let loc = target.location + min(col, len)
        setSelections(all + [NSRange(location: loc, length: 0)])
    }

    // ⌥ + click: a cursor where you click (the old ones stay)
    func addCursor(at point: CGPoint) {
        guard let p = closestPosition(to: point) else { return }
        let before = selectionBeforeOption ?? selectedRange
        selectionBeforeOption = nil
        let loc = offset(from: beginningOfDocument, to: p)
        if let i = extraSelections.firstIndex(where: { $0.location == loc && $0.length == 0 }) {
            extraSelections.remove(at: i)            // clicking a cursor again removes it
            cursorsView.setNeedsDisplay()
            return
        }
        setSelections([NSRange(location: loc, length: 0), before] + extraSelections)
    }

    // Typing with more cursors: the same text everywhere, as one undo step
    func multiInsert(_ text: String) {
        let all = allSelections
        let main = all[0]
        let order = all.sorted { $0.location > $1.location }
        undoManager?.beginUndoGrouping()
        for r in order { replaceText(r, with: text) }
        undoManager?.endUndoGrouping()
        let added = (text as NSString).length
        var shift = 0
        var newList: [(NSRange, Bool)] = []
        for r in all.sorted(by: { $0.location < $1.location }) {
            let loc = r.location + shift + added
            shift += added - r.length
            newList.append((NSRange(location: loc, length: 0), r == main))
        }
        let mainNew = newList.first { $0.1 }?.0 ?? newList[0].0
        setSelections([mainNew] + newList.filter { !$0.1 }.map(\.0))
        delegate?.textViewDidChange?(self)
    }

    // Backspace with more cursors: deletes the selections, or the character before each cursor
    func multiDeleteBackward() {
        let all = allSelections
        let main = all[0]
        let deletions: [(NSRange, Bool)] = all.map { r in
            (r.length > 0 ? r : NSRange(location: max(0, r.location - 1), length: r.location > 0 ? 1 : 0), r == main)
        }
        undoManager?.beginUndoGrouping()
        for d in deletions.sorted(by: { $0.0.location > $1.0.location }) where d.0.length > 0 {
            replaceText(d.0, with: "")
        }
        undoManager?.endUndoGrouping()
        var shift = 0
        var newList: [(NSRange, Bool)] = []
        for d in deletions.sorted(by: { $0.0.location < $1.0.location }) {
            newList.append((NSRange(location: d.0.location - shift, length: 0), d.1))
            shift += d.0.length
        }
        let mainNew = newList.first { $0.1 }?.0 ?? newList[0].0
        setSelections([mainNew] + newList.filter { !$0.1 }.map(\.0))
        delegate?.textViewDidChange?(self)
    }

    // MARK: Column selection
    
    func lineAndColumn(at p: CGPoint) -> (line: Int, col: Int)? {
        guard let pos = closestPosition(to: p) else { return nil }
        let loc = offset(from: beginningOfDocument, to: pos)
        let n = line(forChar: loc)
        let start = lineStarts[n - 1]
        // past the end of a short line, the column follows the finger (like VS Code)
        let spaceX = spaceWidth > 0 ? spaceWidth : 8
        let col = max(loc - start, Int(((p.x - textContainerInset.left) / spaceX).rounded()))
        return (n, max(0, col))
    }
    
    // A rectangle of text: one selection per line, from one column to the other
    func selectColumns(from a: (line: Int, col: Int), to b: (line: Int, col: Int)) {
        let ns = textStorage.string as NSString
        let starts = lineStarts
        let c0 = min(a.col, b.col), c1 = max(a.col, b.col)
        var list: [NSRange] = []
        var mainIndex = 0
        let step = b.line >= a.line ? 1 : -1
        var n = a.line
        while true {
            let s = starts[n - 1]
            let e = n < starts.count ? starts[n] - 1 : ns.length
            let len = e - s
            if c0 <= len {
                list.append(NSRange(location: s + c0, length: min(c1, len) - c0))
                if n == b.line { mainIndex = list.count - 1 }
            }
            if n == b.line { break }
            n += step
        }
        guard !list.isEmpty else { return }
        let main = list.remove(at: min(mainIndex, list.count - 1))
        setSelections([main] + list)
    }
    
    // MARK: Sticky Scroll

    // The headers (def, class, if, for, while… ending with ":") of the blocks that contain the first
    // line on screen, outermost first, at most 5
    func stickyLines() -> [Int] {
        let ns = textStorage.string as NSString
        guard ns.length > 0 else { return [] }
        let starts = lineStarts
        let topY = contentOffset.y - textContainerInset.top
        guard topY > 1 else { return [] }
        let g = layoutManager.glyphIndex(for: CGPoint(x: 0, y: topY + 1), in: textContainer)
        let firstChar = min(layoutManager.characterIndexForGlyph(at: g), ns.length - 1)
        let line = self.line(forChar: firstChar)

        // comments: skipped when looking for the headers, but a comment indented inside a block
        // still belongs to it (scrolling through the comments of a method shows its "def")
        func info(_ n: Int, comments: Bool = false) -> (indent: Int, text: String)? {
            let s = starts[n - 1]
            let e = n < starts.count ? starts[n] - 1 : ns.length
            let t = ns.substring(with: NSRange(location: s, length: max(0, e - s)))
            let trimmed = t.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || (trimmed.hasPrefix("#") && !comments) { return nil }
            var cols = 0
            for ch in t { if ch == " " { cols += 1 } else if ch == "\t" { cols += 4 - cols % 4 } else { break } }
            return (cols, trimmed)
        }

        // the blocks (at most 5, the inner ones) that contain a line, from the outer one
        func headers(_ line: Int) -> [Int] {
            var probe = line
            while probe <= starts.count, info(probe, comments: true) == nil, probe - line < 200 { probe += 1 }
            guard probe <= starts.count, var level = info(probe, comments: true)?.indent else { return [] }
            var out: [Int] = []
            var k = probe - 1
            while k >= 1 && level > 0 && probe - k < 3000 {
                if let i = info(k), i.indent < level {
                    if i.text.hasSuffix(":") { out.append(k) }
                    level = i.indent
                }
                k -= 1
            }
            return Array(out.reversed().suffix(5))
        }

        // the header lines take room: with n of them, the first line that is seen is the one n below. As many as the
        // blocks around that line: near the end of a block they go away one by one, and don't cover the next one
        for n in stride(from: 5, to: 0, by: -1) where line + n <= starts.count {
            let h = headers(line + n)
            if h.count >= n { return Array(h.prefix(n)) }
        }
        return []
    }

    // Scrolls so that a line is the first one on screen and puts the cursor there
    func revealLineAtTop(_ n: Int) {
        guard n >= 1, n <= lineStarts.count else { return }
        // up to a screen under it: before, the height of a long file is only an estimate
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(lineStarts[min(n + 80, lineStarts.count) - 1] + 1, textStorage.length)))
        guard let r = lineRect(n) else { return }
        let maxOffset = max(0, contentSize.height - bounds.height)
        setContentOffset(CGPoint(x: 0, y: min(max(r.minY - 2, 0), maxOffset)), animated: true)
        let starts = lineStarts
        if n <= starts.count {
            let ns = textStorage.string as NSString
            var loc = starts[n - 1]
            while loc < ns.length, ns.character(at: loc) == 32 || ns.character(at: loc) == 9 { loc += 1 }
            selectedRange = NSRange(location: loc, length: 0)
        }
    }
}
