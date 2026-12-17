import SwiftUI

// MARK: - The Extensions view (⇧⌘X), like VS Code's

struct ExtensionsPanel: View {
    @ObservedObject var host: ExtensionHost
    let onNew: () -> Void
    let onDetails: (ExtensionManifest) -> Void
    let onOpenSource: (String) -> Void
    var onDelete: (String) -> Void = { _ in }
    var onCustomize: (ExtensionManifest) -> Void = { _ in }
    @State private var query = ""
    @State private var installedOpen = true
    @State private var marketOpen = true
    @State private var linkOpen = false
    @State private var link = ""
    @State private var linkError: String?
    @State private var linkBusy = false

    private func matches(_ m: ExtensionManifest) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || m.name.lowercased().contains(q) || m.description.lowercased().contains(q)
            || m.id.lowercased().contains(q)
    }

    var body: some View {
        let installed = host.installed.filter(matches)
        let market = ExtensionGallery.all.filter { !host.isInstalled($0.id) && matches($0) }
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text("EXTENSIONS").font(.system(size: 11)).foregroundStyle(VS.fg)
                Spacer(minLength: 4)
                ActionButton(icon: .refresh, help: "Reload Extensions") { host.reload() }
                MenuButton(id: "ext.more", alignRight: true, agentLabel: "More Actions… of Extensions", items: {
                    [VSMenuItem.item("Install from URL…") { linkOpen = true },
                     VSMenuItem.item("New Extension…") { onNew() },
                     VSMenuItem.item("Reload Extensions") { host.reload() }]
                }) { open in
                    Codicon(.ellipsis, size: 16)
                        .frame(width: 22, height: 22)
                        .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .padding(.leading, 20).padding(.trailing, 8)
            .frame(height: VS.titleBarHeight)
            TextField("", text: $query, prompt: Text("Search Extensions in Marketplace").foregroundStyle(Color(hex: 0x989898)))
                .agentField("extensions.search", "Search Extensions in Marketplace", text: $query)
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal, 6).frame(height: 26)
                .background(VS.input)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                .padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 0) {
                    SectionHeader(title: "INSTALLED", open: $installedOpen) { EmptyView() }
                        .overlay(alignment: .trailing) { badge(installed.count).padding(.trailing, 10) }
                    if installedOpen {
                        if installed.isEmpty {
                            Text(query.isEmpty ? "No extensions installed yet: pick one below." : "No installed extension matches.")
                                .font(.system(size: 12)).foregroundStyle(VS.descFg)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 22).padding(.vertical, 6)
                        }
                        ForEach(installed) { m in row(m) }
                    }
                    SectionHeader(title: "MARKETPLACE", open: $marketOpen, border: true) { EmptyView() }
                        .overlay(alignment: .trailing) { badge(market.count).padding(.trailing, 10) }
                    if marketOpen {
                        ForEach(market) { m in row(m) }
                        Button { linkOpen.toggle() } label: {
                            HStack(spacing: 8) {
                                Codicon(.linkExternal, size: 16, color: VS.fg)
                                Text("Install from URL…").font(.system(size: 13)).foregroundStyle(VS.fg)
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, 20).frame(height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .agentControl("extensions.installFromURL", "Install from URL…", selected: linkOpen) { linkOpen.toggle() }
                        if linkOpen { linkBox }
                        Button(action: onNew) {
                            HStack(spacing: 8) {
                                Codicon(.add, size: 16, color: VS.fg)
                                Text("Write your own extension…").font(.system(size: 13)).foregroundStyle(VS.fg)
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, 20).frame(height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .agentControl("extensions.new", "Write your own extension…") { onNew() }
                    }
                }
            }
        }
    }

    // the link of an extension: a .js on GitHub (also the normal page of the file), a Gist "Raw"…
    private var linkBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("", text: $link, prompt: Text("https://…/extension.js").foregroundStyle(Color(hex: 0x989898)))
                    .agentField("extensions.link", "Address of an extension (.js) to install", text: $link, submit: installLink)
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                    .onSubmit(installLink)
                VSButton(title: linkBusy ? "…" : "Install", enabled: !link.isEmpty && !linkBusy, action: installLink)
            }
            if let e = linkError {
                Text(e).font(.system(size: 12)).foregroundStyle(VS.errorFg).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("A .js file with function activate(idle): from GitHub, a Gist or any site.")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 6)
    }

    private func installLink() {
        guard !link.isEmpty, !linkBusy else { return }
        linkBusy = true
        linkError = nil
        Task {
            let e = await host.install(from: link)
            linkBusy = false
            linkError = e
            if e == nil {
                link = ""
                linkOpen = false
            }
        }
    }

    private func badge(_ n: Int) -> some View {
        Text("\(n)")
            .font(.system(size: 11)).foregroundStyle(VS.fg)
            .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18)
            .background(Color(hex: 0x616161), in: Capsule())
            .allowsHitTesting(false)
    }

    private func row(_ m: ExtensionManifest) -> some View {
        let installed = host.isInstalled(m.id)
        let enabled = host.isEnabled(m.id)
        let isLocal = host.kind(of: m.id) == .workspace
        return HStack(alignment: .top, spacing: 10) {
            ExtensionIcon(m: m, size: 38)
                .opacity(installed && !enabled ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg).lineLimit(1)
                    if isLocal || host.kind(of: m.id) == .downloaded {
                        Text(isLocal ? "workspace" : "from URL").font(.system(size: 10)).foregroundStyle(VS.descFg)
                            .padding(.horizontal, 4).background(VS.input, in: RoundedRectangle(cornerRadius: 3))
                    }
                }
                Text(m.description).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(2)
                HStack(spacing: 6) {
                    Text(m.author).font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.descFg).lineLimit(1)
                    Spacer(minLength: 4)
                    if !installed {
                        SmallButton(title: "Install") { host.install(m) }
                            .agentControl("extension:" + m.id + "/install", "Install " + m.name) { host.install(m) }
                    } else if !enabled {
                        Text("Disabled").font(.system(size: 11)).foregroundStyle(VS.descFg)
                    }
                    if installed {
                        MenuButton(id: "ext.gear." + m.id, alignRight: true, agentLabel: "Manage " + m.id, items: { gear(m, isLocal: isLocal) }) { open in
                            Codicon(.settingsGear, size: 14)
                                .frame(width: 20, height: 20)
                                .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            }
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 8)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture { onDetails(m) }
        .agentControl("extension:" + m.id, m.name + " — " + m.description, role: "item",
                      value: installed ? (enabled ? "installed" : "disabled") : "not installed") { onDetails(m) }
    }

    private func gear(_ m: ExtensionManifest, isLocal: Bool) -> [VSMenuItem] {
        var list: [VSMenuItem] = []
        if host.isEnabled(m.id) {
            list.append(.item("Disable") { host.setEnabled(m.id, false) })
        } else {
            list.append(.item("Enable") { host.setEnabled(m.id, true) })
        }
        if isLocal {
            list.append(.item("Open Source") { onOpenSource(m.id) })
            list.append(.item("Reload Extensions") { host.reload() })
            list.append(.separator)
            list.append(.item("Delete Extension", destructive: true) { onDelete(m.id) })
        } else {
            if !m.settings.isEmpty { list.append(.item("Extension Settings") { onDetails(m) }) }
            list.append(.item("Customize Code…") { onCustomize(m) })
            list.append(.separator)
            list.append(.item("Uninstall") { host.uninstall(m.id) })
        }
        list.append(.separator)
        list.append(.item("Copy Extension ID") { UIPasteboard.general.string = m.id })
        return list
    }
}

