import SwiftUI
import UIKit
import Combine
import CryptoKit

// MARK: - Local history (the TIMELINE of VS Code)
// Every file keeps its last versions on the iPad. A new entry is written a few seconds after you stop
// typing; versions closer than 10 seconds are merged (like workbench.localHistory.mergeWindow),
// and at most 50 are kept per file (like workbench.localHistory.maxFileEntries).

struct HistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let source: String        // "File Saved", "File Opened", "Restored"
    let text: String
}

final class LocalHistory: ObservableObject {
    static let shared = LocalHistory()
    static let maxEntries = 50
    static let mergeWindow: TimeInterval = 10

    @Published private(set) var version = 0
    private var cache: [String: [HistoryEntry]] = [:]
    private var pending: [String: DispatchWorkItem] = [:]
    private let dir: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("local-history", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func url(_ key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(String(hash.prefix(32)) + ".json")
    }

    // Newest first
    func entries(_ key: String) -> [HistoryEntry] {
        if let c = cache[key] { return c }
        var list: [HistoryEntry] = []
        if let d = try? Data(contentsOf: url(key)),
           let e = try? JSONDecoder().decode([HistoryEntry].self, from: d) {
            list = e
        }
        cache[key] = list
        return list
    }

    private func save(_ key: String, _ list: [HistoryEntry]) {
        cache[key] = list
        let u = url(key)
        DispatchQueue.global(qos: .utility).async {
            if let d = try? JSONEncoder().encode(list) { try? d.write(to: u, options: .atomic) }
        }
        version += 1
    }

    func record(_ key: String, text: String, source: String = "File Saved") {
        var list = entries(key)
        if let last = list.first, last.text == text { return }
        if let last = list.first, last.source == source, source == "File Saved",
           Date().timeIntervalSince(last.date) < LocalHistory.mergeWindow {
            list.removeFirst()
        }
        list.insert(HistoryEntry(id: UUID(), date: Date(), source: source, text: text), at: 0)
        if list.count > LocalHistory.maxEntries { list.removeLast(list.count - LocalHistory.maxEntries) }
        save(key, list)
    }

    // The first time a file is opened its starting point is saved, so your edits can always be undone
    func recordIfEmpty(_ key: String, text: String) {
        guard entries(key).isEmpty, !text.isEmpty else { return }
        record(key, text: text, source: "File Opened")
    }

    // Called on every edit: the version is written 2 seconds after the last key press
    func noteEdit(_ key: String, text: @escaping () -> String) {
        pending[key]?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.record(key, text: text()) }
        pending[key] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    func delete(_ key: String, _ id: UUID) {
        save(key, entries(key).filter { $0.id != id })
    }

    func clear(_ key: String) {
        save(key, [])
    }

    // Settings › Storage: the older versions of every file
    func clearAll() {
        pending.values.forEach { $0.cancel() }
        pending = [:]
        cache = [:]
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
        version += 1
    }
}

// "now", "5 mins", "3 hrs", "2 days" — the descriptions of the VS Code timeline
enum RelativeTime {
    static func short(_ d: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(d))
        if s < 60 { return "now" }
        let m = s / 60
        if m < 60 { return m == 1 ? "1 min" : "\(m) mins" }
        let h = m / 60
        if h < 24 { return h == 1 ? "1 hr" : "\(h) hrs" }
        let days = h / 24
        if days < 7 { return days == 1 ? "1 day" : "\(days) days" }
        let w = days / 7
        if days < 30 { return w == 1 ? "1 wk" : "\(w) wks" }
        let mo = days / 30
        return mo <= 1 ? "1 mo" : "\(mo) mos"
    }
}

// MARK: - Timeline view (Explorer › TIMELINE)

struct TimelinePanel: View {
    let fileKey: String?
    let fileName: String?
    let onOpen: (HistoryEntry) -> Void
    let onRestore: (HistoryEntry) -> Void
    @ObservedObject private var history = LocalHistory.shared
    @State private var now = Date()

