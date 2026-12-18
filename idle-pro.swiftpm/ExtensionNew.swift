import SwiftUI

// MARK: - "Write your own extension…": a small window like "yo code" of VS Code
//
// The user chooses the name, a description and what to start from; Idle Pro writes extensions/<name>.js with
// their name and id, opens it in the editor and starts it. Nothing is added before they ask (the old button
// wrote a sample extension, "My Extension", that appeared among the installed ones).

enum ExtStarter: String, CaseIterable, Identifiable {
    case empty, command, panel, tree, status, problems, web
    var id: String { rawValue }

    var title: String {
        switch self {
        case .empty: return "Empty"
        case .command: return "Command"
        case .panel: return "Side Panel"
        case .tree: return "Tree View"
        case .status: return "Status Bar Item"
        case .problems: return "Problems (Linter)"
        case .web: return "Web API"
        }
    }

    var detail: String {
        switch self {
        case .empty: return "Only activate(idle): you write the rest."
        case .command: return "A command in the Command Palette (⇧⌘P) that asks a question and shows a message."
        case .panel: return "A web page in the side bar, with its icon in the activity bar, that talks to the extension."
        case .tree: return "A list in the bottom panel (like the Explorer): here, the Python files of the folder."
        case .status: return "A text in the status bar that changes while you write (the lines of the file)."
        case .problems: return "Marks lines in PROBLEMS while you write (here: lines longer than 100 characters), with a Quick Fix."
        case .web: return "Calls a web API with fetch (here: the latest version of a PyPI package) and shows the answer."
        }
    }

    var icon: String {
        switch self {
        case .empty: return "doc"
        case .command: return "command"
        case .panel: return "sidebar.left"
        case .tree: return "list.bullet.indent"
        case .status: return "rectangle.bottomthird.inset.filled"
        case .problems: return "exclamationmark.triangle"
        case .web: return "globe"
        }
    }

    // the // @permission lines the starter needs
    var permissions: [String] {
        switch self {
        case .web: return ["network pypi.org"]
        default: return []
        }
    }

    // the code after the header
    func body(slug: String, name: String) -> String {
        switch self {
        case .empty:
            return """
            // activate runs when the extension starts: "idle" is the API of Idle Pro.
            // Ideas: idle.commands.registerCommand, idle.window.createWebviewView, idle.window.setStatusBarItem,
            // idle.languages.createDiagnosticCollection, idle.onDidSave, idle.onDidRunFinish…
            // When you save, Idle Pro starts it again by itself; its errors are on its page (Extensions view).
            function activate(idle, context) {

            }
            """
        case .command:
            return """
            function activate(idle, context) {
                // ⇧⌘P → "\(name): Hello"
                context.subscriptions.push(idle.commands.registerCommand("\(slug).hello", "\(name): Hello", async function () {
                    const who = await idle.window.showInputBox({ prompt: "What's your name?" });
                    if (who) idle.window.showInformationMessage("Hello " + who + "!");
                }));
            }
            """
        case .panel:
            return """
            function activate(idle, context) {
                const view = idle.window.createWebviewView("\(slug).panel", { title: "\(name)", location: "sidebar", icon: "star" });
                // the page: the colors of the theme are var(--idle-foreground), var(--idle-accent)…
                view.html = `
                    <h3>\(name)</h3>
                    <p id="info">Tap the button.</p>
                    <button id="count">Count the files</button>
                    <script>
                        const api = acquireIdleApi();
                        document.getElementById("count").onclick = () => api.postMessage({ type: "count" });
                        window.addEventListener("message", e => document.getElementById("info").textContent = e.data.text);
                    </script>`;
                view.onDidReceiveMessage(function (msg) {
                    if (msg.type === "count") view.postMessage({ text: idle.workspace.files().length + " files in the folder" });
                });
            }
            """
        case .tree:
            return """
            function activate(idle, context) {
                const tree = idle.window.createTreeView("\(slug).tree", { title: "\(name)", location: "panel" });
                function refresh() {
                    const py = idle.workspace.files().filter(f => f.endsWith(".py"));
                    tree.setItems([{ id: "py", label: "Python files", description: String(py.length), collapsed: false,
                                     children: py.map(f => ({ id: f, label: f, icon: "doc.text", command: "\(slug).open" })) }]);
                }
                context.subscriptions.push(idle.commands.registerCommand("\(slug).open", function (file) { idle.editor.open(file); }));
                idle.workspace.onDidChangeFiles(refresh);
                refresh();
            }
            """
        case .status:
            return """
            function activate(idle, context) {
                function update() {
                    const lines = idle.editor.getText().split("\\n").length;
                    idle.window.setStatusBarItem("lines", "☰ " + lines + " lines", "\(name)");
                }
                idle.onDidChangeText(update);
                idle.onDidChangeActiveEditor(update);
                update();
            }
            """
        case .problems:
            return """
            function activate(idle, context) {
                const MAX = 100;
                const diags = idle.languages.createDiagnosticCollection("\(slug)");
                async function check() {
                    const file = idle.editor.getFileName();
                    if (!file.endsWith(".py")) return;
                    const lines = (await idle.editor.text()).split("\\n");
                    const problems = [];
                    lines.forEach(function (text, i) {
                        if (text.length > MAX) problems.push({
                            line: i + 1, col: MAX + 1, severity: "warning",
                            message: "Line too long (" + text.length + " > " + MAX + ")",
                            fixes: [{ title: "Cut at " + MAX + " characters", line: i + 1, text: text.slice(0, MAX) }]
                        });
                    });
                    diags.set(file, problems);       // [] removes them
                }
                idle.onDidChangeText(check);
                idle.onDidChangeActiveEditor(check);
                check();
            }
            """
        case .web:
            return """
            // fetch works only for the domains of the "// @permission network" line in the header
            function activate(idle, context) {
                context.subscriptions.push(idle.commands.registerCommand("\(slug).version", "\(name): Latest Version of a Package", async function () {
                    const pkg = await idle.window.showInputBox({ prompt: "Package on PyPI", value: "requests" });
                    if (!pkg) return;
                    try {
                        const r = await fetch("https://pypi.org/pypi/" + encodeURIComponent(pkg) + "/json");
                        if (r.status === 404) { idle.window.showWarningMessage(pkg + " isn't on PyPI."); return; }
                        const data = await r.json();
                        idle.window.showInformationMessage(pkg + " " + data.info.version + ": " + data.info.summary);
                    } catch (e) {
                        idle.window.showErrorMessage("No connection: " + e.message);
                    }
                }));
            }
            """
        }
    }
}

