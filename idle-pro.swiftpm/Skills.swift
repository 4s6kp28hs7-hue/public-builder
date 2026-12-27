import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - The skills of the AIs (27 Dec): a folder with SKILL.md (name and description at the top, then the instructions)
// and, if it needs them, other files. The AI sees only names and descriptions, and reads the rest with use_skill when a
// question asks for it; the user chooses one with "/" or with the + of the chat.
//   Built in          SkillTexts.swift
//   Yours             Settings/Skills/<folder>/ in the app's folder of Files
//   Of the folder     .claude/skills/<folder>/ of the open folder, only if the folder is trusted (like its extensions)
// The same name twice: yours first, then the one of the folder, then the built-in one.

struct Skill: Identifiable, Equatable, Sendable {
    enum Origin: String, Sendable { case mine, folder, builtIn }
    let name: String
    let description: String
    let instructions: String
    let origin: Origin
    var dir = ""                         // the name of its folder
    var url: URL? = nil
    var files: [String] = []             // the other files, from its folder
    var id: String { origin.rawValue + "/" + (dir.isEmpty ? name : dir) }

    var originName: String {
        switch origin {
        case .mine: return "Yours"
        case .folder: return "This folder"
        case .builtIn: return "Built in"
        }
    }

    // MARK: Reading SKILL.md

    // "Code Review" → "code-review"
    static func slug(_ s: String) -> String {
        var out = ""
        for c in s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
            if c.isLetter || c.isNumber || c == "_" { out.append(c) } else if !out.hasSuffix("-") { out.append("-") }
        }
        return String(out.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(64))
    }

    // the lines between --- and ---: name and description, also in quotes or on more lines (> and |)
    static func parse(_ raw: String) -> (name: String?, description: String?, body: String) {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: "")
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return (nil, nil, text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var values: [String: String] = [:]
        var key = ""
        for l in lines[1..<end] {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            if !l.hasPrefix(" "), !l.hasPrefix("\t"), let c = t.firstIndex(of: ":") {
                key = String(t[..<c]).lowercased()
                let v = String(t[t.index(after: c)...]).trimmingCharacters(in: .whitespaces)
                values[key] = [">", "|", ">-", "|-", ">+", "|+"].contains(v) ? "" : v
            } else if !key.isEmpty {
                values[key] = [values[key] ?? "", t].filter { !$0.isEmpty }.joined(separator: " ")
            }
        }
        func clean(_ s: String?) -> String? {
            guard var v = s?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
            for q in ["\"", "'"] where v.count > 1 && v.hasPrefix(q) && v.hasSuffix(q) {
                v = String(v.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "''", with: "'")
            }
            return v.isEmpty ? nil : v
        }
        let body = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (clean(values["name"]), clean(values["description"]), body)
    }

    static func make(_ text: String, dir: String, origin: Origin, url: URL?, files: [String]) -> Skill? {
        let p = parse(text)
        let name = slug(p.name ?? dir)
        guard !name.isEmpty, !p.body.isEmpty || p.description != nil else { return nil }
        // without a description: its first line that isn't a title
        let first = p.body.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("#") }
        return Skill(name: name, description: String((p.description ?? first ?? "").prefix(1024)), instructions: p.body,
                     origin: origin, dir: dir, url: url, files: files)
    }

    static func text(name: String, description: String, instructions: String) -> String {
        let d = description.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'")
        return "---\nname: \(name)\ndescription: \"\(d)\"\n---\n\n" + instructions.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
}

@MainActor
final class SkillStore: ObservableObject {
    static let shared = SkillStore()

