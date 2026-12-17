import SwiftUI

// MARK: - "Select Interpreter" quick pick (like the Python extension of VS Code)
// Opened from the Python version in the status bar or from the Command Palette.
// Installed versions are chosen with one click; the others are downloaded here, without opening Settings.

extension Notification.Name {
    static let selectInterpreter = Notification.Name("wb.selectInterpreter")
}

struct InterpreterPicker: View {
    let onOpenSettings: () -> Void
    let onClose: () -> Void
    @ObservedObject private var store = PythonStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    @State private var selected = 0

    private var versions: [PyVersion] { PythonStore.catalog }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                card
                    .frame(width: min(600, geo.size.width - 24))
                    .padding(.top, VS.titleBarHeight + 1)
            }
        }
        .onAppear {
            selected = versions.firstIndex { $0.id == settings.pythonVersion } ?? 0
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            // title of the quick pick
            Text("Select Interpreter")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(VS.fg)
                .frame(maxWidth: .infinity)
                .frame(height: 26)
            // the box with the current choice (like the input of a quick pick)
            HStack(spacing: 6) {
                Text("Selected Interpreter: Python \(store.active.python) (Pyodide \(store.active.id))")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(hex: 0x989898))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
            .padding(.horizontal, 6).padding(.bottom, 4)

            VStack(spacing: 0) {
                ForEach(Array(versions.enumerated()), id: \.element.id) { pair in
                    row(pair.element, sel: pair.offset == selected)
                        .onHover { inside in if inside { selected = pair.offset } }
                        .onTapGesture { choose(pair.element) }
                        .agentControl("interpreter.version:" + pair.element.id,
                                      "Python \(pair.element.python) (Pyodide \(pair.element.id)) — "
                                        + (store.isInstalled(pair.element) ? (pair.element.id == settings.pythonVersion ? "current" : "installed: tap to use it")
                                                                          : "not installed: tap to download it"),
                                      role: "item", selected: pair.element.id == settings.pythonVersion) { choose(pair.element) }
                }
                Rectangle().fill(Color(hex: 0x3C3C3C)).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6)
                settingsRow
            }
            .padding(.bottom, 6)

            if let m = store.message {
                HStack(spacing: 6) {
                    Codicon(.error, size: 14, color: VS.errorFg)
                    Text(m).font(.system(size: 12)).foregroundStyle(VS.fg)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .background(Color(hex: 0x222222), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0x313131), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
        // keyboard: ↑ ↓ choose, Return confirms, Esc closes
        .background {
            Group {
                Button("") { selected = (selected - 1 + versions.count) % versions.count }
                    .keyboardShortcut(.upArrow, modifiers: [])
                Button("") { selected = (selected + 1) % versions.count }
                    .keyboardShortcut(.downArrow, modifiers: [])
                Button("") { if versions.indices.contains(selected) { choose(versions[selected]) } }
                    .keyboardShortcut(.defaultAction)
                Button("", action: onClose).keyboardShortcut(.cancelAction)
            }
            .opacity(0)
            .allowsHitTesting(false)
        }
    }

    private func row(_ v: PyVersion, sel: Bool) -> some View {
        let current = v.id == settings.pythonVersion
        let installed = store.isInstalled(v)
        let busy = store.busy.contains("v:" + v.id)
        return HStack(spacing: 8) {
            Group {
                if current { Codicon(.check, size: 16, color: sel ? Color.white : VS.fg) } else { Color.clear }
            }
            .frame(width: 16)
            Codicon(.python, size: 16, color: sel ? Color.white : Color(hex: 0x4DAAFC))
            Text("Python \(v.python)")
                .font(.system(size: 13))
                .foregroundStyle(sel ? Color.white : VS.fg)
            Text("Pyodide \(v.id) · \(v.note)")
                .font(.system(size: 12))
                .foregroundStyle(sel ? Color.white.opacity(0.8) : VS.descFg)
                .lineLimit(1)
            Spacer(minLength: 8)
            if busy {
                ProgressView().controlSize(.small).tint(VS.fg)
                Text("Downloading…").font(.system(size: 12)).foregroundStyle(sel ? Color.white : VS.descFg)
            } else if !installed {
                Codicon(.cloud, size: 14, color: sel ? Color.white : VS.descFg)
                Text("Download").font(.system(size: 12)).foregroundStyle(sel ? Color.white : VS.descFg)
            } else if current {
                Text("Current").font(.system(size: 12)).foregroundStyle(sel ? Color.white : VS.descFg)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 24)
        .background(sel ? VS.listActiveSel : Color.clear, in: RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(sel ? VS.accent : Color.clear, lineWidth: 1))
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
    }

    private var settingsRow: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 16)
            Codicon(.settingsGear, size: 16, color: VS.fg)
            Text("Manage versions and libraries in Settings…")
                .font(.system(size: 13))
                .foregroundStyle(VS.fg)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .frame(height: 24)
        .listRow(selected: false)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            onClose()
            onOpenSettings()
        }
        .agentControl("interpreter.settings", "Manage versions and libraries in Settings…") {
            onClose()
            onOpenSettings()
        }
    }

    // Installed: switch to it (Python reloads). Not installed: download it here.
    private func choose(_ v: PyVersion) {
        if store.busy.contains("v:" + v.id) { return }
        if store.isInstalled(v) {
            if settings.pythonVersion != v.id { settings.pythonVersion = v.id }
            onClose()
        } else {
            store.downloadVersion(v)
        }
    }
}
