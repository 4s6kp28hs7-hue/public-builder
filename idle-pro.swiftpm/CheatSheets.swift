import Foundation

// The cheat sheets, without their views (CheatSheet.swift). The texts are in CheatSheetText.swift, made by
// tools/cheatsheets/build.py from one .txt for each language. Only Foundation here: tools/cheatsheets/test.swift
// checks this file on Linux.

// MARK: - Model

struct CSPart: Identifiable {
    let title: String
    let items: [String]          // an item that starts with "¶" is a piece of code, on more lines
    var spacing: CGFloat = 9
    var footnote: String? = nil
    var id: String { title }
}

struct CSGroup: Identifiable {
    let color: UInt32
    let parts: [CSPart]
    var id: String { parts.first?.title ?? "" }
}

struct CSTable {
    struct Row { let label: String; let cells: [String] }      // "¶" = new line inside a cell
    let title: String
    let first: String            // title of the column of the labels
    let columns: [String]
    let colors: [UInt32]
    let rows: [Row]
}

struct CheatSheet: Identifiable {
    let id: String
    let name: String
    let note: String
    let groups: [CSGroup]
    let table: CSTable?
    var footer: String? = nil
}

struct CSResult {
    var groups: [CSGroup]
    var rows: [Int]
    var count: Int
}

// MARK: - The sheets

enum CheatLibrary {
    struct Entry: Identifiable {
        let id: String
        let name: String
        let languages: [String]      // FileTypes.languageID of the files it is for
    }

    static let entries: [Entry] = [
        Entry(id: "c", name: "C", languages: ["c"]),
        Entry(id: "csharp", name: "C#", languages: ["csharp"]),
        Entry(id: "cpp", name: "C++", languages: ["cpp"]),
        Entry(id: "css", name: "CSS", languages: ["css", "scss", "sass", "less"]),
        Entry(id: "go", name: "Go", languages: ["go", "go.mod"]),
        Entry(id: "html", name: "HTML", languages: ["html", "vue", "svelte", "astro"]),
        Entry(id: "java", name: "Java", languages: ["java"]),
        Entry(id: "javascript", name: "JavaScript", languages: ["javascript", "javascriptreact"]),
        Entry(id: "kotlin", name: "Kotlin", languages: ["kotlin"]),
        Entry(id: "lua", name: "Lua", languages: ["lua"]),
        Entry(id: "perl", name: "Perl", languages: ["perl"]),
        Entry(id: "php", name: "PHP", languages: ["php"]),
        Entry(id: "python", name: "Python", languages: ["python", "ipynb"]),
        Entry(id: "r", name: "R", languages: ["r"]),
        Entry(id: "ruby", name: "Ruby", languages: ["ruby"]),
        Entry(id: "rust", name: "Rust", languages: ["rust"]),
        Entry(id: "sql", name: "SQL", languages: ["sql"]),
        Entry(id: "swift", name: "Swift", languages: ["swift"]),
        Entry(id: "typescript", name: "TypeScript", languages: ["typescript", "typescriptreact"]),
        Entry(id: "zig", name: "Zig", languages: ["zig"]),
        Entry(id: "politecnico", name: "Python (Politecnico)", languages: ["python", "ipynb"])
    ]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: CheatSheet] = [:]

    static func sheet(_ id: String) -> CheatSheet {
        lock.lock()
        defer { lock.unlock() }
        if let s = cache[id] { return s }
        let s = id == "politecnico" ? CheatData.sheet : parse(id, CheatSheetText.text(id))
        cache[id] = s
        return s
    }

    // The sheet to show for a file: the one already chosen if it is for the same language
    static func id(forLanguage language: String, current: String) -> String {
        let fits = entries.filter { $0.languages.contains(language) }.map(\.id)
        if fits.isEmpty || fits.contains(current) { return current }
        return fits[0]
    }

    // The colors of the blocks, in order (the ones of the first sheet)
    static let palette: [UInt32] = [
        0x606060, 0x0000C8, 0x8F6030, 0x3390BF, 0x94BF00, 0x8E0032, 0xBF5F00, 0x00605C, 0x7A3FA0, 0x00B800, 0xC5BC2E, 0x6E6A1E
    ]
    static let tablePalette: [UInt32] = [0x94BF00, 0x8E0032, 0x3390BF, 0x00605C, 0xBF5F00]

    // The format is described in tools/cheatsheets/build.py
    static func parse(_ id: String, _ text: String) -> CheatSheet {
        var name = id, note = ""
        var groups: [CSGroup] = []
        var parts: [CSPart] = []
        var title: String?
        var items: [String] = []
        var code: [String] = []
        var foot: String?
        var tableTitle: String?, first = "", columns: [String] = [], rows: [CSTable.Row] = []

        func endCode() {
            if !code.isEmpty { items.append("¶" + code.joined(separator: "\n")) }
            code = []
        }
        func endPart() {
            endCode()
            if let t = title { parts.append(CSPart(title: t, items: items, footnote: foot)) }
            title = nil; items = []; foot = nil
        }
        func endGroup() {
            endPart()
            if !parts.isEmpty { groups.append(CSGroup(color: palette[groups.count % palette.count], parts: parts)) }
            parts = []
        }
        func cells(_ s: Substring) -> [String] {
            s.split(separator: "¦", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("|") { code.append(String(line.dropFirst())); continue }
            if line == "--" { endCode(); continue }
            if line.hasPrefix("= ") {
                let p = line.dropFirst(2).components(separatedBy: " | ")
                name = p[0]
                note = p.count > 1 ? p[1] : ""
            } else if line.hasPrefix("@ ") {
                endGroup()
                title = String(line.dropFirst(2))
            } else if line.hasPrefix("# ") {
                endPart()
                title = String(line.dropFirst(2))
            } else if line.hasPrefix("^ ") {
                foot = String(line.dropFirst(2))
            } else if line.hasPrefix("%: ") {
                let c = cells(line.dropFirst(3))
                first = c[0]
                columns = Array(c.dropFirst())
            } else if line.hasPrefix("%- ") {
                let c = cells(line.dropFirst(3))
                // a cell is code, unless it starts with ~ (text)
                rows.append(CSTable.Row(label: c[0], cells: c.dropFirst().map { $0.isEmpty || $0.hasPrefix("~") ? $0 : "`" + $0 + "`" }))
            } else if line.hasPrefix("% ") {
                endGroup()
                tableTitle = String(line.dropFirst(2))
            } else if !line.isEmpty {
                endCode()
                items.append(String(line))
            }
        }
        endGroup()
        let table = tableTitle.map {
            CSTable(title: $0, first: first, columns: columns,
                    colors: columns.indices.map { tablePalette[$0 % tablePalette.count] }, rows: rows)
        }
        return CheatSheet(id: id, name: name, note: note, groups: groups, table: table)
    }
}

