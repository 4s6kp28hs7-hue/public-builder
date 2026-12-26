import SwiftUI
import WebKit

// MARK: - What the extensions add to the interface (phase 5, step 2)
//
// • views: a web panel (HTML of the extension in its own WKWebView) or a native tree, in the side bar (with an
//   icon in the activity bar) or in the bottom panel (with a tab);
// • buttons: in the editor title bar or in the title of their views;
// • menu items: the "…" menu of the editor, the long-press menu of the files in the Explorer, the "…" of a view;
// • OUTPUT channels: chosen in the menu of the OUTPUT panel, like VS Code.
// Everything has an id for the computer use, also the buttons and fields inside a web panel
// (the page reports them to the app, which puts an invisible anchor on each).

struct ExtView: Identifiable, Equatable {
    let id: String
    let ext: String
    var kind: String          // "web" or "tree"
    var title: String
    var location: String      // "sidebar", "panel" or "editor" (a tab of the editor area)
    var icon: String          // an SF Symbol
}

struct ExtButton: Identifiable, Equatable {
    let id: String
    let ext: String
    var location: String      // "editor" or "view:<view id>"
    var icon: String
    var tooltip: String
    var command: String
    var language: String      // only for files of this language ("" = all)
}

struct ExtMenuEntry: Identifiable, Equatable {
    let id: String
    let ext: String
    var location: String      // "editor/more", "explorer/context", "view:<view id>"
    var title: String
    var command: String
    // the extensions of the files it is for, without the dot ("pdf", "docx"); "folder" = also folders; empty = every file
    var files: [String] = []

    func fits(_ path: String, folder: Bool) -> Bool {
        if folder { return files.contains("folder") }
        let kinds = files.filter { $0 != "folder" }
        return kinds.isEmpty || kinds.contains("*") || kinds.contains(Workspace.ext(path).lowercased())
    }
}

struct ExtTreeItem: Identifiable, Equatable {
    let id: String
    var label: String
    var description: String
    var tooltip: String
    var icon: String
    var command: String
    var collapsed: Bool
    var children: [ExtTreeItem]

    // from the JSON of the extension, with limits (depth 8, 5000 items in all)
    static func parse(_ list: [Any], depth: Int = 0, count: inout Int) -> [ExtTreeItem] {
        var out: [ExtTreeItem] = []
        guard depth < 8 else { return out }
        for case let d as [String: Any] in list {
            guard count < 5000 else { break }
            count += 1
            let label = String((d["label"] as? String ?? "").prefix(300))
            let id = (d["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? label
            let kids = parse(d["children"] as? [Any] ?? [], depth: depth + 1, count: &count)
            out.append(ExtTreeItem(id: String(id.prefix(200)), label: label,
                                   description: String((d["description"] as? String ?? "").prefix(200)),
                                   tooltip: String((d["tooltip"] as? String ?? "").prefix(500)),
                                   icon: d["icon"] as? String ?? "", command: d["command"] as? String ?? "",
                                   collapsed: d["collapsed"] as? Bool ?? true, children: kids))
        }
        return out
    }
}

struct ExtOutputLine: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let text: String
}

// an SF Symbol of the extension, or the puzzle piece if the name doesn't exist
struct ExtSymbol: View {
    let name: String
    var size: CGFloat = 16
    var color: Color = VS.fg

