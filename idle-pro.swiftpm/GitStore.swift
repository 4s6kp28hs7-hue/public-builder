import SwiftUI

// MARK: - Source Control of a folder connected to a GitHub repository
// What is saved (in the hidden folder .idle-git of the workspace, never sent to GitHub):
//  · base     the files as they are on GitHub at the last sync (commit), with their git ids
//  · pending  the commits made on the iPad and not yet sent (the ↑ of the status bar)
//  · objects  the text of every version known, so diffs and "Discard Changes" work offline
// "head" = base + pending: the changes of the Source Control view are the folder compared with head.

struct GitEntry: Codable, Equatable {
    var remote: String?        // id of the file on GitHub (nil = only in a commit not sent yet)
    var local: String          // id of the text as saved on the iPad (\n line endings)
}

struct PendingCommit: Codable, Identifiable {
    var id = UUID()
    var message: String
    var date: Date
    var files: [String: String?]   // new text of each file; nil = deleted
}

// git stash: the changes put aside (text of each file; nil = the file was deleted)
struct GitStash: Codable, Identifiable {
    var id = UUID()
    var message: String
    var date: Date
    var branch: String
    var files: [String: String?]
    var base: [String: String]? = nil           // the version of each file it started from (nil: an old stash)
}

struct GitLink: Codable {
    var owner: String
    var repo: String
    var branch: String
    var commit: String = ""                 // "" = the repository has no commits yet
    var base: [String: GitEntry] = [:]
    var pending: [PendingCommit] = []
    var lastSync: Date?
    var staged: [String]? = nil             // Staged Changes (paths); nil/empty = nothing staged
    var stashes: [GitStash]? = nil          // git stash: newest first

    var fullName: String { owner + "/" + repo }
    var webURL: URL? { URL(string: "https://github.com/\(owner)/\(repo)") }

    // base with the commits of the iPad applied
    var head: [String: GitEntry] {
        var h = base
        for c in pending {
            for (p, t) in c.files {
                if let t = t {
                    h[p] = GitEntry(remote: nil, local: GitHash.blob(t))
                } else {
                    h[p] = nil
                }
            }
        }
        return h
    }
}

enum GitChangeKind: String {
    case modified = "M", added = "U", deleted = "D"

    var title: String {
        switch self {
        case .modified: return "Modified"
        case .added: return "Untracked"
        case .deleted: return "Deleted"
        }
    }

    // gitDecoration.modifiedResourceForeground / untracked / deleted of VS Code
    var color: Color {
        switch self {
        case .modified: return Color(hex: 0xE2C08D)
        case .added: return Color(hex: 0x73C991)
        case .deleted: return Color(hex: 0xC74E39)
        }
    }
}

struct GitChange: Identifiable, Hashable {
    let path: String
    let kind: GitChangeKind
    var id: String { path }
}

@MainActor
final class GitStore: ObservableObject {
    @Published private(set) var link: GitLink?
    @Published private(set) var changes: [GitChange] = []
    @Published private(set) var busy: String?            // "Syncing…", "Cloning…"…
    @Published private(set) var incoming: Int?           // commits on GitHub not downloaded yet (nil = unknown)
    @Published var message = ""                          // the commit message box
    @Published var error: String?
    @Published var info: String?
    @Published private(set) var version = 0              // changes when head changes (gutter marks follow it)
    @Published private(set) var branches: [GitHubBranch] = []
    @Published private(set) var history: [GitHubCommitInfo] = []   // the GRAPH section (commits on GitHub)
    @Published private(set) var historyLoading = false
    private var commitFileCache: [String: [GitHubCommitFile]] = [:]

    private var root: URL?
    private var headCache: [String: GitEntry] = [:]
    private var objects: [String: String] = [:]
    private var statusTask: Task<Void, Never>?
    private var statusWork: Task<Void, Never>?

