import SwiftUI
import Security
import CryptoKit

// MARK: - GitHub: account, token and REST API
// Idle talks to GitHub with its REST API (no git inside the app): it reads the tree of a branch,
// downloads the files, and creates commits with the Git Data API. Enough to keep a folder of exercises
// in sync between the iPad and the VS Code of a computer.

// The token is kept in the Keychain of the iPad, never in the settings or in the synced files
enum Keychain {
    private static let service = "idle.github"

    static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func write(_ value: String, _ account: String) {
        delete(account)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                                kSecValueData as String: Data(value.utf8)]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}

struct GitHubError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }

    static func readable(_ status: Int, _ msg: String) -> GitHubError {
        switch status {
        case 401: return GitHubError(status: status, message: "GitHub didn't accept the token: it may have expired. Sign in again.")
        case 403 where msg.lowercased().contains("rate limit"):
            return GitHubError(status: status, message: "Too many requests to GitHub: try again in a few minutes.")
        case 403, 404:
            return GitHubError(status: status, message: "GitHub: \(msg). Check that the token can access this repository (scope \"repo\").")
        default: return GitHubError(status: status, message: "GitHub: \(msg)")
        }
    }
}

struct GitHubRepo: Identifiable, Hashable {
    let id: Int
    let owner: String
    let name: String
    let isPrivate: Bool
    let defaultBranch: String
    let description: String
    let updated: String
    var fullName: String { owner + "/" + name }
}

struct GitHubBranch: Identifiable, Hashable {
    let name: String
    let sha: String
    let isProtected: Bool
    var id: String { name }
}

struct GitHubCommitInfo: Identifiable, Hashable {
    let id: String                 // sha
    let message: String
    let author: String
    let date: Date?
    let parents: [String]
    var short: String { String(id.prefix(7)) }
    var title: String { message.components(separatedBy: "\n").first ?? message }
}

struct GitHubCommitFile: Identifiable, Hashable {
    let path: String
    let status: String             // added, removed, modified, renamed…
    let additions: Int
    let deletions: Int
    let patch: String?
    var id: String { path }
    var letter: String {
        switch status {
        case "added": return "A"
        case "removed": return "D"
        case "renamed": return "R"
        default: return "M"
        }
    }
}

struct GitTreeItem {
    let path: String
    let sha: String
    let size: Int
}

struct GitHubAPI {
    let token: String

    private static let base = "https://api.github.com"

