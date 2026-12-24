import Foundation

// MARK: - Where the code of an answer goes in the file (24 Dec, phase 4: changes proposed by the local models)
// The small models can't call tools well, but they write good pieces of code. This finds what a piece replaces: the whole
// file, a function, a method of a class, some lines, the selection. nil = it isn't clear: nothing is guessed.
// Only Foundation here: tools/codefit_test compares it with its first version in Python (fit.py) on many files.

enum CodeFit {
    struct Result: Equatable {
        let text: String
        let place: String                // "whole", "functions a, b", "lines 3-8", "selection", "new"
    }

    static func propose(file: String, code: String, python: Bool, selection: String? = nil) -> Result? {
        var F = lines(file)
        let tail = F.last == ""
        if tail { F.removeLast() }
        let C = lines(code)
        let known = Set(F.map(strip))
        let cut = C.contains { elision($0, F, known) }
        if let raw = selection, !strip(raw).isEmpty, !cut {
            let sel = trimNewlines(raw)
            let parts = file.components(separatedBy: sel)
            if parts.count == 2 {
                let before = parts[0]
                let start = before.range(of: "\n", options: .backwards)?.upperBound ?? before.startIndex
                if strip(String(before[start...])).isEmpty {
                    let line = lines(String(before[start...]) + sel).first ?? ""
                    let pad = String(line.prefix(indent(line)))
                    let new = shift(trim(C), pad).joined(separator: "\n")
                    let out = String(before[..<start]) + new + parts[1]
                    return out == file ? nil : Result(text: out, place: "selection")
                }
            }
        }
        // a piece, and if something was left out inside its last function: then it is only the beginning of that function
        var segments: [(code: [String], open: Bool)] = [([], false)]
        for l in C {
            guard elision(l, F, known) else { segments[segments.count - 1].code.append(l); continue }
            if python {
                let so = segments[segments.count - 1].code
                let end = (so.lastIndex { !blank($0) } ?? -1) + 1
                segments[segments.count - 1].open = defs(so).contains { $0.end == end && $0.indent < indent(l) }
            }
            segments.append(([], false))
        }
        segments = segments.filter { !trim($0.code).isEmpty }
        guard !segments.isEmpty else { return nil }
        var how: [String] = []
        var inside: String?
        for (s, open) in segments {
            guard let r = place(F, s, python && !open, inside), !(cut && r.1 == "whole") else { return nil }
            F = r.0
            if !r.1.isEmpty { how.append(r.1) }
            guard python else { continue }
            for l in s {
                if let n = className(l) { inside = n } else if !strip(l).isEmpty, indent(l) == 0 { inside = nil }
            }
        }
        let out = F.joined(separator: "\n") + (tail || how == ["whole"] ? "\n" : "")
        return out == file ? nil : Result(text: out, place: how.joined(separator: "; "))
    }

    // MARK: Lines

