import SwiftUI
import UIKit

// MARK: - Keyboard Shortcuts (⌘K ⌘S in VS Code) and keybindings.json
// The editor commands can get another key combination (or none). Same names and file format as
// VS Code: [{ "key": "alt+up", "command": "editor.action.moveLinesUpAction" }].

struct KeyCombo: Codable, Hashable {
    var key: String          // "up", "d", "f5", "[", …
    var mods: Int            // UIKeyModifierFlags raw value

    var flags: UIKeyModifierFlags { UIKeyModifierFlags(rawValue: mods) }

    init(_ key: String, _ flags: UIKeyModifierFlags = []) {
        self.key = key.lowercased()
        mods = flags.intersection([.command, .shift, .alternate, .control]).rawValue
    }

    // what UIKeyCommand wants
    var input: String {
        switch key {
        case "up": return UIKeyCommand.inputUpArrow
        case "down": return UIKeyCommand.inputDownArrow
        case "left": return UIKeyCommand.inputLeftArrow
        case "right": return UIKeyCommand.inputRightArrow
        case "escape": return UIKeyCommand.inputEscape
        case "tab": return "\t"
        case "enter": return "\r"
        case "space": return " "
        case "backspace": return "\u{8}"
        case "f1": return UIKeyCommand.f1
        case "f2": return UIKeyCommand.f2
        case "f3": return UIKeyCommand.f3
        case "f4": return UIKeyCommand.f4
        case "f5": return UIKeyCommand.f5
        case "f6": return UIKeyCommand.f6
        case "f7": return UIKeyCommand.f7
        case "f8": return UIKeyCommand.f8
        case "f9": return UIKeyCommand.f9
        case "f10": return UIKeyCommand.f10
        case "f11": return UIKeyCommand.f11
        case "f12": return UIKeyCommand.f12
        default: return key
        }
    }

    // ⇧⌥↑, as shown in menus and in the Keyboard Shortcuts list
    var label: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.alternate) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        let names: [String: String] = ["up": "↑", "down": "↓", "left": "←", "right": "→", "escape": "Esc",
                                       "tab": "⇥", "enter": "↩", "space": "Space", "backspace": "⌫"]
        return s + (names[key] ?? key.uppercased())
    }

    // "cmd+shift+l" (the format of keybindings.json)
    var string: String {
        var parts: [String] = []
        if flags.contains(.control) { parts.append("ctrl") }
        if flags.contains(.shift) { parts.append("shift") }
        if flags.contains(.alternate) { parts.append("alt") }
        if flags.contains(.command) { parts.append("cmd") }
        parts.append(key)
        return parts.joined(separator: "+")
    }

    static func parse(_ s: String) -> KeyCombo? {
        let parts = s.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, !last.isEmpty else { return nil }
        var f: UIKeyModifierFlags = []
        for p in parts.dropLast() {
            switch p {
            case "cmd", "meta", "command": f.insert(.command)
            case "shift": f.insert(.shift)
            case "alt", "option", "opt": f.insert(.alternate)
            case "ctrl", "control": f.insert(.control)
            default: return nil
            }
        }
        return KeyCombo(last, f)
    }
}

// An editor command that can be bound to keys
struct EditorCommand: Identifiable {
    let id: String           // the VS Code command name
    let title: String
    let selector: Selector
    let defaultKey: KeyCombo?