    func request(_ method: String, _ path: String, body: Any? = nil) async throws -> Any {
        // the parts of the path are already percent-encoded (seg), the query is written by hand
        guard let url = URL(string: GitHubAPI.base + path) else {
            throw GitHubError(status: 0, message: "Invalid address: \(path)")
        }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 30
        // always asked again: GitHub lets an answer be kept for 60 seconds, and after a push the branch seemed to be
        // still where it was (a checkout brought back the old files, a Sync said that someone had pushed)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        r.setValue("IdlePro-iPad", forHTTPHeaderField: "User-Agent")
        if let b = body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: b)
        }
        let (data, resp) = try await URLSession.shared.data(for: r)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = data.isEmpty ? [String: Any]() : (try? JSONSerialization.jsonObject(with: data)) ?? [String: Any]()
        guard (200..<300).contains(status) else {
            let msg = (json as? [String: Any])?["message"] as? String ?? "error \(status)"
            throw GitHubError.readable(status, msg)
        }
        return json
    }

    func repoPath(_ owner: String, _ repo: String) -> String {
        "/repos/\(GitHubAPI.seg(owner))/\(GitHubAPI.seg(repo))"
    }

    static func seg(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? s
    }

    // MARK: Account and repositories

    func user() async throws -> (login: String, name: String, avatar: String) {
        let j = try await request("GET", "/user") as? [String: Any] ?? [:]
        return (j["login"] as? String ?? "", j["name"] as? String ?? "", j["avatar_url"] as? String ?? "")
    }

    func repos() async throws -> [GitHubRepo] {
        let a = try await request("GET", "/user/repos?per_page=100&sort=updated&affiliation=owner,collaborator,organization_member") as? [[String: Any]] ?? []
        return a.map(GitHubAPI.repo)
    }

    func repo(_ owner: String, _ name: String) async throws -> GitHubRepo {
        GitHubAPI.repo(try await request("GET", repoPath(owner, name)) as? [String: Any] ?? [:])
    }

    func createRepo(name: String, isPrivate: Bool) async throws -> GitHubRepo {
        let body: [String: Any] = ["name": name, "private": isPrivate, "auto_init": true,
                                   "description": "Created with Idle Pro on iPad"]
        return GitHubAPI.repo(try await request("POST", "/user/repos", body: body) as? [String: Any] ?? [:])
    }

    private static func repo(_ j: [String: Any]) -> GitHubRepo {
        let owner = (j["owner"] as? [String: Any])?["login"] as? String ?? ""
        return GitHubRepo(id: j["id"] as? Int ?? 0, owner: owner, name: j["name"] as? String ?? "",
                          isPrivate: j["private"] as? Bool ?? false,
                          defaultBranch: j["default_branch"] as? String ?? "main",
                          description: j["description"] as? String ?? "",
                          updated: j["pushed_at"] as? String ?? "")
    }

    // MARK: Git data

    // The commit at the top of a branch; nil if the repository is still empty
    func headCommit(_ owner: String, _ repo: String, _ branch: String) async throws -> String? {
        do {
            let j = try await request("GET", repoPath(owner, repo) + "/git/ref/heads/" + GitHubAPI.seg(branch)) as? [String: Any]
            return (j?["object"] as? [String: Any])?["sha"] as? String
        } catch let e as GitHubError where e.status == 404 || e.status == 409 {
            return nil
        }
    }

    func treeOfCommit(_ owner: String, _ repo: String, _ commit: String) async throws -> String {
        let j = try await request("GET", repoPath(owner, repo) + "/git/commits/" + commit) as? [String: Any]
        return (j?["tree"] as? [String: Any])?["sha"] as? String ?? ""
    }

    // Every file of a tree (with its subfolders)
    func tree(_ owner: String, _ repo: String, _ sha: String) async throws -> [GitTreeItem] {
        let j = try await request("GET", repoPath(owner, repo) + "/git/trees/" + sha + "?recursive=1") as? [String: Any]
        let items = j?["tree"] as? [[String: Any]] ?? []
        return items.compactMap { i in
            guard i["type"] as? String == "blob", let p = i["path"] as? String, let s = i["sha"] as? String else { return nil }
            return GitTreeItem(path: p, sha: s, size: i["size"] as? Int ?? 0)
        }
    }

    // A file: its text, or a marker with its bytes (GitHash) when it isn't a text file in UTF-8
    func blob(_ owner: String, _ repo: String, _ sha: String, path: String) async throws -> String? {
        let j = try await request("GET", repoPath(owner, repo) + "/git/blobs/" + sha) as? [String: Any]
        guard let b64 = j?["content"] as? String,
              let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { return nil }
        return GitHash.content(d, path: path)
    }

    // A binary file sent to GitHub first (a tree takes only text inline): its id for the tree
    func createBlob(_ owner: String, _ repo: String, _ data: Data) async throws -> String {
        let j = try await request("POST", repoPath(owner, repo) + "/git/blobs",
                                  body: ["content": data.base64EncodedString(), "encoding": "base64"]) as? [String: Any]
        guard let sha = j?["sha"] as? String else { throw GitHubError(status: 0, message: "GitHub didn't accept a file.") }
        return sha
    }

    // A new tree: base + the files changed (content nil = deleted)
    func createTree(_ owner: String, _ repo: String, base: String?, files: [String: String?]) async throws -> String {
        var entries: [[String: Any]] = []
        for (path, content) in files.sorted(by: { $0.key < $1.key }) {
            if let c = content, let d = GitHash.bytes(c) {
                let sha = try await createBlob(owner, repo, d)
                entries.append(["path": path, "mode": "100644", "type": "blob", "sha": sha])
            } else if let c = content {
                entries.append(["path": path, "mode": "100644", "type": "blob", "content": c])
            } else {
                entries.append(["path": path, "mode": "100644", "type": "blob", "sha": NSNull()])
            }
        }
        var body: [String: Any] = ["tree": entries]
        if let b = base { body["base_tree"] = b }
        let j = try await request("POST", repoPath(owner, repo) + "/git/trees", body: body) as? [String: Any]
        return j?["sha"] as? String ?? ""
    }

    func createCommit(_ owner: String, _ repo: String, message: String, tree: String,
                      parents: [String], date: Date) async throws -> String {
        let iso = ISO8601DateFormatter().string(from: date)
        var body: [String: Any] = ["message": message, "tree": tree, "parents": parents]
        if let a = GitAccount.shared.author {
            body["author"] = ["name": a.name, "email": a.email, "date": iso]
        }
        let j = try await request("POST", repoPath(owner, repo) + "/git/commits", body: body) as? [String: Any]
        return j?["sha"] as? String ?? ""
    }

    // Moves the branch to the new commit (fails if someone else pushed in the meantime)
    func moveBranch(_ owner: String, _ repo: String, _ branch: String, to sha: String) async throws {
        _ = try await request("PATCH", repoPath(owner, repo) + "/git/refs/heads/" + GitHubAPI.seg(branch),
                              body: ["sha": sha, "force": false])
    }

    // The first file of an empty repository (the Git Data API doesn't work until there is a commit)
    func putFirstFile(_ owner: String, _ repo: String, _ branch: String, path: String, content: String) async throws {
        let p = path.split(separator: "/").map { GitHubAPI.seg(String($0)) }.joined(separator: "/")
        let body: [String: Any] = ["message": "Initial commit", "branch": branch,
                                   "content": Data(content.utf8).base64EncodedString()]
        _ = try await request("PUT", repoPath(owner, repo) + "/contents/" + p, body: body)
    }

    // How many commits "head" has that "base" doesn't (the ↓ of the status bar)
    func aheadBy(_ owner: String, _ repo: String, base: String, head: String) async throws -> Int {
        let j = try await request("GET", repoPath(owner, repo) + "/compare/" + base + "..." + head) as? [String: Any]
        return j?["ahead_by"] as? Int ?? 0
    }
    
    // MARK: Branches, history, merge, pull requests

    func branches(_ owner: String, _ repo: String) async throws -> [GitHubBranch] {
        let a = try await request("GET", repoPath(owner, repo) + "/branches?per_page=100") as? [[String: Any]] ?? []
        return a.compactMap { b in
            guard let n = b["name"] as? String else { return nil }
            return GitHubBranch(name: n, sha: (b["commit"] as? [String: Any])?["sha"] as? String ?? "",
                                isProtected: b["protected"] as? Bool ?? false)
        }
    }

    func createBranch(_ owner: String, _ repo: String, name: String, at sha: String) async throws {
        _ = try await request("POST", repoPath(owner, repo) + "/git/refs", body: ["ref": "refs/heads/" + name, "sha": sha])
    }

    func deleteBranch(_ owner: String, _ repo: String, name: String) async throws {
        _ = try await request("DELETE", repoPath(owner, repo) + "/git/refs/heads/" + GitHubAPI.seg(name))
    }

    // Merges head into base on GitHub: the new commit, or nil if there was nothing to merge
    func merge(_ owner: String, _ repo: String, base: String, head: String, message: String) async throws -> String? {
        let j = try await request("POST", repoPath(owner, repo) + "/merges",
                                  body: ["base": base, "head": head, "commit_message": message]) as? [String: Any]
        return j?["sha"] as? String
    }

    // The last commits of a branch (newest first)
    func commits(_ owner: String, _ repo: String, branch: String, count: Int = 40) async throws -> [GitHubCommitInfo] {
        let q = "/commits?per_page=\(count)&sha=" + GitHubAPI.seg(branch)
        let a = try await request("GET", repoPath(owner, repo) + q) as? [[String: Any]] ?? []
        let iso = ISO8601DateFormatter()
        return a.compactMap { c in
            guard let sha = c["sha"] as? String else { return nil }
            let info = c["commit"] as? [String: Any] ?? [:]
            let author = info["author"] as? [String: Any] ?? [:]
            let login = (c["author"] as? [String: Any])?["login"] as? String
            let parents = (c["parents"] as? [[String: Any]] ?? []).compactMap { $0["sha"] as? String }
            return GitHubCommitInfo(id: sha, message: info["message"] as? String ?? "",
                                    author: author["name"] as? String ?? login ?? "",
                                    date: (author["date"] as? String).flatMap { iso.date(from: $0) },
                                    parents: parents)
        }
    }

    // The files changed by a commit, with their patch (unified diff)
    func commitFiles(_ owner: String, _ repo: String, sha: String) async throws -> [GitHubCommitFile] {
        let j = try await request("GET", repoPath(owner, repo) + "/commits/" + sha) as? [String: Any]
        return (j?["files"] as? [[String: Any]] ?? []).compactMap { f in
            guard let p = f["filename"] as? String else { return nil }
            return GitHubCommitFile(path: p, status: f["status"] as? String ?? "modified",
                                    additions: f["additions"] as? Int ?? 0, deletions: f["deletions"] as? Int ?? 0,
                                    patch: f["patch"] as? String)
        }
    }

    func createPull(_ owner: String, _ repo: String, title: String, head: String, base: String,
                    body: String) async throws -> (number: Int, url: String) {
        let j = try await request("POST", repoPath(owner, repo) + "/pulls",
                                  body: ["title": title, "head": head, "base": base, "body": body]) as? [String: Any]
        return (j?["number"] as? Int ?? 0, j?["html_url"] as? String ?? "")
    }

    // MARK: Gists

    func createGist(name: String, content: String, isPublic: Bool) async throws -> String {
        let body: [String: Any] = ["description": "\(name) — shared from Idle Pro",
                                   "public": isPublic,
                                   "files": [name: ["content": content]]]
        let j = try await request("POST", "/gists", body: body) as? [String: Any]
        return j?["html_url"] as? String ?? ""
    }
}

