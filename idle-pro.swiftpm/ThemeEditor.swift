import SwiftUI

// MARK: - Custom themes (Settings › Color theme / Syntax colors › Custom)
// A theme is made by tapping the parts of an empty workbench (or the words of a piece of code)
// and giving each one a color. The themes are kept on the iPad and listed after the built-in ones.

final class CustomThemes: ObservableObject {
    static let shared = CustomThemes()

    @Published private(set) var workbench: [AppBackground] = []
    @Published private(set) var syntax: [SyntaxTheme] = []

    private let workbenchKey = "custom.workbench.v1"
    private let syntaxKey = "custom.syntax.v1"

    private init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: workbenchKey),
           let list = try? JSONDecoder().decode([AppBackground].self, from: data) { workbench = list }
        if let data = d.data(forKey: syntaxKey),
           let list = try? JSONDecoder().decode([SyntaxTheme].self, from: data) { syntax = list }
    }

    private func persist() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(workbench) { d.set(data, forKey: workbenchKey) }
        if let data = try? JSONEncoder().encode(syntax) { d.set(data, forKey: syntaxKey) }
    }

    // Saves (new or edited) and puts it in use
    func save(_ t: AppBackground) {
        if let i = workbench.firstIndex(where: { $0.id == t.id }) { workbench[i] = t } else { workbench.append(t) }
        persist()
        let s = SettingsStore.shared
        if s.backgroundID == t.id { s.reloadTheme() } else { s.backgroundID = t.id }
    }

    func save(_ t: SyntaxTheme) {
        if let i = syntax.firstIndex(where: { $0.id == t.id }) { syntax[i] = t } else { syntax.append(t) }
        persist()
        SettingsStore.shared.syntaxThemeID = t.id        // set again even if it's the same: the editor colors the code again
    }

    func deleteWorkbench(_ id: String) {
        workbench.removeAll { $0.id == id }
        persist()
        if SettingsStore.shared.backgroundID == id { SettingsStore.shared.backgroundID = AppBackground.builtIn[0].id }
    }

    func deleteSyntax(_ id: String) {
        syntax.removeAll { $0.id == id }
        persist()
        if SettingsStore.shared.syntaxThemeID == id { SettingsStore.shared.syntaxThemeID = SyntaxTheme.builtIn[0].id }
    }

    func nextName(_ base: String, _ taken: [String]) -> String {
        var n = 1
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}

// MARK: - Colors as 0xRRGGBB

enum Hex {
    static func rgb(_ c: UInt32) -> (Double, Double, Double) {
        (Double((c >> 16) & 0xFF) / 255, Double((c >> 8) & 0xFF) / 255, Double(c & 0xFF) / 255)
    }

    static func make(_ r: Double, _ g: Double, _ b: Double) -> UInt32 {
        func ch(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return (ch(r) << 16) | (ch(g) << 8) | ch(b)
    }

    // a → b by t (0…1)
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        let x = rgb(a), y = rgb(b)
        return make(x.0 + (y.0 - x.0) * t, x.1 + (y.1 - x.1) * t, x.2 + (y.2 - x.2) * t)
    }

    static func luminance(_ c: UInt32) -> Double {
        let (r, g, b) = rgb(c)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    // the text color that reads well on a background
    static func on(_ bg: UInt32) -> UInt32 { luminance(bg) > 0.55 ? 0x1F1F1F : 0xFFFFFF }

    static func string(_ c: UInt32) -> String { String(format: "#%06X", c) }

    static func parse(_ s: String) -> UInt32? {
        var t = s.trimmingCharacters(in: .whitespaces).uppercased()
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        return v
    }
}

// MARK: - The parts of the workbench a custom theme colors

enum ThemeRegion: String, CaseIterable, Identifiable {
    case titleBar, activityBar, sideBar, tabsBar, tabActive, editor, lineNumbers, currentLine,
         selection, panel, statusBar, menus, borders, text

    var id: String { rawValue }

    var title: String {
        switch self {
        case .titleBar: return "Title Bar (menus)"
        case .activityBar: return "Activity Bar"
        case .sideBar: return "Side Bar (Explorer)"
        case .tabsBar: return "Tabs Bar"
        case .tabActive: return "Active Tab"
        case .editor: return "Editor"
        case .lineNumbers: return "Line Numbers"
        case .currentLine: return "Current Line"
        case .selection: return "Selection"
        case .panel: return "Panel (Terminal)"
        case .statusBar: return "Status Bar"
        case .menus: return "Menus & Popups"
        case .borders: return "Borders"
        case .text: return "Text"
        }
    }

