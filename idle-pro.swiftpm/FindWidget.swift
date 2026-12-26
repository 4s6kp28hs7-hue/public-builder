import SwiftUI
import UIKit

// MARK: - Find / Replace inside the file (the find widget of VS Code)
// ⌘F opens it at the top right of the editor, ⌥⌘F with the Replace row. Aa, ab and .* like VS Code,
// "3 of 12", ↑ ↓ (also ⇧⌘G / ⌘G, Enter / ⇧Enter), Replace and Replace All (one undo step each).
// The matches are tinted behind the text by the editor (iOS has no temporary attributes): the text and its colors don't change.

final class FindModel: ObservableObject {
    @Published var visible = false
    @Published var showReplace = false
    @Published var query = "" { didSet { if query != oldValue { search(keepCurrent: false) } } }
    @Published var replacement = ""
    @Published var matchCase = false { didSet { if matchCase != oldValue { search(keepCurrent: false) } } }
    @Published var wholeWord = false { didSet { if wholeWord != oldValue { search(keepCurrent: false) } } }
    @Published var regex = false { didSet { if regex != oldValue { search(keepCurrent: false) } } }
    @Published private(set) var matches: [NSRange] = []
    @Published private(set) var current = -1
    @Published private(set) var error: String?
    @Published var focusToken = 0                 // changes when ⌘F is pressed again: the field takes the keyboard

    weak var textView: UITextView? {
        didSet {
            if textView !== oldValue {
                clearTint(oldValue)
                if visible { search(keepCurrent: false) }
            }
        }
    }
    private var tinted: [NSRange] = []
    private var refreshWork: DispatchWorkItem?
    static let limit = 5000

    var summary: String {
        if error != nil { return "Invalid" }
        if query.isEmpty { return "No results" }
        if matches.isEmpty { return "No results" }
        let more = matches.count >= FindModel.limit ? "+" : ""
        return current >= 0 ? "\(current + 1) of \(matches.count)\(more)" : "\(matches.count)\(more) results"
    }

    // ⌘F / ⌥⌘F: the selection (one line) becomes the text to find, like VS Code
    func open(replace: Bool) {
        if let tv = textView {
            let ns = tv.textStorage.string as NSString
            let r = tv.selectedRange
            if r.length > 0, r.length < 200, NSMaxRange(r) <= ns.length {
                let s = ns.substring(with: r)
                if !s.contains("\n") { query = s }
            }
        }
        if replace { showReplace = true }
        visible = true
        focusToken &+= 1
        search(keepCurrent: false)
    }

    func close() {
        visible = false
        clearTint(textView)
        matches = []
        current = -1
        if let tv = textView, tv.isEditable { tv.becomeFirstResponder() }
    }

    private func expression() -> NSRegularExpression? {
        error = nil
        guard !query.isEmpty else { return nil }
        var pattern = regex ? query : NSRegularExpression.escapedPattern(for: query)
        if wholeWord { pattern = "\\b(?:" + pattern + ")\\b" }
        do {
            return try NSRegularExpression(pattern: pattern, options: matchCase ? [] : [.caseInsensitive])
        } catch {
            self.error = "Invalid regular expression"
            return nil
        }
    }

