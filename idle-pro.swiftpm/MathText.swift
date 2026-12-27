import Foundation

// MARK: - The formulas in a Markdown text (27 Dec, asked by Tommaso): $…$, $$…$$, \(…\), \[…\] and \begin{align}…\end{align}
// Never in code (between ` or in a ``` block), and not a price: "$5 and $10" stays as it is.
// Only Foundation here: MathDraw.swift draws them. tools/mcp_test tries it.

enum MathText {
    enum Piece: Equatable {
        case text(String)
        case inline(String)
        case display(String)
    }

    // environments that are a formula also without $$ around them
    private static let environments: Set<String> = ["equation", "equation*", "align", "align*", "aligned", "gather", "gather*", "gathered", "multline", "multline*",
                                                     "split", "cases", "matrix", "pmatrix", "bmatrix", "vmatrix", "Vmatrix", "Bmatrix", "eqnarray", "eqnarray*",
                                                     "alignat", "alignat*", "flalign", "flalign*"]

    static func pieces(_ s: String) -> [Piece] {
        guard s.contains("$") || s.contains("\\(") || s.contains("\\[") || s.contains("\\begin{") else { return [.text(s)] }
        let c = Array(s)
        var out: [Piece] = []
        var text = ""
        var i = 0
        var lineStart = true

        func has(_ t: String, _ at: Int) -> Bool {
            var k = at
            for x in t {
                guard k < c.count, c[k] == x else { return false }
                k += 1
            }
            return true
        }
        // where t is, before an empty line (a formula never has one inside)
        func find(_ t: String, _ from: Int) -> Int? {
            var k = from
            while k < c.count {
                if has(t, k) { return k }
                if c[k] == "\\", t.first != "\\" { k += 2; continue }
                if c[k] == "\\", k + 1 < c.count, c[k + 1] == "\\" { k += 2; continue }
                if c[k].isNewline {
                    var n = k + 1
                    while n < c.count, c[n] == " " || c[n] == "\t" { n += 1 }
                    if n >= c.count || c[n].isNewline { return nil }
                }
                k += 1
            }
            return nil
        }
        func add(_ p: Piece) {
            if !text.isEmpty { out.append(.text(text)); text = "" }
            out.append(p)
        }
        func filled(_ a: Int, _ b: Int) -> String? {
            guard a < b else { return nil }
            let t = String(c[a..<b]).trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }

        while i < c.count {
            let x = c[i]
            if lineStart {
                // a block of code: as it is, up to its end
                var k = i
                while k < c.count, c[k] == " " { k += 1 }
                if has("```", k) || has("~~~", k) {
                    let mark = String(repeating: String(c[k]), count: 3)
                    var first = true
                    while i < c.count {
                        var e = i
                        while e < c.count, !c[e].isNewline { e += 1 }
                        let line = String(c[i..<e]).trimmingCharacters(in: .whitespaces)
                        text += String(c[i..<min(e + 1, c.count)])
                        i = min(e + 1, c.count)
                        if !first, line.hasPrefix(mark) { break }
                        first = false
                    }
                    continue
                }
            }
            lineStart = x.isNewline
            if x == "`" {
                var n = 0
                while i + n < c.count, c[i + n] == "`" { n += 1 }
                let mark = String(repeating: "`", count: n)
                var k = i + n
                var end: Int?
                while k < c.count {
                    if c[k] == "`" {
                        var m = 0
                        while k + m < c.count, c[k + m] == "`" { m += 1 }
                        if m == n { end = k + m; break }
                        k += m
                    } else {
                        if c[k].isNewline, k + 1 < c.count, c[k + 1].isNewline { break }
                        k += 1
                    }
                }
                if let e = end { text += String(c[i..<e]); i = e } else { text += mark; i += n }
                continue
            }
            if x == "\\" {
                if has("\\(", i), let e = find("\\)", i + 2), let f = filled(i + 2, e) {
                    add(.inline(f)); i = e + 2; continue
                }
                if has("\\[", i), let e = find("\\]", i + 2), let f = filled(i + 2, e) {
                    add(.display(f)); i = e + 2; continue
                }
                if has("\\begin{", i) {
                    var k = i + 7
                    while k < c.count, k < i + 24, c[k] != "}" { k += 1 }
                    let name = String(c[min(i + 7, k)..<k])
                    let close = "\\end{" + name + "}"
                    if environments.contains(name), let e = find(close, k) {
                        add(.display(String(c[i..<(e + close.count)]))); i = e + close.count; continue
                    }
                }
                text.append(x)
                if i + 1 < c.count, !c[i + 1].isNewline { text.append(c[i + 1]); i += 1 }
                i += 1
                continue
            }
            if x == "$" {
                if has("$$", i) {
                    if let e = find("$$", i + 2), let f = filled(i + 2, e) { add(.display(f)); i = e + 2; continue }
                    text += "$$"; i += 2; continue
                }
                let before: Character? = i > 0 ? c[i - 1] : nil
                let next: Character? = i + 1 < c.count ? c[i + 1] : nil
                if let n = next, !n.isWhitespace, !(before.map { $0.isLetter || $0.isNumber } ?? false),
                   let e = find("$", i + 1), !c[e - 1].isWhitespace, !(e + 1 < c.count && (c[e + 1].isLetter || c[e + 1].isNumber || c[e + 1] == "$")),
                   let f = filled(i + 1, e) {
                    add(.inline(f)); i = e + 1; continue
                }
            }
            text.append(x)
            i += 1
        }
        if !text.isEmpty { out.append(.text(text)) }
        return out
    }

