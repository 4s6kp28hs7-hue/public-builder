// --- C and C++ in the debugger. clang makes the program with -O0 -gdwarf-4 and dbg.c, which imports three functions: here calls
// to them are written in the WebAssembly code (where DWARF says that a line starts, and at the start and the end of every
// function of the user), and DWARF tells where the variables are in memory and what their types are.

class Bytes {
  constructor(u8, p, end) { this.b = u8; this.v = new DataView(u8.buffer, u8.byteOffset, u8.byteLength); this.p = p || 0; this.end = end === undefined ? u8.length : end; }
  u8() { return this.b[this.p++]; }
  u16() { const x = this.v.getUint16(this.p, true); this.p += 2; return x; }
  u32() { const x = this.v.getUint32(this.p, true); this.p += 4; return x; }
  u64() { const x = this.v.getBigUint64(this.p, true); this.p += 8; return x; }
  uleb() { let r = 0, m = 1, x; do { x = this.b[this.p++]; r += (x & 127) * m; m *= 128; } while (x & 128); return r; }
  sleb() { let r = 0, m = 1, x; do { x = this.b[this.p++]; r += (x & 127) * m; m *= 128; } while (x & 128); return x & 64 ? r - m : r; }
  str() { let e = this.p; while (this.b[e]) e++; const s = Bytes.dec.decode(this.b.subarray(this.p, e)); this.p = e + 1; return s; }
}
Bytes.dec = new TextDecoder();
function leb(n) { const o = []; do { let x = n % 128; n = Math.floor(n / 128); if (n) x |= 128; o.push(x); } while (n); return o; }
function sleb(n) { const o = []; for (;;) { const x = n & 127; n >>= 7; if ((n === 0 && !(x & 64)) || (n === -1 && (x & 64))) { o.push(x); return o; } o.push(x | 128); } }

// The parts of a WebAssembly module
function wasmParts(u8) {
  const r = new Bytes(u8, 8), out = { list: [], custom: {} };
  while (r.p < u8.length) {
    const at = r.p, id = r.u8(), size = r.uleb(), start = r.p;
    const s = { id: id, at: at, start: start, end: start + size };
    if (id === 0) { const n = r.uleb(); s.name = Bytes.dec.decode(u8.subarray(r.p, r.p + n)); out.custom[s.name] = u8.subarray(r.p + n, s.end); }
    out.list.push(s); r.p = s.end;
  }
  return out;
}

// The next instruction (r is at its first byte)
function wasmSkip(r) {
  const op = r.u8();
  if (op === 0x02 || op === 0x03 || op === 0x04 || op === 0x06) r.sleb();
  else if (op === 0x1f) { r.sleb(); for (let n = r.uleb(); n > 0; n--) { const k = r.u8(); if (k < 2) r.uleb(); r.uleb(); } }
  else if (op === 0x0e) { for (let n = r.uleb(); n >= 0; n--) r.uleb(); }
  else if (op === 0x11 || op === 0x13) { r.uleb(); r.uleb(); }
  else if (op === 0x1c) { for (let n = r.uleb(); n > 0; n--) r.sleb(); }
  else if (op === 0x07 || op === 0x08 || op === 0x09 || op === 0x0c || op === 0x0d || op === 0x10 || op === 0x12 || op === 0x14 || op === 0x15 || op === 0x18
    || (op >= 0x20 && op <= 0x26) || op === 0x3f || op === 0x40 || op === 0xd2 || op === 0xd5 || op === 0xd6) r.uleb();
  else if (op === 0xd0) r.sleb();
  else if (op >= 0x28 && op <= 0x3e) { const a = r.uleb(); if (a & 64) r.uleb(); r.uleb(); }
  else if (op === 0x41) r.sleb();
  else if (op === 0x42) { while (r.u8() & 128); }
  else if (op === 0x43) r.p += 4;
  else if (op === 0x44) r.p += 8;
  else if (op === 0xfc) { const k = r.uleb(); if (k === 8 || k === 10 || k === 12 || k === 14) { r.uleb(); r.uleb(); } else if (k === 9 || k === 11 || k === 13 || k > 14) r.uleb(); }
  else if (op === 0xfd) { const k = r.uleb(); if (k <= 11 || k === 92 || k === 93) { const a = r.uleb(); if (a & 64) r.uleb(); r.uleb(); } else if (k === 12 || k === 13) r.p += 16; else if (k >= 21 && k <= 34) r.p++; else if (k >= 84 && k <= 91) { const a = r.uleb(); if (a & 64) r.uleb(); r.uleb(); r.p++; } }
  else if (op === 0xfe) { const k = r.uleb(); if (k === 3) r.p++; else { r.uleb(); r.uleb(); } }
  return op;
}

const DW = { 0x01: 'array', 0x02: 'class', 0x04: 'enum', 0x05: 'param', 0x0b: 'block', 0x0d: 'member', 0x0f: 'ptr', 0x10: 'ref', 0x11: 'unit', 0x13: 'class', 0x15: 'func',
  0x16: 'typedef', 0x17: 'union', 0x1c: 'base', 0x1f: 'memptr', 0x21: 'range', 0x24: 'prim', 0x26: 'const', 0x28: 'enumerator', 0x2e: 'sub', 0x2f: 'tparam', 0x34: 'var', 0x35: 'volatile',
  0x37: 'const', 0x39: 'ns', 0x3b: 'none', 0x42: 'ref', 0x47: 'const' };
const DWA = { 0x02: 'loc', 0x03: 'name', 0x0b: 'size', 0x0d: 'bits', 0x11: 'low', 0x12: 'high', 0x1c: 'value', 0x2f: 'upper', 0x31: 'origin', 0x34: 'artificial', 0x37: 'count', 0x38: 'at', 0x3a: 'file',
  0x3b: 'line', 0x3c: 'decl', 0x3e: 'enc', 0x40: 'frame', 0x47: 'spec', 0x49: 'type', 0x55: 'ranges', 0x6e: 'link', 0x6b: 'bitAt', 0x10: 'lines', 0x1b: 'dir' };

