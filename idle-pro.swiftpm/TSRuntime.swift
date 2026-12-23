// TypeScript (fase 7, build C): the official compiler (typescript 6.0.3 — the last one written in JavaScript;
// 7.x is the native Go port — Apache 2.0, © Microsoft) runs in the page of Python, offline.
// Assets › TypeScript = typescript.tar.gz (≈ 2 MB): typescript.js + the lib.*.d.ts (ES2023, DOM, decorators)
// + idle.d.ts (process, require, module of our runner). Served by PyodideScheme as pyapp://localhost/ts/…,
// with the page code below (host.js), loaded the first time a .ts runs.
//   ▶ Run / tsx / ts-node / node file.ts → types checked like tsc (strict, tsconfig.json of the folder if there is
//   one: only compilerOptions), errors like tsc (file:line:col - error TSxxxx + the line with ~~~) and no run;
//   otherwise the JS (CommonJS, in memory) runs with the JavaScript runner: import between the .ts / .js / .json
//   files of the folder, runtime errors on the line of the .ts (source maps).
//   tsc [files] [--noEmit] → the .js written next to the .ts (or in outDir of tsconfig.json), like real tsc.

import Foundation
import UIKit

enum TSHost {
    static let version = "6.0.3"
    static let exts: Set<String> = ["ts", "mts", "cts"]

    static func isTS(_ name: String) -> Bool {
        let n = name.lowercased()
        return exts.contains(Workspace.ext(n)) && !n.hasSuffix(".d.ts")
    }

    // pyapp://localhost/ts/<name>
    static func file(_ name: String) -> (Data, String)? {
        switch name {
        case "host.js": return (Data(hostJS.utf8), "text/javascript; charset=utf-8")
        case "typescript.tar.gz":
            guard let d = NSDataAsset(name: "TypeScript")?.data else { return nil }
            return (d, "application/gzip")
        default: return nil
        }
    }

