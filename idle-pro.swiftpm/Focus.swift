import SwiftUI
import Combine

// MARK: - Focus (like the Focus modes of iOS): "Study", "Work", "Deep Focus"…
// A Focus belongs to the active profile. Turning it on lays a few changes over the profile —
// which extensions run, notifications silenced, a theme, a font size — and turning it off brings
// everything back as it was.

struct FocusMode: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var symbol: String
    var color: UInt32
    var silence = false              // Do Not Disturb while it's on
    var theme: String?               // nil = keep the profile's theme
    var fontSize: Double?            // nil = keep the profile's size
    var extensionsOn: [String]?      // nil = keep the extensions; otherwise exactly these run

    var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? "Focus" : name }

    // what it changes, in a few words (under its name in the menu)
    var summary: String {
        var parts: [String] = []
        if silence { parts.append("Notifications silenced") }
        if let e = extensionsOn { parts.append(e.isEmpty ? "No extensions" : "\(e.count) extension\(e.count == 1 ? "" : "s")") }
        if theme != nil { parts.append("Theme") }
        if fontSize != nil { parts.append("Font size") }
        return parts.isEmpty ? "Changes nothing yet" : parts.joined(separator: " · ")
    }

    static let symbols = ["moon.fill", "book.fill", "graduationcap.fill", "briefcase.fill", "laptopcomputer",
                          "brain.head.profile", "lightbulb.fill", "bolt.fill", "flame.fill", "leaf.fill",
                          "gamecontroller.fill", "paintbrush.fill", "music.note", "headphones", "cup.and.saucer.fill",
                          "figure.run", "bed.double.fill", "house.fill", "car.fill", "airplane",
                          "star.fill", "heart.fill", "sparkles", "flag.fill", "terminal.fill",
                          "chevron.left.forwardslash.chevron.right", "hammer.fill", "testtube.2", "chart.bar.fill", "pawprint.fill"]
    static let colors: [UInt32] = [0x5E5CE6, 0x4FA3F7, 0x30B0C7, 0x34C759, 0xA2C516, 0xFFCC00,
                                   0xFF9500, 0xFF453A, 0xFF375F, 0xBF5AF2, 0xA2845E, 0x8E8E93]

    static let suggestions: [FocusMode] = [
        FocusMode(name: "Study", symbol: "graduationcap.fill", color: 0x4FA3F7, silence: true,
                  extensionsOn: ["idle.rubber-duck", "idle.error-lens", "idle.pep8", "idle.pomodoro"]),
        FocusMode(name: "Work", symbol: "briefcase.fill", color: 0x30B0C7, silence: true),
        FocusMode(name: "Deep Focus", symbol: "moon.fill", color: 0x5E5CE6, silence: true, extensionsOn: []),
        FocusMode(name: "Fun", symbol: "gamecontroller.fill", color: 0x34C759,
                  extensionsOn: ["idle.pets", "idle.power-mode", "idle.confetti", "idle.error-sound", "idle.motivator"]),
    ]
}

// How things were before a Focus turned on (to go back to them)
struct FocusBase: Codable {
    var enabled: [String]
    var dnd: Bool
    var theme: String
    var syntax: String
    var fontSize: Double
}

final class FocusStore: ObservableObject {
    static let shared = FocusStore()

    @Published private(set) var modes: [FocusMode] = []
    @Published private(set) var activeID: UUID?
    private var base: FocusBase?
    private var profile = ""

    var active: FocusMode? { modes.first { $0.id == activeID } }

    private init() {
        LaunchGuard.mark("Focus")
        if let d = UserDefaults.standard.data(forKey: "focus.base") { base = try? JSONDecoder().decode(FocusBase.self, from: d) }
        load(AccountStore.shared.activeID.uuidString)
        LaunchGuard.mark("Focus ok")
    }

    private func load(_ profileID: String) {
        profile = profileID
        let d = UserDefaults.standard
        if let data = d.data(forKey: "focus.list." + profileID),
           let list = try? JSONDecoder().decode([FocusMode].self, from: data) {
            modes = list
        } else {
            modes = FocusMode.suggestions.map { var m = $0; m.id = UUID(); return m }
        }
        activeID = d.string(forKey: "focus.active." + profileID).flatMap(UUID.init(uuidString:))
        if activeID != nil && active == nil { activeID = nil }
    }

