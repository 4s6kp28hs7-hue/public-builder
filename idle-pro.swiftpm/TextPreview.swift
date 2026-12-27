import SwiftUI
import UIKit

// MARK: - Show Preview for Markdown, CSV/TSV and SVG (in the Live Preview panel, next to the editor)
//
// Like VS Code's Markdown preview (⇧⌘V) and the CSV previews: the page is made here from the text of the
// file and follows it while you type (the Live Preview reloads when the file changes).
// Markdown is turned into HTML by marked (MIT, downloaded once from jsDelivr like the DevTools, then offline);
// SVG files are shown as they are.

enum TextPreview {
    static let markedPackage = "marked@18.4.2"
    static let markedPath = "lib/marked.umd.js"

    // the files the Show Preview button works on, besides HTML/CSS/JS
    static func isPreviewable(_ name: String) -> Bool {
        ["md", "markdown", "mdown", "mkd", "csv", "tsv", "svg"].contains(Workspace.ext(name))
    }

    // the files that become a page made here (SVG is shown as it is)
    static func isRendered(_ name: String) -> Bool {
        ["md", "markdown", "mdown", "mkd", "csv", "tsv"].contains(Workspace.ext(name))
    }

    static func page(for path: String, text: String) -> String {
        let e = Workspace.ext(path)
        if e == "csv" || e == "tsv" { return table(path, text, separator: e == "tsv" ? "\t" : nil) }
        return markdown(path, text)
    }

    // MARK: Colors from the theme of the editor

    private static func hex(_ c: UInt32) -> String { String(format: "#%06X", c & 0xFFFFFF) }

    private static var css: String {
        let b = SettingsStore.shared.background
        let lum = 0.299 * Double((b.editor >> 16) & 0xFF) + 0.587 * Double((b.editor >> 8) & 0xFF) + 0.114 * Double(b.editor & 0xFF)
        let dark = lum < 128
        let code = dark ? "rgba(255,255,255,0.07)" : "rgba(0,0,0,0.05)"
        let line = dark ? "rgba(255,255,255,0.14)" : "rgba(0,0,0,0.14)"
        let link = dark ? "#4daafc" : "#005fb8"
        return """
        :root{color-scheme:\(dark ? "dark" : "light")}
        body{margin:0;padding:16px 26px 40px;background:\(hex(b.editor));color:\(hex(b.fg));
          font:14px/1.6 -apple-system,BlinkMacSystemFont,"Segoe WPC","Segoe UI",sans-serif;word-wrap:break-word}
        h1,h2{padding-bottom:.3em;border-bottom:1px solid \(line)}
        h1{font-size:2em;margin:.67em 0 .4em}h2{font-size:1.5em}h3{font-size:1.25em}
        h1,h2,h3,h4,h5,h6{font-weight:600;line-height:1.25}
        a{color:\(link);text-decoration:none}a:hover{text-decoration:underline}
        code,pre,tt{font-family:Menlo,monospace;font-size:13px}
        code{background:\(code);padding:1px 4px;border-radius:3px}
        pre{background:\(code);padding:12px 16px;border-radius:3px;overflow:auto}
        pre code{background:none;padding:0}
        blockquote{margin:0 0 16px;padding:0 16px;border-left:5px solid \(line);color:\(hex(b.descFg))}
        img{max-width:100%}
        hr{border:0;height:2px;background:\(line)}
        table{border-collapse:collapse;margin-bottom:16px}
        th,td{border:1px solid \(line);padding:5px 10px;text-align:left}
        th{font-weight:600}
        li>input[type=checkbox]{margin-right:6px}
        .note{color:\(hex(b.descFg));font-size:12px;margin:0 0 10px}
        """
    }

    // MARK: Markdown

