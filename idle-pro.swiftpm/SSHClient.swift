import Foundation
import Network
import CryptoKit
import Security

// MARK: - A small SSH-2 client in Swift (no libraries): what Remote - SSH needs
// Key exchange curve25519-sha256, host keys ssh-ed25519 / ecdsa-sha2-nistp256 / rsa-sha2-512 / rsa-sha2-256,
// encryption aes128-gcm@openssh.com / aes256-gcm@openssh.com, login with password, keyboard-interactive
// or an ed25519 key, then channels: exec (with a pseudo-terminal) and the sftp subsystem.

enum SSHError: LocalizedError {
    case message(String)
    case closed
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .closed: return "The connection was closed by the remote host."
        }
    }
}

// MARK: Encoding (RFC 4251)

struct SSHWriter {
    var bytes: [UInt8] = []
    mutating func byte(_ b: UInt8) { bytes.append(b) }
    mutating func bool(_ b: Bool) { bytes.append(b ? 1 : 0) }
    mutating func u32(_ v: UInt32) {
        bytes += [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
    }
    mutating func u64(_ v: UInt64) {
        u32(UInt32(v >> 32 & 0xFFFF_FFFF))
        u32(UInt32(v & 0xFFFF_FFFF))
    }
    mutating func string(_ b: [UInt8]) { u32(UInt32(b.count)); bytes += b }
    mutating func string(_ s: String) { string(Array(s.utf8)) }
    mutating func nameList(_ l: [String]) { string(l.joined(separator: ",")) }
    // an unsigned big-endian number as mpint (no leading zeros, a 0 if the high bit is set)
    mutating func mpint(_ raw: [UInt8]) {
        var b = Array(raw.drop { $0 == 0 })
        if let f = b.first, f & 0x80 != 0 { b.insert(0, at: 0) }
        string(b)
    }
}

struct SSHReader {
    let b: [UInt8]
    var i = 0
    init(_ b: [UInt8], at i: Int = 0) { self.b = b; self.i = i }
    var atEnd: Bool { i >= b.count }
    mutating func byte() throws -> UInt8 {
        guard i < b.count else { throw SSHError.message("Malformed SSH packet.") }
        defer { i += 1 }
        return b[i]
    }
    mutating func bool() throws -> Bool { try byte() != 0 }
    mutating func u32() throws -> UInt32 {
        guard i + 4 <= b.count else { throw SSHError.message("Malformed SSH packet.") }
        defer { i += 4 }
        return UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }
    mutating func u64() throws -> UInt64 {
        let hi = try u32()
        let lo = try u32()
        return UInt64(hi) << 32 | UInt64(lo)
    }
    mutating func bytes(_ n: Int) throws -> [UInt8] {
        guard n >= 0, i + n <= b.count else { throw SSHError.message("Malformed SSH packet.") }
        defer { i += n }
        return Array(b[i..<(i + n)])
    }
    mutating func string() throws -> [UInt8] { try bytes(Int(try u32())) }
    mutating func text() throws -> String { String(decoding: try string(), as: UTF8.self) }
}

// MARK: The socket (Network framework)

final class SSHSocket: @unchecked Sendable {
    private let conn: NWConnection
    private var buffer: [UInt8] = []
    private let queue = DispatchQueue(label: "idle.ssh.socket")

    init(host: String, port: UInt16) {
        conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 22, using: .tcp)
    }

    func start(timeout: TimeInterval = 15) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.take() { c.resume() }
                case .failed(let e):
                    if once.take() { c.resume(throwing: SSHError.message("Can't connect: \(e.localizedDescription)")) }
                case .waiting(let e):
                    if once.take() { c.resume(throwing: SSHError.message("Can't reach the host: \(e.localizedDescription)")) }
                case .cancelled:
                    if once.take() { c.resume(throwing: SSHError.closed) }
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if once.take() {
                    self?.conn.cancel()
                    c.resume(throwing: SSHError.message("Connection timed out."))
                }
            }
        }
    }

    private func chunk() async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<[UInt8], Error>) in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let e = error {
                    c.resume(throwing: SSHError.message(e.localizedDescription))
                } else if let d = data, !d.isEmpty {
                    c.resume(returning: [UInt8](d))
                } else if isComplete {
                    c.resume(throwing: SSHError.closed)
                } else {
                    c.resume(returning: [])
                }
            }
        }
    }

    func read(_ n: Int) async throws -> [UInt8] {
        while buffer.count < n { buffer += try await chunk() }
        let out = Array(buffer[0..<n])
        buffer.removeFirst(n)
        return out
    }

    func readLine() async throws -> String {
        while true {
            if let nl = buffer.firstIndex(of: 10) {
                var line = Array(buffer[0..<nl])
                buffer.removeFirst(nl + 1)
                if line.last == 13 { line.removeLast() }
                return String(decoding: line, as: UTF8.self)
            }
            if buffer.count > 8192 { throw SSHError.message("This doesn't look like an SSH server.") }
            buffer += try await chunk()
        }
    }

    // queued in order: the packets reach the server in the order they are encrypted
    func send(_ b: [UInt8]) {
        conn.send(content: Data(b), completion: .contentProcessed { _ in })
    }

    func close() { conn.cancel() }
}

final class OnceFlag: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func take() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

