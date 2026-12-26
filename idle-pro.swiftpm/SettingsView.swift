import SwiftUI
import UIKit

enum AppInfo {
    static let version = "2.0.0 Pro"
    // The version of GitHub: the IPA gets it from the build workflow (Info.plist "IdleBuild"); a Swift
    // Playgrounds zip shows the build it will become and the commit it starts from
    static let playgroundsBuild = "build-150 · f455379 (non-store)"
    static var build: String { (Bundle.main.object(forInfoDictionaryKey: "IdleBuild") as? String) ?? playgroundsBuild }
    // what the connected AI reads (get_state, the instructions of the connector and of the chats)
    static var forAI: String { "Idle Pro \(version), \(build)" }
    static let author = "Tommaso Lancaster"
    static let year = "2026"
}

// MARK: - The Settings window (⌘,)
// A window over the workbench: the search and the pages on the left, the settings of the page on the right.
// A search shows the settings that match from every page.

enum SettingsSection: String, CaseIterable, Identifiable {
    case appearance = "Appearance", icons = "Icons", editor = "Editor", layout = "Layout", ai = "AI", languages = "Languages",
         browser = "Browser", storage = "Storage", about = "About"

    var id: String { rawValue }

    var icon: CI {
        switch self {
        case .appearance: return .symbolColor
        case .icons: return .fileMedia
        case .editor: return .code
        case .layout: return .layout
        case .ai: return .sparkle
        case .languages: return .fileCode
        case .browser: return .globe
        case .storage: return .database
        case .about: return .info
        }
    }
}

// A switch of Customize Layout, shown in Settings › Layout too (made by ContentView: LayoutMenu.swift)
struct SettingsLayoutRow: Identifiable {
    let id: String
    let icon: CI
    let title: String
    let keys: String
    let on: Bool
    let action: () -> Void
}

// One setting: its words (for the search) and how it is drawn
struct SettingItem: Identifiable {
    let id: String
    let title: String
    var detail = ""
    var keywords = ""
    var wide = false                    // the control goes under the title, as wide as the page
    let content: () -> AnyView

    func matches(_ words: [String]) -> Bool {
        let all = (title + " " + detail + " " + keywords).lowercased()
        return words.allSatisfy { all.contains($0) }
    }
}

struct SettingGroup: Identifiable {
    let title: String
    let items: [SettingItem]
    var id: String { title }
}

// A button of the settings, with its own id (the same words are on many rows)
struct SettingsButton: View {
    let title: String
    let id: String
    var label: String? = nil
    var secondary = false
    var enabled = true
    var destructive = false
    var sensitive = false               // Claude asks the user before tapping it
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(background, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hover = $0 }
        .agentControl(id, label ?? title, enabled: enabled, sensitive: sensitive, action: action)
    }

    private var foreground: Color {
        if destructive { return Color.white }
        return secondary ? VS.fg : Color.white
    }

    private var background: Color {
        if destructive { return Color(hex: hover ? 0xB62324 : 0xC93C37) }
        if secondary { return hover ? VS.listHover : VS.input }
        return hover ? VS.accentHover : VS.accent
    }
}

struct SettingsOverlay: View {
    // true = shown as an editor tab (like the Settings editor of VS Code), not as a floating window
    var embedded: Bool = false
    var layout: [SettingsLayoutRow] = []           // the switches of Customize Layout
    var onDeleteChats: () -> Void = {}
    var onOpen: ((SpecialTab) -> Void)? = nil      // Keyboard Shortcuts, settings.json (as tabs)
    let onClose: () -> Void
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var store = PythonStore.shared
    @ObservedObject private var custom = CustomThemes.shared
    @AppStorage("settings.section") private var sectionName = SettingsSection.appearance.rawValue
    @State private var search = ""
    @State private var query = ""                                // the search of the Python libraries
    @State private var pipName = ""
    @State private var iconSearch = ""
    @State private var iconType: FileIconType?                   // the type whose icon is being chosen
    @State private var themeEditor: ThemeEditorTarget?           // the Custom theme window
    @FocusState private var searching: Bool

    private var section: SettingsSection { SettingsSection(rawValue: sectionName) ?? .appearance }
    private var words: [String] { search.lowercased().split(separator: " ").map(String.init) }

