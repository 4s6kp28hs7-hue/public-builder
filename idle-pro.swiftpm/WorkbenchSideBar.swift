import SwiftUI
import GameController
import UIKit
import Combine
import UniformTypeIdentifiers

// MARK: - Primary side bar: Explorer, Search, Run and Debug

extension ContentView {

    var sideBar: some View {
        LaunchGuard.mark("drawing: side bar")
        return VStack(spacing: 0) {
            switch sideView {
            case .explorer: explorerView
            case .search: searchView
            case .scm: scmView
            case .debug: debugView
            case .testing:
                TestingView(store: tests, onOpen: { f, l in goTo(line: l, in: f) },
                            onCreateSample: { createSampleTest() }, onShowResults: { showTestResults() })
            case .liveShare:
                LiveSharePanel(live: live)
            case .ext:
                extSideView
            case .extensions:
                ExtensionsPanel(host: extensions, onNew: { newExtension() },
                                onDetails: { m in extensionDetails = m },
                                onOpenSource: { id in openExtensionSource(id) },
                                onDelete: { id in deleteExtension(id) },
                                onCustomize: { m in customizeExtension(m) })
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(VS.sideBar)
        .edgeLine(settings.sideBarRight ? .leading : .trailing, !VS.modern)
        // the rows of every view take the new height at once
        .id(settings.compactBars)
    }

    // a view of an extension in the side bar: its title with its buttons, then its content
    @ViewBuilder var extSideView: some View {
        if let v = extensions.views.first(where: { $0.id == extensions.activeSide && $0.location == "sidebar" }) {
            viewTitle(v.title.uppercased()) { ExtViewActions(viewID: v.id, host: extensions) }
            ExtViewContent(view: v, host: extensions)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            viewTitle("EXTENSION") { EmptyView() }
            Text("The extension of this view isn't running.").font(.system(size: 13)).foregroundStyle(VS.descFg)
                .padding(.leading, 20).padding(.top, 8)
        }
    }

    // "EXPLORER  ···" — the title of a view (35 pt, compact 30)
    func viewTitle<Actions: View>(_ title: String, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(VS.fg)
                .lineLimit(1)
            Spacer(minLength: 4)
            actions()
        }
        .padding(.leading, 20).padding(.trailing, 8)
        .frame(height: VS.titleBarHeight)
    }

    // MARK: Explorer

    private var explorerView: some View {
        VStack(spacing: 0) {
            viewTitle("EXPLORER") {
                MenuButton(id: "explorer.more", alignRight: true, agentLabel: "Views and More Actions… of Explorer", items: explorerMore) { open in
                    Codicon(.ellipsis, size: 16)
                        .frame(width: 22, height: 22)
                        .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                }
                .help("Views and More Actions…")
            }
            SectionHeader(title: ws.folderTitle.uppercased(), open: $explorerOpen, agentID: "explorer.section") {
                ActionButton(icon: .newFile, help: "New File…", agentID: "explorer.newFile") { startInline(.newFile, in: currentFolder) }
                ActionButton(icon: .newFolder, help: "New Folder…", agentID: "explorer.newFolder") { startInline(.newFolder, in: currentFolder) }
                MenuButton(id: "explorer.sort", alignRight: true, agentLabel: "Order of the files in Explorer", items: explorerSortMenu) { open in
                    Codicon(.sortPrecedence, size: 16)
                        .frame(width: 22, height: 22)
                        .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                }
                .help("Sort Files…")
                ActionButton(icon: .refresh, help: "Refresh Explorer", agentID: "explorer.refresh") { ws.refresh() }
                ActionButton(icon: .collapseAll, help: "Collapse Folders in Explorer", agentID: "explorer.collapseAll") { ws.collapseAll() }
            }
            .agentControl("explorer.root", "Top level of " + ws.folderTitle + " (drop a file or folder here)", role: "dropzone",
                          drop: { agentFileDrop($0, into: "") }, action: nil)
            if explorerOpen {
                explorerTree
                    .frame(maxHeight: .infinity)
            }
            SectionHeader(title: "OUTLINE", open: $outlineOpen, border: true) { EmptyView() }
            if outlineOpen {
                outlineList
                    .frame(maxHeight: explorerOpen ? CGFloat(220) : CGFloat.infinity)
            }
            SectionHeader(title: "TIMELINE", open: $timelineOpen, border: true) { EmptyView() }
            if timelineOpen {
                timelineList
                    .frame(maxHeight: explorerOpen || outlineOpen ? CGFloat(200) : CGFloat.infinity)
            }
            if !explorerOpen && !outlineOpen && !timelineOpen { Spacer(minLength: 0) }
        }
    }

    private func explorerMore() -> [VSMenuItem] {
        var list: [VSMenuItem] = [
            .item("New File…", "⌘N") { startInline(.newFile, in: "") },
            .item("New Folder…", "⌥⌘N") { startInline(.newFolder, in: "") },
            .separator,
            .item("Open Folder…", "⇧⌘O") { sheet = .folder }
        ]
        if ws.isExternal { list.append(.item("Use Local Folder") { ws.useLocal() }) }
        list += [
            .separator,
            .submenu("Sort By", explorerSortMenu()),
            .item("Refresh Explorer") { ws.refresh() },
            .item("Collapse Folders in Explorer") { ws.collapseAll() }
        ]
        return list
    }

    private var explorerTree: some View {
        let gitMap = git.changeMap          // computed once for the whole tree
        let lines = explorerLines
        let target = inlineEdit?.folder ?? currentFolder
        return ScrollViewReader { proxy in ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    explorerLine(line, gitMap, target)
                }
                if lines.isEmpty && inlineEdit == nil {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("You have not yet added any files.")
                            .font(.system(size: 13)).foregroundStyle(VS.fg)
                        VSButton(title: "New File") { startInline(.newFile, in: "") }
                        VSButton(title: "Open Folder") { sheet = .folder }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                // the empty part under the files: long press → New File, New Folder, Paste (like VS Code)
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
                    .contentShape(Rectangle())
                    .vsContextMenu(agent: "explorer.empty") { emptyMenu() }
                    .agentControl("explorer.empty", "Empty part of the Explorer (long press: New File, New Folder, Paste)",
                                  role: "area", action: nil)
                    .onDrop(of: [UTType.plainText], delegate: ExplorerDrop(row: nil, isOpen: false, custom: false, perform: explorerDrop))
                    .modifier(ExplorerDropMark(path: "", inset: 0))
            }
            .padding(.bottom, 12)
        }
        .scrollIndicators(.automatic)
        .onAppear { ws.loadDates(); scrollToRow(proxy); scrollToInput(proxy) }
        .onChange(of: settings.explorerSort) { old, new in
            if new == .custom { ws.startCustomOrder(from: old) }        // chosen in Settings or settings.json
            ws.loadDates()
        }
        .onChange(of: inlineEdit) { _, _ in scrollToInput(proxy) }
        .onChange(of: ws.revealRow) { _, _ in scrollToRow(proxy) }
        // another folder: a new list from the top (going from a long tree to a short one it stayed blank)
        .id(ws.folderTitle)
        }
    }

    // the row the AI is about to work on (AgentShow): the folders above it are already open
    private func scrollToRow(_ proxy: ScrollViewProxy) {
        guard let r = ws.revealRow else { return }
        DispatchQueue.main.async {
            guard ws.revealRow == r else { return }
            ws.revealRow = nil
            if let row = ws.tree.first(where: { $0.path == r.path }) { proxy.scrollTo(row.id, anchor: .center) }
        }
    }

    // the name being written is always in view (again a moment later: the keyboard may have taken some room)
    private func scrollToInput(_ proxy: ScrollViewProxy) {
        guard let e = inlineEdit, e.kind != .rename else { return }
        for wait in [0.0, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                if inlineEdit == e { proxy.scrollTo(ExplorerLine.inputID, anchor: .center) }
            }
        }
    }

    // a line of the list: a row with the lines of its folders, the name being written, or the end of a folder
    @ViewBuilder private func explorerLine(_ line: ExplorerLine, _ gitMap: [String: GitChangeKind], _ target: String) -> some View {
        switch line.kind {
        case .item(let row) where inlineEdit?.kind == .rename && inlineEdit?.path == row.path:
            // a name being changed isn't dragged: the pointer selects its text
            treeRow(row, gitMap)
                .overlay { ExplorerGuides(depth: line.depth, folder: line.folder, active: target) }
        case .item(let row):
            treeRow(row, gitMap)
                .overlay { ExplorerGuides(depth: line.depth, folder: line.folder, active: target) }
                .modifier(ExplorerDropMark(path: row.path, inset: indent(row.depth)))
                .onDrag { ExplorerDrag.shared.provider(row.path) }
                .onDrop(of: [UTType.plainText],
                        delegate: ExplorerDrop(row: row, isOpen: ws.expanded.contains(row.path),
                                               custom: settings.explorerSort == .custom, perform: explorerDrop))
        case .input:
            inlineRow(depth: line.depth, folder: inlineEdit?.kind == .newFolder)
                .overlay { ExplorerGuides(depth: line.depth, folder: line.folder, active: target) }
        case .end:
            // a bit of space where an open folder ends: its menu creates in that folder
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 10)
                .contentShape(Rectangle())
                .overlay { ExplorerGuides(depth: line.depth, folder: line.folder, active: target) }
                .vsContextMenu(agent: "explorer.end:" + line.folder) { endMenu(line.folder) }
        }
    }

    private func endMenu(_ folder: String) -> [VSMenuItem] {
        let name = Workspace.displayName(folder)
        return [.item("New File in \(name)…") { startInline(.newFile, in: folder) },
                .item("New Folder in \(name)…") { startInline(.newFolder, in: folder) },
                .separator,
                .item("Paste", enabled: Workspace.clipboardHasItems) { paste(into: folder) }]
    }

    private func emptyMenu() -> [VSMenuItem] {
        [.item("New File…") { startInline(.newFile, in: "", atEnd: true) },
         .item("New Folder…") { startInline(.newFolder, in: "", atEnd: true) },
         .separator,
         .submenu("Sort By", explorerSortMenu()),
         .separator,
         .item("Paste", enabled: Workspace.clipboardHasItems) { paste(into: "") }]
    }

    // Paste: the files (or the image, or the text) of the clipboard into a folder of the workspace
    func paste(into folder: String) {
        ws.pasteFromClipboard(into: folder) { made in
            if made.isEmpty {
                ws.notice = "There's nothing to paste: copy a file (in Files or here), an image or some text first."
            } else {
                if !folder.isEmpty { ws.expanded.insert(folder) }
                if made.count == 1, let p = made.first { ws.reveal(p) }
                AppNotifications.shared.post("Pasted \(made.count == 1 ? Workspace.displayName(made[0]) : "\(made.count) items").")
            }
        }
    }

    @ViewBuilder private func treeRow(_ row: TreeRow, _ gitMap: [String: GitChangeKind]) -> some View {
        if let e = inlineEdit, e.kind == .rename, e.path == row.path {
            inlineRow(depth: row.depth, folder: row.isFolder, path: row.path)
        } else if row.isFolder {
            folderRow(row)
        } else if row.isDocument {
            documentRow(row)
        } else {
            fileRow(row, gitMap[row.path])
        }
    }

    // Indent of a tree level (wider than the 8 pt of VS Code, asked by Tommaso) + the 16 pt twistie
    private func indent(_ depth: Int) -> CGFloat { ExplorerGuides.indent(depth) }

    // computer use: with Custom Order, a file or folder dropped on a file goes just over it
    private func agentRowDrop(_ path: String) -> ((String) -> Bool)? {
        guard settings.explorerSort == .custom else { return nil }
        return { payload in
            guard payload.hasPrefix("file:") else { return false }
            let from = String(payload.dropFirst(5))
            guard from != path else { return false }
            ws.arrange(from, next: path, after: false)
            return true
        }
    }

    // A file that isn't text (PDFs, images, audio, archives, binaries…): it opens in a tab with its viewer,
    // like any other file (FileViewer.swift); "Open to the Side" puts it next to the code
    private func documentRow(_ row: TreeRow) -> some View {
        let id = "explorer.file:" + row.path
        let selected = ws.activeName == row.path && activeSpecial == nil
        return HStack(spacing: 6) {
            Color.clear.frame(width: 16)
            FileIcon(path: row.path)
            Text(row.name)
                .font(.system(size: 13))
                .foregroundStyle(VS.fg)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, indent(row.depth))
        .frame(height: VS.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .listRow(selected: selected)
        .onTapGesture { openOther(row.path) }
        .agentControl(id, row.name + " (" + FileTypes.displayName(row.path) + ")", role: "file", selected: selected,
                      drag: "file:" + row.path, drop: agentRowDrop(row.path)) {
            openOther(row.path)
        }
        .vsContextMenu(agent: id) { fileMenu(row.path) }
    }

    func openOther(_ path: String) {
        activeSpecial = nil
        ws.open(path)
        closeFloatingSide()
    }
    
    func shareOther(_ path: String) {
        guard let top = Prompt.topController() else { return }
        let vc = UIActivityViewController(activityItems: [ws.absoluteURL(path)], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 1, height: 1)
        }
        top.present(vc, animated: true)
    }
    
    // computer use: a file or folder dragged by Claude onto a folder ("" = the top level)
    func agentFileDrop(_ payload: String, into folder: String) -> Bool {
        guard payload.hasPrefix("file:") else { return false }
        let path = String(payload.dropFirst(5))
        if path == folder || folder.hasPrefix(path + "/") || Workspace.parent(path) == folder { return false }
        ws.move(path, to: folder)
        return true
    }

    private func fileRow(_ row: TreeRow, _ gitKind: GitChangeKind?) -> some View {
        let path = row.path
        let selected = ws.activeName == path && activeSpecial == nil
        // like VS Code: errors in red, then the Git colors (modified / untracked) with their letter
        let color: Color = errorFile(path) ? VS.errorFg : (gitKind?.color ?? VS.fg)
        let cov: FileCoverage? = tests.coverage[path]
        let covText: String = cov?.percentText ?? ""
        let label: String = cov == nil ? row.name : row.name + " — coverage " + covText
        let covPad: CGFloat = errorFile(path) || gitKind != nil ? 2 : 12
        return HStack(spacing: 6) {
            Color.clear.frame(width: 16)
            FileIcon(path: path)
            Text(row.name)
                .font(.system(size: 13))
                .foregroundStyle(color)
                .lineLimit(1)
            Spacer(minLength: 0)
            // like VS Code (testing.showCoverageInExplorer): the coverage of the last run with coverage
            if let c = cov {
                Text(covText).font(.system(size: 11)).foregroundStyle(Color(hex: c.color)).monospacedDigit()
                    .padding(.trailing, covPad)
            }
            if errorFile(path) {
                Text("1").font(.system(size: 11)).foregroundStyle(VS.errorFg).padding(.trailing, 12)
            } else if let k = gitKind {
                Text(k.rawValue).font(.system(size: 11)).foregroundStyle(k.color).padding(.trailing, 12)
            }
        }
        .padding(.leading, indent(row.depth))
        .frame(height: VS.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .listRow(selected: selected)
        .onTapGesture {
            activate(path)
        }
        .agentControl("explorer.file:" + path, label, role: "file",
                      value: errorFile(path) ? String("has an error") : gitKind.map { "Git: " + $0.rawValue },
                      selected: selected, drag: "file:" + path, drop: agentRowDrop(path)) {
            activate(path)
        }
        .vsContextMenu(agent: "explorer.file:" + path) { fileMenu(path) }
    }

    private func errorFile(_ path: String) -> Bool {
        py.errorLine != nil && py.errorFile == path
    }

    // The menu of every file. The ones that aren't text (PDFs, pictures, archives…) miss only what needs a text
    private func fileMenu(_ path: String) -> [VSMenuItem] {
        let other = ws.documents.contains(path)
        var list: [VSMenuItem] = [
            .item("Open") { if other { openOther(path) } else { activate(path) } },
            .item("Open to the Side") { openToSide(path) }
        ]
        if !other, SyntaxLanguage.of(path) == .html {
            list.append(.item("Open in Integrated Browser") { BrowserStore.shared.openWorkspaceFile(path, ws: ws) })
        }
        if !other, Workspace.isRunnable(path) {
            list.append(.item(runTitle(path)) {
                activate(path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { runTapped() }
            })
        }
        list += [
            .separator,
            .item("Add File to Chat") { attachToChat(path) },
            .item("Share…") { if other { shareOther(path) } else { shareFile(path) } }
        ]
        if !other { list.append(.item("Share as GitHub Gist") { shareGist(path) }) }
        list += [
            .separator,
            .item("Copy") { ws.copyToClipboard(path) },
            .item("Paste", enabled: Workspace.clipboardHasItems) { paste(into: Workspace.parent(path)) },
            .item("Copy Path") { UIPasteboard.general.string = path },
            .separator,
            .item("Rename…") { startInline(.rename, in: Workspace.parent(path), path: path) },
            .submenu("Move to…", moveMenu(path))
        ]
        list += arrangeItems(path)
        list += extensionItems(path, folder: false)
        list += [.separator, .item("Delete", destructive: true) { ws.trashItem(path) }]
        return list
    }

    // "Move to… ›": the top level and every folder, in the order of the tree. Where it already is: checked
    private func moveMenu(_ path: String) -> [VSMenuItem] {
        let here = Workspace.parent(path)
        var list: [VSMenuItem] = [.item("Top Level", enabled: !here.isEmpty, checked: here.isEmpty) { ws.move(path, to: "") }]
        // a folder can't go inside itself
        let folders: [String] = ws.foldersInOrder.filter { $0 != path && !$0.hasPrefix(path + "/") }
        if !folders.isEmpty { list.append(.separator) }
        for f in folders {
            var it = VSMenuItem.item(f, enabled: f != here, checked: f == here) { ws.move(path, to: f) }
            it.shown = Workspace.displayName(f)
            it.indent = f.components(separatedBy: "/").count - 1
            it.folder = true
            list.append(it)
        }
        return list
    }

    // the items of the extensions for this file or folder (they get its path)
    private func extensionItems(_ path: String, folder: Bool) -> [VSMenuItem] {
        let mine = extensions.menuEntries.filter { $0.location == "explorer/context" && $0.fits(path, folder: folder) }
        guard !mine.isEmpty else { return [] }
        return [.separator] + mine.map { e in .item(e.title) { extensions.run(command: e.command, args: [path]) } }
    }

    private func folderMenu(_ path: String) -> [VSMenuItem] {
        var list: [VSMenuItem] = [
            .item("New File…") { startInline(.newFile, in: path) },
            .item("New Folder…") { startInline(.newFolder, in: path) },
            .separator,
            .item("Paste", enabled: Workspace.clipboardHasItems) { paste(into: path) },
            .item("Copy Path") { UIPasteboard.general.string = path },
            .separator,
            .item("Rename…") { startInline(.rename, in: Workspace.parent(path), path: path) },
            .submenu("Move to…", moveMenu(path))
        ]
        list += arrangeItems(path)
        list += extensionItems(path, folder: true)
        list += [.separator, .item("Delete", destructive: true) { ws.trashItem(path) }]
        return list
    }

    private func folderRow(_ row: TreeRow) -> some View {
        let open = ws.expanded.contains(row.path)
        return HStack(spacing: 0) {
            Codicon(open ? .chevronDown : .chevronRight, size: 16, color: VS.fg)
                .frame(width: 16)
            if settings.fileIcons.folders { FolderIcon().padding(.leading, 6) }
            Text(row.name)
                .font(.system(size: 13))
                .foregroundStyle(VS.fg)
                .lineLimit(1)
                .padding(.leading, 6)
            Spacer(minLength: 0)
        }
        .padding(.leading, indent(row.depth))
        .frame(height: VS.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture { ws.toggleExpanded(row.path) }
        .agentControl("explorer.folder:" + row.path, row.name, role: "folder", value: open ? "expanded" : "collapsed",
                      drag: "file:" + row.path, drop: { agentFileDrop($0, into: row.path) }) {
            ws.toggleExpanded(row.path)
        }
        .vsContextMenu(agent: "explorer.folder:" + row.path) { folderMenu(row.path) }
    }

    // The text field that appears in the tree for a new file / folder or a rename
    private func inlineRow(depth: Int, folder: Bool, path: String? = nil) -> some View {
        HStack(spacing: 6) {
            if folder {
                Codicon(.chevronRight, size: 16, color: VS.fg)
                if settings.fileIcons.folders { FolderIcon() }
            } else {
                Color.clear.frame(width: 16)
                inlineIcon(path)
            }
            InlineNameField(text: $inlineText, onCommit: { commitInline() }, onCancel: { inlineEdit = nil })
                .agentField("explorer.name", folder ? "Name of the folder" : "Name of the file", text: $inlineText,
                            submit: { commitInline() })
        }
        .padding(.leading, indent(depth))
        .padding(.trailing, 8)
        .frame(height: VS.rowHeight)
    }

    // the icon of the name being written: a blank file until the name says what it is (an extension, Dockerfile…)
    @ViewBuilder private func inlineIcon(_ old: String?) -> some View {
        let name = inlineText.trimmingCharacters(in: .whitespaces)
        if !Workspace.ext(name).isEmpty || FileTypes.languageByName[FileTypes.fileName(name)] != nil {
            FileIcon(path: name)
        } else if let p = old {
            FileIcon(path: p)              // a rename without an extension keeps the old one
        } else {
            Codicon(.file, size: 16, color: VS.descFg).frame(width: 16, height: 16)
        }
    }

    // MARK: Outline (functions and classes of the open file) and Timeline (local history)
    
    private var outlineList: some View {
        let file = (activeSpecial == nil) ? ws.activeName : nil
        let w = ws
        return OutlinePanel(file: file,
                            cursor: editor.cursor,
                            content: { file.map { w.content(of: $0) } ?? "" },
                            onGo: { line in goTo(line: line, in: file) })
    }
    
    private var timelineList: some View {
        let file = (activeSpecial == nil) ? ws.activeName : nil
        return TimelinePanel(fileKey: file.map { ws.fileKey($0) },
                             fileName: file,
                             onOpen: { e in if let f = file { compare = TimelineCompare(file: f, entry: e) } },
                             onRestore: { e in if let f = file { restore(e, file: f) } })
    }
    
    // MARK: Search
    
    private var searchView: some View {
        VStack(alignment: .leading, spacing: 0) {
            viewTitle("SEARCH") {
                ActionButton(icon: .refresh, help: "Refresh") { ws.refresh() }
                ActionButton(icon: .clearAll, help: "Clear Search Results", enabled: !searchQuery.isEmpty) {
                    searchQuery = ""
                }
                ActionButton(icon: .collapseAll, help: "Collapse All") {
                    collapsedResults = Set(ws.names)
                }
            }
            HStack(alignment: .top, spacing: 2) {
                // the arrow of VS Code that shows the Replace box
                ActionButton(icon: searchShowReplace ? .chevronDown : .chevronRight, help: "Toggle Replace",
                             size: 18, iconSize: 14, active: searchShowReplace, agentID: "search.toggleReplace") { searchShowReplace.toggle() }
                    .frame(height: searchShowReplace ? 56 : 26)
                VStack(spacing: 4) {
                    SearchBox(text: $searchQuery, matchCase: $searchCase, wholeWord: $searchWord, regex: $searchRegex)
                    if searchShowReplace {
                        HStack(spacing: 2) {
                            TextField("", text: $searchReplace, prompt: Text("Replace").foregroundStyle(Color(hex: 0x989898)))
                                .font(.system(size: 13))
                                .foregroundStyle(VS.fg)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.leading, 6)
                                .frame(height: 26)
                                .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
                                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                                .agentField("search.replace", "Replace", text: $searchReplace)
                            ActionButton(icon: .replaceAll, help: "Replace All", enabled: !searchQuery.isEmpty,
                                         agentID: "search.replaceAll", sensitive: true) {
                                replaceAllInFiles()
                            }
                        }
                    }
                }
            }
            .padding(.leading, 4).padding(.trailing, 10).padding(.bottom, 4)
            HStack {
                Spacer()
                ActionButton(icon: .ellipsis, help: "Toggle Search Details", size: 20, iconSize: 14,
                             active: searchShowDetails, agentID: "search.details") { searchShowDetails.toggle() }
            }
            .padding(.trailing, 10)
            if searchShowDetails {
                VStack(alignment: .leading, spacing: 4) {
                    detailField("files to include", $searchInclude)
                    detailField("files to exclude", $searchExclude)
                }
                .padding(.leading, 24).padding(.trailing, 10).padding(.bottom, 6)
            }
            SearchResultsPanel(ws: ws, options: searchOptions,
                               collapsed: $collapsedResults,
                               onGo: { line, file in goTo(line: line, in: file) })
        }
    }
    
    private var searchOptions: SearchOptions {
        SearchOptions(query: searchQuery, matchCase: searchCase, wholeWord: searchWord, regex: searchRegex,
                      include: searchInclude, exclude: searchExclude)
    }
    
    private func detailField(_ label: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(VS.descFg)
            TextField("", text: text, prompt: Text("e.g. *.py, lessons/**").foregroundStyle(Color(hex: 0x989898)))
                .font(.system(size: 13))
                .foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.leading, 6)
                .frame(height: 24)
                .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                .agentField(label.hasSuffix("include") ? "search.include" : "search.exclude", label, text: text)
        }
    }
    
    // Replace All in the files with results (each file changes in one go; Local History keeps the old text)
    private func replaceAllInFiles() {
        let o = searchOptions
        guard let re = o.expression() else { return }
        let files = ws.allTextFiles()
        var changed = 0, count = 0
        for name in ws.names where o.accepts(name) {
            guard let text = files[name] else { continue }
            let ns = text as NSString
            let n = re.numberOfMatches(in: text, range: NSRange(location: 0, length: ns.length))
            guard n > 0 else { continue }
            let template = o.regex ? searchReplace : NSRegularExpression.escapedTemplate(for: searchReplace)
            let new = re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: template)
            LocalHistory.shared.record(ws.fileKey(name), text: text, source: "Before Replace All")
            ws.agentWrite(name, new)
            changed += 1
            count += n
        }
        ws.reloadToken += 1
        AppNotifications.shared.post(count == 0 ? "Nothing to replace."
            : "Replaced \(count) occurrence\(count == 1 ? "" : "s") in \(changed) file\(changed == 1 ? "" : "s").")
    }
    
    // MARK: Run and Debug

    @ViewBuilder private var debugView: some View {
        viewTitle("RUN AND DEBUG") {
            if py.debug != nil {
                ActionButton(icon: .debugStop, help: "Stop (⇧F5)", color: VS.debugRed) { py.stop() }
            }
        }
        if let d = py.debug {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHeader(title: "VARIABLES", open: $varsOpen) { EmptyView() }
                    if varsOpen {
                        if !d.locals.isEmpty {
                            scopeRow("Locals", open: $localsOpen)
                            if localsOpen { ForEach(d.locals) { v in variableRow(v) } }
                        }
                        scopeRow("Globals", open: $globalsOpen)
                        if globalsOpen { ForEach(d.globals) { v in variableRow(v) } }
                    }
                    SectionHeader(title: "WATCH", open: $watchOpen, border: true) { EmptyView() }
                    if watchOpen { WatchSection(py: py, values: d.watch) }
                    SectionHeader(title: "CALL STACK", open: $stackOpen, border: true) { EmptyView() }
                    if stackOpen {
                        ForEach(Array(d.stack.enumerated()), id: \.offset) { pair in
                            stackRow(pair.element, top: pair.offset == 0)
                        }
                    }
                    breakpointsSection
                }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
                        VSButton(title: "Run and Debug", wide: true, enabled: canDebugActive) { debugTapped() }
                        Text("Click in the margin next to the line numbers to set a breakpoint (red dot), then press Run and Debug (F5). The program stops there and you can look at its variables.")
                            .font(.system(size: 13)).foregroundStyle(VS.fg)
                            .fixedSize(horizontal: false, vertical: true)
                        VSButton(title: runTitle(ws.activeName), wide: true, secondary: true, enabled: canRunActive) { runTapped() }
                        if settings.vizEnabled {
                            VSButton(title: "Visualize Step by Step", wide: true, secondary: true, enabled: canVisualizeActive) {
                                visualizeTapped()
                            }
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 4)
                    SectionHeader(title: "WATCH", open: $watchOpen, border: true) { EmptyView() }
                        .padding(.top, 16)
                    if watchOpen { WatchSection(py: py, values: []) }
                    breakpointsSection
                }
            }
        }
    }

    private var breakpointsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "BREAKPOINTS", open: $bpOpen, border: true) {
                ActionButton(icon: .closeAll, help: "Remove All Breakpoints", enabled: !ws.breakpoints.isEmpty) {
                    ws.breakpoints = [:]
                }
            }
            if bpOpen {
                // like VS Code: the ones of every file (the debugger goes from one file to another)
                ForEach(breakpointList) { b in breakpointRow(b.file, b.line) }
            }
        }
    }

    private struct BreakpointItem: Identifiable {
        let file: String, line: Int
        var id: String { file + ":\(line)" }
    }

    private var breakpointList: [BreakpointItem] {
        let folder = ws.fileKey("")
        var l: [BreakpointItem] = []
        for (key, lines) in ws.breakpoints where key.hasPrefix(folder) {
            let n = String(key.dropFirst(folder.count))
            guard ws.names.contains(n) else { continue }
            for line in lines { l.append(BreakpointItem(file: n, line: line)) }
        }
        return l.sorted { $0.file == $1.file ? $0.line < $1.line : $0.file < $1.file }
    }

    private func breakpointRow(_ n: String, _ line: Int) -> some View {
        HStack(spacing: 6) {
            Circle().fill(VS.breakpoint).frame(width: 10, height: 10).frame(width: 16)
            Text(Workspace.displayName(n)).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            Text(Workspace.parent(n)).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            Spacer(minLength: 0)
            Text("\(line)")
                .font(.system(size: 11))
                .foregroundStyle(VS.fg)
                .padding(.horizontal, 6)
                .background(Color(hex: 0x616161), in: Capsule())
                .padding(.trailing, 10)
        }
        .padding(.leading, 20)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture { goTo(line: line, in: n) }
        .vsContextMenu(agent: "debug.breakpoint:" + n + ":\(line)") { [.item("Remove Breakpoint") { ws.toggleBreakpoint(n, line: line) }] }
    }

    private func scopeRow(_ title: String, open: Binding<Bool>) -> some View {
        HStack(spacing: 0) {
            Codicon(open.wrappedValue ? .chevronDown : .chevronRight, size: 16, color: VS.fg)
            Text(title).font(.system(size: 13)).foregroundStyle(VS.fg).padding(.leading, 4)
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture { open.wrappedValue.toggle() }
        .agentControl("debug.scope:" + title, title + (open.wrappedValue ? " (open)" : " (closed)"), role: "section",
                      selected: open.wrappedValue) { open.wrappedValue.toggle() }
    }

    private func variableRow(_ v: DebugVar) -> some View {
        HStack(spacing: 0) {
            Text(v.name).foregroundStyle(Color(hex: 0xC586C0))
            Text(": ").foregroundStyle(VS.fg)
            Text(v.value).foregroundStyle(valueColor(v))
            Spacer(minLength: 0)
        }
        .font(MonoFont.font(12))
        .lineLimit(1)
        .padding(.leading, 8 + 16 + 12)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .help("\(v.name): \(v.type) = \(v.value)")
        .vsContextMenu(agent: "debug.variable:" + v.name) {
            [.item("Copy Value") { UIPasteboard.general.string = v.value },
             .item("Copy as Expression") { UIPasteboard.general.string = v.name }]
        }
    }

    // debugTokenExpression colors of VS Code
    private func valueColor(_ v: DebugVar) -> Color {
        switch v.type {
        case "str": return Color(hex: 0xCE9178)
        case "int", "float", "complex": return Color(hex: 0xB5CEA8)
        case "bool", "NoneType": return Color(hex: 0x4E94CE)
        default: return VS.fg
        }
    }

    private func stackRow(_ f: DebugFrame, top: Bool) -> some View {
        HStack(spacing: 6) {
            Codicon(top ? .debugStackframe : .circleFilled, size: 14, color: top ? Color(hex: 0xFFCC00) : Color.clear)
            Text(f.name).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            Spacer(minLength: 4)
            Text("\((f.file ?? py.debugFile).map { Workspace.displayName($0) } ?? "")  \(f.line)")
                .font(.system(size: 12))
                .foregroundStyle(VS.descFg)
                .padding(.trailing, 10)
        }
        .padding(.leading, 20)
        .frame(height: VS.rowHeight)
        .background(top ? Color(hex: 0xFFFF00).opacity(0.12) : Color.clear)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture { goTo(line: f.line, in: f.file ?? py.debugFile) }
        .agentControl("debug.frame:\(f.name):\(f.line)", "Call stack: \(f.name), line \(f.line)\(top ? " (current)" : "")",
                      role: "item", selected: top) { goTo(line: f.line, in: f.file ?? py.debugFile) }
    }
}

