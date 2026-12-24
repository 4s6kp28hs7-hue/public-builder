import SwiftUI

// MARK: - Which AI created an extension, and which ones changed it (24 Dec, asked by Tommaso)
// An extension written by an AI has its stamp in the Extensions view, for ever. It is kept in two places: in the
// header of the file (// @made-by Claude, // @edited-by ChatGPT: it goes with the file to another iPad or on GitHub)
// and in the settings of the app, by the id of the extension (so it stays if the line is deleted).
// Only the tools of the AIs write it (AgentTools.call sets working): what the user writes is never stamped.

struct ExtMakerEntry: Identifiable {
    let agent: AIAgent
    let text: String
    var id: String { text }
}

struct ExtMaker: Codable, Equatable {
    var madeBy: AIAgent?
    var editedBy: [AIAgent] = []
    var isEmpty: Bool { madeBy == nil && editedBy.isEmpty }
}

// (used by Workspace, always on the main thread)
enum ExtMakers {
    nonisolated(unsafe) static var working: AIAgent?     // the AI whose tool is running now
    private static let key = "ext.makers.v1"
    nonisolated(unsafe) private static var all: [String: ExtMaker] = {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: ExtMaker].self, from: d)) ?? [:]
    }()

    static func of(_ m: ExtensionManifest) -> ExtMaker {
        all[m.id] ?? ExtMaker(madeBy: m.madeBy, editedBy: m.editedBy)
    }

    // "Created by Claude · Edited by ChatGPT, Gemini"
    static func text(_ m: ExtensionManifest) -> String? {
        let l = lines(of(m))
        return l.isEmpty ? nil : l.map(\.text).joined(separator: " · ")
    }

    static func lines(_ w: ExtMaker) -> [ExtMakerEntry] {
        var out: [ExtMakerEntry] = []
        if let m = w.madeBy { out.append(ExtMakerEntry(agent: m, text: "Created by " + m.name)) }
        for e in w.editedBy { out.append(ExtMakerEntry(agent: e, text: "Edited by " + e.name)) }
        return out
    }

    private static func save() {
        if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: key) }
    }

    // the user deleted the extension: a new one with the same id starts clean
    static func forget(_ id: String) {
        if all.removeValue(forKey: id) != nil { save() }
    }

    // A file about to be written: an extension written by an AI gets its stamp, the rest stays as it is
    static func stamp(_ path: String, _ text: String, in ws: Workspace) -> String {
        guard let ai = working, path.hasPrefix("extensions/"), Workspace.ext(path) == "js",
              !path.dropFirst(11).contains("/") else { return text }
        let fallback = "local." + Workspace.displayName(path)
        let new = ExtensionManifest.parse(text, fallbackID: fallback)
        let old: ExtensionManifest? = ws.names.contains(path) ? ExtensionManifest.parse(ws.readText(path), fallbackID: fallback) : nil
        var who: ExtMaker
        if let o = old {
            guard clean(o.source) != clean(text) else { return text == o.source ? text : put(of(o), in: text) }
            who = of(o)
            if who.madeBy != ai, !who.editedBy.contains(ai) { who.editedBy.append(ai) }
        } else {
            who = ExtMaker(madeBy: ai)
        }
        all[new.id] = who
        save()
        return put(who, in: text)
    }

    private static func isStamp(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("// @made-by") || t.hasPrefix("// @edited-by")
    }

    private static func clean(_ text: String) -> String {
        text.components(separatedBy: "\n").filter { !isStamp($0) }.joined(separator: "\n")
    }

    // the lines of the stamp after the last line of the header (// @…)
    private static func put(_ who: ExtMaker, in text: String) -> String {
        var l = text.components(separatedBy: "\n")
        let head = l.prefix(60).indices.filter { l[$0].trimmingCharacters(in: .whitespaces).hasPrefix("// @") }
        guard !who.isEmpty, !head.isEmpty else { return text }
        for i in head.reversed() where isStamp(l[i]) { l.remove(at: i) }
        let last = l.prefix(60).lastIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("// @") }
        var add: [String] = []
        if let m = who.madeBy { add.append("// @made-by " + m.name) }
        if !who.editedBy.isEmpty { add.append("// @edited-by " + who.editedBy.map(\.name).joined(separator: ", ")) }
        l.insert(contentsOf: add, at: last.map { $0 + 1 } ?? 0)
        return l.joined(separator: "\n")
    }
}

// The stamp in the list: like the one of the terminal (logo and name); more than one AI: only the logos.
// A tap says who created the extension and who changed it
struct ExtMakerStamp: View {
    let m: ExtensionManifest

    var body: some View {
        let who = ExtMakers.of(m)
        let list = ExtMakers.lines(who)
        if let first = list.first {
            MenuButton(id: "ext.madeBy." + m.id, agentLabel: ExtMakers.text(m), items: { rows(list) }) { open in
                HStack(spacing: 4) {
                    ForEach(list) { l in AIAgentMark(agent: l.agent, size: 11) }
                    if list.count == 1 {
                        Text(first.agent.name).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(hex: first.agent.color)).lineLimit(1)
                    }
                }
                .padding(.horizontal, 6).frame(height: 17)
                .background(Color(hex: first.agent.color).opacity(open ? 0.3 : 0.16), in: Capsule())
                .fixedSize()
            }
        }
    }

    private func rows(_ list: [ExtMakerEntry]) -> [VSMenuItem] {
        list.map { l in
            var it = VSMenuItem.item(l.text) {}
            it.agent = l.agent
            return it
        }
    }
}

// The same on the page of the extension, in words
struct ExtMakerLine: View {
    let m: ExtensionManifest

    var body: some View {
        let list = ExtMakers.lines(ExtMakers.of(m))
        if !list.isEmpty {
            HStack(spacing: 10) {
                ForEach(list) { l in
                    HStack(spacing: 5) {
                        AIAgentMark(agent: l.agent, size: 13)
                        Text(l.text).font(.system(size: 12)).foregroundStyle(VS.descFg)
                    }
                }
            }
        }
    }
}
