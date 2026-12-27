import SwiftUI

// Help › How to Use: a window over the workbench with the topics on the left. The pictures are drawn by
// HowToScene.swift (only the control to press is real, the rest is a silhouette); the texts are here.
// A text that names a button, a menu or a shortcut has to be changed together with it.

// MARK: - Content

struct GuideStep: Identifiable {
    let title: String
    let text: String             // `code or a shortcut`, as in the cheat sheets (Markup)
    var scene: GuideScene? = nil
    var id: String { title }
}

struct GuidePage: Identifiable {
    let id: String
    let title: String
    let icon: CI
    let intro: String
    var steps: [GuideStep] = []
}

enum Guide {
    static let pages: [GuidePage] = [
        start, files, editor, run, debugger, visualize, notebooks, tests, web, git, chats, aiApp, siri, extensions, remote, personal,
        GuidePage(id: "languages", title: "Languages", icon: .fileCode,
                  intro: "What runs on this iPad. A language with a download asks for it once, then it works offline. ▷ or `⌘R` runs the open file, whatever its language is."),
        GuidePage(id: "shortcuts", title: "Shortcuts", icon: .keyboard,
                  intro: "The ones used most. Help › Keyboard Shortcuts Reference shows them all, and there you can change them.")
    ]

    private static let start = GuidePage(
        id: "start", title: "First Steps", icon: .book,
        intro: "Write a program and run it: three taps are enough.",
        steps: [
            GuideStep(title: "Create a file",
                      text: "Tap `+` next to the tabs and choose what to create: Python, Markdown, a notebook, a web page… With `⌘N` you give the name first, and the extension decides the language: `main.go`, `Main.java`, `query.sql`.",
                      scene: GuideScene(target: .newTab, after: [.menu(568, 86, 6)])),
            GuideStep(title: "Run it",
                      text: "Tap ▷ or press `⌘R`. What the program prints appears in the terminal, and there you also answer when it asks for something.",
                      scene: GuideScene(back: [.code], target: .run, after: [.output])),
            GuideStep(title: "Find any command",
                      text: "`⇧⌘P` opens the Command Palette: type a few letters of what you want to do. The bar at the top of the window finds the files, like `⌘P`.",
                      scene: GuideScene(back: [.code], target: .search, after: [.palette])),
            GuideStep(title: "Make room",
                      text: "The icons at the top right show and hide the parts of the window: the side bar (`⌘B`), the panel with the terminal (`⌘J`), the bar on the right (`⌥⌘B`). In a narrow window they open over the code: a tap outside closes them. The icon with the squares is Customize Layout: the side bar on the right, the terminal next to the code, compact tabs and lists, the code in the center.",
                      scene: GuideScene(back: [.code], target: .title(3, .layoutSidebarLeft)))
        ])

    private static let files = GuidePage(
        id: "files", title: "Files and Folders", icon: .files,
        intro: "Explorer (`⇧⌘E`) shows the open folder.",
        steps: [
            GuideStep(title: "Open a folder",
                      text: "Tap `…` in Explorer and choose Open Folder (`⇧⌘O`): any folder of the Files app works, iCloud Drive too. The changes are made in that folder. Use Local Folder goes back to the folder of the app.",
                      scene: GuideScene(back: [.code], target: .explorerMore, after: [.menu(206, 84, 6)])),
            GuideStep(title: "Everything about a file",
                      text: "Touch and hold a file, or right-click it: rename, move, share, copy the path, open to the side, add to the chat. Files copied in the Files app can be pasted here.",
                      scene: GuideScene(back: [.code], target: .file("main.py"), after: [.menu(150, 160, 7)])),
            GuideStep(title: "Choose the order of the files",
                      text: "The sort button over the files, or `…` › Sort By, orders them by name, by date, or with Custom Order. Then drag files and folders where you want them, or use Move Up and Move Down in their menu.",
                      scene: GuideScene(back: [.code], target: .explorerMore, after: [.menu(206, 84, 6)])),
            GuideStep(title: "Go back to an older version",
                      text: "Timeline, at the bottom of Explorer, lists the saved versions of the open file: tap one to compare it. A deleted file comes back with Undo, in the notification that appears, or later with `File: Restore Last Deleted` in the Command Palette.",
                      scene: GuideScene(back: [.code], target: .timeline))
        ])