struct ExtensionIcon: View {
    let m: ExtensionManifest
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: m.color), Color(hex: m.color).opacity(0.65)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: m.icon).font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(Color.white))
    }
}

// The small blue "Install" button of the list
struct SmallButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11)).foregroundStyle(Color.white)
                .padding(.horizontal, 6).frame(height: 18)
                .background(VS.accent, in: RoundedRectangle(cornerRadius: 2))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The page of an extension (name, author, buttons, its code)

struct ExtensionDetailsOverlay: View {
    let m: ExtensionManifest
    @ObservedObject var host: ExtensionHost
    let onClose: () -> Void
    var onCustomize: (ExtensionManifest) -> Void = { _ in }
    var onDelete: (String) -> Void = { _ in }
    var onOpenSource: (String) -> Void = { _ in }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: onClose)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 16) {
                        ExtensionIcon(m: m, size: 84)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(m.name).font(.system(size: 22, weight: .semibold)).foregroundStyle(VS.fg)
                            HStack(spacing: 8) {
                                Text(m.author).font(.system(size: 13)).foregroundStyle(VS.fg)
                                Text("v" + m.version).font(.system(size: 12)).foregroundStyle(VS.descFg)
                                Text(m.id).font(.system(size: 12)).foregroundStyle(VS.descFg)
                            }
                            Text(m.description).font(.system(size: 13)).foregroundStyle(VS.descFg)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                if !host.isInstalled(m.id) {
                                    VSButton(title: "Install") { host.install(m) }
                                } else {
                                    if host.isEnabled(m.id) {
                                        VSButton(title: "Disable", secondary: true) { host.setEnabled(m.id, false) }
                                    } else {
                                        VSButton(title: "Enable") { host.setEnabled(m.id, true) }
                                    }
                                    if host.kind(of: m.id) != .workspace {
                                        VSButton(title: "Uninstall", secondary: true) { host.uninstall(m.id) }
                                        VSButton(title: "Customize Code…", secondary: true) { onClose(); onCustomize(m) }
                                    } else {
                                        VSButton(title: "Open Source", secondary: true) { onClose(); onOpenSource(m.id) }
                                        VSButton(title: "Delete", secondary: true) { onClose(); onDelete(m.id) }
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                        Spacer(minLength: 0)
                        ActionButton(icon: .close, help: "Close", action: onClose)
                    }
                    .padding(20)
                    VS.border.frame(height: 1)
                    if !m.settings.isEmpty {
                        Text("SETTINGS")
                            .font(.system(size: 11)).foregroundStyle(VS.descFg)
                            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 2)
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(m.settings) { s in ExtSettingRow(ext: m.id, s: s, host: host) }
                        }
                        .padding(.horizontal, 20).padding(.bottom, 10)
                        VS.border.frame(height: 1)
                    }
                    Text("SOURCE")
                        .font(.system(size: 11)).foregroundStyle(VS.descFg)
                        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 4)
                    ScrollView([.vertical, .horizontal]) {
                        Text(m.source)
                            .font(MonoFont.font(12))
                            .foregroundStyle(Color(hex: SyntaxTheme.current.text))
                            .textSelection(.enabled)
                            .fixedSize()
                            .padding(.horizontal, 20).padding(.bottom, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(width: max(300, min(geo.size.width - 40, 900)), height: max(300, min(geo.size.height - 60, 760)))
                .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background {
            Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }
}

// One setting of an extension: a switch, a menu, a number or a text
struct ExtSettingRow: View {
    let ext: String
    let s: ExtSetting
    @ObservedObject var host: ExtensionHost

    var body: some View {
        let value = host.configValue(ext, s)
        let binding = Binding<String>(get: { host.configValue(ext, s) }, set: { host.setConfig(ext, s.key, $0) })
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.system(size: 13)).foregroundStyle(VS.fg).fixedSize(horizontal: false, vertical: true)
                Text(s.key).font(.system(size: 11, design: .monospaced)).foregroundStyle(VS.descFg)
            }
            Spacer(minLength: 8)
            switch s.kind {
            case .bool:
                Toggle("", isOn: Binding(get: { value == "true" }, set: { host.setConfig(ext, s.key, $0 ? "true" : "false") }))
                    .labelsHidden().tint(VS.accent)
                    .agentToggle("extSetting:" + s.key, s.title,
                                 isOn: Binding(get: { value == "true" }, set: { host.setConfig(ext, s.key, $0 ? "true" : "false") }))
            case .choice(let options):
                Picker("", selection: binding) {
                    ForEach(options, id: \.self) { o in Text(o).tag(o) }
                }
                .pickerStyle(.menu)
                .tint(VS.fg)
                .agentMenu("extSetting:" + s.key, s.title, value: value) {
                    options.map { o in VSMenuItem.item(o, checked: value == o) { host.setConfig(ext, s.key, o) } }
                }
            case .number, .text:
                TextField("", text: binding)
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(s.kind == .number ? .decimalPad : .default)
                    .padding(.horizontal, 6).frame(width: 200, height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                    .agentField("extSetting:" + s.key, s.title, text: binding)
            }
            if value != s.defaultValue {
                ActionButton(icon: .discard, help: "Reset to \(s.defaultValue)") { host.resetConfig(ext, s) }
            }
        }
    }
}

