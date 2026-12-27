import SwiftUI
import UIKit

// MARK: - Quick prompts: "/explain", "/error"… ready-made questions for Claude and the local AI.
// Type "/" in a chat (or use Ask AI: … in the Command Palette): the question is written for you,
// with the open file, the selection and the last error going along as usual.
// Your own: Settings/prompts.json in the app's folder of Files, like
//   [{"command": "/prof", "title": "Correct like my teacher", "prompt": "Check my code like…"}]

struct QuickPrompt: Identifiable, Equatable {
    let command: String
    let title: String
    let prompt: String
    var skill: String? = nil             // not a question: a skill for the next one (Skills.swift)
    var id: String { command }

    static let builtIn: [QuickPrompt] = [
        QuickPrompt(command: "/explain", title: "Explain the code",
                    prompt: "Explain the selected code (or the open file, if nothing is selected) step by step, simply, as to a student."),
        QuickPrompt(command: "/error", title: "Explain the last error",
                    prompt: "Explain the last error of my program: what it means, why it happens and how to fix it. Show the fixed code."),
        QuickPrompt(command: "/fix", title: "Find and fix the bugs",
                    prompt: "Find the bugs in the selected code (or the open file), fix them and run the code to check that it works. Tell me what was wrong."),
        QuickPrompt(command: "/comment", title: "Add comments",
                    prompt: "Add clear comments to the selected code (or the open file), without changing what it does."),
        QuickPrompt(command: "/simplify", title: "Make it simpler",
                    prompt: "Make the selected code (or the open file) simpler and easier to read, without changing what it does. Explain the changes."),
        QuickPrompt(command: "/tests", title: "Write tests",
                    prompt: "Write tests for the functions of the open file, then run them and tell me the result."),
        QuickPrompt(command: "/docstring", title: "Add docstrings",
                    prompt: "Add a short docstring to every function and class of the open file."),
        QuickPrompt(command: "/quiz", title: "Quiz me on this code",
                    prompt: "Ask me 3 questions, one at a time, to check that I understood the code I have open. Wait for my answer before the next one."),
    ]

    // the user's own, from Settings/prompts.json (read every time: edits in Files count at once)
    static var custom: [QuickPrompt] {
        let u = SettingsFiles.folder.appendingPathComponent("prompts.json")
        guard let d = try? Data(contentsOf: u),
              let list = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return [] }
        return list.compactMap { o in
            guard var c = o["command"] as? String, let p = o["prompt"] as? String, !p.isEmpty else { return nil }
            if !c.hasPrefix("/") { c = "/" + c }
            return QuickPrompt(command: c, title: o["title"] as? String ?? c, prompt: p)
        }
    }

    static var all: [QuickPrompt] { custom + builtIn.filter { b in !custom.contains { $0.command == b.command } } }

    @MainActor static func matching(_ text: String) -> [QuickPrompt] {
        guard text.hasPrefix("/"), !text.contains("\n") else { return [] }
        let q = text.lowercased()
        let mine = all
        let skills = SkillStore.shared.enabled.map { QuickPrompt(command: "/" + $0.name, title: $0.description, prompt: "", skill: $0.name) }
        return (mine + skills.filter { s in !mine.contains { $0.command == s.command } }).filter { $0.command.lowercased().hasPrefix(q) }
    }

    // "/explain why the loop stops" → the prompt + the words after the command
    static func expand(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("/") else { return t }
        let head = String(t.prefix { !$0.isWhitespace })
        guard let p = all.first(where: { $0.command.lowercased() == head.lowercased() }) else { return t }
        let rest = t.dropFirst(head.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? p.prompt : p.prompt + "\n\n" + rest
    }
}

// The list over the input of a chat while you type "/…"
struct QuickPromptList: View {
    let text: String
    let onPick: (QuickPrompt) -> Void

    var body: some View {
        let list = QuickPrompt.matching(text)
        if !list.isEmpty {
            // a long list scrolls
            ScrollView { rows(list) }
                .frame(height: min(CGFloat(list.count) * 26, 273))      // half a row more: it can be scrolled
                .padding(.vertical, 4)
                .background(VS.widget, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
        }
    }

    private func rows(_ list: [QuickPrompt]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { p in
                // the id says the list it belongs to: the chat and the local AI both show it
                Button { onPick(p) } label: {
                    HStack(spacing: 8) {
                        if p.skill != nil { Codicon(.wand, size: 12, color: VS.accent) }
                        Text(p.command).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(VS.accent).lineLimit(1).layoutPriority(1)
                        Text(p.title).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .agentControl("quickPrompt:" + p.command, (p.skill == nil ? "Quick prompt " : "Skill ") + "\(p.command): \(p.title)") { onPick(p) }
            }
        }
    }
}
