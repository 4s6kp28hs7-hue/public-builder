import SwiftUI
import UIKit
import Combine
import GameController

// MARK: - Split terminal like VS Code (phase 3, 17 Dec)
// The TERMINAL panel has more terminals: the list on the right (when there are two or more), New Terminal (+, ⌃⇧`),
// Split Terminal (the split icon, ⇧⌘5: a terminal next to the active one, in the same group), Kill Terminal
// (trash). The terminals of a group are side by side with a sash between them; a tap (or ⌥⌘← / ⌥⌘→) moves the focus.
// Terminal 1 is the one of Run, the debugger, notebooks and Remote - SSH (the main Python of the window).
// While connected with SSH there are also real terminals (RealTerminal.swift): a shell of the computer, for vim, htop…
// Every other terminal has its own process: its own Python (a PythonRunner with primary false), started the first
// time a Python command needs it, with its own variables, python3 interactive mode and running program — so two
// programs can run at the same time. Killing the terminal ends its Python.

@MainActor
final class TerminalSession: ObservableObject, Identifiable {
    let id = UUID()
    let number: Int
    let primary: Bool
    let log: TerminalLog
    let real: RealTerminal?                  // a shell of the computer connected with SSH (then there is no Python)
    @Published private(set) var runner: PythonRunner?
    @Published private(set) var title = "zsh"
    // what was started last (Python, node, sqlite3): the name while it runs, like the tabs of VS Code
    var runTitle = "Python"
    private var watch: [AnyCancellable] = []

    init(number: Int, primary: Bool, log: TerminalLog, runner: PythonRunner?, real: RealTerminal? = nil) {
        self.real = real
        self.number = number
        self.primary = primary
        self.log = log
        self.runner = runner
        if let r = real { watch = [r.$title.sink { [weak self] t in if self?.title != t { self?.title = t } }] }
    }

    func setRunner(_ r: PythonRunner) {
        runner = r
        // the name follows what runs: python3 (interactive), the program, or zsh
        let update: () -> Void = { [weak self, weak r] in
            guard let self = self, let r = r else { return }
            let t = r.replActive ? "python3" : (r.running ? self.runTitle : "zsh")
            if self.title != t { self.title = t }
        }
        watch = [r.$replActive.sink { _ in DispatchQueue.main.async { MainActor.assumeIsolated { update() } } },
                 r.$running.sink { _ in DispatchQueue.main.async { MainActor.assumeIsolated { update() } } }]
    }

    // a line in this terminal (through its Python, so the order stays right, or straight in the log)
    func write(_ text: String, _ kind: OutLine.Kind) {
        if let r = runner {
            r.log(text, kind)
        } else {
            log.lines.append(OutLine(text: text, kind: kind))
            if log.lines.count > 3000 { log.lines.removeFirst(log.lines.count - 3000) }
        }
    }

    func clear() {
        if let r = real { r.clear() } else if let r = runner { r.clear() } else { log.lines.removeAll { !$0.output } }
    }
}

@MainActor
final class TerminalManager: ObservableObject {
    @Published private(set) var sessions: [TerminalSession] = []
    @Published private(set) var groups: [[UUID]] = []          // the terminals side by side, group by group
    @Published var activeID: UUID?
    @Published var weights: [UUID: CGFloat] = [:]              // the width of each terminal in its group
    @Published var listWidth: CGFloat {
        didSet { UserDefaults.standard.set(Double(listWidth), forKey: "terminal.listWidth") }
    }
    @Published private var places: [Int: String] = [:]         // cd: the folder of each terminal ("" = the open one)
    var here = ""                                              // the one of the command that is starting
    func place(_ s: TerminalSession?) -> String { places[s?.primary == false ? s?.number ?? 1 : 1] ?? "" }
    func move(_ s: TerminalSession?, to folder: String) { places[s?.primary == false ? s?.number ?? 1 : 1] = folder }
    var onFilesWritten: (([String: String]) -> Void)?
    var workspace: (() -> (URL, [String: String], [String])?)?           // the binary files Python sees (PythonRunner.workspace)
    private var nextNumber = 2

    // every terminal after the first has its own Python: a limit keeps the memory of the iPad safe
    static let maxTerminals = 6

    init() {
        let w = UserDefaults.standard.double(forKey: "terminal.listWidth")
        listWidth = w > 0 ? CGFloat(w) : 150
    }

    // terminal 1: the Python of the window
    func attach(_ py: PythonRunner) {
        guard sessions.isEmpty else { return }
        let s = TerminalSession(number: 1, primary: true, log: py.term, runner: py)
        sessions = [s]
        groups = [[s.id]]
        activeID = s.id
    }