    // The text with a mark in place of each formula: Markdown would change what is in them (_ and *)
    static let first = 0xE000
    static func mark(_ n: Int) -> String { String(UnicodeScalar(UInt32(first + n)).map(Character.init) ?? "?") }
    static func index(_ c: Character) -> Int? {
        guard let v = c.unicodeScalars.first?.value, c.unicodeScalars.count == 1, v >= UInt32(first), v < UInt32(first + most) else { return nil }
        return Int(v) - first
    }
    static let most = 2000

    // What the drawing library doesn't need
    static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for e in ["equation*", "equation"] where t.hasPrefix("\\begin{\(e)}") && t.hasSuffix("\\end{\(e)}") {
            t = String(t.dropFirst(e.count + 8).dropLast(e.count + 6))
        }
        t = t.replacingOccurrences(of: #"\\label\{[^}]*\}|\\nonumber(?![A-Za-z])|\\notag(?![A-Za-z])"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\\tag\*?\{([^}]*)\}"#, with: #"\\qquad (\\text{$1})"#, options: .regularExpression)
        return chemistry(t).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // \ce{2H2 + O2 -> 2H2O}, the formulas of chemistry: the usual ones (numbers, charges, states, arrows)
    private static func chemistry(_ s: String) -> String {
        var out = ""
        var rest = Substring(s)
        while let r = rest.range(of: "\\ce{") {
            out += rest[..<r.lowerBound]
            var depth = 1
            var i = r.upperBound
            while i < rest.endIndex {
                if rest[i] == "{" { depth += 1 } else if rest[i] == "}" { depth -= 1; if depth == 0 { break } }
                i = rest.index(after: i)
            }
            guard depth == 0 else { return out + rest[r.lowerBound...] }
            out += "\\mathrm{" + reaction(Array(rest[r.upperBound..<i])) + "}"
            rest = rest[rest.index(after: i)...]
        }
        return out + rest
    }

    private static func reaction(_ c: [Character]) -> String {
        var out = ""
        var i = 0
        var after = false                    // after an element or a bracket: a number is small, a sign is a charge
        func at(_ k: Int) -> Character? { k < c.count ? c[k] : nil }
        func starts(_ t: String) -> Bool { i + t.count <= c.count && String(c[i..<(i + t.count)]) == t }
        while i < c.count {
            let x = c[i]
            if let a = [("<=>", "\\rightleftharpoons "), ("<->", "\\leftrightarrow "), ("->", "\\rightarrow "), ("<-", "\\leftarrow ")].first(where: { starts($0.0) }) {
                out += "\\ " + a.1 + "\\ "; i += a.0.count; after = false; continue
            }
            if x == "^" || x == "_" {
                var part = ""
                i += 1
                if at(i) == "{" {
                    i += 1
                    while let y = at(i), y != "}" { part.append(y); i += 1 }
                    i += 1
                } else {
                    while let y = at(i), y.isNumber || y == "+" || y == "-" { part.append(y); i += 1 }
                }
                out += String(x) + "{" + part + "}"
                continue
            }
            if x.isNumber, after {
                var n = ""
                while let y = at(i), y.isNumber { n.append(y); i += 1 }
                out += "_{" + n + "}"
                continue
            }
            if x == "+" || x == "-", after, at(i + 1).map({ $0 == " " || $0 == ")" || $0 == "]" }) ?? true {
                out += "^{" + String(x) + "}"; i += 1; continue
            }
            if x == " " { out += "\\ "; after = false } else {
                out.append(x)
                after = x.isLetter || x == ")" || x == "]"
            }
            i += 1
        }
        return out
    }
}
