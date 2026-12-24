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

// Suggestions while typing (InlineFit.swift): "¦" is the cursor; raw is what a model writes from there
var off = 0, tries = 0
func suggest(_ name: String, _ code: String, _ raw: String, _ want: String?) {
    tries += 1
    let p = code.components(separatedBy: "¦")
    let got = InlineFit(p[0] + p[1], cursor: (p[0] as NSString).length)?.clean(raw, last: true).text
    if got != want { off += 1; print("SUGGESTION WRONG \(name): \(got.debugDescription) instead of \(want.debugDescription)") }
    // while it is being written: always the start of what is shown at the end, and never after "done" something else
    if let f = InlineFit(p[0] + p[1], cursor: (p[0] as NSString).length) {
        var end: String??
        for i in raw.indices {
            let r = f.clean(String(raw[..<i]), last: false)
            if let t = r.text, want == nil || !want!.hasPrefix(t) { off += 1; print("SUGGESTION WRONG \(name), partial: \(t.debugDescription)"); break }
            if r.done, end == nil { end = .some(r.text) }
        }
        if let e = end, e != want { off += 1; print("SUGGESTION WRONG \(name), stopped too early: \(e.debugDescription)") }
    }
}
let def = "def media(numeri):\n"
suggest("empty line", def + "    ¦", "    return sum(numeri) / len(numeri)\n\nprint(1)\n", "return sum(numeri) / len(numeri)")
suggest("block", def + "    ¦\n\nprint(media([1]))\n", "    tot = 0\n    for n in numeri:\n        tot += n\n    return tot\n\n\nprint(", "tot = 0\n    for n in numeri:\n        tot += n\n    return tot")
suggest("goes out", def + "    ¦", "    return 1\nprint(media([]))\n", "return 1")
suggest("already there", def + "    ¦\n    return tot\n", "    tot = sum(numeri)\n    return tot\n", "tot = sum(numeri)")
suggest("only what is there", def + "    ¦\n    return tot\n", "    return tot\n", nil)
suggest("wants to go out", def + "    x = 1\n    ¦", "print(1)\n", nil)
suggest("rest of the line", def + "    return ¦", " sum(numeri) / len(numeri)\nprint(2)\n", "sum(numeri) / len(numeri)")
suggest("no space", def + "    return¦", " sum(numeri)\n", " sum(numeri)")
suggest("opens a block", "def media(numeri):¦", "\n    return 1\n\n", "\n    return 1")
suggest("line complete", "x = 5¦", "\ny = 6\n", nil)
suggest("for", "for n in ¦", " range(10):\n    print(n)\nprint(0)\n", "range(10):\n    print(n)")
suggest("fence", "val = ¦", " 5\n```\nThis code", "5")
suggest("no end", "val = ¦", " 5", "5")
suggest("filler", def + "    ¦", "    # Your code here\n    pass\n", nil)
suggest("same as before", "a = 1\nprint(a)\n¦", "print(a)\nprint(a)\n", nil)
suggest("repeats", "a = 1\n¦", "b = 2\nc = 3\nc = 3\nc = 3\nc = 3\nc = 3\n", "b = 2\nc = 3\nc = 3")
suggest("C", "int main() {\n    int a = 1;\n    ¦\n}\n", "    printf(\"%d\", a);\n    return 0;\n}\n", "printf(\"%d\", a);\n    return 0;")
suggest("C, no bracket yet", "int f(int a) {\n    ¦", "    return a * 2;\n}\n\nint main() {\n", "return a * 2;\n}")
suggest("C if", "int f(int a) {\n    if (a > 0) {¦\n}\n", "\n        return 1;\n    }\n    return 0;\n", "\n        return 1;\n    }")
suggest("in brackets", "print(¦)", "x)\n", "x")
suggest("in brackets, a call", "tot = 3\nprint(¦)", "\"Totale:\", str(tot))\nprint(1)\n", "\"Totale:\", str(tot)")
suggest("two brackets", "for i in range(len(¦))", "numeri)):\n    print(i)\n", "numeri")
suggest("in a string", "nome = input(\"¦\")", "Come ti chiami? \")\n", "Come ti chiami? ")
suggest("quote in a string", "print('¦')", "l\\'ora')\n", "l\\'ora")
suggest("bracket in a string", "print(¦)", "\":)\", nome)\n", "\":)\", nome")
suggest("left open", "print(¦)", "[\n    1,\n])\n", nil)
suggest("nothing in brackets", "f(¦)", ")\n", nil)
suggest("semicolon", "int a = ¦;", " 5 * 2;\nint b = 3;\n", "5 * 2")
suggest("middle of a line", "print(¦a, b)", "x)\n", nil)
suggest("braces", "int main() {¦}", "\n    return 0;\n}\n", nil)
suggest("empty file", "\n¦", "import os\n", nil)
suggest("accents", "città = [\"Torino\"]\nfor c in ¦", " città:\n    print(c)\n", "città:\n    print(c)")
let long = (0..<900).map { "riga_\($0) = \($0)\n" }.joined()
let f1 = InlineFit(long + "x = ", cursor: (long as NSString).length + 4)!, f2 = InlineFit(long + "x = 1\ny", cursor: (long as NSString).length + 7)!
tries += 1
if f1.head.utf8.count > InlineFit.most || f1.head.utf8.count < 1500 || !f2.head.hasPrefix(f1.head) { off += 1; print("SUGGESTION WRONG: window \(f1.head.utf8.count)") }
print("suggestions: \(tries) cases, \(off) wrong")
exit(bad == 0 && wrong == 0 && off == 0 ? 0 : 1)