// MARK: Channels

enum SSHChannelEvent {
    case stdout([UInt8])
    case stderr([UInt8])
    case exit(Int)
    case eof
    case closed
}

final class SSHChannel: @unchecked Sendable {
    let localID: UInt32
    fileprivate(set) var remoteID: UInt32 = 0
    fileprivate var remoteWindow: UInt64 = 0
    fileprivate var maxPacket: Int = 32768
    fileprivate var consumed: UInt32 = 0
    fileprivate var isClosed = false
    fileprivate weak var client: SSHClient?
    private let lock = NSLock()
    private var handler: ((SSHChannelEvent) -> Void)?
    private var early: [SSHChannelEvent] = []

    init(localID: UInt32) { self.localID = localID }

    // where the output goes (events that arrived before are delivered now)
    func setHandler(_ h: @escaping (SSHChannelEvent) -> Void) {
        lock.lock()
        handler = h
        let old = early
        early = []
        lock.unlock()
        for e in old { h(e) }
    }

    fileprivate func deliver(_ e: SSHChannelEvent) {
        lock.lock()
        if let h = handler {
            lock.unlock()
            h(e)
        } else {
            early.append(e)
            lock.unlock()
        }
    }

    func write(_ b: [UInt8]) async throws {
        guard let c = client else { throw SSHError.closed }
        try await c.channelWrite(self, b)
    }

    func write(_ s: String) async throws { try await write(Array(s.utf8)) }

    func sendEOF() async {
        await client?.channelEOF(self)
    }

    func close() async {
        await client?.channelClose(self)
    }

    // Ctrl-C: the INT signal (OpenSSH supports it), then ETX on the terminal
    func interrupt() async {
        await client?.channelSignal(self, "INT")
        try? await write([3])
    }
}

// MARK: The connection

enum SSHAuth {
    case password(String)
    case key(Curve25519.Signing.PrivateKey)
}

