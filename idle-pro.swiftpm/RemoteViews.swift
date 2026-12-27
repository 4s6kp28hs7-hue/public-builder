import SwiftUI

// MARK: - Remote - SSH: the quick pick of the remote indicator, the questions, the key of the iPad

struct RemotePickerOverlay: View {
    @ObservedObject var remote: RemoteSession
    let onShowKey: () -> Void
    let onTerminal: () -> Void
    let onClose: () -> Void
    @State private var query = ""
    @State private var folderMode = false
    @State private var showLanguages = false
    @State private var path = ""
    @State private var subfolders: [String] = []
    @State private var loading = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
            VStack(spacing: 0) {
                TextField("", text: folderMode ? $path : $query, prompt: Text(placeholder).foregroundStyle(Color(hex: 0x989898)))
                    .agentField("remote.query", "Host (user@host) or remote folder", text: folderMode ? $path : $query, focus: { focused = true })
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(folderMode ? .default : .URL)
                    .focused($focused)
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
                    .padding(6)
                    .onSubmit(submit)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if folderMode {
                            folderRows
                        } else if remote.isConnected && showLanguages {
                            languageRows
                        } else if remote.isConnected {
                            connectedRows
                        } else {
                            hostRows
                        }
                    }
                }
                .frame(maxHeight: 400)
            }
            .frame(width: 600)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
            .quickInputPlace()
        }
        .onAppear {
            focused = true
            showLanguages = remote.pickLanguages && remote.isConnected
            remote.pickLanguages = false
        }
        .background {
            Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private var placeholder: String {
        if folderMode { return "Folder on the remote host" }
        if showLanguages { return "Languages on \(remote.connected?.host ?? "the computer") (a tap copies the path)" }
        return remote.isConnected ? "Select an option" : "Select configured SSH host or enter user@host"
    }

    // MARK: Not connected: the hosts

    @ViewBuilder private var hostRows: some View {
        if remote.isConnecting {
            row(.close, "Cancel Connection", remote.status ?? "") {
                onClose()
                remote.cancelConnecting()
            }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let typed = RemoteHost.parse(query)
        if let h = typed, !remote.hosts.contains(where: { $0.label == h.label }) {
            row(.add, "Connect to \(h.label)", "new host") { connect(h) }
        }
        ForEach(remote.hosts.filter { q.isEmpty || $0.label.lowercased().contains(q) }) { h in
            row(.remote, h.label, h.folder.isEmpty ? "" : h.folder) { connect(h) }
                .vsContextMenu(agent: "remote.host:" + h.label) { [VSMenuItem.item("Remove Host") { remote.forget(h) }] }
        }
        if typed == nil {
            row(.add, "Add New SSH Host…", "type user@host above (also user@host:port)") { focused = true }
        }
        row(.key, "Configure SSH Key…", "the public key of this iPad, for authorized_keys") {
            onClose()
            onShowKey()
        }
    }

    // MARK: Connected

    @ViewBuilder private var connectedRows: some View {
        row(.folderOpened, "Open Folder…", remote.folder ?? "") { startFolder() }
        row(.terminal, "New SSH Terminal", "vim, htop, tmux, Claude Code…") {
            onClose()
            onTerminal()
        }
        row(.refresh, "Refresh Remote Folder", "download what changed on the host") {
            onClose()
            Task { await remote.refreshFromRemote(quiet: false) }
        }
        row(.play, "Languages on This Computer…", languagesDetail) { showLanguages = true }
        row(.key, "Show the Public Key of this iPad…", "") {
            onClose()
            onShowKey()
        }
        row(.close, "Close Remote Connection", remote.connected?.label ?? "") {
            onClose()
            remote.disconnect()
        }
    }

    // MARK: The compilers and interpreters found there

    private var languagesDetail: String {
        if remote.detecting { return "looking…" }
        return remote.languages.prefix(8).map(\.0).joined(separator: ", ") + (remote.languages.count > 8 ? "…" : "")
    }

    @ViewBuilder private var languageRows: some View {
        row(.refresh, "Look Again", remote.detecting ? "looking…" : remote.os) { Task { await remote.detectTools() } }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        ForEach(remote.languages.filter { q.isEmpty || $0.0.lowercased().contains(q) }, id: \.0) { g in
            row(.check, g.0, g.1.map { $0.name + ($0.shortVersion.isEmpty ? "" : " " + $0.shortVersion) }.joined(separator: " · ")) {
                UIPasteboard.general.string = g.1.first?.path
                onClose()
            }
        }
        if remote.languages.isEmpty && !remote.detecting {
            row(.warning, "No Languages Found", "install one there (python3, gcc, node…) and look again") {
                Task { await remote.detectTools() }
            }
        }
    }

    // MARK: Open Folder…: a small browser of the remote folders

    @ViewBuilder private var folderRows: some View {
        row(.check, "OK", "open \(path)") { openTyped() }
        if loading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(VS.fg)
                Text("Loading…").font(.system(size: 13)).foregroundStyle(VS.descFg)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        } else {
            if path != "/" {
                row(.folder, "..", "") { browse((path as NSString).deletingLastPathComponent) }
            }
            ForEach(subfolders, id: \.self) { f in
                row(.folder, f, "") { browse(path == "/" ? "/" + f : path + "/" + f) }
            }
        }
    }

    private func row(_ icon: CI, _ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Codicon(icon, size: 16, color: VS.fg)
                Text(title).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                Text(detail).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("remote.row:" + title, title + (detail.isEmpty ? "" : " — " + detail), role: "item", action: action)
        .listRow(selected: false)
    }

    private func connect(_ h: RemoteHost) {
        onClose()
        remote.connect(h)
    }

    private func startFolder() {
        folderMode = true
        browse(remote.folder ?? "~")
    }

    private func browse(_ p: String) {
        loading = true
        Task {
            if let r = await remote.subfolders(of: p) {
                path = r.0
                subfolders = r.1
            } else {
                path = p
                subfolders = []
            }
            loading = false
        }
    }

    private func openTyped() {
        let p = path.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return }
        onClose()
        Task { await remote.openFolder(p) }
    }

    private func submit() {
        if folderMode { openTyped(); return }
        if remote.isConnected { return }
        if let h = RemoteHost.parse(query) {
            connect(h)
        } else if let first = remote.hosts.first(where: { $0.label.lowercased().contains(query.lowercased()) }) {
            connect(first)
        }
    }
}