    var icon: CI {
        switch self {
        case .titleBar: return .menu
        case .activityBar: return .files
        case .sideBar: return .layoutSidebarLeft
        case .tabsBar, .tabActive: return .file
        case .editor: return .code
        case .lineNumbers: return .listFlat
        case .currentLine: return .arrowRight
        case .selection: return .textSize
        case .panel: return .terminal
        case .statusBar: return .layoutStatusbar
        case .menus: return .listTree
        case .borders: return .layout
        case .text: return .caseSensitive
        }
    }

    func value(_ b: AppBackground) -> UInt32 {
        switch self {
        case .titleBar: return b.titleBar
        case .activityBar: return b.activityBar
        case .sideBar: return b.sideBar
        case .tabsBar: return b.tabsBar
        case .tabActive: return b.tabActive
        case .editor: return b.editor
        case .lineNumbers: return b.lineNumber
        case .currentLine: return b.lineHighlight
        case .selection: return b.selection
        case .panel: return b.panel
        case .statusBar: return b.statusBar
        case .menus: return b.widget
        case .borders: return b.border
        case .text: return b.fg
        }
    }
}

extension ThemeRegion {
    // the color of a part that follows the accent: softer where text is read over it
    func linkedColor(_ accent: UInt32, editor: UInt32) -> UInt32 {
        switch self {
        case .selection: return Hex.mix(editor, accent, 0.45)
        case .currentLine: return Hex.mix(editor, accent, 0.35)
        default: return accent
        }
    }
}

extension AppBackground {
    func isLinked(_ r: ThemeRegion) -> Bool { linked?.contains(r.rawValue) == true }

    // "VS Code Blue" means the accent of the theme itself (as in VS.accent)
    func effectiveAccent(_ hex: UInt32) -> UInt32 { hex == 0x0078D4 ? accent : hex }

    // the theme as it is drawn: the parts that follow the accent take its color
    func resolved(_ accentHex: UInt32) -> AppBackground {
        guard let l = linked, !l.isEmpty else { return self }
        let a = effectiveAccent(accentHex)
        var c: [ThemeRegion: UInt32] = [:]
        for r in ThemeRegion.allCases { c[r] = r.value(self) }
        let ed = isLinked(.editor) ? a : editor
        for r in ThemeRegion.allCases where isLinked(r) { c[r] = r.linkedColor(a, editor: ed) }
        var t = AppBackground.custom(id: id, name: name, c, accent: accent)
        t.syntax = syntax
        t.linked = l
        return t
    }

    // A whole theme from the colors chosen: the other ones (text on the bars, hover, inputs…) follow them
    static func custom(id: String, name: String, _ c: [ThemeRegion: UInt32], accent: UInt32) -> AppBackground {
        func v(_ r: ThemeRegion) -> UInt32 { c[r] ?? 0x1F1F1F }
        let tb = v(.titleBar), ab = v(.activityBar), sb = v(.sideBar), tabs = v(.tabsBar), ta = v(.tabActive)
        let ed = v(.editor), ln = v(.lineNumbers), pn = v(.panel), st = v(.statusBar), mn = v(.menus)
        let br = v(.borders), fg = v(.text)
        return AppBackground(
            id: id, name: name,
            titleBar: tb, titleFg: Hex.mix(Hex.on(tb), tb, 0.2),
            activityBar: ab, activityFg: Hex.mix(Hex.on(ab), ab, 0.1), activityInactive: Hex.mix(Hex.on(ab), ab, 0.45),
            sideBar: sb, border: br, fg: fg, descFg: Hex.mix(fg, sb, 0.35),
            editor: ed, tabsBar: tabs, tabActive: ta, tabInactive: tabs,
            tabActiveFg: Hex.on(ta), tabInactiveFg: Hex.mix(Hex.on(tabs), tabs, 0.4),
            lineNumber: ln, lineNumberActive: Hex.mix(ln, Hex.on(ed), 0.7),
            lineHighlight: v(.currentLine), selection: v(.selection),
            panel: pn, statusBar: st, statusFg: Hex.on(st), statusDebug: 0xCC6633,
            input: Hex.mix(sb, Hex.on(sb), 0.06), inputBorder: Hex.mix(br, Hex.on(sb), 0.15),
            widget: mn, widgetBorder: Hex.mix(mn, Hex.on(mn), 0.12),
            listHover: Hex.mix(sb, Hex.on(sb), 0.05), listInactiveSel: Hex.mix(sb, Hex.on(sb), 0.1),
            listActiveSel: Hex.mix(accent, sb, 0.55), accent: accent, syntax: nil)
    }
}

// What the editor window is opened for
enum ThemeEditorTarget: Identifiable {
    case workbench(AppBackground?)       // nil = new
    case syntax(SyntaxTheme?)

