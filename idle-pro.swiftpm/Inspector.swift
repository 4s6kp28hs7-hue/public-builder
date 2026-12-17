import SwiftUI
import WebKit

// MARK: - Inspect: the real Chrome DevTools for the pages of the integrated browser
//
// The DevTools front end (the interface of Chrome: Elements, Styles, Console, Sources, Network, Application)
// runs in its own WKWebView. It thinks it talks to Chrome through a WebSocket ("ws=idle"); the socket is
// replaced (devtoolsShim) by a bridge to the app, which passes the messages to chobitsu, a library that
// answers the Chrome DevTools Protocol from inside the inspected page.
//
// Files: the front end packaged by chii 1.15.5 (MIT; front end BSD, © The Chromium Authors) and chobitsu 1.8.6
// (MIT), downloaded the first time from jsDelivr and kept on the iPad (then it works offline).
//
// Limits on iPad: Network sees only the requests made by the page's code (fetch/XHR), there is no Performance
// or Memory panel, the JavaScript debugger can't pause the page.

// MARK: Files downloaded once and kept (jsDelivr → Application Support/WebAssets)

enum WebAssets {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WebAssets", isDirectory: true)
    }

    static func local(_ package: String, _ path: String) -> URL {
        root.appendingPathComponent(package, isDirectory: true).appendingPathComponent(path)
    }

    static func isCached(_ package: String, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: local(package, path).path)
    }

    // package = "chii@1.15.5", path = "public/front_end/chii_app.html"
    static func data(_ package: String, _ path: String) async throws -> Data {
        let file = local(package, path)
        if let d = try? Data(contentsOf: file) { return d }
        var lastError: Error = URLError(.badServerResponse)
        for base in ["https://cdn.jsdelivr.net/npm/", "https://unpkg.com/"] {
            guard let u = URL(string: base + package + "/" + path) else { continue }
            do {
                let (d, r) = try await URLSession.shared.data(from: u)
                guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.fileDoesNotExist) }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: file, options: .atomic)
                return d
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    static func mime(_ path: String) -> String {
        switch Workspace.ext(path) {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "avif": return "image/avif"
        case "wasm": return "application/wasm"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}

// MARK: The scheme of the front end: idle-devtools://app/<path of front_end>

final class DevToolsScheme: NSObject, WKURLSchemeHandler {
    static let name = "idle-devtools"
    private var stopped = Set<ObjectIdentifier>()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        if path.hasPrefix("/") { path.removeFirst() }
        if path.isEmpty { path = "chii_app.html" }
        let key = ObjectIdentifier(task as AnyObject)
        Task { @MainActor in
            do {
                let d = try await WebAssets.data(DevTools.frontendPackage, "public/front_end/" + path)
                guard !self.stopped.contains(key) else { return }
                let r = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                        headerFields: ["Content-Type": WebAssets.mime(path),
                                                       "Access-Control-Allow-Origin": "*"])!
                task.didReceive(r)
                task.didReceive(d)
                task.didFinish()
            } catch {
                guard !self.stopped.contains(key) else { return }
                task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task as AnyObject))
    }
}

// MARK: The bridge between the inspected page and the front end

final class DevTools: NSObject, ObservableObject, WKScriptMessageHandler {
    static let shared = DevTools()
    static let frontendPackage = "chii@1.15.5"
    static let agentPackage = "chobitsu@1.8.6"

    @Published private(set) var openPageID: UUID?          // the page whose DevTools are open (one at a time)
    @Published var height: CGFloat = UserDefaults.standard.object(forKey: "devtools.height") as? CGFloat ?? 340 {
        didSet { UserDefaults.standard.set(height, forKey: "devtools.height") }
    }
    // where the panel is: under the page (like Chrome's default) or on its right, side by side
    @Published var dockRight: Bool = UserDefaults.standard.bool(forKey: "devtools.dockRight") {
        didSet { UserDefaults.standard.set(dockRight, forKey: "devtools.dockRight") }
    }
    // docked on the right: the part of the width taken by the DevTools (0.5 = half and half)
    @Published var widthFraction: CGFloat = UserDefaults.standard.object(forKey: "devtools.widthFraction") as? CGFloat ?? 0.5 {
        didSet { UserDefaults.standard.set(widthFraction, forKey: "devtools.widthFraction") }
    }
    @Published private(set) var status: String?             // "Downloading DevTools… 120 of 620"
    @Published private(set) var failed: String?

    private(set) var frontend: WKWebView?
    private weak var inspected: WKWebView?
    private var withHandler = Set<ObjectIdentifier>()       // pages that already have the message handler
    private var agentSource: String?
    private var frontendErrors: [String] = []      // JavaScript errors of the DevTools front end (for Claude)
    private var pending: [Int: CheckedContinuation<String, Never>] = [:]   // Claude's commands (browser_devtools)
    private var nextID = 900_000
    private var prefetching = false
    private var navObserver: NSObjectProtocol?

    private override init() {
        super.init()
        navObserver = NotificationCenter.default.addObserver(forName: .browserPageDidFinish, object: nil, queue: .main) { [weak self] n in
            guard let self = self, let w = n.object as? WKWebView, w === self.inspected else { return }
            // a new page in the same tab: the agent is injected again and the front end reconnects
            Task { @MainActor in
                await self.injectAgent(into: w)
                if self.openPageID != nil { self.reloadFrontend() }
            }
        }
    }

    func isOpen(_ page: BrowserPage) -> Bool { openPageID == page.id }

    func toggle(_ page: BrowserPage) {
        if isOpen(page) { close() } else { Task { @MainActor in await open(page) } }
    }

    @MainActor
    func open(_ page: BrowserPage) async {
        failed = nil
        openPageID = page.id
        inspected = page.webView
        await injectAgent(into: page.webView)
        _ = makeFrontend()
        reloadFrontend()
        prefetch()
    }

    func close() {
        openPageID = nil
        frontend?.loadHTMLString("", baseURL: nil)
    }

    // Reload / Try Again: the agent is put in the page again (if missing) and the front end reconnects
    func reconnect() {
        failed = nil
        Task { @MainActor in
            if let w = inspected { await injectAgent(into: w) }
            reloadFrontend()
        }
    }

    func reloadFrontend() {
        guard let fe = frontend else { return }
        let u = URL(string: "\(DevToolsScheme.name)://app/chii_app.html?ws=idle&v=\(Int(Date().timeIntervalSince1970))")!
        applyTheme(fe)
        fe.load(URLRequest(url: u))
    }

    // DevTools follow the light/dark look of the app's theme
    private func applyTheme(_ fe: WKWebView) {
        let c = SettingsStore.shared.background.editor
        let lum = 0.299 * Double((c >> 16) & 0xFF) + 0.587 * Double((c >> 8) & 0xFF) + 0.114 * Double(c & 0xFF)
        let theme = lum < 128 ? "dark" : "default"
        let js = "try{localStorage.setItem('uiTheme', JSON.stringify('\(theme)'))}catch(e){}"
        let ucc = fe.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: DevTools.devtoolsShim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    private func makeFrontend() -> WKWebView {
        if let f = frontend { return f }
        let c = WKWebViewConfiguration()
        // The front end loads its polyfill for WebKit (customized built-in elements, <button is="…">, which
        // WebKit doesn't have) only if the user agent says "Safari": a WKWebView doesn't, so every panel built
        // with them stayed empty (Elements, Console, Sources, Network).
        c.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        c.setURLSchemeHandler(DevToolsScheme(), forURLScheme: DevToolsScheme.name)
        let h = WeakHandler()
        h.target = self
        c.userContentController.add(h, name: "idleFrontend")
        let w = WKWebView(frame: .zero, configuration: c)
        w.isInspectable = true
        w.backgroundColor = UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1)
        w.isOpaque = false
        frontend = w
        return w
    }

    // MARK: The agent in the page (chobitsu)