// MARK: - The GitHub account (one for the app, shared by every window)

final class GitAccount: ObservableObject {
    static let shared = GitAccount()

    @Published private(set) var login: String = UserDefaults.standard.string(forKey: "gh.login") ?? ""
    @Published private(set) var displayName: String = UserDefaults.standard.string(forKey: "gh.name") ?? ""
    @Published private(set) var avatarURL: String = UserDefaults.standard.string(forKey: "gh.avatar") ?? ""
    @Published var signingIn = false
    @Published var error: String?

    var token: String? { Keychain.read("token") }
    var isSignedIn: Bool { token != nil && !login.isEmpty }
    var api: GitHubAPI? { token.map { GitHubAPI(token: $0) } }

    // The author of the commits made on the iPad (the noreply address GitHub gives every account)
    var author: (name: String, email: String)? {
        guard !login.isEmpty else { return nil }
        return (displayName.isEmpty ? login : displayName, "\(login)@users.noreply.github.com")
    }

    // Where to create a token: classic token with the "repo" and "gist" scopes, already filled in
    static let tokenPage = URL(string: "https://github.com/settings/tokens/new?scopes=repo,gist&description=Idle%20Pro%20(iPad)")!

    @MainActor
    func signIn(token raw: String) async -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { error = "Paste a token first."; return false }
        signingIn = true
        error = nil
        defer { signingIn = false }
        do {
            let u = try await GitHubAPI(token: t).user()
            Keychain.write(t, "token")
            login = u.login
            displayName = u.name
            avatarURL = u.avatar
            let d = UserDefaults.standard
            d.set(u.login, forKey: "gh.login")
            d.set(u.name, forKey: "gh.name")
            d.set(u.avatar, forKey: "gh.avatar")
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func signOut() {
        Keychain.delete("token")
        login = ""
        displayName = ""
        avatarURL = ""
        for k in ["gh.login", "gh.name", "gh.avatar"] { UserDefaults.standard.removeObject(forKey: k) }
    }
}

// MARK: - Git objects

enum GitHash {
    // Files that aren't text (images, PDFs, zips, fonts…) travel in the same [path: String] maps as the
    // text files, as a "marker": binPrefix + base64 of the bytes. shaPrefix + id is used only by the status of
    // Source Control (the id of a big binary is kept in a cache instead of reading it at every check).
    static let binPrefix = "\u{0}idle-bin:"
    static let shaPrefix = "\u{0}idle-sha:"

