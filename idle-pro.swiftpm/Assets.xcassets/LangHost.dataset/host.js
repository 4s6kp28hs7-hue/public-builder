// The languages of Idle Pro in Python's page (LangRuntime.swift, CRuntime.swift). Loaded at the first Run of one of them.
// runWasm runs a WebAssembly program with WASI over the files of the folder: C/C++ programs, and the interpreters of the
// other languages (Lua, Ruby…). An interpreter gets a folder /.idle with its start-up script (boot.*) and a channel, the
// file /.idle/ch: one JSON message per line.
//   program → app   E[file, line, message]   an error the program didn't catch (marked in the editor)
//                   L{file, line, func, depth, locals, globals, stack}   debugging: about to run this line
//                   V[text, failed, snapshot or null]   the value of an expression asked with eval:
//   app → program   go · stop · eval:<expression>   (after every L and V)
//                   fast:<TAB>raw<TAB>file<TAB>lines…   like go, but from now on only these lines are told (and, if raw >= 0, the
//                   lines where the stack isn't deeper than raw, the number sent with L): nothing is recorded meanwhile
// The debugger itself (breakpoints, steps, stepping back, WATCH) is here, the same for every language.
(function () {
const NLc = 10;
const modules = new Map();

function unbase64(b64) {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return bytes;
}

async function bytesOf(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error('missing file ' + url);
  if (!/\.gz$/.test(url)) return new Uint8Array(await res.arrayBuffer());
  return new Uint8Array(await new Response(res.body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer());
}

// the compiled interpreter is kept: the next Run starts at once
async function langModule(url) {
  if (!modules.has(url)) modules.set(url, await WebAssembly.compile(await bytesOf(url)));
  return modules.get(url);
}

const HISTORY = 5000;
const SLOW = 2000;          // after so many lines (or 0.4 seconds) without a stop the program goes on at full speed

class Channel {
  constructor(opts, dir, told, flush) {
    this.dir = dir;
    this.told = told;
    this.flush = flush;
    this.enc = new TextEncoder();
    this.dec = new TextDecoder();
    this.inp = [];
    this.out = new Uint8Array(0);
    this.dbg = opts.debug ? new Debugger(opts.debug, this) : null;
  }
  // a file of the program → its path in the folder of the app
  path(f) {
    f = String(f || '').replace(/^(\.?\/)+/, '');
    return this.dir ? this.dir + '/' + f : f;
  }
  write(bytes) {
    let from = 0;
    for (let i = 0; i < bytes.length; i++) {
      if (bytes[i] !== NLc) continue;
      this.inp.push(bytes.subarray(from, i));
      from = i + 1;
      const all = new Uint8Array(this.inp.reduce(function (n, b) { return n + b.length; }, 0));
      let p = 0;
      for (const b of this.inp) { all.set(b, p); p += b.length; }
      this.inp = [];
      this.line(this.dec.decode(all));
    }
    if (from < bytes.length) this.inp.push(bytes.slice(from));
  }
  read(max) {
    const c = this.out.slice(0, max);
    this.out = this.out.slice(c.length);
    return c;
  }
  reply(s) { this.out = this.enc.encode(s + '\n'); }
  line(s) {
    let v;
    try { v = JSON.parse(s.slice(1)); } catch (e) { this.reply('go'); return; }
    if (s[0] === 'E') {
      this.told();
      this.flush();
      post('errat', JSON.stringify([this.path(v[0]), v[1], v[2]]));
    } else if (this.dbg && s[0] === 'L') this.dbg.line(v);
    else if (this.dbg && s[0] === 'V') this.dbg.value(v);
    else this.reply('go');
  }
}

// Like _Dbg of Python: every line is recorded, so Step Back and Reverse Continue move in what already happened
class Debugger {
  // conf: {bps: {file: [lines]}, first: stop at the first line, watches: []}
  constructor(conf, chan) {
    this.chan = chan;
    this.bps = {};
    for (const f of Object.keys(conf.bps || {})) this.bps[f] = new Set(conf.bps[f]);
    this.mode = conf.first ? 'into' : 'continue';
    this.target = 0;
    this.raw = -1;
    this.since = 0;
    this.fast = false;
    this.hist = [];
    this.watches = [];
    this.asking = null;
  }
  at(h) { const s = this.bps[h.file]; return !!s && s.has(h.line); }
  line(h) {
    this.fix(h);
    this.hist.push(h);
    this.since++;
    if (this.hist.length > HISTORY) this.hist.splice(0, 500);
    const stop = this.fast || this.at(h) || this.mode === 'into' || (this.mode === 'over' && h.depth <= this.target)
      || (this.mode === 'out' && h.depth < this.target);
    if (!stop) {
      if (this.since === 1) this.start = performance.now();
      if (this.since < SLOW && (this.since < 100 || performance.now() - this.start < 400)) { this.chan.reply('go'); return; }
      // a long loop: what was recorded is forgotten, so Step Back never jumps over a hole
      this.hist = [];
      this.fast = true;
      let m = 'fast:\t' + (this.mode === 'over' ? this.raw : this.mode === 'out' ? this.raw - 1 : -1);
      const root = this.chan.dir ? this.chan.dir + '/' : '';
      for (const f of Object.keys(this.bps)) {
        if (f.startsWith(root) && this.bps[f].size) m += '\t' + f.slice(root.length) + '\t' + Array.from(this.bps[f]).join(',');
      }
      this.chan.reply(m);
      return;
    }
    this.fast = false;
    this.since = 0;
    this.chan.flush();
    this.pos = this.hist.length - 1;
    this.ev = null;
    this.watch();
  }
  fix(h) {
    h.file = this.chan.path(h.file);
    for (const s of h.stack) s[2] = this.chan.path(s[2] || h.file);
  }
  // WATCH: the expressions are worked out by the program, one at a time (only for the present step)
  watch() {
    this.wl = [];
    const live = this.pos === this.hist.length - 1;
    if (!live) this.wl = this.watches.map(function (w) { return [w, 'not available while stepping back', true]; });
    if (live && this.watches.length) { this.asking = 'watch'; this.chan.reply('eval:' + this.watches[0]); return; }
    this.ask();
  }
  value(v) {
    if (this.asking === 'watch') {
      this.wl.push([this.watches[this.wl.length], v[0], !!v[1]]);
      if (this.wl.length < this.watches.length) { this.chan.reply('eval:' + this.watches[this.wl.length]); return; }
      this.ask();
      return;
    }
    this.ev = [this.source, v[0], !!v[1]];
    if (v[2]) { this.fix(v[2]); this.hist[this.hist.length - 1] = v[2]; }
    this.watch();
  }
  // the next recorded step for a forward command while looking at the past (-1 = the present)
  forward(mode, d0) {
    for (let j = this.pos + 1; j < this.hist.length; j++) {
      const h = this.hist[j];
      if (mode === 'into' || this.at(h) || (mode === 'over' && h.depth <= d0) || (mode === 'out' && h.depth < d0)) return j;
    }
    return -1;
  }
  ask() {
    this.asking = null;
    for (;;) {
      const live = this.hist.length - 1;
      const h = this.hist[this.pos];
      const payload = Object.assign({}, h, { replay: this.pos < live, back: this.pos > 0, watch: this.wl });
      if (this.ev) { payload.eval = this.ev; this.ev = null; }
      let cmd = prompt('@@DBG@@' + JSON.stringify(payload));
      cmd = (cmd === null || cmd === undefined) ? 'continue' : String(cmd);
      if (cmd.startsWith('watches:')) {
        try { this.watches = JSON.parse(cmd.slice(8)).map(function (x) { return String(x).replace(/\s*\n\s*/g, ' '); }); } catch (e) {}
        this.watch();
        return;
      }
      if (cmd.startsWith('eval:')) {
        this.source = cmd.slice(5).replace(/\s*\n\s*/g, ' ');
        if (this.pos < live) { this.ev = [this.source, 'Not available while stepping back: go forward to the present step first.', true]; continue; }
        this.asking = 'eval';
        this.chan.reply('eval:' + this.source);
        return;
      }
      if (cmd === 'stop') { this.chan.reply('stop'); return; }
      if (cmd === 'back' || cmd === 'rcontinue') {
        if (cmd === 'back') this.pos = Math.max(0, this.pos - 1);
        else { let j = this.pos - 1; while (j > 0 && !this.at(this.hist[j])) j--; this.pos = Math.max(j, 0); }
        this.watch();
        return;
      }
      const mode = (cmd === 'into' || cmd === 'over' || cmd === 'out') ? cmd : 'continue';
      if (this.pos < live) {
        const j = this.forward(mode, h.depth);
        if (j >= 0) { this.pos = j; this.watch(); return; }
      }
      this.mode = mode;
      this.target = h.depth;
      this.raw = h.raw;
      this.chan.reply('go');
      return;
    }
  }
}

// --- C/C++ programs (CRuntime.swift): clang makes a WebAssembly module with WASI; it runs here, so the terminal,
// input (cin, scanf: the same prompt as input()) and the folder's files (fopen, ifstream) are the same as Python's
window.runWasm = function (b64, files, dir, name, args, opts) {
  (async function () {
    const NL = '\n';
    opts = opts || {};
    let told = false;            // the program already said what went wrong (its own error message)
    let code = 0;
    const fds = new Map();
    try {
      await syncFiles(files, dir);
      const FS = pyodide.FS;
      const module = opts.url ? await langModule(opts.url) : await WebAssembly.compile(unbase64(b64));
      let mem = null;
      const decs = [null, new TextDecoder(), new TextDecoder()];
      const pend = ['', '', ''];
      const enc = new TextEncoder();
      let inBuf = new Uint8Array(0);
      let stdinEOF = false;
      const argv = (opts.argv || [name]).concat(args || []);
      const env = Object.entries(opts.env || {}).map(function (e) { return enc.encode(e[0] + '=' + e[1] + '\0'); });
      const dv = function () { return new DataView(mem.buffer); };
      const u8 = function () { return new Uint8Array(mem.buffer); };
      const str = function (p, l) { return new TextDecoder().decode(u8().slice(p, p + l)); };
      let uncaught = false;
      const emit = function (fd, text) {
        if (fd === 2 && text.indexOf('terminate called after throwing') >= 0) uncaught = true;
        if (fd === 2 && pend[1]) { post('out', pend[1]); pend[1] = ''; }      // what was written before the error
        pend[fd] += text;
        let i;
        while ((i = pend[fd].indexOf(NL)) >= 0) {
          post(fd === 2 ? 'err' : 'out', pend[fd].slice(0, i));
          pend[fd] = pend[fd].slice(i + 1);
        }
      };
      const flushOut = function () {
        for (const fd of [1, 2]) { if (pend[fd]) { post(fd === 2 ? 'err' : 'out', pend[fd]); pend[fd] = ''; } }
      };
      const readStdin = function (max) {
        if (inBuf.length === 0) {
          if (stdinEOF) return new Uint8Array(0);
          if (pend[2]) { post('err', pend[2]); pend[2] = ''; }
          const shown = pend[1];
          pend[1] = '';
          const r = prompt(shown);
          if (r === null || r === undefined) {
            if (shown) post('out', shown);
            stdinEOF = true;
            return new Uint8Array(0);
          }
          post('out', shown + r);
          inBuf = enc.encode(r + NL);
        }
        const n = Math.min(max, inBuf.length);
        const c = inBuf.slice(0, n);
        inBuf = inBuf.slice(n);
        return c;
      };
      // the C library resolves every path from "/": "/" of the program is the folder of the file (like Python's cwd)
      fds.set(3, { kind: 'dir', path: FS.cwd(), pre: '/' });
      let nextFd = 4;
      // the folder /.idle of the language: its start-up files, and "ch", the channel with the app (errors, debugger)
      if (opts.kit) {
        const root = '/idle-rt';
        try { FS.mkdir(root); } catch (e) {}
        for (const f of FS.readdir(root)) { if (f !== '.' && f !== '..') { try { FS.unlink(root + '/' + f); } catch (e) {} } }
        for (const f of Object.keys(opts.kit)) FS.writeFile(root + '/' + f, opts.kit[f]);
        FS.writeFile(root + '/ch', '');
        fds.set(nextFd++, { kind: 'dir', path: root, pre: '/.idle' });
      }
      const chan = new Channel(opts, dir, function () { told = true; }, function () { flushOut(); });
      const resolve = function (dirfd, p) {
        const d = fds.get(dirfd);
        if (!d || d.kind !== 'dir') return null;
        while (p.charAt(0) === '/') p = p.slice(1);
        if (p === '.' || p === '') return d.path;
        return (d.path === '/' ? '' : d.path) + '/' + p;
      };
      const errOf = function (e) { return (e && typeof e.errno === 'number') ? e.errno : 29; };
      const ns = function (t) {
        const ms = (t && t.getTime) ? t.getTime() : (Number(t) || 0);
        return BigInt(Math.round(ms)) * 1000000n;
      };
      const putStat = function (p, st, type) {
        const d = dv();
        d.setBigUint64(p, BigInt(st.dev || 0), true);
        d.setBigUint64(p + 8, BigInt(st.ino || 0), true);
        d.setUint8(p + 16, type);
        d.setBigUint64(p + 24, BigInt(st.nlink || 1), true);
        d.setBigUint64(p + 32, BigInt(st.size || 0), true);
        d.setBigUint64(p + 40, ns(st.atime), true);
        d.setBigUint64(p + 48, ns(st.mtime), true);
        d.setBigUint64(p + 56, ns(st.ctime), true);
      };
      const typeOf = function (mode) { return FS.isDir(mode) ? 3 : 4; };
      const ALL = 0x1FFFFFFFn;
      const wasi = {
        args_sizes_get: function (c, s) {
          dv().setUint32(c, argv.length, true);
          dv().setUint32(s, argv.reduce(function (n, a) { return n + enc.encode(a).length + 1; }, 0), true);
          return 0;
        },
        args_get: function (av, buf) {
          let p = buf;
          argv.forEach(function (a, i) {
            const b = enc.encode(a);
            dv().setUint32(av + i * 4, p, true);
            u8().set(b, p);
            u8()[p + b.length] = 0;
            p += b.length + 1;
          });
          return 0;
        },
        environ_sizes_get: function (c, s) {
          dv().setUint32(c, env.length, true);
          dv().setUint32(s, env.reduce(function (n, e) { return n + e.length; }, 0), true);
          return 0;
        },
        environ_get: function (ev, buf) {
          let p = buf;
          env.forEach(function (e, i) { dv().setUint32(ev + i * 4, p, true); u8().set(e, p); p += e.length; });
          return 0;
        },
        clock_res_get: function (id, p) { dv().setBigUint64(p, 1000n, true); return 0; },
        clock_time_get: function (id, prec, p) {
          const ms = id === 0 ? Date.now() : performance.now();
          dv().setBigUint64(p, BigInt(Math.round(ms * 1000)) * 1000n, true);
          return 0;
        },
        random_get: function (p, l) {
          for (let o = 0; o < l; o += 65536) crypto.getRandomValues(new Uint8Array(mem.buffer, p + o, Math.min(65536, l - o)));
          return 0;
        },
        fd_write: function (fd, iovs, n, nw) {
          let w = 0;
          try {
            for (let i = 0; i < n; i++) {
              const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true);
              if (fd === 1 || fd === 2) {
                emit(fd, decs[fd].decode(u8().slice(p, p + l), { stream: true }));
                w += l;
              } else {
                const f = fds.get(fd);
                if (f && f.kind === 'chan') { chan.write(u8().slice(p, p + l)); w += l; continue; }
                if (!f || f.kind !== 'file') return 8;
                w += FS.write(f.stream, u8(), p, l);
              }
            }
          } catch (e) { return errOf(e); }
          dv().setUint32(nw, w, true);
          return 0;
        },
        fd_read: function (fd, iovs, n, nr) {
          let r = 0;
          try {
            for (let i = 0; i < n; i++) {
              const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true);
              if (fd === 0) {
                const c = readStdin(l);
                u8().set(c, p);
                r += c.length;
                break;
              }
              const f = fds.get(fd);
              if (f && f.kind === 'chan') { const c = chan.read(l); u8().set(c, p); r += c.length; if (c.length < l) break; continue; }
              if (!f || f.kind !== 'file') return 8;
              const k = FS.read(f.stream, u8(), p, l);
              r += k;
              if (k < l) break;
            }
          } catch (e) { return errOf(e); }
          dv().setUint32(nr, r, true);
          return 0;
        },
        fd_pread: function (fd, iovs, n, off, nr) {
          const f = fds.get(fd);
          if (!f || f.kind !== 'file') return 8;
          let r = 0, pos = Number(off);
          try {
            for (let i = 0; i < n; i++) {
              const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true);
              const k = FS.read(f.stream, u8(), p, l, pos);
              r += k; pos += k;
              if (k < l) break;
            }
          } catch (e) { return errOf(e); }
          dv().setUint32(nr, r, true);
          return 0;
        },
        fd_pwrite: function (fd, iovs, n, off, nw) {
          const f = fds.get(fd);
          if (!f || f.kind !== 'file') return 8;
          let w = 0, pos = Number(off);
          try {
            for (let i = 0; i < n; i++) {
              const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true);
              const k = FS.write(f.stream, u8(), p, l, pos);
              w += k; pos += k;
            }
          } catch (e) { return errOf(e); }
          dv().setUint32(nw, w, true);
          return 0;
        },
        fd_seek: function (fd, off, whence, np) {
          if (fd < 3) return 70;
          const f = fds.get(fd);
          if (!f || f.kind !== 'file') return 8;
          try {
            const pos = FS.llseek(f.stream, Number(off), whence);
            dv().setBigUint64(np, BigInt(pos), true);
          } catch (e) { return errOf(e); }
          return 0;
        },
        fd_tell: function (fd, p) {
          const f = fds.get(fd);
          if (!f || f.kind !== 'file') return fd < 3 ? 70 : 8;
          dv().setBigUint64(p, BigInt(f.stream.position || 0), true);
          return 0;
        },
        fd_close: function (fd) {
          const f = fds.get(fd);
          if (!f) return fd < 3 ? 0 : 8;
          try { if (f.kind === 'file') FS.close(f.stream); } catch (e) {}
          fds.delete(fd);
          return 0;
        },
        fd_sync: function () { return 0; },
        fd_datasync: function () { return 0; },
        fd_advise: function () { return 0; },
        fd_allocate: function () { return 0; },
        fd_fdstat_set_flags: function () { return 0; },
        fd_fdstat_get: function (fd, p) {
          const d = dv();
          if (fd < 3) {
            d.setUint8(p, 2); d.setUint16(p + 2, 0, true);
            d.setBigUint64(p + 8, 66n, true); d.setBigUint64(p + 16, 0n, true);
            return 0;
          }
          const f = fds.get(fd);
          if (!f) return 8;
          d.setUint8(p, f.kind === 'dir' ? 3 : 4); d.setUint16(p + 2, 0, true);
          d.setBigUint64(p + 8, ALL, true); d.setBigUint64(p + 16, ALL, true);
          return 0;
        },
        fd_filestat_get: function (fd, p) {
          if (fd < 3) { putStat(p, {}, 2); return 0; }
          const f = fds.get(fd);
          if (!f) return 8;
          try {
            const st = FS.stat(f.path);
            putStat(p, st, typeOf(st.mode));
          } catch (e) { return errOf(e); }
          return 0;
        },
        fd_filestat_set_size: function (fd, size) {
          const f = fds.get(fd);
          if (!f || f.kind !== 'file') return 8;
          try { FS.truncate(f.path, Number(size)); } catch (e) { return errOf(e); }
          return 0;
        },
        fd_filestat_set_times: function () { return 0; },
        fd_prestat_get: function (fd, p) {
          const f = fds.get(fd);
          if (!f || !f.pre) return 8;
          dv().setUint8(p, 0);
          dv().setUint32(p + 4, enc.encode(f.pre).length, true);
          return 0;
        },
        fd_prestat_dir_name: function (fd, p, l) {
          const f = fds.get(fd);
          if (!f || !f.pre) return 8;
          u8().set(enc.encode(f.pre).slice(0, l), p);
          return 0;
        },
        fd_readdir: function (fd, buf, len, cookie, used) {
          const f = fds.get(fd);
          if (!f || f.kind !== 'dir') return 8;
          let names;
          try { names = FS.readdir(f.path); } catch (e) { return errOf(e); }
          let p = buf, end = buf + len;
          for (let i = Number(cookie); i < names.length && p < end; i++) {
            const nb = enc.encode(names[i]);
            let type = 4;
            try { type = typeOf(FS.stat((f.path === '/' ? '' : f.path) + '/' + names[i]).mode); } catch (e) {}
            const head = new Uint8Array(24);
            const hv = new DataView(head.buffer);
            hv.setBigUint64(0, BigInt(i + 1), true);
            hv.setBigUint64(8, BigInt(i + 1), true);
            hv.setUint32(16, nb.length, true);
            hv.setUint8(20, type);
            const all = new Uint8Array(24 + nb.length);
            all.set(head, 0); all.set(nb, 24);
            const k = Math.min(all.length, end - p);
            u8().set(all.subarray(0, k), p);
            p += k;
          }
          dv().setUint32(used, p - buf, true);
          return 0;
        },
        path_open: function (dirfd, dirflags, pp, pl, oflags, rb, ri, fdflags, out) {
          const path = resolve(dirfd, str(pp, pl));
          if (path === null) return 8;
          if (opts.kit && path === '/idle-rt/ch') {
            const fd = nextFd++;
            fds.set(fd, { kind: 'chan', path: path });
            dv().setUint32(out, fd, true);
            return 0;
          }
          try {
            let isDir = false;
            try { isDir = FS.isDir(FS.stat(path).mode); } catch (e) { if (!(oflags & 1)) return errOf(e); }
            const write = (rb & 64n) !== 0n;
            const read = (rb & 2n) !== 0n;
            if (isDir || (oflags & 2)) {
              if (!isDir) return 54;
              const fd = nextFd++;
              fds.set(fd, { kind: 'dir', path: path });
              dv().setUint32(out, fd, true);
              return 0;
            }
            let flags = (read && write) ? 2 : (write ? 1 : 0);
            if (oflags & 1) flags |= 64;
            if (oflags & 4) flags |= 128;
            if (oflags & 8) flags |= 512;
            if (fdflags & 1) flags |= 1024;
            const stream = FS.open(path, flags, 438);
            const fd = nextFd++;
            fds.set(fd, { kind: 'file', path: path, stream: stream });
            dv().setUint32(out, fd, true);
            return 0;
          } catch (e) { return errOf(e); }
        },
        path_filestat_get: function (fd, flags, pp, pl, buf) {
          const path = resolve(fd, str(pp, pl));
          if (path === null) return 8;
          try {
            const st = FS.stat(path);
            putStat(buf, st, typeOf(st.mode));
          } catch (e) { return errOf(e); }
          return 0;
        },
        path_filestat_set_times: function () { return 0; },
        path_create_directory: function (fd, pp, pl) {
          const path = resolve(fd, str(pp, pl));
          if (path === null) return 8;
          try { FS.mkdir(path); } catch (e) { return errOf(e); }
          return 0;
        },
        path_remove_directory: function (fd, pp, pl) {
          const path = resolve(fd, str(pp, pl));
          if (path === null) return 8;
          try { FS.rmdir(path); } catch (e) { return errOf(e); }
          return 0;
        },
        path_unlink_file: function (fd, pp, pl) {
          const path = resolve(fd, str(pp, pl));
          if (path === null) return 8;
          try { FS.unlink(path); } catch (e) { return errOf(e); }
          return 0;
        },
        path_rename: function (fd, pp, pl, fd2, pp2, pl2) {
          const a = resolve(fd, str(pp, pl)), b = resolve(fd2, str(pp2, pl2));
          if (a === null || b === null) return 8;
          try { FS.rename(a, b); } catch (e) { return errOf(e); }
          return 0;
        },
        poll_oneoff: function (inp, outp, nsubs, nev) {
          const d = dv();
          let events = 0;
          let wait = 0;
          for (let i = 0; i < nsubs; i++) {
            const s = inp + i * 48;
            const tag = d.getUint8(s + 8);
            if (tag === 0) {
              const t = Number(d.getBigUint64(s + 24, true)) / 1000000;
              const abs = (d.getUint16(s + 40, true) & 1) !== 0;
              wait = Math.max(wait, abs ? t - Date.now() : t);
            }
            const e = outp + events * 32;
            d.setBigUint64(e, d.getBigUint64(s, true), true);
            d.setUint16(e + 8, 0, true);
            d.setUint8(e + 10, tag);
            events++;
          }
          // sleep_for / usleep: there is no other way to wait in WebAssembly without threads
          const until = performance.now() + Math.min(Math.max(wait, 0), 30000);
          while (performance.now() < until) {}
          dv().setUint32(nev, events, true);
          return 0;
        },
        sched_yield: function () { return 0; },
        proc_raise: function () { return 52; },
        proc_exit: function (c) { throw { idleExit: c }; },
        sock_accept: function () { return 52; }, sock_recv: function () { return 52; },
        sock_send: function () { return 52; }, sock_shutdown: function () { return 52; }
      };
      const imports = { wasi_snapshot_preview1: new Proxy(wasi, { get: function (t, k) { return (k in t) ? t[k] : function () { return 52; }; } }) };
      if (opts.imports) opts.imports(imports, function () { return mem; });
      const inst = await WebAssembly.instantiate(module, imports);
      mem = inst.exports.memory;
      try {
        if (opts.start) opts.start(inst); else inst.exports._start();
      } catch (e) {
        if (e && e.idleExit !== undefined) { code = e.idleExit; } else { flushOut(); throw e; }
      }
      flushOut();
      if (code === 134 && uncaught) post('info', 'The program stopped: an exception was thrown and no catch handled it (exit code 134)');
      else if (code !== 0 && !told) post('info', 'The program exited with code ' + code);
    } catch (e) {
      const m = String((e && e.message) || e).replace(/ [(]evaluating '[^']*'[)]/, '');
      let why = '';
      if (m.indexOf('nreachable') >= 0) why = ' (abort() was called, an assert failed or an exception was not caught)';
      else if (m.indexOf('ut of bounds') >= 0) why = ' (a pointer or an index outside the memory of the program)';
      else if (m.indexOf('ivision by zero') >= 0 || m.indexOf('ivide by zero') >= 0) why = ' (an integer was divided by zero)';
      else if (m.indexOf('call stack') >= 0 || m.indexOf('stack size') >= 0) why = ' (too much recursion)';
      post('err', 'Runtime error: ' + m + why);
    }
    fds.forEach(function (f) { try { if (f.kind === 'file') pyodide.FS.close(f.stream); } catch (e) {} });
    collectFiles();
    post('done', '');
  })();
};

