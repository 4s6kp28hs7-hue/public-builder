import SwiftUI
import UIKit
import Combine
import GameController

// MARK: - Syntax highlighting

enum Highlighter {
    // Text size from Settings (⌘+ / ⌘- / ⌘0); the editor updates it when the setting changes
    static var size = CGFloat(SettingsStore.shared.editorFontSize)
    static var font: UIFont { MonoFont.ui(size) }
    // VS Code on Apple devices: line height = 1.5 × font size, text centered in the line
    static var lineHeight: CGFloat { (size * 1.5).rounded() }
    static var paragraph: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = lineHeight
        p.maximumLineHeight = lineHeight
        return p
    }
    static var baselineOffset: CGFloat { max(0, (lineHeight - font.lineHeight) / 4) }
    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: base, .paragraphStyle: paragraph, .baselineOffset: baselineOffset]
    }
    // Colors from Settings › Syntax colors
    static var base: UIColor { UIColor(hex: SyntaxTheme.current.text) }
    
    static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    
    // Later rules win (strings and comments last)
    static let rules: [(NSRegularExpression, KeyPath<SyntaxTheme, UInt32>)] = [
        (rx(#"\b\d+(\.\d+)?\b"#), \.number),
        (rx(#"\b[A-Za-z_]\w*(?=\()"#), \.function),
        (rx(#"\b(print|input|len|range|int|float|str|list|dict|set|tuple|bool|sum|min|max|abs|sorted|enumerate|zip|map|filter|open|type|isinstance|round|reversed|any|all)\b"#),
         \.builtin),
        (rx(#"\b(True|False|None|self)\b"#), \.constant),
        (rx(#"\b(and|as|assert|async|await|break|class|continue|def|del|elif|else|except|finally|for|from|global|if|import|in|is|lambda|nonlocal|not|or|pass|raise|return|try|while|with|yield|match|case)\b"#),
         \.keyword),
        (rx(#"(?<=def )\w+"#), \.function),
        (rx(#"(?<=class )\w+"#), \.className),
        (rx(#"\"\"\"[\s\S]*?\"\"\"|'''[\s\S]*?'''|\"[^\"\n]*\"|'[^'\n]*'"#), \.string),
        (rx(#"#[^\n]*"#), \.comment)
    ]
    
    // plain = files that aren't Python (.txt, .csv, .json…): one color only
    // range = only those lines (after typing); nil = the whole file
    // language: the web languages (HTML, CSS, JavaScript, JSON) have their own colors (WebSyntax.swift)
    static func apply(to storage: NSTextStorage, plain: Bool = false, range: NSRange? = nil,
                      language: SyntaxLanguage = .python) {
        let lang: SyntaxLanguage = language == .python ? (plain ? .plain : .python) : language
        let all = NSRange(location: 0, length: storage.length)
        let full = range.map { NSIntersectionRange($0, all) } ?? all
        let s = storage.string
        let f = font
        let theme = SyntaxTheme.current
        storage.beginEditing()
        // Font and line height are set again only when some text doesn't have them (paste, new size):
        // changing them re-lays out the whole file, while colors only redraw it
        if needsBaseAttributes(storage, font: f, in: full) {
            storage.setAttributes([.font: f, .foregroundColor: UIColor(hex: theme.text),
                                   .paragraphStyle: paragraph, .baselineOffset: baselineOffset], range: full)
        } else {
            storage.addAttribute(.foregroundColor, value: UIColor(hex: theme.text), range: full)
        }
        if lang == .python {
            for (re, key) in rules {
                let color = UIColor(hex: theme[keyPath: key])
                re.enumerateMatches(in: s, range: full) { m, _, _ in
                    if let r = m?.range { storage.addAttribute(.foregroundColor, value: color, range: r) }
                }
            }
            if SettingsStore.shared.bracketColors { BracketColors.apply(to: storage, in: full) }
        } else if lang != .plain {
            WebSyntax.apply(lang, to: storage, in: full, theme: theme)
            if SettingsStore.shared.bracketColors && lang != .html { BracketColors.apply(to: storage, in: full) }
        }
        storage.endEditing()
    }
}

extension Highlighter {
    static func needsBaseAttributes(_ storage: NSTextStorage, font f: UIFont, in range: NSRange? = nil) -> Bool {
        let full = range ?? NSRange(location: 0, length: storage.length)
        guard full.length > 0 else { return false }
        var r = NSRange()
        let cur = storage.attribute(.font, at: full.location, longestEffectiveRange: &r, in: full) as? UIFont
        if r.length != full.length || cur != f { return true }
        let p = storage.attribute(.paragraphStyle, at: full.location, longestEffectiveRange: &r, in: full) as? NSParagraphStyle
        return r.length != full.length || p?.minimumLineHeight != lineHeight
    }
}

// MARK: - Auto-closing pairs (VS Code style)

enum AutoPair {
    static let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'"]
    static let closers: Set<Character> = [")", "]", "}"]
    static let quotes: Set<Character> = ["\"", "'"]
    static let closeBefore: Set<Character> = [";", ":", ".", ",", "=", "}", "]", ")", ">"]
    static let stringPrefixes: Set<String> = ["r", "u", "b", "f", "rb", "br", "fr", "rf"]
    
    enum Context { case code, string(Character), comment }
    
    static func char(_ ns: NSString, _ i: Int) -> Character? {
        guard i >= 0, i < ns.length, let s = Unicode.Scalar(ns.character(at: i)) else { return nil }
        return Character(s)
    }
    
    static func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
    
    static func hasStringPrefix(_ ns: NSString, _ loc: Int) -> Bool {
        var i = loc
        var word = ""
        while i > 0, let ch = char(ns, i - 1), isWord(ch) {
            word = String(ch) + word
            i -= 1
        }
        return stringPrefixes.contains(word.lowercased())
    }
    
    static func context(_ ns: NSString, _ loc: Int) -> Context {
        let n = min(max(loc, 0), ns.length)
        var i = 0
        var quote: unichar = 0
        var triple = false
        var comment = false
        while i < n {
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
                if i + 2 < n, ns.character(at: i + 1) == c, ns.character(at: i + 2) == c {
                    triple = true; i += 2
                }
            }
            i += 1
        }
        if comment { return .comment }
        if quote != 0, let s = Unicode.Scalar(quote) { return .string(Character(s)) }
        return .code
    }
}

// MARK: - Code editor

// MARK: - Indent guides (editorIndentGuide of VS Code)
// The thin vertical lines in the indentation, one per level; the one of the block with the cursor is brighter.
// Drawn behind the text, only for the lines on screen, like the margin.

final class IndentGuideView: UIView {
    weak var textView: CodeTextView?
    
    override func draw(_ rect: CGRect) {
        guard let tv = textView else { return }
        drawCoverage(tv)
        drawInlineNotes(tv)
        drawExtHighlights(tv)
        drawFindMatches(tv)
        guard SettingsStore.shared.indentGuides else { return }
        let lm = tv.layoutManager
        let tc = tv.textContainer
        let ns = tv.textStorage.string as NSString
        guard ns.length > 0, lm.numberOfGlyphs > 0 else { return }
        let topInset = tv.textContainerInset.top
        let originY = tv.contentOffset.y              // where the visible part starts (not the frame, it may lag)
        if abs(frame.minY - originY) > 0.5 { DispatchQueue.main.async { [weak tv] in tv?.positionOverlays() } }
        let step = tv.spaceWidth * 4
        let starts = tv.lineStarts
        let lineCount = starts.count
        
        // indentation of a line in levels of 4 columns; nil = empty (only spaces)
        var cache: [Int: Int?] = [:]
        func raw(_ n: Int) -> Int? {
            if let c = cache[n] { return c }
            let s = starts[n - 1]
            let e = n < lineCount ? starts[n] - 1 : ns.length
            var cols = 0
            var i = s
            var blank = true
            while i < e {
                let c = ns.character(at: i)
                if c == 32 { cols += 1 } else if c == 9 { cols += 4 - cols % 4 } else { blank = false; break }
                i += 1
            }
            let v: Int? = blank ? nil : (cols + 3) / 4
            cache[n] = v
            return v
        }
        // an empty line: like VS Code (Python): if the code below is deeper, one level more than above
        // (the guide of the block that starts goes through it), otherwise the level of the code below
        func level(_ n: Int) -> Int {
            if let v = raw(n) { return v }
            var up = -1, down = -1
            var k = n - 1
            while k >= 1 && n - k < 400 { if let v = raw(k) { up = v; break }; k -= 1 }
            k = n + 1
            while k <= lineCount && k - n < 400 { if let v = raw(k) { down = v; break }; k += 1 }
            if up < 0 || down < 0 { return 0 }
            return up < down ? min(up + 1, down) : down
        }
        
        // the block with the cursor: on a line that opens a block ("if …:") it's the block below
        let cur = min(max(tv.cursorLine, 1), lineCount)
        var activeLevel = level(cur)
        var anchor = cur
        var next = cur + 1
        while next <= lineCount && raw(next) == nil && next - cur < 400 { next += 1 }
        if next <= lineCount, let nl = raw(next), nl > activeLevel, raw(cur) != nil {
            activeLevel = nl
            anchor = next
        }
        var activeFrom = anchor, activeTo = anchor
        if activeLevel > 0 {
            while activeFrom > 1 && level(activeFrom - 1) >= activeLevel && anchor - activeFrom < 2000 { activeFrom -= 1 }
            while activeTo < lineCount && level(activeTo + 1) >= activeLevel && activeTo - anchor < 2000 { activeTo += 1 }
        }
        
        let normal = VS.lineNumber.withAlphaComponent(0.35)
        let active = VS.lineNumber.withAlphaComponent(0.9)
        let visible = CGRect(x: 0, y: originY - topInset - 2, width: max(tc.size.width, 1), height: bounds.height + 4)
        // line by line, each one placed by the layout itself (no line on screen is ever skipped)
        let lines = tv.visibleLines(in: visible)
        // the "⋯" after a folded line (editor.foldPlaceholderForeground in a small box)
        if !tv.folds.isEmpty {
            let dots = "⋯" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12, weight: .bold),
                                                        .foregroundColor: VS.lineNumberActive]
            for v in lines {
                guard let r = tv.foldMarkerRect(v.line) else { continue }
                let box = CGRect(x: r.minX, y: r.minY + topInset - originY, width: r.width, height: r.height)
                VS.lineNumber.withAlphaComponent(0.25).setFill()
                UIBezierPath(roundedRect: box, cornerRadius: 3).fill()
                let sz = dots.size(withAttributes: attrs)
                dots.draw(at: CGPoint(x: box.midX - sz.width / 2, y: box.midY - sz.height / 2), withAttributes: attrs)
            }
        }
        for v in lines {
            let l = level(v.line)
            guard l > 0 else { continue }
            let y = v.y + topInset - originY
            for k in 0..<l {
                let isActive = k == activeLevel - 1 && v.line >= activeFrom && v.line <= activeTo
                (isActive ? active : normal).setFill()
                UIRectFill(CGRect(x: floor(CGFloat(k) * step), y: y, width: 1, height: v.height))
            }
        }
    }
}

extension CodeTextView {
    // Puts a new text in the editor changing only the part that differs, so the cursor and the
    // selection stay on the same text (an edit of someone else above moves them along)
    func replaceTextKeepingCursor(_ new: String) {
        let old = textStorage.string as NSString
        let n = new as NSString
        let ol = old.length, nl = n.length
        var p = 0
        while p < ol && p < nl && old.character(at: p) == n.character(at: p) { p += 1 }
        var s = 0
        while s < ol - p && s < nl - p && old.character(at: ol - 1 - s) == n.character(at: nl - 1 - s) { s += 1 }
        let r = NSRange(location: p, length: ol - p - s)
        let repl = n.substring(with: NSRange(location: p, length: nl - p - s))
        let rl = (repl as NSString).length
        let delta = rl - r.length
        let sel = selectedRange
        func map(_ x: Int) -> Int {
            if x <= r.location { return x }
            if x >= NSMaxRange(r) { return x + delta }
            return r.location + rl
        }
        // through the text input (not the storage): the change is one undo step, so ⌘Z keeps working
        // (before, the whole undo history was erased at every change from outside)
        guard let ta = position(from: beginningOfDocument, offset: r.location),
              let tb = position(from: ta, offset: r.length),
              let tr = textRange(from: ta, to: tb) else { return }
        programmatic = true
        applyingExternal = true
        replace(tr, withText: repl)
        applyingExternal = false
        let a = min(map(sel.location), nl), b = min(map(NSMaxRange(sel)), nl)
        selectedRange = NSRange(location: a, length: max(0, b - a))
        programmatic = false
    }
}

// The notes of the extensions at the end of a line (Error Lens…), with the line tinted
extension IndentGuideView {
    // the matches of ⌘F (editor.findMatchHighlightBackground, the current one editor.findMatchBackground)
    func drawFindMatches(_ tv: CodeTextView) {
        guard !tv.findMatches.isEmpty else { return }
        let lm = tv.layoutManager
        let len = tv.textStorage.length
        let topInset = tv.textContainerInset.top
        let originY = tv.contentOffset.y
        let other = UIColor(hex: 0xEA5C00).withAlphaComponent(0.33)
        let main = UIColor(hex: 0x9E6A03).withAlphaComponent(0.85)
        // only the matches on screen
        let visible = CGRect(x: 0, y: originY - topInset, width: 100_000, height: bounds.height)
        let shown = lm.glyphRange(forBoundingRect: visible, in: tv.textContainer)
        let chars = lm.characterRange(forGlyphRange: shown, actualGlyphRange: nil)
        for (i, r) in tv.findMatches.enumerated() where NSMaxRange(r) <= len {
            if NSMaxRange(r) < chars.location || r.location > NSMaxRange(chars) { continue }
            let g = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            (i == tv.findCurrent ? main : other).setFill()
            lm.enumerateEnclosingRects(forGlyphRange: g, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                       in: tv.textContainer) { rr, _ in
                UIRectFill(CGRect(x: rr.minX, y: rr.minY + topInset - originY, width: max(rr.width, 2), height: rr.height))
            }
        }
    }

    func drawInlineNotes(_ tv: CodeTextView) {
        guard !tv.inlineNotes.isEmpty else { return }
        let lm = tv.layoutManager
        let ns = tv.textStorage.string as NSString
        guard ns.length > 0 else { return }
        let starts = tv.lineStarts
        let topInset = tv.textContainerInset.top
        let originY = tv.contentOffset.y
        let font = UIFont.italicSystemFont(ofSize: max(10, Highlighter.size - 1))
        for (n, note) in tv.inlineNotes {
            guard n >= 1, n <= starts.count else { continue }
            let s = starts[n - 1]
            guard s < ns.length, !tv.isHiddenChar(s) else { continue }
            let e = n < starts.count ? starts[n] - 1 : ns.length
            let g = lm.glyphIndexForCharacter(at: s)
            let lineRect = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            var x: CGFloat = 0
            if e > s {
                let gr = lm.glyphRange(forCharacterRange: NSRange(location: s, length: e - s), actualCharacterRange: nil)
                x = lm.boundingRect(forGlyphRange: gr, in: tv.textContainer).maxX
            }
            let y = lineRect.minY + topInset - originY
            guard y > -lineRect.height, y < bounds.height + lineRect.height else { continue }
            let color = UIColor(hex: note.color)
            color.withAlphaComponent(0.13).setFill()
            UIRectFill(CGRect(x: 0, y: y, width: bounds.width, height: lineRect.height))
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let str = note.text as NSString
            let sz = str.size(withAttributes: attrs)
            var tx = x + tv.spaceWidth * 3
            if let name = note.icon,
               let img = name.hasPrefix("ai:") ? AIAgent(rawValue: String(name.dropFirst(3)))?.logo(size: 32) : UIImage(named: name) {
                let side = min(lineRect.height - 4, font.lineHeight + 1)
                img.draw(in: CGRect(x: tx, y: y + (lineRect.height - side) / 2, width: side, height: side))
                tx += side + 4
            }
            str.draw(at: CGPoint(x: tx, y: y + (lineRect.height - sz.height) / 2), withAttributes: attrs)
        }
    }
}

final class GutterView: UIView {
    weak var textView: CodeTextView?
    // Like VS Code: glyph margin (breakpoints, debug arrow) | line numbers | folding space
    static let glyphMargin: CGFloat = 18
    static let foldingSpace: CGFloat = 26
    
    // The margin is as tall as the visible part of the editor and moves with the scroll:
    // only the lines on screen are drawn (a margin as tall as the whole file made long files slow)
    override func draw(_ rect: CGRect) {
        guard let tv = textView else { return }
        let lm = tv.layoutManager
        let tc = tv.textContainer
        let ns = tv.textStorage.string as NSString
        let numberFont = MonoFont.ui(Highlighter.size)
        let attrs: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: VS.lineNumber]
        let activeAttrs: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: VS.lineNumberActive]
        let errorAttrs: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: UIColor(hex: 0xF85149)]
        let topInset = tv.textContainerInset.top
        let originY = tv.contentOffset.y               // where the visible part starts (the frame may lag behind)
        if abs(frame.minY - originY) > 0.5 { DispatchQueue.main.async { [weak tv] in tv?.positionOverlays() } }
        let numbersRight = bounds.width - GutterView.foldingSpace
        
        func drawNum(_ n: Int, _ yInText: CGFloat, _ h: CGFloat) {
            let mid = yInText + topInset - originY + h / 2
            if let t = tv.testMarks[n], !tv.breakpoints.contains(n), tv.currentLine != n {
                CodeTextView.drawTestMark(t, midY: mid)
            } else if tv.breakpoints.contains(n) || tv.hoverLine == n {
                let d: CGFloat = 10
                let c = UIColor(hex: 0xE51400).withAlphaComponent(tv.breakpoints.contains(n) ? 1 : 0.45)
                c.setFill()
                UIBezierPath(ovalIn: CGRect(x: (GutterView.glyphMargin - d) / 2 + 1, y: mid - d / 2,
                                            width: d, height: d)).fill()
            }
            if tv.currentLine == n {
                // the yellow arrow of the paused debugger
                let p = UIBezierPath()
                let x: CGFloat = 3, w: CGFloat = 13, hh: CGFloat = 10
                p.move(to: CGPoint(x: x, y: mid - hh / 2))
                p.addLine(to: CGPoint(x: x + w - 5, y: mid - hh / 2))
                p.addLine(to: CGPoint(x: x + w, y: mid))
                p.addLine(to: CGPoint(x: x + w - 5, y: mid + hh / 2))
                p.addLine(to: CGPoint(x: x, y: mid + hh / 2))
                p.close()
                UIColor(hex: 0xFFCC00).setFill()
                p.fill()
            }
            if let run = tv.coverageLines[n] {
                GutterView.drawCoverageBar(run, top: yInText + topInset - originY, height: h, numbersRight: numbersRight)
            }
            if let m = tv.changeMarks[n] {
                // the Source Control bar between the numbers and the code
                let top = yInText + topInset - originY
                let x = numbersRight + 6
                switch m {
                case 1, 2:
                    UIColor(hex: m == 1 ? 0x2EA043 : 0x0078D4).setFill()
                    UIBezierPath(rect: CGRect(x: x, y: top, width: 3, height: h)).fill()
                default:
                    let y = m == 3 ? top : top + h
                    let p = UIBezierPath()
                    p.move(to: CGPoint(x: x, y: y - 4))
                    p.addLine(to: CGPoint(x: x + 6, y: y))
                    p.addLine(to: CGPoint(x: x, y: y + 4))
                    p.close()
                    UIColor(hex: 0xF85149).setFill()
                    p.fill()
                }
            }
            let s = "\(n)" as NSString
            let a = (tv.errorLine == n) ? errorAttrs : (tv.cursorLine == n ? activeAttrs : attrs)
            let size = s.size(withAttributes: a)
            s.draw(at: CGPoint(x: numbersRight - size.width, y: mid - size.height / 2), withAttributes: a)
        }
        
        // The visible part of the text, in the coordinates of the text container
        let visible = CGRect(x: 0, y: originY - topInset - 2, width: max(tc.size.width, 1), height: bounds.height + 4)
        // every line on screen, placed by the layout one by one (a number is never skipped)
        let chevronFont = CodiconFont.ctFont(14) as UIFont      // a UIFont: a SwiftUI Font here crashes the drawing
        for v in tv.visibleLines(in: visible) {
            drawNum(v.line, v.y, v.firstHeight)
            // the folding arrow: ⌄ on a block (faint), › on a folded one (always visible)
            let folded = tv.foldOfHeader(v.line) != nil
            if folded || tv.isFoldable(v.line) {
                let icon = (folded ? CI.chevronRight : CI.chevronDown).char as NSString
                let color = VS.lineNumberActive.withAlphaComponent(folded ? 0.9 : 0.4)
                let a: [NSAttributedString.Key: Any] = [.font: chevronFont, .foregroundColor: color]
                let sz = icon.size(withAttributes: a)
                let mid = v.y + topInset - originY + v.firstHeight / 2
                icon.draw(at: CGPoint(x: numbersRight + (GutterView.foldingSpace - sz.width) / 2, y: mid - sz.height / 2),
                          withAttributes: a)
            }
        }
        if ns.length == 0 || ns.character(at: ns.length - 1) == 10 {
            let r = lm.extraLineFragmentRect
            let y = r.height > 0 ? r.minY : 0
            let h = r.height > 0 ? r.height : Highlighter.lineHeight
            if y + h >= visible.minY && y <= visible.maxY {
                drawNum(tv.lineStarts.count, y, h)
            }
        }
    }
}

// Where the cursor is, for the status bar ("Ln 12, Col 5"). Its own object: only the status bar redraws.
// One per window (it lives in the EditorController of the window), so two windows don't mix their cursors
final class CursorStatus: ObservableObject {
    @Published var line = 1
    @Published var column = 1
    @Published var selected = 0
    
    func update(_ tv: UITextView) {
        let r = tv.selectedRange
        let l: Int
        let col: Int
        if let c = tv as? CodeTextView {
            let loc = min(r.location, c.textStorage.length)
            l = c.line(forChar: loc)
            col = loc - c.lineStarts[l - 1] + 1
        } else {
            let ns = tv.textStorage.string as NSString
            let loc = min(r.location, ns.length)
            let before = ns.substring(to: loc)
            l = before.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
            let lineStart = (before as NSString).range(of: "\n", options: .backwards)
            col = (lineStart.location == NSNotFound ? loc : loc - lineStart.location - 1) + 1
        }
        if l != line { line = l }
        if col != column { column = col }
        if r.length != selected { selected = r.length }
    }
}

// Lets our tap recognizer work alongside UITextView's own gestures
// The drag of the column selection: only in Column Selection Mode, or with ⇧⌥ held (trackpad).
// A top-level class with one method per name: Swift Playgrounds can't hot-reload overloads in a nested class.
final class ColumnSelectionDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var tv: CodeTextView?
    init(_ tv: CodeTextView) { self.tv = tv }
    
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let tv = tv else { return false }
        // not on the margin, the minimap or the sticky lines
        let p = touch.location(in: tv)
        let inText = p.x >= tv.gutterWidth && (tv.minimap.isHidden || !tv.minimap.frame.contains(p))
            && (tv.sticky.isHidden || !tv.sticky.frame.contains(p))
        tv.columnPanActive = inText && tv.columnMode
        return inText
    }
    
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let tv = tv else { return false }
        let on = tv.columnMode || g.modifierFlags.isSuperset(of: [.shift, .alternate])
        tv.columnPanActive = on
        return on
    }
}

final class SimultaneousTapDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

final class CodeTextView: UITextView, NSTextStorageDelegate {
    let gutter = GutterView()
    
    // Where each line starts (UTF-16 offsets), rebuilt only after the text changes.
    // Line numbers, the cursor box and the status bar use it instead of counting "\n" every time.
    private var lineStartsCache: [Int]?
    var lineStarts: [Int] {
        if let c = lineStartsCache { return c }
        let ns = textStorage.string as NSString
        let len = ns.length
        var starts = [0]
        var buf = [unichar](repeating: 0, count: 4096)
        var pos = 0
        while pos < len {
            let n = min(4096, len - pos)
            ns.getCharacters(&buf, range: NSRange(location: pos, length: n))
            for i in 0..<n where buf[i] == 10 { starts.append(pos + i + 1) }
            pos += n
        }
        lineStartsCache = starts
        return starts
    }
    
    // 1-based line of a character offset (binary search)
    func line(forChar i: Int) -> Int {
        let s = lineStarts
        var lo = 0, hi = s.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if s[mid] <= i { lo = mid } else { hi = mid - 1 }
        }
        return lo + 1
    }
    
    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorage.EditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        if editedMask.contains(.editedCharacters) {
            lineStartsCache = nil
            pendingEdit = pendingEdit.map { NSUnionRange($0, editedRange) } ?? editedRange
            textGeneration &+= 1
            adjustFolds(editedRange, delta)
        }
    }
    // What was typed since the last coloring: only those lines get colored again
    var pendingEdit: NSRange?
    let lineHL = UIView()
    let errorHL = UIView()
    let cursorHL = UIView()          // the thin box around the cursor line (editor.lineHighlightBorder)
    private(set) var gutterWidth: CGFloat = 70
    // Line under the pointer in the margin: VS Code shows a faint breakpoint there
    // MARK: Lines on screen (for the margin and the indent guides)
    
    struct VisibleLine {
        let line: Int
        let y: CGFloat              // top, in the text container
        let height: CGFloat         // all its rows (a long line wraps)
        let firstHeight: CGFloat    // its first row (where the number goes)
    }
    
    // The lines inside `visible`, from the first one: each is asked to the layout manager directly,
    // which lays it out if it isn't yet. The empty line after a final "\n" is drawn by the margin itself.
    func visibleLines(in visible: CGRect) -> [VisibleLine] {
        let lm = layoutManager
        let tc = textContainer
        let ns = textStorage.string as NSString
        let len = ns.length
        guard len > 0 else { return [] }
        let starts = lineStarts
        let firstGlyph = lm.glyphIndex(for: CGPoint(x: 0, y: max(0, visible.minY)), in: tc)
        let firstChar = min(lm.characterIndexForGlyph(at: firstGlyph), len - 1)
        var n = line(forChar: firstChar)
        var out: [VisibleLine] = []
        while n <= starts.count {
            let s = starts[n - 1]
            if s >= len { break }
            // a folded block: jump to the first line after it
            if let f = folds.first(where: { s >= $0.location && s < NSMaxRange($0) }) {
                let after = NSMaxRange(f)
                if after >= len { break }
                n = line(forChar: after)
                continue
            }
            let r0 = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: s), effectiveRange: nil)
            if r0.minY > visible.maxY { break }
            let last = n < starts.count ? max(s, starts[n] - 1) : len - 1
            let r1 = last > s
                ? lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: last), effectiveRange: nil)
                : r0
            if r1.maxY >= visible.minY {
                out.append(VisibleLine(line: n, y: r0.minY, height: max(r0.height, r1.maxY - r0.minY),
                                       firstHeight: r0.height))
            }
            n += 1
        }
        return out
    }
    
    // MARK: Source Control marks (editorGutter.added / modified / deleted of VS Code)
    
    var gitBase: String? {
        didSet { scheduleMarks(0) }
    }
    var changeMarks: [Int: UInt8] = [:]          // line → 1 added, 2 modified, 3 deleted above, 4 deleted below
    private var marksWork: DispatchWorkItem?
    private var marksGeneration = 0
    
    func scheduleMarks(_ delay: Double = 0.35) {
        marksWork?.cancel()
        guard let base = gitBase else {
            if !changeMarks.isEmpty {
                changeMarks = [:]
                gutter.setNeedsDisplay()
            }
            return
        }
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let text = self.textStorage.string
            self.marksGeneration += 1
            let gen = self.marksGeneration
            DispatchQueue.global(qos: .utility).async {
                let m = GitMarks.compute(base: base, text: text)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, gen == self.marksGeneration else { return }
                    if m != self.changeMarks {
                        self.changeMarks = m
                        self.gutter.setNeedsDisplay()
                    }
                }
            }
        }
        marksWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }
    
    var hoverLine: Int? {
        didSet { if oldValue != hoverLine { gutter.setNeedsDisplay() } }
    }
    var cursorLine: Int = 1 {
        didSet {
            if oldValue != cursorLine {
                gutter.setNeedsDisplay()
                guides.setNeedsDisplay()
            }
        }
    }
    let guides = IndentGuideView()
    
    // Power editing (EditorPower.swift)
    var extraSelections: [NSRange] = []          // the cursors besides the real one
    var adjustingSelections = false
    let cursorsView = MultiCursorView()
    let minimap = MinimapView()
    let sticky = StickyScrollView()
    private var powerSubs: [AnyCancellable] = []
    private var stickyKey = ""
    var textGeneration = 0                       // changes at every edit (for what's computed from the text)
    var minimapOn: Bool { SettingsStore.shared.minimap && bounds.width >= 520 }
    // the width of a space in the editor font (where the indent guides go)
    private(set) var spaceWidth: CGFloat = (" " as NSString).size(withAttributes: [.font: MonoFont.ui(Highlighter.size)]).width
    var onGutterTap: ((Int) -> Void)?
    var autoFocus = false
    // true while the editor changes the text itself (indent, comment, completion): auto-pairing is skipped
    var programmatic = false
    // the matches of the find widget (⌘F), tinted behind the text by the indent guides view
    var findMatches: [NSRange] = [] { didSet { guides.setNeedsDisplay() } }
    var findCurrent = -1 { didSet { if findCurrent != oldValue { guides.setNeedsDisplay() } } }
    // true while a change from outside the editor is applied (it mustn't go back to the file as typing)
    var applyingExternal = false
    var holdChange = false           // replace(_:withText:) is at work: the delegate hears of it at the end
    var changeHeld = false
    // while the completion popup is open, the arrows and Esc go to it
    var completionVisible = false
    var completionHandler: ((CompletionKey) -> Bool)?
    weak var ghost: GhostTextView?               // the code suggested in gray (InlineSuggestion.swift)
    var onGhostDismiss: (() -> Void)?
    // The completion popup lives inside the editor, so it scrolls with the text
    var completionPopup: UIView?
    var onPopupTap: ((Int) -> Void)?
    private(set) var fontSize: CGFloat = 0
    // Not a Python file: no colors and no autocomplete
    var plainText = false {
        didSet { if oldValue != plainText { rehighlight() } }
    }
    // the colors: Python or a web language (HTML, CSS, JavaScript, JSON)
    var language: SyntaxLanguage = .python {
        didSet { if oldValue != language { rehighlight() } }
    }
    private var fontSub: AnyCancellable?
    private var themeSub: AnyCancellable?
    private var guidesSub: AnyCancellable?
    private var didFocus = false
    var lastKey = CGSize.zero
    var folds: [NSRange] = []                    // hidden characters of the folded blocks (Folding.swift)
    // the notes of the extensions at the end of the lines (Error Lens…)
    var inlineNotes: [Int: InlineNote] = [:] {
        didSet { if oldValue != inlineNotes { guides.setNeedsDisplay(); lensKey = "" } }
    }
    // phase 5.1 (EditorLens.swift): CodeLens of the extensions above… at the end of their lines, and ranges tinted
    var codeLenses: [Int: [ExtLens]] = [:] {
        didSet { if oldValue != codeLenses { lensKey = ""; setNeedsLayout() } }
    }
    var lensFile = ""
    var lensViews: [UIView] = []
    var lensKey = ""
    // phase 6 (Testing.swift): the tests of this file in the margin (▶ ✓ ✗), tap = run that test
    var testMarks: [Int: TestState] = [:] {
        didSet { if oldValue != testMarks { gutter.setNeedsDisplay(); testAnchorKey = ""; setNeedsLayout() } }
    }
    var testAnchorViews: [UIView] = []
    var testAnchorKey = ""
    // phase 6 build B (TestingMore.swift): coverage of the last run with coverage — line → run / not run
    var coverageLines: [Int: Bool] = [:] {
        didSet { if oldValue != coverageLines { gutter.setNeedsDisplay(); guides.setNeedsDisplay() } }
    }
    var extHighlights: [ExtHighlight] = [] {
        didSet { if oldValue != extHighlights { guides.setNeedsDisplay() } }
    }
    private let foldLayout = FoldLayoutDelegate()
    // column selection (Selection › Column Selection Mode, or ⇧⌥ + drag)
    var columnMode = false
    var columnPanActive = false
    var columnStart: (line: Int, col: Int)?
    private let tapDelegate = SimultaneousTapDelegate()
    static let indentUnit = "    "
    
    var breakpoints: Set<Int> = [] {
        didSet { if oldValue != breakpoints { gutter.setNeedsDisplay() } }
    }
    var currentLine: Int? {
        didSet {
            if oldValue != currentLine {
                setNeedsLayout()
                gutter.setNeedsDisplay()
                scrollToCurrent()
            }
        }
    }
    var errorLine: Int? {
        didSet {
            if oldValue != errorLine {
                setNeedsLayout()
                gutter.setNeedsDisplay()
            }
        }
    }
    
    init() {
        let storage = NSTextStorage()
        let lm = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        lm.addTextContainer(container)
        storage.addLayoutManager(lm)
        super.init(frame: .zero, textContainer: container)
        storage.delegate = self
        foldLayout.tv = self
        lm.delegate = foldLayout                 // folding hides lines through the layout (Folding.swift)
        textContainerInset = UIEdgeInsets(top: 0, left: gutterWidth, bottom: 14, right: 14)
        // editor.stackFrameHighlightBackground of VS Code
        lineHL.backgroundColor = UIColor(red: 1, green: 1, blue: 0, alpha: 0.2)
        errorHL.backgroundColor = UIColor(hex: 0xF85149).withAlphaComponent(0.14)
        cursorHL.backgroundColor = .clear
        cursorHL.layer.borderWidth = 2
        cursorHL.layer.borderColor = VS.lineHighlight.cgColor
        cursorHL.isUserInteractionEnabled = false
        insertSubview(cursorHL, at: 0)
        for v in [errorHL, lineHL] {
            v.isUserInteractionEnabled = false
            v.isHidden = true
            insertSubview(v, at: 0)
        }
        guides.textView = self
        guides.isOpaque = false
        guides.backgroundColor = .clear
        guides.isUserInteractionEnabled = false
        insertSubview(guides, at: 0)
        guidesSub = SettingsStore.shared.$indentGuides
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.guides.setNeedsDisplay() }
        gutter.textView = self
        gutter.isOpaque = false
        gutter.backgroundColor = .clear
        gutter.isUserInteractionEnabled = false
        addSubview(gutter)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = tapDelegate
        addGestureRecognizer(tap)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        fontSub = SettingsStore.shared.$editorFontSize
            .receive(on: DispatchQueue.main)
            .sink { [weak self] v in self?.applyFontSize(CGFloat(v)) }
        themeSub = SettingsStore.shared.$syntaxThemeID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rehighlight() }
        
        // minimap, sticky scroll and the extra cursors, over the text
        minimap.textView = self
        addSubview(minimap)
        sticky.textView = self
        sticky.isHidden = true
        addSubview(sticky)
        cursorsView.textView = self
        cursorsView.isOpaque = false
        cursorsView.backgroundColor = .clear
        cursorsView.isUserInteractionEnabled = false
        addSubview(cursorsView)
        let columnPan = UIPanGestureRecognizer(target: self, action: #selector(columnDrag(_:)))
        columnPan.delegate = columnDelegate
        columnPan.maximumNumberOfTouches = 1
        addGestureRecognizer(columnPan)
        let optionClick = UITapGestureRecognizer(target: self, action: #selector(optionClick(_:)))
        optionClick.delegate = optionDelegate
        addGestureRecognizer(optionClick)
        let s = SettingsStore.shared
        powerSubs.append(s.$minimap.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.setNeedsLayout() })
        powerSubs.append(s.$stickyScroll.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.scheduleSticky() })
        powerSubs.append(s.$bracketColors.receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.rehighlight() }
        })
    }
    
    // ⌥ + click only (the normal taps go on to the text view)
    private lazy var optionDelegate = OptionClickDelegate(self)
    // the cursor before the ⌥ + click (the text view may move it to the click point too)
    var selectionBeforeOption: NSRange?
    var optionClickTime = Date.distantPast
    final class OptionClickDelegate: NSObject, UIGestureRecognizerDelegate {
        weak var tv: CodeTextView?
        init(_ tv: CodeTextView) { self.tv = tv }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
            guard event.modifierFlags.contains(.alternate), let tv = tv else { return false }
            tv.selectionBeforeOption = tv.selectedRange
            tv.optionClickTime = Date()
            return true
        }
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }
    }
    
    @objc private func optionClick(_ g: UITapGestureRecognizer) {
        addCursor(at: g.location(in: self))
    }
    
    // Column selection: in Column Selection Mode every drag, otherwise ⇧⌥ + drag (with the trackpad)
    private lazy var columnDelegate = ColumnSelectionDelegate(self)
    
    @objc private func columnDrag(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            columnStart = lineAndColumn(at: p)
            if isEditable && !isFirstResponder { becomeFirstResponder() }
            fallthrough
        case .changed:
            if let s = columnStart, let e = lineAndColumn(at: p) { selectColumns(from: s, to: e) }
        default:
            columnStart = nil
            columnPanActive = false
        }
    }
    
    // Text put in by the app (changes from Claude, Git, Aula live, extensions, completion): exactly that text.
    // iPadOS can still turn " and ' into curly quotes here even with smartQuotesType = .no (seen on
    // build-60: lines written by Claude showed “ ” in the editor while the file had " "), and the
    // curly ones would end up in the file at the next save and break the code
    // (the delegate waits until the text is right: with Format Document the file got the curly ones)
    override func replace(_ range: UITextRange, withText text: String) {
        let loc = offset(from: beginningOfDocument, to: range.start)
        holdChange = true
        changeHeld = false
        super.replace(range, withText: text)
        holdChange = false
        defer { if changeHeld { changeHeld = false; delegate?.textViewDidChange?(self) } }
        let len = (text as NSString).length
        let ns = textStorage.string as NSString
        guard len > 0, loc >= 0, loc + len <= ns.length else { return }
        let r = NSRange(location: loc, length: len)
        if ns.substring(with: r) != text {
            textStorage.beginEditing()
            textStorage.replaceCharacters(in: r, with: text)
            textStorage.endEditing()
        }
    }

    // Typing and Backspace with more cursors act on all of them
    override func insertText(_ text: String) {
        if !extraSelections.isEmpty && markedTextRange == nil {
            multiInsert(text)
        } else {
            super.insertText(text)
        }
    }
    
    // the text pasted from another app, for the clipboard history (without reading the clipboard)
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
        if !extraSelections.isEmpty && markedTextRange == nil {
            multiDeleteBackward()
        } else {
            super.deleteBackward()
        }
    }
    
    
    // Sticky Scroll follows the scroll, a moment later when the first line on screen changes
    func scheduleSticky() {
        stickyKey = ""
        if SettingsStore.shared.stickyScroll { setNeedsLayout() } else { sticky.setLines([]) }
    }
    
    // After typing: colors only the edited lines. Small files, or files with triple-quoted strings
    // (they can change the color of lines far away), are colored again in full.
    func rehighlightEdited() {
        guard let r0 = pendingEdit else { return }
        pendingEdit = nil
        let ns = textStorage.string as NSString
        let len = ns.length
        // the web languages have comments and strings over many lines: the whole file (if not huge)
        let loc = min(r0.location, len)
        let end = min(NSMaxRange(r0), len)
        let lines = ns.lineRange(for: NSRange(location: loc, length: end - loc))
        let triples = CodeTextView.tripleQuotes(ns)
        if len < 6000 || (language != .python && (len < 30000 || triples > 0)) {
            rehighlight()
            return
        }
        // a docstring opened or closed changes the color of the lines after it: the whole file. Otherwise only these
        // lines (a long file with docstrings was colored again in full at every pause)
        if triples != coloredTriples || CodeTextView.tripleQuotes(ns, in: lines) > 0 {
            rehighlight()
            return
        }
        Highlighter.apply(to: textStorage, plain: plainText, range: lines, language: language)
        if triples > 0, case .string = AutoPair.context(ns, lines.location) {
            // inside a docstring
            textStorage.addAttribute(.foregroundColor, value: UIColor(hex: SyntaxTheme.current.string), range: lines)
        }
        typingAttributes = Highlighter.baseAttributes
        // the colors relaid out these lines: numbers and guides are drawn again on the new layout
        gutter.setNeedsDisplay()
        guides.setNeedsDisplay()
    }
    
    private var coloredTriples = 0          // the triple quotes of the file when it was last colored in full

    private static func tripleQuotes(_ ns: NSString, in range: NSRange? = nil) -> Int {
        var n = 0
        let all = range ?? NSRange(location: 0, length: ns.length)
        for q in ["\"\"\"", "'''"] {
            var from = all
            while from.length >= 3 {
                let r = ns.range(of: q, options: .literal, range: from)
                if r.location == NSNotFound { break }
                n += 1
                from = NSRange(location: NSMaxRange(r), length: NSMaxRange(all) - NSMaxRange(r))
            }
        }
        return n
    }

    func rehighlight() {
        pendingEdit = nil
        coloredTriples = CodeTextView.tripleQuotes(textStorage.string as NSString)
        // setting textColor again rewrote the whole text (and could reset the undo history): only when it changes
        if textColor != Highlighter.base { textColor = Highlighter.base }
        Highlighter.apply(to: textStorage, plain: plainText, language: language)
        typingAttributes = Highlighter.baseAttributes
        cursorHL.layer.borderColor = VS.lineHighlight.cgColor
        gutter.setNeedsDisplay()
        guides.setNeedsDisplay()
    }
    
    @objc func handleHover(_ g: UIHoverGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began, .changed:
            hoverLine = p.x < gutterWidth ? lineNumber(atY: p.y) : nil
        default:
            hoverLine = nil
        }
    }
    
    // The box around the cursor line (only when nothing is selected, like VS Code)
    func updateCursorLine() {
        let ns = textStorage.string as NSString
        let r = selectedRange
        let loc = min(r.location, ns.length)
        cursorLine = line(forChar: loc)
        guard r.length == 0 else { cursorHL.isHidden = true; return }
        let lm = layoutManager
        var frag: CGRect
        if ns.length == 0 || (loc >= ns.length && ns.character(at: ns.length - 1) == 10) {
            if ns.length > 0 { lm.ensureLayout(forCharacterRange: NSRange(location: ns.length - 1, length: 1)) }
            frag = lm.extraLineFragmentRect
            if frag.height <= 0 { frag = CGRect(x: 0, y: 0, width: 10, height: Highlighter.lineHeight) }
        } else {
            let gi = lm.glyphIndexForCharacter(at: min(loc, ns.length - 1))
            frag = lm.lineFragmentRect(forGlyphAt: gi, effectiveRange: nil)
        }
        cursorHL.isHidden = false
        cursorHL.frame = CGRect(x: gutterWidth, y: frag.minY + textContainerInset.top,
                                width: max(bounds.width, contentSize.width) - gutterWidth,
                                height: frag.height)
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    // Text size from Settings (also ⌘+ / ⌘-): the margin grows with it
    func applyFontSize(_ s: CGFloat) {
        guard s != fontSize else { return }
        fontSize = s
        Highlighter.size = s
        // glyph margin + room for 4 digits + folding space (like VS Code's lineNumbersMinChars)
        let digit = ("8" as NSString).size(withAttributes: [.font: MonoFont.ui(s)]).width
        gutterWidth = ceil(GutterView.glyphMargin + digit * 4 + GutterView.foldingSpace)
        textContainerInset = UIEdgeInsets(top: 0, left: gutterWidth, bottom: 14, right: minimapOn ? 14 + MinimapView.width : 14)
        font = Highlighter.font
        Highlighter.apply(to: textStorage, plain: plainText, language: language)
        typingAttributes = Highlighter.baseAttributes
        lastKey = .zero
        spaceWidth = (" " as NSString).size(withAttributes: [.font: MonoFont.ui(s)]).width
        setNeedsLayout()
        gutter.setNeedsDisplay()
        guides.setNeedsDisplay()
    }
    
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, autoFocus, !didFocus {
            didFocus = true
            DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() }
        }
    }
    
    // Tab indents (the selected lines, or inserts 4 spaces), Shift-Tab outdents.
    // While the completion popup is open: ↑ ↓ choose, Tab accepts, Esc closes.
    override var keyCommands: [UIKeyCommand]? {
        var list: [UIKeyCommand] = []
        func add(_ input: String, _ mods: UIKeyModifierFlags, _ sel: Selector) {
            let c = UIKeyCommand(input: input, modifierFlags: mods, action: sel)
            c.wantsPriorityOverSystemBehavior = true
            list.append(c)
        }
        add("\t", [], #selector(tabKey))
        add("\t", .shift, #selector(shiftTabKey))
        // ⌘+ also with Shift (the "=" of Keyboard Shortcuts is the same key)
        add("+", .command, #selector(fontBigger))
        add("+", [.command, .shift], #selector(fontBigger))

        if completionVisible {
            add(UIKeyCommand.inputUpArrow, [], #selector(completionUp))
            add(UIKeyCommand.inputDownArrow, [], #selector(completionDown))
            add(UIKeyCommand.inputEscape, [], #selector(completionEscape))
        } else if ghost != nil {
            add(UIKeyCommand.inputEscape, [], #selector(ghostEscape))
        } else if !extraSelections.isEmpty {
            add(UIKeyCommand.inputEscape, [], #selector(escapeCursors))
        }
        // the commands of Keyboard Shortcuts: the user's combination, or VS Code's
        let kb = Keybindings.shared
        for c in EditorCommand.all {
            if let k = kb.key(for: c) { add(k.input, k.flags, c.selector) }
        }
        return list
    }
    
    @objc func tabKey() {
        guard isEditable else { return }
        if completionHandler?(.accept) == true { return }
        if let g = ghost { g.accept(); return }
        if expandEmmet() { return }
        if selectedRange.length > 0 { indentLines() } else { insertText(CodeTextView.indentUnit) }
    }
    
    @objc func ghostEscape() { onGhostDismiss?() }
    @objc func shiftTabKey() { outdentLines() }
    @objc func f5Key() { AppCommand.debug.send() }
    @objc func ctrlF5Key() { AppCommand.run.send() }
    @objc func shiftF5Key() { AppCommand.stop.send() }
    @objc func f9Key() { onGutterTap?(cursorLine) }
    @objc func f10Key() { AppCommand.stepOver.send() }
    @objc func stepBackKey() { AppCommand.stepBack.send() }
    @objc func reverseContinueKey() { AppCommand.reverseContinue.send() }
    @objc func f11Key() { AppCommand.stepInto.send() }
    @objc func shiftF11Key() { AppCommand.stepOut.send() }
    @objc func fontBigger() { SettingsStore.shared.changeFont(1) }
    @objc func fontSmaller() { SettingsStore.shared.changeFont(-1) }
    @objc func fontReset() { SettingsStore.shared.resetFont() }
    @objc func completionUp() { _ = completionHandler?(.up) }
    @objc func completionDown() { _ = completionHandler?(.down) }
    @objc func completionEscape() { _ = completionHandler?(.dismiss) }
    @objc func escapeCursors() { clearExtraSelections() }
    @objc func moveLineUp() { moveLines(down: false) }
    @objc func foldKey() { foldAtCursor() }
    @objc func unfoldKey() { unfoldAtCursor() }
    @objc func foldAllKey() { foldAll() }
    @objc func unfoldAllKey() { unfoldAll() }
    @objc func moveLineDown() { moveLines(down: true) }
    @objc func copyLineUp() { duplicateLines(down: false) }
    @objc func copyLineDown() { duplicateLines(down: true) }
    @objc func cursorAbove() { addCursorVertically(down: false) }
    @objc func cursorBelow() { addCursorVertically(down: true) }
    @objc func nextOccurrence() { addNextOccurrence() }
    @objc func allOccurrences() { selectAllOccurrences() }
    
    // MARK: Line operations (indent, outdent, comment)
    
    // The whole lines touched by the selection (or the cursor's line)
    func lineBlockRange() -> NSRange {
        let ns = textStorage.string as NSString
        var sel = selectedRange
        if sel.length > 0, sel.location + sel.length <= ns.length,
           ns.character(at: sel.location + sel.length - 1) == 10 {
            sel.length -= 1
        }
        return ns.lineRange(for: sel)
    }
    
    private func transformLines(_ f: (String) -> String) {
        guard isEditable else { return }
        let ns = textStorage.string as NSString
        let block = lineBlockRange()
        let original = ns.substring(with: block)
        let trailingNL = original.hasSuffix("\n")
        let body = trailingNL ? String(original.dropLast()) : original
        let lines = body.components(separatedBy: "\n")
        let newLines = lines.map(f)
        let newBody = newLines.joined(separator: "\n")
        let newText = newBody + (trailingNL ? "\n" : "")
        guard newText != original,
              let start = position(from: beginningOfDocument, offset: block.location),
              let end = position(from: start, offset: block.length),
              let range = textRange(from: start, to: end) else { return }
        
        let oldSel = selectedRange
        let firstDelta = (newLines.first.map { ($0 as NSString).length } ?? 0)
        - (lines.first.map { ($0 as NSString).length } ?? 0)
        
        programmatic = true
        replace(range, withText: newText)
        programmatic = false
        
        if oldSel.length == 0 {
            // a cursor stays a cursor, moved like the text of its line
            selectedRange = NSRange(location: max(block.location, oldSel.location + firstDelta), length: 0)
        } else {
            selectedRange = NSRange(location: block.location, length: (newBody as NSString).length)
        }
        delegate?.textViewDidChange?(self)
    }
    
    func indentLines() {
        transformLines { $0.isEmpty ? $0 : CodeTextView.indentUnit + $0 }
    }
    
    func outdentLines() {
        transformLines { line in
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            let spaces = line.prefix { $0 == " " }.count
            return String(line.dropFirst(min(spaces, CodeTextView.indentUnit.count)))
        }
    }
    
    func toggleCommentLines() {
        let ns = textStorage.string as NSString
        let block = lineBlockRange()
        var body = ns.substring(with: block)
        if body.hasSuffix("\n") { body = String(body.dropLast()) }
        let nonEmpty = body.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty else { return }
        let mark = plainText ? WordCompleter.lineComment(language.rawValue) : "#"      // -- in Lua, // in C…
        let allCommented = nonEmpty.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix(mark) }
        let minIndent = nonEmpty.map { $0.prefix { $0 == " " }.count }.min() ?? 0
        
        transformLines { line in
            if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
            if allCommented {
                guard let r = line.range(of: mark) else { return line }
                let before = line[..<r.lowerBound]
                var after = line[r.upperBound...]
                if after.hasPrefix(" ") { after = after.dropFirst() }
                return String(before) + String(after)
            }
            let i = line.index(line.startIndex, offsetBy: min(minIndent, line.count))
            return String(line[..<i]) + mark + " " + String(line[i...])
        }
    }
    
    // Moves the cursor to the end of a line and scrolls to it (used for errors)
    func goToLine(_ n: Int) {
        let ns = textStorage.string as NSString
        let starts = lineStarts
        let cur = min(max(n, 1), starts.count)
        let idx = starts[cur - 1]
        let lr = ns.lineRange(for: NSRange(location: min(idx, ns.length), length: 0))
        var end = lr.location + lr.length
        if end > lr.location, end <= ns.length, ns.character(at: end - 1) == 10 { end -= 1 }
        if isEditable { becomeFirstResponder() }
        selectedRange = NSRange(location: end, length: 0)
        bring(cur)
    }

    // Scrolls to a line that isn't on screen, in the middle like VS Code. In a long file UIKit only has an estimate of the
    // height until the text is laid out, and its own scrolling stopped far before the line (408 instead of 2100): the
    // text is laid out up to there, and the place is checked again when the size is the real one
    // margin: how far from the edges it has to be (0: only when it can't be seen, so typing never moves the text)
    func bring(_ n: Int, margin: CGFloat = 44) {
        topWork?.cancel()                   // a line to go back to after a change of width: this one wins
        topWork = nil
        bringing += 1
        let me = bringing
        placeInView(n, margin)
        for wait in [0.06, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self = self, self.bringing == me, !self.isTracking, !self.isDecelerating else { return }
                self.placeInView(n, margin)
            }
        }
    }

    private func placeInView(_ n: Int, _ room: CGFloat) {
        guard n >= 1, n <= lineStarts.count, bounds.height > 0 else { return }
        let len = textStorage.length
        // some lines more, so there is text under it
        let last = min(n + 80, lineStarts.count)
        if len > 0 { layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(lineStarts[last - 1] + 1, len))) }
        guard let r = lineRect(n) else { return }
        let top = r.minY + textContainerInset.top
        let margin = min(room, bounds.height / 5)
        if top >= contentOffset.y + (n == 1 ? 0 : min(margin, top)), top + Highlighter.lineHeight <= contentOffset.y + bounds.height - margin { return }
        let end = layoutManager.usedRect(for: textContainer).maxY + textContainerInset.top + textContainerInset.bottom
        let y = min(max(0, top - bounds.height / 2 + Highlighter.lineHeight), max(0, end - bounds.height))
        if abs(contentOffset.y - y) > 1 { setContentOffset(CGPoint(x: 0, y: y), animated: false) }
    }

    // search, extensions, the selection of the AI: the same correction
    override func scrollRangeToVisible(_ range: NSRange) {
        super.scrollRangeToVisible(range)
        let n = line(forChar: min(max(0, range.location), textStorage.length))
        if textStorage.length > 6000 { bring(n, margin: 0) }
    }
    
    // MARK: Taps, lines, highlight
    
    // Tap on the margin toggles a breakpoint; tap on the text starts editing right away
    @objc func handleTap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        if let pop = completionPopup, !pop.isHidden, pop.frame.contains(p) {
            let row = Int(floor((p.y - pop.frame.minY - CompletionPopup.padding) / CompletionPopup.rowHeight))
            onPopupTap?(row)
            return
        }
        if let gh = ghost, gh.hit(p) {
            gh.accept()
            return
        }
        if p.x < gutterWidth {
            let n = lineNumber(atY: p.y)
            // the last part of the margin is the folding one
            if p.x >= gutterWidth - GutterView.foldingSpace, foldOfHeader(n) != nil || isFoldable(n) {
                toggleFold(n)
                return
            }
            onGutterTap?(n)
            return
        }
        // the "⋯" of a folded block opens it
        if !folds.isEmpty {
            let n = lineNumber(atY: p.y)
            if let r = foldMarkerRect(n),
               r.insetBy(dx: -6, dy: -6).contains(CGPoint(x: p.x - textContainerInset.left, y: p.y - textContainerInset.top)) {
                toggleFold(n)
                return
            }
        }
        guard isEditable, !isFirstResponder else { return }
        if becomeFirstResponder(), let pos = closestPosition(to: p) {
            selectedTextRange = textRange(from: pos, to: pos)
        }
    }
    
    // Touches on the popup must not move the cursor (that would close it)
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        let p = g.location(in: self)
        if let pop = completionPopup, !pop.isHidden, !(g is UITapGestureRecognizer && g.view === self && g.delegate === tapDelegate),
           pop.frame.contains(p) {
            return false
        }
        if let gh = ghost, gh.hit(p), g is UITapGestureRecognizer || g is UILongPressGestureRecognizer,
           !(g.view === self && g.delegate === tapDelegate) {
            return false
        }
        // a column selection drag: the text view doesn't scroll or select meanwhile
        if columnPanActive, g.view === self, g.delegate !== columnDelegate, g is UIPanGestureRecognizer || g === panGestureRecognizer {
            return false
        }
        // touches on the minimap and on the sticky lines belong to them, not to the text
        if g.view === self,
           (!minimap.isHidden && minimap.frame.contains(p)) || (!sticky.isHidden && sticky.frame.contains(p)) {
            return false
        }
        return super.gestureRecognizerShouldBegin(g)
    }
    
    func lineNumber(atY y: CGFloat) -> Int {
        let ns = textStorage.string as NSString
        if ns.length == 0 { return 1 }
        let lm = layoutManager
        let pt = CGPoint(x: 1, y: y - textContainerInset.top)
        var gi = lm.glyphIndex(for: pt, in: textContainer)
        gi = min(gi, max(lm.numberOfGlyphs - 1, 0))
        let ci = lm.characterIndexForGlyph(at: gi)
        return line(forChar: ci)
    }
    
    func lineRect(_ line: Int) -> CGRect? {
        let ns = textStorage.string as NSString
        let lm = layoutManager
        let starts = lineStarts
        guard line >= 1, line <= starts.count else { return nil }
        let idx = starts[line - 1]
        if idx >= ns.length {
            if ns.length > 0 { lm.ensureLayout(forCharacterRange: NSRange(location: ns.length - 1, length: 1)) }
            let r = lm.extraLineFragmentRect
            return r.height > 0 ? r : nil
        }
        let g = lm.glyphIndexForCharacter(at: idx)
        return lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
    }
    
    private func place(_ v: UIView, _ line: Int?) {
        if let l = line, let r = lineRect(l) {
            v.isHidden = false
            v.frame = CGRect(x: gutterWidth, y: r.minY + textContainerInset.top,
                             width: max(contentSize.width, bounds.width) - gutterWidth, height: r.height)
        } else if !v.isHidden {
            v.isHidden = true
        }
    }
    
    func updateHighlight() {
        place(lineHL, currentLine)
        place(errorHL, errorLine)
    }
    
    func scrollToCurrent() {
        if let l = currentLine { bring(l) }
    }
    
    // The margin is redrawn only when width or content height change, not on every scroll
    // The margin and the guides follow the scroll also when layoutSubviews doesn't run again:
    // while typing, UIKit sometimes lays out with the offset at 0 for a moment, and the margin stayed
    // at the top of the file (the line numbers stopped at the line 43)
    override var contentOffset: CGPoint {
        didSet { if contentOffset != oldValue { positionOverlays() } }
    }
    override var bounds: CGRect {
        didSet { if bounds != oldValue { positionOverlays() } }
    }
    
    func positionOverlays() {
        // the margin covers just the visible part and is redrawn when it moves (scroll) or the text resizes
        let y = contentOffset.y
        let g = CGRect(x: 0, y: y, width: gutterWidth, height: bounds.height)
        if gutter.frame != g {
            gutter.frame = g
            gutter.setNeedsDisplay()
        }
        // the indent guides: the visible part of the text, behind it
        let gf = CGRect(x: gutterWidth, y: y, width: max(bounds.width, contentSize.width) - gutterWidth,
                        height: bounds.height)
        if guides.frame != gf {
            guides.frame = gf
            guides.setNeedsDisplay()
        }
    }
    
    // The first line on screen. When the width changes (the chat or the side bar opens, a sash) UIKit lays the text out
    // again from an estimate, and a long file jumped hundreds of lines: that line goes back to the top, like in VS Code
    private var topLine: (line: Int, delta: CGFloat)?
    private var topWidth: CGFloat = 0
    private var topWork: DispatchWorkItem?
    private var bringing = 0
    private var drawnHeight: CGFloat = 0

    private func keepTopLine() {
        let w = bounds.width
        guard w > 0, textStorage.length > 0 else { return }
        if topWidth == 0 { topWidth = w }
        if w != topWidth {
            topWidth = w
            topWork?.cancel()
            topWork = nil
            guard let t = topLine, t.line > 1 else { return }
            let work = DispatchWorkItem { [weak self] in self?.returnTo(t, again: true) }
            topWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
            return
        }
        guard topWork == nil else { return }            // until it's back, what's on screen isn't what was chosen
        let y = contentOffset.y - textContainerInset.top
        guard y > 0 else { topLine = nil; return }
        let g = layoutManager.glyphIndex(for: CGPoint(x: 0, y: y), in: textContainer)
        let n = line(forChar: layoutManager.characterIndexForGlyph(at: g))
        topLine = lineRect(n).map { (n, y - $0.minY) }
    }

    var place: EditorPlaces.Place {
        EditorPlaces.Place(selection: selectedRange, line: topLine?.line ?? 1, delta: topLine?.delta ?? 0)
    }

    func goBack(to p: EditorPlaces.Place) {
        let len = textStorage.length
        let at = min(p.selection.location, len)
        selectedRange = NSRange(location: at, length: min(p.selection.length, len - at))
        guard p.line > 1 else { return }
        let t = (line: min(p.line, lineStarts.count), delta: p.delta)
        topLine = t
        // when it has its size (goTo, asked a moment later, wins: bring cancels this)
        let work = DispatchWorkItem { [weak self] in self?.returnTo(t, again: true) }
        topWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: work)
    }

    private func returnTo(_ t: (line: Int, delta: CGFloat), again: Bool) {
        guard !isTracking, !isDecelerating, t.line <= lineStarts.count else { topWork = nil; return }
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(lineStarts[t.line - 1] + 1, textStorage.length)))
        if let r = lineRect(t.line) {
            let y = max(0, r.minY + min(t.delta, r.height) + textContainerInset.top)
            if abs(contentOffset.y - y) > 1 { setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: false) }
        }
        guard again else { topWork = nil; return }
        // the size of the text may still be an estimate: checked once more
        let work = DispatchWorkItem { [weak self] in self?.returnTo(t, again: false) }
        topWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.height != drawnHeight {
            // the keyboard or the panel moves with an animation: the numbers and the guides of the last lines were
            // left out, so they are drawn again when it's over
            drawnHeight = bounds.height
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self = self else { return }
                self.positionOverlays()
                self.gutter.setNeedsDisplay()
                self.guides.setNeedsDisplay()
                self.minimap.setNeedsDisplay()
            }
        }
        keepTopLine()
        positionOverlays()
        let key = CGSize(width: bounds.width, height: max(contentSize.height, bounds.height))
        if key != lastKey {
            lastKey = key
            gutter.setNeedsDisplay()
            guides.setNeedsDisplay()
            updateCursorLine()
        }
        if currentLine != nil || errorLine != nil || !lineHL.isHidden || !errorHL.isHidden {
            updateHighlight()
        }
        layoutPower()
        layoutLenses()
        layoutTestAnchors()
        if let pop = completionPopup, !pop.isHidden { bringSubviewToFront(pop) }
    }
    
    private func layoutPower() {
        // the minimap: the right edge of what's on screen; the text leaves room for it
        let mapOn = minimapOn
        let right: CGFloat = mapOn ? 14 + MinimapView.width : 14
        if textContainerInset.right != right {
            textContainerInset = UIEdgeInsets(top: 0, left: gutterWidth, bottom: 14, right: right)
        }
        minimap.isHidden = !mapOn
        if mapOn {
            let mf = CGRect(x: bounds.width - MinimapView.width, y: contentOffset.y, width: MinimapView.width, height: bounds.height)
            if minimap.frame != mf { minimap.frame = mf }
            minimap.setNeedsDisplay()
        }
        // sticky scroll: on top of the lines on screen (computed again only when the first line or the text changes)
        if SettingsStore.shared.stickyScroll {
            let key = "\(Int(contentOffset.y / max(1, Highlighter.lineHeight)))-\(textGeneration)"
            if key != stickyKey {
                stickyKey = key
                sticky.setLines(stickyLines())
            }
            let lines = sticky.lines
            let sf = CGRect(x: 0, y: contentOffset.y, width: bounds.width - (mapOn ? MinimapView.width : 0),
                            height: CGFloat(lines.count) * Highlighter.lineHeight + 6)
            if sticky.frame != sf {
                sticky.frame = sf
                sticky.setNeedsDisplay()
            }
            bringSubviewToFront(sticky)
        } else if !sticky.isHidden {
            sticky.setLines([])
        }
        // the extra cursors: the visible part
        if !extraSelections.isEmpty {
            let cf = CGRect(x: 0, y: contentOffset.y, width: bounds.width, height: bounds.height)
            if cursorsView.frame != cf { cursorsView.frame = cf }
            cursorsView.setNeedsDisplay()
            bringSubviewToFront(cursorsView)
        }
    }
}

