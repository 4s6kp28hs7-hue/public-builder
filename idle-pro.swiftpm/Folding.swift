import UIKit

// MARK: - Code folding (the arrows next to the line numbers, like VS Code)
// A block (the lines indented under a line) can be closed: its lines are hidden by the layout
// (no glyphs, zero height) while the text stays the same, so saving, running and undo don't change.
// The folds are kept as ranges of hidden characters and follow the edits made above them.

extension CodeTextView {

    // MARK: Which lines are blocks

    // columns of indentation of a line; nil = empty or only spaces
    func indentColumns(_ n: Int) -> Int? {
        let ns = textStorage.string as NSString
        let starts = lineStarts
        guard n >= 1, n <= starts.count else { return nil }
        let s = starts[n - 1]
        let e = n < starts.count ? starts[n] - 1 : ns.length
        var cols = 0
        var i = s
        while i < e {
            let c = ns.character(at: i)
            if c == 32 { cols += 1 } else if c == 9 { cols += 4 - cols % 4 } else { return cols }
            i += 1
        }
        return nil
    }

    // a line that opens a block: the next line with text is more indented (quick: for the arrows)
    func isFoldable(_ n: Int) -> Bool {
        guard let base = indentColumns(n) else { return false }
        let count = lineStarts.count
        var k = n + 1
        while k <= count && k - n < 200 {
            if let c = indentColumns(k) { return c > base }
            k += 1
        }
        return false
    }
    
    // The lines a header line closes: from the next one to the last indented one (empty lines at the end excluded)
    func foldBlock(_ n: Int) -> ClosedRange<Int>? {
        guard let base = indentColumns(n) else { return nil }
        let count = lineStarts.count
        var k = n + 1
        var last = n
        while k <= count {
            if let c = indentColumns(k) {
                if c <= base { break }
                last = k
            }
            k += 1
        }
        return last > n ? (n + 1)...last : nil
    }

    // the characters hidden when line n is folded
    private func foldRange(_ n: Int) -> NSRange? {
        guard let b = foldBlock(n) else { return nil }
        let ns = textStorage.string as NSString
        let starts = lineStarts
        // from the first character of the block to its last "\n" included: every hidden line is hidden whole
        let from = starts[b.lowerBound - 1]
        let to = b.upperBound < starts.count ? starts[b.upperBound] : ns.length
        return to > from ? NSRange(location: from, length: to - from) : nil
    }

    func isHiddenChar(_ i: Int) -> Bool {
        for f in folds where i >= f.location && i < NSMaxRange(f) { return true }
        return false
    }

    // the fold whose header is line n
    func foldOfHeader(_ n: Int) -> NSRange? {
        let starts = lineStarts
        guard n >= 1, n < starts.count else { return nil }
        let next = starts[n]
        return folds.first { $0.location == next }
    }

    // MARK: Fold / unfold

    func toggleFold(_ n: Int) {
        if let f = foldOfHeader(n) { setFolds(folds.filter { $0 != f }, touched: f) } else { fold(n) }
    }

    func fold(_ n: Int) {
        guard foldOfHeader(n) == nil, let r = foldRange(n) else { return }
        // a fold that contains others replaces them
        let inner = folds.filter { NSIntersectionRange($0, r).length == $0.length }
        var list = folds.filter { f in !inner.contains(f) }
        list.append(r)
        setFolds(list, touched: r)
        // the cursor can't stay inside hidden lines: it goes to the end of the header
        if NSLocationInRange(selectedRange.location, r) {
            selectedRange = NSRange(location: max(0, r.location - 1), length: 0)
        }
    }

    // ⌥⌘[ : the block of the cursor (its line if it opens one, otherwise the block it's in)
    func foldAtCursor() {
        let n = cursorLine
        if foldBlock(n) != nil && foldOfHeader(n) == nil { fold(n); return }
        let mine = indentColumns(n) ?? 0
        var k = n - 1
        while k >= 1 {
            if let c = indentColumns(k), c < mine, foldBlock(k) != nil {
                if foldOfHeader(k) == nil { fold(k) }
                return
            }
            k -= 1
        }
    }

    // ⌥⌘] : the fold of the cursor line
    func unfoldAtCursor() {
        if let f = foldOfHeader(cursorLine) { setFolds(folds.filter { $0 != f }, touched: f) }
    }

