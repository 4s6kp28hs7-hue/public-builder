import SwiftUI
import UIKit
import Combine

// MARK: - Jupyter notebooks (.ipynb), like the notebook editor of VS Code.
// A notebook is a list of cells: code cells run in Python and show their output under them
// (text, the value of the last line, matplotlib figures, errors); markdown cells are text with titles.
// Every notebook has its own variables (its "kernel"): a cell sees what the cells before it made.

struct NotebookCellResult: Decodable {
    let text: String
    let result: String?
    let images: [String]
    let error: String?
    let ename: String
    let line: Int
}

extension Notification.Name {
    static let notebookKernelRestarted = Notification.Name("idle.notebookKernelRestarted")
    static let notebookRunAll = Notification.Name("idle.notebookRunAll")
}

enum NBOutput: Equatable {
    case stream(String)
    case result(String)
    case image(String)               // PNG in base64
    case error(String, String)       // name, text
}

struct NBCell: Identifiable, Equatable {
    var id = String(UUID().uuidString.prefix(8)).lowercased()
    var markdown = false
    var source = ""
    var outputs: [NBOutput] = []
    var count: Int?
    var file: NBCellFile?            // as it was in the file (nil: a cell made here)

    // new outputs (or none): the ones of the file aren't written back any more
    mutating func setOutputs(_ o: [NBOutput]) {
        outputs = o
        guard var j = file?.json else { return }
        j["outputs"] = nil
        file = NBCellFile(json: j, outputs: o)
    }
}

// A cell as another program wrote it: what the app doesn't show (tags, attachments, raw cells, HTML tables,
// JPEG and SVG pictures) goes back in the file when the notebook is saved
final class NBCellFile: Equatable {
    let json: [String: Any]
    let outputs: [NBOutput]          // what the app read from it: if they are still these, the original ones are written
    init(json: [String: Any], outputs: [NBOutput]) {
        self.json = json
        self.outputs = outputs
    }
    static func == (a: NBCellFile, b: NBCellFile) -> Bool { a === b }
}

// MARK: - The file

enum NotebookFile {
    static func lines(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let a = v as? [String] { return a.joined() }
        return ""
    }

    // the colors of the terminal in the tracebacks of Jupyter (\u{1B}[0;31m…)
    static func stripANSI(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
    }

    // An empty file is a new notebook. A text that isn't a notebook (broken, or of an old format) must never be
    // taken for an empty one: it would be saved over the file
    static func readable(_ text: String) -> Bool {
        if text.allSatisfy({ $0.isWhitespace }) { return true }
        guard let d = text.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return o["cells"] is [[String: Any]]
    }

    static func parse(_ text: String) -> (cells: [NBCell], meta: [String: Any]) {
        guard let d = text.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let list = o["cells"] as? [[String: Any]] else { return ([], [:]) }
        var cells: [NBCell] = []
        var ids = Set<String>()
        for c in list {
            var cell = NBCell()
            if let id = c["id"] as? String, !id.isEmpty, !ids.contains(id) { cell.id = id }
            ids.insert(cell.id)
            cell.markdown = (c["cell_type"] as? String) != "code"
            cell.source = lines(c["source"])
            cell.count = c["execution_count"] as? Int
            for out in c["outputs"] as? [[String: Any]] ?? [] {
                switch out["output_type"] as? String ?? "" {
                case "stream":
                    cell.outputs.append(.stream(lines(out["text"])))
                case "execute_result", "display_data":
                    let data = out["data"] as? [String: Any] ?? [:]
                    if let png = data["image/png"] {
                        cell.outputs.append(.image(lines(png).replacingOccurrences(of: "\n", with: "")))
                    } else if let t = data["text/plain"] {
                        cell.outputs.append(.result(lines(t)))
                    }
                case "error":
                    let tb = (out["traceback"] as? [String] ?? []).map(stripANSI).joined(separator: "\n")
                    let name = out["ename"] as? String ?? "Error"
                    let text = tb.isEmpty ? name + ": " + (out["evalue"] as? String ?? "") : tb
                    cell.outputs.append(.error(name, text))
                default:
                    break
                }
            }
            cell.file = NBCellFile(json: c, outputs: cell.outputs)
            cells.append(cell)
        }
        return (cells, o["metadata"] as? [String: Any] ?? [:])
    }

