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
exit(bad == 0 ? 0 : 1)
