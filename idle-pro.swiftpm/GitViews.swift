import SwiftUI

// MARK: - Git: branch and stash pickers, the GRAPH of commits, patches, Pull Requests

// What the quick pick at the top of the window is choosing (like VS Code's Git commands)
enum GitQuickPick: String, Identifiable {
    case checkout, merge, deleteBranch, applyStash, popStash, dropStash
    var id: String { rawValue }

    var placeholder: String {
        switch self {
        case .checkout: return "Select a branch to checkout, or type a name to create a new one"
        case .merge: return "Select a branch to merge into the current branch"
        case .deleteBranch: return "Select a branch to delete"
        case .applyStash: return "Pick a stash to apply"
        case .popStash: return "Pick a stash to pop"
        case .dropStash: return "Pick a stash to drop"
        }
    }

    var isStash: Bool { self == .applyStash || self == .popStash || self == .dropStash }
}

struct GitPatch: Identifiable {
    let id = UUID()
    let title: String
    let patch: String
}

struct GitQuickPickOverlay: View {
    let kind: GitQuickPick
    @ObservedObject var git: GitStore
    @ObservedObject var ws: Workspace
    let onClose: () -> Void
    @State private var query = ""
    @State private var loading = false
    @FocusState private var focused: Bool

    private var current: String { git.link?.branch ?? "" }

