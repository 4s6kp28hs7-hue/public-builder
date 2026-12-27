import SwiftUI
import UIKit
import Security

// MARK: - The Claude app connector: Idle keeps a WebSocket open with your bridge (a Cloudflare Worker),
// and the Claude app — added as a custom connector with the address shown here — calls Idle through it.
// Claude asks "read main.py" → the bridge → this client runs the tool (AgentTools) → the answer goes back.

struct BridgeEvent: Identifiable {
    let id = UUID()
    let date = Date()
    let name: String
    let title: String
    var detail: String
    var failed: Bool
    var undo: ChatUndo?
    var undone = false
}

@MainActor
final class BridgeClient: ObservableObject {
    static let shared = BridgeClient()

    enum Status: Equatable { case off, connecting, connected, failed }

    @Published private(set) var status: Status = .off
    @Published private(set) var message = ""
    @Published private(set) var events: [BridgeEvent] = []
    @Published private(set) var busy = false               // Claude is running a tool right now
    @Published private(set) var secret: String
    // the version of the bridge (from its welcome): older than BridgeScript.version → "Update My Bridge"
    @Published private(set) var bridgeVersion: String?
    var needsUpdate: Bool {
        guard let v = bridgeVersion else { return false }
        return bridgeVersionIsOlder(v, than: BridgeScript.version)
    }
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "bridge.enabled")
            if enabled { connect() } else { disconnect() }
        }
    }
    @Published var server: String {
        didSet { UserDefaults.standard.set(server, forKey: "bridge.server") }
    }
    // how much Claude can do (shared with the Chat in Agent mode)
    @Published var access: AgentAccess {
        didSet { AgentAccess.current = access }
    }

    weak var tools: AgentTools?
    private var task: URLSessionWebSocketTask?
    private let session = URLSession(configuration: .default)
    private var pingTimer: Timer?
    private var retry = 0
    private var generation = 0
    private static let secretAccount = "bridge.secret"

    private init() {
        LaunchGuard.mark("Claude connector")
        let d = UserDefaults.standard
        enabled = d.bool(forKey: "bridge.enabled")
        server = d.string(forKey: "bridge.server") ?? ""
        access = AgentAccess.current
        if let s = Keychain.read(BridgeClient.secretAccount), s.count >= 24 {
            secret = s
        } else {
            let s = BridgeClient.newSecret()
            Keychain.write(s, BridgeClient.secretAccount)
            secret = s
        }
    }

    static let instructions = """
    These tools work inside Idle Pro, a code editor for iPad that looks and works like VS Code.
    Python runs in Pyodide (CPython in WebAssembly): input() works, the files of the open folder can be read and written
    (also PDFs, images and other binary files up to 50 MB: open(p, "rb"); files written with "wb" are saved in the folder),
    numpy/pandas/matplotlib are available, pure-Python packages can be installed (await micropip.install in run_python,
    or pip install with terminal_run). No subprocesses, no raw sockets. It also runs .js files (like node), .sql files (SQLite)
    and Jupyter notebooks (notebook_read, notebook_edit, notebook_run), and has an integrated browser (browser_ tools).
    Start with get_state (what the user sees) or get_open_file. app_screenshot shows the whole interface.
    Prefer edit_file for small changes, then run the code (run_file, run_python, terminal_run) to check it works.
    With full access you can run any command of the app (list_commands, run_command), change settings
    (get_settings, update_settings), type in the terminal and use the debugger (debug).
    Every part of the app has its tool: layout (views, panels, editor groups, tabs), editor (select, undo, comment…),
    theme (create color themes), focus, profiles, notifications, extensions (install, settings, write new ones — read extensions docs first (topic example, then the others), create returns a report, editing extensions/*.js restarts it by itself, extensions test runs and checks it: each runs in its own Web Worker, sees only the open folder, fetch only with // @permission network <domain>; read their errors with extensions errors; their views have ids activity.ext:<view>, panel.tab:ext:<view>, editor.tab:ext:<view> (web panels in the editor area), extWeb:<view>:<control> inside web panels, extTree:<view>:<item>; overlays over the app (extensions docs topic overlays; extOverlay:<id>.close); API keys go in idle.secrets (ask() lets only the user type them); their OUTPUT channels: output.channel or extensions output), pet,
    git (commit with a message, branches, push…), python_env, keybindings, browser_manage, local_history, visualize,
    pdf, live_preview, live_share, remote.
    C and C++ run offline too: clang 22 compiled for WebAssembly (downloaded the first time, ~100 MB; Settings › Languages
    has the flags, default -std=c++20 / -std=c17 -O1 -Wall). run_file on a .c / .cpp builds it with the other sources
    of its folder that have no main() and every header, then runs it in the terminal (cin/scanf use the same prompt as
    input(), fopen/ifstream see the folder, written files are saved). In the terminal (terminal_run): gcc / g++ /
    clang / clang++ files… [-o name] keeps the program, ./name [args] runs it. clang's errors are file:line:col:
    error: …; the first is marked in the editor. C++ exceptions work (try/catch/throw; an uncaught one prints
    "terminate called after throwing…" and exits with 134). The terminal understands a && b, a ; b and cd (paths start
    from the folder where it is).
    On a remote computer (tool remote: connect, open_folder, languages, run, input, interrupt, eof) every language
    installed there runs: run_file picks the command (python3, gcc / clang with the other sources, javac, go run, cargo run,
    swift run, dotnet, make…), terminal_run types in its shell, which stays open (cd, export, venv, python3 interactive).
    The debugger works in C and C++ too (tool debug: breakpoints in every source and header, eval: expressions with variables,
    members, * & [ ] and x = value, size() / at() / front() of the containers; it can't call other functions).
    #include <bits/stdc++.h> works.
    TypeScript runs offline too (the official compiler 6.0.3, in the app): run_file on a .ts / .mts / .cts first checks
    the types like tsc (strict, the folder's tsconfig.json if there is one) and prints errors as file:line:col - error
    TSxxxx with the line and ~~~; with errors the program doesn't run (fix them). Then the JS runs like a .js file
    (console.log in the terminal, browser APIs, no Node.js modules): import / export and require('./x') between the
    .ts, .js and .json files of the folder work, runtime errors point at the line of the .ts. In the terminal: tsc
    (every .ts, writes the .js next to them or in outDir), tsc file.ts, tsc --noEmit (only check), tsc --init,
    tsx / ts-node / node file.ts (npx in front is fine), node file.js. JavaScript and TypeScript have the debugger too (async
    functions included; eval: any expression).
    Lua 5.4 (.lua) and Ruby 3.4 (.rb; downloaded the first time, about 10 MB) run offline too: run_file, or lua / ruby file
    [args] in the terminal (lua, irb alone = interactive mode; os.exit() / exit closes it). Input, the files of the folder,
    require of other files and the debugger (tool debug: breakpoints in any file, eval, step_back) work like in Python;
    Ruby has its standard library but no threads, processes or gems.
    Java 25 (.java; javac and TeaVM, downloaded the first time, about 5 MB) too: run_file on the file with main (the other
    files whose classes it uses are compiled with it, packages included), or java File.java [args] / javac File.java (only
    the errors) in the terminal; no .class files. Exceptions have Java's messages and lines, the debugger works (eval:
    variables, fields, methods of your classes and of strings and collections, x = value). Missing: Swing, JavaFX, sockets,
    most of reflection, some rare classes of the library (the compiler says which one).
    Go 1.26 (.go; the official compiler, downloaded the first time, about 42 MB) too: run_file on a file of package main builds it
    with the rest of its package (in a folder with more programs, with the files it needs) and the folders it imports (they need a
    go.mod: go mod init name); on a file x_test.go it runs go test -v. In the terminal: go run file.go / ., go build and go vet
    (only the errors), go test [-v] [-run Name] [folder], go fmt, gofmt [-w] file.go, go mod init name. Goroutines, the whole
    standard library and the debugger work (every goroutine; eval: expressions, calls of the functions of the program and of
    strings, strconv, math, fmt…, x = value). Missing: modules to download (a folder "vendor" works), network, cgo.
    PHP 8.5 (.php; the official one, in the app) too: run_file, or in the terminal php file.php [args], php -l file.php (only the
    errors), php -r "code", php alone (interactive). require / include of the files of the folder, STDIN and readline, SQLite
    (PDO and SQLite3), mbstring, JSON, dates, sessions and the debugger (eval: any expression, $x = value) work. What the page
    prints goes to the terminal. Missing: a web server ($_GET, $_POST are empty), network (curl, MySQL), fibers, Composer
    (a folder "vendor" already there works), bcmath, gd.
    Perl 5.42 (.pl, .pm; the official one, in the app) too: run_file, or in the terminal perl file.pl [args], perl -c file.pl (only
    the errors), perl -e "code" (also -ne, -pe…), perl alone (interactive). Its library (List::Util, POSIX, Data::Dumper,
    JSON::PP, Storable, Encode, Time::Piece, Test::More…), files, STDIN and the debugger (eval: any expression) work. Modules
    of the folder need use lib. Missing: modules of CPAN, sockets, fork, system and backticks.
    R 4.6 (.R; the official one, webR, downloaded the first time, about 11 MB) too: run_file, or in the terminal Rscript file.R
    [args], Rscript -e "code", R alone (interactive). Its standard packages (stats, graphics, utils, datasets, methods, grid),
    readline() and readLines("stdin"), source() of other files, files and the debugger (eval: any expression, x <- value) work;
    every plot opens in the window of the plots, png() and pdf() write files. Missing: packages of CRAN (ggplot2, dplyr…), network.
    Zig 0.17 (.zig; the official compiler with LLVM, downloaded the first time, about 37 MB) too: run_file (a file with only
    tests runs them), or in the terminal zig run file.zig [-O ReleaseFast] [-- args], zig test file.zig, zig build-exe file.zig
    (only the errors), zig fmt [--check], zig init. The files that it imports have to be in its folder or under it. main can take
    init: std.process.Init (init.gpa, init.io, init.minimal.args); a panic and an error of main say their lines, the debugger
    works (eval: expressions with variables, fields, [i], .?, .*, x = value; no calls). Missing: zig build, packages, threads, network.
    C# 14 (.cs; .NET 10 and Roslyn, downloaded the first time, about 23 MB) too: run_file on a file with top-level statements or
    Main (the other files of its .csproj, or of its folder when it uses their classes, are compiled with it), or in the terminal
    dotnet run [file.cs | --project folder] [-- args], dotnet build (only the errors, CSxxxx with file(line,col)), dotnet new
    console [-n Name], csc file.cs, csi (interactive). LINQ, async, JSON, Regex, files and the debugger work (eval: any C#
    expression, x = value). Threads run one at a time, not together. Missing: NuGet packages, network, WinForms / WPF /
    ASP.NET, unit test packages. Settings › Languages › Other languages:
    settings.language:<id>/download, /remove.
    Testing like VS Code: the tool tests (list, run with ids / path / failed: true, results) runs pytest inside the app
    (unittest classes too, also offline) and returns every failure with its line and traceback: write tests in
    test_*.py, run them, fix the code, run failed: true again. run with coverage: true also gives the coverage of the
    folder's code (percent per file and the lines not run: write tests for those); tests debug runs tests of one file
    under the debugger (pauses at breakpoints or the first line of the test; then the tool debug); tests continuous on
    reruns them when a file is saved. The user sees the Testing view (activity.testing: testing.item:<id>,
    testing.item:<id>/run, testing.item:<id>/debug, testing.runAll, testing.debugAll, testing.coverageAll, testing.filter,
    testing.more), ✓/✗ in the margin (editor.test:<file>:<line>), TEST COVERAGE (testing.coverage.file:<path>, green/red
    bars in the margin, percentages in the Explorer) and the TEST RESULTS panel (panel.tab:testResults,
    testResults.item:<id>). Extensions can use idle.python.run and idle.tests (extensions docs topic python).
    Computer use: you can also use the interface like the user. get_ui_tree lists the controls on screen with ids
    (activity.explorer, editor.run, panel.tab:terminal, explorer.file:main.py, debug.stepOver…); tap_element taps one
    (the user sees an orange pointer); type_text and press_key type in fields (terminal.input, search.query…);
    scroll; app_screenshot with marks true numbers the controls; tap_point taps a pixel of the last screenshot.
    In the chats inside the app chat.attach (+) opens the attachments: chat.attachItem:files / filesApp (only the user can choose
    there) / screenshot / chats / issue / pull / problems / terminal, chat.attachBack, chat.attachSearch (also every file of the folder),
    chat.attachFile:<path> (tap again: removed), chat.removeFile:<path>, chat.removeAttachment:<name>; also "Add File to Chat" in the menu of a file.
    chat.attachItem:skills lists the skills (chat.attachSkill:<name>), "/" in chat.input too (quickPrompt:/<name>); Settings › AI › Skills:
    settings.skill:<name> turns one on or off, /edit, /delete, settings.skill.new; import and trust are for the user.
    The chats inside the app can also use remote MCP servers (you, from the connector, don't have their tools): Settings › AI › MCP Servers:
    settings.mcp.address and settings.mcp.add, settings.mcp.ready:<name>, settings.mcp:<name> (on or off), /open (its tools), /check, /delete, /<tool>;
    tokens, sign-ins, trust and the question before a new tool are for the user.
    On the code of an answer chat.apply shows what it would change in the file (codeEdit.changes), then codeEdit.accept / acceptRun / discard;
    While someone types, a local model can suggest code in gray: editor.inlineSuggestion accepts it (Tab), press_key escape sends it away;
    settings.inlineSuggest turns it off, settings.inlineModel chooses the model.
    chat.fixError asks to fix the error of the run, chat.tryAgain repeats a question that failed;
    a picture for a model that can't look at it: chat.pictures.text sends the text iPadOS reads in it, chat.pictures.without only its name, chat.pictures.cancel.
    Menus: tap menu:menubar.File (or menu:editor.more.0, menu:explorer.more…) then menuitem:<title>; long_press opens the
    right-click / long-press menu of a file, a tab, the code (editor.code:<file>), a commit, a variable or the gear. title.customizeLayout opens Customize Layout (customizeLayout.menuBar, .activityBar, .primarySideBar, .secondarySideBar, .panel, .statusBar, .zenMode, .centered, .compactTabs, .compactBars toggles; .side:left / right, .position:bottom / left / right / top (the panel), .align:left / right / center / justify, .quickInput:top / center; .reset). title.commandCenter opens Quick Open: type in palette.input
    (">" for commands), then tap palette.item:<title>. Settings (activity.settings): settings.<name> switches,
    settings.theme:<name>, settings.fontSize.increase…; its pages: settings.section:Appearance, Icons, Editor, Layout, AI,
    Languages, Browser, Storage, About; settings.search finds a setting in any page. Storage: sizes and
    settings.storage.<kind>/free (asks the user first).
    Icons: settings.icons.pack.<default, original, classic> changes every file icon, settings.icon:<type> opens the choice of
    one type (settings.iconChoice.<style>, .reset, .done; its own picture is picked by the user), settings.icons.folders and
    settings.icons.folderColor:<name> are for the folders; or update_settings with idle.icons.files / types / folders / folderColor.
    Windows (Accounts, Select Interpreter, Git, Visualize, Focus, About, extensions…): <id>.close closes them; their
    buttons without an id are a11y:<label>. Source Control: scm.message, scm.commitButton, scm.change:<path>/stage.
    When the terminal shows lines you typed, they are marked in orange with your name.
    drag moves a tab to another group (editor.tabs.N), a file into a folder, or resizes with a sash (sash.sideBar,
    sash.panel (dx when the panel is at the side), sash.secondarySideBar, sash.centered.left / .right, sash.editorGroup.N between split editors, sash.editorGrid.columns / .rows: dx/dy). press_shortcut presses keys like ⇧⌘P, ⌘B, F5, and chords like ⌘K Z (Zen Mode). Notebook cells: notebook.cellN
    (type into it, submit runs it), notebook.cellN.run; the browser: browser.address, inspect.toggle (Chrome DevTools of the page, inspect.dock puts them on the right or at the bottom; browser_devtools sends DevTools Protocol commands); files that aren't text open as previews in their tab (PDFs: viewer.pdf.next / .previous and the pdf tool; images, audio/video, fonts, 3D, SQLite: sqlite.table:<name>, sqlite.query; archives: Extract All); editor.preview also previews Markdown, CSV and SVG (livePreview.fullScreen shows it over the whole window); long_press on explorer.empty, a file or a folder has Paste (files, images or text of the clipboard) and Copy; the chats inside Idle Pro (another AI, for the user): chat.list, chat.new, chat.agent:<ai>, chat.input, sideTab:chat / sideTab:preview; title.ai is the connector. When you ask before deleting or publishing and the user isn't in Idle Pro, they get a
    notification with Allow / Don't Allow.
    For a task of more than 3 steps call set_plan first (steps, one per line), then set_plan current N at each
    step and finished true at the end: the user follows it in the bar. After starting something long (a run, pip,
    the debugger) use wait_for instead of screenshots or get_output again and again. If a control you need isn't
    in get_ui_tree, ui_coverage shows what has no id (red) and what you can use (green): tell the user what's missing. A question only for the user, a picker,
    or a window marked "only the user can answer", is for the user: ask them and wait.
    Prefer the direct tools when one does the job; use computer use for the rest, or to show the user how.
    In a narrow window the side bar and the chat open over the editor (floating.closeSideBar / floating.closeChat close them; the side
    bar closes when a file opens), split terminals and editors go one above the other, or only the active one is shown (editor.groups).
    Settings › Storage › Backup: settings.backup.save (the Share sheet is for the user), settings.backup.restore (the user picks the file), settings.backup.undo.
    The Shortcuts app of iPadOS and Siri have actions of Idle Pro (run a file or code, files, search, Git, local AI, commands): search "Idle" there. Only the user can make a shortcut.
    Explorer: menu:explorer.sort orders the files (settings.json idle.explorer.sortOrder: name, nameDescending, newest, oldest, custom); with custom,
    drag a file onto another one to put it just over it, or Move Up / Move Down in its menu. explorer.end:<folder>/menu creates in that folder.
    The + of the tabs (menu:editor.new.<n>) asks name and folder in a card: question.field, question.place, question.place:<folder>, question.confirm.
    title.clipboard shows what was copied (clipboard.item:<n> copies it again, clipboard.pin:<n>, clipboard.delete:<n>, clipboard.clear);
    an editor without files has welcome.newFile, .openFolder, .goToFile, .guide, welcome.recent:<path>. cheatSheet.copy:<part>/<n> copies.
    A question of Idle Pro or of a web page is a card: question.confirm, question.cancel, question.field. What is deleted goes to the
    Trash, and a notification has Undo (notification.undo:<name>; settings.undoDelete, settings.undoSeconds).
    unsupported_action means that control can't be used yet. Deleting, discarding and publishing ask the user in
    Idle Pro: if the answer is no, don't insist. If a tool says the user pressed Stop, stop and wait.
    The user sees every change live in the editor (the changed lines are marked in orange) and can undo it.
    If a tool is not allowed, the user chose a lower access level in Idle Pro: tell them what you need.
    Terminals: the TERMINAL panel can have several terminals, also split side by side (terminals: list, new, split,
    focus, kill, clear, read, run in terminal N; panel.newTerminal, panel.splitTerminal, panel.killTerminal,
    terminal.tab:<n>). Terminal 1 is where Run, the debugger, terminal_run and Remote write; every other terminal has
    its own Python, so you can run a server or a long program in one and try things in another. The ids of a
    split terminal that isn't the active one end with @<n> (terminal.input@2).
    Connected with SSH, a real terminal opens next to terminal 1 (terminals: new with kind ssh, read = the screen, run, keys):
    use it for programs that draw (vim, htop, tmux, claude); for commands and files remote run and run_file are better, because
    they give back only the output. terminal.key:<name> are its keys on screen; menu:panel.newTerminal chooses SSH or Python.
    With tmux on that computer it survives a lost connection; remote disconnect asks the user what to do with it.
    title.chat opens the chat with an API key (shown when the chosen AI has a key); title.ai opens the AI panel.
    The same tools are used by Claude, ChatGPT and Gemini: Idle Pro shows the name, logo and colors of the AI that is connected.
    The user is often a student: explain clearly, in the user's language.
    """

    // 32 random bytes, in letters and digits (URL-safe)
    static func newSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // "https://idle-bridge.me.workers.dev/" → "idle-bridge.me.workers.dev"
    var host: String {
        var h = server.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["https://", "http://", "wss://", "ws://"] where h.lowercased().hasPrefix(p) { h = String(h.dropFirst(p.count)) }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        return h
    }

    var connectorURL: String { host.isEmpty ? "" : "https://\(host)/mcp/\(secret)" }

    // MARK: Connecting

    // the window whose folder Claude works in (the last one opened)
    func attach(_ t: AgentTools) {
        tools = t
        if enabled && status != .connected && status != .connecting { connect() }
    }

    func connect() {
        guard enabled else { return }
        guard !host.isEmpty, let url = URL(string: "wss://\(host)/app/\(secret)") else {
            status = .failed
            message = "Write the address of your bridge first."
            return
        }
        close()
        generation += 1
        let gen = generation
        status = .connecting
        message = "Connecting to \(host)…"
        let t = session.webSocketTask(with: url)
        task = t
        t.resume()
        receive(t, gen)
        greet()
        // a ping every 25 seconds keeps the connection open (the bridge answers "pong" by itself)
        let timer = Timer(timeInterval: 25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.ping(gen) }
        }
        RunLoop.main.add(timer, forMode: .common)
        pingTimer = timer
    }

    // the skills changed: the next chats of the AI app get the new list
    func sayHello() { if status == .connected { greet() } }

    private func greet() {
        let folder = tools?.ws?.folderTitle ?? ""
        // the tools and how to use them: the bridge gives them to Claude (new tools need no new bridge)
        send(["type": "hello", "folder": folder, "app": "Idle Pro",
              "tools": AgentTools.mcpTools(), "instructions": BridgeClient.instructions + "\n" + SkillStore.shared.promptText
                  + "Version of the app in use: " + AppInfo.forAI
                  + " (it can be updated while a chat is open: get_state always gives the current one)."])
    }

    func disconnect() {
        close()
        generation += 1
        status = .off
        message = ""
    }

    private func close() {
        pingTimer?.invalidate()
        pingTimer = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    // back in the app: iOS closes the connection in the background, so it opens again
    func wake() {
        if enabled && status != .connected { retry = 0; connect() }
    }

    func resetSecret() {
        let s = BridgeClient.newSecret()
        Keychain.write(s, BridgeClient.secretAccount)
        secret = s
        if enabled { connect() }
    }

    private func ping(_ gen: Int) {
        guard gen == generation, let t = task else { return }
        t.send(.string("ping")) { _ in }
    }

    private func send(_ obj: [String: Any]) {
        guard let t = task, let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return }
        t.send(.string(s)) { _ in }
    }

    private func receive(_ t: URLSessionWebSocketTask, _ gen: Int) {
        t.receive { [weak self] result in
            Task { @MainActor in self?.received(result, t, gen) }
        }
    }

    private func received(_ result: Result<URLSessionWebSocketTask.Message, Error>, _ t: URLSessionWebSocketTask, _ gen: Int) {
        guard gen == generation else { return }
        switch result {
        case .failure(let e):
            status = .failed
            message = BridgeClient.describe(e, t)
            scheduleReconnect(gen)
        case .success(let m):
            if case .string(let s) = m { handle(s) }
            receive(t, gen)
        }
    }

    static func describe(_ e: Error, _ t: URLSessionWebSocketTask) -> String {
        if let r = t.response as? HTTPURLResponse {
            if r.statusCode == 404 { return "The bridge answered 404: check the address." }
            return "The bridge answered \(r.statusCode)."
        }
        let ns = e as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCannotFindHost { return "Can't find this address: check it." }
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorNotConnectedToInternet { return "No internet connection." }
        return "Disconnected: \(e.localizedDescription)"
    }

    private func scheduleReconnect(_ gen: Int) {
        guard enabled else { return }
        let delay = min(30.0, pow(2.0, Double(retry)))
        retry += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self, self.enabled, gen == self.generation, self.status != .connected else { return }
                self.connect()
            }
        }
    }

    private func handle(_ s: String) {
        if s == "pong" {
            if status != .connected { status = .connected; message = "" }
            return
        }
        guard let d = s.data(using: .utf8), let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        switch m["type"] as? String {
        case "welcome":
            status = .connected
            message = ""
            retry = 0
            bridgeVersion = m["version"] as? String
        case "client":
            // which AI connected (bridge 1.2.0+): its logo and colors, by itself
            AIHub.shared.detect(name: m["name"] as? String ?? "", title: m["title"] as? String ?? "", ua: m["ua"] as? String ?? "")
        case "call":
            let id = m["id"] as? String ?? ""
            let name = m["name"] as? String ?? ""
            let args = m["args"] as? [String: Any] ?? [:]
            if let c = m["client"] as? [String: Any] {
                AIHub.shared.detect(name: c["name"] as? String ?? "", title: c["title"] as? String ?? "", ua: c["ua"] as? String ?? "")
            }
            Task { await self.run(id, name, args) }
        default:
            break
        }
    }

    // A tool asked by Claude: it runs in the folder of the window, and the answer goes back
    private func run(_ id: String, _ name: String, _ args: [String: Any]) async {
        guard let tools = tools else {
            send(["type": "result", "id": id, "isError": true, "text": "No folder is open in Idle Pro."])
            return
        }
        busy = true
        Perf.phase = "Claude app: " + name
        let t0 = CFAbsoluteTimeGetCurrent()
        // who uses the connector: Claude, or Gemini/ChatGPT when chosen in the AI panel for their app
        ClaudeActivity.shared.setAgent(AIHub.shared.connectorAgent)
        let r = await tools.call(name, args, access: AgentAccess.current)
        let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)
        if ms > 1500 { Perf.note("Claude app tool \(name) took \(ms) ms") }
        busy = false
        var reply: [String: Any] = ["type": "result", "id": id, "text": r.text, "isError": r.isError]
        if !r.images.isEmpty { reply["images"] = Array(r.images.prefix(4)) }
        send(reply)
        if !AgentAccess.current.allows(name) {
            AppNotifications.shared.post("\(AIAgent.current.name) wanted to use \(name), which needs \"\(AgentAccess.level(of: name).title)\": change it in the AI panel › access")
        }
        let ev = BridgeEvent(name: name, title: AgentTools.title(name, args),
                             detail: r.isError ? r.text : r.detail, failed: r.isError, undo: tools.noted(r.undo))
        events.insert(ev, at: 0)
        if events.count > 60 { events.removeLast(events.count - 60) }
    }

    func undo(_ ev: BridgeEvent) {
        guard let u = ev.undo, let i = events.firstIndex(where: { $0.id == ev.id }) else { return }
        guard tools?.undo(u) == true else {
            AppNotifications.shared.post("\(Workspace.displayName(u.path)) changed again on the same lines: nothing was undone.")
            return
        }
        events[i].undone = true
    }

    func clearEvents() { events = [] }
}

