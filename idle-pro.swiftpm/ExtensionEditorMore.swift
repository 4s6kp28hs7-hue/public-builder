import SwiftUI
import UIKit

// MARK: - Extensions, phase 5.1 (build B): a more precise editor
//
// • idle.editor.edit([{line, col, endLine, endCol, text}], file?): several changes in one step (one Undo);
// • selections: getSelections() (also the extra cursors), setSelection({line, col, endLine, endCol});
// • setHighlights(file, ranges): text tinted behind the characters;
// • providers: document symbols (Outline, Go to Symbol in Editor), definition (Go to Definition), CodeLens
//   (links at the end of the lines). Symbols and CodeLens are asked for the open file after every change (0.4 s).

extension ExtensionHost {

    // MARK: Calls

    func editorCall(_ ext: String, _ m: String, _ a: [Any]) -> (handled: Bool, value: Any?) {
        func s(_ i: Int) -> String { i < a.count ? (a[i] as? String ?? (a[i] as? NSNumber)?.stringValue ?? "") : "" }
        switch m {
        case "edit":
            return (true, edit(ext, file: s(0), a.count > 1 ? a[1] as? [Any] ?? [] : []))
        case "getSelections":
            return (true, selections())
        case "setSelection":
            return (true, setSelection(a.first as? [String: Any] ?? [:]))
        case "setHighlights":
            guard let file = ExtensionHost.insideFolder(s(0)), !file.isEmpty else {
                return (true, ExtFail(message: "setHighlights: \(s(0)) is outside the open folder."))
            }
            setHighlights(ext, file: file, a.count > 1 ? a[1] as? [Any] ?? [] : [])
            return (true, nil)
        case "refreshProviders":
            scheduleDocumentProviders(delay: 0.05)
            return (true, nil)
        default:
            return testsCall(ext, m, a)
        }
    }

    private struct RangeEdit {
        var range: NSRange
        var text: String
    }

    private static func num(_ d: [String: Any], _ k: String, _ fallback: Int) -> Int {
        (d[k] as? NSNumber)?.intValue ?? Int(d[k] as? String ?? "") ?? fallback
    }

    // the changes as ranges of the text, from the last to the first (so the offsets stay right); nil = a bad range
    private func ranges(_ list: [Any], in ns: NSString) -> (edits: [RangeEdit], fail: ExtFail?) {
        let starts = TextPos.lineStarts(ns)
        var out: [RangeEdit] = []
        for case let d as [String: Any] in list.prefix(5000) {
            let line = ExtensionHost.num(d, "line", 1), col = ExtensionHost.num(d, "col", 1)
            let endLine = ExtensionHost.num(d, "endLine", line), endCol = ExtensionHost.num(d, "endCol", col)
            guard let r = TextPos.range(starts, ns.length, line: line, col: col, endLine: endLine, endCol: endCol) else {
                return ([], ExtFail(message: "edit: the range \(line):\(col)–\(endLine):\(endCol) isn't in the text (\(starts.count) lines)."))
            }
            out.append(RangeEdit(range: r, text: d["text"] as? String ?? ""))
        }
        out.sort { $0.range.location > $1.range.location }
        for i in out.indices.dropFirst() where NSMaxRange(out[i].range) > out[i - 1].range.location {
            return ([], ExtFail(message: "edit: two changes overlap."))
        }
        return (out, nil)
    }

    private func edit(_ ext: String, file raw: String, _ list: [Any]) -> Any {
        guard let ws = ws else { return ExtFail(message: "No folder.") }
        guard !list.isEmpty else { return true }
        let active = ws.activeName
        let file: String
        if raw.isEmpty || raw == "undefined" {
            guard let f = active else { return ExtFail(message: "edit: no file is open.") }
            file = f
        } else {
            guard let p = ExtensionHost.insideFolder(raw), !p.isEmpty else { return ExtFail(message: "edit: \(raw) is outside the open folder.") }
            file = p
        }
        // the open file: through the text view, in one step of Undo, keeping the cursor
        if file == active {
            let done: Any? = MainActor.assumeIsolated { () -> Any? in
                guard let tv = editor?.textView as? CodeTextView else { return nil }
                let ns = tv.textStorage.string as NSString
                let r = ranges(list, in: ns)
                if let f = r.fail { return f }
                tv.undoManager?.beginUndoGrouping()
                for e in r.edits {
                    guard let a = tv.position(from: tv.beginningOfDocument, offset: e.range.location),
                          let b = tv.position(from: a, offset: e.range.length),
                          let tr = tv.textRange(from: a, to: b) else { continue }
                    tv.replace(tr, withText: e.text)
                }
                tv.undoManager?.endUndoGrouping()
                return true
            }
            if let d = done { return d }
        }
        // another file: only with files.write, and only if its text is in memory
        guard has(ext, "files.write") else { return ExtensionHost.needWrite("edit (of a file that isn't the open one)") }
        guard Workspace.isText(file) else { return ExtFail(message: "edit: \(file) isn't a text file.") }
        guard let text = ws.cachedText(file) else {
            return ExtFail(message: "edit: \(file) isn't loaded: open it first (idle.editor.open) or use idle.workspace.writeFile.")
        }
        let r = ranges(list, in: text as NSString)
        if let f = r.fail { return f }
        let m = NSMutableString(string: text)
        for e in r.edits { m.replaceCharacters(in: e.range, with: e.text) }
        ws.agentWrite(file, m as String)
        return true
    }

