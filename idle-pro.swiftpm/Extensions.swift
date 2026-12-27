import SwiftUI
import Combine
import AudioToolbox
import AVFoundation

// MARK: - Extensions (like VS Code's, written in JavaScript)
// An extension is a JavaScript file with a few header lines (// @name, // @id, // @permission…) and a function
// activate(idle). It runs in its own Web Worker of a hidden web view (ExtensionEngine, ExtensionAPI) and talks to
// the app through the "idle" object: events (a program finished, a file saved, the text changed), the editor, the
// status bar, commands for the Command Palette, messages, sounds, haptics, timers. The Marketplace has ready-made
// ones (included in the app); your own live in the folder (extensions/*.js) and run only once you trust the folder.
// An extension sees only the open folder, and the network only for the domains of its permissions.

extension Notification.Name {
    // userInfo: file, success (Bool), error (String), line (Int)
    static let programFinished = Notification.Name("idle.programFinished")
    // userInfo: files ([String])
    static let workspaceSaved = Notification.Name("idle.workspaceSaved")
    // files written without the editor (Python, the AI's write_file on a closed file, Git): only for the auto reload
    static let workspaceFilesWritten = Notification.Name("idle.workspaceFilesWritten")
}

struct InlineNote: Equatable {
    let text: String
    let color: UInt32
    var icon: String? = nil          // an image of the Assets drawn before the text (Claude's logo)
}

struct ExtensionManifest: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let author: String
    let version: String
    let icon: String            // an SF Symbol
    let color: UInt32
    let source: String
    var settings: [ExtSetting] = []
    // "network:api.github.com", "network:*", "files.write"… (// @permission lines)
    var permissions: [String] = []
    // // @made-by Claude · // @edited-by ChatGPT, Gemini (written by Idle Pro: ExtMakers)
    var madeBy: AIAgent? = nil
    var editedBy: [AIAgent] = []

    // reads the header: // @name …, // @id …, // @description …, // @setting …
    static func parse(_ source: String, fallbackID: String) -> ExtensionManifest {
        var f: [String: String] = [:]
        var settings: [ExtSetting] = []
        var permissions: [String] = []
        for line in source.components(separatedBy: "\n").prefix(60) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("// @") else { continue }
            let body = t.dropFirst(4)
            guard let sp = body.firstIndex(of: " ") else { continue }
            let key = String(body[..<sp])
            let value = body[sp...].trimmingCharacters(in: .whitespaces)
            if key == "setting" {
                if let s = ExtSetting.parse(value) { settings.append(s) }
            } else if key == "permission" {
                // // @permission network api.github.com, *.example.org  ·  // @permission files.write
                let parts = value.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
                guard let kind = parts.first?.lowercased() else { continue }
                if kind == "network" {
                    for d in parts.dropFirst() {
                        let p = "network:" + d.lowercased()
                        if !permissions.contains(p) { permissions.append(p) }
                    }
                } else if !permissions.contains(kind) {
                    permissions.append(kind)
                }
            } else {
                f[key] = value
            }
        }
        return ExtensionManifest(id: f["id"] ?? fallbackID, name: f["name"] ?? fallbackID,
                                 description: f["description"] ?? "", author: f["author"] ?? "You",
                                 version: f["version"] ?? "0.0.1", icon: f["icon"] ?? "puzzlepiece.extension",
                                 color: UInt32(f["color"].flatMap { Hex.parse($0) } ?? 0x0078D4), source: source,
                                 settings: settings, permissions: permissions,
                                 madeBy: f["made-by"].flatMap(AIAgent.named),
                                 editedBy: (f["edited-by"] ?? "").components(separatedBy: ",").compactMap(AIAgent.named))
    }
}

// A setting of an extension (shown on its page, read with idle.config.get):
// // @setting sound choice:error,ding,alert = error | The sound played on errors
// types: bool, number, text, choice:a,b,c
struct ExtSetting: Hashable, Identifiable {
    enum Kind: Hashable { case bool, number, text, choice([String]) }
    let key: String
    let kind: Kind
    let defaultValue: String
    let title: String
    var id: String { key }

    static func parse(_ s: String) -> ExtSetting? {
        var main = s
        var title = ""
        if let bar = s.firstIndex(of: "|") {
            main = String(s[..<bar])
            title = s[s.index(after: bar)...].trimmingCharacters(in: .whitespaces)
        }
        var def = ""
        if let eq = main.firstIndex(of: "=") {
            def = main[main.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            main = String(main[..<eq])
        }
        let parts = main.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { return nil }
        let type = parts[1]
        let kind: Kind
        if type == "bool" { kind = .bool }
        else if type == "number" { kind = .number }
        else if type.hasPrefix("choice:") { kind = .choice(type.dropFirst(7).split(separator: ",").map(String.init)) }
        else { kind = .text }
        return ExtSetting(key: parts[0], kind: kind, defaultValue: def, title: title.isEmpty ? parts[0] : title)
    }
}

struct ExtStatusItem: Identifiable, Equatable {
    let id: String
    var text: String
    var tooltip: String
    var command: String?
}

struct ExtCommand: Identifiable, Equatable {
    let id: String
    let title: String
    let ext: String
}

// idle.window.showInputBox: a line of text to type
final class ExtInput: Identifiable {
    let id = UUID()
    let prompt: String
    let value: String
    let secret: Bool          // idle.secrets.ask: a key or a token, typed only by the user (never by the AI)
    let onDone: (String?) -> Void
    init(prompt: String, value: String, secret: Bool = false, onDone: @escaping (String?) -> Void) {
        self.prompt = prompt
        self.value = value
        self.secret = secret
        self.onDone = onDone
    }
}

final class ExtQuickPick: Identifiable {
    let id = UUID()
    let placeholder: String
    let items: [String]
    let onPick: (Int?) -> Void
    init(placeholder: String, items: [String], onPick: @escaping (Int?) -> Void) {
        self.placeholder = placeholder
        self.items = items
        self.onPick = onPick
    }
}

// an answer that makes the Promise of the extension fail (with this message)
struct ExtFail {
    let message: String
}

struct ExtError: Identifiable, Equatable {
    let id = UUID()
    let ext: String
    let time: Date
    let text: String
    let line: Int
    let stack: String
}

final class ExtensionHost: ObservableObject {
    static let shared = ExtensionHost()

    @Published private(set) var installedIDs: [String] = []          // from the Marketplace
    @Published private(set) var disabled: Set<String> = []
    @Published private(set) var local: [ExtensionManifest] = []      // extensions/*.js of the folder
    @Published private(set) var statusItems: [ExtStatusItem] = []
    @Published private(set) var commands: [ExtCommand] = []
    @Published private(set) var notes: [String: [Int: InlineNote]] = [:]
    @Published var quickPick: ExtQuickPick?
    @Published private(set) var confetti = 0
    // effects of idle.window.effect: sparks at the cursor, a shake of the window
    @Published private(set) var shake = 0
    // idle.window.showPet: a small animal walking over the status bar
    @Published private(set) var pet: String?
    @Published private(set) var petName = ""
    @Published private(set) var petBubble: String?
    @Published private(set) var petJump = 0
    @Published private(set) var petMoodTick = 0
    private(set) var petMood = ""
    // the last time you typed or ran something (a sleeping pet wakes up)
    private(set) var lastActivity = Date()
    @Published var inputBox: ExtInput?
    @Published private(set) var configVersion = 0
    // the errors of every extension (last 30), with the line: shown on its page and read by the AI
    @Published private(set) var errors: [String: [ExtError]] = [:]
    // Workspace Trust: the extensions of the open folder wait for the user's yes
    @Published var trustPrompt: [ExtensionManifest]?
    @Published var newExtensionOpen = false            // the window of "Write your own extension…"
    @Published private(set) var permissionsVersion = 0
    // what the extensions add to the interface (ExtensionUI.swift)
    @Published private(set) var views: [ExtView] = []
    @Published private(set) var buttons: [ExtButton] = []
    @Published private(set) var menuEntries: [ExtMenuEntry] = []
    @Published private(set) var trees: [String: [ExtTreeItem]] = [:]
    @Published private(set) var outputs: [String: [ExtOutputLine]] = [:]      // OUTPUT channel → lines
    @Published private(set) var outputNames: [String] = []
    @Published var activeSide = ""                 // the view of an extension in the side bar
    @Published var activePanel = ""                // the view of an extension in the bottom panel
    @Published var activeOutput: String?           // the OUTPUT channel shown (nil: Python)
    @Published private(set) var revealTick = 0     // ContentView shows `revealTarget`
    private(set) var revealTarget = ""             // "sidebar", "panel" or "output"
    @Published private var toggledTree: Set<String> = []
    @Published private(set) var treeSelection: [String: String] = [:]
    var webPanels: [String: ExtWebPanel] = [:]
    // idle.languages (ExtensionLanguages.swift)
    var providerList: [ExtProvider] = []
    var provideCounter = 0
    var provideWaiting: [Int: (Any?) -> Void] = [:]
    @Published var diagnostics: [String: [String: [ExtDiagnostic]]] = [:]   // ext:collection → file → problems
    @Published var hover: ExtHover?
    private var decorations: [String: [String: [Int: InlineNote]]] = [:]   // extension → file → line → note
    private var petBubbleWork: DispatchWorkItem?