// MARK: - showInputBox

struct ExtInputOverlay: View {
    let input: ExtInput
    let onClose: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.001).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { finish(nil) }
            VStack(alignment: .leading, spacing: 4) {
                TextField("", text: $text, prompt: Text(input.prompt).foregroundStyle(Color(hex: 0x989898)))
                    .agentField("extInput.text", input.prompt, text: $text, submit: { finish(text) }, focus: { focused = true })
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
                    .onSubmit { finish(text) }
                Text(input.prompt + " (Press 'Enter' to confirm or 'Escape' to cancel)")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
            .padding(6)
            .frame(width: 600)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
            .padding(.top, VS.titleBarHeight + 4)
        }
        .onAppear {
            text = input.value
            focused = true
        }
        .background {
            Button("") { finish(nil) }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private func finish(_ t: String?) {
        onClose()
        input.onDone(t)
    }
}

// MARK: - Effects: sparks at the cursor (Power Mode), the shake of the window

// The sparks have their own little store: Power Mode fires one at every key, and only this overlay
// is redrawn (not the whole window)
final class SparkCenter: ObservableObject {
    static let shared = SparkCenter()
    @Published private(set) var tick = 0
    private(set) var point: CGPoint = .zero
    func fire(at p: CGPoint) {
        point = p
        tick += 1
    }
}