    private var branchRows: [GitHubBranch] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = git.branches.filter { b in
            switch kind {
            case .merge, .deleteBranch: return b.name != current
            default: return true
            }
        }
        return q.isEmpty ? list : list.filter { $0.name.lowercased().contains(q) }
    }

    private var stashRows: [(Int, GitStash)] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return git.stashes.enumerated().map { ($0.offset, $0.element) }
            .filter { q.isEmpty || $0.1.message.lowercased().contains(q) }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
            VStack(spacing: 0) {
                TextField("", text: $query, prompt: Text(kind.placeholder).foregroundStyle(Color(hex: 0x989898)))
                    .agentField("gitPick.query", kind.placeholder, text: $query, submit: submit, focus: { focused = true })
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .padding(.horizontal, 6).frame(height: 26)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
                    .padding(6)
                    .onSubmit(submit)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if kind.isStash {
                            ForEach(stashRows, id: \.1.id) { pair in
                                row(icon: .gitStash, title: "stash@{\(pair.0)}: " + pair.1.message,
                                    detail: RelativeTime.short(pair.1.date)) { pickStash(pair.0) }
                            }
                            if stashRows.isEmpty { empty("There are no stashes in this repository.") }
                        } else {
                            if kind == .checkout { createRows }
                            if loading && git.branches.isEmpty {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small).tint(VS.fg)
                                    Text("Loading branches…").font(.system(size: 13)).foregroundStyle(VS.descFg)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            }
                            ForEach(branchRows) { b in
                                row(icon: .gitBranch, title: b.name,
                                    detail: (b.name == current ? "current · " : "") + String(b.sha.prefix(7))) {
                                    pickBranch(b.name)
                                }
                            }
                            if !loading && branchRows.isEmpty && kind != .checkout {
                                empty("No other branches.")
                            }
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
        .task {
            focused = true
            if !kind.isStash {
                loading = true
                await git.loadBranches()
                loading = false
            }
        }
        .background {
            Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    // "+ Create new branch…" (with the typed name)
    @ViewBuilder private var createRows: some View {
        let name = GitStore.cleanBranchName(query)
        let exists = git.branches.contains { $0.name == name }
        if !name.isEmpty && !exists {
            row(icon: .add, title: "Create new branch '\(name)'", detail: "from \(current)") { create(name) }
        } else if name.isEmpty {
            row(icon: .add, title: "Create new branch…", detail: "type its name above") { focused = true }
        }
    }

    private func row(icon: CI, title: String, detail: String, action: @escaping () -> Void) -> some View {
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
        .agentControl("gitPick.row:" + title, title + (detail.isEmpty ? "" : " — " + detail), role: "item", action: action)
        .listRow(selected: false)
    }

    private func empty(_ t: String) -> some View {
        Text(t).font(.system(size: 13)).foregroundStyle(VS.descFg)
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
    }

    private func submit() {
        if kind.isStash {
            if let first = stashRows.first { pickStash(first.0) }
            return
        }
        let name = GitStore.cleanBranchName(query)
        if kind == .checkout, !name.isEmpty, !git.branches.contains(where: { $0.name == name }) {
            create(name)
        } else if let b = branchRows.first {
            pickBranch(b.name)
        }
    }

    private func create(_ name: String) {
        onClose()
        Task { await git.createBranch(name, ws) }
    }

    private func pickBranch(_ name: String) {
        onClose()
        switch kind {
        case .checkout: Task { await git.checkout(name, ws) }
        case .merge: Task { await git.merge(name, ws) }
        case .deleteBranch: Task { await git.deleteBranch(name) }
        default: break
        }
    }

    private func pickStash(_ i: Int) {
        onClose()
        switch kind {
        case .applyStash: git.applyStash(i, pop: false, ws)
        case .popStash: git.applyStash(i, pop: true, ws)
        case .dropStash: git.dropStash(i)
        default: break
        }
    }
}

// MARK: - GRAPH: the commits of the branch (the ones of the iPad not synced yet on top)

struct GitGraphSection: View {
    @ObservedObject var git: GitStore
    let onPatch: (GitPatch) -> Void
    @State private var open = true
    @State private var expanded: String?
    @State private var files: [String: [GitHubCommitFile]] = [:]

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(title: "GRAPH", open: $open, border: true) {
                ActionButton(icon: .refresh, help: "Refresh") { Task { await git.loadHistory() } }
            }
            if open, let l = git.link {
                let pending = Array(l.pending.reversed())
                ForEach(Array(pending.enumerated()), id: \.element.id) { pair in
                    let c = pair.element
                    node(title: c.message, detail: "You · " + RelativeTime.short(c.date),
                         first: pair.offset == 0, last: git.history.isEmpty && pair.offset == pending.count - 1,
                         local: true, pills: pair.offset == 0 ? [(l.branch, false)] : [])
                }
                if git.historyLoading && git.history.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(VS.fg)
                        Text("Loading history…").font(.system(size: 12)).foregroundStyle(VS.descFg)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 22).frame(height: VS.rowHeight)
                }
                ForEach(Array(git.history.enumerated()), id: \.element.id) { pair in
                    let c = pair.element
                    var pills: [(String, Bool)] = []
                    if pair.offset == 0 {
                        if pending.isEmpty { pills.append((l.branch, false)) }
                        pills.append(("origin/" + l.branch, true))
                    }
                    return AnyView(VStack(spacing: 0) {
                        node(title: c.title, detail: c.author + (c.date.map { " · " + RelativeTime.short($0) } ?? ""),
                             first: pending.isEmpty && pair.offset == 0, last: pair.offset == git.history.count - 1,
                             local: false, pills: pills, merge: c.parents.count > 1)
                            .contentShape(Rectangle())
                            .onTapGesture { toggle(c.id) }
                            .agentControl("gitHistory.commit:" + String(c.id.prefix(7)), c.title + " — " + c.author + " (tap: show its files)",
                                          role: "item") { toggle(c.id) }
                            .vsContextMenu(agent: "gitHistory.commit:" + String(c.id.prefix(7))) {
                                [VSMenuItem.item("Copy Commit ID") { UIPasteboard.general.string = c.id },
                                 VSMenuItem.item("Copy Commit Message") { UIPasteboard.general.string = c.message }]
                            }
                        if expanded == c.id { commitFiles(c) }
                    })
                }
                if !git.historyLoading && git.history.isEmpty && l.pending.isEmpty {
                    Text("No commits yet.")
                        .font(.system(size: 12)).foregroundStyle(VS.descFg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 22).frame(height: VS.rowHeight)
                }
            }
        }
        .task(id: (git.link?.branch ?? "") + (git.link?.commit ?? "")) { await git.loadHistory() }
    }

    private func toggle(_ sha: String) {
        if expanded == sha { expanded = nil; return }
        expanded = sha
        if files[sha] == nil {
            Task { files[sha] = await git.files(of: sha) }
        }
    }

    // A dot on the line of the branch, the message, the author and when
    private func node(title: String, detail: String, first: Bool, last: Bool, local: Bool,
                      pills: [(String, Bool)], merge: Bool = false) -> some View {
        let lane = Color(hex: 0x4FA3F7)
        return HStack(spacing: 6) {
            ZStack {
                VStack(spacing: 0) {
                    Rectangle().fill(first ? Color.clear : lane).frame(width: 2)
                    Rectangle().fill(last ? Color.clear : lane).frame(width: 2)
                }
                Circle()
                    .strokeBorder(lane, lineWidth: 2)
                    .background(Circle().fill(local ? VS.sideBar : lane))
                    .frame(width: merge ? 11 : 9, height: merge ? 11 : 9)
            }
            .frame(width: 14, height: VS.rowHeight)
            Text(title).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            ForEach(pills, id: \.0) { p in
                HStack(spacing: 3) {
                    Codicon(p.1 ? .cloud : .gitBranch, size: 11, color: Color.white)
                    Text(p.0).font(.system(size: 11)).foregroundStyle(Color.white).lineLimit(1)
                }
                .padding(.horizontal, 5).frame(height: 16)
                .background((p.1 ? Color(hex: 0xB180D7) : lane).opacity(0.85), in: Capsule())
            }
            Text(detail).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 16).padding(.trailing, 10)
        .frame(height: VS.rowHeight)
    }

    @ViewBuilder private func commitFiles(_ c: GitHubCommitInfo) -> some View {
        if let list = files[c.id] {
            ForEach(list) { f in
                Button {
                    onPatch(GitPatch(title: "\(Workspace.displayName(f.path)) (\(c.short))",
                                     patch: f.patch ?? "The changes of this file can't be shown (binary or too big)."))
                } label: {
                    HStack(spacing: 6) {
                        FileIcon(path: f.path)
                        Text(Workspace.displayName(f.path)).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                        let folder = Workspace.parent(f.path)
                        if !folder.isEmpty {
                            Text(folder).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text("+\(f.additions)").font(.system(size: 11)).foregroundStyle(Color(hex: 0x89D185))
                        Text("−\(f.deletions)").font(.system(size: 11)).foregroundStyle(Color(hex: 0xF48771))
                        Text(f.letter).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(f.letter == "A" ? GitChangeKind.added.color
                                             : f.letter == "D" ? GitChangeKind.deleted.color : GitChangeKind.modified.color)
                            .frame(width: 14)
                    }
                    .padding(.leading, 44).padding(.trailing, 12)
                    .frame(height: VS.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRow(selected: false)
                .agentControl("gitHistory.file:" + c.short + ":" + f.path, f.path + " (+\(f.additions) −\(f.deletions)): show its changes",
                              role: "item") {
                    onPatch(GitPatch(title: "\(Workspace.displayName(f.path)) (\(c.short))",
                                     patch: f.patch ?? "The changes of this file can't be shown (binary or too big)."))
                }
            }
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(VS.fg)
                Text("Loading files…").font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 44).frame(height: VS.rowHeight)
        }
    }
}

// MARK: - The changes of a file in a commit (unified diff, like the diff editor inline)

struct GitPatchOverlay: View {
    let patch: GitPatch
    let onClose: () -> Void

    private struct Row: Identifiable {
        let id: Int
        let old: Int?
        let new: Int?
        let text: String
        let kind: Character        // " ", "+", "-", "@"
    }

    private var rows: [Row] {
        var out: [Row] = []
        var o = 0, n = 0
        for (i, line) in patch.patch.components(separatedBy: "\n").enumerated() {
            if line.hasPrefix("@@") {
                // @@ -12,7 +12,9 @@
                let parts = line.split(separator: " ")
                if parts.count > 2 {
                    o = Int(parts[1].dropFirst().split(separator: ",").first ?? "") ?? 0
                    n = Int(parts[2].dropFirst().split(separator: ",").first ?? "") ?? 0
                }
                out.append(Row(id: i, old: nil, new: nil, text: line, kind: "@"))
            } else if line.hasPrefix("+") {
                out.append(Row(id: i, old: nil, new: n, text: String(line.dropFirst()), kind: "+"))
                n += 1
            } else if line.hasPrefix("-") {
                out.append(Row(id: i, old: o, new: nil, text: String(line.dropFirst()), kind: "-"))
                o += 1
            } else if line.hasPrefix("\\") {
                continue                                  // \ No newline at end of file
            } else {
                out.append(Row(id: i, old: o, new: n, text: String(line.dropFirst()), kind: " "))
                o += 1
                n += 1
            }
        }
        return out
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Codicon(.gitCompare, size: 16, color: VS.fg)
                        Text(patch.title).font(.system(size: 13)).foregroundStyle(VS.tabActiveFg).lineLimit(1)
                        Spacer(minLength: 8)
                        ActionButton(icon: .close, help: "Close (Esc)", action: onClose)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: VS.tabHeight)
                    .background(VS.tabsBar)
                    VS.border.frame(height: 1)
                    GeometryReader { g in
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(rows) { r in row(r) }
                            }
                            .padding(.vertical, 6)
                            .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .topLeading)
                        }
                    }
                }
                .frame(width: max(300, min(geo.size.width - 24, 1200)), height: max(300, geo.size.height - 24))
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

    private func row(_ r: Row) -> some View {
        let bg: Color
        switch r.kind {
        case "+": bg = Color(hex: 0x9BB955).opacity(0.2)
        case "-": bg = Color(hex: 0xFF0000).opacity(0.2)
        case "@": bg = Color(hex: 0x4FA3F7).opacity(0.12)
        default: bg = .clear
        }
        return HStack(spacing: 0) {
            Text(r.old.map(String.init) ?? "").frame(width: 40, alignment: .trailing)
                .foregroundStyle(Color(uiColor: VS.lineNumber))
            Text(r.new.map(String.init) ?? "").frame(width: 40, alignment: .trailing)
                .foregroundStyle(Color(uiColor: VS.lineNumber))
            Text(r.kind == "@" ? "" : String(r.kind == "-" ? "−" : r.kind)).frame(width: 24).foregroundStyle(VS.fg)
            Text(r.text.isEmpty ? " " : r.text)
                .foregroundStyle(r.kind == "@" ? VS.descFg : Color(hex: SyntaxTheme.current.text))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 16)
        }
        .font(MonoFont.font(13))
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .background(bg)
    }
}