    private static let editor = GuidePage(
        id: "editor", title: "Editor", icon: .code,
        intro: "Suggestions appear while you type: `⏎` or `⇥` accepts the selected one.",
        steps: [
            GuideStep(title: "Find and replace",
                      text: "`⌘F` finds in the open file, `⌥⌘F` also replaces. The magnifying glass on the left (`⇧⌘F`) looks in every file of the folder.",
                      scene: GuideScene(back: [.code], target: .activity(1, .search))),
            GuideStep(title: "Two files side by side",
                      text: "`⌘\\` splits the editor, or drag a tab to the side. View › Editor Layout has two or three columns, two rows and a grid.",
                      scene: GuideScene(back: [.code], target: .tab("main.py"), after: [.split])),
            GuideStep(title: "Move fast",
                      text: "`⌘P` goes to a file, `⌃G` to a line, `⌃-` back to where you were. Go › Go to Definition finds where a name is defined."),
            GuideStep(title: "Work on the lines",
                      text: "`⌘/` comments them, `⌥↑` and `⌥↓` move them, `⌘]` and `⌘[` change the indentation, `⇧⌥F` formats a Python, Go or Zig file."),
            GuideStep(title: "What you copied",
                      text: "The clipboard at the top right keeps the texts you copy: a tap copies one again, the pin keeps it at the top. Settings › Editor turns it off."),
            GuideStep(title: "The Cheat Sheet",
                      text: "`⌥⌘C` opens a summary of the language of the open file, with examples. The menu at the top changes the language, `⌘F` searches. A tap on an entry or on an example copies it.",
                      scene: GuideScene(back: [.code], target: .activity(7, .book)))
        ])

    private static let run = GuidePage(
        id: "run", title: "Run and Terminal", icon: .terminal,
        intro: "▷ runs the open file; `⌘.` stops the program.",
        steps: [
            GuideStep(title: "The terminal",
                      text: "You can also type commands: `python3 main.py`, `pip install name`, `gcc main.c -o app`, `go run .`, `cd`, `ls`. `python3` alone starts the interactive mode. `⌘K` clears it.",
                      scene: GuideScene(back: [.code], target: .prompt("python3 main.py"), after: [.output])),
            GuideStep(title: "More terminals",
                      text: "`+` opens another one (`⌃⇧ˋ`), the icon next to it splits it in two (`⇧⌘5`).",
                      scene: GuideScene(back: [.code, .output], target: .panelAction(0, .add))),
            GuideStep(title: "When there is an error",
                      text: "The line is marked in the editor. Tap the link in the terminal, or press `⌥⌘E`, to go there. Problems (`⇧⌘M`) lists the errors found while you write."),
            GuideStep(title: "Libraries and version of Python",
                      text: "Settings › Languages downloads numpy, pandas, matplotlib and the other included libraries, and installs pure-Python ones from PyPI. The version in the status bar opens the list of the interpreters.",
                      scene: GuideScene(back: [.code], target: .status(690, "3.12"), after: [.palette]))
        ])

    private static let debugger = GuidePage(
        id: "debugger", title: "Debugger", icon: .debugAlt,
        intro: "Stops the program where you want and shows the values. It works in every language that runs on the iPad except SQL.",
        steps: [
            GuideStep(title: "Choose where to stop",
                      text: "Tap to the left of a line number: the red dot is a breakpoint. `F9` puts it on the line of the cursor.",
                      scene: GuideScene(back: [.code], target: .breakpoint)),
            GuideStep(title: "Start",
                      text: "Press `F5`, or open the arrow next to ▷ and choose Debug. The program stops before the line with the breakpoint.",
                      scene: GuideScene(back: [.code], target: .runMenu, after: [.menu(600, 86, 3)])),
            GuideStep(title: "Go on one line at a time",
                      text: "Step Over (`F10`) runs the line, Step Into (`F11`) enters the function, Step Out (`⇧F11`) leaves it, Continue (`F5`) goes on to the next breakpoint. Step Back returns to the line before.",
                      scene: GuideScene(back: [.code], target: .debugBar)),
            GuideStep(title: "Look at the values",
                      text: "Run and Debug (`⇧⌘D`) shows the variables and the calls. In Watch you write an expression, such as `len(names)`, and see it change.",
                      scene: GuideScene(back: [.code], target: .activity(3, .debugAlt)))
        ])

