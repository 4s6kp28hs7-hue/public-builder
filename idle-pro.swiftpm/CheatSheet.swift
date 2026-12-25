import SwiftUI
import UIKit

// The views of the cheat sheets (the sheets are in CheatSheets.swift)

// MARK: - Helpers

private func csHex(_ v: UInt32) -> Color {
    Color(red: Double((v >> 16) & 0xFF) / 255,
          green: Double((v >> 8) & 0xFF) / 255,
          blue: Double(v & 0xFF) / 255)
}

fileprivate extension Color {
    func csLighter(_ t: CGFloat) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: Double(r + (1 - r) * t),
                     green: Double(g + (1 - g) * t),
                     blue: Double(b + (1 - b) * t))
    }
}

extension Markup {
    static func attr(_ s: String, size: CGFloat = 14, weight: Font.Weight = .regular,
                     text: Color, code: Color, highlight: [String] = []) -> AttributedString {
        var out = AttributedString()
        var buf = ""
        var inCode = false
        var italic = false
        var bold = false
        
        func flush() {
            guard !buf.isEmpty else { return }
            var run = AttributedString(buf)
            if inCode {
                // a shortcut (⌘R) is too small in the monospaced font
                let keys = buf.contains { "⌘⇧⌥⌃".contains($0) }
                run.font = .system(size: keys ? size : size - 1, weight: weight == .regular ? .regular : .semibold,
                                   design: keys ? .default : .monospaced)
                run.foregroundColor = code
            } else {
                var f = Font.system(size: size, weight: bold ? .bold : weight)
                if italic { f = f.italic() }
                run.font = f
                run.foregroundColor = text
            }
            out.append(run)
            buf = ""
        }
        
        for ch in s {
            if ch == "`" { flush(); inCode.toggle() }
            else if !inCode && ch == "~" { flush(); italic.toggle() }
            else if !inCode && ch == "@" { flush(); bold.toggle() }
            else { buf.append(ch == "ˋ" ? "`" : ch) }
        }
        flush()
        
        mark(&out, highlight)
        return out
    }

    // A piece of code, as it is written
    static func code(_ s: String, size: CGFloat, color: Color, highlight: [String]) -> AttributedString {
        var out = AttributedString(s)
        out.font = .system(size: size, design: .monospaced)
        out.foregroundColor = color
        mark(&out, highlight)
        return out
    }

    // Highlight every occurrence of every search term
    private static func mark(_ out: inout AttributedString, _ highlight: [String]) {
        for term in highlight where !term.isEmpty {
            var ranges: [Range<AttributedString.Index>] = []
            var start = out.startIndex
            while start < out.endIndex,
                  let r = out[start...].range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                ranges.append(r)
                start = r.upperBound
            }
            for r in ranges {
                out[r].backgroundColor = Color(red: 0.92, green: 0.45, blue: 0.0).opacity(0.55)
                out[r].foregroundColor = Color.white
            }
        }
    }
}

// MARK: - The sheet shown (the same in every window), remembered

final class CheatSheetStore: ObservableObject {
    static let shared = CheatSheetStore()
    private static let key = "cheatSheet.id"

    @Published var id: String {
        didSet { if id != oldValue { UserDefaults.standard.set(id, forKey: CheatSheetStore.key) } }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: CheatSheetStore.key) ?? ""
        id = CheatLibrary.entries.contains { $0.id == saved } ? saved : "python"
    }

    var name: String { CheatLibrary.entries.first { $0.id == id }?.name ?? id }

    // ⌥⌘C: the sheet of the language of the open file
    func follow(_ file: String?) {
        guard let f = file else { return }
        let new = CheatLibrary.id(forLanguage: FileTypes.languageID(f), current: id)
        if new != id { id = new }
    }

    func menu() -> [VSMenuItem] {
        var m: [VSMenuItem] = []
        for e in CheatLibrary.entries {
            if e.id == "politecnico" { m.append(.separator) }
            m.append(.item(e.name, checked: e.id == id) { self.id = e.id })
        }
        return m
    }
}

// MARK: - Views

struct CSGroupView: View {
    let group: CSGroup
    let terms: [String]
    private var color: Color { csHex(group.color) }
    private var codeColor: Color { color.csLighter(0.62) }
    
