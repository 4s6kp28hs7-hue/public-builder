// --- R: the official R compiled to WebAssembly by the webR project (the webr package), without its worker: it runs in a frame of
// this page, a new one for every Run, so its console, its input and its files are the ones of the other languages. boot.R runs
// the program and is the debugger; the two talk with View() of R (dataViewer) and the file /idle/in.
let rKit = null, rFrame = null;
const R_IMAGES = { libs: 'usr/lib/R/library/grDevices/libs', afm: 'usr/lib/R/library/grDevices/afm', enc: 'usr/lib/R/library/grDevices/enc', fonts: 'usr/lib/R/library/grDevices/fonts', share: 'usr/lib/R/share' };
const R_FONTS = ['NotoSans-Regular', 'NotoSans-Bold', 'NotoSans-Italic', 'NotoSansMono-Regular'];

async function rStart(base) {
  if (rKit) return rKit;
  const get = function (n) { return bytesOf(base + 'r/' + n); }, text = async function (n) { return new TextDecoder().decode(await get(n)); };
  const kit = { source: await text('R.js'), files: new Map(), blas: await get('libRblas.so') };
  kit.module = await WebAssembly.compile(await get('R.wasm'));
  kit.files.set('/usr/lib/R/lib/libRlapack.so', await get('libRlapack.so'));
  for (const k of Object.keys(R_IMAGES)) {
    const data = await get(k + '.data.gz');
    for (const f of JSON.parse(await text(k + '.json')).files) kit.files.set('/' + R_IMAGES[k] + f.filename, data.subarray(f.start, f.end));
  }
  for (const f of R_FONTS) kit.files.set('/usr/share/fonts/' + f + '.ttf', await get(f + '.ttf'));
  kit.files.set('/etc/fonts/fonts.conf', new TextEncoder().encode('<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig><dir>/usr/share/fonts</dir><cachedir>/tmp/fontconfig</cachedir>'
    + '<alias><family>sans</family><prefer><family>Noto Sans</family></prefer></alias><alias><family>Helvetica</family><prefer><family>Noto Sans</family></prefer></alias>'
    + '<alias><family>mono</family><prefer><family>Noto Sans Mono</family></prefer></alias><alias><family>Courier</family><prefer><family>Noto Sans Mono</family></prefer></alias></fontconfig>'));
  kit.boot = await kitText('boot.R');
  rKit = kit;
  return kit;
}

function rRealm() {
  if (window.idleRealm) return window.idleRealm();                    // test.mjs
  if (rFrame) rFrame.remove();
  rFrame = document.createElement('iframe');
  rFrame.style.display = 'none';
  document.body.appendChild(rFrame);
  return rFrame.contentWindow;
}