    static func lines(_ s: String) -> [String] { s.components(separatedBy: "\n") }
    private static func strip(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func blank(_ s: String) -> Bool { s.allSatisfy { $0.isWhitespace } }
    private static func indent(_ s: String) -> Int { s.prefix { $0 == " " || $0 == "\t" }.count }

    private static func trimNewlines(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: "\n")) }

    private static func trim(_ l: [String]) -> [String] {
        guard let a = l.firstIndex(where: { !blank($0) }), let b = l.lastIndex(where: { !blank($0) }) else { return [] }
        return Array(l[a...b])
    }

    private static func shift(_ l: [String], _ pad: String) -> [String] {
        let m = l.filter { !blank($0) }.map(indent).min() ?? 0
        return l.map { blank($0) ? "" : pad + String($0.dropFirst(m)) }
    }

    private static let marks = ["#", "//", "/*", "--", "<!--", "%", ";"]
    private static let words = ["...", "…", "rest of", "resto del", "existing code", "codice esistente", "unchanged", "invariat",
                                "as before", "come prima", "same as", "altro codice", "other code", "il tuo codice", "your code"]

    // "# ... the rest of the code": the model left something out
    private static func elision(_ l: String, _ F: [String], _ known: Set<String>) -> Bool {
        let t = strip(l).lowercased()
        if t == "..." || t == "…" { return !F.contains(l) }
        return marks.contains { t.hasPrefix($0) } && words.contains { t.contains($0) } && !known.contains(strip(l))
    }

    private static func isImport(_ l: String) -> Bool { l.hasPrefix("import ") || l.hasPrefix("from ") }

    private static func common<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        var p = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var q = [Int](repeating: 0, count: b.count + 1)
            for (j, y) in b.enumerated() { q[j + 1] = x == y ? p[j] + 1 : max(p[j + 1], q[j]) }
            p = q
        }
        return p[b.count]
    }

    // the same line, or changed a little
    private static func like(_ a: String, _ b: String) -> Bool {
        let x = Array(strip(a).unicodeScalars), y = Array(strip(b).unicodeScalars)
        if x == y { return true }
        if x.count < 4 || y.count < 4 || x.count > 300 || y.count > 300 { return false }
        return Double(2 * common(x, y)) >= 0.7 * Double(x.count + y.count)
    }

    // MARK: Functions and classes of Python, by their indentation

    private struct Def {
        let name: String
        let start: Int                   // with its decorators
        let end: Int
        let indent: Int
    }

    private static func word(_ s: Substring) -> String? {
        let t = s.drop { $0 == " " || $0 == "\t" }
        guard t.startIndex != s.startIndex else { return nil }
        let n = t.prefix { $0 == "_" || $0.isLetter || $0.isNumber }
        guard let f = n.first, !f.isNumber else { return nil }
        return String(n)
    }

    private static func className(_ l: String) -> String? { l.hasPrefix("class") ? word(l.dropFirst(5)) : nil }

    private static func defName(_ l: String) -> String? {
        var t = l.dropFirst(indent(l))
        if t.hasPrefix("async") {
            let r = t.dropFirst(5).drop { $0 == " " || $0 == "\t" }
            if r.hasPrefix("def") { t = r }
        }
        if t.hasPrefix("def") { return word(t.dropFirst(3)) }
        if t.hasPrefix("class") { return word(t.dropFirst(5)) }
        return nil
    }

    private static func defs(_ L: [String]) -> [Def] {
        var out: [Def] = []
        for (i, l) in L.enumerated() {
            guard let name = defName(l) else { continue }
            let k = indent(l)
            var s = i
            while s > 0, strip(L[s - 1]).hasPrefix("@"), indent(L[s - 1]) == k { s -= 1 }
            // the signature can take more lines
            var j = i, depth = 0
            while j < L.count {
                for c in L[j] {
                    if "([{".contains(c) { depth += 1 } else if ")]}".contains(c) { depth -= 1 }
                }
                j += 1
                if depth <= 0 { break }
            }
            var e = j
            while j < L.count {
                if !blank(L[j]) {
                    if indent(L[j]) <= k { break }
                    e = j + 1
                }
                j += 1
            }
            out.append(Def(name: name, start: s, end: e, indent: k))
        }
        return out
    }

    // a method into a class: in place of the one with its name, or at the end
    private static func putMethod(_ R: [String], _ cls: String, _ body: [String], _ name: String) -> [String]? {
        let all = defs(R)
        let found = all.filter { $0.name == cls }
        guard found.count == 1 else { return nil }
        let h = found[0]
        let children = all.filter { h.start < $0.start && $0.end <= h.end && $0.indent > h.indent }
        let k = children.map(\.indent).min() ?? h.indent + 4
        let hit = children.filter { $0.name == name && $0.indent == k }
        let b = shift(body, String(repeating: " ", count: k))
        if hit.count == 1 { return Array(R[..<hit[0].start]) + b + Array(R[hit[0].end...]) }
        guard hit.isEmpty else { return nil }
        return Array(R[..<h.end]) + [""] + b + Array(R[h.end...])
    }

    // a class that lost some methods on the way: only the ones that are there are changed
    private static func mergeClass(_ R: [String], _ cls: String, _ part: [String], _ level: Int) -> ([String], [String])? {
        let all = defs(part)
        guard let k = all.map(\.indent).filter({ $0 > level }).min() else { return nil }
        var out = R
        var names: [String] = []
        for d in all where d.indent == k {
            guard let r = putMethod(out, cls, Array(part[d.start..<d.end]), d.name) else { return nil }
            out = r
            names.append(d.name)
        }
        return (out, names)
    }

    private static func addImports(_ F: [String], _ C: [String]) -> [String] {
        let have = Set(F.map(strip))
        let new = C.filter { isImport($0) && !have.contains(strip($0)) }
        guard !new.isEmpty else { return F }
        var at = (F.lastIndex(where: isImport) ?? -1) + 1
        if at == 0 { while at < F.count, F[at].hasPrefix("#") { at += 1 } }
        return Array(F[..<at]) + new + Array(F[at...])
    }

    private static func loose(_ L: [String], _ d: [Def]) -> Bool {
        L.enumerated().contains { i, l in
            !blank(l) && !isImport(l) && !strip(l).hasPrefix("#") && !d.contains { $0.start <= i && i < $0.end }
        }
    }

    // MARK: The place of one piece

    private static func place(_ F: [String], _ code: [String], _ py: Bool, _ inside: String?) -> ([String], String)? {
        let C = trim(code)
        let nF = F.filter { !blank($0) }.map(strip)
        let nC = C.filter { !blank($0) }.map(strip)
        guard let firstC = nC.first else { return nil }
        guard let firstF = nF.first else { return (C, "new") }
        let dC = py ? defs(C) : []
        var missing = false
        if py {
            let dF = defs(F)
            let names = Set(dC.map(\.name))
            missing = dF.contains { $0.indent == 0 && !names.contains($0.name) }
            // only functions, while the file has other code too: it isn't the whole file
            if !dC.isEmpty, !missing, !loose(C, dC), loose(F, dF) { missing = true }
        }
        if !missing, Double(common(nF, nC)) >= 0.6 * Double(nF.count) { return (C, "whole") }
        if !dC.isEmpty { return functions(F, C, dC, inside) }

        // the lines that are only once in both, in the same order
        var cF: [String: Int] = [:], cC: [String: Int] = [:], pos: [String: Int] = [:]
        for (i, l) in F.enumerated() { let t = strip(l); cF[t, default: 0] += 1; pos[t] = i }
        for l in C { cC[strip(l), default: 0] += 1 }
        var an: [(c: Int, f: Int)] = []
        for (j, l) in C.enumerated() {
            let t = strip(l)
            if l.filter({ $0.isLetter || $0.isNumber }).count >= 2, cF[t] == 1, cC[t] == 1, let p = pos[t] { an.append((j, p)) }
        }
        guard !an.isEmpty else {
            // a very short file, all rewritten
            let n = nF.filter { l in nC.contains { like(l, $0) } }.count
            let half = 2 * n >= nF.count
            return (nF.count <= 10 && half && like(firstF, firstC)) || (nF.count <= 3 && half) ? (C, "whole") : nil
        }
        var best = [Int](repeating: 1, count: an.count), prev = [Int](repeating: -1, count: an.count)
        for x in an.indices {
            for y in 0..<x where an[y].f < an[x].f && best[y] + 1 > best[x] { best[x] = best[y] + 1; prev[x] = y }
        }
        var x = best.firstIndex(of: best.max() ?? 1) ?? 0
        var chain: [(c: Int, f: Int)] = []
        while x >= 0 { chain.insert(an[x], at: 0); x = prev[x] }
        let first = chain[0], last = chain[chain.count - 1]
        var a = first.f, b = last.f, met = chain.count
        for (p, q) in zip(chain, chain.dropFirst()) {
            let mine = Array(C[(p.c + 1)..<q.c])
            met += F[(p.f + 1)..<q.f].filter { l in !blank(l) && mine.contains { like(l, $0) } }.count
        }
        // the lines next to them that only changed a little, or that aren't unique ("}", "return x")
        for l in C[(last.c + 1)...] where !blank(l) {
            var j = b + 1
            while j < F.count, blank(F[j]) { j += 1 }
            if j < F.count, like(l, F[j]) { b = j; met += 1 }
        }
        for l in C[..<first.c].reversed() where !blank(l) {
            var j = a - 1
            while j >= 0, blank(F[j]) { j -= 1 }
            if j >= 0, like(l, F[j]) { a = j; met += 1 }
        }
        let size = F[a...b].filter { !blank($0) }.count
        guard Double(met) >= 0.5 * Double(size), Double(met) >= 0.25 * Double(nC.count) else { return nil }
        let move = indent(F[first.f]) - indent(C[first.c])
        let least = C.filter { !blank($0) }.map(indent).min() ?? 0
        let body = shift(C, String(repeating: " ", count: max(0, least + move)))
        return (Array(F[..<a]) + body + Array(F[(b + 1)...]), "lines \(a + 1)-\(b + 1)")
    }

    private static func functions(_ F: [String], _ C: [String], _ dC: [Def], _ inside: String?) -> ([String], String)? {
        let k = dC.map(\.indent).min() ?? 0
        var R = F
        var done: [String] = []
        var fresh: [(String, [String])] = []
        for c in dC where c.indent == k {
            let part = Array(C[c.start..<c.end])
            let only = part.filter { !blank($0) }.count == 1         // just its header: a place, not code
            let hits = k > 0 && inside != nil ? [] : defs(R).filter { $0.name == c.name }
            guard hits.count <= 1 else { return nil }
            if let h = hits.first {
                if only { continue }
                if part.prefix(3).contains(where: { strip($0).hasPrefix("class " + c.name) }) {
                    let mine = Set(defs(part).map(\.name))
                    if defs(Array(R[h.start..<h.end])).contains(where: { !mine.contains($0.name) }) {
                        guard let r = mergeClass(R, c.name, part, c.indent) else { return nil }
                        R = r.0
                        done += r.1.map { c.name + "." + $0 }
                        continue
                    }
                }
                R.replaceSubrange(h.start..<h.end, with: shift(part, String(repeating: " ", count: h.indent)))
                done.append(c.name)
            } else if k > 0, let cls = inside {
                guard let r = putMethod(R, cls, part, c.name) else { return nil }
                R = r
                done.append(cls + "." + c.name)
            } else if only {
                return nil
            } else {
                fresh.append((c.name, part))
            }
        }
        if !fresh.isEmpty {
            var at = defs(R).last(where: { $0.indent == 0 })?.end ?? (R.lastIndex(where: isImport) ?? -1) + 1
            for (n, b) in fresh {
                let x = (at > 0 ? ["", ""] : []) + shift(b, "") + ["", ""]
                var rest = at
                while rest < R.count, blank(R[rest]) { rest += 1 }
                R = Array(R[..<at]) + (rest < R.count ? x : Array(x.dropLast(2))) + Array(R[rest...])
                at += x.count - 2
                done.append(n)
            }
        }
        return done.isEmpty ? (F, "") : (addImports(R, C), "functions " + done.joined(separator: ", "))
    }
}