    var body: some View {
        Group {
            if embedded {
                window(narrow: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                floating
            }
        }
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

    private var floating: some View {
        GeometryReader { geo in
            let w = max(300, min(geo.size.width - 40, 940))
            let h = max(300, min(geo.size.height - 60, 780))
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            ZStack {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .agentControl("settings.dismiss", "Close Settings (tap outside)", action: onClose)
                window(narrow: w < 640)
                    .frame(width: w, height: h)
                    .clipShape(shape)
                    .overlay(shape.stroke(VS.widgetBorder, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .agentLayer(AgentLayer.settings)
    }

    private func window(narrow: Bool) -> some View {
        VStack(spacing: 0) {
            header
            VS.border.frame(height: 1)
            HStack(spacing: 0) {
                sidebar(narrow: narrow)
                VS.border.frame(width: 1)
                page
            }
        }
        .background(VS.editor)
        .overlay { if let t = iconType { FileIconCard(type: t) { iconType = nil }.id(t.id) } }
        .background {
            // Esc: first the icons of a type, then the window
            Button("") {
                if iconType != nil { iconType = nil } else { onClose() }
            }
                .keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    // MARK: The bar at the top

    private var header: some View {
        HStack(spacing: 6) {
            Codicon(.settingsGear, size: 16, color: VS.fg)
            Text("Settings").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
            Spacer(minLength: 8)
            if let open = onOpen {
                ActionButton(icon: .keyboard, help: "Keyboard Shortcuts", agentID: "settings.keyboard-shortcuts") { open(.keybindings) }
                ActionButton(icon: .json, help: "Open Settings (JSON)", agentID: "settings.open-settings") { open(.settingsJSON) }
            }
            if !embedded {
                ActionButton(icon: .close, help: "Close Settings (Esc)", agentID: "settings.close", action: onClose)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(VS.titleBar)
    }

    // MARK: The pages

    private func sidebar(narrow: Bool) -> some View {
        VStack(spacing: 2) {
            if !narrow { searchBox.padding(.bottom, 8) }
            ForEach(SettingsSection.allCases) { s in sectionRow(s, narrow: narrow) }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(width: narrow ? 48 : 200)
        .background(VS.sideBar)
    }

    private var searchBox: some View {
        HStack(spacing: 6) {
            Codicon(.search, size: 14, color: VS.descFg)
            TextField("", text: $search, prompt: Text("Search settings").foregroundStyle(Color(hex: 0x989898)))
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searching)
                .agentField("settings.search", "Search settings (in every page)", text: $search)
            if !search.isEmpty {
                ActionButton(icon: .close, help: "Clear", size: 18, iconSize: 12, agentID: "settings.search.clear") { search = "" }
            }
        }
        .padding(.horizontal, 6).frame(height: 28)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(searching ? VS.accent : VS.inputBorder, lineWidth: 1))
    }

    private func sectionRow(_ s: SettingsSection, narrow: Bool) -> some View {
        let on = search.isEmpty && s == section
        return Button { go(s) } label: {
            HStack(spacing: 8) {
                Codicon(s.icon, size: 16, color: on ? Color.white : VS.fg)
                if !narrow {
                    Text(s.rawValue).font(.system(size: 13)).foregroundStyle(on ? Color.white : VS.fg)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .frame(maxWidth: .infinity)
            .background(on ? VS.listActiveSel : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(s.rawValue)
        .agentControl("settings.section:" + s.rawValue, "Settings › " + s.rawValue, role: "tab", selected: on) { go(s) }
    }

    private func go(_ s: SettingsSection) {
        search = ""
        searching = false
        sectionName = s.rawValue
    }

    @ViewBuilder private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if words.isEmpty {
                    Text(section.rawValue).font(.system(size: 20, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
                    ForEach(groups(section)) { g in groupView(g.title, g.items) }
                } else {
                    results
                }
            }
            .padding(20)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .id(words.isEmpty ? section.rawValue : "search")            // every page starts from its top
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var results: some View {
        let found = matching()
        if found.isEmpty {
            Text("No settings found for “\(search)”.").font(.system(size: 13)).foregroundStyle(VS.descFg)
        }
        ForEach(found) { g in groupView(g.title, g.items) }
    }

    private func matching() -> [SettingGroup] {
        let w = words
        var out: [SettingGroup] = []
        for s in SettingsSection.allCases {
            for g in groups(s) {
                let whole = SettingItem(id: "", title: s.rawValue + " " + g.title, content: { AnyView(EmptyView()) }).matches(w)
                let items = whole ? g.items : g.items.filter { $0.matches(w) }
                if !items.isEmpty { out.append(SettingGroup(title: s.rawValue + " › " + g.title, items: items)) }
            }
        }
        return out
    }

    private func groupView(_ title: String, _ items: [SettingItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
            VStack(spacing: 0) {
                ForEach(items) { i in
                    if i.id != items.first?.id { VS.border.frame(height: 1) }
                    itemView(i).padding(.horizontal, 14).padding(.vertical, 11)
                }
            }
            .background(VS.sideBar, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.border, lineWidth: 1))
        }
    }

    @ViewBuilder private func itemView(_ i: SettingItem) -> some View {
        if i.wide {
            VStack(alignment: .leading, spacing: 10) {
                if !i.title.isEmpty { itemText(i) }
                i.content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 14) {
                itemText(i)
                Spacer(minLength: 8)
                i.content()
            }
        }
    }

    private func itemText(_ i: SettingItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(i.title).font(.system(size: 13)).foregroundStyle(VS.fg)
            if !i.detail.isEmpty {
                Text(i.detail).font(.system(size: 12)).foregroundStyle(VS.descFg)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func groups(_ s: SettingsSection) -> [SettingGroup] {
        switch s {
        case .appearance: return appearanceGroups
        case .icons: return iconGroups
        case .editor: return editorGroups
        case .layout: return layoutGroups
        case .ai: return aiGroups
        case .languages: return languageGroups
        case .browser: return browserGroups
        case .storage: return storageGroups
        case .about: return aboutGroups
        }
    }

    // MARK: Pieces

    private func toggle(_ id: String, _ title: String, _ detail: String, _ on: Binding<Bool>, keywords: String = "") -> SettingItem {
        SettingItem(id: id, title: title, detail: detail, keywords: keywords) {
            AnyView(
                Toggle(title, isOn: on)
                    .labelsHidden()
                    .tint(VS.accent)
                    .scaleEffect(0.85)
                    .fixedSize()
                    .agentToggle("settings." + id, title, isOn: on)
            )
        }
    }

    // MARK: Appearance

    private var appearanceGroups: [SettingGroup] {
        [SettingGroup(title: "Accent color", items: [
            SettingItem(id: "accent", title: "Accent color",
                        detail: "Buttons, selections and highlights. In your own themes any part can follow it.",
                        keywords: "colour wheel hex", wide: true) { AnyView(accentRow) }]),
         SettingGroup(title: "Color theme", items: [
            SettingItem(id: "theme", title: "Color theme",
                        detail: "The colors of the whole window. Press and hold one of your themes to edit or delete it.",
                        keywords: "dark background customize custom", wide: true) { AnyView(themeGrid) }]),
         SettingGroup(title: "Syntax colors", items: [
            SettingItem(id: "syntax", title: "Syntax colors",
                        detail: "The colors of the code in the editor and in the visualizer. Press and hold one of yours to edit or delete it.",
                        keywords: "theme highlight custom code", wide: true) { AnyView(syntaxGrid) }])]
    }

    private var accentRow: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 34, maximum: 34), spacing: 12)], alignment: .leading, spacing: 10) {
            ForEach(AccentPreset.all) { p in accentDot(p) }
            accentWheel
        }
    }

    private func accentDot(_ p: AccentPreset) -> some View {
        let sel = settings.accentHex == p.hex
        return Button { settings.accentHex = p.hex } label: {
            Circle().fill(Color(hex: p.hex))
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(Color.white, lineWidth: sel ? 2 : 0))
                .overlay { if sel { Codicon(.check, size: 14, color: Color.white) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(p.name)
        .agentControl("settings.accent:" + p.name, "Accent color " + p.name, role: "option", selected: sel) {
            settings.accentHex = p.hex
        }
    }

    // any other color: the color wheel at the end of the row
    private var accentWheel: some View {
        let other = !AccentPreset.all.contains { $0.hex == settings.accentHex }
        return ColorPicker("Custom color", selection: Binding<Color>(
            get: { Color(hex: settings.accentHex) },
            set: { settings.accentHex = $0.hexValue }), supportsOpacity: false)
            .labelsHidden()
            .frame(width: 34, height: 28)
            .overlay(Circle().stroke(Color.white, lineWidth: other ? 2 : 0).frame(width: 33, height: 33))
            .accessibilityLabel("Custom color")
            // the color wheel can't be turned by Claude: it types the hex code instead (type_text replace true)
            .agentField("settings.accentHex", "Custom accent color: a hex code like #3794FF (type with replace true)",
                        text: Binding(get: { Hex.string(settings.accentHex) },
                                      set: { if let v = Hex.parse($0) { settings.accentHex = v } }))
    }

    private let tiles = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    private var themeGrid: some View {
        LazyVGrid(columns: tiles, spacing: 12) {
            ForEach(AppBackground.builtIn) { b in themeTile(b) }
            ForEach(custom.workbench) { b in
                themeTile(b.resolved(settings.accentHex))
                    .vsContextMenu(agent: "settings.theme:" + b.name) {
                        [VSMenuItem.item("Edit") { themeEditor = .workbench(b) },
                         VSMenuItem.item("Delete", destructive: true) { custom.deleteWorkbench(b.id) }]
                    }
            }
            newTile(agentID: "settings.newTheme") { themeEditor = .workbench(nil) }
        }
    }

    private var syntaxGrid: some View {
        LazyVGrid(columns: tiles, spacing: 12) {
            ForEach(SyntaxTheme.builtIn) { t in syntaxTile(t) }
            ForEach(custom.syntax) { t in
                syntaxTile(t)
                    .vsContextMenu(agent: "settings.syntax:" + t.name) {
                        [VSMenuItem.item("Edit") { themeEditor = .syntax(t) },
                         VSMenuItem.item("Delete", destructive: true) { custom.deleteSyntax(t.id) }]
                    }
            }
            newTile(agentID: "settings.newSyntaxTheme") { themeEditor = .syntax(nil) }
        }
    }

    // the frame of a preview and its name, the same for the themes and the syntax colors
    private func tile<Preview: View>(_ name: String, selected: Bool, @ViewBuilder _ preview: () -> Preview) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return VStack(spacing: 6) {
            preview()
                .frame(maxWidth: .infinity)
                .frame(height: 84)
                .clipShape(shape)
                .overlay(shape.stroke(selected ? VS.accent : VS.widgetBorder, lineWidth: selected ? 2 : 1))
            HStack(spacing: 4) {
                if selected { Codicon(.check, size: 12, color: VS.accent) }
                Text(name).font(.system(size: 12)).foregroundStyle(selected ? VS.tabActiveFg : VS.descFg).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    // A tiny workbench: title bar, activity bar, side bar, editor and status bar in the theme's colors
    private func themeTile(_ b: AppBackground) -> some View {
        let sel = settings.backgroundID == b.id
        return Button { settings.backgroundID = b.id } label: {
            tile(b.name, selected: sel) { miniWorkbench(b) }
        }
        .buttonStyle(.plain)
        .agentControl("settings.theme:" + b.name, "Color theme " + b.name, role: "option", selected: sel) {
            settings.backgroundID = b.id
        }
    }

    private func miniWorkbench(_ b: AppBackground) -> some View {
        VStack(spacing: 0) {
            Color(hex: b.titleBar).frame(height: 10)
            Color(hex: b.border).frame(height: 1)
            HStack(spacing: 0) {
                Color(hex: b.activityBar).frame(width: 12)
                VStack(alignment: .leading, spacing: 5) {
                    miniLine(b.fg, 26)
                    miniLine(b.descFg, 20)
                    miniLine(b.descFg, 23)
                    Spacer(minLength: 0)
                }
                .padding(6)
                .frame(width: 40, alignment: .leading)
                .background(Color(hex: b.sideBar))
                Color(hex: b.border).frame(width: 1)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        Color(hex: b.tabActive).frame(width: 34)
                        Color(hex: b.tabsBar)
                    }
                    .frame(height: 10)
                    VStack(alignment: .leading, spacing: 5) {
                        miniLine(b.lineNumberActive, 44)
                        miniLine(b.selection, 32)
                        miniLine(b.lineNumber, 38)
                    }
                    .padding(6)
                    Spacer(minLength: 0)
                }
                .background(Color(hex: b.editor))
            }
            Color(hex: b.statusBar).frame(height: 7)
        }
    }

    private func miniLine(_ c: UInt32, _ w: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1).fill(Color(hex: c)).frame(width: w, height: 3)
    }

    private func syntaxTile(_ t: SyntaxTheme) -> some View {
        let sel = settings.syntaxThemeID == t.id
        return Button { settings.syntaxThemeID = t.id } label: {
            tile(t.name, selected: sel) {
                SyntaxPreview(theme: t, size: 11)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(VS.editor)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t.name)
        .agentControl("settings.syntax:" + t.name, "Syntax colors " + t.name, role: "option", selected: sel) {
            settings.syntaxThemeID = t.id
        }
    }

    // "Custom": opens the editor of a new theme (the last tile of the list)
    private func newTile(agentID: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(VS.descFg.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .overlay { Codicon(.add, size: 20, color: VS.descFg) }
                    .frame(maxWidth: .infinity)
                    .frame(height: 84)
                Text("Custom…").font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl(agentID, "Custom… (new theme: opens the theme editor)", action: action)
    }

    // MARK: Icons

    private var iconGroups: [SettingGroup] {
        let folders = $settings.fileIcons.folders
        let pack = SettingItem(id: "icons.pack", title: "File icons", detail: "For every type at once: it also replaces the icons chosen one by one. The pictures you added stay.",
                               keywords: "icon theme original classic default logo", wide: true) { AnyView(IconPackPicker()) }
        let folderSwitch = toggle("icons.folders", "Folder icons", "A folder next to the arrow, in the Explorer.", folders,
                                  keywords: "directory mac")
        let folderColor = SettingItem(id: "icons.folderColor", title: "Color of the folders",
                                      detail: "The first one follows the accent color of the theme.",
                                      keywords: "folder colour icon", wide: true) { AnyView(FolderColorRow()) }
        var out: [SettingGroup] = []
        out.append(SettingGroup(title: "All the files", items: [pack]))
        out.append(SettingGroup(title: "Folders", items: [folderSwitch, folderColor]))
        out.append(SettingGroup(title: "One type at a time", items: [iconSearchItem]))
        let general: Set<String> = ["icon", "icons", "file", "files"]
        let asked: [String] = words.filter { !general.contains($0) }
        let filter: [String] = iconSearch.lowercased().split(separator: " ").map(String.init)
        for c in FileIconCatalog.categories {
            let all = FileIconCatalog.types.filter { $0.category == c && $0.matches(filter) }
            if all.isEmpty { continue }
            // a search of the whole window shows only the types it names
            let named: [FileIconType] = all.filter { t in asked.contains { w in t.matches([w]) } }
            let shown: [FileIconType] = named.isEmpty ? all : named
            let names: [String] = all.map { $0.name + " " + $0.files }
            let grid = SettingItem(id: "icons." + c, title: "", keywords: "file icons " + names.joined(separator: " "), wide: true) {
                AnyView(FileIconGrid(types: shown) { t in iconType = t })
            }
            out.append(SettingGroup(title: c, items: [grid]))
        }
        return out
    }

    private var iconSearchItem: SettingItem {
        SettingItem(id: "icons.search", title: "Choose the icon of a type",
                    detail: "Tap a type to pick another icon or to use your own picture. A dot marks the ones you changed.",
                    keywords: "icon custom picture png upload import reset", wide: true) {
            AnyView(
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Codicon(.search, size: 14, color: VS.descFg)
                        TextField("", text: $iconSearch, prompt: Text("Python, .cpp, Dockerfile…").foregroundStyle(Color(hex: 0x989898)))
                            .font(.system(size: 13)).foregroundStyle(VS.fg)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .agentField("settings.icons.search", "Search a type of file", text: $iconSearch)
                        if !iconSearch.isEmpty {
                            ActionButton(icon: .close, help: "Clear", size: 18, iconSize: 12, agentID: "settings.icons.search.clear") { iconSearch = "" }
                        }
                    }
                    .padding(.horizontal, 6).frame(height: 28)
                    .background(VS.input, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(VS.inputBorder, lineWidth: 1))
                    SettingsButton(title: "Reset All…", id: "settings.icons.resetAll", label: "Reset all the file icons", secondary: true,
                                   enabled: iconsChanged) { askResetIcons() }
                }
            )
        }
    }

    private var iconsChanged: Bool {
        let p = settings.fileIcons
        return p.packStyle != .standard || !p.types.isEmpty || !p.images.isEmpty
    }

    private func askResetIcons() {
        AppQuestion.delete("Reset all the file icons?",
                           "Every type goes back to its default icon, and the pictures you added are deleted. The folder icons don't change.", button: "Reset") { FileIcons.resetAll() }
    }

    // MARK: Editor

    private var editorGroups: [SettingGroup] {
        [SettingGroup(title: "Text", items: [fontItem, previewItem]),
         SettingGroup(title: "Code", items: [
            toggle("autocompleteEnabled", "Autocomplete", "Suggests functions, list and string methods, keywords and the names in your file, with the description from the Cheat Sheet. Tab or Return accepts, ↑ ↓ choose, Esc closes.", $settings.autocompleteEnabled, keywords: "suggestions intellisense"),
            toggle("inlineProblems", "Problems at the end of the line", "Errors and warnings are written next to the code and the line is colored red or yellow. When it's off, you find them in PROBLEMS and in the status bar.", $settings.inlineProblems, keywords: "errors warnings error lens"),
            toggle("bracketColors", "Bracket pair colors", "( ) [ ] { } get a color for each nesting level; a bracket without its pair turns red.", $settings.bracketColors, keywords: "parentheses")]),
         SettingGroup(title: "Files", items: [
            explorerSortItem,
            toggle("undoDelete", "Undo after deleting", "When you delete a file or a folder, a notification with Undo appears in the bottom right corner. When it's off, File › Restore Last Deleted still brings it back.", $settings.undoDelete, keywords: "delete trash restore notification toast explorer"),
            undoTimeItem]),
         SettingGroup(title: "Clipboard", items: [
            toggle("clipboardHistory", "Keep what you copy", "An icon at the top right shows the texts copied in Idle Pro, and those pasted in the code from other apps. Tap one to copy it again. Keys and passwords are never kept. When it's off nothing new is kept.", $settings.clipboardHistory, keywords: "clipboard copy paste history clips"),
            clipLimitItem]),
         SettingGroup(title: "View", items: [
            toggle("minimap", "Minimap", "The whole file in small on the right side of the editor: touch or drag it to jump.", $settings.minimap),
            toggle("stickyScroll", "Sticky Scroll", "While you scroll, the lines that open the blocks you're inside (def, class, for, if…) stay pinned at the top. Tap one to jump to it.", $settings.stickyScroll),
            toggle("indentGuides", "Indent guides", "The vertical lines that show the indentation levels; the one of the block with the cursor is brighter.", $settings.indentGuides, keywords: "indentation")]),
         SettingGroup(title: "Tools", items: [
            toggle("vizEnabled", "Step-by-step visualizer", "Adds a Visualize button (⌥⌘V): the program runs once and you can move through every step, seeing variables, lists, dictionaries and objects drawn with arrows. It records up to \(PythonRunner.vizLimit) steps; big programs take a while.", $settings.vizEnabled, keywords: "python tutor visualize"),
            toggle("cheatEnabled", "Cheat Sheet", "Shows the Cheat Sheet button (⌥⌘C): a summary of the language of the open file, with examples. \(CheatLibrary.entries.count - 1) languages, searchable with ⌘F.", $settings.cheatEnabled, keywords: "help python languages")])]
    }

    private var fontItem: SettingItem {
        let r = SettingsStore.fontRange
        let size = settings.editorFontSize
        return SettingItem(id: "fontSize", title: "Text size",
                           detail: "Also with ⌘+ and ⌘− (⌘0 goes back to \(Int(SettingsStore.defaultFontSize)) pt). The terminal follows the editor.",
                           keywords: "font zoom") {
            AnyView(
                HStack(spacing: 4) {
                    ActionButton(icon: .remove, help: "Text size − (now \(Int(size)) pt)", enabled: size > r.lowerBound,
                                 agentID: "settings.fontSize.decrease") { settings.changeFont(-1) }
                    Text("\(Int(size)) pt").font(.system(size: 13).monospacedDigit()).foregroundStyle(VS.fg).frame(width: 44)
                    ActionButton(icon: .add, help: "Text size + (now \(Int(size)) pt)", enabled: size < r.upperBound,
                                 agentID: "settings.fontSize.increase") { settings.changeFont(1) }
                }
                .padding(.horizontal, 2).frame(height: 28)
                .background(VS.input, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(VS.inputBorder, lineWidth: 1))
            )
        }
    }

    private var clipLimitItem: SettingItem {
        let now = settings.clipboardItems
        return SettingItem(id: "clipboardItems", title: "How many texts to keep", keywords: "clipboard history number") {
            AnyView(
                VSMenuControl(id: "settings.clipboardItems", label: "How many copied texts to keep", value: "\(now)") {
                    Clips.limits.map { n in
                        VSMenuItem.item("\(n)", checked: n == now) { settings.clipboardItems = n; Clips.shared.limitChanged() }
                    }
                } content: {
                    VSMenuValue(text: "\(now)")
                }
                .disabled(!settings.clipboardHistory)
                .opacity(settings.clipboardHistory ? 1 : 0.45)
            )
        }
    }

    private var explorerSortItem: SettingItem {
        let now = settings.explorerSort
        return SettingItem(id: "explorerSort", title: "Order of the files in Explorer", keywords: "explorer sort order name date custom arrange files folders") {
            AnyView(
                VSMenuControl(id: "settings.explorerSort", label: "Order of the files in Explorer", value: now.title) {
                    ExplorerSort.allCases.map { s in VSMenuItem.item(s.title, checked: s == now) { settings.explorerSort = s } }
                } content: {
                    VSMenuValue(text: now.title)
                }
            )
        }
    }

    private var undoTimeItem: SettingItem {
        func name(_ s: Int) -> String { s == 0 ? "Until I close it" : "\(s) seconds" }
        let now = settings.undoSeconds
        return SettingItem(id: "undoSeconds", title: "How long Undo stays", keywords: "delete undo notification seconds time") {
            AnyView(
                VSMenuControl(id: "settings.undoSeconds", label: "How long the Undo of a deletion stays", value: name(now)) {
                    SettingsStore.undoTimes.map { s in VSMenuItem.item(name(s), checked: s == now) { settings.undoSeconds = s } }
                } content: {
                    VSMenuValue(text: name(now))
                }
                .disabled(!settings.undoDelete)
                .opacity(settings.undoDelete ? 1 : 0.45)
            )
        }
    }

    private var previewItem: SettingItem {
        SettingItem(id: "fontPreview", title: "", keywords: "", wide: true) {
            AnyView(
                SyntaxPreview(theme: SyntaxTheme.current, size: CGFloat(settings.editorFontSize))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(VS.editor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(VS.border, lineWidth: 1))
            )
        }
    }

    // MARK: Layout

    private var layoutGroups: [SettingGroup] {
        var out: [SettingGroup] = []
        if !layout.isEmpty {
            out.append(SettingGroup(title: "Parts of the window", items: layout.map(layoutItem)))
        }
        out.append(SettingGroup(title: "Position", items: positionItems))
        out.append(SettingGroup(title: "Density", items: [
            toggle("compactTabs", "Compact tabs", "Lower tabs over the code, like the compact ones of VS Code.", $settings.compactTabs, keywords: "density small height customize layout"),
            toggle("compactBars", "Compact lists and bars", "More rows in Explorer and in the other lists; a thinner activity bar, title bar and status bar.", $settings.compactBars, keywords: "density small height rows explorer customize layout")]))
        out.append(SettingGroup(title: "Style and panels", items: [
            toggle("modernLayout", "Modern UI (rounded cards)", "Like VS Code 2026: side bar, editor and panel are separate cards with rounded corners and a small gap. Turn it off for the classic layout, where the parts touch each other.", $settings.modernLayout),
            toggle("hideTerminalWhileTyping", "Hide terminal when writing code", "The terminal disappears while the keyboard is on the editor and comes back when you stop typing or press Run. It only comes back if it was open before.", $settings.hideTerminalWhileTyping, keywords: "panel")]))
        return out
    }

    private var positionItems: [SettingItem] {
        let panel = settings.panelPosition
        let align = settings.panelAlignment
        return [
            choice("sideBarPosition", "Side bar", "The chats go to the other side.", settings.sideBarRight ? "Right" : "Left",
                   keywords: "explorer activity bar left right customize layout") {
                [VSMenuItem.item("Left", checked: !settings.sideBarRight) { settings.sideBarRight = false },
                 VSMenuItem.item("Right", checked: settings.sideBarRight) { settings.sideBarRight = true }]
            },
            choice("panelPosition", "Panel", "On the left or on the right it needs room next to the code: without it, it stays at the bottom.", panel.title,
                   keywords: "terminal bottom left right top customize layout") {
                PanelPosition.allCases.map { p in VSMenuItem.item(p.title, checked: p == panel) { settings.panelPosition = p } }
            },
            choice("panelAlignment", "Panel alignment", "For the panel at the bottom or at the top. Center: as wide as the code. Justify: under both side bars.", align.title,
                   keywords: "terminal center justify left right customize layout") {
                PanelAlignment.allCases.map { a in VSMenuItem.item(a.title, checked: a == align) { settings.panelAlignment = a } }
            },
            choice("quickInputPosition", "Command Palette and lists", "", settings.quickInputCenter ? "Center" : "Top",
                   keywords: "quick input open top center customize layout") {
                [VSMenuItem.item("Top", checked: !settings.quickInputCenter) { settings.quickInputCenter = false },
                 VSMenuItem.item("Center", checked: settings.quickInputCenter) { settings.quickInputCenter = true }]
            },
            toggle("centeredLayout", "Centered Layout", "The code in the center, with margins you can drag. Only with a single editor group: a split editor takes all the room.", $settings.centeredLayout, keywords: "zen margins center customize layout")
        ]
    }

    private func choice(_ id: String, _ title: String, _ detail: String, _ value: String, keywords: String,
                        items: @escaping () -> [VSMenuItem]) -> SettingItem {
        SettingItem(id: id, title: title, detail: detail, keywords: keywords) {
            AnyView(
                VSMenuControl(id: "settings." + id, label: title, value: value, items: items) {
                    VSMenuValue(text: value)
                }
            )
        }
    }

    private func layoutItem(_ l: SettingsLayoutRow) -> SettingItem {
        let on = Binding<Bool>(get: { l.on }, set: { _ in l.action() })
        return SettingItem(id: "layout." + l.id, title: l.title, keywords: "customize layout show hide") {
            AnyView(
                HStack(spacing: 10) {
                    if !l.keys.isEmpty { Text(l.keys).font(.system(size: 12)).foregroundStyle(VS.descFg) }
                    Codicon(l.icon, size: 16, color: l.on ? VS.fg : VS.descFg)
                    Toggle(l.title, isOn: on)
                        .labelsHidden()
                        .tint(VS.accent)
                        .scaleEffect(0.85)
                        .fixedSize()
                        .agentToggle("settings.layout." + l.id, l.title, isOn: on)
                }
            )
        }
    }

    // MARK: AI

    private var aiGroups: [SettingGroup] {
        [SettingGroup(title: "AI app", items: [
            SettingItem(id: "ai.app", title: "", keywords: "claude chatgpt gemini connector mcp bridge address cloudflare connect",
                        wide: true) { AnyView(ConnectorView(inSettings: true)) }]),
         SettingGroup(title: "At work", items: [
            SettingItem(id: "ai.access", title: "What the AI can do", detail: "For the AI apps and for the chats in Agent mode. Only you can change it.",
                        keywords: "access permission read only full", wide: true) { AnyView(AgentAccessPicker()) },
            SettingItem(id: "ai.cursor", title: "Pointer of the AI", keywords: "cursor claude off default full", wide: true) {
                AnyView(AICursorPicker()) }]),
         SettingGroup(title: "Chats: API keys and models", items: ChatLibrary.agents.map { a in
            SettingItem(id: "ai.key." + a.rawValue, title: "", keywords: a.name + " api key model chat", wide: true) {
                AnyView(ChatKeyRow(agent: a)) }
         }),
         SettingGroup(title: "Code suggestions", items: [
            toggle("inlineSuggest", "Suggest code while you type", "When you stop for a moment at the end of a line, a local model writes the rest of the line or of the block in gray. Tab or a tap accepts it; Esc, or typing something else, sends it away. It works offline and nothing leaves the iPad.\nHow quick and how good it is depends on the model and on the processor: on an iPad with an M chip it is much faster, on an older one it can take a second or more. While it is on, a model stays in memory and uses more battery.", $settings.inlineSuggest, keywords: "completion autocomplete copilot ghost text inline suggestions local model ai tab"),
            inlineModelItem]),
         SettingGroup(title: "Local models", items: [
            SettingItem(id: "ai.localModels", title: "", keywords: "local model hugging face llama qwen minicpm offline download memory",
                        wide: true) { AnyView(LocalModelsSection()) }])]
    }

    private var inlineModelItem: SettingItem {
        let models = LocalModels.shared
        let mine = LocalModel.all.filter { models.here.contains($0.id) }
        let used = models.modelForSuggestions
        var detail = "Download a local model below to use the suggestions."
        if let m = used {
            detail = settings.inlineModel.isEmpty ? "Automatic takes the model that is already open: now \(m.name)." : "\(m.name) opens by itself when you type."
            if let t = models.suggestTime(m) { detail += " On this iPad its suggestions arrive in about " + String(format: "%.1f seconds.", t) }
        }
        let name = mine.first { $0.id == settings.inlineModel }?.name ?? "Automatic"
        return SettingItem(id: "inlineModel", title: "Model of the suggestions", detail: detail, keywords: "code suggestions local model") {
            AnyView(
                VSMenuControl(id: "settings.inlineModel", label: "Model of the code suggestions", value: name) {
                    [VSMenuItem.item("Automatic", checked: settings.inlineModel.isEmpty) { settings.inlineModel = "" }]
                        + mine.map { m in VSMenuItem.item(m.name, checked: settings.inlineModel == m.id) { settings.inlineModel = m.id } }
                } content: {
                    VSMenuValue(text: name)
                }
            )
        }
    }

    // MARK: Languages

    private var languageGroups: [SettingGroup] {
        [SettingGroup(title: "Python", items: [
            SettingItem(id: "python", title: "Versions", detail: "Each version is stored on the iPad, so you can use it offline.",
                        keywords: "python pyodide interpreter download", wide: true) { AnyView(versionsList) }]),
         SettingGroup(title: "Python libraries", items: [
            SettingItem(id: "libraries", title: "Included libraries", keywords: "numpy pandas matplotlib package download", wide: true) {
                AnyView(librariesList) },
            SettingItem(id: "pypi", title: "Install from PyPI",
                        detail: "Any pure-Python library from pypi.org (for example fastf1). It is downloaded together with its dependencies, saved on the iPad and works offline afterwards.",
                        keywords: "pip package install", wide: true) { AnyView(pypiList) }]),
         SettingGroup(title: "C / C++", items: [
            SettingItem(id: "cpp", title: "", keywords: "c c++ cpp clang gcc compiler flags", wide: true) { AnyView(CppSettingsSection()) }]),
         SettingGroup(title: "Other languages", items: [
            SettingItem(id: "languages", title: "", keywords: Languages.all.map(\.name).joined(separator: " ") + " interpreter download runtime",
                        wide: true) { AnyView(LanguagesList()) }])]
    }

    private func smallText(_ t: String, color: Color? = nil) -> some View {
        Text(t).font(.system(size: 12)).foregroundStyle(color ?? VS.descFg).fixedSize(horizontal: false, vertical: true)
    }

    private var versionsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(PythonStore.catalog) { v in versionRow(v) }
            if let m = store.message { smallText(m, color: Color(hex: 0xF48771)) }
        }
    }

    private func versionRow(_ v: PyVersion) -> some View {
        let installed = store.isInstalled(v)
        let size = installed ? PythonStore.fmt(store.bytes(in: store.dir(v))) : "Not downloaded"
        return HStack(spacing: 8) {
            Codicon(.python, size: 16, color: installed ? VS.fg : VS.descFg)
            nameAndState("\(v.title)  ·  Pyodide \(v.id)", "\(size) · \(v.note)")
            Spacer(minLength: 6)
            versionButtons(v, installed: installed)
        }
    }

    private func nameAndState(_ name: String, _ state: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.system(size: 13)).foregroundStyle(VS.fg)
            Text(state).font(.system(size: 12)).foregroundStyle(VS.descFg)
        }
    }

    @ViewBuilder private func versionButtons(_ v: PyVersion, installed: Bool) -> some View {
        if store.busy.contains("v:" + v.id) {
            ProgressView().controlSize(.small)
        } else if v.id == settings.pythonVersion {
            Text("In use").font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.accent)
                .padding(.horizontal, 10).frame(height: 24)
                .background(VS.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            if !installed { downloadButton(v) }
        } else if installed {
            SettingsButton(title: "Use", id: "settings.python:\(v.id)/use", label: "Use " + v.title) { settings.pythonVersion = v.id }
            SettingsButton(title: "Delete", id: "settings.python:\(v.id)/delete", label: "Delete " + v.title, secondary: true) {
                AppQuestion.delete("Delete \(v.title) from the iPad?",
                           "Its libraries are deleted too. You can download it again later.", button: "Delete") { store.deleteVersion(v) }
            }
        } else {
            downloadButton(v)
        }
    }

    private func downloadButton(_ v: PyVersion) -> some View {
        SettingsButton(title: "Download", id: "settings.python:\(v.id)/download", label: "Download " + v.title) { store.downloadVersion(v) }
    }

    private func inputBox<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 8).frame(height: 30)
            .background(VS.input, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(VS.inputBorder, lineWidth: 1))
    }

    private var librariesList: some View {
        let v = store.active
        let pk = store.packages(for: v)
        let d = store.dir(v)
        return VStack(alignment: .leading, spacing: 10) {
            if pk.isEmpty {
                smallText("Download \(v.title) above first (internet needed once): its library list appears here.")
            } else {
                smallText("For \(v.title) · \(PythonStore.fmt(store.bytes(in: d, skipCore: true))) of libraries on this iPad")
                inputBox {
                    Codicon(.search, size: 14, color: VS.descFg)
                    TextField("", text: $query, prompt: Text("Search all libraries…").foregroundStyle(Color(hex: 0x989898)))
                        .font(.system(size: 13)).foregroundStyle(VS.fg)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .agentField("settings.librarySearch", "Search all libraries", text: $query)
                    if !query.isEmpty {
                        ActionButton(icon: .close, help: "Clear the library search", size: 18, iconSize: 12,
                                     agentID: "settings.librarySearch.clear") { query = "" }
                    }
                }
                let names = libraryNames(pk)
                if names.isEmpty { smallText("No library found.") }
                ForEach(names, id: \.self) { n in packageRow(n, pk, d) }
                smallText("A downloaded library works offline: just import it in your code. Plots from matplotlib (plt.show()) open in a window.")
            }
        }
    }

    private func libraryNames(_ pk: [String: PyPackage]) -> [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return PythonStore.popular.filter { pk[$0] != nil } }
        return Array(pk.keys.filter { $0.lowercased().contains(q) }.sorted().prefix(40))
    }

    private func packageRow(_ name: String, _ pk: [String: PyPackage], _ d: URL) -> some View {
        let p = pk[name]
        let done = store.isDownloaded(name, pk, d)
        let state = done ? "Downloaded · \(PythonStore.fmt(store.closureBytes(name, pk, d)))" : "Not downloaded · \(p?.version ?? "")"
        return HStack(spacing: 10) {
            nameAndState(p?.name ?? name, state)
            Spacer(minLength: 6)
            if store.busy.contains("p:" + name) {
                ProgressView().controlSize(.small)
            } else if done {
                SettingsButton(title: "Delete", id: "settings.library:\(name)/delete", label: "Delete " + name,
                               secondary: true, sensitive: true) { store.deletePackage(name) }
            } else {
                SettingsButton(title: "Download", id: "settings.library:\(name)/download", label: "Download " + name) {
                    store.downloadPackage(name)
                }
            }
        }
    }

    private var pypiList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                inputBox {
                    Codicon(.package, size: 14, color: VS.descFg)
                    TextField("", text: $pipName, prompt: Text("Library name, e.g. fastf1").foregroundStyle(Color(hex: 0x989898)))
                        .font(.system(size: 13)).foregroundStyle(VS.fg)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { installPip() }
                        .agentField("settings.pipName", "Library name to install from PyPI", text: $pipName,
                                    submit: { installPip() })
                }
                SettingsButton(title: "Install", id: "settings.pipInstall", enabled: store.pipBusy == nil) { installPip() }
            }
            if let b = store.pipBusy {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    smallText("Installing \(b)… it can take a few minutes, because it also downloads its dependencies.")
                }
            }
            if let m = store.pipMessage { smallText(m, color: Color(hex: 0xF48771)) }
            ForEach(store.pip) { e in pipRow(e) }
            smallText("Libraries that need compiled code (C or Rust) can't be installed this way. Their dependencies that Python already includes, like numpy or pandas, are downloaded as well.")
        }
    }