    // After typing in the file: the matches are found again a moment later
    func textChanged() {
        guard visible else { return }
        refreshWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.search(keepCurrent: true, select: false) }
        refreshWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    func search(keepCurrent: Bool, select: Bool = true) {
        guard visible, let tv = textView else { return }
        let text = tv.textStorage.string
        let ns = text as NSString
        guard let re = expression() else {
            matches = []
            current = -1
            clearTint(tv)
            return
        }
        var found: [NSRange] = []
        re.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) { m, _, stop in
            guard let r = m?.range, r.length > 0 else { return }
            found.append(r)
            if found.count >= FindModel.limit { stop.pointee = true }
        }
        matches = found
        // the first match from the cursor on (like VS Code)
        let from = keepCurrent && current >= 0 ? (current < found.count ? found[current].location : 0) : tv.selectedRange.location
        current = found.isEmpty ? -1 : (found.firstIndex { $0.location >= from } ?? 0)
        tint(tv)
        if select { reveal() }
    }

    func next() { step(1) }
    func previous() { step(-1) }

    private func step(_ d: Int) {
        if matches.isEmpty { search(keepCurrent: false); if matches.isEmpty { return } }
        current = ((current < 0 ? (d > 0 ? -1 : 0) : current) + d + matches.count) % matches.count
        if let tv = textView { tint(tv) }
        reveal()
    }

    private func reveal() {
        guard let tv = textView, current >= 0, current < matches.count else { return }
        let r = matches[current]
        tv.selectedRange = r
        tv.scrollRangeToVisible(r)
    }

    private func replacementText(for r: NSRange, in text: String, _ re: NSRegularExpression) -> String {
        guard regex, let m = re.firstMatch(in: text, options: [.anchored], range: r) else { return replacement }
        return re.replacementString(for: m, in: text, offset: 0, template: replacement)
    }

    func replaceOne() {
        guard let tv = textView as? CodeTextView, tv.isEditable, let re = expression() else { return }
        if current < 0 || current >= matches.count { search(keepCurrent: false) }
        guard current >= 0, current < matches.count else { return }
        let text = tv.textStorage.string
        let r = matches[current]
        let rep = replacementText(for: r, in: text, re)
        tv.replaceText(r, with: rep)
        tv.selectedRange = NSRange(location: r.location + (rep as NSString).length, length: 0)
        tv.delegate?.textViewDidChange?(tv)
        search(keepCurrent: false)
    }

    func replaceAll() {
        guard let tv = textView as? CodeTextView, tv.isEditable, let re = expression() else { return }
        search(keepCurrent: false, select: false)
        guard !matches.isEmpty else { return }
        let text = tv.textStorage.string
        let ns = text as NSString
        // the new text in one go: a single undo step for every replacement
        let out = NSMutableString(string: ns)
        for r in matches.reversed() {
            out.replaceCharacters(in: r, with: replacementText(for: r, in: text, re))
        }
        let first = matches[0].location
        let changed = matches.count
        tv.replaceText(NSRange(location: 0, length: ns.length), with: out as String)
        tv.selectedRange = NSRange(location: min(first, out.length), length: 0)
        tv.delegate?.textViewDidChange?(tv)
        search(keepCurrent: false, select: false)
        AppNotifications.shared.post("Replaced \(changed) occurrence\(changed == 1 ? "" : "s").")
    }

    // MARK: Tint of the matches (editor.findMatchHighlightBackground / findMatchBackground)

    private func tint(_ tv: UITextView) {
        // drawn by the editor behind the text (IndentGuideView): iOS has no temporary attributes
        guard let ctv = tv as? CodeTextView else { return }
        ctv.findMatches = matches
        ctv.findCurrent = current
        tinted = matches
    }
    
    private func clearTint(_ tv: UITextView?) {
        tinted = []
        guard let ctv = tv as? CodeTextView, !ctv.findMatches.isEmpty else { return }
        ctv.findMatches = []
        ctv.findCurrent = -1
    }
}

// The widget, at the top right of the editor
struct FindWidget: View {
    @ObservedObject var model: FindModel
    @FocusState private var findFocused: Bool
    @FocusState private var replaceFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            ActionButton(icon: model.showReplace ? .chevronDown : .chevronRight, help: "Toggle Replace",
                         size: 20, iconSize: 14) { model.showReplace.toggle() }
                .frame(height: model.showReplace ? 56 : 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    field("Find", text: $model.query, focus: $findFocused) {
                        HStack(spacing: 0) {
                            toggle(.caseSensitive, "Match Case (⌥⌘C)", $model.matchCase)
                            toggle(.wholeWord, "Match Whole Word (⌥⌘W)", $model.wholeWord)
                            toggle(.regex, "Use Regular Expression (⌥⌘R)", $model.regex)
                        }
                    }
                    .onSubmit { model.next(); findFocused = true }
                    Text(model.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(model.matches.isEmpty && !model.query.isEmpty ? VS.errorFg : VS.fg)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(minWidth: 48, maxWidth: 74, alignment: .leading)
                    ActionButton(icon: .arrowUp, help: "Previous Match (⇧⌘G)", size: 22, iconSize: 14,
                                 enabled: !model.matches.isEmpty) { model.previous() }
                    ActionButton(icon: .arrowDown, help: "Next Match (⌘G)", size: 22, iconSize: 14,
                                 enabled: !model.matches.isEmpty) { model.next() }
                    ActionButton(icon: .close, help: "Close (Escape)", size: 22, iconSize: 14) { model.close() }
                        .keyboardShortcut(.escape, modifiers: [])
                }
                if model.showReplace {
                    HStack(spacing: 4) {
                        field("Replace", text: $model.replacement, focus: $replaceFocused) { EmptyView() }
                            .onSubmit { model.replaceOne(); replaceFocused = true }
                        ActionButton(icon: .replace, help: "Replace (⇧⌘1)", size: 22, iconSize: 14,
                                     enabled: !model.matches.isEmpty) { model.replaceOne() }
                        ActionButton(icon: .replaceAll, help: "Replace All (⌥⌘↩)", size: 22, iconSize: 14,
                                     enabled: !model.matches.isEmpty) { model.replaceAll() }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, 2)
        .padding(.trailing, 6)
        .background(VS.widget)
        .overlay(alignment: .leading) {
            // the bar on the left of VS Code's find widget
            Rectangle().fill(VS.accent).frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(VS.widgetBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.36), radius: 8, y: 2)
        .onAppear { findFocused = true }
        .onChange(of: model.focusToken) { _, _ in findFocused = true }
    }

    private func toggle(_ icon: CI, _ help: String, _ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Codicon(icon, size: 14, color: on.wrappedValue ? Color.white : VS.fg)
                .frame(width: 20, height: 20)
                .background(on.wrappedValue ? VS.accent.opacity(0.45) : Color.clear, in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(on.wrappedValue ? VS.accent : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .agentControl(AgentUI.autoID(help)?.replacingOccurrences(of: "button.", with: "find."), help, role: "toggle",
                      selected: on.wrappedValue) { on.wrappedValue.toggle() }
    }

    private func field<Trailing: View>(_ placeholder: String, text: Binding<String>, focus: FocusState<Bool>.Binding,
                                       @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 2) {
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(VS.fg)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused(focus)
                .agentField("find." + placeholder.lowercased(), placeholder + " (in the open file, ⌘F)", text: text,
                            focus: { focus.wrappedValue = true })
            trailing()
        }
        .padding(.horizontal, 5)
        .frame(minWidth: 90, maxWidth: 236)          // a narrow editor (split, chat open): the field gets shorter
        .frame(height: 24)
        .background(VS.input)
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(focus.wrappedValue ? VS.accent : VS.inputBorder, lineWidth: 1))
    }
}

// Shown only while the widget is open (its own observed object: the editor isn't redrawn while typing in it)
struct FindOverlay: View {
    @ObservedObject var model: FindModel
    var body: some View {
        if model.visible {
            FindWidget(model: model)
                .padding(.top, 2)
                .padding(.leading, 6)
                .padding(.trailing, 18)
        }
    }
}

// MARK: - The window of plt.show() (Figure 1, 2…): over the editor, it can be moved, shared and closed

struct PlotWindow: View {
    @ObservedObject var py: PythonRunner
    @State private var offset: CGSize = .zero
    @State private var dragBase: CGSize?         // where it was when the drag began
    