    var id: String {
        switch self {
        case .workbench(let b): return "w." + (b?.id ?? "new")
        case .syntax(let s): return "s." + (s?.id ?? "new")
        }
    }
}

// MARK: - The window (same look as the other windows of the app)

// A theme to start from, in the list on the left
struct PresetItem: Identifiable {
    let id: String
    let name: String
    let swatch: [UInt32]
}

struct ThemeEditorWindow<Canvas: View, Inspector: View>: View {
    let title: String
    @Binding var name: String
    let presets: [PresetItem]
    let preset: String?
    let onPreset: (String) -> Void
    let onCancel: () -> Void
    let onDone: () -> Void
    @ViewBuilder let canvas: () -> Canvas
    @ViewBuilder let inspector: () -> Inspector

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.5).ignoresSafeArea()
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Codicon(.symbolColor, size: 16, color: VS.accent)
                        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
                        TextField("", text: $name, prompt: Text("Name").foregroundStyle(Color(hex: 0x989898)))
                            .agentField("themeEditor.name", "Name of the theme", text: $name)
                            .font(.system(size: 13)).foregroundStyle(VS.fg)
                            .padding(.horizontal, 6).frame(width: 220, height: 24)
                            .background(VS.input)
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                        Spacer(minLength: 8)
                        VSButton(title: "Cancel", secondary: true, action: onCancel)
                        VSButton(title: "Done", enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty, action: onDone)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(VS.tabsBar)
                    VS.border.frame(height: 1)
                    HStack(spacing: 0) {
                        presetList
                            .frame(width: 210)
                            .background(VS.sideBar)
                        VS.border.frame(width: 1)
                        canvas()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(16)
                        VS.border.frame(width: 1)
                        inspector()
                            .frame(width: 290)
                            .background(VS.sideBar)
                    }
                }
                .frame(width: max(320, min(geo.size.width - 24, 1400)),
                       height: max(320, geo.size.height - 24))
                .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background {
            Button("", action: onCancel).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }
    
    // "Start from": choosing a theme puts all its colors in; then you change only the parts you want
    private var presetList: some View {
        VStack(spacing: 0) {
            Text("START FROM")
                .font(.system(size: 11, weight: .bold)).foregroundStyle(VS.fg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).frame(height: 35)
            Text("Pick a theme, then change only the parts you want.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(presets) { p in presetRow(p) }
                }
            }
        }
    }
    
    private func presetRow(_ p: PresetItem) -> some View {
        let sel = p.id == preset
        return Button { onPreset(p.id) } label: {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(Array(p.swatch.enumerated()), id: \.offset) { c in
                        Color(hex: c.element)
                    }
                }
                .frame(width: 44, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.2), lineWidth: 1))
                Text(p.name).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                Spacer(minLength: 0)
                if sel { Codicon(.check, size: 14, color: VS.fg) }
            }
            .padding(.horizontal, 16)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(sel ? Color(uiColor: UIColor(hex: Theme.bg.listActiveSel)) : Color.clear)
        .overlay(alignment: .leading) { if sel { VS.accent.frame(width: 2) } }
        .agentControl("themeEditor.preset:" + p.name, "Start from " + p.name, role: "option", selected: sel) { onPreset(p.id) }
    }
}

// The list on the right: every part with its color; the selected one gets the color wheel and the hex code
struct ColorInspector<Item: Identifiable & Hashable>: View {
    let header: String
    let hint: String
    let items: [Item]
    @Binding var selected: Item
    let title: (Item) -> String
    let icon: (Item) -> CI
    let color: (Item) -> UInt32
    let setColor: (Item, UInt32) -> Void
    var linked: ((Item) -> Bool)? = nil              // the parts that follow the accent color (nil: no such choice)
    var setLinked: ((Item, Bool) -> Void)? = nil
    var stamp = ""                       // changes when all the colors change (a theme picked on the left)
    @State private var hexText = ""

