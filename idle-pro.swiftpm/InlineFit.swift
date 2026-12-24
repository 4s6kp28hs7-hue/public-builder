import Foundation

// MARK: - Suggestions while typing: what is asked to the model, and what of its answer is shown
// (only Foundation: tools/codefit_test tries it)

struct InlineFit: Equatable, Sendable {
    let head: String                 // the code before the line of the cursor (the last part of it)
    let line: String                 // that line, up to the cursor
    let after: String                // the code after it (the first part of it)
    let rest: String                 // what closes the line after the cursor: the editor adds ) ] } and quotes by itself

    // nil: not a place for a suggestion
    init?(_ text: String, cursor: Int) {
        let ns = text as NSString
        guard cursor >= 0, cursor <= ns.length else { return nil }
        let lr = ns.lineRange(for: NSRange(location: cursor, length: 0))
        guard let closing = InlineFit.closing(ns.substring(with: NSRange(location: cursor, length: NSMaxRange(lr) - cursor))) else { return nil }
        rest = closing
        line = ns.substring(with: NSRange(location: lr.location, length: cursor - lr.location))
        // the start moves 16 lines at a time: while you type the text stays the same, and the model doesn't read it again
        var lines = ns.substring(to: lr.location).components(separatedBy: "\n")
        var from = lines.count, sum = 0
        while from > 0, sum + lines[from - 1].utf8.count + 1 <= InlineFit.most {
            from -= 1
            sum += lines[from].utf8.count + 1
        }
        from = (from + 15) / 16 * 16
        lines = from < lines.count ? Array(lines[from...]) : []
        head = lines.joined(separator: "\n")
        var next: [String] = []
        var size = 0
        for l in ns.substring(with: NSRange(location: NSMaxRange(lr), length: min(1200, ns.length - NSMaxRange(lr)))).components(separatedBy: "\n") {
            if next.isEmpty, InlineFit.blank(l) { continue }
            size += l.utf8.count + 1
            if size > 600 { break }
            next.append(l)
        }
        while let l = next.last, InlineFit.blank(l) { next.removeLast() }
        after = next.joined(separator: "\n")
        guard (head + line).filter({ !$0.isWhitespace }).count >= 3 else { return nil }
    }

    static let most = 2400

    // only at the end of a line, or before what closes it ("" = the end); nil: other code follows
    static func closing(_ s: String) -> String? {
        if blank(s) { return "" }
        guard let c = s.first, !c.isWhitespace else { return nil }
        let t = trim(s)
        return t.allSatisfy { ")]}\"'`;,:".contains($0) } ? t : nil
    }

    // the line as the model reads it: models write badly after a space, so the spaces at the end stay out
    var sent: String {
        var s = Substring(line)
        while let c = s.last, c == " " || c == "\t" { s.removeLast() }
        return String(s)
    }

