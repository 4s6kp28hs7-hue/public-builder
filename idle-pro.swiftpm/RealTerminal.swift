import SwiftUI
import UIKit
import SwiftTerm

// MARK: - The real terminal (27 Dec): a full screen emulator (SwiftTerm, MIT) on an SSH connection
// It is one more kind of terminal in the TERMINAL panel, next to the ones of Python (which stay made of lines): vim, htop,
// tmux and Claude Code draw on it. What runs on the computer is in RemoteTerminal.swift.
// The view lives as long as the terminal: changing tab, splitting or turning the iPad only moves it.

// When the bar with Esc, Tab, Ctrl and the arrows is shown (Settings › Layout › Terminal)
enum TerminalKeyBar: String, CaseIterable {
    case keyboard, always, never

    var title: String {
        switch self {
        case .keyboard: return "With the keyboard on screen"
        case .always: return "Always"
        case .never: return "Never"
        }
    }
}

@MainActor
final class RealTerminal: NSObject, ObservableObject, TerminalViewDelegate {
    enum State { case starting, running, lost, ended }

    @Published private(set) var state = State.starting
    @Published private(set) var title = "ssh"
    @Published var ctrl = false { didSet { if view.controlModifier != ctrl { view.controlModifier = ctrl } } }
    @Published var selecting = false { didSet { view.allowMouseReporting = !selecting } }
    let view: RealTerminalView
    let host: String                             // user@host
    private(set) var tmux: String?               // the session that keeps it open there, nil without tmux
    private(set) weak var client: SSHClient?
    weak var manager: TerminalManager?
    var openLink: ((URL) -> Void)?
    var restart: (() -> Void)?                   // Return after the shell ended

    private var channel: SSHChannel?
    private var input: AsyncStream<[UInt8]>.Continuation?
    private var run = 0                          // each start: what belongs to the one before is ignored
    private var started = Date()
    private var exitCode: Int?
    private var sent = (cols: 0, rows: 0)
    private var resizing: DispatchWorkItem?
    private var watch: NSObjectProtocol?

