import SwiftUI
import CryptoKit

// MARK: - Remote - SSH (like the extension of VS Code)
// Connect to a computer with SSH, open one of its folders, edit, run and use its terminal.
// The folder is copied on the iPad and every change is sent back with SFTP; what changes on the computer comes to
// the copy by itself. Programs and terminal commands run on the remote computer, in one shell that stays open
// (RemoteShell.swift), so any language installed there works (C, Java, Go…).

enum RemoteFileOp {
    case write(String, String)
    case upload(String)              // a file that isn't text: its bytes are read from the copy when it's sent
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
        #if DEBUG
        if let k = TerminalLab.key { return k }          // the tests in the simulator
        #endif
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

    // the real terminals (RealTerminal.swift)
    weak var terms: TerminalManager?
    var terminalInfo = RemoteTerminal.Info()
    var screens: [RealTerminal] = []
    var onTerminals: (() -> Void)?
    var onLink: ((URL) -> Void)?
    var liveClient: SSHClient? { client }

    private var client: SSHClient?
    private var attempt: SSHClient?                       // the connection being made
    private var cancelled = false
    private var sftp: SFTPClient?
    private var index: [String: (UInt64, UInt32)] = [:]  // the remote files of the copy: size, mtime
    private var remoteDirs = Set<String>()                // the folders known on the computer
    private var channel: SSHChannel?                      // a command run on its own (computers without a usual shell)
    private var typedPassword: String?
    private var sessionPassword: String?                  // in memory, to connect again by itself
    private var hostWarning: String?
    private let opInput: AsyncStream<RemoteFileOp>.Continuation
    private let ops = RemoteOpCounter()
    private var offline: [RemoteFileOp] = []              // changes made while the connection was down
    private var offlineKey = ""                           // the computer and folder they are for
    private let output: RemoteOutput
    private let hostsKey = "ssh.hosts.v1"
    private let knownKey = "ssh.knownHosts.v1"
    private let toolsKey = "ssh.tools.v1"

    // the shell of the terminal
    private var shell: SSHChannel?
    private var shellIO: RemoteShellIO?
    private var shellID = 0
    private var shellFailed = false                       // no usual shell there (Windows…): one exec for each command
    private var shellWaiter: CheckedContinuation<Int?, Never>?
    private var stopCount = 0

    // the languages installed on the computer
    @Published private(set) var tools: [RemoteTool] = []
    @Published private(set) var os = ""
    @Published private(set) var detecting = false
    var pickLanguages = false                             // the quick pick opens on the languages
    private var toolsKnown = false

    private var closing = false
    private(set) var reconnecting = false
    private var refreshing = false
    private var opening = false            // a folder is being opened: the refresh of the one before stops
    private var syncTask: Task<Void, Never>?
    private var uploadFailed = Set<String>()

