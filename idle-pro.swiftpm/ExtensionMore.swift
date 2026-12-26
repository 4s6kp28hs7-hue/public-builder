import SwiftUI
import Combine

// MARK: - Extensions, phase 5.1 (build A)
//
// • overlays: idle.window.createOverlay({html, area, duration, opacity, interactive}) — a web page over the app
//   (celebrations, status indicators, animations). Taps go through it unless it's interactive (then it has a close
//   button); it closes by itself after its duration, and "Extensions: Close All Overlays" closes them all;
// • views in the editor area: createWebviewPanel / createWebviewView with location "editor" (a tab like Settings);
// • events: a file opened or closed, the selection/cursor, a program started, the theme, the folder;
// • idle.secrets: values in the Keychain, only for that extension; ask() opens a field typed only by the user;
// • files: copy, stat, readBinary / writeBinary (base64); deleteFile also deletes folders.

struct ExtOverlay: Identifiable, Equatable {
    let id: String
    let ext: String
    var area: String          // "window", "editor", "center", "top", "bottom"
    var opacity: Double
    var interactive: Bool
    var width: CGFloat        // 0 = the default of the area
    var height: CGFloat
}

extension ExtensionHost {

    static let maxOverlays = 6

    // a web view of this extension: a view (side bar, panel, editor) or an overlay
    func ownsPanel(_ ext: String, _ id: String) -> Bool {
        views.contains { $0.id == id && $0.ext == ext } || overlays.contains { $0.id == id && $0.ext == ext }
    }

    // MARK: Calls (the "default" of ExtensionHost.call)

