import SwiftUI
import CryptoKit

// MARK: - Remote - SSH (like the extension of VS Code)
// Connect to a computer with SSH, open one of its folders, edit, run and use its terminal.
// The folder is copied on the iPad (text files) and every change is sent back with SFTP; programs and
// terminal commands run on the remote computer, so any language installed there works (C, Java, Go…).

enum RemoteFileOp {
    case write(String, String)
    case mkdir(String)
    case delete(String)
    case deleteFolder(String)
    case rename(String, String)
}

struct RemoteHost: Codable, Identifiable, Hashable {
    var id = UUID()
    var user: String
    var host: String
    var port: Int = 22
    var folder: String = ""                 // the last folder opened on it

    var label: String { "\(user)@\(host)" + (port == 22 ? "" : ":\(port)") }
    var hostID: String { "\(host):\(port)" }

    // "user@host", "user@host:2222", "ssh user@host -p 2222"
    static func parse(_ s: String) -> RemoteHost? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("ssh ") { t = String(t.dropFirst(4)) }
        let parts = t.split(separator: " ").map(String.init)
        var port = 22
        var target = ""
        var i = 0
        while i < parts.count {
            if parts[i] == "-p", i + 1 < parts.count {
                port = Int(parts[i + 1]) ?? 22
                i += 2
            } else {
                target = parts[i]
                i += 1
            }
        }
        guard let at = target.firstIndex(of: "@") else { return nil }
        let user = String(target[..<at])
        var host = String(target[target.index(after: at)...])
        if let colon = host.lastIndex(of: ":"), let p = Int(host[host.index(after: colon)...]) {
            port = p
            host = String(host[..<colon])
        }
        guard !user.isEmpty, !host.isEmpty, (1...65535).contains(port) else { return nil }
        return RemoteHost(user: user, host: host, port: port)
    }
}

// The key of this iPad (ed25519, kept in the Keychain)
enum RemoteKeys {
    private static let account = "ssh.ed25519.v1"

    static func privateKey() -> Curve25519.Signing.PrivateKey {
        if let s = Keychain.read(account), let d = Data(base64Encoded: s),
           let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) {
            return k
        }
        let k = Curve25519.Signing.PrivateKey()
        Keychain.write(k.rawRepresentation.base64EncodedString(), account)
        return k
    }

    // the line for ~/.ssh/authorized_keys
    static var publicKeyLine: String {
        var w = SSHWriter()
        w.string("ssh-ed25519")
        w.string([UInt8](privateKey().publicKey.rawRepresentation))
        return "ssh-ed25519 " + Data(w.bytes).base64EncodedString() + " idle-pro@ipad"
    }

    static var installCommand: String {
        "mkdir -p ~/.ssh && chmod 700 ~/.ssh && echo '\(publicKeyLine)' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
    }
}

// A question while connecting: the fingerprint of a new host, or the password
final class RemoteQuestion: Identifiable {
    enum Kind { case hostKey, password }
    let id = UUID()
    let kind: Kind
    let title: String
    let message: String
    private let answer: (String?) -> Void
    private let once = OnceFlag()

    init(kind: Kind, title: String, message: String, answer: @escaping (String?) -> Void) {
        self.kind = kind
        self.title = title
        self.message = message
        self.answer = answer
    }

    func reply(_ a: String?) { if once.take() { answer(a) } }
}