    private func selections() -> Any {
        MainActor.assumeIsolated { () -> Any in
            guard let tv = editor?.textView as? CodeTextView else { return [Any]() }
            let ns = tv.textStorage.string as NSString
            let starts = TextPos.lineStarts(ns)
            return ([tv.selectedRange] + tv.extraSelections).map { r -> [String: Any] in
                let a = TextPos.position(starts, min(r.location, ns.length))
                let b = TextPos.position(starts, min(NSMaxRange(r), ns.length))
                let text = NSMaxRange(r) <= ns.length ? String(ns.substring(with: r).prefix(100_000)) : ""
                return ["line": a.line, "col": a.col, "endLine": b.line, "endCol": b.col, "text": text]
            }
        }
    }

    private func setSelection(_ d: [String: Any]) -> Any {
        MainActor.assumeIsolated { () -> Any in
            guard let tv = editor?.textView as? CodeTextView else { return ExtFail(message: "setSelection: no file is open.") }
            let ns = tv.textStorage.string as NSString
            let starts = TextPos.lineStarts(ns)
            let line = ExtensionHost.num(d, "line", 1), col = ExtensionHost.num(d, "col", 1)
            guard let r = TextPos.range(starts, ns.length, line: line, col: col,
                                        endLine: ExtensionHost.num(d, "endLine", line), endCol: ExtensionHost.num(d, "endCol", col)) else {
                return ExtFail(message: "setSelection: the range isn't in the text.")
            }
            tv.extraSelections = []
            tv.selectedRange = r
            tv.scrollRangeToVisible(r)
            editor?.cursor.update(tv)
            return true
        }
    }

    // MARK: Highlights

    private func setHighlights(_ ext: String, file: String, _ list: [Any]) {
        var out: [ExtHighlight] = []
        for case let d as [String: Any] in list.prefix(2000) {
            let line = ExtensionHost.num(d, "line", 1), col = ExtensionHost.num(d, "col", 1)
            let color = (d["color"] as? String).flatMap { Hex.parse($0) } ?? 0xFFD33D
            let alpha = (d["alpha"] as? NSNumber)?.doubleValue ?? 0.3
            out.append(ExtHighlight(line: line, col: col, endLine: ExtensionHost.num(d, "endLine", line),
                                    endCol: ExtensionHost.num(d, "endCol", col + 1), color: color,
                                    alpha: max(0.05, min(1, alpha))))
        }
        var mine = highlights[ext] ?? [:]
        if mine[file] == out || (mine[file] == nil && out.isEmpty) { return }
        mine[file] = out.isEmpty ? nil : out
        highlights[ext] = mine.isEmpty ? nil : mine
    }

    func highlights(for file: String) -> [ExtHighlight] {
        highlights.values.flatMap { $0[file] ?? [] }
    }

    func lenses(for file: String) -> [Int: [ExtLens]] { lenses[file] ?? [:] }

    // MARK: Symbols and CodeLens of the open file