    private func pipRow(_ e: PipEntry) -> some View {
        let version = e.version.isEmpty ? "" : "\(e.version) · "
        return HStack(spacing: 10) {
            nameAndState(e.name, "\(version)\(PythonStore.fmt(store.pipBytes(e))) · \(store.pipFileCount(e)) files")
            Spacer(minLength: 6)
            SettingsButton(title: "Delete", id: "settings.pip:\(e.name)/delete", label: "Delete " + e.name,
                           secondary: true, sensitive: true) {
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

    // MARK: Browser

    private var browserGroups: [SettingGroup] {
        [SettingGroup(title: "Search", items: [
            SettingItem(id: "browser.engine", title: "", keywords: "search engine google duckduckgo bing", wide: true) {
                AnyView(BrowserEnginePicker()) }]),
         SettingGroup(title: "Privacy", items: [
            SettingItem(id: "browser.history", title: "History", detail: "The pages you visited, used for the suggestions of the address bar.",
                        keywords: "clear privacy") {
                AnyView(SettingsButton(title: "Clear History", id: "settings.browser.clearHistory", secondary: true) {
                    AppQuestion.delete("Clear the history of the browser?",
                           "Favorites stay. This can't be undone.", button: "Clear") { BrowserStore.shared.clearHistory() }
                }) },
            SettingItem(id: "browser.data", title: "Cookies and website data", detail: "You will be signed out of the websites.",
                        keywords: "clear privacy cache") {
                AnyView(SettingsButton(title: "Clear Data", id: "settings.browser.clearData", secondary: true) { askToFree(.browser) }) }])]
    }

    // MARK: Storage (StorageView.swift)

    private var backupItems: [SettingItem] {
        var list = [
            SettingItem(id: "backup.save", title: "Save a backup",
                        detail: "One file with your settings, themes, icons, profiles, shortcuts and extensions. Passwords, tokens, API keys, chats and your files aren't in it.",
                        keywords: "backup copy export save settings profiles") {
                AnyView(SettingsButton(title: "Save…", id: "settings.backup.save", label: "Save a backup") { Backup.save() })
            },
            SettingItem(id: "backup.restore", title: "Restore a backup", detail: "You choose the file, then what to take from it.",
                        keywords: "backup import restore open settings") {
                AnyView(SettingsButton(title: "Open…", id: "settings.backup.restore", label: "Restore a backup", secondary: true) { Backup.choose() })
            }]
        if Backup.canUndo {
            list.append(SettingItem(id: "backup.undo", title: "Undo Last Restore", detail: "Back to how it was before.", keywords: "backup undo restore") {
                AnyView(SettingsButton(title: "Undo…", id: "settings.backup.undo", label: "Undo the last restore", secondary: true) { Backup.undo() })
            })
        }
        return list
    }

    private var storageGroups: [SettingGroup] {
        [SettingGroup(title: "Backup", items: backupItems),
         SettingGroup(title: "Space on this iPad", items: [
            SettingItem(id: "storage.total", title: "", keywords: "space used size free", wide: true) { AnyView(StorageBar()) }]),
         SettingGroup(title: "What takes room", items: StorageKind.allCases.map { k in
            SettingItem(id: "storage." + k.rawValue, title: "", keywords: k.title + " " + k.detail + " storage space delete free", wide: true) {
                AnyView(StorageRow(kind: k) { askToFree($0) }) }
         })]
    }

    private func askToFree(_ k: StorageKind) {
        AppQuestion.delete(k.question,
                           k.warning, button: k.button ?? "Clear") {
            StorageModel.shared.clear(k, deleteChats: onDeleteChats)
        }
    }

    // MARK: About

    private var aboutGroups: [SettingGroup] {
        let app = SettingItem(id: "about", title: "Version \(AppInfo.version)",
                              detail: AppInfo.build + "\nDeveloped by \(AppInfo.author)", keywords: "about build version credits") {
            AnyView(SettingsButton(title: "About Idle Pro", id: "settings.about-idle-pro") { AboutPresenter.shared.shown = true })
        }
        let guide = SettingItem(id: "about.howto", title: "How to Use", detail: "The guide, with the languages that run on the iPad.", keywords: "help guide languages") {
            AnyView(SettingsButton(title: "Open", id: "settings.openHowTo", label: "Open How to Use", secondary: true) {
                onClose()
                HowToPresenter.shared.shown = true
            })
        }
        var out = [SettingGroup(title: "Idle Pro", items: [app, guide])]
        if let open = onOpen {
            let keys = SettingItem(id: "about.keys", title: "Keyboard Shortcuts",
                                   detail: "See and change the shortcut of every command.", keywords: "keybindings") {
                AnyView(SettingsButton(title: "Open", id: "settings.openKeybindings", label: "Open Keyboard Shortcuts",
                                       secondary: true) { open(.keybindings) })
            }
            let json = SettingItem(id: "about.json", title: "settings.json", detail: "All the settings as text.", keywords: "json file") {
                AnyView(SettingsButton(title: "Open", id: "settings.openJSON", label: "Open settings.json",
                                       secondary: true) { open(.settingsJSON) })
            }
            out.append(SettingGroup(title: "More settings", items: [keys, json]))
        }
        return out
    }
}

// A few lines of code in the colors of a theme
struct SyntaxPreview: View {
    let theme: SyntaxTheme
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            line([("def ", theme.keyword), ("area", theme.function), ("(r):", theme.text)])
            line([("  return ", theme.keyword), ("3.14", theme.number), (" * r", theme.text)])
            line([("print", theme.builtin), ("(", theme.text), ("\"Area\"", theme.string), (", ", theme.text),
                  ("True", theme.constant), (")", theme.text)])
            line([("# done", theme.comment)])
        }
        .font(.system(size: size, design: .monospaced))
        .lineLimit(1)
    }

    // one AttributedString with a color per piece
    private func line(_ parts: [(String, UInt32)]) -> Text {
        var a = AttributedString()
        for p in parts {
            var piece = AttributedString(p.0)
            piece.foregroundColor = Color(hex: p.1)
            a.append(piece)
        }
        return Text(a)
    }
}

// Settings › AI: the key and the model of the chats with one AI (the same of the setup page of the chat)
struct ChatKeyRow: View {
    let agent: AIAgent
    @ObservedObject private var library = ChatLibrary.shared
    @State private var keyField = ""

