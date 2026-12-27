import SwiftUI
import UIKit
import Combine
import UniformTypeIdentifiers

// MARK: - Editor group, panel, secondary side bar

extension ContentView {

    // MARK: Editor groups
    
    // One group, or the groups side by side / one above the other / in a 2x2 grid
    func editorGroup(_ width: CGFloat) -> some View {
        LaunchGuard.mark("drawing: editor")
        return AnyView(editorGrid(width))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VS.editor)
            .overlay(alignment: .top) { debugToolbar }
    }
    
    @ViewBuilder private var debugToolbar: some View {
        if py.debug != nil || (py.running && py.debugFile != nil) {
            DebugToolbar(paused: py.debug != nil, canStepBack: py.debug?.canStepBack ?? false) { cmd in
                if cmd == "stop" {
                    py.stop()
                } else if cmd == "restart" {
                    py.stop()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { debugTapped() }
                } else {
                    py.debugCommand(cmd)
                }
            }
            .padding(.top, 4)
        }
    }
    
    // The groups share the room by their weights (like the split terminals); the lines between them are
    // sashes: drag to resize, double tap to make them equal again
    @ViewBuilder private func editorGrid(_ width: CGFloat) -> some View {
        if groups.count <= 1 {
            groupPane(0)
                .padding(.horizontal, centeredMargin(width))
                .overlay { centeredLines(width) }
        } else {
            GeometryReader { geo in
                AnyView(splitGroups(geo.size))
            }
        }
    }

    private func splitGroups(_ size: CGSize) -> AnyView {
        let n = groups.count
        if editorLayout == .grid && n == 4 && size.width >= 2 * ContentView.minGroup && size.height >= 2 * 130 {
            let cw = max(120, min(size.width - 121, (size.width - 1) * gridSplit.width))
            let rh = max(90, min(size.height - 91, (size.height - 1) * gridSplit.height))
            return AnyView(VStack(spacing: 0) {
                HStack(spacing: 0) {
                    groupPane(0).frame(width: cw)
                    gridColumnLine(size.width, index: 1)
                    groupPane(1)
                }
                .frame(height: rh)
                gridRowLine(size.height)
                HStack(spacing: 0) {
                    groupPane(2).frame(width: cw)
                    gridColumnLine(size.width, index: 2)
                    groupPane(3)
                }
            })
        }
        // side by side (or one above the other, if chosen); too narrow: the other way; no room at all: only the group in use
        let way = SplitWay.choose(n, width: size.width, height: size.height, minWidth: ContentView.minGroup, minHeight: 130,
                                  preferRows: editorLayout == .twoRows)
        let rows = way == .rows
        let all = Array(groups.enumerated())
        let shown = way == .activeOnly ? all.filter { $0.offset == focusedGroup } : all
        let bar: CGFloat = way == .activeOnly ? 26 : 0
        let ids = shown.map(\.element.id)
        let total = max(0.001, ids.reduce(CGFloat(0)) { $0 + groupWeight($1) })
        let usable = max(1, (rows ? size.height : size.width) - CGFloat(max(0, shown.count - 1)))
        let sizes = SplitWay.shares(usable, ids.map { groupWeight($0) }, min: rows ? 90 : 120)
        // the same views in every arrangement: the cursor and Undo stay when the iPad turns
        let place = rows ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return AnyView(VStack(spacing: 0) {
            place {
                ForEach(Array(shown.enumerated()), id: \.element.element.id) { k, g in
                    if k > 0 {
                        AnyView(groupLine(ids[k - 1], ids[k], rows: rows, total: total, usable: usable, index: k))
                    }
                    groupPane(g.offset)
                        .frame(width: rows ? nil : sizes[k], height: rows ? sizes[k] : nil)
                        .clipped()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if way == .activeOnly { hiddenGroupsBar.frame(height: bar) }
        })
    }

    static let minGroup: CGFloat = 260           // an editor group: about 25 characters

    private func groupTitle(_ i: Int) -> String {
        let number = String(i + 1) + ". "
        if let s = activeSpecial(of: i) { return number + s.title }
        if let n = activeName(of: i) { return number + Workspace.displayName(n) }
        return number + "Empty"
    }

    // only one group fits: which one, and the menu to see the others
    private var hiddenGroupsBar: some View {
        HStack(spacing: 6) {
            MenuButton(id: "editor.groups", agentLabel: "Editor groups (only one fits in the window)", items: {
                groups.indices.map { i in
                    VSMenuItem.item(groupTitle(i), checked: i == focusedGroup) { focusGroup(i) }
                }
            }) { open in
                HStack(spacing: 4) {
                    Codicon(.splitHorizontal, size: 14)
                    Text("Editor \(focusedGroup + 1) of \(groups.count)").font(.system(size: 12)).foregroundStyle(VS.fg)
                    Codicon(.chevronDown, size: 12)
                }
                .padding(.horizontal, 8).frame(height: 22)
                .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background(VS.tabsBar)
        .overlay(alignment: .top) { VS.border.frame(height: 1) }
    }

    private func groupWeight(_ id: UUID) -> CGFloat { groupWeights[id] ?? 1 }

    // the line between two groups (editorGroup.border of VS Code), with its sash
    private func groupLine(_ first: UUID, _ second: UUID, rows: Bool, total: CGFloat, usable: CGFloat, index: Int) -> some View {
        Rectangle()
            .fill(VS.border)
            .frame(width: rows ? nil : 1, height: rows ? 1 : nil)
            .overlay {
                Sash(axis: rows ? .horizontal : .vertical, onChange: { d in
                    if groupSashStart == nil { groupSashStart = (groupWeight(first), groupWeight(second)) }
                    guard let st = groupSashStart else { return }
                    let a = st.0, b = st.1
                    let minW = total * 0.12
                    let na = min(max(minW, a + d * total / usable), a + b - minW)
                    groupWeights[first] = na
                    groupWeights[second] = a + b - na
                }, onEnd: { groupSashStart = nil },
                onDoubleTap: {
                    let sum = groupWeight(first) + groupWeight(second)
                    groupWeights[first] = sum / 2
                    groupWeights[second] = sum / 2
                },
                agentID: "sash.editorGroup.\(index)",
                agentLabel: "Line between editor groups \(index) and \(index + 1)")
            }
            .zIndex(1)
    }

    // the 2x2 grid: one width for both columns, one height for both rows
    private func gridColumnLine(_ width: CGFloat, index: Int) -> some View {
        Rectangle()
            .fill(VS.border)
            .frame(width: 1)
            .overlay {
                Sash(axis: .vertical, onChange: { d in
                    if gridSashStart == nil { gridSashStart = gridSplit.width }
                    let f = (gridSashStart ?? 0.5) + d / max(1, width)
                    gridSplit.width = min(max(f, 0.12), 0.88)
                }, onEnd: { gridSashStart = nil },
                onDoubleTap: { gridSplit.width = 0.5 },
                agentID: index == 1 ? "sash.editorGrid.columns" : "sash.editorGrid.columns.\(index)",
                agentLabel: "Line between the columns of the editor grid")
            }
            .zIndex(1)
    }

    private func gridRowLine(_ height: CGFloat) -> some View {
        Rectangle()
            .fill(VS.border)
            .frame(height: 1)
            .overlay {
                Sash(axis: .horizontal, onChange: { d in
                    if gridSashStart == nil { gridSashStart = gridSplit.height }
                    let f = (gridSashStart ?? 0.5) + d / max(1, height)
                    gridSplit.height = min(max(f, 0.12), 0.88)
                }, onEnd: { gridSashStart = nil },
                onDoubleTap: { gridSplit.height = 0.5 },
                agentID: "sash.editorGrid.rows",
                agentLabel: "Line between the rows of the editor grid")
            }
            .zIndex(1)
    }
    
    // Pieces wrapped in AnyView: the type of the whole editor (every kind of tab, panel, overlay)
    // had grown so deep that Swift ran out of stack while building it at launch (a crash in
    // groupPane, "stack size exceeded"); AnyView cuts the type into small pieces
    private func groupPane(_ i: Int) -> AnyView {
        let focused = i == focusedGroup
        let names = openNames(of: i)
        let active = activeName(of: i)
        let special: SpecialTab? = activeSpecial(of: i)
        let hasTabs = !names.isEmpty || hasSpecials(i)
        return AnyView(VStack(spacing: 0) {
            if hasTabs {
                AnyView(tabsBar(i, names: names, active: active, focused: focused))
                if special == nil, let n = active { AnyView(breadcrumbs(n, focused: focused)) }
            }
            AnyView(groupContent(i, name: active, special: special, focused: focused))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VS.editor)
        .overlay {
            // a tab dragged over the group (editorGroup.dropBackground)
            if dropTarget == i {
                Color(hex: 0x53595D).opacity(0.5).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { focusGroup(i) }))
    }

    // MARK: Tabs (35 pt, compact 22)

    private func tabsBar(_ i: Int, names: [String], active: String?, focused: Bool) -> some View {
        HStack(spacing: 0) {
            // The tabs take all the room up to the editor actions, and scroll when they don't fit
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(names, id: \.self) { n in
                            fileTab(n, group: i, active: active, focused: focused)
                        }
                        ForEach(specials(of: i)) { s in
                            specialTab(s, group: i, focused: focused)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: active) { _, n in
                    if let n = n { withAnimation { proxy.scrollTo(n) } }
                }
                .onAppear {
                    if let n = active { proxy.scrollTo(n) }
                }
                // less room (the chat opens): the active tab stays in sight. A moment later, and again after the
                // animation: here the bar still has its old width, so scrollTo moved nothing
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
                    for wait in [0.05, 0.35] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                            if let n = activeSpecial(of: i)?.rawValue ?? active { proxy.scrollTo(n) }
                        }
                    }
                }
            }
            .layoutPriority(1)
            if LaunchOptions.current.newTabButton { newTabButton(i) }
            editorActions(i, focused: focused)
                .padding(.horizontal, 6)
                .frame(maxHeight: .infinity)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(height: VS.editorTabHeight)
        // the line under the inactive tabs and the empty part of the bar (the active tab covers it)
        .background(alignment: .bottom) { VS.border.frame(height: 1) }
        .background(VS.tabsBar)
        .onDrop(of: [UTType.plainText], isTargeted: dropBinding(i)) { providers in
            acceptTabDrop(providers, to: i)
        }
        // computer use: Claude drops a tab here (drag editor.tab:… to editor.tabs.N)
        .agentControl("editor.tabs.\(i + 1)", "Tab bar of editor group \(i + 1) (drop a tab here to move it)",
                      role: "dropzone", drop: { agentTabDrop($0, to: i) }, action: nil)
    }

    // a tab dragged by Claude: "tab:<group>\n<name>"
    func agentTabDrop(_ payload: String, to i: Int) -> Bool {
        guard payload.hasPrefix("tab:"), let tab = EditorTabDrag.parse(String(payload.dropFirst(4))) else { return false }
        if tab.group == i { return false }
        if tab.name.hasPrefix("special:"), let s = SpecialTab(rawValue: String(tab.name.dropFirst(8))) {
            moveSpecial(s, from: tab.group, to: i)
        } else {
            moveTab(tab.name, from: tab.group, to: i)
        }
        return true
    }
    
    // Cheat Sheet, Keyboard Shortcuts, settings.json…: a tab like the others (drag, split, long press)
    private func specialTab(_ s: SpecialTab, group i: Int, focused: Bool) -> some View {
        EditorTab(title: s == .browser ? (BrowserStore.shared.active?.displayTitle ?? s.title) : s.title,
                  active: activeSpecial(of: i) == s, hasError: false,
                  groupFocused: focused,
                  icon: { specialIcon(s) },
                  onSelect: {
                      focusGroup(i)
                      activeSpecial = s
                  },
                  onClose: { closeSpecial(s, in: i) },
                  agentID: "editor.tab:" + s.rawValue,
                  agentDrag: "tab:\(i)\nspecial:" + s.rawValue,
                  agentDrop: { agentTabDrop($0, to: i) })
            .id(s.rawValue)
            .onDrag { EditorTabDrag.provider(group: i, name: "special:" + s.rawValue) }
            .vsContextMenu(agent: "editor.tab:" + s.rawValue) { specialTabMenu(s, group: i) }
    }

    // the icon of a special tab: a codicon, or the SF Symbol of an extension's view
    private func specialIcon(_ s: SpecialTab) -> AnyView {
        if case .ext(let id) = s {
            return AnyView(ExtSymbol(name: extensions.views.first { $0.id == id }?.icon ?? "", size: 16))
        }
        return AnyView(Codicon(s.icon, size: 16, color: VS.fg))
    }

    // a view of an extension in the editor area (createWebviewPanel / location "editor")
    private func extEditorView(_ id: String) -> some View {
        Group {
            if let v = extensions.views.first(where: { $0.id == id && $0.location == "editor" }) {
                ExtViewContent(view: v, host: extensions)
            } else {
                Text("The extension of this view isn't running.").font(.system(size: 13)).foregroundStyle(VS.descFg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(VS.editor)
    }

    private func specialTabMenu(_ s: SpecialTab, group i: Int) -> [VSMenuItem] {
        var list: [VSMenuItem] = []
        list.append(.item("Close", "⌘W") { closeSpecial(s, in: i) })
        list.append(.item("Close Others", enabled: openNames(of: i).count + specials(of: i).count > 1) {
            for o in specials(of: i) where o != s { closeSpecial(o, in: i) }
            closeTabs(openNames(of: i), in: i)
        })
        list.append(.separator)
        list.append(.item("Split Right") { specialToSide(s, from: i) })
        if groups.count > 1 {
            list.append(.item("Move into Next Group", enabled: i + 1 < groups.count) { moveSpecial(s, from: i, to: i + 1) })
            list.append(.item("Move into Previous Group", enabled: i > 0) { moveSpecial(s, from: i, to: i - 1) })
        }
        return list
    }

    private func fileTab(_ n: String, group i: Int, active: String?, focused: Bool) -> some View {
        let isActive = activeSpecial(of: i) == nil && active == n
        return EditorTab(title: Workspace.displayName(n),
                         active: isActive,
                         hasError: py.errorLine != nil && py.errorFile == n,
                         groupFocused: focused,
                         icon: { FileIcon(path: n) },
                         onSelect: { selectTab(n, in: i) },
                         onClose: { closeTab(n, in: i) },
                         agentID: "editor.tab:" + n,
                         agentDrag: "tab:\(i)\n" + n,
                         agentDrop: { agentTabDrop($0, to: i) })
            .id(n)
            .onDrag { EditorTabDrag.provider(group: i, name: n) }
            .vsContextMenu(agent: "editor.tab:" + n) { tabMenu(n, group: i) }
    }
    
    // MARK: Dragging tabs between groups
    
    private func dropBinding(_ i: Int) -> Binding<Bool> {
        Binding(get: { dropTarget == i },
                set: { on in
            if on { dropTarget = i } else if dropTarget == i { dropTarget = nil }
        })
    }
    
    private func acceptTabDrop(_ providers: [NSItemProvider], to i: Int) -> Bool {
        // the item keeps its name in the drag; if it gets lost, the text "group\nfile" says it all the same
        guard let p = providers.first(where: { $0.suggestedName == EditorTabDrag.name })
                ?? providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String else { return }
            guard let tab = EditorTabDrag.parse(s) else {
                // a file dragged from Explorer opens in this group
                DispatchQueue.main.async {
                    dropTarget = nil
                    guard ExplorerDrag.shared.path == s, ws.isListed(s) else { return }
                    ExplorerDrag.shared.finish()
                    focusGroup(i)
                    openOther(s)
                }
                return
            }
            DispatchQueue.main.async {
                dropTarget = nil
                if tab.name.hasPrefix("special:"), let s = SpecialTab(rawValue: String(tab.name.dropFirst(8))) {
                    moveSpecial(s, from: tab.group, to: i)
                } else {
                    moveTab(tab.name, from: tab.group, to: i)
                }
            }
        }
        return true
    }
    
    private func tabMenu(_ n: String, group i: Int) -> [VSMenuItem] {
        let names = openNames(of: i)
        var list: [VSMenuItem] = []
        list.append(.item("Close", "⌘W") { closeTab(n, in: i) })
        list.append(.item("Close Others", enabled: names.count > 1) {
            closeTabs(names.filter { $0 != n }, in: i)
        })
        list.append(.item("Close All") { closeTabs(names, in: i) })
        list.append(.separator)
        list.append(.item("Split Right") { openToSide(n, from: i) })
        if groups.count > 1 {
            list.append(.item("Move into Next Group", enabled: i + 1 < groups.count) { moveTab(n, from: i, to: i + 1) })
            list.append(.item("Move into Previous Group", enabled: i > 0) { moveTab(n, from: i, to: i - 1) })
        }
        list.append(.separator)
        if SyntaxLanguage.of(n) == .html {
            list.append(.item("Open in Integrated Browser") { BrowserStore.shared.openWorkspaceFile(n, ws: ws) })
        }
        list.append(.item("Copy Path") { UIPasteboard.general.string = n })
        list.append(.item("Reveal in Explorer View") {
            ws.reveal(n)
            sideView = .explorer
            withAnimation { showSidebar = true }
        })
        list.append(.separator)
        list.append(.item("Share…") { shareFile(n) })
        return list
    }

    // Run ▷ ⌄ · split (PDF) · ··· — the editor actions at the right of the tabs
    // "+" after the tabs (like the new-tab button of VS Code): a new file, Markdown, notebook, chat, page
    private func newTabButton(_ i: Int) -> some View {
        MenuButton(id: "editor.new.\(i)", agentLabel: "New… (file, Markdown, notebook, chat, page)", items: { newTabMenu(i) }) { open in
            Codicon(.add, size: 16)
                .frame(width: 26, height: min(26, VS.editorTabHeight))
                .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .help("New…")
        .padding(.leading, 2)
    }

    private func newTabMenu(_ i: Int) -> [VSMenuItem] {
        var m: [VSMenuItem] = []
        m.append(.item("Python File…") { askNewFile("py", group: i) })
        m.append(.item("Markdown File…") { askNewFile("md", group: i) })
        m.append(.item("Jupyter Notebook…") { askNewFile("ipynb", group: i) })
        m.append(.item("Web Page (HTML)…") { askNewFile("html", group: i) })
        m.append(.item("Text File…") { askNewFile("txt", group: i) })
        m.append(.item("Other File…") { askNewFile(group: i) })
        m.append(.separator)
        m.append(.item("AI Chat") {
            chat.newChat()
            openChat()
        })
        m.append(.item("Browser Tab") {
            focusGroup(i)
            BrowserStore.shared.newPage()
            openSpecial(.browser)
        })
        return m
    }

    private func editorActions(_ i: Int, focused: Bool) -> some View {
        HStack(spacing: 2) {
            if focused && activeSpecial == nil, let n = ws.activeName,
               remote.isConnected ? RemoteSession.canRun(n) : Workspace.isRunnable(n) {
                runAction
            }
            if focused && activeSpecial == nil, let n = ws.activeName, isWebFile(n) {
                ActionButton(icon: .openPreview, help: "Show Preview (⇧⌘V)", active: previewVisible, agentID: "editor.preview") {
                    toggleLivePreview()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            if focused && activeSpecial == nil, let n = ws.activeName {
                ForEach(extEditorButtons(n)) { b in
                    ExtIconButton(agentID: "editor.ext:" + b.id, icon: b.icon, help: b.tooltip) {
                        extensions.run(command: b.command, args: [n])
                    }
                }
            }
            MenuButton(id: "editor.more.\(i)", alignRight: true, agentLabel: "More Actions… of the editor", items: { editorMoreMenu(i) }) { open in
                Codicon(.ellipsis, size: 16)
                    .frame(width: 22, height: 22)
                    .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5))
            }
            .help("More Actions…")
        }
    }

    @ViewBuilder private var runAction: some View {
        if remote.running {
            ActionButton(icon: .debugStop, help: "Stop (⇧F5)", color: VS.debugRed, agentID: "editor.stop") { remote.stop() }
        } else if py.running {
            ActionButton(icon: .debugStop, help: "Stop (⇧F5)", color: VS.debugRed, agentID: "editor.stop") { py.stop() }
        } else if py.waitingToRun {
            // Run pressed while Python loads: it starts by itself; tapping here cancels it
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini).scaleEffect(0.7)
                ActionButton(icon: .debugStop, help: "Waiting for Python to start the program: tap to cancel",
                             color: VS.warningFg, agentID: "editor.stop") { py.cancelPendingRun() }
            }
        } else if py.loadFailed {
            ActionButton(icon: .refresh, help: "Python couldn't be loaded: retry", color: VS.warningFg, agentID: "editor.retry") { py.reload() }
        } else {
            HStack(spacing: 0) {
                ActionButton(icon: .play, help: runTitle(ws.activeName) + " (⌘R)", enabled: canRunActive, agentID: "editor.run") { runTapped() }
                MenuButton(id: "editor.run", alignRight: true, agentLabel: "Run or Debug (options)", items: runMenu) { open in
                    Codicon(.chevronDown, size: 14, color: canRunActive ? VS.fg : VS.fg.opacity(0.4))
                        .frame(width: 16, height: 22)
                        .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
    }

    private func runMenu() -> [VSMenuItem] {
        var list: [VSMenuItem] = [
            .item(runTitle(ws.activeName), "⌘R", enabled: canRunActive) { runTapped() },
            .item(debugTitle, "F5", enabled: canDebugActive) { debugTapped() }
        ]
        if settings.vizEnabled {
            list.append(.item("Visualize Step by Step", "⌥⌘V", enabled: canVisualizeActive) { visualizeTapped() })
        }
        return list
    }

    private func editorMoreMenu(_ i: Int) -> [VSMenuItem] {
        var list: [VSMenuItem] = []
        let focused = i == focusedGroup
        if focused && ws.activeName != nil && activeSpecial == nil {
            list.append(.item("Find", "⌘F") { editor.find.open(replace: false) })
            list.append(.item("Replace", "⌥⌘F") { editor.find.open(replace: true) })
            list.append(.item("Share…") { shareFile() })
            list.append(.separator)
        }
        list.append(.item("Split Editor", "⌘\\") {
            focusGroup(i)
            splitEditor()
        })
        if groups.count > 1 {
            list.append(.item("Close Group") { closeGroup(i) })
        }
        list.append(.separator)
        for l in EditorLayout.allCases {
            list.append(.item("Layout: \(l.title)", checked: editorLayout == l) { setLayout(l) })
        }
        list.append(.separator)
        list.append(.item("Symbol Bar (touch)", checked: showSymbols) { perform(.toggleSymbols) })
        list.append(.separator)
        // items of the extensions (they get the active file)
        let file = activeSpecial == nil ? ws.activeName ?? "" : ""
        let extItems = extensions.menuEntries.filter { $0.location == "editor/more" && (file.isEmpty ? $0.files.isEmpty : $0.fits(file, folder: false)) }
        if !extItems.isEmpty {
            for e in extItems { list.append(.item(e.title) { extensions.run(command: e.command, args: [file]) }) }
            list.append(.separator)
        }
        let names = openNames(of: i)
        let canClose = !names.isEmpty || hasSpecials(i)
        list.append(.item("Close All", enabled: canClose) {
            for sp in specials(of: i) { closeSpecial(sp, in: i) }
            closeTabs(names, in: i)
        })
        return list
    }

    private func outputChannels() -> [VSMenuItem] {
        [VSMenuItem.item("Python", checked: extensions.activeOutput == nil) { extensions.activeOutput = nil }]
            + extensions.outputNames.map { n in
                VSMenuItem.item(n, checked: extensions.activeOutput == n) { extensions.activeOutput = n }
            }
    }

    // the buttons of the extensions in the editor title bar (only for their language, if they said one)
    private func extEditorButtons(_ file: String) -> [ExtButton] {
        let lang = SyntaxLanguage.of(file).rawValue
        let ext = Workspace.ext(file)
        return extensions.buttons.filter { b in
            b.location == "editor" && (b.language.isEmpty || b.language == lang || b.language == ext)
        }
    }

    // MARK: Breadcrumbs (22 pt)
    
    // A group that is not focused doesn't follow the cursor (it shows the file only)
    static let restingCursor = CursorStatus()
    
    private func breadcrumbs(_ n: String, focused: Bool) -> some View {
        let w = ws
        return Breadcrumbs(folder: ws.folderTitle, path: n,
                           cursor: focused ? editor.cursor : ContentView.restingCursor,
                           content: { w.content(of: n) })
    }
    
    // MARK: Editor content

    @ViewBuilder private func groupContent(_ i: Int, name: String?, special: SpecialTab?, focused: Bool) -> some View {
        let _ = LaunchGuard.mark("drawing: editor content")
        if let s = special {
            switch s {
            case .settings: SettingsOverlay(embedded: true, onOpen: { openSpecial($0) }) { closeSpecial(.settings) }
            case .cheatSheet: CheatSheetOverlay(embedded: true) { closeSpecial(.cheatSheet) }
            case .keybindings: KeyboardShortcutsView { openSpecial(.keybindingsJSON) }
            case .settingsJSON:
                JSONFileTab(fileName: "settings.json", load: { SettingsJSON.export() },
                            save: { SettingsJSON.apply($0) })
            case .keybindingsJSON:
                JSONFileTab(fileName: "keybindings.json", load: { Keybindings.shared.json() },
                            save: { Keybindings.shared.apply(json: $0) })
            case .skill(let id):
                JSONFileTab(fileName: "SKILL.md of " + (id.split(separator: "/").last.map(String.init) ?? id), icon: .wand, iconColor: VS.accent,
                            load: { SkillStore.shared.source(id) }, save: { SkillStore.shared.save(id, $0) })
                    .id(id)
            case .browser:
                BrowserView(store: BrowserStore.shared, onAddToChat: { text in
                    chat.attach("Browser page", text)
                    openChat()
                }, onCloseLast: { closeSpecial(.browser, in: i) })
            case .ext(let id):
                AnyView(extEditorView(id))
            }
        } else if let name = name, !Workspace.isText(name) {
            // images, audio, archives, binaries, unknown extensions (FileViewer.swift)
            FileViewer(path: name, ws: ws)
        } else if let name = name, ws.loading.contains(name) {
            // the file is still in iCloud: the app stays usable while it's downloaded
            VStack(spacing: 10) {
                ProgressView()
                Text("Downloading \(Workspace.displayName(name)) from iCloud…")
                    .font(.system(size: 13)).foregroundColor(VS.fg.opacity(0.8))
                Text("It opens by itself when it's ready.")
                    .font(.system(size: 12)).foregroundColor(VS.fg.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VS.editor)
            .agentControl("editor.loading:\(name)", "Downloading \(Workspace.displayName(name)) from iCloud", role: "text", enabled: false, action: nil)
        } else if let name = name, Workspace.ext(name) == "ipynb", !ws.notebooksAsText.contains(name) {
            // Jupyter notebook: cells, outputs, its own variables
            NotebookHost(name: name, ws: ws, py: py, openAsText: { ws.notebooksAsText.insert(name) })
                .id("nb#\(name)#\(ws.reloadToken)")
                .simultaneousGesture(TapGesture().onEnded { focusGroup(i) })
        } else if let name = name {
            VStack(spacing: 0) {
                AnyView(codeEditor(name, group: i, focused: focused))
                    .overlay(alignment: .topTrailing) {
                        if focused { FindOverlay(model: editor.find) }
                    }
                if showSymbols && focused { AnyView(symbolBar) }
            }
        } else {
            startPage(i)
                .onDrop(of: [UTType.plainText], isTargeted: dropBinding(i)) { providers in
                    acceptTabDrop(providers, to: i)
                }
        }
    }

    private func codeEditor(_ name: String, group i: Int, focused: Bool) -> some View {
        LaunchGuard.mark("drawing: code editor")
        let gid = groups.indices.contains(i) ? groups[i].id.uuidString : "0"
        return CodeEditor(text: ws.binding(for: name),
                   breakpoints: ws.bps(for: name),
                   currentLine: py.debugFile == name ? py.debug?.line : nil,
                   errorLine: py.errorFile == name ? py.errorLine : nil,
                   readOnly: py.debugFile == name || live.readOnly,
                   plainText: SyntaxLanguage.of(name) != .python,
                   language: SyntaxLanguage.of(name),
                   inlineNotes: (settings.inlineProblems ? lint.notes(ws.fileKey(name)).merging(extensions.diagnosticNotes(name)) { l, e in l } : [:])
                       .merging(extensions.notes(for: name)) { _, e in e }
                       .merging(live.notes(for: name)) { a, _ in a }
                       .merging(claudeActivity.notes(for: name)) { _, c in c }
                       .merging(settings.inlineProblems ? tests.notes(for: name) : [:]) { _, t in t },
                   codeLenses: extensions.lenses(for: name),
                   testMarks: tests.marks(for: name),
                   coverage: tests.coverageMarks(for: name),
                   extHighlights: extensions.highlights(for: name),
                   fileName: name,
                   controller: editor,
                   // the margin: on the ▶ of a test it runs that test (like VS Code), elsewhere a breakpoint
                   onToggleBreakpoint: { line in
                       if let id = tests.testID(atLine: line, in: name) { tests.run([id]) } else { ws.toggleBreakpoint(name, line: line) }
                   },
                   onEditingChange: { editing in handleEditing(editing) },
                   onEdit: {
            if py.errorFile == name { py.clearError() }
            if Workspace.isPython(name) { lint.schedule(ws.fileKey(name), ws.content(of: name), py) }
            if TestScanner.isTestFile(name) { tests.scheduleScan() }
            tests.fileEdited(name)
            let w = ws
            LocalHistory.shared.noteEdit(w.fileKey(name)) { w.content(of: name) }
            CodingStats.shared.noteActivity()
            git.scheduleStatus(w)
        },
                   focused: focused,
                   onFocus: { focusGroup(i) },
                   gitBase: git.isLinked ? git.headTextForDisplay(name) : nil)
        // computer use: the code area (tap_point in it places the cursor; in the margin, a breakpoint)
        .agentControl("editor.code:" + name, "Code of \(Workspace.displayName(name)) — tap_point places the cursor, the left margin sets breakpoints",
                      role: "editor", selected: focused) {
            focusGroup(i)
            _ = editor.textView?.becomeFirstResponder()
        }
        .vsContextMenu(agent: "editor.code:" + name) {
            if !focused { focusGroup(i) }
            return codeMenu(name)
        }
        .id("\(gid)#\(name)#\(ws.reloadToken)")
    }

    // Right click (or long press) in the code: the menu of VS Code
    private func codeMenu(_ name: String) -> [VSMenuItem] {
        let tv = editor.textView
        let selected = (tv?.selectedRange.length ?? 0) > 0
        let editable = tv?.isEditable ?? false
        func send(_ s: Selector) {
            guard let t = editor.textView else { return }
            t.becomeFirstResponder()
            UIApplication.shared.sendAction(s, to: t, from: nil, for: nil)
        }
        var m: [VSMenuItem] = []
        m.append(.item("Go to Definition") { goToDefinition() })
        m.append(.item("Go to Symbol in Editor…") { ExtraCommand.goToSymbol.send() })
        m.append(.separator)
        m.append(.item("Quick Fix…", "⌘.") { quickFix() })
        m.append(.item("Select All Occurrences", "⇧⌘L", enabled: editable) {
            (editor.textView as? CodeTextView)?.selectAllOccurrences()
        })
        m.append(.item("Format Document", "⇧⌥F", enabled: editable) { formatDocument() })
        m.append(.item("Toggle Line Comment", "⌘/", enabled: editable) { editor.toggleComment() })
        m.append(.separator)
        m.append(.item("Cut", "⌘X", enabled: editable && selected) { send(#selector(UIResponderStandardEditActions.cut(_:))) })
        m.append(.item("Copy", "⌘C", enabled: selected) { send(#selector(UIResponderStandardEditActions.copy(_:))) })
        m.append(.item("Paste", "⌘V", enabled: editable && UIPasteboard.general.hasStrings) {
            send(#selector(UIResponderStandardEditActions.paste(_:)))
        })
        m.append(.item("Select All", "⌘A") { send(#selector(UIResponderStandardEditActions.selectAll(_:))) })
        m.append(.separator)
        if canRunActive && ws.activeName == name { m.append(.item(runTitle(name)) { runTapped() }) }
        m.append(.item("Add File to Chat") { attachToChat(name) })
        m.append(.separator)
        m.append(.item("Command Palette…", "⇧⌘P") { ExtraCommand.commandPalette.send() })
        return m
    }

    // "Add File to Chat" (Explorer, the code): the file is attached to the next question
    func attachToChat(_ path: String) {
        chat.addFile(path)
        openChat()
    }

    // The empty editor: the list of shortcuts of VS Code (without its logo)
    private func startPage(_ i: Int) -> some View {
        StartPage(recent: Array(ws.recentFiles.filter { ws.isListed($0) }.prefix(6)),
                  onNew: { focusGroup(i); perform(.newFile) },
                  onOpenFolder: { perform(.openFolder) },
                  onGoToFile: { focusGroup(i); ExtraCommand.quickOpen.send() },
                  onGuide: { howTo.shown = true },
                  onCheatSheet: settings.cheatEnabled ? { focusGroup(i); openSpecial(.cheatSheet) } : nil,
                  onOpen: { p in focusGroup(i); activate(p) })
    }

    // MARK: Symbol bar (for touch typing; off by default when a keyboard is attached)

    private static let symbolKeys: [(String, String, Int)] = [
        ("⇥", "    ", 0), ("( )", "()", 1), ("[ ]", "[]", 1), ("{ }", "{}", 1),
        ("\" \"", "\"\"", 1), ("' '", "''", 1), (":", ":", 0), ("#", "#", 0),
        ("=", "=", 0), ("_", "_", 0), ("+", "+", 0), ("-", "-", 0), ("*", "*", 0),
        ("/", "/", 0), ("<", "<", 0), (">", ">", 0), (",", ",", 0), (".", ".", 0)
    ]

    private var symbolBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(ContentView.symbolKeys.indices, id: \.self) { i in
                    let k = ContentView.symbolKeys[i]
                    Button {
                        if k.0 == "⇥" { editor.tab() } else { editor.insert(k.1, back: k.2) }
                    } label: {
                        Text(k.0)
                            .font(MonoFont.font(14))
                            .foregroundStyle(VS.fg)
                            .frame(minWidth: 34, minHeight: 26)
                            .background(VS.input, in: RoundedRectangle(cornerRadius: 3))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(VS.inputBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .agentControl("symbol:" + k.0, k.0 == "⇥" ? "Symbol bar: Tab (indent)" : "Symbol bar: insert \(k.1)") {
                        if k.0 == "⇥" { editor.tab() } else { editor.insert(k.1, back: k.2) }
                    }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
        }
        .background(VS.tabsBar)
        .overlay(alignment: .top) { VS.border.frame(height: 1) }
    }

    // MARK: Panel (PROBLEMS · TERMINAL)

    func panelView(_ f: WindowFrames) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // like VS Code: only the tabs that don't fit go in "…", from the last one; the active one stays
                ViewThatFits(in: .horizontal) {
                    panelTabs(PanelTab.allCases.count + extPanelViews.count)
                    if !extPanelViews.isEmpty { panelTabs(PanelTab.allCases.count) }
                    panelTabs(5)
                    panelTabs(4)
                    panelTabs(3)
                    panelTabs(2)
                    panelTabs(1)
                    panelTabs(0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                panelActions(f)
                    .fixedSize()
                    .layoutPriority(-1)
            }
            .padding(.leading, 8).padding(.trailing, 8)
            .frame(height: VS.titleBarHeight)
            panelContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(VS.panel)
        .edgeLine(panelEdge(f.position), !VS.modern)
    }

    // The first `count` tabs of the panel (then the views of the extensions), the active one, and "…" with the others
    private func panelTabs(_ count: Int) -> some View {
        let shown = Array(PanelTab.allCases.prefix(count))
        let ext = Array(extPanelViews.prefix(max(0, count - PanelTab.allCases.count)))
        let activeExt = panelTab == .ext ? extPanelViews.first { $0.id == extensions.activePanel } : nil
        let hidden = shown.count < PanelTab.allCases.count || ext.count < extPanelViews.count
        return HStack(spacing: 0) {
            ForEach(shown, id: \.self) { t in panelTabLabel(t) }
            if panelTab != .ext, !shown.contains(panelTab) { panelTabLabel(panelTab) }
            ForEach(ext) { v in extPanelTabLabel(v) }
            if let v = activeExt, !ext.contains(where: { $0.id == v.id }) { extPanelTabLabel(v) }
            if hidden {
                MenuButton(id: "panel.more", agentLabel: "More Views of the panel", items: { panelOverflow(shown, ext) }) { open in
                    Codicon(.ellipsis, size: 16)
                        .frame(width: 22, height: 22)
                        .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                }
                .help("More Views")
            }
        }
        .fixedSize()
    }

    private func panelTabLabel(_ t: PanelTab) -> some View {
        PanelTabLabel(title: t.title, active: panelTab == t,
                      badge: t == .problems && py.errorLine != nil ? "1"
                        : (t == .testResults && tests.failedCount > 0 ? "\(tests.failedCount)" : nil)) { panelTab = t; freeThePanel() }
            .agentControl("panel.tab:" + t.rawValue, t.title, role: "tab", selected: panelTab == t) { panelTab = t; freeThePanel() }
    }
    
    private func panelOverflow(_ shown: [PanelTab], _ ext: [ExtView]) -> [VSMenuItem] {
        PanelTab.allCases.filter { $0 != panelTab && !shown.contains($0) }.map { t in
            VSMenuItem.item(t.title.capitalized) { panelTab = t }
        } + extPanelViews.filter { v in
            !(panelTab == .ext && extensions.activePanel == v.id) && !ext.contains { $0.id == v.id }
        }.map { v in
            VSMenuItem.item(v.title) { showExtPanel(v.id) }
        }
    }

    // the views of the extensions in the bottom panel
    private var extPanelViews: [ExtView] { extensions.views.filter { $0.location == "panel" } }

    private func showExtPanel(_ id: String) {
        extensions.activePanel = id
        panelTab = .ext
    }

    private func extPanelTabLabel(_ v: ExtView) -> some View {
        let active = panelTab == .ext && extensions.activePanel == v.id
        return PanelTabLabel(title: v.title.uppercased(), active: active, badge: nil) { showExtPanel(v.id) }
            .agentControl("panel.tab:ext:" + v.id, v.title + " (extension)", role: "tab", selected: active) { showExtPanel(v.id) }
    }
    
    @ViewBuilder private func panelActions(_ f: WindowFrames) -> some View {
        HStack(spacing: 4) {
            switch panelTab {
            case .terminal:
                // the active terminal, New (+), Split, Kill, Clear (like VS Code)
                TerminalPanelActions(terms: terms, py: py, primaryTitle: terminalTitle, compact: f.panel.width < 420,
                                     onNew: { newTerminal() }, onNewSSH: { newSSHTerminal() }, onSplit: { splitTerminal() },
                                     onKill: { killActiveTerminal() }, onClear: { clearActiveTerminal() })
            case .output:
                // the channel shown: Python (the app) or one of the extensions, like the menu of VS Code
                MenuButton(id: "output.channel", alignRight: true, agentLabel: "OUTPUT channel: " + (extensions.activeOutput ?? "Python"),
                           items: { outputChannels() }) { open in
                    HStack(spacing: 4) {
                        Codicon(.output, size: 14, color: VS.fg)
                        Text(extensions.activeOutput ?? "Python").font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
                        if !extensions.outputNames.isEmpty { Codicon(.chevronDown, size: 12, color: VS.fg) }
                    }
                    .padding(.horizontal, 6).frame(height: 22)
                    .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                }
                ActionButton(icon: .clearAll, help: "Clear Output", agentID: "panel.clearOutput") {
                    if let ch = extensions.activeOutput { extensions.clearOutput(ch) } else { py.clearOutput() }
                }
            case .ext:
                ExtViewActions(viewID: extensions.activePanel, host: extensions)
            case .debugConsole:
                ActionButton(icon: .clearAll, help: "Clear Console", agentID: "panel.clearConsole") { py.console.lines.removeAll() }
            case .testResults:
                TestResultsActions(store: tests)
            case .problems, .ports:
                EmptyView()
            }
            Rectangle().fill(VS.border).frame(width: 1, height: 16).padding(.horizontal, 2)
            ActionButton(icon: maximizeIcon(f.position),
                         help: panelMaximized ? "Restore Panel Size" : "Maximize Panel Size", agentID: "panel.maximize") {
                withAnimation(.easeInOut(duration: 0.15)) { panelMaximized.toggle() }
            }
            ActionButton(icon: .close, help: "Hide Panel (⌘J)", agentID: "panel.hide") {
                withAnimation(.easeInOut(duration: 0.15)) { showPanel = false }
            }
        }
    }
    
    // the arrow says where the panel grows, or goes back
    private func maximizeIcon(_ p: PanelPosition) -> CI {
        switch p {
        case .bottom: return panelMaximized ? .chevronDown : .chevronUp
        case .top: return panelMaximized ? .chevronUp : .chevronDown
        case .left: return panelMaximized ? .chevronLeft : .chevronRight
        case .right: return panelMaximized ? .chevronRight : .chevronLeft
        }
    }

    // the edge towards the editor (classic layout)
    private func panelEdge(_ p: PanelPosition) -> Edge {
        switch p {
        case .bottom: return .top
        case .top: return .bottom
        case .left: return .trailing
        case .right: return .leading
        }
    }

    @ViewBuilder private var panelContent: some View {
        let _ = LaunchGuard.mark("drawing: panel")
        switch panelTab {
        case .terminal:
            if terms.sessions.isEmpty {
                primaryTerminal(agentSuffix: "", focusKey: nil)
            } else {
                // the terminals of the active group side by side, the list on the right (split terminal)
                TerminalArea(terms: terms, primaryTitle: terminalTitle) { s, active in
                    terminalPane(s, active: active)
                }
            }
        case .output:
            if let ch = extensions.activeOutput, extensions.outputs[ch] != nil {
                ExtOutputView(channel: ch, host: extensions, fontSize: CGFloat(max(11, settings.editorFontSize - 2)))
            } else {
                OutputPanel(term: py.term, fontSize: CGFloat(max(11, settings.editorFontSize - 2)))
            }
        case .ext:
            if let v = extPanelViews.first(where: { $0.id == extensions.activePanel }) {
                ExtViewContent(view: v, host: extensions)
            } else {
                Text("The extension of this view isn't running.").font(.system(size: 13)).foregroundStyle(VS.descFg)
                    .padding(.leading, 20).padding(.top, 8)
            }
        case .debugConsole:
            DebugConsolePanel(console: py.console, paused: py.debug != nil,
                              fontSize: CGFloat(max(11, settings.editorFontSize - 1))) { e in py.debugEval(e) }
        case .ports:
            PortsPanel()
        case .testResults:
            TestResultsPanel(store: tests, fontSize: CGFloat(max(11, settings.editorFontSize - 2))) { f, l in goTo(line: l, in: f) }
        case .problems:
            problemsView
        }
    }
    
    // terminal 1: the Python of the window (Run, debugger, Remote - SSH)
    private func primaryTerminal(agentSuffix: String, focusKey: String?) -> some View {
        TerminalOutputView(term: py.term,
                           fontSize: CGFloat(max(11, settings.editorFontSize - 1)),
                           fileName: Workspace.displayName(errorSourceFile ?? "main.py"),
                           sourceLine: { n in sourceLine(n) },
                           onGoToLine: { line in goTo(line: line, in: errorSourceFile) },
                           prompt: activePrompt,
                           running: py.running || remote.running,
                           sessionOpen: py.replActive,
                           onCommand: { c in terminalCommand(c) },
                           agentSuffix: agentSuffix, focusKey: focusKey)
    }

    private func terminalPane(_ s: TerminalSession, active: Bool) -> AnyView {
        let suffix = active ? "" : "@\(s.number)"
        if s.primary {
            return AnyView(primaryTerminal(agentSuffix: suffix, focusKey: s.id.uuidString))
        }
        if let r = s.real {
            return AnyView(RealTerminalPane(terminal: r, number: s.number, fontSize: CGFloat(max(11, settings.editorFontSize - 1)), active: active))
        }
        let w = ws
        let v = self
        return AnyView(ExtraTerminalPane(session: s, fontSize: CGFloat(max(11, settings.editorFontSize - 1)),
                                         basePrompt: localPrompt(s), active: active,
                                         sourceLine: { file, n in
                                             let lines = w.content(of: file).components(separatedBy: "\n")
                                             return n >= 1 && n <= lines.count ? lines[n - 1] : nil
                                         },
                                         onGoToLine: { file, n in v.goTo(line: n, in: file) },
                                         onCommand: { c in v.terminalCommand(c, in: s) }))
    }

    // The file the last run / error belongs to (for the traceback in the terminal)
    private var errorSourceFile: String? { py.errorFile ?? ws.activeName }
    
    private func sourceLine(_ n: Int) -> String? {
        guard let f = errorSourceFile else { return nil }
        let lines = ws.content(of: f).components(separatedBy: "\n")
        return n >= 1 && n <= lines.count ? lines[n - 1] : nil
    }
    
    private var problemsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let line = py.errorLine {
                    let file = py.errorFile ?? ws.activeName ?? ""
                    HStack(spacing: 6) {
                        Codicon(.chevronDown, size: 16, color: VS.fg)
                        FileIcon(path: file)
                        Text(Workspace.displayName(file)).font(.system(size: 13)).foregroundStyle(VS.fg)
                        Text(Workspace.parent(file)).font(.system(size: 12)).foregroundStyle(VS.descFg)
                        Text("1")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(hex: 0xF8F8F8))
                            .padding(.horizontal, 6)
                            .background(Color(hex: 0x616161), in: Capsule())
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12)
                    .frame(height: VS.rowHeight)
                    HStack(spacing: 6) {
                        Codicon(.error, size: 16, color: VS.errorFg)
                        Text(py.errorMessage ?? "Error").font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                        Text("Python  [Ln \(line), Col 1]").font(.system(size: 12)).foregroundStyle(VS.descFg)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12 + 22)
                    .frame(height: VS.rowHeight)
                    .contentShape(Rectangle())
                    .listRow(selected: false)
                    .onTapGesture { goToError() }
                    .agentControl("problems.run", "Error of the last run: " + (py.errorMessage ?? "Error") + " [Ln \(line)]",
                                  role: "problem") { goToError() }
                }
                lintProblems
                extProblems
                if py.errorLine == nil && lint.errorCount(ws) + lint.warningCount(ws) == 0 && extensions.diagnostics.isEmpty {
                    Text("No problems have been detected in the workspace.")
                        .font(.system(size: 13))
                        .foregroundStyle(VS.fg)
                        .padding(.horizontal, 20).padding(.top, 6)
                }
            }
        }
    }

    // the problems found by the linter, file by file (a tap goes to the line)
    @ViewBuilder private var lintProblems: some View {
        let files = ws.names.filter { !lint.list(ws.fileKey($0)).isEmpty }
        ForEach(files, id: \.self) { file in
            let list = lint.list(ws.fileKey(file))
            HStack(spacing: 6) {
                Codicon(.chevronDown, size: 16, color: VS.fg)
                FileIcon(path: file)
                Text(Workspace.displayName(file)).font(.system(size: 13)).foregroundStyle(VS.fg)
                Text(Workspace.parent(file)).font(.system(size: 12)).foregroundStyle(VS.descFg)
                Text("\(list.count)")
                    .font(.system(size: 11)).foregroundStyle(Color(hex: 0xF8F8F8))
                    .padding(.horizontal, 6)
                    .background(Color(hex: 0x616161), in: Capsule())
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .frame(height: VS.rowHeight)
            ForEach(list) { i in
                HStack(spacing: 6) {
                    Codicon(i.error ? .error : .warning, size: 16, color: i.error ? VS.errorFg : Color(hex: 0xCCA700))
                    Text(i.message).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                    Text("Python  [Ln \(i.line), Col \(i.col)]").font(.system(size: 12)).foregroundStyle(VS.descFg)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12 + 22)
                .frame(height: VS.rowHeight)
                .contentShape(Rectangle())
                .listRow(selected: false)
                .onTapGesture { goTo(line: i.line, in: file) }
                .agentControl("problems.item:\(file):\(i.line)", (i.error ? "Error: " : "Warning: ") + i.message + " [Ln \(i.line)]",
                              role: "problem") { goTo(line: i.line, in: file) }
            }
        }
    }

    // the problems found by the extensions (idle.languages.createDiagnosticCollection), with their Quick Fixes
    @ViewBuilder private var extProblems: some View {
        ForEach(extensions.diagnosticFiles, id: \.self) { file in
            let list = extensions.diagnostics(for: file)
            HStack(spacing: 6) {
                Codicon(.chevronDown, size: 16, color: VS.fg)
                FileIcon(path: file)
                Text(Workspace.displayName(file)).font(.system(size: 13)).foregroundStyle(VS.fg)
                Text(Workspace.parent(file)).font(.system(size: 12)).foregroundStyle(VS.descFg)
                Text("\(list.count)")
                    .font(.system(size: 11)).foregroundStyle(Color(hex: 0xF8F8F8))
                    .padding(.horizontal, 6)
                    .background(Color(hex: 0x616161), in: Capsule())
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .frame(height: VS.rowHeight)
            ForEach(list) { d in extProblemRow(d, file) }
        }
    }

    private func extProblemRow(_ d: ExtDiagnostic, _ file: String) -> some View {
        let icon: CI = d.severity == "error" ? .error : (d.severity == "warning" ? .warning : .info)
        let color: Color = d.severity == "error" ? VS.errorFg : (d.severity == "warning" ? Color(hex: 0xCCA700) : Color(hex: 0x3794FF))
        return HStack(spacing: 6) {
            Codicon(icon, size: 16, color: color)
            Text(d.message).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            Text("\(d.source)  [Ln \(d.line), Col \(d.col)]").font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            Spacer(minLength: 0)
            if !d.fixes.isEmpty {
                ActionButton(icon: .lightbulb, help: "Quick Fix (\(d.fixes.count))", color: Color(hex: 0xFFCC00),
                             agentID: "problems.fix:\(file):\(d.line)") { extensions.showFixes(file: file, line: d.line) }
                    .padding(.trailing, 8)
            }
        }
        .padding(.leading, 12 + 22)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture { goTo(line: d.line, in: file) }
        .agentControl("problems.ext:\(file):\(d.line)", d.severity.capitalized + ": " + d.message + " (" + d.source + ") [Ln \(d.line)]",
                      role: "problem") { goTo(line: d.line, in: file) }
    }

    // MARK: Secondary side bar: the chats with the AIs, and the Live Preview while it's open (two tabs)

    var secondaryOpen: Bool { showChat || showPreview }
    var previewVisible: Bool { showPreview && (sideTab == .preview || !showChat) }
    var chatVisible: Bool { showChat && !previewVisible }

    @ViewBuilder var secondarySideBar: some View {
        VStack(spacing: 0) {
            if showPreview { sideTabs }
            if previewVisible {
                LivePreviewPanel(onClose: { closeLivePreview() })
            } else {
                ChatPanel(store: chat, ws: ws) { toggleChat() }
            }
        }
        .background(VS.sideBar)
        .edgeLine(settings.sideBarRight ? .trailing : .leading, !VS.modern)
    }

    // CHAT · PREVIEW, like the tabs of the panel
    private var sideTabs: some View {
        HStack(spacing: 2) {
            sideTabButton("CHAT", "chat", chatVisible) { openChat() }
            sideTabButton("PREVIEW", "preview", previewVisible) {
                withAnimation(.easeInOut(duration: 0.15)) { sideTab = .preview }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: VS.titleBarHeight)
    }

    private func sideTabButton(_ title: String, _ id: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11)).foregroundStyle(on ? VS.fg : VS.descFg)
                .padding(.horizontal, 10).frame(height: 24)
                .background(on ? Color.white.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("sideTab:" + id, title.capitalized + " (secondary side bar)", role: "tab", selected: on, action: action)
    }

    // The page to show: the open HTML file, otherwise the one already shown, otherwise an index.html
    // next to the open file or at the top of the folder
    func livePreviewTarget() -> String? {
        if let n = ws.activeName, SyntaxLanguage.of(n) == .html || TextPreview.isPreviewable(n) { return n }
        if let p = LivePreview.shared.path, ws.previewData(p) != nil { return p }
        var candidates: [String] = []
        if let n = ws.activeName { candidates.append(Workspace.join(Workspace.parent(n), "index.html")) }
        candidates.append("index.html")
        return candidates.first { ws.previewData($0) != nil }
    }

    // Live Preview: Show Preview (also "Go Live" in the status bar)
    func showLivePreview() {
        let p = LivePreview.shared
        let runner = py
        p.onConsole = { [weak runner] text, error in runner?.log(text, error ? .err : .out, output: true) }
        if let t = livePreviewTarget() { p.open(t, in: ws) }
        withAnimation(.easeInOut(duration: 0.15)) {
            showPreview = true
            sideTab = .preview
        }
    }

    func toggleLivePreview() {
        if previewVisible { closeLivePreview() } else { showLivePreview() }
    }

    // the chats: from anywhere (a page of the browser, a quick prompt, the + of the tabs)
    func openChat() {
        withAnimation(.easeInOut(duration: 0.15)) {
            showChat = true
            sideTab = .chat
        }
    }

    // View › Chat (⌃⌘I): shows the chats, or closes them
    func toggleChat() {
        if chatVisible {
            withAnimation(.easeInOut(duration: 0.15)) {
                showChat = false
                sideTab = .preview
            }
        } else {
            openChat()
        }
    }

    // run_file of Claude: runs the file like the Run button and gives back what the terminal printed
    func runForChat(_ path: String, _ done: @escaping (String) -> Void) {
        if remote.isConnected { runRemoteForChat(path, done); return }
        guard ws.names.contains(path), Workspace.isRunnable(path) else {
            done("Can't run \(path): only .py, .js, .ts, .sql, .c, .cpp, .java, .go, .lua and .rb files of the folder can be run.")
            return
        }
        guard py.ready, !py.running, py.cellBusy == nil else {
            done("Python is busy or still loading: try again in a moment.")
            return
        }
        let runner = py
        let lastID = runner.term.lines.last?.id
        let once = OnceFlag()
        let box = ObserverBox()
        func collect() -> String {
            let lines = runner.term.lines
            let start = lastID.flatMap { id in lines.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
            return lines[min(start, lines.count)...].filter { !$0.output && $0.kind != .cmd }
                .map { $0.kind == .err ? Traceback.plain($0.text, file: path) : $0.text }
                .joined(separator: "\n")
        }
        box.token = NotificationCenter.default.addObserver(forName: .programFinished, object: nil, queue: .main) { _ in
            box.remove()
            // the last lines of the terminal arrive a moment later
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if once.take() { done(collect()) }
            }
        }
        // a program that waits for input() or loops forever is stopped after a minute
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            if once.take() {
                box.remove()
                runner.stop()
                done(collect() + "\n(stopped after 60 seconds: the program was still running or waiting for input)")
            }
        }
        activate(path)
        runFile(path)
    }

    // run_file while a remote folder is open: the file runs on that computer
    private func runRemoteForChat(_ path: String, _ done: @escaping (String) -> Void) {
        guard ws.names.contains(path) else {
            // made on that computer a moment ago: it may not be in the copy yet
            Task { @MainActor in
                await remote.refreshFromRemote()
                if ws.names.contains(path) { runRemoteForChat(path, done) } else {
                    done("\(path) isn't in the open remote folder (\(remote.folder ?? "none")): check the path, or remote refresh and try again.")
                }
            }
            return
        }
        guard RemoteSession.canRun(path) else {
            done("Can't run \(path): there is no command for this kind of file (code-runner.executorMap in settings.json can add one).")
            return
        }
        guard !remote.running else { done("A command is already running on the remote computer."); return }
        let start = py.term.lines.last?.id
        activate(path)
        revealTerminal()
        bindRemote()
        remote.runFile(path)
        Task { @MainActor in
            // under the time limit of the connector; a program that asks something stays there, waiting for the answer
            let ended = await remoteWait(80, stopAtQuestion: true)
            var t = remoteOutput(after: start)
            let q = py.term.inputPrompt ?? ""
            if !ended, !q.isEmpty {
                t += "\n\(q)\n(waiting for input: remote input with text)"
            } else if !ended {
                remote.stop()
                t += "\n(stopped after 80 seconds: the program was still running; terminal_run or remote run leave it running)"
            }
            done(t)
        }
    }

    // until the command ends; stopAtQuestion: also when the program waits for an answer. false = still running
    func remoteWait(_ seconds: Double, stopAtQuestion: Bool = false) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        var asked = 0
        while Date() < end {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if !remote.running {
                try? await Task.sleep(nanoseconds: 200_000_000)     // the last lines
                return true
            }
            // text without a newline, still for a second: a question
            asked = (py.term.inputPrompt ?? "").isEmpty ? 0 : asked + 1
            if stopAtQuestion, asked >= 10 { return false }
        }
        return false
    }

    func remoteOutput(after id: OutLine.ID?) -> String {
        let l = py.term.lines
        let from = id.flatMap { i in l.firstIndex { $0.id == i } }.map { $0 + 1 } ?? 0
        return l[min(from, l.count)...].filter { !$0.output && $0.kind != .cmd }.map(\.text).joined(separator: "\n")
    }

    func closeLivePreview() {
        LivePreview.shared.close()
        withAnimation(.easeInOut(duration: 0.15)) { showPreview = false }
    }

    func isWebFile(_ n: String) -> Bool {
        [.html, .css, .javascript].contains(SyntaxLanguage.of(n)) || TextPreview.isPreviewable(n)
    }
}

// folder › file.py › function — follows the cursor (observes only the cursor position)
struct Breadcrumbs: View {
    let folder: String
    let path: String
    @ObservedObject var cursor: CursorStatus
    let content: () -> String
    // only the line matters here: moving along a line doesn't redraw the breadcrumbs
    @State private var line = 1
    
    var body: some View {
        let parts = path.split(separator: "/").map(String.init)
        let symbol = enclosingSymbol()
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                Text(folder).padding(.trailing, 2)
                ForEach(Array(parts.enumerated()), id: \.offset) { pair in
                    Codicon(.chevronRight, size: 14, color: VS.fg.opacity(0.8))
                    if pair.offset == parts.count - 1 {
                        FileIcon(path: path, size: 14).padding(.trailing, 4)
                    }
                    Text(pair.element)
                }
                if let s = symbol {
                    Codicon(.chevronRight, size: 14, color: VS.fg.opacity(0.8))
                    Codicon(s.isClass ? .symbolClass : .symbolMethod, size: 14,
                            color: s.isClass ? Color(hex: 0xEE9D28) : Color(hex: 0xB180D7))
                        .padding(.trailing, 4)
                    Text(s.name)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(VS.fg.opacity(0.8))
            .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: VS.breadcrumbHeight)
        .background(VS.editor)
        .onAppear { line = cursor.line }
        .onReceive(cursor.$line.removeDuplicates()) { line = $0 }
    }
    
    // The def/class the cursor is in (the last segment of the VS Code breadcrumbs)
    private func enclosingSymbol() -> (name: String, isClass: Bool)? {
        guard Workspace.isPython(path) else { return nil }
        let lines = content().components(separatedBy: "\n")
        guard line >= 1, line - 1 < lines.count else { return nil }
        let first = lines[line - 1]
        // blocks that can contain the cursor are less indented than its line
        var limit = first.trimmingCharacters(in: .whitespaces).isEmpty ? Int.max : first.prefix { $0 == " " }.count
        var i = line - 1
        while i >= 0 {
            let raw = lines[i]
            let t = raw.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty {
                let ind = raw.prefix { $0 == " " }.count
                if i == line - 1 || ind < limit {
                    for (kw, isClass) in [("def ", false), ("async def ", false), ("class ", true)] where t.hasPrefix(kw) {
                        let name = String(t.dropFirst(kw.count).prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                        if !name.isEmpty { return (name, isClass) }
                    }
                    if i != line - 1 {
                        if ind == 0 { return nil }
                        limit = ind
                    }
                }
            }
            i -= 1
        }
        return nil
    }
}

// MARK: - Pieces

struct EditorTab<Icon: View>: View {
    let title: String
    let active: Bool
    let hasError: Bool
    var groupFocused: Bool = true       // the active tab of a group that isn't focused is dimmer, without the blue line
    @ViewBuilder let icon: () -> Icon
    let onSelect: () -> Void
    let onClose: () -> Void
    var agentID: String? = nil           // computer use: "editor.tab:main.py" (and …/close)
    var agentDrag: String? = nil         // what Claude carries when it drags the tab
    var agentDrop: ((String) -> Bool)? = nil
    @State private var hover = false
    @State private var closeHover = false

    var body: some View {
        HStack(spacing: 6) {
            icon()
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(hasError ? VS.errorFg : titleColor)
                .lineLimit(1)
            Button(action: onClose) {
                Codicon(.close, size: 16, color: active ? VS.tabActiveFg : VS.tabInactiveFg)
                    .frame(width: 20, height: 20)
                    .background(closeHover ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .opacity(active || hover ? 1 : 0)
            .onHover { closeHover = $0 }
            .help("Close (⌘W)")
            .agentControl(agentID.map { $0 + "/close" }, "Close \(title) (⌘W)", action: onClose)
        }
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(minWidth: 80)
        .frame(height: VS.editorTabHeight)
        .background(tabShape.fill(active ? VS.tabActive : (hover ? VS.tabActive : VS.tabInactive)))
        .overlay(alignment: .top) { if active && groupFocused && !VS.modern { VS.accent.frame(height: 1) } }
        .overlay(alignment: .bottom) { if !active { VS.border.frame(height: 1) } }
        .overlay(alignment: .trailing) { if !VS.modern { VS.border.frame(width: 1) } }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hover = $0 }
        .agentControl(agentID, title, role: "tab", value: hasError ? "has an error" : nil, selected: active,
                      drag: agentDrag, drop: agentDrop, action: onSelect)
    }
}

// tab.unfocusedActiveForeground is the active color at half opacity
private extension EditorTab {
    // modern UI: tabs with rounded top corners and no separators
    var tabShape: UnevenRoundedRectangle {
        let r: CGFloat = VS.modern ? 6 : 0
        return UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: 0,
                                      bottomTrailingRadius: 0, topTrailingRadius: r, style: .continuous)
    }
    
    var titleColor: Color {
        if !active { return VS.tabInactiveFg }
        return groupFocused ? VS.tabActiveFg : VS.tabActiveFg.opacity(0.5)
    }
}

// A tab dragged between editor groups: "group\nfile", recognized by the name of the item
enum EditorTabDrag {
    static let name = "idle-editor-tab"
    
    static func provider(group: Int, name file: String) -> NSItemProvider {
        let p = NSItemProvider(object: "\(group)\n\(file)" as NSString)
        p.suggestedName = name
        return p
    }
    
    static func parse(_ s: String) -> (group: Int, name: String)? {
        let parts = s.split(separator: "\n", maxSplits: 1).map(String.init)
        guard parts.count == 2, let g = Int(parts[0]) else { return nil }
        return (g, parts[1])
    }
}

struct PanelTabLabel: View {
    let title: String
    let active: Bool
    let badge: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(active || hover ? Color(hex: 0xE7E7E7) : Color(hex: 0x9D9D9D))
                if let b = badge {
                    Text(b)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(hex: 0xF8F8F8))
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Color(hex: 0x616161), in: Capsule())
                }
            }
            .padding(.vertical, 6)
            .overlay(alignment: .bottom) {
                if active && !VS.modern { VS.accent.frame(height: 1).offset(y: 2) }
            }
            .padding(.horizontal, VS.modern ? 8 : 10)
            // modern UI: the active tab is a rounded pill
            .background {
                if VS.modern && (active || hover) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(active ? Color(hex: 0x2C2D2E) : VS.listHover)
                        .frame(height: 24)
                }
            }
            .padding(.horizontal, VS.modern ? 2 : 0)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(VS.fg.opacity(0.8))
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color(hex: 0x808080).opacity(0.17), in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(hex: 0x333333).opacity(0.6), lineWidth: 1))
            .overlay(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x444444).opacity(0.6)).frame(height: 1)
            }
    }
}

// The floating debug toolbar of VS Code (top center of the editor)
struct DebugToolbar: View {
    let paused: Bool
    var canStepBack = false              // time travel: there are recorded steps before this one
    let send: (String) -> Void

    var body: some View {
        HStack(spacing: 2) {
            // the drag handle (2 × 3 dots)
            VStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 2) {
                        Circle().frame(width: 2, height: 2)
                        Circle().frame(width: 2, height: 2)
                    }
                }
            }
            .foregroundStyle(VS.fg.opacity(0.4))
            .frame(width: 12, height: 26)
            ActionButton(icon: paused ? .debugContinue : .debugPause, help: paused ? "Continue (F5)" : "Running…",
                         color: VS.debugBlue, enabled: paused, agentID: "debug.continue") { send("continue") }
            ActionButton(icon: .debugStepOver, help: "Step Over (F10)", color: VS.debugBlue, enabled: paused, agentID: "debug.stepOver") { send("over") }
            ActionButton(icon: .debugStepInto, help: "Step Into (F11)", color: VS.debugBlue, enabled: paused, agentID: "debug.stepInto") { send("into") }
            ActionButton(icon: .debugStepOut, help: "Step Out (⇧F11)", color: VS.debugBlue, enabled: paused, agentID: "debug.stepOut") { send("out") }
            // the buttons VS Code shows when the debugger supports going back (supportsStepBack)
            ActionButton(icon: .debugStepBack, help: "Step Back", color: VS.debugBlue,
                         enabled: paused && canStepBack, agentID: "debug.stepBack") { send("back") }
            ActionButton(icon: .debugReverseContinue, help: "Reverse", color: VS.debugBlue,
                         enabled: paused && canStepBack, agentID: "debug.reverse") { send("rcontinue") }
            ActionButton(icon: .debugRestart, help: "Restart (⇧⌘F5)", color: VS.debugGreen, agentID: "debug.restart") { send("restart") }
            ActionButton(icon: .debugStop, help: "Stop (⇧F5)", color: VS.debugRed, agentID: "debug.stop") { send("stop") }
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(Color(hex: 0x181818), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VS.widgetBorder.opacity(0.6), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
    }
}
