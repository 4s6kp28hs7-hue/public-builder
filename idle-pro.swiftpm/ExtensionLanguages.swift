import SwiftUI

// MARK: - Extensions in the editor (phase 5, step 4): idle.languages
//
// • diagnostics: a collection of problems per file (line, column, message, error / warning / info, Quick Fixes)
//   → PROBLEMS, the counters of the status bar, the notes at the end of the lines (with the "Problems at the end
//   of the line" switch, like the linter of Python);
// • Quick Fix: a fix replaces a line, or runs a command of the extension (PROBLEMS lightbulb, "Quick Fix…" ⌘.);
// • completion: the suggestions of the extension join the ones of Python in the popup (also in other languages);
// • hover: "Show Hover" (⌘K ⌘I) shows what the extension says about the word at the cursor;
// • formatter: "Format Document" (⇧⌥F) uses the extension's one for its languages.
// The app asks a provider with {t: "provide"} and waits for "provided" (a moment: then it goes on without it).

struct ExtFix: Equatable {
    var title: String
    var line: Int            // > 0 with text: the new text of that line
    var text: String?
    var command: String      // or a command of the extension (with its args)
    var args: [String]
}

struct ExtDiagnostic: Identifiable, Equatable {
    let id = UUID()
    var line: Int
    var col: Int
    var message: String
    var severity: String     // "error", "warning", "info"
    var source: String
    var fixes: [ExtFix]

    static func == (a: ExtDiagnostic, b: ExtDiagnostic) -> Bool {
        a.line == b.line && a.col == b.col && a.message == b.message && a.severity == b.severity && a.source == b.source && a.fixes == b.fixes
    }
}

struct ExtProvider: Identifiable {
    let id: String           // ext + ":" + provider id
    let ext: String
    let kind: String         // "completion", "hover", "format"
    let languages: [String]  // "python", "javascript", "md" (an extension of file), "*"
}

struct ExtHover: Identifiable, Equatable {
    let id = UUID()
    let word: String
    let text: String
    let source: String
}

extension ExtensionHost {

    // MARK: Languages

    static func matches(_ languages: [String], _ file: String) -> Bool {
        let lang = SyntaxLanguage.of(file).rawValue
        let ext = Workspace.ext(file)
        return languages.contains { $0 == "*" || $0 == lang || $0 == ext }
    }

    func providers(_ kind: String, for file: String) -> [ExtProvider] {
        providerList.filter { $0.kind == kind && ExtensionHost.matches($0.languages, file) && isRunning($0.ext) }
    }

    func hasCompletionProvider(for file: String) -> Bool { !providers("completion", for: file).isEmpty }

    // MARK: Asking a provider (with a time limit)