// MARK: - Pieces of the side bar

// "⌄ SECTION     actions" — 22 pt, bold 11 pt, like the pane headers of VS Code
struct SectionHeader<Actions: View>: View {
    let title: String
    @Binding var open: Bool
    var border = false
    var agentID: String? = nil            // computer use (default: "section:" + the title)
    @ViewBuilder let actions: () -> Actions
    @State private var hover = false

    var body: some View {
        HStack(spacing: 2) {
            Codicon(open ? .chevronDown : .chevronRight, size: 16, color: VS.fg)
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(VS.fg)
                .lineLimit(1)
            Spacer(minLength: 4)
            // with a pointer they appear on hover (like VS Code); by touch there's no hover: always shown
            HStack(spacing: 2) { actions() }
                .opacity(open && (hover || GCMouse.current == nil) ? 1 : 0)
                .allowsHitTesting(open)
        }
        .padding(.leading, 2).padding(.trailing, 8)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeInOut(duration: 0.12)) { open.toggle() } }
        .overlay(alignment: .top) { if border { VS.border.frame(height: 1) } }
        .onHover { hover = $0 }
        .agentControl(agentID ?? "section:" + title.lowercased(), title, role: "section",
                      value: open ? "expanded" : "collapsed") {
            withAnimation(.easeInOut(duration: 0.12)) { open.toggle() }
        }
    }
}

