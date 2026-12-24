import Foundation

// MARK: - Differences between two texts, line by line (only Foundation: tools/codefit_test tries it)

struct DiffLine: Identifiable {
    enum Kind { case same, removed, added }
    let id: Int
    let kind: Kind
    let old: Int?
    let new: Int?
    let text: String
}

enum LineDiff {
    // Longest common subsequence of the lines; fine for the files of a course (a few hundred lines)
    static func diff(_ a: [String], _ b: [String]) -> [DiffLine] {
        let n = a.count, m = b.count
        if n * m > 4_000_000 {
            // too big to compare line by line: show everything as replaced
            var out: [DiffLine] = []
            for (i, t) in a.enumerated() { out.append(DiffLine(id: out.count, kind: .removed, old: i + 1, new: nil, text: t)) }
            for (j, t) in b.enumerated() { out.append(DiffLine(id: out.count, kind: .added, old: nil, new: j + 1, text: t)) }
            return out
        }
        var lcs = [[Int32]](repeating: [Int32](repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
        }
        var out: [DiffLine] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                out.append(DiffLine(id: out.count, kind: .same, old: i + 1, new: j + 1, text: a[i]))
                i += 1; j += 1
            } else if j < m, i == n || lcs[i][j + 1] > lcs[i + 1][j] {      // same length: the removed line first, like VS Code
                out.append(DiffLine(id: out.count, kind: .added, old: nil, new: j + 1, text: b[j]))
                j += 1
            } else {
                out.append(DiffLine(id: out.count, kind: .removed, old: i + 1, new: nil, text: a[i]))
                i += 1
            }
        }
        return out
    }
}

// MARK: - Undo of one change of an AI, when the file has changed again after it

enum TextUndo {
    // only the lines of that change go back; nil = the same lines (or the ones next to them) changed later: nothing is touched
    static func text(before: String, after: String, now: String) -> String? {
        if now == after || now == before { return before }
        let base = after.components(separatedBy: "\n")
        let back = hunks(base, before.components(separatedBy: "\n"))
        let later = hunks(base, now.components(separatedBy: "\n"))
        for a in back {
            for b in later where a.from <= b.to && b.from <= a.to { return nil }
        }
        var out = base
        for h in (back + later).sorted(by: { $0.from > $1.from }) { out.replaceSubrange(h.from..<h.to, with: h.lines) }
        return out.joined(separator: "\n")
    }

    private struct Hunk {
        var from: Int
        var to: Int
        var lines: [String]
    }

    // what changes from a to b: the lines from..<to of a become these
    private static func hunks(_ a: [String], _ b: [String]) -> [Hunk] {
        var pre = 0
        while pre < a.count && pre < b.count && a[pre] == b[pre] { pre += 1 }
        var suf = 0
        while suf < a.count - pre && suf < b.count - pre && a[a.count - 1 - suf] == b[b.count - 1 - suf] { suf += 1 }
        var out: [Hunk] = []
        var open: Hunk?
        var at = pre
        for l in LineDiff.diff(Array(a[pre..<(a.count - suf)]), Array(b[pre..<(b.count - suf)])) {
            if l.kind == .same {
                if let h = open { out.append(h) }
                open = nil
                at += 1
                continue
            }
            var h = open ?? Hunk(from: at, to: at, lines: [])
            if l.kind == .removed {
                at += 1
                h.to = at
            } else {
                h.lines.append(l.text)
            }
            open = h
        }
        if let h = open { out.append(h) }
        return out
    }
}
