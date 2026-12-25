// Checks CheatSheets.swift with the real texts, on Linux:
//   cd tools/cheatsheets && A=../../idle-pro.swiftpm; swiftc -o t $A/CheatSheets.swift $A/CheatSheetText.swift $A/CheatSheetPolitecnico.swift main.swift && ./t
import Foundation

var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("✗", what) } }

for e in CheatLibrary.entries {
    let s = CheatLibrary.sheet(e.id)
    let parts = s.groups.flatMap(\.parts)
    let items = parts.flatMap(\.items)
    check(s.name == e.name, "\(e.id): name \(s.name)")
    check(s.groups.count >= 9, "\(e.id): \(s.groups.count) blocks")
    check(Set(s.groups.map(\.id)).count == s.groups.count, "\(e.id): two blocks with the same title")
    for g in s.groups { check(Set(g.parts.map(\.id)).count == g.parts.count, "\(e.id): two parts with the same title in \(g.id)") }
    // a part without items is only the title of the block, over the other parts
    for g in s.groups { check(g.parts.dropFirst(g.parts.count > 1 ? 1 : 0).allSatisfy { !$0.items.isEmpty }, "\(e.id): \(g.id) has an empty part") }
    for i in items where !i.hasPrefix("¶") {
        check(!Markup.plain(i).isEmpty, "\(e.id): empty item")
        check(!i.hasPrefix("|") && !i.hasPrefix("!") && !i.hasPrefix("%") && i != "--", "\(e.id): \(i)")
    }
    if let t = s.table {
        check(t.rows.allSatisfy { $0.cells.count == t.columns.count } && t.colors.count >= t.columns.count, "\(e.id): table")
        check(t.rows.count >= 8, "\(e.id): \(t.rows.count) rows")
    } else { check(false, "\(e.id): no table") }
    let code = items.filter { $0.hasPrefix("¶") }.count
    print(e.name, "·", s.groups.count, "blocks ·", items.count - code, "items ·", code, "examples ·", s.table?.rows.count ?? 0, "rows")
}
let py = CheatLibrary.sheet("python")
check(py.filtered([]).groups.count == py.groups.count, "empty search")
let r = py.filtered(["sort", "list"])
check(r.count > 0 && r.groups.count < py.groups.count, "search")
check(py.filtered(["zzzz"]).count == 0, "search without results")
check(py.filtered(["@property"]).count > 0, "@ inside code")
check(Markup.plain("`a@b` ~x~ @y@ `ˋz`") == "a@b x y `z", "plain")
check(CheatLibrary.id(forLanguage: "python", current: "politecnico") == "politecnico", "the one chosen stays")
check(CheatLibrary.id(forLanguage: "python", current: "go") == "python", "python")
check(CheatLibrary.id(forLanguage: "markdown", current: "go") == "go", "a language without a sheet")
print(bad == 0 ? "ok" : "\(bad) problems")
exit(bad == 0 ? 0 : 1)
