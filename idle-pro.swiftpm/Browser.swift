import SwiftUI
import UIKit
import WebKit

// MARK: - The integrated browser (like the one of VS Code): web pages in an editor tab, next to the code.
// Address bar that also searches, favorites, history, console with a JavaScript prompt, find in page,
// zoom, screenshots, the pages of your folder (Open in Integrated Browser), and tools for Claude.

struct BrowserFavorite: Codable, Hashable { let url: String; var title: String }
struct BrowserVisit: Codable, Hashable { let url: String; let title: String; let date: Date }

struct BrowserLog: Identifiable {
    enum Kind { case log, warn, error, input, result }
    let id = UUID()
    let kind: Kind
    let text: String
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckDuckGo = "DuckDuckGo", google = "Google", bing = "Bing", ecosia = "Ecosia", brave = "Brave Search",
         startpage = "Startpage", yahoo = "Yahoo", none = "None"
    var id: String { rawValue }
    // shown in Settings
    var detail: String {
        switch self {
        case .duckDuckGo: return "Private: it doesn't track your searches (default)"
        case .google: return "The most used"
        case .bing: return "Microsoft's"
        case .ecosia: return "Plants trees with its earnings"
        case .brave: return "Private, with its own index"
        case .startpage: return "Google results, without tracking"
        case .yahoo: return "Yahoo Search"
        case .none: return "The address bar only opens addresses"
        }
    }
    func url(_ q: String) -> URL? {
        let e = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        switch self {
        case .google: return URL(string: "https://www.google.com/search?q=\(e)")
        case .bing: return URL(string: "https://www.bing.com/search?q=\(e)")
        case .duckDuckGo: return URL(string: "https://duckduckgo.com/?q=\(e)")
        case .ecosia: return URL(string: "https://www.ecosia.org/search?q=\(e)")
        case .brave: return URL(string: "https://search.brave.com/search?q=\(e)")
        case .startpage: return URL(string: "https://www.startpage.com/do/search?q=\(e)")
        case .yahoo: return URL(string: "https://search.yahoo.com/search?p=\(e)")
        case .none: return nil
        }
    }
}