// MARK: - A question while connecting (new host key, password)

struct RemoteQuestionOverlay: View {
    let question: RemoteQuestion
    @ObservedObject var remote: RemoteSession
    @State private var password = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Codicon(question.kind == .password ? .key : .warning, size: 16,
                            color: question.kind == .password ? VS.fg : VS.warningFg)
                    Text(question.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !question.message.isEmpty {
                    Text(question.message)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(VS.descFg)
                        .fixedSize(horizontal: false, vertical: true)
                        .copyMenu { question.message }
                }
                if question.kind == .password {
                    SecureField("", text: $password, prompt: Text("Password").foregroundStyle(Color(hex: 0x989898)))
                        .font(.system(size: 13)).foregroundStyle(VS.fg)
                        .focused($focused)
                        .padding(.horizontal, 6).frame(height: 28)
                        .background(VS.input)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
                        .onSubmit { question.reply(password) }
                    Toggle("Remember the password on this iPad (Keychain)", isOn: $remote.rememberPassword)
                        .font(.system(size: 12)).foregroundStyle(VS.fg)
                        .tint(VS.accent)
                }
                HStack {
                    Spacer()
                    VSButton(title: "Cancel", secondary: true) { question.reply(nil) }
                    VSButton(title: question.kind == .password ? "OK" : "Continue") {
                        question.reply(question.kind == .password ? password : "yes")
                    }
                }
            }
            .padding(16)
            .frame(width: 520)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.4), radius: 16, y: 6)
        }
        .onAppear { if question.kind == .password { focused = true } }
    }
}

// MARK: - The public key of this iPad (to put in ~/.ssh/authorized_keys)

struct RemoteKeyOverlay: View {
    let onClose: () -> Void
    @State private var copied: String?
    private let key = RemoteKeys.publicKeyLine

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().onTapGesture(perform: onClose)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Codicon(.key, size: 16, color: VS.fg)
                    Text("SSH key of this iPad").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                    Spacer()
                    ActionButton(icon: .close, help: "Close", action: onClose)
                }
                Text("Connect without typing the password: add this public key to ~/.ssh/authorized_keys on the remote computer (or run the command below there once). The private key never leaves the iPad.")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg)
                    .fixedSize(horizontal: false, vertical: true)
                Text(key)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(VS.fg)
                    .copyMenu { key }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(VS.input, in: RoundedRectangle(cornerRadius: 4))
                HStack {
                    if let c = copied {
                        Text(c).font(.system(size: 12)).foregroundStyle(VS.descFg)
                    }
                    Spacer()
                    VSButton(title: "Copy Install Command", secondary: true) {
                        UIPasteboard.general.string = RemoteKeys.installCommand
                        copied = "Command copied"
                    }
                    VSButton(title: "Copy Public Key") {
                        UIPasteboard.general.string = key
                        copied = "Key copied"
                    }
                }
            }
            .padding(16)
            .frame(width: 560)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.4), radius: 16, y: 6)
        }
    }
}
