import AppIntents
import Foundation
import FoundationModels
import UIKit
import UniformTypeIdentifiers

// MARK: - Shortcuts and Siri (App Intents): the actions of Idle Pro in the Shortcuts app.
// The system reads titles, parameters and phrases from the code while it is compiled (Metadata.appintents inside the
// app): they must be written as plain text here, not computed. The phrases for Siri in Italian are in
// it.lproj/AppShortcuts.strings: a phrase changed here is changed there too.
// The actions open Idle Pro: Python, the files and the local models work in its window.

// What a shortcut works on: the window that is open (set by ContentView, like the Claude connector)
@MainActor
final class ShortcutHub {
    static let shared = ShortcutHub()
    private init() {}

    private weak var tools: AgentTools?
    private var askChat: ((String) -> Void)?

    // The names for the lists: Shortcuts also asks for them when Idle Pro has no window
    enum List: String { case files, others, commands, focus }

    func attach(_ t: AgentTools, ask: @escaping (String) -> Void) {
        tools = t
        askChat = ask
        remember()
        // the commands come when the window is ready
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.remember() }
    }

    private func keep(_ list: List, _ names: [String]) {
        UserDefaults.standard.set(names, forKey: "shortcuts." + list.rawValue)
    }

    private func remember() {
        if let ws = tools?.ws {
            keep(.files, Array(ws.names.prefix(500)))
            keep(.others, Array(ws.documents.prefix(500)))
        }
        var seen = Set<String>()
        let titles = (tools?.commands?() ?? []).map(\.title).filter { seen.insert($0).inserted }
        if !titles.isEmpty { keep(.commands, titles) }
        keep(.focus, FocusStore.shared.modes.map(\.name).filter { !$0.isEmpty })
    }

    func names(_ list: List) -> [String] {
        remember()
        return UserDefaults.standard.stringArray(forKey: "shortcuts." + list.rawValue) ?? []
    }

    // The app may have just been opened by the shortcut: the window needs a moment
    func window() async throws -> (tools: AgentTools, ws: Workspace) {
        for _ in 0..<80 {
            if let t = tools, let w = t.ws, UIApplication.shared.applicationState != .background { return (t, w) }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw ShortcutProblem.say("Idle Pro didn't open in time: try again.")
    }

    // Python loads after the window; a program of the user is never interrupted
    func python(_ t: AgentTools) async throws -> PythonRunner {
        guard let py = t.py else { throw ShortcutProblem.say("Python isn't available.") }
        for _ in 0..<160 where !py.ready { try await Task.sleep(nanoseconds: 250_000_000) }
        guard py.ready else { throw ShortcutProblem.say("Python is still loading: try again in a moment.") }
        guard !py.running, py.cellBusy == nil else {
            throw ShortcutProblem.say("Idle Pro is running another program: stop it first.")
        }
        return py
    }

    // A path written in the shortcut: only inside the open folder; upper and lower case don't matter
    func path(_ raw: String) throws -> String {
        let p = AgentTools.cleanPath(raw)
        guard !p.isEmpty else { throw ShortcutProblem.say("Write the name of the file.") }
        guard AgentTools.pathOutsideFolder(["path": p]) == nil else {
            throw ShortcutProblem.say("\(p) is outside the folder open in Idle Pro.")
        }
        return p
    }

    // any: also images, PDFs and the other files that aren't text
    func existing(_ raw: String, in ws: Workspace, any: Bool = false) throws -> String {
        let p = try path(raw)
        let all = any ? ws.names + ws.documents : ws.names
        if all.contains(p) { return p }
        if let same = all.first(where: { $0.lowercased() == p.lowercased() }) { return same }
        throw ShortcutProblem.say("There is no file \(p) in \(ws.folderTitle).")
    }

    // One of the functions the AI uses too, asked by the user: nothing says that an AI is working
    func use(_ name: String, _ input: [String: Any]) async throws -> String {
        let (t, _) = try await window()
        let r = await t.forShortcut(name, input)
        if r.isError { throw ShortcutProblem.say(r.text) }
        return r.text
    }

    // A program in the terminal; the answers go to its input(), one for each question. After them it waits for the user
    func run(_ p: String, answers: [String], _ t: AgentTools) async throws -> String {
        guard let run = t.runFile else { throw ShortcutProblem.say("Running isn't available.") }
        let remote = RemoteSession.shared.isConnected
        var py: PythonRunner?
        if !remote { py = try await python(t) }
        let runner = py
        let typing = Task { @MainActor in
            var left = answers[...]
            while !Task.isCancelled, let a = left.first {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard let py = runner, !Task.isCancelled else { return }
                if py.term.inputPrompt != nil {
                    left.removeFirst()
                    py.submitInput(a)
                }
            }
        }
        let out: String = await withCheckedContinuation { c in run(p) { c.resume(returning: $0) } }
        typing.cancel()
        return out
    }

    func cell(_ code: String) async throws -> NotebookCellResult {
        let (t, ws) = try await window()
        let py = try await python(t)
        let r: NotebookCellResult = await withCheckedContinuation { c in
            ws.loadTextFiles(forFile: nil) { files in
                py.runCell(id: "shortcut-" + UUID().uuidString, notebook: "__shortcuts__", code: code, files: files) {
                    c.resume(returning: $0)
                }
            }
        }
        if let e = r.error { throw ShortcutProblem.say(String(e.suffix(1_500))) }
        return r
    }

    // MARK: The local AI: the model of Apple where there is one, or a model downloaded in Settings › AI

    static let apple = "Apple Intelligence"

    func models() -> [String] {
        (LocalAIAvailability.current == .available ? [ShortcutHub.apple] : []) + LocalModel.all.filter(\.isHere).map(\.name)
    }

    func askLocal(_ question: String, model: String?) async throws -> String {
        let wanted = model?.trimmingCharacters(in: .whitespaces) ?? ""
        let apple = LocalAIAvailability.current == .available
        if wanted == ShortcutHub.apple || (wanted.isEmpty && apple) {
            guard apple else { throw ShortcutProblem.say("Apple Intelligence isn't available on this iPad: choose a downloaded model.") }
            return try await askApple(question)
        }
        let found = wanted.isEmpty ? LocalModels.shared.modelForSuggestions
            : LocalModel.all.first { $0.isHere && $0.name.lowercased() == wanted.lowercased() }
        guard let m = found else {
            throw ShortcutProblem.say(wanted.isEmpty ? "There is no local model yet: download one in Settings › AI."
                                                     : "\(wanted) isn't on this iPad: download it in Settings › AI, or choose another model.")
        }
        var answer = ""
        let problem = await LocalModels.shared.reply(m, [LocalModel.Turn(user: true, text: question)]) { answer += $0 }
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if let p = problem { throw ShortcutProblem.say(p) }
        guard !text.isEmpty else { throw ShortcutProblem.say("The local model gave no answer: keep Idle Pro open while it writes.") }
        return text
    }

    private func askApple(_ question: String) async throws -> String {
        let none: [any Tool] = []
        let session = LanguageModelSession(tools: none) {
            "You are the assistant of Idle Pro, a code editor. Answer in the language of the question. Be short and clear."
        }
        do {
            return try await session.respond(to: question).content
        } catch let e as LanguageModelSession.GenerationError {
            throw ShortcutProblem.say(LocalAIRunner.explain(e))
        }
    }

    func chat(_ question: String) async throws {
        _ = try await window()
        guard let ask = askChat else { throw ShortcutProblem.say("The chats aren't available.") }
        ask(question)
    }

    // MarkItDown writes the Markdown file by itself: here we wait for it
    func markdown(_ p: String, _ ws: Workspace) async throws -> String {
        let host = ExtensionHost.shared
        for _ in 0..<20 where !host.isRunning(MarkItDownExtension.id) { try await Task.sleep(nanoseconds: 250_000_000) }
        guard host.isRunning(MarkItDownExtension.id) else {
            throw ShortcutProblem.say("Install the extension MarkItDown first (Extensions view).")
        }
        let stem = (Workspace.displayName(p) as NSString).deletingPathExtension.lowercased()
        let start = Date().addingTimeInterval(-1)
        func ready() -> String? {
            ws.names.first { n in
                guard Workspace.ext(n) == "md", Workspace.displayName(n).lowercased().hasPrefix(stem) else { return false }
                let v = try? ws.absoluteURL(n).resourceValues(forKeys: [.contentModificationDateKey])
                return (v?.contentModificationDate ?? .distantPast) > start
            }
        }
        host.run(command: "markitdown.convert", args: [p])
        for _ in 0..<240 {
            try await Task.sleep(nanoseconds: 500_000_000)
            if let n = ready() {
                try await Task.sleep(nanoseconds: 500_000_000)
                return ws.readText(n)
            }
        }
        throw ShortcutProblem.say("\(p) wasn't converted: OUTPUT › MarkItDown says why.")
    }
}