// One page (a tab of the browser)
final class BrowserPage: NSObject, ObservableObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let id = UUID()
    let webView: WKWebView
    @Published private(set) var title = ""
    @Published private(set) var url = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loading = false
    @Published private(set) var progress = 0.0
    @Published private(set) var secure = false
    @Published var console: [BrowserLog] = []
    @Published var zoom: CGFloat = 1 { didSet { webView.pageZoom = zoom } }
    private var observations: [NSKeyValueObservation] = []
    weak var store: BrowserStore?

    var displayTitle: String {
        if !title.isEmpty { return title }
        if url.isEmpty { return "New Tab" }
        return URL(string: url)?.host ?? url
    }

    init(store: BrowserStore) {
        self.store = store
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.allowsInlineMediaPlayback = true
        let scheme = PreviewScheme()
        scheme.preview = LivePreview.shared             // the pages of your folder: idle-preview://workspace/…
        c.setURLSchemeHandler(scheme, forURLScheme: PreviewScheme.name)
        let h = WeakHandler()
        c.userContentController.add(h, name: "idleBrowser")
        c.userContentController.addUserScript(WKUserScript(source: BrowserPage.consoleBridge,
                                                           injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: c)
        super.init()
        h.target = self
        _ = scheme       // kept alive by the configuration
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true
        webView.isInspectable = true                      // Safari › Develop on a Mac can inspect it
        webView.backgroundColor = .white
        observations = [
            webView.observe(\.title) { [weak self] w, _ in self?.set { $0.title = w.title ?? "" } },
            webView.observe(\.url) { [weak self] w, _ in self?.set { $0.url = w.url?.absoluteString ?? "" } },
            webView.observe(\.canGoBack) { [weak self] w, _ in self?.set { $0.canGoBack = w.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] w, _ in self?.set { $0.canGoForward = w.canGoForward } },
            webView.observe(\.isLoading) { [weak self] w, _ in self?.set { $0.loading = w.isLoading } },
            webView.observe(\.estimatedProgress) { [weak self] w, _ in self?.set { $0.progress = w.estimatedProgress } },
            webView.observe(\.hasOnlySecureContent) { [weak self] w, _ in self?.set { $0.secure = w.hasOnlySecureContent } },
        ]
    }

    private func set(_ f: @escaping (BrowserPage) -> Void) {
        DispatchQueue.main.async { [weak self] in if let s = self { f(s) } }
    }

    func load(_ u: URL) {
        Perf.phase = "Loading a web page"
        if u.scheme == "file" { webView.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent()) }
        else { webView.load(URLRequest(url: u)) }
    }

    // console.log / warn / error and uncaught errors of the page → the console of the browser
    static let consoleBridge = """
    (function () {
      function send(kind, args) {
        try {
          var text = Array.prototype.map.call(args, function (a) {
            if (typeof a === 'string') return a;
            try { return JSON.stringify(a); } catch (e) { return String(a); }
          }).join(' ');
          window.webkit.messageHandlers.idleBrowser.postMessage({kind: kind, text: text});
        } catch (e) {}
      }
      ['log', 'info', 'debug', 'warn', 'error'].forEach(function (k) {
        var orig = console[k];
        console[k] = function () { send(k, arguments); if (orig) orig.apply(console, arguments); };
      });
      window.addEventListener('error', function (e) { send('error', [e.message + ' (' + (e.filename || '') + ':' + (e.lineno || 0) + ')']); });
      window.addEventListener('unhandledrejection', function (e) { send('error', ['Unhandled promise rejection: ' + e.reason]); });
    })();
    """

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let b = message.body as? [String: Any] else { return }
        let text = b["text"] as? String ?? ""
        let kind: BrowserLog.Kind
        switch b["kind"] as? String ?? "" {
        case "warn": kind = .warn
        case "error": kind = .error
        default: kind = .log
        }
        console.append(BrowserLog(kind: kind, text: text))
        if console.count > 500 { console.removeFirst(console.count - 500) }
    }

    // The JavaScript prompt of the console
    func evaluate(_ js: String) {
        console.append(BrowserLog(kind: .input, text: js))
        webView.evaluateJavaScript(js) { [weak self] r, e in
            let text: String
            if let e = e { text = (e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription }
            else if let r = r { text = "\(r)" }
            else { text = "undefined" }
            self?.console.append(BrowserLog(kind: e == nil ? .result : .error, text: text))
        }
    }

    // MARK: Navigation

    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // ⌘-click: the link opens in a new tab (like VS Code)
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command), let u = action.request.url {
            store?.newPage(u)
            decisionHandler(.cancel)
            return
        }
        // mailto:, tel:, App Store… go to their apps
        if let u = action.request.url, let s = u.scheme?.lowercased(),
           !["http", "https", "file", "about", "data", "blob", PreviewScheme.name].contains(s) {
            UIApplication.shared.open(u)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        store?.record(url: w.url?.absoluteString ?? "", title: w.title ?? "")
        NotificationCenter.default.post(name: .browserPageDidFinish, object: w)      // Inspect reconnects
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        console.append(BrowserLog(kind: .error, text: error.localizedDescription))
        let html = "<html><body style='font:15px -apple-system;color:#ccc;background:#1f1f1f;padding:40px'>"
            + "<h2 style='color:#eee'>This page can't be opened</h2><p>\(error.localizedDescription)</p></body></html>"
        w.loadHTMLString(html, baseURL: nil)
    }

    // window.open / target=_blank: a new tab (popups without a link are blocked)
    func webView(_ w: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.navigationType == .linkActivated || action.targetFrame == nil, let u = action.request.url {
            store?.newPage(u)
        }
        return nil
    }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: w.url?.host, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        if !BrowserPage.present(a) { completionHandler() }
    }

    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: w.url?.host, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        if !BrowserPage.present(a) { completionHandler(false) }
    }

    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: w.url?.host, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        if !BrowserPage.present(a) { completionHandler(nil) }
    }

    // camera, microphone…: asked to you, site by site
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }

    static func present(_ vc: UIViewController) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return false }
        while let p = top.presentedViewController { top = p }
        top.present(vc, animated: true)
        return true
    }
}

// All the pages, favorites and history
final class BrowserStore: ObservableObject {
    static let shared = BrowserStore()

    @Published private(set) var pages: [BrowserPage] = []
    @Published var activeID: UUID?
    @Published private(set) var favorites: [BrowserFavorite] = []
    @Published private(set) var history: [BrowserVisit] = []
    @Published var searchEngine: SearchEngine {
        didSet { UserDefaults.standard.set(searchEngine.rawValue, forKey: "browser.search") }
    }
    // the browser asks the window to show its tab
    var onShow: (() -> Void)?