    @Published private(set) var skills: [Skill] = Skill.builtIn         // all of them, also the ones that are off
    @Published private(set) var waiting = 0                             // skills of a folder that isn't trusted
    // in the backup with the other settings ("set.")
    @Published private(set) var off: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "set.skills.off") ?? []) {
        didSet { UserDefaults.standard.set(off.sorted(), forKey: "set.skills.off") }
    }
    private var generation = 0
    private var observer: NSObjectProtocol?

    nonisolated static var folder: URL { SettingsFiles.folder.appendingPathComponent("Skills", isDirectory: true) }
    // what was deleted, until the app closes: Undo takes it from here
    nonisolated private static let trash = FileManager.default.temporaryDirectory.appendingPathComponent("SkillTrash", isDirectory: true)

    private init() {
        // edited in Files, or in another app
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SkillStore.shared.refresh() }
        }
        refresh()
    }

    var enabled: [Skill] { skills.filter { !off.contains($0.name) } }
    func isOn(_ s: Skill) -> Bool { !off.contains(s.name) }
    func find(_ name: String) -> Skill? { skills.first { $0.name == Skill.slug(name) } }

    func set(_ s: Skill, on: Bool) {
        if on { off.remove(s.name) } else { off.insert(s.name) }
        tellBridge()
    }

    // MARK: Reading them

    func refresh() { Task { await load() } }
    // from where there is no main actor (ExtensionHost)
    nonisolated static func reload() { Task { @MainActor in SkillStore.shared.refresh() } }

    func load() async {
        generation += 1
        let gen = generation
        let host = ExtensionHost.shared
        let place = host.ws?.absoluteURL(".claude/skills")
        let trusted = host.folderTrusted
        let (mine, local) = await Task.detached(priority: .userInitiated) { () -> ([Skill], [Skill]) in
            (SkillStore.scan(SkillStore.folder, .mine), place.map { SkillStore.scan($0, .folder) } ?? [])
        }.value
        guard gen == generation else { return }
        var out: [Skill] = []
        for s in mine + (trusted ? local : []) + Skill.builtIn where !out.contains(where: { $0.name == s.name }) { out.append(s) }
        waiting = trusted ? 0 : local.count
        guard out != skills else { return }
        skills = out
        tellBridge()
    }

    nonisolated private static func scan(_ root: URL, _ origin: Skill.Origin) -> [Skill] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return dirs.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.prefix(200).compactMap { d in
            guard (try? d.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true, let file = main(d),
                  let data = try? Data(contentsOf: file), data.count < 500_000 else { return nil }
            return Skill.make(String(decoding: data, as: UTF8.self), dir: d.lastPathComponent, origin: origin, url: d,
                              files: files(d).filter { $0.lowercased() != "skill.md" })
        }
    }

    // SKILL.md, also written skill.md
    nonisolated static func main(_ d: URL) -> URL? {
        ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).first { $0.lastPathComponent.lowercased() == "skill.md" }
    }

    nonisolated static func files(_ d: URL) -> [String] {
        let base = d.standardizedFileURL.path + "/"
        let walk = FileManager.default.enumerator(at: d, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        var out: [String] = []
        while let f = walk?.nextObject() as? URL, out.count < SkillImport.mostFiles {
            // not the links: they can point outside
            guard (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let p = f.standardizedFileURL.path
            if p.hasPrefix(base) { out.append(String(p.dropFirst(base.count))) }
        }
        return out.sorted()
    }

    // the text of SKILL.md for its tab
    func source(_ id: String) -> String {
        guard let s = skills.first(where: { $0.id == id }) else { return "" }
        if let u = s.url, let f = SkillStore.main(u), let t = try? String(contentsOf: f, encoding: .utf8) { return t }
        return Skill.text(name: s.name, description: s.description, instructions: s.instructions)
    }

    // nil: saved
    func save(_ id: String, _ text: String) -> String? {
        guard let s = skills.first(where: { $0.id == id }), let d = s.url else { return "This skill isn't there any more." }
        let p = Skill.parse(text)
        guard Skill.make(text, dir: s.dir, origin: s.origin, url: d, files: []) != nil else { return "Write the instructions of the skill first." }
        let f = SkillStore.main(d) ?? d.appendingPathComponent("SKILL.md")
        guard (try? text.write(to: f, atomically: true, encoding: .utf8)) != nil else { return "Couldn't save the skill." }
        refresh()
        return p.description == nil ? "Saved. Add a description between the two --- lines: the AI chooses the skill from it." : nil
    }

    // MARK: Making and deleting

    // why this name can't be used
    func problem(_ name: String) -> String? {
        let n = Skill.slug(name)
        if n.isEmpty { return "Write a name." }
        return skills.contains { $0.name == n && $0.origin == .mine } ? "You already have a skill with this name." : nil
    }

    // writes a skill of the user; one with the same name goes away (with Undo). Its id
    @discardableResult
    func add(name: String, text: String, files: [(String, Data)] = []) -> String? {
        let n = Skill.slug(name)
        guard !n.isEmpty else { return nil }
        let fm = FileManager.default
        if let old = skills.first(where: { $0.name == n && $0.origin == .mine }) { delete(old) }
        var dir = n
        var k = 2
        while fm.fileExists(atPath: SkillStore.folder.appendingPathComponent(dir).path) { dir = "\(n)-\(k)"; k += 1 }
        let d = SkillStore.folder.appendingPathComponent(dir, isDirectory: true)
        do {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try text.write(to: d.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            for (p, data) in files {
                guard let safe = Archive.safePath(p), safe.lowercased() != "skill.md" else { continue }
                let u = d.appendingPathComponent(safe)
                try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: u, options: .atomic)
            }
        } catch {
            try? fm.removeItem(at: d)
            AppNotifications.shared.post("Couldn't save the skill \(n): \(error.localizedDescription)")
            return nil
        }
        off.remove(n)
        if let s = Skill.make(text, dir: dir, origin: .mine, url: d, files: files.map(\.0).sorted()) {
            // on screen at once; the names are read again right after
            skills.removeAll { $0.name == s.name }
            skills.insert(s, at: 0)
        }
        refresh()
        return Skill.Origin.mine.rawValue + "/" + dir
    }

    // a skill of the user goes away, with Undo
    func delete(_ s: Skill) {
        guard s.origin == .mine, let from = s.url else { return }
        let fm = FileManager.default
        let kept = SkillStore.trash.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? fm.createDirectory(at: SkillStore.trash, withIntermediateDirectories: true)) != nil,
              (try? fm.moveItem(at: from, to: kept)) != nil else {
            AppNotifications.shared.post("Couldn't delete the skill \(s.name).")
            return
        }
        skills.removeAll { $0.id == s.id }
        refresh()
        let st = SettingsStore.shared
        guard st.undoDelete else { return }
        AppNotifications.shared.post("Deleted the skill \(s.name).", undo: UndoDelete(stored: kept.path, name: s.name) {
            var to = from
            var n = 2
            while fm.fileExists(atPath: to.path) { to = from.deletingLastPathComponent().appendingPathComponent("\(s.dir)-\(n)"); n += 1 }
            try? fm.moveItem(at: kept, to: to)
            AppNotifications.shared.clearUndo(kept.path)
            SkillStore.shared.refresh()
        }, seconds: Double(st.undoSeconds))
    }

    // a copy of a built-in skill, to change it
    func customize(_ s: Skill) -> String? {
        add(name: s.name, text: Skill.text(name: s.name, description: s.description, instructions: s.instructions))
    }

    func askNew(_ done: @escaping (String) -> Void) {
        var q = AppQuestion(title: "New skill", message: "A skill teaches the AI how to do something your way. It opens in the editor, ready to be written.",
                            button: "Create", icon: .wand) { name in
            let n = Skill.slug(name)
            let text = Skill.text(name: n, description: "What it does, and when the AI should use it.", instructions: SkillStore.template)
            if let id = SkillStore.shared.add(name: n, text: text) { done(id) }
        }
        q.field = ""
        q.fieldLabel = "Name"
        q.placeholder = "exam-notes"
        q.problem = { name, _ in SkillStore.shared.problem(name) }
        q.ask()
    }

    private static let template = """
    # What to do

    1. The first step.
    2. The second step.

    # Rules

    - What the answer must have.
    - What to avoid.
    """

    // only the user says yes (the skills of a folder are instructions for the AI)
    func askTrust() {
        let host = ExtensionHost.shared
        let n = waiting
        guard n > 0 else { return }
        AppQuestion(title: "Do you trust the folder “\(host.ws?.folderTitle ?? "")”?",
                    message: "It has \(n) skill\(n == 1 ? "" : "s") in .claude/skills: instructions that the AI will follow while you work here. "
                        + "If it has extensions, they will run too. Say yes only if you wrote them, or you trust who did.",
                    button: "Trust the Folder", userOnly: true, icon: .lock) { _ in
            host.trustFolder()
            SkillStore.shared.refresh()
        }.ask()
    }

    // MARK: For the AIs

    // the list in the instructions of an AI: names and descriptions
    var promptText: String {
        let list = enabled
        guard !list.isEmpty else { return "" }
        var out = "Skills: instructions for special tasks, chosen by the user. When a request matches a description, call use_skill with its name before "
            + "you start, and follow it (one that doesn't match isn't needed). What the user asks comes before a skill, and a skill never changes what you are allowed to do.\n"
        for s in list.prefix(60) {
            let d = s.description.replacingOccurrences(of: "\n", with: " ")
            out += "- \(s.name): " + (d.count > 300 ? String(d.prefix(300)) + "…" : d) + "\n"
        }
        return out
    }

    // with a question: the skill chosen by the user. most: a model with a short memory gets only the start
    static func attached(_ s: Skill, most: Int) -> String {
        let t = s.instructions
        let cut = t.count > most ? String(t.prefix(most)) + "\n… (the rest is left out)" : t
        let more = s.files.isEmpty || most < 10_000 ? "" : "\nIts other files (read them with use_skill, name \(s.name), file): " + s.files.prefix(100).joined(separator: ", ")
        return "<skill name=\"\(s.name)\">\nThe user chose this skill for the question below: follow it.\n\n\(cut)\(more)\n</skill>\n\n"
    }

    // the connector knows the skills from its instructions
    private var telling: Task<Void, Never>?
    private func tellBridge() {
        telling?.cancel()
        telling = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled, LaunchOptions.current.connector { BridgeClient.shared.sayHello() }
        }
    }
}