    private static let visualize = GuidePage(
        id: "visualize", title: "Visualize", icon: .graph,
        intro: "Draws what happens in the memory of a Python program: variables, lists, objects and the arrows between them.",
        steps: [
            GuideStep(title: "Open it",
                      text: "With a Python file open press `⌥⌘V`, or choose Run › Visualize Step by Step.",
                      scene: GuideScene(back: [.code], target: .menuBar(4, "Run"), after: [.menu(176, 46, 7)])),
            GuideStep(title: "Go through the steps",
                      text: "Next and Prev move by one step, First and Last go to the ends. One arrow marks the line that just ran, the other the next one.",
                      scene: GuideScene(back: [.memory], target: .button(386, 344, "Next >")))
        ])

    private static let notebooks = GuidePage(
        id: "notebooks", title: "Notebooks", icon: .notebook,
        intro: "Jupyter notebooks (`.ipynb`): code, results, charts and text in one page.",
        steps: [
            GuideStep(title: "Create one",
                      text: "Tap `+` next to the tabs and choose Jupyter Notebook, or open an `.ipynb` file.",
                      scene: GuideScene(target: .newTab, after: [.menu(568, 86, 6)])),
            GuideStep(title: "Run the cells",
                      text: "▷ next to a cell runs it and shows the result below. ▷ at the top runs them all. The variables stay between one cell and the other.",
                      scene: GuideScene(back: [.cells], target: .cellRun)),
            GuideStep(title: "Write text",
                      text: "Double-tap a Markdown cell to write in it: titles, lists, links."),
            GuideStep(title: "If it doesn't open",
                      text: "A broken notebook, or one in an old format, is never changed. Open as Text shows what is in the file.")
        ])

    private static let tests = GuidePage(
        id: "tests", title: "Tests", icon: .beaker,
        intro: "For Python, with pytest or unittest.",
        steps: [
            GuideStep(title: "Find the tests",
                      text: "The beaker opens Testing. Tests are in files named `test_….py` or `…_test.py`, in functions that start with `test_`. If there are none, Create a Sample Test makes one.",
                      scene: GuideScene(back: [.code], target: .activity(5, .beaker))),
            GuideStep(title: "Run them",
                      text: "The buttons at the top of Testing run or debug all the tests; the one next to a test runs only that one. The run with coverage shows in green and red which lines were used.")
        ])

    private static let web = GuidePage(
        id: "web", title: "Web and Browser", icon: .globe,
        intro: "Write a page and see it change while you type.",
        steps: [
            GuideStep(title: "Preview",
                      text: "With an HTML or Markdown file open tap Show Preview (`⇧⌘V`).",
                      scene: GuideScene(back: [.code], target: .preview, after: [.split])),
            GuideStep(title: "The browser",
                      text: "The globe at the top (`⌥⌘/`) opens a browser in a tab. Its developer tools have the elements, the console and the network of the page.",
                      scene: GuideScene(target: .globe, after: [.page]))
        ])

    private static let git = GuidePage(
        id: "git", title: "Git and GitHub", icon: .sourceControl,
        intro: "Keep the history of a project and the same files on every computer.",
        steps: [
            GuideStep(title: "Connect GitHub",
                      text: "Open Source Control (`⌃⇧G`) and sign in with a token: Create Token on GitHub opens the right page.",
                      scene: GuideScene(back: [.code], target: .activity(2, .sourceControl))),
            GuideStep(title: "Get or publish a project",
                      text: "Clone Repository downloads one of yours. Publish to GitHub makes a new one from the open folder.",
                      scene: GuideScene(back: [.code], target: .sideButton("Clone Repository"))),
            GuideStep(title: "Save the changes",
                      text: "Write what you did and tap Commit (`⌘⏎`), then Sync to send it to GitHub and receive the changes of the others. Tap a changed file to see the differences.",
                      scene: GuideScene(back: [.message, .code], target: .sideButton("Commit"))),
            GuideStep(title: "Work in a branch",
                      text: "The name of the branch is in the status bar: tap it to change branch or create one. Changes that would be written over stop it: commit them, or put them aside with Stash in the `···` menu of Source Control and take them back with Pop."),
            GuideStep(title: "The same file changed on both sides",
                      text: "Your version stays, and the one of GitHub is put next to it with `(GitHub)` in the name. Take what you need, delete the copy and commit.")
        ])