enum ShortcutProblem: Error, CustomLocalizedStringResourceConvertible {
    case say(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .say(let t): return "\(t)"
        }
    }
}

// MARK: The lists shown by Shortcuts

struct RunnableFiles: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { ShortcutHub.shared.names(.files).filter { Workspace.isRunnable($0) } }
}

struct TextFiles: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { ShortcutHub.shared.names(.files) }
}

struct OtherFiles: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { ShortcutHub.shared.names(.others) + ShortcutHub.shared.names(.files) }
}

struct AppCommands: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { ShortcutHub.shared.names(.commands) }
}

struct FocusNames: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { ShortcutHub.shared.names(.focus) }
}

struct ThemeNames: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { AppBackground.all.map(\.name) }
}

struct FolderNames: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { ["Local"] + Workspace.clonedRepos() }
}

struct ModelNames: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { ShortcutHub.shared.models() }
}

enum GitShortcut: String, AppEnum {
    case sync, pull, push

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Git Action"
    static let caseDisplayRepresentations: [GitShortcut: DisplayRepresentation] = [
        .sync: "Sync", .pull: "Pull", .push: "Push"
    ]
}

// MARK: Running

struct RunFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Run File"
    static let description = IntentDescription("Runs a file of the open folder and gives back what it printed.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: RunnableFiles())
    var file: String

    @Parameter(title: "Answers", description: "What to answer when the program asks something with input(): one answer on each line", default: "", inputOptions: String.IntentInputOptions(capitalizationType: .none, multiline: true, autocorrect: false, smartQuotes: false, smartDashes: false))
    var answers: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$file)") { \.$answers }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (tools, ws) = try await hub.window()
        let p = try hub.existing(file, in: ws)
        let list = answers.isEmpty ? [] : answers.components(separatedBy: "\n")
        return .result(value: try await hub.run(p, answers: list, tools))
    }
}