    func foldAll() {
        let count = lineStarts.count
        var n = 1
        while n <= count {
            if let b = foldBlock(n) {
                fold(n)
                n = b.upperBound + 1          // the blocks inside are hidden with it
            } else {
                n += 1
            }
        }
    }

    func unfoldAll() {
        guard !folds.isEmpty else { return }
        let all = folds.reduce(folds[0]) { NSUnionRange($0, $1) }
        setFolds([], touched: all)
    }

    private func setFolds(_ list: [NSRange], touched: NSRange) {
        folds = list.sorted { $0.location < $1.location }
        let len = textStorage.length
        let r = NSIntersectionRange(NSRange(location: max(0, touched.location - 1), length: touched.length + 2),
                                    NSRange(location: 0, length: len))
        layoutManager.invalidateGlyphs(forCharacterRange: r, changeInLength: 0, actualCharacterRange: nil)
        layoutManager.invalidateLayout(forCharacterRange: r, actualCharacterRange: nil)
        lastKey = .zero
        setNeedsLayout()
        gutter.setNeedsDisplay()
        guides.setNeedsDisplay()
        minimap.setNeedsDisplay()
        updateCursorLine()
    }

    // Edits move the folds below them; an edit inside a fold opens it
    func adjustFolds(_ edited: NSRange, _ delta: Int) {
        guard !folds.isEmpty else { return }
        let oldEnd = NSMaxRange(edited) - delta              // where the edit ended before it happened
        var list: [NSRange] = []
        for f in folds {
            if oldEnd <= f.location {
                list.append(NSRange(location: f.location + delta, length: f.length))
            } else if edited.location >= NSMaxRange(f) {
                list.append(f)
            }
        }
        folds = list
    }

    // MARK: Layout: the hidden characters get no glyph and no height

    // MARK: Drawing helpers

    // where the "⋯" of a folded header goes (after its last character), in text container coordinates
    func foldMarkerRect(_ n: Int) -> CGRect? {
        guard let f = foldOfHeader(n) else { return nil }
        let ns = textStorage.string as NSString
        let headerEnd = f.location - 1            // the "\n" of the header
        let starts = lineStarts
        let s = starts[n - 1]
        let lm = layoutManager
        let r: CGRect
        if headerEnd > s {
            let g = lm.glyphIndexForCharacter(at: headerEnd - 1)
            r = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: textContainer)
        } else {
            let g = lm.glyphIndexForCharacter(at: min(s, ns.length - 1))
            r = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        }
        let h = Highlighter.lineHeight
        let frag = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: max(s, headerEnd - 1)), effectiveRange: nil)
        return CGRect(x: (headerEnd > s ? r.maxX : 0) + 6, y: frag.minY + (h - 14) / 2, width: 26, height: 14)
    }
}

// The layout delegate of the editor's layout manager: a separate object, because UITextView uses
// some of these methods for itself and implementing them on the text view broke it at launch.
final class FoldLayoutDelegate: NSObject, NSLayoutManagerDelegate {
    weak var tv: CodeTextView?

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: UIFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard let tv = tv, !tv.folds.isEmpty else { return 0 }
        let count = glyphRange.length
        var changed: [NSLayoutManager.GlyphProperty]?
        for i in 0..<count where tv.isHiddenChar(charIndexes[i]) {
            if changed == nil { changed = Array(UnsafeBufferPointer(start: props, count: count)) }
            changed?[i] = .null
        }
        guard var p = changed else { return 0 }
        p.withUnsafeMutableBufferPointer { buf in
            if let base = buf.baseAddress {
                layoutManager.setGlyphs(glyphs, properties: base, characterIndexes: charIndexes,
                                        font: aFont, forGlyphRange: glyphRange)
            }
        }
        return count
    }

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let tv = tv, !tv.folds.isEmpty else { return action }
        return tv.isHiddenChar(charIndex) ? .zeroAdvancement : action
    }

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<CGRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer,
                       forGlyphRange glyphRange: NSRange) -> Bool {
        guard let tv = tv, !tv.folds.isEmpty else { return false }
        let cr = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard cr.length > 0, tv.isHiddenChar(cr.location), tv.isHiddenChar(NSMaxRange(cr) - 1) else { return false }
        lineFragmentRect.pointee.size.height = 0
        lineFragmentUsedRect.pointee.size.height = 0
        return true
    }
}