    @MainActor
    func injectAgent(into w: WKWebView) async {
        let id = ObjectIdentifier(w)
        if !withHandler.contains(id) {
            let h = WeakHandler()
            h.target = self
            w.configuration.userContentController.add(h, name: "idleDevtools")
            withHandler.insert(id)
        }
        if agentSource == nil {
            status = "Downloading DevTools…"
            do {
                let d = try await WebAssets.data(DevTools.agentPackage, "dist/chobitsu.js")
                agentSource = String(decoding: d, as: UTF8.self)
                status = nil
            } catch {
                status = nil
                failed = "The DevTools couldn't be downloaded (the first time they need the internet): \(error.localizedDescription)"
                return
            }
        }
        guard let src = agentSource else { return }
        let already = (try? await w.evaluateJavaScript("!!window.__idleDevtoolsReady")) as? Bool ?? false
        if already { return }
        // Many sites (apple.com too) load their scripts with an AMD loader: chobitsu would register itself
        // with their define() instead of window and DevTools would stay empty. define/module/exports are hidden
        // from it, and the agent is kept under a name of ours (the site can't overwrite it by chance).
        let wrapped = "(function(define, module, exports){\n" + src + "\n}).call(window);\n"
            + "window.__idleChobitsu = window.chobitsu; true;"
        let bridge = """
        (function(){
          var c = window.__idleChobitsu;
          if (!c) return 'missing';
          if (window.__idleDevtoolsReady) return 'ok';
          window.__idleDevtoolsReady = true;
          c.setOnMessage(function (m) {
            try { window.webkit.messageHandlers.idleDevtools.postMessage(m); } catch (e) {}
          });
          // The element picker of chobitsu listens only to touch events on a touch screen, but with the
          // trackpad or a mouse of the iPad the page gets only pointer and click events: the picker did nothing.
          // Here the pointer and the click are turned into the touch events chobitsu waits for.
          var pick = { mode: 'none', x: -1, y: -1 };
          window.__idlePicker = pick;
          var raw = c.sendRawMessage;
          c.sendRawMessage = function (m) {
            try {
              var j = JSON.parse(m);
              if (j.method === 'Overlay.setInspectMode') pick.mode = (j.params && j.params.mode) || 'none';
            } catch (e) {}
            return raw.apply(this, arguments);
          };
          function fake(type, e) {
            var ev = new Event(type, { bubbles: true, cancelable: true });
            var t = [{ clientX: e.clientX, clientY: e.clientY }];
            ev.touches = type === 'touchend' ? [] : t;
            ev.changedTouches = t;
            document.documentElement.dispatchEvent(ev);
          }
          function on() { return pick.mode !== 'none'; }
          window.addEventListener('pointermove', function (e) {
            if (!on() || e.pointerType === 'touch') return;
            if (Math.abs(e.clientX - pick.x) + Math.abs(e.clientY - pick.y) < 2) return;
            pick.x = e.clientX; pick.y = e.clientY;
            fake('touchstart', e);
          }, true);
          function block(e) {
            if (on() && e.pointerType !== 'touch') { e.preventDefault(); e.stopImmediatePropagation(); }
          }
          ['pointerdown', 'mousedown', 'pointerup', 'mouseup'].forEach(function (t) {
            window.addEventListener(t, block, true);
          });
          window.addEventListener('click', function (e) {
            if (!on()) return;
            e.preventDefault(); e.stopImmediatePropagation();
            fake('touchstart', e);
            fake('touchend', e);
            pick.x = -1; pick.y = -1;
          }, true);
          document.documentElement.addEventListener('pointerleave', function () {
            if (on()) { try { c.domain('Overlay').hideHighlight(); } catch (e) {} }
          });
          \(DevTools.editableCSS)
          return 'ok';
        })();
        """
        var injectError: String?
        do { _ = try await w.evaluateJavaScript(wrapped) } catch { injectError = DevTools.errorText(error) }
        let ok = (try? await w.evaluateJavaScript(bridge)) as? String
        if ok != "ok" {
            failed = "DevTools couldn't connect to this page" + (injectError.map { ": " + $0 } ?? ".")
                + " Try Reload in the DevTools bar, or reload the page."
        } else if failed?.hasPrefix("DevTools couldn't connect") == true {
            failed = nil
        }
    }

    static func errorText(_ e: Error) -> String {
        let ns = e as NSError
        return (ns.userInfo["WKJavaScriptExceptionMessage"] as? String) ?? ns.localizedDescription
    }