    func session(_ id: UUID) -> TerminalSession? { sessions.first { $0.id == id } }
    var primary: TerminalSession? { sessions.first { $0.primary } }
    var active: TerminalSession? { activeID.flatMap { session($0) } ?? sessions.first }
    var activeGroupIndex: Int {
        guard let a = activeID else { return 0 }
        return groups.firstIndex { $0.contains(a) } ?? 0
    }
    var activeGroup: [TerminalSession] {
        let i = activeGroupIndex
        return groups.indices.contains(i) ? groups[i].compactMap { session($0) } : []
    }
    // the Pythons of the extra terminals (their web views are kept in the window, hidden)
    var extraRunners: [PythonRunner] { sessions.filter { !$0.primary }.compactMap { $0.runner } }

    private func make() -> TerminalSession? {
        guard sessions.filter({ $0.real == nil }).count < TerminalManager.maxTerminals else {
            AppNotifications.shared.post("At most \(TerminalManager.maxTerminals) terminals: each one has its own Python. Kill one first.")
            return nil
        }
        let s = TerminalSession(number: nextNumber, primary: false, log: TerminalLog(), runner: nil)
        nextNumber += 1
        sessions.append(s)
        return s
    }

    @discardableResult func newTerminal() -> TerminalSession? {
        guard let s = make() else { return nil }
        groups.append([s.id])
        activeID = s.id
        return s
    }

    // a new terminal next to the active one, in its group
    @discardableResult func split() -> TerminalSession? {
        guard let s = make() else { return nil }
        putNext(s)
        return s
    }

    private func putNext(_ s: TerminalSession) {
        let gi = activeGroupIndex
        if groups.indices.contains(gi), let a = activeID, let pos = groups[gi].firstIndex(of: a) {
            groups[gi].insert(s.id, at: pos + 1)
        } else {
            groups.append([s.id])
        }
        activeID = s.id
    }

    // a terminal of the SSH connection
    func add(_ r: RealTerminal, split: Bool) -> TerminalSession {
        let s = TerminalSession(number: nextNumber, primary: false, log: TerminalLog(), runner: nil, real: r)
        nextNumber += 1
        sessions.append(s)
        if split { putNext(s) } else { groups.append([s.id]); activeID = s.id }
        return s
    }

    // its shell ended, or the connection was closed: only the tab goes
    func remove(_ r: RealTerminal) {
        r.close(end: false)
        if let s = sessions.first(where: { $0.real === r }) { drop(s.id) }
    }

    func kill(_ r: RealTerminal) {
        if let s = sessions.first(where: { $0.real === r }) { kill(s.id) }
    }

    // terminal 1 stays (Run and the debugger write there): its program stops and it is cleared
    func kill(_ id: UUID) {
        guard let s = session(id) else { return }
        if s.primary {
            if s.runner?.running == true { s.runner?.stop() }
            s.clear()
            return
        }
        if s.runner?.running == true { s.runner?.stop() }
        s.real?.close(end: true)
        drop(id)
    }

    private func drop(_ id: UUID) {
        let gi = groups.firstIndex { $0.contains(id) }
        var next: UUID?
        if let gi = gi, let pos = groups[gi].firstIndex(of: id) {
            let g = groups[gi]
            if g.count > 1 { next = g[pos > 0 ? pos - 1 : 1] }
        }
        sessions.removeAll { $0.id == id }
        for i in groups.indices { groups[i].removeAll { $0 == id } }
        groups.removeAll { $0.isEmpty }
        weights[id] = nil
        if activeID == id { activeID = next ?? groups.last?.last ?? primary?.id }
    }

    func focus(_ id: UUID) { if activeID != id { activeID = id } }
    func focusPrimary() { if let p = primary { focus(p.id) } }

    // ⌥⌘← / ⌥⌘→: the previous / next terminal of the group (then of the other groups)
    func focusNext(_ delta: Int) {
        let all = groups.flatMap { $0 }
        guard all.count > 1, let a = activeID, let i = all.firstIndex(of: a) else { return }
        activeID = all[(i + delta + all.count) % all.count]
    }

    // the Python of a terminal (made the first time it's needed)
    func runner(for s: TerminalSession) -> PythonRunner {
        if let r = s.runner { return r }
        let r = PythonRunner(term: s.log, primary: false)
        r.onFilesWritten = onFilesWritten
        r.workspace = workspace
        s.setRunner(r)
        r.log("Starting Python for this terminal (its own process)…", .info)
        return r
    }