    var body: some View {
        VStack(spacing: 0) {
            Text(header)
                .font(.system(size: 11, weight: .bold)).foregroundStyle(VS.fg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).frame(height: 35)
            Text(hint).font(.system(size: 12)).foregroundStyle(VS.descFg)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { it in row(it) }
                }
            }
            .frame(maxHeight: .infinity)
            VS.border.frame(height: 1)
            picker
        }
        .onAppear { hexText = Hex.string(color(selected)) }
        .onChange(of: selected) { _, s in hexText = Hex.string(color(s)) }
        .onChange(of: stamp) { _, _ in hexText = Hex.string(color(selected)) }
    }

    private func row(_ it: Item) -> some View {
        let sel = it == selected
        return Button { selected = it } label: {
            HStack(spacing: 8) {
                Codicon(icon(it), size: 16, color: VS.fg)
                Text(title(it)).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                Spacer(minLength: 4)
                Text(isLinked(it) ? "Accent" : Hex.string(color(it)))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(isLinked(it) ? VS.accent : VS.descFg)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(hex: color(it)))
                    .frame(width: 16, height: 16)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.25), lineWidth: 1))
            }
            .padding(.horizontal, 16)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(sel ? Color(uiColor: UIColor(hex: Theme.bg.listActiveSel)) : Color.clear)
        .overlay(alignment: .leading) { if sel { VS.accent.frame(width: 2) } }
        .agentControl("themeEditor.part:" + title(it), title(it) + " — " + Hex.string(color(it)) + (isLinked(it) ? " (follows the accent color)" : ""), role: "item", selected: sel) {
            selected = it
        }
    }

    private func isLinked(_ it: Item) -> Bool { linked?(it) ?? false }

    // "Follow the accent color" for the selected part
    @ViewBuilder private var linkRow: some View {
        if let set = setLinked {
            let on = Binding<Bool>(get: { isLinked(selected) },
                                   set: { v in
                                       set(selected, v)
                                       hexText = Hex.string(color(selected))
                                   })
            Toggle(isOn: on) {
                Text("Follow the accent color").font(.system(size: 13)).foregroundStyle(VS.fg)
            }
            .tint(VS.accent)
            .agentToggle("themeEditor.followAccent", "Follow the accent color: " + title(selected), isOn: on)
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title(selected).uppercased())
                .font(.system(size: 11, weight: .bold)).foregroundStyle(VS.descFg)
            linkRow
            HStack(spacing: 10) {
                // agent: skip the iPadOS color picker is only for the user: Claude types the color in themeEditor.hex
                ColorPicker("Color", selection: Binding<Color>(
                    get: { Color(hex: color(selected)) },
                    set: { c in
                        let v = c.hexValue
                        setColor(selected, v)
                        hexText = Hex.string(v)
                    }), supportsOpacity: false)
                    .labelsHidden()
                    .scaleEffect(1.2)
                    .frame(width: 40, height: 34)
                TextField("", text: $hexText)
                    .font(.system(size: 13, design: .monospaced)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                    .onSubmit {
                        if let v = Hex.parse(hexText) { setColor(selected, v) }
                        hexText = Hex.string(color(selected))
                    }
                    .agentField("themeEditor.hex", "Hex color of " + title(selected) + " (type with replace true and submit true)",
                                text: $hexText, submit: {
                                    if let v = Hex.parse(hexText) { setColor(selected, v) }
                                    hexText = Hex.string(color(selected))
                                })
            }
        }
        .padding(16)
    }
}

// MARK: - Color theme editor: an empty workbench, each part can be tapped

struct WorkbenchThemeEditor: View {
    let original: AppBackground?
    let onClose: () -> Void

    @State private var colors: [ThemeRegion: UInt32] = [:]
    @State private var name = ""
    @State private var selected: ThemeRegion = .editor
    @State private var preset: String?
    @State private var accent: UInt32 = 0x0078D4
    @State private var linked: Set<ThemeRegion> = []         // the parts that follow the accent color
    
    private var presets: [PresetItem] {
        AppBackground.all.map { PresetItem(id: $0.id, name: $0.name,
                                           swatch: [$0.activityBar, $0.sideBar, $0.editor, $0.statusBar]) }
    }
    
