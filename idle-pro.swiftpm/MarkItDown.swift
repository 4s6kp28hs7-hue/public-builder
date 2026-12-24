import UIKit

// MARK: - MarkItDown: PDF, Word, PowerPoint, Excel, pictures, audio… to Markdown (24 Dec, asked by Tommaso)
// An extension of the Marketplace on top of Microsoft's MarkItDown (MIT), which is in the app (Assets: MarkItDown, a zip
// made by tools/markitdown/build.py) and runs in Python's page. The converters of Idle Pro (idle_pdf.py, idle_office.py…)
// come before Microsoft's: PDFs with titles, lists, tables, code, columns and pictures, sheets without "NaN". Scanned pages
// and pictures are read by the OCR of iPadOS and audio by its speech recognition (ExtensionMedia.swift), on the iPad.

enum MarkItDownFiles {
    // pyapp://localhost/mid/<name> (PyodideScheme)
    static func file(_ name: String) -> (Data, String)? {
        guard name == "markitdown.zip", let d = NSDataAsset(name: "MarkItDown")?.data else { return nil }
        return (d, "application/zip")
    }
}

enum MarkItDownExtension {
    static let id = "idle.markitdown"
    static let source = #"""
    // @name MarkItDown
    // @id idle.markitdown
    // @description Converts PDF, Word, PowerPoint, Excel, pictures, audio, web pages, EPUB, e-mails and zips to Markdown, with Microsoft's MarkItDown. Everything stays on the iPad.
    // @author Idle Pro
    // @version 1.0.0
    // @icon doc.plaintext
    // @color #2F80ED
    // @permission files.write
    // @permission python
    // @setting images choice:save,skip = save | Pictures of the document: save them in a folder next to the Markdown, or skip them
    // @setting ocr bool = true | Read the text of scanned pages and pictures (on the iPad)
    // @setting speech choice:off,system,it-IT,en-US,es-ES,fr-FR,de-DE,pt-PT = system | Transcribe audio and video, in this language
    // @setting pdf choice:enhanced,microsoft = enhanced | PDF converter: Idle Pro's (titles, lists, tables, columns) or Microsoft's original
    // @setting open bool = true | Open the Markdown when it's ready
    // @setting overwrite bool = false | Replace the Markdown if it's already there (off: "name 2.md")
    // @setting folder text =  | Folder for the results (empty: next to the file)
    // @made-by Claude

    const TYPES = ["pdf", "docx", "docm", "pptx", "pptm", "xlsx", "xlsm", "xls", "epub", "msg", "html", "htm", "csv", "json", "xml", "rss", "atom",
                   "ipynb", "zip", "png", "jpg", "jpeg", "heic", "webp", "gif", "bmp", "tif", "tiff", "wav", "mp3", "m4a", "aac", "mp4", "mov"];
    const MARK = "@@MARKITDOWN@@";

    // The first time in this session: the library goes from the app to Python's folder
    const SETUP = `
    import sys, os, json
    if "idle_markitdown" not in sys.modules:
        import io, zipfile, importlib
        _dir = "/home/pyodide/.idle/markitdown"
        if not os.path.isdir(_dir):
            from js import fetch
            _r = await fetch("pyapp://localhost/mid/markitdown.zip")
            zipfile.ZipFile(io.BytesIO((await _r.arrayBuffer()).to_bytes())).extractall(_dir)
        if _dir not in sys.path:
            sys.path.append(_dir)
        importlib.invalidate_caches()
    import idle_markitdown as _mid
    `;

    let api, busy = false, stop = false, out = null;

    const ext = p => { const m = /\.([^.\/]+)$/.exec(p || ""); return m ? m[1].toLowerCase() : ""; };
    const base = p => String(p).split("/").pop();
    const on = k => { const v = api.config.get(k); return v === true || String(v) === "true"; };
    const say = t => api.window.showInformationMessage("MarkItDown: " + t);
    // a value as a Python literal (JSON inside a string)
    const lit = v => "json.loads(" + JSON.stringify(JSON.stringify(v)) + ")";

    async function python(code) {
        const r = await api.python.run(SETUP + code);
        if (r.error) throw new Error(r.error);
        const i = r.output.lastIndexOf(MARK);
        if (i < 0) throw new Error("no answer from Python");
        const v = JSON.parse(r.output.slice(i + MARK.length).split("\n")[0]);
        if (v && v.error) throw new Error(v.error);
        return v;
    }
    const call = (what, ...a) => python("print(" + JSON.stringify(MARK) + " + _mid.call(" + [JSON.stringify(what), ...a.map(lit)].join(", ") + "))");

    function status(text) {
        if (text) api.window.setStatusBarItem("job", "⟳ " + text, "MarkItDown is converting: tap to stop", "markitdown.cancel");
        else api.window.removeStatusBarItem("job");
    }

    function check() { if (stop) throw new Error("stopped"); }