    func weight(_ id: UUID) -> CGFloat { weights[id] ?? 1 }

    // a short description (for the AI)
    func describe(primaryTitle: String) -> String {
        var out: [String] = []
        for (gi, g) in groups.enumerated() {
            for id in g {
                guard let s = session(id) else { continue }
                var line = "Terminal \(s.number): \(s.primary ? primaryTitle : s.title)"
                if s.primary { line += " (Run, debugger and Remote write here)" }
                if s.runner?.running == true { line += " — running" }
                if s.runner?.replActive == true { line += " — python3 interactive" }
                if let r = s.real { line += " — SSH terminal on \(r.host) (a real screen, \(r.sizeText); \(r.stateText))" }
                if !s.primary && s.runner == nil && s.real == nil { line += " — Python not started yet" }
                if g.count > 1 { line += " — split group \(gi + 1)" }
                if id == activeID { line += " (active)" }
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }
}

// MARK: - The area of the terminals: the active group side by side, the list on the right

struct TerminalArea: View {
    @ObservedObject var terms: TerminalManager
    let primaryTitle: String
    let pane: (TerminalSession, Bool) -> AnyView          // the terminal, and whether it's the active one
    @State private var listStart: CGFloat?
    @State private var sashStart: (CGFloat, CGFloat)?

    var body: some View {
        GeometryReader { geo in
            let showList = terms.sessions.count > 1
            let n = CGFloat(max(1, terms.activeGroup.count))
            // the list gives up room first: when the terminals would get too narrow it shows only icons and numbers
            let most = min(geo.size.width * 0.45, geo.size.width - n * TerminalArea.minPane)
            let compact = most < 110
            let listW: CGFloat = showList ? (compact ? 40 : min(max(110, terms.listWidth), most)) : 0
            HStack(spacing: 0) {
                panes(CGSize(width: geo.size.width - listW - (showList ? 1 : 0), height: geo.size.height))
                if showList {
                    Rectangle().fill(VS.border).frame(width: 1)
                        .overlay {
                            if !compact {
                                Sash(axis: .vertical, onChange: { d in
                                    if listStart == nil { listStart = listW }
                                    terms.listWidth = min(max(110, (listStart ?? 150) - d), most)
                                }, onEnd: { listStart = nil },
                                onDoubleTap: { terms.listWidth = 150 },
                                agentID: "sash.terminalList", agentLabel: "Width of the list of terminals")
                            }
                        }
                        .zIndex(1)
                    TerminalTabsList(terms: terms, primaryTitle: primaryTitle, compact: compact)
                        .frame(width: listW)
                }
            }
        }
    }

    static let minPane: CGFloat = 220            // about 25 characters

    // side by side, one above the other when they are too narrow, only the active one when they are too low as well
    private func panes(_ size: CGSize) -> some View {
        let group = terms.activeGroup
        let way = SplitWay.choose(group.count, width: size.width, height: size.height, minWidth: TerminalArea.minPane - 1, minHeight: 72)
        let shown = way == .activeOnly ? group.filter { $0.id == terms.activeID } : group
        let rows = way == .rows
        let usable = max(1, (rows ? size.height : size.width) - CGFloat(max(0, shown.count - 1)))
        let weights = shown.map { terms.weight($0.id) }
        let total = max(0.001, weights.reduce(0, +))
        let sizes = SplitWay.shares(usable, weights, min: rows ? 48 : 120)
        // the same views in every arrangement: turning the iPad doesn't start them again
        let place = rows ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return place {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, s in
                if i > 0 {
                    divider(shown[i - 1].id, s.id, rows: rows, total: total, usable: usable, index: i)
                }
                paneView(s, split: group.count > 1)
                    .frame(width: rows ? nil : sizes[i], height: rows ? sizes[i] : nil)
                    .clipped()
            }
        }
        .frame(width: max(1, size.width), height: max(1, size.height))
        .clipped()
    }

    private func paneView(_ s: TerminalSession, split: Bool) -> some View {
        let active = s.id == terms.activeID
        return pane(s, active)
            .frame(maxHeight: .infinity)
            .overlay {
                if split && active {
                    Rectangle().strokeBorder(VS.accent.opacity(0.7), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { terms.focus(s.id) })
    }

    // the line between two terminals of a group: drag to share the width
    private func divider(_ left: UUID, _ right: UUID, rows: Bool, total: CGFloat, usable: CGFloat, index: Int) -> some View {
        Rectangle().fill(VS.border).frame(width: rows ? nil : 1, height: rows ? 1 : nil)
            .overlay {
                Sash(axis: rows ? .horizontal : .vertical, onChange: { d in
                    if sashStart == nil { sashStart = (terms.weight(left), terms.weight(right)) }
                    guard let st = sashStart else { return }
                    let l = st.0, r = st.1
                    let delta = d * total / usable
                    let minW = total * 0.12
                    let nl = min(max(minW, l + delta), l + r - minW)
                    terms.weights[left] = nl
                    terms.weights[right] = l + r - nl
                }, onEnd: { sashStart = nil },
                onDoubleTap: {
                    let sum = terms.weight(left) + terms.weight(right)
                    terms.weights[left] = sum / 2
                    terms.weights[right] = sum / 2
                },
                agentID: "sash.terminal.\(index)", agentLabel: "Line between split terminals \(index) and \(index + 1)")
            }
            .zIndex(1)
    }
}

// The list of the terminals (right of the panel), like the tabs of VS Code: split groups joined by a line
struct TerminalTabsList: View {
    @ObservedObject var terms: TerminalManager
    let primaryTitle: String
    var compact = false                  // little room: only the icon and the number

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    let s = row.session
                    TerminalTabRow(session: s, primaryTitle: primaryTitle, tree: row.tree,
                                   active: s.id == terms.activeID, compact: compact,
                                   onSelect: { terms.focus(s.id) },
                                   onSplit: { terms.focus(s.id); terms.split() },
                                   onKill: { terms.kill(s.id) })
                }
            }
            .padding(.vertical, 4)
        }
        .background(VS.panel)
    }

    struct Row: Identifiable {
        let session: TerminalSession
        let tree: String?
        var id: UUID { session.id }
    }

    // every terminal with its mark of the split group: ┌ ├ └ (nothing when it's alone)
    private var rows: [Row] {
        var out: [Row] = []
        for g in terms.groups {
            for (j, id) in g.enumerated() {
                guard let s = terms.session(id) else { continue }
                let tree: String? = g.count < 2 ? nil : (j == 0 ? "┌" : (j == g.count - 1 ? "└" : "├"))
                out.append(Row(session: s, tree: tree))
            }
        }
        return out
    }
}