struct RunPythonIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Python Code"
    static let description = IntentDescription("Runs the Python code of the shortcut and gives back what it printed. It can read the files of the open folder.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Code", inputOptions: String.IntentInputOptions(capitalizationType: .none, multiline: true, autocorrect: false, smartQuotes: false, smartDashes: false))
    var code: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run the Python code \(\.$code)")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let r = try await ShortcutHub.shared.cell(code)
        var out = r.text
        if let v = r.result { out += (out.isEmpty ? "" : "\n") + v }
        return .result(value: out)
    }
}

struct DrawChartIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Charts from Python"
    static let description = IntentDescription("Runs Python code that draws with matplotlib and gives back the charts as pictures.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Code", inputOptions: String.IntentInputOptions(capitalizationType: .none, multiline: true, autocorrect: false, smartQuotes: false, smartDashes: false))
    var code: String

    static var parameterSummary: some ParameterSummary {
        Summary("Get the charts of the Python code \(\.$code)")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let r = try await ShortcutHub.shared.cell(code)
        let pictures = r.images.enumerated().compactMap { i, b in
            Data(base64Encoded: b).map { IntentFile(data: $0, filename: "chart-\(i + 1).png", type: .png) }
        }
        guard !pictures.isEmpty else { throw ShortcutProblem.say("The code drew no chart: use matplotlib, with plt.show() at the end.") }
        return .result(value: pictures)
    }
}

struct TerminalIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Terminal Command"
    static let description = IntentDescription("Runs a command in the terminal of Idle Pro, like pip install or python3 main.py, and gives back what it printed.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Command", inputOptions: String.IntentInputOptions(capitalizationType: .none, autocorrect: false, smartQuotes: false, smartDashes: false))
    var command: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$command) in the terminal")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (tools, _) = try await hub.window()
        if !RemoteSession.shared.isConnected { _ = try await hub.python(tools) }
        let out = try await hub.use("terminal_run", ["command": command])
        return .result(value: out.replacingOccurrences(of: ": send the answer with terminal_run)", with: ")"))
    }
}

