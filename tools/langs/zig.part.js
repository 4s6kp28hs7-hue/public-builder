// --- Zig: the official compiler with LLVM (zig.wasm of the @ai-ecoverse/wasi-zig package) makes an object, its linker (lld)
// the program, all in memory; it then runs with runWasm. zig.bin (tools/langs/zig/build.mjs) has what the linker adds, already
// compiled: compiler_rt and the functions of the debugger.
// Zig on WebAssembly doesn't know its own call stack: the lines of a panic and of the errors returned by main are found here,
// with calls written in the program (cInstrument) where DWARF says. The debugger is the one of C.
let zigKit = null, zigLast = null;
const ZIG_KEEP = /^package\/lib\/(std\/|compiler\/test_runner\.zig$|init\/)/;

// Files in memory with folders: path → {data, len, t} or {dir: Set of names}
class ZigFiles {
  constructor() { this.m = new Map([['/', { dir: new Set() }]]); }
  static up(p) { return p.slice(0, p.lastIndexOf('/')) || '/'; }
  static nm(p) { return p.slice(p.lastIndexOf('/') + 1); }
  // the compiler knows what changed from the size, the date and this number
  static hash(b) { let h = 0x811c9dc5; for (let i = 0; i < b.length; i++) h = Math.imul(h ^ b[i], 0x01000193); return h >>> 0; }
  get(p) { return this.m.get(p); }
  dir(p) { if (this.m.has(p)) return; const u = ZigFiles.up(p); this.dir(u); this.m.set(p, { dir: new Set(), id: ZigFiles.hash(GO_BYTES.encode(p)) }); this.m.get(u).dir.add(ZigFiles.nm(p)); }
  put(p, d, id) {
    if (typeof d === 'string') d = GO_BYTES.encode(d);
    this.dir(ZigFiles.up(p));
    const n = { data: d, len: d.length, id: ZigFiles.hash(GO_BYTES.encode(p)), t: id === undefined ? ZigFiles.hash(d) + 1 : id };
    this.m.set(p, n); this.m.get(ZigFiles.up(p)).dir.add(ZigFiles.nm(p));
    return n;
  }
  read(p) { const n = this.m.get(p); return n && n.data ? n.data.subarray(0, n.len) : null; }
  remove(p) { if (!this.m.has(p)) return; for (const k of Array.from(this.m.keys())) if (k === p || k.startsWith(p + '/')) this.m.delete(k); this.m.get(ZigFiles.up(p)).dir.delete(ZigFiles.nm(p)); }
}

async function zigStart(base) {
  if (zigKit) return zigKit;
  const s = await goStream(base + 'zig/zig.tgz'), fs = new ZigFiles(), dec = new TextDecoder();
  let wasm = null;
  for (;;) {
    let h;
    try { h = await s.take(512); } catch (e) { break; }
    if (!h[0]) break;
    const text = function (a, n) { return dec.decode(h.subarray(a, a + n)).replace(/\0.*$/s, ''); };
    const size = parseInt(text(124, 12), 8) || 0, name = (text(345, 155) ? text(345, 155) + '/' : '') + text(0, 100), all = Math.ceil(size / 512) * 512;
    if (name === 'package/bin/zig.wasm') wasm = (await s.take(all)).subarray(0, size);
    else if (ZIG_KEEP.test(name) || window.zigLab.all && name.startsWith('package/lib/')) fs.put(name.slice(7), (await s.take(all)).slice(0, size), 1);
    else await s.skip(all);
  }
  s.close();
  if (!wasm || !fs.get('/lib/std/std.zig')) throw new Error('the package of Zig is damaged: remove Zig in Settings › Languages and run again');
  // its memory is declared as shared (threads), which a page can't have: the same number without that bit
  const r = new Bytes(wasm, 8);
  let min = 0, max = 0;
  while (r.p < wasm.length && !max) {
    const id = r.u8(), size = r.uleb(), end = r.p + size;
    if (id === 2) for (let n = r.uleb(); n > 0; n--) {
      let l = r.uleb(); r.p += l; l = r.uleb(); r.p += l;
      const kind = r.u8();
      if (kind === 0) r.uleb(); else if (kind === 2) { const at = r.p, f = r.u8(); min = r.uleb(); max = f & 1 ? r.uleb() : 65536; wasm[at] = f & ~2; }
      else break;
    }
    r.p = end;
  }
  const b = await goStream(base + 'zig.bin'), index = JSON.parse(GO_TEXT.decode(await b.take(goNumber(await b.take(4), 0))));
  for (const e of index) fs.put(e[0], await b.take(e[1]), 1);
  b.close();
  ['/cache', '/tmp', '/o', '/w'].forEach(function (d) { fs.dir(d); });
  zigKit = { bytes: wasm, min: min, max: max, fs: fs };
  return zigKit;
}