// The popup inside its view: pinned to the top (or to the bottom when it opens above the line),
// so while its size updates the rows never slide around
struct CompletionPopupHost: View {
    @ObservedObject var model: CompletionModel
    let width: CGFloat
    let alignBottom: Bool
    
    var body: some View {
        CompletionPopup(model: model, width: width)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: alignBottom ? .bottomLeading : .topLeading)
            .transaction { $0.animation = nil }
    }
}

// One per window. With several editor groups, it follows the editor you are working in
// (the last one that got the keyboard): undo, find, go to line and autocomplete act there.
final class EditorController: ObservableObject {
    weak var textView: UITextView? {
        didSet { if textView !== oldValue { inline.clear(); attachPopup(); find.textView = textView } }
    }
    let cursor = CursorStatus()
    let find = FindModel()                      // ⌘F: the find widget of the editor you're working in
    @Published var isEditing = false
    @Published var columnMode = false          // Selection › Column Selection Mode: dragging selects a rectangle
    @Published var canUndo = false
    @Published var canRedo = false
    
    // Autocomplete state (its own object, so the popup redraws without redrawing the whole app)
    let completion = CompletionModel()
    let inline = InlineSuggestion()             // the code in gray, from a local model
    private(set) var completionRange: NSRange?
    private var skipNextUpdate = false
    private var extCompletionToken = 0          // the last request to the extensions (older answers are ignored)
    private var popupHost: UIHostingController<CompletionPopupHost>?
    // Measures the popup without showing it
    private lazy var measurer = UIHostingController(rootView: CompletionPopup(model: completion, width: 300))
    // Whether the popup opens above the line (only when it doesn't fit below), kept for the line
    private var popupLineY: CGFloat?
    private var popupAbove = false
    private var subs: Set<AnyCancellable> = []
    
