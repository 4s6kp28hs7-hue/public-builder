import SwiftUI

// MARK: - The Source Control view (⌃⇧G), like VS Code with GitHub

struct SourceControlPanel: View {
    @ObservedObject var ws: Workspace
    @ObservedObject var git: GitStore
    @ObservedObject var account = GitAccount.shared
    let onOpen: (String) -> Void
    let onDiff: (GitChange) -> Void
    let onClone: () -> Void
    var onQuickPick: (GitQuickPick) -> Void = { _ in }       // branches and stashes
    var onPatch: (GitPatch) -> Void = { _ in }               // a file of a commit of the GRAPH
    var onPullRequest: () -> Void = {}

    @Environment(\.openURL) private var openURL
    @State private var stagedOpen = true
    @State private var token = ""
    @State private var changesOpen = true
    @State private var outgoingOpen = true
    @State private var publishing = false
    @State private var repoName = ""
    @State private var isPrivate = true
    @State private var confirmDisconnect = false
    @FocusState private var messageFocused: Bool

    var body: some View {
        Group {
            if !account.isSignedIn {
                signIn
            } else if let l = git.link {
                repository(l)
            } else {
                notLinked
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .confirmationDialog("Disconnect this folder from GitHub?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { git.disconnect() }
        } message: {
            Text("The files stay here; commits not synced yet are lost.")
        }
    }

    // MARK: Sign in

    private var signIn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Sign in to GitHub to clone your repositories, commit and sync your exercises with the computer.")
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .fixedSize(horizontal: false, vertical: true)
                step("1", "Create a token on GitHub (the page opens with the right permissions: repo, gist). Press \"Generate token\" at the bottom and copy it.")
                VSButton(title: "Create Token on GitHub", wide: true, secondary: true) { openURL(GitAccount.tokenPage) }
                step("2", "Paste it here. It's kept in the iPad's Keychain.")
                SecureField("", text: $token, prompt: Text("ghp_…").foregroundStyle(Color(hex: 0x989898)))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                    .onSubmit { signInNow() }
                VSButton(title: account.signingIn ? "Signing in…" : "Sign in to GitHub", wide: true,
                         enabled: !account.signingIn && !token.isEmpty) { signInNow() }
                if let e = account.error {
                    Text(e).font(.system(size: 12)).foregroundStyle(VS.errorFg)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(n).font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white)
                .frame(width: 18, height: 18).background(VS.accent, in: Circle())
            Text(text).font(.system(size: 12)).foregroundStyle(VS.descFg)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private func signInNow() {
        let t = token
        Task {
            if await account.signIn(token: t) { token = "" }
        }
    }

    // MARK: Folder not connected

    private var notLinked: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("The folder currently open isn't connected to GitHub. You can download a repository, or publish this folder as a new one.")
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .fixedSize(horizontal: false, vertical: true)
                VSButton(title: "Clone Repository", wide: true, enabled: git.busy == nil, action: onClone)
                if publishing {
                    publishForm
                } else {
                    VSButton(title: "Publish to GitHub", wide: true, secondary: true, enabled: git.busy == nil) {
                        repoName = ws.folderTitle == "Local" ? "esercizi-python" : ws.folderTitle
                        publishing = true
                    }
                }
                if let b = git.busy { busyRow(b) }
                let cloned = Workspace.clonedRepos()
                if !cloned.isEmpty {
                    Text("REPOSITORIES ON THIS IPAD")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(VS.descFg)
                        .padding(.top, 10)
                    ForEach(cloned, id: \.self) { name in
                        Button {
                            ws.openRepoFolder(name)
                            git.attach(ws)
                        } label: {
                            HStack(spacing: 6) {
                                Codicon(.repo, size: 16, color: VS.fg)
                                Text(name).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(height: VS.rowHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .agentControl("scm.clonedRepo:" + name, "Open the repository \(name) (on this iPad)") {
                            ws.openRepoFolder(name)
                            git.attach(ws)
                        }
                    }
                }
                accountRow.padding(.top, 10)
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    private var publishForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Repository name").font(.system(size: 12)).foregroundStyle(VS.descFg)
            TextField("", text: $repoName)
                .agentField("scm.repoName", "Name of the new GitHub repository", text: $repoName)
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal, 6).frame(height: 26)
                .background(VS.input)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
            Toggle(isOn: $isPrivate) {
                HStack(spacing: 6) {
                    Codicon(isPrivate ? .lock : .unlock, size: 14, color: VS.fg)
                    Text(isPrivate ? "Private repository" : "Public repository")
                        .font(.system(size: 13)).foregroundStyle(VS.fg)
                }
            }
            .tint(VS.accent)
            .agentToggle("scm.private", "Private repository", isOn: $isPrivate)
            HStack(spacing: 8) {
                VSButton(title: "Publish", wide: true, enabled: git.busy == nil && !repoName.isEmpty) {
                    let n = repoName, p = isPrivate
                    publishing = false
                    Task { await git.publish(ws, name: n, isPrivate: p) }
                }
                VSButton(title: "Cancel", secondary: true) { publishing = false }
            }
        }
        .padding(10)
        .background(VS.widget, in: RoundedRectangle(cornerRadius: 4))
    }

    private var accountRow: some View {
        HStack(spacing: 6) {
            Codicon(.github, size: 16, color: VS.fg)
            Text(account.login).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            Spacer(minLength: 0)
            ActionButton(icon: .signOut, help: "Sign Out") { account.signOut() }
        }
    }

    private func busyRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(VS.fg)
            Text(text).font(.system(size: 12)).foregroundStyle(VS.descFg)
        }
        .padding(.vertical, 4)
    }