    static let hostJS = #"""
// Idle Pro — TypeScript in the page of Python (served as pyapp://localhost/ts/host.js).
// The official compiler (typescript.js 6.0.3, Apache 2.0) and its lib.*.d.ts come from the app
// (Assets › TypeScript, typescript.tar.gz), unpacked once in memory.
(function (G) {
  "use strict";
  const T = G.idleTS = {};
  let tsLib = null;            // name → text of the .d.ts files
  let loading = null;
  T.version = "6.0.3";

  function untar(buf) {
    const out = {};
    const dec = new TextDecoder();
    const field = function (o, n) { let e = o; while (e < o + n && buf[e] !== 0) e++; return dec.decode(buf.subarray(o, e)); };
    let p = 0;
    while (p + 512 <= buf.length && buf[p] !== 0) {
      const name = field(p, 100);
      const size = parseInt(field(p + 124, 12).trim() || "0", 8);
      const type = String.fromCharCode(buf[p + 156] || 48);
      p += 512;
      if (type === "0" || type === "\0") out[name.replace(/^\.\//, "")] = buf.subarray(p, p + size);
      p += Math.ceil(size / 512) * 512;
    }
    return out;
  }

  // loads the compiler the first time (≈ 1 s), then it stays in the page
  T.load = function (url) {
    if (G.ts && tsLib) return Promise.resolve();
    if (loading) return loading;
    loading = (async function () {
      const r = await fetch(url || "pyapp://localhost/ts/typescript.tar.gz");
      if (!r.ok) throw new Error("the TypeScript compiler isn't in the app (" + r.status + ")");
      const gz = new Response(r.body.pipeThrough(new DecompressionStream("gzip")));
      const files = untar(new Uint8Array(await gz.arrayBuffer()));
      const dec = new TextDecoder();
      tsLib = {};
      for (const n in files) if (n.endsWith(".d.ts")) tsLib[n] = dec.decode(files[n]);
      const src = dec.decode(files["typescript.js"]);
      (0, eval)(src + "\n//# sourceURL=typescript.js");
      if (!G.ts) throw new Error("the TypeScript compiler didn't start");
    })();
    loading.catch(function () { loading = null; });
    return loading;
  };
  T.setForNode = function (ts, lib) { G.ts = ts; tsLib = lib; };

  const ROOT = "/ws/";
  T.isTS = function (p) { return /\.(ts|mts|cts)$/.test(p) && !/\.d\.ts$/.test(p); };

  // tsconfig.json of the folder (only compilerOptions), with what the runner needs on top
  const OUT = "/__out/";
  // the tsconfig.json nearest to the file (its folder, then up), like tsc
  function configOf(files, entry) {
    let d = entry && entry.indexOf("/") >= 0 ? entry.slice(0, entry.lastIndexOf("/")) : "";
    for (;;) {
      const p = d ? d + "/tsconfig.json" : "tsconfig.json";
      if (files[p] !== undefined) return files[p];
      if (!d) return undefined;
      d = d.indexOf("/") >= 0 ? d.slice(0, d.lastIndexOf("/")) : "";
    }
  }
  function options(files, diags, forRun, entry) {
    const ts = G.ts;
    let user = {};
    const cfg = configOf(files, entry);
    if (cfg !== undefined) {
      const j = ts.parseConfigFileTextToJson("tsconfig.json", cfg);
      if (j.error) diags.push(j.error);
      else {
        const c = ts.convertCompilerOptionsFromJson((j.config && j.config.compilerOptions) || {}, ROOT);
        user = c.options; diags.push.apply(diags, c.errors);
      }
    }
    const o = Object.assign({ target: ts.ScriptTarget.ES2022, strict: true, esModuleInterop: true,
                              skipLibCheck: true, forceConsistentCasingInFileNames: true }, user);
    o.module = ts.ModuleKind.CommonJS;
    delete o.moduleResolution;
    o.lib = (user.lib && user.lib.length) ? user.lib : ["lib.es2023.d.ts", "lib.dom.d.ts", "lib.dom.iterable.d.ts"];
    o.types = [];
    o.noEmit = false; o.noEmitOnError = false;
    o.inlineSourceMap = false; o.inlineSources = false;
    o.composite = false; o.incremental = false; o.outFile = undefined; o.emitDeclarationOnly = false;
    if (forRun) {
      // the JS stays in memory: outDir keeps the .js of the folder (allowJs) from being "overwritten"
      o.sourceMap = true; o.declaration = false; o.declarationMap = false;
      o.outDir = OUT; o.rootDir = ROOT; o.allowJs = true; o.checkJs = !!user.checkJs;
    } else {
      o.sourceMap = !!user.sourceMap; o.allowJs = !!(user.allowJs && user.outDir);
    }
    o.newLine = ts.NewLineKind.LineFeed;
    return o;
  }

  const libCache = {};          // the lib.*.d.ts parsed once (lib.dom is big)
  function host(files, opts, out) {
    const ts = G.ts;
    const cache = {};
    function text(f) {
      if (f.startsWith(ROOT)) { const r = files[f.slice(ROOT.length)]; return r === undefined ? undefined : r; }
      const n = f.slice(f.lastIndexOf("/") + 1);
      if (f.startsWith("/lib/") || n === "idle.d.ts") return tsLib[n];
      return undefined;
    }
    return {
      getSourceFile: function (f, lang) {
        if (cache[f]) return cache[f];
        const isLib = !f.startsWith(ROOT);
        const key = f + "|" + (typeof lang === "object" ? lang.languageVersion : lang);
        if (isLib && libCache[key]) return libCache[key];
        const t = text(f);
        if (t === undefined) return undefined;
        const sf = ts.createSourceFile(f, t, lang, true);
        if (isLib) libCache[key] = sf;
        return (cache[f] = sf);
      },
      getDefaultLibFileName: function () { return "/lib/lib.d.ts"; },
      getDefaultLibLocation: function () { return "/lib"; },
      writeFile: function (f, t) { out[f] = t; },
      getCurrentDirectory: function () { return ROOT; },
      getDirectories: function () { return []; },
      fileExists: function (f) { return text(f) !== undefined; },
      readFile: function (f) { return text(f); },
      directoryExists: function (d) {
        if (d === "/lib" || d === ROOT.slice(0, -1)) return true;
        if (!d.startsWith(ROOT)) return false;
        const pre = d.slice(ROOT.length).replace(/\/$/, "") + "/";
        return Object.keys(files).some(function (k) { return k.startsWith(pre); });
      },
      getCanonicalFileName: function (f) { return f; },
      useCaseSensitiveFileNames: function () { return true; },
      getNewLine: function () { return "\n"; },
      realpath: function (f) { return f; }
    };
  }

  // one diagnostic like tsc --pretty false, plus the line with a caret (like tsc's code frame)
  function fmt(d) {
    const ts = G.ts;
    const msg = ts.flattenDiagnosticMessageText(d.messageText, "\n");
    const cat = d.category === ts.DiagnosticCategory.Error ? "error" : (d.category === ts.DiagnosticCategory.Warning ? "warning" : "message");
    if (!d.file) return { file: "", line: 0, col: 0, error: cat === "error", text: cat + " TS" + d.code + ": " + msg, message: msg };
    const pc = d.file.getLineAndCharacterOfPosition(d.start || 0);
    const rel = d.file.fileName.startsWith(ROOT) ? d.file.fileName.slice(ROOT.length) : d.file.fileName;
    const lines = d.file.text.split("\n");
    const src = (lines[pc.line] || "").replace(/\r$/, "");
    const len = Math.max(1, Math.min(d.length || 1, src.length - pc.character));
    const frame = String(pc.line + 1).padStart(4) + " | " + src + "\n" + "     | " + " ".repeat(pc.character) + "~".repeat(len);
    return { file: rel, line: pc.line + 1, col: pc.character + 1, error: cat === "error",
             text: rel + ":" + (pc.line + 1) + ":" + (pc.character + 1) + " - " + cat + " TS" + d.code + ": " + msg + "\n\n" + frame + "\n",
             message: msg };
  }

  // "Found 2 errors in the same file, starting at: a.ts:3" like tsc
  function summary(list) {
    const errs = list.filter(function (d) { return d.error; }).sort(function (a, b) { return (a.file ? 0 : 1) - (b.file ? 0 : 1); });
    if (errs.length === 0) return "";
    const filesSet = [];
    errs.forEach(function (d) { if (d.file && filesSet.indexOf(d.file) < 0) filesSet.push(d.file); });
    const n = errs.length, s = n === 1 ? "" : "s";
    if (filesSet.length <= 1) {
      return n === 1 ? "Found 1 error" + (errs[0].file ? " in " + errs[0].file + ":" + errs[0].line : "") + "."
                     : "Found " + n + " errors in the same file, starting at: " + errs[0].file + ":" + errs[0].line;
    }
    return "Found " + n + " error" + s + " in " + filesSet.length + " files.";
  }

  T.summaryOf = function (list) { return summary(list); };

  // Base64 VLQ of source maps → for each line of the JS, the line of the TS (1-based)
  const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  function lineMap(mapText) {
    const m = JSON.parse(mapText);
    const res = [0];
    let src = 0;
    const segsOf = m.mappings.split(";");
    for (let g = 0; g < segsOf.length; g++) {
      let best = 0;
      const segs = segsOf[g].split(",");
      for (let k = 0; k < segs.length; k++) {
        const s = segs[k];
        if (!s) continue;
        const vals = [];
        let v = 0, shift = 0;
        for (let i = 0; i < s.length; i++) {
          let d = B64.indexOf(s[i]);
          const cont = d & 32; d &= 31;
          v += d << shift;
          if (cont) shift += 5;
          else { vals.push(v & 1 ? -(v >> 1) : v >> 1); v = 0; shift = 0; }
        }
        if (vals.length >= 4) { src += vals[2]; if (!best) best = src + 1; }
      }
      res.push(best);
    }
    // a JS line without a mapping takes the one before
    for (let i = 1; i < res.length; i++) if (!res[i]) res[i] = res[i - 1];
    return res;
  }

  // Checks the types of the program that starts at entry (and of what it imports) and makes the JS.
  // all: every .ts of the folder (tsc without a file). Returns {diags, summary, modules, maps}
  T.compile = function (files, entry, all) {
    const ts = G.ts;
    const pre = [];
    const opts = options(files, pre, true, entry);
    const out = {};
    const roots = all ? Object.keys(files).filter(T.isTS).map(function (k) { return ROOT + k; }) : [ROOT + entry];
    roots.push("/lib/idle.d.ts");
    const program = ts.createProgram(roots, opts, host(files, opts, out));
    const diags = pre.concat(ts.getPreEmitDiagnostics(program)).map(fmt);
    const emit = program.emit();
    emit.diagnostics.forEach(function (d) { diags.push(fmt(d)); });
    const modules = {}, maps = {};
    program.getSourceFiles().forEach(function (sf) {
      if (sf.isDeclarationFile || !sf.fileName.startsWith(ROOT)) return;
      const rel = sf.fileName.slice(ROOT.length);
      const js = OUT + rel.replace(/\.(m|c)?(ts|js)$/, function (x, a) { return "." + (a || "") + "js"; });
      if (out[js] === undefined) return;
      modules[rel] = out[js].replace(/\n\/\/# sourceMappingURL=.*$/, "");
      maps[rel] = out[js + ".map"] ? lineMap(out[js + ".map"]) : null;
    });
    return { diags: diags, summary: summary(diags), modules: modules, maps: maps,
             errors: diags.filter(function (d) { return d.error; }).length };
  };

  // tsc file.ts: the .js files written next to the .ts (what real tsc does without outDir)
  T.emitFiles = function (files, entry, all) {
    const ts = G.ts;
    const pre = [];
    const opts = options(files, pre, false, entry);
    const out = {};
    const roots = all ? Object.keys(files).filter(T.isTS).map(function (k) { return ROOT + k; }) : [ROOT + entry];
    roots.push("/lib/idle.d.ts");
    const program = ts.createProgram(roots, opts, host(files, opts, out));
    const diags = pre.concat(ts.getPreEmitDiagnostics(program)).map(fmt);
    program.emit();
    const written = {};
    for (const f in out) if (f.startsWith(ROOT) && f.endsWith("js")) written[f.slice(ROOT.length)] = out[f];
    return { diags: diags, summary: summary(diags), written: written,
             errors: diags.filter(function (d) { return d.error; }).length };
  };
})(typeof globalThis !== "undefined" ? globalThis : this);

// In the page of Python: Run on a .ts file and tsc in the terminal (post / runJS are the page's)
(function (G) {
  "use strict";
  const T = G.idleTS;
  function report(r) {
    r.diags.forEach(function (d) { G.post(d.error ? "err" : "out", d.text); });
    if (r.errors > 0) {
      G.post("err", r.summary);
      const first = r.diags.find(function (d) { return d.error && d.file; });
      if (first) G.post("errat", JSON.stringify([first.file, first.line, first.message]));
    }
  }
  async function ready() {
    if (!G.ts) {
      const t0 = Date.now();
      await T.load();
      const ms = Date.now() - t0;
      if (ms > 400) G.post("info", "TypeScript " + T.version + " loaded (" + (ms / 1000).toFixed(1) + " s)");
    }
  }
  // ▶ Run, tsx / ts-node / node file.ts: types checked like tsc, then the JS runs (not if there are errors)
  G.runTS = async function (files, dir, entry, name, more) {
    try {
      await ready();
      const map = JSON.parse(files);
      const r = T.compile(map, entry, false);
      report(r);
      if (r.errors > 0) {
        G.post("info", "The program didn't run: fix the type errors (or add // @ts-nocheck at the top of the file)");
        G.post("done", "");
        return;
      }
      // more: the debugger
      G.runJS(r.modules[entry] || "", files, dir, name, Object.assign(more || {}, { modules: r.modules, maps: r.maps, entry: entry }));
    } catch (e) {
      G.post("err", "TypeScript: " + String((e && e.message) || e));
      G.post("done", "");
    }
  };
  // tsc [files…] [--noEmit]: no files = every .ts of the folder; the .js go next to the .ts like real tsc
  G.runTSC = async function (files, entries, noEmit) {
    try {
      await ready();
      const map = JSON.parse(files);
      const all = entries.length === 0;
      let r = null;
      const written = {};
      const list = all ? [""] : entries;
      for (let i = 0; i < list.length; i++) {
        const one = noEmit ? T.compile(map, list[i], all) : T.emitFiles(map, list[i], all);
        if (!r) r = { diags: [], errors: 0 };
        one.diags.forEach(function (d) {
          if (!r.diags.some(function (x) { return x.text === d.text; })) r.diags.push(d);
        });
        if (one.written) Object.assign(written, one.written);
      }
      r.errors = r.diags.filter(function (d) { return d.error; }).length;
      r.summary = r.errors ? T.summaryOf(r.diags) : "";
      report(r);
      if (!noEmit && Object.keys(written).length) G.post("files", JSON.stringify(written));
    } catch (e) {
      G.post("err", "tsc: " + String((e && e.message) || e));
    }
    G.post("done", "");
  };
})(typeof globalThis !== "undefined" ? globalThis : this);
"""#
}

// MARK: - Run and the terminal commands

extension ContentView {
    // ▶ Run on a .ts file: what VS Code's Code Runner types (ts-node file.ts)
    func runTSFile(_ n: String, extra: TerminalSession? = nil, echo: Bool = true) {
        if extra == nil { revealTerminal() }
        ws.flush()
        if echo {
            let cmd = "ts-node \(shellCwd)/\(n)"
            if let e = extra { e.write(localPrompt(e) + cmd, .cmd) } else { echoCommand(cmd) }
        }
        if extra == nil { terminalTitle = "ts-node" } else { extra?.runTitle = "ts-node" }
        CodingStats.shared.addRun()
        let runner: PythonRunner = extra.map { terms.runner(for: $0) } ?? py
        ws.loadTextFiles(forFile: n) { files in runner.runTS(name: n, files: files) }
    }

    // a path typed in the terminal → a file of the folder (nil: the error is printed)
    func shellFile(_ cmd: String, _ a: String, _ out: ShellOut) -> String? {
        var rel = a
        if rel.hasPrefix(shellCwd + "/") { rel = String(rel.dropFirst(shellCwd.count + 1)) }
        while rel.hasPrefix("./") { rel = String(rel.dropFirst(2)) }
        guard ws.names.contains(rel) else {
            out.log("\(cmd): error: no such file or directory: '\(a)'", .err)
            return nil
        }
        return rel
    }

    // node / tsx / ts-node file [args] (npx in front is ignored)
    func shellNode(_ cmd: String, _ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        if args.first == "--version" || args.first == "-v" {
            out.log(cmd == "node" ? "v22.0.0 (Idle Pro: JavaScript without Node.js)" : "tsx · TypeScript \(TSHost.version) (Idle Pro)", .out)
            return
        }
        guard let a = args.first(where: { !$0.hasPrefix("-") }) else {
            out.log("\(cmd): give a file to run, like \(cmd) main.\(cmd == "node" ? "js" : "ts")", .out)
            return
        }
        guard let rel = shellFile(cmd, a, out) else { return }
        if TSHost.isTS(rel) { runTSFile(rel, extra: extra, echo: false); return }
        guard ["js", "mjs", "cjs"].contains(Workspace.ext(rel)) else {
            out.log("\(cmd): \(a) isn't a JavaScript or TypeScript file", .err)
            return
        }
        ws.flush()
        if extra == nil { terminalTitle = "node" } else { extra?.runTitle = "node" }
        CodingStats.shared.addRun()
        let runner: PythonRunner = extra.map { terms.runner(for: $0) } ?? py
        let code = ws.content(of: rel)
        // a .js just written (by tsc, Python…) may not be in the editor's memory yet: the text read now wins
        ws.loadTextFiles(forFile: rel) { files in runner.runScript(files[rel] ?? code, name: rel, language: .javascript, files: files) }
    }

    // tsc [files…] [--noEmit] · tsc --version · tsc --init
    func shellTSC(_ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        if args.contains("--version") || args.contains("-v") {
            out.log("Version \(TSHost.version)", .out)
            return
        }
        if args.contains("--init") {
            let at = (terms.here.isEmpty ? "" : terms.here + "/") + "tsconfig.json"
            guard !ws.names.contains(at) else {
                out.log("error TS5054: A 'tsconfig.json' file is already defined at: '\(shellCwd)/\(at)'.", .err)
                return
            }
            let cfg = """
            {
              "compilerOptions": {
                "target": "es2022",
                "module": "commonjs",
                "strict": true,
                "esModuleInterop": true,
                "skipLibCheck": true,
                "forceConsistentCasingInFileNames": true
              }
            }

            """
            ws.applyPythonWrites([at: cfg])
            out.log("Created a new tsconfig.json", .out)
            return
        }
        var entries: [String] = []
        for a in args where !a.hasPrefix("-") {
            guard let rel = shellFile("tsc", a, out) else { return }
            guard TSHost.isTS(rel) else { out.log("error TS6054: File '\(a)' has an unsupported extension.", .err); return }
            entries.append(rel)
        }
        let noEmit = args.contains("--noEmit")
        ws.flush()
        let runner: PythonRunner = extra.map { terms.runner(for: $0) } ?? py
        if extra == nil { terminalTitle = "tsc" } else { extra?.runTitle = "tsc" }
        ws.loadTextFiles(forFile: nil) { files in runner.runTSC(entries: entries, noEmit: noEmit, files: files) }
    }
}
