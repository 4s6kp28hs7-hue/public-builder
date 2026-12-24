import Foundation

// MARK: - The reference of the extension API, written for the AI (and for people)
//
// `extensions docs` (MCP) returns it, a topic at a time or all of it. It follows the real API of the engine
// (ExtensionAPI.prelude): when the API changes, change this file too.

enum ExtensionDocs {

    static let topics: [(id: String, title: String, text: String)] = [
        ("overview", "How an extension is made", overview),
        ("events", "Events", events),
        ("editor", "idle.editor", editor),
        ("workspace", "idle.workspace (files)", workspace),
        ("window", "idle.window: messages, quick pick, input, status bar, effects", window),
        ("views", "Views, buttons, menus, OUTPUT channels", views),
        ("languages", "idle.languages: problems, Quick Fix, completion, hover, formatter, symbols, definition, CodeLens", languages),
        ("overlays", "Overlays over the app (celebrations, indicators, animations)", overlays),
        ("secrets", "idle.secrets: API keys and tokens in the Keychain", secrets),
        ("other", "Commands, settings, storage, timers, audio, pet", other),
        ("network", "fetch and the network permission", network),
        ("python", "idle.python.run and idle.tests: the user's Python and the Testing view", python),
        ("testing", "Writing, reloading and testing an extension (for the AI)", testing),
        ("types", "TypeScript declarations of the whole API", types),
        ("example", "A complete example: side panel + files + web API + PROBLEMS", example)
    ]

    // topic "" → the index; "all" → everything; otherwise one topic (or several: "editor, views")
    static func text(_ topic: String) -> String? {
        let t = topic.trimmingCharacters(in: .whitespaces).lowercased()
        if t.isEmpty {
            var out = ["# Idle Pro extension API — index",
                       "Read a topic with extensions docs topic <id> (several: \"editor, views\"; everything: \"all\").",
                       "Start from overview, then example. The API is close to VS Code's but smaller and in one .js file.", ""]
            for x in topics { out.append("- " + x.id + " — " + x.title) }
            return out.joined(separator: "\n")
        }
        if t == "all" { return topics.map { "# " + $0.title + "\n\n" + $0.text }.joined(separator: "\n\n") }
        let wanted = t.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
        let found = wanted.compactMap { w in topics.first { $0.id == w } }
        guard !found.isEmpty else { return nil }
        return found.map { "# " + $0.title + "\n\n" + $0.text }.joined(separator: "\n\n")
    }

    static var topicIDs: String { topics.map(\.id).joined(separator: ", ") }

    // MARK: Topics

    static let overview = """
    An extension is ONE JavaScript file in the folder's extensions/ directory (extensions/<name>.js), with a header of
    comments and a function activate(idle, context). Create it with extensions create (name, source) or write the file
    (write_file extensions/<name>.js): Idle Pro starts it by itself, and restarts it every time the file changes
    (auto reload, about 1 s after the last save). The first time, the user must trust the folder (only they can).

    Header (the first 60 lines; only // @name and // @id are needed):
        // @name Import Checker
        // @id user.import-checker            (unique; letters, digits, . - _)
        // @made-by / // @edited-by           (written by Idle Pro: the AI that created the extension and the ones that
                                              changed it, shown in the Extensions view. Never write or remove them)
        // @description Checks the imports of the Python files
        // @version 0.0.1
        // @icon checkmark.seal               (an SF Symbol: the icon on its page)
        // @color #5B6CFF
        // @permission network pypi.org, *.example.org     (fetch only to these domains; "network *" = any)
        // @permission files.write            (writeFile, createFile, rename, createFolder, deleteFile)
        // @permission python                 (idle.python.run, idle.tests.run: they run the user's Python)
        // @setting strict bool = false | Report warnings as errors
        // @setting level choice:low,high = low | How much to check     (types: bool, number, text, choice:a,b)

    Lifecycle:
        function activate(idle, context) { … }    // when it starts (may be async)
        function deactivate() { … }               // optional, when it stops (may return a Promise; 0.8 s at most)
    Everything that returns a Disposable (events, commands, views, buttons, menus, providers, diagnostic collections)
    is removed by itself when the extension stops: you don't have to dispose it. context.subscriptions is an array of
    Disposables (push yours there, like VS Code); context.extensionId, context.extensionName.

    Where it runs: its own Web Worker in a hidden web page (offline). So: no DOM, no window/document (only in web
    panels, see views); globals of a worker (setTimeout, setInterval, fetch, Promise, URL, TextEncoder, JSON…).
    A loop that never ends stops only this extension (after 8 s without answering), never the app.
    console.log/info → the Python OUTPUT with the extension's name; console.warn/error → in red.

    Errors: an exception in activate, in a command, in an event handler or in a provider, an unhandled Promise
    rejection, a syntax error: the extension keeps running (except a syntax error) and the error is saved with its
    line (extensions errors id <id>, and on the extension's page). Async calls to Idle Pro that fail (a file outside
    the folder, a missing permission) reject their Promise with a message: catch them or they show up as errors.

    Limits: only the open folder (paths are relative to it, like "src/app.py"; "..", "~" and absolute paths are
    refused); text files up to 10 MB; other files (PDFs, images…) as base64, 50 MB at once or in pieces (see workspace); no other workers; no LSP, debug adapters, themes or Source Control providers.
    Old synchronous calls (idle.editor.getText(), idle.workspace.read(p)) still work; prefer the Promise ones.
    """

