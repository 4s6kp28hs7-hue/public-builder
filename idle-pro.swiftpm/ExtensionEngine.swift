import SwiftUI
import WebKit

// MARK: - The engine of the extensions: a hidden WKWebView, one Web Worker per extension
//
// Why a web view: WebKit gives the extensions their own process (a crash or a loop doesn't touch the app),
// the JIT, fetch and Web Workers. Everything it needs (the host page and the API) is inside the app
// (ExtensionAPI), so it starts without the network. ExtensionHost decides what runs; this class only moves
// messages: start/stop/send towards the page, calls and events back to ExtensionHost.handle.

final class ExtensionEngine: NSObject {
    static let scheme = "idle-ext"

    private(set) var webView: WKWebView!
    private var ready = false
    private var queue: [(String, [String: Any])] = []        // calls waiting for the page
    private var tokens: [String: String] = [:]               // token → extension (the synchronous channel)
    private var tasks: Set<ObjectIdentifier> = []            // requests of the page still open
    private(set) var restarts = 0
    // something the page said: ExtensionHost answers
    var onMessage: ((String, String, [String: Any]) -> Any?)?                  // at once, in order
    var onMessageLater: ((String, String, [String: Any]) async -> Any?)?       // when onMessage said ExtensionHost.later
    var onRestart: (() -> Void)?
    var lastBlobRestart = Date.distantPast

    override init() {
        super.init()
        makeWebView()
    }

    private func makeWebView() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let handler = SchemeHandler()
        handler.engine = self
        cfg.setURLSchemeHandler(handler, forURLScheme: ExtensionEngine.scheme)
        let ucc = WKUserContentController()
        ucc.addScriptMessageHandler(ReplyHandler(engine: self), contentWorld: .page, name: "idleExt")
        cfg.userContentController = ucc
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: cfg)
        wv.navigationDelegate = self
        wv.isUserInteractionEnabled = false
        wv.isAccessibilityElement = false
        webView = wv
        ready = false
        wv.load(URLRequest(url: URL(string: "\(ExtensionEngine.scheme)://host/index.html")!))
    }

    // MARK: Towards the page

    func start(id: String, name: String, source: String, state: [String: Any], config: [String: Any],
               storage: [String: String], allow: [String]) {
        let token = UUID().uuidString
        tokens = tokens.filter { $0.value != id }
        tokens[token] = id
        run("__host.start(spec)", ["spec": ["id": id, "name": name, "source": source, "token": token,
                                            "state": state, "config": config, "storage": storage, "allow": allow]])
    }

    func stop(_ id: String) {
        tokens = tokens.filter { $0.value != id }
        run("__host.stop(id)", ["id": id])
    }

    func kill(_ id: String) {
        tokens = tokens.filter { $0.value != id }
        run("__host.kill(id)", ["id": id])
    }

    func send(_ id: String, _ msg: [String: Any]) { run("__host.send(id, msg)", ["id": id, "msg": msg]) }

    func send(_ ids: [String], _ msg: [String: Any]) {
        guard !ids.isEmpty else { return }
        run("__host.sendMany(ids, msg)", ["ids": ids, "msg": msg])
    }

    private func run(_ js: String, _ args: [String: Any]) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.run(js, args) }
            return
        }
        guard ready else {
            queue.append((js, args))
            return
        }
        webView.callAsyncJavaScript(js, arguments: args, in: nil, in: .page) { r in
            if case .failure(let e) = r { Perf.note("Extension engine: \(e.localizedDescription)") }
        }
    }

    // the whole page again (after WebKit closed its process, or a change of permissions)
    func restart() {
        restarts += 1
        tokens = [:]
        queue = []
        webView.navigationDelegate = nil
        webView.stopLoading()
        let old = webView
        makeWebView()
        EngineHostView.replace(old, with: webView)
        onRestart?()
    }

    // MARK: From the page

    // always on the main thread: it can call the web view (WebKit stops the app if it's called from elsewhere)
    fileprivate func received(_ body: Any) -> Any? {
        guard let d = body as? [String: Any], let k = d["k"] as? String else { return nil }
        if k == "hostReady" {
            ready = true
            let waiting = queue
            queue = []
            for (js, args) in waiting { run(js, args) }
            return nil
        }
        guard let ext = d["ext"] as? String, !ext.isEmpty else { return nil }
        if k == "blobsLost" {
            // WebKit's network process was closed (long time in the background): the page and every extension
            // start again (at most once every 30 s, so a real problem doesn't loop)
            if Date().timeIntervalSince(lastBlobRestart) > 30 {
                lastBlobRestart = Date()
                Perf.note("Extension engine: the worker files didn't load (\(ext)), restarting the page")
                DispatchQueue.main.async { self.restart() }
                return nil
            }
            return onMessage?(ext, "error", ["text": "The extension couldn't load (WebKit: Load failed). Try extensions reload.", "line": 0])
        }
        return onMessage?(ext, k, d)
    }

    @MainActor fileprivate func receivedLater(_ body: Any) async -> Any? {
        guard let d = body as? [String: Any], let k = d["k"] as? String, let ext = d["ext"] as? String else { return nil }
        return await onMessageLater?(ext, k, d)
    }

    static func isLater(_ v: Any?) -> Bool { (v as? NSObject) === ExtensionHost.later }

    // the synchronous channel: { token, m, a } → { v } or { e }
    @MainActor fileprivate func sync(_ data: Data) async -> Data {
        func answer(_ o: [String: Any]) -> Data {
            (try? JSONSerialization.data(withJSONObject: o, options: [.fragmentsAllowed])) ?? Data("{}".utf8)
        }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = o["token"] as? String, let m = o["m"] as? String else {
            return answer(["e": "bad request"])
        }
        guard let ext = tokens[token] else { return answer(["e": "unknown extension"]) }
        if m == "ping" { return answer(["v": "pong"]) }
        let body: [String: Any] = ["m": m, "a": o["a"] ?? []]
        var v = onMessage?(ext, "call", body)
        if ExtensionEngine.isLater(v) { v = await onMessageLater?(ext, "call", body) }
        if let f = v as? ExtFail { return answer(["e": f.message]) }
        return answer(["v": ExtensionEngine.json(v)])
    }

    // only values that JSON (and WebKit) understand
    static func json(_ v: Any?) -> Any {
        switch v {
        case nil: return NSNull()
        case let s as String: return s
        case let n as NSNumber: return n             // Bool, Int and Double too
        case let a as [Any]: return a.map { json($0) }
        case let d as [String: Any]: return d.mapValues { json($0) }
        default: return NSNull()
        }
    }

    // MARK: The idle-ext:// scheme: the host page (offline) and the synchronous channel

    fileprivate func startTask(_ task: WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        tasks.insert(key)
        let url = task.request.url
        func respond(_ data: Data, _ type: String, status: Int = 200) {
            guard tasks.contains(key), let url = url else { return }
            tasks.remove(key)
            let headers = ["Content-Type": type, "Cache-Control": "no-store",
                           "Content-Security-Policy": "default-src 'self' blob: data: 'unsafe-inline' 'unsafe-eval'; connect-src * blob: data:"]
            let r = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            task.didReceive(r)
            task.didReceive(data)
            task.didFinish()
        }
        switch url?.path ?? "" {
        case "/index.html", "/":
            respond(Data(ExtensionAPI.hostHTML.utf8), "text/html; charset=utf-8")
        case "/sync":
            var body = task.request.httpBody
            if body == nil, let s = task.request.httpBodyStream { body = ExtensionEngine.readAll(s) }
            if body == nil || body!.isEmpty,
               let q = url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })?
                .queryItems?.first(where: { $0.name == "q" })?.value {
                body = Data(q.utf8)
            }
            let data = body ?? Data()
            Task { @MainActor in
                let out = await self.sync(data)
                respond(out, "application/json")
            }
        default:
            respond(Data("not found".utf8), "text/plain", status: 404)
        }
    }

    fileprivate func stopTask(_ task: WKURLSchemeTask) { tasks.remove(ObjectIdentifier(task)) }

    private static func readAll(_ s: InputStream) -> Data {
        var out = Data()
        s.open()
        defer { s.close() }
        var buf = [UInt8](repeating: 0, count: 16384)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        return out
    }
}