    private func save() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(modes) { d.set(data, forKey: "focus.list." + profile) }
        d.set(activeID?.uuidString, forKey: "focus.active." + profile)
        if let b = base, let data = try? JSONEncoder().encode(b) { d.set(data, forKey: "focus.base") }
        else { d.removeObject(forKey: "focus.base") }
    }

    // MARK: Turning on and off

    func toggle(_ id: UUID) {
        if activeID == id { turnOff() } else { turnOn(id) }
    }

    func turnOn(_ id: UUID) {
        guard let m = modes.first(where: { $0.id == id }) else { return }
        if activeID != nil { restore() }
        let host = ExtensionHost.shared
        let s = SettingsStore.shared
        base = FocusBase(enabled: host.installed.map(\.id).filter { host.isEnabled($0) },
                         dnd: AppNotifications.shared.doNotDisturb,
                         theme: s.backgroundID, syntax: s.syntaxThemeID, fontSize: s.editorFontSize)
        activeID = id
        save()
        apply(m)
        ExtensionHost.shared.focusChanged()
        AppNotifications.shared.post("Focus: \(m.displayName) is on")
    }

    func turnOff() {
        guard let m = active else { return }
        restore()
        activeID = nil
        save()
        ExtensionHost.shared.focusChanged()
        AppNotifications.shared.post("Focus: \(m.displayName) is off")
    }

    private func apply(_ m: FocusMode) {
        let host = ExtensionHost.shared
        let s = SettingsStore.shared
        if let list = m.extensionsOn {
            // the extensions of the Marketplace it needs are installed (and turned off again later)
            for id in list where !host.isInstalled(id) {
                if let g = ExtensionGallery.all.first(where: { $0.id == id }) { host.install(g) }
            }
            for e in host.installed where host.isEnabled(e.id) != list.contains(e.id) {
                host.setEnabled(e.id, list.contains(e.id))
            }
        }
        if m.silence { AppNotifications.shared.doNotDisturb = true }
        if let t = m.theme, t != s.backgroundID { s.backgroundID = t }
        if let f = m.fontSize, f != s.editorFontSize { s.editorFontSize = f }
    }

    private func restore() {
        guard let b = base, let m = active else { base = nil; return }
        let host = ExtensionHost.shared
        let s = SettingsStore.shared
        if m.extensionsOn != nil {
            for e in host.installed where host.isEnabled(e.id) != b.enabled.contains(e.id) {
                host.setEnabled(e.id, b.enabled.contains(e.id))
            }
        }
        if m.silence { AppNotifications.shared.doNotDisturb = b.dnd }
        if m.theme != nil {
            if s.backgroundID != b.theme { s.backgroundID = b.theme }
            if s.syntaxThemeID != b.syntax { s.syntaxThemeID = b.syntax }
        }
        if m.fontSize != nil, s.editorFontSize != b.fontSize { s.editorFontSize = b.fontSize }
        base = nil
    }

    // The profile keeps its own settings, not the ones a Focus put over them
    func unoverride(_ snap: inout SettingsSnapshot) {
        guard let m = active, let b = base else { return }
        if m.theme != nil { snap.theme = b.theme; snap.syntax = b.syntax }
        if m.fontSize != nil { snap.fontSize = b.fontSize }
    }

    // Another profile: the Focus of this one turns off, the other one's list is loaded
    func profileWillChange() {
        if activeID != nil {
            restore()
            activeID = nil
            save()
        }
    }

    func profileDidChange(_ id: UUID) { load(id.uuidString) }

    // MARK: Editing

    func update(_ m: FocusMode) {
        if let i = modes.firstIndex(where: { $0.id == m.id }) {
            let wasActive = activeID == m.id
            if wasActive { restore() }
            modes[i] = m
            if wasActive {
                let host = ExtensionHost.shared
                let s = SettingsStore.shared
                base = FocusBase(enabled: host.installed.map(\.id).filter { host.isEnabled($0) },
                                 dnd: AppNotifications.shared.doNotDisturb,
                                 theme: s.backgroundID, syntax: s.syntaxThemeID, fontSize: s.editorFontSize)
                apply(m)
            }
        } else {
            modes.append(m)
        }
        save()
    }

    func delete(_ id: UUID) {
        if activeID == id { turnOff() }
        modes.removeAll { $0.id == id }
        save()
    }

    func move(_ id: UUID, by d: Int) {
        guard let i = modes.firstIndex(where: { $0.id == id }) else { return }
        let j = i + d
        guard modes.indices.contains(j) else { return }
        modes.swapAt(i, j)
        save()
    }
}