    static let all: [EditorCommand] = [
        EditorCommand(id: "editor.action.moveLinesUpAction", title: "Move Line Up",
                      selector: #selector(CodeTextView.moveLineUp), defaultKey: KeyCombo("up", .alternate)),
        EditorCommand(id: "editor.action.moveLinesDownAction", title: "Move Line Down",
                      selector: #selector(CodeTextView.moveLineDown), defaultKey: KeyCombo("down", .alternate)),
        EditorCommand(id: "editor.action.copyLinesUpAction", title: "Copy Line Up",
                      selector: #selector(CodeTextView.copyLineUp), defaultKey: KeyCombo("up", [.alternate, .shift])),
        EditorCommand(id: "editor.action.copyLinesDownAction", title: "Copy Line Down",
                      selector: #selector(CodeTextView.copyLineDown), defaultKey: KeyCombo("down", [.alternate, .shift])),
        EditorCommand(id: "editor.action.insertCursorAbove", title: "Add Cursor Above",
                      selector: #selector(CodeTextView.cursorAbove), defaultKey: KeyCombo("up", [.alternate, .command])),
        EditorCommand(id: "editor.action.insertCursorBelow", title: "Add Cursor Below",
                      selector: #selector(CodeTextView.cursorBelow), defaultKey: KeyCombo("down", [.alternate, .command])),
        EditorCommand(id: "editor.action.addSelectionToNextFindMatch", title: "Add Selection To Next Find Match",
                      selector: #selector(CodeTextView.nextOccurrence), defaultKey: KeyCombo("d", .command)),
        EditorCommand(id: "editor.action.selectHighlights", title: "Select All Occurrences of Find Match",
                      selector: #selector(CodeTextView.allOccurrences), defaultKey: KeyCombo("l", [.command, .shift])),
        EditorCommand(id: "editor.fold", title: "Fold",
                      selector: #selector(CodeTextView.foldKey), defaultKey: KeyCombo("[", [.alternate, .command])),
        EditorCommand(id: "editor.unfold", title: "Unfold",
                      selector: #selector(CodeTextView.unfoldKey), defaultKey: KeyCombo("]", [.alternate, .command])),
        EditorCommand(id: "editor.foldAll", title: "Fold All",
                      selector: #selector(CodeTextView.foldAllKey), defaultKey: nil),
        EditorCommand(id: "editor.unfoldAll", title: "Unfold All",
                      selector: #selector(CodeTextView.unfoldAllKey), defaultKey: nil),
        EditorCommand(id: "editor.action.fontZoomIn", title: "Editor Font Zoom In",
                      selector: #selector(CodeTextView.fontBigger), defaultKey: KeyCombo("=", .command)),
        EditorCommand(id: "editor.action.fontZoomOut", title: "Editor Font Zoom Out",
                      selector: #selector(CodeTextView.fontSmaller), defaultKey: KeyCombo("-", .command)),
        EditorCommand(id: "editor.action.fontZoomReset", title: "Editor Font Zoom Reset",
                      selector: #selector(CodeTextView.fontReset), defaultKey: KeyCombo("0", .command)),
        EditorCommand(id: "workbench.action.debug.start", title: "Start Debugging / Continue",
                      selector: #selector(CodeTextView.f5Key), defaultKey: KeyCombo("f5")),
        EditorCommand(id: "workbench.action.debug.run", title: "Run Without Debugging",
                      selector: #selector(CodeTextView.ctrlF5Key), defaultKey: KeyCombo("f5", .control)),
        EditorCommand(id: "workbench.action.debug.stop", title: "Stop",
                      selector: #selector(CodeTextView.shiftF5Key), defaultKey: KeyCombo("f5", .shift)),
        EditorCommand(id: "editor.debug.action.toggleBreakpoint", title: "Toggle Breakpoint",
                      selector: #selector(CodeTextView.f9Key), defaultKey: KeyCombo("f9")),
        EditorCommand(id: "workbench.action.debug.stepOver", title: "Step Over",
                      selector: #selector(CodeTextView.f10Key), defaultKey: KeyCombo("f10")),
        EditorCommand(id: "workbench.action.debug.stepInto", title: "Step Into",
                      selector: #selector(CodeTextView.f11Key), defaultKey: KeyCombo("f11")),
        EditorCommand(id: "workbench.action.debug.stepOut", title: "Step Out",
                      selector: #selector(CodeTextView.shiftF11Key), defaultKey: KeyCombo("f11", .shift)),
        EditorCommand(id: "workbench.action.debug.stepBack", title: "Step Back",
                      selector: #selector(CodeTextView.stepBackKey), defaultKey: nil),
        EditorCommand(id: "workbench.action.debug.reverseContinue", title: "Reverse Continue",
                      selector: #selector(CodeTextView.reverseContinueKey), defaultKey: nil),
    ]
}

final class Keybindings: ObservableObject {
    static let shared = Keybindings()

    // the user's changes: a combination, or nil = removed
    @Published private(set) var user: [String: KeyCombo?] = [:]
    private let storeKey = "keybindings.v1"

    private init() {
        if let d = UserDefaults.standard.data(forKey: storeKey),
           let u = try? JSONDecoder().decode([String: KeyCombo?].self, from: d) { user = u }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(user) { UserDefaults.standard.set(d, forKey: storeKey) }
    }

    func key(for c: EditorCommand) -> KeyCombo? {
        if let u = user[c.id] { return u }
        return c.defaultKey
    }

    func isUser(_ c: EditorCommand) -> Bool { user[c.id] != nil }

    func set(_ c: EditorCommand, _ k: KeyCombo?) {
        user.updateValue(k, forKey: c.id)
        save()
    }

    func reset(_ c: EditorCommand) {
        user.removeValue(forKey: c.id)
        save()
    }

    // the command that already has this combination (to warn before taking it)
    func command(using k: KeyCombo, except id: String) -> EditorCommand? {
        EditorCommand.all.first { $0.id != id && key(for: $0) == k }
    }

    // MARK: keybindings.json

    func json() -> String {
        var lines = ["// Place your key bindings in this file to override the defaults",
                     "// \"key\": cmd, shift, alt, ctrl + a key (up, down, f5, d, [ …); \"-command\" removes a default one",
                     "["]
        var entries: [String] = []
        for c in EditorCommand.all {
            guard let u = user[c.id] else { continue }
            if let k = u {
                entries.append("    {\n        \"key\": \"\(k.string)\",\n        \"command\": \"\(c.id)\"\n    }")
            } else if let d = c.defaultKey {
                entries.append("    {\n        \"key\": \"\(d.string)\",\n        \"command\": \"-\(c.id)\"\n    }")
            }
        }
        lines.append(entries.joined(separator: ",\n"))
        lines.append("]")
        return lines.joined(separator: "\n")
    }

    // nil = everything fine; otherwise what's wrong
    func apply(json text: String) -> String? {
        guard let data = JSONText.clean(text).data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return "keybindings.json isn't valid JSON: it must be a list [ { \"key\": …, \"command\": … } ]."
        }
        var newUser: [String: KeyCombo?] = [:]
        var problems: [String] = []
        for e in arr {
            guard var cmd = e["command"] as? String else { problems.append("an entry without \"command\""); continue }
            let removing = cmd.hasPrefix("-")
            if removing { cmd.removeFirst() }
            guard EditorCommand.all.contains(where: { $0.id == cmd }) else { problems.append("unknown command \(cmd)"); continue }
            if removing {
                newUser.updateValue(nil, forKey: cmd)
            } else if let ks = e["key"] as? String, let k = KeyCombo.parse(ks) {
                newUser.updateValue(k, forKey: cmd)
            } else {
                problems.append("invalid key for \(cmd)")
            }
        }
        user = newUser
        save()
        return problems.isEmpty ? nil : "Saved, but: " + problems.joined(separator: "; ")
    }
}

// JSON with comments and trailing commas, as VS Code accepts it
enum JSONText {
    static func clean(_ s: String) -> String {
        var out = ""
        var inString = false
        var escape = false
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if inString {
                out.append(c)
                if escape { escape = false } else if c == "\\" { escape = true } else if c == "\"" { inString = false }
                i = s.index(after: i)
                continue
            }
            if c == "\"" { inString = true; out.append(c); i = s.index(after: i); continue }
            if c == "/", s.index(after: i) < s.endIndex, s[s.index(after: i)] == "/" {
                while i < s.endIndex && s[i] != "\n" { i = s.index(after: i) }
                continue
            }
            out.append(c)
            i = s.index(after: i)
        }
        // trailing commas before } or ]
        if let re = try? NSRegularExpression(pattern: ",\\s*([}\\]])") {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1")
        }
        return out
    }
}

// MARK: - Catching a key combination (a hidden view that gets the keyboard)

struct KeyCaptureView: UIViewRepresentable {
    let onKey: (KeyCombo) -> Void

    func makeUIView(context: Context) -> CaptureView {
        let v = CaptureView()
        v.onKey = onKey
        DispatchQueue.main.async { v.becomeFirstResponder() }
        return v
    }

    func updateUIView(_ v: CaptureView, context: Context) { v.onKey = onKey }

    final class CaptureView: UIView {
        var onKey: ((KeyCombo) -> Void)?
        override var canBecomeFirstResponder: Bool { true }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            for p in presses {
                guard let k = p.key else { continue }
                if let name = CaptureView.name(k) {
                    onKey?(KeyCombo(name, k.modifierFlags))
                    return
                }
            }
            super.pressesBegan(presses, with: event)
        }

        static func name(_ k: UIKey) -> String? {
            switch k.keyCode {
            case .keyboardUpArrow: return "up"
            case .keyboardDownArrow: return "down"
            case .keyboardLeftArrow: return "left"
            case .keyboardRightArrow: return "right"
            case .keyboardEscape: return "escape"
            case .keyboardTab: return "tab"
            case .keyboardReturnOrEnter: return "enter"
            case .keyboardSpacebar: return "space"
            case .keyboardDeleteOrBackspace: return "backspace"
            case .keyboardF1: return "f1"
            case .keyboardF2: return "f2"
            case .keyboardF3: return "f3"
            case .keyboardF4: return "f4"
            case .keyboardF5: return "f5"
            case .keyboardF6: return "f6"
            case .keyboardF7: return "f7"
            case .keyboardF8: return "f8"
            case .keyboardF9: return "f9"
            case .keyboardF10: return "f10"
            case .keyboardF11: return "f11"
            case .keyboardF12: return "f12"
            case .keyboardLeftShift, .keyboardRightShift, .keyboardLeftAlt, .keyboardRightAlt,
                 .keyboardLeftControl, .keyboardRightControl, .keyboardLeftGUI, .keyboardRightGUI, .keyboardCapsLock:
                return nil                      // a modifier alone: wait for the real key
            default:
                let c = k.charactersIgnoringModifiers.lowercased()
                return c.isEmpty ? nil : c
            }
        }
    }
}

// MARK: - The Keyboard Shortcuts editor (a tab, like VS Code)

struct KeyboardShortcutsView: View {
    let onOpenJSON: () -> Void
    @ObservedObject private var kb = Keybindings.shared
    @State private var query = ""
    @State private var editing: EditorCommand?
    @State private var captured: KeyCombo?

    private var rows: [EditorCommand] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return EditorCommand.all }
        return EditorCommand.all.filter {
            $0.title.lowercased().contains(q) || $0.id.lowercased().contains(q)
                || (kb.key(for: $0)?.label.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("", text: $query, prompt: Text("Type to search in keybindings").foregroundStyle(Color(hex: 0x989898)))
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                    .agentField("keybindings.search", "Type to search in keybindings", text: $query)
                ActionButton(icon: .json, help: "Open Keyboard Shortcuts (JSON)", agentID: "keybindings.json", action: onOpenJSON)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            header
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { pair in row(pair.element, odd: pair.offset % 2 == 1) }
                }
            }
        }
        .background(VS.editor)
        .overlay { if let c = editing { capture(c) } }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Command").frame(maxWidth: .infinity, alignment: .leading)
            Text("Keybinding").frame(width: 160, alignment: .leading)
            Text("Source").frame(width: 80, alignment: .leading)
        }
        .font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.fg)
        .padding(.horizontal, 16).frame(height: 26)
        .background(VS.tabsBar)
    }

    private func row(_ c: EditorCommand, odd: Bool) -> some View {
        let k = kb.key(for: c)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(c.title).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                Text(c.id).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let k = k {
                    Text(k.label)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(VS.fg)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color(hex: 0x8B8B8B).opacity(0.17), in: RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(hex: 0x8B8B8B).opacity(0.4), lineWidth: 1))
                } else {
                    Text("—").font(.system(size: 12)).foregroundStyle(VS.descFg)
                }
            }
            .frame(width: 160, alignment: .leading)
            Text(kb.isUser(c) ? "User" : "Default").font(.system(size: 12)).foregroundStyle(VS.descFg)
                .frame(width: 80, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .frame(height: 38)
        .background(odd ? Color.white.opacity(0.03) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { captured = nil; editing = c }
        // Claude reads the row; to change a key it uses the keybindings tool (the capture needs a real keyboard)
        .agentControl("keybindings.row:" + c.id, c.title + " — " + (k?.label ?? "no key") + (kb.isUser(c) ? " (User)" : "")
                        + ": tap opens the key capture (needs a real keyboard: use the keybindings tool instead)",
                      role: "item") { captured = nil; editing = c }
        .vsContextMenu(agent: "keybindings.row:" + c.id) {
            var m: [VSMenuItem] = []
            m.append(.item("Change Keybinding…") { captured = nil; editing = c })
            m.append(.item("Remove Keybinding", enabled: k != nil) { kb.set(c, nil) })
            m.append(.item("Reset Keybinding", enabled: kb.isUser(c)) { kb.reset(c) })
            m.append(.separator)
            m.append(.item("Copy Command ID") { UIPasteboard.general.string = c.id })
            return m
        }
    }

    // "Press desired key combination and then press Save"
    private func capture(_ c: EditorCommand) -> some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { editing = nil }
            VStack(spacing: 12) {
                Text(c.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                Text("Press desired key combination, then Save").font(.system(size: 12)).foregroundStyle(VS.descFg)
                Text(captured?.label ?? "…")
                    .font(.system(size: 20, design: .monospaced)).foregroundStyle(VS.fg)
                    .frame(minWidth: 160, minHeight: 40)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(VS.accent, lineWidth: 1))
                    .background(KeyCaptureView { k in captured = k }.frame(width: 1, height: 1).opacity(0.01))
                if let k = captured, let other = kb.command(using: k, except: c.id) {
                    Text("Already used by \(other.title): it will lose it.")
                        .font(.system(size: 12)).foregroundStyle(VS.warningFg)
                }
                HStack(spacing: 8) {
                    VSButton(title: "Cancel", secondary: true) { editing = nil }
                    VSButton(title: "Save", enabled: captured != nil) {
                        if let k = captured {
                            if let other = kb.command(using: k, except: c.id) { kb.set(other, nil) }
                            kb.set(c, k)
                        }
                        editing = nil
                    }
                }
            }
            .padding(20)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.4), radius: 12, y: 4)
        }
    }
}
