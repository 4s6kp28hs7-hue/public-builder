import SwiftUI
import UIKit

// MARK: - Clipboard: the texts copied in Idle Pro (phase C, 25 Dec, asked by Tommaso)
// Every copy made in the app goes through the clipboard of iPadOS, which tells when it changes: one place for all.
// From the other apps only what is pasted in the code or in the terminal (iPadOS lets nobody read more than that).
// Never keys, passwords or the secret address of the connector.

struct Clip: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var date = Date()
    var pinned = false
}

final class Clips: ObservableObject {
    static let shared = Clips()
    static let limits = [20, 50, 100, 200]

    @Published private(set) var items: [Clip] = []
    private var ignored: Set<Int> = []           // changes of the clipboard that must not be kept
    private var saving: DispatchWorkItem?
    private var started = false

    private static var file: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u.appendingPathComponent("clipboard.json")
    }

    private init() {
        if let d = try? Data(contentsOf: Clips.file), let saved = try? JSONDecoder().decode([Clip].self, from: d) { items = saved }
    }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UIPasteboard.changedNotification, object: nil, queue: .main) { [weak self] _ in
            // after the code that copied has said whether it was a secret
            DispatchQueue.main.async { self?.changed() }
        }
    }

    private func changed() {
        let board = UIPasteboard.general
        guard SettingsStore.shared.clipboardHistory, ignored.remove(board.changeCount) == nil,
              MainActor.assumeIsolated({ UIApplication.shared.applicationState == .active }), board.hasStrings, let s = board.string else { return }
        record(s)
    }

    // The copies that stay out of the history
    static func copySecret(_ s: String) {
        UIPasteboard.general.string = s
        shared.ignoreLast()
    }

    func ignoreLast() { ignored.insert(UIPasteboard.general.changeCount) }

    func record(_ s: String) {
        guard SettingsStore.shared.clipboardHistory, s.utf8.count <= 200_000,
              s.contains(where: { !$0.isWhitespace }), !Clips.looksSecret(s) else { return }
        var list = items
        if let i = list.firstIndex(where: { $0.text == s }) {
            var c = list.remove(at: i)
            c.date = Date()
            list.insert(c, at: 0)
        } else {
            list.insert(Clip(text: s), at: 0)
        }
        items = Clips.trimmed(list)
        save()
    }

    // what a paste put in a text (code, terminal)
    func recordPaste(_ s: String) {
        if s != items.first?.text { record(s) }
    }

    // the fixed ones don't count, and are never thrown away
    private static func trimmed(_ list: [Clip]) -> [Clip] {
        var left = SettingsStore.shared.clipboardItems
        return list.filter { c in
            if c.pinned { return true }
            left -= 1
            return left >= 0
        }
    }

    func limitChanged() { items = Clips.trimmed(items); save() }

    func use(_ c: Clip) { UIPasteboard.general.string = c.text; record(c.text) }

    func togglePin(_ c: Clip) {
        guard let i = items.firstIndex(where: { $0.id == c.id }) else { return }
        items[i].pinned.toggle()
        items = Clips.trimmed(items)
        save()
    }

    func delete(_ c: Clip) { items.removeAll { $0.id == c.id }; save() }
    func clear() { items.removeAll { !$0.pinned }; save() }

    private func save() {
        saving?.cancel()
        let list = items
        let w = DispatchWorkItem {
            guard let d = try? JSONEncoder().encode(list) else { return }
            try? d.write(to: Clips.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        saving = w
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    // keys of the AI services, of GitHub, of AWS; private keys; access tokens
    private static let secret = try? NSRegularExpression(pattern:
        "(sk-|gh[pousr]_|github_pat_|AIza|xox[abps]-|AKIA|glpat-|hf_)[A-Za-z0-9_\\-]{12,}|-----BEGIN [A-Z ]*PRIVATE KEY|eyJ[A-Za-z0-9_\\-]{10,}\\.[A-Za-z0-9_\\-]{10,}\\.|/mcp/[A-Za-z0-9_\\-]{16,}")

    static func looksSecret(_ s: String) -> Bool {
        secret?.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }
}

// MARK: - The list, under its button of the title bar

struct ClipboardMenu: View {
    @ObservedObject private var clips = Clips.shared
    let onClose: () -> Void
    @State private var query = ""
    @State private var copied: UUID?
    @State private var listHeight: CGFloat = 400

    private var shown: [Clip] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? clips.items : clips.items.filter { $0.text.localizedCaseInsensitiveContains(q) }
        return list.filter(\.pinned) + list.filter { !$0.pinned }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                panel(max(120, geo.size.height - VS.titleBarHeight - 150))
                    .frame(width: min(360, geo.size.width - 16))
                    .background(VS.widget, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.4), radius: 14, y: 6)
                    .padding(.top, VS.titleBarHeight - 2)
                    .padding(.trailing, 8)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
        }
        .background {
            Button("") { onClose() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private func panel(_ most: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Clipboard").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                Spacer()
                if clips.items.contains(where: { !$0.pinned }) {
                    Button("Clear All") { askClear() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12)).foregroundStyle(VS.accent)
                        .agentControl("clipboard.clear", "Clear All (the fixed ones stay)") { askClear() }
                }
            }
            .padding(.horizontal, 8).padding(.top, 4)
            if clips.items.count > 6 { search }
            if shown.isEmpty {
                Text(clips.items.isEmpty ? "What you copy in Idle Pro appears here. Tap a text to copy it again." : "No results.")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg)
                    .padding(8)
            } else {
                ScrollView {
                    rows.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .frame(height: min(most, listHeight))
            }
        }
        .padding(6)
    }

    private var rows: some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, c in
                ClipRow(clip: c, number: i + 1, copied: copied == c.id, onUse: { use(c) })
            }
        }
    }

    private var search: some View {
        HStack(spacing: 6) {
            Codicon(.search, size: 13, color: VS.descFg)
            TextField("Search", text: $query)
                .font(.system(size: 12)).foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .agentField("clipboard.search", "Search the clipboard history", text: $query)
        }
        .padding(.horizontal, 8).frame(height: 26)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(VS.inputBorder, lineWidth: 1))
        .padding(.horizontal, 4)
    }

    private func use(_ c: Clip) {
        clips.use(c)
        copied = c.id
        // the ✓ for a moment, then the code is free for the paste
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { onClose() }
    }

    private func askClear() {
        AppQuestion.delete("Clear the clipboard history?", "The fixed texts stay.", button: "Clear All") { clips.clear() }
    }
}