    // "a\nb" → ["a\n", "b"], like Jupyter writes it
    static func split(_ s: String) -> [String] {
        guard !s.isEmpty else { return [] }
        var out: [String] = []
        var cur = ""
        for ch in s {
            cur.append(ch)
            if ch == "\n" { out.append(cur); cur = "" }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    static func serialize(_ cells: [NBCell], meta: [String: Any]) -> String {
        var m = meta
        if m["kernelspec"] == nil {
            m["kernelspec"] = ["name": "python3", "display_name": "Python 3 (Pyodide)", "language": "python"]
        }
        if m["language_info"] == nil { m["language_info"] = ["name": "python"] }
        var list: [[String: Any]] = []
        for c in cells { list.append(cellJSON(c)) }
        let root: [String: Any] = ["cells": list, "metadata": m, "nbformat": 4, "nbformat_minor": 5]
        guard let d = try? JSONSerialization.data(withJSONObject: root,
                                                   options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else { return "" }
        return s + "\n"
    }

    // one cell as Jupyter writes it (built a key at a time: big mixed literals are slow to compile)
    static func cellJSON(_ c: NBCell) -> [String: Any] {
        var d: [String: Any] = [:]
        d["id"] = c.id
        let old = c.file?.json ?? [:]
        let raw = c.markdown && (old["cell_type"] as? String) == "raw"
        d["cell_type"] = raw ? "raw" : (c.markdown ? "markdown" : "code")
        d["metadata"] = old["metadata"] as? [String: Any] ?? [String: Any]()
        d["source"] = split(c.source)
        if c.markdown, let a = old["attachments"] { d["attachments"] = a }
        guard !c.markdown else { return d }
        let count: Any = c.count.map { $0 as Any } ?? NSNull()
        d["execution_count"] = count
        if let f = c.file, f.outputs == c.outputs, let same = f.json["outputs"] as? [[String: Any]] {
            d["outputs"] = same
            return d
        }
        var outs: [[String: Any]] = []
        for o in c.outputs { outs.append(outputJSON(o, count: count)) }
        d["outputs"] = outs
        return d
    }

    static func outputJSON(_ o: NBOutput, count: Any) -> [String: Any] {
        var d: [String: Any] = [:]
        switch o {
        case .stream(let t):
            d["output_type"] = "stream"
            d["name"] = "stdout"
            d["text"] = split(t)
        case .result(let t):
            d["output_type"] = "execute_result"
            d["execution_count"] = count
            d["metadata"] = [String: Any]()
            let data: [String: Any] = ["text/plain": split(t)]
            d["data"] = data
        case .image(let b):
            d["output_type"] = "display_data"
            d["metadata"] = [String: Any]()
            let data: [String: Any] = ["image/png": b, "text/plain": ["<Figure>"]]
            d["data"] = data
        case .error(let n, let t):
            let lines = t.components(separatedBy: "\n")
            d["output_type"] = "error"
            d["ename"] = n
            d["evalue"] = lines.last ?? ""
            d["traceback"] = lines
        }
        return d
    }

    static var empty: String {
        serialize([NBCell(markdown: true, source: "# My Notebook"), NBCell(source: "print(\"Hello!\")")], meta: [:])
    }
}

// MARK: - The model of an open notebook

final class WeakNotebook {
    weak var model: NotebookModel?
    init(model: NotebookModel) { self.model = model }
}

final class NotebookModel: ObservableObject {
    let name: String
    @Published var cells: [NBCell] = []
    @Published var selected: String?
    @Published var editing: Set<String> = []          // markdown cells being edited
    @Published var focus: String?                     // the cell whose editor gets the keyboard
    @Published private(set) var running: String?
    @Published private(set) var queue: [String] = []
    private var counter = 0
    private var meta: [String: Any] = [:]
    private weak var ws: Workspace?
    private weak var py: PythonRunner?
    private var saveWork: DispatchWorkItem?
    private var subs: [AnyCancellable] = []
    let unreadable: Bool                              // not a notebook the app can read: shown as it is, never written
    private let folder: String                        // of the file: another one can have the same name
    private var lastText: String                      // the file as this notebook read it or wrote it

    // the notebooks open in an editor (Claude changes and runs them there, live)
    private static var open: [String: WeakNotebook] = [:]
    static func opened(_ name: String) -> NotebookModel? { open[name]?.model }

    // The notebook of a tab. The one already open goes on (the same file in two editors, a tab drawn again): each had
    // its own cells, and the last one that saved erased the changes of the other. If the file was changed by
    // something else (Git, the AI, another device) it is read again.
    static func of(_ name: String, ws: Workspace, py: PythonRunner) -> NotebookModel {
        if let m = opened(name), m.ws === ws, m.folder == ws.rootURL.path, ws.readText(name) == m.lastText { return m }
        return NotebookModel(name: name, ws: ws, py: py)
    }

    var isBusy: Bool { running != nil || !queue.isEmpty }

    // a change asked by Claude: replace, insert or delete a cell
    func agentEdit(action: String, index: Int?, source: String, markdown: Bool) -> Bool {
        guard !unreadable else { return false }
        switch action {
        case "replace":
            guard let i = index, cells.indices.contains(i) else { return false }
            cells[i].source = source
            cells[i].markdown = markdown || (cells[i].markdown && source.isEmpty)
            cells[i].setOutputs([])
        case "insert":
            var c = NBCell()
            c.markdown = markdown
            c.source = source
            if let i = index, i >= 0, i <= cells.count { cells.insert(c, at: i) } else { cells.append(c) }
            selected = c.id
        case "delete":
            guard let i = index, cells.indices.contains(i) else { return false }
            cells.remove(at: i)
            if cells.isEmpty { cells = [NBCell()] }
        default:
            return false
        }
        changed()
        return true
    }

    deinit {
        let n = name
        DispatchQueue.main.async {
            if NotebookModel.open[n]?.model == nil { NotebookModel.open[n] = nil }
        }
    }

    init(name: String, ws: Workspace, py: PythonRunner) {
        self.name = name
        self.ws = ws
        self.py = py
        folder = ws.rootURL.path
        let text = ws.readText(name)
        lastText = text
        unreadable = !NotebookFile.readable(text)
        let parsed = NotebookFile.parse(text)
        cells = parsed.cells
        meta = parsed.meta
        counter = cells.compactMap(\.count).max() ?? 0
        if cells.isEmpty && !unreadable { cells = [NBCell()] }      // (written with the first change)
        selected = cells.first?.id
        NotebookModel.open[name] = WeakNotebook(model: self)
        NotificationCenter.default.publisher(for: .notebookKernelRestarted)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.counter = 0
                self?.running = nil
                self?.queue = []
            }
            .store(in: &subs)
        NotificationCenter.default.publisher(for: .notebookRunAll)
            .receive(on: RunLoop.main)
            .sink { [weak self] n in
                if (n.object as? String) == self?.name { self?.runAll() }
            }
            .store(in: &subs)
    }

    func index(_ id: String) -> Int? { cells.firstIndex { $0.id == id } }

    // the file is written a moment after the last change (and saved like any other file)
    func changed() {
        saveWork?.cancel()
        guard !unreadable else { return }
        // (it holds the notebook until it's written: with the tab closed at once, the last words were lost)
        let w = DispatchWorkItem { self.save() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    private func save() {
        saveWork = nil
        // changed by something else, moved, deleted, or another folder is open: this copy is old
        guard let ws = ws, ws.rootURL.path == folder, ws.readText(name) == lastText else { return }
        let text = NotebookFile.serialize(cells, meta: meta)
        guard !text.isEmpty, text != lastText else { return }
        lastText = text
        ws.setContent(name, text)
    }

    func setSource(_ id: String, _ s: String) {
        guard let i = index(id), cells[i].source != s else { return }
        cells[i].source = s
        changed()
    }

    // MARK: Cells

    func insert(markdown: Bool, after id: String?) {
        var c = NBCell()
        c.markdown = markdown
        if let id = id, let i = index(id) { cells.insert(c, at: i + 1) } else { cells.append(c) }
        selected = c.id
        focus = c.id
        if markdown { editing.insert(c.id) }
        changed()
    }

    func delete(_ id: String) {
        guard let i = index(id) else { return }
        cells.remove(at: i)
        if cells.isEmpty { cells = [NBCell()] }
        selected = cells[min(i, cells.count - 1)].id
        changed()
    }

    func move(_ id: String, by d: Int) {
        guard let i = index(id), cells.indices.contains(i + d) else { return }
        cells.swapAt(i, i + d)
        changed()
    }

    func toggleKind(_ id: String) {
        guard let i = index(id) else { return }
        cells[i].markdown.toggle()
        cells[i].setOutputs([])
        cells[i].count = nil
        if cells[i].markdown { editing.insert(id) } else { editing.remove(id) }
        changed()
    }

    func clearOutputs(_ id: String? = nil) {
        for i in cells.indices where id == nil || cells[i].id == id {
            cells[i].setOutputs([])
            if id == nil { cells[i].count = nil }
        }
        changed()
    }

    // MARK: Running

    // ⇧⏎: runs the cell and goes to the next one (a new one at the end)
    func run(_ id: String, advance: Bool) {
        guard let i = index(id) else { return }
        if advance {
            if i + 1 < cells.count {
                selected = cells[i + 1].id
                focus = cells[i + 1].markdown ? nil : cells[i + 1].id
            } else {
                insert(markdown: false, after: id)
            }
        }
        if cells[i].markdown {
            editing.remove(id)
            return
        }
        if running != nil {
            if !queue.contains(id) && running != id { queue.append(id) }
            return
        }
        start(id)
    }

    private func start(_ id: String) {
        guard let i = index(id), let ws = ws, let py = py else { return }
        let code = cells[i].source
        running = id
        cells[i].setOutputs([])
        Perf.phase = "Running a notebook cell"
        cellStart = CFAbsoluteTimeGetCurrent()
        ws.flush()
        let nb = name
        ws.loadTextFiles(forFile: nb) { [weak self, weak py] files in
            guard let py = py else { return }
            py.runCell(id: id, notebook: nb, code: code, files: files) { r in
                self?.finish(id, r)
            }
        }
    }

    private var cellStart: CFAbsoluteTime = 0

    private func finish(_ id: String, _ r: NotebookCellResult) {
        let ms = Int((CFAbsoluteTimeGetCurrent() - cellStart) * 1000)
        if ms > 1000 { Perf.note("Notebook cell ran in \(ms) ms") }
        let stopped = ["KernelRestart", "Busy", "NotReady"].contains(r.ename)
        if let i = index(id) {
            var outs: [NBOutput] = []
            if !r.text.isEmpty { outs.append(.stream(r.text)) }
            for img in r.images { outs.append(.image(img)) }
            if let v = r.result { outs.append(.result(v)) }
            if let e = r.error { outs.append(.error(r.ename, e)) }
            cells[i].setOutputs(outs)
            if !stopped {
                counter += 1
                cells[i].count = counter
            }
        }
        running = nil
        changed()
        if r.error != nil {
            queue = []                  // Run All stops at the first error, like Jupyter
        } else if !queue.isEmpty {
            start(queue.removeFirst())
        }
    }

    func runAll() { runList(cells.filter { !$0.markdown }.map(\.id)) }

    func runAbove(_ id: String) {
        guard let i = index(id) else { return }
        runList(cells[..<i].filter { !$0.markdown }.map(\.id))
    }

    func runBelow(_ id: String) {
        guard let i = index(id) else { return }
        runList(cells[i...].filter { !$0.markdown }.map(\.id))
    }

    private func runList(_ ids: [String]) {
        guard let first = ids.first else { return }
        if running != nil {
            queue.append(contentsOf: ids.filter { !queue.contains($0) })
            return
        }
        queue = Array(ids.dropFirst())
        start(first)
    }

    func restart() {
        queue = []
        // Restart frees Python from whatever holds it (a program, or the debugger paused on another file)
        if running != nil || py?.running == true { py?.stop() }
        py?.resetNotebook(name)
        counter = 0
        running = nil
    }

    func interrupt() {
        queue = []
        if running != nil { py?.stop() }
    }
}

// MARK: - The view

struct NotebookView: View {
    @ObservedObject var model: NotebookModel
    @ObservedObject var py: PythonRunner

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            VS.border.frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.cells) { c in
                            cellView(c)
                                .id(c.id)
                            if model.selected == c.id { insertBar(after: c.id, compact: true) }
                        }
                        insertBar(after: model.cells.last?.id, compact: false)
                            .padding(.top, 6)
                        Color.clear.frame(height: 200)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.selected) { _, s in
                    if let s = s { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(s, anchor: nil) } }
                }
            }
        }
        .background(VS.editor)
    }

    // MARK: Toolbar: + Code, + Markdown, Run All, Restart, Clear All Outputs… and the kernel

    // when there is no room for the names: first the kernel and the actions are left with their icon, never cut names
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbar(names: true, kernel: true)
            toolbar(names: true, kernel: false)
            toolbar(names: false, kernel: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toolbar(names: Bool, kernel: Bool) -> some View {
        HStack(spacing: 2) {
            toolButton(.add, "Code") { model.insert(markdown: false, after: model.selected) }
            toolButton(.add, "Markdown") { model.insert(markdown: true, after: model.selected) }
            VS.border.frame(width: 1, height: 16).padding(.horizontal, 4)
            if model.running != nil {
                toolButton(.debugStop, "Interrupt", named: names) { model.interrupt() }
            } else {
                toolButton(.runAll, "Run All", named: names) { model.runAll() }
            }
            toolButton(.debugRestart, "Restart", named: names) { model.restart() }
            toolButton(.clearAll, "Clear All Outputs", named: names) { model.clearOutputs() }
            Spacer(minLength: 8)
            kernelLabel(named: kernel)
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
    }

    private func toolButton(_ icon: CI, _ title: String, named: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Codicon(icon, size: 14, color: VS.fg)
                if named { Text(title).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1).fixedSize() }
            }
            .padding(.horizontal, 6).frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle())
        .help(title)
        .agentControl("notebook." + title.lowercased().replacingOccurrences(of: " ", with: "-"), title + " (notebook)", action: action)
    }

    // computer use: the cells are numbered from 1, like Claude sees them in notebook_read
    private func cellNo(_ c: NBCell) -> Int { (model.cells.firstIndex { $0.id == c.id } ?? 0) + 1 }
    // the number of the cell an insert bar comes after (0 = the bar at the top)
    private func afterNo(_ id: String?) -> Int { id.flatMap { i in model.cells.firstIndex { $0.id == i } }.map { $0 + 1 } ?? 0 }

    private func kernelLabel(named: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(kernelColor)
                .frame(width: 7, height: 7)
            if named {
                Text("Python \(PythonStore.shared.active.python) (Pyodide)")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .help(py.ready ? (model.running != nil ? "Busy" : "Idle") : "Loading Python…")
    }

    // MARK: A cell

    @ViewBuilder private func cellView(_ c: NBCell) -> some View {
        let sel = model.selected == c.id
        HStack(alignment: .top, spacing: 6) {
            gutter(c, selected: sel)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                if c.markdown && !model.editing.contains(c.id) {
                    MarkdownBlock(text: c.source)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            model.editing.insert(c.id)
                            model.focus = c.id
                        }
                        .agentControl("notebook.cell\(cellNo(c)).edit", "Edit the Markdown of cell \(cellNo(c)) (double tap)") {
                            model.editing.insert(c.id)
                            model.focus = c.id
                        }
                } else {
                    editor(c, selected: sel)
                }
                if !c.outputs.isEmpty { outputs(c) }
            }
            .overlay(alignment: .topTrailing) {
                if sel { cellToolbar(c).offset(y: -12) }
            }
        }
        .padding(.vertical, 8)
        .background(alignment: .leading) {
            if sel {
                RoundedRectangle(cornerRadius: 1).fill(VS.accent).frame(width: 3).padding(.vertical, 6)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { model.selected = c.id })
    }

    private func gutter(_ c: NBCell, selected: Bool) -> some View {
        VStack(spacing: 2) {
            if c.markdown {
                if model.editing.contains(c.id) {
                    ActionButton(icon: .check, help: "Done (⇧⏎)", agentID: "notebook.cell\(cellNo(c)).done") { model.run(c.id, advance: false) }
                }
            } else {
                let isRunning = model.running == c.id
                let queued = model.queue.contains(c.id)
                if isRunning {
                    ActionButton(icon: .debugStop, help: "Interrupt", agentID: "notebook.cell\(cellNo(c)).interrupt") { model.interrupt() }
                } else {
                    ActionButton(icon: .play, help: "Run Cell (⇧⏎)", color: queued ? VS.descFg : Color(hex: 0x89D185),
                                 agentID: "notebook.cell\(cellNo(c)).run") {
                        model.run(c.id, advance: false)
                    }
                }
                Text(countLabel(c, running: isRunning, queued: queued))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(VS.descFg)
            }
        }
        .padding(.top, 2)
    }

    private func countLabel(_ c: NBCell, running: Bool, queued: Bool) -> String {
        if running { return "[*]" }
        if queued { return "[ ]" }
        if let n = c.count { return "[\(n)]" }
        return "[ ]"
    }

    private var kernelColor: Color {
        if !py.ready { return Color(hex: 0xCCA700) }
        if model.running != nil { return Color(hex: 0x4FA3F7) }
        return Color(hex: 0x89D185)
    }

    private func editor(_ c: NBCell, selected: Bool) -> some View {
        CellEditor(text: Binding(get: { c.source }, set: { model.setSource(c.id, $0) }),
                   markdown: c.markdown,
                   focus: model.focus == c.id,
                   onFocus: {
                       model.selected = c.id
                       model.focus = c.id
                   },
                   onRun: { advance in model.run(c.id, advance: advance) })
            .agentField("notebook.cell\(cellNo(c))", "Cell \(cellNo(c)) (" + (c.markdown ? "Markdown" : "Python") + ") of the notebook",
                        text: Binding(get: { c.source }, set: { model.setSource(c.id, $0) }),
                        submit: { model.run(c.id, advance: false) },
                        focus: {
                            model.selected = c.id
                            model.focus = c.id
                        })
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4)
                .stroke(selected ? VS.accent.opacity(0.8) : VS.border, lineWidth: 1))
    }

    private func cellToolbar(_ c: NBCell) -> some View {
        HStack(spacing: 0) {
            if !c.markdown {
                ActionButton(icon: .runAbove, help: "Run Cells Above", size: 24, iconSize: 14,
                             agentID: "notebook.cell\(cellNo(c)).runAbove") { model.runAbove(c.id) }
                ActionButton(icon: .runBelow, help: "Run This Cell and Below", size: 24, iconSize: 14,
                             agentID: "notebook.cell\(cellNo(c)).runBelow") { model.runBelow(c.id) }
            }
            ActionButton(icon: c.markdown ? .code : .markdown, help: c.markdown ? "Change to Code" : "Change to Markdown",
                         size: 24, iconSize: 14, agentID: "notebook.cell\(cellNo(c)).toggleKind") { model.toggleKind(c.id) }
            ActionButton(icon: .arrowUp, help: "Move Cell Up", size: 24, iconSize: 14,
                         agentID: "notebook.cell\(cellNo(c)).moveUp") { model.move(c.id, by: -1) }
            ActionButton(icon: .arrowDown, help: "Move Cell Down", size: 24, iconSize: 14,
                         agentID: "notebook.cell\(cellNo(c)).moveDown") { model.move(c.id, by: 1) }
            if !c.outputs.isEmpty {
                ActionButton(icon: .clearAll, help: "Clear Output", size: 24, iconSize: 14,
                             agentID: "notebook.cell\(cellNo(c)).clearOutput") { model.clearOutputs(c.id) }
            }
            ActionButton(icon: .trash, help: "Delete Cell", size: 24, iconSize: 14,
                         agentID: "notebook.cell\(cellNo(c)).delete", sensitive: true) { model.delete(c.id) }
        }
        .padding(.horizontal, 2)
        .background(VS.widget, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VS.widgetBorder, lineWidth: 1))
    }

    // MARK: Outputs

    private func outputs(_ c: NBCell) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(c.outputs.enumerated()), id: \.offset) { _, o in
                switch o {
                case .stream(let t):
                    outputText(t, color: VS.fg)
                case .result(let t):
                    outputText(t, color: VS.fg)
                case .image(let b):
                    if let img = NotebookImages.image(b) {
                        Image(uiImage: img)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(maxWidth: min(img.size.width, 720), alignment: .leading)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                case .error(_, let t):
                    outputText(t, color: Color(hex: 0xF48771))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func outputText(_ t: String, color: Color) -> some View {
        // very long outputs are cut (the cell keeps them all)
        let lines = t.components(separatedBy: "\n")
        let shown = lines.count > 400 ? lines.prefix(400).joined(separator: "\n") + "\n… (\(lines.count - 400) more lines)" : t
        return Text(shown.hasSuffix("\n") ? String(shown.dropLast()) : shown)
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(color)
            .copyMenu { t }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: + Code / + Markdown between the cells

    private func insertBar(after id: String?, compact: Bool) -> some View {
        HStack(spacing: 8) {
            Spacer()
            insertButton("Code") { model.insert(markdown: false, after: id) }
                .agentControl("notebook.insertCode:\(afterNo(id))", afterNo(id) == 0 ? "Insert a Code cell at the top" : "Insert a Code cell after cell \(afterNo(id))") {
                    model.insert(markdown: false, after: id)
                }
            insertButton("Markdown") { model.insert(markdown: true, after: id) }
                .agentControl("notebook.insertMarkdown:\(afterNo(id))", afterNo(id) == 0 ? "Insert a Markdown cell at the top" : "Insert a Markdown cell after cell \(afterNo(id))") {
                    model.insert(markdown: true, after: id)
                }
            Spacer()
        }
        .frame(height: compact ? 26 : 34)
        .background(alignment: .center) {
            if compact { VS.border.frame(height: 1).padding(.horizontal, 50) }
        }
    }

    private func insertButton(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Codicon(.add, size: 12, color: VS.fg)
                Text(title).font(.system(size: 12)).foregroundStyle(VS.fg)
            }
            .padding(.horizontal, 8).frame(height: 22)
            .background(VS.editor, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(VS.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// The pictures of the outputs, decoded once: every key typed in a cell draws the notebook again
@MainActor
enum NotebookImages {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 60
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    static func image(_ base64: String) -> UIImage? {
        let key = base64 as NSString
        if let i = cache.object(forKey: key) { return i }
        guard let d = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), let i = UIImage(data: d) else { return nil }
        cache.setObject(i, forKey: key, cost: d.count)
        return i
    }
}

// The background of the toolbar buttons when the pointer is over them
struct HoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverButtonBody(configuration: configuration)
    }
}

private struct HoverButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hover = false
    var body: some View {
        configuration.label
            .background(hover || configuration.isPressed ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .onHover { hover = $0 }
    }
}

// MARK: - The editor of a cell: grows with its text, Python colors, ⇧⏎ runs

final class CellUITextView: UITextView {
    var onRun: ((Bool) -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        let next = UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(runNext))
        next.wantsPriorityOverSystemBehavior = true
        let stay = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(runStay))
        stay.wantsPriorityOverSystemBehavior = true
        let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(indent))
        tab.wantsPriorityOverSystemBehavior = true
        return [next, stay, tab]
    }

    @objc private func runNext() { onRun?(true) }
    @objc private func runStay() { onRun?(false) }
    @objc private func indent() { insertText("    ") }
}

