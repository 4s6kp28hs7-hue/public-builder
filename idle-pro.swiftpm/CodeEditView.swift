import SwiftUI
import UIKit

// MARK: - The changes proposed in a chat: seen first, then accepted (24 Dec, phase 4)
// "Apply…" on a block of code: CodeFit finds what it replaces, this window shows the differences, and only Accept
// writes the file. It is how the local models change the code (they are too small to do it by themselves).

struct CodeEdit: Identifiable {
    let id = UUID()
    let path: String
    let old: String
    let new: String
    let place: String
    let message: UUID                    // the answer it comes from
    let agent: AIAgent
    let lines: [DiffLine]

    var added: Int { lines.filter { $0.kind == .added }.count }
    var removed: Int { lines.filter { $0.kind == .removed }.count }

    // "function area" · "lines 3–8" · "the whole file"
    var where_: String {
        if place == "whole" || place == "new" { return "the whole file" }
        return place.replacingOccurrences(of: "functions ", with: "").replacingOccurrences(of: "; ", with: ", ")
    }
}

extension ChatStore {
    // the blocks that aren't code of the file: commands, outputs
    static let notCode: Set<String> = ["bash", "sh", "shell", "zsh", "console", "terminal", "text", "txt", "plaintext", "output", "log"]

    func proposeEdit(_ code: String, _ m: ChatMessage) {
        editNote = nil
        guard let ws = ws, let path = m.file, ws.names.contains(path) else {
            editNote = EditNote(message: m.id, text: "The file isn't in the folder any more.")
            return
        }
        let name = Workspace.displayName(path)
        let old = ws.readText(path)
        guard old.count < 400_000,
              let r = CodeFit.propose(file: old, code: code, python: Workspace.isPython(path), selection: m.selection) else {
            let there = old.contains(code.trimmingCharacters(in: .whitespacesAndNewlines))
            editNote = EditNote(message: m.id, text: there ? "\(name) already has this code."
                                : "It isn't clear where this code goes in \(name): put the cursor there and tap Insert at Cursor.")
            return
        }
        showEdit?(CodeEdit(path: path, old: old, new: r.text, place: r.place, message: m.id, agent: m.agent,
                           lines: LineDiff.diff(CodeFit.lines(old), CodeFit.lines(r.text))))
    }

    func acceptEdit(_ e: CodeEdit, run: Bool) {
        showEdit?(nil)
        guard let ws = ws, ws.names.contains(e.path), ws.readText(e.path) == e.old else {
            editNote = EditNote(message: e.message, text: "\(Workspace.displayName(e.path)) changed in the meantime: tap Apply again.")
            return
        }
        ClaudeActivity.shared.setAgent(e.agent)
        ws.agentWrite(e.path, e.new)
        tools.showChange(e.path, before: e.old, after: ws.readText(e.path))
        tools.openFile?(e.path, e.lines.first { $0.kind == .added }?.new)
        let chat = current
        chat.note(e.message, ChatToolCall(id: UUID().uuidString, name: "edit_file", title: "Edited \(e.path)", status: .done,
                                          detail: "+\(e.added) −\(e.removed)", undo: tools.noted(ChatUndo(path: e.path, before: e.old))))
        guard run, let go = runFile else { return }
        // the editor shows the new text first
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            go(e.path) { out in
                let bad = ["Traceback", "Error:", ": error: ", "Runtime error:", "Can't run", "Python is busy"].contains { out.contains($0) }
                chat.note(e.message, ChatToolCall(id: UUID().uuidString, name: "run_file", title: "Ran \(e.path)",
                                                  status: bad ? .failed : .done, detail: bad ? "with errors" : ""))
                self?.toFix = bad ? e.message : nil
            }
        }
    }

    func undo(_ c: ChatToolCall) {
        editNote = nil
        guard !current.undo(c, tools), let u = c.undo,
              let m = current.messages.first(where: { $0.blocks.contains { $0.tool?.id == c.id } }) else { return }
        editNote = EditNote(message: m.id, text: "\(Workspace.displayName(u.path)) changed again on the same lines: nothing was undone. Undo the later change first.")
    }

    func askToFix() {
        toFix = nil
        send("The program gives an error now. Say why in one sentence, and write the corrected code. Answer in the language I used before.")
    }
}