    var body: some View {
        let list = fileKey.map { history.entries($0) } ?? []
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if fileKey == nil {
                    message("The active editor cannot provide timeline information.")
                } else if list.isEmpty {
                    message("No timeline information was provided.")
                }
                ForEach(list) { e in
                    row(e)
                }
            }
        }
        // the "5 mins" labels move on by themselves
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    private func message(_ t: String) -> some View {
        Text(t)
            .font(.system(size: 13))
            .foregroundStyle(VS.descFg)
            .padding(.horizontal, 20).padding(.vertical, 8)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ e: HistoryEntry) -> some View {
        HStack(spacing: 6) {
            Codicon(.circleLargeOutline, size: 14, color: VS.fg)
                .frame(width: 16)
            Text(e.source)
                .font(.system(size: 13))
                .foregroundStyle(VS.fg)
                .lineLimit(1)
            Text(RelativeTime.short(e.date, now: now))
                .font(.system(size: 12))
                .foregroundStyle(VS.descFg)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 8 + 16)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .listRow(selected: false)
        .help(e.date.formatted(date: .abbreviated, time: .standard))
        .onTapGesture { onOpen(e) }
        .agentControl("timeline.entry:" + e.date.formatted(date: .abbreviated, time: .standard),
                      "Local History of " + e.date.formatted(date: .abbreviated, time: .standard) + ": compare it", role: "item") { onOpen(e) }
        .vsContextMenu(agent: "timeline.entry:" + e.date.formatted(date: .abbreviated, time: .standard)) {
            var items: [VSMenuItem] = [
                .item("Compare with File") { onOpen(e) },
                .item("Restore Contents") { onRestore(e) },
                .separator,
                .item("Copy Contents") { UIPasteboard.general.string = e.text }
            ]
            if let k = fileKey {
                items += [.separator, .item("Delete", destructive: true) { LocalHistory.shared.delete(k, e.id) }]
            }
            return items
        }
    }
}

// MARK: - Compare (a saved version ↔ the file now), inline diff like VS Code

struct DiffLine: Identifiable {
    enum Kind { case same, removed, added }
    let id: Int
    let kind: Kind
    let old: Int?
    let new: Int?
    let text: String
}

enum LineDiff {
    // Longest common subsequence of the lines; fine for the files of a course (a few hundred lines)
    static func diff(_ a: [String], _ b: [String]) -> [DiffLine] {
        let n = a.count, m = b.count
        if n * m > 4_000_000 {
            // too big to compare line by line: show everything as replaced
            var out: [DiffLine] = []
            for (i, t) in a.enumerated() { out.append(DiffLine(id: out.count, kind: .removed, old: i + 1, new: nil, text: t)) }
            for (j, t) in b.enumerated() { out.append(DiffLine(id: out.count, kind: .added, old: nil, new: j + 1, text: t)) }
            return out
        }
        var lcs = [[Int32]](repeating: [Int32](repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
        }
        var out: [DiffLine] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                out.append(DiffLine(id: out.count, kind: .same, old: i + 1, new: j + 1, text: a[i]))
                i += 1; j += 1
            } else if j < m, i == n || lcs[i][j + 1] >= lcs[i + 1][j] {
                out.append(DiffLine(id: out.count, kind: .added, old: nil, new: j + 1, text: b[j]))
                j += 1
            } else {
                out.append(DiffLine(id: out.count, kind: .removed, old: i + 1, new: nil, text: a[i]))
                i += 1
            }
        }
        return out
    }
}

struct TimelineCompare: Identifiable {
    let file: String
    let entry: HistoryEntry
    var id: UUID { entry.id }
}

struct CompareOverlay: View {
    let compare: TimelineCompare
    let current: String
    let onRestore: () -> Void
    let onClose: () -> Void
    @State private var lines: [DiffLine] = []

    private var title: String {
        let name = Workspace.displayName(compare.file)
        let when = compare.entry.date.formatted(date: .abbreviated, time: .shortened)
        return "\(name) (\(compare.entry.source) • \(when)) ↔ \(name)"
    }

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
                    diffList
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
            lines = LineDiff.diff(compare.entry.text.components(separatedBy: "\n"),
                                  current.components(separatedBy: "\n"))
        }
        .background {
            Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Codicon(.history, size: 16, color: VS.fg)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(VS.tabActiveFg)
                .lineLimit(1)
            Spacer(minLength: 8)
            let added = lines.filter { $0.kind == .added }.count
            let removed = lines.filter { $0.kind == .removed }.count
            Text("+\(added)").font(.system(size: 12)).foregroundStyle(Color(hex: 0x89D185))
            Text("−\(removed)").font(.system(size: 12)).foregroundStyle(Color(hex: 0xF48771))
            VSButton(title: "Restore", action: onRestore)
                .padding(.leading, 8)
            ActionButton(icon: .close, help: "Close (Esc)", action: onClose)
        }
        .padding(.horizontal, 12)
        .frame(height: VS.tabHeight)
        .background(VS.tabsBar)
    }

    private var diffList: some View {
        GeometryReader { g in
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { l in diffRow(l) }
                }
                .padding(.vertical, 6)
                .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .topLeading)
            }
        }
    }

    // diffEditor.removedLineBackground / insertedLineBackground of VS Code
    private func diffRow(_ l: DiffLine) -> some View {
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
            Text(mark)
                .frame(width: 24)
                .foregroundStyle(VS.fg)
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