    // MARK: Messages

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String else { return }
        switch message.name {
        case "idleDevtools":
            // from the page: an answer to Claude, or a message for the front end
            if text.hasPrefix("{\"id\":9"), let d = text.data(using: .utf8),
               let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let id = o["id"] as? Int, let k = pending.removeValue(forKey: id) {
                k.resume(returning: text)
                return
            }
            guard openPageID != nil, let fe = frontend else { return }
            fe.evaluateJavaScript("window.__idleDeliver(\(DevTools.jsString(text)))", completionHandler: nil)
        case "idleFrontend":
            if text.hasPrefix("__idleError:") {
                frontendErrors.append(String(text.dropFirst("__idleError:".count)))
                if frontendErrors.count > 40 { frontendErrors.removeFirst(frontendErrors.count - 40) }
                return
            }
            // from the front end: a command for the page
            inspected?.evaluateJavaScript("window.__idleChobitsu && window.__idleChobitsu.sendRawMessage(\(DevTools.jsString(text)))",
                                          completionHandler: nil)
        default:
            break
        }
    }

    static func jsString(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        let a = String(decoding: d, as: UTF8.self)
        return String(a.dropFirst().dropLast())
    }

    // MARK: Claude: a Chrome DevTools Protocol command on the page (tool browser_devtools)

    @MainActor
    func command(_ page: BrowserPage, method: String, params: [String: Any]) async -> String {
        // not CDP: the JavaScript errors of the DevTools front end, to find out why a panel stays empty
        if method == "Idle.frontendErrors" {
            return frontendErrors.isEmpty ? "No errors in the DevTools front end." : frontendErrors.joined(separator: "\n")
        }
        // not CDP: JavaScript in the DevTools panel itself (to find out why something there doesn't work);
        // params.code is the body of an async function: use return
        if method == "Idle.frontendEval" {
            guard openPageID != nil, let fe = frontend else { return "The DevTools panel isn't open (inspect.toggle)." }
            let code = params["code"] as? String ?? params["expression"].map { "return (\($0));" } ?? ""
            let js = """
            const __r = await (async () => { \(code)
            })();
            if (__r === undefined) return 'undefined';
            if (typeof __r === 'string') return __r;
            try { return JSON.stringify(__r); } catch (e) { return String(__r); }
            """
            do {
                let r = try await fe.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
                return (r as? String) ?? String(describing: r ?? "null")
            } catch {
                return "Error: " + DevTools.errorText(error)
            }
        }
        await injectAgent(into: page.webView)
        if inspected == nil || openPageID == nil { inspected = page.webView }
        guard agentSource != nil else { return failed ?? "The DevTools aren't available." }
        nextID += 1
        let id = nextID
        let msg: [String: Any] = ["id": id, "method": method, "params": params]
        guard let d = try? JSONSerialization.data(withJSONObject: msg) else { return "Invalid parameters." }
        let text = String(decoding: d, as: UTF8.self)
        return await withCheckedContinuation { k in
            pending[id] = k
            page.webView.evaluateJavaScript("window.__idleChobitsu && window.__idleChobitsu.sendRawMessage(\(DevTools.jsString(text)))",
                                            completionHandler: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                if let k = self?.pending.removeValue(forKey: id) { k.resume(returning: "{\"error\":\"timeout\"}") }
            }
        }
    }

    // MARK: Offline: after the first opening every file of the front end is downloaded in the background

    private func prefetch() {
        guard !prefetching else { return }
        let files = DevTools.frontendFiles.split(separator: "\n").map(String.init)
        let missing = files.filter { !WebAssets.isCached(DevTools.frontendPackage, "public/front_end/" + $0) }
        guard !missing.isEmpty else { return }
        prefetching = true
        Task.detached(priority: .utility) { [weak self] in
            var done = files.count - missing.count
            for chunk in stride(from: 0, to: missing.count, by: 8).map({ Array(missing[$0..<min($0 + 8, missing.count)]) }) {
                await withTaskGroup(of: Void.self) { g in
                    for f in chunk {
                        g.addTask { _ = try? await WebAssets.data(DevTools.frontendPackage, "public/front_end/" + f) }
                    }
                }
                done += chunk.count
                let d = done, total = files.count
                await MainActor.run { self?.status = d < total ? "Saving DevTools for offline use… \(d) of \(total)" : nil }
            }
            await MainActor.run {
                self?.status = nil
                self?.prefetching = false
            }
        }
    }

    // Styles like in Chrome: chobitsu sends the CSS rules of the page without their text ranges, so DevTools
    // shows them read-only (the color squares open nothing, values can't be changed; only element.style).
    // Here CSS.getMatchedStylesForNode is answered with the rules of the page (CSSOM, with @media/@supports
    // that apply), each with an id of ours, its text and the range of every property; CSS.setStyleTexts on
    // those ids writes the new text into the rule (the page changes at once, like in Chrome).
    static let editableCSS = #"""
    (function (c) {
      var S = window.__idleCss = { rules: [], map: new WeakMap() };
      function send(o) { try { window.webkit.messageHandlers.idleDevtools.postMessage(JSON.stringify(o)); } catch (e) {} }
      // The header of every rule of ours goes with each answer (__idleHeaders): the DevTools shim announces the
      // ones its front end hasn't seen. Sent only once per page, a reloaded front end had no header for them and
      // Styles stopped with "null is not an object (evaluating 'e.sourceURL')" (no color squares, no values).
      function header(i) {
        var r = S.rules[i], sh = r.parentStyleSheet, n = r.style.cssText.length;
        return { styleSheetId: 'idle-css-' + i, frameId: '1', sourceURL: (sh && sh.href) || location.href,
          origin: 'regular', title: '', disabled: false, isInline: !(sh && sh.href), isMutable: true,
          isConstructed: false, startLine: 0, startColumn: 0, endLine: 0, endColumn: n, length: n };
      }
      function idOf(r) {
        var i = S.map.get(r);
        if (i == null) { i = S.rules.length; S.rules.push(r); S.map.set(r, i); }
        return 'idle-css-' + i;
      }
      function headersOf(rules) {
        return rules.map(function (m) { return header(+m.rule.styleSheetId.slice(9)); });
      }
      function splitTop(s, ch) {
        var out = [], d = 0, q = null, cur = '';
        for (var i = 0; i < s.length; i++) {
          var x = s[i];
          if (q) { if (x === q && s[i - 1] !== '\\') q = null; }
          else if (x === '"' || x === "'") q = x;
          else if (x === '(' || x === '[') d++;
          else if (x === ')' || x === ']') d--;
          else if (x === ch && d === 0) { out.push(cur); cur = ''; continue; }
          cur += x;
        }
        if (cur.trim()) out.push(cur);
        return out;
      }
      function styleOf(id, text) {
        var props = [], pos = 0;
        splitTop(text, ';').forEach(function (part) {
          var start = pos; pos += part.length + 1;
          var t = part.trim(); if (!t) return;
          var lead = part.length - part.replace(/^\s+/, '').length, k = t.indexOf(':');
          if (k < 0) return;
          var name = t.slice(0, k).trim(), val = t.slice(k + 1).trim(), imp = false;
          if (/!important$/i.test(val)) { imp = true; val = val.replace(/\s*!important$/i, ''); }
          var s0 = start + lead, e0 = Math.min(start + part.length + 1, text.length);
          props.push({ name: name, value: val, important: imp, implicit: false, disabled: false,
                       text: text.slice(s0, e0), range: { startLine: 0, startColumn: s0, endLine: 0, endColumn: e0 } });
        });
        return { styleSheetId: id, cssProperties: props, shorthandEntries: [], cssText: text,
                 range: { startLine: 0, startColumn: 0, endLine: 0, endColumn: text.length } };
      }
      function walk(list, el, out) {
        for (var i = 0; i < list.length; i++) {
          var r = list[i];
          try {
            if (r instanceof CSSStyleRule) { if (el.matches(r.selectorText)) out.push(r); }
            else if (r.cssRules) {
              if (r instanceof CSSMediaRule && !matchMedia(r.media.mediaText).matches) continue;
              if (window.CSSSupportsRule && r instanceof CSSSupportsRule && !CSS.supports(r.conditionText)) continue;
              walk(r.cssRules, el, out);
            }
          } catch (e) {}
        }
      }
      function matched(el) {
        var out = [];
        for (var i = 0; i < document.styleSheets.length; i++) {
          var rl; try { rl = document.styleSheets[i].cssRules; } catch (e) { continue; }   // other sites' sheets
          if (rl) walk(rl, el, out);
        }
        return out.map(function (r) {
          var id = idOf(r), sels = splitTop(r.selectorText, ',').map(function (s) { return s.trim(); }), m = [];
          sels.forEach(function (s, k) { try { if (el.matches(s)) m.push(k); } catch (e) {} });
          return { matchingSelectors: m, rule: { styleSheetId: id, origin: 'regular',
            selectorList: { selectors: sels.map(function (t) { return { text: t }; }), text: r.selectorText },
            style: styleOf(id, r.style.cssText) } };
        });
      }
      function element(nodeId) {
        return Promise.resolve(c.domain('DOM').resolveNode({ nodeId: nodeId })).then(function (o) {
          return Promise.resolve(c.domain('Runtime').callFunctionOn({ objectId: o.object.objectId,
            functionDeclaration: 'function(){window.__idleCssEl=this}' }));
        }).then(function () { var el = window.__idleCssEl; window.__idleCssEl = null; return el; });
      }
      var raw = c.sendRawMessage;
      c.sendRawMessage = function (m) {
        var j; try { j = JSON.parse(m); } catch (e) { return raw.apply(this, arguments); }
        if (j.method === 'CSS.getMatchedStylesForNode') {
          element(j.params.nodeId).then(function (el) {
            if (!el || el.nodeType !== 1) throw new Error('not an element');
            return Promise.resolve(c.domain('CSS').getInlineStylesForNode({ nodeId: j.params.nodeId })).then(function (inl) {
              var rules = matched(el);
              send({ id: j.id, result: Object.assign({ matchedCSSRules: rules, __idleHeaders: headersOf(rules) }, inl || {}) });
            });
          }).catch(function () { raw.call(c, m); });
          return;
        }
        if (j.method === 'CSS.setStyleSheetText' && /^idle-css-/.test(j.params.styleSheetId || '')) {
          try { S.rules[+j.params.styleSheetId.slice(9)].style.cssText = j.params.text || ''; send({ id: j.id, result: {} }); }
          catch (x) { send({ id: j.id, error: { code: -32000, message: String(x) } }); }
          return;
        }
        if (j.method === 'CSS.setStyleTexts' && (j.params.edits || []).some(function (e) { return /^idle-css-/.test(e.styleSheetId); })) {
          try {
            var styles = j.params.edits.map(function (e) {
              if (!/^idle-css-/.test(e.styleSheetId)) return c.domain('CSS').setStyleTexts({ edits: [e] }).styles[0];
              var r = S.rules[+e.styleSheetId.slice(9)], t = r.style.cssText;
              r.style.cssText = t.slice(0, e.range.startColumn) + e.text + t.slice(e.range.endColumn);
              return styleOf(e.styleSheetId, r.style.cssText);
            });
            send({ id: j.id, result: { styles: styles } });
          } catch (x) { send({ id: j.id, error: { code: -32000, message: String(x) } }); }
          return;
        }
        return raw.apply(this, arguments);
      };
    })(c);
    """#

    // DevTools ask for "ws://idle": this socket is a bridge to the app
    static let devtoolsShim = """
    (function () {
      // the front end checks /safari/ in the user agent to load its WebKit polyfills (see makeFrontend)
      try {
        var ua = navigator.userAgent;
        if (!/safari/i.test(ua)) {
          Object.defineProperty(Navigator.prototype, 'userAgent', { get: function () { return ua + ' Safari/604.1'; } });
        }
      } catch (e) {}
      // Safari has no requestIdleCallback: the Elements panel of the Chrome front end needs it to ask for the
      // page's DOM (without it Elements, Styles and the picker stayed empty on the iPad)
      if (!window.requestIdleCallback) {
        window.requestIdleCallback = function (cb, opts) {
          var start = Date.now();
          return setTimeout(function () {
            cb({ didTimeout: false, timeRemaining: function () { return Math.max(0, 50 - (Date.now() - start)); } });
          }, 1);
        };
        window.cancelIdleCallback = function (id) { clearTimeout(id); };
      }
      // errors of the front end go to the app (Claude reads them with browser_devtools Idle.frontendErrors)
      function report(text) {
        try { window.webkit.messageHandlers.idleFrontend.postMessage('__idleError:' + String(text).slice(0, 600)); } catch (e) {}
      }
      window.addEventListener('error', function (e) {
        report((e.message || 'error') + ' @ ' + (e.filename || '') + ':' + (e.lineno || 0));
      });
      window.addEventListener('unhandledrejection', function (e) {
        var r = e.reason; report('unhandled rejection: ' + (r && (r.stack || r.message) || r));
      });
      function IdleSocket(url) {
        var self = this;
        this.url = url; this.readyState = 0;
        this.onopen = null; this.onmessage = null; this.onerror = null; this.onclose = null;
        window.__idleSocket = this;
        setTimeout(function () { self.readyState = 1; if (self.onopen) self.onopen({ type: 'open' }); }, 0);
      }
      IdleSocket.prototype.send = function (m) { window.webkit.messageHandlers.idleFrontend.postMessage(String(m)); };
      IdleSocket.prototype.close = function () { this.readyState = 3; };
      IdleSocket.prototype.addEventListener = function () {};
      IdleSocket.prototype.removeEventListener = function () {};
      IdleSocket.CONNECTING = 0; IdleSocket.OPEN = 1; IdleSocket.CLOSING = 2; IdleSocket.CLOSED = 3;
      window.WebSocket = IdleSocket;
      // Every style sheet named in an answer must have been announced (CSS.styleSheetAdded) to this front end,
      // or Styles stops with "null is not an object (evaluating 'e.sourceURL')": the rules of ours come with
      // their headers (__idleHeaders), chobitsu's inline styles get one made here.
      var seenSheets = {}, frameId = '1';
      function raw(m) { var s = window.__idleSocket; if (s && s.onmessage) s.onmessage({ data: m }); }
      window.__idleDeliver = function (m) {
        if (m.indexOf('styleSheetId') < 0 && m.indexOf('frameTree') < 0) return raw(m);
        var j; try { j = JSON.parse(m); } catch (e) { return raw(m); }
        if (j.method === 'CSS.styleSheetAdded') {
          seenSheets[j.params.header.styleSheetId] = true;
          if (j.params.header.frameId) frameId = j.params.header.frameId;
          return raw(m);
        }
        if (j.result && j.result.frameTree && j.result.frameTree.frame) frameId = j.result.frameTree.frame.id;
        if (j.id && j.result) {
          var given = {}, ids = {};
          (j.result.__idleHeaders || []).forEach(function (h) { given[h.styleSheetId] = h; });
          delete j.result.__idleHeaders;
          JSON.stringify(j.result, function (k, v) { if (k === 'styleSheetId' && typeof v === 'string') ids[v] = true; return v; });
          Object.keys(ids).forEach(function (id) {
            if (seenSheets[id]) return;
            seenSheets[id] = true;
            var h = given[id] || { styleSheetId: id, frameId: frameId, sourceURL: '', origin: 'regular', title: '',
              disabled: false, isInline: true, isMutable: true, isConstructed: false, startLine: 0, startColumn: 0,
              endLine: 0, endColumn: 0, length: 0, hasSourceURL: false, loadingFailed: false };
            raw(JSON.stringify({ method: 'CSS.styleSheetAdded', params: { header: h } }));
          });
          return raw(JSON.stringify(j));
        }
        return raw(m);
      };
      // console.error of the front end too (the errors of the panels' promises end up there)
      var cerr = console.error;
      console.error = function () {
        try { report('console.error: ' + Array.prototype.map.call(arguments, function (a) {
          return a && a.stack ? a.message + ' | ' + a.stack : String(a); }).join(' ')); } catch (e) {}
        return cerr.apply(console, arguments);
      };
      // Styles missing from the front end of chii, put in the page and in every shadow root:
      // - .no-pointer-events: the cover of popovers (color picker, menus) must let taps through, or a tap
      //   outside lands on the cover itself, the popover takes it for its own and never closes (and Elements
      //   seemed not to scroll);
      // - buttons that can't work on the iPad: the screencast/device button and the rendering emulations.
      var fixCSS = '.no-pointer-events{pointer-events:none !important}' +
        'button[aria-label="Toggle screencast"],button[aria-label="Toggle device toolbar"],' +
        'button[aria-label="Toggle common rendering emulations"]{display:none !important}';
      function addFix(root) {
        try { var st = document.createElement('style'); st.setAttribute('data-idle-fix', ''); st.textContent = fixCSS; root.appendChild(st); } catch (e) {}
      }
      var attach = Element.prototype.attachShadow;
      Element.prototype.attachShadow = function (o) {
        var r = attach.call(this, o);
        setTimeout(function () { addFix(r); }, 0);
        return r;
      };
      function keepDocFix() {
        var h = document.head || document.documentElement;
        if (h && !document.querySelector('style[data-idle-fix]')) addFix(h);
      }
      document.addEventListener('DOMContentLoaded', keepDocFix);
      setInterval(keepDocFix, 1500);
    })();
    \(DevTools.frontendPointerFix)
    """

    // On the iPad (finger or trackpad) the DevTools panel doesn't always get the mouse events it waits for:
    // - a drag (the color picker, the sash between Styles and the tree) waits for a mouseup that may never
    //   come, and its invisible cover stays over everything: the panel looked stuck after changing a color;
    // - popovers (color picker, menus) close on a mousedown outside them, which a tap may not send.
    // Here a pointerup without its mouseup sends the mouseup, and a pointerdown outside an open popover
    // sends the mousedown that closes it.
    static let frontendPointerFix = #"""
    (function () {
      var lastUp = 0, lastDown = 0;
      document.addEventListener('mouseup', function (e) { if (e.isTrusted) lastUp = Date.now(); }, true);
      document.addEventListener('mousedown', function (e) { if (e.isTrusted) lastDown = Date.now(); }, true);
      function mouse(type, e, target) {
        var ev = new MouseEvent(type, { bubbles: true, cancelable: true, composed: true, view: window,
          clientX: e.clientX, clientY: e.clientY, screenX: e.screenX, screenY: e.screenY, button: 0, buttons: type === 'mouseup' ? 0 : 1 });
        (target || document).dispatchEvent(ev);
      }
      function inPane(e) {
        return e.composedPath().some(function (n) { return n.hasAttribute && n.hasAttribute('data-devtools-glass-pane'); });
      }
      document.addEventListener('pointerup', function (e) {
        if (!e.isTrusted) return;
        var t = Date.now();
        setTimeout(function () { if (lastUp < t) mouse('mouseup', e, document.elementFromPoint(e.clientX, e.clientY)); }, 40);
      }, true);
      document.addEventListener('pointercancel', function (e) { mouse('mouseup', e); }, true);
      document.addEventListener('pointerdown', function (e) {
        if (!e.isTrusted || !document.querySelector('[data-devtools-glass-pane]') || inPane(e)) return;
        var t = Date.now();
        setTimeout(function () { if (lastDown < t && document.querySelector('[data-devtools-glass-pane]')) mouse('mousedown', e, document.elementFromPoint(e.clientX, e.clientY)); }, 40);
      }, true);
    })();
    """#

    // the files of the front end kept for offline use (the Lighthouse and test parts are left out)
    static let frontendFiles = """