    var active: BrowserPage? { pages.first { $0.id == activeID } ?? pages.last }

    private init() {
        let d = UserDefaults.standard
        searchEngine = SearchEngine(rawValue: d.string(forKey: "browser.search") ?? "") ?? .duckDuckGo
        if let data = d.data(forKey: "browser.favorites"), let f = try? JSONDecoder().decode([BrowserFavorite].self, from: data) {
            favorites = f
        }
        if let data = d.data(forKey: "browser.history"), let h = try? JSONDecoder().decode([BrowserVisit].self, from: data) {
            history = h
        }
    }

    // MARK: Pages

    @discardableResult
    func newPage(_ url: URL? = nil) -> BrowserPage {
        let p = BrowserPage(store: self)
        pages.append(p)
        activeID = p.id
        if let u = url { p.load(u) }
        onShow?()
        return p
    }

    func ensurePage() { if pages.isEmpty { newPage() } }

    func close(_ id: UUID) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        pages[i].webView.stopLoading()
        pages.remove(at: i)
        if activeID == id { activeID = pages.indices.contains(i) ? pages[i].id : pages.last?.id }
    }

    func closeAll() {
        for p in pages { p.webView.stopLoading() }
        pages = []
        activeID = nil
    }

    // What you type in the address bar: an address, or a search
    func resolve(_ raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let lower = t.lowercased()
        for p in ["http://", "https://", "file://", "about:", PreviewScheme.name + "://"] where lower.hasPrefix(p) {
            return URL(string: t)
        }
        if !t.contains(" ") {
            let host: String = lower.split(separator: "/").first.map(String.init) ?? lower
            let bare: String = host.split(separator: ":").first.map(String.init) ?? host
            let local: Set<String> = ["localhost", "127.0.0.1", "0.0.0.0"]
            if local.contains(bare) || BrowserStore.isIPAddress(bare) {
                return URL(string: "http://" + t)
            }
            if BrowserStore.hasDomainEnding(bare) {
                return URL(string: "https://" + t)
            }
        }
        if let s = searchEngine.url(t) { return s }
        return URL(string: "https://" + t.replacingOccurrences(of: " ", with: ""))
    }

    static func isIPAddress(_ s: String) -> Bool {
        guard s.contains(".") else { return false }
        return s.allSatisfy { c in c.isNumber || c == "." }
    }

    // "example.com", "it.wikipedia.org": a dot and a last part of letters
    static func hasDomainEnding(_ s: String) -> Bool {
        guard s.contains("."), !s.hasSuffix(".") else { return false }
        guard let last = s.split(separator: ".").last else { return false }
        return last.count >= 2 && last.allSatisfy { c in c.isLetter }
    }

    func go(_ raw: String) {
        guard let u = resolve(raw) else { return }
        (active ?? newPage()).load(u)
    }

    // a page of your folder (index.html…), served from the workspace
    func openWorkspaceFile(_ path: String, ws: Workspace) {
        if LivePreview.shared.ws == nil { LivePreview.shared.ws = ws }
        newPage(PreviewScheme.url(for: path))
    }

    // MARK: Favorites and history

    func isFavorite(_ url: String) -> Bool { favorites.contains { $0.url == url } }

    func toggleFavorite(_ page: BrowserPage) {
        guard !page.url.isEmpty else { return }
        if isFavorite(page.url) { favorites.removeAll { $0.url == page.url } }
        else { favorites.append(BrowserFavorite(url: page.url, title: page.displayTitle)) }
        if let d = try? JSONEncoder().encode(favorites) { UserDefaults.standard.set(d, forKey: "browser.favorites") }
    }

    func record(url: String, title: String) {
        guard !url.isEmpty, !url.hasPrefix("about:") else { return }
        history.removeAll { $0.url == url }
        history.insert(BrowserVisit(url: url, title: title, date: Date()), at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        if let d = try? JSONEncoder().encode(history) { UserDefaults.standard.set(d, forKey: "browser.history") }
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: "browser.history")
    }

    // cookies, caches, local storage of every site
    func clearStorage() {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {}
        AppNotifications.shared.post("Browser: cookies and website data cleared")
    }

    // the suggestions of the address bar: favorites, open tabs, history
    func suggestions(_ q: String) -> [(icon: CI, title: String, url: String)] {
        let t = q.lowercased().trimmingCharacters(in: .whitespaces)
        func match(_ s: String) -> Bool { t.isEmpty || s.lowercased().contains(t) }
        var out: [(CI, String, String)] = []
        var seen = Set<String>()
        for f in favorites where match(f.url) || match(f.title) { if seen.insert(f.url).inserted { out.append((.starFull, f.title, f.url)) } }
        for p in pages where !p.url.isEmpty && (match(p.url) || match(p.title)) { if seen.insert(p.url).inserted { out.append((.globe, p.displayTitle, p.url)) } }
        for h in history where match(h.url) || match(h.title) { if seen.insert(h.url).inserted { out.append((.history, h.title, h.url)) } }
        return Array(out.prefix(10)).map { (icon: $0.0, title: $0.1, url: $0.2) }
    }

    // MARK: For Claude (Chat and connector)

    func readActive(_ done: @escaping (String) -> Void) {
        guard let p = active, !p.url.isEmpty else { done("No page is open in the integrated browser."); return }
        let js = "(document.body ? document.body.innerText : '')"
        p.webView.evaluateJavaScript(js) { r, _ in
            let text = String((r as? String ?? "").prefix(40_000))
            let errors = p.console.filter { $0.kind == .error || $0.kind == .warn }.suffix(30).map { "[\($0.kind)] \($0.text)" }
            var out = "title: \(p.title)\nurl: \(p.url)\n"
            if !errors.isEmpty { out += "console errors and warnings:\n" + errors.joined(separator: "\n") + "\n" }
            out += "text of the page:\n" + text
            done(out)
        }
    }

    func screenshot(_ done: @escaping (String?) -> Void) {
        guard let p = active else { done(nil); return }
        let cfg = WKSnapshotConfiguration()
        if p.webView.bounds.width > 1280 { cfg.snapshotWidth = 1280 }
        p.webView.takeSnapshot(with: cfg) { img, _ in done(img?.pngData()?.base64EncodedString()) }
    }
}

