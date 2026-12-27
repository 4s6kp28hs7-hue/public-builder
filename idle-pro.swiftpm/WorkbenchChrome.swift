import SwiftUI
import UIKit

// MARK: - Title bar, activity bar, status bar

extension ContentView {

    // MARK: Title bar (menu bar · command center · layout controls), 35 pt like VS Code

    func titleBar(_ w: CGFloat) -> some View {
        LaunchGuard.mark("drawing: title bar")
        let right: CGFloat = (settings.clipboardHistory ? 7 : 6) * 26 + 12
        // The search box is as wide as in VS Code (38% of the window, at most 600) and in the center of the window.
        // The full menu bar (File, Edit, Selection…) comes first: the search gets shorter and moves to the right to
        // leave it room (26 Dec, asked by Tommaso). Only when less than 160 pt are left the menus are grouped in ☰
        let around: CGFloat = 86                       // the arrows on its left, the globe on its right
        let menusWidth = menuBarWidth + 12
        let left = w - right - menusWidth - around          // for the search, between the menus and the buttons
        let full = settings.showMenuBar && w >= 640 && left >= 160
        let inCenter = min(600, w * 0.38, w - 2 * max((full ? menusWidth : 42), right) - 2 * 56)
        let cc = full ? max(inCenter, min(300, left)) : max(inCenter, min(260, w - 2 * right - 112))
        // from the left: the search in the center of the window, moved only if the menus or the buttons are in the way
        let x = min(max(w / 2 - cc / 2 - 56, full ? menusWidth : 42), w - right - cc - around)
        return ZStack {
            HStack(spacing: 0) {
                if full { menuBar } else { compactMenu }
                Spacer(minLength: 0)
                layoutControls
                    .padding(.trailing, 8)
            }
            if cc >= 140 {
                HStack(spacing: 4) {
                    ActionButton(icon: .arrowLeft, help: "Go Back (⌃-)", enabled: canGoBack, agentID: "title.back") { navigate(-1) }
                    ActionButton(icon: .arrowRight, help: "Go Forward (⌃⇧-)", enabled: canGoForward, agentID: "title.forward") { navigate(1) }
                    commandCenter.frame(width: cc)
                    // the integrated browser (like the globe of VS Code next to the command center)
                    if LaunchOptions.current.browser {
                    ActionButton(icon: .globe, help: browserIsOpen ? "Browser Tabs (⇧⌘A)" : "Open Integrated Browser (⌥⌘/)",
                                 active: activeSpecial == .browser, agentID: "title.browser") { openBrowser() }
                    }
                }
                .fixedSize()
                .padding(.leading, max(0, x))
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if cc + 104 >= 120 {
                // a narrow window: the search without the arrows and the globe (they are in Go and View)
                commandCenter.frame(width: min(cc + 104, 260))
            }
        }
        .frame(height: VS.titleBarHeight)
        .background(VS.titleBar)
        .overlay(alignment: .bottom) { if !VS.modern { VS.border.frame(height: 1) } }
    }

    static let menuTitles = ["File", "Edit", "Selection", "View", "Go", "Run", "Terminal", "Help"]

    private var logoCenter: CGFloat {
        guard settings.showActivityBar, !settings.sideBarRight else { return 24 }
        return VS.activityBarWidth / 2 + (settings.modernLayout ? VS.cardGap : 0)
    }

    // the logo of the app before the menus, in the color of the theme (asked by Tommaso, not the whole icon): About
    private var appIconButton: some View {
        Button { about.shown = true } label: {
            // in line with the icons of the activity bar, and with the same empty space on its left (the edge of the
            // window) and on its right (the word File, which has 8 of its own)
            AppLogo(size: 16, color: VS.accent)
                .frame(width: logoCenter * 2, height: 26)
                .padding(.trailing, -8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("About Idle Pro")
        .agentControl("title.about", "About Idle Pro") { about.shown = true }
    }

    private var menuBar: some View {
        HStack(spacing: 0) {
            appIconButton
            ForEach(ContentView.menuTitles, id: \.self) { t in
                MenuButton(id: "menubar.\(t)", menuBar: true, items: { menuItems(t) }) { open in
                    MenuBarTitle(title: t, open: open)
                }
            }
        }
        .fixedSize()
        .onGeometryChange(for: CGFloat.self, of: { proxy in proxy.size.width },
                          action: { newValue in menuBarWidth = newValue })
    }

    // Narrow windows: the "☰" button of VS Code, with the menus as a list
    private var compactMenu: some View {
        MenuButton(id: "menubar.compact", agentLabel: "Application menu ☰ (File, Edit, Selection, View, Go, Run, Terminal, Help)", items: {
            ContentView.menuTitles.map { t in
                VSMenuItem.item(t) {
                    menus.show(menuItems(t), anchor: CGRect(x: 4, y: 4, width: 30, height: 28),
                               source: "menubar.\(t)")
                }
            }
        }) { open in
            Codicon(.menu, size: 16)
                .frame(width: 30, height: 26)
                .background(open ? Color.white.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .padding(.leading, 4)
        }
    }

    private var commandCenter: some View {
        CommandCenterBox(title: ws.folderTitle) { ExtraCommand.quickOpen.send() }
            .agentControl("title.commandCenter", "Search \(ws.folderTitle) (⌘P): Go to File") { ExtraCommand.quickOpen.send() }
    }

    private var layoutControls: some View {
        HStack(spacing: 4) {
            // the AI app connected (MCP): a robot, then its logo; the chats are in the secondary side bar (the last button)
            if LaunchOptions.current.claudeButton {
                AIHubTitleButton(active: showAIMenu) {
                    withAnimation(.easeOut(duration: 0.12)) { showAIMenu.toggle() }
                }
                .agentControl("title.ai", "The AI app connected: Claude, Gemini or ChatGPT (state, access, address, guide)",
                              selected: showAIMenu) { withAnimation(.easeOut(duration: 0.12)) { showAIMenu.toggle() } }
            }
            // the texts copied (Settings › Editor › Clipboard)
            if settings.clipboardHistory {
                ActionButton(icon: .clippy, help: "Clipboard: what you copied", active: showClips, agentID: "title.clipboard") {
                    withAnimation(.easeOut(duration: 0.12)) { showClips.toggle() }
                }
            }
            // Focus (like iOS): its icon, and the list of your Focus under it
            if LaunchOptions.current.focus {
                FocusTitleButton(open: showFocusMenu) {
                    withAnimation(.easeOut(duration: 0.12)) { showFocusMenu.toggle() }
                }
                .agentControl("title.focus", "Focus", selected: showFocusMenu) {
                    withAnimation(.easeOut(duration: 0.12)) { showFocusMenu.toggle() }
                }
            }
            // Customize Layout (like VS Code): what to show of the window
            ActionButton(icon: .layout, help: "Customize Layout…", active: showLayoutMenu, agentID: "title.customizeLayout") {
                withAnimation(.easeOut(duration: 0.12)) { showLayoutMenu.toggle() }
            }
            // the button on the left is for the bar on the left (like VS Code when the side bar is on the right)
            if settings.sideBarRight { secondaryBarButton } else { sideBarButton }
            ActionButton(icon: showPanel ? .layoutPanel : .layoutPanelOff,
                         help: "Toggle Panel (⌘J)", active: showPanel, agentID: "title.togglePanel") { togglePanel(panelTab) }
            if settings.sideBarRight { sideBarButton } else { secondaryBarButton }
        }
    }

    private func barIcon(right: Bool, open: Bool) -> CI {
        right ? (open ? .layoutSidebarRight : .layoutSidebarRightOff) : (open ? .layoutSidebarLeft : .layoutSidebarLeftOff)
    }

    private var sideBarButton: some View {
        ActionButton(icon: barIcon(right: settings.sideBarRight, open: showSidebar),
                     help: "Toggle Primary Side Bar (⌘B)", active: showSidebar, agentID: "title.toggleSideBar") { toggleSidebar() }
    }

    private var secondaryBarButton: some View {
        ActionButton(icon: barIcon(right: !settings.sideBarRight, open: secondaryOpen),
                     help: "AI Chats: Toggle Secondary Side Bar (⌥⌘B)", active: secondaryOpen,
                     agentID: "title.toggleSecondarySideBar") { toggleSecondarySideBar() }
    }

    // MARK: Menus of the menu bar

    // One function per menu, and one append per item: long array literals of closures
    // are too much for the type checker of Swift Playgrounds
    func menuItems(_ title: String) -> [VSMenuItem] {
        switch title {
        case "File": return fileMenu()
        case "Edit": return editMenu()
        case "Selection": return selectionMenu()
        case "View": return viewMenu()
        case "Go": return goMenu()
        case "Run": return runMenuItems()
        case "Terminal": return terminalMenu()
        default: return helpMenu()
        }
    }
    
    private var hasFileOpen: Bool { ws.activeName != nil && activeSpecial == nil }
    
    private func fileMenu() -> [VSMenuItem] {
        let hasFile = hasFileOpen
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item("New File…", "⌘N") { perform(.newFile) })
        m.append(VSMenuItem.item("New Jupyter Notebook") { askNewFile("ipynb") })
        m.append(VSMenuItem.item("New Folder…", "⌥⌘N") { perform(.newFolder) })
        m.append(VSMenuItem.item("New Window", "⇧⌘N") { newWindow() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Open Folder…", "⇧⌘O") { sheet = .folder })
        if ws.isExternal {
            m.append(VSMenuItem.item("Use Local Folder") { ws.useLocal() })
        }
        m.append(VSMenuItem.separator)
        let recent = ws.recentToOpen.prefix(5)
        for r in recent {
            m.append(VSMenuItem.item("Open Recent: " + Workspace.displayName(r)) { ws.open(r) })
        }
        if !recent.isEmpty { m.append(VSMenuItem.separator) }
        m.append(VSMenuItem.item("Save", "⌘S", enabled: hasFile) { ws.flush() })
        m.append(VSMenuItem.item("Save As…", enabled: hasFile) { startSaveAs() })
        m.append(VSMenuItem.item("Save All", "⌥⌘S") { ws.flush() })
        m.append(VSMenuItem.item("Share…", enabled: hasFile) { shareFile() })
        m.append(VSMenuItem.separator)
        // Idle saves every change by itself (like VS Code with Auto Save "afterDelay")
        m.append(VSMenuItem.item("Auto Save", checked: true) {
            ws.notice = "Idle saves your files automatically a moment after every change."
        })
        let restorable = ws.lastTrashed
        m.append(VSMenuItem.item(restorable.map { "Restore Last Deleted: " + Workspace.displayName($0.path) } ?? "Restore Last Deleted",
                                 enabled: restorable != nil) { ws.restoreLastDeleted() })
        m.append(VSMenuItem.item("Revert File", enabled: hasFile) {
            if let n = ws.activeName { ws.revert(n) }
        })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Preferences: Settings", "⌘,") { openSpecial(.settings) })
        m.append(VSMenuItem.separator)
        let canClose = ws.activeName != nil || activeSpecial != nil
        m.append(VSMenuItem.item("Close Editor", "⌘W", enabled: canClose) { closeActiveEditor() })
        m.append(VSMenuItem.item("Close All Editors") { closeAllEditors() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Switch Window…", "⌃W") { ExtraCommand.switchWindow.send() })
        m.append(VSMenuItem.item("Close Window", "⇧⌘W") { closeWindow() })
        return m
    }
    
    // every group closes, the editor goes back to a single group
    private func closeAllEditors() {
        specials = []
        activeSpecial = nil
        groups = [EditorGroupState()]
        focusedGroup = 0
        editorLayout = .single
        ws.openNames.forEach { ws.close($0) }
    }
    
    private func editMenu() -> [VSMenuItem] {
        let hasFile = hasFileOpen
        let canUndo = hasFile && editor.canUndo
        let canRedo = hasFile && editor.canRedo
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item("Undo", "⌘Z", enabled: canUndo) { editor.undo() })
        m.append(VSMenuItem.item("Redo", "⇧⌘Z", enabled: canRedo) { editor.redo() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Cut", "⌘X", enabled: hasFile) {
            editorAction(#selector(UIResponderStandardEditActions.cut(_:)))
        })
        m.append(VSMenuItem.item("Copy", "⌘C", enabled: hasFile) {
            editorAction(#selector(UIResponderStandardEditActions.copy(_:)))
        })
        m.append(VSMenuItem.item("Paste", "⌘V", enabled: hasFile) {
            editorAction(#selector(UIResponderStandardEditActions.paste(_:)))
        })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Find", "⌘F", enabled: hasFile) { presentFind(replace: false) })
        m.append(VSMenuItem.item("Replace", "⌥⌘F", enabled: hasFile) { presentFind(replace: true) })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Find in Files", "⇧⌘F") { showSearchView() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Toggle Line Comment", "⌘/", enabled: hasFile) { editor.toggleComment() })
        return m
    }
    
    private func showSearchView() {
        sideView = .search
        withAnimation { showSidebar = true }
    }
    
    private func selectionMenu() -> [VSMenuItem] {
        let hasFile = hasFileOpen
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item("Select All", "⌘A", enabled: hasFile) {
            editorAction(#selector(UIResponderStandardEditActions.selectAll(_:)))
        })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Indent Line", "⌘]", enabled: hasFile) { editor.indent() })
        m.append(VSMenuItem.item("Outdent Line", "⌘[", enabled: hasFile) { editor.outdent() })
        m.append(VSMenuItem.item("Toggle Line Comment", "⌘/", enabled: hasFile) { editor.toggleComment() })
        // the same as VS Code's Selection menu (also by touch, where the shortcuts don't arrive)
        let ctv = editor.textView as? CodeTextView
        let on = hasFile && ctv != nil
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Copy Line Up", "⇧⌥↑", enabled: on) { ctv?.duplicateLines(down: false) })
        m.append(VSMenuItem.item("Copy Line Down", "⇧⌥↓", enabled: on) { ctv?.duplicateLines(down: true) })
        m.append(VSMenuItem.item("Move Line Up", "⌥↑", enabled: on) { ctv?.moveLines(down: false) })
        m.append(VSMenuItem.item("Move Line Down", "⌥↓", enabled: on) { ctv?.moveLines(down: true) })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Add Cursor Above", "⌥⌘↑", enabled: on) { ctv?.addCursorVertically(down: false) })
        m.append(VSMenuItem.item("Add Cursor Below", "⌥⌘↓", enabled: on) { ctv?.addCursorVertically(down: true) })
        m.append(VSMenuItem.item("Add Next Occurrence", "⌘D", enabled: on) { ctv?.addNextOccurrence() })
        m.append(VSMenuItem.item("Select All Occurrences", "⇧⌘L", enabled: on) { ctv?.selectAllOccurrences() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Column Selection Mode", checked: editor.columnMode) { editor.columnMode.toggle() })
        return m
    }
    
    private func viewMenu() -> [VSMenuItem] {
        let explorerOn = showSidebar && sideView == .explorer
        let searchOn = showSidebar && sideView == .search
        let debugOn = showSidebar && sideView == .debug
        let problemsOn = showPanel && panelTab == .problems
        let outputOn = showPanel && panelTab == .output
        let consoleOn = showPanel && panelTab == .debugConsole
        let terminalOn = showPanel && panelTab == .terminal
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item("Command Palette…", "⇧⌘P") { ExtraCommand.commandPalette.send() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Explorer", "⇧⌘E", checked: explorerOn) { showView(.explorer) })
        m.append(VSMenuItem.item("Search", "⇧⌘F", checked: searchOn) { showView(.search) })
        m.append(VSMenuItem.item("Source Control", "⌃⇧G", checked: showSidebar && sideView == .scm) { showView(.scm) })
        m.append(VSMenuItem.item("Extensions", "⇧⌘X", checked: showSidebar && sideView == .extensions) { showView(.extensions) })
        m.append(VSMenuItem.item("Testing", checked: showSidebar && sideView == .testing) { showView(.testing) })
        m.append(VSMenuItem.item("Aula live", checked: showSidebar && sideView == .liveShare) { showView(.liveShare) })
        m.append(VSMenuItem.item("Chat", "⌃⌘I", checked: chatVisible) { toggleChat() })
        m.append(VSMenuItem.item("Browser", "⌥⌘/", checked: activeSpecial == .browser) { openBrowser() })
        m.append(VSMenuItem.item("Run", "⇧⌘D", checked: debugOn) { showView(.debug) })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Problems", "⇧⌘M", checked: problemsOn) { togglePanel(.problems) })
        m.append(VSMenuItem.item("Output", checked: outputOn) { togglePanel(.output) })
        m.append(VSMenuItem.item("Debug Console", checked: consoleOn) { togglePanel(.debugConsole) })
        m.append(VSMenuItem.item("Test Results", checked: showPanel && panelTab == .testResults) { togglePanel(.testResults) })
        m.append(VSMenuItem.item("Terminal", "⌘J", checked: terminalOn) { togglePanel(.terminal) })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Primary Side Bar", "⌘B", checked: showSidebar) { toggleSidebar() })
        m.append(VSMenuItem.item("Panel", "⌘J", checked: showPanel) { togglePanel(panelTab) })
        m.append(VSMenuItem.item("Maximized Panel", checked: panelMaximized) { toggleMaximizedPanel() })
        m.append(VSMenuItem.item("Secondary Side Bar", "⌥⌘B", checked: secondaryOpen) { toggleSecondarySideBar() })
        appendPlaceItems(&m)
        m.append(VSMenuItem.item("Live Preview", checked: previewVisible) {
            toggleLivePreview()
        })
        m.append(VSMenuItem.item("Symbol Bar (touch)", "⌥⌘S", checked: showSymbols) { perform(.toggleSymbols) })
        let st = SettingsStore.shared
        m.append(VSMenuItem.item("Minimap", checked: st.minimap) { st.minimap.toggle() })
        m.append(VSMenuItem.item("Sticky Scroll", checked: st.stickyScroll) { st.stickyScroll.toggle() })
        m.append(VSMenuItem.item("Bracket Pair Colorization", checked: st.bracketColors) { st.bracketColors.toggle() })
        m.append(VSMenuItem.item("Code Suggestions While Typing", checked: st.inlineSuggest) { st.inlineSuggest.toggle() })
        m.append(VSMenuItem.item("Problems at the End of the Line", checked: st.inlineProblems) { st.inlineProblems.toggle() })
        m.append(VSMenuItem.separator)
        appendLayoutItems(&m)
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Zoom In", "⌘+") { settings.changeFont(1) })
        m.append(VSMenuItem.item("Zoom Out", "⌘-") { settings.changeFont(-1) })
        m.append(VSMenuItem.item("Reset Zoom", "⌘0") { settings.resetFont() })
        m.append(VSMenuItem.separator)
        let autocomplete = settings.autocompleteEnabled
        m.append(VSMenuItem.item("Autocomplete", "⌥⌘A", checked: autocomplete) { toggleAutocomplete() })
        return m
    }
    
    // View › Editor Layout (a flat list: the menus of Idle have no submenus)
    private func appendLayoutItems(_ m: inout [VSMenuItem]) {
        let canSplit = groups.count < 3 || (editorLayout == .twoRows && groups.count < 4)
        m.append(VSMenuItem.item("Split Editor", "⌘\\", enabled: canSplit) { splitEditor() })
        for l in EditorLayout.allCases {
            let on = editorLayout == l
            m.append(VSMenuItem.item("Editor Layout: \(l.title)", checked: on) { setLayout(l) })
        }
        if groups.count > 1 {
            m.append(VSMenuItem.item("Close Editor Group") { closeGroup(focusedGroup) })
        }
    }
    
    private func toggleMaximizedPanel() {
        panelMaximized.toggle()
        if panelMaximized { showPanel = true }
    }
    
    private func toggleAutocomplete() {
        settings.autocompleteEnabled.toggle()
    }
    
    private func goMenu() -> [VSMenuItem] {
        let hasFile = hasFileOpen
        let several = ws.openNames.count > 1
        let hasError = py.errorLine != nil
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item("Back", "⌃-", enabled: canGoBack) { navigate(-1) })
        m.append(VSMenuItem.item("Forward", "⌃⇧-", enabled: canGoForward) { navigate(1) })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Go to File…", "⌘P") { ExtraCommand.quickOpen.send() })
        m.append(VSMenuItem.item("Go to Line…", "⌃G", enabled: hasFile) { ExtraCommand.goToLine.send() })
        m.append(VSMenuItem.item("Go to Symbol in Editor…", enabled: hasFile) { ExtraCommand.goToSymbol.send() })
        m.append(VSMenuItem.item("Go to Definition", enabled: hasFile) { goToDefinition() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Next Editor", "⇧⌘]", enabled: several) { cycleTab(1) })
        m.append(VSMenuItem.item("Previous Editor", "⇧⌘[", enabled: several) { cycleTab(-1) })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Go to Problem", "⌥⌘E", enabled: hasError) { goToError() })
        return m
    }
    
    private func runMenuItems() -> [VSMenuItem] {
        let hasFile = hasFileOpen
        let paused = py.debug != nil
        let canRun = canRunActive
        let running = py.running
        let hasBreakpoints = !ws.breakpoints.isEmpty
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item(paused ? "Continue" : "Start Debugging", "F5", enabled: paused || canDebugActive) {
            perform(.debug)
        })
        m.append(VSMenuItem.item("Run Without Debugging", "⌃F5", enabled: canRun) { runTapped() })
        m.append(VSMenuItem.item("Stop", "⇧F5", enabled: running) { py.stop() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Step Over", "F10", enabled: paused) { py.debugCommand("over") })
        m.append(VSMenuItem.item("Step Into", "F11", enabled: paused) { py.debugCommand("into") })
        m.append(VSMenuItem.item("Step Out", "⇧F11", enabled: paused) { py.debugCommand("out") })
        m.append(VSMenuItem.item("Continue", "⌃⌘Y", enabled: paused) { py.debugCommand("continue") })
        let back = py.debug?.canStepBack ?? false
        m.append(VSMenuItem.item("Step Back", enabled: paused && back) { py.debugCommand("back") })
        m.append(VSMenuItem.item("Reverse Continue", enabled: paused && back) { py.debugCommand("rcontinue") })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Toggle Breakpoint", "F9", enabled: hasFile) { toggleBreakpointAtCursor() })
        m.append(VSMenuItem.item("Remove All Breakpoints", enabled: hasBreakpoints) { ws.breakpoints = [:] })
        if settings.vizEnabled {
            m.append(VSMenuItem.separator)
            m.append(VSMenuItem.item("Visualize Step by Step", "⌥⌘V", enabled: canVisualizeActive) { visualizeTapped() })
        }
        return m
    }
    
    private func toggleBreakpointAtCursor() {
        if let n = ws.activeName { ws.toggleBreakpoint(n, line: editor.cursor.line) }
    }
    
    private func terminalMenu() -> [VSMenuItem] {
        let canRun = canRunActive
        let running = py.running
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item("New Terminal", "⌃⇧`") { askNewTerminal() })
        m.append(VSMenuItem.item("Split Terminal", "⇧⌘5") { splitTerminal() })
        m.append(VSMenuItem.item("Show Terminal", "⌘J") { showTerminalPanel() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Run Active File", "⌘R", enabled: canRun) { runTapped() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Clear Terminal", "⌘K") { clearActiveTerminal() })
        m.append(VSMenuItem.item("Kill Terminal", enabled: terms.sessions.count > 1 || py.running) { killActiveTerminal() })
        m.append(VSMenuItem.item("Kill Terminal Process", "⌘.", enabled: running) { py.stop() })
        m.append(VSMenuItem.item("Restart Python", enabled: !running) { py.reload() })
        m.append(VSMenuItem.item("Select Interpreter…") { openInterpreterPicker() })
        return m
    }
    
    private func showTerminalPanel() {
        panelTab = .terminal
        withAnimation { showPanel = true }
    }
    
    private func helpMenu() -> [VSMenuItem] {
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item("How to Use") { howTo.shown = true })
        m.append(VSMenuItem.item("Show All Commands", "⇧⌘P") { ExtraCommand.commandPalette.send() })
        if settings.cheatEnabled {
            m.append(VSMenuItem.item("Cheat Sheet", "⌥⌘C") { openSpecial(.cheatSheet) })
        }
        m.append(VSMenuItem.item("Keyboard Shortcuts Reference") { openSpecial(.keybindings) })
        m.append(VSMenuItem.item("Documentation") { openDocs() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Accounts…") { openAccount() })
        m.append(VSMenuItem.item("What's New") { AboutPresenter.shared.open(.news) })
        m.append(VSMenuItem.item("About Idle Pro") { AboutPresenter.shared.open(.main) })
        return m
    }
    
    // Help › Documentation: the Python documentation in the integrated browser
    private func openDocs() {
        if let u = URL(string: "https://docs.python.org/3/") { BrowserStore.shared.newPage(u) }
        openSpecial(.browser)
    }
    
    private func editorAction(_ sel: Selector) {
        guard let tv = editor.textView else { return }
        tv.becomeFirstResponder()
        UIApplication.shared.sendAction(sel, to: tv, from: nil, for: nil)
    }

    private func presentFind(replace: Bool) {
        editor.find.open(replace: replace)
    }

    // MARK: Activity bar (48 pt, compact 36)

    // line: between it and the side bar (in the modern UI only when they are one card)
    func activityBar(line: Bool) -> some View {
        LaunchGuard.mark("drawing: activity bar")
        let activeBorder: Color = settings.backgroundID == "darkplus" ? Color.white : VS.accent
        return VStack(spacing: 0) {
            // it scrolls when the window is low (keyboard on screen): otherwise the icons push the title bar out of sight
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ActivityItem(icon: .files, help: "Explorer (⇧⌘E)", active: showSidebar && sideView == .explorer,
                                 indicator: activeBorder, agentID: "activity.explorer") { showView(.explorer) }
                    ActivityItem(icon: .search, help: "Search (⇧⌘F)", active: showSidebar && sideView == .search,
                                 indicator: activeBorder, agentID: "activity.search") { showView(.search) }
                    ActivityItem(icon: .sourceControl, help: "Source Control (⌃⇧G)", active: showSidebar && sideView == .scm,
                                 indicator: activeBorder,
                                 badge: git.changes.isEmpty ? nil : "\(git.changes.count)", agentID: "activity.scm") { showView(.scm) }
                    ActivityItem(icon: .debugAlt, help: "Run and Debug (⇧⌘D)", active: showSidebar && sideView == .debug,
                                 indicator: activeBorder, badge: py.debug != nil ? "1" : nil, agentID: "activity.debug") { showView(.debug) }
                    ActivityItem(icon: .extensions, help: "Extensions (⇧⌘X)", active: showSidebar && sideView == .extensions,
                                 indicator: activeBorder, agentID: "activity.extensions") { showView(.extensions) }
                    ActivityItem(icon: .beaker, help: "Testing", active: showSidebar && sideView == .testing,
                                 indicator: activeBorder, badge: tests.failedCount > 0 ? "\(tests.failedCount)" : nil,
                                 agentID: "activity.testing") { showView(.testing) }
                    ActivityItem(icon: .liveShare, help: "Aula live (Live Share)", active: showSidebar && sideView == .liveShare,
                                 indicator: activeBorder, badge: live.isActive ? "\(live.participants.count)" : nil, agentID: "activity.liveShare") {
                        bindLive()
                        showView(.liveShare)
                    }
                    // the views of the extensions in the side bar (one icon each)
                    ForEach(extensions.views.filter { $0.location == "sidebar" }) { v in
                        ExtActivityItem(view: v, active: showSidebar && sideView == .ext && extensions.activeSide == v.id,
                                        indicator: activeBorder) { showExtView(v.id) }
                    }
                    if settings.cheatEnabled {
                        ActivityItem(icon: .book, help: "Cheat Sheet (⌥⌘C)", active: activeSpecial == .cheatSheet,
                                     indicator: Color.clear, agentID: "activity.cheatSheet") { openSpecial(.cheatSheet) }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // the photo (or initials) of the profile; opens Accounts: profiles, sync, statistics
            AccountActivityIcon(lit: showAccount) { openAccount() }
                .agentControl("activity.accounts", "Accounts (profiles, sync, statistics)", selected: showAccount) { openAccount() }
            // the gear opens Settings directly (themes and the rest are inside)
            ActivityIcon(icon: .settingsGear, lit: showSettings)
                .onTapGesture { perform(.settings) }
                .vsContextMenu(agent: "activity.settings") { manageMenu() }        // long press: the Manage menu (Keyboard Shortcuts, settings.json…)
                .help("Settings (⌘,)")
                .accessibilityLabel("Settings")
                .accessibilityAddTraits(.isButton)
                .agentControl("activity.settings", "Settings (⌘,)", selected: showSettings) { perform(.settings) }
                .padding(.bottom, 4)
        }
        .frame(width: VS.activityBarWidth)
        .frame(maxHeight: .infinity)
        .background(VS.activityBar)
        .edgeLine(settings.sideBarRight ? .leading : .trailing, line)
    }

    private func accountsMenu() -> [VSMenuItem] {
        [
            VSMenuItem(title: "Idle \(AppInfo.version)", enabled: false),
            VSMenuItem(title: "by \(AppInfo.author)", enabled: false),
            .separator,
            .item("Python \(PythonStore.shared.active.python) (Pyodide)…") { openInterpreterPicker() }
        ]
    }

    private func manageMenu() -> [VSMenuItem] {
        var list: [VSMenuItem] = [
            .item("Command Palette…", "⇧⌘P") { ExtraCommand.commandPalette.send() },
            .separator,
            .item("Settings", "⌘,") { openSpecial(.settings) },
            .item("Keyboard Shortcuts") { openSpecial(.keybindings) },
            .item("Settings (JSON)") { openSpecial(.settingsJSON) }
        ]
        if settings.cheatEnabled { list.append(.item("Cheat Sheet", "⌥⌘C") { openSpecial(.cheatSheet) }) }
        list.append(.separator)
        for t in AppBackground.all {
            list.append(.item("Theme: \(t.name)", checked: settings.backgroundID == t.id) { settings.backgroundID = t.id })
        }
        return list
    }

    // MARK: Status bar (22 pt)

    var statusBar: some View {
        LaunchGuard.mark("drawing: status bar")
        let debugging = py.debug != nil || (py.running && py.debugFile != nil)
        // an extension can color the status bar (idle.window.setStatusBarColor); the debugger's color wins
        let extColor = extensions.statusBarColor
        let bg: Color = debugging ? VS.statusDebug : (extColor.map { Color(hex: $0) } ?? VS.statusBar)
        let fg: Color = debugging ? Color.white : (extColor.map { ExtensionHost.readableText(on: $0) } ?? VS.statusFg)
        return HStack(spacing: 0) {
            // remote indicator
            // classic: white on the accent color; modern UI: just the icon on the status bar
            // tap: Remote - SSH (connect to a host, open a remote folder…)
            Button { openRemotePicker() } label: {
                HStack(spacing: 4) {
                    Codicon(.remote, size: 16, color: remote.isConnected || !VS.modern || debugging ? Color.white : fg)
                    if let s = remote.status {
                        Text(s).font(.system(size: 12)).foregroundStyle(Color.white).lineLimit(1)
                    } else if let h = remote.connected {
                        Text("SSH: \(h.host)").font(.system(size: 12)).foregroundStyle(Color.white).lineLimit(1)
                    }
                }
                .padding(.horizontal, remote.isConnected || remote.status != nil ? 8 : 0)
                .frame(minWidth: 34, minHeight: VS.statusBarHeight)
                // only the bar: a color goes down to the edge of the screen by itself, over the line of the AI at work
                .background(remote.isConnected || remote.status != nil ? VS.accent : (VS.modern ? Color.clear : VS.accent), ignoresSafeAreaEdges: [])
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(remote.connected.map { "Editing on \($0.label)" } ?? "Open a Remote Window")
            .agentControl("status.remote", remote.connected.map { "Editing on \($0.label)" } ?? "Open a Remote Window") { openRemotePicker() }
            StatusItem(fg: fg, help: ws.locationLabel, agentID: "status.folder", agentText: ws.folderTitle) {
                Codicon(ws.isICloud ? .cloud : .folder, size: 14, color: fg)
                Text(ws.folderTitle)
            } action: { sheet = .folder }
            gitStatusItems(fg)
            StatusItem(fg: fg, help: "Problems", agentID: "status.problems",
                       agentText: "\((py.errorLine == nil ? 0 : 1) + lint.errorCount(ws) + extensions.diagnosticErrors) errors, \(lint.warningCount(ws) + extensions.diagnosticWarnings) warnings") {
                Codicon(.error, size: 14, color: fg)
                Text("\((py.errorLine == nil ? 0 : 1) + lint.errorCount(ws) + extensions.diagnosticErrors)")
                Codicon(.warning, size: 14, color: fg).padding(.leading, 2)
                Text("\(lint.warningCount(ws) + extensions.diagnosticWarnings)")
            } action: { togglePanel(.problems) }
            if tests.chordPending {
                StatusItem(fg: fg, help: tests.chordKey == "⌘K" ? "⌘K Z Zen Mode · ⌘K ⌘I Show Hover · ⌘K ⌘S Keyboard Shortcuts"
                               : "⌘; A run all · F current file · C at cursor · E failed · L last run (⌘ debug, ⇧⌘ coverage)",
                           agentID: "status.chord", agentText: "(\(tests.chordKey)) was pressed. Waiting for second key of chord…", usable: false) {
                    Text("(\(tests.chordKey)) was pressed. Waiting for second key of chord…")
                } action: {}
            }
            if py.running {
                StatusItem(fg: fg, help: "", agentID: "status.running", agentText: runningLabel) {
                    Codicon(py.debug != nil ? .debugPause : .play, size: 14, color: fg)
                    Text(runningLabel)
                } action: { panelTab = .terminal; showPanel = true }
            }
            Spacer(minLength: 0)
            // like VS Code: the less important items are hidden when there's no room (never cut in half)
            ViewThatFits(in: .horizontal) {
                statusDetails(fg, level: 2)
                statusDetails(fg, level: 1)
                statusDetails(fg, level: 0)
                statusDetails(fg, level: -1)       // only where the cursor is
                Color.clear.frame(width: 0, height: 1)
            }
            pythonStatus(fg)
            StatusItem(fg: fg, help: notifications.doNotDisturb ? "Do Not Disturb" : "Notifications", agentID: "status.notifications") {
                Codicon(notifications.doNotDisturb ? .bellSlash : (notifications.unread ? .bellDot : .bell), size: 14, color: fg)
            } action: { notifications.centerOpen.toggle() }
                .padding(.trailing, 6)
        }
        .font(.system(size: 12))
        .frame(height: VS.statusBarHeight)
        .background {
            // the bar, and under it (the edge of the screen) Claude's color while Claude works
            VStack(spacing: 0) {
                bg.frame(height: VS.statusBarHeight)
                ClaudeEdge(base: bg)
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) { VS.border.frame(height: debugging || VS.modern ? 0 : 1) }
    }

    @ViewBuilder private func statusDetails(_ fg: Color, level: Int) -> some View {
        HStack(spacing: 0) {
            if activeSpecial == nil, let n = ws.activeName {
                if editor.columnMode {
                    StatusItem(fg: fg, help: "Disable Column Selection Mode", agentID: "status.columnSelection") { Text("Column Selection") } action: {
                        editor.columnMode = false
                    }
                }
                // a notebook, a picture…: the line was the one of the file open before
                let code = Workspace.isText(n) && Workspace.ext(n) != "ipynb"
                if code { CursorStatusItem(fg: fg, cursor: editor.cursor) }
                if code && !narrow && level >= 2 {
                    StatusItem(fg: fg, help: "Select Indentation", agentID: "status.indentation", agentText: "Spaces: 4", usable: false) { Text("Spaces: 4") } action: {}
                    StatusItem(fg: fg, help: "Select Encoding", agentID: "status.encoding", agentText: "UTF-8", usable: false) { Text("UTF-8") } action: {}
                    StatusItem(fg: fg, help: "Select End of Line Sequence", agentID: "status.eol", agentText: "LF", usable: false) { Text("LF") } action: {}
                }
                if level >= 0 {
                StatusItem(fg: fg, help: "Select Language Mode", agentID: "status.language", agentText: languageName(n), usable: false) {
                    Codicon(.code, size: 14, color: fg)
                    Text(languageName(n))
                } action: {}
                }
                // "Go Live" of the Live Server extension: the page next to the editor, updated while typing
                if level >= 0, [.html, .css, .javascript].contains(SyntaxLanguage.of(n)) {
                    StatusItem(fg: fg, help: showPreview ? "Close the Live Preview" : "Click to run the Live Preview", agentID: "status.goLive") {
                        Codicon(.broadcast, size: 14, color: fg)
                        Text(showPreview ? "Live" : "Go Live")
                    } action: { toggleLivePreview() }
                }
            }
            // Aula live: the people in the session (like the Live Share item of VS Code)
            if live.isActive && level >= 0 {
                StatusItem(fg: fg, help: live.role == .host ? "Sharing · code \(live.code)" : "Joined Aula live", agentID: "status.liveShare") {
                    Codicon(.liveShare, size: 14, color: fg)
                    Text("\(live.participants.count)")
                } action: { showView(.liveShare) }
            }
            // the Claude app connector: connected / working
            if LaunchOptions.current.connector && level >= 0 {
            BridgeStatusItem(fg: fg) {
                withAnimation(.easeOut(duration: 0.12)) { showAIMenu.toggle() }
            }
            }
            // the items of the extensions (Word Count, Pomodoro…)
            ForEach(Array(extensions.statusItems.prefix(level >= 2 ? 99 : (level == 1 ? 2 : 0)))) { it in
                StatusItem(fg: fg, help: it.tooltip, agentID: "status.extension:" + it.text, agentText: it.text, usable: it.command != nil) { Text(it.text) } action: {
                    if let c = it.command { extensions.run(command: c) }
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder private func pythonStatus(_ fg: Color) -> some View {
        if py.loadFailed {
            StatusItem(fg: fg, help: "Python couldn't be loaded: retry, or choose another version", agentID: "status.pythonRetry") {
                Codicon(.warning, size: 14, color: VS.warningFg)
                Text("Python failed · Retry")
            } action: { py.reload() }
            StatusItem(fg: fg, help: "Select Interpreter", agentID: "status.interpreter",
                       agentText: "Python \(PythonStore.shared.active.python) (Pyodide)") {
                Text("\(PythonStore.shared.active.python) (Pyodide)")
            } action: { openInterpreterPicker() }
        } else if !py.ready {
            StatusItem(fg: fg, help: "Loading Python", agentID: "status.interpreter", agentText: "Loading Python…", usable: false) {
                ProgressView().controlSize(.mini).tint(fg).scaleEffect(0.7)
                Text("Loading Python…")
            } action: {}
        } else {
            StatusItem(fg: fg, help: "Select Interpreter", agentID: "status.interpreter",
                       agentText: "Python \(PythonStore.shared.active.python) (Pyodide)") {
                Text("\(PythonStore.shared.active.python) (Pyodide)")
            } action: { openInterpreterPicker() }
        }
    }

    private var runningLabel: String {
        if let d = py.debug { return d.replay ? "Paused on line \(d.line) (history)" : "Paused on line \(d.line)" }
        if let f = py.debugFile { return "Debugging \(Workspace.displayName(f))" }
        return "Running"
    }
    
    // the language in the status bar, as VS Code names it (FileTypes.swift / Languages.swift)
    func languageName(_ path: String) -> String { FileTypes.displayName(path) }
}

// MARK: - Small views of the chrome

struct MenuBarTitle: View {
    let title: String
    let open: Bool
    @State private var hover = false

    var body: some View {
        Text(title)
            .font(.system(size: 13))
            .foregroundStyle(VS.titleFg)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background((open || hover) ? Color.white.opacity(0.1) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .onHover { hover = $0 }
    }
}

struct CommandCenterBox: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Codicon(.search, size: 14, color: VS.titleFg)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(VS.titleFg)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .background(Color.white.opacity(hover ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0xCCCCCC).opacity(0.2), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Search \(title) (⌘P)")
    }
}

struct ActivityIcon: View {
    let icon: CI
    var lit: Bool = false
    @State private var hover = false

    var body: some View {
        Codicon(icon, size: VS.activityIcon, color: (lit || hover) ? VS.activityFg : VS.activityInactive)
            .frame(width: VS.activityBarWidth, height: VS.activityBarWidth)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

struct ActivityItem: View {
    let icon: CI
    let help: String
    let active: Bool
    let indicator: Color
    var badge: String? = nil
    var agentID: String? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Codicon(icon, size: VS.activityIcon, color: (active || hover) ? VS.activityFg : VS.activityInactive)
                .frame(width: VS.activityBarWidth, height: VS.activityBarWidth)
                // modern UI: a rounded square behind the active icon instead of the line on the left
                .background {
                    if VS.modern && (active || hover) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(active ? Color(hex: 0x313233) : VS.listHover)
                            .frame(width: VS.activityMark, height: VS.activityMark)
                    }
                }
                .overlay(alignment: SettingsStore.shared.sideBarRight ? .trailing : .leading) {
                    if active && !VS.modern { indicator.frame(width: 2) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let b = badge {
                        Text(b)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(VS.accent, in: Circle())
                            .padding(.trailing, SettingsStore.shared.compactBars ? 2 : 8).padding(.bottom, SettingsStore.shared.compactBars ? 2 : 8)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
        .agentControl(agentID ?? AgentUI.autoID(help), help, role: "tab", value: badge, selected: active, action: action)
    }
}

struct StatusItem<Content: View>: View {
    let fg: Color
    let help: String
    var agentID: String? = nil           // computer use: the id Claude taps
    var agentText: String? = nil         // what the item says (for Claude)
    var usable = true                    // false: it does nothing yet (Claude gets unsupported_action)
    var sensitive = false                // Claude asks the user before tapping it
    @ViewBuilder let content: () -> Content
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) { content() }
                .foregroundStyle(fg)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 5)
                .frame(height: VS.statusBarHeight)
                .background(hover ? Color.white.opacity(0.12) : Color.clear, ignoresSafeAreaEdges: [])
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 2)
        .onHover { hover = $0 }
        .help(help)
        .agentControl(agentID ?? AgentUI.autoID(help), help.isEmpty ? (agentText ?? "") : help, role: "status",
                      value: agentText, sensitive: sensitive, action: usable ? action : nil)
    }
}

// "Ln 12, Col 5": observes only the cursor, so moving it redraws just this item
struct CursorStatusItem: View {
    let fg: Color
    @ObservedObject var cursor: CursorStatus

    var body: some View {
        StatusItem(fg: fg, help: "Go to Line/Column", agentID: "status.cursor",
                   agentText: "Ln \(cursor.line), Col \(cursor.column)") {
            Text(cursor.selected > 0
                 ? "Ln \(cursor.line), Col \(cursor.column) (\(cursor.selected) selected)"
                 : "Ln \(cursor.line), Col \(cursor.column)")
        } action: { ExtraCommand.goToLine.send() }
    }
}