    static let events = """
    Each returns a Disposable. The handler gets one argument.
        idle.onDidSave(f(file))                 a file was saved (also the auto save while typing, ~0.6 s after a change)
        idle.onDidChangeText(f(file))           the text of the open file changed (0.3 s after the last key)
        idle.onDidType(f(file))                 every key typed (use sparingly)
        idle.onDidChangeActiveEditor(f(file))   another file is shown in the editor ("" = none)
        idle.onDidRunFinish(f({file, success, error, line}))     a program run with Run finished
        idle.workspace.onDidChangeFiles(f({created: [paths], deleted: [paths], changed: [paths saved]}))
        idle.config.onDidChange(f())            the user changed a // @setting of this extension
        idle.focus.onDidChange(f(name))         the Focus mode changed
        idle.onDidTapPet(f())                   the pet was tapped
        idle.onDidOpenFile(f(file))             a tab of a file opened
        idle.onDidCloseFile(f(file))            a tab of a file closed
        idle.onDidChangeSelection(f({file, line, col, selectedLength}))   cursor or selection moved (at most every 0.15 s)
        idle.onDidRunStart(f({file}))           a program started (Run, debugger…); onDidRunFinish tells how it ended
        idle.onDidChangeTheme(f({name, kind: "dark" | "light", colors}))  the theme of the app changed
        idle.onDidChangeWorkspace(f(folderName))  another folder was opened (extensions of the new folder restart anyway)
        view.onDidDispose(f())                  a web panel or an overlay was closed (overlays: also when its time ends)
    Example:
        idle.onDidSave(async file => { if (file.endsWith(".py")) check(file, await idle.workspace.readFile(file)); });
    """

    static let editor = """
    The editor shows one file at a time (the active one). Lines are 1-based.
        idle.editor.getFileName()       → "src/app.py" ("" if none)        (synchronous, from the last event)
        idle.editor.getLanguage()       → "python", "javascript", "markdown"…
        await idle.editor.text()        → the whole text of the open file
        await idle.editor.selection()   → the selected text ("" if none)
        await idle.editor.cursorLine()  → the line of the cursor
        idle.editor.setText(t)          replaces the whole text (can be undone by the user)
        idle.editor.insertText(t)       at the cursor
        idle.editor.replaceSelection(t)
        idle.editor.goToLine(n)
        idle.editor.open(path, line)    opens a file of the folder (line optional)
        idle.editor.setDecorations(file, [{line, text, color: "#RRGGBB"}])   a note at the end of lines ([] removes them)
    Precise changes (lines and columns from 1, columns in UTF-16 units like JavaScript strings; endCol excluded):
        await idle.editor.edit([{line: 3, col: 5, endLine: 3, endCol: 9, text: "name"},
                                {line: 10, col: 1, text: "# added\n"}])          // insert: no endLine/endCol
          all in ONE step of Undo, on the open file; the cursor stays. Overlapping changes are refused.
          edit(edits, file): another file → needs // @permission files.write and the file loaded (open it first).
        await idle.editor.getSelections()  → [{line, col, endLine, endCol, text}] (the first is the main one, then the
                                              extra cursors)
        await idle.editor.setSelection({line, col, endLine, endCol})   selects (or puts the cursor) and scrolls there
        idle.editor.setHighlights(file, [{line, col, endLine, endCol, color: "#FFD33D", alpha: 0.3}])
          text tinted behind the characters, like the matches of Find ([] removes them)
    Old synchronous versions: getText(), getSelection(), getCursorLine().
    """

    static let workspace = """
    Only the open folder; paths relative to it ("data/input.csv"). Outside → refused.
        idle.workspace.name()            → the folder's name
        idle.workspace.files()           → [paths] of the text files (synchronous, kept up to date)
        await idle.workspace.listFiles() → [paths] of EVERY file, like the Explorer: also PDFs, images, archives…
        await idle.workspace.listFiles({text: true}) → only the text files, fresh
        await idle.workspace.readFile(p) → the text ("" if it doesn't exist); waits for iCloud if needed
        await idle.workspace.exists(p)   → true / false (files and folders)
    With // @permission files.write (otherwise the Promise rejects and says what to add):
        await idle.workspace.writeFile(p, text)    creates or replaces (the parent folder must exist)
        await idle.workspace.createFile(p, text)   fails if it exists
        await idle.workspace.rename(from, to)      also into another existing folder
        await idle.workspace.createFolder(p)
        await idle.workspace.deleteFile(p)         ALWAYS asks the user (alert or notification); goes to Idle Pro's Trash
                                                   (a folder too; deleteFolder(p) and delete(p) are the same call)
        await idle.workspace.copy(from, to)        a file (text or binary, max 50 MB); fails if `to` exists
        await idle.workspace.writeBinary(p, base64)   an image, a zip… (max 50 MB); not for a text file open in the editor
    For everyone:
        await idle.workspace.stat(p)     → {type: "file" | "folder", size (bytes), modified (ms), text: bool, open: bool}
        await idle.workspace.readBinary(p) → base64 of the bytes (max 50 MB): e.g. `data:image/png;base64,` + it in a page
        await idle.workspace.readBinary(p, {offset, length}) → base64 of a piece (any size; at most 16 MB a time):
          const size = (await idle.workspace.stat(p)).size;
          for (let o = 0; o < size; o += 8e6) { const part = await idle.workspace.readBinary(p, {offset: o, length: 8e6}); … }
    Watch: idle.workspace.onDidChangeFiles(f({created, deleted, changed})).
    Example:
        const py = (await idle.workspace.listFiles()).filter(f => f.endsWith(".py"));
        const pdfs = (await idle.workspace.listFiles()).filter(f => f.toLowerCase().endsWith(".pdf"));
        for (const f of py) { const text = await idle.workspace.readFile(f); /* … */ }
    """