struct RunTestsIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Tests"
    static let description = IntentDescription("Runs the Python tests of the open folder and gives back the results.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Only the Failed Ones", default: false)
    var failed: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Run the tests") { \.$failed }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (tools, _) = try await hub.window()
        _ = try await hub.python(tools)
        return .result(value: try await hub.use("tests", ["action": "run", "failed": failed]))
    }
}

// MARK: Files

struct CreateFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Create File"
    static let description = IntentDescription("Creates a text file in the open folder and opens it.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Name", description: "Like main.py or notes/today.md")
    var name: String

    @Parameter(title: "Text", default: "", inputOptions: String.IntentInputOptions(capitalizationType: .none, multiline: true, autocorrect: false, smartQuotes: false, smartDashes: false))
    var text: String

    @Parameter(title: "Replace If It Exists", default: false)
    var replace: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create \(\.$name) with \(\.$text)") { \.$replace }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (tools, ws) = try await hub.window()
        var p = try hub.path(name)
        guard Workspace.isText(p) else { throw ShortcutProblem.say("\(p) isn't a text file: only text files can be created.") }
        if let same = ws.names.first(where: { $0.lowercased() == p.lowercased() }) {
            guard replace else { throw ShortcutProblem.say("\(same) already exists: turn on Replace If It Exists to write over it.") }
            p = same
        }
        ws.agentWrite(p, text)
        tools.openFile?(p, nil)
        return .result(value: p)
    }
}

struct OpenFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Open File"
    static let description = IntentDescription("Opens a file of the open folder: code, a PDF, a picture.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: OtherFiles())
    var file: String

    @Parameter(title: "Line")
    var line: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$file)") { \.$line }
    }

    @MainActor func perform() async throws -> some IntentResult {
        let hub = ShortcutHub.shared
        let (tools, ws) = try await hub.window()
        let p = try hub.existing(file, in: ws, any: true)
        tools.openFile?(p, line.map { max(1, $0) })
        return .result()
    }
}

struct ReadFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Text of File"
    static let description = IntentDescription("Gives back the text of a file of the open folder.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: TextFiles())
    var file: String

    static var parameterSummary: some ParameterSummary {
        Summary("Get the text of \(\.$file)")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (_, ws) = try await hub.window()
        return .result(value: ws.readText(try hub.existing(file, in: ws)))
    }
}

struct AppendIntent: AppIntent {
    static let title: LocalizedStringResource = "Append to File"
    static let description = IntentDescription("Adds text at the end of a file of the open folder. If the file is not there, it is created.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(capitalizationType: .none, multiline: true, autocorrect: false, smartQuotes: false, smartDashes: false))
    var text: String

    @Parameter(title: "File", optionsProvider: TextFiles())
    var file: String

    static var parameterSummary: some ParameterSummary {
        Summary("Append \(\.$text) to \(\.$file)")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (_, ws) = try await hub.window()
        let raw = try hub.path(file)
        let p = (try? hub.existing(raw, in: ws)) ?? raw
        guard Workspace.isText(p) else { throw ShortcutProblem.say("\(p) isn't a text file.") }
        let before = ws.names.contains(p) ? ws.readText(p) : ""
        ws.agentWrite(p, before + (before.isEmpty || before.hasSuffix("\n") ? "" : "\n") + text + "\n")
        return .result(value: p)
    }
}

struct OpenPathIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Open File"
    static let description = IntentDescription("Gives back the path of the file open in the editor.")
    static let openAppWhenRun: Bool = true

    static var parameterSummary: some ParameterSummary {
        Summary("Get the file open in Idle Pro")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let (_, ws) = try await ShortcutHub.shared.window()
        guard let p = ws.activeName else { throw ShortcutProblem.say("No file is open.") }
        return .result(value: p)
    }
}