struct TerminalTabRow: View {
    @ObservedObject var session: TerminalSession
    let primaryTitle: String
    let tree: String?
    let active: Bool
    var compact = false
    let onSelect: () -> Void
    let onSplit: () -> Void
    let onKill: () -> Void
    @State private var hover = false

    private var title: String { session.primary ? primaryTitle : session.title }

    var body: some View {
        HStack(spacing: 4) {
            if !compact {
                Text(tree ?? " ")
                    .font(MonoFont.font(12)).foregroundStyle(VS.descFg)
                    .frame(width: 10)
            }
            Codicon(session.real == nil ? .terminal : .remote, size: 13, color: active ? VS.fg : VS.descFg)
            Text(compact ? "\(session.number)" : title)
                .font(.system(size: 12)).foregroundStyle(active ? VS.fg : VS.descFg)
                .lineLimit(1)
            Spacer(minLength: 2)
            if (hover || active) && !compact {
                ActionButton(icon: .splitHorizontal, help: "Split Terminal", size: 20, iconSize: 13,
                             agentID: "terminal.tab:\(session.number)/split", action: onSplit)
                ActionButton(icon: .trash, help: "Kill Terminal", size: 20, iconSize: 13,
                             agentID: "terminal.tab:\(session.number)/kill", action: onKill)
            }
        }
        .padding(.leading, 6).padding(.trailing, 4)
        .frame(height: VS.rowHeight + 2)
        .background(active ? VS.listActiveSel : (hover ? Color.white.opacity(0.05) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: onSelect)
        .agentControl("terminal.tab:\(session.number)", "Terminal \(session.number): \(title)", role: "tab",
                      selected: active, action: onSelect)
    }
}

// MARK: - An extra terminal (its own Python)

struct ExtraTerminalPane: View {
    @ObservedObject var session: TerminalSession
    let fontSize: CGFloat
    let basePrompt: String
    let active: Bool
    let sourceLine: (String, Int) -> String?
    let onGoToLine: (String, Int) -> Void
    let onCommand: (String) -> Void