    func ask(_ p: ExtProvider, _ args: [String: Any], timeout: Double, done: @escaping (Any?) -> Void) {
        provideCounter += 1
        let rid = provideCounter
        provideWaiting[rid] = done
        engine.send(p.ext, ["t": "provide", "rid": rid, "provider": p.id, "args": args])
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            if let f = self?.provideWaiting.removeValue(forKey: rid) { f(nil) }
        }
    }

    func provided(_ rid: Int, _ value: Any?) {
        provideWaiting.removeValue(forKey: rid)?(value)
    }

    // MARK: Completion

    // what every extension suggests for the word at the cursor (together, when all answered or after 1.5 s)
    func completions(file: String, line: Int, col: Int, prefix: String, lineText: String,
                     done: @escaping ([Suggestion]) -> Void) {
        let list = providers("completion", for: file)
        guard !list.isEmpty else { done([]); return }
        var out: [Suggestion] = []
        var left = list.count
        let args: [String: Any] = ["file": file, "line": line, "col": col, "prefix": prefix, "lineText": lineText,
                                   "language": SyntaxLanguage.of(file).rawValue]
        for p in list {
            let source = manifest(p.ext)?.name ?? p.ext
            ask(p, args, timeout: 1.5) { v in
                for case let d as [String: Any] in (v as? [Any] ?? []).prefix(200) {
                    let label = (d["label"] as? String) ?? (d["name"] as? String) ?? ""
                    guard !label.isEmpty else { continue }
                    let kind: Suggestion.Kind
                    switch d["kind"] as? String {
                    case "function": kind = .function
                    case "method": kind = .method
                    case "keyword": kind = .keyword
                    case "module": kind = .module
                    default: kind = .variable
                    }
                    var s = Suggestion(name: label, kind: kind, badge: source,
                                       signature: d["detail"] as? String, doc: d["documentation"] as? String)
                    s.insertText = d["insertText"] as? String
                    out.append(s)
                }
                left -= 1
                if left == 0 { done(out) }
            }
        }
    }

    // MARK: Hover

    func showHover(file: String, word: String, line: Int, col: Int, lineText: String) {
        let list = providers("hover", for: file)
        guard !list.isEmpty else {
            notify(word.isEmpty ? "No extension shows information here." : "No extension has information about “\(word)”.")
            return
        }
        let args: [String: Any] = ["file": file, "word": word, "line": line, "col": col, "lineText": lineText,
                                   "language": SyntaxLanguage.of(file).rawValue]
        var texts: [String] = []
        var left = list.count
        for p in list {
            ask(p, args, timeout: 3) { [weak self] v in
                if let t = v as? String, !t.isEmpty { texts.append(String(t.prefix(5000))) }
                left -= 1
                guard left == 0, let self = self else { return }
                if texts.isEmpty {
                    self.notify("No extension has information about “\(word)”.")
                } else {
                    self.hover = ExtHover(word: word, text: texts.joined(separator: "\n\n"),
                                          source: list.compactMap { self.manifest($0.ext)?.name }.joined(separator: ", "))
                }
            }
        }
    }

    // MARK: Formatter

    func hasFormatter(for file: String) -> Bool { !providers("format", for: file).isEmpty }

    func format(file: String, text: String, done: @escaping (String?, String) -> Void) {
        guard let p = providers("format", for: file).first else { done(nil, "No formatter for this file."); return }
        let source = manifest(p.ext)?.name ?? p.ext
        ask(p, ["file": file, "text": text, "language": SyntaxLanguage.of(file).rawValue, "tabSize": 4], timeout: 10) { v in
            if let t = v as? String { done(t, "Formatted with \(source).") }
            else { done(nil, "\(source) didn't format the file (no answer, or an error: see its page).") }
        }
    }

    // MARK: Diagnostics

    func setDiagnostics(_ ext: String, collection: String, file: String, _ list: [Any]) {
        let key = ext + ":" + collection
        let source = collection.isEmpty ? (manifest(ext)?.name ?? ext) : collection
        var out: [ExtDiagnostic] = []
        for case let d as [String: Any] in list.prefix(2000) {
            let line = max(1, (d["line"] as? NSNumber)?.intValue ?? 1)
            var fixes: [ExtFix] = []
            for case let f as [String: Any] in (d["fixes"] as? [Any] ?? []).prefix(10) {
                let title = String((f["title"] as? String ?? "").prefix(120))
                guard !title.isEmpty else { continue }
                fixes.append(ExtFix(title: title, line: (f["line"] as? NSNumber)?.intValue ?? line,
                                    text: f["text"] as? String, command: f["command"] as? String ?? "",
                                    args: (f["args"] as? [Any] ?? []).map { "\($0)" }))
            }
            let sev = d["severity"] as? String ?? "error"
            out.append(ExtDiagnostic(line: line, col: max(1, (d["col"] as? NSNumber)?.intValue ?? 1),
                                     message: String((d["message"] as? String ?? "").prefix(1000)),
                                     severity: ["error", "warning", "info"].contains(sev) ? sev : "error",
                                     source: String((d["source"] as? String ?? source).prefix(60)), fixes: fixes))
        }
        var files = diagnostics[key] ?? [:]
        if files[file] == out || (files[file] == nil && out.isEmpty) { return }
        files[file] = out.isEmpty ? nil : out
        diagnostics[key] = files.isEmpty ? nil : files
    }

    func clearDiagnostics(_ ext: String, collection: String?, file: String?) {
        for key in diagnostics.keys where key.hasPrefix(ext + ":") && (collection == nil || key == ext + ":" + collection!) {
            if let f = file { diagnostics[key]?[f] = nil } else { diagnostics[key] = nil }
        }
    }

    // every problem of the extensions for a file
    func diagnostics(for file: String) -> [ExtDiagnostic] {
        diagnostics.values.flatMap { $0[file] ?? [] }.sorted { $0.line < $1.line }
    }

    var diagnosticFiles: [String] {
        Array(Set(diagnostics.values.flatMap { $0.keys })).sorted()
    }

    var diagnosticErrors: Int { diagnostics.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.filter { $0.severity == "error" }.count } } }
    var diagnosticWarnings: Int { diagnostics.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.filter { $0.severity != "error" }.count } } }

    // at the end of the lines (like the linter): red, yellow, blue
    func diagnosticNotes(_ file: String) -> [Int: InlineNote] {
        var out: [Int: InlineNote] = [:]
        for d in diagnostics(for: file) where out[d.line] == nil || d.severity == "error" {
            out[d.line] = InlineNote(text: "● " + d.message,
                                     color: d.severity == "error" ? 0xF14C4C : (d.severity == "warning" ? 0xCCA700 : 0x3794FF))
        }
        return out
    }

    // MARK: Quick Fix

    func fixes(file: String, line: Int) -> [ExtFix] {
        diagnostics(for: file).filter { $0.line == line }.flatMap(\.fixes)
    }

    func apply(_ fix: ExtFix, file: String) {
        if let t = fix.text, fix.line > 0, let ws = ws {
            var lines = ws.content(of: file).components(separatedBy: "\n")
            guard fix.line <= lines.count else { notify("The line \(fix.line) isn't there any more."); return }
            lines[fix.line - 1] = t
            ws.agentWrite(file, lines.joined(separator: "\n"))
        }
        if !fix.command.isEmpty { run(command: fix.command, args: fix.args.isEmpty ? [file] : fix.args) }
    }

    // a menu (the quick pick) with the fixes of a line
    func showFixes(file: String, line: Int) {
        let list = fixes(file: file, line: line)
        guard !list.isEmpty else { notify("No Quick Fix on line \(line)."); return }
        quickPick = ExtQuickPick(placeholder: "Quick Fix (line \(line))", items: list.map(\.title)) { [weak self] i in
            guard let i = i, list.indices.contains(i) else { return }
            self?.apply(list[i], file: file)
        }
    }

    // what an extension left: providers and diagnostics
    func cleanUpLanguages(_ ext: String) {
        if providerList.contains(where: { $0.ext == ext }) { providerList.removeAll { $0.ext == ext } }
        clearDiagnostics(ext, collection: nil, file: nil)
    }
}

// MARK: - The hover card (over the editor, at the top)

struct ExtHoverCard: View {
    let hover: ExtHover
    let onClose: () -> Void

    private var hoverText: some View {
        Text((try? AttributedString(markdown: hover.text,
                                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(hover.text))
            .font(.system(size: 13)).foregroundStyle(VS.fg)
            .copyMenu { hover.text }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(hover.word).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(VS.fg)
                Spacer(minLength: 8)
                Text(hover.source).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                ActionButton(icon: .close, help: "Close", agentID: "hover.close") { onClose() }
            }
            // as tall as the text, up to 220 pt (then it scrolls)
            ViewThatFits(in: .vertical) {
                hoverText
                ScrollView { hoverText }
            }
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(width: 460)
        .background(VS.widget, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.4), radius: 12, y: 4)
    }
}
