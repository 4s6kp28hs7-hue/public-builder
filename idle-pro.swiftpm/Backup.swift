import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - The backup (phase D, 25 Dec): settings, themes, icons, profiles, shortcuts and extensions in one file
// Never in it: passwords, tokens and API keys (they are in the Keychain, and what looks like one is left out), the
// permissions of the AI, the trusted folders, the chats, the files of the user.
// Restoring: the stores of the app read everything at the launch, so the copy waits in a file (pending) and is put
// in place at the next launch, before they exist. What was there is saved first: Undo Last Restore.

enum BackupPart: String, CaseIterable, Codable {
    case settings, shortcuts, extensions, skills

    var title: String {
        switch self {
        case .settings: return "Settings, themes, icons and profiles"
        case .shortcuts: return "Keyboard shortcuts"
        case .extensions: return "Extensions"
        case .skills: return "Skills of the AI"
        }
    }

    // the names of the saved values that belong to it: nothing else is ever read or written
    func owns(_ k: String) -> Bool {
        switch self {
        case .settings:
            let exact: Set<String> = ["custom.workbench.v1", "custom.syntax.v1", "files.textAssociations", "cpp.cFlags", "cpp.cppFlags",
                                      "browser.search", "browser.favorites", "cheatSheet.id", "lint.enabled", "terminal.listWidth",
                                      "acct.profiles", "acct.active", "testing.inlineCoverage", "testing.continuousRun"]
            return exact.contains(k) || ["set.", "wb.", "devtools.", "stats.", "focus."].contains { k.hasPrefix($0) }
        case .shortcuts: return k == "keybindings.v1"
        case .skills: return false               // files (the ones turned off are with the settings)
        case .extensions: return ["ext.installed.v1", "ext.disabled.v1", "ext.autoReload", "ext.makers.v1"].contains(k) || k.hasPrefix("ext.cfg.")
        }
    }
}

struct BackupFile: Codable {
    var format = "idle-pro-backup"
    var version = 1
    var build: String
    var created: Date
    var values: [String: Data] = [:]             // part → its values, as a property list
    var icons: [String: Data] = [:]              // the pictures chosen for the files
    var photos: [String: Data] = [:]             // the photos of the profiles
    var extensionFiles: [String: String] = [:]   // extensions/<name>.js of the folder → its code
    var skills: [String: Data]? = nil            // <folder>/<file> of Settings/Skills (not in the backups before build 161)
    var chosen: [BackupPart]? = nil              // only in the copy that waits for the launch

    func has(_ p: BackupPart) -> Bool { values[p.rawValue] != nil || (p == .extensions && !extensionFiles.isEmpty) || (p == .skills && skills?.isEmpty == false) }
}

enum Backup {
    static let fileExtension = "idlebackup"
    private(set) static var justRestored = false