    var body: some View {
        if let r = session.runner {
            ExtraRunnerPane(session: session, runner: r, fontSize: fontSize, basePrompt: basePrompt, active: active,
                            sourceLine: sourceLine, onGoToLine: onGoToLine, onCommand: onCommand)
        } else {
            TerminalOutputView(term: session.log, fontSize: fontSize, prompt: basePrompt,
                               onCommand: onCommand,
                               agentSuffix: active ? "" : "@\(session.number)", focusKey: session.id.uuidString)
        }
    }
}

struct ExtraRunnerPane: View {
    @ObservedObject var session: TerminalSession
    @ObservedObject var runner: PythonRunner
    let fontSize: CGFloat
    let basePrompt: String
    let active: Bool
    let sourceLine: (String, Int) -> String?
    let onGoToLine: (String, Int) -> Void
    let onCommand: (String) -> Void

    var body: some View {
        let file = runner.errorFile ?? "main.py"
        TerminalOutputView(term: session.log, fontSize: fontSize,
                           fileName: Workspace.displayName(file),
                           sourceLine: { n in sourceLine(file, n) },
                           onGoToLine: { n in onGoToLine(file, n) },
                           prompt: runner.replActive ? (runner.replMore ? "... " : ">>> ") : basePrompt,
                           running: runner.running,
                           sessionOpen: runner.replActive,
                           onCommand: onCommand,
                           agentSuffix: active ? "" : "@\(session.number)", focusKey: session.id.uuidString)
    }
}

// MARK: - The header of the TERMINAL panel: the active terminal, its state, and the buttons

struct TerminalPanelActions: View {
    @ObservedObject var terms: TerminalManager
    @ObservedObject var py: PythonRunner
    @ObservedObject var remote = RemoteSession.shared
    let primaryTitle: String
    var compact = false                  // little room: without the name and Clear (⌘K)
    let onNew: () -> Void
    let onNewSSH: () -> Void
    let onSplit: () -> Void
    let onKill: () -> Void
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if compact {
                if py.running && terms.active?.primary != false {
                    ActionButton(icon: .debugStop, help: "Kill Terminal Process (⌘.)", color: VS.debugRed, agentID: "panel.kill") { py.stop() }
                }
            } else if let s = terms.active, !s.primary {
                ExtraTerminalStatus(session: s)
            } else if remote.isConnected {
                status(title: "ssh", ready: remote.status == nil, running: remote.running) { remote.stop() }
            } else {
                status(title: primaryTitle, ready: py.ready, running: py.running) { py.stop() }
            }
            if let h = remote.connected {
                // connected: the + asks which one (chosen by Tommaso)
                MenuButton(id: "panel.newTerminal", alignRight: true, agentLabel: "New Terminal: SSH or Python", items: {
                    [VSMenuItem.item("SSH: \(h.label)") { onNewSSH() }, VSMenuItem.item("Python on This iPad") { onNew() }]
                }) { open in
                    HStack(spacing: 0) {
                        Codicon(.add, size: 16, color: VS.fg)
                        Codicon(.chevronDown, size: 11, color: VS.fg)
                    }
                    .frame(width: 32, height: 22)
                    .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                }
            } else {
                ActionButton(icon: .add, help: "New Terminal (⌃⇧`)", agentID: "panel.newTerminal", action: onNew)
            }
            ActionButton(icon: .splitHorizontal, help: "Split Terminal (⇧⌘5)", agentID: "panel.splitTerminal", action: onSplit)
            ActionButton(icon: .trash, help: "Kill Terminal", agentID: "panel.killTerminal", action: onKill)
            if !compact {
                ActionButton(icon: .clearAll, help: "Clear Terminal (⌘K in the terminal)", agentID: "panel.clearTerminal", action: onClear)
            }
        }
    }

    @ViewBuilder fileprivate func status(title: String, ready: Bool, running: Bool, stop: @escaping () -> Void) -> some View {
        TerminalStatusLabel(title: title, ready: ready)
        if running {
            ActionButton(icon: .debugStop, help: "Kill Terminal Process (⌘.)", color: VS.debugRed, agentID: "panel.kill", action: stop)
        }
    }
}

struct TerminalStatusLabel: View {
    let title: String
    let ready: Bool

    var body: some View {
        HStack(spacing: 4) {
            Codicon(.terminal, size: 14, color: VS.fg)
            Text(title).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
            Circle().fill(ready ? Color(hex: 0x89D185) : Color(hex: 0xCCA700)).frame(width: 6, height: 6)
        }
        .padding(.horizontal, 6)
        .help(ready ? "Python \(PythonStore.shared.active.python) ready" : "Loading Python…")
    }
}

struct ExtraTerminalStatus: View {
    @ObservedObject var session: TerminalSession