struct ClipRow: View {
    let clip: Clip
    let number: Int
    let copied: Bool
    let onUse: () -> Void
    @State private var hover = false

    // the first lines, without the indentation they have in common
    private var preview: String {
        let lines = clip.text.prefix(600).split(separator: "\n").prefix(3).map(String.init)
        let indent = lines.map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        return lines.map { String($0.dropFirst(indent)) }.joined(separator: "\n")
    }

    private var detail: String {
        let n = clip.text.split(separator: "\n", omittingEmptySubsequences: false).count
        return RelativeTime.short(clip.date) + (n > 1 ? " · \(n) lines" : "")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(preview)
                    .font(MonoFont.font(11.5)).foregroundStyle(VS.fg)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(copied ? "Copied" : detail)
                    .font(.system(size: 11)).foregroundStyle(copied ? VS.accent : VS.descFg)
            }
            ActionButton(icon: clip.pinned ? .pinned : .pin, help: clip.pinned ? "Unpin" : "Pin: keep it at the top", size: 22, iconSize: 13,
                         agentID: "clipboard.pin:\(number)") { Clips.shared.togglePin(clip) }
            ActionButton(icon: .close, help: "Remove from the history", size: 22, iconSize: 13,
                         agentID: "clipboard.delete:\(number)") { Clips.shared.delete(clip) }
        }
        .padding(.leading, 8).padding(.trailing, 4).padding(.vertical, 6)
        .background(hover || copied ? VS.listHover : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: onUse)
        .agentControl("clipboard.item:\(number)", "Copy again: " + String(clip.text.prefix(80)), action: onUse)
    }
}

// MARK: - A tap copies (Cheat Sheet): the background flashes, and says so

struct TapToCopy: ViewModifier {
    let id: String
    let text: String
    var others: [String] = []                    // the pieces of code of the entry, in its menu
    @State private var done = false