    private var ready: Bool { library.isReady(agent) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AIAgentMark(agent: agent, size: 18)
                Text(agent.name).font(.system(size: 13)).foregroundStyle(VS.fg)
                Spacer(minLength: 8)
                Text(status).font(.system(size: 12)).foregroundStyle(ready ? Color(hex: 0x89D185) : VS.descFg)
                if ready && agent != .localAI { modelMenu }
            }
            if agent != .localAI { keyRow }
            if let e = library.modelsError[agent] {
                Text(e).font(.system(size: 11)).foregroundStyle(Color(hex: 0xF48771)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var status: String {
        if agent == .localAI { return library.state(agent) }
        return ready ? "Key saved" : "No key"
    }

    private var modelMenu: some View {
        VSMenuControl(id: "settings.model:" + agent.rawValue, label: "Model of the new chats with " + agent.name,
                      value: library.modelName(library.defaultModel(agent), agent)) {
            library.models(agent).map { m in
                VSMenuItem.item(m.name, checked: library.defaultModel(agent) == m.id) { library.setDefaultModel(m.id, agent) }
            }
        } content: {
            VSMenuValue(text: library.modelName(library.defaultModel(agent), agent))
        }
    }

    private var keyRow: some View {
        HStack(spacing: 8) {
            // agent: skip the key is typed only by the user
            SecureField("", text: $keyField, prompt: Text(ready ? "•••••••• (saved)" : agent.keyPrompt).foregroundStyle(Color(hex: 0x989898)))
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit(save)
                .padding(.horizontal, 8).frame(height: 28)
                .background(VS.input, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(VS.inputBorder, lineWidth: 1))
            SettingsButton(title: "Save Key", id: "settings.key:\(agent.rawValue)/save", label: "Save the key of " + agent.name,
                           enabled: !keyField.trimmingCharacters(in: .whitespaces).isEmpty, action: save)
            if ready {
                SettingsButton(title: "Remove Key", id: "settings.key:\(agent.rawValue)/remove", label: "Remove the key of " + agent.name,
                               secondary: true, sensitive: true) { library.setKey("", for: agent) }
            }
        }
    }

    private func save() {
        guard !keyField.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        library.setKey(keyField, for: agent)
        keyField = ""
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
                        .copyMenu { AppInfo.build }
                    Text("Developed by \(AppInfo.author)").font(.callout.weight(.semibold)).foregroundStyle(Color.white)
                    Text(AppInfo.year).font(.callout).foregroundStyle(.secondary)
                    Text("Icons: Codicons © Microsoft, CC BY 4.0 · Files: Material Icon Theme © Material Extensions and Devicon © konpa (MIT)")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(.top, 6)
                    Text("DevTools: chii and chobitsu © liriliri (MIT), Chrome DevTools frontend © The Chromium Authors (BSD) · Markdown: marked © Christopher Jeffrey (MIT) · Local models: llama.cpp © The ggml authors (MIT) · MarkItDown © Microsoft (MIT), with pdfminer.six and pdfplumber (MIT), mammoth (BSD 2-Clause), python-pptx, openpyxl, markdownify and Beautiful Soup (MIT), xlrd and olefile (BSD)")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Text("C/C++: clang and lld (LLVM, Apache 2.0 with LLVM exceptions) via YoWASP, wasi-libc and libc++ of wasi-sdk · TypeScript \(TSHost.version) © Microsoft (Apache 2.0) · Lua © Lua.org, PUC-Rio (MIT) · Ruby © Yukihiro Matsumoto and others (BSD 2-Clause), ruby.wasm (MIT) · Java: javac of OpenJDK (GPL 2 with the Classpath Exception) and TeaVM © Alexey Andreev (Apache 2.0), as packaged by LiveCodes · Go © The Go Authors (BSD 3-Clause), as packaged by WASM-OJ · C#: .NET and Roslyn © .NET Foundation and contributors (MIT), as packaged by LiveCodes · PHP: this product includes PHP software, freely available from http://www.php.net/software/ (PHP License 3.01), with SQLite (public domain), PCRE2 (BSD), timelib (MIT), Lexbor (Apache 2.0) and uriparser (BSD) · Perl © Larry Wall and others (Artistic License), built with parts of zeroperl © United States Writing Corporation (MIT) · R © The R Foundation and others (GPL 2 and 3), as packaged by webR © George Stagg and Posit (GPL 3; source at github.com/r-wasm/webr), with Noto fonts © Google (SIL OFL) · Zig © Zig contributors (MIT) with LLVM (Apache 2.0 with LLVM exceptions), as packaged by Homescoop")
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
            VSMenuControl(id: "settings.searchEngine", label: "Search engine of the browser", value: store.searchEngine.rawValue) {
                SearchEngine.allCases.map { e in
                    VSMenuItem.item(e.rawValue, checked: store.searchEngine == e) { store.searchEngine = e }
                }
            } content: {
                VSMenuValue(text: store.searchEngine.rawValue)
            }
        }
    }
}