    // MARK: Connected repository

    private func repository(_ l: GitLink) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                messageBox(l)
                mainButton(l)
                if let b = git.busy { busyRow(b).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 0) {
                    let staged = git.stagedChanges
                    let unstaged = git.unstagedChanges
                    if !staged.isEmpty {
                        SectionHeader(title: "STAGED CHANGES", open: $stagedOpen) {
                            ActionButton(icon: .remove, help: "Unstage All Changes") { git.unstage(staged.map(\.path)) }
                        }
                        .overlay(alignment: .trailing) { countBadge(staged.count).padding(.trailing, 10) }
                        if stagedOpen {
                            ForEach(staged) { c in changeRow(c, staged: true) }
                        }
                    }
                    SectionHeader(title: "CHANGES", open: $changesOpen, border: !staged.isEmpty) {
                        ActionButton(icon: .refresh, help: "Refresh") { git.refreshStatus(ws) }
                        if !unstaged.isEmpty {
                            ActionButton(icon: .add, help: "Stage All Changes") { git.stage(unstaged.map(\.path)) }
                        }
                    }
                    .overlay(alignment: .trailing) { countBadge(unstaged.count).padding(.trailing, 10) }
                    if changesOpen {
                        if git.changes.isEmpty {
                            Text("No changes since the last commit.")
                                .font(.system(size: 12)).foregroundStyle(VS.descFg)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 22).frame(height: VS.rowHeight)
                        }
                        ForEach(unstaged) { c in changeRow(c, staged: false) }
                    }
                    if !l.pending.isEmpty {
                        SectionHeader(title: "OUTGOING", open: $outgoingOpen, border: true) { EmptyView() }
                            .overlay(alignment: .trailing) { countBadge(l.pending.count).padding(.trailing, 10) }
                        if outgoingOpen {
                            ForEach(l.pending.reversed()) { c in commitRow(c) }
                        }
                    }
                    GitGraphSection(git: git, onPatch: onPatch)
                }
            }
            .frame(maxHeight: .infinity)
            repoFooter(l)
        }
    }

    private func messageBox(_ l: GitLink) -> some View {
        TextField("", text: $git.message,
                  prompt: Text("Message (⌘⏎ to commit on '\(l.branch)')").foregroundStyle(Color(hex: 0x989898)),
                  axis: .vertical)
            .agentField("scm.message", "Commit message", text: $git.message, focus: { messageFocused = true })
            .font(.system(size: 13))
            .foregroundStyle(VS.fg)
            .lineLimit(1...6)
            .focused($messageFocused)
            .padding(.horizontal, 6).padding(.vertical, 5)
            .frame(minHeight: 28)
            .background(VS.input)
            .overlay(RoundedRectangle(cornerRadius: 2)
                .stroke(messageFocused ? VS.accent : VS.inputBorder, lineWidth: 1))
            .background {
                Button("") { git.commit(ws) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .opacity(0).allowsHitTesting(false)
            }
    }

    // "✓ Commit" when there are changes, "Sync Changes 1↑" when there is something to send or receive
    @ViewBuilder private func mainButton(_ l: GitLink) -> some View {
        let canSync = git.outgoing > 0 || (git.incoming ?? 0) > 0
        if git.changes.isEmpty && canSync {
            SCMButton(icon: .sync, title: "Sync Changes \(syncCounts)", enabled: git.busy == nil) {
                Task { await git.sync(ws) }
            }
            .agentControl("scm.syncButton", "Sync Changes \(syncCounts) (push and pull)", enabled: git.busy == nil, sensitive: true) {
                Task { await git.sync(ws) }
            }
        } else {
            SCMButton(icon: .check, title: "Commit", enabled: git.busy == nil && !git.changes.isEmpty) {
                git.commit(ws)
            }
            .agentControl("scm.commitButton", "Commit", enabled: git.busy == nil && !git.changes.isEmpty) { git.commit(ws) }
        }
    }

    private var syncCounts: String {
        var parts: [String] = []
        if let i = git.incoming, i > 0 { parts.append("\(i)↓") }
        if git.outgoing > 0 { parts.append("\(git.outgoing)↑") }
        return parts.joined(separator: " ")
    }

    private func countBadge(_ n: Int) -> some View {
        Text("\(n)")
            .font(.system(size: 11))
            .foregroundStyle(VS.fg)
            .padding(.horizontal, 6)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color(hex: 0x616161), in: Capsule())
            .opacity(n > 0 ? 1 : 0)
            .allowsHitTesting(false)
    }

    private func changeRow(_ c: GitChange, staged: Bool) -> some View {
        let name = Workspace.displayName(c.path)
        let folder = Workspace.parent(c.path)
        return SCMChangeRow(name: name, folder: folder, kind: c.kind, path: c.path,
                            onTap: { onDiff(c) },
                            onOpen: { onOpen(c.path) },
                            onDiscard: { git.discard(c, ws) },
                            stageIcon: staged ? .remove : .add,
                            stageHelp: staged ? "Unstage Changes" : "Stage Changes",
                            onStage: { if staged { git.unstage([c.path]) } else { git.stage([c.path]) } })
            .agentControl("scm.change:" + c.path, name + " (" + String(describing: c.kind) + (staged ? ", staged" : "") + ") — open its changes",
                          role: "item") { onDiff(c) }
            .agentControl("scm.change:" + c.path + (staged ? "/unstage" : "/stage"),
                          (staged ? "Unstage " : "Stage ") + name) {
                if staged { git.unstage([c.path]) } else { git.stage([c.path]) }
            }
            .vsContextMenu(agent: "scm.change:" + c.path) {
                var m: [VSMenuItem] = []
                m.append(.item("Open Changes") { onDiff(c) })
                if c.kind != .deleted { m.append(.item("Open File") { onOpen(c.path) }) }
                m.append(.separator)
                if staged {
                    m.append(.item("Unstage Changes") { git.unstage([c.path]) })
                } else {
                    m.append(.item("Stage Changes") { git.stage([c.path]) })
                }
                m.append(.item(c.kind == .added ? "Delete File" : "Discard Changes") { git.discard(c, ws) })
                return m
            }
    }

    private func commitRow(_ c: PendingCommit) -> some View {
        HStack(spacing: 6) {
            Codicon(.gitCommit, size: 16, color: VS.fg)
            Text(c.message).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            Spacer(minLength: 4)
            Text(RelativeTime.short(c.date)).font(.system(size: 12)).foregroundStyle(VS.descFg)
        }
        .padding(.leading, 22).padding(.trailing, 12)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .vsContextMenu(agent: "scm.commit:" + c.message) {
            var m: [VSMenuItem] = []
            if c.id == git.link?.pending.last?.id {
                m.append(.item("Undo Last Commit") { git.undoLastCommit(ws) })
            }
            m.append(.item("Sync Changes") { Task { await git.sync(ws) } })
            return m
        }
    }

    private func syncedLabel(_ d: Date) -> String {
        let s = RelativeTime.short(d)
        return s == "now" ? "Synced just now" : "Synced \(s) ago"
    }
    
    private func repoFooter(_ l: GitLink) -> some View {
        HStack(spacing: 4) {
            Codicon(.repo, size: 14, color: VS.descFg)
            VStack(alignment: .leading, spacing: 1) {
                Text(l.fullName).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
                Text(l.lastSync.map(syncedLabel) ?? "Never synced")
                    .font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            Spacer(minLength: 0)
            ActionButton(icon: .linkExternal, help: "Open on GitHub") {
                if let u = l.webURL { openURL(u) }
            }
            MenuButton(id: "scm.more", alignRight: true, agentLabel: "More Actions… of Source Control", items: {
                var m: [VSMenuItem] = []
                let free = git.busy == nil
                m.append(.item("Pull", enabled: free) { Task { await git.pull(ws) } })
                m.append(.item("Push", enabled: free) { Task { await git.push(ws) } })
                m.append(.item("Sync", enabled: free) { Task { await git.sync(ws) } })
                m.append(.item("Fetch (Check for Changes on GitHub)") { Task { await git.checkRemote() } })
                m.append(.separator)
                m.append(.item("Commit Staged", enabled: free && !git.stagedChanges.isEmpty) { git.commit(ws) })
                m.append(.item("Commit (Amend)", enabled: free && !l.pending.isEmpty) { git.commit(ws, amend: true) })
                m.append(.item("Undo Last Commit", enabled: !l.pending.isEmpty) { git.undoLastCommit(ws) })
                m.append(.separator)
                m.append(.item("Checkout to…", enabled: free) { onQuickPick(.checkout) })
                m.append(.item("Create Branch…", enabled: free) { onQuickPick(.checkout) })
                m.append(.item("Merge Branch…", enabled: free) { onQuickPick(.merge) })
                m.append(.item("Delete Branch…", enabled: free) { onQuickPick(.deleteBranch) })
                m.append(.item("Create Pull Request…", enabled: free) { onPullRequest() })
                m.append(.separator)
                let hasChanges = !git.changes.isEmpty
                let hasStash = !git.stashes.isEmpty
                m.append(.item("Stash", enabled: hasChanges) { git.stash(ws, includeUntracked: false) })
                m.append(.item("Stash (Include Untracked)", enabled: hasChanges) { git.stash(ws, includeUntracked: true) })
                m.append(.item("Apply Latest Stash", enabled: hasStash) { git.applyStash(0, pop: false, ws) })
                m.append(.item("Pop Latest Stash", enabled: hasStash) { git.applyStash(0, pop: true, ws) })
                m.append(.item("Pop Stash…", enabled: hasStash) { onQuickPick(.popStash) })
                m.append(.item("Apply Stash…", enabled: hasStash) { onQuickPick(.applyStash) })
                m.append(.item("Drop Stash…", enabled: hasStash) { onQuickPick(.dropStash) })
                m.append(.separator)
                m.append(.item("Clone Repository…") { onClone() })
                m.append(.item("Disconnect from GitHub…") { confirmDisconnect = true })
                m.append(.item("Sign Out of GitHub") { account.signOut() })
                return m
            }) { open in
                Codicon(.ellipsis, size: 16)
                    .frame(width: 22, height: 22)
                    .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 6)
        .overlay(alignment: .top) { VS.border.frame(height: 1) }
    }
}

// The big blue button of Source Control
struct SCMButton: View {
    let icon: CI
    let title: String
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Codicon(icon, size: 16, color: Color.white)
                Text(title).font(.system(size: 13)).foregroundStyle(Color.white).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(hover ? VS.accentHover : VS.accent, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .onHover { hover = $0 }
    }
}

// A changed file: name, folder, the actions on hover and the letter M / U / D
struct SCMChangeRow: View {
    let name: String
    let folder: String
    let kind: GitChangeKind
    let path: String
    let onTap: () -> Void
    let onOpen: () -> Void
    let onDiscard: () -> Void
    var stageIcon: CI = .add
    var stageHelp = "Stage Changes"
    var onStage: (() -> Void)? = nil
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            FileIcon(path: path)
            Text(name)
                .font(.system(size: 13))
                .foregroundStyle(kind.color)
                .strikethrough(kind == .deleted, color: kind.color)
                .lineLimit(1)
            if !folder.isEmpty {
                Text(folder).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            Spacer(minLength: 4)
            if hover {
                if kind != .deleted {
                    ActionButton(icon: .goToFile, help: "Open File", action: onOpen)
                }
                ActionButton(icon: .discard, help: kind == .added ? "Delete File" : "Discard Changes", action: onDiscard)
                if let s = onStage { ActionButton(icon: stageIcon, help: stageHelp, action: s) }
            }
            Text(kind.rawValue)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(kind.color)
                .frame(width: 14)
                .help(kind.title)
        }
        .padding(.leading, 22).padding(.trailing, 12)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .onTapGesture(perform: onTap)
        .onHover { hover = $0 }
    }
}