    func scheduleDocumentProviders(delay: Double = 0.4) {
        documentWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.askDocumentProviders() }
        documentWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func askDocumentProviders() {
        guard let ws = ws, let file = ws.activeName, Workspace.isText(file) else { return }
        documentGeneration += 1
        let gen = documentGeneration
        let text = ws.content(of: file)
        let args: [String: Any] = ["file": file, "text": text, "language": SyntaxLanguage.of(file).rawValue]

        let symbolProviders = providers("symbols", for: file)
        if symbolProviders.isEmpty {
            if extSymbols[file] != nil { extSymbols[file] = nil }
        } else {
            var all: [OutlineSymbol] = []
            var left = symbolProviders.count
            for p in symbolProviders {
                ask(p, args, timeout: 3) { [weak self] v in
                    var out: [OutlineSymbol] = []
                    ExtensionHost.parseSymbols(v as? [Any] ?? [], depth: 0, into: &out)
                    all += out
                    left -= 1
                    guard left == 0, let self = self, gen == self.documentGeneration else { return }
                    let sorted = all
                    if self.extSymbols[file] != sorted { self.extSymbols[file] = sorted }
                }
            }
        }

        let lensProviders = providers("codelens", for: file)
        if lensProviders.isEmpty {
            if lenses[file] != nil { lenses[file] = nil }
        } else {
            var map: [Int: [ExtLens]] = [:]
            var left = lensProviders.count
            for p in lensProviders {
                ask(p, args, timeout: 3) { [weak self] v in
                    for case let d as [String: Any] in (v as? [Any] ?? []).prefix(500) {
                        let line = ExtensionHost.num(d, "line", 0)
                        let title = d["title"] as? String ?? ""
                        guard line > 0, !title.isEmpty else { continue }
                        map[line, default: []].append(ExtLens(title: title, command: d["command"] as? String ?? "",
                                                              args: (d["args"] as? [Any] ?? []).map { "\($0)" }, ext: p.ext))
                    }
                    left -= 1
                    guard left == 0, let self = self, gen == self.documentGeneration else { return }
                    let final = map
                    if self.lenses[file] != final { self.lenses[file] = final.isEmpty ? nil : final }
                }
            }
        }
    }

    // [{name, kind, line, detail, children}] → the flat list of the Outline (indent = depth)
    static func parseSymbols(_ list: [Any], depth: Int, into out: inout [OutlineSymbol]) {
        guard depth < 8 else { return }
        for case let d as [String: Any] in list.prefix(3000) {
            guard out.count < 3000 else { return }
            let name = String((d["name"] as? String ?? d["label"] as? String ?? "").prefix(200))
            let line = num(d, "line", 0)
            guard !name.isEmpty, line > 0 else { continue }
            let kind = (d["kind"] as? String ?? "function").lowercased()
            out.append(OutlineSymbol(name: name, line: line,
                                     isClass: ["class", "struct", "interface", "enum", "namespace", "module"].contains(kind),
                                     indent: depth, kind: kind, detail: String((d["detail"] as? String ?? "").prefix(100))))
            parseSymbols(d["children"] as? [Any] ?? [], depth: depth + 1, into: &out)
        }
    }

    // MARK: Go to Definition

    // asks the definition providers; without one (or without an answer): the def / class of that name in Python
    func goToDefinition(file: String, word: String, line: Int, col: Int, lineText: String) {
        guard !word.isEmpty else { notify("Put the cursor on a name to go to its definition."); return }
        let list = providers("definition", for: file)
        let fallback = { [weak self] in self?.builtInDefinition(file: file, word: word) }
        guard !list.isEmpty else { fallback(); return }
        let args: [String: Any] = ["file": file, "word": word, "line": line, "col": col, "lineText": lineText,
                                   "language": SyntaxLanguage.of(file).rawValue]
        var found: (String, Int)?
        var left = list.count
        for p in list {
            ask(p, args, timeout: 3) { [weak self] v in
                if found == nil {
                    let d = (v as? [String: Any]) ?? ((v as? [Any])?.first as? [String: Any])
                    if let d = d {
                        let f = (d["file"] as? String).flatMap { ExtensionHost.insideFolder($0) } ?? file
                        let l = ExtensionHost.num(d, "line", 0)
                        if l > 0, !f.isEmpty { found = (f, l) }
                    }
                }
                left -= 1
                guard left == 0, let self = self else { return }
                if let (f, l) = found { self.openFile?(f, l) } else { fallback() }
            }
        }
    }

    private func builtInDefinition(file: String, word: String) {
        guard let ws = ws else { return }
        var candidates = [file]
        candidates += ws.names.filter { $0 != file && Workspace.isPython($0) }
        for f in candidates where Workspace.isPython(f) {
            guard let text = f == file ? ws.content(of: f) : ws.cachedText(f) else { continue }
            if let s = OutlineSymbol.parse(text).first(where: { $0.name == word }) {
                openFile?(f, s.line)
                return
            }
        }
        notify("No definition found for “\(word)”.")
    }
}