struct ListFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "List Files"
    static let description = IntentDescription("Gives back the files of the open folder.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Ending With", description: "Like .py: empty for all the files")
    var ending: String?

    static var parameterSummary: some ParameterSummary {
        Summary("List the files of the folder") { \.$ending }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        let (_, ws) = try await ShortcutHub.shared.window()
        let end = (ending ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return .result(value: (ws.names + ws.documents).filter { end.isEmpty || $0.lowercased().hasSuffix(end) }.sorted())
    }
}

struct SearchIntent: AppIntent {
    static let title: LocalizedStringResource = "Search in Files"
    static let description = IntentDescription("Finds text in the files of the open folder: every result has file, line and text.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Text")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Search \(\.$text) in the files")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        let out = try await ShortcutHub.shared.use("search_files", ["query": text])
        return .result(value: out == "No matches." ? [] : out.components(separatedBy: "\n"))
    }
}

struct ExportFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Get File"
    static let description = IntentDescription("Gives a file of the open folder to the shortcut, to share it, save it or send it.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: OtherFiles())
    var file: String

    static var parameterSummary: some ParameterSummary {
        Summary("Get the file \(\.$file)")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let hub = ShortcutHub.shared
        let (_, ws) = try await hub.window()
        let p = try hub.existing(file, in: ws, any: true)
        ws.flush(sync: true)
        let u = ws.absoluteURL(p)
        let data = await Task.detached { Workspace.coordReadData(u) }.value
        guard let d = data else { throw ShortcutProblem.say("\(p) can't be read.") }
        return .result(value: IntentFile(data: d, filename: Workspace.displayName(p), type: UTType(filenameExtension: Workspace.ext(p))))
    }
}

struct ImportFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Add File to Folder"
    static let description = IntentDescription("Copies a file of the shortcut into the open folder and gives back its name. A file with the same name is kept.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File")
    var file: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$file) to the folder")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let (_, ws) = try await ShortcutHub.shared.window()
        let name = file.filename.replacingOccurrences(of: "/", with: "-")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent(name.isEmpty ? "file" : name)
        try file.data.write(to: u)
        guard let p = ws.importShared(u) else { throw ShortcutProblem.say("\(name) couldn't be copied.") }
        return .result(value: p)
    }
}

struct CreateFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Folder"
    static let description = IntentDescription("Creates a folder inside the open folder.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Name")
    var name: String

    static var parameterSummary: some ParameterSummary {
        Summary("Create the folder \(\.$name)")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let p = try hub.path(name)
        _ = try await hub.use("create_folder", ["path": p])
        return .result(value: p)
    }
}

struct RenameIntent: AppIntent {
    static let title: LocalizedStringResource = "Rename or Move File"
    static let description = IntentDescription("Changes the name of a file, or moves it to another folder of the open folder.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: OtherFiles())
    var file: String

    @Parameter(title: "New Name", description: "Like test.py, or old/test.py to move it")
    var name: String

    static var parameterSummary: some ParameterSummary {
        Summary("Rename \(\.$file) to \(\.$name)")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (_, ws) = try await hub.window()
        let p = try hub.existing(file, in: ws, any: true)
        let to = try hub.path(name)
        _ = try await hub.use("rename_file", ["path": p, "new_path": to])
        return .result(value: to)
    }
}

struct DeleteIntent: AppIntent {
    static let title: LocalizedStringResource = "Move File to Trash"
    static let description = IntentDescription("Moves a file of the open folder to the Trash of Idle Pro. A notice lets you undo it.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: OtherFiles())
    var file: String

    static var parameterSummary: some ParameterSummary {
        Summary("Move \(\.$file) to the Trash")
    }

    @MainActor func perform() async throws -> some IntentResult {
        let hub = ShortcutHub.shared
        let (_, ws) = try await hub.window()
        let p = try hub.existing(file, in: ws, any: true)
        guard ws.trashItem(p) else { throw ShortcutProblem.say("\(p) couldn't be moved to the Trash.") }
        return .result()
    }
}

struct MarkdownIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert to Markdown"
    static let description = IntentDescription("Converts a PDF, Word, PowerPoint, Excel or other file of the open folder and gives back the Markdown. It needs the extension MarkItDown.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: OtherFiles())
    var file: String

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$file) to Markdown")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (tools, ws) = try await hub.window()
        let p = try hub.existing(file, in: ws, any: true)
        _ = try await hub.python(tools)
        return .result(value: try await hub.markdown(p, ws))
    }
}

