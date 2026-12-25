import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - The order of Explorer (26 Dec, asked by Tommaso): by name, by date, or arranged by hand
// The folders always stay over the files. The choice is one for the app (settings.explorerSort, settings.json
// idle.explorer.sortOrder); the order made by hand is kept for each folder (Workspace.customOrder).
// Files and folders are dragged with the pointer: onto a folder they move into it, and with Custom Order they are
// placed where the line appears. With a finger: Move Up and Move Down in the menu of the long press.

enum ExplorerSort: String, CaseIterable {
    case name, nameDescending, newest, oldest, custom

    var title: String {
        switch self {
        case .name: return "Name (A to Z)"
        case .nameDescending: return "Name (Z to A)"
        case .newest: return "Date Modified (Newest First)"
        case .oldest: return "Date Modified (Oldest First)"
        case .custom: return "Custom Order"
        }
    }

    var usesDates: Bool { self == .newest || self == .oldest }
}

// A line of the list: a file or a folder, the name being written, or the space that closes an open folder
struct ExplorerLine: Identifiable {
    enum Kind { case item(TreeRow), input, end }
    static let inputID = "explorer.input"

    let id: String
    let kind: Kind
    let depth: Int
    let folder: String          // the folder it is in (end: the folder that ends here)
}

// MARK: - Dragging

final class ExplorerDrag: ObservableObject {
    static let shared = ExplorerDrag()
    static let name = "idle-explorer-item"

    enum Place { case before, into, after }
    struct Spot: Equatable {
        let path: String        // the row it is about ("" = the top level)
        let place: Place
    }

    @Published var spot: Spot?
    private(set) var path: String?      // what is being dragged

    // the text is the path: dropped in the terminal or in the chat, it is useful as it is
    func provider(_ p: String) -> NSItemProvider {
        path = p
        spot = nil
        let i = NSItemProvider(object: p as NSString)
        i.suggestedName = ExplorerDrag.name
        return i
    }

    func finish() {
        path = nil
        if spot != nil { spot = nil }
    }
}

struct ExplorerDrop: DropDelegate {
    let row: TreeRow?           // nil: the empty part under the files (the top level)
    let isOpen: Bool
    let custom: Bool
    let perform: (String, ExplorerDrag.Spot) -> Void

    private func spot(_ y: CGFloat) -> ExplorerDrag.Spot {
        guard let r = row else { return ExplorerDrag.Spot(path: "", place: .into) }
        let part = y / VS.rowHeight
        if r.isFolder {
            if custom && part < 0.25 { return ExplorerDrag.Spot(path: r.path, place: .before) }
            if custom && !isOpen && part > 0.75 { return ExplorerDrag.Spot(path: r.path, place: .after) }
            return ExplorerDrag.Spot(path: r.path, place: .into)
        }
        if custom { return ExplorerDrag.Spot(path: r.path, place: part < 0.5 ? .before : .after) }
        return ExplorerDrag.Spot(path: Workspace.parent(r.path), place: .into)
    }

    func validateDrop(info: DropInfo) -> Bool {
        ExplorerDrag.shared.path != nil && info.hasItemsConforming(to: [UTType.plainText])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let s = spot(info.location.y)
        if ExplorerDrag.shared.spot != s { ExplorerDrag.shared.spot = s }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        // the next row may already have written its own
        if ExplorerDrag.shared.spot == spot(info.location.y) || row.map({ $0.path == ExplorerDrag.shared.spot?.path }) ?? true {
            ExplorerDrag.shared.spot = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let s = spot(info.location.y)
        let dragged = ExplorerDrag.shared.path
        ExplorerDrag.shared.finish()
        guard let from = dragged,
              let p = info.itemProviders(for: [UTType.plainText]).first(where: { $0.canLoadObject(ofClass: NSString.self) })
        else { return false }
        // a text of another app, after a drag that ended nowhere, isn't a file of Explorer
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let t = obj as? String, t == from else { return }
            DispatchQueue.main.async { perform(from, s) }
        }
        return true
    }
}

// Where the dragged item will go: a line between two rows, or the folder lit up
struct ExplorerDropMark: ViewModifier {
    let path: String
    let inset: CGFloat
    @ObservedObject private var drag = ExplorerDrag.shared

    func body(content: Content) -> some View {
        let s: ExplorerDrag.Spot? = drag.spot?.path == path ? drag.spot : nil
        content
            .background(s?.place == .into ? VS.accent.opacity(0.28) : Color.clear)
            .overlay(alignment: s?.place == .after ? .bottom : .top) {
                if let p = s?.place, p != .into {
                    VS.accent.frame(height: 2).padding(.leading, inset).allowsHitTesting(false)
                }
            }
    }
}

// The thin lines of the open folders (like the indent guides of VS Code); the one of the folder in use is brighter
struct ExplorerGuides: View {
    static let step: CGFloat = 14
    let depth: Int                  // how many folders are around this row
    let folder: String              // the folder it is in
    let active: String              // where a new file goes now

    static func indent(_ depth: Int) -> CGFloat { 8 + CGFloat(depth) * step }