    // The formulas are drawn here, like in the chat, and go in as pictures: marks in the text, changed after marked worked
    private static func formulas(_ text: String) -> (text: String, list: String) {
        let color = UIColor(Color(hex: SettingsStore.shared.background.fg))
        var out = ""
        var list: [[String: String]] = []
        for p in MathText.pieces(text) {
            var latex = ""
            var display = false
            switch p {
            case .text(let t): out += t; continue
            case .inline(let t): latex = t
            case .display(let t): latex = t; display = true
            }
            var one = ["tex": latex]
            if list.count < 500, let d = MathDraw.draw(latex, size: 14, display: display, color: color), let png = d.image.pngData() {
                one["src"] = "data:image/png;base64," + png.base64EncodedString()
                // in em of the text around it (14 px here): bigger in a title
                let w = String(format: "%.3f", d.image.size.width / 14)
                let down = String(format: "%.3f", d.depth / 14)
                one["css"] = display ? "display:block;margin:12px auto;width:\(w)em;max-width:none" : "width:\(w)em;max-width:none;vertical-align:-\(down)em"
            }
            out += "\u{E000}\(list.count)\u{E001}"
            list.append(one)
        }
        let data = (try? JSONSerialization.data(withJSONObject: list)) ?? Data("[]".utf8)
        return (out, String(decoding: data, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029"))
    }

    private static func markdown(_ path: String, _ text: String) -> String {
        let math = formulas(text)
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Preview \(escape(Workspace.displayName(path)))</title>
        <style>\(css)</style>
        <script src="/__idle/marked.js"></script>
        </head><body><div id="out"></div>
        <script>
        var src = \(jsString(text));
        var marked_ = \(jsString(math.text));
        var F = \(math.list);
        var out = document.getElementById('out');
        if (window.marked) {
          out.innerHTML = marked.parse(marked_, { gfm: true, breaks: false });
          var w = document.createTreeWalker(out, NodeFilter.SHOW_TEXT), n, found = [];
          while ((n = w.nextNode())) { if (n.data.indexOf('\\uE000') >= 0) found.push(n); }
          found.forEach(function (n) {
            var box = document.createDocumentFragment();
            n.data.split(/\\uE000(\\d+)\\uE001/).forEach(function (p, i) {
              if (i % 2 === 0) { box.appendChild(document.createTextNode(p)); return; }
              var f = F[+p], e;
              if (f.src) { e = new Image(); e.src = f.src; e.alt = f.tex; e.style.cssText = f.css; }
              else { e = document.createElement('code'); e.textContent = f.tex; }
              box.appendChild(e);
            });
            n.parentNode.replaceChild(box, n);
          });
        } else {
          out.innerHTML = '<p class="note">The Markdown renderer couldn\\'t be downloaded (it needs the internet once). The text is shown as it is.</p>';
          var pre = document.createElement('pre'); pre.textContent = src; out.appendChild(pre);
        }
        </script></body></html>
        """
    }

    // MARK: CSV / TSV: a table (first row = header), at most 5000 rows

    private static func table(_ path: String, _ text: String, separator: Character?) -> String {
        let sep = separator ?? guessSeparator(text)
        let rows = parseCSV(text, separator: sep)
        let limit = 5000
        var html = "<table><thead>"
        for (i, r) in rows.prefix(limit + 1).enumerated() {
            let cell = i == 0 ? "th" : "td"
            html += "<tr>" + r.map { "<\(cell)>\(escape($0))</\(cell)>" }.joined() + "</tr>"
            if i == 0 { html += "</thead><tbody>" }
        }
        html += "</tbody></table>"
        let more = rows.count > limit + 1 ? "<p class=\"note\">Showing the first \(limit) of \(rows.count - 1) rows.</p>" : ""
        let info = "<p class=\"note\">\(max(0, rows.count - 1)) rows · \(rows.first?.count ?? 0) columns</p>"
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Preview \(escape(Workspace.displayName(path)))</title>
        <style>\(css) body{padding:12px} td,th{white-space:nowrap;font-size:13px} tbody tr:nth-child(even){background:rgba(127,127,127,.08)}
        thead th{position:sticky;top:0;background:inherit}</style>
        </head><body>\(info)\(html)\(more)</body></html>
        """
    }

    static func guessSeparator(_ text: String) -> Character {
        let first = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        let separators: [Character] = [",", ";", "\t", "|"]
        let counts: [(Character, Int)] = separators.map { c in (c, first.filter { $0 == c }.count) }
        return counts.max { $0.1 < $1.1 }.flatMap { $0.1 > 0 ? $0.0 : nil } ?? ","
    }

    // RFC 4180: quotes, "" inside quotes, new lines inside quotes
    static func parseCSV(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var it = Array(text).makeIterator()
        var pending: Character?
        func next() -> Character? {
            if let p = pending { pending = nil; return p }
            return it.next()
        }
        while let c = next() {
            if quoted {
                if c == "\"" {
                    if let n = next() {
                        if n == "\"" { field.append("\"") } else { quoted = false; pending = n }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(c)
                }
            } else if c == "\"" && field.isEmpty {
                quoted = true
            } else if c == separator {
                row.append(field)
                field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    // MARK: Helpers

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // a JavaScript string literal (JSON), safe inside <script>
    static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s], options: [])) ?? Data("[\"\"]".utf8)
        var json = String(decoding: data, as: UTF8.self)
        json = String(json.dropFirst().dropLast())
        return json.replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