// Runs zig with files in memory: {code, text, out}. ready: the compiled module, if it was asked for before.
// Every time a new module: WebKit goes on optimizing the functions of a module that is used again, and with one as big as LLVM
// that stops everything (on an iPad Air 2020 the second program took 20 seconds, the third 40; like this always about 3)
async function zigTool(kit, argv, cwd, input, ready) {
  const module = await (ready || WebAssembly.compile(kit.bytes));
  const fs = kit.fs, enc = GO_BYTES, out = [], err = [], mem = new WebAssembly.Memory({ initial: kit.min, maximum: kit.max });
  const env = ['ZIG_LIB_DIR=/lib', 'ZIG_GLOBAL_CACHE_DIR=/cache', 'ZIG_LOCAL_CACHE_DIR=/cache', 'HOME=/tmp', 'NO_COLOR=1'].map(function (s) { return enc.encode(s + '\0'); });
  const args = ['zig'].concat(argv).map(function (s) { return enc.encode(s + '\0'); });
  const dv = function () { return new DataView(mem.buffer); }, u8 = function () { return new Uint8Array(mem.buffer); };
  const fds = new Map([[3, { path: cwd || '/', node: fs.get(cwd || '/'), pre: '.' }], [4, { path: '/', node: fs.get('/'), pre: '/' }]]);
  let next = 5, given = input ? enc.encode(input) : new Uint8Array(0);
  const norm = function (p) { const o = []; for (const s of p.split('/')) { if (s === '..') o.pop(); else if (s && s !== '.') o.push(s); } return '/' + o.join('/'); };
  const at = function (fd, p, l) { const s = GO_TEXT.decode(u8().slice(p, p + l)); return s[0] === '/' ? norm(s) : norm((fds.get(fd) || { path: '/' }).path + '/' + s); };
  const stat = function (b, n) {
    const d = dv(), t = BigInt(n.t || 1) * 1000000n;
    u8().fill(0, b, b + 64); d.setBigUint64(b, 1n, true); d.setBigUint64(b + 8, BigInt(n.id || 1), true); d.setUint8(b + 16, n.std ? 2 : n.dir ? 3 : 4); d.setBigUint64(b + 24, 1n, true);
    d.setBigUint64(b + 32, BigInt(n.data ? n.len : 0), true); d.setBigUint64(b + 40, t, true); d.setBigUint64(b + 48, t, true); d.setBigUint64(b + 56, t, true);
    return 0;
  };
  const each = function (v, n, r, f) { let t = 0; for (let i = 0; i < n; i++) { const p = dv().getUint32(v + i * 8, true), l = dv().getUint32(v + i * 8 + 4, true), k = f(p, l); t += k; if (k < l) break; } dv().setUint32(r, t, true); return 0; };
  const put = function (n, pos, p, l) {
    if (pos + l > n.data.length) { const b = new Uint8Array(Math.max(pos + l, n.data.length * 2, 4096)); b.set(n.data.subarray(0, n.len)); n.data = b; }
    n.data.set(new Uint8Array(mem.buffer, p, l), pos); n.len = Math.max(n.len, pos + l);
    return l;
  };
  const take = function (n, pos, p, l) { const k = Math.max(0, Math.min(l, n.len - pos)); if (k) u8().set(n.data.subarray(pos, pos + k), p); return k; };
  const list = function (l, c, s) { dv().setUint32(c, l.length, true); dv().setUint32(s, l.reduce(function (n, b) { return n + b.length; }, 0), true); return 0; };
  const fill = function (l, v, p) { l.forEach(function (b, i) { dv().setUint32(v + i * 4, p, true); u8().set(b, p); p += b.length; }); return 0; };
  const w = {
    args_sizes_get: function (c, s) { return list(args, c, s); }, args_get: function (v, p) { return fill(args, v, p); },
    environ_sizes_get: function (c, s) { return list(env, c, s); }, environ_get: function (v, p) { return fill(env, v, p); },
    clock_res_get: function (i, p) { dv().setBigUint64(p, 1000n, true); return 0; },
    clock_time_get: function (i, r, p) { dv().setBigUint64(p, BigInt(Math.round((i ? performance.now() : Date.now()) * 1000)) * 1000n, true); return 0; },
    random_get: function (p, l) { for (let o = 0; o < l; o += 65536) crypto.getRandomValues(new Uint8Array(mem.buffer, p + o, Math.min(65536, l - o))); return 0; },
    fd_prestat_get: function (fd, p) { const f = fds.get(fd); if (!f || !f.pre) return 8; dv().setUint32(p, 0, true); dv().setUint32(p + 4, 1, true); return 0; },
    fd_prestat_dir_name: function (fd, p) { u8()[p] = fds.get(fd).pre.charCodeAt(0); return 0; },
    fd_fdstat_get: function (fd, p) {
      const f = fds.get(fd);
      if (fd > 2 && !f) return 8;
      u8().fill(0, p, p + 24); dv().setUint8(p, fd < 3 ? 2 : f.node.dir ? 3 : 4); dv().setUint16(p + 2, f && f.app ? 1 : 0, true); dv().setBigUint64(p + 8, 0x1FFFFFFFn, true); dv().setBigUint64(p + 16, 0x1FFFFFFFn, true);
      return 0;
    },
    fd_fdstat_set_flags: function () { return 0; }, fd_sync: function () { return 0; }, sched_yield: function () { return 0; },
    fd_filestat_get: function (fd, b) { if (fd < 3) return stat(b, { std: 1 }); const f = fds.get(fd); return f ? stat(b, f.node) : 8; },
    path_filestat_get: function (fd, fl, p, l, b) { const n = fs.get(at(fd, p, l)); return n ? stat(b, n) : 44; },
    path_open: function (fd, df, p, l, of, rb, ri, ff, o) {
      const q = at(fd, p, l);
      let n = fs.get(q);
      if (!n) { if (!(of & 1) || !fs.get(ZigFiles.up(q))) return 44; n = fs.put(q, new Uint8Array(0), Date.now()); }
      else if ((of & 5) === 5) return 20; else if (of & 2 && !n.dir) return 54; else if (n.dir && of & 8) return 31; else if (of & 8) n.len = 0;
      fds.set(next, { path: q, node: n, pos: 0, app: ff & 1 }); dv().setUint32(o, next++, true);
      return 0;
    },
    fd_close: function (fd) { fds.delete(fd); return 0; },
    fd_read: function (fd, v, n, r) {
      if (fd < 3) return each(v, n, r, function (p, l) { const k = Math.min(l, given.length); u8().set(given.subarray(0, k), p); given = given.subarray(k); return k; });
      const f = fds.get(fd); if (!f) return 8; if (f.node.dir) return 31;
      return each(v, n, r, function (p, l) { const k = take(f.node, f.pos, p, l); f.pos += k; return k; });
    },
    fd_pread: function (fd, v, n, off, r) { if (fd < 3) return 70; const f = fds.get(fd); if (!f) return 8; if (f.node.dir) return 31; let o = Number(off); return each(v, n, r, function (p, l) { const k = take(f.node, o, p, l); o += k; return k; }); },
    fd_write: function (fd, v, n, r) {
      const f = fds.get(fd); if (fd > 2 && !f) return 8;
      return each(v, n, r, function (p, l) { if (fd < 3) { (fd === 1 ? out : err).push(u8().slice(p, p + l)); return l; } if (f.app) f.pos = f.node.len; put(f.node, f.pos, p, l); f.pos += l; return l; });
    },
    fd_pwrite: function (fd, v, n, off, r) { if (fd < 3) return 70; const f = fds.get(fd); if (!f) return 8; let o = Number(off); return each(v, n, r, function (p, l) { put(f.node, o, p, l); o += l; return l; }); },
    fd_seek: function (fd, off, wh, r) { const f = fds.get(fd); if (!f || f.node.dir) return 70; f.pos = Number(off) + (wh === 1 ? f.pos : wh === 2 ? f.node.len : 0); dv().setBigUint64(r, BigInt(f.pos), true); return 0; },
    fd_filestat_set_size: function (fd, s) { const n = (fds.get(fd) || {}).node, k = Number(s); if (!n || !n.data) return 8; if (k > n.data.length) { const b = new Uint8Array(k); b.set(n.data.subarray(0, n.len)); n.data = b; } else if (k > n.len) n.data.fill(0, n.len, k); n.len = k; return 0; },
    fd_readdir: function (fd, buf, len, ck, used) {
      const f = fds.get(fd); if (!f || !f.node.dir) return 8;
      const names = Array.from(f.node.dir), end = buf + len;
      let p = buf;
      for (let i = Number(ck); i < names.length && p < end; i++) {
        const nb = enc.encode(names[i]), a = new Uint8Array(24 + nb.length), h = new DataView(a.buffer), c = fs.get((f.path === '/' ? '' : f.path) + '/' + names[i]);
        h.setBigUint64(0, BigInt(i + 1), true); h.setBigUint64(8, BigInt(c.id || 1), true); h.setUint32(16, nb.length, true); h.setUint8(20, c.dir ? 3 : 4); a.set(nb, 24);
        const k = Math.min(a.length, end - p); u8().set(a.subarray(0, k), p); p += k;
      }
      dv().setUint32(used, p - buf, true);
      return 0;
    },
    path_create_directory: function (fd, p, l) { const q = at(fd, p, l); if (fs.get(q)) return 20; if (!fs.get(ZigFiles.up(q))) return 44; fs.dir(q); return 0; },
    path_unlink_file: function (fd, p, l) { const q = at(fd, p, l), n = fs.get(q); if (!n) return 44; if (n.dir) return 31; fs.remove(q); return 0; },
    path_remove_directory: function (fd, p, l) { const q = at(fd, p, l), n = fs.get(q); if (!n) return 44; if (!n.dir) return 54; if (n.dir.size) return 55; fs.remove(q); return 0; },
    path_rename: function (fd, p, l, f2, p2, l2) {
      const a = at(fd, p, l), b = at(f2, p2, l2), n = fs.get(a), t = fs.get(b);
      if (!n || !fs.get(ZigFiles.up(b))) return 44; if (t && t.dir && t.dir.size) return 55;
      const l1 = Array.from(fs.m.keys()).filter(function (k) { return k.startsWith(a + '/'); }).map(function (k) { return [k, fs.get(k)]; });
      fs.remove(a); fs.m.set(b, n); fs.get(ZigFiles.up(b)).dir.add(ZigFiles.nm(b));
      for (const e of l1) fs.m.set(b + e[0].slice(a.length), e[1]);
      return 0;
    },
    path_readlink: function () { return 28; }, path_filestat_set_times: function () { return 0; }, fd_filestat_set_times: function () { return 0; },
    poll_oneoff: function (i, o, n, r) { for (let k = 0; k < n; k++) { u8().fill(0, o + k * 32, o + k * 32 + 32); dv().setBigUint64(o + k * 32, dv().getBigUint64(i + k * 48, true), true); dv().setUint8(o + k * 32 + 10, dv().getUint8(i + k * 48 + 8)); } dv().setUint32(r, n, true); return 0; },
    proc_exit: function (c) { throw { idleExit: c }; }
  };
  const more = function (t) { return new Proxy(t, { get: function (x, k) { return x[k] || function () { return 52; }; } }); };
  const inst = await WebAssembly.instantiate(module, { wasi_snapshot_preview1: more(w), wasix_32v1: more({}), wasi: { 'thread-spawn': function () { return -1; } }, env: { memory: mem } });
  let code = 0;
  try { inst.exports._start(); } catch (e) { if (e && e.idleExit !== undefined) code = e.idleExit; else { code = 134; err.push(enc.encode('zig stopped: ' + ((e && e.message) || e) + '\n')); } }
  const text = function (l) { const all = new Uint8Array(l.reduce(function (n, b) { return n + b.length; }, 0)); let p = 0; for (const b of l) { all.set(b, p); p += b.length; } return GO_TEXT.decode(all); };
  return { code: code, text: text(err), out: text(out), memory: mem.buffer.byteLength };
}