struct SparksOverlay: View {
    @ObservedObject private var center = SparkCenter.shared
    @State private var bursts: [Burst] = []

    struct Burst: Identifiable {
        let id = UUID()
        let at: CGPoint
        let pieces: [(dx: CGFloat, dy: CGFloat, color: Color, size: CGFloat)]
        var flown = false
    }

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            ZStack {
                ForEach(bursts) { b in
                    ForEach(0..<b.pieces.count, id: \.self) { k in
                        let p = b.pieces[k]
                        Circle()
                            .fill(p.color)
                            .frame(width: p.size, height: p.size)
                            .position(x: b.at.x - origin.x + (b.flown ? p.dx : 0),
                                      y: b.at.y - origin.y + (b.flown ? p.dy : 0))
                            .opacity(b.flown ? 0 : 1)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .onChange(of: center.tick) { _, _ in burst() }
    }

    private func burst() {
        let colors: [Color] = [Color(hex: 0xF14C4C), Color(hex: 0xF48771), Color(hex: 0xCCA700), Color(hex: 0x4FA3F7), Color(hex: 0xB180D7)]
        let pieces = (0..<10).map { _ in
            (dx: CGFloat.random(in: -46...46), dy: CGFloat.random(in: -54...14),
             color: colors.randomElement() ?? .white, size: CGFloat.random(in: 3...6))
        }
        let b = Burst(at: center.point, pieces: pieces)
        bursts.append(b)
        if bursts.count > 8 { bursts.removeFirst() }
        let id = b.id
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.55)) {
                if let i = bursts.firstIndex(where: { $0.id == id }) { bursts[i].flown = true }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { bursts.removeAll { $0.id == id } }
    }
}

struct ShakeEffect: GeometryEffect {
    var amount: CGFloat = 7
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: amount * sin(animatableData * .pi * 6), y: 0))
    }
}

