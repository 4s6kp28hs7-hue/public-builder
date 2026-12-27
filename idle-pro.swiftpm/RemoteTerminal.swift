import Foundation

// MARK: - The real terminal of Remote - SSH (27 Dec): what runs on the computer, and the bytes of the keys
// Only Foundation here (no UI): tools/ssh_test compiles this file and tries it against a real sshd.
//
// Each SSH terminal is a login shell of the computer with its own pseudo-terminal (xterm-256color), so vim, htop, tmux
// and Claude Code work. When tmux is installed there, the shell runs inside a session of a tmux of ours
// (its own socket, "idlepro": the tmux of the user, its settings and its sessions are never touched), without
// status bar and without prefix key: nobody sees it, but when the connection drops or the app is closed the
// programs go on, and the terminal is found again as it was.
enum RemoteTerminal {

    // what the computer has
    struct Info: Equatable {
        var unix = false                         // it has sh (not Windows)
        var tmux: String?                        // the path of tmux, nil when it isn't there or is too old
        var sessions: [String] = []              // ours, still open there
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private static func sh(_ script: String) -> String { "sh -c " + quote(script) }

    // the PATH of a command sent by SSH is short: the usual places of tmux are looked at one by one
    static let probeCommand = sh("""
    printf 'IDLETERM|%s\\n' "$(uname -s)"
    PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:/home/linuxbrew/.linuxbrew/bin:$HOME/.local/bin:$HOME/bin"
    t=$(command -v tmux 2>/dev/null) || exit 0
    printf 'IDLETMUX|%s|%s\\n' "$t" "$("$t" -V 2>/dev/null)"
    "$t" -L idlepro list-sessions -F 'IDLESESSION|#{session_name}' 2>/dev/null
    exit 0
    """)

    static func parse(_ out: String) -> Info {
        var i = Info()
        for raw in out.split(whereSeparator: \.isNewline) {
            let f = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            switch f[0] {
            case "IDLETERM": i.unix = true
            case "IDLETMUX" where f.count == 3 && f[1].hasPrefix("/") && recent(f[2]): i.tmux = f[1]
            case "IDLESESSION" where f.count == 2 && isOurs(f[1]): i.sessions.append(f[1])
            default: break
            }
        }
        if i.tmux == nil { i.sessions = [] }
        return i
    }

    // "tmux 3.3a", "tmux next-3.4": the mouse works like this from 2.1
    static func recent(_ version: String) -> Bool {
        guard let r = version.range(of: "[0-9]+\\.[0-9]+", options: .regularExpression) else { return version.contains("master") }
        let n = version[r].split(separator: ".").compactMap { Int($0) }
        return n[0] > 2 || (n[0] == 2 && n[1] >= 1)
    }

    static func newSession() -> String { "idle-" + String(UInt32.random(in: 0x100000...0xFFFFFF), radix: 16) }
    static func isOurs(_ name: String) -> Bool { name.range(of: "^idle-[0-9a-f]{6}$", options: .regularExpression) != nil }

    // -q: what an older tmux doesn't know is skipped
    private static let settings = [
        "set -g prefix None", "set -gq prefix2 None", "set -g status off", "set -g mouse on", "set -g history-limit 10000",
        "set -g default-terminal screen-256color", "set -ga terminal-overrides ,xterm-256color:Tc",
        "set -sq escape-time 0", "set -sq extended-keys on", "set -sq focus-events on", "set -sq set-clipboard on",
        "set -gq window-size latest", "set -gq allow-passthrough on",
        "set -g set-titles on", "set -g set-titles-string \"#{pane_current_command}\""]