actor SSHClient {
    nonisolated let host: String
    nonisolated let port: UInt16
    private let socket: SSHSocket
    private let clientVersion = "SSH-2.0-IdlePro_1.0"
    private var serverVersion = ""
    private var sessionID: [UInt8] = []
    private(set) var hostFingerprint = ""
    private(set) var hostKeyType = ""

    // encryption state (nil = plaintext, before NEWKEYS)
    private var outKey: SymmetricKey?
    private var outIV: [UInt8] = []
    private var outCounter: UInt64 = 0
    private var inKey: SymmetricKey?
    private var inIV: [UInt8] = []
    private var inCounter: UInt64 = 0

    private var channels: [UInt32: SSHChannel] = [:]
    private var nextChannel: UInt32 = 0
    private var openWaiters: [UInt32: CheckedContinuation<Void, Error>] = [:]
    private var replyWaiters: [UInt32: [CheckedContinuation<Bool, Never>]] = [:]
    private var windowWaiters: [UInt32: [CheckedContinuation<Void, Never>]] = [:]
    private var pumpTask: Task<Void, Never>?
    private(set) var isConnected = false
    var answerTime = 20.0
    func setAnswerTime(_ s: Double) { answerTime = s }
    var onDisconnect: (@Sendable (String?) -> Void)?

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
        socket = SSHSocket(host: host, port: port)
    }

    func setOnDisconnect(_ f: @escaping @Sendable (String?) -> Void) { onDisconnect = f }

    // Connects, checks the host key (verify: fingerprint, key type → accept?) and logs in
    func connect(user: String, auth: SSHAuth,
                 verify: @escaping @Sendable (String, String) async -> Bool,
                 askPassword: (@Sendable () async -> String?)? = nil) async throws {
        try await socket.start()
        socket.send(Array((clientVersion + "\r\n").utf8))
        serverVersion = try await timed(answerTime) {
            while true {
                let line = try await socket.readLine()
                if line.hasPrefix("SSH-") { return line }
            }
        }
        guard serverVersion.hasPrefix("SSH-2.0") || serverVersion.hasPrefix("SSH-1.99") else {
            throw SSHError.message("Unsupported server: \(serverVersion)")
        }
        try await timed(answerTime) { try await keyExchange() }
        guard await verify(hostFingerprint, hostKeyType) else {
            socket.close()
            throw SSHError.message("Host key not accepted.")
        }
        try await authenticate(user: user, auth: auth, askPassword: askPassword)
        isConnected = true
        pumpTask = Task { await self.pump() }
    }

    // A server that accepts the connection and then says nothing: without a limit it would be waited for ever.
    // (The questions to the user, between one answer and the next, have no limit)
    private func timed<T>(_ seconds: Double, _ work: () async throws -> T) async throws -> T {
        let first = OnceFlag()
        let s = socket
        let clock = Task.detached {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if first.take() { s.close() }
        }
        defer { clock.cancel() }
        do {
            let r = try await work()
            if first.take() { return r }
        } catch {
            if first.take() { throw error }
        }
        throw SSHError.message("The computer accepted the connection but didn't answer.")
    }

    func disconnect() {
        guard isConnected else { socket.close(); return }
        isConnected = false
        var w = SSHWriter()
        w.byte(1)
        w.u32(11)               // SSH_DISCONNECT_BY_APPLICATION
        w.string("bye")
        w.string("")
        sendPacket(w.bytes)
        socket.close()
        pumpTask?.cancel()
        finishAll()
    }

    // MARK: Packets

    private func sendPacket(_ payload: [UInt8]) {
        if let key = outKey {
            var pad = 16 - ((1 + payload.count) % 16)
            if pad < 4 { pad += 16 }
            var body: [UInt8] = [UInt8(pad)]
            body += payload
            body += SSHClient.random(pad)
            var lw = SSHWriter()
            lw.u32(UInt32(body.count))
            let length = lw.bytes
            let nonce = Array(outIV[0..<4]) + SSHClient.be64(outCounter)
            outCounter &+= 1
            guard let n = try? AES.GCM.Nonce(data: Data(nonce)),
                  let box = try? AES.GCM.seal(Data(body), using: key, nonce: n, authenticating: Data(length)) else { return }
            socket.send(length + [UInt8](box.ciphertext) + [UInt8](box.tag))
        } else {
            var pad = 8 - ((5 + payload.count) % 8)
            if pad < 4 { pad += 8 }
            var w = SSHWriter()
            w.u32(UInt32(1 + payload.count + pad))
            w.byte(UInt8(pad))
            w.bytes += payload
            w.bytes += SSHClient.random(pad)
            socket.send(w.bytes)
        }
    }

    private func readPacket() async throws -> [UInt8] {
        while true {
            let body: [UInt8]
            if let key = inKey {
                let lb = try await socket.read(4)
                var r = SSHReader(lb)
                let n = Int(try r.u32())
                guard n > 0, n < 300_000 else { throw SSHError.message("Bad packet length.") }
                let ct = try await socket.read(n + 16)
                let nonce = Array(inIV[0..<4]) + SSHClient.be64(inCounter)
                inCounter &+= 1
                let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: Data(nonce)),
                                                ciphertext: Data(ct[0..<n]), tag: Data(ct[n...]))
                body = [UInt8](try AES.GCM.open(box, using: key, authenticating: Data(lb)))
            } else {
                var r = SSHReader(try await socket.read(4))
                let n = Int(try r.u32())
                guard n > 0, n < 300_000 else { throw SSHError.message("Bad packet length.") }
                body = try await socket.read(n)
            }
            let pad = Int(body[0])
            guard body.count >= 1 + pad + 1 else { throw SSHError.message("Bad packet.") }
            let payload = Array(body[1..<(body.count - pad)])
            switch payload[0] {
            case 2, 4: continue                         // IGNORE, DEBUG
            case 1:                                     // DISCONNECT
                var r = SSHReader(payload, at: 1)
                _ = try? r.u32()
                let msg = (try? r.text()) ?? ""
                throw SSHError.message(msg.isEmpty ? "Disconnected by the remote host." : "Disconnected: \(msg)")
            case 80:                                    // GLOBAL_REQUEST (hostkeys-00@openssh.com…)
                var r = SSHReader(payload, at: 1)
                _ = try? r.string()
                if (try? r.bool()) == true { sendPacket([82]) }
                continue
            default:
                return payload
            }
        }
    }

    // MARK: Key exchange (RFC 8731)

    private func keyExchange() async throws {
        var ic = SSHWriter()
        ic.byte(20)
        ic.bytes += SSHClient.random(16)
        ic.nameList(["curve25519-sha256", "curve25519-sha256@libssh.org"])
        ic.nameList(["ssh-ed25519", "ecdsa-sha2-nistp256", "rsa-sha2-512", "rsa-sha2-256"])
        let ciphers = ["aes128-gcm@openssh.com", "aes256-gcm@openssh.com"]
        ic.nameList(ciphers); ic.nameList(ciphers)
        ic.nameList(["hmac-sha2-256"]); ic.nameList(["hmac-sha2-256"])
        ic.nameList(["none"]); ic.nameList(["none"])
        ic.nameList([]); ic.nameList([])
        ic.bool(false)
        ic.u32(0)
        sendPacket(ic.bytes)
        let isrv = try await readPacket()
        guard isrv.first == 20 else { throw SSHError.message("Unexpected answer to the key exchange.") }
        var r = SSHReader(isrv, at: 17)
        var lists: [[String]] = []
        for _ in 0..<10 { lists.append(try r.text().split(separator: ",").map(String.init)) }
        func pick(_ mine: [String], _ theirs: [String], _ what: String) throws -> String {
            guard let a = mine.first(where: theirs.contains) else {
                throw SSHError.message("No common \(what) with the server (it offers: \(theirs.joined(separator: ", "))).")
            }
            return a
        }
        _ = try pick(["curve25519-sha256", "curve25519-sha256@libssh.org"], lists[0], "key exchange")
        _ = try pick(["ssh-ed25519", "ecdsa-sha2-nistp256", "rsa-sha2-512", "rsa-sha2-256"], lists[1], "host key type")
        let cipher = try pick(ciphers, lists[2], "cipher")
        _ = try pick(ciphers, lists[3], "cipher")

        let priv = Curve25519.KeyAgreement.PrivateKey()
        let qc = [UInt8](priv.publicKey.rawRepresentation)
        var ei = SSHWriter()
        ei.byte(30)
        ei.string(qc)
        sendPacket(ei.bytes)
        let rep = try await readPacket()
        guard rep.first == 31 else { throw SSHError.message("Unexpected answer to the key exchange.") }
        var rr = SSHReader(rep, at: 1)
        let ks = try rr.string()
        let qs = try rr.string()
        let sig = try rr.string()
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(qs))
        let secret = try priv.sharedSecretFromKeyAgreement(with: peer)
        let shared = secret.withUnsafeBytes { Array($0) }
        var kw = SSHWriter()
        kw.mpint(shared)
        let K = kw.bytes
        var hw = SSHWriter()
        hw.string(Array(clientVersion.utf8))
        hw.string(Array(serverVersion.utf8))
        hw.string(ic.bytes)
        hw.string(isrv)
        hw.string(ks)
        hw.string(qc)
        hw.string(qs)
        hw.bytes += K
        let H = [UInt8](SHA256.hash(data: Data(hw.bytes)))
        try verifyHostKey(ks, sig, H)
        hostFingerprint = "SHA256:" + Data(SHA256.hash(data: Data(ks))).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        sessionID = H
        sendPacket([21])
        let nk = try await readPacket()
        guard nk.first == 21 else { throw SSHError.message("Unexpected answer to NEWKEYS.") }
        let klen = cipher.hasPrefix("aes128") ? 16 : 32
        func derive(_ letter: UInt8, _ n: Int) -> [UInt8] {
            var out = [UInt8](SHA256.hash(data: Data(K + H + [letter] + sessionID)))
            while out.count < n { out += [UInt8](SHA256.hash(data: Data(K + H + out))) }
            return Array(out[0..<n])
        }
        let ivc = derive(65, 12), ivs = derive(66, 12)
        outKey = SymmetricKey(data: Data(derive(67, klen)))
        inKey = SymmetricKey(data: Data(derive(68, klen)))
        outIV = ivc
        inIV = ivs
        var a = SSHReader(Array(ivc[4...])); outCounter = try a.u64()
        var b = SSHReader(Array(ivs[4...])); inCounter = try b.u64()
    }

    private func verifyHostKey(_ ks: [UInt8], _ sig: [UInt8], _ H: [UInt8]) throws {
        var r = SSHReader(ks)
        let type = try r.text()
        var s = SSHReader(sig)
        let sigType = try s.text()
        let sigBlob = try s.string()
        hostKeyType = type
        var ok = false
        switch type {
        case "ssh-ed25519":
            let pk = try Curve25519.Signing.PublicKey(rawRepresentation: Data(try r.string()))
            ok = pk.isValidSignature(Data(sigBlob), for: Data(H))
        case "ecdsa-sha2-nistp256":
            _ = try r.string()
            let q = try r.string()
            let pk = try P256.Signing.PublicKey(x963Representation: Data(q))
            var sr = SSHReader(sigBlob)
            func fixed(_ v: [UInt8]) -> [UInt8] {
                let t = Array(v.drop { $0 == 0 })
                return t.count >= 32 ? Array(t.suffix(32)) : [UInt8](repeating: 0, count: 32 - t.count) + t
            }
            let rv = fixed(try sr.string()), sv = fixed(try sr.string())
            let es = try P256.Signing.ECDSASignature(rawRepresentation: Data(rv + sv))
            ok = pk.isValidSignature(es, for: Data(H))
        case "ssh-rsa":
            let e = try r.string()
            let n = try r.string()
            ok = SSHClient.verifyRSA(n: n, e: e, signature: sigBlob, message: H, sha512: sigType == "rsa-sha2-512")
        default:
            throw SSHError.message("Unsupported host key type \(type).")
        }
        guard ok else { throw SSHError.message("The host key signature is not valid: the connection isn't safe.") }
    }

    private static func verifyRSA(n: [UInt8], e: [UInt8], signature: [UInt8], message: [UInt8], sha512: Bool) -> Bool {
        // PKCS#1 RSAPublicKey: SEQUENCE { INTEGER n, INTEGER e }
        func len(_ l: Int) -> [UInt8] {
            if l < 128 { return [UInt8(l)] }
            var b: [UInt8] = []
            var v = l
            while v > 0 { b.insert(UInt8(v & 0xFF), at: 0); v >>= 8 }
            return [0x80 | UInt8(b.count)] + b
        }
        func integer(_ raw: [UInt8]) -> [UInt8] {
            var v = Array(raw.drop { $0 == 0 })
            if v.isEmpty { v = [0] }
            if v[0] & 0x80 != 0 { v.insert(0, at: 0) }
            return [0x02] + len(v.count) + v
        }
        let body = integer(n) + integer(e)
        let der = [0x30] + len(body.count) + body
        let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(Data(der) as CFData, attrs as CFDictionary, nil) else { return false }
        let alg: SecKeyAlgorithm = sha512 ? .rsaSignatureMessagePKCS1v15SHA512 : .rsaSignatureMessagePKCS1v15SHA256
        return SecKeyVerifySignature(key, alg, Data(message) as CFData, Data(signature) as CFData, nil)
    }

    // MARK: Login

    private func authenticate(user: String, auth: SSHAuth, askPassword: (@Sendable () async -> String?)?) async throws {
        var sr = SSHWriter()
        sr.byte(5)
        sr.string("ssh-userauth")
        sendPacket(sr.bytes)
        while true {
            let p = try await timed(30) { try await readPacket() }
            if p.first == 6 { break }
            if p.first == 7 { continue }                // EXT_INFO
            throw SSHError.message("The server refused the login service.")
        }
        var password: String?
        var triedPassword = false, asked = false          // Cancel isn't asked twice
        switch auth {
        case .key(let k):
            let pub = [UInt8](k.publicKey.rawRepresentation)
            var blob = SSHWriter()
            blob.string("ssh-ed25519")
            blob.string(pub)
            var data = SSHWriter()
            data.string(sessionID)
            data.byte(50)
            data.string(user)
            data.string("ssh-connection")
            data.string("publickey")
            data.bool(true)
            data.string("ssh-ed25519")
            data.string(blob.bytes)
            let signature = [UInt8](try k.signature(for: Data(data.bytes)))
            var sig = SSHWriter()
            sig.string("ssh-ed25519")
            sig.string(signature)
            var m = SSHWriter()
            m.byte(50)
            m.string(user)
            m.string("ssh-connection")
            m.string("publickey")
            m.bool(true)
            m.string("ssh-ed25519")
            m.string(blob.bytes)
            m.string(sig.bytes)
            sendPacket(m.bytes)
        case .password(let pw):
            password = pw
            triedPassword = true
            sendPasswordRequest(user, pw)
        }
        var triedKeyboard = false
        while true {
            let p = try await timed(30) { try await readPacket() }
            switch p.first {
            case 53:                                    // BANNER
                continue
            case 52:                                    // SUCCESS
                return
            case 51:                                    // FAILURE
                var r = SSHReader(p, at: 1)
                let methods = (try? r.text()) ?? ""
                if !triedKeyboard, methods.contains("keyboard-interactive") {
                    if password == nil, !asked, let ask = askPassword { asked = true; password = await ask() }
                    if password != nil {
                        triedKeyboard = true
                        var m = SSHWriter()
                        m.byte(50)
                        m.string(user)
                        m.string("ssh-connection")
                        m.string("keyboard-interactive")
                        m.string("")
                        m.string("")
                        sendPacket(m.bytes)
                        continue
                    }
                }
                // also after keyboard-interactive said no: a server without PAM (Alpine) offers it and refuses every answer
                if !triedPassword, methods.contains("password") {
                    if password == nil, !asked, let ask = askPassword { asked = true; password = await ask() }
                    if let pw = password {
                        triedPassword = true
                        sendPasswordRequest(user, pw)
                        continue
                    }
                }
                if password == nil {
                    throw SSHError.message("Permission denied (\(methods)): the server didn't accept the key of this iPad. Add it to ~/.ssh/authorized_keys on the server.")
                }
                throw SSHError.message("Permission denied (\(methods)): wrong user name or password.")
            case 60:                                    // INFO_REQUEST (keyboard-interactive)
                var r = SSHReader(p, at: 1)
                _ = try r.string(); _ = try r.string(); _ = try r.string()
                let n = try r.u32()
                var m = SSHWriter()
                m.byte(61)
                m.u32(n)
                for _ in 0..<n { m.string(password ?? "") }
                sendPacket(m.bytes)
            default:
                throw SSHError.message("Unexpected answer during login.")
            }
        }
    }

    private func sendPasswordRequest(_ user: String, _ pw: String) {
        var m = SSHWriter()
        m.byte(50)
        m.string(user)
        m.string("ssh-connection")
        m.string("password")
        m.bool(false)
        m.string(pw)
        sendPacket(m.bytes)
    }

    // MARK: After login: every packet goes to its channel

    private func pump() async {
        var reason: String?
        while isConnected {
            do {
                let p = try await readPacket()
                try handle(p)
            } catch {
                reason = isConnected ? error.localizedDescription : nil
                break
            }
        }
        let wasConnected = isConnected
        isConnected = false
        socket.close()
        finishAll()
        if wasConnected { onDisconnect?(reason) }
    }

    private func finishAll() {
        for (_, c) in channels where !c.isClosed {
            c.isClosed = true
            c.deliver(.closed)
        }
        channels = [:]
        for (_, w) in openWaiters { w.resume(throwing: SSHError.closed) }
        openWaiters = [:]
        for (_, list) in replyWaiters { for w in list { w.resume(returning: false) } }
        replyWaiters = [:]
        for (_, list) in windowWaiters { for w in list { w.resume() } }
        windowWaiters = [:]
    }

    private func handle(_ p: [UInt8]) throws {
        var r = SSHReader(p, at: 1)
        switch p[0] {
        case 91:                                        // CHANNEL_OPEN_CONFIRMATION
            let local = try r.u32()
            guard let c = channels[local] else { return }
            c.remoteID = try r.u32()
            c.remoteWindow = UInt64(try r.u32())
            c.maxPacket = Int(try r.u32())
            openWaiters.removeValue(forKey: local)?.resume()
        case 92:                                        // CHANNEL_OPEN_FAILURE
            let local = try r.u32()
            _ = try? r.u32()
            let msg = (try? r.text()) ?? ""
            channels[local] = nil
            openWaiters.removeValue(forKey: local)?.resume(throwing: SSHError.message("The server refused the channel: \(msg)"))
        case 93:                                        // WINDOW_ADJUST
            let local = try r.u32()
            guard let c = channels[local] else { return }
            c.remoteWindow += UInt64(try r.u32())
            if let list = windowWaiters.removeValue(forKey: local) { for w in list { w.resume() } }
        case 94, 95:                                    // DATA, EXTENDED_DATA (stderr)
            let local = try r.u32()
            guard let c = channels[local] else { return }
            if p[0] == 95 { _ = try r.u32() }
            let d = try r.string()
            c.deliver(p[0] == 94 ? .stdout(d) : .stderr(d))
            c.consumed &+= UInt32(d.count)
            if c.consumed > 1_048_576 {
                var w = SSHWriter()
                w.byte(93)
                w.u32(c.remoteID)
                w.u32(c.consumed)
                sendPacket(w.bytes)
                c.consumed = 0
            }
        case 96:                                        // EOF
            let local = try r.u32()
            channels[local]?.deliver(.eof)
        case 97:                                        // CLOSE
            let local = try r.u32()
            guard let c = channels.removeValue(forKey: local) else { return }
            if !c.isClosed {
                c.isClosed = true
                var w = SSHWriter()
                w.byte(97)
                w.u32(c.remoteID)
                sendPacket(w.bytes)
            }
            c.deliver(.closed)
            if let list = windowWaiters.removeValue(forKey: local) { for w in list { w.resume() } }
        case 98:                                        // CHANNEL_REQUEST from the server
            let local = try r.u32()
            let name = try r.text()
            let want = try r.bool()
            if name == "exit-status" {
                channels[local]?.deliver(.exit(Int(try r.u32())))
            } else if name == "exit-signal" {
                let sig = (try? r.text()) ?? ""
                channels[local]?.deliver(.stderr(Array("Terminated by signal \(sig)\n".utf8)))
                channels[local]?.deliver(.exit(128))
            }
            if want, let c = channels[local] {
                var w = SSHWriter()
                w.byte(100)
                w.u32(c.remoteID)
                sendPacket(w.bytes)
            }
        case 99, 100:                                   // CHANNEL_SUCCESS / FAILURE
            let local = try r.u32()
            if var list = replyWaiters[local], !list.isEmpty {
                let w = list.removeFirst()
                replyWaiters[local] = list
                w.resume(returning: p[0] == 99)
            }
        case 20:
            throw SSHError.message("The server asked to renew the keys: reconnect.")
        default:
            break
        }
    }

    // MARK: Channel operations

    func openSession() async throws -> SSHChannel {
        guard isConnected else { throw SSHError.closed }
        let id = nextChannel
        nextChannel += 1
        let c = SSHChannel(localID: id)
        c.client = self
        channels[id] = c
        var w = SSHWriter()
        w.byte(90)
        w.string("session")
        w.u32(id)
        w.u32(2 * 1_048_576)
        w.u32(32768)
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            openWaiters[id] = k
            sendPacket(w.bytes)
        }
        return c
    }

    // pty-req, exec, shell, subsystem…: true = accepted
    func request(_ c: SSHChannel, _ name: String, _ extra: [UInt8] = []) async -> Bool {
        var w = SSHWriter()
        w.byte(98)
        w.u32(c.remoteID)
        w.string(name)
        w.bool(true)
        w.bytes += extra
        return await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            replyWaiters[c.localID, default: []].append(k)
            sendPacket(w.bytes)
        }
    }

    func requestPTY(_ c: SSHChannel, cols: Int = 120, rows: Int = 40) async -> Bool {
        var w = SSHWriter()
        w.string("xterm-256color")
        w.u32(UInt32(cols)); w.u32(UInt32(rows)); w.u32(0); w.u32(0)
        w.string([0])                                   // terminal modes: TTY_OP_END
        return await request(c, "pty-req", w.bytes)
    }

    // the terminal has another size: the programs there draw again (RFC 4254, 6.7; it has no answer)
    func windowChange(_ c: SSHChannel, cols: Int, rows: Int) {
        guard !c.isClosed, isConnected else { return }
        var w = SSHWriter()
        w.byte(98)
        w.u32(c.remoteID)
        w.string("window-change")
        w.bool(false)
        w.u32(UInt32(max(1, cols))); w.u32(UInt32(max(1, rows))); w.u32(0); w.u32(0)
        sendPacket(w.bytes)
    }

    func exec(_ c: SSHChannel, _ command: String) async -> Bool {
        var w = SSHWriter()
        w.string(command)
        return await request(c, "exec", w.bytes)
    }

    func subsystem(_ c: SSHChannel, _ name: String) async -> Bool {
        var w = SSHWriter()
        w.string(name)
        return await request(c, "subsystem", w.bytes)
    }

    fileprivate func channelWrite(_ c: SSHChannel, _ data: [UInt8]) async throws {
        var off = 0
        while off < data.count {
            guard !c.isClosed, isConnected else { throw SSHError.closed }
            if c.remoteWindow == 0 {
                await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
                    windowWaiters[c.localID, default: []].append(k)
                }
                continue
            }
            let n = min(data.count - off, max(1, c.maxPacket - 64), Int(min(c.remoteWindow, 1_000_000)))
            var w = SSHWriter()
            w.byte(94)
            w.u32(c.remoteID)
            w.string(Array(data[off..<(off + n)]))
            sendPacket(w.bytes)
            c.remoteWindow -= UInt64(n)
            off += n
        }
    }

    fileprivate func channelEOF(_ c: SSHChannel) {
        guard !c.isClosed else { return }
        var w = SSHWriter()
        w.byte(96)
        w.u32(c.remoteID)
        sendPacket(w.bytes)
    }

    fileprivate func channelClose(_ c: SSHChannel) {
        guard !c.isClosed else { return }
        c.isClosed = true
        var w = SSHWriter()
        w.byte(97)
        w.u32(c.remoteID)
        sendPacket(w.bytes)
    }

    fileprivate func channelSignal(_ c: SSHChannel, _ sig: String) {
        guard !c.isClosed else { return }
        var w = SSHWriter()
        w.byte(98)
        w.u32(c.remoteID)
        w.string("signal")
        w.bool(false)
        w.string(sig)
        sendPacket(w.bytes)
    }

    // MARK: Helpers

    static func random(_ n: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
        return b
    }

    static func be64(_ v: UInt64) -> [UInt8] {
        var w = SSHWriter()
        w.u64(v)
        return w.bytes
    }
}