// What DWARF 4 says of the user's files. known(path) → is it a file of the folder
class Dwarf {
  constructor(custom, known) {
    this.c = custom; this.known = known; this.units = []; this.funcs = []; this.globals = []; this.rows = [];
    const info = custom['.debug_info'];
    if (!info) return;
    for (let p = 0; p < info.length;) p = this.unit(info, p);
  }
  abbrevs(at) {
    this.abb = this.abb || {};
    if (this.abb[at]) return this.abb[at];
    const r = new Bytes(this.c['.debug_abbrev'], at), t = {};
    for (;;) {
      const code = r.uleb(); if (!code) break;
      const a = { tag: DW[r.uleb()] || '', kids: r.u8() === 1, at: [] };
      for (;;) { const n = r.uleb(), f = r.uleb(); if (!n && !f) break; a.at.push([DWA[n], f]); }
      t[code] = a;
    }
    return this.abb[at] = t;
  }
  form(r, f, unit) {
    switch (f) {
      case 0x01: return r.u32();
      case 0x03: { const n = r.u16(); r.p += n; return r.b.subarray(r.p - n, r.p); }
      case 0x04: { const n = r.u32(); r.p += n; return r.b.subarray(r.p - n, r.p); }
      case 0x05: return r.u16();
      case 0x06: return r.u32();
      case 0x07: return Number(r.u64());
      case 0x08: return r.str();
      case 0x09: case 0x18: { const n = r.uleb(); r.p += n; return r.b.subarray(r.p - n, r.p); }
      case 0x0a: { const n = r.u8(); r.p += n; return r.b.subarray(r.p - n, r.p); }
      case 0x0b: case 0x0c: return r.u8();
      case 0x0d: return r.sleb();
      case 0x0e: return { str: r.u32() };
      case 0x0f: return r.uleb();
      case 0x10: return r.u32();
      case 0x11: return unit + r.u8();
      case 0x12: return unit + r.u16();
      case 0x13: return unit + r.u32();
      case 0x15: return unit + r.uleb();
      case 0x17: return r.u32();
      case 0x19: return 1;
      case 0x20: return Number(r.u64());
      default: throw new Error('DWARF form ' + f);
    }
  }
  text(s) { if (s && s.str !== undefined) { return new Bytes(this.c['.debug_str'], s.str).str(); } return s; }
  unit(info, at) {
    const r = new Bytes(info, at), len = r.u32(), end = r.p + len, version = r.u16();
    if (version !== 4) return end;
    const abb = this.abbrevs(r.u32()); r.u8();
    const u = { at: at, die: new Map() };
    let node = null, first = true, skip = false;
    while (r.p < end) {
      const off = r.p, code = r.uleb();
      if (!code) { node = node && node.up; if (!node) break; continue; }
      const a = abb[code], d = { off: off, tag: a.tag, up: node, kids: null, unit: u };
      for (const x of a.at) {
        const v = this.form(r, x[1], at);
        if (x[0]) { d[x[0]] = x[0] === 'name' ? this.text(v) : v; if (x[0] === 'high') d.highIs = x[1]; }
      }
      if (first) {
        first = false;
        u.name = String(d.name || '').replace(/^(\.?\/)+/, '');
        if (!this.every && !this.known(u.name)) { skip = true; break; }
        u.files = this.lines(d.lines);
        this.units.push(u);
      }
      u.die.set(off, d);
      if (node) (node.kids || (node.kids = [])).push(d);
      if (a.kids) node = d;
    }
    if (!skip) this.collect(u);
    return end;
  }
  lines(at) {
    const r = new Bytes(this.c['.debug_line'], at), len = r.u32(), end = r.p + len;
    r.u16(); const hl = r.u32(), prog = r.p + hl, min = r.u8(); r.u8();
    const dflt = r.u8(), base = (r.u8() << 24) >> 24, range = r.u8(), opb = r.u8(), lens = [0];
    for (let i = 1; i < opb; i++) lens.push(r.u8());
    const dirs = [''], files = [''];
    for (;;) { const s = r.str(); if (!s) break; dirs.push(s); }
    for (;;) { const s = r.str(); if (!s) break; const d = r.uleb(); r.uleb(); r.uleb(); files.push(this.clean((dirs[d] ? dirs[d] + '/' : '') + s)); }
    const mine = files.map((f) => this.known(f));
    r.p = prog;
    let addr = 0, file = 1, line = 1, stmt = !!dflt, pro = false, col = 0;
    const seq = [];
    const row = (last) => { seq.push({ addr: addr, line: line, file: files[file], mine: mine[file], stmt: stmt, pro: pro, last: last, col: col }); pro = false; };
    while (r.p < end) {
      const op = r.u8();
      if (op >= opb) { const x = op - opb; addr += Math.floor(x / range) * min; line += base + x % range; row(false); continue; }
      switch (op) {
        case 0: { const n = r.uleb(), q = r.p + n, s = r.u8(); if (s === 1) { row(true); addr = 0; file = 1; line = 1; stmt = !!dflt; } else if (s === 2) addr = r.u32(); r.p = q; break; }
        case 1: row(false); break;
        case 2: addr += r.uleb() * min; break;
        case 3: line += r.sleb(); break;
        case 4: file = r.uleb(); break;
        case 5: col = r.uleb(); break;
        case 6: stmt = !stmt; break;
        case 8: addr += Math.floor((255 - opb) / range) * min; break;
        case 9: addr += r.u16(); break;
        case 10: pro = true; break;
        default: for (let i = 0; i < lens[op]; i++) r.uleb();
      }
    }
    for (const x of seq) if (x.mine && x.line > 0 && !x.last) this.rows.push(x);
    return files;
  }
  clean(f) {
    const o = [];
    for (const x of f.replace(/^\/+/, '').split('/')) { if (x === '..') o.pop(); else if (x !== '.' && x) o.push(x); }
    return o.join('/');
  }
  die(d, off) { return d.unit.die.get(off); }
  type(d) { return d.type === undefined ? null : this.die(d, d.type); }
  // const, volatile and typedef aside
  bare(t) { while (t && (t.tag === 'const' || t.tag === 'volatile' || t.tag === 'typedef')) t = this.type(t); return t; }
  collect(u) {
    const walk = (d) => {
      if (d.tag === 'sub' && d.low && d.high) {
        const o = d.origin ? this.die(d, d.origin) : d, s = o && o.spec ? this.die(d, o.spec) : null, own = s || o || d;
        d.end = d.highIs === 1 ? d.high : d.low + d.high;
        d.title = this.title(own);
        const file = u.files[(o && o.file) || (s && s.file) || 0];
        d.at = file;
        if (this.known(file)) this.funcs.push(d);
        for (const k of d.kids || []) if (k.tag === 'var' || k.tag === 'block') this.statics(k, d);
        return;
      }
      if (d.tag === 'var' && d.loc && d.loc.length === 5 && d.loc[0] === 3) {
        const s = d.spec ? this.die(d, d.spec) : d;
        if (s && s.name && !s.artificial && new Bytes(d.loc, 1).u32() < 0xfffffff0 && this.known(u.files[s.file || d.file || 0])) this.globals.push({ name: this.title(s), die: d, type: this.type(d) || this.type(s), addr: new Bytes(d.loc, 1).u32() });
      }
      if (d.tag === 'unit' || d.tag === 'ns' || d.tag === 'class') for (const k of d.kids || []) walk(k);
    };
    for (const d of u.die.values()) if (d.tag === 'unit') walk(d);
  }
  statics() {}
  title(d) {
    const l = [];
    for (let x = d; x && x.tag !== 'unit'; x = x.up) {
      if (x.tag === 'sub' && x !== d) break;
      if (x.tag === 'class' && !x.name) { return 'lambda'; }
      if (x.name && !/^__[12]$/.test(x.name)) l.unshift(x === d ? x.name : x.name.replace(/<.*/s, ''));
    }
    return l.join('::');
  }
}

// Writes the calls in the code. Gives back the new module and all = {stops, funcs}. how (Zig): {dwarf: class, light: no debugger,
// panic, trace: names of the functions that say where an error is}
function cInstrument(u8, files, how) {
  const parts = wasmParts(u8), H = how || {}, mineOnly = function (f) { return files[f] !== undefined; }, dw = new (H.dwarf || Dwarf)(parts.custom, mineOnly);
  const all = { stops: [null], funcs: [], dw: dw, marks: [null], byNumber: new Map() }, special = new Map();
  if (how) for (const e of wasmNames(parts.custom)) { if (H.panic.test(e[1])) special.set(e[0], 'mark'); else if (H.trace.test(e[1])) special.set(e[0], 'trace'); }
  // the numbers of the three functions
  const imp = parts.list.find(function (s) { return s.id === 2; }), code = parts.list.find(function (s) { return s.id === 10; }), call = {};
  let r = new Bytes(u8, imp.start), nf = 0;
  for (let n = r.uleb(); n > 0; n--) {
    const m = r.uleb(), mod = Bytes.dec.decode(u8.subarray(r.p, r.p + m)); r.p += m;
    const k = r.uleb(), name = Bytes.dec.decode(u8.subarray(r.p, r.p + k)); r.p += k;
    const kind = r.u8();
    if (kind === 0) { r.uleb(); if (mod === 'idle') call[name] = nf; nf++; }
    else if (kind === 1) { r.sleb(); const f = r.uleb(); r.uleb(); if (f & 1) r.uleb(); }
    else if (kind === 2) { const f = r.uleb(); r.uleb(); if (f & 1) r.uleb(); }
    else if (kind === 3) { r.sleb(); r.u8(); }
    else { r.u8(); r.uleb(); }
  }
  dw.rows.sort(function (a, b) { return a.addr - b.addr; });
  const byStart = new Map(); for (const f of dw.funcs) byStart.set(f.low, f);
  const out = [], put = function (a) { out.push(a instanceof Uint8Array ? a : new Uint8Array(a)); };
  r = new Bytes(u8, code.start);
  const count = r.uleb();
  put(leb(count));
  let ri = 0;
  for (let i = 0; i < count; i++) {
    const size = r.uleb(), start = r.p, end = start + size, low = start - code.start, f = byStart.get(low);
    if (!f) { put(leb(size)); put(u8.subarray(start, end)); r.p = end; continue; }
    all.byNumber.set(nf + i, f);
    // where the frame is: a local (after the first lines) or the stack pointer itself
    let base = [0x23, 0];
    if (f.frame && f.frame[0] === 0xed) { const x = new Bytes(f.frame, 1), kind = x.u8(), n = kind === 3 ? x.u32() : x.uleb(); base = kind === 0 ? [0x20].concat(leb(n)) : [0x23].concat(leb(n)); }
    const fi = all.funcs.length, body = [];
    all.funcs.push(f);
    while (ri < dw.rows.length && dw.rows[ri].addr < low) ri++;
    const rows = new Map(); let ready = false, any = false;
    const mine = []; for (let k = ri; k < dw.rows.length && dw.rows[k].addr < f.end; k++) mine.push(dw.rows[k]);
    if (!mine.some(function (x) { return x.pro; }) && mine.length) mine[Math.min(1, mine.length - 1)].pro = true;
    for (const x of mine) { if (x.pro) ready = true; if (ready && x.stmt) { rows.set(x.addr, x); any = true; } }
    if (H.light) rows.clear();
    let from = start, near = 0, now = null;
    for (let n = r.uleb(); n > 0; n--) { r.uleb(); r.sleb(); }
    const flush = function (to) { if (to > from) body.push(u8.subarray(from, to)); from = to; };
    flush(r.p);
    if (!H.light) body.push(new Uint8Array([0x41].concat(sleb(fi), [0x23, 0, 0x10], leb(call.enter))));
    // the parameters whose address is in a local (Zig): told once, -1 for the first
    f.byLocal = [];
    if (!H.light && how) for (const k of f.kids || []) if (k.tag === 'param' && k.loc && k.loc[0] === 0xed && k.loc[1] === 0 && k.loc.length < 5) { const n = new Bytes(k.loc, 2).uleb(); f.byLocal.push(n); body.push(new Uint8Array([0x41].concat(sleb(-f.byLocal.length), [0x20], leb(n), [0x10], leb(call.enter)))); }
    const bye = new Uint8Array([0x41].concat(sleb(fi), [0x10], leb(call.leave)));
    let seen = {}, wait = null;
    while (r.p < end) {
      const at = r.p, op = u8[at];
      wait = rows.get(at - code.start) || wait;
      while (near < mine.length && mine[near].addr <= at - code.start) now = mine[near++];
      // the start of a loop: the call goes inside, so it's made at every turn
      if (wait && (op === 0x02 || op === 0x03)) { wasmSkip(r); continue; }
      const x = wait; wait = null;
      if (x) {
        const id = all.stops.length;
        all.stops.push({ line: x.line, file: x.file, func: f.title, f: f, addr: x.addr, first: !seen[x.line] });
        seen[x.line] = true;
        flush(at);
        body.push(new Uint8Array([0x41].concat(sleb(id), base, [0x10], leb(call.line))));
      }
      if (special.size && op === 0x10) {
        const c = new Bytes(u8, at + 1), kind = special.get(c.uleb());
        if (kind && now) {
          flush(at);
          body.push(new Uint8Array([0x41].concat(sleb(all.marks.length), [0x10], leb(call[kind]))));
          all.marks.push({ line: now.line, file: now.file, col: now.col || 1, func: f.title });
          // the panic goes on, returnError is replaced
          if (kind === 'trace') { r.p = c.p; from = c.p; continue; }
        }
      }
      if (H.light) { if (at === end - 1) { r.p = end; break; } wasmSkip(r); continue; }
      if (op === 0x0f || op === 0x12 || op === 0x13 || at === end - 1) { flush(at); body.push(bye); }
      if (at === end - 1) { r.p = end; break; }
      wasmSkip(r);
    }
    flush(end);
    const total = body.reduce(function (n, b) { return n + b.length; }, 0);
    put(leb(total)); for (const b of body) put(b);
    r.p = end;
  }
  const size = out.reduce(function (n, b) { return n + b.length; }, 0), pieces = [u8.subarray(0, 8)];
  for (const s of parts.list) {
    if (s.id === 0) continue;                       // the debug information isn't needed any more
    if (s === code) { pieces.push(new Uint8Array([10].concat(leb(size)))); for (const b of out) pieces.push(b); }
    else pieces.push(u8.subarray(s.at, s.end));
  }
  const res = new Uint8Array(pieces.reduce(function (n, b) { return n + b.length; }, 0));
  let p = 0; for (const b of pieces) { res.set(b, p); p += b.length; }
  return [res, all];
}