// Rscript file.R [args], Rscript -e "code", R (interactive). o: {file, args, code, repl, debug, check}
async function runR(files, dir, o, base) {
  const NL = '\n', PF = pyodide.FS, WS = '/home/pyodide/ws', dec = new TextDecoder(), all = JSON.parse(files);
  const inside = dir ? dir + '/' : '', full = o.file ? inside + o.file : '', shown = function (f) { return f.startsWith(inside) ? f.slice(inside.length) : f; };
  let M = null, finish = null, told = false, code = 0, failed = null, plots = 0;
  const ended = new Promise(function (r) { finish = r; });
  // --- the terminal
  const out = [[], [], []];
  const line = function (fd) { const s = dec.decode(new Uint8Array(out[fd])); out[fd] = []; return s.slice(s.lastIndexOf('\r', s.length - 2) + 1).replace(/\r$/, ''); };
  let held = [];
  // what R says when it closes (it can't start rm) isn't of the program
  const say = function (fd, l) {
    if (fd === 2) {
      // the frame of boot.R: at the top of a program R says "Error: …"
      if (/^(\d+: )?In eval\(x\[\[1L\]\], globalenv\(\)\) :$/.test(l) || /^code for methods in class .* was not checked/.test(l)) return;
      l = l.replace(/^Error in eval\(x\[\[1L\]\], globalenv\(\)\) : ?/, 'Error: ').replace(/^(\d+: )?In eval\(x\[\[1L\]\], globalenv\(\)\) : /, '$1');
    }
    if (fd === 2 && (!held.length && l === 'Warning message:' || held.length === 1 && /^In \.Internal\(quit/.test(l))) { held.push(l); return; }
    const h = held; held = [];
    if (h.length && fd === 2 && /^\s*system call failed: /.test(l)) return;
    h.forEach(function (x) { post('err', x); });
    post(fd === 2 ? 'err' : 'out', l);
  };
  const flush = function () { for (const fd of [1, 2]) if (out[fd].length) say(fd, line(fd)); };
  const write = function (fd) {
    return function (c) {
      if (c === null) return;
      if (fd === 2 && out[1].length) say(1, line(1));
      if (c === 10) say(fd, line(fd)); else out[fd].push(c < 0 ? c + 256 : c);
    };
  };
  const ask = function (text) {
    if (out[2].length) say(2, line(2));
    const q = line(1) + text, r = prompt(q);
    if (r === null || r === undefined) { if (q) post('out', q); return null; }
    post('out', q + r);
    return r;
  };
  let typed = [], eof = false;
  const stdin = function () {
    if (!typed.length) { if (eof) return null; const r = ask(''); if (r === null) { eof = true; return null; } typed = Array.from(new TextEncoder().encode(r + NL)); typed.push(null); }
    return typed.shift();
  };
  // --- the files: the ones of the folder go in R's file system, what changes comes back
  const before = new Map();
  const walk = function (F, d, f) { for (const n of F.readdir(d)) { if (n === '.' || n === '..') continue; const p = d + '/' + n; let st; try { st = F.stat(p); } catch (e) { continue; } if (F.isDir(st.mode)) { f(p, null); walk(F, p, f); } else f(p, st); } };
  const same = function (a, b) { if (!a || a.length !== b.length) return false; for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false; return true; };
  const back = function () {
    const F = M.FS, now = new Set();
    walk(F, '/ws', function (p, st) {
      const q = WS + p.slice(3);
      if (/\/default\.profraw$/.test(p) && !before.has(q)) return;         // written by this build of R when it ends, not by the program
      now.add(q);
      if (!st) { try { PF.mkdirTree(q); } catch (e) {} return; }
      const b = F.readFile(p); if (!same(before.get(q), b)) PF.writeFile(q, b);
    });
    for (const q of before.keys()) if (!now.has(q)) { try { PF.unlink(q); } catch (e) {} }
  };
  // the pictures of the pages that are complete
  const pictures = function () {
    for (const n of M.FS.readdir('/idle').filter(function (n) { return /^plot.*png$/.test(n); }).sort()) {
      const b = M.FS.readFile('/idle/' + n);
      if (b.length < 100 || !(b[b.length - 8] === 0x49 && b[b.length - 7] === 0x45)) continue;         // IEND: finished
      M.FS.unlink('/idle/' + n);
      let s = ''; for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode.apply(null, b.subarray(i, i + 8192));
      post('plot', btoa(s)); plots++;
    }
  };
  const stop = function (c) { code = c || 0; throw { idleExit: code }; };
  try {
    if (!rKit) post('info', 'Starting R…');
    const kit = await rStart(base);
    await syncFiles(files, dir);
    if (full && all[full] === undefined) { post('err', "Fatal error: cannot open file '" + o.file + "': No such file or directory"); post('done', ''); return; }
    const w = rRealm(), chan = new Channel({ debug: o.debug }, '', function () {}, flush);
    // --- the console: what R reads
    const str = function (s) { return JSON.stringify(s).replace(/[\u007f-\uffff]/g, function (c) { return '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0'); }); };
    const start = ['invisible(eval(parse("/idle/boot.R", encoding = "UTF-8", keep.source = FALSE)))'];
    let count = -1, at = 0, said = '';
    const bps = o.debug ? 'list(' + Object.keys(o.debug.bps || {}).filter(function (f) { return o.debug.bps[f].length; }).map(function (f) { return str(f) + ' = c(' + o.debug.bps[f].map(function (n) { return n + 'L'; }).join(', ') + ')'; }).join(', ') + ')' : 'NULL';
    const queue = [];
    if (o.repl) queue.push('.idle$repl()');
    else queue.push('.idle$run("/idle/main.R", ' + str(full || '-e') + ', ' + bps + ')');
    const next = function () {
      pictures();
      if (failed) { report(); stop(1); }
      if (queue.length) return queue.shift();
      if (o.repl) { const r = ask(said); if (r === null) stop(0); return r; }
      if (count < 0) stop(1);
      if (o.check) stop(0);
      if (at < count) return '.idle$step(' + (++at) + 'L)';
      if (at === count) { at++; return '.idle$end()'; }
      stop(0);
    };
    const report = function () {
      told = true;
      const l = failed.stack;
      if (l.length > 1 || l[0][2] !== full) l.slice(0, 12).forEach(function (s) { post('err', '  at ' + shown(s[2]) + ':' + s[1] + (s[0] === '(global)' ? '' : ' in ' + s[0])); });
      else if (l.length) post('err', '  at ' + shown(l[0][2]) + ':' + l[0][1]);
      if (l.length > 12) post('err', '  …');
      const m = /there is no package called .(\w[\w.]*)/.exec(failed.message);
      if (m) post('info', m[1] + " isn't here: R in Idle Pro has its standard packages (stats, graphics, utils, datasets, methods, grid…), the ones of CRAN can't be installed.");
      if (l.length && all[l[0][2]] !== undefined) post('errat', JSON.stringify([l[0][2], l[0][1], failed.message]));
    };
    const answer = function (s) { M.FS.writeFile('/idle/in', s + NL); };
    // the names of the arguments that R hasn't worked out yet: looking at them would run them
    const lazy = function (env) {
      const l = [], nil = M.getValue(M._R_NilValue, '*'), unbound = M.getValue(M._R_UnboundValue, '*');
      // a constant or a variable that has a value: there is nothing to run
      const plain = function (v, n) {
        const e = M._R_PromiseExpr(v), t = M._TYPEOF(e);
        if (t !== 1) return t !== 6 && t !== 21 && t !== 5;
        if (!M._PRENV || !M._Rf_findVar || !n) return false;
        const x = M._Rf_findVar(e, M._PRENV(v));
        return x !== unbound && (M._TYPEOF(x) !== 5 || M._PRVALUE(x) !== unbound || plain(x, n - 1));
      };
      const look = function (x) { for (; x !== nil && x; x = M._CDR(x)) { const v = M._CAR(x); if (M._TYPEOF(v) === 5 && M._PRVALUE(v) === unbound && !plain(v, 9)) l.push(M.UTF8ToString(M._R_CHAR(M._PRINTNAME(M._TAG(x))))); } };
      try { if (M._TYPEOF(M._FRAME(env)) === 2) look(M._FRAME(env)); } catch (e) {}
      return l.join('\t');
    };
    M = w.Module = {
      arguments: ['--interactive', '--no-readline', '--quiet', '--no-save', '--no-restore'].concat((o.args || []).length ? ['--args'].concat(o.args) : []),
      noExitRuntime: true, noInitialRun: true, noImageDecoding: true, noAudioDecoding: true, noWasmDecoding: true, preRun: [],
      locateFile: function (p) { return 'idle-r:' + p; },
      instantiateWasm: function (imports, ok) { w.WebAssembly.instantiate(kit.module, imports).then(function (i) { ok(i, kit.module); }, function (e) { finish(e); }); return {}; },
      stdin: stdin, stdout: write(1), stderr: write(2),
      print: function (s) { post('out', s); }, printErr: function (s) { if (!/^Aborted|^program exited/.test(s)) post('err', s); },
      webr: {
        setPrompt: function (p) { said = p; },
        readConsole: function () {
          M.setValue(M._R_Interactive, 1, 'i8');               // an error goes back to the prompt, readline() asks
          // readline(): its question is the prompt
          const s = start.length ? start.shift() : said !== '> ' && !(o.repl && said === '+ ') ? ask(said) : next();
          const b = new TextEncoder().encode((s === null ? '' : s) + NL + '\0'), p = M._malloc(b.length);
          M.HEAPU8.set(b, p);
          return p;
        },
        handleEvents: function () {},
        dataViewer: function (p, title) {
          if (title[0] !== '\x01') { post('info', "View() has no window here: print(x) or head(x) show the data in the terminal."); return; }
          const k = title[1], v = title.slice(2);
          if (k === 'P') { answer(lazy(p)); return; }
          if (k === 'N') { count = +v; return; }
          if (k === 'X') { failed = JSON.parse(v); return; }
          if (k === 'S') {
            const e = JSON.parse(v), m = /^(?:<text>|[^\n]*?):(\d+):(\d+): ([^\n]*)/.exec(e.message);
            told = true;
            post('err', 'Error: ' + e.message.replace(/^(?:<text>|[^\n]*?)(?=:\d+:\d+: )/, shown(e.file)).split(NL).join(NL));
            if (m) post('errat', JSON.stringify([e.file, +m[1], m[3]]));
            return;
          }
          chan.line(k + v);
          const r = dec.decode(chan.read(1e9)).replace(/\n$/, '');
          if (r === 'stop') { told = true; stop(0); }
          answer(r);
        },
        evalJs: function () { return 0; }
      },
      onRuntimeInitialized: function () { let e = null; try { code = M.callMain(M.arguments) || 0; } catch (x) { e = x; } finish(e); }
    };
    M.preRun.push(function () {
      const F = M.FS, dirs = new Set(['/idle', '/ws', '/tmp', '/home']);
      kit.files.forEach(function (b, p) { dirs.add(p.replace(/\/[^/]*$/, '')); });
      dirs.forEach(function (d) { F.mkdirTree(d); });
      kit.files.forEach(function (b, p) { const i = p.lastIndexOf('/'); F.createDataFile(p.slice(0, i), p.slice(i + 1), b, true, false, true); });
      walk(PF, WS, function (p, st) {
        const q = '/ws' + p.slice(WS.length);
        if (!st) { F.mkdirTree(q); return; }
        if (st.size > 200e6) return;
        const b = PF.readFile(p); before.set(p, b); F.writeFile(q, b);
      });
      F.writeFile('/idle/boot.R', kit.boot); F.writeFile('/idle/in', NL);
      F.writeFile('/idle/main.R', o.code !== undefined ? o.code : full ? all[full] : '');
      F.mkdirTree('/ws/' + dir); F.chdir('/ws' + (dir ? '/' + dir : ''));
      Object.assign(M.ENV, { R_HOME: '/usr/lib/R', HOME: '/home', USER: 'idle', TMPDIR: '/tmp', LD_LIBRARY_PATH: '/usr/lib/R/lib', FONTCONFIG_FILE: '/etc/fonts/fonts.conf', FONTCONFIG_PATH: '/etc/fonts', LANG: 'en_US.UTF-8', LC_ALL: 'en_US.UTF-8',
        TZ: Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC', R_ENABLE_JIT: o.debug ? '0' : '3', _R_CHECK_LENGTH_1_CONDITION_: 'true' });
    });
    // the compiled R comes from this page: for the frame it wouldn't be a WebAssembly.Module
    Object.defineProperty(w.WebAssembly, 'Module', { value: WebAssembly.Module, configurable: true, writable: true });
    w.fetch = function (u) { return Promise.resolve(new w.Response(/Rblas/.test(String(u)) ? kit.blas : new Uint8Array(0))); };
    w.eval(kit.source);
    const e = await ended;
    if (e && e.idleExit === undefined) {
      if (e.name === 'ExitStatus') code = e.status;
      else {
        flush(); told = true; code = 1;
        const m = String(e.message || e).replace(/ [(]evaluating '[^']*'[)]/, '');
        post('err', /call stack|stack size/.test(m) ? 'Error: too much recursion' : 'Runtime error: ' + m);
      }
    }
    flush();
    try { pictures(); back(); } catch (x) {}
    if (code && !told) post('info', 'The program exited with code ' + code);
  } catch (e) {
    flush();
    if (!e || e.idleExit === undefined) post('err', 'Runtime error: ' + String((e && e.message) || e));
  }
  collectFiles();
  post('done', '');
}