// The blue (or secondary) buttons of VS Code: 26 pt high, 2 pt corners
struct VSButton: View {
    let title: String
    var wide = false
    var secondary = false
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(secondary ? VS.fg : Color.white)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(maxWidth: wide ? .infinity : nil)
                .frame(height: 26)
                .background(background, in: RoundedRectangle(cornerRadius: 2))
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white.opacity(secondary ? 0.15 : 0.1), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .onHover { hover = $0 }
        .agentControl(AgentUI.autoID(title), title, enabled: enabled, action: action)
    }

    private var background: Color {
        if secondary { return hover ? Color(hex: 0x2B2B2B) : Color(hex: 0x313131) }
        return hover ? VS.accentHover : VS.accent
    }
}

// The input box of the Search view, with the Aa / ab toggles
struct SearchBox: View {
    @Binding var text: String
    @Binding var matchCase: Bool
    @Binding var wholeWord: Bool
    @Binding var regex: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: $text, prompt: Text("Search").foregroundStyle(Color(hex: 0x989898)))
                .font(.system(size: 13))
                .foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .padding(.leading, 6)
                .agentField("search.query", "Search", text: $text, focus: { focused = true })
            toggle(.caseSensitive, "Match Case", $matchCase)
            toggle(.wholeWord, "Match Whole Word", $wholeWord)
            toggle(.regex, "Use Regular Expression", $regex)
        }
        .padding(.trailing, 3)
        .frame(height: 26)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(focused ? VS.accent : VS.inputBorder, lineWidth: 1))
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func toggle(_ icon: CI, _ help: String, _ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Codicon(icon, size: 16, color: VS.fg)
                .frame(width: 20, height: 20)
                .background(on.wrappedValue ? VS.toggleOn.opacity(0.51) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(on.wrappedValue ? VS.toggleOn : Color.clear,
                                                                  lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
        .agentControl(AgentUI.autoID(help)?.replacingOccurrences(of: "button.", with: "search."), help, role: "toggle",
                      selected: on.wrappedValue) { on.wrappedValue.toggle() }
    }
}

// The rename / new-file box inside the tree: Return (or clicking elsewhere) confirms, Esc cancels
struct InlineNameField: View {
    @Binding var text: String
    let onCommit: () -> Void
    let onCancel: () -> Void
    @FocusState private var focused: Bool
    @State private var didFocus = false

    var body: some View {
        TextField("", text: $text)
            .font(.system(size: 13))
            .foregroundStyle(VS.fg)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused)
            .submitLabel(.done)
            .onSubmit(onCommit)
            .padding(.horizontal, 3)
            .frame(height: 20)
            .background(VS.input)
            .overlay(Rectangle().stroke(VS.accent, lineWidth: 1))
            .onAppear {
                // the editor or a notebook cell may still hold the keyboard (the name went into the cell):
                // it lets go first, then the field takes it, again a moment later if the closing menu took it back
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                DispatchQueue.main.async { focused = true; didFocus = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { if !focused { focused = true } }
            }
            .onChange(of: focused) { _, f in if !f && didFocus { onCommit() } }
            .onKeyPress(.escape) { onCancel(); return .handled }
    }
}

// MARK: - Outline (own view: the file is read again only when it's useful, not at every redraw)

struct OutlineSymbol: Hashable {
    let name: String
    let line: Int
    let isClass: Bool
    let indent: Int
    var kind: String = ""          // from an extension: class, function, method, variable, constant, field, module…
    var detail: String = ""

    // the icon and its color, like VS Code's symbols
    var icon: CI {
        if isClass { return kind == "module" || kind == "namespace" ? .symbolModule : .symbolClass }
        switch kind {
        case "variable", "property": return .symbolVariable
        case "field", "key": return .symbolField
        case "constant", "enummember": return .symbolConstant
        case "string", "number", "boolean": return .symbolKeyword
        default: return .symbolMethod
        }
    }
    var iconColor: Color {
        if isClass { return Color(hex: 0xEE9D28) }
        switch icon {
        case .symbolVariable, .symbolField: return Color(hex: 0x75BEFF)
        case .symbolConstant, .symbolKeyword: return Color(hex: 0xC5C5C5)
        default: return Color(hex: 0xB180D7)
        }
    }
    
    static func parse(_ text: String) -> [OutlineSymbol] {
        var out: [OutlineSymbol] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let spaces = raw.prefix { $0 == " " }.count
            let t = raw.trimmingCharacters(in: .whitespaces)
            for (kw, isClass) in [("def ", false), ("async def ", false), ("class ", true)] where t.hasPrefix(kw) {
                let rest = t.dropFirst(kw.count)
                let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                if !name.isEmpty { out.append(OutlineSymbol(name: name, line: i + 1, isClass: isClass, indent: spaces / 4)) }
            }
        }
        return out
    }
}