    private var tokens: [NSObjectProtocol] = []
    
    init() {
        let names: [Notification.Name] = [
            .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange,
            .NSUndoManagerDidCloseUndoGroup
        ]
        // Only the undo manager of this editor, and no Checkpoint: reading canRedo posts a new Checkpoint,
        // which made an endless loop (the app at 80–90% CPU while doing nothing)
        for n in names {
            tokens.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                guard let self = self, let um = self.textView?.undoManager,
                      (note.object as AnyObject?) === um else { return }
                self.refreshUndo()
            })
        }
        completion.accept = { [weak self] s in self?.accept(s) }
        inline.owner = self
        SettingsStore.shared.$inlineSuggest
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in if !on { self?.inline.clear() } }
            .store(in: &subs)
        // The detail box changes height with the selected row
        completion.$selected
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.layoutPopup() }
            .store(in: &subs)
        // Turning autocomplete off in Settings closes the popup right away
        SettingsStore.shared.$autocompleteEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in if !on { self?.hideCompletions() } }
            .store(in: &subs)
    }
    
    deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }
    
    // Reads the undo manager on the next turn of the run loop, after the edit has been recorded
    func refreshUndo() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let um = self.textView?.undoManager
            let u = um?.canUndo ?? false
            let r = um?.canRedo ?? false
            if u != self.canUndo { self.canUndo = u }
            if r != self.canRedo { self.canRedo = r }
        }
    }
    
    private var codeView: CodeTextView? {
        guard let tv = textView as? CodeTextView, tv.isEditable else { return nil }
        return tv
    }
    
    func insert(_ s: String, back: Int = 0) {
        guard let tv = textView, tv.isEditable else { return }
        if !tv.isFirstResponder { tv.becomeFirstResponder() }
        tv.insertText(s)
        if back > 0, let r = tv.selectedTextRange,
           let p = tv.position(from: r.start, offset: -back) {
            tv.selectedTextRange = tv.textRange(from: p, to: p)
        }
    }
    
    // The ⇥ key of the symbol bar: like the Tab key
    func tab() {
        guard let tv = codeView else { return }
        if !tv.isFirstResponder { tv.becomeFirstResponder() }
        tv.tabKey()
    }
    
    func indent() { codeView?.indentLines() }
    func outdent() { codeView?.outdentLines() }
    func toggleComment() { codeView?.toggleCommentLines() }
    func goTo(line: Int) { (textView as? CodeTextView)?.goToLine(line) }
    
    func dismissKeyboard() { textView?.resignFirstResponder() }
    
    func undo() {
        guard let tv = textView, tv.isEditable else { return }
        tv.undoManager?.undo()
        DispatchQueue.main.async { tv.delegate?.textViewDidChange?(tv) }
        refreshUndo()
    }
    
    func redo() {
        guard let tv = textView, tv.isEditable else { return }
        tv.undoManager?.redo()
        DispatchQueue.main.async { tv.delegate?.textViewDidChange?(tv) }
        refreshUndo()
    }
    
    // MARK: Autocomplete
    
    func updateCompletions() {
        if skipNextUpdate {
            skipNextUpdate = false
            hideCompletions()
            return
        }
        let ext = ExtensionHost.shared
        let file = ext.ws?.activeName ?? ""
        let fromExtensions = !file.isEmpty && ext.hasCompletionProvider(for: file)
        guard SettingsStore.shared.autocompleteEnabled, let tv = codeView, tv.isFirstResponder,
              tv.markedTextRange == nil, tv.selectedRange.length == 0 else {
            hideCompletions()
            return
        }
        let ns = tv.textStorage.string as NSString
        let cursor = tv.selectedRange.location
        let result = tv.plainText ? WordCompleter.complete(ns, cursor, language: tv.language.rawValue) : Completer.complete(ns, cursor)
        extCompletionToken += 1
        if fromExtensions { askExtensions(ns, cursor, file: file, base: result) }
        guard let result = result else {
            hideCompletions()
            return
        }
        show(result.0, result.1)
    }

    private func show(_ range: NSRange, _ list: [Suggestion]) {
        guard let tv = codeView else { return }
        completionRange = range
        if list.map(\.id) != completion.suggestions.map(\.id) {
            completion.suggestions = list
            completion.selected = 0
        }
        tv.completionVisible = true
        layoutPopup()
    }

    // the suggestions of the extensions: they arrive a moment later and join the ones already shown
    private func askExtensions(_ ns: NSString, _ cursor: Int, file: String, base: (NSRange, [Suggestion])?) {
        var start = cursor
        while start > 0, let c = AutoPair.char(ns, start - 1), AutoPair.isWord(c) { start -= 1 }
        let range = NSRange(location: start, length: cursor - start)
        let prefix = ns.substring(with: range)
        let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
        let lineText = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
        let line = ns.substring(to: cursor).components(separatedBy: "\n").count
        let col = cursor - lineRange.location + 1
        let token = extCompletionToken
        let length = ns.length
        ExtensionHost.shared.completions(file: file, line: line, col: col, prefix: prefix, lineText: lineText) { [weak self] items in
            guard let self = self, token == self.extCompletionToken, let tv = self.codeView,
                  tv.isFirstResponder, tv.selectedRange.location == cursor, tv.textStorage.length == length else { return }
            let lower = prefix.lowercased()
            let fresh = items.filter { lower.isEmpty || $0.name.lowercased().hasPrefix(lower) }.filter { $0.name != prefix }
            guard !fresh.isEmpty else { return }
            let shown = base?.1 ?? []
            let known = Set(shown.map(\.name))
            let merged = shown + fresh.filter { !known.contains($0.name) }
            self.show(base?.0 ?? range, Array(merged.prefix(12)))
        }
    }
    
    func hideCompletions() {
        completionRange = nil
        (textView as? CodeTextView)?.completionVisible = false
        popupHost?.view.isHidden = true
        if !completion.suggestions.isEmpty { completion.suggestions = [] }
    }
    
    // MARK: Popup view
    
    private func attachPopup() {
        popupHost?.view.removeFromSuperview()
        popupHost = nil
        popupLineY = nil
        guard let tv = textView as? CodeTextView else { return }
        let host = UIHostingController(rootView: CompletionPopupHost(model: completion, width: 300, alignBottom: false))
        // Without this the popup's content moves by the safe area when it gets near the screen edges
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isHidden = true
        // Taps are read by the editor (see CodeTextView.handleTap), so the cursor never moves
        host.view.isUserInteractionEnabled = false
        tv.addSubview(host.view)
        tv.completionPopup = host.view
        tv.onPopupTap = { [weak self] row in
            guard let self = self, self.completion.suggestions.indices.contains(row) else { return }
            self.accept(self.completion.suggestions[row])
        }
        popupHost = host
    }
    
    // Pinned under the start of the word being typed (like VS Code), so it doesn't move while typing.
    // It opens above the line only when there is no room below (keyboard included) and stays there.
    // Rectangle of the line where the word starts, read from TextKit (x = start of the word)
    func anchorRect(_ tv: CodeTextView, _ loc: Int) -> CGRect {
        let lm = tv.layoutManager
        let ns = tv.textStorage.string as NSString
        let inset = tv.textContainerInset
        if ns.length == 0 || (loc >= ns.length && ns.character(at: ns.length - 1) == 10) {
            if ns.length > 0 { lm.ensureLayout(forCharacterRange: NSRange(location: ns.length - 1, length: 1)) }
            let r = lm.extraLineFragmentRect
            let h = r.height > 0 ? r.height : Highlighter.font.lineHeight
            return CGRect(x: inset.left, y: r.minY + inset.top, width: 1, height: h)
        }
        let ci = min(loc, ns.length - 1)
        let gi = lm.glyphIndexForCharacter(at: ci)
        let frag = lm.lineFragmentRect(forGlyphAt: gi, effectiveRange: nil)
        var x = frag.minX + lm.location(forGlyphAt: gi).x
        if loc >= ns.length {
            x = lm.boundingRect(forGlyphRange: NSRange(location: gi, length: 1), in: tv.textContainer).maxX
        }
        return CGRect(x: x + inset.left, y: frag.minY + inset.top, width: 1, height: frag.height)
    }
    
    // Pinned under the start of the word being typed (like VS Code), so it doesn't move while typing
    // or deleting. It opens above the line only when there is no room below, and keeps that side
    // for as long as you stay on the same line.
    func layoutPopup() {
        guard let host = popupHost, let tv = textView as? CodeTextView else { return }
        guard !completion.suggestions.isEmpty, let r = completionRange else {
            host.view.isHidden = true
            return
        }
        // x from the start of the word, y from the line of the cursor (where the caret is drawn)
        var line = anchorRect(tv, r.location)
        if let end = tv.selectedTextRange?.end {
            let caret = tv.caretRect(for: end)
            if caret.origin.y.isFinite, caret.height > 0 {
                line = CGRect(x: line.minX, y: caret.minY, width: 1, height: caret.height)
            }
        }
        guard line.origin.x.isFinite, line.origin.y.isFinite else { return }
        
        let visibleW = tv.bounds.width
        let w = min(340, max(200, visibleW - tv.gutterWidth - 16))
        measurer.rootView = CompletionPopup(model: completion, width: w)
        let fitted = measurer.sizeThatFits(in: CGSize(width: w, height: CGFloat.greatestFiniteMagnitude)).height
        let h = ceil(min(max(fitted, CompletionPopup.rowHeight), 8 * CompletionPopup.rowHeight + 140))
        
        let top = tv.contentOffset.y + tv.adjustedContentInset.top + 4
        let bottom = tv.contentOffset.y + tv.bounds.height - tv.adjustedContentInset.bottom - 4
        let roomBelow = bottom - line.maxY - 4
        let roomAbove = line.minY - top - 4
        
        // Below like VS Code; above only when the popup doesn't fit below and there is more room above
        if popupLineY != line.minY {
            popupLineY = line.minY
            popupAbove = roomBelow < h && roomAbove > roomBelow
        } else if popupAbove && roomBelow >= h {
            popupAbove = false
        } else if !popupAbove && roomBelow < h && roomAbove >= h {
            popupAbove = true
        }
        host.rootView = CompletionPopupHost(model: completion, width: w, alignBottom: popupAbove)
        
        let minX = tv.contentOffset.x + tv.gutterWidth + 4
        let maxX = tv.contentOffset.x + visibleW - w - 8
        let x = min(max(minX, line.minX - 10), max(minX, maxX))
        let y = popupAbove ? line.minY - h - 4 : line.maxY + 4
        let frame = CGRect(x: x, y: y, width: w, height: h).integral
        
        UIView.performWithoutAnimation {
            if host.view.frame != frame { host.view.frame = frame }
            host.view.isHidden = false
        }
        tv.bringSubviewToFront(host.view)
    }
    
    // Keys from the editor while the popup is open; returns false when the popup is closed
    func handleKey(_ k: CompletionKey) -> Bool {
        let list = completion.suggestions
        guard !list.isEmpty else { return false }
        // the popup belongs to the word just before the cursor: if the cursor went past it
        // (a ")" typed over the automatic one, a space…), Enter and Tab work as usual
        if let tv = textView, let r = completionRange,
           tv.selectedRange.length > 0 || tv.selectedRange.location != r.location + r.length {
            hideCompletions()
            return false
        }
        switch k {
        case .up: completion.selected = (completion.selected - 1 + list.count) % list.count
        case .down: completion.selected = (completion.selected + 1) % list.count
        case .accept: accept(list[min(completion.selected, list.count - 1)])
        case .dismiss:
            hideCompletions()
            if let tv = codeView { inline.schedule(tv) }
        }
        return true
    }
    
    // Tab, or a tap on the gray code
    func acceptInline() {
        guard let tv = codeView, inline.visible, tv.selectedRange.length == 0 else { return }
        let text = inline.text, loc = tv.selectedRange.location
        inline.clear()
        guard let p = tv.position(from: tv.beginningOfDocument, offset: loc), let range = tv.textRange(from: p, to: p) else { return }
        hideCompletions()
        skipNextUpdate = true
        tv.programmatic = true
        tv.replace(range, withText: text)
        tv.programmatic = false
        tv.selectedRange = NSRange(location: loc + (text as NSString).length, length: 0)
        tv.delegate?.textViewDidChange?(tv)
        hideCompletions()
    }

    func accept(_ s: Suggestion) {
        guard let tv = textView as? CodeTextView, let r = completionRange else { return }
        let ns = tv.textStorage.string as NSString
        guard r.location + r.length <= ns.length else { hideCompletions(); return }
        var insert = s.insertText ?? s.name
        var back = 0
        if s.insertText == nil, s.isCall, AutoPair.char(ns, r.location + r.length) != "(" {
            insert += "()"
            back = 1
        }
        guard let start = tv.position(from: tv.beginningOfDocument, offset: r.location),
              let end = tv.position(from: start, offset: r.length),
              let range = tv.textRange(from: start, to: end) else { return }
        hideCompletions()
        skipNextUpdate = true
        tv.programmatic = true
        tv.replace(range, withText: insert)
        tv.programmatic = false
        tv.selectedRange = NSRange(location: r.location + (insert as NSString).length - back, length: 0)
        tv.delegate?.textViewDidChange?(tv)
    }
}