struct ExtNewOverlay: View {
    let onCreate: (String, String, ExtStarter) -> Void
    let onClose: () -> Void
    @State private var name = ""
    @State private var desc = ""
    @State private var starter: ExtStarter = .empty
    @FocusState private var focused: String?

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { onClose() }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("New Extension").font(.system(size: 16, weight: .semibold)).foregroundStyle(VS.fg)
                    Spacer()
                    ActionButton(icon: .close, help: "Close", agentID: "newExtension.dismiss") { onClose() }
                }
                field("Name", "My Extension", $name, id: "newExtension.name")
                field("Description (optional)", "What it does", $desc, id: "newExtension.description")
                Text("START FROM").font(.system(size: 11)).foregroundStyle(VS.descFg).padding(.top, 4)
                VStack(spacing: 2) {
                    ForEach(ExtStarter.allCases) { s in starterRow(s) }
                }
                Text(trimmed.isEmpty ? "The file will be extensions/<name>.js in this folder."
                                     : "Idle Pro writes extensions/\(ExtNewOverlay.slug(trimmed)).js, opens it and starts it.")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg)
                HStack {
                    Spacer()
                    VSButton(title: "Cancel", secondary: true) { onClose() }
                    VSButton(title: "Create", enabled: !trimmed.isEmpty) { create() }
                }
            }
            .padding(20)
            .frame(width: 480)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focused = "newExtension.name" } }
        .background {
            // agent: skip invisible Escape shortcut
            Button("") { onClose() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private func create() {
        guard !trimmed.isEmpty else { return }
        onCreate(trimmed, desc.trimmingCharacters(in: .whitespacesAndNewlines), starter)
    }

    private func field(_ title: String, _ prompt: String, _ text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundStyle(VS.fg)
            TextField("", text: text, prompt: Text(prompt).foregroundStyle(Color(hex: 0x989898)))
                .focused($focused, equals: id)
                .agentField(id, title, text: text, submit: { create() })
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { create() }
                .padding(.horizontal, 6).frame(height: 28)
                .background(VS.input)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
        }
    }

    private func starterRow(_ s: ExtStarter) -> some View {
        let on = starter == s
        return Button { starter = s } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: s.icon).font(.system(size: 15)).foregroundStyle(on ? VS.accent : VS.fg).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.title).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(VS.fg)
                    Text(s.detail).font(.system(size: 11)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if on { Codicon(.check, size: 14, color: VS.accent) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(on ? VS.accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("newExtension.start:" + s.rawValue, "Start from: " + s.title, role: "radio", selected: on) { starter = s }
    }

    // "My Cool Tool!" → "my-cool-tool"
    static func slug(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        var out = ""
        for ch in folded {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch) }
            else if !out.isEmpty && out.last != "-" { out.append("-") }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "extension" : String(out.prefix(40))
    }
}