    static let window = """
        idle.window.showInformationMessage(m)  (also showWarningMessage, showErrorMessage)   a toast
        await idle.window.showQuickPick(["a", "b"] or [{label}], {placeHolder})   → the chosen item, undefined if dismissed
        await idle.window.showInputBox({prompt, value})                          → the text, undefined if dismissed
        idle.window.setStatusBarItem(id, text, tooltip, command)  → Disposable   (command: tapping it runs that command)
        idle.window.removeStatusBarItem(id)
        idle.window.confetti(); idle.window.effect("confetti" | "fireworks" | "shake" | "sparks")
        await idle.window.activeTheme()  → {name, kind: "dark" | "light", colors: {editor, foreground, accent, sideBar,
                                             panel, border, error, warning}}  (as "#RRGGBB")
        idle.window.createOverlay({…})   an HTML overlay over the app: see the topic overlays
        await idle.window.setStatusBarColor("#E5484D")   the background of the status bar (text white/black by itself);
                                         null = the theme's color. E.g. a rainbow: setInterval(() => setStatusBarColor(
                                         colors[i++ % colors.length]), 1000) — and set null in deactivate()
    The quick pick and the input box are shown to the user: the AI answers them with computer use
    (palette.item:<label>, or type_text in the input box).
    """

    static let views = """
    Web panel (a page of yours, in the side bar with an icon in the activity bar, or in the bottom panel with a tab):
        const view = idle.window.createWebviewView("myext.panel", { title: "My Panel", location: "sidebar" | "panel",
                                                                     icon: "star" /* SF Symbol */, html: "…" });
        view.html = `<h3>Hi</h3><button id="go">Go</button><ul id="list"></ul><script>…</script>`;  (or view.setHtml(h))
        await view.postMessage({type: "files", files});    // to the page (JSON only)
        view.onDidReceiveMessage(msg => { … });            // from the page
        view.reveal();  view.dispose();  view.webview === view (view.webview.html works, like VS Code)
    Inside the page:
        const api = acquireIdleApi();   (acquireVsCodeApi() works too)
        api.postMessage({type: "go"});  api.setState(s); api.getState();
        window.addEventListener("message", e => { const msg = e.data; … });
        Theme colors as CSS variables: --idle-background, --idle-foreground, --idle-description, --idle-accent,
        --idle-border, --idle-input-background, --idle-input-border, --idle-hover, --idle-error, --idle-warning,
        --idle-font, --idle-mono (and some --vscode-*). Buttons, inputs and selects already have the app's style.
        Rules (CSP): inline <script> and <style> only, no external scripts; the page can fetch/load images only from
        the extension's network domains; links http(s) open in the integrated browser. Script errors of the page are
        saved as errors of the extension.
    Computer use inside the page: every button, link, input, select and element with data-agent-id gets an id
        extWeb:<view>:<key> (key = data-agent-id, else id, else type + label). Give your controls an id or
        data-agent-id so the AI can tap them (tap_element) and type in them (type_text).

    Tree (native list, like the Explorer):
        const tree = idle.window.createTreeView("myext.tree", { title: "Files", location: "panel", icon: "list.bullet" });
        tree.setItems([{ id: "a", label: "A", description: "3", icon: "doc.text", tooltip: "…", command: "myext.open",
                         collapsed: false, children: [ … ] }]);
        tree.onDidSelect(itemId => { … });        // the id of the tapped item; the item's command also gets it as argument
    Ids: extTree:<view>:<item id>.

    In the editor area (a tab, like Settings or the browser: dashboards, generators, previews):
        const panel = idle.window.createWebviewPanel("myext.dash", { title: "Dashboard", icon: "chart.bar", html: "…" });
        (= createWebviewView with location: "editor"; createTreeView accepts location "editor" too.)
        It opens as a tab at once; the user can close the tab: panel.reveal() opens it again, panel.dispose() removes it.
        Create it inside a command (not in activate), or it opens every time the extension starts.

    Where to tap a view: activity.ext:<view id> (side bar), panel.tab:ext:<view id> (panel), editor.tab:ext:<view id>
    (editor tab).

    Buttons:
        idle.window.addButton({ id: "check", location: "editor" | "view:<view id>", icon: "checkmark", tooltip: "Check",
                                command: "myext.check", language: "python" /* editor only: only for these files */ });
        ids: editor.ext:<extension id>:<button id>, extView:<view id>.<button id>
    Menu items:
        idle.menus.addItem({ id: "x", location: "editor/more" | "explorer/context" | "view:<view id>", title: "Check File",
                             command: "myext.checkFile",      // the command gets the file (active or long-pressed)
                             files: ["pdf", "docx", "folder"] });
        files: the extensions of the files it works on (explorer/context and editor/more): the item shows only there, also
        on files that aren't text (PDFs, pictures, archives). "folder" = also on folders (the command gets the folder).
        Without files: on every file, never on folders. Always give it when the command works only on some types.
    OUTPUT channel:
        const out = idle.window.createOutputChannel("My Ext");
        out.appendLine("text"); out.append("text"); out.clear(); out.show(); out.dispose();
        The AI reads it with extensions output name "My Ext".
    """