// Values: {t: type, a: address} for what is in memory, {t: type, v: value} for what is worked out ({k: 'num' | 'str' | 'bool'} without a type)
class CView {
  constructor(dw, mem, cpp) { this.dw = dw; this.mem = mem; this.cpp = cpp; }
  dv() { const b = this.mem().buffer; if (this.last !== b) { this.last = b; this.view = new DataView(b); this.bytes = new Uint8Array(b); } return this.view; }
  u32(a) { return this.dv().getUint32(a, true); }
  ok(a, n) { return a > 0 && a + (n || 1) <= this.mem().buffer.byteLength; }
  name(t) {
    if (!t) return 'void';
    const dw = this.dw, x = dw.type(t);
    switch (t.tag) {
      case 'ptr': { const b = dw.bare(x); return b && b.tag === 'func' ? this.name(dw.type(b)) + ' (*)(' + (b.kids || []).filter(function (k) { return k.tag === 'param'; }).map((k) => this.name(dw.type(k))).join(', ') + ')' : this.name(x) + '*'; }
      case 'ref': return this.name(x) + '&';
      case 'const': return x && x.tag === 'ptr' ? this.name(x) + ' const' : 'const ' + this.name(x);
      case 'volatile': return 'volatile ' + this.name(x);
      case 'array': return this.name(x) + this.dims(t).map(function (n) { return '[' + (n < 0 ? '' : n) + ']'; }).join('');
      case 'func': return this.name(x) + '()';
    }
    if (t.tag === 'class' && !t.name) return t.kids && t.kids.some(function (k) { return k.tag === 'sub' && k.name === 'operator()'; }) ? 'lambda' : 'struct';
    return this.nice(dw.title(t) || t.name || t.tag);
  }
  nice(s) {
    s = s.replace(/std::__[12]::/g, 'std::');
    const str = /std::basic_string<char, std::char_traits<char>, std::allocator<char> ?>/g;
    s = s.replace(str, 'std::string');
    for (let i = 0; i < 6; i++) s = s.replace(/, std::(allocator|less|hash|equal_to|default_delete|char_traits)<(?:[^<>]|<(?:[^<>]|<[^<>]*>)*>)*> ?(?=[,>])/g, '');
    return s.replace(/ +>/g, '>').replace(/\b(\d+)U?L*(?=[,>])/g, '$1');
  }
  // the full name of a type of the standard library ("vector", "map"…), or ''
  std(t) {
    if (t.tag !== 'class' || !t.name) return '';
    let u = t.up; if (u && u.tag === 'ns' && /^__/.test(u.name || '')) u = u.up;
    if (u && u.tag === 'ns' && u.name === 'chrono') u = u.up; if (u && u.tag === 'ns' && /^__/.test(u.name || '')) u = u.up;
    return u && u.tag === 'ns' && u.name === 'std' ? t.name.replace(/<.*/s, '') : '';
  }
  size(t) {
    t = this.dw.bare(t);
    if (!t) return 1;
    if (t.tag === 'ptr' || t.tag === 'ref') return 4;
    if (t.tag === 'array') return this.dims(t).reduce(function (n, d) { return n * Math.max(d, 0); }, this.size(this.dw.type(t)));
    if (t.decl) t = this.full(t);
    return t.size || 0;
  }
  // a class only declared here and defined in another place
  full(t) {
    if (!t.decl || !t.name) return t;
    if (t.is) return t.is;
    for (const u of this.dw.units) for (const d of u.die.values()) if (d.tag === t.tag && d.name === t.name && !d.decl) return t.is = d;
    return t;
  }
  dims(t) { return (t.kids || []).filter(function (k) { return k.tag === 'range'; }).map(function (k) { return k.count !== undefined ? k.count : k.upper !== undefined ? k.upper + 1 : -1; }); }
  members(t) {
    t = this.full(t); const l = [];
    for (const k of t.kids || []) {
      if (k.tag === 'base') l.push({ base: true, at: k.at || 0, t: this.dw.type(k) });
      else if (k.tag === 'member' && k.at !== undefined || k.tag === 'member' && t.tag === 'union') {
        const ty = this.dw.type(k);
        l.push({ name: k.name || '', at: k.at || 0, t: ty, bits: k.bits, bitAt: k.bitAt, hidden: /^_vptr/.test(k.name || '') });
      } else if (k.tag === 'member' && k.bits) l.push({ name: k.name || '', at: 0, t: this.dw.type(k), bits: k.bits, bitAt: k.bitAt || 0 });
    }
    return l;
  }
  // a member wherever it is in the bases and in the parts without a name
  find(t, name, deep) {
    t = this.dw.bare(t); if (!t || (t.tag !== 'class' && t.tag !== 'union')) return null;
    const l = this.members(t);
    for (const m of l) if (m.name === name) return m;
    for (const m of l) if (m.base || !m.name || deep) { const x = (deep === undefined ? 9 : deep) > 0 ? this.find(m.t, name, deep && deep - 1) : null; if (x) return Object.assign({}, x, { at: x.at + m.at }); }
    return null;
  }
  // the bytes at an address as a number (BigInt for 64 bits when it doesn't fit), a bool…
  read(t, a, m) {
    t = this.dw.bare(t); const d = this.dv();
    if (!t) return undefined;
    if (m && m.bits) {
      const at = m.bitAt || 0, by = a + Math.floor(at / 8), sh = at % 8; let x = 0n;
      for (let i = 0; i < Math.ceil((sh + m.bits) / 8); i++) x |= BigInt(d.getUint8(by + i)) << BigInt(8 * i);
      x = (x >> BigInt(sh)) & ((1n << BigInt(m.bits)) - 1n);
      if ((t.enc === 5 || t.enc === 6) && x >> BigInt(m.bits - 1)) x -= 1n << BigInt(m.bits);
      return t.enc === 2 ? x !== 0n : Number(x);
    }
    if (t.tag === 'ptr' || t.tag === 'ref') return d.getUint32(a, true);
    if (t.tag === 'enum') { const u = this.dw.type(t); if (u) return this.read(u, a); return t.size === 1 ? d.getUint8(a) : t.size === 2 ? d.getUint16(a, true) : d.getInt32(a, true); }
    if (t.tag !== 'prim') return undefined;
    const signed = t.enc === 5 || t.enc === 6;
    if (t.enc === 2) return d.getUint8(a) !== 0;
    if (t.enc === 4) {
      if (t.size === 4) return d.getFloat32(a, true);
      if (t.size === 8) return d.getFloat64(a, true);
      const hi = d.getBigUint64(a + 8, true), lo = d.getBigUint64(a, true), e = Number((hi >> 48n) & 0x7fffn), f = Number(hi & 0xffffffffffffn) / 2 ** 48 + Number(lo) / 2 ** 112;
      const v = e === 0x7fff ? (f ? NaN : Infinity) : e === 0 ? 0 : (1 + f) * 2 ** (e - 16383);
      return hi >> 63n ? -v : v;
    }
    switch (t.size) {
      case 1: return signed ? d.getInt8(a) : d.getUint8(a);
      case 2: return signed ? d.getInt16(a, true) : d.getUint16(a, true);
      case 4: return signed ? d.getInt32(a, true) : d.getUint32(a, true);
      case 8: { const x = signed ? d.getBigInt64(a, true) : d.getBigUint64(a, true); return x >= -9007199254740991n && x <= 9007199254740991n ? Number(x) : x; }
      case 16: { const x = d.getBigUint64(a, true) | (signed ? d.getBigInt64(a + 8, true) : d.getBigUint64(a + 8, true)) << 64n; return x; }
    }
    return undefined;
  }
  write(t, a, v, m) {
    t = this.dw.bare(t); const d = this.dv();
    if (m && m.bits) throw new Error("a bit field can't be changed here");
    if (t.tag === 'enum') t = this.dw.type(t) || { tag: 'prim', enc: 5, size: t.size };
    if (t.tag === 'ptr') { d.setUint32(a, Number(v), true); return; }
    if (t.tag !== 'prim') throw new Error('only numbers, characters, pointers and short strings can be changed');
    if (t.enc === 2) { d.setUint8(a, v ? 1 : 0); return; }
    if (t.enc === 4) { if (t.size === 4) d.setFloat32(a, Number(v), true); else if (t.size === 8) d.setFloat64(a, Number(v), true); else throw new Error("a long double can't be changed here"); return; }
    const x = typeof v === 'bigint' ? v : BigInt(Math.trunc(Number(v)));
    if (t.size === 1) d.setUint8(a, Number(x & 255n)); else if (t.size === 2) d.setUint16(a, Number(x & 65535n), true);
    else if (t.size === 4) d.setUint32(a, Number(x & 0xffffffffn), true); else d.setBigUint64(a, BigInt.asUintN(64, x), true);
  }
  char(c) { const k = c & 255; return "'" + (k === 0 ? '\\0' : k === 10 ? '\\n' : k === 9 ? '\\t' : k === 13 ? '\\r' : k === 39 ? "\\'" : k === 92 ? '\\\\' : k < 32 || k > 126 ? '\\x' + k.toString(16).padStart(2, '0') : String.fromCharCode(k)) + "'"; }
  text(a, n) {
    this.dv(); const cut = n > 300, b = this.bytes.slice(a, a + (cut ? 300 : n));
    return JSON.stringify(new TextDecoder().decode(b)) + (cut ? '…' : '');
  }
  cstr(a) { this.dv(); let e = a; while (e < this.bytes.length && this.bytes[e] && e - a < 301) e++; return this.text(a, e - a); }
  isChar(t) { t = this.dw.bare(t); return !!t && t.tag === 'prim' && (t.enc === 6 || t.enc === 8 && t.name === 'unsigned char' || t.enc === 16 && t.size === 1) && t.size === 1; }
  prim(t, v) {
    if (typeof v === 'boolean') return this.cpp ? String(v) : v ? 'true' : 'false';
    if (t.enc === 6 || t.enc === 8) return v + ' ' + this.char(v);
    if (t.enc === 16) return "'" + (v > 31 ? String.fromCodePoint(v) : '\\' + v) + "' " + v;
    if (t.enc === 4) {
      if (t.size === 4 && Number.isFinite(v)) { for (let p = 6; p < 10; p++) { const s = Number(v.toPrecision(p)); if (Math.fround(s) === v) { v = s; break; } } }
      return Number.isNaN(v) ? 'nan' : v === Infinity ? 'inf' : v === -Infinity ? '-inf' : Object.is(v, -0) ? '-0' : String(v);
    }
    return String(v);
  }
  many(n, open, close, f, max) {
    let s = '';
    for (let i = 0; i < n; i++) { if (i >= (max || 100) || s.length > 600) { s += ', …'; break; } s += (i ? ', ' : '') + f(i); }
    return open + s + close;
  }
  show(t, a, depth, m) {
    const T = this, dw = this.dw, d = depth || 0;
    let b = dw.bare(t);
    if (!b) return '?';
    if (!this.ok(a, this.size(b))) return 'not readable (address 0x' + (a >>> 0).toString(16) + ')';
    if (b.tag === 'prim') return this.prim(b, this.read(b, a, m));
    if (b.tag === 'enum') { const v = this.read(b, a, m), e = (b.kids || []).find(function (k) { return k.tag === 'enumerator' && k.value === v; }); return e ? e.name : this.bitsOf(b, v); }
    if (b.tag === 'ref') { const p = this.u32(a); return p ? this.show(dw.type(b), p, d) : 'null reference'; }
    if (b.tag === 'none') return 'nullptr';
    if (b.tag === 'ptr') return this.pointer(b, this.u32(a), d);
    if (b.tag === 'memptr') return '0x' + this.u32(a).toString(16);
    if (b.tag === 'array') {
      const e = dw.type(b), dims = this.dims(b);
      if (dims.length === 1 && this.isChar(e) && dw.bare(e).enc !== 8) return this.fixed(a, Math.max(0, dims[0]));
      const go = function (at, k) { const n = Math.max(0, dims[k]), step = dims.slice(k + 1).reduce(function (x, y) { return x * y; }, T.size(e)); return T.many(n, '{', '}', function (i) { return k + 1 < dims.length ? go(at + i * step, k + 1) : T.show(e, at + i * step, d + 1); }); };
      return go(a, 0);
    }
    if (b.tag === 'class' || b.tag === 'union') {
      b = this.full(b);
      const s = this.std(b);
      if (s) { const r = this.library(s, b, a, d); if (r !== null) return r; }
      if (d > 4) return '{…}';
      return this.fields(b, a, d);
    }
    return '?';
  }
  bitsOf(b, v) {
    const l = []; let left = Number(v);
    for (const k of b.kids || []) if (k.tag === 'enumerator' && k.value && (left & k.value) === k.value) { l.push(k.name); left &= ~k.value; }
    return left === 0 && l.length > 1 ? l.join(' | ') : String(v);
  }
  fixed(a, n) { this.dv(); let e = 0; while (e < n && this.bytes[a + e]) e++; return this.text(a, e); }
  fields(b, a, d) {
    const l = [], T = this;
    const add = function (t, at) {
      for (const m of T.members(t)) {
        if (l.length > 60) return;
        if (m.hidden) continue;
        if (m.base) { const x = T.dw.bare(m.t); const s = T.std(x); if (s && T.library(s, x, at + m.at, d + 1) !== null) l.push(T.show(m.t, at + m.at, d + 1)); else add(x, at + m.at); }
        else if (!m.name) add(T.dw.bare(m.t), at + m.at);
        else l.push(m.name + ': ' + T.show(m.t, at + (m.bits && m.bitAt !== undefined && m.at === 0 ? 0 : m.at), d + 1, m));
      }
    };
    add(b, a);
    let s = ''; for (const x of l) { if (s.length > 700) { s += ', …'; break; } s += (s ? ', ' : '') + x; }
    return '{' + s + '}';
  }
  pointer(b, p, d) {
    if (!p) return this.cpp ? 'nullptr' : 'NULL';
    const x = this.dw.type(b), y = this.dw.bare(x), hex = '0x' + p.toString(16);
    if (!y) return hex;
    if (y.tag === 'func') return hex + ' function';
    if (this.isChar(y) && y.enc !== 8) return this.ok(p) ? hex + ' ' + this.cstr(p) : hex;
    if (d > 1 || !this.ok(p, this.size(y))) return hex;
    return hex + ' → ' + this.show(x, p, Math.max(d + 1, 2));
  }
  value(t) { for (const k of this.full(t).kids || []) if (k.tag === 'typedef' && k.name === 'value_type') return this.dw.type(k); const p = (this.full(t).kids || []).filter(function (k) { return k.tag === 'tparam'; }); return p.length ? this.dw.type(p[0]) : null; }
  align(t) { const b = this.dw.bare(t); if (!b) return 1; if (b.tag === 'array') return this.align(this.dw.type(b)); if (b.tag === 'class' || b.tag === 'union') { let n = 1; for (const m of this.members(b)) n = Math.max(n, this.align(m.t)); return n; } return Math.min(16, this.size(b) || 1); }
  // std::string has two layouts: the short text at the start (the library with exceptions) or after its length
  strAt(a, t) {
    if (this.alt === undefined) {
      const b = t && this.full(this.dw.bare(t)), h = b && (b.kids || []).find(function (k) { return k.name === '__short'; }), m = h && this.find(h, '__data_');
      if (!m) return this.strIn(a, false);
      this.alt = m.at === 0;
    }
    return this.strIn(a, this.alt);
  }
  strIn(a, alt) {
    const d = this.dv(), x = d.getUint8(alt ? a + 11 : a), long = alt ? x & 128 : x & 1;
    return long ? [this.u32(alt ? a : a + 8), this.u32(a + 4), long, ((alt ? this.u32(a + 8) & 0x7fffffff : this.u32(a) & ~1) >>> 0) - 1] : [alt ? a : a + 1, alt ? x & 127 : x >> 1, 0, 10];
  }
  strLen(a, n, long) { const d = this.dv(), alt = this.alt; if (long) d.setUint32(a + 4, n, true); else d.setUint8(alt ? a + 11 : a, alt ? n : n << 1); }
  // [how many, i → {t, a}] of a container, or null
  items(s, b, a) {
    const T = this;
    const step = function (e, get) { let l = [], k = 0; return function (i) { while (k <= i) { l.push(get()); k++; } return l[i]; }; };
    if (s === 'vector' || s === 'span' || s === 'initializer_list' || s === 'array' || s === 'valarray') {
      if (s === 'array') { const m = this.find(b, '__elems_'); if (!m) return [0, null]; const e = this.dw.type(this.dw.bare(m.t)), z = this.size(e); return [Math.max(0, this.dims(this.dw.bare(m.t))[0]), function (i) { return { t: e, a: a + m.at + i * z }; }]; }
      const m = this.find(b, '__begin_', 3) || this.find(b, '__data_', 3) || this.find(b, '__data', 3);
      if (!m) return null;
      const e = this.dw.type(this.dw.bare(m.t)), z = this.size(e) || 1, p = this.u32(a + m.at), q = this.find(b, '__end_', 3);
      if (s === 'vector' && /^vector<bool/.test(b.name)) return [this.u32(a + 4), function (i) { return { k: 'bool', v: !!(T.dv().getUint8(p + (i >> 3)) >> (i & 7) & 1) }; }];
      const c = q ? (this.u32(a + q.at) - p) / z : this.u32(a + (this.find(b, '__size_', 3) || this.find(b, '__size', 3) || { at: 4 }).at);
      return c < 0 || c > 3e8 || c !== Math.floor(c) || c && !this.ok(p, c * z) ? null : [c, function (i) { return { t: e, a: p + i * z }; }];
    }
    const e = this.value(b); if (!e) return null;
    const al = Math.max(4, this.align(e)), up = function (n) { return Math.ceil(n / al) * al; };
    if (s === 'map' || s === 'set' || s === 'multimap' || s === 'multiset') {
      const n = this.u32(a + 8); let x = this.u32(a);
      if (n > 1e7 || n && !this.ok(x, 16)) return null;
      const next = function () {
        const now = x;
        if (T.u32(x + 4)) { x = T.u32(x + 4); while (T.u32(x)) x = T.u32(x); } else { let u = T.u32(x + 8), g = 0; while (T.u32(u) !== x && g++ < 64) { x = u; u = T.u32(u + 8); } x = u; }
        return { t: e, a: now + up(13) };
      };
      return [n, step(e, next)];
    }
    if (/^unordered_/.test(s)) { const n = this.u32(a + 12); let x = this.u32(a + 8); if (n > 1e7 || n && !this.ok(x, 8)) return null; return [n, step(e, function () { const now = x; x = T.u32(x); return { t: e, a: now + up(8) }; })]; }
    if (s === 'list') { const n = this.u32(a + 8); let x = this.u32(a + 4); if (n > 1e7 || n && !this.ok(x, 8)) return null; return [n, step(e, function () { const now = x; x = T.u32(x + 4); return { t: e, a: now + up(8) }; })]; }
    if (s === 'forward_list') { const l = []; for (let x = this.u32(a); x && l.length < 1000; x = this.u32(x)) l.push({ t: e, a: x + up(4) }); return [l.length, function (i) { return l[i]; }]; }
    if (s === 'deque') {
      const z = this.size(e) || 1, per = z < 128 ? Math.floor(512 / z) : 4, mp = this.find(b, '__map_', 3), mb = mp && this.find(mp.t, '__begin_', 3), first = this.u32(a + (mb ? mp.at + mb.at : 4)), st = this.find(b, '__start_', 3), sz = this.find(b, '__size_', 3), from = this.u32(a + (st ? st.at : 16)), n = this.u32(a + (sz ? sz.at : 20));
      return n > 1e8 || n && !this.ok(first) ? null : [n, function (i) { const k = from + i; return { t: e, a: T.u32(first + 4 * Math.floor(k / per)) + (k % per) * z }; }];
    }
    return null;
  }
  item(x, d) { return x.t ? this.show(x.t, x.a, d) : String(x.v); }
  library(s, b, a, d) {
    const T = this;
    try {
      if (s === 'basic_string') { if (!/^basic_string<char,/.test(b.name)) return 'string'; const x = this.strAt(a, b); return this.ok(x[0], x[1]) || !x[1] ? this.text(x[0], x[1]) : 'not ready yet'; }
      if (s === 'basic_string_view') { const n = this.u32(a + 4), p = this.u32(a); return !n ? '""' : this.ok(p, n) ? this.text(p, n) : 'not ready yet'; }
      if (s === 'pair') { const x = this.find(b, 'first'), y = this.find(b, 'second'); return x && y ? '(' + this.show(x.t, a + x.at, d + 1) + ', ' + this.show(y.t, a + y.at, d + 1) + ')' : null; }
      if (s === 'tuple') { const l = []; (function walk(t, at) { for (const m of T.members(T.dw.bare(t))) { if (m.name === '__value_') l.push(T.show(m.t, at + m.at, d + 1)); else if (m.base || /^__base_/.test(m.name)) walk(m.t, at + m.at); } })(b, a); return '(' + l.join(', ') + ')'; }
      if (s === 'optional') { const g = this.find(b, '__engaged_'), v = this.find(b, '__val_'); return g && v ? (this.dv().getUint8(a + g.at) ? this.show(v.t, a + v.at, d + 1) : 'nullopt') : null; }
      if (s === 'unique_ptr' || s === 'shared_ptr' || s === 'weak_ptr') {
        const m = this.find(b, '__ptr_'); if (!m) return null;
        const p = this.u32(a + m.at), t = this.dw.bare(m.t); if (!p) return 'nullptr';
        const c = s === 'unique_ptr' ? 0 : this.u32(a + 4);
        return this.pointer(t.tag === 'ptr' ? t : b, p, d) + (c && this.ok(c, 12) ? ' (use_count ' + (this.dv().getInt32(c + 4, true) + 1) + ')' : '');
      }
      if (s === 'stack' || s === 'queue' || s === 'priority_queue') { const m = this.find(b, 'c'); return m ? this.show(m.t, a + m.at, d) : null; }
      if (s === 'atomic') { const m = this.find(b, '__a_value', 6); return m ? this.show(m.t, a + m.at, d + 1) : null; }
      if (s === '__wrap_iter' || s === '__bounded_iter') { const m = this.find(b, '__i_') || this.find(b, '__current_'); return m ? this.show(m.t, a + m.at, d) : null; }
      if (s === 'function') { return 'std::function'; }
      if (/^basic_(i|o|io|if|of|f|istring|ostring|string)stream$|^(random_device|mutex|thread|locale)$/.test(s)) return 'std::' + s.replace('basic_', '');
      if (s === 'mersenne_twister_engine') return 'std::mt19937';
      if (s === 'chrono::duration' || s === 'duration') { const m = this.find(b, '__rep_'); return m ? this.show(m.t, a + m.at, d) : null; }
      const it = this.items(s, b, a);
      if (it === null) return /^(vector|span|initializer_list|array|map|set|multimap|multiset|unordered_.*|list|forward_list|deque)$/.test(s) ? 'not ready yet' : null;
      if (d > 3) return '{… ' + it[0] + '}';
      const keyed = /map$/.test(s);
      return this.many(it[0], '{', '}', function (i) {
        const x = it[1](i);
        if (keyed) { const p = T.dw.bare(x.t), f = T.find(p, 'first'), g = T.find(p, 'second'); if (f && g) return T.show(f.t, x.a + f.at, d + 1) + ': ' + T.show(g.t, x.a + g.at, d + 1); }
        return T.item(x, d + 1);
      });
    } catch (e) { return 'not ready yet'; }
  }
}