    var isLinked: Bool { link != nil }
    var outgoing: Int { link?.pending.count ?? 0 }
    var changeMap: [String: GitChangeKind] {
        Dictionary(changes.map { ($0.path, $0.kind) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Files of .idle-git

    private var gitDir: URL? { root?.appendingPathComponent(".idle-git", isDirectory: true) }
    private var stateURL: URL? { gitDir?.appendingPathComponent("state.json") }
    private func objectURL(_ sha: String) -> URL? {
        gitDir?.appendingPathComponent("objects", isDirectory: true).appendingPathComponent(sha)
    }

    // Called when the window opens a folder: reads its connection to GitHub (if any)
    func attach(_ ws: Workspace) {
        let r = ws.rootURL
        guard r != root else { return }
        root = r
        objects = [:]
        changes = []
        incoming = nil
        error = nil
        message = ""
        history = []
        branches = []
        commitFileCache = [:]
        if let u = stateURL, let d = try? Data(contentsOf: u),
           let l = try? JSONDecoder().decode(GitLink.self, from: d) {
            setLink(l)
            refreshStatus(ws)
        } else {
            setLink(nil)
        }
    }

    private func setLink(_ l: GitLink?) {
        link = l
        headCache = l?.head ?? [:]
        version += 1
    }

    private func save(_ l: GitLink) {
        setLink(l)
        guard let dir = gitDir, let u = stateURL else { return }
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("objects"), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: u, options: .atomic) }
    }

    // a text is kept in memory too; a binary file only on disk, as its bytes (objects/<id>.bin)
    private func saveObject(_ text: String) {
        let sha = GitHash.blob(text)
        if let d = GitHash.bytes(text) {
            guard let u = objectURL(sha)?.appendingPathExtension("bin"), !FileManager.default.fileExists(atPath: u.path) else { return }
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: u, options: .atomic)
            return
        }
        objects[sha] = text
        guard let u = objectURL(sha), !FileManager.default.fileExists(atPath: u.path) else { return }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: u, options: .atomic)
    }

    private func object(_ sha: String) -> String? {
        if let t = objects[sha] { return t }
        if let u = objectURL(sha)?.appendingPathExtension("bin"), let d = try? Data(contentsOf: u) { return GitHash.marker(d) }
        guard let u = objectURL(sha), let d = try? Data(contentsOf: u), let t = String(data: d, encoding: .utf8) else { return nil }
        objects[sha] = t
        return t
    }

    // The file as it was at the last commit ("Discard Changes", stash): a marker for a binary file
    func headText(_ path: String) -> String? {
        guard let e = headCache[path] else { return nil }
        return object(e.local)
    }

    // The same for the diff and the gutter of the editor: only text
    func headTextForDisplay(_ path: String) -> String? {
        guard let t = headText(path), !GitHash.isMarker(t) else { return nil }
        return t
    }

    // MARK: Changes in the folder

    // Called after edits, saves and new files: compares the folder with head, in the background
    func scheduleStatus(_ ws: Workspace, delay: Double = 1.0) {
        guard link != nil else { return }
        statusWork?.cancel()
        statusWork = Task { [weak self, weak ws] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self = self, let ws = ws else { return }
            self.refreshStatus(ws)
        }
    }

    func refreshStatus(_ ws: Workspace) {
        guard link != nil else { changes = []; return }
        // the files are read away from the interface (a folder still downloading from iCloud froze the app)
        ws.loadFilesForGit { [weak self, weak ws] files, pending in
            guard let self = self, self.link != nil else { return }
            self.compareStatus(files, pending: pending)
            // files still in iCloud: look again when they've had time to arrive
            if !pending.isEmpty, let ws = ws { self.scheduleStatus(ws, delay: 4) }
        }
    }
    
    // The changes as they are now, before something that depends on them (checkout, merge, stash, the tools of the AI):
    // with an old list a checkout wrote over a file just changed, without a word (26 Dec)
    func freshen(_ ws: Workspace) async {
        guard link != nil else { return }
        let got: ([String: String], Set<String>)? = await withCheckedContinuation { c in
            ws.loadFilesForGit({ f, p in c.resume(returning: (f, p)) }, left: { c.resume(returning: nil) })
        }
        guard let g = got, link != nil else { return }
        statusTask?.cancel()
        let head = headCache
        let out = await Task.detached { GitStore.compare(g.0, head, pending: g.1) }.value
        if out != changes { changes = out }
    }

    private func compareStatus(_ files: [String: String], pending: Set<String>) {
        let head = headCache
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            let out = await Task.detached(priority: .utility) { GitStore.compare(files, head, pending: pending) }.value
            guard let self = self, !Task.isCancelled else { return }
            if out != self.changes { self.changes = out }
            // a staged file that is no longer changed isn't staged anymore
            if var l = self.link, let st = l.staged, !st.isEmpty {
                let paths = Set(out.map(\.path))
                let kept = st.filter(paths.contains)
                if kept.count != st.count {
                    l.staged = kept
                    self.persist(l)
                }
            }
        }
    }

    nonisolated static func compare(_ files: [String: String], _ head: [String: GitEntry],
                                    pending: Set<String> = []) -> [GitChange] {
        var out: [GitChange] = []
        for (p, t) in files where GitHash.tracked(p) {
            let sha = GitHash.blob(GitHash.normalize(t))
            if let h = head[p] {
                if h.local != sha { out.append(GitChange(path: p, kind: .modified)) }
            } else {
                out.append(GitChange(path: p, kind: .added))
            }
        }
        for p in head.keys where files[p] == nil && !pending.contains(p) {
            out.append(GitChange(path: p, kind: .deleted))
        }
        return out.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    // MARK: Commit (on the iPad: it goes to GitHub with Sync)

    // Commits the Staged Changes, or every change when nothing is staged (like VS Code's smart commit).
    // amend: the changes go into the last commit of the iPad (not synced yet), with the new message if typed
    func commit(_ ws: Workspace, amend: Bool = false) {
        guard var l = link else { return }
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let staged = stagedChanges
        let list = staged.isEmpty ? changes : staged
        if amend {
            guard !l.pending.isEmpty else {
                error = "There's no commit to amend: only the commits not synced yet can be amended."
                return
            }
        } else {
            guard !list.isEmpty else { info = "There are no changes to commit."; return }
            guard !msg.isEmpty else { error = "Please type a commit message first."; return }
        }
        ws.flush(sync: true)
        let files = ws.filesForGit(only: list.map(\.path))
        var f: [String: String?] = [:]
        for c in list {
            if c.kind == .deleted {
                f.updateValue(nil, forKey: c.path)
            } else if let t = files[c.path] {
                let n = GitHash.normalize(t)
                saveObject(n)
                f.updateValue(n, forKey: c.path)
            }
        }
        if amend {
            var last = l.pending.removeLast()
            for (p, t) in f { last.files.updateValue(t, forKey: p) }
            if !msg.isEmpty { last.message = msg }
            last.date = Date()
            l.pending.append(last)
        } else {
            l.pending.append(PendingCommit(message: msg, date: Date(), files: f))
        }
        l.staged = nil
        save(l)
        message = ""
        changes = []
        refreshStatus(ws)
    }

    // "Undo Last Commit": the changes go back to the list, the message back in the box
    func undoLastCommit(_ ws: Workspace) {
        guard var l = link, let last = l.pending.popLast() else { return }
        save(l)
        message = last.message
        refreshStatus(ws)
    }

    // "Discard Changes": the file goes back to the last commit (an untracked file is deleted)
    func discard(_ c: GitChange, _ ws: Workspace) {
        switch c.kind {
        case .added:
            ws.delete(c.path)
        case .modified, .deleted:
            guard let t = headText(c.path) else { error = "The previous version of \(c.path) isn't on this iPad."; return }
            ws.applyPythonWrites([c.path: t])
        }
        refreshStatus(ws)
    }

    // MARK: Sync (download from GitHub, then send the commits of the iPad)

    // send: false = only download (Pull)
    func sync(_ ws: Workspace, preferLocal: Bool = false, send: Bool = true) async {
        guard var l = link else { return }
        guard let api = GitAccount.shared.api else { error = "Sign in to GitHub first."; return }
        guard busy == nil else { return }
        busy = "Syncing…"
        error = nil
        defer { busy = nil }
        ws.flush(sync: true)
        do {
            var working: [String: String] = [:]
            let folder = ws.rootURL
            for (p, t) in await ws.filesForGit() where GitHash.tracked(p) { working[p] = GitHash.normalize(t) }
            // while the files were read: another folder was opened, or a commit was made
            guard ws.rootURL == folder, let now = link else { return }
            l = now
            let headMap = l.head

            var remoteHead = try await api.headCommit(l.owner, l.repo, l.branch)
            if remoteHead == nil {
                // an empty repository: GitHub needs a first file before commits can be made
                try await api.putFirstFile(l.owner, l.repo, l.branch, path: "README.md", content: "# \(l.repo)\n")
                remoteHead = try await api.headCommit(l.owner, l.repo, l.branch)
            }
            guard let rh = remoteHead else { throw GitHubError(status: 0, message: "GitHub didn't return the branch \(l.branch).") }

            // 1. What changed on GitHub
            var conflicts: [String] = []
            var beside: [String] = []           // the names of the copies left next to them
            if rh != l.commit {
                busy = "Downloading…"
                let treeSha = try await api.treeOfCommit(l.owner, l.repo, rh)
                let items = try await api.tree(l.owner, l.repo, treeSha)
                    .filter { GitHash.tracked($0.path) && $0.size <= GitHash.maxSize }
                let remote = Dictionary(items.map { ($0.path, $0.sha) }, uniquingKeysWith: { a, _ in a })
                var download: [String] = []
                var copies: [String] = []
                var deletes: [String] = []
                for p in Set(remote.keys).union(l.base.keys) {
                    let r = remote[p]
                    if l.base[p]?.remote == r { continue }
                    // did the iPad change it (in a commit not sent yet, or in the folder)?
                    let headLocal = headMap[p]?.local
                    let changedHere = headLocal != l.base[p]?.local || working[p].map(GitHash.blob) != headLocal
                    if !changedHere {
                        if r == nil { deletes.append(p); l.base[p] = nil } else { download.append(p) }
                    } else if let r = r, working[p].map(GitHash.blob) == r {
                        download.append(p)          // the same text on both sides: no conflict, no copy
                    } else {
                        conflicts.append(p)
                        if r == nil { l.base[p] = nil } else { download.append(p); copies.append(p) }
                    }
                }
                let texts = try await fetch(download, remote, l, api)
                // changed here while the files were arriving: it stays, like the others changed on both sides
                ws.flush(sync: true)
                let present = ws.filesForGit(only: download)
                for p in download where !copies.contains(p) {
                    if present[p].map({ GitHash.normalize($0) }) != working[p] { conflicts.append(p); copies.append(p) }
                }
                var writes: [String: String] = [:]
                for p in download {
                    guard let t = texts[p], let r = remote[p] else { l.base[p] = nil; continue }
                    saveObject(t)
                    l.base[p] = GitEntry(remote: r, local: GitHash.blob(t))
                    if copies.contains(p) {
                        // both changed it: the iPad's version stays, GitHub's is saved next to it
                        if !preferLocal {
                            let to = GitStore.freeName(p, "GitHub", ws, writes)
                            beside.append(to)
                            writes[to] = t
                        }
                    } else {
                        writes[p] = t
                    }
                }
                if !writes.isEmpty { ws.applyPythonWrites(writes) }
                for p in deletes { ws.delete(p) }
                l.commit = rh
                save(l)
            }

            // 2. Send the commits made on the iPad
            if send && !l.pending.isEmpty {
                busy = "Sending \(l.pending.count) commit\(l.pending.count == 1 ? "" : "s")…"
                var parent = l.commit
                var parentTree = try await api.treeOfCommit(l.owner, l.repo, parent)
                var present = Set(l.base.keys)
                for pc in l.pending {
                    var files: [String: String?] = [:]
                    for (p, t) in pc.files {
                        if let t = t {
                            files.updateValue(t, forKey: p)
                            present.insert(p)
                        } else if present.contains(p) {
                            files.updateValue(nil, forKey: p)       // only what GitHub has can be deleted
                            present.remove(p)
                        }
                    }
                    if files.isEmpty { continue }
                    let tree = try await api.createTree(l.owner, l.repo, base: parentTree, files: files)
                    parent = try await api.createCommit(l.owner, l.repo, message: pc.message, tree: tree,
                                                        parents: [parent], date: pc.date)
                    parentTree = tree
                }
                do {
                    try await api.moveBranch(l.owner, l.repo, l.branch, to: parent)
                } catch let e as GitHubError where e.status == 422 {
                    throw GitHubError(status: 422, message: "Someone pushed to GitHub while syncing: press Sync again.")
                }
                // the new base is the tree just sent
                let items = try await api.tree(l.owner, l.repo, parentTree)
                    .filter { GitHash.tracked($0.path) && $0.size <= GitHash.maxSize }
                var nb: [String: GitEntry] = [:]
                for it in items {
                    if let old = l.base[it.path], old.remote == it.sha {
                        nb[it.path] = old
                    } else {
                        // sent from the iPad: GitHub keeps the text exactly, so the ids are the same
                        nb[it.path] = GitEntry(remote: it.sha, local: it.sha)
                    }
                }
                l.base = nb
                l.commit = parent
                l.pending = []
            }
            l.lastSync = Date()
            save(l)
            incoming = 0
            refreshStatus(ws)
            if !conflicts.isEmpty {
                let names = conflicts.map(Workspace.displayName).joined(separator: ", ")
                let copies = beside.sorted().map(Workspace.displayName).joined(separator: ", ")
                let where_ = copies.isEmpty ? "" : "; GitHub's is in \(copies)"
                info = preferLocal ? "Synced." : "Changed both here and on GitHub: \(names). Your version stays\(where_)."
            } else {
                info = "Synced with \(l.fullName)."
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    // Downloads files, 8 at a time
    private func fetch(_ paths: [String], _ remote: [String: String], _ l: GitLink,
                       _ api: GitHubAPI) async throws -> [String: String] {
        var out: [String: String] = [:]
        var i = 0
        while i < paths.count {
            let chunk = Array(paths[i..<min(i + 8, paths.count)])
            i += 8
            let got = try await withThrowingTaskGroup(of: (String, String?).self) { g -> [(String, String?)] in
                for p in chunk {
                    let sha = remote[p] ?? ""
                    g.addTask { (p, try await api.blob(l.owner, l.repo, sha, path: p)) }
                }
                var r: [(String, String?)] = []
                for try await x in g { r.append(x) }
                return r
            }
            for (p, t) in got { if let t = t { out[p] = GitHash.normalize(t) } }
        }
        return out
    }

    // "name (GitHub).py", then "name (GitHub 2).py"…: a copy left there before isn't written over
    static func freeName(_ path: String, _ from: String, _ ws: Workspace, _ writes: [String: String]) -> String {
        var name = conflictName(path, from)
        var n = 2
        while writes[name] != nil || ws.exists(name) {
            name = conflictName(path, "\(from) \(n)")
            n += 1
        }
        return name
    }

    static func conflictName(_ path: String, _ from: String = "GitHub") -> String {
        let ext = (path as NSString).pathExtension
        let stem = (path as NSString).deletingPathExtension
        return ext.isEmpty ? stem + " (\(from))" : "\(stem) (\(from)).\(ext)"
    }

    // Are there commits on GitHub not downloaded yet? (↓ in the status bar)
    func checkRemote() async {
        guard let l = link, let api = GitAccount.shared.api, busy == nil else { return }
        do {
            guard let rh = try await api.headCommit(l.owner, l.repo, l.branch) else { incoming = 0; return }
            if rh == l.commit || l.commit.isEmpty {
                incoming = rh == l.commit ? 0 : nil
            } else {
                incoming = try await api.aheadBy(l.owner, l.repo, base: l.commit, head: rh)
            }
        } catch {
            incoming = nil
        }
    }

    // MARK: Clone, publish, disconnect

    // Downloads a repository into a new folder of the app (Repos/<name>) and opens it
    func clone(_ repo: GitHubRepo, _ ws: Workspace) async {
        guard let api = GitAccount.shared.api else { error = "Sign in to GitHub first."; return }
        guard busy == nil else { return }
        // already on this iPad: just open it
        for name in Workspace.clonedRepos() {
            let u = Workspace.reposRoot.appendingPathComponent(name).appendingPathComponent(".idle-git/state.json")
            if let d = try? Data(contentsOf: u), let l = try? JSONDecoder().decode(GitLink.self, from: d),
               l.owner == repo.owner, l.repo == repo.name {
                ws.openRepoFolder(name)
                attach(ws)
                return
            }
        }
        busy = "Cloning \(repo.fullName)…"
        error = nil
        defer { busy = nil }
        do {
            var name = repo.name
            var n = 2
            let fm = FileManager.default
            while fm.fileExists(atPath: Workspace.reposRoot.appendingPathComponent(name).path) {
                name = "\(repo.name)-\(n)"
                n += 1
            }
            let dir = Workspace.reposRoot.appendingPathComponent(name, isDirectory: true)
            var l = GitLink(owner: repo.owner, repo: repo.name, branch: repo.defaultBranch)
            var files: [String: String] = [:]
            if let h = try await api.headCommit(repo.owner, repo.name, repo.defaultBranch) {
                let treeSha = try await api.treeOfCommit(repo.owner, repo.name, h)
                let items = try await api.tree(repo.owner, repo.name, treeSha)
                    .filter { GitHash.tracked($0.path) && $0.size <= GitHash.maxSize }
                let remote = Dictionary(items.map { ($0.path, $0.sha) }, uniquingKeysWith: { a, _ in a })
                files = try await fetch(Array(remote.keys), remote, l, api)
                for (p, t) in files {
                    if let r = remote[p] { l.base[p] = GitEntry(remote: r, local: GitHash.blob(t)) }
                }
                l.commit = h
            }
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (p, t) in files {
                let u = dir.appendingPathComponent(p)
                try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                Workspace.writeGitFile(t, to: u)
            }
            l.lastSync = Date()
            // the state is written in the new folder, then the folder is opened
            root = dir
            objects = [:]
            for t in files.values { saveObject(t) }
            save(l)
            root = nil
            ws.openRepoFolder(name)
            attach(ws)
            incoming = 0
            let binaries = files.values.filter(GitHash.isBinary).count
            info = "Cloned \(repo.fullName): \(files.count) file\(files.count == 1 ? "" : "s")"
                + (binaries > 0 ? " (\(binaries) not text: images, archives…)." : ".")
        } catch {
            self.error = error.localizedDescription
        }
    }

    // "Publish to GitHub": a new repository with every file of this folder as the first commit
    func publish(_ ws: Workspace, name: String, isPrivate: Bool) async {
        guard let api = GitAccount.shared.api else { error = "Sign in to GitHub first."; return }
        guard busy == nil else { return }
        let clean = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        guard !clean.isEmpty else { error = "Please enter a name for the repository."; return }
        busy = "Publishing…"
        error = nil
        do {
            let repo = try await api.createRepo(name: clean, isPrivate: isPrivate)
            // GitHub writes the README of the new repository in the background: wait for it
            for _ in 0..<6 {
                if try await api.headCommit(repo.owner, repo.name, repo.defaultBranch) != nil { break }
                try await Task.sleep(nanoseconds: 700_000_000)
            }
            ws.flush(sync: true)
            var files: [String: String?] = [:]
            let folder = ws.rootURL
            let all = await ws.filesForGit()
            guard ws.rootURL == folder else {
                throw GitHubError(status: 0, message: "Another folder was opened: \(repo.fullName) was created, but it's still empty.")
            }
            for (p, t) in all where GitHash.tracked(p) {
                let n = GitHash.normalize(t)
                saveObject(n)
                files.updateValue(n, forKey: p)
            }
            var l = GitLink(owner: repo.owner, repo: repo.name, branch: repo.defaultBranch)
            if !files.isEmpty {
                l.pending = [PendingCommit(message: "First commit from Idle Pro", date: Date(), files: files)]
            }
            save(l)
            busy = nil
            await sync(ws, preferLocal: true)
            if error == nil { info = "Published to \(repo.fullName)." }
        } catch {
            busy = nil
            self.error = error.localizedDescription
        }
    }

    // The folder stays, it's just no longer connected to GitHub
    func disconnect() {
        if let d = gitDir { try? FileManager.default.removeItem(at: d) }
        objects = [:]
        changes = []
        incoming = nil
        setLink(nil)
    }

    // MARK: Gist

    func shareGist(name: String, content: String) async -> String? {
        guard let api = GitAccount.shared.api else { error = "Sign in to GitHub first."; return nil }
        busy = "Creating the Gist…"
        defer { busy = nil }
        do {
            return try await api.createGist(name: name, content: content, isPublic: false)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}

// MARK: - Staging, stash, branches, merge, history, pull requests

extension GitStore {
    private func persist(_ l: GitLink) {
        link = l
        guard let dir = gitDir, let u = stateURL else { return }
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("objects"), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: u, options: .atomic) }
    }

    // MARK: Staging

    var stagedSet: Set<String> { Set(link?.staged ?? []) }
    var stagedChanges: [GitChange] { let s = stagedSet; return changes.filter { s.contains($0.path) } }
    var unstagedChanges: [GitChange] { let s = stagedSet; return changes.filter { !s.contains($0.path) } }

    func stage(_ paths: [String]) {
        guard var l = link else { return }
        l.staged = Array(Set(l.staged ?? []).union(paths)).sorted()
        persist(l)
    }

    func unstage(_ paths: [String]) {
        guard var l = link else { return }
        let remove = Set(paths)
        l.staged = (l.staged ?? []).filter { !remove.contains($0) }
        persist(l)
    }

    // MARK: Stash

    var stashes: [GitStash] { link?.stashes ?? [] }

    func stash(_ ws: Workspace, includeUntracked: Bool, name: String = "") {
        guard var l = link else { return }
        let list = changes.filter { includeUntracked || $0.kind != .added }
        guard !list.isEmpty else { info = "No local changes to save."; return }
        ws.flush(sync: true)
        let files = ws.filesForGit(only: list.map(\.path))
        var saved: [String: String?] = [:]
        var restore: [String: String] = [:]
        var remove: [String] = []
        for c in list {
            switch c.kind {
            case .modified:
                guard let old = headText(c.path), let now = files[c.path] else { continue }
                saved.updateValue(GitHash.normalize(now), forKey: c.path)
                restore[c.path] = old
            case .deleted:
                guard let old = headText(c.path) else { continue }
                saved.updateValue(nil, forKey: c.path)
                restore[c.path] = old
            case .added:
                guard let now = files[c.path] else { continue }
                saved.updateValue(GitHash.normalize(now), forKey: c.path)
                remove.append(c.path)
            }
        }
        guard !saved.isEmpty else { error = "The previous versions of these files aren't on this iPad."; return }
        // like git: "On main: the name", or the commit it starts from
        let title = name.isEmpty ? "WIP on \(l.branch): " + (l.pending.last?.message ?? String(l.commit.prefix(7))) : "On \(l.branch): " + name
        var base: [String: String] = [:]
        for p in saved.keys { if let e = headCache[p] { base[p] = e.local } }
        l.stashes = [GitStash(message: title, date: Date(), branch: l.branch, files: saved, base: base)] + (l.stashes ?? [])
        l.staged = nil
        persist(l)
        if !restore.isEmpty { ws.applyPythonWrites(restore) }
        for p in remove { ws.delete(p) }
        refreshStatus(ws)
        info = "Saved working directory state \"\(title)\"."
    }

    func applyStash(_ index: Int, pop: Bool, _ ws: Workspace) {
        Task { await applyStashNow(index, pop: pop, ws) }
    }

    // Like git, it doesn't write over local changes. A file that changed in a commit after the stash stays as it is, and
    // the one of the stash is put next to it: "name (stash).py" (and the stash stays in the list)
    func applyStashNow(_ index: Int, pop: Bool, _ ws: Workspace) async {
        guard let asked = link?.stashes, asked.indices.contains(index) else { error = "There is no stash \(index)."; return }
        let s = asked[index]
        ws.flush(sync: true)
        await freshen(ws)
        guard var l = link, let list = l.stashes, let index = list.firstIndex(where: { $0.id == s.id }) else { return }
        let changed = Set(changes.map(\.path))
        let blocked = s.files.keys.filter { changed.contains($0) }.sorted()
        if !blocked.isEmpty {
            error = "Your local changes to " + blocked.map(Workspace.displayName).joined(separator: ", ")
                + " would be overwritten by the stash. Commit your changes or stash them first."
            return
        }
        var writes: [String: String] = [:]
        var apart: [String] = []
        var beside: [String] = []
        for (p, t) in s.files {
            let now = headCache[p]?.local
            let moved = s.base != nil && now != s.base?[p] && now != t.map(GitHash.blob)
            if moved { apart.append(p) }
            if let t = t {
                let to = moved ? GitStore.freeName(p, "stash", ws, writes) : p
                if moved { beside.append(to) }
                writes[to] = t
            } else if !moved {
                ws.delete(p)
            }
        }
        if !writes.isEmpty { ws.applyPythonWrites(writes) }
        if !apart.isEmpty {
            refreshStatus(ws)
            let names = apart.sorted().map(Workspace.displayName).joined(separator: ", ")
            let copies = beside.sorted().map(Workspace.displayName).joined(separator: ", ")
            let where_ = copies.isEmpty ? "" : ", the one of the stash is in \(copies)"
            info = "Changed after the stash: \(names). The new version stays\(where_). The stash is still in the list."
            return
        }
        if pop {
            l.stashes?.remove(at: index)
            persist(l)
        }
        refreshStatus(ws)
        info = pop ? "Popped \"\(s.message)\"." : "Applied \"\(s.message)\"."
    }

    func dropStash(_ index: Int) {
        guard var l = link, let list = l.stashes, list.indices.contains(index) else { return }
        l.stashes?.remove(at: index)
        persist(l)
        info = "Dropped \"\(list[index].message)\"."
    }

    // MARK: Branches

    func loadBranches() async {
        guard let l = link, let api = GitAccount.shared.api else { return }
        do {
            let b = try await api.branches(l.owner, l.repo)
            branches = b.sorted { x, y in
                if x.name == l.branch { return true }
                if y.name == l.branch { return false }
                return x.name.localizedStandardCompare(y.name) == .orderedAscending
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    static func cleanBranchName(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
            .filter { !"~^:?*[\\".contains($0) }
    }

    // "Create Branch…": a new branch at the current commit; the commits not synced yet go there with Sync
    func createBranch(_ raw: String, _ ws: Workspace) async {
        guard var l = link, let api = GitAccount.shared.api, busy == nil else { return }
        let name = GitStore.cleanBranchName(raw)
        guard !name.isEmpty else { error = "Please provide a branch name."; return }
        guard !l.commit.isEmpty else { error = "Sync once before creating a branch."; return }
        busy = "Creating branch \(name)…"
        error = nil
        defer { busy = nil }
        do {
            try await api.createBranch(l.owner, l.repo, name: name, at: l.commit)
            l.branch = name
            save(l)
            incoming = 0
            history = []
            info = "Switched to a new branch '\(name)'."
        } catch {
            self.error = error.localizedDescription
        }
    }

    // "Checkout to…": the files of the folder become those of the other branch.
    // Like git, it refuses when local changes would be overwritten.
    func checkout(_ name: String, _ ws: Workspace) async {
        guard var l = link, name != l.branch, busy == nil else { return }
        guard let api = GitAccount.shared.api else { error = "Sign in to GitHub first."; return }
        guard l.pending.isEmpty else {
            error = "You have \(l.pending.count) commit\(l.pending.count == 1 ? "" : "s") not synced on '\(l.branch)': sync (or undo) before switching branch."
            return
        }
        busy = "Checking out \(name)…"
        error = nil
        defer { busy = nil }
        ws.flush(sync: true)
        do {
            guard let head = try await api.headCommit(l.owner, l.repo, name) else {
                throw GitHubError(status: 0, message: "The branch '\(name)' isn't on GitHub.")
            }
            let treeSha = try await api.treeOfCommit(l.owner, l.repo, head)
            let items = try await api.tree(l.owner, l.repo, treeSha)
                .filter { GitHash.tracked($0.path) && $0.size <= GitHash.maxSize }
            let remote = Dictionary(items.map { ($0.path, $0.sha) }, uniquingKeysWith: { a, _ in a })
            let differ = Set(remote.keys).union(l.base.keys).filter { l.base[$0]?.remote != remote[$0] }
            // the changes of this moment, and again when the files have arrived (something can be typed in the meantime)
            func overwrites() async -> Bool {
                ws.flush(sync: true)
                await freshen(ws)
                let changed = Set(changes.map(\.path))
                let blocked = differ.filter { changed.contains($0) }.sorted()
                if blocked.isEmpty { return false }
                let names = blocked.map(Workspace.displayName).joined(separator: ", ")
                error = "Your local changes to \(names) would be overwritten by checkout. Commit your changes or stash them before you switch branches."
                return true
            }
            if await overwrites() { return }
            let texts = try await fetch(Array(differ.filter { remote[$0] != nil }), remote, l, api)
            if await overwrites() { return }
            // a file that didn't arrive: nothing is touched
            if let p = differ.first(where: { remote[$0] != nil && texts[$0] == nil }) {
                throw GitHubError(status: 0, message: "Couldn't download \(Workspace.displayName(p)): the branch wasn't changed. Try again.")
            }
            var writes: [String: String] = [:]
            var nb = l.base
            for p in differ {
                if let r = remote[p] {
                    guard let t = texts[p] else { nb[p] = nil; continue }
                    saveObject(t)
                    writes[p] = t
                    nb[p] = GitEntry(remote: r, local: GitHash.blob(t))
                } else {
                    nb[p] = nil
                    ws.delete(p)
                }
            }
            if !writes.isEmpty { ws.applyPythonWrites(writes) }
            l.base = nb
            l.branch = name
            l.commit = head
            l.lastSync = Date()
            l.staged = nil
            save(l)
            incoming = 0
            history = []
            refreshStatus(ws)
            info = "Switched to branch '\(name)'."
        } catch {
            self.error = error.localizedDescription
        }
    }

    func deleteBranch(_ name: String) async {
        guard let l = link, name != l.branch, let api = GitAccount.shared.api, busy == nil else { return }
        busy = "Deleting branch \(name)…"
        defer { busy = nil }
        do {
            try await api.deleteBranch(l.owner, l.repo, name: name)
            branches.removeAll { $0.name == name }
            info = "Deleted branch \(name)."
        } catch {
            self.error = error.localizedDescription
        }
    }

    // "Merge Branch…": GitHub merges the other branch into this one, then Sync downloads the result
    func merge(_ other: String, _ ws: Workspace) async {
        guard let l0 = link, other != l0.branch, let api = GitAccount.shared.api, busy == nil else { return }
        if !l0.pending.isEmpty {
            await sync(ws)
            if error != nil { return }
        }
        guard let l = link else { return }
        busy = "Merging \(other) into \(l.branch)…"
        error = nil
        do {
            let sha = try await api.merge(l.owner, l.repo, base: l.branch, head: other,
                                          message: "Merge branch '\(other)' into \(l.branch)")
            busy = nil
            guard sha != nil else { info = "Already up to date."; return }
            await sync(ws)
            if error == nil { info = "Merged '\(other)' into '\(l.branch)'." }
            history = []
        } catch let e as GitHubError where e.status == 409 {
            busy = nil
            error = "Merge conflict: '\(other)' and '\(l.branch)' change the same lines. Resolve it with a Pull Request on GitHub, or make the two versions agree and merge again."
        } catch {
            busy = nil
            self.error = error.localizedDescription
        }
    }

    // MARK: Pull, Push

    func pull(_ ws: Workspace) async {
        await sync(ws, send: false)
    }

    func push(_ ws: Workspace) async {
        guard let l = link, let api = GitAccount.shared.api, busy == nil else { return }
        guard !l.pending.isEmpty else { info = "Everything up-to-date."; return }
        do {
            if let rh = try await api.headCommit(l.owner, l.repo, l.branch), !l.commit.isEmpty, rh != l.commit {
                error = "Updates were rejected because the remote contains work that you don't have locally: Pull first (or use Sync)."
                return
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        await sync(ws)
    }

    // MARK: History (GRAPH)

    func loadHistory() async {
        guard let l = link, !l.commit.isEmpty, let api = GitAccount.shared.api else { history = []; return }
        historyLoading = true
        defer { historyLoading = false }
        do {
            history = try await api.commits(l.owner, l.repo, branch: l.branch)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func files(of sha: String) async -> [GitHubCommitFile] {
        if let f = commitFileCache[sha] { return f }
        guard let l = link, let api = GitAccount.shared.api else { return [] }
        do {
            let f = try await api.commitFiles(l.owner, l.repo, sha: sha)
            commitFileCache[sha] = f
            return f
        } catch {
            self.error = error.localizedDescription
            return []
        }
    }

    // MARK: Pull Request (from this branch to the default one)

    func defaultBranch() async -> String? {
        guard let l = link, let api = GitAccount.shared.api else { return nil }
        return try? await api.repo(l.owner, l.repo).defaultBranch
    }

    func createPullRequest(title: String, body: String, _ ws: Workspace) async -> String? {
        guard let l0 = link, let api = GitAccount.shared.api, busy == nil else { return nil }
        do {
            let base = try await api.repo(l0.owner, l0.repo).defaultBranch
            guard base != l0.branch else {
                error = "You're on '\(base)', the default branch: create a branch for your changes, then open the Pull Request from it."
                return nil
            }
            if !l0.pending.isEmpty {
                await sync(ws)
                if error != nil { return nil }
            }
            guard let l = link else { return nil }
            busy = "Creating the Pull Request…"
            defer { busy = nil }
            let pr = try await api.createPull(l.owner, l.repo, title: title, head: l.branch, base: base, body: body)
            info = "Pull Request #\(pr.number) created: \(l.branch) → \(base)."
            return pr.url
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}

// MARK: - The marks of the editor margin: what changed since the last commit, line by line

enum GitMarks {
    // 1 added, 2 modified, 3 lines deleted above this one, 4 lines deleted after the last line
    static func compute(base: String, text: String) -> [Int: UInt8] {
        let a = base.components(separatedBy: "\n")
        let b = text.components(separatedBy: "\n")
        // the lines equal at the start and at the end are skipped: only the middle is compared
        var pre = 0
        while pre < a.count && pre < b.count && a[pre] == b[pre] { pre += 1 }
        var suf = 0
        while suf < a.count - pre && suf < b.count - pre && a[a.count - 1 - suf] == b[b.count - 1 - suf] { suf += 1 }
        let am = Array(a[pre..<(a.count - suf)])
        let bm = Array(b[pre..<(b.count - suf)])
        var out: [Int: UInt8] = [:]
        if am.isEmpty && bm.isEmpty { return out }
        if am.count * bm.count > 1_500_000 {
            for k in 0..<bm.count { out[pre + k + 1] = 2 }
            return out
        }
        let d = LineDiff.diff(am, bm)
        let lastLine = b.count
        var i = 0
        while i < d.count {
            if d[i].kind == .same { i += 1; continue }
            var removed = 0
            var added: [Int] = []
            while i < d.count && d[i].kind != .same {
                if d[i].kind == .removed {
                    removed += 1
                } else if let n = d[i].new {
                    added.append(pre + n)
                }
                i += 1
            }
            if added.isEmpty {
                // only deleted lines: the mark goes on the line after them
                var next = pre + bm.count + 1
                if i < d.count, let n = d[i].new { next = pre + n }
                if next <= lastLine {
                    if out[next] == nil { out[next] = 3 }
                } else if out[lastLine] == nil {
                    out[lastLine] = 4
                }
            } else {
                for (k, n) in added.enumerated() { out[n] = k < removed ? 2 : 1 }
            }
        }
        return out
    }
}