    private static let chats = GuidePage(
        id: "chats", title: "AI Chats", icon: .commentDiscussion,
        intro: "Ask about your code in the bar on the right (`⌥⌘B`).",
        steps: [
            GuideStep(title: "Choose the AI",
                      text: "Claude, Gemini and ChatGPT need your own API key: it goes in Settings › AI and stays in the Keychain. Local AI works without a key and without a connection: a model is downloaded from the same page.",
                      scene: GuideScene(back: [.code], target: .title(5, .layoutSidebarRight), after: [.chat])),
            GuideStep(title: "Give it something to read",
                      text: "`+` in the box attaches files, pictures, the terminal, the problems or a screenshot. Next to it, the open file can be attached or left out.",
                      scene: GuideScene(back: [.code, .chat], target: .chatAttach, after: [.menuUp(612, 200, 6)])),
            GuideStep(title: "Ask or Agent",
                      text: "In Ask it answers and explains. In Agent it also changes the files and runs the code. A local model proposes the changes: Apply… shows them before they are made."),
            GuideStep(title: "Skills",
                      text: "A skill teaches the AI how to do a task your way. It chooses one by itself, or you write `/` in the box. In Settings › AI you can write one, import one or turn them off; `+` › Skills also makes one from the chat."),
            GuideStep(title: "MCP servers",
                      text: "Tools on the internet, like the documentation of a library or your issues. In Settings › AI › MCP Servers you add one that is ready or write its address. The AI uses it when it helps, and you are asked before each new tool. They work with Claude, Gemini and ChatGPT, not with the local AI.")
        ])

    private static let aiApp = GuidePage(
        id: "aiApp", title: "Claude App and Others", icon: .plug,
        intro: "The Claude app can work in Idle Pro with your subscription, without an API key: it opens files, writes, runs programs and uses the window like you do.",
        steps: [
            GuideStep(title: "Connect it",
                      text: "Tap the AI icon at the top right and follow the steps: Idle Pro prepares a small free bridge in your Cloudflare account, and gives you the address to add to the AI app.",
                      scene: GuideScene(back: [.code], target: .title(0, .sparkle), after: [.window])),
            GuideStep(title: "You stay in control",
                      text: "Settings › AI decides what it can do and how much its pointer is shown: with Full it also opens the settings it changes. If Settings or another window is open when it starts, it closes it to show its work. While its pointer is on, Stop at the bottom of the window interrupts it.",
                      scene: GuideScene(back: [.code], target: .button(470, 374, "Stop")))
        ])

    private static let siri = GuidePage(
        id: "siri", title: "Shortcuts App and Siri", icon: .runAll,
        intro: "The Shortcuts app of the iPad can use Idle Pro: run a program, change a file, ask the local AI.",
        steps: [
            GuideStep(title: "Add an action",
                      text: "In Shortcuts create a shortcut and search `Idle`: the actions run files and code, read and write files, search, convert to Markdown, use Git and change theme. Idle Pro opens for a moment, then the next action gets the result."),
            GuideStep(title: "A program that asks something",
                      text: "Run File has Answers: write one answer on each line, and they go to `input()` in order. A program is stopped after a minute."),
            GuideStep(title: "With your voice",
                      text: "Say the name of your shortcut to Siri. Some actions work without making one: \"Run a file in Idle\", \"Ask Idle\", in Italian \"Esegui un file con Idle\", \"Chiedi a Idle\".")
        ])