    var body: some View {
        if let r = session.real {
            RealTerminalStatus(terminal: r)
        } else if let r = session.runner {
            ExtraRunnerStatus(session: session, runner: r)
        } else {
            TerminalStatusLabel(title: session.title, ready: true)
        }
    }
}

struct RealTerminalStatus: View {
    @ObservedObject var terminal: RealTerminal

    var body: some View {
        HStack(spacing: 4) {
            Codicon(.remote, size: 14, color: VS.fg)
            Text(terminal.title).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
            Circle().fill(Color(hex: terminal.state == .running ? 0x89D185 : 0xCCA700)).frame(width: 6, height: 6)
        }
        .padding(.horizontal, 6)
        .help("\(terminal.host) — \(terminal.stateText)")
    }
}

struct ExtraRunnerStatus: View {
    @ObservedObject var session: TerminalSession
    @ObservedObject var runner: PythonRunner

    var body: some View {
        TerminalStatusLabel(title: session.title, ready: runner.ready)
        if runner.running {
            ActionButton(icon: .debugStop, help: "Kill Terminal Process (⌘.)", color: VS.debugRed, agentID: "panel.kill") { runner.stop() }
        }
    }
}

// MARK: - The window: terminals, their commands, the shortcuts

extension ContentView {
    // the zsh prompt of this iPad (the extra terminals are never on the remote computer)
    func localPrompt(_ s: TerminalSession?) -> String {
        let at = shellFolder(of: s)
        return "pyodide@\(ContentView.hostName) \(at.isEmpty ? ws.folderTitle : Workspace.displayName(at)) % "
    }
    // where a terminal is; back to the top when that folder isn't there any more
    func shellFolder(of s: TerminalSession?) -> String {
        let at = terms.place(s)
        return at.isEmpty || ws.folders.contains(at) ? at : ""
    }

    func showTerminals() {
        panelTab = .terminal
        if !showPanel { withAnimation(.easeInOut(duration: 0.15)) { showPanel = true } }
    }

    func newTerminal() {
        if terms.sessions.isEmpty { terms.attach(py) }
        showTerminals()
        terms.newTerminal()
    }

    func newSSHTerminal() {
        if terms.sessions.isEmpty { terms.attach(py) }
        bindRemote()
        showTerminals()
        focusScreen(remote.newScreen())
    }

    // from the keyboard and the menus: while connected it asks which one, like the + of the panel
    func askNewTerminal() {
        guard let h = remote.connected else { newTerminal(); return }
        AppQuestion(title: "New Terminal", message: "On \(h.label), or with the Python of this iPad?", button: "SSH", icon: .terminal,
                    second: "Python", onSecond: { newTerminal() }, action: { _ in newSSHTerminal() }).ask()
    }

