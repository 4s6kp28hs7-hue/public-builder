import SwiftUI
import UIKit

// MARK: - About (the logo of the title bar, Settings › About, Help) — made again with Tommaso on 26 Dec
// The icon, the version and a short list; What's New (WhatsNew.swift) and the credits have their own page.
// The icon here is always the classic one, also when the one of the Home Screen takes the accent color.

final class AboutPresenter: ObservableObject {
    enum Page { case main, news, credits }

    static let shared = AboutPresenter()
    @Published var shown = false
    @Published var page = Page.main

    func open(_ p: Page) {
        page = p
        shown = true
    }
}

// The card of the About window (the dimmed background and the animation are in ContentView.aboutOverlay)
struct AboutOverlay: View {
    let onClose: () -> Void
    @ObservedObject private var about = AboutPresenter.shared
    @State private var copied: String?

    var body: some View {
        card
            .frame(maxWidth: 380)
            .background(VS.editor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
            .padding(16)
            // Esc closes it (a tap outside too)
            .background {
                Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
            }
            .onDisappear { about.page = .main }
    }

    @ViewBuilder private var card: some View {
        switch about.page {
        case .main:
            // a low window: the same, scrolling
            ViewThatFits(in: .vertical) {
                main
                ScrollView { main }
            }
        case .news: page("What's New") { AnyView(news) }
        case .credits: page("Acknowledgements") { AnyView(credits) }
        }
    }

    // MARK: The first page

    private var main: some View {
        VStack(spacing: 0) {
            Image("AboutIcon")
                .resizable()
                .interpolation(.high)
                .frame(width: 112, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 112 * 0.2237, style: .continuous))
                .shadow(color: Color.black.opacity(0.4), radius: 14, y: 6)
            Text("Idle Pro").font(.system(size: 24, weight: .semibold)).foregroundStyle(VS.tabActiveFg).padding(.top, 14)
            Text("Version \(AppInfo.version)").font(.system(size: 13)).foregroundStyle(VS.descFg).padding(.top, 2)
            buildButton
            rows.padding(.top, 16)
            Text("Developed by \(AppInfo.author) · \(AppInfo.year)")
                .font(.system(size: 12)).foregroundStyle(VS.descFg).padding(.top, 16)
        }
        .padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 20)
        .frame(maxWidth: .infinity)
    }

    // a tap copies it
    private var buildButton: some View {
        Button { copy("build", AppInfo.build) } label: {
            Text(copied == "build" ? "Copied" : AppInfo.build)
                .font(MonoFont.font(12)).foregroundStyle(VS.descFg)
                .padding(.horizontal, 8).frame(height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy the version")
        .agentControl("about.copyBuild", "Copy the version: " + AppInfo.build) { copy("build", AppInfo.build) }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            AboutRow(id: "about.news", icon: .starFull, title: "What's New", opens: true) { about.page = .news }
            line
            AboutRow(id: "about.howTo", icon: .book, title: "How to Use", opens: true) {
                onClose()
                HowToPresenter.shared.shown = true
            }
            line
            AboutRow(id: "about.systemInfo", icon: .copy, title: "Copy System Info", detail: copied == "info" ? "Copied" : "") {
                copy("info", AboutOverlay.systemInfo)
            }
            line
            // asked by Tommaso on 26 Dec: it's there, but it doesn't work yet (where the reports go is to be decided)
            AboutRow(id: "about.report", icon: .issues, title: "Report a Problem", detail: "Coming soon", enabled: false) {}
            line
            AboutRow(id: "about.credits", icon: .file, title: "Acknowledgements", opens: true) { about.page = .credits }
        }
        .background(VS.sideBar, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
    }

    private var line: some View { VS.widgetBorder.frame(height: 1) }

    private func copy(_ what: String, _ text: String) {
        UIPasteboard.general.string = text
        copied = what
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copied == what { copied = nil } }
    }

    // what is useful to understand a problem: nothing about the user or the files
    @MainActor static var systemInfo: String {
        var u = utsname()
        uname(&u)
        let model = withUnsafeBytes(of: &u.machine) { b in String(decoding: b.prefix { $0 != 0 }, as: UTF8.self) }
        let d = UIDevice.current
        let memory = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let size = AgentUI.targetWindow()?.bounds.size ?? .zero
        return ["Idle Pro \(AppInfo.version), \(AppInfo.build)",
                "\(model), \(d.systemName) \(d.systemVersion)",
                "Memory: \(Int(memory.rounded(.up))) GB",
                "Window: \(Int(size.width))×\(Int(size.height))",
                "Python \(PythonStore.shared.active.python)"].joined(separator: "\n")
    }

    // MARK: The other pages

    private func page(_ title: String, _ content: () -> AnyView) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ActionButton(icon: .arrowLeft, help: "Back to About", size: 26, agentID: "about.back") { about.page = .main }
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                Spacer(minLength: 0)
                ActionButton(icon: .close, help: "Close About (Esc)", size: 26, agentID: "about.closeButton", action: onClose)
            }
            .padding(.horizontal, 10).frame(height: 40)
            .background(VS.titleBar)
            VS.widgetBorder.frame(height: 1)
            ScrollView {
                content()
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: 560)
    }

    private var news: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(WhatsNew.all) { n in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(n.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
                        Spacer(minLength: 8)
                        Text("Build \(n.build)").font(.system(size: 11)).foregroundStyle(VS.descFg)
                    }
                    ForEach(n.lines, id: \.self) { l in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(VS.accent).frame(width: 5, height: 5).offset(y: -2)
                            Text(l).font(.system(size: 13)).foregroundStyle(VS.fg).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Idle Pro is made with the work of many people. Thank you.")
                .font(.system(size: 13)).foregroundStyle(VS.fg)
            ForEach(Credits.all) { g in
                VStack(alignment: .leading, spacing: 8) {
                    Text(g.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
                    ForEach(g.items) { c in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).font(.system(size: 13)).foregroundStyle(VS.fg)
                            Text(c.license).font(.system(size: 12)).foregroundStyle(VS.descFg)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

private struct AboutRow: View {
    let id: String
    let icon: CI
    let title: String
    var detail = ""
    var opens = false
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Codicon(icon, size: 16, color: enabled ? VS.accent : VS.descFg)
                Text(title).font(.system(size: 13)).foregroundStyle(enabled ? VS.fg : VS.descFg)
                Spacer(minLength: 8)
                if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(VS.descFg) }
                if opens { Codicon(.chevronRight, size: 14, color: VS.descFg) }
            }
            .padding(.horizontal, 12).frame(height: 38)
            .background(hover && enabled ? VS.listHover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hover = $0 }
        .agentControl(id, title + (detail.isEmpty ? "" : " (\(detail))"), enabled: enabled, action: action)
    }
}

// MARK: - The credits: who made what the app uses, and its license

struct CreditGroup: Identifiable {
    struct Item: Identifiable {
        let name: String
        let license: String
        var id: String { name }
    }
    let title: String
    let items: [Item]
    var id: String { title }

    init(_ title: String, _ items: [(String, String)]) {
        self.title = title
        self.items = items.map { Item(name: $0.0, license: $0.1) }
    }
}

enum Credits {
    static let all: [CreditGroup] = [look, python, web, terminal, formulas, documents, ai, cFamily, java, other]

    private static let look = CreditGroup("Icons", [
        ("Codicons © Microsoft", "CC BY 4.0"),
        ("Material Icon Theme © Material Extensions", "MIT"),
        ("Devicon © konpa", "MIT")])

    private static let python = CreditGroup("Python", [
        ("Python © Python Software Foundation", "PSF License"),
        ("Pyodide © Pyodide contributors and Mozilla", "MPL 2.0")])

    private static let web = CreditGroup("Browser", [
        ("chii and chobitsu © liriliri", "MIT"),
        ("Chrome DevTools frontend © The Chromium Authors", "BSD"),
        ("marked © Christopher Jeffrey", "MIT")])

    private static let terminal = CreditGroup("SSH terminal", [
        ("SwiftTerm © Miguel de Icaza, the xterm.js authors, SourceLair, Christopher Jeffrey and Ryan L McIntyre", "MIT")])

    private static let formulas = CreditGroup("Formulas", [
        ("SwiftMath © Computer Inspirations, from iosMath © Kostub Deshmukh", "MIT"),
        ("Latin Modern Math and the other fonts of SwiftMath", "GUST Font License and SIL OFL")])

    private static let documents = CreditGroup("MarkItDown", [
        ("MarkItDown © Microsoft", "MIT"),
        ("pdfminer.six and pdfplumber", "MIT"),
        ("mammoth", "BSD 2-Clause"),
        ("python-pptx, openpyxl, markdownify and Beautiful Soup", "MIT"),
        ("xlrd and olefile", "BSD")])

    private static let ai = CreditGroup("Local AI", [
        ("llama.cpp © The ggml authors", "MIT")])

    private static let cFamily = CreditGroup("C, C++, C#, Zig, Go", [
        ("clang and lld (LLVM), via YoWASP", "Apache 2.0 with LLVM exceptions"),
        ("wasi-libc and libc++", "From wasi-sdk"),
        (".NET and Roslyn © .NET Foundation and contributors", "MIT, as packaged by LiveCodes"),
        ("Zig © Zig contributors", "MIT, with LLVM (Apache 2.0 with LLVM exceptions), as packaged by Homescoop"),
        ("Go © The Go Authors", "BSD 3-Clause, as packaged by WASM-OJ")])

    private static let java = CreditGroup("Java and TypeScript", [
        ("javac of OpenJDK", "GPL 2 with the Classpath Exception, as packaged by LiveCodes"),
        ("TeaVM © Alexey Andreev", "Apache 2.0, as packaged by LiveCodes"),
        ("TypeScript \(TSHost.version) © Microsoft", "Apache 2.0")])

    private static let other = CreditGroup("Lua, Ruby, PHP, Perl, R", [
        ("Lua © Lua.org, PUC-Rio", "MIT"),
        ("Ruby © Yukihiro Matsumoto and others", "BSD 2-Clause"),
        ("ruby.wasm", "MIT"),
        ("This product includes PHP software, freely available from http://www.php.net/software/", "PHP License 3.01"),
        ("SQLite, PCRE2, timelib, Lexbor and uriparser (in PHP)", "Public domain, BSD, MIT, Apache 2.0 and BSD"),
        ("Perl © Larry Wall and others", "Artistic License"),
        ("Parts of zeroperl © United States Writing Corporation", "MIT"),
        ("R © The R Foundation and others", "GPL 2 and 3"),
        ("webR © George Stagg and Posit", "GPL 3; source at github.com/r-wasm/webr"),
        ("Noto fonts © Google", "SIL OFL")])
}