    init(host: String, session: String?) {
        self.host = host
        tmux = session
        view = RealTerminalView(frame: CGRect(x: 0, y: 0, width: 640, height: 320), font: MonoFont.ui(12),
                                options: TerminalOptions(cursorStyle: .steadyBlock, scrollback: 5000))
        super.init()
        view.terminalDelegate = self
        view.setUp()
        watch = NotificationCenter.default.addObserver(forName: .terminalViewControlModifierReset, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.ctrl == true { self?.ctrl = false } }
        }
    }

    deinit { if let w = watch { NotificationCenter.default.removeObserver(w) } }

    // MARK: The connection

    // session: the one of tmux to make or to find again (nil: a shell that ends with the connection)
    func start(on c: SSHClient, _ info: RemoteTerminal.Info, folder: String, session: String?, notice: String? = nil) async {
        run += 1
        let mine = run
        client = c
        tmux = session
        title = "ssh"
        state = .starting
        exitCode = nil
        started = Date()
        // its real size first, so the programs draw once
        for _ in 0..<20 where view.window == nil || view.bounds.width < 60 { try? await Task.sleep(nanoseconds: 50_000_000) }
        if let n = notice { note(n) }
        let size = view.terminalDimensions
        do {
            let ch = try await c.openSession()
            let pty = await c.requestPTY(ch, cols: size.cols, rows: size.rows)
            guard mine == run else { await ch.close(); return }
            let v = view
            // on the thread of the connection, in order: SwiftTerm draws by itself at the pace of the screen
            ch.setHandler { [weak self] e in
                switch e {
                case .stdout(let d), .stderr(let d): v.feed(byteArray: d[...])
                case .exit(let code):
                    DispatchQueue.main.async { MainActor.assumeIsolated { if self?.run == mine { self?.exitCode = code } } }
                case .closed:
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.closed(mine) } }
                case .eof: break
                }
            }
            let ok = !pty ? false : info.unix
                ? await c.exec(ch, RemoteTerminal.startCommand(info, folder: folder, session: session, cols: size.cols, rows: size.rows))
                : await c.request(ch, "shell")
            guard mine == run else { await ch.close(); return }
            guard ok else {
                await ch.close()
                failed("The computer refused to open a terminal.")
                return
            }
            channel = ch
            sent = (size.cols, size.rows)
            // one writer: the keys arrive in the order they are typed
            let (stream, pipe) = AsyncStream<[UInt8]>.makeStream()
            input = pipe
            Task.detached { for await b in stream { try? await ch.write(b) } }
            state = .running
            resize()
        } catch {
            guard mine == run else { return }
            failed(error.localizedDescription)
        }
    }

    private func failed(_ why: String) {
        state = .ended
        channel = nil
        note(why + " Press Return to try again.")
    }

    private func closed(_ mine: Int) {
        guard mine == run, channel != nil else { return }
        channel = nil
        input?.finish()
        input = nil
        ctrl = false
        let c = client
        Task {
            let alive = await c?.isConnected ?? false
            guard mine == run else { return }
            if !alive {
                state = .lost
                note("The connection was lost.")
            } else if exitCode == nil || exitCode == 0 || Date().timeIntervalSince(started) > 5 {
                manager?.remove(self)            // exit: the terminal goes away, like in VS Code
            } else {
                state = .ended
                note("The shell ended with exit code \(exitCode ?? 0). Press Return to start it again.")
            }
        }
    }

    // a line of the app, in gray. A program that was drawing left its modes on: back to the usual screen first
    private func note(_ s: String) {
        let modes = [1049, 1000, 1002, 1003, 1006, 2004, 1004, 1].map { "\u{1B}[?\($0)l" }.joined()
        view.feed(text: modes + "\u{1B}[?25h\u{1B}[<u\u{1B}[r\u{1B}[999;1H\u{1B}[0m\r\n\u{1B}[90m" + s + "\u{1B}[0m\r\n")
    }

    // The tab is closed. end: the session there ends too
    func close(end: Bool) {
        run += 1
        input?.finish()
        input = nil
        state = .ended
        let ch = channel
        channel = nil
        if end, let s = tmux { RemoteSession.shared.endSession(s) }
        Task { await ch?.close() }
        if view.isFirstResponder { view.resignFirstResponder() }
        view.removeFromSuperview()
        view.updateUiClosed()
        RemoteSession.shared.screens.removeAll { $0 === self }
    }

    // MARK: Keys and text

    func send(_ b: [UInt8]) {
        if state == .ended, b == [13] { restart?(); return }
        input?.yield(b)
    }

    // false: there is no such key
    @discardableResult func press(_ key: String) -> Bool {
        var k = key
        if ctrl { ctrl = false; k = "ctrl+" + k }
        guard let b = RemoteTerminal.bytes(k, app: view.terminalInputStateSnapshot()?.applicationCursor ?? false) else { return false }
        view.scrollToEnd()
        send(b)
        return true
    }

    // typed all at once; several lines go in as a paste, when the program can tell it
    func type(_ text: String) {
        view.scrollToEnd()
        let t = text.replacingOccurrences(of: "\r\n", with: "\n")
        if t.contains("\n"), view.terminalInputStateSnapshot()?.bracketedPasteMode == true {
            send(EscapeSequences.bracketedPasteStart + Array(t.replacingOccurrences(of: "\u{1B}", with: "").utf8) + EscapeSequences.bracketedPasteEnd)
        } else {
            send(Array(t.replacingOccurrences(of: "\n", with: "\r").utf8))
        }
    }

    func clear() {
        view.clearScrollback()
        send([12])
    }

    // the screen as text (and up to history lines above it), for an AI
    func text(history: Int = 0) -> String {
        guard let s = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: history)) else { return "" }
        var l = s.rows.map { r -> String in
            var t = r.text
            while t.last == " " { t.removeLast() }
            return t
        }
        while l.last?.isEmpty == true { l.removeLast() }
        return l.joined(separator: "\n")
    }

    var sizeText: String { let d = view.terminalDimensions; return "\(d.cols)×\(d.rows)" }

    var stateText: String {
        switch state {
        case .starting: return "opening"
        case .running: return tmux == nil ? "ends with the connection" : "kept by tmux"
        case .lost: return "connection lost"
        case .ended: return "ended"
        }
    }

    // the menu of the right click and of the long press
    func menu() -> [VSMenuItem] {
        var m: [VSMenuItem] = []
        m.append(VSMenuItem.item("Copy", "⌘C", enabled: view.hasActiveSelection) { [weak self] in self?.view.copy(nil) })
        m.append(VSMenuItem.item("Paste", "⌘V") { [weak self] in self?.view.paste(nil) })
        m.append(VSMenuItem.item("Select All") { [weak self] in self?.view.selectAll(nil) })
        m.append(VSMenuItem.item("Select with the Finger", checked: selecting) { [weak self] in self?.selecting.toggle() })
        m.append(VSMenuItem.separator)
        m.append(VSMenuItem.item("Clear Terminal") { [weak self] in self?.clear() })
        m.append(VSMenuItem.item("Kill Terminal") { [weak self] in if let s = self { s.manager?.kill(s) } })
        return m
    }

    // MARK: What SwiftTerm says

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        // while a side bar or the panel moves the size changes at every step: only the last one is sent
        resizing?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.resize() } }
        resizing = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    private func resize() {
        let d = view.terminalDimensions
        guard let ch = channel, let c = client, d.cols != sent.cols || d.rows != sent.rows else { return }
        sent = (d.cols, d.rows)
        Task { await c.windowChange(ch, cols: d.cols, rows: d.rows) }
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) { send(Array(data)) }

    // the name of the program (tmux and many shells send it)
    func setTerminalTitle(source: TerminalView, title t: String) {
        let clean = String(t.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }.map(Character.init).prefix(40))
            .trimmingCharacters(in: .whitespaces)
        // Claude Code calls itself claude.exe, on every computer
        let new = clean.isEmpty ? "ssh" : clean == "claude.exe" ? "claude" : clean
        if new != title { title = new }
    }

    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        guard let u = URL(string: request.link), let s = u.scheme?.lowercased(), s == "https" || s == "http", u.host != nil else { return }
        openLink?(u)
    }

    // a program there copies (OSC 52): it can write in the clipboard, never read it
    func clipboardCopy(source: TerminalView, content: Data) {
        guard content.count < 2_000_000, let s = String(data: content, encoding: .utf8), !s.isEmpty else { return }
        UIPasteboard.general.string = s
    }

    func bell(source: TerminalView) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