    // The command of a terminal: a login shell in folder, in the session when there is tmux (made, or found again)
    static func startCommand(_ info: Info, folder: String, session: String?, cols: Int, rows: Int) -> String {
        // without a language programs would write only ASCII (accents, the lines of the boxes)
        var s = """
        cd \(quote(folder)) 2>/dev/null || cd
        if [ -z "$LANG$LC_ALL$LC_CTYPE" ]; then case "$(uname -s)" in Darwin) LANG=en_US.UTF-8 ;; *) LANG=C.UTF-8 ;; esac; export LANG; fi
        export COLORTERM=truecolor
        S=${SHELL:-/bin/sh}

        """
        if let t = info.tmux, let name = session, isOurs(name) {
            let lines = settings.map(quote).joined(separator: " ")
            // without TMUX in the shell, the user can start their own tmux inside
            s += """
            T=\(quote(t))
            if ! "$T" -L idlepro has-session -t \(name) 2>/dev/null; then
              C=${XDG_CACHE_HOME:-$HOME/.cache}/idlepro; mkdir -p "$C"; printf '%s\\n' \(lines) > "$C/tmux.conf"
              "$T" -u -L idlepro -f "$C/tmux.conf" new-session -d -s \(name) -x \(cols) -y \(rows) "exec env -u TMUX -u TMUX_PANE '$S' -l"
            fi
            exec "$T" -u -L idlepro attach-session -d -t \(name)
            """
        } else {
            s += "exec \"$S\" -l"
        }
        return sh(s)
    }

    static func killCommand(_ info: Info, _ session: String) -> String? {
        guard let t = info.tmux, isOurs(session) else { return nil }
        return sh("\(quote(t)) -L idlepro kill-session -t \(session)")
    }

    // MARK: Keys

    // "up", "ctrl+c", "shift+tab", "alt+enter", "f5", "a" → what a terminal sends. app: the program asked for the other
    // arrows (vim). nil: no such key
    static func bytes(_ key: String, app: Bool = false) -> [UInt8]? {
        // "+" alone, or at the end ("ctrl++"), is the key itself
        var parts = key.split(separator: "+", omittingEmptySubsequences: true).map(String.init)
        if key.hasSuffix("+") { parts.append("+") }
        guard let name = parts.popLast() else { return nil }
        var shift = false, alt = false, ctrl = false
        for m in parts {
            switch m.lowercased() {
            case "shift": shift = true
            case "alt", "option", "opt", "meta": alt = true
            case "ctrl", "control": ctrl = true
            default: return nil
            }
        }
        let mod = 1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (ctrl ? 4 : 0)
        let esc: UInt8 = 0x1B
        func csi(_ s: String) -> [UInt8] { [esc] + Array(("[" + s).utf8) }
        let low = name.lowercased()

        let letters: [String: String] = ["up": "A", "down": "B", "right": "C", "left": "D", "home": "H", "end": "F"]
        if let l = letters[low] { return mod > 1 ? csi("1;\(mod)\(l)") : (app ? [esc] + Array(("O" + l).utf8) : csi(l)) }
        let numbers: [String: Int] = ["insert": 2, "delete": 3, "pageup": 5, "pagedown": 6, "f5": 15, "f6": 17, "f7": 18, "f8": 19,
                                      "f9": 20, "f10": 21, "f11": 23, "f12": 24]
        if let n = numbers[low] { return csi(mod > 1 ? "\(n);\(mod)~" : "\(n)~") }
        if let i = ["f1", "f2", "f3", "f4"].firstIndex(of: low) {
            let l = ["P", "Q", "R", "S"][i]
            return mod > 1 ? csi("1;\(mod)\(l)") : [esc] + Array(("O" + l).utf8)
        }
        let before: [UInt8] = alt ? [esc] : []
        switch low {
        case "return", "enter": return before + [13]
        case "escape", "esc": return before + [esc]
        case "tab": return shift ? csi("Z") : before + [9]
        case "backspace": return before + [ctrl ? 8 : 0x7F]
        case "space": return before + [ctrl ? 0 : 32]
        default: break
        }
        guard name.count == 1 else { return nil }
        if ctrl {
            guard let c = name.uppercased().utf8.first, name.utf8.count == 1 else { return nil }
            switch c {
            case 0x40...0x5F: return before + [c - 0x40]         // @ A…Z [ \ ] ^ _
            case 0x2D, 0x2F: return before + [0x1F]              // - and / are Ctrl-_ on every terminal
            case 0x3F: return before + [0x7F]
            default: return nil
            }
        }
        return before + Array((shift ? name.uppercased() : name).utf8)
    }
}