// MARK: - Diff of a change (last commit ↔ the file now)

struct GitDiffOverlay: View {
    let change: GitChange
    let old: String
    let new: String
    let onOpen: () -> Void
    let onDiscard: () -> Void
    let onClose: () -> Void
    @State private var lines: [DiffLine] = []

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                VStack(spacing: 0) {
                    header
                    VS.border.frame(height: 1)
                    GeometryReader { g in
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(lines) { l in row(l) }
                            }
                            .padding(.vertical, 6)
                            .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .topLeading)
                        }
                    }
                }
                .frame(width: max(300, min(geo.size.width - 24, 1200)),
                       height: max(300, geo.size.height - 24))
                .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear {
            let a = old.isEmpty ? [] : old.components(separatedBy: "\n")
            let b = new.isEmpty ? [] : new.components(separatedBy: "\n")
            lines = LineDiff.diff(a, b)
        }
        .background {
            Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    // "main.py (Working Tree)" like the diff editor of VS Code
    private var header: some View {
        HStack(spacing: 6) {
            Codicon(.gitCompare, size: 16, color: VS.fg)
            Text("\(Workspace.displayName(change.path)) (\(change.kind == .deleted ? "Deleted" : "Working Tree"))")
                .font(.system(size: 13))
                .foregroundStyle(VS.tabActiveFg)
                .lineLimit(1)
            Text(change.kind.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(change.kind.color)
            Spacer(minLength: 8)
            let added = lines.filter { $0.kind == .added }.count
            let removed = lines.filter { $0.kind == .removed }.count
            Text("+\(added)").font(.system(size: 12)).foregroundStyle(Color(hex: 0x89D185))
            Text("−\(removed)").font(.system(size: 12)).foregroundStyle(Color(hex: 0xF48771))
            if change.kind != .deleted {
                ActionButton(icon: .goToFile, help: "Open File", action: onOpen).padding(.leading, 6)
            }
            ActionButton(icon: .discard, help: change.kind == .added ? "Delete File" : "Discard Changes", action: onDiscard)
            ActionButton(icon: .close, help: "Close (Esc)", action: onClose)
        }
        .padding(.horizontal, 12)
        .frame(height: VS.tabHeight)
        .background(VS.tabsBar)
    }

    private func row(_ l: DiffLine) -> some View {
        let bg: Color
        let mark: String
        switch l.kind {
        case .same: bg = .clear; mark = " "
        case .removed: bg = Color(hex: 0xFF0000).opacity(0.2); mark = "−"
        case .added: bg = Color(hex: 0x9BB955).opacity(0.2); mark = "+"
        }
        return HStack(spacing: 0) {
            Text(l.old.map(String.init) ?? "")
                .frame(width: 40, alignment: .trailing)
                .foregroundStyle(Color(uiColor: VS.lineNumber))
            Text(l.new.map(String.init) ?? "")
                .frame(width: 40, alignment: .trailing)
                .foregroundStyle(Color(uiColor: VS.lineNumber))
            Text(mark).frame(width: 24).foregroundStyle(VS.fg)
            Text(l.text.isEmpty ? " " : l.text)
                .foregroundStyle(Color(hex: SyntaxTheme.current.text))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 16)
        }
        .font(MonoFont.font(13))
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .background(bg)
    }
}

