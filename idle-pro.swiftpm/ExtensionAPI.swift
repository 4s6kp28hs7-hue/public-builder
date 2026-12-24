import Foundation

// MARK: - The JavaScript of the extension engine (included in the app: it works offline)
//
// The engine is a hidden WKWebView (ExtensionEngine) that loads `hostPage` from idle-ext://host/.
// Every extension runs in its own Web Worker of that page:
//   • a loop that never ends blocks only its worker: the page pings every worker and terminates the ones that
//     don't answer (the app never stops, the other extensions go on);
//   • the worker first loads `prelude` (the "idle" API, with Promises and Disposables), then the extension's file;
//   • messages: worker ⇄ page (postMessage) ⇄ Swift (message handler "idleExt" with a reply);
//   • the old synchronous calls (getText(), workspace.read(p)…) use a synchronous request to idle-ext://host/sync,
//     answered by Swift; if WebKit didn't allow it, a copy of the state sent with every event is used instead.

enum ExtensionAPI {

    // The page of the host: creates the workers, routes the messages, watches for the ones that hang
    static let hostPage = #"""
    <!DOCTYPE html>
    <html><head><meta charset="utf-8"><title>Idle Pro extension host</title></head>
    <body>
    <script type="text/plain" id="prelude">__PRELUDE__</script>
    <script>
    (function () {
      "use strict";
      var W = {};                      // id → { worker, pong, started, extURL, bootURL }
      var PRELUDE = document.getElementById("prelude").textContent;
      // the blob URLs are made again for every start: WebKit keeps them in its network process, and when iOS
      // closes that process (the app in the background for a long time) the old ones fail with "Load failed"
      var HANG_MS = 8000;
      var lostReported = false;

      function toSwift(o) {
        try { return window.webkit.messageHandlers.idleExt.postMessage(o); }
        catch (e) { return Promise.reject(e); }
      }
      function plain(v) {            // only JSON values go to Swift (a function or a cycle would fail)
        try { return v === undefined ? null : JSON.parse(JSON.stringify(v)); } catch (e) { return null; }
      }

      function stop(id, quiet) {
        var w = W[id];
        if (!w) return;
        delete W[id];
        try { w.worker.terminate(); } catch (e) {}
        try { URL.revokeObjectURL(w.extURL); URL.revokeObjectURL(w.bootURL); URL.revokeObjectURL(w.preludeURL); } catch (e) {}
        if (!quiet) toSwift({ ext: id, k: "stopped" });
      }

      function route(id, d) {
        var w = W[id];
        if (!w || !d || typeof d !== "object" || typeof d.t !== "string") return;   // a wrong message is ignored
        switch (d.t) {
        case "pong": w.pong = Date.now(); return;
        case "ready": w.started = true; w.pong = Date.now();
          toSwift({ ext: id, k: "ready", sync: !!d.sync }); return;
        case "call":
          if (typeof d.m !== "string" || typeof d.rid !== "number") return;
          toSwift({ ext: id, k: "call", m: d.m, a: plain(d.a) || [] }).then(function (v) {
            if (W[id] === w) w.worker.postMessage({ t: "reply", rid: d.rid, ok: true, value: v });
          }, function (e) {
            if (W[id] === w) w.worker.postMessage({ t: "reply", rid: d.rid, ok: false, error: String(e && e.message || e) });
          });
          return;
        case "post":
          if (typeof d.m !== "string") return;
          toSwift({ ext: id, k: "call", m: d.m, a: plain(d.a) || [] }).catch(function () {});
          return;
        case "log": case "error": case "deactivated":
          toSwift({ ext: id, k: d.t, level: String(d.level || ""), text: String(d.text || "").slice(0, 4000),
                    line: Number(d.line) || 0, stack: String(d.stack || "").slice(0, 4000) }).catch(function () {});
          if (d.t === "deactivated") stop(id, true);
          return;
        }
      }

      window.__host = {
        start: function (spec) {
          stop(spec.id, true);
          var extURL = URL.createObjectURL(new Blob([String(spec.source) + "\n//# sourceURL=ext/" + spec.id + ".js\n"],
                                                    { type: "text/javascript" }));
          var preludeURL = URL.createObjectURL(new Blob([PRELUDE], { type: "text/javascript" }));
          var bootURL = URL.createObjectURL(new Blob(["importScripts(" + JSON.stringify(preludeURL) + ");"],
                                                     { type: "text/javascript" }));
          var worker;
          try { worker = new Worker(bootURL, { name: spec.id }); }
          catch (e) { toSwift({ ext: spec.id, k: "error", text: "The extension couldn't start: " + e, line: 0 }); return; }
          var w = { worker: worker, pong: Date.now(), started: false, extURL: extURL, bootURL: bootURL, preludeURL: preludeURL };
          W[spec.id] = w;
          worker.onmessage = function (e) { route(spec.id, e.data); };
          worker.onerror = function (e) {
            e.preventDefault();
            // the files of the worker didn't load at all: the page lost its blobs → Swift makes the page again
            if (!w.started && /load failed|networkerror|failed to load/i.test(String(e.message || ""))) {
              if (!lostReported) { lostReported = true; toSwift({ ext: spec.id, k: "blobsLost" }).catch(function () {}); }
              return;
            }
            toSwift({ ext: spec.id, k: "error", text: String(e.message || "error"), line: Number(e.lineno) || 0,
                      stack: String(e.filename || "") }).catch(function () {});
          };
          worker.postMessage({ t: "init", id: spec.id, name: spec.name, token: spec.token, extURL: extURL,
                               state: spec.state, allow: spec.allow || [], storage: spec.storage || {},
                               config: spec.config || {} });
        },
        stop: function (id) {
          var w = W[id];
          if (!w) return;
          // deactivate() has a moment to clean up, then the worker ends anyway
          try { w.worker.postMessage({ t: "deactivate" }); } catch (e) {}
          setTimeout(function () { if (W[id] === w) stop(id, true); }, 800);
        },
        kill: function (id) { stop(id, true); },
        send: function (id, msg) { var w = W[id]; if (w) w.worker.postMessage(msg); },
        sendMany: function (ids, msg) { for (var i = 0; i < ids.length; i++) { var w = W[ids[i]]; if (w) w.worker.postMessage(msg); } },
        running: function () { return Object.keys(W); }
      };

      // the watchdog: every second a ping; a worker that didn't answer for 8 s is stopped.
      // If the page itself was paused (the app in the background: iOS stops the engine), the time that passed isn't
      // the workers' fault: the count starts again instead of stopping them all.
      var lastTick = Date.now();
      setInterval(function () {
        var now = Date.now();
        var paused = now - lastTick > 3000;
        lastTick = now;
        if (paused) {
          Object.keys(W).forEach(function (id) { W[id].pong = now; W[id].worker.postMessage({ t: "ping" }); });
          return;
        }
        Object.keys(W).forEach(function (id) {
          var w = W[id];
          if (now - w.pong > HANG_MS) {
            stop(id, true);
            toSwift({ ext: id, k: "hung", started: w.started }).catch(function () {});
          } else {
            w.worker.postMessage({ t: "ping" });
          }
        });
      }, 1000);

      toSwift({ k: "hostReady" }).catch(function () {});
    })();
    </script>
    </body></html>
    """#

    // The page with the prelude inside (a <script type="text/plain"> that the page turns into a Blob)
    static var hostHTML: String {
        // "</script" can't appear inside the tag: the prelude never writes it
        hostPage.replacingOccurrences(of: "__PRELUDE__", with: prelude)
    }

    // The first script of every worker: the "idle" API. Nothing here is reachable by the extension except `idle`
    // (and the globals of a worker: setTimeout, fetch…, with the network limited to its permissions).
    static let prelude = #"""
    (function () {
      "use strict";
      var G = self;
      var post = G.postMessage.bind(G);
      var JSONstr = JSON.stringify, JSONparse = JSON.parse;
      var XHR = G.XMLHttpRequest, xOpen = XHR.prototype.open, xSend = XHR.prototype.send;
      var xHeader = XHR.prototype.setRequestHeader;
      var xText = Object.getOwnPropertyDescriptor(XHR.prototype, "responseText").get;
      var xStatus = Object.getOwnPropertyDescriptor(XHR.prototype, "status").get;
      var origFetch = G.fetch, origImport = G.importScripts;
      var URLc = G.URL;

      var me = { id: "", name: "", token: "", extURL: "" };
      var state = { file: "", lang: "", folder: "", focus: "", files: [], text: null, cursorLine: 1, selection: "" };
      var config = {}, storage = {};
      var syncOK = false;
      var allow = [];
      var listeners = {}, commands = {}, callbacks = {}, pending = {};
      var nextCb = 1, nextRid = 1;
      var subscriptions = [];

      // MARK: messages

      function call(m, args) {
        return new Promise(function (res, rej) {
          var rid = nextRid++;
          pending[rid] = { res: res, rej: rej };
          post({ t: "call", rid: rid, m: m, a: args || [] });
        });
      }
      function fire(m, args) { post({ t: "post", m: m, a: args || [] }); }

      // a synchronous call (the old API): answered by Swift through idle-ext://host/sync
      function sync(m, args) {
        var body = JSONstr({ token: me.token, m: m, a: args || [] });
        var x = new XHR();
        var url = "idle-ext://host/sync";
        if (body.length < 6000) url += "?q=" + encodeURIComponent(body);
        xOpen.call(x, "POST", url, false);
        xHeader.call(x, "Content-Type", "application/json");
        xSend.call(x, body);
        if (xStatus.call(x) !== 200) throw new Error("sync " + xStatus.call(x));
        var r = JSONparse(xText.call(x));
        if (r.e) throw new Error(r.e);
        return r.v;
      }
      function fresh(m, args, fallback) {
        if (syncOK) {
          try { return sync(m, args); } catch (e) { report("error", "idle." + m + ": " + e.message, 0, ""); }
        }
        return fallback();
      }

      // a change of the editor: in order with the synchronous reads that follow it (setText, then getText)
      function change(m, args) {
        if (syncOK) { try { sync(m, args); return; } catch (e) {} }
        fire(m, args);
      }

      function cb(fn) {
        if (typeof fn !== "function") return 0;
        var id = nextCb++;
        callbacks[id] = fn;
        return id;
      }

      function lineOf(e) {
        var st = String(e && e.stack || "");
        var lines = st.split("\n");
        var named = "ext/" + me.id + ".js";
        for (var i = 0; i < lines.length; i++) {
          if ((me.extURL && lines[i].indexOf(me.extURL) >= 0) || lines[i].indexOf(named) >= 0) {
            var m = /:(\d+):\d+\)?\s*$/.exec(lines[i]);
            if (m) return Number(m[1]);
          }
        }
        return Number(e && e.line) || 0;
      }
      function cleanStack(st) {
        st = String(st || "");
        if (me.extURL) st = st.split(me.extURL).join("ext/" + me.id + ".js");
        return st.split("\n").filter(function (l) { return l.indexOf("blob:") < 0; }).join("\n");
      }
      function report(kind, text, line, stack) {
        post({ t: kind, level: kind, text: String(text), line: line || 0, stack: cleanStack(stack) });
      }
      function guarded(where, fn, args) {
        try {
          var r = fn.apply(null, args || []);
          if (r && typeof r.then === "function") {
            r.then(null, function (e) { report("error", where + ": " + (e && e.message || e), lineOf(e), e && e.stack); });
          }
          return r;
        } catch (e) {
          report("error", where + ": " + (e && e.message || e), lineOf(e), e && e.stack);
        }
      }

      // MARK: Disposable

      function Disposable(f) {
        var done = false;
        this.dispose = function () { if (!done) { done = true; try { f && f(); } catch (e) {} } };
      }
      Disposable.from = function () {
        var list = Array.prototype.slice.call(arguments);
        return new Disposable(function () { list.forEach(function (d) { d && d.dispose && d.dispose(); }); });
      };

      function on(event) {
        return function (fn) {
          if (typeof fn !== "function") throw new TypeError("idle.on…: a function is needed");
          var list = listeners[event] || (listeners[event] = []);
          list.push(fn);
          if (list.length === 1) fire("subscribe", [event]);
          var d = new Disposable(function () {
            var l = listeners[event] || [];
            var i = l.indexOf(fn);
            if (i >= 0) l.splice(i, 1);
            if (l.length === 0) fire("unsubscribe", [event]);
          });
          subscriptions.push(d);
          return d;
        };
      }

      // MARK: the network: only the domains of the extension's "// @permission network …" lines

      function allowed(u) {
        var url;
        try { url = new URLc(String(u), "idle-ext://host/"); } catch (e) { return false; }
        if (url.protocol === "data:" || url.protocol === "blob:") return true;
        if (url.protocol !== "https:" && url.protocol !== "http:" && url.protocol !== "wss:" && url.protocol !== "ws:") return false;
        var h = url.hostname.toLowerCase();
        for (var i = 0; i < allow.length; i++) {
          var a = allow[i];
          if (a === "*" || a === h) return true;
          if (a.indexOf("*.") === 0 && (h === a.slice(2) || h.slice(-(a.length - 1)) === a.slice(1))) return true;
        }
        return false;
      }
      function denied(u) {
        var host = "";
        try { host = new URLc(String(u), "idle-ext://host/").hostname; } catch (e) {}
        return new Error("Network access to " + (host || String(u)) + " isn't allowed: add “// @permission network " +
                         (host || "<domain>") + "” to the header of the extension (and allow it on its page).");
      }
      function lock(obj, key, value) {
        try { Object.defineProperty(obj, key, { value: value, writable: false, configurable: false }); } catch (e) {}
      }
      function guardNetwork() {
        var safeFetch = function (input, init) {
          var u = input && typeof input === "object" && "url" in input ? input.url : input;
          if (!allowed(u)) return Promise.reject(denied(u));
          return origFetch.call(G, input, init);
        };
        lock(G, "fetch", safeFetch);
        if (G.WorkerGlobalScope) lock(G.WorkerGlobalScope.prototype, "fetch", safeFetch);
        lock(XHR.prototype, "open", function (method, u) {
          if (!allowed(u)) throw denied(u);
          return xOpen.apply(this, arguments);
        });
        ["WebSocket", "EventSource"].forEach(function (name) {
          var Orig = G[name];
          if (!Orig) return;
          var Safe = function (u, p) {
            if (!allowed(u)) throw denied(u);
            return arguments.length > 1 ? new Orig(u, p) : new Orig(u);
          };
          Safe.prototype = Orig.prototype;
          lock(Orig.prototype, "constructor", Safe);
          lock(G, name, Safe);
        });
        var blocked = function () { throw new Error("Extensions can't start other workers."); };
        ["Worker", "SharedWorker"].forEach(function (name) {
          if (G[name]) { lock(G[name].prototype, "constructor", blocked); lock(G, name, blocked); }
        });
        lock(G, "importScripts", function () {
          for (var i = 0; i < arguments.length; i++) {
            var s = String(arguments[i]);
            if (s.indexOf("blob:") !== 0 && !allowed(s)) throw denied(s);
          }
          return origImport.apply(G, arguments);
        });
      }

      // MARK: console → OUTPUT

      function text(args) {
        return Array.prototype.map.call(args, function (a) {
          if (typeof a === "string") return a;
          try { return a instanceof Error ? String(a.stack || a) : JSONstr(a); } catch (e) { return String(a); }
        }).join(" ");
      }
      var console2 = {};
      ["log", "info", "debug"].forEach(function (k) { console2[k] = function () { report("log", text(arguments), 0, ""); }; });
      ["warn", "error"].forEach(function (k) {
        console2[k] = function () { post({ t: "log", level: "err", text: text(arguments) }); };
      });
      lock(G, "console", console2);

      // MARK: the API

      function items(list) {
        return (Array.isArray(list) ? list : []).map(function (it) {
          return typeof it === "string" ? it : (it && it.label != null ? String(it.label) : String(it));
        });
      }

      // MARK: views, buttons, menus, OUTPUT (step 2)

      var views = {};          // id → { message: [f], select: [f] }

      function viewListener(id, kind) {
        return function (fn) {
          if (typeof fn !== "function") throw new TypeError("a function is needed");
          var v = views[id];
          if (!v) throw new Error("The view " + id + " was disposed.");
          v[kind].push(fn);
          var d = new Disposable(function () { var l = v[kind], i = l.indexOf(fn); if (i >= 0) l.splice(i, 1); });
          subscriptions.push(d);
          return d;
        };
      }
      function json(m) { try { return JSONparse(JSONstr(m === undefined ? null : m)); } catch (e) { throw new TypeError("postMessage: the message must be JSON (no functions or cycles)."); } }

      function makeView(kind, id, opts) {
        id = String(id);
        opts = opts || {};
        var loc = opts.location === "panel" ? "panel" : opts.location === "editor" ? "editor" : "sidebar";
        fire("createView", [id, kind, String(opts.title || id), loc, String(opts.icon || "")]);
        views[id] = { message: [], select: [], dispose: [] };
        var api = {
          id: id,
          reveal: function () { fire("revealView", [id]); },
          dispose: function () { if (views[id]) { delete views[id]; fire("disposeView", [id]); } }
        };
        subscriptions.push(new Disposable(api.dispose));
        return api;
      }

      function cleanItems(list, depth) {
        if (!Array.isArray(list) || depth > 8) return [];
        return list.map(function (it) {
          if (typeof it === "string") it = { label: it };
          it = it || {};
          return { id: it.id == null ? String(it.label == null ? "" : it.label) : String(it.id),
                   label: String(it.label == null ? "" : it.label), description: String(it.description || ""),
                   tooltip: String(it.tooltip || ""), icon: String(it.icon || ""), command: String(it.command || ""),
                   collapsed: it.collapsed !== false, children: cleanItems(it.children, depth + 1) };
        });
      }

      // MARK: idle.languages (step 4)

      var nextOverlay = 1;
      var providers = {};      // provider id → function(ctx)
      var nextProvider = 1;
      function langs(l) { return (Array.isArray(l) ? l : [l == null ? "*" : l]).map(function (x) { return String(x).toLowerCase(); }); }
      function provider(kind, languages, p, method) {
        var fn = typeof p === "function" ? p : (p && typeof p[method] === "function" ? p[method].bind(p) : null);
        if (!fn) throw new TypeError("a function (or an object with " + method + ") is needed");
        var id = kind + "-" + (nextProvider++);
        providers[id] = fn;
        fire("registerProvider", [id, kind, langs(languages)]);
        var d = new Disposable(function () { delete providers[id]; fire("unregisterProvider", [id]); });
        subscriptions.push(d);
        return d;
      }
      function provide(d) {
        var id = String(d.provider || "");
        id = id.slice(id.indexOf(":") + 1);
        var fn = providers[id];
        var answer = function (v) { var out = null; try { out = json(v); } catch (e) {} fire("provided", [d.rid, out]); };
        if (!fn) { answer(null); return; }
        try {
          Promise.resolve(fn(d.args)).then(function (v) {
            if (v && typeof v === "object" && !Array.isArray(v) && v.contents != null) v = v.contents;   // like VS Code's Hover
            answer(v);
          }, function (e) {
            report("error", "provider: " + (e && e.message || e), lineOf(e), e && e.stack);
            answer(null);
          });
        } catch (e) {
          report("error", "provider: " + (e && e.message || e), lineOf(e), e && e.stack);
          answer(null);
        }
      }
      function cleanDiagnostics(list) {
        return (Array.isArray(list) ? list : []).map(function (x) {
          x = x || {};
          return { line: Number(x.line) || 1, col: Number(x.col || x.column) || 1, message: String(x.message == null ? "" : x.message),
                   severity: String(x.severity || "error").toLowerCase(), source: x.source == null ? undefined : String(x.source),
                   fixes: (Array.isArray(x.fixes) ? x.fixes : []).map(function (f) {
                     f = f || {};
                     return { title: String(f.title || ""), line: f.line == null ? undefined : Number(f.line),
                              text: f.text == null ? undefined : String(f.text), command: String(f.command || ""),
                              args: Array.isArray(f.args) ? f.args.map(String) : [] };
                   }) };
        });
      }

      var idle = {
        version: 2,
        Disposable: Disposable,

        onDidRunFinish: on("run"),
        onDidSave: on("save"),
        onDidChangeText: on("change"),
        onDidChangeActiveEditor: on("active"),
        onDidType: on("type"),
        onDidTapPet: on("pet"),
        // phase 5.1
        onDidOpenFile: on("open"),                 // f(file): a tab of a file opened
        onDidCloseFile: on("close"),               // f(file)
        onDidChangeSelection: on("selection"),     // f({file, line, col, selectedLength})
        onDidRunStart: on("runStart"),             // f({file})
        onDidChangeTheme: on("theme"),             // f({name, kind: "dark" | "light", colors})
        onDidChangeWorkspace: on("workspace"),     // f(folderName)

        window: {
          showInformationMessage: function (m) { fire("notify", [String(m)]); return Promise.resolve(); },
          showWarningMessage: function (m) { fire("notify", [String(m)]); return Promise.resolve(); },
          showErrorMessage: function (m) { fire("notify", [String(m)]); return Promise.resolve(); },
          // showQuickPick(items, placeholder, f(index)) — or showQuickPick(items, {placeHolder}) → Promise of the item
          showQuickPick: function (list, opts, fn) {
            var ph = typeof opts === "string" ? opts : (opts && (opts.placeHolder || opts.placeholder)) || "";
            var arr = Array.isArray(list) ? list.slice() : [];
            return new Promise(function (res) {
              var id = cb(function (i) {
                if (typeof fn === "function") guarded("showQuickPick", fn, [i]);
                res(i == null ? undefined : arr[i]);
              });
              fire("quickPick", [items(arr), String(ph), id]);
            });
          },
          // showInputBox(prompt, value, f(text)) — or showInputBox({prompt, value}) → Promise
          showInputBox: function (prompt, value, fn) {
            var o = prompt && typeof prompt === "object" ? prompt : { prompt: prompt, value: value };
            return new Promise(function (res) {
              var id = cb(function (t) {
                if (typeof fn === "function") guarded("showInputBox", fn, [t]);
                res(t == null ? undefined : t);
              });
              fire("inputBox", [String(o.prompt || ""), String(o.value == null ? "" : o.value), id]);
            });
          },
          setStatusBarItem: function (id, txt, tooltip, command) {
            fire("status", [String(id), String(txt == null ? "" : txt), String(tooltip == null ? "" : tooltip),
                            command == null ? "" : String(command)]);
            return new Disposable(function () { fire("removeStatus", [String(id)]); });
          },
          removeStatusBarItem: function (id) { fire("removeStatus", [String(id)]); },
          confetti: function () { fire("effect", ["confetti"]); },
          effect: function (name) { fire("effect", [String(name)]); },
          showPet: function (emoji, name) { fire("showPet", [String(emoji), name == null ? "" : String(name)]); },
          hidePet: function () { fire("hidePet", []); },
          petSay: function (t) { fire("petSay", [String(t)]); },
          petJump: function () { fire("petJump", []); },
          petReact: function (mood) { fire("petReact", [String(mood)]); },
          petThrowBall: function () { fire("petReact", ["ball"]); },

          // a web panel: createWebviewView(id, {title, location: "sidebar" | "panel", icon: "<SF Symbol>", html})
          createWebviewView: function (id, opts) {
            var api = makeView("web", id, opts);
            id = api.id;
            var html = "";
            api.setHtml = function (h) { html = String(h); fire("setHtml", [id, html]); };
            api.postMessage = function (m) { return call("viewPost", [id, json(m)]); };
            api.onDidReceiveMessage = viewListener(id, "message");
            api.onDidDispose = viewListener(id, "dispose");
            Object.defineProperty(api, "html", { get: function () { return html; }, set: api.setHtml, enumerable: true });
            api.webview = api;                    // like VS Code: view.webview.html = …
            if (opts && opts.html != null) api.setHtml(opts.html);
            return api;
          },
          // like VS Code: a web panel in the editor area (a tab); createWebviewPanel(id, {title, icon, html})
          createWebviewPanel: function (id, opts) {
            var o = {};
            opts = opts || {};
            for (var k in opts) if (Object.prototype.hasOwnProperty.call(opts, k)) o[k] = opts[k];
            o.location = "editor";
            return idle.window.createWebviewView(id, o);
          },
          // an overlay over the app: createOverlay({id, html, area: "window" | "editor" | "center" | "top" | "bottom",
          //   duration: ms (default 4000, 0 = until dispose, max 10 min), opacity: 0…1, interactive, width, height})
          createOverlay: function (opts) {
            opts = opts || {};
            var raw = String(opts.id || ("overlay" + (nextOverlay++)));
            var id = "overlay." + me.id + "." + raw;
            views[id] = { message: [], select: [], dispose: [] };
            fire("createOverlay", [raw, String(opts.area || "window"), opts.duration == null ? 4000 : Number(opts.duration) || 0,
                                   opts.opacity == null ? 1 : Number(opts.opacity), !!opts.interactive,
                                   Number(opts.width) || 0, Number(opts.height) || 0, String(opts.html == null ? "" : opts.html)]);
            var api = {
              id: id,
              setHtml: function (h) { fire("setHtml", [id, String(h)]); },
              postMessage: function (m) { return call("viewPost", [id, json(m)]); },
              onDidReceiveMessage: viewListener(id, "message"),
              onDidDispose: viewListener(id, "dispose"),
              dispose: function () { if (views[id]) { delete views[id]; fire("disposeOverlay", [id]); } }
            };
            subscriptions.push(new Disposable(api.dispose));
            return api;
          },
          // the colors of the theme: {name, kind, colors: {editor, foreground, accent, sideBar, panel, border, error, warning}}
          activeTheme: function () { return call("theme", []); },
          // the background of the status bar (hex color; null = the theme's color again); the text turns white or black
          setStatusBarColor: function (c) { return call("setStatusBarColor", [c == null ? "" : String(c)]).then(function () {}); },
          // a native tree: createTreeView(id, {title, location, icon, items}); items: [{id, label, description, icon,
          // tooltip, command, collapsed, children}]
          createTreeView: function (id, opts) {
            var api = makeView("tree", id, opts);
            id = api.id;
            api.setItems = function (items) { fire("setTreeItems", [id, cleanItems(items, 0)]); };
            api.onDidSelect = viewListener(id, "select");
            if (opts && opts.items) api.setItems(opts.items);
            return api;
          },
          // a button: addButton({id, location: "editor" | "view:<view id>", icon, tooltip, command, language}) → Disposable
          addButton: function (o) {
            o = o || {};
            var id = String(o.id || o.command || "");
            fire("addButton", [id, String(o.location || "editor"), String(o.icon || ""), String(o.tooltip || o.title || id),
                               String(o.command || ""), String(o.language || "")]);
            var d = new Disposable(function () { fire("removeButton", [id]); });
            subscriptions.push(d);
            return d;
          },
          // a channel of the OUTPUT panel
          createOutputChannel: function (name) {
            name = String(name);
            return {
              name: name,
              append: function (t) { fire("outputAppend", [name, String(t)]); },
              appendLine: function (t) { fire("outputAppend", [name, String(t)]); },
              clear: function () { fire("outputClear", [name]); },
              show: function () { fire("outputShow", [name]); },
              hide: function () {},
              dispose: function () { fire("outputDispose", [name]); }
            };
          }
        },

        // the editor: problems, completion, hover, formatter
        languages: {
          // createDiagnosticCollection(name) → set(file, [{line, col, message, severity: "error" | "warning" | "info",
          //   fixes: [{title, line, text} | {title, command, args}]}]), delete(file), clear(), dispose()
          createDiagnosticCollection: function (name) {
            name = String(name || "");
            var api = {
              name: name,
              set: function (file, list) { fire("setDiagnostics", [name, String(file), cleanDiagnostics(list)]); },
              delete: function (file) { fire("clearDiagnostics", [name, String(file)]); },
              clear: function () { fire("clearDiagnostics", [name, ""]); },
              dispose: function () { fire("clearDiagnostics", [name, ""]); }
            };
            subscriptions.push(new Disposable(api.dispose));
            return api;
          },
          // f({file, line, col, prefix, lineText, language}) → [{label, insertText, detail, documentation, kind}]
          registerCompletionItemProvider: function (languages, p) { return provider("completion", languages, p, "provideCompletionItems"); },
          // f({file, word, line, col, lineText, language}) → "text (Markdown)"
          registerHoverProvider: function (languages, p) { return provider("hover", languages, p, "provideHover"); },
          // f({file, text, language, tabSize}) → the new text
          registerDocumentFormattingProvider: function (languages, p) { return provider("format", languages, p, "provideDocumentFormatting"); },
          // f({file, text, language}) → [{name, kind, line, detail, children}]  (Outline, Go to Symbol in Editor)
          registerDocumentSymbolProvider: function (languages, p) { return provider("symbols", languages, p, "provideDocumentSymbols"); },
          // f({file, word, line, col, lineText, language}) → {file, line} (or null)  (Go to Definition)
          registerDefinitionProvider: function (languages, p) { return provider("definition", languages, p, "provideDefinition"); },
          // f({file, text, language}) → [{line, title, command, args}]  (links at the end of the lines)
          registerCodeLensProvider: function (languages, p) { return provider("codelens", languages, p, "provideCodeLenses"); },
          // asks the symbol and CodeLens providers again for the open file (e.g. after the results of a test run)
          refresh: function () { fire("refreshProviders", []); }
        },

        // menu items: addItem({id, location: "editor/more" | "explorer/context" | "view:<view id>", title, command, files}) → Disposable
        // files: ["pdf", "docx"] = only on these files ("folder" = also on folders); without it: on every file
        // (the command gets the file: the active one, or the long-pressed one in the Explorer)
        menus: {
          addItem: function (o) {
            o = o || {};
            var id = String(o.id || o.command || "");
            fire("addMenuItem", [id, String(o.location || "editor/more"), String(o.title || id), String(o.command || ""),
                                 [].concat(o.files || []).map(String)]);
            var d = new Disposable(function () { fire("removeMenuItem", [id]); });
            subscriptions.push(d);
            return d;
          }
        },

        // the text of a picture or of a page of a PDF (scanned), read on the iPad: recognizeText(path, {page: 0}) →
        // Promise of {lines: [{text, x, y, w, h}], width, height} (points from the top left)
        vision: {
          recognizeText: function (path, o) { return call("recognizeText", [String(path), o || {}]); }
        },
        // what is said in an audio or video file: transcribe(path, {language: "it-IT"}) → Promise of {text}
        speech: {
          transcribe: function (path, o) { return call("transcribe", [String(path), o || {}]); }
        },

        // phase 6 build B: the user's Python and the tests of the folder (run needs // @permission python)
        python: {
          // run(code) → Promise of {output, result, error, errorName, line}: in its own variables (kept between calls)
          run: function (code) { return call("pythonRun", [String(code == null ? "" : code)]); }
        },
        tests: {
          // [{id, name, file, line, kind, state, outcome, duration, message, errorLine, errorFile, output}]
          list: function () { return call("testsList", []); },
          // run(ids?, {coverage, debug}) → Promise of the results when the run ends (like results())
          run: function (ids, opts) {
            var a = ids == null ? [] : (Array.isArray(ids) ? ids : [ids]);
            opts = opts || {};
            return call("testsRun", [a.map(String), opts.debug ? "debug" : (opts.coverage ? "coverage" : "run")]);
          },
          // {running, kind, engine, passed, failed, errored, skipped, duration, notice, tests: [...]}
          results: function () { return call("testsResults", []); },
          // {engine, percent, covered, total, files: {path: {percent, covered: [lines], missing: [lines]}}}
          coverage: function () { return call("testsCoverage", []); },
          onDidFinishRun: on("testsFinished")      // f(results): every run of the Testing view (also the user's)
        },

        config: {
          get: function (key) { return config[key]; },
          onDidChange: on("config")
        },

        focus: {
          name: function () { return state.focus || ""; },
          onDidChange: on("focus")
        },

        text: {
          misspelled: function (t, lang) {
            return fresh("misspelled", [String(t), lang == null ? "" : String(lang)], function () { return []; });
          },
          misspelledAsync: function (t, lang) { return call("misspelled", [String(t), lang == null ? "" : String(lang)]); }
        },

        commands: {
          // registerCommand(id, title, f) or registerCommand(id, f) → Disposable
          registerCommand: function (id, title, fn) {
            if (typeof title === "function") { fn = title; title = id; }
            id = String(id);
            commands[id] = fn;
            fire("registerCommand", [id, String(title)]);
            var d = new Disposable(function () {
              if (commands[id] === fn) { delete commands[id]; fire("unregisterCommand", [id]); }
            });
            subscriptions.push(d);
            return d;
          },
          executeCommand: function (id) {
            id = String(id);
            if (commands[id]) return Promise.resolve(guarded(id, commands[id], []));
            return call("executeCommand", [id]);
          }
        },

        editor: {
          getText: function () {
            return fresh("getText", [], function () { return state.text == null ? "" : state.text; });
          },
          getFileName: function () { return state.file || ""; },
          getLanguage: function () { return state.lang || ""; },
          setText: function (t) { state.text = String(t); change("setText", [String(t)]); },
          insertText: function (t) { change("insertText", [String(t)]); },
          getSelection: function () { return fresh("getSelection", [], function () { return state.selection || ""; }); },
          getCursorLine: function () { return fresh("getCursorLine", [], function () { return state.cursorLine || 1; }); },
          replaceSelection: function (t) { change("replaceSelection", [String(t)]); },
          goToLine: function (n) { fire("goToLine", [Number(n) || 1]); },
          setDecorations: function (file, list) {
            var clean = (Array.isArray(list) ? list : []).map(function (d) {
              return { line: Number(d && d.line) || 0, text: String(d && d.text != null ? d.text : ""),
                       color: d && d.color ? String(d.color) : "" };
            });
            fire("setDecorations", [String(file), clean]);
          },
          open: function (path, line) { fire("open", [String(path), Number(line) || 0]); },
          // phase 5.1: precise changes and selections (lines and columns from 1; endCol is exclusive)
          edit: function (edits, file) {
            var list = (Array.isArray(edits) ? edits : [edits]).map(function (e) {
              e = e || {};
              var line = Number(e.line) || 1, col = Number(e.col || e.column) || 1;
              return { line: line, col: col, endLine: e.endLine == null ? line : Number(e.endLine) || line,
                       endCol: e.endCol == null ? col : Number(e.endCol) || col, text: e.text == null ? "" : String(e.text) };
            });
            return call("edit", [file == null ? "" : String(file), list]).then(function () {});
          },
          getSelections: function () { return call("getSelections", []); },
          setSelection: function (r) {
            r = r || {};
            return call("setSelection", [{ line: Number(r.line) || 1, col: Number(r.col || r.column) || 1,
                                           endLine: r.endLine == null ? undefined : Number(r.endLine),
                                           endCol: r.endCol == null ? undefined : Number(r.endCol) }]).then(function () {});
          },
          // ranges tinted behind the text: [{line, col, endLine, endCol, color (hex, e.g. #FFD33D), alpha}] ([] removes them)
          setHighlights: function (file, list) {
            var clean = (Array.isArray(list) ? list : []).map(function (h) {
              h = h || {};
              var line = Number(h.line) || 1, col = Number(h.col || h.column) || 1;
              return { line: line, col: col, endLine: h.endLine == null ? line : Number(h.endLine) || line,
                       endCol: h.endCol == null ? col + 1 : Number(h.endCol) || col + 1,
                       color: h.color ? String(h.color) : "", alpha: h.alpha == null ? 0.3 : Number(h.alpha) };
            });
            fire("setHighlights", [String(file), clean]);
          },
          // new (Promises)
          text: function () { return call("getText", []); },
          selection: function () { return call("getSelection", []); },
          cursorLine: function () { return call("getCursorLine", []); }
        },

        workspace: {
          files: function () { return (state.files || []).slice(); },
          read: function (p) { return fresh("read", [String(p)], function () { return ""; }); },
          name: function () { return state.folder || ""; },
          // new (Promises)
          readFile: function (p) { return call("read", [String(p)]); },
          // every file of the folder (PDFs, images… too); listFiles({text: true}) = only the text files
          listFiles: function (o) { return call("files", o && o.text ? [{text: true}] : []); },
          exists: function (p) { return call("exists", [String(p)]); },
          // they need "// @permission files.write"; deleteFile asks the user every time
          writeFile: function (p, t) { return call("writeFile", [String(p), t == null ? "" : String(t)]); },
          createFile: function (p, t) { return call("createFile", [String(p), t == null ? "" : String(t)]); },
          rename: function (from, to) { return call("rename", [String(from), String(to)]); },
          createFolder: function (p) { return call("createFolder", [String(p)]); },
          deleteFile: function (p) { return call("deleteFile", [String(p)]); },
          deleteFolder: function (p) { return call("deleteFile", [String(p)]); },        // a folder too (the user confirms)
          delete: function (p) { return call("deleteFile", [String(p)]); },
          copy: function (from, to) { return call("copy", [String(from), String(to)]); },
          // {type: "file" | "folder", size, modified (ms), text, open}
          stat: function (p) { return call("stat", [String(p)]); },
          // → base64 of the whole file (max 50 MB), or of a piece: readBinary(p, {offset, length}) (any size, 16 MB a time)
          readBinary: function (p, o) {
            return o && (o.offset != null || o.length != null)
              ? call("readBinary", [String(p), Number(o.offset || 0), Number(o.length == null ? 16777216 : o.length)])
              : call("readBinary", [String(p)]);
          },
          writeBinary: function (p, b64) { return call("writeBinary", [String(p), String(b64 == null ? "" : b64)]); },
          // f({created: [...], deleted: [...], changed: [...]}) — changed: files saved
          onDidChangeFiles: on("files")
        },

        audio: {
          play: function (s) { fire("play", [String(s)]); },
          playFile: function (p) { fire("playFile", [String(p)]); },
          hasFile: function (p) { return !!fresh("hasFile", [String(p)], function () { return false; }); },
          hasFileAsync: function (p) { return call("hasFile", [String(p)]); },
          speak: function (t, lang) { fire("speak", [String(t), lang == null ? "" : String(lang)]); }
        },

        haptic: function (kind) { fire("haptic", [String(kind || "success")]); },

        // values kept in the Keychain, only for this extension (API keys, tokens): never in the code or in storage
        secrets: {
          get: function (k) { return call("secretGet", [String(k)]).then(function (v) { return v == null ? undefined : v; }); },
          set: function (k, v) { return call("secretSet", [String(k), v == null ? "" : String(v)]).then(function () {}); },
          delete: function (k) { return call("secretDelete", [String(k)]).then(function () {}); },
          keys: function () { return call("secretKeys", []); },
          // a field typed only by the user (the AI can't fill it); the value is saved under k → Promise of it (or undefined)
          ask: function (k, prompt) {
            return call("secretAsk", [String(k), prompt == null ? "" : String(prompt)]).then(function (v) { return v == null ? undefined : v; });
          }
        },

        storage: {
          get: function (k) { k = String(k); return storage[k] == null ? "" : storage[k]; },
          set: function (k, v) { k = String(k); v = v == null ? "" : String(v); storage[k] = v; fire("storageSet", [k, v]); }
        },

        setTimeout: function (f, ms) { return setTimeout(function () { guarded("setTimeout", f); }, ms || 0); },
        setInterval: function (f, ms) { return setInterval(function () { guarded("setInterval", f); }, ms || 0); },
        clearTimer: function (id) { clearTimeout(id); clearInterval(id); }
      };
      idle._timer = function (f, ms, repeats) { return repeats ? idle.setInterval(f, ms) : idle.setTimeout(f, ms); };
      lock(G, "idle", idle);

      // MARK: messages from the page

      function applyState(s) {
        if (!s || typeof s !== "object") return;
        for (var k in s) if (Object.prototype.hasOwnProperty.call(s, k)) state[k] = s[k];
      }

      function start(d) {
        me.id = String(d.id); me.name = String(d.name); me.token = String(d.token); me.extURL = String(d.extURL);
        allow = (d.allow || []).map(function (a) { return String(a).toLowerCase(); });
        config = d.config || {}; storage = d.storage || {};
        applyState(d.state);
        try { syncOK = sync("ping", []) === "pong"; } catch (e) { syncOK = false; }
        guardNetwork();
        try { origImport.call(G, me.extURL); }
        catch (e) {
          report("error", "The extension has an error: " + (e && e.message || e), lineOf(e) || Number(e && e.line) || 0, e && e.stack);
          post({ t: "ready", sync: syncOK });
          return;
        }
        post({ t: "ready", sync: syncOK });
        var context = { subscriptions: subscriptions, extensionId: me.id, extensionName: me.name };
        if (typeof G.activate === "function") guarded("activate", G.activate, [idle, context]);
        else report("error", "The extension has no function activate(idle).", 0, "");
      }

      function deactivate() {
        var finish = function () {
          subscriptions.slice().forEach(function (d) { try { d.dispose(); } catch (e) {} });
          post({ t: "deactivated" });
        };
        if (typeof G.deactivate === "function") {
          var r = guarded("deactivate", G.deactivate, []);
          if (r && typeof r.then === "function") { r.then(finish, finish); return; }
        }
        finish();
      }

      G.onmessage = function (e) {
        var d = e.data;
        if (!d || typeof d !== "object") return;
        switch (d.t) {
        case "init": start(d); break;
        case "ping": post({ t: "pong" }); break;
        case "reply":
          var p = pending[d.rid];
          if (p) { delete pending[d.rid]; if (d.ok) p.res(d.value); else p.rej(new Error(d.error)); }
          break;
        case "event":
          applyState(d.state);
          if (d.config) config = d.config;
          (listeners[d.name] || []).slice().forEach(function (fn) { guarded("on " + d.name, fn, [d.arg]); });
          break;
        case "state": applyState(d.state); if (d.config) config = d.config; break;
        case "command":
          if (commands[d.id]) guarded(String(d.id), commands[d.id], Array.isArray(d.args) ? d.args : []);
          break;
        case "provide": provide(d); break;
        case "viewEvent":
          var v = views[d.view];
          if (!v) break;
          if (d.kind === "message") v.message.slice().forEach(function (fn) { guarded("onDidReceiveMessage", fn, [d.msg]); });
          if (d.kind === "select") v.select.slice().forEach(function (fn) { guarded("onDidSelect", fn, [d.item]); });
          if (d.kind === "dispose") {
            delete views[d.view];
            (v.dispose || []).slice().forEach(function (fn) { guarded("onDidDispose", fn, []); });
          }
          break;
        case "cb":
          var f = callbacks[d.cb];
          if (f) { delete callbacks[d.cb]; guarded("callback", f, [d.value]); }
          break;
        case "deactivate": deactivate(); break;
        }
      };
      G.addEventListener("unhandledrejection", function (e) {
        var r = e.reason;
        report("error", "Unhandled promise rejection: " + (r && r.message || r), lineOf(r), r && r.stack);
      });
    })();
    """#
}
