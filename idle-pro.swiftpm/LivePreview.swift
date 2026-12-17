import SwiftUI
import WebKit
import UniformTypeIdentifiers

// MARK: - Live Preview (like the Live Preview / Live Server extensions of VS Code)
// The pages of the open folder are shown in a browser next to the editor. The files are served from
// the workspace itself, including what's typed and not yet saved, so relative links (style.css,
// script.js, images/…) work. Every change reloads the page; a change to a .css file only refreshes the
// styles, without reloading. console.log and the errors of the page go to OUTPUT.

extension Notification.Name {
    // object: the path of the file that changed (Workspace.setContent)
    static let workspaceTextChanged = Notification.Name("ws.textChanged")
}

final class LivePreview: NSObject, ObservableObject {
    static let shared = LivePreview()

    @Published private(set) var path: String?            // the page shown (a path of the workspace)
    @Published var address = ""                          // the address bar: /folder/page.html
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loading = false
    @Published var fullScreen = false                    // the page over the whole window (⌃⌘F / Esc)

    weak var ws: Workspace?
    var onConsole: ((String, Bool) -> Void)?             // text, error

    private let scheme = PreviewScheme()
    private var reloadWork: DispatchWorkItem?
    private var cssOnly = true
    private var observations: [NSKeyValueObservation] = []

