import UIKit

// MARK: - Colors of the web languages (HTML, CSS, JavaScript, JSON, SQL). The type SyntaxLanguage and the
// colors of every other language are in Languages.swift.

enum WebSyntax {
    typealias Rule = (NSRegularExpression, KeyPath<SyntaxTheme, UInt32>)
    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }

    // MARK: JavaScript
    static let jsRules: [Rule] = [
        (rx(#"\b\d+(\.\d+)?([eE][+-]?\d+)?n?\b|\b0[xX][0-9a-fA-F]+\b"#), \.number),
        (rx(#"\b[A-Za-z_$][\w$]*(?=\s*\()"#), \.function),
        (rx(#"\b(console|document|window|Math|JSON|Array|Object|String|Number|Boolean|Promise|Date|Map|Set|RegExp|Error|fetch|setTimeout|setInterval|clearTimeout|clearInterval|localStorage|parseInt|parseFloat|alert|requestAnimationFrame)\b"#),
         \.builtin),
        (rx(#"\b(true|false|null|undefined|NaN|Infinity|this)\b"#), \.constant),
        (rx(#"\b(break|case|catch|class|const|continue|debugger|default|delete|do|else|export|extends|finally|for|function|if|import|in|instanceof|let|new|of|return|super|switch|throw|try|typeof|var|void|while|with|yield|async|await|static|from|as)\b"#),
         \.keyword),
        (rx(#"(?<=\bclass )[A-Za-z_$][\w$]*|(?<=\bnew )[A-Z][\w$]*"#), \.className),
    ]
    // strings, template literals and comments together: whichever starts first wins
    static let jsStringsComments = rx(#"//[^\n]*|/\*[\s\S]*?\*/|"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`"#)

    // MARK: CSS
    static let cssRules: [Rule] = [
        (rx(#"[^{};/\s][^{};/]*(?=\{)"#), \.function),                      // selectors
        (rx(#"[\w-]+(?=\s*:[^;{}]*[;}])"#), \.constant),                    // properties
        (rx(#"-?\b\d+(\.\d+)?(px|em|rem|%|vh|vw|vmin|vmax|s|ms|deg|fr|pt)?\b|#[0-9a-fA-F]{3,8}\b"#), \.number),
        (rx(#"@[\w-]+|!important"#), \.keyword),
        (rx(#"\b[\w-]+(?=\()"#), \.builtin),                                // rgb(), var(), calc()…
    ]
    static let cssStringsComments = rx(#"/\*[\s\S]*?\*/|"[^"\n]*"|'[^'\n]*'"#)

    // MARK: HTML
    static let htmlRules: [Rule] = [
        (rx(#"(?<=</?)[A-Za-z][\w:-]*"#), \.constant),                     // tag names
        (rx(#"(?<=\s)[A-Za-z_:@][\w:.-]*(?=\s*=)"#), \.builtin),           // attributes
        (rx(#"&#?\w+;"#), \.constant),                                      // entities
        (rx(#"<!DOCTYPE[^>]*>"#), \.keyword),
    ]
    static let htmlStrings = rx(#"(?<==)\s*("[^"]*"|'[^']*')"#)
    static let htmlComments = rx(#"<!--[\s\S]*?-->"#)
    static let scriptBlocks = rx(#"<script\b[^>]*>([\s\S]*?)</script>"#)
    static let styleBlocks = rx(#"<style\b[^>]*>([\s\S]*?)</style>"#)

    // MARK: SQL (keywords in any case)
    static let sqlRules: [Rule] = [
        (rx(#"\b\d+(\.\d+)?\b"#), \.number),
        (rx(#"\b[A-Za-z_]\w*(?=\s*\()"#), \.function),
        (rx(#"(?i)\b(integer|int|text|real|numeric|blob|varchar|char|boolean|date|datetime|float|double)\b"#), \.builtin),
        (rx(#"(?i)\b(null|true|false|current_date|current_time|current_timestamp)\b"#), \.constant),
        (rx(#"(?i)\b(select|from|where|and|or|not|insert|into|values|update|set|delete|create|table|drop|alter|add|column|primary|key|foreign|references|unique|default|check|index|view|join|inner|left|right|outer|cross|on|as|group|by|order|asc|desc|having|limit|offset|distinct|union|all|case|when|then|else|end|in|is|like|between|exists|if|begin|commit|rollback|transaction|autoincrement|with|returning|cascade|constraint|glob|escape|collate|natural|using|replace|pragma|trigger|after|before|each|row|for)\b"#),
         \.keyword),
    ]
    static let sqlStringsComments = rx(#"--[^\n]*|/\*[\s\S]*?\*/|'(?:[^']|'')*'"#)
    
    // MARK: JSON
    static let jsonRules: [Rule] = [
        (rx(#"-?\b\d+(\.\d+)?([eE][+-]?\d+)?\b"#), \.number),
        (rx(#"\b(true|false|null)\b"#), \.constant),
        (rx(#""(?:[^"\\\n]|\\.)*""#), \.string),
        (rx(#""(?:[^"\\\n]|\\.)*"(?=\s*:)"#), \.builtin),                 // keys
    ]

    // the web languages that share an engine: XML/SVG/Vue/Svelte/Astro are colored as HTML, SCSS/Less/Sass as CSS,
    // JSX as JavaScript, JSON with comments as JSON
    static func engine(_ lang: SyntaxLanguage) -> SyntaxLanguage {
        switch lang.rawValue {
        case "xml", "svg", "vue", "svelte", "astro", "xhtml": return .html
        case "scss", "less", "sass": return .css
        case "javascriptreact": return .javascript
        case "jsonc": return .json
        default: return lang
        }
    }

    // Colors the range (the base color is already set by the Highlighter)
    static func apply(_ lang: SyntaxLanguage, to storage: NSTextStorage, in range: NSRange, theme: SyntaxTheme) {
        let s = storage.string
        func paint(_ rules: [Rule], _ r: NSRange) {
            for (re, key) in rules {
                let color = UIColor(hex: theme[keyPath: key])
                re.enumerateMatches(in: s, range: r) { m, _, _ in
                    if let mr = m?.range, mr.length > 0 { storage.addAttribute(.foregroundColor, value: color, range: mr) }
                }
            }
        }
        func stringsAndComments(_ re: NSRegularExpression, _ r: NSRange) {
            let str = UIColor(hex: theme.string), com = UIColor(hex: theme.comment)
            let ns = s as NSString
            re.enumerateMatches(in: s, range: r) { m, _, _ in
                guard let mr = m?.range, mr.length > 0 else { return }
                let c = ns.character(at: mr.location)
                // "/" (// and /* */), "-" (-- of SQL) and "#" (shell) start a comment
                storage.addAttribute(.foregroundColor, value: c == 47 || c == 45 || c == 35 ? com : str, range: mr)
            }
        }
        switch engine(lang).rawValue {
        case SyntaxLanguage.javascript.rawValue:
            paint(jsRules, range)
            stringsAndComments(jsStringsComments, range)
        case SyntaxLanguage.css.rawValue:
            paint(cssRules, range)
            stringsAndComments(cssStringsComments, range)
        case SyntaxLanguage.json.rawValue:
            paint(jsonRules, range)
        case SyntaxLanguage.sql.rawValue:
            paint(sqlRules, range)
            stringsAndComments(sqlStringsComments, range)
        case SyntaxLanguage.html.rawValue:
            paint(htmlRules, range)
            let str = UIColor(hex: theme.string)
            htmlStrings.enumerateMatches(in: s, range: range) { m, _, _ in
                if let r = m?.range(at: 1), r.location != NSNotFound { storage.addAttribute(.foregroundColor, value: str, range: r) }
            }
            // <script> and <style>: their content is JavaScript and CSS (blocks are searched in the whole
            // file, so a block that starts above the edited lines is still recognized)
            let all = NSRange(location: 0, length: storage.length)
            let base = UIColor(hex: theme.text)
            for (re, inner) in [(scriptBlocks, SyntaxLanguage.javascript), (styleBlocks, .css)] {
                re.enumerateMatches(in: s, range: all) { m, _, _ in
                    guard let r = m?.range(at: 1), r.location != NSNotFound, r.length > 0 else { return }
                    let part = NSIntersectionRange(r, range)
                    guard part.length > 0 else { return }
                    storage.addAttribute(.foregroundColor, value: base, range: part)
                    apply(inner, to: storage, in: part, theme: theme)
                }
            }
            let com = UIColor(hex: theme.comment)
            htmlComments.enumerateMatches(in: s, range: all) { m, _, _ in
                guard let r = m?.range else { return }
                let part = NSIntersectionRange(r, range)
                if part.length > 0 { storage.addAttribute(.foregroundColor, value: com, range: part) }
            }
        case SyntaxLanguage.python.rawValue, SyntaxLanguage.plain.rawValue:
            break
        default:
            // every other language: its description in LanguageCatalog
            _ = GenericSyntax.apply(lang.rawValue, to: storage, in: range, theme: theme)
        }
    }
}

// MARK: - Emmet: "!" + Tab in an HTML file writes the skeleton of a page (as in VS Code)

enum Emmet {
    static let html5 = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Document</title>
    </head>
    <body>

    </body>
    </html>
    """

    // tag names Tab can expand: div → <div></div>, p → <p></p>…
    static let tags: Set<String> = ["div", "p", "span", "a", "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6",
                                    "section", "header", "footer", "main", "nav", "article", "aside", "button",
                                    "form", "label", "table", "tr", "td", "th", "thead", "tbody", "strong", "em",
                                    "script", "style", "canvas", "select", "option", "textarea", "pre", "code"]
    static let voidTags: [String: String] = ["img": "<img src=\"\" alt=\"\">", "br": "<br>", "hr": "<hr>",
                                             "input": "<input type=\"text\">", "link": "<link rel=\"stylesheet\" href=\"style.css\">",
                                             "meta": "<meta name=\"\" content=\"\">"]
}

extension CodeTextView {
    // Tab after "!" or after a tag name, in an HTML file: true = expanded
    func expandEmmet() -> Bool {
        guard language == .html, isEditable, selectedRange.length == 0, extraSelections.isEmpty else { return false }
        let ns = textStorage.string as NSString
        let loc = selectedRange.location
        let lineStart = ns.lineRange(for: NSRange(location: min(loc, ns.length), length: 0)).location
        let before = ns.substring(with: NSRange(location: lineStart, length: loc - lineStart))
        let word = before.trimmingCharacters(in: .whitespaces)
        if word == "!" && before.hasSuffix("!") {
            let start = loc - 1
            replaceText(NSRange(location: start, length: 1), with: Emmet.html5)
            // the cursor goes inside <body>
            if let r = (textStorage.string as NSString).range(of: "<body>\n    ", options: [],
                                                             range: NSRange(location: start, length: (Emmet.html5 as NSString).length)).toOptional() {
                selectedRange = NSRange(location: NSMaxRange(r), length: 0)
            }
            return true
        }
        // the last word before the cursor: a tag name
        var i = loc
        while i > lineStart, let u = Unicode.Scalar(ns.character(at: i - 1)), CharacterSet.alphanumerics.contains(u) { i -= 1 }
        guard i < loc else { return false }
        if i > lineStart {
            let prev = ns.character(at: i - 1)
            guard prev == 32 || prev == 9 || prev == 62 else { return false }      // space, tab or ">"
        }
        let tag = ns.substring(with: NSRange(location: i, length: loc - i))
        if let v = Emmet.voidTags[tag] {
            replaceText(NSRange(location: i, length: loc - i), with: v)
            return true
        }
        guard Emmet.tags.contains(tag) else { return false }
        replaceText(NSRange(location: i, length: loc - i), with: "<\(tag)></\(tag)>")
        selectedRange = NSRange(location: i + tag.count + 2, length: 0)
        return true
    }
}

private extension NSRange {
    func toOptional() -> NSRange? { location == NSNotFound ? nil : self }
}
