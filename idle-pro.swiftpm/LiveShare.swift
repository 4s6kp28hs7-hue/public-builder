import SwiftUI
import Network
import Combine
import Darwin

// MARK: - Aula live (Live Share on the local network)
// One iPad shares its folder ("Share"): the others on the same Wi-Fi see it (Bonjour) and join with a
// 4-digit code. Everybody edits the same files at the same time: every change is an operation
// (insert / delete) that the host puts in order and sends to all; concurrent changes are transformed
// (operational transformation, the same idea as Google Docs), so all copies end up identical.
// The cursors of the others are shown on their line, and you can follow someone (the teacher).

// MARK: Operations on the text (positions and lengths in UTF-16, like NSString)

enum LiveOp: Equatable {
    case ins(Int, String)
    case del(Int, Int)
}

enum LiveOT {
    static func len(_ s: String) -> Int { (s as NSString).length }

    static func apply(_ ops: [LiveOp], to text: String) -> String {
        let m = NSMutableString(string: text)
        for op in ops {
            switch op {
            case .ins(let p, let s):
                if p >= 0 && p <= m.length { m.insert(s, at: p) }
            case .del(let p, let n):
                if p >= 0 && n > 0 && p + n <= m.length { m.deleteCharacters(in: NSRange(location: p, length: n)) }
            }
        }
        return m as String
    }

    // the change from a to b as one delete + one insert (common start and end skipped)
    static func diff(_ a: String, _ b: String) -> [LiveOp] {
        let x = a as NSString, y = b as NSString
        let xl = x.length, yl = y.length
        var p = 0
        while p < xl && p < yl && x.character(at: p) == y.character(at: p) { p += 1 }
        var s = 0
        while s < xl - p && s < yl - p && x.character(at: xl - 1 - s) == y.character(at: yl - 1 - s) { s += 1 }
        var out: [LiveOp] = []
        if xl - p - s > 0 { out.append(.del(p, xl - p - s)) }
        if yl - p - s > 0 { out.append(.ins(p, y.substring(with: NSRange(location: p, length: yl - p - s)))) }
        return out
    }

    private static func clean(_ l: [LiveOp]) -> [LiveOp] {
        l.filter { op in
            switch op {
            case .ins(_, let s): return !s.isEmpty
            case .del(_, let n): return n > 0
            }
        }
    }

    // a (a client's) and b (already applied by the host) were made on the same text:
    // a' applies after b, b' after a. On a tie the host's operation goes first.
    static func transform(_ a: [LiveOp], _ b: [LiveOp]) -> ([LiveOp], [LiveOp]) {
        if a.isEmpty || b.isEmpty { return (a, b) }
        if a.count > 1 {
            let (a0, b1) = transform([a[0]], b)
            let (rest, b2) = transform(Array(a.dropFirst()), b1)
            return (a0 + rest, b2)
        }
        if b.count > 1 {
            let (a1, b0) = transform(a, [b[0]])
            let (a2, rest) = transform(a1, Array(b.dropFirst()))
            return (a2, b0 + rest)
        }
        return one(a[0], b[0])
    }

    private static func one(_ a: LiveOp, _ b: LiveOp) -> ([LiveOp], [LiveOp]) {
        switch (a, b) {
        case let (.ins(pa, sa), .ins(pb, sb)):
            if pa < pb { return ([a], [.ins(pb + len(sa), sb)]) }
            return ([.ins(pa + len(sb), sa)], [b])
        case let (.ins(pa, sa), .del(pb, nb)):
            let la = len(sa)
            if pa <= pb { return ([a], [.del(pb + la, nb)]) }
            if pa >= pb + nb { return ([.ins(pa - nb, sa)], [b]) }
            return ([.ins(pb, sa)], clean([.del(pb, pa - pb), .del(pb + la, nb - (pa - pb))]))
        case let (.del(pa, na), .ins(pb, sb)):
            let lb = len(sb)
            if pb <= pa { return ([.del(pa + lb, na)], [b]) }
            if pb >= pa + na { return ([a], [.ins(pb - na, sb)]) }
            return (clean([.del(pa, pb - pa), .del(pa + lb, na - (pb - pa))]), [.ins(pa, sb)])
        case let (.del(pa, na), .del(pb, nb)):
            if pa + na <= pb { return ([a], [.del(pb - na, nb)]) }
            if pb + nb <= pa { return ([.del(pa - nb, na)], [b]) }
            let ov = min(pa + na, pb + nb) - max(pa, pb)
            let m = min(pa, pb)
            return (clean([.del(m, na - ov)]), clean([.del(m, nb - ov)]))
        }
    }