    var body: some View {
        if !py.plots.isEmpty {
            GeometryReader { geo in window(geo.size) }
                .transition(.opacity)
        }
    }

    // the exact size of the picture (at most 560 × 420): the window has no empty strip under it
    private func fitted(_ img: UIImage) -> CGSize {
        let w = max(1, img.size.width), h = max(1, img.size.height)
        let k = min(560 / w, 420 / h)
        return CGSize(width: (w * k).rounded(), height: (h * k).rounded())
    }

    // free to move, but a piece of its title bar always stays in reach
    private func inReach(_ o: CGSize, _ width: CGFloat, _ area: CGSize) -> CGSize {
        CGSize(width: min(max(o.width, 30 + 80 - area.width), 30 + width - 80),
               height: min(max(o.height, -70), max(0, area.height - 70 - 30)))
    }

    @ViewBuilder private func window(_ area: CGSize) -> some View {
        if !py.plots.isEmpty {
            let i = min(max(py.plotIndex, 0), py.plots.count - 1)
            let img = py.plots[i]
            let size = fitted(img)
            let width = max(size.width, 220)
            let place = inReach(offset, width, area)
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Codicon(.graph, size: 14, color: VS.fg)
                    Text("Figure \(i + 1)" + (py.plots.count > 1 ? " of \(py.plots.count)" : ""))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(VS.fg)
                    Spacer(minLength: 8)
                    if py.plots.count > 1 {
                        ActionButton(icon: .arrowUp, help: "Previous Figure", size: 22, iconSize: 13, enabled: i > 0, agentID: "plot.previous") {
                            py.plotIndex = i - 1
                        }
                        ActionButton(icon: .arrowDown, help: "Next Figure", size: 22, iconSize: 13, enabled: i < py.plots.count - 1, agentID: "plot.next") {
                            py.plotIndex = i + 1
                        }
                    }
                    ShareLink(item: Image(uiImage: img), preview: SharePreview("Figure \(i + 1)", image: Image(uiImage: img))) {
                        Codicon(.cloudUpload, size: 14, color: VS.fg).frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Share or Save the Figure")
                    ActionButton(icon: .close, help: "Close the Figures", size: 22, iconSize: 13, agentID: "plot.close") {
                        py.plots = []
                        py.plotIndex = 0
                        offset = .zero
                        dragBase = nil
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(VS.titleBar)
                .contentShape(Rectangle())
                // .global: measured on the screen. Measured on the title bar, which moves too, it went in jerks
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { v in
                        let b = dragBase ?? place
                        if dragBase == nil { dragBase = b }
                        offset = inReach(CGSize(width: b.width + v.translation.width, height: b.height + v.translation.height), width, area)
                    }
                    .onEnded { _ in dragBase = nil })
                Image(uiImage: img)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .frame(maxWidth: .infinity)
                    .background(Color.white)
            }
            .frame(width: width)
            .background(VS.titleBar)
            .agentCover("plot")
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 14, y: 4)
            .offset(x: place.width, y: place.height)
            .padding(.top, 70)
            .padding(.trailing, 30)
            .frame(width: area.width, height: area.height, alignment: .topTrailing)
        }
    }
}