    private(set) lazy var webView: WKWebView = {
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(scheme, forURLScheme: PreviewScheme.name)
        c.allowsInlineMediaPlayback = true
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        let h = WeakHandler()
        h.target = self
        c.userContentController.add(h, name: "idlePreview")
        c.userContentController.addUserScript(WKUserScript(source: LivePreview.consoleBridge,
                                                           injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let wv = WKWebView(frame: .zero, configuration: c)
        wv.navigationDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.isInspectable = true
        wv.backgroundColor = .white
        observations = [
            wv.observe(\.canGoBack) { [weak self] v, _ in DispatchQueue.main.async { self?.canGoBack = v.canGoBack } },
            wv.observe(\.canGoForward) { [weak self] v, _ in DispatchQueue.main.async { self?.canGoForward = v.canGoForward } },
            wv.observe(\.isLoading) { [weak self] v, _ in DispatchQueue.main.async { self?.loading = v.isLoading } },
            wv.observe(\.url) { [weak self] v, _ in
                DispatchQueue.main.async {
                    guard let self = self, let u = v.url else { return }
                    self.address = u.scheme == PreviewScheme.name ? u.path : u.absoluteString
                    if u.scheme == PreviewScheme.name {
                        let p = String(u.path.drop { $0 == "/" })
                        if !p.isEmpty { self.path = p }
                    }
                }
            }
        ]
        return wv
    }()

    override init() {
        super.init()
        scheme.preview = self
        NotificationCenter.default.addObserver(self, selector: #selector(textChanged(_:)),
                                               name: .workspaceTextChanged, object: nil)
    }

    // Opens a page of the workspace
    func open(_ p: String, in ws: Workspace) {
        self.ws = ws
        path = p
        webView.load(URLRequest(url: PreviewScheme.url(for: p)))
    }

    // What's typed in the address bar: a path of the workspace or a web address
    func go(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        if t.hasPrefix("http://") || t.hasPrefix("https://"), let u = URL(string: t) {
            webView.load(URLRequest(url: u))
        } else {
            let p = String(t.drop { $0 == "/" })
            webView.load(URLRequest(url: PreviewScheme.url(for: p)))
        }
    }

    func reload() { webView.reload() }
    func back() { webView.goBack() }
    func forward() { webView.goForward() }

    func close() {
        reloadWork?.cancel()
        fullScreen = false
        path = nil
        webView.loadHTMLString("", baseURL: nil)
    }

    // A file of the workspace changed: the page follows (with a short pause while typing)
    @objc private func textChanged(_ n: Notification) {
        guard path != nil, webView.window != nil else { return }
        let changed = n.object as? String ?? ""
        let css = Workspace.ext(changed) == "css"
        if reloadWork == nil { cssOnly = true }
        cssOnly = cssOnly && css
        reloadWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.reloadWork = nil
            if self.cssOnly {
                // only the styles: the page keeps its state (scroll, what's typed in its fields…)
                self.webView.evaluateJavaScript(LivePreview.refreshCSS, completionHandler: nil)
            } else {
                self.webView.reload()
            }
        }
        reloadWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    // console.* and the errors of the page → Swift (then OUTPUT)
    static let consoleBridge = #"""
    (function () {
      function text(a) {
        if (typeof a === 'string') return a;
        if (a instanceof Error) return a.name + ': ' + a.message;
        try { var s = JSON.stringify(a); return s === undefined ? String(a) : s; } catch (e) { return String(a); }
      }
      function send(level, args) {
        try {
          window.webkit.messageHandlers.idlePreview.postMessage({
            level: level, text: Array.prototype.map.call(args, text).join(' ')
          });
        } catch (e) {}
      }
      ['log', 'info', 'warn', 'error', 'debug'].forEach(function (l) {
        var original = console[l];
        console[l] = function () { send(l, arguments); if (original) original.apply(console, arguments); };
      });
      window.addEventListener('error', function (e) {
        if (!e.message) return;
        var where = e.filename ? ' (' + e.filename.split('/').pop() + ':' + e.lineno + ')' : '';
        send('error', ['Uncaught ' + e.message + where]);
      });
      window.addEventListener('unhandledrejection', function (e) {
        send('error', ['Uncaught (in promise) ' + text(e.reason)]);
      });
    })();
    """#

    static let refreshCSS = #"""
    document.querySelectorAll('link[rel="stylesheet"]').forEach(function (l) {
      var u = l.href.split('?')[0];
      l.href = u + '?v=' + Date.now();
    });
    """#
}

extension LivePreview: WKScriptMessageHandler, WKNavigationDelegate {
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any], let t = d["text"] as? String else { return }
        let level = d["level"] as? String ?? "log"
        onConsole?(level == "log" ? t : "[\(level)] " + t, level == "error")
    }
}

// MARK: - The files of the workspace, served to the preview (idle-preview://workspace/<path>)

final class PreviewScheme: NSObject, WKURLSchemeHandler {
    static let name = "idle-preview"
    weak var preview: LivePreview?

    static func url(for path: String) -> URL {
        var c = URLComponents()
        c.scheme = name
        c.host = "workspace"
        c.path = "/" + path
        return c.url ?? URL(string: "\(name)://workspace/")!
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        // the Markdown renderer of the previews (downloaded once, then from the cache)
        if url.path == "/__idle/marked.js" {
            Task { @MainActor in
                let d = (try? await WebAssets.data(TextPreview.markedPackage, TextPreview.markedPath)) ?? Data()
                PreviewScheme.respond(task, url, d, status: d.isEmpty ? 404 : 200, type: "text/javascript; charset=utf-8")
            }
            return
        }
        // a Markdown or CSV file opened as the page: made into HTML (a fetch() of the file still gets the text)
        let top = task.request.mainDocumentURL == nil || task.request.mainDocumentURL == url
        let asked = String(url.path.drop { $0 == "/" })
        if top, TextPreview.isRendered(asked), let d = preview?.ws?.previewData(asked) {
            let html = TextPreview.page(for: asked, text: String(decoding: d, as: UTF8.self))
            PreviewScheme.respond(task, url, Data(html.utf8), status: 200, type: "text/html; charset=utf-8")
            return
        }
        var p = String(url.path.drop { $0 == "/" })
        if p.isEmpty || p.hasSuffix("/") { p += "index.html" }
        var data = preview?.ws?.previewData(p)
        // a folder: its index.html
        if data == nil, Workspace.ext(p).isEmpty, let d = preview?.ws?.previewData(p + "/index.html") {
            data = d
            p += "/index.html"
        }
        let status = data == nil ? 404 : 200
        let body = data ?? Data(PreviewScheme.notFound(p).utf8)
        let type = data == nil ? "text/html; charset=utf-8" : PreviewScheme.mime(p)
        let headers = ["Content-Type": type, "Content-Length": "\(body.count)", "Cache-Control": "no-store",
                       "Access-Control-Allow-Origin": "*"]
        if let r = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(r)
        }
        task.didReceive(body)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    static func respond(_ task: WKURLSchemeTask, _ url: URL, _ body: Data, status: Int, type: String) {
        let headers = ["Content-Type": type, "Content-Length": "\(body.count)", "Cache-Control": "no-store",
                       "Access-Control-Allow-Origin": "*"]
        if let r = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(r)
        }
        task.didReceive(body)
        task.didFinish()
    }

    static func mime(_ p: String) -> String {
        switch Workspace.ext(p) {
        case "html", "htm": return "text/html; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "txt", "md", "csv", "py": return "text/plain; charset=utf-8"
        default:
            return UTType(filenameExtension: Workspace.ext(p))?.preferredMIMEType ?? "application/octet-stream"
        }
    }

    // like the "Cannot GET" page of Live Server
    static func notFound(_ p: String) -> String {
        let safe = p.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        return """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>body{font:14px -apple-system,sans-serif;color:#ccc;background:#1f1f1f;padding:24px}code{color:#ce9178}</style>
        </head><body><h3>404 — File not found</h3><p><code>/\(safe)</code> isn't in the open folder.</p></body></html>
        """
    }
}

// MARK: - The panel (secondary side bar): a small browser

struct LivePreviewPanel: View {
    let onClose: () -> Void
    var isFull = false                                    // the copy shown full screen (LivePreviewFullScreen)
    @ObservedObject private var preview = LivePreview.shared
    @State private var editingAddress: String?
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text("LIVE PREVIEW")
                    .font(.system(size: 11))
                    .foregroundStyle(VS.fg)
                if let p = preview.path {
                    Text(Workspace.displayName(p))
                        .font(.system(size: 11))
                        .foregroundStyle(VS.descFg)
                        .lineLimit(1)
                        .padding(.leading, 6)
                }
                Spacer(minLength: 4)
                ActionButton(icon: preview.fullScreen ? .screenNormal : .screenFull,
                             help: preview.fullScreen ? "Exit Full Screen" : "Full Screen",
                             enabled: preview.path != nil,
                             agentID: "livePreview.fullScreen") { toggleFull() }
                if !isFull {
                    ActionButton(icon: .close, help: "Close Preview", action: onClose)
                }
            }
            .padding(.leading, 20).padding(.trailing, 8)
            .frame(height: VS.titleBarHeight)
            // back · forward · reload · address
            HStack(spacing: 2) {
                ActionButton(icon: .arrowLeft, help: "Back", enabled: preview.canGoBack) { preview.back() }
                ActionButton(icon: .arrowRight, help: "Forward", enabled: preview.canGoForward) { preview.forward() }
                ActionButton(icon: preview.loading ? .close : .refresh, help: "Reload") { preview.reload() }
                TextField("", text: Binding(get: { editingAddress ?? preview.address },
                                            set: { editingAddress = $0 }))
                    .focused($addressFocused)
                    .font(.system(size: 12))
                    .foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit {
                        if let t = editingAddress { preview.go(t) }
                        editingAddress = nil
                    }
                    .onChange(of: addressFocused) { _, f in if !f { editingAddress = nil } }
                    .padding(.horizontal, 6).frame(height: 24)
                    .background(VS.input, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(addressFocused ? VS.accent : VS.inputBorder, lineWidth: 1))
                    .agentField("livePreview.address", "Address of the Live Preview",
                                text: Binding(get: { editingAddress ?? preview.address }, set: { editingAddress = $0 }),
                                submit: {
                                    if let t = editingAddress { preview.go(t) }
                                    editingAddress = nil
                                },
                                focus: { addressFocused = true })
            }
            .padding(.horizontal, 8).padding(.bottom, 6)
            if preview.path != nil && preview.fullScreen && !isFull {
                // the page is shown over the whole window: one web view can be in one place only
                Text("The page is shown full screen.")
                    .font(.system(size: 13))
                    .foregroundStyle(VS.descFg)
                    .padding(.horizontal, 20).padding(.top, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if preview.path != nil {
                PreviewWebHost(webView: preview.webView)
                    .id(isFull)
            } else {
                Text("Open an HTML file and choose Show Preview to see the page here. It updates while you type.")
                    .font(.system(size: 13))
                    .foregroundStyle(VS.fg)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20).padding(.top, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(VS.sideBar)
    }

    private func toggleFull() {
        withAnimation(.easeInOut(duration: 0.15)) { preview.fullScreen.toggle() }
    }
}

// MARK: - Full screen: the same panel over the whole window (button in the header of the Live Preview;
// Esc or the button again to come back)

struct LivePreviewFullScreen: View {
    @ObservedObject private var preview = LivePreview.shared

    var body: some View {
        if preview.fullScreen && preview.path != nil {
            LivePreviewPanel(onClose: { exit() }, isFull: true)
                .ignoresSafeArea(.container, edges: .bottom)
                .transition(.opacity)
                .onKeyPress(.escape) { exit(); return .handled }
                .agentWindow("livePreviewFull", "Live Preview full screen") { exit() }
        }
    }

    private func exit() {
        withAnimation(.easeInOut(duration: 0.15)) { preview.fullScreen = false }
    }
}

struct PreviewWebHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WebViewBox { WebViewBox(webView) }
    func updateUIView(_ box: WebViewBox, context: Context) { box.claim() }
}
