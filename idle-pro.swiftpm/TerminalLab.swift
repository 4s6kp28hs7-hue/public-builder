#if DEBUG
import SwiftUI
import CryptoKit

// MARK: - The SSH terminal tried in the simulator (tools/terminal_test/run.sh, only in debug builds: the IPA doesn't have it)
// The app connects to the sshd of that Mac and uses its own tools like an AI would. What needs the Mac (a screenshot, the
// connection cut) is asked with a file "<name>.ask", which the script removes when it's done.
@MainActor
enum TerminalLab {
    nonisolated private static func env(_ k: String) -> String? { ProcessInfo.processInfo.environment[k] }
    nonisolated static var key: Curve25519.Signing.PrivateKey? {
        env("LAB_KEY").flatMap { Data(base64Encoded: $0) }.flatMap { try? Curve25519.Signing.PrivateKey(rawRepresentation: $0) }
    }
    private static let out = "/tmp/lab/"
    private static var log = ""
    private static var begun = false

    private static func say(_ s: String) {
        log += s + "\n"
        try? log.write(toFile: out + "result.txt", atomically: true, encoding: .utf8)
    }

    private static func ask(_ name: String) async {
        FileManager.default.createFile(atPath: out + name + ".ask", contents: nil)
        for _ in 0..<600 where FileManager.default.fileExists(atPath: out + name + ".ask") { await pause(0.1) }
    }

    private static func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    static func start(_ v: ContentView) {
        guard !begun, let host = env("LAB_HOST"), let h = RemoteHost.parse(host) else { return }
        begun = true
        let r = v.remote
        Task {
            while true {
                if let q = r.question { q.reply(q.kind == .hostKey ? "yes" : nil) }
                await pause(0.2)
            }
        }
        Task {
            await pause(4)
            @MainActor func tool(_ a: String, _ i: [String: Any] = [:]) async -> String {
                let x = await v.terminalsTool(a, i)
                say("--- \(a) \(i)\n\(x.isError ? "ERROR " : "")\(x.text)\n")
                return x.text
            }
            @MainActor func check(_ what: String, _ ok: Bool) { say((ok ? "ok    " : "FAIL  ") + what) }
            @MainActor func connected(_ s: Double) async -> Bool {
                for _ in 0..<Int(s * 5) { if r.isConnected, r.status == nil, r.screens.contains(where: { $0.state == .running }) { return true }; await pause(0.2) }
                return false
            }
            r.connect(h)
            check("connected, the terminal opened by itself", await connected(40))
            guard let t = r.screens.first else { say("notice: \(v.notifications.items.map(\.message))"); say("END"); return }
            await pause(3)
            _ = await tool("list")
            check("tmux used", t.tmux != nil)
            var x = await tool("run", ["command": "X=forty; stty size; echo \"$TERM $LANG\"; pwd"])
            check("stty size", x.contains(t.sizeText.split(separator: "×").reversed().joined(separator: " ")))
            await ask("shot-1-shell")
            _ = await tool("run", ["command": "for i in 0 1 2 3 4 5 6 7; do printf \"\\e[3${i}m color$i \\e[9${i}m bright$i \\e[48;5;$((i*20+20))m  \\e[0m\"; done; echo; printf '\\e[38;2;255;120;0mtruecolor\\e[0m àèì ┌──┐ 你好 🙂\\n'"])
            await ask("shot-2-colors")
            _ = await tool("run", ["command": "vim -u NONE -N /tmp/lab/vim.out"])
            _ = await tool("keys", ["keys": "i c i a o space ù enter d u e escape"])
            await ask("shot-3-vim")
            x = await tool("keys", ["keys": "up x : w q enter"])
            let saved = (try? String(contentsOfFile: out + "vim.out", encoding: .utf8)) ?? ""
            check("vim: \(saved.debugDescription)", saved == "cia ù\ndue\n" || saved == "cio ù\ndue\n")
            _ = await tool("run", ["command": "htop"])
            await ask("shot-4-htop")
            v.panelMaximized = true
            await pause(2)
            await ask("shot-5-htop-big")
            _ = await tool("keys", ["keys": "f10"])
            x = await tool("run", ["command": "clear; stty size"])
            check("size after maximizing", x.contains(t.sizeText.split(separator: "×").reversed().joined(separator: " ")))
            _ = await tool("run", ["command": "claude"])
            await pause(4)
            await ask("shot-6-claude")
            _ = await tool("read")
            v.panelMaximized = false
            await pause(2)
            await ask("shot-7-claude-small")
            _ = await tool("keys", ["keys": "ctrl+c ctrl+c"])
            _ = await tool("keys", ["keys": "ctrl+c"])
            _ = await tool("run", ["command": "clear; tmux new-session -s mine"])
            await ask("shot-8-tmux-of-the-user")
            _ = await tool("keys", ["keys": "ctrl+b d"])
            _ = await tool("run", ["command": "tmux kill-server; clear"])
            // the connection is cut
            await ask("cut")
            await pause(3)
            say("state after the cut: \(t.stateText), reconnecting \(r.reconnecting)")
            check("connected again", await connected(40))
            await pause(2)
            x = await tool("run", ["command": "echo found-$X"])
            check("the same shell", x.contains("found-forty"))
            // two at once, side by side
            v.splitTerminal()
            await pause(4)
            _ = await tool("run", ["command": "seq 1 300"])
            _ = await tool("read", ["lines": 60])
            await ask("shot-9-split")
            _ = await tool("run", ["command": "exit"])
            await pause(1.5)
            check("exit closes its tab", r.screens.count == 1)
            // the keyboard on screen and the bar of the keys
            SettingsStore.shared.terminalKeyBar = .keyboard
            v.terms.focus(v.terms.sessions.first { $0.real === t }?.id ?? UUID())
            _ = t.view.becomeFirstResponder()
            await pause(2)
            say("keyboard over the terminal: \(ScreenKeyboard.shared.overTerminal), \(t.sizeText)")
            await ask("shot-10-keyboard")
            t.view.resignFirstResponder()
            SettingsStore.shared.terminalKeyBar = .always
            await pause(1)
            await ask("shot-11-bar-always")
            // a lot of output: how long, and is the interface free?
            var worst = 0.0, last = Date()
            let beat = Task { while !Task.isCancelled { let n = Date(); worst = max(worst, n.timeIntervalSince(last)); last = n; try? await Task.sleep(nanoseconds: 10_000_000) } }
            let t0 = Date()
            _ = await tool("run", ["command": "clear; seq 1 200000 | tail -c 1200000; echo finished"])
            beat.cancel()
            say(String(format: "1.2 MB printed: %.1f s, longest block %.0f ms", Date().timeIntervalSince(t0) - 1, worst * 1000))
            // without tmux: a new shell and a notice
            await ask("notmux")
            await ask("cut")
            await pause(3)
            check("connected again (2)", await connected(40))
            await pause(3)
            _ = await tool("read")
            check("no tmux now", t.tmux == nil)
            _ = await tool("run", ["command": "echo new-$X-"])
            await ask("shot-12-new-shell")
            r.disconnect()
            await pause(3)
            check("closed", !r.isConnected && r.screens.isEmpty && v.terms.sessions.count == 1)
            await ask("shot-13-closed")
            await ask("tmux")
            r.connect(h)
            check("connected (3)", await connected(40))
            await pause(3)
            x = await tool("run", ["command": "echo back-$X"])
            check("the session of before is found", x.contains("back-forty"))
            r.disconnect()
            await pause(1.5)
            await ask("shot-14-question")
            say("END")
        }
    }
}
#endif