// The output of a remote command → terminal lines (colors and cursor codes removed)
final class RemoteOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [UInt8] = []
    private var flushWork: DispatchWorkItem?
    private var waiter: CheckedContinuation<Int?, Never>?
    private var exitCode: Int?
    private var done = false
    let emit: @Sendable (String, Bool) -> Void

    init(emit: @escaping @Sendable (String, Bool) -> Void) { self.emit = emit }

    private static let ansi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)|\u{1B}[()][A-Z0-9]|\u{1B}[=>]|\r")

    static func clean(_ s: String) -> String {
        let r = NSRange(s.startIndex..., in: s)
        return ansi.stringByReplacingMatches(in: s, range: r, withTemplate: "")
    }

    func reset() {
        lock.lock()
        pending = []
        exitCode = nil
        done = false
        waiter = nil
        lock.unlock()
    }

    func handle(_ e: SSHChannelEvent) {
        switch e {
        case .stdout(let d): add(d, err: false)
        case .stderr(let d): add(d, err: true)
        case .exit(let c):
            lock.lock(); exitCode = c; lock.unlock()
        case .eof:
            break
        case .closed:
            flush()
            lock.lock()
            done = true
            let w = waiter
            waiter = nil
            let code = exitCode
            lock.unlock()
            w?.resume(returning: code)
        }
    }

    private func add(_ d: [UInt8], err: Bool) {
        lock.lock()
        pending += d
        var lines: [String] = []
        while let nl = pending.firstIndex(of: 10) {
            lines.append(String(decoding: pending[0..<nl], as: UTF8.self))
            pending.removeFirst(nl + 1)
        }
        flushWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        flushWork = w
        lock.unlock()
        for l in lines { emit(RemoteOutput.clean(l), err) }
        // a question without a newline (input("Name: ")): shown after a moment
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2, execute: w)
    }

    func flush() {
        lock.lock()
        let rest = pending
        pending = []
        lock.unlock()
        guard !rest.isEmpty else { return }
        let t = RemoteOutput.clean(String(decoding: rest, as: UTF8.self))
        if !t.isEmpty { emit(t, false) }
    }

    // waits until the command ends: its exit code
    func wait() async -> Int? {
        await withCheckedContinuation { (k: CheckedContinuation<Int?, Never>) in park(k) }
    }

    private func park(_ k: CheckedContinuation<Int?, Never>) {
        lock.lock()
        if done {
            let c = exitCode
            lock.unlock()
            k.resume(returning: c)
        } else {
            waiter = k
            lock.unlock()
        }
    }
}

@MainActor
final class RemoteSession: ObservableObject {
    static let shared = RemoteSession()

    @Published private(set) var hosts: [RemoteHost] = []
    @Published private(set) var connected: RemoteHost?
    @Published private(set) var status: String?           // "Connecting…", "Opening…"
    @Published private(set) var folder: String?           // the remote folder open (absolute path)
    @Published private(set) var cwd = ""                  // the folder of the terminal
    @Published private(set) var home = ""
    @Published private(set) var running = false
    @Published var question: RemoteQuestion?
    @Published var rememberPassword = true

    weak var ws: Workspace?
    weak var term: TerminalLog?
    var log: ((String, OutLine.Kind) -> Void)?

    private var client: SSHClient?
    private var sftp: SFTPClient?
    private var index: [String: (UInt64, UInt32)] = [:]  // the remote files of the copy: size, mtime
    private var channel: SSHChannel?
    private var typedPassword: String?
    private var hostWarning: String?
    private let opInput: AsyncStream<RemoteFileOp>.Continuation
    private let output: RemoteOutput
    private let hostsKey = "ssh.hosts.v1"
    private let knownKey = "ssh.knownHosts.v1"

    // folders never copied (too big, or not code)
    static let skipFolders: Set<String> = ["node_modules", "__pycache__", "venv", ".venv", "env", "build", "dist",
                                           "target", "Library", "snap", "go", ".git"]
    static let maxFiles = 1500

