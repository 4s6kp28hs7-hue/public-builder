// --- Go: the official compiler and linker (compile and link, compiled to WebAssembly by the @wasm-oj/toolchain-go package) make
// the program here, in memory; it then runs with runWasm. idlego (tools/langs/go/idlego, in go.bin) does what the go command
// does before them: which files make the program, in which order the packages are compiled; for the debugger it writes in the
// source a call before every line (go/dbg). go.bin also has the runtime with the small changes of go/patch.
let goKit = null, goLast = null;
const GO_TEXT = new TextDecoder(), GO_BYTES = new TextEncoder();

// Runs a tool of Go over files in memory: files is a Map path → bytes (what it writes goes there too)
async function goTool(module, argv, files, cwd) {
  const enc = GO_BYTES, out = [];
  let mem = null;
  const env = ['PWD=' + (cwd || '/'), 'GOMEMLIMIT=700MiB', 'GOGC=150', 'TMPDIR=/tmp'].map(function (s) { return enc.encode(s + '\0'); });
  const args = argv.map(function (s) { return enc.encode(s + '\0'); });
  const dv = function () { return new DataView(mem.buffer); }, u8 = function () { return new Uint8Array(mem.buffer); };
  const fds = new Map([[3, { dir: true, path: '' }]]);
  let next = 4;
  const norm = function (p) { const o = []; for (const s of p.split('/')) { if (s === '..') o.pop(); else if (s && s !== '.') o.push(s); } return '/' + o.join('/'); };
  const at = function (fd, p, l) { return norm((fds.get(fd) || { path: '' }).path + '/' + GO_TEXT.decode(u8().slice(p, p + l))); };
  const isDir = function (p) { if (p === '/' || p === '/tmp') return true; for (const k of files.keys()) if (k.startsWith(p + '/')) return true; return false; };
  const stat = function (b, size, type) { const d = dv(); u8().fill(0, b, b + 64); d.setUint8(b + 16, type); d.setBigUint64(b + 24, 1n, true); d.setBigUint64(b + 32, BigInt(size), true); };
  const each = function (iovs, n, f) { let t = 0; for (let i = 0; i < n; i++) { const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true), k = f(p, l); t += k; if (k < l) break; } return t; };
  const put = function (f, pos, p, l) {
    if (pos + l > f.buf.length) { const b = new Uint8Array(Math.max(pos + l, f.buf.length * 2, 65536)); b.set(f.buf.subarray(0, f.len)); f.buf = b; }
    f.buf.set(new Uint8Array(mem.buffer, p, l), pos);
    f.len = Math.max(f.len, pos + l);
    f.dirty = true;
    return l;
  };
  const get = function (f, pos, p, l) { const k = Math.max(0, Math.min(l, f.len - pos)); if (k) u8().set(f.buf.subarray(pos, pos + k), p); return k; };
  const list = function (l, c, s) { dv().setUint32(c, l.length, true); dv().setUint32(s, l.reduce(function (n, b) { return n + b.length; }, 0), true); return 0; };
  const fill = function (l, v, p) { l.forEach(function (b, i) { dv().setUint32(v + i * 4, p, true); u8().set(b, p); p += b.length; }); return 0; };
  const w = {
    args_sizes_get: function (c, s) { return list(args, c, s); }, args_get: function (v, p) { return fill(args, v, p); },
    environ_sizes_get: function (c, s) { return list(env, c, s); }, environ_get: function (v, p) { return fill(env, v, p); },
    clock_res_get: function (i, p) { dv().setBigUint64(p, 1000n, true); return 0; },
    clock_time_get: function (i, r, p) { dv().setBigUint64(p, BigInt(Math.round((i ? performance.now() : Date.now()) * 1000)) * 1000n, true); return 0; },
    random_get: function (p, l) { for (let o = 0; o < l; o += 65536) crypto.getRandomValues(new Uint8Array(mem.buffer, p + o, Math.min(65536, l - o))); return 0; },
    fd_prestat_get: function (fd, p) { if (fd !== 3) return 8; dv().setUint32(p, 0, true); dv().setUint32(p + 4, 1, true); return 0; },
    fd_prestat_dir_name: function (fd, p) { u8()[p] = 47; return 0; },
    fd_fdstat_get: function (fd, p) {
      const f = fds.get(fd);
      if (fd > 2 && !f) return 8;
      u8().fill(0, p, p + 24); dv().setUint8(p, fd < 3 ? 2 : f.dir ? 3 : 4); dv().setBigUint64(p + 8, 0x1FFFFFFFn, true); dv().setBigUint64(p + 16, 0x1FFFFFFFn, true);
      return 0;
    },
    fd_fdstat_set_flags: function () { return 0; }, fd_sync: function () { return 0; }, sched_yield: function () { return 0; },
    fd_filestat_get: function (fd, b) { const f = fds.get(fd); if (fd > 2 && !f) return 8; stat(b, f && !f.dir ? f.len : 0, fd < 3 ? 2 : f.dir ? 3 : 4); return 0; },
    path_filestat_get: function (fd, fl, p, l, b) { const n = at(fd, p, l), f = files.get(n); if (f) { stat(b, f.length, 4); return 0; } if (isDir(n)) { stat(b, 0, 3); return 0; } return 44; },
    path_open: function (fd, df, p, l, of, rb, ri, ff, o) {
      const n = at(fd, p, l);
      let f = files.get(n);
      if (f === undefined && !(of & 1)) { if (!isDir(n)) return 44; fds.set(next, { dir: true, path: n }); dv().setUint32(o, next++, true); return 0; }
      if (f === undefined || (of & 8)) { f = new Uint8Array(0); files.set(n, f); }
      fds.set(next, { path: n, buf: f, len: f.length, pos: ff & 1 ? f.length : 0 });
      dv().setUint32(o, next++, true);
      return 0;
    },
    fd_close: function (fd) { const f = fds.get(fd); if (f && f.dirty) files.set(f.path, f.buf.subarray(0, f.len)); fds.delete(fd); return 0; },
    fd_read: function (fd, v, n, r) { const f = fds.get(fd); let t = 0; if (fd > 2) { if (!f || f.dir) return 8; t = each(v, n, function (p, l) { const k = get(f, f.pos, p, l); f.pos += k; return k; }); } dv().setUint32(r, t, true); return 0; },
    fd_pread: function (fd, v, n, off, r) { const f = fds.get(fd); if (!f || f.dir) return 8; let o = Number(off); const t = each(v, n, function (p, l) { const k = get(f, o, p, l); o += k; return k; }); dv().setUint32(r, t, true); return 0; },
    fd_write: function (fd, v, n, r) {
      const f = fds.get(fd);
      if (fd > 2 && (!f || f.dir)) return 8;
      const t = each(v, n, function (p, l) { if (fd < 3) { out.push(u8().slice(p, p + l)); return l; } put(f, f.pos, p, l); f.pos += l; return l; });
      dv().setUint32(r, t, true);
      return 0;
    },
    fd_pwrite: function (fd, v, n, off, r) { const f = fds.get(fd); if (!f || f.dir) return 8; let o = Number(off); const t = each(v, n, function (p, l) { put(f, o, p, l); o += l; return l; }); dv().setUint32(r, t, true); return 0; },
    fd_seek: function (fd, off, wh, r) { const f = fds.get(fd); if (!f || f.dir) return 70; f.pos = Number(off) + (wh === 1 ? f.pos : wh === 2 ? f.len : 0); dv().setBigUint64(r, BigInt(f.pos), true); return 0; },
    fd_filestat_set_size: function (fd, s) { const f = fds.get(fd); if (!f || f.dir) return 8; const k = Number(s); if (k > f.len) { const b = new Uint8Array(k); b.set(f.buf.subarray(0, f.len)); f.buf = b; } f.len = k; f.dirty = true; return 0; },
    path_create_directory: function () { return 0; }, path_filestat_set_times: function () { return 0; }, fd_filestat_set_times: function () { return 0; },
    path_unlink_file: function (fd, p, l) { return files.delete(at(fd, p, l)) ? 0 : 44; }, path_remove_directory: function () { return 0; },
    poll_oneoff: function (i, o, n, r) { u8().fill(0, o, o + 32 * n); for (let k = 0; k < n; k++) { dv().setBigUint64(o + k * 32, dv().getBigUint64(i + k * 48, true), true); dv().setUint8(o + k * 32 + 10, dv().getUint8(i + k * 48 + 8)); } dv().setUint32(r, n, true); return 0; },
    proc_exit: function (c) { throw { idleExit: c }; }
  };
  const inst = await WebAssembly.instantiate(module, { wasi_snapshot_preview1: new Proxy(w, { get: function (t, k) { return t[k] || function () { return 52; }; } }) });
  mem = inst.exports.memory;
  let code = 0;
  try { inst.exports._start(); } catch (e) { if (e && e.idleExit !== undefined) code = e.idleExit; else throw e; }
  let n = 0;
  for (const b of out) n += b.length;
  const all = new Uint8Array(n);
  n = 0;
  for (const b of out) { all.set(b, n); n += b.length; }
  return { code: code, text: GO_TEXT.decode(all), memory: mem.buffer.byteLength };
}