// MARK: - The view

final class RealTerminalView: TerminalView {
    func setUp() {
        inputAccessoryView = nil                 // the bar of the keys is ours (TerminalKeys), in the panel
        optionAsMetaKey = false                  // ⌥ writes @ # [ ] { } on many keyboards (Italian, German…)
        bellStyle = .visual
        keyboardAppearance = .dark
        selectedTextBackgroundColor = UIColor(hex: 0x264F78)
        // the menu of the long press is the one of the app (ContextMenus.swift)
        for g in gestureRecognizers ?? [] where g is UILongPressGestureRecognizer { g.isEnabled = false }
        paint()
    }

    private var painted: UInt32?

    // the colors of the terminal of VS Code (dark), on the panel of the theme
    func paint() {
        let bg = SettingsStore.shared.background.panel
        guard painted != bg else { return }
        painted = bg
        let ansi: [UInt32] = [0x000000, 0xCD3131, 0x0DBC79, 0xE5E510, 0x2472C8, 0xBC3FBC, 0x11A8CD, 0xE5E5E5,
                              0x666666, 0xF14C4C, 0x23D18B, 0xF5F543, 0x3B8EEA, 0xD670D6, 0x29B8DB, 0xFFFFFF]
        installColors(ansi.map { SwiftTerm.Color(red8: UInt16($0 >> 16 & 0xFF), green8: UInt16($0 >> 8 & 0xFF), blue8: UInt16($0 & 0xFF)) })
        nativeForegroundColor = UIColor(hex: 0xCCCCCC)
        nativeBackgroundColor = UIColor(hex: bg)
        caretColor = UIColor(hex: 0xCCCCCC)
        caretTextColor = UIColor(hex: bg)
    }