    static func encode(_ ops: [LiveOp]) -> [[Any]] {
        ops.map { op in
            switch op {
            case .ins(let p, let s): return ["i", p, s]
            case .del(let p, let n): return ["d", p, n]
            }
        }
    }

    static func decode(_ value: Any?) -> [LiveOp] {
        (value as? [[Any]] ?? []).compactMap { a in
            guard a.count == 3, let k = a[0] as? String, let p = (a[1] as? NSNumber)?.intValue else { return nil }
            if k == "i", let s = a[2] as? String { return .ins(p, s) }
            if k == "d", let n = (a[2] as? NSNumber)?.intValue { return .del(p, n) }
            return nil
        }
    }
}

// MARK: The connection (JSON messages with a 4-byte length in front)

final class LiveLink: @unchecked Sendable {
    let conn: NWConnection
    var id = ""
    var name = ""
    private var buffer: [UInt8] = []
    private var closed = false
    var onMessage: (([String: Any]) -> Void)?
    var onClose: (() -> Void)?

    init(_ c: NWConnection) { conn = c }

    func start() {
        conn.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.finish()
            default: break
            }
        }
        conn.start(queue: .main)
        receive()
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self = self else { return }
            if let d = data, !d.isEmpty {
                self.buffer += [UInt8](d)
                self.parse()
            }
            if done || err != nil {
                self.finish()
                return
            }
            self.receive()
        }
    }

    private func parse() {
        while buffer.count >= 4 {
            let n = Int(buffer[0]) << 24 | Int(buffer[1]) << 16 | Int(buffer[2]) << 8 | Int(buffer[3])
            guard n >= 0, buffer.count >= 4 + n else { return }
            let body = Data(buffer[4..<(4 + n)])
            buffer.removeFirst(4 + n)
            if let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] { onMessage?(o) }
        }
    }

    func send(_ o: [String: Any]) {
        guard !closed, let d = try? JSONSerialization.data(withJSONObject: o) else { return }
        let n = d.count
        var frame = Data([UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)])
        frame.append(d)
        conn.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        conn.cancel()
        onClose?()
    }

    func close() { finish() }
}

// MARK: The session

enum LiveRole { case none, host, guest }

struct LiveParticipant: Identifiable, Equatable {
    let id: String
    var name: String
    var color: UInt32
    var file: String
    var line: Int
}

struct LiveSession: Identifiable, Hashable {
    let name: String
    let endpoint: NWEndpoint
    var id: String { name }
}

@MainActor
final class LiveShare: ObservableObject {
    static let shared = LiveShare()
    static let serviceType = "_idlepro._tcp"
    static let colors: [UInt32] = [0x4FA3F7, 0xF48771, 0x89D185, 0xCCA700, 0xB180D7, 0x4EC9B0, 0xF14C4C, 0xE37933]

    @Published private(set) var role: LiveRole = .none
    @Published private(set) var code = ""
    @Published private(set) var address = ""
    @Published private(set) var participants: [LiveParticipant] = []
    @Published private(set) var sessions: [LiveSession] = []
    @Published private(set) var status: String?
    @Published private(set) var readOnly = false               // guest: the host doesn't allow editing
    @Published private(set) var sessionTitle = ""
    @Published var following: String? {
        didSet { if following != nil { followNow() } }
    }
    @Published var allowEditing = true {
        didSet { if role == .host, oldValue != allowEditing { broadcastPeople() } }
    }
    @Published var name: String {
        didSet { UserDefaults.standard.set(name, forKey: "live.name") }
    }

    weak var ws: Workspace?
    weak var editor: EditorController?
    var openFile: ((String, Int?) -> Void)?
    private(set) var myID = "host"

    private struct ServerDoc { var text: String; var version: Int; var history: [(Int, [LiveOp])] }
    private struct ClientDoc { var version: Int; var inflight: [LiveOp]?; var base: String }

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var links: [String: LiveLink] = [:]        // host: the guests
    private var waiting: [LiveLink] = []                // host: connected, before "hello"
    private var hostLink: LiveLink?                     // guest: the host
    private var server: [String: ServerDoc] = [:]
    private var docs: [String: ClientDoc] = [:]
    private var known: Set<String> = []                 // host: the files the guests have
    private var treeWork: DispatchWorkItem?
    private var cursorSub: AnyCancellable?
    private var nextGuest = 1

