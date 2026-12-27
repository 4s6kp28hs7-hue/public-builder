import SwiftUI
import UIKit

// MARK: - The tools of Claude that act on a window: layout, Git, Live Preview, Visualizer, PDF,
// Live Share and Remote - SSH (the window sets AgentTools.windowTool to agentWindowTool).

extension ContentView {
    func agentWindowTool(_ name: String, _ input: [String: Any]) async -> AgentResult? {
        let action = input["action"] as? String ?? ""
        switch name {
        case "layout": return layoutTool(action, input)
        case "git": return await gitTool(action, input)
        case "live_preview": return livePreviewTool(action, input)
        case "visualize": return await visualizeTool(action, input)
        case "pdf": return pdfTool(action, input)
        case "live_share": return await liveShareTool(action, input)
        case "remote": return await remoteTool(action, input)
        case "terminals": return await terminalsTool(action, input)
        case "tests": return await testsTool(action, input)
        default: return nil
        }
    }

    private func agentPath(_ input: [String: Any]) -> String { AgentTools.cleanPath(input["path"] as? String ?? "") }

    // MARK: Layout

    private func layoutTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let value = input["value"] as? String ?? ""
        switch action {
        case "view":
            guard let v = SideView(rawValue: value) else { return AgentTools.fail("value must be explorer, search, scm, debug, extensions, testing or liveShare.") }
            if !(showSidebar && sideView == v) { showView(v) }
            return AgentTools.ok("Showing \(value).")
        case "hide_side_bar":
            if showSidebar { toggleSidebar() }
            return AgentTools.ok("Side bar hidden.")
        case "panel":
            guard let t = PanelTab(rawValue: value) else { return AgentTools.fail("value must be problems, output, debugConsole, terminal, ports or testResults.") }
            if !(showPanel && panelTab == t) { togglePanel(t) }
            return AgentTools.ok("Panel: \(t.title).")
        case "hide_panel":
            if showPanel { withAnimation(.easeInOut(duration: 0.15)) { showPanel = false } }
            return AgentTools.ok("Panel hidden.")
        case "maximize_panel":
            if !showPanel { togglePanel(panelTab) }
            panelMaximized.toggle()
            return AgentTools.ok(panelMaximized ? "Panel maximized." : "Panel back to its size.")
        case "side_bar_position", "panel_position", "align_panel", "centered":
            return placeTool(action, value)
        case "split":
            splitEditor()
            return AgentTools.ok("Editor split.")
        case "layout":
            guard let l = EditorLayout(rawValue: value) else { return AgentTools.fail("value must be single, twoColumns, threeColumns, twoRows or grid.") }
            setLayout(l)
            return AgentTools.ok("Layout: \(l.title).")
        case "close_group":
            let i = input["group"] as? Int ?? focusedGroup
            guard groups.indices.contains(i) else { return AgentTools.fail("There is no group \(i).") }
            closeGroup(i)
            return AgentTools.ok("Closed group \(i).")
        case "tabs":
            var out: [String] = []
            for i in groups.indices {
                let active = activeName(of: i)
                let names = openNames(of: i).map { $0 == active ? $0 + " (active)" : $0 }
                let sp = specials(of: i).map { $0.title }
                out.append("Group \(i)" + (i == focusedGroup ? " (focused)" : "") + ": " + (names + sp).joined(separator: ", "))
            }
            return AgentTools.ok(out.joined(separator: "\n"))
        case "close_tab":
            let p = agentPath(input)
            guard let i = groups.indices.first(where: { openNames(of: $0).contains(p) }) else { return AgentTools.fail("\(p) isn't open.") }
            closeTab(p, in: i)
            return AgentTools.ok("Closed \(p).")
        case "move_tab":
            let p = agentPath(input)
            guard let from = groups.indices.first(where: { openNames(of: $0).contains(p) }) else { return AgentTools.fail("\(p) isn't open.") }
            let to = input["group"] as? Int ?? 0
            if !groups.indices.contains(to) { splitEditor() }
            moveTab(p, from: from, to: min(to, groups.count - 1))
            return AgentTools.ok("Moved \(p) to group \(min(to, groups.count - 1)).")
        case "right":
            switch value {
            case "chat", "claude": openChat()
            case "local_ai":
                chat.choose(.localAI)
                openChat()
            case "preview": showLivePreview()
            case "close":
                withAnimation(.easeInOut(duration: 0.15)) {
                    showChat = false
                    showPreview = false
                }
            default:
                return AgentTools.fail("value must be chat, local_ai, preview or close (PDFs open in a tab: the pdf tool).")
            }
            return AgentTools.ok("Right side bar: \(value).")
        case "simulate":
            return AgentTools.ok(simulateWindow(value))
        case "new_window":
            newWindow()
            return AgentTools.ok("Asked iPadOS for a new window (it works in the installed app, not in Swift Playgrounds).")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Git

    private func gitResult(_ done: String) -> AgentResult {
        if let e = git.error, !e.isEmpty { return AgentTools.fail(e) }
        return AgentTools.ok(git.info ?? done)
    }

    private func gitTool(_ action: String, _ input: [String: Any]) async -> AgentResult {
        let g = git
        let w = ws
        let name = (input["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let paths = (input["paths"] as? String ?? "").split(separator: ",").map { AgentTools.cleanPath(String($0)) }.filter { !$0.isEmpty }
        g.error = nil
        g.info = nil
        if !g.isLinked && !["repos", "clone", "publish", "gist", "status"].contains(action) {
            return AgentTools.fail("This folder isn't linked to GitHub: publish it (git publish) or clone a repository.")
        }
        // what the AI just wrote counts too: the list is made again before every action
        w.flush(sync: true)
        await g.freshen(w)
        switch action {
        case "status":
            guard let l = g.link else { return AgentTools.ok("Not linked to GitHub." + (GitAccount.shared.isSignedIn ? "" : " Not signed in to GitHub either: the user signs in from Source Control.")) }
            let staged = Set(g.stagedChanges.map(\.path))
            var out = ["\(l.owner)/\(l.repo), branch \(l.branch)",
                       "Commits to send: \(g.outgoing)" + (g.incoming.map { ", to receive: \($0)" } ?? "")]
            if g.changes.isEmpty { out.append("No changes.") }
            for c in g.changes { out.append((staged.contains(c.path) ? "[staged] " : "") + c.kind.rawValue + " " + c.path) }
            return AgentTools.ok(out.joined(separator: "\n"))
        case "stage": g.stage(paths); return AgentTools.ok("Staged: " + paths.joined(separator: ", "))
        case "unstage": g.unstage(paths); return AgentTools.ok("Unstaged: " + paths.joined(separator: ", "))
        case "discard":
            for c in g.changes where paths.contains(c.path) { g.discard(c, w) }
            return gitResult("Discarded the changes of " + paths.joined(separator: ", ") + ".")
        case "commit":
            let m = input["message"] as? String ?? ""
            guard !m.isEmpty || input["amend"] as? Bool == true else { return AgentTools.fail("Give the commit message.") }
            if !m.isEmpty { g.message = m }
            g.commit(w, amend: input["amend"] as? Bool == true)
            return gitResult("Committed: \(m)")
        case "pull": await g.pull(w); return gitResult("Pulled.")
        case "push": await g.push(w); return gitResult("Pushed.")
        case "sync": await g.sync(w); return gitResult("Synced.")
        case "undo_commit": g.undoLastCommit(w); return gitResult("Undid the last commit.")
        case "branches":
            await g.loadBranches()
            let cur = g.link?.branch ?? ""
            return AgentTools.ok(g.branches.map { ($0.name == cur ? "• " : "  ") + $0.name }.joined(separator: "\n"))
        case "create_branch": await g.createBranch(name, w); return gitResult("Created and switched to \(name).")
        case "checkout": await g.checkout(name, w); return gitResult("Switched to \(name).")
        case "delete_branch": await g.deleteBranch(name); return gitResult("Deleted the branch \(name).")
        case "merge": await g.merge(name, w); return gitResult("Merged \(name).")
        case "stash":
            g.stash(w, includeUntracked: true, name: (input["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            return gitResult("Changes put aside.")
        case "stashes":
            let f = DateFormatter()
            f.dateStyle = .short
            f.timeStyle = .short
            let l = g.stashes.enumerated().map { i, s in "[\(i)] " + s.message + " — " + s.branch + ", " + f.string(from: s.date) }
            return AgentTools.ok(l.isEmpty ? "No stashes." : l.joined(separator: "\n"))
        case "stash_apply", "stash_pop":
            await g.applyStashNow(input["index"] as? Int ?? 0, pop: action == "stash_pop", w)
            return gitResult("Stash applied.")
        case "stash_drop":
            g.dropStash(input["index"] as? Int ?? 0)
            return gitResult("Stash dropped.")
        case "history":
            await g.loadHistory()
            let l = g.history.prefix(40).map { $0.short + " " + ($0.message.components(separatedBy: "\n").first ?? "") + " — " + $0.author }
            return AgentTools.ok(l.isEmpty ? "No commits." : l.joined(separator: "\n"))
        case "commit_files":
            let fs = await g.files(of: input["sha"] as? String ?? "")
            return AgentTools.ok(fs.map { "\($0.status) \($0.path) +\($0.additions) −\($0.deletions)" }.joined(separator: "\n"))
        case "pull_request":
            let u = await g.createPullRequest(title: input["title"] as? String ?? "Changes", body: input["body"] as? String ?? "", w)
            return u.map { AgentTools.ok("Pull request: " + $0) } ?? gitResult("Couldn't open the pull request.")
        case "publish":
            guard GitAccount.shared.isSignedIn else { return AgentTools.fail("The user must sign in to GitHub first (Source Control).") }
            await g.publish(w, name: name.isEmpty ? w.folderTitle : name, isPrivate: input["private"] as? Bool ?? true)
            return gitResult("Published on GitHub.")
        case "gist":
            let p = agentPath(input)
            guard w.names.contains(p) else { return AgentTools.fail("There is no file \(p).") }
            let u = await g.shareGist(name: Workspace.displayName(p), content: w.readText(p))
            return u.map { AgentTools.ok("Gist: " + $0) } ?? gitResult("Couldn't create the Gist.")
        case "repos", "clone":
            guard let api = GitAccount.shared.api else { return AgentTools.fail("The user must sign in to GitHub first (Source Control).") }
            guard let repos = try? await api.repos() else { return AgentTools.fail("Couldn't read the repositories.") }
            if action == "repos" {
                return AgentTools.ok(repos.map { $0.owner + "/" + $0.name + ($0.isPrivate ? " (private)" : "") }.joined(separator: "\n"))
            }
            let want = (input["repo"] as? String ?? "").lowercased()
            guard let r = repos.first(where: { ($0.owner + "/" + $0.name).lowercased() == want || $0.name.lowercased() == want }) else {
                return AgentTools.fail("There is no repository \(want).")
            }
            await g.clone(r, w)
            return gitResult("Cloned \(r.owner)/\(r.name) into Repos.")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Live Preview

    private func livePreviewTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        switch action {
        case "open":
            let p = agentPath(input)
            if !p.isEmpty {
                guard ws.names.contains(p) else { return AgentTools.fail("There is no file \(p).") }
                activate(p)
            }
            showLivePreview()
            return AgentTools.ok("Live Preview of " + (LivePreview.shared.path ?? "the page") + ".")
        case "reload": LivePreview.shared.reload(); return AgentTools.ok("Reloaded.")
        case "close": closeLivePreview(); return AgentTools.ok("Live Preview closed.")
        default: return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Visualizer

    private func vizValue(_ v: VizValue, _ heap: [Int: VizObject], depth: Int = 0) -> String {
        switch v {
        case .prim(let r, _): return r
        case .ref(let id):
            guard let o = heap[id] else { return "?" }
            if depth > 1 { return o.type + " #\(id)" }
            switch o.type {
            case "list", "tuple", "set":
                let opener = o.type == "list" ? "[" : (o.type == "tuple" ? "(" : "{")
                let closer = o.type == "list" ? "]" : (o.type == "tuple" ? ")" : "}")
                return opener + o.items.prefix(30).map { vizValue($0, heap, depth: depth + 1) }.joined(separator: ", ") + (o.more > 0 ? ", …" : "") + closer
            case "dict":
                return "{" + o.pairs.prefix(30).map { vizValue($0.0, heap, depth: depth + 1) + ": " + vizValue($0.1, heap, depth: depth + 1) }.joined(separator: ", ") + "}"
            case "instance":
                return o.name + "(" + o.fields.prefix(20).map { $0.0 + "=" + vizValue($0.1, heap, depth: depth + 1) }.joined(separator: ", ") + ")"
            default:
                return o.repr.isEmpty ? o.type + " " + o.name : o.repr
            }
        }
    }

    private func visualizeTool(_ action: String, _ input: [String: Any]) async -> AgentResult {
        switch action {
        case "run":
            let p = agentPath(input)
            if !p.isEmpty {
                guard ws.names.contains(p) else { return AgentTools.fail("There is no file \(p).") }
                activate(p)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            if !settings.vizEnabled { settings.vizEnabled = true }
            py.viz = nil
            visualizeTapped()
            // up to 2 minutes, then the steps recorded so far; not started after 5 seconds: it won't
            for i in 0..<1200 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if !py.vizLoading && (py.viz != nil || i > 50) { break }
                if i == 1150 { py.stopVisualizing() }
            }
            guard let t = py.viz else { return AgentTools.fail("The Visualizer didn't start (only Python files, with Python ready).") }
            var out = "Recorded \(t.steps.count) steps" + (t.truncated ? " (stopped at the limit)" : "") + "."
            if let e = t.error { out += " Error at line \(t.errorLine): " + e }
            if !t.output.isEmpty { out += "\nOutput:\n" + String(t.output.prefix(3000)) }
            out += "\nRead a step with visualize step (index)."
            return AgentTools.ok(out)
        case "step":
            guard let t = py.viz else { return AgentTools.fail("Run the Visualizer first (visualize run).") }
            let i = input["index"] as? Int ?? 0
            guard t.steps.indices.contains(i) else { return AgentTools.fail("Steps go from 0 to \(t.steps.count - 1).") }
            let s = t.steps[i]
            var out = "Step \(i) of \(t.steps.count): line \(s.line) (\(s.event))"
            if t.lines.indices.contains(s.line - 1) { out += ":  " + t.lines[s.line - 1].trimmingCharacters(in: .whitespaces) }
            for f in s.frames {
                out += "\n" + f.name + ":"
                for (k, v) in f.vars { out += "\n  " + k + " = " + vizValue(v, s.heap) }
                if let r = f.ret { out += "\n  return " + vizValue(r, s.heap) }
            }
            if let e = s.exc { out += "\nException: " + e }
            return AgentTools.ok(out)
        case "close":
            py.viz = nil
            return AgentTools.ok("Visualizer closed.")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: PDF

    private func pdfTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        // "pdf" was the name of the file before (attach): both work
        var p = agentPath(input)
        if p.isEmpty { p = AgentTools.cleanPath(input["pdf"] as? String ?? "") }
        guard FileTypes.kind(p) == .pdf, ws.documents.contains(p) else {
            return AgentTools.fail("There is no PDF \(p) in the folder (list_files shows the files).")
        }
        let key = ws.fileKey(p)
        let tabs = PDFTabs.shared
        switch action {
        case "open", "attach", "show":
            activate(p)
            return AgentTools.ok("\(p) is open in its tab (page \(tabs.page(key) + 1)).")
        case "page":
            let n = max(1, input["page"] as? Int ?? 1)
            if ws.activeName != p || activeSpecial != nil { activate(p) }
            let shown = tabs.go(key, page: n)
            if !shown {
                // the tab was just opened: the page is applied when the PDF appears
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { tabs.go(key, page: n) }
            }
            return AgentTools.ok("\(p): page \(n).")
        case "info":
            if let pos = tabs.position(key) { return AgentTools.ok("\(p): page \(pos.page) of \(pos.count).") }
            return AgentTools.ok("\(p) isn't on screen; it opens at page \(tabs.page(key) + 1).")
        default:
            return AgentTools.fail("Unknown action \(action): open, page or info.")
        }
    }

    // MARK: Live Share

    private func liveShareTool(_ action: String, _ input: [String: Any]) async -> AgentResult {
        let l = live
        switch action {
        case "status":
            var out = "Role: \(l.role)" + (l.sessionTitle.isEmpty ? "" : ", session: " + l.sessionTitle)
            if l.role == .host { out += "\nAddress: \(l.address), code: \(l.code)" }
            for p in l.participants { out += "\n  " + p.name + (p.file.isEmpty ? "" : " — \(p.file), line \(p.line)") }
            if let s = l.status { out += "\n" + s }
            return AgentTools.ok(out)
        case "host":
            l.startHosting()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            return l.role == .host ? AgentTools.ok("Sharing: address \(l.address), code \(l.code).") : AgentTools.fail(l.status ?? "Couldn't start sharing.")
        case "stop":
            l.stop()
            return AgentTools.ok("Live Share stopped.")
        case "join":
            l.join(address: input["address"] as? String ?? "", code: input["code"] as? String ?? "")
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            return l.role == .guest ? AgentTools.ok("Joined " + l.sessionTitle + ".") : AgentTools.fail(l.status ?? "Couldn't join.")
        case "follow":
            let n = (input["name"] as? String ?? "").lowercased()
            guard let p = l.participants.first(where: { $0.name.lowercased() == n }) else { return AgentTools.fail("Nobody called \(n) is in the session.") }
            l.following = p.id
            return AgentTools.ok("Following \(p.name).")
        case "unfollow":
            l.following = nil
            return AgentTools.ok("Not following anyone.")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Remote - SSH

    // what a remote command printed, and if it's still there
    private func remoteAnswer(_ start: OutLine.ID?, _ seconds: Double = 90) async -> AgentResult {
        let ended = await remoteWait(seconds, stopAtQuestion: true)
        var t = remoteOutput(after: start)
        if !ended {
            let q = py.term.inputPrompt ?? ""
            t += q.isEmpty ? "\n(still running: remote interrupt stops it)" : "\n\(q)\n(waiting for input: remote input with text)"
        }
        return AgentTools.ok(t.isEmpty ? "(no output)" : String(t.suffix(12_000)))
    }

    private func remoteTool(_ action: String, _ input: [String: Any]) async -> AgentResult {
        let r = remote
        switch action {
        case "hosts":
            let l = r.hosts.map { ($0.id == r.connected?.id ? "• " : "  ") + $0.label + ($0.folder.isEmpty ? "" : " — " + $0.folder) }
            return AgentTools.ok(l.isEmpty ? "No saved computers." : l.joined(separator: "\n"))
        case "status":
            guard let c = r.connected else { return AgentTools.ok(r.status ?? "Not connected.") }
            return AgentTools.ok("Connected to \(c.label)" + (r.folder.map { ", folder " + $0 } ?? "") + (r.running ? ", a command is running" : ""))
        case "connect":
            let want = (input["host"] as? String ?? "").lowercased()
            guard let h = r.hosts.first(where: { $0.label.lowercased() == want || $0.host.lowercased() == want }) else {
                return AgentTools.fail("There is no saved computer \(want): the user adds it once from Remote - SSH.")
            }
            if r.isConnecting { return AgentTools.fail("\(r.status ?? "Connecting…") Wait, or remote disconnect cancels it.") }
            bindRemote()
            r.connect(h)
            for _ in 0..<300 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if r.connected != nil || r.question != nil || (r.status == nil && r.connected == nil) { break }
            }
            if r.question != nil { return AgentTools.fail("The computer asks for the password: the user types it in Idle Pro (the AI never handles passwords).") }
            return r.connected != nil ? AgentTools.ok("Connected to \(h.label).") : AgentTools.fail(r.status.map { $0 + " It isn't done yet: remote status says when, remote disconnect cancels it." } ?? "Couldn't connect.")
        case "run":
            guard r.isConnected else { return AgentTools.fail("Not connected: remote connect first.") }
            guard !r.running else { return AgentTools.fail("A command is already running: remote input answers it, remote interrupt stops it.") }
            bindRemote()
            let start = py.term.lines.last?.id
            r.command(input["command"] as? String ?? "")
            return await remoteAnswer(start)
        case "input":
            guard r.running else { return AgentTools.fail("No program is running there.") }
            let start = py.term.lines.last?.id
            r.sendInput(input["text"] as? String ?? "")
            return await remoteAnswer(start)
        case "interrupt", "eof":
            guard r.running else { return AgentTools.ok("Nothing is running.") }
            let start = py.term.lines.last?.id
            if action == "eof" { r.sendEOF() } else { r.stop() }
            return await remoteAnswer(start, 5)
        case "languages":
            guard r.isConnected else { return AgentTools.fail("Not connected: remote connect first.") }
            if r.tools.isEmpty || input["refresh"] as? Bool == true { await r.detectTools() }
            for _ in 0..<300 where r.detecting { try? await Task.sleep(nanoseconds: 100_000_000) }
            let l = r.languages.map { g in g.0 + ": " + g.1.map { $0.name + ($0.shortVersion.isEmpty ? "" : " " + $0.shortVersion) }.joined(separator: ", ") }
            return AgentTools.ok(l.isEmpty ? "Nothing found." : (r.os.isEmpty ? "" : r.os + "\n") + l.joined(separator: "\n"))
        case "refresh":
            guard r.isConnected else { return AgentTools.fail("Not connected: remote connect first.") }
            await r.refreshFromRemote()
            return AgentTools.ok("The folder is up to date.")
        case "open_folder":
            guard r.isConnected else { return AgentTools.fail("Not connected: remote connect first.") }
            bindRemote()
            let want = input["path"] as? String ?? ""
            guard !want.isEmpty else { return AgentTools.fail("Give path.") }
            return await r.openFolder(want) ? AgentTools.ok("Folder open: \(r.folder ?? "")") : AgentTools.fail(ws.notice ?? "Can't open \(want).")
        case "disconnect":
            if r.isConnecting {
                r.cancelConnecting()
                for _ in 0..<50 where r.isConnecting { try? await Task.sleep(nanoseconds: 100_000_000) }
                return r.isConnecting ? AgentTools.fail("The connection being made didn't stop: " + (r.status ?? "")) : AgentTools.ok("The connection being made was canceled.")
            }
            guard r.isConnected else { return AgentTools.ok("Not connected.") }
            r.disconnect()
            // with SSH terminals kept by tmux Idle Pro asks what to do with them: the user answers
            for _ in 0..<600 where r.isConnected { try? await Task.sleep(nanoseconds: 100_000_000) }
            return r.isConnected ? AgentTools.fail("Still connected: Idle Pro asked the user what to do with the programs of the SSH terminals, and there was no answer (or it was no).")
                : AgentTools.ok("Disconnected.")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }
}