struct OpenFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Folder"
    static let description = IntentDescription("Opens the Local folder or a repository already cloned on this iPad.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Folder", optionsProvider: FolderNames())
    var folder: String

    static var parameterSummary: some ParameterSummary {
        Summary("Open the folder \(\.$folder)")
    }

    @MainActor func perform() async throws -> some IntentResult {
        let (_, ws) = try await ShortcutHub.shared.window()
        guard !RemoteSession.shared.isConnected else { throw ShortcutProblem.say("A remote folder is open: close it first.") }
        let wanted = folder.trimmingCharacters(in: .whitespaces).lowercased()
        if wanted == "local" {
            ws.useLocal()
        } else if let r = Workspace.clonedRepos().first(where: { $0.lowercased() == wanted }) {
            ws.openRepoFolder(r)
        } else {
            throw ShortcutProblem.say("There is no folder \(folder) in Idle Pro.")
        }
        return .result()
    }
}

// MARK: AI

struct AskLocalAIIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Local AI"
    static let description = IntentDescription("Asks a model that works on this iPad, without internet, and gives back the answer.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Question", inputOptions: String.IntentInputOptions(multiline: true))
    var question: String

    @Parameter(title: "File", description: "A file for the model to read", optionsProvider: TextFiles())
    var file: String?

    @Parameter(title: "Model", description: "Empty: the one Idle Pro would choose", optionsProvider: ModelNames())
    var model: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Ask the local AI \(\.$question)") {
            \.$file
            \.$model
        }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let hub = ShortcutHub.shared
        let (_, ws) = try await hub.window()
        var text = question
        if let f = file, !f.isEmpty {
            let p = try hub.existing(f, in: ws)
            text += "\n\n\(p):\n```\n" + String(ws.readText(p).prefix(6_000)) + "\n```"
        }
        let answer = try await hub.askLocal(text, model: model)
        return .result(value: answer, dialog: "\(answer)")
    }
}

struct AskChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask in Chat"
    static let description = IntentDescription("Sends a question to the AI chosen in the chat of Idle Pro. The answer stays in the chat.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Question", inputOptions: String.IntentInputOptions(multiline: true))
    var question: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask \(\.$question) in the chat")
    }

    @MainActor func perform() async throws -> some IntentResult {
        try await ShortcutHub.shared.chat(question)
        return .result()
    }
}

// MARK: Git

struct GitCommitIntent: AppIntent {
    static let title: LocalizedStringResource = "Commit Changes"
    static let description = IntentDescription("Saves the changes of the open repository with a message. They stay on this iPad until you sync.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Message")
    var message: String

    static var parameterSummary: some ParameterSummary {
        Summary("Commit the changes with \(\.$message)")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        return .result(value: try await ShortcutHub.shared.use("git", ["action": "commit", "message": message]))
    }
}

struct GitSyncIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync with GitHub"
    static let description = IntentDescription("Receives and sends the commits of the open repository.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Action", default: .sync)
    var action: GitShortcut

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$action) the repository")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        return .result(value: try await ShortcutHub.shared.use("git", ["action": action.rawValue]))
    }
}

struct GitStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Git Status"
    static let description = IntentDescription("Gives back the branch, the changed files and the commits to send of the open repository.")
    static let openAppWhenRun: Bool = true

    static var parameterSummary: some ParameterSummary {
        Summary("Get the Git status")
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        return .result(value: try await ShortcutHub.shared.use("git", ["action": "status"]))
    }
}

// MARK: The app

struct CommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Command"
    static let description = IntentDescription("Runs any command of the Command Palette of Idle Pro.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Command", optionsProvider: AppCommands())
    var command: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run the command \(\.$command)")
    }

    @MainActor func perform() async throws -> some IntentResult {
        let hub = ShortcutHub.shared
        let (tools, _) = try await hub.window()
        for _ in 0..<20 where (tools.commands?() ?? []).isEmpty { try await Task.sleep(nanoseconds: 250_000_000) }
        // only that command: a similar one could do something else
        guard let c = (tools.commands?() ?? []).first(where: { $0.title.lowercased() == command.lowercased() }) else {
            throw ShortcutProblem.say("There is no command \(command) now.")
        }
        c.action()
        return .result()
    }
}