// Where each file was left: another tab, a file read again from the disk… and the editor came back at the first line
@MainActor
enum EditorPlaces {
    struct Place {
        var selection: NSRange
        var line: Int           // the first one on screen
        var delta: CGFloat
    }
    static var all: [String: Place] = [:]
}

struct CodeEditor: UIViewRepresentable {
    @Binding var text: String
    var breakpoints: Set<Int>
    var currentLine: Int?
    var errorLine: Int? = nil        // red line for the last error (optional)
    var readOnly: Bool
    var plainText: Bool = false      // not a Python file: no colors, no autocomplete
    var language: SyntaxLanguage = .python   // the colors of HTML, CSS, JavaScript, JSON
    var inlineNotes: [Int: InlineNote] = [:]  // notes of the extensions next to the lines
    var codeLenses: [Int: [ExtLens]] = [:]    // CodeLens of the extensions (EditorLens.swift)
    var testMarks: [Int: TestState] = [:]     // the tests of the file in the margin (Testing.swift)
    var coverage: [Int: Bool] = [:]           // lines run / not run by the tests (TestingMore.swift)
    var extHighlights: [ExtHighlight] = []    // ranges tinted by the extensions
    var fileName = ""
    let controller: EditorController
    var onToggleBreakpoint: (Int) -> Void
    var onEditingChange: (Bool) -> Void
    var onEdit: (() -> Void)? = nil      // called on every change of the text (clears the error)
    var focused: Bool = true             // in the focused editor group: the controller points here
    var onFocus: (() -> Void)? = nil     // tapped / started typing here (the group becomes the focused one)
    var gitBase: String? = nil           // the file at the last commit: green / blue / red marks in the margin
    
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    
    func makeUIView(context: Context) -> CodeTextView {
        LaunchGuard.mark("code editor: make")
        let tv = CodeTextView()
        tv.delegate = context.coordinator
        tv.textDropDelegate = context.coordinator
        tv.backgroundColor = .clear
        tv.textColor = Highlighter.base
        tv.tintColor = UIColor(hex: 0x4DAAFC)
        tv.autocapitalizationType = .none
        tv.autocorrectionType = .no
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.spellCheckingType = .no
        tv.alwaysBounceVertical = true
        tv.keyboardDismissMode = .interactive
        tv.keyboardAppearance = .dark
        // ⌘F: our find widget (FindWidget.swift), like VS Code; the system find bar stays off
        tv.isFindInteractionEnabled = false
        // No gray inline predictions: they move the text while the popup is open
        tv.inlinePredictionType = .no
        tv.text = text
        // a file opens at its first line (setting the text put the cursor at the end, and the editor scrolled there)
        tv.selectedRange = NSRange(location: 0, length: 0)
        tv.language = language
        tv.plainText = plainText
        tv.applyFontSize(CGFloat(SettingsStore.shared.editorFontSize))
        Highlighter.apply(to: tv.textStorage, plain: plainText, language: language)
        tv.pendingEdit = nil
        if let p = EditorPlaces.all[fileName] { tv.goBack(to: p) }
        context.coordinator.synced = text
        tv.autoFocus = focused && GCKeyboard.coalesced != nil      // a split editor that comes back isn't the one in use
        tv.completionHandler = { [weak controller] k in controller?.handleKey(k) ?? false }
        tv.onGhostDismiss = { [weak controller] in controller?.inline.clear() }
        if focused || controller.textView == nil { controller.textView = tv }
        controller.refreshUndo()
        let cursor = controller.cursor
        let isFocused = focused
        DispatchQueue.main.async { [weak tv] in
            guard let tv = tv else { return }
            tv.updateCursorLine()
            if isFocused { cursor.update(tv) }
        }
        return tv
    }
    