    func scrollToEnd() { if canScroll, scrollPosition < 1 { scroll(toPosition: 1) } }

    override var hasText: Bool { true }          // the Backspace of the keyboard on screen always works

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { ScreenKeyboard.shared.terminal(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { ScreenKeyboard.shared.terminal(false) }
        return ok
    }

    override func paste(_ sender: Any?) {
        if let s = UIPasteboard.general.string { Clips.shared.recordPaste(s) }
        super.paste(sender)
    }

    // Keys that the app uses elsewhere (⌃G, ⌃W, ⌃-, F5, F10, F11…) belong to the program while the terminal has the
    // keyboard. With ⌘ they stay of the app.
    private static let mine: [UIKeyCommand] = {
        func key(_ i: String, _ f: UIKeyModifierFlags, _ name: String) -> UIKeyCommand {
            let c = UIKeyCommand(title: "", action: #selector(terminalKey(_:)), input: i, modifierFlags: f, propertyList: name)
            c.wantsPriorityOverSystemBehavior = true
            return c
        }
        let f = [UIKeyCommand.f1, UIKeyCommand.f2, UIKeyCommand.f3, UIKeyCommand.f4, UIKeyCommand.f5, UIKeyCommand.f6,
                 UIKeyCommand.f7, UIKeyCommand.f8, UIKeyCommand.f9, UIKeyCommand.f10, UIKeyCommand.f11, UIKeyCommand.f12]
        var out = "abcdefghijklmnopqrstuvwxyz".map { key(String($0), .control, "ctrl+\($0)") }
        out.append(key("-", .control, "ctrl+-"))
        for (i, k) in f.enumerated() {
            out.append(key(k, [], "f\(i + 1)"))
            out.append(key(k, .shift, "shift+f\(i + 1)"))
            out.append(key(k, .control, "ctrl+f\(i + 1)"))
        }
        return out
    }()

    override var keyCommands: [UIKeyCommand]? { (super.keyCommands ?? []) + RealTerminalView.mine }

    @objc private func terminalKey(_ sender: UIKeyCommand) {
        guard let name = sender.propertyList as? String, let t = terminalDelegate as? RealTerminal else { return }
        // a program that asked for the keys of kitty gets Ctrl and a letter in its form
        if !keyboardEnhancementFlags.isEmpty, name.hasPrefix("ctrl+"), name.utf8.count == 6, let c = name.utf8.last {
            t.send(Array("\u{1B}[\(c);5u".utf8))
            return
        }
        t.press(name)
    }
}

// The place of the view in the panel: it only holds it
struct RealTerminalHost: UIViewRepresentable {
    let terminal: RealTerminal
    let fontSize: CGFloat
    let theme: UInt32                            // a change of theme draws it again

    final class Box: UIView {
        weak var held: RealTerminalView?

        override func layoutSubviews() {
            super.layoutSubviews()
            // with the panel reduced to its tabs the terminal keeps its size: one line would ruin what is drawn
            guard let v = held, v.superview === self, bounds.width > 40, bounds.height > 40 else { return }
            if v.frame != bounds { v.frame = bounds }
        }
    }

    func makeUIView(context: Context) -> Box {
        let b = Box()
        b.clipsToBounds = true
        return b
    }

    func updateUIView(_ b: Box, context: Context) {
        let v = terminal.view
        if v.superview !== b {
            for s in b.subviews { s.removeFromSuperview() }
            b.addSubview(v)
            b.held = v
            b.setNeedsLayout()
        }
        let f = MonoFont.ui(fontSize)
        if v.font.pointSize != f.pointSize { v.font = f }
        v.paint()
    }
}

struct RealTerminalPane: View {
    @ObservedObject var terminal: RealTerminal
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var keyboard = ScreenKeyboard.shared
    let number: Int
    let fontSize: CGFloat
    let active: Bool

    private var bar: Bool {
        switch settings.terminalKeyBar {
        case .always: return true
        case .never: return false
        case .keyboard: return keyboard.overTerminal && active
        }
    }

    var body: some View {
        let suffix = active ? "" : "@\(number)"
        VStack(spacing: 0) {
            RealTerminalHost(terminal: terminal, fontSize: fontSize, theme: settings.background.panel)
                .padding(.leading, 12).padding(.trailing, 2).padding(.vertical, 2)
                .contentShape(Rectangle())
                .vsContextMenu(agent: "terminal.screen" + suffix) { terminal.menu() }
                .agentField("terminal.input" + suffix, "Terminal \(number), \(terminal.title) on \(terminal.host): what is typed goes to the program",
                            text: Binding(get: { "" }, set: { terminal.type($0) }),
                            submit: { terminal.press("return") }, focus: { _ = terminal.view.becomeFirstResponder() })
            if bar { TerminalKeys(terminal: terminal, suffix: suffix) }
        }
        .background(VS.panel)
    }
}

// MARK: - The bar of the keys that a keyboard on screen doesn't have

struct TerminalKeys: View {
    @ObservedObject var terminal: RealTerminal
    let suffix: String

    private static let symbols = ["/", "-", "|", "~", "_", ":", ".", "*", "$", "&", "'", "\"", "\\", "<", ">", "{", "}", "[", "]", ";", "="]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                key("escape", "Esc", "Escape")
                key("tab", "Tab", "Tab")
                TerminalKey(id: "terminal.key:ctrl" + suffix, label: "Ctrl: for the next key", text: "Ctrl", on: terminal.ctrl) { terminal.ctrl.toggle() }
                key("left", nil, "Left arrow", .arrowLeft, true)
                key("down", nil, "Down arrow", .arrowDown, true)
                key("up", nil, "Up arrow", .arrowUp, true)
                key("right", nil, "Right arrow", .arrowRight, true)
                ForEach(TerminalKeys.symbols, id: \.self) { s in
                    TerminalKey(id: "terminal.key:" + s + suffix, label: s, text: s) {
                        if terminal.ctrl { terminal.press(s) } else { terminal.type(s) }
                    }
                }
                key("home", "Home", "Home")
                key("end", "End", "End")
                key("pageup", "PgUp", "Page Up", nil, true)
                key("pagedown", "PgDn", "Page Down", nil, true)
                key("shift+tab", "⇧Tab", "Shift Tab")
                TerminalKey(id: "terminal.key:select" + suffix, label: "Select text with the finger instead of sending the touches to the program",
                            text: "Select", on: terminal.selecting) { terminal.selecting.toggle() }
                TerminalKey(id: "terminal.key:paste" + suffix, label: "Paste", text: "Paste") { terminal.view.paste(nil) }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 38)
        .background(VS.titleBar)
        .overlay(alignment: .top) { VS.border.frame(height: 1) }
    }