    func moreCall(_ ext: String, _ m: String, _ a: [Any]) -> (handled: Bool, value: Any?) {
        func s(_ i: Int) -> String {
            guard i < a.count else { return "" }
            if let v = a[i] as? String { return v }
            if let n = a[i] as? NSNumber { return n.stringValue }
            return ""
        }
        func d(_ i: Int) -> Double { i < a.count ? ((a[i] as? NSNumber)?.doubleValue ?? Double(s(i)) ?? 0) : 0 }
        func b(_ i: Int) -> Bool { i < a.count ? ((a[i] as? NSNumber)?.boolValue ?? false) : false }

        switch m {
        // overlays
        case "createOverlay":
            createOverlay(ext, id: s(0), area: s(1), duration: d(2), opacity: d(3), interactive: b(4),
                          width: d(5), height: d(6), html: s(7))
            return (true, nil)
        case "disposeOverlay":
            if overlays.contains(where: { $0.id == s(0) && $0.ext == ext }) { removeOverlay(s(0), tellExtension: false) }
            return (true, nil)
        case "theme":
            return (true, themeInfo())
        case "setStatusBarColor":
            // "" / null: back to the theme's color (only the extension that colored it can clear it)
            if s(0).isEmpty {
                if statusBarColorExt == ext { statusBarColor = nil; statusBarColorExt = nil }
                return (true, nil)
            }
            guard let c = Hex.parse(s(0)) else { return (true, ExtFail(message: "setStatusBarColor: a color like #FF0000.")) }
            statusBarColorExt = ext
            if statusBarColor != c { statusBarColor = c }
            return (true, nil)

        // secrets (Keychain, one space per extension)
        case "secretGet":
            guard let k = secretKey(s(0)) else { return (true, ExtFail(message: "A secret's key: letters, digits, . _ - (max 100).")) }
            return (true, Keychain.read(secretAccount(ext, k)) ?? NSNull())
        case "secretSet":
            guard let k = secretKey(s(0)) else { return (true, ExtFail(message: "A secret's key: letters, digits, . _ - (max 100).")) }
            let v = s(1)
            guard v.utf8.count <= 16_384 else { return (true, ExtFail(message: "A secret can be at most 16 KB.")) }
            Keychain.write(v, secretAccount(ext, k))
            var keys = secretKeys(ext)
            if !keys.contains(k) { keys.append(k); setSecretKeys(ext, keys) }
            return (true, true)
        case "secretDelete":
            guard let k = secretKey(s(0)) else { return (true, false) }
            Keychain.delete(secretAccount(ext, k))
            setSecretKeys(ext, secretKeys(ext).filter { $0 != k })
            return (true, true)
        case "secretKeys":
            return (true, secretKeys(ext))
        case "secretAsk":
            guard secretKey(s(0)) != nil else { return (true, ExtFail(message: "A secret's key: letters, digits, . _ - (max 100).")) }
            return (true, ExtensionHost.later)

        // files
        case "stat":
            return (true, stat(s(0)))
        case "copy":
            guard has(ext, "files.write") else { return (true, ExtensionHost.needWrite(m)) }
            return (true, ExtensionHost.later)
        case "readBinary":
            guard let p = ExtensionHost.insideFolder(s(0)), !p.isEmpty else { return (true, ExtFail(message: "\(s(0)) is outside the open folder.")) }
            return (true, ExtensionHost.later)
        case "writeBinary":
            guard has(ext, "files.write") else { return (true, ExtensionHost.needWrite(m)) }
            guard let p = ExtensionHost.insideFolder(s(0)), !p.isEmpty, let ws = ws else {
                return (true, ExtFail(message: "\(s(0)) is outside the open folder."))
            }
            guard !ws.folders.contains(p) else { return (true, ExtFail(message: "\(p) is a folder.")) }
            let b64 = s(1)
            guard b64.count <= ExtensionHost.binaryLimit / 3 * 4 + 8,
                  let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                return (true, ExtFail(message: "writeBinary needs base64 (at most 50 MB)."))
            }
            if Workspace.isText(p) && ws.cachedText(p) != nil {
                return (true, ExtFail(message: "\(p) is open in the editor as text: use writeFile."))
            }
            ws.applyPythonWrites([p: GitHash.marker(data)])
            return (true, true)
        default:
            return editorCall(ext, m, a)
        }
    }

    // the calls that answer later (they wait for the user or read the disk)
    @MainActor func moreLater(_ ext: String, _ m: String, _ a: [Any]) async -> Any? {
        func s(_ i: Int) -> String { i < a.count ? (a[i] as? String ?? (a[i] as? NSNumber)?.stringValue ?? "") : "" }
        switch m {
        case "secretAsk":
            guard let k = secretKey(s(0)) else { return ExtFail(message: "Bad key.") }
            guard inputBox == nil else { return ExtFail(message: "Another input box is open: try again when it's closed.") }
            let prompt = s(1).isEmpty ? "\(name(ext)) needs \(k)" : String(s(1).prefix(200))
            let value: String? = await withCheckedContinuation { c in
                inputBox = ExtInput(prompt: prompt, value: "", secret: true) { t in c.resume(returning: t) }
            }
            guard running[ext] != nil, let v = value, !v.isEmpty else { return NSNull() }
            guard v.utf8.count <= 16_384 else { return ExtFail(message: "A secret can be at most 16 KB.") }
            Keychain.write(v, secretAccount(ext, k))
            var keys = secretKeys(ext)
            if !keys.contains(k) { keys.append(k); setSecretKeys(ext, keys) }
            return v
        case "readBinary":
            guard let p = ExtensionHost.insideFolder(s(0)), let ws = ws else { return ExtFail(message: "Outside the open folder.") }
            guard ws.names.contains(p) || ws.documents.contains(p) else { return ExtFail(message: "There is no file \(p).") }
            // a piece: readBinary(p, {offset, length}) — any size, at most 16 MB a time
            if a.count >= 3 {
                let offset = max(0, (a[1] as? NSNumber)?.intValue ?? Int(s(1)) ?? 0)
                let length = min(ExtensionHost.binaryChunk, max(0, (a[2] as? NSNumber)?.intValue ?? Int(s(2)) ?? 0))
                if let t = ws.cachedText(p) {
                    let d = Data(t.utf8)
                    guard offset < d.count else { return "" }
                    return d.subdata(in: offset..<min(d.count, offset + length)).base64EncodedString()
                }
                let piece = await ExtensionHost.readPiece(ws.absoluteURL(p), offset: offset, length: length)
                guard let d = piece else { return ExtFail(message: "Couldn't read \(p).") }
                return d.base64EncodedString()
            }
            if let t = ws.cachedText(p) { return Data(t.utf8).base64EncodedString() }
            let u = ws.absoluteURL(p)
            if let v = try? u.resourceValues(forKeys: [.fileSizeKey, .totalFileSizeKey]),
               let size = v.totalFileSize ?? v.fileSize, size > ExtensionHost.binaryLimit {
                return ExtFail(message: "\(p) is \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)): more than 50 MB. Read it in pieces: readBinary(p, {offset, length}) (stat(p).size tells the size).")
            }
            let data = await ExtensionHost.readData(u)
            guard let d = data else { return ExtFail(message: "Couldn't read \(p).") }
            guard d.count <= ExtensionHost.binaryLimit else {
                return ExtFail(message: "\(p) is bigger than 50 MB: read it in pieces with readBinary(p, {offset, length}).")
            }
            return d.base64EncodedString()
        case "copy":
            guard let from = ExtensionHost.insideFolder(s(0)), let to = ExtensionHost.insideFolder(s(1)),
                  !from.isEmpty, !to.isEmpty, let ws = ws else {
                return ExtFail(message: "Both paths must be inside the open folder.")
            }
            guard ws.names.contains(from) || ws.documents.contains(from) else { return ExtFail(message: "There is no file \(from).") }
            guard !ws.names.contains(to), !ws.documents.contains(to), !ws.folders.contains(to) else {
                return ExtFail(message: "\(to) already exists.")
            }
            let folder = Workspace.parent(to)
            if !folder.isEmpty && !ws.folders.contains(folder) { return ExtFail(message: "There is no folder \(folder).") }
            if Workspace.isText(from) && Workspace.isText(to) {
                let text = await readFile(from)
                ws.agentWrite(to, text)
            } else {
                let data = await ExtensionHost.readData(ws.absoluteURL(from))
                guard let d = data, d.count <= ExtensionHost.binaryLimit else { return ExtFail(message: "Couldn't read \(from) (max 50 MB).") }
                ws.applyPythonWrites([to: GitHash.marker(d)])
            }
            return true
        default:
            return await testsLater(ext, m, a)
        }
    }

    // the bytes of a file away from the interface (a file in iCloud is downloaded first)
    // readBinary / writeBinary: a whole file up to 50 MB; bigger files are read in pieces of 16 MB at most
    static let binaryLimit = 50 * 1024 * 1024
    static let binaryChunk = 16 * 1024 * 1024

    // a piece of a file (readBinary with offset and length), read in the background
    static func readPiece(_ u: URL, offset: Int, length: Int) async -> Data? {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                var out: Data?
                func read(_ x: URL) {
                    guard let h = try? FileHandle(forReadingFrom: x) else { return }
                    defer { try? h.close() }
                    do {
                        try h.seek(toOffset: UInt64(offset))
                        out = try h.read(upToCount: length) ?? Data()
                    } catch { out = nil }
                }
                if Workspace.isOnDevice(u) {
                    read(u)
                } else {
                    var err: NSError?
                    NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &err) { read($0) }
                }
                c.resume(returning: out)
            }
        }
    }

    static func readData(_ u: URL) async -> Data? {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: Workspace.coordReadData(u)) }
        }
    }

    // MARK: Overlays

    private func createOverlay(_ ext: String, id raw: String, area: String, duration: Double, opacity: Double,
                               interactive: Bool, width: Double, height: Double, html: String) {
        let id = "overlay." + ext + "." + raw
        guard ExtensionHost.validID(raw) else {
            addError(ext, "createOverlay: the id \"\(raw)\" isn't valid (letters, digits, . _ - only).", line: 0)
            return
        }
        if !overlays.contains(where: { $0.id == id }) {
            guard overlays.count < ExtensionHost.maxOverlays else {
                addError(ext, "createOverlay: there are already \(ExtensionHost.maxOverlays) overlays on screen.", line: 0)
                return
            }
            guard overlays.filter({ $0.ext == ext }).count < 3 else {
                addError(ext, "createOverlay: an extension can show at most 3 overlays at the same time.", line: 0)
                return
            }
        }
        guard let m = manifest(ext) else { return }
        let areas = ["window", "editor", "center", "top", "bottom"]
        let o = ExtOverlay(id: id, ext: ext, area: areas.contains(area) ? area : "window",
                           opacity: opacity <= 0 ? 1 : min(1, opacity), interactive: interactive,
                           width: CGFloat(max(0, min(4000, width))), height: CGFloat(max(0, min(4000, height))))
        let panel: ExtWebPanel
        if let p = webPanels[id] {
            panel = p
        } else {
            panel = ExtWebPanel(id: id, ext: ext, location: "overlay", allow: allowedDomains(m), host: self)
            webPanels[id] = panel
        }
        panel.container.isUserInteractionEnabled = interactive
        panel.setHTML(String(html.prefix(4_000_000)))
        withAnimation(.easeOut(duration: 0.2)) {
            if let i = overlays.firstIndex(where: { $0.id == id }) { overlays[i] = o } else { overlays.append(o) }
        }
        // it closes by itself: default 4 s, at most 10 minutes (0 = 10 minutes, or when the extension disposes it)
        overlayWork[id]?.cancel()
        let seconds = duration <= 0 ? 600 : min(600, duration / 1000)
        let w = DispatchWorkItem { [weak self] in self?.removeOverlay(id, tellExtension: true) }
        overlayWork[id] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    func removeOverlay(_ id: String, tellExtension: Bool) {
        overlayWork.removeValue(forKey: id)?.cancel()
        guard let o = overlays.first(where: { $0.id == id }) else { return }
        withAnimation(.easeIn(duration: 0.25)) { overlays.removeAll { $0.id == id } }
        // the web view goes after the fade
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self, !self.overlays.contains(where: { $0.id == id }) else { return }
            self.webPanels.removeValue(forKey: id)?.dispose()
        }
        if tellExtension, running[o.ext] != nil {
            engine.send(o.ext, ["t": "viewEvent", "view": id, "kind": "dispose"])
        }
    }

    // Extensions: Close All Overlays (palette), and the close button of an interactive overlay
    func closeAllOverlays() {
        for o in overlays { removeOverlay(o.id, tellExtension: true) }
    }

    // white or black text, whichever reads better on that color
    static func readableText(on c: UInt32) -> Color {
        let r = Double((c >> 16) & 0xFF) / 255, g = Double((c >> 8) & 0xFF) / 255, b = Double(c & 0xFF) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.6 ? Color(hex: 0x1E1E1E) : Color.white
    }

    func cleanUpMore(_ ext: String) {
        if statusBarColorExt == ext { statusBarColor = nil; statusBarColorExt = nil }
        for o in overlays where o.ext == ext { removeOverlay(o.id, tellExtension: false) }
        if highlights[ext] != nil { highlights[ext] = nil }
        var l = lenses
        var changed = false
        for (f, lines) in l {
            let kept = lines.mapValues { $0.filter { $0.ext != ext } }.filter { !$0.value.isEmpty }
            if kept.count != lines.count || kept.values.map(\.count).reduce(0, +) != lines.values.map(\.count).reduce(0, +) {
                l[f] = kept.isEmpty ? nil : kept
                changed = true
            }
        }
        if changed { lenses = l }
        scheduleDocumentProviders(delay: 0.2)
    }

    // MARK: Secrets

    private func secretKey(_ k: String) -> String? {
        let t = k.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 100, ExtensionHost.validID(t) else { return nil }
        return t
    }
    private func secretAccount(_ ext: String, _ key: String) -> String { "ext.secret.\(ext).\(key)" }
    func secretKeys(_ ext: String) -> [String] { UserDefaults.standard.stringArray(forKey: "ext.secretKeys.\(ext)") ?? [] }
    private func setSecretKeys(_ ext: String, _ keys: [String]) {
        UserDefaults.standard.set(keys, forKey: "ext.secretKeys.\(ext)")
        objectWillChange.send()
    }
    // the page of the extension: "Delete Secrets"
    func deleteSecrets(_ ext: String) {
        for k in secretKeys(ext) { Keychain.delete(secretAccount(ext, k)) }
        setSecretKeys(ext, [])
    }

    // MARK: Files

    private func stat(_ raw: String) -> Any {
        guard let p = ExtensionHost.insideFolder(raw), let ws = ws else { return ExtFail(message: "\(raw) is outside the open folder.") }
        let isFolder = p.isEmpty || ws.folders.contains(p)
        guard isFolder || ws.names.contains(p) || ws.documents.contains(p) else { return ExtFail(message: "There is no \(p).") }
        let u = ws.rootURL.appendingPathComponent(p)
        let attrs = try? FileManager.default.attributesOfItem(atPath: u.path)
        var size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        if let t = ws.cachedText(p) { size = t.utf8.count }
        let modified = ((attrs?[.modificationDate] as? Date) ?? Date()).timeIntervalSince1970 * 1000
        return ["type": isFolder ? "folder" : "file", "size": isFolder ? 0 : size, "modified": modified,
                "text": !isFolder && Workspace.isText(p), "open": ws.openNames.contains(p)] as [String: Any]
    }

    // MARK: Theme

    func themeInfo() -> [String: Any] {
        func hex(_ c: Color) -> String {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
            return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(VS.editor).getRed(&r, green: &g, blue: &b, alpha: &a)
        let light = 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.5
        return ["name": SettingsStore.shared.background.name, "kind": light ? "light" : "dark",
                "colors": ["editor": hex(VS.editor), "foreground": hex(VS.fg), "accent": hex(VS.accent),
                           "sideBar": hex(VS.sideBar), "panel": hex(VS.panel), "border": hex(VS.border),
                           "error": hex(VS.errorFg), "warning": hex(VS.warningFg)]]
    }

    // MARK: Events of the editor and of the app

    // the open files (opened / closed) and the folder
    func watchWorkspace() {
        workspaceSubs = []
        guard let ws = ws else { return }
        openSnapshot = ws.openNames
        ws.$openNames.receive(on: DispatchQueue.main).sink { [weak self] names in
            guard let self = self else { return }
            let before = self.openSnapshot
            self.openSnapshot = names
            for f in names where !before.contains(f) { self.emit("open", f) }
            for f in before where !names.contains(f) { self.emit("close", f) }
        }.store(in: &workspaceSubs)
        ws.$rootPath.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.emit("workspace", self?.ws?.folderTitle ?? "", full: true) }
        }.store(in: &workspaceSubs)
    }

    // the cursor and the selection (at most every 150 ms, only if an extension listens)
    func watchEditor() {
        editorSubs = []
        guard let c = editor?.cursor else { return }
        Publishers.CombineLatest3(c.$line, c.$column, c.$selected).dropFirst()
            .sink { [weak self] _, _, _ in self?.selectionMoved() }
            .store(in: &editorSubs)
    }

    private func selectionMoved() {
        guard !(subscribers["selection"] ?? []).isEmpty else { return }
        selectionWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, let c = self.editor?.cursor else { return }
            let file = self.ws?.activeName ?? ""
            self.emit("selection", ["file": file, "line": c.line, "col": c.column, "selectedLength": c.selected])
        }
        selectionWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    // a program starts (Run, the debugger…)
    func watchPython() {
        guard let py = py else { return }
        py.$running.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] on in
            guard on, let self = self else { return }
            self.emit("runStart", ["file": self.ws?.activeName ?? ""])
        }.store(in: &appSubs)
    }

    // the theme of the app
    func watchApp() {
        SettingsStore.shared.$backgroundID.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            // after the change (the colors are read from the new theme)
            DispatchQueue.main.async { if let self = self { self.emit("theme", self.themeInfo()) } }
        }.store(in: &appSubs)
    }
}