// MARK: - The view of the browser (an editor tab)

struct BrowserView: View {
    @ObservedObject var store: BrowserStore
    var onAddToChat: ((String) -> Void)?

    var body: some View {
        Group {
            if let p = store.active {
                BrowserPageView(page: p, store: store, onAddToChat: onAddToChat).id(p.id)
            } else {
                Color.clear.onAppear { store.ensurePage() }
            }
        }
        .background(VS.editor)
    }
}

struct BrowserPageView: View {
    @ObservedObject var page: BrowserPage
    @ObservedObject var store: BrowserStore
    var onAddToChat: ((String) -> Void)?
    @State private var address = ""
    @State private var editing = false
    @State private var showConsole = false
    @State private var jsInput = ""
    @FocusState private var addressFocused: Bool
    @ObservedObject private var devtools = DevTools.shared

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if store.pages.count > 1 { pageStrip }
            if devtools.isOpen(page) && devtools.dockRight {
                // DevTools docked on the right: page and DevTools side by side
                GeometryReader { g in
                    HStack(spacing: 0) {
                        pageArea
                        DevToolsPanel(totalWidth: g.size.width)
                    }
                }
            } else {
                pageArea
                if showConsole { consoleDrawer }
                if devtools.isOpen(page) { DevToolsPanel() }
            }
        }
        .onAppear { address = page.url }
        .onChange(of: page.url) { _, u in if !addressFocused { address = u } }
    }

    private var pageArea: some View {
        ZStack(alignment: .top) {
            if page.url.isEmpty {
                newTabPage
            } else {
                WebViewHost(webView: page.webView)
            }
            if page.loading && page.progress < 1 {
                GeometryReader { g in
                    VS.accent.frame(width: g.size.width * page.progress, height: 2)
                }
                .frame(height: 2)
                .allowsHitTesting(false)
            }
            if addressFocused { suggestionList }
        }
    }

    // MARK: Toolbar: ← → ⟳, the address, ★, and the actions

    private var toolbar: some View {
        HStack(spacing: 2) {
            ActionButton(icon: .arrowLeft, help: "Back", enabled: page.canGoBack, agentID: "browser.back") { page.webView.goBack() }
            ActionButton(icon: .arrowRight, help: "Forward", enabled: page.canGoForward, agentID: "browser.forward") { page.webView.goForward() }
            if page.loading {
                ActionButton(icon: .close, help: "Stop", agentID: "browser.stop") { page.webView.stopLoading() }
            } else {
                ActionButton(icon: .refresh, help: "Reload", agentID: "browser.reload") { page.webView.reload() }
            }
            HStack(spacing: 6) {
                Codicon(page.url.isEmpty ? .search : (page.secure ? .lock : .globe), size: 13, color: VS.descFg)
                TextField("", text: $address, prompt: Text(store.searchEngine == .none ? "Enter a URL" : "Search or enter a URL")
                    .foregroundStyle(Color(hex: 0x989898)))
                    .font(.system(size: 13)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.webSearch)
                    .focused($addressFocused)
                    .onSubmit {
                        store.go(address)
                        addressFocused = false
                    }
                    .onKeyPress(.escape) { addressFocused = false; address = page.url; return .handled }
                    .agentField("browser.address", "Address of the integrated browser (a URL or a search)", text: $address,
                                submit: {
                                    store.go(address)
                                    addressFocused = false
                                }, focus: { addressFocused = true })
                if !page.url.isEmpty {
                    Button { store.toggleFavorite(page) } label: {
                        Codicon(store.isFavorite(page.url) ? .starFull : .starEmpty, size: 14,
                                color: store.isFavorite(page.url) ? Color(hex: 0xCCA700) : VS.descFg)
                    }
                    .buttonStyle(.plain)
                    .help(store.isFavorite(page.url) ? "Remove from Favorites" : "Add to Favorites")
                    .agentControl("browser.favorite", store.isFavorite(page.url) ? "Remove from Favorites" : "Add to Favorites",
                                  role: "toggle", selected: store.isFavorite(page.url)) { store.toggleFavorite(page) }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(VS.input, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(addressFocused ? VS.accent : VS.inputBorder, lineWidth: 1))
            .padding(.horizontal, 4)
            if let add = onAddToChat, !page.url.isEmpty {
                ActionButton(icon: .comment, help: "Add Page to Chat") {
                    store.readActive { text in add(text) }
                }
            }
            ActionButton(icon: .search, help: "Find in Page (⌘F)") {
                page.webView.findInteraction?.presentFindNavigator(showingReplace: false)
            }
            ActionButton(icon: .terminal, help: "Toggle Console", active: showConsole) {
                withAnimation(.easeOut(duration: 0.15)) { showConsole.toggle() }
            }
            if !page.url.isEmpty {
                ActionButton(icon: .inspect, help: "Inspect (⌥⌘I): Chrome DevTools", active: devtools.isOpen(page),
                             agentID: "inspect.toggle") {
                    if !devtools.isOpen(page) { showConsole = false }
                    devtools.toggle(page)
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
            ActionButton(icon: .deviceCamera, help: "Copy Screenshot") {
                store.screenshot { b in
                    if let b = b, let d = Data(base64Encoded: b), let img = UIImage(data: d) {
                        UIPasteboard.general.image = img
                        AppNotifications.shared.post("Screenshot copied to the clipboard")
                    }
                }
            }
            MenuButton(id: "browser.more", agentLabel: "More Actions… of the browser", items: { moreMenu }) { open in
                Codicon(.ellipsis, size: 16, color: VS.fg)
                    .frame(width: 22, height: 22)
                    .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .background(VS.editor)
        .overlay(alignment: .bottom) { VS.border.frame(height: 1) }
    }

    private var moreMenu: [VSMenuItem] {
        let p = page
        let s = store
        var m: [VSMenuItem] = []
        m.append(.item("New Tab") { s.newPage() })
        m.append(.item("Close Tab") { s.close(p.id) })
        m.append(.separator)
        m.append(.item("Zoom In") { p.zoom = min(3, p.zoom + 0.1) })
        m.append(.item("Zoom Out") { p.zoom = max(0.3, p.zoom - 0.1) })
        m.append(.item("Reset Zoom (\(Int((p.zoom * 100).rounded()))%)") { p.zoom = 1 })
        m.append(.separator)
        m.append(.item("Open in Safari", enabled: !p.url.isEmpty) {
            if let u = URL(string: p.url) { UIApplication.shared.open(u) }
        })
        m.append(.item("Copy URL", enabled: !p.url.isEmpty) { UIPasteboard.general.string = p.url })
        m.append(.separator)
        for e in SearchEngine.allCases {
            m.append(.item("Search with \(e.rawValue)", checked: s.searchEngine == e) { s.searchEngine = e })
        }
        m.append(.separator)
        m.append(.item("Clear History") { s.clearHistory() })
        m.append(.item("Clear Cookies and Site Data") { s.clearStorage() })
        return m
    }

    // more than one page: a small strip to switch between them
    private var pageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(store.pages) { p in
                    PageChip(page: p, active: p.id == page.id,
                             onSelect: { store.activeID = p.id },
                             onClose: { store.close(p.id) })
                }
                ActionButton(icon: .add, help: "New Tab", size: 22, iconSize: 14) { store.newPage() }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 30)
        .background(VS.tabsBar)
        .overlay(alignment: .bottom) { VS.border.frame(height: 1) }
    }

    // MARK: New tab: favorites and recent pages

    private var newTabPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Codicon(.globe, size: 30, color: VS.descFg)
                    Text("New Tab").font(.system(size: 22, weight: .semibold)).foregroundStyle(VS.fg)
                }
                .padding(.top, 30)
                if !store.favorites.isEmpty {
                    Text("FAVORITES").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                        ForEach(store.favorites, id: \.url) { f in
                            Button { store.go(f.url) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Codicon(.starFull, size: 14, color: Color(hex: 0xCCA700))
                                    Text(f.title).font(.system(size: 12, weight: .medium)).foregroundStyle(VS.fg).lineLimit(2)
                                    Text(URL(string: f.url)?.host ?? f.url).font(.system(size: 10)).foregroundStyle(VS.descFg).lineLimit(1)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                            .agentControl("browser.favorite:" + f.title, "Favorite: " + f.title + " (" + f.url + ")", role: "link") { store.go(f.url) }
                        }
                    }
                }
                if !store.history.isEmpty {
                    Text("RECENT").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                    ForEach(store.history.prefix(12), id: \.self) { h in
                        Button { store.go(h.url) } label: {
                            HStack(spacing: 8) {
                                Codicon(.history, size: 14, color: VS.descFg)
                                Text(h.title.isEmpty ? h.url : h.title).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                                Spacer()
                                Text(URL(string: h.url)?.host ?? "").font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .agentControl("browser.recent:" + (h.title.isEmpty ? h.url : h.title), "Recent: " + h.url, role: "link") { store.go(h.url) }
                    }
                }
                if store.favorites.isEmpty && store.history.isEmpty {
                    Text("Type an address or a search above. Open the pages of your folder with right-click › Open in Integrated Browser.")
                        .font(.system(size: 13)).foregroundStyle(VS.descFg)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 30)
            .frame(maxWidth: .infinity)
        }
    }

    private var suggestionList: some View {
        let items = store.suggestions(address == page.url ? "" : address)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, s in
                Button {
                    address = s.url
                    store.go(s.url)
                    addressFocused = false
                } label: {
                    HStack(spacing: 8) {
                        Codicon(s.icon, size: 14, color: s.icon == .starFull ? Color(hex: 0xCCA700) : VS.descFg)
                        Text(s.title.isEmpty ? s.url : s.title).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                        Text(s.url).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .agentControl("browser.suggestion:" + (s.title.isEmpty ? s.url : s.title),
                              "Go to \(s.title.isEmpty ? s.url : s.title) (\(s.url))", role: "option") {
                    address = s.url
                    store.go(s.url)
                    addressFocused = false
                }
            }
        }
        .padding(.vertical, items.isEmpty ? 0 : 4)
        .background(VS.widget, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(items.isEmpty ? Color.clear : VS.widgetBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(items.isEmpty ? 0 : 0.35), radius: 8, y: 3)
        .frame(maxWidth: 620)
        .padding(.top, 2)
        .padding(.horizontal, 80)
    }

    // MARK: Console (the part of the Developer Tools we can have on iPad)

    private var consoleDrawer: some View {
        VStack(spacing: 0) {
            HStack {
                Text("CONSOLE").font(.system(size: 11)).foregroundStyle(VS.fg)
                Spacer()
                ActionButton(icon: .clearAll, help: "Clear Console", size: 22, iconSize: 14) { page.console = [] }
                ActionButton(icon: .close, help: "Close", size: 22, iconSize: 14) { showConsole = false }
            }
            .padding(.horizontal, 10).frame(height: 28)
            .overlay(alignment: .top) { VS.border.frame(height: 1) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(page.console) { l in
                            HStack(alignment: .top, spacing: 6) {
                                Text(prefix(l.kind)).font(.system(size: 11, design: .monospaced)).foregroundStyle(color(l.kind))
                                Text(l.text).font(.system(size: 12, design: .monospaced)).foregroundStyle(color(l.kind))
                                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .id(l.id)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .onChange(of: page.console.count) { _, _ in
                    if let last = page.console.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            HStack(spacing: 6) {
                Text("›").font(.system(size: 13, design: .monospaced)).foregroundStyle(VS.accent)
                TextField("", text: $jsInput, prompt: Text("JavaScript").foregroundStyle(Color(hex: 0x989898)))
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit {
                        let js = jsInput
                        jsInput = ""
                        if !js.trimmingCharacters(in: .whitespaces).isEmpty { page.evaluate(js) }
                    }
                    .agentField("browser.console", "JavaScript console of the page", text: $jsInput, submit: {
                        let js = jsInput
                        jsInput = ""
                        if !js.trimmingCharacters(in: .whitespaces).isEmpty { page.evaluate(js) }
                    })
            }
            .padding(.horizontal, 10).frame(height: 28)
            .overlay(alignment: .top) { VS.border.frame(height: 1) }
        }
        .frame(height: 200)
        .background(VS.panel)
    }

    private func prefix(_ k: BrowserLog.Kind) -> String {
        switch k {
        case .input: return "›"
        case .result: return "‹"
        case .error: return "✕"
        case .warn: return "!"
        case .log: return " "
        }
    }

    private func color(_ k: BrowserLog.Kind) -> Color {
        switch k {
        case .error: return Color(hex: 0xF48771)
        case .warn: return Color(hex: 0xCCA700)
        case .input: return VS.accent
        case .result: return VS.descFg
        case .log: return VS.fg
        }
    }
}

struct PageChip: View {
    @ObservedObject var page: BrowserPage
    let active: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Codicon(.globe, size: 12, color: VS.descFg)
            Text(page.displayTitle).font(.system(size: 11)).foregroundStyle(active ? VS.fg : VS.descFg).lineLimit(1)
                .frame(maxWidth: 150)
            Button(action: onClose) { Codicon(.close, size: 11, color: VS.descFg) }.buttonStyle(.plain)
                .agentControl("browser.page:" + page.displayTitle + "/close", "Close the page " + page.displayTitle, action: onClose)
        }
        .padding(.horizontal, 8).frame(height: 22)
        .background(active ? Color.white.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .agentControl("browser.page:" + page.displayTitle, "Page " + page.displayTitle, role: "tab", selected: active, action: onSelect)
    }
}

// The WKWebView of a page inside SwiftUI (moved, not recreated, when the tab changes)
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WebViewBox { WebViewBox(webView) }

    func updateUIView(_ v: WebViewBox, context: Context) { v.claim() }
}

// A place where a web view is shown. One web view can be in one place only: when SwiftUI swaps the place
// (the DevTools closing, the Live Preview going full screen and back) the new box was made, then the old one
// took the page back just before disappearing, and the page stayed white (out of the window: 113×396,
// "hidden"). Now only a box that is in a window takes the web view, and a box that leaves the window hands
// it to another box of the same web view that is still on screen.
final class WebViewBox: UIView {
    let webView: WKWebView
    private static var boxes: [ObjectIdentifier: NSHashTable<WebViewBox>] = [:]

    init(_ webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        backgroundColor = .white
        let key = ObjectIdentifier(webView)
        let t = WebViewBox.boxes[key] ?? NSHashTable<WebViewBox>.weakObjects()
        t.add(self)
        WebViewBox.boxes[key] = t
    }

    required init?(coder: NSCoder) { fatalError() }

    // takes the web view, if this box is on screen
    func claim() {
        guard window != nil else { return }
        if webView.superview !== self {
            webView.removeFromSuperview()
            addSubview(webView)
        }
        webView.frame = bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            claim()
        } else if webView.superview === self {
            // leaving the screen with the page: another box of this page still on screen takes it
            let others = WebViewBox.boxes[ObjectIdentifier(webView)]?.allObjects ?? []
            others.last { $0 !== self && $0.window != nil }?.claim()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if webView.superview === self { webView.frame = bounds }
    }
}