// MARK: - The button of the title bar (next to the layout controls)

struct FocusTitleButton: View {
    @ObservedObject var store = FocusStore.shared
    let open: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let _ = LaunchGuard.mark("drawing: Focus button")
        Button(action: action) {
            let m = store.active
            Image(systemName: m?.symbol ?? "moon")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(m.map { Color(hex: $0.color) } ?? VS.fg)
                .frame(width: 22, height: 22)
                .background(hover || open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(store.active.map { "Focus: \($0.displayName)" } ?? "Focus")
    }
}

// MARK: - The menu of the Focus (under the button, like the Focus of Control Center)

struct FocusMenu: View {
    @ObservedObject var store = FocusStore.shared
    let onEdit: (FocusMode?) -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Focus").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                    Spacer()
                    if store.activeID != nil {
                        Button("Turn Off") { store.turnOff() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12)).foregroundStyle(VS.accent)
                            .agentControl("focus.turnOff", "Turn Off the Focus") { store.turnOff() }
                    }
                }
                .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.modes) { m in row(m) }
                    }
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
                Button { onEdit(nil) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(VS.fg)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.08), in: Circle())
                        Text("New Focus").font(.system(size: 13)).foregroundStyle(VS.fg)
                        Spacer()
                    }
                    .padding(6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .agentControl("focus.new", "New Focus") { onEdit(nil) }
            }
            .padding(6)
            .frame(width: 280)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.4), radius: 14, y: 6)
            .padding(.top, VS.titleBarHeight - 2)
            .padding(.trailing, 8)
        }
        .background {
            Button("") { onClose() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private func row(_ m: FocusMode) -> some View {
        let on = store.activeID == m.id
        return HStack(spacing: 10) {
            Image(systemName: m.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? Color.white : Color(hex: m.color))
                .frame(width: 30, height: 30)
                .background(on ? Color(hex: m.color) : Color(hex: m.color).opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(m.displayName).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(VS.fg)
                Text(on ? "On" : m.summary).font(.system(size: 11)).foregroundStyle(on ? Color(hex: m.color) : VS.descFg)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { onEdit(m) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VS.descFg)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Edit Focus")
            .agentControl("focus.mode:" + m.displayName + "/edit", "Edit the Focus " + m.displayName) { onEdit(m) }
        }
        .padding(6)
        .background(on ? Color(hex: m.color).opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { store.toggle(m.id) }
        .agentControl("focus.mode:" + m.displayName, m.displayName + (on ? " (on: tap to turn off)" : " — " + m.summary),
                      role: "toggle", value: on ? "on" : "off", selected: on) { store.toggle(m.id) }
        .vsContextMenu(agent: "focus.mode:" + m.displayName) { menu(m, on: on) }
    }

    // one append per item: long array literals of closures are too much for the type checker
    private func menu(_ m: FocusMode, on: Bool) -> [VSMenuItem] {
        let s = store
        let edit = onEdit
        var list: [VSMenuItem] = []
        list.append(VSMenuItem.item(on ? "Turn Off" : "Turn On") { s.toggle(m.id) })
        list.append(VSMenuItem.item("Edit…") { edit(m) })
        list.append(VSMenuItem.item("Move Up") { s.move(m.id, by: -1) })
        list.append(VSMenuItem.item("Move Down") { s.move(m.id, by: 1) })
        list.append(VSMenuItem.separator)
        list.append(VSMenuItem.item("Delete", destructive: true) { s.delete(m.id) })
        return list
    }
}

// MARK: - Editing a Focus: name, icon, color, what it changes

struct FocusEditor: View {
    let original: FocusMode?
    let onClose: () -> Void
    @ObservedObject var store = FocusStore.shared
    @ObservedObject var host = ExtensionHost.shared
    @State private var m = FocusMode(name: "", symbol: "moon.fill", color: 0x5E5CE6)
    @State private var confirmDelete = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                VStack(spacing: 0) {
                    header
                    Rectangle().fill(VS.border).frame(height: 1)
                    ScrollView {
                        VStack(spacing: 14) {
                            preview
                            card("Icon") { symbolGrid }
                            card("Color") { colorRow }
                            card("While it's on") { options }
                            card("Extensions") { extensionList }
                            if original != nil {
                                Button("Delete Focus", role: .destructive) { confirmDelete = true }
                                    .buttonStyle(.plain)
                                    .agentControl("focusEditor.delete", "Delete Focus", sensitive: true) { confirmDelete = true }
                                    .font(.system(size: 13)).foregroundStyle(Color(hex: 0xF14C4C))
                                    .padding(.top, 4)
                            }
                        }
                        .padding(16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                .frame(width: max(300, min(geo.size.width - 40, 560)),
                       height: max(300, min(geo.size.height - 60, 820)))
                .background(VS.editor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.5), radius: 20, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear { if let o = original { m = o } }
        .confirmationDialog("Delete the Focus \"\(m.displayName)\"?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(m.id)
                onClose()
            }
        }
    }

    private var header: some View {
        HStack {
            Button("Cancel", action: onClose).buttonStyle(.plain).font(.system(size: 14)).foregroundStyle(VS.fg)
                .keyboardShortcut(.cancelAction)
                .agentControl("focusEditor.cancel", "Cancel", action: onClose)
            Spacer()
            Text(original == nil ? "New Focus" : "Edit Focus").font(.system(size: 15, weight: .semibold)).foregroundStyle(VS.fg)
            Spacer()
            Button("Done") {
                store.update(m)
                onClose()
            }
            .buttonStyle(.plain).font(.system(size: 14, weight: .semibold)).foregroundStyle(VS.accent)
            .keyboardShortcut(.defaultAction)
            .agentControl("focusEditor.done", "Done (save the Focus)") {
                store.update(m)
                onClose()
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private var preview: some View {
        VStack(spacing: 10) {
            Image(systemName: m.symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 66, height: 66)
                .background(Color(hex: m.color), in: Circle())
            TextField("", text: $m.name, prompt: Text("Name").foregroundStyle(Color(hex: 0x989898)))
                .agentField("focus.name", "Name of the Focus", text: $m.name)
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(VS.fg)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10).frame(width: 260, height: 34)
                .background(VS.input, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.inputBorder, lineWidth: 1))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.border, lineWidth: 1))
    }

    private var symbolGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 8) {
            ForEach(FocusMode.symbols, id: \.self) { s in
                Image(systemName: s)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(m.symbol == s ? Color.white : VS.fg)
                    .frame(width: 40, height: 40)
                    .background(m.symbol == s ? Color(hex: m.color) : Color.white.opacity(0.06), in: Circle())
                    .contentShape(Circle())
                    .onTapGesture { m.symbol = s }
                    .agentControl("focusEditor.icon:" + s, "Icon " + s, role: "option", selected: m.symbol == s) { m.symbol = s }
            }
        }
    }

    private var colorRow: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 8) {
            ForEach(FocusMode.colors, id: \.self) { c in
                Circle()
                    .fill(Color(hex: c))
                    .frame(width: 30, height: 30)
                    .overlay(Circle().stroke(Color.white, lineWidth: m.color == c ? 2.5 : 0).padding(-4))
                    .contentShape(Circle())
                    .onTapGesture { m.color = c }
                    .agentControl("focusEditor.color:" + String(format: "%06X", c), "Color #" + String(format: "%06X", c),
                                  role: "option", selected: m.color == c) { m.color = c }
            }
        }
        .padding(.vertical, 4)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $m.silence) {
                label("Silence notifications", "Do Not Disturb: they go in the bell, without toasts")
            }
            .tint(Color(hex: m.color))
            .agentToggle("focusEditor.silence", "Silence notifications", isOn: $m.silence)
            HStack {
                label("Theme", "The colors of the workbench")
                Spacer()
                Picker("", selection: Binding(get: { m.theme ?? "" }, set: { m.theme = $0.isEmpty ? nil : $0 })) {
                    Text("Keep the profile's").tag("")
                    ForEach(AppBackground.all) { t in Text(t.name).tag(t.id) }
                }
                .pickerStyle(.menu).tint(VS.fg)
                .agentMenu("focusEditor.theme", "Theme while the Focus is on", value: m.theme ?? "Keep the profile's") {
                    var l = [VSMenuItem.item("Keep the profile's", checked: m.theme == nil) { m.theme = nil }]
                    for t in AppBackground.all {
                        l.append(.item(t.name, checked: m.theme == t.id) { m.theme = t.id })
                    }
                    return l
                }
            }
            HStack {
                label("Font size", m.fontSize.map { "\(Int($0)) pt" } ?? "Keep the profile's")
                Spacer()
                Toggle("", isOn: Binding(get: { m.fontSize != nil },
                                         set: { m.fontSize = $0 ? SettingsStore.shared.editorFontSize : nil }))
                    .labelsHidden().tint(Color(hex: m.color))
                    .agentToggle("focusEditor.fontSize", "Own font size", isOn: Binding(get: { m.fontSize != nil },
                                 set: { m.fontSize = $0 ? SettingsStore.shared.editorFontSize : nil }))
                if m.fontSize != nil {
                    Stepper("", value: Binding(get: { m.fontSize ?? 14 }, set: { m.fontSize = $0 }),
                            in: SettingsStore.fontRange, step: 1)
                        .labelsHidden()
                }
            }
        }
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13)).foregroundStyle(VS.fg)
            Text(detail).font(.system(size: 11)).foregroundStyle(VS.descFg)
        }
    }

    // every extension you have, and the ones of the Marketplace
    private var allExtensions: [ExtensionManifest] {
        var seen = Set<String>()
        return (host.installed + ExtensionGallery.all).filter { seen.insert($0.id).inserted }
    }

    private var extensionList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { m.extensionsOn != nil },
                                 set: { m.extensionsOn = $0 ? host.installed.map(\.id).filter { host.isEnabled($0) } : nil })) {
                label("Choose the extensions", m.extensionsOn == nil ? "Off: the extensions stay as they are"
                                                                     : "Only the ones turned on here run")
            }
            .tint(Color(hex: m.color))
            .agentToggle("focusEditor.chooseExtensions", "Choose the extensions", isOn: Binding(get: { m.extensionsOn != nil },
                         set: { m.extensionsOn = $0 ? host.installed.map(\.id).filter { host.isEnabled($0) } : nil }))
            if let on = m.extensionsOn {
                ForEach(allExtensions, id: \.id) { e in
                    HStack(spacing: 10) {
                        ExtensionIcon(m: e, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.name).font(.system(size: 13)).foregroundStyle(VS.fg)
                            if !host.isInstalled(e.id) {
                                Text("Installed when the Focus turns on").font(.system(size: 10)).foregroundStyle(VS.descFg)
                            }
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { on.contains(e.id) }, set: { v in
                            var l = m.extensionsOn ?? []
                            l.removeAll { $0 == e.id }
                            if v { l.append(e.id) }
                            m.extensionsOn = l
                        }))
                        .labelsHidden().tint(Color(hex: m.color))
                        .agentToggle("focusEditor.extension:" + e.id, e.name, isOn: Binding(get: { on.contains(e.id) }, set: { v in
                            var l = m.extensionsOn ?? []
                            l.removeAll { $0 == e.id }
                            if v { l.append(e.id) }
                            m.extensionsOn = l
                        }))
                    }
                }
            }
        }
    }
}