    var isActive: Bool { role != .none }

    private init() {
        name = UserDefaults.standard.string(forKey: "live.name") ?? "iPad"
        NotificationCenter.default.addObserver(forName: .workspaceTextChanged, object: nil, queue: .main) { n in
            let file = n.object as? String ?? ""
            MainActor.assumeIsolated { LiveShare.shared.localChange(file) }
        }
    }

    private func notify(_ s: String) { ws?.notice = s }

    // MARK: Looking for sessions (Bonjour)

    func startBrowsing() {
        guard browser == nil, role == .none else { return }
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let b = NWBrowser(for: .bonjour(type: LiveShare.serviceType, domain: nil), using: params)
        b.browseResultsChangedHandler = { results, _ in
            let list: [LiveSession] = results.compactMap { r in
                if case let .service(name, _, _, _) = r.endpoint { return LiveSession(name: name, endpoint: r.endpoint) }
                return nil
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { LiveShare.shared.sessions = list.sorted { $0.name < $1.name } }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
        sessions = []
    }

    // MARK: Host

    func startHosting() {
        guard role == .none, let ws = ws else { return }
        if RemoteSession.shared.isConnected {
            notify("Close the SSH connection before sharing: Aula live shares a folder of this iPad.")
            return
        }
        stopBrowsing()
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let l = try NWListener(using: params)
            l.service = NWListener.Service(name: "\(name) · \(ws.folderTitle)", type: LiveShare.serviceType)
            l.newConnectionHandler = { c in
                DispatchQueue.main.async { MainActor.assumeIsolated { LiveShare.shared.accept(c) } }
            }
            l.stateUpdateHandler = { s in
                DispatchQueue.main.async { MainActor.assumeIsolated { LiveShare.shared.listenerChanged(s) } }
            }
            l.start(queue: .main)
            listener = l
        } catch {
            notify("Can't start sharing: \(error.localizedDescription)")
            return
        }
        code = String(format: "%04d", Int.random(in: 0...9999))
        role = .host
        myID = "host"
        sessionTitle = ws.folderTitle
        server = [:]
        known = Set(ws.names.filter(Workspace.isText))
        participants = [LiveParticipant(id: "host", name: name, color: LiveShare.colors[0],
                                        file: ws.activeName ?? "", line: editor?.cursor.line ?? 1)]
        ws.remoteOps = { op in
            DispatchQueue.main.async { MainActor.assumeIsolated { LiveShare.shared.hostFileOp(op) } }
        }
        observeCursor()
    }

    private func listenerChanged(_ s: NWListener.State) {
        switch s {
        case .ready:
            let port = listener?.port?.rawValue ?? 0
            address = "\(LiveShare.localIPv4() ?? "this iPad"):\(port)"
        case .failed(let e):
            notify("Sharing stopped: \(e.localizedDescription)")
            stop()
        default:
            break
        }
    }

    private func accept(_ c: NWConnection) {
        let link = LiveLink(c)
        waiting.append(link)
        link.onMessage = { [weak link] m in
            guard let link = link else { return }
            MainActor.assumeIsolated { LiveShare.shared.hostReceive(link, m) }
        }
        link.onClose = { [weak link] in
            guard let link = link else { return }
            MainActor.assumeIsolated { LiveShare.shared.guestLeft(link) }
        }
        link.start()
    }

    private func guestLeft(_ link: LiveLink) {
        waiting.removeAll { $0 === link }
        guard !link.id.isEmpty, links.removeValue(forKey: link.id) != nil else { return }
        participants.removeAll { $0.id == link.id }
        if following == link.id { following = nil }
        broadcastPeople()
    }

    private func serverDoc(_ f: String) -> ServerDoc {
        if let d = server[f] { return d }
        let d = ServerDoc(text: ws?.readText(f) ?? "", version: 0, history: [])
        server[f] = d
        return d
    }

    private func hostReceive(_ link: LiveLink, _ m: [String: Any]) {
        guard role == .host, let ws = ws else { return }
        switch m["t"] as? String {
        case "hello":
            guard (m["code"] as? String) == code else {
                link.send(["t": "denied", "reason": "Wrong session code."])
                link.close()
                return
            }
            let id = "g\(nextGuest)"
            nextGuest += 1
            link.id = id
            link.name = (m["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Guest"
            waiting.removeAll { $0 === link }
            links[id] = link
            participants.append(LiveParticipant(id: id, name: link.name,
                                                color: LiveShare.colors[(nextGuest - 1) % LiveShare.colors.count],
                                                file: "", line: 1))
            ws.flush(sync: true)
            var files: [String: String] = [:]
            var versions: [String: Int] = [:]
            for f in ws.names where Workspace.isText(f) {
                let d = serverDoc(f)
                files[f] = d.text
                versions[f] = d.version
            }
            known.formUnion(files.keys)
            link.send(["t": "welcome", "id": id, "title": ws.folderTitle, "host": name,
                       "files": files, "versions": versions, "allowEditing": allowEditing])
            broadcastPeople()
            notify("\(link.name) joined the session.")
        case "op":
            guard allowEditing, let f = m["file"] as? String else { return }
            var d = serverDoc(f)
            let base = (m["base"] as? NSNumber)?.intValue ?? 0
            var ops = LiveOT.decode(m["ops"])
            if let first = d.history.first, base < first.0 - 1 {
                // too old (the history is kept short): the guest gets the file again
                link.send(["t": "resync", "file": f, "text": d.text, "v": d.version])
                return
            }
            for (v, h) in d.history where v > base { ops = LiveOT.transform(ops, h).0 }
            d.text = LiveOT.apply(ops, to: d.text)
            d.version += 1
            d.history.append((d.version, ops))
            if d.history.count > 400 { d.history.removeFirst(d.history.count - 400) }
            server[f] = d
            setText(f, d.text)
            broadcast(["t": "op", "file": f, "v": d.version, "ops": LiveOT.encode(ops), "origin": link.id])
        case "cursor":
            if let i = participants.firstIndex(where: { $0.id == link.id }) {
                participants[i].file = m["file"] as? String ?? ""
                participants[i].line = (m["line"] as? NSNumber)?.intValue ?? 1
                broadcastPeople()
                if following == link.id { followNow() }
            }
        case "fs":
            guard allowEditing else { return }
            hostPerform(m)
        case "bye":
            link.close()
        default:
            break
        }
    }

    // A change made on the host's own editor
    private func hostLocalChange(_ f: String) {
        guard let ws = ws else { return }
        var d = serverDoc(f)
        let now = ws.readText(f)
        let ops = LiveOT.diff(d.text, now)
        guard !ops.isEmpty else { return }
        d.text = now
        d.version += 1
        d.history.append((d.version, ops))
        if d.history.count > 400 { d.history.removeFirst(d.history.count - 400) }
        server[f] = d
        broadcast(["t": "op", "file": f, "v": d.version, "ops": LiveOT.encode(ops), "origin": "host"])
    }

    // The files of the folder changed (new, deleted, renamed): the guests get the new list
    private func hostFileOp(_ op: RemoteFileOp) {
        switch op {
        case .write(let p, _):
            if !known.contains(p) { scheduleTree() }
        case .delete(let p):
            server[p] = nil
            scheduleTree()
        case .rename(let a, _):
            server[a] = nil
            let prefix = a + "/"
            for k in server.keys where k.hasPrefix(prefix) { server[k] = nil }
            scheduleTree()
        case .deleteFolder, .mkdir, .upload:
            scheduleTree()
        }
    }

    // a guest created, deleted or renamed something: done on the host's folder
    private func hostPerform(_ m: [String: Any]) {
        guard let ws = ws, let p = m["path"] as? String, !p.contains("..") else { return }
        switch m["op"] as? String {
        case "create":
            if !ws.names.contains(p) { ws.applyPythonWrites([p: m["text"] as? String ?? ""]) }
        case "delete":
            ws.delete(p)
        case "deleteFolder":
            ws.deleteFolder(p)
        case "mkdir":
            ws.newFolder(named: Workspace.displayName(p), in: Workspace.parent(p))
        case "rename":
            guard let to = m["to"] as? String, !to.contains("..") else { return }
            if ws.folders.contains(p) {
                ws.renameFolder(p, to: Workspace.displayName(to))
            } else if Workspace.parent(p) == Workspace.parent(to) {
                ws.rename(p, to: Workspace.displayName(to))
            } else {
                ws.move(p, to: Workspace.parent(to))
            }
        default:
            break
        }
        scheduleTree()
    }

    private func scheduleTree() {
        treeWork?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated { LiveShare.shared.broadcastTree() } }
        treeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    private func broadcastTree() {
        guard role == .host, let ws = ws else { return }
        let names = Set(ws.names.filter(Workspace.isText))
        var added: [String: String] = [:]
        var versions: [String: Int] = [:]
        for f in names.subtracting(known) {
            let d = serverDoc(f)
            added[f] = d.text
            versions[f] = d.version
        }
        let removed = Array(known.subtracting(names))
        known = names
        guard !added.isEmpty || !removed.isEmpty else { return }
        broadcast(["t": "tree", "added": added, "versions": versions, "removed": removed])
    }

    private func broadcast(_ m: [String: Any]) {
        for (_, l) in links { l.send(m) }
    }

    private func broadcastPeople() {
        guard role == .host else { return }
        let list: [[Any]] = participants.map { [$0.id, $0.name, Int($0.color), $0.file, $0.line] }
        broadcast(["t": "people", "list": list, "allowEditing": allowEditing])
    }

    // MARK: Guest

    func join(_ s: LiveSession, code: String) {
        connect(to: s.endpoint, code: code, title: s.name)
    }

    // "192.168.1.20:51234"
    func join(address: String, code: String) {
        let t = address.trimmingCharacters(in: .whitespaces)
        guard let colon = t.lastIndex(of: ":"), let p = UInt16(t[t.index(after: colon)...]),
              let port = NWEndpoint.Port(rawValue: p) else {
            notify("Write the address like 192.168.1.20:51234 (it's shown on the host's screen).")
            return
        }
        let host = String(t[..<colon])
        connect(to: .hostPort(host: NWEndpoint.Host(host), port: port), code: code, title: t)
    }

    private func connect(to endpoint: NWEndpoint, code: String, title: String) {
        guard role == .none else { return }
        if RemoteSession.shared.isConnected {
            notify("Close the SSH connection before joining a session.")
            return
        }
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let link = LiveLink(NWConnection(to: endpoint, using: params))
        hostLink = link
        link.onMessage = { m in MainActor.assumeIsolated { LiveShare.shared.guestReceive(m) } }
        link.onClose = { MainActor.assumeIsolated { LiveShare.shared.hostGone() } }
        link.start()
        link.send(["t": "hello", "name": name, "code": code])
        status = "Joining \(title)…"
    }

    private func hostGone() {
        guard hostLink != nil else { return }
        let wasIn = role == .guest
        hostLink = nil
        status = nil
        if wasIn {
            notify("The session ended (the host stopped sharing or the connection was lost).")
            leaveCleanUp()
        } else {
            notify("Can't join: the session isn't reachable.")
        }
    }

    private func guestReceive(_ m: [String: Any]) {
        guard let ws = ws else { return }
        switch m["t"] as? String {
        case "denied":
            notify("Can't join: \(m["reason"] as? String ?? "refused").")
            status = nil
            let l = hostLink
            hostLink = nil
            l?.close()
        case "welcome":
            stopBrowsing()
            myID = m["id"] as? String ?? "guest"
            sessionTitle = (m["title"] as? String ?? "Session") + " — " + (m["host"] as? String ?? "")
            readOnly = !((m["allowEditing"] as? Bool) ?? true)
            let files = m["files"] as? [String: String] ?? [:]
            let versions = m["versions"] as? [String: Int] ?? [:]
            // a temporary copy: in Caches (hidden), not in the app's folder of Files
            let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("LiveShare", isDirectory: true)
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            docs = [:]
            for (p, t) in files where !p.contains("..") {
                let u = dir.appendingPathComponent(p)
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                Workspace.coordWrite(t, to: u)
                docs[p] = ClientDoc(version: versions[p] ?? 0, inflight: nil, base: t)
            }
            ws.remoteOps = nil
            ws.openMirror(dir, title: (m["title"] as? String ?? "Session") + " [Aula live]")
            ws.remoteOps = { op in
                DispatchQueue.main.async { MainActor.assumeIsolated { LiveShare.shared.guestFileOp(op) } }
            }
            role = .guest
            status = nil
            observeCursor()
        case "op":
            guestApply(m)
        case "people":
            readOnly = !((m["allowEditing"] as? Bool) ?? true)
            participants = (m["list"] as? [[Any]] ?? []).compactMap { a in
                guard a.count == 5, let id = a[0] as? String, let n = a[1] as? String else { return nil }
                return LiveParticipant(id: id, name: n, color: UInt32((a[2] as? NSNumber)?.intValue ?? 0x4FA3F7),
                                       file: a[3] as? String ?? "", line: (a[4] as? NSNumber)?.intValue ?? 1)
            }
            if let f = following, !participants.contains(where: { $0.id == f }) { following = nil }
            if following != nil { followNow() }
        case "tree":
            let added = m["added"] as? [String: String] ?? [:]
            let versions = m["versions"] as? [String: Int] ?? [:]
            let removed = m["removed"] as? [String] ?? []
            var writes: [String: String] = [:]
            var pushLocal: [String] = []
            for (p, t) in added where !p.contains("..") {
                docs[p] = ClientDoc(version: versions[p] ?? 0, inflight: nil, base: t)
                if ws.names.contains(p) { pushLocal.append(p) } else { writes[p] = t }
            }
            for p in removed { docs[p] = nil }
            ws.applyRemoteChanges(writes: writes, deletes: removed.filter { ws.names.contains($0) })
            for p in pushLocal { guestLocalChange(p) }
        case "resync":
            guard let f = m["file"] as? String, let t = m["text"] as? String else { return }
            docs[f] = ClientDoc(version: (m["v"] as? NSNumber)?.intValue ?? 0, inflight: nil, base: t)
            setText(f, t)
        case "end":
            notify("The host ended the session.")
            leaveCleanUp()
        default:
            break
        }
    }

    private func guestApply(_ m: [String: Any]) {
        guard let ws = ws, let f = m["file"] as? String, var d = docs[f] else { return }
        let v = (m["v"] as? NSNumber)?.intValue ?? 0
        let ops = LiveOT.decode(m["ops"])
        if (m["origin"] as? String) == myID {
            // the host confirmed my change: the next one can go
            d.inflight = nil
            d.version = v
            docs[f] = d
            guestLocalChange(f)
            return
        }
        let local = ws.readText(f)
        if let inflight = d.inflight {
            let (mine, theirs) = LiveOT.transform(inflight, ops)
            let buffer = LiveOT.diff(d.base, local)
            let (_, theirs2) = LiveOT.transform(buffer, theirs)
            d.base = LiveOT.apply(theirs, to: d.base)
            d.inflight = mine
            d.version = v
            docs[f] = d
            setText(f, LiveOT.apply(theirs2, to: local))
        } else {
            let t = LiveOT.apply(ops, to: local)
            d.base = t
            d.version = v
            docs[f] = d
            setText(f, t)
        }
    }

    // A change made on this iPad, as a guest: sent if nothing is waiting for the host's answer
    private func guestLocalChange(_ f: String) {
        guard let ws = ws, let link = hostLink, var d = docs[f], d.inflight == nil, !readOnly else { return }
        let local = ws.readText(f)
        let ops = LiveOT.diff(d.base, local)
        guard !ops.isEmpty else { return }
        d.inflight = ops
        d.base = local
        docs[f] = d
        link.send(["t": "op", "file": f, "base": d.version, "ops": LiveOT.encode(ops)])
    }

    private func guestFileOp(_ op: RemoteFileOp) {
        guard let link = hostLink else { return }
        switch op {
        case .write(let p, let t):
            if docs[p] == nil { link.send(["t": "fs", "op": "create", "path": p, "text": t]) }
        case .mkdir(let p):
            link.send(["t": "fs", "op": "mkdir", "path": p])
        case .delete(let p):
            docs[p] = nil
            link.send(["t": "fs", "op": "delete", "path": p])
        case .deleteFolder(let p):
            link.send(["t": "fs", "op": "deleteFolder", "path": p])
        case .rename(let a, let b):
            docs[a] = nil
            link.send(["t": "fs", "op": "rename", "path": a, "to": b])
        case .upload:
            break                                 // only text goes through the session
        }
    }

    // MARK: Both

    private func localChange(_ f: String) {
        switch role {
        case .host: hostLocalChange(f)
        case .guest: guestLocalChange(f)
        case .none: break
        }
    }

    // the text of a file changes in the folder and in the editor (the cursor stays where it is)
    private func setText(_ f: String, _ t: String) {
        guard let ws = ws, ws.readText(f) != t else { return }
        ws.binding(for: f).wrappedValue = t
    }

    private func observeCursor() {
        guard let ws = ws, let ed = editor else { return }
        cursorSub = Publishers.CombineLatest(ws.$activeName, ed.cursor.$line)
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { file, line in
                MainActor.assumeIsolated { LiveShare.shared.myCursor(file ?? "", line) }
            }
    }

    private func myCursor(_ file: String, _ line: Int) {
        switch role {
        case .host:
            if let i = participants.firstIndex(where: { $0.id == "host" }),
               participants[i].file != file || participants[i].line != line {
                participants[i].file = file
                participants[i].line = line
                broadcastPeople()
            }
        case .guest:
            hostLink?.send(["t": "cursor", "file": file, "line": line])
        case .none:
            break
        }
    }

    // Follow: the file and the line of the person followed
    private func followNow() {
        guard let id = following, let p = participants.first(where: { $0.id == id }), !p.file.isEmpty else { return }
        if ws?.activeName != p.file || abs((editor?.cursor.line ?? 0) - p.line) > 3 {
            openFile?(p.file, p.line)
        }
    }

    // the others' cursors, next to their line
    func notes(for file: String) -> [Int: InlineNote] {
        var out: [Int: InlineNote] = [:]
        for p in participants where p.id != myID && p.file == file {
            let t = (out[p.line].map { $0.text + "  " } ?? "") + "● " + p.name
            out[p.line] = InlineNote(text: t, color: p.color)
        }
        return out
    }

    // "Stop Collaboration Session" / "Leave Collaboration Session"
    func stop() {
        switch role {
        case .host:
            broadcast(["t": "end"])
            for (_, l) in links { l.close() }
            for l in waiting { l.close() }
            links = [:]
            waiting = []
            listener?.cancel()
            listener = nil
            ws?.remoteOps = nil
            server = [:]
            role = .none
            participants = []
            following = nil
            cursorSub = nil
            address = ""
        case .guest:
            hostLink?.send(["t": "bye"])
            let l = hostLink
            hostLink = nil
            l?.close()
            leaveCleanUp()
        case .none:
            let l = hostLink
            hostLink = nil
            l?.close()
            status = nil
        }
    }

    private func leaveCleanUp() {
        role = .none
        docs = [:]
        participants = []
        following = nil
        readOnly = false
        cursorSub = nil
        status = nil
        ws?.leaveMirror()
    }

    // MARK: The address of this iPad on the Wi-Fi (to join by hand)

    static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var found: String?
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let ifa = cur.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: ifa.ifa_name)
                if name == "en0" || (found == nil && name.hasPrefix("en")) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                                   nil, 0, NI_NUMERICHOST) == 0 {
                        found = String(cString: host)
                        if name == "en0" { break }
                    }
                }
            }
            p = ifa.ifa_next
        }
        return found
    }
}