// --- Java: javac and TeaVM (compiled to WebAssembly) make a WebAssembly program from the .java files of the folder.
// TeaVM doesn't check null, array bounds and division by zero, and doesn't know a debugger: before it works, the classes
// made by javac are changed here (JavaClass), with calls to the helper idle.Rt (tools/langs/java/Rt.java).
class JavaClass {
  constructor(bytes) {
    this.b = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.length);
    this.v = new DataView(this.b.buffer, this.b.byteOffset, this.b.length);
    this.dec = new TextDecoder();
    this.enc = new TextEncoder();
    const v = this.v;
    this.count = v.getUint16(8);
    this.cp = [null];
    this.extra = [];
    this.known = new Map();
    let p = 10;
    for (let i = 1; i < this.count; i++) {
      const t = this.b[p];
      const e = { t: t, p: p };
      this.cp.push(e);
      if (t === 1) p += 3 + v.getUint16(p + 1);
      else if (t === 5 || t === 6) { p += 9; i++; this.cp.push(null); }
      else if (t === 7 || t === 8 || t === 16 || t === 19 || t === 20) p += 3;
      else if (t === 15) p += 4;
      else p += 5;
    }
    this.cpEnd = p;
    this.access = v.getUint16(p);
    this.name = this.cls(v.getUint16(p + 2));
    this.superName = v.getUint16(p + 4) ? this.cls(v.getUint16(p + 4)) : null;
    const ni = v.getUint16(p + 6);
    this.head = [p, p + 6];
    this.interfaces = [];
    for (let i = 0; i < ni; i++) this.interfaces.push(v.getUint16(p + 8 + i * 2));
    p += 8 + ni * 2;
    this.fieldsAt = p;
    this.fields = [];
    const members = (list) => {
      const n = v.getUint16(p);
      p += 2;
      for (let i = 0; i < n; i++) {
        const m = { at: p, access: v.getUint16(p), name: this.utf(v.getUint16(p + 2)), desc: this.utf(v.getUint16(p + 4)), attrs: [] };
        const na = v.getUint16(p + 6);
        p += 8;
        for (let a = 0; a < na; a++) {
          const len = v.getUint32(p + 2);
          m.attrs.push({ name: this.utf(v.getUint16(p)), at: p, from: p + 6, len: len });
          p += 6 + len;
        }
        m.end = p;
        list.push(m);
      }
    };
    members(this.fields);
    this.fieldsEnd = p;
    this.methods = [];
    members(this.methods);
    this.methodsEnd = p;
    const na = v.getUint16(p);
    let q = p + 2;
    this.source = null;
    for (let a = 0; a < na; a++) {
      const len = v.getUint32(q + 2);
      if (this.utf(v.getUint16(q)) === 'SourceFile') this.source = this.utf(v.getUint16(q + 6));
      q += 6 + len;
    }
  }
  utf(i) {
    const e = this.cp[i];
    if (e.s === undefined) e.s = this.dec.decode(this.b.subarray(e.p + 3, e.p + 3 + this.v.getUint16(e.p + 1)));
    return e.s;
  }
  cls(i) { return this.utf(this.v.getUint16(this.cp[i].p + 1)); }
  ref(i) {
    const p = this.cp[i].p, nt = this.cp[this.v.getUint16(p + 3)].p;
    return { owner: this.cls(this.v.getUint16(p + 1)), name: this.utf(this.v.getUint16(nt + 1)), desc: this.utf(this.v.getUint16(nt + 3)) };
  }
  // new constants
  add(key, bytes) {
    if (!this.known.has(key)) { this.known.set(key, this.count++); this.extra.push(bytes()); }
    return this.known.get(key);
  }
  u(s) { return this.add('u' + s, () => { const b = Array.from(this.enc.encode(s)); return [1, b.length >> 8, b.length & 255].concat(b); }); }
  two(t, key, a, b) { return this.add(key, () => [t, a >> 8, a & 255].concat(b === undefined ? [] : [b >> 8, b & 255])); }
  class(n) { return this.two(7, 'c' + n, this.u(n)); }
  string(s) { return this.two(8, 's' + s, this.u(s)); }
  int(n) { return this.add('i' + n, () => [3, (n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255]); }
  nt(n, d) { return this.two(12, 'n' + n + ' ' + d, this.u(n), this.u(d)); }
  member(t, o, n, d) { return this.two(t, t + 'm' + o + '.' + n + d, this.class(o), this.nt(n, d)); }
}