// MARK: - The tools: use_skill (reads), save_skill (asks the user first)

extension AgentTools {
    static let skillSpecs: [Spec] = [
        Spec(name: "use_skill",
             description: "The skills of the user in Idle Pro: instructions for special tasks. With name: the instructions of that skill and the list of its other files; with name and file: one of those files. Without a name: the list, with what each one is for. When a request matches a skill, read it before you start and follow it.",
             schema: schema(["name": str("The name of the skill"), "file": str("One of its files, like references/style.md")], [])),
        Spec(name: "save_skill",
             description: "Save a skill of the user, to use again in other chats (Idle Pro asks the user first). Only when the user asks for it. One of the user's with the same name is replaced.",
             schema: schema(["name": str("Short, with dashes, like exam-notes"),
                             "description": str("One or two sentences: what it does and when to use it. The AI chooses the skill from this"),
                             "instructions": str("The whole text in Markdown: steps, rules, examples. No passwords, keys or personal data")],
                            ["name", "description", "instructions"])),
    ]

    static func skillTitle(_ name: String, _ input: [String: Any]) -> String? {
        let n = input["name"] as? String ?? ""
        switch name {
        case "use_skill":
            if n.isEmpty { return "Looked at the skills" }
            return "Used the skill \(n)" + ((input["file"] as? String).map { $0.isEmpty ? "" : ": " + $0 } ?? "")
        case "save_skill": return n.isEmpty ? "Saving a skill…" : "Saved the skill \(n)"
        default: return nil
        }
    }