    private static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private static var folder: URL {
        let u = support.appendingPathComponent("Backup", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static var pending: URL { folder.appendingPathComponent("pending.json") }
    private static var before: URL { folder.appendingPathComponent("before.json") }
    private static var photoFolder: URL { support.appendingPathComponent("profiles", isDirectory: true) }

    static var canUndo: Bool { FileManager.default.fileExists(atPath: before.path) }

    // MARK: Making it

    // what is saved now; left: the extensions left out because a key is written in their code
    static func make(_ ws: Workspace?, whole: Bool = false) -> (file: BackupFile, left: [String]) {
        var b = BackupFile(build: AppInfo.build, created: Date())
        let all = UserDefaults.standard.dictionaryRepresentation()
        for p in BackupPart.allCases {
            let mine = all.filter { p.owns($0.key) && !secret($0.value) }
            if !mine.isEmpty, let d = try? PropertyListSerialization.data(fromPropertyList: mine, format: .binary, options: 0) {
                b.values[p.rawValue] = d
            }
        }
        b.icons = files(in: FileIcons.folder)
        b.photos = files(in: photoFolder)
        var left: [String] = []
        if let w = ws {
            for n in w.names where n.hasPrefix("extensions/") && Workspace.ext(n) == "js" && !n.dropFirst(11).contains("/") {
                let code = w.content(of: n)
                if Clips.looksSecret(code) { left.append(Workspace.displayName(n)) } else { b.extensionFiles[Workspace.displayName(n)] = code }
            }
        }
        // whole: the copy for Undo Last Restore, which stays on the iPad
        var skills: [String: Data] = [:]
        var room = 40_000_000
        let dirs = (try? FileManager.default.contentsOfDirectory(at: SkillStore.folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for d in dirs {
            var mine: [String: Data] = [:]
            for f in SkillStore.files(d) { if let x = try? Data(contentsOf: d.appendingPathComponent(f)) { mine[d.lastPathComponent + "/" + f] = x } }
            let size = mine.values.reduce(0) { $0 + $1.count }
            let key = mine.values.contains { String(data: $0, encoding: .utf8).map(Clips.looksSecret) ?? false }
            if !whole && (key || size > room) { left.append(d.lastPathComponent); continue }
            room -= size
            skills.merge(mine) { a, _ in a }
        }
        b.skills = skills
        return (b, left)
    }

    private static func secret(_ v: Any) -> Bool {
        if let d = v as? Data { return String(data: d, encoding: .utf8).map(Clips.looksSecret) ?? false }
        return Clips.looksSecret(String(describing: v))
    }

    private static func files(in dir: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        for u in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            if let d = try? Data(contentsOf: u), d.count < 4_000_000 { out[u.lastPathComponent] = d }
        }
        return out
    }

    // MARK: Settings › Storage › Backup

    // the file, then the Share sheet: Save to Files, AirDrop, Mail…
    @MainActor static func save() {
        ExtensionHost.shared.ws?.flush(sync: true)
        let made = make(ExtensionHost.shared.ws)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd HH.mm"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Idle Pro \(day.string(from: Date())).\(fileExtension)")
        guard let d = try? JSONEncoder().encode(made.file), (try? d.write(to: url, options: .atomic)) != nil,
              let top = Prompt.topController() else {
            AppNotifications.shared.post("Couldn't make the backup.")
            return
        }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.completionWithItemsHandler = { _, done, _, _ in
            guard done else { return }
            let out = made.left.isEmpty ? "" : " Left out, because of a key written in them, or too big: \(made.left.joined(separator: ", "))."
            AppNotifications.shared.post("Backup saved." + out)
        }
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        top.present(vc, animated: true)
    }

    private static var picker: BackupPicker?

    @MainActor static func choose() {
        guard let top = Prompt.topController() else { return }
        let p = BackupPicker { url in
            picker = nil
            if let u = url { read(u) }
        }
        picker = p
        top.present(p.controller, animated: true)
    }

    @MainActor private static func read(_ url: URL) {
        guard let d = try? Data(contentsOf: url), let b = try? JSONDecoder().decode(BackupFile.self, from: d), b.format == "idle-pro-backup" else {
            AppNotifications.shared.post("\(url.lastPathComponent) isn't a backup of Idle Pro, so it couldn't be opened.")
            return
        }
        guard b.version <= 1 else {
            AppNotifications.shared.post("This backup couldn't be opened: it was made by a newer Idle Pro.")
            return
        }
        ask(b)
    }

    @MainActor private static func ask(_ b: BackupFile) {
        let checks = BackupPart.allCases.filter { b.has($0) }.map { p -> QuestionCheck in
            var detail = ""
            if p == .extensions, !b.extensionFiles.isEmpty { detail = "Your files: " + b.extensionFiles.keys.sorted().joined(separator: ", ") }
            if p == .skills { detail = Set((b.skills ?? [:]).keys.compactMap { $0.split(separator: "/").first.map(String.init) }).sorted().joined(separator: ", ") }
            return QuestionCheck(id: p.rawValue, title: p.title, detail: detail)
        }
        let when = b.created.formatted(date: .long, time: .shortened)
        var q = AppQuestion(title: "Restore the backup of \(when)?",
                            message: "It takes the place of what you have now, which is kept: Undo Last Restore brings it back. Idle Pro closes at the end: open it again.",
                            button: "Restore and Close", sensitive: true) { _ in }
        q.checks = checks
        q.onChecks = { ids in
            var c = b
            c.chosen = BackupPart.allCases.filter { ids.contains($0.rawValue) }
            restore(c)
        }
        // the picker is still going away
        let ready = q
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { ready.ask() }
    }

    // MARK: Restoring

    @MainActor private static func restore(_ b: BackupFile) {
        let ws = ExtensionHost.shared.ws
        ws?.flush(sync: true)
        let now = make(ws, whole: true).file
        guard let old = try? JSONEncoder().encode(now), (try? old.write(to: before, options: .atomic)) != nil,
              let d = try? JSONEncoder().encode(b), (try? d.write(to: pending, options: .atomic)) != nil else {
            AppNotifications.shared.post("Couldn't restore the backup: nothing was changed.")
            return
        }
        // your extensions go in the folder now. One with the same name and another code isn't replaced
        if b.chosen?.contains(.extensions) == true, let w = ws {
            for (name, code) in b.extensionFiles {
                let safe = (name as NSString).lastPathComponent
                guard Workspace.ext(safe) == "js", !safe.hasPrefix(".") else { continue }
                var u = w.absoluteURL("extensions/" + safe)
                if let there = try? String(contentsOf: u, encoding: .utf8) {
                    if there == code { continue }
                    u = w.absoluteURL("extensions from backup/" + safe)
                }
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? code.write(to: u, atomically: true, encoding: .utf8)
            }
        }
        close()
    }

    @MainActor static func undo() {
        AppQuestion(title: "Undo the last restore?", message: "Your settings, shortcuts, extensions and skills go back to how they were before it. Idle Pro closes at the end: open it again.",
                    button: "Undo and Close", sensitive: true) { _ in
            guard var b = (try? Data(contentsOf: before)).flatMap({ try? JSONDecoder().decode(BackupFile.self, from: $0) }) else { return }
            b.chosen = BackupPart.allCases
            guard let d = try? JSONEncoder().encode(b), (try? d.write(to: pending, options: .atomic)) != nil else { return }
            try? FileManager.default.removeItem(at: before)
            close()
        }.ask()
    }

    // to the Home Screen, then out: the next launch puts the copy in place
    @MainActor private static func close() {
        ExtensionHost.shared.ws?.flush(sync: true)
        UIApplication.shared.perform(#selector(URLSessionTask.suspend))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { exit(0) }
    }

    // MARK: At the launch, before the stores

    static func applyPending() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pending.path) else { return }
        let data = try? Data(contentsOf: pending)
        try? fm.removeItem(at: pending)              // once: a copy that breaks the launch isn't tried again
        guard let d = data, let b = try? JSONDecoder().decode(BackupFile.self, from: d) else { return }
        let u = UserDefaults.standard
        for p in b.chosen ?? [] {
            guard let v = b.values[p.rawValue],
                  let new = (try? PropertyListSerialization.propertyList(from: v, options: [], format: nil)) as? [String: Any] else { continue }
            for k in u.dictionaryRepresentation().keys where p.owns(k) { u.removeObject(forKey: k) }
            for (k, x) in new where p.owns(k) { u.set(x, forKey: k) }
        }
        if b.chosen?.contains(.settings) == true {
            put(b.icons, in: FileIcons.folder)
            put(b.photos, in: photoFolder)
            u.set(Date(), forKey: "acct.updated")    // newer than the file of Settings Sync
            // Settings/settings.json and keybindings.json in Files are written again from these
            u.set(Date(), forKey: "files.settings.date")
        }
        if b.chosen?.contains(.shortcuts) == true { u.set(Date(), forKey: "files.keys.date") }
        if b.chosen?.contains(.skills) == true {
            // file by file: a skill made after the backup stays
            for (p, d) in b.skills ?? [:] {
                guard let safe = Archive.safePath(p), safe.contains("/") else { continue }
                let to = SkillStore.folder.appendingPathComponent(safe)
                try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: to, options: .atomic)
            }
        }
        justRestored = true
    }

    private static func put(_ files: [String: Data], in dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, d) in files {
            let safe = (name as NSString).lastPathComponent
            guard ["png", "jpg"].contains((safe as NSString).pathExtension.lowercased()) else { continue }
            try? d.write(to: dir.appendingPathComponent(safe), options: .atomic)
        }
    }

    // the first window says it
    static func announce() {
        guard justRestored else { return }
        justRestored = false
        AppNotifications.shared.post("Backup restored. Settings › Storage › Backup can undo it.")
    }
}

@MainActor
final class BackupPicker: NSObject, UIDocumentPickerDelegate {
    let controller = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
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