struct CellEditor: UIViewRepresentable {
    @Binding var text: String
    var markdown: Bool
    var focus: Bool
    var onFocus: () -> Void
    var onRun: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> CellUITextView {
        let tv = CellUITextView()
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        tv.autocorrectionType = markdown ? .default : .no
        tv.autocapitalizationType = markdown ? .sentences : .none
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.spellCheckingType = markdown ? .default : .no
        tv.keyboardAppearance = .dark
        tv.tintColor = UIColor(VS.accent)
        tv.delegate = context.coordinator
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.text = text
        context.coordinator.highlight(tv)
        tv.onRun = { advance in context.coordinator.parent.onRun(advance) }
        return tv
    }

    func updateUIView(_ tv: CellUITextView, context: Context) {
        context.coordinator.parent = self
        if tv.text != text {
            tv.text = text
            context.coordinator.highlight(tv)
        }
        if focus && !tv.isFirstResponder {
            DispatchQueue.main.async { if tv.window != nil { tv.becomeFirstResponder() } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CellUITextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 400
        let s = uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude))
        return CGSize(width: w, height: max(36, s.height))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CellEditor
        init(_ p: CellEditor) { parent = p }

        func highlight(_ tv: UITextView) {
            let sel = tv.selectedRange
            Highlighter.apply(to: tv.textStorage, plain: parent.markdown)
            tv.typingAttributes = Highlighter.baseAttributes
            tv.selectedRange = sel
        }

        func textViewDidBeginEditing(_ tv: UITextView) { parent.onFocus() }

        func textView(_ tv: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            EditMenuDelegate.replace(tv)
        }

        func textViewDidChange(_ tv: UITextView) {
            highlight(tv)
            parent.text = tv.text
        }

        // a new line keeps the indentation (one level more after ":")
        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText t: String) -> Bool {
            guard t == "\n", !parent.markdown else { return true }
            let ns = tv.text as NSString
            let lineRange = ns.lineRange(for: NSRange(location: range.location, length: 0))
            let line = ns.substring(with: NSRange(location: lineRange.location, length: range.location - lineRange.location))
            var indent = String(line.prefix { $0 == " " || $0 == "\t" })
            if line.trimmingCharacters(in: .whitespaces).hasSuffix(":") { indent += "    " }
            tv.insertText("\n" + indent)
            return false
        }
    }
}