    // with a real keyboard it can be used at once; the one on screen opens with a tap
    func focusScreen(_ s: TerminalSession?) {
        guard let r = s?.real, GCKeyboard.coalesced != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if r.view.window != nil { _ = r.view.becomeFirstResponder() } }
    }

    // next to the active one, and of the same kind
    func splitTerminal() {
        if terms.sessions.isEmpty { terms.attach(py) }
        showTerminals()
        if terms.active?.real != nil, remote.isConnected { bindRemote(); focusScreen(remote.newScreen(split: true)); return }
        terms.split()
    }

    func killActiveTerminal() {
        guard let s = terms.active else { return }
        terms.kill(s.id)
    }

    func clearActiveTerminal() {
        if let s = terms.active, !s.primary { s.clear() } else { py.clear() }
    }

    func focusTerminal(_ delta: Int) {
        showTerminals()
        terms.focusNext(delta)
    }

    // a line typed in a terminal: terminal 1 as before (Python, Remote, the shell), the others in their own Python
    func terminalCommand(_ line: String, in s: TerminalSession) {
        terms.focus(s.id)
        if let r = s.real { r.type(line + "\n"); return }
        if s.primary {
            terminalCommand(line)
            return
        }
        if let r = s.runner, r.replActive {
            r.replPush(line)
            return
        }
        runShell(line, in: s)
    }

    // python3 [file] in an extra terminal: its own Python
    func shellPythonExtra(_ args: [String], _ s: TerminalSession) {
        let r = terms.runner(for: s)
        guard let first = args.first else {
            let w = ws
            let open = { w.loadTextFiles(forFile: w.activeName) { files in r.startREPL(files: files) } }
            if r.ready { open(); return }
            // its Python is still starting: python3 opens by itself as soon as it's ready
            s.write("Python is starting in this terminal: python3 opens as soon as it's ready…", .info)
            Task { @MainActor in
                for _ in 0..<480 {
                    if r.ready { open(); return }
                    if r.loadFailed { s.write("Python couldn't start in this terminal.", .err); return }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
            return
        }
        if first == "--version" || first == "-V" {
            s.write("Python \(PythonStore.shared.active.python)", .out)
            return
        }
        if first == "-c" {
            guard args.count > 1 else { s.write("Argument expected for the -c option", .out); return }
            let name = Workspace.join(terms.here, "<string>")
            ws.flush()
            s.runTitle = "Python"
            ws.loadTextFiles(forFile: name) { files in r.run(args[1], name: name, files: files) }
            return
        }
        var rel = first
        if rel.hasPrefix(shellCwd + "/") { rel = String(rel.dropFirst(shellCwd.count + 1)) }
        if rel.hasPrefix("./") { rel = String(rel.dropFirst(2)) }
        guard ws.names.contains(rel) else {
            s.write("\(ContentView.pythonPath): can't open file '\(shellCwd)/\(rel)': [Errno 2] No such file or directory", .out)
            return
        }
        if CBuild.isSource(rel) { runCProgram(rel, extra: s, echo: false); return }
        if TSHost.isTS(rel) { runTSFile(rel, extra: s, echo: false); return }
        if let l = Languages.of(rel) { runLanguageFile(rel, l, extra: s, echo: false); return }
        ws.flush()
        let lang = SyntaxLanguage.of(rel)
        let code = ws.content(of: rel)
        CodingStats.shared.addRun()
        if lang == .javascript || lang == .sql {
            s.runTitle = lang == .sql ? "sqlite3" : "node"
            ws.loadTextFiles(forFile: rel) { files in r.runScript(code, name: rel, language: lang, files: files) }
            return
        }
        s.runTitle = "Python"
        // if its Python is still starting, the run waits and starts by itself
        ws.loadTextFiles(forFile: rel) { files in r.run(code, name: rel, files: files) }
    }

    // MARK: For the AI: the tool "terminals"

    func terminalsTool(_ action: String, _ input: [String: Any]) async -> AgentResult {
        if terms.sessions.isEmpty { terms.attach(py) }
        let n = input["terminal"] as? Int
        let target = n.flatMap { k in terms.sessions.first { $0.number == k } } ?? terms.active
        switch action {
        case "list":
            return AgentTools.ok(terms.describe(primaryTitle: terminalTitle))
        case "new":
            let ssh = input["kind"] as? String == "ssh"
            if ssh {
                guard remote.isConnected else { return AgentTools.fail("Not connected: remote connect first.") }
                newSSHTerminal()
                await screenStill(terms.active?.real, 6)
            } else {
                newTerminal()
            }
            return AgentTools.ok("New terminal \(terms.active?.number ?? 0).\n" + terms.describe(primaryTitle: terminalTitle))
        case "split":
            if let t = target { terms.focus(t.id) }
            splitTerminal()
            return AgentTools.ok("Split: terminal \(terms.active?.number ?? 0) is next to it.\n" + terms.describe(primaryTitle: terminalTitle))
        case "focus":
            guard let t = target, n != nil else { return AgentTools.fail("Give terminal (its number, from list).") }
            showTerminals()
            terms.focus(t.id)
            return AgentTools.ok("Terminal \(t.number) is active.")
        case "kill":
            guard let t = target else { return AgentTools.fail("There is no such terminal.") }
            terms.kill(t.id)
            if t.real != nil { return AgentTools.ok("Terminal \(t.number) killed: its shell on the computer ended.") }
            return AgentTools.ok(t.primary ? "Terminal 1 stays (Run writes there): its program was stopped and it was cleared." : "Terminal \(t.number) killed (its Python ended).")
        case "clear":
            guard let t = target else { return AgentTools.fail("There is no such terminal.") }
            if t.primary { py.clear() } else { t.clear() }
            return AgentTools.ok("Terminal \(t.number) cleared.")
        case "keys":
            guard let t = target else { return AgentTools.fail("There is no such terminal.") }
            guard let r = t.real else { return AgentTools.fail("keys is for the SSH terminals: in this one use run.") }
            let list = (input["keys"] as? String ?? "").split(separator: " ").map(String.init)
            guard !list.isEmpty else { return AgentTools.fail("Give keys, separated by spaces: escape : w q enter, ctrl+c, up up enter…") }
            if let bad = list.first(where: { RemoteTerminal.bytes($0) == nil }) {
                return AgentTools.fail("Unknown key \(bad): a character, up, down, left, right, enter, escape, tab, backspace, space, delete, home, end, pageup, pagedown, f1–f12, with ctrl+, alt+ or shift+. Nothing was sent.")
            }
            guard r.state == .running else { return AgentTools.fail("This terminal isn't running (\(r.stateText)).") }
            showTerminals()
            terms.focus(t.id)
            for k in list {
                r.press(k)
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
            await screenStill(r, 10)
            return AgentResult(text: screenText(t, r), detail: "terminal \(t.number)")
        case "read":
            guard let t = target else { return AgentTools.fail("There is no such terminal.") }
            if let r = t.real { return AgentTools.ok(screenText(t, r, history: max(0, (input["lines"] as? Int ?? 0) - r.view.terminalDimensions.rows))) }
            let lines = t.log.lines.filter { !$0.output }.suffix(input["lines"] as? Int ?? 80).map { $0.text }
            return AgentTools.ok(lines.isEmpty ? "(empty)" : lines.joined(separator: "\n"))
        case "run":
            guard let t = target else { return AgentTools.fail("There is no such terminal.") }
            let cmd = input["command"] as? String ?? ""
            guard !cmd.isEmpty else { return AgentTools.fail("Give command.") }
            showTerminals()
            if let r = t.real {
                guard r.state == .running else { return AgentTools.fail("This terminal isn't running (\(r.stateText)).") }
                terms.focus(t.id)
                r.type(cmd)
                r.press("enter")
                await screenStill(r, 60)
                return AgentResult(text: screenText(t, r), detail: "terminal \(t.number)")
            }
            let startID = t.log.lines.last?.id
            if t.primary, remote.isConnected {
                // terminal 1 is the one of the remote computer
                terminalCommand(cmd)
                _ = await remoteWait(60, stopAtQuestion: true)
                let q = remote.running ? "\n" + (t.log.inputPrompt ?? "") + "\n(still running or waiting for input: send the answer with run)" : ""
                return AgentTools.ok(remoteOutput(after: startID) + q)
            } else if let r = t.runner, t.log.inputPrompt != nil {
                r.submitInput(cmd)
            } else {
                terminalCommand(cmd, in: t)
            }
            // until the command is done and nothing new is printed for a moment (up to 60 seconds)
            var last = -1
            var still = 0
            for _ in 0..<240 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                let c = t.log.lines.count
                let running = t.runner?.running ?? false
                if c == last && !running { still += 1 } else { still = 0 }
                last = c
                if still >= 3 || t.log.inputPrompt != nil { break }
            }
            let all = t.log.lines
            let from = startID.flatMap { id in all.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
            var text = all[min(from, all.count)...].filter { !$0.output }.map { $0.text }.joined(separator: "\n")
            if t.log.inputPrompt != nil { text += "\n(the program is waiting for input: send the answer with run)" }
            if t.runner?.running == true && t.log.inputPrompt == nil { text += "\n(still running after 60 seconds)" }
            let out = String(text.suffix(12_000))
            return AgentResult(text: out.isEmpty ? "(no output)" : out, detail: "terminal \(t.number)")
        default:
            return AgentTools.fail("action must be list, new, split, focus, kill, clear, read, run or keys.")
        }
    }

    // until nothing moves on the screen for a second (a program that goes on by itself: at most limit seconds)
    private func screenStill(_ r: RealTerminal?, _ limit: Double) async {
        guard let r = r else { return }
        let end = Date().addingTimeInterval(limit)
        var last = "", still = 0
        while Date() < end, still < 4 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let now = r.text()
            if now == last && !now.isEmpty && r.state != .starting { still += 1 } else { still = 0 }
            last = now
        }
    }

    private func screenText(_ t: TerminalSession, _ r: RealTerminal, history: Int = 0) -> String {
        let s = r.text(history: history)
        let c = r.view.terminalStateSnapshot().cursor
        return "Terminal \(t.number) (\(r.title) on \(r.host), \(r.sizeText), cursor at line \(c.row + 1), column \(c.col + 1)). The screen now:\n" + (s.isEmpty ? "(empty)" : String(s.suffix(16_000)))
    }
}

// Where the small shell writes: terminal 1 (the Python of the window) or an extra terminal
@MainActor
struct ShellOut {
    let py: PythonRunner
    let extra: TerminalSession?

    func log(_ text: String, _ kind: OutLine.Kind) {
        if let e = extra { e.write(text, kind) } else { py.log(text, kind) }
    }

    func clear() {
        if let e = extra { e.clear() } else { py.clear() }
    }
}