    private static let extensions = GuidePage(
        id: "extensions", title: "Extensions", icon: .extensions,
        intro: "Small additions to the app: tools, views, counters, converters.",
        steps: [
            GuideStep(title: "Install one",
                      text: "Open Extensions (`⇧⌘X`), choose one and tap Install. Its page says what it can do and which permissions it has. MarkItDown, for example, turns PDF, Word and Excel files into Markdown.",
                      scene: GuideScene(back: [.code], target: .activity(4, .extensions))),
            GuideStep(title: "Write your own",
                      text: "`Extensions: New Extension…` starts from an example in JavaScript, or ask an AI to write it. The extensions inside a folder run only after you trust that folder.")
        ])

    private static let remote = GuidePage(
        id: "remote", title: "Other Computers", icon: .remote,
        intro: "Use the languages of a computer, or write together on the same Wi-Fi.",
        steps: [
            GuideStep(title: "Work on your computer (SSH)",
                      text: "Tap the icon at the bottom left and choose Connect to Host. Then the folder, ▷ and the terminal are the ones of that computer: every language installed there runs, such as Rust, Swift or Kotlin. `Remote-SSH: Show the Public Key of this iPad` lets you connect without a password.",
                      scene: GuideScene(back: [.code], target: .remote, after: [.palette])),
            GuideStep(title: "A real terminal",
                      text: "When you connect, an SSH terminal opens next to the one of ▷: vim, htop and Claude Code work there. The + of the panel opens more. Esc, Tab, Ctrl and the arrows are in a bar under it (Settings › Layout). If the computer has `tmux`, what runs there goes on when you leave the app, and you find it again when you connect."),
            GuideStep(title: "Write together (Aula live)",
                      text: "One person taps Share, the others see the session or type its code and tap Join. Everyone sees the cursors of the others.",
                      scene: GuideScene(back: [.code], target: .activity(6, .liveShare)))
        ])

    private static let personal = GuidePage(
        id: "personal", title: "Make It Yours", icon: .symbolColor,
        intro: "Settings (`⌘,`) has a search box: write what you want to change.",
        steps: [
            GuideStep(title: "Colors, icons and text",
                      text: "Appearance has the themes, the accent color and the colors of the code, and you can make your own. The icon on the Home Screen takes the accent color too. Icons changes the ones of the files, Editor the size of the text.",
                      scene: GuideScene(back: [.code], target: .gear, after: [.window])),
            GuideStep(title: "Focus",
                      text: "The moon at the top starts a Focus: it can silence the notifications and change theme, text size and extensions. When it ends everything goes back as it was.",
                      scene: GuideScene(back: [.code], target: .title(1, nil, symbol: "moon"))),
            GuideStep(title: "Backup",
                      text: "Settings › Storage saves your settings, themes, icons, profiles, shortcuts and extensions in one file, and restores them. Keys and passwords stay out."),
            GuideStep(title: "Profiles",
                      text: "The picture at the bottom left opens Accounts: every profile has its own settings, theme and statistics. A folder of iCloud Drive keeps them the same on your devices.",
                      scene: GuideScene(back: [.code], target: .account))
        ])

    static let shortcuts: [(String, [(String, String)])] = [
        ("Files", [("⌘N", "New file"), ("⌘P", "Go to file"), ("⇧⌘O", "Open folder"), ("⌘S", "Save"), ("⌘W", "Close the tab")]),
        ("Editor", [("⌘F", "Find"), ("⌥⌘F", "Replace"), ("⌘/", "Comment"), ("⌃G", "Go to line"), ("⇧⌥F", "Format"), ("⌘\\", "Split the editor")]),
        ("Run", [("⌘R", "Run"), ("⌘.", "Stop"), ("F5", "Debug, continue"), ("F9", "Breakpoint"), ("F10", "Step over"), ("F11", "Step into"), ("⌥⌘V", "Visualize")]),
        ("Window", [("⇧⌘P", "All the commands"), ("⌘B", "Side bar"), ("⌘J", "Panel"), ("⌥⌘B", "Bar on the right"), ("⌘K Z", "Zen mode"), ("⌘,", "Settings"), ("⌥⌘C", "Cheat sheet")])
    ]

    // MARK: Languages (from the lists of the app, so versions and downloads are always right)

    struct Language: Identifiable {
        let name: String
        let version: String
        let download: String
        let debugger: Bool
        let about: String
        var id: String { name }
    }