    var body: some View {
        VStack(spacing: 0) {
            ForEach(group.parts) { part in
                VStack(alignment: .leading, spacing: 0) {
                    Text(Markup.attr(part.title, size: 14, weight: .semibold,
                                     text: .white, code: .white, highlight: terms))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(color)
                    if !part.items.isEmpty {         // otherwise only the title, over the next part
                        VStack(alignment: .leading, spacing: part.spacing) {
                            ForEach(Array(part.items.enumerated()), id: \.offset) { pair in
                                if pair.element.hasPrefix("¶") {
                                    codeBlock(Markup.plain(pair.element))
                                        .modifier(tap(part, pair.offset, pair.element))
                                } else {
                                    Text(Markup.attr(pair.element, size: 14, text: Color(white: 0.84),
                                                     code: codeColor, highlight: terms))
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .modifier(tap(part, pair.offset, pair.element))
                                }
                            }
                            if let f = part.footnote {
                                Rectangle().fill(Color.white.opacity(0.15)).frame(width: 80, height: 1)
                                Text(Markup.attr(f, size: 12, text: Color(white: 0.7), code: codeColor))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ZStack { Color(white: 0.12); color.opacity(0.13) })
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // a tap copies the entry or the example; its menu has every piece of code
    private func tap(_ part: CSPart, _ i: Int, _ item: String) -> TapToCopy {
        let c = Markup.copyText(item)
        return TapToCopy(id: "cheatSheet.copy:" + Markup.plain(part.title) + "/\(i + 1)", text: c.text, others: c.all)
    }

    // long lines scroll, so the indentation stays right
    private func codeBlock(_ s: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(Markup.code(s, size: 13, color: codeColor, highlight: terms))
                .lineSpacing(3)
                .fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct CSTableView: View {
    let table: CSTable
    let rows: [Int]
    let terms: [String]
    @State private var width: CGFloat = 0
    private let labelW: CGFloat = 220
    // few columns fill the width, many scroll
    private var colW: CGFloat { max(172, (width - labelW) / CGFloat(max(table.columns.count, 1))) }
    private func color(_ c: Int) -> Color { csHex(table.colors[c]) }
    
    var body: some View {
        VStack(spacing: 0) {
            Text(table.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9).padding(.horizontal, 10)
                .background(Color(white: 0.32))
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Text(table.first)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .frame(width: labelW, alignment: .leading)
                        ForEach(table.columns.indices, id: \.self) { c in
                            Text(table.columns[c])
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .frame(width: colW, alignment: .leading)
                                .background(color(c))
                        }
                    }
                    .background(Color(white: 0.2))
                    ForEach(rows, id: \.self) { r in
                        row(r)
                    }
                }
            }
            .background(Color(white: 0.12))
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    
    private func cellTap(_ cell: String, _ r: Int, _ c: Int) -> TapToCopy {
        let t = Markup.copyText(cell)
        return TapToCopy(id: "cheatSheet.copy:table/\(r + 1).\(c + 1)", text: t.text, others: t.all)
    }

    private func row(_ r: Int) -> some View {
        let item = table.rows[r]
        return HStack(alignment: .top, spacing: 0) {
            Text(Markup.attr(item.label, size: 13, text: Color(white: 0.84), code: Color(white: 0.95),
                             highlight: terms))
            .fixedSize(horizontal: false, vertical: true)       // never cut with "…"
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(width: labelW, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .top)
            ForEach(table.columns.indices, id: \.self) { c in
                let text = item.cells[c].replacingOccurrences(of: "¶", with: "\n")
                Text(Markup.attr(text, size: 13, text: Color(white: 0.8),
                                 code: color(c).csLighter(0.62), highlight: terms))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(width: colW, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .top)
                .modifier(cellTap(item.cells[c], r, c))
                .background(ZStack { Color(white: 0.12); color(c).opacity(0.13) })
            }
        }
        .fixedSize(horizontal: false, vertical: true)       // every cell is as tall as its row
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5)
        }
    }
}

struct CheatSheetOverlay: View {
    // true = shown as an editor tab instead of a floating card
    var embedded: Bool = false
    let onClose: () -> Void
    @ObservedObject private var store = CheatSheetStore.shared
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
    
    var body: some View {
        if embedded {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(VS.editor)
        } else {
            GeometryReader { geo in
                ZStack {
                    Color.black.opacity(0.55)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onClose)
                    content
                        .frame(width: max(300, min(geo.size.width - 40, 760)),
                               height: max(300, min(geo.size.height - 60, 920)))
                        .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.5), radius: 20, y: 8)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }
    
    private var content: some View {
        let terms = CSSearch.terms(query)
        let sheet = CheatLibrary.sheet(store.id)
        let result = sheet.filtered(terms)
        return VStack(spacing: 0) {
            header(sheet)
            searchField
            Rectangle().fill(VS.border).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        Color.clear.frame(height: 2).id("top")     // with the spacing, the space at the top
                        if !terms.isEmpty {
                            resultsLabel(result.count)
                        }
                        ForEach(result.groups) { g in CSGroupView(group: g, terms: terms) }
                        if let t = sheet.table, !result.rows.isEmpty {
                            CSTableView(table: t, rows: result.rows, terms: terms)
                        }
                        if terms.isEmpty, let f = sheet.footer {
                            Text(f)
                                .font(.caption.italic())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    .padding([.horizontal, .bottom], 16)
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
                    .id(sheet.id)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: store.id) { _, _ in proxy.scrollTo("top", anchor: .top) }
                .onChange(of: query) { _, _ in proxy.scrollTo("top", anchor: .top) }
            }
        }
        // ⌘F focuses the search field (hardware keyboard)
        .overlay(alignment: .topLeading) {
            // agent: skip invisible ⌘F shortcut (Claude types in cheatSheet.search)
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
    }
    
    private func resultsLabel(_ n: Int) -> some View {
        HStack(spacing: 8) {
            if n == 0 {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text("No results for “\(query)”")
            } else {
                Text("\(n) result\(n == 1 ? "" : "s")")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }
    
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search functions, methods, errors…", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
                .agentField("cheatSheet.search", "Search the Cheat Sheet (functions, methods, errors)", text: $query,
                            submit: { searchFocused = false }, focus: { searchFocused = true })
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .agentControl("cheatSheet.clearSearch", "Clear the search") { query = "" }
            } else {
                Text("⌘F").font(.caption.weight(.medium)).foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8).frame(height: 26)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(searchFocused ? VS.accent : VS.inputBorder, lineWidth: 1))
        .padding(.horizontal, 18).padding(.bottom, 12)
    }
    
    private func header(_ sheet: CheatSheet) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "book.fill")
                .font(.system(size: 20))
                .foregroundStyle(Theme.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cheat Sheet").font(.system(size: 20, weight: .bold))
                Text(sheet.id == "politecnico" ? sheet.note : sheet.name + " " + sheet.note)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VSMenuControl(id: "cheatSheet.language", label: "Language of the Cheat Sheet", value: sheet.name,
                          items: { store.menu() }) {
                VSMenuValue(text: sheet.name)
            }
            if !embedded {
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 28))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .agentControl("cheatSheet.close", "Close the Cheat Sheet") { onClose() }
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
    }
}