struct OutlinePanel: View {
    let file: String?
    @ObservedObject var cursor: CursorStatus
    let content: () -> String
    let onGo: (Int) -> Void
    @State private var symbols: [OutlineSymbol] = []
    
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if symbols.isEmpty {
                    Text(file == nil ? "There are no editors open that can provide outline information."
                         : "No symbols found in document '\(Workspace.displayName(file ?? ""))'")
                        .font(.system(size: 13)).foregroundStyle(VS.descFg)
                        .padding(.horizontal, 20).padding(.vertical, 8)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(symbols, id: \.self) { s in
                    HStack(spacing: 6) {
                        Codicon(s.icon, size: 16, color: s.iconColor)
                        Text(s.name).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                        if !s.detail.isEmpty {
                            Text(s.detail).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 8 + 16 + CGFloat(s.indent) * 8)
                    .frame(height: VS.rowHeight)
                    .contentShape(Rectangle())
                    .listRow(selected: false)
                    .onTapGesture { onGo(s.line) }
                    .agentControl("outline:\(s.name):\(s.line)", (s.isClass ? "Class " : "Function ") + s.name + ", line \(s.line)",
                                  role: "item") { onGo(s.line) }
                }
            }
        }
        .onAppear { refresh() }
        .onChange(of: file) { _, _ in refresh() }
        // after typing: when the cursor changes line, half a second later
        .onReceive(cursor.$line.removeDuplicates()
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in refresh() }
        // the symbols of an extension (registerDocumentSymbolProvider) arrive a moment later
        .onReceive(ExtensionHost.shared.$extSymbols) { all in
            if let f = file, let s = all[f], s != symbols { symbols = s }
        }
    }
    
    private func refresh() {
        if let f = file, let s = ExtensionHost.shared.extSymbols[f] {
            if s != symbols { symbols = s }
            return
        }
        guard let f = file, Workspace.isPython(f) else {
            if !symbols.isEmpty { symbols = [] }
            return
        }
        let s = OutlineSymbol.parse(content())
        if s != symbols { symbols = s }
    }
}