    @MainActor static var languages: [Language] {
        var out = [
            Language(name: "Python", version: PythonStore.shared.active.python, download: "", debugger: true,
                     about: "With numpy, pandas, matplotlib and the libraries of PyPI written in Python. Notebooks, tests and Visualize. No subprocesses."),
            Language(name: "C and C++", version: "clang 22", download: "about 100 MB", debugger: true,
                     about: "The other sources and the headers of the folder are built together. Settings › Languages has the flags."),
            Language(name: "JavaScript", version: "", download: "", debugger: true,
                     about: "`console.log` writes in the terminal; the files of the folder can be imported. No Node.js modules."),
            Language(name: "TypeScript", version: TSHost.version, download: "", debugger: true,
                     about: "The types are checked first, like `tsc` does; then it runs like JavaScript."),
            Language(name: "SQL", version: "SQLite", download: "", debugger: false,
                     about: "Every file starts from an empty database and shows the results as tables."),
            Language(name: "HTML and CSS", version: "", download: "", debugger: false,
                     about: "With the live preview (`⇧⌘V`) and the developer tools of the browser.")
        ]
        out += Languages.all.map {
            Language(name: $0.name, version: $0.version, download: $0.download?.transfer ?? "", debugger: true, about: $0.about)
        }
        return out
    }

    // the pages where every word is found
    static func search(_ words: [String]) -> [GuidePage] {
        pages.filter { p in
            var all = p.title + " " + p.intro + " " + p.steps.map { $0.title + " " + $0.text }.joined(separator: " ")
            if p.id == "shortcuts" { all += " " + shortcuts.flatMap { $0.1.map { $0.0 + " " + $0.1 } }.joined(separator: " ") }
            if p.id == "languages" { all += " python c c++ javascript typescript sql html css " + Languages.all.map(\.name).joined(separator: " ") }
            return CSSearch.matches(Markup.plain(all), words)
        }
    }
}

// MARK: - The window

final class HowToPresenter: ObservableObject {
    static let shared = HowToPresenter()
    @Published var shown = false
}

struct HowToOverlay: View {
    let onClose: () -> Void
    @AppStorage("howto.page") private var pageID = "start"
    @State private var search = ""
    @FocusState private var searching: Bool

    private var words: [String] { CSSearch.terms(search) }
    private var found: [GuidePage] { words.isEmpty ? Guide.pages : Guide.search(words) }
    private var page: GuidePage { found.first { $0.id == pageID } ?? found.first ?? Guide.pages[0] }