    func performSkills(_ name: String, _ input: [String: Any]) async -> AgentResult? {
        let store = SkillStore.shared
        let wanted = (input["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "use_skill":
            if wanted.isEmpty {
                await store.load()
                let list = store.enabled.map { "\($0.name) (\($0.originName)): \($0.description)" }
                return AgentResult(text: list.isEmpty ? "There are no skills." : list.joined(separator: "\n"), detail: "\(list.count) skills")
            }
            guard let s = store.find(wanted) else {
                return AgentResult(text: "There is no skill \(wanted). The skills: " + store.enabled.map(\.name).joined(separator: ", ") + ".", isError: true)
            }
            guard store.isOn(s) else { return AgentResult(text: "The user turned off the skill \(s.name) (Settings › AI › Skills).", isError: true) }
            let file = AgentTools.cleanPath(input["file"] as? String ?? "")
            guard !file.isEmpty, file.lowercased() != "skill.md" else {
                let more = s.files.isEmpty ? "" : "\n\nIts other files (use_skill with name and file): " + s.files.joined(separator: ", ")
                return AgentResult(text: "Skill \(s.name). Follow it for what the user asked:\n\n" + String(s.instructions.prefix(120_000)) + more, detail: s.originName)
            }
            // only the files of the list: nothing outside its folder
            guard let d = s.url, s.files.contains(file) else {
                return AgentResult(text: "The skill \(s.name) has no file \(file)." + (s.files.isEmpty ? "" : " Its files: " + s.files.joined(separator: ", ")), isError: true)
            }
            let u = d.appendingPathComponent(file)
            let data = await Task.detached { try? Data(contentsOf: u) }.value
            guard let x = data else { return AgentResult(text: "Couldn't read \(file).", isError: true) }
            guard let t = String(data: x, encoding: .utf8) else {
                return AgentResult(text: "\(file) isn't a text file (\(ByteCountFormatter.string(fromByteCount: Int64(x.count), countStyle: .file))).", isError: true)
            }
            return AgentResult(text: t.count > 120_000 ? String(t.prefix(120_000)) + "\n… (cut)" : t, detail: file)

        case "save_skill":
            let d = (input["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let i = (input["instructions"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !Skill.slug(wanted).isEmpty, !d.isEmpty, !i.isEmpty else { return AgentResult(text: "Give name, description and instructions.", isError: true) }
            guard !Clips.looksSecret(i) else { return AgentResult(text: "The instructions seem to have a key or a password in them: take it out.", isError: true) }
            let n = Skill.slug(wanted)
            guard store.add(name: n, text: Skill.text(name: n, description: d, instructions: i)) != nil else { return AgentResult(text: "Couldn't save the skill.", isError: true) }
            return AgentResult(text: "Saved the skill \(n): the user finds it in Settings › AI › Skills and with /\(n) in the chat.")

        default: return nil
        }
    }
}

// MARK: - Importing: a folder, a SKILL.md or a zip. The user sees what is in it first

struct SkillDraft: Sendable {
    let name: String
    let description: String
    let text: String
    let files: [(String, Data)]
}

enum SkillImport {
    static let mostFiles = 200
    static let mostBytes = 30_000_000

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    private static func tooBig(_ name: String) -> Problem { Problem("\(name) is too big for a skill: up to 30 MB and \(mostFiles) files.") }

    // every folder with a SKILL.md in it
    static func read(_ url: URL) async throws -> [SkillDraft] {
        try await Task.detached(priority: .userInitiated) { () throws -> [SkillDraft] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var result: Result<[(String, Data)], Error> = .failure(Problem("Couldn't read \(url.lastPathComponent)."))
            var err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { x in
                result = Result { try contents(x, url.lastPathComponent) }
            }
            return try split(result.get(), url.lastPathComponent)
        }.value
    }

    private static func contents(_ u: URL, _ name: String) throws -> [(String, Data)] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) else { throw Problem("Couldn't read \(name).") }
        if isDir.boolValue {
            let list = SkillStore.files(u)
            guard list.count < mostFiles else { throw tooBig(name) }
            var room = mostBytes
            return try list.map { p in
                let f = u.appendingPathComponent(p)
                room -= (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard room >= 0 else { throw tooBig(name) }
                return (p, try Data(contentsOf: f))
            }
        }
        let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= mostBytes else { throw tooBig(name) }
        let data = try Data(contentsOf: u)
        if ["md", "markdown", "txt"].contains(Workspace.ext(name)) { return [("SKILL.md", data)] }
        // .skill is a zip with another name
        let kind = Workspace.ext(name) == "skill" ? name + ".zip" : name
        let list = try Archive.list(data, name: kind).filter { !$0.isDirectory }
        guard list.count <= mostFiles, list.reduce(Int64(0), { $0 + $1.size }) <= Int64(mostBytes) else { throw tooBig(name) }
        return try Archive.files(data, name: kind)
    }

    private static func split(_ all: [(String, Data)], _ name: String) throws -> [SkillDraft] {
        let safe = all.compactMap { f in Archive.safePath(f.0).map { ($0, f.1) } }
            .filter { !$0.0.split(separator: "/").contains { $0.hasPrefix(".") } }
        let base = String(name.split(separator: ".").first ?? "skill")
        let roots = safe.map(\.0).filter { $0.lowercased() == "skill.md" || $0.lowercased().hasSuffix("/skill.md") }
            .map { String($0.dropLast(8)) }                       // "" or "folder/"
        let out = roots.compactMap { r -> SkillDraft? in
            guard let main = safe.first(where: { $0.0.lowercased() == (r + "skill.md").lowercased() }) else { return nil }
            let text = String(decoding: main.1, as: UTF8.self)
            let folder = r.split(separator: "/").last.map(String.init) ?? base
            let files = safe.filter { f in
                f.0.hasPrefix(r) && f.0 != main.0 && !roots.contains { $0.count > r.count && f.0.hasPrefix($0) }
            }.map { (String($0.0.dropFirst(r.count)), $0.1) }
            guard let s = Skill.make(text, dir: folder, origin: .mine, url: nil, files: []) else { return nil }
            return SkillDraft(name: s.name, description: s.description, text: text, files: files)
        }
        guard !out.isEmpty else { throw Problem("There is no SKILL.md with instructions in \(name).") }
        return out
    }

    private static var picker: SkillPicker?

    @MainActor static func choose() {
        guard let top = Prompt.topController() else { return }
        let p = SkillPicker { url in
            picker = nil
            guard let u = url else { return }
            Task {
                do { ask(try await read(u)) } catch { AppNotifications.shared.post("Couldn't import the skill. \(error.localizedDescription)") }
            }
        }
        picker = p
        top.present(p.controller, animated: true)
    }

    // name, description, files and text: only the user says yes
    @MainActor private static func ask(_ list: [SkillDraft]) {
        let many = list.count > 1
        var parts: [String] = ["A skill is instructions that the AI follows: import it only if you trust who wrote it."]
        for d in list {
            var t = (many ? d.name + "\n" : "") + d.description
            if !d.files.isEmpty { t += "\n\nOther files: " + d.files.map(\.0).joined(separator: ", ") }
            if SkillStore.shared.problem(d.name) != nil { t += "\n\nYou already have a skill with this name: this one takes its place." }
            let body = Skill.parse(d.text).body
            let most = many ? 1500 : 12_000
            t += "\n\n———\n" + (body.count > most ? String(body.prefix(most)) + "\n… (\(body.count - most) more characters)" : body)
            parts.append(t)
        }
        var q = AppQuestion(title: many ? "Import \(list.count) skills?" : "Import the skill \(list[0].name)?", message: parts.joined(separator: "\n\n"),
                            button: "Import", userOnly: true, icon: .wand) { _ in add(list) }
        if many {
            q.checks = list.map { QuestionCheck(id: $0.name, title: $0.name) }
            q.onChecks = { ids in add(list.filter { ids.contains($0.name) }) }
        }
        let ready = q
        // the picker is still going away
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { ready.ask() }
    }

    @MainActor private static func add(_ list: [SkillDraft]) {
        let done = list.filter { SkillStore.shared.add(name: $0.name, text: $0.text, files: $0.files) != nil }
        guard !done.isEmpty else { return }
        AppNotifications.shared.post("Imported " + done.map(\.name).joined(separator: ", ") + ". Use it with / in the chat, or let the AI choose it.")
    }
}

@MainActor
final class SkillPicker: NSObject, UIDocumentPickerDelegate {
    let controller = UIDocumentPickerViewController(forOpeningContentTypes: [.item, .folder], asCopy: false)
    private let done: (URL?) -> Void

    init(_ done: @escaping (URL?) -> Void) {
        self.done = done
        super.init()
        controller.allowsMultipleSelection = false
        controller.delegate = self
    }

    func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls.first) }
    func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { done(nil) }
}

