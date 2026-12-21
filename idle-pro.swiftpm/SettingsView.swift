import SwiftUI
import UIKit

enum AppInfo {
    static let version = "2.0.0 Pro"
    // The version of GitHub: the IPA gets it from the build workflow (Info.plist "IdleBuild"); a Swift
    // Playgrounds zip shows the build it will become and the commit it starts from
    static let playgroundsBuild = "build-88 · 69a3e0f (non-store)"
    static var build: String { (Bundle.main.object(forInfoDictionaryKey: "IdleBuild") as? String) ?? playgroundsBuild }
    static let author = "Tommaso Lancaster"
    static let year = "2026"
}

struct SettingsOverlay: View {
    // true = shown as an editor tab (like the Settings editor of VS Code), not as a floating card
    var embedded: Bool = false
    var onOpen: ((SpecialTab) -> Void)? = nil      // Keyboard Shortcuts, settings.json (as tabs)
    let onClose: () -> Void
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var store = PythonStore.shared
    @State private var query = ""
    @State private var pipName = ""
    @State private var deleteTarget: PyVersion?
    @ObservedObject private var custom = CustomThemes.shared
    @State private var themeEditor: ThemeEditorTarget?           // the Custom theme window
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
    
    var body: some View {
        Group {
            if embedded {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(VS.editor)
            } else {
                GeometryReader { geo in
                    ZStack {
                        Color.black.opacity(0.55)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture(perform: onClose)
                            .agentControl("settings.dismiss", "Close Settings (tap outside)", action: onClose)
                        content
                            .frame(width: max(300, min(geo.size.width - 40, 700)),
                                   height: max(300, min(geo.size.height - 60, 900)))
                            .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.5), radius: 20, y: 8)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .agentLayer(AgentLayer.settings)
            }
        }
        .confirmationDialog("Delete this Python version from the iPad?",
                            isPresented: Binding(get: { deleteTarget != nil },
                                                 set: { if !$0 { deleteTarget = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let v = deleteTarget { store.deleteVersion(v) }
                deleteTarget = nil
            }
        } message: { Text("Its libraries are deleted too. You can download it again later.") }
        // the custom theme editor covers the whole app, with its own dimmed background
        .fullScreenCover(item: $themeEditor) { target in
            Group {
                switch target {
                case .workbench(let b):
                    WorkbenchThemeEditor(original: b) { themeEditor = nil }
                case .syntax(let t):
                    SyntaxThemeEditor(original: t) { themeEditor = nil }
                }
            }
            .presentationBackground(.clear)
            .preferredColorScheme(.dark)
        }
    }
    
    private var content: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(VS.border).frame(height: 1)
            ScrollView {
                VStack(spacing: 16) {
                    appearanceCard
                    editorCard
                    syntaxCard
                    behaviorCard
                    browserCard
                    pythonCard
                    cppCard
                    librariesCard
                    pypiCard
                    aboutSection
                }
                .padding(16)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }
    
    // MARK: Pieces
    
    private var header: some View {
        HStack(spacing: 12) {
            Text("Settings").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color.white)
            Spacer()
            // like the icons at the top right of VS Code's Settings editor
            if let open = onOpen {
                pill("Keyboard Shortcuts", "keyboard") { open(.keybindings) }
                pill("Open Settings (JSON)", "curlybraces") { open(.settingsJSON) }
            }
            if !embedded { Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 28))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .agentControl("settings.close", "Close Settings (Esc)", action: onClose)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
    }
    
    private func card<Content: View>(_ title: String, _ icon: String,
                                     @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(Theme.blue)
                Text(title).font(.headline)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(VS.border, lineWidth: 1))
    }
    