// MARK: - SFTP (version 3) on the "sftp" subsystem

// The answers of the server, given to the request they belong to (by its id): requests can be made at the
// same time (the folder that refreshes, a file that is saved, a folder being opened), and their answers
// must never be exchanged.
final class SFTPReplies: @unchecked Sendable {
    typealias Reply = (type: UInt8, body: [UInt8])
    private var buf: [UInt8] = []
    private var closed = false
    private var arrived: [UInt32: Reply] = [:]
    private var waiting: [UInt32: CheckedContinuation<Reply?, Never>] = [:]
    private let lock = NSLock()

    func append(_ b: [UInt8]) {
        var ready: [(CheckedContinuation<Reply?, Never>, Reply)] = []
        var broken = false
        lock.lock()
        buf += b
        var i = 0
        while buf.count - i >= 4 {
            let n = Int(buf[i]) << 24 | Int(buf[i + 1]) << 16 | Int(buf[i + 2]) << 8 | Int(buf[i + 3])
            if n < 5 || n > 64_000_000 { broken = true; break }
            guard buf.count - i - 4 >= n else { break }
            let body = Array(buf[(i + 4)..<(i + 4 + n)])
            i += 4 + n
            // VERSION (2) has no id: it answers INIT, request 0
            let id = body[0] == 2 ? 0 : UInt32(body[1]) << 24 | UInt32(body[2]) << 16 | UInt32(body[3]) << 8 | UInt32(body[4])
            let reply: Reply = (body[0], body)
            if let k = waiting.removeValue(forKey: id) { ready.append((k, reply)) } else { arrived[id] = reply }
        }
        if i > 0 { buf.removeFirst(i) }
        lock.unlock()
        for (k, r) in ready { k.resume(returning: r) }
        if broken { close() }
    }