// MARK: - Search results (computed 150 ms after the last change of the query)

struct SearchHit: Identifiable {
    let file: String
    let line: Int
    let text: String
    let range: Range<String.Index>
    var id: String { "\(file):\(line):\(range.lowerBound.utf16Offset(in: text))" }
}

struct SearchGroup { let file: String; let hits: [SearchHit] }

// What the Search view looks for: text or regular expression, and in which files
struct SearchOptions: Equatable {
    var query: String
    var matchCase: Bool
    var wholeWord: Bool
    var regex: Bool
    var include: String
    var exclude: String
    
    var key: String { "\(query)|\(matchCase)|\(wholeWord)|\(regex)|\(include)|\(exclude)" }
    
    func expression() -> NSRegularExpression? {
        guard !query.isEmpty else { return nil }
        var p = regex ? query : NSRegularExpression.escapedPattern(for: query)
        if wholeWord { p = "\\b(?:" + p + ")\\b" }
        return try? NSRegularExpression(pattern: p, options: matchCase ? [] : [.caseInsensitive])
    }
    
    // "*.py, lessons/**": like the globs of VS Code
    static func globs(_ s: String) -> [NSRegularExpression] {
        s.split(separator: ",").compactMap { raw in
            var g = raw.trimmingCharacters(in: .whitespaces)
            guard !g.isEmpty else { return nil }
            if g.hasPrefix("./") { g = String(g.dropFirst(2)) }
            var r = ""
            var chars = Array(g)
            var i = 0
            while i < chars.count {
                let c = chars[i]
                if c == "*" {
                    if i + 1 < chars.count && chars[i + 1] == "*" { r += ".*"; i += 1 } else { r += "[^/]*" }
                } else if c == "?" {
                    r += "[^/]"
                } else {
                    r += NSRegularExpression.escapedPattern(for: String(c))
                }
                i += 1
            }
            chars = []
            // without a "/" it matches the name anywhere (like **/name); a folder matches all inside it
            let pattern = g.contains("/") ? "^" + r + "(/.*)?$" : "(^|/)" + r + "(/.*)?$"
            return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        }
    }
    
