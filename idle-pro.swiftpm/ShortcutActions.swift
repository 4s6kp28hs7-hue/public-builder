import AppIntents
import Foundation
import FoundationModels

// MARK: - Shortcuts and Siri (App Intents): the actions of Idle Pro in the Shortcuts app.
// Prototype (phase E): the first question is whether they appear when the app is installed from an IPA.
// The system reads titles, parameters and phrases from the code while it is compiled (Metadata.appintents inside the
// app): they must be written as plain text here, not computed.

// What a shortcut works on: the window that is open (set by ContentView, like the Claude connector)
@MainActor
final class ShortcutHub {
    static let shared = ShortcutHub()
    private init() {}

    private weak var tools: AgentTools?
    private static let filesKey = "shortcuts.files"

    func attach(_ t: AgentTools) {
        tools = t
        remember()
    }

    // The names for the list of files: Shortcuts also asks for them when Idle Pro has no window
    private func remember() {
        guard let ws = tools?.ws else { return }
        UserDefaults.standard.set(Array(ws.names.prefix(500)), forKey: ShortcutHub.filesKey)
    }

    func files() -> [String] {
        remember()
        return UserDefaults.standard.stringArray(forKey: ShortcutHub.filesKey) ?? []
    }

    // The app may have just been opened by the shortcut: the window needs a moment
    func window() async throws -> (tools: AgentTools, ws: Workspace) {
        for _ in 0..<80 {
            if let t = tools, let w = t.ws { return (t, w) }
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

    func existing(_ raw: String, in ws: Workspace) throws -> String {
        let p = try path(raw)
        if ws.names.contains(p) { return p }
        if let same = ws.names.first(where: { $0.lowercased() == p.lowercased() }) { return same }
        throw ShortcutProblem.say("There is no file \(p) in \(ws.folderTitle).")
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

// The lists of files shown by Shortcuts
struct RunnableFiles: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] {
        ShortcutHub.shared.files().filter { Workspace.isRunnable($0) }
    }
}

struct AllFiles: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { ShortcutHub.shared.files() }
}

// MARK: The actions

struct RunFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Run File"
    static let description = IntentDescription("Runs a file of the open folder and gives back what it printed.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: RunnableFiles())
    var file: String

    static var parameterSummary: some ParameterSummary { Summary("Run \(\.$file)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (tools, ws) = try await hub.window()
        let p = try hub.existing(file, in: ws)
        guard let run = tools.runFile else { throw ShortcutProblem.say("Running isn't available.") }
        if !RemoteSession.shared.isConnected { _ = try await hub.python(tools) }
        let out: String = await withCheckedContinuation { c in run(p) { c.resume(returning: $0) } }
        return .result(value: out)
    }
}

struct RunPythonIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Python Code"
    static let description = IntentDescription("Runs the Python code of the shortcut and gives back what it printed. It can read the files of the open folder.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Code", inputOptions: String.IntentInputOptions(capitalizationType: .none, multiline: true, autocorrect: false, smartQuotes: false, smartDashes: false))
    var code: String

    static var parameterSummary: some ParameterSummary { Summary("Run the Python code \(\.$code)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (tools, ws) = try await hub.window()
        let py = try await hub.python(tools)
        let source = code
        let r: NotebookCellResult = await withCheckedContinuation { c in
            ws.loadTextFiles(forFile: nil) { files in
                py.runCell(id: "shortcut-" + UUID().uuidString, notebook: "__shortcuts__", code: source, files: files) {
                    c.resume(returning: $0)
                }
            }
        }
        if let e = r.error { throw ShortcutProblem.say(String(e.suffix(1_500))) }
        var out = r.text
        if let v = r.result { out += (out.isEmpty ? "" : "\n") + v }
        return .result(value: out)
    }
}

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
    static let description = IntentDescription("Opens a file of the open folder in the editor.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: AllFiles())
    var file: String

    @Parameter(title: "Line")
    var line: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$file)") { \.$line }
    }

    @MainActor func perform() async throws -> some IntentResult {
        let hub = ShortcutHub.shared
        let (tools, ws) = try await hub.window()
        let p = try hub.existing(file, in: ws)
        tools.openFile?(p, line.map { max(1, $0) })
        return .result()
    }
}

struct ReadFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Text of File"
    static let description = IntentDescription("Gives back the text of a file of the open folder.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "File", optionsProvider: AllFiles())
    var file: String

    static var parameterSummary: some ParameterSummary { Summary("Get the text of \(\.$file)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let hub = ShortcutHub.shared
        let (_, ws) = try await hub.window()
        return .result(value: ws.readText(try hub.existing(file, in: ws)))
    }
}

// The only one that doesn't open the app
struct AskLocalAIIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Local AI"
    static let description = IntentDescription("Asks Apple's on-device model, without internet, and gives back the answer. It doesn't see your files.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Question", inputOptions: String.IntentInputOptions(multiline: true))
    var question: String

    static var parameterSummary: some ParameterSummary { Summary("Ask the local AI \(\.$question)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard case .available = SystemLanguageModel.default.availability else {
            throw ShortcutProblem.say("The local model isn't available: turn on Apple Intelligence in the Settings of the iPad.")
        }
        let none: [any Tool] = []
        let session = LanguageModelSession(tools: none) {
            "You are the assistant of Idle Pro, a code editor. Answer in the language of the question. Be short and clear."
        }
        do {
            let answer = try await session.respond(to: question).content
            return .result(value: answer, dialog: "\(answer)")
        } catch let e as LanguageModelSession.GenerationError {
            throw ShortcutProblem.say(LocalAIRunner.explain(e))
        }
    }
}

// Ready to use, in the Idle Pro section of Shortcuts, in Spotlight and with Siri
struct IdleShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RunFileIntent(),
                    phrases: ["Run a file in \(.applicationName)", "Run a program with \(.applicationName)"],
                    shortTitle: "Run File", systemImageName: "play.fill")
        AppShortcut(intent: OpenFileIntent(),
                    phrases: ["Open a file in \(.applicationName)"],
                    shortTitle: "Open File", systemImageName: "doc.text")
        AppShortcut(intent: CreateFileIntent(),
                    phrases: ["Create a file in \(.applicationName)", "New file in \(.applicationName)"],
                    shortTitle: "Create File", systemImageName: "doc.badge.plus")
        AppShortcut(intent: AskLocalAIIntent(),
                    phrases: ["Ask \(.applicationName)", "Ask the local AI of \(.applicationName)"],
                    shortTitle: "Ask Local AI", systemImageName: "sparkles")
    }
}
