import SwiftUI
import UIKit

// MARK: - What the extensions draw in the editor (phase 5.1, build B)
//
// • CodeLens: small grey links at the end of a line ("▶ Run test | 3 references"), each runs a command of the
//   extension; every link has an id for the computer use (codelens:<file>:<line>:<n>);
// • highlights: ranges of text tinted behind the characters (idle.editor.setHighlights), like the matches of ⌘F.

struct ExtLens: Equatable {
    let title: String
    let command: String
    let args: [String]
    let ext: String
}

struct ExtHighlight: Equatable {
    let line: Int
    let col: Int          // 1-based, in UTF-16 units like the editor
    let endLine: Int
    let endCol: Int       // exclusive
    let color: UInt32
    let alpha: Double
}

// a line/column of a text → its offset (UTF-16); nil if outside
enum TextPos {
    static func lineStarts(_ ns: NSString) -> [Int] {
        var starts = [0]
        var i = 0
        let n = ns.length
        while i < n {
            let r = ns.range(of: "\n", options: [], range: NSRange(location: i, length: n - i))
            if r.location == NSNotFound { break }
            starts.append(r.location + 1)
            i = r.location + 1
        }
        return starts
    }

    // clamped: a column past the end of the line is the end of the line
    static func offset(_ starts: [Int], _ length: Int, line: Int, col: Int) -> Int? {
        guard line >= 1, line <= starts.count else { return line == starts.count + 1 && col <= 1 ? length : nil }
        let s = starts[line - 1]
        let e = line < starts.count ? starts[line] - 1 : length
        return min(e, s + max(0, col - 1))
    }

    static func range(_ starts: [Int], _ length: Int, line: Int, col: Int, endLine: Int, endCol: Int) -> NSRange? {
        guard let a = offset(starts, length, line: line, col: col),
              let b = offset(starts, length, line: endLine, col: endCol), b >= a else { return nil }
        return NSRange(location: a, length: b - a)
    }

    // an offset → line and column (1-based)
    static func position(_ starts: [Int], _ offset: Int) -> (line: Int, col: Int) {
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return (lo + 1, offset - starts[lo] + 1)
    }
}

extension CodeTextView {

    // the links of the CodeLens, placed at the end of their lines (after the note of the line, if there's one)
    func layoutLenses() {
        let key = "\(textGeneration)-\(Int(bounds.width))-\(codeLenses.count)-\(Highlighter.size)"
        guard key != lensKey else { return }
        lensKey = key
        for v in lensViews { v.removeFromSuperview() }
        lensViews = []
        guard !codeLenses.isEmpty else { return }
        let ns = textStorage.string as NSString
        let lm = layoutManager
        let starts = lineStarts
        let font = UIFont.systemFont(ofSize: max(10, Highlighter.size - 2))
        let noteFont = UIFont.italicSystemFont(ofSize: max(10, Highlighter.size - 1))
        for (line, list) in codeLenses.sorted(by: { $0.key < $1.key }) {
            guard line >= 1, line <= starts.count, let rect = lineRect(line) else { continue }
            let s = starts[line - 1]
            if s < ns.length && isHiddenChar(s) { continue }
            let e = line < starts.count ? starts[line] - 1 : ns.length
            var x = gutterWidth
            if e > s {
                let gr = lm.glyphRange(forCharacterRange: NSRange(location: s, length: e - s), actualCharacterRange: nil)
                x = lm.boundingRect(forGlyphRange: gr, in: textContainer).maxX + textContainerInset.left
            }
            x += spaceWidth * 3
            if let note = inlineNotes[line] {
                x += (note.text as NSString).size(withAttributes: [.font: noteFont]).width + spaceWidth * 3 + (note.icon == nil ? 0 : 20)
            }
            let y = rect.minY + textContainerInset.top
            for (i, lens) in list.prefix(6).enumerated() {
                if i > 0 {
                    let sep = UILabel()
                    sep.text = "|"
                    sep.font = font
                    sep.textColor = UIColor(VS.descFg).withAlphaComponent(0.6)
                    sep.sizeToFit()
                    sep.frame.origin = CGPoint(x: x, y: y + (rect.height - sep.bounds.height) / 2)
                    addSubview(sep)
                    lensViews.append(sep)
                    x += sep.bounds.width + 6
                }
                let b = UIButton(type: .system)
                b.setTitle(String(lens.title.prefix(80)), for: .normal)
                b.titleLabel?.font = font
                b.setTitleColor(UIColor(VS.descFg), for: .normal)
                b.contentEdgeInsets = .zero
                b.sizeToFit()
                b.frame = CGRect(x: x, y: y, width: b.bounds.width, height: rect.height)
                let cmd = lens.command, args = lens.args, file = lensFile
                b.addAction(UIAction { _ in
                    ExtensionHost.shared.run(command: cmd, args: args.isEmpty ? [file, "\(line)"] : args)
                }, for: .touchUpInside)
                b.accessibilityLabel = lens.title
                var info = AgentControlInfo(id: "codelens:\(lensFile):\(line):\(i + 1)", role: "link",
                                            label: lens.title + " (CodeLens of \(ExtensionHost.shared.name(lens.ext)), line \(line))")
                info.action = { ExtensionHost.shared.run(command: cmd, args: args.isEmpty ? [file, "\(line)"] : args) }
                let anchor = AgentAnchorView(info)
                anchor.frame = b.bounds
                anchor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                b.addSubview(anchor)
                addSubview(b)
                lensViews.append(b)
                x += b.bounds.width + 6
            }
        }
    }
}

extension IndentGuideView {
    // the ranges of the extensions, behind the text (only those on screen)
    func drawExtHighlights(_ tv: CodeTextView) {
        guard !tv.extHighlights.isEmpty else { return }
        let lm = tv.layoutManager
        let len = tv.textStorage.length
        let starts = tv.lineStarts
        let topInset = tv.textContainerInset.top
        let originY = tv.contentOffset.y
        let visible = CGRect(x: 0, y: originY - topInset, width: 100_000, height: bounds.height)
        let shown = lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: visible, in: tv.textContainer),
                                      actualGlyphRange: nil)
        for h in tv.extHighlights.prefix(2000) {
            guard let r = TextPos.range(starts, len, line: h.line, col: h.col, endLine: h.endLine, endCol: h.endCol),
                  r.length > 0, NSMaxRange(r) <= len else { continue }
            if NSMaxRange(r) < shown.location || r.location > NSMaxRange(shown) { continue }
            UIColor(hex: h.color).withAlphaComponent(CGFloat(h.alpha)).setFill()
            let g = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(forGlyphRange: g, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                       in: tv.textContainer) { rr, _ in
                UIRectFill(CGRect(x: rr.minX, y: rr.minY + topInset - originY, width: max(rr.width, 2), height: rr.height))
            }
        }
    }
}