    static let overlays = """
    A web page drawn over the whole app (or part of it), for a few seconds: celebrations, "recording" indicators,
    animations. It never blocks the app: taps go through it, unless it's interactive.
        const o = idle.window.createOverlay({
          id: "party",                 // optional; the same id replaces the overlay that's there
          html: `<style>…</style><div class="disco"></div><script>…</script>`,
          area: "window" | "editor" | "center" | "top" | "bottom",   // editor = right of the side bar; center: width/height
          width: 360, height: 240,     // center (and the height of top / bottom); defaults 360×240, 120
          duration: 4000,              // ms; default 4000; 0 = until o.dispose() (10 minutes at most)
          opacity: 1,                  // 0…1, of the whole overlay
          interactive: false           // true: taps reach the page and a close button (×) is added
        });
        o.setHtml(h); await o.postMessage(m); o.onDidReceiveMessage(f); o.onDidDispose(f); o.dispose();
    The page: transparent background (paint only what you need), the theme's CSS variables, the same rules (CSP) as
    the web panels; CSS animations and requestAnimationFrame work. It fades in and out.
    Limits: 3 overlays per extension and 6 in all at the same time. The user can close them all with
    "Extensions: Close All Overlays" in the Command Palette. Respect a // @setting to turn the effect off.
    Computer use: an interactive overlay has extOverlay:<overlay id>.close and its controls extWeb:<overlay id>:<key>;
    o.id is "overlay.<extension id>.<id>". app_screenshot shows it.
    Example (a celebration when a Python program ends well):
        idle.onDidRunFinish(r => {
          if (!r.success || idle.config.get("enabled") === "false") return;
          idle.window.createOverlay({ area: "window", duration: Number(idle.config.get("duration")) || 3000,
            html: `<style>body{animation:c 0.5s infinite alternate}@keyframes c{from{background:rgba(255,0,180,.25)}
                   to{background:rgba(0,200,255,.25)}}</style>` });
        });
    """

    static let secrets = """
    For API keys and tokens: kept in the iPad's Keychain, one space per extension (another extension can't read
    them), never written in the code, in storage or in the logs. Uninstalling the extension deletes them; the user sees
    their names (not the values) on the extension's page and can delete them.
        await idle.secrets.get("token")       → the value, or undefined
        await idle.secrets.set("token", v)    (max 16 KB)
        await idle.secrets.delete("token")
        await idle.secrets.keys()             → ["token", …]
        await idle.secrets.ask("token", "GitHub token for My Ext")   → asks the USER in a secure field (the AI can't
                                               type in it) and saves it; undefined if dismissed
    Keys: letters, digits, . _ - (max 100). Typical:
        let key = await idle.secrets.get("apiKey");
        if (!key) key = await idle.secrets.ask("apiKey", "API key of example.com");
        if (key) { const r = await fetch("https://api.example.com/v1/data", { headers: { Authorization: "Bearer " + key } }); }
    The AI never reads, writes or asks the user to paste a secret in the chat: it adds the ask() call and tells the
    user to type the key in the field.
    """

    static let languages = """
    Problems (PROBLEMS panel, counters in the status bar, red/yellow text at the end of the line):
        const diags = idle.languages.createDiagnosticCollection("myext");
        diags.set("src/app.py", [
          { line: 3, col: 1, message: "Unknown package 'reqests'", severity: "error" | "warning" | "info",
            source: "myext",
            fixes: [ { title: "Change to 'requests'", line: 3, text: "import requests" },     // replaces line 3
                     { title: "Ignore", command: "myext.ignore", args: ["reqests"] } ] }   // or runs a command
        ]);
        diags.set(file, []) or diags.delete(file) removes them; diags.clear() removes all of this collection.
        Ids: problems.ext:<file>:<line> (a row), problems.fix:<file>:<line> (its light bulb → Quick Fix).
        The user (or the AI) applies a fix from the light bulb or with the command "Quick Fix…" (⌘.) on that line.

    Providers (languages: "python", "javascript", "markdown"…, a file extension like "md", or "*"; one or an array).
    Each gets a context object and returns the value (or a Promise of it) within 1.5 s:
        idle.languages.registerCompletionItemProvider("python", ctx => [
          { label: "hello", insertText: "hello()", detail: "my function", documentation: "…", kind: "function" } ]);
          ctx = {file, line, col, prefix, lineText, language}
        idle.languages.registerHoverProvider("python", ctx => "**bold** markdown");      // command "Show Hover" (⌘K ⌘I)
          ctx = {file, word, line, col, lineText, language}
        idle.languages.registerDocumentFormattingProvider("json", ctx => newText);       // "Format Document"
          ctx = {file, text, language, tabSize}
        idle.languages.registerDocumentSymbolProvider("python", ctx => [
          { name: "Player", kind: "class", line: 3, detail: "dataclass",
            children: [ { name: "move", kind: "method", line: 7 } ] } ]);
          → the OUTLINE view and "Go to Symbol in Editor…" (@) of that file (instead of the built-in ones);
          kinds: class, struct, interface, enum, module, function, method, variable, property, field, constant…
          ctx = {file, text, language}; asked when the file opens and 0.4 s after every change (3 s to answer).
        idle.languages.registerDefinitionProvider("python", ctx => ({ file: "src/models.py", line: 12 }));
          → "Go to Definition" (palette, Go menu); null = not found (then the built-in search of def/class);
          ctx = {file, word, line, col, lineText, language}
        idle.languages.registerCodeLensProvider("python", ctx => [
          { line: 5, title: "▶ Run test", command: "myext.runTest", args: ["test_add"] } ]);
          → small grey links at the end of those lines (after the note of the line); tapping runs the command
          (args, or [file, line] when there are none); ids codelens:<file>:<line>:<n> (n from 1).
          ctx = {file, text, language}; asked like the symbols.
        idle.languages.refresh()   asks the symbol and CodeLens providers again now (e.g. after your data changed)
    VS Code style objects work too: {provideCompletionItems(ctx)}, {provideHover(ctx)} returning {contents},
    {provideDocumentSymbols}, {provideDefinition}, {provideCodeLenses}.
    """