    private func pill(_ title: String, _ icon: String, destructive: Bool = false, agentID: String? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title).lineLimit(1)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(destructive ? Color.red.opacity(0.18) : Theme.blue, in: RoundedRectangle(cornerRadius: 2))
            .foregroundStyle(destructive ? Color.red : Color.white)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .agentControl(agentID ?? AgentUI.autoID(title)?.replacingOccurrences(of: "button.", with: "settings."), title,
                      sensitive: destructive, action: action)
    }
    
    // MARK: Appearance
    
    private var appearanceCard: some View {
        card("Appearance", "paintpalette.fill") {
            Text("Accent color").font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
                ForEach(AccentPreset.all) { p in
                    let sel = settings.accentHex == p.hex
                    Button { settings.accentHex = p.hex } label: {
                        Circle().fill(Color(hex: p.hex))
                            .frame(width: 36, height: 36)
                            .overlay(Circle().stroke(Color.white, lineWidth: sel ? 3 : 0))
                            .overlay(Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.white)
                                .opacity(sel ? 1 : 0))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(p.name)
                    .agentControl("settings.accent:" + p.name, "Accent color " + p.name, role: "option", selected: sel) {
                        settings.accentHex = p.hex
                    }
                }
            }
            // any other color: the color wheel at the end of the row
            let custom = !AccentPreset.all.contains { $0.hex == settings.accentHex }
            ColorPicker("Custom color", selection: Binding<Color>(
                get: { Color(hex: settings.accentHex) },
                set: { settings.accentHex = $0.hexValue }), supportsOpacity: false)
                .labelsHidden()
                .scaleEffect(1.3)
                .frame(width: 44, height: 36)
                .overlay(Circle().stroke(Color.white, lineWidth: custom ? 2 : 0).frame(width: 42, height: 42))
                .accessibilityLabel("Custom color")
                // the color wheel can't be turned by Claude: it types the hex code instead (type_text replace true)
                .agentField("settings.accentHex", "Custom accent color: a hex code like #3794FF (type with replace true)",
                            text: Binding(get: { Hex.string(settings.accentHex) },
                                          set: { if let v = Hex.parse($0) { settings.accentHex = v } }))
            }
            
            Text("Color theme").font(.subheadline).foregroundStyle(.secondary).padding(.top, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(AppBackground.builtIn) { b in bgTile(b) }
                    ForEach(custom.workbench) { b in
                        bgTile(b).contextMenu {
                            Button { themeEditor = .workbench(b) } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                            Button(role: .destructive) { custom.deleteWorkbench(b.id) } label: { Label("Delete", systemImage: "trash") }
                        }
                        // the long-press menu for Claude (long_press settings.theme:<name>)
                        .agentMenu("settings.theme:" + b.name + "/menu", "Long-press menu of the theme " + b.name) {
                            [VSMenuItem.item("Edit") { themeEditor = .workbench(b) },
                             VSMenuItem.item("Delete", destructive: true) { custom.deleteWorkbench(b.id) }]
                        }
                    }
                    newThemeTile(width: 96, height: 62, agentID: "settings.newTheme") { themeEditor = .workbench(nil) }
                }
                .padding(.vertical, 2)
            }
        }
    }
    
    // "Custom": opens the editor of a new theme (the last tile of the list)
    private func newThemeTile(width: CGFloat?, height: CGFloat, agentID: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .overlay(Image(systemName: "plus").font(.system(size: 20, weight: .medium)).foregroundStyle(.secondary))
                    .frame(width: width, height: height)
                    .frame(maxWidth: width == nil ? .infinity : nil)
                Text("Custom…").font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .agentControl(agentID, "Custom… (new theme: opens the theme editor)", action: action)
    }
    
    // A tiny workbench: title bar, activity bar, side bar, editor and status bar in the theme's colors
    private func bgTile(_ b: AppBackground) -> some View {
        let sel = settings.backgroundID == b.id
        return Button { settings.backgroundID = b.id } label: {
            VStack(spacing: 6) {
                VStack(spacing: 0) {
                    Color(hex: b.titleBar).frame(height: 8)
                    HStack(spacing: 0) {
                        Color(hex: b.activityBar).frame(width: 9)
                        Color(hex: b.sideBar).frame(width: 22)
                        Color(hex: b.editor)
                    }
                    Color(hex: b.statusBar).frame(height: 6)
                }
                .frame(width: 96, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(sel ? Theme.blue : Color.white.opacity(0.15), lineWidth: sel ? 2 : 1))
                Text(b.name).font(.caption).foregroundStyle(sel ? Color.white : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .agentControl("settings.theme:" + b.name, "Color theme " + b.name, role: "option", selected: sel) {
            settings.backgroundID = b.id
        }
    }
    
    // MARK: Editor
    
    private var editorCard: some View {
        card("Editor", "character.cursor.ibeam") {
            HStack {
                Text("Text size")
                Spacer()
                Text("\(Int(settings.editorFontSize)) pt")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Stepper("Text size", value: $settings.editorFontSize,
                        in: SettingsStore.fontRange, step: 1)
                .labelsHidden()
                .fixedSize()
                .agentControl("settings.fontSize.decrease", "Text size − (now \(Int(settings.editorFontSize)) pt)") {
                    settings.editorFontSize = max(SettingsStore.fontRange.lowerBound, settings.editorFontSize - 1)
                }
                .agentControl("settings.fontSize.increase", "Text size + (now \(Int(settings.editorFontSize)) pt)") {
                    settings.editorFontSize = min(SettingsStore.fontRange.upperBound, settings.editorFontSize + 1)
                }
            }
            Text("print(\"Hello, world!\")")
                .font(.system(size: CGFloat(settings.editorFontSize), design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: Theme.bg.card), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("Also with ⌘+ and ⌘− (⌘0 goes back to \(Int(SettingsStore.defaultFontSize)) pt). The terminal follows the editor.")
                .font(.caption).foregroundStyle(.secondary)
            
            Toggle("Indent guides", isOn: $settings.indentGuides)
                .agentToggle("settings.indentGuides", "Indent guides", isOn: $settings.indentGuides)
                .padding(.top, 4)
            Text("The vertical lines that show the indentation levels; the one of the block with the cursor is brighter.")
                .font(.caption).foregroundStyle(.secondary)
            
            Toggle("Minimap", isOn: $settings.minimap)
                .agentToggle("settings.minimap", "Minimap", isOn: $settings.minimap)
            Text("The whole file in small on the right side of the editor: touch or drag it to jump.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Sticky Scroll", isOn: $settings.stickyScroll)
                .agentToggle("settings.stickyScroll", "Sticky Scroll", isOn: $settings.stickyScroll)
            Text("While you scroll, the lines that open the blocks you're inside (def, class, for, if…) stay pinned at the top of the editor, so you always know where you are. Tap one to jump to it.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Bracket pair colors", isOn: $settings.bracketColors)
                .agentToggle("settings.bracketColors", "Bracket pair colors", isOn: $settings.bracketColors)
            Text("( ) [ ] { } get a color for each nesting level; a bracket without its pair turns red.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Problems at the end of the line", isOn: $settings.inlineProblems)
                .agentToggle("settings.inlineProblems", "Problems at the end of the line", isOn: $settings.inlineProblems)
            Text("Errors and warnings are written next to the code (“● 'c' is not defined”) and the line is colored red or yellow. When it's off, you find them in PROBLEMS and in the status bar.")
                .font(.caption).foregroundStyle(.secondary)
            
            Toggle("Autocomplete", isOn: $settings.autocompleteEnabled)
                .agentToggle("settings.autocompleteEnabled", "Autocomplete", isOn: $settings.autocompleteEnabled)
                .padding(.top, 4)
            Text("Suggests functions, list and string methods, keywords and the names in your file, with the description from the Cheat Sheet. Tab or Return accepts, ↑ ↓ choose, Esc closes.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    
    // MARK: Syntax colors
    
    private var syntaxCard: some View {
        card("Syntax colors", "paintbrush.pointed.fill") {
            Text("Colors of the code in the editor and in the visualizer.")
                .font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                ForEach(SyntaxTheme.builtIn) { t in syntaxTile(t) }
                ForEach(custom.syntax) { t in
                    syntaxTile(t).contextMenu {
                        Button { themeEditor = .syntax(t) } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                        Button(role: .destructive) { custom.deleteSyntax(t.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .agentMenu("settings.syntax:" + t.name + "/menu", "Long-press menu of the syntax colors " + t.name) {
                        [VSMenuItem.item("Edit") { themeEditor = .syntax(t) },
                         VSMenuItem.item("Delete", destructive: true) { custom.deleteSyntax(t.id) }]
                    }
                }
                newThemeTile(width: nil, height: 92, agentID: "settings.newSyntaxTheme") { themeEditor = .syntax(nil) }
            }
            Text("Press and hold one of your themes to edit or delete it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    
    private func syntaxTile(_ t: SyntaxTheme) -> some View {
        let sel = settings.syntaxThemeID == t.id
        // One line of the preview: pieces of text, each with its color
        func line(_ parts: [(String, UInt32)]) -> Text {
            // one AttributedString with a color per piece (Text + Text is deprecated in iOS 26)
            var a = AttributedString()
            for p in parts {
                var piece = AttributedString(p.0)
                piece.foregroundColor = Color(hex: p.1)
                a.append(piece)
            }
            return Text(a)
        }
        let line1 = line([("def ", t.keyword), ("area", t.function), ("(r):", t.text)])
        let line2 = line([("    ", t.text), ("return ", t.keyword), ("3.14", t.number), (" * r * r", t.text)])
        let line3 = line([("print", t.builtin), ("(", t.text), ("\"Area\"", t.string), (", ", t.text),
                          ("True", t.constant), (")", t.text)])
        let line4 = line([("# done", t.comment)])
        return Button { settings.syntaxThemeID = t.id } label: {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    line1
                    line2
                    line3
                    line4
                }
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: Theme.bg.card), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack {
                    Text(t.name).font(.callout.weight(.semibold))
                        .foregroundStyle(sel ? Color.white : Color.secondary)
                    Spacer()
                    if sel {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.blue)
                    }
                }
            }
            .padding(8)
            .background(Color.white.opacity(sel ? 0.1 : 0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(sel ? Theme.blue : Color.white.opacity(0.1), lineWidth: sel ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t.name)
        .agentControl("settings.syntax:" + t.name, "Syntax colors " + t.name, role: "option", selected: sel) {
            settings.syntaxThemeID = t.id
        }
    }
    
    // MARK: Behavior
    
    private var behaviorCard: some View {
        card("Panels & behavior", "slider.horizontal.3") {
            Toggle("Modern UI (rounded cards)", isOn: $settings.modernLayout)
                .agentToggle("settings.modernLayout", "Modern UI (rounded cards)", isOn: $settings.modernLayout)
            Text("Like VS Code 2026: side bar, editor and panel are separate cards with rounded corners and a small gap. Turn it off for the classic layout, where the parts touch each other.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Toggle("Cheat Sheet", isOn: $settings.cheatEnabled)
                .agentToggle("settings.cheatEnabled", "Cheat Sheet", isOn: $settings.cheatEnabled)
            Text("Shows the Cheat Sheet button (⌥⌘C): a Python summary with strings, lists, dictionaries, files and more, searchable with ⌘F. It's also where the autocomplete descriptions come from.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Hide terminal when writing code", isOn: $settings.hideTerminalWhileTyping)
                .agentToggle("settings.hideTerminalWhileTyping", "Hide terminal when writing code", isOn: $settings.hideTerminalWhileTyping)
                .padding(.top, 4)
            Text("The terminal disappears while the keyboard is on the editor and comes back when you stop typing or press Run. It only comes back if it was open before.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Step-by-step visualizer", isOn: $settings.vizEnabled)
                .agentToggle("settings.vizEnabled", "Step-by-step visualizer", isOn: $settings.vizEnabled)
                .padding(.top, 4)
            Text("Adds a Visualize button (⌥⌘V): the program runs once and you can move through every step, seeing variables, lists, dictionaries and objects drawn with arrows, like Python Tutor. It's meant for small programs (up to 500 steps).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    
    // MARK: Browser

    private var browserCard: some View {
        card("Browser", "globe") {
            BrowserEnginePicker()
        }
    }

    // MARK: C / C++ (CRuntime.swift)

    private var cppCard: some View {
        card("C / C++", "chevron.left.forwardslash.chevron.right") {
            CppSettingsSection()
        }
    }

    // MARK: Python versions
    
    private var pythonCard: some View {
        card("Python", "terminal.fill") {
            Text("Each version is stored on the iPad, so you can use it offline.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(PythonStore.catalog) { v in versionRow(v) }
            if let m = store.message {
                Text(m).font(.caption).foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.42))
            }
        }
    }
    
    private func versionRow(_ v: PyVersion) -> some View {
        let installed = store.isInstalled(v)
        let isActive = v.id == settings.pythonVersion
        let busy = store.busy.contains("v:" + v.id)
        let size = installed ? PythonStore.fmt(store.bytes(in: store.dir(v))) : "Not downloaded"
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(v.title)  ·  Pyodide \(v.id)").font(.callout.weight(.semibold))
                Text("\(size) · \(v.note)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if busy {
                ProgressView()
            } else {
                if !installed { pill("Download", "arrow.down.circle", agentID: "settings.python:\(v.id)/download") { store.downloadVersion(v) } }
                if installed && !isActive {
                    pill("Use", "checkmark.circle", agentID: "settings.python:\(v.id)/use") { settings.pythonVersion = v.id }
                    pill("Delete", "trash", destructive: true, agentID: "settings.python:\(v.id)/delete") { deleteTarget = v }
                }
                if isActive {
                    Text("In use").font(.caption.weight(.semibold)).foregroundStyle(Theme.lightBlue)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.blue.opacity(0.18), in: Capsule())
                }
            }
        }
    }
    
    // MARK: Libraries included with Python
    
    private var librariesCard: some View {
        let v = store.active
        let pk = store.packages(for: v)
        let d = store.dir(v)
        let names: [String] = {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                return PythonStore.popular.filter { pk[$0] != nil }
            }
            let q = query.lowercased()
            return pk.keys.filter { $0.lowercased().contains(q) }.sorted().prefix(40).map { $0 }
        }()
        return card("Libraries", "shippingbox.fill") {
            if pk.isEmpty {
                Text("Download \(v.title) above first (internet needed once): its library list appears here.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("For \(v.title) · \(PythonStore.fmt(store.bytes(in: d, skipCore: true))) of libraries on this iPad")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search all libraries…", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .agentField("settings.librarySearch", "Search all libraries", text: $query)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .agentControl("settings.librarySearch.clear", "Clear the library search") { query = "" }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                
                if names.isEmpty {
                    Text("No library found.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(names, id: \.self) { n in packageRow(n, pk, v, d) }
                Text("A downloaded library works offline: just `import` it in your code. Plots from matplotlib (plt.show()) open in a window.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    
    private func packageRow(_ name: String, _ pk: [String: PyPackage], _ v: PyVersion, _ d: URL) -> some View {
        let p = pk[name]
        let done = store.isDownloaded(name, pk, d)
        let busy = store.busy.contains("p:" + name)
        let status = done
        ? "Downloaded · \(PythonStore.fmt(store.closureBytes(name, pk, d)))"
        : "Not downloaded · \(p?.version ?? "")"
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p?.name ?? name).font(.callout.weight(.semibold))
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if busy {
                ProgressView()
            } else if done {
                pill("Delete", "trash", destructive: true, agentID: "settings.library:\(name)/delete") { store.deletePackage(name) }
            } else {
                pill("Download", "arrow.down.circle", agentID: "settings.library:\(name)/download") { store.downloadPackage(name) }
            }
        }
    }
    
    // MARK: Install from PyPI
    
    private var pypiCard: some View {
        let busy = store.pipBusy
        return card("Install from PyPI", "square.and.arrow.down.fill") {
            Text("Any pure-Python library from pypi.org (for example fastf1). It is downloaded together with its dependencies, saved on the iPad and works offline afterwards. Internet is needed only for the installation.")
                .font(.caption).foregroundStyle(.secondary)
            
            HStack(spacing: 8) {
                Image(systemName: "shippingbox").foregroundStyle(.secondary)
                TextField("Library name, e.g. fastf1", text: $pipName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { installPip() }
                    .agentField("settings.pipName", "Library name to install from PyPI", text: $pipName,
                                submit: { installPip() })
                pill("Install", "arrow.down.circle", agentID: "settings.pipInstall") { installPip() }
                    .opacity(busy == nil ? 1 : 0.4)
                    .disabled(busy != nil)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            
            if let b = busy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Installing \(b)… it can take a few minutes, because it also downloads its dependencies.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let m = store.pipMessage {
                Text(m).font(.caption).foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.42))
            }
            
            ForEach(store.pip) { e in pipRow(e) }
            
            Text("Libraries that need compiled code (C or Rust) can't be installed this way. Their dependencies that Python already includes, like numpy or pandas, are downloaded as well.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    
    private func pipRow(_ e: PipEntry) -> some View {
        let version = e.version.isEmpty ? "" : "\(e.version) · "
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).font(.callout.weight(.semibold))
                Text("\(version)\(PythonStore.fmt(store.pipBytes(e))) · \(store.pipFileCount(e)) files")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            pill("Delete", "trash", destructive: true, agentID: "settings.pip:\(e.name)/delete") {
                store.deletePip(e.name)
                PythonRunner.current?.reload()
            }
        }
    }
    
    private func installPip() {
        let n = pipName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        if let r = PythonRunner.current {
            r.pipInstall(n)
        } else {
            store.pipMessage = "Python isn't ready yet."
        }
        pipName = ""
    }
    
    // MARK: About
    
    // one button in the middle: the About window (app icon and information)
    private var aboutSection: some View {
        pill("About Idle Pro", "info.circle") { AboutPresenter.shared.shown = true }
            .frame(maxWidth: .infinity)
            .padding(.top, 10).padding(.bottom, 8)
    }
}

// MARK: - About (from Settings and from Help › About Idle)

final class AboutPresenter: ObservableObject {
    static let shared = AboutPresenter()
    @Published var shown = false
}

// The card of the About window (the dimmed background and the animation are in ContentView.aboutOverlay)
struct AboutOverlay: View {
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 14) {
                Image("AboutIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 168, height: 168)
                    .clipShape(RoundedRectangle(cornerRadius: 168 * 0.2237, style: .continuous))
                    .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
                    .padding(.top, 8)
                Text("Idle Pro").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color.white)
                VStack(spacing: 4) {
                    Text("Version \(AppInfo.version)").font(.callout).foregroundStyle(.secondary)
                    Text(AppInfo.build).font(.callout.monospaced()).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("Developed by \(AppInfo.author)").font(.callout.weight(.semibold)).foregroundStyle(Color.white)
                    Text(AppInfo.year).font(.callout).foregroundStyle(.secondary)
                    Text("Icons: Codicons © Microsoft, CC BY 4.0").font(.caption).foregroundStyle(.secondary)
                        .padding(.top, 6)
                    Text("DevTools: chii and chobitsu © liriliri (MIT), Chrome DevTools frontend © The Chromium Authors (BSD) · Markdown: marked © Christopher Jeffrey (MIT)")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Text("C/C++: clang and lld (LLVM, Apache 2.0 with LLVM exceptions) via YoWASP, wasi-libc and libc++ of wasi-sdk · TypeScript \(TSHost.version) © Microsoft (Apache 2.0)")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 40).padding(.top, 28).padding(.bottom, 32)
            .frame(width: 380)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
            // Esc closes it (a tap outside too)
            .background {
                Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
            }
    }
}

// The search engine of the integrated browser: one thin row with a drop-down menu
struct BrowserEnginePicker: View {
    @ObservedObject private var store = BrowserStore.shared

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Search engine").font(.system(size: 14)).foregroundStyle(Color.white)
                Text(store.searchEngine.detail).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Menu {
                ForEach(SearchEngine.allCases) { e in
                    Button {
                        store.searchEngine = e
                    } label: {
                        if store.searchEngine == e {
                            Label(e.rawValue, systemImage: "checkmark")
                        } else {
                            Text(e.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(store.searchEngine.rawValue).font(.system(size: 13))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10).frame(height: 28)
                .background(VS.input, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(VS.inputBorder, lineWidth: 1))
            }
            .agentMenu("settings.searchEngine", "Search engine of the browser", value: store.searchEngine.rawValue) {
                SearchEngine.allCases.map { e in
                    VSMenuItem.item(e.rawValue, checked: store.searchEngine == e) { store.searchEngine = e }
                }
            }
        }
    }
}