    static func dismantleUIView(_ tv: CodeTextView, coordinator: Coordinator) {
        if !tv.lensFile.isEmpty { EditorPlaces.all[tv.lensFile] = tv.place }
    }

    func updateUIView(_ tv: CodeTextView, context: Context) {
        LaunchGuard.mark("code editor: update")
        context.coordinator.parent = self
        if focused && controller.textView !== tv { controller.textView = tv }
        tv.onGutterTap = onToggleBreakpoint
        tv.columnMode = controller.columnMode
        if tv.gitBase != gitBase { tv.gitBase = gitBase }
        tv.breakpoints = breakpoints
        tv.currentLine = currentLine
        tv.errorLine = errorLine
        if tv.isEditable == readOnly {
            // read-only while debugging: the editor keeps the keyboard, so F10 / F11 / ⇧F5 still reach it
            let had = tv.isFirstResponder
            tv.isEditable = !readOnly
            if had && !tv.isFirstResponder { DispatchQueue.main.async { tv.becomeFirstResponder() } }
        }
        tv.language = language
        if tv.inlineNotes != inlineNotes { tv.inlineNotes = inlineNotes }
        tv.lensFile = fileName
        if tv.codeLenses != codeLenses { tv.codeLenses = codeLenses }
        if tv.testMarks != testMarks { tv.testMarks = testMarks }
        if tv.coverageLines != coverage { tv.coverageLines = coverage }
        if tv.extHighlights != extHighlights { tv.extHighlights = extHighlights }
        tv.plainText = plainText
        // the text is compared with the last one exchanged (same string storage: instant),
        // not read back from the text view at every redraw
        if text != context.coordinator.synced {
            context.coordinator.synced = text
            if tv.text != text {
                if controller.textView === tv { controller.inline.clear() }
                // only the part that changed: the cursor stays where it is (Aula live, Git, extensions)
                tv.replaceTextKeepingCursor(text)
                // still different (the system changed some characters on the way): put it in as it is
                if tv.textStorage.string != text {
                    let sel = tv.selectedRange
                    tv.textStorage.replaceCharacters(in: NSRange(location: 0, length: tv.textStorage.length), with: text)
                    let n = (text as NSString).length
                    tv.selectedRange = NSRange(location: min(sel.location, n), length: 0)
                }
                Highlighter.apply(to: tv.textStorage, plain: plainText, language: language)
                tv.pendingEdit = nil
                tv.typingAttributes = Highlighter.baseAttributes
                tv.gutter.setNeedsDisplay()
                tv.updateCursorLine()
            }
        }
        if readOnly && !controller.completion.suggestions.isEmpty {
            DispatchQueue.main.async { controller.hideCompletions() }
        }
    }
    