    static func isMarker(_ s: String) -> Bool { s.hasPrefix("\u{0}idle-") }
    static func isBinary(_ s: String) -> Bool { s.hasPrefix(binPrefix) }
    static func marker(_ d: Data) -> String { binPrefix + d.base64EncodedString() }
    static func bytes(_ s: String) -> Data? {
        guard isBinary(s) else { return nil }
        return Data(base64Encoded: String(s.dropFirst(binPrefix.count)))
    }
    // the content of a file of GitHub or of the folder: text if it's a text file in UTF-8, otherwise a marker
    static func content(_ d: Data, path: String) -> String {
        if Workspace.isText(path), !d.contains(0), let t = String(data: d, encoding: .utf8) { return t }
        return marker(d)
    }

    // The id git gives a file: SHA-1 of "blob <bytes>\0<content>" (same as GitHub's sha of the blob)
    static func blob(_ text: String) -> String {
        if text.hasPrefix(shaPrefix) { return String(text.dropFirst(shaPrefix.count)) }
        return blob(data: bytes(text) ?? Data(text.utf8))
    }

    static func blob(data body: Data) -> String {
        var d = Data("blob \(body.count)".utf8)
        d.append(0)
        d.append(body)
        return Insecure.SHA1.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    // Files written on Windows have \r\n: on the iPad they are kept with \n only (never the binary ones)
    static func normalize(_ text: String) -> String {
        guard !isMarker(text) else { return text }
        return text.contains("\r") ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
    }

    // The biggest file Source Control sends or downloads (GitHub's Git Data API takes up to 100 MB)
    static let maxSize = 25_000_000

    // The files Source Control syncs: every file of the folder (text, images, zips… and the dotfiles like
    // .gitignore), except the hidden folders of the Explorer (.git, .idle-git, __pycache__, node_modules…)
    // and what is too deep. Before build-55 only text files without a "." at the start were synced.
    static func tracked(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count <= 8 else { return false }
        return !parts.contains { Workspace.hiddenItems.contains(String($0)) }
    }
}