struct CodeEditOverlay: View {
    let edit: CodeEdit
    let canRun: Bool
    let onAccept: (Bool) -> Void
    let onClose: () -> Void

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
                    changes
                    VS.border.frame(height: 1)
                    buttons
                }
                .frame(width: max(300, min(geo.size.width - 24, 1000)), height: max(300, min(geo.size.height - 24, 760)))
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

    private var header: some View {
        HStack(spacing: 8) {
            AIAgentMark(agent: edit.agent, size: 16)
            Text(Workspace.displayName(edit.path)).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.tabActiveFg).lineLimit(1)
            Text("Proposed changes: " + edit.where_).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            Spacer(minLength: 8)
            Text("+\(edit.added)").font(.system(size: 12)).foregroundStyle(Color(hex: 0x89D185))
            Text("−\(edit.removed)").font(.system(size: 12)).foregroundStyle(Color(hex: 0xF48771))
            ActionButton(icon: .close, help: "Close (Esc)", agentID: "codeEdit.closeButton", action: onClose)
        }
        .padding(.horizontal, 12)
        .frame(height: VS.tabHeight)
        .background(VS.tabsBar)
    }

    private var changes: some View {
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(edit.lines) { l in CodeEditRow(line: l).id(l.id) }
                    }
                    .padding(.vertical, 6)
                    .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .topLeading)
                }
                // straight to the first change, with a few lines before it
                .onAppear {
                    guard let f = edit.lines.first(where: { $0.kind != .same }), f.id > 8 else { return }
                    DispatchQueue.main.async { proxy.scrollTo(f.id - 4, anchor: .topLeading) }
                }
            }
        }
        .agentControl("codeEdit.changes", summary, role: "text", action: nil)
    }

    // what the AI that uses the interface can read: only the lines that change
    private var summary: String {
        let list = edit.lines.filter { $0.kind != .same }.prefix(60).map { ($0.kind == .added ? "+ " : "- ") + $0.text }
        return "Changes of \(edit.path):\n" + list.joined(separator: "\n")
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            SettingsButton(title: "Accept", id: "codeEdit.accept", label: "Accept the changes of \(edit.path)") { onAccept(false) }
            if canRun {
                SettingsButton(title: "Accept and Run", id: "codeEdit.acceptRun", label: "Accept the changes and run \(edit.path)", secondary: true) { onAccept(true) }
            }
            Spacer(minLength: 8)
            SettingsButton(title: "Discard", id: "codeEdit.discard", label: "Discard the proposed changes", secondary: true, action: onClose)
        }
        .padding(12)
        .background(VS.tabsBar)
    }
}

private struct CodeEditRow: View {
    let line: DiffLine

    private var tint: Color {
        switch line.kind {
        case .same: return .clear
        case .removed: return Color(hex: 0xFF0000).opacity(0.2)
        case .added: return Color(hex: 0x9BB955).opacity(0.2)
        }
    }

    private var mark: String { line.kind == .same ? " " : (line.kind == .added ? "+" : "−") }

    var body: some View {
        HStack(spacing: 0) {
            number(line.old)
            number(line.new)
            Text(mark).frame(width: 24).foregroundStyle(VS.fg)
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(Color(hex: SyntaxTheme.current.text))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 16)
        }
        .font(MonoFont.font(13))
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .background(tint)
    }

    private func number(_ n: Int?) -> some View {
        Text(n.map(String.init) ?? "").frame(width: 40, alignment: .trailing).foregroundStyle(Color(uiColor: VS.lineNumber))
    }
}
