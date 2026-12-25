import SwiftUI
import UIKit

// MARK: - Model

enum CompletionKey { case up, down, accept, dismiss }

struct Suggestion: Identifiable, Equatable {
    enum Kind: Int {
        case function, method, variable, keyword, module
        
        var letter: String {
            switch self {
            case .function: return "f"
            case .method: return "m"
            case .variable: return "v"
            case .keyword: return "k"
            case .module: return "M"
            }
        }
        
        var color: Color {
            switch self {
            case .function, .method: return Color(hex: 0xB180D7)
            case .variable: return Color(hex: 0x75BEFF)
            case .keyword: return Color(hex: 0xCCCCCC)
            case .module: return Color(hex: 0xCCCCCC)
            }
        }
        
        // The icons of the VS Code suggest widget
        var icon: CI {
            switch self {
            case .function, .method: return .symbolMethod
            case .variable: return .symbolVariable
            case .keyword: return .symbolKeyword
            case .module: return .symbolModule
            }
        }
    }
    
    let name: String
    let kind: Kind
    let badge: String
    let signature: String?
    let doc: String?
    var insertText: String? = nil       // an extension can insert something else than the name
    
    var isCall: Bool { kind == .function || kind == .method }
    var id: String { "\(kind.rawValue):\(badge):\(name)" }
}

// What the popup shows. Kept apart from the rest of the app so typing only redraws the popup.
final class CompletionModel: ObservableObject {
    @Published var suggestions: [Suggestion] = []
    @Published var selected = 0
    var accept: ((Suggestion) -> Void)?
}

// MARK: - Completer (descriptions come from the cheat sheet)

enum Completer {
    struct Entry {
        let name: String
        let receiver: String?     // "s", "l", "math"… or nil for a plain function
        let signature: String
        let doc: String?
    }
    
    static let keywords = [
        "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class", "continue",
        "def", "del", "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in",
        "is", "lambda", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with", "yield"
    ]
    
    static let modules = [
        "math", "random", "csv", "copy", "pprint", "operator", "string", "sys", "os", "json", "time",
        "datetime", "itertools", "collections", "statistics", "re"
    ]
    
    // Receivers in the cheat sheet that are modules, not variables
    static let moduleReceivers: Set<String> = [
        "math", "random", "csv", "copy", "json", "re", "collections", "datetime", "itertools", "statistics",
        "time", "os", "sys", "functools"
    ]
    // Names of the sheet that aren't functions of Python (f is any function, Path has to be imported)
    private static let notBuiltins: Set<String> = ["f", "Path"]
    
    // The names people type most, shown first
    static let common: [String] = [
        "print", "input", "range", "len", "int", "str", "float", "list", "return", "for", "while", "if",
        "elif", "else", "def", "import", "from", "in", "True", "False", "None", "and", "or", "not",
        "append", "split", "join", "strip", "lower", "upper", "replace", "find", "sort", "keys", "values",
        "items", "get", "pop", "enumerate", "sorted", "sum", "max", "min", "open", "break", "continue",
        "readline", "write", "close"
    ]
    
    private static let extraBuiltins: [(String, String)] = [
        ("bool", "bool(x)"), ("tuple", "tuple(cont)"), ("zip", "zip(a, b)"), ("map", "map(f, cont)"),
        ("filter", "filter(f, cont)"), ("isinstance", "isinstance(x, type)"), ("type", "type(x)"),
        ("reversed", "reversed(seq)"), ("any", "any(cont)"), ("all", "all(cont)"), ("divmod", "divmod(a, b)"),
        ("pow", "pow(a, b)"), ("iter", "iter(x)"), ("next", "next(it)"), ("format", "format(x, fmt)"),
        ("help", "help(x)"), ("id", "id(x)"), ("hash", "hash(x)"), ("super", "super()")
    ]
    