    func close() {
        lock.lock()
        closed = true
        let all = Array(waiting.values)
        waiting = [:]
        lock.unlock()
        for k in all { k.resume(returning: nil) }
    }

    private func park(_ k: CheckedContinuation<Reply?, Never>, _ id: UInt32) {
        lock.lock()
        if let r = arrived.removeValue(forKey: id) {
            lock.unlock()
            k.resume(returning: r)
        } else if closed {
            lock.unlock()
            k.resume(returning: nil)
        } else {
            waiting[id] = k
            lock.unlock()
        }
    }

    func reply(to id: UInt32) async throws -> Reply {
        let r = await withCheckedContinuation { (k: CheckedContinuation<Reply?, Never>) in park(k, id) }
        guard let r = r else { throw SSHError.closed }
        return r
    }
}

struct SFTPEntry {
    let name: String
    let isDirectory: Bool
    let size: UInt64
    let mtime: UInt32
}

actor SFTPClient {
    private let channel: SSHChannel
    private let replies = SFTPReplies()
    private var nextID: UInt32 = 0

    static func open(_ client: SSHClient) async throws -> SFTPClient {
        let c = try await client.openSession()
        let s = SFTPClient(c)
        guard await client.subsystem(c, "sftp") else { throw SSHError.message("The server doesn't offer SFTP.") }
        try await s.initialize()
        return s
    }

    private init(_ c: SSHChannel) {
        channel = c
        let q = replies
        c.setHandler { e in
            switch e {
            case .stdout(let d): q.append(d)
            case .closed, .eof: q.close()
            default: break
            }
        }
    }

    private func initialize() async throws {
        var w = SSHWriter()
        w.u32(5)
        w.byte(1)          // INIT
        w.u32(3)
        try await channel.write(w.bytes)
        guard try await replies.reply(to: 0).type == 2 else { throw SSHError.message("SFTP didn't start.") }
    }

    // One request at a time is written (a long one can stop halfway, waiting for room), the answers are
    // waited for together
    private var sending = false
    private var senders: [CheckedContinuation<Void, Never>] = []

    private func send(_ b: [UInt8]) async throws {
        while sending { await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in senders.append(k) } }
        sending = true
        defer {
            sending = false
            if !senders.isEmpty { senders.removeFirst().resume() }
        }
        try await channel.write(b)
    }

    private func request(_ type: UInt8, _ body: [UInt8]) async throws -> (UInt8, SSHReader) {
        nextID &+= 1
        if nextID == 0 { nextID = 1 }
        let id = nextID
        var w = SSHWriter()
        w.u32(UInt32(body.count + 5))
        w.byte(type)
        w.u32(id)
        w.bytes += body
        try await send(w.bytes)
        let r = try await replies.reply(to: id)
        return (r.type, SSHReader(r.body, at: 5))
    }

    private func check(_ t: UInt8, _ r: inout SSHReader, _ what: String) throws {
        guard t == 101 else { return }
        let code = try r.u32()
        let msg = (try? r.text()) ?? ""
        if code != 0 { throw SSHError.message("\(what): \(msg.isEmpty ? "error \(code)" : msg)") }
    }

    private static func attrs(_ r: inout SSHReader) throws -> (size: UInt64, perm: UInt32, mtime: UInt32) {
        let f = try r.u32()
        var size: UInt64 = 0, perm: UInt32 = 0, mtime: UInt32 = 0
        if f & 1 != 0 { size = try r.u64() }
        if f & 2 != 0 { _ = try r.u32(); _ = try r.u32() }
        if f & 4 != 0 { perm = try r.u32() }
        if f & 8 != 0 { _ = try r.u32(); mtime = try r.u32() }
        if f & 0x8000_0000 != 0 {
            let n = try r.u32()
            for _ in 0..<n { _ = try r.string(); _ = try r.string() }
        }
        return (size, perm, mtime)
    }

    private func pathBody(_ p: String) -> [UInt8] {
        var w = SSHWriter()
        w.string(p)
        return w.bytes
    }

    func realpath(_ p: String) async throws -> String {
        var (t, r) = try await request(16, pathBody(p))
        try check(t, &r, p)
        guard t == 104 else { throw SSHError.message("SFTP: unexpected answer.") }
        _ = try r.u32()
        return try r.text()
    }

    func list(_ path: String) async throws -> [SFTPEntry] {
        var (t, r) = try await request(11, pathBody(path))
        try check(t, &r, path)
        guard t == 102 else { throw SSHError.message("SFTP: can't open \(path).") }
        let handle = try r.string()
        var hw = SSHWriter()
        hw.string(handle)
        var out: [SFTPEntry] = []
        while true {
            var (t2, r2) = try await request(12, hw.bytes)
            if t2 == 101 { break }                 // EOF
            guard t2 == 104 else { break }
            let n = try r2.u32()
            for _ in 0..<n {
                let name = try r2.text()
                _ = try r2.string()
                let a = try SFTPClient.attrs(&r2)
                if name == "." || name == ".." { continue }
                out.append(SFTPEntry(name: name, isDirectory: a.perm & 0o170000 == 0o040000, size: a.size, mtime: a.mtime))
            }
        }
        _ = try? await request(4, hw.bytes)
        return out
    }

    func read(_ path: String) async throws -> [UInt8] {
        var ow = SSHWriter()
        ow.string(path)
        ow.u32(1)            // READ
        ow.u32(0)
        var (t, r) = try await request(3, ow.bytes)
        try check(t, &r, path)
        guard t == 102 else { throw SSHError.message("SFTP: can't open \(path).") }
        let handle = try r.string()
        var data: [UInt8] = []
        var offset: UInt64 = 0
        while true {
            var w = SSHWriter()
            w.string(handle)
            w.u64(offset)
            w.u32(32768)
            var (t2, r2) = try await request(5, w.bytes)
            if t2 == 101 { break }
            guard t2 == 103 else { break }
            let d = try r2.string()
            if d.isEmpty { break }
            data += d
            offset += UInt64(d.count)
        }
        var hw = SSHWriter()
        hw.string(handle)
        _ = try? await request(4, hw.bytes)
        return data
    }

    func write(_ path: String, _ data: [UInt8]) async throws {
        var ow = SSHWriter()
        ow.string(path)
        ow.u32(0x02 | 0x08 | 0x10)      // WRITE | CREAT | TRUNC
        ow.u32(0)
        var (t, r) = try await request(3, ow.bytes)
        try check(t, &r, path)
        guard t == 102 else { throw SSHError.message("SFTP: can't write \(path).") }
        let handle = try r.string()
        var offset = 0
        repeat {
            let n = min(30000, data.count - offset)
            var w = SSHWriter()
            w.string(handle)
            w.u64(UInt64(offset))
            w.string(Array(data[offset..<(offset + n)]))
            var (t2, r2) = try await request(6, w.bytes)
            try check(t2, &r2, path)
            offset += n
        } while offset < data.count
        var hw = SSHWriter()
        hw.string(handle)
        _ = try? await request(4, hw.bytes)
    }

    func mkdir(_ path: String) async throws {
        var w = SSHWriter()
        w.string(path)
        w.u32(0)
        var (t, r) = try await request(14, w.bytes)
        try check(t, &r, path)
    }

    func remove(_ path: String) async throws {
        var (t, r) = try await request(13, pathBody(path))
        try check(t, &r, path)
    }

    func rename(_ old: String, _ new: String) async throws {
        var w = SSHWriter()
        w.string(old)
        w.string(new)
        var (t, r) = try await request(18, w.bytes)
        try check(t, &r, old)
    }

    func close() async { await channel.close() }
}