// WATCH and the Debug Console: expressions of C and C++ over the variables (no calls of the functions of the program)
class CEval {
  constructor(view, look) { this.w = view; this.look = look; }
  run(src) {
    const re = /\s*(?:((?:0[xX][\da-fA-F]+|0[bB][01]+|\d*\.\d+(?:[eE][-+]?\d+)?|\d+\.?(?:[eE][-+]?\d+)?)[uUlLfF]*)|"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)+)'|([A-Za-z_$][\w$]*(?:::[A-Za-z_~][\w$]*)*)|(->|\+\+|--|<<=|>>=|<<|>>|<=|>=|==|!=|&&|\|\||[-+*\/%&|^]=|[-+*\/%&|^!~<>=?:.,()[\]{};]))/y;
    const l = []; let at = 0;
    src = src.trim().replace(/;+$/, '');
    while (at < src.length) { re.lastIndex = at; const m = re.exec(src); if (!m) throw new Error('unexpected ' + JSON.stringify(src.slice(at).trim().slice(0, 10))); at = re.lastIndex;
      const esc = function (s) { return s.replace(/\\(x[\da-fA-F]+|[0-7]{1,3}|.)/g, function (a, c) { return c[0] === 'x' ? String.fromCharCode(parseInt(c.slice(1), 16)) : /^[0-7]/.test(c) ? String.fromCharCode(parseInt(c, 8)) : ({ n: '\n', t: '\t', r: '\r', a: '\x07', b: '\b', f: '\f', v: '\v' })[c] || c; }); };
      l.push(m[1] !== undefined ? { n: m[1] } : m[2] !== undefined ? { s: esc(m[2]) } : m[3] !== undefined ? { c: esc(m[3]).charCodeAt(0) } : m[4] !== undefined ? { id: m[4] } : { o: m[5] });
      if (/^\s*$/.test(src.slice(at))) break; }
    if (!l.length) throw new Error('write an expression');
    this.l = l; this.i = 0;
    const v = this.assign();
    if (this.i < l.length) throw new Error('unexpected ' + JSON.stringify(this.word()));
    return this.text(v);
  }
  text(v) {
    if (v.t && v.a !== undefined) return this.w.show(v.t, v.a, 0, v.m);
    if (v.t) { const b = this.w.dw.bare(v.t); return b.tag === 'ptr' ? this.w.pointer(b, Number(v.v), 0) : b.tag === 'prim' ? this.w.prim(b, v.v) : String(v.v); }
    return v.k === 'str' ? JSON.stringify(v.v) : v.k === 'real' && Number.isInteger(v.v) ? v.v + '' : v.k === 'ptr' ? '0x' + v.v.toString(16) : String(v.v);
  }
  word() { const t = this.l[this.i]; return t === undefined ? 'the end' : t.o || t.id || t.n || t.s || String.fromCharCode(t.c); }
  is(o) { const t = this.l[this.i]; if (t && t.o === o) { this.i++; return true; } return false; }
  need(o) { if (!this.is(o)) throw new Error('expected ' + o + ' before ' + this.word()); }
  // the value itself: a number, a BigInt, a bool, a string
  val(v) {
    if (v.a === undefined) return v.v;
    const b = this.w.dw.bare(v.t);
    if (b.tag === 'ref') return this.val(this.deref(v));
    if (b.tag === 'array') return v.a;
    if (b.tag === 'class') { const s = this.w.std(b); if (s === 'basic_string' || s === 'basic_string_view') { const x = s === 'basic_string' ? this.w.strAt(v.a, b) : [this.w.u32(v.a), this.w.u32(v.a + 4)]; this.w.dv(); return new TextDecoder().decode(this.w.bytes.slice(x[0], x[0] + x[1])); } throw new Error('a ' + this.w.name(v.t) + " can't be used in this operation"); }
    if (!this.w.ok(v.a, this.w.size(b))) throw new Error('the memory at 0x' + (v.a >>> 0).toString(16) + " can't be read");
    return this.w.read(b, v.a, v.m);
  }
  deref(v) { let b = this.w.dw.bare(v.t); while (b && b.tag === 'ref' && v.a !== undefined) { v = { t: this.w.dw.type(b), a: this.w.u32(v.a) }; b = this.w.dw.bare(v.t); } return v; }
  real(v) { if (v.k) return v.k === 'real'; const b = this.w.dw.bare(v.t); return !!b && b.tag === 'prim' && b.enc === 4; }
  target(v) { const b = v.t && this.w.dw.bare(v.t); return b && (b.tag === 'ptr' || b.tag === 'array') ? b : null; }
  assign() {
    const a = this.cond(), t = this.l[this.i];
    if (!t || !t.o || !/^([-+*\/%&|^]|<<|>>)?=$/.test(t.o)) return a;
    this.i++;
    const b = this.assign(), x = this.deref(a);
    if (x.a === undefined) throw new Error('this expression has no place in memory to change');
    let v = t.o === '=' ? this.val(b) : this.val(this.op(t.o.slice(0, -1), x, b));
    const k = this.w.dw.bare(x.t);
    if (k.tag === 'class' && this.w.std(k) === 'basic_string' && typeof v === 'string') {
      const u = new TextEncoder().encode(v), at = this.w.strAt(x.a, k);
      if (u.length > at[3]) throw new Error('the new text is too long for the room of this string (' + at[3] + ' bytes)');
      this.w.bytes.set(u, at[0]); this.w.bytes[at[0] + u.length] = 0; this.w.strLen(x.a, u.length, at[2]);
      return x;
    }
    if (typeof v === 'string') throw new Error("a text can't go in a " + this.w.name(x.t));
    if (k.tag === 'class') throw new Error('only numbers, characters, pointers and short strings can be changed');
    this.w.write(x.t, x.a, v, x.m);
    return x;
  }
  cond() { const c = this.bin(0); if (!this.is('?')) return c; const a = this.assign(); this.need(':'); const b = this.assign(); return this.val(c) ? a : b; }
  bin(level) {
    const T = CEval.levels;
    if (level === T.length) return this.unary();
    let a = this.bin(level + 1);
    for (;;) {
      const t = this.l[this.i];
      if (!t || !t.o || T[level].indexOf(t.o) < 0) return a;
      this.i++;
      const b = this.bin(level + 1);
      a = this.op(t.o, a, b);
    }
  }
  op(o, a, b) {
    a = this.deref(a); b = this.deref(b);
    if (o === '&&') return { k: 'bool', v: !!(this.val(a) && this.val(b)) };
    if (o === '||') return { k: 'bool', v: !!(this.val(a) || this.val(b)) };
    const pa = this.target(a), pb = this.target(b);
    let x = this.val(a), y = this.val(b);
    if ((o === '+' || o === '-') && (pa || pb) && typeof x !== 'string' && typeof y !== 'string') {
      const e = this.w.dw.type(pa || pb), z = this.w.size(e) || 1;
      if (pa && pb) return { k: 'int', v: (x - y) / z };
      const n = pa ? x + (o === '-' ? -y : y) * z : y + x * z;
      return { t: { tag: 'ptr', type: (pa || pb).type, unit: (pa || pb).unit }, v: n };
    }
    if (typeof x === 'boolean' && typeof y !== 'boolean') x = +x; if (typeof y === 'boolean' && typeof x !== 'boolean') y = +y;
    if (/^(==|!=|<|>|<=|>=)$/.test(o)) { const r = o === '==' ? x == y : o === '!=' ? x != y : o === '<' ? x < y : o === '>' ? x > y : o === '<=' ? x <= y : x >= y; return { k: 'bool', v: r }; }
    if (typeof x === 'string' || typeof y === 'string') { if (o === '+') return { k: 'str', v: (typeof x === 'string' ? x : String.fromCharCode(x)) + (typeof y === 'string' ? y : String.fromCharCode(y)) }; throw new Error(o + " can't be used with a text"); }
    if (this.real(a) || this.real(b)) {
      x = Number(x); y = Number(y);
      if (/^[-+*\/]$/.test(o)) return { k: 'real', v: o === '+' ? x + y : o === '-' ? x - y : o === '*' ? x * y : x / y };
      throw new Error(o + ' needs whole numbers');
    }
    x = BigInt(x); y = BigInt(y);
    if ((o === '/' || o === '%') && y === 0n) throw new Error('division by zero');
    let r = o === '+' ? x + y : o === '-' ? x - y : o === '*' ? x * y : o === '/' ? x / y : o === '%' ? x % y : o === '&' ? x & y : o === '|' ? x | y : o === '^' ? x ^ y : o === '<<' ? x << y : x >> y;
    // int, unsigned or 64 bits
    const w = (v) => { const q = v.t && this.w.dw.bare(v.t); return q && q.tag === 'prim' && q.size >= 4 ? [q.size * 8, q.enc === 7] : v.w || [32, false]; }, p = w(a), q = w(b), n = Math.max(p[0], q[0]), un = p[0] === n && p[1] || q[0] === n && q[1];
    r = un ? BigInt.asUintN(n, r) : BigInt.asIntN(n, r);
    return { k: 'int', v: r >= -9007199254740991n && r <= 9007199254740991n ? Number(r) : r, w: [n, un] };
  }
  unary() {
    const t = this.l[this.i];
    if (t && t.o && /^([-+!~*&]|\+\+|--)$/.test(t.o)) {
      this.i++;
      const v = this.deref(this.unary());
      if (t.o === '*') {
        const p = this.target(v);
        if (!p) { const s = v.t && this.w.std(this.w.dw.bare(v.t)), m = s && /_ptr$/.test(s) ? this.w.find(v.t, '__ptr_') : s && (this.w.find(v.t, '__i_') || this.w.find(v.t, '__ptr_')); if (m) return this.at(this.w.dw.bare(m.t), this.w.u32(v.a + m.at)); throw new Error('* needs a pointer'); }
        return this.at(p, this.val(v));
      }
      if (t.o === '&') { if (v.a === undefined) throw new Error('& needs a variable'); return { t: { tag: 'ptr', type: v.t.off, unit: v.t.unit }, v: v.a }; }
      if (t.o === '++' || t.o === '--') { this.w.write(v.t, v.a, this.val(this.op(t.o[0], v, { k: 'int', v: 1 }))); return v; }
      const x = this.val(v);
      if (t.o === '!') return { k: 'bool', v: !x };
      if (typeof x === 'string') throw new Error(t.o + " can't be used with a text");
      return t.o === '-' ? (this.real(v) ? { k: 'real', v: -x } : this.op('-', { k: 'int', v: 0 }, v)) : t.o === '~' ? this.op('^', v, { k: 'int', v: -1 }) : this.real(v) ? { k: 'real', v: x } : this.op('+', v, { k: 'int', v: 0 });
    }
    // (int)x, (double)x
    if (t && t.o === '(' && this.l[this.i + 1] && this.l[this.i + 1].id) {
      let j = this.i + 1, w = '';
      while (this.l[j] && this.l[j].id && /^(unsigned|signed|int|long|short|char|double|float|bool)$/.test(this.l[j].id)) w += (w ? ' ' : '') + this.l[j++].id;
      if (w && this.l[j] && this.l[j].o === ')') {
        this.i = j + 1; const x = this.val(this.unary()), un = /unsigned/.test(w);
        if (typeof x === 'string') throw new Error("a text can't become a " + w);
        if (/double|float/.test(w)) return { k: 'real', v: w === 'float' ? Math.fround(Number(x)) : Number(x) };
        if (w === 'bool') return { k: 'bool', v: !!x };
        const n = /long long/.test(w) ? 64 : /char/.test(w) ? 8 : /short/.test(w) ? 16 : 32, b = typeof x === 'bigint' ? x : BigInt(Math.trunc(Number(x))), r = un ? BigInt.asUintN(n, b) : BigInt.asIntN(n, b);
        return n === 8 ? { t: { tag: 'prim', enc: un ? 8 : 6, size: 1 }, v: Number(r) } : { k: 'int', v: n === 64 ? r : Number(r), w: [Math.max(n, 32), un] };
      }
    }
    return this.post(this.atom());
  }
  at(p, a) { const t = this.w.dw.type(p); if (!t) throw new Error("a void* can't be followed"); if (!this.w.ok(a, this.w.size(t))) throw new Error(a ? 'the memory at 0x' + (a >>> 0).toString(16) + " can't be read" : 'the pointer is null'); return { t: t, a: a }; }
  atom() {
    const t = this.l[this.i++];
    if (!t) throw new Error('the expression is not complete');
    if (t.n !== undefined) {
      const hex = /^0[xXbB]/.test(t.n), s = hex ? t.n.replace(/[uUlL]+$/, '') : t.n.replace(/[uUlLfF]+$/, '');
      if (!hex && /[.eE]/.test(s)) return { k: 'real', v: parseFloat(s) };
      const v = BigInt(/^0[0-7]+$/.test(s) ? '0o' + s.slice(1) : s), big = v > 0x7fffffffn || /ll/i.test(t.n);
      return { k: 'int', v: v <= 9007199254740991n ? Number(v) : v, w: [big ? 64 : 32, /u/i.test(t.n)] };
    }
    if (t.s !== undefined) return { k: 'str', v: t.s };
    if (t.c !== undefined) return { t: { tag: 'prim', enc: 6, size: 1 }, v: t.c };
    if (t.o === '(') { const v = this.assign(); this.need(')'); return v; }
    if (t.id) {
      if (t.id === 'true' || t.id === 'false') return { k: 'bool', v: t.id === 'true' };
      if (t.id === 'nullptr' || t.id === 'NULL') return { k: 'int', v: 0 };
      const v = this.look(t.id);
      if (v) return v;
      const n = this.l[this.i];
      throw new Error(n && n.o === '(' ? "functions can't be called here: only variables and operators (and size(), empty(), at(), front(), back() of the containers)" : "'" + t.id + "' is not a variable that can be seen here");
    }
    throw new Error('unexpected ' + t.o);
  }
  post(v) {
    for (;;) {
      if (this.is('[')) {
        const i = this.assign(); this.need(']'); v = this.deref(v);
        const p = this.target(v);
        if (p) {
          const n = Number(this.val(i));
          if (p.tag === 'array') { const d = this.w.dims(p), e = this.w.dw.type(p); if (d.length > 1) { const rest = { tag: 'array', type: p.type, unit: p.unit, kids: p.kids.filter(function (k) { return k.tag === 'range'; }).slice(1) }; v = { t: rest, a: v.a + n * this.w.size(rest) }; } else v = { t: e, a: v.a + n * this.w.size(e) }; if (!this.w.ok(v.a)) throw new Error('outside the memory'); }
          else v = this.at(p, this.val(v) + n * (this.w.size(this.w.dw.type(p)) || 1));
          continue;
        }
        v = this.element(v, i);
      } else if (this.l[this.i] && (this.l[this.i].o === '.' || this.l[this.i].o === '->')) {
        const arrow = this.l[this.i++].o === '->', t = this.l[this.i++];
        if (!t || !t.id) throw new Error('a name is needed after ' + (arrow ? '->' : '.'));
        v = this.deref(v);
        if (arrow) {
          const p = this.target(v), s = v.t && this.w.std(this.w.dw.bare(v.t));
          if (p) v = this.at(p, this.val(v));
          else { const m = s && (this.w.find(v.t, '__ptr_') || this.w.find(v.t, '__i_')); if (!m) throw new Error('-> needs a pointer'); v = this.at(this.w.dw.bare(m.t), this.w.u32(v.a + m.at)); }
        }
        if (this.is('(')) { const l = []; if (!this.is(')')) { do l.push(this.assign()); while (this.is(',')); this.need(')'); } v = this.method(v, t.id, l); continue; }
        if (v.a === undefined) throw new Error("'" + t.id + "' isn't there");
        const m = this.w.find(v.t, t.id);
        if (!m) throw new Error('no member ' + t.id + ' in ' + this.w.name(v.t));
        v = { t: m.t, a: v.a + (m.bits && m.bitAt !== undefined ? 0 : m.at), m: m };
      } else if (this.l[this.i] && (this.l[this.i].o === '++' || this.l[this.i].o === '--')) {
        const o = this.l[this.i++].o; v = this.deref(v); const old = { k: this.real(v) ? 'real' : 'int', v: this.val(v) };
        this.w.write(v.t, v.a, this.val(this.op(o[0], v, { k: 'int', v: 1 }))); v = old;
      } else return v;
    }
  }
  list(v) { const b = this.w.dw.bare(v.t); let s = b && this.w.std(b), t = v; if (/^(stack|queue|priority_queue)$/.test(s)) { const m = this.w.find(b, 'c'); t = { t: m.t, a: v.a + m.at }; s = this.w.std(this.w.dw.bare(m.t)); } const l = s && v.a !== undefined ? this.w.items(s, this.w.full(this.w.dw.bare(t.t)), t.a) : null; return l ? [s, l] : null; }
  element(v, i) {
    const b = v.t && this.w.dw.bare(v.t), s = b && this.w.std(b);
    if (s === 'basic_string') { const x = this.w.strAt(v.a, b), n = Number(this.val(i)); if (n < 0 || n > x[1]) throw new Error('index out of range (size ' + x[1] + ')'); return { t: { tag: 'prim', enc: 6, size: 1 }, a: x[0] + n }; }
    const l = b && this.list(v);
    if (!l) throw new Error("[ ] can't be used with " + (v.t ? this.w.name(v.t) : 'this'));
    if (/map$/.test(l[0])) {
      const k = this.val(i);
      for (let n = 0; n < l[1][0] && n < 100000; n++) { const x = l[1][1](n), f = this.w.find(x.t, 'first'), g = this.w.find(x.t, 'second'); if (this.val({ t: f.t, a: x.a + f.at }) == k) return { t: g.t, a: x.a + g.at }; }
      throw new Error('there is no key ' + JSON.stringify(typeof k === 'bigint' ? String(k) : k));
    }
    const n = Number(this.val(i));
    if (n < 0 || n >= l[1][0]) throw new Error('index out of range (size ' + l[1][0] + ')');
    return l[1][1](n);
  }
  method(v, name, args) {
    const b = v.t && this.w.dw.bare(v.t), s = b && this.w.std(b), int = function (n) { return { k: 'int', v: n, w: [32, true] }; };
    if (s === 'basic_string' || s === 'basic_string_view') {
      const n = s === 'basic_string' ? this.w.strAt(v.a, b)[1] : this.w.u32(v.a + 4);
      if (name === 'size' || name === 'length') return int(n); if (name === 'empty') return { k: 'bool', v: !n };
      if (name === 'c_str' || name === 'data') return { k: 'str', v: this.val(v) };
      if (name === 'at' && args.length) return this.element(v, args[0]); if (name === 'front') return this.element(v, int(0)); if (name === 'back') return this.element(v, int(n - 1));
      if (name === 'find' && args.length) return { k: 'int', v: this.val(v).indexOf(typeof this.val(args[0]) === 'string' ? this.val(args[0]) : String.fromCharCode(this.val(args[0]))) };
      if (name === 'substr') { const t = this.val(v), f = args.length ? Number(this.val(args[0])) : 0; return { k: 'str', v: args.length > 1 ? t.substr(f, Number(this.val(args[1]))) : t.slice(f) }; }
    }
    if (s === 'optional') { const g = this.w.find(b, '__engaged_'), x = this.w.find(b, '__val_'), on = this.w.dv().getUint8(v.a + g.at) !== 0; if (name === 'has_value') return { k: 'bool', v: on }; if (name === 'value') { if (!on) throw new Error('the optional is empty'); return { t: x.t, a: v.a + x.at }; } }
    if (/_ptr$/.test(s || '') && name === 'get') { const m = this.w.find(b, '__ptr_'); return { t: this.w.dw.bare(m.t), v: this.w.u32(v.a + m.at) }; }
    const l = b && this.list(v);
    if (l) {
      const n = l[1][0];
      if (name === 'size') return int(n); if (name === 'empty') return { k: 'bool', v: !n };
      if (name === 'at' && args.length) return this.element(v, args[0]);
      if ((name === 'front' || name === 'top' && s === 'priority_queue') && n) return l[1][1](0); if ((name === 'back' || name === 'top') && n) return l[1][1](n - 1);
      if ((name === 'count' || name === 'contains') && args.length) { const k = this.val(args[0]); let c = 0; for (let i = 0; i < n; i++) { const x = l[1][1](i), f = /map$/.test(l[0]) ? this.w.find(x.t, 'first') : { t: x.t, at: 0 }; if (this.val({ t: f.t, a: x.a + f.at }) == k) c++; } return name === 'count' ? int(c) : { k: 'bool', v: c > 0 }; }
    }
    throw new Error("functions can't be called here: only variables and operators (and size(), empty(), at(), front(), back() of the containers)");
  }
}
CEval.levels = [['||'], ['&&'], ['|'], ['^'], ['&'], ['==', '!='], ['<', '>', '<=', '>='], ['<<', '>>'], ['+', '-'], ['*', '/', '%']];

// What the calls written in the program do
class CDebug extends PageDebug {
  constructor(conf, all, cpp) { super(conf, all); this.stack = []; this.cpp = cpp; }
  begin(mem, flush) { this.view = new CView(this.all.dw, mem, this.cpp); this.flush = flush; }
  imports() {
    const T = this;
    return {
      enter: function (f, sp) {
        // a function that ended by an exception didn't say it: its frame was lower than this one can be
        const s = T.stack;
        if (f < 0) { s[s.length - 1].by[T.all.funcs[s[s.length - 1].f].byLocal[-f - 1]] = sp; return; }
        while (s.length && s[s.length - 1].base < sp) s.pop();
        s.push({ f: f, base: sp, stop: 0, told: 0, line: 0, by: {} });
      },
      leave: function (f) { const s = T.stack; for (let i = s.length - 1; i >= 0; i--) if (s[i].f === f) { s.length = i; return; } },
      line: function (id, base) { T.at(id, base); }
    };
  }
  at(id, base) {
    if (this.stopped) throw { idleExit: 0 };
    const S = this.all.stops[id], s = this.stack;
    let k = s.length - 1;
    while (k > 0 && !(this.all.funcs[s[k].f] === S.f && (!s[k].stop || s[k].base === base))) k--;
    if (k < 0) return;
    s.length = k + 1;
    const x = s[k], before = x.line;
    x.base = base; x.stop = id;
    if (!this.on) return;
    // the parts of a line: only the first, or the same one again (a loop)
    if (before === S.line && x.told !== id) return;
    x.line = S.line; x.told = id;
    if (this.fast && !this.want.has(id) && s.length > this.raw) return;
    this.talk(() => this.snapshot(), (src) => { try { return [this.eval().run(src), false]; } catch (e) { return [String((e && e.message) || e), true]; } });
    if (this.stopped) throw { idleExit: 0 };
  }
  top() { return this.stack[this.stack.length - 1]; }
  // the variables of the function that can be seen now: [name, type, address]
  vars() {
    const x = this.top(), S = this.all.stops[x.stop], dw = this.all.dw, out = [], had = new Set();
    const walk = (d) => {
      const inner = [];
      for (const k of d.kids || []) {
        if (k.tag === 'block') { const e = k.highIs === 1 ? k.high : k.low + k.high; if (k.ranges !== undefined || k.low && S.addr >= k.low && S.addr < e) inner.push(k); continue; }
        if (k.tag !== 'var' && k.tag !== 'param' || !k.loc) continue;
        const o = k.origin ? dw.die(k, k.origin) : k;
        if (!o || !o.name || /^__(range|begin|end)\d+$/.test(o.name)) continue;
        // not yet: what is declared further on
        if (k.tag === 'var' && o.line !== undefined && (o.line > S.line || o.line === S.line && S.first) && S.file === dw.clean(k.unit.files[o.file || 0] || S.file)) continue;
        const r = new Bytes(k.loc), op = r.u8();
        const a = op === 0x91 ? x.base + r.sleb() : op === 3 ? r.u32() : op === 0xed && k.loc[1] === 0 ? this.local(x, k) : -1;
        if (a >= 0) out.push({ name: o.name, t: dw.type(k) || dw.type(o), a: a, deep: d !== S.f });
      }
      inner.forEach(walk);
    };
    walk(S.f);
    // an inner variable hides the outer one with the same name
    return out.reverse().filter(function (v) { if (had.has(v.name)) return false; had.add(v.name); return true; }).reverse();
  }
  local(x, k) { const a = x.by[new Bytes(k.loc, 2).uleb()]; return a === undefined ? -1 : a >>> 0; }
  eval() { return new CEval(this.view, (n) => this.find(n)); }
  find(name) {
    const l = this.vars(), v = l.find(function (x) { return x.name === name; });
    if (v) return { t: v.t, a: v.a };
    const me = l.find(function (x) { return x.name === 'this'; });
    if (me) { const p = this.view.u32(me.a), t = this.all.dw.type(this.all.dw.bare(me.t)), m = p && this.view.find(t, name); if (m) return { t: m.t, a: p + m.at, m: m }; }
    const g = this.all.dw.globals.find(function (x) { return x.name === name; }) || this.all.dw.globals.find(function (x) { return x.name.endsWith('::' + name); });
    if (g) return { t: g.type, a: g.addr };
    for (const u of this.all.dw.units) for (const d of u.die.values()) if (d.tag === 'enumerator' && (d.name === name || d.up && d.up.name + '::' + d.name === name)) return { k: 'int', v: d.value };
    return null;
  }
  snapshot() {
    const S = this.all.stops[this.top().stop], w = this.view, dw = this.all.dw, locals = [];
    for (const v of this.vars()) {
      if (v.name === 'this') {
        const p = w.u32(v.a), t = dw.bare(dw.type(dw.bare(v.t)));
        if (!p || !t || !w.ok(p, 1)) continue;
        if (w.name(t) !== 'lambda') locals.push(['this', w.name(t) + '*', w.show(t, p, 1)]);
        const add = function (c, at) { for (const m of w.members(c)) { if (m.hidden || locals.length > 60) continue; if (m.base || !m.name) add(dw.bare(m.t), at + m.at); else if (m.name !== 'this') locals.push([w.name(t) === 'lambda' ? m.name : 'this->' + m.name, w.name(m.t), w.show(m.t, at + (m.bits && m.bitAt !== undefined ? 0 : m.at), 1, m)]); } };
        if (!w.std(t)) add(t, p);
        continue;
      }
      locals.push([v.name, w.name(v.t), w.show(v.t, v.a, 0)]);
      if (locals.length > 100) break;
    }
    const globals = dw.globals.slice(0, 60).map(function (g) { return [g.name, w.name(g.type), w.show(g.type, g.addr, 0)]; });
    const stack = [];
    for (let i = this.stack.length - 1; i >= 0 && stack.length < 100; i--) { const y = this.all.stops[this.stack[i].stop]; if (y) stack.push([y.func, y.line, y.file]); }
    return { file: S.file, line: S.line, func: S.func, depth: this.stack.length, raw: this.stack.length, thread: 0, locals: locals, globals: globals, stack: stack };
  }
  // where the program was when it stopped by an error
  where() { for (let i = this.stack.length - 1; i >= 0; i--) { const s = this.all.stops[this.stack[i].stop]; if (s) return [s.file, s.line]; } return null; }
}

// Debug on a C or C++ file: b64 = the program made by clang with the options of the debugger
window.debugC = function (b64, files, dir, name, args, conf) {
  let d;
  try {
    const r = cInstrument(unbase64(b64), JSON.parse(files));
    if (r[1].stops.length < 2) post('info', "The debugger found no line of this program where it can stop: it runs without stopping.");
    d = new CDebug(conf, r[1], !/\.c$/i.test(name));
    window.runWasm('', files, dir, name, args, {
      bytes: r[0], where: function () { return d.where(); },
      imports: function (im, mem, flush) { d.begin(mem, flush); im.idle = d.imports(); }
    });
  } catch (e) { post('err', "The debugger can't read this program: " + String((e && e.message) || e)); post('done', ''); }
};