    final class Coordinator: NSObject, UITextViewDelegate, UITextDropDelegate {
        var synced: String?              // the text last given to / taken from the text view
        // An editor tab dragged onto another group must not become text in the file
        func textDroppableView(_ textDroppableView: UIView & UITextDroppable,
                               proposalForDrop drop: UITextDropRequest) -> UITextDropProposal {
            let isTab = drop.dropSession.items.contains { [EditorTabDrag.name, ExplorerDrag.name].contains($0.itemProvider.suggestedName ?? "") }
            return isTab ? UITextDropProposal(operation: .forbidden) : drop.suggestedProposal
        }

        var parent: CodeEditor
        private var highlightWork: DispatchWorkItem?
        private var busy = false
        init(_ p: CodeEditor) { parent = p }
        
        func textViewDidBeginEditing(_ tv: UITextView) {
            if parent.controller.textView !== tv { parent.controller.textView = tv }
            parent.controller.cursor.update(tv)
            let focus = parent.onFocus
            DispatchQueue.main.async {
                focus?()
                self.parent.controller.isEditing = true
                self.parent.onEditingChange(true)
            }
            parent.controller.refreshUndo()
        }
        
        // the menu of the text in the style of the app (ContextMenus.swift)
        func textView(_ tv: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            EditMenuDelegate.replace(tv)
        }

