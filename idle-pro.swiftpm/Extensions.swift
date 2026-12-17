import SwiftUI
import JavaScriptCore
import AudioToolbox
import AVFoundation

// MARK: - Extensions (like VS Code's, written in JavaScript)
// An extension is a JavaScript file with a few header lines (// @name, // @id…) and a function
// activate(idle). It runs in its own JavaScript engine (JavaScriptCore) and talks to the app through the
// "idle" object: events (a program finished, a file saved, the text changed), the editor, the status bar,
// commands for the Command Palette, messages, sounds, haptics, timers. The Marketplace has ready-made ones;
// your own can live in the folder (extensions/*.js) and be reloaded while you write them.

extension Notification.Name {
    // userInfo: file, success (Bool), error (String), line (Int)
    static let programFinished = Notification.Name("idle.programFinished")
    // userInfo: files ([String])
    static let workspaceSaved = Notification.Name("idle.workspaceSaved")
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

    // reads the header: // @name …, // @id …, // @description …, // @setting …
    static func parse(_ source: String, fallbackID: String) -> ExtensionManifest {
        var f: [String: String] = [:]
        var settings: [ExtSetting] = []
        for line in source.components(separatedBy: "\n").prefix(60) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("// @") else { continue }
            let body = t.dropFirst(4)
            guard let sp = body.firstIndex(of: " ") else { continue }
            let key = String(body[..<sp])
            let value = body[sp...].trimmingCharacters(in: .whitespaces)
            if key == "setting" {
                if let s = ExtSetting.parse(value) { settings.append(s) }
            } else {
                f[key] = value
            }
        }
        return ExtensionManifest(id: f["id"] ?? fallbackID, name: f["name"] ?? fallbackID,
                                 description: f["description"] ?? "", author: f["author"] ?? "You",
                                 version: f["version"] ?? "0.0.1", icon: f["icon"] ?? "puzzlepiece.extension",
                                 color: UInt32(f["color"].flatMap { Hex.parse($0) } ?? 0x0078D4), source: source,
                                 settings: settings)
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
    let onDone: (String?) -> Void
    init(prompt: String, value: String, onDone: @escaping (String?) -> Void) {
        self.prompt = prompt
        self.value = value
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

final class ExtensionHost: ObservableObject {
    static let shared = ExtensionHost()

    @Published private(set) var installedIDs: [String] = []          // from the Marketplace
    @Published private(set) var disabled: Set<String> = []
    @Published private(set) var local: [ExtensionManifest] = []      // extensions/*.js of the folder
    @Published private(set) var downloaded: [ExtensionManifest] = [] // installed from a link (kept in the app)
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
    private var decorations: [String: [String: [Int: InlineNote]]] = [:]   // extension → file → line → note
    private var petBubbleWork: DispatchWorkItem?

    weak var ws: Workspace?
    weak var editor: EditorController?
    var log: ((String, OutLine.Kind) -> Void)?
    var openFile: ((String, Int?) -> Void)?

    private var contexts: [String: JSContext] = [:]
    private var listeners: [String: [(String, JSValue)]] = [:]       // event → (extension, function)
    private var commandFns: [String: JSValue] = [:]
    private var timers: [Int: Timer] = [:]
    private var timerOwner: [Int: String] = [:]
    private var nextTimer = 1
    private var changeWork: DispatchWorkItem?
    private var petOwner = ""
    private var lastActive: String?
    private let speech = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private let installedKey = "ext.installed.v1"
    private let disabledKey = "ext.disabled.v1"

    private init() {
        LaunchGuard.mark("extensions (loading)")
        installedIDs = UserDefaults.standard.stringArray(forKey: installedKey) ?? []
        downloaded = ExtensionHost.loadDownloaded()
        disabled = Set(UserDefaults.standard.stringArray(forKey: disabledKey) ?? [])
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(programFinished(_:)), name: .programFinished, object: nil)
        nc.addObserver(self, selector: #selector(saved(_:)), name: .workspaceSaved, object: nil)
        nc.addObserver(self, selector: #selector(textChanged(_:)), name: .workspaceTextChanged, object: nil)
    }

    // MARK: Install, enable, reload

    var installed: [ExtensionManifest] {
        installedIDs.compactMap { id in ExtensionGallery.byID[id] } + downloaded + local
    }

    // the manifest of an extension by its id (settings are read at every keystroke by some of them)
    func manifest(_ id: String) -> ExtensionManifest? {
        ExtensionGallery.byID[id] ?? downloaded.first { $0.id == id } ?? local.first { $0.id == id }
    }

    enum Kind { case gallery, downloaded, workspace }
    func kind(of id: String) -> Kind {
        if downloaded.contains(where: { $0.id == id }) { return .downloaded }
        if ExtensionGallery.all.contains(where: { $0.id == id }) { return .gallery }
        return .workspace
    }

    func isInstalled(_ id: String) -> Bool {
        installedIDs.contains(id) || local.contains { $0.id == id } || downloaded.contains { $0.id == id }
    }

    // MARK: Install from a link (a .js on GitHub, a Gist, any web page that serves the file)

    private static var downloadsDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Extensions", isDirectory: true)
    }

    private static func loadDownloaded() -> [ExtensionManifest] {
        let dir = downloadsDir
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "js" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { u in
            guard let s = try? String(contentsOf: u, encoding: .utf8) else { return nil }
            return ExtensionManifest.parse(s, fallbackID: "url." + u.deletingPathExtension().lastPathComponent)
        }
    }

    // github.com/…/blob/… → the raw file
    static func rawURL(_ s: String) -> URL? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.hasPrefix("http") { t = "https://" + t }
        if t.contains("://github.com/"), t.contains("/blob/") {
            t = t.replacingOccurrences(of: "://github.com/", with: "://raw.githubusercontent.com/")
                .replacingOccurrences(of: "/blob/", with: "/")
        }
        return URL(string: t)
    }

    // nil = installed; otherwise what went wrong
    @MainActor
    func install(from link: String) async -> String? {
        guard let u = ExtensionHost.rawURL(link), u.scheme == "https" || u.scheme == "http" else {
            return "That isn't a web address."
        }
        do {
            let (data, resp) = try await URLSession.shared.data(from: u)
            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                return "The page answered \(h.statusCode)."
            }
            guard let text = String(data: data, encoding: .utf8), text.contains("function activate") else {
                return "That file isn't an Idle Pro extension (it needs a function activate(idle))."
            }
            let m = ExtensionManifest.parse(text, fallbackID: "url." + u.deletingPathExtension().lastPathComponent)
            let safe = m.id.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? String($0) : "_" }.joined()
            let dir = ExtensionHost.downloadsDir
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: dir.appendingPathComponent(safe + ".js"), options: .atomic)
            downloaded = ExtensionHost.loadDownloaded()
            disabled.remove(m.id)
            if let fresh = downloaded.first(where: { $0.id == m.id }) { activate(fresh) }
            notify("Installed \(m.name).")
            return nil
        } catch {
            return error.localizedDescription
        }
    }
    func isEnabled(_ id: String) -> Bool { isInstalled(id) && !disabled.contains(id) }

    func install(_ m: ExtensionManifest) {
        guard !installedIDs.contains(m.id) else { return }
        installedIDs.append(m.id)
        UserDefaults.standard.set(installedIDs, forKey: installedKey)
        prepareFilesFolders()
        activate(m)
    }

    func uninstall(_ id: String) {
        deactivate(id)
        if let m = downloaded.first(where: { $0.id == id }) {
            let dir = ExtensionHost.downloadsDir
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for f in files where f.pathExtension == "js" {
                if let s = try? String(contentsOf: f, encoding: .utf8),
                   ExtensionManifest.parse(s, fallbackID: "url." + f.deletingPathExtension().lastPathComponent).id == m.id {
                    try? FileManager.default.removeItem(at: f)
                }
            }
            downloaded = ExtensionHost.loadDownloaded()
        }
        installedIDs.removeAll { $0 == id }
        UserDefaults.standard.set(installedIDs, forKey: installedKey)
    }

    func setEnabled(_ id: String, _ on: Bool) {
        if on { disabled.remove(id) } else { disabled.insert(id) }
        UserDefaults.standard.set(Array(disabled), forKey: disabledKey)
        if on, let m = installed.first(where: { $0.id == id }) { activate(m) } else { deactivate(id) }
    }

    // Starts every enabled extension (and the ones in the folder's extensions/ directory)
    func startAll() {
        for id in Array(contexts.keys) { deactivate(id) }
        local = loadLocal()
        for m in installed where !disabled.contains(m.id) { activate(m) }
        prepareFilesFolders()
    }

    private func loadLocal() -> [ExtensionManifest] {
        guard let ws = ws else { return [] }
        return ws.names.filter { $0.hasPrefix("extensions/") && Workspace.ext($0) == "js" }.sorted().map { p in
            ExtensionManifest.parse(ws.readText(p), fallbackID: "local." + Workspace.displayName(p))
        }
    }

    // "Developer: Reload Extensions" (after editing your own)
    func reload() {
        startAll()
        notify("Extensions reloaded: \(contexts.count) active.")
    }

    // MARK: Settings of the extensions

    func configValue(_ ext: String, _ s: ExtSetting) -> String {
        UserDefaults.standard.string(forKey: "ext.cfg.\(ext).\(s.key)") ?? s.defaultValue
    }

    func setConfig(_ ext: String, _ key: String, _ value: String) {
        UserDefaults.standard.set(value, forKey: "ext.cfg.\(ext).\(key)")
        configVersion += 1
        for (owner, fn) in listeners["config"] ?? [] where owner == ext { fn.call(withArguments: [key]) }
    }

    func resetConfig(_ ext: String, _ s: ExtSetting) { setConfig(ext, s.key, s.defaultValue) }

    // "Customize Code…": a copy in extensions/ of the folder, to change freely (the original is turned off)
    func customize(_ m: ExtensionManifest) -> (String, String)? {
        guard ws != nil else { return nil }
        let newID = m.id + ".custom"
        let src = m.source.replacingOccurrences(of: "// @id " + m.id, with: "// @id " + newID)
            .replacingOccurrences(of: "// @name " + m.name, with: "// @name " + m.name + " (custom)")
        setEnabled(m.id, false)
        return ("extensions/" + m.id.replacingOccurrences(of: ".", with: "-") + "-custom.js", src)
    }

    // MARK: The JavaScript engine of one extension

    private func activate(_ m: ExtensionManifest) {
        LaunchGuard.mark("extension " + m.name)
        let t0 = CFAbsoluteTimeGetCurrent()
        defer {
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            if ms >= 15 { Perf.note("Extension \(m.name) started in \(Int(ms)) ms") }
        }
        deactivate(m.id)
        guard let ctx = JSContext() else { return }
        let extID = m.id
        let name = m.name
        ctx.name = name
        ctx.exceptionHandler = { [weak self] _, ex in
            self?.log?("[\(name)] \(ex?.toString() ?? "error")", .err)
        }
        contexts[extID] = ctx
        installAPI(ctx, extID, name)
        ctx.evaluateScript(m.source, withSourceURL: URL(string: "ext://\(extID).js"))
        if let act = ctx.objectForKeyedSubscript("activate"), act.isObject {
            act.call(withArguments: [ctx.objectForKeyedSubscript("idle") as Any])
        }
    }

    private func deactivate(_ id: String) {
        guard let ctx = contexts.removeValue(forKey: id) else { return }
        if let d = ctx.objectForKeyedSubscript("deactivate"), d.isObject { d.call(withArguments: []) }
        for (e, list) in listeners { listeners[e] = list.filter { $0.0 != id } }
        let mine = commands.filter { $0.ext == id }.map(\.id)
        for c in mine { commandFns[c] = nil }
        commands.removeAll { $0.ext == id }
        statusItems.removeAll { $0.id.hasPrefix(id + ":") }
        for (t, owner) in timerOwner where owner == id {
            timers[t]?.invalidate()
            timers[t] = nil
            timerOwner[t] = nil
        }
        if decorations.removeValue(forKey: id) != nil { mergeNotes() }
        if pet != nil, petOwner == id { pet = nil }
    }

    private func installAPI(_ ctx: JSContext, _ extID: String, _ extName: String) {
        let idle = JSValue(newObjectIn: ctx)!
        func obj() -> JSValue { JSValue(newObjectIn: ctx)! }
        // a Swift block becomes a JavaScript function
        func set<T>(_ o: JSValue, _ key: String, _ block: T) {
            o.setObject(unsafeBitCast(block, to: AnyObject.self), forKeyedSubscript: key as NSString)
        }

        // console → OUTPUT
        let console = obj()
        let logFn: @convention(block) () -> Void = { [weak self] in
            let args = JSContext.currentArguments() as? [JSValue] ?? []
            self?.log?("[\(extName)] " + args.map { $0.toString() ?? "" }.joined(separator: " "), .out)
        }
        let errFn: @convention(block) () -> Void = { [weak self] in
            let args = JSContext.currentArguments() as? [JSValue] ?? []
            self?.log?("[\(extName)] " + args.map { $0.toString() ?? "" }.joined(separator: " "), .err)
        }
        set(console, "log", logFn); set(console, "info", logFn); set(console, "warn", errFn); set(console, "error", errFn)
        ctx.setObject(console, forKeyedSubscript: "console" as NSString)

        // events
        func on(_ event: String) -> @convention(block) (JSValue) -> Void {
            { [weak self] fn in self?.listeners[event, default: []].append((extID, fn)) }
        }
        set(idle, "onDidRunFinish", on("run"))
        set(idle, "onDidSave", on("save"))
        set(idle, "onDidChangeText", on("change"))
        set(idle, "onDidChangeActiveEditor", on("active"))
        set(idle, "onDidType", on("type"))
        set(idle, "onDidTapPet", on("pet"))

        // window
        let window = obj()
        let info: @convention(block) (String) -> Void = { [weak self] s in self?.notify(s) }
        set(window, "showInformationMessage", info)
        set(window, "showErrorMessage", info)
        let pick: @convention(block) (JSValue, String, JSValue) -> Void = { [weak self] items, placeholder, fn in
            let list = (items.toArray() ?? []).map { "\($0)" }
            self?.quickPick = ExtQuickPick(placeholder: placeholder, items: list) { i in
                fn.call(withArguments: [i.map { $0 as Any } ?? NSNull()])
            }
        }
        set(window, "showQuickPick", pick)
        let status: @convention(block) (String, String, String, String) -> Void = { [weak self] id, text, tooltip, command in
            guard let self = self else { return }
            let full = extID + ":" + id
            let item = ExtStatusItem(id: full, text: text, tooltip: tooltip,
                                     command: command.isEmpty || command == "undefined" ? nil : command)
            if let i = self.statusItems.firstIndex(where: { $0.id == full }) {
                if self.statusItems[i] != item { self.statusItems[i] = item }
            } else {
                self.statusItems.append(item)
            }
        }
        set(window, "setStatusBarItem", status)
        let removeStatus: @convention(block) (String) -> Void = { [weak self] id in
            // only when it's there: removing nothing would still redraw the window
            guard let self = self, self.statusItems.contains(where: { $0.id == extID + ":" + id }) else { return }
            self.statusItems.removeAll { $0.id == extID + ":" + id }
        }
        set(window, "removeStatusBarItem", removeStatus)
        let confetti: @convention(block) () -> Void = { [weak self] in self?.confetti += 1 }
        set(window, "confetti", confetti)
        // "confetti", "fireworks", "shake", "sparks" (at the cursor)
        let effect: @convention(block) (String) -> Void = { [weak self] name in self?.effect(name) }
        set(window, "effect", effect)
        let showPet: @convention(block) (String, String) -> Void = { [weak self] emoji, name in
            self?.pet = emoji
            self?.petName = name == "undefined" ? "" : name
            self?.petOwner = extID
        }
        set(window, "showPet", showPet)
        let hidePet: @convention(block) () -> Void = { [weak self] in
            if self?.petOwner == extID { self?.pet = nil }
        }
        set(window, "hidePet", hidePet)
        let say: @convention(block) (String) -> Void = { [weak self] text in self?.petSay(text) }
        set(window, "petSay", say)
        let jump: @convention(block) () -> Void = { [weak self] in self?.petJump += 1 }
        set(window, "petJump", jump)
        // "happy", "sad", "sleep", "wake", "love"
        let react: @convention(block) (String) -> Void = { [weak self] mood in self?.petReact(mood) }
        set(window, "petReact", react)
        let ball: @convention(block) () -> Void = { [weak self] in self?.petReact("ball") }
        set(window, "petThrowBall", ball)
        let input: @convention(block) (String, String, JSValue) -> Void = { [weak self] prompt, value, fn in
            self?.inputBox = ExtInput(prompt: prompt, value: value == "undefined" ? "" : value) { text in
                fn.call(withArguments: [text.map { $0 as Any } ?? NSNull()])
            }
        }
        set(window, "showInputBox", input)
        idle.setObject(window, forKeyedSubscript: "window" as NSString)

        // settings of this extension (its // @setting lines)
        let config = obj()
        let cfgGet: @convention(block) (String) -> Any = { [weak self] key in
            guard let self = self,
                  let m = self.manifest(extID),
                  let s = m.settings.first(where: { $0.key == key }) else { return NSNull() }
            let v = self.configValue(extID, s)
            switch s.kind {
            case .bool: return v == "true"
            case .number: return Double(v) ?? 0
            default: return v
            }
        }
        set(config, "get", cfgGet)
        set(config, "onDidChange", on("config"))
        idle.setObject(config, forKeyedSubscript: "config" as NSString)

        // the Focus that is on ("" when none): idle.focus.name(), idle.focus.onDidChange(f)
        let focusObj = obj()
        let focusName: @convention(block) () -> String = { FocusStore.shared.active?.displayName ?? "" }
        set(focusObj, "name", focusName)
        set(focusObj, "onDidChange", on("focus"))
        idle.setObject(focusObj, forKeyedSubscript: "focus" as NSString)

        // words to check: the misspelled ones (iOS spell checker); lang "en" or "it"
        let textObj = obj()
        let misspelled: @convention(block) (String, String) -> [String] = { text, lang in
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
                // (an Italian comment isn't full of "mistakes" any more)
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
        set(textObj, "misspelled", misspelled)
        idle.setObject(textObj, forKeyedSubscript: "text" as NSString)

        // commands (Command Palette)
        let commandsObj = obj()
        let register: @convention(block) (String, String, JSValue) -> Void = { [weak self] id, title, fn in
            guard let self = self else { return }
            self.commandFns[id] = fn
            self.commands.removeAll { $0.id == id }
            self.commands.append(ExtCommand(id: id, title: title, ext: extID))
        }
        set(commandsObj, "registerCommand", register)
        let execute: @convention(block) (String) -> Void = { [weak self] id in
            // the commands of the app: idle.run, idle.save, idle.stop, idle.debug
            switch id {
            case "idle.run": AppCommand.run.send()
            case "idle.save": AppCommand.save.send()
            case "idle.stop": AppCommand.stop.send()
            case "idle.debug": AppCommand.debug.send()
            default: self?.run(command: id)
            }
        }
        set(commandsObj, "executeCommand", execute)
        idle.setObject(commandsObj, forKeyedSubscript: "commands" as NSString)

        // editor
        let editorObj = obj()
        let getText: @convention(block) () -> String = { [weak self] in
            guard let ws = self?.ws, let n = ws.activeName else { return "" }
            return ws.content(of: n)
        }
        set(editorObj, "getText", getText)
        let getFile: @convention(block) () -> String = { [weak self] in self?.ws?.activeName ?? "" }
        set(editorObj, "getFileName", getFile)
        let getLang: @convention(block) () -> String = { [weak self] in
            self?.ws?.activeName.map { SyntaxLanguage.of($0).rawValue } ?? ""
        }
        set(editorObj, "getLanguage", getLang)
        let replaceAll: @convention(block) (String) -> Void = { [weak self] text in
            guard let ws = self?.ws, let n = ws.activeName else { return }
            ws.binding(for: n).wrappedValue = text
        }
        set(editorObj, "setText", replaceAll)
        let insert: @convention(block) (String) -> Void = { [weak self] text in
            let ed = self?.editor
            MainActor.assumeIsolated { ed?.textView?.insertText(text) }
        }
        set(editorObj, "insertText", insert)
        let selection: @convention(block) () -> String = { [weak self] in
            let ed = self?.editor
            return MainActor.assumeIsolated { () -> String in
                guard let tv = ed?.textView, let r = tv.selectedTextRange else { return "" }
                return tv.text(in: r) ?? ""
            }
        }
        set(editorObj, "getSelection", selection)
        let cursorLine: @convention(block) () -> Int = { [weak self] in self?.editor?.cursor.line ?? 1 }
        set(editorObj, "getCursorLine", cursorLine)
        let replaceSel: @convention(block) (String) -> Void = { [weak self] text in
            let ed = self?.editor
            MainActor.assumeIsolated {
                guard let tv = ed?.textView, let r = tv.selectedTextRange else { return }
                tv.replace(r, withText: text)
            }
        }
        set(editorObj, "replaceSelection", replaceSel)
        let goLine: @convention(block) (Int) -> Void = { [weak self] line in
            guard let self = self, let f = self.ws?.activeName else { return }
            self.openFile?(f, max(1, line))
        }
        set(editorObj, "goToLine", goLine)
        // [{line, text, color: "#F14C4C"}] next to the lines of a file (Error Lens…); [] removes them
        let decorations: @convention(block) (String, JSValue) -> Void = { [weak self] file, list in
            guard let self = self else { return }
            var map: [Int: InlineNote] = [:]
            for item in list.toArray() ?? [] {
                guard let d = item as? [String: Any], let line = (d["line"] as? NSNumber)?.intValue else { continue }
                let color = (d["color"] as? String).flatMap { Hex.parse($0) } ?? 0xF14C4C
                map[line] = InlineNote(text: d["text"] as? String ?? "", color: color)
            }
            var mine = self.decorations[extID] ?? [:]
            if mine[file] == map || (mine[file] == nil && map.isEmpty) { return }
            mine[file] = map.isEmpty ? nil : map
            self.decorations[extID] = mine
            self.mergeNotes()
        }
        set(editorObj, "setDecorations", decorations)
        let open: @convention(block) (String, Int) -> Void = { [weak self] path, line in
            self?.openFile?(path, line > 0 ? line : nil)
        }
        set(editorObj, "open", open)
        idle.setObject(editorObj, forKeyedSubscript: "editor" as NSString)

        // workspace
        let wsObj = obj()
        let files: @convention(block) () -> [String] = { [weak self] in self?.ws?.names ?? [] }
        set(wsObj, "files", files)
        let read: @convention(block) (String) -> String = { [weak self] p in self?.ws?.readText(p) ?? "" }
        set(wsObj, "read", read)
        let folder: @convention(block) () -> String = { [weak self] in self?.ws?.folderTitle ?? "" }
        set(wsObj, "name", folder)
        idle.setObject(wsObj, forKeyedSubscript: "workspace" as NSString)

        // sounds, voice, haptics
        let audio = obj()
        let play: @convention(block) (String) -> Void = { [weak self] s in self?.playSound(s) }
        set(audio, "play", play)
        let playFile: @convention(block) (String) -> Void = { [weak self] p in self?.playFile(p, ext: extName) }
        set(audio, "playFile", playFile)
        // hasFile("bruh.mp3"): the file is in the folder or in Files › Idle › Extensions (any kind of file:
        // idle.workspace.files() lists only text files, so an .mp3 was never found there)
        let hasFile: @convention(block) (String) -> Bool = { [weak self] p in self?.mediaURL(p, ext: extName) != nil }
        set(audio, "hasFile", hasFile)
        // speak(text, "it-IT"): the language is optional (English by default)
        let speak: @convention(block) (String, String) -> Void = { [weak self] s, lang in
            let u = AVSpeechUtterance(string: s)
            u.voice = AVSpeechSynthesisVoice(language: lang == "undefined" || lang.isEmpty ? "en-US" : lang)
            self?.speech.speak(u)
        }
        set(audio, "speak", speak)
        idle.setObject(audio, forKeyedSubscript: "audio" as NSString)
        let haptic: @convention(block) (String) -> Void = { kind in
            MainActor.assumeIsolated {
                let g = UINotificationFeedbackGenerator()
                g.notificationOccurred(kind == "error" ? .error : kind == "warning" ? .warning : .success)
            }
        }
        set(idle, "haptic", haptic)

        // timers
        let addTimer: @convention(block) (JSValue, Double, Bool) -> Int = { [weak self] fn, ms, repeats in
            guard let self = self else { return 0 }
            let id = self.nextTimer
            self.nextTimer += 1
            let t = Timer.scheduledTimer(withTimeInterval: max(0.01, ms / 1000), repeats: repeats) { [weak self] _ in
                fn.call(withArguments: [])
                if !repeats {
                    self?.timers[id] = nil
                    self?.timerOwner[id] = nil
                }
            }
            self.timers[id] = t
            self.timerOwner[id] = extID
            return id
        }
        set(idle, "_timer", addTimer)
        let clear: @convention(block) (Int) -> Void = { [weak self] id in
            self?.timers[id]?.invalidate()
            self?.timers[id] = nil
            self?.timerOwner[id] = nil
        }
        set(idle, "clearTimer", clear)

        // storage (per extension, kept between launches)
        let storage = obj()
        let get: @convention(block) (String) -> String = { key in
            UserDefaults.standard.string(forKey: "ext.store.\(extID).\(key)") ?? ""
        }
        let put: @convention(block) (String, String) -> Void = { key, value in
            UserDefaults.standard.set(value, forKey: "ext.store.\(extID).\(key)")
        }
        set(storage, "get", get)
        set(storage, "set", put)
        idle.setObject(storage, forKeyedSubscript: "storage" as NSString)

        ctx.setObject(idle, forKeyedSubscript: "idle" as NSString)
        // setTimeout / setInterval like in the browser
        ctx.evaluateScript("""
        idle.setTimeout = function (f, ms) { return idle._timer(f, ms || 0, false); };
        idle.setInterval = function (f, ms) { return idle._timer(f, ms || 0, true); };
        var setTimeout = idle.setTimeout, setInterval = idle.setInterval;
        var clearTimeout = idle.clearTimer, clearInterval = idle.clearTimer;
        """)
    }

    // MARK: Events → the extensions

    private func emit(_ event: String, _ arg: Any) {
        for (_, fn) in listeners[event] ?? [] { fn.call(withArguments: [arg]) }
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
            for f in files { self?.emit("save", f) }
        }
    }

    @objc private func textChanged(_ n: Notification) {
        let file = n.object as? String ?? ""
        lastActivity = Date()
        if !(listeners["type"] ?? []).isEmpty { emit("type", file) }
        changeWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.emit("change", file) }
        changeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    // the open file changed (ContentView calls it)
    func activeChanged(_ file: String?) {
        guard file != lastActive else { return }
        lastActive = file
        emit("active", file ?? "")
    }

    func run(command id: String) {
        guard let fn = commandFns[id] else { return }
        fn.call(withArguments: [])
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

    private func playFile(_ path: String, ext: String) {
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
    func mediaURL(_ path: String, ext: String) -> URL? {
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

    private func notify(_ s: String) { ws?.notice = s }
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

    // activate runs when the extension starts: "idle" is the API of the app
    function activate(idle) {
        // a command in the Command Palette (⇧⌘P)
        idle.commands.registerCommand("myExtension.hello", "My Extension: Say Hello", function () {
            idle.window.showInformationMessage("Hello from " + idle.editor.getFileName());
        });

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

    // Other APIs: idle.onDidSave(f), idle.onDidChangeText(f), idle.onDidChangeActiveEditor(f),
    // idle.editor.getText() / setText(t) / insertText(t) / getSelection() / getCursorLine() / open(path, line),
    // idle.editor.setDecorations(file, [{line, text, color}]), idle.workspace.files() / read(path),
    // idle.window.showQuickPick(items, placeholder, f), idle.window.confetti(), idle.audio.speak(text),
    // idle.audio.playFile("bruh.mp3") (the folder, then Files › Idle › Extensions › <this extension>), idle.audio.hasFile(name),
    // idle.haptic("success"), idle.storage.get(k) / set(k, v),
    // idle.window.effect("confetti" | "fireworks" | "shake" | "sparks"), idle.window.showInputBox(prompt, value, f),
    // idle.window.showPet("dog" | "cat" | "fox" | "duck" | an emoji, "Name") / petSay(text) / petJump() / hidePet(),
    // idle.window.petReact("happy" | "sad" | "sleep" | "wake" | "treat") / petThrowBall(), idle.onDidTapPet(f), idle.onDidType(f),
    // idle.editor.replaceSelection(t) / goToLine(n), idle.text.misspelled(text, "en"),
    // idle.commands.executeCommand("idle.run" | "idle.save" | "idle.stop" | "idle.debug"),
    // idle.focus.name() / onDidChange(f): the Focus that is on ("" = none),
    // idle.config.get(key) / onDidChange(f) for your settings:
    //     // @setting key bool | number | text | choice:a,b,c = default | Description
    // setTimeout, setInterval. Save, then run "Developer: Reload Extensions".
    """
    // the sources are in ExtensionLibrary.swift
}