extension ExtensionEngine: WKNavigationDelegate {
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        DispatchQueue.main.async {
            guard webView === self.webView else { return }
            Perf.note("Extension engine: WebKit closed its process, starting again")
            self.restart()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        DispatchQueue.main.async { Perf.note("Extension engine page: \(error.localizedDescription)") }
    }
}

private final class ReplyHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var engine: ExtensionEngine?
    init(engine: ExtensionEngine) { self.engine = engine }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let body = message.body
        // on the main thread and in order (create a view, then put its HTML)
        guard let engine = engine else { replyHandler(nil, "The engine stopped."); return }
        let v = engine.received(body)
        if ExtensionEngine.isLater(v) {
            Task { @MainActor [weak engine] in
                let r = await engine?.receivedLater(body)
                if let f = r as? ExtFail { replyHandler(nil, f.message) } else { replyHandler(ExtensionEngine.json(r), nil) }
            }
        } else if let f = v as? ExtFail {
            replyHandler(nil, f.message)
        } else {
            replyHandler(ExtensionEngine.json(v), nil)
        }
    }
}

private final class SchemeHandler: NSObject, WKURLSchemeHandler {
    weak var engine: ExtensionEngine?

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        engine?.startTask(urlSchemeTask)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        engine?.stopTask(urlSchemeTask)
    }
}

// The web view of the engine lives in the window (1×1 pt, invisible) like the Python one: a web view outside of
// the window gets its timers slowed down by iOS
struct EngineHostView: UIViewRepresentable {
    private static weak var container: UIView?

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        v.isUserInteractionEnabled = false
        v.isAccessibilityElement = false
        v.accessibilityElementsHidden = true
        EngineHostView.container = v
        let wv = ExtensionHost.shared.engine.webView!
        wv.removeFromSuperview()
        wv.frame = v.bounds
        v.addSubview(wv)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    static func replace(_ old: WKWebView?, with new: WKWebView) {
        old?.removeFromSuperview()
        guard let c = container else { return }
        new.frame = c.bounds
        c.addSubview(new)
    }
}