    weak var ws: Workspace? { didSet { watchWorkspace() } }
    weak var editor: EditorController? { didSet { watchEditor() } }
    // phase 5.1 (ExtensionMore.swift): overlays, events of the editor and of the app
    @Published var overlays: [ExtOverlay] = []
    @Published var statusBarColor: UInt32?          // idle.window.setStatusBarColor (the last extension that set it)
    var statusBarColorExt: String?
    var overlayWork: [String: DispatchWorkItem] = [:]
    var openSnapshot: [String] = []
    var editorSubs: [AnyCancellable] = []
    var workspaceSubs: [AnyCancellable] = []
    var appSubs: [AnyCancellable] = []
    var selectionWork: DispatchWorkItem?
    // build B (ExtensionEditorMore.swift): symbols and CodeLens of the providers, ranges tinted
    @Published var extSymbols: [String: [OutlineSymbol]] = [:]          // file → symbols (Outline, Go to Symbol)
    @Published var lenses: [String: [Int: [ExtLens]]] = [:]             // file → line → links
    @Published var highlights: [String: [String: [ExtHighlight]]] = [:] // extension → file → ranges
    var documentWork: DispatchWorkItem?
    var documentGeneration = 0
    var log: ((String, OutLine.Kind) -> Void)?
    var openFile: ((String, Int?) -> Void)?
    weak var py: PythonRunner? { didSet { watchPython() } }
    weak var tests: TestStore? { didSet { watchTests() } }     // idle.tests (TestingMore.swift)
    var testsSub: AnyCancellable?

    let engine = ExtensionEngine()
    private(set) var running: [String: RunInfo] = [:]                       // extension → its worker
    private(set) var subscribers: [String: Set<String>] = [:]               // event → extensions
    private var commandOwner: [String: String] = [:]                   // command → extension
    private var changeWork: DispatchWorkItem?
    private var petOwner = ""
    private var lastActive: String?
    private var dismissedTrust: Set<String> = []                       // "Not Now" in this session
    private var localGeneration = 0
    private let speech = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private let installedKey = "ext.installed.v1"
    private let disabledKey = "ext.disabled.v1"
    private let trustedKey = "ext.trustedFolders.v1"

    struct RunInfo {
        let name: String
        var sync: Bool? = nil                                           // the synchronous channel works
        var ready = false
        let started = Date()
    }

    private init() {
        LaunchGuard.mark("extensions (loading)")
        installedIDs = UserDefaults.standard.stringArray(forKey: installedKey) ?? []
        disabled = Set(UserDefaults.standard.stringArray(forKey: disabledKey) ?? [])
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(programFinished(_:)), name: .programFinished, object: nil)
        nc.addObserver(self, selector: #selector(saved(_:)), name: .workspaceSaved, object: nil)
        nc.addObserver(self, selector: #selector(textChanged(_:)), name: .workspaceTextChanged, object: nil)
        nc.addObserver(self, selector: #selector(written(_:)), name: .workspaceFilesWritten, object: nil)
        // in order, on the main thread; only what has to wait (reading a file) answers later
        engine.onMessage = { [weak self] ext, kind, body in self?.received(ext, kind, body) }
        engine.onMessageLater = { [weak self] ext, kind, body in await self?.receivedLater(ext, kind, body) }
        engine.onRestart = { [weak self] in self?.restartAfterCrash() }
        watchApp()
    }

    // MARK: Install, enable, reload

    var installed: [ExtensionManifest] {
        installedIDs.compactMap { id in ExtensionGallery.byID[id] } + local
    }

    // the manifest of an extension by its id
    func manifest(_ id: String) -> ExtensionManifest? {
        ExtensionGallery.byID[id] ?? local.first { $0.id == id }
    }

    enum Kind { case gallery, workspace }
    func kind(of id: String) -> Kind {
        ExtensionGallery.byID[id] != nil && !local.contains(where: { $0.id == id }) ? .gallery : .workspace
    }

    func isInstalled(_ id: String) -> Bool { installedIDs.contains(id) || local.contains { $0.id == id } }
    func isEnabled(_ id: String) -> Bool { isInstalled(id) && !disabled.contains(id) }
    func isRunning(_ id: String) -> Bool { running[id] != nil }

    func install(_ m: ExtensionManifest) {
        guard !installedIDs.contains(m.id) else { return }
        installedIDs.append(m.id)
        UserDefaults.standard.set(installedIDs, forKey: installedKey)
        prepareFilesFolders()
        activate(m)
    }

    func uninstall(_ id: String) {
        deactivate(id)
        deleteSecrets(id)          // uninstalling removes its data too
        installedIDs.removeAll { $0 == id }
        UserDefaults.standard.set(installedIDs, forKey: installedKey)
    }

    func setEnabled(_ id: String, _ on: Bool) {
        if on { disabled.remove(id) } else { disabled.insert(id) }
        UserDefaults.standard.set(Array(disabled), forKey: disabledKey)
        if on, let m = installed.first(where: { $0.id == id }) { activate(m) } else { deactivate(id) }
    }

    // Starts every enabled extension; the ones in the folder's extensions/ directory only if the folder is trusted
    func startAll() {
        for id in Array(running.keys) { deactivate(id) }
        for m in installedIDs.compactMap({ ExtensionGallery.byID[$0] }) where !disabled.contains(m.id) { activate(m) }
        prepareFilesFolders()
        localKey = currentLocalKey()
        lastNames = nil
        filesChanged()
        loadLocal { [weak self] found in
            guard let self = self else { return }
            self.local = found
            self.startLocal()
        }
    }

    // idle.workspace.onDidChangeFiles: files created and deleted (by the user, the AI, Python or an extension)
    private var lastNames: Set<String>?
    private var lastRoot = ""

    private func filesChanged() {
        guard let ws = ws else { return }
        let now = Set(ws.names + ws.documents)
        defer { lastNames = now; lastRoot = ws.rootPath }
        guard let before = lastNames, lastRoot == ws.rootPath else { return }
        let created = now.subtracting(before).sorted(), deleted = before.subtracting(now).sorted()
        guard !created.isEmpty || !deleted.isEmpty else { return }
        emit("files", ["created": Array(created.prefix(500)), "deleted": Array(deleted.prefix(500)), "changed": [String]()], full: true)
    }

    // another folder, or extensions/*.js added or removed: only the extensions of the folder start again
    private var localKey = ""
    func folderChanged() {
        SkillStore.reload()          // .claude/skills of the folder
        filesChanged()
        guard ws != nil, LaunchOptions.current.extensions else { return }
        let key = currentLocalKey()
        guard key != localKey else { return }
        localKey = key
        for m in local { deactivate(m.id) }
        trustPrompt = nil
        loadLocal { [weak self] found in
            guard let self = self else { return }
            self.local = found
            self.startLocal()
        }
    }

    private func currentLocalKey() -> String {
        trustKey + "|" + (ws?.names ?? []).filter { $0.hasPrefix("extensions/") && Workspace.ext($0) == "js" }.sorted().joined(separator: ",")
    }

    private func startLocal() {
        let mine = local.filter { !disabled.contains($0.id) }
        guard !mine.isEmpty else { trustPrompt = nil; return }
        if folderTrusted {
            for m in mine { activate(m) }
        } else if !dismissedTrust.contains(trustKey) {
            trustPrompt = mine
        }
    }

    // reads extensions/*.js of the folder away from the interface (a file still in iCloud never blocks the app)
    private func loadLocal(_ done: @escaping ([ExtensionManifest]) -> Void) {
        guard let ws = ws else { done([]); return }
        localGeneration += 1
        let gen = localGeneration
        let paths = ws.names.filter { $0.hasPrefix("extensions/") && Workspace.ext($0) == "js" }.sorted()
        var open: [String: String] = [:]
        for p in paths { if let t = ws.cachedText(p) { open[p] = t } }
        let urls = paths.map { ($0, ws.absoluteURL($0)) }
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [ExtensionManifest] = []
            var where_: [String: String] = [:]
            for (p, u) in urls {
                guard let text = open[p] ?? Workspace.coordRead(u) else { continue }
                let m = ExtensionManifest.parse(text, fallbackID: "local." + Workspace.displayName(p))
                out.append(m)
                where_[m.id] = p
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.localGeneration == gen else { return }
                self.localPaths = where_
                done(out)
            }
        }
    }

    // "Developer: Reload Extensions" (after editing your own)
    func reload() {
        startAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self else { return }
            var text = "Extensions reloaded: \(self.running.count) active."
            if self.trustPrompt != nil { text += " The extensions of this folder wait for your OK." }
            self.notify(text)
        }
    }

    // MARK: Auto reload: an extension of the folder starts again by itself when its file changes
    //
    // The editor saves ~0.6 s after every change, so the restart waits until nothing changed for a moment.
    // Only that extension restarts (the others and the app go on); a new id or a new file reads the folder again.

    private(set) var localPaths: [String: String] = [:]                 // id of a local extension → extensions/x.js
    private var hotPending = Set<String>()
    private var hotWork: DispatchWorkItem?
    static let autoReloadKey = "ext.autoReload"