    func accepts(_ path: String) -> Bool {
        let r = NSRange(location: 0, length: (path as NSString).length)
        let inc = SearchOptions.globs(include)
        if !inc.isEmpty && !inc.contains(where: { $0.firstMatch(in: path, range: r) != nil }) { return false }
        if SearchOptions.globs(exclude).contains(where: { $0.firstMatch(in: path, range: r) != nil }) { return false }
        return true
    }
}

enum WorkspaceSearch {
    static func run(_ ws: Workspace, _ o: SearchOptions) -> [SearchGroup] {
        guard let re = o.expression() else { return [] }
        var groups: [SearchGroup] = []
        var total = 0
        let files = ws.allTextFiles()
        for name in ws.names where o.accepts(name) {
            guard let content = files[name] else { continue }
            var hits: [SearchHit] = []
            for (i, line) in content.components(separatedBy: "\n").enumerated() {
                let ns = line as NSString
                for m in re.matches(in: line, range: NSRange(location: 0, length: ns.length)) where m.range.length > 0 {
                    guard let r = Range(m.range, in: line) else { continue }
                    hits.append(SearchHit(file: name, line: i + 1, text: line, range: r))
                    total += 1
                    if total > 2000 { break }
                }
                if total > 2000 { break }
            }
            if !hits.isEmpty { groups.append(SearchGroup(file: name, hits: hits)) }
            if total > 2000 { break }
        }
        return groups
    }
}