// the length of every instruction (0 = switches and wide)
const JLEN = (function () {
  const l = new Uint8Array(256).fill(1);
  const set = function (n, list) { for (const x of list) l[x] = n; };
  set(2, [16, 18, 21, 22, 23, 24, 25, 54, 55, 56, 57, 58, 169, 188]);
  set(3, [17, 19, 20, 132, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 178, 179, 180, 181, 182, 183, 184,
    187, 189, 192, 193, 198, 199]);
  set(4, [197]);
  set(5, [185, 186, 200, 201]);
  set(0, [170, 171, 196]);
  return l;
})();
const isBranch = function (o) { return (o >= 153 && o <= 168) || o === 198 || o === 199; };
const JKIND = { I: 0, Z: 0, B: 0, C: 0, S: 0, J: 1, F: 2, D: 3, L: 4, '[': 4 };
const boxOf = { I: ['java/lang/Integer', 'intValue'], Z: ['java/lang/Boolean', 'booleanValue'], B: ['java/lang/Byte', 'byteValue'],
  C: ['java/lang/Character', 'charValue'], S: ['java/lang/Short', 'shortValue'], J: ['java/lang/Long', 'longValue'],
  F: ['java/lang/Float', 'floatValue'], D: ['java/lang/Double', 'doubleValue'] };