    static let other = """
    Commands:
        idle.commands.registerCommand("myext.hello", "My Ext: Hello", async (...args) => { … });  → Disposable
          (with a title it appears in the Command Palette ⇧⌘P as "My Ext: Hello"; registerCommand(id, f) has no title)
        await idle.commands.executeCommand("myext.hello")   (also "idle.run", "idle.save", "idle.stop", "idle.debug")
        The AI runs a command with extensions test id <ext> command <command id>, or from the palette.
    Settings (// @setting lines): idle.config.get("strict") → the value as text ("true", "3", "low")
    Storage (kept between starts, per extension, text only): idle.storage.get(k) → "" if missing; idle.storage.set(k, v)
    Timers: setTimeout, setInterval (errors inside are reported with the line), clearTimeout, clearInterval
    Audio: idle.audio.play("error" | "success" | "ding" | "click" | "alert" | "tweet" | "pop"); idle.audio.speak(text, "it-IT");
           idle.audio.playFile(path) for a sound file of the folder; idle.haptic("success" | "warning" | "error")
    Text: await idle.text.misspelledAsync(text, "en") → [misspelled words]
    Pet: idle.window.showPet("dog" | "cat" | "fox" | "duck" | an emoji, "Name"), petSay(t), petJump(), petReact(mood), hidePet()
    Focus: idle.focus.name()
    idle.version === 2
    """

    static let network = """
    fetch, XMLHttpRequest, WebSocket and EventSource work only towards the domains of the header:
        // @permission network api.github.com, pypi.org      (exact host)
        // @permission network *.example.org                  (subdomains too)
        // @permission network *                              (any; the user sees it on the extension's page)
    Anything else rejects with an error that says which line to add. The user can turn a permission off on the
    extension's page: then the call fails the same way. Requests leave from a page with a special origin, so the
    server must allow cross-origin requests (CORS: Access-Control-Allow-Origin). Most public JSON APIs do
    (api.github.com, pypi.org/pypi/<name>/json, registry.npmjs.org, wttr.in?format=j1, api.open-meteo.com…).
    Example:
        const r = await fetch("https://pypi.org/pypi/" + encodeURIComponent(name) + "/json");
        if (r.status === 404) { /* no such package */ } else { const info = await r.json(); info.info.version; }
    Offline: fetch rejects (TypeError): catch it and say so in your panel instead of failing.
    """

    static let python = """
    Two parts of Idle Pro for extensions that work with Python code. Running code needs a line in the header:
        // @permission python        (idle.python.run and idle.tests.run; the user can turn it off in its page)
    Reading the tests, their results and the coverage needs nothing.

    idle.vision.recognizeText(path, { page: 0 }) → Promise of { lines: [{ text, x, y, w, h }], width, height }: the text of a
        picture or of a scanned page of a PDF, read on the iPad (points from the top left; no permission needed)
    idle.speech.transcribe(path, { language: "it-IT" }) → Promise of { text }: what is said in an audio or video file
        (the user allows it the first time)
    idle.python.run(code) → Promise of {output, result, error, errorName, line}
        Runs Python in the app's Pyodide (also offline), in its own variables: they stay between calls (like a notebook
        whose kernel is the extension), apart from the user's programs. output = what it printed, result = repr of the
        last line if it's an expression, error = the message (errorName "ZeroDivisionError"…, line in the code).
        The files of the folder are there (open("data.csv")); files it writes are saved in the folder.
        If Python is busy (a program, the debugger, a test run) the Promise is rejected: try again later.
            const r = await idle.python.run("import sys; sys.version.split()[0]");   // r.result == "'3.12.1'"

    idle.tests — the Testing view (pytest inside the app; unittest classes too)
        await idle.tests.list()       every test: {id, name, file, line, kind, state ("not run", "passed", "failed",
                                      "error", "skipped", "running"), and after a run outcome, duration, message,
                                      errorLine, errorFile, output}. Ids like pytest: "tests/test_a.py::TestX::test_y[1]".
        await idle.tests.run(ids?, {coverage, debug})
                                      runs them (ids: tests, classes, files, folders like "tests/"; none = all) and
                                      resolves when the run ends with the results (below). The user sees it in the
                                      Testing view and TEST RESULTS. coverage: true also measures the coverage;
                                      debug: true runs them under the debugger (tests of one file; it pauses at the
                                      breakpoints). Rejected if a run is already going on.
        await idle.tests.results()    {running, kind, engine, passed, failed, errored, skipped, duration, notice,
                                      tests: [the tests of the last run, as in list()]}
        await idle.tests.coverage()   {engine, percent, covered, total, files: {"calc.py": {percent, covered: [lines],
                                      missing: [lines]}}} of the last run with coverage (empty files: none yet)
        idle.tests.onDidFinishRun(f(results))   after every run (also the ones the user starts)

    Example — a status bar item with the result of the last run, and a command that runs the failed tests:
        // @permission python
        function activate(idle) {
          const show = (r) => idle.window.setStatusBarItem("tests",
            r.failed || r.errored ? "✗ " + (r.failed + r.errored) + " failing" : "✓ " + (r.passed || 0) + " passing",
            "Click: run the failed tests", "ext.rerun");
          idle.tests.onDidFinishRun(show);
          idle.commands.registerCommand("ext.rerun", "Rerun Failed Tests", async () => {
            const failed = (await idle.tests.list()).filter(t => t.state === "failed" || t.state === "error").map(t => t.id);
            if (failed.length) show(await idle.tests.run(failed));
          });
        }
    """