    // folders never copied (too big, or not code)
    static let skipFolders: Set<String> = ["node_modules", "__pycache__", "venv", ".venv", "env", "build", "dist",
                                           "target", "Library", "snap", "go", ".git"]
    // folders that macOS shows as one file (the Photos library, apps…): not source code
    static let packages: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "theater", "fcpbundle",
                                        "app", "framework", "xcframework", "xcarchive", "bundle", "aplibrary", "logicx", "band"]
    static let maxFiles = 1500
    static let maxText: UInt64 = 2_000_000
    static let maxBinary: UInt64 = 20_000_000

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
            for await op in stream {
                await self?.perform(op)
                self?.ops.done()
            }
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
        if let s = status {
            notify("\(s) Wait for it, or cancel it: tap SSH at the bottom left, then Cancel Connection.")
            return
        }
        if connected != nil {
            disconnect { self.connect(entry) }
            return
        }
        var h = entry
        if let saved = hosts.first(where: { $0.label == entry.label }) { h = saved }
        if !hosts.contains(where: { $0.id == h.id }) {
            hosts.insert(h, at: 0)
            saveHosts()
        }
        status = "Connecting to \(h.label)…"
        typedPassword = nil
        hostWarning = nil
        cancelled = false
        let saved = Keychain.read(passwordAccount(h))
        let host = h
        Task {
            let h = host
            do {
                let (c, s) = try await openClient(h, password: saved, canAsk: true)
                let home = try await s.realpath(".")
                guard !cancelled else { await c.disconnect(); throw SSHError.closed }
                client = c
                sftp = s
                self.home = home
                connected = h
                cwd = home
                shellFailed = false
                sessionPassword = typedPassword ?? saved
                if rememberPassword, let pw = typedPassword { Keychain.write(pw, passwordAccount(h)) }
                typedPassword = nil
                status = nil
                loadTools(h)
                let keyType = await c.hostKeyType
                log?("Connected to \(h.label) (\(keyType))", .info)
                await openFolder(h.folder.isEmpty ? home : h.folder)
                await openTerminals()
                startSync()
                await detectTools()
            } catch {
                status = nil
                if cancelled { return }
                let msg = hostWarning ?? error.localizedDescription
                if msg.contains("Permission denied"), saved != nil { Keychain.delete(passwordAccount(h)) }
                notify("Could not establish connection to \"\(h.host)\": \(msg)")
            }
        }
    }

    // canAsk false: connecting again by itself, no questions
    private func openClient(_ h: RemoteHost, password: String?, canAsk: Bool) async throws -> (SSHClient, SFTPClient) {
        let c = SSHClient(host: h.host, port: UInt16(clamping: h.port))
        attempt = c
        defer { if attempt === c { attempt = nil } }
        let hostID = h.hostID
        try await c.connect(user: h.user, auth: .key(RemoteKeys.privateKey()),
                            verify: { fp, type in await RemoteSession.shared.verifyHost(hostID, fp, type) },
                            askPassword: {
                                if let s = password { return s }
                                return canAsk ? await RemoteSession.shared.askPassword(h) : nil
                            })
        await c.setOnDisconnect { reason in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { RemoteSession.shared.connectionLost(reason, of: c) }
            }
        }
        let s = try await SFTPClient.open(c)
        return (c, s)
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

    // "Connecting…" that doesn't end
    var isConnecting: Bool { status != nil && connected == nil }

    func cancelConnecting() {
        guard isConnecting else { return }
        cancelled = true
        question?.reply(nil)
        let c = attempt
        Task { await c?.disconnect() }
    }

    // what runs in the SSH terminals can go on there (tmux): it is asked every time (chosen by Tommaso)
    func disconnect(then next: (() -> Void)? = nil) {
        guard let h = connected else { cancelConnecting(); return }
        let kept = screens.filter { $0.tmux != nil && $0.state != .ended }.compactMap(\.tmux)
        guard !kept.isEmpty, client != nil else {
            Task { await closeConnection(); next?() }
            return
        }
        AppQuestion(title: "Close the connection to \(h.host)?",
                    message: "What runs in the SSH terminals can keep running there: you find it when you connect again.",
                    button: "Keep Running", icon: .remote, second: "End Everything", onSecond: {
                        Task {
                            for s in kept {
                                if let k = RemoteTerminal.killCommand(self.terminalInfo, s) { _ = await self.capture(k) }
                            }
                            await self.closeConnection()
                            next?()
                        }
                    }, action: { _ in Task { await self.closeConnection(); next?() } }).ask()
    }

    // the last changes are sent first
    private func closeConnection() async {
        guard !closing else { return }
        closing = true
        ws?.flush()
        if sftp != nil { await drainOps(8) }
        let c = client
        client = nil
        await c?.disconnect()
        cleanUp()
        closing = false
        log?("Remote connection closed", .info)
    }

    private func connectionLost(_ reason: String?, of c: SSHClient) {
        guard let h = connected, let mine = client, mine === c, !closing, !reconnecting else { return }
        let wasRunning = running
        dropChannels()
        if wasRunning { log?("The connection was lost while the program was running.", .err) }
        Task { await reconnect(h, reason) }
    }

    private func dropChannels() {
        client = nil
        sftp = nil
        channel = nil
        shell = nil
        shellIO = nil
        shellCwd = nil
        shellReady = false
        shellID += 1
        endCommand(nil)
    }

    // iOS closes the connections of an app that stays in the background: when it's back the session goes on
    // with the same folder, and the changes made meanwhile are sent.
    private func reconnect(_ h: RemoteHost, _ reason: String?) async {
        reconnecting = true
        status = "Reconnecting to \(h.host)…"
        var last = reason
        for wait in [0.3, 2, 4, 8] {
            while UIApplication.shared.applicationState != .active { try? await Task.sleep(nanoseconds: 500_000_000) }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard connected?.id == h.id, !closing else { break }
            do {
                let (c, s) = try await openClient(h, password: Keychain.read(passwordAccount(h)) ?? sessionPassword, canAsk: false)
                guard connected?.id == h.id, !closing else { await c.disconnect(); break }
                client = c
                sftp = s
                reconnecting = false
                status = nil
                shellFailed = false
                cwd = folder ?? home
                log?("Reconnected to \(h.label)", .info)
                await sendOffline()
                await restoreTerminals()
                await refreshFromRemote()
                return
            } catch {
                last = hostWarning ?? error.localizedDescription
                if hostWarning != nil { break }
            }
        }
        reconnecting = false
        status = nil
        guard connected?.id == h.id, !closing else { return }
        ws?.flush()
        await drainOps(2)                    // they go in offline
        let left = offline.count
        cleanUp()
        notify("The connection to \(h.host) was lost" + (last.map { ": \($0)" } ?? ".")
               + (left > 0 ? " \(left) change\(left == 1 ? "" : "s") not sent yet: connect again to send \(left == 1 ? "it" : "them")." : ""))
    }

    // the app is in front again: is the connection still alive?
    func wake() {
        guard connected != nil, !reconnecting, !closing, let c = client, let s = sftp else { return }
        Task {
            let alive = await withTaskGroup(of: Bool.self) { g in
                g.addTask { (try? await s.realpath(".")) != nil }
                g.addTask { try? await Task.sleep(nanoseconds: 5_000_000_000); return false }
                let r = await g.next() ?? false
                g.cancelAll()
                return r
            }
            if alive { await refreshFromRemote() } else { connectionLost(nil, of: c); await c.disconnect() }
        }
    }

    private func cleanUp() {
        syncTask?.cancel()
        syncTask = nil
        dropChannels()
        closeScreens()
        connected = nil
        folder = nil
        index = [:]
        remoteDirs = []
        uploadFailed = []
        sessionPassword = nil
        tools = []
        os = ""
        toolsKnown = false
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

    // Is the copy of the remote folder what is open now? (a folder of the iPad can be opened while connected:
    // it's never read or written here)
    private var copyIsOpen: Bool {
        guard let h = connected, folder != nil, let ws = ws else { return false }
        return ws.remoteTitle != nil
            && ws.absoluteURL("").standardizedFileURL.path == RemoteSession.mirrorURL(h).standardizedFileURL.path
    }

    private struct Scan {
        var files: [String: (String, UInt64, UInt32)] = [:]    // path → absolute path, size, mtime
        var dirs: [String] = []
        var failed: [String] = []                              // folders that couldn't be read
        var truncated = false
    }

    // The files of the folder and its subfolders
    private func scan(_ s: SFTPClient, _ root: String, stop: @MainActor () -> Bool = { false }) async throws -> Scan {
        var r = Scan()
        var queue: [(String, String, Int)] = [(root, "", 0)]
        while !queue.isEmpty, !stop() {
            if r.files.count >= RemoteSession.maxFiles { r.truncated = true; break }
            let (abs, rel, depth) = queue.removeFirst()
            let entries: [SFTPEntry]
            do { entries = try await s.list(abs) } catch {
                if rel.isEmpty { throw error }
                r.failed.append(rel)
                continue
            }
            for e in entries.sorted(by: { $0.name < $1.name }) {
                let p = rel.isEmpty ? e.name : rel + "/" + e.name
                let a = abs == "/" ? "/" + e.name : abs + "/" + e.name
                if e.isDirectory {
                    if e.name.hasPrefix(".") || RemoteSession.skipFolders.contains(e.name)
                        || RemoteSession.packages.contains((e.name as NSString).pathExtension.lowercased()) || depth >= 8 { continue }
                    r.dirs.append(p)
                    queue.append((a, p, depth + 1))
                } else if e.name != ".DS_Store", e.size <= (Workspace.isText(e.name) ? RemoteSession.maxText : RemoteSession.maxBinary) {
                    if r.files.count >= RemoteSession.maxFiles { r.truncated = true; break }
                    r.files[p] = (a, e.size, e.mtime)
                }
            }
        }
        return r
    }

    private func key(_ h: RemoteHost, _ path: String) -> String { h.label + ":" + path }

    @discardableResult
    func openFolder(_ raw: String) async -> Bool {
        while opening { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard let s = sftp, let h = connected, let ws = ws else { return false }
        opening = true
        defer { opening = false }
        // the refresh of the folder open now ends first: its files must not arrive in the new copy
        while refreshing { try? await Task.sleep(nanoseconds: 30_000_000) }
        ws.flush()
        await drainOps(20)                   // the changes of the folder open now
        status = "Opening \(raw)…"
        defer { if !reconnecting { status = nil } }
        do {
            let path = try await s.realpath(absolute(raw))
            if !offline.isEmpty, offlineKey == key(h, path) {
                folder = path
                await sendOffline()
            }
            let found = try await scan(s, path)
            // the text files first; images, PDFs… arrive right after, with the folder already open
            let list = found.files.filter { Workspace.isText($0.key) }
            // downloaded next to the copy open now, which is replaced only at the end
            let copy = RemoteSession.mirrorURL(h)
            let dir = copy.appendingPathExtension("new")
            let fm = FileManager.default
            try? fm.removeItem(at: dir)
            defer { try? fm.removeItem(at: dir) }
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for d in found.dirs { try? fm.createDirectory(at: dir.appendingPathComponent(d), withIntermediateDirectories: true) }
            var idx: [String: (UInt64, UInt32)] = [:]
            var n = 0
            for (rel, info) in list.sorted(by: { $0.key < $1.key }) {
                n += 1
                if n % 10 == 0 { status = "Downloading \(n)/\(list.count)…" }
                guard let bytes = try? await s.read(info.0) else { continue }
                idx[rel] = (info.1, info.2)
                if bytes.contains(0) { continue }              // not text, whatever its name says
                Workspace.coordWrite(String(decoding: bytes, as: UTF8.self), to: dir.appendingPathComponent(rel))
            }
            // what was typed meanwhile goes to the folder open until now
            for _ in 0..<5 {
                ws.flush(sync: true)
                if ops.pending == 0 { break }
                await drainOps(10)
            }
            guard sftp != nil, connected?.id == h.id else { throw SSHError.closed }
            try? fm.removeItem(at: copy)
            try fm.moveItem(at: dir, to: copy)
            index = idx
            remoteDirs = Set(found.dirs)
            uploadFailed = []
            folder = path
            cwd = path
            ws.remoteOps = nil
            let name = (path as NSString).lastPathComponent
            ws.openMirror(copy, title: "\(name.isEmpty ? "/" : name) [SSH: \(h.host)]")
            let input = opInput, count = ops
            ws.remoteOps = { op in
                count.add()
                _ = input.yield(op)
            }
            if let i = hosts.firstIndex(where: { $0.id == h.id }) {
                hosts[i].folder = path
                saveHosts()
                connected = hosts[i]
            }
            if found.truncated {
                notify("The folder is big: only the first \(RemoteSession.maxFiles) files were opened.")
            }
            if found.files.count > list.count { Task { await refreshFromRemote() } }
            return true
        } catch {
            notify("Can't open \(raw): \(error.localizedDescription)")
            return false
        }
    }

    // Every few seconds (less often if reading the folder is slow), after a command, and when the app is in front again
    private func startSync() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            var pause = 10.0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                guard let self = self, !Task.isCancelled else { return }
                guard self.sftp != nil, self.status == nil, UIApplication.shared.applicationState == .active else { continue }
                let t0 = Date()
                await self.refreshFromRemote()
                pause = min(120, max(10, Date().timeIntervalSince(t0) * 15))
            }
        }
    }

    // What changed on the computer comes to the copy; what is only in the copy (files pasted, extracted…) goes there
    func refreshFromRemote(quiet: Bool = true) async {
        guard let s = sftp, let path = folder, let ws = ws, copyIsOpen, !refreshing, !opening else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            await drainOps(10)
            await uploadNewFiles()
            // a change made on the iPad while this reads: the list is already old, the next time will do
            let start = ops.total
            func stale() -> Bool { opening || ops.total != start || folder != path || sftp == nil || !copyIsOpen }
            let found = try await scan(s, path, stop: stale)
            if stale() { return }
            let dir = ws.absoluteURL("")
            for d in found.dirs where !remoteDirs.contains(d) {
                try? FileManager.default.createDirectory(at: dir.appendingPathComponent(d), withIntermediateDirectories: true)
            }
            var newDirs = Set(found.dirs) != remoteDirs
            var writes: [String: String] = [:]
            var size: UInt64 = 0
            for (rel, info) in found.files.sorted(by: { $0.value.1 < $1.value.1 }) {
                let old = index[rel]
                if let old = old, old.0 == info.1, old.1 == info.2 { continue }
                if ws.isUnsaved(rel) { continue }
                let isText = Workspace.isText(rel)
                // just sent from here (its date isn't known): nothing to read again
                if !isText, let old = old, old.1 == 0, old.0 == info.1 { index[rel] = (info.1, info.2); continue }
                guard let bytes = try? await s.read(info.0) else { continue }
                if stale() { break }
                index[rel] = (info.1, info.2)
                if !isText {
                    writes[rel] = GitHash.marker(Data(bytes))
                } else if !bytes.contains(0) {
                    let t = String(decoding: bytes, as: UTF8.self)
                    if ws.readText(rel) != t { writes[rel] = t }
                }
                size += info.1
                if size > 5_000_000 {
                    if stale() { return }
                    ws.applyRemoteChanges(writes: writes, deletes: [])
                    writes = [:]
                    size = 0
                }
            }
            var deletes: [String] = []
            if !found.truncated, !stale() {
                deletes = index.keys.filter { k in
                    found.files[k] == nil && !found.failed.contains { k.hasPrefix($0 + "/") } && !ws.isUnsaved(k)
                }
                for d in deletes { index[d] = nil }
                // folders deleted on the computer (the deepest first; only if nothing is left in them)
                for d in remoteDirs.subtracting(found.dirs).sorted(by: >) where !found.failed.contains(where: { d == $0 || d.hasPrefix($0 + "/") }) {
                    for f in deletes where f.hasPrefix(d + "/") { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
                    let u = dir.appendingPathComponent(d)
                    if (try? FileManager.default.contentsOfDirectory(atPath: u.path))?.isEmpty == true { try? FileManager.default.removeItem(at: u) }
                    newDirs = true
                }
                remoteDirs = Set(found.dirs)
            }
            if folder == path, copyIsOpen, !writes.isEmpty || !deletes.isEmpty || newDirs {
                ws.applyRemoteChanges(writes: writes, deletes: deletes)
            }
            if !quiet { notify("Remote folder refreshed.") }
        } catch {
            if !quiet { notify(error.localizedDescription) }
        }
    }

    // Files of the copy that the computer doesn't have: pasted, extracted from a zip, written by an extension…
    private func uploadNewFiles() async {
        guard let ws = ws, copyIsOpen else { return }
        let new = (ws.names + ws.documents).filter { index[$0] == nil && !uploadFailed.contains($0) && !ws.isUnsaved($0) }
        for p in Set(new).sorted() {
            guard sftp != nil, copyIsOpen, FileManager.default.fileExists(atPath: ws.absoluteURL(p).path) else { continue }
            await perform(Workspace.isText(p) ? .write(p, ws.readText(p)) : .upload(p))
            if index[p] == nil { uploadFailed.insert(p) }
        }
    }

    // waits until the changes made on the iPad are on the computer
    private func drainOps(_ limit: Double) async {
        let end = Date().addingTimeInterval(limit)
        while ops.pending > 0, Date() < end { try? await Task.sleep(nanoseconds: 30_000_000) }
    }

    private func sendOffline() async {
        let list = offline
        offline = []
        for op in list { await perform(op) }
    }

    // SFTP doesn't make the folders of a new file
    private func makeParents(_ s: SFTPClient, _ base: String, _ p: String) async {
        let parent = Workspace.parent(p)
        guard !parent.isEmpty, !remoteDirs.contains(parent) else { return }
        var d = ""
        for c in parent.split(separator: "/") {
            d = d.isEmpty ? String(c) : d + "/" + c
            if remoteDirs.contains(d) { continue }
            try? await s.mkdir(base + "/" + d)              // fails if it's already there
            remoteDirs.insert(d)
        }
    }

    // Changes made on the iPad → the remote computer (in order)
    private func perform(_ op: RemoteFileOp) async {
        guard let base = folder, let h = connected else { return }
        guard let s = sftp else {
            offlineKey = key(h, base)
            offline.append(op)
            return
        }
        func abs(_ p: String) -> String { base + "/" + p }
        do {
            switch op {
            case .write(let p, let t):
                let b = Array(t.utf8)
                await makeParents(s, base, p)
                try await s.write(abs(p), b)
                index[p] = (UInt64(b.count), 0)
            case .upload(let p):
                let u = RemoteSession.mirrorURL(h).appendingPathComponent(p)
                let data = await Task.detached { (try? Data(contentsOf: u)) }.value
                guard let d = data else { return }
                await makeParents(s, base, p)
                try await s.write(abs(p), [UInt8](d))
                index[p] = (UInt64(d.count), 0)
            case .mkdir(let p):
                await makeParents(s, base, p)
                try await s.mkdir(abs(p))
                remoteDirs.insert(p)
            case .delete(let p):
                try await s.remove(abs(p))
                index[p] = nil
            case .deleteFolder(let p):
                _ = await capture("rm -rf -- \(RemoteSession.quote(abs(p)))")
                let prefix = p + "/"
                for k in index.keys where k.hasPrefix(prefix) { index[k] = nil }
                remoteDirs = remoteDirs.filter { $0 != p && !$0.hasPrefix(prefix) }
            case .rename(let a, let b):
                await makeParents(s, base, b)
                try await s.rename(abs(a), abs(b))
                if let v = index.removeValue(forKey: a) { index[b] = v }
                let prefix = a + "/"
                for k in index.keys where k.hasPrefix(prefix) {
                    index[b + "/" + String(k.dropFirst(prefix.count))] = index.removeValue(forKey: k)
                }
                for d in remoteDirs where d == a || d.hasPrefix(prefix) {
                    remoteDirs.remove(d)
                    remoteDirs.insert(b + String(d.dropFirst(a.count)))
                }
            }
        } catch {
            if sftp == nil || reconnecting {
                offlineKey = key(h, base)
                offline.append(op)
            } else {
                log?("[SSH] " + error.localizedDescription, .err)
            }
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
    func capture(_ command: String) async -> String {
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
        if running { sendInput(raw); return }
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
        // without the shell that stays open, cd is remembered here
        if shellFailed, line == "cd" || line.hasPrefix("cd ") {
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

    // Runs a line in the shell of the terminal (already shown in it)
    func run(_ command: String, file: String? = nil) {
        guard !running else { return }
        guard client != nil else {
            log?(reconnecting ? "Reconnecting to the computer: try again in a moment." : "Not connected.", .err)
            return
        }
        beginCommand()
        Task { await execute(command, file: file) }
    }

    private func beginCommand() {
        running = true
        stopCount = 0
        term?.inputPrompt = ""
        term?.submit = { line in
            DispatchQueue.main.async { MainActor.assumeIsolated { RemoteSession.shared.sendInput(line) } }
        }
    }

    private func execute(_ command: String, file: String?) async {
        await drainOps(20)
        var code: Int?
        // a terminal line on a Mac can't be longer than 1024 bytes: a longer command runs on its own
        let long = command.split(separator: "\n").contains { $0.utf8.count > 1000 }
        if !long, await ensureShell() {
            // another folder was opened: the shell goes there first
            if shellCwd != cwd { _ = await shellRun("cd " + RemoteTools.quote(cwd)) }
            code = await shellRun(command)
        } else if let c = client {
            code = await executeAlone(c, command)
        }
        // 130 = stopped with Ctrl-C
        if let c = code, c != 0, c != 130 { log?("exit code \(c)", .err) }
        channel = nil
        running = false
        term?.inputPrompt = nil
        term?.submit = nil
        if let f = file { finished(f, code) }
        await refreshFromRemote()
    }

    private func finished(_ f: String, _ code: Int?) {
        NotificationCenter.default.post(name: .programFinished, object: nil, userInfo: [
            "file": f, "success": code == 0, "error": code.map { $0 == 0 ? "" : "exit code \($0)" } ?? "stopped", "line": 0])
    }

    // one command, one session (a computer without a usual shell)
    private func executeAlone(_ c: SSHClient, _ command: String) async -> Int? {
        output.reset()
        let out = output
        do {
            let ch = try await c.openSession()
            channel = ch
            _ = await c.requestPTY(ch)
            ch.setHandler { e in out.handle(e) }
            if await c.exec(ch, "cd \(RemoteSession.quote(cwd)) 2>/dev/null; \(command)") { return await out.wait() }
            log?("The server refused to run the command.", .err)
        } catch {
            log?(error.localizedDescription, .err)
        }
        return nil
    }

    // MARK: The shell that stays open

    private var shellCwd: String?            // where it is now
    private var shellReady = false           // the first mark arrived

    private func shellRun(_ line: String) async -> Int? {
        guard let ch = shell, let io = shellIO else { return nil }
        return await withCheckedContinuation { (k: CheckedContinuation<Int?, Never>) in
            shellWaiter = k
            io.willRun(line)
            Task {
                do { try await ch.write(line + "\n") } catch {
                    log?(error.localizedDescription, .err)
                    endCommand(nil)
                }
            }
        }
    }

    private func ensureShell() async -> Bool {
        if shell != nil { return true }
        guard !shellFailed, let c = client else { return false }
        shellID += 1
        let id = shellID
        let queue = RemoteShellQueue { e in
            DispatchQueue.main.async { MainActor.assumeIsolated { RemoteSession.shared.shellEvents(e, id) } }
        }
        let io = RemoteShellIO(onLine: { queue.add(.line($0)) }, onPartial: { queue.add(.partial($0)) },
                               onReady: { queue.add(.ready($0, $1)) }, onClosed: { queue.add(.closed) })
        do {
            let login = await capture("echo $SHELL").trimmingCharacters(in: .whitespacesAndNewlines)
            let usual = ["bash", "zsh", "sh", "dash", "ksh", "ash"].contains((login as NSString).lastPathComponent)
            let ch = try await c.openSession()
            _ = await c.requestPTY(ch, cols: 200)
            ch.setHandler { e in io.handle(e) }
            // fish, csh… speak another language: bash (or sh) in their place
            let started = usual ? await c.request(ch, "shell") : await c.exec(ch, "sh -c 'command -v bash >/dev/null 2>&1 && exec bash -il; exec sh -i'")
            if started {
                shell = ch
                shellIO = io
                shellReady = false
                for l in RemoteShellIO.setup { try await ch.write(l + "\n") }
                let ok = await withCheckedContinuation { (k: CheckedContinuation<Int?, Never>) in
                    shellWaiter = k
                    Task {
                        try? await Task.sleep(nanoseconds: 15_000_000_000)
                        if self.shellID == id, !self.shellReady { self.endCommand(nil) }
                    }
                }
                if ok != nil { return true }
            }
            shell = nil
            shellIO = nil
            await ch.close()
        } catch {
            shell = nil
            shellIO = nil
        }
        if client != nil {
            shellFailed = true
            log?("This computer has no usual shell (bash, zsh, sh): every command runs on its own.", .info)
        }
        return false
    }

    fileprivate func shellEvents(_ events: [RemoteShellQueue.Event], _ id: Int) {
        guard id == shellID else { return }
        for e in events {
            switch e {
            case .line(let t): log?(t, .out)
            case .partial(let t): if running { term?.inputPrompt = t }
            case .ready(let code, let dir):
                if dir.hasPrefix("/") {
                    shellCwd = dir
                    // the first mark is the start of the shell, not the end of a command
                    if shellReady { cwd = dir }
                }
                shellReady = true
                endCommand(code)
            case .closed:
                shell = nil
                shellIO = nil
                shellCwd = nil
                shellReady = false
                if running { log?("The remote shell was closed.", .info) }
                endCommand(nil)
            }
        }
    }

    private func endCommand(_ code: Int?) {
        let w = shellWaiter
        shellWaiter = nil
        w?.resume(returning: code)
    }

    func sendInput(_ line: String) {
        guard let ch = shell ?? channel else { return }
        term?.inputPrompt = ""
        Task { try? await ch.write(line + "\n") }
    }

    // Ctrl-D: the end of the input
    func sendEOF() {
        guard running, let ch = shell ?? channel else { return }
        Task { try? await ch.write([4]) }
    }

    // Ctrl-C; again: Ctrl-\ (SIGQUIT); again: the shell is closed with what runs in it
    func stop() {
        guard running else { return }
        stopCount += 1
        if let ch = shell {
            let n = stopCount
            Task {
                if n >= 3 { await ch.close(); shellClosedHere() } else { try? await ch.write([n == 1 ? 3 : 0x1C]) }
            }
            return
        }
        guard let ch = channel else { return }
        log?("^C", .out)
        Task {
            await ch.interrupt()
            try? await Task.sleep(nanoseconds: 800_000_000)
            await ch.close()
        }
    }

    private func shellClosedHere() {
        shell = nil
        shellIO = nil
        shellCwd = nil
        shellReady = false
        shellID += 1
        log?("The remote shell was closed: the next command opens a new one.", .info)
        endCommand(nil)
    }

    // MARK: The languages of the computer

    private func loadTools(_ h: RemoteHost) {
        let all = UserDefaults.standard.dictionary(forKey: toolsKey) as? [String: [[String]]] ?? [:]
        tools = (all[h.label] ?? []).compactMap { $0.count == 3 ? RemoteTool(name: $0[0], path: $0[1], version: $0[2]) : nil }
        toolsKnown = !tools.isEmpty
    }

    func detectTools() async {
        guard let h = connected, client != nil, !detecting else { return }
        detecting = true
        let r = RemoteTools.parse(await capture(RemoteTools.probeCommand))
        detecting = false
        guard connected?.id == h.id, !r.os.isEmpty else { return }       // Windows, or the connection was lost
        tools = r.tools
        os = r.os
        toolsKnown = true
        var all = UserDefaults.standard.dictionary(forKey: toolsKey) as? [String: [[String]]] ?? [:]
        all[h.label] = r.tools.map { [$0.name, $0.path, $0.version] }
        UserDefaults.standard.set(all, forKey: toolsKey)
    }

    // "Python: python3 3.11.2" for each language found
    var languages: [(String, [RemoteTool])] {
        RemoteTools.groups.compactMap { g in
            let l = g.1.compactMap { n in tools.first { $0.name == n } }
            return l.isEmpty ? nil : (g.0, l)
        }
    }

    // MARK: Run the open file on the remote computer

    // code-runner.executorMap of settings.json: extension or language → command
    nonisolated static var executorMap: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "remote.executorMap") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "remote.executorMap") }
    }

    nonisolated static func canRun(_ file: String) -> Bool {
        RemoteTools.canRun(file, language: SyntaxLanguage.of(file).rawValue, custom: executorMap)
    }

    private func runCommand(_ rel: String) -> RemoteTools.Command {
        guard let ws = ws, let base = folder else { return .unknown }
        return RemoteTools.command(for: rel, language: SyntaxLanguage.of(rel).rawValue,
                                   have: toolsKnown ? Set(tools.map(\.name)) : nil, custom: RemoteSession.executorMap,
                                   files: Set(ws.names + ws.documents), root: base, text: { ws.readText($0) })
    }

    // The folder is sent first, then the file runs in its own folder
    func runFile(_ rel: String) {
        guard let base = folder, !running else { return }
        guard client != nil else { run(""); return }
        guard copyIsOpen else {
            log?("The open folder is on the iPad, not on \(connected?.host ?? "the computer"): open the remote folder again (Open Folder… in the remote menu), or close the connection to run it here.", .err)
            finished(rel, 127)
            return
        }
        ws?.flush()
        beginCommand()
        Task {
            await drainOps(20)
            await uploadNewFiles()
            var c = runCommand(rel)
            if case .missing = c {
                // maybe it was installed after the last look
                await detectTools()
                c = runCommand(rel)
            }
            switch c {
            case .run(let cmd):
                let parent = Workspace.parent(rel)
                let dir = parent.isEmpty ? base : base + "/" + parent
                let line = dir == cwd ? cmd : "cd \(RemoteTools.quote(dir)) && \(cmd)"
                log?(prompt + line, .cmd)
                await execute(line, file: rel)
            case .missing(let what):
                failRun(rel, "\(what) isn't installed on \(connected?.host ?? "the computer"): install it there and run again, or set the command for .\(Workspace.ext(rel)) in code-runner.executorMap (settings.json).")
            case .unknown:
                failRun(rel, "There is no command to run \(Workspace.displayName(rel)): set one in code-runner.executorMap (settings.json).")
            }
        }
    }

    private func failRun(_ rel: String, _ message: String) {
        log?(message, .err)
        running = false
        term?.inputPrompt = nil
        term?.submit = nil
        finished(rel, 127)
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

// The changes waiting to be sent, and how many there were (to know that something changed meanwhile)
final class RemoteOpCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting = 0
    private var all = 0
    func add() { lock.lock(); waiting += 1; all += 1; lock.unlock() }
    func done() { lock.lock(); waiting = max(0, waiting - 1); lock.unlock() }
    var pending: Int { lock.lock(); defer { lock.unlock() }; return waiting }
    var total: Int { lock.lock(); defer { lock.unlock() }; return all }
}

// What the shell says, brought to the main thread in groups (a program can print thousands of lines a second)
final class RemoteShellQueue: @unchecked Sendable {
    enum Event { case line(String), partial(String), ready(Int, String), closed }
    private let lock = NSLock()
    private var events: [Event] = []
    private var scheduled = false
    private let deliver: @Sendable ([Event]) -> Void

    init(_ deliver: @escaping @Sendable ([Event]) -> Void) { self.deliver = deliver }

    func add(_ e: Event) {
        lock.lock()
        events.append(e)
        // more than what the terminal keeps: the oldest lines go
        if events.count > 8000 {
            var drop = 4000
            events.removeAll { if case .line = $0, drop > 0 { drop -= 1; return true } else { return false } }
        }
        let first = !scheduled
        scheduled = true
        lock.unlock()
        guard first else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { [self] in
            lock.lock()
            let l = events
            events = []
            scheduled = false
            lock.unlock()
            deliver(l)
        }
    }
}