Images/3d-center.svg
Images/3d-pan.svg
Images/3d-rotate.svg
Images/Images.js
Images/accelerometer-back.svg
Images/accelerometer-bottom.png
Images/accelerometer-front.svg
Images/accelerometer-left.png
Images/accelerometer-right.png
Images/accelerometer-top.png
Images/align-content-center.svg
Images/align-content-end.svg
Images/align-content-space-around.svg
Images/align-content-space-between.svg
Images/align-content-space-evenly.svg
Images/align-content-start.svg
Images/align-content-stretch.svg
Images/align-items-baseline.svg
Images/align-items-center.svg
Images/align-items-end.svg
Images/align-items-start.svg
Images/align-items-stretch.svg
Images/align-self-center.svg
Images/align-self-end.svg
Images/align-self-start.svg
Images/align-self-stretch.svg
Images/arrow-back.svg
Images/arrow-down.svg
Images/arrow-drop-down-dark.svg
Images/arrow-drop-down-light.svg
Images/arrow-forward.svg
Images/arrow-up-down-circle.svg
Images/arrow-up-down.svg
Images/arrow-up.svg
Images/bell.svg
Images/bezier-curve-filled.svg
Images/bin.svg
Images/bottom-panel-close.svg
Images/bottom-panel-open.svg
Images/brackets.svg
Images/breakpoint-circle.svg
Images/breakpoint-crossed-filled.svg
Images/breakpoint-crossed.svg
Images/brush-filled.svg
Images/brush.svg
Images/bug.svg
Images/bundle.svg
Images/check-circle.svg
Images/check-double.svg
Images/checker.svg
Images/checkmark.svg
Images/chevron-double-right.svg
Images/chevron-down.svg
Images/chevron-left-dot.svg
Images/chevron-left.svg
Images/chevron-right.svg
Images/chevron-up.svg
Images/chromeLeft.avif
Images/chromeMiddle.avif
Images/chromeRight.avif
Images/clear-list.svg
Images/clear.svg
Images/cloud.svg
Images/code-circle.svg
Images/code.svg
Images/colon.svg
Images/color-picker-filled.svg
Images/color-picker.svg
Images/console-conditional-breakpoint.svg
Images/console-logpoint.svg
Images/cookie.svg
Images/copy.svg
Images/credit-card.svg
Images/cross-circle-filled.svg
Images/cross-circle.svg
Images/cross.svg
Images/cssoverview_icons_2x.avif
Images/custom-typography.svg
Images/database.svg
Images/deployed.svg
Images/device-fold.svg
Images/devices.svg
Images/dock-bottom.svg
Images/dock-left.svg
Images/dock-right.svg
Images/dock-window.svg
Images/document.svg
Images/dog-paw.svg
Images/dots-horizontal.svg
Images/dots-vertical.svg
Images/download.svg
Images/edit.svg
Images/empty.svg
Images/errorWave.svg
Images/exclamation.svg
Images/experiment-check.svg
Images/experiment.svg
Images/extension.svg
Images/eye.svg
Images/file-document.svg
Images/file-fetch-xhr.svg
Images/file-font.svg
Images/file-generic.svg
Images/file-image.svg
Images/file-json.svg
Images/file-manifest.svg
Images/file-media.svg
Images/file-script.svg
Images/file-snippet.svg
Images/file-stylesheet.svg
Images/file-wasm.svg
Images/file-websocket.svg
Images/filter-clear.svg
Images/filter-filled.svg
Images/filter.svg
Images/flex-direction.svg
Images/flex-no-wrap.svg
Images/flex-wrap.svg
Images/flow.svg
Images/fold-more.svg
Images/folder.svg
Images/frame-crossed.svg
Images/frame-icon.svg
Images/frame.svg
Images/gear-filled.svg
Images/gear.svg
Images/gears.svg
Images/goto-filled.svg
Images/heap-snapshot.svg
Images/heap-snapshots.svg
Images/help.svg
Images/iframe-crossed.svg
Images/iframe.svg
Images/import.svg
Images/info-filled.svg
Images/info.svg
Images/issue-cross-filled.svg
Images/issue-exclamation-filled.svg
Images/issue-questionmark-filled.svg
Images/issue-text-filled.svg
Images/justify-content-center.svg
Images/justify-content-end.svg
Images/justify-content-space-around.svg
Images/justify-content-space-between.svg
Images/justify-content-space-evenly.svg
Images/justify-content-start.svg
Images/justify-items-center.svg
Images/justify-items-end.svg
Images/justify-items-start.svg
Images/justify-items-stretch.svg
Images/keyboard-pen.svg
Images/large-arrow-right-filled.svg
Images/layers-filled.svg
Images/layers.svg
Images/left-panel-close.svg
Images/left-panel-open.svg
Images/list.svg
Images/match-whole-word.svg
Images/memory.svg
Images/minus.svg
Images/mop.svg
Images/mouse.svg
Images/navigationControls.png
Images/navigationControls_2x.png
Images/network-settings.svg
Images/nodeIcon.avif
Images/open-externally.svg
Images/pause.svg
Images/performance.svg
Images/person.svg
Images/play.svg
Images/plus.svg
Images/popoverArrows.png
Images/popup.svg
Images/preview_feature_video_thumbnail.svg
Images/profile.svg
Images/record-start.svg
Images/record-stop.svg
Images/redo.svg
Images/refresh.svg
Images/replace.svg
Images/replay.svg
Images/resizeDiagonal.svg
Images/resizeHorizontal.svg
Images/resizeVertical.svg
Images/resume.svg
Images/review.svg
Images/right-panel-close.svg
Images/right-panel-open.svg
Images/screen-rotation.svg
Images/search.svg
Images/securityIcons.svg
Images/select-element.svg
Images/send.svg
Images/shadow.svg
Images/small-status-dot.svg
Images/snippet.svg
Images/spark-info.svg
Images/spark.svg
Images/star.svg
Images/step-into.svg
Images/step-out.svg
Images/step-over.svg
Images/step.svg
Images/stop.svg
Images/symbol.svg
Images/sync.svg
Images/table.svg
Images/thumb-down.svg
Images/thumb-up.svg
Images/toolbarResizerVertical.png
Images/top-panel-close.svg
Images/top-panel-open.svg
Images/touch-app.svg
Images/touchCursor.png
Images/touchCursor_2x.png
Images/triangle-bottom-right.svg
Images/triangle-down.svg
Images/triangle-left.svg
Images/triangle-right.svg
Images/triangle-up.svg
Images/undo.svg
Images/warning-filled.svg
Images/warning.svg
Images/watch.svg
Images/whatsnew.avif
Images/width.svg
Images/zoom-in.svg
chii_app.html
core/common/common.js
core/dom_extension/dom_extension.js
core/host/host.js
core/i18n/i18n.js
core/i18n/locales/en-US.json
core/i18n/locales/zh.json
core/platform/platform.js
core/protocol_client/protocol_client.js
core/root/root.js
core/sdk/sdk-meta.js
core/sdk/sdk.js
device_mode_emulation_frame.html
devtools_app.html
devtools_compatibility.js
emulated_devices/optimized/MotoG4-landscape.avif
emulated_devices/optimized/MotoG4-portrait.avif
emulated_devices/optimized/Nexus5X-landscape.avif
emulated_devices/optimized/Nexus5X-portrait.avif
emulated_devices/optimized/Nexus6P-landscape.avif
emulated_devices/optimized/Nexus6P-portrait.avif
emulated_devices/optimized/google-nest-hub-horizontal.avif
emulated_devices/optimized/google-nest-hub-max-horizontal.avif
emulated_devices/optimized/google-nexus-5-horizontal-default-1x.avif
emulated_devices/optimized/google-nexus-5-horizontal-default-2x.avif
emulated_devices/optimized/google-nexus-5-horizontal-keyboard-1x.avif
emulated_devices/optimized/google-nexus-5-horizontal-keyboard-2x.avif
emulated_devices/optimized/google-nexus-5-horizontal-navigation-1x.avif
emulated_devices/optimized/google-nexus-5-horizontal-navigation-2x.avif
emulated_devices/optimized/google-nexus-5-vertical-default-1x.avif
emulated_devices/optimized/google-nexus-5-vertical-default-2x.avif
emulated_devices/optimized/google-nexus-5-vertical-keyboard-1x.avif
emulated_devices/optimized/google-nexus-5-vertical-keyboard-2x.avif
emulated_devices/optimized/google-nexus-5-vertical-navigation-1x.avif
emulated_devices/optimized/google-nexus-5-vertical-navigation-2x.avif
emulated_devices/optimized/google-nexus-5x-horizontal-default-1x.avif
emulated_devices/optimized/google-nexus-5x-horizontal-default-2x.avif
emulated_devices/optimized/google-nexus-5x-horizontal-keyboard-1x.avif
emulated_devices/optimized/google-nexus-5x-horizontal-keyboard-2x.avif
emulated_devices/optimized/google-nexus-5x-horizontal-navigation-1x.avif
emulated_devices/optimized/google-nexus-5x-horizontal-navigation-2x.avif
emulated_devices/optimized/google-nexus-5x-vertical-default-1x.avif
emulated_devices/optimized/google-nexus-5x-vertical-default-2x.avif
emulated_devices/optimized/google-nexus-5x-vertical-keyboard-1x.avif
emulated_devices/optimized/google-nexus-5x-vertical-keyboard-2x.avif
emulated_devices/optimized/google-nexus-5x-vertical-navigation-1x.avif
emulated_devices/optimized/google-nexus-5x-vertical-navigation-2x.avif
emulated_devices/optimized/iPad-landscape.avif
emulated_devices/optimized/iPad-portrait.avif
emulated_devices/optimized/iPhone5-landscape.avif
emulated_devices/optimized/iPhone5-portrait.avif
emulated_devices/optimized/iPhone6-landscape.avif
emulated_devices/optimized/iPhone6-portrait.avif
emulated_devices/optimized/iPhone6Plus-landscape.avif
emulated_devices/optimized/iPhone6Plus-portrait.avif
entrypoints/chii_app/chii_app.js
entrypoints/device_mode_emulation_frame/device_mode_emulation_frame.js
entrypoints/devtools_app/devtools_app.js
entrypoints/formatter_worker/FormatterActions.js
entrypoints/formatter_worker/formatter_worker-entrypoint.js
entrypoints/formatter_worker/formatter_worker.js
entrypoints/inspector/inspector.js
entrypoints/inspector_main/inspector_main-meta.js
entrypoints/inspector_main/inspector_main.js
entrypoints/main/main-meta.js
entrypoints/main/main.js
entrypoints/shell/shell.js
entrypoints/wasmparser_worker/wasmparser_worker-entrypoint.js
entrypoints/wasmparser_worker/wasmparser_worker.js
inspector.html
models/autofill_manager/autofill_manager.js
models/bindings/bindings.js
models/breakpoints/breakpoints.js
models/cpu_profile/cpu_profile.js
models/emulation/emulation.js
models/extensions/extensions.js
models/formatter/formatter.js
models/har/har.js
models/heap_snapshot_model/heap_snapshot_model.js
models/issues_manager/descriptions/CoepCoopSandboxedIframeCannotNavigateToCoopPage.md
models/issues_manager/descriptions/CoepCorpNotSameOrigin.md
models/issues_manager/descriptions/CoepCorpNotSameOriginAfterDefaultedToSameOriginByCoep.md
models/issues_manager/descriptions/CoepCorpNotSameSite.md
models/issues_manager/descriptions/CoepFrameResourceNeedsCoepHeader.md
models/issues_manager/descriptions/CompatibilityModeQuirks.md
models/issues_manager/descriptions/CookieAttributeValueExceedsMaxSize.md
models/issues_manager/descriptions/LowTextContrast.md
models/issues_manager/descriptions/SameSiteExcludeContextDowngradeRead.md
models/issues_manager/descriptions/SameSiteExcludeContextDowngradeSet.md
models/issues_manager/descriptions/SameSiteExcludeNavigationContextDowngrade.md
models/issues_manager/descriptions/SameSiteInvalidSameParty.md
models/issues_manager/descriptions/SameSiteNoneInsecureErrorRead.md
models/issues_manager/descriptions/SameSiteNoneInsecureErrorSet.md
models/issues_manager/descriptions/SameSiteNoneInsecureWarnRead.md
models/issues_manager/descriptions/SameSiteNoneInsecureWarnSet.md
models/issues_manager/descriptions/SameSiteUnspecifiedLaxAllowUnsafeRead.md
models/issues_manager/descriptions/SameSiteUnspecifiedLaxAllowUnsafeSet.md
models/issues_manager/descriptions/SameSiteWarnCrossDowngradeRead.md
models/issues_manager/descriptions/SameSiteWarnCrossDowngradeSet.md
models/issues_manager/descriptions/SameSiteWarnStrictLaxDowngradeStrict.md
models/issues_manager/descriptions/arInsecureContext.md
models/issues_manager/descriptions/arInvalidRegisterOsSourceHeader.md
models/issues_manager/descriptions/arInvalidRegisterOsTriggerHeader.md
models/issues_manager/descriptions/arInvalidRegisterSourceHeader.md
models/issues_manager/descriptions/arInvalidRegisterTriggerHeader.md
models/issues_manager/descriptions/arOsSourceIgnored.md
models/issues_manager/descriptions/arOsTriggerIgnored.md
models/issues_manager/descriptions/arPermissionPolicyDisabled.md
models/issues_manager/descriptions/arSourceAndTriggerHeaders.md
models/issues_manager/descriptions/arSourceIgnored.md
models/issues_manager/descriptions/arTriggerIgnored.md
models/issues_manager/descriptions/arUntrustworthyReportingOrigin.md
models/issues_manager/descriptions/arWebAndOsHeaders.md
models/issues_manager/descriptions/bounceTrackingMitigations.md
models/issues_manager/descriptions/clientHintMetaTagAllowListInvalidOrigin.md
models/issues_manager/descriptions/clientHintMetaTagModifiedHTML.md
models/issues_manager/descriptions/cookieCrossSiteRedirectDowngrade.md
models/issues_manager/descriptions/cookieExcludeBlockedWithinRelatedWebsiteSet.md
models/issues_manager/descriptions/cookieExcludeDomainNonAscii.md
models/issues_manager/descriptions/cookieExcludeThirdPartyPhaseoutRead.md
models/issues_manager/descriptions/cookieExcludeThirdPartyPhaseoutSet.md
models/issues_manager/descriptions/cookieWarnDomainNonAscii.md
models/issues_manager/descriptions/cookieWarnMetadataGrantRead.md
models/issues_manager/descriptions/cookieWarnMetadataGrantSet.md
models/issues_manager/descriptions/cookieWarnThirdPartyPhaseoutRead.md
models/issues_manager/descriptions/cookieWarnThirdPartyPhaseoutSet.md
models/issues_manager/descriptions/corsAllowCredentialsRequired.md
models/issues_manager/descriptions/corsDisabledScheme.md
models/issues_manager/descriptions/corsDisallowedByMode.md
models/issues_manager/descriptions/corsHeaderDisallowedByPreflightResponse.md
models/issues_manager/descriptions/corsInsecurePrivateNetwork.md
models/issues_manager/descriptions/corsInvalidHeaderValues.md
models/issues_manager/descriptions/corsMethodDisallowedByPreflightResponse.md
models/issues_manager/descriptions/corsNoCorsRedirectModeNotFollow.md
models/issues_manager/descriptions/corsOriginMismatch.md
models/issues_manager/descriptions/corsPreflightAllowPrivateNetworkError.md
models/issues_manager/descriptions/corsPreflightResponseInvalid.md
models/issues_manager/descriptions/corsPrivateNetworkPermissionDenied.md
models/issues_manager/descriptions/corsRedirectContainsCredentials.md
models/issues_manager/descriptions/corsWildcardOriginNotAllowed.md
models/issues_manager/descriptions/cspEvalViolation.md
models/issues_manager/descriptions/cspInlineViolation.md
models/issues_manager/descriptions/cspTrustedTypesPolicyViolation.md
models/issues_manager/descriptions/cspTrustedTypesSinkViolation.md
models/issues_manager/descriptions/cspURLViolation.md
models/issues_manager/descriptions/deprecation.md
models/issues_manager/descriptions/federatedAuthRequestAccountsHttpNotFound.md
models/issues_manager/descriptions/federatedAuthRequestAccountsInvalidResponse.md
models/issues_manager/descriptions/federatedAuthRequestAccountsNoResponse.md
models/issues_manager/descriptions/federatedAuthRequestApprovalDeclined.md
models/issues_manager/descriptions/federatedAuthRequestCanceled.md
models/issues_manager/descriptions/federatedAuthRequestClientMetadataHttpNotFound.md
models/issues_manager/descriptions/federatedAuthRequestClientMetadataInvalidResponse.md
models/issues_manager/descriptions/federatedAuthRequestClientMetadataNoResponse.md
models/issues_manager/descriptions/federatedAuthRequestErrorFetchingSignin.md
models/issues_manager/descriptions/federatedAuthRequestErrorIdToken.md
models/issues_manager/descriptions/federatedAuthRequestIdTokenHttpNotFound.md
models/issues_manager/descriptions/federatedAuthRequestIdTokenInvalidRequest.md
models/issues_manager/descriptions/federatedAuthRequestIdTokenInvalidResponse.md
models/issues_manager/descriptions/federatedAuthRequestIdTokenNoResponse.md
models/issues_manager/descriptions/federatedAuthRequestInvalidSigninResponse.md
models/issues_manager/descriptions/federatedAuthRequestManifestHttpNotFound.md
models/issues_manager/descriptions/federatedAuthRequestManifestInvalidResponse.md
models/issues_manager/descriptions/federatedAuthRequestManifestNoResponse.md
models/issues_manager/descriptions/federatedAuthRequestTooManyRequests.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestInvalidAccountsResponse.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestInvalidConfigOrWellKnown.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestNoAccountSharingPermission.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestNoApiPermission.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestNoReturningUserFromFetchedAccounts.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestNotIframe.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestNotPotentiallyTrustworthy.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestNotSameOrigin.md
models/issues_manager/descriptions/federatedAuthUserInfoRequestNotSignedInWithIdp.md
models/issues_manager/descriptions/genericCrossOriginPortalPostMessageError.md
models/issues_manager/descriptions/genericFormAriaLabelledByToNonExistingId.md
models/issues_manager/descriptions/genericFormAutocompleteAttributeEmptyError.md
models/issues_manager/descriptions/genericFormDuplicateIdForInputError.md
models/issues_manager/descriptions/genericFormEmptyIdAndNameAttributesForInputError.md
models/issues_manager/descriptions/genericFormInputAssignedAutocompleteValueToIdOrNameAttributeError.md
models/issues_manager/descriptions/genericFormInputHasWrongButWellIntendedAutocompleteValueError.md
models/issues_manager/descriptions/genericFormInputWithNoLabelError.md
models/issues_manager/descriptions/genericFormLabelForMatchesNonExistingIdError.md
models/issues_manager/descriptions/genericFormLabelForNameError.md
models/issues_manager/descriptions/genericFormLabelHasNeitherForNorNestedInput.md
models/issues_manager/descriptions/genericResponseWasBlockedByORB.md
models/issues_manager/descriptions/heavyAd.md
models/issues_manager/descriptions/mixedContent.md
models/issues_manager/descriptions/propertyRuleInvalidNameIssue.md
models/issues_manager/descriptions/propertyRuleIssue.md
models/issues_manager/descriptions/sharedArrayBuffer.md
models/issues_manager/descriptions/stylesheetLateImport.md
models/issues_manager/descriptions/stylesheetRequestFailed.md
models/issues_manager/issues_manager.js
models/javascript_metadata/javascript_metadata.js
models/logs/logs-meta.js
models/logs/logs.js
models/persistence/persistence-meta.js
models/persistence/persistence.js
models/source_map_scopes/source_map_scopes.js
models/text_utils/text_utils.js
models/timeline_model/timeline_model.js
models/trace/extras/extras.js
models/trace/handlers/handlers.js
models/trace/helpers/helpers.js
models/trace/root-causes/root-causes.js
models/trace/trace.js
models/trace/types/types.js
models/workspace/workspace.js
models/workspace_diff/workspace_diff.js
panels/accessibility/accessibility-meta.js
panels/accessibility/accessibility.js
panels/animation/animation-meta.js
panels/animation/animation.js
panels/application/application-meta.js
panels/application/application.js
panels/application/components/components.js
panels/application/preloading/components/components.js
panels/application/preloading/helper/helper.js
panels/autofill/autofill-meta.js
panels/autofill/autofill.js
panels/browser_debugger/browser_debugger-meta.js
panels/browser_debugger/browser_debugger.js
panels/changes/changes-meta.js
panels/changes/changes.js
panels/console/console-meta.js
panels/console/console.js
panels/console_counters/console_counters-meta.js
panels/console_counters/console_counters.js
panels/coverage/coverage-meta.js
panels/coverage/coverage.js
panels/css_overview/components/components.js
panels/css_overview/css_overview-meta.js
panels/css_overview/css_overview.js
panels/developer_resources/developer_resources-meta.js
panels/developer_resources/developer_resources.js
panels/elements/components/components.js
panels/elements/elements-meta.js
panels/elements/elements.js
panels/emulation/components/components.js
panels/emulation/emulation-meta.js
panels/emulation/emulation.js
panels/event_listeners/event_listeners.js
panels/explain/explain-meta.js
panels/explain/explain.js
panels/issues/components/components.js
panels/issues/issues-meta.js
panels/issues/issues.js
panels/js_profiler/js_profiler-meta.js
panels/js_profiler/js_profiler.js
panels/layer_viewer/layer_viewer-meta.js
panels/layer_viewer/layer_viewer.js
panels/layers/layers-meta.js
panels/layers/layers.js
panels/linear_memory_inspector/components/components.js
panels/linear_memory_inspector/linear_memory_inspector-meta.js
panels/linear_memory_inspector/linear_memory_inspector.js
panels/media/media-meta.js
panels/media/media.js
panels/mobile_throttling/mobile_throttling-meta.js
panels/mobile_throttling/mobile_throttling.js
panels/network/components/components.js
panels/network/forward/forward.js
panels/network/network-meta.js
panels/network/network.js
panels/performance_monitor/performance_monitor-meta.js
panels/performance_monitor/performance_monitor.js
panels/profiler/profiler-meta.js
panels/profiler/profiler.js
panels/protocol_monitor/components/components.js
panels/protocol_monitor/protocol_monitor-meta.js
panels/protocol_monitor/protocol_monitor.js
panels/recorder/components/components.js
panels/recorder/controllers/controllers.js
panels/recorder/converters/converters.js
panels/recorder/extensions/extensions.js
panels/recorder/injected/injected.generated.js
panels/recorder/injected/injected.js
panels/recorder/models/models.js
panels/recorder/recorder-actions/recorder-actions.js
panels/recorder/recorder-meta.js
panels/recorder/recorder.js
panels/recorder/util/util.js
panels/screencast/screencast-meta.js
panels/screencast/screencast.js
panels/search/search.js
panels/security/security-meta.js
panels/security/security.js
panels/sensors/sensors-meta.js
panels/sensors/sensors.js
panels/settings/components/components.js
panels/settings/emulation/components/components.js
panels/settings/emulation/emulation-meta.js
panels/settings/emulation/emulation.js
panels/settings/emulation/utils/utils.js
panels/settings/settings-meta.js
panels/settings/settings.js
panels/snippets/snippets.js
panels/sources/components/components.js
panels/sources/sources-meta.js
panels/sources/sources.js
panels/timeline/components/components.js
panels/timeline/timeline-meta.js
panels/timeline/timeline.js
panels/utils/utils.js
panels/web_audio/graph_visualizer/graph_visualizer.js
panels/web_audio/web_audio-meta.js
panels/web_audio/web_audio.js
panels/webauthn/webauthn-meta.js
panels/webauthn/webauthn.js
services/puppeteer/puppeteer.js
services/trace_bounds/trace_bounds.js
services/tracing/tracing.js
services/window_bounds/window_bounds.js
third_party/acorn/acorn.js
third_party/chromium/client-variations/client-variations.js
third_party/codemirror.next/chunk/angular.js
third_party/codemirror.next/chunk/codemirror.js
third_party/codemirror.next/chunk/cpp.js
third_party/codemirror.next/chunk/java.js
third_party/codemirror.next/chunk/legacy.js
third_party/codemirror.next/chunk/less.js
third_party/codemirror.next/chunk/markdown.js
third_party/codemirror.next/chunk/php.js
third_party/codemirror.next/chunk/python.js
third_party/codemirror.next/chunk/sass.js
third_party/codemirror.next/chunk/svelte.js
third_party/codemirror.next/chunk/vue.js
third_party/codemirror.next/chunk/wast.js
third_party/codemirror.next/chunk/xml.js
third_party/codemirror.next/codemirror.next.js
third_party/csp_evaluator/csp_evaluator.js
third_party/diff/diff.js
third_party/i18n/i18n.js
third_party/intl-messageformat/intl-messageformat.js
third_party/lit/lit.js
third_party/marked/marked.js
third_party/polyfill/customElement.js
third_party/polyfill/requestIdleCallback.js
third_party/puppeteer-replay/puppeteer-replay.js
third_party/puppeteer/puppeteer.js
third_party/wasmparser/wasmparser.js
ui/components/adorners/adorners.js
ui/components/buttons/buttons.js
ui/components/chrome_link/chrome_link.js
ui/components/code_highlighter/code_highlighter.js
ui/components/data_grid/data_grid.js
ui/components/dialogs/dialogs.js
ui/components/diff_view/diff_view.js
ui/components/expandable_list/expandable_list.js
ui/components/helpers/helpers.js
ui/components/highlighting/highlighting.js
ui/components/icon_button/icon_button.js
ui/components/input/input.js
ui/components/issue_counter/issue_counter.js
ui/components/legacy_wrapper/legacy_wrapper.js
ui/components/linkifier/linkifier.js
ui/components/markdown_view/markdown_view.js
ui/components/menus/menus.js
ui/components/node_text/node_text.js
ui/components/panel_feedback/panel_feedback.js
ui/components/panel_introduction_steps/panel_introduction_steps.js
ui/components/render_coordinator/render_coordinator.js
ui/components/report_view/report_view.js
ui/components/request_link_icon/request_link_icon.js
ui/components/settings/settings.js
ui/components/split_view/split_view.js
ui/components/srgb_overlay/srgb_overlay.js
ui/components/suggestion_input/suggestion_input.js
ui/components/survey_link/survey_link.js
ui/components/text_editor/text_editor.js
ui/components/text_prompt/text_prompt.js
ui/components/tree_outline/tree_outline.js
ui/components/two_states_counter/two_states_counter.js
ui/legacy/components/color_picker/color_picker.js
ui/legacy/components/cookie_table/cookie_table.js
ui/legacy/components/data_grid/data_grid.js
ui/legacy/components/inline_editor/inline_editor.js
ui/legacy/components/object_ui/object_ui-meta.js
ui/legacy/components/object_ui/object_ui.js
ui/legacy/components/perf_ui/perf_ui-meta.js
ui/legacy/components/perf_ui/perf_ui.js
ui/legacy/components/quick_open/quick_open-meta.js
ui/legacy/components/quick_open/quick_open.js
ui/legacy/components/source_frame/source_frame-meta.js
ui/legacy/components/source_frame/source_frame.js
ui/legacy/components/utils/utils.js
ui/legacy/legacy.js
ui/legacy/theme_support/theme_support.js
ui/legacy/utils/utils.js
ui/lit-html/lit-html.js
ui/visual_logging/visual_logging.js
"""
}

extension Notification.Name {
    static let browserPageDidFinish = Notification.Name("idle.browserPageDidFinish")
}

// MARK: The panel under the page

struct DevToolsPanel: View {
    @ObservedObject var devtools = DevTools.shared
    var totalWidth: CGFloat = 0          // docked on the right: the width of page + DevTools
    @State private var startHeight: CGFloat?
    @State private var startFraction: CGFloat?

    var body: some View {
        if devtools.dockRight {
            HStack(spacing: 0) {
                Sash(axis: .vertical, onChange: { d in
                    guard totalWidth > 0 else { return }
                    if startFraction == nil { startFraction = devtools.widthFraction }
                    devtools.widthFraction = min(0.8, max(0.2, (startFraction ?? devtools.widthFraction) - d / totalWidth))
                }, onEnd: { startFraction = nil }, onDoubleTap: { devtools.widthFraction = 0.5 },
                     agentID: "sash.devtools", agentLabel: "Width of the DevTools")
                    .overlay { VS.border.frame(width: 1) }
                content
            }
            .frame(width: max(200, totalWidth * devtools.widthFraction))
        } else {
            VStack(spacing: 0) {
                Sash(axis: .horizontal, onChange: { d in
                    if startHeight == nil { startHeight = devtools.height }
                    devtools.height = min(900, max(140, (startHeight ?? devtools.height) - d))
                }, onEnd: { startHeight = nil }, agentID: "sash.devtools", agentLabel: "Height of the DevTools")
                content
            }
            .frame(height: devtools.height)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                if let f = devtools.frontend {
                    WebViewHost(webView: f)
                }
                if let e = devtools.failed {
                    VStack(spacing: 10) {
                        Codicon(.warning, size: 22, color: VS.descFg)
                        Text(e).font(.system(size: 12)).foregroundStyle(VS.fg).multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        VSButton(title: "Try Again", secondary: true) { devtools.reconnect() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(VS.panel)
                }
            }
            .agentControl("inspect.frontend", "Chrome DevTools of the page (Elements, Console, Sources, Network, Application): use browser_devtools to read or change the page",
                          role: "group", enabled: false, action: nil)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("DEVTOOLS").font(.system(size: 11)).foregroundStyle(VS.fg)
            if let s = devtools.status {
                ProgressView().controlSize(.mini).scaleEffect(0.7)
                Text(s).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            Spacer()
            ActionButton(icon: devtools.dockRight ? .layoutPanel : .layoutSidebarRight,
                         help: devtools.dockRight ? "Dock to Bottom" : "Dock to Right (half page, half DevTools)",
                         size: 22, iconSize: 14, agentID: "inspect.dock") {
                withAnimation(.easeOut(duration: 0.15)) { devtools.dockRight.toggle() }
            }
            ActionButton(icon: .refresh, help: "Reload DevTools", size: 22, iconSize: 14, agentID: "inspect.reload") {
                devtools.reconnect()
            }
            ActionButton(icon: .close, help: "Close DevTools (⌥⌘I)", size: 22, iconSize: 14, agentID: "inspect.close") {
                devtools.close()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(VS.panel)
        .overlay(alignment: .top) { VS.border.frame(height: 1) }
    }
}
