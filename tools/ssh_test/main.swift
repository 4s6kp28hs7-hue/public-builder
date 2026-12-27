import Foundation
import CryptoKit

// Tries SSHClient.swift + RemoteShell.swift of the app against the sshd of this Mac (.github/workflows/ssh-test.yml):
//   swiftc -o ssh_test tools/ssh_test/main.swift idle-pro.swiftpm/SSHClient.swift idle-pro.swiftpm/RemoteShell.swift
//   ssh_test key                 prints the public key (the private one is kept in ./ssh_test.key)
//   ssh_test run <folder>        the tests; exit code 1 if one fails

func fileKey() -> Curve25519.Signing.PrivateKey {
    let u = URL(fileURLWithPath: "ssh_test.key")
    if let d = try? Data(contentsOf: u), let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) { return k }
    let k = Curve25519.Signing.PrivateKey()
    try! k.rawRepresentation.write(to: u)
    return k
}

final class Box: @unchecked Sendable {
    let lock = NSLock()
    var lines: [String] = []
    var partial = ""
    var ready: [(Int, String)] = []
    var closed = false
    func with<T>(_ f: (Box) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(self) }
}

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    print((ok ? "ok    " : "FAIL  ") + name + (ok ? "" : "  → " + detail()))
    if !ok { failures += 1 }
}