// MARK: - The view (like the Live Share view of VS Code)

struct LiveSharePanel: View {
    @ObservedObject var live: LiveShare
    @State private var joining: LiveSession?
    @State private var joinCode = ""
    @State private var manualAddress = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("AULA LIVE").font(.system(size: 11)).foregroundStyle(VS.fg)
                Spacer()
            }
            .padding(.leading, 20).padding(.trailing, 8)
            .frame(height: VS.titleBarHeight)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch live.role {
                    case .none: start
                    case .host: hosting
                    case .guest: guest
                    }
                }
                .padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 12)
            }
        }
        .onAppear { if live.role == .none { live.startBrowsing() } }
        .onDisappear { live.stopBrowsing() }
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
    }

    private func field(_ prompt: String, _ text: Binding<String>, numbers: Bool = false) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundStyle(Color(hex: 0x989898)))
            .font(.system(size: 13)).foregroundStyle(VS.fg)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .keyboardType(numbers ? .numberPad : .default)
            .padding(.horizontal, 6).frame(height: 26)
            .background(VS.input)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
            .agentField("liveShare.field:" + prompt, prompt, text: text)
    }

    // MARK: Not in a session

    @ViewBuilder private var start: some View {
        Text("Edit the same files together with the iPads and Macs on this Wi-Fi, live: everyone sees the others' cursors, and can follow the teacher.")
            .font(.system(size: 12)).foregroundStyle(VS.descFg)
            .fixedSize(horizontal: false, vertical: true)
        label("YOUR NAME")
        field("Name", $live.name)
        VSButton(title: "Share", wide: true) { live.startHosting() }
        if let s = live.status {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(VS.fg)
                Text(s).font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
        }
        label("SESSIONS ON THIS NETWORK")
        if live.sessions.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(VS.fg)
                Text("Looking for sessions…").font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
        }
        ForEach(live.sessions) { s in
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    joining = joining == s ? nil : s
                    joinCode = ""
                } label: {
                    HStack(spacing: 8) {
                        Codicon(.liveShare, size: 16, color: VS.fg)
                        Text(s.name).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .agentControl("liveShare.session:" + s.name, "Session “\(s.name)” on this Wi-Fi (opens the code field to join)",
                              selected: joining == s) {
                    joining = joining == s ? nil : s
                    joinCode = ""
                }
                if joining == s {
                    HStack(spacing: 6) {
                        field("Session code (4 digits)", $joinCode, numbers: true)
                        VSButton(title: "Join", enabled: joinCode.count == 4) { live.join(s, code: joinCode) }
                    }
                }
            }
        }
        label("JOIN BY ADDRESS")
        field("192.168.1.20:51234", $manualAddress)
        HStack(spacing: 6) {
            field("Session code", $joinCode, numbers: true)
            VSButton(title: "Join", enabled: !manualAddress.isEmpty && joinCode.count == 4) {
                live.join(address: manualAddress, code: joinCode)
            }
        }
    }

    // MARK: Sharing

    @ViewBuilder private var hosting: some View {
        label("SHARING")
        Text(live.sessionTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
        VStack(alignment: .leading, spacing: 4) {
            Text("Session code").font(.system(size: 12)).foregroundStyle(VS.descFg)
            Text(live.code).font(.system(size: 34, weight: .bold, design: .monospaced)).foregroundStyle(VS.fg)
                .copyMenu { live.code }
            if !live.address.isEmpty {
                Text("Address: \(live.address)").font(.system(size: 12, design: .monospaced)).foregroundStyle(VS.descFg)
                    .copyMenu { live.address }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 6))
        Toggle("Guests can edit", isOn: $live.allowEditing)
            .font(.system(size: 13)).foregroundStyle(VS.fg).tint(VS.accent)
            .agentToggle("liveShare.allowEditing", "Guests can edit", isOn: $live.allowEditing)
        Text(live.allowEditing ? "Everyone can change the files." : "Read only: the guests watch (and can follow you), they can't type.")
            .font(.system(size: 12)).foregroundStyle(VS.descFg)
            .fixedSize(horizontal: false, vertical: true)
        people
        VSButton(title: "Stop Collaboration Session", wide: true, secondary: true) { live.stop() }
    }

    // MARK: Joined

    @ViewBuilder private var guest: some View {
        label("JOINED")
        Text(live.sessionTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
        if live.readOnly {
            Text("Read only: the host doesn't allow editing right now.")
                .font(.system(size: 12)).foregroundStyle(VS.warningFg)
        }
        people
        VSButton(title: "Leave Collaboration Session", wide: true, secondary: true) { live.stop() }
    }

    @ViewBuilder private var people: some View {
        label("PARTICIPANTS (\(live.participants.count))")
        ForEach(live.participants) { p in
            HStack(spacing: 8) {
                Circle().fill(Color(hex: p.color)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name + (p.id == live.myID ? " (you)" : (p.id == "host" ? " (host)" : "")))
                        .font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                    if !p.file.isEmpty {
                        Text("\(Workspace.displayName(p.file)):\(p.line)").font(.system(size: 11)).foregroundStyle(VS.descFg)
                    }
                }
                Spacer(minLength: 4)
                if p.id != live.myID {
                    Button {
                        live.following = live.following == p.id ? nil : p.id
                    } label: {
                        Text(live.following == p.id ? "Following" : "Follow")
                            .font(.system(size: 11))
                            .foregroundStyle(live.following == p.id ? Color.white : VS.fg)
                            .padding(.horizontal, 8).frame(height: 20)
                            .background(live.following == p.id ? VS.accent : VS.input, in: RoundedRectangle(cornerRadius: 3))
                    }
                    .buttonStyle(.plain)
                    .agentControl("liveShare.follow:" + p.name, live.following == p.id ? "Stop following \(p.name)" : "Follow \(p.name)",
                                  selected: live.following == p.id) {
                        live.following = live.following == p.id ? nil : p.id
                    }
                }
            }
            .frame(minHeight: 30)
        }
    }
}