    func body(content: Content) -> some View {
        content
            .background(VS.accent.opacity(done ? 0.35 : 0), in: RoundedRectangle(cornerRadius: 4))
            .overlay(alignment: .topTrailing) {
                if done {
                    Text("Copied").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(VS.accent, in: Capsule())
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { copy(text) }
            .agentControl(id, "Copy: " + String(text.prefix(80))) { copy(text) }
            .vsContextMenu(agent: id) {
                others.map { t in VSMenuItem.item("Copy " + String(t.prefix(40)).replacingOccurrences(of: "\n", with: " ")) { copy(t) } }
            }
    }

    private func copy(_ t: String) {
        guard !t.isEmpty else { return }
        UIPasteboard.general.string = t
        withAnimation(.easeOut(duration: 0.1)) { done = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { withAnimation(.easeOut(duration: 0.25)) { done = false } }
    }
}

extension Markup {
    // what a tap on an entry copies: the code it starts with, or its first code, or its text; and all its pieces of code
    static func copyText(_ s: String) -> (text: String, all: [String]) {
        if s.hasPrefix("¶") { let c = plain(s); return (c, [c]) }
        var codes: [String] = []
        for (i, p) in s.split(separator: "`", omittingEmptySubsequences: false).enumerated() where i % 2 == 1 {
            let c = p.replacingOccurrences(of: "ˋ", with: "`").replacingOccurrences(of: "¶", with: "\n")
            if !c.isEmpty && !codes.contains(c) { codes.append(c) }
        }
        let whole = plain(s.replacingOccurrences(of: "↘", with: "")).trimmingCharacters(in: .whitespaces)
        return (codes.first ?? whole, codes.contains(whole) ? codes : codes + [whole])
    }
}

// MARK: - The page of an editor without files: start something, or go on

struct StartPage: View {
    let recent: [String]
    let onNew: () -> Void
    let onOpenFolder: () -> Void
    let onGoToFile: () -> Void
    let onGuide: () -> Void
    let onCheatSheet: (() -> Void)?
    let onOpen: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 26) {
                    if geo.size.height > 380 {
                        AppLogo(size: 76, color: Color(white: 0.75), second: 0.6).opacity(0.13)
                    }
                    let wide = geo.size.width >= 540 && !recent.isEmpty
                    let place = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 44)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
                    place {
                        start.frame(width: min(250, geo.size.width - 40), alignment: .leading)
                        if !recent.isEmpty {
                            recentList.frame(width: min(250, geo.size.width - 40), alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 2) {
            title("Start")
            StartRow(id: "welcome.newFile", icon: .newFile, title: "New File…", keys: "⌘N", action: onNew)
            StartRow(id: "welcome.openFolder", icon: .folderOpened, title: "Open Folder…", keys: "⇧⌘O", action: onOpenFolder)
            StartRow(id: "welcome.goToFile", icon: .search, title: "Go to File…", keys: "⌘P", action: onGoToFile)
            if let c = onCheatSheet { StartRow(id: "welcome.cheatSheet", icon: .book, title: "Cheat Sheet", keys: "⌥⌘C", action: c) }
            StartRow(id: "welcome.guide", icon: .info, title: "How to Use", keys: "", action: onGuide)
        }
    }

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 2) {
            title("Recent")
            ForEach(recent, id: \.self) { p in
                StartRow(id: "welcome.recent:" + p, file: p, title: Workspace.displayName(p), detail: Workspace.parent(p)) { onOpen(p) }
            }
        }
    }

    private func title(_ s: String) -> some View {
        Text(s).font(.system(size: 15)).foregroundStyle(VS.fg).padding(.leading, 6).padding(.bottom, 6)
    }
}

struct StartRow: View {
    let id: String
    var icon: CI = .newFile
    var file: String? = nil
    let title: String
    var keys = ""
    var detail = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let f = file { FileIcon(path: f) } else { Codicon(icon, size: 16, color: VS.accent) }
                Text(title).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1).layoutPriority(1)
                if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1).truncationMode(.middle) }
                Spacer(minLength: 4)
                if !keys.isEmpty { Text(keys).font(.system(size: 12)).foregroundStyle(VS.descFg) }
            }
            .padding(.horizontal, 6).frame(height: 28)
            .background(hover ? VS.listHover : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .agentControl(id, title, action: action)
    }
}