// MARK: - Clone: the list of the account's repositories

struct RepoPickerOverlay: View {
    let onPick: (GitHubRepo) -> Void
    let onClose: () -> Void
    @State private var repos: [GitHubRepo] = []
    @State private var loading = true
    @State private var error: String?
    @State private var query = ""
    @FocusState private var focused: Bool

    private var shown: [GitHubRepo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? repos : repos.filter { $0.fullName.lowercased().contains(q) }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
            VStack(spacing: 0) {
                TextField("", text: $query, prompt: Text("Select a repository to clone").foregroundStyle(Color(hex: 0x989898)))
                    .agentField("repoPicker.query", "Select a repository to clone", text: $query, submit: { if let r = shown.first { onPick(r) } }, focus: { focused = true })
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
                    .padding(6)
                    .onSubmit { if let r = shown.first { onPick(r) } }
                if loading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(VS.fg)
                        Text("Loading your repositories…").font(.system(size: 13)).foregroundStyle(VS.descFg)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                } else if let e = error {
                    Text(e).font(.system(size: 13)).foregroundStyle(VS.errorFg)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(shown) { r in repoRow(r) }
                            if shown.isEmpty {
                                Text("No repositories found").font(.system(size: 13)).foregroundStyle(VS.descFg)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            }
                        }
                    }
                    .frame(maxHeight: 400)
                }
            }
            .frame(width: 600)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
            .padding(.top, VS.titleBarHeight + 4)
        }
        .task {
            focused = true
            guard let api = GitAccount.shared.api else { error = "Sign in to GitHub first."; loading = false; return }
            do {
                repos = try await api.repos()
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
        .background {
            Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private func repoRow(_ r: GitHubRepo) -> some View {
        Button { onPick(r) } label: {
            HStack(spacing: 8) {
                Codicon(r.isPrivate ? .lock : .repo, size: 16, color: VS.fg)
                Text(r.fullName).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                if !r.description.isEmpty {
                    Text(r.description).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRow(selected: false)
        .agentControl("repoPicker.repo:" + r.fullName, "Repository \(r.fullName)\(r.isPrivate ? " (private)" : "")") { onPick(r) }
    }
}