    private func lit(_ level: Int) -> Bool {
        guard !active.isEmpty else { return false }
        return folder.split(separator: "/").prefix(level + 1).joined(separator: "/") == active
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<max(0, depth), id: \.self) { k in
                VS.fg.opacity(lit(k) ? 0.5 : 0.18)
                    .frame(width: 1)
                    .padding(.leading, ExplorerGuides.indent(k) + 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

// MARK: - The list, the menus and the drop

extension ContentView {

    // the rows of the tree, with the name being written in its place and a bit of space after every open folder
    var explorerLines: [ExplorerLine] {
        var out: [ExplorerLine] = []
        var open: [TreeRow] = []
        let edit: InlineEdit? = inlineEdit.flatMap { $0.kind == .rename ? nil : $0 }
        func input(_ depth: Int, _ folder: String) {
            out.append(ExplorerLine(id: ExplorerLine.inputID, kind: .input, depth: depth, folder: folder))
        }
        func end(_ f: TreeRow) {
            out.append(ExplorerLine(id: "end:" + f.path, kind: .end, depth: f.depth + 1, folder: f.path))
        }
        if let e = edit, e.folder.isEmpty, !e.atEnd { input(0, "") }
        for row in ws.tree {
            while let f = open.last, !row.path.hasPrefix(f.path + "/") { end(f); open.removeLast() }
            out.append(ExplorerLine(id: row.id, kind: .item(row), depth: row.depth, folder: Workspace.parent(row.path)))
            if row.isFolder, ws.expanded.contains(row.path) {
                if let e = edit, e.folder == row.path { input(row.depth + 1, row.path) }
                open.append(row)
            }
        }
        while let f = open.popLast() { end(f) }
        if let e = edit, e.folder.isEmpty, e.atEnd { input(0, "") }
        return out
    }

    func setExplorerSort(_ s: ExplorerSort) {
        if s == .custom { ws.startCustomOrder(from: settings.explorerSort) }
        settings.explorerSort = s
        ws.loadDates()              // also when Explorer isn't on screen
        if s == .custom {
            AppNotifications.shared.post("Drag files and folders to arrange them, or use Move Up and Move Down in their menu.")
        }
    }

    func explorerSortMenu() -> [VSMenuItem] {
        let now = settings.explorerSort
        var list: [VSMenuItem] = []
        for s in ExplorerSort.allCases {
            if s == .newest || s == .custom { list.append(.separator) }
            list.append(.item(s.title, checked: s == now) { setExplorerSort(s) })
        }
        return list
    }

    // Move Up / Move Down: only with Custom Order
    func arrangeItems(_ path: String) -> [VSMenuItem] {
        guard settings.explorerSort == .custom else { return [] }
        let near = ws.neighbors(path)
        return [
            .separator,
            .item("Move Up", enabled: near.above != nil) { if let t = near.above { ws.arrange(path, next: t, after: false) } },
            .item("Move Down", enabled: near.below != nil) { if let t = near.below { ws.arrange(path, next: t, after: true) } }
        ]
    }

    func explorerDrop(_ from: String, _ s: ExplorerDrag.Spot) {
        guard ws.isListed(from) || ws.folders.contains(from), from != s.path else { return }
        switch s.place {
        case .into:
            if Workspace.parent(from) != s.path { ws.move(from, to: s.path) }
        case .before: ws.arrange(from, next: s.path, after: false)
        case .after: ws.arrange(from, next: s.path, after: true)
        }
    }

    // MARK: A new file from the "+" of the editor: a card asks the name, the extension and the folder

    static let newFileKinds: [String: String] = ["py": "Python File", "md": "Markdown File", "ipynb": "Jupyter Notebook",
                                                 "html": "Web Page", "txt": "Text File"]

    // the first text of a file made from the "+"
    static func starterText(_ ext: String) -> String {
        switch ext {
        case "ipynb": return NotebookFile.empty
        case "md": return "# Title\n\n"
        case "html":
            return "<!DOCTYPE html>\n<html>\n<head>\n  <meta charset=\"utf-8\">\n  <title>Page</title>\n</head>\n<body>\n  \n</body>\n</html>\n"
        default: return ""
        }
    }

    func askNewFile(_ ext: String = "", group: Int? = nil) {
        let w = ws
        // "loops" → "loops.py"; another extension written by hand stays
        func full(_ raw: String) -> String {
            let n = raw.trimmingCharacters(in: .whitespaces)
            guard !ext.isEmpty, !n.isEmpty, Workspace.ext(n).isEmpty, !n.hasPrefix(".") else { return n }
            return (n.hasSuffix(".") ? String(n.dropLast()) : n) + "." + ext
        }
        var q = AppQuestion(title: "New " + (ContentView.newFileKinds[ext] ?? "File"), button: "Create", action: { _ in })
        q.icon = .newFile
        q.field = ext.isEmpty ? "" : "." + ext
        q.fieldLabel = "Name and extension"
        q.placeholder = "name.py"
        q.caretAtStart = true
        q.places = [""] + w.foldersInOrder
        // the folder in use: the one of the file open in that group
        if let i = group, i != focusedGroup, groups.indices.contains(i) {
            q.place = groups[i].active.map { Workspace.parent($0) } ?? ""
        } else {
            q.place = currentFolder
        }
        q.rootName = w.folderTitle
        q.problem = { raw, folder in
            let n = full(raw)
            if n.isEmpty || (!ext.isEmpty && n == "." + ext) { return "Write a name for the file." }
            return w.newFileProblem(n, in: folder)
        }
        q.onPlace = { raw, folder in
            if let i = group, groups.indices.contains(i) { focusGroup(i) }
            let n = full(raw)
            w.newFile(named: n, in: folder, text: ContentView.starterText(Workspace.ext(n)))
            if let made = w.activeName {
                w.reveal(made)
                w.revealRow = Workspace.RevealRow(path: made)
            }
        }
        q.ask()
    }
}