    private static let memberRx = try! NSRegularExpression(pattern: #"^([A-Za-z_]\w*)\.([A-Za-z_]\w*)\("#)
    private static let funcRx = try! NSRegularExpression(pattern: #"^(?:[A-Za-z_]\w*\s*=\s*)?([A-Za-z_]\w*)\("#)
    private static let wordRx = try! NSRegularExpression(pattern: #"[A-Za-z_][A-Za-z0-9_]*"#)
    
    // "s.upper()" -> ("upper", "s"); "len(cont)" -> ("len", nil)
    static func callName(_ s: String) -> (name: String, receiver: String?)? {
        let ns = s as NSString
        let full = NSRange(location: 0, length: ns.length)
        if let m = memberRx.firstMatch(in: s, range: full) {
            return (ns.substring(with: m.range(at: 2)), ns.substring(with: m.range(at: 1)))
        }
        if let m = funcRx.firstMatch(in: s, range: full) {
            return (ns.substring(with: m.range(at: 1)), nil)
        }
        return nil
    }
    
    // Every function and method of the cheat sheet, with its description
    static let entries: [Entry] = {
        var out: [Entry] = []
        var seen = Set<String>()
        func add(_ e: Entry) {
            let key = (e.receiver ?? "") + "." + e.name
            if seen.contains(key) { return }
            seen.insert(key)
            out.append(e)
        }
        for g in CheatLibrary.sheet("python").groups {
            for p in g.parts {
                for item in p.items {
                    guard let colon = item.range(of: "`:") else { continue }
                    let head = String(item[..<colon.lowerBound]) + "`"
                    let doc = Markup.plain(String(item[colon.upperBound...]))
                        .trimmingCharacters(in: .whitespaces)
                    let pieces = head.components(separatedBy: "`")
                    var i = 1
                    while i < pieces.count {
                        if let c = callName(pieces[i]), !notBuiltins.contains(c.name) {
                            add(Entry(name: c.name, receiver: c.receiver, signature: pieces[i],
                                      doc: doc.isEmpty ? nil : doc))
                        }
                        i += 2
                    }
                }
            }
        }
        for n in ["sin", "cos", "tan", "exp", "log", "sqrt"] {
            add(Entry(name: n, receiver: "math", signature: "math.\(n)(a)",
                      doc: "Function of math. It can raise ValueError."))
        }
        add(Entry(name: "abs", receiver: nil, signature: "abs(a)", doc: "Absolute value |a|."))
        for (n, s) in extraBuiltins { add(Entry(name: n, receiver: nil, signature: s, doc: nil)) }
        return out
    }()
    
    static func badge(_ receiver: String?) -> String {
        guard let r = receiver else { return "builtin" }
        switch r {
        case "s", "s1": return "str"
        case "l", "l1": return "list"
        case "d": return "dict"
        case "t", "t1": return "set"
        case "u", "u1": return "tuple"
        case "seq": return "sequence"
        case "cont": return "container"
        case "f": return "file"
        case "p": return "Path"
        case "m": return "match"
        case "c": return "Counter"
        case "x": return "date"
        default: return r
        }
    }
    
    // Words already used in the file (variables, function names), except the one being typed
    static func fileWords(_ ns: NSString, excluding r: NSRange) -> [String] {
        var order: [String] = []
        var seen = Set<String>()
        let skip = Set(keywords)
        wordRx.enumerateMatches(in: ns as String, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m = m, m.range.length >= 2, m.range.location != r.location else { return }
            let w = ns.substring(with: m.range)
            if skip.contains(w) || seen.contains(w) { return }
            if let f = w.first, f.isNumber { return }
            seen.insert(w)
            order.append(w)
        }
        return order
    }
    
    private static func rank(_ s: Suggestion, _ prefix: String) -> Int {
        var r: Int
        if let i = common.firstIndex(of: s.name) {
            r = i
        } else if s.kind == .variable {
            r = 60
        } else {
            r = 100 + s.kind.rawValue * 10
        }
        if !s.name.hasPrefix(prefix) { r += 200 }     // case doesn't match exactly
        return r
    }
    
    // Range of the word being typed and the suggestions for it, or nil when nothing fits
    static func complete(_ ns: NSString, _ cursor: Int) -> (NSRange, [Suggestion])? {
        guard cursor <= ns.length else { return nil }
        if let n = AutoPair.char(ns, cursor), AutoPair.isWord(n) { return nil }
        
        var start = cursor
        while start > 0, let c = AutoPair.char(ns, start - 1), AutoPair.isWord(c) { start -= 1 }
        let range = NSRange(location: start, length: cursor - start)
        let prefix = ns.substring(with: range)
        if let f = prefix.first, f.isNumber { return nil }
        guard case .code = AutoPair.context(ns, cursor) else { return nil }
        
        var receiver: String?
        let member = start > 0 && AutoPair.char(ns, start - 1) == "."
        if member {
            var rs = start - 1
            while rs > 0, let c = AutoPair.char(ns, rs - 1), AutoPair.isWord(c) { rs -= 1 }
            let r = ns.substring(with: NSRange(location: rs, length: start - 1 - rs))
            guard let f = r.first, !f.isNumber else { return nil }
            receiver = r
        } else if prefix.isEmpty {
            return nil
        }
        
        let lower = prefix.lowercased()
        func fits(_ n: String) -> Bool { lower.isEmpty || n.lowercased().hasPrefix(lower) }
        
        var list: [Suggestion] = []
        if let r = receiver {
            let isModule = moduleReceivers.contains(r)
            var chosen: [String: Entry] = [:]
            var order: [String] = []
            for e in entries {
                guard let er = e.receiver, fits(e.name) else { continue }
                if isModule ? (er != r) : moduleReceivers.contains(er) { continue }
                if let old = chosen[e.name] {
                    if old.receiver != r && er == r { chosen[e.name] = e }
                } else {
                    chosen[e.name] = e
                    order.append(e.name)
                }
            }
            list = order.compactMap { chosen[$0] }.map {
                Suggestion(name: $0.name, kind: isModule ? .function : .method,
                           badge: badge($0.receiver), signature: $0.signature, doc: $0.doc)
            }
        } else {
            for e in entries where e.receiver == nil && fits(e.name) {
                list.append(Suggestion(name: e.name, kind: .function, badge: "builtin",
                                       signature: e.signature, doc: e.doc))
            }
            for k in keywords where fits(k) {
                list.append(Suggestion(name: k, kind: .keyword, badge: "keyword", signature: nil, doc: nil))
            }
            for m in modules where fits(m) {
                list.append(Suggestion(name: m, kind: .module, badge: "module",
                                       signature: "import \(m)", doc: nil))
            }
            let known = Set(list.map(\.name))
            for w in fileWords(ns, excluding: range) where fits(w) && !known.contains(w) {
                list.append(Suggestion(name: w, kind: .variable, badge: "in this file", signature: nil, doc: nil))
            }
        }
        
        // Nothing to suggest beyond what is already typed
        list.removeAll { $0.name == prefix }
        guard !list.isEmpty else { return nil }
        
        list.sort {
            let a = rank($0, prefix), b = rank($1, prefix)
            if a != b { return a < b }
            if $0.name.count != $1.name.count { return $0.name.count < $1.name.count }
            return $0.name < $1.name
        }
        return (range, Array(list.prefix(8)))
    }
}

// MARK: - Popup

struct CompletionPopup: View {
    @ObservedObject var model: CompletionModel
    let width: CGFloat
    
    static let rowHeight: CGFloat = 24
    static let padding: CGFloat = 1
    
    static func height(_ model: CompletionModel) -> CGFloat {
        let rows = CGFloat(model.suggestions.count) * rowHeight + padding * 2
        let i = min(model.selected, max(model.suggestions.count - 1, 0))
        guard model.suggestions.indices.contains(i) else { return rows }
        let s = model.suggestions[i]
        return rows + ((s.signature != nil || s.doc != nil) ? 80 : 0)
    }
    
    private var current: Suggestion? {
        model.suggestions.indices.contains(model.selected) ? model.suggestions[model.selected] : nil
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.suggestions.enumerated()), id: \.element.id) { pair in
                row(pair.element, pair.offset == model.selected)
            }
            if let s = current, s.signature != nil || s.doc != nil {
                Rectangle().fill(VS.widgetBorder).frame(height: 1)
                VStack(alignment: .leading, spacing: 4) {
                    if let sig = s.signature {
                        Text(sig)
                            .font(MonoFont.font(12))
                            .foregroundStyle(VS.fg)
                            .lineLimit(1)
                    }
                    if let d = s.doc {
                        Text(d)
                            .font(.system(size: 12))
                            .foregroundStyle(VS.descFg)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
        }
        .padding(CompletionPopup.padding)
        .frame(width: width, alignment: .leading)
        .background(VS.widget, in: RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(VS.widgetBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
    }
    
    private func row(_ s: Suggestion, _ sel: Bool) -> some View {
        HStack(spacing: 6) {
            Codicon(s.kind.icon, size: 16, color: s.kind.color)
            Text(s.name)
                .font(MonoFont.font(13))
                .foregroundStyle(sel ? Color.white : VS.fg)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(s.badge)
                .font(.system(size: 12))
                .foregroundStyle(VS.descFg)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .frame(height: CompletionPopup.rowHeight)
        .background(sel ? VS.listActiveSel : Color.clear)
        .overlay(Rectangle().stroke(sel ? VS.accent : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { model.accept?(s) }
        .agentControl("completion:" + s.name, "Suggestion \(s.name)\(s.badge.isEmpty ? "" : " (" + s.badge + ")")",
                      role: "option", selected: sel) { model.accept?(s) }
    }
}