    var body: some View {
        ThemeEditorWindow(title: original == nil ? "New Color Theme" : "Edit Color Theme",
                          name: $name, presets: presets, preset: preset, onPreset: usePreset,
                          onCancel: onClose, onDone: done) {
            canvas
        } inspector: {
            ColorInspector(header: "PARTS", hint: "Tap a part of the window, or choose it here, then pick its color.",
                           items: ThemeRegion.allCases, selected: $selected,
                           title: { $0.title }, icon: { $0.icon },
                           color: { shown($0) },
                           setColor: { r, v in colors[r] = v; setLink(r, false) },
                           linked: { linked.contains($0) },
                           setLinked: { r, on in setLink(r, on) },
                           stamp: preset ?? "")
        }
        .onAppear(perform: load)
    }

    // the color as it will be drawn: its own, or the accent's
    private func shown(_ r: ThemeRegion) -> UInt32 {
        guard linked.contains(r) else { return colors[r] ?? 0 }
        let picked = SettingsStore.shared.accentHex
        let a = picked == 0x0078D4 ? accent : picked
        let ed = linked.contains(.editor) ? a : (colors[.editor] ?? 0)
        return r.linkedColor(a, editor: ed)
    }

    private func setLink(_ r: ThemeRegion, _ on: Bool) {
        if on {
            _ = linked.insert(r)
        } else {
            _ = linked.remove(r)
        }
    }
    
    private func load() {
        let inUse = SettingsStore.theme(SettingsStore.shared.backgroundID)
        let base = original ?? inUse
        fill(from: base)
        if let o = original {
            name = o.name
        } else {
            name = CustomThemes.shared.nextName("My Theme", AppBackground.all.map(\.name))
        }
    }

    private func fill(from base: AppBackground) {
        var c: [ThemeRegion: UInt32] = [:]
        for r in ThemeRegion.allCases { c[r] = r.value(base) }
        colors = c
        linked = Set((base.linked ?? []).compactMap { ThemeRegion(rawValue: $0) })
        accent = base.accent
        preset = base.id
    }
    
    private func usePreset(_ id: String) {
        if let b = AppBackground.all.first(where: { $0.id == id }) { fill(from: b) }
    }
    
    private func done() {
        let id = original?.id ?? "custom." + UUID().uuidString
        var t = AppBackground.custom(id: id, name: name.trimmingCharacters(in: .whitespaces), colors, accent: accent)
        t.linked = linked.isEmpty ? nil : ThemeRegion.allCases.filter { linked.contains($0) }.map(\.rawValue)
        CustomThemes.shared.save(t)
        onClose()
    }

    private func col(_ r: ThemeRegion) -> Color { Color(hex: shown(r)) }

    // One colored part: tapping it selects it; the selected one has a dashed outline and its name
    private func part(_ r: ThemeRegion) -> some View {
        // agent: skip same as themeEditor.part:<name> in the list next to it
        Rectangle()
            .fill(col(r))
            .contentShape(Rectangle())
            .onTapGesture { selected = r }
            .overlay { outline(r) }
    }