const argsOf = function (d) { return d.slice(1, d.indexOf(')')).match(/\[*(?:L[^;]*;|[A-Z])/g) || []; };
const nice = function (d) {
  let a = '';
  while (d[0] === '[') { a += '[]'; d = d.slice(1); }
  return (d[0] === 'L' ? d.slice(1, -1).replace(/\//g, '.') : { I: 'int', J: 'long', Z: 'boolean', B: 'byte', C: 'char', S: 'short', F: 'float', D: 'double', V: 'void' }[d]) + a;
};

// Code being written: pieces are bytes, labels {l}, branches {op, to}, switches
class JavaCode {
  constructor(c) { this.c = c; this.p = []; this.n = 0; }
  b() { this.p.push(Array.prototype.slice.call(arguments)); return this; }
  op2(o, i) { return this.b(o, i >> 8, i & 255); }
  label() { return { l: this.n++, at: -1 }; }
  put(l) { this.p.push(l); return this; }
  jump(op, to) { this.p.push({ op: op, to: to }); return this; }
  str(s) { return this.op2(19, this.c.string(s)); }
  num(n) {
    if (n >= -1 && n <= 5) return this.b(3 + n);
    if (n >= -32768 && n < 32768) return this.op2(17, n & 65535);
    return this.op2(19, this.c.int(n));
  }
  stat(o, n, d) { return this.op2(184, this.c.member(10, o, n, d)); }
  virt(o, n, d) { return this.op2(182, this.c.member(10, o, n, d)); }
  rt(n, d) { return this.stat('idle/Rt', n, d); }
  local(op, k, i) {                       // xload (21 + k) / xstore (54 + k)
    if (i > 255) return this.b(196, op + k, i >> 8, i & 255);
    return this.b(op + k, i);
  }
  load(d, i) { return this.local(21, JKIND[d[0]], i); }
  store(d, i) { return this.local(54, JKIND[d[0]], i); }
  box(d) { const b = boxOf[d[0]]; return b ? this.stat(b[0], 'valueOf', '(' + d + ')L' + b[0] + ';') : this; }
  unbox(d) {
    const b = boxOf[d[0]];
    if (b) return this.op2(192, this.c.class(b[0])).virt(b[0], b[1], '()' + d);
    if (d === 'Ljava/lang/Object;') return this;
    return this.op2(192, this.c.class(d[0] === 'L' ? d.slice(1, -1) : d));
  }
  done() {
    let at = 0;
    for (const x of this.p) {
      if (Array.isArray(x)) at += x.length;
      else if (x.l !== undefined) x.at = at;
      else if (x.sw) { x.at = at; at += 1 + (3 - at % 4) + x.size; }
      else { x.at = at; at += 3; }
    }
    if (at > 65000) throw new Error('method too long');
    const out = new Uint8Array(at), v = new DataView(out.buffer);
    let p = 0;
    for (const x of this.p) {
      if (Array.isArray(x)) { out.set(x.map(function (y) { return y & 255; }), p); p += x.length; }
      else if (x.l !== undefined) continue;
      else if (x.sw) {
        out[p] = x.sw;
        p += 1 + (3 - p % 4);
        for (const w of x.words) { v.setInt32(p, typeof w === 'number' ? w : w.at - x.at); p += 4; }
      } else {
        const d = x.to.at - x.at;
        if (d > 32767 || d < -32768) throw new Error('jump too long');
        out[p] = x.op;
        v.setInt16(p + 1, d);
        p += 3;
      }
    }
    return out;
  }
}

const u2 = function (n) { return [(n >> 8) & 255, n & 255]; };
const u4 = function (n) { return [(n >>> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255]; };
// calls that the library of TeaVM doesn't have: "class.name+descriptor" → the same method of idle.Rt
const JCALLS = new Set(['java/lang/System.exit(I)V', 'java/lang/Runtime.exit(I)V', 'java/lang/Runtime.halt(I)V', 'java/lang/Runtime.maxMemory()J',
  'java/io/PrintStream.println([C)V', 'java/io/PrintStream.print([C)V', 'java/lang/Class.desiredAssertionStatus()Z', 'java/lang/Thread.getName()Ljava/lang/String;',
  'java/lang/Integer.parseInt(Ljava/lang/String;)I', 'java/lang/Long.parseLong(Ljava/lang/String;)J', 'java/lang/Double.parseDouble(Ljava/lang/String;)D']);

// level 0: only the checks, 1: the debugger too, 2: the debugger can change the variables too
function javaMethod(c, m, level) {
  const v = c.v, b = c.b;
  const code = m.attrs.find(function (a) { return a.name === 'Code'; });
  const C = code.from, len = v.getUint32(C + 4), base = C + 8;
  let maxLocals = v.getUint16(C + 2);
  const maxStack = v.getUint16(C);
  let p = base + len;
  const table = [];
  const nt = v.getUint16(p);
  p += 2;
  for (let i = 0; i < nt; i++, p += 8) table.push([v.getUint16(p), v.getUint16(p + 2), v.getUint16(p + 4), v.getUint16(p + 6)]);
  const lines = new Map(), vars = [];
  const na = v.getUint16(p);
  p += 2;
  for (let i = 0; i < na; i++) {
    const n = c.utf(v.getUint16(p)), l = v.getUint32(p + 2), k = v.getUint16(p + 6);
    if (n === 'LineNumberTable') for (let j = 0; j < k; j++) lines.set(v.getUint16(p + 8 + j * 4), v.getUint16(p + 10 + j * 4));
    if (n === 'LocalVariableTable') {
      for (let j = 0; j < k; j++) {
        const q = p + 8 + j * 10;
        vars.push({ from: v.getUint16(q), to: v.getUint16(q) + v.getUint16(q + 2), name: c.utf(v.getUint16(q + 4)), desc: c.utf(v.getUint16(q + 6)), slot: v.getUint16(q + 8) });
      }
    }
    p += 6 + l;
  }
  const isStatic = (m.access & 8) !== 0, ctor = m.name === '<init>';
  const debug = level > 0 && !(m.access & 0x1040) && lines.size > 0 || level > 0 && /^lambda\$/.test(m.name) && lines.size > 0;
  const o = new JavaCode(c);
  const labels = new Map();
  const at = function (pc) { if (!labels.has(pc)) labels.set(pc, o.label()); return labels.get(pc); };
  const varAt = function (slot, pc) { return vars.find(function (x) { return x.slot === slot && pc >= x.from && pc < x.to; }); };
  let D = -1;
  const outLines = [];
  if (debug) {
    D = maxLocals++;
    const where = m.name === '<clinit>' ? 'static' : ctor ? 'new' : /^lambda\$/.test(m.name) ? 'lambda' : m.name;
    o.str(c.source || '?').str(c.name.replace(/^.*\//, '').replace(/\$/g, '.') + '.' + where).rt('in', '(Ljava/lang/String;Ljava/lang/String;)I').store('I', D);
  }
  // the line where the method is, for the exceptions: a variable (it costs nothing), read by the catch at the end
  const real = !(m.access & 0x1040) || /^lambda\$/.test(m.name);
  let calls = false, throws = false;
  for (let i = 0; i < len;) {
    const op = b[base + i];
    if (op >= 182 && op <= 186) calls = throws = true;
    else if ((op >= 46 && op <= 53) || (op >= 79 && op <= 86) || (op >= 180 && op <= 181) || (op >= 187 && op <= 192) || op === 108 || op === 109 || op === 112 || op === 113) throws = true;
    let n = JLEN[op];
    if (op === 196) n = b[base + i + 1] === 132 ? 6 : 4;
    else if (op === 170) { const q = i + 1 + (3 - i % 4); n = q + 12 + (v.getInt32(base + q + 8) - v.getInt32(base + q + 4) + 1) * 4 - i; }
    else if (op === 171) { const q = i + 1 + (3 - i % 4); n = q + 8 + v.getInt32(base + q + 4) * 8 - i; }
    i += n;
  }
  const watched = real && throws && lines.size > 0;
  const LN = watched ? maxLocals++ : -1, DP = watched && calls ? maxLocals++ : -1;
  const title = c.name.replace(/\//g, '.') + '.' + (/^lambda\$/.test(m.name) ? 'lambda' : m.name);
  const start = o.label();
  if (watched) {
    o.num(lines.get(0) || 1).store('I', LN);
    if (calls) o.rt('deep', '()V').rt('depth', '()I').store('I', DP);
    o.put(start);
  }
  const handlers = new Set(table.map(function (t) { return t[2]; }));
  let superDone = !ctor;
  let prev = null;                     // what the last instruction put on the stack, for the messages of null
  let last = -1;
  for (let i = 0; i < len;) {
    const op = b[base + i];
    let n = JLEN[op];
    const words = [];
    if (op === 196) n = b[base + i + 1] === 132 ? 6 : 4;
    if (op === 170 || op === 171) {
      let q = i + 1 + (3 - i % 4);
      const def = v.getInt32(base + q);
      if (op === 170) {
        const lo = v.getInt32(base + q + 4), hi = v.getInt32(base + q + 8);
        words.push(at(i + def), lo, hi);
        for (let j = 0; j <= hi - lo; j++) words.push(at(i + v.getInt32(base + q + 12 + j * 4)));
        n = q + 12 + (hi - lo + 1) * 4 - i;
      } else {
        const k = v.getInt32(base + q + 4);
        words.push(at(i + def), k);
        for (let j = 0; j < k; j++) words.push(v.getInt32(base + q + 8 + j * 8), at(i + v.getInt32(base + q + 12 + j * 8)));
        n = q + 8 + k * 8 - i;
      }
    }
    if (labels.has(i)) prev = null;
    o.put(at(i));
    if (watched && handlers.has(i)) {
      o.b(89).str(c.source || '?').str(title).load('I', LN);
      if (calls) o.load('I', DP); else o.rt('depth', '()I');
      o.rt('caught', '(Ljava/lang/Throwable;Ljava/lang/String;Ljava/lang/String;II)V');
    }
    if (watched && lines.has(i)) o.num(lines.get(i)).store('I', LN);
    if (lines.has(i)) {
      const mark = o.label();
      o.put(mark);
      outLines.push([mark, lines.get(i)]);
      if (debug && superDone && !(lines.get(i) === last && lines.size > 1 && b[base + i] === 177)) {
        last = lines.get(i);
        const go = o.label();
        o.load('I', D).num(last).rt('at', '(II)Z').jump(153, go);
        const seen = vars.slice().sort(function (x, y) { return x.slot - y.slot; }).filter(function (x) { return i >= x.from && i < x.to && x.name !== 'this' && !/^(this|val)\$/.test(x.name); });
        o.num(seen.length * 2).op2(189, c.class('java/lang/Object'));
        seen.forEach(function (x, j) {
          o.b(89).num(j * 2).str(nice(x.desc) + ' ' + x.name).b(83);
          o.b(89).num(j * 2 + 1).load(x.desc, x.slot).box(x.desc).b(83);
        });
        if (isStatic) o.b(1); else o.load('L', 0);
        o.str(c.name).rt('stop', '([Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/String;)[Ljava/lang/Object;');
        if (level > 1 && seen.length) {
          const same = o.label(), done = o.label();
          const T = maxLocals;
          m.temp = 1;
          o.b(89).jump(198, same);
          o.store('L', T);
          seen.forEach(function (x, j) { o.load('L', T).num(j * 2 + 1).b(50).unbox(x.desc).store(x.desc, x.slot); });
          o.jump(167, done).put(same).b(87).put(done);
        } else o.b(87);
        o.put(go);
      }
    }
    const raw = Array.prototype.slice.call(b, base + i, base + i + n);
    const because = function () { return prev ? ' because "' + prev + '" is null' : ''; };
    let next = null, copy = true;
    if (op >= 42 && op <= 45 || op === 25) {
      const x = varAt(op === 25 ? raw[1] : op - 42, i);
      next = x ? x.name : null;
    } else if (op >= 46 && op <= 53) {                                    // xaload
      const t = ['I', 'J', 'F', 'D', 'Ljava/lang/Object;', '', 'C', 'S'][op - 46];
      if (op === 51) o.b(92).rt('c', '(Ljava/lang/Object;I)V');
      else if (op === 50) o.b(92).rt('c', '([Ljava/lang/Object;I)V');
      else { o.rt('g', '([' + t + 'I)' + t); copy = false; }
    } else if (op >= 79 && op <= 86) {                                    // xastore
      const t = ['I', 'J', 'F', 'D', 'Ljava/lang/Object;', '', 'C', 'S'][op - 79];
      if (op === 84) o.rt('sb', '(Ljava/lang/Object;II)V'); else o.rt('s', '([' + t + 'I' + t + ')V');
      copy = false;
    } else if (op === 190) o.b(89).str('Cannot read the array length' + because()).rt('n', '(Ljava/lang/Object;Ljava/lang/String;)V');
    else if (op === 108 || op === 112) { o.rt(op === 108 ? 'div' : 'rem', '(II)I'); copy = false; }
    else if (op === 109 || op === 113) { o.rt(op === 109 ? 'div' : 'rem', '(JJ)J'); copy = false; }
    else if (op === 188 || op === 189) o.b(89).rt('neg', '(I)V');
    else if (op === 191) o.b(89).str('Cannot throw exception' + because()).rt('n', '(Ljava/lang/Object;Ljava/lang/String;)V');
    else if (op === 194) o.b(89).str('Cannot enter synchronized block' + because()).rt('n', '(Ljava/lang/Object;Ljava/lang/String;)V');
    else if (op === 192) {                                                // checkcast
      const cn = c.cls(raw[1] << 8 | raw[2]), ok = o.label(), bad = o.label();
      o.b(89).b(193, raw[1], raw[2]).jump(154, ok).b(89).jump(198, ok).b(89).str(cn[0] === '[' ? nice(cn) : cn.replace(/\//g, '.')).rt('cce', '(Ljava/lang/Object;Ljava/lang/String;)V').put(ok);
      next = prev;
    } else if (op === 178) { const r = c.ref(raw[1] << 8 | raw[2]); next = r.owner.replace(/^.*[\/$]/, '') + '.' + r.name; }
    else if (op === 180) {
      const r = c.ref(raw[1] << 8 | raw[2]);
      if (prev !== 'this') o.b(89).str('Cannot read field "' + r.name + '"' + because()).rt('n', '(Ljava/lang/Object;Ljava/lang/String;)V');
      next = prev ? prev + '.' + r.name : null;
    } else if (op === 181 && superDone) {
      const r = c.ref(raw[1] << 8 | raw[2]), msg = 'Cannot assign field "' + r.name + '"';
      if (r.desc === 'J' || r.desc === 'D') o.b(93).b(88).b(91); else o.b(92).b(87);
      o.str(msg).rt('n', '(Ljava/lang/Object;Ljava/lang/String;)V');
    } else if (op === 182 || op === 185) {
      const r = c.ref(raw[1] << 8 | raw[2]), args = argsOf(r.desc), key = r.owner + '.' + r.name + r.desc;
      const what = nice('L' + r.owner + ';').replace(/^java\.(lang|util)\./, '') + '.' + r.name + '(' + args.map(nice).join(', ') + ')';
      if (JCALLS.has(key)) { o.rt(r.name, '(L' + r.owner + ';' + r.desc.slice(1)); copy = false; }
      else if (key.endsWith('.printStackTrace()V') && /^java\/|(Exception|Error|Throwable)$/.test(r.owner)) { o.rt('print', '(Ljava/lang/Throwable;)V'); copy = false; }
      else if (args.length === 0) { if (prev !== 'this') o.b(89).str('Cannot invoke "' + what + '"' + because()).rt('n', '(Ljava/lang/Object;Ljava/lang/String;)V'); }
      else {
        let s = maxLocals + 1;
        const slots = args.map(function (a) { const x = s; s += a === 'J' || a === 'D' ? 2 : 1; return x; });
        m.temp = Math.max(m.temp || 0, s - maxLocals);
        for (let j = args.length - 1; j >= 0; j--) o.store(args[j], slots[j]);
        o.b(89).str('Cannot invoke "' + what + '"').rt('n', '(Ljava/lang/Object;Ljava/lang/String;)V');
        // the library says nothing about a wrong index
        if (args[0] === 'I' && /^java\/util\/(ArrayList|List|LinkedList)$/.test(r.owner) && /^(get|set|remove)$/.test(r.name)) o.b(89).load('I', slots[0]).rt('index', '(Ljava/lang/Object;I)V');
        if (r.owner === 'java/lang/String' && (r.name === 'charAt' || (r.name === 'substring' && args.length === 1))) o.b(89).load('I', slots[0]).rt(r.name === 'charAt' ? 'charAt' : 'from', '(Ljava/lang/String;I)V');
        if (r.owner === 'java/lang/String' && r.name === 'substring' && args.length === 2) o.b(89).load('I', slots[0]).load('I', slots[1]).rt('part', '(Ljava/lang/String;II)V');
        args.forEach(function (a, j) { o.load(a, slots[j]); });
      }
      if (args.length === 0) next = r.owner.replace(/^.*\//, '') + '.' + r.name + '()';
    } else if (op === 184) {
      const r = c.ref(raw[1] << 8 | raw[2]);
      if (JCALLS.has(r.owner + '.' + r.name + r.desc)) { o.rt(r.name, r.desc); copy = false; }
    } else if (op === 183 && !superDone) {
      const r = c.ref(raw[1] << 8 | raw[2]);
      if (r.name === '<init>' && (r.owner === c.superName || r.owner === c.name)) superDone = 'now';
    } else if (op >= 172 && op <= 177) {
      if (debug) o.load('I', D).rt('out', '(I)V');
      if (watched && calls) o.rt('up', '()V');
    }
    prev = next;
    if (copy) {
      if (isBranch(op)) o.jump(op, at(i + v.getInt16(base + i + 1)));
      else if (op === 200) o.jump(167, at(i + v.getInt32(base + i + 1)));
      else if (op === 170 || op === 171) o.put({ sw: op, words: words, size: words.length * 4 });
      else o.p.push(raw);
    }
    if (superDone === 'now') superDone = true;
    i += n;
  }
  o.put(at(len));
  const end = o.label();
  o.put(end);
  if (watched) {
    if (calls) o.rt('up', '()V');
    o.b(89).str(c.source || '?').str(title).load('I', LN).rt('pass', '(Ljava/lang/Throwable;Ljava/lang/String;Ljava/lang/String;I)V').b(191);
  }
  const bytes = o.done();
  const ex = [];
  for (const t of table) if (at(t[0]).at < at(t[1]).at) ex.push(u2(at(t[0]).at), u2(at(t[1]).at), u2(at(t[2]).at), u2(t[3]));
  if (watched) ex.push(u2(start.at), u2(end.at), u2(end.at), u2(0));
  const ln = [];
  for (const x of outLines) ln.push(u2(x[0].at), u2(x[1]));
  return codeAttr(c, maxStack + 10, maxLocals + (m.temp || 0) + 2, bytes, ex.flat(), ex.length / 4, ln.flat());
}

function codeAttr(c, stack, locals, bytes, ex, nex, lines) {
  const la = lines && lines.length ? [].concat(u2(c.u('LineNumberTable')), u4(2 + lines.length), u2(lines.length / 4), lines) : [];
  const head = [].concat(u2(stack), u2(locals), u4(bytes.length));
  const tail = [].concat(u2(nex), ex, u2(la.length ? 1 : 0), la);
  return [u2(c.u('Code')), u4(head.length + bytes.length + tail.length), head, bytes, tail];
}

// The class with the checks, and (debug) with what the debugger needs: $idleF the fields of an object, $idleG the static ones,
// $idleC calls a method by its name (WATCH, the debug console)
function javaPatch(bytes, debug, mine) {
  const c = new JavaClass(bytes);
  const methods = [];
  const itf = (c.access & 0x200) !== 0;
  const okField = function (f) { return !(f.access & 0x5000) && !/^\$/.test(f.name); };
  const statics = c.fields.filter(function (f) { return (f.access & 8) && okField(f); });
  for (const m of c.methods) {
    if (!m.attrs.some(function (a) { return a.name === 'Code'; })) { methods.push([c.b.subarray(m.at, m.end)]); continue; }
    let attr = null, error = null;
    for (let level = debug ? 2 : 0; level >= 0 && !attr; level--) {
      m.temp = 0;
      try { attr = javaMethod(c, m, level); } catch (e) { error = e; if (!/too long/.test(e.message)) throw e; }
    }
    if (!attr) { methods.push([c.b.subarray(m.at, m.end)]); continue; }
    const others = m.attrs.filter(function (a) { return a.name !== 'Code'; });
    methods.push([c.b.subarray(m.at, m.at + 6), u2(others.length + 1)].concat(attr, others.map(function (a) { return c.b.subarray(a.at, a.from + a.len); })));
  }
  const method = function (access, name, desc, locals, o) {
    methods.push([u2(access), u2(c.u(name)), u2(c.u(desc)), u2(1)].concat(codeAttr(c, 12, locals, o.done(), [], 0, null)));
  };
  const list = function (o, fields, stat) {
    o.num(fields.length * 2).op2(189, c.class('java/lang/Object'));
    fields.forEach(function (f, i) {
      const r = c.member(9, c.name, f.name, f.desc);
      o.b(89).num(i * 2).str(nice(f.desc) + ' ' + f.name).b(83).b(89).num(i * 2 + 1);
      if (stat) o.op2(178, r); else o.b(42).op2(180, r);
      o.box(f.desc).b(83);
    });
    return o;
  };
  // changes a field: false when it isn't of this class
  const put = function (fields, stat, up) {
    const o = new JavaCode(c), N = stat ? 0 : 1;
    for (const f of fields) {
      if (f.access & 16) continue;
      const no = o.label();
      o.load('L', N).str(f.name).virt('java/lang/String', 'equals', '(Ljava/lang/Object;)Z').jump(153, no);
      if (!stat) o.b(42);
      o.load('L', N + 1).unbox(f.desc).op2(stat ? 179 : 181, c.member(9, c.name, f.name, f.desc)).b(4).b(172).put(no);
    }
    if (up) o.b(42).load('L', 1).load('L', 2).op2(183, c.member(10, c.superName, '$idleP', '(Ljava/lang/String;Ljava/lang/Object;)Z')); else o.b(3);
    return o.b(172);
  };
  if (debug && !itf) method(0x1009, '$idleQ', '(Ljava/lang/String;Ljava/lang/Object;)Z', 2, put(statics, true, false));
  if (debug && !itf) method(0x1009, '$idleG', '()[Ljava/lang/Object;', 0, list(new JavaCode(c), statics, true).b(176));
  if (debug && !itf) {
    const fields = c.fields.filter(function (f) { return !(f.access & 8) && okField(f); });
    const up = mine.has(c.superName);
    let o = new JavaCode(c);
    if (up) o.b(42).op2(183, c.member(10, c.superName, '$idleF', '()[Ljava/lang/Object;')); else o.b(1);
    list(o, fields, false).rt('join', '([Ljava/lang/Object;[Ljava/lang/Object;)[Ljava/lang/Object;').b(176);
    method(0x1001, '$idleF', '()[Ljava/lang/Object;', 1, o);
    method(0x1001, '$idleP', '(Ljava/lang/String;Ljava/lang/Object;)Z', 3, put(fields, false, up));
    const call = function (stat) {
      o = new JavaCode(c);
      const N = stat ? 0 : 1;
      for (const m of c.methods) {
        if ((m.access & 0x1400) || m.name[0] === '<' || ((m.access & 8) !== 0) !== stat || /^(lambda\$|\$)/.test(m.name)) continue;
        const args = argsOf(m.desc), no = o.label();
        const types = args.map(function (a) { return a[0] === 'L' ? a.slice(1, -1).replace(/\//g, '.') : a; }).join(' ');
        o.load('L', N).load('L', N + 1).str(m.name).str(types).rt('is', '(Ljava/lang/String;[Ljava/lang/Object;Ljava/lang/String;Ljava/lang/String;)Z').jump(153, no);
        if (!stat) o.b(42);
        args.forEach(function (a, i) { o.load('L', N + 1).num(i).b(50).unbox(a); });
        o.op2(stat ? 184 : (m.access & 2) ? 183 : 182, c.member(10, c.name, m.name, m.desc));
        const ret = m.desc.slice(m.desc.indexOf(')') + 1);
        if (ret === 'V') o.op2(178, c.member(9, 'idle/Rt', 'VOID', 'Ljava/lang/Object;')); else o.box(ret);
        o.b(176).put(no);
      }
      if (stat || !up) o.op2(178, c.member(9, 'idle/Rt', 'NO', 'Ljava/lang/Object;'));
      else o.b(42).load('L', 1).load('L', 2).op2(183, c.member(10, c.superName, '$idleC', '(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/Object;'));
      o.b(176);
      return o;
    };
    method(0x1001, '$idleC', '(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/Object;', 3, call(false));
    method(0x1009, '$idleS', '(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/Object;', 2, call(true));
    c.interfaces.push(c.class('idle/Obj'));
  }
  return javaBytes(c, methods);
}

function javaBytes(c, methods) {
  return joinBytes([c.b.subarray(0, 8), u2(c.count), c.b.subarray(10, c.cpEnd)].concat(c.extra,
    [c.b.subarray(c.head[0], c.head[1]), u2(c.interfaces.length)], c.interfaces.map(u2),
    [c.b.subarray(c.fieldsAt, c.fieldsEnd), u2(methods.length)], methods.flat(), [c.b.subarray(c.methodsEnd)]));
}

function joinBytes(parts) {
  let n = 0;
  for (const x of parts) n += x.length;
  const out = new Uint8Array(n);
  n = 0;
  for (const x of parts) { out.set(x, n); n += x.length; }
  return out;
}

// idle.Go: starts the main of the program, and gives the debugger the static fields and methods of its classes
function javaGo(main, classes) {
  const enc = new TextEncoder();
  const u = function (s) { const b = Array.from(enc.encode(s)); return [1].concat(u2(b.length), b); };
  const c = new JavaClass(new Uint8Array([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 52, 0, 5].concat(u('idle/Go'), [7, 0, 1], u('idle/Program'), [7, 0, 3],
    [0, 0x31, 0, 2, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0])));
  const methods = [];
  const add = function (access, name, desc, locals, o) {
    methods.push([u2(access), u2(c.u(name)), u2(c.u(desc)), u2(1)].concat(codeAttr(c, 8, locals, o.done(), [], 0, null)));
  };
  const S = 'Ljava/lang/String;', O = 'Ljava/lang/Object;';
  add(1, '<init>', '()V', 1, new JavaCode(c).b(42).op2(183, c.member(10, 'idle/Program', '<init>', '()V')).b(177));
  add(9, 'main', '([' + S + ')V', 1, new JavaCode(c).op2(187, c.class('idle/Go')).b(89).op2(183, c.member(10, 'idle/Go', '<init>', '()V')).b(42)
    .rt('run', '(Lidle/Program;[' + S + ')V').b(177));
  const o = new JavaCode(c);
  if (!main.isStatic) o.op2(187, c.class(main.cls)).b(89).op2(183, c.member(10, main.cls, '<init>', '()V'));
  if (main.args) o.b(43);
  o.op2(main.isStatic ? 184 : 182, c.member(10, main.cls, 'main', main.args ? '([' + S + ')V' : '()V')).b(177);
  add(1, 'go', '([' + S + ')V', 2, o);
  if (classes) {
    const each = function (load, last, ret) {
      const o = new JavaCode(c);
      for (const n of classes) {
        const no = o.label();
        o.b(43).str(n).virt('java/lang/String', 'equals', '(' + O + ')Z').jump(153, no);
        load(o, n);
        o.b(ret || 176).put(no);
      }
      return last(o).b(ret || 176);
    };
    add(1, 'call', '(' + S + S + '[' + O + ')' + O, 4, each(function (o, n) { o.b(44).b(45).stat(n, '$idleS', '(' + S + '[' + O + ')' + O); },
      function (o) { return o.op2(178, c.member(9, 'idle/Rt', 'NO', O)); }));
    add(1, 'put', '(' + S + S + O + ')Z', 4, each(function (o, n) { o.b(44).b(45).stat(n, '$idleQ', '(' + S + O + ')Z'); }, function (o) { return o.b(3); }, 172));
    add(1, 'statics', '(' + S + ')[' + O, 2, each(function (o, n) { o.stat(n, '$idleG', '()[' + O); }, function (o) { return o.b(1); }));
  }
  return javaBytes(c, methods);
}

// The .java files that a program needs: the file, and those with the classes it names (not every file of the folder: each can have its main)
function javaSources(files, file) {
  const strip = function (t) { return t.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*|"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'/g, ' '); };
  const info = {};
  const about = function (f) {
    if (!info[f]) {
      const t = strip(files[f]), p = /^\s*package\s+([\w.]+)\s*;/m.exec(t);
      info[f] = { pack: p ? p[1] : '', words: new Set(t.match(/[A-Za-z_$][\w$]*/g) || []),
        types: (t.match(/\b(?:class|interface|enum|record)\s+[A-Za-z_$][\w$]*/g) || []).map(function (x) { return x.split(/\s+/)[1]; }) };
    }
    return info[f];
  };
  const me = about(file);
  const dir = file.replace(/[^/]*$/, ''), sub = me.pack ? me.pack.replace(/\./g, '/') + '/' : '';
  const root = sub && dir.endsWith(sub) ? dir.slice(0, dir.length - sub.length) : dir;
  const all = Object.keys(files).filter(function (f) { return f.startsWith(root) && /\.java$/.test(f) && f !== file && !/(^|\/)(module|package)-info\.java$/.test(f); });
  const used = [file], types = new Set(me.types);
  for (let i = 0; i < used.length; i++) {
    for (const f of all) {
      if (used.indexOf(f) >= 0) continue;
      const a = about(f), own = f.replace(/^.*\//, '').slice(0, -5);
      const wanted = a.types.filter(function (t) { return about(used[i]).words.has(t) && !types.has(t); });
      const near = f.slice(root.length).indexOf('/') < 0 || a.pack;      // a file in a folder without a package is another program
      if (!near || !wanted.length || (wanted.indexOf(own) < 0 && a.types.indexOf(own) >= 0 && a.pack !== about(used[i]).pack)) continue;
      used.push(f);
      a.types.forEach(function (t) { types.add(t); });
    }
  }
  return { root: root, files: used };
}

let javaKit = null, javaLast = null;
async function javaTools(base) {
  if (javaKit) return javaKit;
  const at = base + 'java/';
  const got = await Promise.all(['compiler.wasm-runtime.js', 'compiler.wasm', 'compile-classlib-teavm.bin', 'runtime-classlib-teavm.bin']
    .map(function (f) { return bytesOf(at + f); }).concat([bytesOf(base + 'java.bin')]));
  const text = new TextDecoder().decode(got[0]).replace(/export\s*\{[^}]*\bt as load\b[^}]*\}\s*;?\s*$/, 'return t;');
  const load = new Function(text)();
  // javac leaves out the names of the variables and has no option for them: the test of "-g" is turned round (isSet → isUnset)
  const w = got[1];
  for (let i = 1000000, n = 0; i < w.length - 6 && n < 2; i++) {
    if (w[i] === 0x23 && w[i + 1] === 0xDC && w[i + 2] === 0x24 && w[i + 3] === 0x10 && w[i + 4] === 0xF4 && w[i + 5] === 0x03) { w[i + 4] = 0xE8; w[i + 5] = 0x08; n++; }
  }
  const i8 = function (b) { return new Int8Array(b.buffer, b.byteOffset, b.length); };
  const mine = got[4], n = new DataView(mine.buffer, mine.byteOffset).getUint32(0);
  const t = await load(w, { installImports: function () {} });
  const c = t.exports.createCompiler();
  const pass = async function (b, S) { return new Uint8Array(await new Response(new Response(b).body.pipeThrough(new S('gzip'))).arrayBuffer()); };
  const lib = async function (a, b) { return i8(await pass(joinBytes([await pass(a, DecompressionStream), await pass(b, DecompressionStream)]), CompressionStream)); };
  c.setSdk(await lib(got[2], mine.subarray(4, 4 + n)));
  c.setTeaVMClasslib(await lib(got[3], mine.subarray(4 + n)));
  const said = [];
  c.onDiagnostic(function (d) { said.push(d); });
  javaKit = { c: c, load: load, said: said, i8: i8 };
  return javaKit;
}

// o: like runLang. compile only: o.check (javac)
async function runJava(files, dir, o, base) {
  const NL = '\n';
  const pend = ['', '', ''];
  let told = false, code = 0;
  const emit = function (fd, ch) {
    if (ch === NL) { if (fd === 2 && pend[1]) { post('out', pend[1]); pend[1] = ''; } post(fd === 2 ? 'err' : 'out', pend[fd]); pend[fd] = ''; }
    else if (ch !== '\r') pend[fd] += ch;
  };
  const flush = function () { for (const fd of [1, 2]) if (pend[fd]) { post(fd === 2 ? 'err' : 'out', pend[fd]); pend[fd] = ''; } };
  try {
    await syncFiles(files, dir);
    const all = JSON.parse(files), full = dir ? dir + '/' + o.file : o.file;
    const texts = {};
    for (const f of Object.keys(all)) if (/\.java$/.test(f) && typeof all[f] === 'string') texts[f] = all[f];
    if (texts[full] === undefined) throw { say: 'error: file not found: ' + o.file };
    const src = javaSources(texts, full);
    const kit = await javaTools(base), c = kit.c;
    const debug = !!o.debug;
    const key = JSON.stringify([full, debug, src.files.map(function (f) { return [f, texts[f]]; })]);
    const shown = function (f) { return dir && f.startsWith(dir + '/') ? f.slice(dir.length + 1) : f; };
    let wasm = javaLast && javaLast.key === key ? javaLast.wasm : null;
    if (!wasm) {
      javaLast = null;
      kit.said.length = 0;
      c.clearSourceFiles(); c.clearInputClassFiles(); c.clearOutputFiles();
      const place = new Map();
      for (const f of src.files) {
        const n = f.replace(/^.*\//, '');
        if (place.has(n)) throw { say: 'error: ' + shown(f) + ' and ' + shown(place.get(n)) + ' have the same name: Java in Idle Pro needs a different name for every file of a program', at: [f, 1, 'two files have the same name'] };
        place.set(n, f);
        c.addSourceFile(n, texts[f]);
      }
      let ok = false;
      try { ok = c.compile(); } catch (e) { javaKit = null; throw e; }
      let errors = 0;
      for (const d of kit.said.splice(0)) {
        const bad = d.severity === 'error', f = d.fileName ? place.get(String(d.fileName).replace(/^.*\//, '')) || '' : '';
        if (!bad && d.severity !== 'warning') continue;
        const line = d.lineNumber | 0, col = d.columnNumber | 0;
        const msg = String(d.message || '').replace(/\bjava\.(?:lang|util)\.(?=[A-Z])/g, '');
        post('err', (f ? shown(f) + (line > 0 ? ':' + line : '') + ': ' : '') + (bad ? 'error: ' : 'warning: ') + msg);
        const row = texts[f] !== undefined && line > 0 ? texts[f].split(NL)[line - 1] : undefined;
        if (row !== undefined) {
          post('err', row.replace(/\r$/, ''));
          if (col > 0) post('err', row.slice(0, col - 1).replace(/[^\t]/g, ' ') + '^');
        }
        if (bad && errors++ === 0 && f && line > 0) post('errat', JSON.stringify([f, line, msg.split(NL)[0]]));
      }
      if (!ok || errors) { if (errors) post('err', errors + (errors === 1 ? ' error' : ' errors')); throw { idleExit: 1, quiet: true }; }
      if (o.check) throw { idleExit: 0 };
      const names = Array.from(c.listOutputFiles()).filter(function (n) { return /\.class$/.test(n); });
      const bytes = names.map(function (n) { return new Uint8Array(c.getOutputFile(n)); });
      const mine = new Set(names.map(function (n) { return n.replace(/^\//, '').slice(0, -6); }));
      let main = null;
      const infos = bytes.map(function (b) { return new JavaClass(b); });
      const first = /[^/]*$/.exec(full)[0];
      const rank = function (k, m) { return (k.source === first ? 0 : 100) + (k.name.indexOf('$') >= 0 ? 10 : 0) + (k.name.replace(/^.*\//, '') + '.java' === first ? 0 : 5) + ((m.access & 8) ? 0 : 1) + (m.desc.length > 3 ? 0 : 2); };
      for (const k of infos) {
        for (const m of k.methods) {
          if (m.name !== 'main' || (m.desc !== '([Ljava/lang/String;)V' && m.desc !== '()V') || (m.access & 0x402)) continue;
          const r = rank(k, m);
          if (r < 100 && (!main || r < main.rank)) main = { rank: r, cls: k.name, isStatic: (m.access & 8) !== 0, args: m.desc.length > 3 };
        }
      }
      if (!main) throw { say: 'error: no main method in ' + shown(full) + ': add public static void main(String[] args)', at: [full, 1, 'no main method'] };
      names.forEach(function (n, i) { c.addOutputClassFile(n, kit.i8(javaPatch(bytes[i], debug, mine))); });
      const real = infos.filter(function (k) { return !(k.access & 0x200); }).map(function (k) { return k.name; });
      c.addOutputClassFile('idle/Go.class', kit.i8(javaGo(main, debug ? real : null)));
      if (!c.generateWebAssembly({ outputName: 'app', mainClass: 'idle.Go', optimizationLevel: 'SIMPLE' })) {
        const seen = new Set();
        for (const d of kit.said.splice(0)) {
          const m = String(d.message || '').replace(/ was not found$/, " isn't in the Java library of Idle Pro");
          if (d.severity !== 'error' || seen.has(m)) continue;
          seen.add(m);
          const f = src.files.find(function (x) { return d.fileName && x.endsWith(String(d.fileName).replace(/^.*\//, '')); });
          post('err', (f ? shown(f) + (d.lineNumber > 0 ? ':' + d.lineNumber : '') + ': ' : '') + 'error: ' + m);
          if (f && d.lineNumber > 0 && seen.size === 1) post('errat', JSON.stringify([f, d.lineNumber, m]));
        }
        throw { idleExit: 1, quiet: true };
      }
      wasm = c.getWebAssemblyOutputFile('app.wasm');
      c.clearOutputFiles();
      javaLast = { key: key, wasm: wasm };
    }
    // --- run
    const FS = pyodide.FS, home = FS.cwd(), before = new Map();
    const enc = new TextEncoder();
    let inBuf = new Uint8Array(0), eof = false, over = false, leave;
    const left = new Promise(function (r) { leave = r; });
    const read = function (more) {
      if (inBuf.length === 0) {
        if (eof || !more) return -1;
        if (pend[2]) { post('err', pend[2]); pend[2] = ''; }
        const ask = pend[1];
        pend[1] = '';
        const r = prompt(ask);
        if (r === null || r === undefined) { if (ask) post('out', ask); eof = true; return -1; }
        post('out', ask + r);
        inBuf = enc.encode(r + NL);
      }
      const b = inBuf[0];
      inBuf = inBuf.subarray(1);
      return b;
    };
    const chan = new Channel(o, src.root.replace(/\/$/, ''), function () { told = true; }, flush);
    if (chan.dbg) {
      // the debugger tells the name of the file alone: the folder is the one of its package
      const place = new Map(src.files.map(function (f) { return [f.replace(/^.*\//, ''), f]; }));
      const path = chan.path;
      chan.path = function (f) { return place.get(f) || path.call(chan, f); };
    }
    // the files of the folder, as one string (one character = one byte)
    const snapshot = function () {
      const out = ['TEAVMFS1\n'];
      let total = 0;
      const text = function (b) { let s = ''; for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode.apply(null, b.subarray(i, i + 8192)); return s; };
      const walk = function (p, rel) {
        for (const n of FS.readdir(p)) {
          if (n === '.' || n === '..' || n === '.git' || n === 'node_modules') continue;
          const st = FS.stat(p + '/' + n), r = rel ? rel + '/' + n : n;
          if (FS.isDir(st.mode)) { out.push('D:' + r.length + ':0\n' + r); walk(p + '/' + n, r); continue; }
          total += st.size;
          if (total > 60e6) continue;
          const t = text(FS.readFile(p + '/' + n));
          before.set(r, t);
          out.push('F:' + r.length + ':' + t.length + '\n' + r + t);
        }
      };
      walk(home, '');
      return out.join('');
    };
    const restore = function (s) {
      let i = 9;
      const now = new Set();
      while (i < s.length) {
        const nl = s.indexOf('\n', i), h = s.slice(i, nl).split(':'), n = s.substr(nl + 1, +h[1]), t = s.substr(nl + 1 + +h[1], +h[2]);
        i = nl + 1 + +h[1] + +h[2];
        if (n === 'tmp' || n.startsWith('tmp/')) continue;
        now.add(n);
        if (h[0] === 'D') { try { FS.mkdir(home + '/' + n); } catch (e) {} continue; }
        if (before.get(n) === t) continue;
        const b = new Uint8Array(t.length);
        for (let j = 0; j < t.length; j++) b[j] = t.charCodeAt(j);
        FS.writeFile(home + '/' + n, b);
      }
      for (const n of before.keys()) if (!now.has(n)) { try { FS.unlink(home + '/' + n); } catch (e) {} }
    };
    let used = false, saved = null;
    const g = globalThis;
    g.teavmFile = { loadFileSystem: function () { used = true; return snapshot(); }, saveFileSystem: function (s) { saved = s; } };
    g.idleJava = {
      debug: debug,
      read: read,
      left: function () { return inBuf.length; },
      ask: function (s) {
        if (over) throw { idleExit: 0 };
        chan.line(s);
        return new TextDecoder().decode(chan.read(1e9)).trim();
      },
      tell: function (s) { chan.line(s); },
      exit: function (n) { over = true; code = n; }
    };
    // an exception thrown here goes through the whole program: Java can't catch it
    const out = function (fd) { return function (x) { if (over) throw { idleExit: code }; emit(fd, String.fromCharCode(x & 65535)); }; };
    let failed = null, ended = false;
    const timers = new Set();
    const fell = function (e) { if (!(e && e.idleExit !== undefined)) failed = failed || e || null; over = true; leave(); };
    // the program ends when its last thread does
    const look = function () {
      if (over) return;
      const f = p && p.instance.exports.teavm_stopped;
      if (ended && (!f || f() || !timers.size)) { over = true; leave(); }
      else if (!timers.size) { flush(); post('info', 'Every thread is waiting for another one: the program was stopped'); code = 1; told = true; over = true; leave(); }
    };
    let p = null;
    p = await kit.load(wasm, { installImports: function (im) {
      const k = im.teavmConsole || (im.teavmConsole = {});
      k.putcharStdout = out(1);
      k.putcharStderr = out(2);
      const tasks = im.teavmAsync || (im.teavmAsync = {});
      tasks.offer = function (x, f, when) {
        const id = setTimeout(function () {
          timers.delete(id);
          if (over) return;
          try { f(x); } catch (e) { fell(e); return; }
          look();
        }, Math.max(0, when - Date.now()));
        timers.add(id);
        return id;
      };
      tasks.kill = function (id) { timers.delete(id); clearTimeout(id); };
      im.teavmFile = g.teavmFile;
    } });
    try {
      p.exports.main(o.args || [], function (e) { if (e) fell(e); else ended = true; });
      look();
    } catch (e) { fell(e); }
    await left;
    over = true;
    timers.forEach(function (id) { clearTimeout(id); });
    flush();
    if (used) { try { p.instance.exports.teavm_fs_snapshot(); } catch (e) {} if (saved) restore(saved); }
    if (failed) {
      code = 1;
      told = true;
      const m = String(failed.message || failed);
      const why = /call stack|stack size|too much recursion/i.test(m) ? 'java.lang.StackOverflowError'
        : /null (pointer|reference)|dereferenc|access to a null|null/i.test(m) ? 'java.lang.NullPointerException (inside the library: a null was given to one of its methods)'
        : /out of bounds/i.test(m) ? 'java.lang.ArrayIndexOutOfBoundsException (inside the library)'
        : /cast/i.test(m) ? 'java.lang.ClassCastException (inside the library)'
        : /divi/i.test(m) ? 'java.lang.ArithmeticException: / by zero' : m;
      post('err', 'Exception in thread "main" ' + why);
    }
    if (code !== 0 && !told) post('info', 'The program exited with code ' + code);
  } catch (e) {
    flush();
    if (e && e.say) { post('err', e.say); if (e.at) post('errat', JSON.stringify(e.at)); }
    else if (e && e.idleExit !== undefined) { if (e.idleExit && !e.quiet) post('info', 'The program exited with code ' + e.idleExit); }
    else post('err', 'Runtime error: ' + String((e && e.message) || e));
  }
  collectFiles();
  post('done', '');
}

// --- Ruby: the module of the ruby.wasm project is a library, started by hand (its JavaScript bridge isn't used)
function rubyParts() {
  let ex = null;
  const enc = new TextEncoder();
  const text = function (s) {
    const b = enc.encode(s);
    const p = ex.cabi_realloc(0, 0, 1, b.length || 1);
    new Uint8Array(ex.memory.buffer).set(b, p);
    return [p, b.length];
  };
  return {
    imports: function (im) {
      const none = function (m) { return new Proxy({}, { get: function (t, k) {
        if (k === 'rb_wasm_throw_prohibit_rewind_exception') return function () { throw new Error('Ruby: this call is not available here'); };
        return function () { return 0; };
      }, has: function () { return true; } }); };
      im['rb-js-abi-host'] = none();
      im['canonical_abi'] = none();
    },
    start: function (inst, args, code) {
      ex = inst.exports;
      if (ex._initialize) ex._initialize();
      const base = ex.cabi_realloc(0, 0, 4, args.length * 8);
      args.forEach(function (a, i) {
        const t = text(a);
        new DataView(ex.memory.buffer).setUint32(base + i * 8, t[0], true);
        new DataView(ex.memory.buffer).setUint32(base + i * 8 + 4, t[1], true);
      });
      ex['ruby-init: func(args: list<string>) -> ()'](base, args.length);
      const c = text(code);
      const f = ex['rb-eval-string-protect: func(str: string) -> tuple<handle<rb-abi-value>, s32>'];
      return f(c[0], c[1]);
    }
  };
}

const kits = new Map();
async function kitText(f) {
  if (!kits.has(f)) kits.set(f, new TextDecoder().decode(await bytesOf('pyapp://localhost/lang/' + f)));
  return kits.get(f);
}

// Runs a file of a language. o: {lang, file (its name in its folder), args, debug: {bps, first} or null, repl}
window.runLang = async function (files, dir, o) {
  const base = window.IDLE_LANG_BASE || 'pyapp://localhost/lang/';
  try {
    if (o.lang === 'lua') {
      const kit = { 'boot.lua': await kitText('boot.lua') };
      window.runWasm('', files, dir, 'lua', o.args, {
        url: base + 'lua.wasm', kit: kit, debug: o.debug, env: { IDLE_DEBUG: o.debug ? '1' : '' },
        argv: o.repl ? ['lua', '-i'] : ['lua', '/.idle/boot.lua', o.file] });
    } else if (o.lang === 'ruby') {
      const kit = { 'boot.rb': await kitText('boot.rb') };
      const r = rubyParts();
      window.runWasm('', files, dir, 'ruby', o.args, {
        url: base + 'ruby/ruby.wasm', kit: kit, debug: o.debug,
        env: { IDLE_DEBUG: o.debug ? '1' : '', IDLE_FILE: o.repl ? '' : o.file, IDLE_ARGS: JSON.stringify(o.args || []), HOME: '/' },
        imports: r.imports,
        start: function (inst) { r.start(inst, ['ruby', '-EUTF-8', '-e_=0'], "eval(File.read('/.idle/boot.rb'), TOPLEVEL_BINDING.dup, '/.idle/boot.rb')"); } });
    } else if (o.lang === 'java') {
      await runJava(files, dir, o, base);
    } else throw new Error('unknown language ' + o.lang);
  } catch (e) {
    post('err', 'Runtime error: ' + String((e && e.message) || e));
    post('done', '');
  }
};
})();