// MARK: - Create Pull Request (from the current branch to the default one)

struct PullRequestOverlay: View {
    @ObservedObject var git: GitStore
    @ObservedObject var ws: Workspace
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var title = ""
    @State private var bodyText = ""
    @State private var base: String?
    @State private var working = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().onTapGesture(perform: onClose)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Codicon(.gitPullRequest, size: 16, color: VS.fg)
                    Text("Create Pull Request").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                    Spacer()
                    ActionButton(icon: .close, help: "Close", action: onClose)
                }
                HStack(spacing: 6) {
                    Codicon(.gitBranch, size: 14, color: VS.descFg)
                    Text("\(git.link?.branch ?? "") → \(base ?? "…")").font(.system(size: 12)).foregroundStyle(VS.descFg)
                }
                TextField("", text: $title, prompt: Text("Title").foregroundStyle(Color(hex: 0x989898)))
                    .agentField("pullRequest.title", "Title of the pull request", text: $title)
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .padding(.horizontal, 6).frame(height: 28)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                TextField("", text: $bodyText, prompt: Text("Description (optional)").foregroundStyle(Color(hex: 0x989898)),
                          axis: .vertical)
                    .agentField("pullRequest.body", "Description of the pull request", text: $bodyText)
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .lineLimit(4...10)
                    .padding(6)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                if let e = git.error {
                    Text(e).font(.system(size: 12)).foregroundStyle(VS.errorFg).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    VSButton(title: "Cancel", secondary: true, action: onClose)
                    VSButton(title: working ? "Creating…" : "Create",
                             enabled: !working && !title.trimmingCharacters(in: .whitespaces).isEmpty) { create() }
                }
            }
            .padding(16)
            .frame(width: 520)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.4), radius: 16, y: 6)
        }
        .task {
            git.error = nil
            title = git.link?.pending.last?.message ?? git.history.first?.title ?? (git.link?.branch ?? "")
            base = await git.defaultBranch()
        }
    }

    private func create() {
        working = true
        Task {
            let url = await git.createPullRequest(title: title.trimmingCharacters(in: .whitespaces),
                                                  body: bodyText, ws)
            working = false
            if let s = url, let u = URL(string: s) {
                onClose()
                openURL(u)
            }
        }
    }
}