    async function convert(path) {
        // a file that Python doesn't see (a big text file, for example) is asked to the app
        const need = await python("_p = " + lit(path) + "\nif not os.path.exists(_mid._full(_p)):\n    try:\n        from js import fetch\n" +
            "        from urllib.parse import quote\n        _r = await fetch(\"pyapp://localhost/ws/\" + quote(_p))\n" +
            "        _t = \"/tmp/markitdown.in\"\n        open(_t, \"wb\").write((await _r.arrayBuffer()).to_bytes())\n        _mid.HANDED[_p] = _t\n" +
            "    except Exception:\n        pass\nprint(" + JSON.stringify(MARK) + " + _mid.call(\"packages\", _p))");
        if (need.length) {
            status("getting " + need.join(" and ") + " (only the first time)");
            await python("import pyodide_js\nfrom pyodide.ffi import to_js\ntry:\n    await pyodide_js.loadPackage(to_js(" + lit(need) + "))\nexcept Exception:\n    pass\n" +
                         "print(" + JSON.stringify(MARK) + " + _mid.call(\"prepare\", " + lit(need) + "))");
        }
        check();
        status(base(path));
        await call("begin", path, { images: api.config.get("images"), pdf: api.config.get("pdf"), overwrite: on("overwrite"),
                                    folder: String(api.config.get("folder") || "").replace(/^\/+|\/+$/g, "").replace(/\.\.(\/|$)/g, "") });
        let r;
        do {
            r = await call("step");
            check();
            if (r.note) status(base(path) + " — " + r.note);
        } while (!r.done);
        if (on("ocr") && r.scans) {
            for (let i = 0; i < r.scans.length; i++) {
                check();
                status(base(path) + " — reading " + (r.scans.length > 1 ? "page " + (i + 1) + " of " + r.scans.length : "the text"));
                let t = { lines: [] };
                try { t = await api.vision.recognizeText(path, { page: r.scans[i] }); } catch (x) { out.appendLine(base(path) + ": " + x.message); }
                await call("ocr", r.scans[i], t);
            }
        }
        const language = String(api.config.get("speech"));
        let note = "";
        if (r.speech && language !== "off") {
            status(base(path) + " — listening");
            try { await call("speech", (await api.speech.transcribe(path, { language: language === "system" ? "" : language })).text); }
            catch (x) { note = "no transcript: " + x.message; }
        }
        check();
        const done = await call("finish");
        if (note) done.note = note;
        return done;
    }

    async function convertAll(paths) {
        if (busy) { say("a conversion is already going on: stop it from the status bar, or wait."); return []; }
        if (!paths.length) { say("there is nothing to convert here."); return []; }
        busy = true;
        stop = false;
        const good = [], bad = [];
        try {
            for (const p of paths) {
                if (stop) break;
                const start = Date.now();
                try {
                    const r = await convert(p);
                    good.push(r);
                    out.appendLine("✓ " + p + " → " + r.file + " (" + r.words + " words" + (r.images ? ", " + r.images + (r.images === 1 ? " picture" : " pictures") : "") + ", " +
                                   ((Date.now() - start) / 1000).toFixed(1) + " s)" + (r.note ? " — " + r.note : ""));
                } catch (e) {
                    if (e.message === "stopped") break;
                    bad.push([p, e.message]);
                    out.appendLine("✗ " + p + ": " + e.message);
                }
            }
        } finally {
            busy = false;
            status("");
        }
        if (stop) say("stopped" + (good.length ? ", " + good.length + " files converted." : "."));
        else if (paths.length === 1) say(good.length ? good[0].file + " is ready" + (good[0].note ? " (" + good[0].note + ")" : "") + "." : base(bad[0][0]) + ": " + bad[0][1]);
        else say(good.length + " of " + paths.length + " files converted" + (bad.length ? ": see OUTPUT › MarkItDown for the others." : "."));
        if (good.length === 1 && paths.length === 1 && on("open")) api.editor.open(good[0].file, 1);
        return good;
    }

    // a file, a folder (every file in it) or nothing (the file open now)
    async function targets(path) {
        const p = String(path || api.editor.getFileName() || "").replace(/\/$/, "");
        if (!p) return [];
        const all = await api.workspace.listFiles();
        if (all.includes(p)) return [p];
        return all.filter(f => f.startsWith(p + "/") && TYPES.includes(ext(f)) && !/_images\//.test(f));
    }

    function activate(idle, context) {
        api = idle;
        out = idle.window.createOutputChannel("MarkItDown");
        const command = (id, title, f) => context.subscriptions.push(idle.commands.registerCommand(id, title, f));
        command("markitdown.convert", "MarkItDown: Convert to Markdown", async path => convertAll(await targets(path)));
        command("markitdown.choose", "MarkItDown: Convert a File…", async () => {
            const all = (await idle.workspace.listFiles()).filter(f => TYPES.includes(ext(f)));
            if (!all.length) { say("there are no files to convert in this folder."); return; }
            const p = await idle.window.showQuickPick(all, { placeHolder: "File to convert to Markdown" });
            if (p) await convertAll([p]);
        });
        command("markitdown.cancel", "MarkItDown: Stop", () => { if (busy) { stop = true; status("stopping…"); } });
        for (const location of ["explorer/context", "editor/more"]) {
            idle.menus.addItem({ id: "convert." + location.split("/")[0], location, title: "Convert to Markdown", command: "markitdown.convert",
                                 files: location === "explorer/context" ? TYPES.concat("folder") : TYPES });
        }
    }
    """#
}