// MARK: - Text and search

// Mini markup: `code`  ~italic~  @bold@   (¶ = new line inside a table cell, or a piece of code at the start;
// ˋ = a backtick inside code)
enum Markup {
    // The same text without markup symbols (used for searching and for the suggestions)
    static func plain(_ s: String) -> String {
        if s.hasPrefix("¶") { return String(s.dropFirst()).replacingOccurrences(of: "ˋ", with: "`") }
        var out = ""
        var inCode = false
        for ch in s {
            if ch == "`" { inCode.toggle() }
            else if !inCode && (ch == "~" || ch == "@") { continue }
            else if ch == "¶" { out.append(" ") }
            else if ch == "ˋ" { out.append("`") }
            else { out.append(ch) }
        }
        return out
    }
}

enum CSSearch {
    static func terms(_ q: String) -> [String] {
        q.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    // All words must be present (in any order)
    static func matches(_ s: String, _ terms: [String]) -> Bool {
        terms.allSatisfy { s.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

extension CheatSheet {
    // Keeps only what matches ALL the search words. Empty search = everything.
    func filtered(_ terms: [String]) -> CSResult {
        let all = table?.rows ?? []
        if terms.isEmpty { return CSResult(groups: groups, rows: Array(all.indices), count: 0) }
        var out: [CSGroup] = []
        var count = 0
        for g in groups {
            var parts: [CSPart] = []
            for p in g.parts {
                let title = Markup.plain(p.title)
                let items = p.items.filter { CSSearch.matches(title + " " + Markup.plain($0), terms) }
                if items.isEmpty { continue }
                count += items.count
                let keepNote = items.contains { $0.contains("ᵃ") }
                parts.append(CSPart(title: p.title, items: items, spacing: p.spacing,
                                    footnote: keepNote ? p.footnote : nil))
            }
            if !parts.isEmpty { out.append(CSGroup(color: g.color, parts: parts)) }
        }
        var rows: [Int] = []
        for i in all.indices {
            var text = Markup.plain(all[i].label)
            for (c, cell) in all[i].cells.enumerated() where !cell.isEmpty {
                text += " " + (table?.columns[c] ?? "") + " " + Markup.plain(cell)
            }
            if CSSearch.matches(text, terms) { rows.append(i) }
        }
        count += rows.count
        return CSResult(groups: out, rows: rows, count: count)
    }
}