    var body: some View {
        GeometryReader { geo in
            let w = max(300, min(geo.size.width - 40, 980))
            let h = max(300, min(geo.size.height - 60, 820))
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            ZStack {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .agentControl("howto.dismiss", "Close How to Use (tap outside)", action: onClose)
                window(narrow: w < 640)
                    .frame(width: w, height: h)
                    .clipShape(shape)
                    .overlay(shape.stroke(VS.widgetBorder, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .agentLayer(AgentLayer.settings)
    }

    private func window(narrow: Bool) -> some View {
        VStack(spacing: 0) {
            header
            VS.border.frame(height: 1)
            HStack(spacing: 0) {
                sidebar(narrow: narrow)
                VS.border.frame(width: 1)
                content(narrow: narrow)
            }
        }
        .background(VS.editor)
        .background {
            Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Codicon(.book, size: 16, color: VS.fg)
            Text("How to Use").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
            Spacer(minLength: 8)
            ActionButton(icon: .close, help: "Close How to Use (Esc)", agentID: "howto.close", action: onClose)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(VS.titleBar)
    }

    private func sidebar(narrow: Bool) -> some View {
        VStack(spacing: 8) {
            if !narrow { searchBox }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(found) { p in row(p, narrow: narrow) }
                    if found.isEmpty {
                        Text("Nothing found.").font(.system(size: 12)).foregroundStyle(VS.descFg).padding(.top, 8)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(8)
        .frame(width: narrow ? 48 : 210)
        .background(VS.sideBar)
    }

    private var searchBox: some View {
        HStack(spacing: 6) {
            Codicon(.search, size: 14, color: VS.descFg)
            TextField("", text: $search, prompt: Text("Search the guide").foregroundStyle(Color(hex: 0x989898)))
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searching)
                .agentField("howto.search", "Search the guide", text: $search)
            if !search.isEmpty {
                ActionButton(icon: .close, help: "Clear", size: 18, iconSize: 12, agentID: "howto.search.clear") { search = "" }
            }
        }
        .padding(.horizontal, 6).frame(height: 28)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(searching ? VS.accent : VS.inputBorder, lineWidth: 1))
    }

    private func row(_ p: GuidePage, narrow: Bool) -> some View {
        let on = p.id == page.id
        return Button { open(p) } label: {
            HStack(spacing: 8) {
                Codicon(p.icon, size: 16, color: on ? Color.white : VS.fg)
                if !narrow {
                    Text(p.title).font(.system(size: 13)).foregroundStyle(on ? Color.white : VS.fg).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .frame(maxWidth: .infinity)
            .background(on ? VS.listActiveSel : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(p.title)
        .agentControl("howto.page:" + p.id, "How to Use › " + p.title, role: "tab", selected: on) { open(p) }
    }

    private func open(_ p: GuidePage) {
        searching = false
        pageID = p.id
    }

    // MARK: The page

    private func content(narrow: Bool) -> some View {
        let p = page
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(p.title).font(.system(size: 22, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
                    text(p.intro, size: 14, color: VS.descFg)
                }
                ForEach(p.steps) { s in step(s) }
                if p.id == "languages" { languages }
                if p.id == "shortcuts" { shortcuts }
                if let n = next(p), words.isEmpty { nextButton(n) }
            }
            .padding(narrow ? 16 : 28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .id(p.id)                                   // every page starts from its top
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func text(_ s: String, size: CGFloat, color: Color) -> some View {
        Text(Markup.attr(s, size: size, text: color, code: VS.tabActiveFg, highlight: words))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ s: GuideStep) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(s.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
            text(s.text, size: 14, color: VS.fg)
            if let scene = s.scene {
                GuideSceneView(scene: scene)
                    .padding(.top, 4)
                    .accessibilityLabel("Picture: " + scene.target.label)
            }
        }
    }

    private func next(_ p: GuidePage) -> GuidePage? {
        guard let i = Guide.pages.firstIndex(where: { $0.id == p.id }), i + 1 < Guide.pages.count else { return nil }
        return Guide.pages[i + 1]
    }

    private func nextButton(_ p: GuidePage) -> some View {
        HStack {
            Spacer(minLength: 0)
            SettingsButton(title: "Next: " + p.title, id: "howto.next", secondary: true) { open(p) }
        }
    }

    private var languages: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                let all = Guide.languages
                ForEach(all) { l in
                    if l.id != all.first?.id { VS.border.frame(height: 1) }
                    languageRow(l)
                }
            }
            .background(VS.sideBar, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.border, lineWidth: 1))
            text("Other languages, such as Rust, Swift and Kotlin, have colors in the editor and run on your computer: see Other Computers.",
                 size: 13, color: VS.descFg)
        }
    }

    private func languageRow(_ l: Guide.Language) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(l.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
                if !l.version.isEmpty { Text(l.version).font(.system(size: 12)).foregroundStyle(VS.descFg) }
                Spacer(minLength: 8)
                tag(l.download.isEmpty ? "Ready" : "Download: " + l.download)
                if l.debugger { tag("Debugger") }
            }
            text(l.about, size: 13, color: VS.fg)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    private func tag(_ s: String) -> some View {
        Text(s).font(.system(size: 11)).foregroundStyle(VS.fg).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(VS.input, in: Capsule())
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Guide.shortcuts, id: \.0) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.0.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(group.1, id: \.0) { k in keyRow(k.0, k.1) }
                    }
                }
            }
        }
    }

    private func keyRow(_ keys: String, _ what: String) -> some View {
        HStack(spacing: 10) {
            Text(keys).font(.system(size: 13, weight: .medium)).foregroundStyle(VS.tabActiveFg)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(VS.input, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(VS.inputBorder, lineWidth: 1))
                .frame(width: 74, alignment: .leading)
            Text(what).font(.system(size: 13)).foregroundStyle(VS.fg)
        }
    }
}