    @ViewBuilder private func outline(_ r: ThemeRegion) -> some View {
        if selected == r {
            ZStack(alignment: .topLeading) {
                Rectangle().strokeBorder(VS.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                Text(r.title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(VS.accent, in: RoundedRectangle(cornerRadius: 3))
                    .padding(3)
                    .fixedSize()
            }
            .allowsHitTesting(false)
        }
    }

    // the line between two parts: tapping near it selects Borders
    private func border(vertical: Bool) -> some View {
        Rectangle()
            .fill(col(.borders))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .overlay {
                // agent: skip same as themeEditor.part:<name> in the list next to it
                Color.clear
                    .frame(width: vertical ? 12 : nil, height: vertical ? nil : 12)
                    .contentShape(Rectangle())
                    .onTapGesture { selected = .borders }
            }
            .overlay {
                if selected == .borders { VS.accent.frame(width: vertical ? 2 : nil, height: vertical ? nil : 2) }
            }
            .zIndex(1)
    }

    private var canvas: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            VStack(spacing: 0) {
                part(.titleBar).frame(height: 30)
                border(vertical: false)
                HStack(spacing: 0) {
                    part(.activityBar).frame(width: 42)
                    border(vertical: true)
                    part(.sideBar).frame(width: max(120, w * 0.2))
                    border(vertical: true)
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            part(.tabActive).frame(width: 120)
                            border(vertical: true)
                            part(.tabsBar)
                        }
                        .frame(height: 30)
                        border(vertical: false)
                        HStack(spacing: 0) {
                            part(.lineNumbers).frame(width: 46)
                            editorArea
                        }
                        border(vertical: false)
                        part(.panel).frame(height: max(90, h * 0.26))
                    }
                }
                border(vertical: false)
                part(.statusBar).frame(height: 22)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(col(.borders), lineWidth: 1))
            .overlay(alignment: .top) { textSample }
        }
    }

    // the editor with the current line (an outline, like VS Code), a selection and an open menu
    private var editorArea: some View {
        ZStack(alignment: .topLeading) {
            part(.editor)
            // agent: skip same as themeEditor.part:<name> in the list next to it
            Rectangle()
                .strokeBorder(col(.currentLine), lineWidth: 2)
                .frame(height: 20)
                .contentShape(Rectangle())
                .onTapGesture { selected = .currentLine }
                .overlay { outline(.currentLine) }
                .padding(.top, 60)
            // agent: skip same as themeEditor.part:<name> in the list next to it
            Rectangle()
                .fill(col(.selection))
                .frame(width: 140, height: 20)
                .contentShape(Rectangle())
                .onTapGesture { selected = .selection }
                .overlay { outline(.selection) }
                .padding(.top, 120).padding(.leading, 24)
            // agent: skip same as themeEditor.part:<name> in the list next to it
            RoundedRectangle(cornerRadius: 5)
                .fill(col(.menus))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(col(.borders), lineWidth: 1))
                .frame(width: 200, height: 110)
                .shadow(color: Color.black.opacity(0.35), radius: 8, y: 2)
                .contentShape(Rectangle())
                .onTapGesture { selected = .menus }
                .overlay { outline(.menus) }
                .padding(.top, 170).padding(.leading, 80)
        }
        .clipped()
    }

    // "Text" has no part of its own: a pill in the title bar shows it
    private var textSample: some View {
        // agent: skip same as themeEditor.part:<name> in the list next to it
        Text("Aa  Text")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(col(.text))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(col(.sideBar), in: Capsule())
            .overlay(Capsule().stroke(selected == .text ? VS.accent : col(.borders), lineWidth: selected == .text ? 2 : 1))
            .padding(.top, 5)
            .onTapGesture { selected = .text }
    }
}

// MARK: - Syntax colors editor: tap the words of the code

enum SyntaxRole: String, CaseIterable, Identifiable {
    case keyword, function, builtin, string, number, constant, className, comment, text

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keyword: return "Keywords (def, if, return)"
        case .function: return "Functions"
        case .builtin: return "Built-ins (print, len)"
        case .string: return "Strings"
        case .number: return "Numbers"
        case .constant: return "Constants (True, None)"
        case .className: return "Classes"
        case .comment: return "Comments"
        case .text: return "Text"
        }
    }

    var icon: CI {
        switch self {
        case .keyword: return .symbolKeyword
        case .function: return .symbolMethod
        case .builtin: return .symbolModule
        case .string: return .quote
        case .number: return .symbolNumeric
        case .constant: return .symbolConstant
        case .className: return .symbolClass
        case .comment: return .comment
        case .text: return .symbolVariable
        }
    }

    func value(_ t: SyntaxTheme) -> UInt32 {
        switch self {
        case .keyword: return t.keyword
        case .function: return t.function
        case .builtin: return t.builtin
        case .string: return t.string
        case .number: return t.number
        case .constant: return t.constant
        case .className: return t.className
        case .comment: return t.comment
        case .text: return t.text
        }
    }
}

struct SyntaxThemeEditor: View {
    let original: SyntaxTheme?
    let onClose: () -> Void

    @State private var colors: [SyntaxRole: UInt32] = [:]
    @State private var name = ""
    @State private var selected: SyntaxRole = .keyword
    @State private var preset: String?
    
    private var presets: [PresetItem] {
        SyntaxTheme.all.map { PresetItem(id: $0.id, name: $0.name,
                                         swatch: [$0.keyword, $0.function, $0.string, $0.number]) }
    }