// What DWARF says of a program in Zig: one unit for everything, the standard library too
class ZigDwarf extends Dwarf {
  // the paths are the ones of the app: the folder is /w, and lld writes ..///dir
  get every() { return true; }
  title(d) {
    // main.Dog.bark → Dog.bark
    const l = d.link && this.text(d.link);
    if (typeof l === 'string' && d.tag === 'sub') return l.replace(/__(anon|func)_\d+/g, '').replace(/^[^.]*\.(?=.)/, '');
    return d.name || '';
  }
}

// The names of the functions of a program: number → name
function wasmNames(custom) {
  const b = custom.name, out = new Map();
  if (!b) return out;
  const r = new Bytes(b);
  while (r.p < b.length) {
    const k = r.u8(), end = r.uleb() + r.p;
    if (k === 1) for (let n = r.uleb(); n > 0; n--) { const i = r.uleb(), l = r.uleb(); out.set(i, Bytes.dec.decode(b.subarray(r.p, r.p + l))); r.p += l; }
    r.p = end;
  }
  return out;
}

// Values as Zig writes them
class ZigView extends CView {
  constructor(dw, mem) { super(dw, mem, true); }
  std() { return ''; }
  isChar() { return false; }
  name(t) {
    if (!t) return 'void';
    const x = this.dw.type(t);
    if (t.name) return this.nice(t.name);
    switch (t.tag) {
      case 'ptr': return '*' + this.name(x);
      case 'ref': return this.name(x);
      case 'const': case 'volatile': return this.name(x);
      case 'array': return this.dims(t).map(function (n) { return '[' + (n < 0 ? '' : n) + ']'; }).join('') + this.name(x);
      case 'func': return 'fn';
    }
    return t.tag === 'class' ? 'struct' : t.tag;
  }
  nice(s) {
    s = s.replace(/@typeInfo\(@typeInfo\(@TypeOf\([^()]*\)\)\.@"fn"\.return_type\.\?\)\.error_union\.error_set/g, '').replace(/array_list\.Aligned\(([^(),]+(?:\([^()]*\))?),null\)/g, 'ArrayList($1)').replace(/\bhash_map\.(?:HashMap|Custom)\((\[\]const u8),(.+?),hash_map\.StringContext,80\)/g, 'StringHashMap($2)').replace(/array_hash_map\.Custom\((\[\]const u8),(.+?),array_hash_map\.StringContext,true\)/g, 'StringArrayHashMap($2)')
      .replace(/\bhash_map\.(?:HashMap|Custom)\(([^,]+),(.+?),hash_map\.AutoContext\([^()]*\),80\)/g, 'AutoHashMap($1,$2)').replace(/array_hash_map\.Custom\(([^,]+),(.+?),array_hash_map\.AutoContext\([^()]*\),(?:true|false)\)/g, 'AutoArrayHashMap($1,$2)').replace(/__(struct|union|enum|opaque|anon)_\d+/g, '.$1');
    // the module of the file that is running isn't said
    return this.root ? s.replace(this.root, '$1') : s;
  }
  // memory that Zig fills with 0xaa: undefined
  blank(a, n) { this.dv(); if (n < 2) return false; for (let i = 0; i < n; i++) if (this.bytes[a + i] !== 0xaa) return false; return true; }
  member(b, n) { return this.members(b).find(function (m) { return m.name === n; }); }
  kind(b) {
    if (b.zig !== undefined) return b.zig;
    const n = b.name || '', l = b.tag === 'class' ? this.members(b).map(function (m) { return m.name; }) : [], has = function (x, y) { return l.length === 2 && l.indexOf(x) >= 0 && l.indexOf(y) >= 0; };
    let k = '';
    if (n[0] === '[' && has('ptr', 'len')) k = 'slice';
    else if (n[0] === '?' && has('payload', 'some')) k = 'optional';
    else if (has('error', 'payload') || n.indexOf('!') >= 0 && l[0] === 'error') k = 'result';
    else if (has('payload', 'tag') && this.dw.bare(this.member(b, 'payload').t).tag === 'union') k = 'tagged';
    else if (/^array_list\.Aligned/.test(n) && this.member(b, 'items')) k = 'list';
    else if (/^hash_map\.Custom\(/.test(n) && this.member(b, 'metadata')) k = 'map';
    else if (/^array_hash_map\.Custom\(/.test(n) && this.member(b, 'entries')) k = 'arraymap';
    else if (/^hash_map\.HashMap\(/.test(n) && this.member(b, 'unmanaged')) k = 'mapof';
    return b.zig = k;
  }
  // [how many, i → {t, a}] of a slice, an array, a list or a map (a map: {key, value})
  items(b, a) {
    const T = this;
    if (b.tag === 'array') { const e = this.dw.type(b), z = this.size(e), n = Math.max(0, this.dims(b)[0]); return [n, function (i) { return { t: e, a: a + i * z }; }]; }
    const k = this.kind(b);
    if (k === 'slice') { const e = this.dw.type(this.dw.bare(this.member(b, 'ptr').t)), z = this.size(e), p = this.u32(a + this.member(b, 'ptr').at), n = this.u32(a + this.member(b, 'len').at); return !n ? [0, null] : n > 3e8 || !this.ok(p, n * z) ? null : [n, function (i) { return { t: e, a: p + i * z }; }]; }
    if (k === 'list') { const m = this.member(b, 'items'); return this.items(this.dw.bare(m.t), a + m.at); }
    if (k === 'mapof') { const m = this.member(b, 'unmanaged'); return this.items(this.dw.bare(m.t), a + m.at); }
    if (k === 'map') {
      // the header (values, keys, capacity) is before the metadata: a byte for every place, the top bit says that it's used
      const meta = this.u32(a + this.member(b, 'metadata').at), n = this.u32(a + this.member(b, 'size').at);
      if (!n || !meta) return [0, null];
      let head = null;
      for (const d of b.kids || []) if (d.tag === 'class' && /\.Header$/.test(d.name || '')) { head = d; break; }
      if (!head) return null;
      const at = meta - this.size(head), mv = this.member(head, 'values'), mk = this.member(head, 'keys'), cap = this.u32(at + this.member(head, 'capacity').at), kt = this.dw.type(this.dw.bare(mk.t)), vt = this.dw.type(this.dw.bare(mv.t));
      if (cap > 1e7 || !this.ok(meta, cap)) return null;
      const keys = this.u32(at + mk.at), vals = this.u32(at + mv.at), l = [];
      this.dv();
      for (let i = 0; i < cap && l.length < 2000; i++) if (this.bytes[meta + i] & 128) l.push({ key: { t: kt, a: keys + i * this.size(kt) }, value: vt ? { t: vt, a: vals + i * this.size(vt) } : null });
      return [n, function (i) { return l[i]; }];
    }
    if (k === 'arraymap') {
      // a MultiArrayList: the arrays of the fields one after the other
      const m = this.member(b, 'entries'), e = this.dw.bare(m.t), at = a + m.at, bytes = this.u32(at + this.member(e, 'bytes').at), n = this.u32(at + this.member(e, 'len').at), cap = this.u32(at + this.member(e, 'capacity').at);
      if (!n) return [0, null];
      const data = (b.kids || []).find(function (d) { return d.tag === 'class' && /\.Data$/.test(d.name || ''); });
      if (!data || cap > 1e7 || !this.ok(bytes, cap)) return null;
      let from = bytes, kt = null, vt = null;
      for (const f of this.members(data).sort(function (x, y) { return x.at - y.at; })) { const z = this.size(f.t), w = { t: f.t, a: from, z: z }; if (f.name === 'key') kt = w; else if (f.name === 'value') vt = w; from += z * cap; }
      return kt ? [n, function (i) { return { key: { t: kt.t, a: kt.a + i * kt.z }, value: vt && vt.z ? { t: vt.t, a: vt.a + i * vt.z } : null }; }] : null;
    }
    return null;
  }
  // ?*T is a pointer with that name on a typedef
  label(t) { const b = this.dw.bare(t); return t && t.tag === 'typedef' && t.name || b && b.name || ''; }
  byte(t) { const b = this.dw.bare(t); return !!b && b.tag === 'prim' && b.name === 'u8'; }
  // a []u8 is a text if it can be read as one
  string(p, n) {
    this.dv(); const cut = n > 300, b = this.bytes.slice(p, p + (cut ? 300 : n));
    for (const x of b) if (x < 9 || x > 13 && x < 32 && x !== 27) return null;
    try { return JSON.stringify(new TextDecoder('utf-8', { fatal: !cut }).decode(b)) + (cut ? '…' : ''); } catch (e) { return null; }
  }
  show(t, a, depth, m) {
    const T = this, dw = this.dw, d = depth || 0, b = dw.bare(t);
    if (!b) return '{}';
    const z = this.size(b);
    if (b.tag === 'none' || !z && b.tag !== 'array' && b.tag !== 'class') return b.name === 'void' ? '{}' : b.name || '{}';
    if (!this.ok(a, z)) return 'not readable (address 0x' + (a >>> 0).toString(16) + ')';
    if (!(m && m.bits) && z > 1 && this.blank(a, Math.min(z, 64))) return 'undefined';
    if (b.tag === 'prim') { const v = this.read(b, a, m); return b.enc === 2 ? String(v) : b.enc === 4 ? this.prim(b, v) : String(v); }
    if (b.tag === 'enum') {
      const v = this.read(b, a, m), e = (b.kids || []).find(function (k) { return k.tag === 'enumerator' && (k.value === v || typeof k.value === 'number' && k.value < 0 && k.value + 2 ** (8 * z) === v); });
      return e ? (/^error\.|^null$/.test(e.name) && b.name === 'anyerror' ? e.name : '.' + e.name) : '@enumFromInt(' + v + ')';
    }
    if (b.tag === 'ptr') return this.pointer(b, this.u32(a), d, this.label(t));
    if (b.tag === 'array') {
      const e = dw.type(b);
      if (this.byte(e)) { const n = Math.max(0, this.dims(b)[0]), s = n > 3 ? this.string(a, n) : null; if (s !== null) return s; }
      const it = this.items(b, a); return d > 4 ? '{…}' : this.many(it[0], '{ ', ' }', function (i) { const x = it[1](i); return T.show(x.t, x.a, d + 1); });
    }
    if (b.tag === 'union') {
      // no tag here: every reading of the same bytes
      return d > 3 ? '{…}' : this.fields(b, a, d);
    }
    if (b.tag !== 'class') return '?';
    const k = this.kind(b);
    if (k === 'optional') { const p = this.member(b, 'payload'), s = this.member(b, 'some'); return this.dv().getUint8(a + s.at) ? this.show(p.t, a + p.at, d) : 'null'; }
    if (k === 'result') { const p = this.member(b, 'payload'), e = this.member(b, 'error'); return this.dv().getUint16(a + e.at, true) ? this.show(e.t, a + e.at, d) : p ? this.show(p.t, a + p.at, d) : '{}'; }
    if (k === 'tagged') {
      const g = this.member(b, 'tag'), p = this.member(b, 'payload'), n = this.show(g.t, a + g.at, d), x = this.member(dw.bare(p.t), n.slice(1));
      return x && this.size(x.t) ? '.{ ' + n + ' = ' + this.show(x.t, a + p.at + x.at, d + 1) + ' }' : n;
    }
    const it = k ? this.items(b, a) : null;
    if (k && !it) return 'undefined';
    if (k === 'slice') { const x = this.member(b, 'ptr'), e = dw.type(dw.bare(x.t)); if (this.byte(e)) { const s = !it[0] ? '""' : this.string(this.u32(a + x.at), it[0]); if (s !== null) return s; } }
    if (k) {
      if (d > 3) return '{… ' + it[0] + '}';
      if (!it[0]) return '{}';
      return this.many(it[0], '{ ', ' }', function (i) { const x = it[1](i); if (!x) return '…'; return x.key ? T.show(x.key.t, x.key.a, d + 1) + (x.value ? ': ' + T.show(x.value.t, x.value.a, d + 1) : '') : T.show(x.t, x.a, d + 1); });
    }
    return d > 4 ? '.{…}' : this.fields(b, a, d);
  }
  fields(b, a, d) {
    const l = this.members(b), T = this;
    if (!l.length) return '.{}';
    // a struct of the library inside another: only its name (an allocator, a reader…)
    if (/^(mem\.Allocator|Io\.|Io$|process\.|heap\.|debug\.)/.test(b.name || '') && d > 0) return this.name(b);
    const tuple = l.every(function (m, i) { return m.name === String(i); });
    let s = '';
    for (const m of l) { if (s.length > 700) { s += ', …'; break; } s += (s ? ', ' : '') + (tuple ? '' : '.' + m.name + ' = ') + this.show(m.t, a + (m.bits && m.at === 0 ? 0 : m.at), d + 1, m); }
    return '.{ ' + s + ' }';
  }
  pointer(b, p, d, label) {
    const x = this.dw.type(b), y = this.dw.bare(x), hex = '0x' + (p >>> 0).toString(16), n = label || b.name || '';
    if (!p) return n[0] === '?' ? 'null' : hex;
    if (p === 0xaaaaaaaa || p === -0x55555556) return 'undefined';
    if (!y || y.tag === 'func') return y ? hex + ' function' : hex;
    if (/^\??\[\*:0\]/.test(n) && this.byte(y)) { this.dv(); let e = p; while (e < this.bytes.length && this.bytes[e] && e - p < 301) e++; return this.string(p, e - p) || hex; }
    if (/^\??\[\*/.test(n) || d > 1 || !this.ok(p, this.size(y))) return hex;
    return hex + ' → ' + this.show(x, p, Math.max(d + 1, 2));
  }
}

// WATCH and the Debug Console: x + 1, p.age, list.items[0], opt.?, ptr.*, a.len, p.kind == .dog, x = 5
class ZigEval extends CEval {
  run(src) {
    const parts = src.split(/("(?:[^"\\]|\\.)*")/);
    for (let i = 0; i < parts.length; i += 2) parts[i] = parts[i].replace(/\band\b/g, '&&').replace(/\bor\b/g, '||').replace(/\.\*/g, '.__at').replace(/\.\?/g, '.__some').replace(/@"[^"]*"/g, function (s) { return s.slice(2, -1); }).replace(/(\d)_(?=\d)/g, '$1').replace(/\b0o([0-7]+)/g, function (a, o) { return String(parseInt(o, 8)); });
    return super.run(parts.join(''));
  }
  text(v) { if (v.k === 'tag') return '.' + v.v; if (v.k === 'null') return 'null'; return super.text(v); }
  atom() {
    const t = this.l[this.i];
    if (t && t.o === '.' && this.l[this.i + 1] && this.l[this.i + 1].id) { this.i += 2; return { k: 'tag', v: this.l[this.i - 1].id }; }
    if (t && t.id === 'null') { this.i++; return { k: 'null', v: null }; }
    if (t && t.id === 'undefined') throw new Error("undefined can't be used here");
    if (t && t.id && t.id[0] === '@') throw new Error("functions can't be called here: only variables and operators");
    try { return super.atom(); } catch (e) { throw new Error(String(e.message).replace(/ \(and size\(\).*\)/, '')); }
  }
  // the pointers are followed by themselves
  through(v) { let b = v.t && this.w.dw.bare(v.t); while (b && b.tag === 'ptr' && !/^\??\[\*/.test(this.w.label(v.t))) { v = this.at(b, this.val(v)); b = this.w.dw.bare(v.t); } return v; }
  val(v) {
    if (v.a === undefined) return v.v;
    const b = this.w.dw.bare(v.t);
    if (b.tag === 'enum') return this.w.show(v.t, v.a, 0, v.m);
    if (b.tag === 'class') {
      const k = this.w.kind(b);
      if (k === 'optional') { const s = this.w.member(b, 'some'), p = this.w.member(b, 'payload'); return this.w.dv().getUint8(v.a + s.at) ? this.val({ t: p.t, a: v.a + p.at }) : null; }
      if (k === 'tagged') { const g = this.w.member(b, 'tag'); return this.w.show(g.t, v.a + g.at, 0); }
      if (k === 'slice') { const it = this.w.items(b, v.a), x = this.w.member(b, 'ptr'); if (it && this.w.byte(this.w.dw.type(this.w.dw.bare(x.t)))) { this.w.dv(); const p = this.w.u32(v.a + x.at); return new TextDecoder().decode(this.w.bytes.slice(p, p + it[0])); } }
      throw new Error('a ' + this.w.name(v.t) + " can't be used in this operation");
    }
    if (b.tag === 'ptr') { const p = this.w.u32(v.a); return p === 0 && this.w.label(v.t)[0] === '?' ? null : p; }
    return super.val(v);
  }
  target(v) { return v.k === 'null' || v.k === 'tag' ? null : super.target(v); }
  op(o, a, b) {
    if (o === '==' || o === '!=') {
      const f = (v) => v.k === 'tag' ? '.' + v.v : this.val(v), x = f(a), y = f(b);
      if (x === null || y === null || typeof x === 'string' || typeof y === 'string') return { k: 'bool', v: (x === y) === (o === '==') };
    }
    if (o === '/' && !this.real(a) && !this.real(b) && Number(this.val(b)) === 0) throw new Error('division by zero');
    return super.op(o, a, b);
  }
  assign() {
    const at = this.i, a = this.cond(), t = this.l[this.i];
    if (!t || t.o !== '=' || !a.t || a.a === undefined) { this.i = at; return super.assign(); }
    let x = a, b = this.w.dw.bare(a.t);
    if (b.tag !== 'enum' && this.w.kind(b) !== 'optional') { this.i = at; return super.assign(); }
    this.i++;
    const v = this.assign();
    if (b.tag === 'enum') {
      const e = v.k === 'tag' && (b.kids || []).find(function (k) { return k.tag === 'enumerator' && k.name === v.v; });
      if (!e) throw new Error('a value of ' + this.w.name(a.t) + ' is needed, like .' + ((b.kids || [{}])[0].name || 'name'));
      this.w.write(this.w.dw.type(b) || b, a.a, e.value); return a;
    }
    const s = this.w.member(b, 'some'), p = this.w.member(b, 'payload');
    if (v.k !== 'null') this.w.write(p.t, a.a + p.at, this.val(v));
    this.w.dv().setUint8(a.a + s.at, v.k === 'null' ? 0 : 1);
    return x;
  }
  post(v) {
    for (;;) {
      if (this.is('[')) {
        const i = Number(this.val(this.assign())); this.need(']');
        if (v.k) throw new Error("[ ] can't be used here");
        let b = this.w.dw.bare(v.t);
        if (b.tag === 'ptr' && /^\??\[\*/.test(this.w.label(v.t))) { v = this.at(b, this.val(v) + i * (this.w.size(this.w.dw.type(b)) || 1)); continue; }
        v = this.through(v); b = this.w.dw.bare(v.t);
        const it = b.tag === 'array' || this.w.kind(b) === 'slice' ? this.w.items(b, v.a) : null;
        if (!it) throw new Error("[ ] can't be used with " + this.w.name(v.t));
        if (!(i >= 0 && i < it[0])) throw new Error('index out of bounds: index ' + i + ', len ' + it[0]);
        v = it[1](i);
      } else if (this.l[this.i] && this.l[this.i].o === '.') {
        this.i++;
        const t = this.l[this.i++], n = t && (t.id || t.n);
        if (!n) throw new Error('a name is needed after .');
        if (n === '__at') { const b = v.t && this.w.dw.bare(v.t); if (!b || b.tag !== 'ptr') throw new Error('.* needs a pointer'); v = this.at(b, this.val(v)); continue; }
        if (n === '__some') {
          const b = v.t && this.w.dw.bare(v.t);
          if (b && b.tag === 'ptr') { if (!this.val(v)) throw new Error('it is null'); continue; }
          if (!b || this.w.kind(b) !== 'optional') throw new Error('.? needs an optional');
          if (!this.w.dv().getUint8(v.a + this.w.member(b, 'some').at)) throw new Error('it is null');
          const p = this.w.member(b, 'payload'); v = { t: p.t, a: v.a + p.at }; continue;
        }
        if (!v.t || v.a === undefined) throw new Error('there is no ' + n + ' here');
        v = this.through(v);
        const b = this.w.dw.bare(v.t);
        if (b.tag === 'array' && n === 'len') { v = { k: 'int', v: this.w.dims(b)[0], w: [32, true] }; continue; }
        if (this.l[this.i] && this.l[this.i].o === '(') throw new Error("functions can't be called here: only variables and operators");
        let m = b.tag === 'class' || b.tag === 'union' ? this.w.member(b, n) : null;
        if (!m && b.tag === 'class' && this.w.kind(b) === 'tagged') { const p = this.w.member(b, 'payload'), on = this.val(v); if (on !== '.' + n) throw new Error('the active field is ' + on); m = this.w.member(this.w.dw.bare(p.t), n); if (m) m = Object.assign({}, m, { at: m.at + p.at }); }
        if (!m) throw new Error(this.w.name(v.t) + ' has no field ' + n);
        v = { t: m.t, a: v.a + m.at, m: m };
      } else return v;
    }
  }
}

// The lines of the panics and of the errors that are returned: what the calls written in the program do, with Run and with Debug
class ZigTrace {
  constructor(all, shown, text) { this.all = all; this.shown = shown; this.text = text; this.at = null; this.st = 0; }
  imports(mem) {
    const T = this;
    return {
      mark: function (id) { T.at = [id]; try { throw new Error('x'); } catch (e) { T.calls = T.stack(String(e.stack)); } },
      // instead of returnError of Zig: the address it would keep is the number of the line
      trace: function (p, id) {
        const d = new DataView(mem().buffer), n = d.getUint32(p, true), l = d.getUint32(p + 8, true);
        T.st = p; if (n < l) d.setUint32(d.getUint32(p + 4, true) + 4 * n, 0x7a000000 + id, true);
        d.setUint32(p, n + 1, true);
      }
    };
  }
  // the functions of the user in the stack of JavaScript, without the one of the panic
  stack(s, whole) { const l = []; for (const m of s.matchAll(/wasm-function\[(\d+)\]/g)) { const f = this.all.byNumber.get(+m[1]); if (f) l.push(f); } return whole ? l : l.slice(1, 12).map(function (f) { return f.title; }); }
  line(id) {
    const m = this.all.marks[id], src = (this.text(m.file) || '').split('\n')[m.line - 1];
    post('err', this.shown(m.file) + ':' + m.line + ':' + m.col + ': in ' + m.func);
    if (src !== undefined) { const cut = src.length - src.trimStart().length; post('err', '    ' + src.trim()); if (m.col > cut) post('err', '    ' + ' '.repeat(m.col - 1 - cut) + '^'); }
    return m;
  }
  panic() { const m = this.line(this.at[0]); if (this.calls.length) post('err', '    called by ' + this.calls.join(' < ')); return m; }
  // where the error was born, and the functions that gave it back
  errors(mem) {
    if (!this.st) return null;
    const d = new DataView(mem().buffer), n = Math.min(d.getUint32(this.st, true), d.getUint32(this.st + 8, true)), p = d.getUint32(this.st + 4, true);
    const l = [];
    let first = null;
    for (let i = 0; i < n && i < 20; i++) { const m = this.all.marks[d.getUint32(p + 4 * i, true) - 0x7a000000]; if (m) l.push(m); }
    // what an inline function gives back on the same line is said once
    l.forEach((m, i) => { const y = l[i + 1]; if (y && y.line === m.line && y.func === m.func && y.file === m.file) return; this.line(this.all.marks.indexOf(m)); first = first || m; });
    return first;
  }
}

class ZigDebug extends CDebug {
  constructor(conf, all, root) { super(conf, all, true); this.root = root; }
  begin(mem, flush) { this.view = new ZigView(this.all.dw, mem); this.view.root = this.root; this.flush = flush; }
  eval() { return new ZigEval(this.view, (n) => this.find(n)); }
  find(name) {
    const v = this.vars().find(function (x) { return x.name === name; });
    if (v) return { t: v.t, a: v.a };
    const g = this.all.dw.globals.find(function (x) { return x.name === name; });
    return g ? { t: g.type, a: g.addr } : null;
  }
}

// zig run, zig build-exe (only the errors), zig test, zig fmt, zig init. o: {file, args, debug, check, mode, flags}
async function runZig(files, dir, o, base) {
  const all = JSON.parse(files), inside = dir ? dir + '/' : '', full = inside + (o.file || '');
  const shown = function (f) { return f.startsWith(inside) ? f.slice(inside.length) : f; };
  const stop = function () { throw { zigExit: 1 }; };
  try {
    if (!zigKit) post('info', 'Starting Zig…');
    const kit = await zigStart(base), fs = kit.fs;
    if (o.mode === 'fmt') { await zigFmt(kit, all, o, files, dir, shown); post('done', ''); return; }
    if (o.mode === 'init') {
      await syncFiles(files, dir);
      const name = (dir.split('/').pop() || 'app').replace(/\W+/g, '_');
      pyodide.FS.mkdirTree('src');
      pyodide.FS.writeFile('src/main.zig', 'const std = @import("std");\n\npub fn main() !void {\n    std.debug.print("Hello from {s}!\\n", .{"' + name + '"});\n}\n\ntest "simple test" {\n    try std.testing.expectEqual(4, 2 + 2);\n}\n');
      collectFiles();
      post('out', 'info: created src/main.zig'); post('info', 'zig run src/main.zig runs it, zig test src/main.zig runs its tests');
      post('done', '');
      return;
    }
    if (all[full] === undefined) { post('err', "error: unable to load '" + (o.file || dir) + "': FileNotFound"); stop(); }
    const test = o.mode === 'test' || !/^\s*(pub|export)\s+(export\s+)?fn\s+main\b/m.test(all[full]) && /^\s*test\b/m.test(all[full]), debug = !!o.debug;
    const flags = (o.flags || []).slice(), src = {};
    for (const f of Object.keys(all)) if (typeof all[f] === 'string' && (f.startsWith(inside) || !dir)) src[f] = all[f];
    const key = JSON.stringify([full, test, flags, src]);
    let made = zigLast && zigLast.key === key && !o.check ? zigLast.wasm : null;
    if (!made) {
      zigLast = null;
      // only the files under the folder of the program, like Zig wants
      fs.remove('/w'); fs.remove('/o'); fs.dir('/w'); fs.dir('/o'); if (fs.get('/cache/tmp')) fs.remove('/cache/tmp');
      for (const f of Object.keys(src)) fs.put('/w/' + f, src[f]);
      const opt = flags.some(function (f) { return /^-O/.test(f); }) ? [] : ['-ODebug'];
      const cwd = '/w' + (dir ? '/' + dir : '');
      const linker = o.check ? null : WebAssembly.compile(kit.bytes);
      const r = await zigTool(kit, (test ? ['test-obj', '--test-no-exec'] : ['build-obj']).concat(['/w/' + full, '-target', 'wasm32-wasi', '-fllvm', '-fsingle-threaded', '-ferror-tracing'], opt, flags, ['-femit-bin=/o/a.o']), cwd);
      if (r.code) {
        let first = true;
        for (let l of r.text.replace(/\n+$/, '').split('\n')) {
          const m = /^\/w\/(.+?):(\d+):(\d+): (.*)$/.exec(l);
          // where the library calls main: it says nothing to who reads
          if (/^referenced by:$|^ {4}(callMain|startWasi|wasi_start|main2|_start)\b|reference\(s\) hidden; use/.test(l)) continue;
          l = l.replace(/\/w\/((?:[^\s:]|\\ )+)/g, function (a, f) { return src[f] === undefined ? a : shown(f); });
          post('err', m ? shown(m[1]) + ':' + m[2] + ':' + m[3] + ': ' + m[4] : l);
          if (m && first && /^error: /.test(m[4])) { first = false; post('errat', JSON.stringify([m[1], +m[2], m[4].slice(7)])); }
        }
        stop();
      }
      if (o.check) { post('done', ''); return; }
      const k = await zigTool(kit, ['wasm-ld', '-o', '/o/a.wasm', '/o/a.o', '/crt.a', '/dbg.o', '--threads=1', '--stack-first', '-z', 'stack-size=16777216', '--import-undefined'], cwd, '', linker);
      if (k.code) { post('err', (k.text || k.out).trim().replace(/^wasm-ld: /, '')); stop(); }
      made = fs.read('/o/a.wasm').slice();
      fs.remove('/o'); fs.dir('/o');
      zigLast = { key: key, wasm: made };
    }
    // --- run
    const r = cInstrument(made, all, { dwarf: ZigDwarf, light: !debug, panic: /^debug\.(FullPanic\(.*\)\.\w+|panic(Extra)?|defaultPanic)(__\w+)?$/, trace: /^lang\.returnError$/ }), info = r[1];
    const tr = new ZigTrace(info, shown, function (f) { return all[f]; }), root = new RegExp('(^|[^\\w.])' + (o.file || '').replace(/\.zig$/, '').replace(/\W/g, '\\$&') + '\\.(?=[A-Za-z_@.])', 'g');
    let d = null, mem = null, marked = false, panic = false, deep = false;
    if (debug) { if (info.stops.length < 2) post('info', 'The debugger found no line of this program where it can stop: it runs without stopping.'); d = new ZigDebug(o.debug, info, root); }
    const say = function (m, text, tell) { if (m && !marked) { marked = true; tell(); post('errat', JSON.stringify([m.file, m.line, text])); } };
    let message = '', blank = false;
    // std.debug.print writes to stderr: it's what programs print, not an error
    const red = function (l) { post('err', l); return null; };
    window.runWasm('', files, dir, 'main', test ? [] : o.args || [], {
      bytes: r[0], tmp: true, mixed: true, argv: [(o.file || 'main').replace(/\.zig$/, '')], env: { HOME: '/', USER: 'idle', TMPDIR: '/tmp' },
      where: d ? function () { return d.where(); } : null,
      imports: function (im, m, flush) { mem = m; if (d) d.begin(m, flush); im.idle = Object.assign(d ? d.imports() : { line: function () {}, enter: function () {}, leave: function () {} }, tr.imports(m)); },
      onOut: function (l, tell) {
        const p = /^(?:thread \d+ )?panic: (.*)$/.exec(l), e = /^error: (.*)$/.exec(l), after = blank;
        blank = false;
        if (after && !l) return null;
        if (p) { message = 'panic: ' + p[1]; panic = true; return red(l); }
        if (e) { message = 'error: ' + e[1]; return red(l); }
        const f = test && /^\d+\/\d+ .*?\.\.\.(.*)$/.exec(l);
        if (f && /^FAIL/.test(f[1])) { message = f[1]; return red(l); }
        if (/^Cannot print stack trace: /.test(l)) {
          blank = true;
          if (panic) { if (tr.at) say(tr.panic(), message, tell); panic = false; return null; }
          say(tr.errors(mem), message, tell);
          return null;
        }
        return l === '(empty stack trace)' ? null : l;
      },
      // a panic ends with a trap, that was already told
      trap: function (e, tell) {
        const t = String((e && e.message) || e);
        if (/nreachable/.test(t) && message.startsWith('panic')) return true;
        if (/call stack|stack size/.test(t) && !deep) { deep = true; post('err', 'panic: stack overflow (too much recursion)');
          const l = tr.stack(String((e && e.stack) || ''), true), w = d && d.where(), at = w || l.length && [l[0].at, l[0].line];
          if (at) { post('err', shown(at[0]) + ':' + at[1] + ': in ' + (w ? d.all.funcs[d.top().f] : l[0]).title); post('errat', JSON.stringify([at[0], at[1], 'stack overflow'])); }
          return true; }
        return false;
      },
      end: function (code, tell) { if (code && message) tell(); }
    });
  } catch (e) {
    if (!e || e.zigExit === undefined) { zigLast = null; post('err', 'Runtime error: ' + String((e && e.message) || e)); }
    post('done', '');
  }
}

async function zigFormat(kit, text) {
  const r = await zigTool(kit, ['fmt', '--stdin'], '/', text);
  if (!r.code) return [r.out, ''];
  const m = /^<?stdin>?:(\d+):(\d+): (?:error: )?(.*)/m.exec(r.text);
  return [text, m ? m[1] + ':' + m[2] + ': ' + m[3] : r.text.split('\n')[0]];
}
// zig fmt [--check] files
async function zigFmt(kit, all, o, files, dir, shown) {
  await syncFiles(files, dir);
  for (const f of o.files || []) {
    const r = await zigFormat(kit, all[f]);
    if (r[1]) { const at = /^(\d+):\d+: (.*)/.exec(r[1]); post('err', shown(f) + ':' + r[1]); if (at) post('errat', JSON.stringify([f, +at[1], at[2]])); continue; }
    if (r[0] === all[f]) continue;
    post('out', shown(f));
    if (o.write) pyodide.FS.writeFile('/home/pyodide/ws/' + f, r[0]);
  }
  collectFiles();
}
window.zigFormatText = async function (text) { return await zigFormat(await zigStart(window.IDLE_LANG_BASE || 'pyapp://localhost/lang/'), text); };
// for tools/langs/zig/build.mjs
window.zigLab = { start: zigStart, tool: zigTool };
