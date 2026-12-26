import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - What is on top of the window (the Share sheet opens over it)

enum Prompt {
    static func topController() -> UIViewController? {
        var top = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
            .first { $0.isKeyWindow }?.rootViewController
        while let p = top?.presentedViewController { top = p }
        return top
    }
}

// MARK: - Workspace (real files on disk, also iCloud Drive)

// One row of the Explorer tree
struct TreeRow: Identifiable {
    let path: String        // relative to the workspace folder, e.g. "lessons/loops.py"
    let name: String
    let depth: Int
    let isFolder: Bool
    var isDocument = false  // not text (PDF, image…): shown like in VS Code, opened in a tab with its viewer
    var id: String { (isFolder ? "d:" : "f:") + path }
}

final class Workspace: ObservableObject {
    // Files are identified by their path inside the folder ("main.py", "lessons/loops.py")
    @Published var names: [String] = []
    @Published var folders: [String] = []
    @Published var revealRow: RevealRow?
    @Published var expanded: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(expanded), forKey: expandedKey) }
    }
    // Explorer arranged by hand: folder → the names in it, in order (ExplorerOrder.swift)
    @Published private(set) var customOrder: [String: [String]] = [:]
    // when every file and folder was last changed (a folder: the newest thing in it); read only to sort by date
    private var itemDates: [String: Date] = [:]
    @Published var openNames: [String] = [] {
        didSet { if openNames != oldValue { saveTabs() } }
    }
    @Published var activeName: String? {
        didSet {
            if activeName != oldValue { saveTabs() }
            if let n = activeName { noteRecent(n) }
        }
    }
    // the tabs of this folder, opened again at the next launch (like VS Code)
    private var restoringTabs = false
    // the path without the codes that iPadOS changes at every new build installed: the tabs were lost each time
    private var steadyPath: String {
        root.path.split(separator: "/").map { UUID(uuidString: String($0)) == nil ? String($0) : "*" }.joined(separator: "/")
    }
    private var tabsKey: String { "ws.tabs." + steadyPath }
    private func saveTabs() {
        guard !restoringTabs else { return }
        UserDefaults.standard.set(["open": openNames, "active": activeName ?? ""], forKey: tabsKey)
    }
    // File › Open Recent: the last files opened in this folder
    private(set) var recentFiles: [String] {
        get { UserDefaults.standard.stringArray(forKey: "ws.recent." + steadyPath) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(8)), forKey: "ws.recent." + steadyPath) }
    }
    private func noteRecent(_ n: String) {
        var r = recentFiles
        r.removeAll { $0 == n }
        r.insert(n, at: 0)
        recentFiles = r
    }
    var recentToOpen: [String] { recentFiles.filter { names.contains($0) && $0 != activeName } }
    
    // File › Revert File: the text saved on disk, read again (what was typed since the last save is dropped)
    func revert(_ name: String) {
        saveWork?.cancel()
        dirty.remove(name)
        guard let c = Workspace.quickRead(url(name)) else {
            // still in iCloud: it is read away from the interface, and the text changes when it arrives
            loadInBackground(name, replace: true)
            notice = "\(Workspace.displayName(name)) is being downloaded from iCloud: its saved text appears in a moment."
            return
        }
        contents[name] = c
        reloadToken += 1
    }
    
    // File › Save As…: a copy of the file with another name, opened in its place
    func saveAs(_ name: String, to raw: String) {
        let text = content(of: name)
        let folder = Workspace.parent(name)
        let before = Set(names)
        newFile(named: raw, in: folder)
        guard let made = names.first(where: { !before.contains($0) }) else { return }
        setContent(made, text)
        flush()
        reloadToken += 1
    }
    @Published var folderTitle = "Local"
    @Published var isExternal = false
    @Published var isICloud = false
    @Published var reloadToken = 0
    @Published var notebooksAsText: Set<String> = []       // broken notebooks opened as text, until they are opened again
    @Published var notice: String?
    // Remote - SSH: the folder is a copy of a remote one; every change is sent back (RemoteSession)
    @Published private(set) var remoteTitle: String?
    var remoteOps: ((RemoteFileOp) -> Void)?
    @Published var breakpoints: [String: [Int]] = [:] {
        didSet {
            if let d = try? JSONEncoder().encode(breakpoints) {
                UserDefaults.standard.set(d, forKey: "ws.bps.v2")
            }
        }
    }
    
    // Contents are NOT @Published: typing doesn't redraw the whole interface
    private var contents: [String: String] = [:]
    private var dirty = Set<String>()
    private var saveWork: DispatchWorkItem?
    private var root: URL = Workspace.localRoot {
        didSet {
            // another folder was opened over the copy of a remote one: its files must not go to that computer
            if root != oldValue, remoteTitle != nil {
                remoteOps = nil
                remoteTitle = nil
            }
        }
    }
    private var scoped: URL?
    private let io = DispatchQueue(label: "ws.io")
    private let bookmarkKey = "ws.bookmark.v1"
    
    // Text files: opened in the editor. Every other file is shown in the Explorer too and opens in a viewer
    // (FileTypes.swift decides from the extension or the name: code, data, configuration, docs, dotfiles…)
    static func ext(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }
    static func isText(_ name: String) -> Bool { FileTypes.isText(name) }
    static func isPython(_ name: String) -> Bool { ext(name) == "py" }
    // files the Run button can run: Python, JavaScript (like node) and SQL (SQLite)
    static func isRunnable(_ name: String) -> Bool {
        ["py", "js", "mjs", "cjs", "sql"].contains(ext(name)) || CBuild.isSource(name) || TSHost.isTS(name)
            || Languages.isSource(name)
    }
    static func displayName(_ path: String) -> String { (path as NSString).lastPathComponent }
    // Folder that contains a path ("" = top level)
    static func parent(_ path: String) -> String {
        let p = (path as NSString).deletingLastPathComponent
        return p == "/" ? "" : p
    }
    static func join(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }
    
    static var localRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Python", isDirectory: true)
    }
    
    static let sample = """
    # Welcome! Press Run (⌘R) or Debug
    def add(a, b):
        result = a + b
        return result
    
    total = 0
    for i in range(1, 4):
        total = add(total, i)
        print(f"i={i} total={total}")
    """
    
    var locationLabel: String {
        if remoteTitle != nil { return "Remote folder (SSH)" }
        return isICloud ? "iCloud Drive" : (isExternal ? "Custom folder" : "App storage")
    }
    
    // Folders in the app's own storage other than "Local" (the repositories cloned from GitHub)
    private var appFolder: String?
    private let appFolderKey = "ws.appFolder.v1"
    
    static var reposRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Repos", isDirectory: true)
    }
    
    // What the breakpoints, the open folders… of this folder are saved under
    private var scopeKey: String {
        if let r = remoteTitle { return "Remote:" + r }
        if isExternal { return folderTitle }
        if let a = appFolder { return "Repo:" + a }
        return "Locale"
    }
    
    var rootURL: URL { root }
    @Published private(set) var rootPath = "" {
        didSet {
            // the error of the last run belongs to a file of the folder that was open before
            guard !oldValue.isEmpty, oldValue != rootPath else { return }
            DispatchQueue.main.async { PythonRunner.current?.clearError() }
        }
    }
    
    private var expandedKey: String { "ws.expanded." + scopeKey }
    private var orderKey: String { "ws.order." + scopeKey }
    
    init() {
        LaunchGuard.mark("folder")
        try? FileManager.default.createDirectory(at: Workspace.localRoot, withIntermediateDirectories: true)
        migrateLegacy()
        if let a = UserDefaults.standard.string(forKey: appFolderKey) {
            let u = Workspace.reposRoot.appendingPathComponent(a, isDirectory: true)
            if FileManager.default.fileExists(atPath: u.path) {
                root = u
                appFolder = a
            } else {
                UserDefaults.standard.removeObject(forKey: appFolderKey)
            }
        }
        if appFolder != nil {
            setExternal(false)
        } else if let data = UserDefaults.standard.data(forKey: bookmarkKey), !useBookmark(data) {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            notice = "I can no longer access the chosen folder, so the local one is being used. Choose the folder again from the folder button."
        }
        rootPath = root.path
        if let d = UserDefaults.standard.data(forKey: "ws.bps.v2"),
           let b = try? JSONDecoder().decode([String: [Int]].self, from: d) {
            breakpoints = b
        }
        loadExpanded()
        if isExternal {
            // a folder chosen in Files (often iCloud Drive) can be slow to answer: the app opens
            // at once with an empty Explorer and the files appear as soon as they're read
            refreshInBackground(preloadFirst: true) { [weak self] in self?.finishLoad() }
        } else {
            refresh()
            finishLoad()
        }
    }
    
    private func loadExpanded() {
        expanded = Set(UserDefaults.standard.stringArray(forKey: expandedKey) ?? [])
        customOrder = UserDefaults.standard.dictionary(forKey: orderKey) as? [String: [String]] ?? [:]
        itemDates = [:]
    }
    
    // MARK: Folder
    
    private func useBookmark(_ data: Data) -> Bool {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil,
                                 bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return false }
        stopScope()
        scoped = url
        root = url
        setExternal(true)
        if stale, let nd = try? url.bookmarkData() { UserDefaults.standard.set(nd, forKey: bookmarkKey) }
        return true
    }
    
    private func setExternal(_ ext: Bool) {
        isExternal = ext
        if ext { appFolder = nil }
        folderTitle = ext || appFolder != nil ? root.lastPathComponent : "Local"
        rootPath = root.path
        isICloud = ext && (root.path.contains("Mobile Documents") || root.path.contains("CloudDocs"))
    }
    
    private func stopScope() {
        scoped?.stopAccessingSecurityScopedResource()
        scoped = nil
    }
    
    func chooseFolder(_ url: URL) {
        flush(sync: true)
        guard url.startAccessingSecurityScopedResource() else {
            notice = "I can't access that folder."; return
        }
        guard let bm = try? url.bookmarkData() else {
            url.stopAccessingSecurityScopedResource()
            notice = "Couldn't save access to the folder."; return
        }
        stopScope()
        scoped = url
        root = url
        setExternal(true)
        UserDefaults.standard.set(bm, forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: appFolderKey)
        resetOpen()
        loadExpanded()
        refresh()
        if let f = names.first(where: Workspace.isPython) ?? names.first { open(f) }
    }
    
    func useLocal() {
        flush(sync: true)
        stopScope()
        appFolder = nil
        UserDefaults.standard.removeObject(forKey: appFolderKey)
        root = Workspace.localRoot
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        setExternal(false)
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        resetOpen()
        loadExpanded()
        refresh()
        finishLoad()
    }
    
    // MARK: Remote - SSH

    // Opens the local copy of a remote folder (not remembered at the next launch)
    func openMirror(_ dir: URL, title: String) {
        flush(sync: true)
        stopScope()
        root = dir
        appFolder = nil
        remoteTitle = title
        isExternal = false
        isICloud = false
        folderTitle = title
        rootPath = root.path
        resetOpen()
        loadExpanded()
        refresh()
        if let f = names.first(where: Workspace.isPython) ?? names.first { open(f) }
    }

    // Back to the folder that was open before the remote one
    func leaveMirror() {
        guard remoteTitle != nil else { return }
        flush(sync: true)
        remoteOps = nil
        remoteTitle = nil
        if let a = UserDefaults.standard.string(forKey: appFolderKey) {
            openRepoFolder(a)
        } else if let data = UserDefaults.standard.data(forKey: bookmarkKey), useBookmark(data) {
            resetOpen()
            loadExpanded()
            refresh()
            finishLoad()
        } else {
            useLocal()
        }
    }

    // Files changed on the remote host: written in the copy without sending them back
    func applyRemoteChanges(writes: [String: String], deletes: [String]) {
        var openChanged = false
        for (path, text) in writes {
            let u = url(path)
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            if GitHash.isMarker(text) {                       // an image, a PDF…: its bytes
                Workspace.writeGitFile(text, to: u)
                continue
            }
            Workspace.coordWrite(text, to: u)
            if contents[path] != nil, dirty.contains(path) == false {
                contents[path] = text
                if openNames.contains(path) { openChanged = true }
            }
        }
        for p in deletes {
            _ = removeItem(p)
            forget(p)
        }
        refresh()
        if openChanged { reloadToken += 1 }
    }

    // typed in the editor and not saved yet
    func isUnsaved(_ path: String) -> Bool { dirty.contains(path) }

    // Opens a folder of Repos/ (a repository cloned from GitHub)
    func openRepoFolder(_ name: String) {
        flush(sync: true)
        stopScope()
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        let u = Workspace.reposRoot.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        root = u
        appFolder = name
        UserDefaults.standard.set(name, forKey: appFolderKey)
        setExternal(false)
        resetOpen()
        loadExpanded()
        refresh()
        if let f = names.first(where: Workspace.isPython) ?? names.first { open(f) }
    }
    
    // The repositories already cloned on this iPad
    static func clonedRepos() -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(at: reposRoot, includingPropertiesForKeys: nil)) ?? []
        return items.map(\.lastPathComponent).filter { !$0.hasPrefix(".") }.sorted()
    }
    
    private func resetOpen() {
        contents = [:]
        dirty.removeAll()
        restoringTabs = true            // clearing the tabs mustn't erase the saved ones of the new folder
        openNames = []
        activeName = nil
        restoringTabs = false
        reloadToken += 1
    }
    
    private func finishLoad() {
        if names.isEmpty && !isExternal {
            Workspace.coordWrite(Workspace.sample, to: url("main.py"))
            refresh()
        }
        if openNames.isEmpty { restoreTabs() }
        if openNames.isEmpty, let f = names.first(where: Workspace.isPython) ?? names.first { open(f) }
        readGroups()
    }
    
    private func restoreTabs() {
        guard let d = UserDefaults.standard.dictionary(forKey: tabsKey),
              let list = d["open"] as? [String] else { return }
        let active = d["active"] as? String ?? ""
        restoringTabs = true
        for n in list where isListed(n) { open(n) }
        restoringTabs = false
        if isListed(active) { open(active) }
        saveTabs()
    }
    
    // MARK: The split editors, found again at the next launch (EditorGroups.swift)

    struct SavedGroups: Equatable {
        var layout: String
        var focused: Int
        var groups: [[String]]
        var active: [String]
    }

    @Published private(set) var savedGroups: SavedGroups?
    private var groupsOf: String?           // the folder whose groups were read: until then nothing is written over them
    private var groupsKey: String { "ws.groups." + steadyPath }

    private func readGroups() {
        guard groupsOf != groupsKey else { return }
        groupsOf = groupsKey
        guard let d = UserDefaults.standard.dictionary(forKey: groupsKey), let layout = d["layout"] as? String,
              let lists = d["groups"] as? [[String]], let active = d["active"] as? [String],
              lists.count > 1, lists.count == active.count else { savedGroups = nil; return }
        // only the files that are here: a text not read yet would look like an empty file
        let kept = lists.map { $0.filter { isListed($0) && Workspace.isOnDevice(url($0)) } }
        for n in Set(kept.joined()) where contents[n] == nil && Workspace.isText(n) {
            if let c = Workspace.quickRead(url(n)) { contents[n] = c }
        }
        let ready = kept.map { $0.filter { contents[$0] != nil || !Workspace.isText($0) } }
        savedGroups = SavedGroups(layout: layout, focused: d["focused"] as? Int ?? 0, groups: ready, active: active)
    }

    func saveGroups(_ g: SavedGroups) {
        guard groupsOf == groupsKey else { return }
        if g.groups.count < 2 { UserDefaults.standard.removeObject(forKey: groupsKey); return }
        UserDefaults.standard.set(["layout": g.layout, "focused": g.focused, "groups": g.groups, "active": g.active] as [String: Any], forKey: groupsKey)
    }

    private struct LegacyFile: Codable { var id: UUID; var name: String; var content: String }
    
    private func migrateLegacy() {
        let k = "ws.files.v1"
        guard let d = UserDefaults.standard.data(forKey: k),
              let old = try? JSONDecoder().decode([LegacyFile].self, from: d) else { return }
        let fm = FileManager.default
        for f in old {
            let u = Workspace.localRoot.appendingPathComponent(f.name)
            if !fm.fileExists(atPath: u.path) { Workspace.coordWrite(f.content, to: u) }
        }
        UserDefaults.standard.removeObject(forKey: k)
    }
    
    // MARK: Coordinated read / write (needed for iCloud)
    
    // Is the file really on the iPad? A file of iCloud Drive that isn't downloaded yet answers "no":
    // a coordinated read of it waits for iCloud to download it, and on the interface that froze the
    // app (52 seconds at launch in build-38, with Python waiting behind it).
    static func isOnDevice(_ u: URL) -> Bool {
        guard let v = try? u.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) else {
            return FileManager.default.fileExists(atPath: u.path)
        }
        if v.isUbiquitousItem != true { return true }
        let st = v.ubiquitousItemDownloadingStatus
        return st == .current || st == .downloaded
    }
    
    // A read that never waits for iCloud: the text if the file is on the iPad, otherwise nil
    // (and iCloud is asked to download it)
    static func quickRead(_ u: URL) -> String? {
        guard isOnDevice(u) else {
            try? FileManager.default.startDownloadingUbiquitousItem(at: u)
            return nil
        }
        return (try? String(contentsOf: u, encoding: .utf8)) ?? coordRead(u)
    }
    
    static func coordRead(_ u: URL) -> String? {
        var result: String?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &err) { x in
            result = try? String(contentsOf: x, encoding: .utf8)
        }
        return result
    }
    
    // the bytes of a file (any kind), waiting for iCloud if needed: only away from the interface
    static func coordReadData(_ u: URL) -> Data? {
        if isOnDevice(u), let d = try? Data(contentsOf: u) { return d }
        var result: Data?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &err) { x in
            result = try? Data(contentsOf: x)
        }
        return result
    }

    // a file from Git: a text, or a marker with the bytes of a binary file (GitHash)
    static func writeGitFile(_ text: String, to u: URL) {
        if let d = GitHash.bytes(text) {
            var err: NSError?
            NSFileCoordinator().coordinate(writingItemAt: u, options: .forReplacing, error: &err) { x in
                try? d.write(to: x, options: .atomic)
            }
        } else {
            coordWrite(text, to: u)
        }
    }

    static func coordWrite(_ text: String, to u: URL) {
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: u, options: .forReplacing, error: &err) { x in
            try? text.write(to: x, atomically: true, encoding: .utf8)
        }
    }
    
    private func url(_ path: String) -> URL { root.appendingPathComponent(path) }
    // "Locale" is kept internally so data saved by earlier versions still matches
    private func bkey(_ path: String) -> String { "\(scopeKey)/\(path)" }
    // Key used to tie things (breakpoints, PDF) to a file
    func fileKey(_ name: String) -> String { bkey(name) }
    
    // MARK: Reading the folder (with subfolders)
    
    // folders and files never shown (like files.exclude of VS Code, plus the heavy ones)
    static let hiddenItems: Set<String> = [".git", ".idle-git", ".DS_Store", ".Trash", ".Trashes", ".fseventsd",
                                           ".Spotlight-V100", ".TemporaryItems", ".ipynb_checkpoints", ".localized",
                                           "__pycache__", "node_modules", ".venv", ".hg", ".svn", "Icon\r"]

    // Lists the text files, the other files (images, PDFs, archives…) and the folders.
    // It touches nothing of the workspace: it can run in the background.
    static func scanFolder(_ dir: URL, _ prefix: String, _ depth: Int,
                           _ files: inout Set<String>, _ dirs: inout Set<String>, _ docs: inout Set<String>) {
        guard depth < 8 else { return }
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for u in items {
            var n = u.lastPathComponent
            if n.hasPrefix(".") && n.hasSuffix(".icloud") {
                // iCloud file not downloaded yet
                try? fm.startDownloadingUbiquitousItem(at: u)
                n = String(n.dropFirst().dropLast(7))
                if hiddenItems.contains(n) { continue }
                if Workspace.isText(n) { files.insert(prefix + n) } else { docs.insert(prefix + n) }
                continue
            }
            if hiddenItems.contains(n) { continue }
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                // packages shown as files by iOS (.xcodeproj, .swiftpm, .app…) are folders here, like in VS Code
                let p = prefix + n
                dirs.insert(p)
                scanFolder(u, p + "/", depth + 1, &files, &dirs, &docs)
            } else if Workspace.isText(n) {
                files.insert(prefix + n)
            } else {
                docs.insert(prefix + n)
            }
        }
    }
    
    private static func sorted(_ s: Set<String>) -> [String] {
        s.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
    
    // the files that aren't text (PDFs, images, audio, video, archives, fonts, binaries): shown in the Explorer,
    // opened in a viewer; they aren't in `names`, which Python, Git and the editor use
    @Published private(set) var documents: [String] = []
    
    func absoluteURL(_ path: String) -> URL { url(path) }
    
    private func setDocuments(_ found: Set<String>) {
        let sorted = Workspace.sorted(found)
        if sorted != documents { documents = sorted }
    }
    
    private func scanDocuments() {
        var files = Set<String>(), dirs = Set<String>(), docs = Set<String>()
        Workspace.scanFolder(root, "", 0, &files, &dirs, &docs)
        setDocuments(docs)
    }
    
    // The files that aren't text (PDFs, images, zips…) that Python sees in its folder: path → "size:date".
    // Python copies a file only when its stamp changes (the app serves the bytes, PythonRunner.pushBinaries).
    // Files over 50 MB are left out (too heavy for the memory of the iPad); files still in iCloud are left out
    // this time and their download is started.
    static let pythonBinaryLimit = 50 * 1024 * 1024
    func binaryFilesForPython() -> [String: String] {
        var out: [String: String] = [:]
        var inCloud: [URL] = []
        for p in documents {
            let u = url(p)
            if !Workspace.isOnDevice(u) { inCloud.append(u); continue }
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = v.fileSize, size <= Workspace.pythonBinaryLimit else { continue }
            out[p] = "\(size):\(Int((v.contentModificationDate ?? Date.distantPast).timeIntervalSince1970 * 1000))"
        }
        // files still only in iCloud: asked to iOS now (in the background), so Python sees them from the next run
        // (before they were skipped and never downloaded: the first run after opening the folder didn't see the PDF)
        if !inCloud.isEmpty {
            DispatchQueue.global(qos: .utility).async {
                for u in inCloud { try? FileManager.default.startDownloadingUbiquitousItem(at: u) }
            }
        }
        return out
    }

    // a path that is shown in the Explorer (text or not)
    func isListed(_ path: String) -> Bool { names.contains(path) || documents.contains(path) }
    
    func refresh() {
        var found = Set<String>()
        var dirs = Set<String>()
        var docs = Set<String>()
        Workspace.scanFolder(root, "", 0, &found, &dirs, &docs)
        names = Workspace.sorted(found)
        folders = Workspace.sorted(dirs)
        setDocuments(docs)
        loadDates()
        openNames.removeAll { !found.contains($0) && !docs.contains($0) }
        if let a = activeName, !found.contains(a) && !docs.contains(a) { activeName = openNames.last }
        for n in openNames where !dirty.contains(n) && !loading.contains(n) && Workspace.isText(n) {
            // never waits for iCloud here (it's the interface): a file not on the iPad is read in the background
            if let c = Workspace.quickRead(url(n)) {
                if c != contents[n] {
                    contents[n] = c
                    reloadToken += 1
                }
            } else {
                loadInBackground(n, replace: true)
            }
        }
    }
    
    // MARK: Explorer tree
    
    // Visible rows: folders first, then files, each level in the order chosen; closed folders hide their content
    var tree: [TreeRow] {
        var subdirs: [String: [String]] = [:]
        var files: [String: [String]] = [:]
        for d in folders { subdirs[Workspace.parent(d), default: []].append(d) }
        for f in names { files[Workspace.parent(f), default: []].append(f) }
        var docs: [String: [String]] = [:]
        for f in documents { docs[Workspace.parent(f), default: []].append(f) }
        var rows: [TreeRow] = []
        let sort = SettingsStore.shared.explorerSort
        func add(_ folder: String, _ depth: Int) {
            for d in ordered(subdirs[folder] ?? [], in: folder, sort) {
                rows.append(TreeRow(path: d, name: Workspace.displayName(d), depth: depth, isFolder: true))
                if expanded.contains(d) { add(d, depth + 1) }
            }
            // files and PDFs together
            let others = Set(docs[folder] ?? [])
            for f in ordered((files[folder] ?? []) + (docs[folder] ?? []), in: folder, sort) {
                rows.append(TreeRow(path: f, name: Workspace.displayName(f), depth: depth, isFolder: false, isDocument: others.contains(f)))
            }
        }
        add("", 0)
        return rows
    }
    
    // the files, or the folders, of one folder
    private func ordered(_ items: [String], in folder: String, _ sort: ExplorerSort) -> [String] {
        let byName = items.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        switch sort {
        case .name: return byName
        case .nameDescending: return byName.reversed()
        case .newest, .oldest:
            let dated: [(path: String, date: Date, n: Int)] = byName.enumerated().map { i, p in
                (path: p, date: itemDates[p] ?? .distantPast, n: i)
            }
            return dated.sorted { a, b in
                if a.date == b.date { return a.n < b.n }
                return sort == .newest ? a.date > b.date : a.date < b.date
            }.map(\.path)
        case .custom:
            guard let list = customOrder[folder] else { return byName }
            var place: [String: Int] = [:]
            for (i, n) in list.enumerated() where place[n] == nil { place[n] = i }
            // what was never placed goes at the end, by name
            let placed: [(path: String, at: Int)] = byName.enumerated().map { i, p in
                (path: p, at: place[Workspace.displayName(p)] ?? list.count + i)
            }
            return placed.sorted { $0.at < $1.at }.map(\.path)
        }
    }

    // folders, then files, as Explorer shows them in one folder
    private func shown(in folder: String) -> (folders: [String], files: [String]) {
        let sort = SettingsStore.shared.explorerSort
        return (ordered(folders.filter { Workspace.parent($0) == folder }, in: folder, sort),
                ordered((names + documents).filter { Workspace.parent($0) == folder }, in: folder, sort))
    }

    // the ones of the same kind just over and under it
    func neighbors(_ path: String) -> (above: String?, below: String?) {
        let all = shown(in: Workspace.parent(path))
        let list = folders.contains(path) ? all.folders : all.files
        guard let i = list.firstIndex(of: path) else { return (nil, nil) }
        return (i > 0 ? list[i - 1] : nil, i + 1 < list.count ? list[i + 1] : nil)
    }

    // Custom Order: a file or a folder goes next to another one (from another folder: it moves there first)
    func arrange(_ path: String, next target: String, after: Bool) {
        let folder = Workspace.parent(target)
        guard path != target else { return }
        if Workspace.parent(path) != folder {
            move(path, to: folder)
            let new = Workspace.join(folder, Workspace.displayName(path))
            // it couldn't move (the notice says why)
            guard new != path, !isListed(path), !folders.contains(path), isListed(new) || folders.contains(new) else { return }
        }
        let all = shown(in: folder)
        var list = (all.folders + all.files).map(Workspace.displayName)
        let name = Workspace.displayName(path)
        list.removeAll { $0 == name }
        guard let i = list.firstIndex(of: Workspace.displayName(target)) else { return }
        list.insert(name, at: after ? i + 1 : i)
        customOrder[folder] = list
        saveOrder()
    }

    // Custom Order starts from what was on screen (the folders already arranged by hand stay as they are)
    func startCustomOrder(from old: ExplorerSort) {
        guard old != .custom else { return }
        var o = customOrder
        var level: [String: [String]] = [:]
        for f in folders + names + documents { level[Workspace.parent(f), default: []].append(f) }
        for (folder, items) in level where o[folder] == nil {
            let dirs = Set(items).intersection(folders)
            let list = ordered(items.filter { dirs.contains($0) }, in: folder, old) + ordered(items.filter { !dirs.contains($0) }, in: folder, old)
            o[folder] = list.map(Workspace.displayName)
        }
        if o != customOrder { customOrder = o; saveOrder() }
    }

    private func saveOrder() { UserDefaults.standard.set(customOrder, forKey: orderKey) }

    // a new name or another place: the order made by hand follows
    private func orderFollows(_ old: String, _ new: String) {
        if let d = itemDates[old] { itemDates[new] = d }
        guard !customOrder.isEmpty else { return }
        var o = customOrder
        let from = Workspace.parent(old), to = Workspace.parent(new)
        if let i = o[from]?.firstIndex(of: Workspace.displayName(old)) {
            if from == to { o[from]?[i] = Workspace.displayName(new) } else { o[from]?.remove(at: i) }
        }
        for (k, v) in o where k == old || k.hasPrefix(old + "/") {
            o[k] = nil
            o[new + String(k.dropFirst(old.count))] = v
        }
        if o != customOrder { customOrder = o; saveOrder() }
    }

    // the dates, read away from the interface
    func loadDates() {
        guard SettingsStore.shared.explorerSort.usesDates else { return }
        let base = root
        let files = names + documents
        let dirs = folders
        reader.async { [weak self] in
            func date(_ p: String) -> Date? {
                (try? base.appendingPathComponent(p).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            }
            var out: [String: Date] = [:]
            for f in files {
                guard let d = date(f) else { continue }
                out[f] = d
                var p = Workspace.parent(f)
                while !p.isEmpty {
                    if let o = out[p], o >= d { break }
                    out[p] = d
                    p = Workspace.parent(p)
                }
            }
            for d in dirs where out[d] == nil { out[d] = date(d) }
            DispatchQueue.main.async {
                guard let self = self, self.root == base, out != self.itemDates else { return }
                self.objectWillChange.send()
                self.itemDates = out
            }
        }
    }

    // written now: it goes with the newest, and so do the folders it is in
    private func touched(_ paths: [String]) {
        guard SettingsStore.shared.explorerSort.usesDates, !paths.isEmpty else { return }
        // typing saves again and again: the interface is drawn again only when something changes place
        let before = tree.map(\.path)
        let now = Date()
        for path in paths {
            var p = path
            while !p.isEmpty { itemDates[p] = now; p = Workspace.parent(p) }
        }
        if tree.map(\.path) != before { objectWillChange.send() }
    }

    // every folder, as in the tree with all of them open (the choice of a folder)
    var foldersInOrder: [String] {
        folders.sorted { a, b in
            let x = a.components(separatedBy: "/"), y = b.components(separatedBy: "/")
            for i in 0..<min(x.count, y.count) where x[i] != y[i] { return x[i].localizedStandardCompare(y[i]) == .orderedAscending }
            return x.count < y.count
        }
    }

    func toggleExpanded(_ folder: String) {
        if expanded.contains(folder) { expanded.remove(folder) } else { expanded.insert(folder) }
    }
    
    func collapseAll() { expanded = [] }
    
    // Explorer scrolls to a row (the AI works on it); the id makes the same path count again
    struct RevealRow: Equatable {
        let path: String
        let id = UUID()
    }
    // the window shows a view of the side bar: (view, only ask if it may) → false: it can't be shown now
    var showSide: ((SideView, Bool) -> Bool)?

    // Opens every folder above a file, so it's visible in the Explorer
    func reveal(_ path: String) {
        var p = Workspace.parent(path)
        var add = Set<String>()
        while !p.isEmpty {
            add.insert(p)
            p = Workspace.parent(p)
        }
        if !add.isSubset(of: expanded) { expanded.formUnion(add) }
    }
    
    // MARK: Saving
    
    func setContent(_ name: String, _ text: String) {
        guard !loading.contains(name) else { return }      // still downloading: an empty text must never overwrite it
        contents[name] = text
        NotificationCenter.default.post(name: .workspaceTextChanged, object: name)     // the Live Preview follows
        dirty.insert(name)
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }
    
    func flush(sync: Bool = false) {
        saveWork?.cancel()
        guard !dirty.isEmpty else { return }
        let pairs: [(String, String)] = dirty.compactMap { n in contents[n].map { (n, $0) } }
        let jobs: [(URL, String)] = pairs.map { (url($0.0), $0.1) }
        if let op = remoteOps { for (n, t) in pairs { op(.write(n, t)) } }
        if !pairs.isEmpty {
            NotificationCenter.default.post(name: .workspaceSaved, object: nil, userInfo: ["files": pairs.map(\.0)])
        }
        dirty.removeAll()
        touched(pairs.map(\.0))
        let work: () -> Void = { for (u, t) in jobs { Workspace.coordWrite(t, to: u) } }
        if sync { io.sync(execute: work) } else { io.async(execute: work) }
    }
    
    // Files written by a Python program (open("out.txt", "w")) or downloaded from GitHub
    // are saved in the folder, like on a computer
    func applyPythonWrites(_ files: [String: String]) {
        guard !files.isEmpty else { return }
        flush(sync: true)
        var openChanged = false
        for (path, given) in files {
            guard !path.hasPrefix(".."), !path.contains("/../") else { continue }
            let text = ExtMakers.stamp(path, given, in: self)
            let u = url(path)
            if GitHash.isMarker(text) {
                // a binary file from Git (an image, a zip…): written as it is, never shown in the editor
                guard GitHash.isBinary(text) else { continue }
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                Workspace.writeGitFile(text, to: u)
                remoteOps?(.upload(path))
                continue
            }
            guard Workspace.isText(path) else {
                // a PDF or a picture whose bytes happen to be text: before it was lost
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                Workspace.coordWrite(text, to: u)
                remoteOps?(.upload(path))
                continue
            }
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            Workspace.coordWrite(text, to: u)
            remoteOps?(.write(path, text))
            if contents[path] != nil {
                contents[path] = text
                if openNames.contains(path) { openChanged = true }
            }
        }
        refresh()
        if openChanged { reloadToken += 1 }
        NotificationCenter.default.post(name: .workspaceFilesWritten, object: nil, userInfo: ["files": Array(files.keys)])
    }
    
    // MARK: File access
    
    func content(of name: String) -> String { contents[name] ?? "" }
    
    // The text of a file, also when it isn't open
    // A file for the Live Preview: what's in the editor (also not saved yet), otherwise the file on disk
    func previewData(_ path: String) -> Data? {
        if let t = contents[path] { return Data(t.utf8) }
        let u = url(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        return try? Data(contentsOf: u)
    }
    
    func readText(_ name: String) -> String { contents[name] ?? Workspace.coordRead(url(name)) ?? "" }

    // the text of a file only if it's already in memory (open or loaded): never reads the disk or iCloud
    func cachedText(_ name: String) -> String? { contents[name] }
    
    func binding(for name: String) -> Binding<String> {
        Binding(get: { self.contents[name] ?? "" },
                set: { self.setContent(name, $0) })
    }
    
    // Same as allTextFiles, but the files that aren't open are read away from the interface
    // (a folder in iCloud Drive can take seconds to answer, and the app would freeze meanwhile).
    // It runs after the saves already queued, so Python always gets what was just written.
    //
    // forFile: the file being run. Only its folder (with the subfolders) and the files at the top of the
    // workspace are passed: that's what open("dati.txt") and import can reach, and a big iCloud folder
    // with every exercise took more than 30 seconds to read at every Run.
    // A file not changed since the last time isn't read again (its date is checked, which is instant).
    static var readingForRun = 0        // on the main thread: how many runs are waiting for their files

    func loadTextFiles(forFile: String? = nil, _ done: @escaping ([String: String]) -> Void) {
        Workspace.readingForRun += 1
        let scope = forFile.map(Workspace.parent) ?? ""
        let list = Array(names.filter { n in
            scope.isEmpty || n.hasPrefix(scope + "/") || !n.contains("/")
        }.prefix(300))
        let cached = contents
        let base = root
        let readQ = reader
        io.async { [weak self] in
            let t0 = Date()
            var out: [String: String] = [:]
            var missing: [String] = []         // still in iCloud
            var total = 0
            for n in list {
                if let c = cached[n] {
                    out[n] = c
                } else if Workspace.isOnDevice(base.appendingPathComponent(n)) {
                    guard let c = self?.readForPython(base, n) else { continue }
                    out[n] = c
                } else {
                    missing.append(n)
                    continue
                }
                total += out[n]?.utf8.count ?? 0
                if total > 8_000_000 { break }
            }
            func finish(_ files: [String: String]) {
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                DispatchQueue.main.async {
                    if ms > 150 { Perf.note("Reading the files of the folder for Python: \(ms) ms") }
                    Workspace.readingForRun -= 1
                    done(files)
                }
            }
            guard !missing.isEmpty else { finish(out); return }
            // the files iCloud hasn't downloaded yet wait on another queue, so the saves aren't held up
            // (before, the whole save queue waited for iCloud and the first Run seemed not to start)
            readQ.async {
                var all = out
                for n in missing.prefix(50) {
                    let u = base.appendingPathComponent(n)
                    try? FileManager.default.startDownloadingUbiquitousItem(at: u)
                    if let c = Workspace.coordRead(u) { all[n] = c }
                }
                finish(all)
            }
        }
    }
    
    // Files read for Python, with the date they had: used only on the io queue
    private var diskCache: [String: (date: Date, text: String)] = [:]
    
    // A file for Python: from the cache if its date didn't change, otherwise read directly
    // (fast when iCloud has it on the iPad); only if that fails the coordinated read downloads it
    private func readForPython(_ base: URL, _ name: String) -> String? {
        let u = base.appendingPathComponent(name)
        let key = u.path
        let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let d = date, let e = diskCache[key], e.date == d { return e.text }
        guard let text = (try? String(contentsOf: u, encoding: .utf8)) ?? Workspace.coordRead(u) else { return nil }
        if let d = date { diskCache[key] = (d, text) }
        return text
    }
    
    // Coming back to the app: the folder is read again away from the interface, then the list is updated
    // preloadFirst: at launch, the file that will be opened is read here too (not on the interface)
    func refreshInBackground(preloadFirst: Bool = false, _ then: (() -> Void)? = nil) {
        let base = root
        var open = openNames.filter { !dirty.contains($0) }
        if preloadFirst, open.isEmpty, let d = UserDefaults.standard.dictionary(forKey: tabsKey),
           let saved = d["open"] as? [String] {
            open = saved        // the tabs of last time, read here instead of on the interface
        }
        io.async { [weak self] in
            let t0 = Date()
            var found = Set<String>()
            var dirs = Set<String>()
            var docs = Set<String>()
            Workspace.scanFolder(base, "", 0, &found, &dirs, &docs)
            if preloadFirst && open.isEmpty {
                let sortedFound = Workspace.sorted(found)
                if let f = sortedFound.first(where: Workspace.isPython) ?? sortedFound.first { open = [f] }
            }
            var texts: [String: String] = [:]
            var later: [String] = []       // not on the iPad yet: downloaded without blocking this queue
            for n in open where found.contains(n) {
                if let c = Workspace.quickRead(base.appendingPathComponent(n)) { texts[n] = c } else { later.append(n) }
            }
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            DispatchQueue.main.async {
                guard let self = self, self.root == base else { return }
                if ms > 150 { Perf.note("Reading the folder: \(ms) ms") }
                let sortedNames = Workspace.sorted(found)
                if sortedNames != self.names { self.names = sortedNames }
                let sortedDirs = Workspace.sorted(dirs)
                if sortedDirs != self.folders { self.folders = sortedDirs }
                self.setDocuments(docs)
                self.loadDates()
                self.openNames.removeAll { !found.contains($0) && !docs.contains($0) }
                if let a = self.activeName, !found.contains(a) && !docs.contains(a) { self.activeName = self.openNames.last }
                for (n, c) in texts where !self.dirty.contains(n) && c != self.contents[n] {
                    let wasLoaded = self.contents[n] != nil
                    self.contents[n] = c
                    if wasLoaded { self.reloadToken += 1 }
                }
                for n in later where self.openNames.contains(n) && self.contents[n] != nil {
                    self.loadInBackground(n, replace: true)     // changed on another device: updated when it arrives
                }
                then?()
            }
        }
    }
    
    // All the text files of the folder, so Python can open() them and import the other .py files
    func allTextFiles() -> [String: String] {
        var out: [String: String] = [:]
        var total = 0
        for n in names.prefix(300) {
            // never waits for iCloud (search runs on the interface): a file still downloading is skipped
            guard let c = contents[n] ?? Workspace.quickRead(url(n)) else { continue }
            total += c.utf8.count
            if total > 8_000_000 { break }
            out[n] = c
        }
        return out
    }
    
    // The same, read away from the interface for the status of Source Control. pending: the files iCloud
    // hasn't downloaded yet (they're asked to download): their status waits, instead of looking deleted.
    // Before, the status read every file on the interface and the app froze while a folder downloaded.
    // The files that aren't text (images, zips…) are given as their git id (GitHash.shaPrefix), kept in a
    // cache with their date and size, so a big image isn't read again at every check.
    // left: another folder was opened in the meantime
    func loadFilesForGit(_ done: @escaping (_ files: [String: String], _ pending: Set<String>) -> Void, left: (() -> Void)? = nil) {
        let list = names
        let docs = documents
        let cached = contents
        let base = root
        reader.async { [weak self] in
            var out: [String: String] = [:]
            var pending = Set<String>()
            for n in list {
                if let c = cached[n] { out[n] = c; continue }
                let u = base.appendingPathComponent(n)
                if let c = Workspace.quickRead(u) {
                    out[n] = c
                } else if Workspace.isOnDevice(u), let d = try? Data(contentsOf: u) {
                    out[n] = GitHash.shaPrefix + GitHash.blob(data: d)     // named like text but it isn't UTF-8
                } else {
                    pending.insert(n)
                }
            }
            for n in docs {
                let u = base.appendingPathComponent(n)
                if let id = Workspace.gitID(u) {
                    if id != "too-big" { out[n] = GitHash.shaPrefix + id }        // over 25 MB: not synced
                } else {
                    pending.insert(n)
                }
            }
            DispatchQueue.main.async {
                guard let self = self, self.root == base else { left?(); return }
                done(out, pending)
            }
        }
    }
    
    // Every file of the folder for Source Control (with no limit, unlike what Python gets): the text files as
    // text, the others (images, zips, fonts…) as a marker with their bytes (GitHash).
    // Read away from the interface: a big folder, or one still in iCloud, froze the app at every Sync and Publish
    func filesForGit() async -> [String: String] {
        let texts = names, docs = documents, cached = contents, base = root
        return await withCheckedContinuation { c in
            reader.async { c.resume(returning: Workspace.readForGit(texts, docs, cached, base)) }
        }
    }

    // only these (Commit, Stash): the ones that changed, already on the iPad
    func filesForGit(only paths: [String]) -> [String: String] {
        let want = Set(paths)
        return Workspace.readForGit(names.filter(want.contains), documents.filter(want.contains), contents, root)
    }

    private static func readForGit(_ texts: [String], _ docs: [String], _ cached: [String: String], _ base: URL) -> [String: String] {
        var out: [String: String] = [:]
        for n in texts {
            let u = base.appendingPathComponent(n)
            if let c = cached[n] ?? coordRead(u) {
                out[n] = c
            } else if let d = coordReadData(u), d.count <= GitHash.maxSize {
                out[n] = GitHash.marker(d)
            }
        }
        for n in docs {
            guard let d = coordReadData(base.appendingPathComponent(n)), d.count <= GitHash.maxSize else { continue }
            out[n] = GitHash.marker(d)
        }
        return out
    }

    // before readText for an AI, a Gist…: a file still in iCloud is downloaded without stopping the interface
    func bringHere(_ name: String) async {
        guard contents[name] == nil, names.contains(name) else { return }
        let u = url(name)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            reader.async {
                if !Workspace.isOnDevice(u) { _ = Workspace.coordRead(u) }
                c.resume()
            }
        }
    }

    // the git id of a file that isn't text, from a cache (date + size) or computed; nil if still in iCloud
    nonisolated(unsafe) private static var gitIDs: [String: (date: Date, size: Int, id: String)] = [:]
    private static let gitIDLock = NSLock()
    static func gitID(_ u: URL) -> String? {
        guard isOnDevice(u) else {
            try? FileManager.default.startDownloadingUbiquitousItem(at: u)
            return nil
        }
        let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let date = v?.contentModificationDate ?? .distantPast, size = v?.fileSize ?? -1
        gitIDLock.lock()
        let hit = gitIDs[u.path]
        gitIDLock.unlock()
        if let h = hit, h.date == date, h.size == size { return h.id }
        guard let d = try? Data(contentsOf: u) else { return nil }
        let id = d.count <= GitHash.maxSize ? GitHash.blob(data: d) : "too-big"
        gitIDLock.lock()
        gitIDs[u.path] = (date, size, id)
        gitIDLock.unlock()
        return id
    }
    
    func bps(for name: String) -> Set<Int> { Set(breakpoints[bkey(name)] ?? []) }
    
    func toggleBreakpoint(_ name: String, line: Int) {
        var s = bps(for: name)
        if s.contains(line) { s.remove(line) } else { s.insert(line) }
        breakpoints[bkey(name)] = s.sorted()
    }
    
    func open(_ name: String) {
        // images, audio, archives, binaries…: the tab shows a viewer, nothing is read here
        if contents[name] == nil && !loading.contains(name) && Workspace.isText(name) {
            // on the iPad: read at once; still in iCloud: the tab opens with "Downloading from iCloud…"
            // and the text arrives when it's downloaded (the app doesn't freeze in the meantime)
            if let c = Workspace.quickRead(url(name)) {
                contents[name] = c
            } else {
                loadInBackground(name)
            }
        }
        if !openNames.contains(name) {
            openNames.append(name)
            if notebooksAsText.contains(name) { notebooksAsText.remove(name) }
        }
        activeName = name
        reveal(name)
    }
    
    // MARK: Files that iCloud is still downloading
    
    // the files being downloaded: their tab shows "Downloading from iCloud…" and they can't be edited or run yet
    @Published private(set) var loading: Set<String> = []
    private let reader = DispatchQueue(label: "ws.read", qos: .userInitiated, attributes: .concurrent)
    
    // replace: the file is already open (its text was changed on another device): the tab stays usable
    // and the new text replaces the old one only if nothing was typed meanwhile
    func loadInBackground(_ name: String, replace: Bool = false) {
        if !replace {
            guard !loading.contains(name) else { return }
            loading.insert(name)
        }
        let u = url(name)
        let base = root
        reader.async { [weak self] in
            try? FileManager.default.startDownloadingUbiquitousItem(at: u)
            let t0 = Date()
            let text = Workspace.coordRead(u)       // waits for iCloud, but away from the interface
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            DispatchQueue.main.async {
                guard let self = self, self.root == base else { return }
                if ms > 150 { Perf.note("Downloading \(Workspace.displayName(name)) from iCloud: \(ms) ms") }
                if replace {
                    if let c = text, !self.dirty.contains(name), c != self.contents[name] {
                        self.contents[name] = c
                        self.reloadToken += 1
                    }
                    return
                }
                self.loading.remove(name)
                if let c = text {
                    if self.contents[name] == nil {
                        self.contents[name] = c
                        self.reloadToken += 1
                    }
                } else if Workspace.isOnDevice(u) {
                    // it's on the iPad but it isn't UTF-8 text (a binary file with a text-like name)
                    self.notice = "\(Workspace.displayName(name)) can't be shown in the editor: it's binary or uses an unsupported text encoding."
                    self.openNames.removeAll { $0 == name }
                    if self.activeName == name { self.activeName = self.openNames.last }
                } else {
                    self.notice = "Couldn't download \(Workspace.displayName(name)) from iCloud. Check the connection and open it again."
                    self.openNames.removeAll { $0 == name }
                    if self.activeName == name { self.activeName = self.openNames.last }
                }
            }
        }
    }
    
    func close(_ name: String) {
        flush()
        openNames.removeAll { $0 == name }
        if activeName == name { activeName = openNames.last }
    }
    
    // MARK: Creating
    
    // Removes characters that can't be in a file name
    private static func clean(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        s = String(s.drop { $0 == " " })
        return s
    }
    
    func exists(_ path: String) -> Bool {
        let l = path.lowercased()
        return names.contains { $0.lowercased() == l } || folders.contains { $0.lowercased() == l }
            || documents.contains { $0.lowercased() == l }
    }
    
    // The name is kept as it is written, also without an extension (like VS Code; asked by Tommaso on 24 Dec)
    func newFile(named raw: String, in folder: String = "", text: String = "") {
        if let p = newFileProblem(raw, in: folder) { notice = p; return }
        let path = Workspace.join(folder, Workspace.clean(raw))
        Workspace.coordWrite(text, to: url(path))
        remoteOps?(.write(path, text))
        contents[path] = text
        names.append(path)
        names = Workspace.sorted(Set(names))
        touched([path])
        open(path)
    }

    // why a file with this name can't be created (nil: it can)
    func newFileProblem(_ raw: String, in folder: String) -> String? {
        let name = Workspace.clean(raw)
        if name.isEmpty || name == "." { return "Please enter a file name." }
        if !Workspace.isText(name) {
            return "\(name) isn't a text file: only text files can be created here (code, .txt, .csv, .json, .md…)."
        }
        return exists(Workspace.join(folder, name)) ? "\(name) already exists." : nil
    }
    
    // A file written by Claude (Chat, Agent mode): the open editor shows it at once
    func agentWrite(_ path: String, _ text: String) {
        if contents[path] != nil {
            setContent(path, ExtMakers.stamp(path, text, in: self))
            flush()
            objectWillChange.send()          // the editor reads the new text
        } else {
            applyPythonWrites([path: text])
        }
    }

    func newFolder(named raw: String, in folder: String = "") {
        let name = Workspace.clean(raw)
        guard !name.isEmpty, !name.hasPrefix(".") else { notice = "Please enter a folder name."; return }
        let path = Workspace.join(folder, name)
        guard !exists(path) else { notice = "\(name) already exists."; return }
        do {
            try FileManager.default.createDirectory(at: url(path), withIntermediateDirectories: true)
        } catch {
            notice = "Couldn't create the folder."; return
        }
        remoteOps?(.mkdir(path))
        folders = Workspace.sorted(Set(folders + [path]))
        if !folder.isEmpty { expanded.insert(folder) }
        expanded.insert(path)
        touched([path])
    }
    
    // MARK: Deleting
    
    private func removeItem(_ path: String) -> Bool {
        var ok = false
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url(path), options: .forDeleting, error: &err) { u in
            ok = (try? FileManager.default.removeItem(at: u)) != nil
        }
        return ok
    }
    
    private func forget(_ name: String) {
        dirty.remove(name)
        contents[name] = nil
        breakpoints[bkey(name)] = nil
        PDFTabs.shared.forget(bkey(name))
        names.removeAll { $0 == name }
        openNames.removeAll { $0 == name }
        if activeName == name { activeName = openNames.last }
    }
    
    // MARK: Trash: a deleted file or folder is moved here first, so Undo (Restore Last Deleted) can bring it back.
    // Like VS Code (Move to Trash). The last 20 deletions are kept, older ones are removed for good.
    
    struct Trashed: Codable {
        let path: String            // where it was in the folder
        let root: String            // the folder it was in
        let stored: String          // where it is now, inside the trash
        let isFolder: Bool
        let date: Date
    }
    
    static var trashRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Trash", isDirectory: true)
    }
    private static let trashKey = "ws.trash.v1"
    private var trash: [Trashed] {
        get {
            guard let d = UserDefaults.standard.data(forKey: Workspace.trashKey),
                  let t = try? JSONDecoder().decode([Trashed].self, from: d) else { return [] }
            return t
        }
        set { if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: Workspace.trashKey) } }
    }
    // Settings › Storage: the deleted files go away for good
    static func emptyTrash() {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: trashRoot, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
        UserDefaults.standard.removeObject(forKey: trashKey)
        AppNotifications.shared.clearUndo()
    }
    var lastTrashed: Trashed? { trash.last(where: { $0.root == root.path }) }
    
    // moves it into the trash (false: it couldn't, and nothing was deleted)
    private func moveToTrash(_ path: String, isFolder: Bool) -> Bool {
        let fm = FileManager.default
        let dir = Workspace.trashRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(Workspace.displayName(path))
        var moved = false
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url(path), options: .forMoving, error: &err) { u in
            moved = (try? fm.moveItem(at: u, to: dest)) != nil
        }
        guard moved else { try? fm.removeItem(at: dir); return false }
        var t = trash
        t.append(Trashed(path: path, root: root.path, stored: dest.path, isFolder: isFolder, date: Date()))
        while t.count > 20 {
            let old = t.removeFirst()
            try? fm.removeItem(at: URL(fileURLWithPath: old.stored).deletingLastPathComponent())
        }
        trash = t
        return true
    }
    
    // File › Restore Last Deleted: back where it was
    func restoreLastDeleted() {
        guard let item = lastTrashed else { notice = "Nothing to restore."; return }
        restore(item)
    }

    // the Undo of the notification: that file, also if others were deleted after it
    func restoreDeleted(_ stored: String) {
        guard let item = trash.last(where: { $0.stored == stored }) else {
            AppNotifications.shared.clearUndo(stored)
            notice = "It isn't in the Trash of Idle any more."
            return
        }
        guard item.root == root.path else {
            notice = "Open the folder \(URL(fileURLWithPath: item.root).lastPathComponent) again to bring back \(Workspace.displayName(item.path))."
            return
        }
        restore(item)
    }

    private func restore(_ item: Trashed) {
        let fm = FileManager.default
        var path = item.path
        if exists(path) {
            let ext = Workspace.ext(path)
            let base = ext.isEmpty ? path : String(path.dropLast(ext.count + 1))
            path = base + " (restored)" + (ext.isEmpty ? "" : "." + ext)
        }
        let dest = url(path)
        try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? fm.moveItem(at: URL(fileURLWithPath: item.stored), to: dest)) != nil else {
            notice = "Couldn't restore \(Workspace.displayName(item.path))."; return
        }
        try? fm.removeItem(at: URL(fileURLWithPath: item.stored).deletingLastPathComponent())
        trash = trash.filter { $0.stored != item.stored }
        refresh()
        sendRestored(path, isFolder: item.isFolder)
        if !item.isFolder, names.contains(path) { open(path) }
        AppNotifications.shared.clearUndo(item.stored)
        AppNotifications.shared.post("Restored \(Workspace.displayName(path)).")
    }

    // a folder of another computer (SSH, Live Share): it was deleted there too, so it goes back there
    private func sendRestored(_ path: String, isFolder: Bool) {
        guard let op = remoteOps else { return }
        func send(_ p: String) { op(Workspace.isText(p) ? .write(p, readText(p)) : .upload(p)) }
        guard isFolder else { send(path); return }
        let prefix = path + "/"
        for d in folders.sorted() where d == path || d.hasPrefix(prefix) { op(.mkdir(d)) }
        for n in names + documents where n.hasPrefix(prefix) { send(n) }
    }

    // What the user, an AI or an extension deletes: it goes to the Trash, and the notification has Undo
    // (Settings › Editor › Files). false: it can't go to the Trash, and the user is asked before it is lost
    @discardableResult func trashItem(_ path: String) -> Bool {
        let isFolder = folders.contains(path)
        let name = Workspace.displayName(path)
        flush(sync: true)
        guard moveToTrash(path, isFolder: isFolder) else {
            MainActor.assumeIsolated {
                AppQuestion.delete("Delete '\(name)' permanently?",
                                   "It couldn't be moved to the Trash of Idle, so it can't be brought back.",
                                   button: "Delete Permanently", userOnly: true) { [weak self] in
                    guard let self = self else { return }
                    if isFolder { self.deleteFolder(path) } else { self.delete(path) }
                }
            }
            return false
        }
        let stored = lastTrashed?.stored
        if isFolder { folderIsGone(path) } else { fileIsGone(path) }
        let st = SettingsStore.shared
        if st.undoDelete, let s = stored {
            AppNotifications.shared.post("Deleted \(name)" + (isFolder ? " and everything in it." : "."),
                                         undo: UndoDelete(stored: s, name: name) { [weak self] in self?.restoreDeleted(s) },
                                         seconds: Double(st.undoSeconds))
        }
        return true
    }

    func delete(_ name: String) {
        flush(sync: true)
        if !moveToTrash(name, isFolder: false) { _ = removeItem(name) }
        fileIsGone(name)
    }

    private func fileIsGone(_ name: String) {
        remoteOps?(.delete(name))
        forget(name)
        if documents.contains(name) { scanDocuments() }
    }

    func deleteFolder(_ folder: String) {
        flush(sync: true)
        guard moveToTrash(folder, isFolder: true) || removeItem(folder) else { notice = "Couldn't delete the folder."; return }
        folderIsGone(folder)
    }

    private func folderIsGone(_ folder: String) {
        remoteOps?(.deleteFolder(folder))
        let prefix = folder + "/"
        for n in names where n.hasPrefix(prefix) { forget(n) }
        // the files that aren't text (PDFs, pictures…) are in their own list: they stayed in Explorer
        for d in documents where d.hasPrefix(prefix) { forget(d) }
        setDocuments(Set(documents.filter { !$0.hasPrefix(prefix) }))
        folders.removeAll { $0 == folder || $0.hasPrefix(prefix) }
        expanded = expanded.filter { $0 != folder && !$0.hasPrefix(prefix) }
    }

    // MARK: Renaming and moving
    
    private func moveItem(_ old: String, _ new: String) -> Bool {
        var moved = false
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url(old), options: .forMoving,
                                       writingItemAt: url(new), options: .forReplacing, error: &err) { o, d in
            moved = (try? FileManager.default.moveItem(at: o, to: d)) != nil
        }
        return moved
    }
    
    // Everything that remembers a file by its path follows it to the new path
    private func remapFile(_ old: String, _ new: String) {
        contents[new] = contents[old]; contents[old] = nil
        if dirty.remove(old) != nil { dirty.insert(new) }
        if let b = breakpoints[bkey(old)] { breakpoints[bkey(new)] = b; breakpoints[bkey(old)] = nil }
        PDFTabs.shared.move(from: bkey(old), to: bkey(new))
        names = Workspace.sorted(Set(names.map { $0 == old ? new : $0 }))
        if documents.contains(old) { setDocuments(Set(documents.map { $0 == old ? new : $0 })) }
        openNames = openNames.map { $0 == old ? new : $0 }
        if activeName == old { activeName = new }
    }
    
    // The new name keeps the old extension if none is given
    func rename(_ old: String, to raw: String) {
        var n = Workspace.clean(raw)
        guard !n.isEmpty else { return }
        if Workspace.ext(n).isEmpty { n += "." + Workspace.ext(old) }
        let other = documents.contains(old)              // a PDF, a picture…: any name is fine
        guard other || Workspace.isText(n) else { notice = "Only text files can be shown here (.py, .txt, .csv, .json, .md…)."; return }
        let new = Workspace.join(Workspace.parent(old), n)
        guard new != old else { return }
        guard new.lowercased() == old.lowercased() || !exists(new) else {
            notice = "A file with this name already exists."; return
        }
        flush(sync: true)
        guard moveItem(old, new) else { notice = "Couldn't rename the file."; return }
        remoteOps?(.rename(old, new))
        orderFollows(old, new)
        remapFile(old, new)
        if other && Workspace.isText(n) { refresh() }    // it became a text file: from one list to the other
    }
    
    // Moves a file or a folder into another folder ("" = top level)
    func move(_ old: String, to folder: String) {
        let new = Workspace.join(folder, Workspace.displayName(old))
        guard new != old, folder != old, !folder.hasPrefix(old + "/") else { return }
        guard !exists(new) else { notice = "\(Workspace.displayName(old)) already exists in that folder."; return }
        if folders.contains(old) {
            if relocateFolder(old, new) { reveal(new) } else { notice = "Couldn't move the folder." }
            return
        }
        flush(sync: true)
        guard moveItem(old, new) else { notice = "Couldn't move the file."; return }
        remoteOps?(.rename(old, new))
        orderFollows(old, new)
        remapFile(old, new)
        reveal(new)
    }
    
    func renameFolder(_ old: String, to raw: String) {
        let n = Workspace.clean(raw)
        guard !n.isEmpty, !n.hasPrefix(".") else { return }
        let new = Workspace.join(Workspace.parent(old), n)
        guard new != old else { return }
        guard new.lowercased() == old.lowercased() || !exists(new) else {
            notice = "A folder with this name already exists."; return
        }
        if !relocateFolder(old, new) { notice = "Couldn't rename the folder." }
    }

    // a folder with a new path (a new name or another place), and everything in it
    private func relocateFolder(_ old: String, _ new: String) -> Bool {
        flush(sync: true)
        guard moveItem(old, new) else { return false }
        remoteOps?(.rename(old, new))
        orderFollows(old, new)
        let prefix = old + "/"
        for f in names where f.hasPrefix(prefix) {
            remapFile(f, new + "/" + String(f.dropFirst(prefix.count)))
        }
        for f in documents where f.hasPrefix(prefix) {
            remapFile(f, new + "/" + String(f.dropFirst(prefix.count)))
        }
        func mapped(_ d: String) -> String {
            if d == old { return new }
            if d.hasPrefix(prefix) { return new + "/" + String(d.dropFirst(prefix.count)) }
            return d
        }
        setDocuments(Set(documents.map(mapped)))
        folders = Workspace.sorted(Set(folders.map(mapped)))
        expanded = Set(expanded.map(mapped))
        loadDates()
        return true
    }
}

// MARK: - Folder picker

struct FolderPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    
    func makeCoordinator() -> Coordinator { Coordinator(onPick) }
    
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        p.allowsMultipleSelection = false
        p.delegate = context.coordinator
        return p
    }
    
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(_ f: @escaping (URL) -> Void) { onPick = f }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) }
        }
    }
}