        func textViewDidEndEditing(_ tv: UITextView) {
            parent.controller.hideCompletions()
            if parent.controller.textView === tv { parent.controller.inline.clear() }
            DispatchQueue.main.async {
                self.parent.controller.isEditing = false
                self.parent.onEditingChange(false)
            }
        }
        
        // Moving the cursor away from the word being completed closes the popup
        // Checked a moment later: with Backspace the cursor moves before the text changes,
        // and closing the popup right away made it disappear and reappear somewhere else
        func textViewDidChangeSelection(_ tv: UITextView) {
            if let ctv = tv as? CodeTextView, !ctv.adjustingSelections, !ctv.programmatic, !ctv.extraSelections.isEmpty,
               Date().timeIntervalSince(ctv.optionClickTime) > 0.6 {
                ctv.clearExtraSelections()          // a tap or an arrow somewhere else: back to one cursor
            }
            (tv as? CodeTextView)?.updateCursorLine()
            if parent.controller.textView === tv { parent.controller.cursor.update(tv) }
            let c = parent.controller
            if let ctv = tv as? CodeTextView {
                // a moment later: when a letter is typed the cursor moves before the text is told
                DispatchQueue.main.async { [weak ctv] in if let v = ctv { c.inline.moved(v) } }
            }
            guard c.completionRange != nil else { return }
            DispatchQueue.main.async { [weak tv] in
                guard let tv = tv, let r = c.completionRange else { return }
                if tv.selectedRange.length > 0 || tv.selectedRange.location != r.location + r.length {
                    c.hideCompletions()
                }
            }
        }
        
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if !parent.controller.completion.suggestions.isEmpty { parent.controller.layoutPopup() }
        }
        