struct ShakeOnTick: ViewModifier {
    let tick: Int
    func body(content: Content) -> some View {
        content
            .modifier(ShakeEffect(animatableData: CGFloat(tick)))
            .animation(.linear(duration: 0.4), value: tick)
    }
}

// MARK: - showQuickPick of the extensions

struct ExtQuickPickOverlay: View {
    let pick: ExtQuickPick
    let onClose: () -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    private var rows: [(Int, String)] {
        let q = query.lowercased()
        return pick.items.enumerated().map { ($0.offset, $0.element) }
            .filter { q.isEmpty || $0.1.lowercased().contains(q) }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.001).ignoresSafeArea().contentShape(Rectangle())
                .onTapGesture { choose(nil) }
            VStack(spacing: 0) {
                TextField("", text: $query, prompt: Text(pick.placeholder).foregroundStyle(Color(hex: 0x989898)))
                    .agentField("extQuickPick.query", pick.placeholder, text: $query, submit: { if let f = rows.first { choose(f.0) } }, focus: { focused = true })
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
                    .padding(6)
                    .onSubmit { if let f = rows.first { choose(f.0) } }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows, id: \.0) { r in
                            Button { choose(r.0) } label: {
                                Text(r.1).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10).frame(height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRow(selected: false)
                            .agentControl("extQuickPick.item:" + r.1, r.1, role: "item") { choose(r.0) }
                        }
                    }
                }
                .frame(maxHeight: 400)
            }
            .frame(width: 600)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
            .padding(.top, VS.titleBarHeight + 4)
        }
        .onAppear { focused = true }
        .background {
            Button("") { choose(nil) }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private func choose(_ i: Int?) {
        onClose()
        pick.onPick(i)
    }
}

// MARK: - Confetti (idle.window.confetti())

struct ConfettiOverlay: View {
    let tick: Int
    @State private var pieces: [Piece] = []
    @State private var fallen = false

    struct Piece: Identifiable {
        let id = UUID()
        let x: CGFloat
        let color: Color
        let size: CGSize
        let spin: Double
        let delay: Double
        let drift: CGFloat
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(pieces) { p in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(p.color)
                        .frame(width: p.size.width, height: p.size.height)
                        .rotationEffect(.degrees(fallen ? p.spin : 0))
                        .position(x: p.x * geo.size.width + (fallen ? p.drift : 0),
                                  y: fallen ? geo.size.height + 40 : -20)
                        .animation(.easeIn(duration: 2.2).delay(p.delay), value: fallen)
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .onChange(of: tick) { _, _ in burst() }
    }

    private func burst() {
        let colors: [Color] = [Color(hex: 0xF14C4C), Color(hex: 0xCCA700), Color(hex: 0x89D185), Color(hex: 0x4FA3F7),
                               Color(hex: 0xB180D7), Color(hex: 0xF48771), Color(hex: 0x4EC9B0)]
        fallen = false
        pieces = (0..<90).map { _ in
            Piece(x: CGFloat.random(in: 0...1), color: colors.randomElement() ?? .white,
                  size: CGSize(width: CGFloat.random(in: 6...10), height: CGFloat.random(in: 10...16)),
                  spin: Double.random(in: 180...900), delay: Double.random(in: 0...0.6),
                  drift: CGFloat.random(in: -80...80))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fallen = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
            pieces = []
            fallen = false
        }
    }
}