// MARK: - The overlays on the screen (in ContentView.extensionOverlay)

struct ExtOverlayLayer: View {
    @ObservedObject var host: ExtensionHost
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(host.overlays) { o in
                    if let p = host.webPanel(o.id) {
                        item(o, p, geo.size)
                            .transition(.opacity)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private func frame(_ o: ExtOverlay, _ size: CGSize) -> CGRect {
        let top = VS.titleBarHeight
        let bottom: CGFloat = 22
        switch o.area {
        case "editor":
            return CGRect(x: leadingInset, y: top, width: max(0, size.width - leadingInset - trailingInset), height: max(0, size.height - top - bottom))
        case "center":
            let w = min(o.width > 0 ? o.width : 360, size.width - 40), h = min(o.height > 0 ? o.height : 240, size.height - 80)
            return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
        case "top":
            let h = min(o.height > 0 ? o.height : 120, size.height / 2)
            return CGRect(x: 0, y: top, width: size.width, height: h)
        case "bottom":
            let h = min(o.height > 0 ? o.height : 120, size.height / 2)
            return CGRect(x: 0, y: size.height - bottom - h, width: size.width, height: h)
        default:
            return CGRect(origin: .zero, size: size)
        }
    }

    @ViewBuilder private func item(_ o: ExtOverlay, _ p: ExtWebPanel, _ size: CGSize) -> some View {
        let f = frame(o, size)
        ZStack(alignment: .topTrailing) {
            ExtWebPanelHost(panel: p)
                .allowsHitTesting(o.interactive)
            if o.interactive {
                Button { host.removeOverlay(o.id, tellExtension: true) } label: {
                    Codicon(.close, size: 14, color: VS.fg)
                        .frame(width: 22, height: 22)
                        .background(VS.widget.opacity(0.9), in: RoundedRectangle(cornerRadius: 5))
                        .padding(6)
                }
                .buttonStyle(.plain)
                .agentControl("extOverlay:\(o.id).close", "Close the overlay of \(host.name(o.ext))",
                              action: { host.removeOverlay(o.id, tellExtension: true) })
            }
        }
        .frame(width: f.width, height: f.height)
        .opacity(o.opacity)
        .offset(x: f.minX, y: f.minY)
        .accessibilityHidden(!o.interactive)
    }
}
