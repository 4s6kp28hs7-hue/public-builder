import AppKit
import Foundation
import SwiftMath

var bad = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + what); if !ok { bad += 1 } }
func client(_ s: String, _ h: [String: String] = [:]) -> MCPClient { MCPClient(url: URL(string: s)!, appVersion: "test") { h } }
func why(_ f: () async throws -> Void) async -> String {
    do { try await f(); return "no error" } catch let e as MCPProblem { return "\(e.kind): \(e.message)" } catch { return "\(error)" }
}
let B = "http://127.0.0.1:8765"

// MARK: server finti
do {
    let m = client(B + "/modern")
    let t = try await m.tools()
    check(t.map(\.name) == ["echo"], "modern: due pagine, strumento con x-mcp-header sbagliato escluso \(t.map(\.name))")
    let i = await m.info
    check(i.version == "2026-07-28" && i.name == "Mock" && i.instructions == "Hi", "modern: discover \(i)")
    let r = try await m.call(t[0], Data(#"{"text":"città ☀"}"#.utf8))
    check(r.text == "echo città ☀", "modern: SSE su più righe, header base64: \(r.text)")
    let r2 = try await m.call(t[0], Data("{}".utf8))
    check(r2.text == "echo ", "modern: senza parametro")
    let l = client(B + "/legacy")
    let lt = try await l.tools()
    var seen: [String] = []
    for _ in 0..<4 { seen.append(try await l.call(lt[0], Data("{}".utf8)).text) }
    check(Set(seen).count >= 2, "legacy: sessione scaduta e riaperta \(seen)")
    check(await l.info.version == "2025-06-18", "legacy: versione")
    check(try await client(B + "/moved").tools().count == 1, "redirect sullo stesso host")
    print("     " + (await why { _ = try await client(B + "/away").tools() }))
    print("     " + (await why { _ = try await client(B + "/html").tools() }))
    print("     " + (await why { _ = try await client(B + "/none").tools() }))
    print("     " + (await why { _ = try await client(B + "/token").tools() }))
    check(try await client(B + "/token", ["X-Key": "k1"]).tools().count == 1, "token in un header")

    let u = URL(string: B + "/oauth")!
    let p = try await MCPOAuth.plan(u, challenge: "Bearer")
    let back = MCPCallback()
    let port = try await back.start()
    let c = try await MCPOAuth.register(p, redirect: MCPOAuth.redirect(port))
    let page = try MCPOAuth.page(p, c)
    let (d, _) = try await URLSession.shared.data(from: page.url)       // fa la parte del browser
    let a = try await back.wait()
    back.stop()
    check(String(decoding: d, as: UTF8.self).contains("Idle Pro"), "login: porta \(port), pagina di ritorno")
    let tk = try await MCPOAuth.finish(p, c, page, a)
    check(tk.access == "old" && tk.isOld && tk.refresh == "r1", "login: codice scambiato")
    let n = try await MCPOAuth.renew(tk)
    check(n.access == "new" && n.refresh == "r1" && !n.isOld, "login: accesso rinnovato")
    check(try await client(B + "/oauth", ["Authorization": "Bearer " + n.access]).tools().count == 1, "login: usato")
    var fake = a; fake["state"] = "x"
    print("     " + (await why { _ = try await MCPOAuth.finish(p, c, page, fake) }))
    fake = a; fake["iss"] = "https://evil"
    print("     " + (await why { _ = try await MCPOAuth.finish(p, c, page, fake) }))
    print("     " + (await why { _ = try await MCPOAuth.plan(URL(string: B + "/evil")!, challenge: "") }))
    let b2 = MCPCallback(); _ = try await b2.start(); b2.stop()
    check((await why { _ = try await b2.wait() }).hasPrefix("stopped"), "login: chiuso dall'utente")
} catch { check(false, "server finti: \(error)") }

for (s, good) in [("mcp.context7.com/mcp", true), ("http://example.com", false), ("http://192.168.1.4:80/mcp", true), ("http://mac.local/mcp", true), ("https://a:b@x.com", false),
                  ("ciao", false), ("ftp://x.com", false), ("http://10.0.0.1.evil.com", false), ("http://172.40.1.1", false)] {
    if case .success = MCPAddress.check(s) { check(good, s) } else { check(!good, s) }
}

// MARK: schemi
let schema = ##"{"$schema":"x","type":"object","$defs":{"P":{"type":"object","properties":{"kids":{"type":"array","items":{"$ref":"#/$defs/P"}},"k":{"const":"a"}}}},"properties":{"p":{"$ref":"#/$defs/P"},"n":{"type":["integer","null"],"enum":[1,2]},"o":{"anyOf":[{"type":"string"},{"type":"null"}],"default":"x"},"l":{"type":"array"},"$bad":{"type":"string"},"u":{"anyOf":[{"type":"string"},{"type":"integer"}]}},"required":["p","$bad"],"additionalProperties":false}"##
let clean = MCPSchema.clean(try! JSONSerialization.jsonObject(with: Data(schema.utf8)) as! [String: Any])
print(String(decoding: try! JSONSerialization.data(withJSONObject: clean, options: [.sortedKeys]), as: UTF8.self))
let allowed: Set<String> = ["type", "properties", "required", "items", "anyOf", "enum", "description", "minimum", "maximum", "minItems", "maxItems"]
func odd(_ o: [String: Any]) -> [String] {
    var out = o.keys.filter { !allowed.contains($0) }
    if o["type"] == nil && o["anyOf"] == nil { out.append("(no type)") }
    if o["type"] as? String == "array", o["items"] == nil { out.append("(no items)") }
    for v in (o["properties"] as? [String: Any] ?? [:]).values { out += odd(v as? [String: Any] ?? ["?": 1]) }
    if let i = o["items"] as? [String: Any] { out += odd(i) }
    for a in o["anyOf"] as? [[String: Any]] ?? [] { out += odd(a) }
    return out
}
check(odd(clean).isEmpty, "schema pulito")

// MARK: server veri
let calls: [String: (String, String)] = ["https://mcp.context7.com/mcp": ("resolve-library-id", #"{"libraryName":"numpy","query":"how to invert a matrix"}"#),
                                         "https://mcp.deepwiki.com/mcp": ("read_wiki_structure", #"{"repoName":"pyodide/pyodide"}"#),
                                         "https://learn.microsoft.com/api/mcp": ("microsoft_docs_search", #"{"query":"C# records"}"#)]
for s in ["https://mcp.context7.com/mcp", "https://mcp.deepwiki.com/mcp", "https://learn.microsoft.com/api/mcp", "https://huggingface.co/mcp",
          "https://api.githubcopilot.com/mcp/", "https://mcp.notion.com/mcp", "https://mcp.linear.app/mcp", "https://mcp.sentry.dev/mcp", "https://mcp.stripe.com"] {
    let c = client(s)
    print("\n" + s)
    do {
        let t = try await c.tools()
        let i = await c.info
        print("  \(i.version) \(i.name): " + t.map(\.name).joined(separator: ", "))
        for x in t { let o = odd(MCPSchema.clean(x.schemaObject)); if !o.isEmpty { check(false, "\(x.name): \(o)") } }
        if let (n, a) = calls[s], let x = t.first(where: { $0.name == n }) {
            let r = try await c.call(x, Data(a.utf8))
            print("  \(n) error=\(r.isError): " + r.text.prefix(160).replacingOccurrences(of: "\n", with: " "))
        }
    } catch let e as MCPProblem {
        print("  \(e.message)")
        if case .signIn(let w) = e.kind {
            print("  challenge: \(w.prefix(300))")
            do {
                let p = try await MCPOAuth.plan(URL(string: s)!, challenge: w)
                print("  plan: issuer \(p.issuer) resource \(p.resource) scope [\(p.scope.prefix(120))] register \(p.register?.absoluteString ?? "none")")
                if p.register != nil { let r = try await MCPOAuth.register(p, redirect: MCPOAuth.redirect(MCPOAuth.port)); print("  registered: \(r.method) \(r.id.prefix(6))…") }
            } catch { print("  sign-in: \(error.localizedDescription)") }
        }
    } catch { print("  \(error)") }
}

// MARK: formule
func show(_ p: [MathText.Piece]) -> String { p.map { x in switch x { case .text(let t): return t; case .inline(let t): return "⟨\(t)⟩"; case .display(let t): return "⟦\(t)⟧" } }.joined() }
for (a, b) in [("costa $5 e $10", "costa $5 e $10"), ("$x$ e $y_1$.", "⟨x⟩ e ⟨y_1⟩."), ("`$x$` $a$", "`$x$` ⟨a⟩"), ("$$\nE=mc^2\n$$", "⟦E=mc^2⟧"), (#"\(a\) \[b\]"#, "⟨a⟩ ⟦b⟧"),
               ("```\n$a$\n```\n$b$", "```\n$a$\n```\n⟨b⟩"), ("$HOME/x e $USER", "$HOME/x e $USER"), (#"\$3 $x$"#, #"\$3 ⟨x⟩"#), ("$a\n\nb$", "$a\n\nb$"), ("$g = 9{,}81\\,\\mathrm{m/s^2}$, ok", "⟨g = 9{,}81\\,\\mathrm{m/s^2}⟩, ok"),
               ("$$ aperta", "$$ aperta"), (#"\begin{align*}a&=b\\c&=d\end{align*}"#, #"⟦\begin{align*}a&=b\\c&=d\end{align*}⟧"#), ("US$5 $5-$10", "US$5 $5-$10"), ("(**$x$**)", "(**⟨x⟩**)"), ("$\\$5$", "⟨\\$5⟩")] {
    let g = show(MathText.pieces(a)); check(g == b, "«\(a)» → «\(g)»".replacingOccurrences(of: "\n", with: "⏎"))
}
for (a, b) in [(#"\ce{H2O}"#, #"\mathrm{H_{2}O}"#), (#"\ce{Ca(OH)2}"#, #"\mathrm{Ca(OH)_{2}}"#), (#"x \ce{Na+}"#, #"x \mathrm{Na^{+}}"#), (#"\ce{H2"#, #"\ce{H2"#)] { check(MathText.tidy(a) == b, "\(a) → \(MathText.tidy(a))") }
let formulas = [#"x = \frac{-b \pm \sqrt{b^2-4ac}}{2a}"#, #"\int_0^{\infty} e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}"#, #"\lim_{x \to 0} \frac{\sin x}{x} = 1"#, #"\sum_{n=1}^{\infty}\frac{1}{n^2}=\frac{\pi^2}{6}"#,
                #"\begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}^{-1}"#, #"f(x)=\begin{cases} x^2 & \text{se } x \ge 0 \\ -x & \text{altrimenti} \end{cases}"#, #"\begin{align*} a &= b + c \\ &= d \end{align*}"#,
                #"v = \text{velocità della luce}"#, #"\vec{F} = m\,\vec{a}"#, #"g \approx 9{,}81\ \mathrm{m/s^2}"#, #"\mathbb{R}^n \to \mathcal{L}(V)"#, #"\underbrace{a+b}_{\text{somma}}"#, #"\boxed{E = mc^2}"#,
                #"\nabla \times \mathbf{E} = -\frac{\partial \mathbf{B}}{\partial t}"#, #"\dfrac{dy}{dx} \tag{1}"#, #"A \xrightarrow{\Delta} B"#, #"\operatorname{rank}(A) \iff \det A \neq 0"#, #"\left[\frac{x^3}{3}\right]_0^1"#,
                #"\overline{z}\cdot\hat{x}\ \forall x \in \emptyset"#, #"\binom{n}{k} = \frac{n!}{k!(n-k)!}"#, #"\ce{2H2 + O2 -> 2H2O}"#, #"\ce{Cu^2+ + SO4^{2-} <=> CuSO4 (aq)}"#, #"\ce{Na+ + Cl- -> NaCl}, \ce{Ca(OH)2}"#, #"50\,\% \text{ di } 30^\circ"#, #"\lVert x \rVert \le \lfloor y \rfloor"#, #"O(n \log n)"#, "x", "-"]
var pics: [(NSImage, CGFloat, String)] = []
for f in formulas {
    for d in [false, true] {
        var m = MathImage(latex: MathText.tidy(f), fontSize: d ? 17.5 : 15.8, textColor: .black, labelMode: d ? .display : .text, textAlignment: .left)
        m.contentInsets = MTEdgeInsets(top: 2, left: 1, bottom: 2, right: 1)
        let (e, i, l) = m.asImage()
        if let i = i, let l = l, e == nil {
            let h = max(l.ascent + l.descent, m.fontSize / 2)
            pics.append((i, (i.size.height - 4 - h) / 2 + l.descent + 2, f))
        } else if !d { print("     non disegnata: \(f): \(e?.localizedDescription ?? "?")") }
    }
}
// ogni formula in una riga di testo, sulla linea del testo
let W: CGFloat = 900, H = pics.enumerated().reduce(CGFloat(20)) { $0 + ($1.offset % 2 == 0 ? max($1.element.0.size.height, pics[min($1.offset + 1, pics.count - 1)].0.size.height) + 8 : 0) }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W) * 2, pixelsHigh: Int(H) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.white.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
var y = H - 10
for i in stride(from: 0, to: pics.count, by: 2) {
    let pair = [pics[i], pics[min(i + 1, pics.count - 1)]]
    y -= pair.map { $0.0.size.height }.max()! + 8
    let base = y + pair.map { $0.1 }.max()!
    var x: CGFloat = 10
    for p in pair {
        ("testo xg" as NSString).draw(at: NSPoint(x: x, y: base + NSFont.systemFont(ofSize: 14).descender), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
        p.0.draw(at: NSPoint(x: x + 60, y: base - p.1), from: .zero, operation: .sourceOver, fraction: 1)
        x += 440
    }
}
NSGraphicsContext.restoreGraphicsState()
try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "out/formulas.png"))
print(bad == 0 ? "\nTUTTO OK" : "\n\(bad) DA GUARDARE")