    // raw: what the model has written so far; last: it has finished
    // text: what to show now (whole lines only, until the end); done: the rest isn't needed
    func clean(_ raw: String, last: Bool) -> (text: String?, done: Bool) {
        var r = raw.replacingOccurrences(of: "\u{200B}", with: "").replacingOccurrences(of: "\r", with: "")
        var end = last
        for mark in ["```", "<|", "<fim"] {
            if let x = r.range(of: mark) { r = String(r[..<x.lowerBound]); end = true }
        }
        if !rest.isEmpty { return inside(r, end) }
        var lines = r.components(separatedBy: "\n")
        if !end { lines.removeLast() }
        if lines.isEmpty { return (nil, end) }
        let pad = InlineFit.indent(line)
        let following = after.components(separatedBy: "\n").first ?? ""
        let next = InlineFit.trim(following), nextPad = InlineFit.indent(following)
        var out: [String] = []
        var done = end
        var at = 0

        if InlineFit.blank(line) {
            // an empty line: the model writes its indentation too
            while at < lines.count, InlineFit.blank(lines[at]) { at += 1 }
            guard at < lines.count else { return (nil, done || lines.count > 3) }
            let first = lines[at]
            guard InlineFit.indent(first) >= line.count else { return (nil, true) }
            let t = InlineFit.trim(first)
            let before = InlineFit.trim(head.components(separatedBy: "\n").last { !InlineFit.blank($0) } ?? "")
            if t == next || (t == before && t.count > 3) || InlineFit.filler(t) { return (nil, true) }
            out.append(String(first.dropFirst(line.count)))
        } else {
            var first = lines[0]
            let spaces = line.count - sent.count
            if spaces > 0 { first = String(first.dropFirst(min(spaces, InlineFit.indent(first)))) }
            if InlineFit.blank(first) {
                // the line was complete: only the block it opens is worth it
                guard InlineFit.opens(sent) else { return (nil, true) }
                out.append("")
            } else {
                if InlineFit.trim(sent + first) == next || InlineFit.filler(InlineFit.trim(first)) { return (nil, true) }
                out.append(first)
                if !InlineFit.opens(sent + first) { return (InlineFit.tidy(out), true) }
            }
        }
        at += 1
        let inner = !InlineFit.blank(line)              // the lines after belong to the block that this line opens
        while at < lines.count {
            let l = lines[at], t = InlineFit.trim(l), i = InlineFit.indent(l)
            if t.isEmpty { done = true; break }
            let bracket = t.allSatisfy { ")]};,".contains($0) }
            // already in the file (a bracket: only the one of the same block)
            if t == next, !bracket || i == nextPad { done = true; break }
            if inner ? i <= pad : i < pad {
                // the bracket that closes the block
                if i == pad || !inner, bracket, after.isEmpty || i != nextPad || !next.hasPrefix(String(t.prefix(1))) { out.append(l) }
                done = true
                break
            }
            if InlineFit.filler(t) { done = true; break }
            if out.count >= 3, out.suffix(2).allSatisfy({ InlineFit.trim($0) == t }) { done = true; break }      // it repeats itself
            out.append(l)
            if out.count >= 8 { done = true; break }
            at += 1
        }
        return (InlineFit.tidy(out), done)
    }

    // before a bracket or a quote: one line, up to where the model closes it
    private func inside(_ r: String, _ end: Bool) -> (text: String?, done: Bool) {
        let nl = r.firstIndex(of: "\n")
        var s = nl.map { r[..<$0] } ?? r[...]
        s = s.dropFirst(min(line.count - sent.count, InlineFit.indent(String(s))))
        guard let close = rest.first else { return (nil, true) }
        var quote: Character? = "\"'`".contains(close) ? close : nil       // the cursor is in a string
        let inString = quote != nil
        var depth = 0, cut: String.Index?, skip = false
        for i in s.indices {
            let c = s[i]
            if skip { skip = false; continue }
            if let q = quote {
                if c == "\\" { skip = true } else if c == q {
                    if inString { cut = i; break }
                    quote = nil
                }
            } else if "\"'`".contains(c) {
                quote = c
            } else if "([{".contains(c) {
                depth += 1
            } else if ")]}".contains(c) {
                if depth == 0 { cut = i; break }
                depth -= 1
            } else if depth == 0, c == close {
                cut = i
                break
            }
        }
        if cut == nil {
            guard nl != nil || end else { return (nil, false) }
            // a string or a bracket left open: it goes on over the next lines
            if inString || quote != nil || depth > 0 { return (nil, true) }
        }
        let t = String(cut.map { s[..<$0] } ?? s)
        if InlineFit.blank(t) || InlineFit.filler(InlineFit.trim(t)) { return (nil, true) }
        return (inString ? t : InlineFit.tidy([t]), true)            // in a string the last space counts
    }

    private static func tidy(_ l: [String]) -> String? {
        var out = l.map { s -> String in
            var s = Substring(s)
            while let c = s.last, c == " " || c == "\t" { s.removeLast() }
            return String(s)
        }
        while out.count > 1, out.last == "" { out.removeLast() }
        let t = out.joined(separator: "\n")
        return blank(t) ? nil : t
    }

    // the line opens a block
    private static func opens(_ s: String) -> Bool {
        guard let c = trim(s).last else { return false }
        return ":{([".contains(c)
    }

    // words in place of code
    private static func filler(_ t: String) -> Bool {
        let l = t.lowercased()
        return l.contains("your code here") || l.contains("rest of the code") || l == "..." || l == "# ..." || l == "// ..."
    }

    private static func blank(_ s: String) -> Bool { s.allSatisfy { $0.isWhitespace } }
    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func indent(_ s: String) -> Int { s.prefix { $0 == " " || $0 == "\t" }.count }
}