// MARK: - The page of the connector (in the Chat panel)

struct ConnectorView: View {
    var onHeight: ((CGFloat) -> Void)? = nil             // the panel under the robot is as tall as this page
    var inSettings = false                               // Settings › AI: it scrolls with the page, access and pointer have their own rows
    @ObservedObject private var hub = AIHub.shared       // name, logo and colors of the chosen AI
    @ObservedObject var bridge = BridgeClient.shared
    @ObservedObject private var activity = ClaudeActivity.shared
    @State private var showHelp = false
    @State private var copied = false
    @State private var showConnection = false
    @State private var showGuide = false
    @State private var guide: AIAgent?                   // connected: the guide of another AI

    private var connected: Bool { bridge.enabled && bridge.status == .connected }

    var body: some View {
        Group {
            if inSettings {
                page
            } else {
                ScrollView {
                    page
                        .padding(16)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight?($0) }
                }
            }
        }
    }

    private func askReset() {
        AppQuestion.delete("Make a new secret address?",
                           "The connector you added to \(panelAI.name) stops working: you'll have to add it again with the new address.",
                           button: "New Address", userOnly: true) { bridge.resetSecret() }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 16) {
            if connected {
                connectedPage
            } else {
                setupPage
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // what the AI may do and its pointer (in Settings they are two rows of the page)
    @ViewBuilder private var choices: some View {
        if !inSettings {
            VStack(alignment: .leading, spacing: 6) {
                Text("WHAT \(panelAI.name.uppercased()) CAN DO").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                AgentAccessPicker()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("POINTER OF THE AI").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                AICursorPicker()
            }
        }
    }

    // MARK: Connected: what Claude is doing, what it may do, what it did

    @ViewBuilder private var connectedPage: some View {
        HStack(alignment: .top, spacing: 10) {
            AIAgentMark(agent: panelAI, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(panelAI.name) app").font(.system(size: 16, weight: .semibold)).foregroundStyle(VS.fg)
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: 0x89D185)).frame(width: 7, height: 7)
                    Text("Connected · " + (bridge.tools?.ws?.folderTitle ?? "this folder"))
                        .font(.system(size: 12)).foregroundStyle(VS.fg)
                }
            }
            Spacer()
        }
        Text("Talk to \(panelAI.name) in its app, with your subscription: it works here, in this folder. You see every change live, with Undo.")
            .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
        nowRow
        if bridge.needsUpdate { updateBox }
        choices
        VStack(alignment: .leading, spacing: 8) {
            Text("ADDRESS OF THE CONNECTOR").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
            addressRow
        }
        guideSection
        connectionSection
        activityList
    }

    // the same address works in every app: how to add it to another AI
    private var guideSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            foldTitle("ADD IT TO AN AI APP", showGuide) { showGuide.toggle() }
            if showGuide {
                let a = guide ?? panelAI
                AIAppPicker(selected: a) { guide = $0 }
                ForEach(Array(AIHub.appSteps(a).enumerated()), id: \.offset) { i, t in
                    helpLine("\(i + 1)", t)
                }
            }
        }
    }

    private func foldTitle(_ title: String, _ open: Bool, _ toggle: @escaping () -> Void) -> some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(VS.descFg)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // the bridge is older than the one of this Idle Pro: update it from here
    private var updateBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Codicon(.info, size: 14, color: Color(hex: 0xCCA700))
                Text("A new version of your bridge").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
            }
            BridgeSetupView(update: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xCCA700).opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0xCCA700).opacity(0.4), lineWidth: 1))
    }

    // what Claude is doing right now
    private var nowRow: some View {
        HStack(spacing: 8) {
            if activity.busy {
                ProgressView().controlSize(.small).tint(Color(hex: panelAI.color))
            } else {
                Image(systemName: activity.doing == nil ? "ellipsis.bubble" : "checkmark")
                    .font(.system(size: 12)).foregroundStyle(activity.doing == nil ? VS.descFg : Color(hex: panelAI.color))
            }
            Text(activity.doing ?? "Waiting for \(panelAI.name): ask it something in the \(panelAI.name) app")
                .font(.system(size: 12)).foregroundStyle(activity.doing == nil ? VS.descFg : VS.fg)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: panelAI.color).opacity(activity.doing == nil ? 0.04 : 0.12), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: panelAI.color).opacity(activity.doing == nil ? 0.15 : 0.45), lineWidth: 1))
    }

    // the address, the bridge, off and on: folded away once it works
    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            foldTitle("CONNECTION", showConnection) { showConnection.toggle() }
            if showConnection {
                Toggle(isOn: $bridge.enabled) {
                    Text("Connected to the \(panelAI.name) app").font(.system(size: 13)).foregroundStyle(VS.fg)
                }
                .tint(Color(hex: panelAI.color))
                serverField
                if let v = bridge.bridgeVersion {
                    Text("Bridge version \(v)").font(.system(size: 11)).foregroundStyle(VS.descFg)
                }
                Button("New Secret Address…") { askReset() }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
        }
    }

    // MARK: Not connected yet: the three steps

    @ViewBuilder private var setupPage: some View {
        header
        AIAppPicker(selected: panelAI) { hub.selected = $0 }
        Toggle(isOn: $bridge.enabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Connect to the \(panelAI.name) app").font(.system(size: 13)).foregroundStyle(VS.fg)
                Text("Works while Idle Pro is open").font(.system(size: 11)).foregroundStyle(VS.descFg)
            }
        }
        .tint(Color(hex: panelAI.color))
        step(1, "Your bridge") {
            serverField
            if bridge.host.isEmpty || showHelp {
                BridgeSetupView()
            } else {
                Button("Make or update my bridge…") { showHelp = true }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(VS.accent)
            }
        }
        step(2, "Add it to \(panelAI.name)") {
            ForEach(Array(AIHub.appSteps(panelAI).enumerated()), id: \.offset) { i, t in
                helpLine("\(i + 1)", t)
            }
            addressRow
            Text("Any of the three apps can use the same address: Idle Pro recognizes which AI is connected and shows its logo and colors.")
                .font(.system(size: 11)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
        }
        step(3, "Ask \(panelAI.name)") {
            Text("In a chat, turn on the Idle Pro connector and ask, for example: \"look at the file I have open and fix the error\". You see every change live here, and you can undo it.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
        }
        choices
        activityList
        Button("New Secret Address…") { askReset() }
            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(VS.descFg)
    }

    private var serverField: some View {
        TextField("", text: $bridge.server, prompt: Text("idle-bridge.yourname.workers.dev").foregroundStyle(Color(hex: 0x989898)))
            .font(.system(size: 13, design: .monospaced)).foregroundStyle(VS.fg)
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            .onSubmit { if bridge.enabled { bridge.connect() } }
            .padding(.horizontal, 8).frame(height: 28)
            .background(VS.input)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
    }

    @ViewBuilder private var addressRow: some View {
        if bridge.connectorURL.isEmpty {
            Text("The address appears here once the bridge is written above.").font(.system(size: 12)).italic().foregroundStyle(VS.descFg)
        } else {
            HStack(spacing: 6) {
                Text(bridge.connectorURL)
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(VS.fg)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 8).frame(height: 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
                VSButton(title: copied ? "Copied" : "Copy") {
                    Clips.copySecret(bridge.connectorURL)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
            }
            Text("Keep this address private: it's the key to your folder.")
                .font(.system(size: 11)).foregroundStyle(Color(hex: 0xCCA700))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AIAgentMark(agent: panelAI, size: 22)
                Text("\(panelAI.name) app").font(.system(size: 18, weight: .semibold)).foregroundStyle(VS.fg)
            }
            Text("Talk to \(panelAI.name) in its app — with your subscription — and let it work in this folder: read your files, change them, run them and use the app.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Text(statusText).font(.system(size: 12)).foregroundStyle(VS.fg)
                if bridge.busy { ProgressView().controlSize(.mini) }
            }
            if !bridge.message.isEmpty && bridge.status != .connected {
                Text(bridge.message).font(.system(size: 11)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statusColor: Color {
        switch bridge.status {
        case .off: return Color(hex: 0x6D6D6D)
        case .connecting: return Color(hex: 0xCCA700)
        case .connected: return Color(hex: 0x89D185)
        case .failed: return Color(hex: 0xF14C4C)
        }
    }

    private var statusText: String {
        switch bridge.status {
        case .off: return "Off"
        case .connecting: return "Connecting…"
        case .connected: return "Connected: \(panelAI.name) can reach this folder"
        case .failed: return "Not connected (trying again)"
        }
    }

    private func step<Content: View>(_ n: Int, _ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white)
                    .frame(width: 18, height: 18).background(Color(hex: panelAI.color), in: Circle())
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.border, lineWidth: 1))
    }

    private func helpLine(_ n: String, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(n + ".").font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.descFg)
            Text(t).font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
        }
    }

    // what Claude did (with Undo for the changes)
    @ViewBuilder private var activityList: some View {
        if !bridge.events.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("WHAT \(panelAI.name.uppercased()) DID").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                    Spacer()
                    Button("Clear") { bridge.clearEvents() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(VS.descFg)
                }
                ForEach(inSettings ? Array(bridge.events.prefix(5)) : bridge.events) { ev in
                    HStack(spacing: 6) {
                        Codicon(ev.failed ? .close : .check, size: 13, color: ev.failed ? Color(hex: 0xF14C4C) : Color(hex: 0x89D185))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ev.title).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
                            if !ev.detail.isEmpty {
                                Text(ev.detail).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 4)
                        Text(ev.date, style: .time).font(.system(size: 10)).foregroundStyle(VS.descFg)
                        if ev.undo != nil {
                            if ev.undone {
                                Text("Undone").font(.system(size: 11)).foregroundStyle(VS.descFg)
                            } else {
                                Button("Undo") { bridge.undo(ev) }
                                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(VS.accent)
                            }
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
    }
}

// The item of the status bar (only when the connector is on); it watches the connector by itself,
// so the whole window isn't redrawn when the connector changes
struct BridgeStatusItem: View {
    let fg: Color
    let action: () -> Void
    @ObservedObject private var bridge = BridgeClient.shared
    @ObservedObject private var activity = ClaudeActivity.shared

    var body: some View {
        // shown with the connector on, and while Claude works from the Chat too
        if bridge.enabled || activity.doing != nil {
            StatusItem(fg: fg, help: bridge.status == .connected ? "\(AIHub.shared.connectorAgent.name) app connected" : "AI connector", agentID: "status.claude") {
                AIAgentMark(agent: activity.doing != nil ? AIAgent.current : panelAI, size: 12)
                    .opacity(bridge.status == .connected || activity.doing != nil ? 1 : 0.45)
                if let d = activity.doing {
                    Text(activity.busy ? d + "…" : d)
                } else if bridge.busy {
                    Text("Working…")
                } else if bridge.enabled && bridge.status != .connected {
                    Text(bridge.status == .connecting ? "Connecting…" : "Offline")
                }
            } action: { action() }
        }
    }
}


// MARK: - The access of Claude (Claude app and Chat in Agent mode)
struct AgentAccessPicker: View {
    @State private var level = AgentAccess.current

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(AgentAccess.allCases) { a in
                Button {
                    level = a
                    BridgeClient.shared.access = a
                } label: {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: level == a ? "largecircle.fill.circle" : "circle")
                            .font(.system(size: 14))
                            .foregroundStyle(level == a ? Color(hex: panelAI.color) : VS.descFg)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.title).font(.system(size: 13)).foregroundStyle(VS.fg)
                            Text(a.detail).font(.system(size: 11)).foregroundStyle(VS.descFg)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