    static let testing = """
    For the AI, the loop is: read the docs → write → it starts by itself → read errors → test with computer use → fix.
      1. extensions create (name, source) writes extensions/<name>.js, waits for the start and returns the report
         (running?, errors with line, commands, views with their tap ids, problems). Or write_file / edit_file on the
         file: it restarts by itself about 1 s after the change (auto reload).
      2. extensions test (id): the same report at any time. With command (and args, comma-separated): runs that
         command of the extension first, waits (wait, seconds, default 1.5) and reports what changed and new errors.
      3. extensions errors (id): every error with its line and stack; clear: true empties them.
      4. extensions reload (id): restarts only that extension (without id: all of them).
      5. extensions output (name): the last lines of its OUTPUT channel.
      6. Computer use: tap activity.ext:<view> to open its side panel, get_ui_tree scope "extWeb" for the controls
         inside the page, tap_element / type_text on them, panel.tab:problems then get_ui_tree scope "problems.ext"
         to see its problems, problems.fix:<file>:<line> for the Quick Fix, app_screenshot to look at it.
    The folder must be trusted by the user the first time (an extension waiting for it is reported as restricted).
    """

    static let types = """
    ```ts
    interface Disposable { dispose(): void }
    interface ExtensionContext { subscriptions: Disposable[]; extensionId: string; extensionName: string }
    declare function activate(idle: Idle, context: ExtensionContext): void | Promise<void>;
    declare function deactivate(): void | Promise<void>;

    interface Idle {
      version: 2;
      onDidSave(f: (file: string) => void): Disposable;
      onDidChangeText(f: (file: string) => void): Disposable;
      onDidType(f: (file: string) => void): Disposable;
      onDidChangeActiveEditor(f: (file: string) => void): Disposable;
      onDidRunFinish(f: (run: { file: string; success: boolean; error: string; line: number }) => void): Disposable;
      onDidTapPet(f: () => void): Disposable;
      onDidOpenFile(f: (file: string) => void): Disposable;
      onDidCloseFile(f: (file: string) => void): Disposable;
      onDidChangeSelection(f: (s: { file: string; line: number; col: number; selectedLength: number }) => void): Disposable;
      onDidRunStart(f: (run: { file: string }) => void): Disposable;
      onDidChangeTheme(f: (t: Theme) => void): Disposable;
      onDidChangeWorkspace(f: (folderName: string) => void): Disposable;
      editor: {
        getFileName(): string; getLanguage(): string;
        text(): Promise<string>; selection(): Promise<string>; cursorLine(): Promise<number>;
        getText(): string; getSelection(): string; getCursorLine(): number;          // old, synchronous
        setText(t: string): void; insertText(t: string): void; replaceSelection(t: string): void;
        goToLine(line: number): void; open(path: string, line?: number): void;
        setDecorations(file: string, notes: { line: number; text: string; color?: string }[]): void;
        edit(edits: { line: number; col: number; endLine?: number; endCol?: number; text: string }[], file?: string): Promise<void>;
        getSelections(): Promise<{ line: number; col: number; endLine: number; endCol: number; text: string }[]>;
        setSelection(r: { line: number; col: number; endLine?: number; endCol?: number }): Promise<void>;
        setHighlights(file: string, ranges: { line: number; col: number; endLine?: number; endCol?: number; color?: string; alpha?: number }[]): void;
      };
      workspace: {
        name(): string; files(): string[];
        listFiles(options?: { text?: boolean }): Promise<string[]>;     // every file; {text: true}: only text files readFile(path: string): Promise<string>; exists(path: string): Promise<boolean>;
        read(path: string): string;                                                   // old, synchronous
        writeFile(path: string, text: string): Promise<void>;     // these need // @permission files.write
        createFile(path: string, text: string): Promise<void>;
        rename(from: string, to: string): Promise<void>;
        createFolder(path: string): Promise<void>;
        deleteFile(path: string): Promise<void>;                  // the user confirms (also folders)
        deleteFolder(path: string): Promise<void>; delete(path: string): Promise<void>;
        copy(from: string, to: string): Promise<void>;
        writeBinary(path: string, base64: string): Promise<void>;
        stat(path: string): Promise<{ type: "file" | "folder"; size: number; modified: number; text: boolean; open: boolean }>;
        readBinary(path: string, piece?: { offset?: number; length?: number }): Promise<string>;   // base64 (50 MB whole, pieces ≤ 16 MB)
        onDidChangeFiles(f: (e: { created: string[]; deleted: string[]; changed: string[] }) => void): Disposable;
      };
      window: {
        showInformationMessage(m: string): Promise<void>; showWarningMessage(m: string): Promise<void>;
        showErrorMessage(m: string): Promise<void>;
        showQuickPick<T extends string | { label: string }>(items: T[], opts?: { placeHolder?: string }): Promise<T | undefined>;
        showInputBox(opts: { prompt?: string; value?: string }): Promise<string | undefined>;
        setStatusBarItem(id: string, text: string, tooltip?: string, command?: string): Disposable;
        removeStatusBarItem(id: string): void;
        confetti(): void; effect(name: "confetti" | "fireworks" | "shake" | "sparks"): void;
        createWebviewView(id: string, opts: { title?: string; location?: "sidebar" | "panel" | "editor"; icon?: string; html?: string }): WebviewView;
        createWebviewPanel(id: string, opts: { title?: string; icon?: string; html?: string }): WebviewView;   // editor tab
        createTreeView(id: string, opts: { title?: string; location?: "sidebar" | "panel" | "editor"; icon?: string; items?: TreeItem[] }): TreeView;
        createOverlay(opts: { id?: string; html?: string; area?: "window" | "editor" | "center" | "top" | "bottom";
                              width?: number; height?: number; duration?: number; opacity?: number; interactive?: boolean }): Overlay;
        activeTheme(): Promise<Theme>;
        setStatusBarColor(color: string | null): Promise<void>;
        addButton(b: { id: string; location?: "editor" | string; icon?: string; tooltip?: string; command: string; language?: string }): Disposable;
        createOutputChannel(name: string): OutputChannel;
        showPet(kind: string, name?: string): void; petSay(t: string): void; petJump(): void; petReact(mood: string): void; hidePet(): void;
      };
      languages: {
        createDiagnosticCollection(name: string): DiagnosticCollection;
        registerCompletionItemProvider(langs: string | string[], f: (ctx: { file: string; line: number; col: number; prefix: string; lineText: string; language: string }) =>
          CompletionItem[] | Promise<CompletionItem[]>): Disposable;
        registerHoverProvider(langs: string | string[], f: (ctx: { file: string; word: string; line: number; col: number; lineText: string; language: string }) =>
          string | Promise<string>): Disposable;
        registerDocumentFormattingProvider(langs: string | string[], f: (ctx: { file: string; text: string; language: string; tabSize: number }) =>
          string | Promise<string>): Disposable;
        registerDocumentSymbolProvider(langs: string | string[], f: (ctx: { file: string; text: string; language: string }) =>
          DocumentSymbol[] | Promise<DocumentSymbol[]>): Disposable;
        registerDefinitionProvider(langs: string | string[], f: (ctx: { file: string; word: string; line: number; col: number; lineText: string; language: string }) =>
          { file: string; line: number } | null | Promise<{ file: string; line: number } | null>): Disposable;
        registerCodeLensProvider(langs: string | string[], f: (ctx: { file: string; text: string; language: string }) =>
          CodeLens[] | Promise<CodeLens[]>): Disposable;
        refresh(): void;
      };
      menus: { addItem(m: { id: string; location: "editor/more" | "explorer/context" | string; title: string; command: string; files?: string[] }): Disposable };
      commands: {
        registerCommand(id: string, title: string, f: (...args: any[]) => any): Disposable;
        registerCommand(id: string, f: (...args: any[]) => any): Disposable;
        executeCommand(id: string): Promise<any>;
      };
      config: { get(key: string): string; onDidChange(f: () => void): Disposable };
      vision: { recognizeText(path: string, options?: { page?: number }): Promise<{ lines: { text: string; x: number; y: number; w: number; h: number }[]; width: number; height: number }> };
      speech: { transcribe(path: string, options?: { language?: string }): Promise<{ text: string }> };
      python: { run(code: string): Promise<{ output: string; result: string | null; error: string | null; errorName?: string; line?: number }> };
      tests: {
        list(): Promise<TestInfo[]>;
        run(ids?: string | string[], opts?: { coverage?: boolean; debug?: boolean }): Promise<TestRunResults>;
        results(): Promise<TestRunResults>;
        coverage(): Promise<{ engine: string; percent: number; covered: number; total: number;
                              files: { [path: string]: { percent: number; covered: number[]; missing: number[] } } }>;
        onDidFinishRun(f: (r: TestRunResults) => void): Disposable;
      };
      storage: { get(key: string): string; set(key: string, value: string): void };
      secrets: { get(key: string): Promise<string | undefined>; set(key: string, value: string): Promise<void>;
                 delete(key: string): Promise<void>; keys(): Promise<string[]>;
                 ask(key: string, prompt?: string): Promise<string | undefined> };
      focus: { name(): string; onDidChange(f: (name: string) => void): Disposable };
      text: { misspelledAsync(text: string, lang?: string): Promise<string[]> };
      audio: { play(name: string): void; playFile(path: string): void; speak(text: string, lang?: string): void };
      haptic(kind?: string): void;
      Disposable: { new (f: () => void): Disposable; from(...d: Disposable[]): Disposable };
    }
    interface TestInfo { id: string; name: string; file: string; line: number; kind: "function" | "param";
      state: "not run" | "passed" | "failed" | "error" | "skipped" | "running"; outcome?: "passed" | "failed" | "errored" | "skipped";
      duration?: number; message?: string; errorLine?: number; errorFile?: string; output?: string }
    interface TestRunResults { running: boolean; kind: "run" | "coverage" | "debug"; engine: string; passed?: number; failed?: number;
      errored?: number; skipped?: number; duration?: number; notice?: string; tests: TestInfo[] }
    interface WebviewView extends Disposable {
      id: string; html: string; webview: WebviewView; setHtml(html: string): void;
      postMessage(m: any): Promise<void>; onDidReceiveMessage(f: (m: any) => void): Disposable; reveal(): void;
      onDidDispose(f: () => void): Disposable;
    }
    interface Overlay extends Disposable {
      id: string; setHtml(html: string): void; postMessage(m: any): Promise<void>;
      onDidReceiveMessage(f: (m: any) => void): Disposable; onDidDispose(f: () => void): Disposable;
    }
    interface Theme { name: string; kind: "dark" | "light"; colors: { editor: string; foreground: string; accent: string;
                      sideBar: string; panel: string; border: string; error: string; warning: string } }
    interface TreeItem { id?: string; label: string; description?: string; icon?: string; tooltip?: string;
                         command?: string; collapsed?: boolean; children?: TreeItem[] }
    interface TreeView extends Disposable { id: string; setItems(items: TreeItem[]): void;
                                            onDidSelect(f: (itemId: string) => void): Disposable; reveal(): void }
    interface OutputChannel { name: string; append(t: string): void; appendLine(t: string): void; clear(): void; show(): void; dispose(): void }
    interface Fix { title: string; line?: number; text?: string; command?: string; args?: string[] }
    interface Diagnostic { line: number; col?: number; message: string; severity?: "error" | "warning" | "info"; source?: string; fixes?: Fix[] }
    interface DiagnosticCollection { name: string; set(file: string, d: Diagnostic[]): void; delete(file: string): void; clear(): void; dispose(): void }
    interface DocumentSymbol { name: string; kind?: string; line: number; detail?: string; children?: DocumentSymbol[] }
    interface CodeLens { line: number; title: string; command: string; args?: string[] }
    interface CompletionItem { label: string; insertText?: string; detail?: string; documentation?: string; kind?: string }
    ```
    In a web panel page: acquireIdleApi(): { postMessage(m: any): void; setState(s: any): void; getState(): any }
    """