// A gzip file read a piece at a time: take(n) = the next n bytes, skip(n)
async function goStream(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error('missing file ' + url);
  const r = res.body.pipeThrough(new DecompressionStream('gzip')).getReader();
  let piece = new Uint8Array(0);
  const more = async function () { const x = await r.read(); if (x.done) throw new Error('the file ' + url.replace(/^.*\//, '') + ' is damaged'); piece = x.value; };
  return {
    take: async function (n) {
      const o = new Uint8Array(n);
      let k = 0;
      while (k < n) { if (!piece.length) await more(); const c = piece.subarray(0, n - k); o.set(c, k); k += c.length; piece = piece.subarray(c.length); }
      return o;
    },
    skip: async function (n) { while (n > 0) { if (!piece.length) await more(); const k = Math.min(n, piece.length); piece = piece.subarray(k); n -= k; } },
    close: function () { r.cancel().catch(function () {}); }
  };
}
const goNumber = function (b, i) { return new DataView(b.buffer, b.byteOffset).getUint32(i, true); };

// go.bin: length of a JSON index [[name, bytes]…], the index, the files
async function goTools(base) {
  if (goKit) return goKit;
  const s = await goStream(base + 'go.bin');
  const index = JSON.parse(GO_TEXT.decode(await s.take(goNumber(await s.take(4), 0)))), f = {};
  for (const e of index) f[e[0]] = await s.take(e[1]);
  s.close();
  const kit = { std: new Map(), base: base, deps: JSON.parse(GO_TEXT.decode(f['deps.json'])) };
  for (const k of Object.keys(f)) if (/\.a$/.test(k)) kit.std.set(k.slice(0, -2), f[k]);
  kit.idlego = await WebAssembly.compile(f['idlego.wasm']);
  goKit = kit;
  return kit;
}
// compile and link are two modules, one after the other, in a container (webc 3) of the package: where they are in version
// 0.2.1, the one LangRuntime.swift downloads
const GO_TOOLS = [1218, 48235110, 11125414];
async function goCompiler(kit) {
  if (kit.link) return;
  const s = await goStream(kit.base + 'go/tools.gz.bin');
  await s.skip(GO_TOOLS[0]);
  kit.compile = await WebAssembly.compile(await s.take(GO_TOOLS[1]));
  kit.link = await WebAssembly.compile(await s.take(GO_TOOLS[2]));
  s.close();
}
// The packages of the standard library, with everything they import: read once, kept for the next programs
function goClosure(kit, names) {
  const all = new Set(), todo = names.slice();
  while (todo.length) { const p = todo.pop(); if (all.has(p) || p === 'unsafe') continue; all.add(p); for (const d of kit.deps[p] || []) todo.push(d); }
  return all;
}
async function goPackages(kit, names) {
  const need = new Set(Array.from(goClosure(kit, names)).filter(function (p) { return !kit.std.has(p); }));
  if (!need.size) return;
  const s = await goStream(kit.base + 'go/stdlib.gz.bin');
  const index = JSON.parse(GO_TEXT.decode(await s.take(goNumber(await s.take(12), 8))));
  let at = 0;
  for (const e of index.sort(function (a, b) { return a.offset - b.offset; })) {
    if (!need.has(e.importPath)) continue;
    await s.skip(e.offset - at);
    kit.std.set(e.importPath, await s.take(e.length));
    at = e.offset + e.length;
    need.delete(e.importPath);
    if (!need.size) break;
  }
  s.close();
}

// The time zone of the iPad as a zoneinfo file (hexadecimal), for time.Local
let goZone = null;
function goTimeZone() {
  if (goZone !== null) return goZone;
  goZone = '';
  try {
    const name = Intl.DateTimeFormat().resolvedOptions().timeZone;
    const label = new Intl.DateTimeFormat('en-GB', { timeZone: name, timeZoneName: 'short' });
    const at = function (t) {
      const d = new Date(t * 1000), z = label.formatToParts(d).find(function (p) { return p.type === 'timeZoneName'; });
      return [-d.getTimezoneOffset() * 60, z ? z.value : 'Local'];
    };
    const step = 86400 * 14, first = -86400 * 365 * 5, end = 2145916800, tx = [];
    let last = at(first);
    const zones = [last];
    for (let t = first; t < end; t += step) {
      const z = at(t + step);
      if (z[0] === last[0] && z[1] === last[1]) continue;
      let a = t, b = t + step;
      while (b - a > 1) { const m = Math.floor((a + b) / 2), y = at(m); if (y[0] === last[0] && y[1] === last[1]) a = m; else b = m; }
      let i = zones.findIndex(function (q) { return q[0] === z[0] && q[1] === z[1]; });
      if (i < 0) i = zones.push(z) - 1;
      tx.push([b, i]);
      last = z;
    }
    let names = '';
    const where = zones.map(function (z) { const k = names.length; names += z[1].replace(/[^\x20-\x7e]/g, '') + '\0'; return k; });
    const b = [84, 90, 105, 102].concat(Array(16).fill(0));
    const n4 = function (v) { b.push((v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255); };
    [0, 0, 0, tx.length, zones.length, names.length].forEach(n4);
    tx.forEach(function (t) { n4(t[0]); });
    tx.forEach(function (t) { b.push(t[1]); });
    const low = Math.min.apply(null, zones.map(function (z) { return z[0]; }));
    zones.forEach(function (z, i) { n4(z[0]); b.push(z[0] > low ? 1 : 0, where[i]); });
    for (const c of names) b.push(c.charCodeAt(0));
    goZone = b.map(function (x) { return (x < 16 ? '0' : '') + x.toString(16); }).join('');
  } catch (e) {}
  return goZone;
}

// go run, go build, go vet (only the errors), go test, gofmt. o: {file, args, debug, check, mode: "run" | "test" | "fmt", whole}
async function runGo(files, dir, o, base) {
  const NL = '\n', all = JSON.parse(files), full = o.file ? (dir ? dir + '/' + o.file : o.file) : dir;
  const inside = dir ? dir + '/' : '';
  const shown = function (f) { return f.startsWith(inside) ? f.slice(inside.length) : f; };
  const stop = function (code) { throw { goExit: code }; };
  let module = null, listed = [], pkg = 'main';
  try {
    const kit = await goTools(base);
    if (o.mode === 'modinit') {
      await syncFiles(files, dir);
      pyodide.FS.writeFile('go.mod', 'module ' + o.name + '\n\ngo 1.26\n');
      collectFiles();
      post('out', 'go: creating new go.mod: module ' + o.name);
      post('done', '');
      return;
    }
    if (o.mode === 'fmt') { await goFmt(kit, all, o, files, dir, shown); post('done', ''); return; }
    const src = {};
    for (const f of Object.keys(all)) if (/(\.go|(^|\/)go\.mod)$/.test(f) && typeof all[f] === 'string') src[f] = all[f];
    let file = full;
    const test = o.mode === 'test' || /_test\.go$/.test(file);
    if (src[file] === undefined) {
      // go run . · go test: the folder
      const mine = Object.keys(src).filter(function (f) { return /\.go$/.test(f) && f.replace(/[^/]*$/, '') === inside; }).sort();
      const real = mine.filter(function (f) { return !/_test\.go$/.test(f); });
      file = (test ? mine[0] : real.find(function (f) { return /^func main\(\)/m.test(src[f]); }) || real[0]);
      if (!file) { post('err', o.file ? 'go: file not found: ' + o.file : 'no Go files in ' + (dir || 'the folder')); stop(1); }
    }
    const debug = !!o.debug, key = JSON.stringify([file, debug, test, !!o.whole, src]);
    if (goLast && goLast.key === key && !o.check) { module = goLast.module; listed = goLast.listed; pkg = goLast.pkg; }
    else {
      goLast = null;
      // --- what has to be compiled
      const vfs = new Map(), put = function (n, v) { vfs.set(n, typeof v === 'string' ? GO_BYTES.encode(v) : v); };
      const std = {};
      for (const p of Object.keys(kit.deps)) if (!/^idle\//.test(p)) std[p] = true;
      put('/in.json', JSON.stringify({ Files: src, File: file, Test: test, Whole: !!o.whole, Std: std }));
      const ask = async function (what) {
        const r = await goTool(kit.idlego, ['idlego', what], vfs);
        if (r.code) throw new Error(r.text || 'idlego ' + what);
        return JSON.parse(GO_TEXT.decode(vfs.get('/plan.json')));
      };
      let plan = await ask('plan');
      if (plan.Problems && plan.Problems.length) {
        plan.Problems.forEach(function (p) { post('err', (p.Line ? shown(p.File) + ':' + p.Line + (p.Col > 1 ? ':' + p.Col : '') + ': ' : 'go: ') + p.Msg); });
        const p = plan.Problems[0];
        if (p.Line) post('errat', JSON.stringify([p.File, p.Line, p.Msg]));
        stop(1);
      }
      await goCompiler(kit);
      pkg = plan.Main;
      const roots = (plan.Std || []).concat(['runtime']);
      const more = debug ? ['idle/dbg'] : [];
      await goPackages(kit, roots.concat(more));
      let closure = goClosure(kit, roots.concat(more));
      if (closure.has('time')) { closure = goClosure(kit, roots.concat(more, ['idle/tz'])); await goPackages(kit, ['idle/tz']); }
      closure.forEach(function (p) { vfs.set('/std/' + p + '.a', kit.std.get(p)); });
      let made = false;
      if (debug) {
        const d = await ask('debug');
        if (d.Failed) { if (!/^(types|syntax)/.test(d.Failed)) post('info', d.Failed); put('/plan.json', JSON.stringify(plan)); }
        else { plan = d; made = true; listed = d.Files || []; }
      }
      // --- compile
      const objects = [];
      let n = 0;
      for (const p of plan.Pkgs) {
        const cfg = [], args = [], main = p.Path === 'main';
        for (const f of p.Files) {
          args.push('/w/' + f);
          if (!made || !vfs.has('/w/' + f)) put('/w/' + f, plan.Gen[f] !== undefined ? plan.Gen[f] : src[f]);
        }
        if (made && p.Reg) args.push('/w/' + p.Reg);
        if (main && closure.has('idle/tz')) { put('/w/idle_tz.go', 'package main\nimport _ "idle/tz"\n'); args.push('/w/idle_tz.go'); }
        closure.forEach(function (s) { cfg.push('packagefile ' + s + '=/std/' + s + '.a'); });
        objects.forEach(function (x) { cfg.push('packagefile ' + x[0] + '=' + x[1]); });
        for (const k of Object.keys(p.Map || {})) if (k !== p.Map[k]) cfg.push('importmap ' + k + '=' + p.Map[k]);
        put('/o/cfg', cfg.join(NL) + NL);
        const obj = '/o/' + (++n) + '.a';
        const r = await goTool(kit.compile, ['compile', '-o', obj, '-p', p.Path, '-lang=' + p.Lang, '-complete', '-dwarf=false', '-c=1', '-trimpath', '/w=>.', '-importcfg', '/o/cfg', '-pack'].concat(made ? ['-l'] : [], args), vfs);
        if (r.code) {
          let first = true;
          for (const l of r.text.split(NL)) {
            if (!l) continue;
            const m = /^(?:\/w\/|\.\/)?([^:\n]+\.go):(\d+)(?::(\d+))?: (.*)$/.exec(l);
            if (!m) { post('err', l); continue; }
            post('err', shown(m[1]) + ':' + m[2] + (m[3] ? ':' + m[3] : '') + ': ' + m[4]);
            if (first) { first = false; post('errat', JSON.stringify([m[1], +m[2], m[4]])); }
          }
          stop(1);
        }
        objects.push([p.Path, obj]);
      }
      if (o.check) stop(0);
      if (debug && !made) post('info', 'The debugger can\'t follow this program: it runs without it.');
      // --- link
      const cfg = [];
      closure.forEach(function (s) { cfg.push('packagefile ' + s + '=/std/' + s + '.a'); });
      objects.forEach(function (x) { cfg.push('packagefile ' + x[0] + '=' + x[1]); });
      put('/o/cfg', cfg.join(NL) + NL);
      const r = await goTool(kit.link, ['link', '-o', '/o/a.wasm', '-importcfg', '/o/cfg', '-s', '-w', '-buildmode=exe', objects[objects.length - 1][1]], vfs);
      if (r.code) {
        post('err', r.text.trim().replace(/^link: /, ''));
        stop(1);
      }
      module = await WebAssembly.compile(vfs.get('/o/a.wasm'));
      goLast = { key: key, module: module, listed: listed, pkg: pkg };
    }
    // --- run
    const isTest = test, start = performance.now();
    let message = '', trace = false, marked = false, deep = 0;
    const user = /^(\s+)(?:\.\/)?((?:[^\s:]+\/)?[^\s:/]+\.go):(\d+)( \+0x[0-9a-f]+)?$/;
    const opts = {
      module: module, argv: ['main'], tmp: true, debug: o.debug, root: '',
      env: { PWD: '/', HOME: '/', PATH: '/bin', TMPDIR: '/tmp', USER: 'idle', GOMEMLIMIT: '900MiB', IDLE_TZ: goTimeZone(), IDLE_FILES: listed.join(NL) },
      onErr: function (l, tell) {
        if (/^(panic: |fatal error: )/.test(l)) { if (!trace) message = l; trace = true; }
        if (l === 'fatal error: stack overflow') deep = 1;
        if (/^runtime: (sp=|goroutine stack exceeds)/.test(l)) return l.indexOf('exceeds') > 0 ? l : null;
        // too much recursion: not the stack of the runtime, only the first calls
        if (deep) {
          if (deep === 1 && /^goroutine /.test(l)) { deep = 2; tell(); return l.replace(/ gp=.*? \[/, ' ['); }
          if (deep === 1) return l === message ? l : null;
          l = l.replace(/ fp=0x.*$/, '');
          if (++deep > 14) return deep === 15 ? '\t…' : null;
        }
        const m = trace && user.exec(l);
        if (m && src[m[2]] !== undefined) {
          if (!marked) { marked = true; tell(); post('errat', JSON.stringify([m[2], +m[3], message])); }
          return m[1] + shown(m[2]) + ':' + m[3] + (m[4] || '');
        }
        return l;
      },
      onOut: isTest ? function (l, tell) {
        const m = !marked && /^\s+([^\s:/]+\.go):(\d+): (.*)$/.exec(l);
        if (m && src[inside + m[1]] !== undefined) message = [inside + m[1], +m[2], m[3]];
        if (!marked && message && /^\s*--- FAIL|^FAIL$/.test(l)) { marked = true; tell(); }
        return l;
      } : null,
      end: isTest ? function (code, tell) {
        const t = ((performance.now() - start) / 1000).toFixed(3) + 's';
        if (code) { tell(); if (Array.isArray(message)) post('errat', JSON.stringify(message)); }
        post(code ? 'err' : 'out', (code ? 'FAIL\t' : 'ok  \t') + pkg + '\t' + t);
      } : null
    };
    if (o.debug) opts.kit = {};
    const flag = { v: 1, short: 1, failfast: 1, benchmem: 1 }, value = { run: 1, bench: 1, count: 1, timeout: 1, skip: 1, benchtime: 1, cpu: 1, parallel: 1, fuzz: 1 };
    let args = o.args || [];
    if (isTest) {
      const l = [];
      for (let i = 0; i < args.length; i++) {
        const m = /^--?([a-z]+)(=.*)?$/.exec(args[i]);
        if (m && flag[m[1]]) l.push('-test.' + m[1] + (m[2] || '=true'));
        else if (m && value[m[1]]) l.push('-test.' + m[1] + (m[2] || '=' + (args[++i] || '')));
        else l.push(args[i]);
      }
      args = l;
    }
    window.runWasm('', files, dir, 'main', args, opts);
  } catch (e) {
    if (!e || e.goExit === undefined) {
      goLast = null;
      post('err', 'Runtime error: ' + String((e && e.message) || e));
    }
    post('done', '');
  }
}

// gofmt [-l] [-d] [-w] files, go fmt: writes the files again (or shows them)
async function goFmt(kit, all, o, files, dir, shown) {
  const list = {};
  for (const f of o.files || []) if (typeof all[f] === 'string') list[f] = all[f];
  const vfs = new Map([['/in.json', GO_BYTES.encode(JSON.stringify(list))]]);
  const r = await goTool(kit.idlego, ['idlego', 'fmt'], vfs);
  if (r.code) throw new Error(r.text);
  const out = JSON.parse(GO_TEXT.decode(vfs.get('/plan.json')));
  await syncFiles(files, dir);
  for (const f of Object.keys(out)) {
    if (out[f][1]) {
      const at = /^(\d+):(\d+): (.*)/.exec(out[f][1]);
      post('err', shown(f) + ':' + out[f][1].split('\n')[0]);
      if (at) post('errat', JSON.stringify([f, +at[1], at[3]]));
      continue;
    }
    if (o.show) { out[f][0].replace(/\n$/, '').split('\n').forEach(function (l) { post('out', l); }); continue; }
    if (out[f][0] === all[f]) continue;
    post('out', shown(f));
    if (o.write) pyodide.FS.writeFile('/home/pyodide/ws/' + f, out[f][0]);
  }
  collectFiles();
}

// Format Document: [new text, error]
window.goFormatText = async function (text) {
  const kit = await goTools(window.IDLE_LANG_BASE || 'pyapp://localhost/lang/');
  const vfs = new Map([['/in.json', GO_BYTES.encode(JSON.stringify({ f: text }))]]);
  const r = await goTool(kit.idlego, ['idlego', 'fmt'], vfs);
  if (r.code) throw new Error(r.text);
  return JSON.parse(GO_TEXT.decode(vfs.get('/plan.json'))).f;
};