    var autoReload: Bool {
        get { UserDefaults.standard.object(forKey: ExtensionHost.autoReloadKey) as? Bool ?? true }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: ExtensionHost.autoReloadKey)
        }
    }

    // the files of a menu item: "PDF", ".pdf" → "pdf"
    static func fileKinds(_ list: [Any]?) -> [String] {
        (list ?? []).prefix(60).compactMap { x in
            guard let t = (x as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), !t.isEmpty else { return nil }
            return t.hasPrefix(".") ? String(t.dropFirst()) : t
        }
    }

    // the path of a local extension (nil for the gallery ones)
    func path(of id: String) -> String? { localPaths[id] }

    @objc private func written(_ n: Notification) {
        let files = n.userInfo?["files"] as? [String] ?? []
        DispatchQueue.main.async { [weak self] in self?.sourcesChanged(files) }
    }

    private static func isSource(_ p: String) -> Bool {
        p.hasPrefix("extensions/") && !p.dropFirst(11).contains("/") && Workspace.ext(p) == "js"
    }

    private func sourcesChanged(_ files: [String]) {
        let mine = files.filter(ExtensionHost.isSource)
        guard !mine.isEmpty, autoReload, folderTrusted, LaunchOptions.current.extensions else { return }
        hotPending.formUnion(mine)
        hotWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let paths = Array(self.hotPending)
            self.hotPending = []
            self.hotReload(paths, quiet: true, done: nil)
        }
        hotWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: w)
    }

    // reads the files again away from the interface and restarts the extensions whose code changed
    // done: the ids that started again
    func hotReload(_ paths: [String], quiet: Bool, force: Bool = false, done: (([String]) -> Void)?) {
        guard let ws = ws, !paths.isEmpty else { done?([]); return }
        var open: [String: String] = [:]
        for p in paths { if let t = ws.cachedText(p) { open[p] = t } }
        let urls = paths.map { ($0, ws.absoluteURL($0)) }
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [(String, ExtensionManifest)] = []
            for (p, u) in urls {
                guard let text = open[p] ?? Workspace.coordRead(u) else { continue }
                found.append((p, ExtensionManifest.parse(text, fallbackID: "local." + Workspace.displayName(p))))
            }
            DispatchQueue.main.async { [weak self] in self?.applyHot(found, quiet: quiet, force: force, done: done) }
        }
    }

    private func applyHot(_ found: [(String, ExtensionManifest)], quiet: Bool, force: Bool, done: (([String]) -> Void)?) {
        var restarted: [String] = []
        var readAll = false
        for (p, m) in found {
            // the id changed (or a file that wasn't known): the whole folder is read again
            guard let i = local.firstIndex(where: { $0.id == m.id }), localPaths[m.id] == p else { readAll = true; continue }
            if !force && local[i].source == m.source && running[m.id] != nil { continue }
            local[i] = m
            guard !disabled.contains(m.id), folderTrusted else { continue }
            activate(m)
            restarted.append(m.id)
            log?("[\(m.name)] reloaded (its file changed)", .info)
        }
        if readAll {
            localKey = ""
            folderChanged()
        }
        if !quiet && !restarted.isEmpty { notify("Reloaded " + restarted.map { name($0) }.joined(separator: ", ") + ".") }
        done?(restarted)
    }

    // only one extension starts again (the AI's extensions reload id, the page of the extension)
    func reloadOne(_ id: String, done: @escaping (Bool) -> Void) {
        if let p = localPaths[id] {
            hotReload([p], quiet: true, force: true) { ids in done(ids.contains(id)) }
            return
        }
        guard let m = manifest(id), isEnabled(id) else { done(false); return }
        activate(m)
        done(true)
    }

    // the page of the engine closed (WebKit): everything starts again
    private func restartAfterCrash() {
        let ids = Array(running.keys)
        for id in ids { cleanUp(id) }
        running = [:]
        for id in ids { if let m = manifest(id), isEnabled(id) { activate(m) } }
    }

    // MARK: Workspace Trust (the extensions of a folder run only after the user's yes)

    private var trustKey: String { ws?.fileKey("") ?? "" }
    var folderKey: String { trustKey }           // for the MCP servers of a folder (MCPServers.swift)

    var folderTrusted: Bool {
        Set(UserDefaults.standard.stringArray(forKey: trustedKey) ?? []).contains(trustKey)
    }

    // only from the user (the trust window or "New Extension…")
    func trustFolder() {
        var set = Set(UserDefaults.standard.stringArray(forKey: trustedKey) ?? [])
        set.insert(trustKey)
        UserDefaults.standard.set(Array(set), forKey: trustedKey)
        trustPrompt = nil
        for m in local where !disabled.contains(m.id) { activate(m) }
        SkillStore.reload()
    }

    func untrustFolder() {
        var set = Set(UserDefaults.standard.stringArray(forKey: trustedKey) ?? [])
        set.remove(trustKey)
        UserDefaults.standard.set(Array(set), forKey: trustedKey)
        for m in local { deactivate(m.id) }
        SkillStore.reload()
        notify("The extensions of this folder stopped: they'll ask again before running.")
    }

    func notNowTrust() {
        dismissedTrust.insert(trustKey)
        trustPrompt = nil
    }

    func askTrustAgain() {
        dismissedTrust.remove(trustKey)
        startLocal()
    }

    // an extension of the folder that doesn't run because the folder isn't trusted
    func isRestricted(_ id: String) -> Bool { kind(of: id) == .workspace && !folderTrusted }

    // MARK: Permissions (// @permission network api.github.com · // @permission files.write)

    func revoked(_ id: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "ext.revoked.\(id)") ?? [])
    }

    func granted(_ m: ExtensionManifest) -> [String] {
        let off = revoked(m.id)
        return m.permissions.filter { !off.contains($0) }
    }

    func has(_ id: String, _ permission: String) -> Bool {
        guard let m = manifest(id) else { return false }
        return granted(m).contains(permission)
    }

    // only from the user (the page of the extension): the extension starts again with the new permissions
    func setPermission(_ id: String, _ permission: String, _ on: Bool) {
        var off = revoked(id)
        if on { off.remove(permission) } else { off.insert(permission) }
        UserDefaults.standard.set(Array(off), forKey: "ext.revoked.\(id)")
        permissionsVersion += 1
        if isRunning(id), let m = manifest(id) { activate(m) }
    }

    func allowedDomains(_ m: ExtensionManifest) -> [String] {
        granted(m).compactMap { $0.hasPrefix("network:") ? String($0.dropFirst(8)) : nil }
    }

    static func describe(_ permission: String) -> String {
        if permission.hasPrefix("network:") {
            let d = String(permission.dropFirst(8))
            return d == "*" ? "Connect to any website" : "Connect to " + d
        }
        switch permission {
        case "files.write": return "Change, create and rename files of the folder"
        case "python": return "Run Python code and the tests of the folder (they can change its files)"
        case "files.read": return "Read the files of the folder"
        default: return permission
        }
    }

    static func needWrite(_ m: String) -> ExtFail {
        ExtFail(message: "idle.workspace.\(m) needs “// @permission files.write” in the header of the extension (and the permission on in its page).")
    }

    // ids of views, buttons and menu items: letters, digits, . _ - (they end up in the ids of the computer use)
    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 80 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" }
    }

    private func ownView(_ ext: String, _ loc: String) -> Bool {
        guard loc.hasPrefix("view:") else { return false }
        let id = String(loc.dropFirst(5))
        return views.contains { $0.id == id && $0.ext == ext }
    }

    // MARK: Paths: an extension sees only the open folder

    // a path inside the folder, cleaned ("./a", "/a" → "a"), or nil (.., ~, a null byte)
    static func insideFolder(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
        if t.contains("\0") || t.hasPrefix("~") { return nil }
        if t.split(separator: "/").contains(where: { $0 == ".." }) { return nil }
        while t.hasPrefix("./") { t.removeFirst(2) }
        while t.hasPrefix("/") { t.removeFirst() }
        return t
    }

    // MARK: Settings of the extensions

    func configValue(_ ext: String, _ s: ExtSetting) -> String {
        UserDefaults.standard.string(forKey: "ext.cfg.\(ext).\(s.key)") ?? s.defaultValue
    }

    private func configValues(_ ext: String) -> [String: Any] {
        guard let m = manifest(ext) else { return [:] }
        var out: [String: Any] = [:]
        for s in m.settings {
            let v = configValue(ext, s)
            switch s.kind {
            case .bool: out[s.key] = v == "true"
            case .number: out[s.key] = Double(v) ?? 0
            default: out[s.key] = v
            }
        }
        return out
    }

    func setConfig(_ ext: String, _ key: String, _ value: String) {
        UserDefaults.standard.set(value, forKey: "ext.cfg.\(ext).\(key)")
        configVersion += 1
        if running[ext] != nil {
            engine.send(ext, ["t": "event", "name": "config", "arg": key, "config": configValues(ext)])
        }
    }

    func resetConfig(_ ext: String, _ s: ExtSetting) { setConfig(ext, s.key, s.defaultValue) }

    private func storageValues(_ ext: String) -> [String: String] {
        let prefix = "ext.store.\(ext)."
        var out: [String: String] = [:]
        for (k, v) in UserDefaults.standard.dictionaryRepresentation() where k.hasPrefix(prefix) {
            if let s = v as? String { out[String(k.dropFirst(prefix.count))] = s }
        }
        return out
    }

    // "Customize Code…": a copy in extensions/ of the folder, to change freely (the original is turned off)
    func customize(_ m: ExtensionManifest) -> (String, String)? {
        guard ws != nil else { return nil }
        let newID = m.id + ".custom"
        let src = m.source.replacingOccurrences(of: "// @id " + m.id, with: "// @id " + newID)
            .replacingOccurrences(of: "// @name " + m.name, with: "// @name " + m.name + " (custom)")
        setEnabled(m.id, false)
        return ("extensions/" + m.id.replacingOccurrences(of: ".", with: "-") + "-custom.js", src)
    }

    // MARK: Start and stop one extension (its Web Worker in the engine)

    private func activate(_ m: ExtensionManifest) {
        if kind(of: m.id) == .workspace && !folderTrusted { return }
        LaunchGuard.mark("extension " + m.name)
        deactivate(m.id)
        // a new start: the errors of the last time (an old stop, a fixed bug) don't stay on its page
        if errors[m.id] != nil { errors[m.id] = nil }
        running[m.id] = RunInfo(name: m.name)
        engine.start(id: m.id, name: m.name, source: m.source, state: state(full: true, text: true),
                     config: configValues(m.id), storage: storageValues(m.id), allow: allowedDomains(m))
    }

    private func deactivate(_ id: String) {
        guard running.removeValue(forKey: id) != nil else { return }
        engine.stop(id)
        cleanUp(id)
    }

    // what an extension left in the app (commands, status bar, notes, pet): removed when it stops
    private func cleanUp(_ id: String) {
        for (e, set) in subscribers { subscribers[e] = set.subtracting([id]) }
        let mine = commands.filter { $0.ext == id }.map(\.id)
        for c in mine { commandOwner[c] = nil }
        if !mine.isEmpty { commands.removeAll { $0.ext == id } }
        if statusItems.contains(where: { $0.id.hasPrefix(id + ":") }) { statusItems.removeAll { $0.id.hasPrefix(id + ":") } }
        if decorations.removeValue(forKey: id) != nil { mergeNotes() }
        if pet != nil, petOwner == id { pet = nil }
        for v in views where v.ext == id { removeView(v.id) }
        if buttons.contains(where: { $0.ext == id }) { buttons.removeAll { $0.ext == id } }
        if menuEntries.contains(where: { $0.ext == id }) { menuEntries.removeAll { $0.ext == id } }
        cleanUpLanguages(id)
        cleanUpMore(id)
    }

    func name(_ id: String) -> String { running[id]?.name ?? manifest(id)?.name ?? id }

    func addError(_ ext: String, _ text: String, line: Int, stack: String = "") {
        var list = errors[ext] ?? []
        list.append(ExtError(ext: ext, time: Date(), text: text, line: line, stack: stack))
        if list.count > 30 { list.removeFirst(list.count - 30) }
        errors[ext] = list
        log?("[\(name(ext))] " + (line > 0 ? "line \(line): " : "") + text, .err)
    }

    func clearErrors(_ ext: String?) {
        if let e = ext { errors[e] = nil } else { errors = [:] }
    }

    // the engine: an extension said something
    // the answer of a call comes later (ExtensionEngine then calls receivedLater)
    static let later = NSObject()

    @MainActor private func receivedLater(_ ext: String, _ kind: String, _ body: [String: Any]) async -> Any? {
        guard kind == "call", running[ext] != nil else { return nil }
        let a = body["a"] as? [Any] ?? []
        if let r = await moreLater(ext, body["m"] as? String ?? "", a) { return r }
        let raw = a.first as? String ?? ""
        guard let p = ExtensionHost.insideFolder(raw), !p.isEmpty else { return "" }
        switch body["m"] as? String {
        case "read":
            return await readFile(p)
        case "deleteFile":
            // always the user's yes (an alert in the app, or a notification with Allow / Don't Allow)
            let ok = await AgentConfirm.ask("\(name(ext)) wants to delete \(p)",
                                            "The extension \(name(ext)) asks to delete \(Workspace.displayName(p)). " + AgentTools.trashText, agent: nil)
            guard ok else { return ExtFail(message: "The user didn't allow deleting \(p).") }
            guard running[ext] != nil, let ws = ws, ws.names.contains(p) || ws.folders.contains(p) else {
                return ExtFail(message: "There is no file \(p).")
            }
            guard ws.trashItem(p) else { return ExtFail(message: "\(p) couldn't go to the Trash: Idle Pro asks the user.") }
            log?("[\(name(ext))] deleted \(p) (the user allowed it)", .out)
            return true
        default:
            return nil
        }
    }

    private func received(_ ext: String, _ kind: String, _ body: [String: Any]) -> Any? {
        switch kind {
        case "call":
            guard running[ext] != nil else { return nil }
            let m = body["m"] as? String ?? ""
            let a = body["a"] as? [Any] ?? []
            return call(ext, m, a)
        case "ready":
            running[ext]?.ready = true
            running[ext]?.sync = body["sync"] as? Bool
            return nil
        case "log":
            let text = body["text"] as? String ?? ""
            log?("[\(name(ext))] " + text, (body["level"] as? String) == "err" ? .err : .out)
            return nil
        case "error":
            addError(ext, body["text"] as? String ?? "error", line: (body["line"] as? NSNumber)?.intValue ?? 0,
                     stack: body["stack"] as? String ?? "")
            return nil
        case "hung":
            guard running.removeValue(forKey: ext) != nil else { return nil }
            cleanUp(ext)
            let started = body["started"] as? Bool ?? true
            addError(ext, (started ? "Stopped: it didn't answer for 8 seconds (a loop that never ends?)."
                                   : "Stopped while starting: it didn't answer for 8 seconds.") + " The app and the other extensions go on; reload the extensions to start it again.", line: 0)
            notify("\(name(ext)) stopped: it wasn't answering.")
            return nil
        default:
            return nil
        }
    }

    // MARK: The API of the extensions (what the "idle" object asks), with a check of every value

    private func call(_ ext: String, _ m: String, _ a: [Any]) -> Any? {
        func s(_ i: Int) -> String {
            guard i < a.count else { return "" }
            if let v = a[i] as? String { return v }
            if let n = a[i] as? NSNumber { return n.stringValue }
            return ""
        }
        func n(_ i: Int) -> Int { i < a.count ? ((a[i] as? NSNumber)?.intValue ?? Int(s(i)) ?? 0) : 0 }

        switch m {
        case "ping": return "pong"
        case "subscribe":
            let e = s(0)
            guard !e.isEmpty else { return nil }
            subscribers[e, default: []].insert(ext)
            return nil
        case "unsubscribe":
            subscribers[s(0)]?.remove(ext)
            return nil

        // views: a web panel or a tree in the side bar or in the panel
        case "createView":
            let id = s(0)
            guard ExtensionHost.validID(id) else {
                addError(ext, "createWebviewView / createTreeView: the id \"\(id)\" isn't valid (letters, digits, . _ - only).", line: 0)
                return nil
            }
            if let other = views.first(where: { $0.id == id && $0.ext != ext }) {
                addError(ext, "The view \(id) belongs to \(name(other.ext)): choose another id.", line: 0)
                return nil
            }
            let kind = s(1) == "tree" ? "tree" : "web"
            let location = s(3) == "panel" ? "panel" : s(3) == "editor" ? "editor" : "sidebar"
            let v = ExtView(id: id, ext: ext, kind: kind, title: String((s(2).isEmpty ? id : s(2)).prefix(60)),
                            location: location, icon: s(4))
            if let i = views.firstIndex(where: { $0.id == id }) {
                if views[i] != v { views[i] = v }
            } else {
                views.append(v)
            }
            if kind == "web" && webPanels[id] == nil, let m = manifest(ext) {
                webPanels[id] = ExtWebPanel(id: id, ext: ext, location: location, allow: allowedDomains(m), host: self)
            }
            // a view in the editor area opens as a tab at once (like VS Code's createWebviewPanel)
            if location == "editor" { reveal(view: id) }
        case "disposeView":
            if views.contains(where: { $0.id == s(0) && $0.ext == ext }) { removeView(s(0)) }
        case "setHtml":
            guard ownsPanel(ext, s(0)), let p = webPanels[s(0)] else { return nil }
            p.setHTML(String(s(1).prefix(4_000_000)))
        case "viewPost":
            guard ownsPanel(ext, s(0)), let p = webPanels[s(0)] else { return false }
            p.post(ExtensionEngine.json(a.count > 1 ? a[1] : nil))
            return true
        case "revealView":
            if views.contains(where: { $0.id == s(0) && $0.ext == ext }) { reveal(view: s(0)) }
        case "setTreeItems":
            guard views.contains(where: { $0.id == s(0) && $0.ext == ext && $0.kind == "tree" }) else { return nil }
            var count = 0
            let items = ExtTreeItem.parse(a.count > 1 ? a[1] as? [Any] ?? [] : [], count: &count)
            if trees[s(0)] != items { trees[s(0)] = items }

        // buttons and menu items
        case "addButton":
            let loc = s(1)
            guard ExtensionHost.validID(s(0)), loc == "editor" || ownView(ext, loc) else {
                addError(ext, "addButton: the location must be \"editor\" or \"view:<the id of one of your views>\".", line: 0)
                return nil
            }
            let b = ExtButton(id: ext + ":" + s(0), ext: ext, location: loc, icon: s(2), tooltip: String(s(3).prefix(100)),
                              command: s(4), language: s(5) == "undefined" ? "" : s(5))
            buttons.removeAll { $0.id == b.id }
            buttons.append(b)
        case "removeButton":
            buttons.removeAll { $0.id == ext + ":" + s(0) }
        case "addMenuItem":
            let loc = s(1)
            guard ExtensionHost.validID(s(0)), loc == "editor/more" || loc == "explorer/context" || ownView(ext, loc) else {
                addError(ext, "menus.addItem: the location must be \"editor/more\", \"explorer/context\" or \"view:<the id of one of your views>\".", line: 0)
                return nil
            }
            let e = ExtMenuEntry(id: ext + ":" + s(0), ext: ext, location: loc, title: String(s(2).prefix(80)), command: s(3),
                                 files: ExtensionHost.fileKinds(a.count > 4 ? a[4] as? [Any] : nil))
            menuEntries.removeAll { $0.id == e.id }
            menuEntries.append(e)
        case "removeMenuItem":
            menuEntries.removeAll { $0.id == ext + ":" + s(0) }

        // idle.languages: providers (completion, hover, format) and diagnostics
        case "registerProvider":
            let kind = s(1)
            guard ["completion", "hover", "format", "symbols", "definition", "codelens"].contains(kind), ExtensionHost.validID(s(0)) else { return nil }
            let langs = (a.count > 2 ? a[2] as? [Any] : nil)?.compactMap { ($0 as? String)?.lowercased() } ?? ["*"]
            let p = ExtProvider(id: ext + ":" + s(0), ext: ext, kind: kind, languages: langs.isEmpty ? ["*"] : langs)
            providerList.removeAll { $0.id == p.id }
            providerList.append(p)
            if kind == "symbols" || kind == "codelens" { scheduleDocumentProviders(delay: 0.1) }
        case "unregisterProvider":
            providerList.removeAll { $0.id == ext + ":" + s(0) }
            scheduleDocumentProviders(delay: 0.1)
        case "provided":
            provided(n(0), a.count > 1 ? a[1] : nil)
        case "setDiagnostics":
            guard let file = ExtensionHost.insideFolder(s(1)), !file.isEmpty else {
                addError(ext, "Diagnostics: \(s(1)) is outside the open folder.", line: 0)
                return nil
            }
            setDiagnostics(ext, collection: String(s(0).prefix(60)), file: file, a.count > 2 ? a[2] as? [Any] ?? [] : [])
        case "clearDiagnostics":
            let file = s(1).isEmpty || s(1) == "undefined" ? nil : ExtensionHost.insideFolder(s(1))
            clearDiagnostics(ext, collection: s(0), file: file)

        // OUTPUT channels
        case "outputAppend":
            let ch = String(s(0).prefix(60))
            guard !ch.isEmpty, ch != "Python" else { return nil }
            outputAppend(ch, String(s(1).prefix(200_000)))
        case "outputClear":
            if outputs[s(0)] != nil { outputs[s(0)] = [] }
        case "outputShow":
            let ch = s(0)
            if outputs[ch] == nil { outputs[ch] = []; outputNames.append(ch) }
            activeOutput = ch
            revealTarget = "output"
            revealTick += 1
        case "outputDispose":
            let ch = s(0)
            outputs[ch] = nil
            outputNames.removeAll { $0 == ch }
            if activeOutput == ch { activeOutput = nil }

        // window
        case "notify": notify(String(s(0).prefix(500)))
        case "quickPick":
            let list = (a.count > 0 ? a[0] as? [Any] : nil)?.map { "\($0)" } ?? []
            let cb = n(2)
            quickPick = ExtQuickPick(placeholder: s(1), items: Array(list.prefix(2000))) { [weak self] i in
                self?.engine.send(ext, ["t": "cb", "cb": cb, "value": i.map { $0 as Any } ?? NSNull()])
            }
        case "inputBox":
            let cb = n(2)
            inputBox = ExtInput(prompt: s(0), value: s(1)) { [weak self] text in
                self?.engine.send(ext, ["t": "cb", "cb": cb, "value": text.map { $0 as Any } ?? NSNull()])
            }
        case "status":
            let full = ext + ":" + s(0)
            let item = ExtStatusItem(id: full, text: String(s(1).prefix(200)), tooltip: s(2),
                                     command: s(3).isEmpty || s(3) == "undefined" ? nil : s(3))
            if let i = statusItems.firstIndex(where: { $0.id == full }) {
                if statusItems[i] != item { statusItems[i] = item }
            } else {
                statusItems.append(item)
            }
        case "removeStatus":
            let full = ext + ":" + s(0)
            if statusItems.contains(where: { $0.id == full }) { statusItems.removeAll { $0.id == full } }
        case "effect": effect(s(0))
        case "showPet":
            pet = s(0)
            petName = s(1) == "undefined" ? "" : s(1)
            petOwner = ext
        case "hidePet": if petOwner == ext { pet = nil }
        case "petSay": petSay(String(s(0).prefix(300)))
        case "petJump": petJump += 1
        case "petReact": petReact(s(0))

        // commands
        case "registerCommand":
            let id = s(0)
            guard !id.isEmpty else { return nil }
            commandOwner[id] = ext
            commands.removeAll { $0.id == id }
            commands.append(ExtCommand(id: id, title: s(1).isEmpty ? id : s(1), ext: ext))
        case "unregisterCommand":
            let id = s(0)
            if commandOwner[id] == ext {
                commandOwner[id] = nil
                commands.removeAll { $0.id == id }
            }
        case "executeCommand":
            switch s(0) {
            case "idle.run": AppCommand.run.send()
            case "idle.save": AppCommand.save.send()
            case "idle.stop": AppCommand.stop.send()
            case "idle.debug": AppCommand.debug.send()
            default: run(command: s(0))
            }

        // editor
        case "getText":
            guard let ws = ws, let f = ws.activeName else { return "" }
            return ws.content(of: f)
        case "getSelection": return selectionText()
        case "getCursorLine": return editor?.cursor.line ?? 1
        case "setText":
            guard let ws = ws, let f = ws.activeName else { return nil }
            ws.binding(for: f).wrappedValue = s(0)
        case "insertText":
            let t = s(0)
            let ed = editor
            MainActor.assumeIsolated { ed?.textView?.insertText(t) }
        case "replaceSelection":
            let t = s(0)
            let ed = editor
            MainActor.assumeIsolated {
                guard let tv = ed?.textView, let r = tv.selectedTextRange else { return }
                tv.replace(r, withText: t)
            }
        case "goToLine":
            guard let f = ws?.activeName else { return nil }
            openFile?(f, max(1, n(0)))
        case "setDecorations":
            setDecorations(ext, s(0), a.count > 1 ? a[1] as? [Any] ?? [] : [])
        case "open":
            guard let p = ExtensionHost.insideFolder(s(0)), !p.isEmpty else {
                addError(ext, "idle.editor.open: \(s(0)) is outside the open folder.", line: 0)
                return nil
            }
            openFile?(p, n(1) > 0 ? n(1) : nil)

        // workspace (only inside the open folder)
        case "files":
            // listFiles(): every file, like the Explorer (PDFs, images… too); listFiles({text: true}): only text
            guard let ws = ws else { return [String]() }
            if (a.first as? [String: Any])?["text"] as? Bool == true { return ws.names }
            return (ws.names + ws.documents).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        case "read":
            guard let p = ExtensionHost.insideFolder(s(0)), !p.isEmpty else {
                addError(ext, "idle.workspace.read: \(s(0)) is outside the open folder.", line: 0)
                return ""
            }
            if let t = ws?.cachedText(p) { return t }
            return ExtensionHost.later
        case "exists":
            guard let p = ExtensionHost.insideFolder(s(0)), let ws = ws else { return false }
            return ws.names.contains(p) || ws.folders.contains(p) || ws.documents.contains(p)
        case "writeFile", "createFile":
            guard has(ext, "files.write") else { return ExtensionHost.needWrite(m) }
            guard let p = ExtensionHost.insideFolder(s(0)), !p.isEmpty, let ws = ws else {
                return ExtFail(message: "\(s(0)) is outside the open folder.")
            }
            guard Workspace.isText(p) else { return ExtFail(message: "Only text files can be written (.py, .txt, .md, .json…).") }
            if m == "createFile" && (ws.names.contains(p) || ws.documents.contains(p)) {
                return ExtFail(message: "\(p) already exists.")
            }
            let text = s(1)
            guard text.utf8.count <= 10_000_000 else { return ExtFail(message: "The text is too big (more than 10 MB).") }
            ws.agentWrite(p, text)
            return true
        case "rename":
            guard has(ext, "files.write") else { return ExtensionHost.needWrite(m) }
            guard let from = ExtensionHost.insideFolder(s(0)), let to = ExtensionHost.insideFolder(s(1)),
                  !from.isEmpty, !to.isEmpty, let ws = ws else {
                return ExtFail(message: "Both paths must be inside the open folder.")
            }
            guard ws.names.contains(from) || ws.documents.contains(from) else { return ExtFail(message: "There is no file \(from).") }
            guard !ws.names.contains(to), !ws.documents.contains(to) else { return ExtFail(message: "\(to) already exists.") }
            let folder = Workspace.parent(to)
            if !folder.isEmpty && !ws.folders.contains(folder) { return ExtFail(message: "There is no folder \(folder).") }
            if folder != Workspace.parent(from) { ws.move(from, to: folder) }
            let moved = Workspace.join(folder, Workspace.displayName(from))
            if Workspace.displayName(to) != Workspace.displayName(from) { ws.rename(moved, to: Workspace.displayName(to)) }
            if ws.names.contains(to) || ws.documents.contains(to) { return true }
            return ExtFail(message: "Couldn't rename \(from).")
        case "createFolder":
            guard has(ext, "files.write") else { return ExtensionHost.needWrite(m) }
            guard let p = ExtensionHost.insideFolder(s(0)), !p.isEmpty, let ws = ws else {
                return ExtFail(message: "\(s(0)) is outside the open folder.")
            }
            if ws.folders.contains(p) { return true }
            ws.newFolder(named: Workspace.displayName(p), in: Workspace.parent(p))
            return true
        case "deleteFile":
            guard has(ext, "files.write") else { return ExtensionHost.needWrite(m) }
            guard let p = ExtensionHost.insideFolder(s(0)), !p.isEmpty else {
                return ExtFail(message: "\(s(0)) is outside the open folder.")
            }
            return ExtensionHost.later
        case "hasFile":
            return mediaURL(s(0), ext: name(ext)) != nil
        case "misspelled":
            return misspelled(s(0), s(1))

        // sounds, voice, haptics, storage
        case "play": playSound(s(0))
        case "playFile": playFile(s(0), ext: name(ext))
        case "speak":
            let u = AVSpeechUtterance(string: String(s(0).prefix(2000)))
            u.voice = AVSpeechSynthesisVoice(language: s(1).isEmpty || s(1) == "undefined" ? "en-US" : s(1))
            speech.speak(u)
        case "haptic":
            let kind = s(0)
            MainActor.assumeIsolated {
                let g = UINotificationFeedbackGenerator()
                g.notificationOccurred(kind == "error" ? .error : kind == "warning" ? .warning : .success)
            }
        case "storageSet":
            let key = s(0)
            guard !key.isEmpty, key.count < 200 else { return nil }
            UserDefaults.standard.set(String(s(1).prefix(1_000_000)), forKey: "ext.store.\(ext).\(key)")
        default:
            let more = moreCall(ext, m, a)
            if more.handled { return more.value }
            addError(ext, "Unknown call idle.\(m).", line: 0)
        }
        return nil
    }

    // a file of the folder: the editor's text if it's open, otherwise read away from the interface
    // (a file in iCloud is downloaded without blocking the app)
    @MainActor func readFile(_ p: String) async -> String {
        guard let ws = ws else { return "" }
        if let t = ws.cachedText(p) { return t }
        let u = ws.absoluteURL(p)
        return await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                c.resume(returning: Workspace.coordRead(u) ?? "")
            }
        }
    }

    private func selectionText() -> String {
        let ed = editor
        return MainActor.assumeIsolated { () -> String in
            guard let tv = ed?.textView, let r = tv.selectedTextRange else { return "" }
            return tv.text(in: r) ?? ""
        }
    }

    // [{line, text, color: "#F14C4C"}] next to the lines of a file (Error Lens…); [] removes them
    private func setDecorations(_ ext: String, _ file: String, _ list: [Any]) {
        var map: [Int: InlineNote] = [:]
        for item in list.prefix(5000) {
            guard let d = item as? [String: Any], let line = (d["line"] as? NSNumber)?.intValue, line > 0 else { continue }
            let color = (d["color"] as? String).flatMap { Hex.parse($0) } ?? 0xF14C4C
            map[line] = InlineNote(text: String((d["text"] as? String ?? "").prefix(500)), color: color)
        }
        var mine = decorations[ext] ?? [:]
        if mine[file] == map || (mine[file] == nil && map.isEmpty) { return }
        mine[file] = map.isEmpty ? nil : map
        decorations[ext] = mine
        mergeNotes()
    }

    // words to check: the misspelled ones (iOS spell checker); lang "en", "it" or "auto"
    private func misspelled(_ text: String, _ lang: String) -> [String] {
        MainActor.assumeIsolated {
            let checker = UITextChecker()
            let available = UITextChecker.availableLanguages
            func code(_ l: String) -> String? {
                if available.contains(l) { return l }
                return available.first { $0.hasPrefix(l + "_") || $0.hasPrefix(l + "-") }
            }
            func wrong(_ text: String, _ language: String) -> [String] {
                let ns = text as NSString
                var out: [String] = []
                var start = 0
                while start < ns.length && out.count < 200 {
                    let r = checker.rangeOfMisspelledWord(in: text, range: NSRange(location: 0, length: ns.length),
                                                          startingAt: start, wrap: false, language: language)
                    if r.location == NSNotFound { break }
                    out.append(ns.substring(with: r))
                    start = NSMaxRange(r)
                }
                return out
            }
            let asked = lang == "undefined" || lang.isEmpty ? "auto" : lang
            // "auto": English and the languages of the iPad; a word is a mistake only if it's wrong in all of them
            var langs: [String] = []
            if asked == "auto" {
                for l in ["en"] + Locale.preferredLanguages.map({ String($0.prefix(2)) }) {
                    if let c = code(l), !langs.contains(c) { langs.append(c) }
                }
            } else if let c = code(asked) {
                langs = [c]
            }
            guard let first = langs.first else { return [] }
            var bad = wrong(text, first)
            for l in langs.dropFirst() where !bad.isEmpty {
                bad = bad.filter { !wrong($0, l).isEmpty }
            }
            return bad
        }
    }

    // MARK: Events → the extensions

    // what the extensions read without asking (the old synchronous API): sent with the events
    private func state(full: Bool, text: Bool) -> [String: Any] {
        var out: [String: Any] = [:]
        let f = ws?.activeName
        out["file"] = f ?? ""
        out["lang"] = f.map { SyntaxLanguage.of($0).rawValue } ?? ""
        out["folder"] = ws?.folderTitle ?? ""
        out["focus"] = FocusStore.shared.active?.displayName ?? ""
        out["cursorLine"] = editor?.cursor.line ?? 1
        if full { out["files"] = ws?.names ?? [] }
        if text {
            out["text"] = f.flatMap { ws?.content(of: $0) } ?? ""
            out["selection"] = selectionText()
        }
        return out
    }

    func emit(_ event: String, _ arg: Any, full: Bool = false) {
        let ids = (subscribers[event] ?? []).filter { running[$0] != nil }
        guard !ids.isEmpty else { return }
        // the text goes only to the extensions without the synchronous channel (they couldn't ask for it)
        let withSync = ids.filter { running[$0]?.sync == true }
        let without = ids.filter { running[$0]?.sync != true }
        if !withSync.isEmpty {
            engine.send(Array(withSync), ["t": "event", "name": event, "arg": arg, "state": state(full: full, text: false)])
        }
        if !without.isEmpty {
            engine.send(Array(without), ["t": "event", "name": event, "arg": arg, "state": state(full: full, text: true)])
        }
    }

    @objc private func programFinished(_ n: Notification) {
        lastActivity = Date()
        let u = n.userInfo ?? [:]
        let info: [String: Any] = ["file": u["file"] as? String ?? "", "success": u["success"] as? Bool ?? true,
                                   "error": u["error"] as? String ?? "", "line": u["line"] as? Int ?? 0]
        DispatchQueue.main.async { [weak self] in self?.emit("run", info) }
    }

    @objc private func saved(_ n: Notification) {
        let files = n.userInfo?["files"] as? [String] ?? []
        DispatchQueue.main.async { [weak self] in
            for f in files { self?.emit("save", f, full: true) }
            if !files.isEmpty { self?.emit("files", ["created": [String](), "deleted": [String](), "changed": files]) }
            self?.sourcesChanged(files)
        }
    }

    @objc private func textChanged(_ n: Notification) {
        let file = n.object as? String ?? ""
        lastActivity = Date()
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if !(self.subscribers["type"] ?? []).isEmpty { self.emit("type", file) }
            self.changeWork?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.emit("change", file) }
            self.changeWork = w
            self.scheduleDocumentProviders()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
    }

    // the open file changed (ContentView calls it)
    func activeChanged(_ file: String?) {
        guard file != lastActive else { return }
        lastActive = file
        emit("active", file ?? "", full: true)
        scheduleDocumentProviders(delay: 0.05)
    }

    func run(command id: String, args: [Any] = []) {
        guard let owner = commandOwner[id], running[owner] != nil else {
            // an app command (idle.run…) used by a button or a menu item
            switch id {
            case "idle.run": AppCommand.run.send()
            case "idle.save": AppCommand.save.send()
            case "idle.stop": AppCommand.stop.send()
            case "idle.debug": AppCommand.debug.send()
            default: break
            }
            return
        }
        engine.send(owner, ["t": "command", "id": id, "args": args.map { ExtensionEngine.json($0) }])
    }

    // MARK: Interface of the extensions: views, trees, web panels, buttons, menus, OUTPUT

    func webPanel(_ id: String) -> ExtWebPanel? { webPanels[id] }

    private func removeView(_ id: String) {
        views.removeAll { $0.id == id }
        trees[id] = nil
        treeSelection[id] = nil
        webPanels.removeValue(forKey: id)?.dispose()
        buttons.removeAll { $0.location == "view:" + id }
        menuEntries.removeAll { $0.location == "view:" + id }
        // a tab of the editor area closes (ContentView looks at the views that are left)
        revealTarget = "sweep"
        revealTick += 1
        // activeSide / activePanel stay: after a reload the view comes back in the same place
    }

    func reveal(view id: String) {
        guard let v = views.first(where: { $0.id == id }) else { return }
        if v.location == "panel" { activePanel = id } else if v.location == "sidebar" { activeSide = id }
        revealTarget = v.location == "editor" ? "editor:" + id : v.location
        revealTick += 1
    }

    private func treeKey(_ view: String, _ item: String) -> String { view + "\u{1}" + item }

    func isExpanded(_ view: String, _ it: ExtTreeItem) -> Bool {
        toggledTree.contains(treeKey(view, it.id)) ? it.collapsed : !it.collapsed
    }

    func tapTreeItem(_ view: String, _ it: ExtTreeItem) {
        if !it.children.isEmpty {
            let k = treeKey(view, it.id)
            if toggledTree.contains(k) { toggledTree.remove(k) } else { toggledTree.insert(k) }
        }
        treeSelection[view] = it.id
        guard let v = views.first(where: { $0.id == view }) else { return }
        engine.send(v.ext, ["t": "viewEvent", "view": view, "kind": "select", "item": it.id])
        if !it.command.isEmpty { run(command: it.command, args: [it.id]) }
    }

    // a message of a web panel → its extension
    func panelMessage(_ view: String, ext: String, _ msg: Any) {
        guard running[ext] != nil, ownsPanel(ext, view) else { return }
        let m = ExtensionEngine.json(msg)
        if let d = try? JSONSerialization.data(withJSONObject: ["m": m]), d.count > 2_000_000 {
            addError(ext, "A message of the view \(view) is too big (more than 2 MB): ignored.", line: 0)
            return
        }
        engine.send(ext, ["t": "viewEvent", "view": view, "kind": "message", "msg": m])
    }

    func panelError(_ ext: String, view: String, _ text: String, line: Int) {
        addError(ext, "View \(view): " + text, line: line)
    }

    private func outputAppend(_ name: String, _ text: String) {
        if outputs[name] == nil {
            outputs[name] = []
            outputNames.append(name)
        }
        var lines = outputs[name] ?? []
        for piece in text.components(separatedBy: "\n") { lines.append(ExtOutputLine(date: Date(), text: String(piece.prefix(5000)))) }
        if lines.count > 5000 { lines.removeFirst(lines.count - 5000) }
        outputs[name] = lines
    }

    func clearOutput(_ name: String) {
        if outputs[name] != nil { outputs[name] = [] }
    }

    // the lines of an OUTPUT channel (for the AI)
    func outputText(_ name: String, last: Int = 200) -> String? {
        guard let lines = outputs[name] else { return nil }
        return lines.suffix(last).map(\.text).joined(separator: "\n")
    }

    func notes(for file: String) -> [Int: InlineNote] { notes[file] ?? [:] }

    // the notes of all the extensions, line by line (two on the same line are joined)
    private func mergeNotes() {
        var out: [String: [Int: InlineNote]] = [:]
        for (_, files) in decorations {
            for (f, lines) in files {
                for (l, n) in lines {
                    if let old = out[f]?[l] {
                        let text = [old.text, n.text].filter { !$0.isEmpty }.joined(separator: "   ")
                        out[f, default: [:]][l] = InlineNote(text: text, color: old.color)
                    } else {
                        out[f, default: [:]][l] = n
                    }
                }
            }
        }
        if out != notes { notes = out }
    }

    // MARK: For the AI and the diagnosis

    func engineReport() -> String {
        var out = ["Engine: hidden WKWebView, one Web Worker per extension (restarts of the page: \(engine.restarts))."]
        if running.isEmpty { out.append("No extension is running.") }
        for (id, r) in running.sorted(by: { $0.key < $1.key }) {
            let sync = r.sync == nil ? "starting" : (r.sync! ? "sync channel ok" : "no sync channel (state copies)")
            out.append("• \(r.name) (\(id)): " + (r.ready ? "running" : "starting") + ", " + sync
                       + ", \(Int(Date().timeIntervalSince(r.started))) s")
        }
        for v in views {
            out.append("  view \(v.id) (\(v.kind), \(v.location)) of \(name(v.ext)): tap activity.ext:\(v.id) or panel.tab:ext:\(v.id)")
        }
        if !outputNames.isEmpty { out.append("OUTPUT channels: " + outputNames.joined(separator: ", ") + " (extensions output name)") }
        if let t = trustPrompt { out.append("Waiting for the user's trust: " + t.map(\.name).joined(separator: ", ")) }
        else if !local.isEmpty && !folderTrusted { out.append("The folder isn't trusted: its extensions don't run.") }
        return out.joined(separator: "\n")
    }

    // MARK: The report of one extension (extensions test / create, for the AI)

    func testReport(_ id: String) -> String {
        guard let m = manifest(id) else { return "There is no extension \(id)." }
        var out = ["\(m.name) (\(m.id)) \(m.version)" + (localPaths[m.id].map { " — " + $0 } ?? " — gallery")]
        if let r = running[m.id] {
            let sync = r.sync == nil ? "" : (r.sync! ? ", sync channel ok" : ", no sync channel")
            out.append("State: " + (r.ready ? "running" : "starting") + sync + ", for \(Int(Date().timeIntervalSince(r.started))) s")
        } else if isRestricted(m.id) {
            out.append("State: NOT running — the folder isn't trusted yet: only the user can trust it (a window asks them).")
        } else if disabled.contains(m.id) {
            out.append("State: NOT running — disabled (extensions enable id \(m.id)).")
        } else if !LaunchOptions.current.extensions {
            out.append("State: NOT running — extensions are off at launch (the user turns them on in the Extensions view).")
        } else {
            out.append("State: NOT running (it stopped: see the errors).")
        }
        if !m.permissions.isEmpty {
            let off = revoked(m.id)
            out.append("Permissions: " + m.permissions.map { $0 + (off.contains($0) ? " (turned off by the user)" : "") }.joined(separator: ", "))
        }
        let cmds = commands.filter { $0.ext == m.id }
        if !cmds.isEmpty { out.append("Commands: " + cmds.map { $0.id + ($0.title == $0.id ? "" : " “" + $0.title + "”") }.joined(separator: ", ")) }
        let status = statusItems.filter { $0.id.hasPrefix(m.id + ":") }
        if !status.isEmpty { out.append("Status bar: " + status.map { "“" + $0.text + "”" }.joined(separator: ", ")) }
        for v in views where v.ext == m.id {
            let tap = v.location == "sidebar" ? "activity.ext:" + v.id
                    : v.location == "editor" ? "editor.tab:ext:" + v.id + " (it opens with view.reveal())" : "panel.tab:ext:" + v.id
            var line = "View \(v.id) (\(v.kind) in the \(v.location), “\(v.title)”): tap \(tap)"
            if v.kind == "web" { line += "; controls inside: get_ui_tree scope extWeb:\(v.id)" }
            else { line += "; \((trees[v.id] ?? []).count) items (extTree:\(v.id):<item>)" }
            out.append(line)
        }
        let btns = buttons.filter { $0.ext == m.id }
        if !btns.isEmpty {
            out.append("Buttons: " + btns.map { b in
                (b.location == "editor" ? "editor.ext:\(m.id):\(b.id)" : "extView:" + String(b.location.dropFirst(5)) + "." + b.id)
                    + (b.language.isEmpty ? "" : " (only \(b.language))")
            }.joined(separator: ", "))
        }
        for o in overlays where o.ext == m.id {
            out.append("Overlay \(o.id) (\(o.area)" + (o.interactive ? ", interactive: close with extOverlay:\(o.id).close" : ", taps go through") + ")")
        }
        let secrets = secretKeys(m.id)
        if !secrets.isEmpty { out.append("Secrets in the Keychain (values never shown): " + secrets.joined(separator: ", ")) }
        let menus = menuEntries.filter { $0.ext == m.id }
        if !menus.isEmpty { out.append("Menu items: " + menus.map { "“\($0.title)” in \($0.location)" }.joined(separator: ", ")) }
        let provs = providerList.filter { $0.ext == m.id }
        if !provs.isEmpty { out.append("Providers: " + provs.map { $0.kind + " for " + $0.languages.joined(separator: "/") }.joined(separator: ", ")) }
        if let f = ws?.activeName {
            let myLenses = lenses(for: f).flatMap { l in l.value.enumerated().filter { $0.element.ext == m.id }.map { "codelens:\(f):\(l.key):\($0.offset + 1) “\($0.element.title)”" } }
            if !myLenses.isEmpty { out.append("CodeLens on \(f): " + myLenses.sorted().prefix(12).joined(separator: ", ")) }
            if provs.contains(where: { $0.kind == "symbols" }), let syms = extSymbols[f] {
                out.append("Symbols of \(f) (OUTLINE): \(syms.count)" + (syms.isEmpty ? "" : " — " + syms.prefix(8).map { "\($0.name):\($0.line)" }.joined(separator: ", ")))
            }
            let hl = (highlights[m.id] ?? [:])[f]?.count ?? 0
            if hl > 0 { out.append("Highlights on \(f): \(hl)") }
        }
        let mine = diagnostics.filter { $0.key.hasPrefix(m.id + ":") }
        let total = mine.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } }
        if total > 0 {
            out.append("Problems in PROBLEMS: \(total)")
            var shown = 0
            for (_, files) in mine.sorted(by: { $0.key < $1.key }) {
                for (file, list) in files.sorted(by: { $0.key < $1.key }) {
                    for d in list.sorted(by: { $0.line < $1.line }) where shown < 15 {
                        shown += 1
                        out.append("  \(file):\(d.line):\(d.col) \(d.severity): \(d.message)" + (d.fixes.isEmpty ? "" : " [\(d.fixes.count) fix: problems.fix:\(file):\(d.line)]"))
                    }
                }
            }
            if total > shown { out.append("  … and \(total - shown) more") }
        }
        if !outputNames.isEmpty { out.append("OUTPUT channels (of all extensions): " + outputNames.joined(separator: ", ")) }
        let errs = errors[m.id] ?? []
        if errs.isEmpty {
            out.append("Errors: none.")
        } else {
            out.append("Errors (\(errs.count), the last ones):")
            for e in errs.suffix(8) { out.append("  " + (e.line > 0 ? "line \(e.line): " : "") + e.text) }
        }
        return out.joined(separator: "\n")
    }

    // MARK: Effects and the pet

    private func effect(_ name: String) {
        switch name {
        case "confetti", "fireworks":
            confetti += 1
        case "shake":
            shake += 1
        case "sparks":
            let ed = editor
            let p: CGPoint? = MainActor.assumeIsolated {
                guard let tv = ed?.textView, let r = tv.selectedTextRange, tv.window != nil else { return nil }
                let c = tv.caretRect(for: r.end)
                return tv.convert(CGPoint(x: c.midX, y: c.midY), to: nil)
            }
            if let p = p { SparkCenter.shared.fire(at: p) }
        default:
            break
        }
    }

    // Claude: the pet jumps
    func petJumpNow() { petJump += 1 }

    func petSay(_ text: String) {
        petBubble = text
        petBubbleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.petBubble = nil }
        petBubbleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    func focusChanged() { emit("focus", FocusStore.shared.active?.displayName ?? "") }

    func petReact(_ mood: String) {
        petMood = mood
        petMoodTick += 1
    }

    // a tap on the pet: it jumps, and the extensions hear it
    func petTapped() {
        petJump += 1
        emit("pet", "")
    }

    // MARK: Sounds

    private func playSound(_ s: String) {
        // iOS system sounds (they follow the ringer volume)
        let ids: [String: SystemSoundID] = ["error": 1053, "success": 1025, "ding": 1057, "click": 1104,
                                            "alert": 1005, "tweet": 1016, "pop": 1306, "fanfare": 1025,
                                            "bell": 1013, "chime": 1008, "swoosh": 1001, "tock": 1105,
                                            "horn": 1033, "glass": 1054]
        if let id = ids[s] { AudioServicesPlaySystemSound(id) }
    }

    private func playFile(_ raw: String, ext: String) {
        guard let path = ExtensionHost.insideFolder(raw), !path.isEmpty else {
            notify("Sound not found: \(raw) (only files of the folder or of Files › Idle › Extensions).")
            return
        }
        if let d = ws?.previewData(path) {
            player = try? AVAudioPlayer(data: d)
        } else if let u = mediaURL(path, ext: ext) {
            player = try? AVAudioPlayer(contentsOf: u)
        } else {
            notify("Sound not found: \(path). Put it in Files › Idle › Extensions › \(ExtensionHost.folderName(ext)) (or in your folder).")
            return
        }
        player?.play()
    }
    
    // MARK: Files of the extensions (Files › Idle › Extensions)
    
    // Sounds, images and other files the extensions use, in the app's folder shown in the Files app.
    // Every installed extension has its own subfolder, named like the extension.
    static var filesRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Extensions", isDirectory: true)
    }
    
    static func folderName(_ extName: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let clean = extName.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "Extension" : clean
    }
    
    // Where a file asked by an extension is: 1) the open folder, 2) the extension's own folder,
    // 3) the top of Files › Idle › Extensions (the name alone is also tried, so "sounds/error.mp3" is found
    // even if error.mp3 was put directly in the folder)
    func mediaURL(_ raw: String, ext: String) -> URL? {
        // never outside the folder or Files › Idle › Extensions
        guard let path = ExtensionHost.insideFolder(raw), !path.isEmpty else { return nil }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        func file(_ u: URL) -> URL? {
            fm.fileExists(atPath: u.path, isDirectory: &isDir) && !isDir.boolValue ? u : nil
        }
        if let w = ws, let u = file(w.absoluteURL(path)) { return u }
        let own = ExtensionHost.filesRoot.appendingPathComponent(ExtensionHost.folderName(ext), isDirectory: true)
        let short = (path as NSString).lastPathComponent
        for base in [own, ExtensionHost.filesRoot] {
            if let u = file(base.appendingPathComponent(path)) { return u }
            if short != path, let u = file(base.appendingPathComponent(short)) { return u }
        }
        return nil
    }
    
    // Creates the folder of every installed extension (and a short README), so they're ready in Files
    func prepareFilesFolders() {
        let root = ExtensionHost.filesRoot
        let names = installed.map(\.name)
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
            let readme = root.appendingPathComponent("README.txt")
            if !fm.fileExists(atPath: readme.path) {
                let text = """
                Files of the Idle Pro extensions

                Every installed extension has its own folder here. Put in it the files the extension uses,
                for example a sound: Error Sound › error.mp3, Bruh Sound Effect › bruh.mp3.
                In the extension's settings, write just the file name (or the path inside its folder).
                A file in your project folder works too, and it's used first.
                Files put directly here (not in a subfolder) can be used by every extension.
                """
                try? Data(text.utf8).write(to: readme, options: .atomic)
            }
            for n in names {
                try? fm.createDirectory(at: root.appendingPathComponent(ExtensionHost.folderName(n), isDirectory: true),
                                        withIntermediateDirectories: true)
            }
        }
    }

    func notify(_ s: String) { ws?.notice = s }
}