    var body: some View {
        let ok = !name.isEmpty && UIImage(systemName: name) != nil
        Image(systemName: ok ? name : "puzzlepiece.extension")
            .font(.system(size: size * 0.85, weight: .regular))
            .foregroundStyle(color)
    }
}

// MARK: - Activity bar item and small buttons of the extensions (same look as ActivityItem / ActionButton)

struct ExtActivityItem: View {
    let view: ExtView
    let active: Bool
    let indicator: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ExtSymbol(name: view.icon, size: VS.activityIcon, color: (active || hover) ? VS.activityFg : VS.activityInactive)
                .frame(width: VS.activityBarWidth, height: VS.activityBarWidth)
                .background {
                    if VS.modern && (active || hover) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(active ? Color(hex: 0x313233) : VS.listHover)
                            .frame(width: VS.activityMark, height: VS.activityMark)
                    }
                }
                .overlay(alignment: SettingsStore.shared.sideBarRight ? .trailing : .leading) {
                    if active && !VS.modern { indicator.frame(width: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(view.title)
        .accessibilityLabel(view.title)
        .agentControl("activity.ext:" + view.id, view.title + " (extension)", role: "tab", selected: active, action: action)
    }
}

struct ExtIconButton: View {
    let agentID: String
    let icon: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ExtSymbol(name: icon, size: 16)
                .frame(width: 22, height: 22)
                .background(hover ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
        .agentControl(agentID, help, action: action)
    }
}

// MARK: - A view of an extension: its content (web panel or tree)

struct ExtViewContent: View {
    let view: ExtView
    @ObservedObject var host: ExtensionHost

    var body: some View {
        if view.kind == "tree" {
            ExtTreeView(viewID: view.id, host: host)
        } else if let p = host.webPanel(view.id) {
            ExtWebPanelHost(panel: p)
        } else {
            Text("This view isn't available.").font(.system(size: 13)).foregroundStyle(VS.descFg).padding(20)
        }
    }
}

// the title row of the buttons and menu of a view ("view:<id>")
struct ExtViewActions: View {
    let viewID: String
    @ObservedObject var host: ExtensionHost

    var body: some View {
        HStack(spacing: 2) {
            ForEach(host.buttons.filter { $0.location == "view:" + viewID }) { b in
                ExtIconButton(agentID: "extView:\(viewID).\(b.id)", icon: b.icon, help: b.tooltip) {
                    host.run(command: b.command, args: [viewID])
                }
            }
            let entries = host.menuEntries.filter { $0.location == "view:" + viewID }
            if !entries.isEmpty {
                MenuButton(id: "extView:\(viewID).more", alignRight: true, agentLabel: "More Actions… of the view",
                           items: { entries.map { e in VSMenuItem.item(e.title) { host.run(command: e.command, args: [viewID]) } } }) { open in
                    Codicon(.ellipsis, size: 16)
                        .frame(width: 22, height: 22)
                        .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
    }
}

// MARK: - Native tree

struct ExtTreeView: View {
    let viewID: String
    @ObservedObject var host: ExtensionHost

    var body: some View {
        let items = host.trees[viewID] ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    Text("Nothing to show.").font(.system(size: 13)).foregroundStyle(VS.descFg)
                        .padding(.leading, 20).padding(.vertical, 8)
                }
                ForEach(flatten(items, depth: 0, parent: "")) { f in row(f.item, f.depth) }
            }
        }
    }

    struct Flat: Identifiable {
        let id: String
        let item: ExtTreeItem
        let depth: Int
    }

    private func flatten(_ list: [ExtTreeItem], depth: Int, parent: String) -> [Flat] {
        var out: [Flat] = []
        for it in list {
            let key = parent + "/" + it.id
            out.append(Flat(id: key, item: it, depth: depth))
            if !it.children.isEmpty && host.isExpanded(viewID, it) {
                out += flatten(it.children, depth: depth + 1, parent: key)
            }
        }
        return out
    }

    private func row(_ it: ExtTreeItem, _ depth: Int) -> some View {
        let open = host.isExpanded(viewID, it)
        let selected = host.treeSelection[viewID] == it.id
        let tap = { host.tapTreeItem(viewID, it) }
        return Button(action: tap) {
            HStack(spacing: 4) {
                Group {
                    if it.children.isEmpty { Color.clear } else { Codicon(open ? .chevronDown : .chevronRight, size: 14, color: VS.fg) }
                }
                .frame(width: 16)
                if !it.icon.isEmpty { ExtSymbol(name: it.icon, size: 15) }
                Text(it.label).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                if !it.description.isEmpty {
                    Text(it.description).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(12 + depth * 8)).padding(.trailing, 8)
            .frame(height: 22)
            .contentShape(Rectangle())
            .modifier(ListRowBackground(selected: selected))
        }
        .buttonStyle(.plain)
        .help(it.tooltip.isEmpty ? it.label : it.tooltip)
        .agentControl("extTree:\(viewID):\(it.id)", it.label + (it.description.isEmpty ? "" : " — " + it.description),
                      role: "treeitem", value: it.children.isEmpty ? nil : (open ? "expanded" : "collapsed"),
                      selected: selected, action: tap)
    }
}

// MARK: - OUTPUT channel of an extension

struct ExtOutputView: View {
    let channel: String
    @ObservedObject var host: ExtensionHost
    var fontSize: CGFloat = 12

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
        let lines = host.outputs[channel] ?? []
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { l in
                        (Text(ExtOutputView.stamp.string(from: l.date) + " ").foregroundColor(Color(hex: 0x6A9955))
                         + Text(l.text).foregroundColor(Color(hex: 0xCCCCCC)))
                            .font(.system(size: fontSize, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .copyMenu { l.text }
                            .id(l.id)
                    }
                }
                .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 4)
            }
            .onChange(of: lines.count) { _, _ in if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            .onAppear { if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        }
    }
}

// MARK: - Web panel: the HTML of an extension in its own web view

final class ExtWebPanel: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let id: String
    let ext: String
    let location: String
    private(set) var webView: WKWebView!
    let container = UIView()
    private var html = ""
    var allow: [String] = []
    weak var host: ExtensionHost?
    private var anchors: [String: AgentAnchorView] = [:]
    private var values: [String: String] = [:]          // the text of the fields, also right after the AI writes
    // messages of the extension that arrive before the page has loaded wait here (activate() often posts at once)
    private var pageReady = false
    private var queue: [Any] = []

    init(id: String, ext: String, location: String, allow: [String], host: ExtensionHost) {
        self.id = id
        self.ext = ext
        self.location = location
        self.allow = allow
        self.host = host
        super.init()
        container.clipsToBounds = true
        container.backgroundColor = .clear
        makeWebView()
    }

    private func makeWebView() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let ucc = WKUserContentController()
        ucc.add(WeakPanelHandler(self), name: "idlePanel")
        ucc.addUserScript(WKUserScript(source: ExtWebPanel.shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = ucc
        let wv = WKWebView(frame: container.bounds, configuration: cfg)
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.navigationDelegate = self
        webView?.removeFromSuperview()
        webView = wv
        container.insertSubview(wv, at: 0)
    }

    func setHTML(_ h: String) {
        html = h
        pageReady = false
        webView.loadHTMLString(wrap(h), baseURL: nil)
    }

    func post(_ msg: Any) {
        guard pageReady else {
            if queue.count < 200 { queue.append(msg) }
            return
        }
        deliver(msg)
    }

    private func deliver(_ msg: Any) {
        webView.callAsyncJavaScript("window.__idleDeliver && window.__idleDeliver(msg)", arguments: ["msg": msg],
                                    in: nil, in: .page, completionHandler: nil)
    }

    func dispose() {
        for a in anchors.values { a.removeFromSuperview() }
        anchors = [:]
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "idlePanel")
        webView.navigationDelegate = nil
        webView.removeFromSuperview()
        container.removeFromSuperview()
    }

    // the page of the extension, with the safe rules (CSP), the size of the screen and the colors of the theme
    private func wrap(_ body: String) -> String {
        var sources: [String] = []
        for a in allow {
            if a == "*" { sources += ["https:", "wss:"] } else { sources += ["https://" + a, "wss://" + a] }
        }
        let net = sources.isEmpty ? "'none'" : sources.joined(separator: " ")
        let csp = "default-src 'none'; style-src 'unsafe-inline' data:; script-src 'unsafe-inline' 'unsafe-eval'; " +
                  "img-src data: blob: \(sources.joined(separator: " ")); font-src data:; media-src data: blob: \(sources.joined(separator: " ")); connect-src \(net)"
        let bg = location == "panel" ? VS.panel : location == "editor" ? VS.editor : VS.sideBar
        func hex(_ c: Color) -> String {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
            return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        }
        let vars = """
        :root{--idle-background:\(hex(bg));--idle-foreground:\(hex(VS.fg));--idle-description:\(hex(VS.descFg));\
        --idle-accent:\(hex(VS.accent));--idle-border:\(hex(VS.border));--idle-input-background:\(hex(VS.input));\
        --idle-input-border:\(hex(VS.inputBorder));--idle-hover:\(hex(VS.listHover));--idle-error:\(hex(VS.errorFg));\
        --idle-warning:\(hex(VS.warningFg));--idle-font:-apple-system,system-ui,sans-serif;--idle-mono:ui-monospace,Menlo,monospace;\
        --vscode-foreground:var(--idle-foreground);--vscode-editor-background:var(--idle-background);\
        --vscode-sideBar-background:var(--idle-background);--vscode-button-background:var(--idle-accent);\
        --vscode-button-foreground:#FFFFFF;--vscode-input-background:var(--idle-input-background);\
        --vscode-input-foreground:var(--idle-foreground);--vscode-input-border:var(--idle-input-border);\
        --vscode-focusBorder:var(--idle-accent);--vscode-descriptionForeground:var(--idle-description);\
        --vscode-font-family:var(--idle-font);--vscode-font-size:13px;--vscode-editor-font-family:var(--idle-mono)}
        html,body{background:var(--idle-background);color:var(--idle-foreground);font:13px/1.4 var(--idle-font);margin:0}
        body{padding:6px 12px 12px 20px;-webkit-text-size-adjust:100%}
        button{background:var(--idle-accent);color:#fff;border:1px solid rgba(255,255,255,.1);border-radius:2px;\
        padding:4px 12px;font:inherit;min-height:26px}
        button:disabled{opacity:.4}
        input,textarea,select{background:var(--idle-input-background);color:var(--idle-foreground);\
        border:1px solid var(--idle-input-border);border-radius:2px;padding:4px 6px;font:inherit;box-sizing:border-box}
        input:focus,textarea:focus,select:focus{outline:1px solid var(--idle-accent);outline-offset:-1px}
        a{color:#3794FF}
        code,pre{font-family:var(--idle-mono)}
        """ + (location == "overlay" ? "html,body{background:transparent!important;overflow:hidden}body{padding:0}" : "")
        return """
        <!DOCTYPE html><meta http-equiv="Content-Security-Policy" content="\(csp)">\
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">\
        <meta charset="utf-8"><style>\(vars)</style>
        """ + body
    }

    // MARK: Messages of the page

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any], let k = d["k"] as? String else { return }
        switch k {
        case "ready":
            // the page and its scripts are there: the messages that waited go now, in order
            pageReady = true
            let waiting = queue
            queue = []
            for m in waiting { deliver(m) }
        case "msg":
            host?.panelMessage(id, ext: ext, d["msg"] ?? NSNull())
        case "controls":
            updateAnchors(d["list"] as? [Any] ?? [])
        case "error":
            host?.panelError(ext, view: id, d["text"] as? String ?? "error", line: (d["line"] as? NSNumber)?.intValue ?? 0)
        default:
            break
        }
    }

    // the controls of the page → invisible anchors over the web view (the computer use sees them like the others)
    private func updateAnchors(_ list: [Any]) {
        var seen = Set<String>()
        for case let d as [String: Any] in list.prefix(300) {
            guard let key = d["key"] as? String, let i = (d["i"] as? NSNumber)?.intValue else { continue }
            let x = (d["x"] as? NSNumber)?.doubleValue ?? 0, y = (d["y"] as? NSNumber)?.doubleValue ?? 0
            let w = (d["w"] as? NSNumber)?.doubleValue ?? 0, h = (d["h"] as? NSNumber)?.doubleValue ?? 0
            let role = d["role"] as? String ?? "button"
            let label = d["label"] as? String ?? key
            let value = d["value"] as? String
            let id = "extWeb:\(self.id):\(key)"
            seen.insert(id)
            var info = AgentControlInfo(id: id, role: role, label: label, value: (value ?? "").isEmpty ? nil : value,
                                        enabled: !(d["disabled"] as? Bool ?? false))
            let wv = webView
            info.action = { wv?.evaluateJavaScript("window.__idleAct && __idleAct(\(i), 'tap')") }
            if role == "field" || role == "menu" {
                values[id] = value ?? ""
                info.setText = { [weak self] text in
                    self?.values[id] = text
                    wv?.callAsyncJavaScript("window.__idleAct && __idleAct(i, 'set', text)", arguments: ["i": i, "text": text],
                                            in: nil, in: .page, completionHandler: nil)
                }
                info.getText = { [weak self] in self?.values[id] ?? "" }
                info.submit = { wv?.evaluateJavaScript("window.__idleAct && __idleAct(\(i), 'submit')") }
            }
            let frame = CGRect(x: x, y: y, width: w, height: h)
            if let a = anchors[id] {
                a.info = info
                if a.frame != frame { a.frame = frame }
            } else {
                let a = AgentAnchorView(info)
                a.frame = frame
                container.addSubview(a)
                anchors[id] = a
            }
        }
        for (k, a) in anchors where !seen.contains(k) {
            a.removeFromSuperview()
            anchors[k] = nil
            values[k] = nil
        }
    }

    // MARK: Navigation: the page stays; links open in the integrated browser

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .other && (action.request.url?.absoluteString == "about:blank") {
            decisionHandler(.allow)
            return
        }
        if action.navigationType == .other && action.targetFrame?.isMainFrame == false {
            decisionHandler(.allow)
            return
        }
        if let u = action.request.url, ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
            BrowserStore.shared.newPage(u)
        }
        decisionHandler(action.navigationType == .other && action.request.url == nil ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageReady = false
        webView.loadHTMLString(wrap(html), baseURL: nil)
    }

    // The script of every web panel: the API of the page, the errors, the controls for the computer use
    static let shim = #"""
    (function () {
      "use strict";
      function post(o) { try { window.webkit.messageHandlers.idlePanel.postMessage(o); } catch (e) {} }
      var state;
      window.acquireIdleApi = function () {
        return {
          postMessage: function (m) { try { post({ k: "msg", msg: JSON.parse(JSON.stringify(m)) }); } catch (e) {} },
          setState: function (s) { state = s; },
          getState: function () { return state; }
        };
      };
      window.acquireVsCodeApi = window.acquireIdleApi;
      window.__idleDeliver = function (m) { window.dispatchEvent(new MessageEvent("message", { data: m })); };
      window.addEventListener("error", function (e) {
        post({ k: "error", text: String(e.message || "error"), line: Number(e.lineno) || 0 });
      });

      var els = [];
      function label(e) {
        var t = e.tagName;
        // a field is named by what doesn't change while you write in it (never by its value)
        var field = (t === "INPUT" && !/^(button|submit|reset)$/i.test(e.type || "")) || t === "TEXTAREA" || t === "SELECT";
        var lab = e.labels && e.labels.length ? e.labels[0].innerText : "";
        var s = e.getAttribute("aria-label") || e.getAttribute("title") ||
                (field ? (lab || e.placeholder || e.getAttribute("name") || e.id || t.toLowerCase())
                       : (e.innerText || e.value || e.getAttribute("name") || e.id || t.toLowerCase()));
        return String(s).trim().replace(/\s+/g, " ").slice(0, 80);
      }
      function role(e) {
        var t = e.tagName;
        if (t === "INPUT") {
          var ty = String(e.type || "text").toLowerCase();
          if (ty === "checkbox" || ty === "radio") return "toggle";
          if (ty === "button" || ty === "submit" || ty === "reset") return "button";
          return "field";
        }
        if (t === "TEXTAREA") return "field";
        if (t === "SELECT") return "menu";
        if (t === "A") return "link";
        var r = e.getAttribute("role");
        if (r === "tab" || r === "checkbox" || r === "link") return r === "checkbox" ? "toggle" : r;
        return "button";
      }
      function scan() {
        var nodes = document.querySelectorAll("button, a[href], input, textarea, select, summary, [role=button], [role=link], " +
                                              "[role=tab], [role=checkbox], [onclick], [data-agent-id]");
        els = [];
        var out = [], seen = {};
        for (var n = 0; n < nodes.length && out.length < 300; n++) {
          var e = nodes[n];
          if (e.type === "hidden") continue;
          var r = e.getBoundingClientRect();
          if (r.width < 2 || r.height < 2 || r.bottom < 0 || r.top > innerHeight || r.right < 0 || r.left > innerWidth) continue;
          var cs = getComputedStyle(e);
          if (cs.visibility === "hidden" || cs.display === "none") continue;
          var k = e.getAttribute("data-agent-id") || e.id || (e.tagName.toLowerCase() + ":" + label(e).slice(0, 40));
          if (seen[k]) { seen[k]++; k += "~" + seen[k]; } else seen[k] = 1;
          var ro = role(e);
          var v = ro === "toggle" ? (e.checked ? "on" : "off") :
                  (ro === "field" || ro === "menu") ? String(e.value == null ? "" : e.value).slice(0, 200) : "";
          els.push(e);
          out.push({ i: els.length - 1, key: k, role: ro, label: label(e), value: v, disabled: !!e.disabled,
                     x: r.left, y: r.top, w: r.width, h: r.height });
        }
        post({ k: "controls", list: out });
      }
      var waiting = false;
      function later() {
        if (waiting) return;
        waiting = true;
        setTimeout(function () { waiting = false; scan(); }, 150);
      }
      document.addEventListener("DOMContentLoaded", function () {
        post({ k: "ready" });
        scan();
        new MutationObserver(later).observe(document.documentElement,
          { subtree: true, childList: true, attributes: true, characterData: true });
      });
      window.addEventListener("load", later);
      window.addEventListener("scroll", later, true);
      window.addEventListener("resize", later);
      window.addEventListener("input", later, true);

      // what the computer use does on a control: tap, write a value, press Return
      window.__idleAct = function (i, what, text) {
        var e = els[i];
        if (!e || !document.contains(e)) return false;
        if (what === "tap") {
          if (e.focus) e.focus();
          e.click();
        } else if (what === "set") {
          if (e.focus) e.focus();
          if (e.tagName === "SELECT") {
            for (var o = 0; o < e.options.length; o++) {
              if (e.options[o].text === text || e.options[o].value === text) { e.selectedIndex = o; break; }
            }
          } else if ("value" in e) {
            var d = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(e), "value");
            if (d && d.set) d.set.call(e, text); else e.value = text;
          } else {
            e.textContent = text;
          }
          e.dispatchEvent(new Event("input", { bubbles: true }));
          e.dispatchEvent(new Event("change", { bubbles: true }));
        } else if (what === "submit") {
          e.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", keyCode: 13, bubbles: true }));
          e.dispatchEvent(new KeyboardEvent("keyup", { key: "Enter", code: "Enter", keyCode: 13, bubbles: true }));
          if (e.form) { if (e.form.requestSubmit) e.form.requestSubmit(); else e.form.submit(); }
        }
        later();
        return true;
      };
    })();
    """#
}

// the message handler without a cycle (WKUserContentController keeps its handlers)
private final class WeakPanelHandler: NSObject, WKScriptMessageHandler {
    weak var target: ExtWebPanel?
    init(_ t: ExtWebPanel) { target = t }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(ucc, didReceive: message)
    }
}

// The place of a web panel in SwiftUI: the same web view moves where the view is shown
struct ExtWebPanelHost: UIViewRepresentable {
    let panel: ExtWebPanel

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.clipsToBounds = true
        attach(panel.container, to: v)
        return v
    }

    func updateUIView(_ v: UIView, context: Context) {
        if panel.container.superview !== v { attach(panel.container, to: v) }
    }

    static func dismantleUIView(_ v: UIView, coordinator: ()) {
        for s in v.subviews { s.removeFromSuperview() }
    }

    private func attach(_ c: UIView, to v: UIView) {
        c.removeFromSuperview()
        c.frame = v.bounds
        c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.addSubview(c)
    }
}