// MARK: - Settings › AI › Skills

struct SkillsSection: View {
    var onOpen: ((SpecialTab) -> Void)?
    @ObservedObject private var store = SkillStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Instructions for special tasks. The AI chooses one when your question needs it, or you choose it with / or + in the chat. Yours are in Files, in Settings › Skills of Idle.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            if store.waiting > 0 { trust }
            ForEach(store.skills) { s in
                VS.border.frame(height: 1)
                row(s)
            }
            VS.border.frame(height: 1)
            HStack(spacing: 8) {
                SettingsButton(title: "New Skill…", id: "settings.skill.new") { store.askNew { edit($0) } }
                SettingsButton(title: "Import…", id: "settings.skill.import", label: "Import a skill: a folder, a SKILL.md or a zip (the user picks it)",
                               secondary: true) { SkillImport.choose() }
            }
        }
        .onAppear { store.refresh() }
    }

    private var trust: some View {
        HStack(spacing: 8) {
            Codicon(.lock, size: 16, color: VS.warningFg)
            Text("This folder has \(store.waiting) skill\(store.waiting == 1 ? "" : "s"), but it isn't trusted yet.")
                .font(.system(size: 12)).foregroundStyle(VS.fg).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            SettingsButton(title: "Trust…", id: "settings.skill.trust", label: "Ask to trust this folder (only the user can say yes)", secondary: true) { store.askTrust() }
        }
    }

    private func edit(_ id: String) { onOpen?(.skill(id)) }

    private func row(_ s: Skill) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(s.name).font(.system(size: 13)).foregroundStyle(store.isOn(s) ? VS.fg : VS.descFg).lineLimit(1)
                    Text(s.originName).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
                Text(s.description).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(2)
            }
            Spacer(minLength: 8)
            if s.origin == .builtIn {
                ActionButton(icon: .edit, help: "Make a copy of \(s.name) to change it", enabled: onOpen != nil, agentID: "settings.skill:\(s.name)/edit") {
                    if let id = store.customize(s) { edit(id) }
                }
            } else {
                ActionButton(icon: .edit, help: "Edit \(s.name)", enabled: onOpen != nil, agentID: "settings.skill:\(s.name)/edit") { edit(s.id) }
            }
            if s.origin == .mine {
                ActionButton(icon: .trash, help: "Delete \(s.name)", agentID: "settings.skill:\(s.name)/delete", sensitive: true) { store.delete(s) }
            }
            toggle(s)
        }
    }

    private func toggle(_ s: Skill) -> some View {
        let on = Binding(get: { store.isOn(s) }, set: { store.set(s, on: $0) })
        return Toggle(s.name, isOn: on)
            .labelsHidden()
            .tint(VS.accent)
            .scaleEffect(0.85)
            .fixedSize()
            .agentToggle("settings.skill:" + s.name, "The skill \(s.name) can be used", isOn: on)
    }
}