        // Highlighting starts after a short typing pause, not on every key
        func textViewDidChange(_ tv: UITextView) {
            // a change from outside (Aula live, Git, extensions): the binding already has it
            if let ctv = tv as? CodeTextView, ctv.applyingExternal { return }
            // the app is putting a text in: heard when it's exactly that text (CodeTextView.replace)
            if let ctv = tv as? CodeTextView, ctv.holdChange { ctv.changeHeld = true; return }
            let t = tv.text ?? ""
            synced = t
            parent.text = t
            parent.controller.refreshUndo()
            parent.controller.find.textChanged()
            parent.onEdit?()
            (tv as? CodeTextView)?.scheduleMarks()
            (tv as? CodeTextView)?.guides.setNeedsDisplay()
            (tv as? CodeTextView)?.minimap.setNeedsDisplay()
            (tv as? CodeTextView)?.cursorsView.setNeedsDisplay()
            if !busy {
                let c = parent.controller
                if let ctv = tv as? CodeTextView, c.textView === ctv, c.inline.edited(ctv) { c.hideCompletions() } else { c.updateCompletions() }
            }
            highlightWork?.cancel()
            guard tv.markedTextRange == nil else { return }
            let w = DispatchWorkItem { [weak tv] in
                if let tv = tv as? CodeTextView, tv.markedTextRange == nil { tv.rehighlightEdited() }
            }
            highlightWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
        }
        
        // Programmatic edits: the delegate is bypassed while they run
        private func perform(_ tv: UITextView, _ body: () -> Void) {
            busy = true
            body()
            busy = false
            textViewDidChange(tv)
        }
        
        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            (tv as? CodeTextView)?.notePaste(text)
            if busy || tv.markedTextRange != nil { return true }
            if let ctv = tv as? CodeTextView, ctv.programmatic { return true }
            
            // Return with the completion popup open accepts the suggestion
            if text == "\n", parent.controller.handleKey(.accept) { return false }
            
            let ns = tv.textStorage.string as NSString
            
            // Backspace in the indentation (only spaces before the cursor): back to the previous tab stop,
            // like VS Code (editor.useTabStops), so 8 spaces become 4 and not 7
            if text.isEmpty, range.length == 1, tv.selectedRange.length == 0,
               (tv as? CodeTextView)?.extraSelections.isEmpty ?? true,
               ns.character(at: range.location) == 32 {
                let lineStart = ns.lineRange(for: NSRange(location: range.location, length: 0)).location
                let cursor = range.location + 1
                let before = ns.substring(with: NSRange(location: lineStart, length: cursor - lineStart))
                if !before.isEmpty, before.allSatisfy({ $0 == " " }) {
                    let unit = CodeTextView.indentUnit.count
                    let cols = before.count
                    let n = cols % unit == 0 ? unit : cols % unit
                    if n > 1 {
                        let r = NSRange(location: cursor - n, length: n)
                        perform(tv) {
                            if let ctv = tv as? CodeTextView { ctv.replaceText(r, with: "") }
                            tv.selectedRange = NSRange(location: r.location, length: 0)
                        }
                        return false
                    }
                }
            }
            
            // Backspace between an empty pair: delete both characters
            if text.isEmpty, range.length == 1,
               let a = AutoPair.char(ns, range.location), let b = AutoPair.char(ns, range.location + 1),
               AutoPair.pairs[a] == b {
                perform(tv) {
                    tv.selectedRange = NSRange(location: range.location + 2, length: 0)
                    tv.deleteBackward()
                    tv.deleteBackward()
                }
                return false
            }
            
            // Enter: keep indentation, indent after ":" or an open bracket,
            // and split an empty bracket pair onto three lines
            if text == "\n" {
                let loc = range.location
                let lineRange = ns.lineRange(for: NSRange(location: loc, length: 0))
                let before = ns.substring(with: NSRange(location: lineRange.location,
                                                        length: loc - lineRange.location))
                let indent = String(before.prefix { $0 == " " || $0 == "\t" })
                let trimmed = before.trimmingCharacters(in: .whitespaces)
                let opensBlock = trimmed.hasSuffix(":") || trimmed.hasSuffix("(")
                || trimmed.hasSuffix("[") || trimmed.hasSuffix("{")
                let step = CodeTextView.indentUnit
                if range.length == 0,
                   let a = AutoPair.char(ns, loc - 1), let b = AutoPair.char(ns, loc),
                   "([{".contains(a), AutoPair.pairs[a] == b {
                    let inner = indent + step
                    perform(tv) {
                        tv.insertText("\n" + inner + "\n" + indent)
                        tv.selectedRange = NSRange(location: loc + 1 + (inner as NSString).length, length: 0)
                    }
                } else {
                    perform(tv) { tv.insertText("\n" + indent + (opensBlock ? step : "")) }
                }
                return false
            }
            
            // Tab: with a selection it indents the selected lines instead of replacing them
            if text == "\t" {
                if parent.controller.handleKey(.accept) { return false }
                if let ctv = tv as? CodeTextView, ctv.expandEmmet() { return false }
                if range.length > 0, let ctv = tv as? CodeTextView {
                    ctv.indentLines()
                } else {
                    perform(tv) { tv.insertText(CodeTextView.indentUnit) }
                }
                return false
            }
            
            guard text.count == 1, let c = text.first else { return true }
            let loc = range.location
            
            // Typing an opener over a selection wraps the selection
            if range.length > 0 {
                guard let close = AutoPair.pairs[c] else { return true }
                let selected = ns.substring(with: range)
                perform(tv) {
                    tv.insertText(String(c) + selected + String(close))
                    tv.selectedRange = NSRange(location: loc + 1, length: (selected as NSString).length)
                }
                return false
            }
            
            let next = AutoPair.char(ns, loc)
            
            // Typing a closing character right before the same one: just move over it
            if AutoPair.closers.contains(c), next == c {
                parent.controller.hideCompletions()
                tv.selectedRange = NSRange(location: loc + 1, length: 0)
                return false
            }
            if AutoPair.quotes.contains(c), next == c,
               case .string(let q) = AutoPair.context(ns, loc), q == c {
                parent.controller.hideCompletions()
                tv.selectedRange = NSRange(location: loc + 1, length: 0)
                return false
            }
            // a character that can't be part of a name closes the popup (like VS Code)
            if !(c.isLetter || c.isNumber || c == "_" || c == ".") { parent.controller.hideCompletions() }
            
            // Auto-close
            guard let close = AutoPair.pairs[c] else { return true }
            let nextOK: Bool = {
                guard let n = next else { return true }
                return n.isWhitespace || AutoPair.closeBefore.contains(n)
            }()
            guard nextOK else { return true }
            
            if AutoPair.quotes.contains(c) {
                // Third quote after an empty string: """|"""
                if let p1 = AutoPair.char(ns, loc - 1), let p2 = AutoPair.char(ns, loc - 2),
                   p1 == c, p2 == c, AutoPair.char(ns, loc - 3) != c,
                   case .code = AutoPair.context(ns, loc - 2) {
                    perform(tv) {
                        tv.insertText(String(repeating: String(c), count: 4))
                        tv.selectedRange = NSRange(location: loc + 1, length: 0)
                    }
                    return false
                }
                // No auto-closing quotes inside strings or comments
                guard case .code = AutoPair.context(ns, loc) else { return true }
                if let p = AutoPair.char(ns, loc - 1) {
                    if p == c { return true }
                    // No auto-close after a letter (don't), except string prefixes (f", r', b"...)
                    if AutoPair.isWord(p) && !AutoPair.hasStringPrefix(ns, loc) { return true }
                }
            }
            
            perform(tv) {
                tv.insertText(String(c) + String(close))
                tv.selectedRange = NSRange(location: loc + 1, length: 0)
            }
            return false
        }
    }
}