// MARK: - Markdown cells: titles, lists, quotes, code, **bold**, *italic*, `code`, [links](…)

struct MarkdownBlock: View {
    let text: String
    var widest: CGFloat = 420                // the widest formula inside a line

    enum Block {
        case heading(Int, String), paragraph(String), bullet(String, Int, String), code(String), rule, quote(String), math(String)
    }

    var body: some View {
        let doc = MarkdownBlock.document(text, widest: widest)
        let blocks = doc.blocks
        VStack(alignment: .leading, spacing: 6) {
            if blocks.isEmpty {
                Text("Double-tap to write markdown").font(.system(size: 13)).italic().foregroundStyle(VS.descFg)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in view(b, doc.formulas) }
        }
    }

    @ViewBuilder private func view(_ b: Block, _ f: [String]) -> some View {
        switch b {
        case .heading(let level, let t):
            let sizes: [CGFloat] = [26, 21, 17, 15, 14, 13]
            inline(t, f, sizes[min(level, 6) - 1])
                .font(.system(size: sizes[min(level, 6) - 1], weight: .semibold))
                .foregroundStyle(VS.fg)
                .padding(.top, level <= 2 ? 6 : 2)
            if level == 1 { VS.border.frame(height: 1) }
        case .paragraph(let t):
            inline(t, f, 14).font(.system(size: 14)).foregroundStyle(VS.fg).fixedSize(horizontal: false, vertical: true)
        case .bullet(let mark, let depth, let t):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(mark).font(.system(size: 14)).foregroundStyle(VS.descFg)
                inline(t, f, 14).font(.system(size: 14)).foregroundStyle(VS.fg).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 18 + 4)
        case .code(let t):
            Text(t)
                .font(.system(size: 12.5, design: .monospaced)).foregroundStyle(VS.fg)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
                .copyMenu { t }
        case .math(let t):
            MathBlockView(latex: t)
        case .rule:
            VS.border.frame(height: 1).padding(.vertical, 4)
        case .quote(let t):
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(VS.descFg.opacity(0.5)).frame(width: 3)
                inline(t, f, 14).font(.system(size: 14)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // f: the formulas of the text, each one a mark in s (MathText.swift)
    private func inline(_ s: String, _ f: [String], _ size: CGFloat) -> Text {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let a = (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
        guard !f.isEmpty else { return Text(a) }
        var out = Text(verbatim: "")
        var from = a.startIndex
        for i in a.characters.indices {
            guard let n = MathText.index(a.characters[i]), n < f.count else { continue }
            if from < i { out = out + Text(AttributedString(a[from..<i])) }
            out = out + MathDraw.text(f[n], size: size)
            from = a.characters.index(after: i)
        }
        if from < a.endIndex { out = out + Text(AttributedString(a[from...])) }
        return out
    }

    // the blocks of a text with formulas; one too wide for a line of text goes on its own
    static func document(_ text: String, widest: CGFloat) -> (blocks: [Block], formulas: [String]) {
        let pieces = MathText.pieces(text)
        guard pieces.contains(where: { if case .text = $0 { return false } else { return true } }) else { return (parse(text), []) }
        var blocks: [Block] = []
        var formulas: [String] = []
        var part = ""
        func flush() {
            // "> $$…$$": the sign alone isn't shown
            var lines = part.components(separatedBy: "\n")
            if let l = lines.last, [">", "-", "*"].contains(l.trimmingCharacters(in: .whitespaces)) { lines.removeLast() }
            blocks += parse(lines.joined(separator: "\n"))
            part = ""
        }
        for p in pieces {
            switch p {
            case .text(let t): part += t
            case .display(let t):
                flush()
                blocks.append(.math(t))
            case .inline(let t):
                let wide = (MathDraw.draw(t, size: 14, display: false)?.image.size.width ?? 0) > widest
                if wide || formulas.count >= MathText.most {
                    flush()
                    blocks.append(.math(t))
                } else {
                    part += MathText.mark(formulas.count)
                    formulas.append(t)
                }
            }
        }
        flush()
        return (blocks, formulas)
    }

    static func parse(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var code: [String]?
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] }
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                let level = line.prefix { $0 == "#" }.count
                if level <= 6, line.dropFirst(level).hasPrefix(" ") {
                    flush()
                    out.append(.heading(level, String(line.dropFirst(level + 1))))
                    continue
                }
            }
            if line == "---" || line == "***" || line == "___" { flush(); out.append(.rule); continue }
            if line.hasPrefix("> ") { flush(); out.append(.quote(String(line.dropFirst(2)))); continue }
            let depth = (raw.prefix { $0 == " " }.count) / 2
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flush()
                out.append(.bullet("•", depth, String(line.dropFirst(2))))
                continue
            }
            if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
               line[line.index(after: dot)...].hasPrefix(" ") {
                flush()
                out.append(.bullet(String(line[...dot]), depth, String(line[line.index(dot, offsetBy: 2)...])))
                continue
            }
            para.append(line)
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flush()
        return out
    }
}

// The notebook of an editor tab (its model lives as long as the tab)
struct NotebookHost: View {
    @StateObject private var model: NotebookModel
    @ObservedObject var py: PythonRunner
    let openAsText: () -> Void

    init(name: String, ws: Workspace, py: PythonRunner, openAsText: @escaping () -> Void) {
        LaunchGuard.mark("drawing: notebook")
        _model = StateObject(wrappedValue: NotebookModel.of(name, ws: ws, py: py))
        self.py = py
        self.openAsText = openAsText
    }

    var body: some View {
        if model.unreadable { unreadable } else { NotebookView(model: model, py: py) }
    }

    private var unreadable: some View {
        VStack(spacing: 10) {
            Text("This notebook can't be shown")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(VS.fg)
            Text("Its text is broken, or it was made in an old format. The file was not changed. You can fix it as text, then close it and open it again.")
                .font(.system(size: 13)).foregroundStyle(VS.descFg)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VSButton(title: "Open as Text") { openAsText() }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VS.editor)
    }
}