    private init() {
        let (stream, input) = AsyncStream<RemoteFileOp>.makeStream()
        opInput = input
        output = RemoteOutput(emit: { text, err in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { RemoteSession.shared.log?(text, err ? .err : .out) }
            }
        })
        if let d = UserDefaults.standard.data(forKey: hostsKey),
           let h = try? JSONDecoder().decode([RemoteHost].self, from: d) {
            hosts = h
        }
        Task { [weak self] in
            for await op in stream { await self?.perform(op) }
        }
    }

    var isConnected: Bool { connected != nil }

    private func saveHosts() {
        if let d = try? JSONEncoder().encode(hosts) { UserDefaults.standard.set(d, forKey: hostsKey) }
    }

    func forget(_ h: RemoteHost) {
        hosts.removeAll { $0.id == h.id }
        saveHosts()
        Keychain.delete(passwordAccount(h))
    }

    private func passwordAccount(_ h: RemoteHost) -> String { "ssh.pw." + h.label }

    private func notify(_ s: String) { ws?.notice = s }

    // MARK: Connect

    func connect(_ entry: RemoteHost) {
        guard status == nil else { return }
        if connected != nil { disconnect() }
        var h = entry
        if let saved = hosts.first(where: { $0.label == entry.label }) { h = saved }
        if !hosts.contains(where: { $0.id == h.id }) {
            hosts.insert(h, at: 0)
            saveHosts()
        }
        status = "Connecting to \(h.label)…"
        typedPassword = nil
        hostWarning = nil
        let saved = Keychain.read(passwordAccount(h))
        let host = h
        Task {
            let h = host
            do {
                let c = SSHClient(host: h.host, port: UInt16(clamping: h.port))
                let hostID = h.hostID
                try await c.connect(user: h.user, auth: .key(RemoteKeys.privateKey()),
                                    verify: { fp, type in await RemoteSession.shared.verifyHost(hostID, fp, type) },
                                    askPassword: {
                                        if let s = saved { return s }
                                        return await RemoteSession.shared.askPassword(h)
                                    })
                await c.setOnDisconnect { reason in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { RemoteSession.shared.connectionLost(reason) }
                    }
                }
                status = "Starting SFTP…"
                let s = try await SFTPClient.open(c)
                let home = try await s.realpath(".")
                client = c
                sftp = s
                self.home = home
                connected = h
                cwd = home
                if rememberPassword, let pw = typedPassword { Keychain.write(pw, passwordAccount(h)) }
                typedPassword = nil
                status = nil
                let keyType = await c.hostKeyType
                log?("Connected to \(h.label) (\(keyType))", .info)
                await openFolder(h.folder.isEmpty ? home : h.folder)
            } catch {
                status = nil
                let msg = hostWarning ?? error.localizedDescription
                if msg.contains("Permission denied"), saved != nil { Keychain.delete(passwordAccount(h)) }
                notify("Could not establish connection to \"\(h.host)\": \(msg)")
            }
        }
    }

    fileprivate func verifyHost(_ hostID: String, _ fp: String, _ type: String) async -> Bool {
        var known = UserDefaults.standard.dictionary(forKey: knownKey) as? [String: String] ?? [:]
        if let k = known[hostID] {
            if k == fp { return true }
            hostWarning = "REMOTE HOST IDENTIFICATION HAS CHANGED! The host key is now \(fp): it could be someone eavesdropping. If the computer was reinstalled, remove it from the hosts and add it again."
            return false
        }
        let name = type == "ssh-ed25519" ? "ED25519" : (type.hasPrefix("ecdsa") ? "ECDSA" : "RSA")
        let a = await ask(.hostKey, title: "\"\(hostID)\" has fingerprint \(fp)",
                          message: "The authenticity of host '\(hostID)' can't be established.\n\(name) key fingerprint is \(fp).\nAre you sure you want to continue connecting?")
        guard a != nil else { return false }
        known[hostID] = fp
        UserDefaults.standard.set(known, forKey: knownKey)
        return true
    }

    fileprivate func askPassword(_ h: RemoteHost) async -> String? {
        let pw = await ask(.password, title: "Enter password for \(h.label)", message: "")
        typedPassword = pw
        return pw
    }

    private func ask(_ kind: RemoteQuestion.Kind, title: String, message: String) async -> String? {
        await withCheckedContinuation { (k: CheckedContinuation<String?, Never>) in
            question = RemoteQuestion(kind: kind, title: title, message: message) { a in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { RemoteSession.shared.question = nil }
                }
                k.resume(returning: a)
            }
        }
    }

    func disconnect() {
        let c = client
        Task { await c?.disconnect() }
        cleanUp()
        log?("Remote connection closed", .info)
    }

    private func connectionLost(_ reason: String?) {
        guard connected != nil else { return }
        cleanUp()
        notify("The connection to the remote host was lost" + (reason.map { ": \($0)" } ?? "."))
    }

    private func cleanUp() {
        client = nil
        sftp = nil
        channel = nil
        connected = nil
        folder = nil
        running = false
        index = [:]
        term?.inputPrompt = nil
        ws?.leaveMirror()
    }

    // MARK: The remote folder (a copy on the iPad)

    private func absolute(_ p: String) -> String {
        if p == "~" { return home }
        if p.hasPrefix("~/") { return home + String(p.dropFirst(1)) }
        return p
    }

    private static func mirrorURL(_ h: RemoteHost) -> URL {
        let safe = h.label.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? String($0) : "_" }.joined()
        // a temporary copy of the remote folder: in Caches (hidden), not in the app's folder of Files
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Remote", isDirectory: true)
            .appendingPathComponent(safe, isDirectory: true)
    }

    // The text files of the folder (and its subfolders): path → (absolute path, size, mtime)
    private func scan(_ s: SFTPClient, _ root: String) async throws -> (files: [String: (String, UInt64, UInt32)], dirs: [String]) {
        var files: [String: (String, UInt64, UInt32)] = [:]
        var dirs: [String] = []
        var queue: [(String, String, Int)] = [(root, "", 0)]
        while !queue.isEmpty, files.count < RemoteSession.maxFiles {
            let (abs, rel, depth) = queue.removeFirst()
            let entries = (try? await s.list(abs)) ?? []
            for e in entries.sorted(by: { $0.name < $1.name }) {
                let r = rel.isEmpty ? e.name : rel + "/" + e.name
                let a = abs == "/" ? "/" + e.name : abs + "/" + e.name
                if e.isDirectory {
                    if e.name.hasPrefix(".") || RemoteSession.skipFolders.contains(e.name) || depth >= 8 { continue }
                    dirs.append(r)
                    queue.append((a, r, depth + 1))
                } else if Workspace.isText(e.name), e.size <= 512_000, files.count < RemoteSession.maxFiles {
                    files[r] = (a, e.size, e.mtime)
                }
            }
        }
        return (files, dirs)
    }

    func openFolder(_ raw: String) async {
        guard let s = sftp, let h = connected, let ws = ws else { return }
        status = "Opening \(raw)…"
        defer { status = nil }
        do {
            let path = try await s.realpath(absolute(raw))
            let (list, dirs) = try await scan(s, path)
            let dir = RemoteSession.mirrorURL(h)
            let fm = FileManager.default
            try? fm.removeItem(at: dir)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for d in dirs { try? fm.createDirectory(at: dir.appendingPathComponent(d), withIntermediateDirectories: true) }
            var idx: [String: (UInt64, UInt32)] = [:]
            var n = 0
            for (rel, info) in list.sorted(by: { $0.key < $1.key }) {
                n += 1
                if n % 10 == 0 { status = "Downloading \(n)/\(list.count)…" }
                guard let bytes = try? await s.read(info.0), !bytes.contains(0) else { continue }
                Workspace.coordWrite(String(decoding: bytes, as: UTF8.self), to: dir.appendingPathComponent(rel))
                idx[rel] = (info.1, info.2)
            }
            index = idx
            folder = path
            cwd = path
            ws.remoteOps = nil
            let name = (path as NSString).lastPathComponent
            ws.openMirror(dir, title: "\(name.isEmpty ? "/" : name) [SSH: \(h.host)]")
            let input = opInput
            ws.remoteOps = { op in _ = input.yield(op) }
            if let i = hosts.firstIndex(where: { $0.id == h.id }) {
                hosts[i].folder = path
                saveHosts()
                connected = hosts[i]
            }
            if list.count >= RemoteSession.maxFiles {
                notify("The folder is big: only the first \(RemoteSession.maxFiles) text files were opened.")
            }
        } catch {
            notify("Can't open \(raw): \(error.localizedDescription)")
        }
    }

    // After a command: the files changed on the remote computer come to the copy
    func refreshFromRemote(quiet: Bool = true) async {
        guard let s = sftp, let path = folder, let ws = ws else { return }
        do {
            let (list, _) = try await scan(s, path)
            var writes: [String: String] = [:]
            for (rel, info) in list {
                if let old = index[rel], old.0 == info.1, old.1 == info.2 { continue }
                guard let bytes = try? await s.read(info.0), !bytes.contains(0) else { continue }
                let text = String(decoding: bytes, as: UTF8.self)
                index[rel] = (info.1, info.2)
                if ws.readText(rel) != text { writes[rel] = text }
            }
            let deletes = index.keys.filter { list[$0] == nil }
            for d in deletes { index[d] = nil }
            if !writes.isEmpty || !deletes.isEmpty {
                ws.applyRemoteChanges(writes: writes, deletes: deletes)
            }
            if !quiet { notify("Remote folder refreshed.") }
        } catch {
            if !quiet { notify(error.localizedDescription) }
        }
    }

    // Changes made on the iPad → the remote computer (in order)
    private func perform(_ op: RemoteFileOp) async {
        guard let s = sftp, let base = folder else { return }
        func abs(_ p: String) -> String { base + "/" + p }
        do {
            switch op {
            case .write(let p, let t):
                let b = Array(t.utf8)
                try await s.write(abs(p), b)
                index[p] = (UInt64(b.count), index[p]?.1 ?? 0)
            case .mkdir(let p):
                try await s.mkdir(abs(p))
            case .delete(let p):
                try await s.remove(abs(p))
                index[p] = nil
            case .deleteFolder(let p):
                _ = await capture("rm -rf -- \(RemoteSession.quote(abs(p)))")
                let prefix = p + "/"
                for k in index.keys where k.hasPrefix(prefix) { index[k] = nil }
            case .rename(let a, let b):
                try await s.rename(abs(a), abs(b))
                if let v = index.removeValue(forKey: a) { index[b] = v }
                let prefix = a + "/"
                for k in index.keys where k.hasPrefix(prefix) {
                    index[b + "/" + String(k.dropFirst(prefix.count))] = index.removeValue(forKey: k)
                }
            }
        } catch {
            log?("[SSH] " + error.localizedDescription, .err)
        }
    }

    // MARK: Commands (terminal, Run)

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    var prompt: String {
        guard let h = connected else { return "$ " }
        var d = cwd
        if !home.isEmpty, d == home { d = "~" } else if !home.isEmpty, d.hasPrefix(home + "/") { d = "~" + d.dropFirst(home.count) }
        return "\(h.user)@\(h.host):\(d)$ "
    }

    // A command run without a terminal, its output returned (cd, rm -rf…)
    private func capture(_ command: String) async -> String {
        guard let c = client else { return "" }
        do {
            let ch = try await c.openSession()
            let box = RemoteCapture()
            ch.setHandler { e in box.handle(e) }
            guard await c.exec(ch, command) else { return "" }
            return await box.wait()
        } catch {
            return ""
        }
    }

    // A line typed in the terminal
    func command(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        log?(prompt + line, .cmd)
        guard !line.isEmpty else { return }
        if line == "clear" || line == "cls" {
            term?.lines.removeAll { !$0.output }
            return
        }
        if line == "exit" || line == "logout" {
            disconnect()
            return
        }
        if line == "cd" || line.hasPrefix("cd ") {
            let arg = line == "cd" ? "~" : String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            Task {
                let out = await capture("cd \(RemoteSession.quote(cwd)) && cd \(arg.isEmpty ? "~" : arg) 2>&1 && pwd")
                let lines = out.split(separator: "\n").map(String.init)
                if let last = lines.last, last.hasPrefix("/") {
                    cwd = last
                } else if !out.isEmpty {
                    log?(RemoteOutput.clean(out.trimmingCharacters(in: .newlines)), .err)
                }
            }
            return
        }
        run(line)
    }

    // Runs a command in the folder of the terminal, with a pseudo-terminal (input() and colors work)
    func run(_ command: String, in dir: String? = nil, file: String? = nil) {
        guard let c = client, !running else { return }
        running = true
        output.reset()
        let where_ = dir ?? cwd
        term?.inputPrompt = ""
        term?.submit = { line in
            DispatchQueue.main.async { MainActor.assumeIsolated { RemoteSession.shared.sendInput(line) } }
        }
        let out = output
        Task {
            var exitCode: Int?
            do {
                let ch = try await c.openSession()
                channel = ch
                _ = await c.requestPTY(ch)
                ch.setHandler { e in out.handle(e) }
                if await c.exec(ch, "cd \(RemoteSession.quote(where_)) 2>/dev/null; \(command)") {
                    let code = await out.wait()
                    exitCode = code
                    if let code = code, code != 0 { log?("exit code \(code)", .err) }
                } else {
                    log?("The server refused to run the command.", .err)
                }
            } catch {
                log?(error.localizedDescription, .err)
            }
            channel = nil
            running = false
            term?.inputPrompt = nil
            term?.submit = nil
            if let f = file {
                NotificationCenter.default.post(name: .programFinished, object: nil, userInfo: [
                    "file": f, "success": (exitCode ?? 0) == 0,
                    "error": exitCode.map { "exit code \($0)" } ?? "", "line": 0])
            }
            await refreshFromRemote()
        }
    }

    func sendInput(_ line: String) {
        guard let ch = channel else { return }
        Task { try? await ch.write(line + "\n") }
    }

    func stop() {
        guard let ch = channel else { return }
        log?("^C", .out)
        Task {
            await ch.interrupt()
            try? await Task.sleep(nanoseconds: 800_000_000)
            await ch.close()
        }
    }

    // MARK: Run the open file on the remote computer

    // What VS Code (or Code Runner) would type for this file
    static func runCommand(for file: String) -> String? {
        let f = quote(Workspace.displayName(file))
        let bin = "/tmp/idle-run-$(id -u)"
        switch Workspace.ext(file) {
        case "py": return "python3 -u \(f)"
        case "js", "mjs": return "node \(f)"
        case "ts": return "npx --yes tsx \(f)"
        case "c": return "gcc \(f) -o \(bin) -lm && \(bin)"
        case "cpp", "cc", "cxx": return "g++ -std=c++17 \(f) -o \(bin) && \(bin)"
        case "java": return "java \(f)"
        case "go": return "go run \(f)"
        case "rs": return "rustc \(f) -o \(bin) && \(bin)"
        case "swift": return "swift \(f)"
        case "kt": return "kotlinc \(f) -include-runtime -d \(bin).jar && java -jar \(bin).jar"
        case "sh": return "bash \(f)"
        case "rb": return "ruby \(f)"
        case "php": return "php \(f)"
        case "pl": return "perl \(f)"
        case "lua": return "lua \(f)"
        case "r": return "Rscript \(f)"
        case "sql": return "sqlite3 :memory: < \(f)"
        default: return nil
        }
    }

    // The file is sent first (what's in the editor), then run in its folder
    func runFile(_ rel: String, text: String) {
        guard let base = folder, let cmd = RemoteSession.runCommand(for: rel), let s = sftp, !running else { return }
        let parent = Workspace.parent(rel)
        let dir = parent.isEmpty ? base : base + "/" + parent
        log?(prompt + cmd, .cmd)
        running = true
        Task {
            do {
                try await s.write(base + "/" + rel, Array(text.utf8))
            } catch {
                log?("[SSH] couldn't send \(rel): \(error.localizedDescription)", .err)
            }
            running = false
            run(cmd, in: dir, file: rel)
        }
    }

    // Folders of a remote path (Open Folder…)
    func subfolders(of raw: String) async -> (String, [String])? {
        guard let s = sftp else { return nil }
        guard let path = try? await s.realpath(absolute(raw.isEmpty ? "~" : raw)),
              let list = try? await s.list(path) else { return nil }
        return (path, list.filter { $0.isDirectory && !$0.name.hasPrefix(".") }.map(\.name).sorted())
    }
}

// Collects the output of a command run without a terminal
final class RemoteCapture: @unchecked Sendable {
    private var data: [UInt8] = []
    private var done = false
    private var waiter: CheckedContinuation<String, Never>?
    private let lock = NSLock()

    func handle(_ e: SSHChannelEvent) {
        lock.lock()
        switch e {
        case .stdout(let d), .stderr(let d):
            data += d
            lock.unlock()
        case .closed:
            done = true
            let w = waiter
            waiter = nil
            let s = String(decoding: data, as: UTF8.self)
            lock.unlock()
            w?.resume(returning: s)
        default:
            lock.unlock()
        }
    }

    func wait() async -> String {
        await withCheckedContinuation { (k: CheckedContinuation<String, Never>) in park(k) }
    }

    private func park(_ k: CheckedContinuation<String, Never>) {
        lock.lock()
        if done {
            let s = String(decoding: data, as: UTF8.self)
            lock.unlock()
            k.resume(returning: s)
        } else {
            waiter = k
            lock.unlock()
        }
    }
}