// MARK: - The Marketplace (extensions included in the app)

enum ExtensionGallery {
    static let all: [ExtensionManifest] = sources.map { ExtensionManifest.parse($0, fallbackID: "unknown") }
    static let byID: [String: ExtensionManifest] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    // The template of "New Extension…"
    static let template = """
    // @name My Extension
    // @id me.my-extension
    // @description What it does
    // @version 0.0.1
    // @icon sparkles
    // @color #C586C0
    // (to use fetch, add for example: // @permission network api.github.com)

    // activate runs when the extension starts: "idle" is the API of the app.
    // Every extension runs in its own Web Worker: a loop that never ends stops only it, and it sees only the open folder.
    function activate(idle, context) {
        // a command in the Command Palette (⇧⌘P); it returns a Disposable
        context.subscriptions.push(idle.commands.registerCommand("myExtension.hello", "My Extension: Say Hello", async function () {
            const name = await idle.window.showInputBox({ prompt: "Your name?" });
            if (name) idle.window.showInformationMessage("Hello " + name + " from " + idle.editor.getFileName());
        }));

        // something happens when a program finishes
        idle.onDidRunFinish(function (run) {
            if (!run.success) {
                idle.audio.play("error");          // error, success, ding, click, alert, tweet, pop
                console.log("Error on line " + run.line + ": " + run.error);
            }
        });

        // a text in the status bar
        idle.window.setStatusBarItem("hello", "✨ Hi", "My Extension", "myExtension.hello");
    }

    // Events (each returns a Disposable): idle.onDidSave(f), idle.onDidChangeText(f), idle.onDidChangeActiveEditor(f),
    // idle.onDidRunFinish(f), idle.onDidType(f), idle.onDidTapPet(f), idle.config.onDidChange(f), idle.focus.onDidChange(f).
    // Editor: getText() / setText(t) / insertText(t) / getSelection() / getCursorLine() / getFileName() / getLanguage(),
    //   replaceSelection(t), goToLine(n), open(path, line), setDecorations(file, [{line, text, color}]);
    //   with Promises: await idle.editor.text(), selection(), cursorLine().
    // Workspace (only the open folder): files(), read(path), name(); await idle.workspace.readFile(path), listFiles(), exists(path);
    //   with // @permission files.write: await writeFile(path, text), createFile(path, text), rename(from, to), createFolder(path),
    //   deleteFile(path) (the user confirms every time); idle.workspace.onDidChangeFiles(f({created, deleted, changed})).
    // Window: showInformationMessage(m), await showQuickPick(items, {placeHolder}), await showInputBox({prompt, value}),
    //   setStatusBarItem(id, text, tooltip, command) / removeStatusBarItem(id), confetti(), effect("confetti" | "fireworks" | "shake" | "sparks"),
    //   showPet("dog" | "cat" | "fox" | "duck" | an emoji, "Name") / petSay(text) / petJump() / petReact(mood) / hidePet().
    // Other: idle.commands.executeCommand("idle.run" | "idle.save" | "idle.stop" | "idle.debug" | your command),
    //   idle.audio.play(name) / playFile("bruh.mp3") / hasFile(name) / speak(text, "it-IT"), idle.haptic("success"),
    //   idle.storage.get(k) / set(k, v), idle.text.misspelled(text, "en"), idle.focus.name(),
    //   idle.config.get(key) for your settings:  // @setting key bool | number | text | choice:a,b,c = default | Description
    //   fetch(url) only for the domains of your // @permission network lines; setTimeout, setInterval.
    // Interface: idle.window.createWebviewView(id, {title, location: "sidebar" | "panel", icon: "<SF Symbol>"}) →
    //   view.html = "<h1>…</h1>", view.postMessage(m), view.onDidReceiveMessage(f); in the page: acquireIdleApi().postMessage(m),
    //   window.addEventListener("message", e => e.data); colors of the theme: var(--idle-foreground), var(--idle-accent)…
    //   idle.window.createTreeView(id, {title, location, icon}) → setItems([{id, label, description, icon, command, children}]),
    //   onDidSelect(f); idle.window.addButton({id, location: "editor" | "view:<view id>", icon, tooltip, command, language});
    //   idle.menus.addItem({id, location: "editor/more" | "explorer/context" | "view:<view id>", title, command, files: ["pdf"]});
    //   idle.window.createOutputChannel(name) → appendLine(t), clear(), show().
    // Editor: idle.languages.createDiagnosticCollection(name).set(file, [{line, col, message, severity, fixes: [{title, line, text}]}]);
    //   registerCompletionItemProvider("python", ctx => [{label, insertText, detail}]); registerHoverProvider(lang, ctx => "text");
    //   registerDocumentFormattingProvider(lang, ctx => newText). Languages: "python", "javascript", "md", "*"…
    // deactivate() (optional) runs when it stops. Save: Idle Pro restarts it by itself (auto reload).
    """
    // the sources are in ExtensionLibrary.swift
}