func wait(_ s: Double, _ f: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(s)
    while Date() < end {
        if f() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return f()
}

final class Capture: @unchecked Sendable {
    let lock = NSLock(); var data: [UInt8] = []; var done = false
    func handle(_ e: SSHChannelEvent) {
        lock.lock(); defer { lock.unlock() }
        switch e {
        case .stdout(let d), .stderr(let d): data += d
        case .closed: done = true
        default: break
        }
    }
    var isDone: Bool { lock.lock(); defer { lock.unlock() }; return done }
}

// RemoteTerminal.swift: the real terminal, with tmux when it's there
func terminal(_ c: SSHClient) async throws {
    func text(_ k: String, _ app: Bool = false) -> String { RemoteTerminal.bytes(k, app: app).map { String(decoding: $0, as: UTF8.self) } ?? "nil" }
    let e = "\u{1B}"
    for (k, want) in [("up", e + "[A"), ("ctrl+c", "\u{03}"), ("shift+tab", e + "[Z"), ("alt+b", e + "b"), ("f5", e + "[15~"), ("f1", e + "OP"),
                      ("ctrl+up", e + "[1;5A"), ("enter", "\r"), ("+", "+"), ("ctrl+-", "\u{1F}"), (":", ":"), ("è", "è"), ("ctrl+è", "nil"), ("boh", "nil"), ("backspace", "\u{7F}")] {
        check("key " + k, text(k) == want, text(k).debugDescription)
    }
    check("key up, app", text("up", true) == e + "OA")
    func capture(_ cmd: String) async throws -> String {
        let ch = try await c.openSession(); let b = Capture()
        ch.setHandler { b.handle($0) }
        _ = await c.exec(ch, cmd)
        _ = await wait(10) { b.isDone }
        return String(decoding: b.data, as: UTF8.self)
    }
    let info = RemoteTerminal.parse(try await capture(RemoteTerminal.probeCommand))
    print("      \(info)")
    check("probe", info.unix)
    func open(_ info: RemoteTerminal.Info, _ session: String?) async throws -> (SSHChannel, Capture) {
        let ch = try await c.openSession(); let b = Capture()
        _ = await c.requestPTY(ch, cols: 90, rows: 30)
        ch.setHandler { b.handle($0) }
        check("exec", await c.exec(ch, RemoteTerminal.startCommand(info, folder: "/tmp", session: session, cols: 90, rows: 30)))
        return (ch, b)
    }
    func says(_ b: Capture, _ s: String) async -> Bool { await wait(8) { b.lock.lock(); defer { b.lock.unlock() }; return String(decoding: b.data, as: UTF8.self).contains(s) } }
    let (p, pb) = try await open(RemoteTerminal.Info(unix: true), nil)
    try await Task.sleep(nanoseconds: 1_500_000_000)
    await c.windowChange(p, cols: 111, rows: 33)
    try await p.write("echo \"<$(stty size)>\" \"<$TERM>\" \"<$LANG>\" $(pwd)\r")
    check("size after window-change", await says(pb, "<33 111> <xterm-256color> <"), String(decoding: pb.data.suffix(400), as: UTF8.self))
    try await p.write("exit\r")
    check("exit", await wait(5) { pb.isDone })
    guard info.tmux != nil else { print("      no tmux here"); return }
    let s = RemoteTerminal.newSession()
    let (t, tb) = try await open(info, s)
    try await Task.sleep(nanoseconds: 1_500_000_000)
    try await t.write("X=forty; echo \"<$TMUX>$X\"\r")
    check("tmux", await says(tb, "<>forty"), String(decoding: tb.data.suffix(400), as: UTF8.self))
    await t.close()
    _ = await wait(5) { tb.isDone }
    check("the session stays", RemoteTerminal.parse(try await capture(RemoteTerminal.probeCommand)).sessions == [s])
    let (t2, tb2) = try await open(info, s)
    try await Task.sleep(nanoseconds: 1_000_000_000)
    try await t2.write("echo again-$X\r")
    check("found again", await says(tb2, "again-forty"))
    _ = try await capture(RemoteTerminal.killCommand(info, s) ?? "")
    check("killed", await wait(5) { tb2.isDone })
    check("no session left", RemoteTerminal.parse(try await capture(RemoteTerminal.probeCommand)).sessions.isEmpty)
}

func runAll(_ folder: String) async throws {
    let c = SSHClient(host: "127.0.0.1", port: 22)
    try await c.connect(user: NSUserName(), auth: .key(fileKey()), verify: { _, _ in true }, askPassword: { nil })
    let sftp = try await SFTPClient.open(c)
    print("connected, home \(try await sftp.realpath("."))")

    // many SFTP requests at the same time: every answer goes to its request
    let base = "/tmp/sftp_test_\(getpid())"
    try await sftp.mkdir(base)
    let bad = await withTaskGroup(of: String?.self) { g in
        for k in 0..<24 {
            g.addTask {
                do {
                    let d = base + "/d\(k)", f = d + "/f\(k).bin"
                    try await sftp.mkdir(d)
                    let data = [UInt8](repeating: UInt8(k), count: k % 4 == 0 ? 3_000_000 : 40_000 + k)
                    try await sftp.write(f, data)
                    for _ in 0..<10 {
                        let names = try await sftp.list(d).map(\.name)
                        if names != ["f\(k).bin"] { return "list \(k): \(names)" }
                        let real = try await sftp.realpath(d)
                        if !real.hasSuffix(d) { return "realpath \(k): \(real)" }
                    }
                    return try await sftp.read(f) == data ? nil : "read \(k): other bytes"
                } catch { return "\(k): \(error.localizedDescription)" }
            }
        }
        var out: [String] = []
        for await r in g { if let r = r { out.append(r) } }
        return out
    }
    check("SFTP requests at the same time", bad.isEmpty, bad.prefix(5).joined(separator: "; "))
    try? FileManager.default.removeItem(atPath: base)

    // languages
    let cap = Capture()
    let pc = try await c.openSession()
    pc.setHandler { cap.handle($0) }
    let t0 = Date()
    _ = await c.exec(pc, RemoteTools.probeCommand)
    _ = await wait(60) { cap.isDone }
    let found = RemoteTools.parse(String(decoding: cap.data, as: UTF8.self))
    print("probe \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, \(found.os): " + found.tools.map { $0.name + " " + $0.shortVersion }.joined(separator: ", "))
    check("probe", !found.tools.isEmpty && !found.os.isEmpty, String(decoding: cap.data.suffix(500), as: UTF8.self))
    let have = Set(found.tools.map(\.name))

    // the shell
    let box = Box()
    let io = RemoteShellIO(onLine: { l in box.with { $0.lines.append(l) } }, onPartial: { p in box.with { $0.partial = p } },
                           onReady: { code, dir in box.with { $0.ready.append((code, dir)) } }, onClosed: { box.with { $0.closed = true } })
    let ch = try await c.openSession()
    _ = await c.requestPTY(ch, cols: 200)
    ch.setHandler { io.handle($0) }
    check("shell request", await c.request(ch, "shell"))
    for l in RemoteShellIO.setup { try await ch.write(l + "\n") }
    let up = await wait(15) { box.with { $0.ready.count >= 1 } }
    check("shell ready", up)
    guard up else { return }
    try? await Task.sleep(nanoseconds: 300_000_000)
    check("one mark at the start", box.with { $0.ready.count == 1 }, "\(box.with { $0.ready })")

    // sends a command, answers the questions, returns lines + exit code + folder
    func run(_ cmd: String, _ inputs: [[UInt8]] = [], _ limit: Double = 90) async throws -> ([String], Int, String) {
        let n = box.with { b -> Int in b.lines = []; b.partial = ""; return b.ready.count }
        io.willRun(cmd)
        try await ch.write(cmd + "\n")
        for i in inputs {
            _ = await wait(3) { box.with { !$0.partial.isEmpty } }
            try? await Task.sleep(nanoseconds: 300_000_000)
            box.with { $0.partial = "" }
            try await ch.write(i)
        }
        let ok = await wait(limit) { box.with { $0.ready.count > n } }
        return box.with { b in (b.lines, ok ? b.ready[n].0 : -99, ok ? b.ready[n].1 : "?") }
    }
    func text(_ s: String) -> [UInt8] { Array((s + "\n").utf8) }

    var r = try await run("echo ciao")
    check("echo", r.0 == ["ciao"] && r.1 == 0, "\(r)")
    r = try await run("cd /tmp && export IDLE_X=5")
    check("cd", r.0.isEmpty && r.1 == 0 && r.2.hasSuffix("/tmp"), "\(r)")
    r = try await run("echo $IDLE_X; false")
    check("export stays, exit code", r.0 == ["5"] && r.1 == 1, "\(r)")
    r = try await run("printf 'senza a capo' # commento")
    check("no newline + comment", r.0 == ["senza a capo"], "\(r)")
    r = try await run("sleep 30", [[3]], 8)
    check("ctrl-c", r.1 == 130, "\(r)")
    r = try await run("python3 -c \"n = input('Nome: '); print('ciao', n)\"", [text("Tom")])
    check("input()", r.0 == ["Nome: Tom", "ciao Tom"] && r.1 == 0, "\(r)")
    r = try await run("python3 -q -i", [text("x = 20 + 1"), text("print(x * 2)"), text("exit()")])
    check("python3 interactive", r.0.contains("42") && r.1 == 0, "\(r)")
    r = try await run("python3 -c \"import sys; print(len(sys.stdin.read()))\" ", [text("abc"), [4]], 8)
    check("ctrl-d", r.0.contains("4"), "\(r)")
    r = try await run("python3 -c \"import sys,time\nfor i in range(5): sys.stdout.write('\\\\r%d%%' % i)\nprint()\"")
    print("      progress:", r)
    r = try await run("printf 'a\\rbb\\n'; printf '\\033[31mrosso\\033[0m\\n'")
    check("\\r and colors", r.0 == ["bb", "rosso"], "\(r)")
    r = try await run("echo àèì€🐍")
    check("utf-8", r.0 == ["àèì€🐍"], "\(r)")
    r = try await run("cat <<X\nuno\nX")
    print("      heredoc:", r)

    // Run in every language that is here
    try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let files: [String: String] = [
        "py/main.py": "import util\nprint('ok', util.f(2))\n", "py/util.py": "def f(x): return x + 1\n",
        "js/a b.js": "console.log('ok', 3)\n", "c/main.c": "#include <stdio.h>\nint g(int);\nint main(void){printf(\"ok %d\\n\", g(2));}\n",
        "c/g.c": "int g(int x){return x+1;}\n", "c/other.c": "int main(void){return 9;}\n",
        "cpp/m.cpp": "#include <iostream>\nint h();\nint main(){std::cout<<\"ok \"<<h()<<std::endl;}\n", "cpp/h.cpp": "int h(){return 3;}\n",
        "java1/One.java": "public class One { public static void main(String[] a) { System.out.println(\"ok 3\"); } }\n",
        "java2/Main.java": "package app;\npublic class Main { public static void main(String[] a) { System.out.println(\"ok \" + Two.v()); } }\n",
        "java2/Two.java": "package app;\nclass Two { static int v() { return 3; } }\n",
        "go/main.go": "package main\nimport \"fmt\"\nfunc main() { fmt.Println(\"ok 3\") }\n",
        "gomod/go.mod": "module x\n\ngo 1.20\n", "gomod/main.go": "package main\nimport \"fmt\"\nfunc main() { fmt.Println(\"ok\", v()) }\n",
        "gomod/v.go": "package main\nfunc v() int { return 3 }\n",
        "rs/a.rs": "fn main() { println!(\"ok 3\"); }\n",
        "crate/Cargo.toml": "[package]\nname = \"x\"\nversion = \"0.1.0\"\nedition = \"2021\"\n", "crate/src/main.rs": "fn main() { println!(\"ok 3\"); }\n",
        "sw/a.swift": "print(\"ok 3\")\n", "rb/a.rb": "puts 'ok 3'\n", "php/a.php": "<?php echo \"ok 3\\n\";\n", "pl/a.pl": "print \"ok 3\\n\";\n",
        "lua/a.lua": "print('ok 3')\n", "r/a.R": "cat('ok 3\\n')\n", "sh/a.sh": "echo ok 3\n", "zsh/a.zsh": "echo ok 3\n",
        "sql/a.sql": "select 'ok 3';\n", "ps/a.ps1": "Write-Output 'ok 3'\n", "tcl/a.tcl": "puts {ok 3}\n", "awk/a.awk": "BEGIN { print \"ok 3\" }\n",
        "kt/a.kt": "fun main() { println(\"ok 3\") }\n", "f90/a.f90": "print *, 'ok 3'\nend\n", "mk/Makefile": "all:\n\t@echo ok 3\n",
        "ts/a.ts": "const x: number = 3; console.log('ok', x)\n", "m/a.m": "#import <Foundation/Foundation.h>\nint main() { puts(\"ok 3\"); }\n"
    ]
    for (p, t) in files {
        let u = URL(fileURLWithPath: folder + "/" + p)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try t.write(to: u, atomically: true, encoding: .utf8)
    }
    let mains = ["py/main.py", "js/a b.js", "c/main.c", "cpp/m.cpp", "java1/One.java", "java2/Main.java", "go/main.go", "gomod/main.go",
                 "rs/a.rs", "crate/src/main.rs", "sw/a.swift", "rb/a.rb", "php/a.php", "pl/a.pl", "lua/a.lua", "r/a.R", "sh/a.sh", "zsh/a.zsh",
                 "sql/a.sql", "ps/a.ps1", "tcl/a.tcl", "awk/a.awk", "kt/a.kt", "f90/a.f90", "mk/Makefile", "ts/a.ts", "m/a.m"]
    for p in mains {
        switch RemoteTools.command(for: p, have: have, files: Set(files.keys), root: folder, text: { files[$0] ?? "" }) {
        case .run(let cmd):
            let d = folder + "/" + (p as NSString).deletingLastPathComponent
            let r = try await run("cd \(RemoteTools.quote(d)) && \(cmd)", [], 150)
            check("run \(p): \(cmd)", r.1 == 0 && r.0.contains { $0.contains("ok 3") }, "\(r.1) \(r.0.suffix(6))")
        case .missing(let l): print("      \(p): not here (\(l))")
        case .unknown: check("run \(p)", false, "unknown")
        }
    }
    let cu = RemoteTools.command(for: "py/main.py", have: have, custom: ["py": "cd $dir && python3 $fileName # $fileNameWithoutExt"], root: "/r")
    check("executorMap", cu == .run("cd /r/py/ && python3 main.py # main"), "\(cu)")
    check("missing", RemoteTools.command(for: "a.c", have: []) == .missing("gcc, clang or cc"))
    try await terminal(c)
    r = try await run("exit", [], 3)
    let gone = await wait(3) { box.with { $0.closed } }
    check("exit closes the shell", gone)
    await c.disconnect()
}

setvbuf(stdout, nil, _IONBF, 0)
if CommandLine.arguments.dropFirst().first == "key" {
    var w = SSHWriter()
    w.string("ssh-ed25519")
    w.string([UInt8](fileKey().publicKey.rawRepresentation))
    print("ssh-ed25519 " + Data(w.bytes).base64EncodedString() + " ssh_test")
} else if CommandLine.arguments.dropFirst().first == "terminal" {
    do {
        let c = SSHClient(host: "127.0.0.1", port: 22)
        try await c.connect(user: NSUserName(), auth: .key(fileKey()), verify: { _, _ in true }, askPassword: { nil })
        try await terminal(c)
        await c.disconnect()
        // a server that says nothing, and an attempt canceled meanwhile (port 2299: nc -lk, run.sh)
        for cut in [false, true] {
            let m = SSHClient(host: "127.0.0.1", port: 2299), t0 = Date()
            await m.setAnswerTime(3)
            if cut { Task { try await Task.sleep(nanoseconds: 1_000_000_000); await m.disconnect() } }
            var why = "connected?"
            do { try await m.connect(user: "x", auth: .password("x"), verify: { _, _ in true }) } catch { why = error.localizedDescription }
            let s = Date().timeIntervalSince(t0)
            check(cut ? "cancel while connecting" : "silent server", cut ? s < 2 : (s > 2.5 && s < 5 && why.contains("answer")), "\(s) \(why)")
        }
    } catch { print("FAIL  \(error.localizedDescription)"); failures += 1 }
    print(failures == 0 ? "ALL OK" : "\(failures) failed")
} else {
    do { try await runAll(CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "/tmp/ssh_test_files") }
    catch { print("FAIL  \(error.localizedDescription)"); failures += 1 }
    print(failures == 0 ? "ALL OK" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
