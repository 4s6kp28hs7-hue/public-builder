import Foundation
struct Case: Decodable { let name: String; let file: String; let code: String; let python: Bool; let selection: String?; let text: String?; let place: String? }
let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: "cases.json")))
var bad = 0
for c in cases {
    let r = CodeFit.propose(file: c.file, code: c.code, python: c.python, selection: c.selection)
    if r?.text != c.text || r?.place != c.place {
        bad += 1
        if bad <= 12 { print("DIFFERENT \(c.name): swift \(r?.place ?? "nil"), python \(c.place ?? "nil")\n--- code\n\(c.code.prefix(500))") }
    }
}
print("\(cases.count) cases, \(bad) different")
// Undo of one change when the file changed again after it (LineDiff.swift)
var wrong = 0, refused = 0, tried = 0
func check(_ ok: Bool, _ what: String) { tried += 1; if !ok { wrong += 1; print("UNDO WRONG: \(what)") } }
let b0 = "a\nb\nc\nd\ne\nf\n"
check(TextUndo.text(before: b0, after: "a\nB\nc\nd\ne\nf\n", now: "a\nB\nc\nd\nE\nx\nf\n") == "a\nb\nc\nd\nE\nx\nf\n", "far lines")
check(TextUndo.text(before: b0, after: "a\nB\nc\nd\ne\nf\n", now: "a\nB2\nc\nd\ne\nf\n") == nil, "same line")
check(LineDiff.diff(["x"], ["y"]).map(\.kind) == [.removed, .added], "removed first")
for _ in 0..<4000 {
    // two changes in different places of a file with many equal lines
    let n = Int.random(in: 12...40), k = Int.random(in: 4..<(n - 5))
    func piece(_ c: Int) -> [String] { (0..<c).map { _ in ["", "    x = 1", "    return", "}", "l\(Int.random(in: 0..<30))"].randomElement()! } }
    let top = piece(k), mid = (0..<3).map { "unique \($0)" }, end = piece(n - k)
    func change(_ l: [String]) -> [String] {
        let i = Int.random(in: 0...l.count), j = Int.random(in: i...min(l.count, i + 3))
        return Array(l[..<i]) + piece(Int.random(in: 0...3)) + Array(l[j...])
    }
    let t2 = change(top), e2 = change(end)
    func join(_ a: [String], _ b: [String]) -> String { (a + mid + b).joined(separator: "\n") }
    let before = join(top, end), after = join(t2, end), now = join(t2, e2)
    let r = TextUndo.text(before: before, after: after, now: now)
    if r == nil { refused += 1 }
    check(r == nil || r == join(top, e2), "random\n\(before)\n=====\n\(now)\n=====\n\(r ?? "")")
    check(TextUndo.text(before: before, after: after, now: after) == before, "nothing after")
}
print("undo: \(tried) cases, \(wrong) different, \(refused) refused")
exit(bad == 0 && wrong == 0 ? 0 : 1)