    static let example = """
    A side panel that lists the TODO comments of the Python files (reads the files), marks them in PROBLEMS with a
    Quick Fix, and shows a quote from a web API (fetch with its permission):

    ```js
    // @name TODO Board
    // @id user.todo-board
    // @description TODO comments of the folder, in a panel and in PROBLEMS
    // @icon checklist
    // @permission network api.github.com

    function activate(idle, context) {
        const diags = idle.languages.createDiagnosticCollection("todo");
        const view = idle.window.createWebviewView("todo.panel", { title: "TODO Board", location: "sidebar", icon: "checklist" });
        view.html = `
            <h3>TODO Board</h3>
            <button id="scan" data-agent-id="scan">Scan</button>
            <p id="zen" style="color:var(--idle-description)"></p>
            <ul id="list"></ul>
            <script>
                const api = acquireIdleApi();
                document.getElementById("scan").onclick = () => api.postMessage({ type: "scan" });
                window.addEventListener("message", e => {
                    const m = e.data;
                    if (m.type === "zen") document.getElementById("zen").textContent = m.text;
                    if (m.type === "todos") {
                        const list = document.getElementById("list");
                        list.innerHTML = "";
                        for (const t of m.items) {          // (no nested backticks: the page is inside a template string)
                            const li = document.createElement("li");
                            const a = document.createElement("a");
                            a.href = "#"; a.textContent = t.file + ":" + t.line;
                            a.dataset.agentId = "todo-" + t.file + "-" + t.line;
                            a.onclick = () => api.postMessage({ type: "open", file: t.file, line: t.line });
                            li.append(a, " " + t.text);
                            list.append(li);
                        }
                    }
                });
            </script>`;

        async function scan() {
            const files = (await idle.workspace.listFiles()).filter(f => f.endsWith(".py"));
            const items = [];
            for (const file of files) {
                const lines = (await idle.workspace.readFile(file)).split("\\n");
                const problems = [];
                lines.forEach((text, i) => {
                    const m = /#\\s*TODO:?\\s*(.*)/.exec(text);
                    if (!m) return;
                    items.push({ file, line: i + 1, text: m[1] });
                    problems.push({ line: i + 1, col: text.indexOf("#") + 1, message: "TODO: " + m[1], severity: "warning",
                                    fixes: [{ title: "Mark as done", line: i + 1, text: text.replace(/TODO:?/, "DONE:") }] });
                });
                diags.set(file, problems);
            }
            await view.postMessage({ type: "todos", items });
        }

        async function zen() {
            try {
                const r = await fetch("https://api.github.com/zen");
                await view.postMessage({ type: "zen", text: await r.text() });
            } catch (e) {
                await view.postMessage({ type: "zen", text: "Offline: " + e.message });
            }
        }

        view.onDidReceiveMessage(m => {
            if (m.type === "scan") scan();
            if (m.type === "open") idle.editor.open(m.file, m.line);
        });
        idle.onDidSave(file => { if (file.endsWith(".py")) scan(); });
        context.subscriptions.push(idle.commands.registerCommand("todo.scan", "TODO Board: Scan", scan));
        scan();
        zen();
    }
    ```
    Then: extensions test id user.todo-board · tap activity.ext:todo.panel · tap extWeb:todo.panel:scan ·
    tap panel.tab:problems · get_ui_tree scope problems.ext.
    """
}