struct OpenPageIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Web Page"
    static let description = IntentDescription("Opens a page in the browser of Idle Pro.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Address")
    var address: URL

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$address) in Idle Pro")
    }

    @MainActor func perform() async throws -> some IntentResult {
        let (tools, _) = try await ShortcutHub.shared.window()
        guard ["http", "https"].contains(address.scheme?.lowercased() ?? ""), let show = tools.openBrowser else {
            throw ShortcutProblem.say("Only web pages can be opened (http or https).")
        }
        show(address)
        return .result()
    }
}

struct FocusOnIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn On Focus"
    static let description = IntentDescription("Turns on a Focus of Idle Pro.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Focus", optionsProvider: FocusNames())
    var focus: String

    static var parameterSummary: some ParameterSummary {
        Summary("Turn on the Focus \(\.$focus)")
    }

    @MainActor func perform() async throws -> some IntentResult {
        _ = try await ShortcutHub.shared.use("focus", ["action": "on", "name": focus])
        return .result()
    }
}

struct FocusOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn Off Focus"
    static let description = IntentDescription("Turns off the Focus of Idle Pro: everything goes back as it was.")
    static let openAppWhenRun: Bool = true

    static var parameterSummary: some ParameterSummary {
        Summary("Turn off the Focus of Idle Pro")
    }

    @MainActor func perform() async throws -> some IntentResult {
        _ = try await ShortcutHub.shared.use("focus", ["action": "off"])
        return .result()
    }
}

struct ThemeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Theme"
    static let description = IntentDescription("Changes the theme of Idle Pro.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Theme", optionsProvider: ThemeNames())
    var theme: String

    static var parameterSummary: some ParameterSummary {
        Summary("Set the theme \(\.$theme)")
    }

    @MainActor func perform() async throws -> some IntentResult {
        _ = try await ShortcutHub.shared.use("theme", ["action": "apply", "name": theme])
        return .result()
    }
}

// Ready to use, in the Idle Pro section of Shortcuts, in Spotlight and with Siri (10 is the most the system takes)
struct IdleShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RunFileIntent(),
                    phrases: ["Run a file in \(.applicationName)", "Run a program with \(.applicationName)"],
                    shortTitle: "Run File", systemImageName: "play.fill")
        AppShortcut(intent: RunPythonIntent(),
                    phrases: ["Run Python with \(.applicationName)"],
                    shortTitle: "Run Python Code", systemImageName: "chevron.left.forwardslash.chevron.right")
        AppShortcut(intent: OpenFileIntent(),
                    phrases: ["Open a file in \(.applicationName)"],
                    shortTitle: "Open File", systemImageName: "doc.text")
        AppShortcut(intent: CreateFileIntent(),
                    phrases: ["Create a file in \(.applicationName)", "New file in \(.applicationName)"],
                    shortTitle: "Create File", systemImageName: "doc.badge.plus")
        AppShortcut(intent: AskLocalAIIntent(),
                    phrases: ["Ask \(.applicationName)", "Ask the local AI of \(.applicationName)"],
                    shortTitle: "Ask Local AI", systemImageName: "sparkles")
        AppShortcut(intent: SearchIntent(),
                    phrases: ["Search in \(.applicationName)"],
                    shortTitle: "Search in Files", systemImageName: "magnifyingglass")
        AppShortcut(intent: MarkdownIntent(),
                    phrases: ["Convert a file with \(.applicationName)"],
                    shortTitle: "Convert to Markdown", systemImageName: "arrow.down.doc")
        AppShortcut(intent: RunTestsIntent(),
                    phrases: ["Run the tests in \(.applicationName)"],
                    shortTitle: "Run Tests", systemImageName: "checkmark.seal")
        AppShortcut(intent: GitSyncIntent(),
                    phrases: ["Sync \(.applicationName)"],
                    shortTitle: "Sync with GitHub", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: FocusOnIntent(),
                    phrases: ["Turn on a Focus in \(.applicationName)"],
                    shortTitle: "Turn On Focus", systemImageName: "moon.fill")
    }
}