    private func key(_ name: String, _ text: String?, _ label: String, _ icon: CI? = nil, _ repeats: Bool = false) -> TerminalKey {
        TerminalKey(id: "terminal.key:" + name + suffix, label: label, text: text ?? "", icon: icon, repeats: repeats) { terminal.press(name) }
    }
}

// One key: it acts when the finger touches it, and the arrows repeat while they are held
struct TerminalKey: View {
    let id: String
    let label: String
    var text = ""
    var icon: CI? = nil
    var on = false
    var repeats = false
    let action: () -> Void
    @State private var again: Task<Void, Never>?
    @State private var pressed = false

    var body: some View {
        Button {
            if again == nil { action() }         // (a repeating key already acted)
            stop()
        } label: {
            Group {
                if let i = icon { Codicon(i, size: 15, color: VS.fg) } else { Text(text).font(.system(size: 13)).foregroundStyle(VS.fg) }
            }
            .frame(minWidth: 34, minHeight: 28)
            .padding(.horizontal, text.count > 2 ? 6 : 0)
        }
        .buttonStyle(KeyStyle(on: on, pressed: $pressed))
        .onChange(of: pressed) { _, p in
            guard repeats else { return }
            if p { hold() } else if again != nil {
                // the finger lifted: the button's own action comes right after, and must not act again
                DispatchQueue.main.async { stop() }
            }
        }
        .onDisappear { stop() }
        .accessibilityLabel(label)
        .agentControl(id, label, selected: on, action: action)
    }