    // the sample code, word by word with the role of each piece
    private static let sample: [[(String, SyntaxRole)]] = [
        [("# Reads the marks and prints the average", .comment)],
        [("import", .keyword), (" random", .text)],
        [],
        [("class", .keyword), (" ", .text), ("Student", .className), (":", .text)],
        [("    ", .text), ("def", .keyword), (" ", .text), ("__init__", .function), ("(self, name, marks):", .text)],
        [("        self.name = name", .text)],
        [("        self.marks = marks", .text)],
        [],
        [("def", .keyword), (" ", .text), ("average", .function), ("(marks):", .text)],
        [("    ", .text), ("if", .keyword), (" ", .text), ("len", .builtin), ("(marks) == ", .text), ("0", .number), (":", .text)],
        [("        ", .text), ("return", .keyword), (" ", .text), ("None", .constant)],
        [("    ", .text), ("return", .keyword), (" ", .text), ("sum", .builtin), ("(marks) / ", .text), ("len", .builtin), ("(marks)", .text)],
        [],
        [("s = ", .text), ("Student", .className), ("(", .text), ("\"Anna\"", .string), (", [", .text), ("7", .number), (", ", .text), ("8.5", .number), ("])", .text)],
        [("print", .builtin), ("(", .text), ("f\"Average: {", .string), ("average", .function), ("(s.marks)", .text), ("}\"", .string), (", ", .text), ("True", .constant), (")", .text)]
    ]

    var body: some View {
        ThemeEditorWindow(title: original == nil ? "New Syntax Colors" : "Edit Syntax Colors",
                          name: $name, presets: presets, preset: preset, onPreset: usePreset,
                          onCancel: onClose, onDone: done) {
            code
        } inspector: {
            ColorInspector(header: "TOKENS", hint: "Tap a word of the code, or choose it here, then pick its color.",
                           items: SyntaxRole.allCases, selected: $selected,
                           title: { $0.title }, icon: { $0.icon },
                           color: { colors[$0] ?? 0 }, setColor: { r, v in colors[r] = v }, stamp: preset ?? "")
        }
        .onAppear(perform: load)
    }
    
    private func fill(from base: SyntaxTheme) {
        var c: [SyntaxRole: UInt32] = [:]
        for r in SyntaxRole.allCases { c[r] = r.value(base) }
        colors = c
        preset = base.id
    }
    
    private func usePreset(_ id: String) {
        if let t = SyntaxTheme.all.first(where: { $0.id == id }) { fill(from: t) }
    }
    
    private func load() {
        let base = original ?? SyntaxTheme.current
        fill(from: base)
        name = original?.name ?? CustomThemes.shared.nextName("My Colors", SyntaxTheme.all.map(\.name))
    }

    private func done() {
        func v(_ r: SyntaxRole) -> UInt32 { colors[r] ?? 0xD4D4D4 }
        let t = SyntaxTheme(id: original?.id ?? "custom." + UUID().uuidString,
                            name: name.trimmingCharacters(in: .whitespaces),
                            text: v(.text), keyword: v(.keyword), builtin: v(.builtin), function: v(.function),
                            string: v(.string), number: v(.number), comment: v(.comment),
                            constant: v(.constant), className: v(.className))
        CustomThemes.shared.save(t)
        onClose()
    }

    private var code: some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(SyntaxThemeEditor.sample.enumerated()), id: \.offset) { pair in
                    HStack(spacing: 0) {
                        Text("\(pair.offset + 1)")
                            .foregroundStyle(Color(uiColor: VS.lineNumber))
                            .frame(width: 36, alignment: .trailing)
                            .padding(.trailing, 18)
                        ForEach(Array(pair.element.enumerated()), id: \.offset) { piece in
                            token(piece.element.0, piece.element.1)
                        }
                    }
                    .frame(height: 24)
                }
            }
            .font(MonoFont.font(15))
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(VS.editor)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(VS.border, lineWidth: 1))
    }

    // a word: tapping it selects its kind; every word of the selected kind is underlined
    private func token(_ s: String, _ r: SyntaxRole) -> some View {
        // agent: skip same as themeEditor.part:<name> in the list next to it
        Text(s)
            .foregroundStyle(Color(hex: colors[r] ?? 0xD4D4D4))
            .fixedSize()
            .padding(.vertical, 2)
            .background {
                if selected == r {
                    RoundedRectangle(cornerRadius: 3).fill(VS.accent.opacity(0.18))
                }
            }
            .overlay(alignment: .bottom) {
                if selected == r { VS.accent.frame(height: 2) }
            }
            .contentShape(Rectangle())
            .onTapGesture { selected = r }
    }
}