struct SearchResultsPanel: View {
    let ws: Workspace
    let options: SearchOptions
    @Binding var collapsed: Set<String>
    let onGo: (Int, String) -> Void
    @State private var groups: [SearchGroup] = []
    @State private var searched = ""
    
    private var query: String { options.query }
    private var key: String { options.key }
    
    var body: some View {
        let count = groups.reduce(0) { $0 + $1.hits.count }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !query.isEmpty && searched == key {
                    Text(count == 0 ? "No results found. Review your settings for configured exclusions and check your gitignore files."
                         : "\(count) result\(count == 1 ? "" : "s") in \(groups.count) file\(groups.count == 1 ? "" : "s")")
                        .font(.system(size: 13))
                        .foregroundStyle(VS.descFg)
                        .padding(.horizontal, 22).padding(.bottom, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(groups, id: \.file) { g in
                    groupRow(g)
                    if !collapsed.contains(g.file) {
                        ForEach(g.hits) { h in hitRow(h) }
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .task(id: key) {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 150_000_000) }
            if Task.isCancelled { return }
            groups = WorkspaceSearch.run(ws, options)
            searched = key
        }
    }
    
    private func groupRow(_ g: SearchGroup) -> some View {
        let open = !collapsed.contains(g.file)
        let dir = Workspace.parent(g.file)
        return HStack(spacing: 6) {
            Codicon(open ? .chevronDown : .chevronRight, size: 16, color: VS.fg)
            FileIcon(path: g.file)
            Text(Workspace.displayName(g.file)).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            if !dir.isEmpty {
                Text(dir).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("\(g.hits.count)")
                .font(.system(size: 11))
                .foregroundStyle(Color(hex: 0xF8F8F8))
                .padding(.horizontal, 6)
                .frame(minWidth: 18, minHeight: 18)
                .background(Color(hex: 0x616161), in: Capsule())
                .padding(.trailing, 10)
        }
        .padding(.leading, 8)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture {
            if open { collapsed.insert(g.file) } else { collapsed.remove(g.file) }
        }
        .agentControl("search.file:" + g.file, "\(g.file): \(g.hits.count) results" + (open ? " (open)" : " (closed)"),
                      role: "section", selected: open) {
            if open { collapsed.insert(g.file) } else { collapsed.remove(g.file) }
        }
    }
    
    private func hitRow(_ h: SearchHit) -> some View {
        // A piece of the line around the match, with the match highlighted
        let lead = h.text[..<h.range.lowerBound]
        let trimmedLead = String(lead.drop { $0 == " " || $0 == "\t" }.suffix(30))
        let match = String(h.text[h.range])
        let tail = String(h.text[h.range.upperBound...].prefix(80))
        var a = AttributedString(trimmedLead)
        a.foregroundColor = VS.fg
        var m = AttributedString(match)
        m.backgroundColor = Color(hex: 0xEA5C00).opacity(0.33)
        m.foregroundColor = Color.white
        var t = AttributedString(tail)
        t.foregroundColor = VS.fg
        return HStack(spacing: 0) {
            Text(a + m + t).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 8 + 16 + 22)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture { onGo(h.line, h.file) }
        .agentControl("search.hit:\(h.file):\(h.line)", "\(h.file) line \(h.line): " + String(h.text.trimmingCharacters(in: .whitespaces).prefix(80)),
                      role: "item") { onGo(h.line, h.file) }
    }
}

// WATCH of Run and Debug: expressions worked out at every pause (like VS Code), kept between sessions
struct WatchSection: View {
    @ObservedObject var py: PythonRunner
    let values: [WatchValue]
    @State private var adding = ""
    @FocusState private var focused: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(py.watches, id: \.self) { e in
                let v = values.first { $0.expr == e }
                HStack(spacing: 0) {
                    Text(e).foregroundStyle(Color(hex: 0xC586C0))
                    Text(": ").foregroundStyle(VS.fg)
                    Text(v?.value ?? (py.debug == nil ? "not available" : "…"))
                        .foregroundStyle(v?.failed == true || v == nil ? VS.descFg : Color(hex: 0xCE9178))
                    Spacer(minLength: 0)
                    ActionButton(icon: .close, help: "Remove Expression", size: 20, iconSize: 13) { py.removeWatch(e) }
                }
                .font(MonoFont.font(12))
                .lineLimit(1)
                .padding(.leading, 20).padding(.trailing, 8)
                .frame(height: VS.rowHeight)
                .listRow(selected: false)
                .vsContextMenu(agent: "debug.watch:" + e) {
                    [.item("Copy Value") { UIPasteboard.general.string = v?.value ?? "" },
                     .item("Remove Expression", destructive: true) { py.removeWatch(e) }]
                }
            }
            TextField("Add Expression", text: $adding)
                .font(MonoFont.font(12))
                .foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit {
                    py.addWatch(adding)
                    adding = ""
                }
                .agentField("debug.watchInput", "Add Expression (WATCH)", text: $adding,
                            submit: { py.addWatch(adding); adding = "" }, focus: { focused = true })
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(VS.input)
                .overlay(Rectangle().stroke(focused ? VS.accent : VS.inputBorder, lineWidth: 1))
                .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 4)
        }
    }
}