    private func hold() {
        again?.cancel()
        action()
        again = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            while !Task.isCancelled {
                action()
                try? await Task.sleep(nanoseconds: 70_000_000)
            }
        }
    }

    private func stop() {
        again?.cancel()
        again = nil
    }

    struct KeyStyle: ButtonStyle {
        let on: Bool
        @Binding var pressed: Bool

        func makeBody(configuration c: Configuration) -> some View {
            c.label
                .background(on ? VS.accent.opacity(0.55) : SwiftUI.Color(hex: 0x5A5D5E).opacity(c.isPressed ? 0.7 : 0.31), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
                .onChange(of: c.isPressed) { _, p in pressed = p }
        }
    }
}

// MARK: - The terminals of the connection

extension RemoteSession {
    static let maxScreens = 6                    // an SSH server accepts 10 channels for a connection, and the rest needs some

    // After connecting: the ones left open there (tmux) come back, otherwise a new one opens
    func openTerminals() async {
        guard let c = liveClient, let h = connected else { return }
        let info = RemoteTerminal.parse(await capture(RemoteTerminal.probeCommand))
        guard liveClient === c, connected?.id == h.id else { return }
        terminalInfo = info
        let old = info.sessions.prefix(RemoteSession.maxScreens)
        if old.isEmpty { newScreen() } else { for s in old { newScreen(session: s) } }
        onTerminals?()
    }

    @discardableResult func newScreen(split: Bool = false, session: String? = nil) -> TerminalSession? {
        guard let c = liveClient, let h = connected, let m = terms else { return nil }
        guard screens.count < RemoteSession.maxScreens else {
            AppNotifications.shared.post("At most \(RemoteSession.maxScreens) SSH terminals: kill one first.")
            return nil
        }
        let info = terminalInfo
        let t = RealTerminal(host: h.label, session: nil)
        t.manager = m
        t.openLink = onLink
        t.restart = { [weak self, weak t] in
            guard let self = self, let t = t, let c = self.liveClient else { return }
            Task { await t.start(on: c, self.terminalInfo, folder: self.folder ?? self.home, session: self.freshSession()) }
        }
        screens.append(t)
        let s = m.add(t, split: split)
        let name = session ?? freshSession()
        Task { await t.start(on: c, info, folder: folder ?? home, session: name) }
        return s
    }

    private func freshSession() -> String? { terminalInfo.tmux == nil ? nil : RemoteTerminal.newSession() }

    // The connection is back: with tmux each terminal is found as it was, without it starts again
    func restoreTerminals() async {
        guard let c = liveClient, !screens.isEmpty else { return }
        let info = RemoteTerminal.parse(await capture(RemoteTerminal.probeCommand))
        guard liveClient === c else { return }
        terminalInfo = info
        var lost = 0
        for t in screens {
            if let s = t.tmux, info.sessions.contains(s) {
                await t.start(on: c, info, folder: folder ?? home, session: s)
            } else {
                lost += 1
                await t.start(on: c, info, folder: folder ?? home, session: freshSession(),
                              notice: "What was running here ended with the connection: this is a new shell." +
                                  (info.tmux == nil ? " With tmux installed on the computer it would go on." : ""))
            }
        }
        if lost > 0 {
            AppNotifications.shared.post("The connection had dropped: \(lost == 1 ? "an SSH terminal starts" : "\(lost) SSH terminals start") again from the beginning." +
                                         (info.tmux == nil ? " Install tmux on \(connected?.host ?? "the computer") to find them as they were." : ""))
        }
    }

    func endSession(_ s: String) {
        guard let k = RemoteTerminal.killCommand(terminalInfo, s) else { return }
        Task { _ = await capture(k) }
    }

    func closeScreens() {
        for t in screens { if let m = t.manager { m.remove(t) } else { t.close(end: false) } }
        screens = []
    }
}
